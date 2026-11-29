#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmsystem.h>
#include <ole2.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include "audio.h"

#define NIMI_AUDIO_BUFFERS 4
#define NIMI_CHUNK_MS 20

typedef struct {
    WAVEHDR hdr;
    int16_t *pcm;
    int prepared;
    int in_flight;
} NimiWaveSlot;

struct NimiWinAudio {
    CRITICAL_SECTION lock;
    int16_t *samples;
    uint64_t total_frames;
    uint32_t sample_rate;
    uint16_t channels;

    uint64_t cursor_frame;
    uint64_t base_frame;
    uint64_t device_origin;
    LARGE_INTEGER qpc_freq;
    LARGE_INTEGER play_start_qpc;

    float volume;
    int playing;
    int finished_pending;
    int reached_eof;
    int clock_only;
    int closing;

    HWAVEOUT wave_out;
    int wave_opened;
    HANDLE thread;
    HANDLE wake_event;
    NimiWaveSlot slots[NIMI_AUDIO_BUFFERS];
};

static void set_err(char *buf, int size, const char *msg) {
    if (!buf || size <= 0) return;
    strncpy(buf, msg ? msg : "audio error", (size_t)size - 1);
    buf[size - 1] = '\0';
}

static uint16_t rd_u16(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t rd_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int16_t clamp_i16(double v) {
    if (v >= 32767.0) return 32767;
    if (v <= -32768.0) return -32768;
    return (int16_t)lrint(v);
}

/* --- Native RIFF/WAV decoder (PCM 8/16/24/32-bit & IEEE float 32/64-bit) - */

static int decode_wav_bytes(const uint8_t *data, size_t size,
                            int16_t **out_samples, uint64_t *out_frames,
                            uint32_t *out_rate, uint16_t *out_channels) {
    if (!data || size < 44) return 0;
    if (memcmp(data, "RIFF", 4) != 0 || memcmp(data + 8, "WAVE", 4) != 0) {
        return 0;
    }
    uint16_t format_tag = 0;
    uint16_t channels = 0;
    uint32_t sample_rate = 0;
    uint16_t block_align = 0;
    uint16_t bits_per_sample = 0;
    const uint8_t *pcm_ptr = NULL;
    size_t pcm_size = 0;

    size_t pos = 12;
    while (pos + 8 <= size) {
        const uint8_t *chunk_id = data + pos;
        uint32_t chunk_len = rd_u32(data + pos + 4);
        pos += 8;
        size_t avail = (chunk_len <= size - pos) ? (size_t)chunk_len : (size - pos);
        if (memcmp(chunk_id, "fmt ", 4) == 0 && avail >= 16) {
            format_tag = rd_u16(data + pos);
            channels = rd_u16(data + pos + 2);
            sample_rate = rd_u32(data + pos + 4);
            block_align = rd_u16(data + pos + 12);
            bits_per_sample = rd_u16(data + pos + 14);
            if (format_tag == 0xFFFE && avail >= 40) {
                /* WAVE_FORMAT_EXTENSIBLE: SubFormat GUID first uint16 is 1 or 3 */
                format_tag = rd_u16(data + pos + 24);
            }
        } else if (memcmp(chunk_id, "data", 4) == 0) {
            pcm_ptr = data + pos;
            pcm_size = avail;
            break;
        }
        size_t step = (size_t)chunk_len + ((chunk_len & 1u) ? 1u : 0u);
        if (step > size - pos) break;
        pos += step;
    }

    if (!pcm_ptr || channels == 0 || channels > 8 ||
        sample_rate < 1000 || sample_rate > 384000) {
        return 0;
    }
    if (format_tag != 1 && format_tag != 3) return 0;
    size_t bytes_per_sample = bits_per_sample / 8;
    if (bytes_per_sample == 0) return 0;
    size_t frame_stride = block_align >= channels * bytes_per_sample
                        ? block_align : (channels * bytes_per_sample);
    if (frame_stride == 0) return 0;

    uint64_t frames = pcm_size / frame_stride;
    uint16_t out_ch = channels > 2 ? 2 : channels;
    size_t total_out = (size_t)(frames * out_ch);
    int16_t *dst = (int16_t *)calloc(total_out > 0 ? total_out : 1, sizeof(int16_t));
    if (!dst) return 0;

    for (uint64_t f = 0; f < frames; f++) {
        const uint8_t *row = pcm_ptr + (size_t)f * frame_stride;
        for (uint16_t c = 0; c < out_ch; c++) {
            const uint8_t *sp = row + (size_t)c * bytes_per_sample;
            int16_t sample = 0;
            if (format_tag == 1) {
                if (bits_per_sample == 8) {
                    sample = (int16_t)(((int)sp[0] - 128) * 256);
                } else if (bits_per_sample == 16) {
                    uint16_t u = rd_u16(sp);
                    memcpy(&sample, &u, sizeof(sample));
                } else if (bits_per_sample == 24) {
                    int32_t v = (int32_t)sp[0] | ((int32_t)sp[1] << 8) |
                                ((int32_t)(int8_t)sp[2] << 16);
                    sample = (int16_t)(v >> 8);
                } else if (bits_per_sample == 32) {
                    uint32_t u = rd_u32(sp);
                    int32_t v = 0;
                    memcpy(&v, &u, sizeof(v));
                    sample = (int16_t)(v >> 16);
                } else {
                    free(dst);
                    return 0;
                }
            } else if (format_tag == 3) {
                if (bits_per_sample == 32) {
                    float fv = 0.0f;
                    memcpy(&fv, sp, sizeof(fv));
                    if (!isfinite(fv)) fv = 0.0f;
                    sample = clamp_i16((double)fv * 32767.0);
                } else if (bits_per_sample == 64) {
                    double dv = 0.0;
                    memcpy(&dv, sp, sizeof(dv));
                    if (!isfinite(dv)) dv = 0.0;
                    sample = clamp_i16(dv * 32767.0);
                } else {
                    free(dst);
                    return 0;
                }
            }
            dst[(size_t)f * out_ch + c] = sample;
        }
    }

    *out_samples = dst;
    *out_frames = frames;
    *out_rate = sample_rate;
    *out_channels = out_ch;
    return 1;
}

static int decode_wav_file(const wchar_t *path, int16_t **out_samples,
                           uint64_t *out_frames, uint32_t *out_rate,
                           uint16_t *out_channels) {
    HANDLE fh = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL,
                            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (fh == INVALID_HANDLE_VALUE) return 0;
    LARGE_INTEGER sz;
    if (!GetFileSizeEx(fh, &sz) || sz.QuadPart < 44 ||
        sz.QuadPart > (LONGLONG)(256 * 1024 * 1024)) {
        CloseHandle(fh);
        return 0;
    }
    uint8_t header[12];
    DWORD got = 0;
    if (!ReadFile(fh, header, 12, &got, NULL) || got != 12 ||
        memcmp(header, "RIFF", 4) != 0 || memcmp(header + 8, "WAVE", 4) != 0) {
        CloseHandle(fh);
        return 0;
    }
    SetFilePointer(fh, 0, NULL, FILE_BEGIN);
    size_t total = (size_t)sz.QuadPart;
    uint8_t *buf = (uint8_t *)malloc(total);
    if (!buf) {
        CloseHandle(fh);
        return 0;
    }
    size_t read_total = 0;
    while (read_total < total) {
        DWORD chunk = (DWORD)((total - read_total) > (1 << 20)
                              ? (1 << 20) : (total - read_total));
        if (!ReadFile(fh, buf + read_total, chunk, &got, NULL) || got == 0) break;
        read_total += got;
    }
    CloseHandle(fh);
    int ok = decode_wav_bytes(buf, read_total, out_samples, out_frames,
                              out_rate, out_channels);
    free(buf);
    return ok;
}

/* --- Media Foundation dynamic COM fallback (MP3, FLAC, AAC/M4A, WMA...) -- */

static const GUID kMFMediaType_Audio =
    {0x73647561, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID kMFAudioFormat_PCM =
    {0x00000001, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
static const GUID kMF_MT_MAJOR_TYPE =
    {0x48eba18e, 0xf8c9, 0x4687, {0xbf, 0x11, 0x0a, 0x74, 0xc9, 0xf9, 0x6a, 0x8f}};
static const GUID kMF_MT_SUBTYPE =
    {0xf7e34c9a, 0x42e8, 0x4714, {0xb7, 0x4b, 0xcb, 0x29, 0xd7, 0x2c, 0x35, 0xe5}};
static const GUID kMF_MT_AUDIO_BITS_PER_SAMPLE =
    {0xf2deb57f, 0x40fa, 0x4764, {0xaa, 0x33, 0xed, 0x4f, 0x2d, 0x1f, 0xf6, 0x69}};
static const GUID kMF_MT_AUDIO_NUM_CHANNELS =
    {0x37e48bf5, 0x645e, 0x4c5b, {0x89, 0xde, 0xad, 0xa9, 0xe2, 0x9b, 0x69, 0x6a}};
static const GUID kMF_MT_AUDIO_SAMPLES_PER_SECOND =
    {0x5faeeae7, 0x0290, 0x4c31, {0x9e, 0x8a, 0xc5, 0x34, 0xf6, 0x8d, 0x9d, 0xba}};

static int append_pcm_sample(IMFSample *sample, uint8_t **pcm,
                             size_t *length, size_t *capacity) {
    IMFMediaBuffer *buffer = NULL;
    if (FAILED(IMFSample_ConvertToContiguousBuffer(sample, &buffer))) return 0;
    BYTE *bytes = NULL;
    DWORD count = 0;
    int ok = 0;
    if (SUCCEEDED(IMFMediaBuffer_Lock(buffer, &bytes, NULL, &count))) {
        if (count <= SIZE_MAX - *length && *length + count > *capacity) {
            size_t needed = *length + count;
            size_t doubled = *capacity <= SIZE_MAX / 2 ? *capacity * 2 : needed;
            size_t new_capacity = needed > doubled ? needed : doubled;
            uint8_t *grown = (uint8_t *)realloc(*pcm, new_capacity);
            if (grown) {
                *pcm = grown;
                *capacity = new_capacity;
            }
        }
        if (count <= *capacity - *length) {
            if (count) memcpy(*pcm + *length, bytes, count);
            *length += count;
            ok = 1;
        }
        IMFMediaBuffer_Unlock(buffer);
    }
    IMFMediaBuffer_Release(buffer);
    return ok;
}

static int decode_mf_file(const wchar_t *path, int16_t **out_samples,
                          uint64_t *out_frames, uint32_t *out_rate,
                          uint16_t *out_channels) {
    HMODULE mfplat = LoadLibraryW(L"mfplat.dll");
    HMODULE mfrw = LoadLibraryW(L"mfreadwrite.dll");
    IMFSourceReader *reader = NULL;
    IMFMediaType *target = NULL;
    IMFMediaType *actual = NULL;
    HRESULT com = E_FAIL;
    int started = 0, ok = 0;
    uint8_t *pcm = NULL;

    typedef HRESULT (WINAPI *StartupFn)(ULONG, DWORD);
    typedef HRESULT (WINAPI *ShutdownFn)(void);
    typedef HRESULT (WINAPI *CreateTypeFn)(IMFMediaType **);
    typedef HRESULT (WINAPI *CreateReaderFn)(LPCWSTR, IMFAttributes *, IMFSourceReader **);
    ShutdownFn shutdown = NULL;
    if (!mfplat || !mfrw) goto done;
    StartupFn startup = (StartupFn)GetProcAddress(mfplat, "MFStartup");
    shutdown = (ShutdownFn)GetProcAddress(mfplat, "MFShutdown");
    CreateTypeFn create_type = (CreateTypeFn)GetProcAddress(mfplat, "MFCreateMediaType");
    CreateReaderFn create_reader = (CreateReaderFn)GetProcAddress(mfrw, "MFCreateSourceReaderFromURL");
    if (!startup || !shutdown || !create_type || !create_reader) goto done;

    com = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(com) && com != RPC_E_CHANGED_MODE) goto done;
    if (FAILED(startup(MF_VERSION, MFSTARTUP_LITE))) goto done;
    started = 1;

    const DWORD stream = MF_SOURCE_READER_FIRST_AUDIO_STREAM;
    if (FAILED(create_reader(path, NULL, &reader)) ||
        FAILED(create_type(&target)) ||
        FAILED(IMFMediaType_SetGUID(target, &kMF_MT_MAJOR_TYPE, &kMFMediaType_Audio)) ||
        FAILED(IMFMediaType_SetGUID(target, &kMF_MT_SUBTYPE, &kMFAudioFormat_PCM)) ||
        FAILED(IMFMediaType_SetUINT32(target, &kMF_MT_AUDIO_BITS_PER_SAMPLE, 16)) ||
        FAILED(IMFSourceReader_SetCurrentMediaType(reader, stream, NULL, target)) ||
        FAILED(IMFSourceReader_GetCurrentMediaType(reader, stream, &actual))) goto done;

    UINT32 channels = 0, rate = 0, bits = 0;
    if (FAILED(IMFMediaType_GetUINT32(actual, &kMF_MT_AUDIO_NUM_CHANNELS, &channels)) ||
        FAILED(IMFMediaType_GetUINT32(actual, &kMF_MT_AUDIO_SAMPLES_PER_SECOND, &rate)) ||
        FAILED(IMFMediaType_GetUINT32(actual, &kMF_MT_AUDIO_BITS_PER_SAMPLE, &bits)) ||
        channels < 1 || channels > 8 || rate < 1000 || rate > 384000 || bits != 16) goto done;

    size_t length = 0, capacity = 0;
    for (;;) {
        DWORD flags = 0;
        IMFSample *sample = NULL;
        HRESULT hr = IMFSourceReader_ReadSample(reader, stream, 0, NULL, &flags, NULL, &sample);
        int valid = SUCCEEDED(hr) && !(flags & (MF_SOURCE_READERF_ERROR |
                                                 MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED));
        if (sample) {
            if (valid) valid = append_pcm_sample(sample, &pcm, &length, &capacity);
            IMFSample_Release(sample);
        }
        if (!valid) goto done;
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }

    size_t frames = length / (channels * sizeof(int16_t));
    if (frames == 0) goto done;
    int16_t *samples = (int16_t *)pcm;
    if (channels > 2) {
        for (size_t frame = 0; frame < frames; frame++) {
            samples[frame * 2] = samples[frame * channels];
            samples[frame * 2 + 1] = samples[frame * channels + 1];
        }
    }
    *out_samples = samples;
    *out_frames = frames;
    *out_rate = rate;
    *out_channels = (uint16_t)(channels > 2 ? 2 : channels);
    pcm = NULL;
    ok = 1;

done:
    free(pcm);
    if (actual) IMFMediaType_Release(actual);
    if (target) IMFMediaType_Release(target);
    if (reader) IMFSourceReader_Release(reader);
    if (started) shutdown();
    if (SUCCEEDED(com)) CoUninitialize();
    if (mfrw) FreeLibrary(mfrw);
    if (mfplat) FreeLibrary(mfplat);
    return ok;
}

/* --- Timing & waveOut streaming ------------------------------------------ */

static uint64_t clock_current_frame(NimiWinAudio *p) {
    if (!p->playing) return p->base_frame;
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    double elapsed = (double)(now.QuadPart - p->play_start_qpc.QuadPart) /
                     (double)p->qpc_freq.QuadPart;
    if (elapsed < 0.0) elapsed = 0.0;
    uint64_t delta = (uint64_t)(elapsed * (double)p->sample_rate);
    uint64_t pos = p->base_frame + delta;
    if (pos >= p->total_frames) {
        p->base_frame = 0;
        p->cursor_frame = 0;
        p->playing = 0;
        p->reached_eof = 1;
        p->finished_pending = 1;
        return 0;
    }
    return pos;
}

static void update_state_locked(NimiWinAudio *p) {
    if (p->clock_only) {
        (void)clock_current_frame(p);
    }
}

static uint64_t current_frame_locked(NimiWinAudio *p) {
    if (p->clock_only || !p->playing) return clock_current_frame(p);
    MMTIME time = {0};
    time.wType = TIME_SAMPLES;
    if (waveOutGetPosition(p->wave_out, &time, sizeof(time)) != MMSYSERR_NOERROR) {
        return p->base_frame;
    }
    uint64_t samples;
    switch (time.wType) {
    case TIME_SAMPLES: samples = time.u.sample; break;
    case TIME_BYTES: samples = time.u.cb / (p->channels * sizeof(int16_t)); break;
    case TIME_MS: samples = (uint64_t)time.u.ms * p->sample_rate / 1000; break;
    default: return p->base_frame;
    }
    return p->device_origin + samples;
}

static DWORD WINAPI audio_feeder_thread(LPVOID arg) {
    NimiWinAudio *p = (NimiWinAudio *)arg;
    uint32_t chunk_frames = (p->sample_rate * NIMI_CHUNK_MS) / 1000;
    if (chunk_frames < 64) chunk_frames = 64;
    size_t chunk_samples = (size_t)chunk_frames * p->channels;
    while (1) {
        EnterCriticalSection(&p->lock);
        if (p->closing) {
            LeaveCriticalSection(&p->lock);
            break;
        }

        if (p->playing && p->wave_opened && !p->clock_only) {
            int active_slots = 0;
            for (int i = 0; i < NIMI_AUDIO_BUFFERS; i++) {
                NimiWaveSlot *slot = &p->slots[i];
                if (slot->in_flight && (slot->hdr.dwFlags & WHDR_DONE)) {
                    waveOutUnprepareHeader(p->wave_out, &slot->hdr, sizeof(WAVEHDR));
                    slot->prepared = 0;
                    slot->in_flight = 0;
                }
                if (!slot->in_flight && p->cursor_frame < p->total_frames && slot->pcm) {
                    uint64_t rem = p->total_frames - p->cursor_frame;
                    uint32_t take = rem < chunk_frames ? (uint32_t)rem : chunk_frames;
                    size_t n_samples = (size_t)take * p->channels;
                    const int16_t *src = p->samples + (size_t)p->cursor_frame * p->channels;
                    float vol = p->volume;
                    for (size_t s = 0; s < n_samples; s++) {
                        slot->pcm[s] = clamp_i16((double)src[s] * (double)vol);
                    }
                    memset(&slot->hdr, 0, sizeof(WAVEHDR));
                    slot->hdr.lpData = (LPSTR)slot->pcm;
                    slot->hdr.dwBufferLength = (DWORD)(n_samples * sizeof(int16_t));
                    if (waveOutPrepareHeader(p->wave_out, &slot->hdr, sizeof(WAVEHDR)) ==
                        MMSYSERR_NOERROR) {
                        slot->prepared = 1;
                        if (waveOutWrite(p->wave_out, &slot->hdr, sizeof(WAVEHDR)) ==
                            MMSYSERR_NOERROR) {
                            slot->in_flight = 1;
                            p->cursor_frame += take;
                        } else {
                            waveOutUnprepareHeader(p->wave_out, &slot->hdr, sizeof(WAVEHDR));
                            slot->prepared = 0;
                        }
                    }
                    if (!slot->in_flight) {
                        p->base_frame = current_frame_locked(p);
                        p->playing = 0;
                        p->finished_pending = -1;
                        waveOutReset(p->wave_out);
                        p->device_origin = p->cursor_frame = p->base_frame;
                        break;
                    }
                }
                if (slot->in_flight) active_slots++;
            }

            if (p->playing && p->cursor_frame >= p->total_frames && active_slots == 0) {
                p->playing = 0;
                p->base_frame = 0;
                p->device_origin = p->cursor_frame = 0;
                waveOutReset(p->wave_out);
                p->reached_eof = 1;
                p->finished_pending = 1;
            }
        }
        LeaveCriticalSection(&p->lock);
        WaitForSingleObject(p->wake_event, 8);
    }

    for (int i = 0; i < NIMI_AUDIO_BUFFERS; i++) {
        NimiWaveSlot *slot = &p->slots[i];
        if (p->wave_opened && slot->prepared) {
            waveOutUnprepareHeader(p->wave_out, &slot->hdr, sizeof(WAVEHDR));
            slot->prepared = 0;
        }
    }
    return 0;
}

NimiWinAudio *nimi_win_audio_open(const wchar_t *path, int force_fakesink,
                                  char *err_buf, int err_size) {
    if (!path || !*path) {
        set_err(err_buf, err_size, "Audio path is empty");
        return NULL;
    }
    DWORD attrs = GetFileAttributesW(path);
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY)) {
        set_err(err_buf, err_size, "Audio file does not exist");
        return NULL;
    }

    int16_t *samples = NULL;
    uint64_t frames = 0;
    uint32_t rate = 0;
    uint16_t channels = 0;
    if (!decode_wav_file(path, &samples, &frames, &rate, &channels) &&
        !decode_mf_file(path, &samples, &frames, &rate, &channels)) {
        set_err(err_buf, err_size, "Unable to decode audio file");
        return NULL;
    }

    NimiWinAudio *p = (NimiWinAudio *)calloc(1, sizeof(*p));
    if (!p) {
        free(samples);
        set_err(err_buf, err_size, "Out of memory");
        return NULL;
    }
    InitializeCriticalSection(&p->lock);
    QueryPerformanceFrequency(&p->qpc_freq);
    p->samples = samples;
    p->total_frames = frames;
    p->sample_rate = rate;
    p->channels = channels;
    p->volume = 1.0f;
    p->clock_only = force_fakesink ? 1 : 0;

    if (!p->clock_only && waveOutGetNumDevs() > 0) {
        WAVEFORMATEX wfx;
        memset(&wfx, 0, sizeof(wfx));
        wfx.wFormatTag = WAVE_FORMAT_PCM;
        wfx.nChannels = channels;
        wfx.nSamplesPerSec = rate;
        wfx.wBitsPerSample = 16;
        wfx.nBlockAlign = (WORD)(channels * 2);
        wfx.nAvgBytesPerSec = rate * wfx.nBlockAlign;
        if (waveOutOpen(&p->wave_out, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL) ==
            MMSYSERR_NOERROR) {
            p->wave_opened = 1;
            p->wake_event = CreateEventW(NULL, FALSE, FALSE, NULL);
            uint32_t chunk_frames = rate * NIMI_CHUNK_MS / 1000;
            if (chunk_frames < 64) chunk_frames = 64;
            int ready = p->wake_event != NULL;
            for (int i = 0; ready && i < NIMI_AUDIO_BUFFERS; i++) {
                p->slots[i].pcm = (int16_t *)malloc(chunk_frames * channels * sizeof(int16_t));
                ready = p->slots[i].pcm != NULL;
            }
            if (ready) p->thread = CreateThread(NULL, 0, audio_feeder_thread, p, 0, NULL);
            if (!p->thread) {
                nimi_win_audio_close(p);
                set_err(err_buf, err_size, "Unable to initialize Windows audio playback");
                return NULL;
            }
        } else {
            p->clock_only = 1;
        }
    } else {
        p->clock_only = 1;
    }
    return p;
}

