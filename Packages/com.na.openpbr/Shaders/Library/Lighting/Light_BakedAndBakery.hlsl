#ifndef NA_LIGHT_BAKED_AND_BAKERY_INCLUDED
#define NA_LIGHT_BAKED_AND_BAKERY_INCLUDED

#include "Light_BicubicFilter.hlsl"
#include "Light_SH_ZH3.hlsl"
#include "../BSDF/OpenPBR_Evaluate.hlsl"

#ifndef NA_BAKERY_SHNONLINEAR
#define NA_BAKERY_SHNONLINEAR 1
#endif

#if defined(_BAKERY_SH) || defined(_BAKERY_RNM)
NA_TEXTURE2D(_RNM0);
NA_TEXTURE2D(_RNM1);
NA_TEXTURE2D(_RNM2);
#endif

NaDirectLight MakeNaDerivedLight(float3 dominantDir, float3 specColor, float directionality)
{
    NaDirectLight light = (NaDirectLight)0;
    light.direction = SafeNormalize(dominantDir, float3(0.0, 0.0, 1.0));
    light.color = max(specColor, 0.0);
    light.attenuation = saturate(directionality);
    light.visibility = 1.0;
    light.surfaceVisibility = 1.0;
    light.specularOnly = true;
    return light;
}

NaDirectLight MakeNaSHDerivedLight(float3 L0, float3 L1r, float3 L1g, float3 L1b)
{
    float3 dominantDir = float3(LuminanceRec709(float3(L1r.x, L1g.x, L1b.x)),
                                LuminanceRec709(float3(L1r.y, L1g.y, L1b.y)),
                                LuminanceRec709(float3(L1r.z, L1g.z, L1b.z)));
    float ambient = max(0.0, LuminanceRec709(max(L0, 0.0)));
    float magnitude = length(dominantDir);
    float directionality = magnitude > 1e-6 ? saturate(magnitude / max(ambient, 1e-5)) : 0.0;
    return MakeNaDerivedLight(dominantDir, L0, directionality);
}

float3 DecodeNaDirectionalLightmapSpecular(float3 color, float4 dirTex, float3 normalWS,
                                          out NaDirectLight derivedLight)
{
    float3 direction = dirTex.xyz * 2.0 - 1.0;
    derivedLight = MakeNaDerivedLight(direction, color, length(direction));
    return DecodeDirectionalLightmap(color, dirTex, normalWS);
}

float3 DecodeNaBakerySHCoefficients(float3 L0, float3 lx, float3 ly, float3 lz, float3 normalWS,
                                    out NaDirectLight derivedLight)
{
    float3 L1r = float3(lx.r, ly.r, lz.r);
    float3 L1g = float3(lx.g, ly.g, lz.g);
    float3 L1b = float3(lx.b, ly.b, lz.b);
    derivedLight = MakeNaSHDerivedLight(L0, L1r, L1g, L1b);
    float3 irradiance = L0 + normalWS.x * lx + normalWS.y * ly + normalWS.z * lz;
#if NA_BAKERY_SHNONLINEAR
    // Reconstruct one luminance lobe and preserve the linear SH's RGB ratios.
    float4 sh = float4(LuminanceRec709(L0), LuminanceRec709(ly), LuminanceRec709(lz), LuminanceRec709(lx));
    float lumaSH = EvaluateNaSH_ZH3_Channel(sh, normalWS);
    float regularLumaSH = LuminanceRec709(irradiance);
    irradiance *= lerp(1.0, lumaSH / max(regularLumaSH, 1e-5), saturate(regularLumaSH * 16.0));
#endif
    return max(0.0, irradiance);
}

#if defined(_BAKERY_SH)
float3 DecodeNaBakerySH(float3 L0, float2 uv, float3 normalWS, out NaDirectLight derivedLight)
{
    float3 scale = 2.0 * L0;
    float3 lx = (SampleNaTexture2DBicubicAuto(_RNM0, sampler_NaLinearClamp, uv).rgb * 2.0 - 1.0) * scale;
    float3 ly = (SampleNaTexture2DBicubicAuto(_RNM1, sampler_NaLinearClamp, uv).rgb * 2.0 - 1.0) * scale;
    float3 lz = (SampleNaTexture2DBicubicAuto(_RNM2, sampler_NaLinearClamp, uv).rgb * 2.0 - 1.0) * scale;
    return DecodeNaBakerySHCoefficients(L0, lx, ly, lz, normalWS, derivedLight);
}
#endif

