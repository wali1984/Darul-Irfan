# Private regional groups

## The app's Phase 1 and the full app (December 2026)

Not the "Phase 1 community features" below, which is the groups' own first stage. This is how one build of the
app shows two faces (`DarulIrfanApp/App/AppPhase.swift`; on the server `Server/src/appAccess.ts`).

- **Phase 1, for everyone.** The fifth tab is named More and does not show My Halqahs. Nothing is taken out of
  the app: Our Sheikh's public stage, the Zikr tab, Settings, Halqah notifications and the account are where
  they were. Since the owner's list of 2026-12-08 the fifth tab is Settings and the account, in both faces: the
  person's own practice (Self-accountability, My Day, Private notes and the Fasting record), which Phase 1 first
  listed there, is opened from Today (the My Day orb, All tools) and from search, and the Silsila pages are in
  Discover › Silsila.
- **The full app, for the accounts the admins chose.** `GET /v1/members/me` says `fullApp: true` for the app's
  admins and for the people on the Markaz console's list (People, "The full app"). Such an account finds the
  switch "The full app" as the last row of Settings and on the Admin sign-in page. It starts off, the app never
  turns it on for the person, and signing out forgets it. Nobody else is shown the switch.
- **The way in.** More > Settings > About Darul Irfan App > Admin sign-in (`AdminAccessView`): Sign in with
  Apple or an invitation code, the same account and the same sign-in My Halqahs uses. About Darul Irfan App is
  the first row of Settings; until 2026-12-08 it was "About Darul Irfan", among the Silsila's rows.
- **The Halqah section's admins** (owner, 2026-12-09). The Super admin and the Halqahs' Administrators and
  Admins (by the account's role, or `canManage` in a Halqah of its list) keep the whole Halqah section in
  Phase 1: once signed in on the Admin sign-in page, they find the Full Halqah section button under "Signed in
  as" (`AppPhase.isHalqahAdmin`, `AdminAccessView.offersHalqahSection`). Since 21:05 that day it is nowhere
  else: not on More, for anyone, and an account offered the full app is not shown it for that. Signing out,
  deleting the account or a refused session takes it away at once, and the Full Halqah section page closes by
  itself (`FullHalqahSectionView.staysOpen`).
- **Signing out an account the Our Sheikh visitor sign-in made asks first.** Such an account has no other way
  to sign in, so once signed out nobody can open it again. Every Sign out it can reach (the Admin sign-in page,
  the account section of More, of the Halqah tab and of the Full Halqah section) asks "Sign out of this
  account?" with Sign out and Cancel (`GroupsModel.requestSignOut`, `View.signOutQuestion(for:)`). The phone
  decides from what it already knows, so the question is asked even before the account's profile has answered,
  or when the page could not read it: the profile's answer, the phone's own record that its visitor sign-in
  admitted this member as a guest (`SheikhVisitorStore.admittedGuestMemberID`, read without creating
  anything), or the profile's last answer kept on the phone for this member (`AppPhase.visitorMemberID`,
  forgotten on signing out). An account signed in with Apple has none of them and signs out with no question.
- **Links.** A link or a notice that names a Halqah opens it in the full app. In Phase 1 Our Sheikh's goes to
  the live stage on the Zikr tab, an admin of the Halqah section's opens the Halqah as in the full app, and any
  other lands on the More tab (`PhaseOneRoutes`). The phone learns who is an admin when the app opens or comes
  back to the front (`AppPhase.refresh` reads the groups list beside the profile), so a link that opened the app
  before that, and landed on More, opens its Halqah once the phone knows (`PhaseOneRoutes.awaitedGroup`): only
  for the account that was signed in when the link came, and never once any account has signed out since, so a
  member's link does not open for the next admin to sign in (`AppPhase.signOuts`). A
  Halqah a link opened in Phase 1 closes by itself once the phone no longer holds an admin of the Halqah section
  (signed out, the account deleted, a refused session, nobody signed in, or the groups list says the account
  runs nothing), and so does one the full app opened when signing out takes the full app away
  (`PhaseOneRoutes.keepsLinkedGroup`). Search
  leaves the private groups' page out of Phase 1, and "Halqah Zikr live now" on the Zikr tab lists Our Sheikh's
  alone.
