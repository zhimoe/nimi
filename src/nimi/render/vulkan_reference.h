#ifndef NIMI_VULKAN_REFERENCE_H
#define NIMI_VULKAN_REFERENCE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NimiVkContext NimiVkContext;

typedef struct {
    float x, y, w, h, color[4];
} NimiRect;

typedef struct {
    float bounds[4];
    float clipRect[4];
    float color[4];
    float endColor[4];
    float params[4];
} NimiGpuPrimitive;

typedef struct {
    char deviceName[256];
    uint32_t deviceType;
    uint32_t apiVersion;
    int supportsDmabufExport;
    int available;
} NimiVkDeviceInfo;

typedef struct {
    int fd;
    uint32_t width;
    uint32_t height;
    uint32_t stride;
    uint32_t offset;
    uint32_t fourcc;
    uint64_t modifier;
    int exported;
} NimiVkDmabufExport;

int nimi_vk_probe(NimiVkDeviceInfo *out);
NimiVkContext *nimi_vk_context_init(int enableDmabuf, NimiVkDeviceInfo *outInfo);
void nimi_vk_context_destroy(NimiVkContext *ctx);
int nimi_vk_context_render(NimiVkContext *ctx, uint32_t width, uint32_t height,
                           const float *clear, const NimiGpuPrimitive *items,
                           uint32_t count, uint32_t draws, void *outPixels,
                           int tryDmabufExport, NimiVkDmabufExport *dmabufOut);
int nimi_vk_reference(uint32_t width, uint32_t height, const float *clear,
                      const NimiRect *items, uint32_t count, void *out);

#ifdef __cplusplus
}
#endif

#endif
