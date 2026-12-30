-- Run on catalog.db once build_catalog has filled it.
PRAGMA temp_store = FILE;
PRAGMA cache_size = -16000;
CREATE INDEX bar_code ON bar(code, release);
CREATE INDEX bar_release ON bar(release, code);
-- Number of editions of the album: the best known albums come first in a search.
CREATE TEMP TABLE editions(master INTEGER PRIMARY KEY, n INT);
INSERT INTO editions SELECT master, count(*) AS n FROM release WHERE master IS NOT NULL GROUP BY master HAVING n > 1;
-- In that order in the file too, so that a search only reads its best results. The format is in the
-- last two bits of the rank, to filter without reading the release.
CREATE TABLE ranked(rank INTEGER PRIMARY KEY, id INT, master INT, artist TEXT, title TEXT, year INT, country TEXT, catno TEXT, format INT, discs INT, descr TEXT, color TEXT, pop INT);
INSERT INTO ranked
    SELECT row_number() OVER (ORDER BY ifnull(n, 1) DESC, master, id) * 4 + format, id, master, artist, title, year, country, catno, format, discs, descr, color, ifnull(n, 1)
    FROM release LEFT JOIN editions USING (master);
DROP TABLE release;
ALTER TABLE ranked RENAME TO release;
CREATE UNIQUE INDEX release_id ON release(id);
CREATE VIRTUAL TABLE fts USING fts5(artist, title, catno, content='release', content_rowid='rank', tokenize='unicode61 remove_diacritics 2', detail=column);
INSERT INTO fts(fts) VALUES ('rebuild');
ANALYZE;
