using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;

namespace NaOpenPBR.Editor
{
    public readonly struct NaTextureSnapshot
    {
        public readonly object Reference;
        public readonly Vector2 Scale, Offset;
        public NaTextureSnapshot(object reference, Vector2 scale, Vector2 offset) { Reference = reference; Scale = scale; Offset = offset; }
    }

    public struct NaSourceMaterialSnapshot
    {
        public string ShaderName { get; }
        public readonly Dictionary<string, float> Floats;
        public readonly Dictionary<string, int> Integers;
        public readonly Dictionary<string, Color> Colors;
        public readonly Dictionary<string, Vector4> Vectors;
        public readonly Dictionary<string, NaTextureSnapshot> Textures;
        public readonly HashSet<string> Keywords;
        public readonly int Queue;
        public readonly MaterialGlobalIlluminationFlags GIFlags;

        public NaSourceMaterialSnapshot(string shaderName, int queue = -1, MaterialGlobalIlluminationFlags giFlags = 0)
        {
            ShaderName = shaderName; Queue = queue; GIFlags = giFlags;
            Floats = new Dictionary<string, float>(StringComparer.Ordinal); Integers = new Dictionary<string, int>(StringComparer.Ordinal);
            Colors = new Dictionary<string, Color>(StringComparer.Ordinal); Vectors = new Dictionary<string, Vector4>(StringComparer.Ordinal);
            Textures = new Dictionary<string, NaTextureSnapshot>(StringComparer.Ordinal); Keywords = new HashSet<string>(StringComparer.Ordinal);
        }

        public bool HasNumber(string key) => Floats.ContainsKey(key) || Integers.ContainsKey(key);
        public float Number(string key, float fallback = 0) => Floats.TryGetValue(key, out var f) ? f : Integers.TryGetValue(key, out var i) ? i : fallback;
        public bool Assigned(string key) => Textures.TryGetValue(key, out var value) && value.Reference != null;

        public static NaSourceMaterialSnapshot Capture(Material mat)
        {
            var shader = mat.shader;
            var snap = new NaSourceMaterialSnapshot(shader.name, mat.renderQueue, mat.globalIlluminationFlags);
            snap.Keywords.UnionWith(mat.shaderKeywords);
            for (int i = 0; i < shader.GetPropertyCount(); i++)
            {
                var key = shader.GetPropertyName(i);
                switch (shader.GetPropertyType(i))
                {
                    case ShaderPropertyType.Color: snap.Colors.Add(key, mat.GetColor(key)); break;
                    case ShaderPropertyType.Vector: snap.Vectors.Add(key, mat.GetVector(key)); break;
                    case ShaderPropertyType.Int: snap.Integers.Add(key, mat.GetInteger(key)); break;
                    case ShaderPropertyType.Texture:
                        Texture texture = mat.GetTexture(key);
                        snap.Textures.Add(key, new NaTextureSnapshot(texture ? texture : null, mat.GetTextureScale(key), mat.GetTextureOffset(key)));
                        break;
                    default: snap.Floats.Add(key, mat.GetFloat(key)); break;
                }
            }
            return snap;
        }
    }

    public enum NaMigrationStatus { DirectExact, RequiresManualAdjust, UnsupportedPreserved }

    public sealed class NaMigrationPlan
    {
        public string TargetShader { get; internal set; }
        public int BlendMode { get; internal set; }
        public NaMigrationStatus Status { get; internal set; }
        public Dictionary<string, float> Floats { get; } = new Dictionary<string, float>();
        public Dictionary<string, Color> Colors { get; } = new Dictionary<string, Color>();
        public Dictionary<string, NaTextureSnapshot> Textures { get; } = new Dictionary<string, NaTextureSnapshot>();
        public List<string> Notes { get; } = new List<string>();

        internal void Review(string reason) { if (Status != NaMigrationStatus.UnsupportedPreserved) Status = NaMigrationStatus.RequiresManualAdjust; Notes.Add(reason); }
        internal NaMigrationPlan Preserve(string reason) { Status = NaMigrationStatus.UnsupportedPreserved; Notes.Add(reason); return this; }
    }

