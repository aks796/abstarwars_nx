/* config.h -- Angry Birds Star Wars' own constants. The runtime's settings
 * (folder, package, screen size, the library's region) are in
 * port_config.h (runtime/source/rt_settings.h).
 *
 * Angry Birds Star Wars 1.5.11 (com.rovio.angrybirdsstarwars.ads.iap,
 * versionCode 151100; the "AB Star Wars Refixed 1.3" edition), armeabi-v7a.
 * Rovio's own "Fusion" C++ engine (Lua 5.1 + Box2D, GLES2), one native
 * library (Rovio's Jenkins job "abblack-android-dist"). MIT.
 */
#ifndef ABSW_CONFIG_H
#define ABSW_CONFIG_H

#include "rt_settings.h"

/* The game's library: libAngryBirdsStarWars.so 1.5.11's highest
 * p_vaddr+p_memsz is 0x9336b0 (~9.2 MB), in PORT_SO_REGION_BYTES (32 MB). */
#define ABSW_LIB_GAME     "libAngryBirdsStarWars.so"
#define ABSW_VERSION      "1.5.11"

#endif /* ABSW_CONFIG_H */
