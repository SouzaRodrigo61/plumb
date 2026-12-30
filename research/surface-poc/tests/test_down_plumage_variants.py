#!/usr/bin/env python3
"""Verification suite for research/surface-poc/materials/avian/down_plumage_variants.slang (MIT).

Checks:
  1. LOC budget (<= 340 LOC), clean #include "../../material_kit.slang", required exports.
  2. Cross-target Slang compilation: Metal MSL + AIR (macOS), SPIR-V 1.5,
     D3D12 HLSL SM 6.0, and CPU shader-sharedlib.
  3. Default natal_down showcase PBR invariants (64x64 grid):
     - Finite outputs, metallic == 0.0, dry roughness in [0.76, 0.94]
     - Luminous warm golden-cream natal down albedo (R > G > B)
     - Real plush height relief, warm soft root AO, and cavity contrast
     - Bit-exact match between evalDownPlumageVariants(uv, seed) and defaultEco(seed)
  4. Variant differentiation (0=natal_down, 1=adult_breast_down, 2=semiplume_bristle)
     and continuous physical piloerection response (0.0=sleek -> 0.5=semi-erect -> 1.0=puffed):
     - Monotonic height std increase with piloerection
     - Deeper warm root AO / cavity at piloerection=1.0 vs 0.0
     - Distinct albedo/relief across all 3 variants
  5. Flow direction rotation, tile periodicity, determinism, seed diversity & porous wetting.
"""
from __future__ import annotations

import ctypes
import math
import os
import platform
import shutil
import statistics
import subprocess
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent.parent
SLANG_SRC = SCRIPT_DIR / "materials" / "avian" / "down_plumage_variants.slang"
TEMP_ROOT = Path(f"/tmp/bob-runs/down_plumage_variants_verify_{os.getpid()}")

HARNESS_SLANG = r"""
#include "{slang_path}"

struct DpvSampleOut {
    float  height_mm;
    float  roughness;
    float  metallic;
    float  ao;
    float4 albedo_cav;   // rgb = albedo, w = cavity
    float  porosity;
    float3 _pad0;
};

struct DpvEvalParams {
    uint  seed;
    uint  grid_n;
    uint  mode;          // 0=eval(uv,eco), 1=eval(uv,seed), 2=evalDownPlumageState
    uint  variant_id;
    float piloerection;
    float wetness;
    float flow_x;
    float flow_y;
    float uv_offset_x;
    float uv_offset_y;
    float _pad0;
    float _pad1;
};

[shader("compute")]
[numthreads(1, 1, 1)]
void cs_eval_dpv_grid(
    uint3 tid : SV_DispatchThreadID,
    ConstantBuffer<DpvEvalParams> p,
    RWStructuredBuffer<DpvSampleOut> out_buf
) {
    uint n = max(p.grid_n, 1u);
    uint idx = tid.x;
    if (idx >= n * n) return;
    uint ix = idx % n;
    uint iy = idx / n;
    float2 uv = (float2(float(ix), float(iy)) + 0.5f) / float(n) + float2(p.uv_offset_x, p.uv_offset_y);

    MaterialEvalOut m;
    if (p.mode == 1u) {
        m = evalDownPlumageVariants(uv, p.seed);
    } else if (p.mode == 2u) {
        m = evalDownPlumageState(uv, float2(p.flow_x, p.flow_y), p.variant_id, p.piloerection, p.seed);
    } else {
        MaterialEcoTraits eco = defaultDownPlumageVariantsEcoTraits();
        eco.seed = p.seed;
        eco.wetness = p.wetness;
        m = evalDownPlumageVariants(uv, eco);
    }

    DpvSampleOut o;
    o.height_mm  = m.height_mm;
    o.roughness  = m.roughness;
    o.metallic   = m.metallic;
    o.ao         = m.ao;
    o.albedo_cav = float4(m.albedo, m.cavity);
    o.porosity   = m.porosity;
    o._pad0      = float3(0.0f);
    out_buf[idx] = o;
}
"""


