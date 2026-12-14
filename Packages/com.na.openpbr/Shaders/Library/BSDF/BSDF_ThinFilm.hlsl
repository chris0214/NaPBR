#ifndef NA_BSDF_THINFILM_INCLUDED
#define NA_BSDF_THINFILM_INCLUDED

#include "BSDF_Fresnel.hlsl"

static const float3x3 NA_FILM_XYZ_TO_REC709 = float3x3(
     3.2404542, -1.5371385, -0.4985314,
    -0.9692660,  1.8760108,  0.0415560,
     0.0556434, -0.2040259,  1.0572252
);
static const float3 NA_FILM_D65 = float3(0.95047, 1.0, 1.08883);

float3 EvalThinFilmSensitivity(float opdNm, float3 phaseShift)
{
    float phase = NA_TWO_PI * opdNm * 1e-9;
    const float3 variance = float3(4.3278e9, 9.3046e9, 6.6121e9);
    const float3 amplitude = float3(5.4856e-13, 4.4201e-13, 5.2481e-13) * sqrt(NA_TWO_PI * variance);
    const float amplitudeX = 9.7470e-14 * sqrt(NA_TWO_PI * 4.5282e9);
    float3 xyz = amplitude * cos(float3(1.6810e6, 1.7953e6, 2.2084e6) * phase + phaseShift)
                            * exp(-Sq(phase) * variance);
    xyz.x += amplitudeX * cos(2.2399e6 * phase + phaseShift.x) * exp(-4.5282e9 * Sq(phase));
    xyz /= amplitude + float3(amplitudeX, 0.0, 0.0);
    xyz *= NA_FILM_D65;
    return mul(NA_FILM_XYZ_TO_REC709, xyz) / mul(NA_FILM_XYZ_TO_REC709, NA_FILM_D65);
}

float3 EvalThinFilmIridescence(float outsideIOR, float filmIOR, float cosTheta1,
                              float thicknessNm, float3 substrateIOR)
{
    float eta1 = max(1e-4, outsideIOR);
    float eta2 = lerp(eta1, max(1e-4, filmIOR), smoothstep(0.0, 30.0, thicknessNm));
    float mu1 = saturate(cosTheta1);
    float cosTheta2Sq = 1.0 - Sq(eta1 / eta2) * (1.0 - Sq(mu1));
    float mu2 = SafeSqrt(cosTheta2Sq);
    float R12 = F_Dielectric_Schlick(mu1, IorToF0(eta2, eta1));
    // The Schlick grazing term would remain nonzero at matched IORs.
    // Fade it locally so a phase reversal at zero contrast is continuous.
    R12 *= smoothstep(0.0, 0.01, abs(eta2 / eta1 - 1.0));
    float T121 = 1.0 - R12;
    float phi12 = eta1 < eta2 ? NA_PI : 0.0;
    float phi21 = NA_PI - phi12;
    float3 R23 = F_Schlick(IorToF0(substrateIOR, eta2), 1.0.xxx, mu2);
    R23 *= smoothstep(0.0, 0.01, abs(substrateIOR / eta2 - 1.0));
    float3 phi23 = (1.0 - step(substrateIOR, eta2)) * NA_PI;
    float3 phi = phi21 + phi23;
    float opdNm = 2.0 * eta2 * thicknessNm * mu2;

    float3 roundTrip = R12 * R23;
    float3 R123 = clamp(roundTrip, 1e-5, 0.9999);
    float3 r123 = sqrt(min(roundTrip, R123));
    float3 Rs = Sq(T121) * R23 / (1.0 - R123);
    float3 C0 = R12 + Rs;
    float3 Cm = Rs - T121;
    // Phases are 0, pi or 2pi. Apply each substrate channel's sign in RGB,
    // after the XYZ conversion, to avoid leaking its phase to other channels.
    float3 firstHarmonicSign = 1.0 - 2.0 * (1.0 - step(0.5 * NA_PI, abs(phi - NA_PI)));
    Cm *= r123;
    float3 I = C0 + 2.0 * Cm * firstHarmonicSign * EvalThinFilmSensitivity(opdNm, 0.0.xxx);
    Cm *= r123;
    I += 2.0 * Cm * EvalThinFilmSensitivity(2.0 * opdNm, 0.0.xxx);
    float3 result = cosTheta2Sq <= 0.0 ? 1.0.xxx : saturate(I);
    return thicknessNm <= 0.0 ? F_Schlick(IorToF0(substrateIOR, eta1), 1.0.xxx, mu1) : result;
}

float3 EvalThinFilmIridescenceDielectric(float outsideIOR, float filmIOR, float cosTheta1,
                                        float thicknessNm, float substrateIOR)
{
    return EvalThinFilmIridescence(outsideIOR, filmIOR, cosTheta1, thicknessNm, substrateIOR.xxx);
}

float3 EvalThinFilmIridescenceConductor(float outsideIOR, float filmIOR, float cosTheta1,
                                       float thicknessNm, float3 baseF0)
{
    float3 I = EvalThinFilmIridescence(outsideIOR, filmIOR, cosTheta1, thicknessNm, F0ToIor(baseF0));
    return lerp(I, 1.0.xxx, step(1.0, baseF0));
}

float ThinFilmEffectiveWeight(float thicknessNm, float weight)
{
    return saturate(weight) * smoothstep(0.0, 30.0, thicknessNm);
}

float3 ApplyThinFilmFresnel(float3 baseFresnel, float outsideIOR, float filmIOR, float cosTheta1,
                           float thicknessNm, float3 baseF0, float weight)
{
    float w = ThinFilmEffectiveWeight(thicknessNm, weight);
    if (w <= 0.0)
        return baseFresnel;
    return lerp(baseFresnel, EvalThinFilmIridescenceConductor(outsideIOR, filmIOR, cosTheta1, thicknessNm, baseF0), w);
}

#endif
