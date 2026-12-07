/* absw_shape.c -- the outline of a button's picture, for the focus ring.
 *
 * The ring around the focused button (absw_input.c) follows the button's own
 * shape: a level button's rounded square, an episode's card, a round button,
 * the back arrow. The shape comes from the button's sprite in the player's
 * APK, the way the game draws it:
 *
 *   - data/images/<set>/<GROUP>.dat (KA3D sprite files, as Angry Birds Space
 *     has them: big-endian chunks after "KA3D" + a 32-bit size) list each
 *     sheet's sprites in an SPRT chunk: per sheet its picture's file name and
 *     its sprites, each a name and x, y, w, h, pivot x, pivot y (16 bits
 *     each). <GROUP>_COMPOSPRITES.dat holds the sprites made of several (a
 *     COMP chunk: per composite its parts, each a sprite name and the offset
 *     of its pivot). Nothing is encrypted. The pictures are PNG, WebP or PVR
 *     (version 2: RGBA 4444 / 5551 / 8888 with alpha; RGB 565 and ETC1 have
 *     none), and a sheet's named file may be there under another of these
 *     extensions: the first that exists and has alpha is read.
 *   - A worker thread indexes every sheet's sprites once (sprite name ->
 *     sheet, rectangle), soon after start-up. A sprite's outline is worked
 *     out when a screen with it comes up (absw_input.c asks for every button
 *     of the screen; the focused one first): the sheet's alpha (the last
 *     few sheets are kept), the opaque part's box, then from its middle 64
 *     rays inward from beyond the box to the first opaque pixel (alpha >=
 *     128) -- the outline as a star around the middle, holes and inner
 *     details ignored -- smoothed once.
 *   - Each outline is also written to <game folder>/ring_outlines.bin and
 *     read back at the next start: a button seen once has its ring's shape
 *     at once from then on. A record keeps the sprite's size in its sheet:
 *     another APK's art is worked out again.
 *
 * Until an outline is there (absw_input.c holds the ring back a moment, then
 * draws the box's), and for a picture that is not a sprite of the APK's
 * sheets, the ring is the box's. Nothing of the game's art is kept or
 * written: only the 64 points. From Angry Birds Forever's port (abf_shape.c,
 * which read Classic's JSON sheets). MIT.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <switch.h>

#include "absw.h"
#include "dcr_path.h"
#include "util.h"

#define ALPHA_EDGE 128 /* opaque from here */

/* ------------------------------------------------------------ the index */
typedef struct {
  uint32_t hash;
  uint32_t name;         /* into g_pool */
  int16_t sheet;         /* plain sprite: its sheet; -1: a compo */
  uint8_t prio;          /* resolution set: 1280x800 over android_common over the rest */
  uint8_t state;         /* 0 not asked, 1 asked, 2 ready, 3 none */
  uint16_t x, y, w, h;   /* in the sheet */
  int16_t px, py;        /* pivot */
  uint32_t comp, ncomp;  /* compo: its parts in g_comp */
  AbswShape *shape;
} Spr;

typedef struct {
  uint32_t name; /* into g_pool: the part's sprite */
  float x, y, sx, sy;
} Part;

static Spr *g_spr;
static int g_nspr, g_capspr;
static uint32_t *g_tab, g_mask; /* open addressing: index + 1 */
static Part *g_comp;
static int g_ncomp, g_capcomp;
static char *g_pool;
static size_t g_npool, g_cappool;
static char (*g_sheets)[96]; /* the sheets' pictures, as their .dat names them */
static int g_nsheets, g_capsheets;

static Mutex g_lock;           /* the queue and the states */
static CondVar g_cv;
static int g_queue[256], g_qn;
static int g_ready;            /* the index is built (atomic) */
static int g_started;
static int g_no_thread;        /* the worker could not start: no outlines at all */
static Thread g_thread;

static uint32_t fnv(const char *s) {
  uint32_t h = 2166136261u;
  while (*s)
    h = (h ^ (uint8_t)*s++) * 16777619u;
  return h;
}

static uint32_t pool_add(const char *s, size_t n) {
  if (g_npool + n + 1 > g_cappool) {
    size_t cap = g_cappool ? g_cappool * 2 : 1 << 18;
    while (cap < g_npool + n + 1)
      cap *= 2;
    char *p = realloc(g_pool, cap);
    if (!p)
      return 0;
    g_pool = p, g_cappool = cap;
  }
  uint32_t off = (uint32_t)g_npool;
  memcpy(g_pool + off, s, n);
  g_pool[off + n] = 0;
  g_npool += n + 1;
  return off;
}

