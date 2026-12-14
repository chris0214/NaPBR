"""Generate and verify Na-OpenPBR's linear LUTs offline. Requires NumPy.

Run: python generate_luts.py
Check existing files: python generate_luts.py --verify-only
Evaluate the original SGGX fit against the authors' reference data:
    python generate_luts.py --verify-only --fuzz-reference brdf_data_sheen_volume.npy

Fuzz data from Tizian Zeltner, Brent Burley and Matt Jen-Yuan Chiang,
Practical Multiple-Scattering Sheen Using Linearly Transformed Cosines
(SIGGRAPH 2022), https://github.com/tizian/ltc-sheen, pinned below.
The NumPy table is unmodified. The HALF RGBA EXR fills skipped matrices
from their nearest fitted knots and sets the skipped albedo to zero.
See Packages/com.na.openpbr/LUTs/LICENSE-Zeltner-LTC.txt for the source license. The optional residual
input is fitting/python/data/brdf_data_sheen_volume.npy at that same revision.
"""

import argparse
from hashlib import sha256
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from time import perf_counter
from uuid import NAMESPACE_URL, uuid5

import numpy as np


TOOLS = Path(__file__).resolve().parent
OUTPUT = TOOLS.parent / "Packages/com.na.openpbr/LUTs"
GGX = "LUT_NaOpenPBR_GGX_MS.exr"
FUZZ = "LUT_NaOpenPBR_Fuzz_ZeltnerLTC.exr"
SSS = "LUT_NaOpenPBR_PreIntegratedSSS.exr"
ASSETS = {GGX: (128, "<f4", 2, 20), FUZZ: (32, "<f2", 1, 17), SSS: (128, "<f2", 1, 17)}
GGX_SAMPLES = 8192
SSS_STEPS = 2048
MIN_ALPHA = 0.000625
SOURCE_REVISION = "92624114a8ffc433389256f79a10332e54ba17f6"
FUZZ_SHA = "55afb2aeb4445ae49fd689acefe9939be9b4c97d9d847aac5cf102e8f71b99dd"
REFERENCE_SHA = "65d27c62e4bb8094c838b2771a8aa24fb765c10589f33ed1d7926d7f7b482ead"
EXR_MAGIC = 20000630
EXR_CHANNELS = "ABGR"


def check(condition, message):
    if not condition:
        raise ValueError(message)


def centers(size):
    return (np.arange(size, dtype=np.float64) + 0.5) / size


def hammersley(samples):
    i = np.arange(samples, dtype=np.uint32)
    bits = i.copy()
    for step, mask in ((1, 0x55555555), (2, 0x33333333), (4, 0x0F0F0F0F),
                       (8, 0x00FF00FF), (16, 0x0000FFFF)):
        bits = ((bits & mask) << step) | ((bits >> step) & mask)
    radius = np.sqrt((i + 0.5) / samples)
    phi = (2.0 * np.pi / 2**32) * bits
    return radius * np.cos(phi), radius * np.sin(phi)


def integrate_ggx_row(mu, alpha, sequence):
    """Directional single scattering in A, B, C_F82 order (Heitz 2018)."""
    mu = np.atleast_1d(mu)[:, None]
    view_x = np.sqrt(1.0 - mu * mu)
    stretched_length = np.sqrt((alpha * view_x)**2 + mu * mu)
    vx = alpha * view_x / stretched_length
    vz = mu / stretched_length
    disk_x, disk_y = sequence
    # Heitz's T1 is +Y for V in the XZ plane, T2=(-Vz,0,Vx).
    # The same basis remains valid at normal incidence.
    s = 0.5 * (1.0 + vz)
    t2 = (1.0 - s) * np.sqrt(1.0 - disk_x * disk_x) + s * disk_y
    nz = np.sqrt(np.maximum(0.0, 1.0 - disk_x * disk_x - t2 * t2))
    hx = alpha * (-vz * t2 + vx * nz)
    hy = alpha * disk_x
    hz = np.maximum(0.0, vx * t2 + vz * nz)
    inv_length = 1.0 / np.sqrt(hx * hx + hy * hy + hz * hz)
    hz *= inv_length
    voh = np.clip(view_x * hx * inv_length + mu * hz, 0.0, 1.0)
    nol = np.maximum(0.0, 2.0 * voh * hz - mu)
    sl = np.sqrt(alpha * alpha + (1.0 - alpha * alpha) * nol * nol)
    # After the VNDF reflection change of variables, the BRDF * NoL / pdf is
    # G2/G1. In this form below-horizon samples get weight zero directly.
    weight = nol * (mu + stretched_length) / (nol * stretched_length + mu * sl)
    one_minus_voh = 1.0 - voh
    schlick = one_minus_voh**5
    return np.stack((np.mean(weight * (1.0 - schlick), axis=1),
                     np.mean(weight * schlick, axis=1),
                     np.mean(weight * voh * schlick * one_minus_voh, axis=1)), axis=1)


