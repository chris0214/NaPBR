#ifndef NA_SURFACE_NORMAL_SHADOW_INCLUDED
#define NA_SURFACE_NORMAL_SHADOW_INCLUDED
#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Samplers.hlsl"

// Vorontsov slope accumulation. Returns visibility, not occlusion.
float EvaluateNaNormalShadow(Texture2D<float4> normalMap, float2 uv, float2 dx, float2 dy,
                             float3 lightTS, float heightScale, float normalScale,
                             float hardness, float2 pixel)
{
    if (heightScale <= 0.0 || normalScale <= 0.0) return 1.0;
    if (lightTS.z <= 0.0) return 0.0;
    float3 L = SafeNormalize(lightTS, float3(0, 0, 1));
    float2 ray = L.xy * heightScale;
    float3 start = UnpackScaleNormalNa(normalMap.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv, dx, dy), normalScale);
    float slope = -saturate(dot(L, start));
    float maximum = 0.0;
    float obstruction = 0.0;
    float jitter = 1.0 - NoiseR2Scalar(pixel);
    [loop] for (int i = 0; i < 20; ++i)
    {
        float t = (i + jitter) / 20.0;
        float3 n = UnpackScaleNormalNa(
            normalMap.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv + ray * t, dx, dy), normalScale);
        slope -= dot(L, n);
        if (slope > maximum) obstruction += 1.0 - t;
        maximum = max(slope, maximum);
    }
    return saturate(1.0 - obstruction * (heightScale * max(0.0, hardness) / 20.0));
}
#endif