void nimi_win_audio_close(NimiWinAudio *p) {
    if (!p) return;
    EnterCriticalSection(&p->lock);
    p->closing = 1;
    p->playing = 0;
    LeaveCriticalSection(&p->lock);

    if (p->wave_opened) {
        waveOutReset(p->wave_out);
    }
    if (p->wake_event) SetEvent(p->wake_event);
    if (p->thread) {
        WaitForSingleObject(p->thread, INFINITE);
        CloseHandle(p->thread);
        p->thread = NULL;
    }
    if (p->wave_opened) {
        waveOutClose(p->wave_out);
        p->wave_opened = 0;
    }
    if (p->wake_event) {
        CloseHandle(p->wake_event);
        p->wake_event = NULL;
    }
    DeleteCriticalSection(&p->lock);
    for (int i = 0; i < NIMI_AUDIO_BUFFERS; i++) free(p->slots[i].pcm);
    free(p->samples);
    free(p);
}

int nimi_win_audio_play(NimiWinAudio *p) {
    if (!p) return 0;
    EnterCriticalSection(&p->lock);
    update_state_locked(p);
    if (p->reached_eof || p->base_frame >= p->total_frames) {
        p->reached_eof = 0;
        p->base_frame = 0;
        p->device_origin = p->cursor_frame = 0;
        if (p->wave_opened) waveOutReset(p->wave_out);
    }
    if (!p->playing) {
        QueryPerformanceCounter(&p->play_start_qpc);
        p->playing = 1;
        if (p->wave_opened && !p->clock_only) {
            waveOutRestart(p->wave_out);
        }
    }
    LeaveCriticalSection(&p->lock);
    if (p->wake_event) SetEvent(p->wake_event);
    return 1;
}

