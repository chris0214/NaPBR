#ifndef NA_OPENPBR_CONFIG_INCLUDED
#define NA_OPENPBR_CONFIG_INCLUDED

#if !defined(SHADER_API_D3D11) || defined(SHADER_API_D3D11_9X)
    #error Na-OpenPBR requires the Direct3D 11 shader backend.
#endif
// All ShaderLab passes enforce D3D11 SM5 via target 5.0 and only_renderers d3d11; do not gate on SHADER_TARGET here.
#if defined(UNITY_COLORSPACE_GAMMA)
    #error Na-OpenPBR requires Linear project color space.
#endif

static const float NA_PI = 3.14159265358979323846;
static const float NA_TWO_PI = 6.28318530717958647692;
static const float NA_HALF_PI = 1.57079632679489661923;
static const float NA_INV_PI = 0.31830988618379067154;
static const float NA_EPS = 1e-6;
static const float NA_MIN_PERCEPTUAL_ROUGHNESS = 0.025;
static const float NA_MIN_ROUGHNESS = 0.000625;
static const float NA_MIN_NDOTV = 1e-4;

// Unity sets the _OPENPBR_* keywords via shader_feature_local_fragment in each
// pass. Keep them undefined when disabled so defined(_OPENPBR_*) stays valid.
#define NA_HAS_ANISOTROPY 0
#define NA_HAS_COAT 0
#define NA_HAS_COAT_NORMAL 0
#define NA_HAS_THINFILM 0
#define NA_HAS_FUZZ 0
#define NA_HAS_SSS 0
#define NA_HAS_TRANSMISSION 0
#define NA_HAS_THIN_WALLED 0
#define NA_HAS_DISPERSION 0
#define NA_HAS_GLINT 0
#define NA_HAS_EMISSION 0
#define NA_HAS_WETNESS 0

#if defined(_OPENPBR_ANISOTROPY)
    #undef NA_HAS_ANISOTROPY
    #define NA_HAS_ANISOTROPY 1
#endif
#if defined(_OPENPBR_COAT) || defined(_OPENPBR_WETNESS)
    #undef NA_HAS_COAT
    #define NA_HAS_COAT 1
#endif
#if NA_HAS_COAT && defined(_OPENPBR_COAT_NORMAL)
    #undef NA_HAS_COAT_NORMAL
    #define NA_HAS_COAT_NORMAL 1
#endif
#if defined(_OPENPBR_THINFILM)
    #undef NA_HAS_THINFILM
    #define NA_HAS_THINFILM 1
#endif
#if defined(_OPENPBR_FUZZ)
    #undef NA_HAS_FUZZ
    #define NA_HAS_FUZZ 1
#endif
#if defined(_OPENPBR_SSS)
    #undef NA_HAS_SSS
    #define NA_HAS_SSS 1
#endif
#if defined(_OPENPBR_TRANSMISSION)
    #undef NA_HAS_TRANSMISSION
    #define NA_HAS_TRANSMISSION 1
#endif
#if NA_HAS_TRANSMISSION && defined(_OPENPBR_THIN_WALLED)
    #undef NA_HAS_THIN_WALLED
    #define NA_HAS_THIN_WALLED 1
#endif
#if NA_HAS_TRANSMISSION && defined(_OPENPBR_DISPERSION)
    #undef NA_HAS_DISPERSION
    #define NA_HAS_DISPERSION 1
#endif
#if defined(_OPENPBR_GLINT)
    #undef NA_HAS_GLINT
    #define NA_HAS_GLINT 1
#endif
#if defined(_OPENPBR_EMISSION)
    #undef NA_HAS_EMISSION
    #define NA_HAS_EMISSION 1
#endif
#if defined(_OPENPBR_WETNESS)
    #undef NA_HAS_WETNESS
    #define NA_HAS_WETNESS 1
#endif

#endif
