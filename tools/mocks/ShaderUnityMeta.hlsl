#ifndef NA_TEST_UNITY_META_INCLUDED
#define NA_TEST_UNITY_META_INCLUDED
struct UnityMetaInput { float3 Albedo; float3 Emission; float3 SpecularColor; };
bool4 unity_MetaVertexControl;
float4 UnityMetaVertexPosition(float4 v, float2 uv1, float2 uv2, float4 st1, float4 st2)
{
    return UnityWorldToClipPos(float3(v.xy + 0.01 * (uv1 * st1.xy + uv2 * st2.xy), v.z));
}
float4 UnityMetaFragment(UnityMetaInput input) { return float4(input.Albedo + input.Emission, 1.0); }
#endif
