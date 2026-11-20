/* collector_spawn.c: run one allowlisted program without a shell (issue #18,
 * docs/security/remote-observer.md#binaries-arguments-and-paths).
 *
 * GNU Prolog's popen/3 and exec/5 run "$SHELL -c line" (the shell is taken from the
 * environment) and spawn/3 cannot capture the output, so the observer runs its
 * commands through this: fork, then execve(argv[0], argv, envp) with an absolute path
 * and a fixed environment, standard input and error on /dev/null, standard output
 * on a pipe. The parent reads at most max_bytes, enforces the timeout (SIGTERM, then
 * SIGKILL after the grace period) and reaps the child.
 *
 * collector_spawn_c(+Argv, +Env, +Input, +MaxBytes, +TimeoutS, +GraceS, -Status, -Codes)
 *   Argv, Env: atoms whose fields are separated by the code 0x1F (unit separator)
 *   Input:     standard input of the program (at most MAX_INPUT bytes; '': /dev/null),
 *              e.g. the tree of git mktree
 *   Status:    exit status N (128 + signal if killed by a signal, 127 if execve failed),
 *              or the atom timeout or oversize; Codes is [] then
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <gprolog.h>

#define SEP 0x1f
#define MAX_FIELDS 64
#define MAX_INPUT 16384        /* fits a pipe buffer: written before the output is read */

/* split a copy of s at SEP into v (NULL-terminated); NULL if there are too many fields */
static char **split(char *s, char **v)
{
  int n = 0;
  char *p = s;

  v[n++] = p;
  for (; *p; p++)
    if (*p == SEP)
      {
        if (n == MAX_FIELDS)
          return NULL;
        *p = '\0';
        v[n++] = p + 1;
      }
  v[n] = NULL;
  return v;
}

