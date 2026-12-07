#pragma once
/* host stand-ins for the libnx bits absw_shape.c uses */
#include <stdint.h>
#include <time.h>
typedef uint64_t u64;
typedef uint32_t u32;
typedef uint32_t Result;
typedef int Mutex;
typedef int CondVar;
typedef int Thread;
#define R_SUCCEEDED(r) ((r) == 0)
#define R_FAILED(r) ((r) != 0)
static inline void mutexInit(Mutex *m) { (void)m; }
static inline void mutexLock(Mutex *m) { (void)m; }
static inline void mutexUnlock(Mutex *m) { (void)m; }
static inline void condvarInit(CondVar *c) { (void)c; }
static inline void condvarWait(CondVar *c, Mutex *m) { (void)c, (void)m; }
static inline void condvarWakeOne(CondVar *c) { (void)c; }
static inline Result threadCreate(Thread *t, void (*f)(void *), void *a, void *s, size_t z, int p, int c) {
  (void)t, (void)f, (void)a, (void)s, (void)z, (void)p, (void)c;
  return 1;
}
static inline Result threadStart(Thread *t) { (void)t; return 1; }
static inline u64 armGetSystemTick(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (u64)ts.tv_sec * 1000000000ull + (u64)ts.tv_nsec;
}
static inline u64 armTicksToNs(u64 t) { return t; }
