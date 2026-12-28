// Vulkan 1.3 persistent GPU Scene renderer + DMA-BUF export path.
// Context (`VkInstance`, `VkDevice`, shaders, dynamic graphics pipeline,
// descriptor pool, command pool, reusable primitive buffer and offscreen
// target) is initialized once per renderer and reused across frames.
#include <vulkan/vulkan.h>
#include <stdlib.h>
#include <string.h>
#include "vulkan_reference.h"
#include "vulkan_shaders.h"

// DRM_FORMAT_ABGR8888 ('A','B','2','4') matches little-endian R8G8B8A8_UNORM.
#define NIMI_DRM_FORMAT_ABGR8888 0x34324241u
#define NIMI_DRM_FORMAT_MOD_LINEAR 0ull

#define TRY(call) do { status = (call); if (status != VK_SUCCESS) goto done; } while (0)
#define REQUIRE(test) do { if (!(test)) { status = VK_ERROR_FEATURE_NOT_PRESENT; goto done; } } while (0)

struct NimiVkContext {
    VkInstance instance;
    VkPhysicalDevice gpu;
    VkDevice device;
    VkQueue queue;
    uint32_t queueFamily;
    int dmabufEnabled;
    PFN_vkGetMemoryFdKHR getMemoryFd;

    VkDescriptorSetLayout dsLayout;
    VkDescriptorPool dsPool;
    VkDescriptorSet dset;
    VkPipelineLayout pipeLayout;
    VkShaderModule vertMod;
    VkShaderModule fragMod;
    VkPipeline pipeline;
    VkCommandPool cmdPool;
    VkCommandBuffer cmdBuf;
    VkFence fence;

    VkBuffer primBuf;
    VkDeviceMemory primMem;
    VkDeviceSize primCap;

    VkImage targetImg;
    VkDeviceMemory targetMem;
    VkImageView targetView;
    uint32_t targetW;
    uint32_t targetH;
};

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

static VkResult init_vk_instance(VkInstance *outInstance) {
    VkApplicationInfo app = {.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .apiVersion = VK_API_VERSION_1_3};
    VkInstanceCreateInfo initInfo = {.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app};
    return vkCreateInstance(&initInfo, NULL, outInstance);
}

