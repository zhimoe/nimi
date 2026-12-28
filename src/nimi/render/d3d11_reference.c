// D3D11.1 + DirectComposition persistent GPU Scene renderer.
// Shaders are compiled once per process via InitOnceExecuteOnce; device,
// shaders, blend state, constant buffer, structured buffer, and offscreen
// render targets persist per NimiD3DContext across frames.
#define COBJMACROS
#include <d3d11_1.h>
#include <d3dcompiler.h>
#include <stdlib.h>
#include <string.h>
#include "d3d11_reference.h"

#define CHECK(call) do { hr = (call); if (FAILED(hr)) goto done; } while (0)

typedef HRESULT (WINAPI *PFN_D3DCompile_init)(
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

static INIT_ONCE gShaderInitOnce = INIT_ONCE_STATIC_INIT;
static unsigned char *gVsBytecode = NULL;
static SIZE_T gVsBytecodeLen = 0;
static unsigned char *gPsBytecode = NULL;
static SIZE_T gPsBytecodeLen = 0;
static HRESULT gShaderInitHr = E_FAIL;

static BOOL CALLBACK init_shader_bytecode_once(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once; (void)param; (void)ctx;
    HMODULE compilerMod = LoadLibraryA("d3dcompiler_47.dll");
    PFN_D3DCompile_init compileInit = compilerMod ? (PFN_D3DCompile_init)GetProcAddress(compilerMod, "D3DCompile") : NULL;
    ID3DBlob *vsBlob = NULL, *psBlob = NULL;
    HRESULT hr = E_FAIL;
    if (!compileInit) {
        gShaderInitHr = HRESULT_FROM_WIN32(ERROR_MOD_NOT_FOUND);
        goto done;
    }
    size_t srcLen = strlen(NIMI_HLSL_SOURCE);
    CHECK(compileInit(NIMI_HLSL_SOURCE, srcLen, "nimi_prim.hlsl", NULL, NULL,
                      "vs_prim", "vs_5_0", 0, 0, &vsBlob, NULL));
    CHECK(compileInit(NIMI_HLSL_SOURCE, srcLen, "nimi_prim.hlsl", NULL, NULL,
                      "ps_prim", "ps_5_0", 0, 0, &psBlob, NULL));
    gVsBytecodeLen = ID3D10Blob_GetBufferSize(vsBlob);
    gPsBytecodeLen = ID3D10Blob_GetBufferSize(psBlob);
    gVsBytecode = (unsigned char *)malloc(gVsBytecodeLen);
    gPsBytecode = (unsigned char *)malloc(gPsBytecodeLen);
    if (!gVsBytecode || !gPsBytecode) {
        free(gVsBytecode); gVsBytecode = NULL; gVsBytecodeLen = 0;
        free(gPsBytecode); gPsBytecode = NULL; gPsBytecodeLen = 0;
        hr = E_OUTOFMEMORY;
        goto done;
    }
    memcpy(gVsBytecode, ID3D10Blob_GetBufferPointer(vsBlob), gVsBytecodeLen);
    memcpy(gPsBytecode, ID3D10Blob_GetBufferPointer(psBlob), gPsBytecodeLen);
    hr = S_OK;
done:
    if (psBlob) ID3D10Blob_Release(psBlob);
    if (vsBlob) ID3D10Blob_Release(vsBlob);
    if (compilerMod) FreeLibrary(compilerMod);
    gShaderInitHr = hr;
    return TRUE;
}

static HRESULT ensure_shader_bytecode_init(void) {
    InitOnceExecuteOnce(&gShaderInitOnce, init_shader_bytecode_once, NULL, NULL);
    return gShaderInitHr;
}

struct NimiD3DContext {
    ID3D11Device *device;
    ID3D11DeviceContext *ctx;
    ID3D11VertexShader *vs;
    ID3D11PixelShader *ps;
    ID3D11BlendState *blend;
    ID3D11Buffer *cbuf;
    ID3D11Buffer *primBuf;
    ID3D11ShaderResourceView *srv;
    UINT primCap;
    ID3D11Texture2D *target;
    ID3D11RenderTargetView *rtv;
    ID3D11Texture2D *staging;
    UINT targetW;
    UINT targetH;
    int usedWarp;
};

int nimi_d3d_dcomp_probe(void) {
    HMODULE mod = LoadLibraryA("dcomp.dll");
    if (!mod) return 0;
    FARPROC fn = GetProcAddress(mod, "DCompositionCreateDevice");
    FreeLibrary(mod);
    return fn != NULL ? 1 : 0;
}

int nimi_d3d_reference(uint32_t width, uint32_t height, const float *clear,
                       const void *rawItems, uint32_t count, unsigned char *out) {
    const NimiD3DRect *items = (const NimiD3DRect *)rawItems;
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
        const NimiD3DRect *r = &items[i];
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
    return (int)hr;
}

static void release_offscreen(NimiD3DContext *c) {
    if (c->staging) { ID3D11Texture2D_Release(c->staging); c->staging = NULL; }
    if (c->rtv) { ID3D11RenderTargetView_Release(c->rtv); c->rtv = NULL; }
    if (c->target) { ID3D11Texture2D_Release(c->target); c->target = NULL; }
    c->targetW = 0;
    c->targetH = 0;
}

static void release_prim_buf(NimiD3DContext *c) {
    if (c->srv) { ID3D11ShaderResourceView_Release(c->srv); c->srv = NULL; }
    if (c->primBuf) { ID3D11Buffer_Release(c->primBuf); c->primBuf = NULL; }
    c->primCap = 0;
}

void nimi_d3d_context_destroy(NimiD3DContext *c) {
    if (!c) return;
    release_offscreen(c);
    release_prim_buf(c);
    if (c->cbuf) ID3D11Buffer_Release(c->cbuf);
    if (c->blend) ID3D11BlendState_Release(c->blend);
    if (c->ps) ID3D11PixelShader_Release(c->ps);
    if (c->vs) ID3D11VertexShader_Release(c->vs);
    if (c->ctx) ID3D11DeviceContext_Release(c->ctx);
    if (c->device) ID3D11Device_Release(c->device);
    free(c);
}

NimiD3DContext *nimi_d3d_context_init(void *existingDevice, int forceWarp,
                                      int *usedWarpOut) {
    NimiD3DContext *c = (NimiD3DContext *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    HRESULT hr = ensure_shader_bytecode_init();
    if (FAILED(hr)) goto done;

    ID3D11Device *existing = (ID3D11Device *)existingDevice;
    D3D_FEATURE_LEVEL fl;
    c->usedWarp = forceWarp ? 1 : 0;
    if (existing) {
        c->device = existing;
        ID3D11Device_AddRef(c->device);
        ID3D11Device_GetImmediateContext(c->device, &c->ctx);
        hr = S_OK;
    } else if (!forceWarp) {
        hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0,
                               D3D11_SDK_VERSION, &c->device, &fl, &c->ctx);
    }
    if (!existing && (forceWarp || FAILED(hr))) {
        c->usedWarp = 1;
        CHECK(D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_WARP, NULL, 0, NULL, 0,
                                D3D11_SDK_VERSION, &c->device, &fl, &c->ctx));
    }
    if (usedWarpOut) *usedWarpOut = c->usedWarp;

    CHECK(ID3D11Device_CreateVertexShader(c->device, gVsBytecode, gVsBytecodeLen, NULL, &c->vs));
    CHECK(ID3D11Device_CreatePixelShader(c->device, gPsBytecode, gPsBytecodeLen, NULL, &c->ps));

    D3D11_BLEND_DESC bd = {0};
    bd.RenderTarget[0].BlendEnable = TRUE;
    bd.RenderTarget[0].SrcBlend = D3D11_BLEND_SRC_ALPHA;
    bd.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
    bd.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    bd.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    bd.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    bd.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    bd.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    CHECK(ID3D11Device_CreateBlendState(c->device, &bd, &c->blend));

    D3D11_BUFFER_DESC cbd = {0};
    cbd.ByteWidth = 16;
    cbd.Usage = D3D11_USAGE_DYNAMIC;
    cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    cbd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    CHECK(ID3D11Device_CreateBuffer(c->device, &cbd, NULL, &c->cbuf));
    return c;
done:
    nimi_d3d_context_destroy(c);
    return NULL;
}

