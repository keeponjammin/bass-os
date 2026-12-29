//   bassos-menu held      exit 0 while SELECT is held
//   bassos-menu choose MESSAGE CURRENT KEY NAME [KEY NAME...]
//                         exit 0 with the picked KEY on stdout, 3 to switch off
#include "screen.h"

#include <ctype.h>
#include <linux/input.h>
#include <poll.h>

#define INPUTS 16
#define HELD_MS 120 // the joypad is only looked at while it is open, every 10 ms
#define IDLE 300.0
#define ROW 68
#define ROW_W 520
#define ROWS 6 // on the screen at once; the list scrolls past that

static const uint8_t PANEL[3] = {34, 34, 34};
static const uint8_t EDGE[3] = {96, 96, 96};
static const uint8_t TEXT[3] = {242, 242, 242};
static const uint8_t PLAIN[3] = {150, 150, 150};
static const uint8_t DIM[3] = {110, 110, 110};

static double now(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static void open_inputs(struct pollfd *in) {
	const char *dev = env_or("BASSOS_INPUT", "/dev/input");
	for (int i = 0; i < INPUTS; i++) {
		char path[300];
		if (in[i].fd >= 0)
			continue;
		snprintf(path, sizeof(path), "%s/event%d", dev, i);
		in[i] = (struct pollfd){open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC), POLLIN, 0};
	}
}

static int next_key(struct pollfd *in, int *code, int *value) {
	for (int i = 0; i < INPUTS; i++) {
		struct input_event e;
		ssize_t n;
		if (in[i].fd < 0)
			continue;
		while ((n = read(in[i].fd, &e, sizeof(e))) == (ssize_t)sizeof(e)) {
			if (e.type != EV_KEY || e.value > 1)
				continue;
			*code = e.code;
			*value = e.value;
			return 1;
		}
		if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
			close(in[i].fd);
			in[i].fd = -1;
		}
	}
	return 0;
}

static int held(void) {
	struct pollfd in[INPUTS];
	for (int i = 0; i < INPUTS; i++)
		in[i].fd = -1;
	open_inputs(in);
	double until = now() + HELD_MS / 1000.0;
	do {
		int code, value;
		while (next_key(in, &code, &value))
			if (code == BTN_SELECT && value)
				return 0;
		for (int i = 0; i < INPUTS; i++) {
			uint8_t keys[KEY_MAX / 8 + 1] = {0};
			if (in[i].fd >= 0 && ioctl(in[i].fd, EVIOCGKEY(sizeof(keys)), keys) >= 0 &&
			    keys[BTN_SELECT / 8] >> BTN_SELECT % 8 & 1)
				return 0;
		}
		nap_ms(10);
	} while (now() < until);
	return 1;
}

static void label(const Asset *a, char *out, size_t len, const char *name, int most) {
	size_t n = 0;
	for (; *name && n + 1 < len; name++) {
		unsigned char c = (unsigned char)*name;
		if ((c & 0xC0) == 0x80) // the rest of a character that is not ASCII
			continue;
		out[n++] = c < 0x20 || c > 0x7E ? '?' : (char)toupper(c);
	}
	out[n] = 0;
	if (text_width(a, 0, out) <= most)
		return;
	while (n > 3) {
		out[--n] = 0;
		memcpy(out + n - 3, "...", 3);
		if (text_width(a, 0, out) <= most)
			return;
	}
}

