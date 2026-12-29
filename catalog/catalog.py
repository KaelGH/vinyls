"""Searches in the record catalogue made from the Discogs monthly export (CC0).

Releases are answered in the shape of MusicBrainz's search, which the app already reads.
"""
import functools
import math
import os
import re
import sqlite3
import threading
import time
import unicodedata
import zlib
from array import array
from pathlib import Path

FOLDER = Path(os.environ.get("CATALOG_FOLDER", "/data"))
PAGE = 25
CANDIDATES = 4000
SLOWEST = 4  # Seconds: the app gives up after 6.
VINYL, CD = 1, 2
COLUMNS = "r.id, r.artist, r.title, r.year, r.country, r.catno, r.format, r.discs, r.descr, r.color, r.pop"
# Said elsewhere in the row, or true of nearly every record.
COMMON = {"LP", "Album", "Stereo", "Mono", "EP", "Single", "Maxi-Single", "Mini-Album", "Compilation"}

local = threading.local()


def installed():
    """Folder of the export in use: update.py changes it under a running server."""
    return (FOLDER / "current").resolve()


def database(name="catalog"):
    """One connection per thread. The files of an export never change, so they need no lock."""
    folder = installed()
    opened, db = getattr(local, name, (None, None))
    if opened != folder:
        if db:
            db.close()
        db = sqlite3.connect(f"file:{folder / name}.db?mode=ro&immutable=1", uri=True)
        db.execute("PRAGMA mmap_size = 17179869184")
        setattr(local, name, (folder, db))
    deadline = time.monotonic() + SLOWEST
    db.set_progress_handler(lambda: time.monotonic() > deadline, 100_000)
    return db


def words(text):
    text = unicodedata.normalize("NFKD", text.lower())
    return re.findall(r"\w+", "".join(c for c in text if not unicodedata.combining(c)).replace("_", " "))


def edition(descriptions, color):
    parts = [color.strip()] if color.strip() else []
    for part in descriptions.split(", "):
        if part and part not in COMMON and "RPM" not in part and not part.endswith('"'):
            parts.append(part)
    return ", ".join(parts)


def sort_name(artist):
    return f"{artist[4:]}, The" if artist.startswith("The ") and len(artist) > 4 else artist


def media(kind, discs, descriptions):
    if not kind & VINYL:
        name = "CD"
    else:
        sizes = [size for size in ('7"', '10"', '12"') if size in descriptions.split(", ")]
        name = f"{sizes[0]} Vinyl" if sizes else '12" Vinyl' if "LP" in descriptions.split(", ") else "Vinyl"
    return [{"format": name}] * max(1, min(discs, 50))


def release(row, barcode=None):
    id, artist, title, year, country, catno, kind, discs, descriptions, color, _ = row
    if barcode is None:
        found = database().execute("SELECT code FROM bar WHERE release = ? LIMIT 1", (id,)).fetchone()
        barcode = found and found[0]
    return {
        "id": f"discogs:{id}",
        "title": title.strip(),
        "disambiguation": edition(descriptions, color),
        "date": str(year) if year else None,
        "country": country or None,
        "barcode": str(barcode).zfill(12) if barcode else None,
        "artist-credit": [{"name": artist, "artist": {"id": "", "name": artist, "sort-name": sort_name(artist)}}],
        "media": media(kind, discs, descriptions),
        "catalog-number": catno.split(", ")[0] or None,
    }


def by_barcode(code):
    rows = database().execute(
        f"SELECT {COLUMNS} FROM bar b JOIN release r ON r.id = b.release WHERE b.code = ? ORDER BY r.format, r.year, r.id",
        (code,),
    ).fetchall()
    return {"count": len(rows), "releases": [release(row, code) for row in rows]}


@functools.lru_cache(maxsize=500)
def ranked(folder, terms, kind, artist_only):
    """Only the numbers are kept: whole records would take 2 MB a search."""
    # The last word may still be being typed.
    query = " AND ".join([f'"{t}"' for t in terms[:-1]] + [f'"{terms[-1]}"' + ("*" if len(terms[-1]) > 1 else "")])
    match = f"{{artist}} : ({query})" if artist_only else f"({query})"
    compact = "".join(terms)
    if not artist_only and len(terms) > 1 and any(c.isdigit() for c in compact):
        match = f'{match} OR {{catno}} : "{compact}"'
    where = {"vinyl": "AND r.format & 1", "cd": "AND r.format = 2"}.get(kind, "")
    rows = database().execute(
        f"SELECT {COLUMNS}, r.master FROM (SELECT rowid AS id FROM fts WHERE fts MATCH ? LIMIT 200000) f "
        f"JOIN release r ON r.id = f.id WHERE 1 {where} ORDER BY r.pop DESC LIMIT {CANDIDATES}",
        (match,),
    ).fetchall()

    typed = set(terms)

    def score(row):
        """Share of the names that was typed, then how many editions the album has."""
        artist = set(words(row[1]))
        named = artist if typed <= artist else artist | set(words(row[2]))
        return len(typed & named) / max(1, len(named)) * 4 + math.log10(row[10] or 1)

    rows.sort(key=lambda row: (-score(row), row[3] or 9999, row[0]))

    # An artist's name was typed: a few editions of each album at a time, not a hundred of the first.
    seen = {}

    def turn(row):
        if not typed <= set(words(row[1])):
            return 0
        album = row[11] or -row[0]
        seen[album] = seen.get(album, 0) + 1
        return (seen[album] - 1) // 3

    turns = [turn(row) for row in rows]
    return array("q", [row[0] for _, row in sorted(zip(turns, rows), key=lambda pair: pair[0])])


def by_text(text, kind, artist_only, offset):
    terms = tuple(words(text))
    ids = ranked(installed(), terms, kind, artist_only) if terms else []
    query = f"SELECT {COLUMNS} FROM release r WHERE r.id = ?"
    return {"count": len(ids), "releases": [release(database().execute(query, (id,)).fetchone()) for id in ids[offset:offset + PAGE]]}


def disc_number(position):
    """A, B -> disc 1, C, D -> disc 2; "2-05", "CD2-5" -> disc 2."""
    numbered = re.match(r"\D*(\d+)[-.]\S", position)
    if numbered:
        return max(1, int(numbered[1]))
    side = re.match(r"([A-Z])\d*[a-z]?$", position)
    return (ord(side[1]) - ord("A")) // 2 + 1 if side else 1


def milliseconds(duration):
    if not re.fullmatch(r"\d+(:\d{1,2}){1,2}", duration):
        return None
    total = 0
    for part in duration.split(":"):
        total = total * 60 + int(part)
    return total * 1000 or None


def track_list(id):
    row = database("tracks").execute("SELECT data FROM track WHERE release = ?", (id,)).fetchone()
    tracks = []
    for line in zlib.decompress(row[0]).decode("utf-8", "replace").splitlines() if row else []:
        position, duration, title = line.split("\t", 2)
        tracks.append({
            "disc": disc_number(position),
            "number": position or str(len(tracks) + 1),
            "title": title,
            "length": milliseconds(duration),
        })
    return tracks