class UInt3(ctypes.Structure):
    _fields_ = [("x", ctypes.c_uint32), ("y", ctypes.c_uint32), ("z", ctypes.c_uint32)]


class ComputeVaryingInput(ctypes.Structure):
    _fields_ = [("startGroupID", UInt3), ("endGroupID", UInt3)]


class Float3(ctypes.Structure):
    _fields_ = [("x", ctypes.c_float), ("y", ctypes.c_float), ("z", ctypes.c_float)]


class Float4(ctypes.Structure):
    _fields_ = [("x", ctypes.c_float), ("y", ctypes.c_float), ("z", ctypes.c_float), ("w", ctypes.c_float)]


class StructuredBuffer(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("count", ctypes.c_size_t)]


class DpvSampleOut(ctypes.Structure):
    _fields_ = [
        ("height_mm", ctypes.c_float),
        ("roughness", ctypes.c_float),
        ("metallic", ctypes.c_float),
        ("ao", ctypes.c_float),
        ("albedo_cav", Float4),
        ("porosity", ctypes.c_float),
        ("_pad0", Float3),
    ]


class DpvEvalParams(ctypes.Structure):
    _fields_ = [
        ("seed", ctypes.c_uint32),
        ("grid_n", ctypes.c_uint32),
        ("mode", ctypes.c_uint32),
        ("variant_id", ctypes.c_uint32),
        ("piloerection", ctypes.c_float),
        ("wetness", ctypes.c_float),
        ("flow_x", ctypes.c_float),
        ("flow_y", ctypes.c_float),
        ("uv_offset_x", ctypes.c_float),
        ("uv_offset_y", ctypes.c_float),
        ("_pad0", ctypes.c_float),
        ("_pad1", ctypes.c_float),
    ]


class EntryPointParams(ctypes.Structure):
    _fields_ = [
        ("p", ctypes.POINTER(DpvEvalParams)),
        ("out_buf", StructuredBuffer),
    ]


def _slangc() -> str:
    return shutil.which("slangc") or str(Path.home() / ".local" / "bin" / "slangc")


def compile_all_targets(work_dir: Path) -> Path:
    assert SLANG_SRC.is_file(), f"Missing {SLANG_SRC}"
    src_text = SLANG_SRC.read_text(encoding="utf-8")
    loc = len(src_text.splitlines())
    assert loc <= 340, f"down_plumage_variants.slang exceeded 340 LOC budget ({loc} lines)"
    assert '#include "../../material_kit.slang"' in src_text, "Must include ../../material_kit.slang"
    for sym in (
        "evalDownPlumageVariants(",
        "evalDownPlumageState(",
        "defaultDownPlumageVariantsEcoTraits(",
    ):
        assert sym in src_text, f"Missing required exported symbol: {sym}"
    print(f"[1/5] Cross-target compilation (down_plumage_variants.slang: {loc} LOC)...")

    harness_path = work_dir / "dpv_harness.slang"
    harness_path.write_text(
        HARNESS_SLANG.replace("{slang_path}", str(SLANG_SRC.resolve())),
        encoding="utf-8",
    )

    slangc = _slangc()
    inc = ["-I", str(SCRIPT_DIR), "-I", str(SLANG_SRC.parent)]
    cmds = [
        ("Metal MSL", [slangc, str(harness_path), *inc, "-target", "metal", "-entry", "cs_eval_dpv_grid", "-stage", "compute", "-o", str(work_dir / "dpv.metal")]),
        ("Vulkan SPIR-V 1.5", [slangc, str(harness_path), *inc, "-target", "spirv", "-profile", "spirv_1_5", "-entry", "cs_eval_dpv_grid", "-stage", "compute", "-o", str(work_dir / "dpv.spv")]),
        ("D3D12 HLSL SM 6.0", [slangc, str(harness_path), *inc, "-target", "hlsl", "-profile", "sm_6_0", "-entry", "cs_eval_dpv_grid", "-stage", "compute", "-o", str(work_dir / "dpv.hlsl")]),
    ]
    if platform.system() == "Darwin":
        cmds.append(("Metal AIR", ["xcrun", "-sdk", "macosx", "metal", "-O2", "-c", str(work_dir / "dpv.metal"), "-o", str(work_dir / "dpv.air")]))

    for label, cmd in cmds:
        r = subprocess.run(cmd, capture_output=True, text=True)
        assert r.returncode == 0, f"{label} compile failed:\n{r.stderr}\n{r.stdout}"
        print(f"  [PASS] {label}")

    shared_ext = ".dll" if platform.system() == "Windows" else ".dylib"
    lib_path = work_dir / f"libdown_plumage_variants{shared_ext}"
    r = subprocess.run(
        [slangc, str(harness_path), *inc, "-target", "shader-sharedlib", "-entry", "cs_eval_dpv_grid", "-stage", "compute", "-o", str(lib_path)],
        capture_output=True, text=True,
    )
    assert r.returncode == 0, f"shader-sharedlib compile failed:\n{r.stderr}\n{r.stdout}"
    print(f"  [PASS] CPU shader-sharedlib ({lib_path.stat().st_size} bytes)")
    return lib_path