static int find(const char *name) {
  if (!g_tab)
    return -1;
  uint32_t hv = fnv(name);
  for (uint32_t h = hv & g_mask, k; (k = g_tab[h]) != 0; h = (h + 1) & g_mask)
    if (g_spr[k - 1].hash == hv && !strcmp(g_pool + g_spr[k - 1].name, name))
      return (int)k - 1;
  return -1;
}

static void rehash(void) {
  uint32_t cap = 1024;
  while (cap < (uint32_t)g_nspr * 2)
    cap <<= 1;
  free(g_tab);
  g_tab = calloc(cap, sizeof *g_tab);
  if (!g_tab)
    return;
  g_mask = cap - 1;
  for (int i = 0; i < g_nspr; i++) {
    uint32_t h = g_spr[i].hash & g_mask;
    while (g_tab[h])
      h = (h + 1) & g_mask;
    g_tab[h] = (uint32_t)i + 1;
  }
}

/* a new entry, or the one of that name if it has a lower priority (NULL:
 * keep the one there) */
static Spr *add_spr(const char *name, size_t n, int prio) {
  char tmp[96];
  if (n >= sizeof tmp)
    return NULL;
  memcpy(tmp, name, n);
  tmp[n] = 0;
  if ((uint32_t)g_nspr * 2 >= g_mask) {
    rehash();
    if (!g_tab)
      return NULL;
  }
  int i = find(tmp);
  if (i >= 0) {
    if (g_spr[i].prio >= prio)
      return NULL;
    g_spr[i].prio = (uint8_t)prio;
    return &g_spr[i];
  }
  if (g_nspr == g_capspr) {
    int cap = g_capspr ? g_capspr * 2 : 2048;
    Spr *p = realloc(g_spr, (size_t)cap * sizeof *p);
    if (!p)
      return NULL;
    g_spr = p, g_capspr = cap;
  }
  Spr *s = &g_spr[g_nspr];
  memset(s, 0, sizeof *s);
  s->hash = fnv(tmp);
  s->name = pool_add(tmp, n);
  s->prio = (uint8_t)prio;
  uint32_t h = s->hash & g_mask;
  while (g_tab[h])
    h = (h + 1) & g_mask;
  g_tab[h] = (uint32_t)g_nspr + 1;
  g_nspr++;
  return s;
}

