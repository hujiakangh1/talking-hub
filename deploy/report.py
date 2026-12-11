#!/usr/bin/env python3
"""Emails ALERT_EMAIL a report of the previous day (Singapore time).

    ./report.py            send yesterday's report; run it from cron every morning (see README)
    ./report.py --print    print it instead of sending it
    ./report.py 2026-12-01 report on that day

The figures come straight from the PostgreSQL database of this compose stack.
Credit consumed is what users were charged in credit, free sign-up and
invitation credit included, so it is not cash. The upstream cost is an
estimate: the credit each tier consumed divided by that tier's markup.

monitor.py also calls cost_problems() here every few minutes, and writes the
ops panel with write_panel().
"""

import csv
import html
import io
import subprocess
import sys
import time as clock
from datetime import date, datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from bootstrap import GROUPS, env, fail, load_env_file, tier_markups

HERE = Path(__file__).resolve().parent
TIMEZONE = ZoneInfo("Asia/Singapore")
PANEL_DIR = HERE / "data" / "ops"


def query(sql):
    result = subprocess.run(
        ["docker", "compose", "exec", "-T", "postgres",
         "psql", "-U", "talkinghub", "-d", "talkinghub", "--csv", "-v", "ON_ERROR_STOP=1", "-c", sql],
        cwd=HERE, capture_output=True, text=True,
    )
    if result.returncode != 0:
        fail(f"query failed: {result.stderr.strip()}")
    return list(csv.DictReader(io.StringIO(result.stdout)))


def quota_per_unit():
    stored = query("SELECT value FROM options WHERE key = 'QuotaPerUnit'")
    return float(stored[0]["value"] if stored else 500000)


def consumption_by_group(start, end):
    """Credit (quota units) consumed per group in [start, end), refunds deducted."""
    rows = query(f"""
        SELECT "group", coalesce(sum(quota) FILTER (WHERE type = 2), 0)
                        - coalesce(sum(quota) FILTER (WHERE type = 6), 0) AS quota
        FROM logs WHERE type IN (2, 6) AND created_at BETWEEN {start} AND {end - 1}
        GROUP BY "group" """)
    return {row["group"] or "default": float(row["quota"]) for row in rows}


def upstream_cost(by_group, markups):
    return sum(quota / markups.get(group, markups["default"]) for group, quota in by_group.items())


def upgrade_candidates():
    """Users whose top-ups have reached VIP_TOPUP_USD or SVIP_TOPUP_USD but who are still in a lower tier."""
    lines = []
    for rank, group in enumerate(GROUPS[1:], start=1):
        threshold = env(f"{group.upper()}_TOPUP_USD")
        if not threshold:
            continue
        lower = ", ".join(f"'{g}'" for g in GROUPS[:rank])
        rows = query(f"""
            SELECT u.id, u.username, u."group", sum(t.money) AS paid
            FROM users u JOIN top_ups t ON t.user_id = u.id AND t.status = 'success'
            WHERE u.deleted_at IS NULL AND u."group" IN ({lower})
            GROUP BY u.id, u.username, u."group"
            HAVING sum(t.money) >= {float(threshold)}
            ORDER BY paid DESC LIMIT 20""")
        for row in rows:
            lines.append(f"  {row['username']} (id {row['id']}, {row['group']}): "
                         f"{float(row['paid']):.2f} paid -> {group}")
    return lines


