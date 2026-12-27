// SPDX-License-Identifier: AGPL-3.0-or-later
// For protection_kill_test.dart: loaded into another program, it counts every
// change of a file below the folder CHANGES_UNDER, from the moment on in which
// the program creates a file "count-from-here". Then it does one of these:
//
// KILL_AT=n     ends the program right before change n, or with KILL_HALF in
//               the middle of it if it is a write.
// ASK=1         before each change, and in the middle of each write, says so on
//               the standard output and waits for a byte on the standard input.
//               What lies in the folder then is what an end would leave.
// FAIL_AT=n     change n fails with the error FAIL_WITH and is not done. With
//               FAIL_ON all later ones that need room fail as well.
// LOSE_AT=n     write n into a database of the new vault is said to be done and
//               is not. It is noted as a failure.
// CHANGES_LOG=f writes every change, flush and failure into the file f.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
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
  const char *under = getenv("CHANGES_UNDER");
  // Memory that programs share while they have a database open. SQLite makes
  // it again for the first one, whatever it finds there.
  size_t length = path ? strlen(path) : 0;
  if (length > 4 && strcmp(path + length - 4, "-shm") == 0) return 0;
  // macOS says /private/var for /var.
  return under && path && strstr(path, under) != NULL;
}

static int path_of(int file, char path[4096]) {
#ifdef __APPLE__
  return fcntl(file, F_GETPATH, path) == 0;
#else
  char link[64];
  snprintf(link, sizeof link, "/proc/self/fd/%d", file);
  ssize_t length = readlink(link, path, 4095);
  if (length < 0) return 0;
  path[length] = 0;
  return 1;
#endif
}

static int is_file_under(int file) {
  char path[4096] = "";
  return path_of(file, path) && is_under(path);
}

// The functions of the system, for this file itself.
#ifdef __APPLE__
#define real_open open
#define real_write write
#else
#include <dlfcn.h>
#define real_open(...) ((int (*)(const char *, int, ...))dlsym(RTLD_NEXT, "open"))(__VA_ARGS__)
#define real_write(...) ((ssize_t (*)(int, const void *, size_t))dlsym(RTLD_NEXT, "write"))(__VA_ARGS__)
#endif

static void end(void) {
  kill(getpid(), SIGKILL);
  for (;;) pause();
}

static int number(const char *name) {
  const char *text = getenv(name);
  return text ? atoi(text) : 0;
}

static pthread_mutex_t one_at_a_time = PTHREAD_MUTEX_INITIALIZER;

// Says "what" and waits until the test has looked at the folder.
static void ask(char what) {
  char line[2] = {what, '\n'}, answer;
  if (real_write(STDOUT_FILENO, line, 2) != 2 || read(STDIN_FILENO, &answer, 1) != 1) end();
}

static void note(char what, const char *path, const char *to) {
  static atomic_int file = -1;
  const char *log = getenv("CHANGES_LOG");
  if (!log || !path || !atomic_load(&counts)) return;
  if (atomic_load(&file) < 0) atomic_store(&file, real_open(log, O_WRONLY | O_CREAT | O_APPEND, 0600));
  char line[9000];
  int length = snprintf(line, sizeof line, "%c\t%s\t%s\n", what, path, to ? to : "");
  real_write(atomic_load(&file), line, length);
}

static void note_file(char what, int file) {
  char path[4096];
  if (getenv("CHANGES_LOG") && path_of(file, path) && is_under(path)) note(what, path, NULL);
}

enum { GO = 0, HALF = 1, FAIL = 2 };

