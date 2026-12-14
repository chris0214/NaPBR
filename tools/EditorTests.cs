using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using NaOpenPBR.Editor;
using UnityEngine;

internal static class EditorTests
{
    private static int assertions;
    private static void Check(bool condition, string description)
    {
        assertions++;
        if (!condition) throw new Exception(description);
    }
    private static void Near(float expected, float actual, string description) => Check(Math.Abs(expected - actual) <= .0001f, description + ": " + actual);
    private static readonly NaTextureSnapshot Map = new NaTextureSnapshot(new object(), new Vector2(1, 1), new Vector2(0, 0));

    public static int Main(string[] args)
    {
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
        try
        {
            if (args.Length > 0 && args[0] == "--contract") { Contract(); return 0; }
            Run("Presets and terrain subsets", Presets);
            Run("Migration plans", Migration);
            Run("Blend states", Blend);
            Run("Lighting package checks and keyword synchronization", Sync);
            Run("External package include header", ExternalHeader);
            Run("Variant stripping", Strip);
            Console.WriteLine($"C# suite: 6 groups, {assertions} assertions passed.");
            return 0;
        }
        catch (Exception e) { Console.Error.WriteLine(e); return 1; }
    }

    private static void Run(string name, Action test)
    {
        int before = assertions; test(); Console.WriteLine($"PASS {name}: {assertions - before}");
    }

    private static void ExternalHeader()
    {
        foreach (int vrclv in new[] { 0, 1 })
        foreach (int ltcgi in new[] { 0, 1 })
        {
            var expected = string.Join("\n", new[] {
                "#ifndef NA_OPENPBR_EXTERNAL_PACKAGES_INCLUDED", "#define NA_OPENPBR_EXTERNAL_PACKAGES_INCLUDED", "",
                "#ifndef NA_HAS_VRCLV_PACKAGE", $"#define NA_HAS_VRCLV_PACKAGE {vrclv}", "#endif", "",
                "#ifndef NA_HAS_LTCGI_PACKAGE", $"#define NA_HAS_LTCGI_PACKAGE {ltcgi}", "#endif", "", "#endif", ""
            });
            Check(NaOpenPBRExternalPackageSync.FormatExternalPackagesHeader(vrclv != 0, ltcgi != 0) == expected,
                $"External header for VRCLV={vrclv}, LTCGI={ltcgi}");
            var effective = NaLightingPackages.Check(_ => true).Effective(expected);
            Check(effective.HasLTCGI == (ltcgi != 0) && effective.HasVRCLV == (vrclv != 0), "Cache flags gate detected packages");
            Check(effective.OutOfSync == (vrclv == 0 || ltcgi == 0), "Cache mismatch warning");
            var absent = NaLightingPackages.Check(_ => false).Effective(expected);
            Check(!absent.HasVRCLV && !absent.HasLTCGI, "Stale cached includes cannot activate absent packages");
        }
    }

    private static void Contract()
    {
        foreach (var shader in NaShaderCapabilities.ShaderNames)
        {
            void Emit(string key, IEnumerable<string> values) => Console.WriteLine(shader + "\t" + key + "\t" + string.Join(" ", values.Distinct().OrderBy(x => x, StringComparer.Ordinal)));
            var props = NaShaderCapabilities.DeclaredProperties(shader).ToArray();
            Emit("properties", props);
            Emit("keywords", NaShaderCapabilities.DeclaredKeywords(shader));
            Emit("editable", props.Where(p => NaShaderCapabilities.CanEdit(shader, p)));
            var read = new HashSet<string>();
            var sync = NaOpenPBRMaterialSync.KeywordStates(shader, name => { read.Add(name); return 1; }, true, true, true);
            Emit("sync-property-reads", read); Emit("sync-keyword-writes", sync.Keys);
            var applied = NaOpenPBRPresets.All.Where(p => NaOpenPBRPresets.TargetShader(shader, p) == shader)
                .Concat(NaOpenPBRPresets.All.Where(p => p.Refraction && shader == NaShaderCapabilities.Refraction));
            Emit("preset-writes", applied.SelectMany(p => p.PropertyNames.Except(p.SkippedProperties(shader))));
        }
        foreach (var preset in NaOpenPBRPresets.All)
            foreach (var f in preset.Floats)
                Console.WriteLine("float\t" + (preset.Refraction ? NaShaderCapabilities.Refraction : NaShaderCapabilities.OpenPBR) + "\t" + f.Key + "\t" + f.Value.ToString("R"));
    }

