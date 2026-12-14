#ifndef NA_BSDF_FRESNEL_INCLUDED
#define NA_BSDF_FRESNEL_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Structs.hlsl"

float F_Schlick_Scalar(float f0, float f90, float cosTheta)
{
    return lerp(f0, f90, Pow5(1.0 - saturate(cosTheta)));
}

float3 F_Schlick(float3 f0, float3 f90, float cosTheta)
{
    return lerp(f0, f90, Pow5(1.0 - saturate(cosTheta)));
}

float F_Dielectric_Schlick(float cosTheta, float f0)
{
    return F_Schlick_Scalar(f0, 1.0, cosTheta);
}

// eta is substrate IOR / incident IOR for a positive incidence cosine.
float F_Dielectric_Exact(float cosThetaI, float eta)
{
    eta = max(eta, 1e-4);
    if (cosThetaI < 0.0)
        eta = rcp(eta);
    if (abs(eta - 1.0) < 1e-6)
        return 0.0;
    float mu = saturate(abs(cosThetaI));
    float cosThetaTSq = 1.0 - (1.0 - Sq(mu)) / Sq(eta);
    if (cosThetaTSq <= 0.0)
        return 1.0;
    float cosT = sqrt(cosThetaTSq);
    float rs = (mu - eta * cosT) / max(1e-8, mu + eta * cosT);
    float rp = (eta * mu - cosT) / max(1e-8, eta * mu + cosT);
    return 0.5 * (Sq(rs) + Sq(rp));
}

float F_Dielectric_Avg(float f0) { return (20.0 / 21.0) * f0 + (1.0 / 21.0); }

float NaDielectricInterfaceContrast(float relativeIOR)
{
    return smoothstep(0.0, 0.02, abs(relativeIOR - 1.0));
}

float3 ComputeF82CoefficientB(float3 F0, float3 F82Tint)
{
    return F_Schlick(F0, 1.0.xxx, 1.0 / 7.0) * (1.0 - saturate(F82Tint)) * 17.6513846022;
}

float3 F_Conductor_F82(float cosTheta, float3 F0, float3 coeffB)
{
    float mu = saturate(cosTheta);
    return saturate(F_Schlick(F0, 1.0.xxx, mu) - coeffB * mu * Pow6(1.0 - mu));
}

// The analytic moment and GGX lookup table integrate the unclamped F82 polynomial.
// Low F0 with a near-black F82 tint can have a negative interval, so pointwise
// clamping in direct lighting will differ from these integrated moments.
float3 F_Conductor_F82_Avg(float3 F0, float3 coeffB)
{
    return saturate((20.0 / 21.0) * F0 + (1.0 / 21.0) - coeffB * (1.0 / 126.0));
}

float3 ComputeKullaContyFms(float3 F_avg, float E_avg)
{
    return Sq(F_avg) * E_avg / max(1e-5, 1.0 - F_avg * (1.0 - E_avg));
}

float EvaluateKullaContyDirectKernel(NaGGXMultiScatterSample outgoing, NaGGXMultiScatterSample incoming)
{
    float missingAvg = 1.0 - 0.5 * (outgoing.E_avg + incoming.E_avg);
    // GGX_MS is RGBA32F. Even a small positive mean has finite directional
    // mass at grazing angles; discarding it creates a jump on smooth metal.
    if (missingAvg <= 0.0)
        return 0.0;
    return (NA_INV_PI * max(0.0, 1.0 - outgoing.E_ss) * max(0.0, 1.0 - incoming.E_ss)) / missingAvg;
}

float3 EvaluateConductorIBLReflectance(float3 F0, float3 coeffB, float3 F_avg, NaGGXMultiScatterSample ggx)
{
    float3 singleScatter = max(0.0, F0 * ggx.A + ggx.B - coeffB * ggx.C_F82);
    float3 total = saturate(singleScatter + ComputeKullaContyFms(F_avg, ggx.E_avg) * max(0.0, 1.0 - ggx.E_ss));
    return lerp(total, 1.0.xxx, step(1.0, F0) * step(coeffB, 0.0));
}

