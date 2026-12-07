/* absw_stdio.c -- the port's overlays of the game's imports (port_imports):
 * fopen for the engine's C++ file streams, and a quiet SIGPIPE.
 *
 * Star Wars' engine reads /proc/meminfo and /proc/cpuinfo (and the CPU's
 * cpufreq files) as Seasons' does, which measures the device at start with
 * std::ifstream. The C++ library linked into the game (gnustl) opens a file
 * with fopen() and then reads it with read() on the FILE's descriptor --
 * bionic's fileno, inlined: the short at offset 14 of the FILE, which
 * newlib's FILE has at the same place. (Taken from Angry Birds Seasons'
 * port, abse_stdio.c, where this aborted the engine at nativeInit.)
 *
 * The runtime answers /proc/ files with a FILE of its own (funopen over one of
 * its in-memory descriptors), whose _file is -1: the stream's first read()
 * failed, gnustl threw ios_base::failure ("basic_filebuf::underflow error
 * reading the file") and nothing caught it -- abort() at nativeInit. (Angry
 * Birds Classic reads the same files only later, through stdio.)
 *
 * Here the game's fopen is the runtime's, and such a FILE is given its
 * descriptor (the cookie funopen was handed, first in newlib's own record) as
 * _file, so read() through fileno reaches the same in-memory
 * file (bionic_io.c serves read, lseek and close on it). Nothing else changes:
 * the FILE still reads through its own functions. A port-side overlay of the
 * import (port_imports, imports.h); the runtime itself is untouched. MIT.
 */
#include <stdint.h>
#include <stdio.h>

#include <string.h>

#include "bionic.h"
#include "dcr_path.h"
#include "imports.h"
#include "util.h"

void *b_fopen(const char *path, const char *mode); /* bionic_stdio.c */
int b_is_fake_fd(int fd);                          /* bionic_io.c */

/* The engine also reads the CPU's top clock (Seasons' scores the device
 * with it: NativePlatformScore leaves effects out on a low score),
 * /sys/devices/system/cpu/cpuN/cpufreq/cpuinfo_max_freq, which Horizon does
 * not have: it reads the Switch's top clock (1785 MHz, the A57's boost) from
 * a file of the port's next to the saves, made on first use (a real file: a
 * stream reads it through its descriptor). */
static const char *cpu_freq_file(const char *path, char *buf, size_t cap) {
  int cpu = -1;
  char tail[40];
  if (!path || sscanf(path, "/sys/devices/system/cpu/cpu%d/cpufreq/%39s", &cpu, tail) != 2 || cpu < 0 || cpu > 3)
    return NULL;
  if (strcmp(tail, "cpuinfo_max_freq") && strcmp(tail, "scaling_max_freq") && strcmp(tail, "scaling_cur_freq"))
    return NULL;
  snprintf(buf, cap, "%s/data/cpu_max_freq", dcr_game_root());
  FILE *t = fopen(buf, "r");
  if (t) {
    fclose(t);
    return buf;
  }
  if ((t = fopen(buf, "w"))) {
    fputs("1785000\n", t);
    fclose(t);
    return buf;
  }
  return NULL;
}

static void *absw_fopen(const char *path, const char *mode) {
  char real[300];
  const char *freq = mode && mode[0] == 'r' ? cpu_freq_file(path, real, sizeof real) : NULL;
  if (freq) {
    FILE *ff = fopen(freq, "r");
    static int said;
    if (ff && !said++)
      debugPrintf("[io] %s: the Switch's top CPU clock, 1785 MHz\n", path);
    if (ff)
      return ff;
  }
  FILE *f = b_fopen(path, mode);
  if (f && f->_file < 0 && f->_cookie) {
    /* newlib's funopen keeps its own record as the cookie, the one it was
     * given (the runtime's descriptor) first in it */
    const int fd = (int)*(intptr_t *)f->_cookie;
    if (fd > 0 && fd <= 0x7fff && b_is_fake_fd(fd)) {
      f->_file = (short)fd;
      static int said;
      if (!said++)
        debugPrintf("[io] %s: the stream reads its in-memory file through fd %d\n", path, fd);
    }
  }
  return f;
}

/* libcurl ignores SIGPIPE around every transfer step (set, then put back):
 * the engine's requests to Rovio's servers (Toons TV, ads, the cross
 * promotion), which fail offline every minute or so, and the runtime's
 * sigaction logs each change -- dozens of lines a minute in debug.log (round
 * 1). SIGPIPE is kept here, quietly (Horizon has no signals: nothing raises
 * it); every other signal goes to the runtime. (Angry Birds Seasons' port,
 * abse_net.c.) */
int b_sigaction(int sig, const struct b_sigaction *act, struct b_sigaction *old); /* bionic_signal.c */

static int absw_sigaction(int sig, const struct b_sigaction *act, struct b_sigaction *old) {
  static struct b_sigaction pipe_action;
  if (sig != 13)
    return b_sigaction(sig, act, old);
  struct b_sigaction was = pipe_action;
  if (act)
    pipe_action = *act;
  if (old)
    *old = was;
  return 0;
}

const DynLibFunction port_imports[] = {
    {"fopen", (uintptr_t)absw_fopen},
    {"sigaction", (uintptr_t)absw_sigaction},
};
const int port_imports_count = sizeof port_imports / sizeof port_imports[0];
