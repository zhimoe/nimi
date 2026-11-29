#include "posix_instance.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

typedef struct NimiPosixMsgNode {
    struct NimiPosixMsgNode *next;
    size_t len;
    char data[1];
} NimiPosixMsgNode;

struct NimiPosixInstance {
    int lock_fd;
    int listen_fd;
    int stop_r;
    int stop_w;
    char sock_path[128];
    pthread_mutex_t queue_mu;
    NimiPosixMsgNode *head;
    NimiPosixMsgNode *tail;
};

static void set_cloexec(int fd) {
    if (fd < 0) return;
    int flags = fcntl(fd, F_GETFD);
    if (flags >= 0) fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
}

static void set_nonblock(int fd) {
    if (fd < 0) return;
    int flags = fcntl(fd, F_GETFL);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

static int write_all_timeout(int fd, const char *buf, size_t len, int timeout_ms) {
    size_t sent = 0;
    while (sent < len) {
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = POLLOUT;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, timeout_ms);
        if (pr <= 0) return 0;
        ssize_t n = send(fd, buf + sent, len - sent,
#ifdef MSG_NOSIGNAL
                         MSG_NOSIGNAL
#else
                         0
#endif
        );
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
            return 0;
        }
        if (n == 0) return 0;
        sent += (size_t)n;
    }
    return 1;
}

static int enqueue_message(NimiPosixInstance *h, const char *data, size_t len) {
    NimiPosixMsgNode *node =
        (NimiPosixMsgNode *)malloc(sizeof(NimiPosixMsgNode) + len);
    if (!node) return 0;
    node->next = NULL;
    node->len = len;
    memcpy(node->data, data, len);
    node->data[len] = '\0';

    pthread_mutex_lock(&h->queue_mu);
    if (h->tail) {
        h->tail->next = node;
        h->tail = node;
    } else {
        h->head = node;
        h->tail = node;
    }
    pthread_mutex_unlock(&h->queue_mu);
    return 1;
}

static void handle_client(NimiPosixInstance *h, int client,
                          NimiInstanceWake wake) {
    char *buf = (char *)malloc(65536);
    if (!buf) return;
    size_t used = 0;
    char *end = NULL;
    while (used < 65535) {
        struct pollfd fds[2] = {{client, POLLIN, 0}, {h->stop_r, POLLIN, 0}};
        int pr = poll(fds, 2, 500);
        if (pr <= 0 || fds[1].revents) break;
        ssize_t n = recv(client, buf + used, 65535 - used, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (n == 0) break;
        used += (size_t)n;
        end = memchr(buf, '\n', used);
        if (end) break;
    }
    if (end && end != buf && enqueue_message(h, buf, (size_t)(end - buf))) {
        if (wake) wake();
        write_all_timeout(client, "\1", 1, 500);
    }
    free(buf);
}

void nimi_posix_instance_listen(NimiPosixInstance *h, NimiInstanceWake wake) {
    if (!h) return;
    for (;;) {
        struct pollfd pfds[2];
        pfds[0].fd = h->listen_fd;
        pfds[0].events = POLLIN;
        pfds[0].revents = 0;
        pfds[1].fd = h->stop_r;
        pfds[1].events = POLLIN;
        pfds[1].revents = 0;
        int pr = poll(pfds, 2, -1);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR)) {
            break;
        }
        if (pfds[0].revents & POLLIN) {
            int client = accept(h->listen_fd, NULL, NULL);
            if (client >= 0) {
                set_cloexec(client);
#ifdef SO_NOSIGPIPE
                int one = 1;
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
                handle_client(h, client, wake);
                close(client);
            }
        }
    }
}

void nimi_posix_instance_stop(NimiPosixInstance *h) {
    if (!h || h->stop_w < 0) return;
    char b = 1;
    ssize_t r = write(h->stop_w, &b, 1);
    (void)r;
}

int nimi_posix_instance_pop(NimiPosixInstance *h, char *out_buf, size_t cap) {
    if (!h || !out_buf || cap == 0) return 0;
    pthread_mutex_lock(&h->queue_mu);
    NimiPosixMsgNode *node = h->head;
    if (node) {
        h->head = node->next;
        if (!h->head) h->tail = NULL;
    }
    pthread_mutex_unlock(&h->queue_mu);
    if (!node) return 0;

    size_t n = node->len < cap - 1 ? node->len : cap - 1;
    memcpy(out_buf, node->data, n);
    out_buf[n] = '\0';
    free(node);
    return 1;
}