    public sealed class NaOpenPBRMigrator : EditorWindow
    {
        private enum Scope { Selected, Scene }
        private Scope scope;
        private bool backup = true;
        private string report = "";
        private Vector2 scroll;
        private Material[] candidates = Array.Empty<Material>();
        private const string Extras = "Silent/Filamented Extras/";

        [MenuItem("Tools/NaPBR/Migrate Selected Materials")]
        private static void OpenSelected() => Open(Scope.Selected);
        [MenuItem("Tools/NaPBR/Migrate Scene Materials")]
        private static void OpenScene() => Open(Scope.Scene);
        public static void OpenFromInspector() => Open(Selection.GetFiltered<Material>(SelectionMode.Assets)
            .Any(m => m && m.shader && IsSource(m.shader.name)) ? Scope.Selected : Scope.Scene);

        private static void Open(Scope initial)
        {
            var window = GetWindow<NaOpenPBRMigrator>("NaPBR Migration");
            window.scope = initial; window.Scan(); window.Show();
        }

        private void OnEnable() => Scan();
        private void OnSelectionChange() { if (scope == Scope.Selected) Scan(); }
        private void Scan()
        {
            var pool = scope == Scope.Selected ? Selection.GetFiltered<Material>(SelectionMode.Assets) : NaMaterialScope.SceneMaterials();
            candidates = pool.Where(m => m && m.shader && IsSource(m.shader.name)).Distinct().OrderBy(m => m.name).ToArray();
            Repaint();
        }

        private void OnGUI()
        {
            EditorGUI.BeginChangeCheck();
            scope = (Scope)EditorGUILayout.EnumPopup("Material scope", scope);
            if (EditorGUI.EndChangeCheck()) Scan();
            EditorGUILayout.HelpBox("Materials are edited in place. Unsupported materials stay untouched. For manual cases, the report lists the texture or setting to review.", MessageType.Info);
            backup = EditorGUILayout.ToggleLeft("Copy a persistent .mat backup before switching shaders", backup);
            if (backup) EditorGUILayout.LabelField("Backups go in Assets/Na-OpenPBR Migration Backups.", EditorStyles.wordWrappedLabel);
            EditorGUILayout.LabelField("Supported source materials", candidates.Length.ToString());
            using (new EditorGUILayout.HorizontalScope())
            {
                if (GUILayout.Button("Refresh")) Scan();
                using (new EditorGUI.DisabledScope(candidates.Length == 0))
                {
                    if (GUILayout.Button("Preview")) report = Run(candidates, false, backup);
                    if (GUILayout.Button("Migrate")) { report = Run(candidates, true, backup); Scan(); }
                }
            }
            using (var view = new EditorGUILayout.ScrollViewScope(scroll))
            { scroll = view.scrollPosition; EditorGUILayout.TextArea(report, GUILayout.ExpandHeight(true)); }
        }

        public static bool IsSource(string name) => name != null && (name == "Standard" || name == "Standard (Specular setup)" ||
            name == "Silent/Filamented" || name.StartsWith("Silent/Filamented (", StringComparison.Ordinal) || name.StartsWith(Extras, StringComparison.Ordinal));

