/* port_config.h -- Angry Birds Star Wars' settings for the android32
 * runtime.
 *
 * Macros only: the runtime's C files, its assembly and the launcher all read
 * this (runtime/source/rt_settings.h). What each setting does is next to its
 * default in the runtime; runtime/docs/ lists them all. MIT.
 */
#ifndef PORT_CONFIG_H
#define PORT_CONFIG_H

/* ------------------------------------------------------------------ the game */
#define PORT_TITLE    "Angry Birds Star Wars"
#define PORT_NAME     "abstarwars_nx"
#define PORT_PACKAGE  "com.rovio.angrybirdsstarwars.ads.iap"
#define PORT_BANNER   "abstarwars_nx: Angry Birds Star Wars (Rovio Fusion engine, armeabi-v7a)"

/* The APK, by what is in it (any name): it holds Star Wars' library. Of
 * several, the free edition's package (com.rovio.angrybirdsstarwars.ads.iap:
 * "AB Star Wars Refixed 1.3", 1.5.11) first. It becomes game.apk, as in the
 * other ports (the one there before game.apk.previous, other copies
 * *.unused); .setup goes by the entries' CRCs. */
#define PORT_APK_DESC "Angry Birds Star Wars 1.5.11 (com.rovio.angrybirdsstarwars.ads.iap, armeabi-v7a)"
#define PORT_APK_ROLES                                                                              \
  {.what = "the game", .name = "game.apk",                                                        \
   .need = (const char *const[]){"lib/armeabi-v7a/libAngryBirdsStarWars.so", NULL},               \
   .package = "com.rovio.angrybirdsstarwars.ads.iap", .flags = RT_APK_PACKAGE_BONUS | RT_APK_ADOPT}
#define PORT_LAUNCHER_START_NOTE "(the first start unpacks the game's library from the APK)"

/* ------------------------------------------------------------------ libc */
#define RT_PROC_COMM "com.rovio.angry" /* /proc/self/stat's comm: the package, cut at 15 */

/* ------------------------------------------------------------------ input */
#define RT_PAD_MAX_PLAYERS 1

#endif
