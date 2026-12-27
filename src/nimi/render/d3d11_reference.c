// D3D11.1 + DirectComposition GPU Scene renderer (B2).
// Provides:
//   1. `nimi_d3d_reference`: WARP solid-rect reference path (zero shader compiler)
//   2. `nimi_d3d_render_primitives`: full SDF rounded-rect / gradient / stroke /
//      shadow / alpha-blend HLSL pipeline via runtime-loaded d3dcompiler_47.dll,
//      with hardware -> WARP automatic fallback and DXGI device-lost reporting.
//   3. `nimi_d3d_dcomp_probe`: probes DirectComposition (dcomp.dll) availability.
#define COBJMACROS
#include <d3d11_1.h>
#include <d3dcompiler.h>
#include <string.h>

typedef struct { float x, y, w, h, color[4]; } NimiRect;
typedef struct {
    float bounds[4];
    float clipRect[4];
    float color[4];
    float endColor[4];
    float params[4];
} NimiGpuPrimitive;

#define CHECK(call) do { hr = (call); if (FAILED(hr)) goto done; } while (0)

typedef HRESULT (WINAPI *PFN_D3DCompile)(
    LPCVOID, SIZE_T, LPCSTR, const D3D_SHADER_MACRO *, ID3DInclude *,
    LPCSTR, LPCSTR, UINT, UINT, ID3DBlob **, ID3DBlob **);

static const char *NIMI_HLSL_SOURCE =
"struct GpuPrim {\n"
"  float4 bounds;\n"
"  float4 clipRect;\n"
"  float4 color;\n"
"  float4 endColor;\n"
"  float4 params;\n"
"};\n"
"StructuredBuffer<uint4> records : register(t0);\n"
"GpuPrim readPrim(uint i) {\n"
"  GpuPrim p; i *= 5;\n"
"  p.bounds = asfloat(records[i]); p.clipRect = asfloat(records[i+1]);\n"
"  p.color = asfloat(records[i+2]); p.endColor = asfloat(records[i+3]);\n"
"  p.params = asfloat(records[i+4]); return p;\n"
"}\n"
"cbuffer ViewportCB : register(b0) { float2 viewport; float2 _pad; };\n"
"struct VSOut { float4 pos : SV_Position; float2 px : TEXCOORD0; nointerpolation uint idx : TEXCOORD1; };\n"
"float sdRoundBox(float2 p, float2 b, float r) {\n"
"  float2 q = abs(p) - b + r;\n"
"  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;\n"
"}\n"
"VSOut vs_prim(uint vid : SV_VertexID, uint iid : SV_InstanceID) {\n"
"  GpuPrim pr = readPrim(iid);\n"
"  int kind = ((int)(pr.params.w + 0.5)) & 3;\n"
"  float pad = (kind == 3) ? max(pr.params.y, 1.0) : 0.0;\n"
"  float2 p0 = pr.bounds.xy - pad;\n"
"  float2 sz = pr.bounds.zw + pad * 2.0;\n"
"  float2 corner = float2((vid == 1 || vid == 2 || vid == 4) ? 1.0 : 0.0,\n"
"                         (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);\n"
"  float2 px = p0 + corner * sz;\n"
"  VSOut o;\n"
"  o.pos = float4((px.x / viewport.x) * 2.0 - 1.0, 1.0 - (px.y / viewport.y) * 2.0, 0.0, 1.0);\n"
"  o.px = px;\n"
"  o.idx = iid;\n"
"  return o;\n"
"}\n"
"float4 ps_prim(VSOut inp) : SV_Target {\n"
"  GpuPrim pr = readPrim(inp.idx);\n"
"  float2 pos = inp.px;\n"
"  float4 cl = pr.clipRect;\n"
"  if (pos.x < cl.x || pos.x >= cl.x + cl.z || pos.y < cl.y || pos.y >= cl.y + cl.w) discard;\n"
"  float clipCov = 1.0;\n"
"  if (pr.params.z > 0.001) {\n"
"    float2 ch = cl.zw * 0.5;\n"
"    float cr = min(pr.params.z, min(ch.x, ch.y));\n"
"    clipCov = saturate(0.5 - sdRoundBox(pos - (cl.xy + ch), ch, cr));\n"
"    if (clipCov <= 0.001) discard;\n"
"  }\n"
"  if (pr.params.w == 8.0) {\n"
"    int2 xy = clamp(int2(pos - pr.bounds.xy), int2(0,0), int2(pr.bounds.zw)-1);\n"
"    int i = xy.y * int(pr.bounds.z) + xy.x;\n"
"    uint rgba = records[uint(pr.color.r)*5 + i/4][i % 4];\n"
"    float4 sampled = float4(rgba & 255, (rgba >> 8) & 255, (rgba >> 16) & 255, rgba >> 24) / 255.0;\n"
"    sampled.a *= pr.color.a * clipCov;\n"
"    return sampled;\n"
"  }\n"
"  float2 halfSz = pr.bounds.zw * 0.5;\n"
"  float2 center = pr.bounds.xy + halfSz;\n"
"  float rad = min(pr.params.x, min(halfSz.x, halfSz.y));\n"
"  float d = sdRoundBox(pos - center, halfSz, rad);\n"
"  int flags = (int)(pr.params.w + 0.5);\n"
"  int kind = flags & 3;\n"
"  float4 outCol = pr.color;\n"
"  if (kind == 0) {\n"
"    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : saturate(0.5 - d);\n"
"    outCol.a *= cov;\n"
"  } else if (kind == 1) {\n"
"    float t = ((flags & 4) != 0)\n"
"      ? saturate((pos.x - pr.bounds.x) / max(pr.bounds.z, 1.0))\n"
"      : saturate((pos.y - pr.bounds.y) / max(pr.bounds.w, 1.0));\n"
"    outCol = lerp(pr.color, pr.endColor, t);\n"
"    float cov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : saturate(0.5 - d);\n"
"    outCol.a *= cov;\n"
"  } else if (kind == 2) {\n"
"    float sw = pr.params.y;\n"
"    float outerCov = (rad <= 0.001) ? ((d <= 0.0) ? 1.0 : 0.0) : saturate(0.5 - d);\n"
"    float2 ih = max(halfSz - sw, 0.0);\n"
"    float ir = max(0.0, rad - sw);\n"
"    float id = sdRoundBox(pos - center, ih, ir);\n"
"    float innerCov = (ir <= 0.001) ? ((id <= 0.0) ? 1.0 : 0.0) : saturate(0.5 - id);\n"
"    outCol.a *= saturate(outerCov - innerCov);\n"
"  } else {\n"
"    float blur = max(pr.params.y, 1.0);\n"
"    outCol.a *= 1.0 - smoothstep(-blur * 0.25, blur, d);\n"
"  }\n"
"  outCol.a *= clipCov;\n"
"  if (outCol.a <= 0.001) discard;\n"
"  return outCol;\n"
"}\n";

