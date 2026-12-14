"""Build against the actual Unity 2022.3.22f1 SDK and run the Editor checks.

This uses Roslyn and the bundled Mono runtime, without launching Unity Editor.
Supply the Unity Editor Data directory with --unity-data.
"""
import argparse
from collections import defaultdict
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / 'tools'
PACKAGE = ROOT / 'Packages/com.na.openpbr'
EDITOR = PACKAGE / 'Editor'
EDITOR_NAMES = set('NaOpenPBRShaderGUI NaOpenPBRInspector NaOpenPBRLabels NaOpenPBRPresets NaOpenPBRMigrator NaOpenPBRBatchUpdater NaOpenPBRVariantStripper'.split())
ASMDEF = 'Na-OpenPBR.Editor.asmdef'
SYMBOL = r'_[A-Za-z][A-Za-z0-9_]*'
# External names are legal only in the migration planner's source input expressions.
SOURCE_ONLY = set('''_AtoCmode _Mode _Glossiness _GlossMapScale _SmoothnessTextureChannel _Metallic
    _MetallicGlossMap _MaskMap _MainTex _Color _SpecColor _SpecGlossMap _OcclusionMap _UseRefraction
    _Refraction _MainTexDetail _DetailAlbedoMap _DetailNormalMap _DetailNormalMapScale _DetailMask _UVSec
    _BumpMapDetail _BumpScaleDetail _MOESMapDetail _LightmapSpecularMaxSmoothness _EmissionMapPower _EMISSION
    _MOESMap _MetallicScale _OcclusionScale _SmoothnessMode _SmoothnessScale _OcclusionSelect _SmoothnessSelect
    _MetallicSelect _EmissionSelect _SMOOTHNESS_TEXTURE_ALBEDO_CHANNEL_A _AnimationMOESMap _MaskMapA _MaskMapR _MaskMapG _MaskMapB
    _AlphaToMaskMode _BumpShadowHeightScale _BumpShadowHardness _specularAntiAliasingVariance
    _specularAntiAliasingThreshold _IOR _EmissionFluro _ALPHATEST_ON'''.split())
TERRAIN = 'Na-OpenPBR/Terrain Blend'
TERRAIN_INACTIVE = {
    '_Anisotropy': '_OPENPBR_ANISOTROPY', '_ThinFilm': '_OPENPBR_THINFILM', '_Fuzz': '_OPENPBR_FUZZ',
    '_Subsurface': '_OPENPBR_SSS', '_Glint': '_OPENPBR_GLINT',
}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def shader_declarations():
    shaders = {}
    for path in sorted((PACKAGE / 'Shaders').glob('*.shader')):
        raw = path.read_text(encoding='utf-8-sig')
        raw = re.sub(r'/\*.*?\*/|//[^\r\n]*', '', raw, flags=re.S)
        name = re.search(r'^Shader\s+"([^"]+)"', raw)[1]
        props = re.search(r'\bProperties\s*\{(.*?)\}\s*SubShader\b', raw, re.S)[1]
        prop_lines = re.findall(r'^\s*((?:\[[^\]\r\n]*\]\s*)*)(' + SYMBOL + r')\s*\("[^"]*"\s*,\s*([^\r\n]+)', props, re.M)
        prop_names = {key for _, key, _ in prop_lines}
        require(len(prop_names) == len(prop_lines), f'{path.name}: duplicate property')
        pass_keys = {}
        for pass_name, body in re.findall(r'\bName\s+"([^"]+)"(.*?)(?=\bName\s+"|\Z)', raw, re.S):
            pass_keys[pass_name] = {k for line in re.findall(r'^\s*#pragma\s+shader_feature_local\w*\s+([^\r\n]+)', body, re.M)
                                    for k in line.split() if k != '_'}
        require(set(pass_keys) == {'FORWARD', 'FORWARD_DELTA', 'ShadowCaster', 'META'}, f'{path.name}: unexpected pass table')
        keywords = set().union(*pass_keys.values())
        orphaned = {key: match[1] for attrs, key, _ in prop_lines if (match := re.search(r'\[Toggle\((\w+)\)\]', attrs)) and match[1] not in keywords}
        require(orphaned == (TERRAIN_INACTIVE if name == TERRAIN else {}), f'{path.name}: unexpected Toggle/pragma split: {orphaned}')
        require(re.search(r'\bCustomEditor\s+"NaOpenPBRShaderGUI"', raw), f'{path.name}: wrong custom editor')
        ranges = {}
        for _, key, desc in prop_lines:
            limits = re.search(r'^Range\s*\(\s*([^,]+),\s*([^\)]+)\)', desc)
            if limits:
                ranges[key] = tuple(map(float, limits.groups()))
        # Blend state is exposed through a custom popup despite its hidden ShaderLab attribute.
        internal = {key for attrs, key, _ in prop_lines if '[HideInInspector]' in attrs and key != '_BlendMode'}
        shaders[name] = dict(properties=prop_names, keywords=keywords, passes=pass_keys, ranges=ranges, internal=internal)
    require(set(shaders) == {'Na-OpenPBR/OpenPBR', 'Na-OpenPBR/Mirror', 'Na-OpenPBR/Refraction', TERRAIN}, 'Wrong shader set')
    return shaders


