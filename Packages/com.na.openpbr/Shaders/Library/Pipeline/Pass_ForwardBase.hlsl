#ifndef NA_PASS_FORWARD_BASE_INCLUDED
#define NA_PASS_FORWARD_BASE_INCLUDED

#include "UnityCG.cginc"
#if !defined(LIGHTMAP_ON) && defined(SHADOWS_SHADOWMASK)
    // A dynamic renderer uses probe occlusion or an unpacked Bakery mask.
    // The stock SHADOWS_SHADOWMASK fallback in the lighting adapter would
    // otherwise keep the static shadowmask texture alive alongside LPPV.
    #define NA_DYNAMIC_BAKERY_SHADOWMASK 1
    #undef SHADOWS_SHADOWMASK
#endif
#define NA_HIJACK_UNITY_SHADOWMASK
#include "../Lighting/Light_UnityDirect.hlsl"
#undef NA_HIJACK_UNITY_SHADOWMASK
#include "../Surface/Surface_DefaultUnpack.hlsl"
#include "../Lighting/Light_BakedAndBakery.hlsl"
#include "../Lighting/Light_VRCLV3.hlsl"
#include "../Lighting/Light_LTCGI.hlsl"
#include "../Lighting/Light_VRCMirror.hlsl"

struct NaForwardBaseVaryings
{
    float4 pos : SV_POSITION;
    NaMaterialVaryings material;
    float4 lightmapUV : TEXCOORD5;
    float2 rawLightmapUV : TEXCOORD6;
    UNITY_LIGHTING_COORDS(7, 8)
    UNITY_FOG_COORDS(9)
#if defined(_BAKERY_VERTEXLM)
    float3 vertexL0 : TEXCOORD10;
    float3 vertexL1x : TEXCOORD11;
    float3 vertexL1y : TEXCOORD12;
    float3 vertexL1z : TEXCOORD13;
    float4 vertexMask : TEXCOORD14;
#endif
    UNITY_VERTEX_INPUT_INSTANCE_ID
    UNITY_VERTEX_OUTPUT_STEREO
};

NaForwardBaseVaryings NaForwardBaseVert(NaMaterialVertex v)
{
    UNITY_SETUP_INSTANCE_ID(v);
    NaForwardBaseVaryings o;
    UNITY_INITIALIZE_OUTPUT(NaForwardBaseVaryings, o);
    UNITY_TRANSFER_INSTANCE_ID(v, o);
    UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
    o.pos = UnityObjectToClipPos(v.vertex);
    o.material = BuildNaMaterialVaryings(v);
    o.rawLightmapUV = v.uv1;
    o.lightmapUV = float4(v.uv1 * unity_LightmapST.xy + unity_LightmapST.zw,
                          v.uv2 * unity_DynamicLightmapST.xy + unity_DynamicLightmapST.zw);
#if defined(_BAKERY_VERTEXLM)
    o.vertexL0 = DecodeNaBakeryVertexRGBM(v.color);
    o.vertexL1x = UnpackNaBakeryVertexDirection(v.uv1.y);
    o.vertexL1y = UnpackNaBakeryVertexDirection(v.uv3.x);
    o.vertexL1z = UnpackNaBakeryVertexDirection(v.uv3.y);
    o.vertexMask = UnpackNaBakeryVertexShadowMask(v.uv1.x);
#endif
    UNITY_TRANSFER_LIGHTING(o, v.uv1);
    UNITY_TRANSFER_FOG(o, o.pos);
    return o;
}

#if NA_HAS_TRANSMISSION && defined(_OPENPBR_REFRACTION_PASS)
#if defined(UNITY_STEREO_INSTANCING_ENABLED)
NA_TEXTURE2D_ARRAY(_GrabTexture);
#else
NA_TEXTURE2D(_GrabTexture);
#endif
float4 _GrabTexture_TexelSize;