float3 EvaluateDielectricIBLReflectance(float3 f0, NaGGXMultiScatterSample ggx)
{
    return EvaluateConductorIBLReflectance(f0, 0.0.xxx, (20.0 / 21.0) * f0 + (1.0 / 21.0), ggx);
}

float EvaluateDielectricIBLReflectance(float f0, NaGGXMultiScatterSample ggx)
{
    return EvaluateDielectricIBLReflectance(f0.xxx, ggx).x;
}

// Degree-eight Chebyshev fits to cosine integrals of the stored GGX
// bilinear texture, with exact analytic mirror endpoints. Clenshaw evaluation.
static const float NA_GGX_B_AVG_FIT[9] = {
    0.023581119478, -0.025592473722, 0.002907943645, 0.003351168191, -0.001656946944,
    -0.000048280585, 0.000360880098, -0.000155289247, 0.000012509764
};
static const float NA_GGX_C_AVG_FIT[9] = {
    0.004251976426, -0.004232802838, 0.000141961951, 0.000657956448, -0.000183274151,
    -0.000087289482, 0.000071649121, -0.000008805096, -0.000010474899
};

float EvaluateNaChebyshev8(float x, const float coefficients[9])
{
    float next = 0.0;
    float afterNext = 0.0;
    [unroll]
    for (int i = 8; i >= 1; --i)
    {
        float current = (2.0 * x) * next - afterNext + coefficients[i];
        afterNext = next;
        next = current;
    }
    return x * next - afterNext + coefficients[0];
}

float EvaluateGGXSchlickB_Avg(float perceptualRoughness)
{
    float r = saturate(perceptualRoughness);
    if (r == 0.0)
        return 1.0 / 21.0;
    return max(0.0, EvaluateNaChebyshev8(2.0 * r - 1.0, NA_GGX_B_AVG_FIT) - 0.000031333786 * Pow4(1.0 - r));
}

float EvaluateGGXF82C_Avg(float perceptualRoughness)
{
    float r = saturate(perceptualRoughness);
    if (r == 0.0)
        return 1.0 / 126.0;
    return max(0.0, EvaluateNaChebyshev8(2.0 * r - 1.0, NA_GGX_C_AVG_FIT) - 0.000006271481 * Pow4(1.0 - r));
}

float3 EvaluateConductorHemisphericalAlbedo(float3 F0, float3 coeffB, float3 F_avg,
                                           float E_avg, float perceptualRoughness)
{
    float B = EvaluateGGXSchlickB_Avg(perceptualRoughness);
    float C = EvaluateGGXF82C_Avg(perceptualRoughness);
    float3 singleScatter = max(0.0, F0 * max(0.0, E_avg - B) + B - coeffB * C);
    float3 total = saturate(singleScatter + ComputeKullaContyFms(F_avg, E_avg) * (1.0 - E_avg));
    return lerp(total, 1.0.xxx, step(1.0, F0) * step(coeffB, 0.0));
}

float3 EvaluateDielectricSpecHemisphericalAlbedo(float3 f0, float E_avg, float perceptualRoughness)
{
    float B = EvaluateGGXSchlickB_Avg(perceptualRoughness);
    float3 total = f0 * max(0.0, E_avg - B) + B
                 + ComputeKullaContyFms((20.0 / 21.0) * f0 + (1.0 / 21.0), E_avg) * (1.0 - E_avg);
    return lerp(saturate(total), 1.0.xxx, step(1.0, f0));
}

float EvaluateDielectricSpecHemisphericalAlbedo(float f0, float E_avg, float perceptualRoughness)
{
    return EvaluateDielectricSpecHemisphericalAlbedo(f0.xxx, E_avg, perceptualRoughness).x;
}

float3 ComputeNormalizedInterfaceTransmission(float3 E_view, float3 E_light, float3 E_avg)
{
    // Cosine normalization is exact for a Lambert underlayer. Directional
    // underlayers change the distribution of incoming directions, so this
    // reciprocal product alone does not close their direct white furnace.
    return (1.0 - saturate(E_view)) * (1.0 - saturate(E_light)) / max(1e-4, 1.0 - saturate(E_avg));
}

#endif
