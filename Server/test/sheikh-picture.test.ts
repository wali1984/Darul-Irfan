/// <reference types="node" />
// Our Sheikh's stage picture (owner 2026-12-08): the official Online Zikr
// picture with the Silsila's logo and without the line about the description.
// The edit is handed out only while the day's official picture is still the
// file it was made from; any other official picture is handed out as it is.
// YouTube not answering never fails anything and never changes what is shown.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { publicSheikhStage, zikrStage } from "../src/groupZikrStages";
import {
  checkSheikhPicture, EDITED_HD_NAME, EDITED_HQ_NAME, OFFICIAL_HQ_SHA256, OFFICIAL_MAXRES_SHA256, type KnownPicture,
} from "../src/sheikhPicture";
import { OUR_SHEIKH_HD, OUR_SHEIKH_HQ } from "../src/sheikhPictureData";
import { sqliteD1 } from "./sqlite-d1";

const hex = async (data: Uint8Array<ArrayBuffer>): Promise<string> =>
  [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))].map(byte => byte.toString(16).padStart(2, "0")).join("");
const bytes = (text: string) => new TextEncoder().encode(text);

// Small stand-ins for YouTube's files: the official picture in its two sizes, and some other picture.
const MAXRES = bytes("the official picture, full size"), HQ = bytes("the official picture, small"), OTHER = bytes("another picture");
/** What YouTube answers for a picture: its bytes, a status with no picture, no
 *  answer at all, or an answer that breaks off. */
type Answer = Uint8Array<ArrayBuffer> | number | "down" | "cut";

const A = "abcdefghijk", B = "bcdefghijkl", C = "cdefghijklm";
const BASE = "https://api.example.com";
const T0 = new Date("2026-12-08T10:00:00.000Z");
const after = (minutes: number) => new Date(T0.getTime() + minutes * 60_000);
const official = (id: string) => ({ pictureURL: `https://i.ytimg.com/vi/${id}/hqdefault.jpg`,
  pictureHDURL: `https://i.ytimg.com/vi/${id}/maxresdefault.jpg`, latestVideoID: id });
const ours = (id: string) => ({ pictureURL: `${BASE}/v1/pictures/${EDITED_HQ_NAME}`, pictureHDURL: `${BASE}/v1/pictures/${EDITED_HD_NAME}`,
  latestVideoID: id });

async function setup(base: string | null = BASE) {
  const { db, raw } = sqliteD1();
  raw.prepare("INSERT INTO member_groups(id,name,updated_at) VALUES('our-sheikh','Our Sheikh','now')").run();
  raw.prepare("INSERT INTO members(id,apple_subject,email,created_at,last_seen_at) VALUES('member','member',NULL,'now','now')").run();
  raw.prepare("INSERT INTO member_group_members(group_id,member_id,added_at,added_by,role) VALUES('our-sheikh','member','now','test','member')").run();
  const video = (id: string | null, publishedAt: string, title = "Online Zikr with Sheikh-ul-Mukarram", key = id ?? "none") =>
    raw.prepare(`INSERT INTO feed_items(id,source,kind,title,source_url,image_url,video_id,published_at,updated_at)
      VALUES(?,'youtube','video',?,?,?,?,?,'now')`).run(`youtube:${key}`, title, `https://www.youtube.com/watch?v=${key}`,
      `https://i.ytimg.com/vi/${key}/hqdefault.jpg`, id, publishedAt);
  const youtube = { pictures: {} as Record<string, Answer>, asked: [] as string[] };
  vi.stubGlobal("fetch", async (input: RequestInfo | URL) => {
    const url = String(input instanceof Request ? input.url : input);
    const name = url.replace("https://i.ytimg.com/vi/", "");
    youtube.asked.push(name);
    const answer = youtube.pictures[name] ?? 404;
    if (answer === "down") throw new TypeError("fetch failed");
    if (answer === "cut") return new Response(new ReadableStream({ start(controller) { controller.error(new Error("connection lost")); } }));
    if (typeof answer === "number") return new Response([204, 304].includes(answer) ? null : "no picture here", { status: answer });
    return new Response(answer, { headers: { "content-type": "image/jpeg" } });
  });
  const env = { DB: db, ...(base ? { PUBLIC_BASE_URL: base } : {}) } as unknown as Env;
  const known: KnownPicture = { maxres: await hex(MAXRES), hq: await hex(HQ) };
  const look = (now: Date) => checkSheikhPicture(env, now, known);
  const kept = () => {
    const row = raw.prepare("SELECT value_json FROM app_config WHERE key='sheikhPicture'").get() as { value_json: string } | undefined;
    return row ? JSON.parse(row.value_json) : null;
  };
  /** The picture as the websites are given it, with the video it goes with. */
  const shown = async () => {
    const stage = await publicSheikhStage(env);
    return { pictureURL: stage.pictureURL, pictureHDURL: stage.pictureHDURL, latestVideoID: stage.latestVideoID };
  };
  /** The picture as the apps are given it on a Halqah's stage. */
  const inApp = async () => {
    const stage = await (await zikrStage(env, "member", "our-sheikh", new URL("https://x/v1/groups/our-sheikh/stage"))).json() as any;
    return { pictureURL: stage.pictureURL, pictureHDURL: stage.pictureHDURL };
  };
  return { raw, env, video, youtube, known, look, kept, shown, inApp };
}

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); vi.useRealTimers(); });

