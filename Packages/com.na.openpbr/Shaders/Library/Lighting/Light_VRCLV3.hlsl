#ifndef NA_LIGHT_VRCLV3_INCLUDED
#define NA_LIGHT_VRCLV3_INCLUDED

#include "Light_BakedAndBakery.hlsl"
#include "../Core/OpenPBR_ExternalPackages.hlsl"

struct NaVRCLVResult
{
    float3 diffuseIrradiance;
    float3 backDiffuseIrradiance;
    bool hasBackDiffuseIrradiance;
    float3 specularRadiance;
};

float NaVRCLVSpreadDeltaSq(float baseAlpha, float lightSpreadSq, float LoV)
{
    float alphaSq = Sq(baseAlpha);
    float spread = max(0.0, lightSpreadSq);
    float denominator = max(2.0 + 2.0 * LoV, 1e-4);
    // Algebraic form of effectiveAlphaSq - alphaSq avoids cancellation at small spreads.
    return max(0.0, spread * (1.0 - alphaSq) / (denominator + spread));
}

// The package check must enclose the keyword branch for Unity's import preprocessor.
#if NA_HAS_VRCLV_PACKAGE
#if defined(_VRCLV)
#define NA_VRCLV_ACTIVE 1
// The upstream callback ABI has no user data. These static values are local to
// the shader invocation and are set immediately before each synchronous query.
static NaVRCLVSpecularContext naVRCLVActiveContext;
static float naVRCLVMaxSmoothness;

float3 LV_SpecularBRDFDirection_Custom(float3 f0, float roughness, float roughnessSq, float NoV,
                                       float3 worldNormal, float3 viewDir, float3 l0,
                                       float3 lightDirNormal, float lightSpreadSq)
{
    // l0 already includes EVSM shadow and uses the Unity direct-light scale.
    NaDirectLight light = MakeNaDerivedLight(lightDirNormal, l0, 1.0);
    light.lightSpreadSq = NaVRCLVSpreadDeltaSq(naVRCLVActiveContext.bsdf.coatBaseConvolvedAlpha,
                                               lightSpreadSq, dot(light.direction, viewDir));
    // The BSDF clips center NoL per layer and broadens D/V/MS. Official VRCLV
    // shifts NoL by light radius at the horizon and broadens only D.
    return EvaluateOpenPBR_DirectSpecularOnly(naVRCLVActiveContext.surface, naVRCLVActiveContext.geometry,
                                               naVRCLVActiveContext.bsdf, light);
}

float3 LV_SpecularBRDFSH_Custom(float3 f0, float smoothness, float3 worldNormal, float3 viewDir,
                                float3 L0, float3 L1r, float3 L1g, float3 L1b)
{
    NaDirectLight light = MakeNaSHDerivedLight(L0, L1r, L1g, L1b);
    return EvaluateNaDerivedLightmapSpecular(naVRCLVActiveContext.surface, naVRCLVActiveContext.geometry,
                                             naVRCLVActiveContext.bsdf, light, naVRCLVMaxSmoothness);
}

#define LV_CUSTOM_SPECULAR_BRDF
#define LV_CUSTOM_SH_SPECULAR_BRDF
#include "Packages/red.sim.lightvolumes/Shaders/LightVolumes.cginc"
#undef LV_CUSTOM_SH_SPECULAR_BRDF
#undef LV_CUSTOM_SPECULAR_BRDF

bool NaVRCLVWorldAvailable()
{
#if defined(VRCLV_MIN_SUPPORTED_VERSION)
    return _UdonLightVolumeEnabled > 0.5 && _UdonLightVolumeVersion >= VRCLV_MIN_SUPPORTED_VERSION;
#else
    return _UdonLightVolumeEnabled > 0.5;
#endif
}

NaVRCLVResult SampleNaVRCLV(bool additive, NaGeometryContext g, NaVRCLVSpecularContext context,
                          float surfaceBias, float maxSmoothness)
{
    NaVRCLVResult result = (NaVRCLVResult)0;
    float3 L0, L1r, L1g, L1b;
    float3 offset = g.normalWS * surfaceBias;
    float metalness = saturate(context.surface.baseMetalness);
    float3 f0 = lerp(context.bsdf.dielectricF0, context.bsdf.metalF0, metalness);
    float smoothness = 1.0 - context.bsdf.basePerceptualRoughness;
    context.geometry = g;
    naVRCLVActiveContext = context;
    naVRCLVMaxSmoothness = maxSmoothness;
#if defined(VRCLV_VERSION) && VRCLV_VERSION >= 3
    if (additive)
        LightVolumeAdditiveSHSpecular(g.positionWS, L0, L1r, L1g, L1b, result.specularRadiance,
                                      f0, smoothness, g.normalWS, g.viewDirWS, offset, 3.0);
    else
        LightVolumeSHSpecular(g.positionWS, L0, L1r, L1g, L1b, result.specularRadiance,
                              f0, smoothness, g.normalWS, g.viewDirWS, offset, 3.0);
#else
    if (additive)
        LightVolumeAdditiveSH(g.positionWS, L0, L1r, L1g, L1b, offset);
    else
        LightVolumeSH(g.positionWS, L0, L1r, L1g, L1b, offset);
    result.specularRadiance = LV_SpecularBRDFSH_Custom(f0, smoothness, g.normalWS, g.viewDirWS,
                                                       L0, L1r, L1g, L1b);
#endif
    result.diffuseIrradiance = EvaluateNaSH_ZH3_L1(g.normalWS, L0, L1r, L1g, L1b);
    // Reconstruct the opposite normal from the same spatial SH sample. V3's
    // directional shaping of analytic lights is already baked into these coefficients.
    result.backDiffuseIrradiance = EvaluateNaSH_ZH3_L1(-g.normalWS, L0, L1r, L1g, L1b);
    result.hasBackDiffuseIrradiance = true;
    return result;
}
#endif
#endif

#if !defined(NA_VRCLV_ACTIVE)
bool NaVRCLVWorldAvailable() { return false; }

NaVRCLVResult SampleNaVRCLV(bool additive, NaGeometryContext g, NaVRCLVSpecularContext context,
                          float surfaceBias, float maxSmoothness)
{
    return (NaVRCLVResult)0;
}
#endif

NaVRCLVResult EvaluateNaVRCLV_Dynamic(NaGeometryContext g, NaRenderLightingOptions options,
                                     NaVRCLVSpecularContext context, float maxSmoothness)
{
    NaVRCLVResult result = (NaVRCLVResult)0;
#if defined(NA_VRCLV_ACTIVE)
    if (NaVRCLVWorldAvailable())
        result = SampleNaVRCLV(false, g, context, options.vrclvSurfaceBias, maxSmoothness);
    else
#endif
    {
        SampleNaUnityLightProbes(g.normalWS, g.positionWS, result.diffuseIrradiance, result.backDiffuseIrradiance);
        result.hasBackDiffuseIrradiance = true;
    }
    return result;
}

NaVRCLVResult EvaluateNaVRCLV_Additive(NaGeometryContext g, NaRenderLightingOptions options,
                                      NaVRCLVSpecularContext context, float maxSmoothness)
{
    NaVRCLVResult result = (NaVRCLVResult)0;
#if defined(NA_VRCLV_ACTIVE)
    if (NaVRCLVWorldAvailable())
        result = SampleNaVRCLV(true, g, context, options.vrclvSurfaceBias, maxSmoothness);
#endif
    return result;
}

#endif
