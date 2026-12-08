#if !defined(_WIN32) && !defined(_XOPEN_SOURCE)
#define _XOPEN_SOURCE 700
#endif

#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <sys/stat.h>

#if defined(_WIN32)
#include <windows.h>
#endif

static volatile sig_atomic_t lattice_watch_interrupted_flag = 0;

static void lattice_watch_sigint_handler(int signo) {
  (void)signo;
  lattice_watch_interrupted_flag = 1;
}

int64_t lattice_watch_mtime_millis(const char *path) {
  struct stat st;
  if (stat(path, &st) != 0) {
    return -1;
  }
#if defined(__APPLE__)
  return ((int64_t)st.st_mtimespec.tv_sec * 1000) +
         (st.st_mtimespec.tv_nsec / 1000000);
#elif defined(_WIN32)
  return ((int64_t)st.st_mtime) * 1000;
#else
  return ((int64_t)st.st_mtim.tv_sec * 1000) + (st.st_mtim.tv_nsec / 1000000);
#endif
}

void lattice_watch_sleep_ms(int ms) {
  fflush(stdout);
  fflush(stderr);
  if (ms <= 0 || lattice_watch_interrupted_flag) {
    return;
  }
#if defined(_WIN32)
  int remaining = ms;
  while (remaining > 0 && !lattice_watch_interrupted_flag) {
    int chunk = remaining > 50 ? 50 : remaining;
    Sleep((DWORD)chunk);
    remaining -= chunk;
  }
#else
  struct timespec req;
  req.tv_sec = ms / 1000;
  req.tv_nsec = (long)(ms % 1000) * 1000000L;
  while (!lattice_watch_interrupted_flag &&
         nanosleep(&req, &req) != 0 &&
         errno == EINTR) {
  }
#endif
}

void lattice_watch_install_sigint_handler(void) {
  /* Watch and serve stream status lines; flush line-by-line even when piped. */
  (void)setvbuf(stdout, NULL, _IOLBF, 0);
#if defined(_WIN32)
  signal(SIGINT, lattice_watch_sigint_handler);
#else
  struct sigaction sa;
  sa.sa_handler = lattice_watch_sigint_handler;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = 0; /* Do not set SA_RESTART so nanosleep wakes on SIGINT. */
  (void)sigaction(SIGINT, &sa, NULL);
#endif
}

int lattice_watch_interrupted(void) {
  return lattice_watch_interrupted_flag != 0;
}

void lattice_watch_clear_interrupt(void) {
  lattice_watch_interrupted_flag = 0;
}
