# Tomatail

A little pet for your Mac that lives in the notch. It walks around your desktop, climbs on your windows, watches your mouse pointer, keeps your Pomodoro timer and holds on to files for you.

![The notch opened during a focus session, with the gecko asleep at home](docs/screenshots/notch-focus.jpg)

## What it does

- **A pet on your desktop.** Choose a gecko or a chameleon. It wanders, naps, climbs onto windows and rides along when you drag them, and creeps up on your pointer to pounce. It never takes clicks away from your apps.
- **A home in the notch.** Move the pointer to the notch and it opens. Your pet goes home after a while and comes back out when you call it.
- **A Pomodoro timer.** Start a focus session from the notch. The pet sleeps at home while you work and comes out to play on your break.
- **A tray for files.** Drop files or pictures on the pet (or on the notch) and drag them back out when you need them.
- **A chameleon that blends in.** It slowly takes on the colours of whatever it sits on.
- **English, German and Russian.**

![Files kept on the shelf in the notch](docs/screenshots/notch-tray.jpg)

![The chameleon on blue, orange and green backgrounds](docs/screenshots/chameleon-colours.png)

## Install

Download `Tomatail.dmg` from [Releases](../../releases), open it and drag Tomatail into Applications.

The app isn't notarized yet, so the first time you open it macOS will stop it. Go to System Settings › Privacy & Security and click **Open Anyway**.

Tomatail runs from the menu bar, where you'll find its settings and Quit. It needs macOS 14 or newer and works on Macs without a notch too.

## Build from source

You need Xcode 15 or newer.

```bash
scripts/make-app.sh && open build/Tomatail.app
```

How it is built, the test and preview tools, and the release steps are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
