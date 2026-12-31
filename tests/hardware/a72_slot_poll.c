/* Poll physical addresses from the A72 until a stop file appears.

     a72_slot_poll STOP_FILE MAX_SECONDS ADDR:BITS[:EXPECTED]...

   Reads every address in turn (BITS 32 or 64) through /dev/mem, times each
   read with the generic timer and keeps a histogram. Stops when STOP_FILE
   exists (checked every 4096 rounds) or after MAX_SECONDS, then prints per
   address:

     POLL addr=A bits=B reads=N first=V changed=C errors=E stopped=collector|timeout
          expect=X p50_ns=.. p99_ns=.. max_ns=..

   `changed` counts reads that differ from the first read; with EXPECTED,
   `errors` also counts reads that differ from it. A read that faults ends
   the process, so its POLL lines are missing. */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define MAX_ADDRS 8
#define BINS 4096

struct target {
    uint64_t addr, expect, first, reads, changed, errors, max;
    int bits, has_expect;
    volatile void *p;
    uint64_t hist[BINS];
};

static inline uint64_t ticks(void) {
    uint64_t v;
    __asm__ volatile("isb; mrs %0, cntvct_el0; isb" : "=r"(v)::"memory");
    return v;
}

static uint64_t quantile(const struct target *t, double q) {
    uint64_t want = (uint64_t)(q * (double)t->reads), seen = 0;
    for (int i = 0; i < BINS; i++) {
        seen += t->hist[i];
        if (seen > want) return i;
    }
    return t->max;
}

int main(int argc, char **argv) {
    if (argc < 4 || argc - 3 > MAX_ADDRS) {
        fprintf(stderr, "usage: a72_slot_poll STOP_FILE MAX_SECONDS ADDR:BITS[:EXPECTED]...\n");
        return 64;
    }
    const char *stop = argv[1];
    double max_seconds = atof(argv[2]);
    int n = argc - 3;
    static struct target t[MAX_ADDRS];
    int fd = open("/dev/mem", O_RDONLY | O_SYNC);
    if (fd < 0) { perror("/dev/mem"); return 2; }
    for (int i = 0; i < n; i++) {
        char *s = argv[3 + i], *end;
        t[i].addr = strtoull(s, &end, 0);
        if (*end != ':') return 64;
        t[i].bits = (int)strtol(end + 1, &end, 0);
        if (t[i].bits != 32 && t[i].bits != 64) return 64;
        if (*end == ':') { t[i].expect = strtoull(end + 1, &end, 0); t[i].has_expect = 1; }
        uint64_t page = t[i].addr & ~0xfffULL;
        char *m = mmap(0, 0x1000, PROT_READ, MAP_SHARED, fd, (off_t)page);
        if (m == MAP_FAILED) { perror("mmap"); return 2; }
        t[i].p = m + (t[i].addr - page);
    }
    uint64_t freq;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(freq));
    double ns = 1e9 / (double)freq;
    uint64_t start = ticks(), limit = (uint64_t)(max_seconds * (double)freq);
    const char *why = "timeout";
    for (uint64_t round = 0;; round++) {
        for (int i = 0; i < n; i++) {
            uint64_t t0 = ticks(), v;
            if (t[i].bits == 64) v = *(volatile uint64_t *)t[i].p;
            else v = *(volatile uint32_t *)t[i].p;
            uint64_t d = ticks() - t0;
            if (t[i].reads == 0) t[i].first = v;
            t[i].reads++;
            t[i].changed += v != t[i].first;
            t[i].errors += t[i].has_expect && v != t[i].expect;
            t[i].hist[d < BINS ? d : BINS - 1]++;
            if (d > t[i].max) t[i].max = d;
        }
        if ((round & 4095) == 0) {
            if (access(stop, F_OK) == 0) { why = "collector"; break; }
            if (ticks() - start > limit) break;
        }
    }
    for (int i = 0; i < n; i++) {
        printf("POLL addr=%#llx bits=%d reads=%llu first=%#llx changed=%llu errors=%llu stopped=%s",
               (unsigned long long)t[i].addr, t[i].bits, (unsigned long long)t[i].reads,
               (unsigned long long)t[i].first, (unsigned long long)t[i].changed,
               (unsigned long long)t[i].errors, why);
        if (t[i].has_expect) printf(" expect=%#llx", (unsigned long long)t[i].expect);
        printf(" p50_ns=%.0f p99_ns=%.0f max_ns=%.0f seconds=%.1f\n", quantile(&t[i], 0.5) * ns,
               quantile(&t[i], 0.99) * ns, t[i].max * ns, (ticks() - start) * ns / 1e9);
    }
    return 0;
}
