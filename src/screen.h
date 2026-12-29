// Drawing on the framebuffer, shared by bassos-splash and bassos-menu.
#ifndef BASSOS_SCREEN_H
#define BASSOS_SCREEN_H

#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define ASSET "/usr/share/bassos/splash.bin"
// rcS makes this and --logo removes it: whatever else draws waits for that.
#define PENDING "/run/bassos-splash.pending"
#define FB "/dev/fb0"

static const char BIG[] = "0123456789%";

typedef struct {
	const uint8_t *logo, *font;
	uint32_t logo_len, font_len;
	int w, h, line, base;
	const uint8_t *glyph[95];
	const uint8_t *big[11]; // BIG's, for the battery's percentage
} Asset;

typedef struct {
	uint8_t *mem;
	size_t len;
	int w, h, stride, bpp;
	struct fb_bitfield r, g, b;
	int fd, real;
	struct fb_var_screeninfo var;
} Screen;

static inline uint16_t le16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static inline uint32_t le32(const uint8_t *p) { return le16(p) | (uint32_t)le16(p + 2) << 16; }

static inline void nap_ms(long ms) {
	struct timespec t = {ms / 1000, (ms % 1000) * 1000000L};
	nanosleep(&t, NULL);
}

static inline uint8_t *slurp(const char *path, size_t *len) {
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return NULL;
	struct stat st;
	uint8_t *buf = NULL;
	if (fstat(fd, &st) == 0 && st.st_size > 0 && (buf = malloc((size_t)st.st_size))) {
		size_t got = 0;
		while (got < (size_t)st.st_size) {
			ssize_t n = read(fd, buf + got, (size_t)st.st_size - got);
			if (n <= 0)
				break;
			got += (size_t)n;
		}
		if (got != (size_t)st.st_size) {
			free(buf);
			buf = NULL;
		}
		*len = got;
	}
	close(fd);
	return buf;
}

static inline int load_glyphs(const uint8_t **out, int count, const uint8_t *g, const uint8_t *end) {
	for (int i = 0; i < count; i++) {
		if (end - g < 5 || end - g - 5 < (ptrdiff_t)g[2] * g[3])
			return -1;
		out[i] = g;
		g += 5 + (size_t)g[2] * g[3];
	}
	return 0;
}

// The format is in tools/mksplash.py.
static inline int load_asset(Asset *a, const char *path) {
	size_t len = 0;
	uint8_t *p = slurp(path, &len);
	if (!p || len < 22 || memcmp(p, "BSPL", 4) || p[4] != 2)
		return -1;
	a->w = le16(p + 6);
	a->h = le16(p + 8);
	a->line = le16(p + 10);
	a->base = le16(p + 12);
	a->logo_len = le32(p + 14);
	a->font_len = le32(p + 18);
	if ((uint64_t)22 + a->logo_len + a->font_len > len || a->logo_len % 4)
		return -1;
	a->logo = p + 22;
	a->font = a->logo + a->logo_len;
	const uint8_t *big = a->font + a->font_len;
	if (load_glyphs(a->glyph, 95, a->font, big))
		return -1;
	return load_glyphs(a->big, 11, big, p + len);
}

static inline uint32_t pack(const Screen *s, uint8_t r, uint8_t g, uint8_t b) {
	return (uint32_t)(r >> (8 - s->r.length)) << s->r.offset |
	       (uint32_t)(g >> (8 - s->g.length)) << s->g.offset |
	       (uint32_t)(b >> (8 - s->b.length)) << s->b.offset;
}

static inline void put(const Screen *s, int x, int y, uint32_t px) {
	if (x < 0 || y < 0 || x >= s->w || y >= s->h)
		return;
	uint8_t *d = s->mem + (size_t)y * s->stride + (size_t)x * (s->bpp / 8);
	if (s->bpp == 32)
		*(uint32_t *)d = px;
	else
		*(uint16_t *)d = (uint16_t)px;
}

static inline void get_rgb(const Screen *s, int x, int y, uint8_t c[3]) {
	const uint8_t *d = s->mem + (size_t)y * s->stride + (size_t)x * (s->bpp / 8);
	uint32_t px = s->bpp == 32 ? *(const uint32_t *)d : *(const uint16_t *)d;
	const struct fb_bitfield *f[3] = {&s->r, &s->g, &s->b};
	for (int i = 0; i < 3; i++) {
		uint32_t v = (px >> f[i]->offset) & ((1u << f[i]->length) - 1);
		c[i] = (uint8_t)(v << (8 - f[i]->length));
	}
}

static inline void blend(const Screen *s, int x, int y, const uint8_t col[3], int alpha) {
	if (alpha <= 0 || x < 0 || y < 0 || x >= s->w || y >= s->h)
		return;
	if (alpha >= 255) {
		put(s, x, y, pack(s, col[0], col[1], col[2]));
		return;
	}
	uint8_t under[3];
	get_rgb(s, x, y, under);
	put(s, x, y, pack(s, (uint8_t)((col[0] * alpha + under[0] * (255 - alpha)) / 255),
	                  (uint8_t)((col[1] * alpha + under[1] * (255 - alpha)) / 255),
	                  (uint8_t)((col[2] * alpha + under[2] * (255 - alpha)) / 255)));
}

