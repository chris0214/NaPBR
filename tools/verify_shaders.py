"""Audit and compile the shipped ShaderLab programs, then run WARP.

Requires Windows, SDK FXC, Unity 2022.3.22f1 CGIncludes, and MinGW C++.
Pinned vendor includes are fetched transiently, or supplied via --vendor-headers.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import sys
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from uuid import NAMESPACE_URL, uuid5

sys.dont_write_bytecode = True
from verify_lighting import fetch_real_headers, find_fxc, stage_include_tree


TOOLS = Path(__file__).resolve().parent
PACKAGE = TOOLS.parent / "Packages/com.na.openpbr"
SHADERS = PACKAGE / "Shaders"
SUFFIXES = ("", "_Refraction", "_Mirror", "_TerrainBlend")
NAMES = ("OpenPBR", "Refraction", "Mirror", "Terrain Blend")
PASSES = {"ForwardBase": "FORWARD", "ForwardAdd": "FORWARD_DELTA", "ShadowCaster": "ShadowCaster", "Meta": "META"}
LUTS = {
    "_LUT_NaOpenPBR_GGX_MS": "2363e83b07375d319ee0293c79111439",
    "_LUT_NaOpenPBR_Fuzz_LTC": "014caef51bf455558895e593c7a14f5d",
    "_LUT_NaOpenPBR_PreIntegratedSSS": "6baed4f7fddf5884ae5e3ba38fe72d55",
}
LOCALS = {"_PARALLAXMAP", "_NORMALMAP_SHADOW", "_BAKERY_VERTEXLM", "_VERTEX_COLOR"}
BUILTINS = {"multi_compile_fwdbase", "multi_compile_fwdadd_fullshadows", "multi_compile_fog",
            "multi_compile_instancing", "multi_compile_shadowcaster"}
PROP = re.compile(r'^\s*((?:\[[^\]]+\]\s*)*)(_\w+)\s*\(\s*"[^"]+"\s*,\s*'
                  r'(2D|Color|Vector|Float|Range\([\d., -]+\))\s*\)\s*=\s*(.+?)\s*$')
PROGRAM = re.compile(r'Pass\s*\{\s*Name\s*"([^"]+)"\s*Tags\s*\{\s*"LightMode"\s*=\s*"([^"]+)"\s*\}'
                     r'(.*?)HLSLPROGRAM(.*?)ENDHLSL\s*\}', re.S)



def check(ok, message):
    if not ok:
        raise RuntimeError(message)


def audit():
    library = SHADERS / "Library"
    for path in library.rglob("*.hlsl"):
        source = path.read_text(encoding="utf-8-sig")
        check(not re.search(r'\b(?:NA_\w+_INCLUDE(?:_\w+)?_OVERRIDE|Na\w+Override\.hlsl)\b', source),
              f"{path.name}: test include shim in production")
    for adapter, package_flag, keyword, expected in (
        ("Light_VRCLV3.hlsl", "NA_HAS_VRCLV_PACKAGE", "_VRCLV", {"LightVolumes.cginc"}),
        ("Light_LTCGI.hlsl", "NA_HAS_LTCGI_PACKAGE", "_LTCGI", {"LTCGI_structs.cginc", "LTCGI.cginc"}),
    ):
        path = library / "Lighting" / adapter
        branches, headers = [], set()
        config_seen = False
        for op, condition in re.findall(r'^[ \t]*#\s*(if|ifdef|ifndef|else|elif|endif|include)\b[ \t]*([^\n]*)',
                                        path.read_text(encoding="utf-8-sig"), re.M):
            condition = condition.strip()
            if op in ("if", "ifdef", "ifndef"):
                branches.append((op, condition))
            elif op in ("else", "elif"):
                branches[-1] = (op, condition)
            elif op == "endif":
                branches.pop()
            elif condition == '"../Core/OpenPBR_ExternalPackages.hlsl"':
                config_seen = True
            elif condition.startswith('"Packages/'):
                guards = [("if", package_flag), ("if", f"defined({keyword})")]
                check(config_seen and branches[1:3] == guards, f"{adapter}: {condition} must be guarded by package before keyword")
                headers.add(condition.strip('"').rsplit("/", 1)[-1])
        check(headers == expected, f"{adapter}: missing or unexpected third-party includes")

    results = {}
    for suffix, name in zip(SUFFIXES, NAMES):
        path = SHADERS / f"Na-OpenPBR{suffix}.shader"
        source = re.sub(r"//[^\n]*", "", path.read_text(encoding="utf8"))
        check(source.lstrip().startswith(f'Shader "Na-OpenPBR/{name}"'), f"{path.name}: Shader name")
        check(source.count("{") == source.count("}"), f"{path.name}: unbalanced blocks")
        check("DEFERRED" not in source and "UsePass" not in source and
              'CustomEditor "NaOpenPBRShaderGUI"' in source, f"{path.name}: editor or deferred")
        prop_block = re.search(r"\bProperties\s*\{(.*?)\n\s*\}\s*SubShader\s*\{", source, re.S)
        check(prop_block, f"{path.name}: no Properties block")
        properties = {}
        for line in filter(str.strip, prop_block[1].splitlines()):
            prop = PROP.fullmatch(line)
            check(prop, f"{path.name}: invalid property {line}")
            attrs, key, typ, value = prop.groups()
            check(key not in properties, f"{path.name}: duplicate {key}")
            patterns = {'2D': r'"[a-zA-Z0-9_]*"\s*\{\s*\}', 'Color': r'\([\d., -]+\)',
                        'Vector': r'\([\d., -]+\)', 'Float': r'-?\d+(?:\.\d+)?'}
            check(re.fullmatch(patterns.get(typ, patterns["Float"]), value), f"{path.name}: invalid default {key}")
            properties[key] = attrs
        for key in LUTS:
            check(all(x in properties.get(key, "") for x in
                      ("[NonModifiableTextureData]", "[NoScaleOffset]", "[HideInInspector]")), key)
        grabs = re.findall(r'\bGrabPass\s*\{\s*"([^"]+)"\s*\}', source)
        check(grabs == (["_GrabTexture"] if suffix == "_Refraction" else []), f"{path.name}: GrabPass")
        sub_tags = dict(re.findall(r'"(\w+)"\s*=\s*"(\w+)"',
                        re.search(r"\bSubShader\s*\{\s*Tags\s*\{([^}]+)\}", source)[1]))
        expected = (("Transparent", "Transparent", "StandardFade") if suffix == "_Refraction"
                    else ("Geometry", "Opaque", "Standard"))
        check(tuple(sub_tags.get(x) for x in ("Queue", "RenderType", "VRCFallback")) == expected,
              f"{path.name}: invalid SubShader tags")
        matches = list(PROGRAM.finditer(source))
        check(len(matches) == source.count("HLSLPROGRAM") == source.count("ENDHLSL") == 4 and
              {m[2]: m[1] for m in matches} == PASSES, f"{path.name}: missing/incorrect Pass")
        for display, mode, states, body in (m.groups() for m in matches):
            specs = [line.split() for line in re.findall(r"^\s*#pragma[ \t]+([^\n]+)", body, re.M)]
            check(["target", "5.0"] in specs and ["only_renderers", "d3d11"] in specs, f"{path.name}: platform")
            for key, *args in specs:
                if key in ("shader_feature", "multi_compile") or (key.startswith("multi_compile") and key not in BUILTINS):
                    raise RuntimeError(f"{path.name}: nonlocal pragma {key}")
                if key == "shader_feature_local":
                    check(set(args) - {"_"} <= LOCALS, f"{path.name}: fragment keyword has vertex scope")
            check(mode not in ("ForwardAdd", "ForwardBase") or
                  ("Cull [_CullMode]" in states and "AlphaToMask [_AlphaToMask]" in states and
                  ("Blend [_SrcBlendAdd] One, Zero One" if mode == "ForwardAdd" else "Blend [_SrcBlend] [_DstBlend]") in states),
                  f"{path.name}: render states {display}")
            results[suffix, mode] = (specs, re.sub(r"^[ \t]*#pragma[^\n]*", "", body, flags=re.M))
        meta = path.with_suffix(".shader.meta").read_text(encoding="utf8")
        # Strictly parse the Unity ShaderImporter YAML subset we emit.
        guid = uuid5(NAMESPACE_URL, f"com.na.openpbr/Shaders/{path.name}").hex
        header = f"fileFormatVersion: 2\nguid: {guid}\nShaderImporter:\n  externalObjects: {{}}\n  defaultTextures: []\n"
        block = re.fullmatch(re.escape(header) + r"  nonModifiableTextures:\n((?:  - [^\n]+\n){3})"
                             r"  userData:\n  assetBundleName:\n  assetBundleVariant:\n", meta)
        check(block, f"{path.name}: invalid importer YAML or GUID")
        bindings = dict(re.findall(r"^  - (_\w+): \{fileID: 2800000, guid: ([a-f0-9]{32}), type: 3\}$", block[1], re.M))
        check(bindings == LUTS, f"{path.name}: bad LUT bindings")
    actual = {re.search(r"^guid: (\w+)$", path.read_text(encoding="utf8"), re.M)[1]
              for path in (PACKAGE / "LUTs").glob("*.exr.meta")}
    check(actual == set(LUTS.values()), "Lookup texture asset GUIDs changed")
    print("ShaderLab/YAML: 4 shaders, 16 programs, 4 deterministic GUIDs and 12 LUT bindings", flush=True)
    return results


def run(args, timeout=600):
    proc = subprocess.run([str(x) for x in args], capture_output=True, text=True, timeout=timeout)
    output = proc.stdout + proc.stderr
    check(proc.returncode == 0 and not re.search(r"\bwarning\s+[A-Z]\d+", output, re.I),
          f"{' '.join(map(str, args))}\n{output}")
    return proc.stdout


def entries(specs, stage):
    scopes = {"shader_feature_local"}
    if stage == "ps":
        scopes.add("shader_feature_local_fragment")
    allowed = {keyword for key, *args in specs if key in scopes for keyword in args}
    return next(args[0] for key, *args in specs if key == ("vertex" if stage == "vs" else "fragment")), allowed


def compile_shader(fxc, work, unity, key, program, stage, label, flags, *, strict=False, extra="", optimize="/O0",
                   without_packages=False):
    suffix, mode = key
    specs, body = program
    entry, allowed = entries(specs, stage)
    if extra:
        entry, extra = extra.split("\n", 1)
    available = int(not without_packages)
    prelude = ["SHADER_API_D3D11", "UNITY_VERSION=2022322", f"UNITY_PASS_{mode.upper()}",
               f"NA_HAS_VRCLV_PACKAGE={available}", f"NA_HAS_LTCGI_PACKAGE={available}"]
    if not without_packages:
        prelude.append("SHADER_TARGET=50")
    prelude += [x for x in flags if not x.startswith("_") or x in allowed]
    prefix = work / (f"{suffix.strip('_') or 'Main'}-{mode}-{label}-{stage}")
    path = prefix.with_suffix(".hlsl")
    path.write_text(body + "\n" + extra, encoding="utf8")
    asm, binary = prefix.with_suffix(".asm"), prefix.with_suffix(".dxbc")
    args = [fxc, "/nologo", "/WX", "/Ges" if strict else "/Gec", optimize, "/T", stage + "_5_0", "/E", entry,
            "/I", SHADERS, "/I", unity, "/Fo", binary, "/Fc", asm]
    if not without_packages and not strict:
        args += ["/I", work / "real-includes"]
    if strict:
        args += ["/I", TOOLS / "mocks"]
    args += [arg for val in prelude for arg in ("/D", val)]
    run([*args, path])
    return binary, asm


def matrix(programs):
    static = ("LIGHTMAP_ON", "DIRLIGHTMAP_COMBINED", "DYNAMICLIGHTMAP_ON", "SHADOWS_SHADOWMASK", "SHADOWS_SCREEN")
    dynamic = ("UNITY_LIGHT_PROBE_PROXY_VOLUME", "LIGHTPROBE_SH", "SHADOWS_SHADOWMASK", "SHADOWS_SCREEN",
               "VERTEXLIGHT_ON", "DYNAMICLIGHTMAP_ON", "DIRLIGHTMAP_COMBINED")
    for key, program in programs.items():
        suffix, mode = key
        general = tuple(x for k, *xs in program[0] if k.startswith("shader_feature") for x in xs
                        if x not in {"_", "EDITOR_VISUALIZATION", "_BAKERY_RNM", "_BAKERY_MONOSH", "_BAKERY_VERTEXLMDIR"})
        stock = {"ForwardBase": ("DIRECTIONAL",), "ForwardAdd": ("DIRECTIONAL",),
                 "ShadowCaster": ("SHADOWS_DEPTH",), "Meta": ()}[mode]
        yield key, "default", stock
        if key == ("", "ForwardBase"):
            for layer in ("ANISOTROPY", "GLINT", "THINFILM", "FUZZ", "SSS", "COAT", "WETNESS"):
                yield key, layer.lower(), stock + ("_OPENPBR_" + layer,)
            yield key, "skin", stock + ("_OPENPBR_COAT", "_OPENPBR_FUZZ", "_OPENPBR_SSS")
            yield key, "lightmap-bare", static + ("_LIGHTMAPSPECULAR", "_LTCGI", "_VRCLV")
        if key == ("_Refraction", "ForwardBase"):
            yield key, "thin-bare", stock + ("_OPENPBR_TRANSMISSION", "_OPENPBR_THIN_WALLED")
        extra = {"ForwardBase": static + ("FOG_LINEAR",), "ForwardAdd": ("POINT_COOKIE", "SHADOWS_CUBE", "FOG_EXP2"),
                 "ShadowCaster": ("SHADOWS_CUBE",), "Meta": ()}[mode]
        yield key, "full", general + extra
        if mode == "ForwardBase":
            specialty = ("_OPENPBR_COAT", "_OPENPBR_WETNESS")
            if suffix in ("", "_TerrainBlend"):
                yield key, "dynamic", general + dynamic
                bakery = specialty + ("_BAKERY_VERTEXLM", "_VRCLV", "_LTCGI", "_LIGHTMAPSPECULAR")
                yield key, "subtractive", bakery + ("_BAKERY_SH",) + tuple(x for x in static if x != "SHADOWS_SHADOWMASK") + ("LIGHTMAP_SHADOW_MIXING",)
                yield key, "rnm", bakery + ("_BAKERY_RNM",) + static
                yield key, "monosh", bakery + ("_BAKERY_MONOSH",) + static
                yield key, "vertexdir", bakery + ("_BAKERY_VERTEXLMDIR",) + dynamic
            if suffix in ("_Mirror", "_Refraction"):
                yield key, "stereo", specialty + ("_OPENPBR_TRANSMISSION", "_OPENPBR_DISPERSION", "STEREO_INSTANCING_ON")
            if suffix == "_Refraction":
                yield key, "solid", specialty + ("_OPENPBR_TRANSMISSION",)
                yield key, "thin", specialty + ("_OPENPBR_TRANSMISSION", "_OPENPBR_THIN_WALLED")
        if mode == "ForwardAdd":
            yield key, "spot", ("_PARALLAXMAP", "_NORMALMAP_SHADOW", "SPOT", "SHADOWS_DEPTH", "INSTANCING_ON")
            yield key, "point", ("POINT", "SHADOWS_CUBE")
            yield key, "directional-cookie", ("DIRECTIONAL_COOKIE", "SHADOWS_SCREEN")
            mask = ("_BAKERY_VERTEXLM", "SHADOWS_SHADOWMASK")
            yield key, "bakery-point-cookie", mask + ("POINT_COOKIE", "SHADOWS_CUBE")
            yield key, "bakery-spot", mask + ("SPOT", "SHADOWS_DEPTH", "LIGHTMAP_SHADOW_MIXING")
            yield key, "bakery-directional", mask + ("DIRECTIONAL_COOKIE", "SHADOWS_SCREEN", "STEREO_INSTANCING_ON")
            yield key, "bakery-dynamic", ("_BAKERY_VERTEXLM", "LIGHTMAP_SHADOW_MIXING", "POINT")
        if mode == "ShadowCaster":
            yield key, "stereo", general + ("SHADOWS_DEPTH", "STEREO_INSTANCING_ON")
        if mode == "Meta":
            yield key, "viz", general + ("EDITOR_VISUALIZATION",)


def verify_without_packages(fxc, work, unity, programs, workers):
    # Isolated output and include roots: no repository/project UPM or mock vendor headers.
    cases = [(key, label, stage, flags) for key, label, flags in matrix(programs) if label in ("default", "full")
             for stage in ("vs", "ps")]
    with ThreadPoolExecutor(max_workers=workers) as pool:
        jobs = [pool.submit(compile_shader, fxc, work, unity, key, programs[key], stage, "no-packages-" + label,
                            flags + ("SHADER_TARGET=45",), without_packages=True) for key, label, stage, flags in cases]
        for job in jobs:
            job.result()
    print(f"Unity-style fallback /WX: {len(cases)//2} VS, {len(cases)//2} PS, SHADER_TARGET=45 with SM5 profiles; "
          "no vendor headers, package flags 0, default and full local keywords, 0 errors, 0 warnings", flush=True)


def prepare_headers(work, vendor):
    # Real includes resolve exactly the package paths used by the shipped code.
    if vendor is None:
        vendor = work / "upstream"
        vendor.mkdir()
        fetch_real_headers(vendor)
    else:
        check(vendor.is_dir(), "--vendor-headers must be a directory of pinned headers")
    stage_include_tree(work / "real-includes", vendor)
    mock = work / "mock-unity"
    stage_include_tree(mock)
    shutil.copyfile(TOOLS / "mocks" / "ShaderUnityCG.hlsl", mock / "UnityCG.cginc")
    shutil.copyfile(TOOLS / "mocks" / "ShaderUnityMeta.hlsl", mock / "UnityMetaPass.cginc")


def sampler_audit(results):
    for suffix in ("", "_TerrainBlend"):
        for label in ("full", "dynamic", "subtractive", "rnm", "monosh", "vertexdir"):
            listing = results[(suffix, "ForwardBase"), label, "ps"][1].read_text()
            slots = re.findall(r"^\s*dcl_sampler\s+(s\d+)\b", listing, re.M)
            check(0 < len(slots) == len(set(slots)) <= 12 and max(int(s[1:]) for s in slots) < 16,
                  f"{suffix} {label}: invalid sampler budget {slots}")
            bindings = dict((slot, name) for name, slot in re.findall(r"^//\s+(\S+)\s+sampler\b.*?\b(s\d+)\s+\d+\s*$", listing, re.M))
            check(len(bindings) == len(slots), f"{suffix} {label}: missing sampler bindings")
            check("sampler_Na_Linear_Repeat" not in bindings.values(), f"{suffix} {label}: second material repeat state")
            if label in ("dynamic", "vertexdir"):
                check({"samplerunity_ShadowMask", "samplerunity_Lightmap"}.isdisjoint(bindings.values()),
                      f"{suffix} {label}: dynamic variant bound a static lightmap or shadowmask")
                check("samplerunity_ProbeVolumeSH" in bindings.values(), f"{suffix} {label}: missing LPPV fallback")
            else:
                check("samplerunity_ProbeVolumeSH" not in bindings.values(),
                      f"{suffix} {label}: static variant bound LPPV")
            print(f"Sampler {suffix or 'OpenPBR'} {label}: {len(slots)} " +
                  ", ".join(f"{slot}={bindings.get(slot, '?')}" for slot in slots), flush=True)


def verify_warp(fxc, work, unity, programs, results):
    add_key, meta_key, terrain_key = ("", "ForwardAdd"), ("", "Meta"), ("_TerrainBlend", "Meta")
    add = programs[add_key]
    probe = """
