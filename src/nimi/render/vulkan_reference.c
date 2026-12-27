// Vulkan 1.3 GPU Scene renderer + DMA-BUF export path (B0 / B3).
// Includes:
//   1. `nimi_vk_reference`: minimal ClearAttachments solid-rect reference path.
//   2. `nimi_vk_probe`: probes Vulkan physical device & DMA-BUF export support.
//   3. `nimi_vk_render_primitives`: full Vulkan 1.3 dynamic-rendering graphics
//      pipeline with embedded SPIR-V SDF rounded-rect / gradient / stroke /
//      shadow / alpha-blend shaders, optional DMA-BUF fd export, and RGBA8 readback.
#include <vulkan/vulkan.h>
#include <stdlib.h>
#include <string.h>
#include "vulkan_shaders.h"

typedef struct { float x, y, w, h, color[4]; } NimiRect;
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

// DRM_FORMAT_ABGR8888 ('A','B','2','4') matches little-endian R8G8B8A8_UNORM.
#define NIMI_DRM_FORMAT_ABGR8888 0x34324241u
#define NIMI_DRM_FORMAT_MOD_LINEAR 0ull

#define TRY(call) do { status = (call); if (status != VK_SUCCESS) goto done; } while (0)
#define REQUIRE(test) do { if (!(test)) { status = VK_ERROR_FEATURE_NOT_PRESENT; goto done; } } while (0)

static int has_device_ext(VkPhysicalDevice gpu, const char *name) {
    uint32_t count = 0;
    if (vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, NULL) != VK_SUCCESS || count == 0)
        return 0;
    VkExtensionProperties *exts = (VkExtensionProperties *)calloc(count, sizeof(*exts));
    if (!exts) return 0;
    int found = 0;
    if (vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, exts) == VK_SUCCESS) {
        for (uint32_t i = 0; i < count; ++i) {
            if (strcmp(exts[i].extensionName, name) == 0) { found = 1; break; }
        }
    }
    free(exts);
    return found;
}

static uint32_t find_memory_type(VkPhysicalDevice gpu, uint32_t typeBits, uint32_t flags) {
    VkPhysicalDeviceMemoryProperties props;
    vkGetPhysicalDeviceMemoryProperties(gpu, &props);
    for (uint32_t i = 0; i < props.memoryTypeCount; ++i) {
        if ((typeBits & (1u << i)) && (props.memoryTypes[i].propertyFlags & flags) == flags)
            return i;
    }
    return UINT32_MAX;
}

int nimi_vk_probe(NimiVkDeviceInfo *out) {
    if (!out) return VK_ERROR_INITIALIZATION_FAILED;
    memset(out, 0, sizeof(*out));
    VkInstance instance = NULL;
    VkResult status;
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .apiVersion = VK_API_VERSION_1_3};
    VkInstanceCreateInfo info = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app};
    TRY(vkCreateInstance(&info, NULL, &instance));
    uint32_t n = 1;
    VkPhysicalDevice gpu = NULL;
    status = vkEnumeratePhysicalDevices(instance, &n, &gpu);
    REQUIRE((status == VK_SUCCESS || status == VK_INCOMPLETE) && n && gpu);
    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(gpu, &props);
    strncpy(out->deviceName, props.deviceName, sizeof(out->deviceName) - 1);
    out->deviceType = (uint32_t)props.deviceType;
    out->apiVersion = props.apiVersion;
    out->supportsDmabufExport =
        has_device_ext(gpu, VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME) &&
        has_device_ext(gpu, VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME);
    out->available = 1;
    status = VK_SUCCESS;
done:
    if (instance) vkDestroyInstance(instance, NULL);
    return status;
}

