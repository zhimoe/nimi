// D3D11.1 offscreen reference using WARP for GPU-less CI runners.
#define COBJMACROS
#include <d3d11_1.h>
#include <string.h>

typedef struct { float x, y, w, h, color[4]; } NimiRect;
#define CHECK(call) do { hr = (call); if (FAILED(hr)) goto done; } while (0)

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
