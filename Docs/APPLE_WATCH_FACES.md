# Apple Watch: the Darul Irfan dial, the Zikr page and Apple's faces

This page says what Apple allows an app to do on a watch face, what Darul Irfan does with it, and the
steps that only a person with a real Apple Watch can do. It applies to the iPhone app and its Watch app.
It does not apply to Android, Windows or the Mac app.

## What was asked (8 December 2026)

- The app's emblem, the time, the prayer and the Zikr as an Apple Watch face, animated the way the emblem
  is animated in the app, in Apple's Face Gallery, appearing there when the app is installed.
- The emblem in the centre, filling the dial up to the minute marks; the clock, weather, UV, activity,
  prayer and Zikr round it, not on top of it.
- While the Zikr is playing, our stage shows on the watch by itself, and moves to the next session when
  the Zikr ends.
- On Apple Watch Ultra, something important from the app may take the place of UV and Activity.

## What Apple allows

| Wish | Allowed? | Where this is written |
| --- | --- | --- |
| A watch face made by an app | No. Every face is Apple's. | watchOS has no face API; ClockKit has only `CLKWatchFaceLibrary` |
| A face that appears in the Face Gallery when the app is installed | No. An app's complications appear in the list of complications, not as a face. | Human Interface Guidelines, "Watch faces" |
| Offering one of Apple's faces, already set up, from inside the iPhone app | Yes: a `.watchface` file in the app, added by the person's own tap. | `CLKWatchFaceLibrary.addWatchFace(at:completionHandler:)` (ClockKit, iOS 14+) |
| Our content on Apple's faces | Yes, as complications in four shapes: corner, circular, rectangular, inline. | WidgetKit `WidgetFamily.accessoryCorner / accessoryCircular / accessoryRectangular / accessoryInline` |
| A moving emblem on Apple's faces | No. A complication is a still picture that changes on a timeline. | WidgetKit timelines; no animation in accessory families |
| A moving emblem on the watch | Yes, inside our own Watch app. | SwiftUI on watchOS |
| Our own app staying on the wrist like a face | Partly: the person chooses it in the watch's Settings (General, Return to Clock). | watchOS Settings |
| The stage showing by itself during the Zikr | Not by an app's own decision. The ways Apple gives are: the Smart Stack putting a card forward at a relevant time; the watch opening the app of the sound playing on the iPhone; a notification the person taps. | `RelevanceConfiguration` and `RelevantContext.date` (watchOS 26), `TimelineEntryRelevance`, `WKApplicationDelegate.handleRemoteNowPlayingActivity()` |

Checked against the SDK of Xcode 27.2 (watchOS 27.2) in December 2026. Reports on Apple's developer
forums say the `.watchface` import failed on watchOS 26; whether it works on the watch's present system
is known only after a try on a real watch (see "Not yet tried on a real watch").

## What Darul Irfan does

### 1. The Darul Irfan dial (Watch app, first screen)

`WatchApp/WatchSignatureFace.swift`. The closest thing to the face that was asked for, and the only place
on the watch where the emblem may move.

- The seal fills the dial up to the minute marks. Its star turns once in 40 seconds, the rim arc turns the
  other way once in 20 seconds, and the glow breathes every 5.2 seconds: the same movement as in the app.
- The hour and minute hands begin outside the medallion and never cross the Names at its centre. The
  seconds are a point of light on the rim.
- A gold arc on the rim runs from now to the prayer the dial is counting to, with a mark at its time.
- Four corners, outside the dial: the weekday and day, today's prayers (marked of five), the prayer and
  its time (tap: prayer times), the Zikr (tap: the Zikr page).
- Reduce Motion: the seal is still. Wrist down (Always On): dimmed, no glow, no arc, no seconds.
- The prayer shown follows the app's one rule, `Core/Shared/PrayerFocus.swift`.

Weather, UV and Activity are not in this dial: they are Apple's own complications and exist only on
Apple's faces. They are kept in the set-ups below.

### 2. The Zikr page (Watch app)

`WatchApp/WatchZikrStage.swift`, rules in `Core/Shared/WatchFace.swift`.