def audit(shaders, contract, source_paths):
    observed = defaultdict(dict)
    for line in contract.lstrip('\ufeff').splitlines():
        name, category, values, *sample = line.split('\t')
        if name == 'float':
            value = float(sample[0]); limits = shaders[category]['ranges'].get(values)
            require(math.isfinite(value), f'Non-finite preset value: {values}')
            require(not limits or limits[0] <= value <= limits[1], f'{category}: {values} preset outside ShaderLab range {limits}')
        else:
            require(category not in observed[name], f'Duplicate contract: {name}/{category}')
            observed[name][category] = set(values.split())
    require(set(observed) == set(shaders), 'Contract Shader set drift')
    all_props = set().union(*(s['properties'] for s in shaders.values()))
    all_keys = set().union(*(s['keywords'] for s in shaders.values()))
    props_used, keys_used, external = set(), set(), set()
    for path in source_paths:
        text = path.read_text(encoding='utf-8-sig')
        # Include literal lists and quoted operands, even inside helpers that pass strings onward.
        literals = {m[1] for m in re.finditer(r'"(' + SYMBOL + r'|EDITOR_VISUALIZATION)"', text)}
        for block in re.findall(r'Names\(@"([^"]+)"\)', text):
            literals.update(block.split())
        props_used |= literals & all_props
        keys_used |= literals & all_keys
        foreign = literals - all_props - all_keys
        if path.name == 'NaOpenPBRMigrator.cs':
            plan = text.split('public static NaMigrationPlan ComputeMigrationPlan', 1)[1].split('private static string Run', 1)[0]
            for symbol in foreign:
                literal = '"' + symbol + '"'
                source_read = (r'\bs\.(?:Number|HasNumber|Assigned|Colors\.ContainsKey|Keywords\.Contains)\(\s*'
                               r'|\b(?:ColorValue|TextureValue)\(\s*"' + SYMBOL + r'"\s*,\s*')
                reads = re.findall(r'(?:' + source_read + ')' + re.escape(literal), plan)
                require(symbol in SOURCE_ONLY and text.count(literal) == len(reads),
                        f'{path.name}: source-only property/keyword is not an approved migration input: {symbol}')
            external |= foreign
        else:
            require(not foreign, f'{path.name}: undeclared Shader property/keyword {sorted(foreign)}')
        require(not re.search(r'\.(?:EnableKeyword|DisableKeyword)\s*\(', text), f'{path.name}: use the checked local keyword path')

    # Require checked indirection at the points that touch a concrete Material; all literal names
    # are audited above, and the executable contract below verifies the gate for each shader.
    gui = (EDITOR / 'NaOpenPBRShaderGUI.cs').read_text(encoding='utf-8-sig')
    require('CanEdit(mat.shader.name, name) && mat.HasProperty(name)' in gui and
            'materials.All(m => NaOpenPBRMaterialSync.Has(m, name)) ? FindProperty(name, properties, false)' in gui and
            'keyword.isValid && mat.IsKeywordEnabled(keyword)' in gui, 'Unchecked material read/write path')
    inspector = gui.split('public override void OnGUI', 1)[1].split('private void Toolbar', 1)[0]
    # Variant-only inspector controls must be under their guard, even if the lookup
    # itself would fail safely on other shaders. A misplaced valid name is also drift.
    blocks = (
        ('Na-OpenPBR/Refraction', 'if (Property("_Transmission")', 'ToggleGroup("Glint 2025"'),
        (TERRAIN, 'if (Property("_TerrainBlendSource") != null) Group', 'if (Property("_MirrorStrength")'),
        ('Na-OpenPBR/Mirror', 'if (Property("_MirrorStrength")', 'ToggleGroup("Emission"'),
    )
    routed_gui = {}
    for variant, start, end in blocks:
        left = inspector.index(start)
        right = inspector.index(end, left)
        routed_gui[variant] = set(re.findall(r'"(' + SYMBOL + r')"', inspector[left:right]))
        inspector = inspector[:left] + inspector[right:]
    labels = (EDITOR / 'NaOpenPBRLabels.cs').read_text(encoding='utf-8-sig')
    indexed = set(re.findall(r'\["(' + SYMBOL + r')"\]\s*=\s*\(', labels))
    require(indexed == all_props - set.union(*(s['internal'] for s in shaders.values())),
            'Search labels must cover every artist property and exclude engine bindings')
    replaced = re.search(r'TerrainReplacedInputs = Names\(@"([^"]+)"\)', gui)
    require(replaced, 'Terrain search exclusions missing')
    terrain_inputs = set(replaced[1].split())
    common_gui = set(re.findall(r'"(' + SYMBOL + r')"', inspector))
    # This common conditional intentionally asks whether the variant-only Terrain source exists.
    common_gui.remove('_TerrainBlendSource')
    for variant in routed_gui:
        require(routed_gui[variant] <= shaders[variant]['properties'], f'{variant}: inspector block uses an undeclared property')
    require(props_used == all_props and keys_used == all_keys, 'Capability table reverse coverage incomplete')
    for shader, declared in sorted(shaders.items()):
        actual = observed[shader]
        for category in ('properties', 'keywords'):
            missing = declared[category] - actual[category]
            extra = actual[category] - declared[category]
            require(not missing and not extra, f'{shader}/{category}: missing {sorted(missing)}, extra {sorted(extra)}')
        inactive = declared['properties'] - actual['editable']
        expected_inactive = set()
        if shader == TERRAIN:
            groups = ('_Anisotropy', '_SpecularAnisotropy', '_ThinFilm', '_Fuzz', '_Subsurface', '_ThicknessMap', '_Glint')
            expected_inactive = {k for k in declared['properties'] if k.startswith(groups)}
        require(inactive == expected_inactive, f'{shader}: mismatched feature suppression: {inactive ^ expected_inactive}')
        gui_fields = common_gui | routed_gui.get(shader, set())
        if shader == TERRAIN:
            gui_fields -= terrain_inputs
        expected_ui = actual['editable'] - declared['internal'] - (terrain_inputs if shader == TERRAIN else set())
        require(gui_fields - inactive == expected_ui, f'{shader}: inspector mismatch {(gui_fields - inactive) ^ expected_ui}')
        require(gui_fields <= declared['properties'], f'{shader}: undeclared inspector properties {gui_fields - declared["properties"]}')
        require((gui_fields - inactive) <= actual['editable'], f'{shader}: inspector bypassed feature gate')
        for category in ('sync-property-reads', 'preset-writes'):
            require(actual[category] <= actual['editable'], f'{shader}: inactive or undeclared {category}: {actual[category] - actual["editable"]}')
        require(actual['sync-keyword-writes'] == declared['keywords'] - {'EDITOR_VISUALIZATION'}, f'{shader}: keyword synchronization does not match local declarations')
        # Actual Pass declarations underpin the exceptions the compiled stripper tests verify.
        shadow_allowed = {'_PARALLAXMAP'} | ({'_BAKERY_VERTEXLM', '_TERRAIN_BIPLANAR', '_TERRAIN_STOCHASTIC'} if shader == TERRAIN else set())
        if shader == 'Na-OpenPBR/Refraction':
            shadow_allowed.add('_OPENPBR_TRANSMISSION')
        require(declared['passes']['ShadowCaster'] == shadow_allowed, f'{shader}: re-audit ShadowCaster stripper rules')
        if shader == TERRAIN:
            require(all('_BAKERY_VERTEXLM' in k for k in declared['passes'].values()), 'Terrain Bakery keyword must survive all passes')
        print(f'PASS {shader}: {len(actual["properties"])} properties, {len(actual["keywords"])} local keywords, '
              f'{len(gui_fields - inactive)} inspector fields, {len(actual["sync-keyword-writes"])} synchronized, '
              f'{len(inactive)} inactive UI/setting properties', flush=True)
    print(f'PASS bidirectional audit: {len(all_props)} unique properties, {len(all_keys)} unique local keywords, {len(external)} source-only names, 0 mismatches', flush=True)


