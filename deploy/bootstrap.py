#!/usr/bin/env python3
"""Initialises and configures a Talking Hub instance through its admin API.

    ./bootstrap.py

Every setting comes from the environment or, when not set there, from the
.env file next to this script (see .env.example). The script signs in with
ADMIN_USER and ADMIN_PASSWORD, or with ADMIN_ACCESS_TOKEN when that is set;
once Turnstile is on, password sign-in needs a human check, so later runs
need the access token. Safe to run again: options
are written again, channels that already exist (same name) are left alone.

Steps:
  1. create the root admin if the instance is not set up yet
  2. site name, logo and server address
  3. one channel per provider key given (DeepSeek, OpenAI, Anthropic, Gemini)
  4. new-user credit and top-up amounts, if given
  5. Stripe, if its keys are given
  6. email (SMTP), email verification, Turnstile and the request rate limit, if given
  6b. user tiers: the markup of each group and, if given, its own rate limit
  7. channel auto-disable and recovery; channel notices to ALERT_EMAIL, if given;
     the low-balance reminder users get by email, if LOW_BALANCE_REMINDER_USD is given
  8. invitation rewards, if given
  9. the pages in content/ (about, footer, user agreement, privacy policy, home),
     in each language of CONTENT_LANGUAGES
 10. report every listed model that has no price, because those cannot be called
 11. warn when the admin signs in with a password alone (no 2FA, no passkey)
"""

import getpass
import json
import os
import re
import sys
from datetime import date
import urllib.error
import urllib.request
from pathlib import Path

GROUPS = ["default", "vip", "svip"]


def tier_markups():
    """Price multiplier of each group: MARKUP_RATIO, or VIP_/SVIP_MARKUP_RATIO."""
    base = float(env("MARKUP_RATIO", "1.2"))
    markups = {"default": base}
    for group in GROUPS[1:]:
        markups[group] = float(env(f"{group.upper()}_MARKUP_RATIO") or base)
    return markups

# name, channel type (constant/channel.go), env prefix
PROVIDERS = [
    ("DeepSeek", 43, "DEEPSEEK"),
    ("OpenAI", 1, "OPENAI"),
    ("Anthropic", 14, "ANTHROPIC"),
    ("Gemini", 24, "GEMINI"),
]

# content/<file> -> option it is written to. A missing file leaves the option
# alone; an empty file clears it, which brings back the built-in page.
CONTENT_FILES = [
    ("home.md", "HomePageContent"),
    ("about.md", "About"),
    ("footer.html", "Footer"),
    ("user-agreement.md", "legal.user_agreement"),
    ("privacy-policy.md", "legal.privacy_policy"),
]

# A model with neither a price nor a ratio is reported with this placeholder
# ratio (setting/ratio_setting/model_ratio.go) and refused at request time.
UNPRICED_PLACEHOLDER_RATIO = 37.5


def load_env_file():
    env_file = Path(__file__).resolve().parent / ".env"
    if not env_file.exists():
        return
    for line in env_file.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip("'\""))


def env(name, default=""):
    return os.environ.get(name, "").strip() or default


def env_flag(name):
    """True or False when the variable says so; None when it is empty (leave the setting as it is)."""
    value = env(name).lower()
    if not value:
        return None
    if value not in ("true", "false"):
        fail(f"{name} must be true or false")
    return value == "true"


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


class Api:
    def __init__(self, base_url):
        self.base_url = base_url.rstrip("/")
        self.headers = {"Content-Type": "application/json"}

    def call(self, method, path, body=None):
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(self.base_url + path, data=data, method=method, headers=self.headers)
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            try:
                return json.load(error)
            except ValueError:
                fail(f"{method} {path}: HTTP {error.code}")
        except urllib.error.URLError as error:
            fail(f"cannot reach {self.base_url}: {error.reason}")

    def ok(self, method, path, body=None):
        result = self.call(method, path, body)
        if not result.get("success"):
            fail(f"{method} {path}: {result.get('message')}")
        return result.get("data")

    def set_option(self, key, value):
        self.ok("PUT", "/api/option/", {"key": key, "value": value})
        shown = "***" if key.endswith(("Secret", "Key", "Token")) else value
        print(f"  set {key} = {shown}")