/* ------------------------------------------------- the KA3D files */
static uint16_t be16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
static int16_t sbe16(const uint8_t *p) { return (int16_t)be16(p); }
static uint32_t be32(const uint8_t *p) {
  return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

/* which resolution set a file is from: the 720p screen's (1280x800) first,
 * the shared pictures next, the smaller sets only where nothing else has
 * the sprite (0: not a set of sprites) */
static int folder_prio(const char *path) {
  if (!strncmp(path, "data/images/1280x800/", 21))
    return 4;
  if (!strncmp(path, "data/images/android_common/", 27))
    return 3;
  if (!strncmp(path, "data/images/1024x600/", 21) || !strncmp(path, "data/images/854x480/", 20))
    return 2;
  if (!strncmp(path, "data/images/", 12))
    return 1;
  return 0;
}

static int add_sheet(const char *dir, size_t dl, const char *name, size_t n) {
  if (dl + 1 + n >= sizeof g_sheets[0])
    return -1;
  if (g_nsheets == g_capsheets) {
    int cap = g_capsheets ? g_capsheets * 2 : 128;
    void *p = realloc(g_sheets, (size_t)cap * sizeof g_sheets[0]);
    if (!p)
      return -1;
    g_sheets = p, g_capsheets = cap;
  }
  snprintf(g_sheets[g_nsheets], sizeof g_sheets[0], "%.*s/%.*s", (int)dl, dir, (int)n, name);
  return g_nsheets++;
}

static void add_part(Spr *s, const char *name, size_t n, float x, float y) {
  if (g_ncomp == g_capcomp) {
    int cap = g_capcomp ? g_capcomp * 2 : 1024;
    Part *p = realloc(g_comp, (size_t)cap * sizeof *p);
    if (!p)
      return;
    g_comp = p, g_capcomp = cap;
  }
  Part *pt = &g_comp[g_ncomp++];
  pt->name = pool_add(name, n);
  pt->x = x, pt->y = y;
  pt->sx = pt->sy = 1.0f;
  s->ncomp++;
}

/* SPRT: u16 sheets; each: u16 length + its picture's name, u16 sprites; each
 * sprite: u16 length + name, then x, y, w, h (u16) and the pivot (s16) */
static int walk_sprt(const char *dir, size_t dl, const uint8_t *b, size_t sz, int prio) {
  if (sz < 2)
    return 0;
  const int nsheets = be16(b);
  size_t q = 2;
  for (int k = 0; k < nsheets; k++) {
    if (q + 2 > sz)
      return 0;
    const size_t ln = be16(b + q);
    q += 2;
    if (q + ln + 2 > sz)
      return 0;
    const int sheet = add_sheet(dir, dl, (const char *)b + q, ln);
    q += ln;
    const int nspr = be16(b + q);
    q += 2;
    for (int i = 0; i < nspr; i++) {
      if (q + 2 > sz)
        return 0;
      const size_t l2 = be16(b + q);
      q += 2;
      if (q + l2 + 12 > sz)
        return 0;
      const uint8_t *r = b + q + l2;
      Spr *s = sheet >= 0 ? add_spr((const char *)b + q, l2, prio) : NULL;
      if (s) {
        s->sheet = (int16_t)sheet;
        s->x = be16(r), s->y = be16(r + 2), s->w = be16(r + 4), s->h = be16(r + 6);
        s->px = sbe16(r + 8), s->py = sbe16(r + 10);
        s->comp = s->ncomp = 0;
      }
      q += l2 + 12;
    }
  }
  return 1;
}

/* COMP: u16 version, u16 count; each: u16 length + name, u16 parts (each:
 * u16 length + its sprite's name, s16 x, s16 y: where its pivot goes), and
 * one more u16 */
static int walk_comp(const uint8_t *b, size_t sz, int prio) {
  if (sz < 4)
    return 0;
  const unsigned count = be16(b + 2);
  size_t q = 4;
  for (unsigned i = 0; i < count; i++) {
    if (q + 2 > sz)
      return 0;
    const size_t nl = be16(b + q);
    q += 2;
    if (q + nl + 2 > sz)
      return 0;
    const char *name = (const char *)b + q;
    q += nl;
    const unsigned parts = be16(b + q);
    q += 2;
    Spr *s = add_spr(name, nl, prio);
    if (s) {
      s->sheet = -1;
      s->comp = (uint32_t)g_ncomp;
      s->ncomp = 0;
    }
    for (unsigned k = 0; k < parts; k++) {
      if (q + 2 > sz)
        return 0;
      const size_t pl = be16(b + q);
      q += 2;
      if (q + pl + 4 > sz)
        return 0;
      if (s)
        add_part(s, (const char *)b + q, pl, (float)sbe16(b + q + pl), (float)sbe16(b + q + pl + 2));
      q += pl + 4;
    }
    q += 2;
    if (q > sz)
      return 0;
  }
  return 1;
}

static void index_dat(const char *path, void *ud) {
  int *count = ud; /* [0] sprite files, [1] composite files */
  const int prio = folder_prio(path);
  if (!prio)
    return;
  size_t len = 0;
  uint8_t *b = absw_asset_read(path, &len);
  if (!b)
    return;
  const char *slash = strrchr(path, '/');
  const size_t dl = slash ? (size_t)(slash - path) : 0;
  if (len >= 8 && !memcmp(b, "KA3D", 4)) {
    for (size_t p = 8; p + 8 <= len;) {
      const uint32_t sz = be32(b + p + 4);
      if (p + 8 + sz > len)
        break;
      if (!memcmp(b + p, "SPRT", 4) && walk_sprt(path, dl, b + p + 8, sz, prio))
        count[0]++;
      else if (!memcmp(b + p, "COMP", 4) && walk_comp(b + p + 8, sz, prio))
        count[1]++;
      p += 8 + sz;
    }
  }
  free(b);
}

/* ------------------------------------------------- the sheets' alpha */
typedef struct {
  int sheet, w, h;
  uint8_t *a;
  u64 used;
} Alpha;
static Alpha g_alpha[4];

/* A picture's alpha (w x h bytes, malloc()ed), or NULL when it has none
 * this can read:
 *   - PNG (absw_png.c);
 *   - PVR version 2 (the 52-byte header: height, width, flags whose low byte
 *     is the pixel type): RGBA 4444 (0x10: alpha in the low 4 bits of each
 *     little-endian 16-bit pixel), 5551 (0x11), 8888 (0x12); twiddled ones
 *     (flag 0x200) are not read; flag 0x10000 stores the rows upside down;
 *   - PVR version 3, uncompressed "rgba" 4444 / 8888;
 *   - WebP: decoded by the game library's own libwebp (WebPDecodeRGBA and
 *     WebPFree, exports of libAngryBirdsStarWars.so).
 * RGB 565 and ETC1 have no alpha (the ring keeps to the box). */
static uint8_t *picture_alpha(const uint8_t *d, size_t len, int *pw, int *ph) {
  int w = 0, h = 0;
  if (len > 8 && d[0] == 0x89 && d[1] == 'P' && d[2] == 'N' && d[3] == 'G') {
    uint8_t *rgba = absw_png_decode(d, len, &w, &h);
    if (!rgba)
      return NULL;
    uint8_t *a = malloc((size_t)w * (size_t)h);
    if (a)
      for (size_t i = 0, n = (size_t)w * (size_t)h; i < n; i++)
        a[i] = rgba[i * 4 + 3];
    free(rgba);
    *pw = w, *ph = h;
    return a;
  }
  if (len > 52 && !memcmp(d + 44, "PVR!", 4)) {
    uint32_t f[13];
    memcpy(f, d, sizeof f);
    const uint32_t type = f[4] & 0xff, flags = f[4];
    h = (int)f[1], w = (int)f[2];
    if (w <= 0 || h <= 0 || w > 8192 || h > 8192 || (flags & 0x200u) || f[0] < 52)
      return NULL;
    const int bpp = type == 0x10 || type == 0x11 ? 2 : type == 0x12 ? 4 : 0;
    const size_t n = (size_t)w * (size_t)h, off = f[0];
    if (!bpp || off + n * (size_t)bpp > len)
      return NULL;
    uint8_t *a = malloc(n);
    if (!a)
      return NULL;
    const uint8_t *px = d + off;
    const int flip = (flags & 0x10000u) != 0;
    for (int y = 0; y < h; y++) {
      const uint8_t *row = px + (size_t)(flip ? h - 1 - y : y) * (size_t)w * (size_t)bpp;
      uint8_t *out = a + (size_t)y * (size_t)w;
      for (int x = 0; x < w; x++) {
        if (type == 0x10)
          out[x] = (uint8_t)((row[x * 2] & 0x0f) * 17);
        else if (type == 0x11)
          out[x] = (row[x * 2] & 1) ? 255 : 0;
        else
          out[x] = row[x * 4 + 3];
      }
    }
    *pw = w, *ph = h;
    return a;
  }
  if (len > 52 && !memcmp(d, "PVR\x03", 4)) {
    uint32_t f[13];
    memcpy(f, d, sizeof f);
    /* f[2..3] the pixel format: channel letters, then their bits */
    const uint32_t chans = f[2], bits = f[3];
    h = (int)f[6], w = (int)f[7];
    const size_t off = 52 + (size_t)f[12];
    if (w <= 0 || h <= 0 || w > 8192 || h > 8192)
      return NULL;
    const size_t n = (size_t)w * (size_t)h;
    int bpp;
    if (chans == 0x61626772u && bits == 0x04040404u)
      bpp = 2; /* rgba 4444 */
    else if (chans == 0x61626772u && bits == 0x08080808u)
      bpp = 4; /* rgba 8888 */
    else
      return NULL;
    if (off + n * (size_t)bpp > len)
      return NULL;
    uint8_t *a = malloc(n);
    if (!a)
      return NULL;
    const uint8_t *px = d + off;
    for (size_t i = 0; i < n; i++)
      a[i] = bpp == 2 ? (uint8_t)((px[i * 2] & 0x0f) * 17) : px[i * 4 + 3];
    *pw = w, *ph = h;
    return a;
  }
  if (len > 16 && !memcmp(d, "RIFF", 4) && !memcmp(d + 8, "WEBP", 4)) {
    static uint8_t *(*dec)(const uint8_t *, size_t, int *, int *);
    static void (*wfree)(void *);
    if (!dec) {
      dec = (uint8_t * (*)(const uint8_t *, size_t, int *, int *)) absw_native("WebPDecodeRGBA");
      wfree = (void (*)(void *))absw_native("WebPFree");
    }
    if (!dec)
      return NULL;
    uint8_t *rgba = dec(d, len, &w, &h);
    if (!rgba || w <= 0 || h <= 0)
      return NULL;
    uint8_t *a = malloc((size_t)w * (size_t)h);
    if (a)
      for (size_t i = 0, n = (size_t)w * (size_t)h; i < n; i++)
        a[i] = rgba[i * 4 + 3];
    if (wfree)
      wfree(rgba);
    else
      free(rgba);
    *pw = w, *ph = h;
    return a;
  }
  return NULL;
}

/* A sheet's alpha: its picture as the .dat names it, else the same name with
 * the other extensions the APK keeps pictures under (a sheet names its .pvr
 * while the set has the .png, or both) -- the first one there with alpha. */
static const Alpha *sheet_alpha(int sheet) {
  Alpha *slot = &g_alpha[0];
  for (int i = 0; i < 4; i++) {
    if (g_alpha[i].a && g_alpha[i].sheet == sheet) {
      g_alpha[i].used = armGetSystemTick();
      return &g_alpha[i];
    }
    if (!g_alpha[i].a || g_alpha[i].used < slot->used)
      slot = &g_alpha[i];
  }
  static const char *const k_ext[] = {NULL, ".png", ".webp", ".pvr"};
  char path[sizeof g_sheets[0] + 8];
  uint8_t *a = NULL;
  int w = 0, h = 0;
  for (unsigned k = 0; k < sizeof k_ext / sizeof k_ext[0] && !a; k++) {
    snprintf(path, sizeof path, "%s", g_sheets[sheet]);
    if (k_ext[k]) {
      char *dot = strrchr(path, '.');
      char *slash = strrchr(path, '/');
      if (!dot || (slash && dot < slash) || !strcmp(dot, k_ext[k]))
        continue;
      snprintf(dot, sizeof path - (size_t)(dot - path), "%s", k_ext[k]);
    }
    if (!absw_asset_exists(path))
      continue;
    size_t len = 0;
    uint8_t *data = absw_asset_read(path, &len);
    a = data ? picture_alpha(data, len, &w, &h) : NULL;
    free(data);
  }
  if (!a)
    return NULL;
  free(slot->a);
  slot->sheet = sheet, slot->w = w, slot->h = h, slot->a = a, slot->used = armGetSystemTick();
  return slot;
}

/* ------------------------------------------------- the outline */
/* The outline of the opaque part of a w x h alpha picture, as ABSW_SHAPE_N
 * points in 0..1 of the picture. */
static int outline(const uint8_t *a, int w, int h, AbswShape *out) {
  int x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++)
      if (a[y * w + x] >= ALPHA_EDGE) {
        if (x < x0)
          x0 = x;
        if (x > x1)
          x1 = x;
        if (y < y0)
          y0 = y;
        if (y > y1)
          y1 = y;
      }
  if (x1 < 0)
    return 0;
  const float cx = (float)(x0 + x1 + 1) * 0.5f, cy = (float)(y0 + y1 + 1) * 0.5f;
  const float hx = (float)(x1 - x0 + 1) * 0.5f, hy = (float)(y1 - y0 + 1) * 0.5f;
  float px[ABSW_SHAPE_N], py[ABSW_SHAPE_N];
  for (int i = 0; i < ABSW_SHAPE_N; i++) {
    const float th = (float)i * 6.2831853f / ABSW_SHAPE_N;
    const float dx = cosf(th) * hx, dy = sinf(th) * hy;
    const float len = sqrtf(dx * dx + dy * dy);
    const float dt = len > 0.5f ? 0.5f / len : 1.0f;
    float hit = 0.0f;
    for (float t = 1.5f; t > 0.0f; t -= dt) {
      const int ix = (int)floorf(cx + dx * t), iy = (int)floorf(cy + dy * t);
      if (ix < 0 || iy < 0 || ix >= w || iy >= h)
        continue;
      if (a[iy * w + ix] >= ALPHA_EDGE) {
        hit = t + dt * 0.5f;
        break;
      }
    }
    px[i] = cx + dx * hit, py[i] = cy + dy * hit;
  }
  /* smoothed once: no stair steps from single pixels */
  for (int i = 0; i < ABSW_SHAPE_N; i++) {
    const int p = (i + ABSW_SHAPE_N - 1) % ABSW_SHAPE_N, n = (i + 1) % ABSW_SHAPE_N;
    out->pt[i][0] = (0.25f * px[p] + 0.5f * px[i] + 0.25f * px[n]) / (float)w;
    out->pt[i][1] = (0.25f * py[p] + 0.5f * py[i] + 0.25f * py[n]) / (float)h;
  }
  out->n = ABSW_SHAPE_N;
  return 1;
}