def yaml_subset(text, filename):
    """Parse the strict Unity importer YAML subset in this package (no external dependencies)."""
    rows = []
    for lineno, raw in enumerate(text.splitlines(), 1):
        if not raw.strip():
            continue
        depth = len(raw) - len(raw.lstrip(' '))
        require(depth % 2 == 0 and '\t' not in raw, f'{filename}:{lineno}: bad YAML indentation')
        rows.append((depth, raw.strip(), lineno))

    def scalar(value):
        if value == '[]': return []
        if value == '{}': return {}
        if value.startswith('{') and value.endswith('}'):
            kv = [field.strip().split(': ', 1) for field in value[1:-1].split(',')]
            require(all(len(pair) == 2 for pair in kv), f'{filename}: malformed YAML flow mapping')
            result = {key: scalar(val) for key, val in kv}
            require(len(result) == len(kv), f'{filename}: duplicate YAML flow key')
            return result
        require(re.fullmatch(r'[a-zA-Z0-9_.-]+', value), f'{filename}: invalid YAML scalar {value!r}')
        return value

    def field(line):
        match = re.fullmatch(r'([A-Za-z_][A-Za-z0-9_]*):(?: +(.+))?', line)
        require(match, f'{filename}: malformed YAML field {line!r}')
        return match.groups()

    def seq(pos, depth):
        arr = []
        while pos < len(rows) and rows[pos][0] == depth and rows[pos][1].startswith('- '):
            k, v = field(rows[pos][1][2:]); pos += 1
            require(v is not None, f'{filename}: expected value in YAML sequence')
            item = {k: scalar(v)}
            if pos < len(rows) and rows[pos][0] == depth + 2:
                extra, pos = mapping(pos, depth + 2)
                require(k not in extra, f'{filename}: duplicate YAML sequence key {k}')
                item.update(extra)
            arr.append(item)
        return arr, pos

    def mapping(pos, depth):
        obj = {}
        while pos < len(rows) and rows[pos][0] == depth and not rows[pos][1].startswith('- '):
            k, v = field(rows[pos][1]); pos += 1
            require(k not in obj, f'{filename}: duplicate YAML key {k}')
            if v is not None: obj[k] = scalar(v)
            elif pos < len(rows) and rows[pos][0] == depth + 2: obj[k], pos = mapping(pos, depth + 2)
            elif pos < len(rows) and rows[pos][0] == depth and rows[pos][1].startswith('- '): obj[k], pos = seq(pos, depth)
            else: obj[k] = None
        return obj, pos

    data, end = mapping(0, 0)
    require(end == len(rows), f'{filename}: unparsed YAML at line {rows[end][2] if end < len(rows) else "end"}')
    return data


