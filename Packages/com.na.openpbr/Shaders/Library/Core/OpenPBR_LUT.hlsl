#ifndef NA_OPENPBR_LUT_INCLUDED
#define NA_OPENPBR_LUT_INCLUDED

#include "OpenPBR_Samplers.hlsl"
#include "OpenPBR_Structs.hlsl"

// For tables generated on an endpoint grid i/(N-1), map endpoints to the
// centers of the first and last texels without changing interpolation weights.
float2 TexelCenterUV(float2 uv, float2 dims)
{
    return (saturate(uv) * (dims - 1.0) + 0.5) / dims;
}

// A table generated at (i+0.5)/N already matches hardware coordinates.
float2 ClampTexelCenterUV(float2 uv, float2 dims)
{
    float2 edge = 0.5 / dims;
    return clamp(uv, edge, 1.0 - edge);
}

NaGGXMultiScatterSample SampleNaGGXMultiScatterLUT(float NoV, float perceptualRoughness)
{
    float2 uv = ClampTexelCenterUV(float2(NoV, perceptualRoughness), float2(128.0, 128.0));
    float4 data = NA_SAMPLE_TEXTURE2D_LOD(_LUT_NaOpenPBR_GGX_MS, sampler_NaLinearClamp, uv, 0.0);
    // Between the first two NoV texels (1/256 and 3/256) linear filtering
    // misses the narrow Smith visibility minimum of polished surfaces.
    // Reconstruct the single-scatter sum in slope space, keeping Schlick A,
    // E_avg and the F82 moment intact. Fade out into the resolved LUT.
    // Keep this branchless. Repeated inlined VRCLV callbacks otherwise
    // multiply the control-flow paths handled by FXC.
    float alpha = perceptualRoughness * perceptualRoughness;
    float h = alpha / max(1e-8, alpha + saturate(NoV));
    float lost = h*h*(1.0-h) / (1.524466 + h*(7.426976*h - 4.463662));
    float blend = saturate((0.02-NoV)*128.0) * saturate((0.30-perceptualRoughness)*10.0);
    data.g = lerp(data.g, max(0.0, 1.0 - lost - data.r), blend);
    NaGGXMultiScatterSample r;
    r.A = data.r;
    r.B = data.g;
    r.E_avg = data.b;
    r.C_F82 = data.a;
    r.E_ss = min(1.0, r.A + r.B);
    return r;
}

NaFuzzLTCSample SampleNaFuzzLTCLUT(float NoV, float fuzzRoughness)
{
    // Match the authors' grid and interpolation. The fitted first knots
    // already used 0.01 when taking the underlying Monte Carlo measurements.
    float2 uv = TexelCenterUV(float2(NoV, fuzzRoughness), float2(32.0, 32.0));
    float3 data = NA_SAMPLE_TEXTURE2D_LOD(_LUT_NaOpenPBR_Fuzz_LTC, sampler_NaLinearClamp, uv, 0.0).rgb;
    NaFuzzLTCSample r;
    // The generator fills matrices at skipped knots so interpolation can
    // fade albedo to zero without driving the inverse matrix to singularity.
    r.aInv = max(data.r, 1e-4);
    r.bInv = data.g;
    r.directionalAlbedo = data.b > 1e-6 ? data.b : 0.0;
    return r;
}

float3 NaSSSRow(float3 u)
{
    u = clamp(u, 0.0, 20.0);
    return sqrt(u / (u + 0.15));
}

float2 SampleNaPreIntegratedSSSLUT_Channel(float x, float v)
{
    float2 uv = TexelCenterUV(float2(x, max(v, 1.0 / 127.0)), 128.0.xx);
    return NA_SAMPLE_TEXTURE2D_LOD(_LUT_NaOpenPBR_PreIntegratedSSS, sampler_NaLinearClamp, uv, 0.0).rg;
}

float3 NaSSSDiffusion(float NoL, float3 v)
{
    float x = 0.5 * NoL + 0.5;
    float3 curved = float3(SampleNaPreIntegratedSSSLUT_Channel(x, v.r).r,
                           SampleNaPreIntegratedSSSLUT_Channel(x, v.g).r,
                           SampleNaPreIntegratedSSSLUT_Channel(x, v.b).r);
    // The even grid has no knot at NoL=0. Preserve the exact Lambert corner.
    return lerp(saturate(NoL).xxx, curved, saturate(v * 127.0));
}

float3 NaSSSPenumbra(float visibility, float3 v)
{
    float3 result = saturate(visibility).xxx;
    [branch] if (visibility > 0.0 && visibility < 1.0)
    {
        float3 penumbra = float3(SampleNaPreIntegratedSSSLUT_Channel(visibility, v.r).g,
                                 SampleNaPreIntegratedSSSLUT_Channel(visibility, v.g).g,
                                 SampleNaPreIntegratedSSSLUT_Channel(visibility, v.b).g);
        result = lerp(result, penumbra, saturate(v * 127.0));
    }
    return result;
}

#endif
