#ifndef NA_OPENPBR_EVALUATE_INCLUDED
#define NA_OPENPBR_EVALUATE_INCLUDED

#include "../Core/OpenPBR_LUT.hlsl"
#include "BSDF_Microfacet.hlsl"
#include "BSDF_Fresnel.hlsl"
#include "BSDF_DiffuseEON.hlsl"
#if NA_HAS_COAT
#include "BSDF_Coat.hlsl"
#endif
#if NA_HAS_THINFILM
#include "BSDF_ThinFilm.hlsl"
#endif
#if NA_HAS_FUZZ
#include "BSDF_FuzzZeltner.hlsl"
#endif
#if NA_HAS_SSS
#include "BSDF_Subsurface.hlsl"
#endif
#if NA_HAS_TRANSMISSION
#include "BSDF_Transmission.hlsl"
#endif
#if NA_HAS_GLINT
#include "BSDF_Glint2025.hlsl"
#endif

struct NaShadingResult
{
    float3 diffuse;
    float3 specular;
    float reflectivity;
};

float3 NaTotalRadiance(NaShadingResult r) { return r.diffuse + r.specular; }

float NaCoatWeight(NaSurfaceInputs s)
{
#if NA_HAS_WETNESS
    return saturate(max(s.coatWeight, s.wetnessAmount));
#elif NA_HAS_COAT
    return saturate(s.coatWeight);
#else
    return 0.0;
#endif
}

float NaCoatIOR(NaSurfaceInputs s)
{
    float ior = s.coatIOR;
#if NA_HAS_WETNESS
    ior = lerp(ior, 1.333, saturate(s.wetnessAmount));
#endif
    return max(1.0, ior);
}

float3 NaFuzzNormal(NaGeometryContext g, float coatWeight)
{
    return SafeNormalize(lerp(g.normalWS, g.coatNormalWS, coatWeight), g.normalWS);
}

float3 NaDielectricStrength(NaSurfaceInputs s) { return saturate(s.specularWeight) * saturate(s.specularColor); }

float3 NaFilmDielectricFresnel(NaSurfaceInputs s, NaBSDFContext bsdf, float mu)
{
    float3 F = bsdf.dielectricInterfaceContrast * F_Schlick(bsdf.dielectricF0, 1.0.xxx, mu);
#if NA_HAS_THINFILM
    if (bsdf.thinFilmWeight > 0.0)
    {
        float3 film = EvalThinFilmIridescenceDielectric(bsdf.thinFilmOutsideIOR, bsdf.thinFilmIOR, mu,
                                                       bsdf.thinFilmThicknessNm, max(1e-4, s.specularIOR));
        F = lerp(F, film, bsdf.thinFilmWeight);
    }
#endif
    return F;
}

float3 NaThinWallGain(float3 reflectance, NaBSDFContext bsdf)
{
#if NA_HAS_THIN_WALLED
    if (bsdf.transmissionThinWalled)
        return 1.0 + bsdf.transmissionWeight * (1.0 - reflectance) / (1.0 + reflectance);
#endif
    return 1.0.xxx;
}

float3 NaDielectricDirectional(NaSurfaceInputs s, NaBSDFContext bsdf, NaGGXMultiScatterSample ggx, float mu)
{
    float3 E = bsdf.dielectricInterfaceContrast * EvaluateDielectricIBLReflectance(bsdf.dielectricF0, ggx);
#if NA_HAS_THINFILM
    if (bsdf.thinFilmWeight > 0.0)
    {
        // The split-sum texture cannot integrate an arbitrary film spectrum.
        // Replace the single-scatter color at a representative incidence angle.
        float3 film = EvalThinFilmIridescenceDielectric(bsdf.thinFilmOutsideIOR, bsdf.thinFilmIOR, mu,
                                                       bsdf.thinFilmThicknessNm, max(1e-4, s.specularIOR));
        float3 ms = bsdf.dielectricInterfaceContrast * ComputeKullaContyFms(F_Dielectric_Avg(bsdf.dielectricF0.x).xxx, ggx.E_avg);
        float3 filmE = film * ggx.E_ss + ms * (1.0 - ggx.E_ss);
        E = lerp(E, filmE, bsdf.thinFilmWeight);
    }
#endif
    E = saturate(E * NaDielectricStrength(s));
    return E * NaThinWallGain(E, bsdf);
}

