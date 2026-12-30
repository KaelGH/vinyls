"""Rebuilds the catalogue from the latest monthly export of Discogs, if it isn't the one in use.

    python3 update.py        CATALOG_FOLDER as in catalog.py

Each export has its folder, and `current` points to the one in use: the servers follow it by themselves.
Whatever fails leaves `current` as it was. The previous export stays until the next update.
"""
import fcntl
import gzip
import hashlib
import io
import os
import re
import shutil
import sqlite3
import subprocess
import time
import urllib.request
from datetime import date
from http.client import HTTPException
from pathlib import Path

import catalog

SOURCE = "https://data.discogs.com/"
CLIENT = {"User-Agent": "catalog-update/1.0"}
TOOLS = Path(__file__).parent
ATTEMPTS = 10
PAUSE = 30
SMALLEST = 0.98  # Of the number of records in use
LAYOUT = 2  # Of the databases: raise it when it changes, to build them again from the same export


class Download(io.RawIOBase):
    """Read as it arrives, resumed where it was cut: the export never lands on the disk."""

    def __init__(self, url):
        self.url, self.response, self.etag = url, None, None
        self.position, self.size, self.failures = 0, None, 0
        self.sha256 = hashlib.sha256()

    def readable(self):
        return True

    def readinto(self, buffer):
        while self.position != self.size:
            try:
                if not self.response:
                    self.open()
                count = self.response.readinto(buffer)
                if not count:
                    raise ConnectionError("cut")
            except (OSError, HTTPException) as error:
                self.response = None
                self.failures += 1
                if self.failures == ATTEMPTS:
                    raise
                print(f"{error!r} at {self.position}, trying again", flush=True)
                time.sleep(PAUSE)
                continue
            self.failures = 0
            self.position += count
            self.sha256.update(buffer[:count])
            return count
        return 0

    def open(self):
        request = urllib.request.Request(self.url, headers=CLIENT | {"Range": f"bytes={self.position}-"})
        response = urllib.request.urlopen(request, timeout=60)
        size = int(response.headers["Content-Range"].rpartition("/")[2])
        if self.size and (size, response.headers["ETag"]) != (self.size, self.etag):
            raise SystemExit("The export changed while it was downloaded")
        self.response, self.size, self.etag = response, size, response.headers["ETag"]


def read(query):
    with urllib.request.urlopen(urllib.request.Request(SOURCE + query, headers=CLIENT), timeout=60) as response:
        return response.read().decode()


def link(name):
    return f"?download=data%2F{name[8:12]}%2F{name}"


def latest():
    """Name and checksum of the last export. The checksums are published with the files."""
    for year in (date.today().year, date.today().year - 1):
        days = re.findall(r"discogs_(\d{8})_CHECKSUM\.txt", read(f"?prefix=data/{year}/"))
        for day in sorted(set(days), reverse=True):
            name = f"discogs_{day}_releases.xml.gz"
            checksum = re.search(rf"^([0-9a-f]{{64}})\s+{re.escape(name)}\s*$", read(link(f"discogs_{day}_CHECKSUM.txt")), re.M)
            if checksum:
                return day, name, checksum[1]
    raise SystemExit("No export found")


def build(name, checksum, folder):
    download = Download(SOURCE + link(name))
    builders = [
        subprocess.Popen([TOOLS / f"build_{kind}", folder / file], stdin=subprocess.PIPE)
        for kind, file in (("catalog", "catalog.db"), ("tracks", "tracks.db"))
    ]
    try:
        with gzip.open(io.BufferedReader(download, 1 << 20)) as export:
            while chunk := export.read(1 << 20):
                for builder in builders:
                    builder.stdin.write(chunk)
        for builder in builders:
            builder.stdin.close()
        if any([builder.wait() for builder in builders]):
            raise SystemExit("The export couldn't be read")
    finally:
        for builder in builders:
            builder.kill()
    if download.sha256.hexdigest() != checksum:
        raise SystemExit("The export is damaged")

    db = sqlite3.connect(folder / "catalog.db")
    db.executescript((TOOLS / "finish_catalog.sql").read_text())
    db.close()


def counts(folder):
    totals = []
    for file, table in (("catalog.db", "release"), ("tracks.db", "track")):
        db = sqlite3.connect(f"file:{folder / file}?mode=ro", uri=True)
        totals.append(db.execute(f"SELECT count(*) FROM {table}").fetchone()[0])
        db.close()
    return totals


def check(folder, previous):
    for file in ("catalog.db", "tracks.db"):
        db = sqlite3.connect(f"file:{folder / file}?mode=ro", uri=True)
        if db.execute("PRAGMA quick_check").fetchone()[0] != "ok":
            raise SystemExit(f"{file} is damaged")
        db.close()
    found = counts(folder)
    expected = counts(previous) if previous else [1, 1]
    if any(new < old * SMALLEST for new, old in zip(found, expected)):
        raise SystemExit(f"Too few records: {found}, instead of {expected}")
    return found


def main():
    """One at a time. The system lifts the lock when the process ends, however it ends."""
    lock = os.open(catalog.FOLDER, os.O_RDONLY)
    try:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return print("Another update is running")
        run()
    finally:
        os.close(lock)


def run():
    current = catalog.FOLDER / "current"
    in_use = current.resolve() if current.exists() else None
    day, name, checksum = latest()
    version = f"{day}-{LAYOUT}"
    if in_use and in_use.name >= version:
        return print(f"{in_use.name} is up to date")

    for folder in catalog.FOLDER.glob("[0-9]" * 8 + "*"):
        if not in_use or folder.name != in_use.name:
            shutil.rmtree(folder)
    folder = catalog.FOLDER.resolve() / version
    folder.mkdir()
    build(name, checksum, folder)
    found = check(folder, in_use)

    pointer = catalog.FOLDER / "next"
    pointer.unlink(missing_ok=True)
    pointer.symlink_to(version)
    pointer.replace(current)
    print(f"{version} in use: {found[0]} records, {found[1]} track lists")


if __name__ == "__main__":
    main()
