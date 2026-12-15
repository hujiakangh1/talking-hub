#!/usr/bin/env python3
"""Emails ALERT_EMAIL when the result of the checks changes.

    ./monitor.py           check once; run it from cron every 5 minutes (see README)
    ./monitor.py --test    send a test email

The checks are status.sh (server, backups, security) and the cost checks in
report.py (upstream balances, spend spikes, heavy users). Each run also
refreshes the ops panel (data/ops/index.html).

An alert goes out when a check starts failing, again every
ALERT_REPEAT_HOURS while one keeps failing, and once when all pass again.
Mail is sent straight from this host with the SMTP_* settings in .env, so it
still arrives when the gateway itself is down.
"""

import html
import json
import smtplib
import ssl
import subprocess
import sys
import time
from email.message import EmailMessage
from pathlib import Path

from bootstrap import env, fail, load_env_file
from report import cost_problems, write_panel

HERE = Path(__file__).resolve().parent
STATE_FILE = HERE / ".monitor-state"


def smtp_client():
    server, port = env("SMTP_SERVER"), int(env("SMTP_PORT", "465"))
    if not server:
        fail("set SMTP_SERVER in .env")
    context = ssl.create_default_context()
    if port == 465:
        client = smtplib.SMTP_SSL(server, port, context=context, timeout=30)
    else:
        client = smtplib.SMTP(server, port, timeout=30)
        if port == 587:
            client.starttls(context=context)
    if env("SMTP_ACCOUNT"):
        client.login(env("SMTP_ACCOUNT"), env("SMTP_PASSWORD"))
    return client


def build_mail(subject, body, recipient, monospace=False):
    message = EmailMessage()
    message["Subject"] = f"[{env('SITE_NAME', 'Talking Hub')}] {subject}"
    message["From"] = env("SMTP_FROM", env("SMTP_ACCOUNT"))
    message["To"] = recipient
    message.set_content(body)
    if monospace:
        # Reports are column-aligned text; the HTML part keeps them in a monospaced font.
        message.add_alternative(f"<pre>{html.escape(body)}</pre>", subtype="html")
    return message


def send_mail(subject, body):
    """Sends an alert or report to ALERT_EMAIL."""
    if not env("ALERT_EMAIL"):
        fail("set ALERT_EMAIL in .env")
    with smtp_client() as client:
        client.send_message(build_mail(subject, body, env("ALERT_EMAIL"), monospace=True))


def main():
    load_env_file()
    if sys.argv[1:] == ["--test"]:
        send_mail("Test alert", "monitor.py can send alerts to this address.")
        print(f"Test email sent to {env('ALERT_EMAIL')}.")
        return

    result = subprocess.run([str(HERE / "status.sh")], cwd=HERE, capture_output=True, text=True)
    status_text = result.stdout + result.stderr
    try:
        cost_text = "\n".join(cost_problems())
    except SystemExit:
        # report.query() exits when the database cannot be read; status.sh reports why.
        cost_text = "cost checks skipped: the database could not be read"
    write_panel(status_text, cost_text)
    healthy = result.returncode == 0 and not any(line.startswith("!!") for line in cost_text.splitlines())
    report = f"== Costs and balances\n{cost_text}\n\n{status_text}"
    state = json.loads(STATE_FILE.read_text()) if STATE_FILE.exists() else {"healthy": True, "alerted_at": 0}
    now = time.time()
    repeat_seconds = float(env("ALERT_REPEAT_HOURS", "6")) * 3600

    if not healthy and (state["healthy"] or now - state["alerted_at"] >= repeat_seconds):
        problems = "\n".join(line for line in report.splitlines() if line.startswith("!!"))
        send_mail("Service problem", f"{problems}\n\nFull report:\n\n{report}")
        state["alerted_at"] = now
    elif healthy and not state["healthy"]:
        send_mail("Service recovered", report)
    state["healthy"] = healthy
    STATE_FILE.write_text(json.dumps(state))
    print(time.strftime("%F %T"), "healthy" if healthy else "UNHEALTHY")


if __name__ == "__main__":
    main()
