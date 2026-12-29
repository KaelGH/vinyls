import os
import sqlite3
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest.mock import patch

data = Path(tempfile.mkdtemp())
folder = data / "current"
folder.mkdir()
os.environ |= {"CATALOG_FOLDER": str(data), "CATALOG_APP": "TEAM.app.test", "CATALOG_SECRET": "ab" * 32}

from starlette.testclient import TestClient

import catalog
import server


def setUpModule():
    db = sqlite3.connect(folder / "catalog.db")
    db.executescript("""
        CREATE TABLE release(id INTEGER PRIMARY KEY,master INT,artist TEXT,title TEXT,year INT,country TEXT,label TEXT,catno TEXT,format INT,discs INT,descr TEXT,color TEXT);
        CREATE TABLE bar(code INT,release INT);
        INSERT INTO release VALUES(42, NULL, 'Zorglüb', 'Essai', 2001, 'France', 'Test', 'ZT 1', 1, 2, 'LP, Reissue', 'Red');
        INSERT INTO release VALUES(43, NULL, 'Zorglüb', 'Autre', 2003, 'France', 'Test', 'ZT 2', 2, 1, 'Album', '');
        INSERT INTO bar VALUES(123456789012, 42);
    """)
    db.executescript((Path(__file__).parent / "finish_catalog.sql").read_text())
    db = sqlite3.connect(folder / "tracks.db")
    db.execute("CREATE TABLE track(release INTEGER PRIMARY KEY,data BLOB)")
    db.execute("INSERT INTO track VALUES(42, ?)", (zlib.compress("A1\t3:05\tPremier\nC1\t\tSuite".encode()),))
    db.commit()


class ServerTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(server.app, headers={"Authorization": f"Bearer {server.gate.token()}"})

    def get(self, path, status=200):
        response = self.client.get(f"/api/v0r1/{path}")
        self.assertEqual(response.status_code, status, response.text)
        return response.json()

    def titles(self, path):
        return [release["title"] for release in self.get(path)["releases"]]

    def test_searches(self):
        self.assertEqual(self.titles("releases?barcode=0123456789012"), ["Essai"])
        self.assertEqual(self.titles("releases?q=zorglub"), ["Essai", "Autre"])
        self.assertEqual(self.titles("releases?q=zorglub&format=cd"), ["Autre"])
        self.assertEqual(self.titles("releases?q=essai&artist=1"), [])
        self.assertEqual(self.titles("releases?q=zorglub&offset=25"), [])
        self.assertEqual(self.titles("releases?q=%22%29%20OR%20*"), [])

    def test_shape_of_a_release(self):
        release = self.get("releases?barcode=123456789012")["releases"][0]
        self.assertEqual(release["id"], "discogs:42")
        self.assertEqual(release["media"], [{"format": '12" Vinyl'}] * 2)
        self.assertEqual(release["disambiguation"], "Red, Reissue")
        self.assertEqual(release["barcode"], "123456789012")

    def test_tracks(self):
        tracks = self.get("releases/42/tracks")
        self.assertEqual([(t["disc"], t["title"], t["length"]) for t in tracks], [(1, "Premier", 185000), (2, "Suite", None)])
        self.assertEqual(self.get("releases/7/tracks"), [])

    def test_bad_requests(self):
        for path in ("releases", "releases?q=%20", "releases?barcode=abc", "releases?q=a&offset=-1"):
            self.get(path, 400)
        self.get("releases/abc/tracks", 404)

    def test_closed_without_a_token(self):
        stranger = TestClient(server.app)
        for path in ("releases?q=zorglub", "releases/42/tracks", "nothing", "challenge/"):
            self.assertEqual(stranger.get(f"/api/v0r1/{path}", follow_redirects=False).status_code, 401)
        self.assertEqual(stranger.get("/api/v0r1/releases?q=a", headers={"Authorization": "Bearer é.0.x".encode()}).status_code, 401)
        self.assertEqual(stranger.get("/api/v0r1/challenge").status_code, 200)
        self.assertEqual(stranger.get("/health").status_code, 200)

    def test_healthy_before_the_first_update(self):
        with patch.object(catalog, "FOLDER", data / "empty"), patch("sys.stderr"):
            self.assertEqual(self.client.get("/health").status_code, 200)
            self.get("releases?q=before", 503)

    def test_refused_bodies(self):
        for path in ("attest", "token"):
            for content, status in ((b"{}", 403), (b"nope", 400), (b"\xff", 400), (b" " * 40_000, 413)):
                self.assertEqual(self.client.post(f"/api/v0r1/{path}", content=content).status_code, status)

    def test_slow_search_is_cut(self):
        with patch.object(catalog, "SLOWEST", -1):
            db = catalog.database()
            with self.assertRaises(sqlite3.OperationalError):
                db.execute("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n LIMIT 9999999) SELECT max(i) FROM n").fetchone()


if __name__ == "__main__":
    unittest.main()
