#!/usr/bin/env python3
"""Bob Industrial .mat.pipe Compiler & Bekker-Wong MaterialDynamicContract (MIT)."""
from __future__ import annotations

import argparse, json, math, re, subprocess, sys, time
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any

SCRIPT_DIR = Path(__file__).resolve().parent
SURFACE_POC_DIR = SCRIPT_DIR.parent
MAT_BENCH_PY = SURFACE_POC_DIR / "mat_bench.py"


@dataclass
class MaterialPhysicalProfile:
    friction: float; density_kg_m3: float; elasticity: float; flammability: float; acoustic: str
    bend_stiffness: float = 0.0; stretch_resistance: float = 0.0
    def to_dict(self) -> dict[str, Any]: return asdict(self)

def _kit(fn: str, slang: str, h_min: float, h_max: float) -> dict[str, Any]:
    return {"kind": "kit", "fn": fn, "slang": slang, "h_min": h_min, "h_max": h_max}

def _mod(name: str, slang: str, h_min: float, h_max: float) -> dict[str, Any]:
    return {"kind": "mod", "fn": f"eval{name}", "def": f"default{name}Params", "sample": f"{name}Sample", "params": f"{name}Params", "slang": slang, "h_min": h_min, "h_max": h_max}


# (archetype_meta, physical_defaults_tuple) — single source of truth for all 31 archetypes
_ARCH_SPECS: dict[str, tuple[dict[str, Any], tuple[Any, ...]]] = {
    "alpine_snow": (_kit("evalAlpineSnow", "materials/alpine_snow.slang", -14.0, 12.0), (0.22, 320.0, 0.08, 0.0, "snow")),
    "dry_sand_dune": (_kit("evalDrySandDune", "materials/dry_sand_dune.slang", -14.0, 10.0), (0.58, 1600.0, 0.05, 0.0, "sand")),
    "fabric_weave": (_kit("evalFabricWeave", "materials/fabric_weave.slang", -4.0, 4.0), (0.62, 320.0, 0.25, 0.72, "fabric", 0.30, 0.55)),
    "leather_grain": (_kit("evalLeatherGrain", "materials/leather_grain.slang", -3.0, 3.0), (0.74, 860.0, 0.32, 0.28, "leather", 0.72, 0.84)),
    "metal_weathered": (_kit("evalMetalWeathered", "materials/metal_weathered.slang", -3.0, 3.0), (0.48, 7850.0, 0.42, 0.0, "metal")),
    "moss_groundcover": (_kit("evalMoss", "materials/moss_groundcover.slang", -10.0, 12.0), (0.68, 280.0, 0.45, 0.18, "forest")),
    "tile_ceramic": (_kit("evalTileCeramic", "materials/tile_ceramic.slang", -4.0, 2.0), (0.42, 2300.0, 0.18, 0.0, "ceramic")),
    "brick": (_mod("Brick", "materials/brick.slang", -12.0, 8.0), (0.76, 1920.0, 0.12, 0.0, "brick")),
    "cobblestone_flagstone": (_mod("Cobblestone", "materials/cobblestone_flagstone.slang", -16.0, 10.0), (0.72, 2550.0, 0.14, 0.0, "stone")),
    "dirt_gravel": (_mod("DirtGravel", "materials/dirt_gravel.slang", -14.0, 10.0), (0.66, 1750.0, 0.06, 0.0, "gravel")),
    "forest_floor_leaf_litter": ({"kind": "ff_bridge", "slang": "materials/forest_floor_leaf_litter.slang", "h_min": -12.0, "h_max": 10.0}, (0.64, 480.0, 0.22, 0.42, "forest")),
    "granite": (_mod("Granite", "materials/granite.slang", -12.0, 10.0), (0.70, 2700.0, 0.16, 0.0, "stone")),
    "tree_bark": (_mod("TreeBark", "materials/tree_bark.slang", -14.0, 12.0), (0.82, 580.0, 0.24, 0.52, "bark")),
    "weathered_plaster": (_mod("WeatheredPlaster", "materials/weathered_plaster.slang", -10.0, 6.0), (0.68, 1450.0, 0.10, 0.0, "plaster")),
    "wood": (_mod("Wood", "materials/wood.slang", -6.0, 4.0), (0.54, 680.0, 0.30, 0.62, "wood")),
    "feather_layered": (_kit("evalFeatherLayered", "materials/avian/feather_layered.slang", -9.0, 7.0), (0.34, 65.0, 0.58, 0.48, "feather", 0.22, 0.68)),
    "down_plumage": (_kit("evalDownPlumage", "materials/avian/down_plumage.slang", -10.0, 10.0), (0.42, 28.0, 0.72, 0.64, "feather", 0.06, 0.35)),
    "down_plumage_variants": (_kit("evalDownPlumageVariants", "materials/avian/down_plumage_variants.slang", -8.0, 8.0), (0.40, 32.0, 0.68, 0.60, "feather", 0.08, 0.38)),
    "scales_imbricated": (_kit("evalScalesImbricated", "materials/scales_imbricated.slang", -6.0, 6.0), (0.46, 1180.0, 0.28, 0.08, "scale", 0.64, 0.86)),
    "avian_podotheca": (_kit("evalAvianPodotheca", "materials/avian/avian_podotheca.slang", -6.0, 6.0), (0.68, 1240.0, 0.26, 0.08, "scale", 0.70, 0.88)),
    "organic_skin_pores": (_kit("evalOrganicSkinPores", "materials/organic_skin_pores.slang", -4.0, 4.0), (0.62, 1060.0, 0.52, 0.05, "skin", 0.28, 0.58)),
    "fur_layered": (_kit("evalFurLayered", "materials/fur_layered.slang", -10.0, 10.0), (0.52, 140.0, 0.60, 0.54, "fur", 0.18, 0.48)),
    "fur_short_velvet": (_kit("evalFurShortVelvet", "materials/fur_short_velvet.slang", -12.0, 12.0), (0.44, 180.0, 0.54, 0.46, "fur", 0.24, 0.62)),
    "fur_wool_curled": (_kit("evalFurWoolCurled", "materials/fur_wool_curled.slang", -8.0, 8.0), (0.76, 165.0, 0.66, 0.40, "wool", 0.20, 0.44)),
    "fish_scales": (_kit("evalFishScales", "materials/fish_scales.slang", -4.0, 4.0), (0.14, 1120.0, 0.34, 0.0, "scale", 0.42, 0.78)),
    "avian_hackle_saddle": (_kit("evalAvianHackleSaddle", "materials/avian/avian_hackle_saddle.slang", -10.0, 7.5), (0.30, 58.0, 0.62, 0.50, "feather", 0.18, 0.66)),
    "avian_flight_tail_feather": (_kit("evalAvianFlightTailFeather", "materials/avian/avian_flight_tail_feather.slang", -6.5, 6.5), (0.28, 82.0, 0.54, 0.44, "feather", 0.38, 0.82)),
    "avian_beak_horn": (_kit("evalAvianBeakHorn", "materials/avian/avian_beak_horn.slang", -3.4, 3.0), (0.40, 1340.0, 0.22, 0.10, "horn")),
    "roof_shingles_thatch": (_kit("evalRoofShinglesThatch", "materials/roof_shingles_thatch.slang", -14.5, 14.5), (0.72, 1650.0, 0.14, 0.25, "ceramic")),
    "crystal_ice_fracture": (_kit("evalCrystalIceFracture", "materials/crystal_ice_fracture.slang", -10.0, 8.0), (0.06, 917.0, 0.20, 0.0, "ice")),
    "foliage_veined_leaf": (_kit("evalFoliageVeinedLeaf", "materials/foliage_veined_leaf.slang", -4.5, 6.5), (0.46, 420.0, 0.48, 0.36, "foliage", 0.14, 0.52)),
}
ARCHETYPES: dict[str, dict[str, Any]] = {k: v[0] for k, v in _ARCH_SPECS.items()}
ARCHETYPE_PHYSICAL_DEFAULTS: dict[str, MaterialPhysicalProfile] = {k: MaterialPhysicalProfile(*v[1]) for k, v in _ARCH_SPECS.items()}


