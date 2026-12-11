#include <stdint.h>
#include <signal.h>
#include <stdio.h>
#include <time.h>

static volatile sig_atomic_t running = 1;
static void stop(int signal_number) { (void)signal_number; running = 0; }
int main(int argc, char **argv) {
    if (argc != 2) return 2;
    FILE *out = fopen(argv[1], "wx");
    if (!out) return 3;
    signal(SIGTERM, stop);
    const struct timespec delay = { .tv_sec = 0, .tv_nsec = 2000000 };
    while (running) {
        fprintf(out, "%llu\n", (unsigned long long)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000));
        nanosleep(&delay, NULL);
    }
    return fclose(out) != 0;
}
