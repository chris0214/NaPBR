using System;
using UnityEngine;
using UnityEditor;
using NaOpenPBR.Editor;

public static class NaPBRSmoke
{
    public static void Run()
    {
        if (!Application.isBatchMode) throw new InvalidOperationException("Batch only");
        int frames = 0;
        void Check()
        {
            if (++frames < 30 || EditorApplication.isUpdating || EditorApplication.isCompiling) return;
            EditorApplication.update -= Check;
            try
            {
                Debug.Log("NAPBR color space="+QualitySettings.activeColorSpace);
                if (QualitySettings.activeColorSpace != ColorSpace.Linear)
                    throw new Exception("Switch the test project to Linear before importing NaPBR.");
                var packages = NaLightingPackages.Current(true);
                Debug.Log($"NAPBR Light Volumes={packages.HasVRCLV} LTCGI={packages.HasLTCGI} pending={packages.OutOfSync}");
                if (packages.OutOfSync) throw new Exception("Optional packages not synchronized");
                foreach (string name in NaShaderCapabilities.ShaderNames)
                {
                    Shader shader = Shader.Find(name);
                    if (!shader) throw new Exception("Missing "+name);
                    Debug.Log($"NAPBR {name} supported={shader.isSupported} path={AssetDatabase.GetAssetPath(shader)}");
                    if (!shader.isSupported) throw new Exception("Unsupported "+name);
                    var mat = new Material(shader);
                    try
                    {
                        foreach (string key in NaShaderCapabilities.DeclaredProperties(name))
                            if (!mat.HasProperty(key)) throw new Exception(name+" missing "+key);
                        mat.SetFloat("_VRCLV", 1);
                        mat.SetFloat("_LTCGI", 1);
                        NaOpenPBRMaterialSync.SyncKeywords(mat);
                        if (mat.IsKeywordEnabled("_VRCLV") != packages.HasVRCLV ||
                            mat.IsKeywordEnabled("_LTCGI") != packages.HasLTCGI) throw new Exception("Keyword mismatch "+name);
                        int pass = mat.FindPass("FORWARD");
                        bool bound = pass >= 0 && mat.SetPass(pass);
                        Debug.Log($"NAPBR pass={pass} bound={bound} error={ShaderUtil.ShaderHasError(shader)}");
                        foreach (var msg in ShaderUtil.GetShaderMessages(shader))
                            Debug.Log("NAPBR "+msg.severity+" "+msg.message+" at "+msg.file+" "+msg.line);
                        if (!bound || ShaderUtil.ShaderHasError(shader)) throw new Exception("Forward pass "+name);
                        Debug.Log("NAPBR OK "+name);
                    }
                    finally { UnityEngine.Object.DestroyImmediate(mat); }
                }
                EditorApplication.Exit(0);
            }
            catch(Exception ex) { Debug.LogException(ex); EditorApplication.Exit(1); }
        }
        EditorApplication.update += Check;
    }
}
