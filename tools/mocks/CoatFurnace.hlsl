// Independent of CPU VNDF sampling: one thread per polar strip, integrating
// the production direct-light evaluator over the incident hemisphere.
#define SHADER_API_D3D11 1
#define SHADER_TARGET 50
#define _OPENPBR_COAT 1
#include "OpenPBR_Evaluate.hlsl"
RWStructuredBuffer<float4> results : register(u0);

[numthreads(32, 1, 1)]
void main(uint3 id : SV_DispatchThreadID)
{
    uint test = id.x / 512u;
    float v = test == 0u ? .005 : (test == 1u ? .25 : (test == 2u ? .037 : .43));
    NaSurfaceInputs s;
    InitNaSurfaceInputs(s);
    s.baseMetalness = s.coatWeight = 1.0;
    s.baseColor = 1.0.xxxx;
    s.coatRoughness = test == 0u ? .25 : (test == 1u ? .14 : .32);
    s.specularRoughness = test == 0u ? 1.0 : (test == 1u ? .28 : .57);
    if (test == 2u) s.coatIOR = 2.3;
    if (test == 3u) s.coatWeight = .47;
    NaGeometryContext g = (NaGeometryContext)0;
    g.geometricNormalWS = g.normalWS = float3(0,0,1);
    g.viewDirWS = float3(sqrt(1-v*v), 0, v);
    NaBSDFContext bsdf = PrepareNaBSDFContext(s,g);
    NaDirectLight light = (NaDirectLight)0;
    light.color = 1.0.xxx;
    light.attenuation = light.visibility = light.surfaceVisibility = 1.0;
    float x = ((id.x % 512u) + .5) / 512.0;
    float mu = x*x;
    float radial = sqrt(1.0-mu*mu);
    float3 row = 0;
    [loop] for (uint j = 0u; j < 512u; ++j)
    {
        float y = (j + .5) / 512.0;
        float phi = NA_PI*y*y*y;
        light.direction = float3(-radial*cos(phi), radial*sin(phi), mu);
        row += NaTotalRadiance(EvaluateOpenPBR_Direct(s,g,bsdf,light)) * (y*y);
    }
    // dmu=2x dx, dphi=3pi*y² dy; mirror in azimuth and undo the
    // punctual-light pi inside EvaluateOpenPBR_Direct.
    results[id.x] = float4(row*(12.0*x/(512.0*512.0)), mu);
}