float3 SampleNaGrab(float2 uv)
{
#if defined(UNITY_STEREO_INSTANCING_ENABLED)
    return _GrabTexture.SampleLevel(sampler_NaLinearClamp, float3(uv, unity_StereoEyeIndex), 0.0).rgb;
#else
    return _GrabTexture.SampleLevel(sampler_NaLinearClamp, uv, 0.0).rgb;
#endif
}

float2 NaGrabUV(float3 worldPosition, float3 fallbackPosition)
{
    float4 grab = ComputeGrabScreenPos(UnityWorldToClipPos(worldPosition));
    if (grab.w <= 1e-4) grab = ComputeGrabScreenPos(UnityWorldToClipPos(fallbackPosition));
    return saturate(grab.xy / max(grab.w, 1e-4));
}

float3 EvaluateNaGrabTransmission(NaSurfaceInputs s, NaGeometryContext g, NaBSDFContext bsdf, float2 pixel)
{
    float3 result = 0.0;
    float thickness = saturate(s.thickness) * max(0.0, _RefractionThickness);
    float blur = ComputeTransmissionBlurRadius(bsdf.basePerceptualRoughness, _RefractionBlur);
    float2 texels = abs(_GrabTexture_TexelSize.xy);
#if NA_HAS_DISPERSION
    const uint channelCount = 3u;
    [loop]
#else
    const uint channelCount = 1u;
    [unroll]
#endif
    for (uint channel = 0u; channel < channelCount; ++channel)
    {
        float path;
        float3 displacement;
        if (bsdf.transmissionThinWalled)
            displacement = ComputeThinRefractionDisplacement(g.viewDirWS, g.normalWS, bsdf.transmissionIOR[channel], thickness, path);
        else
        {
            float3 ray;
            ComputeSolidRefractionRay(g.viewDirWS, g.normalWS, bsdf.transmissionIOR[channel], thickness, ray, path);
            displacement = ray * path;
        }
        float2 uv = NaGrabUV(g.positionWS + displacement, g.positionWS);
        float3 color = 0.0;
        // Clear glass does not need a Hilbert index, a disk or a sample loop.
        [branch] if (blur <= 1e-5)
            color = SampleNaGrab(uv);
        else
        {
            uint tapCount = (blur < 16.0 ? 9u : 12u) / channelCount;
            uint phase = HilbertIdx(uint2(pixel));
            [loop] for (uint tap = 0u; tap < tapCount; ++tap)
            {
                float2 random = NoiseR2(phase + 1u + tap * channelCount + channel);
                float angle = NA_TWO_PI * random.x;
                float2 disk = sqrt(random.y) * float2(cos(angle), sin(angle));
                color += SampleNaGrab(uv + disk * texels * blur);
            }
            color /= (float)tapCount;
        }
        color *= EvaluateBeerLambertTransmittance(bsdf.transmissionAbsorption, path);
#if NA_HAS_DISPERSION
        float3 channelMask = float3(channel == 0u, channel == 1u, channel == 2u);
        result += color * channelMask;
#else
        result = color;
#endif
    }
    return result;
}
#endif

float4 NaForwardBaseFrag(NaForwardBaseVaryings i, bool isFrontFace : SV_IsFrontFace) : SV_Target
{
    UNITY_SETUP_INSTANCE_ID(i);
    UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, UnityWorldSpaceViewDir(i.material.positionWS), isFrontFace);
    float4 view = ComputeNonStereoScreenPos(UnityWorldToClipPos(g.positionWS));
    g.viewportUV = view.xy / max(view.w, 1e-4);
    bool useBakeryVertex = NaUsesBakeryVertex();
    ApplyNaSurfaceParallax(g);
    NaSurfaceInputs s = UnpackNaSurface(i.material, g, useBakeryVertex, true);
    float alpha = saturate(s.baseColor.a);
    uint mode = (uint)_BlendMode;
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    NaBakeryVertexLighting vertex = (NaBakeryVertexLighting)0;
#if defined(_BAKERY_VERTEXLM)
    vertex.L0 = i.vertexL0;
    vertex.signedL1x = i.vertexL1x;
    vertex.signedL1y = i.vertexL1y;
    vertex.signedL1z = i.vertexL1z;