float3 NaMetalDirectional(NaBSDFContext bsdf, float mu)
{
    NaGGXMultiScatterSample ggx = bsdf.baseGGX;
    float3 E = EvaluateConductorIBLReflectance(bsdf.metalF0, bsdf.metalCoeffB, bsdf.metalF_avg, ggx);
#if NA_HAS_THINFILM
    if (bsdf.thinFilmWeight > 0.0)
    {
        float3 film = EvalThinFilmIridescenceConductor(bsdf.thinFilmOutsideIOR, bsdf.thinFilmIOR, mu,
                                                      bsdf.thinFilmThicknessNm, bsdf.metalF0);
        float3 filmE = film * ggx.E_ss + ComputeKullaContyFms(bsdf.metalF_avg, ggx.E_avg) * (1.0 - ggx.E_ss);
        E = lerp(E, filmE, bsdf.thinFilmWeight);
    }
#endif
    return E;
}

float3 NaDielectricAverage(NaSurfaceInputs s, NaBSDFContext bsdf, float roughness, float E_avg)
{
    float3 result = NaDielectricStrength(s) * bsdf.dielectricInterfaceContrast
                  * EvaluateDielectricSpecHemisphericalAlbedo(bsdf.dielectricF0, E_avg, roughness);
#if NA_HAS_THINFILM || NA_HAS_THIN_WALLED
    bool integrate = false;
#if NA_HAS_THINFILM
    integrate = bsdf.thinFilmWeight > 0.0;
#endif
#if NA_HAS_THIN_WALLED
    integrate = integrate || bsdf.transmissionThinWalled;
#endif
    if (integrate)
    {
        // Four-point Gauss-Legendre on u=mu^2, which removes the cosine weight.
        const float4 mu = sqrt(float4(0.0694318442, 0.3300094782, 0.6699905218, 0.9305681558));
        const float4 w = float4(0.1739274226, 0.3260725774, 0.3260725774, 0.1739274226);
        float3 E = 0.0.xxx;
        [unroll]
        for (int i = 0; i < 4; ++i)
            E += w[i] * NaDielectricDirectional(s, bsdf, SampleNaGGXMultiScatterLUT(mu[i], roughness), mu[i]);
        result = E;
    }
#endif
    return result;
}

float3 NaMetalAverage(NaBSDFContext bsdf)
{
    float3 result = EvaluateConductorHemisphericalAlbedo(bsdf.metalF0, bsdf.metalCoeffB, bsdf.metalF_avg,
                                                        bsdf.baseGGX.E_avg, bsdf.basePerceptualRoughness);
#if NA_HAS_THINFILM
    if (bsdf.thinFilmWeight > 0.0)
    {
        const float4 mu = sqrt(float4(0.0694318442, 0.3300094782, 0.6699905218, 0.9305681558));
        const float4 w = float4(0.1739274226, 0.3260725774, 0.3260725774, 0.1739274226);
        float3 E = 0.0.xxx;
        [unroll]
        for (int i = 0; i < 4; ++i)
        {
            NaBSDFContext atAngle = bsdf;
            atAngle.baseGGX = SampleNaGGXMultiScatterLUT(mu[i], bsdf.basePerceptualRoughness);
            E += w[i] * NaMetalDirectional(atAngle, mu[i]);
        }
        result = E;
    }
#endif
    return result;
}

