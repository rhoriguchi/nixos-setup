import json
import os
import requests
import time


def read_credential(name):
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], name)) as f:
        return f.read().strip()


IN_PROGRESS_STATES = ("IN_PROGRESS", "NEWLY_AIRED")


def find_by_name(items, name, key="name"):
    return next((item for item in items if item[key].lower() == name.lower()), None)


class TVTrackTimeRequestHandler:
    def __init__(self, api_url, api_key):
        self._base_url = api_url.rstrip("/")
        self._session = requests.session()

        response = self._session.post(
            f"{self._base_url}/auth/login/api-key", json={"apiKey": api_key}
        )
        response.raise_for_status()

        self._session.headers.update(
            {"Authorization": f"Bearer {response.json()['token']}"}
        )

    def _get(self, path):
        response = self._session.get(f"{self._base_url}{path}")
        response.raise_for_status()
        return response.json()

    def get_in_progress_tvdb_ids(self):
        return [
            series["seriesId"]
            for series in self._get("/series")
            if series.get("state") in IN_PROGRESS_STATES
            if not series.get("archived")
        ]

    def get_unwatched_episodes(self, tvdb_id):
        unwatched = {
            season["number"]: [
                episode["number"]
                for episode in season.get("episodes", [])
                if episode.get("watchCount", 0) == 0
            ]
            for season in self._get(f"/series/{tvdb_id}").get("seasons", [])
        }

        return {season: episodes for season, episodes in unwatched.items() if episodes}


