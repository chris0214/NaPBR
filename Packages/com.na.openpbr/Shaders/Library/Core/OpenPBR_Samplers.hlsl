#ifndef NA_OPENPBR_SAMPLERS_INCLUDED
#define NA_OPENPBR_SAMPLERS_INCLUDED

#include "OpenPBR_Config.hlsl"

#define NA_TEXTURE2D(name) Texture2D<float4> name
#define NA_TEXTURE2D_ARRAY(name) Texture2DArray<float4> name
#define NA_TEXTURE3D(name) Texture3D<float4> name
#define NA_TEXTURECUBE(name) TextureCube<float4> name
#define NA_SAMPLER(name) SamplerState name

#define NA_SAMPLE_TEXTURE2D(tex, samp, uv) (tex).Sample(samp, uv)
#define NA_SAMPLE_TEXTURE2D_LOD(tex, samp, uv, lod) (tex).SampleLevel(samp, uv, lod)
#define NA_SAMPLE_TEXTURE2D_GRAD(tex, samp, uv, dx, dy) (tex).SampleGrad(samp, uv, dx, dy)
#define NA_SAMPLE_TEXTURE2D_ARRAY(tex, samp, uv, layer) (tex).Sample(samp, float3(uv, layer))
#define NA_SAMPLE_TEXTURE2D_ARRAY_LOD(tex, samp, uv, layer, lod) (tex).SampleLevel(samp, float3(uv, layer), lod)
#define NA_SAMPLE_TEXTURE2D_ARRAY_GRAD(tex, samp, uv, layer, dx, dy) (tex).SampleGrad(samp, float3(uv, layer), dx, dy)
#define NA_SAMPLE_TEXTURE3D(tex, samp, uvw) (tex).Sample(samp, uvw)
#define NA_SAMPLE_TEXTURE3D_LOD(tex, samp, uvw, lod) (tex).SampleLevel(samp, uvw, lod)
#define NA_SAMPLE_TEXTURECUBE(tex, samp, direction) (tex).Sample(samp, direction)
#define NA_SAMPLE_TEXTURECUBE_LOD(tex, samp, direction, lod) (tex).SampleLevel(samp, direction, lod)

// These identifiers encode Unity's inline filtering and address modes.
// The Na aliases are the public names used by the rest of the library.
NA_SAMPLER(sampler_Na_Linear_Repeat);
NA_SAMPLER(sampler_Na_Trilinear_Repeat_Aniso8);
NA_SAMPLER(sampler_Na_Linear_Clamp);
NA_SAMPLER(sampler_Na_Point_Clamp);
#define sampler_NaLinearRepeat sampler_Na_Linear_Repeat
#define sampler_NaTrilinearRepeatAniso8 sampler_Na_Trilinear_Repeat_Aniso8
#define sampler_NaLinearClamp sampler_Na_Linear_Clamp
#define sampler_NaPointClamp sampler_Na_Point_Clamp

NA_TEXTURE2D(_LUT_NaOpenPBR_GGX_MS);
NA_TEXTURE2D(_LUT_NaOpenPBR_Fuzz_LTC);
NA_TEXTURE2D(_LUT_NaOpenPBR_PreIntegratedSSS);

#endif
