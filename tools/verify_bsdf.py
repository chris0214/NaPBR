"""CPU optical checks against the shipped EXRs and optional FXC checks.

Usage: python tools/verify_bsdf.py [--fxc PATH] [--compile-only]
The CPU reference is independent of shader execution. A failed threshold
returns exit status 1. The compile harness lives in the system temp directory.
"""

import argparse
from itertools import product
from functools import cache
import math
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
LIBRARY = ROOT / "Packages/com.na.openpbr" / "Shaders" / "Library" / "BSDF"
LUTS = ROOT / "Packages/com.na.openpbr" / "LUTs"
PI = math.pi
C1 = 0.5 - 2 / (3 * PI)
C2 = 2 / 3 - 28 / (15 * PI)
FILM_MATRIX = (
    (3.2404542, -1.5371385, -0.4985314),
    (-0.9692660, 1.8760108, 0.0415560),
    (0.0556434, -0.2040259, 1.0572252),
)
D65 = (0.95047, 1.0, 1.08883)


DRIVER = """
#include "OpenPBR_Evaluate.hlsl"

float4 main(float4 position : SV_Position, float4 q : TEXCOORD0, float4 p : TEXCOORD1) : SV_Target
{
    NaSurfaceInputs s;
    InitNaSurfaceInputs(s);
    s.baseColor = float4(saturate(p.xyz), 1.0);
    s.baseMetalness = saturate(p.w);
    s.baseDiffuseRoughness = saturate(p.x);
    s.specularRoughness = saturate(q.w);
    s.specularAnisotropy = p.z;
    s.coatWeight = saturate(q.z);
    s.coatNormalTS = normalize(float3(p.xy, 1.0));
    s.coatAnisotropy = q.w;
    s.coatRoughness = p.z;
    s.thinFilmWeight = saturate(p.y);
    s.thinFilmThickness = 800.0 * saturate(p.x);
    s.fuzzWeight = saturate(p.z);
    s.subsurfaceWeight = saturate(q.y);
    s.transmissionWeight = saturate(p.w);
    s.transmissionDispersion = saturate(q.w);
    s.thinWalled = q.w > 0.5;
    s.glintWeight = saturate(p.x);
    s.emissionLuminance = saturate(q.x);
    NaGeometryContext g = (NaGeometryContext)0;
    g.viewDirWS = normalize(float3(q.xy, 1.0));
    g.geometricNormalWS = normalize(float3(p.xy * 0.2, 1.0));
    g.normalWS = normalize(float3(q.xy * 0.2, 1.0));
    g.tangentWS = float3(1, 0, 0);
    g.bitangentWS = float3(0, 1, 0);
    g.uv0 = p.xy;
    g.ddxUV0 = ddx_fine(g.uv0);
    g.ddyUV0 = ddy_fine(g.uv0);
    g.curvature = saturate(q.x);
    NaBSDFContext bsdf = PrepareNaBSDFContext(s, g);
    NaDirectLight light = (NaDirectLight)0;
    light.surfaceVisibility = 1.0;
    light.direction = normalize(float3(q.yz, p.y));
    light.color = 1.0.xxx;
    light.attenuation = 1.0;
    light.visibility = 1.0;
    light.lightSpreadSq = saturate(p.w) * 0.1;
    NaShadingResult direct = EvaluateOpenPBR_Direct(s, g, bsdf, light);
    NaIndirectEnv env = (NaIndirectEnv)0;
    env.diffuseAO = 1.0;
    env.diffuseIrradiance = saturate(q.xyz);
    env.backDiffuseIrradiance = saturate(p.xyz);
    NaShadingResult indirect = EvaluateOpenPBR_Indirect(s, g, bsdf, env, q.xyz, p.xyz,
        q.zxy, p.yzx, q.yzx, 1.0.xxx, 1.0);
    float3 extra = EvaluateOpenPBR_DirectSpecularOnly(s, g, bsdf, light);
    extra += EvaluateOpenPBR_Emission(s, g, bsdf);
#if NA_HAS_TRANSMISSION
    float3 refraction;
    float distance;
    ComputeSolidRefractionRay(g.viewDirWS, g.normalWS, bsdf.transmissionIOR.y, p.x, refraction, distance);
    extra += (refraction + EvaluateBeerLambertTransmittance(bsdf.transmissionAbsorption, distance))
             * ComputeTransmissionBlurRadius(bsdf.basePerceptualRoughness, distance);
#endif
    return float4(NaTotalRadiance(direct) + NaTotalRadiance(indirect) + extra, indirect.reflectivity);
}
"""


def compile_matrix(fxc):
    features = ("COAT COAT_NORMAL THINFILM FUZZ ANISOTROPY SSS TRANSMISSION "
                "THIN_WALLED DISPERSION GLINT EMISSION WETNESS").split()
    matrix = {
        "default": (),
        "all": features,
        "coat-film": ("COAT", "THINFILM"),
        "fuzz-sss": ("FUZZ", "SSS"),
        "glint-aniso": ("GLINT", "ANISOTROPY"),
        "transmission-dispersion": ("TRANSMISSION", "DISPERSION"),
    }
    passed = True
    with tempfile.TemporaryDirectory(prefix="napbr-bsdf-") as directory:
        directory = Path(directory)
        driver = directory / "bsdf_driver.hlsl"
        driver.write_text(DRIVER, encoding="ascii")
        for name, enabled in matrix.items():
            args = [
                fxc, "/nologo", "/T", "ps_5_0", "/E", "main", "/WX", "/Ges",
                "/I", str(LIBRARY), "/D", "SHADER_API_D3D11=1", "/D", "SHADER_TARGET=50",
                "/Fo", str(directory / f"{name}.cso"),
            ]
            for feature in enabled:
                args.extend(("/D", f"_OPENPBR_{feature}=1"))
            result = subprocess.run([*args, str(driver)], capture_output=True, text=True, errors="replace")
            passed &= result.returncode == 0
            print(f"FXC {'PASS' if result.returncode == 0 else 'FAIL'} {name}", flush=True)
            if result.returncode:
                print(result.stdout + result.stderr, flush=True)
    return passed


