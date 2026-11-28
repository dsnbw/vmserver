/*
 * VMServer - SysV Shared Memory (SHM) Shim for Android PRoot Environments
 * Emulates shmget/shmat/shmdt/shmctl via mmap-backed files in /dev/shm so
 * PostgreSQL and SysV-IPC daemons run reliably on unrooted Android devices.
 *
 * Build: gcc -shared -fPIC -O2 -o /usr/local/lib/libshmshim.so shm_shim.c
 */
#define _GNU_SOURCE
#include <sys/types.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

#define SHM_DIR "/dev/shm"

static int next_id = 1000;

int shmget(key_t key, size_t size, int shmflg) {
    int id = (key == IPC_PRIVATE || key == 0) ? (next_id++) : (int)key;
    char path[256];
    snprintf(path, sizeof(path), "%s/.shm_seg_%d", SHM_DIR, id);

    if (shmflg & IPC_CREAT) {
        int fd = open(path, O_RDWR | O_CREAT, 0600);
        if (fd < 0) return -1;
        if (size > 0) {
            if (ftruncate(fd, (off_t)size) < 0) {
                close(fd);
                return -1;
            }
        }
        close(fd);
    } else {
        if (access(path, F_OK) != 0) {
            errno = ENOENT;
            return -1;
        }
    }
    return id;
}

void *shmat(int shmid, const void *shmaddr, int shmflg) {
    (void)shmflg;
    char path[256];
    snprintf(path, sizeof(path), "%s/.shm_seg_%d", SHM_DIR, shmid);
    int fd = open(path, O_RDWR);
    if (fd < 0) return (void *)-1;
    struct stat st;
    if (fstat(fd, &st) < 0) {
        close(fd);
        return (void *)-1;
    }
    void *addr = mmap((void *)shmaddr, (size_t)st.st_size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    return addr;
}

int shmdt(const void *shmaddr) {
    (void)shmaddr;
    return 0;
}

int shmctl(int shmid, int cmd, struct shmid_ds *buf) {
    char path[256];
    snprintf(path, sizeof(path), "%s/.shm_seg_%d", SHM_DIR, shmid);
    if (cmd == IPC_RMID) {
        unlink(path);
        return 0;
    }
    if (cmd == IPC_STAT && buf) {
        struct stat st;
        if (stat(path, &st) == 0) {
            memset(buf, 0, sizeof(*buf));
            buf->shm_segsz = (size_t)st.st_size;
            buf->shm_nattch = 1;
            return 0;
        }
        return -1;
    }
    return 0;
}