int nimi_vk_reference(uint32_t width, uint32_t height, const float *clear,
                      const NimiRect *items, uint32_t count, void *out) {
    VkInstance instance = NULL;
    VkDevice device = NULL;
    VkDeviceMemory memory = NULL;
    VkImage image = NULL;
    VkImageView view = NULL;
    VkCommandPool pool = NULL;
    VkQueueFamilyProperties *families = NULL;
    VkResult status;
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .apiVersion = VK_API_VERSION_1_3};
    VkInstanceCreateInfo info = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app};
    TRY(vkCreateInstance(&info, NULL, &instance));
    uint32_t n = 1;
    VkPhysicalDevice gpu;
    status = vkEnumeratePhysicalDevices(instance, &n, &gpu);
    REQUIRE((status == VK_SUCCESS || status == VK_INCOMPLETE) && n);
    vkGetPhysicalDeviceQueueFamilyProperties(gpu, &n, NULL);
    families = calloc(n, sizeof(*families));
    REQUIRE(families);
    vkGetPhysicalDeviceQueueFamilyProperties(gpu, &n, families);
    uint32_t family = 0;
    while (family < n && !(families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT)) family++;
    REQUIRE(family < n);
    float priority = 1;
    VkDeviceQueueCreateInfo queueInfo = {.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &priority};
    VkPhysicalDeviceDynamicRenderingFeatures dynamic = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES,
        .dynamicRendering = VK_TRUE};
    VkDeviceCreateInfo dev = {.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = &dynamic, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queueInfo};
    TRY(vkCreateDevice(gpu, &dev, NULL, &device));
    VkQueue queue;
    vkGetDeviceQueue(device, family, 0, &queue);
    VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
    VkFormatProperties formats;
    vkGetPhysicalDeviceFormatProperties(gpu, format, &formats);
    REQUIRE(formats.linearTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT);
    VkImageCreateInfo img = {.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
        .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {width,height,1},
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
        .tiling = VK_IMAGE_TILING_LINEAR, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT};
    TRY(vkCreateImage(device, &img, NULL, &image));
    VkMemoryRequirements req;
    vkGetImageMemoryRequirements(device, image, &req);
    uint32_t flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t index = find_memory_type(gpu, req.memoryTypeBits, flags);
    REQUIRE(index != UINT32_MAX);
    VkMemoryAllocateInfo alloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = req.size, .memoryTypeIndex = index};
    TRY(vkAllocateMemory(device, &alloc, NULL, &memory));
    TRY(vkBindImageMemory(device, image, memory, 0));
    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1};
    VkImageViewCreateInfo vi = {.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
        .subresourceRange = range};
    TRY(vkCreateImageView(device, &vi, NULL, &view));
    VkCommandPoolCreateInfo pi = {.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .queueFamilyIndex = family};
    TRY(vkCreateCommandPool(device, &pi, NULL, &pool));
    VkCommandBufferAllocateInfo ai = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = pool, .commandBufferCount = 1};
    VkCommandBuffer cmd;
    TRY(vkAllocateCommandBuffers(device, &ai, &cmd));
    VkCommandBufferBeginInfo begin = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    TRY(vkBeginCommandBuffer(cmd, &begin));
    VkImageMemoryBarrier barrier = {.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
        .image = image, .subresourceRange = range, .newLayout = VK_IMAGE_LAYOUT_GENERAL,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT};
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0,0,NULL,0,NULL,1,&barrier);
    VkRenderingAttachmentInfo att = {.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = view, .imageLayout = VK_IMAGE_LAYOUT_GENERAL,
        .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE};
    memcpy(att.clearValue.color.float32, clear, 16);
    VkRenderingInfo render = {.sType = VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = {{0,0},{width,height}}, .layerCount = 1,
        .colorAttachmentCount = 1, .pColorAttachments = &att};
    vkCmdBeginRendering(cmd, &render);
    for (uint32_t i = 0; i < count; ++i) {
        const NimiRect *r = &items[i];
        VkClearAttachment color = {.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT};
        memcpy(color.clearValue.color.float32, r->color, 16);
        VkClearRect rect = {{{r->x,r->y},{r->w,r->h}},0,1};
        vkCmdClearAttachments(cmd, 1, &color, 1, &rect);
    }
    vkCmdEndRendering(cmd);
    barrier.oldLayout = VK_IMAGE_LAYOUT_GENERAL;
    barrier.srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        VK_PIPELINE_STAGE_HOST_BIT, 0,0,NULL,0,NULL,1,&barrier);
    TRY(vkEndCommandBuffer(cmd));
    VkSubmitInfo submit = {.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
        .commandBufferCount = 1, .pCommandBuffers = &cmd};
    TRY(vkQueueSubmit(queue, 1, &submit, NULL));
    TRY(vkQueueWaitIdle(queue));
    VkImageSubresource sub = {VK_IMAGE_ASPECT_COLOR_BIT,0,0};
    VkSubresourceLayout layout;
    vkGetImageSubresourceLayout(device, image, &sub, &layout);
    void *pixels;
    TRY(vkMapMemory(device, memory, 0, VK_WHOLE_SIZE, 0, &pixels));
    for (uint32_t y = 0; y < height; ++y)
        memcpy((char *)out + y*width*4, (char *)pixels + layout.offset + y*layout.rowPitch, width*4);
    vkUnmapMemory(device, memory);
