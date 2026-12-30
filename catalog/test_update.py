"""Needs a C compiler, expat and SQLite."""
import gzip
import hashlib
import re
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

import catalog
import update

HERE = Path(__file__).parent


def export(count):
    releases = "".join(
        f'<release id="{i}"><artists><artist><name>Zorglub</name></artist></artists><title>Essai {i}</title>'
        '<formats><format name="Vinyl" qty="1" text=""/></formats><tracklist><track><position>A1</position>'
        "<title>Premier</title><duration>3:05</duration></track></tracklist></release>"
        for i in range(1, count + 1)
    )
    return gzip.compress(f"<releases>{releases}</releases>".encode())


class Discogs(BaseHTTPRequestHandler):
    exports, damaged, cuts = {}, False, 0

    def do_GET(self):
        query = parse_qs(urlsplit(self.path).query)
        if "prefix" in query:
            return self.reply("".join(f"discogs_{day}_CHECKSUM.txt " for day in self.exports if day[:4] in query["prefix"][0]).encode())
        day, kind = re.search(r"discogs_(\d+)_(\w+)", query["download"][0]).groups()
        data = self.exports[day]
        if kind == "CHECKSUM":
            digest = hashlib.sha256(b"other" if self.damaged else data).hexdigest()
            return self.reply(f"{digest} discogs_{day}_releases.xml.gz\n".encode())
        start = int(self.headers["Range"][6:-1])
        self.send_response(206)
        self.send_header("Content-Range", f"bytes {start}-{len(data) - 1}/{len(data)}")
        self.send_header("Content-Length", str(len(data) - start))
        self.end_headers()
        if Discogs.cuts:
            Discogs.cuts -= 1
            return self.wfile.write(data[start:start + 100])
        self.wfile.write(data[start:])

    def reply(self, data):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


class UpdateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tools = Path(tempfile.mkdtemp())
        for name in ("catalog", "tracks"):
            subprocess.run(["cc", "-w", "-o", cls.tools / f"build_{name}", HERE / f"build_{name}.c", "-lexpat", "-lsqlite3", "-lz"], check=True)
        (cls.tools / "finish_catalog.sql").write_text((HERE / "finish_catalog.sql").read_text())
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Discogs)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()

    def setUp(self):
        Discogs.exports, Discogs.damaged, Discogs.cuts = {"20260101": export(100)}, False, 0
        for target, name, value in (
            (catalog, "FOLDER", Path(tempfile.mkdtemp())), (update, "TOOLS", self.tools), (update, "PAUSE", 0),
            (update, "SOURCE", f"http://127.0.0.1:{self.server.server_port}/"),
        ):
            patcher = patch.object(target, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def found(self):
        return catalog.by_text("zorglub", None, False, 0)["count"]

    def fails(self):
        with self.assertRaises((SystemExit, OSError)):
            update.main()

    def folders(self):
        return sorted(folder.name for folder in catalog.FOLDER.iterdir())

    def test_new_export_replaces_the_old_one_under_a_running_server(self):
        update.main()
        self.assertEqual(self.found(), 100)
        Discogs.exports["20260201"] = export(120)
        update.main()
        self.assertEqual(self.found(), 120)
        self.assertEqual(catalog.track_list(120)[0]["title"], "Premier")
        self.assertEqual(self.folders(), ["20260101-2", "20260201-2", "current"])
        Discogs.exports["20260301"] = export(130)
        update.main()
        self.assertEqual(self.folders(), ["20260201-2", "20260301-2", "current"])

    def test_same_export_is_not_built_again(self):
        update.main()
        with patch.object(update, "build", side_effect=AssertionError):
            update.main()

    def test_new_layout_is_built_from_the_same_export(self):
        update.main()
        with patch.object(update, "LAYOUT", 3):
            update.main()
        self.assertEqual(self.found(), 100)
        self.assertEqual(self.folders(), ["20260101-2", "20260101-3", "current"])

    def test_one_update_at_a_time_even_after_a_kill(self):
        script = (
            "import sys, time, pathlib, catalog, update\n"
            "catalog.FOLDER, update.SOURCE = pathlib.Path(sys.argv[1]), sys.argv[2]\n"
            "update.build = lambda *_: (print('building', flush=True), time.sleep(60))\n"
            "update.main()"
        )
        other = subprocess.Popen([sys.executable, "-c", script, catalog.FOLDER, update.SOURCE], cwd=HERE, stdout=subprocess.PIPE)
        self.addCleanup(other.stdout.close)
        self.addCleanup(other.wait)
        self.addCleanup(other.kill)
        self.assertEqual(other.stdout.readline(), b"building\n")
        update.main()
        self.assertEqual(self.folders(), ["20260101-2"])
        other.kill()
        other.wait()
        update.main()
        self.assertEqual(self.found(), 100)

    def test_failure_lifts_the_lock(self):
        with patch.object(update, "build", side_effect=SystemExit):
            self.fails()
        update.main()
        self.assertEqual(self.found(), 100)

    def test_cut_download_resumes(self):
        Discogs.cuts = 5
        update.main()
        self.assertEqual(self.found(), 100)

    def test_failures_leave_the_catalogue_in_use(self):
        update.main()
        Discogs.exports["20260201"], Discogs.damaged = export(120), True
        self.fails()
        Discogs.damaged = False
        Discogs.exports["20260201"] = export(50)
        self.fails()
        Discogs.exports["20260201"] = gzip.compress(b"<releases><release id='1'>")
        self.fails()
        Discogs.exports["20260201"], Discogs.cuts = export(120), 10**6
        with patch.object(update, "ATTEMPTS", 1):
            self.fails()
        self.assertEqual(self.found(), 100)
        Discogs.cuts = 0
        update.main()
        self.assertEqual(self.found(), 120)


if __name__ == "__main__":
    unittest.main()