describe("Our Sheikh's stage picture: which picture is handed out", () => {
  it("the official picture, as before, until the official one has been looked at", async () => {
    const { video, youtube, kept, shown, inApp } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    expect(await shown()).toEqual(official(A));
    expect(await inApp()).toEqual({ pictureURL: official(A).pictureURL, pictureHDURL: official(A).pictureHDURL });
    expect(kept()).toBeNull();
    expect(youtube.asked).toEqual([]);
  });

  it("the edited picture once the official one is found to be the file it was made from", async () => {
    const { video, youtube, look, kept, shown, inApp } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES, [`${A}/hqdefault.jpg`]: HQ };
    await look(T0);
    // The full-size picture answered, so the small one was never asked for.
    expect(youtube.asked).toEqual([`${A}/maxresdefault.jpg`]);
    expect(kept()).toEqual({ videoID: A, edited: true, at: T0.toISOString() });
    // Our own two addresses; the video the websites play is still the official one.
    expect(await shown()).toEqual(ours(A));
    expect((await shown()).pictureURL).toMatch(/^https:\/\/api\.example\.com\/v1\/pictures\/our-sheikh-hq-[0-9a-f]{8}\.jpg$/);
    expect((await shown()).pictureHDURL).toMatch(/^https:\/\/api\.example\.com\/v1\/pictures\/our-sheikh-hd-[0-9a-f]{8}\.jpg$/);
    expect(await inApp()).toEqual({ pictureURL: ours(A).pictureURL, pictureHDURL: ours(A).pictureHDURL });
  });

  it("the small picture decides when YouTube has no full-size one", async () => {
    const same = await setup();
    same.video(A, "2026-12-07T00:30:00Z");
    same.youtube.pictures = { [`${A}/maxresdefault.jpg`]: 404, [`${A}/hqdefault.jpg`]: HQ };
    await same.look(T0);
    expect(same.youtube.asked).toEqual([`${A}/maxresdefault.jpg`, `${A}/hqdefault.jpg`]);
    expect(same.kept()).toEqual({ videoID: A, edited: true, at: T0.toISOString() });
    expect(await same.shown()).toEqual(ours(A));
    const other = await setup();
    other.video(A, "2026-12-07T00:30:00Z");
    other.youtube.pictures = { [`${A}/maxresdefault.jpg`]: 404, [`${A}/hqdefault.jpg`]: OTHER };
    await other.look(T0);
    expect(other.kept()).toEqual({ videoID: A, edited: false, at: T0.toISOString() });
    expect(await other.shown()).toEqual(official(A));
  });

  it("another official picture is handed out as it is, and the full-size picture is the one that decides", async () => {
    const { video, youtube, look, kept, shown, inApp } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    // The small file would pass; the full-size one answered and is another picture.
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: OTHER, [`${A}/hqdefault.jpg`]: HQ };
    await look(T0);
    expect(youtube.asked).toEqual([`${A}/maxresdefault.jpg`]);
    expect(kept()).toEqual({ videoID: A, edited: false, at: T0.toISOString() });
    expect(await shown()).toEqual(official(A));
    expect(await inApp()).toEqual({ pictureURL: official(A).pictureURL, pictureHDURL: official(A).pictureHDURL });
  });

  it("the two sizes are not mixed up: the small file under the full-size name is another picture", async () => {
    const { video, youtube, look, kept } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: HQ };
    await look(T0);
    expect(kept()).toMatchObject({ edited: false });
  });

  it("only the real official file counts when the job runs by itself", async () => {
    const { env, video, youtube, kept, shown } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES, [`${A}/hqdefault.jpg`]: HQ };
    await checkSheikhPicture(env, T0);
    expect(kept()).toEqual({ videoID: A, edited: false, at: T0.toISOString() });
    expect(await shown()).toEqual(official(A));
    for (const value of [OFFICIAL_MAXRES_SHA256, OFFICIAL_HQ_SHA256]) expect(value).toMatch(/^[0-9a-f]{64}$/);
    // Four different files: the official picture in two sizes and the edit in two sizes.
    expect(new Set([OFFICIAL_MAXRES_SHA256, OFFICIAL_HQ_SHA256, OUR_SHEIKH_HD.sha256, OUR_SHEIKH_HQ.sha256]).size).toBe(4);
  });
});