        // Inputs within this method are source shader names. All output names pass through the target capability table.
        public static NaMigrationPlan ComputeMigrationPlan(NaSourceMaterialSnapshot s)
        {
            var plan = new NaMigrationPlan { TargetShader = NaShaderCapabilities.OpenPBR };
            if (!IsSource(s.ShaderName)) return plan.Preserve("Source shader is not a supported Standard or Silent/Filamented shader.");
            bool extras = s.ShaderName.StartsWith(Extras, StringComparison.Ordinal);
            bool spec = s.ShaderName.IndexOf("Specular setup", StringComparison.OrdinalIgnoreCase) >= 0;
            bool rough = s.ShaderName.IndexOf("Roughness setup", StringComparison.OrdinalIgnoreCase) >= 0;
            float sourceMode = s.Number("_Mode", s.Number("_BlendMode"));
            int mode = (int)sourceMode;
            if (mode != sourceMode || mode < 0 || mode > 3)
                return plan.Preserve(extras && mode == 4 ? "Filamented Extras Additive has no equivalent target blend mode." : "Unknown source blend mode: " + sourceMode);
            plan.BlendMode = extras && mode >= 2 ? 5 - mode : mode;
            if (extras && !s.HasNumber("_Mode") && !s.HasNumber("_BlendMode") &&
                (s.Number("_AtoCmode") > .5f || s.Keywords.Contains("_ALPHATEST_ON")))
                plan.BlendMode = 1;
            if (spec && s.Assigned("_SpecGlossMap")) return plan.Preserve("The RGB SpecGlossMap cannot be represented: OpenPBR's Specular Map reads only alpha.");
            if (s.ShaderName.IndexOf("Cloth", StringComparison.OrdinalIgnoreCase) >= 0)
                return plan.Preserve("Filamented Cloth uses a different sheen model and map layout; its source was preserved.");
            if (s.Assigned("_AnimationMOESMap") || s.Assigned("_MaskMapA") || s.Assigned("_MaskMapR") || s.Assigned("_MaskMapG") || s.Assigned("_MaskMapB"))
                return plan.Preserve("Animated or layered Filamented masks cannot be represented by one OpenPBR ORM texture.");

            bool refraction = s.ShaderName.IndexOf("Refraction", StringComparison.OrdinalIgnoreCase) >= 0;
            bool mirror = s.ShaderName.IndexOf("Mirror", StringComparison.OrdinalIgnoreCase) >= 0;
            if (refraction) plan.TargetShader = NaShaderCapabilities.Refraction;
            else if (mirror) plan.TargetShader = NaShaderCapabilities.Mirror;

            void Float(string target, float value) { if (NaShaderCapabilities.CanEdit(plan.TargetShader, target)) plan.Floats[target] = value; }
            void CopyFloat(string name) { if (s.HasNumber(name)) Float(name, s.Number(name)); }
            void ColorValue(string target, string source)
            { if (s.Colors.TryGetValue(source, out var color) && NaShaderCapabilities.CanEdit(plan.TargetShader, target)) plan.Colors[target] = color; }
            bool TextureValue(string target, string source)
            {
                if (!NaShaderCapabilities.CanEdit(plan.TargetShader, target) || !s.Assigned(source)) return false;
                plan.Textures[target] = s.Textures[source]; return true;
            }
            void Channels(float ao, float roughness, float metallic, float emission, float detail, bool invert)
            {
                Float("_ORMChannelPreset", 3); Float("_AOChannel", ao); Float("_RoughnessChannel", roughness);
                Float("_MetallicChannel", metallic); Float("_EmissionMaskChannel", emission); Float("_DetailMaskChannel", detail);
                Float("_RoughnessInvert", invert ? 1 : 0);
            }
            void GlossScale(float scale)
            {
                if (Math.Abs(scale - 1) <= 0.0001f) return;
                plan.Review("Gloss scale differs from one: source 1 - A*scale cannot be reproduced by target (1 - A)*mult. Bake scaled roughness into the ORM texture.");
            }

            foreach (string property in new[] { "_BumpScale", "_OcclusionStrength", "_ExposureOcclusion", "_LightmapSpecular", "_LMSpecMaxSmoothness",
                "_Bakery", "_BakeryVertexLM", "_LTCGI", "_LTCGICoat", "_VRCLV", "_VRCLVSurfaceBias", "_Cutoff", "_CullMode", "_AlphaToMask" }) CopyFloat(property);
            if (!s.HasNumber("_AlphaToMask"))
            {
                if (s.HasNumber("_AlphaToMaskMode")) Float("_AlphaToMask", s.Number("_AlphaToMaskMode"));
                else if (s.HasNumber("_AtoCmode")) Float("_AlphaToMask", s.Number("_AtoCmode"));
            }
            CopyFloat("_NormalMapShadows");
            if (s.HasNumber("_BumpShadowHeightScale")) Float("_BumpShadowScale", s.Number("_BumpShadowHeightScale"));
            if (s.HasNumber("_BumpShadowHardness")) Float("_Hardness", Math.Max(0f, Math.Min(10f, s.Number("_BumpShadowHardness") / 10f)));
            if (s.Number("_NormalMapShadows") > .5f) plan.Review("Review normal-map shadow sharpness after migration; the shaders use different hardness ranges.");
            if (s.HasNumber("_specularAntiAliasingVariance")) Float("_SpecAAVariance", s.Number("_specularAntiAliasingVariance"));
            if (s.HasNumber("_specularAntiAliasingThreshold")) Float("_SpecAAThreshold", s.Number("_specularAntiAliasingThreshold"));
            if (s.HasNumber("_LightmapSpecularMaxSmoothness")) Float("_LMSpecMaxSmoothness", s.Number("_LightmapSpecularMaxSmoothness"));
            if (refraction)
            {
                Float("_Transmission", s.Number("_UseRefraction", 1) > .5f ? 1 : 0);
                if (s.HasNumber("_Transmission")) Float("_TransmissionWeight", s.Number("_Transmission"));
                if (s.HasNumber("_IOR")) Float("_SpecularIOR", Math.Max(1f, Math.Min(3f, s.Number("_IOR"))));
                if (s.HasNumber("_EmissionFluro")) Float("_EmissionEdgeFade", s.Number("_EmissionFluro"));
                Float("_ThinWalled", s.Number("_Refraction") == 1 ? 1 : 0);
                CopyFloat("_RefractionBlur");
                TextureValue("_ThicknessMap", "_ThicknessMap");
                plan.Review("Review thickness, absorption and refraction in Unity: the two shaders use different optics.");
            }
            if (mirror)
            {
                TextureValue("_ReflectionTex0", "_ReflectionTex0"); TextureValue("_ReflectionTex1", "_ReflectionTex1");
                CopyFloat("_MirrorStrength"); CopyFloat("_MirrorExposureOcclusion");
            }
            ColorValue("_BaseColor", "_Color");
            if (!plan.Colors.ContainsKey("_BaseColor")) plan.Colors["_BaseColor"] = new Color(1, 1, 1, 1);
            TextureValue("_BaseColorMap", "_MainTex");
            if (spec && s.Colors.ContainsKey("_SpecColor"))
            {
                ColorValue("_SpecularColor", "_SpecColor");
                plan.Review("Specular tint is retained; review highlight strength because Standard SpecColor and OpenPBR IOR/tint differ.");
            }
            Float("_NormalMap", TextureValue("_BumpMap", "_BumpMap") ? 1 : 0);
            if (TextureValue("_ParallaxMap", "_ParallaxMap"))
            {
                Float("_Parallax", 1); Float("_ParallaxHeight", s.Number("_Parallax", .02f));
                plan.Review("Review parallax height: Standard offset mapping and OpenPBR parallax occlusion mapping differ.");
            }
            foreach (string map in new[] { "_RNM0", "_RNM1", "_RNM2" }) TextureValue(map, map);
            bool detail = TextureValue("_DetailAlbedo", "_DetailAlbedoMap") || TextureValue("_DetailAlbedo", "_MainTexDetail");
            bool detailNormal = TextureValue("_DetailNormal", "_DetailNormalMap") || TextureValue("_DetailNormal", "_BumpMapDetail");
            if (detail || detailNormal)
            {
                if (!detail && plan.Textures.TryGetValue("_DetailNormal", out var nt))
                    plan.Textures["_DetailAlbedo"] = new NaTextureSnapshot(null, nt.Scale, nt.Offset);
                Float("_Detail", 1); Float("_DetailBlendMode", 0);
                Float("_DetailNormalScale", s.Number("_DetailNormalMapScale", s.Number("_BumpScaleDetail", 1)));
                if (s.Assigned("_DetailMask") || s.Assigned("_MOESMapDetail") || s.Number("_UVSec") != 0)
                    plan.Review("Detail mask, detail MOES, or secondary UV needs manual repacking/remapping.");
                if (plan.Textures.TryGetValue("_BaseColorMap", out var main) &&
                    (main.Scale.x != 1 || main.Scale.y != 1 || main.Offset.x != 0 || main.Offset.y != 0))
                    plan.Review("Review detail alignment: OpenPBR applies detail tiling after Base Color Map tiling.");
                if (extras) plan.Review("Review Filamented Extras detail blending and projection on the migrated shader.");
            }
            bool emissionMap = TextureValue("_EmissionMap", "_EmissionMap");
            ColorValue("_EmissionColor", "_EmissionColor");
            float emission = extras ? s.Number("_Emission", emissionMap ? s.Number("_EmissionMapPower", 1) : 0) :
                (s.Keywords.Contains("_EMISSION") ? 1 : 0);
            if (!extras)
            {
                // Write both zeroes when off; earlier shader assignments may have left saved OpenPBR values.
                Float("_Emission", emission); Float("_EmissionLuminance", emission);
            }
            else if (emission > 0 || emissionMap)
            {
                Float("_Emission", 1); Float("_EmissionLuminance", emission > 0 ? emission : s.Number("_EmissionMapPower", 1));
                plan.Review("Review Extras emission: the original can multiply by albedo or add a second emission source.");
            }

            Float("_BaseMetalness", spec ? 0 : s.Number("_Metallic", s.Number("_MetallicScale")));
            Float("_SpecularRoughness", rough ? s.Number("_Glossiness", .5f) : 1 - s.Number("_Glossiness", .5f));
            bool separateAo = s.Assigned("_OcclusionMap");
            if (TextureValue("_ORMMap", "_MOESMap"))
            {
                bool invert = s.Number("_SmoothnessMode") == 0;
                float scale = s.Number("_SmoothnessScale", 1);
                float ao = s.Number("_OcclusionSelect", 1), r = s.Number("_SmoothnessSelect", 3), m = s.Number("_MetallicSelect", 0), e = s.Number("_EmissionSelect", 2);
                Float("_OcclusionStrength", s.Number("_OcclusionScale", s.Number("_OcclusionStrength", 1)));
                Float("_BaseMetalness", s.Number("_MetallicScale", s.Number("_Metallic", 1)));
                if (invert && ao == 1 && r == 3 && m == 0 && e == 2) Float("_ORMChannelPreset", 1);
                else
                {
                    Channels(ao, r, m, e, 3, invert);
                    if (detail || detailNormal) plan.Review("Custom ORM needs a separate packed detail mask channel; review the default alpha channel.");
                }
                Float("_SpecularRoughness", invert ? 1 : scale);
                if (invert) GlossScale(scale);
                if (separateAo) plan.Review("The separate AO map cannot be combined with MOES automatically; review or repack its AO channel.");
            }
            else if (TextureValue("_ORMMap", "_MaskMap"))
            {
                Float("_ORMChannelPreset", 2); Float("_BaseMetalness", 1); Float("_SpecularRoughness", 1);
                GlossScale(s.Number("_GlossMapScale", 1));
                if (separateAo) plan.Review("Separate AO is not used alongside MaskMap; verify its G-channel AO or repack.");
            }
            else
            {
                if (extras && s.HasNumber("_SmoothnessScale"))
                {
                    float scale = s.Number("_SmoothnessScale");
                    Float("_SpecularRoughness", s.Number("_SmoothnessMode") == 0 ? 1 - scale : scale);
                    if (s.HasNumber("_OcclusionScale")) Float("_OcclusionStrength", s.Number("_OcclusionScale"));
                }
                bool metallicMap = TextureValue("_ORMMap", "_MetallicGlossMap");
                bool albedoAlpha = !rough && (s.Number("_SmoothnessTextureChannel") == 1 || s.Keywords.Contains("_SMOOTHNESS_TEXTURE_ALBEDO_CHANNEL_A"));
                bool roughnessMap = rough && s.Assigned("_SpecGlossMap");
                if (metallicMap)
                {
                    Channels(0, roughnessMap ? 0 : 3, 0, 3, 3, !rough);
                    Float("_BaseMetalness", 1); Float("_OcclusionStrength", 0);
                    if (!rough) { Float("_SpecularRoughness", 1); GlossScale(s.Number("_GlossMapScale", 1)); }
                    else if (!roughnessMap)
                        plan.Review("In the Roughness setup, MetallicGlossMap has no roughness channel. Repack roughness into ORM or supply a neutral roughness channel for the scalar.");
                    if (separateAo) plan.Review("MetallicGlossMap only defines R/A. AO is disabled until you repack: move source AO to ORM.R and metallic to a different channel, then update the Custom selectors.");
                    if (emission > 0 || detail || detailNormal) plan.Review("Custom ORM also reads its emission/detail masks. Repack neutral white masks or the original detail mask before approving the result.");
                }
                else if (separateAo) plan.Review("The separate AO texture is not assigned automatically. Pack AO into ORM.R with neutral roughness and metallic channels.");
                if (albedoAlpha)
                    plan.Review("Smoothness comes from albedo alpha, which Standard does not use for opacity in this mode. Repack it into ORM and restore the intended opacity.");
                if (roughnessMap)
                {
                    if (!metallicMap && !separateAo && emission <= 0 && !detail && !detailNormal && s.Number("_Metallic") == 0)
                    {
                        TextureValue("_ORMMap", "_SpecGlossMap"); Channels(0, 0, 0, 3, 3, false);
                        Float("_SpecularRoughness", 1); Float("_OcclusionStrength", 0);
                    }
                    else plan.Review("Repack the separate roughness texture together with the metallic/AO and mask channels.");
                }
            }
            foreach (var pair in plan.Textures)
            {
                if (pair.Key == "_BaseColorMap" || pair.Key == "_DetailAlbedo" || pair.Key == "_ReflectionTex0" || pair.Key == "_ReflectionTex1") continue;
                if (pair.Value.Scale.x != 1 || pair.Value.Scale.y != 1 || pair.Value.Offset.x != 0 || pair.Value.Offset.y != 0)
                    plan.Review(pair.Key + " scale/offset was saved, but OpenPBR samples it with shared UVs. Check the rendered alignment.");
            }
            if (extras && !(refraction || mirror) && !s.ShaderName.EndsWith("/Filamented Template", StringComparison.Ordinal) &&
                !s.ShaderName.EndsWith("/Filamented Selector", StringComparison.Ordinal))
                plan.Review("Review this specialized Filamented Extras variant for source-specific mapping or projection differences.");
            var sourceBlend = NaOpenPBRMaterialSync.GetBlendState(plan.BlendMode);
            if (s.Queue >= 0 && s.Queue != sourceBlend.Queue)
                plan.Review($"Render queue will be set to {sourceBlend.Queue}; source was {s.Queue}. Review ordering if the original queue was intentional.");
            return plan;
        }

