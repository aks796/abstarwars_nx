/* absw_main.c -- Angry Birds Star Wars' part of the boot (the
 * runtime's main.c runs the rest: runtime/source/main.c).
 *
 * port_load() goes from the APK to the game's first code: the library and
 * classes.txt unpacked when needed, the APK's assets indexed, the library
 * loaded and bound (absw_loader.c, which also installs the Lua bridge).
 * port_run() runs the engine's constructors, then JNI_OnLoad and the activity
 * (absw_boot.c). MIT.
 */
#include <stdio.h>

#include "absw.h"
#include "config.h"
#include "dcr_path.h"
#include "dcr_setup.h"
#include "error.h"

const char *port_apk_help(void) {
  return "Copy the APK of Angry Birds Star Wars 1.5.11\n"
         "(com.rovio.angrybirdsstarwars.ads.iap, armeabi-v7a) into that folder, under\n"
         "any name: it is renamed game.apk. The game reads its data from it, and its\n"
         "library is unpacked from it on the first launch.";
}

/* The runtime's default would run the shared audout test; absw_audio.c has
 * its own output (it pulls the engine's mixer and resamples), tested the
 * same way. */
void port_audio_selftest(void) { absw_audio_selftest(); }

int port_load(const char *apk) {
  /* libAngryBirdsStarWars.so and classes.txt, from the APK when they are
   * missing or it has changed (absw_setup_plan.c) */
  dcr_setup_from_apk(apk);
  if (absw_assets_init(apk) != 0)
    fatal_error("Could not read the game's files from %s.\n\n"
                "Is it the APK of Angry Birds Star Wars (it must hold assets/data/...)?",
                apk);
  /* the edition's first-run save (Path of the Jedi and the Bounty Missions
   * owned), as its Java restores it: before the engine reads the saves */
  absw_saves_restore();
  if (absw_load_module() != 0)
    fatal_error("Could not load the game library from %s.\n\n"
                "It is unpacked from the APK (lib/armeabi-v7a/) on launch: delete\n"
                ABSW_LIB_GAME " and .setup there to unpack it again.",
                dcr_game_root());
  return 0;
}

/* System.loadLibrary: the engine's constructors, then (absw_boot.c)
 * JNI_OnLoad and the activity. */
void port_run(void) {
  absw_run_constructors();
  absw_boot_run();
}
