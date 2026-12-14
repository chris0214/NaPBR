#ifndef NA_LIGHT_BICUBIC_FILTER_INCLUDED
#define NA_LIGHT_BICUBIC_FILTER_INCLUDED

// Include UnityCG.cginc before the lighting headers.
#include "../Core/OpenPBR_Samplers.hlsl"

float4 NaBicubicWeights(float v)
{
    float v2 = v * v;
    float v3 = v2 * v;
    float u = 1.0 - v;
    return float4(u * u * u, 4.0 - 6.0 * v2 + 3.0 * v3,
                  1.0 + 3.0 * (v + v2 - v3), v3) * (1.0 / 6.0);
}

float4 SampleNaTexture2DBicubic(NA_TEXTURE2D(tex), NA_SAMPLER(samp), float2 uv, float4 texSize)
{
    float2 pixel = uv * texSize.xy - 0.5;
    float2 center = floor(pixel) + 0.5;
    float4 wx = NaBicubicWeights(frac(pixel.x));
    float4 wy = NaBicubicWeights(frac(pixel.y));
    float2 lo = float2(wx.x + wx.y, wy.x + wy.y);
    float2 hi = float2(wx.z + wx.w, wy.z + wy.w);
    float2 uvLo = (center - 1.0 + float2(wx.y, wy.y) / lo) * texSize.zw;
    float2 uvHi = (center + 1.0 + float2(wx.w, wy.w) / hi) * texSize.zw;

    float4 a = NA_SAMPLE_TEXTURE2D_LOD(tex, samp, uvLo, 0.0);
    float4 b = NA_SAMPLE_TEXTURE2D_LOD(tex, samp, float2(uvHi.x, uvLo.y), 0.0);
    float4 c = NA_SAMPLE_TEXTURE2D_LOD(tex, samp, float2(uvLo.x, uvHi.y), 0.0);
    float4 d = NA_SAMPLE_TEXTURE2D_LOD(tex, samp, uvHi, 0.0);
    return (a * lo.x + b * hi.x) * lo.y + (c * lo.x + d * hi.x) * hi.y;
}

float4 SampleNaTexture2DBicubicAuto(NA_TEXTURE2D(tex), NA_SAMPLER(samp), float2 uv)
{
    uint width, height;
    tex.GetDimensions(width, height);
    float4 result;
    if (width == 0u || height == 0u)
        result = NA_SAMPLE_TEXTURE2D_LOD(tex, samp, uv, 0.0);
    else
    {
        float2 size = float2(width, height);
        result = SampleNaTexture2DBicubic(tex, samp, uv, float4(size, rcp(size)));
    }
    return result;
}

float4 SampleNaLightmapBicubic(float2 uv)
{
    return SampleNaTexture2DBicubicAuto(unity_Lightmap, samplerunity_Lightmap, uv);
}

float4 SampleNaLightmapDir(float2 uv)
{
    return NA_SAMPLE_TEXTURE2D_LOD(unity_LightmapInd, samplerunity_Lightmap, uv, 0.0);
}

float4 SampleNaDynamicLightmapBicubic(float2 uv)
{
    return SampleNaTexture2DBicubicAuto(unity_DynamicLightmap, samplerunity_DynamicLightmap, uv);
}

float4 SampleNaDynamicLightmapDir(float2 uv)
{
    return NA_SAMPLE_TEXTURE2D_LOD(unity_DynamicDirectionality, samplerunity_DynamicLightmap, uv, 0.0);
}

float4 SampleNaShadowMaskBicubic(float2 uv)
{
    return SampleNaTexture2DBicubicAuto(unity_ShadowMask, samplerunity_ShadowMask, uv);
}

#endif
