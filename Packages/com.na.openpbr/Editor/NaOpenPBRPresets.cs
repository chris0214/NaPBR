using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using UnityEditor;
using UnityEngine;

namespace NaOpenPBR.Editor
{
    public readonly struct NaRgb
    {
        public readonly float R, G, B;
        public NaRgb(float r, float g, float b) { R = r; G = g; B = b; }
        internal Color ForMaterial() => new Color(R, G, B, 1).gamma;
    }

    public sealed class NaOpenPBRPresetData
    {
        public string Name { get; }
        public int BlendMode { get; }
        public bool Refraction { get; }
        public IReadOnlyDictionary<string, float> Floats { get; }
        public IReadOnlyDictionary<string, NaRgb> Colors { get; }
        public NaRgb? Radius { get; }

        internal NaOpenPBRPresetData(string name, int blendMode, bool refraction,
            Dictionary<string, float> floats, Dictionary<string, NaRgb> colors, NaRgb? radius)
        {
            Name = name; BlendMode = blendMode; Refraction = refraction;
            Floats = new ReadOnlyDictionary<string, float>(floats);
            Colors = new ReadOnlyDictionary<string, NaRgb>(colors);
            Radius = radius;
        }

        public IEnumerable<string> SkippedProperties(string shader) =>
            PropertyNames.Where(p => !NaShaderCapabilities.CanEdit(shader, p));
        public IEnumerable<string> PropertyNames => Floats.Keys.Concat(Colors.Keys)
            .Concat(Radius.HasValue ? new[] { "_SubsurfaceRadius" } : Array.Empty<string>());
    }

    public static class NaOpenPBRPresets
    {
        private static readonly string[] Layers = { "_Coat", "_ThinFilm", "_Fuzz", "_Subsurface", "_Glint", "_Wetness",
            "_Anisotropy", "_Transmission", "_Dispersion", "_ThinWalled", "_CoatNormal", "_Emission" };
        private static readonly NaRgb White = new NaRgb(1, 1, 1);
        // Rounded Johnson & Christy (1972, doi:10.1103/PhysRevB.6.4370) n,k samples near 650/550/450 nm.
        // Three monochromatic samples are an RGB approximation, not a full spectral fit.
        private static readonly (NaRgb F0, NaRgb Tint) Copper = Conductor(new NaRgb(0.24f, 1.01f, 1.24f), new NaRgb(3.63f, 2.58f, 2.39f));
        private static readonly (NaRgb F0, NaRgb Tint) Gold = Conductor(new NaRgb(0.16f, 0.43f, 1.38f), new NaRgb(3.60f, 2.46f, 1.91f));

