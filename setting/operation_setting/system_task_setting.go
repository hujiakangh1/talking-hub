package operation_setting

import (
	"strconv"

	"github.com/QuantumNous/new-api/common"
	"github.com/QuantumNous/new-api/setting/config"
)

const (
	SystemTaskRetentionDaysOptionKey = "system_task_setting.retention_days"
	UsageLogRetentionDaysOptionKey   = "system_task_setting.usage_log_retention_days"
	AuditLogRetentionDaysOptionKey   = "system_task_setting.audit_log_retention_days"

	maxLogRetentionDays = 3650
)

// SystemTaskSetting controls how long the daily cleanup tasks keep records.
type SystemTaskSetting struct {
	// RetentionDays is how long finished tasks are kept; a daily task deletes
	// older ones.
	RetentionDays int `json:"retention_days"`
	// UsageLogRetentionDays and AuditLogRetentionDays are how long usage logs
	// and audit logs are kept; 0 keeps them forever.
	UsageLogRetentionDays int `json:"usage_log_retention_days"`
	AuditLogRetentionDays int `json:"audit_log_retention_days"`
}

var systemTaskSetting = SystemTaskSetting{
	RetentionDays: 30,
}

func init() {
	config.GlobalConfig.Register("system_task_setting", &systemTaskSetting)
}

func GetSystemTaskSetting() *SystemTaskSetting {
	return &systemTaskSetting
}

func ValidateSystemTaskRetentionDays(value string) error {
	days, err := strconv.Atoi(value)
	if err != nil || days < 1 {
		return common.NewMessage("System task history must be kept for at least 1 day")
	}
	return nil
}

func ValidateLogRetentionDays(value string) error {
	days, err := strconv.Atoi(value)
	if err != nil || days < 0 || days > maxLogRetentionDays {
		return common.NewMessage("Log retention must be between 0 and 3650 days")
	}
	return nil
}
