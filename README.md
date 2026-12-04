<p align="center"><img src="Icon/AppIcon-1024.png" width="128" alt="Tomatail icon"></p>

<h1 align="center">Tomatail</h1>

A little pet for your Mac that lives in the notch. It walks around your desktop, climbs on your windows, watches your mouse pointer, keeps your Pomodoro timer and holds on to files for you.

![The notch opened during a focus session, with the gecko asleep at home](docs/screenshots/notch-focus.jpg)

## What it does

### Your pet

Pick a **gecko** or a **chameleon**. Your pet wanders around the desktop, looks around, naps and stretches. It never gets in the way of your clicks.

- **It notices your pointer.** It freezes, creeps closer and watches it. Hold the pointer still and it pounces. The chameleon catches it with its tongue instead. Flick the mouse fast and the pet runs off.
- **It lives on your windows.** It climbs onto them and rides along when you drag them. Shake a window hard and it falls off. It also hides behind windows and peeks out.
- **It follows you to other desktops.** Swipe to another Space and it walks in from the side.
- **The chameleon blends in.** It slowly takes on the colour of whatever it sits on.

![The chameleon on blue, orange and green backgrounds](docs/screenshots/chameleon-colours.png)

### A home in the notch

Move the pointer to the notch and it opens. If you leave your pet alone for a while, it goes home on its own; you choose how long, or never. Tap its room to call it home or let it out. On Macs without a notch, the same panel sits at the top of the screen.

### Pomodoro timer

Start a focus session right from the notch: 25/5, 50/10 or 15/3 minutes, with a long break after a few rounds. While you work, the pet sleeps at home and peeks out in the last minute. On your break it comes out to play. The notch shows the time left, and a sound plays when a phase ends.

### File tray

Drop files or pictures on your pet, or into the notch, and it holds on to them. Drag them back out whenever you need them. They stay on a little shelf in the notch. Hold ⌥ while dragging one out to take it off the shelf too.

![Files kept on the shelf in the notch](docs/screenshots/notch-tray.jpg)

### Settings and languages

All settings live in the notch, in three tabs: Pet, Timer and Tray. The app speaks English, German and Russian.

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

## License

Tomatail's code is free and open source under the [GNU General Public License v3.0 or later](LICENSE): you can use, change and share it, and anything you share that is built on it must be under the same license, with its source. It comes with no warranty.

The artwork (the app icon, the pets' pictures, screenshots and videos) and the name and logo "Tomatail" are not covered by the GPL: all rights reserved, see [ASSETS-LICENSE.md](ASSETS-LICENSE.md). If you fork Tomatail, please use a different name and icon.

Versions up to and including v0.1.0 were released under the MIT License, and those releases remain under MIT.

The notch shape is adapted from [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) (MIT); see [ThirdPartyNotices.md](ThirdPartyNotices.md).

Tomatail is an independent project and isn't affiliated with Apple. Mac and macOS are trademarks of Apple Inc.
