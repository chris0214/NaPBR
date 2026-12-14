#ifndef LTCGI_INCLUDED
#define LTCGI_INCLUDED

#include "MockLTCGIStructs.hlsl"

// PiMaker b8fa9c3 V2 ABI. Synthetic light/LUT input makes the projection and
// LUT2 amplitude observable without LTCGI's scene textures or Unity editor.
void LTCGI_Contribution(inout LTCGI_V2_CUSTOM_INPUT data, float3 worldPos, float3 worldNorm,
                         float3 viewDir, float roughness, float2 lmuv)
{
    float3 t = normalize(viewDir - worldNorm * dot(viewDir, worldNorm));
    float projection = dot(t, t);
    ltcgi_output diff = (ltcgi_output)0;
    diff.intensity = projection * (0.5 + saturate(lmuv.x));
    diff.color = float3(0.5, 0.25, 0.2);
    LTCGI_V2_DIFFUSE_CALLBACK(data, diff);
    ltcgi_output spec = (ltcgi_output)0;
    float lut2Amplitude = lerp(0.8, 0.4, saturate(roughness));
    spec.intensity = projection * 0.75 * lut2Amplitude;
    spec.color = float3(0.4, 0.2, 0.1);
    LTCGI_V2_SPECULAR_CALLBACK(data, spec);
}

#endif
