<p align="center"><img src="docs/assets/plumb-banner.jpg" alt="plumb — Procedural GPU Material & Asset Engine in Slang" width="100%"></p>

# plumb

[![plumb CPU CI](https://github.com/SouzaRodrigo61/plumb/actions/workflows/ci.yml/badge.svg)](https://github.com/SouzaRodrigo61/plumb/actions/workflows/ci.yml)

**Procedural GPU material and asset engine in Slang (`.mat.pipe`, `F_v4` + BC7, PBR/GLB/USDZ export).**

> **Attribution:** `plumb` is built upon and evolved from **[Bndrwe/bob](https://github.com/Bndrwe/bob)** (MIT License, base commit `689603988d`), preserving its full Git history. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for copyright and licensing details.

---

## Visual Showcase (100% Procedural GPU Renders)

Unlike the repository header banner above (project brand artwork), all images in this section are **unretouched GPU renders** generated directly by this repository on **Apple M4 Pro (Metal)** using **100% procedural Slang shaders & geometry** with **0 input PNG textures**.

### Core Procedural Assets & `.mat.pipe` / `F_v4` Materials

| Procedural Rooster — 3/4 View (Core) | Procedural Rooster — Head & Plumage Close-up (Core) |
| :---: | :---: |
| ![Procedural rooster 3/4 view](docs/assets/rooster_3q.jpg) | ![Procedural rooster head close-up](docs/assets/rooster_closeup.jpg) |
| *`bench/cases/fauna/210_rooster_360_audit.pipe` rendered via `target/bob-metal` (Apple M4 Pro, Metal ray tracing, 64 spp, 55.3k tris, 0 input textures). Integrates 8 procedural avian Slang shaders (`tools/slang/proc_plumage_avian.slang`): comb/wattle skin pores, horn beak, silky hackles, iridescent sickle tail, layered coverts, and scutellate podotheca.* | *Close-up of the same procedural rooster asset (Apple M4 Pro, Metal, 64 spp, 0 input textures) showing procedural comb papillae, recessed eye/eyelids, keratin beak, and micro-barb hackle plumage shading.* |

![Procedural PBR material archetypes grid](docs/assets/materials_fv4_grid.jpg)
*Core `.mat.pipe` / `F_v4` procedural PBR material showcase cooked on **Apple M4 Pro (Metal, 0 input PNG textures)** via `./plumb cook --showcase`: Granite & Moss (`granite.slang`), Oak Bark & Moss (`tree_bark.slang`), Desert Sand Dune (`dry_sand_dune.slang`), Rooster Hackle (`avian_hackle_saddle.slang`), Wet Iridescent Scales (`fish_scales.slang`), and Curled Wool Fleece (`fur_wool_curled.slang`).*

### Experimental Research PoC (`research/surface-poc/forest/`)

![Forest understory research PoC](docs/assets/forest_understory_poc.jpg)
*Experimental research proof-of-concept (`research/surface-poc/forest/forest_bench.py`, Apple M4 Pro, Metal, 100% procedural Slang bark/foliage/ground/understory shaders, 0 input textures). Included strictly as a scene-scale material composition study—not a production terrain engine.*

---

## Scope & Architecture

`plumb` focuses on **procedural 3D assets and GPU-authored PBR materials**:

- **Declarative `.mat.pipe` compiler** (`research/surface-poc/mat_pipe/mat_pipe.py`) compiling human- and agent-readable material recipes into cross-target Slang shader wrappers and validated physical contracts (`MaterialPhysicalProfile`, Bekker-Wong contact mechanics, acoustic/roughness metadata).
- **31 procedural Slang material archetypes** (`research/surface-poc/materials/`, including `materials/avian/`), covering stone, wood, brick, plaster, snow, sand, moss, leaf litter, fabric, leather, metal, ceramic, ice, foliage, skin/pores, scales, fur, and layered plumage, plus a **multi-zone organic DSL** (`zones(...)`) for composite biological assets.
- **`F_v4` GPU bake & BC7 texture pipeline** (`research/surface-poc/fv4/`, `research/surface-poc/mat_pipe/mat_cook.py`) baking 2D PBR maps (`albedo`, `normal`, `orm`, `height`), hardware-friendly BC7 blocks, and `.glb` packages with embedded physical/zone metadata.
- **Blender-to-Slang & MaterialX translator** (`tools/blend_to_slang.py`) converting procedural Blender shader node graphs into Slang and `.mtlx`.
- **Typed GPU interaction interfaces** (`ContactStamp` 48-byte ABI in `mat_pipe/deform_stamp.slang` and `BiomeRecipe` 304-byte ABI in `biome/biome_recipe.slang`).

> **Research PoCs note:** The biome, understory, and geological composition studies under `research/surface-poc/biome/` and `research/surface-poc/forest/` are **experimental research proof-of-concepts** exploring how `plumb` materials compose at scene scale. `plumb` does **not** claim to be a production geological terrain engine.

---

## Inherited from `Bndrwe/bob` vs New in `plumb`

### Inherited from `Bndrwe/bob` (base commit `689603988d`)
- **Rattle core & `.pipe` CAD/modeling language** (`src/*.rt`, `kernel/src/lib.rt`): CSG booleans, bevels, lofts, sweeps, revolves, gears, threads, skeletons, and watertight mesh diagnostics.
- **Exporters & interop**: `.glb`, `.usdz`, `.stl`, `.obj`, `.3mf`, `.step`, `.fbx` (`bob-fbx`), Blender import add-on (`tools/blender/`), live preview (`tools/live/`), and MCP server (`tools/mcp/`).
- **CPU path tracer & native build backends** (`tools/native/`, `tools/gpu/`, `tools/metal/`, `tools/optix/`).

### New in `plumb`
- **`.mat.pipe` declarative material DSL & compiler** (`research/surface-poc/mat_pipe/mat_pipe.py`) with 57 catalog recipes across biomes, materials, wearables, and fauna, plus multi-zone organic composition (`zones(...)`).
- **31 clean-room Slang material shaders** (`research/surface-poc/materials/`) with deterministic CPU/GPU invariant test suites (`research/surface-poc/tests/`).
- **`F_v4` + BC7 GPU cooker & `.glb` packager** (`research/surface-poc/mat_pipe/mat_cook.py`, `research/surface-poc/fv4/adaptive_bake.py`).
- **Blender shader graph -> Slang / MaterialX compiler** (`tools/blend_to_slang.py`).
- **48-byte `ContactStamp` & 304-byte `BiomeRecipe` Slang ABIs**, plus research PoCs for understory and biome material composition (`research/surface-poc/biome/`, `research/surface-poc/forest/`).
- **`./plumb` lightweight CLI entrypoint** wrapping the `.mat.pipe` compiler, cooker, and Blender-to-Slang translator without breaking existing `bob` workflows.

---

## Platform Support & Evidence Rigor

### Cross-API Compilation vs Validated GPU Execution
- **Shader compilation (`slangc`)**: Slang material modules and entrypoints are compiled and verified against **Metal MSL**, **Vulkan SPIR-V 1.5**, and **D3D12 HLSL SM 6.0** (plus CPU `shader-sharedlib` for deterministic invariant testing).
- **GPU runtime execution**: Actual GPU rendering, baking, and hardware timing have been **validated only on Apple Metal (macOS arm64, Apple M4 Pro)**. Vulkan and D3D12 runtime hosts are not yet implemented or benchmarked.
- **USDZ / Apple ecosystem**: While `.usdz` export is inherited from `Bndrwe/bob`, compatibility with Reality Composer Pro has **not** been tested and is not claimed.
- **Automated visual checks**: Any internal VLM / automated visual-judge tooling referenced in `docs/` is strictly a heuristic regression smoke check and is **never** presented as human perceptual certification or an AAA studio benchmark.

### Measured Metrics & Memory Footprint

| Metric | Stage / Scope | Measurement | Provenance |
| --- | --- | --- | --- |
| **BC7 Texture VRAM (`F_v4` vs `F_v3.5`)** | 2 × 2048×2048 mipmapped PBR textures (`RGBA8` vs `BC7` 8 bpp) | **42.67 MB -> 10.67 MB** (4.0× reduction) | Deterministic buffer math & cooker output (`research/surface-poc/fv4/adaptive_bake.py`, `mat_cook.py`) |
| **Deterministic `.mat.pipe` + Slang suite** | 57 catalog recipes, 31 archetypes, Bekker-Wong physics, multi-zone DSL, cross-API `slangc` | **100% PASS** (CPU + `slangc` CI; full 17 tests incl. Metal cook/render on macOS arm64) | Reproduced locally & in GitHub Actions CPU CI |
| **Historical M4 Pro GPU benchmarks** | Apple M4 Pro, 1920×1080 (`arena/` isolated Near material pass vs `biome/` & `forest/` full research PoC passes) | Recorded in `docs/BASELINE.md` and `research/surface-poc/docs/worker_f_arena_perf.md` | Historical local Metal `GPUStartTime`/`GPUEndTime` logs (isolated Near pass is not comparable to full multi-pass biome PoCs) |

---

## Quickstart

### Prerequisites
- **Python 3.10+** (standard library only for the `.mat.pipe` compiler, `blend_to_slang`, and CPU tests)
- **`slangc`** (optional for pure contract/AST validation; required for Slang cross-target compilation and CPU `shader-sharedlib` material tests — e.g. from [shader-slang/slang releases](https://github.com/shader-slang/slang/releases))
- **macOS arm64 with Xcode / Metal** (only required for GPU `render` and `cook` commands)

### 1. Validate & Compile a `.mat.pipe` Recipe
```sh
# Validate a recipe and inspect its physical contract (JSON)
./plumb contract research/surface-poc/mat_pipe/catalog/fauna/galo_adulto_completo.mat.pipe

# Emit a standalone Slang shader wrapper for the recipe
./plumb emit research/surface-poc/mat_pipe/catalog/biomes/neve_alpina_pegadas.mat.pipe
```

### 2. Translate a Blender Shader Preset to Slang / MaterialX
```sh
./plumb blend-to-slang --help
```

### 3. Run the Deterministic Verification Suite (CPU-only)
```sh
# Declarative .mat.pipe compiler, 31 archetypes, 57 recipes, Bekker-Wong physics & Slang compilation
python3 research/surface-poc/tests/test_mat_pipe.py

# Blender shader graph -> Slang / MaterialX translator
python3 bench/test_blend_to_slang.py

# Organic skin/pores Slang cross-target compile + 64x64 CPU PBR invariants
python3 research/surface-poc/tests/test_organic_skin_pores.py
```

### 4. Cook PBR Textures, BC7 Blocks & `.glb` (Apple Metal, macOS arm64)
```sh
./plumb cook research/surface-poc/mat_pipe/catalog/fauna/galo_adulto_completo.mat.pipe \
  --out /tmp/plumb-cook-demo --res 512 --bc7 --glb --showcase
```

---

## License

MIT License (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). All code and procedural generators adhere strictly to **MIT / Apache-2.0 / CC0-1.0** with zero copyleft, non-commercial, or SMPL/SMPL-X assets.