int nimi_d3d_dcomp_probe(void) {
    HMODULE mod = LoadLibraryA("dcomp.dll");
    if (!mod) return 0;
    FARPROC fn = GetProcAddress(mod, "DCompositionCreateDevice");
    FreeLibrary(mod);
    return fn != NULL ? 1 : 0;
}

int nimi_d3d_reference(UINT width, UINT height, const float *clear,
                       const NimiRect *items, UINT count, unsigned char *out) {
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *base = NULL;
    ID3D11DeviceContext1 *context = NULL;
    ID3D11Texture2D *target = NULL, *staging = NULL;
    ID3D11RenderTargetView *view = NULL;
    HRESULT hr;
    CHECK(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_WARP, NULL, 0, NULL, 0,
                           D3D11_SDK_VERSION, &device, NULL, &base));
    CHECK(ID3D11DeviceContext_QueryInterface(base, &IID_ID3D11DeviceContext1,
                                            (void **)&context));
    D3D11_TEXTURE2D_DESC desc = {0};
    desc.Width = width;
    desc.Height = height;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET;
    CHECK(ID3D11Device_CreateTexture2D(device, &desc, NULL, &target));
    CHECK(ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)target, NULL, &view));
    ID3D11DeviceContext_ClearRenderTargetView(base, view, clear);
    for (UINT i = 0; i < count; ++i) {
        const NimiRect *r = &items[i];
        D3D11_RECT bounds = {(LONG)r->x, (LONG)r->y, (LONG)(r->x+r->w), (LONG)(r->y+r->h)};
        ID3D11DeviceContext1_ClearView(context, (ID3D11View *)view, r->color, &bounds, 1);
    }
    desc.BindFlags = 0;
    desc.Usage = D3D11_USAGE_STAGING;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    CHECK(ID3D11Device_CreateTexture2D(device, &desc, NULL, &staging));
    ID3D11DeviceContext_CopyResource(base, (ID3D11Resource *)staging, (ID3D11Resource *)target);
    D3D11_MAPPED_SUBRESOURCE mapped;
    CHECK(ID3D11DeviceContext_Map(base, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &mapped));
    for (UINT y = 0; y < height; ++y)
        memcpy(out + 4 * width * y, (unsigned char *)mapped.pData + mapped.RowPitch * y, 4 * width);
    ID3D11DeviceContext_Unmap(base, (ID3D11Resource *)staging, 0);