def generate_ggx():
    grid = centers(128)
    sequence = hammersley(GGX_SAMPLES)
    result = np.empty((128, 128, 4), dtype=np.float32)
    for row, perceptual in enumerate(grid):
        a, b, c = integrate_ggx_row(grid, max(perceptual**2, MIN_ALPHA), sequence).astype(np.float32).T
        # Round A down one FLOAT step if independent channel rounding would
        # make the stored energy sum exceed one.
        above_one = a.astype(np.float64) + b > 1.0
        a[above_one] = np.nextafter(a[above_one], np.float32(0.0))
        # Midpoint quadrature at the exact stored NoV sample locations.
        result[row, :, 0] = a
        result[row, :, 1] = b
        result[row, :, 2] = np.mean(2.0 * grid * (a.astype(np.float64) + b))
        result[row, :, 3] = c
    return result


def load_fuzz():
    path = TOOLS / "ltc_table_sheen_volume.npy"
    check(sha256(path.read_bytes()).hexdigest() == FUZZ_SHA, "SGGX source SHA-256 mismatch")
    source = np.load(path, allow_pickle=False)
    check(source.shape == (32, 32, 3), "Unexpected SGGX source shape")
    # Original NumPy order [NoV, roughness, RGB]. Keep the authors' endpoint grid.
    result = np.ones((32, 32, 4))
    result[:, :, :3] = source.transpose(1, 0, 2)
    return result


def fill_fuzz(source):
    skipped = source[:, :, 0] == 0.0
    fitted_grid = np.argwhere(~skipped)
    skipped_grid = np.argwhere(skipped)
    distance_sq = np.sum((skipped_grid[:, None] - fitted_grid[None, :])**2, axis=2)
    # argwhere uses row-major order, which breaks equidistant ties consistently.
    closest = fitted_grid[np.argmin(distance_sq, axis=1)]
    result = source.copy()
    result[skipped, :2] = source[closest[:, 0], closest[:, 1], :2]
    result[skipped, 2] = 0.0
    return result


SSS_KNEE = 0.15
SSS_MAX = 20.0


def sphere_energy(r):
    return (4.0 / 127) * (r.sum(axis=-1) - 0.5 * (r[..., 0] + r[..., -1]))


def penumbra(s, u):
    # A step convolved with normalized 1D Burley has dark-side CDF
    # (q^3 + 3q)/8, q=exp(-abs(t)/(3d)). Invert the reference edge,
    # then broaden it in optical space. No arbitrary endpoint clipping.
    q = 2 * np.sinh(np.arcsinh(4 * np.minimum(s, 1-s)) / 3)
    q = q ** (SSS_KNEE / (SSS_KNEE + u))
    dark = (q**3 + 3*q) / 8
    return np.where(s < .5, dark, 1-dark)


def conservative_half(r):
    # Round the normalized row to nearest, then correct only positive excess.
    # Prefer the least costly rounding changes; keep the row monotonic.
    h = r.astype(np.float16)
    lower = np.nextafter(h, np.float16(0)).astype(float)
    for i in np.argsort(lower + h - 2*r, kind="stable")[::-1]:
        if sphere_energy(h.astype(float)) <= 1.0:
            break
        if lower[i] >= (h[i-1] if i else 0):
            h[i] = lower[i]
    return h