// Before a change. HALF: do half of the write, call middle, then the rest.
// FAIL: do nothing, errno is set.
static int before(int under, int needs_room, int can_be_half) {
  if (!under || !atomic_load(&counts)) return GO;
  int now = atomic_fetch_add(&done, 1) + 1;
  int fails = number("FAIL_AT");
  if (fails && (now == fails || (now > fails && needs_room && getenv("FAIL_ON")))) {
    note('F', "", NULL);
    errno = number("FAIL_WITH");
    return FAIL;
  }
  if (now == number("KILL_AT")) {
    if (can_be_half && getenv("KILL_HALF")) return HALF;
    end();
  }
  if (!getenv("ASK")) return GO;
  pthread_mutex_lock(&one_at_a_time);
  ask('b');
  pthread_mutex_unlock(&one_at_a_time);
  return can_be_half ? HALF : GO;
}

// Whether this write gets lost.
static int is_lost(int file) {
  static atomic_int writes;
  char path[4096] = "";
  if (!number("LOSE_AT") || !path_of(file, path) || !strstr(path, "/vault.next/")) return 0;
  if (atomic_fetch_add(&writes, 1) + 1 != number("LOSE_AT")) return 0;
  note('F', path, NULL);
  return 1;
}

static void middle(void) {
  if (number("KILL_AT")) end();
  pthread_mutex_lock(&one_at_a_time);
  ask('m');
  pthread_mutex_unlock(&one_at_a_time);
}

#ifdef __APPLE__
#define REPLACE(name)                                                  \
  __attribute__((used, section("__DATA,__interpose"))) static struct { \
    const void *with, *what;                                           \
  } entry_##name = {(const void *)my_##name, (const void *)name};
#define DECLARE(result, name, ...) static result my_##name(__VA_ARGS__)
#define REAL(name) name
#else
#define REPLACE(name)
#define DECLARE(result, name, ...) result name(__VA_ARGS__)
#define REAL(name) ((__typeof__(&name))dlsym(RTLD_NEXT, #name))
#endif

static int before_open(const char *path, int flags) {
  if (!(flags & (O_CREAT | O_TRUNC)) || !is_under(path)) return GO;
  const char *name = strrchr(path, '/');
  if (name && strcmp(name, "/count-from-here") == 0) {
    atomic_store(&counts, 1);
    return GO;
  }
  struct stat info;
  // Only what changes something.
  if (!(flags & O_TRUNC) && stat(path, &info) == 0) return GO;
  int then = before(1, 1, 0);
  if (then == GO) note('c', path, NULL);
  return then;
}

#define OPENS(name)                               \
  DECLARE(int, name, const char *path, int flags, ...) { \
    va_list rest;                                 \
    va_start(rest, flags);                        \
    int mode = va_arg(rest, int);                 \
    va_end(rest);                                 \
    if (before_open(path, flags) == FAIL) return -1; \
    return REAL(name)(path, flags, mode);         \
  }                                               \
  REPLACE(name)

#define WRITES_AT(name, offset)                                                   \
  DECLARE(ssize_t, name, int file, const void *bytes, size_t count, offset at) {  \
    int then = before(is_file_under(file), 1, count > 1);                         \
    if (then == FAIL) return -1;                                                  \
    if (then == HALF) {                                                           \
      REAL(name)(file, bytes, count / 2, at);                                     \
      middle();                                                                   \
    }                                                                             \
    if (is_lost(file)) return count;                                              \
    note_file('w', file);                                                         \
    return REAL(name)(file, bytes, count, at);                                    \
  }                                                                               \
  REPLACE(name)

#define CUTS(name, offset)                                       \
  DECLARE(int, name, int file, offset size) {                    \
    if (before(is_file_under(file), 0, 0) == FAIL) return -1;    \
    note_file('w', file);                                        \
    return REAL(name)(file, size);                               \
  }                                                              \
  REPLACE(name)

#define DELETES(name)                                    \
  DECLARE(int, name, const char *path) {                 \
    if (before(is_under(path), 0, 0) == FAIL) return -1; \
    if (is_under(path)) note('d', path, NULL);           \
    return REAL(name)(path);                             \
  }                                                      \
  REPLACE(name)

#define FLUSHES(name)          \
  DECLARE(int, name, int file) { \
    int result = REAL(name)(file); \
    note_file('s', file);      \
    return result;             \
  }                            \
  REPLACE(name)

