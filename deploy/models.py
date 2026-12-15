#!/usr/bin/env python3
"""Keeps the listed models and their prices up to date.

    ./models.py                       check (changes nothing)
    ./models.py --mail                check, and email ALERT_EMAIL when something needs attention
    ./models.py add MODEL...          list these upstream models on their channel
    ./models.py add --all-priced      list every new upstream model that already has a price
    ./models.py apply-prices [MODEL...]   take the official price (all listed models that differ, by default)

The check reports, for every enabled channel:
  - models the provider now offers that the channel does not list (new models),
    split into those that have a price and those that would need one first;
  - listed models the provider no longer offers (requests to them fail);
  - listed models with no price (requests to them are refused);
  - listed models whose price differs from the official price list
    (PRICE_SOURCE_URL, by default the one the console's "upstream ratio sync" uses).
Prices are compared as the gateway stores them: ratios to its base unit, not dollars.

Signs in with MODELS_ACCESS_TOKEN when it is set (for cron), otherwise like
bootstrap.py (ADMIN_ACCESS_TOKEN, or ADMIN_USER / ADMIN_PASSWORD).
"""

import json
import os
import sys

from bootstrap import env, fail, load_env_file, priced_model_names, sign_in

OFFICIAL_PRICES = "https://basellm.github.io/llm-metadata/api/newapi/ratio_config-v1-base.json"
SOURCE_NAME = "official"
# Price field in the comparison -> option that stores it.
PRICE_OPTIONS = {
    "model_ratio": "ModelRatio",
    "completion_ratio": "CompletionRatio",
    "cache_ratio": "CacheRatio",
    "create_cache_ratio": "CreateCacheRatio",
    "image_ratio": "ImageRatio",
    "audio_ratio": "AudioRatio",
    "audio_completion_ratio": "AudioCompletionRatio",
    "model_price": "ModelPrice",
}


def channels(api):
    items = api.ok("GET", "/api/channel/search?keyword=&page_size=1000")["items"]
    return [c for c in items if c.get("status") == 1]


def listed(channel):
    return [m for m in (channel.get("models") or "").split(",") if m]


def upstream_models(api, channel):
    result = api.call("GET", f"/api/channel/fetch_models/{channel['id']}")
    return set(result["data"]) if result.get("success") else None


def price_differences(api, models):
    """{model: {field: (current, official)}} for the given models, numeric fields only."""
    url = env("PRICE_SOURCE_URL", OFFICIAL_PRICES)
    result = api.ok("POST", "/api/ratio_sync/fetch", {
        "upstreams": [{"name": SOURCE_NAME, "base_url": url, "endpoint": url}], "timeout": 20,
    })
    for test in result.get("test_results") or []:
        if test.get("status") != "success":
            fail(f"cannot read the price list {url}: {test.get('error')}")
    differences = {}
    for model, fields in (result.get("differences") or {}).items():
        if model not in models:
            continue
        for field, item in fields.items():
            official = (item.get("upstreams") or {}).get(SOURCE_NAME)
            if field in PRICE_OPTIONS and isinstance(official, (int, float)) and not isinstance(official, bool):
                differences.setdefault(model, {})[field] = (item.get("current"), official)
            elif field not in PRICE_OPTIONS and official not in (None, "same"):
                # A billing expression or mode: shown, but changed only in the console.
                differences.setdefault(model, {})[field] = (item.get("current"), official)
    return differences


