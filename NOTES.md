# abstarwars_nx: porting notes

## Libraries

| Library | Version | Location |
| --- | --- | --- |
| android32 | main (not edited) | `runtime/` (symlink to `../../libraries/android32`) |
| libnx32 | 4.12.0 (aks796/libnx32, built) | `~/thirtytwo/libnx32/prefix` (found by docker_build.sh as `../../libnx32/prefix`) |
| mesa32 | Mesa 20.1, release "Prebuilt" (as abforever_nx) | `portlibs32/` |

NPDM program id 0x0100000000001019 (agreed with the AB Rio port, 0x...1018); SD folder
`/switch/abstarwars_nx`.

## The game

The APK analysis is `../NOTES.md`; the research behind the controller script, with listing
references, is in `../research/` (level, menus, shop/offline, Java).

## Where it started

From Angry Birds Forever's port (`abforever_nx`, Classic 7.3.0 on the same engine, tuned on
hardware): the files are renamed `absw_*`, with Star Wars' library name, Lua addresses and
NPDM id. From Angry Birds Seasons' port (`abseasons_nx`, itself from Forever's): the Lua
bridge's script timing and button-press scans, the level's own menu on '-', tap-anywhere
screens, strip navigation, the /proc stream fix (`absw_stdio.c`) and the emulator's VQDMULH
stubs (`absw_emu.S`). The controller script (`absw_ctl.lua`) is new: Forever's report and
focus machinery over Angry Birds Space's game model (Star Wars is that engine generation:
gamelogic.lua calls itself "AB Space gamelogic.lua").

## What Star Wars needed

### The Lua bridge

Star Wars 1.5.11's Lua: `luaL_loadbuffer` 0x61d158, `lua_pcall` 0x61a9f8, `lua_gettop`
0x617220, `lua_settop` 0x617234, `lua_tolstring` 0x618930, math `luaL_Reg` 0x8dbbc8 (the first
words are Classic's: the same compiler). The game's environment is the real global `gamelua`.

The script caches the game's globals while `__absw.frame` runs; the hooks it puts into the game
(the aim, the pause page, the store) run in the game's own update and read afresh (a stale
cache had them see the last update's `selectedBird`).

### The menus: one root, pages of cameras

- MenuManager is the old one: one root (`menuManager.currentRoot`), the `GameScene` frame for
  the main menu, the episode selection, each level selection, the credits and every level --
  each a physics level of `levelName` (the menus' buttons are frames following physics
  objects). Popups, the shop, a level's end are pushed onto the root as its last children.
  The screen's name is `levelName` + `currentFolder` + the overlay: the root object stays the
  same across them all.
- Busy: `sceneChanging`, `queudRoot`, no `currentRoot`, or `allowInput` false.
- Boxes: the game's own hit tests. ScallableButton (the menus' buttons, level and episode
  buttons): the sprite's w, h about its pivot times its rest scale (`minScale`: held down it
  grows to 1.1x), times `worldScale` and its block's scale when `inWorld`, times
  `hitAreaScale` (an episode's 0.8 left out: the ring goes round the planet). ImageButton: its
  own scale. A frame's offsets are not scaled.
- Locked levels and episodes are `disabled = true` with `enabled` still true (a touch clicks
  and does nothing): stops, never the first focus. A disabled level with no locked picture (a
  comic not reached) draws nothing: not a stop.
- Modal frames by class (PausePage, AnimatedTutorial, the LevelEnd family, the prompts, the
  reward and IAP popups, the shop, EaglePurchasePage, the keyboard, comicPage1...): what is
  under one is hidden; with no buttons of its own it is a tap-anywhere screen (A taps the
  middle: a tutorial's first press skips its animation, the second closes it; a comic's
  first skips, the second leaves).
- Pages: the episode and level selections' pages are the level's cameras
  (`originalCameras`; `currentCamera` and `cameraAnimationSlider` show two at a time). A
  button's page is the camera nearest its object; it is on the screen when its page is. Pages
  turn as in Angry Birds Space's port: `changeCameras` to the pair, the slider eased from one
  to the other (0.6 s, 0.4 s while further pages are to go) with `isSwipingCamera` held and a
  tiny sweep. L / R and a push past a page's last button turn a page. The shop's and the
  trophy room's ScrollFrames page as in Forever's port; the shop's shortcut buttons are its
  tabs (L / R).
- First focus: a level selection's newest open level (highest `startNumber`); the episode
  the selection opens on; the main menu's Play; a level end's Next; the pause page's
  Restart. The exit prompt's confirm (it quits) is never first; ad offers (WATCH_AD,
  OPEN_AD_LINK) are not stops.
