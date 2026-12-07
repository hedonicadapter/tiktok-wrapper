# ScrollGate

Classification: Internal

iOS wrapper around tiktok.com. Counts videos swiped; every N videos a native full-screen
*interrupt* blocks the feed until you deal with it (quiz, flashcard, prompt, read, timer, web).
Content comes from pluggable packs in the Files app. See `plan.md` for design and build order.

## Build

```sh
brew install xcodegen          # or: nix develop   (flake.nix provides xcodegen + xcodes)
# No Xcode yet?  xcodes install --latest   (downloads from Apple, bypasses the App Store)
xcodegen generate
open ScrollGate.xcodeproj
```

Set your team under Signing & Capabilities, run on a device (iOS 17+). Simulator works for
the overlay but TikTok's mobile site behaves differently there; test the feed on hardware.

A small `count/interval` badge sits top-right (config `debug`, default true). Tap it for pack
list, load errors, "Arm now" and "Reload packs".

## Install on a phone without Xcode

CI builds an unsigned IPA on every push and publishes it to the rolling `latest` release
together with an AltStore/SideStore source feed:

```
https://github.com/hedonicadapter/tiktok-wrapper/releases/download/latest/altstore.json
```

Add that URL as a source in AltStore or SideStore once. Every later build shows up as an
Update. The store signs the IPA with your own (free) Apple ID; apps re-sign every 7 days.
Sideloadly works too: download `ScrollGate.ipa` from the release and drag it in.

## Files app layout (`On My iPhone/ScrollGate/`)

```
config.json              interval, hardMode, pack weights, quietHours
hide-selectors.json      {"hide": [css selectors to hide], "click": [nag buttons to auto-tap]}
packs/<id>/manifest.json
packs/<id>/items.json
```

Edits take effect when the app returns to foreground (or tap "Reload packs" in Debug).

### manifest.json

```json
{
  "id": "korkort",
  "title": "Körkortsteori",
  "kind": "quiz",                 // quiz | flashcard | prompt | read | timer | web
  "items": "items.json",          // optional, default items.json
  "strategy": "mastery",          // mastery | sequential | random | spaced  (weighted-wrong = mastery)
  "masteryStreak": 3,             // mastery: right answers in a row that retire a question
  "unlock": "correct",            // correct | any-answer | done | page (bridged web only)
  "bridge": false                 // web only: page owns swipes, see "Bridged web pages"
}
```

### items.json shapes

| kind | item |
|---|---|
| quiz | `{"id"?, "q", "answers": [...], "correct": 0, "explain"?, "image"?: "signs/B2.png"}` |
| flashcard | `{"front", "back"}` |
| prompt | `{"text", "minChars": 40}` |
| read | `{"markdown", "minSeconds": 20}` or `{"file": "x.md", "minSeconds": 20}` |
| timer | `{"label", "seconds": 30}` |
| web | `{"url", "unlockAfterSeconds": 60}`; `url` without a scheme (e.g. `index.html`) is a page in the pack folder |

A single object instead of an array is accepted (pack of one).

### config.json

```json
{
  "interval": 5,
  "hardMode": false,
  "packs": { "drivers-ed": 3, "stretch": 1, "blank-prompt": 1 },
  "quietHours": ["23:00", "07:00"]
}
```

- `packs`: weight per pack id. 0 parks it. Packs not listed get weight 1, so a pack dropped into
  Files fires without editing config. The badge panel shows each pack's effective weight (`w3`).
- `hardMode`: forces `unlock: correct` on quiz/flashcard packs and removes the Skip button.
  Without hard mode, Skip appears after 30 s.
- `quietHours`: no interrupts between these times; counter resets instead.
- `debug`: show the `count/interval` badge top-right (tap for packs, errors, Arm now). Default true.
- `desktopSite`: load tiktok.com's desktop layout (default **true**). Mobile web caps you at about
  two swipes and then redirects to the App Store. On the desktop layout a swipe that doesn't move
  the feed presses TikTok's own next/previous button. Set false to try mobile web. Next launch.
- `desktopWidth`: CSS width the desktop layout is pinned to before WebKit scales it to fit (default 560,
  min 480). Lower = bigger text; below ~500 TikTok's right-hand buttons fall off-screen.

Off the feed (profiles, single videos) a native **Back** pill appears at the top. TikTok Studio
and upload pages are blocked: they reject this browser and have no way back.

Tap the badge → **Copy log** to copy URL, packs, nag dismissals and blocked app hand-offs.

## How an interrupt appears

The interrupt is a *feed card*, not a modal. After video N is counted, the next swipe up
drags the card in from the bottom exactly like the next video would. TikTok never sees that
swipe. Once the unlock rule is met the card shows "Swipe to continue"; swiping it
away upward scrolls the feed one video (`__tq.next()`) and resumes playback; downward returns
to the video before the card. Pulling an *unanswered* card down goes back to the video too, but
the card stays queued and comes back on the next swipe up: postpone, not skip. While it waits,
swiping down goes to earlier videos. Answering
right, or a timer/read/web countdown ending, completes the card in place; there is no Continue
button. The write-a-sentence prompt keeps its Done button.

