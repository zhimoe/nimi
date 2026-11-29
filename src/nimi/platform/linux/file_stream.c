/* An exact disk slice for GUnixInputStream, with socket backpressure and
 * no GTK development headers or additional link-time dependencies. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    int file;
    int writer;
    int64_t remaining;
} FileStream;

static void *send_file_slice(void *arg) {
    FileStream *stream = arg;
    char buffer[65536];
    while (stream->remaining > 0) {
        size_t size = stream->remaining < (int64_t)sizeof(buffer)
            ? (size_t)stream->remaining : sizeof(buffer);
        ssize_t count = read(stream->file, buffer, size);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        ssize_t sent = 0;
        while (sent < count) {
            ssize_t n = send(stream->writer, buffer + sent,
                             (size_t)(count - sent), MSG_NOSIGNAL);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) goto done;
            sent += n;
        }
        stream->remaining -= count;
    }
done:
    close(stream->file);
    close(stream->writer);
    free(stream);
    return NULL;
}

int nimi_linux_file_stream(const char *path, int64_t offset, int64_t length) {
    int file = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW);
    if (file < 0) return -1;
    struct stat info;
    int sockets[2];
    if (fstat(file, &info) != 0 || !S_ISREG(info.st_mode) ||
        lseek(file, offset, SEEK_SET) < 0 ||
        socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sockets) != 0) {
        close(file);
        return -1;
    }
    FileStream *stream = malloc(sizeof(*stream));
    if (stream) {
        *stream = (FileStream){file, sockets[1], length};
        pthread_t worker;
        if (pthread_create(&worker, NULL, send_file_slice, stream) == 0) {
            pthread_detach(worker);
            return sockets[0];
        }
        free(stream);
    }
    close(file);
    close(sockets[0]);
    close(sockets[1]);
    return -1;
}
