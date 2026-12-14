#ifndef NA_PASS_META_INCLUDED
#define NA_PASS_META_INCLUDED
#include "UnityCG.cginc"
#include "UnityMetaPass.cginc"
#include "../Surface/Surface_DefaultUnpack.hlsl"

struct NaMetaVaryings
{
    float4 pos : SV_POSITION;
    NaMaterialVaryings material;
    float4 vizUV01 : TEXCOORD5;
    float2 vizUV2 : TEXCOORD6;
    UNITY_VERTEX_INPUT_INSTANCE_ID
    UNITY_VERTEX_OUTPUT_STEREO
};

NaMetaVaryings NaMetaVert(NaMaterialVertex v)
{
    UNITY_SETUP_INSTANCE_ID(v);
    NaMetaVaryings o;
    UNITY_INITIALIZE_OUTPUT(NaMetaVaryings, o);
    UNITY_TRANSFER_INSTANCE_ID(v, o);
    UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
    o.material = BuildNaMaterialVaryings(v);
    o.pos = UnityMetaVertexPosition(v.vertex, v.uv1, v.uv2, unity_LightmapST, unity_DynamicLightmapST);
    if (!any(unity_MetaVertexControl.xy)) o.pos = UnityObjectToClipPos(v.vertex);
    o.vizUV01 = float4(v.uv0, v.uv1);
    o.vizUV2 = v.uv2;
    return o;
}

float4 NaMetaFrag(NaMetaVaryings i, bool isFrontFace : SV_IsFrontFace) : SV_Target
{
    UNITY_SETUP_INSTANCE_ID(i);
    UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);
    // Bake UVs can flip a chart's raster winding without flipping the surface.
    // Bake the mesh normal side at normal incidence, independent of the camera.
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, i.material.normalWS, true);
    NaSurfaceInputs s = UnpackNaSurface(i.material, g, NaUsesBakeryVertex());
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    float metalness = saturate(s.baseMetalness);
    float3 diffuse = EvaluateDiffuseHemisphericalAlbedo_EON(bsdf.baseDiffuseAlbedo, bsdf.baseDiffuseRoughness);
    float3 dielectric = NaDielectricAverage(s, bsdf, bsdf.basePerceptualRoughness, bsdf.baseGGX.E_avg);
#if NA_HAS_SSS
    diffuse = lerp(diffuse, NaSubsurfaceAlbedo(bsdf), bsdf.subsurfaceWeight);
#endif
    diffuse *= (1.0 - NaTransmissionWeight(bsdf)) * (1.0 - dielectric);
    float3 albedo = lerp(diffuse, NaMetalAverage(bsdf) * bsdf.basePerceptualRoughness, metalness);
#if NA_HAS_COAT
    float coatWeight = NaCoatWeight(s);
    if (coatWeight > 0.0)
    {
        float coatThrough = ComputeCoatUnderlayerAttenuationIBL(bsdf.coatF0, coatWeight * bsdf.coatInterfaceContrast, bsdf.coatGGX);
        albedo *= Sq(coatThrough) * bsdf.coatDarkeningDelta * bsdf.coatPathAbsorption;
    }
#endif
    UnityMetaInput meta = (UnityMetaInput)0;
    meta.Albedo = saturate(albedo * NaFuzzAttenuation(bsdf));
    meta.SpecularColor = NaViewSpecularReflectance(s, g, bsdf);
    meta.Emission = EvaluateOpenPBR_Emission(s, g, bsdf);
#if defined(EDITOR_VISUALIZATION)
    meta.VizUV = UnityMetaVizUV(unity_EditorViz_UVIndex, i.vizUV01.xy, i.vizUV01.zw, i.vizUV2, unity_EditorViz_Texture_ST);
    meta.LightCoord = mul(unity_EditorViz_WorldToLight, float4(i.material.positionWS, 1.0));
#endif
    if (_BlendMode == 1.0) clip(s.baseColor.a - _Cutoff);
    return UnityMetaFragment(meta);
}
#endif
