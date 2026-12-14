// Draw the shipped vertex/pixel programs on D3D11 WARP. Reflection supplies
// each program's actual Unity buffer layout and optimized resource slots.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <initguid.h>
#include <d3d11.h>
#include <d3d11shader.h>
#include <d3dcompiler.h>
#include <array>
#include <cmath>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

using Pixel = std::array<float, 4>;
using BufferValues = std::map<std::string, std::vector<float>>;
using Maps = std::map<std::string, Pixel>;

static void require(bool result, const char* what)
{
    if (!result) throw std::runtime_error(what);
}

static void check(HRESULT hr, const char* what)
{
    if (FAILED(hr)) {
        std::cerr << what << ": 0x" << std::hex << static_cast<unsigned>(hr) << '\n';
        throw std::runtime_error(what);
    }
}

template<class T> struct Ref {
    T* p = nullptr;
    Ref() = default;
    Ref(const Ref&) = delete;
    Ref& operator=(const Ref&) = delete;
    ~Ref() { if (p) p->Release(); }
    T* operator->() const { return p; }
};

static std::vector<char> bytecode(const char* name)
{
    std::ifstream file(name, std::ios::binary);
    std::vector<char> bytes(std::istreambuf_iterator<char>(file), {});
    require(!bytes.empty(), name);
    return bytes;
}

struct Vertex {
    float position[4], normal[3], tangent[4], uv[2], uv1[2], uv2[2], uv3[2], color[4];
};

struct Warp {
    Ref<ID3D11Device> d;
    Ref<ID3D11DeviceContext> ctx;
    Ref<ID3D11Texture2D> target, readback;
    Ref<ID3D11RenderTargetView> rtv;
    Ref<ID3D11SamplerState> sampler;
    Ref<ID3D11RasterizerState> raster;

