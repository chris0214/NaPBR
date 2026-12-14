// The Python driver supplies Unity/third-party include paths and feature flags.
#include "Light_UnityDirect.hlsl"
#include "Light_VRCLV3.hlsl"
#include "Light_LTCGI.hlsl"
#include "Light_VRCMirror.hlsl"

#if defined(UnitySampleBakedOcclusion)
#error Shadowmask alias leaked past AutoLight.
#endif

float4 main(float4 screen : SV_Position, float2 uv : TEXCOORD0) : SV_Target
{
    NaSurfaceInputs s;
    InitNaSurfaceInputs(s);
    s.baseColor = float4(0.2, 0.3, 0.7, 1.0);
    s.baseMetalness = 0.4;
    s.specularRoughness = 0.32;
    s.coatWeight = 0.8;
    s.coatRoughness = 0.1;
    s.thinFilmWeight = 0.5;
    s.fuzzWeight = 0.45;
    s.glintWeight = 0.42;
    s.subsurfaceWeight = 0.3;
    NaGeometryContext g = (NaGeometryContext)0;
    g.positionWS = float3(uv, 0.2);
    g.normalWS = float3(0.0, 0.0, 1.0);
    g.geometricNormalWS = g.normalWS;
    g.coatNormalWS = normalize(float3(0.0, 0.1, 1.0));
    g.viewDirWS = g.normalWS; // LTCGI head-on base view
    g.tangentWS = float3(1.0, 0.0, 0.0);
    g.bitangentWS = float3(0.0, 1.0, 0.0);
    g.tangentToWorld = float3x3(g.tangentWS, g.bitangentWS, g.normalWS);
    g.viewportUV = uv;
    g.uv0 = uv;
    g.ddxUV0 = ddx(uv);
    g.ddyUV0 = ddy(uv);
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    float3 color = 0.0.xxx;

#if NA_CASE == 1
    color = SampleNaUnityLightProbes(g.normalWS, g.positionWS);
    NaDirectLight mainLight = BuildNaMainDirectionalLight(g, 0.8, 1.0, 1.0, 0.8);
    color += NaTotalRadiance(EvaluateOpenPBR_Direct(s, g, bsdf, mainLight));
    color += SampleNaUnityReflectionProbe(g.reflectedWS, g.positionWS, bsdf.basePerceptualRoughness);
#elif NA_CASE == 2
    float shadow = UnityComputeForwardShadows(uv, g.positionWS, screen);
    ApplyNaBakedShadowBlending(shadow, uv, g.positionWS);
    NaDirectLight add = BuildNaForwardAddLight(g, shadow, 1.0, 0.7, 0.9);
    color += SampleNaUnityLightProbes(g.normalWS, g.positionWS) + UnitySampleBakedOcclusionBicubic(uv, g.positionWS);
    color += NaTotalRadiance(EvaluateOpenPBR_Direct(s, g, bsdf, add));
#elif NA_CASE == 3 || NA_CASE == 4
    NaDirectLight derived;
    NaBakeryVertexLighting vertex;
    vertex.L0 = DecodeNaBakeryVertexRGBM(float4(uv, 0.25, 0.8));
    vertex.signedL1x = UnpackNaBakeryVertexDirection(uv.x);
    vertex.signedL1y = UnpackNaBakeryVertexDirection(uv.y);
    vertex.signedL1z = UnpackNaBakeryVertexDirection(uv.x + uv.y);
    color += SampleNaBakedLightmap(uv, g, g.normalWS, uv.x > 0.3, vertex, derived);
    color += EvaluateNaDerivedLightmapSpecular(s, g, bsdf, derived, 0.65);
    color += SampleNaDynamicLightmap(uv, g.normalWS, derived);
    color += EvaluateNaDerivedLightmapSpecular(s, g, bsdf, derived, 0.65);
    #if defined(_BAKERY_VERTEXLM)
    color += UnpackNaBakeryVertexShadowMask(screen.z).rgb;
    #endif
#endif

#if NA_CASE == 5 || NA_CASE == 6
    NaRenderLightingOptions options;
    InitNaRenderLightingOptions(options);
    NaVRCLVSpecularContext vrContext;
    vrContext.surface = s;
    vrContext.geometry = g;
    vrContext.bsdf = bsdf;
    NaVRCLVResult dynamicLight = EvaluateNaVRCLV_Dynamic(g, options, vrContext, 0.75);
    NaVRCLVResult additiveLight = EvaluateNaVRCLV_Additive(g, options, vrContext, 0.75);
    color += dynamicLight.diffuseIrradiance + dynamicLight.backDiffuseIrradiance + dynamicLight.specularRadiance;
    color += additiveLight.diffuseIrradiance + additiveLight.backDiffuseIrradiance + additiveLight.specularRadiance;
#endif

#if NA_CASE == 7
    NaLTCGIResult ltcgi = EvaluateNaLTCGI(s, g, bsdf, uv, true);
    float ao = ComputeNaExposureOcclusion(ltcgi.diffuseIrradiance, 2.0);
    float specAO = ComputeNaSpecularAO_Lagarde(g.NoV, ao, bsdf.basePerceptualRoughness);
    float3 baseAO = EvaluateNaGTAOMultiBounceAO(specAO, s.baseColor.rgb);
    NaShadingResult ltc = ComposeNaLTCGIShading(s, g, bsdf, ltcgi, ao, baseAO, specAO);
    float4 baseMirror = SampleNaVRCMirrorRadiance(g, g.normalWS, bsdf.basePerceptualRoughness, _ScreenParams);
    float4 coatMirror = SampleNaVRCMirrorRadiance(g, g.coatNormalWS, bsdf.coatPerceptualRoughness, _ScreenParams);
    color += NaTotalRadiance(ltc) + ltcgi.baseSpecIntensity
           + baseMirror.rgb * baseMirror.a + coatMirror.rgb * coatMirror.a;
#endif
    return float4(color, 1.0);
}