def inventory():
    sources_expected = {ASMDEF} | {name + '.cs' for name in EDITOR_NAMES}
    expected = sources_expected | {name + '.meta' for name in sources_expected}
    require({p.name for p in EDITOR.iterdir()} == expected, 'Editor delivery inventory mismatch')
    asmdefs = list(PACKAGE.rglob('*.asmdef'))
    require(asmdefs == [EDITOR / ASMDEF], 'Unexpected assembly definitions')
    config = json.loads(asmdefs[0].read_text(encoding='utf-8-sig'))
    require(config['name'] == 'NaOpenPBR.Editor' and config['includePlatforms'] == ['Editor'] and
            config['allowUnsafeCode'] is False and config['autoReferenced'] is True, 'Wrong editor assembly settings')
    hlsl = {
        'BSDF': 'BSDF_Coat BSDF_DiffuseEON BSDF_Fresnel BSDF_FuzzZeltner BSDF_Glint2025 BSDF_Microfacet '
                'BSDF_Subsurface BSDF_ThinFilm BSDF_Transmission OpenPBR_Evaluate',
        'Core': 'OpenPBR_Config OpenPBR_ExternalPackages OpenPBR_LUT OpenPBR_Math OpenPBR_Samplers OpenPBR_Structs',
        'Lighting': 'Light_BakedAndBakery Light_BicubicFilter Light_LTCGI Light_Occlusion Light_SH_ZH3 '
                    'Light_UnityDirect Light_VRCLV3 Light_VRCMirror',
        'Pipeline': 'Pass_ForwardAdd Pass_ForwardBase Pass_Meta Pass_ShadowCaster',
        'Surface': 'Surface_DefaultUnpack Surface_DetailAndPlanar Surface_NormalShadow Surface_Parallax Surface_Wetness',
    }
    asset_importers = {'package.json': 'PackageManifestImporter', 'Editor/' + ASMDEF: 'AssemblyDefinitionImporter'}
    asset_importers.update(('Editor/' + name + '.cs', 'MonoImporter') for name in EDITOR_NAMES)
    asset_importers.update(('Shaders/Na-OpenPBR' + suffix + '.shader', 'ShaderImporter')
                           for suffix in ('', '_Refraction', '_Mirror', '_TerrainBlend'))
    asset_importers.update(('Shaders/Library/' + folder + '/' + name + '.hlsl', 'ShaderIncludeImporter')
                           for folder, entries in hlsl.items() for name in entries.split())
    asset_importers.update(('LUTs/LUT_NaOpenPBR_' + name + '.exr', 'TextureImporter')
                           for name in ('Fuzz_ZeltnerLTC', 'GGX_MS', 'PreIntegratedSSS'))
    asset_importers.update({name: 'TextScriptImporter' for name in ('LICENSE.md', 'Third Party Notices.md', 'LUTs/LICENSE-Zeltner-LTC.txt')})
    allowed_folders = {'Editor', 'LUTs', 'Shaders', 'Shaders/Library'} | {
        'Shaders/Library/' + name for name in hlsl}

    def asset_importer(path):
        rel = path.relative_to(PACKAGE).as_posix()
        if path.is_dir():
            return 'DefaultImporter' if rel in allowed_folders else None
        return asset_importers.get(rel)

    guids = {}
    for path in PACKAGE.rglob('*.meta'):
        data = yaml_subset(path.read_text(encoding='utf-8-sig'), path.name)
        guid = data.get('guid', '')
        require(data.get('fileFormatVersion') == '2' and re.fullmatch(r'[0-9a-f]{32}', guid), f'{path.name}: malformed GUID/header')
        require(guid not in guids, f'GUID collision: {path.name} and {guids.get(guid)}')
        guids[guid] = path.name
        target = path.with_suffix('')
        require(target.exists(), f'Orphan metadata: {path}')
        importer = asset_importer(target)
        keys = {'fileFormatVersion', 'guid', importer}
        if target.is_dir():
            keys.add('folderAsset')
            require(data.get('folderAsset') == 'yes', f'{path.name}: invalid folder marker')
        require(importer and set(data) == keys and isinstance(data[importer], dict), f'{path.name}: wrong importer YAML')
        if path.parent == EDITOR:
            require(guid == uuid.uuid5(uuid.NAMESPACE_URL, 'Na-OpenPBR/Editor/' + target.name).hex, f'{path.name}: nondeterministic GUID')
    files = [p for p in PACKAGE.rglob('*') if p.is_file()]
    assets = {path.relative_to(PACKAGE).as_posix() for path in files if path.suffix != '.meta'}
    require(assets == asset_importers.keys(), f'Package inventory mismatch: unexpected {sorted(assets - asset_importers.keys())}; '
            f'missing {sorted(asset_importers.keys() - assets)}')
    print(f'PASS inventory: {len(files)} package files, {len(expected)} editor files, {len(asmdefs)} editor assembly, '
          f'{len(guids)} unique metadata GUIDs, 0 temporary files', flush=True)