describe("Our Sheikh's stage picture: YouTube not answering", () => {
  it("fails nothing, decides nothing, and is tried again five minutes later", async () => {
    const failures: Array<[Answer, Answer]> = [["down", "down"], [500, 503], [404, 404], ["cut", "cut"], [403, "down"], [301, 204]];
    for (const [maxres, hq] of failures) {
      const { video, youtube, look, kept, shown } = await setup();
      video(A, "2026-12-07T00:30:00Z");
      youtube.pictures = { [`${A}/maxresdefault.jpg`]: maxres, [`${A}/hqdefault.jpg`]: hq };
      await expect(look(T0)).resolves.toBeUndefined();
      expect(youtube.asked).toEqual([`${A}/maxresdefault.jpg`, `${A}/hqdefault.jpg`]);
      // Only that it was tried: there is no verdict, so the official picture stays.
      expect(kept()).toEqual({ tried: { videoID: A, at: T0.toISOString() } });
      expect(await shown()).toEqual(official(A));
      // Not every minute: nothing is asked again until five minutes have passed.
      await look(after(1));
      await look(after(4.9));
      expect(youtube.asked).toHaveLength(2);
      await look(after(5));
      expect(youtube.asked).toHaveLength(4);
      expect(kept()).toEqual({ tried: { videoID: A, at: after(5).toISOString() } });
      // YouTube answers again: the verdict is taken, and nothing of the tries is kept.
      youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
      await look(after(10));
      expect(kept()).toEqual({ videoID: A, edited: true, at: after(10).toISOString() });
      expect(await shown()).toEqual(ours(A));
    }
  });

  it("leaves the last verdict standing, whichever it was", async () => {
    for (const [picture, edited, expected] of [[MAXRES, true, ours(A)], [OTHER, false, official(A)]] as const) {
      const { video, youtube, look, kept, shown } = await setup();
      video(A, "2026-12-07T00:30:00Z");
      youtube.pictures = { [`${A}/maxresdefault.jpg`]: picture };
      await look(T0);
      expect(kept()).toEqual({ videoID: A, edited, at: T0.toISOString() });
      // Six hours on the picture is looked at again, and YouTube cannot be reached.
      youtube.pictures = { [`${A}/maxresdefault.jpg`]: "down", [`${A}/hqdefault.jpg`]: "down" };
      await expect(look(after(360))).resolves.toBeUndefined();
      expect(kept()).toEqual({ videoID: A, edited, at: T0.toISOString(), tried: { videoID: A, at: after(360).toISOString() } });
      expect(await shown()).toEqual(expected);
      // Tried again five minutes later, not sooner; still no answer, still the same verdict.
      await look(after(364));
      expect(youtube.asked).toHaveLength(3);
      await look(after(365));
      expect(youtube.asked).toHaveLength(5);
      expect(kept()).toEqual({ videoID: A, edited, at: T0.toISOString(), tried: { videoID: A, at: after(365).toISOString() } });
      expect(await shown()).toEqual(expected);
    }
  });
});

