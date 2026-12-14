#ifndef NA_PASS_FORWARD_ADD_INCLUDED
#define NA_PASS_FORWARD_ADD_INCLUDED
#include "UnityCG.cginc"
#define NA_HIJACK_UNITY_SHADOWMASK
#include "../Lighting/Light_UnityDirect.hlsl"
#undef NA_HIJACK_UNITY_SHADOWMASK
#include "../Surface/Surface_DefaultUnpack.hlsl"
#if defined(_BAKERY_VERTEXLM)
#include "../Lighting/Light_BakedAndBakery.hlsl"
#endif

#if defined(_BAKERY_VERTEXLM) && (defined(SHADOWS_SHADOWMASK) || (defined(LIGHTMAP_SHADOW_MIXING) && !defined(LIGHTMAP_ON)))
#define NA_ADD_BAKERY_SHADOWMASK 1

float NaForwardAddVertexShadow(float3 worldPos, float4 vertexMask)
{
    float realtime = 1.0;
#if defined(SHADOWS_SCREEN)
    #if defined(UNITY_NO_SCREENSPACE_SHADOWS)
    realtime = unitySampleShadow(mul(unity_WorldToShadow[0], float4(worldPos, 1.0)));
    #else
    realtime = unitySampleShadow(ComputeScreenPos(UnityWorldToClipPos(worldPos)));
    #endif
#elif defined(SHADOWS_DEPTH) && defined(SPOT)
    realtime = UnitySampleShadowmap(mul(unity_WorldToShadow[0], float4(worldPos, 1.0)));
#elif defined(SHADOWS_CUBE)
    realtime = UnitySampleShadowmap(worldPos - _LightPositionRange.xyz);
#endif
    float zDist = dot(_WorldSpaceCameraPos - worldPos, UNITY_MATRIX_V[2].xyz);
    float fade = UnityComputeShadowFade(UnityComputeShadowFadeDistance(worldPos, zDist));
    return UnityMixRealtimeAndBakedShadows(realtime, saturate(dot(vertexMask, unity_OcclusionMaskSelector)), fade);
}

#endif
#if defined(NA_ADD_BAKERY_SHADOWMASK) || (NA_HAS_SSS && defined(UNITY_SHADOW_ATTENUATION))
// AutoLight multiplies these factors by its own mixed shadow. Keep the
// factors and replace just the shadow when the mesh supplies a Bakery mask.
float NaForwardAddFalloff(float3 worldPos)
{
#if defined(POINT) || defined(POINT_COOKIE) || defined(SPOT) || defined(DIRECTIONAL_COOKIE)
    float4 coord = mul(unity_WorldToLight, float4(worldPos, 1.0));
#endif
#if defined(POINT)
    return tex2D(_LightTexture0, dot(coord.xyz, coord.xyz).rr).r;
#elif defined(POINT_COOKIE)
    return tex2D(_LightTextureB0, dot(coord.xyz, coord.xyz).rr).r * texCUBE(_LightTexture0, coord.xyz).w;
#elif defined(SPOT)
    return (coord.z > 0.0) * UnitySpotCookie(coord) * UnitySpotAttenuate(coord.xyz);
#elif defined(DIRECTIONAL_COOKIE)
    return tex2D(_LightTexture0, coord.xy).w;
#else
    return 1.0;
#endif
}
#endif

struct NaForwardAddVaryings
{
    float4 pos : SV_POSITION;
    NaMaterialVaryings material;
    UNITY_LIGHTING_COORDS(5, 6)
    UNITY_FOG_COORDS(7)
#if defined(_BAKERY_VERTEXLM)
    float4 vertexMask : TEXCOORD8;
#endif
    UNITY_VERTEX_INPUT_INSTANCE_ID
    UNITY_VERTEX_OUTPUT_STEREO
};

NaForwardAddVaryings NaForwardAddVert(NaMaterialVertex v)
{
    UNITY_SETUP_INSTANCE_ID(v);
    NaForwardAddVaryings o;
    UNITY_INITIALIZE_OUTPUT(NaForwardAddVaryings, o);
    UNITY_TRANSFER_INSTANCE_ID(v, o);
    UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
    o.pos = UnityObjectToClipPos(v.vertex);
    o.material = BuildNaMaterialVaryings(v);
#if defined(_BAKERY_VERTEXLM)
    o.vertexMask = UnpackNaBakeryVertexShadowMask(v.uv1.x);
#endif
    UNITY_TRANSFER_LIGHTING(o, v.uv1);
    UNITY_TRANSFER_FOG(o, o.pos);
    return o;
}

float4 NaForwardAddFrag(NaForwardAddVaryings i, bool isFrontFace : SV_IsFrontFace) : SV_Target
{
    UNITY_SETUP_INSTANCE_ID(i);
    UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, UnityWorldSpaceViewDir(i.material.positionWS), isFrontFace);
    ApplyNaSurfaceParallax(g);
    bool useBakeryVertex = NaUsesBakeryVertex();
    NaSurfaceInputs s = UnpackNaSurface(i.material, g, useBakeryVertex, true);
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    float3 L = _WorldSpaceLightPos0.xyz - g.positionWS * _WorldSpaceLightPos0.w;
    float attenuation;
    float visibility = 1.0;
#if defined(NA_ADD_BAKERY_SHADOWMASK)
    if (useBakeryVertex && any(unity_OcclusionMaskSelector > 0.0))
    {
        attenuation = NaForwardAddFalloff(g.positionWS);
        visibility = NaForwardAddVertexShadow(g.positionWS, i.vertexMask);
    }
    else
#endif
    {
#if NA_HAS_SSS && defined(UNITY_SHADOW_ATTENUATION)
        attenuation = NaForwardAddFalloff(g.positionWS);
        visibility = UNITY_SHADOW_ATTENUATION(i, g.positionWS);
#else
        UNITY_LIGHT_ATTENUATION(atten, i, g.positionWS);
        attenuation = atten;
#endif
    }
    NaDirectLight light = BuildNaForwardAddLight(g, attenuation, s.ambientOcclusion, _MicroShadowStrength,
        NaSurfaceShadowVisibility(g, L, i.pos.xy));
    light.visibility = visibility;
    NaShadingResult lighting = EvaluateOpenPBR_Direct(s, g, bsdf, light);
    float alpha = saturate(s.baseColor.a);
    uint mode = (uint)_BlendMode;
    float4 color = FinalizeNaBlendOutput(lighting, 0.0.xxx, alpha, mode);
    UNITY_APPLY_FOG_COLOR(i.fogCoord, color, float4(0,0,0,0));
    return color;
}
#endif
