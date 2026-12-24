import collections
import os
import pathlib
import re
import requests
import time

API_URL = "https://api.myanimelist.net/v2"
RETENTION_SECONDS = 30 * 24 * 60 * 60
FILE_NAME = re.compile(r"(?:anime|manga)list_(\d+)_-_\d+\.xml")

FIELDS = {
    "anime": "media_type,num_episodes,list_status{status,score,num_episodes_watched,is_rewatching,start_date,finish_date,priority,num_times_rewatched,rewatch_value,tags,comments}",
    "manga": "num_volumes,num_chapters,list_status{status,score,num_volumes_read,num_chapters_read,is_rereading,start_date,finish_date,priority,num_times_reread,reread_value,tags,comments}",
}

EXPORT_TYPES = {"anime": 1, "manga": 2}

STATUSES = {
    "anime": {
        "watching": "Watching",
        "completed": "Completed",
        "on_hold": "On-Hold",
        "dropped": "Dropped",
        "plan_to_watch": "Plan to Watch",
    },
    "manga": {
        "reading": "Reading",
        "completed": "Completed",
        "on_hold": "On-Hold",
        "dropped": "Dropped",
        "plan_to_read": "Plan to Read",
    },
}

SERIES_TYPES = {
    "tv": "TV",
    "movie": "Movie",
    "ova": "OVA",
    "ona": "ONA",
    "special": "Special",
    "tv_special": "TV Special",
    "music": "Music",
    "pv": "PV",
    "cm": "CM",
    "unknown": "Unknown",
}

PRIORITIES = ["Low", "Medium", "High"]
REPEAT_VALUES = ["", "Very Low", "Low", "Medium", "High", "Very High"]


def read_credential(name):
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], name)) as f:
        return f.read().strip()


def fetch_list(session, user_name, list_type):
    url = f"{API_URL}/users/{user_name}/{list_type}list"
    params = {
        "fields": FIELDS[list_type],
        "limit": 1000,
        "nsfw": "true",
        "sort": f"{list_type}_title",
    }
    entries = []

    while url:
        response = session.get(url, params=params)
        response.raise_for_status()

        page = response.json()
        entries.extend(page["data"])

        url = page["paging"].get("next")
        params = None

    return entries


def cdata(text):
    escaped = text.replace("]]>", "]]]]><![CDATA[>")

    return f"<![CDATA[{escaped}]]>"


def format_date(date):
    # MAL returns partial dates as "2020" or "2020-05", its XML pads them with zeros
    parts = date.split("-") if date else ["0000"]

    return "-".join([*parts, "00", "00"][:3])


def anime_fields(node, list_status):
    return {
        "series_animedb_id": node["id"],
        "series_title": cdata(node["title"]),
        "series_type": SERIES_TYPES[node["media_type"]],
        "series_episodes": node["num_episodes"],
        "my_id": 0,
        "my_watched_episodes": list_status["num_episodes_watched"],
        "my_start_date": format_date(list_status.get("start_date")),
        "my_finish_date": format_date(list_status.get("finish_date")),
        "my_rated": "",
        "my_score": list_status["score"],
        "my_storage": "",
        "my_storage_value": "0.00",
        "my_status": STATUSES["anime"][list_status["status"]],
        "my_comments": cdata(list_status.get("comments", "")),
        "my_times_watched": list_status.get("num_times_rewatched", 0),
        "my_rewatch_value": REPEAT_VALUES[list_status.get("rewatch_value", 0)],
        "my_priority": PRIORITIES[list_status.get("priority", 0)].upper(),
        "my_tags": cdata(", ".join(list_status.get("tags", []))),
        "my_rewatching": int(list_status["is_rewatching"]),
        "my_rewatching_ep": 0,
        "my_discuss": 1,
        "my_sns": "default",
        "update_on_import": 0,
    }


def manga_fields(node, list_status):
    return {
        "manga_mangadb_id": node["id"],
        "manga_title": cdata(node["title"]),
        "manga_volumes": node["num_volumes"],
        "manga_chapters": node["num_chapters"],
        "my_id": 0,
        "my_read_volumes": list_status["num_volumes_read"],
        "my_read_chapters": list_status["num_chapters_read"],
        "my_start_date": format_date(list_status.get("start_date")),
        "my_finish_date": format_date(list_status.get("finish_date")),
        "my_scanalation_group": cdata(""),
        "my_score": list_status["score"],
        "my_storage": "",
        "my_retail_volumes": 0,
        "my_status": STATUSES["manga"][list_status["status"]],
        "my_comments": cdata(list_status.get("comments", "")),
        "my_times_read": list_status.get("num_times_reread", 0),
        "my_tags": cdata(", ".join(list_status.get("tags", []))),
        "my_priority": PRIORITIES[list_status.get("priority", 0)],
        "my_reread_value": REPEAT_VALUES[list_status.get("reread_value", 0)],
        "my_rereading": "YES" if list_status["is_rereading"] else "NO",
        "my_discuss": "YES",
        "my_sns": "default",
        "update_on_import": 0,
    }


FIELD_BUILDERS = {"anime": anime_fields, "manga": manga_fields}


def element(name, fields):
    children = "".join(f"\t\t<{key}>{value}</{key}>\n" for key, value in fields.items())

    return f"\t<{name}>\n{children}\t</{name}>\n"


def build_xml(list_type, user_id, user_name, entries):
    status_counts = collections.Counter(
        entry["list_status"]["status"] for entry in entries
    )

    info = {
        "user_id": user_id,
        "user_name": user_name,
        "user_export_type": EXPORT_TYPES[list_type],
        f"user_total_{list_type}": len(entries),
    }
    for status in STATUSES[list_type]:
        info[f"user_total_{status.replace('_', '')}"] = status_counts[status]

    elements = [element("myinfo", info)]
    elements.extend(
        element(
            list_type,
            FIELD_BUILDERS[list_type](entry["node"], entry["list_status"]),
        )
        for entry in entries
    )

    return f'<?xml version="1.0" encoding="UTF-8" ?>\n<myanimelist>\n{"".join(elements)}</myanimelist>\n'


def export(user_id, user_name, client_id):
    session = requests.session()
    session.headers["X-MAL-CLIENT-ID"] = client_id

    return {
        list_type: build_xml(
            list_type,
            user_id,
            user_name,
            fetch_list(session, user_name, list_type),
        )
        for list_type in FIELDS
    }


def write_export(export_dir, user_id, list_type, content):
    path = export_dir / f"{list_type}list_{int(time.time())}_-_{user_id}.xml"
    temporary_path = export_dir / f".syncthing.{path.name}.tmp"

    temporary_path.write_text(content, encoding="utf-8")
    temporary_path.replace(path)


def delete_old_exports(export_dir):
    oldest_timestamp = time.time() - RETENTION_SECONDS

    for path in export_dir.iterdir():
        match = FILE_NAME.fullmatch(path.name)

        if match and int(match[1]) < oldest_timestamp:
            path.unlink()


def main():
    export_dir = pathlib.Path("@exportDir@")

    contents = export("@userId@", "@userName@", read_credential("malClientId"))
    for list_type, content in contents.items():
        write_export(export_dir, "@userId@", list_type, content)

    delete_old_exports(export_dir)


main()
