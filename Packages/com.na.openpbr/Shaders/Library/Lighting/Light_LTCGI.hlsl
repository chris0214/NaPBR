#ifndef NA_LIGHT_LTCGI_INCLUDED
#define NA_LIGHT_LTCGI_INCLUDED

#include "../BSDF/OpenPBR_Evaluate.hlsl"
#include "../Core/OpenPBR_ExternalPackages.hlsl"

struct NaLTCGIResult
{
    float3 diffuseIrradiance;
    float3 baseSpecularRadiance;
    float3 coatSpecularRadiance;
    float3 baseSpecIntensity;
};

float3 NaLTCGISafeView(float3 normalWS, float3 viewDirWS)
{
    float3 tangentView = viewDirWS - normalWS * dot(viewDirWS, normalWS);
    if (dot(tangentView, tangentView) >= 1e-8)
        return viewDirWS;
    // The upstream LTC basis normalizes the projected view without a zero guard.
    return SafeNormalize(viewDirWS + 1e-3 * GetOrthonormalTangent(normalWS), normalWS);
}

// Keep both upstream includes behind the static package check at import.
#if NA_HAS_LTCGI_PACKAGE
#if defined(_LTCGI)
#define NA_LTCGI_ACTIVE 1
#include "Packages/at.pimaker.ltcgi/Shaders/LTCGI_structs.cginc"

struct NaLTCGIAccumulator
{
    float3 diffuse;
    float3 specular;
    float3 specularIntensity;
};

void NaLTCGIDiffuseCallback(inout NaLTCGIAccumulator acc, in ltcgi_output output)
{
    acc.diffuse += output.intensity * output.color;
}

void NaLTCGISpecularCallback(inout NaLTCGIAccumulator acc, in ltcgi_output output)
{
    acc.specular += output.intensity * output.color;
    acc.specularIntensity += output.intensity;
}

#define LTCGI_V2_CUSTOM_INPUT NaLTCGIAccumulator
#define LTCGI_V2_DIFFUSE_CALLBACK NaLTCGIDiffuseCallback
#define LTCGI_V2_SPECULAR_CALLBACK NaLTCGISpecularCallback
#include "Packages/at.pimaker.ltcgi/Shaders/LTCGI.cginc"
#undef LTCGI_V2_SPECULAR_CALLBACK
#undef LTCGI_V2_DIFFUSE_CALLBACK
#undef LTCGI_V2_CUSTOM_INPUT
#endif
#endif

// lightmapUV is the raw mesh UV1, without unity_LightmapST.
NaLTCGIResult EvaluateNaLTCGI(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf,
                             float2 lightmapUV, bool enableCoatQuery)
{
    NaLTCGIResult result = (NaLTCGIResult)0;
#if defined(NA_LTCGI_ACTIVE)
    NaLTCGIAccumulator baseAcc = (NaLTCGIAccumulator)0;
    LTCGI_Contribution(baseAcc, g.positionWS, g.normalWS, NaLTCGISafeView(g.normalWS, g.viewDirWS),
                       bsdf.basePerceptualRoughness, lightmapUV);
    result.diffuseIrradiance = baseAcc.diffuse;
    result.baseSpecularRadiance = baseAcc.specular;
    result.baseSpecIntensity = baseAcc.specularIntensity;

    #if NA_HAS_COAT
    if (enableCoatQuery && NaCoatWeight(s) > 0.0)
    {
        NaLTCGIAccumulator coatAcc = (NaLTCGIAccumulator)0;
        LTCGI_Contribution(coatAcc, g.positionWS, g.coatNormalWS,
                           NaLTCGISafeView(g.coatNormalWS, g.viewDirWS),
                           bsdf.coatPerceptualRoughness, lightmapUV);
        result.coatSpecularRadiance = coatAcc.specular;
    }
    #endif
#endif
    return result;
}

float3 NaLTCGISpecularWeight(float3 reflectance, float E_ss)
{
    // The upstream LUT2 already multiplied the single-scatter amplitude into intensity.
    return reflectance / max(1e-4, E_ss);
}

NaShadingResult ComposeNaLTCGIShading(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf,
                                     NaLTCGIResult ltcgi, float diffuseAO, float3 baseSpecAO, float coatSpecAO)
{
    NaShadingResult result = (NaShadingResult)0;
    float metalness = saturate(s.baseMetalness);
    float3 E_diel = NaDielectricDirectional(s, bsdf, bsdf.baseGGX, g.NoV);
    float3 E_metal = NaMetalDirectional(bsdf, g.NoV);
    float3 diffuseAlbedo = bsdf.baseDiffuseEffectiveAlbedo;
#if NA_HAS_SSS
    diffuseAlbedo = lerp(diffuseAlbedo, NaSubsurfaceAlbedo(bsdf), bsdf.subsurfaceWeight);
#endif
    result.diffuse = ltcgi.diffuseIrradiance * diffuseAlbedo * (1.0 - NaTransmissionWeight(bsdf))
                   * (1.0 - metalness) * (1.0 - E_diel) * saturate(diffuseAO);
    result.specular = ltcgi.baseSpecularRadiance * saturate(baseSpecAO)
                    * NaLTCGISpecularWeight(lerp(E_diel, E_metal, metalness), bsdf.baseGGX.E_ss);
#if NA_HAS_COAT
    float coatWeight = NaCoatWeight(s);
    if (coatWeight > 0.0)
    {
        float coatE = EvaluateCoatIBLReflectance(bsdf.coatF0, coatWeight * bsdf.coatInterfaceContrast, bsdf.coatGGX);
        float3 filter = (1.0 - coatE) * bsdf.coatDarkeningDelta * bsdf.coatPathAbsorption;
        result.diffuse *= filter;
        result.specular = result.specular * filter + ltcgi.coatSpecularRadiance * saturate(coatSpecAO)
                        * NaLTCGISpecularWeight(coatE.xxx, bsdf.coatGGX.E_ss);
    }
#endif
#if NA_HAS_FUZZ
    result.diffuse *= NaFuzzAttenuation(bsdf);
    result.specular *= NaFuzzAttenuation(bsdf);
#endif
    result.reflectivity = Max3(NaViewSpecularReflectance(s, g, bsdf));
    return result;
}

#endif