done:
    if (staging) ID3D11Texture2D_Release(staging);
    if (view) ID3D11RenderTargetView_Release(view);
    if (target) ID3D11Texture2D_Release(target);
    if (context) ID3D11DeviceContext1_Release(context);
    if (base) ID3D11DeviceContext_Release(base);
    if (device) ID3D11Device_Release(device);
    return hr;
}

int nimi_d3d_draw(ID3D11Device *existing, ID3D11Texture2D *buffer, UINT width, UINT height, const float *clear,
                               const NimiGpuPrimitive *items, UINT count, UINT draws,
                               unsigned char *out, int forceWarp, int *usedWarpOut) {
    HMODULE compilerMod = LoadLibraryA("d3dcompiler_47.dll");
    PFN_D3DCompile compileFn = compilerMod
        ? (PFN_D3DCompile)GetProcAddress(compilerMod, "D3DCompile") : NULL;
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *ctx = NULL;
    ID3D11Texture2D *target = NULL, *staging = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    ID3DBlob *vsBlob = NULL, *psBlob = NULL;
    ID3D11VertexShader *vs = NULL;
    ID3D11PixelShader *ps = NULL;
    ID3D11Buffer *primBuf = NULL, *cbuf = NULL;
    ID3D11ShaderResourceView *srv = NULL;
    ID3D11BlendState *blend = NULL;
    HRESULT hr = E_FAIL;
    int usedWarp = forceWarp ? 1 : 0;

    if (!compileFn) { hr = HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND); goto done; }

    D3D_FEATURE_LEVEL fl;
    if (existing) {
        device = existing;
        ID3D11Device_AddRef(device);
        ID3D11Device_GetImmediateContext(device, &ctx);
        hr = S_OK;
    } else if (!forceWarp) {
        hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                               D3D11_SDK_VERSION, &device, &fl, &ctx);
    }
    if (forceWarp || FAILED(hr)) {
        usedWarp = 1;
        CHECK(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_WARP, NULL, 0, NULL, 0,
                                D3D11_SDK_VERSION, &device, &fl, &ctx));
    }
    if (usedWarpOut) *usedWarpOut = usedWarp;

    size_t srcLen = strlen(NIMI_HLSL_SOURCE);
    CHECK(compileFn(NIMI_HLSL_SOURCE, srcLen, "nimi_prim.hlsl", NULL, NULL,
                    "vs_prim", "vs_5_0", 0, 0, &vsBlob, NULL));
    CHECK(compileFn(NIMI_HLSL_SOURCE, srcLen, "nimi_prim.hlsl", NULL, NULL,
                    "ps_prim", "ps_5_0", 0, 0, &psBlob, NULL));
    CHECK(ID3D11Device_CreateVertexShader(device, ID3D10Blob_GetBufferPointer(vsBlob),
                                          ID3D10Blob_GetBufferSize(vsBlob), NULL, &vs));
    CHECK(ID3D11Device_CreatePixelShader(device, ID3D10Blob_GetBufferPointer(psBlob),
                                         ID3D10Blob_GetBufferSize(psBlob), NULL, &ps));

    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = width; td.Height = height;
    td.MipLevels = td.ArraySize = td.SampleDesc.Count = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    if (buffer) {
        target = buffer;
        ID3D11Texture2D_AddRef(target);
    } else {
        CHECK(ID3D11Device_CreateTexture2D(device, &td, NULL, &target));
    }
    CHECK(ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)target, NULL, &rtv));

    D3D11_BLEND_DESC bd = {0};
    bd.RenderTarget[0].BlendEnable = TRUE;
    bd.RenderTarget[0].SrcBlend = D3D11_BLEND_SRC_ALPHA;
    bd.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    bd.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    bd.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    bd.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    bd.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    bd.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    CHECK(ID3D11Device_CreateBlendState(device, &bd, &blend));

    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, clear);
    if (count > 0 && items) {
        D3D11_BUFFER_DESC pbd = {0};
        pbd.ByteWidth = count * (UINT)sizeof(NimiGpuPrimitive);
        pbd.Usage = D3D11_USAGE_IMMUTABLE;
        pbd.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        pbd.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
        pbd.StructureByteStride = 16; /* uint4 preserves packed texels, including NaN bit patterns */
        D3D11_SUBRESOURCE_DATA psd = {items, 0, 0};
        CHECK(ID3D11Device_CreateBuffer(device, &pbd, &psd, &primBuf));

        D3D11_SHADER_RESOURCE_VIEW_DESC srvd = {0};
        srvd.ViewDimension = D3D11_SRV_DIMENSION_BUFFER;
        srvd.Format = DXGI_FORMAT_UNKNOWN;
        srvd.Buffer.NumElements = count * 5;
        CHECK(ID3D11Device_CreateShaderResourceView(device, (ID3D11Resource *)primBuf, &srvd, &srv));

        float vp[4] = {(float)width, (float)height, 0.0f, 0.0f};
        D3D11_BUFFER_DESC cbd = {0};
        cbd.ByteWidth = 16;
        cbd.Usage = D3D11_USAGE_IMMUTABLE;
        cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        D3D11_SUBRESOURCE_DATA csd = {vp, 0, 0};
        CHECK(ID3D11Device_CreateBuffer(device, &cbd, &csd, &cbuf));

        D3D11_VIEWPORT viewport = {0.0f, 0.0f, (float)width, (float)height, 0.0f, 1.0f};
        ID3D11DeviceContext_RSSetViewports(ctx, 1, &viewport);
        ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
        ID3D11DeviceContext_OMSetBlendState(ctx, blend, NULL, 0xffffffffu);
        ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
        ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);
        ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, &cbuf);
        ID3D11DeviceContext_VSSetShaderResources(ctx, 0, 1, &srv);
        ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, &srv);
        ID3D11DeviceContext_DrawInstanced(ctx, 6, draws, 0, 0);
    }

    if (buffer) {
        ID3D11DeviceContext_ClearState(ctx);
        hr = ID3D11Device_GetDeviceRemovedReason(device);
        goto done;
    }
    td.BindFlags = 0;
    td.Usage = D3D11_USAGE_STAGING;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    CHECK(ID3D11Device_CreateTexture2D(device, &td, NULL, &staging));
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)target);
    D3D11_MAPPED_SUBRESOURCE mapped;
    CHECK(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &mapped));
    for (UINT y = 0; y < height; ++y)
        memcpy(out + 4 * width * y, (unsigned char *)mapped.pData + mapped.RowPitch * y, 4 * width);
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);

    HRESULT reason = ID3D11Device_GetDeviceRemovedReason(device);
    if (FAILED(reason)) hr = reason;
done:
    if (blend) ID3D11BlendState_Release(blend);
    if (srv) ID3D11ShaderResourceView_Release(srv);
    if (cbuf) ID3D11Buffer_Release(cbuf);
    if (primBuf) ID3D11Buffer_Release(primBuf);
    if (ps) ID3D11PixelShader_Release(ps);
    if (vs) ID3D11VertexShader_Release(vs);
    if (psBlob) ID3D10Blob_Release(psBlob);
    if (vsBlob) ID3D10Blob_Release(vsBlob);
    if (staging) ID3D11Texture2D_Release(staging);
    if (rtv) ID3D11RenderTargetView_Release(rtv);
    if (target) ID3D11Texture2D_Release(target);
    if (ctx) ID3D11DeviceContext_Release(ctx);
    if (device) ID3D11Device_Release(device);
    if (compilerMod) FreeLibrary(compilerMod);
    return (int)hr;
}

int nimi_d3d_render_primitives(UINT width, UINT height, const float *clear,
                               const NimiGpuPrimitive *items, UINT count, UINT draws,
                               unsigned char *out, int forceWarp, int *usedWarpOut) {
    return nimi_d3d_draw(NULL, NULL, width, height, clear, items, count, draws, out, forceWarp, usedWarpOut);
}