/* a plain sprite's alpha, copied out of its sheet (NULL: no sheet) */
static uint8_t *sprite_alpha(const Spr *s) {
  if (s->sheet < 0 || s->w == 0 || s->h == 0)
    return NULL;
  const Alpha *al = sheet_alpha(s->sheet);
  if (!al || s->x + s->w > al->w || s->y + s->h > al->h)
    return NULL;
  uint8_t *a = malloc((size_t)s->w * s->h);
  if (!a)
    return NULL;
  for (int y = 0; y < s->h; y++)
    memcpy(a + (size_t)y * s->w, al->a + (size_t)(s->y + y) * al->w + s->x, s->w);
  return a;
}

/* a compo: its parts drawn into one alpha picture the size of their union */
static uint8_t *compo_alpha(const Spr *s, int *ow, int *oh) {
  float bx0 = 1e9f, by0 = 1e9f, bx1 = -1e9f, by1 = -1e9f;
  int parts[16], np = 0;
  for (uint32_t k = 0; k < s->ncomp && np < 16; k++) {
    const Part *pt = &g_comp[s->comp + k];
    int i = find(g_pool + pt->name);
    if (i < 0 || g_spr[i].sheet < 0)
      continue;
    const Spr *c = &g_spr[i];
    const float sx = fabsf(pt->sx), sy = fabsf(pt->sy);
    const float x0 = pt->x - c->px * sx, y0 = pt->y - c->py * sy;
    if (x0 < bx0)
      bx0 = x0;
    if (y0 < by0)
      by0 = y0;
    if (x0 + c->w * sx > bx1)
      bx1 = x0 + c->w * sx;
    if (y0 + c->h * sy > by1)
      by1 = y0 + c->h * sy;
    parts[np++] = (int)k;
  }
  if (!np || bx1 - bx0 < 1 || by1 - by0 < 1 || bx1 - bx0 > 2048 || by1 - by0 > 2048)
    return NULL;
  const int w = (int)ceilf(bx1 - bx0), h = (int)ceilf(by1 - by0);
  uint8_t *a = calloc((size_t)w * h, 1);
  if (!a)
    return NULL;
  for (int j = 0; j < np; j++) {
    const Part *pt = &g_comp[s->comp + parts[j]];
    const Spr *c = &g_spr[find(g_pool + pt->name)];
    uint8_t *ca = sprite_alpha(c);
    if (!ca)
      continue;
    const float sx = fabsf(pt->sx), sy = fabsf(pt->sy);
    const float x0 = pt->x - c->px * sx - bx0, y0 = pt->y - c->py * sy - by0;
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        const int u = (int)((x - x0) / sx), v = (int)((y - y0) / sy);
        if (u < 0 || v < 0 || u >= c->w || v >= c->h)
          continue;
        const uint8_t val = ca[v * c->w + u];
        if (val > a[y * w + x])
          a[y * w + x] = val;
      }
    free(ca);
  }
  *ow = w, *oh = h;
  return a;
}