def sat(x):
    return max(0.0, min(1.0, x))


def mix(a, b, w):
    return a + (b - a) * w


def smooth(lo, hi, x):
    t = sat((x - lo) / (hi - lo))
    return t * t * (3 - 2 * t)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def normalize(v):
    length = math.sqrt(dot(v, v))
    return tuple(x / length for x in v)


class Lut:
    """Uncompressed scanline EXR with the NaPBR channel and Y convention."""

    def __init__(self, name, size, fmt, centers):
        self.centers = centers
        self.size = size
        path = LUTS / f"LUT_NaOpenPBR_{name}.exr"
        data = path.read_bytes()
        assert struct.unpack_from("<II", data) == (20000630, 2), path
        offset = 8
        attributes = {}
        while data[offset]:
            delimiter = data.index(0, offset)
            key = data[offset:delimiter]
            offset = data.index(0, delimiter + 1) + 1
            length, = struct.unpack_from("<I", data, offset)
            offset += 4
            attributes[key] = data[offset:offset + length]
            offset += length
        assert attributes[b"compression"] == b"\0", path
        assert struct.unpack("<4i", attributes[b"dataWindow"]) == (0, 0, size - 1, size - 1), path
        channels = attributes[b"channels"]
        for i, name in enumerate(b"ABGR"):
            assert channels[i * 18:i * 18 + 2] == bytes((name, 0)), path
            assert struct.unpack_from("<I", channels, i * 18 + 2)[0] == (1 if fmt == "e" else 2), path
        self.rows = []
        for y in range(size - 1, -1, -1):
            scan, = struct.unpack_from("<Q", data, offset + 1 + y * 8)
            assert struct.unpack_from("<II", data, scan) == (y, 4 * size * struct.calcsize(fmt)), path
            raw = struct.unpack_from(f"<{4 * size}{fmt}", data, scan + 8)
            assert all(math.isfinite(x) for x in raw), path
            self.rows.append([tuple(raw[c * size + x] for c in (3, 2, 1, 0)) for x in range(size)])
        print(f"EXR {path.name} {size}x{size}, all finite", flush=True)

    def coordinate(self, v):
        max_coord = self.size - 1
        x = max(0, min(max_coord, v * self.size - 0.5 if self.centers else v * max_coord))
        i = int(x)
        return i, min(i + 1, max_coord), x - i

    def sample(self, u, v):
        x0, x1, x = self.coordinate(u)
        y0, y1, y = self.coordinate(v)
        lo, hi = self.rows[y0], self.rows[y1]
        return tuple(mix(mix(a, b, x), mix(c, d, x), y)
                     for a, b, c, d in zip(lo[x0], lo[x1], hi[x0], hi[x1]))

    def cosine_moments(self, channel):
        # Exact integral of the clamped linear reconstruction along NoV.
        assert self.centers
        n = self.size
        return [(sum((2 * i + 1) * row[i][channel] for i in range(n))
                 + (row[0][channel] - row[-1][channel]) / 12) / n ** 2 for row in self.rows]


def source_fits():
    shader = (LIBRARY / "BSDF_Fresnel.hlsl").read_text(encoding="utf-8")
    result = []
    for name, ideal in (("B", 1 / 21), ("C", 1 / 126)):
        text = re.search(rf"NA_GGX_{name}_AVG_FIT\[9\]\s*=\s*\{{([^}}]+)\}}", shader)[1]
        coeff = [float(x) for x in text.split(",")]
        correction = float(re.search(rf"NA_GGX_{name}_AVG_FIT\)\s*-\s*([.\d]+)", shader)[1])

        def fit(r, coeff=coeff, ideal=ideal, correction=correction):
            if r == 0:
                return ideal
            x = 2 * r - 1
            after, next_value = 0, 0
            for a in reversed(coeff[1:]):
                after, next_value = next_value, 2 * x * next_value - after + a
            return max(0, x * next_value - after + coeff[0] - correction * (1 - r) ** 4)

        result.append(fit)
    return result


def f0_from_ior(eta):
    return ((eta - 1) / (eta + 1)) ** 2


def fms(f_avg, e_avg):
    return f_avg * f_avg * e_avg / max(1e-5, 1 - f_avg * (1 - e_avg))


def b_avg_fresnel(f0):
    return (20 * f0 + 1) / 21


def directional_ggx(lut, mu, r):
    a, b, e, c = lut.sample(mu, r)
    if mu < .02 and r < .30:
        h = r*r / max(1e-8, r*r + sat(mu))
        loss = h*h*(1-h) / (1.524466 - 4.463662*h + 7.426976*h*h)
        b = mix(b, max(0, 1-loss-a), sat(128*(.02-mu))*sat(10*(.30-r)))
    return a, b, e, c


def ibl_spec(lut, no_v, roughness, f0):
    a, b, e, _ = directional_ggx(lut, no_v, roughness)
    return sat(f0 * a + b + fms(b_avg_fresnel(f0), e) * max(0, 1 - a - b))


def avg_spec(bfit, roughness, e, f0):
    b = bfit(roughness)
    return sat(f0 * max(0, e - b) + b + fms(b_avg_fresnel(f0), e) * (1 - e))


def eon_e(mu, roughness):
    x = 1 - mu
    g = x * (0.0571085289 + x * (0.491881867 + x * (-0.332181442 + x * 0.0714429953)))
    return min(1, (1 + roughness * g) / (1 + roughness * C1))


def eon_avg(roughness):
    return (1 + C2 * roughness) / (1 + C1 * roughness)


def sample_disk(count):
    for i in range(count):
        x = i
        inv = 0
        for _ in range(count.bit_length() - 1):
            inv = (inv << 1) | (x & 1)
            x >>= 1
        r = math.sqrt((i + 0.5) / count)
        p = 2 * PI * inv / count
        yield r * math.cos(p), r * math.sin(p)


