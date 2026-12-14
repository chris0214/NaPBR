using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

public partial class NaOpenPBRShaderGUI
{
    private enum Language { English, Chinese, Japanese }
    private Language language;

    private static Language DefaultLanguage()
    {
        switch (Application.systemLanguage)
        {
            case SystemLanguage.Chinese:
            case SystemLanguage.ChineseSimplified:
            case SystemLanguage.ChineseTraditional: return Language.Chinese;
            case SystemLanguage.Japanese: return Language.Japanese;
            default: return Language.English;
        }
    }

    private string T(string en, string zh, string ja) =>
        language == Language.Chinese ? zh : language == Language.Japanese ? ja : en;

    // Search all three sets of labels, the original ShaderLab name and the scripting ID.
    private static readonly Dictionary<string, (string en, string zh, string ja)> Labels =
        new Dictionary<string, (string, string, string)>(StringComparer.Ordinal)
    {
        ["_BaseColor"] = ("Tint", "基础颜色", "ベースカラー"),
        ["_BaseColorMap"] = ("Base color", "颜色贴图", "カラー"),
        ["_BaseWeight"] = ("Base weight", "底层权重", "ベース強度"),
        ["_BaseMetalness"] = ("Metalness", "金属度", "メタリック"),
        ["_SpecularRoughness"] = ("Roughness", "粗糙度", "粗さ"),
        ["_SpecularWeight"] = ("Specular weight", "高光权重", "反射強度"),
        ["_SpecularIOR"] = ("Index of refraction", "折射率 IOR", "屈折率 IOR"),
        ["_SpecularColor"] = ("Specular tint", "高光着色", "反射色"),
        ["_SpecularMap"] = ("Specular map · A", "高光遮罩 · A", "反射マスク · A"),
        ["_BaseDiffuseRoughness"] = ("Diffuse roughness", "漫反射粗糙度", "拡散面の粗さ"),
        ["_DiffuseRoughnessMap"] = ("Diffuse map · R", "漫反射粗糙度图", "拡散粗さマップ"),
        ["_NormalMap"] = ("Normal mapping", "法线贴图开关", "法線を使用"),
        ["_BumpMap"] = ("Normal", "法线贴图", "法線"),
        ["_BumpScale"] = ("Normal strength", "法线强度", "法線強度"),
        ["_ORMMap"] = ("Packed map", "通道贴图", "マスク"),
        ["_ORMChannelPreset"] = ("Packing", "通道布局", "パック形式"),
        ["_AOChannel"] = ("Occlusion", "环境遮蔽", "遮蔽"),
        ["_RoughnessChannel"] = ("Roughness", "粗糙度通道", "粗さ"),
        ["_MetallicChannel"] = ("Metalness", "金属度通道", "金属度"),
        ["_EmissionMaskChannel"] = ("Emission mask", "自发光遮罩", "発光マスク"),
        ["_DetailMaskChannel"] = ("Detail mask", "细节遮罩", "詳細マスク"),
        ["_RoughnessInvert"] = ("Invert roughness", "反转粗糙度", "粗さを反転"),
        ["_OcclusionStrength"] = ("Occlusion", "环境遮蔽", "遮蔽強度"),
        ["_BlendMode"] = ("Surface mode", "渲染模式", "描画モード"),
        ["_CullMode"] = ("Face culling", "面剔除", "カリング"),
        ["_Cutoff"] = ("Alpha threshold", "裁切阈值", "カットオフ"),
        ["_AlphaToMask"] = ("Alpha to coverage", "透明度抗锯齿", "透過の輪郭補正"),
        ["_SpecAAVariance"] = ("Specular AA variance", "高光抗锯齿方差", "反射 AA 分散"),
        ["_SpecAAThreshold"] = ("Specular AA limit", "高光抗锯齿上限", "反射 AA 上限"),
        ["_Anisotropy"] = ("Anisotropy", "各向异性", "異方性"),
        ["_SpecularAnisotropy"] = ("Anisotropy", "各向异性强度", "異方性の強さ"),
        ["_AnisotropyRotation"] = ("Rotation", "旋转方向", "回転"),
        ["_AnisotropyMap"] = ("Direction · RG", "方向贴图 · RG", "方向マップ · RG"),
        ["_Coat"] = ("Clear coat", "清漆层", "クリアコート"),
        ["_CoatColor"] = ("Coat tint", "清漆颜色", "コート色"),
        ["_CoatWeight"] = ("Coat weight", "清漆强度", "コート強度"),
        ["_CoatRoughness"] = ("Coat roughness", "清漆粗糙度", "コートの粗さ"),
        ["_CoatAnisotropy"] = ("Coat anisotropy", "清漆各向异性", "コート異方性"),
        ["_CoatIOR"] = ("Coat IOR", "清漆折射率", "コート屈折率"),
        ["_CoatDarkening"] = ("Darkening", "底层压暗", "下地の暗さ"),
        ["_CoatMap"] = ("Coat mask · RGB", "清漆遮罩 · RGB", "コートマスク"),
        ["_CoatNormal"] = ("Coat normal", "清漆法线", "コート法線"),
        ["_CoatNormalMap"] = ("Normal", "清漆法线贴图", "法線マップ"),
        ["_CoatNormalScale"] = ("Normal strength", "法线强度", "法線強度"),
        ["_ThinFilm"] = ("Thin film", "薄膜干涉", "薄膜干渉"),
        ["_ThinFilmWeight"] = ("Film weight", "薄膜强度", "薄膜強度"),
        ["_ThinFilmThickness"] = ("Film thickness", "薄膜厚度", "膜厚"),
        ["_ThinFilmIOR"] = ("Film IOR", "薄膜折射率", "薄膜屈折率"),
        ["_ThinFilmMap"] = ("Film mask · RG", "薄膜遮罩 · RG", "薄膜マスク"),
        ["_Fuzz"] = ("Fuzz", "织物绒毛", "毛羽"),
        ["_FuzzWeight"] = ("Fuzz weight", "绒毛强度", "毛羽の強度"),
        ["_FuzzColor"] = ("Fuzz color", "绒毛颜色", "毛羽の色"),
        ["_FuzzRoughness"] = ("Fuzz roughness", "绒毛粗糙度", "毛羽の粗さ"),
        ["_FuzzMap"] = ("Fuzz mask", "绒毛贴图", "毛羽マップ"),
        ["_Subsurface"] = ("Subsurface", "次表面散射", "表面下散乱"),
        ["_SubsurfaceWeight"] = ("Scatter weight", "散射强度", "散乱強度"),
        ["_SubsurfaceColor"] = ("Scatter color", "散射颜色", "散乱色"),
        ["_SubsurfaceRadius"] = ("Scatter radius", "散射半径", "散乱半径"),
        ["_SubsurfaceScale"] = ("Scale", "散射比例", "スケール"),
        ["_SubsurfaceThicknessScale"] = ("Thickness scale", "厚度比例", "厚さの倍率"),
        ["_SubsurfaceScatterAnisotropy"] = ("Scatter direction", "散射各向异性", "散乱の異方性"),
        ["_SubsurfaceDistortion"] = ("Distortion", "透光扭曲", "歪み"),
        ["_SubsurfacePower"] = ("Power", "透光指数", "指数"),
        ["_SubsurfaceNormalBlur"] = ("Normal blur", "法线模糊", "法線ぼかし"),
        ["_ThicknessMap"] = ("Thickness · R", "厚度贴图 · R", "厚さマップ · R"),
        ["_Transmission"] = ("Transmission", "透射与折射", "透過と屈折"),
        ["_TransmissionWeight"] = ("Transmission", "透射强度", "透過強度"),
        ["_TransmissionColor"] = ("Transmission tint", "透射颜色", "透過色"),
        ["_RefractionThickness"] = ("Thickness · m", "折射厚度 · 米", "厚さ · m"),
        ["_TransmissionDepth"] = ("Absorption depth", "吸收参考深度", "吸収距離"),
        ["_RefractionBlur"] = ("Refraction blur", "折射模糊", "屈折ぼかし"),
        ["_TransmissionShadowMode"] = ("Glass shadows", "玻璃阴影", "ガラス影"),
        ["_ThinWalled"] = ("Thin walled", "薄壁模式", "薄い壁"),
        ["_Dispersion"] = ("Dispersion", "色散", "分散"),
        ["_TransmissionDispersion"] = ("Dispersion amount", "色散强度", "分散強度"),
        ["_AbbeNumber"] = ("Abbe number", "阿贝数", "アッベ数"),
        ["_Glint"] = ("Glints", "微粒闪光", "微粒子の輝き"),
        ["_GlintWeight"] = ("Glint weight", "闪光强度", "輝きの強さ"),
        ["_GlintRoughness"] = ("Glint roughness", "闪光粗糙度", "輝きの粗さ"),
        ["_GlintDensity"] = ("Density", "微粒密度", "粒子密度"),
        ["_Detail"] = ("Detail layer", "微表面细节", "ディテール"),
        ["_DetailWeight"] = ("Weight", "细节强度", "強度"),
        ["_DetailAlbedo"] = ("Detail color", "细节颜色", "詳細カラー"),
        ["_DetailNormal"] = ("Detail normal", "细节法线", "詳細法線"),
        ["_DetailNormalScale"] = ("Normal strength", "法线强度", "法線強度"),
        ["_DetailORM"] = ("Detail ORM", "细节通道贴图", "詳細 ORM"),
        ["_DetailBlendMode"] = ("Detail blend", "混合方式", "合成方法"),
        ["_DetailTriplanar"] = ("World projection", "世界空间投影", "ワールド投影"),
        ["_DetailBiplanar"] = ("Biplanar", "双平面投影", "二平面投影"),
        ["_Parallax"] = ("Parallax", "视差", "視差"),
        ["_ParallaxMap"] = ("Height · G", "高度贴图 · G", "高さ · G"),
        ["_ParallaxHeight"] = ("Height", "视差高度", "高さ"),
        ["_NormalMapShadows"] = ("Normal shadows", "法线阴影", "法線シャドウ"),
        ["_BumpShadowScale"] = ("Shadow strength", "阴影强度", "影の強度"),
        ["_Hardness"] = ("Hardness", "阴影硬度", "硬さ"),
        ["_Wetness"] = ("Wetness", "潮湿效果", "濡れ"),
        ["_WetnessMap"] = ("Wetness · RG", "潮湿贴图 · RG", "濡れマップ"),
        ["_WetnessAmount"] = ("Wetness", "潮湿程度", "濡れ具合"),
        ["_Porosity"] = ("Porosity", "孔隙率", "多孔度"),
        ["_WetnessRainSlope"] = ("Rain slope", "雨水坡度", "雨の傾き"),
        ["_WetnessEdgeWidth"] = ("Edge width", "边缘宽度", "境界幅"),
        ["_Emission"] = ("Emission", "自发光", "発光"),
        ["_EmissionMap"] = ("Emission map", "发光贴图", "発光マップ"),
        ["_EmissionLuminance"] = ("Luminance", "发光亮度", "輝度"),
        ["_EmissionColor"] = ("Emission tint", "发光颜色", "発光色"),
        ["_EmissionEdgeFade"] = ("Edge fade", "边缘淡出", "輪郭減衰"),
        ["_ExposureOcclusion"] = ("Exposure occlusion", "曝光遮蔽", "露出遮蔽"),
        ["_MicroShadowStrength"] = ("Micro shadows", "微阴影强度", "微小な影"),
        ["_LightmapSpecular"] = ("Lightmap specular", "烘焙高光", "ライトマップ反射"),
        ["_LMSpecMaxSmoothness"] = ("Max smoothness", "最高光滑度", "最大滑らかさ"),
        ["_Bakery"] = ("Bakery mode", "Bakery 模式", "Bakery モード"),
        ["_BakeryVertexLM"] = ("Vertex lightmap", "顶点光照贴图", "頂点ライトマップ"),
        ["_LTCGI"] = ("LTCGI", "LTCGI 面光源", "LTCGI 面光源"),
        ["_LTCGICoat"] = ("Extra coat query", "额外清漆采样", "コート追加計算"),
        ["_VRCLV"] = ("Light Volumes", "Light Volumes 光照体", "Light Volumes"),
        ["_VRCLVSurfaceBias"] = ("Surface bias", "表面偏移", "表面バイアス"),
        ["_MirrorStrength"] = ("Reflection strength", "反射强度", "反射強度"),
        ["_MirrorExposureOcclusion"] = ("Mirror occlusion", "镜面曝光遮蔽", "鏡面の遮蔽"),
        ["_TerrainBlendSource"] = ("Layer source", "地形混合来源", "レイヤー入力"),
        ["_TerrainSplatMap"] = ("Splat map", "地形权重图", "スプラット"),
        ["_TerrainBiplanar"] = ("Biplanar", "双平面投影", "二平面投影"),
        ["_TerrainStochastic"] = ("Stochastic sampling", "随机采样", "確率的サンプル"),
        ["_TerrainLayerScale"] = ("Layer scale", "分层缩放", "スケール"),
        ["_TerrainBlendWidth"] = ("Blend width", "混合宽度", "混合幅"),
        ["_TerrainSlopeStart"] = ("Slope start", "起始坡度", "傾斜開始"),
        ["_TerrainSlopeEnd"] = ("Slope end", "结束坡度", "傾斜終了"),
        ["_TerrainHeightStart"] = ("Height start", "起始高度", "開始高度"),
        ["_TerrainHeightEnd"] = ("Height end", "结束高度", "終了高度"),
        ["_TerrainAlbedo0"] = ("Layer 1 color", "第 1 层颜色", "レイヤー 1 色"),
        ["_TerrainNormal0"] = ("Layer 1 normal", "第 1 层法线", "レイヤー 1 法線"),
        ["_TerrainORMH0"] = ("Layer 1 ORMH", "第 1 层 ORMH", "レイヤー 1 ORMH"),
        ["_TerrainAlbedo1"] = ("Layer 2 color", "第 2 层颜色", "レイヤー 2 色"),
        ["_TerrainNormal1"] = ("Layer 2 normal", "第 2 层法线", "レイヤー 2 法線"),
        ["_TerrainORMH1"] = ("Layer 2 ORMH", "第 2 层 ORMH", "レイヤー 2 ORMH"),
        ["_TerrainAlbedo2"] = ("Layer 3 color", "第 3 层颜色", "レイヤー 3 色"),
        ["_TerrainNormal2"] = ("Layer 3 normal", "第 3 层法线", "レイヤー 3 法線"),
        ["_TerrainORMH2"] = ("Layer 3 ORMH", "第 3 层 ORMH", "レイヤー 3 ORMH"),
        ["_TerrainAlbedo3"] = ("Layer 4 color", "第 4 层颜色", "レイヤー 4 色"),
        ["_TerrainNormal3"] = ("Layer 4 normal", "第 4 层法线", "レイヤー 4 法線"),
        ["_TerrainORMH3"] = ("Layer 4 ORMH", "第 4 层 ORMH", "レイヤー 4 ORMH"),
    };

    private string Caption(string name) => Labels.TryGetValue(name, out var s) ? T(s.en, s.zh, s.ja) : name;
    private static bool Contains(string value, string token) => value.IndexOf(token, StringComparison.OrdinalIgnoreCase) >= 0;
    private static bool Matches(MaterialProperty p, string token)
    {
        if (Contains(p.name, token) || Contains(p.displayName, token)) return true;
        return Labels.TryGetValue(p.name, out var s) &&
               (Contains(s.en, token) || Contains(s.zh, token) || Contains(s.ja, token));
    }
}