// Dart gives whole paths to the functions that end in "at".
#define OPENS_AT(name)                                               \
  DECLARE(int, name, int folder, const char *path, int flags, ...) { \
    va_list rest;                                                    \
    va_start(rest, flags);                                           \
    int mode = va_arg(rest, int);                                    \
    va_end(rest);                                                    \
    if (before_open(path, flags) == FAIL) return -1;                 \
    return REAL(name)(folder, path, flags, mode);                    \
  }                                                                  \
  REPLACE(name)

OPENS(open)
OPENS_AT(openat)
WRITES_AT(pwrite, off_t)
CUTS(ftruncate, off_t)
FLUSHES(fsync)
#ifdef __APPLE__
DECLARE(int, fcntl, int file, int command, ...) {
  va_list rest;
  va_start(rest, command);
  void *argument = va_arg(rest, void *);
  va_end(rest);
  int result = fcntl(file, command, argument);
  if (command == F_FULLFSYNC && result == 0) note_file('S', file);
  return result;
}
REPLACE(fcntl)
#else
OPENS(open64)
OPENS_AT(openat64)
WRITES_AT(pwrite64, off64_t)
CUTS(ftruncate64, off64_t)
FLUSHES(fdatasync)
#endif
DELETES(unlink)
DELETES(rmdir)

DECLARE(ssize_t, write, int file, const void *bytes, size_t count) {
  if (file <= STDERR_FILENO) return REAL(write)(file, bytes, count);
  int then = before(is_file_under(file), 1, count > 1);
  if (then == FAIL) return -1;
  ssize_t first = 0;
  if (then == HALF) {
    first = REAL(write)(file, bytes, count / 2);
    if (first < 0) return first;
    middle();
  }
  note_file('w', file);
  ssize_t rest = REAL(write)(file, (const char *)bytes + first, count - first);
  return rest < 0 ? rest : first + rest;
}
REPLACE(write)

DECLARE(int, unlinkat, int folder, const char *path, int flags) {
  int under = path[0] == '/' ? is_under(path) : is_file_under(folder);
  if (before(under, 0, 0) == FAIL) return -1;
  char whole[4096] = "";
  if (under && path[0] != '/' && path_of(folder, whole)) {
    size_t used = strlen(whole);
    snprintf(whole + used, sizeof whole - used, "/%s", path);
  }
  if (under) note('d', whole[0] ? whole : path, NULL);
  return REAL(unlinkat)(folder, path, flags);
}
REPLACE(unlinkat)

DECLARE(int, rename, const char *from, const char *to) {
  if (before(is_under(to), 0, 0) == FAIL) return -1;
  if (is_under(to)) note('r', from, to);
  return REAL(rename)(from, to);
}
REPLACE(rename)

DECLARE(int, renameat, int from_folder, const char *from, int to_folder, const char *to) {
  if (before(is_under(to), 0, 0) == FAIL) return -1;
  if (is_under(to)) note('r', from, to);
  return REAL(renameat)(from_folder, from, to_folder, to);
}
REPLACE(renameat)

DECLARE(int, mkdirat, int folder, const char *path, mode_t mode) {
  if (before(is_under(path), 1, 0) == FAIL) return -1;
  if (is_under(path)) note('c', path, NULL);
  return REAL(mkdirat)(folder, path, mode);
}
REPLACE(mkdirat)

DECLARE(int, mkdir, const char *path, mode_t mode) {
  if (before(is_under(path), 1, 0) == FAIL) return -1;
  if (is_under(path)) note('c', path, NULL);
  return REAL(mkdir)(path, mode);
}
REPLACE(mkdir)

DECLARE(int, chmod, const char *path, mode_t mode) {
  if (before(is_under(path), 0, 0) == FAIL) return -1;
  return REAL(chmod)(path, mode);
}
REPLACE(chmod)