def resolve_archetype_slang(archetype: str) -> Path:
    if archetype not in ARCHETYPES: raise ValueError(f"Unknown archetype: {archetype!r}")
    return SURFACE_POC_DIR / ARCHETYPES[archetype]["slang"]

FF_BRIDGE_SLANG = (
    "module mp_ff_bridge;\nimport materials.forest_floor_leaf_litter;\n"
    "public void mp_eval_forest_floor(float3 p_m, uint seed, out float h_m, out float3 alb, out float rough, out float met, out float cav) {\n"
    "    ForestFloorParams p = defaultForestFloorParams(seed); ForestFloorSample s = evalForestFloor(p_m, p);\n"
    "    h_m = s.height_m; alb = s.albedo_linear.rgb; rough = s.roughness; met = s.metallic; cav = s.semantic_masks.w;\n}\n"
)

REGIMES = {"rigid": 0, "elastic": 1, "granular": 2, "cohesive": 3}
VALID_ACOUSTIC = {"mud", "gravel", "stone", "snow", "sand", "forest", "wood", "ceramic", "plaster", "brick", "fabric", "leather", "bark", "feather", "fur", "wool", "skin", "horn", "scale", "ice", "foliage", "thatch", "metal"}
VALID_MASKS = {"cavity+noise", "slope+noise", "noise", "cavity", "height+noise"}
STAMP_MODES = {"none": 0, "boot": 1, "footprint": 1, "horseshoe": 2, "rut": 3, "wagon_wheel": 3, "avian_claw": 4, "boot_compare": 10, "mud_showcase": 11, "both": 11, "sand_repose": 12}
_CALL_RE = re.compile(r"^([a-zA-Z_][a-zA-Z0-9_]*)\s*\((.*)\)$", re.S)
_HEX_RE = re.compile(r"^#([0-9a-fA-F]{6})$")


@dataclass
class MatPipeRecipe:
    name: str
    base: dict[str, Any]
    overlay: dict[str, Any] | None = None
    weather: dict[str, Any] = field(default_factory=lambda: {"wetness": 0.0, "puddle": 0.0, "porosity": 0.5})
    deform: dict[str, Any] = field(default_factory=lambda: {"regime": "rigid", "yield_stress_kpa": 80000.0, "stiffness_kpa": 250000.0, "plasticity": 0.0, "max_indent_mm": 0.0, "rim_volume_ratio": 0.0, "recovery_rate": 0.0, "compact_darken": 1.0, "angle_of_repose_deg": 90.0, "stamp": "none", "track_gauge": 0.44})
    particles: dict[str, Any] = field(default_factory=lambda: {"loose_grain": 0.0, "kind": "none", "wind_drift": 0.0})
    cloth: dict[str, Any] = field(default_factory=lambda: {"bend_stiffness": 0.0, "stretch": 0.0, "density_gsm": 0.0, "air_drag": 0.0, "fuzz_sheen": 0.0})
    eco: dict[str, Any] = field(default_factory=lambda: {"fertility": 0.0, "crevice_growth": 0.0, "root_tint": 0.0, "moisture_bias": 0.0})
    env: dict[str, Any] = field(default_factory=lambda: {"wind_exposure": 1.0})
    acoustic: dict[str, Any] = field(default_factory=lambda: {"surface": "stone", "wear_rate": 0.1})
    physical: dict[str, Any] = field(default_factory=dict)
    zones: dict[str, Any] | None = None
    _acoustic_explicit: bool = False


