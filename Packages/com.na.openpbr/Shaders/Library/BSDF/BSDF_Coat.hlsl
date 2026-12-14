#ifndef NA_BSDF_COAT_INCLUDED
#define NA_BSDF_COAT_INCLUDED

#include "BSDF_Microfacet.hlsl"
#include "BSDF_Fresnel.hlsl"

float ComputeCoatConvolvedBaseAlpha(float baseAlpha, float coatAlpha, float coatWeight)
{
    if (coatWeight <= 0.0)
        return baseAlpha;
    return sqrt(sqrt(min(1.0, 2.0 * coatWeight * Pow4(coatAlpha) + Pow4(baseAlpha))));
}

float3 ComputeCoatDarkening(float coatIOR, float coatWeight, float coatDarkening,
                            float3 coatColor, float3 baseHemisphericalAlbedo, float baseRoughnessForTrap)
{
    float exterior = NaDielectricInterfaceContrast(coatIOR) * F_Dielectric_Avg(IorToF0(coatIOR));
    float internalReflection = saturate(1.0 - (1.0 - exterior) / max(Sq(coatIOR), 1.0));
    float K = internalReflection * saturate(baseRoughnessForTrap);
    float3 delta = (1.0 - K) / max(1e-4, 1.0 - (baseHemisphericalAlbedo * coatColor) * K);
    return lerp(1.0.xxx, delta, saturate(coatWeight * coatDarkening));
}

float CoatRefractedPathLength(float mu, float coatIOR)
{
    return rsqrt(max(1e-4, 1.0 - (1.0 - Sq(saturate(mu))) / max(1.0, Sq(coatIOR))));
}

float3 ComputeCoatPathAbsorptionDirect(float coatIOR, float coatWeight, float3 coatColor,
                                      float coatNoV, float coatNoL)
{
    float path = 0.5 * (CoatRefractedPathLength(coatNoV, coatIOR) + CoatRefractedPathLength(coatNoL, coatIOR));
    return lerp(1.0.xxx, pow(clamp(coatColor, 1e-4, 1.0), min(path, 4.0)), saturate(coatWeight));
}

float3 ComputeCoatPathAbsorptionIBL(float coatIOR, float coatWeight, float3 coatColor, float coatNoV)
{
    return lerp(1.0.xxx, pow(clamp(coatColor, 1e-4, 1.0),
                min(CoatRefractedPathLength(coatNoV, coatIOR), 4.0)), saturate(coatWeight));
}

float EvaluateCoatIBLReflectance(float f0, float coatWeight, NaGGXMultiScatterSample ggx)
{
    return saturate(coatWeight) * EvaluateDielectricIBLReflectance(f0, ggx);
}

float ComputeCoatUnderlayerAttenuationDirect(float coatWeight, float f0,
                                            float coatPerceptualRoughness, NaGGXMultiScatterSample viewGGX,
                                            NaGGXMultiScatterSample lightGGX)
{
    float eView = EvaluateCoatIBLReflectance(f0, coatWeight, viewGGX);
    float eLight = EvaluateCoatIBLReflectance(f0, coatWeight, lightGGX);
    float avgGGX = 0.5 * (viewGGX.E_avg + lightGGX.E_avg);
    float eAvg = coatWeight * EvaluateDielectricSpecHemisphericalAlbedo(f0, avgGGX, coatPerceptualRoughness);
    return ComputeNormalizedInterfaceTransmission(eView.xxx, eLight.xxx, eAvg.xxx).x;
}

// The correlated Smith base samples the horizon more often than a cosine
// lobe, even at alpha=1. Fit the residual of the two-interface product
// against GGX VNDF + Kulla-Conty integration, not against F82 tint.
// h resolves the grazing boundary layer mu ~ alpha. Both directions share
// the same polynomial so the normalizer is reciprocal and vanishes for an
// absent coat or a delta base. See tools/fit_coat_transport.py.
float NaCoatTransportResidual(float2 mu, float2 energy, float r, float c, float f0)
{
    float alpha = r * r;
    float2 h = alpha / (alpha + mu + 0.01);
    float a =  0.31117 + r * (0.73954 + 0.17952 * r) - 0.94050 * c - 0.06452 * f0;
    float b = -0.79913 + r * (-2.72271 + 0.06270 * r) + 2.82107 * c + 0.06452 * f0;
    float d =  0.87781 + 1.64765 * r - 2.19658 * c;
    float z = -0.11991 + r * (-1.06434 + r * (1.87493 - 0.86191 * r))
                       + c * (0.44900 + 0.17680 * c - 0.43282 * r);
    float g = -0.08440 + 0.09772 * c + r * (0.26167 - 0.16803 * r) - 0.19876 * f0;
    float2 residual = h * (1.0 - mu) * (1.0 - mu)
                    * (a + h * (b + h * d) + z * 0.08 / (mu + 0.08) + g * energy);
    return residual.x + residual.y;
}

float ComputeCoatSpecularAttenuationDirect(float2 coatCosines, float coatWeight, float f0, float coatPerceptualRoughness,
                                          float baseEffectiveRoughness, NaGGXMultiScatterSample viewGGX,
                                          NaGGXMultiScatterSample lightGGX)
{
    float eView = EvaluateCoatIBLReflectance(f0, coatWeight, viewGGX);
    float eLight = EvaluateCoatIBLReflectance(f0, coatWeight, lightGGX);
    float avgGGX = 0.5 * (viewGGX.E_avg + lightGGX.E_avg);
    float eAvg = coatWeight * EvaluateDielectricSpecHemisphericalAlbedo(f0, avgGGX, coatPerceptualRoughness);
    // Preserve the same-angle mirror limit and transition to the cosine average
    // as the convolved base lobe broadens. This is an approximate layer model.
    float lobeSpread = smoothstep(0.0, 1.0, baseEffectiveRoughness);
    float eInternal = lerp(sqrt(eView * eLight), eAvg, lobeSpread);
    float product = ComputeNormalizedInterfaceTransmission(eView.xxx, eLight.xxx, eInternal.xxx).x;
    float residual = NaCoatTransportResidual(saturate(coatCosines), float2(eView, eLight),
                                            baseEffectiveRoughness, coatPerceptualRoughness, f0);
    return product * max(0.0, 1.0 + coatWeight * residual);
}

float ComputeCoatUnderlayerAttenuationIBL(float f0, float coatWeight, NaGGXMultiScatterSample ggx)
{
    return 1.0 - EvaluateCoatIBLReflectance(f0, coatWeight, ggx);
}

float EvaluateCoatSpecular_Direct(float3 N, float3 V, float3 L, float3 H, float NoV, float NoL,
                                  float alpha, float anisotropy, float3 T, float3 B, float lightSpreadSq,
                                  float f0, float coatWeight, NaGGXMultiScatterSample viewGGX,
                                  NaGGXMultiScatterSample lightGGX)
{
    float DtimesV = EvaluateGGXSingleScatter_Na(N, V, L, H, NoV, NoL,
                      BroadenAlphaForLightSpread(alpha, lightSpreadSq), anisotropy, T, B);
    float averageF = F_Dielectric_Avg(f0);
    float ms = ComputeKullaContyFms(averageF.xxx, 0.5 * (viewGGX.E_avg + lightGGX.E_avg)).x
             * EvaluateKullaContyDirectKernel(viewGGX, lightGGX);
    return coatWeight * (DtimesV * F_Dielectric_Schlick(MicrofacetIncidenceCosine(V, L), f0) + ms);
}

#endif