void nimi_win_audio_pause(NimiWinAudio *p) {
    if (!p) return;
    EnterCriticalSection(&p->lock);
    if (p->playing) {
        p->base_frame = current_frame_locked(p);
        p->playing = 0;
        if (p->wave_opened && !p->clock_only) {
            waveOutPause(p->wave_out);
        }
    }
    LeaveCriticalSection(&p->lock);
}

int nimi_win_audio_playing(NimiWinAudio *p) {
    if (!p) return 0;
    EnterCriticalSection(&p->lock);
    update_state_locked(p);
    int res = p->playing;
    LeaveCriticalSection(&p->lock);
    return res;
}

double nimi_win_audio_duration(NimiWinAudio *p) {
    if (!p || p->sample_rate == 0) return 0.0;
    EnterCriticalSection(&p->lock);
    update_state_locked(p);
    double dur = (double)p->total_frames / (double)p->sample_rate;
    LeaveCriticalSection(&p->lock);
    return dur;
}

double nimi_win_audio_position(NimiWinAudio *p) {
    if (!p || p->sample_rate == 0) return 0.0;
    EnterCriticalSection(&p->lock);
    uint64_t frame = current_frame_locked(p);
    if (frame > p->total_frames) frame = p->total_frames;
    double pos = (double)frame / (double)p->sample_rate;
    LeaveCriticalSection(&p->lock);
    return pos;
}

