using System;
using System.Collections.Generic;
using System.Linq;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;
using UnityEditor.Rendering;
using UnityEngine;
using UnityEngine.Rendering;

namespace NaOpenPBR.Editor
{
    public readonly struct NaStripContext
    {
        public readonly string ShaderName, PassName;
        public readonly ISet<string> Keywords;
        public readonly bool HasLTCGI, HasVRCLV;
        public NaStripContext(string shaderName, string passName, ISet<string> keywords, bool hasLtcgi, bool hasVrclv)
        { ShaderName = shaderName; PassName = passName; Keywords = keywords; HasLTCGI = hasLtcgi; HasVRCLV = hasVrclv; }
    }

    public sealed class NaOpenPBRVariantStripper : IPreprocessShaders, IPreprocessBuildWithReport, IPostprocessBuildWithReport
    {
        private const string Menu = "Tools/NaPBR/Enable Build Variant Stripper";
        private const string Preference = "NaOpenPBR.BuildVariantStripper.Enabled";
        private static long kept, stripped;
        private static long batchKept, batchStripped;
        private static bool batchLogScheduled;
        private static NaLightingPackages packages;
        private static bool building;
        public int callbackOrder => 100;
        private static bool Enabled => EditorPrefs.GetBool(Preference, true);

        [MenuItem(Menu)] private static void Toggle() => EditorPrefs.SetBool(Preference, !Enabled);
        [MenuItem(Menu, true)] private static bool ValidateToggle() { UnityEditor.Menu.SetChecked(Menu, Enabled); return true; }

        public static bool ShouldStripVariant(NaStripContext ctx)
        {
            if (!NaShaderCapabilities.ShaderNames.Contains(ctx.ShaderName) || ctx.Keywords == null) return false;
            bool Has(string key) => NaShaderCapabilities.HasKeyword(ctx.ShaderName, key) && ctx.Keywords.Contains(key);
            if ((!ctx.HasLTCGI && Has("_LTCGI")) || (!ctx.HasVRCLV && Has("_VRCLV"))) return true;
            if (Has("_OPENPBR_COAT_NORMAL") && !Has("_OPENPBR_COAT") && !Has("_OPENPBR_WETNESS")) return true;
            if (ctx.ShaderName == NaShaderCapabilities.Refraction && (Has("_OPENPBR_THIN_WALLED") || Has("_OPENPBR_DISPERSION")) && !Has("_OPENPBR_TRANSMISSION")) return true;
            if (Has("_DETAIL_TRIPLANAR") && !Has("_DETAIL_MAP")) return true;
            bool terrain = ctx.ShaderName == NaShaderCapabilities.Terrain;
            bool forwardAdd = ctx.PassName == "ForwardAdd" || ctx.PassName == "FORWARD_DELTA";
            bool meta = ctx.PassName == "Meta" || ctx.PassName == "META";
            bool shadow = ctx.PassName == "ShadowCaster";
            if (!forwardAdd && !meta && !shadow) return false;
            if (NaOpenPBRMaterialSync.BakeryKeywords.Any(Has) || Has("_LTCGI") || Has("_VRCLV") || Has("_LIGHTMAPSPECULAR")) return true;
            if (!terrain && (meta || shadow) && Has("_BAKERY_VERTEXLM")) return true;
            if (forwardAdd && Has("_OPENPBR_EMISSION")) return true;
            if (!shadow) return false;
            // Global shadow/instancing keywords are intentionally not in this set.
            return ctx.Keywords.Any(key => NaShaderCapabilities.HasKeyword(ctx.ShaderName, key) && key != "_PARALLAXMAP" &&
                !(ctx.ShaderName == NaShaderCapabilities.Refraction && key == "_OPENPBR_TRANSMISSION") &&
                !(terrain && (key == "_BAKERY_VERTEXLM" || key == "_TERRAIN_BIPLANAR" || key == "_TERRAIN_STOCHASTIC")));
        }

        public void OnPreprocessBuild(BuildReport report)
        {
            kept = 0; stripped = 0; building = true;
            packages = NaLightingPackages.Current(true);
        }

        public void OnPostprocessBuild(BuildReport report)
        {
            Debug.Log($"NaPBR build variants ({(Enabled ? "stripper enabled" : "stripper disabled")}): kept {kept:N0}, stripped {stripped:N0}.");
            building = false;
        }

        public void OnProcessShader(Shader shader, ShaderSnippetData snippet, IList<ShaderCompilerData> data)
        {
            if (!NaShaderCapabilities.ShaderNames.Contains(shader.name)) return;
            int before = data.Count;
            if (Enabled)
            {
                var current = building ? packages : NaLightingPackages.Current();
                string pass = PassName(snippet);
                var space = shader.keywordSpace;
                var local = NaShaderCapabilities.DeclaredKeywords(shader.name).Select(space.FindKeyword).Where(k => k.isValid).ToArray();
                var enabled = new HashSet<string>(StringComparer.Ordinal);
                for (int i = data.Count - 1; i >= 0; --i)
                {
                    enabled.Clear();
                    var set = data[i].shaderKeywordSet;
                    foreach (var key in local) if (set.IsEnabled(key)) enabled.Add(key.name);
                    if (ShouldStripVariant(new NaStripContext(shader.name, pass, enabled, current.HasLTCGI, current.HasVRCLV))) data.RemoveAt(i);
                }
            }
            if (building && BuildPipeline.isBuildingPlayer) { kept += data.Count; stripped += before - data.Count; }
            else
            {
                // AssetBundle builds can invoke shader callbacks without a player BuildReport.
                batchKept += data.Count; batchStripped += before - data.Count;
                if (!batchLogScheduled)
                {
                    batchLogScheduled = true;
                    EditorApplication.delayCall += LogCompilationBatch;
                }
            }
        }

        private static void LogCompilationBatch()
        {
            Debug.Log($"NaPBR shader compilation batch: kept {batchKept:N0}, stripped {batchStripped:N0}.");
            batchKept = 0; batchStripped = 0; batchLogScheduled = false;
        }

        private static string PassName(ShaderSnippetData snippet)
        {
            switch (snippet.passType)
            {
                case PassType.ForwardAdd: return "ForwardAdd";
                case PassType.ShadowCaster: return "ShadowCaster";
                case PassType.Meta: return "Meta";
                default: return snippet.passName;
            }
        }
    }
}