int nimi_vk_probe(NimiVkDeviceInfo *out) {
    if (!out) return VK_ERROR_INITIALIZATION_FAILED;
    memset(out, 0, sizeof(*out));
    VkInstance instance = NULL;
    VkResult status;
    TRY(init_vk_instance(&instance));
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

static void destroy_target(NimiVkContext *ctx) {
    if (!ctx || !ctx->device) return;
    if (ctx->targetView) { vkDestroyImageView(ctx->device, ctx->targetView, NULL); ctx->targetView = NULL; }
    if (ctx->targetImg) { vkDestroyImage(ctx->device, ctx->targetImg, NULL); ctx->targetImg = NULL; }
    if (ctx->targetMem) { vkFreeMemory(ctx->device, ctx->targetMem, NULL); ctx->targetMem = NULL; }
    ctx->targetW = 0;
    ctx->targetH = 0;
}

static void destroy_prim_buf(NimiVkContext *ctx) {
    if (!ctx || !ctx->device) return;
    if (ctx->primBuf) { vkDestroyBuffer(ctx->device, ctx->primBuf, NULL); ctx->primBuf = NULL; }
    if (ctx->primMem) { vkFreeMemory(ctx->device, ctx->primMem, NULL); ctx->primMem = NULL; }
    ctx->primCap = 0;
}

void nimi_vk_context_destroy(NimiVkContext *ctx) {
    if (!ctx) return;
    if (ctx->device) {
        vkDeviceWaitIdle(ctx->device);
        destroy_target(ctx);
        destroy_prim_buf(ctx);
        if (ctx->fence) vkDestroyFence(ctx->device, ctx->fence, NULL);
        if (ctx->cmdPool) vkDestroyCommandPool(ctx->device, ctx->cmdPool, NULL);
        if (ctx->pipeline) vkDestroyPipeline(ctx->device, ctx->pipeline, NULL);
        if (ctx->fragMod) vkDestroyShaderModule(ctx->device, ctx->fragMod, NULL);
        if (ctx->vertMod) vkDestroyShaderModule(ctx->device, ctx->vertMod, NULL);
        if (ctx->pipeLayout) vkDestroyPipelineLayout(ctx->device, ctx->pipeLayout, NULL);
        if (ctx->dsPool) vkDestroyDescriptorPool(ctx->device, ctx->dsPool, NULL);
        if (ctx->dsLayout) vkDestroyDescriptorSetLayout(ctx->device, ctx->dsLayout, NULL);
        vkDestroyDevice(ctx->device, NULL);
    }
    if (ctx->instance) vkDestroyInstance(ctx->instance, NULL);
    free(ctx);
}

static VkResult ensure_prim_buffer(NimiVkContext *ctx, VkDeviceSize needed) {
    VkResult status = VK_SUCCESS;
    if (needed < sizeof(NimiGpuPrimitive)) needed = sizeof(NimiGpuPrimitive);
    if (ctx->primBuf && ctx->primCap >= needed) return VK_SUCCESS;

    destroy_prim_buf(ctx);
    VkDeviceSize cap = needed;
    if (cap < 4096) cap = 4096;

    VkBufferCreateInfo bci = {.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .size = cap, .usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
    TRY(vkCreateBuffer(ctx->device, &bci, NULL, &ctx->primBuf));
    VkMemoryRequirements bufReq;
    vkGetBufferMemoryRequirements(ctx->device, ctx->primBuf, &bufReq);
    uint32_t hostFlags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t bufMemIdx = find_memory_type(ctx->gpu, bufReq.memoryTypeBits, hostFlags);
    REQUIRE(bufMemIdx != UINT32_MAX);
    VkMemoryAllocateInfo bufAlloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = bufReq.size, .memoryTypeIndex = bufMemIdx};
    TRY(vkAllocateMemory(ctx->device, &bufAlloc, NULL, &ctx->primMem));
    TRY(vkBindBufferMemory(ctx->device, ctx->primBuf, ctx->primMem, 0));
    ctx->primCap = cap;

    VkDescriptorBufferInfo dbInfo = {.buffer = ctx->primBuf, .offset = 0, .range = cap};
    VkWriteDescriptorSet write = {.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
        .dstSet = ctx->dset, .dstBinding = 0, .descriptorCount = 1,
        .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &dbInfo};
    vkUpdateDescriptorSets(ctx->device, 1, &write, 0, NULL);
done:
    if (status != VK_SUCCESS) destroy_prim_buf(ctx);
    return status;
}

static VkResult ensure_reusable_target(NimiVkContext *ctx, uint32_t width, uint32_t height) {
    if (ctx->targetImg && ctx->targetW == width && ctx->targetH == height)
        return VK_SUCCESS;
    destroy_target(ctx);
    VkResult status = VK_SUCCESS;
    VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
    VkImageCreateInfo imgInfo = {.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
        .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {width, height, 1},
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
        .tiling = VK_IMAGE_TILING_LINEAR, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT};
    TRY(vkCreateImage(ctx->device, &imgInfo, NULL, &ctx->targetImg));
    VkMemoryRequirements imgReq;
    vkGetImageMemoryRequirements(ctx->device, ctx->targetImg, &imgReq);
    uint32_t hostFlags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t imgMemIdx = find_memory_type(ctx->gpu, imgReq.memoryTypeBits, hostFlags);
    REQUIRE(imgMemIdx != UINT32_MAX);
    VkMemoryAllocateInfo imgAlloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = imgReq.size, .memoryTypeIndex = imgMemIdx};
    TRY(vkAllocateMemory(ctx->device, &imgAlloc, NULL, &ctx->targetMem));
    TRY(vkBindImageMemory(ctx->device, ctx->targetImg, ctx->targetMem, 0));
    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageViewCreateInfo vi = {.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        .image = ctx->targetImg, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
        .subresourceRange = range};
    TRY(vkCreateImageView(ctx->device, &vi, NULL, &ctx->targetView));
    ctx->targetW = width;
    ctx->targetH = height;
done:
    if (status != VK_SUCCESS) destroy_target(ctx);
    return status;
}

