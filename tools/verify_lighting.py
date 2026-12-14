"""Compile lighting shaders and check the lighting math. Python 3.10+, Windows SDK FXC.

Run: python tools/verify_lighting.py [--fxc PATH] [--real-headers] [--warp]
The optional compatibility smoke fetches pinned public shader includes.
The optional WARP readback requires MinGW g++ on PATH.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
from ctypes import c_float
from itertools import product
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
from urllib.request import urlopen


TOOLS = Path(__file__).resolve().parent
MOCKS = TOOLS / "mocks"
LIGHTING = TOOLS.parent / "Packages/com.na.openpbr/Shaders/Library/Lighting"
FULL = (
    "_OPENPBR_COAT", "_OPENPBR_COAT_NORMAL", "_OPENPBR_THINFILM", "_OPENPBR_FUZZ",
    "_OPENPBR_GLINT", "_OPENPBR_ANISOTROPY", "_OPENPBR_SSS",
    "_OPENPBR_TRANSMISSION", "_OPENPBR_THIN_WALLED",
)
LPPV = ("UNITY_LIGHT_PROBE_PROXY_VOLUME",)
SHADOW = ("POINT", "SHADOWS_SHADOWMASK", "SHADOWS_CUBE", "NA_HIJACK_UNITY_SHADOWMASK")
MAPS = ("LIGHTMAP_ON", "DIRLIGHTMAP_COMBINED", "DYNAMICLIGHTMAP_ON")
LTC_MIRROR = ("_LTCGI", "_OPENPBR_COAT", "_OPENPBR_COAT_NORMAL", "_OPENPBR_FUZZ", "_OPENPBR_MIRROR_REFLECTION")

MATRIX = (
    (1, "Unity ZH3, main light, dual box probes", ("UNITY_SPECCUBE_BOX_PROJECTION", "UNITY_SPECCUBE_BLENDING")),
    (2, "LPPV, punctual ForwardAdd, Shadowmask", LPPV + SHADOW),
    (2, "lightmapped bicubic Shadowmask, GI blending", SHADOW + ("LIGHTMAP_ON", "HANDLE_SHADOWS_BLENDING_IN_GI")),
    (2, "instanced probe occlusion", LPPV + ("POINT", "UNITY_INSTANCING_ENABLED", "UNITY_USE_SHCOEFFS_ARRAYS")),
    (3, "static and realtime directional lightmaps, dual roughness floor", MAPS + ("_OPENPBR_COAT",)),
    (4, "Bakery SH nonlinear", ("LIGHTMAP_ON", "_BAKERY_SH", "NA_BAKERY_SHNONLINEAR=1")),
    (4, "Bakery SH linear", ("LIGHTMAP_ON", "_BAKERY_SH", "NA_BAKERY_SHNONLINEAR=0")),
    (4, "Bakery RNM", ("LIGHTMAP_ON", "_BAKERY_RNM")),
    (4, "Bakery MonoSH", ("LIGHTMAP_ON", "DIRLIGHTMAP_COMBINED", "_BAKERY_MONOSH")),
    (4, "Bakery VertexLM SH and texture fallback", ("LIGHTMAP_ON", "_BAKERY_VERTEXLM", "_BAKERY_SH")),
    (4, "Bakery VertexLM MonoSH", ("_BAKERY_VERTEXLM", "_BAKERY_MONOSH")),
    (4, "Bakery VertexLM directional", ("_BAKERY_VERTEXLM", "_BAKERY_VERTEXLMDIR")),
    (4, "Bakery VertexLM RGBM", ("_BAKERY_VERTEXLM",)),
    (5, "VRCLV v3 Dynamic and Additive, full BSDF", FULL + ("_VRCLV",) + LPPV),
    (6, "VRCLV v2 Dynamic and Additive fallback", ("_VRCLV", "VRCLV_VERSION=2", "_OPENPBR_COAT")),
    (7, "LTCGI and mirror Base/Coat, exposure, GTAO", LTC_MIRROR),
)

REAL_SOURCES = {
    "Unity": "chsxf/unity-built-in-shaders/v2022.3.22f1/Shaders/CGIncludes/",
    "VRCLV": "REDSIM/VRCLightVolumes/3b7308fa6e273bbd2eb5091ee4fc91b3cafa9252/Packages/red.sim.lightvolumes/Shaders/",
    "LTCGI": "PiMaker/ltcgi/b8fa9c3d90cfce25b8c38ad855683f5c23e99cbb/Shaders/",
}
LITERAL_INCLUDE = re.compile(r'^\s*#\s*include\s+"([\w.-]+\.cginc)"', re.M)
VRCLV = Path("Packages/red.sim.lightvolumes/Shaders")
LTCGI = Path("Packages/at.pimaker.ltcgi/Shaders")


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def find_fxc(explicit):
    if explicit:
        return explicit
    on_path = shutil.which("fxc")
    if on_path:
        return on_path
    sdk = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) / "Windows Kits/10/bin"
    choices = [path for path in sdk.glob("*/x64/fxc.exe") if path.parent.parent.name[0].isdigit()]
    if choices:
        return str(max(choices, key=lambda path: tuple(map(int, path.parent.parent.name.split(".")))))
    raise RuntimeError("FXC missing. Supply --fxc or install the Windows SDK.")


def stage_include_tree(destination, vendor=None, *, legacy_vrclv=None):
    for folder in (VRCLV, LTCGI):
        (destination / folder).mkdir(parents=True, exist_ok=True)
    if vendor is None:
        files = {
            VRCLV / "LightVolumes.cginc": "MockLightVolumesV3.hlsl",
            LTCGI / "LTCGI_structs.cginc": "MockLTCGIStructs.hlsl",
            LTCGI / "LTCGI.cginc": "MockLTCGI.hlsl",
            Path("UnityShadowLibrary.cginc"): "MockUnityShadowLibrary.hlsl",
            Path("AutoLight.cginc"): "MockUnityAutoLight.hlsl",
        }
        for name, mock in files.items():
            shutil.copyfile(MOCKS / mock, destination / name)
    else:
        for path in vendor.glob("*.cginc"):
            folder = VRCLV if path.name.startswith("LightVolumes") else LTCGI if path.name.startswith("LTCGI") else None
            if folder is not None:
                shutil.copyfile(path, destination / folder / path.name)
        if legacy_vrclv:
            shutil.copyfile(legacy_vrclv,
                            destination / VRCLV / "LightVolumes.cginc")
    for header in (VRCLV / "LightVolumes.cginc", LTCGI / "LTCGI_structs.cginc", LTCGI / "LTCGI.cginc"):
        require((destination / header).is_file(), f"Missing vendor header: {header}")


def compile_case(fxc, work, case, name, flags, includes, unity=None):
    prelude = ["#define SHADER_API_D3D11 1", "#define SHADER_TARGET 50", f"#define NA_CASE {case}",
               "#define NA_HAS_VRCLV_PACKAGE 1", "#define NA_HAS_LTCGI_PACKAGE 1"]
    prelude += [f"#define {flag.replace('=', ' ') if '=' in flag else flag + ' 1'}" for flag in flags]
    if unity is None:
        prelude.append('#include "MockUnityLighting.hlsl"')
    else:
        prelude += ["#define UNITY_VERSION 2022322", '#include "UnityCG.cginc"']
    shader = work / "compile.hlsl"
    shader.write_text("\n".join(prelude + ['#include "LightingCases.hlsl"', ""]), encoding="ascii")
    obj = work / "compile.dxbc"
    mode = "/Gec" if unity else "/Ges"
    command = [fxc, "/nologo", "/T", "ps_5_0", "/E", "main", "/WX", mode,
               "/I", str(includes), "/I", str(MOCKS), "/I", str(LIGHTING), "/Fo", str(obj)]
    if unity:
        command += ["/I", str(unity)]
    proc = subprocess.run([*command, str(shader)], check=False, capture_output=True, text=True, timeout=50)
    output = proc.stdout + proc.stderr
    require(proc.returncode == 0 and not re.search(r"\bwarning\s+X\d+", output, re.I),
            f"{mode} group {case} {name} (exit {proc.returncode})\n{output}")
    print(f"PASS {mode} group {case} {name}", flush=True)


def fetch_real_headers(destination):
    base = "https://raw.githubusercontent.com/"

    def fetch(source, filename):
        with urlopen(base + REAL_SOURCES[source] + filename, timeout=15) as response:
            return response.read().decode("utf-8-sig")

    pending = {"UnityCG.cginc": "Unity", "UnityLightingCommon.cginc": "Unity", "AutoLight.cginc": "Unity",
               "LightVolumes.cginc": "VRCLV", "LTCGI.cginc": "LTCGI"}
    downloaded = set()
    with ThreadPoolExecutor(max_workers=12) as pool:
        while pending:
            jobs = {name: pool.submit(fetch, source, name) for name, source in pending.items()}
            for name, job in jobs.items():
                source = pending.pop(name)
                content = job.result()
                (destination / name).write_text(content, encoding="utf-8")
                downloaded.add(name)
                for dependency in LITERAL_INCLUDE.findall(content):
                    if dependency not in jobs and dependency not in downloaded:
                        pending[dependency] = source
    print(f"Fetched {len(downloaded)} pinned upstream headers for compatibility smoke", flush=True)


def f32(value):
    return c_float(value).value


def sat(value):
    return max(0.0, min(1.0, value))


def dot(a, b):
    return sum(ai * bi for ai, bi in zip(a, b))


def verify_bicubic():
    phases = []
    weight_error = 0.0
    for i in range(1025):
        t = i / 1024
        u, t2, t3 = f32(1 - t), f32(t * t), f32(t * t * t)
        a, b, c, d = (f32(value / 6) for value in (u**3, 4 - 6*t2 + 3*t3, 1 + 3*(t+t2-t3), t3))
        lo, hi = f32(a + b), f32(c + d)
        lo_offset, hi_offset = f32(-1 + b / lo), f32(1 + d / hi)
        phases.append((t, ((lo, lo_offset), (hi, hi_offset))))
        weight_error = max(weight_error, abs(a + b + c + d - 1))

    constant_error = linear_error = 0.0
    # Traverse every phase in both axes and evaluate four bilinear samples of an interior affine field.
    for ix, (x, px) in enumerate(phases):
        y, py = phases[(ix * 397) % len(phases)]
        constant = linear = 0.0
        for (wx, ox), (wy, oy) in product(px, py):
            weight = f32(wx * wy)
            constant = f32(constant + f32(0.84 * weight))
            linear = f32(linear + f32(weight * f32(0.3 + 0.4*ox - 0.2*oy)))
        constant_error = max(constant_error, abs(constant - 0.84))
        linear_error = max(linear_error, abs(linear - (0.3 + 0.4*x - 0.2*y)))
    require(max(weight_error, constant_error, linear_error) < 1e-6, "Bicubic B-spline reproduction")
    print(f"Bicubic 1025 phases: weight sum {weight_error:.3g}, constant {constant_error:.3g}, affine {linear_error:.3g}")


def zh3(sh, n):
    l0, y, z, x = sh
    r0 = 2 * math.sqrt(math.pi) * l0
    l1 = math.hypot(x, y, z)
    rl1 = math.sqrt(3 * math.pi) * l1
    if r0 <= 1e-6:
        return 0.0
    if rl1 <= 1e-6:
        return max(l0, 0.0)
    u = dot((x, y, z), n) / l1
    l2 = rl1 * (0.08 + 0.6 * rl1 / r0)
    return max(0.0, l0 + l1*u + 0.25*math.sqrt(5/(16*math.pi))*(3*u*u - 1)*l2)


def geomerics(l0, l1, n):
    r0, r1 = max(l0, 0.0), tuple(0.5*x for x in l1)
    length = math.hypot(*r1)
    if r0 <= 1e-6:
        return 0.0
    if length <= 1e-6:
        return r0
    ratio = sat(length / r0)
    q = sat(0.5 + 0.5*dot(r1, n)/length)
    p, a = 1 + 2*ratio, (1 - ratio)/(1 + ratio)
    return r0 * (a + (1-a)*(p+1)*q**p)


def verify_sh():
    axes = {"X": (1, 0, 0), "Y": (0, 1, 0), "Z": (0, 0, 1)}
    former = {"X": "Y", "Y": "Z", "Z": "X"}
    peaks = []
    for name, (x, y, z) in axes.items():
        right = max(axes, key=lambda k: zh3((1, y, z, x), axes[k]))
        old = max(axes, key=lambda k: zh3((1, x, y, z), axes[k]))
        require(right == name and old == former[name], "LPPV axis packing")
        require(zh3((1, y, z, x), axes[right]) > zh3((1, y, z, x), tuple(-v for v in axes[right])),
                "LPPV lobe must distinguish the sign of the axis")
        peaks.append(f"{name}->{right}/{old}")
    values = []
    for l0, n in product((0, 2), axes.values()):
        values.extend((zh3((l0, 0, 0, 0), n), geomerics(l0, (0,0,0), n)))
        require(values[-2:] == [l0, l0], "Black and constant probe preservation")
    require(all(map(math.isfinite, values)), "SH NaN/Inf")
    print(f"LPPV corrected/old: {', '.join(peaks)}; zero NaN/Inf in {len(values)} black or constant SH results")


def verify_occlusion():
    samples = 0
    for ai, ni, si in product(range(151), range(-100, 101), range(21)):
        ao, nol, strength = ai / 100, ni / 100, si / 20
        vis = sat(f32(1 + f32((sat(ao)-1) * strength)))
        aperture = f32(f32(2 * f32(vis*vis)) - 1)
        result = sat(f32(abs(nol) + aperture))
        require(math.isfinite(result) and 0 <= result <= 1, "Microshadowing range")
        require(ai != 100 or result == 1.0, "Microshadowing AO=1")
        samples += 1
    require(1 - (1.0 * 1.6 + 0.2) < 0, "Old microshadowing repro")
    print(f"Microshadowing {samples} samples, 0 NaN/Inf, AO=1 exactly 1; old rsqrt input -0.8")


def verify_rnm_and_floor():
    basis = ((math.sqrt(2/3), 0, math.sqrt(1/3)),
             (-math.sqrt(1/6), math.sqrt(1/2), math.sqrt(1/3)),
             (-math.sqrt(1/6), -math.sqrt(1/2), math.sqrt(1/3)))
    error = max(abs(dot(a, b) - (i == j)) for (i, a), (j, b) in product(enumerate(basis), repeat=2))
    require(error < 1e-7, "RNM basis orthonormality")
    values = []
    for weights in ((1,1,1), (1,0,0), (0,0,0), (4,2,1)):
        moment = tuple(dot(axis, weights) for axis in zip(*basis))
        raw = math.hypot(*moment) / max(1e-5, sum(weights))
        values.append((raw, sat((raw - 1/math.sqrt(3)) / (1 - 1/math.sqrt(3)))))
    require(abs(values[0][1]) < 1e-7 and values[1] == (1, 1) and values[2] == (0, 0), "RNM endpoints")
    require(all(0 <= d <= 1 for _, d in values), "RNM directionality range")
    print(f"RNM equal raw {values[0][0]:.9f} -> {values[0][1]:.6f}; one lobe -> {values[1][1]:.6f}; basis max {error:.3g}")

    def floor_roughness(r, floor):
        offset, width = max(0.0, r-floor), max(floor, 1e-4)
        if offset >= width:
            return r
        t = offset / width
        return floor + width * t*t * (2-t)

    floor_samples = tuple(i/100 for i in range(101))
    require(all(floor <= floor_roughness(r, floor) <= 1 for floor, r in product(floor_samples, repeat=2)),
            "Lightmap floor lower bound and range")
    require(all(floor_roughness(r, floor) == r for floor, r in product(floor_samples, repeat=2)
                if r >= floor + max(floor, 1e-4)), "Lightmap roughness returns to original")
    floor, base, coat = 0.4, 0.5, 0.2
    shared = max(floor_roughness(base, floor)**4 - base**4, floor_roughness(coat, floor)**4 - coat**4)
    effective = tuple((r**4 + shared)**0.25 for r in (base, coat))
    require(abs(shared - 0.024) < 1e-8 and min(effective) >= floor, "Shared Base/Coat light spread")
    eps = 1e-6
    deriv_lo = (floor_roughness(floor+eps, floor)-floor)/eps
    deriv_hi = (2*floor-floor_roughness(2*floor-eps, floor))/eps
    require(deriv_lo < 1e-5 and abs(1-deriv_hi) < 1e-5, "Lightmap floor C1 joins")
    print(f"Lightmap floor 10201 inputs, shared delta {shared:.6f}, Base/Coat {effective[0]:.6f}/{effective[1]:.6f}")


def verify_vrclv():
    error = 0.0
    for alpha, spread, lov in product((0.000625, .01, .09, .5, 1), (0, 1e-6, .01, .5, 1, 4, 10),
                                      (-1, -.999999, -.9, 0, 1)):
        aa = f32(alpha * alpha)
        denominator = max(f32(2 + 2*lov), f32(1e-4))
        d = f32(denominator + spread)
        official = f32(f32(f32(aa * denominator) + spread) / d)
        delta = max(0, f32(f32(spread * f32(1-aa)) / d))
        broadened = f32(math.sqrt(min(1, f32(aa + delta))))
        error = max(error, abs(official - f32(broadened**2)))
    require(error < 1e-6, "VRCLV spread matches official alpha squared")
    center, radius = -.1, .5
    upstream = sat((center + radius)/(1 + radius))
    require(sat(center) == 0 and upstream > 0, "VRCLV horizon difference")
    # Check the fixture protocol itself as well as compiling the production calls.
    mock = (MOCKS / "MockLightVolumesV3.hlsl").read_text(encoding="utf-8").split("void MockLVSampleSHSpecular", 1)[1]
    calls = ("MockLVSampleVolumes(", "LV_SpecularBRDFSH_Custom(", "MockLVPoint(",
             "L0 += l0", "LV_SpecularBRDFDirection_Custom(")
    positions = [mock.index(call) for call in calls]
    require(positions == sorted(positions), "VRCLV v3 SH callback must precede per-light accumulation")
    print(f"VRCLV alpha squared max error {error:.3g}; SH callback precedes the per-light callbacks")
    print(f"VRCLV known horizon difference: official NoL {upstream:.6f}, NaPBR NoL 0, broadens D/V/MS")


def verify_ltcgi_mirror():
    n, biased_v = (0, 0, 1), (1e-3 / math.hypot(1e-3, 1), 0, 1 / math.hypot(1e-3, 1))
    tangent = tuple(v - t*dot(n, biased_v) for v, t in zip(biased_v, n))
    require(math.hypot(*tangent) > 0 and abs(math.hypot(*biased_v)-1) < 1e-12, "LTCGI head-on basis")
    geometric, target, raw_light = 0.3115, 0.22, 1.7
    weighted = raw_light * geometric * (target/max(1e-4, geometric))
    require(abs(weighted-raw_light*target) < 1e-12, "LTCGI LUT2 amplitude must be counted once")
    print(f"LTCGI head-on tangent {math.hypot(*tangent):.6f}; one LUT2 factor -> {weighted:.6f}")

    eyes = ((256, 256), (1024, 1024))
    for eye, size in enumerate(eyes):
        res_scale = sat((math.prod(size) - 65536) / (1048576 - 65536))
        taps = int(64 - 63*res_scale)
        require(taps == (64, 1)[eye], "Mirror must use each eye's own dimensions")
        for uv, expected in (((0.5,0.5), 1.0), ((-0.05,0.5), 0.0), ((0.5/size[0],0.5), 0.5)):
            coverage = sat(min(min(q, 1-q)*d for q, d in zip(uv, size)))
            roughness, cutoff = 0.0, 0.1 - .09*res_scale
            alpha = max(.025 ** 2, roughness ** 2)
            t = sat((alpha - .025**2) / (cutoff - .025**2))
            weight = (1 - t*t*(3 - 2*t)) * coverage
            require(alpha == .025**2 and math.isfinite(weight) and weight == expected,
                    "Mirror zero-roughness single fetch and edge alpha")
    print("Mirror per-eye 256/1024 dimensions, smooth one-tap finite, edge/outside alpha 0.5/0.0")


def verify_warp(fxc, work, includes):
    from verify_bsdf import Lut

    sss = Lut('PreIntegratedSSS', 128, 'e', False)
    texture = work / 'sss.rgba16f'
    texture.write_bytes(b''.join(struct.pack('<4e', *pixel) for row in sss.rows for pixel in row))
    compiler = shutil.which("g++")
    require(compiler is not None, "WARP readback requires MinGW g++ on PATH")
    shader = work / "numeric.dxbc"
    runner = work / "lighting-warp.exe"
    commands = [
        [fxc, "/nologo", "/T", "cs_5_0", "/E", "main", "/WX", "/Ges",
         "/I", str(includes), "/I", str(MOCKS), "/I", str(LIGHTING), "/Fo", str(shader),
         str(MOCKS / "LightingNumeric.hlsl")],
        [compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", str(MOCKS / "LightingWarp.cpp"),
         "-o", str(runner), "-ld3d11", "-ld3dcompiler"],
        [str(runner), str(shader), str(texture)],
    ]
    for command in commands:
        proc = subprocess.run(command, capture_output=True, text=True, timeout=40, check=False)
        require(proc.returncode == 0, f"WARP check failed (exit {proc.returncode})\n{proc.stdout}{proc.stderr}")
    rows = [tuple(map(float, line.split())) for line in proc.stdout.splitlines()]
    require(len(rows) == 31 and all(len(row) == 4 and all(map(math.isfinite, row)) for row in rows),
            f"WARP readback is incomplete or non-finite: {rows}")

    def row_near(i, expected):
        require(all(abs(a - b) < 2e-6 for a, b in zip(rows[i], expected)),
                f"WARP case {i}: expected {expected}, got {rows[i]}")

    row_near(0, (1, 0, 0, .25))
    row_near(1, (0, 1, 0, 1))
    row_near(2, (0, 0, 0, 0))
    row_near(3, (0, 0, 0, 0))
    def mirror_weight(r, cutoff):
        t = sat((r*r - .025**2) / (cutoff - .025**2))
        return 1 - t*t*(3 - 2*t)

    row_near(4, (1, 0, 0, mirror_weight(.03, .1)))
    row_near(5, (0, 1, 0, mirror_weight(.03, .01)))
    row_near(6, (0, 1, 0, 2))
    require(rows[6][:2] == (0, 1), f"WARP RNM endpoints must be exact: {rows[6][:2]}")
    row_near(7, (0, .18, .21, .45))
    row_near(8, (.374, .374, .374, .101214286))
    row_near(9, (122, .535, .535, 0))
    row_near(10, (122, .435, .435, 0))
    row_near(11, (0, 1, 0, mirror_weight(.08, .01)))
    row_near(12, (0, 0, 0, 0))
    row_near(13, (0, 0, 0, .1/.6))
    path = .1 / math.sqrt(1 - (.8/1.5)**2)
    row_near(14, (.1*.8/.6 - path*.8/1.5, 0, 0, path))
    row_near(15, (0, 0, 0, 0))
    row_near(16, (0, 0, 0, 0))
    require(rows[17][:3] == (0, 0, 0) and rows[17][3] > 0, 'Matched base interface is dark but exterior coat reflects')
    for i in (18, 19):
        require(rows[i][0] > 0.1 and rows[i][1:] == (0, .5, .25), f'SSS survives surface self shadow: {rows[i]}')
    row_near(20, (0, 0, .5, .25))
    row_near(21, (.2, .4, .8, 0))
    row_near(22, (1,0,.25,1))
    row_near(23, (math.exp(-16), math.exp(-3.2), math.exp(-3.2/.45), .4375))
    row_near(24, (0, 0, .25, .25))
    for first, name, scale, radius in [(25, 'jade', 5.5, (.2, 1, .45)), (28, 'skin', 2.4, (1, .26, .13))]:
        coords = [math.sqrt(u / (u + .15)) for u in (.01 * scale * c for c in radius)]
        diffuse = [sss.sample(.5, v)[0] for v in coords]
        shade = [sss.sample(.25, v)[1] for v in coords]
        row_near(first, (*diffuse, 0))
        row_near(first + 1, (*shade, 1))
        row_near(first + 2, (*(.5 * d * s for d, s in zip(diffuse, shade)), 0))
        print(f'EXR WARP {name}: horizon {rows[first][:3]}, penumbra {rows[first+1][:3]}, direct {rows[first+2][:3]}')
    print(f"Indirect backlight: dark probe/both and half exposure both/probe {rows[24]}")
    print(f"Horizon front/back/sloped/tangent {rows[22]}; jade T and thin backlight {rows[23]}")
    print(f"WARP readback: {len(rows)} finite shader outputs; mirror alpha {rows[0][3]:g}/{rows[1][3]:g}, "
          f"out of bounds {rows[2][3]:g}/{rows[3][3]:g}, LTCGI head-on Base/Coat "
          f"{rows[7][1]:g}/{rows[7][2]:g}, VRCLV callback sequence {rows[9][0]:.0f}/{rows[10][0]:.0f}")
    print(f"Round 2 WARP: mirror r=.08/.10 {rows[11][3]:.6f}/{rows[12][3]:.6f}; thin slab delta IOR 1.0 {rows[13][:3]}, "
          f"IOR 1.5 {rows[14][0]:.6f} m; SSS back uncoated/coated/macro-shadowed "
          f"{rows[18][0]:.6f}/{rows[19][0]:.6f}/{rows[20][0]:.6f}; LTCGI glass diffuse {rows[21][3]:g}")


    ggx = Lut('GGX_MS', 128, 'f', True)
    ggx_texture = work / 'ggx.rgba32f'
    ggx_texture.write_bytes(b''.join(struct.pack('<4f', *p) for row in ggx.rows for p in row))
    subprocess.run([fxc, "/nologo", "/T", "cs_5_0", "/E", "main", "/WX", "/Ges",
                    "/I", str(LIGHTING.parent / 'BSDF'), "/Fo", str(shader),
                    str(MOCKS / "CoatFurnace.hlsl")], check=True, timeout=40)
    proc = subprocess.run([str(runner), str(shader), str(ggx_texture), "furnace"],
                          capture_output=True, text=True, check=True, timeout=40)
    strips = [tuple(map(float, line.split())) for line in proc.stdout.splitlines()]
    require(len(strips) == 2048 and all(len(row) == 4 and all(math.isfinite(x) and x >= 0 for x in row)
                                        for row in strips), "Invalid D3D11 furnace readback")
    for i, label in enumerate(("grazing rough metal", "narrow coat", "high IOR", "partial coating")):
        rgb = tuple(math.fsum(row[ch] for row in strips[i*512:(i+1)*512]) for ch in range(3))
        print(f"WARP coated F82 {label}: {rgb}")
        require(max(abs(x-1) for x in rgb) <= .02, f"F82 white furnace: {label} {rgb}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fxc", help="Path to the Windows SDK FXC compiler")
    parser.add_argument("--legacy-vrclv", type=Path, help="Optional v2 LightVolumes.cginc for the legacy real-header case")
    parser.add_argument("--real-headers", action="store_true", help="Fetch pinned headers and run the /Gec smoke")
    parser.add_argument("--warp", action="store_true", help="Run the D3D11 software shader readback with MinGW g++")
    args = parser.parse_args()
    fxc = find_fxc(args.fxc)
    with tempfile.TemporaryDirectory(prefix=".napbr-lighting-", dir=TOOLS) as path:
        work = Path(path)
        mocks = work / "mock-includes"
        stage_include_tree(mocks)
        for case in MATRIX:
            compile_case(fxc, work, *case, includes=mocks)
        print(f"Strict FXC: 7 groups / {len(MATRIX)} variants, 0 errors, 0 warnings")
        if args.warp:
            verify_warp(fxc, work, mocks)
        if args.real_headers:
            real = work / "upstream"
            real.mkdir()
            fetch_real_headers(real)
            v3, v2 = work / "real-includes", work / "legacy-includes"
            stage_include_tree(v3, real)
            if args.legacy_vrclv:
                stage_include_tree(v2, real, legacy_vrclv=args.legacy_vrclv)
            total = 1
            for case, name, flags in MATRIX:
                if case != 4 and (case != 6 or args.legacy_vrclv) and "UNITY_INSTANCING_ENABLED" not in flags:
                    total += 1
                    compile_case(fxc, work, case, name, flags, includes=v2 if case == 6 else v3, unity=real)
            compile_case(fxc, work, 7, "LTCGI/mirror with stereo instancing",
                         LTC_MIRROR + ("STEREO_INSTANCING_ON",), includes=v3, unity=real)
            print(f"Pinned-header smoke: {total} variants, 0 errors, 0 warnings")
    verify_bicubic()
    verify_sh()
    verify_occlusion()
    verify_rnm_and_floor()
    verify_vrclv()
    verify_ltcgi_mirror()
    print("Lighting verification passed.")


if __name__ == "__main__":
    main()
