import json
import sys
from hindsight_common import Hindsight

HINDSIGHT_API_URL = "@hindsightApiUrl@"

BANK = "ai-harness"
REQUEST_TIMEOUT_SECONDS = 60
PAGE_REFRESH_INTERVAL_SECONDS = 60 * 60 * 6
PROJECTS = json.loads(r'''@projects@''')
GLOBAL_PAGES = {
    "Guardrails": json.loads(r'''@guardrailsQuery@'''),
}
PROJECT_PAGES = {
    "Rejected Ideas": json.loads(r'''@rejectedIdeasQuery@'''),
    "Troubleshooting": json.loads(r'''@troubleshootingQuery@'''),
}
HINDSIGHT = Hindsight(HINDSIGHT_API_URL, BANK, REQUEST_TIMEOUT_SECONDS)


def sync_pages(queries, scope, parent_id, tags, project=None):
    for name, query in queries.items():
        source_query = query.format(project=project) if project else query
        _, action = HINDSIGHT.sync_page(
            name,
            source_query,
            PAGE_REFRESH_INTERVAL_SECONDS,
            parent_id=parent_id,
            tags=tags,
        )
        if action:
            print(f"{action} {name} page {scope}", flush=True)

    for name in HINDSIGHT.delete_pages_except(queries, parent_id):
        print(f"deleted {name} page {scope}", flush=True)


def ensure_bank():
    """An empty PUT creates a missing bank and leaves an existing one unchanged"""
    HINDSIGHT.request("PUT", "", json={})


def sync_project(project):
    folder_id, action = HINDSIGHT.sync_folder(project)
    if action:
        print(f"{action} folder '{project}'", flush=True)

    sync_pages(
        PROJECT_PAGES,
        f"of project '{project}'",
        folder_id,
        [f"project:{project}"],
        project,
    )
    return folder_id


def main():
    failures = 0
    folder_ids = set()

    ensure_bank()

    try:
        sync_pages(GLOBAL_PAGES, "of the bank", None, None)
    except Exception as e:
        failures += 1
        print(f"failed to sync global pages: {e}", file=sys.stderr, flush=True)

    for project in PROJECTS:
        try:
            folder_ids.add(sync_project(project))
        except Exception as e:
            failures += 1
            print(
                f"failed to sync project '{project}': {e}", file=sys.stderr, flush=True
            )

    # A failed project may have a folder that is not in folder_ids yet
    if not failures:
        for name in HINDSIGHT.delete_folders_except(folder_ids):
            print(f"deleted unused folder '{name}'", flush=True)

    print(f"sync finished: {len(PROJECTS)} projects, {failures} failed", flush=True)
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
