/* absw.h -- the Angry Birds Star Wars side of the port: the pieces that stand in
 * for the game's Java activity (com.rovio.fusion.App and its GLSurfaceView),
 * talking to each other. MIT. */
#ifndef ABSW_H
#define ABSW_H
#include <stddef.h>
#include <stdint.h>
#include "jni.h"
#include "so_util.h"

/* ---------------------------------------------------------- absw_loader.c */
extern so_module g_mod_game;
int absw_load_module(void);
void absw_run_constructors(void);
/* A JNI export of the engine ("Java_com_rovio_..."), NULL if absent. */
void *absw_native(const char *symbol);

/* ----------------------------------------------------------- absw_saves.c */
/* The edition's first-run save (assets/data.save), once, into data/. */
void absw_saves_restore(void);

/* ------------------------------------------------------------ absw_java.c */
/* The Java objects the engine is handed. */
extern JObj *g_activity, *g_asset_manager, *g_class_loader, *g_surface_view;
void absw_java_init(void);
const char *absw_locale(void); /* "en_US": the game's language */

/* ---------------------------------------------------------- absw_assets.c */
/* The APK's assets/ as an AAssetManager (AAssetManager_open & co). */
int absw_assets_init(const char *apk_path);
/* Whole file of assets/<name> into a new malloc()ed buffer (NULL if absent). */
void *absw_asset_read(const char *name, size_t *len);
int absw_asset_exists(const char *name); /* assets/<name> is in the APK */
/* every asset path starting with prefix and ending with suffix */
int absw_assets_list(const char *prefix, const char *suffix, void (*fn)(const char *name, void *ud), void *ud);
void absw_assets_report(void);

/* ------------------------------------------------------------- absw_egl.c */
/* EGL the way GLSurfaceView sets it up (ES 2, RGBA8888, depth, stencil) on
 * the default window; current on the calling thread. */
int absw_egl_init(void);
void absw_egl_swap(void);
/* com.rovio.fusion.EGLWrapper (absw_java.c calls these). */
void absw_eglw_init(void);
int absw_eglw_current(void);
int absw_eglw_create_shared(int parent);
void absw_eglw_destroy_shared(int idx);
int absw_eglw_register_thread(int idx);
void absw_eglw_unregister_thread(void);

/* ----------------------------------------------------------- absw_audio.c */
/* com.rovio.fusion.AudioOutput: the engine's mixer, pulled by us. */
void absw_audio_new(JObj *obj, int64_t handle, int rate, int channels, int bits, int bufsize);
int absw_audio_start(JObj *obj);
void absw_audio_stop(JObj *obj);
void absw_audio_pause(int paused); /* background: no pulls, silence out */
uint32_t absw_audio_mixes(void);
void absw_audio_selftest(void);

/* ------------------------------------------------------------ absw_boot.c */
int absw_boot_run(void);
void absw_request_exit(void);           /* App.quitRequested / the game quitting */
int absw_surface_w(void);
int absw_surface_h(void);
/* Globals.runOnGLThread / runOnAppThread: queued work for the engine's
 * update thread (it runs before the next nativeUpdate). */
void absw_post_update(void (*fn)(void *), void *arg);
int absw_is_multithreaded(void);
int absw_is_paused(void);               /* Globals.isPaused(): the activity is in the background */

/* ----------------------------------------------------------- absw_input.c */
void absw_input_init(void);
/* On the update thread, right before each nativeUpdate: controllers, touch
 * and the pointer, turned into the engine's touch and key events. */
void absw_input_update(void);
/* On the render thread, before each present: the focus ring, the pointer. */
void absw_input_draw(void);
/* The engine's input entry points (MyInputHandler.nativeInput & co). */
void absw_touch(int action, float x, float y, int id);
void absw_key(int keycode, int down);
/* absw_cursor.c's touches: 0 down, 1 up, 2 move */
void absw_input_syn(int phase, float x, float y);

/* ---------------------------------------------------------- absw_cursor.c */
/* The pointer: the game's own tutorial finger (TUTORIAL_FINGER_SLIDE, cut
 * from the player's APK), moved by a stick, touching with A. */