/* ------------------------------------------------- the outlines on the card */
/* <game folder>/ring_outlines.bin: "ABSWRNG1", then a record per sprite:
 *   u8 name length, the name, u32 check (plain: its w << 16 | h in the sheet;
 *   compo: 0xffff0000 | its number of parts), u8 n (0: no outline), n x
 *   (u16 x, u16 y) in 0..65535 of the picture. A later record of a name
 *   wins. */
#define CACHE_MAGIC "ABSWRNG1"

static uint32_t check_of(const Spr *s) {
  return s->sheet >= 0 ? (uint32_t)s->w << 16 | s->h : 0xffff0000u | (s->ncomp & 0xffff);
}

static void cache_path(char *out, size_t cap) { snprintf(out, cap, "%s/ring_outlines.bin", dcr_game_root()); }

/* the outlines the last runs worked out, onto the index (before it is
 * announced ready) */
static int cache_load(int *stale) {
  char path[DCR_PATH_MAX];
  cache_path(path, sizeof path);
  FILE *f = fopen(path, "rb");
  if (!f)
    return 0;
  fseek(f, 0, SEEK_END);
  long len = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *b = len > 8 && len < (8l << 20) ? malloc((size_t)len) : NULL;
  int n = 0;
  if (b && fread(b, 1, (size_t)len, f) == (size_t)len && !memcmp(b, CACHE_MAGIC, 8)) {
    size_t p = 8;
    while (p + 1 <= (size_t)len) {
      const size_t nl = b[p];
      if (p + 1 + nl + 5 > (size_t)len || nl == 0 || nl > 95)
        break;
      char name[96];
      memcpy(name, b + p + 1, nl);
      name[nl] = 0;
      p += 1 + nl;
      const uint32_t chk = (uint32_t)b[p] | (uint32_t)b[p + 1] << 8 | (uint32_t)b[p + 2] << 16 | (uint32_t)b[p + 3] << 24;
      const int np = b[p + 4];
      p += 5;
      if (np > ABSW_SHAPE_N || p + (size_t)np * 4 > (size_t)len)
        break;
      const int i = find(name);
      if (i >= 0 && check_of(&g_spr[i]) == chk) {
        Spr *s = &g_spr[i];
        if (np >= 3) {
          AbswShape *sh = s->shape ? s->shape : calloc(1, sizeof *sh);
          if (sh) {
            for (int k = 0; k < np; k++) {
              const uint8_t *q = b + p + (size_t)k * 4;
              sh->pt[k][0] = (float)(q[0] | q[1] << 8) / 65535.0f;
              sh->pt[k][1] = (float)(q[2] | q[3] << 8) / 65535.0f;
            }
            sh->n = np;
            s->shape = sh;
            s->state = 2;
          }
        } else {
          s->state = 3;
        }
        n++;
      } else {
        (*stale)++;
      }
      p += (size_t)np * 4;
    }
  }
  free(b);
  fclose(f);
  return n;
}

