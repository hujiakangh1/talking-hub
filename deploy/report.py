#!/usr/bin/env python3
"""Emails ALERT_EMAIL a report of the previous day (Singapore time).

    ./report.py            send yesterday's report; run it from cron every morning (see README)
    ./report.py --print    print it instead of sending it
    ./report.py 2026-12-01 report on that day

The figures come straight from the PostgreSQL database of this compose stack.
Credit consumed is what users were charged in credit, free sign-up and
invitation credit included, so it is not cash. The upstream cost is an
estimate: credit consumed divided by MARKUP_RATIO.
"""

import csv
import io
import subprocess
import sys
from datetime import date, datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from bootstrap import env, fail, load_env_file
from monitor import send_mail

HERE = Path(__file__).resolve().parent
TIMEZONE = ZoneInfo("Asia/Singapore")


def query(sql):
    result = subprocess.run(
        ["docker", "compose", "exec", "-T", "postgres",
         "psql", "-U", "talkinghub", "-d", "talkinghub", "--csv", "-v", "ON_ERROR_STOP=1", "-c", sql],
        cwd=HERE, capture_output=True, text=True,
    )
    if result.returncode != 0:
        fail(f"query failed: {result.stderr.strip()}")
    return list(csv.DictReader(io.StringIO(result.stdout)))


def build_report(day):
    start = int(datetime.combine(day, time.min, TIMEZONE).timestamp())
    end = start + 86400
    window = f"BETWEEN {start} AND {end - 1}"
    stored = query("SELECT value FROM options WHERE key = 'QuotaPerUnit'")
    quota_per_unit = float(stored[0]["value"] if stored else 500000)
    markup = float(env("MARKUP_RATIO", "1.2"))

    users = query(f"""
        SELECT count(*) FILTER (WHERE created_at {window}) AS new_users,
               count(*) FILTER (WHERE deleted_at IS NULL) AS total_users,
               coalesce(sum(quota) FILTER (WHERE deleted_at IS NULL), 0) AS balance
        FROM users""")[0]
    topups = query(f"""
        SELECT count(*) AS orders, count(DISTINCT user_id) AS payers, coalesce(sum(money), 0) AS money
        FROM top_ups WHERE status = 'success' AND complete_time {window}""")[0]
    activity = query(f"""
        SELECT count(*) FILTER (WHERE type = 2) AS requests,
               count(DISTINCT user_id) FILTER (WHERE type = 2) AS active_users,
               count(*) FILTER (WHERE type = 5) AS errors,
               coalesce(sum(quota) FILTER (WHERE type = 6), 0) AS refunded
        FROM logs WHERE created_at {window}""")[0]
    models = query(f"""
        SELECT model_name, count(*) AS requests, sum(quota) AS quota,
               sum(prompt_tokens) AS prompt_tokens, sum(completion_tokens) AS completion_tokens
        FROM logs WHERE type = 2 AND created_at {window}
        GROUP BY model_name ORDER BY sum(quota) DESC""")

    def usd(quota):
        return float(quota) / quota_per_unit

    consumed = sum(usd(m["quota"]) for m in models) - usd(activity["refunded"])
    cost = consumed / markup
    lines = [
        f"Report for {day.isoformat()} (Asia/Singapore)",
        "",
        f"New users          {users['new_users']}   (total {users['total_users']})",
        f"Active users       {activity['active_users']}",
        f"Top-ups            {topups['orders']} orders from {topups['payers']} users, {float(topups['money']):.2f} paid",
        f"Requests           {activity['requests']}   (error log entries: {activity['errors']})",
        f"Credit consumed    ${consumed:.2f}   (refunds already deducted)",
        f"Upstream cost      ${cost:.2f}   (estimate: consumed / {markup})",
        f"Gross margin       ${consumed - cost:.2f}",
        f"Users' balance     ${usd(users['balance']):.2f}   (credit not yet spent)",
        "",
        f"{'Model':<36}{'Requests':>10}{'Credit $':>12}{'Input tok':>14}{'Output tok':>14}",
    ]
    for m in models:
        lines.append(f"{m['model_name'][:35]:<36}{m['requests']:>10}{usd(m['quota']):>12.2f}"
                     f"{int(m['prompt_tokens']):>14,}{int(m['completion_tokens']):>14,}")
    if not models:
        lines.append("(no requests)")
    return "\n".join(lines)


def main():
    load_env_file()
    args = sys.argv[1:]
    to_stdout = "--print" in args
    days = [a for a in args if a != "--print"]
    day = date.fromisoformat(days[0]) if days else datetime.now(TIMEZONE).date() - timedelta(days=1)
    report = build_report(day)
    if to_stdout:
        print(report)
        return
    send_mail(f"Daily report {day.isoformat()}", report)
    print(f"Report for {day.isoformat()} sent to {env('ALERT_EMAIL')}.")


if __name__ == "__main__":
    main()
