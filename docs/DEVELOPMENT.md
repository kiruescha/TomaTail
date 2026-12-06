# Developer notes

How Tomatail is built: tools, packaging, languages and the design of the pets. The code still uses the working name Gecko (the Swift package, module and folder names).

## Build and run

Requirements: macOS 14 or newer, Xcode 15+ (or the Xcode command line tools with Swift 5.9+).

```bash
swift build                      # compile everything
swift test                       # core unit tests (needs full Xcode for XCTest)
swift run Gecko                  # run straight from the terminal
scripts/make-app.sh && open build/Tomatail.app   # proper menu bar app bundle
swift run gecko-preview preview 12           # render PNG previews into ./preview
swift run gecko-preview preview --states     # one close-up contact sheet per behaviour state,
                                             # plus cursor-*.png and window-*.png scenarios
swift run -c release gecko-preview - --bench # cost of painting one frame
swift run -c release gecko-preview preview --spider   # spider close-ups, web build stages, torn web, window web
build/Tomatail.app/Contents/MacOS/Tomatail --selftest 60 --pet spider [--fast-build 8] [--finished-web] [--synthetic-cursor] [--snapshot DIR]
build/Tomatail.app/Contents/MacOS/Tomatail --selftest 20 [--seed N]  # timing/CPU/window report, then quits
build/Tomatail.app/Contents/MacOS/Tomatail --selftest 30 --synthetic-cursor  # same, with a scripted pointer
build/Tomatail.app/Contents/MacOS/Tomatail --selftest 30 --synthetic-windows # same, with a scripted test window
```

Quit from the gecko icon in the menu bar.

## Releases (.dmg)

```bash
brew install create-dmg          # once
scripts/make-dmg.sh              # build/Tomatail.dmg: drag Tomatail onto Applications
GECKO_VERSION=0.2.0 scripts/make-dmg.sh   # with a version number
```

`make-dmg.sh` builds a universal app (Apple Silicon + Intel) and signs it with a
"Developer ID Application" certificate when the keychain has one, else as
`make-app.sh` does. Notarization runs when a Developer ID signed it and
`NOTARY_PROFILE` (or `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`) is set.
Without that the .dmg works, but on first launch macOS asks people to allow it
in System Settings › Privacy & Security › Open Anyway.

**GitHub:** pushing a tag like `v0.2.0` runs `.github/workflows/release.yml`,
which tests, builds `Tomatail.dmg` and attaches it to a **draft** release; publish
the draft to make it public. The permanent download link is
`https://github.com/<owner>/<repo>/releases/latest/download/Tomatail.dmg`.
Signing and notarization in CI turn on when the secrets listed at the top of
the workflow are added; until then the build is ad-hoc signed.

## Updates (Sparkle)