static void draw(const Screen *s, const Asset *a, const char *message, char **items, int count, int at) {
	char line[128];
	int shown = count < ROWS ? count : ROWS;
	int first = at - shown / 2;
	first = first > count - shown ? count - shown : first;
	first = first < 0 ? 0 : first;
	int top = s->h / 2 - shown * ROW / 2 + 16, x = (s->w - ROW_W) / 2;
	uint32_t black = pack(s, 0, 0, 0);
	for (int py = 0; py < s->h; py++)
		for (int px = 0; px < s->w; px++)
			put(s, px, py, black);
	centred(s, a, 0, top - 72, TEXT, "CHOOSE A FRONTEND");
	label(a, line, sizeof(line), message, s->w - 48);
	centred(s, a, 0, top - 32, PLAIN, line);
	for (int i = 0; i < shown; i++) {
		int n = first + i, y = top + i * ROW, on = n == at;
		if (on) {
			round_rect(s, x, y + 4, ROW_W, ROW - 8, 30, EDGE);
			round_rect(s, x + 1, y + 5, ROW_W - 2, ROW - 10, 29, PANEL);
		}
		label(a, line, sizeof(line), items[2 * n + 1], ROW_W - 56);
		centred(s, a, 0, y + (ROW - a->line) / 2 + a->base, on ? TEXT : PLAIN, line);
	}
	if (first > 0)
		round_rect(s, s->w / 2 - 20, top - 8, 40, 4, 2, DIM);
	if (first + shown < count)
		round_rect(s, s->w / 2 - 20, top + shown * ROW + 4, 40, 4, 2, DIM);
	centred(s, a, 0, s->h - 40, DIM, "A TO START");
}

static int choose(const char *message, const char *current, char **items, int count) {
	const char *pending = env_or("BASSOS_SPLASH_PENDING", PENDING);
	const char *test_fb = getenv("BASSOS_SPLASH_FB");
	int real = !test_fb || !*test_fb;
	double idle = atof(env_or("BASSOS_MENU_IDLE", "0"));
	if (idle <= 0)
		idle = IDLE;
	for (int i = 0; i < 250 && access(pending, F_OK) == 0; i++)
		nap_ms(20);
	Asset a;
	Screen s;
	if (load_asset(&a, env_or("BASSOS_SPLASH_ASSET", ASSET)) || open_screen(&s, real ? FB : test_fb, real))
		return 1;
	// Drawn in memory first: reading back from the framebuffer is slow.
	Screen back = s;
	back.mem = calloc(1, s.len);
	if (!back.mem)
		return 1;

	int at = 0, drawn = -1, power = 0;
	for (int i = 0; i < count; i++)
		if (!strcmp(items[2 * i], current))
			at = i;
	struct pollfd in[INPUTS];
	for (int i = 0; i < INPUTS; i++)
		in[i].fd = -1;
	double last = now(), looked = -1;
	for (;;) {
		if (looked < 0 || now() - looked > 1) { // drivers may come up while this runs
			looked = now();
			open_inputs(in);
		}
		if (drawn != at) {
			draw(&back, &a, message, items, count, at);
			memcpy(s.mem, back.mem, (size_t)s.stride * s.h);
			if (drawn < 0)
				show(&s);
			drawn = at;
		}
		if (now() - last > idle)
			return 3;
		poll(in, INPUTS, 250);
		int code, value;
		while (next_key(in, &code, &value)) {
			last = now();
			if (code == KEY_POWER) {
				if (!value && power)
					return 3;
				power = value;
				continue;
			}
			if (!value)
				continue;
			if (code == BTN_DPAD_UP)
				at = (at + count - 1) % count;
			else if (code == BTN_DPAD_DOWN)
				at = (at + 1) % count;
			else if (code == BTN_EAST || code == BTN_START) {
				memset(s.mem, 0, (size_t)s.stride * s.h); // black, until it draws
				puts(items[2 * at]);
				return 0;
			}
		}
	}
}

int main(int argc, char **argv) {
	if (argc == 2 && !strcmp(argv[1], "held"))
		return held();
	if (argc >= 6 && argc % 2 == 0 && !strcmp(argv[1], "choose"))
		return choose(argv[2], argv[3], argv + 4, (argc - 4) / 2);
	fprintf(stderr, "usage: bassos-menu held | choose MESSAGE CURRENT KEY NAME [KEY NAME...]\n");
	return 2;
}