def run(command, **kwargs):
    return subprocess.run(command, cwd=ROOT, check=True, **kwargs)


def verify(data):
    managed, compiler = data / 'Managed', data / 'DotNetSdkRoslyn/csc.dll'
    mono = data / 'MonoBleedingEdge/bin/mono.exe'
    refs = [data / 'NetStandard/ref/2.1.0/netstandard.dll', *sorted(managed.glob('UnityEditor*.dll')),
            *sorted((managed / 'UnityEditor').glob('*.dll')), *sorted(managed.glob('UnityEngine*.dll')),
            *sorted((managed / 'UnityEngine').glob('*.dll'))]
    require(all(p.is_file() for p in [compiler, mono, managed / 'UnityEditor.dll', *refs]), f'Incomplete Unity 2022.3.22f1 installation at {data}')
    sources = sorted(EDITOR.glob('*.cs'))
    require({p.stem for p in sources} == EDITOR_NAMES, 'Wrong Editor C# sources')
    shaders = shader_declarations()
    inventory()
    dotnet = shutil.which('dotnet')
    require(dotnet, 'dotnet host for bundled Unity Roslyn not found')
    with tempfile.TemporaryDirectory(prefix='napbr_editor_', dir=TOOLS) as temp:
        output = Path(temp)
        asm, tests = output / 'NaOpenPBR.Editor.dll', output / 'EditorTests.exe'

        def compile_cs(target, binary, files, references):
            rsp = output / (binary.stem + '.rsp')
            rsp.write_text('\n'.join(['/nologo', '/nostdlib+', '/langversion:9.0', '/warn:4', '/warnaserror+', '/deterministic+',
                                     '/target:' + target, f'/out:"{binary}"', *(f'/r:"{p}"' for p in references), *(f'"{p}"' for p in files)]), encoding='utf-8')
            run([dotnet, str(compiler), '/noconfig', '@' + str(rsp)])
            require(binary.is_file(), 'Roslyn did not create ' + binary.name)

        compile_cs('library', asm, sources, refs)
        print(f'PASS Unity 2022.3.22f1 Roslyn /warnaserror: {len(sources)} sources, {len(refs) - 1} Unity references, 0 errors, 0 warnings', flush=True)
        compile_cs('exe', tests, [TOOLS / 'EditorTests.cs'], refs + [asm])
        runtime_paths = [output, managed, managed / 'UnityEngine', managed / 'UnityEditor']
        env = dict(os.environ, MONO_PATH=os.pathsep.join(str(path) for path in runtime_paths if path.is_dir()))
        run([str(mono), str(tests)], env=env)
        result = run([str(mono), str(tests), '--contract'], env=env, capture_output=True, encoding='utf-8')
        audit(shaders, result.stdout, sources)
    print('Editor offline verification passed (Unity Editor interaction and rendering were not run).', flush=True)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--unity-data', type=Path, required=True, help='Unity Editor Data directory')
    verify(cli.parse_args().unity_data.resolve())