#endif
    UNITY_LIGHT_ATTENUATION(atten, i, g.positionWS);
#if defined(_BAKERY_VERTEXLM) && (defined(SHADOWS_SHADOWMASK) || defined(NA_DYNAMIC_BAKERY_SHADOWMASK))
    if (useBakeryVertex)
    {
        float realtime = 1.0;
#if defined(SHADOWS_SCREEN)
        realtime = unitySampleShadow(ComputeScreenPos(UnityWorldToClipPos(g.positionWS)));
#endif
        float fade = UnityComputeShadowFade(UnityComputeShadowFadeDistance(
            g.positionWS, dot(_WorldSpaceCameraPos - g.positionWS, UNITY_MATRIX_V[2].xyz)));
        atten = UnityMixRealtimeAndBakedShadows(realtime, saturate(dot(i.vertexMask, unity_OcclusionMaskSelector)), fade);
    }
    else
#endif
        ApplyNaBakedShadowBlending(atten, i.lightmapUV.xy, g.positionWS);

    NaIndirectEnv env = (NaIndirectEnv)0;
    NaDirectLight bakedLight = MakeNaDerivedLight(0.0.xxx, 0.0.xxx, 0.0);
    NaVRCLVSpecularContext context;
    context.surface = s;
    context.geometry = g;
    context.bsdf = bsdf;
    NaRenderLightingOptions options;
    InitNaRenderLightingOptions(options);
    options.vrclvSurfaceBias = _VRCLVSurfaceBias;
    NaVRCLVResult vrclv;
#if defined(LIGHTMAP_ON)
    env.diffuseIrradiance = SampleNaBakedLightmap(i.lightmapUV.xy, g, s.normalTS, useBakeryVertex, vertex, bakedLight);
#if defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK) && defined(SHADOWS_SCREEN)
    // Unity's subtractive estimate shadows only the baked main-light contribution.
    float ndotl = saturate(dot(g.normalWS, _WorldSpaceLightPos0.xyz));
    float3 occluded = env.diffuseIrradiance - ndotl * (1.0 - saturate(atten)) * _LightColor0.rgb;
    env.diffuseIrradiance = min(env.diffuseIrradiance,
        lerp(max(occluded, unity_ShadowColor.rgb), env.diffuseIrradiance, saturate(_LightShadowData.x)));
#endif
    vrclv = EvaluateNaVRCLV_Additive(g, options, context, _LMSpecMaxSmoothness);
#else
    if (useBakeryVertex)
        env.diffuseIrradiance = SampleNaBakedLightmap(0.0, g, s.normalTS, true, vertex, bakedLight);
#if defined(_BAKERY_VERTEXLM) && defined(NA_VRCLV_ACTIVE)
    // A single dispatch keeps both runtime choices without inlining a second
    // copy of the full third-party light loop for Bakery-only renderers.
    if (NaVRCLVWorldAvailable())
        vrclv = SampleNaVRCLV(useBakeryVertex, g, context, options.vrclvSurfaceBias, _LMSpecMaxSmoothness);
    else
    {
        vrclv = (NaVRCLVResult)0;
        if (!useBakeryVertex)
        {
            SampleNaUnityLightProbes(g.normalWS, g.positionWS, vrclv.diffuseIrradiance, vrclv.backDiffuseIrradiance);
            vrclv.hasBackDiffuseIrradiance = true;
        }
    }
#else
    vrclv = (NaVRCLVResult)0;
    if (!useBakeryVertex)
        vrclv = EvaluateNaVRCLV_Dynamic(g, options, context, _LMSpecMaxSmoothness);
