package controller

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/QuantumNous/new-api/common"
	"github.com/QuantumNous/new-api/model"
	"github.com/QuantumNous/new-api/setting/operation_setting"
	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

func TestSystemTaskListFiltersAndPaginationResponse(t *testing.T) {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	sqlDB, err := db.DB()
	require.NoError(t, err)
	previousDB := model.DB
	model.DB = db
	t.Cleanup(func() {
		model.DB = previousDB
		require.NoError(t, sqlDB.Close())
	})
	require.NoError(t, db.AutoMigrate(&model.SystemTask{}))
	require.NoError(t, db.Create(&[]model.SystemTask{
		{TaskID: "older", Type: model.SystemTaskTypeModelUpdate, Status: model.SystemTaskStatusFailed},
		{TaskID: "newer", Type: model.SystemTaskTypeModelUpdate, Status: model.SystemTaskStatusFailed},
		{TaskID: "other-status", Type: model.SystemTaskTypeModelUpdate, Status: model.SystemTaskStatusSucceeded},
		{TaskID: "other-type", Type: model.SystemTaskTypeChannelTest, Status: model.SystemTaskStatusFailed},
	}).Error)
	recorder := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(recorder)
	c.Request = httptest.NewRequest(http.MethodGet, "/api/system-task/list?scope=history&type=model_update&status=failed&offset=1&limit=1", nil)
	ListSystemTasks(c)
	require.Equal(t, http.StatusOK, recorder.Code)
	var response struct {
		Success bool                       `json:"success"`
		Total   int64                      `json:"total"`
		Data    []model.SystemTaskResponse `json:"data"`
	}
	require.NoError(t, common.Unmarshal(recorder.Body.Bytes(), &response))
	assert.True(t, response.Success)
	assert.EqualValues(t, 2, response.Total)
	require.Len(t, response.Data, 1)
	assert.Equal(t, "older", response.Data[0].TaskID)
}

func TestSystemTaskInvalidFiltersAreRejected(t *testing.T) {
	for _, tc := range []struct {
		query   string
		handler gin.HandlerFunc
	}{
		{"?scope=invalid", ListSystemTasks},
		{"?status=unknown", ListSystemTasks},
		{"?offset=-1", ListSystemTasks},
		{"?limit=invalid", ListSystemTasks},
		{"?status=unknown", DeleteSystemTaskHistory},
		{"?scope=invalid", DeleteSystemTaskHistory},
	} {
		t.Run(tc.query, func(t *testing.T) {
			recorder := httptest.NewRecorder()
			c, _ := gin.CreateTestContext(recorder)
			c.Request = httptest.NewRequest(http.MethodGet, "/"+tc.query, nil)
			tc.handler(c)
			assert.Equal(t, http.StatusBadRequest, recorder.Code)
			assert.JSONEq(t, `{"success":false,"message":"invalid system task filters"}`, recorder.Body.String())
		})
	}
}

func TestLogRetentionDeletesOnlyExpiredLogsOfEnabledKinds(t *testing.T) {
	const day = int64(24 * 60 * 60)
	setting := operation_setting.GetSystemTaskSetting()
	previousSetting := *setting
	t.Cleanup(func() { *setting = previousSetting })
	assert.Zero(t, setting.UsageLogRetentionDays, "automatic deletion is off by default")
	assert.Zero(t, setting.AuditLogRetentionDays, "automatic deletion is off by default")

	for _, tc := range []struct {
		name                 string
		usageDays, auditDays int
		enabled              bool
		usageLeft, auditLeft int64
		result               string
	}{
		{"both off", 0, 0, false, 603, 603, `{"usage_logs_deleted":0,"audit_logs_deleted":0}`},
		{"usage logs only", 180, 0, true, 2, 603, `{"usage_logs_deleted":601,"audit_logs_deleted":0}`},
		{"audit logs only", 0, 365, true, 603, 2, `{"usage_logs_deleted":0,"audit_logs_deleted":601}`},
		{"both on", 180, 365, true, 2, 2, `{"usage_logs_deleted":601,"audit_logs_deleted":601}`},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
			require.NoError(t, err)
			sqlDB, err := db.DB()
			require.NoError(t, err)
			sqlDB.SetMaxOpenConns(1)
			previousDB, previousLogDB := model.DB, model.LOG_DB
			model.DB, model.LOG_DB = db, db
			t.Cleanup(func() {
				model.DB, model.LOG_DB = previousDB, previousLogDB
				require.NoError(t, sqlDB.Close())
			})
			require.NoError(t, db.AutoMigrate(&model.SystemTask{}, &model.SystemTaskLock{}, &model.Log{}, &model.AuditLog{}))
			now := common.GetTimestamp()
			usageLogs := []model.Log{{CreatedAt: now}, {CreatedAt: now - 179*day}}
			auditLogs := []model.AuditLog{{EventId: "now", CreatedAt: now}, {EventId: "recent", CreatedAt: now - 364*day}}
			// More expired rows than one batch holds.
			for i := range 601 {
				usageLogs = append(usageLogs, model.Log{CreatedAt: now - 181*day})
				auditLogs = append(auditLogs, model.AuditLog{EventId: fmt.Sprintf("old-%d", i), CreatedAt: now - 366*day})
			}
			require.NoError(t, db.CreateInBatches(&usageLogs, 100).Error)
			require.NoError(t, db.CreateInBatches(&auditLogs, 100).Error)
			setting.UsageLogRetentionDays, setting.AuditLogRetentionDays = tc.usageDays, tc.auditDays

			handler := logRetentionHandler{}
			assert.Equal(t, tc.enabled, handler.Enabled())
			task, err := model.CreateSystemTask(handler.Type(), handler.NewPayload(), nil)
			require.NoError(t, err)
			task, claimed, err := model.ClaimSystemTask(task.ID, handler.Type(), "runner", now+60)
			require.NoError(t, err)
			require.True(t, claimed)
			handler.Run(context.Background(), task, "runner")

			var usageLeft, auditLeft int64
			require.NoError(t, db.Model(&model.Log{}).Count(&usageLeft).Error)
			require.NoError(t, db.Model(&model.AuditLog{}).Count(&auditLeft).Error)
			assert.Equal(t, tc.usageLeft, usageLeft)
			assert.Equal(t, tc.auditLeft, auditLeft)
			finished, err := model.GetSystemTaskByTaskID(task.TaskID)
			require.NoError(t, err)
			assert.Equal(t, model.SystemTaskStatusSucceeded, finished.Status)
			assert.JSONEq(t, tc.result, finished.Result)
		})
	}
}
