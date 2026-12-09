import {
  zikrStages, addZikrStage, zikrCues, broadcastZikrCue, dispatchZikrCues, zikrStage, postStageMessage, hideStageMessage,
  hideZikrCue, publicSheikhStage, relayZikrCue, relayLive, endAfterDua, endStaleRelaySessions,
} from "./groupZikrStages";
import { joinOurSheikh } from "./sheikhPublicJoin";
import type { AndroidDeviceRegistration, DeviceRegistration, Env } from "./contracts";
import { refreshPaltalkRoom } from "./paltalkRoom";
import { liveAudioFile, liveCue, listenerConfig } from "./liveRelay";
import { adminRequest } from "./admin";
import { bootstrap, feed, liveBroadcast } from "./repository";
import { refreshWebsiteCatalog, refreshYouTube } from "./sources";
import { cleanText, isUUID, json, redactDiagnostics, sha256 } from "./util";
import { whatsappSubscription, whatsappWebhook } from "./whatsapp";
import { authenticatedMember, authenticatedSession, createSession, deleteMember, redeemInvite, signOutMember } from "./members";
import {
  approveComputerLink, listComputers, pollComputerLink, previewComputerLink, signOutComputers, startComputerLink,
} from "./computerLinks";
import {
  access as markazAccessRoute, analytics as markazAnalytics, announce, announcements, approveReportingLink, dailyReport,
  endReportingSession, exportCSV, halqahDailyReport, halqahMonthlyReport, markazDigest, monthlyReport, organization, personHistory, placeHalqah, pollReportingLink,
  reportingSessions, sessionDetail, startReportingLink, syncAdmins,
} from "./markaz";
import {
  cancelMeeting, communityGroups, communityPosts, createPost, groupDetail, hidePost, joinRoom, me, meetingPage,
  publishDraft, registerMemberDevice, removeZikrSession, renameMember, saveZikrSession, scheduleMeeting, setLive,
  unlinkMemberDevice,
} from "./community";
import { serveMedia } from "./media";
import { publicJoin, publicLive, publicPresence } from "./publicLive";
import { quranAudioFile, quranAudioManifest } from "./audio";
import { appReleases } from "./releases";
import { transcript } from "./transcripts";
import { currentWeather } from "./weather";
import { nearbyMasjids } from "./nearbyMasjids";
import { addPerson, groupPeople, removePerson, revokeInvitation, setPersonRole } from "./groupAdmin";
import { listenerHeartbeat, reconcileLive, streamEvent } from "./live";
import { deleteRecording, listRecordings, uploadRecording } from "./recordings";
import { autoplayDue, checkIn, endFinishedPlayback, controlSession, deleteSessionRecord, duaRequests, markDuaRead, removeDua, requestDua, sessionHistory, SessionConflictError } from "./session";
import { collectRoomRecordings } from "./roomRecordings";
import { createHalqah, memberDirectory, publicHalqahs, retireHalqah, updateHalqah } from "./halqahs";
import { dailyMediaFor, deleteDailyMedia, manageDailyMedia, updateDailyMedia, uploadDailyMedia } from "./dailyMedia";
import { uploadPostMedia } from "./postMedia";
import { libraryPDFRoute } from "./pdfProxy";
import { acceptCommunityConsent, moderationReports, reportCommunityContent, resolveCommunityReport } from "./communitySafety";
import { consoleRequest, contentUpdates } from "./content";
import { poolsFeed } from "./pools";
import { gatherLecturesIfDue, mediaFeed } from "./lectures";
import { gatherProgrammesIfDue, programmesFeed } from "./programmes";

const allowedTopics = new Set(["liveZikr", "broadcasts", "announcements", "events"]);

/** Uploads carry a file as the body and check its size themselves: a
 *  recording or a post's video up to 95 MB, a Today picture up to 12 MB. */