#endif
#if defined(VERTEXLIGHT_ON)
    if (!useBakeryVertex)
        env.diffuseIrradiance += Shade4PointLights(unity_4LightPosX0, unity_4LightPosY0, unity_4LightPosZ0,
            unity_LightColor[0].rgb, unity_LightColor[1].rgb, unity_LightColor[2].rgb, unity_LightColor[3].rgb,
            unity_4LightAtten0, g.positionWS, g.normalWS);
#endif
#endif
    env.backDiffuseIrradiance = vrclv.backDiffuseIrradiance;
    env.hasBackDiffuseIrradiance = vrclv.hasBackDiffuseIrradiance;
    env.diffuseIrradiance += vrclv.diffuseIrradiance;
    NaDirectLight dynamicLight;
    env.diffuseIrradiance += SampleNaDynamicLightmap(i.lightmapUV.zw, g.normalWS, dynamicLight);
    float exposure = ComputeNaExposureOcclusion(env.diffuseIrradiance, _ExposureOcclusion);
    env.exposureOcclusion = exposure;
    env.diffuseAO = 1.0;
    float ao = s.ambientOcclusion;
    float3 bounce = EvaluateNaGTAOMultiBounceAO(ao, bsdf.baseDiffuseAlbedo);
    env.diffuseIrradiance *= bounce;
    env.backDiffuseIrradiance *= bounce;
    float specAO = ComputeNaSpecularAO_Lagarde(g.NoV, ao, bsdf.basePerceptualRoughness);
    float3 baseAO = EvaluateNaGTAOMultiBounceAO(specAO, lerp(bsdf.dielectricF0, bsdf.metalF_avg, s.baseMetalness));
    baseAO *= ComputeNaHorizonSpecularOcclusion(g.reflectedWS, g.geometricNormalWS);
    float coatAO = 1.0;
#if NA_HAS_COAT
    coatAO = ComputeNaSpecularAO_Lagarde(g.coatNoV, ao, bsdf.coatPerceptualRoughness)
           * ComputeNaHorizonSpecularOcclusion(g.coatReflectedWS, g.geometricNormalWS);
#endif
    float3 baseEnv = exposure * SampleNaUnityReflectionProbe(g.reflectedWS, g.positionWS, bsdf.basePerceptualRoughness);
    float3 coatEnv = 0.0, fuzzEnv = 0.0, backEnv = 0.0, transmission = 0.0;
#if NA_HAS_COAT
    if (NaCoatWeight(s) > 0.0)
        coatEnv = exposure * SampleNaUnityReflectionProbe(g.coatReflectedWS, g.positionWS, bsdf.coatPerceptualRoughness);
#endif
#if NA_HAS_FUZZ
    if (s.fuzzWeight > 0.0)
        fuzzEnv = exposure * SampleNaUnityReflectionProbe(
            reflect(-g.viewDirWS, NaFuzzNormal(g, NaCoatWeight(s))), g.positionWS, s.fuzzRoughness);
#endif
#if NA_HAS_SSS
    if (s.subsurfaceWeight > 0.0)
        backEnv = bounce * SampleNaUnityReflectionProbe(-g.viewDirWS, g.positionWS, 1.0);
#endif
#if defined(_OPENPBR_MIRROR_REFLECTION)
    float strength = saturate(_MirrorStrength);
    float mirrorExposure = lerp(1.0, exposure, saturate(_MirrorExposureOcclusion));
    float4 mirror = SampleNaVRCMirrorRadiance(g, g.normalWS, bsdf.basePerceptualRoughness, _ScreenParams);
    baseEnv = lerp(baseEnv, mirrorExposure * mirror.rgb, strength * mirror.a);