def build_report(day, title="Report for"):
    start = int(datetime.combine(day, time.min, TIMEZONE).timestamp())
    end = start + 86400
    window = f"BETWEEN {start} AND {end - 1}"
    per_unit = quota_per_unit()
    markups = tier_markups()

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
               count(*) FILTER (WHERE type = 5) AS errors
        FROM logs WHERE created_at {window}""")[0]
    models = query(f"""
        SELECT model_name, count(*) AS requests, sum(quota) AS quota,
               sum(prompt_tokens) AS prompt_tokens, sum(completion_tokens) AS completion_tokens
        FROM logs WHERE type = 2 AND created_at {window}
        GROUP BY model_name ORDER BY sum(quota) DESC""")
    by_group = consumption_by_group(start, end)

    def usd(quota):
        return float(quota) / per_unit

    consumed = usd(sum(by_group.values()))
    cost = usd(upstream_cost(by_group, markups))
    lines = [
        f"{title} {day.isoformat()} (Asia/Singapore)",
        "",
        f"New users          {users['new_users']}   (total {users['total_users']})",
        f"Active users       {activity['active_users']}",
        f"Top-ups            {topups['orders']} orders from {topups['payers']} users, {float(topups['money']):.2f} paid",
        f"Requests           {activity['requests']}   (error log entries: {activity['errors']})",
        f"Credit consumed    ${consumed:.2f}   (refunds already deducted)",
        f"Upstream cost      ${cost:.2f}   (estimate: each tier's credit / its markup)",
        f"Gross margin       ${consumed - cost:.2f}",
        f"Users' balance     ${usd(users['balance']):.2f}   (credit not yet spent)",
        "",
        f"{'Tier':<12}{'Markup':>8}{'Credit $':>12}{'Cost $':>12}",
    ]
    for group in sorted(by_group, key=lambda g: -by_group[g]):
        markup = markups.get(group, markups["default"])
        lines.append(f"{group:<12}{markup:>8}{usd(by_group[group]):>12.2f}{usd(by_group[group]) / markup:>12.2f}")
    if not by_group:
        lines.append("(no requests)")
    lines += ["", f"{'Model':<36}{'Requests':>10}{'Credit $':>12}{'Input tok':>14}{'Output tok':>14}"]
    for m in models:
        lines.append(f"{m['model_name'][:35]:<36}{m['requests']:>10}{usd(m['quota']):>12.2f}"
                     f"{int(m['prompt_tokens']):>14,}{int(m['completion_tokens']):>14,}")
    if not models:
        lines.append("(no requests)")
    candidates = upgrade_candidates()
    if candidates:
        lines += ["", "Users whose top-ups reached a higher tier (console: 用户 -> edit -> 分组):"] + candidates
    return "\n".join(lines)


def cost_problems(now=None):
    """Lines for monitor.py: "!!" lines are problems, the others are information."""
    now = int(now or clock.time())
    per_unit = quota_per_unit()
    markups = tier_markups()
    lines = []

    # Upstream balances. The gateway queries them every CHANNEL_UPDATE_FREQUENCY
    # minutes for the providers that offer it (DeepSeek, among others); a channel
    # whose query fails keeps an old time and is left out here.
    floor = float(env("UPSTREAM_BALANCE_ALERT_USD", "10"))
    channels = query(f"""
        SELECT c.id, c.name, c.balance, c.balance_updated_time,
               coalesce((SELECT sum(l.quota) FROM logs l
                         WHERE l.channel_id = c.id AND l.type = 2 AND l.created_at >= {now - 7 * 86400}), 0) AS week_quota
        FROM channels c
        WHERE c.status = 1 AND c.balance_updated_time >= {now - 6 * 3600}
        ORDER BY c.balance""")
    for channel in channels:
        balance = float(channel["balance"])
        daily = float(channel["week_quota"]) / per_unit / markups["default"] / 7
        days = ""
        if daily > 0:
            left = balance / daily
            days = f", about {left:.1f} days at last week's usage" if left < 10 else f", about {left:.0f} days at last week's usage"
        line = f"upstream balance of {channel['name']}: ${balance:.2f}{days}"
        if balance < floor:
            lines.append(f"!! {line} (below ${floor:g}): top it up with the provider")
        else:
            lines.append(line)

    # Spend in the last 24 hours against the average day of the week before.
    last_day = sum(consumption_by_group(now - 86400, now).values()) / per_unit
    week_before = sum(consumption_by_group(now - 8 * 86400, now - 86400).values()) / per_unit / 7
    factor = float(env("SPEND_SPIKE_FACTOR", "3"))
    minimum = float(env("SPEND_SPIKE_MIN_USD", "20"))
    line = f"credit consumed in the last 24h: ${last_day:.2f} (average day before: ${week_before:.2f})"
    if factor > 0 and last_day >= minimum and week_before > 0 and last_day > factor * week_before:
        lines.append(f"!! {line}, over {factor:g}x the usual")
    else:
        lines.append(line)

    # Any single user spending a lot in a day: a leaked key or a runaway script.
    per_user = float(env("USER_DAILY_ALERT_USD", "50"))
    if per_user > 0:
        heavy = query(f"""
            SELECT u.username, l.user_id, sum(l.quota) AS quota
            FROM logs l LEFT JOIN users u ON u.id = l.user_id
            WHERE l.type = 2 AND l.created_at >= {now - 86400}
            GROUP BY u.username, l.user_id
            HAVING sum(l.quota) >= {per_user * per_unit}
            ORDER BY sum(l.quota) DESC LIMIT 10""")
        for row in heavy:
            lines.append(f"!! user {row['username']} (id {row['user_id']}) consumed "
                         f"${float(row['quota']) / per_unit:.2f} in the last 24h (alert at ${per_user:g})")
    return lines


def write_panel(status_text, cost_text):
    """Writes data/ops/index.html, the page Caddy serves at /ops/ behind a password."""
    today = datetime.now(TIMEZONE).date()
    try:
        today_report = build_report(today, "So far today,")
        yesterday_report = build_report(today - timedelta(days=1))
    except SystemExit:
        today_report = yesterday_report = "(the database could not be read)"

    def block(text):
        rows = []
        for line in text.splitlines():
            escaped = html.escape(line)
            rows.append(f'<span class="bad">{escaped}</span>' if line.startswith("!!") else escaped)
        return "<pre>" + "\n".join(rows) + "</pre>"

    problems = [line[3:] for line in (cost_text + "\n" + status_text).splitlines() if line.startswith("!!")]
    if problems:
        items = "".join(f"<li>{html.escape(problem)}</li>" for problem in problems)
        summary = f'<p class="bad">{len(problems)} problem(s)</p><ul class="bad">{items}</ul>'
    else:
        summary = '<p class="good">All checks pass</p>'
    page = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="300">
<meta name="robots" content="noindex">
<title>{html.escape(env('SITE_NAME', 'Talking Hub'))} ops</title>
<style>
body {{ font: 15px/1.4 system-ui, sans-serif; margin: 0 auto; max-width: 960px; padding: 12px; color: #1d1d1f; }}
pre {{ background: #f5f5f7; padding: 10px; overflow-x: auto; font-size: 12px; }}
.bad {{ color: #b3261e; font-weight: 600; }} li {{ margin: 4px 0; }} .good {{ color: #1b7f3b; font-weight: 600; }}
</style></head><body>
<h1>{html.escape(env('SITE_NAME', 'Talking Hub'))} ops</h1>
<p>Updated {datetime.now(TIMEZONE).strftime('%Y-%m-%d %H:%M')} (Asia/Singapore), every 5 minutes.</p>
{summary}
<h2>Costs and balances</h2>{block(cost_text)}
<h2>Today</h2>{block(today_report)}
<h2>Yesterday</h2>{block(yesterday_report)}
<h2>Server</h2>{block(status_text)}
</body></html>
"""
    PANEL_DIR.mkdir(parents=True, exist_ok=True)
    temporary = PANEL_DIR / "index.html.tmp"
    temporary.write_text(page)
    temporary.replace(PANEL_DIR / "index.html")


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
    from monitor import send_mail
    send_mail(f"Daily report {day.isoformat()}", report)
    print(f"Report for {day.isoformat()} sent to {env('ALERT_EMAIL')}.")


if __name__ == "__main__":
    main()