def compute_pressure_kpa(mass_kg: float, contact_area_cm2: float = 220.0, impact_factor: float = 1.35) -> float:
    return (max(mass_kg, 0.0) * 9.81 * max(impact_factor, 0.0)) / (max(contact_area_cm2, 1.0) * 1e-4) / 1000.0
def compute_temporal_decay(age_s: float, recovery_rate: float) -> float:
    return math.exp(-max(age_s, 0.0) * max(recovery_rate, 0.0) * 0.25)
def compute_sinkage_mm(contract: dict[str, Any], mass_kg: float, contact_area_cm2: float = 220.0, impact_factor: float = 1.35, age_s: float = 0.0) -> tuple[float, float]:
    """Exact CPU mirror of ds_compute_sinkage_mm + temporal recovery decay."""
    d, w = contract["deform"], contract["weather"]
    if d["regime"] == "rigid" or d["plasticity"] <= 1e-6 or d["max_indent_mm"] <= 1e-6: return 0.0, 0.0
    p_kpa = compute_pressure_kpa(mass_kg, contact_area_cm2, impact_factor)
    wp = max(0.0, min(1.0, w["wetness"])) * max(0.0, min(1.0, w["porosity"]))
    porous_soil = d["regime"] in ("granular", "cohesive")
    eff_yield = d["yield_stress_kpa"] * (max(1.0 - 0.68 * wp, 0.25) if porous_soil else 1.0)
    eff_stiff = max(d["stiffness_kpa"] * (max(1.0 - 0.60 * wp, 0.28) if porous_soil else 1.0), 1.0)
    if p_kpa <= eff_yield: return 0.0, 0.0
    n_exp = 0.92 if d["regime"] == "granular" else (0.72 if d["regime"] == "elastic" else 0.85)
    raw_mm = 19.0 * (((p_kpa - eff_yield) / eff_stiff) ** n_exp) * max(0.0, min(1.0, d["plasticity"]))
    sink = min(d["max_indent_mm"], raw_mm) * compute_temporal_decay(age_s, d["recovery_rate"])
    return round(sink, 4), round(sink * max(0.0, min(0.65, d["rim_volume_ratio"])), 4)


def _strip_comments(text: str) -> str:
    out: list[str] = []
    for raw in text.splitlines():
        in_str, buf = False, []
        for i, ch in enumerate(raw):
            if ch == '"': in_str = not in_str
            elif ch == "#" and not in_str:
                rest = raw[i + 1 : i + 7]
                if len(rest) == 6 and all(c in "0123456789abcdefABCDEF" for c in rest):
                    buf.append(ch); continue
                break
            buf.append(ch)
        if (line := "".join(buf).strip()): out.append(line)
    return " ".join(out)


def _split_args(arg_str: str) -> list[str]:
    parts, cur, in_str, depth = [], [], False, 0
    for ch in arg_str:
        if ch == '"': in_str = not in_str; cur.append(ch)
        elif not in_str and ch == "(": depth += 1; cur.append(ch)
        elif not in_str and ch == ")": depth = max(depth - 1, 0); cur.append(ch)
        elif ch == "," and not in_str and depth == 0:
            if (tok := "".join(cur).strip()): parts.append(tok)
            cur = []
        else: cur.append(ch)
    if (tok := "".join(cur).strip()): parts.append(tok)
    return parts


def _parse_value(tok: str) -> Any:
    tok = tok.strip()
    if len(tok) >= 2 and tok[0] == '"' and tok[-1] == '"': return tok[1:-1]
    if _HEX_RE.match(tok): return tok.lower()
    if tok in ("true", "false"): return tok == "true"
    if _CALL_RE.match(tok): return _parse_stage(tok)
    try: return int(tok)
    except ValueError:
        try: return float(tok)
        except ValueError as exc: raise ValueError(f"Invalid literal in .mat.pipe: {tok!r}") from exc

def _parse_stage(stage_str: str) -> tuple[str, list[Any], dict[str, Any]]:
    m = _CALL_RE.match(stage_str.strip())
    if not m: raise ValueError(f"Malformed pipeline stage: {stage_str!r}")
    fn, raw_args = m.group(1), m.group(2).strip(); pos, kw = [], {}
    for part in (_split_args(raw_args) if raw_args else []):
        eq, lp = part.find("="), part.find("(")
        if eq > 0 and not (part.startswith('"') and part.endswith('"')) and (lp < 0 or eq < lp):
            k, v = part.split("=", 1); kw[k.strip()] = _parse_value(v)
        else: pos.append(_parse_value(part))
    return fn, pos, kw

def _build_zone(pos: list[Any], kw: dict[str, Any], idx: int) -> dict[str, Any]:
    if not pos or not isinstance(pos[0], str): raise ValueError("zone() requires a string zone name")
    arch = kw.get("archetype", pos[1] if len(pos) > 1 else None)
    if not isinstance(arch, str): raise ValueError(f"zone({pos[0]!r}) requires archetype")
    return {"name": pos[0], "archetype": arch, "tint": kw.get("tint", "#ffffff"), "scale": float(kw.get("scale", 1.0)), "rough_bias": float(kw.get("rough_bias", 0.0)), "piloerection": float(kw.get("piloerection", 0.0)), "style": float(kw.get("style", 0.0)), "seed_offset": int(kw.get("seed_offset", 131 * (idx + 1)))}