        private static string Run(IEnumerable<Material> materials, bool apply, bool backupRequested)
        {
            var details = new List<string>();
            int undoGroup = Undo.GetCurrentGroup();
            if (apply) { Undo.IncrementCurrentGroup(); undoGroup = Undo.GetCurrentGroup(); Undo.SetCurrentGroupName("Migrate NaPBR materials"); }
            foreach (var mat in materials)
            {
                var snapshot = NaSourceMaterialSnapshot.Capture(mat);
                var plan = ComputeMigrationPlan(snapshot);
                string backupPath = null;
                string asset = AssetDatabase.GetAssetPath(mat);
                string caption = string.IsNullOrEmpty(asset) ? mat.name : $"{mat.name} ({asset})";
                if (plan.Status != NaMigrationStatus.UnsupportedPreserved && apply)
                {
                    var destination = Shader.Find(plan.TargetShader);
                    if (!destination) plan.Preserve("Target shader could not be found: " + plan.TargetShader);
                    else if (EditorUtility.IsPersistent(mat) && (!asset.StartsWith("Assets/", StringComparison.Ordinal) || !AssetDatabase.IsMainAsset(mat) || !AssetDatabase.IsOpenForEdit(asset)))
                        plan.Preserve("This asset is read-only, outside Assets, or imported as a sub-asset. Extract or duplicate it before migration.");
                    else if (backupRequested && !TryBackup(mat, out backupPath)) plan.Preserve("Backup could not be created; skipped migration.");
                    else Apply(mat, snapshot, plan, destination);
                }
                var status = plan.Status == NaMigrationStatus.UnsupportedPreserved ? "source kept" : apply ? "applied" : "preview";
                details.Add($"{caption} — {plan.Status} ({status}): {snapshot.ShaderName} → {plan.TargetShader}" +
                    (backupPath == null ? "" : "\n  Backup: " + backupPath) +
                    (plan.Notes.Count == 0 ? "" : "\n  • " + string.Join("\n  • ", plan.Notes)));
            }
            if (apply) { Undo.CollapseUndoOperations(undoGroup); AssetDatabase.SaveAssets(); }
            var result = string.Join("\n\n", details);
            if (apply && details.Count > 0) Debug.Log(result);
            return result;
        }