describe("Our Sheikh's stage picture: when it is looked at", () => {
  it("a verdict stands for six hours, then the picture is looked at again", async () => {
    const { video, youtube, look, kept, shown } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
    await look(T0);
    for (const minutes of [1, 2, 60, 359]) await look(after(minutes));
    expect(youtube.asked).toHaveLength(1);
    await look(after(360));
    expect(youtube.asked).toHaveLength(2);
    expect(kept()).toEqual({ videoID: A, edited: true, at: after(360).toISOString() });
    // The channel gives the same video another picture: at the next look the official one is back.
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: OTHER };
    await look(after(719));
    expect(await shown()).toEqual(ours(A));
    await look(after(720));
    expect(kept()).toEqual({ videoID: A, edited: false, at: after(720).toISOString() });
    expect(await shown()).toEqual(official(A));
  });

  it("a verdict of another picture stands ten minutes only: a new video's first picture may not be its last", async () => {
    const { video, youtube, look, kept, shown } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    // In its first minutes the video answers with a picture of YouTube's own making.
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: 404, [`${A}/hqdefault.jpg`]: OTHER };
    await look(T0);
    expect(kept()).toEqual({ videoID: A, edited: false, at: T0.toISOString() });
    expect(await shown()).toEqual(official(A));
    for (const minutes of [1, 5, 9.9]) await look(after(minutes));
    expect(youtube.asked).toHaveLength(2);
    // Still another picture ten minutes on: looked at, and the verdict's time moves on.
    await look(after(10));
    expect(youtube.asked).toHaveLength(4);
    expect(kept()).toEqual({ videoID: A, edited: false, at: after(10).toISOString() });
    await look(after(19.9));
    expect(youtube.asked).toHaveLength(4);
    // The channel's own picture is there now: the edit is back ten minutes later, not six hours.
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES, [`${A}/hqdefault.jpg`]: HQ };
    await look(after(20));
    expect(kept()).toEqual({ videoID: A, edited: true, at: after(20).toISOString() });
    expect(await shown()).toEqual(ours(A));
    // And that verdict stands six hours.
    await look(after(379.9));
    expect(youtube.asked).toHaveLength(5);
  });

  it("a new day's video keeps the edited picture until its own picture has been looked at", async () => {
    const { video, youtube, look, kept, shown } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
    await look(T0);
    // The next day's video arrives: the edited picture stays, and the websites play the new video.
    video(B, "2026-12-08T00:30:00Z");
    expect(await shown()).toEqual(ours(B));
    // It is looked at straight away, not six hours later; YouTube has no picture for it yet.
    await look(after(1));
    expect(youtube.asked.slice(1)).toEqual([`${B}/maxresdefault.jpg`, `${B}/hqdefault.jpg`]);
    expect(kept()).toEqual({ videoID: A, edited: true, at: T0.toISOString(), tried: { videoID: B, at: after(1).toISOString() } });
    expect(await shown()).toEqual(ours(B));
    // Its picture is there and is the same file: the verdict is now the new video's own.
    youtube.pictures[`${B}/maxresdefault.jpg`] = MAXRES;
    await look(after(6));
    expect(kept()).toEqual({ videoID: B, edited: true, at: after(6).toISOString() });
    expect(await shown()).toEqual(ours(B));
  });

  it("a new day's video with another picture is shown as it is, and the edit comes back with the old picture", async () => {
    const { video, youtube, look, kept, shown } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES, [`${B}/maxresdefault.jpg`]: OTHER, [`${C}/maxresdefault.jpg`]: MAXRES };
    await look(T0);
    video(B, "2026-12-08T00:30:00Z");
    await look(after(1));
    expect(kept()).toEqual({ videoID: B, edited: false, at: after(1).toISOString() });
    expect(await shown()).toEqual(official(B));
    // The day after, the old picture is back: official until looked at, then the edit again.
    video(C, "2026-12-09T00:30:00Z");
    expect(await shown()).toEqual(official(C));
    await look(after(2));
    expect(kept()).toEqual({ videoID: C, edited: true, at: after(2).toISOString() });
    expect(await shown()).toEqual(ours(C));
  });

  it("there is nothing to look at without an official Zikr video that has a YouTube id", async () => {
    const { raw, video, youtube, look, kept, shown } = await setup();
    await expect(look(T0)).resolves.toBeUndefined();
    expect(await shown()).toEqual({ pictureURL: undefined, pictureHDURL: undefined, latestVideoID: undefined });
    // Another video of the channel is not the stage picture, however new.
    video(B, "2026-12-08T09:00:00Z", "Friday Bayan");
    await look(T0);
    expect(await shown()).toEqual({ pictureURL: undefined, pictureHDURL: undefined, latestVideoID: undefined });
    // An item with a picture and no video id: its picture as before, and nothing to compare.
    video(null, "2026-12-07T00:30:00Z");
    await look(T0);
    expect(await shown()).toEqual({ pictureURL: "https://i.ytimg.com/vi/none/hqdefault.jpg", pictureHDURL: undefined, latestVideoID: undefined });
    raw.prepare("UPDATE feed_items SET video_id='not a video id' WHERE id='youtube:none'").run();
    await look(T0);
    expect(youtube.asked).toEqual([]);
    expect(kept()).toBeNull();
  });

  it("a kept state that cannot be read is as if the picture had never been looked at", async () => {
    for (const unreadable of ["not json", "null", "[]", '"edited"', "7", '{"edited":"yes"}', `{"videoID":"${A}","edited":1,"at":"${T0.toISOString()}"}`]) {
      const { raw, video, youtube, look, kept, shown } = await setup();
      video(A, "2026-12-07T00:30:00Z");
      raw.prepare("INSERT INTO app_config(key,value_json,updated_at) VALUES('sheikhPicture',?,'now')").run(unreadable);
      expect(await shown()).toEqual(official(A));
      youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
      await look(after(1));
      expect(kept()).toEqual({ videoID: A, edited: true, at: after(1).toISOString() });
      expect(await shown()).toEqual(ours(A));
    }
  });
});

