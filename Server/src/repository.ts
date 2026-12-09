import type { AppBootstrap, Env, LiveBroadcast, LiveCue, OfficialFeedItem, RemoteZikrSchedule } from "./contracts";
import { currentCue } from "./liveRelay";
import { paltalkRoomStatus } from "./paltalkRoom";
import { isoSeconds, json, parseJSON, validHTTPURL, wholeSeconds } from "./util";
import { mayUseFullApp } from "./appAccess";
import { schemaVersion } from "./contracts";
import { integrationStatus } from "./community";

type Row = Record<string, string | number | null>;

export async function liveBroadcast(env: Env): Promise<LiveBroadcast> {
  const row = await env.DB.prepare("SELECT * FROM live_broadcasts WHERE id = ?").bind("official-live").first<Row>();
  if (!row) {
    return { id: "official-live", state: "offline", title: "Daily Zikr", sources: [], updatedAt: wholeSeconds(new Date()) };
  }
  const sources: LiveBroadcast["sources"] = [];
  // The official broadcast is the channel's live video (the owner's decision,
  // 2026-10-28). The retired relay's link is never offered, so the app cannot
  // play the room's sound in its place; a stream staff set by hand still is.
  const owned = validHTTPURL(row.owned_stream_url);
  const videoID = typeof row.youtube_video_id === "string" ? row.youtube_video_id : undefined;
  if (owned) sources.push({ kind: "ownedStream", url: owned, supportsBackgroundAudio: true });
  if (videoID) sources.push({ kind: "youtube", url: `https://www.youtube.com/watch?v=${encodeURIComponent(videoID)}`, videoID, supportsBackgroundAudio: false });
  // The Paltalk room (paltalk_url) is never a source of the official
  // broadcast, which is the channel's live video; builds that still know the
  // "paltalk" kind would open it as one. It travels as `room` instead.
  // Every date in whole seconds: see wholeSeconds.
  return {
    id: String(row.id), state: row.state as LiveBroadcast["state"], title: String(row.title),
    details: typeof row.details === "string" ? row.details : undefined,
    scheduledStart: isoSeconds(row.scheduled_start),
    startedAt: isoSeconds(row.started_at),
    endedAt: isoSeconds(row.ended_at),
    sources, updatedAt: isoSeconds(row.updated_at) ?? wholeSeconds(new Date()),
    automaticBroadcast: integrationStatus(env).liveBroadcast,
    cue: await sessionCue(env, row),
    room: await openRoom(env, row),
  };
}

/** The Paltalk room while Paltalk's directory lists it as open, with the
 *  room's link: the Tahajjud zikr is joined there. */
async function openRoom(env: Env, row: Row): Promise<LiveBroadcast["room"]> {
  const status = await paltalkRoomStatus(env);
  if (!status?.online) return undefined;
  return { platform: "paltalk", listeners: status.listeners, since: isoSeconds(status.since), url: validHTTPURL(row.paltalk_url) };
}

/** The host's last cue, while the session it was given in is still live. */
async function sessionCue(env: Env, row: Row): Promise<LiveCue | undefined> {
  if (row.state !== "live") return undefined;
  const cue = await currentCue(env);
  const started = typeof row.started_at === "string" ? Date.parse(row.started_at) : NaN;
  if (!cue) return undefined;
  // A session without a start time still drops a cue older than three hours.
  const since = Number.isFinite(started) ? started : Date.now() - 3 * 3_600_000;
  const at = isoSeconds(cue.at);
  return at && Date.parse(cue.at) >= since ? { ...cue, at } : undefined;
}

export async function schedules(env: Env): Promise<RemoteZikrSchedule[]> {
  const result = await env.DB.prepare("SELECT * FROM zikr_schedules WHERE is_active = 1 ORDER BY start_hour, start_minute").all<Row>();
  return result.results.map(row => ({
    id: String(row.id), title: String(row.title), weekdays: parseJSON<number[]>(String(row.weekdays_json), []),
    startHour: Number(row.start_hour), startMinute: Number(row.start_minute), durationMinutes: Number(row.duration_minutes),
    timeZoneIdentifier: String(row.timezone), joinURL: validHTTPURL(row.join_url),
    instructions: typeof row.instructions === "string" ? row.instructions : undefined,
    availabilityNote: typeof row.availability_note === "string" ? row.availability_note : undefined
  }));
}

export async function bootstrap(env: Env): Promise<AppBootstrap> {
  const config = await env.DB.prepare("SELECT key, value_json FROM app_config").all<Row>();
  const values = Object.fromEntries(config.results.map(row => [String(row.key), parseJSON(String(row.value_json), null)]));
  return {
    schemaVersion, generatedAt: wholeSeconds(new Date()),
    minimumSupportedVersion: typeof values.minimumSupportedVersion === "string" ? values.minimumSupportedVersion : "1.2.1",
    featureFlags: (values.featureFlags ?? {}) as Record<string, boolean>,
    officialLinks: (values.officialLinks ?? {}) as Record<string, string>,
    schedules: await schedules(env), live: await liveBroadcast(env),
    contentVersions: (values.contentVersions ?? { officialFeed: 1 }) as Record<string, number>
  };
}