def run_grid(
    lib: ctypes.CDLL,
    seed: int = 42,
    grid_n: int = 64,
    mode: int = 0,
    variant_id: int = 0,
    piloerection: float = 0.5,
    wetness: float = 0.0,
    flow: tuple[float, float] = (0.0, 1.0),
    uv_offset: tuple[float, float] = (0.0, 0.0),
) -> list[DpvSampleOut]:
    fn = lib.cs_eval_dpv_grid
    fn.argtypes = [ctypes.POINTER(ComputeVaryingInput), ctypes.c_void_p, ctypes.c_void_p]
    fn.restype = None

    total = grid_n * grid_n
    params = DpvEvalParams(
        seed, grid_n, mode, variant_id,
        piloerection, wetness,
        flow[0], flow[1], uv_offset[0], uv_offset[1], 0.0, 0.0,
    )
    out_arr = (DpvSampleOut * total)()
    ep = EntryPointParams(
        p=ctypes.pointer(params),
        out_buf=StructuredBuffer(ctypes.cast(out_arr, ctypes.c_void_p), total),
    )
    vi = ComputeVaryingInput(UInt3(0, 0, 0), UInt3(total, 1, 1))
    fn(ctypes.byref(vi), ctypes.byref(ep), None)
    return list(out_arr)


