#ifndef VRC_LIGHT_VOLUMES_INCLUDED
#define VRC_LIGHT_VOLUMES_INCLUDED

// Public ABI and accumulation order from REDSIM 3b7308f. Synthetic inputs
// stand in for the volume textures, clustered light lists and EVSM filtering.
#ifndef VRCLV_VERSION
#define VRCLV_VERSION 3
#endif
#if defined(NA_NUMERIC_CASES)
static const float _UdonLightVolumeEnabled = 1.0;
static const int _UdonLightVolumeVersion = 3;
#else
float _UdonLightVolumeEnabled;
int _UdonLightVolumeVersion;
#endif

#if VRCLV_VERSION >= 3
#define VRCLV_MIN_SUPPORTED_VERSION 2
#endif

bool MockLVWorldAvailable()
{
#if VRCLV_VERSION >= 3
    return _UdonLightVolumeEnabled != 0.0 && _UdonLightVolumeVersion >= VRCLV_MIN_SUPPORTED_VERSION;
#else
    return _UdonLightVolumeEnabled != 0.0;
#endif
}

void MockLVSampleVolumes(float3 p, bool additive, out float3 L0, out float3 r, out float3 g, out float3 b)
{
    L0 = (0.2 + 0.1 * saturate(p.x)) * float3(1.0, 0.5, 0.25);
    if (!additive)
        L0 += float3(0.1, 0.2, 0.3);
    float3 axis = float3(0.0, 0.15, 0.35);
    r = axis * L0.r;
    g = axis * L0.g;
    b = axis * L0.b;
}

void MockLVPoint(uint index, float3 worldPos, float3 normal, float pointLightShading,
                 out float3 l0, out float3 l1, out float3 lightDir, out float spread)
{
    float3 position = index == 0u ? float3(1.0, 2.0, 3.0) : float3(-1.0, 3.0, 2.0);
    lightDir = SafeNormalize(position - worldPos, float3(0.0, 0.0, 1.0));
    spread = index == 0u ? 0.04 : 0.2;
    float3 irradiance = index == 0u ? float3(0.1, 0.2, 0.3) : float3(0.4, 0.2, 0.1);
    float shadow = index == 0u ? 0.75 : 0.4;
    l0 = irradiance * shadow;
    l1 = lightDir * lerp(0.5, 0.8, saturate(dot(normal, lightDir) * pointLightShading));
}

void MockLVSampleSH(float3 p, bool additive, out float3 L0, out float3 r, out float3 g, out float3 b,
                    float3 offset, float3 normal, float pointLightShading)
{
    L0 = 0.0; r = 0.0; g = 0.0; b = 0.0;
    if (!MockLVWorldAvailable())
    {
        if (!additive)
        {
            L0 = float3(unity_SHAr.w, unity_SHAg.w, unity_SHAb.w);
            r = unity_SHAr.xyz; g = unity_SHAg.xyz; b = unity_SHAb.xyz;
        }
        return;
    }
    MockLVSampleVolumes(p + offset, additive, L0, r, g, b);
    [unroll] for (uint i = 0u; i < 2u; ++i)
    {
        float3 l0, l1, lightDir;
        float spread;
        MockLVPoint(i, p, normal, pointLightShading, l0, l1, lightDir, spread);
        L0 += l0; r += l1 * l0.r; g += l1 * l0.g; b += l1 * l0.b;
    }
}

void LightVolumeSH(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b, float3 offset = 0.0)
{
    MockLVSampleSH(p, false, L0, r, g, b, offset, 0.0.xxx, 0.0);
}

void LightVolumeAdditiveSH(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b, float3 offset = 0.0)
{
    MockLVSampleSH(p, true, L0, r, g, b, offset, 0.0.xxx, 0.0);
}

#if VRCLV_VERSION >= 3
void LightVolumeSH(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b,
                   float3 offset, float3 normal, float pointLightShading = 3.0)
{
    MockLVSampleSH(p, false, L0, r, g, b, offset, normal, pointLightShading);
}

void LightVolumeAdditiveSH(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b,
                           float3 offset, float3 normal, float pointLightShading = 3.0)
{
    MockLVSampleSH(p, true, L0, r, g, b, offset, normal, pointLightShading);
}

void MockLVSampleSHSpecular(float3 p, bool additive, out float3 L0, out float3 r, out float3 g, out float3 b,
                            out float3 spec, float3 f0, float smoothness, float3 normal, float3 view,
                            float3 offset, float pointLightShading)
{
    L0 = 0.0; r = 0.0; g = 0.0; b = 0.0; spec = 0.0;
    bool active = MockLVWorldAvailable();
    if (active)
        MockLVSampleVolumes(p + offset, additive, L0, r, g, b);
    else if (!additive)
    {
        L0 = float3(unity_SHAr.w, unity_SHAg.w, unity_SHAb.w);
        r = unity_SHAr.xyz; g = unity_SHAg.xyz; b = unity_SHAb.xyz;
    }
    if (active || !additive)
        spec = LV_SpecularBRDFSH_Custom(f0, smoothness, normal, view, L0, r, g, b);
    if (!active)
        return;

    float roughness = Sq(max(0.089, 1.0 - smoothness));
    [unroll] for (uint i = 0u; i < 2u; ++i)
    {
        float3 l0, l1, lightDir;
        float spread;
        MockLVPoint(i, p, normal, pointLightShading, l0, l1, lightDir, spread);
        if (any(l0))
        {
            L0 += l0; r += l1 * l0.r; g += l1 * l0.g; b += l1 * l0.b;
            spec += LV_SpecularBRDFDirection_Custom(f0, roughness, Sq(roughness), max(1e-4, dot(normal, view)),
                                                    normal, view, l0, lightDir, spread);
        }
    }
}

void LightVolumeSHSpecular(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b, out float3 spec,
                           float3 f0, float smoothness, float3 normal, float3 view,
                           float3 offset = 0.0, float pointLightShading = 3.0)
{
    MockLVSampleSHSpecular(p, false, L0, r, g, b, spec, f0, smoothness, normal, view, offset, pointLightShading);
}

void LightVolumeAdditiveSHSpecular(float3 p, out float3 L0, out float3 r, out float3 g, out float3 b, out float3 spec,
                                   float3 f0, float smoothness, float3 normal, float3 view,
                                   float3 offset = 0.0, float pointLightShading = 3.0)
{
    MockLVSampleSHSpecular(p, true, L0, r, g, b, spec, f0, smoothness, normal, view, offset, pointLightShading);
}
#endif

#endif
