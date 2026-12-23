import json
import os
import requests
import sys
import time


def read_credential(name):
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], name)) as f:
        return f.read().strip()


BASE_URL = "@baseUrl@"

ADMIN_USERNAME = "@adminUsername@"
ADMIN_NAME = "@adminName@"
ADMIN_EMAIL = "@adminEmail@"
ADMIN_PASSWORD = read_credential("bookorbitAdminPassword")
SETUP_BOOTSTRAP_TOKEN = read_credential("bookorbitSetupBootstrapToken")

# Keys: slug, displayName, issuerUri, clientId, scopes, claimMapping,
# autoProvision, groupMappings ({group claim: permission}; BookOrbit allows
# one permission per group).
OIDC_PROVIDER = json.loads(r"""@oidcProvider@""")

# Library create payloads.
LIBRARIES = json.loads(r"""@libraries@""")

PROWLARR_API_KEY = read_credential("bookorbitProwlarrApiKey")

# Keys: name, type, baseUrl, allowPrivateAddress, syncNewIndexers.
INDEXER_MANAGER = json.loads(r"""@indexerManager@""")

# Prowlarr indexer names searched for book requests; every other synced source
# is disabled.
BOOK_SOURCES = json.loads(r"""@bookSources@""")

# Create payloads of /admin/download-clients.
DOWNLOAD_CLIENTS = json.loads(r"""@downloadClients@""")

# Create payload of /tts/admin/providers: name, baseUrl, defaultModel,
# supportsVoiceDiscovery.
TTS_PROVIDER = json.loads(r"""@ttsProvider@""")

REQUESTER_PERMISSION = "@requesterPermission@"
DEFAULT_EBOOK_LIBRARY = "@defaultEbookLibrary@"

# Usernames in the Authelia admin group and the permissions of BookOrbit's Admin role.
ADMIN_USERNAMES = json.loads(r"""@adminUsernames@""")
ADMIN_PERMISSIONS = json.loads(r"""@adminPermissions@""")


def find_by_name(items, name):
    return next((item for item in items if item["name"] == name), None)


