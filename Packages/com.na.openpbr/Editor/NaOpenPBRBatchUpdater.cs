using System;
using System.Collections.Generic;
using System.Linq;
using UnityEditor;
using UnityEngine;
using UnityEngine.SceneManagement;

namespace NaOpenPBR.Editor
{
    internal static class NaMaterialScope
    {
        internal static IEnumerable<Material> SceneMaterials()
        {
            var scene = SceneManager.GetActiveScene();
            if (!scene.IsValid() || !scene.isLoaded) return Enumerable.Empty<Material>();
            return scene.GetRootGameObjects().SelectMany(root => root.GetComponentsInChildren<Renderer>(true))
                .SelectMany(renderer => renderer.sharedMaterials)
                .Concat(scene.GetRootGameObjects().SelectMany(root => root.GetComponentsInChildren<UnityEngine.Terrain>(true))
                    .Select(terrain => terrain.materialTemplate)).Where(mat => mat).Distinct();
        }
    }

    public sealed class NaOpenPBRBatchUpdater : EditorWindow
    {
        private enum Scope { CurrentScene, SelectedProjectFolders }
        private sealed class Setting
        {
            public readonly string Label, Property;
            public readonly float Min, Max;
            public bool Enabled;
            public float Value;
            public Setting(string label, string property, float initial, float min, float max)
            { Label = label; Property = property; Value = initial; Min = min; Max = max; }
        }

        private static Setting[] CreateSettings() => new[] {
            new Setting("Bakery Mode", "_Bakery", 0, 0, 4),
            new Setting("Bakery Vertex Lightmap", "_BakeryVertexLM", 0, 0, 1),
            new Setting("LTCGI", "_LTCGI", 0, 0, 1),
            new Setting("LTCGI Coat", "_LTCGICoat", 0, 0, 1),
            new Setting("VRChat Light Volumes v3", "_VRCLV", 0, 0, 1),
            new Setting("Surface Bias", "_VRCLVSurfaceBias", .05f, 0, .5f),
            new Setting("Lightmap Specular", "_LightmapSpecular", 0, 0, 1),
            new Setting("Lightmap Specular Max Smoothness", "_LMSpecMaxSmoothness", .9f, 0, 1),
            new Setting("Exposure Occlusion", "_ExposureOcclusion", .2f, 0, 2)
        };
        private readonly Setting[] settings = CreateSettings();
        private Scope scope;
        private Material[] matches = Array.Empty<Material>();
        private int skipped;
        private Vector2 scroll;

        [MenuItem("Tools/NaPBR/Batch World Lighting Updater")]
        private static void Open() => GetWindow<NaOpenPBRBatchUpdater>("NaPBR World Lighting").Show();

        private void OnEnable()
        {
            EditorApplication.hierarchyChanged += Scan;
            EditorApplication.projectChanged += Scan;
            UnityEditor.SceneManagement.EditorSceneManager.activeSceneChangedInEditMode += SceneChanged;
            Undo.undoRedoPerformed += Scan;
            Scan();
        }

        private void OnDisable()
        {
            EditorApplication.hierarchyChanged -= Scan;
            EditorApplication.projectChanged -= Scan;
            UnityEditor.SceneManagement.EditorSceneManager.activeSceneChangedInEditMode -= SceneChanged;
            Undo.undoRedoPerformed -= Scan;
        }

        private void SceneChanged(Scene oldScene, Scene newScene) => Scan();
        private void OnSelectionChange() => Scan();
        private void OnFocus() => Scan();

        private void Scan()
        {
            IEnumerable<Material> pool;
            if (scope == Scope.CurrentScene) pool = NaMaterialScope.SceneMaterials();
            else
            {
                var folders = Selection.assetGUIDs.Select(AssetDatabase.GUIDToAssetPath)
                    .Where(path => path == "Assets" || (path.StartsWith("Assets/", StringComparison.Ordinal) && AssetDatabase.IsValidFolder(path))).Distinct().ToArray();
                pool = folders.Length == 0 ? Enumerable.Empty<Material>() : AssetDatabase.FindAssets("t:Material", folders)
                    .Select(AssetDatabase.GUIDToAssetPath).Distinct().SelectMany(AssetDatabase.LoadAllAssetsAtPath).OfType<Material>();
            }
            var found = NaOpenPBRMaterialSync.Targets(pool);
            matches = found.Where(CanEdit).OrderBy(mat => mat.name).ToArray();
            skipped = found.Length - matches.Length;
            Repaint();
        }

