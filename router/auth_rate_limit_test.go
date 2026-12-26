package router

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"github.com/QuantumNous/new-api/common"
	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// The dashboard refreshes the session on every page load, and tools poll the
// API key usage endpoints. Neither may use up the sign-in attempts of an IP,
// and the sign-in limit itself must stay in force.
func TestSessionRefreshAndKeyQueriesLeaveSignInAttempts(t *testing.T) {
	previousCriticalEnable, previousCriticalNum, previousCriticalDuration := common.CriticalRateLimitEnable, common.CriticalRateLimitNum, common.CriticalRateLimitDuration
	previousWebEnable, previousWebNum, previousWebDuration := common.GlobalWebRateLimitEnable, common.GlobalWebRateLimitNum, common.GlobalWebRateLimitDuration
	previousRedisEnabled := common.RedisEnabled
	t.Cleanup(func() {
		common.CriticalRateLimitEnable, common.CriticalRateLimitNum, common.CriticalRateLimitDuration = previousCriticalEnable, previousCriticalNum, previousCriticalDuration
		common.GlobalWebRateLimitEnable, common.GlobalWebRateLimitNum, common.GlobalWebRateLimitDuration = previousWebEnable, previousWebNum, previousWebDuration
		common.RedisEnabled = previousRedisEnabled
	})
	common.RedisEnabled = false
	common.CriticalRateLimitEnable, common.CriticalRateLimitNum, common.CriticalRateLimitDuration = true, 2, 1200
	common.GlobalWebRateLimitEnable, common.GlobalWebRateLimitNum, common.GlobalWebRateLimitDuration = true, 5, 180

	setupRelayRouterTestDB(t)
	engine := gin.New()
	SetApiRouter(engine)

	type endpoint struct{ method, path string }
	refresh := endpoint{http.MethodPost, "/api/user/auth/refresh"}
	login := endpoint{http.MethodPost, "/api/user/login"}
	keyUsage := endpoint{http.MethodGet, "/api/usage/token/"}
	keyLogs := endpoint{http.MethodGet, "/api/log/token"}
	perform := func(clientIP string, target endpoint) *httptest.ResponseRecorder {
		request := httptest.NewRequest(target.method, target.path, strings.NewReader("{}"))
		request.RemoteAddr = clientIP + ":12345"
		request.Header.Set("Content-Type", "application/json")
		recorder := httptest.NewRecorder()
		engine.ServeHTTP(recorder, request)
		return recorder
	}
	passes := func(clientIP string, target endpoint) bool {
		return perform(clientIP, target).Code != http.StatusTooManyRequests
	}

	t.Run("refresh has the page limit", func(t *testing.T) {
		const clientIP = "192.0.2.101"
		for range 5 {
			assert.True(t, passes(clientIP, refresh))
		}
		assert.False(t, passes(clientIP, refresh))
		assert.True(t, passes(clientIP, login))
	})

	t.Run("API key queries share one limit", func(t *testing.T) {
		const clientIP = "192.0.2.102"
		assert.True(t, passes(clientIP, keyUsage))
		assert.True(t, passes(clientIP, keyLogs))
		assert.False(t, passes(clientIP, keyUsage))
		assert.False(t, passes(clientIP, keyLogs))
		assert.True(t, passes(clientIP, login))
	})

	t.Run("sign-in attempts stay limited and do not end a session", func(t *testing.T) {
		const clientIP = "192.0.2.103"
		assert.True(t, passes(clientIP, login))
		assert.True(t, passes(clientIP, login))
		rejected := perform(clientIP, login)
		require.Equal(t, http.StatusTooManyRequests, rejected.Code)
		retryAfter, err := strconv.Atoi(rejected.Header().Get("Retry-After"))
		require.NoError(t, err)
		assert.InDelta(t, 1200, retryAfter, 5)
		assert.True(t, passes(clientIP, refresh))
	})
}
