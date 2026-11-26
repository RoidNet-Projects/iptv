#!/usr/bin/env python3
"""
Send a SHORT text notification to Telegram when the CI build fails.

Design choices:
  - Text only (no file, no logs) — keeps it brief, exactly as requested.
  - NEVER fails the step: if Telegram credentials are missing or the send
    errors out, we print a warning and exit 0 so we never mask the real
    build failure or turn a red build into a worse-looking one.

Usage:
  notify_telegram.py "<message>"

Required environment variables (same as send_to_telegram.py):
  TELEGRAM_API_ID
  TELEGRAM_API_HASH
  TELEGRAM_SESSION
  TELEGRAM_CHAT_ID   (default: "me")
"""

import asyncio
import os
import sys


async def resolve_chat(client, chat_id: str):
    """Resolve TELEGRAM_CHAT_ID to an entity Telethon can actually send to.

    A freshly generated StringSession has an EMPTY entity cache, so usernames
    and numeric ids cannot be used directly — they must be resolved through the
    network first. Handles 'me', @username (with or without '@'), and numeric
    ids (with a cache warm-up fallback for channels/supergroups).
    """
    raw = (chat_id or "").strip()
    if not raw:
        raise ValueError("TELEGRAM_CHAT_ID is empty.")
    if raw.lower() == "me":
        return "me"
    if not raw.lstrip("-").isdigit():
        if not raw.startswith("@"):
            raw = "@" + raw
        return await client.get_input_entity(raw)
    n = int(raw)
    try:
        return await client.get_input_entity(n)
    except Exception:
        await client.get_dialogs()
        try:
            return await client.get_input_entity(n)
        except Exception as exc:  # noqa: BLE001
            raise RuntimeError(
                "Cannot resolve TELEGRAM_CHAT_ID. Most likely the account that "
                "generated TELEGRAM_SESSION is NOT a member of that group/channel."
            ) from exc


async def notify(
    api_id: int,
    api_hash: str,
    session_string: str,
    chat_id: str,
    message: str,
) -> int:
    """Send the short failure message. Never raises — returns 0 on failure."""
    from telethon import TelegramClient
    from telethon.sessions import StringSession

    client = TelegramClient(StringSession(session_string), api_id, api_hash)
    await client.connect()
    try:
        if not await client.is_user_authorized():
            print("⚠️  Telegram session not authorized — skipping failure notification.")
            return 0
        target = await resolve_chat(client, chat_id)
        await client.send_message(entity=target, message=message[:4096], link_preview=False)
        print("✅ Failure notification sent to Telegram.")
        return 0
    except Exception as e:  # noqa: BLE001 — must never fail the step
        print(f"⚠️  Telegram notify failed: {e}")
        return 0
    finally:
        try:
            await client.disconnect()
        except Exception:
            pass


def main() -> int:
    message = sys.argv[1] if len(sys.argv) > 1 else "❌ Build failed."
    chat_id = os.environ.get("TELEGRAM_CHAT_ID") or "me"

    api_id = os.environ.get("TELEGRAM_API_ID")
    api_hash = os.environ.get("TELEGRAM_API_HASH")
    session_string = os.environ.get("TELEGRAM_SESSION")

    if not (api_id and api_hash and session_string):
        print("⚠️  Telegram secrets missing — skipping failure notification.")
        return 0  # do not fail the step

    try:
        from telethon import TelegramClient  # noqa: F401  (import check)
    except ImportError:
        print("⚠️  telethon not installed — skipping failure notification.")
        return 0

    try:
        return asyncio.run(
            notify(
                int(api_id),
                api_hash,
                session_string,
                chat_id,
                message,
            )
        )
    except Exception:
        # asyncio.run could raise if the event loop itself fails to start;
        # never fail the step.
        return 0


if __name__ == "__main__":
    sys.exit(main())
