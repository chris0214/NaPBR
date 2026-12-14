// Adapted from the Filamented glint approach (S-ilent, Apache-2.0).
// NaPBR changes the footprint, sampling, normalization and layer integration.
// See Third Party Notices.md for provenance and the reference paper.
#ifndef NA_BSDF_GLINT2025_INCLUDED
#define NA_BSDF_GLINT2025_INCLUDED

#include "BSDF_Microfacet.hlsl"

// Columns are the principal UV axes scaled by the respective pixel radii.
void ComputeGlintUVEllipsoid(float2 ddxUV, float2 ddyUV, out float2x2 uvEllipsoid, out bool isValid)
{
    uvEllipsoid = (float2x2)0;
    isValid = false;
    float scale = max(max(abs(ddxUV.x), abs(ddxUV.y)), max(abs(ddyUV.x), abs(ddyUV.y)));
    if (!all(isfinite(float4(ddxUV, ddyUV))) || scale <= 1e-12 || scale > 1e12)
        return;

    float2 dx = ddxUV / scale;
    float2 dy = ddyUV / scale;
    precise float normalizedDet = dx.x * dy.y - dx.y * dy.x;
    float area = abs(normalizedDet) * Sq(scale);
    if (area <= 1e-12)
        return;

    float a = Sq(dx.x) + Sq(dy.x);
    float c = Sq(dx.y) + Sq(dy.y);
    float b = dx.x * dx.y + dy.x * dy.y;
    float halfDifference = 0.5 * (a - c);
    float D = length(float2(halfDifference, b));
    float major = sqrt(0.5 * (a + c) + D);
    float minor = abs(normalizedDet) / major;
    float2 axis = float2(1.0, 0.0);
    if (D > 1e-10)
    {
        float2 first = float2(D + halfDifference, b);
        float2 second = float2(b, D - halfDifference);
        axis = normalize(dot(first, first) >= dot(second, second) ? first : second);
        // Fix the eigenvector sign for deterministic hashing across mirrored UVs.
        axis *= axis.x < 0.0 ? -1.0 : 1.0;
    }
    float2 majorAxis = axis * (scale * major);
    float2 minorAxis = float2(-axis.y, axis.x) * (scale * minor);
    uvEllipsoid = float2x2(majorAxis.x, minorAxis.x, majorAxis.y, minorAxis.y);
    isValid = true;
}

uint2 NaGlintHash(uint2 x)
{
    x = x * 1664525u + 1013904223u;
    x.x += x.y * 1664525u;
    x.y += x.x * 1664525u;
    x ^= x >> 16u;
    x.x += x.y * 1664525u;
    x.y += x.x * 1664525u;
    return x;
}

float2 NaGlintJitter(float2 s, float2 a, uint level, uint salt)
{
    uint2 u = asuint(int2(s));
    uint2 v = asuint(int2(a));
    uint2 bits = NaGlintHash(NaGlintHash(u) ^ NaGlintHash(v ^ uint2(level, salt)));
    return float2(bits >> 8u) * (1.0 / 16777216.0);
}

float NaGlintNormalCDF(float z)
{
    // Abramowitz-Stegun 7.1.26, evaluated at z/sqrt(2).
    float t = rcp(1.0 + 0.2316418880 * abs(z));
    float polynomial = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741
                         + t * (-1.453152027 + t * 1.061405429))));
    float tail = 0.5 * polynomial * exp(-0.5 * Sq(z));
    return z < 0.0 ? tail : 1.0 - tail;
}

float NaGlintGaussianMass(float2 lo, float2 hi, float2 center, float2 stdev)
{
    float2 lower = (lo - center) / stdev;
    float2 upper = (hi - center) / stdev;
    return max(0.0, NaGlintNormalCDF(upper.x) - NaGlintNormalCDF(lower.x))
         * max(0.0, NaGlintNormalCDF(upper.y) - NaGlintNormalCDF(lower.y));
}

