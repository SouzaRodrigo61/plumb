#!/usr/bin/env python3
"""Verification suite for research/surface-poc/materials/avian/avian_podotheca.slang (MIT).

Checks:
  1. LOC budget (<= 360 LOC) & clean #include "../../material_kit.slang".
  2. Cross-target Slang compilation: Metal MSL + AIR (macOS), SPIR-V 1.5,
     D3D12 HLSL SM 6.0, and CPU shader-sharedlib.
  3. Dense 64x64 grid evaluation of evalAvianPodotheca(uv, seed),
     evalAvianPodotheca(uv, eco), evalAvianPodothecaZones(uv, scute_mask, joint_flex, seed),
     and defaultAvianPodothecaEcoTraits(seed):
     - All outputs finite, metallic == 0.0 across all anatomical zones
     - Distinct Zone 1 (wide horizontal arched scutes) vs Zone 2 (convex reticula pebbles)
       verified by both height-field divergence and horizontal-vs-vertical gradient anisotropy
     - Smooth scutella transition band (scute_mask = 0.5) & joint_flex pitch compression
     - Dry-waxy keratin crown roughness [0.42, 0.68] vs matte grooves [0.85, 0.94]
     - Golden-ochre/warm-amber keratin linear albedo (R > G > B) & deep Contact AO contrast
     - Exact tile periodicity, bit-exact determinism, seed diversity, and porous wetting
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
SLANG_SRC = SCRIPT_DIR / "materials" / "avian" / "avian_podotheca.slang"
TEMP_ROOT = Path(f"/tmp/bob-runs/avian_podotheca_verify_{os.getpid()}")

HARNESS_SLANG = r"""
#include "{podotheca_path}"

struct ApSampleOut {
    float  height_mm;
    float  roughness;
    float  metallic;
    float  ao;
    float4 albedo_cav;   // rgb = albedo, w = cavity
    float  porosity;
    float  _p0;
    float  _p1;
    float  _p2;
};

struct ApEvalParams {
    uint  seed;
    uint  grid_n;
    uint  mode;          // 0 = (uv, eco), 1 = (uv, seed), 2 = Zones(uv, scute_mask, joint_flex, seed)
    uint  _pad;
    float wetness;
    float scute_mask;
    float joint_flex;
    float uv_offset_x;
    float uv_offset_y;
    float _p0;
    float _p1;
    float _p2;
};