int nimi_posix_instance_acquire(const char *lock_path, const char *sock_path,
                                NimiPosixInstance **out_handle) {
    if (out_handle) *out_handle = NULL;
    if (!lock_path || !sock_path) return -1;
    struct sockaddr_un addr;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) return -1;

    int lock_fd = open(lock_path, O_RDWR | O_CREAT
#ifdef O_NOFOLLOW
                                  | O_NOFOLLOW
#endif
#ifdef O_CLOEXEC
                                  | O_CLOEXEC
#endif
                       , 0600);
    if (lock_fd < 0) return -1;
    set_cloexec(lock_fd);

    if (flock(lock_fd, LOCK_EX | LOCK_NB) < 0) {
        int busy = (errno == EWOULDBLOCK || errno == EAGAIN);
        close(lock_fd);
        return busy ? 0 : -1;
    }

    unlink(sock_path);
    int listen_fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listen_fd < 0) {
        close(lock_fd);
        return -1;
    }
    set_cloexec(listen_fd);
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, sock_path, sizeof(addr.sun_path) - 1);

    if (bind(listen_fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        listen(listen_fd, 8) < 0) {
        close(listen_fd);
        close(lock_fd);
        return -1;
    }

    int pipes[2] = {-1, -1};
    if (pipe(pipes) < 0) {
        unlink(sock_path);
        close(listen_fd);
        close(lock_fd);
        return -1;
    }
    set_cloexec(pipes[0]);
    set_cloexec(pipes[1]);
    set_nonblock(pipes[1]);

    NimiPosixInstance *h = (NimiPosixInstance *)calloc(1, sizeof(*h));
    if (!h) {
        close(pipes[0]);
        close(pipes[1]);
        unlink(sock_path);
        close(listen_fd);
        close(lock_fd);
        return -1;
    }
    pthread_mutex_init(&h->queue_mu, NULL);
    h->lock_fd = lock_fd;
    h->listen_fd = listen_fd;
    h->stop_r = pipes[0];
    h->stop_w = pipes[1];
    strncpy(h->sock_path, sock_path, sizeof(h->sock_path) - 1);

    if (out_handle) *out_handle = h;
    return 1;
}

int nimi_posix_instance_forward(const char *sock_path, const char *payload,
                                size_t len) {
    if (!sock_path || !payload || len >= 65535) return 0;
    struct sockaddr_un addr;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) return 0;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, sock_path, sizeof(addr.sun_path) - 1);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    set_cloexec(fd);
    set_nonblock(fd);
#ifdef SO_NOSIGPIPE
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
    int delivered = 0;
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0 &&
        write_all_timeout(fd, payload, len, 500) &&
        write_all_timeout(fd, "\n", 1, 500)) {
        struct pollfd pfd = {fd, POLLIN, 0};
        char ack = 0;
        delivered = poll(&pfd, 1, 500) > 0 && recv(fd, &ack, 1, 0) == 1 && ack == 1;
    }
    close(fd);
    return delivered;
}

void nimi_posix_instance_release(NimiPosixInstance *h) {
    if (!h) return;
    pthread_mutex_lock(&h->queue_mu);
    NimiPosixMsgNode *cur = h->head;
    h->head = NULL;
    h->tail = NULL;
    pthread_mutex_unlock(&h->queue_mu);
    while (cur) {
        NimiPosixMsgNode *next = cur->next;
        free(cur);
        cur = next;
    }
    pthread_mutex_destroy(&h->queue_mu);

    if (h->sock_path[0]) {
        unlink(h->sock_path);
        h->sock_path[0] = '\0';
    }
    if (h->listen_fd >= 0) close(h->listen_fd);
    if (h->stop_r >= 0) close(h->stop_r);
    if (h->stop_w >= 0) close(h->stop_w);
    if (h->lock_fd >= 0) close(h->lock_fd);
    free(h);
}

unsigned int nimi_posix_uid(void) {
    return (unsigned int)getuid();
}

int nimi_posix_instance_dir(const char *path) {
    if (mkdir(path, 0700) != 0 && errno != EEXIST) return 0;
    struct stat info;
    return lstat(path, &info) == 0 && S_ISDIR(info.st_mode) &&
           info.st_uid == getuid() && (info.st_mode & 077) == 0;
}