def setup_admin(api, user, password):
    if api.ok("GET", "/api/setup")["status"]:
        return
    print(f"Creating root admin {user} ...")
    api.ok("POST", "/api/setup", {
        "username": user, "password": password, "confirmPassword": password,
        "SelfUseModeEnabled": False, "DemoSiteEnabled": False,
    })


def login(api, user, password):
    result = api.call("POST", "/api/user/login", {"username": user, "password": password})
    data = result.get("data") or {}
    if not result.get("success") or not data.get("access_token"):
        reason = "two-factor authentication is on for this account" if data.get("require_2fa") else result.get("message")
        fail(f"login failed: {reason}. Sign in with ADMIN_ACCESS_TOKEN instead (see README).")
    api.headers["Authorization"] = f"Bearer {data['access_token']}"
    api.headers["New-Api-User"] = str(data.get("id", 1))


def priced_model_names(options):
    names = set()
    for key in ("ModelPrice", "ModelRatio"):
        names.update(json.loads(options.get(key) or "{}"))
    modes = json.loads(options.get("billing_setting.billing_mode") or "{}")
    names.update(name for name, mode in modes.items() if mode == "tiered_expr")
    return names


def add_channels(api, options):
    existing = {channel["name"] for channel in api.ok("GET", "/api/channel/search?keyword=&page_size=1000")["items"]}
    priced = priced_model_names(options)
    for name, channel_type, prefix in PROVIDERS:
        key = env(f"{prefix}_API_KEY")
        if not key:
            continue
        if name in existing:
            print(f"  channel {name} already exists, left unchanged")
            continue
        models = [m.strip() for m in env(f"{prefix}_MODELS").split(",") if m.strip()]
        if not models:
            result = api.call("POST", "/api/channel/fetch_models", {"type": channel_type, "key": key})
            if not result.get("success"):
                print(f"  !! {name}: cannot list models with this key: {result.get('message')}")
                continue
            upstream = sorted(set(result["data"]))
            models = [m for m in upstream if m in priced]
            skipped = [m for m in upstream if m not in priced]
            if skipped:
                print(f"  {name}: {len(skipped)} models have no built-in price and were not listed: {', '.join(skipped)}")
                print(f"    to list some of them, price them in the console and set {prefix}_MODELS")
        if not models:
            print(f"  !! {name}: no models to list, channel not created")
            continue
        api.ok("POST", "/api/channel/", {"mode": "single", "channel": {
            "name": name, "type": channel_type, "key": key,
            "models": ",".join(models), "group": ",".join(GROUPS),
        }})
        print(f"  channel {name} created with {len(models)} models")


def configure_payment(api, options):
    credit_usd = env("NEW_USER_CREDIT_USD")
    if credit_usd:
        quota_per_unit = float(options.get("QuotaPerUnit") or 500000)
        api.set_option("QuotaForNewUser", str(round(float(credit_usd) * quota_per_unit)))
    amounts = env("TOPUP_AMOUNTS")
    if amounts:
        api.set_option("payment_setting.amount_options", json.dumps([int(a) for a in amounts.split(",")]))

    secret, webhook, price = env("STRIPE_API_SECRET"), env("STRIPE_WEBHOOK_SECRET"), env("STRIPE_PRICE_ID")
    if not (secret or webhook or price):
        return
    if not secret.startswith(("sk_", "rk_")):
        fail("STRIPE_API_SECRET must be a Stripe secret key (sk_... or rk_...)")
    if not webhook.startswith("whsec_"):
        fail("STRIPE_WEBHOOK_SECRET must be a webhook signing secret (whsec_...)")
    if not price.startswith("price_"):
        fail("STRIPE_PRICE_ID must be a Stripe price ID (price_...)")
    api.set_option("StripeApiSecret", secret)
    api.set_option("StripeWebhookSecret", webhook)
    api.set_option("StripePriceId", price)
    # Checkout charges the Stripe price times the credit amount; the unit price
    # only drives the amount the top-up page shows, so it must match that price.
    api.set_option("StripeUnitPrice", env("STRIPE_UNIT_PRICE", "1"))
    api.set_option("StripeMinTopUp", env("STRIPE_MIN_TOPUP", "5"))
    print(f"  Stripe ({'test' if '_test_' in secret else 'live'} mode); webhook URL: {api.base_url}/api/stripe/webhook")
    if options.get("payment_setting.compliance_confirmed") != "true":
        print("  !! Payments stay hidden until an admin confirms the compliance terms in the console's payment settings.")