        private static bool TryBackup(Material mat, out string path)
        {
            const string folderName = "Na-OpenPBR Migration Backups";
            const string folder = "Assets/" + folderName;
            path = null;
            Material backupMaterial = null;
            try
            {
                if (!AssetDatabase.IsValidFolder(folder)) AssetDatabase.CreateFolder("Assets", folderName);
                if (!AssetDatabase.IsValidFolder(folder)) return false;
                var chars = Path.GetInvalidFileNameChars();
                string file = new string(mat.name.Select(c => chars.Contains(c) ? '_' : c).ToArray()).TrimEnd('.', ' ');
                string candidate = AssetDatabase.GenerateUniqueAssetPath(folder + "/" + (string.IsNullOrEmpty(file) ? "Material" : file) + ".mat");
                string source = AssetDatabase.GetAssetPath(mat);
                if (!EditorUtility.IsDirty(mat) && AssetDatabase.IsMainAsset(mat) && source.EndsWith(".mat", StringComparison.OrdinalIgnoreCase))
                {
                    if (!AssetDatabase.CopyAsset(source, candidate)) return false;
                }
                else
                {
                    backupMaterial = new Material(mat);
                    EditorUtility.CopySerialized(mat, backupMaterial);
                    backupMaterial.name = mat.name;
                    AssetDatabase.CreateAsset(backupMaterial, candidate);
                }
                if (AssetDatabase.LoadAssetAtPath<Material>(candidate) == null) return false;
                path = candidate; return true;
            }
            catch (Exception e)
            {
                if (backupMaterial && !EditorUtility.IsPersistent(backupMaterial)) DestroyImmediate(backupMaterial);
                Debug.LogWarning("NaPBR material backup failed: " + e.Message, mat);
                return false;
            }
        }