    private static void Presets()
    {
        var presets = NaOpenPBRPresets.All;
        Check(presets.Count == 12 && presets.Select(x => x.Name).Distinct().Count() == 12, "12 distinct presets");
        foreach (var preset in presets)
        {
            string shader = preset.Refraction ? NaShaderCapabilities.Refraction : NaShaderCapabilities.OpenPBR;
            Check(!preset.SkippedProperties(shader).Any(), preset.Name + ": all parameters supported by intended shader");
            Check(preset.BlendMode == (preset.Refraction ? 3 : 0), preset.Name + ": blend mode");
            foreach (var c in preset.Colors.Values)
                foreach (float value in new[] { c.R, c.G, c.B }) Check(value >= 0 && value <= 1, preset.Name + ": finite linear reflectance");
            foreach (var pair in preset.Floats)
            {
                float max = 1, min = 0;
                switch (pair.Key)
                {
                    case "_AbbeNumber": min = 1; max = 100; break;
                    case "_TransmissionDepth": min = .0001f; max = 100; break;
                    case "_RefractionBlur": max = 64; break;
                    case "_SpecularIOR": case "_CoatIOR": case "_ThinFilmIOR": min = 1; max = 3; break;
                    case "_ThinFilmThickness": max = 2000; break;
                    case "_SubsurfaceScale": case "_SubsurfaceThicknessScale": max = 10; break;
                    case "_SubsurfaceScatterAnisotropy": min = -.8f; max = .9f; break;
                    case "_SubsurfacePower": min = .01f; max = 64; break;
                    case "_FuzzRoughness": min = .05f; break;
                }
                Check(pair.Value >= min && pair.Value <= max, preset.Name + ": " + pair.Key + " within physical/declared range");
            }
        }
        Near(1, presets[1].Floats["_BaseMetalness"], "Copper metallic");
        Near(1, presets[2].Floats["_BaseMetalness"], "Gold metallic");
        Near(0, presets[10].Floats["_VRCLVSurfaceBias"], "Skin bias");
        Near(2.4f, presets[10].Floats["_SubsurfaceScale"], "Skin mm");
        Near(.26f, presets[10].Radius.Value.G, "Skin G radius");
        Near(.13f, presets[10].Radius.Value.B, "Skin B radius");
        Near(.09f, presets[10].Floats["_FuzzWeight"], "Skin fuzz");
        Near(.18f, presets[10].Floats["_CoatWeight"], "Skin coat");
        Near(5.5f, presets[11].Floats["_SubsurfaceScale"], "Jade mm");
        Near(1, presets[11].Radius.Value.G, "Jade G radius");
        Near(.45f, presets[11].Floats["_CoatWeight"], "Jade coat");
        Near(.07f, presets[11].Floats["_CoatRoughness"], "Jade polish");
        Near(0, presets[5].Floats["_CoatWeight"], "Wet asphalt clears previous coat");
        Check(presets[10].SkippedProperties(NaShaderCapabilities.Terrain).Contains("_SubsurfaceRadius"), "Terrain skips radius");
        Check(presets[1].Colors["_BaseColor"].R > presets[1].Colors["_BaseColor"].G, "Copper optical sample");
        Check(presets[2].Colors["_BaseColor"].R > presets[2].Colors["_BaseColor"].B, "Gold optical sample");
        var car = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.OpenPBR, name => presets[3].Floats.TryGetValue(name, out float v) ? v : 0, true, true, true);
        Check(car["_OPENPBR_GLINT"] && car["_OPENPBR_COAT"], "Car paint uses Glint and Coat");
        var wet = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.OpenPBR, name => presets[5].Floats.TryGetValue(name, out float v) ? v : 0, true, true, true);
        Check(wet["_OPENPBR_WETNESS"], "Wet asphalt keyword");
        var terrain = NaShaderCapabilities.Terrain;
        Check(presets[3].SkippedProperties(terrain).Contains("_Glint") && !presets[3].SkippedProperties(terrain).Contains("_Coat"), "Terrain car paint keeps Coat, skips Glint");
        Check(presets[2].SkippedProperties(terrain).Contains("_Anisotropy"), "Terrain skips Anisotropy");
        Check(presets[6].SkippedProperties(terrain).Contains("_FuzzColor"), "Terrain skips Fuzz color");
        Check(presets[7].SkippedProperties(terrain).Contains("_ThinFilm"), "Terrain skips Thin Film");
        Check(presets[10].SkippedProperties(terrain).Contains("_SubsurfaceWeight"), "Terrain skips SSS");
        Check(presets[8].SkippedProperties(terrain).Contains("_Transmission"), "Terrain skips transmission");
        Check(NaOpenPBRPresets.TargetShader(terrain, presets[8]) == terrain, "Glass does not replace Terrain shader");
        Check(NaOpenPBRPresets.TargetShader(NaShaderCapabilities.OpenPBR, presets[8]) == NaShaderCapabilities.Refraction, "Glass selects Refraction from OpenPBR");
        Check(!NaOpenPBRPresets.SupportsPreset(terrain, presets[8]), "Glass preset skips Terrain before editing");
        Check(!NaOpenPBRPresets.SupportsPreset(NaShaderCapabilities.Mirror, presets[8]), "Glass preset skips Mirror before editing");
        Check(NaOpenPBRPresets.SupportsPreset(NaShaderCapabilities.OpenPBR, presets[8]), "Glass preset can switch OpenPBR to Refraction");
    }

    private static void Migration()
    {
        var s = new NaSourceMaterialSnapshot("Standard");
        s.Floats["_Glossiness"] = .82f;
        s.Floats["_Metallic"] = .65f;
        s.Floats["_Mode"] = 2;
        s.Colors["_Color"] = new Color(.1f, .2f, .3f, .4f);
        s.Textures["_MainTex"] = new NaTextureSnapshot(new object(), new Vector2(2, 3), new Vector2(.1f, .2f));
        var plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.DirectExact, "Standard scalar mapping");
        Check(plan.BlendMode == 2 && plan.TargetShader == NaShaderCapabilities.OpenPBR, "Standard Fade stays Fade");
        Near(.18f, plan.Floats["_SpecularRoughness"], "1 - gloss");
        Near(.65f, plan.Floats["_BaseMetalness"], "metallic");
        Near(.4f, plan.Colors["_BaseColor"].a, "albedo alpha retained");
        Near(3, plan.Textures["_BaseColorMap"].Scale.y, "albedo ST");
        Near(.1f, plan.Textures["_BaseColorMap"].Offset.x, "albedo offset");
        Check(ReferenceEquals(s.Textures["_MainTex"].Reference, plan.Textures["_BaseColorMap"].Reference), "original texture reference");
        s.Textures["_MetallicGlossMap"] = Map;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.DirectExact, "Standard R/A has direct mapping without separate AO, masks or gloss scaling");
        Near(0, plan.Floats["_OcclusionStrength"], "Undefined metallic G must not affect AO");
        s.Textures["_OcclusionMap"] = Map; s.Floats["_GlossMapScale"] = .55f; s.Floats["_Mode"] = 3;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.RequiresManualAdjust && plan.BlendMode == 3, "Standard AO/scale manual, premultiplied mode retained");
        Near(3, plan.Floats["_ORMChannelPreset"], "MetallicGlossMap must not masquerade as MaskMap");
        Near(0, plan.Floats["_MetallicChannel"], "Metallic R"); Near(3, plan.Floats["_RoughnessChannel"], "roughness from A");
        Near(1, plan.Floats["_RoughnessInvert"], "invert A smoothness"); Near(0, plan.Floats["_OcclusionStrength"], "independent AO safe default");
        Check(plan.Notes.Any(n => n.Contains("ORM.R")), "AO repacking reported");
        Check(plan.Notes.Any(n => n.Contains("1 - A*scale") && n.Contains("(1 - A)*mult")), "scale non-equivalence reported");
        s.Textures.Remove("_MetallicGlossMap");
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Notes.Any(n => n.Contains("separate AO texture")), "AO-only material reported too");
        s.Keywords.Add("_SMOOTHNESS_TEXTURE_ALBEDO_CHANNEL_A");
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(s).Notes.Any(n => n.Contains("opacity")), "Albedo alpha conflict");
        s = new NaSourceMaterialSnapshot("Standard (Specular setup)"); s.Textures["_SpecGlossMap"] = Map;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.UnsupportedPreserved, "RGB specular workflow is preserved");
        Check(plan.Notes.Any(n => n.Contains("RGB SpecGlossMap")), "RGB preservation reason");
        s.Textures.Clear(); s.Colors["_SpecColor"] = new Color(.1f, .2f, .3f, 1);
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.RequiresManualAdjust, "Specular color needs review");
        Near(.2f, plan.Colors["_SpecularColor"].g, "Specular color inherited");

        s = new NaSourceMaterialSnapshot("Silent/Filamented");
        s.Textures["_MOESMap"] = Map; s.Textures["_RNM0"] = Map;
        s.Floats["_Mode"] = 2; s.Integers["_Bakery"] = 3; s.Floats["_BakeryVertexLM"] = 1;
        s.Integers["_LTCGI"] = 1; s.Integers["_VRCLV"] = 1; s.Floats["_VRCLVSurfaceBias"] = .03f;
        s.Floats["_ExposureOcclusion"] = .8f; s.Floats["_LightmapSpecular"] = 1; s.Floats["_LightmapSpecularMaxSmoothness"] = .67f;
        s.Floats["_Cutoff"] = .42f; s.Integers["_CullMode"] = 0; s.Floats["_AlphaToMask"] = 1;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.DirectExact && plan.BlendMode == 2, "Filamented Standard Fade and MOES");
        Near(1, plan.Floats["_ORMChannelPreset"], "MOES layout"); Near(1, plan.Floats["_SpecularRoughness"], "MOES runtime does inversion");
        Near(3, plan.Floats["_Bakery"], "Bakery Int mode"); Near(1, plan.Floats["_BakeryVertexLM"], "Bakery vertex data");
        Near(1, plan.Floats["_LTCGI"], "LTCGI"); Near(1, plan.Floats["_VRCLV"], "VRCLV");
        Near(.03f, plan.Floats["_VRCLVSurfaceBias"], "surface bias"); Near(.8f, plan.Floats["_ExposureOcclusion"], "exposure");
        Near(.67f, plan.Floats["_LMSpecMaxSmoothness"], "lightmap property alias"); Near(1, plan.Floats["_LightmapSpecular"], "lightmap spec toggle");
        Near(.42f, plan.Floats["_Cutoff"], "cutoff"); Near(0, plan.Floats["_CullMode"], "cull"); Near(1, plan.Floats["_AlphaToMask"], "alpha to coverage");
        Check(plan.Textures.ContainsKey("_RNM0"), "Bakery map retained");
        s = new NaSourceMaterialSnapshot("Silent/Filamented (Roughness setup)");
        s.Floats["_Glossiness"] = .27f;
        Near(.27f, NaOpenPBRMigrator.ComputeMigrationPlan(s).Floats["_SpecularRoughness"], "Roughness setup scalar not inverted");
        s.Textures["_SpecGlossMap"] = Map;
        Near(0, NaOpenPBRMigrator.ComputeMigrationPlan(s).Floats["_RoughnessInvert"], "Roughness setup map is not inverted");
        s.Textures.Remove("_SpecGlossMap"); s.Textures["_MetallicGlossMap"] = Map;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.RequiresManualAdjust && plan.Notes.Any(n => n.Contains("no roughness channel")),
            "Roughness setup does not mistake metallic alpha for a valid roughness map");
        s = new NaSourceMaterialSnapshot("Silent/Filamented Extras/Filamented Template");
        s.Textures["_MOESMap"] = Map; s.Floats["_Mode"] = 2;
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(s).BlendMode == 3, "Extras 2 to premultiplied");
        s.Floats["_Mode"] = 3;
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(s).BlendMode == 2, "Extras 3 to Fade");
        s.Floats["_Mode"] = 4;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.UnsupportedPreserved && plan.Notes.Any(n => n.Contains("Additive")), "Extras 4 preserved");
        s = new NaSourceMaterialSnapshot("Silent/Filamented Extras/Filamented Refraction");
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.TargetShader == NaShaderCapabilities.Refraction && plan.Floats.ContainsKey("_Transmission"), "Refraction target and toggle");
        s = new NaSourceMaterialSnapshot("Silent/Filamented Extras/Filamented Template (VRC Mirror Reflection)");
        s.Textures["_ReflectionTex0"] = Map;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.TargetShader == NaShaderCapabilities.Mirror && plan.Textures.ContainsKey("_ReflectionTex0"), "Mirror target and reflection slot");
        s = new NaSourceMaterialSnapshot("Standard"); s.Textures["_MaskMap"] = Map;
        Near(2, NaOpenPBRMigrator.ComputeMigrationPlan(s).Floats["_ORMChannelPreset"], "True MaskMap layout");
        s = new NaSourceMaterialSnapshot("Standard", 2008);
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.RequiresManualAdjust && plan.Notes.Any(n => n.Contains("2008")),
            "Explicit target queue reports the source custom sort order");
        s = new NaSourceMaterialSnapshot("Standard");
        s.Textures["_MainTex"] = new NaTextureSnapshot(Map.Reference, new Vector2(2, 2), new Vector2(0, 0));
        s.Textures["_DetailNormalMap"] = Map;
        plan = NaOpenPBRMigrator.ComputeMigrationPlan(s);
        Check(plan.Status == NaMigrationStatus.RequiresManualAdjust && plan.Notes.Any(n => n.Contains("detail alignment")),
            "Independent detail tiling is not silently claimed exact");
        MigrationSourceRegressions();
    }

    private static void MigrationSourceRegressions()
    {
        foreach (string shader in new[] { "Standard", "Silent/Filamented" })
        {
            var source = new NaSourceMaterialSnapshot(shader);
            source.Colors["_EmissionColor"] = new Color(.8f, .3f, .1f, 1);
            source.Textures["_EmissionMap"] = Map;
            var plan = NaOpenPBRMigrator.ComputeMigrationPlan(source);
            Near(0, plan.Floats["_Emission"], shader + ": saved color without _EMISSION must not turn emission on");
            Near(0, plan.Floats["_EmissionLuminance"], shader + ": disabled emission luminance is cleared");
            Near(.8f, plan.Colors["_EmissionColor"].r, shader + ": disabled emission color remains available");
            Check(ReferenceEquals(Map.Reference, plan.Textures["_EmissionMap"].Reference), shader + ": disabled emission map remains available");
            source.Keywords.Add("_EMISSION");
            plan = NaOpenPBRMigrator.ComputeMigrationPlan(source);
            Near(1, plan.Floats["_Emission"], shader + ": enabled _EMISSION remains enabled");
            Near(1, plan.Floats["_EmissionLuminance"], shader + ": enabled emission luminance");
        }

        var filamented = new NaSourceMaterialSnapshot("Silent/Filamented");
        filamented.Floats["_Mode"] = 1;
        filamented.Integers["_AlphaToMaskMode"] = 1;
        filamented.Floats["_NormalMapShadows"] = 1;
        filamented.Floats["_BumpShadowHeightScale"] = .36f;
        filamented.Floats["_BumpShadowHardness"] = 75;
        filamented.Floats["_specularAntiAliasingVariance"] = .18f;
        filamented.Floats["_specularAntiAliasingThreshold"] = .31f;
        var shadow = NaOpenPBRMigrator.ComputeMigrationPlan(filamented);
        Near(1, shadow.Floats["_AlphaToMask"], "Filamented AlphaToMaskMode integer migrates to alpha-to-coverage");
        Near(1, shadow.Floats["_NormalMapShadows"], "Filamented normal-map shadow toggle");
        Near(.36f, shadow.Floats["_BumpShadowScale"], "Filamented shadow height");
        Near(7.5f, shadow.Floats["_Hardness"], "Filamented shadow hardness rescaled 100 to 10");
        Near(.18f, shadow.Floats["_SpecAAVariance"], "Filamented specular AA variance");
        Near(.31f, shadow.Floats["_SpecAAThreshold"], "Filamented specular AA threshold");
        Check(shadow.Status == NaMigrationStatus.RequiresManualAdjust && shadow.Notes.Any(n => n.Contains("shadow sharpness")),
            "Enabled normal-map shadows prompt a sharpness review");
        filamented.Floats["_BumpShadowHardness"] = 125;
        Near(10, NaOpenPBRMigrator.ComputeMigrationPlan(filamented).Floats["_Hardness"], "Shadow hardness clamps at the top");
        filamented.Floats["_BumpShadowHardness"] = -10;
        filamented.Floats["_NormalMapShadows"] = 0;
        shadow = NaOpenPBRMigrator.ComputeMigrationPlan(filamented);
        Near(0, shadow.Floats["_Hardness"], "Shadow hardness clamps at the bottom");
        Check(shadow.Status == NaMigrationStatus.DirectExact && !shadow.Notes.Any(n => n.Contains("shadow sharpness")),
            "Disabled normal-map shadows do not prompt a sharpness review");

        var template = new NaSourceMaterialSnapshot("Silent/Filamented Extras/Filamented Template");
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(template).BlendMode == 0, "Extras without mode or cutout remains Opaque");
        template.Floats["_AtoCmode"] = 1;
        var cutout = NaOpenPBRMigrator.ComputeMigrationPlan(template);
        Check(cutout.BlendMode == 1, "Extras _AtoCmode without explicit mode selects Cutout");
        Near(1, cutout.Floats["_AlphaToMask"], "Extras Cutout also preserves alpha-to-coverage");
        template.Floats["_AtoCmode"] = 0;
        template.Keywords.Add("_ALPHATEST_ON");
        cutout = NaOpenPBRMigrator.ComputeMigrationPlan(template);
        Check(cutout.BlendMode == 1, "Extras cutout keyword without explicit mode selects Cutout");
        Near(0, cutout.Floats["_AlphaToMask"], "Keyword-only Cutout does not invent alpha-to-coverage");
        template.Floats["_Mode"] = 2;
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(template).BlendMode == 3, "Explicit Extras _Mode overrides the cutout fallback");
        template.Floats.Remove("_Mode");
        template.Floats["_BlendMode"] = 3;
        Check(NaOpenPBRMigrator.ComputeMigrationPlan(template).BlendMode == 2, "Explicit Extras _BlendMode overrides the cutout fallback");

        var refraction = new NaSourceMaterialSnapshot("Silent/Filamented Extras/Filamented Refraction");
        refraction.Floats["_UseRefraction"] = 0;
        refraction.Floats["_Transmission"] = .73f;
        refraction.Floats["_IOR"] = 1.66f;
        refraction.Floats["_EmissionFluro"] = .21f;
        var optics = NaOpenPBRMigrator.ComputeMigrationPlan(refraction);
        Near(0, optics.Floats["_Transmission"], "Filamented's _UseRefraction controls the target toggle");
        Near(.73f, optics.Floats["_TransmissionWeight"], "Filamented _Transmission is the weight, even when disabled");
        Near(1.66f, optics.Floats["_SpecularIOR"], "Filamented IOR is retained");
        Near(.21f, optics.Floats["_EmissionEdgeFade"], "Filamented fluorescence setting maps to emission edge fade");
        refraction.Floats["_UseRefraction"] = 1;
        refraction.Floats["_Transmission"] = 0;
        refraction.Floats["_IOR"] = 4;
        optics = NaOpenPBRMigrator.ComputeMigrationPlan(refraction);
        Near(1, optics.Floats["_Transmission"], "Enabled refraction is independent of zero transmission weight");
        Near(0, optics.Floats["_TransmissionWeight"], "Zero transmission weight is retained");
        Near(3, optics.Floats["_SpecularIOR"], "Refraction IOR upper clamp");
        refraction.Floats["_IOR"] = .8f;
        Near(1, NaOpenPBRMigrator.ComputeMigrationPlan(refraction).Floats["_SpecularIOR"], "Refraction IOR lower clamp");
    }

    private static void Blend()
    {
        var rows = new[] { new[] { 1, 0, 1, 1, 2000 }, new[] { 1, 0, 1, 1, 2450 }, new[] { 5, 10, 5, 0, 3000 }, new[] { 1, 10, 1, 0, 3000 } };
        string[] types = { "Opaque", "TransparentCutout", "Transparent", "Transparent" };
        string[] fallbacks = { "Standard", "StandardCutout", "StandardFade", "StandardFade" };
        for (int mode = 0; mode < rows.Length; mode++)
        {
            var state = NaOpenPBRMaterialSync.GetBlendState(mode);
            Check(rows[mode].SequenceEqual(new[] { state.SrcBlend, state.DstBlend, state.SrcBlendAdd, state.ZWrite, state.Queue }), "blend factors, depth write and queue: " + mode);
            Check(state.RenderType == types[mode] && state.VRCFallback == fallbacks[mode], "blend tags: " + mode);
        }
        Check(NaOpenPBRMaterialSync.GetBlendState(-1).Queue == 2000, "invalid mode clamps to Opaque");
        var cutout = NaOpenPBRMaterialSync.GetAlphaToMask(1, 1);
        Check(cutout == 1 && NaOpenPBRMaterialSync.GetAlphaToMask(1, 0) == 0, "Cutout preserves the Alpha to Coverage choice");
        Check(NaOpenPBRMaterialSync.GetAlphaToMask(2, cutout) == 0, "Cutout to Fade clears _AlphaToMask");
        Check(NaOpenPBRMaterialSync.GetAlphaToMask(3, cutout) == 0, "Cutout to Glass clears _AlphaToMask");
    }

    private static void Sync()
    {
        var all = NaLightingPackages.Check(_ => true);
        Check(all.HasLTCGI && all.HasVRCLV, "all dependency files installed");
        var noStructs = NaLightingPackages.Check(p => p != NaLightingPackages.LtcgiStructs);
        Check(!noStructs.HasLTCGI && noStructs.HasVRCLV, "LTCGI structs file is necessary");
        Check(!NaLightingPackages.Check(p => p != NaLightingPackages.LtcgiHeader).HasLTCGI, "LTCGI primary header is necessary");
        Check(!NaLightingPackages.Check(p => p != NaLightingPackages.VrclvHeader).HasVRCLV, "VRCLV header is necessary");
        foreach (var name in new[] { "_BaseColorMap", "_ORMMap", "_NormalMap", "_ORMChannelPreset", "_AOChannel",
            "_RoughnessChannel", "_MetallicChannel", "_EmissionMaskChannel", "_DetailMaskChannel", "_RoughnessInvert" })
            Check(NaShaderCapabilities.TerrainUsesLayerInstead(name), "Replaced terrain input " + name);
        foreach (var name in new[] { "_BumpMap", "_NormalMapShadows", "_TerrainNormal0", "_TerrainORMH3", "_BumpScale" })
            Check(!NaShaderCapabilities.TerrainUsesLayerInstead(name), "Reachable terrain field " + name);
        foreach (bool lv in new[] { false, true })
        foreach (bool ltc in new[] { false, true })
        {
            var active = all.Effective(NaOpenPBRExternalPackageSync.FormatExternalPackagesHeader(lv, ltc));
            Check(active.IsAvailable("_VRCLV") == lv && active.IsAvailable("_VRCLVSurfaceBias") == lv, "Light Volumes search");
            Check(active.IsAvailable("_LTCGI") == ltc && active.IsAvailable("_LTCGICoat") == ltc, "LTCGI search");
            Check(active.IsAvailable("_Coat"), "Non-plugin field always available");
        }
        var terrainOff = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.Terrain, _ => 1, true, false, false);
        Check(!terrainOff["_LTCGI"] && !terrainOff["_VRCLV"], "missing package keywords disabled");
        foreach (var keyword in new[] { "_OPENPBR_ANISOTROPY", "_OPENPBR_THINFILM", "_OPENPBR_FUZZ", "_OPENPBR_SSS", "_OPENPBR_GLINT" })
            Check(!terrainOff.ContainsKey(keyword), "Terrain never touches " + keyword);
        for (int mode = 0; mode <= 4; mode++)
        {
            var sync = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.OpenPBR, p => p == "_Bakery" ? mode : 0, true, true, true);
            var bakery = new[] { "_BAKERY_SH", "_BAKERY_RNM", "_BAKERY_MONOSH", "_BAKERY_VERTEXLMDIR" };
            for (int i = 0; i < bakery.Length; i++) Check(sync[bakery[i]] == (i + 1 == mode), "mutually exclusive Bakery " + mode + "/" + i);
        }
        var grabOff = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.Refraction, _ => 1, false, true, true);
        Check(!grabOff["_OPENPBR_TRANSMISSION"] && !grabOff["_OPENPBR_THIN_WALLED"] && !grabOff["_OPENPBR_DISPERSION"], "disabled GrabPass blocks all transmission keywords");
        var grabOn = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.Refraction, _ => 1, true, true, true);
        Check(grabOn["_OPENPBR_TRANSMISSION"] && grabOn["_OPENPBR_THIN_WALLED"] && grabOn["_OPENPBR_DISPERSION"], "enabled GrabPass allows all transmission keywords");
        var orphans = NaOpenPBRMaterialSync.KeywordStates(NaShaderCapabilities.OpenPBR, p => p == "_CoatNormal" || p == "_DetailTriplanar" ? 1 : 0, true, true, true);
        Check(!orphans["_OPENPBR_COAT_NORMAL"] && !orphans["_DETAIL_TRIPLANAR"], "orphan keywords not emitted by sync");
    }

    private static void Strip()
    {
        var open = NaShaderCapabilities.OpenPBR; var refraction = NaShaderCapabilities.Refraction; var terrain = NaShaderCapabilities.Terrain;
        bool Has(string s, string p, bool l, bool v, params string[] k) => NaOpenPBRVariantStripper.ShouldStripVariant(new NaStripContext(s, p, new HashSet<string>(k), l, v));
        void Case(bool expected, string shader, string pass, params string[] keywords) => Check(Has(shader, pass, true, true, keywords) == expected, shader + "/" + pass + ": " + string.Join(",", keywords));
        Check(!Has("Other/Shader", "ShadowCaster", false, false, "_LTCGI", "_OPENPBR_EMISSION"), "other shaders untouched");
        Check(!Has("Na-OpenPBR/Unknown", "ShadowCaster", false, false, "_LTCGI"), "unknown shader passes through");
        var partial = NaLightingPackages.Check(p => p != NaLightingPackages.LtcgiStructs);
        Check(Has(open, "ForwardBase", partial.HasLTCGI, partial.HasVRCLV, "_LTCGI"), "LTCGI missing only structs strips variant");
        Check(Has(open, "ForwardBase", false, true, "_LTCGI"), "LTCGI missing package");
        Check(Has(open, "ForwardBase", true, false, "_VRCLV"), "VRCLV missing package");
        Case(false, open, "ForwardBase", "_LTCGI", "_VRCLV");
        Case(true, open, "ForwardBase", "_OPENPBR_COAT_NORMAL");
        Case(false, open, "ForwardBase", "_OPENPBR_COAT_NORMAL", "_OPENPBR_COAT");
        Case(false, open, "ForwardBase", "_OPENPBR_COAT_NORMAL", "_OPENPBR_WETNESS");
        Case(true, refraction, "ForwardBase", "_OPENPBR_THIN_WALLED");
        Case(true, refraction, "ForwardBase", "_OPENPBR_DISPERSION");
        Case(false, refraction, "ForwardBase", "_OPENPBR_TRANSMISSION", "_OPENPBR_THIN_WALLED", "_OPENPBR_DISPERSION");
        Case(true, open, "ForwardBase", "_DETAIL_TRIPLANAR");
        Case(false, open, "ForwardBase", "_DETAIL_TRIPLANAR", "_DETAIL_MAP");
        foreach (string keyword in new[] { "_BAKERY_SH", "_BAKERY_RNM", "_BAKERY_MONOSH", "_BAKERY_VERTEXLMDIR", "_LTCGI", "_VRCLV", "_LIGHTMAPSPECULAR" })
            foreach (string pass in new[] { "ForwardAdd", "ShadowCaster", "Meta" }) Case(true, terrain, pass, keyword);
        Case(true, open, "FORWARD_DELTA", "_OPENPBR_EMISSION");
        Case(false, open, "META", "_OPENPBR_EMISSION");
        Case(true, open, "ShadowCaster", "_OPENPBR_COAT");
        Case(false, open, "ShadowCaster", "_PARALLAXMAP");
        Case(false, refraction, "ShadowCaster", "_OPENPBR_TRANSMISSION", "_PARALLAXMAP");
        Case(false, open, "ShadowCaster", "SHADOWS_DEPTH");
        foreach (string pass in new[] { "ForwardAdd", "ShadowCaster", "Meta" })
        {
            Case(false, terrain, pass, "_BAKERY_VERTEXLM");
            Case(pass != "ForwardAdd", open, pass, "_BAKERY_VERTEXLM");
        }
        Case(false, terrain, "ShadowCaster", "_PARALLAXMAP", "_TERRAIN_BIPLANAR", "_TERRAIN_STOCHASTIC", "_BAKERY_VERTEXLM");
        Case(false, terrain, "ShadowCaster", "_TERRAIN_BIPLANAR");
        Case(false, terrain, "ShadowCaster", "_TERRAIN_STOCHASTIC");
        Case(false, refraction, "ForwardBase", NaShaderCapabilities.DeclaredKeywords(refraction)
            .Where(k => k != "EDITOR_VISUALIZATION" && k != "_BAKERY_RNM" && k != "_BAKERY_MONOSH" && k != "_BAKERY_VERTEXLMDIR").ToArray());
    }
}