NaBSDFContext PrepareNaBSDFContext(NaSurfaceInputs s, inout NaGeometryContext g)
{
    NaBSDFContext bsdf = (NaBSDFContext)0;
    float weight = saturate(s.baseWeight);
    float coatWeight = NaCoatWeight(s);
    float coatIOR = NaCoatIOR(s);
    float ior = max(1e-4, s.specularIOR);
    g.normalWS = SafeNormalize(g.normalWS, g.geometricNormalWS);
#if NA_HAS_WETNESS
    g.normalWS = SafeNormalize(lerp(g.normalWS, g.geometricNormalWS, saturate(s.wetnessAmount)), g.normalWS);
#endif
    g.NoV = max(NA_MIN_NDOTV, dot(g.normalWS, g.viewDirWS));
    g.coatNormalWS = g.geometricNormalWS;
#if NA_HAS_COAT_NORMAL
    float3 T, B;
    ComputeRotatedTangentFrame(g.geometricNormalWS, g.tangentWS, g.bitangentWS, 0.0, T, B);
    float3 coatN = float3(s.coatNormalTS.xy * max(0.0, s.coatNormalScale), s.coatNormalTS.z);
    g.coatNormalWS = SafeNormalize(mul(coatN, float3x3(T, B, g.geometricNormalWS)), g.geometricNormalWS);
#endif
    g.coatNoV = max(NA_MIN_NDOTV, dot(g.coatNormalWS, g.viewDirWS));
    float baseR = ApplyGeometricSpecularAA(s.specularRoughness, g.geometricNormalWS, s.specAAVariance, s.specAAThreshold);
    bsdf.baseAlpha = PerceptualRoughnessToRoughness(baseR);
    bsdf.coatBaseConvolvedAlpha = bsdf.baseAlpha;
#if NA_HAS_COAT
    bsdf.coatInterfaceContrast = NaDielectricInterfaceContrast(coatIOR);
    bsdf.coatDarkeningDelta = 1.0.xxx;
    bsdf.coatPathAbsorption = 1.0.xxx;
    float coatR = s.coatRoughness;
#if NA_HAS_WETNESS
    coatR = lerp(coatR, 0.03, saturate(s.wetnessAmount));
#endif
    bsdf.coatPerceptualRoughness = ApplyGeometricSpecularAA(coatR, g.geometricNormalWS, s.specAAVariance, s.specAAThreshold);
    bsdf.coatAlpha = PerceptualRoughnessToRoughness(bsdf.coatPerceptualRoughness);
    if (coatWeight > 0.0)
    {
        bsdf.coatBaseConvolvedAlpha = ComputeCoatConvolvedBaseAlpha(bsdf.baseAlpha, bsdf.coatAlpha,
                                                                  coatWeight * bsdf.coatInterfaceContrast);
        bsdf.coatF0 = IorToF0(coatIOR);
        bsdf.coatGGX = SampleNaGGXMultiScatterLUT(g.coatNoV, bsdf.coatPerceptualRoughness);
        bsdf.coatPathAbsorption = ComputeCoatPathAbsorptionIBL(coatIOR, coatWeight, s.coatColor, g.coatNoV);
    }
#endif
    bsdf.basePerceptualRoughness = RoughnessToPerceptualRoughness(bsdf.coatBaseConvolvedAlpha);
    bsdf.baseGGX = SampleNaGGXMultiScatterLUT(g.NoV, bsdf.basePerceptualRoughness);
    float3 iblNormal = g.normalWS;
    float3 coatIBLNormal = g.coatNormalWS;
#if NA_HAS_ANISOTROPY || NA_HAS_GLINT
    ComputeRotatedTangentFrame(g.normalWS, g.tangentWS, g.bitangentWS, s.anisotropyRotation,
                               bsdf.anisotropicT, bsdf.anisotropicB);
#endif
#if NA_HAS_ANISOTROPY
    iblNormal = ComputeAnisotropicBentNormal(g.normalWS, g.viewDirWS, bsdf.anisotropicT, bsdf.anisotropicB,
                                          s.specularAnisotropy, bsdf.basePerceptualRoughness);
#if NA_HAS_COAT
    if (coatWeight > 0.0)
    {
        float3 coatT, coatB;
        ComputeRotatedTangentFrame(g.coatNormalWS, g.tangentWS, g.bitangentWS, s.anisotropyRotation, coatT, coatB);
        coatIBLNormal = ComputeAnisotropicBentNormal(g.coatNormalWS, g.viewDirWS, coatT, coatB,
                                                    s.coatAnisotropy, bsdf.coatPerceptualRoughness);
    }
#endif
#endif
    g.reflectedWS = reflect(-g.viewDirWS, iblNormal);
    g.coatReflectedWS = reflect(-g.viewDirWS, coatIBLNormal);
    bsdf.baseDiffuseAlbedo = weight * saturate(s.baseColor.rgb);
    bsdf.baseDiffuseRoughness = saturate(s.baseDiffuseRoughness);
    bsdf.baseDiffuseEffectiveAlbedo = EvaluateDiffuseIBL_EON(bsdf.baseDiffuseAlbedo, bsdf.baseDiffuseRoughness, g.NoV);
    bsdf.metalF0 = bsdf.baseDiffuseAlbedo;
    bsdf.metalCoeffB = ComputeF82CoefficientB(bsdf.metalF0, s.specularColor);
    bsdf.metalF_avg = F_Conductor_F82_Avg(bsdf.metalF0, bsdf.metalCoeffB);
    // The existing Core fields store F_ms, not the retired view-only multiplier.
    bsdf.metalMultiScatterCompensation = ComputeKullaContyFms(bsdf.metalF_avg, bsdf.baseGGX.E_avg);
    bsdf.dielectricRelativeIOR = lerp(ior, ior / coatIOR, coatWeight);
    bsdf.dielectricInterfaceContrast = NaDielectricInterfaceContrast(bsdf.dielectricRelativeIOR);
    bsdf.dielectricF0 = IorToF0(bsdf.dielectricRelativeIOR).xxx;
    bsdf.dielectricMultiScatterCompensation = bsdf.dielectricInterfaceContrast
                                           * ComputeKullaContyFms(F_Dielectric_Avg(bsdf.dielectricF0.x).xxx,
                                                                   bsdf.baseGGX.E_avg);
#if NA_HAS_THINFILM
    bsdf.thinFilmWeight = ThinFilmEffectiveWeight(s.thinFilmThickness, s.thinFilmWeight);
    bsdf.thinFilmThicknessNm = s.thinFilmThickness;
    bsdf.thinFilmIOR = s.thinFilmIOR;
    bsdf.thinFilmOutsideIOR = lerp(1.0, coatIOR, coatWeight);
#endif
#if NA_HAS_TRANSMISSION
    bsdf.transmissionWeight = saturate(s.transmissionWeight);
    bsdf.transmissionDepth = max(1e-4, s.transmissionDepth);
    bsdf.transmissionAbsorption = ComputeTransmissionSigmaA(s.transmissionColor, bsdf.transmissionDepth);
    bsdf.transmissionIOR = ior.xxx;
#if NA_HAS_THIN_WALLED
    bsdf.transmissionThinWalled = s.thinWalled && bsdf.transmissionWeight > 0.0;
#endif
#if NA_HAS_DISPERSION
    bsdf.transmissionIOR = ComputeDispersedIOR(ior, s.transmissionDispersion, s.abbeNumber);
#endif
#endif
#if NA_HAS_SSS
    PrepareNaSubsurface(s, g, bsdf);
#endif
    bsdf.dielectricTransmissionAttenuation = 1.0 - Max3(NaDielectricDirectional(s, bsdf, bsdf.baseGGX, g.NoV));
#if NA_HAS_COAT
    if (coatWeight > 0.0)
    {
        float3 eonAvg = EvaluateDiffuseHemisphericalAlbedo_EON(bsdf.baseDiffuseAlbedo, bsdf.baseDiffuseRoughness);
#if NA_HAS_SSS
        eonAvg = lerp(eonAvg, NaSubsurfaceAlbedo(bsdf), bsdf.subsurfaceWeight);
#endif
        float3 subAvg = eonAvg * (1.0 - NaTransmissionWeight(bsdf));
        float3 dielAvg = NaDielectricAverage(s, bsdf, bsdf.basePerceptualRoughness, bsdf.baseGGX.E_avg);
        float3 baseAvg = lerp(dielAvg + (1.0 - dielAvg) * subAvg, NaMetalAverage(bsdf), saturate(s.baseMetalness));
        float trap = lerp(lerp(1.0, bsdf.coatBaseConvolvedAlpha, NaTransmissionWeight(bsdf)),
                          bsdf.coatBaseConvolvedAlpha, saturate(s.baseMetalness));
        float darkening = s.coatDarkening;
#if NA_HAS_WETNESS
        darkening = max(darkening, s.porosity * saturate(s.wetnessAmount));
#endif
        bsdf.coatDarkeningDelta = ComputeCoatDarkening(coatIOR, coatWeight, darkening, saturate(s.coatColor), baseAvg, trap);
    }
#endif
#if NA_HAS_FUZZ
    bsdf.fuzzUnderlayerAttenuation = 1.0;
    if (s.fuzzWeight > 0.0)
    {
        float3 N = NaFuzzNormal(g, coatWeight);
        bsdf.fuzzLTC = SampleNaFuzzLTCLUT(saturate(dot(N, g.viewDirWS)), s.fuzzRoughness);
        bsdf.fuzzUnderlayerAttenuation = ComputeFuzzUnderlayerAttenuation(saturate(s.fuzzWeight),
                                                                        saturate(s.fuzzColor), bsdf.fuzzLTC);
    }
#endif
    return bsdf;
}

