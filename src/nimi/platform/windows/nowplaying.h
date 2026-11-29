#ifndef NIMI_WINDOWS_NOWPLAYING_H
#define NIMI_WINDOWS_NOWPLAYING_H
#include <stddef.h>
#include <stdint.h>
#include <wchar.h>

#define NIMI_MEDIA_READY 0x8006

/* Command codes match PlatformMediaCommand enum ordinals:
   0=Play, 1=Pause, 2=TogglePlayPause, 3=Stop, 4=Next, 5=Previous, 6=Seek */
int32_t nimi_smtc_set(void *dispatch_hwnd, const wchar_t *title, const wchar_t *artist,
                   const wchar_t *album, const uint8_t *artwork, size_t artwork_len,
                   double duration_sec, double position_sec, int playing,
                   unsigned int command_mask);
void nimi_smtc_clear(void);
void nimi_smtc_shutdown(void);
int nimi_smtc_pop_command(int *out_cmd, double *out_position_sec);

#endif
