//   bassos-preload LIST        read the parts of files in LIST into the page cache
//   bassos-preload -w KB LIST  with at most KB asked for and not read yet
//   bassos-preload -r FILE...  print a LIST of what is cached of each FILE
// A line is path, size, first page and pages, with tabs between them. A file of
// another size is skipped.
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#define PAGE 4096UL
// Large enough to keep the card busy, small enough that other reads do not wait
// long behind it.
#define WINDOW_KB 512UL
#define RING 64
// A gap this small is cheaper to read than another request.
#define JOIN_PAGES 8UL

static int record(const char *path)
{
	struct stat st;
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0 || fstat(fd, &st) < 0 || st.st_size <= 0) {
		if (fd >= 0)
			close(fd);
		return -1;
	}
	size_t pages = ((size_t)st.st_size + PAGE - 1) / PAGE;
	void *map = mmap(NULL, (size_t)st.st_size, PROT_NONE, MAP_SHARED, fd, 0);
	unsigned char *vec = malloc(pages);
	if (map == MAP_FAILED || !vec || mincore(map, (size_t)st.st_size, vec) < 0) {
		close(fd);
		return -1;
	}
	size_t start = 0, len = 0;
	for (size_t i = 0; i <= pages; i++) {
		int in = i < pages && (vec[i] & 1);
		if (in && len && i - (start + len) <= JOIN_PAGES) {
			len = i + 1 - start;
		} else if (in) {
			if (len)
				printf("%s\t%lld\t%zu\t%zu\n", path, (long long)st.st_size, start, len);
			start = i;
			len = 1;
		}
	}
	if (len)
		printf("%s\t%lld\t%zu\t%zu\n", path, (long long)st.st_size, start, len);
	munmap(map, (size_t)st.st_size);
	free(vec);
	close(fd);
	return 0;
}

struct range {
	int fd;
	unsigned long first, pages;
};

static unsigned long queue_kb(dev_t dev, const char *name)
{
	const char *up[] = { "", "../" };
	for (int i = 0; i < 2; i++) {
		char path[128];
		unsigned long kb = 0;
		snprintf(path, sizeof path, "/sys/dev/block/%u:%u/%squeue/%s",
			 major(dev), minor(dev), up[i], name);
		FILE *f = fopen(path, "r");
		if (!f)
			continue;
		if (fscanf(f, "%lu", &kb) != 1)
			kb = 0;
		fclose(f);
		return kb;
	}
	return 0;
}

// readahead() silently cuts a request to the largest of the device's request
// size and its read-ahead window.
static unsigned long piece_pages(dev_t dev, unsigned long window)
{
	unsigned long io = queue_kb(dev, "max_sectors_kb");
	unsigned long ra = queue_kb(dev, "read_ahead_kb");
	unsigned long pages = (io > ra ? io : ra) / (PAGE / 1024);
	if (!pages)
		pages = 32;
	if (pages > window / 2)
		pages = window / 2;
	return pages ? pages : 1;
}

struct window {
	struct range ring[RING];
	int head, count;
	unsigned long pages;
};

// Reading one byte of the last page waits for the whole piece.
static void settle(struct window *w)
{
	const struct range *r = &w->ring[w->head];
	char byte;
	ssize_t got = pread(r->fd, &byte, 1, (off_t)(r->first + r->pages - 1) * PAGE);
	(void)got;
	w->pages -= r->pages;
	w->head = (w->head + 1) % RING;
	w->count--;
}

static void settle_all(struct window *w)
{
	while (w->count)
		settle(w);
}

static int preload(const char *list, unsigned long window)
{
	FILE *f = fopen(list, "r");
	if (!f)
		return 1;
	static struct window w;
	char line[4352], open_path[4096] = "";
	unsigned long piece = 32;
	int fd = -1;
	while (fgets(line, sizeof line, f)) {
		char *path = line, *tab = strchr(line, '\t');
		long long size;
		unsigned long first, pages;
		if (line[0] == '#' || !tab)
			continue;
		*tab = '\0';
		if (sscanf(tab + 1, "%lld\t%lu\t%lu", &size, &first, &pages) != 3)
			continue;
		size_t len = strlen(path);
		if (len >= sizeof open_path)
			continue;
		if (strcmp(path, open_path) != 0) {
			struct stat st;
			settle_all(&w);
			if (fd >= 0)
				close(fd);
			memcpy(open_path, path, len + 1);
			fd = open(path, O_RDONLY | O_CLOEXEC);
			if (fd >= 0 && (fstat(fd, &st) < 0 || st.st_size != size)) {
				close(fd);
				fd = -1;
			}
			if (fd >= 0)
				piece = piece_pages(st.st_dev, window);
		}
		if (fd < 0)
			continue;
		while (pages) {
			unsigned long take = pages < piece ? pages : piece;
			while (w.count && (w.count == RING || w.pages + take > window))
				settle(&w);
			readahead(fd, (off_t)first * PAGE, take * PAGE);
			w.ring[(w.head + w.count++) % RING] = (struct range){ fd, first, take };
			w.pages += take;
			first += take;
			pages -= take;
		}
	}
	settle_all(&w);
	if (fd >= 0)
		close(fd);
	fclose(f);
	return 0;
}

int main(int argc, char **argv)
{
	unsigned long window_kb = WINDOW_KB;
	if (argc >= 3 && strcmp(argv[1], "-r") == 0) {
		int bad = 0;
		for (int i = 2; i < argc; i++)
			bad |= record(argv[i]) < 0;
		return bad;
	}
	if (argc == 4 && strcmp(argv[1], "-w") == 0) {
		char *end;
		window_kb = strtoul(argv[2], &end, 10);
		if (argv[2][0] >= '0' && argv[2][0] <= '9' && !*end && window_kb >= 8 && window_kb <= 1048576) {
			argv += 2;
			argc = 2;
		}
	}
	if (argc == 2 && argv[1][0] != '-')
		return preload(argv[1], window_kb / (PAGE / 1024));
	fprintf(stderr, "usage: bassos-preload [-w KB] LIST | bassos-preload -r FILE...\n");
	return 2;
}
