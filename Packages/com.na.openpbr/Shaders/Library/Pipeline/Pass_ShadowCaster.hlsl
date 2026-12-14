#ifndef NA_PASS_SHADOW_CASTER_INCLUDED
#define NA_PASS_SHADOW_CASTER_INCLUDED
#include "UnityCG.cginc"
#include "../Surface/Surface_DefaultUnpack.hlsl"

Texture3D<float4> _DitherMaskLOD;
// Unity's 4x4x16 coverage mask repeats in screen space. Load addresses the
// exact same cell without introducing a sampler or filtering adjacent slices.
struct NaShadowVaryings
{
    V2F_SHADOW_CASTER;
    NaMaterialVaryings material;
    UNITY_VERTEX_INPUT_INSTANCE_ID
    UNITY_VERTEX_OUTPUT_STEREO
};

NaShadowVaryings NaShadowCasterVert(NaMaterialVertex v)
{
    UNITY_SETUP_INSTANCE_ID(v);
    NaShadowVaryings o;
    UNITY_INITIALIZE_OUTPUT(NaShadowVaryings, o);
    UNITY_TRANSFER_INSTANCE_ID(v, o);
    UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
    TRANSFER_SHADOW_CASTER_NORMALOFFSET(o)
    o.material = BuildNaMaterialVaryings(v);
    return o;
}

float4 NaShadowCasterFrag(NaShadowVaryings i, bool isFrontFace : SV_IsFrontFace) : SV_Target
{
    UNITY_SETUP_INSTANCE_ID(i);
    UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);
    if (_BlendMode >= 1.0)
    {
        float3 view = UnityWorldSpaceLightDir(i.material.positionWS);
        NaGeometryContext g = BuildNaSurfaceGeometry(i.material, view, isFrontFace);
#if defined(_PARALLAXMAP)
        float3 viewTS = mul(g.tangentToWorld, g.viewDirWS);
        float height = SampleNaHeight(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0);
        if (viewTS.z > 0.0)
            g.uv0 += viewTS.xy * ((height - 0.5) * _ParallaxHeight / max(viewTS.z, 0.075));
#endif
        float alpha = NaShadowOpacity(i.material, g);
        if (_BlendMode < 2.0) clip(alpha - _Cutoff);
        else
        {
#if NA_HAS_TRANSMISSION
            if (_BlendMode == 3.0 && _TransmissionShadowMode > 0.5)
            {
                clip(1.5 - _TransmissionShadowMode);
                float thickness = saturate(NA_SURFACE_SAMPLE(_ThicknessMap, g.uv0).r) * max(0.0, _RefractionThickness);
                alpha = NaTransmissionShadowOpacity(alpha, _TransmissionWeight, _TransmissionColor.rgb,
                                                    _TransmissionDepth, thickness);
            }
#endif
            uint2 pixel = uint2(i.pos.xy) & 3u;
            int slice = min(15, (int)floor(alpha * 15.0));
            clip(_DitherMaskLOD.Load(int4(pixel, slice, 0)).a - 0.01);
        }
    }
    SHADOW_CASTER_FRAGMENT(i)
}
#endif