const UPLOAD_ROUTE = /^\/v1\/(?:groups\/[a-z0-9-]{1,40}\/(?:recordings|media)|daily-media\/manage)$/;

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url); const path = url.pathname.replace(/\/$/, "") || "/";
  if (path === "/health") {
    // Public, so only whether all is well: the jobs' error text and the
    // listeners are for staff, at /admin/api/health.
    const health = await env.DB.prepare("SELECT status FROM source_health").all();
    const degraded = health.results.some(row => row.status === "degraded");
    return json({ ok: !degraded }, { status: degraded ? 503 : 200 });
  }
  if (path.startsWith("/admin")) return adminRequest(request, env, path);
  if (request.method === "GET" && path === "/v1/bootstrap") return cachedJSON(await bootstrap(env), request, 300);
  if (request.method === "GET" && path === "/v1/live") return cachedJSON(await liveBroadcast(env), request, 60);
  // For the websites (oursheikh., namerica., uk.): Our Sheikh's live stage and
  // the named Halqahs' names; nothing about their people.
  if (request.method === "GET" && path === "/v1/public/sheikh-stage") return cachedJSON(await publicSheikhStage(env), request, 15);
  if (request.method === "GET" && path === "/v1/public/live") {
    const ids = (url.searchParams.get("ids") ?? "").split(",").filter(id => /^[a-z0-9-]{1,40}$/.test(id)).slice(0, 30);
    // Two seconds: the apps' Today card polls this for the stage and its chime, and a
    // ten-second cache added up to ten seconds to every change (audit 2026-11-13).
    // The websites reach it through a service binding, which no cache sits in front of.
    return cachedJSON(await publicLive(env, ids, url.searchParams.get("times") === "1", url.searchParams.get("playback") === "1"), request, 2);
  }
  // The live relay (bearer RELAY_TOKEN): posts the stage called in Paltalk ({id: uuid, stageID}),
  // starts the Zikr ({state: "live"}) and says when the dua begins ({state: "dua"}).
  const relay = /^\/v1\/service\/groups\/([a-z0-9-]{1,40})\/(zikr-cues|live)$/.exec(path);
  if (relay && request.method === "POST") {
    const bearer = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
    if (!env.RELAY_TOKEN || bearer.length !== env.RELAY_TOKEN.length || bearer !== env.RELAY_TOKEN) {
      return json({ error: "Not authorized" }, { status: 401 });
    }
    let input: Record<string, unknown>;
    try { input = await request.json(); } catch { return json({ error: "Invalid request" }, { status: 400 }); }
    if (!input || typeof input !== "object" || Array.isArray(input)) return json({ error: "Invalid request" }, { status: 400 });
    return relay[2] === "live" ? relayLive(env, relay[1]!, input) : relayZikrCue(env, relay[1]!, input);
  }
  // A website visitor joins a live Zikr (name and place) and stays counted while listening.
  const visit = /^\/v1\/public\/halqahs\/([a-z0-9-]{1,40})\/(join|presence)$/.exec(path);
  if (visit && request.method === "POST") {
    if (!await withinWriteLimit(request, env, `public-${visit[2]}`, visit[2] === "join" ? 30 : 240)) {
      return json({ error: "Too many requests" }, { status: 429 });
    }
    const text = await request.text();
    if (text.length > 4_096) return json({ error: "Too large" }, { status: 413 });
    let input: Record<string, unknown>;
    try { input = JSON.parse(text); } catch { return json({ error: "Invalid request" }, { status: 400 }); }
    if (!input || typeof input !== "object" || Array.isArray(input)) return json({ error: "Invalid request" }, { status: 400 });
    return visit[2] === "join" ? publicJoin(env, visit[1]!, input) : publicPresence(env, visit[1]!, input);
  }
  if (request.method === "GET" && path === "/v1/public/halqahs") {
    const ids = (url.searchParams.get("ids") ?? "").split(",").filter(id => /^[a-z0-9-]{1,40}$/.test(id)).slice(0, 30);
    return cachedJSON(await publicHalqahs(env, ids), request, 300);
  }
  if (request.method === "GET" && path === "/v1/feed") {
    const limit = Number(url.searchParams.get("limit") ?? 20); const cursor = url.searchParams.get("cursor") ?? undefined;
    if (!Number.isInteger(limit) || limit < 1 || limit > 50) return json({ error: "Limit must be an integer from 1 to 50" }, { status: 400 });
    return cachedJSON(await feed(env, limit, cursor), request, 300);
  }
  // The library's PDFs for the Web app, which cannot read them from the site
  // itself (no CORS there): the site's own uploads only, streamed.
  if (path === "/v1/pdf" && (request.method === "GET" || request.method === "HEAD" || request.method === "OPTIONS")) {
    return libraryPDFRoute(request, url);
  }
  // Authenticated by Meta's HMAC over the raw body, so it needs the body text
  // rather than a parsed object, and it is deliberately not rate limited: a
  // throttled 429 would make Meta retry the same payload.
  if (path === "/v1/whatsapp") {
    if (request.method === "GET") return whatsappSubscription(env, url);
    if (request.method === "POST") return whatsappWebhook(request, env, await request.text());
    return json({ error: "Not found" }, { status: 404 });
  }
  // Private regional groups. Everything past the session exchange requires a
  // member bearer token, and none of it is reachable from the public feed.
  if (request.method === "POST" && path === "/v1/members/session") {
    if (!await withinWriteLimit(request, env, "member-session", 20)) return json({ error: "Too many requests" }, { status: 429 });
    return createSession(request, env);
  }
  if (request.method === "POST" && path === "/v1/our-sheikh/join") {
    if (!await withinWriteLimit(request, env, "sheikh-public-join", 60)) return json({ error: "Too many requests" }, { status: 429 });
    return joinOurSheikh(request, env);
  }
  if (request.method === "POST" && path === "/v1/members/invite") {
    // This one takes a secret that could otherwise be guessed at, so wrong
    // codes are limited hard. Codes that work are not: at an Ijtema everyone
    // may be behind one address, and the eleventh person with a good code
    // must not be turned away.
    if (!await withinWriteLimit(request, env, "member-invite", 60)) return json({ error: "Too many requests" }, { status: 429 });
    if (await requestCount(request, env, "member-invite-refused") >= 10) return json({ error: "Too many requests" }, { status: 429 });
    const response = await redeemInvite(request, env);
    if (response.status === 400 || response.status === 403) await countRequest(request, env, "member-invite-refused");
    return response;
  }
  // The live zikr pipeline: listener heartbeats and Stream's input events,
  // each authenticated by its own secret and not rate limited, since both
  // arrive every few seconds while a session runs.
  if (request.method === "POST" && path === "/v1/live/listener") return listenerHeartbeat(request, env);
  if (request.method === "POST" && path === "/v1/live/stream-events") return streamEvent(request, env);
  if (request.method === "GET" && path === "/v1/live/listener/config") return listenerConfig(request, env);
  if (request.method === "POST" && path === "/v1/live/cue") return liveCue(request, env);
  // The free relay of the room's sound: public, like the stream it replaces.
  if ((request.method === "GET" || request.method === "HEAD") && path.startsWith("/v1/live/audio/")) {
    return liveAudioFile(request, env, path.slice("/v1/live/audio/".length));
  }
  // The in-app meeting screen. It holds no secret: the participant token
  // travels in the URL fragment, which browsers never send.
  if (request.method === "GET" && path === "/v1/meet") return meetingPage();
  // Narrated Qur'an translations and tafsir: public, cacheable, ranged.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/audio/quran/manifest") {
    return quranAudioManifest(env);
  }
  if ((request.method === "GET" || request.method === "HEAD") && path.startsWith("/v1/audio/quran/")) {
    return quranAudioFile(request, env, path.slice("/v1/audio/quran/".length));
  }
  // A bayan's timed transcript: public, read-only, held long at the edge.
  if ((request.method === "GET" || request.method === "HEAD") && path.startsWith("/v1/transcripts/")) {
    return transcript(request, env, path.slice("/v1/transcripts/".length));
  }
  // Text corrections the Markaz published since the revision an app holds: public, like the texts.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/content/updates") return contentUpdates(env, url);
  // The pools the Markaz keeps (the day's ayah, narration and saying on the Zikr page): public, whole, small.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/content/pools") return poolsFeed(env, url);
  // The lectures the platform gathers from the Silsila's site, for the apps' lecture lists: public, whole, small.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/content/media") return mediaFeed(env, url);
  // The programmes the platform gathers from the Silsila's site, for the apps' programme lists: public, whole, small.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/content/programmes") return programmesFeed(env, url);
  // The Markaz console's text review: reviewers, approvers and the app's admins, by their role in it.
  if (path.startsWith("/v1/console/")) {
    const member = await authenticatedMember(request, env);
    if (!member) return json({ error: "Member sign-in required" }, { status: 401 });
    return consoleRequest(request, env, member, path.slice("/v1/console/".length), url, () => withinWriteLimit(request, env, "console-write", 3000));
  }
  // The newest app build out to testers, for the update banner on Today.
  if ((request.method === "GET" || request.method === "HEAD") && path === "/v1/app/releases") return appReleases(env);
  if (request.method === "GET" && path === "/v1/weather/current")
    return currentWeather(request, env, () => withinWriteLimit(request, env, "weather-misses", 120));
  if (request.method === "GET" && path === "/v1/masjids/nearby")
    return nearbyMasjids(request, env, () => withinWriteLimit(request, env, "nearby-masjids", 10));
  // Pictures and recordings, by signed and expiring link only.
  if ((request.method === "GET" || request.method === "HEAD") && path.startsWith("/v1/media/")) {
    return serveMedia(request, env, path.slice("/v1/media/".length), url);
  }
  // The Today page's pictures for a day, as published.
  if (request.method === "GET" && path === "/v1/daily-media") return dailyMediaFor(env, url);
  if (path.startsWith("/v1/daily-media/manage")) {
    const member = await authenticatedMember(request, env);
    if (!member) return json({ error: "Member sign-in required" }, { status: 401 });
    const item = /^\/v1\/daily-media\/manage\/(daily-[a-f0-9-]{12})$/.exec(path)?.[1];
    if (path === "/v1/daily-media/manage" && request.method === "GET") return manageDailyMedia(env, member);
    if (path === "/v1/daily-media/manage" && request.method === "POST") {
      if (!await withinWriteLimit(request, env, "daily-media-upload", 60)) return json({ error: "Too many requests" }, { status: 429 });
      return uploadDailyMedia(request, env, member, url);
    }
    const input = (request.headers.get("content-type") ?? "").includes("json")
      ? await request.json<Record<string, unknown>>().catch(() => ({} as Record<string, unknown>)) : {};
    if (item && request.method === "PUT") return updateDailyMedia(env, member, item, input);
    if (item && request.method === "DELETE") return deleteDailyMedia(env, member, item);
    return json({ error: "Not found" }, { status: 404 });
  }
  // The reporting website's sign-in: it shows a code, an officer approves it in the app.
  if (request.method === "POST" && path === "/v1/reporting/link") {
    if (!await withinWriteLimit(request, env, "reporting-link", 30)) return json({ error: "Too many requests" }, { status: 429 });
    return startReportingLink(env);
  }
  if (request.method === "POST" && path === "/v1/reporting/link/poll") {
    if (!await withinWriteLimit(request, env, "reporting-poll", 900)) return json({ error: "Too many requests" }, { status: 429 });
    return pollReportingLink(env, await request.json<Record<string, unknown>>().catch(() => ({} as Record<string, unknown>)));
  }
  // The Silsila Markaz: reports, analytics and the organisation, for super admins
  // and the Markaz's officers, from the apps and the reporting website.
  if (path.startsWith("/v1/markaz/")) {
    const session = await authenticatedSession(request, env);
    if (!session) return json({ error: "Member sign-in required" }, { status: 401 });
    const member = session.memberID;
    const input = async () => (request.headers.get("content-type") ?? "").includes("json")
      ? await request.json<Record<string, unknown>>().catch(() => ({} as Record<string, unknown>)) : {};
    const [, , , section = "", entity = "", extra = ""] = path.split("/");
    if (request.method === "GET") {
      if (section === "access") return markazAccessRoute(env, member);
      if (section === "analytics") return markazAnalytics(env, member, url);
      if (section === "reports" && entity === "daily") return dailyReport(env, member, url);
      if (section === "reports" && entity === "monthly") return monthlyReport(env, member, url);
      if (section === "sessions" && entity) return sessionDetail(env, member, entity);
      if (section === "people" && entity) return personHistory(env, member, entity, url);
      if (section === "export") return exportCSV(env, member, url);
      if (section === "organization") return organization(env, member);
      if (section === "announcements") return announcements(env, member);
      if (section === "reporting-sessions") return reportingSessions(env, member, session.hash);
      if (section === "moderation" && !entity) return moderationReports(env, member, url);
    }
    if (request.method === "POST" && section === "moderation" && entity && !extra) return resolveCommunityReport(env, member, entity, await input());
    if (request.method === "PUT" && section === "halqahs" && entity) return placeHalqah(env, member, entity, await input());
    if (request.method === "POST" && section === "sync-admins") return syncAdmins(env, member);
    if (request.method === "POST" && section === "announce") return announce(env, member, await input());
    // Letting a computer in is done from a phone that is already trusted.
    if (request.method === "POST" && section === "reporting-link" && entity === "approve" && !extra) {
      if (session.client) return json({ error: "Approve from the app" }, { status: 403 });
      return approveReportingLink(env, member, await input());
    }
    if (request.method === "DELETE" && section === "reporting-sessions" && entity) return endReportingSession(env, member, entity);
    return json({ error: "Not found" }, { status: 404 });
  }
  // The desktop app's sign-in (Windows, macOS): the computer asks for a code and
  // shows it, the member approves it in the app on their phone, and the computer
  // polls until it is given a session of its own for that account.
  if (request.method === "POST" && path === "/v1/members/computer-link") {
    if (!await withinWriteLimit(request, env, "computer-link", 30)) return json({ error: "Too many requests" }, { status: 429 });
    return startComputerLink(request, env);
  }
  if (request.method === "POST" && path === "/v1/members/computer-link/poll") {
    if (!await withinWriteLimit(request, env, "computer-link-poll", 900)) return json({ error: "Too many requests" }, { status: 429 });
    return pollComputerLink(request, env);
  }
  if (path.startsWith("/v1/members/computer-link/") || path === "/v1/members/computers" || path.startsWith("/v1/members/computers/")) {
    const session = await authenticatedSession(request, env);
    // The reporting website's session is for the Markaz's reports only.
    if (!session || session.client === "reporting") return json({ error: "Member sign-in required" }, { status: 401 });
    const input = async () => (request.headers.get("content-type") ?? "").includes("json")
      ? await request.json<Record<string, unknown>>().catch(() => ({} as Record<string, unknown>)) : {};
    const step = /^\/v1\/members\/computer-link\/(preview|approve)$/.exec(path)?.[1];
    if (request.method === "POST" && step) {
      // A computer is let in from a phone that is already trusted, never from another computer.
      if (session.client) return json({ error: "Approve from the app on your phone" }, { status: 403 });
      // Codes are short, so wrong ones are limited hard; a member may still try a few.
      if (!await withinWriteLimit(request, env, "computer-approve", 60)) return json({ error: "Too many requests" }, { status: 429 });
      if (await requestCount(request, env, "computer-approve-refused") >= 20) return json({ error: "Too many requests" }, { status: 429 });
      const body = await input();
      const response = step === "preview" ? await previewComputerLink(env, body) : await approveComputerLink(env, session.memberID, body);
      if (response.status === 400 || response.status === 404) await countRequest(request, env, "computer-approve-refused");
      return response;
    }
    if (request.method === "GET" && path === "/v1/members/computers") return listComputers(env, session.memberID, session.hash);
    if (request.method === "DELETE" && path === "/v1/members/computers") return signOutComputers(env, session.memberID, null);
    const computer = /^\/v1\/members\/computers\/([^/]+)$/.exec(path)?.[1];
    if (request.method === "DELETE" && computer) return signOutComputers(env, session.memberID, computer);
    return json({ error: "Not found" }, { status: 404 });
  }
  if (path.startsWith("/v1/members") || path.startsWith("/v1/groups")) {
    const member = await authenticatedMember(request, env);
    if (!member) return json({ error: "Member sign-in required" }, { status: 401 });
    // A JSON body is an object. No body at all reads as an empty one, as it
    // always has; text that is not JSON, or JSON that is not an object (null,
    // a list, a bare word), is refused with 400 instead of being read as empty.
    const body = async (): Promise<Record<string, unknown>> => {
      if (!(request.headers.get("content-type") ?? "").includes("json")) return {};
      const text = await request.text();
      if (!text.trim()) return {};
      const input: unknown = JSON.parse(text);
      if (!input || typeof input !== "object" || Array.isArray(input)) throw new SyntaxError("Request must be an object");
      return input as Record<string, unknown>;
    };
    // The community terms a member accepted, kept for when they are asked for.
    // Nothing requires them: no route refuses a member who has not accepted.
    if (request.method === "POST" && path === "/v1/members/community-consent") return acceptCommunityConsent(env, member, await body());
    if (request.method === "GET" && path === "/v1/groups") return communityGroups(env, member);
    // The Super admin's: make a Halqah, and everyone who has signed in.
    if (request.method === "POST" && path === "/v1/groups") return createHalqah(env, member, await body());
    if (request.method === "GET" && path === "/v1/members") return memberDirectory(env, member);
    if (request.method === "GET" && path === "/v1/members/me") return me(env, member);
    if (request.method === "PUT" && path === "/v1/members/me") return renameMember(env, member, await body());
    if (request.method === "POST" && path === "/v1/members/signout") return signOutMember(request, env, member, await body());
    if (request.method === "POST" && path === "/v1/members/devices") return registerMemberDevice(env, member, await body());
    // The member turned their Halqah notices off on this phone.
    const unlinked = /^\/v1\/members\/devices\/([0-9A-Fa-f-]{36})$/.exec(path)?.[1];
    if (request.method === "DELETE" && unlinked) return unlinkMemberDevice(env, member, unlinked);
    // Apple requires an account made in the app to be deletable from inside it.
    if (request.method === "DELETE" && path === "/v1/members/me") return deleteMember(env, member);

    const route = /^\/v1\/groups\/([a-z0-9-]{1,40})(?:\/(posts|zikr|live|meetings|join|people|invitations|recordings|control|presence|duas|history|media|zikr-stages|zikr-cues|stage|stage-chat|reports|activity)(?:\/([A-Za-z0-9:_-]{1,80})(?:\/(publish|read))?)?)?$/.exec(path);
    if (!route) return json({ error: "Not found" }, { status: 404 });
    const [, groupID = "", section, entity, action] = route;
    if (section === "reports" && !entity && request.method === "POST") {
      if (!await withinWriteLimit(request, env, "community-report", 30)) return json({ error: "Too many requests" }, { status: 429 });
      return reportCommunityContent(env, member, groupID, await body());
    }
    if (section === "zikr-cues" && !entity && request.method === "GET") return zikrCues(env, member, groupID, url.searchParams.get("after"));
    if (section === "zikr-cues" && !entity && request.method === "POST") return broadcastZikrCue(env, member, groupID, await body());
    if (section === "zikr-cues" && entity && !action && request.method === "DELETE") return hideZikrCue(env, member, groupID, entity);
    if (section === "zikr-stages" && !entity && request.method === "GET") return zikrStages(env, member, groupID);
    // The live Zikr stage: one poll for everything on it, and its chat.
    if (section === "stage" && !entity && request.method === "GET") return zikrStage(env, member, groupID, url);
    if (section === "stage-chat" && !entity && request.method === "POST") {
      if (!await withinWriteLimit(request, env, "stage-chat", 600)) return json({ error: "Too many requests" }, { status: 429 });
      return postStageMessage(env, member, groupID, await body());
    }
    if (section === "stage-chat" && entity && !action && request.method === "DELETE") return hideStageMessage(env, member, groupID, entity);
    if (section === "zikr-stages" && !entity && request.method === "POST") return addZikrStage(env, member, groupID, await body());
    if (!section && request.method === "GET") return groupDetail(env, member, groupID);
    if (!section && request.method === "PUT") return updateHalqah(env, member, groupID, await body());
    if (!section && request.method === "DELETE") return retireHalqah(env, member, groupID);
    if (section === "posts" && !entity && request.method === "GET") {
      const limit = Number(url.searchParams.get("limit") ?? 30);
      if (!Number.isInteger(limit) || limit < 1 || limit > 100) return json({ error: "Limit must be an integer from 1 to 100" }, { status: 400 });
      return communityPosts(env, member, groupID, limit, url.searchParams.get("drafts") === "1");
    }
    if (section === "posts" && !entity && request.method === "POST") return createPost(env, member, groupID, await body());
    if (section === "posts" && entity && action === "publish" && request.method === "POST") return publishDraft(env, member, groupID, entity, await body());
    if (section === "posts" && entity && !action && request.method === "DELETE") return hidePost(env, member, groupID, entity);
    if (section === "zikr" && entity && request.method === "PUT") return saveZikrSession(env, member, groupID, entity, await body());
    if (section === "zikr" && entity && request.method === "DELETE") return removeZikrSession(env, member, groupID, entity);
    if (section === "live" && !entity && request.method === "POST") return setLive(env, member, groupID, await body());
    if (section === "meetings" && !entity && request.method === "POST") return scheduleMeeting(env, member, groupID, await body());
    if (section === "meetings" && entity && request.method === "DELETE") return cancelMeeting(env, member, groupID, entity);
    if (section === "join" && !entity && request.method === "POST") return joinRoom(env, member, groupID, await body());
    if (section === "people" && !entity && request.method === "GET") return groupPeople(env, member, groupID);
    if (section === "people" && !entity && request.method === "POST") return addPerson(env, member, groupID, await body());
    if (section === "people" && entity && request.method === "PUT") return setPersonRole(env, member, groupID, entity, await body());
    if (section === "people" && entity && request.method === "DELETE") return removePerson(env, member, groupID, entity);
    if (section === "invitations" && entity && request.method === "DELETE") return revokeInvitation(env, member, groupID, entity);
    if (section === "recordings" && !entity && request.method === "GET") return listRecordings(env, member, groupID);
    if (section === "recordings" && !entity && request.method === "POST") {
      if (!await withinWriteLimit(request, env, "recording-upload", 20)) return json({ error: "Too many requests" }, { status: 429 });
      return uploadRecording(request, env, member, groupID, url);
    }
    if (section === "recordings" && entity && request.method === "DELETE") return deleteRecording(env, member, groupID, entity);
    if (section === "media" && !entity && request.method === "POST") {
      if (!await withinWriteLimit(request, env, "post-media", 120)) return json({ error: "Too many requests" }, { status: 429 });
      return uploadPostMedia(request, env, member, groupID);
    }
    if (section === "control" && !entity && request.method === "POST") return controlSession(env, member, groupID, await body());
    // The Halqah's own daily and monthly reports, for its admins (app and website).
    if (section === "activity" && entity === "daily" && request.method === "GET") return halqahDailyReport(env, member, groupID, url);
    if (section === "activity" && entity === "monthly" && request.method === "GET") return halqahMonthlyReport(env, member, groupID, url);
    if (section === "presence" && !entity && request.method === "POST") return checkIn(env, member, groupID);
    if (section === "duas" && !entity && request.method === "GET") return duaRequests(env, member, groupID);
    if (section === "duas" && !entity && request.method === "POST") return requestDua(env, member, groupID, await body());
    if (section === "duas" && entity && action === "read" && request.method === "POST") return markDuaRead(env, member, groupID, entity);
    if (section === "duas" && entity && !action && request.method === "DELETE") return removeDua(env, member, groupID, entity);
    if (section === "history" && request.method === "GET") return sessionHistory(env, member, groupID, entity);
    if (section === "history" && entity && request.method === "DELETE") return deleteSessionRecord(env, member, groupID, entity);
    return json({ error: "Not found" }, { status: 404 });
  }
  if (request.method === "POST" && path === "/v1/devices") {
    if (!await withinWriteLimit(request, env, "devices", 30)) return json({ error: "Too many requests" }, { status: 429 });
    return registerDevice(request, env);
  }
  if (request.method === "DELETE" && path.startsWith("/v1/devices/")) return deleteDevice(request, env, path.split("/").at(-1) ?? "");
  if (request.method === "POST" && path === "/v1/diagnostics") {
    if (!await withinWriteLimit(request, env, "diagnostics", 10)) return json({ error: "Too many requests" }, { status: 429 });
    return diagnostics(request, env);
  }
  return json({ error: "Not found" }, { status: 404 });
}

