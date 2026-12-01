# Gecko

A small, playful gecko that lives on your macOS desktop. Native Swift (AppKit + Core Graphics), no third-party dependencies.

**Status: Phase 3 (cursor interaction).** The gecko notices your mouse pointer: it freezes and looks when the pointer moves nearby (or moves again after a pause), creeps up to a comfortable watching distance, watches with its head and eyes tracking the pointer (with the odd head tilt), follows a pointer that wanders off (walking or running), darts away from a fast flick and then cautiously looks back, and pounces at a pointer that sits still close by: crouch, hip wiggle, tail-tip twitch, a quick lunge that stops just short. After a while it gets bored and goes back to its own life. Toggle with **Follow Cursor** in the menu.

Phase 2: the gecko lives on all your displays and never takes clicks away from other apps. It idles (breathing, blinking, tail sway), walks and runs with a procedural gait and body wave, looks around (head turns on its neck, eyes track with saccades), crawls one foot at a time, grips when it stops (toes splay, pads press), occasionally slips and slides down the screen before re-gripping and glancing around, gets curious about spots (quick head turns, wide eyes, big pupils), and after long rests naps with its tail curled, then wakes with a blink and a stretch.

## Build and run

Requirements: macOS 14 or newer, Xcode 15+ (or the Xcode command line tools with Swift 5.9+).

```bash
swift build                      # compile everything
swift test                       # core unit tests (needs full Xcode for XCTest)
swift run Gecko                  # run straight from the terminal
scripts/make-app.sh && open build/Gecko.app   # proper menu bar app bundle
swift run gecko-preview preview 12           # render PNG previews into ./preview
swift run gecko-preview preview --states     # one close-up contact sheet per behaviour state,
                                             # plus cursor-*.png scenarios with a scripted pointer
swift run -c release gecko-preview - --bench # cost of painting one frame
build/Gecko.app/Contents/MacOS/Gecko --selftest 20 [--seed N]  # timing/CPU/window report, then quits
build/Gecko.app/Contents/MacOS/Gecko --selftest 30 --synthetic-cursor  # same, with a scripted pointer
```

Quit from the gecko icon in the menu bar.

## Architecture

| Module | What it does | Depends on |
|---|---|---|
| `GeckoCore` | Pure Swift, no AppKit. Species-agnostic pointer perception and interest (`Attention/CursorAttention`), vector math, body proportions (`BodyPlan`), follow-the-leader spine (`Spine`), inertial movement (`Locomotion`), procedural legs (`Gait`: trot or crawl, `LimbIK`), the behaviour state machine (`Behaviour/BehaviourMachine`), the whole creature (`GeckoSimulation`) and the vector drawing of the character (`GeckoPainter` on a `GeckoCanvas` protocol). Unit tested. | – |
| `GeckoRender` | Core Graphics implementation of `GeckoCanvas`, PNG export. | GeckoCore |
| `Gecko` (app) | Overlay windows, display link frame clock, display geometry, pointer sampling (`CursorTracker`), menu bar, settings, self-test. | both |
| `gecko-preview` | Renders frames offscreen to PNG for design review. | both |

Data flow per frame: `FrameClock` (CADisplayLink) → `CursorTracker.sample` → `GeckoSimulation.step(dt, cursor:)` → `pose()` → `OverlayController.render` → `GeckoView.draw` → `GeckoPainter`.

### Behaviour and animation

`BehaviourMachine` decides; `GeckoSimulation` moves the body. States: `idle`, `walk`, `run`, `look`, `climb` (crawl gait), `grip` (after every stop), `fall`, `sleep`, `waking`, `curious`. The next state after a rest is a weighted random pick with cooldowns (falls need room below on the same display; naps only follow long rests). Each state sets movement goals (target, cruise speed, gait mode, body-wave gain, turn-on-the-spot heading) and an `Expression`: eye opening and size, pupil size, head scale, toe spread, pad size, breathing rate and depth, tail curl and swing, leg extension, neck range. The simulation damps every one of these toward the targets (head turns use a critically damped spring), so state changes never snap. `GeckoSimulation.force(_:)` enters a state directly (preview tool, tests) and `gaitOverride` forces the crawl gait (for window edges later).

Phase 2 tweaks in Phase 3: the curious head turns are about 1.7× wider (`0.55` rad in `GeckoSimulation.updateAnimation`, was 0.32) with a bigger bob, and the running body wave is drawn about 1.8× stronger (`drawnWave` 3.1 vs the steering `waveGain` 1.7). The extra wave starts at the hips and grows down the tail, so the leg roots swing exactly as before. Steering still uses the old gain, so running paths are unchanged.

Window awareness (`CGWindowList` + `AXUIElement`, Phase 4) will slot in the same way as the cursor: perception in its own module, feeding new states into `BehaviourMachine`.

### Cursor interaction (Phase 3)

