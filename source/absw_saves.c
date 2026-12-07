/* absw_saves.c -- the edition's first-run save.
 *
 * "AB Star Wars Refixed 1.3" unlocks the two paid episodes (Path of the Jedi
 * and the Bounty Missions) with a save made in advance: on its first start
 * the APK's Java (com.savegame.SavesRestoringPortable.DoSmth, called from
 * App.onCreate) decrypts assets/data.save -- AES-128-CBC, PKCS#5, the key and
 * IV below (the Java's byte arrays) -- and unpacks the zip inside into the
 * app's internal storage, /data/data/<pkg>/: files/episodepurchases.lua (the
 * four purchase ids), files/highscores.lua (empty) and files/bi_data.lua
 * (analytics dates), each encrypted the way the game keeps its saves. It does
 * this once (SharedPreferences "savegame" / "notfirst").
 *
 * The port runs no Java, so it does the same here, before the engine starts:
 * once (data/.savegame_restored, as the preference), into data/ (the app's
 * /data/data/<pkg>). A file already there is kept -- a save brought from
 * elsewhere is never replaced by the edition's empty highscores. An APK
 * without data.save (Rovio's own) restores nothing. See
 * research/research_shop.md (1.4) and research_java.md. MIT.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#define MINIZ_NO_ZLIB_COMPATIBLE_NAMES
#include <miniz/miniz.h>

#include "absw.h"
#include "dcr_path.h"
#include "util.h"

int absw_aes_cbc_decrypt(const uint8_t *key, int keybits, const uint8_t iv_in[16], uint8_t *buf, size_t len);

static const uint8_t k_key[16] = {0x1e, 0x53, 0x04, 0x84, 0x69, 0x55, 0xcb, 0x71,
                                  0x36, 0x8a, 0x72, 0x54, 0x50, 0xfd, 0x26, 0xd3};
static const uint8_t k_iv[16] = {0xcb, 0xd9, 0x38, 0x27, 0x9f, 0xb9, 0x7a, 0x84,
                                 0x80, 0x35, 0x6c, 0x94, 0xb9, 0x91, 0xc2, 0x16};

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t rd32(const uint8_t *p) {
  return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

/* mkdir -p for the folders of path (not the last part) */
static void make_parents(const char *path) {
  char tmp[DCR_PATH_MAX];
  snprintf(tmp, sizeof tmp, "%s", path);
  for (char *s = tmp + 1; *s; s++)
    if (*s == '/') {
      *s = 0;
      mkdir(tmp, 0777);
      *s = '/';
    }
}

static int exists(const char *path) {
  struct stat st;
  return stat(path, &st) == 0;
}

/* one entry of the zip (its central directory record at cd) into data/ */
static int extract(const uint8_t *z, size_t zl, const uint8_t *cd, const char *dir, int *kept) {
  const unsigned method = rd16(cd + 10);
  const uint32_t csize = rd32(cd + 20), usize = rd32(cd + 24);
  const unsigned nl = rd16(cd + 28);
  const uint32_t lho = rd32(cd + 42);
  char name[256];
  if (nl == 0 || nl >= sizeof name || lho + 30 > zl || rd32(z + lho) != 0x04034b50u)
    return -1;
  memcpy(name, cd + 46, nl);
  name[nl] = 0;
  if (name[nl - 1] == '/' || strstr(name, "..") || name[0] == '/')
    return 0; /* a folder, or a path out of data/ */
  const size_t data = (size_t)lho + 30 + rd16(z + lho + 26) + rd16(z + lho + 28);
  if (data + csize > zl || usize > (16u << 20))
    return -1;
  char path[DCR_PATH_MAX];
  snprintf(path, sizeof path, "%s/%s", dir, name);
  if (exists(path)) {
    debugPrintf("[saves] %s is there already: kept\n", name);
    (*kept)++;
    return 0;
  }
  uint8_t *out = malloc(usize ? usize : 1);
  if (!out)
    return -1;
  size_t got;
  if (method == 0) {
    memcpy(out, z + data, usize);
    got = usize;
  } else if (method == 8) {
    got = tinfl_decompress_mem_to_mem(out, usize, z + data, csize, 0);
  } else {
    got = (size_t)-1;
  }
  if (got != usize) {
    free(out);
    debugPrintf("[saves] %s: could not be unpacked (method %u)\n", name, method);
    return -1;
  }
  make_parents(path);
  FILE *f = fopen(path, "wb");
  const int ok = f && fwrite(out, 1, usize, f) == usize;
  if (f)
    fclose(f);
  free(out);
  debugPrintf("[saves] %s: %s (%u bytes)\n", name, ok ? "written" : "could not be written", (unsigned)usize);
  return ok ? 1 : -1;
}

void absw_saves_restore(void) {
  const char *dir = dcr_data_dir();
  char mark[DCR_PATH_MAX];
  snprintf(mark, sizeof mark, "%s/.savegame_restored", dir);
  if (exists(mark))
    return;
  size_t len = 0;
  uint8_t *b = absw_asset_read("data.save", &len);
  /* (marked done first, as the Java does: whatever happens, only once) */
  make_parents(mark);
  FILE *m = fopen(mark, "w");
  if (m) {
    fputs("assets/data.save restored (the edition's first-run save)\n", m);
    fclose(m);
  }
  if (!b) {
    debugPrintf("[saves] the APK has no data.save: no save of the edition's to restore\n");
    return;
  }
  if (len < 32 || len % 16 || absw_aes_cbc_decrypt(k_key, 128, k_iv, b, len) != 0) {
    debugPrintf("[saves] data.save: not the edition's (%u bytes)\n", (unsigned)len);
    free(b);
    return;
  }
  const unsigned pad = b[len - 1];
  if (pad == 0 || pad > 16) {
    debugPrintf("[saves] data.save: does not decrypt (padding %u)\n", pad);
    free(b);
    return;
  }
  len -= pad;
  /* the zip's end record, then its central directory */
  long eocd = -1;
  for (long i = (long)len - 22; i >= 0 && i >= (long)len - 22 - 65535; i--)
    if (rd32(b + i) == 0x06054b50u) {
      eocd = i;
      break;
    }
  if (eocd < 0) {
    debugPrintf("[saves] data.save: no zip inside\n");
    free(b);
    return;
  }
  const unsigned count = rd16(b + eocd + 10);
  size_t cd = rd32(b + eocd + 16);
  int written = 0, kept = 0, failed = 0;
  for (unsigned i = 0; i < count; i++) {
    if (cd + 46 > len || rd32(b + cd) != 0x02014b50u) {
      failed++;
      break;
    }
    const int r = extract(b, len, b + cd, dir, &kept);
    if (r > 0)
      written++;
    else if (r < 0)
      failed++;
    cd += 46 + rd16(b + cd + 28) + rd16(b + cd + 30) + rd16(b + cd + 32);
  }
  free(b);
  debugPrintf("[saves] the edition's first-run save: %d file(s) written, %d kept, %d failed "
              "(Path of the Jedi and the Bounty Missions owned)\n",
              written, kept, failed);
}
