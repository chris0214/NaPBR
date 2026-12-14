#ifndef NA_OPENPBR_MATH_INCLUDED
#define NA_OPENPBR_MATH_INCLUDED

#include "OpenPBR_Config.hlsl"

#define NA_DEFINE_POW_HELPERS(T) \
    T Sq(T x)   { return x * x; } \
    T Pow4(T x) { return Sq(Sq(x)); } \
    T Pow5(T x) { return Pow4(x) * x; } \
    T Pow6(T x) { return Pow4(x) * Sq(x); }
NA_DEFINE_POW_HELPERS(float)
NA_DEFINE_POW_HELPERS(float2)
NA_DEFINE_POW_HELPERS(float3)
NA_DEFINE_POW_HELPERS(float4)
#undef NA_DEFINE_POW_HELPERS

float Max3(float3 x) { return max(max(x.x, x.y), x.z); }
float Min3(float3 x) { return min(min(x.x, x.y), x.z); }
float Max3(float x, float y, float z) { return max(max(x, y), z); }
float Min3(float x, float y, float z) { return min(min(x, y), z); }

// Preserve the sign of a small denominator, including negative zero.
float SafeRcp(float x)
{
    float magnitude = asfloat(asuint(max(abs(x), NA_EPS)) | (asuint(x) & 0x80000000u));
    return rcp(magnitude);
}
float2 SafeRcp(float2 x) { return float2(SafeRcp(x.x), SafeRcp(x.y)); }
float3 SafeRcp(float3 x) { return float3(SafeRcp(x.x), SafeRcp(x.y), SafeRcp(x.z)); }
float4 SafeRcp(float4 x) { return float4(SafeRcp(x.x), SafeRcp(x.y), SafeRcp(x.z), SafeRcp(x.w)); }

float SafeDiv(float n, float d) { return n * SafeRcp(d); }
float2 SafeDiv(float2 n, float2 d) { return n * SafeRcp(d); }
float3 SafeDiv(float3 n, float3 d) { return n * SafeRcp(d); }
float4 SafeDiv(float4 n, float4 d) { return n * SafeRcp(d); }
float2 SafeDiv(float2 n, float d) { return n * SafeRcp(d); }
float3 SafeDiv(float3 n, float d) { return n * SafeRcp(d); }
float4 SafeDiv(float4 n, float d) { return n * SafeRcp(d); }

float SafeSqrt(float x) { return sqrt(max(0.0, x)); }
float2 SafeSqrt(float2 x) { return sqrt(max(0.0, x)); }
float3 SafeSqrt(float3 x) { return sqrt(max(0.0, x)); }
float4 SafeSqrt(float4 x) { return sqrt(max(0.0, x)); }

#define NA_DEFINE_SAFE_NORMALIZE(T) \
    T SafeNormalize(T v, T fallback) \
    { \
        float lengthSq = dot(v, v); \
        return lengthSq > Sq(NA_EPS) ? v * rsqrt(max(lengthSq, Sq(NA_EPS))) : fallback; \
    } \
    T SafeNormalize(T v) { return SafeNormalize(v, (T)0.0); }
NA_DEFINE_SAFE_NORMALIZE(float2)
NA_DEFINE_SAFE_NORMALIZE(float3)
NA_DEFINE_SAFE_NORMALIZE(float4)
#undef NA_DEFINE_SAFE_NORMALIZE

float LuminanceRec709(float3 linearRGB)
{
    return dot(linearRGB, float3(0.2126, 0.7152, 0.0722));
}

// Cubic transition from valueAtZero to identity with matching first derivative.
float RemapAlmostIdentity(float x, float threshold, float valueAtZero)
{
    if (x >= threshold || threshold <= NA_EPS)
        return x;
    float t = saturate(x / threshold);
    return valueAtZero + Sq(t) * ((2.0 * valueAtZero - threshold) * t
                                + 2.0 * threshold - 3.0 * valueAtZero);
}

// Rounded powers of the reciprocal plastic constant in 32-bit fixed point.
static const uint2 NA_R2_STEP = uint2(0xc13fa9a9u, 0x91e10da6u);

float2 NoiseR2(uint index)
{
    // Convert the high 24 bits so the result is always below 1.
    uint2 bits = index * NA_R2_STEP + 0x80000000u;
    return float2(bits >> 8u) * (1.0 / 16777216.0);
}

// Screen-space R2 dithering. Each pixel has a stable scalar in [0,1).
float NoiseR2Scalar(float2 pixelCoord)
{
    uint2 pixel = uint2(max(pixelCoord, 0.0));
    uint bits = pixel.x * NA_R2_STEP.x + pixel.y * NA_R2_STEP.y + 0x80000000u;
    return float(bits >> 8u) * (1.0 / 16777216.0);
}

