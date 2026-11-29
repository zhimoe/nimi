#ifndef NIMI_POSIX_INSTANCE_H
#define NIMI_POSIX_INSTANCE_H
#include <stddef.h>

typedef struct NimiPosixInstance NimiPosixInstance;
typedef void (*NimiInstanceWake)(void);

/* Returns:
   1  -> primary instance acquired lock and bound socket (*out_handle set)
   0  -> another instance holds the lock
  -1  -> locking unavailable (e.g. read-only directory) */
int nimi_posix_instance_acquire(const char *lock_path, const char *sock_path,
                                NimiPosixInstance **out_handle);

/* Blocking accept/read loop; run on a dedicated worker thread. */
void nimi_posix_instance_listen(NimiPosixInstance *handle, NimiInstanceWake wake);

/* Signals `nimi_posix_instance_listen` to exit cleanly. */
void nimi_posix_instance_stop(NimiPosixInstance *handle);

/* Pops the oldest queued line into `out_buf` (NUL-terminated).
   Returns 1 if popped, 0 if empty. */
int nimi_posix_instance_pop(NimiPosixInstance *handle, char *out_buf, size_t cap);

/* Returns 1 if forwarded and acknowledged by primary, 0 otherwise. */
int nimi_posix_instance_forward(const char *sock_path, const char *payload,
                                size_t len);

void nimi_posix_instance_release(NimiPosixInstance *handle);
unsigned int nimi_posix_uid(void);
int nimi_posix_instance_dir(const char *path);

#endif
