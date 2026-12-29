// bassos-splash --logo                        the boot logo
// bassos-splash --important PROGRESS MESSAGE  a status pill under it (-1: no bar)
// bassos-splash --battery PERCENT             the charging screen (-1: unknown)
#include "screen.h"

// The pill, on the 720x720 panel.
#define BAND_Y 596
#define BAND_H 84
#define PILL_H 56
#define PILL_PAD 28
#define BAR_H 3
static const uint8_t PANEL[3] = {24, 24, 24};
static const uint8_t EDGE[3] = {64, 64, 64};
static const uint8_t TEXT[3] = {242, 242, 242};
static const uint8_t TRACK[3] = {52, 52, 52};
static const uint8_t FILL[3] = {200, 200, 200};

static void draw_pill(const Screen *s, const Asset *a, int prog, const char *msg) {
	int band = BAND_Y + (s->h - a->h) / 2;
	draw_logo(s, a, band, band + BAND_H);
	int tw = text_width(a, 0, msg);
	int w = tw + 2 * PILL_PAD;
	if (w < s->w * 2 / 5)
		w = s->w * 2 / 5;
	if (w > s->w - 24)
		w = s->w - 24;
	int x = (s->w - w) / 2, y = band + (BAND_H - PILL_H) / 2;
	round_rect(s, x, y, w, PILL_H, PILL_H / 2, EDGE);
	round_rect(s, x + 1, y + 1, w - 2, PILL_H - 2, PILL_H / 2 - 1, PANEL);
	int text_bottom = y + PILL_H;
	if (prog >= 0) {
		int bx = x + PILL_PAD, bw = w - 2 * PILL_PAD, by = y + PILL_H - 13;
		round_rect(s, bx, by, bw, BAR_H, 1, TRACK);
		int fw = bw * (prog > 100 ? 100 : prog) / 100;
		if (fw > 0)
			round_rect(s, bx, by, fw, BAR_H, 1, FILL);
		text_bottom = by - 2;
	}
	int baseline = y + (text_bottom - y - a->line) / 2 + a->base;
	draw_text(s, a, 0, x + (w - tw) / 2, baseline, TEXT, msg);
}

// The bolt, in 64ths of its height, grown by `more` pixels.
static int in_bolt(double px, double py, double height, double more) {
	static const double P[6][2] = {{8, -32}, {-18, 6}, {-3, 6}, {-8, 32}, {18, -8}, {3, -8}};
	double u = height / 64;
	int inside = 0;
	for (int i = 0, j = 5; i < 6; j = i++) {
		double ax = P[i][0] * u, ay = P[i][1] * u, bx = P[j][0] * u, by = P[j][1] * u;
		if ((ay > py) != (by > py) && px < (bx - ax) * (py - ay) / (by - ay) + ax)
			inside = !inside;
		double dx = bx - ax, dy = by - ay, t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy);
		t = t < 0 ? 0 : t > 1 ? 1 : t;
		dx = px - ax - t * dx, dy = py - ay - t * dy;
		if (more > 0 && dx * dx + dy * dy <= more * more)
			return 1;
	}
	return inside;
}

static void draw_bolt(const Screen *s, int cx, int cy, int height, int more, const uint8_t col[3]) {
	for (int y = -height / 2 - more; y <= height / 2 + more; y++)
		for (int x = -height / 2 - more; x <= height / 2 + more; x++) {
			int hits = 0;
			for (int i = 0; i < 16; i++)
				hits += in_bolt(x + (i % 4 + 0.5) / 4, y + (i / 4 + 0.5) / 4, height, more);
			blend(s, cx + x, cy + y, col, hits * 255 / 16);
		}
}

static void draw_battery(const Screen *s, const Asset *a, int percent) {
	static const uint8_t BLACK[3] = {0, 0, 0}, INSIDE[3] = {120, 120, 120}, DIM[3] = {120, 120, 120};
	const int w = 288, h = 144, edge = 7, gap = 8, nub = 14;
	int x = (s->w - w - nub) / 2, y = s->h / 2 - 190;
	uint32_t black = pack(s, 0, 0, 0);
	for (int py = 0; py < s->h; py++)
		for (int px = 0; px < s->w; px++)
			put(s, px, py, black);
	round_rect(s, x + w - 14, y + h / 2 - 28, nub + 14, 56, 9, FILL);
	round_rect(s, x, y, w, h, 24, FILL);
	round_rect(s, x + edge, y + edge, w - 2 * edge, h - 2 * edge, 24 - edge, BLACK);
	int in = edge + gap, full = w - 2 * in;
	int part = percent < 0 ? 0 : full * percent / 100;
	if (part > 0)
		round_rect(s, x + in, y + in, part < 20 ? 20 : part, h - 2 * in, 10, INSIDE);
	if (percent < 100) {
		draw_bolt(s, x + w / 2, y + h / 2, 92, 7, BLACK);
		draw_bolt(s, x + w / 2, y + h / 2, 92, 0, TEXT);
	}
	if (percent >= 0) {
		char p[16];
		snprintf(p, sizeof(p), "%d%%", percent);
		centred(s, a, 1, y + h + 128, TEXT, p);
	}
	centred(s, a, 0, y + h + 182, FILL, percent >= 100 ? "FULL" : "CHARGING");
	centred(s, a, 0, s->h - 60, DIM, "POWER BUTTON TO START");
}

int main(int argc, char **argv) {
	const char *pending = env_or("BASSOS_SPLASH_PENDING", PENDING);
	const char *test_fb = getenv("BASSOS_SPLASH_FB");
	const char *fb = test_fb && *test_fb ? test_fb : FB;
	int logo = argc == 2 && !strcmp(argv[1], "--logo");
	int pill = argc == 4 && !strcmp(argv[1], "--important") && argv[3][0];
	int battery = argc == 3 && !strcmp(argv[1], "--battery");
	if (!logo && !pill && !battery) {
		fprintf(stderr, "usage: bassos-splash --logo | --important PROGRESS MESSAGE | --battery PERCENT\n");
		return 2;
	}

	Asset a;
	int have = load_asset(&a, env_or("BASSOS_SPLASH_ASSET", ASSET)) == 0;
	Screen s;
	int rc = 0;
	if (logo) {
		for (int i = 0; i < 100 && access(fb, F_OK); i++)
			nap_ms(20);
		if (have && open_screen(&s, fb, !test_fb) == 0) {
			draw_logo(&s, &a, 0, s.h);
			show(&s);
		} else {
			rc = 1;
		}
		unlink(pending);
		return rc;
	}

	char *end;
	errno = 0;
	long prog = strtol(argv[2], &end, 10);
	if (errno || *end || end == argv[2] || prog < -1 || (battery && prog > 100))
		return 2;
	for (int i = 0; i < 250 && access(pending, F_OK) == 0; i++)
		nap_ms(20);
	if (!have || open_screen(&s, fb, !test_fb))
		return 1;
	if (battery)
		draw_battery(&s, &a, (int)prog);
	else
		draw_pill(&s, &a, (int)prog, argv[3]);
	show(&s);
	return 0;
}