def check(api):
    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    priced = priced_model_names(options)
    lines, all_listed = [], set()
    for channel in channels(api):
        models = set(listed(channel))
        all_listed |= models
        upstream = upstream_models(api, channel)
        name = channel["name"]
        if upstream is None:
            lines.append(f"!! {name}: cannot list the provider's models (check the key)")
            continue
        new = sorted(upstream - models)
        new_priced = [m for m in new if m in priced]
        new_unpriced = [m for m in new if m not in priced]
        retired = sorted(models - upstream)
        unpriced = sorted(m for m in models if m not in priced)
        if new_priced:
            lines.append(f"{name}: {len(new_priced)} new models with a price: {', '.join(new_priced)}")
            lines.append(f"   list them with: ./models.py add {' '.join(new_priced)}")
        if new_unpriced:
            lines.append(f"{name}: {len(new_unpriced)} new models without a price: {', '.join(new_unpriced)}")
        if retired:
            lines.append(f"!! {name}: the provider no longer offers {', '.join(retired)}; remove them from the channel")
        if unpriced:
            lines.append(f"!! {name}: listed without a price (requests are refused): {', '.join(unpriced)}")
    differences = price_differences(api, all_listed)
    for model in sorted(differences):
        changes = ", ".join(f"{field} {current} -> {official}"
                            for field, (current, official) in sorted(differences[model].items()))
        lines.append(f"!! price of {model} differs from the official list: {changes}")
    if differences:
        lines.append("   take the official prices with: ./models.py apply-prices")
    return lines


def add(api, names, all_priced):
    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    priced = priced_model_names(options)
    wanted = set(names)
    for channel in channels(api):
        upstream = upstream_models(api, channel)
        if upstream is None:
            continue
        current = listed(channel)
        new = [m for m in sorted(upstream - set(current)) if (m in wanted) or (all_priced and m in priced)]
        if not new:
            continue
        unpriced = [m for m in new if m not in priced]
        if unpriced:
            print(f"  !! {', '.join(unpriced)} {'has' if len(unpriced) == 1 else 'have'} no price: "
                  "requests will be refused until you price them in the console")
        full = api.ok("GET", f"/api/channel/{channel['id']}")
        # Only the model list changes; the key stays as stored when none is sent.
        update = {"id": full["id"], "name": full["name"], "type": full["type"],
                  "models": ",".join(current + new), "group": full.get("group") or "default"}
        api.ok("PUT", "/api/channel/", update)
        wanted -= set(new)
        print(f"  {channel['name']}: listed {', '.join(new)}")
    if wanted:
        print(f"  !! not offered by any enabled channel's provider: {', '.join(sorted(wanted))}")


def apply_prices(api, names):
    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    all_listed = {m for channel in channels(api) for m in listed(channel)}
    targets = set(names) if names else all_listed
    differences = price_differences(api, targets)
    if not differences:
        print("  every chosen model already has the official price")
        return
    updated = {}
    for model, fields in sorted(differences.items()):
        for field, (current, official) in fields.items():
            if field not in PRICE_OPTIONS:
                print(f"  !! {model}: {field} differs; change it in the console (billing expression)")
                continue
            option = PRICE_OPTIONS[field]
            if option not in updated:
                updated[option] = json.loads(options.get(option) or "{}")
            updated[option][model] = official
            print(f"  {model}: {field} {current} -> {official}")
    for option, values in updated.items():
        api.ok("PUT", "/api/option/", {"key": option, "value": json.dumps(values)})


def main():
    load_env_file()
    if env("MODELS_ACCESS_TOKEN"):
        os.environ["ADMIN_ACCESS_TOKEN"] = env("MODELS_ACCESS_TOKEN")
    args = sys.argv[1:]
    command = args[0] if args and not args[0].startswith("--") else "check"
    rest = [a for a in args[1:] if not a.startswith("--")] if command != "check" else []
    api, base_url = sign_in()
    if command == "add":
        if not rest and "--all-priced" not in args:
            fail("name the models to add, or use --all-priced")
        add(api, rest, "--all-priced" in args)
    elif command == "apply-prices":
        apply_prices(api, rest)
    elif command == "check":
        lines = check(api)
        print("\n".join(lines) if lines else "All listed models are offered, priced, and at the official price.")
        if "--mail" in args and lines:
            from monitor import send_mail
            send_mail("Models and prices to review", "\n".join(lines) + f"\n\n{base_url}")
    else:
        fail(f"unknown command {command}; see ./models.py --help")


if __name__ == "__main__":
    if "--help" in sys.argv[1:] or "-h" in sys.argv[1:]:
        print(__doc__)
    else:
        main()