NaSurfaceProbe
float _TestMode;
float4 NaSurfaceProbe(NaForwardAddVaryings i, bool front : SV_IsFrontFace) : SV_Target
{
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, UnityWorldSpaceViewDir(i.material.positionWS), front);
    if (_TestMode == 0.0) return float4(g.geometricNormalWS, front ? 1.0 : 0.0);
    NaSurfaceInputs s = UnpackNaSurface(i.material, g, false);
    if (_TestMode < 3.0)
    {
        float e, d;
        float3 orm = DecodeNaORM(NA_SURFACE_SAMPLE(_ORMMap, g.uv0), e, d);
        return _TestMode == 1.0 ? float4(orm, e) : d.xxxx;
    }
    if (_TestMode == 3.0)
    {
        float3 L = float3(1, 0, 1e-9);
        float2 uv = EvaluateNaParallaxOffset(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0, L, L.z, .02);
        float visibleP = EvaluateNaParallaxSelfShadow(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0, L, .02, 0.0, i.pos.xy);
        float visibleN = EvaluateNaNormalShadow(_BumpMap, g.uv0, g.ddxUV0, g.ddyUV0, L, .02, 0.0, 0.0, i.pos.xy);
        return float4(uv, visibleP, visibleN);
    }
    if (_TestMode == 6.0)
    {
        float3 L = float3(1, 0, 1e-9);
        float2 uv = EvaluateNaParallaxOffset(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0, L, L.z, 0.0);
        float visibleP = EvaluateNaParallaxSelfShadow(_ParallaxMap, g.uv0, g.ddxUV0, g.ddyUV0, L, 0.0, 0.0, i.pos.xy);
        float visibleN = EvaluateNaNormalShadow(_BumpMap, g.uv0, g.ddxUV0, g.ddyUV0, L, .02, 1.0, 1.0, i.pos.xy);
        return float4(uv, visibleP, visibleN);
    }
    if (_TestMode >= 7.0)
    {
        // A synthetic tangent patch with one principal curvature: dN/dx = 1/r.
        float radiusM = _TestMode == 7.0 ? 0.1 : 0.0005;
        float p = (i.pos.x - 1.5) * 0.002;
        g.curvature = ComputeNaSurfaceCurvature(float3(p / radiusM, 0, 1), float3(p, 0, 0));
        s.subsurfaceScale = _TestMode == 7.0 ? 8.0 : 0.25;
        s.subsurfaceRadius = float3(1, .28, .14);
        s.subsurfaceCurvatureMask = 0.5;
        NaBSDFContext tested = PrepareNaBSDFContext(s, g);
        float v2 = Sq(tested.subsurfaceCurvature.r);
        return float4(g.curvature, .15 * v2 / (1.0 - v2), tested.subsurfaceCurvature.gb);
    }
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    float darkening = max(s.coatDarkening, s.porosity * s.wetnessAmount);
    if (_TestMode == 4.0) return float4(NaCoatWeight(s), NaCoatIOR(s), darkening, s.specularRoughness);
    return float4(bsdf.coatDarkeningDelta, s.wetnessAmount);
}
""".lstrip()
    blend = """
