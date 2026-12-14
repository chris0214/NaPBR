#ifndef NA_SURFACE_DEFAULT_UNPACK_INCLUDED
#define NA_SURFACE_DEFAULT_UNPACK_INCLUDED

#include "../BSDF/OpenPBR_Evaluate.hlsl"
#include "Surface_Parallax.hlsl"
#include "Surface_NormalShadow.hlsl"
#include "Surface_DetailAndPlanar.hlsl"
#include "Surface_Wetness.hlsl"

NA_TEXTURE2D(_BaseColorMap);
NA_TEXTURE2D(_ORMMap);
NA_TEXTURE2D(_BumpMap);
NA_TEXTURE2D(_DiffuseRoughnessMap);
NA_TEXTURE2D(_SpecularMap);
NA_TEXTURE2D(_ParallaxMap);
NA_TEXTURE2D(_CoatMap);
NA_TEXTURE2D(_CoatNormalMap);
NA_TEXTURE2D(_ThinFilmMap);
NA_TEXTURE2D(_FuzzMap);
NA_TEXTURE2D(_ThicknessMap);
NA_TEXTURE2D(_AnisotropyMap);
NA_TEXTURE2D(_EmissionMap);
NA_TEXTURE2D(_DetailAlbedo);
NA_TEXTURE2D(_DetailNormal);
NA_TEXTURE2D(_DetailORM);
NA_TEXTURE2D(_WetnessMap);

// Bakery supplies this per renderer through a MaterialPropertyBlock.
float bakeryLightmapMode;

CBUFFER_START(UnityPerMaterial)
    float4 _BaseColorMap_ST, _DetailAlbedo_ST;
    float4 _BaseColor, _SpecularColor, _CoatColor, _FuzzColor;
    float4 _SubsurfaceColor, _TransmissionColor, _EmissionColor;
    float _BaseWeight, _BaseMetalness, _BaseDiffuseRoughness, _SpecularWeight;
    float _SpecularRoughness, _SpecularIOR, _SpecularAnisotropy, _AnisotropyRotation;
    float _CoatWeight, _CoatRoughness, _CoatAnisotropy, _CoatIOR;
    float _CoatDarkening, _CoatNormalScale, _ThinFilmWeight, _ThinFilmThickness;
    float _ThinFilmIOR, _FuzzWeight, _FuzzRoughness, _SubsurfaceWeight;
    float _SubsurfaceScale, _SubsurfaceDistortion, _SubsurfacePower, _SubsurfaceNormalBlur;
    float4 _SubsurfaceRadius;
    float _SubsurfaceThicknessScale, _SubsurfaceScatterAnisotropy;
    float _RefractionThickness, _TransmissionShadowMode;
    float _TransmissionWeight, _TransmissionDepth, _ThinWalled, _TransmissionDispersion;
    float _AbbeNumber, _RefractionBlur, _GlintWeight, _GlintRoughness;
    float _GlintDensity, _EmissionLuminance, _EmissionEdgeFade, _OcclusionStrength;
    float _BumpScale, _ParallaxHeight, _BumpShadowScale, _Hardness;
    float _DetailWeight, _DetailNormalScale, _DetailBlendMode, _DetailBiplanar;
    float _WetnessAmount, _Porosity, _WetnessRainSlope, _WetnessEdgeWidth;
    float _SpecAAVariance, _SpecAAThreshold, _ExposureOcclusion, _MicroShadowStrength;
    float _LMSpecMaxSmoothness, _VRCLVSurfaceBias, _LTCGICoat, _MirrorExposureOcclusion;
    float _BlendMode, _CullMode, _Cutoff, _AlphaToMask;
    float _ORMChannelPreset, _AOChannel, _RoughnessChannel, _MetallicChannel;
    float _EmissionMaskChannel, _DetailMaskChannel, _RoughnessInvert;
    float _MirrorStrength, _TerrainBlendSource, _TerrainBlendWidth, _TerrainSlopeStart;
    float _TerrainSlopeEnd, _TerrainHeightStart, _TerrainHeightEnd;
    float4 _TerrainLayerScale;
CBUFFER_END

#define NA_SURFACE_SAMPLE(tex, uv) tex.Sample(sampler_NaTrilinearRepeatAniso8, uv)

bool NaUsesBakeryVertex()
{
#if defined(_BAKERY_VERTEXLM)
    return bakeryLightmapMode == 1.0;
#else
    return false;
#endif
}

