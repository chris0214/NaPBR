#define SHADER_API_D3D11 1
#define SHADER_TARGET 50
#define NA_NUMERIC_CASES 1
#define _LTCGI 1
#define _OPENPBR_COAT 1
#define _OPENPBR_TRANSMISSION 1
#define _OPENPBR_SSS 1
#define _OPENPBR_MIRROR_REFLECTION 1
#define NA_HAS_LTCGI_PACKAGE 1
#include "MockUnityLighting.hlsl"
#include "Light_Occlusion.hlsl"
#include "Light_LTCGI.hlsl"
#include "Light_VRCMirror.hlsl"
#include "Light_VRCLV3.hlsl"

static uint callbackOrder;

float3 LV_SpecularBRDFSH_Custom(float3 f0, float smoothness, float3 n, float3 v,
                                float3 L0, float3 r, float3 g, float3 b)
{
    callbackOrder = callbackOrder * 10u + 1u;
    return L0;
}

float3 LV_SpecularBRDFDirection_Custom(float3 f0, float roughness, float roughnessSq, float NoV,
                                       float3 n, float3 v, float3 l0, float3 l, float spread)
{
    callbackOrder = callbackOrder * 10u + 2u;
    return l0;
}

#include "Packages/red.sim.lightvolumes/Shaders/LightVolumes.cginc"
RWStructuredBuffer<float4> results : register(u0);

