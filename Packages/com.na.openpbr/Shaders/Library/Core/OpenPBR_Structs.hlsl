#ifndef NA_OPENPBR_STRUCTS_INCLUDED
#define NA_OPENPBR_STRUCTS_INCLUDED

#include "OpenPBR_Config.hlsl"

// Per-pixel values after material unpacking. Textures and render states are
// declared separately by each shader. Colors are linear, roughness inputs
// are perceptual unless named Alpha, and angular controls are in turns.
struct NaSurfaceInputs
{
    // 1. Base
    float baseWeight;
    float4 baseColor;
    float baseMetalness;
    float baseDiffuseRoughness;

    // 2. Specular
    float specularWeight;
    float3 specularColor;
    float specularRoughness;
    float specularIOR;
    float specularAnisotropy;
    float anisotropyRotation;

    // 3. Coat
    float coatWeight;
    float3 coatColor;
    float coatRoughness;
    float coatAnisotropy;
    float coatIOR;
    float coatDarkening;
    float coatNormalScale;
    float3 coatNormalTS;

    // 4. Thin film
    float thinFilmWeight;
    float thinFilmThickness; // nm
    float thinFilmIOR;

    // 5. Fuzz
    float fuzzWeight;
    float3 fuzzColor;
    float fuzzRoughness;

    // 6. Subsurface
    float subsurfaceWeight;
    float3 subsurfaceColor;
    float subsurfaceScale;
    float3 subsurfaceRadius;
    float subsurfaceThicknessScale;
    float subsurfaceScatterAnisotropy;
    float subsurfaceDistortion;
    float subsurfacePower;
    float subsurfaceNormalBlur;
    float thickness;
    float subsurfaceCurvatureMask;

    // 7. Transmission
    float transmissionWeight;
    float3 transmissionColor;
    float transmissionDepth;
    bool thinWalled;
    float transmissionDispersion;
    float abbeNumber;

    // 8. Glint. Surface unpacking maps UI sliders to these physical values.
    float glintWeight;
    float glintAlpha;   // dimensionless micro-roughness in alpha space
    float glintDensity; // particles per UV unit squared

    // 9. Emission
    float emissionLuminance;
    float3 emissionColor;
    float emissionEdgeFade;

    // 10. Geometry and world surface
    float3 normalTS;
    float bumpScale;
    float occlusionStrength;
    float ambientOcclusion;
    float parallaxHeight;
    float bumpShadowScale;
    float hardness;
    float3 detailAlbedo;
    float3 detailNormalTS;
    float3 detailORM;
    float wetnessAmount;
    float porosity;
    float specAAVariance;
    float specAAThreshold;
};

void InitNaSurfaceInputs(out NaSurfaceInputs s)
{
    s = (NaSurfaceInputs)0;
    s.baseWeight = 1.0;
    s.baseColor = float4(0.8, 0.8, 0.8, 1.0);
    s.specularWeight = 1.0;
    s.specularColor = float3(1.0, 1.0, 1.0);
    s.specularRoughness = 0.3;
    s.specularIOR = 1.5;
    s.coatColor = float3(1.0, 1.0, 1.0);
    s.coatIOR = 1.5;
    s.coatDarkening = 1.0;
    s.coatNormalScale = 1.0;
    s.coatNormalTS = float3(0.0, 0.0, 1.0);
    s.thinFilmThickness = 500.0;
    s.thinFilmIOR = 1.4;
    s.fuzzColor = float3(1.0, 1.0, 1.0);
    s.fuzzRoughness = 0.5;
    s.subsurfaceColor = float3(0.8, 0.2, 0.1);
    s.subsurfaceScale = 1.0;
    s.subsurfaceRadius = float3(1.0, 0.28, 0.14);
    s.subsurfaceThicknessScale = 2.5;
    s.subsurfaceScatterAnisotropy = 0.55;
    s.subsurfaceDistortion = 0.25;
    s.subsurfacePower = 4.0;
    s.subsurfaceNormalBlur = 0.5;
    s.thickness = 1.0;
    s.subsurfaceCurvatureMask = 1.0;
    s.transmissionColor = float3(1.0, 1.0, 1.0);
    s.transmissionDepth = 1.0;
    s.abbeNumber = 20.0;
    s.glintAlpha = 0.02;
    s.glintDensity = 1e5;
    s.normalTS = float3(0.0, 0.0, 1.0);
    s.bumpScale = 1.0;
    s.occlusionStrength = 1.0;
    s.ambientOcclusion = 1.0;
    s.parallaxHeight = 0.02;
    s.bumpShadowScale = 1.0;
    s.hardness = 50.0;
    s.detailAlbedo = float3(1.0, 1.0, 1.0);
    s.detailNormalTS = float3(0.0, 0.0, 1.0);
    s.detailORM = float3(1.0, 1.0, 1.0);
    s.specAAVariance = 0.15;
    s.specAAThreshold = 0.25;
}

// Material/pass options consumed by the surface, lighting and render adapters.
struct NaRenderLightingOptions
{
    bool normalMapShadows;
    bool detailTriplanar;

    float exposureOcclusion;
    bool lightmapSpecular;
    float lmSpecMaxSmoothness;
    uint bakeryMode; // 0 None, 1 SH, 2 RNM, 3 MonoSH
    bool bakeryVertexLM;
    bool ltcgi;
    bool vrclv;
    float vrclvSurfaceBias;