class BookOrbitClient:
    def __init__(self, base_url):
        self._base_url = base_url.rstrip("/") + "/api/v1"
        self._session = requests.session()

    def _request(self, method, path, **kwargs):
        response = self._session.request(method, f"{self._base_url}{path}", **kwargs)
        response.raise_for_status()
        return response

    def _get(self, path):
        return self._request("GET", path).json()

    def _users(self):
        return self._get("/users")["users"]

    def _library_ids(self, names):
        return [
            library["id"]
            for library in self._get("/libraries")
            if library["name"] in names
        ]

    def _put_permissions(self, user, permissions):
        # The endpoint replaces the whole permission set
        self._request(
            "PUT",
            f"/users/{user['id']}/permissions",
            json={"permissionNames": sorted(permissions)},
        )

    def _grant_permissions(self, user, permissions):
        if user["isSuperuser"] or set(permissions) <= set(user["permissions"]):
            return

        self._put_permissions(user, {*user["permissions"], *permissions})

    def wait_until_ready(self, interval=1):
        while True:
            try:
                return self._get("/auth/setup-status")
            except requests.exceptions.RequestException:
                time.sleep(interval)

    def _authenticate(self, response):
        self._session.headers.update(
            {"Authorization": f"Bearer {response.json()['accessToken']}"}
        )

    def setup(self, username, name, email, password, setup_token):
        self._authenticate(
            self._request(
                "POST",
                "/auth/setup",
                json={
                    "username": username,
                    "name": name,
                    "email": email,
                    "password": password,
                },
                headers={"x-setup-token": setup_token},
            )
        )

    def login(self, username, password):
        response = self._session.post(
            f"{self._base_url}/auth/login",
            json={"username": username, "password": password},
        )

        if not response.ok:
            return False

        self._authenticate(response)
        return True

    def apply_oidc_provider(self, provider):
        path = f"/app-settings/oidc/providers/{provider['slug']}"

        body = {
            "displayName": provider["displayName"],
            "enabled": True,
            "issuerUri": provider["issuerUri"],
            "clientId": provider["clientId"],
            "scopes": provider["scopes"],
            "claimMapping": provider["claimMapping"],
            "autoProvision": provider["autoProvision"],
        }

        existing = self._session.get(f"{self._base_url}{path}")
        if existing.status_code == 404:
            self._request(
                "POST",
                "/app-settings/oidc/providers",
                json=body | {"slug": provider["slug"]},
            )
        else:
            existing.raise_for_status()
            self._request("PUT", path, json=body)

        desired = provider["groupMappings"]
        current = {
            mapping["oidcGroupClaim"]: mapping
            for mapping in self._get(f"{path}/group-mappings")
        }

        for group, mapping in current.items():
            if group not in desired:
                self._request("DELETE", f"{path}/group-mappings/{mapping['id']}")
            elif mapping["permissionName"] != desired[group]:
                self._request(
                    "PUT",
                    f"{path}/group-mappings/{mapping['id']}",
                    json={"permissionName": desired[group]},
                )

        for group, permission in desired.items():
            if group not in current:
                self._request(
                    "POST",
                    f"{path}/group-mappings",
                    json={"oidcGroupClaim": group, "permissionName": permission},
                )

    def ensure_library(self, library):
        existing = find_by_name(self._get("/libraries"), library["name"])

        if existing is None:
            self._request("POST", "/libraries", json=library)
            return

        # How files become books cannot be changed after creation
        if existing["organizationMode"] != library["organizationMode"]:
            sys.exit(
                f"bookorbit-setup: library {library['name']} uses organization mode "
                f"{existing['organizationMode']}, expected {library['organizationMode']}; "
                "delete the library so it can be recreated"
            )

        self._request(
            "PATCH",
            f"/libraries/{existing['id']}",
            json={
                key: library[key]
                for key in (
                    "watch",
                    "autoScanCronExpression",
                    "fileRenameEnabled",
                    "fileWriteEnabled",
                    "fileWriteKindleEnabled",
                    "fileWriteAudioMaxFileSizeMb",
                    "regexMetadata",
                    "metadataPrecedence",
                )
            },
        )

    def restrict_provider_metadata(self):
        path = "/metadata-preferences/global"

        preferences = self._get(path)

        # Providers disagree with the folder layout (other series names, their
        # own numbering, expected volume counts); series comes from the path only
        for field in ("seriesName", "seriesIndex"):
            preferences["fields"][field]["enabled"] = False

        # Open Library lists the values of every edition and BookOrbit takes the
        # first, often a translation's
        for field in ("language", "publisher"):
            preferences["fields"][field]["providers"] = [
                provider
                for provider in preferences["fields"][field]["providers"]
                if provider != "openLibrary"
            ]

        self._request("PUT", path, json=preferences)

    def grant_library_access(self, names):
        library_ids = self._library_ids(names)

        # New (e.g. OIDC) users get these libraries by default
        self._request(
            "PUT",
            "/app-settings/default-library-access",
            json={"libraryIds": library_ids},
        )

        for user in self._users():
            if user["isSuperuser"]:
                continue

            current = {
                item["libraryId"]
                for item in self._get(f"/users/{user['id']}/library-access")
            }

            self._request(
                "PUT",
                f"/users/{user['id']}/libraries",
                json={"libraryIds": sorted(current | set(library_ids))},
            )

    def _enable_on_import(self, path):
        config = self._get(path)
        config.update(enabled=True, triggerOnImport=True)

        self._request("PUT", path, json=config)

    def enable_metadata_fetch_on_import(self):
        self._enable_on_import("/book-metadata-fetch/config")

    def enable_author_enrichment(self):
        self._enable_on_import("/authors/enrichment/config")

    def apply_indexer_manager(self, manager, api_key, book_sources):
        path = "/admin/request-indexer-managers"

        existing = find_by_name(self._get(path)["managers"], manager["name"])

        body = manager | {"credential": api_key}
        if existing is None:
            manager_id = self._request("POST", path, json=body).json()["id"]
        else:
            manager_id = existing["id"]
            # The update payload rejects the type
            self._request(
                "PUT",
                f"{path}/{manager_id}",
                json={key: value for key, value in body.items() if key != "type"},
            )

        sources = self._request("POST", f"{path}/{manager_id}/sync").json()["manager"][
            "sources"
        ]

        missing = sorted(set(book_sources) - {source["name"] for source in sources})
        if missing:
            sys.exit(
                f"bookorbit-setup: Prowlarr indexers {missing} were not synced; "
                "check declarr and Prowlarr"
            )

        # Only book indexers are searched for requests
        for source in sources:
            wanted = source["name"] in book_sources
            if source["enabled"] != wanted:
                self._request(
                    "PUT",
                    f"{path}/{manager_id}/sources/{source['id']}",
                    json={"enabled": wanted},
                )

    def apply_download_client(self, client):
        path = "/admin/download-clients"

        existing = find_by_name(self._get(path)["clients"], client["name"])

        if existing is None:
            self._request("POST", path, json=client)
        else:
            # The update payload rejects the adapter type
            self._request(
                "PUT",
                f"{path}/{existing['id']}",
                json={
                    key: value for key, value in client.items() if key != "adapterType"
                },
            )

    def apply_tts_provider(self, provider):
        path = "/tts/admin/providers"

        existing = find_by_name(self._get(path), provider["name"])

        if existing is None:
            self._request("POST", path, json=provider)
        else:
            self._request(
                "PUT", f"{path}/{existing['id']}", json=provider | {"enabled": True}
            )

    def set_default_ebook_destination(self, library_name):
        library = find_by_name(self._get("/libraries"), library_name)
        if library is None:
            sys.exit(f"bookorbit-setup: library {library_name} not found")

        # No folder means the first folder of the library
        self._request(
            "PUT",
            "/admin/book-request-automation",
            json={
                "destinations": {
                    "ebook": {"libraryId": library["id"], "folderId": None}
                }
            },
        )

    def grant_permission(self, permission):
        for user in self._users():
            self._grant_permissions(user, [permission])

    def grant_admin_permissions(self, usernames, permissions):
        users = {user["username"].lower(): user for user in self._users()}

        for username in usernames:
            user = users.get(username.lower())

            if user is None:
                # BookOrbit creates the account on first OIDC login
                print(
                    f"bookorbit-setup: {username} has not signed in yet; restart bookorbit-setup after the first login to grant admin permissions"
                )
                continue

            self._grant_permissions(user, permissions)

    def grant_admin_library_editor(self, usernames, library_names):
        users = {user["username"].lower(): user for user in self._users()}

        for library_id in self._library_ids(library_names):
            path = f"/libraries/{library_id}/access"
            levels = {item["userId"]: item["accessLevel"] for item in self._get(path)}

            for username in usernames:
                user = users.get(username.lower())

                # grant_admin_permissions already reports users that have not signed in yet
                if user is None or user["isSuperuser"]:
                    continue

                # never downgrade an owner
                if levels.get(user["id"]) in ("editor", "owner"):
                    continue

                self._request(
                    "POST", path, json={"userId": user["id"], "accessLevel": "editor"}
                )

    def revoke_admin_permissions(self, usernames, permissions, keep):
        admins = {username.lower() for username in usernames}
        revoked = set(permissions) - set(keep)

        for user in self._users():
            if user["isSuperuser"] or user["username"].lower() in admins:
                continue

            remaining = set(user["permissions"]) - revoked
            if remaining != set(user["permissions"]):
                self._put_permissions(user, remaining)

    def revoke_admin_library_editor(self, usernames, library_names):
        users = {user["id"]: user for user in self._users()}
        admins = {username.lower() for username in usernames}

        for library_id in self._library_ids(library_names):
            path = f"/libraries/{library_id}/access"

            for item in self._get(path):
                # owners are never downgraded
                if item["accessLevel"] != "editor":
                    continue

                user = users.get(item["userId"])

                if user is None:
                    continue

                is_exempt = user["isSuperuser"] or user["username"].lower() in admins
                if is_exempt:
                    continue

                self._request(
                    "PATCH", f"{path}/{item['userId']}", json={"accessLevel": "viewer"}
                )