- B: the screen's back button -- the selections' and the credits' `pauseButton` (BTN_BACK),
  the pause page's Resume (Android's back there leaves the level), RETURN_TO..., EXIT...,
  CLOSE / CANCEL; on the main menu only an open slider's button (`optionsSlider` /
  `rightSlider`; Android's back asks to quit there). A closed MainMenuSlider's buttons stay
  visible but take no touch: not stops.
- The episodes are a carousel (round 2, Angry Birds Space's port's planets): only the world
  in the middle is a stop, with no ring (it is big and in the middle); left / right and L / R
  turn the carousel (below); up / down go to the back and shop buttons. The holographic
  Emperor (the Star Wars II advert) is off (`g_ShowSWIIpromo` false, round 3).
- The credits: the stick's up / down push the crawl (`CreditsFrame.kineticVelocity`).

### A level

- `GameScene.update` holds the level (no `updateGame`). The slingshot's rest point is
  `levelStartPosition`; a touch within `shootRange` of `objects.world[currentBirdName]` grabs
  it; the band follows the aiming aid (`g_aimingAidCursor.cursorToUse`), a release more than
  3 units from the slingshot (the real finger) shoots.
- The shot's power grows with the pull up to `limitDragVector`'s cap, 10 units (2.5 x
  gameWorldScale / 0.25), while the band stops at 5.4: the script reports the cap's length as
  the full pull (`absw_input.c`: BAND_MAX 10, BAND_CANCEL 3), so a full push is a full shot.
- The aiming aid is the finger 0.1 s ago (`updateDraggingCursorLagOnly`); wrapped so that with
  the controller it is the finger now.
- Powers are one tap. Aimed at the tap: LAZER_SHOT (Han Solo, Lando), GRAVITY_DISRUPTOR (Leia),
  BOMB with forceBombTargetWithClick (Obi-Wan; Vader's full circle needs no aim): special 2,
  the hand.
- Camera: Space's model (doItAllCamera; the slider between the slingshot's and the castle's
  cameras, `currentZoomedScale`), the stick's speeds eased as in Forever's port, the view
  held with `isSwipingCamera` and a 1e-4 sweep (at 0 the game eases the view to the nearer
  end). The stick turns the game's return after a shot off (`allowResetToBirdCamera`). L / the
  D-pad: `moveToBirdCamera` / `updatePCCameraPanningToDirection(true)`. Y: follow the bird in
  the air, else the slingshot, again the starting zoom.
- HUD: root children `pauseButton`, `MEButton` (the Mighty Falcon), `PowerupSlider`, and
  `gameHud` holding `pausePage`. +: `togglePausePage()` / `gameHud:returnToGame()`. X held:
  `EID_LEVEL_RESTART_CLICKED` (Android has no restart button on the HUD). '-': the level's
  own menu (the power-ups slider opened, its buttons and the Mighty Falcon the stops; it
  closes with '-' / B or by itself when something happens). The bar is folded when a level
  starts. The pause page's black cover is drawn at 0.6 (as Space's port).
- `ignorePlayerInput` (the Emperor fight's scenes, power-up animations): wait.

### Offline

- The store is the old Fusion one (`iap.lua`): with `[game] free_shop` the natives are
  answered in the game's environment -- ready, every product of `ui.Shop.data` FREE (drawn in
  the basic font: the price font has no F), a purchase answered on the next update with
  `inAppPurchaseBuyCallback(id, SUCCESS)`. The purchase restore, the cross-promotion check
  and the Telepods code server answer at once.
- The edition's first-run save (`absw_saves.c`): `assets/data.save`, AES-128-CBC (the Java's
  key and IV) around a zip, unpacked once into `data/` before the engine starts -- Path of the
  Jedi and the Bounty Missions owned, as on Android. Files already there are kept.
- Saves: `data/files/{settings,highscores,bi_data,gamepurchases,eaglepurchases,
  episodepurchases}.lua`, AES-256-CBC (key `e83Tph0R3aZ2jGK6eS91uLvQpL33vzNi`, zero IV).

### Java