void nimi_win_audio_seek(NimiWinAudio *p, double seconds) {
    if (!p || !isfinite(seconds) || p->sample_rate == 0) return;
    if (seconds < 0.0) seconds = 0.0;
    uint64_t target = (uint64_t)(seconds * (double)p->sample_rate + 0.5);
    if (target > p->total_frames) target = p->total_frames;

    EnterCriticalSection(&p->lock);
    int was_playing = p->playing;
    if (p->wave_opened && !p->clock_only) {
        waveOutReset(p->wave_out);
        for (int i = 0; i < NIMI_AUDIO_BUFFERS; i++) {
            if (p->slots[i].prepared) {
                waveOutUnprepareHeader(p->wave_out, &p->slots[i].hdr, sizeof(WAVEHDR));
                p->slots[i].prepared = 0;
            }
            p->slots[i].in_flight = 0;
        }
    }
    p->base_frame = target;
    p->device_origin = p->cursor_frame = target;
    p->reached_eof = 0;
    p->finished_pending = 0;
    if (was_playing) {
        QueryPerformanceCounter(&p->play_start_qpc);
    }
    LeaveCriticalSection(&p->lock);
    if (p->wake_event) SetEvent(p->wake_event);
}

void nimi_win_audio_set_volume(NimiWinAudio *p, float volume) {
    if (!p || !isfinite(volume)) return;
    if (volume < 0.0f) volume = 0.0f;
    if (volume > 1.0f) volume = 1.0f;
    EnterCriticalSection(&p->lock);
    p->volume = volume;
    LeaveCriticalSection(&p->lock);
}

int nimi_win_audio_take_finished(NimiWinAudio *p) {
    if (!p) return 0;
    EnterCriticalSection(&p->lock);
    update_state_locked(p);
    int done = p->finished_pending;
    p->finished_pending = 0;
    LeaveCriticalSection(&p->lock);
    return done;
}