def main():
    client = BookOrbitClient(BASE_URL)
    library_names = [library["name"] for library in LIBRARIES]

    if client.wait_until_ready()["needsSetup"]:
        client.setup(
            ADMIN_USERNAME,
            ADMIN_NAME,
            ADMIN_EMAIL,
            ADMIN_PASSWORD,
            SETUP_BOOTSTRAP_TOKEN,
        )
    elif not client.login(ADMIN_USERNAME, ADMIN_PASSWORD):
        sys.exit("bookorbit-setup: could not authenticate as bootstrap admin")

    client.apply_oidc_provider(OIDC_PROVIDER)
    client.restrict_provider_metadata()

    for library in LIBRARIES:
        client.ensure_library(library)

    client.grant_library_access(library_names)
    client.enable_metadata_fetch_on_import()
    client.enable_author_enrichment()
    client.apply_indexer_manager(INDEXER_MANAGER, PROWLARR_API_KEY, BOOK_SOURCES)

    for download_client in DOWNLOAD_CLIENTS:
        client.apply_download_client(download_client)

    client.apply_tts_provider(TTS_PROVIDER)
    client.set_default_ebook_destination(DEFAULT_EBOOK_LIBRARY)
    client.grant_permission(REQUESTER_PERMISSION)
    client.grant_admin_permissions(ADMIN_USERNAMES, ADMIN_PERMISSIONS)
    client.grant_admin_library_editor(ADMIN_USERNAMES, library_names)
    client.revoke_admin_permissions(
        ADMIN_USERNAMES,
        ADMIN_PERMISSIONS,
        OIDC_PROVIDER["autoProvision"]["defaultPermissionNames"],
    )
    client.revoke_admin_library_editor(ADMIN_USERNAMES, library_names)


if __name__ == "__main__":
    main()