    Warp()
    {
        check(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
            &d.p, nullptr, &ctx.p), "D3D11CreateDevice/WARP");
        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = desc.Height = 4;
        desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
        desc.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        check(d->CreateTexture2D(&desc, nullptr, &target.p), "target");
        check(d->CreateRenderTargetView(target.p, nullptr, &rtv.p), "rtv");
        desc.BindFlags = 0;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        check(d->CreateTexture2D(&desc, nullptr, &readback.p), "readback");
        D3D11_SAMPLER_DESC sam{};
        sam.Filter = D3D11_FILTER_MIN_MAG_MIP_POINT;
        sam.AddressU = sam.AddressV = sam.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        sam.ComparisonFunc = D3D11_COMPARISON_NEVER;
        sam.MaxLOD = D3D11_FLOAT32_MAX;
        check(d->CreateSamplerState(&sam, &sampler.p), "sampler");
        D3D11_RASTERIZER_DESC rs{};
        rs.FillMode = D3D11_FILL_SOLID;
        rs.CullMode = D3D11_CULL_NONE;
        rs.DepthClipEnable = TRUE;
        check(d->CreateRasterizerState(&rs, &raster.p), "raster");
    }

    void bind(ID3D11ShaderReflection* reflect, const BufferValues& values, const Maps& maps, bool vertex)
    {
        D3D11_SHADER_DESC shader{};
        check(reflect->GetDesc(&shader), "shader reflection");
        for (UINT i = 0; i < shader.BoundResources; ++i) {
            D3D11_SHADER_INPUT_BIND_DESC res{};
            check(reflect->GetResourceBindingDesc(i, &res), "resource reflection");
            if (res.Type == D3D_SIT_CBUFFER) {
                auto* cb = reflect->GetConstantBufferByName(res.Name);
                D3D11_SHADER_BUFFER_DESC cbDesc{};
                check(cb->GetDesc(&cbDesc), res.Name);
                std::vector<unsigned char> bytes(cbDesc.Size);
                for (UINT j = 0; j < cbDesc.Variables; ++j) {
                    D3D11_SHADER_VARIABLE_DESC var{};
                    auto* variable = cb->GetVariableByIndex(j);
                    check(variable->GetDesc(&var), "constant reflection");
                    const auto pos = values.find(var.Name);
                    if (pos == values.end()) continue;
                    D3D11_SHADER_TYPE_DESC typ{};
                    check(variable->GetType()->GetDesc(&typ), "constant type");
                    size_t count = pos->second.size() * sizeof(float);
                    require(count <= var.Size, var.Name);
                    if (typ.Type == D3D_SVT_BOOL || typ.Type == D3D_SVT_UINT || typ.Type == D3D_SVT_INT) {
                        for (size_t n = 0; n < pos->second.size(); ++n) {
                            const auto integer = static_cast<UINT>(pos->second[n]);
                            std::memcpy(bytes.data() + var.StartOffset + n * 4, &integer, 4);
                        }
                    } else std::memcpy(bytes.data() + var.StartOffset, pos->second.data(), count);
                }
                D3D11_BUFFER_DESC desc{};
                desc.ByteWidth = cbDesc.Size;
                desc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
                D3D11_SUBRESOURCE_DATA data{bytes.data(), 0, 0};
                Ref<ID3D11Buffer> buffer;
                check(d->CreateBuffer(&desc, &data, &buffer.p), res.Name);
                if (vertex) ctx->VSSetConstantBuffers(res.BindPoint, 1, &buffer.p);
                else ctx->PSSetConstantBuffers(res.BindPoint, 1, &buffer.p);
            } else if (res.Type == D3D_SIT_SAMPLER) {
                if (vertex) ctx->VSSetSamplers(res.BindPoint, 1, &sampler.p);
                else ctx->PSSetSamplers(res.BindPoint, 1, &sampler.p);
            } else if (res.Type == D3D_SIT_TEXTURE && res.Dimension == D3D_SRV_DIMENSION_TEXTURE2D) {
                const auto texel = maps.find(res.Name);
                Pixel pixel = texel == maps.end() ? Pixel{1,1,1,1} : texel->second;
                D3D11_TEXTURE2D_DESC desc{};
                desc.Width = desc.Height = desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
                desc.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
                desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
                Ref<ID3D11Texture2D> tex;
                Ref<ID3D11ShaderResourceView> srv;
                D3D11_SUBRESOURCE_DATA data{pixel.data(), sizeof(Pixel), 0};
                check(d->CreateTexture2D(&desc, &data, &tex.p), res.Name);
                check(d->CreateShaderResourceView(tex.p, nullptr, &srv.p), res.Name);
                if (vertex) ctx->VSSetShaderResources(res.BindPoint, 1, &srv.p);
                else ctx->PSSetShaderResources(res.BindPoint, 1, &srv.p);
            }
        }
    }

    Pixel draw(const std::vector<char>& vs, const std::vector<char>& ps, const BufferValues& values,
               const Maps& maps, bool reverse = false)
    {
        ctx->ClearState();
        Ref<ID3D11ShaderReflection> reflVS, reflPS;
        for (auto pair : {std::pair{&vs, &reflVS.p}, std::pair{&ps, &reflPS.p}})
            check(D3DReflect(pair.first->data(), pair.first->size(), IID_ID3D11ShaderReflection,
                reinterpret_cast<void**>(pair.second)), "D3DReflect");
        Ref<ID3D11VertexShader> vert;
        Ref<ID3D11PixelShader> frag;
        check(d->CreateVertexShader(vs.data(), vs.size(), nullptr, &vert.p), "vertex shader");
        check(d->CreatePixelShader(ps.data(), ps.size(), nullptr, &frag.p), "pixel shader");
        const D3D11_INPUT_ELEMENT_DESC available[] = {
            {"POSITION",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,offsetof(Vertex,position),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"NORMAL",0,DXGI_FORMAT_R32G32B32_FLOAT,0,offsetof(Vertex,normal),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"TANGENT",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,offsetof(Vertex,tangent),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"TEXCOORD",0,DXGI_FORMAT_R32G32_FLOAT,0,offsetof(Vertex,uv),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"TEXCOORD",1,DXGI_FORMAT_R32G32_FLOAT,0,offsetof(Vertex,uv1),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"TEXCOORD",2,DXGI_FORMAT_R32G32_FLOAT,0,offsetof(Vertex,uv2),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"TEXCOORD",3,DXGI_FORMAT_R32G32_FLOAT,0,offsetof(Vertex,uv3),D3D11_INPUT_PER_VERTEX_DATA,0},
            {"COLOR",0,DXGI_FORMAT_R32G32B32A32_FLOAT,0,offsetof(Vertex,color),D3D11_INPUT_PER_VERTEX_DATA,0},
        };
        std::vector<D3D11_INPUT_ELEMENT_DESC> input;
        D3D11_SHADER_DESC shader{};
        check(reflVS->GetDesc(&shader), "VS reflection");
        for (UINT i = 0; i < shader.InputParameters; ++i) {
            D3D11_SIGNATURE_PARAMETER_DESC param{};
            check(reflVS->GetInputParameterDesc(i, &param), "VS input");
            for (auto candidate : available) {
                if (std::strcmp(param.SemanticName, candidate.SemanticName) == 0 &&
                    param.SemanticIndex == candidate.SemanticIndex) input.push_back(candidate);
            }
        }
        Ref<ID3D11InputLayout> layout;
        check(d->CreateInputLayout(input.data(), static_cast<UINT>(input.size()), vs.data(), vs.size(), &layout.p), "input layout");
        std::array<Vertex, 3> vertices{};
        const float positions[3][2]{{-1,-1},{-1,3},{3,-1}};
        for (size_t i = 0; i < vertices.size(); ++i) {
            auto& v = vertices[i];
            v.position[0] = positions[i][0]; v.position[1] = positions[i][1];
            v.position[2] = .5f; v.position[3] = 1.0f;
            v.normal[2] = v.tangent[0] = v.tangent[3] = 1.0f;
            v.uv[0] = positions[i][0] * .25f + .5f;
            v.uv[1] = positions[i][1] * .25f + .5f;
            v.color[1] = 1.0f;
        }
        if (reverse) std::swap(vertices[1], vertices[2]);
        D3D11_BUFFER_DESC vb{};
        vb.ByteWidth = sizeof(vertices);
        vb.BindFlags = D3D11_BIND_VERTEX_BUFFER;
        D3D11_SUBRESOURCE_DATA data{vertices.data(), 0, 0};
        Ref<ID3D11Buffer> verts;
        check(d->CreateBuffer(&vb, &data, &verts.p), "vertex buffer");
        UINT stride = sizeof(Vertex), offset = 0;
        ctx->IASetVertexBuffers(0, 1, &verts.p, &stride, &offset);
        ctx->IASetInputLayout(layout.p);
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vert.p, nullptr, 0);
        ctx->PSSetShader(frag.p, nullptr, 0);
        bind(reflVS.p, values, maps, true);
        bind(reflPS.p, values, maps, false);
        ctx->RSSetState(raster.p);
        D3D11_VIEWPORT viewport{0,0,4,4,0,1};
        ctx->RSSetViewports(1, &viewport);
        ctx->OMSetRenderTargets(1, &rtv.p, nullptr);
        const float clear[4] = {-42,-42,-42,-42};
        ctx->ClearRenderTargetView(rtv.p, clear);
        ctx->Draw(3, 0);
        ctx->OMSetRenderTargets(0, nullptr, nullptr);
        ctx->CopyResource(readback.p, target.p);
        D3D11_MAPPED_SUBRESOURCE mapped{};
        check(ctx->Map(readback.p, 0, D3D11_MAP_READ, 0, &mapped), "readback map");
        Pixel result{};
        std::memcpy(result.data(), static_cast<const unsigned char*>(mapped.pData) + mapped.RowPitch + sizeof(Pixel), sizeof(Pixel));
        ctx->Unmap(readback.p, 0);
        for (float value : result) require(std::isfinite(value), "non-finite pixel");
        return result;
    }
};

