#ifndef NA_BSDF_MICROFACET_INCLUDED
#define NA_BSDF_MICROFACET_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"

float ApplyGeometricSpecularAA(float perceptualRoughness, float3 geometricNormalWS,
                               float varianceScale, float threshold)
{
    float3 dx = ddx_fine(geometricNormalWS);
    float3 dy = ddy_fine(geometricNormalWS);
    float variance = max(0.0, varianceScale) * (dot(dx, dx) + dot(dy, dy));
    float filtered = saturate(Pow4(saturate(perceptualRoughness)) + min(2.0 * variance, max(0.0, threshold)));
    return max(NA_MIN_PERCEPTUAL_ROUGHNESS, sqrt(sqrt(filtered)));
}

float D_GGX_Na(float NoH, float alpha)
{
    NoH = saturate(NoH);
    alpha = max(alpha, NA_MIN_ROUGHNESS);
    return NA_INV_PI * Sq(alpha / ((1.0 - NoH) * (1.0 + NoH) + Sq(alpha * NoH)));
}

float D_GGX_Na(float3 N, float3 H, float NoH, float alpha)
{
    float3 NcrossH = cross(N, H);
    alpha = max(alpha, NA_MIN_ROUGHNESS);
    return NA_INV_PI * Sq(alpha / max(Sq(alpha) * 0.5, dot(NcrossH, NcrossH) + Sq(alpha * NoH)));
}

float V_SmithGGXCorrelated_Na(float NoV, float NoL, float alpha)
{
    float a2 = Sq(alpha);
    float v = NoL * sqrt(a2 + (1.0 - a2) * Sq(NoV));
    float l = NoV * sqrt(a2 + (1.0 - a2) * Sq(NoL));
    return 0.5 / max(1e-8, v + l);
}

float BroadenAlphaForLightSpread(float alpha, float lightSpreadSq)
{
    return sqrt(clamp(Sq(alpha) + max(0.0, lightSpreadSq), Sq(NA_MIN_ROUGHNESS), 1.0));
}

float MicrofacetIncidenceCosine(float3 V, float3 L)
{
    // Both V.H and L.H equal this expression for normalized directions.
    // Use identical arithmetic when the two directions are exchanged.
    return sqrt(saturate(0.5 * (1.0 + dot(V, L))));
}

void ComputeRotatedTangentFrame(float3 normalWS, float3 tangentWS, float3 bitangentWS,
                               float rotationTurns, out float3 T, out float3 B)
{
    float handedness = dot(cross(normalWS, tangentWS), bitangentWS);
    float3x3 tbn = OrthonormalizeTBN(normalWS, tangentWS, handedness);
    float s, c;
    sincos(NA_TWO_PI * frac(rotationTurns), s, c);
    T = c * tbn[0] + s * tbn[1];
    B = c * tbn[1] - s * tbn[0];
}

void ComputeAnisotropicAlpha(float alpha, float anisotropy, out float alphaT, out float alphaB)
{
    float a = clamp(anisotropy, -0.99, 0.99);
    alphaT = max(alpha * (1.0 + a), NA_MIN_ROUGHNESS);
    alphaB = max(alpha * (1.0 - a), NA_MIN_ROUGHNESS);
}

float D_GGX_Anisotropic_Na(float NoH, float ToH, float BoH, float alphaT, float alphaB)
{
    float3 slope = float3(ToH / alphaT, BoH / alphaB, NoH);
    return NA_INV_PI / (alphaT * alphaB * Sq(max(1e-8, dot(slope, slope))));
}

float V_SmithGGXCorrelated_Anisotropic_Na(float alphaT, float alphaB, float ToV, float BoV,
                                        float ToL, float BoL, float NoV, float NoL)
{
    float v = NoL * length(float3(alphaT * ToV, alphaB * BoV, NoV));
    float l = NoV * length(float3(alphaT * ToL, alphaB * BoL, NoL));
    return 0.5 / max(1e-8, v + l);
}

float3 ComputeAnisotropicBentNormal(float3 N, float3 V, float3 T, float3 B,
                                   float anisotropy, float perceptualRoughness)
{
    float3 axis = anisotropy >= 0.0 ? B : T;
    float3 projectedV = V - axis * dot(axis, V);
    float bend = saturate(abs(anisotropy)) * saturate(5.0 * perceptualRoughness);
    return SafeNormalize(lerp(N, SafeNormalize(projectedV, N), bend), N);
}

float EvaluateGGXSingleScatter_Na(float3 N, float3 V, float3 L, float3 H, float NoV, float NoL,
                                  float alpha, float anisotropy, float3 T, float3 B)
{
    float NoH = saturate(dot(N, H));
#if NA_HAS_ANISOTROPY
    if (abs(anisotropy) > 1e-5)
    {
        float at, ab;
        ComputeAnisotropicAlpha(alpha, anisotropy, at, ab);
        return D_GGX_Anisotropic_Na(NoH, dot(T, H), dot(B, H), at, ab)
             * V_SmithGGXCorrelated_Anisotropic_Na(at, ab, dot(T, V), dot(B, V),
                                                dot(T, L), dot(B, L), NoV, NoL);
    }
#endif
    return D_GGX_Na(N, H, NoH, alpha) * V_SmithGGXCorrelated_Na(NoV, NoL, alpha);
}

#endif