static const float3 NA_RNM_BASIS0 = float3(0.816496581, 0.0, 0.577350269);
static const float3 NA_RNM_BASIS1 = float3(-0.408248290, 0.707106781, 0.577350269);
static const float3 NA_RNM_BASIS2 = float3(-0.408248290, -0.707106781, 0.577350269);

float NaBakeryRNMDirectionality(float3 dominantDirT, float lumSum)
{
    float raw = length(dominantDirT) / max(1e-5, lumSum);
    return saturate((raw - 0.577350269) / (1.0 - 0.577350269));
}

#if defined(_BAKERY_RNM)
float3 DecodeNaBakeryRNM(float2 uv, float3 normalTS, float3x3 tangentToWorld, out NaDirectLight derivedLight)
{
    float3 r0 = DecodeLightmap(SampleNaTexture2DBicubicAuto(_RNM0, sampler_NaLinearClamp, uv));
    float3 r1 = DecodeLightmap(SampleNaTexture2DBicubicAuto(_RNM1, sampler_NaLinearClamp, uv));
    float3 r2 = DecodeLightmap(SampleNaTexture2DBicubicAuto(_RNM2, sampler_NaLinearClamp, uv));
    float lum0 = LuminanceRec709(r0);
    float lum1 = LuminanceRec709(r1);
    float lum2 = LuminanceRec709(r2);
    float3 dominantDirT = lum0 * NA_RNM_BASIS0 + lum1 * NA_RNM_BASIS1 + lum2 * NA_RNM_BASIS2;
    float directionality = NaBakeryRNMDirectionality(dominantDirT, lum0 + lum1 + lum2);
    float3 axis = SafeNormalize(dominantDirT, float3(0.0, 0.0, 1.0));
    float3 specColor = r0 * saturate(dot(axis, NA_RNM_BASIS0))
                     + r1 * saturate(dot(axis, NA_RNM_BASIS1))
                     + r2 * saturate(dot(axis, NA_RNM_BASIS2));
    // Bakery's RNM frame flips Y. Core TBN stores the world axes as rows.
    derivedLight = MakeNaDerivedLight(mul(axis * float3(1.0, -1.0, 1.0), tangentToWorld),
                                      specColor, directionality);
    normalTS.y = -normalTS.y;
    return r0 * saturate(dot(normalTS, NA_RNM_BASIS0))
         + r1 * saturate(dot(normalTS, NA_RNM_BASIS1))
         + r2 * saturate(dot(normalTS, NA_RNM_BASIS2));
}
#endif

float3 DecodeNaBakeryMonoSH(float3 L0, float3 direction, float3 normalWS, bool encoded01,
                            out NaDirectLight derivedLight)
{
    float3 l1 = (encoded01 ? direction * 2.0 - 1.0 : direction) * 2.0;
    return DecodeNaBakerySHCoefficients(L0, l1.x * L0, l1.y * L0, l1.z * L0, normalWS, derivedLight);
}

// Run these vertex decoders before interpolation. Packed UV values are not interpolable.
float3 DecodeNaBakeryVertexRGBM(float4 color) { return Sq(color.rgb * (8.0 * color.a)); }
float3 UnpackNaBakeryVertexDirection(float packed) { return frac(packed * float3(1.0, 256.0, 65536.0)) * 2.0 - 1.0; }
float4 UnpackNaBakeryVertexShadowMask(float packed) { return frac(packed / float4(16777216.0, 262144.0, 4096.0, 1.0)); }

float3 DecodeNaBakeryVertexSH(float3 L0, float3 signedL1x, float3 signedL1y, float3 signedL1z,
                              float3 normalWS, out NaDirectLight derivedLight)
{
    float3 scale = 2.0 * L0;
    return DecodeNaBakerySHCoefficients(L0, scale * signedL1x, scale * signedL1y, scale * signedL1z,
                                       normalWS, derivedLight);
}

// The host supplies mesh-local vertex data if the renderer uses Bakery VertexLM.
// SH is read from uv1.y / uv3.xy and the optional mask from uv1.x before interpolation.
struct NaBakeryVertexLighting
{
    float3 L0;
    float3 signedL1x; // signed dominant direction in MonoSH or directional vertex mode
    float3 signedL1y;
    float3 signedL1z;
};

