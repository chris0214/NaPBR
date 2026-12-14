#ifndef NA_SURFACE_PARALLAX_INCLUDED
#define NA_SURFACE_PARALLAX_INCLUDED
#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Samplers.hlsl"

float SampleNaHeight(Texture2D<float4> heightMap, float2 uv, float2 dx, float2 dy)
{
    return saturate(heightMap.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv, dx, dy).g);
}

float2 EvaluateNaParallaxOffset(Texture2D<float4> heightMap, float2 uv, float2 dx, float2 dy,
                                float3 viewTS, float NoV, float heightScale)
{
    if (heightScale <= 0.0 || viewTS.z <= 0.0)
        return 0.0;
    int layers = (int)round(lerp(48.0, 8.0, saturate(NoV)));
    float layerDepth = rcp((float)layers);
    float2 ray = viewTS.xy * (heightScale / max(viewTS.z, 0.075));
    float2 current = 0.5 * ray;
    float2 previous = current;
    float nextDepth = 1.0 - SampleNaHeight(heightMap, uv + current, dx, dy);
    float prevDepth = nextDepth;
    [loop] for (int i = 1; i <= layers && nextDepth > 0.0; ++i)
    {
        previous = current;
        prevDepth = nextDepth;
        current = ray * (0.5 - i * layerDepth);
        nextDepth = 1.0 - SampleNaHeight(heightMap, uv + current, dx, dy) - i * layerDepth;
    }
    return lerp(current, previous, saturate(SafeDiv(nextDepth, nextDepth - prevDepth)));
}

// Returns visibility: one is unshadowed, zero is fully blocked.
float EvaluateNaParallaxSelfShadow(Texture2D<float4> heightMap, float2 uv, float2 dx, float2 dy,
                                  float3 lightTS, float heightScale, float hardness, float2 pixel)
{
    if (heightScale <= 0.0) return 1.0;
    if (lightTS.z <= 0.0) return 0.0;
    float start = SampleNaHeight(heightMap, uv, dx, dy);
    float rise = (1.0 - start) / 16.0;
    float2 stepUV = lightTS.xy * (rise * heightScale / max(lightTS.z, 0.075));
    float jitter = max(1e-4, NoiseR2Scalar(pixel));
    float visibility = 1.0;
    [loop] for (int i = 0; i < 16; ++i)
    {
        float t = i + jitter;
        float penetration = SampleNaHeight(heightMap, uv + stepUV * t, dx, dy) - (start + t * rise);
        visibility = min(visibility, saturate(1.0 - penetration * (16.0 - t) / max(hardness, 1e-4)));
    }
    return visibility;
}
#endif