done:
    free(families);
    if (pool) vkDestroyCommandPool(device, pool, NULL);
    if (view) vkDestroyImageView(device, view, NULL);
    if (image) vkDestroyImage(device, image, NULL);
    if (memory) vkFreeMemory(device, memory, NULL);
    if (device) vkDestroyDevice(device, NULL);
    if (instance) vkDestroyInstance(instance, NULL);
    return status;
}

int nimi_vk_render_primitives(uint32_t width, uint32_t height, const float *clear,
                              const NimiGpuPrimitive *items, uint32_t count, uint32_t draws,
                              void *outPixels, int tryDmabufExport,
                              NimiVkDmabufExport *dmabufOut) {
    if (dmabufOut) {
        memset(dmabufOut, 0, sizeof(*dmabufOut));
        dmabufOut->fd = -1;
    }
    VkInstance instance = NULL;
    VkDevice device = NULL;
    VkDeviceMemory imageMem = NULL;
    VkImage image = NULL;
    VkImageView view = NULL;
    VkBuffer primBuf = NULL;
    VkDeviceMemory primMem = NULL;
    VkDescriptorSetLayout dsLayout = NULL;
    VkDescriptorPool dsPool = NULL;
    VkPipelineLayout pipeLayout = NULL;
    VkShaderModule vertMod = NULL, fragMod = NULL;
    VkPipeline pipeline = NULL;
    VkCommandPool pool = NULL;
    VkQueueFamilyProperties *families = NULL;
    VkResult status;

    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .apiVersion = VK_API_VERSION_1_3};
    VkInstanceCreateInfo info = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app};
    TRY(vkCreateInstance(&info, NULL, &instance));

    uint32_t n = 1;
    VkPhysicalDevice gpu = NULL;
    status = vkEnumeratePhysicalDevices(instance, &n, &gpu);
    REQUIRE((status == VK_SUCCESS || status == VK_INCOMPLETE) && n && gpu);

    vkGetPhysicalDeviceQueueFamilyProperties(gpu, &n, NULL);
    families = calloc(n, sizeof(*families));
    REQUIRE(families);
    vkGetPhysicalDeviceQueueFamilyProperties(gpu, &n, families);
    uint32_t family = 0;
    while (family < n && !(families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT)) family++;
    REQUIRE(family < n);

    int enableDmabuf = tryDmabufExport &&
        has_device_ext(gpu, VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME) &&
        has_device_ext(gpu, VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME);
    const char *dmabufExts[2] = {
        VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME,
        VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME
    };

    float priority = 1.0f;
    VkDeviceQueueCreateInfo queueInfo = {.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = family, .queueCount = 1, .pQueuePriorities = &priority};
    VkPhysicalDeviceDynamicRenderingFeatures dynamic = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES,
        .dynamicRendering = VK_TRUE};
    VkDeviceCreateInfo dev = {.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = &dynamic, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queueInfo,
        .enabledExtensionCount = enableDmabuf ? 2u : 0u,
        .ppEnabledExtensionNames = enableDmabuf ? dmabufExts : NULL};
    TRY(vkCreateDevice(gpu, &dev, NULL, &device));

    VkQueue queue;
    vkGetDeviceQueue(device, family, 0, &queue);

    VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
    VkFormatProperties formats;
    vkGetPhysicalDeviceFormatProperties(gpu, format, &formats);
    REQUIRE(formats.linearTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT);

    VkExternalMemoryImageCreateInfo extImgInfo = {
        .sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
    };
    VkImageCreateInfo imgInfo = {.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
        .pNext = enableDmabuf ? &extImgInfo : NULL,
        .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {width, height, 1},
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
        .tiling = VK_IMAGE_TILING_LINEAR, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT};
    TRY(vkCreateImage(device, &imgInfo, NULL, &image));

    VkMemoryRequirements imgReq;
    vkGetImageMemoryRequirements(device, image, &imgReq);
    uint32_t hostFlags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t imgMemIdx = find_memory_type(gpu, imgReq.memoryTypeBits, hostFlags);
    REQUIRE(imgMemIdx != UINT32_MAX);

    VkExportMemoryAllocateInfo exportAlloc = {
        .sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
    };
    VkMemoryAllocateInfo imgAlloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .pNext = enableDmabuf ? &exportAlloc : NULL,
        .allocationSize = imgReq.size, .memoryTypeIndex = imgMemIdx};
    status = vkAllocateMemory(device, &imgAlloc, NULL, &imageMem);
    if (status != VK_SUCCESS && enableDmabuf) {
        // Fallback to non-exportable host memory if driver rejects DMA-BUF export on linear image.
        enableDmabuf = 0;
        vkDestroyImage(device, image, NULL); image = NULL;
        imgInfo.pNext = NULL;
        TRY(vkCreateImage(device, &imgInfo, NULL, &image));
        vkGetImageMemoryRequirements(device, image, &imgReq);
        imgAlloc.pNext = NULL;
        imgAlloc.allocationSize = imgReq.size;
        TRY(vkAllocateMemory(device, &imgAlloc, NULL, &imageMem));
    }
    REQUIRE(status == VK_SUCCESS);
    TRY(vkBindImageMemory(device, image, imageMem, 0));

    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageViewCreateInfo vi = {.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
        .subresourceRange = range};
    TRY(vkCreateImageView(device, &vi, NULL, &view));

    // Upload primitive storage buffer (at least 1 dummy element if count == 0)
    VkDeviceSize bufSize = (VkDeviceSize)(count > 0 ? count : 1) * sizeof(NimiGpuPrimitive);
    VkBufferCreateInfo bci = {.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .size = bufSize, .usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
    TRY(vkCreateBuffer(device, &bci, NULL, &primBuf));
    VkMemoryRequirements bufReq;
    vkGetBufferMemoryRequirements(device, primBuf, &bufReq);
    uint32_t bufMemIdx = find_memory_type(gpu, bufReq.memoryTypeBits, hostFlags);
    REQUIRE(bufMemIdx != UINT32_MAX);
    VkMemoryAllocateInfo bufAlloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = bufReq.size, .memoryTypeIndex = bufMemIdx};
    TRY(vkAllocateMemory(device, &bufAlloc, NULL, &primMem));
    TRY(vkBindBufferMemory(device, primBuf, primMem, 0));
    if (count > 0 && items) {
        void *mapped = NULL;
        TRY(vkMapMemory(device, primMem, 0, bufSize, 0, &mapped));
        memcpy(mapped, items, (size_t)bufSize);
        vkUnmapMemory(device, primMem);
    }

    // Descriptor set & pipeline layout
    VkDescriptorSetLayoutBinding binding = {
        .binding = 0, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        .descriptorCount = 1,
        .stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT};
    VkDescriptorSetLayoutCreateInfo dslInfo = {
        .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
        .bindingCount = 1, .pBindings = &binding};
    TRY(vkCreateDescriptorSetLayout(device, &dslInfo, NULL, &dsLayout));

    VkDescriptorPoolSize poolSize = {.type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1};
    VkDescriptorPoolCreateInfo dpInfo = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
        .maxSets = 1, .poolSizeCount = 1, .pPoolSizes = &poolSize};
    TRY(vkCreateDescriptorPool(device, &dpInfo, NULL, &dsPool));

    VkDescriptorSetAllocateInfo dsaInfo = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
        .descriptorPool = dsPool, .descriptorSetCount = 1, .pSetLayouts = &dsLayout};
    VkDescriptorSet dset = NULL;
    TRY(vkAllocateDescriptorSets(device, &dsaInfo, &dset));

    VkDescriptorBufferInfo dbInfo = {.buffer = primBuf, .offset = 0, .range = bufSize};
    VkWriteDescriptorSet write = {.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
        .dstSet = dset, .dstBinding = 0, .descriptorCount = 1,
        .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &dbInfo};
    vkUpdateDescriptorSets(device, 1, &write, 0, NULL);

    VkPushConstantRange pushRange = {
        .stageFlags = VK_SHADER_STAGE_VERTEX_BIT, .offset = 0, .size = 8};
    VkPipelineLayoutCreateInfo plInfo = {.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        .setLayoutCount = 1, .pSetLayouts = &dsLayout,
        .pushConstantRangeCount = 1, .pPushConstantRanges = &pushRange};
    TRY(vkCreatePipelineLayout(device, &plInfo, NULL, &pipeLayout));

    // Shader modules
    VkShaderModuleCreateInfo vsInfo = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = sizeof(nimi_vk_prim_vert_spv), .pCode = nimi_vk_prim_vert_spv};
    TRY(vkCreateShaderModule(device, &vsInfo, NULL, &vertMod));
    VkShaderModuleCreateInfo fsInfo = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = sizeof(nimi_vk_prim_frag_spv), .pCode = nimi_vk_prim_frag_spv};
    TRY(vkCreateShaderModule(device, &fsInfo, NULL, &fragMod));

    VkPipelineShaderStageCreateInfo stages[2] = {
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
         .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = vertMod, .pName = "main"},
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
         .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = fragMod, .pName = "main"}
    };
    VkPipelineVertexInputStateCreateInfo viState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo iaState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
        .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST};
    VkViewport vp = {0.0f, 0.0f, (float)width, (float)height, 0.0f, 1.0f};
    VkRect2D sc = {{0, 0}, {width, height}};
    VkPipelineViewportStateCreateInfo vpState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
        .viewportCount = 1, .pViewports = &vp, .scissorCount = 1, .pScissors = &sc};
    VkPipelineRasterizationStateCreateInfo rastState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
        .polygonMode = VK_POLYGON_MODE_FILL, .cullMode = VK_CULL_MODE_NONE,
        .frontFace = VK_FRONT_FACE_CLOCKWISE, .lineWidth = 1.0f};
    VkPipelineMultisampleStateCreateInfo msState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
        .rasterizationSamples = VK_SAMPLE_COUNT_1_BIT};
    VkPipelineColorBlendAttachmentState blendAtt = {
        .blendEnable = VK_TRUE,
        .srcColorBlendFactor = VK_BLEND_FACTOR_SRC_ALPHA,
        .dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        .colorBlendOp = VK_BLEND_OP_ADD,
        .srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE,
        .dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
        .alphaBlendOp = VK_BLEND_OP_ADD,
        .colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
                          VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT};
    VkPipelineColorBlendStateCreateInfo blendState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
        .attachmentCount = 1, .pAttachments = &blendAtt};
    VkPipelineRenderingCreateInfo dynRenderInfo = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
        .colorAttachmentCount = 1, .pColorAttachmentFormats = &format};
    VkGraphicsPipelineCreateInfo gpInfo = {
        .sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
        .pNext = &dynRenderInfo,
        .stageCount = 2, .pStages = stages,
        .pVertexInputState = &viState, .pInputAssemblyState = &iaState,
        .pViewportState = &vpState, .pRasterizationState = &rastState,
        .pMultisampleState = &msState, .pColorBlendState = &blendState,
        .layout = pipeLayout};
    TRY(vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &gpInfo, NULL, &pipeline));

    // Record & submit command buffer
    VkCommandPoolCreateInfo cpInfo = {.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .queueFamilyIndex = family};
    TRY(vkCreateCommandPool(device, &cpInfo, NULL, &pool));
    VkCommandBufferAllocateInfo cbAlloc = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = pool, .commandBufferCount = 1};
    VkCommandBuffer cmd;
    TRY(vkAllocateCommandBuffers(device, &cbAlloc, &cmd));
    VkCommandBufferBeginInfo begin = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    TRY(vkBeginCommandBuffer(cmd, &begin));

    VkImageMemoryBarrier barrier = {.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
        .image = image, .subresourceRange = range, .newLayout = VK_IMAGE_LAYOUT_GENERAL,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT};
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, 0, NULL, 0, NULL, 1, &barrier);

    VkRenderingAttachmentInfo att = {.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = view, .imageLayout = VK_IMAGE_LAYOUT_GENERAL,
        .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE};
    memcpy(att.clearValue.color.float32, clear, 16);
    VkRenderingInfo render = {.sType = VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = {{0, 0}, {width, height}}, .layerCount = 1,
        .colorAttachmentCount = 1, .pColorAttachments = &att};
    vkCmdBeginRendering(cmd, &render);
    if (count > 0) {
        vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
        vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeLayout, 0, 1, &dset, 0, NULL);
        float vpPush[2] = {(float)width, (float)height};
        vkCmdPushConstants(cmd, pipeLayout, VK_SHADER_STAGE_VERTEX_BIT, 0, 8, vpPush);
        vkCmdDraw(cmd, 6, draws, 0, 0);
    }
    vkCmdEndRendering(cmd);

    barrier.oldLayout = VK_IMAGE_LAYOUT_GENERAL;
    barrier.srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, NULL, 0, NULL, 1, &barrier);
    TRY(vkEndCommandBuffer(cmd));

    VkSubmitInfo submit = {.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
        .commandBufferCount = 1, .pCommandBuffers = &cmd};
    TRY(vkQueueSubmit(queue, 1, &submit, NULL));
    TRY(vkQueueWaitIdle(queue));

    VkImageSubresource sub = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0};
    VkSubresourceLayout layout;
    vkGetImageSubresourceLayout(device, image, &sub, &layout);

    if (outPixels) {
        void *pixels = NULL;
        TRY(vkMapMemory(device, imageMem, 0, VK_WHOLE_SIZE, 0, &pixels));
        for (uint32_t y = 0; y < height; ++y)
            memcpy((char *)outPixels + y * width * 4,
                   (char *)pixels + layout.offset + y * layout.rowPitch, width * 4);
        vkUnmapMemory(device, imageMem);
    }

    if (enableDmabuf && dmabufOut) {
        PFN_vkGetMemoryFdKHR getFd = (PFN_vkGetMemoryFdKHR)
            vkGetDeviceProcAddr(device, "vkGetMemoryFdKHR");
        if (getFd) {
            VkMemoryGetFdInfoKHR fdInfo = {
                .sType = VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR,
                .memory = imageMem,
                .handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
            };
            int fd = -1;
            if (getFd(device, &fdInfo, &fd) == VK_SUCCESS && fd >= 0) {
                dmabufOut->fd = fd;
                dmabufOut->width = width;
                dmabufOut->height = height;
                dmabufOut->stride = (uint32_t)layout.rowPitch;
                dmabufOut->offset = (uint32_t)layout.offset;
                dmabufOut->fourcc = NIMI_DRM_FORMAT_ABGR8888;
                dmabufOut->modifier = NIMI_DRM_FORMAT_MOD_LINEAR;
                dmabufOut->exported = 1;
            }
        }
    }
    status = VK_SUCCESS;
done:
    free(families);
    if (pool) vkDestroyCommandPool(device, pool, NULL);
    if (pipeline) vkDestroyPipeline(device, pipeline, NULL);
    if (fragMod) vkDestroyShaderModule(device, fragMod, NULL);
    if (vertMod) vkDestroyShaderModule(device, vertMod, NULL);
    if (pipeLayout) vkDestroyPipelineLayout(device, pipeLayout, NULL);
    if (dsPool) vkDestroyDescriptorPool(device, dsPool, NULL);
    if (dsLayout) vkDestroyDescriptorSetLayout(device, dsLayout, NULL);
    if (primBuf) vkDestroyBuffer(device, primBuf, NULL);
    if (primMem) vkFreeMemory(device, primMem, NULL);
    if (view) vkDestroyImageView(device, view, NULL);
    if (image) vkDestroyImage(device, image, NULL);
    if (imageMem) vkFreeMemory(device, imageMem, NULL);
    if (device) vkDestroyDevice(device, NULL);
    if (instance) vkDestroyInstance(instance, NULL);
    return status;
}