- **The Zikr tab opens on the ayah alone** (owner, 2026-12-08: "Under Zikr tab i still see Quran, Hadith,
  aqwal-e-sheikh tabs on top which needs to be removed and only show ayat and translation"). In Phase 1 the head
  panel is Qur'an 7:205, its Akram-ut-Tarajum translation in the reading language and its reference: no Hadith
  face, no Aqwal-e-Sheikh face, so no labels over it and nothing to swipe to
  (`ZikrPoolPanelModel`, `zikrPageFaces(ayahAlone:)`). The full app has the three faces as before, from pool
  `zikr`.
- **The recorded Zikr is for the admins** (owner, 2026-12-08: "general public shouldnt have access to recorded
  zikr Youtube (both in Zikr page and Discover"). The channel's recordings of the daily online Zikr (a video
  whose title holds "online zikr", `PhaseOneRoutes.isRecordedZikr`) are listed in the full app as before: the
  "Recorded zikr" fold under Join on the Our Sheikh card, and Discover's Updates. Phase 1 has no fold, does not
  read the recordings for it, leaves them out of Updates (reading on past pages of nothing else), and a link to
  one opens nothing, as a link to an update that is gone. Discover's Bayans never listed them. The live Zikr
  itself is joined by everyone on the Zikr tab's stage, as before.
- **Self-accountability** is the Silsila's form as a list the person taps (`SelfAccountability`,
  `SelfAccountabilityView`): seven practices, a mark a day, a month's calendar and count. The person may switch a
  practice off and add their own. The marks are in My Day's file on the phone and are never sent.
- **Tests.** A UI-test launch (any `--uitesting` argument) shows Phase 1 whatever the simulator holds;
  `--uitesting-full-app` gives the full app, `--uitesting-full-app-offered` an offered account with the
  switch off, and `--uitesting-halqah-admin` an admin of the Halqah section, signed in on the Admin sign-in
  page by a server that answers on the phone (`HalqahAdminFixture`, DEBUG builds only).
  `ios-screens DI_SCREENSHOTS=phase1` takes the pictures.

## Phase 1 community features (2026-10-27)

- **Roles.** `member` reads and joins; `admin` also posts, approves drafts and
  runs zikr and meetings in its own groups; `superadmin` does so in every
  group. Granted by an invitation code minted with a role (admin page), or set
  with `PUT /admin/api/members/{id}/role`. A second code redeemed while signed
  in adds to the same account.
- **Feeds into groups.** Messages forwarded to the WhatsApp Business number
  (+1 929 240 5561) from an allowed sender become drafts in a group: a
  `#usa` / `#canada` / `#darulirfan` tag at the start decides, otherwise the
  sender's mapped group (`PUT /admin/api/whatsapp/senders/{number}`), otherwise
  the public feed's drafts as before. **Pictures** (with or without a caption)
  are fetched from Meta, kept in R2 and shown by signed, expiring link; text
  works as before. Admins approve drafts in the app or on the admin page. Any
  public feed item can be sent into a group:
  `POST /admin/api/groups/{group}/share/{feedItemID}`.
- **Community zikr.** Each group keeps its own zikr times (clock time in the
  admin's zone, or after Isha / Tahajjud at Dar-ul-Irfan), shown in each
  member's own time with reminders. An admin starts it live from the app: a
  live video, a room to join together, or both.
- **Meetings.** In-app audio/video rooms (Cloudflare RealtimeKit), scheduled
  ahead; members can join from ten minutes before.
- **Notifications** go to that group's members only (`member_devices`).

### Setup (once, in `Server/`)

1. `npx wrangler login`
2. `npx wrangler r2 bucket create darul-irfan-media`
3. Secrets (`npx wrangler secret put NAME`): `MEDIA_URL_SECRET` (any long
   random string); `WHATSAPP_ACCESS_TOKEN`, `WHATSAPP_APP_SECRET`,
   `WHATSAPP_VERIFY_TOKEN`, `WHATSAPP_ALLOWED_SENDERS` (the admins' own
   numbers, comma separated), `WHATSAPP_CHANNEL_URL`; for meetings
   `REALTIME_ACCOUNT_ID`, `REALTIME_APP_ID`, `REALTIME_API_TOKEN`.
4. In the RealtimeKit app, create presets `group_call_host` (moderator) and
   `group_call_participant` (joins muted).
5. `npm run db:migrate:remote`, then `npm run deploy`.
6. Cloudflare Access: allow wajidali1984@hotmail.com on the `/admin`
   application (`SUPER_ADMIN_EMAILS` grants every staff role once Access lets
   the address through).
7. Meta: point the WhatsApp Business number's webhook at
   `https://<worker>/v1/whatsapp` with the verify token, subscribed to
   `messages`.
8. On the admin page, mint a code with role **Super admin** and redeem it in
   the app.

---


Members-only spaces for the silsila: Darul Irfan, United States and Canada.
Administrators publish; members read. Added 2026-10-26.

## What it is, and what it deliberately is not

- **Three isolated groups.** A post belongs to exactly one group. Reading it
  requires a membership row for that group.
- **Announcements and recorded zikr only.** Members cannot post. Nothing a
  member writes is ever shown to another member, which is why Apple's
  user-generated-content obligations (guideline 1.2: filtering, reporting,
  blocking) do not apply to member-to-member content here.
- **Meetings are a link, not a call.** Each group carries an admin-managed join
  URL for whatever the silsila already uses — Paltalk, Zoom, Jitsi. The app
  does not host conferencing, and nothing in this feature runs a media server.
- **Not public.** None of it is reachable from `/v1/feed`, and every route
  below the session exchange requires a member bearer token.

## The two isolation rules

Both are covered by tests in `Server/test/members.test.ts`.

1. **Signing in grants nothing.** A new member belongs to no group until an
   administrator adds them, so an uninvited sign-in sees an empty list. A
   reviewer who signs in will correctly see no groups; that is the expected
   state, not a broken screen.
2. **A group you are not in is indistinguishable from a group that does not
   exist.** Both answer 404 with the same body. One region therefore cannot
   discover that another region's group exists, let alone read it. The group
   catalogue is private too: `/v1/groups` returns only the caller's own.

## How a member joins

**An invitation code, not a platform sign-in.** Sign in with Apple needs the
`com.apple.developer.applesignin` entitlement, and under manual signing the
distribution profile must already carry it, which it cannot until the capability
is enabled on the App ID. That is what failed `ios-testflight` build 47 and kept
the whole feature switched off. A code needs nothing from Apple, behaves
identically on Android, HarmonyOS and the web, and keeps admission an
administrator's decision rather than a platform's.

1. An admin mints a single-use code for one group and gives it to the person.
2. The member opens **More → Private groups**, types the code and taps Join.
3. They are in that group immediately: redeeming *is* admission, because an
   administrator already decided it by issuing the code.

Properties worth preserving:

- **The code is never stored**, only its SHA-256. A leaked database cannot admit
  anyone.
- **Single use**, claimed by a conditional `UPDATE ... WHERE redeemed_at IS NULL`,
  so two simultaneous redemptions cannot both succeed and a forwarded code
  cannot admit a second person.
- **Expires**, 30 days by default.
- **One refusal message** for a wrong, used or expired code, on the server and
  in the app. Anything finer turns the endpoint into an oracle for guessing.
- The alphabet omits characters people confuse `0`/`O`, `1`/`I`/`L`, `8`/`B`,
  because these are read aloud and typed by hand.
- Redeeming is rate limited harder than the session exchange, since it takes a
  secret that could otherwise be guessed.

**Sign in with Apple is on as well (2026-10-27).** The capability was enabled
on the App ID through the App Store Connect API, the entitlement restored in
`project.yml`, and `MemberGroupsFeature.appleSignInAvailable` set to `true`.
The name and email scopes are requested: a member whose Apple email is listed
in `SUPER_ADMIN_EMAILS` (wajidali1984@hotmail.com, wajidmahmood@hotmail.com) is
super admin in the app with no code at all. Choose **Share My Email** when
Apple asks; a relay address cannot be recognised. Anyone else who signs in
sees nothing until an admin adds them or they redeem a code.

## Administration

All admin routes sit behind Cloudflare Access and need the editor role, exactly
like the rest of `/admin`. Every write is recorded in the immutable audit log.

| Call | Does |
|---|---|
| `GET /admin/api/groups` | groups and every membership |
| `GET /admin/api/groups/pending` | signed-in members who are in no group yet — the queue to work through |
| `PUT /admin/api/groups/{group}` | set the meeting link, note, active state |
| `PUT /admin/api/groups/{group}/members/{member}` | `{"member": true}` grants, `{"member": false}` revokes |
| `PUT /admin/api/groups/{group}/posts/{post}` | publish or edit a post |
| `POST /admin/api/groups/{group}/invites` | mint a single-use code; returns it **once** |

Publishing a recorded zikr:

```json
PUT /admin/api/groups/usa/posts/zikr-2026-10-26
{ "kind": "zikr", "title": "Friday zikr", "youtubeVideoID": "dQw4w9WgXcQ" }
```

`kind: "zikr"` requires a valid 11-character YouTube id and is refused without
one, so a zikr post can never render as an empty player. An announcement takes
`title`, optional `body` and an optional `linkURL`.

Minting a code, with an optional note for your own records:

```json
POST /admin/api/groups/usa/invites
{ "label": "Br. Imran, Houston", "expiresInDays": 30 }
-> { "ok": true, "groupID": "usa", "code": "KMQ7R-TDVHX", "expiresInDays": 30 }
```

The code appears in that response and nowhere else: not in the audit log, which
records only that one was issued, and not in the database, which holds the hash.
If it is lost before it reaches the member, mint another and let the first
expire.

Revoking membership takes effect on the member's next request; it does not need
their device to cooperate.

## Reporting content

`POST /v1/groups/{id}/reports` (any member of that Halqah; 30 an hour per
address):

```json
{ "requestID": "<UUID, kept across retries>", "targetKind": "post",
  "targetID": "<the item's id>", "reason": "inappropriate", "details": "<optional, up to 2000>" }
```

`targetKind`: `group` | `post` | `participant` | `chat` | `stage-chat` | `dua`.
`reason`: `harassment` | `inappropriate` | `privacy` | `spam` | `other`.
`201 { "ok": true, "id": "<report id>" }`; the same `requestID` sent again
answers the same, and with different contents `409`. `400` for anything else
in the body, `404` for a Halqah the member is not in. Reports go to the
Markaz's officers (`Docs/MARKAZ_ANALYTICS_API.md`, "Content reports") and are
removed with the reporter's account.

## Live sessions: controls name their session

An admin's screen can be showing a session that has since ended or been
replaced (another admin, the relay starting the Zikr). So that a late tap never
lands on the wrong session:

- `POST /v1/groups/{id}/live` and `POST /v1/groups/{id}/control` take an
  optional `"sessionID"`: the `sessionID` the screen last read. When it is not
  the live session, nothing changes and the answer is
  `409 { "error": "The live session changed. Refresh and try again.", "code": "session_changed" }`.
- Without `sessionID` they work as before: End ends whatever is live, Start
  replaces it. The same `409` is still given when the session changes while
  the request is being carried out (a start that had to open a room first, two
  admins moving the playback clock at once): read the Halqah again.
- `state` must be `"live"` or `"offline"`, and `room`, `record`, `recorded`,
  `test` true or false; anything else is `400`, never read as End.
- A JSON body on `/v1/members/*` and `/v1/groups/*` is an object. `null`, a
  list, a bare value or text that is not JSON is `400 {"error":"Invalid JSON"}`;
  no body at all still reads as `{}`.
- In a Test Zikr only the Halqah's admins are counted by
  `POST /v1/groups/{id}/presence`; a member gets the `409` of "nothing live".

The relay's routes (`/v1/service/groups/{id}/live`, `/zikr-cues`) are unchanged:
they answer `409 {"error":"stale session"}` for a session that is no longer the
live one, and `400` for a `test` that is not true or false.

## Community terms

Not required. Sign-in, invitations, joining Our Sheikh, the websites' visitor
join and every member write are answered without an age declaration, and no
route answers `community_consent_required`. `POST /v1/members/community-consent`
only records a declaration a client chooses to send
(`Docs/DESKTOP_SIGN_IN_API.md`).

## Deleting an account

`DELETE /v1/members/me` -> `204`, in one transaction: the member, their
sessions (phones and computers), memberships, device links, profile,
attendance, stage chat, dua requests, reports they sent, stages and stage
announcements they made, invitations they redeemed and unclaimed invitations to
their verified email. Posts, meetings, recordings and past sessions stay with
the Halqah, with the member's name taken off them (`deleted-account` or empty).
The audit log is immutable and keeps its rows: they name a member by id, and
a staff member's own actions on the admin page by the address they were made
with. If any step fails nothing is removed. Deleting twice is `204` then `401`.

## Deploying it

1. Apply the migrations: `npm run db:migrate:remote` in `Server/`. `0003`
   creates the group tables and seeds the three groups; `0004` creates the
   invite store. `0023_community_safety.sql` (reports, the terms record) only
   adds two tables and an index, and applies cleanly to a database that already
   has `0024`. It must be applied **before** the Worker that uses it is
   deployed: account deletion and the report routes fail without its tables.
2. No secrets are needed for invitations. `APPLE_CLIENT_ID` matters only if
   Sign in with Apple is turned on later, and defaults to `APNS_TOPIC`, which
   is already the bundle id.
3. **Nothing in the Apple Developer portal is required for the invitation
   path.** That is the point of it: the capability that blocked build 47 is not
   on this route at all.

## Privacy consequences

The app now has accounts, which it did not before. Both files were updated and
must change together:

- `PrivacyInfo.xcprivacy` declares **User ID** and **Name** as collected and
  **linked** to identity, for App Functionality, not tracking. These are the
  app's only linked data; everything else stays unlinked.
- `Docs/PRIVACY.md` records the same, and that in-app account deletion is
  mandatory under 5.1.1(v). "Delete my account" is on the groups screen and
  removes the sign-in, the session and every membership in one call.

The member's bearer token lives in the keychain, not user defaults, because it
is a credential; it is device-only and never synced.

## What is not built

- **No member-to-member messaging**, by decision. Adding it would pull in the
  whole moderation obligation: filtering, reporting, blocking, and a contact
  address, all of which must exist in the product before review.
- **No push notification** when a group is posted to. The topics
  (`liveZikr`, `broadcasts`, `announcements`, `events`) are global, so a
  group-scoped push needs per-member addressing rather than a topic. Worth
  doing next if members ask for it.
- **No HarmonyOS, Android or Web client.** The backend is shared and the
  contract is `/v1/groups` and `/v1/groups/{id}/posts`; see
  `Docs/ANDROID_NEXT.md`.
