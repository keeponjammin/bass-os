// The RK817 switches the RGB30 on when a cable goes in. A start that only the
// cable asked for shows the battery instead of the frontend.
//   bassos-charge due    exit 0 when this is such a start
//   bassos-charge wait   the battery until the power button (exit 0) or until
//                        the cable is out (exit 3)
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <linux/i2c.h>
#include <linux/input.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PMIC_BUS "/dev/i2c-0"
#define PMIC 0x20
#define SYS_STS 0xf0
#define PLUGGED 0x40
#define ON_SOURCE 0xf5
#define ON_BUTTON 0x80
#define ON_CABLE 0x40
#define OFF_SOURCE 0xf6

#define PMU_GRF 0xfdc20000
#define OS_REG6 0x218
#define RUNNING 0x42415353 // "BASS"

#define LIT 8.0     // seconds the screen stays on
#define OUT 3.0     // the cable is out for so long before it counts
#define SETTLE 15.0 // the charger's driver may take this long to see the cable
#define LIGHT 90    // of 255
#define NORMAL 129  // for a frontend that does not set its own
#define INPUTS 16

static const char *env_or(const char *name, const char *dflt) {
	const char *v = getenv(name);
	return v && *v ? v : dflt;
}

static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static int pmic_read(int fd, uint8_t reg, unsigned *value) {
	uint8_t got = 0;
	struct i2c_msg m[2] = {
		{.addr = PMIC, .flags = 0, .len = 1, .buf = &reg},
		{.addr = PMIC, .flags = I2C_M_RD, .len = 1, .buf = &got},
	};
	struct i2c_rdwr_ioctl_data d = {m, 2};
	if (ioctl(fd, I2C_RDWR, &d) != 2)
		return -1;
	*value = got;
	return 0;
}

// The RK817 also says "started by the cable" after a restart. This register
// survives a restart but not a power-off, which tells the two apart.
static int mark(unsigned *was) {
	int fd = open("/dev/mem", O_RDWR | O_SYNC | O_CLOEXEC);
	if (fd < 0)
		return -1;
	volatile uint32_t *grf = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, PMU_GRF);
	close(fd);
	if (grf == MAP_FAILED)
		return -1;
	*was = grf[OS_REG6 / 4];
	grf[OS_REG6 / 4] = RUNNING;
	int kept = grf[OS_REG6 / 4] == RUNNING;
	munmap((void *)grf, 4096);
	return kept ? 0 : -1;
}

static int due(void) {
	unsigned on = 0, off = 0, status = 0, was = 0;
	const char *fake = getenv("BASSOS_CHARGE_PMIC");
	if (fake) {
		if (sscanf(fake, "%x %x %x %x", &on, &off, &status, &was) != 4)
			return 2;
	} else {
		int marked = mark(&was) == 0;
		int fd = open(PMIC_BUS, O_RDWR | O_CLOEXEC);
		int known = fd >= 0 && pmic_read(fd, ON_SOURCE, &on) == 0 && pmic_read(fd, OFF_SOURCE, &off) == 0 &&
		            pmic_read(fd, SYS_STS, &status) == 0;
		if (!marked || !known) {
			printf("unknown (%s)\n", marked ? "no answer from the PMIC" : "no mark");
			return 1;
		}
	}
	int restart = was == RUNNING, plugged = (status & PLUGGED) != 0;
	const char *by = restart ? "a restart" : on & ON_BUTTON ? "the power button" : on & ON_CABLE ? "the cable" : "something else";
	printf("%s, cable %s (on %02x, off %02x)\n", by, plugged ? "in" : "out", on, off);
	return !restart && plugged && (on & ON_CABLE) && !(on & ON_BUTTON) ? 0 : 1;
}

static int read_text(const char *path, char *out, size_t len) {
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	ssize_t n = read(fd, out, len - 1);
	close(fd);
	if (n < 0)
		return -1;
	out[n] = 0;
	return 0;
}

static int read_number(const char *path) {
	char t[32];
	if (read_text(path, t, sizeof(t)))
		return -1;
	char *end;
	long v = strtol(t, &end, 10);
	return end == t || v < 0 || v > 1000000 ? -1 : (int)v;
}

