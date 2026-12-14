using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;
using NaOpenPBR.Editor;

namespace NaOpenPBR.Editor
{
    public static class NaShaderCapabilities
    {
        public const string OpenPBR = "Na-OpenPBR/OpenPBR";
        public const string Mirror = "Na-OpenPBR/Mirror";
        public const string Refraction = "Na-OpenPBR/Refraction";
        public const string Terrain = "Na-OpenPBR/Terrain Blend";
        public static IReadOnlyList<string> ShaderNames { get; } = Array.AsReadOnly(new[] { OpenPBR, Mirror, Refraction, Terrain });

        private static HashSet<string> Names(string text) => new HashSet<string>(text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries), StringComparer.Ordinal);
        private static readonly HashSet<string> CommonProperties = Names(@"
            _AOChannel _AlphaToMask _Anisotropy _AnisotropyMap _AnisotropyRotation _Bakery _BakeryVertexLM
            _BaseColor _BaseColorMap _BaseDiffuseRoughness _BaseMetalness _BaseWeight _BlendMode _BumpMap _BumpScale
            _BumpShadowScale _Coat _CoatAnisotropy _CoatColor _CoatDarkening _CoatIOR _CoatMap _CoatNormal
            _CoatNormalMap _CoatNormalScale _CoatRoughness _CoatWeight _CullMode _Cutoff _Detail _DetailAlbedo
            _DetailBiplanar _DetailBlendMode _DetailMaskChannel _DetailNormal _DetailNormalScale _DetailORM
            _DetailTriplanar _DetailWeight _DiffuseRoughnessMap _DstBlend _Emission _EmissionColor _EmissionEdgeFade
            _EmissionLuminance _EmissionMap _EmissionMaskChannel _ExposureOcclusion _Fuzz _FuzzColor _FuzzMap
            _FuzzRoughness _FuzzWeight _Glint _GlintDensity _GlintRoughness _GlintWeight _Hardness
            _LMSpecMaxSmoothness _LTCGI _LTCGICoat _LUT_NaOpenPBR_Fuzz_LTC _LUT_NaOpenPBR_GGX_MS
            _LUT_NaOpenPBR_PreIntegratedSSS _LightmapSpecular _MetallicChannel _MicroShadowStrength _NormalMap
            _NormalMapShadows _ORMChannelPreset _ORMMap _OcclusionStrength _Parallax _ParallaxHeight _ParallaxMap
            _Porosity _RNM0 _RNM1 _RNM2 _RoughnessChannel _RoughnessInvert _SpecAAThreshold _SpecAAVariance
            _SpecularAnisotropy _SpecularColor _SpecularIOR _SpecularMap _SpecularRoughness _SpecularWeight
            _SrcBlend _SrcBlendAdd _Subsurface _SubsurfaceColor _SubsurfaceDistortion _SubsurfaceNormalBlur
            _SubsurfacePower _SubsurfaceScale _SubsurfaceWeight _ThicknessMap _ThinFilm _ThinFilmIOR _ThinFilmMap
            _SubsurfaceRadius _SubsurfaceThicknessScale _SubsurfaceScatterAnisotropy
            _ThinFilmThickness _ThinFilmWeight _VRCLV _VRCLVSurfaceBias _Wetness _WetnessAmount _WetnessEdgeWidth
            _WetnessMap _WetnessRainSlope _ZWrite
        ");
        private static readonly HashSet<string> MirrorProperties = Names(@"
            _MirrorExposureOcclusion _MirrorStrength _ReflectionTex0 _ReflectionTex1
        ");
        private static readonly HashSet<string> RefractionProperties = Names(@"
            _AbbeNumber _Dispersion _RefractionBlur _ThinWalled _Transmission _TransmissionColor _TransmissionDepth
            _TransmissionDispersion _TransmissionWeight _RefractionThickness _TransmissionShadowMode
        ");
        private static readonly HashSet<string> TerrainProperties = Names(@"
            _TerrainAlbedo0 _TerrainAlbedo1 _TerrainAlbedo2 _TerrainAlbedo3 _TerrainBiplanar _TerrainBlendSource
            _TerrainBlendWidth _TerrainHeightEnd _TerrainHeightStart _TerrainLayerScale _TerrainNormal0
            _TerrainNormal1 _TerrainNormal2 _TerrainNormal3 _TerrainORMH0 _TerrainORMH1 _TerrainORMH2 _TerrainORMH3
            _TerrainSlopeEnd _TerrainSlopeStart _TerrainSplatMap _TerrainStochastic
        ");
        private static readonly HashSet<string> BaseKeywords = Names(@"
            EDITOR_VISUALIZATION _BAKERY_MONOSH _BAKERY_RNM _BAKERY_SH _BAKERY_VERTEXLM _BAKERY_VERTEXLMDIR
            _DETAIL_MAP _DETAIL_TRIPLANAR _LIGHTMAPSPECULAR _LTCGI _NORMALMAP _NORMALMAP_SHADOW _OPENPBR_ANISOTROPY
            _OPENPBR_COAT _OPENPBR_COAT_NORMAL _OPENPBR_EMISSION _OPENPBR_FUZZ _OPENPBR_GLINT _OPENPBR_SSS
            _OPENPBR_THINFILM _OPENPBR_WETNESS _PARALLAXMAP _VRCLV
        ");
        private static readonly HashSet<string> RefractionKeywords = Names(@"
            _OPENPBR_DISPERSION _OPENPBR_THIN_WALLED _OPENPBR_TRANSMISSION
        ");
        private static readonly HashSet<string> TerrainKeywords = Names(@"
            _TERRAIN_BIPLANAR _TERRAIN_STOCHASTIC
        ");
        private static readonly HashSet<string> TerrainExcludedKeywords = Names(@"
            _OPENPBR_ANISOTROPY _OPENPBR_FUZZ _OPENPBR_GLINT _OPENPBR_SSS _OPENPBR_THINFILM
        ");

        // An option can exist in ShaderLab and still have no compiled behavior on a variant.
        private static readonly HashSet<string> TerrainInactive = Names(@"
            _Anisotropy _SpecularAnisotropy _AnisotropyRotation _AnisotropyMap
            _ThinFilm _ThinFilmWeight _ThinFilmThickness _ThinFilmIOR _ThinFilmMap
            _Fuzz _FuzzWeight _FuzzColor _FuzzRoughness _FuzzMap
            _Subsurface _SubsurfaceWeight _SubsurfaceColor _ThicknessMap _SubsurfaceScale
            _SubsurfaceDistortion _SubsurfacePower _SubsurfaceNormalBlur
            _SubsurfaceRadius _SubsurfaceThicknessScale _SubsurfaceScatterAnisotropy
            _Glint _GlintWeight _GlintRoughness _GlintDensity
        ");

        public static bool HasProperty(string shader, string name) => ShaderNames.Contains(shader) &&
            (CommonProperties.Contains(name) || (shader == Mirror && MirrorProperties.Contains(name)) ||
             (shader == Refraction && RefractionProperties.Contains(name)) || (shader == Terrain && TerrainProperties.Contains(name)));

        public static bool CanEdit(string shader, string name) => HasProperty(shader, name) &&
            (shader != Terrain || !TerrainInactive.Contains(name));

        // Layer textures replace the single-surface inputs. _BumpMap is still
        // used for UV-space normal shadows, independently of the four layers.
        private static readonly HashSet<string> TerrainReplacedInputs = Names(@"
_BaseColorMap _ORMMap _NormalMap _ORMChannelPreset _AOChannel _RoughnessChannel
_MetallicChannel _EmissionMaskChannel _DetailMaskChannel _RoughnessInvert");

        public static bool TerrainUsesLayerInstead(string name) => TerrainReplacedInputs.Contains(name);

        public static bool HasKeyword(string shader, string name) => ShaderNames.Contains(shader) &&
            ((BaseKeywords.Contains(name) && (shader != Terrain || !TerrainExcludedKeywords.Contains(name))) ||
             (shader == Refraction && RefractionKeywords.Contains(name)) || (shader == Terrain && TerrainKeywords.Contains(name)));

        public static IEnumerable<string> DeclaredProperties(string shader) => CommonProperties.Concat(MirrorProperties)
            .Concat(RefractionProperties).Concat(TerrainProperties).Where(p => HasProperty(shader, p));
        public static IEnumerable<string> DeclaredKeywords(string shader) => BaseKeywords.Concat(RefractionKeywords)
            .Concat(TerrainKeywords).Where(k => HasKeyword(shader, k));
    }

    public readonly struct NaBlendState
    {
        public readonly int SrcBlend, DstBlend, SrcBlendAdd, ZWrite, Queue;
        public readonly string RenderType, VRCFallback;
        public NaBlendState(BlendMode source, BlendMode destination, BlendMode add, int zWrite, int queue, string renderType, string fallback)
        {
            SrcBlend = (int)source; DstBlend = (int)destination; SrcBlendAdd = (int)add;
            ZWrite = zWrite; Queue = queue; RenderType = renderType; VRCFallback = fallback;
        }
    }

    public readonly struct NaLightingPackages
    {
        public const string LtcgiHeader = "Packages/at.pimaker.ltcgi/Shaders/LTCGI.cginc";
        public const string LtcgiStructs = "Packages/at.pimaker.ltcgi/Shaders/LTCGI_structs.cginc";
        public const string VrclvHeader = "Packages/red.sim.lightvolumes/Shaders/LightVolumes.cginc";
        public readonly bool HasLTCGI, HasVRCLV, OutOfSync;
        private NaLightingPackages(bool ltcgi, bool vrclv, bool mismatch = false)
        { HasLTCGI = ltcgi; HasVRCLV = vrclv; OutOfSync = mismatch; }
        public static NaLightingPackages Check(Func<string, bool> exists) =>
            new NaLightingPackages(exists(LtcgiHeader) && exists(LtcgiStructs), exists(VrclvHeader));

        public bool IsAvailable(string property)
        {
            switch (property)
            {
                case "_LTCGI": case "_LTCGICoat": return HasLTCGI;
                case "_VRCLV": case "_VRCLVSurfaceBias": return HasVRCLV;
                default: return true;
            }
        }

        public NaLightingPackages Effective(string header)
        {
            bool lv = false, ltc = false, valid = false;
            string text = header?.Replace("\r\n", "\n").Trim();
            foreach (bool volume in new[] { false, true })
            foreach (bool area in new[] { false, true })
            {
                if (text != NaOpenPBRExternalPackageSync.FormatExternalPackagesHeader(volume, area).Trim()) continue;
                lv = volume; ltc = area; valid = true;
            }
            return new NaLightingPackages(HasLTCGI && ltc, HasVRCLV && lv,
                !valid || HasLTCGI != ltc || HasVRCLV != lv);
        }

        public static NaLightingPackages Installed() => Check(HeaderExists);
        private static NaLightingPackages? cached;
        private static double lastCheck = double.NegativeInfinity;
        public static NaLightingPackages Current(bool refresh = false)
        {
            double now = EditorApplication.timeSinceStartup;
            if (refresh || !cached.HasValue || now - lastCheck > 2)
            {
                cached = Installed().Effective(NaOpenPBRExternalPackageSync.ReadHeader());
                lastCheck = now;
            }
            return cached.Value;
        }

        private static bool HeaderExists(string assetPath)
        {
            if (File.Exists(assetPath)) return true;
            // Packages installed through UPM may live in Library/PackageCache or outside the project.
            var package = UnityEditor.PackageManager.PackageInfo.FindForAssetPath(assetPath);
            if (package == null) return false;
            int suffix = assetPath.IndexOf('/', "Packages/".Length);
            return suffix >= 0 && File.Exists(Path.Combine(package.resolvedPath, assetPath.Substring(suffix + 1)));
        }
    }

    public static class NaOpenPBRExternalPackageSync
    {
        private const string Header = "Shaders/Library/Core/OpenPBR_ExternalPackages.hlsl";
        private const string AssetPath = "Packages/com.na.openpbr/" + Header;

        internal static string ReadHeader()
        {
            var package = UnityEditor.PackageManager.PackageInfo.FindForAssetPath(AssetPath);
            if (package == null) return null;
            try { return File.ReadAllText(Path.Combine(package.resolvedPath, Header)); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        public static string FormatExternalPackagesHeader(bool hasVrclv, bool hasLtcgi) =>
            "#ifndef NA_OPENPBR_EXTERNAL_PACKAGES_INCLUDED\n#define NA_OPENPBR_EXTERNAL_PACKAGES_INCLUDED\n\n" +
            "#ifndef NA_HAS_VRCLV_PACKAGE\n#define NA_HAS_VRCLV_PACKAGE " + (hasVrclv ? "1" : "0") + "\n#endif\n\n" +
            "#ifndef NA_HAS_LTCGI_PACKAGE\n#define NA_HAS_LTCGI_PACKAGE " + (hasLtcgi ? "1" : "0") + "\n#endif\n\n#endif\n";

        // Keep the formatter usable without a running Unity Editor.
        [InitializeOnLoad]
        private static class EditorHook
        {
            private static string lastWarning;

            static EditorHook()
            {
                UnityEditor.PackageManager.Events.registeredPackages += _ => Schedule();
                Schedule();
            }

            private static void Schedule()
            {
                EditorApplication.delayCall -= Sync;
                EditorApplication.delayCall += Sync;
            }

            private static void Sync()
            {
                if (EditorApplication.isCompiling || EditorApplication.isUpdating) { Schedule(); return; }
                var package = UnityEditor.PackageManager.PackageInfo.FindForAssetPath(AssetPath);
                if (package == null) return;
                var lighting = NaLightingPackages.Installed();
                string desired = FormatExternalPackagesHeader(lighting.HasVRCLV, lighting.HasLTCGI);
                string diskPath = Path.Combine(package.resolvedPath, Header);
                try
                {
                    if (File.ReadAllText(diskPath).Replace("\r\n", "\n") == desired) { lastWarning = null; return; }
                    if (package.source != UnityEditor.PackageManager.PackageSource.Local &&
                        package.source != UnityEditor.PackageManager.PackageSource.Embedded)
                    {
                        Report("NaPBR is in an immutable package cache");
                        return;
                    }
                    File.WriteAllText(diskPath, desired);
                    NaLightingPackages.Current(true);
                    AssetDatabase.ImportAsset(AssetPath, ImportAssetOptions.ForceUpdate);
                    lastWarning = null;
                }
                catch (IOException error) { Report(error.Message); }
                catch (UnauthorizedAccessException error) { Report(error.Message); }
            }

            private static void Report(string reason)
            {
                if (reason == lastWarning) return;
                lastWarning = reason;
                Debug.LogWarning("NaPBR could not sync optional lighting headers: " +
                    reason.Replace('\r', ' ').Replace('\n', ' ') + ". Use a writable local or embedded package to enable automatic sync.");
            }
        }
    }

    public static class NaOpenPBRMaterialSync
    {
        public const string BlendProperty = "_BlendMode";
        public const string TransmissionProperty = "_Transmission";
        public const string GrabPass = "Always";
        public static readonly string[] BlendLabels = { "Opaque", "Cutout", "Fade", "Glass (Premultiplied)" };
        private static readonly NaBlendState[] BlendStates = {
            new NaBlendState(BlendMode.One, BlendMode.Zero, BlendMode.One, 1, 2000, "Opaque", "Standard"),
            new NaBlendState(BlendMode.One, BlendMode.Zero, BlendMode.One, 1, 2450, "TransparentCutout", "StandardCutout"),
            new NaBlendState(BlendMode.SrcAlpha, BlendMode.OneMinusSrcAlpha, BlendMode.SrcAlpha, 0, 3000, "Transparent", "StandardFade"),
            new NaBlendState(BlendMode.One, BlendMode.OneMinusSrcAlpha, BlendMode.One, 0, 3000, "Transparent", "StandardFade")
        };

        private static readonly (string Property, string Keyword)[] Toggles = {
            ("_NormalMap", "_NORMALMAP"), ("_Parallax", "_PARALLAXMAP"), ("_NormalMapShadows", "_NORMALMAP_SHADOW"),
            ("_Coat", "_OPENPBR_COAT"), ("_CoatNormal", "_OPENPBR_COAT_NORMAL"), ("_Wetness", "_OPENPBR_WETNESS"),
            ("_Detail", "_DETAIL_MAP"), ("_DetailTriplanar", "_DETAIL_TRIPLANAR"), ("_Anisotropy", "_OPENPBR_ANISOTROPY"),
            ("_ThinFilm", "_OPENPBR_THINFILM"), ("_Fuzz", "_OPENPBR_FUZZ"), ("_Subsurface", "_OPENPBR_SSS"),
            ("_Glint", "_OPENPBR_GLINT"), ("_Emission", "_OPENPBR_EMISSION"), (TransmissionProperty, "_OPENPBR_TRANSMISSION"),
            ("_ThinWalled", "_OPENPBR_THIN_WALLED"), ("_Dispersion", "_OPENPBR_DISPERSION"),
            ("_TerrainBiplanar", "_TERRAIN_BIPLANAR"), ("_TerrainStochastic", "_TERRAIN_STOCHASTIC"),
            ("_LightmapSpecular", "_LIGHTMAPSPECULAR"), ("_BakeryVertexLM", "_BAKERY_VERTEXLM"), ("_VRCLV", "_VRCLV"), ("_LTCGI", "_LTCGI")
        };
        internal static readonly string[] BakeryKeywords = { "_BAKERY_SH", "_BAKERY_RNM", "_BAKERY_MONOSH", "_BAKERY_VERTEXLMDIR" };
        public static NaBlendState GetBlendState(int mode) => BlendStates[mode >= 0 && mode < BlendStates.Length ? mode : 0];
        internal static bool Has(Material mat, string name) => mat && mat.shader &&
            NaShaderCapabilities.CanEdit(mat.shader.name, name) && mat.HasProperty(name);
        internal static float Read(Material mat, string name) => Has(mat, name) ? mat.GetFloat(name) : 0;
        internal static void Write(Material mat, string name, float value) { if (Has(mat, name)) mat.SetFloat(name, value); }
        internal static void Write(Material mat, string name, Color value) { if (Has(mat, name)) mat.SetColor(name, value); }
        internal static Material[] Targets(IEnumerable<UnityEngine.Object> objects) => objects.OfType<Material>()
            .Where(mat => mat && mat.shader && NaShaderCapabilities.ShaderNames.Contains(mat.shader.name)).Distinct().ToArray();

        public static float GetAlphaToMask(float blendMode, float alphaToMask) => blendMode == 1f ? alphaToMask : 0f;

        private static void SyncAlphaToMask(Material mat)
        {
            float current = Read(mat, "_AlphaToMask");
            float desired = GetAlphaToMask(Read(mat, BlendProperty), current);
            if (desired != current) Write(mat, "_AlphaToMask", desired);
        }

        public static void ApplyBlendMode(Material mat, int blendMode)
        {
            if (!Has(mat, BlendProperty)) return;
            int mode = blendMode >= 0 && blendMode < BlendStates.Length ? blendMode : 0;
            var state = GetBlendState(mode);
            Write(mat, BlendProperty, mode);
            SyncAlphaToMask(mat);
            Write(mat, "_SrcBlend", state.SrcBlend); Write(mat, "_DstBlend", state.DstBlend);
            Write(mat, "_SrcBlendAdd", state.SrcBlendAdd); Write(mat, "_ZWrite", state.ZWrite);
            mat.SetOverrideTag("RenderType", state.RenderType);
            mat.SetOverrideTag("VRCFallback", state.VRCFallback);
            mat.renderQueue = state.Queue;
        }

        public static void SetGrabPass(Material mat, bool enabled)
        {
            if (!Has(mat, TransmissionProperty)) return;
            mat.SetShaderPassEnabled(GrabPass, enabled);
            if (!enabled) Write(mat, TransmissionProperty, 0);
            SyncKeywords(mat);
        }

        // Pure and shared with the audit: every output key belongs to this shader.
        public static Dictionary<string, bool> KeywordStates(string shader, Func<string, float> read,
            bool grab, bool hasLtcgi, bool hasVrclv)
        {
            bool On(string p) => NaShaderCapabilities.CanEdit(shader, p) && read(p) > 0.5f;
            var states = new Dictionary<string, bool>(StringComparer.Ordinal);
            foreach (var entry in Toggles)
            {
                if (!NaShaderCapabilities.HasKeyword(shader, entry.Keyword)) continue;
                bool enabled = On(entry.Property);
                switch (entry.Property)
                {
                    case "_CoatNormal": enabled &= On("_Coat") || On("_Wetness"); break;
                    case "_DetailTriplanar": enabled &= On("_Detail"); break;
                    case TransmissionProperty: enabled &= grab; break;
                    case "_ThinWalled": case "_Dispersion": enabled &= On(TransmissionProperty) && grab; break;
                    case "_LTCGI": enabled &= hasLtcgi; break;
                    case "_VRCLV": enabled &= hasVrclv; break;
                }
                states.Add(entry.Keyword, enabled);
            }
            if (NaShaderCapabilities.CanEdit(shader, "_Bakery"))
            {
                int mode = (int)read("_Bakery");
                for (int i = 0; i < BakeryKeywords.Length; i++) states.Add(BakeryKeywords[i], mode == i + 1);
            }
            return states;
        }

        public static void SyncKeywords(Material mat)
        {
            if (!Has(mat, BlendProperty)) return;
            SyncAlphaToMask(mat);
            var packages = NaLightingPackages.Current();
            bool grab = !Has(mat, TransmissionProperty) || mat.GetShaderPassEnabled(GrabPass);
            foreach (var pair in KeywordStates(mat.shader.name, p => Read(mat, p), grab, packages.HasLTCGI, packages.HasVRCLV))
            {
                var keyword = mat.shader.keywordSpace.FindKeyword(pair.Key);
                if (keyword.isValid && mat.IsKeywordEnabled(keyword) != pair.Value) mat.SetKeyword(keyword, pair.Value);
            }
            Color color = Has(mat, "_EmissionColor") ? mat.GetColor("_EmissionColor") : Color.black;
            bool emits = Read(mat, "_Emission") > 0.5f && Read(mat, "_EmissionLuminance") > 0 && color.maxColorComponent > 0;
            var flags = mat.globalIlluminationFlags;
            var corrected = emits ? flags & ~MaterialGlobalIlluminationFlags.EmissiveIsBlack : flags | MaterialGlobalIlluminationFlags.EmissiveIsBlack;
            if (flags != corrected) mat.globalIlluminationFlags = corrected;
        }

        internal static void Edit(Material[] materials, string label, Action<Material> change)
        {
            if (materials.Length == 0) return;
            Undo.RecordObjects(materials, label);
            foreach (var mat in materials)
            {
                change(mat);
                SyncKeywords(mat);
                EditorUtility.SetDirty(mat);
            }
        }
    }
}

public partial class NaOpenPBRShaderGUI : ShaderGUI
{
    private const string Pref = "NaOpenPBR.Inspector.";
    private MaterialEditor editor;
    private MaterialProperty[] properties;
    private Material[] materials;

    public override void ValidateMaterial(Material material) => NaOpenPBRMaterialSync.SyncKeywords(material);

    public override void AssignNewShaderToMaterial(Material material, Shader oldShader, Shader newShader)
    {
        base.AssignNewShaderToMaterial(material, oldShader, newShader);
        if (!NaOpenPBRMaterialSync.Has(material, NaOpenPBRMaterialSync.BlendProperty)) return;
        NaOpenPBRMaterialSync.ApplyBlendMode(material, (int)NaOpenPBRMaterialSync.Read(material, NaOpenPBRMaterialSync.BlendProperty));
        NaOpenPBRMaterialSync.SyncKeywords(material);
    }

    private enum Page { Surface, Layers, World, Check }
    private Page page;
    private string query = "";
    private NaLightingPackages packages;
    private bool initialized;
    private bool full;
    private bool shaderPropertiesChanged;

    public override void OnGUI(MaterialEditor materialEditor, MaterialProperty[] props)
    {
        editor = materialEditor;
        properties = props;
        propertyCache.Clear();
        materials = NaOpenPBRMaterialSync.Targets(editor.targets);
        if (materials.Length == 0) return;
        packages = NaLightingPackages.Current();
        if (!initialized)
        {
            language = (Language)EditorPrefs.GetInt(Pref + "Language", (int)DefaultLanguage());
            full = EditorPrefs.GetBool(Pref + "Full", false);
            initialized = true;
        }
        float oldLabel = EditorGUIUtility.labelWidth, oldField = EditorGUIUtility.fieldWidth;
        int oldIndent = EditorGUI.indentLevel;
        bool oldMixed = EditorGUI.showMixedValue;
        shaderPropertiesChanged = false;
        try
        {
            EditorGUI.indentLevel = 0;
            EditorGUIUtility.fieldWidth = 44;
            EnsureStyles();
            EditorGUI.BeginChangeCheck();
            Toolbar();
            if (EditorGUI.EndChangeCheck()) editor.Repaint();
            EditorGUIUtility.labelWidth = Mathf.Clamp(panelWidth * .41f, 72, 174);
            if (!string.IsNullOrWhiteSpace(query)) SearchResults();
            else
            {
                if (page == Page.Surface) Surface();
                if (page == Page.Surface || page == Page.Layers) LayersAndVariants();
                if (page == Page.Surface) Settings();
                if (page == Page.World) World();
                if (page == Page.Check) Diagnostics();
            }
            GUILayout.Space(5);
            if (shaderPropertiesChanged)
            {
                Undo.RecordObjects(materials, "Sync NaPBR material");
                foreach (var mat in materials) { NaOpenPBRMaterialSync.SyncKeywords(mat); EditorUtility.SetDirty(mat); }
            }
        }
        finally
        {
            EditorGUIUtility.labelWidth = oldLabel;
            EditorGUIUtility.fieldWidth = oldField;
            EditorGUI.indentLevel = oldIndent;
            EditorGUI.showMixedValue = oldMixed;
        }
    }

    private bool Terrain => Property("_TerrainBlendSource") != null;
    private void Surface()
    {
        Group(T("Surface", "基础表面", "サーフェス"), () => {
            if (!Terrain) MapStrip("_BaseColorMap", "_BumpMap", "_ORMMap");
            Draw("_BaseColor", "_SpecularRoughness", "_BaseMetalness");
            if (Terrain || On("_NormalMap")) Draw("_BumpScale");
            Draw("_OcclusionStrength");
            if (!Terrain)
            {
                if (Assigned("_ORMMap"))
                    Note(T("Roughness and metalness multiply the map values.",
                           "粗糙度和金属度会分别乘以对应的贴图通道值。",
                           "粗さと金属度は各チャンネルの値に乗算されます。"));
                if (full) TextureTransform("_BaseColorMap");
            }
            if (full) Draw("_BaseWeight", "_BaseDiffuseRoughness", "_DiffuseRoughnessMap");
        }, true, id: "Surface");

        if (!Terrain)
        {
            Group(T("Packed channels", "通道映射", "チャンネル設定"), () => {
                Draw("_ORMChannelPreset");
                if (Any("_ORMChannelPreset", 3))
                    Draw("_AOChannel", "_RoughnessChannel", "_MetallicChannel", "_EmissionMaskChannel",
                         "_DetailMaskChannel", "_RoughnessInvert");
                ChannelStrip();
            }, Assigned("_ORMMap"), id: "Channels");
            if (!full) Group(T("Tiling & offset", "平铺与偏移", "タイリングとオフセット"),
                () => TextureTransform("_BaseColorMap"), id: "Mapping");
        }
    }

    private void Settings()
    {
        Group(T("Reflections", "反射与高光", "反射とハイライト"), () => {
            Draw("_SpecularWeight", "_SpecularIOR", "_SpecularColor", "_SpecularMap");
            if (materials.Any(m => NaOpenPBRMaterialSync.Read(m, "_BaseMetalness") > 0))
                Note(T("On metal, specular tint controls reflections near the edge (F82).",
                       "金属部分的高光着色控制掠射角反射颜色（F82）。",
                       "金属では反射色がエッジ付近の反射（F82）を調整します。"));
            if (full) Draw("_SpecAAVariance", "_SpecAAThreshold");
        }, full, id: "Specular");
        Group(T("Rendering", "渲染设置", "描画設定"), () => {
            Blend();
            Draw("_CullMode");
            if (Any("_BlendMode", 1)) Draw("_Cutoff", "_AlphaToMask");
            editor.EnableInstancingField();
            editor.DoubleSidedGIField();
            editor.RenderQueueField();
        }, full, id: "Rendering");
    }

    private void LayersAndVariants()
    {
        if (page == Page.Layers)
        {
            ToggleGroup("Coat", "_Coat", () => {
                Draw("_CoatWeight", "_CoatColor", "_CoatRoughness", "_CoatMap");
                if (full) Draw("_CoatAnisotropy", "_CoatIOR", "_CoatDarkening");
            });
            if (On("_Coat") || On("_Wetness"))
                ToggleGroup("Coat Normal", "_CoatNormal", () => Draw("_CoatNormalMap", "_CoatNormalScale"));
            ToggleGroup("Anisotropy", "_Anisotropy", () => Draw("_SpecularAnisotropy", "_AnisotropyRotation", "_AnisotropyMap"));
            ToggleGroup("Detail", "_Detail", () => {
                Draw("_DetailAlbedo", "_DetailNormal", "_DetailORM", "_DetailWeight", "_DetailNormalScale",
                     "_DetailBlendMode", "_DetailTriplanar");
                if (On("_DetailTriplanar")) Draw("_DetailBiplanar");
                TextureTransform("_DetailAlbedo");
            });
            ToggleGroup("Wetness", "_Wetness", () => {
                Draw("_WetnessMap", "_WetnessAmount", "_Porosity");
                if (full) Draw("_WetnessRainSlope", "_WetnessEdgeWidth");
            });
            ToggleGroup("Thin-Film", "_ThinFilm", () => Draw("_ThinFilmWeight", "_ThinFilmThickness", "_ThinFilmIOR", "_ThinFilmMap"));
            ToggleGroup("Fuzz", "_Fuzz", () => Draw("_FuzzWeight", "_FuzzColor", "_FuzzRoughness", "_FuzzMap"));
            ToggleGroup("Subsurface", "_Subsurface", () => {
                Draw("_SubsurfaceWeight", "_SubsurfaceColor", "_ThicknessMap", "_SubsurfaceScale", "_SubsurfaceRadius");
                if (full) Draw("_SubsurfaceThicknessScale", "_SubsurfaceScatterAnisotropy",
                               "_SubsurfaceDistortion", "_SubsurfacePower", "_SubsurfaceNormalBlur");
            });
            ToggleGroup("Parallax", "_Parallax", () => Draw("_ParallaxMap", "_ParallaxHeight"));
            ToggleGroup("Normal Shadows", "_NormalMapShadows", () => {
                if (Terrain)
                {
                    Draw("_BumpMap");
                    Note(T("Shadows sample this normal map on UV0. Layer normals still control shading.",
                        "阴影从 UV0 采样这张法线贴图。表面着色仍使用四层地形法线。",
                        "影には UV0 の法線マップを使用します。表面の法線は地形レイヤーから取得します。"));
                }
                Draw("_BumpShadowScale", "_Hardness");
            });
        }
        if (page == Page.Surface)
        {
            if (Property("_Transmission") != null)
            {
                ToggleGroup("Transmission", "_Transmission", () => {
                    Draw("_TransmissionWeight", "_TransmissionColor", "_RefractionThickness", "_ThicknessMap",
                         "_TransmissionDepth", "_RefractionBlur", "_ThinWalled");
                    if (full) Draw("_TransmissionShadowMode");
                    ToggleGroup("Dispersion", "_Dispersion", () => Draw("_TransmissionDispersion", "_AbbeNumber"));
                }, true);
                if (full || On("_Transmission")) Grab();
            }
        }
        if (page == Page.Layers)
            ToggleGroup("Glint 2025", "_Glint", () => Draw("_GlintWeight", "_GlintRoughness", "_GlintDensity"));
        if (page == Page.Surface)
        {
            if (Property("_TerrainBlendSource") != null) Group(T("Terrain", "地形分层", "地形"), () => {
                Draw("_TerrainBlendSource", "_TerrainSplatMap", "_TerrainBiplanar", "_TerrainStochastic", "_TerrainLayerScale", "_TerrainBlendWidth");
                if (Any("_TerrainBlendSource", 2)) Draw("_TerrainSlopeStart", "_TerrainSlopeEnd", "_TerrainHeightStart", "_TerrainHeightEnd");
                Group("01", () => Draw("_TerrainAlbedo0", "_TerrainNormal0", "_TerrainORMH0"), true);
                Group("02", () => Draw("_TerrainAlbedo1", "_TerrainNormal1", "_TerrainORMH1"));
                Group("03", () => Draw("_TerrainAlbedo2", "_TerrainNormal2", "_TerrainORMH2"));
                Group("04", () => Draw("_TerrainAlbedo3", "_TerrainNormal3", "_TerrainORMH3"));
                if (Any("_TerrainBlendSource", 1) && On("_BakeryVertexLM"))
                    Note(T("Vertex lightmaps use the splat map instead of vertex color.",
                           "顶点光照贴图已占用顶点色，混合将使用地形权重图。",
                           "頂点ライトマップ使用時はスプラットを使用します。"));
            }, true, id: "Terrain");
            if (Property("_MirrorStrength") != null) Group(T("Mirror", "镜面反射", "ミラー"), () => {
                Draw("_MirrorStrength", "_MirrorExposureOcclusion");
                Note(T("VRC_MirrorReflection supplies both eye textures.", "双眼纹理由 VRC_MirrorReflection 提供。",
                       "両眼のテクスチャは VRC_MirrorReflection が提供します。"));
            }, true, id: "Mirror");
        }
        if (page == Page.Layers)
            ToggleGroup("Emission", "_Emission", () => {
                Draw("_EmissionLuminance", "_EmissionColor", "_EmissionMap", "_EmissionEdgeFade");
                editor.LightmapEmissionFlagsProperty(0, true, false);
            });
    }

    private void World()
    {
        Group(T("World lighting", "世界光照", "ワールド照明"), () => {
            Draw("_ExposureOcclusion");
            if (full) Draw("_MicroShadowStrength");
            Draw("_Bakery", "_BakeryVertexLM");
        }, true, id: "World");
        ToggleGroup("Lightmap Specular", "_LightmapSpecular", () => Draw("_LMSpecMaxSmoothness"));
        Integration("_VRCLV", packages.HasVRCLV, () => {
            Draw("_VRCLVSurfaceBias");
            using (new EditorGUILayout.HorizontalScope())
            {
                if (GUILayout.Button(T("World · 0.05", "世界 · 0.05", "ワールド · 0.05"))) SetValue("_VRCLVSurfaceBias", .05f);
                if (GUILayout.Button(T("Avatar · 0", "角色 · 0", "アバター · 0"))) SetValue("_VRCLVSurfaceBias", 0);
            }
        });
        Integration("_LTCGI", packages.HasLTCGI, () => {
            Draw("_LTCGICoat");
            if (On("_LTCGICoat")) Note(T("A second query is used for active coats.", "清漆生效时会额外采样一次面光。", "有効なコートには追加の計算が必要です。"));
        });
        Note(T("Availability checks shader headers. Scene coverage and runtime lighting need a scene test.",
               "此处检查插件接口。光源是否照到物件、运行时是否生效，仍需在场景中验证。",
               "表示はシェーダー連携の可否です。照明の範囲と実行時の状態はシーンで確認してください。"));
        LightingWarnings();
        SceneUsage();
    }

    private void Toolbar()
    {
        Header();
        if (packages.OutOfSync && page != Page.World && page != Page.Check)
            Note(T("Lighting integration needs attention. Open World.", "光照接口未同步，请查看世界光照。", "照明の状態をワールドで確認してください。"));
    }

    // MaterialProperty instances belong to the current selection and IMGUI event.
    private readonly Dictionary<string, MaterialProperty> propertyCache = new Dictionary<string, MaterialProperty>();
    private MaterialProperty Property(string name)
    {
        if (!propertyCache.TryGetValue(name, out var p))
        {
            p = materials.All(m => NaOpenPBRMaterialSync.Has(m, name)) ? FindProperty(name, properties, false) : null;
            propertyCache[name] = p;
        }
        return p;
    }
    private bool Any(string name, float value) => materials.Any(m => NaOpenPBRMaterialSync.Read(m, name) == value);
    private bool On(string name) => materials.Any(m => NaOpenPBRMaterialSync.Read(m, name) > 0.5f);
    private bool Assigned(string name) => materials.Any(m => NaOpenPBRMaterialSync.Has(m, name) && m.GetTexture(name));

    private void SetValue(string name, float value)
    {
        NaOpenPBRMaterialSync.Edit(materials, "Edit " + name, m => {
            NaOpenPBRMaterialSync.Write(m, name, value);
            if (name == NaOpenPBRMaterialSync.TransmissionProperty) NaOpenPBRMaterialSync.SetGrabPass(m, value > 0);
        });
        editor.PropertiesChanged();
    }

    private void Draw(params string[] names)
    {
        foreach (string name in names)
        {
            var p = Property(name);
            if (p != null) Field(p);
        }
    }

    private void Field(MaterialProperty p)
    {
        if (p.name == "_SubsurfaceRadius") { Radius(p); return; }
        if (p.name == "_BlendMode") { Blend(); return; }
        if (p.name == "_Transmission") { Flag(p); return; }
        EditorGUI.BeginChangeCheck();
        if (p.type == MaterialProperty.PropType.Texture)
            editor.TexturePropertySingleLine(Content(p), p);
        else editor.ShaderProperty(p, Content(p));
        shaderPropertiesChanged |= EditorGUI.EndChangeCheck();
    }

    private void TextureTransform(string name)
    {
        var p = Property(name);
        if (p == null) return;
        EditorGUI.BeginChangeCheck();
        editor.TextureScaleOffsetProperty(p);
        shaderPropertiesChanged |= EditorGUI.EndChangeCheck();
    }

    private void Radius(MaterialProperty p)
    {
        for (int channel = 0; channel < 3; ++channel)
        {
            float current = p.vectorValue[channel];
            bool mixed = materials.Any(m => m.GetVector(p.name)[channel] != current);
            using (new Mixed(mixed))
            {
                EditorGUI.BeginChangeCheck();
                float value = EditorGUILayout.Slider(Caption(p.name) + " " + "RGB"[channel], current, .01f, 2f);
                if (EditorGUI.EndChangeCheck())
                {
                    int index = channel;
                    NaOpenPBRMaterialSync.Edit(materials, "Adjust scattering radius", m => {
                        var rgb = m.GetVector(p.name);
                        rgb[index] = value;
                        m.SetVector(p.name, rgb);
                    });
                    editor.PropertiesChanged();
                }
            }
        }
    }

    private void Blend()
    {
        var p = Property(NaOpenPBRMaterialSync.BlendProperty);
        if (p == null) return;
        using (new Mixed(p.hasMixedValue))
        {
            EditorGUI.BeginChangeCheck();
            int mode = EditorGUILayout.Popup(Caption(p.name), (int)p.floatValue, BlendNames());
            if (!EditorGUI.EndChangeCheck()) return;
            NaOpenPBRMaterialSync.Edit(materials, "Change blend mode", m => NaOpenPBRMaterialSync.ApplyBlendMode(m, mode));
            editor.PropertiesChanged();
        }
    }

    private static bool Grabbing(Material m) => m.GetShaderPassEnabled(NaOpenPBRMaterialSync.GrabPass);
    private void Grab()
    {
        bool grab = Grabbing(materials[0]);
        using (new Mixed(materials.Any(m => Grabbing(m) != grab)))
        {
            EditorGUI.BeginChangeCheck();
            bool next = EditorGUILayout.ToggleLeft(T("Screen capture · GrabPass", "屏幕抓取 · GrabPass", "画面取得 · GrabPass"), grab);
            if (!EditorGUI.EndChangeCheck()) return;
            NaOpenPBRMaterialSync.Edit(materials, "Change GrabPass", m => NaOpenPBRMaterialSync.SetGrabPass(m, next));
            editor.PropertiesChanged();
        }
    }

    private void Flag(MaterialProperty p)
    {
        using (new Mixed(p.hasMixedValue))
        {
            EditorGUI.BeginChangeCheck();
            bool next = EditorGUILayout.Toggle(Content(p), p.floatValue > .5f);
            if (EditorGUI.EndChangeCheck()) SetValue(p.name, next ? 1 : 0);
        }
    }

    private readonly struct Mixed : IDisposable
    {
        private readonly bool before;
        public Mixed(bool mixed) { before = EditorGUI.showMixedValue; EditorGUI.showMixedValue = mixed; }
        public void Dispose() => EditorGUI.showMixedValue = before;
    }
}