Tomatail updates itself with [Sparkle](https://sparkle-project.org): once a day
it reads the feed, and the menu has **Check for Updates…**. Sparkle asks on the
second launch whether to check automatically; the window and its texts come in
the app's languages.

- **Feed:** `SUFeedURL` is `https://tomatail.app/appcast.xml`. The website
  redirects it (`site/_redirects` on the `website` branch) to
  `https://github.com/kiruescha/TomaTail/releases/latest/download/appcast.xml`,
  the feed attached to the newest *published* release. Drafts stay invisible
  to the app, so publishing the draft is what ships the update.
- **Signing key:** every .dmg is signed with an EdDSA key. The public half is
  `Updates/sparkle-public-key.txt` and goes into Info.plist (`SUPublicEDKey`);
  the app refuses any update not signed with the private half. The private
  half lives in Kirill's login keychain ("Private key for signing Sparkle
  updates") and in the `SPARKLE_PRIVATE_KEY` repository secret. **If it is lost,
  installed copies can never update again**: keep the exported key file in a
  password manager.
- **Tools** (after any `swift build`): `.build/artifacts/sparkle/Sparkle/bin/`
  has `generate_keys` (`-p` prints the public key, `-x file` exports the
  private one) and `sign_update`.
- **CI:** `release.yml` runs `scripts/make-appcast.sh` after building the .dmg.
  It signs the .dmg, checks the key matches the public one in the app, writes
  `build/appcast.xml` and attaches it to the release. A tag build without the
  secret fails on purpose.
- **Versions:** Sparkle compares `CFBundleVersion`, which is the workflow's run
  number, so every release must come from the GitHub workflow (a local
  `make-dmg.sh` build is version 1 and is never offered as an update).
- Builds without `Updates/sparkle-public-key.txt`, `swift run`, demos and
  self-tests have updates off and no menu item.

**Making a release** (from a Mac with the repo):

```bash
cd ~/Projects/Gecko && git fetch origin && git tag v0.2.0 origin/main && git push origin v0.2.0
```

Wait for the Release workflow (~10 min), open the draft on GitHub's Releases
page, write what's new, and press **Publish release**. Installed apps see it on
their next daily check, or at once with Check for Updates….

## App icon

`Icon/AppIcon-1024.png` is the source and `Icon/AppIcon.icns` goes into the app.
The icon is Kirill's chameleon; his original export is kept in
`Icon/source/chameleon-original.png`. It came with its own rounded tile and a
margin, so `scripts/fit-icon.swift` cut the tile out and redrew it on Apple's
grid: 1024 canvas, 824×824 squircle (100 px margin), fully opaque, soft shadow.
Matching Apple's shape keeps macOS 26+ from putting the icon in a grey frame.

```bash
scripts/make-icon.sh --fit ~/Desktop/new.png  # art with its own tile + margin
scripts/make-icon.sh ~/Desktop/ready.png      # already on Apple's grid, as is
scripts/make-app.sh
```

`scripts/make-icon.sh --placeholder` redraws the old gecko placeholder.

## Languages

English, German and Russian. All text the app shows is in one String Catalog,
`Localization/Localizable.xcstrings` (English is the source; open the file in
Xcode for its catalog editor, or edit the JSON).

- **In code:** write English. `Text("…")`, `.help(Text("…"))`, a
  `LocalizedStringResource` parameter, or `String(localized: "…", comment: "…")`
  for plain strings (menu titles, AppKit). `Text(verbatim:)` for text that
  should not be translated. Never build a sentence from a pet's name: German
  articles and Russian endings change with the pet, so each pet gets whole
  sentences in `Sources/Gecko/PetText.swift`.
- **`scripts/sync-strings.sh`** has the Swift compiler list every localizable
  string (as Xcode does on build), merges them into the catalog, and prints
  what each language is missing and what is stale.
- **`scripts/make-app.sh`** compiles the catalog into `<lang>.lproj` folders in
  the app and lists the languages in Info.plist. macOS picks the language from
  your list; System Settings › General › Language & Region › Applications can
  set Gecko to another one. To try one quickly:
  `build/Tomatail.app/Contents/MacOS/Tomatail -AppleLanguages "(de)"`.
- **Adding a language:** add it in Xcode's catalog editor (or add its entries
  to the JSON), translate until `sync-strings.sh` shows nothing missing, and
  rebuild. Plurals use the catalog's plural variations (see "%lld items").

## Architecture

| Module | What it does | Depends on |
|---|---|---|
| `GeckoCore` | Pure Swift, no AppKit. The species-agnostic `Pet` protocol (`Pet/`: `GeckoPet`, and `Spider/SpiderPet`), the web as a Verlet cloth (`Web/`), shared drawing pieces (`PetPaint`). Species-agnostic pointer perception and interest (`Attention/CursorAttention`), windows as layers and which one a pet is on (`Surfaces/DesktopScene`: `DesktopScene`, `SurfaceTracker`), vector math, body proportions (`BodyPlan`), follow-the-leader spine (`Spine`), inertial movement (`Locomotion`), procedural legs (`Gait`: trot or crawl, `LimbIK`), the behaviour state machine (`Behaviour/BehaviourMachine`), the whole creature (`GeckoSimulation`) and the vector drawing of the character (`GeckoPainter` on a `GeckoCanvas` protocol). Unit tested. | – |
| `GeckoRender` | Core Graphics implementation of `GeckoCanvas`, PNG export. | GeckoCore |
| `Gecko` (app) | Overlay windows, display link frame clock, display geometry, pointer sampling (`CursorTracker`), window list polling (`WindowTracker`), menu bar, settings, self-test. | both |
| `gecko-preview` | Renders frames offscreen to PNG for design review. | both |

