#ifndef NIMI_D3D11_REFERENCE_H
#define NIMI_D3D11_REFERENCE_H

#include <stdint.h>
#ifdef _WIN32
#include <d3d11_1.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NimiD3DContext NimiD3DContext;

typedef struct {
    float x, y, w, h, color[4];
} NimiD3DRect;

typedef struct {
    float bounds[4];
    float clipRect[4];
    float color[4];
    float endColor[4];
    float params[4];
} NimiD3DGpuPrimitive;

int nimi_d3d_dcomp_probe(void);
int nimi_d3d_reference(uint32_t width, uint32_t height, const float *clear,
                       const void *items, uint32_t count, unsigned char *out);
NimiD3DContext *nimi_d3d_context_init(void *existingDevice, int forceWarp,
                                      int *usedWarpOut);
void nimi_d3d_context_destroy(NimiD3DContext *ctx);
int nimi_d3d_context_check_alive(NimiD3DContext *ctx);
int nimi_d3d_context_draw(NimiD3DContext *ctx, void *targetBuffer,
                          uint32_t width, uint32_t height, const float *clear,
                          const void *items, uint32_t count, uint32_t draws,
                          unsigned char *out);
int nimi_d3d_render_primitives(uint32_t width, uint32_t height, const float *clear,
                               const void *items, uint32_t count, uint32_t draws,
                               unsigned char *out, int forceWarp, int *usedWarpOut);

#ifdef __cplusplus
}
#endif

#endif