[numthreads(1, 1, 1)]
void main(uint3 id : SV_DispatchThreadID)
{
    if (id.x < 6u)
    {
        unity_StereoEyeIndex = int(id.x % 2u);
        NaGeometryContext g = (NaGeometryContext)0;
        g.geometricNormalWS = float3(0, 0, 1);
        g.viewportUV.y = 0.5;
        // Same UV in both eyes. Coverage is 0.25 at 256px and 1.0 at 1024px.
        g.viewportUV.x = id.x < 2u ? (1.0 / 1024.0) : (id.x < 4u ? -0.5 : 0.5);
        results[id.x] = SampleNaVRCMirrorRadiance(g, g.geometricNormalWS, id.x < 4u ? 0.0 : 0.03,
                                                float4(1024, 1024, 0, 0));
    }
    else if (id.x == 6u)
    {
        float3 equal = NA_RNM_BASIS0 + NA_RNM_BASIS1 + NA_RNM_BASIS2;
        results[id.x] = float4(NaBakeryRNMDirectionality(equal, 3.0),
                               NaBakeryRNMDirectionality(NA_RNM_BASIS0, 1.0),
                               EvaluateNaSH_Geomerics(0.0, 0.0.xxx, float3(0, 0, 1)),
                               EvaluateNaSH_ZH3_Channel(float4(2, 0, 0, 0), float3(0, 0, 1)));
    }
    else if (id.x == 7u)
    {
        NaGeometryContext g = (NaGeometryContext)0;
        g.normalWS = float3(0, 0, 1);
        g.coatNormalWS = g.normalWS;
        g.viewDirWS = g.normalWS;
        g.NoV = 1.0;
        g.coatNoV = 1.0;
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        s.coatWeight = 0.8;
        NaBSDFContext bsdf = (NaBSDFContext)0;
        bsdf.basePerceptualRoughness = 0.5;
        bsdf.coatPerceptualRoughness = 0.25;
        NaLTCGIResult both = EvaluateNaLTCGI(s, g, bsdf, float2(0.5, 0), true);
        NaLTCGIResult baseOnly = EvaluateNaLTCGI(s, g, bsdf, float2(0.5, 0), false);
        results[id.x] = float4(both.diffuseIrradiance.r - baseOnly.diffuseIrradiance.r,
                               both.baseSpecularRadiance.r, both.coatSpecularRadiance.r,
                               both.baseSpecIntensity.r);
    }
    else if (id.x == 8u)
    {
        float L0 = 0.3115;
        float3 weighted = (1.7 * L0) * NaLTCGISpecularWeight(0.22.xxx, L0);
        results[id.x] = float4(weighted, NaVRCLVSpreadDeltaSq(0.09, 0.25, 0.1));
    }
    else if (id.x < 11u)
    {
        float3 L0, r, g, b, spec;
        callbackOrder = 0u;
        float3 n = float3(0, 0, 1);
        if (id.x == 9u)
            LightVolumeSHSpecular(0.0.xxx, L0, r, g, b, spec, 0.04.xxx, 0.5, n, n);
        else
            LightVolumeAdditiveSHSpecular(0.0.xxx, L0, r, g, b, spec, 0.04.xxx, 0.5, n, n);
        results[id.x] = float4(callbackOrder, L0.r, spec.r, L0.r - spec.r);
    }
    else if (id.x <= 12u)
    {
        unity_StereoEyeIndex = 1;
        NaGeometryContext g = (NaGeometryContext)0;
        g.geometricNormalWS = float3(0, 0, 1);
        g.viewportUV = 0.5.xx;
        results[id.x] = SampleNaVRCMirrorRadiance(g, g.geometricNormalWS, id.x == 11u ? 0.08 : 0.10,
                                                 float4(1024, 1024, 0, 0));
    }
    else if (id.x <= 15u)
    {
        float3 V = float3(0.8, 0, 0.6);
        float3 N = float3(0, 0, 1);
        float eta = id.x == 13u ? 1.0 : (id.x == 14u ? 1.5 : 0.7);
        float path;
        float3 delta = ComputeThinRefractionDisplacement(V, N, eta, 0.1, path);
        results[id.x] = float4(delta, path);
    }
    else if (id.x <= 17u)
    {
        NaGeometryContext g = (NaGeometryContext)0;
        g.normalWS = g.geometricNormalWS = g.coatNormalWS = g.viewDirWS = float3(0, 0, 1);
        g.tangentWS = float3(1, 0, 0);
        g.bitangentWS = float3(0, 1, 0);
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        s.specularIOR = s.coatIOR = id.x == 16u ? 1.0 : 1.5;
        s.coatWeight = 1.0;
        NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
        NaGGXMultiScatterSample fixture = (NaGGXMultiScatterSample)0;
        fixture.B = 0.25;
        fixture.E_avg = 0.8;
        results[id.x] = float4(NaFilmDielectricFresnel(s, bsdf, 0.01).r,
                               NaDielectricDirectional(s, bsdf, fixture, 0.2).r,
                               NaDielectricAverage(s, bsdf, 0.29, 0.8).r,
                               EvaluateCoatIBLReflectance(bsdf.coatF0, bsdf.coatInterfaceContrast, fixture));
    }
    else if (id.x <= 20u)
    {
        NaGeometryContext g = (NaGeometryContext)0;
        g.normalWS = g.geometricNormalWS = g.coatNormalWS = g.viewDirWS = float3(0, 0, 1);
        g.tangentWS = float3(1, 0, 0);
        g.bitangentWS = float3(0, 1, 0);
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        s.specularIOR = 1.66;
        s.specularRoughness = 0.29;
        s.subsurfaceWeight = 1.0;
        s.subsurfaceColor = 1.0.xxx;
        s.thickness = 0.0;
        s.subsurfacePower = 4.0;
        s.coatWeight = id.x == 18u ? 0.0 : 1.0;
        NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
        NaDirectLight light = (NaDirectLight)0;
        light.direction = -g.normalWS;
        light.color = 1.0.xxx;
        light.attenuation = 1.0;
        light.visibility = id.x == 20u ? 0.0 : 1.0;
        light.surfaceVisibility = 0.0;
        NaShadingResult direct = EvaluateOpenPBR_Direct(s, g, bsdf, light);
        NaIndirectEnv env = (NaIndirectEnv)0;
        env.exposureOcclusion = 1.0;
        float missing = EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r;
        env.hasBackDiffuseIrradiance = true;
        float black = EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r;
        results[id.x] = float4(direct.diffuse.r, direct.specular.r, missing, black);
    }
    else if (id.x == 21u)
    {
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        NaGeometryContext g = (NaGeometryContext)0;
        NaBSDFContext bsdf = (NaBSDFContext)0;
        bsdf.subsurfaceWeight = 1.0;
        bsdf.subsurfaceColor = float3(0.2, 0.4, 0.8);
        bsdf.subsurfaceBody = bsdf.subsurfaceColor;
        NaLTCGIResult ltcgi = (NaLTCGIResult)0;
        ltcgi.diffuseIrradiance = 1.0.xxx;
        float3 subsurface = ComposeNaLTCGIShading(s, g, bsdf, ltcgi, 1.0, 1.0.xxx, 1.0).diffuse;
        bsdf.transmissionWeight = 1.0;
        float glass = ComposeNaLTCGIShading(s, g, bsdf, ltcgi, 1.0, 1.0.xxx, 1.0).diffuse.r;
        results[id.x] = float4(subsurface, glass);
    }
    else if (id.x == 22u)
    {
        float3 n = float3(0,0,1);
        results[id.x] = float4(ComputeNaHorizonSpecularOcclusion(n,n), ComputeNaHorizonSpecularOcclusion(-n,n),
            ComputeNaHorizonSpecularOcclusion(float3(.8660254,0,-.5),n), ComputeNaHorizonSpecularOcclusion(n.zxy,n));
    }
    else if (id.x == 23u)
    {
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        s.subsurfaceRadius = float3(.2,1,.45);
        s.subsurfaceThicknessScale = 3.2;
        NaGeometryContext g = (NaGeometryContext)0;
        g.normalWS = g.geometricNormalWS = g.viewDirWS = float3(0,0,1);
        NaBSDFContext bsdf = (NaBSDFContext)0;
        PrepareNaSubsurface(s, g, bsdf);
        float3 trans = bsdf.subsurfaceTransmittance;
        s.thickness = 0.0;
        s.subsurfaceColor = 1.0.xxx;
        PrepareNaSubsurface(s, g, bsdf);
        NaDirectLight light = (NaDirectLight)0;
        light.direction = -g.normalWS;
        light.exposure = 1.0;
        results[id.x] = float4(trans, NA_PI * EvaluateSubsurface_DirectCosWeighted(g,bsdf,light).r);
    }
    else if (id.x == 24u)
    {
        NaIndirectEnv env = (NaIndirectEnv)0;
        NaBSDFContext bsdf = (NaBSDFContext)0;
        bsdf.subsurfaceColor = bsdf.subsurfaceTransmittance = 1.0.xxx;
        float darkProbe = EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r;
        env.hasBackDiffuseIrradiance = true;
        env.backDiffuseIrradiance = 1.0.xxx;
        float darkBoth = EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r;
        env.exposureOcclusion = 0.5;
        float halfBoth = EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r;
        env.hasBackDiffuseIrradiance = false;
        results[id.x] = float4(darkProbe, darkBoth, halfBoth, EvaluateSubsurface_Indirect(bsdf, env, 1.0.xxx).r);
    }
    else
    {
        bool jade = id.x < 28u;
        NaSurfaceInputs s;
        InitNaSurfaceInputs(s);
        s.subsurfaceScale = jade ? 5.5 : 2.4;
        s.subsurfaceRadius = jade ? float3(.2, 1, .45) : float3(1, .26, .13);
        s.subsurfaceColor = 1.0.xxx;
        s.thickness = 0.0;
        NaGeometryContext g = (NaGeometryContext)0;
        g.normalWS = g.geometricNormalWS = g.viewDirWS = float3(0,0,1);
        g.curvature = .01;
        NaBSDFContext bsdf = (NaBSDFContext)0;
        PrepareNaSubsurface(s, g, bsdf);
        float3 v = bsdf.subsurfaceCurvature;
        NaDirectLight light = (NaDirectLight)0;
        light.direction = float3(1,0,0);
        light.surfaceVisibility = 1.0;
        light.visibility = .25;
        uint probe = (id.x - 25u) % 3u;
        if (probe == 0u) results[id.x] = float4(NaSSSDiffusion(0, v), NaSSSPenumbra(0, v).r);
        else if (probe == 1u) results[id.x] = float4(NaSSSPenumbra(.25, v), NaSSSPenumbra(1, v).r);
        else results[id.x] = float4(NA_PI * EvaluateSubsurface_DirectCosWeighted(g, bsdf, light), NaSSSDiffusion(0, 0).r);
    }
}