def parse_mat_pipe(text: str) -> MatPipeRecipe:
    cleaned = _strip_comments(text)
    if not cleaned: raise ValueError("Empty .mat.pipe source")
    name, base, overlay = None, None, None; rec = MatPipeRecipe(name="", base={})
    for st in [s.strip() for s in cleaned.split("|>") if s.strip()]:
        fn, pos, kw = _parse_stage(st)
        if fn == "material":
            if not pos or not isinstance(pos[0], str): raise ValueError("material() requires a string name")
            name = pos[0]
        elif fn == "base":
            if not pos or not isinstance(pos[0], str): raise ValueError("base() requires an archetype name")
            base = {"archetype": pos[0], "tint": kw.get("tint", "#ffffff"), "scale": float(kw.get("scale", 1.0)), "rough_bias": float(kw.get("rough_bias", 0.0)), "seed": int(kw.get("seed", 42))}
            if "wind_exposure" in kw: rec.env["wind_exposure"] = float(kw["wind_exposure"])
        elif fn == "env": rec.env.update({k: float(v) for k, v in kw.items()})
        elif fn == "overlay":
            if not pos or not isinstance(pos[0], str): raise ValueError("overlay() requires an archetype name")
            overlay = {"archetype": pos[0], "mask": str(kw.get("mask", "cavity+noise")), "coverage": float(kw.get("coverage", 0.30)), "rim_mm": float(kw.get("rim_mm", 2.0)), "tint": kw.get("tint", "#ffffff"), "scale": float(kw.get("scale", 1.0))}
        elif fn == "weather": rec.weather.update({k: float(v) for k, v in kw.items()})
        elif fn == "deform":
            for k, v in kw.items():
                if k in ("regime", "stamp"): rec.deform[k] = str(v)
                elif k == "rim_push_mm": rec.deform["rim_volume_ratio"] = min(0.85, float(v) / max(float(kw.get("max_indent_mm", 50.0)), 1.0))
                else: rec.deform[k] = float(v)
        elif fn == "particles": rec.particles.update({k: (str(v) if k == "kind" else float(v)) for k, v in kw.items()})
        elif fn == "cloth": rec.cloth.update({k: float(v) for k, v in kw.items()})
        elif fn == "eco": rec.eco.update({k: float(v) for k, v in kw.items()})
        elif fn == "acoustic": rec._acoustic_explicit = True; rec.acoustic.update({k: (str(v) if k == "surface" else float(v)) for k, v in kw.items()})
        elif fn == "physical": rec.physical.update({k: (str(v) if k == "acoustic" else float(v)) for k, v in kw.items()})
        elif fn in ("zones", "zone"):
            z_cfg = rec.zones or {"transition_width": 0.06, "organic_noise_amp": 0.035, "items": []}
            if fn == "zone": z_cfg["items"].append(_build_zone(pos, kw, len(z_cfg["items"])))
            else:
                if "transition_width" in kw: z_cfg["transition_width"] = float(kw["transition_width"])
                if "organic_noise_amp" in kw: z_cfg["organic_noise_amp"] = float(kw["organic_noise_amp"])
                for item in pos:
                    if not (isinstance(item, tuple) and len(item) == 3 and item[0] == "zone"): raise ValueError(f"zones() requires zone(...) items, got {item!r}")
                    z_cfg["items"].append(_build_zone(item[1], item[2], len(z_cfg["items"])))
            rec.zones = z_cfg
        else: raise ValueError(f"Unknown .mat.pipe stage: {fn!r}")
    if not name: raise ValueError('Missing material("...") header')
    if not base: raise ValueError('Missing base("...") stage')
    rec.name, rec.base, rec.overlay = name, base, overlay
    if rec.deform["regime"] != "rigid" and rec.deform["plasticity"] > 0.0 and rec.deform.get("stamp", "none") == "none":
        rec.deform["stamp"] = "mud_showcase" if ("carroca" in name or "trilha" in name) else "boot"
    return rec

def _check_unit(val: float, label: str) -> None:
    if not (0.0 <= val <= 1.0): raise ValueError(f"{label} must be in [0, 1], got {val}")
def _hex_to_rgb01(hex_str: str) -> tuple[float, float, float]:
    m = _HEX_RE.match(hex_str)
    if not m: raise ValueError(f"Invalid hex color: {hex_str!r}")
    v = int(m.group(1), 16)
    return ((v >> 16) & 0xFF) / 255.0, ((v >> 8) & 0xFF) / 255.0, (v & 0xFF) / 255.0