def configure_registration(api, options):
    smtp_server = env("SMTP_SERVER")
    if smtp_server:
        port = env("SMTP_PORT", "465")
        account = env("SMTP_ACCOUNT")
        api.set_option("EmailProvider", "smtp")
        api.set_option("SMTPServer", smtp_server)
        api.set_option("SMTPPort", port)
        api.set_option("SMTPAccount", account)
        api.set_option("SMTPFrom", env("SMTP_FROM", account))
        api.set_option("SMTPToken", env("SMTP_PASSWORD"))
        # 465 is implicit TLS, 587 upgrades with STARTTLS (common/email.go).
        api.set_option("SMTPSSLEnabled", str(port == "465").lower())
        api.set_option("SMTPStartTLSEnabled", str(port == "587").lower())
    smtp_ready = bool(smtp_server or options.get("SMTPServer"))

    verification = env_flag("EMAIL_VERIFICATION")
    if verification and not smtp_ready:
        print("  !! Email verification not turned on: it needs SMTP_SERVER, or nobody could register.")
        verification = None
    if verification is not None:
        api.set_option("EmailVerificationEnabled", str(verification).lower())
    alias_restriction = env_flag("EMAIL_ALIAS_RESTRICTION")
    if alias_restriction is not None:
        api.set_option("EmailAliasRestrictionEnabled", str(alias_restriction).lower())

    site_key, secret_key = env("TURNSTILE_SITE_KEY"), env("TURNSTILE_SECRET_KEY")
    if bool(site_key) != bool(secret_key):
        fail("set both TURNSTILE_SITE_KEY and TURNSTILE_SECRET_KEY, or neither")
    if site_key:
        api.set_option("TurnstileSiteKey", site_key)
        api.set_option("TurnstileSecretKey", secret_key)
        api.set_option("TurnstileCheckEnabled", "true")
        if not env("ADMIN_ACCESS_TOKEN"):
            print("  Turnstile is on: password sign-in now needs a human check, so run this script"
                  " with ADMIN_ACCESS_TOKEN from now on (see README).")

    per_minute = env("RATE_LIMIT_PER_MINUTE")
    if per_minute == "0":
        api.set_option("ModelRequestRateLimitEnabled", "false")
    elif per_minute:
        if not per_minute.isdigit():
            fail("RATE_LIMIT_PER_MINUTE must be a whole number")
        # Per user: at most N model requests a minute, failed ones included.
        api.set_option("ModelRequestRateLimitDurationMinutes", "1")
        api.set_option("ModelRequestRateLimitCount", per_minute)
        api.set_option("ModelRequestRateLimitSuccessCount", per_minute)
        api.set_option("ModelRequestRateLimitEnabled", "true")

    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    if (options.get("RegisterEnabled") == "true" and int(options.get("QuotaForNewUser") or 0) > 0
            and options.get("EmailVerificationEnabled") != "true" and options.get("TurnstileCheckEnabled") != "true"):
        print("  !! New accounts get free credit, but registration has neither email verification nor Turnstile:"
              " scripts can register accounts in bulk to collect it.")


def configure_tiers(api):
    # Each group pays the official price x its markup. Users are in "default"
    # until an admin moves them to vip or svip (console: 用户 -> edit -> 分组).
    markups = tier_markups()
    for group in GROUPS[1:]:
        if markups[group] > markups["default"]:
            print(f"  !! {group} pays more than default ({markups[group]} > {markups['default']})")
    api.set_option("GroupRatio", json.dumps(markups))
    # By default the gateway lets every user pick "vip" for their API keys, which
    # would hand everyone the vip price. Only "default" is offered; a vip or svip
    # user is offered their own group as well.
    api.set_option("UserUsableGroups", json.dumps({"default": "Default group"}))

    limits = {}
    for group in GROUPS[1:]:
        value = env(f"{group.upper()}_RATE_LIMIT_PER_MINUTE")
        if value:
            if not value.isdigit():
                fail(f"{group.upper()}_RATE_LIMIT_PER_MINUTE must be a whole number")
            # [requests, successful requests] per minute. The gateway always
            # applies the second number, so "no limit" (0) needs a huge one.
            limits[group] = [int(value), int(value) or 1_000_000]
    if limits:
        api.set_option("ModelRequestRateLimitGroup", json.dumps(limits))
        if env("RATE_LIMIT_PER_MINUTE") == "0":
            print("  !! RATE_LIMIT_PER_MINUTE=0 turns rate limiting off, tier limits included")


