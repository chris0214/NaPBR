#ifndef NA_SURFACE_DETAIL_PLANAR_INCLUDED
#define NA_SURFACE_DETAIL_PLANAR_INCLUDED
#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Samplers.hlsl"

float2 NaTileJitter(float2 cell)
{
    float3 p = frac(float3(cell.xyx) * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yzx + 33.33);
    return frac((p.xx + p.yz) * p.zy);
}

float NaDetailCoverage(float3 position)
{
    float footprint = max(length(ddx_fine(position)), length(ddy_fine(position)));
    return 1.0 - smoothstep(0.125, 0.5, footprint);
}

float3 NaTileWeights(float2 f, float upper)
{
    // b=(1,0), c=(0,1) are shared by both triangles.
    return float3(abs(1.0 - f.x - f.y), lerp(f, 1.0 - f.yx, upper));
}

float4 SampleNaStochasticTexture2D(Texture2D<float4> tex, float2 uv, float2 dx, float2 dy)
{
    float2 lattice = float2(uv.x - uv.y * 0.57735027, uv.y * 1.15470054) * 3.46410162;
    float2 cell = floor(lattice);
    float2 f = frac(lattice);
    float upper = (f.x + f.y > 1.0) ? 1.0 : 0.0;
    float3 weights = NaTileWeights(f, upper);
    float4 a = tex.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv + NaTileJitter(cell + upper), dx, dy);
    float4 b = tex.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv + NaTileJitter(cell + float2(1,0)), dx, dy);
    float4 c = tex.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv + NaTileJitter(cell + float2(0,1)), dx, dy);
    return a * weights.x + b * weights.y + c * weights.z;
}

float4 SampleNaPlanarTap(Texture2D<float4> tex, float2 uv, float2 dx, float2 dy, bool stochastic)
{
    if (stochastic) return SampleNaStochasticTexture2D(tex, uv, dx, dy);
    return tex.SampleGrad(sampler_NaTrilinearRepeatAniso8, uv, dx, dy);
}

float3 NaPlanarWeights(float3 n, bool biplanar)
{
    float3 w = abs(n);
    if (biplanar)
    {
        if (w.x <= min(w.y, w.z)) w.x = 0.0;
        else if (w.y <= w.z) w.y = 0.0;
        else w.z = 0.0;
    }
    w *= w;
    w *= w;
    return w / max(w.x + w.y + w.z, 1e-6);
}

// Use signed UVs and their world tangent on both sides of every projection.
float3x3 NaPlanarFrame(int axis, float3 n)
{
    float signAxis = n[axis] < 0.0 ? -1.0 : 1.0;
    if (axis == 0) return float3x3(float3(0,0,-signAxis), float3(0,1,0), float3(signAxis,0,0));
    if (axis == 1) return float3x3(float3(signAxis,0,0), float3(0,0,-1), float3(0,signAxis,0));
    return float3x3(float3(signAxis,0,0), float3(0,1,0), float3(0,0,signAxis));
}

float4 SampleNaPlanarTexture(Texture2D<float4> tex, float3 p, float3 n, float2 offset,
                            bool biplanar, bool stochastic)
{
    float3 weights = NaPlanarWeights(n, biplanar);
    float3 dx = ddx(p), dy = ddy(p);
    float4 value = 0.0;
    [unroll] for (int axis = 0; axis < 3; ++axis)
    {
        [branch] if (weights[axis] > 0.0)
        {
            float3x3 frame = NaPlanarFrame(axis, n);
            value += weights[axis] * SampleNaPlanarTap(tex, mul(frame, p).xy + offset,
                mul(frame, dx).xy, mul(frame, dy).xy, stochastic);
        }
    }
    return value;
}

float3 SampleNaPlanarNormal(Texture2D<float4> tex, float3 p, float3 n, float2 offset,
                            bool biplanar, bool stochastic, float scale)
{
    float3 weights = NaPlanarWeights(n, biplanar);
    float3 dx = ddx(p), dy = ddy(p);
    float3 perturbation = 0.0;
    [unroll] for (int axis = 0; axis < 3; ++axis)
    {
        [branch] if (weights[axis] > 0.0)
        {
            float3x3 frame = NaPlanarFrame(axis, n);
            float4 sampleValue = SampleNaPlanarTap(tex, mul(frame, p).xy + offset,
                mul(frame, dx).xy, mul(frame, dy).xy, stochastic);
            float3 normalTS = UnpackScaleNormalNa(sampleValue, scale);
            float3 tangentSlope = mul(float3(normalTS.xy / max(normalTS.z, 0.2), 0), frame);
            perturbation += weights[axis] * (tangentSlope - n * dot(n, tangentSlope));
        }
    }
    return SafeNormalize(n + perturbation, n);
}

float3 BlendNaDetailAlbedo(float3 baseColor, float3 detail, float mask, uint mode)
{
    float3 value = baseColor * (2.0 * detail);
    if (mode == 1u) value = baseColor * detail;
    if (mode == 2u) value = detail;
    if (mode == 3u) value = baseColor + detail;
    return lerp(baseColor, value, saturate(mask));
}
#endif