Data flow per frame: `FrameClock` (CADisplayLink) → `CursorTracker.sample` + `WindowTracker.update` → `GeckoSimulation.step(dt, cursor:, scene:)` → `pose()` + `occluders` → `OverlayController.render` → `GeckoView.draw` → `GeckoPainter`.

### Behaviour and animation

`BehaviourMachine` decides; `GeckoSimulation` moves the body. States: `idle`, `walk`, `run`, `look`, `climb` (crawl gait), `grip` (after every stop), `fall`, `sleep`, `waking`, `curious`. The next state after a rest is a weighted random pick with cooldowns (falls need room below on the same display; naps only follow long rests). Each state sets movement goals (target, cruise speed, gait mode, body-wave gain, turn-on-the-spot heading) and an `Expression`: eye opening and size, pupil size, head scale, toe spread, pad size, breathing rate and depth, tail curl and swing, leg extension, neck range. The simulation damps every one of these toward the targets (head turns use a critically damped spring), so state changes never snap. `GeckoSimulation.force(_:)` enters a state directly (preview tool, tests) and `gaitOverride` forces the crawl gait (for window edges later).

Phase 2 tweaks in Phase 3: the curious head turns are about 1.7× wider (`0.55` rad in `GeckoSimulation.updateAnimation`, was 0.32) with a bigger bob, and the running body wave is drawn about 1.8× stronger (`drawnWave` 3.1 vs the steering `waveGain` 1.7). The extra wave starts at the hips and grows down the tail, so the leg roots swing exactly as before. Steering still uses the old gain, so running paths are unchanged.


### Cursor interaction (Phase 3)