class SonarrHelper:
    def __init__(self, host_url, api_key, root_dir):
        self._base_url = f"{host_url}/api/v3"
        self._session = requests.session()
        self._session.headers.update({"X-Api-Key": api_key})
        self._root_dir = root_dir

        self._add_root_dir()

        self._quality_profile_id = self._get_quality_profile_id("Any")
        self._language = self._get_language("English")
        self._tag_id = self._get_tag_id("tv_track_time")

    def _get_quality_profile_id(self, name):
        profile = find_by_name(
            self._session.get(f"{self._base_url}/qualityprofile").json(), name
        )

        if profile is None:
            raise ValueError(f'No quality profile found with name "{name}"')

        return profile["id"]

    def _get_language(self, name):
        language = find_by_name(
            self._session.get(f"{self._base_url}/language").json(), name
        )

        if language is None:
            raise ValueError(f'No language found with name "{name}"')

        return {"id": language["id"], "name": language["name"]}

    def _get_tag_id(self, label):
        tag = find_by_name(
            self._session.get(f"{self._base_url}/tag").json(), label, key="label"
        )

        if tag is not None:
            return tag["id"]

        return self._session.post(
            f"{self._base_url}/tag", json={"label": label}
        ).json()["id"]

    def _add_root_dir(self):
        folders = self._session.get(f"{self._base_url}/rootFolder").json()

        if not any(folder["path"] == self._root_dir for folder in folders):
            self._session.post(
                f"{self._base_url}/rootFolder", json={"path": self._root_dir}
            )

    def _get_all_series(self):
        return self._session.get(f"{self._base_url}/series").json()

    def _lookup_series(self, tvdb_id):
        series = self._session.get(
            f"{self._base_url}/series/lookup", params={"term": f"tvdb:{tvdb_id}"}
        ).json()

        if len(series) != 1:
            raise ValueError(
                f'Expected exactly one series for tvdb_id "{tvdb_id}", got {len(series)}'
            )

        return series[0]

    def _get_episodes(self, series_id):
        return self._session.get(
            f"{self._base_url}/episode", params={"seriesId": series_id}
        ).json()

    def _wait_for_episodes(self, series_id, timeout=120, interval=2):
        deadline = time.monotonic() + timeout

        while not self._get_episodes(series_id):
            if time.monotonic() >= deadline:
                raise TimeoutError(
                    f"Timed out waiting for Sonarr to populate episodes for series {series_id}"
                )

            time.sleep(interval)

    def _set_episode_monitored(self, episode_id, monitored):
        self._session.put(
            f"{self._base_url}/episode/monitor",
            json={"episodeIds": [episode_id], "monitored": monitored},
        )

    def _command(self, **body):
        self._session.post(f"{self._base_url}/command", json=body)

    def _untag_and_unmonitor(self, series_id):
        series = self._session.get(f"{self._base_url}/series/{series_id}").json()

        self._session.put(
            f"{self._base_url}/series",
            json={
                **series,
                "tags": [tag for tag in series["tags"] if tag != self._tag_id],
                "monitored": False,
                "seasons": [
                    season | {"monitored": False} for season in series["seasons"]
                ],
            },
        )

        for episode in self._get_episodes(series_id):
            if episode["monitored"]:
                self._set_episode_monitored(episode["id"], False)

    def delete_all_missing_series(self, tvdb_ids):
        for series in self._get_all_series():
            if self._tag_id not in series["tags"] or series["tvdbId"] in tvdb_ids:
                continue

            if any(
                    episode.get("hasFile") for episode in self._get_episodes(series["id"])
            ):
                print(
                    f'Untagging and unmonitoring "{series["title"]}" (episodes downloaded)'
                )
                self._untag_and_unmonitor(series["id"])
            else:
                print(f'Removing "{series["title"]}"')
                self._session.delete(
                    f"{self._base_url}/series/{series['id']}",
                    params={"deleteFiles": False},
                )

    def add_series(self, tvdb_id):
        series = self._lookup_series(tvdb_id)

        if "id" in series:
            return

        print(f'Adding "{series["title"]}"')

        response = self._session.post(
            f"{self._base_url}/series",
            json={
                **series,
                "addOptions": {"monitor": "none"},
                "rootFolderPath": self._root_dir,
                "qualityProfileId": self._quality_profile_id,
                "language": self._language,
                "tags": [self._tag_id],
            },
        )
        self._wait_for_episodes(response.json()["id"])

    def set_series_monitored(self, tvdb_id, unwatched):
        series = self._lookup_series(tvdb_id)

        if "id" not in series:
            raise ValueError(f'Series with tvdb_id "{tvdb_id}" not added')

        self._session.put(
            f"{self._base_url}/series",
            json={
                **series,
                "monitored": True,
                "seasons": [
                    season | {"monitored": True} for season in series["seasons"]
                ],
                "seasonFolder": len(unwatched) > 1,
                "tags": sorted({*series["tags"], self._tag_id}),
            },
        )

        for episode in self._get_episodes(series["id"]):
            monitored = episode["episodeNumber"] in unwatched.get(
                episode["seasonNumber"], []
            )

            if episode["monitored"] != monitored:
                self._set_episode_monitored(episode["id"], monitored)

                if monitored:
                    self._command(name="EpisodeSearch", episodeIds=[episode["id"]])

    def refresh_series(self):
        self._command(name="RefreshSeries")


def main():
    tv_track_time = TVTrackTimeRequestHandler(
        "@tvTrackTimeApiUrl@", read_credential("tvTrackTimeApiKey")
    )
    sonarr = SonarrHelper(
        "@sonarApiUrl@", read_credential("sonarApiKey"), "@sonarrRootDir@"
    )

    excluded_tvdb_ids = json.loads("[@excludedTvdbIds@]")
    tvdb_ids = [
        tvdb_id
        for tvdb_id in tv_track_time.get_in_progress_tvdb_ids()
        if tvdb_id not in excluded_tvdb_ids
    ]

    sonarr.delete_all_missing_series(tvdb_ids)

    for tvdb_id in tvdb_ids:
        unwatched = tv_track_time.get_unwatched_episodes(tvdb_id)

        if unwatched:
            sonarr.add_series(tvdb_id)
            sonarr.set_series_monitored(tvdb_id, unwatched)

    sonarr.refresh_series()


main()