NimiVkContext *nimi_vk_context_init(int enableDmabuf, NimiVkDeviceInfo *outInfo) {
    if (outInfo) memset(outInfo, 0, sizeof(*outInfo));
    NimiVkContext *ctx = (NimiVkContext *)calloc(1, sizeof(*ctx));
    if (!ctx) return NULL;
    VkQueueFamilyProperties *families = NULL;
    VkResult status = VK_SUCCESS;

    TRY(init_vk_instance(&ctx->instance));

    uint32_t n = 1;
    status = vkEnumeratePhysicalDevices(ctx->instance, &n, &ctx->gpu);
    REQUIRE((status == VK_SUCCESS || status == VK_INCOMPLETE) && n && ctx->gpu);

    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(ctx->gpu, &props);
    int hasDmabuf =
        has_device_ext(ctx->gpu, VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME) &&
        has_device_ext(ctx->gpu, VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME);
    if (outInfo) {
        strncpy(outInfo->deviceName, props.deviceName, sizeof(outInfo->deviceName) - 1);
        outInfo->deviceType = (uint32_t)props.deviceType;
        outInfo->apiVersion = props.apiVersion;
        outInfo->supportsDmabufExport = hasDmabuf;
        outInfo->available = 1;
    }

    vkGetPhysicalDeviceQueueFamilyProperties(ctx->gpu, &n, NULL);
    families = (VkQueueFamilyProperties *)calloc(n, sizeof(*families));
    REQUIRE(families);
    vkGetPhysicalDeviceQueueFamilyProperties(ctx->gpu, &n, families);
    uint32_t family = 0;
    while (family < n && !(families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT)) family++;
    REQUIRE(family < n);
    ctx->queueFamily = family;

    VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
    VkFormatProperties formats;
    vkGetPhysicalDeviceFormatProperties(ctx->gpu, format, &formats);
    REQUIRE(formats.linearTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT);

    ctx->dmabufEnabled = (enableDmabuf && hasDmabuf) ? 1 : 0;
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
        .enabledExtensionCount = ctx->dmabufEnabled ? 2u : 0u,
        .ppEnabledExtensionNames = ctx->dmabufEnabled ? dmabufExts : NULL};
    TRY(vkCreateDevice(ctx->gpu, &dev, NULL, &ctx->device));
    vkGetDeviceQueue(ctx->device, family, 0, &ctx->queue);

    if (ctx->dmabufEnabled) {
        ctx->getMemoryFd = (PFN_vkGetMemoryFdKHR)
            vkGetDeviceProcAddr(ctx->device, "vkGetMemoryFdKHR");
    }

    VkDescriptorSetLayoutBinding binding = {
        .binding = 0, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        .descriptorCount = 1,
        .stageFlags = VK_SHADER_STAGE_VERTEX_BIT | VK_SHADER_STAGE_FRAGMENT_BIT};
    VkDescriptorSetLayoutCreateInfo dslInfo = {
        .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
        .bindingCount = 1, .pBindings = &binding};
    TRY(vkCreateDescriptorSetLayout(ctx->device, &dslInfo, NULL, &ctx->dsLayout));

    VkDescriptorPoolSize poolSize = {.type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1};
    VkDescriptorPoolCreateInfo dpInfo = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
        .maxSets = 1, .poolSizeCount = 1, .pPoolSizes = &poolSize};
    TRY(vkCreateDescriptorPool(ctx->device, &dpInfo, NULL, &ctx->dsPool));

    VkDescriptorSetAllocateInfo dsaInfo = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
        .descriptorPool = ctx->dsPool, .descriptorSetCount = 1, .pSetLayouts = &ctx->dsLayout};
    TRY(vkAllocateDescriptorSets(ctx->device, &dsaInfo, &ctx->dset));

    VkPushConstantRange pushRange = {
        .stageFlags = VK_SHADER_STAGE_VERTEX_BIT, .offset = 0, .size = 8};
    VkPipelineLayoutCreateInfo plInfo = {.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        .setLayoutCount = 1, .pSetLayouts = &ctx->dsLayout,
        .pushConstantRangeCount = 1, .pPushConstantRanges = &pushRange};
    TRY(vkCreatePipelineLayout(ctx->device, &plInfo, NULL, &ctx->pipeLayout));

    VkShaderModuleCreateInfo vsInfo = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = sizeof(nimi_vk_prim_vert_spv), .pCode = nimi_vk_prim_vert_spv};
    TRY(vkCreateShaderModule(ctx->device, &vsInfo, NULL, &ctx->vertMod));
    VkShaderModuleCreateInfo fsInfo = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = sizeof(nimi_vk_prim_frag_spv), .pCode = nimi_vk_prim_frag_spv};
    TRY(vkCreateShaderModule(ctx->device, &fsInfo, NULL, &ctx->fragMod));

    VkPipelineShaderStageCreateInfo stages[2] = {
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
         .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = ctx->vertMod, .pName = "main"},
        {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
         .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = ctx->fragMod, .pName = "main"}
    };
    VkPipelineVertexInputStateCreateInfo viState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
    VkPipelineInputAssemblyStateCreateInfo iaState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
        .topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST};
    VkPipelineViewportStateCreateInfo vpState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
        .viewportCount = 1, .scissorCount = 1};
    VkDynamicState dynStates[2] = {VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR};
    VkPipelineDynamicStateCreateInfo dynState = {
        .sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
        .dynamicStateCount = 2, .pDynamicStates = dynStates};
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
        .pDynamicState = &dynState, .layout = ctx->pipeLayout};
    TRY(vkCreateGraphicsPipelines(ctx->device, VK_NULL_HANDLE, 1, &gpInfo, NULL, &ctx->pipeline));

    VkCommandPoolCreateInfo cpInfo = {.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
        .queueFamilyIndex = family};
    TRY(vkCreateCommandPool(ctx->device, &cpInfo, NULL, &ctx->cmdPool));
    VkCommandBufferAllocateInfo cbAlloc = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = ctx->cmdPool, .commandBufferCount = 1};
    TRY(vkAllocateCommandBuffers(ctx->device, &cbAlloc, &ctx->cmdBuf));
    VkFenceCreateInfo fenceInfo = {.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
    TRY(vkCreateFence(ctx->device, &fenceInfo, NULL, &ctx->fence));
    TRY(ensure_prim_buffer(ctx, sizeof(NimiGpuPrimitive)));

    free(families);
    return ctx;
done:
    free(families);
    nimi_vk_context_destroy(ctx);
    return NULL;
}

