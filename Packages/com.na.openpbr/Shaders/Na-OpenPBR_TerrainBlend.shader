Shader "Na-OpenPBR/Terrain Blend"
{
    Properties
    {
        _BaseColor ("Base Color", Color) = (0.8,0.8,0.8,1)
        _BaseColorMap ("Base Color Map", 2D) = "white" {}
        _BaseWeight ("Base Weight", Range(0,1)) = 1
        _BaseMetalness ("Metalness", Range(0,1)) = 0
        _BaseDiffuseRoughness ("Diffuse Roughness", Range(0,1)) = 0
        [NoScaleOffset] _DiffuseRoughnessMap ("Diffuse Roughness Map", 2D) = "white" {}
        _SpecularWeight ("Specular Weight", Range(0,1)) = 1
        _SpecularColor ("Specular Color", Color) = (1,1,1,1)
        [NoScaleOffset] _SpecularMap ("Specular Weight Map (A)", 2D) = "white" {}
        _SpecularRoughness ("Specular Roughness", Range(0,1)) = 0.3
        _SpecularIOR ("Specular IOR", Range(1,3)) = 1.5
        [NoScaleOffset] _ORMMap ("Packed Texture", 2D) = "white" {}
        [Enum(ORM,0,MOES,1,Mask Map,2,Custom,3)] _ORMChannelPreset ("Packed Texture Preset", Float) = 0
        [Enum(R,0,G,1,B,2,A,3)] _AOChannel ("AO Channel", Float) = 0
        [Enum(R,0,G,1,B,2,A,3)] _RoughnessChannel ("Roughness Channel", Float) = 1
        [Enum(R,0,G,1,B,2,A,3)] _MetallicChannel ("Metallic Channel", Float) = 2
        [Enum(R,0,G,1,B,2,A,3)] _EmissionMaskChannel ("Emission Mask Channel", Float) = 2
        [Enum(R,0,G,1,B,2,A,3)] _DetailMaskChannel ("Detail Mask Channel", Float) = 3
        [ToggleUI] _RoughnessInvert ("Invert Custom Roughness", Float) = 0
        _OcclusionStrength ("Occlusion Strength", Range(0,1)) = 1
        [Toggle(_NORMALMAP)] _NormalMap ("Normal Map Enabled", Float) = 0
        [Normal][NoScaleOffset] _BumpMap ("Normal Map", 2D) = "bump" {}
        _BumpScale ("Normal Strength", Range(0,4)) = 1
        [Toggle(_PARALLAXMAP)] _Parallax ("Parallax Enabled", Float) = 0
        [NoScaleOffset] _ParallaxMap ("Height Map (G)", 2D) = "gray" {}
        _ParallaxHeight ("Parallax Height", Range(0,0.1)) = 0.02
        [Toggle(_NORMALMAP_SHADOW)] _NormalMapShadows ("Normal Map Shadows", Float) = 0
        _BumpShadowScale ("Normal Shadow Scale", Range(0,1)) = 0.1
        _Hardness ("Surface Shadow Hardness", Range(0,10)) = 0.5
        [Toggle(_OPENPBR_COAT)] _Coat ("Coat Enabled", Float) = 0
        _CoatWeight ("Coat Weight", Range(0,1)) = 0
        _CoatColor ("Coat Color", Color) = (1,1,1,1)
        _CoatRoughness ("Coat Roughness", Range(0,1)) = 0
        _CoatAnisotropy ("Coat Anisotropy", Range(0,1)) = 0
        _CoatIOR ("Coat IOR", Range(1,3)) = 1.5
        _CoatDarkening ("Coat Darkening", Range(0,1)) = 1
        [NoScaleOffset] _CoatMap ("Coat Map (Weight, Roughness, Darkening)", 2D) = "white" {}
        [Toggle(_OPENPBR_COAT_NORMAL)] _CoatNormal ("Coat Normal Enabled", Float) = 0
        [Normal][NoScaleOffset] _CoatNormalMap ("Coat Normal", 2D) = "bump" {}
        _CoatNormalScale ("Coat Normal Strength", Range(0,4)) = 1
        [Toggle(_OPENPBR_WETNESS)] _Wetness ("Wetness Enabled", Float) = 0
        [NoScaleOffset] _WetnessMap ("Wetness and Porosity (RG)", 2D) = "white" {}
        _WetnessAmount ("Wetness Amount", Range(0,1)) = 0
        _Porosity ("Porosity", Range(0,1)) = 0
        _WetnessRainSlope ("Upward Rain Mask Weight", Range(0,1)) = 0
        _WetnessEdgeWidth ("Wetness Edge Width", Range(0,1)) = 0.1
        _SpecAAVariance ("Specular AA Variance", Range(0,1)) = 0.15
        _SpecAAThreshold ("Specular AA Threshold", Range(0,1)) = 0.25
        [Toggle(_OPENPBR_ANISOTROPY)] _Anisotropy ("Anisotropy Enabled", Float) = 0
        _SpecularAnisotropy ("Anisotropy", Range(0,1)) = 0
        _AnisotropyRotation ("Anisotropy Rotation", Range(0,1)) = 0
        [NoScaleOffset] _AnisotropyMap ("Anisotropy Map (RG Direction, B Strength)", 2D) = "bump" {}
        [Toggle(_OPENPBR_THINFILM)] _ThinFilm ("Thin Film Enabled", Float) = 0
        [NoScaleOffset] _ThinFilmMap ("Thin Film Weight and Thickness (RG)", 2D) = "white" {}
        _ThinFilmWeight ("Thin Film Weight", Range(0,1)) = 0
        _ThinFilmThickness ("Thin Film Thickness (nm)", Range(0,2000)) = 500
        _ThinFilmIOR ("Thin Film IOR", Range(1,3)) = 1.4
        [Toggle(_OPENPBR_FUZZ)] _Fuzz ("Fuzz Enabled", Float) = 0
        [NoScaleOffset] _FuzzMap ("Fuzz Color and Weight", 2D) = "white" {}
        _FuzzWeight ("Fuzz Weight", Range(0,1)) = 0
        _FuzzColor ("Fuzz Color", Color) = (1,1,1,1)
        _FuzzRoughness ("Fuzz Roughness", Range(0.05,1)) = 0.5
        [Toggle(_OPENPBR_SSS)] _Subsurface ("Subsurface Enabled", Float) = 0
        [NoScaleOffset] _ThicknessMap ("Thickness and Curvature Mask (RG)", 2D) = "white" {}
        _SubsurfaceWeight ("Subsurface Weight", Range(0,1)) = 0
        _SubsurfaceColor ("Subsurface Color", Color) = (0.8,0.2,0.1,1)
        _SubsurfaceScale ("Mean Free Path (mm)", Range(0,10)) = 1.0
        _SubsurfaceRadius ("Subsurface Radius (RGB)", Vector) = (1,0.28,0.14,0)
        _SubsurfaceThicknessScale ("Thickness Optical Depth", Range(0,10)) = 2.5
        _SubsurfaceScatterAnisotropy ("Scatter Anisotropy", Range(-0.8,0.9)) = 0.55
        _SubsurfaceDistortion ("Subsurface Distortion", Range(0,1)) = 0.25
        _SubsurfacePower ("Subsurface Power", Float) = 4
        _SubsurfaceNormalBlur ("Subsurface Normal Blur", Range(0,1)) = 0.5
        [Toggle(_OPENPBR_GLINT)] _Glint ("Glint Enabled", Float) = 0
        _GlintWeight ("Glint Weight", Range(0,1)) = 0
        _GlintRoughness ("Glint Roughness", Range(0,1)) = 0.2
        _GlintDensity ("Glint Density", Range(0,1)) = 0.5
        [Toggle(_OPENPBR_EMISSION)] _Emission ("Emission Enabled", Float) = 0
        [HDR] _EmissionColor ("Emission Color", Color) = (1,1,1,1)
        [NoScaleOffset] _EmissionMap ("Emission Map", 2D) = "white" {}
        _EmissionLuminance ("Emission Luminance", Float) = 0
        _EmissionEdgeFade ("Emission Edge Fade", Range(0,1)) = 0
        [Toggle(_DETAIL_MAP)] _Detail ("Detail Enabled", Float) = 0
        _DetailAlbedo ("Detail Albedo", 2D) = "gray" {}
        [Normal][NoScaleOffset] _DetailNormal ("Detail Normal", 2D) = "bump" {}
        [NoScaleOffset] _DetailORM ("Detail ORM", 2D) = "white" {}
        _DetailWeight ("Detail Weight", Range(0,1)) = 1
        _DetailNormalScale ("Detail Normal Strength", Range(0,4)) = 1
        [Enum(Multiply x2,0,Multiply,1,Lerp,2,Add,3)] _DetailBlendMode ("Detail Blend", Float) = 0
        [Toggle(_DETAIL_TRIPLANAR)] _DetailTriplanar ("World Detail Projection", Float) = 0
        [ToggleUI] _DetailBiplanar ("Two Axis Detail Projection", Float) = 0
        _ExposureOcclusion ("Exposure Occlusion", Range(0,2)) = 0.2
        _MicroShadowStrength ("Micro Shadow Strength", Range(0,1)) = 1
        [Toggle(_LIGHTMAPSPECULAR)] _LightmapSpecular ("Lightmap Specular", Float) = 0
        _LMSpecMaxSmoothness ("Lightmap Specular Smoothness Limit", Range(0,1)) = 0.9
        [Enum(None,0,SH,1,RNM,2,MonoSH,3,Direction,4)] _Bakery ("Bakery Mode", Float) = 0
        [Toggle(_BAKERY_VERTEXLM)] _BakeryVertexLM ("Bakery Vertex Lightmap", Float) = 0
        [HideInInspector][NoScaleOffset] _RNM0 ("Bakery RNM 0", 2D) = "black" {}
        [HideInInspector][NoScaleOffset] _RNM1 ("Bakery RNM 1", 2D) = "black" {}
        [HideInInspector][NoScaleOffset] _RNM2 ("Bakery RNM 2", 2D) = "black" {}
        [Toggle(_LTCGI)] _LTCGI ("LTCGI", Float) = 0
        [ToggleUI] _LTCGICoat ("LTCGI Coat Query", Float) = 0
        [Toggle(_VRCLV)] _VRCLV ("VRC Light Volumes", Float) = 0
        _VRCLVSurfaceBias ("VRC Light Volume Surface Bias", Float) = 0.05
        [Enum(UnityEngine.Rendering.CullMode)] _CullMode ("Cull Mode", Float) = 2
        _Cutoff ("Alpha Cutoff", Range(0,1)) = 0.5
        [ToggleUI] _AlphaToMask ("Alpha to Coverage", Float) = 0

        [Enum(Splat Map,0,Vertex Color,1,Height and Slope,2)] _TerrainBlendSource ("Terrain Blend Source", Float) = 0
        [NoScaleOffset] _TerrainSplatMap ("Terrain Splat (RGBA)", 2D) = "red" {}
        [Toggle(_TERRAIN_BIPLANAR)] _TerrainBiplanar ("Two Axis Terrain Projection", Float) = 0
        [Toggle(_TERRAIN_STOCHASTIC)] _TerrainStochastic ("Stochastic Terrain Tiling", Float) = 0
        _TerrainLayerScale ("Layer UV Repeats per Meter", Vector) = (1,1,1,1)
        _TerrainBlendWidth ("Height Transition Width", Range(0.01,1)) = 0.2
        _TerrainSlopeStart ("Slope Blend Start", Range(0,1)) = 0.15
        _TerrainSlopeEnd ("Slope Blend End", Range(0,1)) = 0.55
        _TerrainHeightStart ("Height Blend Start", Float) = 0
        _TerrainHeightEnd ("Height Blend End", Float) = 10
        [NoScaleOffset] _TerrainAlbedo0 ("Layer 1 Albedo", 2D) = "white" {}
        [Normal][NoScaleOffset] _TerrainNormal0 ("Layer 1 Normal", 2D) = "bump" {}
        [NoScaleOffset] _TerrainORMH0 ("Layer 1 ORM + Height", 2D) = "white" {}
        [NoScaleOffset] _TerrainAlbedo1 ("Layer 2 Albedo", 2D) = "white" {}
        [Normal][NoScaleOffset] _TerrainNormal1 ("Layer 2 Normal", 2D) = "bump" {}
        [NoScaleOffset] _TerrainORMH1 ("Layer 2 ORM + Height", 2D) = "white" {}
        [NoScaleOffset] _TerrainAlbedo2 ("Layer 3 Albedo", 2D) = "white" {}
        [Normal][NoScaleOffset] _TerrainNormal2 ("Layer 3 Normal", 2D) = "bump" {}
        [NoScaleOffset] _TerrainORMH2 ("Layer 3 ORM + Height", 2D) = "white" {}
        [NoScaleOffset] _TerrainAlbedo3 ("Layer 4 Albedo", 2D) = "white" {}
        [Normal][NoScaleOffset] _TerrainNormal3 ("Layer 4 Normal", 2D) = "bump" {}
        [NoScaleOffset] _TerrainORMH3 ("Layer 4 ORM + Height", 2D) = "white" {}
        [NonModifiableTextureData][NoScaleOffset][HideInInspector] _LUT_NaOpenPBR_GGX_MS ("_LUT_NaOpenPBR_GGX_MS", 2D) = "white" {}
        [NonModifiableTextureData][NoScaleOffset][HideInInspector] _LUT_NaOpenPBR_Fuzz_LTC ("_LUT_NaOpenPBR_Fuzz_LTC", 2D) = "white" {}
        [NonModifiableTextureData][NoScaleOffset][HideInInspector] _LUT_NaOpenPBR_PreIntegratedSSS ("_LUT_NaOpenPBR_PreIntegratedSSS", 2D) = "white" {}
        [HideInInspector] _BlendMode ("_BlendMode", Float) = 0
        [HideInInspector] _SrcBlend ("_SrcBlend", Float) = 1
        [HideInInspector] _DstBlend ("_DstBlend", Float) = 0
        [HideInInspector] _SrcBlendAdd ("_SrcBlendAdd", Float) = 1
        [HideInInspector] _ZWrite ("_ZWrite", Float) = 1
    }

    SubShader
    {
        Tags { "Queue"="Geometry" "RenderType"="Opaque" "VRCFallback"="Standard" "LTCGI"="_LTCGI" }
        LOD 300

        Pass
        {
            Name "FORWARD"
            Tags { "LightMode"="ForwardBase" }
            Blend [_SrcBlend] [_DstBlend]
            ZWrite [_ZWrite]
            Cull [_CullMode]
            AlphaToMask [_AlphaToMask]

            HLSLPROGRAM
            #pragma target 5.0
            #pragma only_renderers d3d11
            #pragma vertex NaForwardBaseVert
            #pragma fragment NaForwardBaseFrag
            #pragma multi_compile_instancing
            #pragma multi_compile_fwdbase
            #pragma multi_compile_fog
            #pragma shader_feature_local_fragment _ _BAKERY_SH _BAKERY_RNM _BAKERY_MONOSH _BAKERY_VERTEXLMDIR
            #pragma shader_feature_local _ _PARALLAXMAP
            #pragma shader_feature_local _ _NORMALMAP_SHADOW
            #pragma shader_feature_local _ _BAKERY_VERTEXLM
            #pragma shader_feature_local_fragment _ _NORMALMAP
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT_NORMAL
            #pragma shader_feature_local_fragment _ _OPENPBR_WETNESS
            #pragma shader_feature_local_fragment _ _DETAIL_MAP
            #pragma shader_feature_local_fragment _ _DETAIL_TRIPLANAR
            #pragma shader_feature_local_fragment _ _OPENPBR_EMISSION
            #pragma shader_feature_local_fragment _ _TERRAIN_BIPLANAR
            #pragma shader_feature_local_fragment _ _TERRAIN_STOCHASTIC
            #pragma shader_feature_local_fragment _ _LIGHTMAPSPECULAR
            #pragma shader_feature_local_fragment _ _VRCLV
            #pragma shader_feature_local_fragment _ _LTCGI
            #define _OPENPBR_TERRAIN_BLEND 1
            #include "Library/Pipeline/Pass_ForwardBase.hlsl"
            ENDHLSL
        }

        Pass
        {
            Name "FORWARD_DELTA"
            Tags { "LightMode"="ForwardAdd" }
            Blend [_SrcBlendAdd] One, Zero One
            ZWrite Off
            Cull [_CullMode]
            AlphaToMask [_AlphaToMask]

            HLSLPROGRAM
            #pragma target 5.0
            #pragma only_renderers d3d11
            #pragma vertex NaForwardAddVert
            #pragma fragment NaForwardAddFrag
            #pragma multi_compile_instancing
            #pragma multi_compile_fwdadd_fullshadows
            #pragma multi_compile_fog
            #pragma shader_feature_local _ _PARALLAXMAP
            #pragma shader_feature_local _ _NORMALMAP_SHADOW
            #pragma shader_feature_local _ _BAKERY_VERTEXLM
            #pragma shader_feature_local_fragment _ _NORMALMAP
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT_NORMAL
            #pragma shader_feature_local_fragment _ _OPENPBR_WETNESS
            #pragma shader_feature_local_fragment _ _DETAIL_MAP
            #pragma shader_feature_local_fragment _ _DETAIL_TRIPLANAR
            #pragma shader_feature_local_fragment _ _TERRAIN_BIPLANAR
            #pragma shader_feature_local_fragment _ _TERRAIN_STOCHASTIC
            #define _OPENPBR_TERRAIN_BLEND 1
            #include "Library/Pipeline/Pass_ForwardAdd.hlsl"
            ENDHLSL
        }

        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode"="ShadowCaster" }
            ZWrite On
            ZTest LEqual
            Cull [_CullMode]
            AlphaToMask Off

            HLSLPROGRAM
            #pragma target 5.0
            #pragma only_renderers d3d11
            #pragma vertex NaShadowCasterVert
            #pragma fragment NaShadowCasterFrag
            #pragma multi_compile_instancing
            #pragma multi_compile_shadowcaster
            #pragma shader_feature_local _ _PARALLAXMAP
            #pragma shader_feature_local _ _BAKERY_VERTEXLM
            #pragma shader_feature_local_fragment _ _TERRAIN_BIPLANAR
            #pragma shader_feature_local_fragment _ _TERRAIN_STOCHASTIC
            #define _OPENPBR_TERRAIN_BLEND 1
            #include "Library/Pipeline/Pass_ShadowCaster.hlsl"
            ENDHLSL
        }

        Pass
        {
            Name "META"
            Tags { "LightMode"="Meta" }
            Cull Off

            HLSLPROGRAM
            #pragma target 5.0
            #pragma only_renderers d3d11
            #pragma vertex NaMetaVert
            #pragma fragment NaMetaFrag
            #pragma multi_compile_instancing
            #pragma shader_feature_local_fragment _ EDITOR_VISUALIZATION
            #pragma shader_feature_local _ _BAKERY_VERTEXLM
            #pragma shader_feature_local_fragment _ _NORMALMAP
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT
            #pragma shader_feature_local_fragment _ _OPENPBR_COAT_NORMAL
            #pragma shader_feature_local_fragment _ _OPENPBR_WETNESS
            #pragma shader_feature_local_fragment _ _DETAIL_MAP
            #pragma shader_feature_local_fragment _ _DETAIL_TRIPLANAR
            #pragma shader_feature_local_fragment _ _OPENPBR_EMISSION
            #pragma shader_feature_local_fragment _ _TERRAIN_BIPLANAR
            #pragma shader_feature_local_fragment _ _TERRAIN_STOCHASTIC
            #define _OPENPBR_TERRAIN_BLEND 1
            #include "Library/Pipeline/Pass_Meta.hlsl"
            ENDHLSL
        }
    }
    Fallback Off
    CustomEditor "NaOpenPBRShaderGUI"
}
