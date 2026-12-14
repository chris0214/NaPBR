#ifndef NA_LIGHT_VRC_MIRROR_INCLUDED
#define NA_LIGHT_VRC_MIRROR_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Samplers.hlsl"
#include "../Core/OpenPBR_Structs.hlsl"

float NaMirrorSampleCoverage(float2 uv, float2 size)
{
    float2 edge = min(uv, 1.0 - uv) * size;
    return saturate(min(edge.x, edge.y));
}

float NaMirrorBlendWeight(float alpha, float roughnessCutoff, float sampleMask)
{
    return (1.0 - smoothstep(NA_MIN_ROUGHNESS, roughnessCutoff, alpha)) * saturate(sampleMask);
}

#if defined(_OPENPBR_MIRROR_REFLECTION)
NA_TEXTURE2D(_ReflectionTex0);
NA_TEXTURE2D(_ReflectionTex1);

float4 SampleNaVRCMirrorEye(NA_TEXTURE2D(eyeTexture), NaGeometryContext g, float3 layerNormalWS,
                            float alpha, float4 screenParams)
{
    uint width, height;
    eyeTexture.GetDimensions(width, height);
    if (width == 0u || height == 0u)
        return 0.0.xxxx;

    float2 size = float2(width, height);
    float resScale = saturate((size.x * size.y - 65536.0) / (1048576.0 - 65536.0));
    float roughnessCutoff = lerp(0.1, 0.01, resScale);
    float roughnessWeight = NaMirrorBlendWeight(alpha, roughnessCutoff, 1.0);
    if (roughnessWeight <= 0.0)
        return 0.0.xxxx;

    float2 normalOffset = mul((float3x3)UNITY_MATRIX_V, g.geometricNormalWS - layerNormalWS).xy;
    float2 uv = g.viewportUV + normalOffset;
    uint tapCount = clamp((uint)lerp(64.0, 1.0, resScale), 1u, 64u);
    if (alpha <= NA_MIN_ROUGHNESS || tapCount <= 1u)
    {
        float coverage = NaMirrorSampleCoverage(uv, size);
        if (coverage <= 0.0)
            return 0.0.xxxx;
        float3 rgb = NA_SAMPLE_TEXTURE2D_LOD(eyeTexture, sampler_NaLinearClamp, uv, 0.0).rgb;
        return float4(max(rgb, 0.0), roughnessWeight * coverage);
    }

    uint seed = HilbertIdx(uint2(saturate(g.viewportUV) * max(screenParams.xy, 1.0)));
    float radius = alpha * lerp(4.0, 0.01, resScale);
    float totalWeight = 0.0;
    float validWeight = 0.0;
    float3 rgbSum = 0.0.xxx;
    [loop]
    for (uint tap = 0u; tap < tapCount; ++tap)
    {
        float2 disk = NoiseR2(seed + tap) - 0.5;
        float2 tapUV = uv + disk * radius;
        // Evaluate the Gaussian in kernel space, without dividing by radius squared.
        float weight = exp(-6.25 * dot(disk, disk));
        float coveredWeight = weight * NaMirrorSampleCoverage(tapUV, size);
        float3 sampleRGB = NA_SAMPLE_TEXTURE2D_LOD(eyeTexture, sampler_NaLinearClamp, tapUV, 0.0).rgb;
        rgbSum += max(0.0, sampleRGB) * coveredWeight;
        validWeight += coveredWeight;
        totalWeight += weight;
    }
    return float4(rgbSum / max(validWeight, 1e-6),
                  roughnessWeight * saturate(validWeight / max(totalWeight, 1e-6)));
}
#endif

// The host initializes the stereo eye index and provides per-eye normalized
// viewport UV. Call separately with the Base and Coat normals and roughness.
float4 SampleNaVRCMirrorRadiance(NaGeometryContext g, float3 layerNormalWS,
                                 float perceptualRoughness, float4 screenParams)
{
#if defined(_OPENPBR_MIRROR_REFLECTION)
    float alpha = PerceptualRoughnessToRoughness(perceptualRoughness);
    float4 result;
    if (unity_StereoEyeIndex == 0)
        result = SampleNaVRCMirrorEye(_ReflectionTex0, g, layerNormalWS, alpha, screenParams);
    else
        result = SampleNaVRCMirrorEye(_ReflectionTex1, g, layerNormalWS, alpha, screenParams);
    return result;
#else
    return 0.0.xxxx;
#endif
}

#endif
