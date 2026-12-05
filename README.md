<p align="center"><img src="Icon/AppIcon-1024.png" width="128" alt="Tomatail icon"></p>

<h1 align="center">Tomatail</h1>

<p align="center">A little pet for your Mac that lives in the notch.<br>It walks around your desktop, keeps your Pomodoro timer and holds on to files for you.</p>

<p align="center"><a href="../../releases/latest"><b>Download</b></a> · <a href="https://tomatail.app">tomatail.app</a></p>

![The notch opened during a focus session: the gecko sleeps at home while the timer runs](docs/screenshots/notch-focus.jpg)

## Your pet

Pick a **gecko** or a **chameleon**. Your pet wanders around the desktop, looks around, naps and stretches, and it never gets in the way of your clicks. More pets are on the way.

![The gecko walking across the desktop](docs/screenshots/desktop-gecko.jpg)

- **It notices your pointer.** It freezes, creeps closer and watches it. Hold the pointer still and it pounces. The chameleon catches it with its tongue instead. Flick the mouse fast and the pet runs off.
- **It lives on your windows.** It climbs onto them and rides along when you drag them. Shake a window hard and it falls off. It also hides behind windows and peeks out.
- **It follows you to other desktops.** Swipe to another Space and it walks in from the side.
- **The chameleon blends in.** It slowly takes on the colour of whatever it sits on.

## A home in the notch

Move the pointer to the notch and it opens. If you leave your pet alone for a while, it goes home on its own; you choose how long, or never. Tap its room to call it home or let it out. On Macs without a notch, the same panel sits at the top of the screen.

## Pomodoro timer

Start a focus session right from the notch: 25/5, 50/10 or 15/3 minutes, with a long break after a few rounds. While you work, your pet sleeps at home and peeks out in the last minute. On your break it wakes up and comes out to play. The notch shows the time left, and a sound plays when a phase ends.

![A break in the notch: the chameleon is awake and the timer ring is green](docs/screenshots/notch-break.jpg)

## File tray

Drop files or pictures on your pet and it holds on to them. Drag them back out whenever you need them. Hold ⌥ while dragging one out to take it out of the tray too.

![Four files held by the gecko, shown in the tray above it](docs/screenshots/file-tray.jpg)

## Settings and languages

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

The notch shape is adapted from [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) (MIT); see [ThirdPartyNotices.md](ThirdPartyNotices.md).

Tomatail is an independent project and isn't affiliated with Apple. Mac and macOS are trademarks of Apple Inc.