The count works like a position in the feed. Swiping back from video N lowers it (5/5 → 4/5)
and the card waits at its spot; swiping forward to video N again brings it back to 5/5, and the
next swipe brings the card in. Only videos you haven't seen before add to the count.

If the app is killed with a card pending, it comes back on relaunch already on screen.

## Mastery (default for quiz and flashcard packs)

Counted in that pack's own interrupts:

- **Wrong** → comes back after 2 other questions from the pack, and its streak resets.
- **Right** → comes back after 4, then 12, then 36 questions.
- **Right on first sight** → treated as known: one more right answer later retires it.
- **`masteryStreak` right in a row** (default 3) → retired, never shown again.
- Overdue *wrong* questions come first. Other due reviews alternate turn by turn with unseen
  questions, so new ones keep coming. Never the same question twice in a row. A pack with
  everything retired steps aside for the other packs. The badge panel shows `retired/total`.

## Unlock rules

- `correct` — quiz: wrong answer shows explanation, then "Try again". flashcard: "Didn't know"
  re-hides the card; you must then self-grade "Knew it".
- `any-answer` — any pick dismisses (still recorded right/wrong).
- `done` — prompt reaches minChars / read, timer, web timer reaches zero.
- `page` — bridged web pack only: the page calls `ScrollGate.complete()`. No timer.

## Bridged web pages

With `"bridge": true` on a `web` pack, the page swipes through its own items and the card
moves only when the page hands a swipe over at its first or last item. To the user, the page's
items sit in the TikTok feed like extra videos.

- Swipe down on the page's first item → back to the TikTok video. An unanswered card is
  postponed, as with any card.
- Swipe up on the last item → next TikTok video, once the card is unlocked.
- The card is edge to edge: no title bar. Skip (not in hard mode) floats top-left after 30 s.
- The page's own touches keep working after unlock. The app's "Swipe to continue" pill shows
  once the page reports it's on its last item.

The app injects `window.ScrollGate` before the page's scripts run:

| call | when |
|---|---|
| `ScrollGate.state(index, count)` | after load and every item change |
| `ScrollGate.edgeDrag(dy)` | while the finger is past an edge; CSS px, positive = down |
| `ScrollGate.edgeRelease(dy, vy)` | finger lifted; `vy` in px/s |
| `ScrollGate.complete(result?)` | unlock the card (`unlock: "page"`); result `done` (default), `correct` or `wrong` |
| `ScrollGate.unlocked` | true once the card is unlocked; a `scrollgate` event fires on `window` when it changes |

The card follows `edgeDrag` and leaves after a pull of 20% of the screen or a flick over 900 px/s.
Up-drags are ignored until the card is unlocked, so the page should rubber-band its last item
instead of calling `edgeDrag` while `ScrollGate.unlocked` is false. Use a
`width=device-width` viewport so CSS px equal points.

Only the item URL's origin, in the main frame, can send messages. Links to other sites still
open but can't move or unlock the card. Pages can be hosted anywhere (`"url": "https://…"`)
or shipped in the pack folder (`"url": "index.html"`, assets next to it).

`examples/bridge-feed/` is a working pack: four slides, the last one a question that unlocks
the card. Copy the folder into Files → ScrollGate → packs. Its `index.html` is the reference
for the gesture hand-off, and it also runs in a desktop browser (messages go to the console).
A page with `"bridge": true` that never calls `edgeRelease` leaves the card stuck after unlock.

Pending interrupts are persisted: killing and relaunching the app brings the same interrupt back.

## Importing a bigger question bank

Two community-written Swedish B-licence banks exist on GitHub. Neither carries a license, so
the importer builds packs on your machine instead of this repo shipping their questions:

```sh
node tools/import-pack.js friberg   ./packs-out      # 726 q, 3 options, 81 with sign/situation images
node tools/import-pack.js lemonsad  ./packs-out      # ~200 q, 4 options, sv explanations
```

It clones the source repo into a temp dir (or pass a local path as third argument), parses the
data files without executing them, and writes `packs-out/<id>/manifest.json`, `items.json` and
images. Drop the folder into Files → ScrollGate → packs, then give it a weight in `config.json`.

## Probing tiktok.com without a device

`tools/probe.js` loads tiktok.com in headless Chromium with iPhone emulation, injects
`feed-observer.js`, and reports hide-list hits, touch-scroll, `__tq.next()` and counting.
Logged out from a datacenter IP TikTok serves "Page not available" for the For You feed, so
the probe uses a single video page; log in with a persistent profile for the real feed.

```sh
npm i playwright && npx playwright install chromium
node tools/probe.js https://www.tiktok.com/@tiktok/video/7106594312292453675
```

## Day 1 troubleshooting

- App-nag overlay blocks the feed: Safari on Mac → Develop → your iPhone → inspect, find its
  `data-e2e` or stable attribute, add to `hide-selectors.json`. Avoid hashed class names.
- Login loops: log in via Safari on the Mac, copy cookies with `WKHTTPCookieStore.setCookie`,
  or try `preferredContentMode = .desktop` on the web view's `defaultWebpagePreferences`.

## Distribution

Not App Store. Free Apple ID (7-day resign), AltStore/SideStore (auto-resign), or paid dev account.