def vndf_reflections(mu, roughness, disk):
    """Heitz GGX samples with the Smith G2/G1 integration weight."""
    alpha = max(0.000625, roughness * roughness)
    vx = math.sqrt(1 - mu * mu)
    stretch = math.hypot(alpha * vx, mu)
    x, z = alpha * vx / stretch, mu / stretch
    s = (1 + z) / 2
    for dx, dy in disk:
        t2 = (1 - s) * math.sqrt(1 - dx * dx) + s * dy
        nz = math.sqrt(max(0, 1 - dx * dx - t2 * t2))
        hx = alpha * (-z * t2 + x * nz)
        hy = alpha * dx
        hz = max(0, x * t2 + z * nz)
        norm = 1 / math.sqrt(hx * hx + hy * hy + hz * hz)
        hz *= norm
        voh = sat(vx * hx * norm + mu * hz)
        no_l = 2 * voh * hz - mu
        if no_l > 0:
            sl = math.sqrt(alpha * alpha + (1 - alpha * alpha) * no_l * no_l)
            weight = no_l * (mu + stretch) / (no_l * stretch + mu * sl)
            yield no_l, weight, voh


def coat_lobe_spread(roughness):
    return smooth(0, 1, roughness)


@cache
def coat_residual(r, c, f0):
    """Independent scalar evaluation of the fitted symmetric transport basis."""
    alpha = r * r
    a = .31117 + .73954*r - .94050*c + .17952*alpha - .06452*f0
    b = -.79913 - 2.72271*r + 2.82107*c + .06270*alpha + .06452*f0
    d = .87781 + 1.64765*r - 2.19658*c
    z = -.11991 - 1.06434*r + 1.87493*alpha - .43282*r*c + .449*c + .17680*c*c - .86191*r**3
    g = -.08440 + .09772*c + .26167*r - .16803*alpha - .19876*f0

    def residual(mu, energy):
        h = alpha / (alpha + mu + .01)
        return h * (1-mu)**2 * (a + h*(b + h*d) + .08*z/(mu+.08) + g*energy)
    return residual


def coat_specular_transmission(e_view, e_light, e_avg, spread, correction, weight=1):
    e_internal = mix(math.sqrt(e_view * e_light), e_avg, spread)
    return (1 - e_view) * (1 - e_light) / max(1e-4, 1 - e_internal) * max(0, 1 + weight*correction)


def direct_furnace(ggx, bfit, disk, views, roughnesses, spread_for_roughness=coat_lobe_spread):
    # Precompute the 1D ratios needed in the hemisphere integration. The
    # azimuthal integral of EON's signed dot term has a closed form.
    worst = {}
    mu_samples = [(i + 0.5) / 1024 for i in range(1024)]

    @cache
    def spec_lut(r, f0):
        vals = [ibl_spec(ggx, i / 1024, r, f0) for i in range(1025)]
        return vals, avg_spec(bfit, r, ggx.sample(0.5, r)[2], f0)

    def read(values, mu):
        x = max(0, min(1024, mu * 1024))
        i = min(1023, int(x))
        return mix(values[i], values[i + 1], x - i)

    def record(name, amount, *case):
        err = abs(1 - amount)
        if name not in worst or err > worst[name][0]:
            worst[name] = err, amount, case

    @cache
    def spec_to_table(mu, roughness):
        return [(l, w, (1 - h) ** 5) for l, w, h in vndf_reflections(mu, roughness, disk)]

    def spec_energy(samples, f0, attenuation):
        return math.fsum(w * mix(f0, 1, fresnel) * attenuation(l) for l, w, fresnel in samples) / len(disk)

    @cache
    def missing_ggx_at_incoming_angles(r):
        return [max(0, 1 - sum(directional_ggx(ggx, l, r)[:2])) for l in mu_samples]

    coatings = [(r, eta, f0_from_ior(eta), spec_lut(r, f0_from_ior(eta)))
                for r in roughnesses for eta in (1.5, 2.5)]
    for mu in views:
        # GGX samples depend on this view. Release them before the next view.
        spec_to_table.cache_clear()
        for eon_r in (0, 0.5, 1):
            avg = eon_avg(eon_r)
            eon_weights = [
                2 * l / 1024 * ((1 + eon_r * math.sqrt((1 - mu * mu) * (1 - l * l))
                                * (1 / max(l, mu) - 1) / PI) / (1 + C1 * eon_r)
                                + (1 - eon_e(mu, eon_r)) * (1 - eon_e(l, eon_r)) / max(1e-7, 1 - avg))
                for l in mu_samples
            ]
            record("EON", sum(eon_weights), mu, eon_r)
            for r in roughnesses:
                e = directional_ggx(ggx, mu, r)
                missing = max(0, 1 - e[0] - e[1])
                samples = spec_to_table(mu, r)
                if eon_r == 0:
                    metal = spec_energy(samples, 1, lambda _: 1) + missing
                    record("white F82 / white Thin-Film mirror", metal, mu, r)
                for eta in (1.5, 2.0, 2.5):
                    f0 = f0_from_ior(eta)
                    e_lights, e_avg = spec_lut(r, f0)
                    t_v = 1 - ibl_spec(ggx, mu, r, f0)
                    value = spec_energy(samples, f0, lambda _: 1) + fms(b_avg_fresnel(f0), e[2]) * missing
                    value += t_v / (1 - e_avg) * sum(w * (1 - read(e_lights, l)) for l, w in zip(mu_samples, eon_weights))
                    record("dielectric + EON", value, mu, r, eta, eon_r)
                    if r == 1 and eta == 2.5:
                        record("dielectric IOR 2.5, roughness 1", value, mu, eon_r)

            # Include mismatched roughness: the coat convolution is applied to
            # each base, even at the challenging near-mirror limit.
            if eon_r != 0:
                continue
            for coat_r, coat_ior, coat_f0, (coat_e_lights, coat_e_avg) in coatings:
                coat_e_view = ibl_spec(ggx, mu, coat_r, coat_f0)
                coat_e_in = [read(coat_e_lights, l) for l in mu_samples]
                coat_t_diffuse = [(1 - coat_e_view) * (1 - e_light) / (1 - coat_e_avg) for e_light in coat_e_in]
                csamples = spec_to_table(mu, coat_r)
                ca, cb, ce, _ = directional_ggx(ggx, mu, coat_r)
                coat_spec = spec_energy(csamples, coat_f0, lambda _: 1)
                coat_spec += fms(b_avg_fresnel(coat_f0), ce) * max(0, 1 - ca - cb)
                coat_integral = sum(2 * l * t for l, t in zip(mu_samples, coat_t_diffuse)) / 1024
                record("coat + white Lambert", coat_spec + coat_integral, mu, coat_r, coat_ior)
                for base_r in roughnesses:
                    alpha = min(1, (2 * max(coat_r ** 2, 0.000625) ** 4
                                    + max(base_r ** 2, 0.000625) ** 4) ** 0.25)
                    r = math.sqrt(alpha)
                    samples = spec_to_table(mu, r)
                    a, b, e, _ = directional_ggx(ggx, mu, r)
                    missing = max(0, 1 - a - b)
                    spread = spread_for_roughness(r)
                    residual = coat_residual(r, coat_r, coat_f0)
                    out_term = residual(mu, coat_e_view)

                    def transport(l, incoming):
                        return coat_specular_transmission(coat_e_view, incoming, coat_e_avg, spread,
                                                          out_term + residual(l, incoming))

                    missing_integral = sum(2 * l * di * transport(l, e_light)
                                           for l, di, e_light in zip(mu_samples, missing_ggx_at_incoming_angles(r), coat_e_in))
                    ms = missing / (1 - e) * missing_integral / 1024 if e < 1 else 0
                    weighted_samples = [(w * transport(l, read(coat_e_lights, l)), fresnel) for l, w, fresnel in samples]
                    ss_metal = math.fsum(w for w, _ in weighted_samples) / len(disk)
                    ss_schlick = math.fsum(w * fresnel for w, fresnel in weighted_samples) / len(disk)
                    metal = coat_spec + ss_metal + ms
                    record("coat + white F82", metal, mu, coat_r, coat_ior, base_r)
                    if (mu, coat_r, coat_ior, base_r) == (.005, .25, 1.5, 1):
                        record("grazing coat + rough F82 regression", metal, mu, coat_r, coat_ior, base_r)
                    if coat_r == 0.025 and base_r == 0.025 and mu in (0.1, 0.5, 1):
                        record("smooth coat + smooth white F82", metal, mu, coat_ior)
                    if coat_r == 1 and coat_ior == 2.5:
                        record("coat IOR 2.5, roughness 1 + white F82", metal, mu, base_r)
                    for base_ior in (1.5, 2.5):
                        f0 = f0_from_ior(base_ior / coat_ior)
                        e_lights, e_avg = spec_lut(r, f0)
                        contrast = smooth(0, .02, abs(base_ior / coat_ior - 1))
                        base_spec = contrast * (mix(ss_schlick, ss_metal, f0) + fms(b_avg_fresnel(f0), e) * ms)
                        base_diff = (1 - contrast * ibl_spec(ggx, mu, r, f0)) / (1 - contrast * e_avg) * sum(
                            w * t * (1 - contrast * read(e_lights, l)) for l, w, t in zip(mu_samples, eon_weights, coat_t_diffuse))
                        diel = coat_spec + base_spec + base_diff
                        record("coat + white dielectric", diel, mu, coat_r, coat_ior, base_r, base_ior)
                        if coat_r == 0.025 and base_r == 0.025 and mu in (0.1, 0.5, 1):
                            record("smooth coat + smooth white dielectric", diel, mu, coat_ior, base_ior)
                        if coat_r == 1 and coat_ior == 2.5:
                            record("coat IOR 2.5, roughness 1 + white dielectric", diel, mu, base_r, base_ior)
    return worst