        public static IReadOnlyList<NaOpenPBRPresetData> All { get; } = Array.AsReadOnly(new[] {
            Make("Matte Plaster (EON Diffuse)", new NaRgb(.78f,.75f,.69f), .78f, 1.52f, 0,
                ("_BaseDiffuseRoughness", .62f)),
            Make("Physical Copper (F82-Tint)", Copper.F0, .23f, 1.5f, 1, Copper.Tint),
            Make("Brushed Gold (Anisotropic F82)", Gold.F0, .28f, 1.5f, 1, Gold.Tint,
                ("_Anisotropy", 1), ("_SpecularAnisotropy", .72f), ("_AnisotropyRotation", .25f)),
            Make("Metallic Car Paint (Glint + Coat)", new NaRgb(.39f,.021f,.013f), .28f, 1.5f, .70f,
                ("_Glint", 1), ("_GlintWeight", .23f), ("_GlintRoughness", .19f), ("_GlintDensity", .55f),
                ("_Coat", 1), ("_CoatWeight", 1), ("_CoatIOR", 1.49f), ("_CoatRoughness", .095f), ("_CoatDarkening", 1)),
            Make("Lacquered Walnut Wood (Coat Darkening)", new NaRgb(.22f,.092f,.034f), .47f, 1.47f, 0,
                ("_BaseDiffuseRoughness", .26f), ("_Coat", 1), ("_CoatWeight", .92f), ("_CoatIOR", 1.49f), ("_CoatRoughness", .19f), ("_CoatDarkening", 1)),
            Make("Wet Asphalt (Physical Wetness)", new NaRgb(.071f,.066f,.06f), .83f, 1.52f, 0,
                ("_BaseDiffuseRoughness", .65f), ("_Wetness", 1), ("_WetnessAmount", .84f), ("_Porosity", .64f),
                ("_WetnessRainSlope", .55f), ("_WetnessEdgeWidth", .12f)),
            Make("Crimson Velvet (Zeltner LTC Fuzz)", new NaRgb(.23f,.009f,.017f), .69f, 1.54f, 0,
                new[] { ("_FuzzColor", new NaRgb(.56f,.043f,.062f)) },
                ("_Fuzz", 1), ("_FuzzWeight", .91f), ("_FuzzRoughness", .47f), ("_BaseDiffuseRoughness", .45f)),
            Make("Iridescent Soap / Oil (Thin-Film)", new NaRgb(.12f,.13f,.14f), .14f, 1.33f, 0,
                ("_ThinFilm", 1), ("_ThinFilmWeight", 1), ("_ThinFilmThickness", 395), ("_ThinFilmIOR", 1.34f)),
            // SCHOTT N-BK7 and N-SF11 catalogue d-line IOR / Abbe numbers.
            Glass("Clear Glass (Premultiplied / Refraction)", 1.51680f, 64.17f, false, new NaRgb(.99f, .997f, .996f)),
            Glass("Dispersive Crystal (Abbe Dispersion)", 1.78472f, 25.68f, true, new NaRgb(.994f,.991f,.978f)),
            Build("Avatar Skin (EON + SSS + Fuzz, Bias=0)", new NaRgb(.52f,.28f,.19f), .46f, 1.39f, 0, White, false,
                new[] { ("_SubsurfaceColor", new NaRgb(.92f,.26f,.15f)), ("_FuzzColor", new NaRgb(.84f,.64f,.50f)) },
                new[] { ("_BaseDiffuseRoughness", .28f), ("_Subsurface", 1f), ("_SubsurfaceWeight", .34f), ("_SubsurfaceScale", 2.4f),
                    ("_SubsurfaceThicknessScale", 2.2f), ("_SubsurfaceScatterAnisotropy", .55f), ("_SubsurfaceNormalBlur", .60f),
                    ("_SubsurfaceDistortion", .25f), ("_SubsurfacePower", 4f), ("_Coat", 1f), ("_CoatWeight", .18f),
                    ("_CoatRoughness", .18f), ("_CoatIOR", 1.38f), ("_CoatDarkening", .25f),
                    ("_Fuzz", 1f), ("_FuzzWeight", .09f), ("_FuzzRoughness", .65f), ("_VRCLVSurfaceBias", 0f) },
                new NaRgb(1,.26f,.13f)),
            Build("Translucent Jade (Subsurface)", new NaRgb(.035f,.16f,.085f), .26f, 1.66f, 0, White, false,
                new[] { ("_SubsurfaceColor", new NaRgb(.14f,.58f,.24f)) },
                new[] { ("_Subsurface", 1f), ("_SubsurfaceWeight", .76f), ("_SubsurfaceScale", 5.5f),
                    ("_SubsurfaceThicknessScale", 3.2f), ("_SubsurfaceScatterAnisotropy", .65f), ("_SubsurfaceNormalBlur", .45f),
                    ("_SubsurfaceDistortion", .31f), ("_SubsurfacePower", 3.4f), ("_Coat", 1f), ("_CoatWeight", .45f),
                    ("_CoatRoughness", .07f), ("_CoatIOR", 1.66f), ("_CoatDarkening", .85f) }, new NaRgb(.2f,1,.45f))
        });

        private static NaOpenPBRPresetData Make(string name, NaRgb color, float roughness, float ior, float metal,
            params (string Key, float Value)[] values) => Make(name, color, roughness, ior, metal, White, values);

        private static NaOpenPBRPresetData Make(string name, NaRgb color, float roughness, float ior, float metal,
            NaRgb tint, params (string Key, float Value)[] values) => Build(name, color, roughness, ior, metal, tint, false,
                Array.Empty<(string, NaRgb)>(), values);

        private static NaOpenPBRPresetData Make(string name, NaRgb color, float roughness, float ior, float metal,
            (string, NaRgb)[] colors, params (string Key, float Value)[] values) => Build(name, color, roughness, ior, metal, White, false, colors, values);

        private static NaOpenPBRPresetData Glass(string name, float ior, float abbe, bool dispersion, NaRgb color) =>
            Build(name, White, dispersion ? .045f : .025f, ior, 0, White, true, new[] { ("_TransmissionColor", color) },
                new[] { ("_Transmission", 1f), ("_TransmissionWeight", 1f), ("_TransmissionDepth", .10f), ("_RefractionThickness", .10f), ("_TransmissionShadowMode", 1f), ("_AbbeNumber", abbe),
                    ("_Dispersion", dispersion ? 1f : 0f), ("_TransmissionDispersion", dispersion ? 1f : 0f), ("_RefractionBlur", dispersion ? 2f : 0f) });

