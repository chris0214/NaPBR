#ifndef NA_LIGHT_UNITY_DIRECT_INCLUDED
#define NA_LIGHT_UNITY_DIRECT_INCLUDED

// Forward passes include UnityCG.cginc first. To redirect AutoLight's calls,
// define NA_HIJACK_UNITY_SHADOWMASK and include this header before AutoLight.cginc.
// UnityShadowLibrary is included with its stock name before the scoped alias.
#include "Light_BicubicFilter.hlsl"
#include "Light_Occlusion.hlsl"
#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Structs.hlsl"
#if !defined(NA_UNITY_LIGHTING_MOCK)
    #include "UnityLightingCommon.cginc"
#endif

#include "UnityShadowLibrary.cginc"

float UnitySampleBakedOcclusionBicubic(float2 lightmapUV, float3 worldPos)
{
#if defined(SHADOWS_SHADOWMASK)
    float4 occlusion;
    #if UNITY_LIGHT_PROBE_PROXY_VOLUME && !defined(LIGHTMAP_ON)
    if (unity_ProbeVolumeParams.x == 1.0)
        occlusion = LPPV_SampleProbeOcclusion(worldPos);
    else
    #endif
        occlusion = SampleNaShadowMaskBicubic(lightmapUV);
    return saturate(dot(occlusion, unity_OcclusionMaskSelector));
#else
    float attenuation = 1.0;
    #if defined(UNITY_INSTANCING_ENABLED) && defined(UNITY_USE_SHCOEFFS_ARRAYS)
    attenuation = unity_SHC.w;
    #endif
    #if UNITY_LIGHT_PROBE_PROXY_VOLUME && !defined(LIGHTMAP_ON) && !UNITY_STANDARD_SIMPLE
    float4 occlusion = attenuation.xxxx;
    if (unity_ProbeVolumeParams.x == 1.0)
        occlusion = LPPV_SampleProbeOcclusion(worldPos);
    return saturate(dot(occlusion, unity_OcclusionMaskSelector));
    #else
    return attenuation;
    #endif
#endif
}

#if !defined(AUTOLIGHT_INCLUDED)
    #if defined(NA_HIJACK_UNITY_SHADOWMASK)
        #define UnitySampleBakedOcclusion UnitySampleBakedOcclusionBicubic
    #endif
    #include "AutoLight.cginc"
    #if defined(NA_HIJACK_UNITY_SHADOWMASK)
        #undef UnitySampleBakedOcclusion
    #endif
#endif

void ApplyNaBakedShadowBlending(inout float atten, float2 lightmapUV, float3 worldPos)
{
#if defined(HANDLE_SHADOWS_BLENDING_IN_GI)
    float baked = UnitySampleBakedOcclusionBicubic(lightmapUV, worldPos);
    float zDist = dot(_WorldSpaceCameraPos - worldPos, UNITY_MATRIX_V[2].xyz);
    float fadeDist = UnityComputeShadowFadeDistance(worldPos, zDist);
    atten = UnityMixRealtimeAndBakedShadows(atten, baked, UnityComputeShadowFade(fadeDist));
#endif
}

NaDirectLight BuildNaUnityDirectLight(NaGeometryContext g, float3 direction, float attenuation,
                                      float ao, float aoStrength, float normalShadowVisibility)
{
    NaDirectLight light = (NaDirectLight)0;
    light.direction = SafeNormalize(direction, g.normalWS);
    light.color = max(0.0, _LightColor0.rgb);
    light.attenuation = dot(direction, direction) > 1e-12 ? max(0.0, attenuation) : 0.0;
    light.visibility = 1.0;
    light.surfaceVisibility = saturate(normalShadowVisibility)
                            * ComputeNaMicroShadowingSafe(dot(g.normalWS, light.direction), ao, aoStrength);
    return light;
}

NaDirectLight BuildNaMainDirectionalLight(NaGeometryContext g, float shadowAtten, float ao,
                                           float aoStrength, float normalShadowVisibility)
{
    NaDirectLight light = BuildNaUnityDirectLight(g, _WorldSpaceLightPos0.xyz, 1.0,
                                                  ao, aoStrength, normalShadowVisibility);
    light.visibility *= saturate(shadowAtten);
    return light;
}

NaDirectLight BuildNaForwardAddLight(NaGeometryContext g, float lightAtten, float ao,
                                     float aoStrength, float normalShadowVisibility)
{
    float3 direction = _WorldSpaceLightPos0.w > 0.0
                     ? _WorldSpaceLightPos0.xyz - g.positionWS : _WorldSpaceLightPos0.xyz;
    return BuildNaUnityDirectLight(g, direction, lightAtten, ao, aoStrength, normalShadowVisibility);
}

float3 NaBoxProjectReflection(float3 direction, float3 positionWS, float4 probePos, float3 boxMin, float3 boxMax)
{
    if (probePos.w <= 0.0)
        return direction;
    float3 plane = float3(direction.x > 0.0 ? boxMax.x : boxMin.x,
                          direction.y > 0.0 ? boxMax.y : boxMin.y,
                          direction.z > 0.0 ? boxMax.z : boxMin.z);
    float3 t = (plane - positionWS) * SafeRcp(direction);
    // Parallel axes do not intersect the box along this ray.
    t.x = abs(direction.x) > NA_EPS ? t.x : 1e20;
    t.y = abs(direction.y) > NA_EPS ? t.y : 1e20;
    t.z = abs(direction.z) > NA_EPS ? t.z : 1e20;
    float3 projected = positionWS - probePos.xyz + direction * Min3(t);
    return dot(projected, projected) > 1e-12 ? projected : direction;
}

#ifndef UNITY_SPECCUBE_LOD_STEPS
#define UNITY_SPECCUBE_LOD_STEPS 6
#endif

float3 SampleNaUnityReflectionProbe(float3 reflectedWS, float3 positionWS, float perceptualRoughness)
{
    float r = saturate(perceptualRoughness);
    float mip = r * (1.7 - 0.7 * r) * UNITY_SPECCUBE_LOD_STEPS;
    float3 direction = SafeNormalize(reflectedWS, float3(0.0, 0.0, 1.0));
    float3 ray0 = direction;
#if UNITY_SPECCUBE_BOX_PROJECTION
    ray0 = NaBoxProjectReflection(direction, positionWS, unity_SpecCube0_ProbePosition,
                                  unity_SpecCube0_BoxMin.xyz, unity_SpecCube0_BoxMax.xyz);
#endif
    float3 radiance0 = DecodeHDR(NA_SAMPLE_TEXTURECUBE_LOD(unity_SpecCube0, samplerunity_SpecCube0, ray0, mip),
                                 unity_SpecCube0_HDR);
#if UNITY_SPECCUBE_BLENDING
    float blend = saturate(unity_SpecCube0_BoxMin.w);
    if (blend < 0.99999)
    {
        float3 ray1 = direction;
    #if UNITY_SPECCUBE_BOX_PROJECTION
        ray1 = NaBoxProjectReflection(direction, positionWS, unity_SpecCube1_ProbePosition,
                                      unity_SpecCube1_BoxMin.xyz, unity_SpecCube1_BoxMax.xyz);
    #endif
        float3 radiance1 = DecodeHDR(NA_SAMPLE_TEXTURECUBE_LOD(unity_SpecCube1, samplerunity_SpecCube0, ray1, mip),
                                     unity_SpecCube1_HDR);
        radiance0 = lerp(radiance1, radiance0, blend);
    }
#endif
    return radiance0;
}

#endif
