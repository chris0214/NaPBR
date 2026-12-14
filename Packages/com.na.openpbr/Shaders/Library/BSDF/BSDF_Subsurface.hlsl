#ifndef NA_BSDF_SUBSURFACE_INCLUDED
#define NA_BSDF_SUBSURFACE_INCLUDED

#include "../Core/OpenPBR_LUT.hlsl"
#include "../Core/OpenPBR_Math.hlsl"

float3 ComputeSubsurfaceNormalWS(float3 shadingNormalWS, float3 geometricNormalWS, float normalBlur)
{
    return SafeNormalize(lerp(shadingNormalWS, geometricNormalWS, saturate(normalBlur)), shadingNormalWS);
}

void PrepareNaSubsurface(NaSurfaceInputs s, NaGeometryContext g, inout NaBSDFContext bsdf)
{
    float3 radius = max(s.subsurfaceRadius, 1e-4);
    float3 distanceMM = max(1e-4, s.subsurfaceScale * radius);
    bsdf.subsurfaceCurvature = NaSSSRow(g.curvature * saturate(s.subsurfaceCurvatureMask) * distanceMM);
    float depth = saturate(s.thickness) * max(0.0, s.subsurfaceThicknessScale);
    float3 trans = exp(-depth / max(radius / Max3(radius), 0.05));
    float3 base = bsdf.baseDiffuseAlbedo;
    float3 deep = base * lerp(1.0.xxx, base, 0.5 * saturate(depth * 0.25));
    bsdf.subsurfaceTransmittance = trans;
    bsdf.subsurfaceWeight = saturate(s.subsurfaceWeight);
    bsdf.subsurfaceColor = saturate(s.baseWeight) * saturate(s.subsurfaceColor);
    bsdf.subsurfaceBody = lerp(deep, bsdf.subsurfaceColor, trans);
    bsdf.subsurfaceNormalWS = ComputeSubsurfaceNormalWS(g.normalWS, g.geometricNormalWS, s.subsurfaceNormalBlur);
    bsdf.subsurfaceDistortion = saturate(s.subsurfaceDistortion);
    float phase = exp2(2.0 * (clamp(s.subsurfaceScatterAnisotropy, -0.8, 0.9) - 0.55));
    bsdf.subsurfacePower = clamp(s.subsurfacePower * phase, 1e-4, 128.0);
}

float3 NaSubsurfaceAlbedo(NaBSDFContext bsdf)
{
    return lerp(bsdf.subsurfaceBody, bsdf.subsurfaceColor, 0.5 * bsdf.subsurfaceTransmittance);
}

float3 EvaluateSubsurface_DirectCosWeighted(NaGeometryContext g, NaBSDFContext bsdf, NaDirectLight light)
{
    float NoL = dot(bsdf.subsurfaceNormalWS, light.direction);
    float3 trans = bsdf.subsurfaceTransmittance;
    float3 shadow = NaSSSPenumbra(light.visibility, bsdf.subsurfaceCurvature);
    float3 front = 0.0;
    [branch] if (light.visibility > 0.0)
        front = bsdf.subsurfaceBody * NaSSSDiffusion(NoL, bsdf.subsurfaceCurvature) * shadow * light.surfaceVisibility;
    float3 backShadow = lerp(shadow, max(shadow, 0.35 * saturate(light.exposure) * trans), trans);
    // Rotate the lobe instead of warping the incoming directions; rotation preserves solid angle.
    float3 axis = SafeNormalize(-g.viewDirWS - g.normalWS * bsdf.subsurfaceDistortion, -g.viewDirWS);
    float power = bsdf.subsurfacePower;
    float back = (0.5 * (power + 1.0)) * pow(saturate(dot(axis, light.direction)), power);
    return NA_INV_PI * lerp(front, bsdf.subsurfaceColor * back * backShadow, 0.5 * trans);
}

float3 EvaluateSubsurface_Indirect(NaBSDFContext bsdf, NaIndirectEnv env, float3 viewBackEnvRadiance)
{
    float3 back = env.hasBackDiffuseIrradiance ? lerp(env.backDiffuseIrradiance, viewBackEnvRadiance, 0.5)
                                             : viewBackEnvRadiance;
    back *= saturate(env.exposureOcclusion);
    return lerp(bsdf.subsurfaceBody * env.diffuseIrradiance, bsdf.subsurfaceColor * back,
                0.5 * bsdf.subsurfaceTransmittance);
}

#endif
