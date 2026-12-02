#ifndef NIMI_WINDOWS_HOST_H
#define NIMI_WINDOWS_HOST_H
#include "drop.h"
#include <stdint.h>
#include <wchar.h>
typedef intptr_t (*NimiEvent)(void *, unsigned, uintptr_t, intptr_t);
typedef struct { void *dc; float width, height; } NimiPaint;
typedef struct {
    char id[128];
    char name[128];
    int x, y, width, height;
    int workX, workY, workWidth, workHeight;
    int dpi;
    int primary;
} NimiDisplay;
float nimi_host_scale(void *window);
unsigned nimi_host_modifiers(void);
void nimi_host_invalidate(void *window);
int nimi_host_start_animation(void *window, int fps);
void nimi_host_stop_animation(void *window);
int nimi_host_init(NimiEvent callback);
int nimi_host_run(void);
void nimi_host_step(void);
void nimi_host_quit(void);
void nimi_host_shutdown(void);
void nimi_host_signal(void);
int nimi_host_main_thread(void);
#define NIMI_WATCH_READY 0x8005
#define NIMI_MEDIA_READY 0x8006
void *nimi_host_dispatch_window(void);
void *nimi_host_window(const wchar_t *title, int width, int height, int resizable);
void nimi_host_close(void *window);
void nimi_host_destroy(void *window);
void nimi_host_title(void *window, const wchar_t *title);
void nimi_host_show(void *window, int mode);
void nimi_host_size(void *window, int width, int height);
void nimi_host_position(void *window, int x, int y);
int nimi_host_fit_work_area(void *window);
void nimi_host_center(void *window);
void nimi_host_resizable(void *window, int enabled);
int nimi_host_fullscreen(void *window, int toggle);
void nimi_host_zoom(void *window);
void nimi_host_client_size(void *window, float *width, float *height);
void nimi_host_topmost(void *window, int enabled);
int nimi_host_focused(void *window);
int nimi_host_visible(void *window);
int nimi_host_minimized(void *window);
int nimi_host_maximized(void *window);
void nimi_host_focus(void *window);
int nimi_host_clipboard_read(wchar_t **text);
void nimi_host_free(void *memory);
int nimi_host_clipboard_write(const wchar_t *text);
int nimi_host_clipboard_read_html(char **text, size_t *length);
int nimi_host_clipboard_write_html(const char *text, size_t length);
int nimi_host_clipboard_read_files(NimiFileItem item, void *context);
int nimi_host_clipboard_write_files(const wchar_t **files, size_t count);
int nimi_host_clipboard_read_png(char **png, size_t *length);
int nimi_host_clipboard_write_png(const char *png, size_t length);
int nimi_host_clipboard_clear(void);
void nimi_host_input_error(void);
int nimi_host_message(const wchar_t *title,const wchar_t *text,int confirm);
int nimi_host_displays(NimiDisplay *items, int capacity);
int nimi_host_cursor(float *x, float *y);
void nimi_host_set_cursor(void *window, int shape);
int nimi_host_apps_dark(void);
int nimi_host_set_titlebar_dark(void *window, int dark);
int nimi_host_titlebar_dark(void *window);
double nimi_host_text_scale(void);
int nimi_host_high_contrast(void);
int nimi_host_is_elevated(void);
int nimi_host_relaunch_elevated(const wchar_t *args);
int nimi_host_rect(void *window, int *x, int *y, int *w, int *h);
unsigned nimi_host_accent(void);
int nimi_host_register_hotkey(int id, unsigned modifiers, unsigned key);
int nimi_host_unregister_hotkey(int id);
#endif
