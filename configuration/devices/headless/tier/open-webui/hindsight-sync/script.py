import json
import os
import re
import sqlite3
import sys
import time
from datetime import datetime, timezone
from hindsight_common import Hindsight, load_json, save_json

DATABASE_PATH = "@databasePath@"
HINDSIGHT_API_URL = "@hindsightApiUrl@"
QUIET_SECONDS = 60 * 5
STATE_PATH = os.path.join(os.environ["STATE_DIRECTORY"], "synced-chat-messages.json")

BANK_PREFIX = "@bankPrefix@"
USER_NAME_PATTERN = re.compile(r"@userNamePattern@")

PROFILE_PAGE_NAME = "Profile"
PROFILE_REFRESH_INTERVAL_SECONDS = 60 * 30
PROFILE_QUERY = json.loads(r'''@profileQuery@''')

# Only waits for Hindsight to accept the chat; extraction and consolidation run in its background queue
REQUEST_TIMEOUT_SECONDS = 60


def load_state():
    return load_json(STATE_PATH)


def save_state(state):
    save_json(STATE_PATH, state)


def message_text(content, output):
    if isinstance(content, list):
        content = "".join(
            block.get("text", "")
            for block in content
            if isinstance(block, dict) and block.get("type") == "text"
        )

    if isinstance(content, str) and content.strip():
        return content.strip()

    # Responses API messages keep their text in output items
    return "\n".join(
        part["text"]
        for item in output or []
        if isinstance(item, dict) and item.get("type") == "message"
        for part in item.get("content") or []
        if isinstance(part, dict) and part.get("text")
    ).strip()


def active_branch(database, chat_id, current_message_id):
    rows = database.execute(
        """
        SELECT
            id,
            parent_id,
            role,
            content,
            output
        FROM
            chat_message
        WHERE
            chat_id = ?
        """,
        (chat_id,),
    )
    # Row ids are prefixed with the chat id, parent_id and current_message_id are not
    messages = {row[0].removeprefix(f"{chat_id}-"): row[1:] for row in rows}

    # Walk from the current leaf to the root; popping also guards against parent cycles
    branch = []
    message = messages.pop(current_message_id, None)
    while message:
        parent_id, role, content, output = message
        branch.append((role, content, output))
        message = messages.pop(parent_id, None)

    return reversed(branch)


def transcript(branch, user_name):
    messages = [
        (role, message_text(json.loads(content or "null"), json.loads(output or "null")))
        for role, content, output in branch
        if role in ("user", "assistant")
    ]
    messages = [(role, text) for role, text in messages if text]

    if not any(role == "user" for role, _ in messages):
        return None

    return "\n\n".join(
        f"{user_name if role == 'user' else 'Assistant'}: {text}"
        for role, text in messages
    )


def has_user_content(database, chat_id):
    return database.execute(
        """
        SELECT
            1
        FROM
            chat_message
        WHERE
            chat_id = ?
            AND role = 'user'
            AND content NOT IN ('""', '[]', 'null')
        """,
        (chat_id,),
    ).fetchone()


def bank_client(user_name):
    return Hindsight(
        HINDSIGHT_API_URL, f"{BANK_PREFIX}{user_name}", REQUEST_TIMEOUT_SECONDS
    )


def bank_user_name(raw_name):
    user_name = raw_name.strip()
    if not USER_NAME_PATTERN.match(user_name):
        raise ValueError(
            f"user name {user_name!r} does not map to a valid Hindsight bank"
        )
    return user_name


def retain_item(user_name, item):
    # The document id is stable, so a retry after a lost response replaces the previous revision
    bank_client(user_name).retain([{**item, "tags": ["open-webui"]}])


def retain(chat_id, title, user_name, updated_at, content):
    retain_item(
        user_name,
        {
            "content": content,
            "document_id": f"open-webui-chat-{chat_id}",
            "context": f"Open WebUI chat '{title}' between {user_name} and an AI assistant",
            "timestamp": datetime.fromtimestamp(updated_at, timezone.utc).isoformat(),
        },
    )


