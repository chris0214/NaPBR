#ifndef NA_TEST_UNITY_CG_INCLUDED
#define NA_TEST_UNITY_CG_INCLUDED
#include "MockUnityLighting.hlsl"
#define CBUFFER_START(name) cbuffer name {
#define CBUFFER_END };
#define UNITY_VERTEX_INPUT_INSTANCE_ID
#define UNITY_VERTEX_OUTPUT_STEREO
#define UNITY_SETUP_INSTANCE_ID(v)
#define UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(v)
#define UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(v)
#define UNITY_TRANSFER_INSTANCE_ID(a, b)
#define UNITY_INITIALIZE_OUTPUT(type, value) value = (type)0
#define UNITY_LIGHTING_COORDS(a, b) float4 shadow : TEXCOORD##b;
#define UNITY_TRANSFER_LIGHTING(o, uv) o.shadow = float4(uv, 0.0, 1.0)
#define UNITY_LIGHT_ATTENUATION(a, i, p) float a = UnityComputeForwardShadows(i.shadow.xy, p, i.shadow)
#define UNITY_FOG_COORDS(a)
#define UNITY_TRANSFER_FOG(a, b)
#define UNITY_APPLY_FOG(a, b)
#define UNITY_APPLY_FOG_COLOR(a, b, c)
#define V2F_SHADOW_CASTER float4 pos : SV_POSITION
#define TRANSFER_SHADOW_CASTER_NORMALOFFSET(a) a.pos = UnityObjectToClipPos(v.vertex);
#define SHADOW_CASTER_FRAGMENT(a) return 0.0;
float4x4 unity_ObjectToWorld, unity_WorldToObject, unity_MatrixVP;
float4 unity_WorldTransformParams, unity_LightmapST, unity_DynamicLightmapST, unity_ShadowColor;
float4 UnityObjectToClipPos(float4 p) { return mul(unity_MatrixVP, mul(unity_ObjectToWorld, p)); }
float4 UnityWorldToClipPos(float3 p) { return mul(unity_MatrixVP, float4(p, 1.0)); }
float3 UnityObjectToWorldNormal(float3 n) { return mul(n, (float3x3)unity_WorldToObject); }
float3 UnityWorldSpaceViewDir(float3 p) { return _WorldSpaceCameraPos - p; }
float3 UnityWorldSpaceLightDir(float3 p) { return _WorldSpaceLightPos0.xyz - p * _WorldSpaceLightPos0.w; }
float4 ComputeNonStereoScreenPos(float4 p) { return float4(0.5 * (p.xy + p.w), p.zw); }
float4 ComputeScreenPos(float4 p) { return ComputeNonStereoScreenPos(p); }
float4 ComputeGrabScreenPos(float4 p) { return ComputeNonStereoScreenPos(p); }
float unitySampleShadow(float4 p) { return saturate(p.w); }
#endif