NaBlendProbe
float4 NaBlendProbe(NaForwardAddVaryings i) : SV_Target
{
    NaShadingResult light;
    light.diffuse = float3(.5,.25,.125);
    light.specular = float3(.125,.25,.5);
    light.reflectivity = .4;
    float alpha = _BaseColor.a;
    uint mode = (uint)_BlendMode;
    if (mode == 1u) ApplyNaAlphaMaskA2C(alpha, _Cutoff, _AlphaToMask != 0);
    return FinalizeNaBlendOutput(light, float3(.25,.5,1), alpha, mode) + (i.pos.x < 0 ? 1 : 0);
}
""".lstrip()
    terrain = """
NaTerrainProbe
float _TestMode;
float4 NaTerrainProbe(NaMetaVaryings i, bool front : SV_IsFrontFace) : SV_Target
{
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, i.material.normalWS, front);
    if (_TestMode == 15)
    {
        float shadow = NaShadowOpacity(i.material, g);
        NaSurfaceInputs s = UnpackNaSurface(i.material, g, NaUsesBakeryVertex(), true);
        return float4(shadow, s.baseColor.a, s.baseColor.rg);
    }
    return NaTerrainSource(i.material, NaUsesBakeryVertex());
}
""".lstrip()
    vs, _ = results[add_key, "default", "vs"]
    ps, _ = compile_shader(fxc, work, unity, add_key, add, "ps", "warp-add",
                           ("DIRECTIONAL", "_OPENPBR_EMISSION"))
    check("NaForwardAddFrag" in add[1] or "Pass_ForwardAdd.hlsl" in add[1], "must use real pass")
    ps_probe, _ = compile_shader(fxc, work, unity, add_key, add, "ps", "warp-probe",
                                 ("DIRECTIONAL", "_OPENPBR_COAT", "_OPENPBR_WETNESS", "_PARALLAXMAP", "_OPENPBR_SSS"), extra=probe)
    checks = """NaLayerProbe