static void show(const std::string& name, const Pixel& pixel)
{
    std::cout << name;
    for (float x : pixel) std::cout << ' ' << x;
    std::cout << '\n';
}

int main(int argc, char** argv)
try {
    if (argc != 12) return 2;
    const auto layers = bytecode(argv[11]);
    const auto vs = bytecode(argv[1]), add = bytecode(argv[2]), probe = bytecode(argv[3]);
    const auto metaVS = bytecode(argv[4]), metaPS = bytecode(argv[5]), solid = bytecode(argv[6]);
    const auto terrainVS = bytecode(argv[7]), terrainPS = bytecode(argv[8]);
    const auto baseVS = bytecode(argv[9]), basePS = bytecode(argv[10]);
    Warp warp;
    std::cout << std::setprecision(9);
    const std::vector<float> identity{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
    BufferValues v{{"unity_ObjectToWorld",identity}, {"unity_WorldToObject",identity}, {"unity_MatrixVP",identity},
        {"unity_WorldTransformParams",{0,0,0,1}}, {"_WorldSpaceCameraPos",{0,0,4}},
        {"_WorldSpaceLightPos0",{0,0,1,0}}, {"_LightColor0",{1,1,1,1}}, {"_ScreenParams",{4,4,1.25f,1.25f}},
        {"_BaseColorMap_ST",{1,1,0,0}}, {"_BaseColor",{.5f,.4f,.3f,.2f}}, {"_BaseWeight",{1}},
        {"_SpecularColor",{1,1,1,1}}, {"_SpecularWeight",{1}}, {"_SpecularRoughness",{.3f}},
        {"_SpecularIOR",{1.5f}}, {"_CoatColor",{.55f,.7f,.8f,1}}, {"_CoatIOR",{1.5f}}, {"_CoatRoughness",{.25f}},
        {"_CoatDarkening",{.1f}}, {"_BumpScale",{1}}, {"_EmissionColor",{1,.4f,.2f,1}},
        {"_OcclusionStrength",{1}}, {"_CullMode",{0}}, {"_Cutoff",{.2f}}, {"_AlphaToMask",{1}}, {"_ORMChannelPreset",{0}},
        {"_AOChannel",{3}}, {"_RoughnessChannel",{0}}, {"_MetallicChannel",{1}}, {"_EmissionMaskChannel",{2}},
        {"_DetailMaskChannel",{1}}, {"_RoughnessInvert",{1}}, {"_Porosity",{.8f}},
        {"unity_MetaFragmentControl",{1,0,0,0}}, {"unity_OneOverOutputBoost",{1}}, {"unity_MaxOutputValue",{100}},
        {"unity_UseLinearSpace",{1}}, {"_TerrainLayerScale",{1,1,1,1}}, {"_TerrainBlendWidth",{.25f}},
        {"_TerrainSlopeStart",{0}}, {"_TerrainSlopeEnd",{1}}, {"_TerrainHeightStart",{0}}, {"_TerrainHeightEnd",{1}}};
    Maps maps{{"_ORMMap",{.1f,.3f,.6f,.8f}}, {"_LUT_NaOpenPBR_GGX_MS",{.6f,.04f,.7f,.8f}},
        {"_LUT_NaOpenPBR_Fuzz_LTC",{1,0,0,.1f}}, {"_BumpMap",{.5f,.5f,.5f,1}},
        {"_ParallaxMap",{0,.5f,0,1}}, {"_TerrainSplatMap",{1,0,0,0}}};
    auto baseline = warp.draw(vs, add, v, maps);
    require(baseline[0] > 0, "ForwardAdd must have nonzero realtime light");
    v["_EmissionLuminance"] = {100};
    auto lit = warp.draw(vs, add, v, maps);
    require(std::memcmp(baseline.data(), lit.data(), sizeof(Pixel)) == 0, "ForwardAdd emission leak");
    show("add-emission-0", baseline);
    show("add-emission-100", lit);
    v["_WorldSpaceCameraPos"] = {0,0,-3};
    v["_WorldSpaceLightPos0"] = {0,0,-1,0};
    auto back = warp.draw(vs, add, v, maps, true);
    require(std::fabs(back[0] - baseline[0]) < 1e-5f, "real reverse-facing draw is dark");
    show("add-back", back);
    v["_WorldSpaceCameraPos"] = {0,0,4};
    v["_WorldSpaceLightPos0"] = {0,0,1,0};
    show("normal-front", warp.draw(vs, probe, v, maps));
    show("normal-back", warp.draw(vs, probe, v, maps, true));
    for (int mode = 0; mode < 4; ++mode) {
        v["_BlendMode"] = {static_cast<float>(mode)};
        show("blend-" + std::to_string(mode), warp.draw(vs, add, v, maps));
        show("reference-blend-" + std::to_string(mode), warp.draw(vs, solid, v, maps));
    }
    for (int mode : {2, 3}) {
        v["_BlendMode"] = {static_cast<float>(mode)};
        v["_EmissionLuminance"] = {0};
        show("base-dark-" + std::to_string(mode), warp.draw(baseVS, basePS, v, maps));
        v["_EmissionLuminance"] = {2};
        show("base-emission-" + std::to_string(mode), warp.draw(baseVS, basePS, v, maps));
    }
    v["_BlendMode"] = {0};
    for (int preset = 0; preset < 4; ++preset) {
        v["_ORMChannelPreset"] = {static_cast<float>(preset)};
        v["_TestMode"] = {1};
        show("orm-" + std::to_string(preset), warp.draw(vs, probe, v, maps));
        v["_TestMode"] = {2};
        show("detail-mask-" + std::to_string(preset), warp.draw(vs, probe, v, maps));
    }
    v["_TestMode"] = {3};
    show("grazing", warp.draw(vs, probe, v, maps));
    v["_TestMode"] = {6};
    show("grazing-zero-height", warp.draw(vs, probe, v, maps));
    v["_TestMode"] = {4};
    v["_CoatWeight"] = {.2f};
    v["_WetnessAmount"] = {.5f};
    show("wetness", warp.draw(vs, probe, v, maps));
    v["_TestMode"] = {5};
    show("wetness-darkening", warp.draw(vs, probe, v, maps));
    auto layerValues = v;
    layerValues["_CoatWeight"] = {1};
    layerValues["_CoatAnisotropy"] = {.7f};
    layerValues["_AnisotropyRotation"] = {.25f};
    layerValues["_SpecularAnisotropy"] = {.75f};
    auto layerMaps = maps;
    layerMaps["_AnisotropyMap"] = {128.f/255,128.f/255,1,1};
    int mode = 9;
    for (auto name : {"water-only", "water-color", "neutral-map", "glass-coverage", "shared-edge", "upper-detail"}) {
        layerValues["_TestMode"] = {static_cast<float>(mode++)};
        show(name, warp.draw(vs, layers, layerValues, layerMaps));
    }
    layerMaps["_AnisotropyMap"] = {1,1,1,1};
    layerValues["_TestMode"] = {11};
    show("white-map", warp.draw(vs, layers, layerValues, layerMaps));
    v["_TestMode"] = {7};
    show("curvature-20cm-diameter", warp.draw(vs, probe, v, maps));
    v["_TestMode"] = {8};
    show("curvature-after-scale", warp.draw(vs, probe, v, maps));
    v["_WetnessAmount"] = {0};
    v["_CoatWeight"] = {0};
    v["_EmissionLuminance"] = {2};
    show("meta-base", warp.draw(metaVS, metaPS, v, maps));
    v["_CoatWeight"] = {1};
    v["_CoatDarkening"] = {0};
    show("meta-coated-no-darkening", warp.draw(metaVS, metaPS, v, maps));
    v["unity_MetaFragmentControl"] = {0,1,0,0};
    show("meta-emission-coated-no-darkening", warp.draw(metaVS, metaPS, v, maps));
    v["unity_MetaFragmentControl"] = {1,0,0,0};
    v["_CoatDarkening"] = {1};
    show("meta-coated", warp.draw(metaVS, metaPS, v, maps));
    v["unity_MetaFragmentControl"] = {0,1,0,0};
    show("meta-emission-coated", warp.draw(metaVS, metaPS, v, maps));
    v["_CoatWeight"] = {0};
    show("meta-emission-base", warp.draw(metaVS, metaPS, v, maps));
    v["_TestMode"] = {0};
    show("terrain-splat", warp.draw(terrainVS, terrainPS, v, maps));
    v["_TerrainBlendSource"] = {1};
    show("terrain-color", warp.draw(terrainVS, terrainPS, v, maps));
    v["bakeryLightmapMode"] = {1};
    show("terrain-color-bakery", warp.draw(terrainVS, terrainPS, v, maps));
    v["_TerrainBlendSource"] = {2};
    show("terrain-height-slope", warp.draw(terrainVS, terrainPS, v, maps));
    v["_TestMode"] = {15};
    v["_TerrainBlendSource"] = {0};
    maps["_TerrainSplatMap"] = {.25f,.75f,0,0};
    maps["_TerrainAlbedo0"] = {1,0,0,.2f};
    maps["_TerrainAlbedo1"] = {0,1,0,.8f};
    maps["_TerrainORMH0"] = {0,0,0,0};
    maps["_TerrainORMH1"] = {0,0,0,1};
    show("terrain-coverage", warp.draw(terrainVS, terrainPS, v, maps));
    return 0;
} catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
}