void absw_cursor_init(void);
void absw_cursor_show(float x, float y); /* bring it out at x, y */
void absw_cursor_hide(void);
int absw_cursor_visible(void);
void absw_cursor_pos(float *x, float *y);
/* Move it by (sx, sy) in -1..1 (up positive) times `speed`, drawn pressing
 * while `touch` (absw_input.c's own uses; the cursor controls themselves are
 * absw_cursor_step, declared in absw_input.c with the pad's types). */
void absw_cursor_update(float sx, float sy, int touch, float speed);
void absw_cursor_draw(void);
enum { ABSW_CURSOR_MENU, ABSW_CURSOR_LEVEL, ABSW_CURSOR_POINT }; /* which hand */
void absw_cursor_style(int style);
/* the aiming cursor: a flying bird's power aimed where it is used */
void absw_cursor_aim_start(float x, float y);
void absw_cursor_aim(float lsx, float lsy);
void absw_cursor_click(void);

/* ------------------------------------------------------------- absw_lua.c */
/* The controller script inside the game's Lua (see absw_lua.c). */
enum {
  ABSW_MODE_NONE = 0,  /* no game state seen (yet) */
  ABSW_MODE_MENU,      /* menus: buttons to focus */
  ABSW_MODE_AIM,       /* a level, a bird on the slingshot waiting for us */
  ABSW_MODE_FLIGHT,    /* a level, a bird in the air (A: its power, if unused) */
  ABSW_MODE_WAIT,      /* a level, nothing to aim (camera, birds hopping...) */
  ABSW_MODE_PAUSED,    /* the pause page */
  ABSW_MODE_ENDED,     /* the level's end screens */
};
/* a screen's buttons, every page of it (round 4 kept 48: a world of three
 * pages of levels has 65 and lost its first levels) */
#define ABSW_MAX_ITEMS 256
enum {
  ABSW_ROLE_BUTTON = 0, /* a button: a focus stop */
  ABSW_ROLE_BACK,       /* the screen's back / close button: a focus stop, and what B presses */
  ABSW_ROLE_PAGE_PREV,  /* the page arrows: what L / R press, not focus stops */
  ABSW_ROLE_PAGE_NEXT,
  ABSW_ROLE_TAB_PREV,   /* the page tabs either side of the page showing (the shop's power-up */
  ABSW_ROLE_TAB_NEXT,   /* icons): what L / R press, focus stops too */
};
typedef struct {
  float x, y, w, h;   /* screen pixels of the game's surface: its box */
  float ax, ay;       /* where to touch it */
  int round;          /* round (ring: a circle) or boxy (a rounded rectangle) */
  int strip;          /* a card on a strip (the episode strip): a push along it stays on it */
  int centre;         /* the world in the middle of the episodes' carousel: no ring; left / right
                         turn the carousel (ABSW_CMD_SPIN_*) */
  int disabled;       /* a locked or disabled button: focusable, never the first focus */
  int key;            /* the same button when its screen is made again (its name, hashed) */
  int prio;           /* how good a first focus it is */
  int id;             /* the same item across updates */
  int vis;            /* on the screen (0: on another page of a scrolling list) */
  int role;           /* ABSW_ROLE_* */
  int flip;           /* its picture drawn mirrored: 1 across, 2 up-down */
  char spr[40];       /* its picture's sprite ("" none): the ring's shape */
} AbswItem;
typedef struct {
  int valid;             /* the script ran in the game's state this frame */
  int mode;              /* ABSW_MODE_* */
  float scr_w, scr_h;    /* the game's screen (Lua screenWidth/Height) */
  float bird_x, bird_y;  /* the bird to grab, screen */
  float sling_x, sling_y;/* the slingshot's rest point, screen */
  float pull;            /* full pull, screen pixels */
  int special;           /* the flying bird's power is still unused (2: aimed where touched) */
  int aiming;            /* a bird is held (touch or ours) */
  char sig[32];          /* the screen or popup on top: changes with it */
  int fstate_id;         /* the focused item as last reported (0: none) ... */
  float fscale;          /* ... drawn at this scale now (a button held down shrinks) ... */
  float fpu, fpv;        /* ... about this point of its box (0..1) */
  int level_key;         /* in a level: its button's key on its world's page (0: none) */
  int flags;             /* ABSW_FLAG_* */
  int nitems;
  AbswItem items[ABSW_MAX_ITEMS];
  float tap_x, tap_y;    /* a HUD button to press (restart...) ... */
  uint32_t tap_seq;      /* ... new when this changes */
  uint32_t frame;        /* bumps every time the script reports */
} AbswLuaState;

