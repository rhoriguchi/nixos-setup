import json
import os
import re
import sqlite3
import sys
import time
from datetime import datetime, timezone

import requests

DATABASE_PATH = "@databasePath@"
HINDSIGHT_API_URL = "@hindsightApiUrl@"
QUIET_SECONDS = @quietSeconds@
STATE_PATH = os.path.join(os.environ["STATE_DIRECTORY"], "synced-chats.json")

BANK_PREFIX = "@bankPrefix@"
USER_NAME_PATTERN = re.compile(r"@userNamePattern@")

PROFILE_PAGE_NAME = "Profile"
PROFILE_REFRESH_INTERVAL_SECONDS = 60 * 30

# Only waits for Hindsight to accept the chat; extraction and consolidation run in its background queue
REQUEST_TIMEOUT_SECONDS = 60


def load_state():
    try:
        with open(STATE_PATH) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def save_state(state):
    temporary_path = f"{STATE_PATH}.tmp"
    with open(temporary_path, "w") as f:
        json.dump(state, f)
    os.replace(temporary_path, STATE_PATH)


def message_text(message):
    content = message.get("content")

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
        for item in message.get("output") or []
        if isinstance(item, dict) and item.get("type") == "message"
        for part in item.get("content") or []
        if isinstance(part, dict) and part.get("text")
    ).strip()


def active_branch(chat):
    history = chat.get("history") or {}
    messages = history.get("messages") or {}

    # Walk from the current leaf to the root; popping also guards against parent cycles
    branch = []
    message = messages.pop(history.get("currentId"), None)
    while message:
        branch.append(message)
        message = messages.pop(message.get("parentId"), None)

    return reversed(branch)


def transcript(chat, user_name):
    messages = [
        (message["role"], message_text(message))
        for message in active_branch(chat)
        if message.get("role") in ("user", "assistant")
    ]
    messages = [(role, text) for role, text in messages if text]

    if not any(role == "user" for role, _ in messages):
        return None

    return "\n\n".join(
        f"{user_name if role == 'user' else 'Assistant'}: {text}"
        for role, text in messages
    )


def retain_item(session, user_name, item):
    # The document id is stable, so a retry after a lost response replaces the previous revision
    response = session.post(
        f"{HINDSIGHT_API_URL}/v1/default/banks/{BANK_PREFIX}{user_name}/memories",
        json={"items": [{**item, "tags": ["open-webui"]}], "async": True},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    response.raise_for_status()


def retain(session, chat_id, title, user_name, updated_at, content):
    retain_item(
        session,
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
    return (
        f"Write a profile of {user_name}: who they are, their background, interests, "
        "preferences, projects, skills, relationships and anything else that is known "
        "about them from their profile and their conversations."
    )


def ensure_profile_page(session, user_name):
    """Creates or updates the page that keeps a profile of the user in the bank of that user, which holds nothing of other users"""
    url = f"{HINDSIGHT_API_URL}/v1/default/banks/{BANK_PREFIX}{user_name}/pages"
    source_query = profile_source_query(user_name)

    response = session.get(
        f"{url}/tree", params={"detail": "basic"}, timeout=REQUEST_TIMEOUT_SECONDS
    )
    # A missing bank has no pages yet
    roots = [] if response.status_code == 404 else None
    if roots is None:
        response.raise_for_status()
        roots = response.json()["roots"]

    page = next(
        (
            node
            for node in roots
            if node["kind"] == "page" and node["name"] == PROFILE_PAGE_NAME
        ),
        None,
    )

    if page is None:
        response = session.post(
            url,
            json={
                "name": PROFILE_PAGE_NAME,
                "source_query": source_query,
                "trigger": {
                    "refresh_after_consolidation": True,
                    "min_refresh_interval_seconds": PROFILE_REFRESH_INTERVAL_SECONDS,
                },
            },
            timeout=REQUEST_TIMEOUT_SECONDS,
        )
        response.raise_for_status()
        return "created"

    if page.get("description") == source_query:
        return None

    # Changing the source query makes Hindsight rebuild the page
    response = session.patch(
        f"{url}/nodes/{page['id']}",
        json={"source_query": source_query},
        timeout=REQUEST_TIMEOUT_SECONDS,
    )
    response.raise_for_status()
    return "updated"


def sync_users(database, session, state):
    users = database.execute("""
        SELECT id, name, email
        FROM user
        WHERE role != 'pending'
          AND EXISTS (SELECT 1 FROM chat WHERE chat.user_id = user.id)
        ORDER BY id
        """).fetchall()
    failures = 0

    for user_id, user_name, *fields in users:
        key = f"user:{user_id}"

        try:
            user_name = user_name.strip()
            if not USER_NAME_PATTERN.match(user_name):
                raise ValueError(
                    f"user name {user_name!r} does not map to a valid Hindsight bank"
                )

            content = user_facts(user_name, *fields)
            if state.get(key) != content:
                retain_item(
                    session,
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

            action = ensure_profile_page(session, user_name)
            if action:
                print(
                    f"{action} profile page of user {user_id} '{user_name}'", flush=True
                )
        except Exception as e:
            failures += 1
            print(f"failed to retain user {user_id}: {e}", file=sys.stderr, flush=True)

    return len(users), failures


def main():
    state = load_state()
    session = requests.session()

    database = sqlite3.connect(f"file:{DATABASE_PATH}?mode=ro", uri=True)
    user_count, failures = sync_users(database, session, state)
    rows = database.execute(
        """
        SELECT chat.id, chat.title, chat.updated_at, chat.chat, chat.meta, user.name
        FROM chat JOIN user ON user.id = chat.user_id
        WHERE chat.updated_at <= ?
        ORDER BY chat.updated_at
        """,
        (int(time.time()) - QUIET_SECONDS,),
    ).fetchall()

    for chat_id, title, updated_at, raw_chat, raw_meta, user_name in rows:
        if state.get(chat_id) == updated_at:
            continue

        try:
            user_name = user_name.strip()
            if not USER_NAME_PATTERN.match(user_name):
                raise ValueError(
                    f"user name {user_name!r} does not map to a valid Hindsight bank"
                )

            internal = (json.loads(raw_meta or "{}") or {}).get("internal")
            content = None if internal else transcript(json.loads(raw_chat), user_name)

            if content:
                retain(session, chat_id, title, user_name, updated_at, content)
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

    print(
        f"sync finished: {user_count} users, {len(rows)} chats, {failures} failed",
        flush=True,
    )

    if failures:
        sys.exit(1)


main()
