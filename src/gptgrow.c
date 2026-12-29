// Grows the games partition to the end of the card, in both partition tables
// and in the running kernel.
// Exit 0: grown. 1: it already fills the card. 2: nothing was written.
#include <linux/blkpg.h>
#include <sys/ioctl.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define SECTOR 512u
#define ENTRIES 8u
#define ENTRY 128u
#define TABLE (ENTRIES * ENTRY)
#define TABLE_SECTORS (TABLE / SECTOR)
#define HDR 92u
#define GROWN 0
#define ALREADY 1
#define REFUSED 2

static uint32_t crc32(const uint8_t *buf, size_t len) {
	uint32_t crc = ~0u;
	for (size_t i = 0; i < len; i++) {
		crc ^= buf[i];
		for (int bit = 0; bit < 8; bit++)
			crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1u));
	}
	return ~crc;
}

static uint64_t get(const uint8_t *p, int bytes) {
	uint64_t out = 0;
	for (int i = bytes - 1; i >= 0; i--)
		out = out << 8 | p[i];
	return out;
}

static void set(uint8_t *p, int bytes, uint64_t v) {
	for (int i = 0; i < bytes; i++, v >>= 8)
		p[i] = (uint8_t)v;
}

static int fail(const char *what) {
	fprintf(stderr, "gptgrow: %s%s%s\n", what, errno ? ": " : "", errno ? strerror(errno) : "");
	return REFUSED;
}

static int put(int fd, const void *buf, size_t len, uint64_t lba) {
	ssize_t wrote = pwrite(fd, buf, len, (off_t)(lba * SECTOR));
	return wrote == (ssize_t)len ? 0 : -1;
}

static int named(const uint8_t *e, const char *name) {
	size_t i = 0;
	for (; name[i]; i++)
		if (e[56 + 2 * i] != (uint8_t)name[i] || e[57 + 2 * i])
			return 0;
	return e[56 + 2 * i] == 0 && e[57 + 2 * i] == 0;
}

static int used(const uint8_t *e) {
	static const uint8_t zero[16];
	return memcmp(e, zero, sizeof zero) != 0;
}

int main(int argc, char *argv[]) {
	if (argc != 2) {
		fprintf(stderr, "usage: gptgrow DISK\n");
		return REFUSED;
	}
	errno = 0;
	int fd = open(argv[1], O_RDWR | O_CLOEXEC);
	if (fd < 0)
		return fail("open");
	off_t size = lseek(fd, 0, SEEK_END);
	if (size < (off_t)(64 * SECTOR))
		return fail("the disk has no size");
	uint64_t total = (uint64_t)size / SECTOR;
	uint64_t last_usable = total - 2 - TABLE_SECTORS;
	uint64_t backup_table = last_usable + 1, backup_hdr = total - 1;

	uint8_t hdr[SECTOR], table[TABLE], mbr[SECTOR];
	if (pread(fd, hdr, SECTOR, SECTOR) != SECTOR || pread(fd, table, TABLE, 2 * SECTOR) != TABLE)
		return fail("read the table");
	errno = 0;
	if (memcmp(hdr, "EFI PART", 8) || get(hdr + 12, 4) != HDR)
		return fail("no GPT header at LBA 1");
	uint8_t check[HDR];
	memcpy(check, hdr, HDR);
	set(check + 16, 4, 0);
	if (crc32(check, HDR) != get(hdr + 16, 4))
		return fail("the GPT header's CRC is wrong");
	if (get(hdr + 72, 8) != 2 || get(hdr + 80, 4) != ENTRIES || get(hdr + 84, 4) != ENTRY)
		return fail("not the table mkgpt.py writes (8 entries of 128 bytes at LBA 2)");
	if (crc32(table, TABLE) != get(hdr + 88, 4))
		return fail("the partition entries' CRC is wrong");

	uint8_t *grow = NULL;
	uint64_t latest = 0;
	unsigned pno = 0;
	for (unsigned i = 0; i < ENTRIES; i++) {
		uint8_t *e = table + i * ENTRY;
		if (!used(e))
			continue;
		if (get(e + 32, 8) > latest)
			latest = get(e + 32, 8);
		if (named(e, "primary")) {
			grow = e;
			pno = i + 1;
		}
	}
	if (!grow)
		return fail("no partition named primary");
	uint64_t start = get(grow + 32, 8), end = get(grow + 40, 8);
	if (start != latest)
		return fail("primary is not the partition that starts last");
	if (end >= last_usable) {
		printf("p%u already ends at the last usable sector (%llu)\n", pno, (unsigned long long)end);
		close(fd);
		return ALREADY;
	}
	if (start >= last_usable)
		return fail("primary starts past the end of the disk");

	set(grow + 40, 8, last_usable);
	uint32_t table_crc = crc32(table, TABLE);
	for (int backup = 1; backup >= 0; backup--) {
		uint8_t out[SECTOR] = {0};
		memcpy(out, hdr, HDR);
		set(out + 24, 8, backup ? backup_hdr : 1);
		set(out + 32, 8, backup ? 1 : backup_hdr);
		set(out + 48, 8, last_usable);
		set(out + 72, 8, backup ? backup_table : 2);
		set(out + 88, 4, table_crc);
		set(out + 16, 4, 0);
		set(out + 16, 4, crc32(out, HDR));
		// The backup first: the primary header is what makes it count.
		if (backup && (put(fd, table, TABLE, backup_table) || put(fd, out, SECTOR, backup_hdr)))
			return fail("write the backup table");
		if (!backup)
			memcpy(hdr, out, SECTOR);
	}
	if (fsync(fd) || put(fd, table, TABLE, 2) || put(fd, hdr, SECTOR, 1))
		return fail("write the primary table");
	if (pread(fd, mbr, SECTOR, 0) == SECTOR && mbr[450] == 0xEE) {
		set(mbr + 458, 4, total - 1 > 0xFFFFFFFFu ? 0xFFFFFFFFu : total - 1);
		if (put(fd, mbr, SECTOR, 0))
			return fail("write the protective MBR");
	}
	if (fsync(fd))
		return fail("sync");

	struct blkpg_partition part = {
		.start = (long long)(start * SECTOR),
		.length = (long long)((last_usable - start + 1) * SECTOR),
		.pno = (int)pno,
	};
	struct blkpg_ioctl_arg arg = {.op = BLKPG_RESIZE_PARTITION, .datalen = sizeof(part), .data = &part};
	// ENOTTY: an image file.
	if (ioctl(fd, BLKPG, &arg) && errno != ENOTTY)
		perror("gptgrow: BLKPG (the kernel keeps the old size until a reread)");
	printf("p%u grown: sectors %llu-%llu, was -%llu\n", pno, (unsigned long long)start,
	       (unsigned long long)last_usable, (unsigned long long)end);
	close(fd);
	return GROWN;
}