def generate_sss(steps):
    nodotl = np.linspace(-1.0, 1.0, 128)
    s = np.linspace(0.0, 1.0, 128)
    result = np.ones((128, 128, 4))
    result[0, :, 0] = conservative_half(np.maximum(0.0, nodotl))
    result[0, :, 1] = s
    for row, v in enumerate(s[1:], 1):
        u = min(SSS_MAX, SSS_KNEE * v*v / max(1-v*v, 1e-12))
        # t = chord/d = 2 sin(alpha/2)/u cancels the surface Jacobian.
        # Truncate only the < exp(-32) tail; sample even the narrowest rows.
        t = centers(steps) * min(2/u, 96.0)
        w = np.exp(-t) + np.exp(-t/3)
        ca = 1 - .5 * (u*t)**2
        a = nodotl[:, None] * ca
        b = np.sqrt((1 - nodotl[:, None]**2) * (1 - ca**2))
        phi = np.arccos(np.clip(-a / np.maximum(b, 1e-30), -1, 1))
        mean = (a * phi + np.sqrt(np.maximum(0, b*b - a*a))) / np.pi
        r = np.sum(mean * w, axis=1) / w.sum()
        result[row, :, 0] = conservative_half(r / sphere_energy(r))
        result[row, :, 1] = penumbra(s, u)
    return result


def exr_attributes(size, pixel_type):
    channels = b"".join(name.encode("ascii") + b"\0" + struct.pack("<iB3xii", pixel_type, 0, 1, 1)
                        for name in EXR_CHANNELS) + b"\0"
    window = struct.pack("<4i", 0, 0, size - 1, size - 1)
    return {
        b"channels": (b"chlist", channels),
        b"compression": (b"compression", b"\0"),
        b"dataWindow": (b"box2i", window),
        b"displayWindow": (b"box2i", window),
        b"lineOrder": (b"lineOrder", b"\0"),
        b"pixelAspectRatio": (b"float", struct.pack("<f", 1.0)),
        b"screenWindowCenter": (b"v2f", struct.pack("<2f", 0.0, 0.0)),
        b"screenWindowWidth": (b"float", struct.pack("<f", 1.0)),
    }


def write_exr(path, rgba, dtype, pixel_type):
    size = rgba.shape[0]
    header = bytearray(struct.pack("<II", EXR_MAGIC, 2))
    for name, (kind, payload) in exr_attributes(size, pixel_type).items():
        header += name + b"\0" + kind + b"\0" + struct.pack("<I", len(payload)) + payload
    header += b"\0"
    # EXR Y=0 is the top scanline. Unity's V=0 must see the lowest input row.
    disk = np.moveaxis(rgba[::-1, :, ::-1], 2, 1)  # [file_y, channel, x]
    disk = np.asarray(disk, dtype=dtype, order="C")
    row_bytes = size * 4 * disk.dtype.itemsize
    start = len(header) + size * 8
    with path.open("wb") as stream:
        stream.write(header)
        for y in range(size):
            stream.write(struct.pack("<Q", start + y * (8 + row_bytes)))
        for y, row in enumerate(disk):
            stream.write(struct.pack("<iI", y, row_bytes))
            stream.write(row.tobytes())


def read_exr(path, size, dtype, pixel_type):
    data = path.read_bytes()
    check(len(data) >= 9 and struct.unpack_from("<II", data) == (EXR_MAGIC, 2),
          f"{path.name}: expected unflagged OpenEXR version 2")

    def string_at(pos):
        end = data.find(b"\0", pos, pos + 32)
        check(end >= 0, f"{path.name}: malformed header string")
        return data[pos:end], end + 1

    attributes = {}
    pos = 8
    while True:
        name, pos = string_at(pos)
        if not name:
            break
        kind, pos = string_at(pos)
        check(pos + 4 <= len(data), f"{path.name}: truncated attribute size")
        length, = struct.unpack_from("<I", data, pos)
        pos += 4
        check(name not in attributes and pos + length <= len(data), f"{path.name}: malformed attribute")
        attributes[name] = (kind, data[pos:pos + length])
        pos += length
    check(attributes == exr_attributes(size, pixel_type), f"{path.name}: unexpected OpenEXR attributes")
    pos_after_offsets = pos + size * 8
    row_bytes = size * 4 * np.dtype(dtype).itemsize
    row_stride = 8 + row_bytes
    check(len(data) == pos_after_offsets + size * row_stride, f"{path.name}: incorrect EXR file length")
    result = np.empty((size, size, 4), dtype=dtype)
    for y in range(size):
        offset, = struct.unpack_from("<Q", data, pos + 8 * y)
        check(offset == pos_after_offsets + y * row_stride, f"{path.name}: incorrect offset at Y={y}")
        check(struct.unpack_from("<iI", data, offset) == (y, row_bytes),
              f"{path.name}: invalid scanline header at Y={y}")
        row = np.frombuffer(data, dtype=dtype, count=size * 4, offset=offset + 8).reshape(4, size)
        result[size - 1 - y] = row[::-1].T
    check(np.isfinite(result).all(), f"{path.name}: nonfinite pixel")
    return result