- The watch says "Live" only on the iPhone's own fresh word (not older than 180 seconds), never from the
  timetable alone. The iPhone sends that word while it is open and a watch with the app is paired
  (`Services/WatchLiveZikrFeed.swift`; it asks the same public question the iPhone's own Zikr card asks).
- While live: the living seal, "Live Zikr", "Our Sheikh", the stage, and "Sound" (Apple's Now Playing
  controls for the iPhone's sound).
- When the Zikr ends: "The Zikr has ended" and the next session with its countdown, at once.
- At a scheduled time without the iPhone's word: "The zikr time has begun" and how to join on the iPhone.
- The sound itself stays on the iPhone. The watch does not play the Zikr.

### 3. Complications for Apple's faces

`WatchWidgets/`. Seven complications, each in all four shapes, in English and Urdu:

| Complication | What it shows |
| --- | --- |
| Next Prayer | the prayer and its time |
| Prayer Countdown | time left to the prayer |
| Silsila Seal | the seal, still |
| Next Zikr | the next session; "Live" on the iPhone's word |
| Prayer and Zikr (new) | the seal in the middle, the prayer on one side, the Zikr on the other |
| Hijri Date (new) | the Hijri date as the app counts it |
| Today's Prayers (new) | the day's five prayers and how many are marked |

"Zikr Time" (new, watchOS 26 and later) is a Smart Stack card: the watch may bring it forward by itself
around each session. Tapping it opens the Zikr page. Every complication also tells the Smart Stack when
it matters most (live Zikr first, then a session about to begin, then the prayer).

### 4. Apple's faces, set up for Darul Irfan (iPhone app)

Settings, Widgets, "Apple Watch faces" (`Features/Watch/WatchFaceGallery.swift`). The page shows the dial,
how to set up a face, and these set-ups with every place and what goes in it:

**Modular Ultra** (Apple Watch Ultra only)

| Place | Complication |
| --- | --- |
| Top left | Today's Prayers |
| Top middle | Hijri Date |
| Top right | Next Zikr |
| Middle | Prayer and Zikr |
| Bottom left | Weather (Apple) |
| Bottom middle | Silsila Seal |
| Bottom right | Battery (Apple) |

**Infograph** (every watch)

| Place | Complication |
| --- | --- |
| Top left corner | Weather (Apple) |
| Top right corner | UV Index (Apple) |
| Bottom left corner | Battery (Apple) |
| Bottom right corner | Next Prayer |
| Top circle | Silsila Seal |
| Left circle | Next Zikr |
| Right circle | Activity (Apple) |
| Bottom circle | Hijri Date |

**Photos** (the seal as the whole face; listed in the app only once its file is in the app)

| Place | Complication |
| --- | --- |
| Above the time | Hijri Date |
| Below the time | Prayer and Zikr |

A set-up shows the button "Add Apple Watch Face" only when its file is in the app. Without the file the
page shows the places to fill by hand, and no button.

## Steps for a person with a real Apple Watch Ultra (once)

The face files cannot be made on a computer or a simulator. Apple makes them when a person shares a face
from a real watch. Do this once, after a build with the new complications is on the iPhone and the watch
through TestFlight (a face shared from a development build points at an app other people cannot get).

1. On the iPhone open the **Watch** app, tap **Face Gallery**, choose **Modular Ultra**.
2. Under **Complications**, fill each place as in the Modular Ultra table above. Tap **Add**.
3. In the Watch app, under **My Faces**, tap the new face, then the share button, and **Save to Files**.
   (Or on the watch: touch and hold the face, tap the share button.) If asked, share it without data.
4. Name the file `DarulIrfan-ModularUltra.watchface`.
5. Do the same for **Infograph**: `DarulIrfan-Infograph.watchface`.
6. For **Photos**: save the seal picture
   (`DarulIrfanApp/Resources/Images/Assets.xcassets/BrandEmblem.imageset/emblem-1024.png`) to Photos,
   make a Photos face with that one picture, the time at the bottom, "Hijri Date" above the time and
   "Prayer and Zikr" below it, then share it as `DarulIrfan-Photos.watchface`.
7. Put the three files in `DarulIrfanApp/Resources/WatchFaces/` and commit them. The next build shows
   "Add Apple Watch Face" on each set-up.
8. With that build from TestFlight, tap "Add Apple Watch Face" on each set-up and see that the face
   arrives on the watch with our complications in place. If Apple's import fails, the app says "The face
   was not added" and the places stay listed for setting up by hand; in that case leave the files out.

To keep the dial on the wrist: on the watch open **Settings**, **General**, **Return to Clock**, choose
Darul Irfan and turn on returning to the app.

## Not yet tried on a real watch

A simulator cannot show these. They need one try on a real watch with a TestFlight build:

- the complications in the places of Modular Ultra and Infograph, and the names of those places as the
  Watch app shows them;
- the `.watchface` import (step 8);
- the Zikr Time card coming forward in the Smart Stack by itself;
- the watch opening Darul Irfan by itself while the Zikr is heard on the iPhone (the Zikr's sound may
  not count as "now playing" for the watch);
- a Zikr reminder from the iPhone, tapped on the watch, opening the Zikr page;
- the wording of "Return to Clock" in the watch's Settings.

## Not built

- A Live Activity for the Zikr on the iPhone. From watchOS 11 a Live Activity appears in the watch's
  Smart Stack by itself; it is the surest way Apple gives for "the stage shows up on the watch while the
  Zikr is playing". It is a change to the iPhone app's Zikr stage and was kept out of this change.
- Weather, UV and Activity inside the Darul Irfan dial (they exist only on Apple's faces).
- The Zikr's sound on the watch itself.

## Where the rules are tested

`DarulIrfanTests/WatchFaceTests.swift`: the hands, the gold arc, the seal's movement and its rest states,
the fresh-word rule for "Live", the page's state at each moment (live, early start, quiet iPhone, ended,
earlier end, no schedule), what the iPhone sends and when, the Smart Stack scores, the Hijri date, today's
prayers, the links, the set-ups, the button's rule, and the Urdu of every new sentence.

For pictures of the dial and the Zikr page without waiting for a real session, a debug build reads
`DI_WATCH_FIXTURE` (`next`, `now`, `live`, `ended`, each also with `-ur`) and `DI_WATCH_PAGE` (`stage`,
`prayers`). A release build ignores both.