def validate_recipe(recipe: MatPipeRecipe) -> dict[str, Any]:
    if not re.match(r"^[a-z0-9_]+$", recipe.name): raise ValueError(f"Invalid material name {recipe.name!r}")
    b_arch = recipe.base["archetype"]
    if b_arch not in ARCHETYPES: raise ValueError(f"Unknown base archetype: {b_arch!r}")
    _hex_to_rgb01(recipe.base["tint"])
    if not (0.0 < recipe.base["scale"] <= 16.0): raise ValueError(f"base.scale out of range: {recipe.base['scale']}")
    if not (-0.5 <= recipe.base["rough_bias"] <= 0.5): raise ValueError(f"base.rough_bias out of range: {recipe.base['rough_bias']}")
    if recipe.overlay:
        ov = recipe.overlay
        if ov["archetype"] not in ARCHETYPES: raise ValueError(f"Unknown overlay archetype: {ov['archetype']!r}")
        if ov["mask"] not in VALID_MASKS: raise ValueError(f"Invalid overlay.mask: {ov['mask']!r}")
        _check_unit(ov["coverage"], "overlay.coverage"); _hex_to_rgb01(ov["tint"])
        if not (0.0 <= ov["rim_mm"] <= 25.0): raise ValueError(f"overlay.rim_mm out of range: {ov['rim_mm']}")
    w, d, pt, cl, ec, ac = recipe.weather, recipe.deform, recipe.particles, recipe.cloth, recipe.eco, recipe.acoustic
    for k in ("wetness", "puddle", "porosity"): _check_unit(w[k], f"weather.{k}")
    if d["regime"] not in REGIMES: raise ValueError(f"Invalid deform.regime: {d['regime']!r}")
    if d["yield_stress_kpa"] <= 0.0 or d["stiffness_kpa"] <= 0.0: raise ValueError("deform yield_stress_kpa/stiffness_kpa must be > 0")
    for k in ("plasticity", "recovery_rate", "rim_volume_ratio"): _check_unit(d[k], f"deform.{k}")
    if not (0.0 <= d["max_indent_mm"] <= 150.0) or not (0.35 <= d["compact_darken"] <= 1.0) or not (20.0 <= d["angle_of_repose_deg"] <= 90.0): raise ValueError("deform bounds out of range")
    if d["stamp"] not in STAMP_MODES: raise ValueError(f"Invalid deform.stamp: {d['stamp']!r}")
    _check_unit(pt["loose_grain"], "particles.loose_grain"); _check_unit(pt["wind_drift"], "particles.wind_drift")
    for k in ("bend_stiffness", "stretch", "air_drag", "fuzz_sheen"): _check_unit(cl[k], f"cloth.{k}")
    if not (0.0 <= cl["density_gsm"] <= 2500.0): raise ValueError(f"cloth.density_gsm out of range: {cl['density_gsm']}")
    is_cloth = any(cl[k] > 0.0 for k in ("bend_stiffness", "stretch", "density_gsm", "air_drag", "fuzz_sheen"))
    if is_cloth and cl["density_gsm"] <= 0.0: raise ValueError("cloth.density_gsm must be > 0 when cloth is active")
    for k in ("fertility", "crevice_growth", "root_tint", "moisture_bias"): _check_unit(ec[k], f"eco.{k}")
    _check_unit(recipe.env["wind_exposure"], "env.wind_exposure")
    if ac["surface"] not in VALID_ACOUSTIC: raise ValueError(f"Invalid acoustic.surface: {ac['surface']!r}")
    _check_unit(ac["wear_rate"], "acoustic.wear_rate")
    phys_def = ARCHETYPE_PHYSICAL_DEFAULTS[b_arch].to_dict()
    if (unknown_phys := set(recipe.physical.keys()) - set(phys_def.keys())): raise ValueError(f"Unknown physical() fields: {sorted(unknown_phys)}")
    phys = {**phys_def, **recipe.physical}
    if "acoustic" not in recipe.physical and recipe._acoustic_explicit: phys["acoustic"] = ac["surface"]
    if not (0.0 <= phys["friction"] <= 2.0) or not (0.0 < phys["density_kg_m3"] <= 25000.0): raise ValueError("physical friction/density out of range")
    for k in ("elasticity", "flammability", "bend_stiffness", "stretch_resistance"): _check_unit(phys[k], f"physical.{k}")
    if phys["acoustic"] not in VALID_ACOUSTIC: raise ValueError(f"Invalid physical.acoustic: {phys['acoustic']!r}")
    if not recipe._acoustic_explicit and "acoustic" in recipe.physical: ac = {**ac, "surface": phys["acoustic"]}
    if recipe.zones:
        tw, amp, items = recipe.zones["transition_width"], recipe.zones["organic_noise_amp"], recipe.zones["items"]
        if not (0.005 <= tw <= 0.45) or not (0.0 <= amp <= 0.25) or len(items) < 2: raise ValueError("Invalid zones() params or <2 zones")
        seen_z: set[str] = set()
        for z in items:
            if not re.match(r"^[a-z0-9_]+$", z["name"]) or z["name"] in seen_z or z["archetype"] not in ARCHETYPES: raise ValueError(f"Invalid zone: {z['name']!r}")
            seen_z.add(z["name"]); _hex_to_rgb01(z["tint"])
            if not (0.0 < z["scale"] <= 16.0) or not (-0.5 <= z["rough_bias"] <= 0.5): raise ValueError(f"zone scale/rough out of range: {z['name']!r}")
            _check_unit(z["piloerection"], "zone.piloerection"); _check_unit(z["style"], "zone.style")
    effective_loose = round(pt["loose_grain"] * (1.0 - 0.85 * w["wetness"]), 6)
    is_deformable = d["regime"] != "rigid" and d["plasticity"] > 0.0 and d["max_indent_mm"] > 0.0
    contract = {"schema": "bob.material_dynamic_contract.v1", "name": recipe.name, "base": dict(recipe.base), "overlay": dict(recipe.overlay) if recipe.overlay else None, "zones": ({"transition_width": recipe.zones["transition_width"], "organic_noise_amp": recipe.zones["organic_noise_amp"], "items": [dict(z) for z in recipe.zones["items"]]} if recipe.zones else None), "weather": dict(w), "deform": dict(d), "particles": {**pt, "effective_loose": effective_loose}, "cloth": {**cl, "active": is_cloth}, "eco": dict(ec), "env": dict(recipe.env), "acoustic": dict(ac), "physical": phys}
    sink_30, _ = compute_sinkage_mm(contract, 30.0, 220.0, 1.35); sink_110, rim_110 = compute_sinkage_mm(contract, 110.0, 220.0, 1.35)
    z_arches = [z["archetype"] for z in recipe.zones["items"]] if recipe.zones else [b_arch]
    h_min = min(ARCHETYPES[a]["h_min"] for a in z_arches) - (d["max_indent_mm"] if is_deformable else 0.0)
    h_max = max(ARCHETYPES[a]["h_max"] for a in z_arches) + (d["max_indent_mm"] * d["rim_volume_ratio"] if is_deformable else 0.0) + (recipe.overlay["rim_mm"] if recipe.overlay else 0.0)
    contract["derived"] = {"is_deformable": is_deformable, "h_min_mm": round(h_min, 3), "h_max_mm": round(h_max, 3), "effective_loose": effective_loose, "puddle_accumulates_in_deform": bool(is_deformable and w["puddle"] > 0.0), "sinkage_30kg_mm": sink_30, "sinkage_110kg_mm": sink_110, "rim_110kg_mm": rim_110}
    return contract