def asset_guid(name):
    return uuid5(NAMESPACE_URL, f"com.na.openpbr/LUTs/{name}").hex


def unity_meta(name, size, format_id):
    return f"""fileFormatVersion: 2
guid: {asset_guid(name)}
TextureImporter:
  internalIDToNameTable: []
  externalObjects: {{}}
  serializedVersion: 12
  mipmaps:
    enableMipMap: 0
    sRGBTexture: 0
  isReadable: 0
  streamingMipmaps: 0
  maxTextureSize: {size}
  textureSettings:
    serializedVersion: 2
    filterMode: 1
    aniso: 1
    mipBias: 0
    wrapU: 1
    wrapV: 1
    wrapW: 1
  nPOTScale: 0
  alphaUsage: 1
  alphaIsTransparency: 0
  textureType: 0
  textureShape: 1
  applyGammaDecoding: 0
  platformSettings:
  - serializedVersion: 3
    buildTarget: DefaultTexturePlatform
    maxTextureSize: {size}
    textureFormat: -1
    textureCompression: 0
    crunchedCompression: 0
    overridden: 0
  - serializedVersion: 3
    buildTarget: Standalone
    maxTextureSize: {size}
    textureFormat: {format_id}
    textureCompression: 0
    crunchedCompression: 0
    overridden: 1
"""


def values(row):
    return "  ".join(f"{value:.8g}" for value in row)


def verify_ggx(pixels):
    grid = centers(128)
    a, b, eavg, c = np.moveaxis(pixels.astype(np.float64), 2, 0)
    ess = a + b
    check(np.all((ess > 0.0) & (ess <= 1.0)), "GGX E_ss outside bounds")
    check(np.all(a >= 0.0) and np.all((b >= c) & (c >= 0.0)), "GGX Fresnel moments out of bounds")
    check(np.all(eavg == eavg[:, :1]), "GGX E_avg varies within a row")
    avg_error = np.max(np.abs(eavg[:, 0] - np.mean(2.0 * grid * ess, axis=1)))
    check(avg_error <= 6e-8, "GGX E_avg does not match midpoint quadrature")
    smooth_error = np.max(np.abs(ess[0, 16:] - 1.0))
    schlick_error = np.max(np.abs(b[0, 16:] - (1.0 - grid[16:])**5))
    check(smooth_error < 0.002 and schlick_error < 0.001, "GGX smooth limit exceeds tolerance")
    high = hammersley(8 * GGX_SAMPLES)
    endpoint_error = abs(integrate_ggx_row(1.0, 1.0, high)[0, :2].sum() - (1.0 - np.log(2.0)))
    check(endpoint_error < 1e-5, "GGX alpha=1, NoV=1 analytic endpoint failed")
    probe_columns = [0, 8, 32, 64, 96, 127]
    probe_rows = [0, 7, 32, 64, 96, 127]
    reference = np.stack([integrate_ggx_row(grid[probe_columns], max(grid[j]**2, MIN_ALPHA), high)
                          for j in probe_rows])
    probes = pixels[np.ix_(probe_rows, probe_columns, [0, 1, 3])].astype(np.float64)
    qmc_error = np.max(np.abs(probes - reference), axis=(0, 1))
    qmc_ess_error = np.max(np.abs((probes[:, :, :2] - reference[:, :, :2]).sum(axis=2)))
    check(np.max(qmc_error) < 0.002 and qmc_ess_error < 0.002, "GGX convergence probes failed")
    print(f"GGX {GGX_SAMPLES} Hammersley samples/texel; E_ss range {values([ess.min(), ess.max()])}")
    print("  roughness   NoV          A  B  E_ss  E_avg  C_F82")
    for j in (0, 127):
        for i in (0, 64, 127):
            print(f"  {grid[j]:.8f}  {grid[i]:.8f}  {values([a[j,i], b[j,i], ess[j,i], eavg[j,i], c[j,i]])}")
    print(f"  Mirror delta E_ss={smooth_error:.3g}, B={schlick_error:.3g}; E_avg delta={avg_error:.3g}")
    print(f"  Analytic rough endpoint delta={endpoint_error:.3g}; 36 probes vs {8*GGX_SAMPLES}: "
          f"max |delta A,B,C|={values(qmc_error)}, |delta E_ss|={qmc_ess_error:.3g}")


