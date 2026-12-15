#!/usr/bin/env python3
"""Publishes an announcement in the console (the bell at the top) and, if asked,
emails it to every user.

    ./announce.py "Maintenance on Saturday 02:00-03:00 (SGT)."
    ./announce.py "Prices of gpt-4o change on 1 March." --type warning --email
    ./announce.py --list
    ./announce.py --remove 3

--type is default, ongoing, success, warning or error. --email also sends it to
every enabled user who has an email address, one message every
EMAIL_SEND_INTERVAL seconds (default 1), after you confirm the count. Use
--email for service notices only (maintenance, price or terms changes); for
promotional mail use recall.py, which honours unsubscribes.

Signs in like bootstrap.py (ADMIN_ACCESS_TOKEN, or ADMIN_USER / ADMIN_PASSWORD).
"""

import argparse
import json
import time
from datetime import datetime, timezone

from bootstrap import env, fail, load_env_file, sign_in
from monitor import build_mail, smtp_client
from report import query

OPTION = "console_setting.announcements"
TYPES = ["default", "ongoing", "success", "warning", "error"]


def current(api):
    options = {o["key"]: o["value"] for o in api.ok("GET", "/api/option/")}
    return json.loads(options.get(OPTION) or "[]")


def save(api, announcements):
    api.ok("PUT", "/api/option/", {"key": OPTION, "value": json.dumps(announcements, ensure_ascii=False)})


def email_everyone(subject, body, assume_yes):
    users = query("""SELECT id, email FROM users
                     WHERE deleted_at IS NULL AND status = 1 AND email <> '' ORDER BY id""")
    if not users:
        print("No user has an email address.")
        return
    print(f"Emailing {len(users)} users.")
    if not assume_yes and input("Type 'yes' to send: ").strip() != "yes":
        print("Not emailed.")
        return
    interval = float(env("EMAIL_SEND_INTERVAL", "1"))
    sent = failed = 0
    with smtp_client() as client:
        for user in users:
            try:
                client.send_message(build_mail(subject, body, user["email"]))
                sent += 1
            except Exception as error:  # one bad address must not stop the rest
                failed += 1
                print(f"  !! user {user['id']}: {error}")
            time.sleep(interval)
    print(f"Emailed {sent} users" + (f", {failed} failed" if failed else "") + ".")


def main():
    load_env_file()
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("content", nargs="?", help="the announcement, at most 500 characters")
    parser.add_argument("--type", default="default", choices=TYPES)
    parser.add_argument("--email", action="store_true", help="also email it to every user")
    parser.add_argument("--subject", default="Announcement", help="subject of the email")
    parser.add_argument("--list", action="store_true", help="list the announcements")
    parser.add_argument("--remove", type=int, metavar="N", help="remove announcement N of --list")
    parser.add_argument("--yes", action="store_true", help="do not ask before emailing")
    args = parser.parse_args()

    api, base_url = sign_in()
    announcements = current(api)
    if args.list:
        for number, item in enumerate(announcements, start=1):
            print(f"{number}. [{item.get('type', 'default')}] {item.get('publishDate', '')}  {item['content']}")
        if not announcements:
            print("No announcements.")
        return
    if args.remove:
        if not 1 <= args.remove <= len(announcements):
            fail(f"there is no announcement {args.remove}; see --list")
        removed = announcements.pop(args.remove - 1)
        save(api, announcements)
        print(f"Removed: {removed['content']}")
        return
    if not args.content:
        parser.error("give the announcement text, or --list / --remove N")
    if len(args.content) > 500:
        fail("an announcement can be at most 500 characters")

    next_id = max((int(item["id"]) for item in announcements if str(item.get("id", "")).isdigit()), default=0) + 1
    entry = {
        "id": next_id,
        "content": args.content,
        "type": args.type,
        "publishDate": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    }
    # Newest first; the gateway keeps at most 100.
    save(api, [entry] + announcements[:99])
    print(f"Published in the console of {base_url}.")
    if args.email:
        email_everyone(args.subject, f"{args.content}\n\n{base_url}\n", args.yes)


if __name__ == "__main__":
    main()