def configure_alerts(api, options):
    # Disable a channel whose upstream keeps failing, and re-test the disabled
    # ones every 10 minutes so they come back on their own. Only auto-disabled
    # channels are tested, so healthy channels cost no test requests.
    api.set_option("AutomaticDisableChannelEnabled", "true")
    api.set_option("AutomaticEnableChannelEnabled", "true")
    api.set_option("monitor_setting.channel_test_mode", "passive_recovery")
    api.set_option("monitor_setting.auto_test_channel_minutes", "10")
    api.set_option("monitor_setting.auto_test_channel_enabled", "true")

    alert_email = env("ALERT_EMAIL")
    if not alert_email:
        return
    current = json.loads(api.ok("GET", "/api/user/self").get("setting") or "{}")
    # The settings form replaces these fields too, so send their saved values back.
    api.ok("PUT", "/api/user/setting", {
        "notify_type": "email",
        "notification_email": alert_email,
        "channel_notify_enabled": True,
        "quota_warning_threshold": current.get("quota_warning_threshold", 0),
        "accept_unset_model_ratio_model": current.get("accept_unset_model_ratio_model", False),
        "record_ip_log": current.get("record_ip_log", False),
    })
    print(f"  channel notices for the admin go to {alert_email}")
    if not (env("SMTP_SERVER") or options.get("SMTPServer")):
        print("  !! No SMTP server is set, so the gateway cannot send these emails.")


def configure_reminders(api, options):
    # The gateway emails a user once when a charge takes their balance below the
    # threshold, and again only after a top-up lifts it back above. Users can
    # change the threshold or turn it off in their own settings.
    usd = env("LOW_BALANCE_REMINDER_USD")
    if not usd:
        return
    if float(usd) <= 0:
        api.set_option("QuotaRemindEnabled", "false")
        return
    per_unit = float(options.get("QuotaPerUnit") or 500000)
    api.set_option("QuotaRemindThreshold", str(int(float(usd) * per_unit)))
    api.set_option("QuotaRemindEnabled", "true")
    print(f"  users are emailed when their balance drops below ${float(usd):g}")
    if not (env("SMTP_SERVER") or options.get("SMTPServer")):
        print("  !! No SMTP server is set, so the gateway cannot send these emails.")


def configure_invitations(api, options):
    inviter, invitee = env("INVITER_CREDIT_USD"), env("INVITEE_CREDIT_USD")
    if not (inviter or invitee):
        return
    quota_per_unit = float(options.get("QuotaPerUnit") or 500000)
    for key, usd in (("QuotaForInviter", inviter), ("QuotaForInvitee", invitee)):
        if not usd:
            continue
        value = str(round(float(usd) * quota_per_unit))
        result = api.call("PUT", "/api/option/", {"key": key, "value": value})
        if not result.get("success"):
            print(f"  !! {key} not set: {result.get('message')}")
            continue
        print(f"  set {key} = {value}")
    # The gateway credits both sides as soon as the invited account is created.
    current = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    if current.get("EmailVerificationEnabled") != "true" or current.get("TurnstileCheckEnabled") != "true":
        print("  !! Invitation rewards are paid at sign-up: without email verification and Turnstile,"
              " one person can invite their own fake accounts to collect them.")