        private static void Apply(Material mat, NaSourceMaterialSnapshot snapshot, NaMigrationPlan plan, Shader shader)
        {
            Undo.RegisterCompleteObjectUndo(mat, "Migrate material");
            mat.shaderKeywords = Array.Empty<string>();
            mat.shader = shader;
            foreach (var f in plan.Floats) NaOpenPBRMaterialSync.Write(mat, f.Key, f.Value);
            foreach (var c in plan.Colors) NaOpenPBRMaterialSync.Write(mat, c.Key, c.Value);
            foreach (var t in plan.Textures)
            {
                if (!NaOpenPBRMaterialSync.Has(mat, t.Key)) continue;
                mat.SetTexture(t.Key, t.Value.Reference as Texture);
                mat.SetTextureScale(t.Key, t.Value.Scale); mat.SetTextureOffset(t.Key, t.Value.Offset);
            }
            mat.globalIlluminationFlags = snapshot.GIFlags;
            NaOpenPBRMaterialSync.ApplyBlendMode(mat, plan.BlendMode);
            if (plan.TargetShader == NaShaderCapabilities.Refraction)
                NaOpenPBRMaterialSync.SetGrabPass(mat, NaOpenPBRMaterialSync.Read(mat, NaOpenPBRMaterialSync.TransmissionProperty) > .5f);
            NaOpenPBRMaterialSync.SyncKeywords(mat);
            EditorUtility.SetDirty(mat);
            if (!EditorUtility.IsPersistent(mat))
            {
                for (int i = 0; i < UnityEngine.SceneManagement.SceneManager.sceneCount; i++)
                {
                    var scene = UnityEngine.SceneManagement.SceneManager.GetSceneAt(i);
                    if (scene.isLoaded) EditorSceneManager.MarkSceneDirty(scene);
                }
            }
        }
    }
}
