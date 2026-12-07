#!/usr/bin/env python3
"""Initialises and configures a Talking Hub instance through its admin API.

    ./bootstrap.py

Every setting comes from the environment or, when not set there, from the
.env file next to this script (see .env.example). Safe to run again: options
are written again, channels that already exist (same name) are left alone.

Steps:
  1. create the root admin if the instance is not set up yet
  2. site name, server address, the markup (group ratio) for every group
  3. one channel per provider key given (DeepSeek, OpenAI, Anthropic, Gemini)
  4. new-user credit and top-up amounts, if given
  5. Stripe, if its keys are given
  6. report every listed model that has no price, because those cannot be called
"""

import getpass
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

GROUPS = ["default", "vip", "svip"]

# name, channel type (constant/channel.go), env prefix
PROVIDERS = [
    ("DeepSeek", 43, "DEEPSEEK"),
    ("OpenAI", 1, "OPENAI"),
    ("Anthropic", 14, "ANTHROPIC"),
    ("Gemini", 24, "GEMINI"),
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
        shown = "***" if key.endswith(("Secret", "Key")) else value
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
        fail(f"login failed: {reason}")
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


def main():
    load_env_file()
    base_url = env("BASE_URL") or (f"https://{env('DOMAIN')}" if env("DOMAIN") else "")
    if not base_url:
        fail("set BASE_URL (or DOMAIN in .env), e.g. BASE_URL=https://api.example.com")
    user = env("ADMIN_USER", "admin")
    password = env("ADMIN_PASSWORD") or getpass.getpass(f"Admin password for {user}: ")

    api = Api(base_url)
    setup_admin(api, user, password)
    login(api, user, password)

    print("Site settings")
    markup = float(env("MARKUP_RATIO", "1.2"))
    api.set_option("SystemName", env("SITE_NAME", "Talking Hub"))
    api.set_option("ServerAddress", base_url)
    # Every group pays the official price x MARKUP_RATIO.
    api.set_option("GroupRatio", json.dumps({group: markup for group in GROUPS}))

    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    print("Channels")
    add_channels(api, options)
    print("Payment")
    configure_payment(api, options)
    print("Prices")
    report_unpriced_models(api, options)
    print("Done.")


if __name__ == "__main__":
    main()
