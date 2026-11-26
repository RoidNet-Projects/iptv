#!/usr/bin/env python3
"""
LOCAL diagnostic tool — run on your own machine, NOT in CI.

Confirms whether your TELEGRAM_SESSION account can see the TELEGRAM_CHAT_ID
you configured. This is the #1 cause of:

    "Cannot find any entity corresponding to '...'"

A group/channel (referenced by numeric id, no username) can ONLY be resolved
if the account that generated the session has JOINED it. Telethon needs the
access_hash, which only members receive.

Quick run (reads from your env or prompts you):
    pip install telethon
    export TELEGRAM_API_ID=...
    export TELEGRAM_API_HASH=...
    export TELEGRAM_SESSION=...
    export TELEGRAM_CHAT_ID=-1005376832409   # optional
    python .github/scripts/verify_telegram.py

It will:
  1. Check the session is authorized.
  2. If TELEGRAM_CHAT_ID is set, confirm whether the account can resolve it.
  3. List every group/channel the account is a member of, with the exact id
     you must put in the TELEGRAM_CHAT_ID secret.
"""

import asyncio
import os
import sys


async def run() -> int:
    api_id = os.environ.get("TELEGRAM_API_ID")
    api_hash = os.environ.get("TELEGRAM_API_HASH")
    session_string = os.environ.get("TELEGRAM_SESSION")
    target = (os.environ.get("TELEGRAM_CHAT_ID") or "").strip()

    if not (api_id and api_hash and session_string):
        print("❌ Set TELEGRAM_API_ID, TELEGRAM_API_HASH, TELEGRAM_SESSION first.")
        return 1

    from telethon import TelegramClient
    from telethon.sessions import StringSession

    client = TelegramClient(StringSession(session_string), int(api_id), api_hash)
    await client.connect()
    try:
        me = await client.get_me()
        if not me:
            print("❌ Session is NOT authorized. Regenerate the TELEGRAM_SESSION string.")
            return 1

        print(f"✅ Authorized as: {me.first_name or ''} (@{me.username or '-'})  id={me.id}")
        print()

        # Warm up the entity cache.
        dialogs = await client.get_dialogs()

        # --- Optional: try to resolve the configured target id ---
        if target:
            print(f"🔎 Trying to resolve TELEGRAM_CHAT_ID = {target} ...")
            raw = target
            ok = False
            if raw.lower() == "me":
                print("   → 'me' = Saved Messages. OK.")
                ok = True
            else:
                try:
                    ent = await client.get_input_entity(
                        raw if not raw.lstrip("-").isdigit() else int(raw)
                    )
                    print(f"   ✅ Resolved! entity type = {type(ent).__name__}")
                    ok = True
                except Exception as e:  # noqa: BLE001
                    print(f"   ❌ Could NOT resolve: {e}")
                    print("   ⚠️  The account is probably NOT a member of that chat.")
            print()

        # --- List all groups/channels the account belongs to ---
        print("📋 Chats this account has joined (use the id in TELEGRAM_CHAT_ID):")
        print("    (only groups/channels shown; type = 'chat' is a small group,")
        print("     'channel' with megagroup is a supergroup)")
        print()
        print(f"    {'ID (use this)':<22} {'TYPE':<12} TITLE")
        print(f"    {'-' * 22} {'-' * 12} {'-' * 40}")
        count = 0
        for d in dialogs:
            e = d.entity
            cls = type(e).__name__
            if cls in ("Chat", "Channel"):
                # Build the -100 id for channels/megagroups; plain -id for old groups.
                if cls == "Channel":
                    full_id = -1000000000000 - e.id
                else:
                    full_id = -e.id
                kind = "channel" if cls == "Channel" and not getattr(e, "megagroup", False) else "group"
                title = (d.title or "(no title)")[:40]
                print(f"    {full_id:<22} {kind:<12} {title}")
                count += 1
        print()
        print(f"   Found {count} group(s)/channel(s).")
        return 0
    finally:
        await client.disconnect()


if __name__ == "__main__":
    sys.exit(asyncio.run(run()))
