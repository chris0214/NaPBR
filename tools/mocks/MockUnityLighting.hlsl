#ifndef NA_MOCK_UNITY_LIGHTING_INCLUDED
#define NA_MOCK_UNITY_LIGHTING_INCLUDED

// Unity 2022.3 Built-in, Linear D3D11 shader globals and texture decoding.
#define NA_UNITY_LIGHTING_MOCK 1
#define UNITY_PI 3.14159265358979323846
#define UNITY_SPECCUBE_LOD_STEPS 6

Texture2D<float4> unity_Lightmap, unity_LightmapInd, unity_ShadowMask;
Texture2D<float4> unity_DynamicLightmap, unity_DynamicDirectionality;
SamplerState samplerunity_Lightmap, samplerunity_ShadowMask, samplerunity_DynamicLightmap;
TextureCube<float4> unity_SpecCube0, unity_SpecCube1;
SamplerState samplerunity_SpecCube0;
float4 unity_SpecCube0_HDR, unity_SpecCube1_HDR;
float4 unity_SpecCube0_ProbePosition, unity_SpecCube1_ProbePosition;
float4 unity_SpecCube0_BoxMin, unity_SpecCube0_BoxMax, unity_SpecCube1_BoxMin, unity_SpecCube1_BoxMax;
float4 unity_SHAr, unity_SHAg, unity_SHAb, unity_SHBr, unity_SHBg, unity_SHBb, unity_SHC;
float4 unity_Lightmap_HDR, unity_DynamicLightmap_HDR, unity_OcclusionMaskSelector;
float4 _WorldSpaceLightPos0, _LightColor0, _ScreenParams, _LightShadowData, unity_ShadowFadeCenterAndType;
float3 _WorldSpaceCameraPos;
#if defined(NA_NUMERIC_CASES)
static const float4x4 unity_MatrixV = float4x4(1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1);
static int unity_StereoEyeIndex;
#else
float4x4 unity_MatrixV;
int unity_StereoEyeIndex;
#endif
#define UNITY_MATRIX_V unity_MatrixV

#if UNITY_LIGHT_PROBE_PROXY_VOLUME
Texture3D<float4> unity_ProbeVolumeSH;
SamplerState samplerunity_ProbeVolumeSH;
float4 unity_ProbeVolumeParams, unity_ProbeVolumeMin, unity_ProbeVolumeSizeInv;
float4x4 unity_ProbeVolumeWorldToObject;
#endif

float3 DecodeHDR(float4 data, float4 instructions)
{
    float alpha = max(instructions.w * (data.a - 1.0) + 1.0, 0.0);
    return instructions.x * pow(alpha, instructions.y) * data.rgb;
}

float3 DecodeLightmap(float4 color)
{
#if defined(UNITY_LIGHTMAP_DLDR_ENCODING)
    return unity_Lightmap_HDR.x * color.rgb;
#elif defined(UNITY_LIGHTMAP_RGBM_ENCODING)
    return unity_Lightmap_HDR.x * pow(color.a, unity_Lightmap_HDR.y) * color.rgb;
#else
    return color.rgb;
#endif
}

float3 DecodeRealtimeLightmap(float4 color)
{
#if defined(UNITY_FORCE_LINEAR_READ_FOR_RGBM)
    color.rgb = sqrt(color.rgb);
#endif
    return pow(max(0.0, unity_DynamicLightmap_HDR.x * color.a * color.rgb), unity_DynamicLightmap_HDR.y);
}

float3 DecodeDirectionalLightmap(float3 color, float4 direction, float3 normalWS)
{
    return color * (dot(normalWS, direction.xyz - 0.5) + 0.5) / max(1e-4, direction.w);
}

#endif
