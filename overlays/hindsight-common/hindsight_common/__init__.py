import json
import os
import requests


def load_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def save_json(path, data):
    temporary_path = f"{path}.tmp"
    with open(temporary_path, "w") as f:
        json.dump(data, f)
    os.replace(temporary_path, path)


def find_node(nodes, node_id):
    for node in nodes:
        if node["id"] == node_id:
            return node
        found = find_node(node.get("children") or [], node_id)
        if found:
            return found
    return None


def find_node_with_parent(nodes, node_id, parent_id=None):
    for node in nodes:
        if node["id"] == node_id:
            return node, parent_id
        found = find_node_with_parent(node.get("children") or [], node_id, node["id"])
        if found:
            return found
    return None


class Hindsight:
    def __init__(self, api_url, bank, timeout_seconds):
        self.api_url = api_url
        self.bank = bank
        self.timeout_seconds = timeout_seconds
        self.session = requests.session()

    def request(self, method, path, allow_missing=False, **kwargs):
        response = self.session.request(
            method,
            f"{self.api_url}/v1/default/banks/{self.bank}{path}",
            timeout=self.timeout_seconds,
            **kwargs,
        )
        if not (allow_missing and response.status_code == 404) and not response.ok:
            raise RuntimeError(
                f"{response.status_code} {response.reason}: {response.text[:1000]}"
            )
        return response

    def page_tree(self, **params):
        response = self.request(
            "GET", "/pages/tree", allow_missing=True, params=params
        )
        # A missing bank has no pages yet
        return [] if response.status_code == 404 else response.json()["roots"]

    def sync_page(
            self,
            name,
            source_query,
            refresh_interval_seconds,
            parent_id=None,
            tags=None,
            page_id=None,
    ):
        """Creates the page, or points it at the source query and tags and regenerates it when either differs; the page is looked up by name under the parent unless its id is given; returns its id and "created", "updated" or None when it was up to date"""
        if page_id is None:
            siblings = self.page_tree(detail="basic")
            if parent_id is not None:
                siblings = find_node(siblings, parent_id).get("children") or []
            page_id = next(
                (
                    node["id"]
                    for node in siblings
                    if node["kind"] == "page" and node["name"] == name
                ),
                None,
            )

        if page_id is None:
            body = {
                "name": name,
                "source_query": source_query,
                "trigger": {
                    "refresh_after_consolidation": True,
                    "min_refresh_interval_seconds": refresh_interval_seconds,
                },
            }
            if parent_id is not None:
                body["parent_id"] = parent_id
            if tags is not None:
                body["tags"] = tags
            page_id = self.request("POST", "/pages", json=body).json()["page_id"]
            return page_id, "created"

        page = self.request("GET", f"/pages/{page_id}").json()
        if page.get("description") == source_query and (
                tags is None or page.get("tags") == tags
        ):
            return page_id, None

        fields = {"source_query": source_query}
        if tags is not None:
            fields["tags"] = tags
        self.request("PATCH", f"/pages/nodes/{page_id}", json=fields)

        node = find_node(self.page_tree(), page_id)
        self.request(
            "POST",
            f"/mental-models/{node['mental_model_id']}/refresh",
            json={"mode": "full"},
        )
        return page_id, "updated"

    def retain(self, items):
        self.request("POST", "/memories", json={"async": True, "items": items})

    def document_ids(self):
        ids = set()
        offset = 0
        while True:
            items = self.request(
                "GET", "/documents", params={"limit": 1000, "offset": offset}
            ).json()["items"]
            ids.update(item["id"] for item in items)
            if len(items) < 1000:
                return ids
            offset += 1000

    def has_active_retains(self):
        return any(
            self.request(
                "GET",
                "/operations",
                params={"status": status, "type": operation_type, "limit": 1},
            ).json()["total"]
            for operation_type in ("retain", "batch_retain")
            for status in ("pending", "processing")
        )

    def sync_folder(self, name, parent_id=None, folder_id=None):
        """Creates the folder, or renames and moves it when it differs; the folder is looked up by name under the parent unless its id is given; returns its id and "created", "updated" or None when it was up to date"""
        if folder_id is None:
            siblings = self.page_tree(detail="basic")
            if parent_id is not None:
                siblings = find_node(siblings, parent_id).get("children") or []
            folder_id = next(
                (
                    node["id"]
                    for node in siblings
                    if node["kind"] == "folder" and node["name"] == name
                ),
                None,
            )

        if folder_id is None:
            body = {"name": name}
            if parent_id is not None:
                body["parent_id"] = parent_id
            response = self.request("POST", "/pages/folders", json=body)
            return response.json()["id"], "created"

        found = find_node_with_parent(self.page_tree(detail="basic"), folder_id)
        if found is None:
            raise RuntimeError(f"folder {folder_id} not found")
        node, current_parent_id = found

        fields = {}
        if node["name"] != name:
            fields["name"] = name
        if current_parent_id != parent_id:
            fields["parent_id"] = parent_id
        if not fields:
            return folder_id, None

        self.request("PATCH", f"/pages/nodes/{folder_id}", json=fields)
        return folder_id, "updated"

    def delete_node(self, node_id):
        # A node that was never created is already gone
        self.request("DELETE", f"/pages/nodes/{node_id}", allow_missing=True)

    def delete_pages_except(self, names, parent_id=None):
        """Deletes the pages directly under the parent, or at the root, whose name is not in names; folders are kept; returns the deleted names"""
        nodes = self.page_tree(detail="basic")
        if parent_id is not None:
            nodes = (find_node(nodes, parent_id) or {}).get("children") or []
        stale = [
            node
            for node in nodes
            if node["kind"] == "page" and node["name"] not in names
        ]
        for node in stale:
            self.delete_node(node["id"])
        return [node["name"] for node in stale]

    def delete_folders_except(self, folder_ids):
        """Deletes the folders, with everything in them, whose id is not in folder_ids; the folders inside a kept folder are checked too; returns the deleted names"""
        deleted = []

        def walk(nodes):
            for node in nodes:
                if node["kind"] != "folder":
                    continue
                if node["id"] in folder_ids:
                    walk(node.get("children") or [])
                else:
                    self.delete_node(node["id"])
                    deleted.append(node["name"])

        walk(self.page_tree(detail="basic"))
        return deleted

    def delete_folder_without_subfolders(self, folder_id):
        folder = find_node(self.page_tree(), folder_id)
        if folder and not any(
                node["kind"] == "folder" for node in folder.get("children") or []
        ):
            self.delete_node(folder_id)

    def set_document_tags(self, document_id, tags):
        self.request("PATCH", f"/documents/{document_id}", json={"tags": tags})

    def delete_document(self, document_id):
        # A document that was never stored is already gone
        self.request("DELETE", f"/documents/{document_id}", allow_missing=True)

    def ensure_retain_strategy(self, name, strategy):
        response = self.request("GET", "/config", allow_missing=True)

        # A missing bank is created by the PATCH below
        existing = {}
        if response.status_code != 404:
            overrides = response.json().get("overrides") or {}
            existing = overrides.get("retain_strategies") or {}

        if existing.get(name) == strategy:
            return

        self.request(
            "PATCH",
            "/config",
            json={"updates": {"retain_strategies": {**existing, name: strategy}}},
        )