describe("Our Sheikh's stage picture: the minute job", () => {
  it("looks at the picture as one of the minute's jobs, and is well even when YouTube cannot be reached", async () => {
    const { raw, env, video, youtube, kept } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: "down", [`${A}/hqdefault.jpg`]: "down" };
    const health = () => raw.prepare("SELECT status,consecutive_failures,last_error FROM source_health WHERE source='sheikh-picture'").get();
    const pictures = () => youtube.asked.filter(name => name.startsWith(`${A}/`));
    // The other jobs of the minute find nothing to reach here and say so; that is theirs.
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    const minute = async (clock: string) => {
      vi.useFakeTimers({ now: new Date(clock), toFake: ["Date"] });
      await worker.scheduled({} as ScheduledController, env);
    };
    await minute("2026-12-08T10:01:00.000Z");
    expect(health()).toEqual({ status: "healthy", consecutive_failures: 0, last_error: null });
    expect(pictures()).toEqual([`${A}/maxresdefault.jpg`, `${A}/hqdefault.jpg`]);
    expect(kept()).toEqual({ tried: { videoID: A, at: "2026-12-08T10:01:00.000Z" } });
    // The following minutes do not ask YouTube again; the fifth does.
    for (const clock of ["2026-12-08T10:02:00.000Z", "2026-12-08T10:05:00.000Z"]) await minute(clock);
    expect(pictures()).toHaveLength(2);
    await minute("2026-12-08T10:06:00.000Z");
    expect(pictures()).toHaveLength(4);
    expect(kept()).toEqual({ tried: { videoID: A, at: "2026-12-08T10:06:00.000Z" } });
    // YouTube answers with a picture that is not the official file: a verdict, and the official picture stays.
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: OTHER };
    await minute("2026-12-08T10:11:00.000Z");
    expect(kept()).toEqual({ videoID: A, edited: false, at: "2026-12-08T10:11:00.000Z" });
    expect(health()).toEqual({ status: "healthy", consecutive_failures: 0, last_error: null });
  });
});

