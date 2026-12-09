// Shared by the admin console tests: a fake platform for north-america.wajidali.us/admin. It
// answers the platform routes the console uses (computer-link sign-in, Google sessions, the
// Halqah's detail, live, zikr times, recordings, people, invitations and reports) from state the
// test can read and change, and records every call. Never contacts the platform.
export const HALQAH = "north-america-evening-zikr";
export const ADMIN_TOKEN = "a".repeat(64);
export const MEMBER_TOKEN = "b".repeat(64);
export const GOOGLE_TOKEN = "c".repeat(64);
export const VIDEO = "AbCdEfGhIjK";
export const PAST = "ZyXwVuTsRqP";

const hex = n => [...crypto.getRandomValues(new Uint8Array(n))].map(b => b.toString(16).padStart(2, "0")).join("");
const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

export function adminPlatform() {
  const now = Date.now();
  const iso = offset => new Date(now + offset).toISOString();
  const state = {
    calls: [],
    sessions: new Map([[ADMIN_TOKEN, "admin"], [MEMBER_TOKEN, "member"]]),
    links: new Map(),
    live: null,
    zikr: [
      { id: "zikr-evening", title: "Daily North America Nightly Zikr", weekdays: [1, 2, 3, 4, 5, 6, 7], startHour: 21, startMinute: 0,
        timeZoneIdentifier: "America/New_York", durationMinutes: 45, autoplayTitle: "Daily Zikr · 18 November 2026",
        autoplay: [{ kind: "video", id: VIDEO, title: "Daily Zikr · 18 November 2026", startSeconds: 221, endSeconds: 2642 }] },
      { id: "zikr-weekend", title: "Weekend Zikr", weekdays: [1, 7], startHour: 10, startMinute: 30,
        timeZoneIdentifier: "America/Los_Angeles", durationMinutes: 30 },
    ],
    people: {
      canAppointAdministrators: true,
      members: [
        { id: "m-admin", name: "Bilal Hussain", email: "bilal@example.com", role: "administrator", isYou: true },
        { id: "m-2", name: "Ayesha Khan", email: "ayesha@example.com", role: "admin", isYou: false },
        { id: "m-3", name: "Omar Farooq", email: "omar@example.com", role: "member", isYou: false },
        { id: "m-4", name: "Maryam Siddiqui", role: "member", isYou: false },
      ],
      invitations: [
        { id: "email-1b9f0c2e-0000-4000-8000-000000000001", kind: "email", label: "yusuf@example.com", role: "member", createdAt: iso(-86400000) },
        { id: "code-12", kind: "code", label: "+14165550199", role: "admin", createdAt: iso(-3600000), expiresAt: iso(13 * 86400000) },
      ],
    },
  };
  const names = { admin: "Bilal Hussain", member: "Hamza Qureshi", google: "Bilal Hussain" };

  function detail(role) {
    return {
      group: { id: HALQAH, name: "North America - Evening Zikr", videoClips: true, simplePage: true, startTitle: "Start Daily North America Nightly Zikr" },
      canManage: role !== "member", memberCount: 12,
      live: state.live ?? undefined,
      zikrSessions: state.zikr.map(z => role === "member" ? { ...z, autoplay: undefined } : z),
      meetings: [],
    };
  }

  const daily = date => ({
    date, tz: "America/New_York", halqah: { id: HALQAH, name: "North America - Evening Zikr" },
    summary: { sessions: 2, zikrSessions: 2, attendance: 9, uniqueAttendees: 7, appAttendance: 6, webAttendance: 3, averageAttendance: 4.5, totalMinutes: 88, averageMinutes: 44 },
    sessions: [
      { id: "s-2", title: "Daily North America Nightly Zikr", kind: "zikr", startedAt: `${date}T01:00:00.000Z`, endedAt: `${date}T01:45:00.000Z`, minutes: 45,
        attendance: 6, app: 4, web: 2, startedBy: "Bilal Hussain", automated: false,
        attendees: [
          { name: "Ayesha Khan", city: "Toronto", country: "CA", via: "app", minutes: 44 },
          { name: "Omar Farooq", city: "Houston", country: "US", via: "app", minutes: 41 },
          { name: "Guest from Chicago", city: "Chicago", country: "US", via: "web", minutes: 38 },
          { name: "Maryam Siddiqui", via: "app", minutes: 45 },
          { name: "Yusuf Ali", city: "Boston", country: "US", via: "web", minutes: 20 },
          { name: "Bilal Hussain", city: "Edison", country: "US", via: "app", minutes: 45 },
        ] },
      { id: "s-1", title: "Weekend Zikr", kind: "zikr", startedAt: `${date}T14:30:00.000Z`, endedAt: `${date}T15:13:00.000Z`, minutes: 43,
        attendance: 3, app: 2, web: 1, startedBy: null, automated: true,
        attendees: [{ name: "Ayesha Khan", city: "Toronto", country: "CA", via: "app", minutes: 43 }, { name: "Hamza Qureshi", via: "app", minutes: 30 },
          { name: "Visitor", city: "Calgary", country: "CA", via: "web", minutes: 12 }] },
    ],
  });
  const monthly = month => {
    const days = new Date(Date.UTC(+month.slice(0, 4), +month.slice(5, 7), 0)).getUTCDate();
    const list = Array.from({ length: days }, (_, i) => {
      const date = `${month}-${String(i + 1).padStart(2, "0")}`;
      const held = i % 3 !== 2 && i < 19;
      return { date, sessions: held ? 1 : 0, attendance: held ? 3 + ((i * 7) % 6) : 0, unique: held ? 3 + ((i * 5) % 4) : 0 };
    });
    return {
      month, tz: "America/New_York", halqah: { id: HALQAH, name: "North America - Evening Zikr" },
      summary: { sessions: 13, attendance: 71, uniqueAttendees: 15, appAttendance: 52, webAttendance: 19, averageAttendance: 5.5, totalMinutes: 572, averageMinutes: 44 },
      previous: { sessions: 10, attendance: 49, uniqueAttendees: 11 },
      daily: list,
      sessions: list.filter(d => d.sessions).map((d, i) => ({ id: `s-${i}`, title: "Daily North America Nightly Zikr", startedAt: `${d.date}T01:00:00.000Z`,
        endedAt: `${d.date}T01:44:00.000Z`, minutes: 44, attendance: d.attendance, app: d.attendance - 1, web: 1 })),
      attendanceByPerson: [
        { memberID: "m-2", name: "Ayesha Khan", via: "app", sessions: 12, days: 12, lastSeenAt: `${month}-19T01:44:00.000Z` },
        { memberID: "m-3", name: "Omar Farooq", via: "app", sessions: 9, days: 9, lastSeenAt: `${month}-18T01:44:00.000Z` },
        { memberID: "w-1", name: "Guest from Chicago", via: "web", sessions: 4, days: 4, lastSeenAt: `${month}-16T01:30:00.000Z` },
      ],
    };
  };

  const env = {
    CLOSED_DOMAINS: "naqshbandiaowaisiah.us",
    LIVE_FEED_BASE: "https://feed.invalid", LIVE_FEED_KEY: "fixture-only",
    API: { fetch: async request => {
      const url = new URL(request.url), path = url.pathname, method = request.method;
      const text = method === "GET" || method === "HEAD" ? "" : await request.text();
      let body = null; try { body = text ? JSON.parse(text) : null; } catch { body = text; }
      const auth = (request.headers.get("authorization") ?? "").replace(/^Bearer /, "");
      state.calls.push({ method, path, search: url.search, body, auth, ip: request.headers.get("cf-connecting-ip") });

      // The public page (north-america.): the Halqah, live or not, and the video it plays.
      if (method === "GET" && path === "/v1/public/live") {
        const ids = (url.searchParams.get("ids") ?? "").split(",");
        return json({ halqahs: ids.map(id => ({ id, name: id === HALQAH ? "North America - Evening Zikr" : id,
          live: state.publicPlaying ? { kind: "zikr", title: "Daily North America Nightly Zikr", startedAt: iso(-60000), sessionID: "session-public" } : null,
          stage: null, times: [], playing: state.publicPlaying ?? null })) });
      }
      if (method === "GET" && (path === "/v1/public/sheikh-stage" || path === "/v1/live")) return json({});
      if (method === "POST" && /^\/v1\/public\/halqahs\/[a-z0-9-]+\/(join|presence)$/.test(path)) {
        return json({ participants: { people: [{ name: body?.name ?? "Visitor", you: true }], total: 1, inApp: 3 } });
      }
      if (method === "POST" && path === "/v1/members/computer-link") {
        if (state.limitStart) return json({ error: "Too many requests" }, 429);
        const pollToken = hex(32);
        state.links.set(pollToken, { approvedAs: null, used: false });
        state.lastPollToken = pollToken;
        return json({ code: "KQ7M-3XPA", pollToken, expiresAt: iso(5 * 60000), pollInterval: 3, qr: "darulirfan://approve-computer?code=KQ7M-3XPA" }, 201);
      }
      if (method === "POST" && path === "/v1/members/computer-link/poll") {
        const link = state.links.get(body?.pollToken);
        if (!link || link.used) return json({ status: "expired" });
        if (!link.approvedAs) return json({ status: "pending" });
        link.used = true;
        const token = link.approvedAs === "member" ? MEMBER_TOKEN : ADMIN_TOKEN;
        state.sessions.set(token, link.approvedAs);
        return json({ status: "approved", token, expiresAt: iso(30 * 86400000), memberID: "m-x" });
      }
      if (method === "POST" && path === "/v1/members/session") {
        if (body?.provider === "google" && body?.idToken === "google-id-token") {
          state.sessions.set(GOOGLE_TOKEN, "admin");
          return json({ token: GOOGLE_TOKEN, expiresAt: iso(90 * 86400000), memberID: "m-admin" }, 201);
        }
        if (body?.provider === "apple" && body?.identityToken === "apple-id-token") {
          state.sessions.set("d".repeat(64), "admin");
          return json({ token: "d".repeat(64), expiresAt: iso(90 * 86400000), memberID: "m-admin" }, 201);
        }
        return json({ error: `${body?.provider === "apple" ? "Apple" : "Google"} identity could not be verified` }, 401);
      }
      const role = state.sessions.get(auth);
      if (!role) return json({ error: "Member sign-in required" }, 401);
      if (method === "POST" && path === "/v1/members/signout") { state.sessions.delete(auth); return new Response(null, { status: 204 }); }
      if (method === "GET" && path === "/v1/members/me") return json({ memberID: "m-x", role: "member", displayName: names[role] });

      const base = `/v1/groups/${HALQAH}`;
      if (!path.startsWith(base)) return json({ error: "Not found" }, 404);
      const rest = path.slice(base.length);
      if (method === "GET" && rest === "") return json(detail(role));
      if (role === "member") return json({ error: "Group admin role required" }, 403);
      if (method === "POST" && rest === "/live") {
        if (body.state === "offline") {
          if (body.sessionID && state.live?.sessionID !== body.sessionID) return json({ error: "The live session changed. Refresh and try again.", code: "session_changed" }, 409);
          state.live = null; return json({ ok: true, state: "offline" });
        }
        const start = body.videoStartSeconds ?? 0, end = body.videoEndSeconds ?? 2642;
        state.live = { kind: "zikr", title: body.title, isTest: body.test ? true : undefined, hasRoom: false, startedAt: new Date().toISOString(), sessionID: "session-new",
          recorded: true, queue: [{ kind: "video", id: body.videoID, videoID: body.videoID, title: "Daily Zikr · 18 November 2026", durationSeconds: end - start, startSeconds: start, endSeconds: end }],
          playback: { index: 0, positionSeconds: 0, paused: false, finished: false, at: new Date().toISOString() }, listeners: 0, attendance: [] };
        return json({ ok: true, state: "live", sessionID: "session-new" });
      }
      const zikr = /^\/zikr\/([A-Za-z0-9:_-]+)$/.exec(rest);
      if (zikr && method === "PUT") {
        const item = body.autoplay?.[0];
        const autoplay = item?.videoID ? [{ kind: "video", id: item.videoID, title: item.videoID === PAST ? "Daily Zikr · 12 November 2026" : "Daily Zikr · 18 November 2026", startSeconds: item.startSeconds, endSeconds: item.endSeconds }]
          : item?.recordingID ? [{ kind: "recording", id: item.recordingID, title: "Zikr recorded in Toronto" }] : undefined;
        const saved = { id: zikr[1], title: body.title, weekdays: body.weekdays, startHour: body.startHour, startMinute: body.startMinute,
          timeZoneIdentifier: body.timeZoneIdentifier, durationMinutes: body.durationMinutes, anchor: body.anchor, autoplay, autoplayTitle: autoplay?.[0]?.title };
        const at = state.zikr.findIndex(z => z.id === zikr[1]);
        if (at >= 0) state.zikr[at] = saved; else state.zikr.push(saved);
        return json({ ok: true, id: zikr[1] });
      }
      if (zikr && method === "DELETE") { state.zikr = state.zikr.filter(z => z.id !== zikr[1]); return new Response(null, { status: 204 }); }
      if (method === "GET" && rest === "/recordings") {
        return json({ recordings: [{ id: "rec-1", title: "Zikr recorded in Toronto", durationSeconds: 2400 }],
          pastVideos: [
            { videoID: VIDEO, title: "Daily Zikr · 18 November 2026", publishedAt: iso(-86400000), durationSeconds: 2700 },
            { videoID: PAST, title: "Daily Zikr · 12 November 2026", publishedAt: iso(-7 * 86400000), durationSeconds: 2810 },
          ] });
      }
      if (method === "GET" && rest === "/people") return json(state.people);
      if (method === "POST" && rest === "/people") {
        if (body.email) return json({ result: body.email === "omar@example.com" ? "added" : "pending", name: body.email === "omar@example.com" ? "Omar Farooq" : undefined, role: body.role }, 201);
        return json({ result: "code", code: "HALQA-7KD2", expiresAt: iso((body.expiresInDays ?? 14) * 86400000), phone: body.phone ? body.phone.replace(/\D/g, "") : undefined, role: body.role }, 201);
      }
      const person = /^\/people\/([A-Za-z0-9:_-]+)$/.exec(rest);
      if (person && method === "PUT") { const p = state.people.members.find(m => m.id === person[1]); if (p) p.role = body.role; return json({ ok: true, role: body.role }); }
      if (person && method === "DELETE") { state.people.members = state.people.members.filter(m => m.id !== person[1]); return new Response(null, { status: 204 }); }
      const invitation = /^\/invitations\/([A-Za-z0-9:_-]+)$/.exec(rest);
      if (invitation && method === "DELETE") { state.people.invitations = state.people.invitations.filter(i => i.id !== invitation[1]); return new Response(null, { status: 204 }); }
      if (method === "GET" && rest === "/activity/daily") {
        const date = url.searchParams.get("date") ?? "2026-11-19";
        return json(state.emptyReports ? { date, summary: { sessions: 0 }, sessions: [] } : daily(date));
      }
      if (method === "GET" && rest === "/activity/monthly") {
        const month = url.searchParams.get("month") ?? "2026-11";
        return json(state.emptyReports ? { month, summary: { sessions: 0 }, previous: {}, daily: [], sessions: [], attendanceByPerson: [] } : monthly(month));
      }
      return json({ error: "Not found" }, 404);
    } },
  };
  /** The member approves the newest code in the app (as an admin, or as a plain member). */
  const approve = (as = "admin") => { state.links.get(state.lastPollToken).approvedAs = as; };
  /** A session as the app shows it: a clip of VIDEO, 3:41 to 44:02, the group 10 minutes in. */
  const goLive = (extra = {}) => {
    state.live = { kind: "zikr", title: "Daily North America Nightly Zikr", hasRoom: false, startedAt: new Date(Date.now() - 11 * 60000).toISOString(), sessionID: "session-1",
      recorded: true, queue: [{ kind: "video", id: VIDEO, videoID: VIDEO, title: "Daily Zikr · 18 November 2026", durationSeconds: 2421, startSeconds: 221, endSeconds: 2642 }],
      playback: { index: 0, positionSeconds: 600, paused: false, finished: false, at: new Date().toISOString() }, listeners: 5,
      attendance: [{ name: "Ayesha Khan · Toronto", isHere: true }, { name: "Omar Farooq · Houston", isHere: true }, { name: "Guest from Chicago · Chicago (web)", isHere: true }, { name: "Yusuf Ali", isHere: false }],
      ...extra };
  };
  return { state, env, approve, goLive };
}
