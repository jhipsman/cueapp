"""Fail on known household wiring in public inputs or the built APK.

Run from the repository root with an optional APK argument. This catches
regressions in packaged resources as well as source. It cannot prove network
isolation or replace the staging traffic check.
"""
import sys
from pathlib import Path
from zipfile import ZipFile


MARKERS = (
    b"app.cue.tv", b"app.cue.home", b"app/cue/tv/", b"app/cue/home/",
    b"cue_session", b"x-cue-profile", b"cue-tv.keystore", b"default_server",
    b"https://cuetv.me", b"http://cuetv.me", b"/api/auth/tv-link",
    b"/api/play/frames", b"/api/watch/",
)


def check(name, data):
    # Android binary resources can store strings as UTF-16LE.
    data = data.lower()
    for marker in MARKERS:
        if marker in data or marker.decode().encode("utf-16le") in data:
            raise SystemExit(f"Household reference found in {name}")
    if Path(name).suffix.lower() in {".keystore", ".jks", ".db", ".env", ".pem"}:
        raise SystemExit(f"Unexpected private file in {name}")


def main():
    tv = Path("public-tv")
    site = Path("public-site")
    connect = Path("public-connect")
    for path in [site / "index.html", site / "preview.html", site / "server.mjs",
                 connect / "index.html", connect / "phone.css", connect / "phone.js",
                 connect / "server.mjs", connect / "Dockerfile", connect / "compose.yml",
                 connect / "nginx.conf",
                 tv / "build.gradle.kts", tv / "settings.gradle.kts",
                 *(tv / "src/main").rglob("*")]:
        if path.is_file():
            check(str(path), path.read_bytes())
    if len(sys.argv) > 1:
        with ZipFile(sys.argv[1]) as apk:
            for entry in apk.namelist():
                check(entry, apk.read(entry))
    print("Public product isolation checks passed")


if __name__ == "__main__":
    main()