[shader("compute")]
[numthreads(1, 1, 1)]
void cs_eval_podotheca_grid(
    uint3 tid : SV_DispatchThreadID,
    ConstantBuffer<ApEvalParams> p,
    RWStructuredBuffer<ApSampleOut> out_buf
) {
    uint n = max(p.grid_n, 1u);
    uint idx = tid.x;
    if (idx >= n * n) return;
    uint ix = idx % n;
    uint iy = idx / n;
    float2 uv = (float2(float(ix), float(iy)) + 0.5f) / float(n) + float2(p.uv_offset_x, p.uv_offset_y);

    MaterialEvalOut m;
    if (p.mode == 0u) {
        MaterialEcoTraits eco = defaultAvianPodothecaEcoTraits(p.seed);
        eco.wetness = p.wetness;
        m = evalAvianPodotheca(uv, eco);
    } else if (p.mode == 1u) {
        m = evalAvianPodotheca(uv, p.seed);
    } else {
        m = evalAvianPodothecaZones(uv, p.scute_mask, p.joint_flex, p.seed);
    }

    ApSampleOut o;
    o.height_mm  = m.height_mm;
    o.roughness  = m.roughness;
    o.metallic   = m.metallic;
    o.ao         = m.ao;
    o.albedo_cav = float4(m.albedo, m.cavity);
    o.porosity   = m.porosity;
    o._p0 = 0.0f; o._p1 = 0.0f; o._p2 = 0.0f;
    out_buf[idx] = o;
}
"""


class UInt3(ctypes.Structure):
    _fields_ = [("x", ctypes.c_uint32), ("y", ctypes.c_uint32), ("z", ctypes.c_uint32)]


class ComputeVaryingInput(ctypes.Structure):
    _fields_ = [("startGroupID", UInt3), ("endGroupID", UInt3)]


class Float4(ctypes.Structure):
    _fields_ = [("x", ctypes.c_float), ("y", ctypes.c_float), ("z", ctypes.c_float), ("w", ctypes.c_float)]


class StructuredBuffer(ctypes.Structure):
    _fields_ = [("data", ctypes.c_void_p), ("count", ctypes.c_size_t)]


class ApSampleOut(ctypes.Structure):
    _fields_ = [
        ("height_mm", ctypes.c_float),
        ("roughness", ctypes.c_float),
        ("metallic", ctypes.c_float),
        ("ao", ctypes.c_float),
        ("albedo_cav", Float4),
        ("porosity", ctypes.c_float),
        ("_p0", ctypes.c_float),
        ("_p1", ctypes.c_float),
        ("_p2", ctypes.c_float),
    ]


class ApEvalParams(ctypes.Structure):
    _fields_ = [
        ("seed", ctypes.c_uint32),
        ("grid_n", ctypes.c_uint32),
        ("mode", ctypes.c_uint32),
        ("_pad", ctypes.c_uint32),
        ("wetness", ctypes.c_float),
        ("scute_mask", ctypes.c_float),
        ("joint_flex", ctypes.c_float),
        ("uv_offset_x", ctypes.c_float),
        ("uv_offset_y", ctypes.c_float),
        ("_p0", ctypes.c_float),
        ("_p1", ctypes.c_float),
        ("_p2", ctypes.c_float),
    ]


class EntryPointParams(ctypes.Structure):
    _fields_ = [
        ("p", ctypes.POINTER(ApEvalParams)),
        ("out_buf", StructuredBuffer),
    ]


def _slangc() -> str:
    return shutil.which("slangc") or str(Path.home() / ".local" / "bin" / "slangc")


def compile_all_targets(work_dir: Path) -> Path:
    assert SLANG_SRC.is_file(), f"Missing {SLANG_SRC}"
    src_text = SLANG_SRC.read_text(encoding="utf-8")
    loc = len(src_text.splitlines())
    assert loc <= 360, f"avian_podotheca.slang exceeded 360 LOC budget ({loc} lines)"
    assert '#include "../../material_kit.slang"' in src_text, "Must include ../../material_kit.slang"
    print(f"[1/4] Cross-target compilation (avian_podotheca.slang: {loc} LOC)...")

    harness_path = work_dir / "podotheca_harness.slang"
    harness_path.write_text(
        HARNESS_SLANG.replace("{podotheca_path}", str(SLANG_SRC.resolve())), encoding="utf-8"
    )

    slangc = _slangc()
    inc = ["-I", str(SCRIPT_DIR), "-I", str(SLANG_SRC.parent)]
    cmds = [
        ("Metal MSL", [slangc, str(harness_path), *inc, "-target", "metal", "-entry", "cs_eval_podotheca_grid", "-stage", "compute", "-o", str(work_dir / "ap.metal")]),
        ("Vulkan SPIR-V 1.5", [slangc, str(harness_path), *inc, "-target", "spirv", "-profile", "spirv_1_5", "-entry", "cs_eval_podotheca_grid", "-stage", "compute", "-o", str(work_dir / "ap.spv")]),
        ("D3D12 HLSL SM 6.0", [slangc, str(harness_path), *inc, "-target", "hlsl", "-profile", "sm_6_0", "-entry", "cs_eval_podotheca_grid", "-stage", "compute", "-o", str(work_dir / "ap.hlsl")]),
    ]
    if platform.system() == "Darwin":
        cmds.append(("Metal AIR", ["xcrun", "-sdk", "macosx", "metal", "-O2", "-c", str(work_dir / "ap.metal"), "-o", str(work_dir / "ap.air")]))

    for label, cmd in cmds:
        r = subprocess.run(cmd, capture_output=True, text=True)
        assert r.returncode == 0, f"{label} compile failed:\n{r.stderr}\n{r.stdout}"
        print(f"  [PASS] {label}")

    shared_ext = ".dll" if platform.system() == "Windows" else ".dylib"
    lib_path = work_dir / f"libavian_podotheca{shared_ext}"
    r = subprocess.run(
        [slangc, str(harness_path), *inc, "-target", "shader-sharedlib", "-entry", "cs_eval_podotheca_grid", "-stage", "compute", "-o", str(lib_path)],
        capture_output=True, text=True,
    )
    assert r.returncode == 0, f"shader-sharedlib compile failed:\n{r.stderr}\n{r.stdout}"
    print(f"  [PASS] CPU shader-sharedlib ({lib_path.stat().st_size} bytes)")
    return lib_path


def run_grid(
    lib: ctypes.CDLL,
    *,
    seed: int = 42,
    grid_n: int = 64,
    mode: int = 0,
    wetness: float = 0.0,
    scute_mask: float = 1.0,
    joint_flex: float = 0.0,
    uv_offset: tuple[float, float] = (0.0, 0.0),
) -> list[ApSampleOut]:
    fn = lib.cs_eval_podotheca_grid
    fn.argtypes = [ctypes.POINTER(ComputeVaryingInput), ctypes.c_void_p, ctypes.c_void_p]
    fn.restype = None

    total = grid_n * grid_n
    params = ApEvalParams(
        seed, grid_n, mode, 0, wetness, scute_mask, joint_flex,
        uv_offset[0], uv_offset[1], 0.0, 0.0, 0.0,
    )
    out_arr = (ApSampleOut * total)()
    ep = EntryPointParams(
        p=ctypes.pointer(params),
        out_buf=StructuredBuffer(ctypes.cast(out_arr, ctypes.c_void_p), total),
    )
    vi = ComputeVaryingInput(UInt3(0, 0, 0), UInt3(total, 1, 1))
    fn(ctypes.byref(vi), ctypes.byref(ep), None)
    return list(out_arr)


def gradient_anisotropy(samples: list[ApSampleOut], n: int) -> tuple[float, float]:
    """Return (mean |dh/dx|, mean |dh/dy|) to verify horizontal scutes vs isotropic reticula."""
    dx_acc = 0.0
    dy_acc = 0.0
    count = 0
    for y in range(n - 1):
        row = y * n
        nxt = (y + 1) * n
        for x in range(n - 1):
            h0 = samples[row + x].height_mm
            dx_acc += abs(samples[row + x + 1].height_mm - h0)
            dy_acc += abs(samples[nxt + x].height_mm - h0)
            count += 1
    return dx_acc / count, dy_acc / count


def check_zone_invariants(samples: list[ApSampleOut], label: str) -> tuple[float, float, float, float]:
    heights, roughs, aos, cavs = [], [], [], []
    rs, gs, bs = [], [], []
    for s in samples:
        vals = (
            s.height_mm, s.roughness, s.metallic, s.ao,
            s.albedo_cav.x, s.albedo_cav.y, s.albedo_cav.z, s.albedo_cav.w, s.porosity,
        )
        assert all(math.isfinite(v) for v in vals), f"[{label}] Non-finite output: {vals}"
        assert s.metallic == 0.0, f"[{label}] metallic must be 0.0, got {s.metallic}"
        assert 0.42 - 1e-5 <= s.roughness <= 0.94 + 1e-5, (
            f"[{label}] dry roughness {s.roughness:.4f} out of [0.42, 0.94]"
        )
        assert -12.0 <= s.height_mm <= 8.0, f"[{label}] height_mm {s.height_mm:.3f} out of [-12, 8]"
        assert 0.0 <= s.ao <= 1.0 and 0.0 <= s.albedo_cav.w <= 1.0
        heights.append(s.height_mm)
        roughs.append(s.roughness)
        aos.append(s.ao)
        cavs.append(s.albedo_cav.w)
        rs.append(s.albedo_cav.x)
        gs.append(s.albedo_cav.y)
        bs.append(s.albedo_cav.z)

    h_span = max(heights) - min(heights)
    h_std = statistics.pstdev(heights)
    mean_r, mean_g, mean_b = statistics.mean(rs), statistics.mean(gs), statistics.mean(bs)
    assert h_span >= 2.5, f"[{label}] relief span too flat: {h_span:.2f} mm"
    assert h_std >= 0.45, f"[{label}] height std too low: {h_std:.2f} mm"
    assert min(roughs) <= 0.52 and max(roughs) >= 0.85, (
        f"[{label}] expected waxy keratin (<=0.52) vs matte groove (>=0.85), got [{min(roughs):.3f}, {max(roughs):.3f}]"
    )
    assert min(aos) <= 0.48 and max(aos) >= 0.85, f"[{label}] insufficient Contact AO contrast: {min(aos):.3f}..{max(aos):.3f}"
    assert max(cavs) - min(cavs) >= 0.50, f"[{label}] insufficient crevice cavity contrast"
    assert mean_r > mean_g > mean_b, f"[{label}] must be golden-ochre/warm-amber (R>G>B), got ({mean_r:.3f}, {mean_g:.3f}, {mean_b:.3f})"
    print(
        f"  [PASS] {label:14s} | h=[{min(heights):.2f}, {max(heights):.2f}]mm (span={h_span:.2f}mm, std={h_std:.2f}) | "
        f"rough=[{min(roughs):.3f}, {max(roughs):.3f}] | ao=[{min(aos):.2f}, {max(aos):.2f}] | "
        f"alb=({mean_r:.3f}, {mean_g:.3f}, {mean_b:.3f})"
    )
    return mean_r, mean_g, mean_b, h_span


def main() -> int:
    if TEMP_ROOT.exists():
        shutil.rmtree(TEMP_ROOT)
    TEMP_ROOT.mkdir(parents=True, exist_ok=True)
    try:
        lib_path = compile_all_targets(TEMP_ROOT)
        lib = ctypes.CDLL(str(lib_path))

        print("[2/4] Validating PBR invariants across showcase + anatomical zones (64x64 grid)...")
        s_show   = run_grid(lib, seed=42, grid_n=64, mode=1)
        s_eco    = run_grid(lib, seed=42, grid_n=64, mode=0, wetness=0.0)
        s_scute  = run_grid(lib, seed=42, grid_n=64, mode=2, scute_mask=1.0, joint_flex=0.0)
        s_trans  = run_grid(lib, seed=42, grid_n=64, mode=2, scute_mask=0.5, joint_flex=0.0)
        s_retic  = run_grid(lib, seed=42, grid_n=64, mode=2, scute_mask=0.0, joint_flex=0.0)

        ar, ag, ab, _ = check_zone_invariants(s_show,  "showcase")
        check_zone_invariants(s_scute, "zone1_scutes")
        check_zone_invariants(s_trans, "scutella_band")
        check_zone_invariants(s_retic, "zone2_reticula")

        assert all(
            a.height_mm == b.height_mm and a.albedo_cav.x == b.albedo_cav.x and a.roughness == b.roughness
            for a, b in zip(s_show, s_eco)
        ), "evalAvianPodotheca(uv, seed) diverged from evalAvianPodotheca(uv, defaultEco)"
        print("  [PASS] evalAvianPodotheca(uv, seed) matches evalAvianPodotheca(uv, defaultEco) bit-for-bit")

        print("[3/4] Validating anatomical zone anisotropy (horizontal scutes vs isotropic reticula) & joint_flex...")
        sc_dx, sc_dy = gradient_anisotropy(s_scute, 64)
        rt_dx, rt_dy = gradient_anisotropy(s_retic, 64)
        sc_ratio = sc_dy / max(sc_dx, 1e-6)
        rt_ratio = rt_dy / max(rt_dx, 1e-6)
        assert sc_ratio > 1.45, f"Zone 1 scutes must be strongly horizontal (dy/dx > 1.45), got {sc_ratio:.2f}"
        assert 0.75 <= rt_ratio <= 1.35, f"Zone 2 reticula must be roughly isotropic pebbles, got dy/dx={rt_ratio:.2f}"

        zone_diff = sum(abs(a.height_mm - b.height_mm) for a, b in zip(s_scute, s_retic)) / len(s_scute)
        assert zone_diff > 0.80, f"Zone 1 and Zone 2 height fields too similar (|dh|={zone_diff:.3f}mm)"

        s_flex = run_grid(lib, seed=42, grid_n=64, mode=2, scute_mask=1.0, joint_flex=0.85)
        flex_diff = sum(abs(a.height_mm - b.height_mm) for a, b in zip(s_scute, s_flex)) / len(s_scute)
        assert flex_diff > 0.40, f"joint_flex barely altered scute pitch (|dh|={flex_diff:.3f}mm)"
        print(
            f"  [PASS] scutes dy/dx={sc_ratio:.2f} (horizontal), reticula dy/dx={rt_ratio:.2f} (pebbles), "
            f"zone |dh|={zone_diff:.2f}mm, joint_flex |dh|={flex_diff:.2f}mm"
        )

        print("[4/4] Validating periodicity, determinism, seed diversity & porous wetting...")
        s_rep = run_grid(lib, seed=42, grid_n=64, mode=1)
        assert all(a.height_mm == b.height_mm and a.albedo_cav.x == b.albedo_cav.x for a, b in zip(s_show, s_rep)), "Non-deterministic output"

        s_t0 = run_grid(lib, seed=42, grid_n=32, mode=1, uv_offset=(0.0, 0.0))
        s_tx = run_grid(lib, seed=42, grid_n=32, mode=1, uv_offset=(1.0, 0.0))
        s_ty = run_grid(lib, seed=42, grid_n=32, mode=1, uv_offset=(0.0, 1.0))
        max_px = max(abs(a.height_mm - b.height_mm) for a, b in zip(s_t0, s_tx))
        max_py = max(abs(a.height_mm - b.height_mm) for a, b in zip(s_t0, s_ty))
        assert max_px < 1e-3 and max_py < 1e-3, f"Tile periodicity error: dx={max_px:.5f}, dy={max_py:.5f}"

        s_99 = run_grid(lib, seed=99, grid_n=64, mode=1)
        seed_diff = sum(abs(a.height_mm - b.height_mm) for a, b in zip(s_show, s_99)) / len(s_show)
        assert seed_diff > 0.35, f"Seed diversity too low (|dh|={seed_diff:.4f}mm)"

        s_wet = run_grid(lib, seed=42, grid_n=64, mode=0, wetness=0.80)
        wet_r = statistics.mean(s.albedo_cav.x for s in s_wet)
        wet_rough = statistics.mean(s.roughness for s in s_wet)
        dry_rough = statistics.mean(s.roughness for s in s_eco)
        assert wet_r < ar * 0.88, f"Porous wetting failed to darken keratin: dry={ar:.3f} wet={wet_r:.3f}"
        assert wet_rough < dry_rough - 0.15, f"Porous wetting failed to lower roughness: dry={dry_rough:.3f} wet={wet_rough:.3f}"
        print(
            f"  [PASS] determinism, periodicity (err<{max(max_px, max_py):.1e}), "
            f"seed diversity (|dh|={seed_diff:.2f}mm), wet darken ({ar:.3f}->{wet_r:.3f})"
        )

        print("\nALL AVIAN PODOTHECA TESTS PASSED.")
        return 0
    finally:
        if TEMP_ROOT.exists():
            shutil.rmtree(TEMP_ROOT)


if __name__ == "__main__":
    raise SystemExit(main())