describe("Our Sheikh's stage picture: where its address is given", () => {
  it("only with the server's own address; without it the official picture is handed out", async () => {
    const { video, youtube, look, kept, shown, inApp } = await setup(null);
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
    await look(T0);
    expect(kept()).toMatchObject({ edited: true });
    expect(await shown()).toEqual(official(A));
    expect(await inApp()).toEqual({ pictureURL: official(A).pictureURL, pictureHDURL: official(A).pictureHDURL });
    // An address written with a closing slash gives the same two addresses.
    const slashed = await setup(`${BASE}/`);
    slashed.video(A, "2026-12-07T00:30:00Z");
    slashed.youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
    await slashed.look(T0);
    expect(await slashed.shown()).toEqual(ours(A));
  });

  it("the stage alone: the feed's thumbnails and what the apps are sent at start are as they were", async () => {
    const { env, video, youtube, look, kept } = await setup();
    video(A, "2026-12-07T00:30:00Z");
    youtube.pictures = { [`${A}/maxresdefault.jpg`]: MAXRES };
    await look(T0);
    expect(kept()).toMatchObject({ edited: true });
    const get = async (path: string) => (await worker.fetch(new Request(`${BASE}${path}`), env)).json() as Promise<any>;
    const feed = await get("/v1/feed");
    expect(feed.items.map((item: any) => item.imageURL)).toEqual([`https://i.ytimg.com/vi/${A}/hqdefault.jpg`]);
    // What is kept about the picture is the server's own: the apps' start answer does not carry it.
    const start = JSON.stringify(await get("/v1/bootstrap"));
    expect(start).not.toContain("sheikhPicture");
    expect(start).not.toContain("/v1/pictures/");
    // The websites' stage answer over the wire is the same as the one read above.
    expect(await get("/v1/public/sheikh-stage")).toMatchObject(ours(A));
  });
});

