#include <spawn.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/wait.h>
#include <time.h>
extern char **environ;
int main(int argc, char **argv) {
    posix_spawn_file_actions_t a; posix_spawnattr_t s;
    posix_spawn_file_actions_init(&a); posix_spawnattr_init(&s);
    sigset_t mask, defs; sigemptyset(&mask); sigfillset(&defs); sigdelset(&defs, SIGKILL); sigdelset(&defs, SIGSTOP);
    posix_spawnattr_setflags(&s, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawnattr_setpgroup(&s, 0); posix_spawnattr_setsigmask(&s, &mask); posix_spawnattr_setsigdefault(&s, &defs);
    posix_spawn_file_actions_addchdir_np(&a, argv[2]);
    posix_spawn_file_actions_addopen(&a, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&a, 1, argv[3], O_WRONLY | O_CREAT | O_TRUNC, 0600);
    posix_spawn_file_actions_adddup2(&a, 1, 2);
    char *home = getenv("HOME"), *path = getenv("PATH"); char h[4096], p[8192];
    snprintf(h, sizeof h, "HOME=%s", home); snprintf(p, sizeof p, "PATH=%s", path);
    char *env[] = {"CI=1", h, "LANG=en_US.UTF-8", "NO_COLOR=1", p, NULL};
    char *args[] = {argv[1], "--version", NULL};
    struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
    pid_t pid; int rc = posix_spawn(&pid, argv[1], &a, &s, args, env);
    if (rc) { printf("spawn rc=%d\n", rc); return 1; }
    int st = 0; for (int i = 0; i < 100; i++) { if (waitpid(pid, &st, WNOHANG) == pid) break; usleep(100000); if (i == 99) { printf("HUNG 10s\n"); kill(-pid, SIGKILL); waitpid(pid, &st, 0); } }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    printf("status=%d elapsed=%.2fs\n", st, (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9);
    return 0;
}
