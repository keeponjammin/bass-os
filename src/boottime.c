// Prints how long the RGB30 was on before Linux started: the ARM counter starts
// with the SoC, Linux's clock with the kernel.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static uint64_t counter_ns(void)
{
#ifdef __aarch64__
	uint64_t count, hz;

	__asm__ volatile("mrs %0, cntfrq_el0" : "=r"(hz));
	__asm__ volatile("isb\n\tmrs %0, cntvct_el0" : "=r"(count));
	if (hz == 0)
		return 0;
	return count / hz * 1000000000ULL + count % hz * 1000000000ULL / hz;
#else
	return 0;
#endif
}

int main(int argc, char **argv)
{
	struct timespec now;
	uint64_t counter, linux_ns;
	double uptime, before;
	char *end;

	if (argc != 2) {
		fprintf(stderr, "usage: bassos-boottime UPTIME\n");
		return 2;
	}
	errno = 0;
	uptime = strtod(argv[1], &end);
	if (errno || end == argv[1] || *end || !(uptime >= 0 && uptime < 1e6)) {
		fprintf(stderr, "bassos-boottime: not an uptime: %s\n", argv[1]);
		return 2;
	}
	counter = counter_ns();
	if (clock_gettime(CLOCK_BOOTTIME, &now) != 0)
		return 1;
	linux_ns = (uint64_t)now.tv_sec * 1000000000ULL + (uint64_t)now.tv_nsec;
	// The counter did not start with this boot.
	if (counter <= linux_ns || counter - linux_ns > 60000000000ULL)
		return 1;
	before = (double)(counter - linux_ns) / 1e9;
	printf("%.2f s before Linux, %.2f s to the frontend\n", before, before + uptime);
	return 0;
}
