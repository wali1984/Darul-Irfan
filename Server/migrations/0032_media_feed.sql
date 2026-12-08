-- The lectures feed (owner 2026-12-08: "Recent Bayans audio and video lectures
-- are not being updated which needs to be fixed"). The apps' lecture lists came
-- from the seed alone, so a lecture the Silsila's site added reached a reader
-- only inside the next build. The platform now gathers the site's lectures
-- itself and the apps ask it. The contract is pw/MEDIA_FEED_CONTRACT.md.
--
-- One row per lecture. id: the id the seed gives that lecture (the slug of its
-- page's address). site_id: the lecture's number on the site, which is what
-- makes it the same lecture when its page is renamed; null for a row that did
-- not come from the site. item_json: the item exactly as the seed would hold
-- it. shown = 0 keeps a row here and out of the feed. origin: 'site' for a row
-- the platform gathered; the gathering never touches a row of another origin.
--
-- The feed's revision is content_settings['media:revision']; what the last
-- gathering did is content_settings['media:read'].

CREATE TABLE media_feed_items (
  id TEXT PRIMARY KEY,
  site_id TEXT UNIQUE,
  item_json TEXT NOT NULL,
  lecture_date TEXT NOT NULL,
  shown INTEGER NOT NULL DEFAULT 1 CHECK(shown IN (0,1)),
  origin TEXT NOT NULL DEFAULT 'site',
  first_seen_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_media_feed_items_feed ON media_feed_items(shown, lecture_date DESC, id DESC);
