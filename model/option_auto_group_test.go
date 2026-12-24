package model

import (
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestValidateOptionValueRejectsInvalidMaxTokenAutoGroups(t *testing.T) {
	for _, value := range []string{"", "0", "-1", "1.5", "invalid"} {
		t.Run(value, func(t *testing.T) {
			assert.Error(t, validateOptionValue("MaxTokenAutoGroups", value))
		})
	}
	require.NoError(t, validateOptionValue("MaxTokenAutoGroups", "999999"))
}

func TestValidateOptionValueRejectsSystemTaskRetentionBelowOneDay(t *testing.T) {
	for _, value := range []string{"", "0", "-1", "1.5", "invalid"} {
		t.Run(value, func(t *testing.T) {
			assert.Error(t, validateOptionValue("system_task_setting.retention_days", value))
		})
	}
	require.NoError(t, validateOptionValue("system_task_setting.retention_days", "1"))
	require.NoError(t, validateOptionValue("system_task_setting.retention_days", "30"))

	for _, key := range []string{"system_task_setting.usage_log_retention_days", "system_task_setting.audit_log_retention_days"} {
		for _, value := range []string{"-1", "3651", "1.5", ""} {
			assert.Error(t, validateOptionValue(key, value), "%s=%q", key, value)
		}
		for _, value := range []string{"0", "1", "3650"} {
			assert.NoError(t, validateOptionValue(key, value), "%s=%q", key, value)
		}
	}
}
