#version 450

struct GpuPrim {
  vec4 bounds;    // x, y, w, h
  vec4 clipRect;  // x, y, w, h
  vec4 color;     // r, g, b, a
  vec4 endColor;  // r, g, b, a
  vec4 params;    // radius, strokeWidth/blur, clipRadius, flags
};

layout(std430, set = 0, binding = 0) readonly buffer PrimBuffer {
  GpuPrim prims[];
};

layout(push_constant) uniform Push {
  vec2 viewport;
} pc;

layout(location = 0) out vec2 vPixelPos;
layout(location = 1) flat out uint vIdx;

void main() {
  uint iid = uint(gl_InstanceIndex);
  uint vid = uint(gl_VertexIndex);
  GpuPrim pr = prims[iid];
  int kind = int(pr.params.w + 0.5) & 3;
  float pad = (kind == 3) ? max(pr.params.y, 1.0) : 0.0;
  vec2 p0 = pr.bounds.xy - vec2(pad);
  vec2 sz = pr.bounds.zw + vec2(pad * 2.0);
  vec2 corner = vec2((vid == 1u || vid == 2u || vid == 4u) ? 1.0 : 0.0,
                     (vid == 2u || vid == 4u || vid == 5u) ? 1.0 : 0.0);
  vec2 px = p0 + corner * sz;
  // Vulkan NDC has +Y pointing down, matching top-left pixel coordinates.
  vec2 ndc = vec2((px.x / pc.viewport.x) * 2.0 - 1.0,
                  (px.y / pc.viewport.y) * 2.0 - 1.0);
  gl_Position = vec4(ndc, 0.0, 1.0);
  vPixelPos = px;
  vIdx = iid;
}