    uint blendMode; // 0 Opaque, 1 Cutout, 2 Fade, 3 Glass
    uint cullMode;  // 0 Off, 1 Front, 2 Back
    float cutoff;
    bool alphaToMask;
};

void InitNaRenderLightingOptions(out NaRenderLightingOptions options)
{
    options = (NaRenderLightingOptions)0;
    options.exposureOcclusion = 0.2;
    options.lightmapSpecular = true;
    options.lmSpecMaxSmoothness = 0.9;
    options.vrclvSurfaceBias = 0.05;
    options.cullMode = 2u;
    options.cutoff = 0.5;
}

struct NaGeometryContext
{
    float3 positionWS;
    float3 viewDirWS;
    float3 geometricNormalWS;
    float3 normalWS;
    float3 coatNormalWS;
    float3 tangentWS;
    float3 bitangentWS;
    float3 reflectedWS;
    float3 coatReflectedWS;
    float NoV;
    float coatNoV;
    float3x3 tangentToWorld;
    float2 viewportUV;
    bool isFrontFace;
    float2 uv0;
    float2 uv1;
    float2 ddxUV0;
    float2 ddyUV0;
    float curvature; // inverse millimeters, before material scaling
};

struct NaGGXMultiScatterSample
{
    float A;
    float B;
    float E_avg;
    float C_F82;
    float E_ss;
};

struct NaFuzzLTCSample
{
    float aInv;
    float bInv;
    float directionalAlbedo;
};

struct NaBSDFContext
{
    // EON and GGX base. Alpha is the squared perceptual roughness.
    float3 baseDiffuseAlbedo;
    float3 baseDiffuseEffectiveAlbedo;
    float baseDiffuseRoughness;
    float baseAlpha;
    float basePerceptualRoughness;
    NaGGXMultiScatterSample baseGGX;
    float3 metalF0;
    float3 metalCoeffB;
    float3 metalF_avg;
    float3 metalMultiScatterCompensation;
    float dielectricRelativeIOR;
    float dielectricInterfaceContrast;
    float3 dielectricF0;
    float3 dielectricMultiScatterCompensation;
    float dielectricTransmissionAttenuation;

    // Effective base roughness is also used by baked and volume lights without a coat.
    float coatBaseConvolvedAlpha;
#if NA_HAS_ANISOTROPY || NA_HAS_GLINT
    // World-space axes of the rotated base tangent frame. The coat can use
    // a separate normal, so its frame must be orthonormalized around that normal.
    float3 anisotropicT;
    float3 anisotropicB;
#endif
#if NA_HAS_THINFILM
    float thinFilmWeight;      // unitless layer blend in [0,1]
    float thinFilmThicknessNm; // physical thickness in nanometers
    float thinFilmIOR;         // absolute index of refraction of film
    float thinFilmOutsideIOR;  // absolute index of refraction of exterior medium
#endif
#if NA_HAS_COAT
    float coatAlpha;
    float coatPerceptualRoughness;
    float coatF0;
    float coatInterfaceContrast;
    float3 coatDarkeningDelta;
    float3 coatPathAbsorption;
    NaGGXMultiScatterSample coatGGX;
#endif
#if NA_HAS_FUZZ
    NaFuzzLTCSample fuzzLTC;
    float fuzzUnderlayerAttenuation;
#endif
#if NA_HAS_SSS
    float subsurfaceWeight;
    float3 subsurfaceColor;
    float3 subsurfaceNormalWS;
    float3 subsurfaceCurvature;
    float3 subsurfaceBody;
    float3 subsurfaceTransmittance;
    float subsurfaceDistortion;
    float subsurfacePower;
#endif
#if NA_HAS_TRANSMISSION
    float transmissionWeight;
    float transmissionDepth;
    float3 transmissionIOR;
    float3 transmissionAbsorption;
    bool transmissionThinWalled;
#endif
};

float NaTransmissionWeight(NaBSDFContext bsdf)
{
#if NA_HAS_TRANSMISSION
    return bsdf.transmissionWeight;
#else
    return 0.0;
#endif
}

float NaSubsurfaceWeight(NaBSDFContext bsdf)
{
#if NA_HAS_SSS
    return bsdf.subsurfaceWeight;
#else
    return 0.0;
#endif
}

float NaFuzzAttenuation(NaBSDFContext bsdf)
{
#if NA_HAS_FUZZ
    return bsdf.fuzzUnderlayerAttenuation;
#else
    return 1.0;
#endif
}

struct NaDirectLight
{
    float3 direction;     // unit vector towards the light
    float3 color;         // linear HDR, including intensity
    float attenuation;
    float visibility; // light and baked shadows
    float exposure; // zero if the pass cannot establish ambient exposure
    float surfaceVisibility; // local relief and micro shadows; initialize to one
    float lightSpreadSq;  // VRCLV size broadening, zero for Unity punctual lights
    bool specularOnly;    // derived light whose diffuse is already accounted for
};

struct NaIndirectEnv
{
    float3 diffuseIrradiance;
    float3 backDiffuseIrradiance;
    bool hasBackDiffuseIrradiance;
    float exposureOcclusion;
    float diffuseAO;
};

// Pass-local inputs for the VRCLV callbacks. The lighting adapter owns their
// lifetime and can carry these along with the per-light and SH arguments.
struct NaVRCLVSpecularContext
{
    NaSurfaceInputs surface;
    NaGeometryContext geometry;
    NaBSDFContext bsdf;
};

#endif