def user_facts(user_name, email):
    return f"Facts about {user_name}, a user of Open WebUI:\n- Name: {user_name}\n- Email: {email}"


def profile_source_query(user_name):
    return PROFILE_QUERY.format(user_name=user_name)


def ensure_profile_page(user_name):
    """Creates or updates the page that keeps a profile of the user in the bank of that user, which holds nothing of other users"""
    client = bank_client(user_name)
    for name in client.delete_pages_except([PROFILE_PAGE_NAME]):
        print(f"deleted {name} page of user '{user_name}'", flush=True)
    _, action = client.sync_page(
        PROFILE_PAGE_NAME,
        profile_source_query(user_name),
        PROFILE_REFRESH_INTERVAL_SECONDS,
    )
    return action


def sync_users(database, state):
    users = database.execute(
        """
        SELECT
            id,
            name,
            email
        FROM
            user
        WHERE
            role != 'pending'
            AND EXISTS (
                SELECT
                    1
                FROM
                    chat
                WHERE
                    chat.user_id = user.id)
        ORDER BY
            id
        """).fetchall()
    failures = 0

    for user_id, raw_name, email in users:
        key = f"user:{user_id}"

        try:
            user_name = bank_user_name(raw_name)

            content = user_facts(user_name, email)
            if state.get(key) != content:
                retain_item(
                    user_name,
                    {
                        "content": content,
                        "document_id": f"open-webui-user-{user_id}",
                        "context": f"Profile of the Open WebUI user {user_name}",
                        "timestamp": "unset",
                    },
                )
                print(f"retained facts of user {user_id} '{user_name}'", flush=True)

                state[key] = content
                save_state(state)

            action = ensure_profile_page(user_name)
            if action:
                print(
                    f"{action} profile page of user {user_id} '{user_name}'", flush=True
                )
        except Exception as e:
            failures += 1
            print(f"failed to retain user {user_id}: {e}", file=sys.stderr, flush=True)

    return len(users), failures


def sync_chats(database, state):
    chats = database.execute(
        """
        SELECT
            chat.id,
            chat.title,
            chat.updated_at,
            chat.current_message_id,
            chat.meta,
            user.name
        FROM
            chat
            JOIN user ON user.id = chat.user_id
        WHERE
            chat.updated_at <= ?
        ORDER BY
            chat.updated_at
        """,
        (int(time.time()) - QUIET_SECONDS,),
    ).fetchall()
    failures = 0

    for chat_id, title, updated_at, current_message_id, raw_meta, raw_name in chats:
        if state.get(chat_id) == updated_at:
            continue

        try:
            user_name = bank_user_name(raw_name)

            internal = (json.loads(raw_meta or "{}") or {}).get("internal")
            content = None
            if not internal:
                branch = active_branch(database, chat_id, current_message_id)
                content = transcript(branch, user_name)
                # A change of the Open WebUI schema must not pass as an empty chat
                if not content and has_user_content(database, chat_id):
                    raise ValueError("no transcript although the chat has user messages")

            if content:
                retain(chat_id, title, user_name, updated_at, content)
                print(f"retained chat {chat_id} '{title}' for {user_name}", flush=True)
            else:
                print(
                    f"skipped chat {chat_id}: internal or no user messages", flush=True
                )

            state[chat_id] = updated_at
            save_state(state)
        except Exception as e:
            failures += 1
            print(f"failed to retain chat {chat_id}: {e}", file=sys.stderr, flush=True)

    return len(chats), failures


def main():
    state = load_state()

    database = sqlite3.connect(f"file:{DATABASE_PATH}?mode=ro", uri=True)
    user_count, user_failures = sync_users(database, state)
    chat_count, chat_failures = sync_chats(database, state)
    failures = user_failures + chat_failures

    print(
        f"sync finished: {user_count} users, {chat_count} chats, {failures} failed",
        flush=True,
    )

    if failures:
        sys.exit(1)


main()
