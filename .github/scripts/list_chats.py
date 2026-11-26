#!/usr/bin/env python3
"""
List all your Telegram chats (dialogs) with their IDs so you can pick a
TELEGRAM_CHAT_ID destination for send_to_telegram.py.

Run this LOCALLY once (not in CI). It uses the same credentials/session.

Usage:
  list_chats.py [search_term]

Env vars (same as send_to_telegram.py):
  TELEGRAM_API_ID
  TELEGRAM_API_HASH
  TELEGRAM_SESSION
"""

import os
import sys


def main() -> int:
    api_id = os.environ.get("TELEGRAM_API_ID")
    api_hash = os.environ.get("TELEGRAM_API_HASH")
    session_string = os.environ.get("TELEGRAM_SESSION")

    for name, val in [
        ("TELEGRAM_API_ID", api_id),
        ("TELEGRAM_API_HASH", api_hash),
        ("TELEGRAM_SESSION", session_string),
    ]:
        if not val:
            print(f"❌ Missing env var: {name}")
            return 1

    try:
        from telethon import TelegramClient
        from telethon.sessions import StringSession
    except ImportError:
        print("❌ pip install telethon")
        return 1

    search = sys.argv[1].lower() if len(sys.argv) > 1 else None

    client = TelegramClient(StringSession(session_string), int(api_id), api_hash)
    client.connect()
    try:
        if not client.is_user_authorized():
            print("❌ Session not authorized.")
            return 1

        print(f"{'TYPE':<10} {'ID':>22}  NAME")
        print("-" * 70)
        async def run():
            async for d in client.iter_dialogs():
                name = d.name or "(no title)"
                eid = d.id
                # Channels/supergroups get the -100 prefix in bot-style IDs.
                # Telethon returns the raw id; print both forms for clarity.
                pretty = eid
                if d.is_channel and eid > 0:
                    pretty = f"-100{eid}"
                if search and search not in (name or "").lower() and search not in str(eid):
                    continue
                tag = "channel" if d.is_channel else ("group" if d.is_group else "user")
                me_mark = "  👈 (you)" if d.is_user and d.entity.is_self else ""
                print(f"{tag:<10} {str(pretty):>22}  {name}{me_mark}")
        client.loop.run_until_complete(run())

        print("-" * 70)
        print('💡 For "Saved Messages" on your phone, use:  TELEGRAM_CHAT_ID = me')
        print("💡 For any chat above, copy the ID from the ID column.")
        return 0
    finally:
        client.disconnect()


if __name__ == "__main__":
    sys.exit(main())
