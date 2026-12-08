-- Who leads the live Zikr (owner 2026-12-08: the stage shows the Sheikh's
-- picture also on the days a Khalifa-e-Majaz leads, and nothing said who was
-- leading). The relay reads it from the hosts' typed stage lines and posts a
-- key from src/zikrLeaders.ts ('sheikh', 'ghazi-faiz', 'haleem'); NULL while it
-- is not known. It belongs to the session it was read in: a session's start
-- and its end both clear it.
ALTER TABLE group_live ADD COLUMN leader TEXT;
