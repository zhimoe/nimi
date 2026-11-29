#ifndef NIMI_WINDOWS_AUDIO_H
#define NIMI_WINDOWS_AUDIO_H
#include <stdint.h>
#include <wchar.h>

typedef struct NimiWinAudio NimiWinAudio;

NimiWinAudio *nimi_win_audio_open(const wchar_t *path, int force_fakesink,
                                  char *err_buf, int err_size);
void nimi_win_audio_close(NimiWinAudio *p);
int nimi_win_audio_play(NimiWinAudio *p);
void nimi_win_audio_pause(NimiWinAudio *p);
int nimi_win_audio_playing(NimiWinAudio *p);
double nimi_win_audio_duration(NimiWinAudio *p);
double nimi_win_audio_position(NimiWinAudio *p);
void nimi_win_audio_seek(NimiWinAudio *p, double seconds);
void nimi_win_audio_set_volume(NimiWinAudio *p, float volume);
int nimi_win_audio_take_finished(NimiWinAudio *p);

#endif