def verify_fuzz_interpolation(a_inv, original_a_inv, skipped):
    # Test every cell that borders both fitted and skipped knots. Include
    # samples close to its corners so small interpolation weights are covered.
    touches_skipped = skipped[:-1, :-1] | skipped[:-1, 1:] | skipped[1:, :-1] | skipped[1:, 1:]
    fully_skipped = skipped[:-1, :-1] & skipped[:-1, 1:] & skipped[1:, :-1] & skipped[1:, 1:]
    rows, cols = np.nonzero(touches_skipped & ~fully_skipped)
    check(rows.size > 0, "SGGX fit/skip boundary cells missing")
    fractions = np.random.default_rng(2022).random((rows.size, 64, 2))
    fractions[:, :4] = [[0.0001, 0.0001], [0.0001, 0.9999], [0.9999, 0.0001], [0.9999, 0.9999]]
    ty, tx = fractions[:, :, 0], fractions[:, :, 1]
    rows, cols = rows[:, None], cols[:, None]

    def bilinear(table):
        low = (1.0 - tx) * table[rows, cols] + tx * table[rows, cols + 1]
        high = (1.0 - tx) * table[rows + 1, cols] + tx * table[rows + 1, cols + 1]
        return (1.0 - ty) * low + ty * high

    interpolated = bilinear(a_inv)
    minimum = np.min(interpolated)
    check(np.isfinite(interpolated).all() and minimum > 1e-3, "SGGX boundary interpolation unstable")
    before = np.min(bilinear(original_a_inv))
    print(f"  PASS bilinear: {interpolated.size} probes in {rows.size} mixed cells; "
          f"min aInv={minimum:.8g} (original={before:.8g}, limit > 0.001)")


def verify_fuzz(pixels, source, reference_path):
    fitted = source[:, :, 0] > 0.0
    skipped = ~fitted
    check(np.count_nonzero(fitted) == 944 and np.count_nonzero(skipped) == 80, "SGGX knot counts differ")
    check(np.array_equal(pixels[fitted], source[fitted].astype(pixels.dtype)),
          "SGGX fitted coefficients differ from the HALF-rounded source")
    check(np.all(pixels[skipped, 2] == 0.0), "SGGX skipped knots have nonzero albedo")
    check(np.array_equal(pixels[skipped, :2], fill_fuzz(source)[skipped, :2].astype(pixels.dtype)),
          "SGGX skipped matrices differ from nearest fitted knots")
    rgb = pixels[:, :, :3].astype(np.float64)
    check(np.all(rgb[:, :, 0] > 1e-3) and np.all((rgb[:, :, 2] >= 0.0) & (rgb[:, :, 2] <= 1.0)),
          "SGGX coefficients outside physical bounds")
    check(np.all(pixels[:, :, 3] == 1.0), "SGGX alpha is not one")
    print(f"Fuzz official SGGX volume table: tizian/ltc-sheen@{SOURCE_REVISION}")
    print(f"  PASS {fitted.sum()} fitted knots match after HALF conversion; "
          f"{skipped.sum()} skipped matrices filled, albedo zero "
          f"({np.count_nonzero(source[skipped, 2])} originally nonzero)")
    print(f"  HALF min (aInv,bInv,E): {values(rgb.min(axis=(0, 1)))}")
    print(f"  HALF max (aInv,bInv,E): {values(rgb.max(axis=(0, 1)))}")
    print(f"  Fitted HALF max |coefficient delta|: {values(np.abs(rgb[fitted] - source[fitted, :3]).max(axis=0))}")
    original_a_inv = source[:, :, 0].astype(pixels.dtype).astype(np.float64)
    verify_fuzz_interpolation(rgb[:, :, 0], original_a_inv, skipped)
    for roughness in (0, 31):
        for nov in (0, 31):
            print(f"  roughness,NoV knot=({roughness}/31,{nov}/31): {values(pixels[roughness, nov])}")
    if reference_path is not None:
        verify_fuzz_fit(source, rgb, fitted, reference_path)