#if NA_HAS_COAT
    if (NaCoatWeight(s) > 0.0)
    {
        float4 mirrorCoat = SampleNaVRCMirrorRadiance(g, g.coatNormalWS, bsdf.coatPerceptualRoughness, _ScreenParams);
        coatEnv = lerp(coatEnv, mirrorExposure * mirrorCoat.rgb, strength * mirrorCoat.a);
    }
#endif
#endif
#if NA_HAS_TRANSMISSION && defined(_OPENPBR_REFRACTION_PASS)
    if (bsdf.transmissionWeight > 0.0)
        transmission = EvaluateNaGrabTransmission(s, g, bsdf, i.pos.xy);
#endif
    NaShadingResult lighting = EvaluateOpenPBR_Indirect(
        s, g, bsdf, env, baseEnv, coatEnv, fuzzEnv, transmission, backEnv, baseAO, coatAO);
    lighting.specular += vrclv.specularRadiance;
#if defined(NA_LTCGI_ACTIVE)
    // The LTCGI adapter sets this count to zero for fully masked renderers.
    #if defined(LTCGI_UNIFORM_INCLUDED) && !defined(SHADER_TARGET_SURFACE_ANALYSIS_MOJOSHADER)
    [branch] if (_Udon_LTCGI_ScreenCount != 0 && _Udon_LTCGI_GlobalEnable != 0.0)
    #endif
    {
        // Bakery VertexLM replaces mesh UV1 with packed coefficients. Use neutral UVs
        // for LTCGI's lightmap-dependent features while preserving realtime emitters.
        NaLTCGIResult ltc = EvaluateNaLTCGI(s, g, bsdf, useBakeryVertex ? 0.0.xx : i.rawLightmapUV, _LTCGICoat != 0.0);
        NaShadingResult area = ComposeNaLTCGIShading(s, g, bsdf, ltc, ao, baseAO, coatAO);
        lighting.diffuse += area.diffuse;
        lighting.specular += area.specular;
    }
#endif
    bool needMain = atten > 0.0;
#if NA_HAS_SSS
    needMain = needMain || (bsdf.subsurfaceWeight > 0.0 && exposure > 0.0);
#endif
    [branch] if (needMain && Max3(_LightColor0.rgb) > 0.0)
    {
        NaDirectLight main = BuildNaMainDirectionalLight(g, atten, ao, _MicroShadowStrength,
            NaSurfaceShadowVisibility(g, _WorldSpaceLightPos0.xyz, i.pos.xy));
        main.exposure = exposure;
#if defined(LIGHTMAP_ON) && defined(LIGHTMAP_SHADOW_MIXING) && !defined(SHADOWS_SHADOWMASK)
        main.specularOnly = true;
#endif
        NaShadingResult direct = EvaluateOpenPBR_Direct(s, g, bsdf, main);
        lighting.diffuse += direct.diffuse;
        lighting.specular += direct.specular;
    }
#if defined(_LIGHTMAPSPECULAR)
    float spreadSq = NaLightmapSpecularSpreadSq(s, bsdf, _LMSpecMaxSmoothness);
    [branch] if (bakedLight.attenuation > 0.0 && Max3(bakedLight.color) > 0.0)
    {
        bakedLight.lightSpreadSq = max(bakedLight.lightSpreadSq, spreadSq);
        lighting.specular += EvaluateOpenPBR_DirectSpecularOnly(s, g, bsdf, bakedLight);
    }
    [branch] if (dynamicLight.attenuation > 0.0 && Max3(dynamicLight.color) > 0.0)
    {
        dynamicLight.lightSpreadSq = max(dynamicLight.lightSpreadSq, spreadSq);
        lighting.specular += EvaluateOpenPBR_DirectSpecularOnly(s, g, bsdf, dynamicLight);
    }
#endif
    float3 emission = EvaluateOpenPBR_Emission(s, g, bsdf);
    float4 color = FinalizeNaBlendOutput(lighting, emission, alpha, mode);
    UNITY_APPLY_FOG(i.fogCoord, color);
    return color;
}
#endif