def verify_polished_coat(ggx, bfit, check):
    # Between the first two GGX texels, partial coats expose the underlying
    # metal lobe. Integrate both layers rather than assuming unit substrate.
    disk = tuple(sample_disk(16384))
    for mu, c, base, eta, weight in ((.00703,.025,.0405,1.25,.3), (.005,.03,.032,1.5,.15),
                                      (.0063,.0446,.4925,2.94,1), (.037,.32,.57,2.3,1),
                                      (.43,.32,.57,1.5,.47), (.25,.14,.28,1.5,1)):
        r = min(1,(2*weight*c**8+base**8)**.125)
        f0 = f0_from_ior(eta)
        ca,cb,ce,_ = directional_ggx(ggx,mu,c)
        spec = math.fsum(w*mix(f0,1,(1-h)**5) for _,w,h in vndf_reflections(mu,c,disk))/len(disk)
        spec += fms(b_avg_fresnel(f0),ce)*max(0,1-ca-cb)
        ev = weight*ibl_spec(ggx,mu,c,f0)
        avg = weight*avg_spec(bfit,c,ce,f0)
        residual = coat_residual(r,c,f0)
        view_term = residual(mu,ev)

        def trans(l):
            el = weight*ibl_spec(ggx,l,c,f0)
            return coat_specular_transmission(ev,el,avg,coat_lobe_spread(r),view_term+residual(l,el),weight)

        ss = math.fsum(w*trans(l) for l,w,_ in vndf_reflections(mu,r,disk))/len(disk)
        a,b,e,_ = directional_ggx(ggx,mu,r)
        incoming = ((i+.5)/8192 for i in range(8192))
        integral = math.fsum(2*l*trans(l)*max(0,1-sum(directional_ggx(ggx,l,r)[:2])) for l in incoming)/8192
        ms = max(0,1-a-b)*integral/(1-e) if e<1 else 0
        energy = weight*spec+ss+ms
        check(abs(energy-1) <= .02, f"coated F82 supplemental energy {energy:.8f} at {(mu,c,base,eta,weight)}")