/** This client's counter in a bucket, for the current hour. */
async function limitKey(request: Request, bucket: string): Promise<{ keyHash: string; windowStart: string }> {
  const client = request.headers.get("cf-connecting-ip") ?? "unknown";
  const now = new Date();
  return {
    keyHash: await sha256(`${bucket}:${client}`),
    windowStart: new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), now.getUTCHours())).toISOString(),
  };
}

async function countRequest(request: Request, env: Env, bucket: string): Promise<void> {
  const { keyHash, windowStart } = await limitKey(request, bucket);
  await env.DB.prepare(`INSERT INTO rate_limits(key_hash,window_start,request_count) VALUES(?,?,1)
    ON CONFLICT(key_hash,window_start) DO UPDATE SET request_count=request_count+1`).bind(keyHash, windowStart).run();
}

/** How many this client has counted in the bucket this hour. */
async function requestCount(request: Request, env: Env, bucket: string, unreadable = 0): Promise<number> {
  const { keyHash, windowStart } = await limitKey(request, bucket);
  const row = await env.DB.prepare("SELECT request_count FROM rate_limits WHERE key_hash=? AND window_start=?").bind(keyHash, windowStart).first<{ request_count: number }>();
  return Number(row?.request_count ?? unreadable);
}

async function withinWriteLimit(request: Request, env: Env, bucket: string, maximum: number): Promise<boolean> {
  await countRequest(request, env, bucket);
  // A counter that cannot be read back refuses rather than lets through.
  return await requestCount(request, env, bucket, maximum + 1) <= maximum;
}