float3 SampleNaBakedLightmap(float2 uv, NaGeometryContext g, float3 normalTS,
                            bool useBakeryVertex, NaBakeryVertexLighting vertex,
                            out NaDirectLight derivedLight)
{
    float3 irradiance = 0.0.xxx;
    derivedLight = MakeNaDerivedLight(0.0.xxx, 0.0.xxx, 0.0);
#if defined(_BAKERY_VERTEXLM)
    if (useBakeryVertex)
    {
    #if defined(_BAKERY_SH)
        irradiance = DecodeNaBakeryVertexSH(vertex.L0, vertex.signedL1x, vertex.signedL1y, vertex.signedL1z,
                                            g.normalWS, derivedLight);
    #elif defined(_BAKERY_MONOSH)
        irradiance = DecodeNaBakeryMonoSH(vertex.L0, vertex.signedL1x, g.normalWS, false, derivedLight);
    #elif defined(_BAKERY_VERTEXLMDIR)
        // The vertex stream packs direction only. Use neutral half-Lambert rebalancing.
        float4 encodedDir = float4(vertex.signedL1x * 0.5 + 0.5, 0.5);
        irradiance = DecodeNaDirectionalLightmapSpecular(vertex.L0, encodedDir, g.normalWS, derivedLight);
    #else
        irradiance = vertex.L0;
    #endif
    }
    else
#endif
    {
#if defined(LIGHTMAP_ON)
    #if defined(_BAKERY_RNM)
        irradiance = DecodeNaBakeryRNM(uv, normalTS, g.tangentToWorld, derivedLight);
    #else
        float3 L0 = DecodeLightmap(SampleNaLightmapBicubic(uv));
        #if defined(_BAKERY_SH)
            irradiance = DecodeNaBakerySH(L0, uv, g.normalWS, derivedLight);
        #elif defined(DIRLIGHTMAP_COMBINED)
            float4 direction = SampleNaLightmapDir(uv);
            #if defined(_BAKERY_MONOSH)
                irradiance = DecodeNaBakeryMonoSH(L0, direction.xyz, g.normalWS, true, derivedLight);
            #else
                irradiance = DecodeNaDirectionalLightmapSpecular(L0, direction, g.normalWS, derivedLight);
            #endif
        #else
            irradiance = L0;
        #endif
    #endif
#endif
    }
    return max(0.0, irradiance);
}

float3 SampleNaDynamicLightmap(float2 uv, float3 normalWS, out NaDirectLight derivedLight)
{
    derivedLight = MakeNaDerivedLight(0.0.xxx, 0.0.xxx, 0.0);
#if defined(DYNAMICLIGHTMAP_ON)
    float3 color = DecodeRealtimeLightmap(SampleNaDynamicLightmapBicubic(uv));
    #if defined(DIRLIGHTMAP_COMBINED)
        return DecodeNaDirectionalLightmapSpecular(color, SampleNaDynamicLightmapDir(uv), normalWS, derivedLight);
    #else
        return color;
    #endif
#else
    return 0.0.xxx;
#endif
}

float NaLightmapRoughnessFloor(float r, float floorR)
{
    return floorR + RemapAlmostIdentity(max(0.0, r - floorR), max(floorR, 1e-4), 0.0);
}

float NaLightmapSpecularSpreadSq(NaSurfaceInputs s, NaBSDFContext bsdf, float maxSmoothness)
{
    float floorR = 1.0 - saturate(maxSmoothness);
    float baseR = NaLightmapRoughnessFloor(bsdf.basePerceptualRoughness, floorR);
    float baseDeltaSq = max(0.0, Pow4(baseR) - Sq(bsdf.coatBaseConvolvedAlpha));
#if NA_HAS_COAT
    if (NaCoatWeight(s) > 0.0)
    {
        float coatR = NaLightmapRoughnessFloor(bsdf.coatPerceptualRoughness, floorR);
        float coatDeltaSq = max(0.0, Pow4(coatR) - Sq(bsdf.coatAlpha));
        // The BSDF uses a common spread. A much smoother coat also broadens the base.
        return max(baseDeltaSq, coatDeltaSq);
    }
#endif
    return baseDeltaSq;
}

float3 EvaluateNaDerivedLightmapSpecular(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf,
                                        NaDirectLight derivedLight, float maxSmoothness)
{
    if (derivedLight.attenuation <= 0.0 || Max3(derivedLight.color) <= 0.0)
        return 0.0.xxx;
    derivedLight.lightSpreadSq = max(derivedLight.lightSpreadSq, NaLightmapSpecularSpreadSq(s, bsdf, maxSmoothness));
    return EvaluateOpenPBR_DirectSpecularOnly(s, g, bsdf, derivedLight);
}

#endif