def reciprocity(ggx, bfit):
    errors = [0.0] * 4
    for roughness in (0.025, 0.3, 0.7, 1):
        alpha = roughness ** 2
        for v in (0.001, 0.05, 0.2, 0.5, 1):
            for l in (0.001, 0.07, 0.45, 0.8, 1):
                def evaluate(mu_o, mu_i):
                    V = (math.sqrt(1 - mu_o * mu_o), 0, mu_o)
                    L = (0, math.sqrt(1 - mu_i * mu_i), mu_i)
                    H = normalize(tuple(a + b for a, b in zip(V, L)))
                    # Check the BRDF before either direction's cosine.
                    voh = math.sqrt(sat(0.5 * (1 + dot(V, L))))
                    d = (alpha / (H[0] ** 2 + H[1] ** 2 + (alpha * H[2]) ** 2)) ** 2 / PI
                    smith = 0.5 / (mu_i * math.sqrt(alpha ** 2 + (1 - alpha ** 2) * mu_o ** 2)
                                   + mu_o * math.sqrt(alpha ** 2 + (1 - alpha ** 2) * mu_i ** 2))
                    out_a, out_b, e, _ = directional_ggx(ggx, mu_o, roughness)
                    in_a, in_b, ei, _ = directional_ggx(ggx, mu_i, roughness)
                    e = (e + ei) / 2
                    kernel = max(0, 1 - out_a - out_b) * max(0, 1 - in_a - in_b) / (PI * (1 - e)) if e < 1 else 0
                    eon = (1 + (-mu_o * mu_i)) / (PI * (1 + C1))
                    eon += (1 - eon_e(mu_o, 1)) * (1 - eon_e(mu_i, 1)) / (PI * (1 - eon_avg(1)))
                    f0 = f0_from_ior(2.5)
                    e_view = ibl_spec(ggx, mu_o, roughness, f0)
                    e_light = ibl_spec(ggx, mu_i, roughness, f0)
                    e_avg = avg_spec(bfit, roughness, e, f0)
                    T = (1 - e_view) * (1 - e_light) / (1 - e_avg)
                    residual = coat_residual(roughness, roughness, f0)
                    Tspec = coat_specular_transmission(e_view, e_light, e_avg, coat_lobe_spread(roughness),
                                                       residual(mu_o, e_view) + residual(mu_i, e_light))
                    fr = d * smith * mix(f0, 1, (1 - voh) ** 5) + kernel * fms(b_avg_fresnel(f0), e)
                    f82 = sat(mix(0.8, 1, (1 - voh) ** 5) - 2 * voh * (1 - voh) ** 6)
                    metal = d * smith * f82 + kernel * fms(b_avg_fresnel(0.8) - 2 / 126, e)
                    diel = fr + T * eon
                    return metal, diel, fr + Tspec * metal, fr + Tspec * fr + (T * eon) * T

                for i, (x, y) in enumerate(zip(evaluate(v, l), evaluate(l, v))):
                    errors[i] = max(errors[i], abs(x - y))
    return errors


def film_sensitivity(opd, phase_shift):
    phase = 2 * PI * opd * 1e-9
    variance = (4.3278e9, 9.3046e9, 6.6121e9)
    positions = (1.6810e6, 1.7953e6, 2.2084e6)
    amplitude = [a * math.sqrt(2 * PI * v) for a, v in zip((5.4856e-13, 4.4201e-13, 5.2481e-13), variance)]
    amplitude_x = 9.7470e-14 * math.sqrt(2 * PI * 4.5282e9)
    xyz = [a * math.cos(p * phase + s) * math.exp(-phase * phase * v)
           for a, p, s, v in zip(amplitude, positions, phase_shift, variance)]
    xyz[0] += amplitude_x * math.cos(2.2399e6 * phase + phase_shift[0]) * math.exp(-4.5282e9 * phase * phase)
    amplitude[0] += amplitude_x
    xyz = [x * d / a for x, d, a in zip(xyz, D65, amplitude)]
    return tuple(dot(row, xyz) / dot(row, D65) for row in FILM_MATRIX)


def film(outside, n_film, mu, thickness, substrate):
    eta = mix(outside, n_film, smooth(0, 30, thickness))
    inside = 1 - (outside / eta) ** 2 * (1 - mu * mu)
    if thickness == 0:
        return tuple(mix(f0_from_ior(n / outside), 1, (1 - mu) ** 5) for n in substrate)
    if inside <= 0:
        return (1, 1, 1)
    mu2 = math.sqrt(inside)
    r12 = mix(f0_from_ior(eta / outside), 1, (1 - mu) ** 5) * smooth(0, 0.01, abs(eta / outside - 1))
    r23 = [mix(f0_from_ior(n / eta), 1, (1 - mu2) ** 5) * smooth(0, 0.01, abs(n / eta - 1)) for n in substrate]
    phi = [(0 if outside < eta else PI) + (PI if eta < n else 0) for n in substrate]
    ratio = [min(0.9999, max(1e-5, r12 * r)) for r in r23]
    rs = [(1 - r12) ** 2 * r / (1 - q) for r, q in zip(r23, ratio)]
    result = [r12 + r for r in rs]
    opd = 2 * eta * thickness * mu2
    for m in (1, 2):
        spectrum = [x * (-1 if m == 1 and abs(p - PI) < 0.5 * PI else 1)
                    for x, p in zip(film_sensitivity(m * opd, (0, 0, 0)), phi)]
        result = [x + 2 * (r - (1 - r12)) * min(q, r12 * reflectance) ** (0.5 * m) * y
                  for x, r, q, reflectance, y in zip(result, rs, ratio, r23, spectrum)]
    return tuple(map(sat, result))


def verify_film():
    zero = film_sensitivity(0, (0, 0, 0))
    normal = film(1.5, 1.4, 1, 0, (2.25,) * 3)[0]
    continuity = 0
    for base, substrate, mu in (((0.04,) * 3, (2.25,) * 3, 1), ((0.11, 0.3, 0.6), (2, 3, 5), 0.57),
                                ((0.02, 0.02, 0.02), (1.437, 1.451, 1.462), 0.7)):
        values = [tuple(mix(x, y, smooth(0, 30, t / 512))
                        for x, y in zip(base, film(1.5, 1.4, mu, t / 512, substrate))) for t in range(15361)]
        assert values[0] == base
        continuity = max(continuity, max(abs(x - y) for a, b in zip(values, values[1:]) for x, y in zip(a, b)))
    colors = [film(1, 1.45, 0.6, t, (1.33,) * 3) for t in range(200, 801, 10)]
    hue_changes = len({c.index(max(c)) for c in colors})
    print(f"Film sensitivity zero {zero}, coated dielectric R0={normal:.8f}, max 0–30 nm step={continuity:.3g}, "
          f"dominant RGB channels at 200–800 nm={hue_changes}", flush=True)
    return max(abs(1 - q) for q in zero) < 1e-6 and abs(normal - 0.04) < 1e-8 and continuity < 1e-4 and hue_changes == 3