async function cachedJSON(value: unknown, request: Request, maxAge: number): Promise<Response> {
  const body = JSON.stringify(value); const etag = `\"${await sha256(body)}\"`;
  if (request.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers: { etag, "cache-control": `public,max-age=${maxAge}` } });
  return new Response(body, { headers: { "content-type": "application/json; charset=utf-8", etag, "cache-control": `public,max-age=${maxAge}`, "x-content-type-options": "nosniff" } });
}

async function registerDevice(request: Request, env: Env): Promise<Response> {
  const input = await request.json<DeviceRegistration | AndroidDeviceRegistration>();
  // An Android phone's alerts go through FCM. An iPhone's body is unchanged.
  if (input?.platform === "android") return registerAndroidDevice(env, input);
  if (input?.platform != null && input.platform !== "ios") return json({ error: "Invalid registration" }, { status: 400 });
  if (!input || !isUUID(input.installationID) || !/^[0-9a-f]{64,200}$/i.test(input.apnsToken) || !["sandbox", "production"].includes(input.environment) || !Array.isArray(input.topics) || input.topics.some(topic => typeof topic !== "string")) return json({ error: "Invalid registration" }, { status: 400 });
  const topics = [...new Set(input.topics.filter(topic => allowedTopics.has(topic)))];
  // A registration made for Halqah notices keeps the official topics the
  // phone already has: the app's two registrations may cross, and this one
  // must never switch official alerts off.
  const keepTopics = input.keepTopics === true;
  const now = new Date().toISOString();
  // APNs may return the same token after a reinstall. Move it to the current
  // anonymous installation instead of failing the UNIQUE constraint.
  await env.DB.prepare("DELETE FROM devices WHERE apns_token=? AND installation_id<>?")
    .bind(input.apnsToken.toLowerCase(), input.installationID).run();
  await env.DB.prepare(`INSERT INTO devices(installation_id,apns_token,locale,timezone,topics_json,environment,app_version,created_at,last_seen_at)
    VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(installation_id) DO UPDATE SET apns_token=excluded.apns_token,locale=excluded.locale,timezone=excluded.timezone,${keepTopics ? "" : "topics_json=excluded.topics_json,"}environment=excluded.environment,app_version=excluded.app_version,last_seen_at=excluded.last_seen_at,platform='ios'`)
    .bind(input.installationID, input.apnsToken.toLowerCase(), cleanText(input.locale, 20) ?? "en", cleanText(input.timeZone, 80) ?? "UTC", JSON.stringify(topics), input.environment, cleanText(input.appVersion, 30) ?? "unknown", now, now).run();
  return json({ ok: true }, { status: 201 });
}

