#ifndef NA_BSDF_DIFFUSE_EON_INCLUDED
#define NA_BSDF_DIFFUSE_EON_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"

static const float NA_EON_C1 = 0.5 - (2.0 / 3.0) * NA_INV_PI;
static const float NA_EON_C2 = 2.0 / 3.0 - (28.0 / 15.0) * NA_INV_PI;

float E_FON_Approx(float mu, float r)
{
    float x = 1.0 - saturate(mu);
    float g = x * (0.0571085289 + x * (0.491881867 + x * (-0.332181442 + x * 0.0714429953)));
    return min(1.0, (1.0 + r * g) / (1.0 + r * NA_EON_C1));
}

float E_FON_Avg(float r) { return (1.0 + r * NA_EON_C2) / (1.0 + r * NA_EON_C1); }

float3 EvaluateDiffuseHemisphericalAlbedo_EON(float3 rho, float r)
{
    float avg = E_FON_Avg(saturate(r));
    return rho * avg / max(1e-6, 1.0 - rho * (1.0 - avg));
}

float3 EvaluateDiffuse_EON(float3 rho, float r, float3 N, float3 V, float3 L, float NoV, float NoL)
{
    r = saturate(r);
    if (r <= 1e-4)
        return rho * NA_INV_PI;
    float s = dot(L, V) - NoL * NoV;
    float sOverT = s > 0.0 ? s / max(max(NoL, NoV), 1e-5) : s;
    float3 singleScatter = (rho * NA_INV_PI) * ((1.0 + r * sOverT) / (1.0 + r * NA_EON_C1));
    float escape = (1.0 - E_FON_Approx(NoV, r)) * (1.0 - E_FON_Approx(NoL, r));
    return singleScatter + (rho * EvaluateDiffuseHemisphericalAlbedo_EON(rho, r))
         * (NA_INV_PI * escape / max(1e-7, 1.0 - E_FON_Avg(r)));
}

float3 EvaluateDiffuseIBL_EON(float3 rho, float r, float NoV)
{
    r = saturate(r);
    if (r <= 1e-4)
        return rho;
    return rho * lerp(EvaluateDiffuseHemisphericalAlbedo_EON(rho, r), 1.0.xxx, E_FON_Approx(NoV, r));
}

#endif