def _emit_sample_block(var: str, arch: str, uv_expr: str, seed_expr: str) -> list[str]:
    meta = ARCHETYPES[arch]
    if meta["kind"] == "kit":
        return [f"    MaterialEvalOut {var} = {meta['fn']}({uv_expr}, eco);"]
    # All 8 module archetypes evaluate primary geometry in the XY plane (p_m.x, p_m.y, 0.0)
    p3 = f"float3(({uv_expr}).x * eco.scale_m, ({uv_expr}).y * eco.scale_m, 0.0f)"
    if meta["kind"] == "ff_bridge":
        return [
            f"    float {var}_hm, {var}_r, {var}_mt, {var}_cv; float3 {var}_al;",
            f"    mp_eval_forest_floor({p3}, {seed_expr}, {var}_hm, {var}_al, {var}_r, {var}_mt, {var}_cv);",
            f"    MaterialEvalOut {var} = mk_zero_eval_out(); {var}.height_mm = {var}_hm * 1000.0f; {var}.albedo = {var}_al; {var}.roughness = {var}_r; {var}.metallic = {var}_mt; {var}.cavity = saturate({var}_cv); {var}.ao = saturate(1.0f - {var}.cavity * 0.35f);",
        ]
    return [
        f"    {meta['params']} {var}_p = {meta['def']}({seed_expr});",
        f"    {meta['sample']} {var}_s = {meta['fn']}({p3}, {var}_p);",
        f"    MaterialEvalOut {var} = mk_zero_eval_out(); {var}.height_mm = {var}_s.height_m * 1000.0f; {var}.albedo = {var}_s.albedo_linear.rgb; {var}.roughness = {var}_s.roughness; {var}.metallic = {var}_s.metallic; {var}.cavity = saturate({var}_s.semantic_masks.w); {var}.ao = saturate(1.0f - {var}.cavity * 0.35f);",
    ]


def _tint_gain(hex_str: str) -> tuple[float, float, float] | None:
    if hex_str.lower() == "#ffffff": return None
    r, g, b = _hex_to_rgb01(hex_str)
    luma = max(0.2126 * r + 0.7152 * g + 0.0722 * b, 0.06)
    tl = 0.28 + 0.92 * luma
    return tuple(min(max((c / luma) * tl, 0.18), 1.85) for c in (r, g, b))  # type: ignore[return-value]


