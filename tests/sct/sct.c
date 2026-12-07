#include <math.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
typedef uint64_t u64; typedef uint32_t u32;
#define debugPrintf printf
static u64 g_now = 1000;
static u64 armGetSystemTick(void) { return g_now; }
static u64 armTicksToNs(u64 t) { return t; }
static int absw_surface_w(void) { return 1280; }
static int absw_surface_h(void) { return 720; }
#include "absw.h"
static AbswLuaState g_st;
int absw_verbose = 1; /* (the [nav] lines, as with [debug] log_lua) */
#include "state.inc"
#include "menus.inc"
static void item(AbswLuaState *st, int id, float x, float y, int key, int vis, int dis, int prio) {
  AbswItem *it = &st->items[st->nitems++];
  memset(it, 0, sizeof *it);
  it->x = x - 40, it->y = y - 40, it->w = 80, it->h = 80, it->ax = x, it->ay = y;
  it->id = id, it->key = key, it->vis = vis, it->disabled = dis, it->prio = prio;
}
static void screen(AbswLuaState *st, const char *sig, int flags) { memset(st, 0, sizeof *st); snprintf(st->sig, sizeof st->sig, "%s", sig); st->flags = flags; }
static void show(const AbswLuaState *st, const char *what) {
  if (strcmp(st->sig, S.sig)) screen_changed(st);
  printf("  -> %s: focus id %d\n", what, S.focus_on ? S.fitem.id : -1);
}
int main(void) {
  AbswLuaState st;
  /* episode page: 5 episodes (keys 100..104), first visit */
  screen(&st, "eps/x", ABSW_FLAG_PAGED);
  for (int i = 0; i < 5; i++) item(&st, 10 + i, 200 + i * 215, 360, 100 + i, 1, 0, 3);
  show(&st, "episodes, first time");
  /* the player moves to episode 3 (id 12) and presses it */
  focus_set(&st, 2); g_now += 100; remember_used(102); g_pressed_id = 12; g_pressed_role = 0; g_pressed_at = g_now;
  g_now += 100;
  /* the level select, first time: levels 1..9 (keys 200..208), 1-6 open, 6 newest (prio 6) */
  AbswLuaState lv; screen(&lv, "lvl/y", ABSW_FLAG_PAGED);
  for (int i = 0; i < 9; i++) item(&lv, 30 + i, 100 + (i % 7) * 170, i < 7 ? 120 : 290, 200 + i, 1, i >= 6, i == 5 ? 6 : i >= 6 ? 0 : 3);
  show(&lv, "levels, first time (want 35 = level 6)");
  /* press level 4 (id 33), play it, then next level 5 (key 204) */
  focus_set(&lv, 3); g_now += 100; remember_used(203); g_now += 100;
  AbswLuaState lev; screen(&lev, "busy", 0); /* (in the level: S.sig cleared) */
  mem_save(); S.focus_on = 0; S.sig[0] = 0;
  g_now += 100; remember_used(203); g_now += 100; remember_used(204); /* next level */
  g_now += 100;
  show(&lv, "levels after playing 4 then 5 (want 34 = level 5)");
  /* the player looks at level 2 (id 31), goes back with B */
  focus_set(&lv, 1); g_now += 100; g_pressed_id = 0;
  show(&st, "episodes back from the levels (want 12 = episode 3)");
  /* the player looks at episode 5 (id 14), then B to the main menu */
  focus_set(&st, 4); g_now += 100;
  AbswLuaState mm; screen(&mm, "main/-", 0);
  item(&mm, 1, 640, 378, 1, 1, 0, 8); item(&mm, 2, 640, 668, 2, 1, 0, 1);
  show(&mm, "main menu");
  g_now += 100; remember_used(1); g_now += 100; /* Play */
  show(&st, "episodes from the main menu (want 14 = episode 5, the one last looked at)");
  /* another world, whose level select has a key of no world played -- and a locked level with an old key */
  AbswLuaState w2; screen(&w2, "w2/z", ABSW_FLAG_PAGED);
  for (int i = 0; i < 9; i++) item(&w2, 60 + i, 100 + (i % 7) * 170, i < 7 ? 120 : 290, 300 + i, 1, i >= 6, i == 5 ? 6 : i >= 6 ? 0 : 3);
  w2.items[7].key = 204; /* a locked level sharing an old key */
  show(&w2, "another world, first time (want 65 = its level 6, not the locked one)");
  /* back into the first world (levels 4 and 5 played before); the ring moves onto locked level 8 (id 37); B out; back in */
  g_now += 100;
  show(&lv, "levels again (want 31 = level 2, looked at when left)");
  focus_set(&lv, 7); g_now += 100;
  show(&st, "episodes");
  g_now += 100; remember_used(102); g_now += 100; /* the same episode pressed */
  show(&lv, "levels after leaving on a locked level (want 35 = level 6, the newest open)");
  /* golden eggs after pushes past the episode page's last card: a page turn
   * was waiting; the first egg (prio 9) off the screen is the focus, and
   * nothing of the old screen's turn is left */
  S.repage = g_now; S.hidden_since = g_now;
  AbswLuaState ge; screen(&ge, "ge/q", ABSW_FLAG_PAGED);
  item(&ge, 90, 54, 673, 900, 1, 0, 1);
  item(&ge, 91, -1552, 394, 901, 0, 0, 9);
  item(&ge, 92, -140, 461, 902, 0, 0, 3);
  show(&ge, "golden eggs after pushes (want 91, no page turn waiting)");
  printf("  repage %llu hidden_since %llu key_restored %d\n", (unsigned long long)S.repage, (unsigned long long)S.hidden_since, S.key_restored);
  if (S.fitem.id != 91 || S.repage || S.hidden_since || !S.key_restored) { printf("FAIL\n"); return 1; }
  return 0;
}