/* one more outline (or none) for the next runs */
static void cache_add(const Spr *s, const AbswShape *sh) {
  char path[DCR_PATH_MAX];
  cache_path(path, sizeof path);
  FILE *f = fopen(path, "ab");
  if (!f)
    return;
  if (ftell(f) == 0)
    fwrite(CACHE_MAGIC, 1, 8, f);
  const char *name = g_pool + s->name;
  const size_t nl = strlen(name);
  uint8_t rec[1 + 95 + 5 + ABSW_SHAPE_N * 4];
  if (nl == 0 || nl > 95) {
    fclose(f);
    return;
  }
  size_t k = 0;
  rec[k++] = (uint8_t)nl;
  memcpy(rec + k, name, nl);
  k += nl;
  const uint32_t chk = check_of(s);
  rec[k++] = (uint8_t)chk, rec[k++] = (uint8_t)(chk >> 8), rec[k++] = (uint8_t)(chk >> 16),
  rec[k++] = (uint8_t)(chk >> 24);
  const int np = sh ? sh->n : 0;
  rec[k++] = (uint8_t)np;
  for (int i = 0; i < np; i++) {
    for (int c = 0; c < 2; c++) {
      float v = sh->pt[i][c];
      v = v < 0 ? 0 : v > 1 ? 1 : v;
      const unsigned u = (unsigned)(v * 65535.0f + 0.5f);
      rec[k++] = (uint8_t)u, rec[k++] = (uint8_t)(u >> 8);
    }
  }
  fwrite(rec, 1, k, f);
  fclose(f);
}