float EvaluateNaGlintLevel(float2 angular, float stdevAngular, float2 uvOnAxes, float2 stdevUV,
                           float density, uint level)
{
    float resA = exp2(float(level));
    float resS = sqrt(density) / resA;
    if (max(abs(uvOnAxes.x), abs(uvOnAxes.y)) * resS >= 4e6)
        return 1.0;

    float2 centerA = clamp(round(angular * resA), 1.0, resA - 1.0);
    float2 centerS = round(uvOnAxes * resS);
    float2 loA = (centerA - 1.0) / resA;
    float2 hiA = (centerA + 1.0) / resA;
    float2 loS = (centerS - 1.0) / resS;
    float2 hiS = (centerS + 1.0) / resS;
    float totalA = max(1e-12, NaGlintGaussianMass(0.0.xx, 1.0.xx, angular, stdevAngular.xx));
    float explicitA = NaGlintGaussianMass(loA, hiA, angular, stdevAngular.xx);
    float explicitS = NaGlintGaussianMass(loS, hiS, uvOnAxes, stdevUV);

    float normA = rcp(NA_TWO_PI * Sq(stdevAngular));
    float normS = rcp(NA_TWO_PI * stdevUV.x * stdevUV.y * density);
    float probabilityScale = normA * normS / totalA;
    // A deterministic peak bound keeps subpixel spikes finite without clipping
    // the stochastic samples, which would change their spatial mean.
    float visibility = min(1.0, 31.0 / max(31.0, 16.0 * probabilityScale));
    float sampled = 0.0;
    [unroll]
    for (uint a = 0u; a < 4u; ++a)
    {
        float2 cellA = centerA + float2(a & 1u, a >> 1u) - 1.0;
        [unroll]
        for (uint s = 0u; s < 4u; ++s)
        {
            float2 cellS = centerS + float2(s & 1u, s >> 1u) - 1.0;
            float2 pointA = (cellA + NaGlintJitter(cellS, cellA, level, 1u)) / resA;
            float2 pointS = (cellS + NaGlintJitter(cellS, cellA, level, 2u)) / resS;
            float2 deltaA = (angular - pointA) / stdevAngular;
            float2 deltaS = (uvOnAxes - pointS) / stdevUV;
            sampled += exp(-0.5 * (dot(deltaA, deltaA) + dot(deltaS, deltaS)));
        }
    }
    return lerp(1.0, saturate(1.0 - explicitA * explicitS / totalA) + probabilityScale * sampled, visibility);
}

float EvaluateGlintyNDF_Na(float3 localH, float alpha, float glintAlpha, float2 uv,
                           float2x2 uvEllipsoid, float glintDensity, float filterSize)
{
    alpha = clamp(alpha, NA_MIN_ROUGHNESS, 1.0);
    float3 stretchedH = float3(localH.xy / alpha, saturate(localH.z));
    float d = rcp(max(1e-12, Sq(alpha * dot(stretchedH, stretchedH))));
    float baseD = d * NA_INV_PI;
    float2 axis1 = float2(uvEllipsoid._m00, uvEllipsoid._m10);
    float2 axis2 = float2(uvEllipsoid._m01, uvEllipsoid._m11);
    float2 axes = float2(length(axis1), length(axis2));
    float area = axes.x * axes.y;
    if (glintAlpha <= 0.0 || glintDensity <= 0.0 || area <= 1e-12 || !all(isfinite(float4(uv, axes))))
        return baseD;
    float density = clamp(glintDensity, 1.0, 1e9);
    float filterWidth = clamp(filterSize, 0.25, 2.0);
    float2 stdevUV = axes * filterWidth;
    float rawLOD = log2(max(1e-12, sqrt(density) * stdevUV.x)) + exp2(filterWidth);
    float fade = smoothstep(1.0, 2.0, rawLOD) * (1.0 - smoothstep(11.0, 12.0, rawLOD))
               * smoothstep(1e-12, 4e-12, area);
    if (fade <= 0.0)
        return baseD;

    float2 uvOnAxes = float2(dot(uv, axis1 / axes.x), dot(uv, axis2 / axes.y));
    float3 h = SafeNormalize(stretchedH, float3(0.0, 0.0, 1.0));
    float2 angular = 0.5 + 0.5 * h.xy * rsqrt(1.0 + h.z);
    float stdevA = max(1e-5, sqrt(d) * min(glintAlpha, 1.0));
    float lod = clamp(rawLOD, 1.0, 12.0);
    uint first = (uint)floor(lod);
    float a = EvaluateNaGlintLevel(angular, stdevA, uvOnAxes, stdevUV, density, first);
    float b = EvaluateNaGlintLevel(angular, stdevA, uvOnAxes, stdevUV, density, min(12u, first + 1u));
    return baseD * lerp(1.0, lerp(a, b, frac(lod)), fade);
}

float EvaluateBaseNDF_WithOptionalGlint(float standardD, float3 localH, float alpha,
                                       float glintAlpha, float2 uv, float2 ddxUV, float2 ddyUV,
                                       float glintDensity, float glintWeight)
{
    float result = standardD;
#if NA_HAS_GLINT
    if (glintWeight > 0.0)
    {
        float2x2 footprint;
        bool valid;
        ComputeGlintUVEllipsoid(ddxUV, ddyUV, footprint, valid);
        if (valid)
        {
            float referenceD = D_GGX_Na(float3(0.0, 0.0, 1.0), localH, localH.z, alpha);
            float glintD = EvaluateGlintyNDF_Na(localH, alpha, glintAlpha, uv, footprint, glintDensity, 1.0);
            result *= lerp(1.0, glintD / max(1e-12, referenceD), saturate(glintWeight));
        }
    }
#endif
    return result;
}

#endif