float3 NaViewSpecularReflectance(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf)
{
    float3 E = lerp(NaDielectricDirectional(s, bsdf, bsdf.baseGGX, g.NoV), NaMetalDirectional(bsdf, g.NoV),
                    saturate(s.baseMetalness));
#if NA_HAS_COAT
    float coatWeight = NaCoatWeight(s);
    if (coatWeight > 0.0)
    {
        float coat = EvaluateCoatIBLReflectance(bsdf.coatF0, coatWeight * bsdf.coatInterfaceContrast, bsdf.coatGGX);
        E = coat + (1.0 - coat) * bsdf.coatDarkeningDelta * bsdf.coatPathAbsorption * E;
    }
#endif
#if NA_HAS_FUZZ
    E = E * bsdf.fuzzUnderlayerAttenuation + EvaluateFuzz_IBL(1.0.xxx, saturate(s.fuzzColor),
                                                            saturate(s.fuzzWeight), bsdf.fuzzLTC);
#endif
    return saturate(E);
}

NaShadingResult EvaluateOpenPBR_Direct(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf, NaDirectLight light)
{
    NaShadingResult r = (NaShadingResult)0;
    float3 subsurface = 0.0.xxx;
    float3 V = g.viewDirWS;
    float3 L = light.direction;
    float3 N = g.normalWS;
    float NoL = saturate(dot(N, L));
    float NoV = g.NoV;
    float metalness = saturate(s.baseMetalness);
    float coatWeight = NaCoatWeight(s);
    float wInternal = (1.0 - metalness) * (1.0 - NaTransmissionWeight(bsdf));
    float3 H = SafeNormalize(V + L, N);
    float VoH = MicrofacetIncidenceCosine(V, L);
    float alpha = BroadenAlphaForLightSpread(bsdf.coatBaseConvolvedAlpha, light.lightSpreadSq);
    float roughness = light.lightSpreadSq > 0.0 ? RoughnessToPerceptualRoughness(alpha)
                                               : bsdf.basePerceptualRoughness;
    NaGGXMultiScatterSample viewGGX = bsdf.baseGGX;
    if (light.lightSpreadSq > 0.0)
        viewGGX = SampleNaGGXMultiScatterLUT(NoV, roughness);
    NaGGXMultiScatterSample lightGGX = SampleNaGGXMultiScatterLUT(NoL, roughness);

    if (NoL > 0.0 && NoV > 0.0)
    {
#if NA_HAS_ANISOTROPY
        float DV = EvaluateGGXSingleScatter_Na(N, V, L, H, NoV, NoL, alpha, s.specularAnisotropy,
                                               bsdf.anisotropicT, bsdf.anisotropicB);
#else
        float DV = EvaluateGGXSingleScatter_Na(N, V, L, H, NoV, NoL, alpha, 0.0, 0.0.xxx, 0.0.xxx);
#endif
#if NA_HAS_GLINT
        float3 localH = float3(dot(bsdf.anisotropicT, H), dot(bsdf.anisotropicB, H), dot(N, H));
#if NA_HAS_ANISOTROPY
        if (abs(s.specularAnisotropy) > 1e-5)
        {
            float at, ab;
            ComputeAnisotropicAlpha(alpha, s.specularAnisotropy, at, ab);
            localH = SafeNormalize(float3(localH.x * (alpha / at), localH.y * (alpha / ab), localH.z), localH);
        }
#endif
        DV *= EvaluateBaseNDF_WithOptionalGlint(1.0, localH, alpha, s.glintAlpha, g.uv0, g.ddxUV0, g.ddyUV0,
                                                s.glintDensity, s.glintWeight);
#endif
        float ms = EvaluateKullaContyDirectKernel(viewGGX, lightGGX);
        float3 Fmetal = F_Conductor_F82(VoH, bsdf.metalF0, bsdf.metalCoeffB);
#if NA_HAS_THINFILM
        Fmetal = ApplyThinFilmFresnel(Fmetal, bsdf.thinFilmOutsideIOR, bsdf.thinFilmIOR, VoH,
                                    bsdf.thinFilmThicknessNm, bsdf.metalF0, s.thinFilmWeight);
#endif
        float avgGGX = 0.5 * (viewGGX.E_avg + lightGGX.E_avg);
        float3 metalFms = bsdf.metalMultiScatterCompensation;
        float3 dielectricFms = bsdf.dielectricMultiScatterCompensation;
        if (light.lightSpreadSq > 0.0)
        {
            metalFms = ComputeKullaContyFms(bsdf.metalF_avg, avgGGX);
            dielectricFms = bsdf.dielectricInterfaceContrast * ComputeKullaContyFms(F_Dielectric_Avg(bsdf.dielectricF0.x).xxx, avgGGX);
        }
        float3 specMetal = DV * Fmetal + ms * metalFms;
        float3 specDiel = (DV * NaFilmDielectricFresnel(s, bsdf, VoH) + ms * dielectricFms) * NaDielectricStrength(s);
#if NA_HAS_THIN_WALLED
        if (bsdf.transmissionThinWalled)
        {
            NaBSDFContext solid = bsdf;
            solid.transmissionThinWalled = false;
            float3 eView = NaDielectricDirectional(s, solid, viewGGX, NoV);
            float3 eLight = NaDielectricDirectional(s, solid, lightGGX, NoL);
            specDiel *= sqrt(NaThinWallGain(eView, bsdf) * NaThinWallGain(eLight, bsdf));
        }
#endif
        r.specular = lerp(specDiel, specMetal, metalness) * NoL;
    }

    if (!light.specularOnly && wInternal > 0.0)
    {
        float3 Eview = NaDielectricDirectional(s, bsdf, viewGGX, NoV);
        float3 Elight = NaDielectricDirectional(s, bsdf, lightGGX, NoL);
        float3 Eavg = NaDielectricAverage(s, bsdf, roughness, 0.5 * (viewGGX.E_avg + lightGGX.E_avg));
        if (NoL > 0.0 && NoV > 0.0 && NaSubsurfaceWeight(bsdf) < 1.0)
            r.diffuse = (wInternal * (1.0 - NaSubsurfaceWeight(bsdf)) * NoL)
                      * EvaluateDiffuse_EON(bsdf.baseDiffuseAlbedo, bsdf.baseDiffuseRoughness, N, V, L, NoV, NoL)
                      * ComputeNormalizedInterfaceTransmission(Eview, Elight, Eavg);
#if NA_HAS_SSS
        if (bsdf.subsurfaceWeight > 0.0)
            subsurface = (wInternal * bsdf.subsurfaceWeight) * (1.0 - saturate(Eview))
                       * EvaluateSubsurface_DirectCosWeighted(g, bsdf, light);
#endif
    }

#if NA_HAS_COAT
    if (coatWeight > 0.0)
    {
        float coatIOR = NaCoatIOR(s);
        float3 coatN = g.coatNormalWS;
        float coatNoL = saturate(dot(coatN, L));
        float coatAlpha = BroadenAlphaForLightSpread(bsdf.coatAlpha, light.lightSpreadSq);
        float coatRoughness = light.lightSpreadSq > 0.0 ? RoughnessToPerceptualRoughness(coatAlpha)
                                                       : bsdf.coatPerceptualRoughness;
        NaGGXMultiScatterSample coatView = bsdf.coatGGX;
        if (light.lightSpreadSq > 0.0)
            coatView = SampleNaGGXMultiScatterLUT(g.coatNoV, coatRoughness);
        NaGGXMultiScatterSample coatLight = SampleNaGGXMultiScatterLUT(coatNoL, coatRoughness);
        float opticalCoatWeight = coatWeight * bsdf.coatInterfaceContrast;
        float coatTDiffuse = ComputeCoatUnderlayerAttenuationDirect(opticalCoatWeight, bsdf.coatF0, coatRoughness,
                                                                   coatView, coatLight);
        float coatTSpecular = ComputeCoatSpecularAttenuationDirect(float2(g.coatNoV, coatNoL),
                                                                  opticalCoatWeight, bsdf.coatF0, coatRoughness,
                                                                  roughness, coatView, coatLight);
        float3 filter = bsdf.coatDarkeningDelta
                     * ComputeCoatPathAbsorptionDirect(coatIOR, coatWeight, s.coatColor, g.coatNoV, coatNoL);
        r.diffuse *= coatTDiffuse * filter;
        r.specular *= coatTSpecular * filter;
        subsurface *= ComputeCoatUnderlayerAttenuationIBL(bsdf.coatF0, opticalCoatWeight, bsdf.coatGGX)
                    * bsdf.coatDarkeningDelta * bsdf.coatPathAbsorption;
        if (coatNoL > 0.0 && g.coatNoV > 0.0)
        {
            float3 T = 0.0.xxx;
            float3 B = 0.0.xxx;
#if NA_HAS_ANISOTROPY
            ComputeRotatedTangentFrame(coatN, g.tangentWS, g.bitangentWS, s.anisotropyRotation, T, B);
#endif
            r.specular += (coatNoL * EvaluateCoatSpecular_Direct(coatN, V, L, H, g.coatNoV, coatNoL,
                           bsdf.coatAlpha, s.coatAnisotropy, T, B, light.lightSpreadSq, bsdf.coatF0,
                           opticalCoatWeight, coatView, coatLight)).xxx;
        }
    }
#endif
#if NA_HAS_FUZZ
    r.diffuse *= bsdf.fuzzUnderlayerAttenuation;
    subsurface *= bsdf.fuzzUnderlayerAttenuation;
    r.specular *= bsdf.fuzzUnderlayerAttenuation;
    float3 fuzzN = NaFuzzNormal(g, coatWeight);
    if (s.fuzzWeight > 0.0 && dot(fuzzN, L) > 0.0)
        r.specular += EvaluateFuzz_DirectCosWeighted(fuzzN, V, L, saturate(dot(fuzzN, V)), saturate(s.fuzzColor),
                                                    saturate(s.fuzzWeight), bsdf.fuzzLTC);
#endif
    float3 lightScale = NA_PI * light.color * light.attenuation;
    float visible = light.surfaceVisibility * light.visibility;
    r.diffuse = (r.diffuse * visible + subsurface) * lightScale;
    r.specular *= visible * lightScale;
    r.reflectivity = Max3(NaViewSpecularReflectance(s, g, bsdf));
    return r;
}