        private static bool CanEdit(Material mat)
        {
            if (!EditorUtility.IsPersistent(mat)) return true;
            string path = AssetDatabase.GetAssetPath(mat);
            return path.StartsWith("Assets/", StringComparison.Ordinal) && AssetDatabase.IsMainAsset(mat) && AssetDatabase.IsOpenForEdit(path);
        }

        private void OnGUI()
        {
            EditorGUI.BeginChangeCheck();
            scope = (Scope)EditorGUILayout.EnumPopup("Scan", scope);
            if (EditorGUI.EndChangeCheck()) Scan();
            EditorGUILayout.LabelField("Writable materials", matches.Length.ToString());
            if (skipped > 0) EditorGUILayout.HelpBox(skipped + " read-only or imported materials are excluded.", MessageType.Info);
            var packages = NaLightingPackages.Current();
            if (!packages.HasLTCGI || !packages.HasVRCLV) EditorGUILayout.HelpBox("Missing integration headers: " +
                (!packages.HasLTCGI ? "LTCGI (both headers required) " : "") + (!packages.HasVRCLV ? "VRChat Light Volumes v3" : "") +
                ". Sync leaves the corresponding keywords off.", MessageType.Warning);
            using (var view = new EditorGUILayout.ScrollViewScope(scroll))
            {
                scroll = view.scrollPosition;
                foreach (var setting in settings)
                {
                    using (new EditorGUILayout.HorizontalScope())
                    {
                        setting.Enabled = EditorGUILayout.Toggle(setting.Enabled, GUILayout.Width(20));
                        using (new EditorGUI.DisabledScope(!setting.Enabled))
                        {
                            if (setting.Property == "_Bakery")
                                setting.Value = EditorGUILayout.Popup(setting.Label, (int)setting.Value, new[] { "None", "SH", "RNM", "MonoSH", "Direction" });
                            else if (setting.Property == "_VRCLVSurfaceBias" || setting.Property == "_LMSpecMaxSmoothness" || setting.Property == "_ExposureOcclusion")
                                setting.Value = EditorGUILayout.Slider(setting.Label, setting.Value, setting.Min, setting.Max);
                            else setting.Value = EditorGUILayout.Toggle(setting.Label, setting.Value > .5f) ? 1 : 0;
                        }
                    }
                    if (setting.Property == "_VRCLVSurfaceBias") using (new EditorGUILayout.HorizontalScope())
                    {
                        if (GUILayout.Button("World (0.05)")) { setting.Enabled = true; setting.Value = .05f; }
                        if (GUILayout.Button("Avatar (0.0)")) { setting.Enabled = true; setting.Value = 0; }
                    }
                }
            }
            if (GUILayout.Button("Refresh matches")) Scan();
            using (new EditorGUI.DisabledScope(matches.Length == 0 || !settings.Any(s => s.Enabled)))
                if (GUILayout.Button("Apply checked fields")) Apply(false);
            using (new EditorGUI.DisabledScope(matches.Length == 0))
                if (GUILayout.Button("Sync Keywords & Blend States")) Apply(true);
        }

        private void Apply(bool statesOnly)
        {
            Scan();
            NaOpenPBRMaterialSync.Edit(matches, statesOnly ? "Sync NaPBR states" : "Update NaPBR world lighting", mat => {
                if (statesOnly) NaOpenPBRMaterialSync.ApplyBlendMode(mat, (int)NaOpenPBRMaterialSync.Read(mat, NaOpenPBRMaterialSync.BlendProperty));
                else foreach (var option in settings) if (option.Enabled) NaOpenPBRMaterialSync.Write(mat, option.Property, option.Value);
            });
            var scene = SceneManager.GetActiveScene();
            if (scope == Scope.CurrentScene && matches.Any(mat => !EditorUtility.IsPersistent(mat)) && scene.IsValid())
                UnityEditor.SceneManagement.EditorSceneManager.MarkSceneDirty(scene);
            AssetDatabase.SaveAssets();
        }
    }
}
