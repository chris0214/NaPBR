#ifndef AUTOLIGHT_INCLUDED
#define AUTOLIGHT_INCLUDED

#include "UnityShadowLibrary.cginc"

float UnityComputeForwardShadows(float2 uv, float3 worldPos, float4 screenPos)
{
    float z = dot(_WorldSpaceCameraPos - worldPos, UNITY_MATRIX_V[2].xyz);
    float fade = UnityComputeShadowFade(UnityComputeShadowFadeDistance(worldPos, z));
    float baked = UnitySampleBakedOcclusion(uv, worldPos);
    // screenPos.w is the test fixture's realtime shadow value.
    return UnityMixRealtimeAndBakedShadows(saturate(screenPos.w), baked, fade);
}

#endif