/** An FCM registration token: URL-safe base64 in parts joined by ':', about
 *  160 characters. Case matters in it, so it is kept exactly as sent. */
const FCM_TOKEN = /^[A-Za-z0-9_:.+/=-]{32,4096}$/;

/** POST /v1/devices with "platform":"android": the same registration as an
 *  iPhone's, with the phone's FCM registration token as `token`. */
async function registerAndroidDevice(env: Env, input: AndroidDeviceRegistration): Promise<Response> {
  const token = typeof input.token === "string" ? input.token.trim() : "";
  const environment = input.environment ?? "production";
  if (typeof input.installationID !== "string" || !isUUID(input.installationID) || !FCM_TOKEN.test(token)
    || !["sandbox", "production"].includes(environment) || !Array.isArray(input.topics)
    || input.topics.some(topic => typeof topic !== "string")) return json({ error: "Invalid registration" }, { status: 400 });
  const topics = [...new Set(input.topics.filter(topic => allowedTopics.has(topic)))];
  // As on iOS: a Halqah-only registration keeps the official topics it has.
  const keepTopics = input.keepTopics === true;
  const now = new Date().toISOString();
  // A token now held by another installation (the app reinstalled) moves to this one.
  await env.DB.prepare("DELETE FROM devices WHERE apns_token=? AND installation_id<>?")
    .bind(token, input.installationID).run();
  await env.DB.prepare(`INSERT INTO devices(installation_id,apns_token,locale,timezone,topics_json,environment,app_version,created_at,last_seen_at,platform)
    VALUES(?,?,?,?,?,?,?,?,?,'android') ON CONFLICT(installation_id) DO UPDATE SET apns_token=excluded.apns_token,locale=excluded.locale,timezone=excluded.timezone,${keepTopics ? "" : "topics_json=excluded.topics_json,"}environment=excluded.environment,app_version=excluded.app_version,last_seen_at=excluded.last_seen_at,platform='android'`)
    .bind(input.installationID, token, cleanText(input.locale, 20) ?? "en", cleanText(input.timeZone, 80) ?? "UTC", JSON.stringify(topics), environment, cleanText(input.appVersion, 30) ?? "unknown", now, now).run();
  return json({ ok: true }, { status: 201 });
}

