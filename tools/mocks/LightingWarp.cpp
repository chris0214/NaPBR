// Minimal Direct3D 11 readback runner for the compute fixture. Requires MinGW g++.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <initguid.h>
#include <d3d11.h>
#include <d3d11shader.h>
#include <d3dcompiler.h>

#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <vector>

static void check(HRESULT hr, const char* operation)
{
    if (FAILED(hr)) {
        std::cerr << operation << " HRESULT 0x" << std::hex << unsigned(hr) << '\n';
        std::exit(1);
    }
}

static UINT bindPoint(ID3D11ShaderReflection* reflection, const char* name)
{
    D3D11_SHADER_INPUT_BIND_DESC desc{};
    check(reflection->GetResourceBindingDescByName(name, &desc), name);
    return desc.BindPoint;
}

int main(int argc, char** argv)
{
    if (argc != 3 && argc != 4) return 2;
    const bool furnace = argc == 4;
    std::ifstream input(argv[1], std::ios::binary);
    std::vector<char> code((std::istreambuf_iterator<char>(input)), {});
    if (code.empty()) return 2;

    ID3D11Device* device = nullptr;
    ID3D11DeviceContext* context = nullptr;
    check(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0, nullptr, 0,
                           D3D11_SDK_VERSION, &device, nullptr, &context), "D3D11CreateDevice/WARP");
    ID3D11ComputeShader* shader = nullptr;
    check(device->CreateComputeShader(code.data(), code.size(), nullptr, &shader), "CreateComputeShader");
    ID3D11ShaderReflection* reflection = nullptr;
    check(D3DReflect(code.data(), code.size(), IID_ID3D11ShaderReflection,
                     reinterpret_cast<void**>(&reflection)), "D3DReflect");

    ID3D11Texture2D* textures[2]{};
    ID3D11ShaderResourceView* views[2]{};
    for (UINT eye = 0; !furnace && eye < 2; ++eye) {
        UINT size = eye ? 1024u : 256u;
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = desc.Height = size;
        desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
        desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.Usage = D3D11_USAGE_IMMUTABLE;
        desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        std::vector<UINT> pixels(size * size, eye ? 0xff00ff00u : 0xff0000ffu);
        D3D11_SUBRESOURCE_DATA data{pixels.data(), size * static_cast<UINT>(sizeof(UINT)), 0};
        check(device->CreateTexture2D(&desc, &data, &textures[eye]), "CreateTexture2D");
        check(device->CreateShaderResourceView(textures[eye], nullptr, &views[eye]), "CreateShaderResourceView");
        UINT slot = bindPoint(reflection, eye ? "_ReflectionTex1" : "_ReflectionTex0");
        context->CSSetShaderResources(slot, 1, &views[eye]);
    }

    ID3D11SamplerState* sampler = nullptr;
    D3D11_SAMPLER_DESC samplerDesc{};
    samplerDesc.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
    samplerDesc.AddressU = samplerDesc.AddressV = samplerDesc.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    samplerDesc.MaxAnisotropy = 1;
    samplerDesc.ComparisonFunc = D3D11_COMPARISON_NEVER;
    samplerDesc.MaxLOD = D3D11_FLOAT32_MAX;
    check(device->CreateSamplerState(&samplerDesc, &sampler), "CreateSamplerState");
    context->CSSetSamplers(bindPoint(reflection, "sampler_Na_Linear_Clamp"), 1, &sampler);

    // The Python runner decodes the shipped EXR in Unity's bottom-up, interleaved RGBA order.
    std::ifstream lutFile(argv[2], std::ios::binary);
    std::vector<char> pixels((std::istreambuf_iterator<char>(lutFile)), {});
    constexpr UINT side = 128;
    const UINT pitch = side * (furnace ? 16 : 8);
    if (pixels.size() != side * pitch) return 2;
    D3D11_TEXTURE2D_DESC lutDesc{};
    lutDesc.Width = lutDesc.Height = side;
    lutDesc.MipLevels = lutDesc.ArraySize = lutDesc.SampleDesc.Count = 1;
    lutDesc.Format = furnace ? DXGI_FORMAT_R32G32B32A32_FLOAT : DXGI_FORMAT_R16G16B16A16_FLOAT;
    lutDesc.Usage = D3D11_USAGE_IMMUTABLE;
    lutDesc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    D3D11_SUBRESOURCE_DATA lutData{pixels.data(), pitch, 0};
    ID3D11Texture2D* lut = nullptr;
    ID3D11ShaderResourceView* lutView = nullptr;
    check(device->CreateTexture2D(&lutDesc, &lutData, &lut), "CreateTexture2D/LUT");
    check(device->CreateShaderResourceView(lut, nullptr, &lutView), "CreateShaderResourceView/LUT");
    const char* lutName = furnace ? "_LUT_NaOpenPBR_GGX_MS" : "_LUT_NaOpenPBR_PreIntegratedSSS";
    context->CSSetShaderResources(bindPoint(reflection, lutName), 1, &lutView);

    const UINT count = furnace ? 4 * 512 : 31;
    D3D11_BUFFER_DESC bufferDesc{};
    bufferDesc.ByteWidth = count * 4 * sizeof(float);
    bufferDesc.Usage = D3D11_USAGE_DEFAULT;
    bufferDesc.BindFlags = D3D11_BIND_UNORDERED_ACCESS;
    bufferDesc.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
    bufferDesc.StructureByteStride = 4 * sizeof(float);
    ID3D11Buffer* output = nullptr;
    check(device->CreateBuffer(&bufferDesc, nullptr, &output), "CreateBuffer/output");
    ID3D11UnorderedAccessView* uav = nullptr;
    D3D11_UNORDERED_ACCESS_VIEW_DESC uavDesc{};
    uavDesc.ViewDimension = D3D11_UAV_DIMENSION_BUFFER;
    uavDesc.Buffer.NumElements = count;
    check(device->CreateUnorderedAccessView(output, &uavDesc, &uav), "CreateUnorderedAccessView");
    context->CSSetUnorderedAccessViews(0, 1, &uav, nullptr);
    context->CSSetShader(shader, nullptr, 0);
    context->Dispatch(furnace ? count / 32 : count, 1, 1);

    ID3D11UnorderedAccessView* unusedUav = nullptr;
    context->CSSetUnorderedAccessViews(0, 1, &unusedUav, nullptr);
    ID3D11Buffer* staging = nullptr;
    bufferDesc.Usage = D3D11_USAGE_STAGING;
    bufferDesc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    bufferDesc.BindFlags = bufferDesc.MiscFlags = bufferDesc.StructureByteStride = 0;
    check(device->CreateBuffer(&bufferDesc, nullptr, &staging), "CreateBuffer/staging");
    context->CopyResource(staging, output);
    D3D11_MAPPED_SUBRESOURCE mapped{};
    check(context->Map(staging, 0, D3D11_MAP_READ, 0, &mapped), "Map");
    const auto* values = static_cast<const float*>(mapped.pData);
    std::cout << std::setprecision(9);
    for (UINT i = 0; i < count; ++i) {
        for (UINT j = 0; j < 4; ++j) std::cout << values[4 * i + j] << ' ';
        std::cout << '\n';
    }
    context->Unmap(staging, 0);
    context->ClearState();
    lutView->Release(); lut->Release();
    staging->Release(); uav->Release(); output->Release(); sampler->Release();
    for (UINT eye = 0; !furnace && eye < 2; ++eye) {
        views[eye]->Release();
        textures[eye]->Release();
    }
    reflection->Release(); shader->Release(); context->Release(); device->Release();
}
