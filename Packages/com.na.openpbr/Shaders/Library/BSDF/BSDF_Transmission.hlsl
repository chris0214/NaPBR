#ifndef NA_BSDF_TRANSMISSION_INCLUDED
#define NA_BSDF_TRANSMISSION_INCLUDED

#include "../Core/OpenPBR_Math.hlsl"

float3 ComputeTransmissionSigmaA(float3 transmissionColor, float transmissionDepth)
{
    return -log(clamp(transmissionColor, 1e-4, 1.0)) / max(transmissionDepth, 1e-4);
}

float3 EvaluateBeerLambertTransmittance(float3 sigmaA, float distance)
{
    return exp(-sigmaA * max(distance, 0.0));
}

float NaTransmissionShadowOpacity(float coverage, float weight, float3 color, float depth, float thickness)
{
    float3 trans = EvaluateBeerLambertTransmittance(ComputeTransmissionSigmaA(color, depth), thickness);
    return coverage * (1.0 - saturate(weight) * saturate(LuminanceRec709(trans)));
}

float3 EvaluateThinWalledReflectance(float3 E, float transmissionWeight)
{
    return E * (1.0 + transmissionWeight * (1.0 - E) / max(1e-4, 1.0 + E));
}

float EvaluateThinWalledReflectance(float E, float transmissionWeight)
{
    return EvaluateThinWalledReflectance(E.xxx, transmissionWeight).x;
}

float3 ComputeDispersedIOR(float ior, float dispersion, float abbeNumber)
{
    if (dispersion <= 0.0)
        return ior.xxx;
    // Cauchy's n = A + B/lambda^2. Fraunhofer C, d, F, with n(d) = ior.
    const float invLambdaSqC = 1.0 / (0.6562725 * 0.6562725);
    const float invLambdaSqd = 1.0 / (0.5875618 * 0.5875618);
    const float invLambdaSqF = 1.0 / (0.4861327 * 0.4861327);
    float B = dispersion * max(0.0, ior - 1.0) / (max(1.0, abbeNumber) * (invLambdaSqF - invLambdaSqC));
    return max(1.0, ior + B * (float3(invLambdaSqC, invLambdaSqd, invLambdaSqF) - invLambdaSqd));
}

// etaAirToMedium is the absolute medium IOR relative to air. Thickness is
// the distance normal to the slab, or the diameter for the sphere model.
void ComputeSolidRefractionRay(float3 viewDirWS, float3 normalWS, float etaAirToMedium, float thickness,
                               bool sphere, out float3 refractedDirWS, out float travelDistance)
{
    float3 inward = refract(-viewDirWS, normalWS, rcp(max(1e-4, etaAirToMedium)));
    if (dot(inward, inward) < 1e-8)
    {
        refractedDirWS = reflect(-viewDirWS, normalWS);
        travelDistance = 0.0;
        return;
    }
    refractedDirWS = inward;
    float mu = max(1e-4, -dot(inward, normalWS));
    travelDistance = max(0.0, thickness) * (sphere ? mu : min(4.0, rcp(mu)));
}

void ComputeSolidRefractionRay(float3 viewDirWS, float3 normalWS, float etaAirToMedium, float thickness,
                               out float3 refractedDirWS, out float travelDistance)
{
    ComputeSolidRefractionRay(viewDirWS, normalWS, etaAirToMedium, thickness, false, refractedDirWS, travelDistance);
}

float ComputeTransmissionBlurRadius(float perceptualRoughness, float distanceToBackground)
{
    return Sq(saturate(perceptualRoughness)) * max(0.0, distanceToBackground);
}

float3 ComputeThinRefractionDisplacement(float3 viewDirWS, float3 normalWS, float etaAirToMedium,
                                         float thickness, out float travelDistance)
{
    float3 incident = -viewDirWS;
    float cosIncident = max(1e-4, -dot(incident, normalWS));
    float depth = max(0.0, thickness);
    if (etaAirToMedium == 1.0)
    {
        travelDistance = depth / cosIncident;
        return 0.0.xxx;
    }
    float3 refracted = refract(incident, normalWS, rcp(max(1e-4, etaAirToMedium)));
    if (dot(refracted, refracted) < 1e-8)
    {
        travelDistance = 0.0;
        return 0.0.xxx;
    }
    travelDistance = depth / max(1e-4, -dot(refracted, normalWS));
    return travelDistance * refracted - (depth / cosIncident) * incident;
}

#endif