/** The phone proves it is itself with its push token: an iPhone's APNs token
 *  in x-apns-token (any case, as before), an Android phone's FCM token in
 *  x-push-token (exactly; x-apns-token is accepted for it too). */
async function deleteDevice(request: Request, env: Env, installationID: string): Promise<Response> {
  if (!isUUID(installationID)) return json({ error: "Invalid installation ID" }, { status: 400 });
  const token = request.headers.get("x-push-token") ?? request.headers.get("x-apns-token"); if (!token) return json({ error: "Token confirmation required" }, { status: 401 });
  await env.DB.prepare("DELETE FROM devices WHERE installation_id=? AND ((platform='android' AND apns_token=?) OR (platform<>'android' AND apns_token=?))")
    .bind(installationID, token, token.toLowerCase()).run();
  return new Response(null, { status: 204 });
}

async function diagnostics(request: Request, env: Env): Promise<Response> {
  const input = await request.json<Record<string, unknown>>(); const installationID = cleanText(input?.installationID, 50);
  if (!installationID || !isUUID(installationID)) return json({ error: "Invalid diagnostic payload" }, { status: 400 });
  const redacted = redactDiagnostics(input) as Record<string, unknown>;
  const encoded = JSON.stringify(redacted); if (encoded.length > 256_000) return json({ error: "Payload too large" }, { status: 413 });
  const now = new Date(); const expires = new Date(now.getTime() + 30 * 86_400_000);
  await env.DB.prepare("INSERT INTO diagnostics(installation_hash,app_version,os_version,payload_json,received_at,expires_at) VALUES(?,?,?,?,?,?)")
    .bind(await sha256(installationID), cleanText(redacted.appVersion, 30) ?? "unknown", cleanText(redacted.osVersion, 30) ?? "unknown", encoded, now.toISOString(), expires.toISOString()).run();
  return json({ ok: true }, { status: 202 });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      const pathname = new URL(request.url).pathname.replace(/\/$/, "");
      if (request.method === "POST" && !UPLOAD_ROUTE.test(pathname) && Number(request.headers.get("content-length") ?? 0) > 256_000) {
        return json({ error: "Payload too large" }, { status: 413 });
      }
      const response = await route(request, env);
      // Public, read-only feeds are intentionally available to web companions.
      // Administrative and device routes never receive browser CORS permission.
      if (request.method === "GET" && (["/v1/live", "/v1/bootstrap", "/v1/feed", "/v1/audio/quran/manifest", "/v1/content/updates", "/v1/content/pools", "/v1/content/media", "/v1/content/programmes"].includes(new URL(request.url).pathname) || new URL(request.url).pathname.startsWith("/v1/audio/quran/") || new URL(request.url).pathname.startsWith("/v1/transcripts/") || new URL(request.url).pathname.startsWith("/v1/live/audio/"))) response.headers.set("access-control-allow-origin", "*");
      return response;
    }
    catch (error) {
      if (error instanceof SyntaxError) return json({ error: "Invalid JSON" }, { status: 400 });
      if (error instanceof SessionConflictError) return json({ error: error.message, code: "session_changed" }, { status: 409 });
      console.error("request failed", error instanceof Error ? error.message : "unknown error");
      return json({ error: "Request could not be completed" }, { status: 500 });
    }
  },
  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    const minute = new Date().getUTCMinutes();
    // Facebook is intentionally NOT ingested: with only public (non-admin)
    // access to the official Page, the Graph API cannot read its posts. The
    // app deep-links to Facebook instead. Re-add refreshFacebook here once a
    // Page access token is available.
    // Every minute: whether the Paltalk room is open and the channel is live,
    // so the app and the notifications follow within a minute.
    const jobs: Array<{ name: string; run: Promise<void> }> = [
      { name: "sheikh-zikr-cues", run: dispatchZikrCues(env) },
      { name: "end-after-dua", run: endAfterDua(env) },
      // A Zikr the relay started and never saw to its dua ends after five hours.
      { name: "end-stale-relay-sessions", run: endStaleRelaySessions(env) },
      // At 12:00 UTC: yesterday's Zikr in one line to the Markaz's officers.
      { name: "markaz-digest", run: markazDigest(env) },
      { name: "live", run: Promise.allSettled([refreshPaltalkRoom(env), refreshYouTube(env)])
          .then(async results => {
            await reconcileLive(env);
            const failed = results.find(result => result.status === "rejected");
            if (failed && failed.status === "rejected") throw failed.reason;
          }) },
    ];
    // Every minute: a group's zikr that plays by itself at its time starts, and a
    // session whose recordings or videos have all played ends (owner 2026-11-17).
    jobs.push({ name: "group-autoplay", run: autoplayDue(env) }, { name: "playback-end", run: endFinishedPlayback(env) });
    if (minute % 5 === 0) jobs.push(
      // Copies finished room recordings into our storage and the group's recordings.
      { name: "room-recordings", run: collectRoomRecordings(env) },
    );
    if (minute % 15 === 0) jobs.push(
      { name: "website", run: refreshWebsiteCatalog(env) }
    );
    const results = await Promise.allSettled(jobs.map(job => job.run));
    const attemptedAt = new Date().toISOString();
    for (let index = 0; index < jobs.length; index += 1) {
      const job = jobs[index]; const result = results[index];
      if (!job || !result) continue;
      if (result.status === "fulfilled") {
        await env.DB.prepare(`INSERT INTO source_health(source,status,last_success_at,last_attempt_at,consecutive_failures,last_error)
          VALUES(?,'healthy',?,?,0,NULL) ON CONFLICT(source) DO UPDATE SET status='healthy',last_success_at=excluded.last_success_at,last_attempt_at=excluded.last_attempt_at,consecutive_failures=0,last_error=NULL`)
          .bind(job.name, attemptedAt, attemptedAt).run();
      } else {
        const message = result.reason instanceof Error ? result.reason.message : String(result.reason);
        await env.DB.prepare(`INSERT INTO source_health(source,status,last_attempt_at,consecutive_failures,last_error)
          VALUES(?,'degraded',?,1,?) ON CONFLICT(source) DO UPDATE SET status='degraded',last_attempt_at=excluded.last_attempt_at,consecutive_failures=source_health.consecutive_failures+1,last_error=excluded.last_error`)
          .bind(job.name, attemptedAt, message.slice(0, 500)).run();
        console.error(`${job.name} refresh failed: ${message}`);
      }
    }
    await env.DB.prepare("DELETE FROM diagnostics WHERE expires_at < ?").bind(new Date().toISOString()).run();
    await env.DB.prepare("DELETE FROM rate_limits WHERE window_start < ?").bind(new Date(Date.now() - 2 * 86_400_000).toISOString()).run();
    // The Silsila's lectures (pw/MEDIA_FEED_CONTRACT.md), last: everything else of this minute is done and
    // recorded, so a slow answer from the site can hold up nothing above; and in a minute of the quarter
    // hour when no other reader runs. It reads the site only when a reading is due (at most once in six
    // hours), and keeps what it did in content_settings, not in source_health: a site that does not
    // answer is not the platform being unwell.
    if (minute % 15 === 7) await gatherLecturesIfDue(env);
    // The Silsila's programmes (pw/PROGRAMMES_FEED_CONTRACT.md), in the same way and in a minute of its own.
    if (minute % 15 === 12) await gatherProgrammesIfDue(env);
  }
} satisfies ExportedHandler<Env>;

export { route };
