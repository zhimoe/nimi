// Vulkan 1.3 offscreen reference path for the Mesa CI lane.
// Linear host-visible attachments are optional. A window compositor must use
// device-specific formats and synchronization instead of assuming support.
#include <vulkan/vulkan.h>
#include <stdlib.h>
#include <string.h>

typedef struct { float x, y, w, h, color[4]; } NimiRect;
#define TRY(call) do { status = (call); if (status != VK_SUCCESS) goto done; } while (0)
#define REQUIRE(test) do { if (!(test)) { status = VK_ERROR_FEATURE_NOT_PRESENT; goto done; } } while (0)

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
    VkPhysicalDeviceMemoryProperties props;
    vkGetPhysicalDeviceMemoryProperties(gpu, &props);
    uint32_t flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t index = 0;
    for (; index < props.memoryTypeCount; index++)
        if ((req.memoryTypeBits & (1u << index)) &&
            (props.memoryTypes[index].propertyFlags & flags) == flags) break;
    REQUIRE(index < props.memoryTypeCount);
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