int nimi_d3d_context_check_alive(NimiD3DContext *c) {
    if (!c || !c->device) return (int)E_POINTER;
    return (int)ID3D11Device_GetDeviceRemovedReason(c->device);
}

static HRESULT ensure_prim_capacity(NimiD3DContext *c, UINT count) {
    if (count == 0) return S_OK;
    if (c->primBuf && c->primCap >= count) return S_OK;
    release_prim_buf(c);
    UINT cap = count < 64 ? 64 : count;
    D3D11_BUFFER_DESC pbd = {0};
    pbd.ByteWidth = cap * (UINT)sizeof(NimiD3DGpuPrimitive);
    pbd.Usage = D3D11_USAGE_DYNAMIC;
    pbd.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    pbd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    pbd.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
    pbd.StructureByteStride = 16;
    HRESULT hr = ID3D11Device_CreateBuffer(c->device, &pbd, NULL, &c->primBuf);
    if (FAILED(hr)) return hr;
    D3D11_SHADER_RESOURCE_VIEW_DESC srvd = {0};
    srvd.ViewDimension = D3D11_SRV_DIMENSION_BUFFER;
    srvd.Format = DXGI_FORMAT_UNKNOWN;
    srvd.Buffer.NumElements = cap * 5;
    hr = ID3D11Device_CreateShaderResourceView(c->device, (ID3D11Resource *)c->primBuf, &srvd, &c->srv);
    if (FAILED(hr)) {
        release_prim_buf(c);
        return hr;
    }
    c->primCap = cap;
    return S_OK;
}