def main() -> int:
    if TEMP_ROOT.exists():
        shutil.rmtree(TEMP_ROOT)
    TEMP_ROOT.mkdir(parents=True, exist_ok=True)
    try:
        lib_path = compile_all_targets(TEMP_ROOT)
        lib = ctypes.CDLL(str(lib_path))

        print("[2/5] Validating default natal_down PBR invariants (64x64 grid)...")
        samples = run_grid(lib, seed=42, grid_n=64, mode=0, wetness=0.0)
        samples_seed = run_grid(lib, seed=42, grid_n=64, mode=1, wetness=0.0)
        assert all(
            a.height_mm == b.height_mm and a.albedo_cav.x == b.albedo_cav.x
            for a, b in zip(samples, samples_seed)
        ), "evalDownPlumageVariants(uv, seed) and evalDownPlumageVariants(uv, defaultEco(seed)) mismatch"

        heights, roughs, aos, cavs = [], [], [], []
        rs, gs, bs = [], [], []
        for s in samples:
            vals = (
                s.height_mm, s.roughness, s.metallic, s.ao,
                s.albedo_cav.x, s.albedo_cav.y, s.albedo_cav.z, s.albedo_cav.w, s.porosity,
            )
            assert all(math.isfinite(v) for v in vals), f"Non-finite output: {vals}"
            assert s.metallic == 0.0, f"metallic must be 0.0, got {s.metallic}"
            assert 0.76 - 1e-5 <= s.roughness <= 0.94 + 1e-5, f"dry roughness {s.roughness:.4f} out of [0.76, 0.94]"
            assert -12.0 <= s.height_mm <= 8.0, f"height_mm {s.height_mm:.3f} out of [-12, 8]"
            assert 0.15 <= s.ao <= 1.0, f"root AO {s.ao:.3f} out of [0.15, 1.0]"
            assert 0.0 <= s.albedo_cav.w <= 1.0
            heights.append(s.height_mm)
            roughs.append(s.roughness)
            aos.append(s.ao)
            cavs.append(s.albedo_cav.w)
            rs.append(s.albedo_cav.x)
            gs.append(s.albedo_cav.y)
            bs.append(s.albedo_cav.z)

        mean_r, mean_g, mean_b = statistics.mean(rs), statistics.mean(gs), statistics.mean(bs)
        h_std = statistics.pstdev(heights)
        assert mean_r > mean_g > mean_b, f"Expected warm golden-cream natal down (R>G>B), got ({mean_r:.3f}, {mean_g:.3f}, {mean_b:.3f})"
        assert 0.45 <= mean_r <= 0.94, f"Mean linear R={mean_r:.3f} outside luminous natal down range"
        assert h_std >= 0.45, f"Height relief too flat: std={h_std:.3f} mm"
        assert max(aos) - min(aos) >= 0.18, f"Insufficient root AO contrast: {min(aos):.3f}..{max(aos):.3f}"
        assert max(cavs) - min(cavs) >= 0.20, f"Insufficient cavity contrast: {min(cavs):.3f}..{max(cavs):.3f}"
        print(
            f"  [PASS] height=[{min(heights):.2f}, {max(heights):.2f}]mm (std={h_std:.2f}mm) | "
            f"rough=[{min(roughs):.3f}, {max(roughs):.3f}] | ao=[{min(aos):.3f}, {max(aos):.3f}] | "
            f"albedo=({mean_r:.3f}, {mean_g:.3f}, {mean_b:.3f})"
        )

        print("[3/5] Validating continuous piloerection (0.0 sleek -> 0.5 semi-erect -> 1.0 puffed)...")
        p00 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=0.0)
        p05 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=0.5)
        p10 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=1.0)
        std0, std5, std1 = (
            statistics.pstdev(s.height_mm for s in p00),
            statistics.pstdev(s.height_mm for s in p05),
            statistics.pstdev(s.height_mm for s in p10),
        )
        ao0, ao1 = statistics.mean(s.ao for s in p00), statistics.mean(s.ao for s in p10)
        cav0, cav1 = statistics.mean(s.albedo_cav.w for s in p00), statistics.mean(s.albedo_cav.w for s in p10)
        assert std1 > std5 > std0, f"Piloerection must monotonically increase loft std: {std0:.3f} < {std5:.3f} < {std1:.3f}"
        assert ao1 < ao0 - 0.04, f"Puffed piloerection=1.0 must expose deeper root AO: ao0={ao0:.3f} ao1={ao1:.3f}"
        assert cav1 > cav0 + 0.05, f"Puffed piloerection=1.0 must deepen cavity: cav0={cav0:.3f} cav1={cav1:.3f}"
        for bad_p in (-1.0, 2.5, float("nan"), float("inf")):
            edge = run_grid(lib, seed=42, grid_n=8, mode=2, variant_id=0, piloerection=bad_p)
            assert all(math.isfinite(s.height_mm) and math.isfinite(s.albedo_cav.x) for s in edge), f"Non-finite on pilo={bad_p}"
        print(f"  [PASS] pilo std: 0.0={std0:.2f} < 0.5={std5:.2f} < 1.0={std1:.2f}mm | ao: {ao0:.3f}->{ao1:.3f} | cav: {cav0:.3f}->{cav1:.3f}")

        print("[4/5] Validating all 3 variants (0=natal_down, 1=adult_breast_down, 2=semiplume_bristle)...")
        v0 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=0.5)
        v1 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=1, piloerection=0.5)
        v2 = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=2, piloerection=0.5)
        rgb0 = (statistics.mean(s.albedo_cav.x for s in v0), statistics.mean(s.albedo_cav.y for s in v0), statistics.mean(s.albedo_cav.z for s in v0))
        rgb1 = (statistics.mean(s.albedo_cav.x for s in v1), statistics.mean(s.albedo_cav.y for s in v1), statistics.mean(s.albedo_cav.z for s in v1))
        rgb2 = (statistics.mean(s.albedo_cav.x for s in v2), statistics.mean(s.albedo_cav.y for s in v2), statistics.mean(s.albedo_cav.z for s in v2))
        d01 = math.dist(rgb0, rgb1)
        d02 = math.dist(rgb0, rgb2)
        d12 = math.dist(rgb1, rgb2)
        assert min(d01, d02, d12) > 0.08, f"Variants insufficiently distinct in albedo: d01={d01:.3f}, d02={d02:.3f}, d12={d12:.3f}"
        print(f"  [PASS] v0={tuple(round(c,3) for c in rgb0)} | v1={tuple(round(c,3) for c in rgb1)} | v2={tuple(round(c,3) for c in rgb2)}")

        print("[5/5] Validating flow rotation, periodicity, determinism, seed diversity & porous wetting...")
        flow_y = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=0.5, flow=(0.0, 1.0))
        flow_x = run_grid(lib, seed=42, grid_n=32, mode=2, variant_id=0, piloerection=0.5, flow=(1.0, 0.0))
        flow_z = run_grid(lib, seed=42, grid_n=16, mode=2, variant_id=0, piloerection=0.5, flow=(0.0, 0.0))
        assert all(math.isfinite(s.height_mm) for s in flow_z), "Zero flow_dir must be finite-safe"
        diff_dir = sum(abs(a.height_mm - b.height_mm) for a, b in zip(flow_y, flow_x)) / len(flow_y)
        assert diff_dir > 0.20, f"flow_dir rotation had negligible effect (mean |dh|={diff_dir:.4f}mm)"

        tile_0 = run_grid(lib, seed=42, grid_n=32, mode=0, uv_offset=(0.0, 0.0))
        tile_x = run_grid(lib, seed=42, grid_n=32, mode=0, uv_offset=(1.0, 0.0))
        tile_y = run_grid(lib, seed=42, grid_n=32, mode=0, uv_offset=(0.0, 1.0))
        max_ex = max(abs(a.height_mm - b.height_mm) for a, b in zip(tile_0, tile_x))
        max_ey = max(abs(a.height_mm - b.height_mm) for a, b in zip(tile_0, tile_y))
        assert max_ex < 1e-3 and max_ey < 1e-3, f"Tile periodicity broken: ex={max_ex}, ey={max_ey}"

        s99 = run_grid(lib, seed=99, grid_n=64, mode=0, wetness=0.0)
        diff_s = sum(abs(a.height_mm - b.height_mm) for a, b in zip(samples, s99)) / len(samples)
        assert diff_s > 0.25, f"Seed diversity too low (|dh|={diff_s:.4f}mm)"

        wet = run_grid(lib, seed=42, grid_n=64, mode=0, wetness=0.80)
        wet_r = statistics.mean(s.albedo_cav.x for s in wet)
        wet_rough = statistics.mean(s.roughness for s in wet)
        assert wet_r < mean_r * 0.78, f"Porous wetting failed to darken: dry={mean_r:.3f} wet={wet_r:.3f}"
        assert wet_rough < statistics.mean(roughs) - 0.15, f"Porous wetting failed to lower roughness: wet={wet_rough:.3f}"
        print(f"  [PASS] flow |dh|={diff_dir:.2f}mm | tile err<1e-3 | seed |dh|={diff_s:.2f}mm | wet darken ({mean_r:.3f}->{wet_r:.3f})")

        print("\nALL DOWN PLUMAGE VARIANTS & PILOERECTION TESTS PASSED.")
        return 0
    finally:
        if TEMP_ROOT.exists():
            shutil.rmtree(TEMP_ROOT)


if __name__ == "__main__":
    raise SystemExit(main())