`research/research_java.md`: Star Wars calls a strict subset of Classic's Java, with the same
signatures. Fixed: `rcs/ads/Utils.targetSdkVersion` is a String ("26"), `androidId` and
`DeviceIDCreator.getUniqueId` are the console's id (`rt_device_id`), `networkType` "",
`Localization.systemLocale` the language alone.

### The focus ring's outlines

`absw_shape.c` reads the KA3D `.dat` sprite files (SPRT: x, y, w, h, pivot; COMP: composites)
and the pictures they name (PNG, WebP through the game's libwebp, PVR v2 4444 / 5551 / 8888,
PVR v3); ETC1 and RGB 565 have no alpha (the ring keeps to the box). `tests/shape/run.sh`
checks it on the computer over the APK's unzip.

## Tests (on the computer)

`tests/run.sh`: `ctl_test.lua` (the script against a fake Star Wars: the main menu and its
sliders, the exit prompt, a level selection's camera pages and their turns, the episode strip,
a level -- aim, aimed powers, pause, restart, the level's menu, a tutorial -- the free store and
the code server), `sct/sct.c` (absw_input.c's screen changes), `shape/run.sh` (outlines).

## Hardware round 1 (2026-10-06, build 202610061819)

The game ran fine on the Switch. From the player and debug.log:

- **Menus were slow.** The script took 7.9 to 9.6 ms of an update for half a minute (up to 465
  of 479 updates more than 20 ms apart: about 48 fps), on the level selection's 47 buttons;
  levels cost 0.5 to 0.8 ms. Two causes: the scan's `child()` fell back to the game's
  `getChild`, which walks the whole tree for a name that is not a direct child -- `gameHud`
  and `LevelEnd` on every menu screen, the main menu's sliders four more times -- every
  update; and every update scanned every frame and formatted every item's line again. Now
  lookups are direct children only (the sliders and their buttons remembered by the scan),
  and a full scan runs only when the screen may have changed (`LSC.quick`: the root, its
  children and the one on top, the level and episode, the pause page, the level's menu, the
  main menu's sliders), for a moment after a button press or a touch, and twice a second;
  the updates between move each item with the frames above it and its own place (world
  buttons follow the camera), measure the focused one again, and remake only the lines that
  changed; a button's priority, key and sprite name are worked out once per name. In levels
  the game's `isLevelEnded` (a whole-tree `getChild('LevelEnd')`, twice an update) is a
  two-level lookup, a frame's modal class is remembered, and the stick camera returns at once
  while the stick rests. Ryujinx (as fast as the Switch here): the level selection 0.7 ms an
  update between full scans (7 to 8 ms, every 2 s), a level about 0.5 ms.
- **The shop said $0.00.** The player wants FREE. The price font (FONT_SW_PRICE) has no F
  (its sheet: `8$ERU4E3 U 9650€127£`), so a price label reading FREE takes the basic font
  (`getFontBasic`, the shop's UNLOCKED label's) before it is measured: `ui.Text.clip` wrapped
  (the shop's items, the in-level power-up offer and the purchase windows all clip after
  setting the text).
- **The aimed power's hand started at the bird** (round 3: now the middle of the screen) -- at the slingshot, as the power is ready the
  moment the bird is shot -- and had to be pushed all the way to the targets. It starts in
  front of the slingshot now, along the shot (a fifth of the screen width ahead, where the
  bird is heading; a little ahead of the bird if it is further on), on the screen and below
  the HUD (`aim_hand_start`, absw_input.c).
- **debug.log was full of `[signal] handler for 13` lines**: libcurl sets and resets SIGPIPE
  around each request to Rovio's servers (Toons TV, ads, the cross promotion: they fail
  offline every minute or so). SIGPIPE is kept quietly in the port's import overlay
  (`absw_stdio.c`, as Seasons' port does).

## Hardware round 2 (2026-10-06, build 202610062003)

Gameplay was fine. From the player and two photos of the episode selection:

- **The world select stopped at each world.** A push moved the focus to the next world's card,
  off the screen, and the page turned to it in 0.6 s; the next push waited for the turn to
  rest (`CP.flip`: one turn at a time). Now the episodes are Space's carousel (`GL` in
  absw_ctl.lua, `spin_due` in absw_input.c): a push turns at once (0.34 s); held, the pushes
  come after 300 ms and then sooner, down to one every 180 ms after 1.2 s, each turn lasting
  twice the time since the last (200..400 ms); a push while it moves goes a world past the last
  one asked for (at most two ahead of the view) and starts at the speed the view has (a cubic
  Hermite from that speed to rest), so the worlds glide by. The view is the cameras' slider
  moved across pairs with `changeCameras`, as a swipe does. A while it turns waits and presses
  the world once it rests (held if A still is). The report's shape +4 marks the world in the
  middle (`AbswItem.centre`), flag 512 the glide.
- **No ring on the world select** (the world in the middle is big and centred, as Space's).
- **Nags off**: Yoda's "use a power-up" popup (PowerupIAPPopup), pushed when a level is
  restarted `getCurrentPupuFrequency()` times in a row, never comes (`OX.no_nags`). The game's
  other popups need a press (the shop, the Crimson prompt) or are debug only; the rating dialog
  is answered by absw_dialog.c.
- **The Emperor advert is not a stop** (it stays in the background; a tap still opens it).
- Found on the way: the update's cache of the game's globals kept `currentCamera` from before
  `changeCameras` (a page turn needing a new pair of cameras started an update late); the
  quick state's 13th entry (the episodes' page) was not compared. A page of cameras turning
  moves every button: two updates of three, the light pass moves only the focused one (Ryujinx:
  a level selection's turns 1.9 ms an update, from 3.2 to 3.7 on the Switch).

## Hardware round 3 (2026-10-06, build 202610062252)

- **Graphic glitches going forward on the carousel** (backward was fine). A per-frame trace in
  Ryujinx showed it: each time the view crossed into the next pair of cameras going forward,
  one frame was drawn a whole world back (x 1522.7, then 1058.8, then 1532.1). doItAllCamera
  takes the pair (getTempBirdCamera / getTempCastleCamera) as it starts and reads
  `cameraAnimationSlider` later, and this script runs from a math call that can come in
  between: the pair changed there was drawn as the old pair at the new slider. Now every move
  the controller makes to the cameras (the carousel's glide, a level selection's page turn) is
  made at the start of the camera function: while the controller turns the cameras,
  `cameraFunction` is the script's `CW.fn`, which applies the turn (`GL.apply` / `CP.apply`)
  and then calls doItAllCamera; the script's update only gives a turn up (another screen, a
  finger, the game's own camera function back). The trace afterwards: 1522.7, 1525.2,
  1532.3. `tests/ctl_test.lua` runs the script inside a fake camera function that takes the
  pair first: the view never steps back going forward, nor forward going back (the round 2
  script fails both).
- **The Emperor is gone**: `g_ShowSWIIpromo` false (EpisodeSelectionFrame makes and animates
  the hologram only with it), one already showing hidden.
- **The aimed power's hand starts in the middle of the screen** (round 2's start, in front of
  the slingshot along the shot, was too high): every part of the screen is as near.
- **A purchase shows**: the game has no popup of its own for one (on Android the store's
  payment sheet was the feedback), so a Mighty Falcon or power-up pack bought opens the game's
  reward popup (RewardPopup, the story's free Falcons' one): "Thank you!"
  (`TEXT_LIKE_CONFIRMED_TITLE`), the pack's shop picture (re-centred after the popup's layout:
  the shop's pictures have their pivot at a corner) and its count, the check button to close
  it (`OX.bought_popup`). The popup pauses the game while it shows and lets it go on when it
  closes; a pause it found (a level's shop) is kept. Episodes bought keep the game's own flow.
  With the shop open GameScene draws the shop alone (`drawTarget`): the first try's popup took
  the touches but was never drawn (the player watched the Ryujinx run and saw nothing), so the
  scene draws everything while the popup shows and the shop alone again once it closes.

## Hardware round 4 (2026-10-07, build 202610062347)

The purchase popup works on the Switch (photos). Two things:

- **The count was twice**: the shop's pictures carry it ("x50", "x140 each"), so the popup's
  own count text (`falconMultiplier`) is empty and the picture is centred under the title.
- **The ring reached the check button late**: RewardPopup's parts show at the end of its slide,
  one level below the frame on top, which the quick state did not watch -- the next full scan
  came up to 2 s later. The quick state now counts the parts of a small modal frame on top (one
  or two children: a popup, not the shop) too. `ctl_test.lua`: a popup's button shown 40
  updates after the popup is seen within 2 updates (the round 3 script: not within 10).

## Status (2026-10-07)

Round 4 built; host tests pass (73 checks); Ryujinx: the popup's picture centred (548..733 on a
1280 screen), its check button the only stop 1.5 s after the purchase. Awaiting the next
hardware test.