def verify_fuzz_fit(source, rgb, fitted, reference_path):
    check(sha256(reference_path.read_bytes()).hexdigest() == REFERENCE_SHA, "SGGX reference SHA-256 mismatch")
    reference = np.load(reference_path, allow_pickle=False).transpose(1, 0, 2, 3)
    theta = centers(32)[:, None] * (0.5 * np.pi)
    phi = centers(32)[None, :] * np.pi
    lx, ly, lz = np.sin(theta) * np.cos(phi), np.sin(theta) * np.sin(phi), np.cos(theta)
    for label, table in (("source FLOAT64", source[:, :, :3]), ("EXR HALF", rgb)):
        a, b, albedo = np.moveaxis(table, 2, 0)[..., None, None]
        len_sq = (a * lx + b * lz)**2 + (a * ly)**2 + lz**2
        ltc = albedo * a**2 * lz / (np.pi * len_sq**2)
        delta = np.abs(ltc[fitted] - reference[fitted])
        per_lobe_l3 = np.sum(delta**3, axis=(1, 2))
        corners = [f"{np.sum(np.abs(ltc[j, i] - reference[j, i])**3):.8g}" if fitted[j, i] else "skip"
                   for j, i in ((0, 0), (0, 31), (31, 0), (31, 31))]
        rmse = np.sqrt(np.mean(delta**2))
        check(abs(rmse - 0.00788) < 1e-5, f"SGGX {label} fit RMSE outside expected range")
        print(f"  {label} vs authors' sampled BRDF*cos: {fitted.sum()} fitted / {fitted.size} knots, "
              f"RMSE={rmse:.8g}, mean/max per-lobe sum(|delta|^3)="
              f"{per_lobe_l3.mean():.8g}/{per_lobe_l3.max():.8g}")
        print(f"    Per-corner sum(|delta|^3), in order above: {', '.join(corners)}")


def verify_sss(pixels):
    rgb = pixels[:, :, :3].astype(np.float64)
    check(np.all((rgb >= 0.0) & (rgb <= 1.0)) and np.all(pixels[:, :, 3] == 1.0),
          "SSS diffuse weights or alpha outside bounds")
    lambert = np.maximum(0.0, np.linspace(-1.0, 1.0, 128))
    flat_error = np.max(np.abs(rgb[0, :, 0] - lambert))
    curved_delta = np.max(np.abs(rgb[1] - rgb[0]))
    reference = generate_sss(2 * SSS_STEPS)[:, :, :3]
    integration_error = np.max(np.abs(rgb - reference))
    check(flat_error < 2.5e-4 and curved_delta < 0.01 and integration_error < 3e-4,
          "SSS flat limit or integration error exceeds tolerance")
    check(np.all(np.diff(rgb, axis=1) >= -1e-5), "SSS response decreases towards the light")
    check(np.all(rgb[:, :, 2] == 1) and np.all(rgb[:, 0, 1] == 0) and np.all(rgb[:, -1, 1] == 1),
          "SSS G endpoints or reserved B")
    check(np.all(np.diff(rgb[:, :64, 1], axis=0) >= 0) and rgb[75, 32, 1] > rgb[52, 32, 1] > 32/127,
          "SSS penumbra must scatter into the shadow side")
    energy = sphere_energy(rgb[:, :, 0])
    check(energy.max() <= 1 and energy.min() > .9999, "SSS sphere energy out of bounds")
    print(f"  R sphere min/max={energy.min():.12f}/{energy.max():.12f}; G endpoints 0/1; B=A=1")
    for y in (0, 52, 75, 104, 127):
        print(f"  row {y}: R[x=32,63,127]={rgb[y,[32,63,127],0]} G[x=0,32,95,127]={rgb[y,[0,32,95,127],1]}")
    print(f"SSS: {SSS_STEPS} midpoint steps, flat HALF max |delta Lambert|={flat_error:.8g}, "
          f"first curved row delta={curved_delta:.8g}, max |delta| vs {2*SSS_STEPS} steps={integration_error:.8g}")