static long now_ms(void)
{
  struct timespec t;

  clock_gettime(CLOCK_MONOTONIC, &t);
  return (long) t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* wait up to ms for the child; 1 and its status if it ended */
static int reap(pid_t pid, long ms, int *st)
{
  long end = now_ms() + ms;
  struct timespec pause = { 0, 20 * 1000000 };

  for (;;)
    {
      pid_t r = waitpid(pid, st, WNOHANG);

      if (r == pid || (r < 0 && errno != EINTR))
        return 1;
      if (now_ms() >= end)
        return 0;
      nanosleep(&pause, NULL);
    }
}

/* SIGTERM, then SIGKILL after the grace period. A process in uninterruptible sleep
 * (a dying disk) survives SIGKILL: it is left behind rather than blocking the run. */
static void stop(pid_t pid, long grace_ms)
{
  int st;

  kill(pid, SIGTERM);
  if (!reap(pid, grace_ms, &st))
    {
      kill(pid, SIGKILL);
      reap(pid, grace_ms, &st);
    }
}

static PlTerm codes(const unsigned char *buf, size_t n)
{
  PlTerm t = Pl_Mk_Atom(Pl_Atom_Nil());
  PlTerm cell[2];

  while (n > 0)
    {
      cell[0] = Pl_Mk_Integer(buf[--n]);
      cell[1] = t;
      t = Pl_Mk_List(cell);
    }
  return t;
}

PlBool collector_spawn_c(char *argv_s, char *env_s, char *input, PlLong max_bytes, PlLong timeout_s,
                         PlLong grace_s, PlTerm *status, PlTerm *out)
{
  size_t in_len = strlen(input);
  int in[2] = { -1, -1 };
  char *a = strdup(argv_s), *e = strdup(env_s);
  char *argv[MAX_FIELDS + 1], *envp[MAX_FIELDS + 1];
  unsigned char *buf = NULL;
  size_t len = 0;
  int fd[2], st = 0, result = 0;
  long deadline;
  pid_t pid;

  if (!a || !e || !split(a, argv) || !split(e, envp) || argv[0][0] != '/'
      || in_len > MAX_INPUT || (in_len > 0 && pipe(in) < 0)
      || max_bytes < 0 || (buf = malloc((size_t) max_bytes + 1)) == NULL || pipe(fd) < 0)
    {
      if (in[0] >= 0) { close(in[0]); close(in[1]); }
      free(a); free(e); free(buf);
      return PL_FALSE;
    }

  pid = fork();
  if (pid < 0)
    {
      close(fd[0]); close(fd[1]);
      if (in_len > 0) { close(in[0]); close(in[1]); }
      free(a); free(e); free(buf);
      return PL_FALSE;
    }
  if (pid == 0)
    {
      int null = open("/dev/null", O_RDWR), i;

      if (null < 0 || dup2(in_len > 0 ? in[0] : null, 0) < 0 || dup2(fd[1], 1) < 0 || dup2(null, 2) < 0)
        _exit(127);
      for (i = 3; i < 1024; i++)    /* nothing of the observer leaks into the program */
        close(i);
      execve(argv[0], argv, envp);
      _exit(127);
    }

  close(fd[1]);
  if (in_len > 0)
    {
      /* SIGPIPE if the program exits without reading: ignored, the status tells */
      void (*old)(int) = signal(SIGPIPE, SIG_IGN);
      ssize_t w = write(in[1], input, in_len);

      (void) w;
      close(in[0]); close(in[1]);
      signal(SIGPIPE, old);
    }
  deadline = now_ms() + timeout_s * 1000;
  for (;;)
    {
      struct pollfd p = { fd[0], POLLIN, 0 };
      long left = deadline - now_ms();
      ssize_t r;

      if (left <= 0)
        {
          result = 1;               /* timeout */
          break;
        }
      r = poll(&p, 1, (int) left);
      if (r < 0 && errno == EINTR)
        continue;
      if (r <= 0)
        continue;                   /* loops to the deadline check */
      r = read(fd[0], buf + len, (size_t) max_bytes + 1 - len);
      if (r < 0 && errno == EINTR)
        continue;
      if (r <= 0)
        break;                      /* end of output */
      len += (size_t) r;
      if (len > (size_t) max_bytes)
        {
          result = 2;               /* oversize */
          break;
        }
    }
  close(fd[0]);

  if (result != 0)
    stop(pid, grace_s * 1000);
  else
    {
      /* the output ended; the program may still run (it closed standard output) */
      long left = deadline - now_ms();

      if (!reap(pid, left > 0 ? left : 0, &st))
        {
          stop(pid, grace_s * 1000);
          result = 1;
        }
    }

  if (result == 1)
    *status = Pl_Mk_String("timeout");
  else if (result == 2)
    *status = Pl_Mk_String("oversize");
  else if (WIFEXITED(st))
    *status = Pl_Mk_Integer(WEXITSTATUS(st));
  else if (WIFSIGNALED(st))
    *status = Pl_Mk_Integer(128 + WTERMSIG(st));
  else
    *status = Pl_Mk_Integer(-1);
  *out = result == 0 ? codes(buf, len) : codes(buf, 0);

  free(a); free(e); free(buf);
  return PL_TRUE;
}

/* collector_private_dir(+Path): Path is a directory only this user can use, for TMPDIR
 * of the programs the observer starts (docs/security/remote-observer.md#binaries-arguments-and-paths).
 * Created with mode 0700 if missing. An existing one must be a directory, not a
 * symbolic link, owned by this user; group and other permissions are removed. Fails
 * otherwise: a temporary directory another user controls is never used. */
PlBool collector_private_dir(char *path)
{
  struct stat st;

  if (mkdir(path, 0700) < 0 && errno != EEXIST)
    return PL_FALSE;
  if (lstat(path, &st) < 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid())
    return PL_FALSE;
  if ((st.st_mode & 077) != 0 && chmod(path, 0700) < 0)
    return PL_FALSE;
  return PL_TRUE;
}
