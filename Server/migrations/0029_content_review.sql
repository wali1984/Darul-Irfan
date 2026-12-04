-- The Markaz console's text review (owner 2026-12-04): the Silsila's texts read
-- on the web by reviewers, corrections approved by the Markaz, and published
-- to the apps without a build. The texts themselves are not kept here: the
-- baseline (what the apps ship) is in storage under content/base/, and these
-- tables hold only who may do what, the corrections, and what is published.

-- Who may review. One role per person, lowest first: reviewer (reads, proposes),
-- approver (also decides), manager (also gives the roles). Super admins need no
-- row. A row with an email and no member waits for that person's first sign-in.
CREATE TABLE content_roles (
  id TEXT PRIMARY KEY,
  member_id TEXT REFERENCES members(id) ON DELETE CASCADE,
  email TEXT,
  name TEXT,
  role TEXT NOT NULL CHECK(role IN ('reviewer','approver','manager')),
  scope_json TEXT NOT NULL DEFAULT '{}',
  granted_by TEXT NOT NULL,
  granted_at TEXT NOT NULL,
  CHECK(member_id IS NOT NULL OR email IS NOT NULL)
);
CREATE UNIQUE INDEX idx_content_roles_member ON content_roles(member_id) WHERE member_id IS NOT NULL;
CREATE UNIQUE INDEX idx_content_roles_email ON content_roles(email) WHERE email IS NOT NULL;

-- One proposed correction to one field of one unit (a book page, an ayah's
-- translation, a narration's Urdu). base_text is what the author saw, kept so
-- the change can always be shown as it was made.
CREATE TABLE content_edits (
  id TEXT PRIMARY KEY,
  work_id TEXT NOT NULL,
  chunk_id TEXT NOT NULL,
  unit_key TEXT NOT NULL,
  field TEXT NOT NULL,
  base_text TEXT NOT NULL,
  base_layout TEXT,
  text TEXT NOT NULL,
  layout TEXT,
  note TEXT,
  status TEXT NOT NULL CHECK(status IN ('submitted','returned','awaiting-admin','approved','published','rejected','withdrawn')),
  arabic_changed INTEGER NOT NULL DEFAULT 0,
  author_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  reviewer_id TEXT,
  reviewed_at TEXT,
  review_note TEXT,
  admin_id TEXT,
  admin_at TEXT,
  published_rev INTEGER
);
CREATE INDEX idx_content_edits_queue ON content_edits(status, updated_at);
CREATE INDEX idx_content_edits_unit ON content_edits(work_id, unit_key, field);
CREATE INDEX idx_content_edits_chunk ON content_edits(work_id, chunk_id, status);
CREATE INDEX idx_content_edits_author ON content_edits(author_id, status);

-- What is published: the newest approved text of each corrected field, and the
-- revision that carried it. The apps ask for everything after the revision they hold.
CREATE TABLE content_published (
  work_id TEXT NOT NULL,
  chunk_id TEXT NOT NULL,
  unit_key TEXT NOT NULL,
  field TEXT NOT NULL,
  text TEXT NOT NULL,
  layout TEXT,
  rev INTEGER NOT NULL,
  edit_id TEXT,
  published_at TEXT NOT NULL,
  PRIMARY KEY(work_id, unit_key, field)
);
CREATE INDEX idx_content_published_rev ON content_published(rev, work_id, unit_key, field);
CREATE INDEX idx_content_published_chunk ON content_published(work_id, chunk_id);

CREATE TABLE content_revisions (
  rev INTEGER PRIMARY KEY,
  published_by TEXT NOT NULL,
  published_at TEXT NOT NULL,
  changes INTEGER NOT NULL,
  note TEXT
);

-- A unit read through with nothing to correct (checked), and signed off by an approver.
CREATE TABLE content_checks (
  work_id TEXT NOT NULL,
  chunk_id TEXT NOT NULL,
  unit_key TEXT NOT NULL,
  checked_by TEXT,
  checked_at TEXT,
  approved_by TEXT,
  approved_at TEXT,
  PRIMARY KEY(work_id, unit_key)
);
CREATE INDEX idx_content_checks_chunk ON content_checks(work_id, chunk_id);

-- The console's own switches (who may publish, who decides a change to Arabic)
-- and the times of its last notices, apart from the apps' app_config.
CREATE TABLE content_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