def verify(directory, fuzz_source, fuzz_reference, originals=None):
    check(len({asset_guid(name) for name in ASSETS}) == len(ASSETS), "LUT GUID collision")
    decoded = {}
    for name, (size, dtype, pixel_type, format_id) in ASSETS.items():
        path = directory / name
        pixels = read_exr(path, size, dtype, pixel_type)
        if originals is not None:
            check(np.array_equal(pixels, originals[name].astype(dtype)), f"{name}: round-trip mismatch")
        check((directory / (name + ".meta")).read_text(encoding="utf-8") == unity_meta(name, size, format_id),
              f"{name}: Unity metadata differs from intended format")
        decoded[name] = pixels
        print(f"PASS {name} {size}x{size} {'FLOAT' if pixel_type == 2 else 'HALF'} "
              f"RGBA, NaN=0 Inf=0, {path.stat().st_size} bytes\n"
              f"  GUID {asset_guid(name)}  SHA-256 {sha256(path.read_bytes()).hexdigest()}")
    verify_ggx(decoded[GGX])
    verify_fuzz(decoded[FUZZ], fuzz_source, fuzz_reference)
    verify_sss(decoded[SSS])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-only", action="store_true", help="validate current EXR and Unity metadata")
    parser.add_argument("--sss-only", action="store_true", help="rebuild SSS without rewriting GGX/Fuzz or import settings")
    parser.add_argument("--fuzz-reference", type=Path, help="optional original SGGX BRDF reference .npy")
    args = parser.parse_args()
    start = perf_counter()
    fuzz = load_fuzz()
    print(f"Na-OpenPBR LUTs, NumPy {np.__version__}, {'verify-only' if args.verify_only else 'generate + read-back'}")
    if args.verify_only:
        verify(OUTPUT, fuzz, args.fuzz_reference)
    elif args.sss_only:
        size, dtype, pixel_type, _ = ASSETS[SSS]
        table = generate_sss(SSS_STEPS)
        with TemporaryDirectory(dir=OUTPUT, prefix=".lut-stage-") as stage:
            path = Path(stage) / SSS
            write_exr(path, table, dtype, pixel_type)
            pixels = read_exr(path, size, dtype, pixel_type)
            check(np.array_equal(pixels, table.astype(dtype)), "SSS round-trip mismatch")
            verify_sss(pixels)
            path.replace(OUTPUT / SSS)
        verify(OUTPUT, fuzz, args.fuzz_reference)
    else:
        tables = {GGX: generate_ggx(), FUZZ: fill_fuzz(fuzz), SSS: generate_sss(SSS_STEPS)}
        with TemporaryDirectory(dir=OUTPUT, prefix=".lut-stage-") as stage:
            staging = Path(stage)
            for name, (size, dtype, pixel_type, format_id) in ASSETS.items():
                write_exr(staging / name, tables[name], dtype, pixel_type)
                (staging / (name + ".meta")).write_text(unity_meta(name, size, format_id), encoding="utf-8", newline="\n")
            verify(staging, fuzz, args.fuzz_reference, tables)
            for name in ASSETS:
                (staging / name).replace(OUTPUT / name)
                (staging / (name + ".meta")).replace(OUTPUT / (name + ".meta"))
    print(f"PASS all LUT checks in {perf_counter() - start:.2f}s")


if __name__ == "__main__":
    main()