float3 EvaluateOpenPBR_DirectSpecularOnly(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf, NaDirectLight light)
{
    light.specularOnly = true;
    return EvaluateOpenPBR_Direct(s, g, bsdf, light).specular;
}

// Diffuse irradiance is in the host's Lambert-normalized convention.
// transmissionRadiance is supplied by the host after ray-dependent absorption.
NaShadingResult EvaluateOpenPBR_Indirect(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf, NaIndirectEnv env,
                                        float3 baseEnvRadiance, float3 coatEnvRadiance, float3 fuzzEnvRadiance,
                                        float3 transmissionRadiance, float3 viewBackEnvRadiance,
                                        float3 baseSpecAO, float coatSpecAO)
{
    NaShadingResult r = (NaShadingResult)0;
    float metalness = saturate(s.baseMetalness);
    float3 E = NaDielectricDirectional(s, bsdf, bsdf.baseGGX, g.NoV);
    float3 inner = (1.0 - NaSubsurfaceWeight(bsdf)) * bsdf.baseDiffuseEffectiveAlbedo * env.diffuseIrradiance;
#if NA_HAS_SSS
    if (bsdf.subsurfaceWeight > 0.0)
        inner += bsdf.subsurfaceWeight * EvaluateSubsurface_Indirect(bsdf, env, viewBackEnvRadiance);
#endif
    inner *= saturate(env.diffuseAO) * (1.0 - NaTransmissionWeight(bsdf));
#if NA_HAS_TRANSMISSION
    inner += bsdf.transmissionWeight * transmissionRadiance;
#endif
    r.diffuse = (1.0 - metalness) * (1.0 - E) * inner;
    r.specular = baseEnvRadiance * saturate(baseSpecAO) * lerp(E, NaMetalDirectional(bsdf, g.NoV), metalness);
#if NA_HAS_COAT
    float coatWeight = NaCoatWeight(s);
    if (coatWeight > 0.0)
    {
        float coatE = EvaluateCoatIBLReflectance(bsdf.coatF0, coatWeight * bsdf.coatInterfaceContrast, bsdf.coatGGX);
        float3 filter = (1.0 - coatE) * bsdf.coatDarkeningDelta * bsdf.coatPathAbsorption;
        r.diffuse *= filter;
        r.specular = r.specular * filter + coatE * coatEnvRadiance * saturate(coatSpecAO);
    }
#endif
#if NA_HAS_FUZZ
    r.diffuse *= bsdf.fuzzUnderlayerAttenuation;
    r.specular = r.specular * bsdf.fuzzUnderlayerAttenuation
               + EvaluateFuzz_IBL(fuzzEnvRadiance, saturate(s.fuzzColor), saturate(s.fuzzWeight), bsdf.fuzzLTC);
#endif
    r.reflectivity = Max3(NaViewSpecularReflectance(s, g, bsdf));
    return r;
}

float3 EvaluateOpenPBR_Emission(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf)
{
#if NA_HAS_EMISSION
    float3 emission = s.emissionColor * max(0.0, s.emissionLuminance)
                    * lerp(1.0, g.NoV, saturate(s.emissionEdgeFade));
#if NA_HAS_COAT
    float coatWeight = NaCoatWeight(s);
    if (coatWeight > 0.0)
    {
        emission *= ComputeCoatUnderlayerAttenuationIBL(bsdf.coatF0, coatWeight * bsdf.coatInterfaceContrast, bsdf.coatGGX)
                  * bsdf.coatPathAbsorption * bsdf.coatDarkeningDelta;
    }
#endif
    return emission * NaFuzzAttenuation(bsdf);
#else
    return 0.0.xxx;
#endif
}

#endif