def publish_content(api):
    content_dir = Path(__file__).resolve().parent / "content"
    values = {
        "SITE_NAME": env("SITE_NAME", "Talking Hub"),
        "DOMAIN": env("DOMAIN"),
        "COMPANY_NAME": env("COMPANY_NAME"),
        "CONTACT_EMAIL": env("CONTACT_EMAIL"),
        "EFFECTIVE_DATE": env("EFFECTIVE_DATE", date.today().isoformat()),
        "YEAR": str(date.today().year),
    }
    # CONTENT_LANGUAGES=en,zh publishes about.en.md, then about.md (Chinese),
    # on one page: the gateway keeps a single copy of each page.
    languages = [lang.strip() for lang in env("CONTENT_LANGUAGES", "zh").split(",") if lang.strip()]
    for file_name, option in CONTENT_FILES:
        base = Path(file_name)
        parts, missing, left = [], [], set()
        for lang in languages:
            name = file_name if lang == "zh" else f"{base.stem}.{lang}{base.suffix}"
            path = content_dir / name
            if not path.exists():
                missing.append(name)
                continue
            # HTML comments are notes for whoever edits the file, not for visitors.
            text = re.sub(r"<!--.*?-->", "", path.read_text(), flags=re.DOTALL).strip()
            text = re.sub(r"\{\{(\w+)\}\}", lambda m: values.get(m.group(1)) or m.group(0), text)
            left.update(re.findall(r"\{\{\w+\}\}", text))
            if text:
                parts.append(text)
            elif len(languages) == 1:
                parts.append("")
        if not parts:
            continue
        if missing:
            print(f"  !! content/{file_name}: no {', '.join(missing)}, published the other languages only")
        if left:
            print(f"  !! content/{file_name} not published: fill in {', '.join(sorted(left))}")
            continue
        separator = "\n<br>\n" if base.suffix == ".html" else "\n\n---\n\n"
        text = separator.join(parts)
        api.ok("PUT", "/api/option/", {"key": option, "value": text})
        print(f"  published content/{file_name} ({', '.join(languages)})" if text else f"  cleared {option} (built-in page)")


def check_admin_security(api):
    # A stolen admin password would give away every provider key and user balance.
    two_fa = api.call("GET", "/api/user/2fa/status")
    passkey = api.call("GET", "/api/user/passkey")
    if not (two_fa.get("success") and passkey.get("success")):
        message = two_fa.get("message") or passkey.get("message")
        print(f"  !! Could not check the admin's two-factor login ({message}). With ADMIN_ACCESS_TOKEN,")
        print("     give the token the 账户安全 (Account security) read scope.")
        return
    if (two_fa.get("data") or {}).get("enabled") or (passkey.get("data") or {}).get("enabled"):
        print("  the admin account signs in with two-factor authentication or a passkey")
    else:
        print("  !! The admin account signs in with a password alone. Turn on two-factor")
        print("     authentication in the console: 安全 → 两步验证 (see README).")


def report_unpriced_models(api, options):
    ratios = json.loads(options.get("ModelRatio") or "{}")
    unpriced = sorted(
        item["model_name"] for item in api.ok("GET", "/api/pricing")
        if item.get("quota_type") == 0
        and not item.get("billing_expr")
        and item.get("model_ratio") == UNPRICED_PLACEHOLDER_RATIO
        and item["model_name"] not in ratios
    )
    if unpriced:
        print(f"  !! {len(unpriced)} listed models have no price and will refuse requests: {', '.join(unpriced)}")
    else:
        print("  every listed model has a price")


def sign_in(create_admin=False):
    """Api for BASE_URL (or https://DOMAIN), signed in with ADMIN_ACCESS_TOKEN or
    ADMIN_USER / ADMIN_PASSWORD (asked for when not set)."""
    base_url = env("BASE_URL") or (f"https://{env('DOMAIN')}" if env("DOMAIN") else "")
    if not base_url:
        fail("set BASE_URL (or DOMAIN in .env), e.g. BASE_URL=https://api.example.com")
    api = Api(base_url)
    access_token = env("ADMIN_ACCESS_TOKEN")
    if access_token:
        api.headers["Authorization"] = f"Bearer {access_token}"
    else:
        user = env("ADMIN_USER", "admin")
        password = env("ADMIN_PASSWORD") or getpass.getpass(f"Admin password for {user}: ")
        if create_admin:
            setup_admin(api, user, password)
        login(api, user, password)
    return api, base_url


def main():
    load_env_file()
    api, base_url = sign_in(create_admin=True)

    print("Site settings")
    api.set_option("SystemName", env("SITE_NAME", "Talking Hub"))
    api.set_option("Logo", env("SITE_LOGO", f"{base_url}/talking-hub-logo.png"))
    api.set_option("ServerAddress", base_url)

    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    print("Channels")
    add_channels(api, options)
    print("Payment")
    configure_payment(api, options)
    print("Registration")
    configure_registration(api, options)
    print("User tiers")
    configure_tiers(api)
    print("Alerts")
    configure_alerts(api, options)
    configure_reminders(api, options)
    print("Invitations")
    configure_invitations(api, options)
    print("Pages")
    publish_content(api)
    print("Prices")
    report_unpriced_models(api, options)
    print("Admin account")
    check_admin_security(api)
    print("Done.")


if __name__ == "__main__":
    main()