// 16-level Hilbert curve, covering a 65536 x 65536 pixel grid.
uint HilbertIdx(uint2 pixel)
{
    uint2 p = pixel & 0xffffu;
    uint index = 0u;
    [loop]
    for (uint level = 32768u; level != 0u; level >>= 1u)
    {
        uint xBit = (p.x & level) != 0u ? 1u : 0u;
        uint yBit = (p.y & level) != 0u ? 1u : 0u;
        index += level * level * ((3u * xBit) ^ yBit);
        if (yBit == 0u)
        {
            if (xBit != 0u)
                p = 65535u - p;
            p = p.yx;
        }
    }
    return index;
}

float3 GetOrthonormalTangent(float3 normal)
{
    float3 n = SafeNormalize(normal, float3(0.0, 0.0, 1.0));
    float3 axis = abs(n.z) < 0.999 ? float3(0.0, 0.0, 1.0) : float3(0.0, 1.0, 0.0);
    return SafeNormalize(cross(axis, n), float3(1.0, 0.0, 0.0));
}

float3x3 OrthonormalizeTBN(float3 normal, float3 tangent, float handedness)
{
    float3 n = SafeNormalize(normal, float3(0.0, 0.0, 1.0));
    float3 t = tangent - dot(tangent, n) * n;
    float lengthSq = dot(t, t);
    if (lengthSq > Sq(NA_EPS))
        t *= rsqrt(lengthSq);
    else
        t = GetOrthonormalTangent(n);
    float3 b = cross(n, t) * (handedness < 0.0 ? -1.0 : 1.0);
    return float3x3(t, b, n);
}

// HLSL constructor stores T, B, N as rows. Use mul(normalTS, tangentToWorld).
// Pass the mesh tangent sign times the transform's mirror sign in tangentWS.w.
float3x3 CreateTangentToWorld(float3 normalWS, float4 tangentWS)
{
    return OrthonormalizeTBN(normalWS, tangentWS.xyz, tangentWS.w);
}

float3x3 OrthonormalizeTBN(float3x3 tangentToWorld)
{
    float handedness = dot(cross(tangentToWorld[2], tangentToWorld[0]), tangentToWorld[1]);
    return OrthonormalizeTBN(tangentToWorld[2], tangentToWorld[0], handedness);
}

float3 UnpackScaleNormalNa(float4 packedNormal, float normalScale)
{
    // Unity RG/BC5 stores X in R with A=1. DXT5nm stores X in A with R=1.
    float2 xy = (float2(packedNormal.r * packedNormal.a, packedNormal.g) * 2.0 - 1.0)
              * normalScale;
    float z = SafeSqrt(1.0 - dot(xy, xy));
    return SafeNormalize(float3(xy, z), float3(0.0, 0.0, 1.0));
}

float3 RNMBlendNormals(float3 baseNormal, float3 detailNormal)
{
    // Reoriented normal mapping for tangent-space normals, with a safe fallback.
    float3 t = baseNormal + float3(0.0, 0.0, 1.0);
    float3 u = detailNormal * float3(-1.0, -1.0, 1.0);
    return SafeNormalize(t * dot(t, u) - u * t.z, baseNormal);
}

// Right-handed rotation in radians. Apply with mul(rotation, vector).
float3x3 AngleAxis3x3(float angleRadians, float3 axis)
{
    if (dot(axis, axis) <= Sq(NA_EPS))
        return float3x3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0);
    axis = SafeNormalize(axis);
    float s, c;
    sincos(angleRadians, s, c);
    float t = 1.0 - c;
    float x = axis.x, y = axis.y, z = axis.z;
    return float3x3(
        t*x*x + c,   t*x*y - s*z, t*x*z + s*y,
        t*y*x + s*z, t*y*y + c,   t*y*z - s*x,
        t*z*x - s*y, t*z*y + s*x, t*z*z + c);
}

float IorToF0(float ior, float outsideIOR)
{
    return Sq(SafeDiv(ior - outsideIOR, ior + outsideIOR));
}
float3 IorToF0(float3 ior, float outsideIOR)
{
    return Sq(SafeDiv(ior - outsideIOR, ior + outsideIOR));
}
float IorToF0(float relativeIOR) { return IorToF0(relativeIOR, 1.0); }
float3 IorToF0(float3 relativeIOR) { return IorToF0(relativeIOR, 1.0); }

// F0 alone cannot distinguish eta from 1/eta. Return the eta >= 1 branch.
float F0ToIor(float f0)
{
    float rootF0 = sqrt(clamp(f0, 0.0, 1.0 - NA_EPS));
    return SafeDiv(1.0 + rootF0, 1.0 - rootF0);
}
float3 F0ToIor(float3 f0)
{
    return float3(F0ToIor(f0.x), F0ToIor(f0.y), F0ToIor(f0.z));
}

float PerceptualRoughnessToRoughness(float perceptualRoughness)
{
    return max(NA_MIN_ROUGHNESS, Sq(saturate(perceptualRoughness)));
}
float RoughnessToPerceptualRoughness(float roughness)
{
    return sqrt(clamp(roughness, NA_MIN_ROUGHNESS, 1.0));
}

#endif
