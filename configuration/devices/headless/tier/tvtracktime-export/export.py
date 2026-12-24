import datetime
import email.message
import os
import pathlib
import requests

RETENTION_DAYS = 30
FILE_PREFIX = "tvtracktime-export-"


def read_credential(name):
    with open(os.path.join(os.environ["CREDENTIALS_DIRECTORY"], name)) as f:
        return f.read().strip()


def export(api_url, api_key):
    session = requests.session()

    response = session.post(f"{api_url}/auth/login/api-key", json={"apiKey": api_key})
    response.raise_for_status()

    response = session.get(
        f"{api_url}/export",
        headers={"Authorization": f"Bearer {response.json()['token']}"},
    )
    response.raise_for_status()

    header = email.message.Message()
    header["Content-Disposition"] = response.headers["Content-Disposition"]

    return header.get_filename(), response.content


def write_export(export_dir, filename, content):
    path = export_dir / filename
    temporary_path = export_dir / f".syncthing.{path.name}.tmp"

    temporary_path.write_bytes(content)
    temporary_path.replace(path)


def delete_old_exports(export_dir):
    oldest_date = datetime.date.today() - datetime.timedelta(days=RETENTION_DAYS)

    for path in export_dir.glob(f"{FILE_PREFIX}*.json"):
        date = datetime.date.fromisoformat(path.stem.removeprefix(FILE_PREFIX))

        if date < oldest_date:
            path.unlink()


def main():
    export_dir = pathlib.Path("@exportDir@")

    filename, content = export(
        "@tvTrackTimeApiUrl@", read_credential("tvTrackTimeApiKey")
    )
    write_export(export_dir, filename, content)
    delete_old_exports(export_dir)


main()