// -1: unknown.
static void supplies(const char *sys, int *cable, int *percent) {
	char dir[300], path[600];
	*cable = *percent = -1;
	snprintf(dir, sizeof(dir), "%s/class/power_supply", sys);
	DIR *d = opendir(dir);
	if (!d)
		return;
	struct dirent *e;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s/online", dir, e->d_name);
		int v = read_number(path);
		if (v >= 0 && *cable < 1)
			*cable = v > 0;
		snprintf(path, sizeof(path), "%s/%s/capacity", dir, e->d_name);
		v = read_number(path);
		if (v >= 0)
			*percent = v > 100 ? 100 : v;
	}
	closedir(d);
}

typedef struct {
	char file[600];
	int most, was;
} Light;

static void find_light(Light *l, const char *sys) {
	char dir[300], path[600];
	l->file[0] = 0;
	snprintf(dir, sizeof(dir), "%s/class/backlight", sys);
	DIR *d = opendir(dir);
	if (!d)
		return;
	struct dirent *e;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s/max_brightness", dir, e->d_name);
		l->most = read_number(path);
		snprintf(path, sizeof(path), "%s/%s/brightness", dir, e->d_name);
		l->was = read_number(path);
		if (l->most > 0 && l->was >= 0) {
			strcpy(l->file, path);
			break;
		}
	}
	closedir(d);
}

static void light(const Light *l, int level) {
	if (!l->file[0])
		return;
	FILE *f = fopen(l->file, "we");
	if (!f)
		return;
	fprintf(f, "%d\n", level);
	fclose(f);
}

static void draw(int percent) {
	char p[16];
	snprintf(p, sizeof(p), "%d", percent);
	const char *splash = env_or("BASSOS_SPLASH", "/usr/bin/bassos-splash");
	pid_t child = fork();
	if (child == 0) {
		execl(splash, splash, "--battery", p, (char *)NULL);
		_exit(127);
	}
	if (child > 0)
		while (waitpid(child, NULL, 0) < 0 && errno == EINTR)
			;
}

static int wait_for_it(void) {
	const char *sys = env_or("BASSOS_SYS", "/sys"), *dev = env_or("BASSOS_INPUT", "/dev/input");
	double stays = atof(env_or("BASSOS_CHARGE_LIT", "0"));
	if (stays <= 0)
		stays = LIT;
	Light l = {.file = "", .most = 0, .was = 0};
	struct pollfd in[INPUTS];
	for (int i = 0; i < INPUTS; i++)
		in[i] = (struct pollfd){-1, POLLIN, 0};

	double start = now(), dark_at = start + stays, seen = -1, looked = -1;
	int lit = 0, drawn = -2, percent = -1, pressed = 0, result = -1;
	while (result < 0) {
		double t = now();
		if (looked < 0 || t - looked >= 0.9) {
			looked = t;
			// Drivers may come up while this runs.
			if (!l.file[0])
				find_light(&l, sys);
			for (int i = 0; i < INPUTS; i++) {
				char path[300];
				if (in[i].fd >= 0)
					continue;
				snprintf(path, sizeof(path), "%s/event%d", dev, i);
				in[i].fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
			}
			int cable;
			supplies(sys, &cable, &percent);
			if (cable == 1)
				seen = t;
			else if (seen < 0 ? t - start > SETTLE : t - seen > OUT) {
				// Without anything that knows of cables: better on than off.
				result = cable < 0 ? 1 : 3;
				break;
			}
		}
		int want = t < dark_at;
		if (want && drawn != percent) {
			draw(percent);
			drawn = percent;
		}
		if (want != lit) {
			light(&l, want ? LIGHT * l.most / 255 : 0);
			lit = want;
		}
		if (poll(in, INPUTS, 500) <= 0)
			continue;
		for (int i = 0; i < INPUTS && result < 0; i++) {
			if (in[i].fd < 0 || !in[i].revents)
				continue;
			struct input_event e;
			ssize_t n;
			while ((n = read(in[i].fd, &e, sizeof(e))) == (ssize_t)sizeof(e)) {
				if (e.type != EV_KEY)
					continue;
				if (e.value)
					dark_at = now() + stays;
				if (e.code != KEY_POWER)
					continue;
				if (e.value == 1)
					pressed = 1;
				else if (e.value == 0 && pressed)
					result = 0;
			}
			if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
				close(in[i].fd);
				in[i].fd = -1;
			}
		}
	}
	light(&l, result == 3 ? 0 : l.was > 0 ? l.was : NORMAL * l.most / 255);
	return result;
}

int main(int argc, char **argv) {
	if (argc == 2 && !strcmp(argv[1], "due"))
		return due();
	if (argc == 2 && !strcmp(argv[1], "wait"))
		return wait_for_it();
	fprintf(stderr, "usage: bassos-charge due | wait\n");
	return 2;
}
