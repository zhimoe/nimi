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

layout(location = 0) in vec2 vPixelPos;
layout(location = 1) flat in uint vIdx;

layout(location = 0) out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}

void main() {
  GpuPrim pr = prims[vIdx];
  vec2 pos = vPixelPos;
  vec4 cl = pr.clipRect;
  if (pos.x < cl.x || pos.x >= cl.x + cl.z || pos.y < cl.y || pos.y >= cl.y + cl.w) {
    discard;
  }
  float clipCov = 1.0;
  if (pr.params.z > 0.001) {
    vec2 ch = cl.zw * 0.5;
    float cr = min(pr.params.z, min(ch.x, ch.y));
    float cd = sdRoundBox(pos - (cl.xy + ch), ch, cr);
    clipCov = clamp(0.5 - cd, 0.0, 1.0);
    if (clipCov <= 0.001) discard;
  }
  // Sprite pixels follow the draw records. Each 80-byte record stores 20 RGBA8 texels.
  if (pr.params.w == 8.0) {
    ivec2 xy = clamp(ivec2(pos - pr.bounds.xy), ivec2(0), ivec2(pr.bounds.zw)-1);
    int i = xy.y * int(pr.bounds.z) + xy.x;
    GpuPrim data = prims[int(pr.color.r) + i / 20];
    int j = (i % 20) / 4;
    vec4 v = j == 0 ? data.bounds : j == 1 ? data.clipRect : j == 2 ? data.color :
             j == 3 ? data.endColor : data.params;
    fragColor = unpackUnorm4x8(floatBitsToUint(v[i % 4]));
    fragColor.a *= pr.color.a * clipCov;
    return;
  }
  vec2 halfSz = pr.bounds.zw * 0.5;
  vec2 center = pr.bounds.xy + halfSz;
  float rad = min(pr.params.x, min(halfSz.x, halfSz.y));
  float d = sdRoundBox(pos - center, halfSz, rad);
  int flags = int(pr.params.w + 0.5);
  int kind = flags & 3;
  vec4 outCol = pr.color;
  if (kind == 0) {
    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    outCol.a *= cov;
  } else if (kind == 1) {
    bool horiz = (flags & 4) != 0;
    float t = horiz
      ? clamp((pos.x - pr.bounds.x) / max(pr.bounds.z, 1.0), 0.0, 1.0)
      : clamp((pos.y - pr.bounds.y) / max(pr.bounds.w, 1.0), 0.0, 1.0);
    outCol = mix(pr.color, pr.endColor, t);
    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    outCol.a *= cov;
  } else if (kind == 2) {
    float sw = pr.params.y;
    float outerCov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - d, 0.0, 1.0);
    vec2 innerHalf = max(halfSz - vec2(sw), vec2(0.0));
    float innerRad = max(0.0, rad - sw);
    float id = sdRoundBox(pos - center, innerHalf, innerRad);
    float innerCov = (innerRad <= 0.001) ? ((id <= 0.0) ? 1.0 : 0.0) : clamp(0.5 - id, 0.0, 1.0);
    outCol.a *= clamp(outerCov - innerCov, 0.0, 1.0);
  } else {
    float blur = max(pr.params.y, 1.0);
    float falloff = 1.0 - smoothstep(-blur * 0.25, blur, d);
    outCol.a *= falloff;
  }
  outCol.a *= clipCov;
  if (outCol.a <= 0.001) discard;
  fragColor = outCol;
}