def verify_fuzz(fuzz):
    # Integrate in physical (NoL, phi) space. Increase resolution in proportion
    # to the lower singular value of the most grazing test lobe.
    errors = []
    probe = None
    for view, r in ((0.05, 0.4), (0.5, 0.5), (1, 0.8), (0, 0), (1, 1), (0.25, 0.05)):
        a, b, e, _ = fuzz.sample(view, r)
        if e <= 1e-6:
            continue
        n = max(512, math.ceil(24 / a))
        phis = [math.cos(2 * PI * (j + 0.5) / 256) for j in range(256)]
        mass = 0
        for i in range(n):
            z = (i + 0.5) / n
            t = math.sqrt(1 - z * z)
            base = a * a * t * t + (1 + b * b) * z * z
            shear = 2 * a * b * z * t
            mass += sum(z * a * a / (base + shear * c) ** 2 for c in phis)
        measured = 2 * e * mass / (n * len(phis))
        errors.append(abs(measured / e - 1))
        if view == 0.5:
            probe = measured, e
    print(f"Fuzz physical hemisphere relative max error={max(errors):.5%}, integral/LUT at .5/.5={probe}", flush=True)
    return max(errors) < 0.02


def glint_ellipse(dx, dy):
    scale = max(map(abs, dx + dy))
    if scale <= 1e-12:
        return None
    dx, dy = [q / scale for q in dx], [q / scale for q in dy]
    det = abs(dx[0] * dy[1] - dx[1] * dy[0])
    if det * scale * scale <= 1e-12:
        return None
    a, c = dx[0] ** 2 + dy[0] ** 2, dx[1] ** 2 + dy[1] ** 2
    b = dx[0] * dx[1] + dy[0] * dy[1]
    delta = (a - c) / 2
    D = math.hypot(delta, b)
    major = math.sqrt((a + c) / 2 + D)
    axis = (1, 0)
    if D > 1e-10:
        first, second = (D + delta, b), (b, D - delta)
        axis = normalize(max((first, second), key=lambda p: dot(p, p)))
        if axis[0] < 0:
            axis = tuple(-x for x in axis)
    return axis, scale * major, scale * det / major


def glint_hash(x, y):
    mask = 0xffffffff
    x, y = (x * 1664525 + 1013904223) & mask, (y * 1664525 + 1013904223) & mask
    x = (x + y * 1664525) & mask
    y = (y + x * 1664525) & mask
    x ^= x >> 16
    y ^= y >> 16
    x = (x + y * 1664525) & mask
    y = (y + x * 1664525) & mask
    return x, y


def glint_jitter(cell_s, cell_a, level, salt):
    u = glint_hash(*cell_s)
    v = glint_hash(cell_a[0] ^ level, cell_a[1] ^ salt)
    return tuple((q >> 8) / 16777216 for q in glint_hash(u[0] ^ v[0], u[1] ^ v[1]))


def glint_cdf(z):
    t = 1 / (1 + 0.2316418880 * abs(z))
    polynomial = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741
                     + t * (-1.453152027 + t * 1.061405429))))
    tail = 0.5 * polynomial * math.exp(-0.5 * z * z)
    return tail if z < 0 else 1 - tail


def glint_mass(center, stdev, lo, hi):
    return math.prod(max(0, glint_cdf((h - c) / s) - glint_cdf((l - c) / s))
                     for c, s, l, h in zip(center, stdev, lo, hi))


def glint_level(angular, sigma, uv, axes, density, level):
    ra, rs = 2 ** level, math.sqrt(density) / 2 ** level
    ca = tuple(min(ra - 1, max(1, round(x * ra))) for x in angular)
    cs = tuple(round(x * rs) for x in uv)
    total_a = max(1e-12, glint_mass(angular, (sigma, sigma), (0, 0), (1, 1)))
    explicit_a = glint_mass(angular, (sigma, sigma), [(x-1)/ra for x in ca], [(x+1)/ra for x in ca])
    explicit_s = glint_mass(uv, axes, [(x-1)/rs for x in cs], [(x+1)/rs for x in cs])
    probability = 1 / (4 * PI * PI * sigma * sigma * axes[0] * axes[1] * density * total_a)
    summed = 0
    for a in range(4):
        cell_a = (ca[0] + (a & 1) - 1, ca[1] + (a >> 1) - 1)
        for s in range(4):
            cell_s = (cs[0] + (s & 1) - 1, cs[1] + (s >> 1) - 1)
            ap = [(x + y) / ra for x, y in zip(cell_a, glint_jitter(cell_s, cell_a, level, 1))]
            sp = [(x + y) / rs for x, y in zip(cell_s, glint_jitter(cell_s, cell_a, level, 2))]
            a2 = sum(((x - y) / sigma) ** 2 for x, y in zip(angular, ap))
            s2 = sum(((x - y) / sd) ** 2 for x, y, sd in zip(uv, sp, axes))
            summed += math.exp(-0.5 * (a2 + s2))
    return mix(1, sat(1 - explicit_a * explicit_s / total_a) + probability * summed, min(1, 31 / (16 * probability)))


def glint_ratio(angular, sigma, uv, footprint, density):
    if footprint is None:
        return 1
    axis, major, minor = footprint
    lod = math.log2(max(1e-12, math.sqrt(density) * major)) + 2
    fade = smooth(1, 2, lod) * (1 - smooth(11, 12, lod)) * smooth(1e-12, 4e-12, major * minor)
    if fade <= 0:
        return 1
    uv = (dot(uv, axis), dot(uv, (-axis[1], axis[0])))
    level = math.floor(lod)
    args = angular, sigma, uv, (major, minor), density
    return mix(1, mix(glint_level(*args, level), glint_level(*args, level+1), lod-level), fade)


