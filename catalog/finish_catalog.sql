-- Run on catalog.db once build_catalog has filled it.
PRAGMA temp_store = FILE;
PRAGMA cache_size = -1000000;
CREATE INDEX IF NOT EXISTS bar_code ON bar(code, release);
CREATE INDEX IF NOT EXISTS bar_release ON bar(release, code);
CREATE INDEX IF NOT EXISTS release_master ON release(master);
-- Number of editions of the album: the best known albums come first in a search.
ALTER TABLE release ADD COLUMN pop INT DEFAULT 1;
CREATE TEMP TABLE editions AS SELECT master, count(*) AS n FROM release WHERE master IS NOT NULL GROUP BY master HAVING n > 1;
CREATE UNIQUE INDEX temp.editions_master ON editions(master);
UPDATE release SET pop = (SELECT n FROM editions e WHERE e.master = release.master) WHERE master IN (SELECT master FROM editions);
CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(artist, title, catno, content='release', content_rowid='id', tokenize='unicode61 remove_diacritics 2', detail=column);
INSERT INTO fts(fts) VALUES ('rebuild');
ANALYZE;
