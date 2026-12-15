#!/usr/bin/env python3
"""Emails users who have stopped using the service, inviting them back.

    ./recall.py            list who would be emailed (sends nothing)
    ./recall.py --send     email them

A user qualifies when their account is enabled and has an email address, was
created at least RECALL_INACTIVE_DAYS ago (default 30), none of their API keys
has been used for that long (or ever), they have not unsubscribed, and they
were not emailed by this script in the last RECALL_REPEAT_DAYS (default 90).

The text is content/recall-email.txt (copy it from the .example); its first
line is the subject. {{SITE_NAME}}, {{DOMAIN}}, {{USERNAME}} and
{{BALANCE_USD}} are filled in. Every email ends with how to unsubscribe: reply
"unsubscribe". Add those addresses, one per line, to email-optout.txt next to
this script; they are never emailed again.

At most RECALL_MAX_PER_RUN (default 200) emails per run, one every
EMAIL_SEND_INTERVAL seconds (default 1). Who was emailed when is kept in
.recall-sent.
"""

import json
import re
import sys
import time
from pathlib import Path

from bootstrap import env, fail, load_env_file
from monitor import build_mail, smtp_client
from report import quota_per_unit, query

HERE = Path(__file__).resolve().parent
TEMPLATE = HERE / "content" / "recall-email.txt"
OPTOUT = HERE / "email-optout.txt"
SENT = HERE / ".recall-sent"


def candidates(now):
    inactive = int(env("RECALL_INACTIVE_DAYS", "30")) * 86400
    rows = query(f"""
        SELECT u.id, u.username, u.email, u.quota,
               coalesce(max(t.accessed_time), 0) AS last_used
        FROM users u LEFT JOIN tokens t ON t.user_id = u.id
        WHERE u.deleted_at IS NULL AND u.status = 1 AND u.role < 10 AND u.email <> ''
          AND u.created_at <= {now - inactive}
        GROUP BY u.id, u.username, u.email, u.quota
        HAVING coalesce(max(t.accessed_time), 0) <= {now - inactive}
        ORDER BY u.id""")
    optout = {line.strip().lower() for line in OPTOUT.read_text().splitlines()} if OPTOUT.exists() else set()
    sent = json.loads(SENT.read_text()) if SENT.exists() else {}
    repeat = int(env("RECALL_REPEAT_DAYS", "90")) * 86400
    return [row for row in rows
            if row["email"].lower() not in optout and now - sent.get(row["id"], 0) >= repeat], sent


def render(row, per_unit):
    if not TEMPLATE.exists():
        fail(f"write the email first: cp {TEMPLATE.name}.example {TEMPLATE.name} in content/ and edit it")
    values = {
        "SITE_NAME": env("SITE_NAME", "Talking Hub"),
        "DOMAIN": env("DOMAIN"),
        "USERNAME": row["username"],
        "BALANCE_USD": f"{float(row['quota']) / per_unit:.2f}",
    }
    text = re.sub(r"<!--.*?-->", "", TEMPLATE.read_text(), flags=re.DOTALL).strip()
    text = re.sub(r"\{\{(\w+)\}\}", lambda m: values.get(m.group(1)) or m.group(0), text)
    left = sorted(set(re.findall(r"\{\{\w+\}\}", text)))
    if left:
        fail(f"content/{TEMPLATE.name}: fill in {', '.join(left)}")
    subject, _, body = text.partition("\n")
    footer = ("\n\n--\nTo stop these emails, reply with \"unsubscribe\". "
              "如不想再收到此类邮件，请回复“退订”。")
    return subject.strip(), body.strip() + footer


def main():
    load_env_file()
    send = "--send" in sys.argv[1:]
    now = int(time.time())
    rows, sent = candidates(now)
    limit = int(env("RECALL_MAX_PER_RUN", "200"))
    per_unit = quota_per_unit()
    if not rows:
        print("Nobody to email.")
        return
    subject, body = render(rows[0], per_unit)
    print(f"{len(rows)} users qualify" + (f"; this run takes the first {limit}" if len(rows) > limit else "") + ".")
    rows = rows[:limit]
    if not send:
        for row in rows:
            print(f"  {row['username']} (id {row['id']})  {row['email']}")
        print(f"\nSubject: {subject}\n\n{body}\n\nNothing was sent. Run ./recall.py --send to email them.")
        return

    interval = float(env("EMAIL_SEND_INTERVAL", "1"))
    emailed = 0
    with smtp_client() as client:
        for row in rows:
            subject, body = render(row, per_unit)
            try:
                client.send_message(build_mail(subject, body, row["email"]))
            except Exception as error:  # one bad address must not stop the rest
                print(f"  !! user {row['id']}: {error}")
                continue
            sent[row["id"]] = now
            emailed += 1
            SENT.write_text(json.dumps(sent))
            time.sleep(interval)
    print(f"Emailed {emailed} users.")


if __name__ == "__main__":
    main()
