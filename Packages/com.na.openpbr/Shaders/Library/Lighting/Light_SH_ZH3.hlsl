#ifndef NA_LIGHT_SH_ZH3_INCLUDED
#define NA_LIGHT_SH_ZH3_INCLUDED

// Include UnityCG.cginc before the lighting headers.
#include "../Core/OpenPBR_Math.hlsl"
#include "../Core/OpenPBR_Samplers.hlsl"

float EvaluateNaSH_Geomerics(float L0, float3 L1, float3 normalWS)
{
    float R0 = max(L0, 0.0);
    if (R0 <= 1e-6)
        return 0.0;

    float3 R1 = 0.5 * L1;
    float lenR1 = length(R1);
    if (lenR1 <= 1e-6)
        return R0;

    float ratio = saturate(lenR1 / R0);
    float q = saturate(0.5 + 0.5 * dot(R1 / lenR1, normalWS));
    float p = 1.0 + 2.0 * ratio;
    float a = (1.0 - ratio) / (1.0 + ratio);
    return R0 * (a + (1.0 - a) * (p + 1.0) * pow(q, p));
}

// ZH3: Quadratic Zonal Harmonics (i3D 2024). The axial quadratic
// term is reconstructed in radiance space, then convolved for diffuse.
float EvaluateNaSH_ZH3_Channel(float4 shL0L1_wyzx, float3 normalWS)
{
    float4 radiance = shL0L1_wyzx * float4(3.544907702, 3.069980124, 3.069980124, 3.069980124);
    if (radiance.x <= 1e-6)
        return 0.0;

    float3 l1 = radiance.wyz;
    float l1Length = length(l1);
    if (l1Length <= 1e-6)
        return max(0.0, shL0L1_wyzx.x);

    float ratio = l1Length / radiance.x;
    float zonalL2 = l1Length * (0.08 + 0.6 * ratio);
    float axialCosine = dot(l1 / l1Length, normalWS);
    float Y20 = 0.3153915653 * (3.0 * axialCosine * axialCosine - 1.0);
    float linearTerm = dot(shL0L1_wyzx, float4(1.0, normalWS.yzx));
    return max(0.0, linearTerm + 0.25 * Y20 * zonalL2);
}

float3 EvaluateNaSH_ZH3_L1(float3 normalWS, float3 L0, float3 L1r, float3 L1g, float3 L1b)
{
    return float3(EvaluateNaSH_ZH3_Channel(float4(L0.r, L1r.yzx), normalWS),
                  EvaluateNaSH_ZH3_Channel(float4(L0.g, L1g.yzx), normalWS),
                  EvaluateNaSH_ZH3_Channel(float4(L0.b, L1b.yzx), normalWS));
}

float3 EvaluateNaSH_ZH3_Unity(float3 normalWS)
{
    // Undo the constant folded into Unity's SH A vectors by the packed L2 term.
    float3 L0 = float3(unity_SHAr.w, unity_SHAg.w, unity_SHAb.w)
              + float3(unity_SHBr.z, unity_SHBg.z, unity_SHBb.z) / 3.0;
    return EvaluateNaSH_ZH3_L1(normalWS, L0, unity_SHAr.xyz, unity_SHAg.xyz, unity_SHAb.xyz);
}

#if UNITY_LIGHT_PROBE_PROXY_VOLUME
void LoadNaLPPVSH(float3 worldPos, out float4 SHAr, out float4 SHAg, out float4 SHAb)
{
    float3 pos = unity_ProbeVolumeParams.y == 1.0
               ? mul(unity_ProbeVolumeWorldToObject, float4(worldPos, 1.0)).xyz : worldPos;
    float3 uvw = saturate((pos - unity_ProbeVolumeMin.xyz) * unity_ProbeVolumeSizeInv.xyz);
    // R, G, B and occlusion occupy four X slices of one 3D texture.
    float halfTexelX = min(0.125, 0.5 * unity_ProbeVolumeParams.z);
    uvw.x = clamp(uvw.x * 0.25, halfTexelX, 0.25 - halfTexelX);
    SHAr = NA_SAMPLE_TEXTURE3D_LOD(unity_ProbeVolumeSH, samplerunity_ProbeVolumeSH, uvw, 0.0);
    uvw.x += 0.25;
    SHAg = NA_SAMPLE_TEXTURE3D_LOD(unity_ProbeVolumeSH, samplerunity_ProbeVolumeSH, uvw, 0.0);
    uvw.x += 0.25;
    SHAb = NA_SAMPLE_TEXTURE3D_LOD(unity_ProbeVolumeSH, samplerunity_ProbeVolumeSH, uvw, 0.0);
}

float3 EvaluateNaLPPVCoefficients(float3 normalWS, float4 SHAr, float4 SHAg, float4 SHAb)
{
    return float3(EvaluateNaSH_ZH3_Channel(float4(SHAr.w, SHAr.y, SHAr.z, SHAr.x), normalWS),
                  EvaluateNaSH_ZH3_Channel(float4(SHAg.w, SHAg.y, SHAg.z, SHAg.x), normalWS),
                  EvaluateNaSH_ZH3_Channel(float4(SHAb.w, SHAb.y, SHAb.z, SHAb.x), normalWS));
}

float3 EvaluateNaLPPV_ZH3(float3 normalWS, float3 worldPos)
{
    float4 SHAr, SHAg, SHAb;
    LoadNaLPPVSH(worldPos, SHAr, SHAg, SHAb);
    return EvaluateNaLPPVCoefficients(normalWS, SHAr, SHAg, SHAb);
}
#endif

float3 SampleNaUnityLightProbes(float3 normalWS, float3 worldPos)
{
#if UNITY_LIGHT_PROBE_PROXY_VOLUME
    float3 result;
    if (unity_ProbeVolumeParams.x == 1.0)
        result = EvaluateNaLPPV_ZH3(normalWS, worldPos);
    else
        result = EvaluateNaSH_ZH3_Unity(normalWS);
    return result;
#else
    return EvaluateNaSH_ZH3_Unity(normalWS);
#endif
}

void SampleNaUnityLightProbes(float3 normalWS, float3 worldPos, out float3 front, out float3 back)
{
#if UNITY_LIGHT_PROBE_PROXY_VOLUME
    if (unity_ProbeVolumeParams.x == 1.0)
    {
        float4 SHAr, SHAg, SHAb;
        LoadNaLPPVSH(worldPos, SHAr, SHAg, SHAb);
        front = EvaluateNaLPPVCoefficients(normalWS, SHAr, SHAg, SHAb);
        back = EvaluateNaLPPVCoefficients(-normalWS, SHAr, SHAg, SHAb);
    }
    else
#endif
    {
        front = EvaluateNaSH_ZH3_Unity(normalWS);
        back = EvaluateNaSH_ZH3_Unity(-normalWS);
    }
}

#endif
