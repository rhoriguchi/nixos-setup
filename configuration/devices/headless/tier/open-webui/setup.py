import json
import sqlite3
import sys
import time
import uuid

DATABASE_PATH = "@databasePath@"
MODEL_ID = "@modelId@"
SYSTEM_PROMPT = json.loads(r'''@systemPrompt@''')

REQUIRED_TABLES = {"access_grant", "model", "user"}
BUSY_TIMEOUT_SECONDS = 30


def skip(reason):
    print(f"skipped: {reason}", flush=True)
    sys.exit(0)


def main():
    try:
        database = sqlite3.connect(
            f"file:{DATABASE_PATH}?mode=rw", uri=True, timeout=BUSY_TIMEOUT_SECONDS
        )
    except sqlite3.OperationalError:
        skip("database does not exist yet")

    tables = {
        row[0]
        for row in database.execute(
            "SELECT name FROM sqlite_master WHERE type = 'table'"
        )
    }

    if not REQUIRED_TABLES <= tables:
        skip("migrations have not created the tables yet")

    admin = database.execute(
        "SELECT id FROM user WHERE role = 'admin' ORDER BY created_at LIMIT 1"
    ).fetchone()

    if admin is None:
        skip("no admin user yet")

    now = int(time.time())

    with database:
        row = database.execute(
            "SELECT params FROM model WHERE id = ?", (MODEL_ID,)
        ).fetchone()

        if row is None:
            database.execute(
                "INSERT INTO model (id, user_id, base_model_id, name, params, meta, is_active, updated_at, created_at) "
                "VALUES (?, ?, NULL, ?, ?, '{}', 1, ?, ?)",
                (
                    MODEL_ID,
                    admin[0],
                    MODEL_ID,
                    json.dumps({"system": SYSTEM_PROMPT}, ensure_ascii=False),
                    now,
                    now,
                ),
            )
            action = "created"
        else:
            params = json.loads(row[0] or "{}")

            if params.get("system") == SYSTEM_PROMPT:
                action = "unchanged"
            else:
                params["system"] = SYSTEM_PROMPT
                database.execute(
                    "UPDATE model SET params = ?, updated_at = ? WHERE id = ?",
                    (json.dumps(params, ensure_ascii=False), now, MODEL_ID),
                )
                action = "updated"

        database.execute(
            "INSERT OR IGNORE INTO access_grant (id, resource_type, resource_id, principal_type, principal_id, permission, created_at) "
            "VALUES (?, 'model', ?, 'user', '*', 'read', ?)",
            (str(uuid.uuid4()), MODEL_ID, now),
        )

    print(f"{action} system prompt for {MODEL_ID}", flush=True)


if __name__ == "__main__":
    main()
