#ifndef NA_SURFACE_WETNESS_INCLUDED
#define NA_SURFACE_WETNESS_INCLUDED
#include "../Core/OpenPBR_Structs.hlsl"

void UnpackNaWetness(inout NaSurfaceInputs s, float2 mask, float amount, float porosity,
                     float3 geometricNormalWS, float rainSlope, float edgeWidth)
{
    float coverage = saturate(mask.r);
    if (edgeWidth > 0.0) coverage = smoothstep(0.0, min(edgeWidth, 1.0), coverage);
    s.wetnessAmount = saturate(amount) * coverage
                    * lerp(1.0, saturate(geometricNormalWS.y), saturate(rainSlope));
    s.porosity = saturate(porosity * mask.g);
    float puddle = s.wetnessAmount * (1.0 - s.porosity);
    s.specularRoughness *= 1.0 - 0.2 * puddle;
}
#endif
