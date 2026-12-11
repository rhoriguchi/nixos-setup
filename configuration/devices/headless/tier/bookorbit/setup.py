import json
import os
import sys
import time

import requests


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


class BookOrbitClient(object):
    def __init__(self, base_url):
        self._base_url = base_url.rstrip("/") + "/api/v1"
        self._session = requests.session()

    def wait_until_ready(self, interval=1):
        while True:
            try:
                response = self._session.get(f"{self._base_url}/auth/setup-status")
                if response.ok:
                    return response.json()
            except requests.exceptions.RequestException:
                pass

            time.sleep(interval)

    def _authenticate(self, response):
        response.raise_for_status()
        self._session.headers.update(
            {"Authorization": f"Bearer {response.json()['accessToken']}"}
        )

    def setup(self, username, name, email, password, setup_token):
        self._authenticate(
            self._session.post(
                f"{self._base_url}/auth/setup",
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
        slug = provider["slug"]
        url = f"{self._base_url}/app-settings/oidc/providers"

        body = {
            "displayName": provider["displayName"],
            "enabled": True,
            "issuerUri": provider["issuerUri"],
            "clientId": provider["clientId"],
            "scopes": provider["scopes"],
            "claimMapping": provider["claimMapping"],
            "autoProvision": provider["autoProvision"],
        }

        existing = self._session.get(f"{url}/{slug}")
        if existing.status_code == 404:
            response = self._session.post(url, json=body | {"slug": slug})
        else:
            existing.raise_for_status()
            response = self._session.put(f"{url}/{slug}", json=body)
        response.raise_for_status()

        desired = provider["groupMappings"]
        response = self._session.get(f"{url}/{slug}/group-mappings")
        response.raise_for_status()

        seen = set()
        for mapping in response.json():
            group = mapping["oidcGroupClaim"]

            if group not in desired:
                response = self._session.delete(
                    f"{url}/{slug}/group-mappings/{mapping['id']}"
                )
                response.raise_for_status()
                continue

            if mapping["permissionName"] != desired[group]:
                response = self._session.put(
                    f"{url}/{slug}/group-mappings/{mapping['id']}",
                    json={"permissionName": desired[group]},
                )
                response.raise_for_status()

            seen.add(group)

        for group, permission in desired.items():
            if group not in seen:
                response = self._session.post(
                    f"{url}/{slug}/group-mappings",
                    json={"oidcGroupClaim": group, "permissionName": permission},
                )
                response.raise_for_status()

    def ensure_library(self, library):
        url = f"{self._base_url}/libraries"

        response = self._session.get(url)
        response.raise_for_status()

        existing = next(
            (item for item in response.json() if item["name"] == library["name"]),
            None,
        )

        if existing is None:
            response = self._session.post(url, json=library)
            response.raise_for_status()
            return

        # How files become books cannot be changed after creation
        if existing["organizationMode"] != library["organizationMode"]:
            sys.exit(
                f"bookorbit-setup: library {library['name']} uses organization mode "
                f"{existing['organizationMode']}, expected {library['organizationMode']}; "
                "delete the library so it can be recreated"
            )

        response = self._session.patch(
            f"{url}/{existing['id']}",
            json={
                key: library[key]
                for key in (
                    "watch",
                    "autoScanCronExpression",
                    "fileRenameEnabled",
                    "fileWriteEnabled",
                    "fileWriteKindleEnabled",
                    "regexMetadata",
                    "metadataPrecedence",
                )
            },
        )
        response.raise_for_status()

    def disable_provider_series_metadata(self):
        # Providers disagree with the folder layout (other series names, their
        # own numbering, expected volume counts); series comes from the path only
        url = f"{self._base_url}/metadata-preferences/global"

        response = self._session.get(url)
        response.raise_for_status()

        preferences = response.json()
        for field in ("seriesName", "seriesIndex"):
            preferences["fields"][field]["enabled"] = False

        response = self._session.put(url, json=preferences)
        response.raise_for_status()

    def grant_library_access(self, names):
        libraries = self._session.get(f"{self._base_url}/libraries")
        libraries.raise_for_status()
        library_ids = [item["id"] for item in libraries.json() if item["name"] in names]

        # New (e.g. OIDC) users get these libraries by default
        response = self._session.put(
            f"{self._base_url}/app-settings/default-library-access",
            json={"libraryIds": library_ids},
        )
        response.raise_for_status()

        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()

        for user in response.json()["users"]:
            if user["isSuperuser"]:
                continue

            url = f"{self._base_url}/users/{user['id']}"
            response = self._session.get(f"{url}/library-access")
            response.raise_for_status()
            current = {item["libraryId"] for item in response.json()}

            response = self._session.put(
                f"{url}/libraries",
                json={"libraryIds": sorted(current | set(library_ids))},
            )
            response.raise_for_status()

    def enable_metadata_fetch_on_import(self):
        url = f"{self._base_url}/book-metadata-fetch/config"

        response = self._session.get(url)
        response.raise_for_status()

        config = response.json()
        config.update(enabled=True, triggerOnImport=True)

        response = self._session.put(url, json=config)
        response.raise_for_status()

    def enable_author_enrichment(self):
        url = f"{self._base_url}/authors/enrichment/config"

        response = self._session.get(url)
        response.raise_for_status()

        config = response.json()
        config.update(enabled=True, triggerOnImport=True)

        response = self._session.put(url, json=config)
        response.raise_for_status()

    def apply_indexer_manager(self, manager, api_key, book_sources):
        url = f"{self._base_url}/admin/request-indexer-managers"

        response = self._session.get(url)
        response.raise_for_status()

        existing = next(
            (
                item
                for item in response.json()["managers"]
                if item["name"] == manager["name"]
            ),
            None,
        )

        body = manager | {"credential": api_key}
        if existing is None:
            response = self._session.post(url, json=body)
            response.raise_for_status()
            manager_id = response.json()["id"]
        else:
            manager_id = existing["id"]
            # The update payload rejects the type
            response = self._session.put(
                f"{url}/{manager_id}",
                json={key: value for key, value in body.items() if key != "type"},
            )
            response.raise_for_status()

        response = self._session.post(f"{url}/{manager_id}/sync")
        response.raise_for_status()
        sources = response.json()["manager"]["sources"]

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
                response = self._session.put(
                    f"{url}/{manager_id}/sources/{source['id']}",
                    json={"enabled": wanted},
                )
                response.raise_for_status()

    def apply_download_client(self, client):
        url = f"{self._base_url}/admin/download-clients"

        response = self._session.get(url)
        response.raise_for_status()

        existing = next(
            (
                item
                for item in response.json()["clients"]
                if item["name"] == client["name"]
            ),
            None,
        )

        if existing is None:
            response = self._session.post(url, json=client)
        else:
            # The update payload rejects the adapter type
            response = self._session.put(
                f"{url}/{existing['id']}",
                json={
                    key: value for key, value in client.items() if key != "adapterType"
                },
            )
        response.raise_for_status()

    def apply_tts_provider(self, provider):
        url = f"{self._base_url}/tts/admin/providers"

        response = self._session.get(url)
        response.raise_for_status()

        existing = next(
            (item for item in response.json() if item["name"] == provider["name"]),
            None,
        )

        if existing is None:
            response = self._session.post(url, json=provider)
        else:
            response = self._session.put(
                f"{url}/{existing['id']}", json=provider | {"enabled": True}
            )
        response.raise_for_status()

    def set_default_ebook_destination(self, library_name):
        response = self._session.get(f"{self._base_url}/libraries")
        response.raise_for_status()

        library = next(
            (item for item in response.json() if item["name"] == library_name), None
        )
        if library is None:
            sys.exit(f"bookorbit-setup: library {library_name} not found")

        # No folder means the first folder of the library
        response = self._session.put(
            f"{self._base_url}/admin/book-request-automation",
            json={
                "destinations": {
                    "ebook": {"libraryId": library["id"], "folderId": None}
                }
            },
        )
        response.raise_for_status()

    def grant_permission(self, permission):
        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()

        for user in response.json()["users"]:
            if user["isSuperuser"] or permission in user["permissions"]:
                continue

            # The endpoint replaces the whole permission set
            response = self._session.put(
                f"{self._base_url}/users/{user['id']}/permissions",
                json={"permissionNames": sorted({*user["permissions"], permission})},
            )
            response.raise_for_status()

    def grant_admin_permissions(self, usernames, permissions):
        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()
        users = {user["username"].lower(): user for user in response.json()["users"]}

        for username in usernames:
            user = users.get(username.lower())

            if user is None:
                # BookOrbit creates the account on first OIDC login
                print(
                    f"bookorbit-setup: {username} has not signed in yet; restart bookorbit-setup after the first login to grant admin permissions"
                )
                continue

            if user["isSuperuser"] or set(permissions) <= set(user["permissions"]):
                continue

            # The endpoint replaces the whole permission set
            response = self._session.put(
                f"{self._base_url}/users/{user['id']}/permissions",
                json={"permissionNames": sorted({*user["permissions"], *permissions})},
            )
            response.raise_for_status()

    def grant_admin_library_editor(self, usernames, library_names):
        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()
        users = {user["username"].lower(): user for user in response.json()["users"]}

        response = self._session.get(f"{self._base_url}/libraries")
        response.raise_for_status()
        library_ids = [item["id"] for item in response.json() if item["name"] in library_names]

        for library_id in library_ids:
            url = f"{self._base_url}/libraries/{library_id}/access"

            response = self._session.get(url)
            response.raise_for_status()
            levels = {item["userId"]: item["accessLevel"] for item in response.json()}

            for username in usernames:
                user = users.get(username.lower())

                # grant_admin_permissions already reports users that have not signed in yet
                if user is None or user["isSuperuser"]:
                    continue

                # never downgrade an owner
                if levels.get(user["id"]) in ("editor", "owner"):
                    continue

                response = self._session.post(
                    url, json={"userId": user["id"], "accessLevel": "editor"}
                )
                response.raise_for_status()

    def revoke_admin_permissions(self, usernames, permissions, keep):
        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()

        admins = {username.lower() for username in usernames}
        revoked = set(permissions) - set(keep)

        for user in response.json()["users"]:
            if user["isSuperuser"] or user["username"].lower() in admins:
                continue

            remaining = set(user["permissions"]) - revoked
            if remaining == set(user["permissions"]):
                continue

            # The endpoint replaces the whole permission set
            response = self._session.put(
                f"{self._base_url}/users/{user['id']}/permissions",
                json={"permissionNames": sorted(remaining)},
            )
            response.raise_for_status()

    def revoke_admin_library_editor(self, usernames, library_names):
        response = self._session.get(f"{self._base_url}/users")
        response.raise_for_status()
        users = {user["id"]: user for user in response.json()["users"]}

        response = self._session.get(f"{self._base_url}/libraries")
        response.raise_for_status()
        library_ids = [item["id"] for item in response.json() if item["name"] in library_names]

        admins = {username.lower() for username in usernames}

        for library_id in library_ids:
            url = f"{self._base_url}/libraries/{library_id}/access"

            response = self._session.get(url)
            response.raise_for_status()

            for item in response.json():
                # owners are never downgraded
                if item["accessLevel"] != "editor":
                    continue

                user = users.get(item["userId"])

                if user is None or user["isSuperuser"]:
                    continue

                if user["username"].lower() in admins:
                    continue

                response = self._session.patch(
                    f"{url}/{item['userId']}", json={"accessLevel": "viewer"}
                )
                response.raise_for_status()


def main():
    client = BookOrbitClient(BASE_URL)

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
    client.disable_provider_series_metadata()

    for library in LIBRARIES:
        client.ensure_library(library)

    client.grant_library_access([library["name"] for library in LIBRARIES])

    client.enable_metadata_fetch_on_import()

    client.enable_author_enrichment()

    client.apply_indexer_manager(INDEXER_MANAGER, PROWLARR_API_KEY, BOOK_SOURCES)

    for download_client in DOWNLOAD_CLIENTS:
        client.apply_download_client(download_client)

    client.apply_tts_provider(TTS_PROVIDER)

    client.set_default_ebook_destination(DEFAULT_EBOOK_LIBRARY)

    client.grant_permission(REQUESTER_PERMISSION)

    client.grant_admin_permissions(ADMIN_USERNAMES, ADMIN_PERMISSIONS)

    client.grant_admin_library_editor(
        ADMIN_USERNAMES, [library["name"] for library in LIBRARIES]
    )

    client.revoke_admin_permissions(
        ADMIN_USERNAMES,
        ADMIN_PERMISSIONS,
        OIDC_PROVIDER["autoProvision"]["defaultPermissionNames"],
    )

    client.revoke_admin_library_editor(
        ADMIN_USERNAMES, [library["name"] for library in LIBRARIES]
    )


if __name__ == "__main__":
    main()
