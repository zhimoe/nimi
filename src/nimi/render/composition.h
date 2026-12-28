#ifndef NIMI_COMPOSITION_H
#define NIMI_COMPOSITION_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void nimi_detach(void *window);
int nimi_present(void *window, uint32_t width, uint32_t height,
                 const float *clear, const void *items, uint32_t count,
                 uint32_t draws, uint32_t x, uint32_t y,
                 uint32_t w, uint32_t h);

#ifdef __cplusplus
}
#endif

#endif