struct NaMaterialVertex
{
    float4 vertex : POSITION;
    float3 normal : NORMAL;
    float4 tangent : TANGENT;
    float2 uv0 : TEXCOORD0;
    float2 uv1 : TEXCOORD1;
    float2 uv2 : TEXCOORD2;
#if defined(_BAKERY_VERTEXLM)
    float2 uv3 : TEXCOORD3;
#endif
#if defined(_OPENPBR_TERRAIN_BLEND) || defined(_VERTEX_COLOR) || defined(_BAKERY_VERTEXLM)
    float4 color : COLOR;
#endif
    UNITY_VERTEX_INPUT_INSTANCE_ID
};

struct NaMaterialVaryings
{
    float3 positionWS : TEXCOORD0;
    float3 normalWS : TEXCOORD1;
    float4 tangentWS : TEXCOORD2;
    float2 uv : TEXCOORD3;
#if defined(_OPENPBR_TERRAIN_BLEND) || defined(_VERTEX_COLOR)
    float4 color : TEXCOORD4;
#endif
};

NaMaterialVaryings BuildNaMaterialVaryings(NaMaterialVertex v)
{
    NaMaterialVaryings o;
    o.positionWS = mul(unity_ObjectToWorld, v.vertex).xyz;
    o.normalWS = UnityObjectToWorldNormal(v.normal);
    o.tangentWS = float4(mul((float3x3)unity_ObjectToWorld, v.tangent.xyz),
                         v.tangent.w * unity_WorldTransformParams.w);
    o.uv = v.uv0;
#if defined(_OPENPBR_TERRAIN_BLEND) || defined(_VERTEX_COLOR)
    o.color = v.color;
#endif
    return o;
}

NaGeometryContext BuildNaSurfaceGeometry(NaMaterialVaryings v, float3 viewWS, bool front)
{
    NaGeometryContext g = (NaGeometryContext)0;
    g.positionWS = v.positionWS;
    g.isFrontFace = front || _CullMode != 0.0;
    g.tangentToWorld = CreateTangentToWorld(v.normalWS, v.tangentWS);
    if (!g.isFrontFace) g.tangentToWorld = -g.tangentToWorld;
    g.tangentWS = g.tangentToWorld[0];
    g.bitangentWS = g.tangentToWorld[1];
    g.normalWS = g.geometricNormalWS = g.tangentToWorld[2];
    g.viewDirWS = SafeNormalize(viewWS, g.normalWS);
    g.uv0 = v.uv * _BaseColorMap_ST.xy + _BaseColorMap_ST.zw;
    g.ddxUV0 = ddx_fine(g.uv0);
    g.ddyUV0 = ddy_fine(g.uv0);
    return g;
}

float ComputeNaSurfaceCurvature(float3 geometricNormalWS, float3 positionWS)
{
    float bend = length(ddx_fine(geometricNormalWS)) + length(ddy_fine(geometricNormalWS));
    float span = length(ddx_fine(positionWS)) + length(ddy_fine(positionWS));
    return max(0.0, 0.001 * bend / max(span, 1e-5));
}

// Returns AO, perceptual roughness, metallic, emission mask, detail mask.
float3 DecodeNaORM(float4 packed, out float emissionMask, out float detailMask)
{
    emissionMask = 1.0;
    detailMask = 1.0;
    uint preset = (uint)clamp(_ORMChannelPreset, 0.0, 3.0);
    if (preset == 0u) return packed.rgb;
    if (preset == 1u) emissionMask = packed.b;
    if (preset == 2u) detailMask = packed.b;
    if (preset <= 2u) return float3(packed.g, 1.0 - packed.a, packed.r);
    emissionMask = packed[(uint)clamp(_EmissionMaskChannel, 0.0, 3.0)];
    detailMask = packed[(uint)clamp(_DetailMaskChannel, 0.0, 3.0)];
    float roughness = packed[(uint)clamp(_RoughnessChannel, 0.0, 3.0)];
    return float3(packed[(uint)clamp(_AOChannel, 0.0, 3.0)],
        _RoughnessInvert != 0.0 ? 1.0 - roughness : roughness,
        packed[(uint)clamp(_MetallicChannel, 0.0, 3.0)]);
}

void ApplyNaAlphaMaskA2C(inout float alpha, float cutoff, bool alphaToMask)
{
    if (alphaToMask)
    {
        float deriv = max(fwidth(alpha), 1e-4);
        alpha = saturate((alpha - cutoff) / deriv + 0.5);
        clip(alpha - 0.001);
    }
    else clip(alpha - cutoff);
}

