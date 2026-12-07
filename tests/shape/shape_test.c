/* shape_test.c -- absw_shape.c's KA3D index and outlines, on the host, over
 * the APK's unzipped assets/ (tests/shape/run.sh). */
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "switch.h"
int absw_verbose = 1;
static const char *g_assets;
const char *dcr_game_root(void) { return getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp"; }
void *absw_native(const char *s) { (void)s; return NULL; }
void *absw_asset_read(const char *name, size_t *len) {
  char p[1024];
  snprintf(p, sizeof p, "%s/%s", g_assets, name);
  FILE *f = fopen(p, "rb");
  if (!f)
    return NULL;
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  fseek(f, 0, SEEK_SET);
  void *b = malloc((size_t)n + 1);
  fread(b, 1, (size_t)n, f);
  fclose(f);
  *len = (size_t)n;
  return b;
}
int absw_asset_exists(const char *name) {
  char p[1024];
  struct stat st;
  snprintf(p, sizeof p, "%s/%s", g_assets, name);
  return stat(p, &st) == 0;
}
static int walk(const char *rel, const char *prefix, const char *suffix, void (*fn)(const char *, void *), void *ud) {
  char p[1024];
  snprintf(p, sizeof p, "%s/%s", g_assets, rel);
  DIR *d = opendir(p);
  int n = 0;
  if (!d)
    return 0;
  struct dirent *e;
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.')
      continue;
    char r[1024];
    snprintf(r, sizeof r, "%s/%s", rel, e->d_name);
    char full[1024];
    snprintf(full, sizeof full, "%s/%s", g_assets, r);
    struct stat st;
    stat(full, &st);
    if (S_ISDIR(st.st_mode)) {
      n += walk(r, prefix, suffix, fn, ud);
    } else {
      size_t l = strlen(r), pl = strlen(prefix), sl = strlen(suffix);
      if (l >= pl + sl && !strncmp(r, prefix, pl) && !strcmp(r + l - sl, suffix)) {
        fn(r, ud);
        n++;
      }
    }
  }
  closedir(d);
  return n;
}
int absw_assets_list(const char *prefix, const char *suffix, void (*fn)(const char *, void *), void *ud) {
  return walk("data", prefix, suffix, fn, ud);
}
#define be32 png_be32
#include "absw_png.c"
#undef be32
#include "absw_shape.c"

/* the outline drawn over the sprite's alpha, 48 columns wide */
static void draw(const Spr *s) {
  int w = s->w, h = s->h;
  uint8_t *a = s->sheet >= 0 ? sprite_alpha(s) : compo_alpha(s, &w, &h);
  if (!a || !s->shape)
    return;
  const int cols = 48, rows = (int)(48.0f * h / w / 2.0f) + 1;
  char grid[64][49];
  for (int r = 0; r < rows && r < 64; r++) {
    for (int c = 0; c < cols; c++) {
      int x = c * w / cols, y = r * h / rows;
      grid[r][c] = a[y * w + x] >= 128 ? '#' : a[y * w + x] > 0 ? '.' : ' ';
    }
    grid[r][cols] = 0;
  }
  for (int i = 0; i < s->shape->n; i++) {
    int c = (int)(s->shape->pt[i][0] * cols), r = (int)(s->shape->pt[i][1] * rows);
    if (c >= 0 && c < cols && r >= 0 && r < rows && r < 64)
      grid[r][c] = 'o';
  }
  for (int r = 0; r < rows && r < 64; r++)
    printf("    |%s|\n", grid[r]);
  free(a);
}

int main(int argc, char **argv) {
  g_assets = argv[1];
  int files[2] = {0, 0};
  g_mask = 0;
  rehash();
  absw_assets_list("data/images/", ".dat", index_dat, files);
  printf("%d sprites in %d sheets (%d sprite files, %d composite files)\n", g_nspr, g_nsheets, files[0], files[1]);
  int fails = 0;
  for (int k = 2; k < argc; k++) {
    int i = find(argv[k]);
    if (i < 0) {
      printf("%s: not indexed\n", argv[k]);
      fails++;
      continue;
    }
    Spr *s = &g_spr[i];
    compute(i);
    printf("%s: %s, %dx%d pivot %d,%d sheet %s prio %d -> %s\n", argv[k], s->sheet >= 0 ? "sprite" : "composite",
           s->w, s->h, s->px, s->py, s->sheet >= 0 ? g_sheets[s->sheet] : "-", s->prio,
           s->state == 2 ? "outline" : "none");
    if (s->state == 2)
      draw(s);
    else
      fails++;
  }
  return fails ? 1 : 0;
}
