<div align="center">

<img src="launcher/icon.jpg" alt="Angry Birds Star Wars" width="160">

# abstarwars_nx

**Angry Birds Star Wars on Nintendo Switch**

An unofficial Nintendo Switch wrapper for the Android version of
**Angry Birds Star Wars**.

[![Switch](https://img.shields.io/badge/Nintendo_Switch-Homebrew-E60012?style=for-the-badge&logo=nintendoswitch&logoColor=white)](#)
[![Version](https://img.shields.io/badge/Version-1.0.0-4C8BF5?style=for-the-badge)](#)
[![AArch32](https://img.shields.io/badge/AArch32-32--bit-6A1B9A?style=for-the-badge)](#)

</div>

---

## About

`abstarwars_nx` is a native wrapper that runs the 32-bit ARM Android build of
**Angry Birds Star Wars** on Nintendo Switch. It loads the game's own
`libAngryBirdsStarWars.so` (Rovio's Fusion engine, Lua 5.1 and Box2D) and
recreates the Android, JNI, libc, audio, input and graphics services it
expects under Horizon OS. The program runs in AArch32 mode, like the game's
code, and is built on [android32](https://github.com/aks796/android32), the
runtime shared by the 32-bit ports, with devkitARM and libnx32.

This release targets **Angry Birds Star Wars 1.5.11**
(`com.rovio.angrybirdsstarwars.ads.iap`, armeabi-v7a): Rovio's own build, or
the "AB Star Wars Refixed 1.3" edition made from it. It ships no game code and
no game data: you supply the APK of a copy you own, and the wrapper reads
everything from it.

The two have the same game code. With Rovio's APK the wrapper gives the game
the edition's settings: no ads and no Toons TV. The edition also carries
full-colour versions of many pictures, music and sounds Rovio's Android build
lacks, sound mixed at 44.1 kHz instead of 16 kHz, and a first-run save with
Path of the Jedi and the Bounty Missions open. With Rovio's APK those two
episodes are free in the shop instead.

Additions over the Android version:

* Controller support for levels and menus, with one Joy-Con held sideways as
  well. The ring around the highlighted button follows the button's own shape.
* A hand cursor, and aiming with the stick for powers used at a spot (Han
  Solo's and Lando's blasters, Leia's gravity ray, Obi-Wan's Force push).
* The shop works offline and everything in it is free.
* With the edition's APK, its first-run save is restored as its Android
  version does it: Path of the Jedi and the Bounty Missions are open from the
  start.

---

## Controls

**R** switches between the two control schemes in a level. In the menus, the
stick or D-Pad moves between buttons and the right stick brings out the hand
cursor. The touchscreen works as on a phone.

| Input | Level | Menus |
| --- | --- | --- |
| **Left Stick** | Pull back and aim | Move between buttons |
| **D-Pad** | Fine aim while pulling back; camera to slingshot or target | Move between buttons |
| **A** | Launch, use the bird's power | Press |
| **B** | Let go of the bird | Back |
| **Right Stick** | Move the camera; up/down zoom | Hand cursor |
| **L** | Camera: slingshot or target | Previous page |
| **R** | Switch control scheme | Next page |
| **ZL / ZR** | Zoom out / in | Previous / next page |
| **X (hold)** | Restart the level | |
| **Y** | The game's camera; again at the slingshot: the starting zoom | |
| **-** | The level's menu: power-ups and the Mighty Falcon | |
| **+** | Pause, resume | Resume |

Cursor controls (Angry Birds Reloaded style), after **R** in a level:

| Input | Action |
| --- | --- |
| **Left Stick** | Move the hand |
| **A / ZL / ZR** | Touch (hold to drag) |
| **B** | Back |
| **L** | Hand to the middle |
| **+** | Show or hide the hand |
| **-** | Gyro pointing on or off |
| **D-Pad Up / Down** | Hand speed |
| **USB mouse** | Moves the hand, left button touches |

The left stick pulls the bird the way it points, as in Angry Birds Trilogy.
`aim = push` in `config.ini` makes it point where the bird will fly instead.
As on a phone, a shot grows stronger past the band's full stretch: the
stick's full push is the strongest shot. For an aimed power, a small hand
comes out at the bird: once the stick is back in the middle, move it with the
left stick and press **A** to use the power there.

The level and episode pages turn with **L / R**, or by moving past the last
button of a page. The episodes are a strip: left and right move along it, up
and down leave it. A level's tutorials and the comics go on with **A**.

---

## Build

### Requirements

* Docker
* [android32](https://github.com/aks796/android32), the runtime shared by the
  32-bit ports, at `runtime/` (a git submodule: `git clone --recursive`)
* `ghcr.io/vita2hos/devcontainer/vita2hos` (devkitARM and libnx32) for the
  32-bit program
* `devkitpro/devkita64` for the launcher
* [libnx32](https://github.com/aks796/libnx32) 4.12.0 or newer, the 32-bit
  libnx. The build finds its `prefix/` next to this folder
  (`../libnx32/prefix`, `../../libnx32/prefix`), or where `DCR_LIBNX32` says
* [mesa32](https://github.com/aks796/mesa32), Mesa and libdrm_nouveau: its
  `lib/` and `include/` copied into `portlibs32/`

libnx32 and mesa32 have prebuilt releases, which work as well as building them.

Compile the 32-bit program (`abstarwars_nx.nsp`) and the launcher
(`launcher/abstarwars_nx.nro`, which carries the program in its RomFS):

```bash
./build.sh
launcher/build.sh
```

Or build both and lay out the SD card in `SD_CARD/` and `SD_CARD.zip`:

```bash
tools/package_sd.sh
```

`tests/run.sh` checks the controller code on the computer (it needs LuaJIT
and a C compiler). See `NOTES.md` for the porting notes.

---

## Running

Requirements: a Switch with Atmosphère and sphaira.

Create this folder on the SD card and put both files in it:

```text
sd:/switch/abstarwars_nx/
├── abstarwars_nx.nro
└── AB Star Wars Refixed 1.3 (v1.5.11).apk
```

The APK's file name does not matter. The wrapper picks the APK that holds the
game's library and renames it `game.apk`.

1. In sphaira: **Homebrew > Angry Birds Star Wars > Install Forwarder**.
2. Launch the new **Angry Birds Star Wars** icon on the HOME menu. The first
   launch installs the game program for that icon (an ExeFS override in
   `sd:/atmosphere/contents/`), restarts, and unpacks the game's library from
   the APK. It shows its progress on screen.

A 32-bit program cannot run as an NRO, since hbloader is 64-bit. The NRO is a
launcher that installs the game program for its forwarder's icon.

To update, replace `abstarwars_nx.nro`. The game installs the newer build
itself and restarts. To undo, delete the `exefs.nsp` the launcher wrote.

### Files

```text
sd:/switch/abstarwars_nx/
├── abstarwars_nx.nro
├── game.apk
├── config.ini
├── pointer.cfg
├── libAngryBirdsStarWars.so
├── classes.txt
├── ring_outlines.bin
├── data/
├── debug.log
└── crash.log
```

Settings live in `config.ini`, which is written on the first launch and
explains each option in place. Saves live in `data/files/`. The shape of the
highlight ring for each button is worked out once and kept in
`ring_outlines.bin`, which can be deleted at any time. Files in a `mods/`
folder replace the APK's `assets/` files of the same path.

---

## Status

Runs on hardware with the edition's APK: menus, levels, controller and
touchscreen input, audio and the free shop. Rovio's own APK has been checked
on the computer as far as an emulator runs the game, not yet on hardware.

Rovio's online services are offline: accounts, Toons TV, ads and the Telepods
code server do not work. `free_shop = false` in `config.ini` turns the free
shop off. The game's texts are English only.

The wrapper is built for Angry Birds Star Wars 1.5.11's library. With another
version the controller bridge turns itself off, and only the touchscreen and
the hand cursor work.

---

## Credits

**Angry Birds Star Wars Nintendo Switch port**: aks796

**Angry Birds Star Wars**: Rovio Entertainment, under license from Lucasfilm

The 32-bit toolchain and libnx32 come from
[vita2hos](https://github.com/xerpi/vita2hos) by xerpi. The `.so` loader
derives from the open-source Switch loader work by Andy Nguyen
(TheOfficialFloW) and fgsfds. The controls follow Angry Birds Trilogy and the
Switch port of Angry Birds Reloaded.

Built with devkitPro, libnx, Mesa and miniz. See `LICENSE`.

---

## Contributing

Bug reports and tested improvements are welcome. Include the build number,
steps to reproduce, and `debug.log`, `config.ini` and, if the game closed by
itself, `crash.log` from the game folder. For a problem with the controls,
set `log_lua = true` in `config.ini` first: the log then records each button
move and screen.

---

## Disclaimer

This is an unofficial fan project and is not affiliated with, sponsored by or
endorsed by Nintendo, Rovio Entertainment or Lucasfilm. Angry Birds and all
related characters and trademarks belong to Rovio Entertainment; Star Wars
belongs to Lucasfilm.

No game code or data is included. You need your own copy of the game's APK.