def emit_slang_wrapper(recipe: MatPipeRecipe, contract: dict[str, Any]) -> str:
    b_arch, o_arch = recipe.base["archetype"], (recipe.overlay["archetype"] if recipe.overlay else None)
    d, w = recipe.deform, recipe.weather
    use_deform = d["stamp"] != "none" and (contract["derived"]["is_deformable"] or d["regime"] == "rigid")
    use_wind_sand = b_arch == "dry_sand_dune" and recipe.env["wind_exposure"] < 0.999
    use_wet = w["wetness"] > 0.0 or w["puddle"] > 0.0
    h_min, h_span = contract["derived"]["h_min_mm"], max(contract["derived"]["h_max_mm"] - contract["derived"]["h_min_mm"], 1.0)

    lines = [f"// Auto-generated by mat_pipe.py for {recipe.name} (MIT)", "#define MAT_PIPE_NO_STANDALONE_ENTRY", '#include "material_kit.slang"']
    z_items = recipe.zones["items"] if recipe.zones else []
    all_arches = dict.fromkeys([*(z["archetype"] for z in z_items), b_arch, *([o_arch] if o_arch else [])])
    for arch in all_arches:
        meta = ARCHETYPES[arch]
        k = meta["kind"]
        lines.append(f'#include "{meta["slang"]}"' if k == "kit" else ("import mp_ff_bridge;" if k == "ff_bridge" else f"import materials.{arch};"))
    if use_wet: lines.append("import surface_wetness;")
    if use_deform or o_arch or use_wind_sand: lines.append('#include "mat_pipe/deform_stamp.slang"')

    b_seed = recipe.base["seed"]
    if z_items:
        lines += ["", "MaterialEvalOut evalMatPipeZone(int zi, float2 uv01, MaterialEcoTraits eco) {"]
        for idx, z in enumerate(z_items):
            cond = "if" if idx == 0 else ("else if" if idx < len(z_items) - 1 else "else")
            lines.append(f"    {cond} (zi == {idx}) {{" if cond != "else" else "    else {")
            lines.append(f"        MaterialEcoTraits ze = eco; ze.wear = {z['style']:.4f}f; float2 uz = frac(uv01 * {z['scale']:.4f}f);")
            lines += ["    " + ln.replace(", eco);", ", ze);") for ln in _emit_sample_block("zm", z["archetype"], "uz", f"{b_seed + z['seed_offset']}u + eco.seed")]
            if (ztg := _tint_gain(z["tint"])):
                lines.append(f"        zm.albedo = clamp(zm.albedo * float3({ztg[0]:.4f}f, {ztg[1]:.4f}f, {ztg[2]:.4f}f), float3(0.02f), float3(0.95f));")
            if abs(z["rough_bias"]) > 1e-5:
                lines.append(f"        zm.roughness = clamp(zm.roughness + ({z['rough_bias']:.4f}f), 0.04f, 1.0f);")
            if z["piloerection"] > 1e-5:
                lines.append(f"        zm.height_mm *= {1.0 + 0.16 * z['piloerection']:.4f}f; zm.roughness = clamp(zm.roughness - {0.04 * z['piloerection']:.4f}f, 0.04f, 1.0f);")
            lines.append("        return mk_clamp_pbr(zm); }")
        lines.append("}")
        nz = len(z_items)
        tw_b = min(max(recipe.zones["transition_width"] * nz, 0.12), 0.92)
        amp = recipe.zones["organic_noise_amp"]
        lines += [
            "", "MaterialEvalOut evalMatPipeRecipe(float2 uv01, MaterialEcoTraits eco) {",
            f"    float zn = (mk_fbm_tile(uv01, int2(4, 4), 3, 0.5f, {b_seed + 311}u) * 0.65f + mk_fbm_tile(uv01, int2(14, 14), 3, 0.55f, {b_seed + 521}u) * 0.35f - 0.5f) * {2.0 * amp:.4f}f;",
            f"    float zp = clamp(uv01.y + zn, 0.0f, 0.9999f) * {float(nz):.4f}f - 0.5f;",
            f"    int z0 = clamp(int(floor(zp)), 0, {nz - 1}); int z1 = min(z0 + 1, {nz - 1});",
            f"    float w_uv = smoothstep({0.5 - tw_b * 0.5:.4f}f, {0.5 + tw_b * 0.5:.4f}f, saturate(zp - float(z0)));",
            "    MaterialEvalOut m = evalMatPipeZone(z0, uv01, eco);",
            f"    if (z1 != z0 && w_uv > 1e-4f) {{ MaterialEvalOut m1 = evalMatPipeZone(z1, uv01, eco);",
            f"        float h_diff = clamp((m1.height_mm - m.height_mm) / {h_span:.2f}f, -1.0f, 1.0f) * 0.32f;",
            f"        float h_mic = (mk_fbm_tile(uv01, int2(28, 28), 2, 0.5f, {b_seed + 733}u) - 0.5f) * {2.4 * amp:.4f}f;",
            "        float bz = smoothstep(0.0f, 1.0f, saturate(w_uv + clamp(h_diff + h_mic, -0.35f, 0.35f) * (4.0f * w_uv * (1.0f - w_uv))));",
            "        m.height_mm = lerp(m.height_mm, m1.height_mm, bz); m.albedo = lerp(m.albedo, m1.albedo, bz); m.roughness = lerp(m.roughness, m1.roughness, bz);",
            "        m.metallic = lerp(m.metallic, m1.metallic, bz); m.ao = lerp(m.ao, m1.ao, bz); m.cavity = lerp(m.cavity, m1.cavity, bz); m.porosity = lerp(m.porosity, m1.porosity, bz); }",
        ]
    else:
        lines += ["", "MaterialEvalOut evalMatPipeRecipe(float2 uv01, MaterialEcoTraits eco) {", f"    float2 uv_b = frac(uv01 * {recipe.base['scale']:.4f}f);"]
        lines += _emit_sample_block("m", b_arch, "uv_b", f"{b_seed}u + eco.seed")
        if use_wind_sand:
            lines.append(f"    ds_apply_wind_exposure_sand(m, uv_b, {recipe.env['wind_exposure']:.4f}f, {b_seed}u + eco.seed);")
        if (tg := _tint_gain(recipe.base["tint"])):
            lines.append(f"    m.albedo = clamp(m.albedo * float3({tg[0]:.4f}f, {tg[1]:.4f}f, {tg[2]:.4f}f), float3(0.02f), float3(0.95f));")
        if abs(recipe.base["rough_bias"]) > 1e-5:
            lines.append(f"    m.roughness = clamp(m.roughness + ({recipe.base['rough_bias']:.4f}f), 0.04f, 1.0f);")

    if recipe.overlay and o_arch:
        ov = recipe.overlay
        lines.append(f"    float2 uv_o = frac(uv01 * {ov['scale']:.4f}f);")
        lines += _emit_sample_block("mo", o_arch, "uv_o", f"{b_seed + 97}u + eco.seed")
        if (otg := _tint_gain(ov["tint"])):
            lines.append(f"    mo.albedo = clamp(mo.albedo * float3({otg[0]:.4f}f, {otg[1]:.4f}f, {otg[2]:.4f}f), float3(0.02f), float3(0.95f));")
        n_expr = f"mk_fbm_tile(uv01, int2(4, 4), 3, 0.5f, {b_seed + 193}u)"
        m_expr = (f"saturate(lerp({n_expr}, m.cavity, 0.45f) + ({ov['coverage'] - 0.5:.4f}f))" if ov["mask"] == "cavity+noise"
                  else (f"saturate(lerp({n_expr}, smoothstep(0.35f, 0.78f, uv01.y), 0.52f) + ({ov['coverage'] - 0.5:.4f}f))" if ov["mask"] == "slope+noise"
                  else (f"saturate(m.cavity + ({ov['coverage'] - 0.5:.4f}f))" if ov["mask"] == "cavity" else f"saturate({n_expr} + ({ov['coverage'] - 0.5:.4f}f))")))
        lines.append(f"    ds_height_blend_overlay(m, mo, {m_expr}, {h_min:.2f}f, {h_span:.2f}f, {ov['rim_mm']:.3f}f);")

    if use_deform:
        lines += [f"    DeformParams dp = ds_default_params({b_seed}u);",
                  f"    dp.regime = {REGIMES[d['regime']]}u; dp.yield_stress_kpa = {d['yield_stress_kpa']:.2f}f; dp.stiffness_kpa = {d['stiffness_kpa']:.2f}f; dp.plasticity = {d['plasticity']:.4f}f;",
                  f"    dp.recovery_rate = {d['recovery_rate']:.4f}f; dp.max_indent_mm = {d['max_indent_mm']:.3f}f; dp.rim_volume_ratio = {d['rim_volume_ratio']:.4f}f; dp.compact_darken = {d['compact_darken']:.4f}f; dp.angle_of_repose_deg = {d['angle_of_repose_deg']:.2f}f;",
                  f"    dp.wetness = {w['wetness']:.4f}f; dp.porosity = {w['porosity']:.4f}f; dp.stamp_mode = {STAMP_MODES[d['stamp']]}u; dp.track_gauge = {d['track_gauge']:.4f}f;",
                  "    ds_apply_deform(m, uv01, dp);"]
    if use_wet:
        lines += [f"    WetnessParams wp = defaultWetnessParams(); wp.wetness = {w['wetness']:.4f}f; wp.puddle_level = {w['puddle']:.4f}f; wp.porosity = {w['porosity']:.4f}f; wp.height_span_mm = {h_span:.2f}f;",
                  f"    WetnessSample ws = {{ m.albedo, m.roughness, float3(0.0f, 1.0f, 0.0f), m.metallic, saturate((m.height_mm - ({h_min:.2f}f)) / {h_span:.2f}f), m.ao, 0.04f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f }};",
                  "    sw_apply_wetness_puddle(ws, wp, float3(uv01.x * eco.scale_m, 0.0f, uv01.y * eco.scale_m), float3(0.0f, 1.0f, 0.0f));",
                  "    m.albedo = ws.albedo; m.roughness = ws.roughness; m.ao = ws.ao;"]
    lines += [f"    m.porosity = {w['porosity']:.4f}f;", "    return mk_clamp_pbr(m);", "}"]
    return "\n".join(lines) + "\n"

