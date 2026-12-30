import json
import os
import requests
import sys
import time


def read_credential(name):
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], name)) as f:
        return f.read().strip()


BASE_URL = "@baseUrl@"

DEFAULT_USERNAME = "@defaultUsername@"
DEFAULT_PASSWORD = "@defaultPassword@"
NEW_PASSWORD = read_credential("mealieAdminPassword")

SETUP_USER_NAME = "@setupUserName@"
SETUP_USER_EMAIL = "@setupUserEmail@"

# Each entry: {"name", "baseUrl", "model", "default"?, "image"?, "audio"?}.
# The boolean role flags select which of Mealie's defaultProviderId/imageProviderId/
# audioProviderId slots this provider is assigned to; a provider may fill more than one.
AI_PROVIDERS = json.loads(r"""@aiProviders@""")
AI_PROVIDER_API_KEY = read_credential("llmApiKey")
AI_PROVIDER_ROLES = ("default", "image", "audio")
AI_PROVIDER_TIMEOUT_SECONDS = 60 * 5


class MealieClient:
    def __init__(self, base_url):
        self._base_url = base_url.rstrip("/")
        self._session = requests.session()

    def _request(self, method, path, **kwargs):
        response = self._session.request(
            method, f"{self._base_url}/api{path}", **kwargs
        )
        response.raise_for_status()
        return response

    def _update_json(self, path, **changes):
        current = self._request("GET", path).json()
        self._request("PUT", path, json=current | changes)

    def wait_until_ready(self, interval=1):
        while True:
            try:
                self._request("GET", "/app/about")
                return
            except requests.exceptions.RequestException:
                time.sleep(interval)

    def login(self, username, password):
        response = self._session.post(
            f"{self._base_url}/api/auth/token",
            data={"username": username, "password": password},
        )

        return response.json()["access_token"] if response.ok else None

    def authenticate(self, token):
        self._session.headers.update({"Authorization": f"Bearer {token}"})

    def update_admin_password(self, current_password, new_password):
        self._request(
            "PUT",
            "/users/password",
            json={"currentPassword": current_password, "newPassword": new_password},
        )

    def update_setup_user(self, name, email):
        user = self._request("GET", "/users/self").json()

        self._request(
            "PUT",
            f"/users/{user['id']}",
            json=user | {"fullName": name, "email": email},
        )

    def update_household_preferences(self):
        self._update_json("/households/preferences", firstDayOfWeek=1)

    def update_group_preferences(self):
        self._update_json("/groups/preferences", showAnnouncements=False)

    def _upsert_ai_provider(self, provider, existing_ids):
        body = {
            "name": provider["name"],
            "baseUrl": provider["baseUrl"],
            "apiKey": AI_PROVIDER_API_KEY,
            "model": provider["model"],
            "timeout": AI_PROVIDER_TIMEOUT_SECONDS,
        }

        provider_id = existing_ids.get(provider["name"])
        if provider_id is None:
            return self._request(
                "POST", "/groups/ai-providers/providers", json=body
            ).json()["id"]

        self._request("PUT", f"/groups/ai-providers/providers/{provider_id}", json=body)
        return provider_id

    def apply_ai_providers(self, providers):
        existing_ids = {
            provider["name"]: provider["id"]
            for provider in self._request(
                "GET", "/groups/ai-providers/settings"
            ).json()["providers"]
        }
        provider_ids = [
            self._upsert_ai_provider(provider, existing_ids) for provider in providers
        ]

        # Roles without a flagged provider fall back to the first one
        assigned = {}
        for provider, provider_id in zip(providers, provider_ids):
            for role in AI_PROVIDER_ROLES:
                if provider.get(role):
                    assigned[role] = provider_id

        fallback = provider_ids[0] if provider_ids else None
        self._request(
            "PUT",
            "/groups/ai-providers/settings",
            json={
                f"{role}ProviderId": assigned.get(role, fallback)
                for role in AI_PROVIDER_ROLES
            },
        )

        # Only after the settings stopped referencing them
        configured_names = {provider["name"] for provider in providers}
        for name, provider_id in existing_ids.items():
            if name not in configured_names:
                self._request("DELETE", f"/groups/ai-providers/providers/{provider_id}")


def main():
    client = MealieClient(BASE_URL)
    client.wait_until_ready()

    token = client.login(DEFAULT_USERNAME, DEFAULT_PASSWORD)
    if token is not None:
        client.authenticate(token)
        client.update_admin_password(DEFAULT_PASSWORD, NEW_PASSWORD)

    token = client.login(DEFAULT_USERNAME, NEW_PASSWORD)
    if token is None:
        sys.exit("mealie-setup: could not authenticate as bootstrap admin")

    client.authenticate(token)

    client.update_setup_user(SETUP_USER_NAME, SETUP_USER_EMAIL)
    client.update_household_preferences()
    client.update_group_preferences()

    client.apply_ai_providers(AI_PROVIDERS)


if __name__ == "__main__":
    main()
