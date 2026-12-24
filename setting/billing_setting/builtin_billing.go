package billing_setting

import "github.com/QuantumNous/new-api/constant"

// deepSeekPeak is DeepSeek's peak window: Monday to Friday, 09:00-12:00 and
// 14:00-18:00 Beijing time. The Chinese public holidays DeepSeek bills
// off-peak are not known in advance and bill at peak here.
const deepSeekPeak = `weekday("Asia/Shanghai") >= 1 && weekday("Asia/Shanghai") <= 5 && ((hour("Asia/Shanghai") >= 9 && hour("Asia/Shanghai") < 12) || (hour("Asia/Shanghai") >= 14 && hour("Asia/Shanghai") < 18))`

const deepSeekFlashExpr = deepSeekPeak + ` ? tier("peak", p * 0.3 + cr * 0.006 + c * 1.2) : tier("off_peak", p * 0.15 + cr * 0.003 + c * 0.6)`

const (
	gemini38FlashExpr     = `tier("standard", p * 1.5 + c * 7.5 + cr * 0.15)`
	gemini35FlashLiteExpr = `tier("standard", p * 0.3 + c * 2.5 + cr * 0.03)`
)

// Built-in token prices use actual USD per million tokens. Keep new model
// defaults here instead of splitting them across the legacy ratio tables.
var builtinBillingExpr = map[string]string{
	// https://developers.openai.com/api/docs/pricing (Standard, 2026-09-09).
	// The Images API reports image output in output_tokens, normalized to c.
	"gpt-image-2":            `tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)`,
	"gpt-image-2.5-sunburst": `tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)`,
	"gpt-image-2.5-flare":    `tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)`,
	"gpt-image-2.6-sunburst": `tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)`,
	"gpt-image-2.6-flare":    `tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)`,
	// https://developers.openai.com/api/docs/models/gpt-6-astra
	// https://developers.openai.com/api/docs/pricing (Standard, 2026-10-22):
	// cc is the 30m cache write and cc12h the 12h write. The long-context
	// rates apply to the whole request.
	// Do not infer service-tier discounts from incoming request parameters:
	// channels filter service_tier by default, so it may not reach the upstream.
	"gpt-6-astra": `len <= 272000 ? tier("standard", p * 10 + c * 50 + cr * 1 + cc * 12.5 + cc12h * 25) : tier("long_context", p * 20 + c * 75 + cr * 2 + cc * 25 + cc12h * 50)`,
	// https://developers.openai.com/api/docs/pricing (Standard, 2026-12-24).
	// Above 272,000 input tokens the long-context rates apply to the whole
	// request. The pro models publish no cached price: cached input is p.
	"gpt-6.3-astra": `len <= 272000 ? tier("standard", p * 8 + c * 40 + cr * 0.4 + cc * 10 + cc12h * 20) : tier("long_context", p * 16 + c * 60 + cr * 0.8 + cc * 20 + cc12h * 40)`,
	"gpt-6.2-sol":   `len <= 272000 ? tier("standard", p * 2 + c * 10 + cr * 0.1 + cc * 2.5 + cc12h * 5) : tier("long_context", p * 4 + c * 15 + cr * 0.2 + cc * 5 + cc12h * 10)`,
	"gpt-6.1-terra": `len <= 272000 ? tier("standard", p * 1 + c * 5 + cr * 0.05 + cc * 1.25 + cc12h * 2.5) : tier("long_context", p * 2 + c * 7.5 + cr * 0.1 + cc * 2.5 + cc12h * 5)`,
	"gpt-6-luna":    `len <= 272000 ? tier("standard", p * 0.1 + c * 0.5 + cr * 0.01 + cc * 0.125 + cc12h * 0.25) : tier("long_context", p * 0.2 + c * 0.75 + cr * 0.02 + cc * 0.25 + cc12h * 0.5)`,
	"gpt-6.2-astra": `len <= 272000 ? tier("standard", p * 8 + c * 40 + cr * 0.4 + cc * 10 + cc12h * 20) : tier("long_context", p * 16 + c * 60 + cr * 0.8 + cc * 20 + cc12h * 40)`,
	"gpt-6.1-sol":   `len <= 272000 ? tier("standard", p * 2 + c * 10 + cr * 0.1 + cc * 2.5 + cc12h * 5) : tier("long_context", p * 4 + c * 15 + cr * 0.2 + cc * 5 + cc12h * 10)`,
	"gpt-6-sol":     `len <= 272000 ? tier("standard", p * 2 + c * 10 + cr * 0.2 + cc * 2.5 + cc12h * 5) : tier("long_context", p * 4 + c * 15 + cr * 0.4 + cc * 5 + cc12h * 10)`,
	"gpt-5.6-sol":   `len <= 272000 ? tier("standard", p * 5 + c * 30 + cr * 0.5 + cc * 6.25 + cc12h * 12.5) : tier("long_context", p * 10 + c * 45 + cr * 1 + cc * 12.5 + cc12h * 25)`,
	"gpt-5.6-terra": `len <= 272000 ? tier("standard", p * 2 + c * 12 + cr * 0.2 + cc * 2.5 + cc12h * 5) : tier("long_context", p * 4 + c * 18 + cr * 0.4 + cc * 5 + cc12h * 10)`,
	"gpt-5.6-luna":  `len <= 272000 ? tier("standard", p * 0.2 + c * 1.2 + cr * 0.02 + cc * 0.25 + cc12h * 0.5) : tier("long_context", p * 0.4 + c * 1.8 + cr * 0.04 + cc * 0.5 + cc12h * 1)`,
	"gpt-5.5":       `len <= 272000 ? tier("standard", p * 5 + c * 30 + cr * 0.5) : tier("long_context", p * 10 + c * 45 + cr * 1)`,
	"gpt-5.5-pro":   `len <= 272000 ? tier("standard", p * 30 + c * 180) : tier("long_context", p * 60 + c * 270)`,
	"gpt-5.4":       `len <= 272000 ? tier("standard", p * 2.5 + c * 15 + cr * 0.25) : tier("long_context", p * 5 + c * 22.5 + cr * 0.5)`,
	"gpt-5.4-pro":   `len <= 272000 ? tier("standard", p * 30 + c * 180) : tier("long_context", p * 60 + c * 270)`,
	"gpt-5.4-mini":  `tier("standard", p * 0.75 + c * 4.5 + cr * 0.075)`,
	"gpt-5.4-nano":  `tier("standard", p * 0.2 + c * 1.25 + cr * 0.02)`,
	"gpt-5.2":       `tier("standard", p * 1.75 + c * 14 + cr * 0.175)`,
	"gpt-5.2-pro":   `tier("standard", p * 21 + c * 168)`,
	"gpt-5.1":       `tier("standard", p * 1.25 + c * 10 + cr * 0.125)`,
	// https://platform.claude.com/docs/en/about-claude/pricing (2026-12-24).
	// cc is the 5m cache write and cc1h the 1h write. Only Haiku 5.5 has
	// long-context rates. Fast mode and US-only inference cost more; channels
	// filter both by default.
	"claude-fable-5-2":  `tier("standard", p * 8 + c * 40 + cr * 0.2 + cc * 10 + cc1h * 16)`,
	"claude-mythos-5-2": `tier("standard", p * 8 + c * 40 + cr * 0.2 + cc * 10 + cc1h * 16)`,
	"claude-fable-5-1":  `tier("standard", p * 10 + c * 50 + cr * 0.25 + cc * 12.5 + cc1h * 20)`,
	"claude-mythos-5-1": `tier("standard", p * 10 + c * 50 + cr * 0.25 + cc * 12.5 + cc1h * 20)`,
	"claude-fable-5":    `tier("standard", p * 10 + c * 50 + cr * 1 + cc * 12.5 + cc1h * 20)`,
	"claude-mythos-5":   `tier("standard", p * 10 + c * 50 + cr * 1 + cc * 12.5 + cc1h * 20)`,
	"claude-opus-5-6":   `tier("standard", p * 4 + c * 20 + cr * 0.2 + cc * 5 + cc1h * 8)`,
	"claude-opus-5-5":   `tier("standard", p * 4 + c * 20 + cr * 0.2 + cc * 5 + cc1h * 8)`,
	"claude-opus-5":     `tier("standard", p * 5 + c * 25 + cr * 0.5 + cc * 6.25 + cc1h * 10)`,
	"claude-sonnet-5-6": `tier("standard", p * 2 + c * 10 + cr * 0.1 + cc * 2.5 + cc1h * 4)`,
	"claude-sonnet-5-5": `tier("standard", p * 2 + c * 10 + cr * 0.1 + cc * 2.5 + cc1h * 4)`,
	"claude-sonnet-5":   `tier("standard", p * 2 + c * 10 + cr * 0.2 + cc * 2.5 + cc1h * 4)`,
	"claude-sonnet-4-6": `tier("standard", p * 3 + c * 15 + cr * 0.3 + cc * 3.75 + cc1h * 6)`,
	"claude-haiku-5-5":  `len <= 100000 ? tier("standard", p * 0.1 + c * 0.5 + cr * 0.01 + cc * 0.125 + cc1h * 0.2) : tier("long_context", p * 0.5 + c * 2.5 + cr * 0.05 + cc * 0.625 + cc1h * 1)`,
	// https://aistudio.google.com/docs/pricing (Standard, 2026-12-24). Hourly
	// storage of explicit caches is not billed here.
	"gemini-4-carbon":   `tier("standard", p * 4 + c * 20 + cr * 0.2)`,
	"gemini-4-neon":     `tier("standard", p * 3 + c * 15 + cr * 0.15)`,
	"gemini-helium":     `tier("standard", p * 1.5 + c * 7.5 + cr * 0.075)`,
	"gemini-4-hydrogen": `tier("standard", p * 1.5 + c * 7.5 + cr * 0.075)`,
	// The 3.8 and 3.6 Flash rates from 2027-01-01; until then Google charges
	// half.
	"gemini-3.8-flash":                   gemini38FlashExpr,
	"gemini-3.6-flash":                   gemini38FlashExpr,
	"gemini-3.5-flash-lite":              gemini35FlashLiteExpr,
	"gemini-3.1-flash-lite":              `tier("standard", p * 0.25 + c * 1.5 + cr * 0.025 + ai * 0.5)`,
	"gemini-3.1-pro-preview":             `len <= 200000 ? tier("standard", p * 2 + c * 12 + cr * 0.2) : tier("long_context", p * 4 + c * 18 + cr * 0.4)`,
	"gemini-3.1-pro-preview-customtools": `len <= 200000 ? tier("standard", p * 2 + c * 12 + cr * 0.2) : tier("long_context", p * 4 + c * 18 + cr * 0.4)`,
	"gemini-3-flash-preview":             `tier("standard", p * 0.5 + c * 3 + cr * 0.05 + ai * 1)`,
	// Since 2026-12-01 the Gemini API serves these two names with 3.8 Flash and
	// 3.5 Flash-Lite, at their rates.
	"gemini-2.5-pro":        gemini38FlashExpr,
	"gemini-2.5-flash":      gemini35FlashLiteExpr,
	"gemini-2.5-flash-lite": `tier("standard", p * 0.1 + c * 0.4 + cr * 0.01 + ai * 0.3)`,
	// https://api-docs.deepseek.com/quick_start/pricing (2026-12-24). Off-peak
	// is half the peak price. deepseek-v4-flash and deepseek-v4-flash-vision-exp
	// run on V4.1 Flash and bill at the Flash price. Images bill as input
	// tokens, and there is no cache-write price.
	"deepseek-flash":               deepSeekFlashExpr,
	"deepseek-v4-flash":            deepSeekFlashExpr,
	"deepseek-v4-flash-vision-exp": deepSeekFlashExpr,
	"deepseek-v4-pro":              deepSeekPeak + ` ? tier("peak", p * 1.32 + cr * 0.044 + c * 3.96) : tier("off_peak", p * 0.66 + cr * 0.022 + c * 1.98)`,
	// The Search and Fetch API routing names: $0.75 per 1,000 successful
	// requests each, the same pricing page. The calls carry no tokens.
	constant.DeepSeekSearchModel: `tier("request", fixed(0.00075))`,
	constant.DeepSeekFetchModel:  `tier("request", fixed(0.00075))`,
}
