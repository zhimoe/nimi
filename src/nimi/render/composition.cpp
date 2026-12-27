// One flip-model composition surface per HWND. The C renderer writes into
// the back buffer directly. Drop the visual before returning to GDI.
#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <dcomp.h>

extern "C" int nimi_d3d_draw(ID3D11Device*, ID3D11Texture2D*, UINT, UINT,
                              const float*, const void*, UINT, UINT, unsigned char*, int, int*);

template<class T> struct Ref {
    T* p = nullptr;
    ~Ref() { if (p) p->Release(); }
    T* operator->() { return p; }
};
#define TRY(expr) do { HRESULT hr_ = (expr); if (FAILED(hr_)) return hr_; } while (0)
static const wchar_t key[] = L"Nimi.Scene.Composition";
struct Surface {
    Ref<ID3D11Device> device;
    Ref<IDCompositionDevice> compositor;
    Ref<IDCompositionTarget> target;
    Ref<IDCompositionVisual> visual;
    Ref<IDXGISwapChain1> chain;
    UINT w = 0, h = 0;

    HRESULT init(HWND window, UINT width, UINT height) {
        for (int i = 0; i < 2; ++i) {
            HRESULT hr = D3D11CreateDevice(nullptr, i ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE,
                nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION,
                &device.p, nullptr, nullptr);
            if (SUCCEEDED(hr)) break;
            if (i) return hr;
        }
        Ref<IDXGIDevice> dx;
        Ref<IDXGIAdapter> adapter;
        Ref<IDXGIFactory2> factory;
        TRY(device->QueryInterface(IID_PPV_ARGS(&dx.p)));
        TRY(dx->GetAdapter(&adapter.p));
        TRY(adapter->GetParent(IID_PPV_ARGS(&factory.p)));
        DXGI_SWAP_CHAIN_DESC1 desc = {};
        desc.Width = w = width;
        desc.Height = h = height;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount = 2;
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
        desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
        TRY(factory->CreateSwapChainForComposition(device.p, &desc, nullptr, &chain.p));
        TRY(DCompositionCreateDevice(dx.p, IID_PPV_ARGS(&compositor.p)));
        TRY(compositor->CreateTargetForHwnd(window, TRUE, &target.p));
        TRY(compositor->CreateVisual(&visual.p));
        TRY(visual->SetContent(chain.p));
        return target->SetRoot(visual.p);
    }
    ~Surface() {
        if (target.p) {
            target->SetRoot(nullptr);
            compositor->Commit();
        }
    }
};
extern "C" void nimi_detach(HWND window) {
    delete static_cast<Surface*>(RemovePropW(window, key));
}
extern "C" int nimi_present(HWND window, UINT width, UINT height,
                            const float *clear, const void *items, UINT count, UINT draws,
                            UINT x, UINT y, UINT w, UINT h) {
    Surface* s = static_cast<Surface*>(GetPropW(window, key));
    if (!s) {
        s = new Surface;
        if (FAILED(s->init(window, width, height)) || !SetPropW(window, key, s)) {
            delete s;
            return E_FAIL;
        }
    } else if (s->w != width || s->h != height) {
        TRY(s->chain->ResizeBuffers(0, width, height, DXGI_FORMAT_UNKNOWN, 0));
        s->w = width;
        s->h = height;
    }
    Ref<ID3D11Texture2D> back;
    TRY(s->chain->GetBuffer(0, IID_PPV_ARGS(&back.p)));
    if (w == width && h == height) {
        TRY(nimi_d3d_draw(s->device.p, back.p, width, height, clear, items, count, draws, nullptr, 0, nullptr));
        TRY(s->chain->Present(1, 0));
    } else {
        D3D11_TEXTURE2D_DESC desc = {};
        back->GetDesc(&desc);
        desc.Width = w;
        desc.Height = h;
        desc.MiscFlags = 0;
        Ref<ID3D11Texture2D> patch;
        TRY(s->device->CreateTexture2D(&desc, nullptr, &patch.p));
        TRY(nimi_d3d_draw(s->device.p, patch.p, w, h, clear, items, count, draws, nullptr, 0, nullptr));
        Ref<ID3D11DeviceContext> ctx;
        s->device->GetImmediateContext(&ctx.p);
        ctx->CopySubresourceRegion(back.p, 0, x, y, 0, patch.p, 0, nullptr);
        RECT area = {LONG(x), LONG(y), LONG(x+w), LONG(y+h)};
        DXGI_PRESENT_PARAMETERS params = {};
        params.DirtyRectsCount = 1;
        params.pDirtyRects = &area;
        TRY(s->chain->Present1(1, 0, &params));
    }
    return s->compositor->Commit();
}