- **Sensing (app):** `CursorTracker` reads `NSEvent.mouseLocation` once per frame. That needs no permission (no event monitors, no Accessibility or Input Monitoring) and is already in the simulation's coordinate space (AppKit global, y up). It computes a lightly smoothed velocity, the time since the pointer last moved, and whether the pointer is on the gecko's display. The windows stay click-through: nothing receives mouse events.
- **Perception and motivation (species-agnostic):** `GeckoCore/Attention/CursorAttention.swift` knows nothing about geckos. It takes an observer position and a size (every distance and speed in its `Tuning` is in body sizes) and produces `alertness`, `gazeTarget`, `interest`/`boredom`, a `drive` (watch / approach / follow), `wantsPounce` and one-shot events (`noticed`, `startled(from:)`, `lostInterest`). Another pet can reuse it with its own behaviour machine and tuning.
  - Alertness builds while the pointer moves within the awareness radius, faster the closer it is. Entering the radius and moving after a ≥1.5 s pause add a jolt. Each engagement draws a random threshold, so noticing isn't mechanical. Before it notices, the eyes already flick toward the movement.
  - Boredom grows while engaged (span 22–45 s; faster while chasing or when the pointer is dead, slower when it's lively and close; +0.18 per pounce) and fades over ~90 s afterwards. Losing interest starts a 12–30 s cooldown during which noticing takes 4× more stimulus. So it never chases forever, and a second round right after is shorter.
  - A flick faster than 14 sizes/s passing within 2.4 sizes (less when moving away) startles 85% of the time; otherwise it only notices. The closest approach is measured along the pointer's path, so flicks aren't missed at 20 fps.
- **Gecko states** (`BehaviourMachine`): `notice` (freeze 0.5–1 s, wide eyes and big pupils, then turn), `approach` (low and slow creep to the watching distance, 1.3–1.9 lengths), `watch` (head and eyes track the pointer, the body turns when the neck limit is exceeded, held head tilts every few seconds), `follow` (walks, or runs when more than 3.5 lengths behind), `startle` (dart 2–3 lengths away from the pointer, freeze with small pupils, head then body turn back), `pounce` (crouch and aim, hip shimmy and tail-tip twitch for 0.9–1.7 s, lunge at ~7 lengths/s, stopping 0.2–0.4 lengths short; aborts if the pointer moves). Walking, running, looking, climbing and curiosity can be interrupted; falls can't, and a sleeping gecko is harder to rouse (it wakes up first). Cursor play runs at 60 fps while the pointer moves, so head tracking stays smooth.
- **Settings:** "Follow Cursor" in the menu (`followCursor` in UserDefaults, default on).

Tuning constants worth playing with: `CursorAttention.Tuning` (awareness radius 4.8, comfort distance 1.3–1.9, startle speed 14 / radius 2.4 / chance 0.85, pounce radius 2.6 and delay 2.2–4.2 s, attention span 22–45 s, cooldown 12–30 s), approach speed 0.55–0.8 L/s and follow speeds in `BehaviourMachine`, and the watch head-tilt angle 0.28–0.42 rad.

### Window awareness (Phase 4)

- **Model:** the desktop is a wall and windows are plates stacked on it, front to back. The gecko lives on one surface (the desktop or a window) and is drawn just above it (`SurfaceTracker.drawLayer`).
- **Drawing behind windows (native layering):** the overlay window is put *into* the normal window stack, directly above the gecko's window (`NSWindow.order(.below, relativeTo:)` the window in front of it, which works across apps and also in a full-screen app's Space, where nothing can be ordered just above the full-screen window), or behind every window when the gecko is on the desktop. The window server then hides it behind whatever is in front: pixel-exact with rounded corners and window shadows, and with no lag while you drag a window over it or away from it (the first version erased window rectangles from the drawing, which trailed behind by up to a scan). On the frontmost window it uses `.floating` instead, so a click that raises that window can't cover it. A click raises the window under the pointer at once, so the app re-orders the scene on mouse-down (`WindowTracker.clicked`) instead of waiting for the next scan; scans 0.25 s after the click confirm it.
- **Walls:** a window that fills a whole display (a full-screen app, or a maximised window) is marked as a wall (`DesktopScene.withWalls`). It is a surface like any window, so a gecko on it rides it when you grab and drag it, but nothing can be behind it: a wall that opens over the gecko carries it in front, and windows behind a wall are ignored. (A first version treated walls as part of the desktop, so grabbing a maximised window turned it into an ordinary window in front of the gecko, and the gecko vanished.)
- **While a mouse button is held** the overlay re-asserts its place in the stack every frame, and around clicks near the gecko the real stack is checked and anything out of place is logged to `~/Library/Logs/Gecko.log`.
- **Sensing (app, no permissions):** `WindowTracker` reads `CGWindowListCopyWindowInfo` (on-screen, layer 0 only: no Dock, menu bar, menus or our own overlays; tiny and invisible windows ignored). Positions, sizes and stacking order need no permission; only window titles would need Screen Recording, and we don't read them. Live move notifications would need Accessibility, so instead it polls: a full scan 4×/s while nothing changes, 30×/s for a second after a change and while the mouse button is held, and while the gecko rides a window that is moving (or the button is held), that one window is re-read every frame. App switches (and, with Accessibility, the frontmost app's window notifications) trigger a scan right away. A scan takes about 0.2 ms (the very first one, about 60 ms).
- **Surfaces (species-agnostic):** `GeckoCore/Surfaces/DesktopScene.swift`. `DesktopScene` answers layer questions (frontmost surface at a point, what is in front of a surface, is a point visible, nearest visible spot). `SurfaceTracker` keeps track of the pet's surface:
  - walking into a window in front climbs onto it, unless the pet is sneaking;
  - walking off the edge of its window steps down onto whatever is behind (it keeps being drawn at the higher layer while its tail is still on the window, so nothing pops);
  - a window moved or opened over the pet covers it (it doesn't teleport on top);
  - its window moving reports `carried(delta, speed)`, closing or minimising reports `dropped(onto:)`;
  - a Space switch (most windows replaced at once) re-seats it quietly.
- **Gecko behaviour:** `ride` (toes splayed, pads pressed, wide eyes, looking where it's going, then embarrassed glances; dragged faster than ~22 lengths/s a few times it may let go and slide off; a window dragged off screen it simply lets go of), `hide` (walk to just outside a window edge, sneak 0.9 lengths behind it, turn around, poke the head out, glance around, come out; ~15–20 s), drop when its window closes (short slide, grip, look around), rest along window edges (35% of walks end at an edge spot, then it turns to lie along the edge), and sneak out from under a window that covered it (after 2 s; hops on top after 4 s if there's no visible spot within 6 lengths). Sleeping through a gentle drag is allowed.
- **Spaces (desktops):** the overlay windows belong to the Space they were shown on (no `.canJoinAllSpaces`), so a four-finger swipe slides the gecko away with the old desktop. On `activeSpaceDidChangeNotification`, if its overlay is no longer on the active Space, the old windows are left to finish sliding (closed a second later), fresh ones are made on the new Space, and the gecko walks in from the edge (`GeckoSimulation.walkIn`): from the side of the desktop it left: from the left after a swipe to the next desktop (the old one slid out to the left), from the right after one to the previous (`DesktopSwitch.entersFromRight`). The direction comes from the order of Spaces (`CGSCopyManagedDisplaySpaces`, a private call looked up at run time and re-read briefly if it lags the notification; unknown means left). Each switch is logged to `~/Library/Logs/Gecko.log`. Its body starts beyond the screen edge, and it comes in from the other side if another display adjoins that edge.
- **Uncovered:** when a window that hid a resting gecko moves away, it glances around (a sleeping one wakes up).
- **Accessibility (optional):** "Enable Live Window Tracking…" in the menu asks for the permission (never at launch). With it, the frontmost app's window moved / resized / focus / created / minimised notifications trigger an immediate scan. Everything works without it. `scripts/make-app.sh` signs with your "Apple Development" identity when there is one, because macOS forgets the grant after every rebuild of an ad-hoc signed app.
- **Settings:** "Interact with Windows" in the menu (`windowAware`, default on). Off: the gecko is drawn over everything, as in Phase 3.
- **Self-test:** `--synthetic-windows` opens a test window of our own (the tracker treats it as an app window) that opens under the gecko, is dragged in a loop with the gecko riding, then dragged off the right edge of the screen, closes under it and reopens over it; the report gives the riding offset error, how often the overlay sat at the right place in the real window stack, and how much of the gecko was ever off screen.
- **Staying on screen:** see "Staying on screen" below.

Tuning constants worth playing with: the scan rates in `WindowTracker` (0.25 s idle, 1/30 s after a change); in `BehaviourMachine`: shake-off speed (22 lengths/s, three fast samples, 45% chance), edge-spot share (35%), hide timing; in `GeckoSimulation.checkCover`: 2 s before sneaking out, 4 s before hopping on top.

## The chameleon

Shy, slow and very curious. Same art recipe as the gecko (top-down, flat fills, no outlines, flat black shadow at 16 %, the amber eyes), drawn by `ChameleonPainter` on top of the gecko's skeleton pose.

- **Body:** runs on `GeckoSimulation` (behaviour, windows, cursor, staying on screen), wrapped by `ChameleonPet`: always the crawl gait, at 0.42× the gecko's speeds, with a forward-back rock while walking and now and then a leaf-in-the-wind sway at rest. A plump trunk, a pointed head with a light casque plate, two-lobed "mitten" feet, 3 trunk bands and 3 tail bands.
- **Tail:** rolls into a spiral (about 1.1 turns, tighter toward the tip) after standing still for 0.7 s, and unrolls to walk.
- **Eyes:** turret eyes, each with one small amber opening. One follows the gaze; the other wanders on its own (it can look almost straight back) until something is interesting (the pointer, a curious spot), when both lock on.
- **Tongue:** a still pointer close by gets the gecko's pounce build-up, then a tongue shot (out in 0.1 s, back in 0.35 s, up to 2.8 lengths), then contented chewing. The body stays put (`BehaviourMachine.tongueInsteadOfLunge`).
- **Colour (`Chameleon/ChameleonColour`):** it **blends, but never disappears**. In OKLab: body = mix(own green, background, 0.55), 0.7 while it watches the pointer; never closer than 0.15 (about ΔE 15) to the background, pushed lighter or darker as needed; it keeps a hint of green on grey. Markings go darker on light backgrounds and lighter on dark ones. A startle flashes darker and higher-contrast for about a second; asleep it goes pale (real chameleons do). A new background has to hold for 0.35 s (0.9 s while walking) before the colour follows, then the change runs from the head to the tail tip as a wave over 1.5–3 s.
- **Where the colour comes from (`ColourSampler`, app):** with **Screen Recording** permission, a 12×12 ScreenCaptureKit screenshot of the area around its body (our own windows excluded) 2.5 times a second. Asked once, when the chameleon is first chosen; the menu shows **Enable Exact Colour Matching…** while it's off (macOS may want the app relaunched after granting). Without it: the desktop picture under it on the desktop, or the average colour of the app's icon on a window.
- **Previews:** `swift run gecko-preview preview --chameleon` writes `closeup.png`, `colours.png` (nine backgrounds) and `moments.png` (walking, colour wave, tongue, startled, asleep, eyes apart).
- **CPU** (`--selftest 25 --pet chameleon --synthetic-cursor`): about 12% of one core with constant pointer play, like the gecko.

## The spider (on hold)

A patient, slightly grumpy homebody. Same art recipe as the gecko: top-down, flat fills, no outlines, a flat black shadow at 16% offset by (0.012 L, −0.02 L), the shared amber cartoon eye (`PetPaint.eye`). Warm grey-brown body, a darker chevron on the round abdomen, lighter leg tips. Every size is a fraction of its body length L (0.45 × the size setting).

- **Motion, shared with the gecko:** heading and speed come from the gecko's `Locomotion` (eased acceleration and braking, a critically damped turn, turn rate limited to 2.5 rad/s), steered at a point 0.45 L ahead along the strand path, so it rounds the corners between strands instead of stopping at every junction. Its position stays exactly on the strands. Consecutive strands (a whole spoke, a whole arc) are walked in one go. Eight two-segment legs (`LimbIK`, knees foreshortened as seen from above) step with the gecko's own stepping rule (`GroupGait`, extracted from `Gait`; the gecko's output is bit-identical): alternating tetrapod groups (L1 R2 L3 R4, then R1 L2 R3 L4), the same eased swing, a longer stride per swing for the long legs. The abdomen trails the body's turns a little. 60 fps whenever anything moves; 20 fps once only breathing and blinking have been left for 2 s.
- **Where it lives** (`CornerFinder`): the top-left corner of the visible frame (right under the menu bar) first, then top-right, bottom-left, bottom-right; moving house skips the old corner. The web and the spider are drawn directly above the frontmost window covering that corner (a maximised window included), so they are always visible there.
- **The web** is the classic corner web (`WebLayout.corner`): the hub is the corner itself; 10 spokes fan across the quadrant, the two outermost lying along the walls (1 pt inside) and reaching furthest, the inner ones shorter and ragged; 11 capture rows, each piece between two spokes its own scallop bowing in toward the corner (a sag particle per scallop), denser near the corner, stopping short of the spoke tips. Built in about 3 minutes: edge threads, spokes from the corner outward (middle first), then the rows from the outside in, back and forth. Each particle chain is drawn as a smooth Catmull-Rom curve; spokes are a little heavier than capture threads. `--fast-build N` speeds it up.
- **States** (`SpiderState`): `walkToCorner` → `building` → `waiting` (it lowers itself on a dragline and hangs head-up below the outer part of a middle spoke, legs spread, half-lidded, breathing, the odd leg twitch, blinks; it climbs back up before going anywhere); `maintenance` (re-lays broken strands, or checks a spoke); `sulk` (a big tear, or the strand it stands on: freezes, drops on a dragline, dangles, climbs back, rebuilds); `threat` (the pointer lingers next to it: front legs up, then up its line and off to the far edge until the pointer has gone); `relocate` (its web destroyed 3 times within 2 minutes). Near the walls its body keeps 0.55 L in, so it never hangs off screen.
- **Physics** (`Web/WebSimulation`): ~220 particles, ~320 strands, XPBD at a fixed 120 Hz with 12 iterations, drawn from positions interpolated between steps (frame-rate independent). Spokes and edge threads are stiff, capture silk softer. An intact web keeps its built shape (a soft pull back, close to critically damped) and gravity acts only on damaged or loose silk, so a poke ripples and dies away in well under a second, and a web left alone snaps to rest and sleeps (pixel-still, no redraws). A strand snaps when a fast pointer (over 16 L/s) crosses it, when one step would have to pull it in too far (a yank), or past 60% stretch; broken ends spring back a little, hang and swing gently; pieces cut off fall and fade. Re-laid silk is reeled in at a steady pace, never flung.
- **Strands** are drawn twice so they read on white windows and dark wallpapers alike: a warm dark grey (#3a332c) under-stroke at 40%, a cream strand at 80% on top. The silk being laid has a small layer of its own.
- **Anchors** are stored relative to the corner (a window corner is supported too: the web follows its window with a damped lag and collapses when it closes).
- **Overlay windows** only grow and slide inside their display instead of being clipped (they used to be resized hundreds of times a minute near a screen edge, which could show as flicker).
- **Desktops:** like the gecko. After a swipe the old web slides away with the old desktop, the spider walks in from the side the old desktop left by, picks a corner and builds a new web.
- **CPU** (`--selftest`, % of one core, the gecko is about 13–14% in the same runs): building ~14% (60 fps), hanging with a finished web ~10% (20–60 fps), pointer play (hover, slow pass, cuts, repairs) ~16%.

## Staying on screen

The whole gecko (snout to tail tip, and its feet) always stays on the visible part of a display. The only exception is walking in on a new desktop, when its body starts beyond the edge.

- **Usable area, on any Mac:** each display's `NSScreen.visibleFrame`, which leaves out the menu bar (taller on displays with a camera notch) and the Dock wherever it is (left, bottom, right; an auto-hiding Dock takes no room), also kept inside `safeAreaInsets` (`World.usableArea`). Nothing about sizes, scale or notches is hard-coded. Several displays form one desktop: the gecko can cross a shared edge, but never into the dead zone beside a smaller display (`World.containsDisc` looks at the union of displays).
- **Every frame, after all behaviour** (wandering, cursor play, riding, hiding), anything off screen is eased back in (`World.pushInside` → `GeckoSimulation.keepOnScreen`): gently for a tail swinging out at an edge, quicker the further out.
- **Riding:** when a carry would take the body (further) off screen, the gecko lets go and stays at the edge while the window slides away.
- **Walking in** on a new desktop can't be interrupted by the pointer or windows until the body is in (5 s at most).
- **Unsticking:** no progress toward its goal for 3.5 s, or a goal that is off screen, and it gives up and rests, then picks something new.
- **Display changes** (resolution, Dock moved, display unplugged) update the usable areas and the gecko is brought back on screen.

## How the overlay works (and why)

- **One small window per display, moved with the gecko**, not a full-screen overlay. A transparent full-screen window per display costs tens of MB of backing store and is composited every frame; a gecko-sized one is cheap. Each window is clipped to its display, because with "Displays have separate Spaces" (the default) a window straddling two displays only shows on one.
- **Click-through:** `ignoresMouseEvents = true` makes the WindowServer deliver all mouse events to whatever is underneath. The view also returns `nil` from `hitTest`. Windows can't become key or main, so focus never moves.
- **Level:** normal level ordered into the window stack (see Window awareness), or `.floating` (above normal app windows, below the menu bar, menus and system UI) when the gecko is on the frontmost window or windows are off. The menu bar strip is excluded from the walkable area.
- **Spaces:** `.stationary`, `.ignoresCycle`, `.fullScreenAuxiliary`, but not `.canJoinAllSpaces`: the gecko slides away with its desktop and walks in on the new one. Not in Cmd-` cycling.
- **Coordinates:** everything uses AppKit global coordinates (origin bottom-left of the primary display, y up). Quartz window lists and Accessibility use top-left origin; `DesktopGeometry.appKitRect(fromQuartz:)` converts.
- **CPU:** the display link runs at 60 fps while the gecko moves (not 120 on ProMotion), 30 fps while it only turns its head, ~20 fps while resting or asleep, and stops while hidden or while displays sleep. The overlay window keeps some slack around the gecko so it is mostly moved, rarely resized. The flat shadow is drawn translucent in two calls instead of through an offscreen transparency layer (3.5× cheaper per frame).

## macOS restrictions to know about

| Feature | Permission | Notes |
|---|---|---|
| Overlay, click-through | none | Works out of the box. |
| Cursor position (Phase 3) | none | Polled with `NSEvent.mouseLocation` each frame (no monitors). Only *keyboard* monitoring or *posting* events would need Accessibility / Input Monitoring. |
| Window frames (Phase 4) | none | `CGWindowListCopyWindowInfo` returns positions, sizes and stacking order of on-screen windows without permission (only titles need Screen Recording; we don't read them). |
| Live window move/resize events | Accessibility | Not used. `AXObserver` notifications would need the Accessibility permission (and a stable signature, or macOS drops the grant after each rebuild); polling the window list is enough. |
| Full-screen apps, secure input, login window | – | The overlay can appear next to full-screen apps but not over the login window or screen saver. |

## Known limitations

- Riding a dragged window trails by about one frame (the window list is read once per frame; the self-test measures a median offset of ~11 pt at ~500 pt/s).
- The Space slide-out and walk-in depend on macOS keeping the overlay on its own Space during the swipe; the app logs each Space change to `~/Library/Logs/Gecko.log`.

- If a display is disconnected while the gecko is on it, the gecko is moved to the nearest remaining display (the only time it jumps).
- The window frame (WindowServer) and its content (Core Animation) are updated in the same run-loop pass; if any one-frame jitter shows up on a specific Mac, the fallback is per-display full-screen overlays.
- The pointer is only seen on the gecko's own display. The gecko doesn't follow it across displays; it loses interest after 1.5 s.
- With the pointer moving near an engaged gecko, CPU use rises from about 10–11% (Phase 2 wandering) to about 12–14% of one core, because head tracking runs at a steady 60 fps.
- Window positions are polled, not pushed: occlusion can lag a window drag by up to one scan (33 ms) at its start. The window the gecko rides is tracked every frame.
- Windows are treated as plain rectangles: rounded corners, window shadows and transparent windows aren't taken into account, and floating panels (other levels) are ignored.
- The gecko's overlay sits above normal windows, so it can't truly go behind them; it is erased where they are instead. A window that is *not* in the window list (e.g. some system UI) won't hide it.
