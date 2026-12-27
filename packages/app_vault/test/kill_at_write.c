// SPDX-License-Identifier: AGPL-3.0-or-later
// For protection_kill_test.dart: loaded into another program, it ends that one
// at the KILL_AT-th change of a file below the folder KILL_UNDER, right before
// the change. With KILL_HALF a write is done by half first. It counts from the
// moment on in which the program creates a file "count-from-here".
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static atomic_int counts, done;

static int is_under(const char *path) {
  const char *under = getenv("KILL_UNDER");
  // macOS says /private/var for /var.
  return under && path && strstr(path, under) != NULL;
}

static int is_file_under(int file) {
  char path[4096] = "";
#ifdef __APPLE__
  if (fcntl(file, F_GETPATH, path) != 0) return 0;
#else
  char link[64];
  snprintf(link, sizeof link, "/proc/self/fd/%d", file);
  ssize_t length = readlink(link, path, sizeof path - 1);
  if (length < 0) return 0;
  path[length] = 0;
#endif
  return is_under(path);
}

// Whether this is the change at which the program ends.
static int is_last(int under) {
  const char *at = getenv("KILL_AT");
  return under && atomic_load(&counts) && at && atomic_fetch_add(&done, 1) + 1 == atoi(at);
}

static void end(void) {
  kill(getpid(), SIGKILL);
  for (;;) pause();
}

static void before(int under) {
  if (is_last(under)) end();
}

static int halves(void) { return getenv("KILL_HALF") != NULL; }

#ifdef __APPLE__
#define REPLACE(name)                                                  \
  __attribute__((used, section("__DATA,__interpose"))) static struct { \
    const void *with, *what;                                           \
  } entry_##name = {(const void *)my_##name, (const void *)name};
#define DECLARE(result, name, ...) static result my_##name(__VA_ARGS__)
#define REAL(name) name
#else
#include <dlfcn.h>
#define REPLACE(name)
#define DECLARE(result, name, ...) result name(__VA_ARGS__)
#define REAL(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))
#endif

static void before_open(const char *path, int flags) {
  if (!(flags & (O_CREAT | O_TRUNC)) || !is_under(path)) return;
  const char *name = strrchr(path, '/');
  if (name && strcmp(name, "/count-from-here") == 0) {
    atomic_store(&counts, 1);
    return;
  }
  struct stat info;
  // Only what changes something.
  if (!(flags & O_TRUNC) && stat(path, &info) == 0) return;
  before(1);
}

#define OPENS(name)                               \
  DECLARE(int, name, const char *path, int flags, ...) { \
    va_list rest;                                 \
    va_start(rest, flags);                        \
    int mode = va_arg(rest, int);                 \
    va_end(rest);                                 \
    before_open(path, flags);                     \
    return REAL(name)(path, flags, mode);         \
  }                                               \
  REPLACE(name)

#define WRITES_AT(name, offset)                                                   \
  DECLARE(ssize_t, name, int file, const void *bytes, size_t count, offset at) {  \
    if (is_last(is_file_under(file))) {                                           \
      if (halves()) REAL(name)(file, bytes, count / 2, at);                       \
      end();                                                                      \
    }                                                                             \
    return REAL(name)(file, bytes, count, at);                                    \
  }                                                                               \
  REPLACE(name)

#define CUTS(name, offset)                  \
  DECLARE(int, name, int file, offset size) { \
    before(is_file_under(file));            \
    return REAL(name)(file, size);          \
  }                                         \
  REPLACE(name)

#define ON_PATH(name)                    \
  DECLARE(int, name, const char *path) { \
    before(is_under(path));              \
    return REAL(name)(path);             \
  }                                      \
  REPLACE(name)

// Dart gives whole paths to the functions that end in "at".
#define OPENS_AT(name)                                               \
  DECLARE(int, name, int folder, const char *path, int flags, ...) { \
    va_list rest;                                                    \
    va_start(rest, flags);                                           \
    int mode = va_arg(rest, int);                                    \
    va_end(rest);                                                    \
    before_open(path, flags);                                        \
    return REAL(name)(folder, path, flags, mode);                    \
  }                                                                  \
  REPLACE(name)

OPENS(open)
OPENS_AT(openat)
WRITES_AT(pwrite, off_t)
CUTS(ftruncate, off_t)
#ifndef __APPLE__
OPENS(open64)
OPENS_AT(openat64)
WRITES_AT(pwrite64, off64_t)
CUTS(ftruncate64, off64_t)
#endif
ON_PATH(unlink)
ON_PATH(rmdir)

DECLARE(ssize_t, write, int file, const void *bytes, size_t count) {
  if (file > STDERR_FILENO && is_last(is_file_under(file))) {
    if (halves()) REAL(write)(file, bytes, count / 2);
    end();
  }
  return REAL(write)(file, bytes, count);
}
REPLACE(write)

DECLARE(int, unlinkat, int folder, const char *path, int flags) {
  before(path[0] == '/' ? is_under(path) : is_file_under(folder));
  return REAL(unlinkat)(folder, path, flags);
}
REPLACE(unlinkat)

DECLARE(int, rename, const char *from, const char *to) {
  before(is_under(to));
  return REAL(rename)(from, to);
}
REPLACE(rename)

DECLARE(int, renameat, int from_folder, const char *from, int to_folder, const char *to) {
  before(is_under(to));
  return REAL(renameat)(from_folder, from, to_folder, to);
}
REPLACE(renameat)

DECLARE(int, mkdirat, int folder, const char *path, mode_t mode) {
  before(is_under(path));
  return REAL(mkdirat)(folder, path, mode);
}
REPLACE(mkdirat)

DECLARE(int, mkdir, const char *path, mode_t mode) {
  before(is_under(path));
  return REAL(mkdir)(path, mode);
}
REPLACE(mkdir)

DECLARE(int, chmod, const char *path, mode_t mode) {
  before(is_under(path));
  return REAL(chmod)(path, mode);
}
REPLACE(chmod)

// Says how many there were, so that a test can tell that something was counted.
__attribute__((destructor)) static void say(void) {
  if (getenv("KILL_UNDER")) fprintf(stderr, "changes: %d\n", atomic_load(&done));
}
