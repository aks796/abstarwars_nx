Angry Birds Star Wars for Nintendo Switch (abstarwars_nx)
=========================================================

Runs the Android game Angry Birds Star Wars (1.5.11) on a Switch with
Atmosphere. It contains no game data: you supply the APK.

1. Copy switch/abstarwars_nx/ to the SD card.
2. Put the APK of Angry Birds Star Wars 1.5.11
   (com.rovio.angrybirdsstarwars.ads.iap, armeabi-v7a; the "AB Star Wars
   Refixed 1.3" edition) in sd:/switch/abstarwars_nx/, under any file
   name: it is renamed game.apk.
3. In sphaira: Homebrew > Angry Birds Star Wars > Install Forwarder.
4. Launch the new Angry Birds Star Wars icon on the HOME menu. The first
   start installs the game program for that icon, restarts, and unpacks
   the game's library from the APK (once).

Controls:
- In a level: the left stick aims, A launches, A again uses the bird's
  power (an aimed power: move the hand with the left stick, then A). The
  right stick moves the view and zooms. + pauses, R switches to the
  pointer (a hand).
- In the menus: the stick or D-pad moves between buttons, A presses, B goes
  back, ZL/ZR turn pages, and the right stick brings out the pointer.
- The touch screen works as on a phone.
- The shop is free: everything in it costs nothing.
The full list is in README.md.

Settings: sd:/switch/abstarwars_nx/config.ini (written at the first start).
Saves:    sd:/switch/abstarwars_nx/data/files/
Problems: sd:/switch/abstarwars_nx/debug.log and crash.log