enum {
  ABSW_FLAG_PAUSE_PAGE = 1, /* the pause page is on top: B does nothing there (+ resumes) */
  ABSW_FLAG_TURNING = 2,    /* a page of levels or episodes is moving: the ring holds still */
  ABSW_FLAG_MAIN_MENU = 4,  /* the main menu: B does not ask to quit */
  ABSW_FLAG_SIDE_OPEN = 8,  /* the main menu's options or links slider is open: B closes it */
  ABSW_FLAG_PAGED = 16,     /* the screen scrolls (episodes, levels, the shop's products) */
  ABSW_FLAG_REVEALING = 32, /* ... and is turning toward the focused button (pushes go on) */
  ABSW_FLAG_CREDITS = 64,   /* the credits: up / down scroll them (absw_lua_set_analog's y) */
  ABSW_FLAG_HUD_MENU = 128, /* a level's own menu (power-ups, the Mighty Falcon): - / B close it, + pauses */
  ABSW_FLAG_TAP_ANYWHERE = 256, /* a popup with no buttons: A taps it, as a finger anywhere does */
  ABSW_FLAG_GLIDING = 512,      /* the episodes' carousel is turning under the controller: A waits */
  ABSW_FLAG_FULL_SCAN = 1024,   /* (the script's own: this update scanned the menu in full -- the timing line) */
};

void absw_lua_install(void);          /* before the engine's Lua exists */
int absw_lua_active(void);            /* the bridge found the game's state */
void absw_lua_snapshot(AbswLuaState *out);
/* Requests for the script's next run (update thread). */
enum {
  ABSW_CMD_CAMERA_SLING = 1,  /* the slingshot view */
  ABSW_CMD_CAMERA_CASTLE,     /* the target view */
  ABSW_CMD_PAUSE,             /* the pause page, open / closed */
  ABSW_CMD_RESTART,           /* the level's restart */
  ABSW_CMD_PAGE_NEXT,         /* the scrolling page on screen: next ... */
  ABSW_CMD_PAGE_PREV,         /* ... previous */
  ABSW_CMD_POWERUPS,          /* a level's power-ups: open / fold them */
  ABSW_CMD_CLOSE_SIDE,        /* the main menu: close the open options / links slider */
  ABSW_CMD_CAMERA_DEFAULT,    /* the game's own camera again (following the bird, else the slingshot) */
  ABSW_CMD_SPIN_LEFT,         /* the episodes' carousel: the world before ... */
  ABSW_CMD_SPIN_RIGHT,        /* ... the next (with ABSW_CMD_ARG: the turn's time in ms) */
};
#define ABSW_CMD_ARG(cmd, n) ((cmd) + (n) * 256)
void absw_lua_command(int cmd); /* -1: the script's view into debug.log once */
/* the camera, per frame: the right stick (x, y; up positive) and the zoom
 * buttons (+1 in, -1 out) */
void absw_lua_set_analog(float x, float y, float zoom);
void absw_lua_frame_tick(void);                  /* once per update, before nativeUpdate */
void absw_lua_set_focus(int id);                 /* the focused item (0: none): its sprite reported */
void absw_lua_set_reveal(int id);                /* the item a push moved the focus onto, off the
                                                   screen: its page turns to it (0: none) */
void absw_lua_set_touching(int on);              /* a finger is on the screen (for the log) */
void absw_lua_note_input(void);                  /* a button (not a direction) was pressed */

/* ------------------------------------------------------------ absw_shape.c */
/* The outline of a sprite's opaque part (the focus ring follows it). */
#define ABSW_SHAPE_N 64
typedef struct {
  int n;
  float pt[ABSW_SHAPE_N][2]; /* in 0..1 of the sprite (x right, y down), around its middle */
} AbswShape;
void absw_shape_init(void);                   /* starts indexing the APK's sprite sheets */
enum { ABSW_SHAPE_NONE, ABSW_SHAPE_PENDING, ABSW_SHAPE_READY };
/* A sprite's outline: READY (*out set, kept for good), PENDING (being worked
 * out: asked for now, ahead of the others if urgent) or NONE (not a sprite
 * of the sheets, or no opaque part). */