#include "Library/Lighting/Light_Occlusion.hlsl"
#include "Library/BSDF/BSDF_Transmission.hlsl"
float _TestMode;
float4 NaLayerProbe(NaForwardAddVaryings i, bool front : SV_IsFrontFace) : SV_Target
{
    NaGeometryContext g = BuildNaSurfaceGeometry(i.material, i.material.normalWS, front);
    NaSurfaceInputs s = UnpackNaSurface(i.material, g, false);
    if (_TestMode == 9) return float4(NaCoatWeight(s), NaCoatIOR(s), s.coatRoughness, s.coatDarkening);
    if (_TestMode == 10) return float4(s.coatColor, s.coatAnisotropy);
    if (_TestMode == 11) return float4(s.anisotropyRotation, s.specularAnisotropy,
                                       ComputeNaExposureOcclusion(0, 0.25), ComputeNaExposureOcclusion(0, 0));
    if (_TestMode == 12) return float4(NaTransmissionShadowOpacity(1, 1, 1, .1, .1),
                                      NaTransmissionShadowOpacity(1, 1, .25, .1, .1),
                                      NaTransmissionShadowOpacity(1, 1, .25, .2, .1),
                                      NaTransmissionShadowOpacity(.8, 0, .25, .1, .1));
    if (_TestMode == 13) return float4(NaTileWeights(float2(.2, .8), 1).yz, NaTileWeights(float2(.2, .8), 0).yz);
    return float4(NaTileWeights(float2(.3,.9), 1), NaDetailCoverage(float3(i.pos.xy, 0)));
}
"""
    ps_layers, _ = compile_shader(fxc, work, unity, add_key, add, "ps", "warp-layers",
                                  ("DIRECTIONAL", "_OPENPBR_WETNESS", "_OPENPBR_TRANSMISSION", "_OPENPBR_ANISOTROPY"), extra=checks)
    ps_blend, _ = compile_shader(fxc, work, unity, add_key, add, "ps", "warp-blend", (), extra=blend)
    meta_vs, _ = results[meta_key, "default", "vs"]
    meta_ps, _ = compile_shader(fxc, work, unity, meta_key, programs[meta_key], "ps", "warp-meta",
                                ("_OPENPBR_COAT", "_OPENPBR_EMISSION"))
    terrain_vs, _ = results[terrain_key, "full", "vs"]
    terrain_ps, _ = compile_shader(fxc, work, unity, terrain_key, programs[terrain_key], "ps", "warp-terrain",
                                   ("_BAKERY_VERTEXLM",), extra=terrain)
    base_key = ("", "ForwardBase")
    base_vs, _ = results[base_key, "default", "vs"]
    base_ps, _ = compile_shader(fxc, work, unity, base_key, programs[base_key], "ps", "warp-base",
                                ("DIRECTIONAL", "_OPENPBR_EMISSION"))
    compiler = shutil.which("g++")
    check(compiler, "WARP requires MinGW g++ on PATH")
    runner = work / "napbr-warp.exe"
    run([compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", TOOLS / "mocks" / "ShaderWarp.cpp",
         "-o", runner, "-ld3d11", "-ld3dcompiler"])
    output = run([runner, vs, ps, ps_probe, meta_vs, meta_ps, ps_blend, terrain_vs, terrain_ps, base_vs, base_ps, ps_layers])
    print(output, end="", flush=True)
    samples = {parts[0]: tuple(map(float, parts[1:])) for line in output.splitlines() if (parts := line.split())}

    def near(name, expected, eps=3e-6):
        actual = samples[name]
        check(len(actual) == len(expected) and all(abs(a - b) <= eps for a, b in zip(actual, expected)),
              f"WARP {name}: expected {expected}, got {actual}")

    near("normal-front", (0, 0, 1, 1))
    near("normal-back", (0, 0, -1, 0))
    for mode, alpha in enumerate((1, .5, .2)):
        near(f"reference-blend-{mode}", (.875, 1.0, 1.625, alpha), .0002)
        near(f"blend-{mode}", (*samples["add-emission-0"][:3], alpha), .0002)
    near("reference-blend-3", (.275, .4, .725, .52))
    check(samples["blend-3"][3] > .2, "Glass alpha must preserve Fresnel reflectivity")
    # Fade leaves emission straight; Glass applies alpha before output.
    for mode, factor in ((2, 1.0), (3, .2)):
        actual = tuple(x - y for x, y in zip(samples[f"base-emission-{mode}"], samples[f"base-dark-{mode}"]))
        expected = (2 * factor, .8 * factor, .4 * factor, 0.0)
        check(all(abs(a - b) < 3e-6 for a, b in zip(actual, expected)), f"ForwardBase emission {mode}: {actual}")
    for i, (orm, detail) in enumerate(zip(((.1,.3,.6,1), (.3,.2,.1,.6), (.3,.2,.1,1), (.8,.9,.3,.6)),
                                         (1, 1, .6, .3))):
        near(f"orm-{i}", orm)
        near(f"detail-mask-{i}", (detail,) * 4)
    near("grazing", (0,0,1,1), 1e-4)
    near("grazing-zero-height", (0,0,1,1), 1e-4)
    # ORM custom roughness .9 × .3, softened once by .5 × (1 − .8) × .2.
    near("wetness", (.5,1.4165,.4,.2646))
    near("wetness-darkening", (.909089088,.90994072,.907645106,.5), 3e-5)
    near("water-only", (.5, 1.333, .03, 0))
    near("water-color", (1, 1, 1, 0))
    near("neutral-map", (.25, .75, 0, 1))
    near("white-map", (.375, .75, 0, 1))
    near("glass-coverage", (0, .75, .5, .8))
    near("shared-edge", (.2, .8, .2, .8))
    near("upper-detail", (.2, .1, .7, 0))
    for name, expected in (("curvature-20cm-diameter", (.01, .04)), ("curvature-after-scale", (2, .25))):
        check(all(abs(a - b) < 3e-6 for a, b in zip(samples[name][:2], expected)),
              f"WARP {name}: expected {expected}, got {samples[name]}")
    for base, coat in (("meta-base","meta-coated"), ("meta-emission-base","meta-emission-coated")):
        check(all(a > b > 0 for a,b in zip(samples[base][:3],samples[coat][:3])), f"Meta loss {base} / {coat}")
        check(all(a > middle > b for a,middle,b in zip(samples[base][:3],samples[coat+"-no-darkening"][:3], samples[coat][:3])),
              f"Meta must attenuate both through the coat tint and separately through darkening ({coat})")
    near("terrain-splat", (1,0,0,0))
    near("terrain-color", (0,1,0,0))
    near("terrain-color-bakery", (1,0,0,0))
    near("terrain-height-slope", (0,.75,0,.25))
    near("terrain-coverage", (.13, .13, 0, .4))
    print("WARP: 7 /Gec pixel programs; real rasterizer front/back, ForwardBase, ForwardAdd, Meta and runtime material data", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fxc")
    parser.add_argument("--unity", type=Path, required=True, help="Unity Editor Data/CGIncludes directory")
    parser.add_argument("--vendor-headers", type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--no-packages-only", action="store_true", help="Run only the Unity-style fallback regression")
    args = parser.parse_args()
    programs = audit()
    fxc = find_fxc(args.fxc)
    check((args.unity / "UnityCG.cginc").is_file(), "Supply Unity 2022.3.22f1 CGIncludes with --unity")
    with tempfile.TemporaryDirectory(prefix="napbr-shaders-") as tmp:
        work = Path(tmp)
        verify_without_packages(fxc, work, args.unity, programs, args.jobs)
        if args.no_packages_only:
            return
        prepare_headers(work, args.vendor_headers)
        cases = [(k, label, stage, flags) for k, label, flags in matrix(programs) for stage in ("vs", "ps")]
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            jobs = {pool.submit(compile_shader, fxc, work, args.unity, k, programs[k], stage, label, flags):
                    (k, label, stage) for k, label, stage, flags in cases}
            results = {key: job.result() for job, key in jobs.items()}
        print(f"Real FXC /Gec: {len(cases)//2} VS, {len(cases)//2} PS, 0 errors, 0 warnings", flush=True)
        sampler_audit(results)
        for key in programs:
            if key[1] != "ShadowCaster":
                continue
            for label in ("default", "full"):
                listing = results[key, label, "ps"][1].read_text()
                bindings = set(re.findall(r"^//\s+(\S+)\s+texture\b", listing, re.M))
                check(bindings and not any(re.search(r"ORM|Bump|DiffuseRoughness|Specular|TerrainNormal|LUT_", name)
                                           for name in bindings), f"{key} {label}: heavyweight shadow bindings {bindings}")
                if key[0] == "_Refraction" and label == "full":
                    check("_ThicknessMap" in bindings, "Missing glass thickness in shadow pass")
        print("ShadowCaster: 8 lightweight pixel variants, transmission thickness bound")
        for key, label, flags in matrix(programs):
            if key[0] == "" and (key[1], label) in (("ForwardBase", "default"), ("ForwardBase", "skin"), ("ShadowCaster", "full")):
                _, asm = compile_shader(fxc, work, args.unity, key, programs[key], "ps", label + "-optimized", flags, optimize="/O3")
                text = asm.read_text()
                temps = re.search(r"dcl_temps (\d+)", text)
                print(f"/O3 {key[1]} {label}: DXBC temporaries {temps[1] if temps else 0}", flush=True)
        mock_cases = [(k, stage, flags) for k, label, flags in matrix(programs) if label == "full"
                      for stage in ("vs", "ps")]
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            jobs = [pool.submit(compile_shader, fxc, work, work / "mock-unity", k, programs[k], stage,
                                "strict", flags, strict=True) for k, stage, flags in mock_cases]
            for job in jobs:
                job.result()
        print(f"Mock FXC /Ges: {len(mock_cases)//2} VS, {len(mock_cases)//2} PS, 0 errors, 0 warnings", flush=True)
        verify_warp(fxc, work, args.unity, programs, results)


if __name__ == "__main__":
    main()
