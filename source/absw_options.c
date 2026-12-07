/* absw_options.c -- the game's settings file, the same for every APK.
 *
 * data/scripts/options.lua sets the game's build switches. The "Refixed 1.3"
 * edition ships it as plain Lua with ads, in-level ads and the Toons TV
 * channel off; Rovio's own 1.5.11 (the same game code: only the library's
 * symbol hash table differs) has the three on, and turns on code the port
 * never runs: the ad system and the channel button. Every other value is the
 * same in both. So the port serves the edition's settings for either APK,
 * and Rovio's APK plays as the edition does (minus the edition's extra
 * pictures and sounds, which are the game's files, not settings).
 *
 * The engine reads its scripts from its container: "\x89LZMA\r\n\x1a\n" and
 * an LZMA-alone stream (absw_lzenc.c), AES-256-CBC with the game's key, zero
 * IV, PKCS#7 padding. MIT.
 */
#include <stdlib.h>
#include <string.h>

#include "absw.h"
#include "util.h"

uint8_t *absw_lzma_alone(const uint8_t *in, size_t len, size_t *out_len); /* absw_lzenc.c */
int absw_aes_cbc_encrypt(const uint8_t *key, int keybits, const uint8_t iv_in[16], uint8_t *buf, size_t len);

#define OPTIONS_PATH "data/scripts/options.lua"

static const char k_options[] =
    "gamelua.channelEnabled = false\n"
    "gamelua.g_updateCheckEnabled = false\n"
    "gamelua.releaseBuild = true\n"
    "gamelua.g_use_ingame_ads = false\n"
    "gamelua.alwaysAllowGotoLevel = false\n"
    "gamelua.g_showTutorials = true\n"
    "gamelua.enableAssertions = false\n"
    "gamelua.gameId = \"abw\"\n"
    "gamelua.g_use_ads = false\n"
    "gamelua.showEditor = false\n"
    "gamelua.cheatsEnabled = false\n"
    "gamelua.applyChinaRestictions = false\n"
    "gamelua.isKorea = false\n"
    "gamelua.svnRevisionNumber = \"0\"\n"
    "gamelua.gameVersionNumber = \"1.5.11\"\n"
    "gamelua.customerString = \"googleplay\"\n"
    "gamelua.useMockAchievementLimits = false\n"
    "gamelua.g_registrationEnabled = false\n";

/* plain bytes -> the game's container (malloc()ed), or NULL */
static uint8_t *wrap(const uint8_t *in, size_t len, size_t *out_len) {
  static const uint8_t magic[9] = {0x89, 'L', 'Z', 'M', 'A', '\r', '\n', 0x1a, '\n'};
  size_t zl = 0;
  uint8_t *z = absw_lzma_alone(in, len, &zl);
  if (!z)
    return NULL;
  const size_t m = sizeof magic + zl, padded = (m / 16 + 1) * 16;
  uint8_t *c = malloc(padded);
  if (c) {
    memcpy(c, magic, sizeof magic);
    memcpy(c + sizeof magic, z, zl);
    for (size_t i = m; i < padded; i++)
      c[i] = (uint8_t)(padded - m);
    static const uint8_t iv[16];
    absw_aes_cbc_encrypt((const uint8_t *)"An8t3mn8U6spiQ0zHHr3a1loDrRa3mtE", 256, iv, c, padded);
    *out_len = padded;
  }
  free(z);
  return c;
}

void *absw_options_read(const char *name, size_t *len) {
  if (strcmp(name, OPTIONS_PATH))
    return NULL;
  size_t n = 0;
  uint8_t *c = wrap((const uint8_t *)k_options, sizeof k_options - 1, &n);
  if (!c)
    return NULL;
  static int logged;
  if (!logged++)
    debugPrintf("[assets] %s: the edition's settings (ads, in-level ads and Toons TV off) for any APK\n",
                OPTIONS_PATH);
  *len = n;
  return c;
}