static inline void draw_logo(const Screen *s, const Asset *a, int y0, int y1) {
	int ox = (s->w - a->w) / 2, oy = (s->h - a->h) / 2;
	if (y0 == 0 && y1 == s->h && (ox || oy)) {
		uint32_t black = pack(s, 0, 0, 0);
		for (int y = 0; y < s->h; y++)
			for (int x = 0; x < s->w; x++)
				put(s, x, y, black);
	}
	long total = (long)a->w * a->h;
	long from = (long)(y0 - oy) * a->w, to = (long)(y1 - oy) * a->w;
	if (from < 0)
		from = 0;
	if (to > total)
		to = total;
	long pos = 0;
	for (uint32_t i = 0; i + 4 <= a->logo_len && pos < to; i += 4) {
		const uint8_t *r = a->logo + i;
		long n = r[0] + 1;
		if (pos + n > from) {
			uint32_t px = pack(s, r[1], r[2], r[3]);
			long k1 = pos + n < to ? pos + n : to;
			for (long p = pos < from ? from : pos; p < k1; p++)
				put(s, (int)(p % a->w) + ox, (int)(p / a->w) + oy, px);
		}
		pos += n;
	}
}

// How much of pixel (x, y) a rounded rectangle covers, 0-255.
static inline int cover(int x, int y, int rx, int ry, int rw, int rh, int rad) {
	int hits = 0;
	for (int sy = 0; sy < 4; sy++)
		for (int sx = 0; sx < 4; sx++) {
			double px = x + (sx + 0.5) / 4, py = y + (sy + 0.5) / 4;
			if (px < rx || py < ry || px >= rx + rw || py >= ry + rh)
				continue;
			double cx = px < rx + rad ? rx + rad : px > rx + rw - rad ? rx + rw - rad : px;
			double cy = py < ry + rad ? ry + rad : py > ry + rh - rad ? ry + rh - rad : py;
			if ((px - cx) * (px - cx) + (py - cy) * (py - cy) <= (double)rad * rad)
				hits++;
		}
	return hits * 255 / 16;
}

static inline void round_rect(const Screen *s, int x, int y, int w, int h, int rad, const uint8_t col[3]) {
	for (int py = y; py < y + h; py++)
		for (int px = x; px < x + w; px++) {
			int inner = px >= x + rad && px < x + w - rad;
			blend(s, px, py, col, inner ? 255 : cover(px, py, x, y, w, h, rad));
		}
}

static inline const uint8_t *glyph(const Asset *a, int big, char c) {
	if (!big)
		return c >= 0x20 && c < 0x7F ? a->glyph[c - 0x20] : NULL;
	const char *at = c ? strchr(BIG, c) : NULL;
	return at ? a->big[at - BIG] : NULL;
}

static inline int text_width(const Asset *a, int big, const char *msg) {
	int w = 0;
	for (; *msg; msg++) {
		const uint8_t *g = glyph(a, big, *msg);
		w += g ? g[4] : 0;
	}
	return w;
}

static inline void draw_text(const Screen *s, const Asset *a, int big, int x, int baseline, const uint8_t col[3], const char *msg) {
	for (; *msg; msg++) {
		const uint8_t *g = glyph(a, big, *msg);
		if (!g)
			continue;
		int left = (int8_t)g[0], top = (int8_t)g[1], gw = g[2], gh = g[3];
		for (int y = 0; y < gh; y++)
			for (int xx = 0; xx < gw; xx++)
				blend(s, x + left + xx, baseline - top + y, col, g[5 + y * gw + xx]);
		x += g[4];
	}
}

static inline void centred(const Screen *s, const Asset *a, int big, int baseline, const uint8_t col[3], const char *msg) {
	draw_text(s, a, big, (s->w - text_width(a, big, msg)) / 2, baseline, col, msg);
}

static inline int open_screen(Screen *s, const char *path, int real) {
	memset(s, 0, sizeof(*s));
	s->real = real;
	s->fd = open(path, real ? O_RDWR | O_CLOEXEC : O_RDWR | O_CREAT | O_CLOEXEC, 0644);
	if (s->fd < 0)
		return -1;
	if (real) {
		struct fb_fix_screeninfo fix;
		if (ioctl(s->fd, FBIOGET_VSCREENINFO, &s->var) < 0 ||
		    ioctl(s->fd, FBIOGET_FSCREENINFO, &fix) < 0 ||
		    (s->var.bits_per_pixel != 32 && s->var.bits_per_pixel != 16))
			return -1;
		s->w = (int)s->var.xres;
		s->h = (int)s->var.yres;
		s->stride = (int)fix.line_length;
		s->bpp = (int)s->var.bits_per_pixel;
		s->r = s->var.red;
		s->g = s->var.green;
		s->b = s->var.blue;
		s->len = fix.smem_len ? fix.smem_len : (size_t)fix.line_length * s->var.yres_virtual;
	} else {
		s->w = s->h = 720;
		s->bpp = 32;
		s->stride = 720 * 4;
		s->r = (struct fb_bitfield){16, 8, 0};
		s->g = (struct fb_bitfield){8, 8, 0};
		s->b = (struct fb_bitfield){0, 8, 0};
		s->len = (size_t)s->stride * s->h;
		if (ftruncate(s->fd, (off_t)s->len) < 0)
			return -1;
	}
	s->mem = mmap(NULL, s->len, PROT_READ | PROT_WRITE, MAP_SHARED, s->fd, 0);
	return s->mem == MAP_FAILED ? -1 : 0;
}

static inline void show(Screen *s) {
	if (!s->real)
		return;
	// This is what lights the panel.
	ioctl(s->fd, FBIOBLANK, FB_BLANK_UNBLANK);
	s->var.xoffset = s->var.yoffset = 0;
	if (ioctl(s->fd, FBIOPAN_DISPLAY, &s->var) < 0) {
		s->var.activate = FB_ACTIVATE_NOW | FB_ACTIVATE_FORCE;
		ioctl(s->fd, FBIOPUT_VSCREENINFO, &s->var);
	}
}

static inline const char *env_or(const char *name, const char *dflt) {
	const char *v = getenv(name);
	return v && *v ? v : dflt;
}

#endif