static void compute(int idx) {
  Spr *s = &g_spr[idx];
  AbswShape *sh = calloc(1, sizeof *sh);
  int w = s->w, h = s->h, ok = 0;
  uint8_t *a = s->sheet >= 0 ? sprite_alpha(s) : compo_alpha(s, &w, &h);
  if (sh && a)
    ok = outline(a, w, h, sh);
  const int read = a != NULL;
  free(a);
  /* (a picture that could not be read stays unknown: no record) */
  const int known = ok || read;
  mutexLock(&g_lock);
  if (ok) {
    s->shape = sh;
    s->state = 2;
  } else {
    free(sh);
    s->state = 3;
  }
  mutexUnlock(&g_lock);
  if (known)
    cache_add(s, ok ? s->shape : NULL);
  ABSW_VLOG("[shape] %s: %s\n", g_pool + s->name, ok ? "outline ready" : "no outline (the ring keeps to its box)");
}

static void worker(void *arg) {
  (void)arg;
  const u64 t0 = armGetSystemTick();
  int files[2] = {0, 0};
  g_mask = 0;
  rehash();
  absw_assets_list("data/images/", ".dat", index_dat, files);
  debugPrintf("[shape] %d sprites in %d sheets (%d sprite files, %d composite files) indexed in %llu ms\n", g_nspr,
              g_nsheets, files[0], files[1],
              (unsigned long long)(armTicksToNs(armGetSystemTick() - t0) / 1000000ull));
  int stale = 0;
  const int kept = cache_load(&stale);
  if (kept || stale)
    debugPrintf("[shape] %d outlines from the last runs (ring_outlines.bin)%s\n", kept,
                stale ? " -- some for other art, worked out again" : "");
  __atomic_store_n(&g_ready, 1, __ATOMIC_RELEASE); /* the index, complete, before the flag */
  for (;;) {
    mutexLock(&g_lock);
    while (!g_qn)
      condvarWait(&g_cv, &g_lock);
    int idx = g_queue[0];
    memmove(&g_queue[0], &g_queue[1], sizeof g_queue[0] * (size_t)--g_qn);
    mutexUnlock(&g_lock);
    compute(idx);
  }
}