int absw_shape_lookup(const char *sprite, int urgent, const AbswShape **out);
const AbswShape *absw_shape_get(const char *sprite); /* NULL: not (yet) known */

/* ---------------------------------------------------------- absw_overlay.c */
/* Drawing over the game's frame (GLES2, the engine's state kept). */
int absw_ov_begin(int w, int h);
void absw_ov_rect(float x, float y, float w, float h, uint32_t rgba);
void absw_ov_tri(const float *xy, uint32_t rgba); /* xy: three points */
void absw_ov_frame(float x, float y, float w, float h, float t, uint32_t rgba);
/* A ring of thickness t just outside the box: a rounded rectangle with corner
 * radius r, or (r < 0) the ellipse the box holds. */
void absw_ov_ring(float x, float y, float w, float h, float r, float t, uint32_t rgba);
/* A band along a closed outline: between pt + nm * off and pt + nm * (off + t)
 * (pt, nm: n points and their outward unit normals, x y pairs). */
void absw_ov_band(const float *pt, const float *nm, int n, float off, float t, uint32_t rgba);
/* A filled rounded rectangle. */
void absw_ov_rrect(float x, float y, float w, float h, float r, uint32_t rgba);
/* Pictures: an RGBA8 image made into a texture (render thread; 0 = failed),
 * drawn tinted by rgba (0xffffffff = as it is). */
unsigned absw_ov_texture(const uint8_t *rgba, int w, int h);
void absw_ov_image(unsigned tex, float x, float y, float w, float h, uint32_t rgba);
void absw_ov_text(float x, float y, float px, uint32_t rgba, const char *utf8);
float absw_ov_text_width(float px, const char *utf8);
void absw_ov_end(void);
/* The Switch's shared font (pl), rasterised by absw_font.c. */
int absw_font_init(void);
int absw_font_ready(void);
int absw_font_measure(float px, const char *utf8, int *w, int *left);
int absw_font_render_argb(float px, const char *utf8, uint32_t color, int outline,
                         uint32_t outline_color, uint32_t *out, int w, int h, int ascent);

/* PNG files (the pointer's picture): RGBA8, malloc()ed; NULL if not a PNG
 * this can read. */
uint8_t *absw_png_decode(const uint8_t *data, size_t len, int *w, int *h);

/* ----------------------------------------------------------- absw_dialog.c */
/* com.rovio.fusion.ShowAlertRunnable.showAlert: an alert of the game's
 * (errors, "rate the game"), shown by the port over the game; the answer
 * goes to ShowAlertResultRunnable.showAlertResultCallback. */
void absw_dialog_show(jlong owner, jlong listener, jint id, const char *title, const char *message,
                     const char *positive, const char *neutral, const char *negative);
int absw_dialog_active(void);
/* Controller/touch for an open dialog (absw_input.c). */
void absw_dialog_input(uint64_t down, int touch, float tx, float ty);
void absw_dialog_draw(void);

/* ------------------------------------------------------------- the log */
/* config.ini [debug] log_lua: the controls' moment-to-moment lines ([nav],
 * [input] focus, [level], each outline worked out, the 10-second figures)
 * go to debug.log only then, for bug reports. Set by absw_input_init. */
extern int absw_verbose;
#define ABSW_VLOG(...)                                                                                              \
  do {                                                                                                             \
    if (absw_verbose)                                                                                               \
      debugPrintf(__VA_ARGS__);                                                                                    \
  } while (0)

/* ------------------------------------------------------------- absw_test.c */
/* <game folder>/test_script.txt: timed inputs and pictures (unattended runs). */
void absw_test_init(void);
int absw_test_active(void);
int absw_test_apply(uint64_t *down, uint64_t *held, float *lsx, float *lsy, float *rsx, float *rsy, int *touch,
                   float *tx, float *ty);

/* ----------------------------------------------------------- absw_message.c */
/* A short line at the top of the screen for a few seconds (controls
 * switched, a hint). */
void absw_message(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
int absw_message_active(void);
void absw_message_draw(void);

#endif