def write_wrapper_files(recipe: MatPipeRecipe, contract: dict[str, Any], slang_path: Path) -> None:
    slang_path.parent.mkdir(parents=True, exist_ok=True)
    slang_path.write_text(emit_slang_wrapper(recipe, contract), encoding="utf-8")
    arches = {recipe.base["archetype"], *([recipe.overlay["archetype"]] if recipe.overlay else []), *([z["archetype"] for z in recipe.zones["items"]] if recipe.zones else [])}
    if "forest_floor_leaf_litter" in arches: (slang_path.parent / "mp_ff_bridge.slang").write_text(FF_BRIDGE_SLANG, encoding="utf-8")

def render_recipe(recipe_path: Path, out_dir: Path, skip_vps: bool = True, stamp_override: str | None = None) -> dict[str, Any]:
    t0 = time.perf_counter()
    recipe = parse_mat_pipe(recipe_path.read_text(encoding="utf-8"))
    if stamp_override is not None: recipe.deform["stamp"] = stamp_override
    contract = validate_recipe(recipe)
    out_dir.mkdir(parents=True, exist_ok=True)
    contract_path, slang_path = out_dir / f"{recipe.name}.contract.json", out_dir / f"{recipe.name}.wrapper.slang"
    contract_path.write_text(json.dumps(contract, indent=2) + "\n", encoding="utf-8")
    write_wrapper_files(recipe, contract, slang_path)
    cmd = [sys.executable, str(MAT_BENCH_PY), "--slang", str(slang_path), "--entry", "evalMatPipeRecipe", "--out", str(out_dir), "--seed", str(recipe.base["seed"]), "--h-min-mm", str(contract["derived"]["h_min_mm"]), "--h-max-mm", str(contract["derived"]["h_max_mm"]), "--wetness", str(recipe.weather["wetness"])] + (["--skip-vps"] if skip_vps else [])
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0: raise RuntimeError(f"mat_bench.py failed for {recipe.name}:\n{r.stderr}\n{r.stdout}")
    bench = json.loads(r.stdout)
    bench.update({"recipe": recipe.name, "total_wall_time_s": round(time.perf_counter() - t0, 3), "contract_path": str(contract_path), "wrapper_slang_path": str(slang_path), "derived": contract["derived"]})
    return bench

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Bob .mat.pipe Industrial Compiler")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p_c = sub.add_parser("contract"); p_c.add_argument("recipe", type=Path); p_c.add_argument("--out", type=Path, default=None)
    p_e = sub.add_parser("emit"); p_e.add_argument("recipe", type=Path); p_e.add_argument("--out", type=Path, required=True)
    p_r = sub.add_parser("render"); p_r.add_argument("recipe", type=Path); p_r.add_argument("--out", type=Path, required=True); p_r.add_argument("--with-vps", action="store_true"); p_r.add_argument("--stamp", type=str, default=None)
    p_v = sub.add_parser("validate"); p_v.add_argument("target", type=Path)
    args = ap.parse_args(argv)
    if args.cmd == "contract":
        txt = json.dumps(validate_recipe(parse_mat_pipe(args.recipe.read_text(encoding="utf-8"))), indent=2) + "\n"
        if args.out: args.out.parent.mkdir(parents=True, exist_ok=True); args.out.write_text(txt, encoding="utf-8")
        else: print(txt, end="")
    elif args.cmd == "emit":
        rec = parse_mat_pipe(args.recipe.read_text(encoding="utf-8")); write_wrapper_files(rec, validate_recipe(rec), args.out)
    elif args.cmd == "render": print(json.dumps(render_recipe(args.recipe, args.out, skip_vps=not args.with_vps, stamp_override=args.stamp), indent=2))
    elif args.cmd == "validate":
        files = sorted(args.target.rglob("*.mat.pipe")) if args.target.is_dir() else [args.target]
        for f in files: validate_recipe(parse_mat_pipe(f.read_text(encoding="utf-8")))
        print(json.dumps({"validated": len(files), "status": "ok"}))
    return 0

if __name__ == "__main__": raise SystemExit(main())