/* ------------------------------------------------- the API */
void absw_shape_init(void) {
  if (g_started)
    return;
  g_started = 1;
  mutexInit(&g_lock);
  condvarInit(&g_cv);
  /* the lowest priority the program may use (59: the NPDM allows 28..59;
   * round 3 asked for 60 and got no thread), on core 1: the index takes a
   * moment once, an outline a few hundred ms for a new sheet */
  Result rc = threadCreate(&g_thread, worker, NULL, NULL, 0x20000, 0x3B, 1);
  if (R_SUCCEEDED(rc))
    rc = threadStart(&g_thread);
  if (R_FAILED(rc)) {
    g_no_thread = 1;
    debugPrintf("[shape] no worker thread (0x%x): the focus ring keeps to the buttons' boxes\n", rc);
  }
}

int absw_shape_lookup(const char *name, int urgent, const AbswShape **out) {
  *out = NULL;
  if (!g_started || g_no_thread || !name || !name[0])
    return ABSW_SHAPE_NONE;
  if (!__atomic_load_n(&g_ready, __ATOMIC_ACQUIRE))
    return ABSW_SHAPE_PENDING; /* the index is still being built */
  const int i = find(name);
  if (i < 0)
    return ABSW_SHAPE_NONE;
  mutexLock(&g_lock);
  Spr *s = &g_spr[i];
  int r = ABSW_SHAPE_PENDING;
  if (s->state == 2) {
    *out = s->shape;
    r = ABSW_SHAPE_READY;
  } else if (s->state == 3) {
    r = ABSW_SHAPE_NONE;
  } else if (s->state == 0) {
    /* asked for: the focused button's goes first, a screen's others after */
    const int cap = (int)(sizeof g_queue / sizeof g_queue[0]);
    if (g_qn < cap) {
      s->state = 1;
      if (urgent) {
        memmove(&g_queue[1], &g_queue[0], sizeof g_queue[0] * (size_t)g_qn);
        g_queue[0] = i;
      } else {
        g_queue[g_qn] = i;
      }
      g_qn++;
      condvarWakeOne(&g_cv);
    }
  } else if (urgent) {
    /* already waiting: to the front */
    for (int k = 1; k < g_qn; k++)
      if (g_queue[k] == i) {
        memmove(&g_queue[1], &g_queue[0], sizeof g_queue[0] * (size_t)k);
        g_queue[0] = i;
        break;
      }
  }
  mutexUnlock(&g_lock);
  return r;
}

const AbswShape *absw_shape_get(const char *name) {
  const AbswShape *sh;
  absw_shape_lookup(name, 1, &sh);
  return sh;
}