static HRESULT ensure_offscreen_target(NimiD3DContext *c, UINT width, UINT height) {
    if (c->target && c->rtv && c->staging && c->targetW == width && c->targetH == height)
        return S_OK;
    release_offscreen(c);
    HRESULT hr = S_OK;
    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = width; td.Height = height;
    td.MipLevels = td.ArraySize = td.SampleDesc.Count = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    CHECK(ID3D11Device_CreateTexture2D(c->device, &td, NULL, &c->target));
    CHECK(ID3D11Device_CreateRenderTargetView(c->device, (ID3D11Resource *)c->target, NULL, &c->rtv));
    td.BindFlags = 0;
    td.Usage = D3D11_USAGE_STAGING;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    CHECK(ID3D11Device_CreateTexture2D(c->device, &td, NULL, &c->staging));
    c->targetW = width;
    c->targetH = height;
    return S_OK;
done:
    release_offscreen(c);
    return hr;
}

int nimi_d3d_context_draw(NimiD3DContext *c, void *targetBuffer,
                          uint32_t width, uint32_t height, const float *clear,
                          const void *items, uint32_t count, uint32_t draws,
                          unsigned char *out) {
    if (!c || !c->device || !c->ctx) return (int)E_POINTER;
    ID3D11Texture2D *buffer = (ID3D11Texture2D *)targetBuffer;
    ID3D11RenderTargetView *tempRtv = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    HRESULT hr = S_OK;

    if (buffer) {
        CHECK(ID3D11Device_CreateRenderTargetView(c->device, (ID3D11Resource *)buffer, NULL, &tempRtv));
        rtv = tempRtv;
    } else {
        CHECK(ensure_offscreen_target(c, width, height));
        rtv = c->rtv;
    }

    ID3D11DeviceContext_ClearRenderTargetView(c->ctx, rtv, clear);
    if (count > 0 && items) {
        CHECK(ensure_prim_capacity(c, count));
        D3D11_MAPPED_SUBRESOURCE mapped;
        CHECK(ID3D11DeviceContext_Map(c->ctx, (ID3D11Resource *)c->primBuf, 0,
                                      D3D11_MAP_WRITE_DISCARD, 0, &mapped));
        memcpy(mapped.pData, items, (size_t)count * sizeof(NimiD3DGpuPrimitive));
        ID3D11DeviceContext_Unmap(c->ctx, (ID3D11Resource *)c->primBuf, 0);

        float vp[4] = {(float)width, (float)height, 0.0f, 0.0f};
        CHECK(ID3D11DeviceContext_Map(c->ctx, (ID3D11Resource *)c->cbuf, 0,
                                      D3D11_MAP_WRITE_DISCARD, 0, &mapped));
        memcpy(mapped.pData, vp, sizeof(vp));
        ID3D11DeviceContext_Unmap(c->ctx, (ID3D11Resource *)c->cbuf, 0);

        D3D11_VIEWPORT viewport = {0.0f, 0.0f, (float)width, (float)height, 0.0f, 1.0f};
        ID3D11DeviceContext_RSSetViewports(c->ctx, 1, &viewport);
        ID3D11DeviceContext_OMSetRenderTargets(c->ctx, 1, &rtv, NULL);
        ID3D11DeviceContext_OMSetBlendState(c->ctx, c->blend, NULL, 0xffffffffu);
        ID3D11DeviceContext_IASetPrimitiveTopology(c->ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ID3D11DeviceContext_VSSetShader(c->ctx, c->vs, NULL, 0);
        ID3D11DeviceContext_PSSetShader(c->ctx, c->ps, NULL, 0);
        ID3D11DeviceContext_VSSetConstantBuffers(c->ctx, 0, 1, &c->cbuf);
        ID3D11DeviceContext_VSSetShaderResources(c->ctx, 0, 1, &c->srv);
        ID3D11DeviceContext_PSSetShaderResources(c->ctx, 0, 1, &c->srv);
        ID3D11DeviceContext_DrawInstanced(c->ctx, 6, draws, 0, 0);
    }

    if (buffer) {
        ID3D11DeviceContext_ClearState(c->ctx);
        hr = ID3D11Device_GetDeviceRemovedReason(c->device);
        goto done;
    }

    if (out) {
        ID3D11DeviceContext_CopyResource(c->ctx, (ID3D11Resource *)c->staging,
                                         (ID3D11Resource *)c->target);
        D3D11_MAPPED_SUBRESOURCE mapped;
        CHECK(ID3D11DeviceContext_Map(c->ctx, (ID3D11Resource *)c->staging, 0,
                                      D3D11_MAP_READ, 0, &mapped));
        for (UINT y = 0; y < height; ++y)
            memcpy(out + 4 * width * y,
                   (unsigned char *)mapped.pData + mapped.RowPitch * y, 4 * width);
        ID3D11DeviceContext_Unmap(c->ctx, (ID3D11Resource *)c->staging, 0);
    }
    hr = ID3D11Device_GetDeviceRemovedReason(c->device);
done:
    if (tempRtv) ID3D11RenderTargetView_Release(tempRtv);
    return (int)hr;
}

int nimi_d3d_render_primitives(uint32_t width, uint32_t height, const float *clear,
                               const void *items, uint32_t count, uint32_t draws,
                               unsigned char *out, int forceWarp, int *usedWarpOut) {
    NimiD3DContext *c = nimi_d3d_context_init(NULL, forceWarp, usedWarpOut);
    if (!c) return (int)E_FAIL;
    int hr = nimi_d3d_context_draw(c, NULL, width, height, clear, items, count, draws, out);
    nimi_d3d_context_destroy(c);
    return hr;
}
