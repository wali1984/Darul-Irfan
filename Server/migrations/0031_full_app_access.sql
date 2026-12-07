-- The app's two faces (owner 2026-12-07): the apps open as the Phase 1 app for
-- everyone, and the full app, with its Halqah section, is offered as a switch
-- in Settings only to the people the app's admins choose. This is the list of
-- those people. Super admins need no row. A row with an email and no member
-- waits for that person's first sign-in.
CREATE TABLE full_app_access (
  id TEXT PRIMARY KEY,
  member_id TEXT REFERENCES members(id) ON DELETE CASCADE,
  email TEXT,
  name TEXT,
  granted_by TEXT NOT NULL,
  granted_at TEXT NOT NULL,
  CHECK(member_id IS NOT NULL OR email IS NOT NULL)
);
CREATE UNIQUE INDEX idx_full_app_access_member ON full_app_access(member_id) WHERE member_id IS NOT NULL;
CREATE UNIQUE INDEX idx_full_app_access_email ON full_app_access(email) WHERE email IS NOT NULL;
