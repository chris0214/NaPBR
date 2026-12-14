#ifndef UNITY_BUILTIN_SHADOW_LIBRARY_INCLUDED
#define UNITY_BUILTIN_SHADOW_LIBRARY_INCLUDED

#if UNITY_LIGHT_PROBE_PROXY_VOLUME
float4 LPPV_SampleProbeOcclusion(float3 worldPos)
{
    float3 pos = unity_ProbeVolumeParams.y == 1.0
               ? mul(unity_ProbeVolumeWorldToObject, float4(worldPos, 1.0)).xyz : worldPos;
    float3 uvw = (pos - unity_ProbeVolumeMin.xyz) * unity_ProbeVolumeSizeInv.xyz;
    uvw.x = max(uvw.x * 0.25 + 0.75, 0.75 + 0.5 * unity_ProbeVolumeParams.z);
    return unity_ProbeVolumeSH.SampleLevel(samplerunity_ProbeVolumeSH, uvw, 0.0);
}
#endif

float UnitySampleBakedOcclusion(float2 lightmapUV, float3 worldPos)
{
#if defined(SHADOWS_SHADOWMASK)
    #if UNITY_LIGHT_PROBE_PROXY_VOLUME && !defined(LIGHTMAP_ON)
    if (unity_ProbeVolumeParams.x == 1.0)
        return saturate(dot(LPPV_SampleProbeOcclusion(worldPos), unity_OcclusionMaskSelector));
    #endif
    return saturate(dot(unity_ShadowMask.SampleLevel(samplerunity_ShadowMask, lightmapUV, 0.0),
                       unity_OcclusionMaskSelector));
#else
    float atten = 1.0;
    #if defined(UNITY_INSTANCING_ENABLED) && defined(UNITY_USE_SHCOEFFS_ARRAYS)
    atten = unity_SHC.w;
    #endif
    #if UNITY_LIGHT_PROBE_PROXY_VOLUME && !defined(LIGHTMAP_ON) && !UNITY_STANDARD_SIMPLE
    float4 occ = atten.xxxx;
    if (unity_ProbeVolumeParams.x == 1.0)
        occ = LPPV_SampleProbeOcclusion(worldPos);
    return saturate(dot(occ, unity_OcclusionMaskSelector));
    #else
    return atten;
    #endif
#endif
}

float UnityComputeShadowFadeDistance(float3 worldPos, float z)
{
    return lerp(z, distance(worldPos, unity_ShadowFadeCenterAndType.xyz), unity_ShadowFadeCenterAndType.w);
}

float UnityComputeShadowFade(float d) { return saturate(d * _LightShadowData.z + _LightShadowData.w); }

float UnityMixRealtimeAndBakedShadows(float rt, float baked, float fade)
{
#if !defined(SHADOWS_DEPTH) && !defined(SHADOWS_SCREEN) && !defined(SHADOWS_CUBE)
    #if defined(LIGHTMAP_ON) && defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK)
    return 0.0;
    #else
    return baked;
    #endif
#elif defined(LIGHTMAP_SHADOW_MIXING)
    return min(saturate(rt + fade), baked);
#else
    return lerp(rt, baked, fade);
#endif
}

#endif