- **Sensing (app):** `CursorTracker` reads `NSEvent.mouseLocation` once per frame. That needs no permission (no event monitors, no Accessibility or Input Monitoring) and is already in the simulation's coordinate space (AppKit global, y up). It computes a lightly smoothed velocity, the time since the pointer last moved, and whether the pointer is on the gecko's display. The windows stay click-through: nothing receives mouse events.
- **Perception and motivation (species-agnostic):** `GeckoCore/Attention/CursorAttention.swift` knows nothing about geckos. It takes an observer position and a size (every distance and speed in its `Tuning` is in body sizes) and produces `alertness`, `gazeTarget`, `interest`/`boredom`, a `drive` (watch / approach / follow), `wantsPounce` and one-shot events (`noticed`, `startled(from:)`, `lostInterest`). Another pet can reuse it with its own behaviour machine and tuning.
  - Alertness builds while the pointer moves within the awareness radius, faster the closer it is. Entering the radius and moving after a ≥1.5 s pause add a jolt. Each engagement draws a random threshold, so noticing isn't mechanical. Before it notices, the eyes already flick toward the movement.
  - Boredom grows while engaged (span 22–45 s; faster while chasing or when the pointer is dead, slower when it's lively and close; +0.18 per pounce) and fades over ~90 s afterwards. Losing interest starts a 12–30 s cooldown during which noticing takes 4× more stimulus. So it never chases forever, and a second round right after is shorter.
  - A flick faster than 14 sizes/s passing within 2.4 sizes (less when moving away) startles 85% of the time; otherwise it only notices. The closest approach is measured along the pointer's path, so flicks aren't missed at 20 fps.
- **Gecko states** (`BehaviourMachine`): `notice` (freeze 0.5–1 s, wide eyes and big pupils, then turn), `approach` (low and slow creep to the watching distance, 1.3–1.9 lengths), `watch` (head and eyes track the pointer, the body turns when the neck limit is exceeded, held head tilts every few seconds), `follow` (walks, or runs when more than 3.5 lengths behind), `startle` (dart 2–3 lengths away from the pointer, freeze with small pupils, head then body turn back), `pounce` (crouch and aim, hip shimmy and tail-tip twitch for 0.9–1.7 s, lunge at ~7 lengths/s, stopping 0.2–0.4 lengths short; aborts if the pointer moves). Walking, running, looking, climbing and curiosity can be interrupted; falls can't, and a sleeping gecko is harder to rouse (it wakes up first). Cursor play runs at 60 fps while the pointer moves, so head tracking stays smooth.
- **Settings:** "Follow Cursor" in the menu (`followCursor` in UserDefaults, default on).

Tuning constants worth playing with: `CursorAttention.Tuning` (awareness radius 4.8, comfort distance 1.3–1.9, startle speed 14 / radius 2.4 / chance 0.85, pounce radius 2.6 and delay 2.2–4.2 s, attention span 22–45 s, cooldown 12–30 s), approach speed 0.55–0.8 L/s and follow speeds in `BehaviourMachine`, and the watch head-tilt angle 0.28–0.42 rad.

## How the overlay works (and why)

- **One small window per display, moved with the gecko**, not a full-screen overlay. A transparent full-screen window per display costs tens of MB of backing store and is composited every frame; a gecko-sized one is cheap. Each window is clipped to its display, because with "Displays have separate Spaces" (the default) a window straddling two displays only shows on one.
- **Click-through:** `ignoresMouseEvents = true` makes the WindowServer deliver all mouse events to whatever is underneath. The view also returns `nil` from `hitTest`. Windows can't become key or main, so focus never moves.
- **Level `.floating`:** above normal app windows, below the menu bar, menus and system UI. The menu bar strip is excluded from the walkable area for that reason.
- **Spaces:** `.canJoinAllSpaces`, `.stationary`, `.ignoresCycle`, `.fullScreenAuxiliary`, so the gecko stays put when switching Spaces and doesn't appear in Mission Control or Cmd-` cycling.
- **Coordinates:** everything uses AppKit global coordinates (origin bottom-left of the primary display, y up). Quartz window lists and Accessibility use top-left origin; `DesktopGeometry.appKitRect(fromQuartz:)` converts.
- **CPU:** the display link runs at 60 fps while the gecko moves (not 120 on ProMotion), 30 fps while it only turns its head, ~20 fps while resting or asleep, and stops while hidden or while displays sleep. The overlay window keeps some slack around the gecko so it is mostly moved, rarely resized. The flat shadow is drawn translucent in two calls instead of through an offscreen transparency layer (3.5× cheaper per frame).

## macOS restrictions to know about

| Feature | Permission | Notes |
|---|---|---|
| Overlay, click-through | none | Works out of the box. |
| Cursor position (Phase 3) | none | Polled with `NSEvent.mouseLocation` each frame (no monitors). Only *keyboard* monitoring or *posting* events would need Accessibility / Input Monitoring. |
| Window frames (Phase 4) | Screen Recording for titles only | `CGWindowListCopyWindowInfo` returns positions and sizes of on-screen windows without permission (names/titles need Screen Recording). This is the fallback. |
| Live window move/resize events (Phase 4) | Accessibility | `AXObserver` notifications need the Accessibility permission (System Settings → Privacy & Security → Accessibility). The app must be signed consistently or macOS drops the grant after each rebuild. |
| Full-screen apps, secure input, login window | – | The overlay can appear next to full-screen apps but not over the login window or screen saver. |

## Known limitations

- If a display is disconnected while the gecko is on it, the gecko is moved to the nearest remaining display (the only time it jumps).
- The window frame (WindowServer) and its content (Core Animation) are updated in the same run-loop pass; if any one-frame jitter shows up on a specific Mac, the fallback is per-display full-screen overlays.
- The pointer is only seen on the gecko's own display. The gecko doesn't follow it across displays; it loses interest after 1.5 s.
- With the pointer moving near an engaged gecko, CPU use rises from about 10–11% (Phase 2 wandering) to about 12–14% of one core, because head tracking runs at a steady 60 fps.
