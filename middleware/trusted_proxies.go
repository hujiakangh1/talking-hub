package middleware

import (
	"log"
	"net/netip"
	"os"
	"strings"

	"github.com/QuantumNous/new-api/common"
	"github.com/gin-gonic/gin"
)

// ConfigureTrustedProxies sets the proxies whose client address headers count.
// Call it before registering routes or other middleware.
func ConfigureTrustedProxies(engine *gin.Engine) error {
	trustedProxies, usedDefaults, err := common.ResolveTrustedProxies(os.Getenv("TRUSTED_PROXIES"))
	if err != nil {
		return err
	}
	if usedDefaults {
		log.Print(common.LogText("WARNING: TRUSTED_PROXIES is unset or blank; trusting loopback, RFC 1918, and IPv6 ULA proxy addresses for compatibility. Set TRUSTED_PROXIES=none to trust no proxies, or configure explicit proxy IPs/CIDRs to replace these defaults."))
	}
	engine.Use(stripForwardedPorts)
	return common.ConfigureTrustedProxies(engine, trustedProxies)
}

// stripForwardedPorts rewrites "203.0.113.10:51234" to "203.0.113.10" in the
// client address headers. IIS Application Request Routing and some other
// proxies append the client's port. Gin rejects such an address and uses the
// proxy's own instead, so all visitors would share one IP and its rate limits.
func stripForwardedPorts(c *gin.Context) {
	for _, name := range []string{"X-Forwarded-For", "X-Real-IP"} {
		header := c.GetHeader(name)
		if !strings.Contains(header, ":") {
			continue
		}
		items := strings.Split(header, ",")
		for i, item := range items {
			if addrPort, err := netip.ParseAddrPort(strings.TrimSpace(item)); err == nil {
				items[i] = addrPort.Addr().String()
			}
		}
		c.Request.Header.Set(name, strings.Join(items, ","))
	}
}
