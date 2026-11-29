#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "instance.h"

typedef struct NimiWinMsgNode {
    struct NimiWinMsgNode *next;
    size_t len;
    char data[1];
} NimiWinMsgNode;

struct NimiWinInstance {
    HANDLE mutex;
    HANDLE pipe;
    HANDLE stop_event;
    HANDLE io_event;
    CRITICAL_SECTION queue_lock;
    NimiWinMsgNode *head;
    NimiWinMsgNode *tail;
};

static int pipe_io_wait(NimiWinInstance *h, OVERLAPPED *ov, DWORD *transferred,
                        DWORD timeout_ms) {
    HANDLE waits[2] = {h->io_event, h->stop_event};
    DWORD w = WaitForMultipleObjects(2, waits, FALSE, timeout_ms);
    if (w != WAIT_OBJECT_0) {
        CancelIoEx(h->pipe, ov);
        GetOverlappedResult(h->pipe, ov, transferred, TRUE);
        return 0;
    }
    return GetOverlappedResult(h->pipe, ov, transferred, FALSE) != 0;
}

static int pipe_write_all(NimiWinInstance *h, const void *data, DWORD len) {
    const BYTE *ptr = (const BYTE *)data;
    DWORD sent = 0;
    while (sent < len) {
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ResetEvent(h->io_event);
        ov.hEvent = h->io_event;
        DWORD wrote = 0;
        if (!WriteFile(h->pipe, ptr + sent, len - sent, &wrote, &ov)) {
            if (GetLastError() != ERROR_IO_PENDING) return 0;
            if (!pipe_io_wait(h, &ov, &wrote, 2000)) return 0;
        }
        if (wrote == 0) return 0;
        sent += wrote;
    }
    return 1;
}

static int enqueue_win_message(NimiWinInstance *h, const char *data, size_t len) {
    NimiWinMsgNode *node =
        (NimiWinMsgNode *)malloc(sizeof(NimiWinMsgNode) + len);
    if (!node) return 0;
    node->next = NULL;
    node->len = len;
    memcpy(node->data, data, len);
    node->data[len] = '\0';

    EnterCriticalSection(&h->queue_lock);
    if (h->tail) {
        h->tail->next = node;
        h->tail = node;
    } else {
        h->head = node;
        h->tail = node;
    }
    LeaveCriticalSection(&h->queue_lock);
    return 1;
}

static DWORD pipe_read(NimiWinInstance *h, void *buffer, DWORD capacity) {
    OVERLAPPED ov = {0};
    ResetEvent(h->io_event);
    ov.hEvent = h->io_event;
    DWORD count = 0;
    if (!ReadFile(h->pipe, buffer, capacity, &count, &ov) &&
        (GetLastError() != ERROR_IO_PENDING || !pipe_io_wait(h, &ov, &count, 500))) {
        return 0;
    }
    return count;
}

static void serve_pipe_client(NimiWinInstance *h, NimiWinInstanceWake wake) {
    DWORD pid = GetCurrentProcessId();
    if (!pipe_write_all(h, &pid, sizeof(pid))) return;

    char *buf = (char *)malloc(65536);
    if (!buf) return;
    size_t used = 0;
    char *end = NULL;
    while (used < 65535) {
        DWORD got = pipe_read(h, buf + used, (DWORD)(65535 - used));
        if (!got) break;
        used += got;
        end = memchr(buf, '\n', used);
        if (end) break;
    }
    if (end && end != buf && enqueue_win_message(h, buf, (size_t)(end - buf))) {
        if (wake) wake();
        if (pipe_write_all(h, "\1", 1)) {
            /* DisconnectNamedPipe discards unread bytes. Wait for the client
             * to read the ACK, while keeping shutdown bounded and cancellable. */
            BYTE receipt;
            pipe_read(h, &receipt, 1);
        }
    }
    free(buf);
}

void nimi_win_instance_listen(NimiWinInstance *h, NimiWinInstanceWake wake) {
    if (!h) return;
    for (;;) {
        if (WaitForSingleObject(h->stop_event, 0) == WAIT_OBJECT_0) break;
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ResetEvent(h->io_event);
        ov.hEvent = h->io_event;
        BOOL connected = ConnectNamedPipe(h->pipe, &ov);
        if (!connected) {
            DWORD err = GetLastError();
            if (err == ERROR_PIPE_CONNECTED) {
                connected = TRUE;
            } else if (err == ERROR_IO_PENDING) {
                DWORD dummy = 0;
                connected = pipe_io_wait(h, &ov, &dummy, INFINITE);
            }
        }
        if (!connected) {
            if (WaitForSingleObject(h->stop_event, 0) == WAIT_OBJECT_0) break;
            DisconnectNamedPipe(h->pipe);
            continue;
        }
        serve_pipe_client(h, wake);
        DisconnectNamedPipe(h->pipe);
    }
}

void nimi_win_instance_stop(NimiWinInstance *h) {
    if (h && h->stop_event) {
        SetEvent(h->stop_event);
    }
}