describe("Our Sheikh's stage picture: the two files", () => {
  const FILES = [[EDITED_HD_NAME, OUR_SHEIKH_HD, "hd"], [EDITED_HQ_NAME, OUR_SHEIKH_HQ, "hq"]] as const;
  let env: Env | undefined;
  const call = (path: string, method = "GET", headers: Record<string, string> = {}) =>
    worker.fetch(new Request(`${BASE}${path}`, { method, headers }), env ??= { DB: sqliteD1().db } as unknown as Env);

  it("are served whole under names that carry the start of their own SHA-256", async () => {
    for (const [name, picture, size] of FILES) {
      expect(name).toBe(`our-sheikh-${size}-${picture.sha256.slice(0, 8)}.jpg`);
      const response = await call(`/v1/pictures/${name}`, "GET", { origin: "https://oursheikh.wajidali.us" });
      expect(response.status).toBe(200);
      expect(Object.fromEntries(response.headers)).toEqual({
        "content-type": "image/jpeg", "content-length": String(picture.bytes), "cache-control": "public,max-age=31536000,immutable",
        etag: `"${picture.sha256}"`, "x-content-type-options": "nosniff", "access-control-allow-origin": "*" });
      const body = new Uint8Array(await response.arrayBuffer());
      expect(body.byteLength).toBe(picture.bytes);
      expect(await hex(body)).toBe(picture.sha256);
      // A JPEG from its first bytes to its last.
      expect([...body.slice(0, 3)]).toEqual([0xff, 0xd8, 0xff]);
      expect([...body.slice(-2)]).toEqual([0xff, 0xd9]);
      // Asked for again, the same bytes.
      expect(await hex(new Uint8Array(await (await call(`/v1/pictures/${name}`)).arrayBuffer()))).toBe(picture.sha256);
    }
    expect([OUR_SHEIKH_HD.width, OUR_SHEIKH_HD.height, OUR_SHEIKH_HQ.width, OUR_SHEIKH_HQ.height]).toEqual([1280, 720, 480, 360]);
  });

  it("answer HEAD with the same headers and no body", async () => {
    for (const [name, picture] of FILES) {
      const response = await call(`/v1/pictures/${name}`, "HEAD");
      expect(response.status).toBe(200);
      expect(response.headers.get("content-type")).toBe("image/jpeg");
      expect(response.headers.get("content-length")).toBe(String(picture.bytes));
      expect(response.headers.get("cache-control")).toBe("public,max-age=31536000,immutable");
      expect(response.headers.get("access-control-allow-origin")).toBe("*");
      expect((await response.arrayBuffer()).byteLength).toBe(0);
    }
  });

  it("are the only two: any other name is not found, and nothing is served to a write", async () => {
    const hd = OUR_SHEIKH_HD.sha256.slice(0, 8), hq = OUR_SHEIKH_HQ.sha256.slice(0, 8);
    for (const name of ["our-sheikh-hd.jpg", "our-sheikh-hq.jpg", "our-sheikh-hd-00000000.jpg", `our-sheikh-hd-${hq}.jpg`, `our-sheikh-hq-${hd}.jpg`,
      `our-sheikh-hd-${hd}.png`, `our-sheikh-hd-${hd}.jpg.png`, `OUR-SHEIKH-HD-${hd.toUpperCase()}.JPG`, `our-sheikh-hd-${OUR_SHEIKH_HD.sha256}.jpg`,
      `x/our-sheikh-hd-${hd}.jpg`, `our-sheikh-hd-${hd}.jpg/x`, `our-sheikh-hd-${hd}.jpg%00`, "logo.webp", "official.jpg"]) {
      for (const method of ["GET", "HEAD"]) {
        const response = await call(`/v1/pictures/${name}`, method);
        expect(response.status, `${method} ${name}`).toBe(404);
        expect(response.headers.get("cache-control")).toBe("no-store");
      }
    }
    expect(await (await call("/v1/pictures/our-sheikh-hd.jpg")).json()).toEqual({ error: "Not found" });
    for (const method of ["POST", "PUT", "DELETE"]) {
      const response = await call(`/v1/pictures/${EDITED_HD_NAME}`, method);
      expect(response.status, method).toBeGreaterThanOrEqual(400);
      expect(response.headers.get("content-type")).not.toBe("image/jpeg");
    }
  });

  it("are the pictures in assets/, as scripts/embed-sheikh-picture.mjs wrote them", async () => {
    for (const [, picture, size] of FILES) {
      const file = new Uint8Array(readFileSync(join(__dirname, "..", "assets", `our-sheikh-${size}.jpg`)));
      expect(file.byteLength).toBe(picture.bytes);
      expect(await hex(file)).toBe(picture.sha256);
    }
  });
});
