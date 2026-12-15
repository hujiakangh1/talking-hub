#!/usr/bin/env python3
"""Load test: how many requests a second the gateway handles, and how fast.

    ./loadtest.py --key sk-xxx --model deepseek-chat
    ./loadtest.py --key sk-xxx --model deepseek-chat --requests 500 --concurrency 50

Sends REQUESTS small chat completions (a one-word answer, max_tokens 5) through
https://<DOMAIN>/v1 with up to CONCURRENCY in flight, then prints throughput,
latency percentiles and the errors seen. Every request is a real, billed
model call on the API key's account: use a cheap model and a key of your own.
The key's per-minute rate limit applies too; a 429 in the errors means it was
reached, not that the gateway is overloaded.
"""

import argparse
import json
import statistics
import sys
import threading
import time
import urllib.error
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

from bootstrap import env, fail, load_env_file


def one_request(url, key, model):
    body = json.dumps({
        "model": model,
        "messages": [{"role": "user", "content": "Reply with the single word OK."}],
        "max_tokens": 5,
    }).encode()
    request = urllib.request.Request(url, data=body, method="POST", headers={
        "Authorization": f"Bearer {key}", "Content-Type": "application/json",
    })
    started = time.perf_counter()
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            response.read()
            outcome = "ok"
    except urllib.error.HTTPError as error:
        outcome = f"HTTP {error.code}"
    except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
        outcome = f"network: {getattr(error, 'reason', error)}"
    return outcome, time.perf_counter() - started


def percentile(values, share):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(round(share * (len(ordered) - 1))))]


def main():
    load_env_file()
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--key", required=True, help="a user API key (sk-...)")
    parser.add_argument("--model", required=True, help="a cheap model the key can use")
    parser.add_argument("--requests", type=int, default=200)
    parser.add_argument("--concurrency", type=int, default=20)
    parser.add_argument("--base-url", default=env("BASE_URL") or (f"https://{env('DOMAIN')}" if env("DOMAIN") else ""))
    parser.add_argument("--yes", action="store_true", help="do not ask before sending")
    args = parser.parse_args()
    if not args.base_url:
        fail("set --base-url, or DOMAIN in .env")
    if args.requests < 1 or args.concurrency < 1:
        fail("--requests and --concurrency must be at least 1")

    url = args.base_url.rstrip("/") + "/v1/chat/completions"
    print(f"{args.requests} requests to {args.model} through {url}, {args.concurrency} at a time.")
    if not args.yes:
        if input("These are real, billed model calls. Type 'yes' to start: ").strip() != "yes":
            print("Cancelled.")
            return

    outcomes, latencies = Counter(), []
    lock = threading.Lock()
    done = 0

    def run(_):
        nonlocal done
        outcome, seconds = one_request(url, args.key, args.model)
        with lock:
            outcomes[outcome] += 1
            if outcome == "ok":
                latencies.append(seconds)
            done += 1
            if done % max(1, args.requests // 10) == 0:
                print(f"  {done}/{args.requests}", flush=True)

    started = time.perf_counter()
    with ThreadPoolExecutor(max_workers=args.concurrency) as pool:
        list(pool.map(run, range(args.requests)))
    elapsed = time.perf_counter() - started

    ok = outcomes.pop("ok", 0)
    print()
    print(f"Succeeded      {ok}/{args.requests} in {elapsed:.1f}s ({ok / elapsed:.1f} requests/s)")
    if latencies:
        print(f"Latency        p50 {percentile(latencies, 0.5):.2f}s   p95 {percentile(latencies, 0.95):.2f}s   "
              f"p99 {percentile(latencies, 0.99):.2f}s   mean {statistics.mean(latencies):.2f}s")
    for outcome, count in outcomes.most_common():
        print(f"Failed         {count} x {outcome}")
    sys.exit(0 if not outcomes else 1)


if __name__ == "__main__":
    main()
