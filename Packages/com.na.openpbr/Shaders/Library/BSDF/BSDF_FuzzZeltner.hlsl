#ifndef NA_BSDF_FUZZ_ZELTNER_INCLUDED
#define NA_BSDF_FUZZ_ZELTNER_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Structs.hlsl"

float3 EvaluateFuzz_DirectBRDF(float3 N, float3 V, float3 L, float NoV, float3 fuzzColor,
                               float fuzzWeight, NaFuzzLTCSample ltc)
{
    if (dot(N, L) <= 0.0 || ltc.directionalAlbedo <= 0.0 || fuzzWeight <= 0.0)
        return 0.0.xxx;
    float3 T = SafeNormalize(V - N * dot(N, V), GetOrthonormalTangent(N));
    float3 B = cross(N, T);
    float3 localL = float3(dot(T, L), dot(B, L), dot(N, L));
    float3 w = float3(ltc.aInv * localL.x + ltc.bInv * localL.z, ltc.aInv * localL.y, localL.z);
    // w.z (the cosine in the LTC fit) is applied by the caller.
    float brdf = Sq(ltc.aInv) * NA_INV_PI / Sq(max(1e-12, dot(w, w)));
    return fuzzColor * (fuzzWeight * ltc.directionalAlbedo * brdf);
}

float3 EvaluateFuzz_DirectCosWeighted(float3 N, float3 V, float3 L, float NoV, float3 fuzzColor,
                                      float fuzzWeight, NaFuzzLTCSample ltc)
{
    return EvaluateFuzz_DirectBRDF(N, V, L, NoV, fuzzColor, fuzzWeight, ltc) * max(0.0, dot(N, L));
}

float3 EvaluateFuzz_IBL(float3 envRadianceForFuzz, float3 fuzzColor, float fuzzWeight, NaFuzzLTCSample ltc)
{
    return envRadianceForFuzz * fuzzColor * (fuzzWeight * ltc.directionalAlbedo);
}

float ComputeFuzzUnderlayerAttenuation(float fuzzWeight, float3 fuzzColor, NaFuzzLTCSample ltc)
{
    return saturate(1.0 - fuzzWeight * Max3(fuzzColor) * ltc.directionalAlbedo);
}

#endif
