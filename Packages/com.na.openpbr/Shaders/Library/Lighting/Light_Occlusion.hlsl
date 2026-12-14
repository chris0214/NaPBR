#ifndef NA_LIGHT_OCCLUSION_INCLUDED
#define NA_LIGHT_OCCLUSION_INCLUDED

float ComputeNaHorizonSpecularOcclusion(float3 reflectedWS, float3 geometricNormalWS)
{
    float h = saturate(1.0 + dot(reflectedWS, geometricNormalWS));
    return h * h;
}

float ComputeNaExposureOcclusion(float3 irradianceForAO, float exposureOcclusionParam)
{
    if (exposureOcclusionParam <= 1e-5)
        return 1.0;
    return saturate(length(max(irradianceForAO, 0.0)) / exposureOcclusionParam);
}

// Jimenez et al. (2016): colored multi-bounce approximation.
float3 EvaluateNaGTAOMultiBounceAO(float visibility, float3 albedo)
{
    float x = saturate(visibility);
    albedo = saturate(albedo);
    float3 a = 2.0404 * albedo - 0.3324;
    float3 b = -4.7951 * albedo + 0.6417;
    float3 c = 2.7552 * albedo + 0.6903;
    return saturate(max(x, ((x * a + b) * x + c) * x));
}

// Lagarde and de Rousiers (2014), with a positive pow base.
float ComputeNaSpecularAO_Lagarde(float NoV, float ao, float roughness)
{
    ao = saturate(ao);
    float x = max(1e-4, saturate(NoV) + ao);
    return saturate(pow(x, exp2(-16.0 * saturate(roughness) - 1.0)) - 1.0 + ao);
}

float ComputeNaMicroShadowingSafe(float NoL, float ao, float strength)
{
    float vis = saturate(lerp(1.0, saturate(ao), saturate(strength)));
    float aperture = 2.0 * vis * vis - 1.0;
    return saturate(abs(NoL) + aperture);
}

#endif