int nimi_win_instance_pop(NimiWinInstance *h, char *out_buf, size_t cap) {
    if (!h || !out_buf || cap == 0) return 0;
    EnterCriticalSection(&h->queue_lock);
    NimiWinMsgNode *node = h->head;
    if (node) {
        h->head = node->next;
        if (!h->head) h->tail = NULL;
    }
    LeaveCriticalSection(&h->queue_lock);
    if (!node) return 0;

    size_t n = node->len < cap - 1 ? node->len : cap - 1;
    memcpy(out_buf, node->data, n);
    out_buf[n] = '\0';
    free(node);
    return 1;
}

int nimi_win_instance_acquire(const wchar_t *mutex_name, const wchar_t *pipe_name,
                              NimiWinInstance **out_handle) {
    if (out_handle) *out_handle = NULL;
    if (!mutex_name || !pipe_name) return -1;

    HANDLE mutex = CreateMutexW(NULL, FALSE, mutex_name);
    if (!mutex) return -1;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        return 0;
    }

    HANDLE stop_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    HANDLE io_event = CreateEventW(NULL, TRUE, FALSE, NULL);
    HANDLE pipe = CreateNamedPipeW(
        pipe_name,
        PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        PIPE_UNLIMITED_INSTANCES,
        65536, 65536, 2000, NULL);
    if (!stop_event || !io_event || pipe == INVALID_HANDLE_VALUE) {
        if (pipe != INVALID_HANDLE_VALUE && pipe) CloseHandle(pipe);
        if (io_event) CloseHandle(io_event);
        if (stop_event) CloseHandle(stop_event);
        CloseHandle(mutex);
        return -1;
    }

    NimiWinInstance *h = (NimiWinInstance *)calloc(1, sizeof(*h));
    if (!h) {
        CloseHandle(pipe);
        CloseHandle(io_event);
        CloseHandle(stop_event);
        CloseHandle(mutex);
        return -1;
    }
    InitializeCriticalSection(&h->queue_lock);
    h->mutex = mutex;
    h->pipe = pipe;
    h->stop_event = stop_event;
    h->io_event = io_event;

    if (out_handle) *out_handle = h;
    return 1;
}

static int client_io(HANDLE pipe, HANDLE event, void *data, DWORD length, int write) {
    OVERLAPPED ov = {0};
    ResetEvent(event);
    ov.hEvent = event;
    DWORD done = 0;
    BOOL completed = write ? WriteFile(pipe, data, length, &done, &ov)
                           : ReadFile(pipe, data, length, &done, &ov);
    if (!completed) {
        if (GetLastError() != ERROR_IO_PENDING) return 0;
        if (WaitForSingleObject(event, 500) != WAIT_OBJECT_0) {
            CancelIoEx(pipe, &ov);
            GetOverlappedResult(pipe, &ov, &done, TRUE);
            return 0;
        }
        if (!GetOverlappedResult(pipe, &ov, &done, FALSE)) return 0;
    }
    return done == length;
}

int nimi_win_instance_forward(const wchar_t *pipe_name, const char *payload, size_t len) {
    if (!pipe_name || !payload || len >= 65535) return 0;
    HANDLE pipe = CreateFileW(pipe_name, GENERIC_READ | GENERIC_WRITE, 0, NULL,
                              OPEN_EXISTING, FILE_FLAG_OVERLAPPED, NULL);
    if (pipe == INVALID_HANDLE_VALUE) return 0;
    HANDLE event = CreateEventW(NULL, TRUE, FALSE, NULL);
    int delivered = 0;
    if (event) {
        DWORD pid = 0;
        BYTE newline = '\n', ack = 0;
        if (client_io(pipe, event, &pid, sizeof(pid), 0)) {
            AllowSetForegroundWindow(pid);
            delivered = client_io(pipe, event, (void *)payload, (DWORD)len, 1) &&
                        client_io(pipe, event, &newline, 1, 1) &&
                        client_io(pipe, event, &ack, 1, 0) && ack == 1;
            if (delivered) client_io(pipe, event, &ack, 1, 1);
        }
        CloseHandle(event);
    }
    CloseHandle(pipe);
    return delivered;
}

unsigned int nimi_win_instance_session(void) {
    DWORD session = 0;
    ProcessIdToSessionId(GetCurrentProcessId(), &session);
    return session;
}

void nimi_win_instance_release(NimiWinInstance *h) {
    if (!h) return;
    EnterCriticalSection(&h->queue_lock);
    NimiWinMsgNode *cur = h->head;
    h->head = NULL;
    h->tail = NULL;
    LeaveCriticalSection(&h->queue_lock);
    while (cur) {
        NimiWinMsgNode *next = cur->next;
        free(cur);
        cur = next;
    }
    DeleteCriticalSection(&h->queue_lock);

    if (h->pipe && h->pipe != INVALID_HANDLE_VALUE) CloseHandle(h->pipe);
    if (h->io_event) CloseHandle(h->io_event);
    if (h->stop_event) CloseHandle(h->stop_event);
    if (h->mutex) CloseHandle(h->mutex);
    free(h);
}