int nimi_vk_context_render(NimiVkContext *ctx, uint32_t width, uint32_t height,
                           const float *clear, const NimiGpuPrimitive *items,
                           uint32_t count, uint32_t draws, void *outPixels,
                           int tryDmabufExport, NimiVkDmabufExport *dmabufOut) {
    if (dmabufOut) {
        memset(dmabufOut, 0, sizeof(*dmabufOut));
        dmabufOut->fd = -1;
    }
    if (!ctx || !ctx->device || width == 0 || height == 0)
        return VK_ERROR_INITIALIZATION_FAILED;

    VkImage image = NULL;
    VkDeviceMemory imageMem = NULL;
    VkImageView view = NULL;
    int ownsTarget = 0;
    int exportDmabuf = (tryDmabufExport && ctx->dmabufEnabled && ctx->getMemoryFd && dmabufOut) ? 1 : 0;
    VkResult status = VK_SUCCESS;

    if (exportDmabuf) {
        VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
        VkExternalMemoryImageCreateInfo extImgInfo = {
            .sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO,
            .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
        };
        VkImageCreateInfo imgInfo = {.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .pNext = &extImgInfo,
            .imageType = VK_IMAGE_TYPE_2D, .format = format, .extent = {width, height, 1},
            .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
            .tiling = VK_IMAGE_TILING_LINEAR, .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT};
        status = vkCreateImage(ctx->device, &imgInfo, NULL, &image);
        if (status == VK_SUCCESS) {
            VkMemoryRequirements imgReq;
            vkGetImageMemoryRequirements(ctx->device, image, &imgReq);
            uint32_t hostFlags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
            uint32_t imgMemIdx = find_memory_type(ctx->gpu, imgReq.memoryTypeBits, hostFlags);
            VkExportMemoryAllocateInfo exportAlloc = {
                .sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO,
                .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
            };
            VkMemoryAllocateInfo imgAlloc = {.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
                .pNext = &exportAlloc,
                .allocationSize = imgReq.size, .memoryTypeIndex = imgMemIdx};
            if (imgMemIdx != UINT32_MAX &&
                vkAllocateMemory(ctx->device, &imgAlloc, NULL, &imageMem) == VK_SUCCESS &&
                vkBindImageMemory(ctx->device, image, imageMem, 0) == VK_SUCCESS) {
                VkImageSubresourceRange r = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
                VkImageViewCreateInfo vi = {.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
                    .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
                    .subresourceRange = r};
                if (vkCreateImageView(ctx->device, &vi, NULL, &view) == VK_SUCCESS) {
                    ownsTarget = 1;
                }
            }
        }
        if (!ownsTarget) {
            if (view) { vkDestroyImageView(ctx->device, view, NULL); view = NULL; }
            if (image) { vkDestroyImage(ctx->device, image, NULL); image = NULL; }
            if (imageMem) { vkFreeMemory(ctx->device, imageMem, NULL); imageMem = NULL; }
            exportDmabuf = 0;
        }
    }

    if (!ownsTarget) {
        TRY(ensure_reusable_target(ctx, width, height));
        image = ctx->targetImg;
        imageMem = ctx->targetMem;
        view = ctx->targetView;
    }

    VkDeviceSize uploadBytes = (VkDeviceSize)(count > 0 ? count : 1) * sizeof(NimiGpuPrimitive);
    TRY(ensure_prim_buffer(ctx, uploadBytes));
    if (count > 0 && items) {
        void *mapped = NULL;
        TRY(vkMapMemory(ctx->device, ctx->primMem, 0, uploadBytes, 0, &mapped));
        memcpy(mapped, items, (size_t)uploadBytes);
        vkUnmapMemory(ctx->device, ctx->primMem);
    }

    TRY(vkResetCommandBuffer(ctx->cmdBuf, 0));
    VkCommandBufferBeginInfo begin = {.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT};
    TRY(vkBeginCommandBuffer(ctx->cmdBuf, &begin));

    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageMemoryBarrier barrier = {.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
        .image = image, .subresourceRange = range, .oldLayout = VK_IMAGE_LAYOUT_UNDEFINED,
        .newLayout = VK_IMAGE_LAYOUT_GENERAL,
        .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
        .dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT};
    vkCmdPipelineBarrier(ctx->cmdBuf, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
        VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, 0, NULL, 0, NULL, 1, &barrier);

    VkRenderingAttachmentInfo att = {.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
        .imageView = view, .imageLayout = VK_IMAGE_LAYOUT_GENERAL,
        .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE};
    memcpy(att.clearValue.color.float32, clear, 16);
    VkRenderingInfo render = {.sType = VK_STRUCTURE_TYPE_RENDERING_INFO,
        .renderArea = {{0, 0}, {width, height}}, .layerCount = 1,
        .colorAttachmentCount = 1, .pColorAttachments = &att};
    vkCmdBeginRendering(ctx->cmdBuf, &render);
    if (count > 0) {
        VkViewport vp = {0.0f, 0.0f, (float)width, (float)height, 0.0f, 1.0f};
        VkRect2D sc = {{0, 0}, {width, height}};
        vkCmdSetViewport(ctx->cmdBuf, 0, 1, &vp);
        vkCmdSetScissor(ctx->cmdBuf, 0, 1, &sc);
        vkCmdBindPipeline(ctx->cmdBuf, VK_PIPELINE_BIND_POINT_GRAPHICS, ctx->pipeline);
        vkCmdBindDescriptorSets(ctx->cmdBuf, VK_PIPELINE_BIND_POINT_GRAPHICS,
                                ctx->pipeLayout, 0, 1, &ctx->dset, 0, NULL);
        float vpPush[2] = {(float)width, (float)height};
        vkCmdPushConstants(ctx->cmdBuf, ctx->pipeLayout, VK_SHADER_STAGE_VERTEX_BIT, 0, 8, vpPush);
        vkCmdDraw(ctx->cmdBuf, 6, draws, 0, 0);
    }
    vkCmdEndRendering(ctx->cmdBuf);

    barrier.oldLayout = VK_IMAGE_LAYOUT_GENERAL;
    barrier.srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT | VK_ACCESS_MEMORY_READ_BIT;
    vkCmdPipelineBarrier(ctx->cmdBuf, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
        VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, NULL, 0, NULL, 1, &barrier);
    TRY(vkEndCommandBuffer(ctx->cmdBuf));

    TRY(vkResetFences(ctx->device, 1, &ctx->fence));
    VkSubmitInfo submit = {.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
        .commandBufferCount = 1, .pCommandBuffers = &ctx->cmdBuf};
    TRY(vkQueueSubmit(ctx->queue, 1, &submit, ctx->fence));
    TRY(vkWaitForFences(ctx->device, 1, &ctx->fence, VK_TRUE, UINT64_MAX));

    VkImageSubresource sub = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0};
    VkSubresourceLayout layout;
    vkGetImageSubresourceLayout(ctx->device, image, &sub, &layout);

    if (outPixels) {
        void *pixels = NULL;
        TRY(vkMapMemory(ctx->device, imageMem, 0, VK_WHOLE_SIZE, 0, &pixels));
        for (uint32_t y = 0; y < height; ++y)
            memcpy((char *)outPixels + y * width * 4,
                   (char *)pixels + layout.offset + y * layout.rowPitch, width * 4);
        vkUnmapMemory(ctx->device, imageMem);
    }

    if (exportDmabuf && dmabufOut) {
        VkMemoryGetFdInfoKHR fdInfo = {
            .sType = VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR,
            .memory = imageMem,
            .handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT
        };
        int fd = -1;
        if (ctx->getMemoryFd(ctx->device, &fdInfo, &fd) == VK_SUCCESS && fd >= 0) {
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
    status = VK_SUCCESS;
done:
    if (ownsTarget) {
        if (view) vkDestroyImageView(ctx->device, view, NULL);
        if (image) vkDestroyImage(ctx->device, image, NULL);
        if (imageMem) vkFreeMemory(ctx->device, imageMem, NULL);
    }
    return status;
}

int nimi_vk_reference(uint32_t width, uint32_t height, const float *clear,
                      const NimiRect *items, uint32_t count, void *out) {
    NimiVkContext *ctx = nimi_vk_context_init(0, NULL);
    if (!ctx) return VK_ERROR_INITIALIZATION_FAILED;
    NimiGpuPrimitive *prims = count > 0
        ? (NimiGpuPrimitive *)calloc(count, sizeof(NimiGpuPrimitive)) : NULL;
    if (count > 0 && !prims) {
        nimi_vk_context_destroy(ctx);
        return VK_ERROR_OUT_OF_HOST_MEMORY;
    }
    for (uint32_t i = 0; i < count; ++i) {
        prims[i].bounds[0] = items[i].x;
        prims[i].bounds[1] = items[i].y;
        prims[i].bounds[2] = items[i].w;
        prims[i].bounds[3] = items[i].h;
        prims[i].clipRect[0] = 0.0f;
        prims[i].clipRect[1] = 0.0f;
        prims[i].clipRect[2] = (float)width;
        prims[i].clipRect[3] = (float)height;
        memcpy(prims[i].color, items[i].color, sizeof(items[i].color));
    }
    int status = nimi_vk_context_render(ctx, width, height, clear, prims,
                                        count, count, out, 0, NULL);
    free(prims);
    nimi_vk_context_destroy(ctx);
    return status;
}