/** A recording of the daily online Zikr: a video whose title holds "online zikr", the rule the apps use (iOS
 *  `ZikrHomeViewModel.isZikrRecording`, Android `RecordedZikr`). Owner 2026-12-08: "for Zikr recordings this is
 *  only accessible to admins. general public shouldnt have access to recorded zikr Youtube". So the public feed
 *  leaves them out for every app, the ones already in people's hands included, and the people offered the full
 *  app read them from GET /v1/members/recorded-zikr. A Halqah admin's own list of past zikr to play
 *  (recordings.ts) reads feed_items itself and keeps them. */
const RECORDED_ZIKR = "(video_id IS NOT NULL AND lower(title) LIKE '%online zikr%')";

export async function feed(env: Env, limit: number, cursor?: string): Promise<{ items: OfficialFeedItem[]; nextCursor?: string }> {
  const bounded = Math.max(1, Math.min(50, limit));
  const position = cursor ? decodeFeedCursor(cursor) : undefined;
  const sql = position
    ? `SELECT * FROM feed_items WHERE publication_status='published' AND is_hidden=0
       AND (expires_at IS NULL OR expires_at>datetime('now')) AND NOT ${RECORDED_ZIKR}
       AND (is_featured < ? OR (is_featured = ? AND (published_at < ? OR (published_at = ? AND id < ?))))
       ORDER BY is_featured DESC,published_at DESC,id DESC LIMIT ?`
    : `SELECT * FROM feed_items WHERE publication_status='published' AND is_hidden=0
       AND (expires_at IS NULL OR expires_at>datetime('now')) AND NOT ${RECORDED_ZIKR}
       ORDER BY is_featured DESC,published_at DESC,id DESC LIMIT ?`;
  const statement = position
    ? env.DB.prepare(sql).bind(position.featured, position.featured, position.date, position.date, position.id, bounded + 1)
    : env.DB.prepare(sql).bind(bounded + 1);
  const rows = (await statement.all<Row>()).results;
  const visible = rows.slice(0, bounded);
  const items: OfficialFeedItem[] = [];
  for (const row of visible) {
    const item = feedItem(row);
    if (item) items.push(item);
  }
  // The cursor keeps the stored text of the last row: the next page's SQL
  // compares against exactly that.
  const last = rows.length > bounded ? visible.at(-1) : undefined;
  return { items, nextCursor: last ? encodeFeedCursor(Number(last.is_featured) === 1, String(last.published_at), String(last.id)) : undefined };
}

/** A stored row as the apps read it. One unreadable date would fail the app's whole page, so such an item is
 *  left out rather than sent. */
function feedItem(row: Row): OfficialFeedItem | undefined {
  const publishedAt = isoSeconds(row.published_at);
  if (!publishedAt) return undefined;
  return {
    id: String(row.id), source: row.source as OfficialFeedItem["source"], kind: row.kind as OfficialFeedItem["kind"],
    title: String(row.title), body: typeof row.body === "string" ? row.body : undefined, sourceURL: String(row.source_url),
    imageURL: validHTTPURL(row.image_url), videoID: typeof row.video_id === "string" ? row.video_id : undefined,
    ...feedTarget(row.source, String(row.id)),
    publishedAt, isFeatured: Number(row.is_featured) === 1
  };
}

/** GET /v1/members/recorded-zikr: the daily online Zikr's recordings, newest first (30 at most), for the people
 *  offered the full app (the app's admins and the people on the console's list); 403 for everyone else. */
export async function recordedZikr(env: Env, memberID: string): Promise<Response> {
  if (!await mayUseFullApp(env, memberID)) return json({ error: "Recordings are for the app's admins" }, { status: 403 });
  const rows = (await env.DB.prepare(`SELECT * FROM feed_items WHERE publication_status='published' AND is_hidden=0
       AND (expires_at IS NULL OR expires_at>datetime('now')) AND ${RECORDED_ZIKR}
       ORDER BY published_at DESC,id DESC LIMIT 30`).all<Row>()).results;
  const items: OfficialFeedItem[] = [];
  for (const row of rows) {
    const item = feedItem(row);
    if (item) items.push(item);
  }
  return json({ items });
}

/** What a feed item opens inside the app. A website item is stored as
 *  "website:<catalogue id>" and a programme as "event:<catalogue id>", and
 *  the catalogue id is the one the apps' library and events carry; it is
 *  sent by name so the apps need not know how the feed's ids are written. */
export function feedTarget(source: unknown, id: string): Pick<OfficialFeedItem, "libraryID" | "eventID"> {
  if (source === "website" && id.startsWith("website:") && id.length > 8) return { libraryID: id.slice(8) };
  if (source === "event" && id.startsWith("event:") && id.length > 6) return { eventID: id.slice(6) };
  return {};
}

export interface FeedCursor { featured: number; date: string; id: string }

export function encodeFeedCursor(featured: boolean, date: string, id: string): string {
  return `${featured ? 1 : 0}|${date}|${id}`;
}

export function decodeFeedCursor(cursor: string): FeedCursor | undefined {
  const parts = cursor.split("|");
  if (parts.length === 3 && (parts[0] === "0" || parts[0] === "1") && parts[1] && parts[2]) {
    return { featured: Number(parts[0]), date: parts[1], id: parts[2] };
  }
  // Accept the v1 cursor shape during the app/backend rollout. Those pages
  // contained unfeatured rows in normal operation.
  if (parts.length === 2 && parts[0] && parts[1]) return { featured: 0, date: parts[0], id: parts[1] };
  return undefined;
}
