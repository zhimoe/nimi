#ifndef NIMI_WINDOWS_INSTANCE_H
#define NIMI_WINDOWS_INSTANCE_H
#include <stddef.h>
#include <wchar.h>

typedef struct NimiWinInstance NimiWinInstance;
typedef void (*NimiWinInstanceWake)(void);

int nimi_win_instance_acquire(const wchar_t *mutex_name, const wchar_t *pipe_name,
                              NimiWinInstance **out_handle);
void nimi_win_instance_listen(NimiWinInstance *handle, NimiWinInstanceWake wake);
void nimi_win_instance_stop(NimiWinInstance *handle);
int nimi_win_instance_pop(NimiWinInstance *handle, char *out_buf, size_t cap);
int nimi_win_instance_forward(const wchar_t *pipe_name, const char *payload,
                              size_t len);
unsigned int nimi_win_instance_session(void);
void nimi_win_instance_release(NimiWinInstance *handle);

#endif