def verify_glint():
    density = 4096
    footprints = {
        "isotropic": ((0.024, 0), (0, 0.024)),
        "elongated": ((0.07, 0.012), (0, 0.000025)),
        "mirrored": ((0.024, 0), (0, -0.024)),
        "zero": ((0, 0), (0, 0)),
        "near degenerate": ((0.024, 0), (0, 1e-11)),
        "LOD1 below": ((0.00780, 0), (0, 0.00780)),
        "LOD1 above": ((0.00783, 0), (0, 0.00783)),
        "LOD2 below": ((0.01562, 0), (0, 0.01562)),
        "LOD2 above": ((0.01563, 0), (0, 0.01563)),
    }
    error, peak, invalid = 0, 0, 0
    points = [((i * 0.7548776662 % 1) * 32, (i * 0.5698402910 % 1) * 32) for i in range(8192)]
    for name, pair in footprints.items():
        ellipse = glint_ellipse(*pair)
        for angular in ((0.019, 0.5), (0.24, 0.5), (0.5, 0.5)):
            ratios = [glint_ratio(angular, 0.09, uv, ellipse, density) for uv in points]
            invalid += sum(not math.isfinite(q) for q in ratios)
            mean = math.fsum(ratios) / len(ratios)
            error = max(error, abs(1 - mean))
            peak = max(peak, max(ratios))
            if name in ("zero", "near degenerate"):
                assert min(ratios) == max(ratios) == 1
    continuity = 0
    for boundary in (1, 2):
        jump = 1e-5
        before, after = [glint_ellipse((a, 0), (0, a)) for a in
                         [2 ** (boundary - 2 - jump) / 64, 2 ** (boundary - 2 + jump) / 64]]
        continuity = max(continuity, max(abs(glint_ratio((0.24, 0.5), 0.09, p, before, density)
                                            - glint_ratio((0.24, 0.5), 0.09, p, after, density)) for p in points[:128]))
    print(f"Glint nonfinite={invalid}, peak/D_GGX={peak:.5f}, max spatial mean error={error:.5%}, "
          f"max LOD boundary jump={continuity:.5g}", flush=True)
    return invalid == 0 and error < 0.02 and peak <= 32 and continuity < 0.01


def verify_sss(sss, ggx, bfit, check):
    # Integrate the shipped half-float LUT's bilinear reconstruction over the
    # full sphere: dOmega/pi = 2 d(NoL). Trapezoids are exact at row knots.
    row_energy = [4 * (math.fsum(p[0] for p in row) - .5 * (row[0][0] + row[-1][0])) / (sss.size - 1)
                  for row in sss.rows]
    forward = max(1.0, max(row_energy))  # analytic Lambert at v=0
    check(min(row_energy) > .9999 and forward <= 1 + 1e-12, f'SSS sphere min/max {min(row_energy):.9f}/{forward:.9f}')
    check(all(row[0][1] == 0 and row[-1][1] == 1 and all(a[1] <= b[1] for a,b in zip(row,row[1:]))
              and all(p[2:] == (1,1) for p in row) for row in sss.rows), "SSS G endpoints, monotonic, B=A=1")
    for name, scale, radius, depth, order in (("jade", 5.5, (.2,1,.45), 3.2, (1,2,0)),
                                               ("skin", 2.4, (1,.26,.13), 2.2, (0,1,2))):
        v = [math.sqrt(u/(u+.15)) for u in (.01*scale*c for c in radius)]
        a,b,c = order
        for x, k in ((.5,0), (.25,1)):
            rgb = tuple(sss.sample(x,t)[k] for t in v)
            check(rgb[a] > rgb[b] > rgb[c] > (0 if k == 0 else x), f"{name} RGB channel {k}: {rgb}")
        thin, thick = [[math.exp(-t*depth/max(r/max(radius),.05)) for r in radius] for t in (.01,1)]
        check(all(0 <= y < x <= 1 for x,y in zip(thin,thick)) and thick[a] > thick[b] > thick[c],
              f"{name} Beer thin/thick {thin}/{thick}")

    # Integrate the rotated back lobe on world-space directions, including
    # grazing views and the maximum distortion. Also bound the exact integral.
    sphere = []
    for i in range(16384):
        z = 1 - (i + .5) * 2 / 16384
        phi = i * math.pi * (3 - math.sqrt(5))
        r = math.sqrt(1 - z*z)
        sphere.append((r * math.cos(phi), r * math.sin(phi), z))
    err = 0
    for mu in (.005, .2, .5, 1):
        for distortion in (0, .25, 1):
            axis = normalize((-math.sqrt(1-mu*mu), 0, -mu-distortion))
            cosine = [max(0, dot(axis, L)) for L in sphere]
            for p in range(1, 17):
                back = 2 * (p+1) * math.fsum(x**p for x in cosine) / len(sphere)
                err = max(err, abs(back - 1))
    check(err < 2e-4, f'SSS rotated back sphere numerical error {err:.8f}; analytic integral 1.0')
    for coated in (False, True):
        max_energy = 0.0
        for mu, base_r, base_ior, coat_r, coat_ior in product((.005, .1, .5, 1), (.025, .29, 1),
                (1, 1.5, 1.66, 2.5), (.025, .37, 1), (1, 1.5, 2.5)):
            rel = base_ior / coat_ior if coated else base_ior
            ec = smooth(0, .02, abs(coat_ior - 1)) if coated else 0
            eb = smooth(0, .02, abs(rel - 1))
            r = min(1, (base_r**8 + 2 * ec * coat_r**8)**.125)
            ebase = eb * ibl_spec(ggx, mu, r, f0_from_ior(rel))
            ecoat = ec * ibl_spec(ggx, mu, coat_r, f0_from_ior(coat_ior))
            # Worst case: no absorption/local shadow, and unit white lobes.
            # Coat can pass at most 1-Ecoat in the view-integrated budget.
            for thickness in (0, .5, 1):
                for optical_depth in (0, 2.2, 3.2, 10):
                    for radius in (.05,.13,.2,.26,.45,1):
                        share = .5 * math.exp(-thickness * optical_depth / radius)
                        energy = ecoat + (1-ecoat) * (ebase + (1-ebase) * mix(forward, 1, share))
                        max_energy = max(max_energy, energy)
        check(max_energy <= 1 + 1e-12, f'SSS {"coated" if coated else "uncoated"} white furnace budget {max_energy:.9f}')

    for outside, substrate in ((1, 1), (1.5, 1.5)):
        rel = substrate / outside
        contrast = smooth(0, .02, abs(rel - 1))
        f0 = f0_from_ior(rel)
        amount = max(contrast * ibl_spec(ggx, mu, r, f0) for mu, r in product((0, .3, 1), (.025, .29, 1)))
        avg = contrast * avg_spec(bfit, .29, ggx.sample(.5, .29)[2], f0)
        check(amount == avg == 0, f'IOR {outside:g} -> {substrate:g}: directional and average reflection zero')