        private static NaOpenPBRPresetData Build(string name, NaRgb color, float roughness, float ior, float metal, NaRgb tint,
            bool refraction, (string Key, NaRgb Value)[] colors, (string Key, float Value)[] values, NaRgb? radius = null)
        {
            var floats = new Dictionary<string, float> { { "_BaseWeight", 1 }, { "_BaseMetalness", metal },
                { "_BaseDiffuseRoughness", 0 }, { "_SpecularWeight", 1 }, { "_SpecularRoughness", roughness }, { "_SpecularIOR", ior } };
            floats["_CoatWeight"] = 0;
            floats["_CoatRoughness"] = 0;
            floats["_CoatAnisotropy"] = 0;
            floats["_CoatIOR"] = 1.5f;
            floats["_CoatDarkening"] = 1;
            var rgb = new Dictionary<string, NaRgb> { { "_BaseColor", color }, { "_SpecularColor", tint }, { "_CoatColor", White } };
            foreach (var pair in values) floats[pair.Key] = pair.Value;
            foreach (var pair in colors) rgb[pair.Key] = pair.Value;
            return new NaOpenPBRPresetData(name, refraction ? 3 : 0, refraction, floats, rgb, radius);
        }

        private static (NaRgb, NaRgb) Conductor(NaRgb n, NaRgb k)
        {
            float Fresnel(float eta, float extinction, double cosine)
            {
                double c2 = cosine * cosine, s2 = 1 - c2;
                double t0 = eta * eta - extinction * extinction - s2;
                double ab = Math.Sqrt(t0 * t0 + 4 * eta * eta * extinction * extinction);
                double a = Math.Sqrt(.5 * (ab + t0));
                double rs = (ab + c2 - 2 * cosine * a) / (ab + c2 + 2 * cosine * a);
                double rp = rs * (c2 * ab + s2 * s2 - 2 * cosine * a * s2) / (c2 * ab + s2 * s2 + 2 * cosine * a * s2);
                return (float)((rs + rp) * .5);
            }
            float Tint(float eta, float extinction, float f0) => (float)Math.Min(1,
                Fresnel(eta, extinction, 1.0 / 7.0) / (f0 + (1 - f0) * Math.Pow(6.0 / 7.0, 5)));
            var f = new NaRgb(Fresnel(n.R, k.R, 1), Fresnel(n.G, k.G, 1), Fresnel(n.B, k.B, 1));
            return (f, new NaRgb(Tint(n.R, k.R, f.R), Tint(n.G, k.G, f.G), Tint(n.B, k.B, f.B)));
        }

        public static string TargetShader(string current, NaOpenPBRPresetData preset) =>
            current == NaShaderCapabilities.OpenPBR && preset.Refraction ? NaShaderCapabilities.Refraction : current;

        public static bool SupportsPreset(string current, NaOpenPBRPresetData preset) =>
            !preset.Refraction || NaShaderCapabilities.CanEdit(TargetShader(current, preset), NaOpenPBRMaterialSync.TransmissionProperty);

        public static void Apply(IEnumerable<Material> materials, int index)
        {
            if (index < 0 || index >= All.Count) throw new ArgumentOutOfRangeException(nameof(index));
            var preset = All[index];
            var targets = NaOpenPBRMaterialSync.Targets(materials).Where(mat => {
                if (SupportsPreset(mat.shader.name, preset)) return true;
                Debug.LogWarning(mat.name + ": skipped " + preset.Name + "; this shader does not support refraction.", mat);
                return false;
            }).ToArray();
            NaOpenPBRMaterialSync.Edit(targets, "Apply " + preset.Name, mat => {
                string desired = TargetShader(mat.shader.name, preset);
                if (desired != mat.shader.name)
                {
                    var shader = Shader.Find(desired);
                    if (!shader) { Debug.LogError("Preset skipped: shader not found: " + desired, mat); return; }
                    mat.shader = shader;
                }
                foreach (string layer in Layers) NaOpenPBRMaterialSync.Write(mat, layer, 0);
                foreach (var option in preset.Floats) NaOpenPBRMaterialSync.Write(mat, option.Key, option.Value);
                foreach (var option in preset.Colors) NaOpenPBRMaterialSync.Write(mat, option.Key, option.Value.ForMaterial());
                if (preset.Radius is NaRgb radius && NaOpenPBRMaterialSync.Has(mat, "_SubsurfaceRadius"))
                    mat.SetVector("_SubsurfaceRadius", new Vector4(radius.R, radius.G, radius.B, 0));
                NaOpenPBRMaterialSync.ApplyBlendMode(mat, preset.BlendMode);
                if (mat.shader.name == NaShaderCapabilities.Refraction) NaOpenPBRMaterialSync.SetGrabPass(mat, preset.Refraction);
                var skipped = preset.SkippedProperties(mat.shader.name).ToArray();
                if (skipped.Length != 0) Debug.LogWarning(mat.name + ": applied the supported preset settings; skipped " + string.Join(", ", skipped), mat);
            });
        }
    }
}