float NaSurfaceCoverage(float alpha, bool earlyClip)
{
    float coverage = saturate(alpha * _BaseColor.a);
    if (earlyClip && _BlendMode == 1.0)
        ApplyNaAlphaMaskA2C(coverage, _Cutoff, _AlphaToMask != 0.0);
    return coverage;
}

#if defined(_OPENPBR_TERRAIN_BLEND)
NA_TEXTURE2D(_TerrainSplatMap);
NA_TEXTURE2D(_TerrainAlbedo0); NA_TEXTURE2D(_TerrainAlbedo1);
NA_TEXTURE2D(_TerrainAlbedo2); NA_TEXTURE2D(_TerrainAlbedo3);
NA_TEXTURE2D(_TerrainNormal0); NA_TEXTURE2D(_TerrainNormal1);
NA_TEXTURE2D(_TerrainNormal2); NA_TEXTURE2D(_TerrainNormal3);
// ORM RGB and material height A for each layer.
NA_TEXTURE2D(_TerrainORMH0); NA_TEXTURE2D(_TerrainORMH1);
NA_TEXTURE2D(_TerrainORMH2); NA_TEXTURE2D(_TerrainORMH3);

float4 NaTerrainSource(NaMaterialVaryings v, bool useBakeryVertex)
{
    if (_TerrainBlendSource >= 1.5)
    {
        float slope = 1.0 - abs(SafeNormalize(v.normalWS, float3(0,1,0)).y);
        float rock = saturate((slope - _TerrainSlopeStart) / max(1e-4, _TerrainSlopeEnd - _TerrainSlopeStart));
        float high = saturate((v.positionWS.y - _TerrainHeightStart) / max(1e-4, _TerrainHeightEnd - _TerrainHeightStart));
        return float4((1.0 - rock) * (1.0 - high), rock * (1.0 - high), (1.0 - rock) * high, rock * high);
    }
    if (_TerrainBlendSource >= 0.5 && !useBakeryVertex) return saturate(v.color);
    return saturate(NA_SURFACE_SAMPLE(_TerrainSplatMap, v.uv));
}