def verify_physics():
    problems = []

    def check(passed, name):
        print(f"{'PASS' if passed else 'FAIL'} {name}", flush=True)
        if not passed:
            problems.append(name)

    ggx = Lut("GGX_MS", 128, "f", True)
    fuzz = Lut("Fuzz_ZeltnerLTC", 32, "e", False)
    sss = Lut("PreIntegratedSSS", 128, "e", False)
    bfit, cfit = source_fits()
    for name, channel, fit, ideal in (("B", 1, bfit, 1/21), ("C", 3, cfit, 1/126)):
        moments = ggx.cosine_moments(channel)
        error = 0
        for i in range(8193):
            roughness = i / 8192
            j, k, w = ggx.coordinate(roughness)
            error = max(error, abs(fit(roughness) - mix(moments[j], moments[k], w)))
        check(error < 5e-4 and fit(0) == ideal, f"{name}_avg fit max absolute error {error:.8g}")
    print(f"F0=.04, r=1 fitted E_spec_avg={avg_spec(bfit, 1, ggx.sample(0.5, 1)[2], 0.04):.8f}", flush=True)
    b82 = mix(0.04, 1, (6/7)**5) * 7**7 / 6**6
    clamp_integral = sum(2 * u * sat(mix(0.04, 1, (1-u)**5) - b82*u*(1-u)**6)
                         for u in ((i+.5)/8192 for i in range(8192))) / 8192
    print(f"F82 extreme tint: analytic avg={b_avg_fresnel(0.04)-b82/126:.8f}, pointwise-clamped avg={clamp_integral:.8f}", flush=True)
    worst_ibl = 0
    for mu in (1e-6, *[i / 128 for i in range(1, 129)]):
        for r in (i / 128 for i in range(129)):
            metal = ibl_spec(ggx, mu, r, 1)
            fuzz_e = fuzz.sample(mu, r)[2]
            a, b, e, _ = directional_ggx(ggx, mu, r)
            film_mirror = min(1, a + b) + fms(1, e) * max(0, 1 - a - b)
            for eon_r in (0, 0.5, 1):
                ef = eon_e(mu, eon_r)
                eon = ef + (1 - ef) * eon_avg(eon_r) / (1 - (1 - eon_avg(eon_r)))
                worst_ibl = max(worst_ibl, abs(eon - 1), abs(1 - metal),
                                abs(1 - (fuzz_e + (1 - fuzz_e) * eon)), abs(1 - film_mirror))
                for ior in (1.5, 2.0, 2.5):
                    spec = ibl_spec(ggx, mu, r, f0_from_ior(ior))
                    diel = spec + (1 - spec) * eon
                    worst_ibl = max(worst_ibl, abs(1 - diel), abs(1 - (spec + (1-spec) * metal)),
                                    abs(1 - (spec + (1-spec) * diel)))
    check(worst_ibl < 0.02, f"IBL white furnace max error {worst_ibl:.5%}")
    check(verify_fuzz(fuzz), "Fuzz hemisphere energy")
    check(verify_film(), "Thin-Film zero, substrates, continuity, rainbow")
    amounts = tuple(sss.sample(0.5, v)[0] for v in (1,.5,.25))
    check(min(amounts) > 0, f"SSS horizon keeps LUT RGB {amounts}")
    verify_sss(sss, ggx, bfit, check)
    reflect = 1 - (1 - b_avg_fresnel(f0_from_ior(1.5))) / 1.5 ** 2
    base = (0.3, 0.15, 0.08)
    coated = [c * (1-reflect) / (1-reflect * c) for c in base]
    check(all(a < b for a, b in zip(coated, base)) and coated[0] / coated[2] > base[0] / base[2],
          f"Coat darkening RGB={tuple(round(x, 6) for x in coated)}, R/B {base[0]/base[2]:.4f}->{coated[0]/coated[2]:.4f}")
    check(verify_glint(), "Glint finite, spatial mean and LOD continuity")
    errors = reciprocity(ggx, bfit)
    check(max(errors) == 0, f"direct BRDF reciprocity max error F82/dielectric/coated F82/coated dielectric {errors}")
    verify_polished_coat(ggx, bfit, check)

    disk = tuple(sample_disk(4096))
    for name, (error, value, case) in direct_furnace(ggx, bfit, disk,
            (0.005, 0.025, 0.1, 0.25, 0.5, 0.8, 1.0),
            (0.025, 0.1, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.7, 0.75, 0.8, 0.9, 1.0)).items():
        check(error <= 0.02, f"direct {name}, max error {error:.5%}, energy {value:.8f} at {case}")
    return not problems


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fxc", help="Path to Microsoft FXC")
    parser.add_argument("--compile-only", action="store_true")
    args = parser.parse_args()
    passed = True
    if args.fxc or args.compile_only:
        fxc = args.fxc or shutil.which("fxc")
        if not fxc:
            parser.error("FXC was not found. Supply --fxc PATH.")
        passed = compile_matrix(fxc)
    if not args.compile_only:
        passed = verify_physics() and passed
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
