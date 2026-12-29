// Every mount of a start in one program: from the shell each would cost a fork
// and an exec. It prints what it mounted and rcS does the rest. It also starts
// bassos-preload, and reads ahead what the frontend's System/warm.txt names.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define SAFE (MS_NOSUID | MS_NODEV | MS_NOEXEC)
#define CARD "/mnt/sdcard"
#define WHOLE "/run/bassos-card"
// The frontend picked last (frontends.sh).
#define CHOICE "/data/frontend"
#define READING "/run/bassos-preload.running"
#define WARM_MOST (32L << 20)

static char done[512] = "";

static int mounted(const char *type, const char *what, const char *where, unsigned long flags, const char *options)
{
	if (mount(what, where, type, flags, options))
		return 0;
	strcat(strcat(done, " "), where);
	return 1;
}

static int is_mount(const char *path, const char *parent)
{
	struct stat a, b;

	return !stat(path, &a) && !stat(parent, &b) && a.st_dev != b.st_dev;
}

static long long number(const char *disk, const char *file)
{
	char path[128], text[32] = "";
	int fd, n;

	snprintf(path, sizeof(path), "/sys/class/block/%s/%s", disk, file);
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	n = read(fd, text, sizeof(text) - 1);
	close(fd);
	return n > 0 ? atoll(text) : -1;
}

static int grown(const char *disk, const char *part)
{
	long long all = number(disk, "size"), start = number(part, "start"), size = number(part, "size");

	// 34 sectors: the backup GPT.
	return all > 0 && start > 0 && size > 0 && start + size >= all - 34;
}

static void frontend(char *dir, size_t len)
{
	char name[256] = "";
	FILE *f = fopen(CHOICE, "re");

	if (f) {
		if (!fgets(name, sizeof(name), f))
			name[0] = 0;
		fclose(f);
	}
	name[strcspn(name, "\r\n")] = 0;
	if (!name[0] || !strcmp(name, ".") || !strcmp(name, "..") || strchr(name, '/'))
		snprintf(dir, len, CARD);
	else
		snprintf(dir, len, CARD "/Frontends/%s", name);
}

static void warm(const char *dir)
{
	char line[256], path[640];
	long left = WARM_MOST;
	FILE *f;

	snprintf(path, sizeof(path), "%s/System/warm.txt", dir);
	f = fopen(path, "re");
	if (!f)
		return;
	while (left > 0 && fgets(line, sizeof(line), f)) {
		struct stat st;
		int fd;

		line[strcspn(line, "\r\n")] = 0;
		if (!line[0] || line[0] == '#' || strstr(line, ".."))
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, line);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size <= left) {
			readahead(fd, 0, st.st_size);
			left -= st.st_size;
		}
		close(fd);
	}
	fclose(f);
}

static void quiet(void)
{
	// rcS waits until nothing has its output open.
	int i, null = open("/dev/null", O_RDWR);

	for (i = 0; null >= 0 && i < 3; i++)
		dup2(null, i);
}

static void preload(void)
{
	static const char tool[] = "/usr/bin/bassos-preload", list[] = "/usr/share/bassos/preload.list";
	int fd;
	pid_t pid;

	if (access(tool, X_OK) || access(list, R_OK))
		return;
	fd = open(READING, O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
	if (fd < 0)
		return;
	close(fd);
	pid = fork();
	if (!pid) {
		quiet();
		pid = fork();
		if (!pid) {
			execl(tool, tool, list, (char *)NULL);
			_exit(127);
		}
		if (pid > 0)
			waitpid(pid, NULL, 0);
		unlink(READING);
		_exit(0);
	}
	if (pid > 0)
		strcat(done, " preload");
	else
		unlink(READING);
}

int main(int argc, char **argv)
{
	const char *disk = argc > 1 ? argv[1] : "/dev/mmcblk1";
	const char *name = strrchr(disk, '/') ? strrchr(disk, '/') + 1 : disk;
	const char *sep = name[0] && strchr("0123456789", name[strlen(name) - 1]) ? "p" : "";
	static const char *const dirs[] = {
		"/var/lib", "/var/lib/alsa", "/var/lib/dbus", "/var/log", "/var/tmp", "/var/empty", "/run/dbus",
	};
	char data[96], card[96], dir[320];
	unsigned int i;
	int there = 0;

	umask(022);
	mounted("proc", "proc", "/proc", SAFE, NULL);
	mounted("sysfs", "sysfs", "/sys", SAFE, NULL);
	if (is_mount("/dev", "/"))
		strcat(done, " /dev");
	else
		mounted("devtmpfs", "devtmpfs", "/dev", 0, NULL);
	if (mounted("tmpfs", "tmpfs", "/run", 0, "mode=755,size=32m"))
		preload();
	if (!utimensat(AT_FDCWD, "/dev/input", (const struct timespec[2]){ { 1, 0 }, { 1, 0 } }, 0))
		strcat(done, " /dev/input");
	mkdir("/dev/pts", 0755);
	mkdir("/dev/shm", 0755);
	mounted("devpts", "devpts", "/dev/pts", 0, "gid=5,mode=620");
	mounted("tmpfs", "tmpfs", "/dev/shm", 0, "mode=1777,size=256m");
	mounted("tmpfs", "tmpfs", "/tmp", 0, "mode=1777,size=256m");
	mounted("debugfs", "debugfs", "/sys/kernel/debug", SAFE, NULL);
	if (mounted("tmpfs", "tmpfs", "/var", 0, "mode=755,size=64m")) {
		for (i = 0; i < sizeof(dirs) / sizeof(*dirs); i++)
			mkdir(dirs[i], 0755);
		if (symlink("/run", "/var/run") && errno != EEXIST)
			perror("/var/run");
	}

	snprintf(data, sizeof(data), "%.80s%s5", disk, sep);
	snprintf(card, sizeof(card), "%.80s%s6", disk, sep);
	if (mounted("ext4", data, "/data", MS_NOATIME, NULL)
	    && access("/data/expand-storage-pending", F_OK) && access("/data/update/state", F_OK)
	    && grown(name, strrchr(card, '/') ? strrchr(card, '/') + 1 : card))
		there = mounted("vfat", card, CARD, MS_NOATIME, "utf8,iocharset=iso8859-1,shortname=mixed");

	if (there && !access(CARD "/Frontends", F_OK) && !mkdir(WHOLE, 0755)
	    && !mounted(NULL, CARD, WHOLE, MS_BIND, NULL))
		rmdir(WHOLE);

	puts(done[0] ? done + 1 : done);
	fflush(stdout);
	if (there && !fork()) {
		quiet();
		frontend(dir, sizeof(dir));
		warm(dir);
		_exit(0);
	}
	return 0;
}
