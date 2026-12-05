-- Pools (owner 2026-12-05): lists the Markaz keeps on the platform, of ayat,
-- narrations and sayings of the Sheikh, shown by the apps (the first, `zikr`,
-- at the head of the Zikr page) and changed from the Markaz console with no
-- build. The contract is pw/CONTENT_POOLS_CONTRACT.md.
--
-- An ayah and a narration are references only: every app shows them from its
-- own bundled text, so no second copy of the Qur'an's Arabic or of a narration
-- is ever kept here. Only a saying's words are.

CREATE TABLE content_pools (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  title_urdu TEXT,
  note TEXT,
  position INTEGER NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

-- ref: 'S:A' or 'S:A-B' for an ayah, the canonicalID for a narration, null for
-- a saying. chunk: the narration's chunk in the console's baseline, so the
-- console can show its text. shown = 0 keeps an item here and out of the feed.
CREATE TABLE content_pool_items (
  id TEXT PRIMARY KEY,
  pool_id TEXT NOT NULL REFERENCES content_pools(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('ayah','hadith','saying')),
  ref TEXT,
  chunk TEXT,
  text_urdu TEXT,
  text_english TEXT,
  attribution_urdu TEXT,
  attribution_english TEXT,
  link TEXT,
  note TEXT,
  shown INTEGER NOT NULL DEFAULT 1,
  position INTEGER NOT NULL,
  added_by TEXT NOT NULL,
  added_at TEXT NOT NULL,
  updated_by TEXT,
  updated_at TEXT NOT NULL,
  CHECK((kind = 'saying' AND ref IS NULL) OR (kind <> 'saying' AND ref IS NOT NULL))
);
CREATE INDEX idx_content_pool_items_pool ON content_pool_items(pool_id, position);
CREATE UNIQUE INDEX idx_content_pool_items_ref ON content_pool_items(pool_id, kind, ref) WHERE ref IS NOT NULL;

-- Every change to a pool, for the console's history and for bringing back an
-- item that was removed.
CREATE TABLE content_pool_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  pool_id TEXT NOT NULL,
  item_id TEXT,
  action TEXT NOT NULL,
  before_json TEXT,
  after_json TEXT,
  by TEXT NOT NULL,
  at TEXT NOT NULL
);
CREATE INDEX idx_content_pool_log_pool ON content_pool_log(pool_id, id);

INSERT INTO content_pools(id, title, title_urdu, note, position, created_by, created_at, updated_at)
VALUES('zikr', 'Zikr', 'ذکر', 'The ayat, narrations and sayings on the remembrance of Allah. Shown at the head of the Zikr page.', 1, 'system', '2026-12-05T00:00:00Z', '2026-12-05T00:00:00Z');