void UnpackNaTerrain(NaMaterialVaryings v, NaGeometryContext g, bool useBakeryVertex,
                     out float4 baseColor, out float3 orm, out float3 normalTS, bool alphaOnly, bool earlyClip)
{
    float4 raw = NaTerrainSource(v, useBakeryVertex);
    if (dot(raw, 1.0.xxxx) < 1e-5) raw = float4(1,0,0,0);
    float3 n = g.geometricNormalWS;
    bool stochastic = false;
#if defined(_TERRAIN_STOCHASTIC)
    stochastic = true;
#endif
    bool biplanar = false;
#if defined(_TERRAIN_BIPLANAR)
    biplanar = true;
#endif
    float2 offset = g.uv0 - (v.uv * _BaseColorMap_ST.xy + _BaseColorMap_ST.zw);
    // Coverage follows normalized splat weights in all passes; height only blends surface shading.
    float4 a0 = SampleNaPlanarTexture(_TerrainAlbedo0, v.positionWS * _TerrainLayerScale.x, n, offset, biplanar, stochastic);
    float4 a1 = SampleNaPlanarTexture(_TerrainAlbedo1, v.positionWS * _TerrainLayerScale.y, n, offset, biplanar, stochastic);
    float4 a2 = SampleNaPlanarTexture(_TerrainAlbedo2, v.positionWS * _TerrainLayerScale.z, n, offset, biplanar, stochastic);
    float4 a3 = SampleNaPlanarTexture(_TerrainAlbedo3, v.positionWS * _TerrainLayerScale.w, n, offset, biplanar, stochastic);
    float alpha = dot(raw, float4(a0.a, a1.a, a2.a, a3.a)) / dot(raw, 1.0.xxxx);
    baseColor = float4(0, 0, 0, NaSurfaceCoverage(alpha, earlyClip));
    orm = 0;
    normalTS = float3(0,0,1);
    if (alphaOnly) return;
    float4 m0 = SampleNaPlanarTexture(_TerrainORMH0, v.positionWS * _TerrainLayerScale.x, n, offset, biplanar, stochastic);
    float4 m1 = SampleNaPlanarTexture(_TerrainORMH1, v.positionWS * _TerrainLayerScale.y, n, offset, biplanar, stochastic);
    float4 m2 = SampleNaPlanarTexture(_TerrainORMH2, v.positionWS * _TerrainLayerScale.z, n, offset, biplanar, stochastic);
    float4 m3 = SampleNaPlanarTexture(_TerrainORMH3, v.positionWS * _TerrainLayerScale.w, n, offset, biplanar, stochastic);
    float4 heights = float4(m0.a, m1.a, m2.a, m3.a) * raw;
    float peak = max(max(heights.x, heights.y), max(heights.z, heights.w));
    float4 w = raw * max(0.0, heights - peak + max(_TerrainBlendWidth, 1e-4));
    w /= max(dot(w, 1.0.xxxx), 1e-10);
    orm = w.x*m0.rgb + w.y*m1.rgb + w.z*m2.rgb + w.w*m3.rgb;
    baseColor.rgb = w.x*a0.rgb + w.y*a1.rgb + w.z*a2.rgb + w.w*a3.rgb;
    float3 normalWS = 0.0;
#define NA_TERRAIN_LAYER(i, component) \
    normalWS += w.component * SampleNaPlanarNormal(_TerrainNormal##i, v.positionWS * _TerrainLayerScale.component, n, offset, biplanar, stochastic, _BumpScale);
    NA_TERRAIN_LAYER(0, x)
    NA_TERRAIN_LAYER(1, y)
    NA_TERRAIN_LAYER(2, z)
    NA_TERRAIN_LAYER(3, w)
#undef NA_TERRAIN_LAYER
    normalTS = mul(g.tangentToWorld, SafeNormalize(normalWS, n));
}
#endif

float NaShadowOpacity(NaMaterialVaryings v, NaGeometryContext g)
{
#if defined(_OPENPBR_TERRAIN_BLEND)
    float4 albedo;
    float3 unusedORM, unusedNormal;
    UnpackNaTerrain(v, g, NaUsesBakeryVertex(), albedo, unusedORM, unusedNormal, true, false);
    return albedo.a;
#else
    return NaSurfaceCoverage(NA_SURFACE_SAMPLE(_BaseColorMap, g.uv0).a, false);
#endif
}

NaSurfaceInputs UnpackNaSurface(NaMaterialVaryings v, inout NaGeometryContext g, bool useBakeryVertex, bool earlyClip)
{
    NaSurfaceInputs s;
    InitNaSurfaceInputs(s);
    float2 uv = g.uv0;
    float4 albedo;
    float3 orm;
    float emissionMask = 1.0, detailMask = 1.0;
#if defined(_OPENPBR_TERRAIN_BLEND)
    UnpackNaTerrain(v, g, useBakeryVertex, albedo, orm, s.normalTS, false, earlyClip);
#else
    albedo = NA_SURFACE_SAMPLE(_BaseColorMap, uv);
    albedo.a = NaSurfaceCoverage(albedo.a, earlyClip);
#endif
    s.baseColor = float4(albedo.rgb * _BaseColor.rgb, albedo.a);
#if !defined(_OPENPBR_TERRAIN_BLEND)
    orm = DecodeNaORM(NA_SURFACE_SAMPLE(_ORMMap, uv), emissionMask, detailMask);
#if defined(_NORMALMAP) || defined(_NORMALMAP_SHADOW)
    s.normalTS = UnpackScaleNormalNa(NA_SURFACE_SAMPLE(_BumpMap, uv), _BumpScale);
#endif
#endif
    s.baseWeight = _BaseWeight;
    s.baseMetalness = saturate(orm.z * _BaseMetalness);
    s.baseDiffuseRoughness = 0.0;
    [branch] if (_BaseDiffuseRoughness > 1e-4)
        s.baseDiffuseRoughness = _BaseDiffuseRoughness * NA_SURFACE_SAMPLE(_DiffuseRoughnessMap, uv).r;
    s.specularWeight = 0.0;
    [branch] if (_SpecularWeight > 1e-4)
        s.specularWeight = _SpecularWeight * NA_SURFACE_SAMPLE(_SpecularMap, uv).a;
    s.specularColor = _SpecularColor.rgb;
    s.specularRoughness = saturate(orm.y * _SpecularRoughness);
    s.specularIOR = _SpecularIOR;
    s.ambientOcclusion = lerp(1.0, saturate(orm.x), saturate(_OcclusionStrength));
    s.specAAVariance = _SpecAAVariance;
    s.specAAThreshold = _SpecAAThreshold;

#if NA_HAS_ANISOTROPY
    float3 aniso = NA_SURFACE_SAMPLE(_AnisotropyMap, uv).rgb;
    float2 direction = aniso.rg * 2.0 - 1.0;
    // A neutral RG pair can quantize to 128/255 on both axes.
    if (dot(direction, direction) < 1e-4) direction = float2(1,0);
    s.specularAnisotropy = _SpecularAnisotropy * aniso.b;
    s.anisotropyRotation = _AnisotropyRotation + atan2(direction.y, direction.x) / NA_TWO_PI;
#elif NA_HAS_GLINT
    s.anisotropyRotation = _AnisotropyRotation;
#endif
#if NA_HAS_COAT
#if defined(_OPENPBR_COAT)
    float3 coat = NA_SURFACE_SAMPLE(_CoatMap, uv).rgb;
    s.coatWeight = _CoatWeight * coat.r;
    s.coatRoughness = _CoatRoughness * coat.g;
    s.coatDarkening = _CoatDarkening * coat.b;
    s.coatColor = _CoatColor.rgb;
    s.coatAnisotropy = _CoatAnisotropy;
    s.coatIOR = _CoatIOR;
#else
    // A water-only film must not inherit a disabled layer's map, tint or IOR.
    s.coatWeight = 0.0;
    s.coatRoughness = 0.03;
    s.coatDarkening = 0.0;
    s.coatColor = 1.0.xxx;
    s.coatAnisotropy = 0.0;
    s.coatIOR = 1.333;
#endif
#if NA_HAS_COAT_NORMAL
    s.coatNormalTS = UnpackScaleNormalNa(NA_SURFACE_SAMPLE(_CoatNormalMap, uv), 1.0);
    s.coatNormalScale = _CoatNormalScale;
#endif
#endif
#if NA_HAS_THINFILM
    float2 film = NA_SURFACE_SAMPLE(_ThinFilmMap, uv).rg;
    s.thinFilmWeight = _ThinFilmWeight * film.r;
    s.thinFilmThickness = _ThinFilmThickness * film.g;
    s.thinFilmIOR = _ThinFilmIOR;
#endif
#if NA_HAS_FUZZ
    float4 fuzz = NA_SURFACE_SAMPLE(_FuzzMap, uv);
    s.fuzzWeight = _FuzzWeight * fuzz.a;
    s.fuzzColor = _FuzzColor.rgb * fuzz.rgb;
    s.fuzzRoughness = _FuzzRoughness;
#endif
#if NA_HAS_SSS || NA_HAS_TRANSMISSION
    float2 thickness = NA_SURFACE_SAMPLE(_ThicknessMap, uv).rg;
    s.thickness = thickness.r;
#endif
#if NA_HAS_SSS
    s.subsurfaceWeight = _SubsurfaceWeight;
    s.subsurfaceColor = _SubsurfaceColor.rgb;
    s.subsurfaceScale = _SubsurfaceScale;
    s.subsurfaceRadius = _SubsurfaceRadius.xyz;
    s.subsurfaceThicknessScale = _SubsurfaceThicknessScale;
    s.subsurfaceScatterAnisotropy = _SubsurfaceScatterAnisotropy;
    s.subsurfaceDistortion = _SubsurfaceDistortion;
    s.subsurfacePower = _SubsurfacePower;
    s.subsurfaceNormalBlur = _SubsurfaceNormalBlur;
    s.subsurfaceCurvatureMask = thickness.g;
    g.curvature = ComputeNaSurfaceCurvature(g.geometricNormalWS, g.positionWS);
#endif
#if NA_HAS_TRANSMISSION
    s.transmissionWeight = _TransmissionWeight;
    s.transmissionColor = _TransmissionColor.rgb;
    s.transmissionDepth = _TransmissionDepth;
    s.thinWalled = _ThinWalled != 0.0;
    s.transmissionDispersion = _TransmissionDispersion;
    s.abbeNumber = _AbbeNumber;
#endif
#if NA_HAS_GLINT
    s.glintWeight = _GlintWeight;
    s.glintAlpha = lerp(0.005, 0.08, saturate(_GlintRoughness));
    s.glintDensity = exp2(lerp(10.0, 23.0, saturate(_GlintDensity)));
#endif
#if NA_HAS_EMISSION
    s.emissionColor = _EmissionColor.rgb * NA_SURFACE_SAMPLE(_EmissionMap, uv).rgb * emissionMask;
    s.emissionLuminance = _EmissionLuminance;
    s.emissionEdgeFade = _EmissionEdgeFade;
#endif
#if defined(_DETAIL_MAP)
    float mask = saturate(_DetailWeight * detailMask);
#if defined(_DETAIL_TRIPLANAR)
    float3 p = g.positionWS * _DetailAlbedo_ST.x;
    mask *= NaDetailCoverage(p);
    bool biplanar = _DetailBiplanar != 0.0;
    s.detailAlbedo = SampleNaPlanarTexture(_DetailAlbedo, p, g.geometricNormalWS, _DetailAlbedo_ST.zw, biplanar, false).rgb;
    s.detailORM = SampleNaPlanarTexture(_DetailORM, p, g.geometricNormalWS, _DetailAlbedo_ST.zw, biplanar, false).rgb;
    s.detailNormalTS = mul(g.tangentToWorld, SampleNaPlanarNormal(_DetailNormal, p, g.geometricNormalWS,
        _DetailAlbedo_ST.zw, biplanar, false, _DetailNormalScale * mask));
#else
    float2 detailUV = uv * _DetailAlbedo_ST.xy + _DetailAlbedo_ST.zw;
    mask *= NaDetailCoverage(float3(detailUV, 0.0));
    s.detailAlbedo = NA_SURFACE_SAMPLE(_DetailAlbedo, detailUV).rgb;
    s.detailORM = NA_SURFACE_SAMPLE(_DetailORM, detailUV).rgb;
    s.detailNormalTS = UnpackScaleNormalNa(NA_SURFACE_SAMPLE(_DetailNormal, detailUV), _DetailNormalScale * mask);
#endif
    s.baseColor.rgb = BlendNaDetailAlbedo(s.baseColor.rgb, s.detailAlbedo, mask, (uint)_DetailBlendMode);
    s.normalTS = RNMBlendNormals(s.normalTS, s.detailNormalTS);
    s.ambientOcclusion *= lerp(1.0, s.detailORM.r, mask);
    s.specularRoughness *= lerp(1.0, s.detailORM.g, mask);
    s.baseMetalness *= lerp(1.0, s.detailORM.b, mask);
#endif
    g.normalWS = SafeNormalize(mul(s.normalTS, g.tangentToWorld), g.geometricNormalWS);
#if NA_HAS_WETNESS
    UnpackNaWetness(s, NA_SURFACE_SAMPLE(_WetnessMap, uv).rg, _WetnessAmount, _Porosity,
                    g.geometricNormalWS, _WetnessRainSlope, _WetnessEdgeWidth);
#endif
    return s;
}

void ApplyNaSurfaceParallax(inout NaGeometryContext g)
{
#if defined(_PARALLAXMAP)
    float3 viewTS = mul(g.tangentToWorld, g.viewDirWS);
    g.uv0 += EvaluateNaParallaxOffset(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0, viewTS, viewTS.z, _ParallaxHeight);
#endif
}

float NaSurfaceShadowVisibility(NaGeometryContext g, float3 lightWS, float2 pixel)
{
    float visibility = 1.0;
#if defined(_PARALLAXMAP) || defined(_NORMALMAP_SHADOW)
    float3 lightTS = mul(g.tangentToWorld, SafeNormalize(lightWS, g.geometricNormalWS));
#endif
#if defined(_PARALLAXMAP)
    [branch]
    if (_ParallaxHeight > 0.0)
        visibility = EvaluateNaParallaxSelfShadow(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0,
                                           lightTS, _ParallaxHeight, _Hardness, pixel);
#if defined(_NORMALMAP_SHADOW)
    else
#endif
#endif
#if defined(_NORMALMAP_SHADOW)
        visibility = EvaluateNaNormalShadow(_BumpMap, g.uv0, g.ddxUV0, g.ddyUV0, lightTS,
                                 _BumpShadowScale, _BumpScale, _Hardness, pixel);
#endif
    return visibility;
}

NaSurfaceInputs UnpackNaSurface(NaMaterialVaryings v, inout NaGeometryContext g, bool useBakeryVertex)
{
    return UnpackNaSurface(v, g, useBakeryVertex, false);
}

float4 FinalizeNaBlendOutput(NaShadingResult lighting, float3 emission, float alpha, uint mode)
{
    if (mode == 3u)
        return float4(alpha * (lighting.diffuse + emission) + lighting.specular,
            saturate(1.0 - (1.0 - alpha) * (1.0 - saturate(lighting.reflectivity))));
    return float4(lighting.diffuse + lighting.specular + emission, mode == 0u ? 1.0 : alpha);
}

#endif
