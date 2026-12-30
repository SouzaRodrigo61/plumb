#pragma once
// =============================================================================
// Bob Procedural Material: Avian Podotheca (Tarsal Scutes & Plantar Reticula)
// Zone 1 (scute_mask -> 1.0): Wide horizontal arched scutes (escutelas),
//   width:height ~2.8:1..3.6:1, thick keratinized distal lip, deep horizontal
//   Contact AO groove, vertical keratin wear striations, paler dry lip edge.
// Zone 2 (scute_mask -> 0.0): Non-overlapping convex polygonal reticula
//   (plump rounded pebble domes 1.5-3.5 mm packed organically, zero mud cracks).
// Transition (0 < scute_mask < 1): Organic scutella bridge band.
// License: MIT (100% clean-room). Targets: Metal MSL/AIR, SPIR-V 1.5, HLSL, CPU.
// =============================================================================

#include "../../material_kit.slang"

MaterialEcoTraits defaultAvianPodothecaEcoTraits(uint seed = 42u) {
    MaterialEcoTraits eco = mk_default_eco_traits(seed);
    eco.wetness = 0.0f; eco.wear = 0.38f; eco.moss_cover = 0.0f; eco.dust = 0.08f; eco.scale_m = 0.90f;
    return eco;
}

// Wide horizontal arched avian scute SDF (positive inside plate, 0 at rim).
static float ap_scute_sdf(float2 loc, float arch_var, float lip_notch) {
    float ax = abs(loc.x);
    float half_w = lerp(1.02f, 0.88f, smoothstep(-0.30f, 0.85f, loc.y));
    float x_norm = saturate(ax / max(half_w, 0.25f));
    float arch   = (0.20f + 0.11f * arch_var) * (1.0f - x_norm * x_norm);
    float dx = ax - half_w;
    float dy = max(loc.y - (0.60f + arch + lip_notch), -0.82f - loc.y);
    float rad = 0.28f;
    float2 q = max(float2(dx, dy) + float2(rad, rad), float2(0.0f, 0.0f));
    return -(length(q) + min(max(dx + rad, dy + rad), 0.0f) - rad);
}

struct ApZoneSample {
    float height_mm, crown, lip_dry, groove, under_ao, stria_v, cell_tone, cell_warm;
};

// Zone 1: Stacked wide horizontal arched scutes (front of tarsus & top of toes).
static ApZoneSample ap_eval_scutes(float2 uv01, float joint_flex, uint seed) {
    float flex = saturate(mk_finite_safe(joint_flex, 0.0f));
    // Organic limb contour warp + anatomical tarsus-to-joint pitch gradation (exact periodic)
    float2 uv_w = mk_domain_warp_tile(uv01, int2(2, 2), 0.062f, seed + 11u);
    uv_w = mk_domain_warp_tile(uv_w, int2(5, 7), 0.022f, seed + 29u);
    float pitch_grad = 0.052f * sin(uv01.y * MK_TAU + 0.65f) + 0.022f * cos(uv01.x * MK_TAU);
    uv_w.y = frac(uv_w.y + pitch_grad);

    // Width:height ~3.4:1 (4 cols x 15 rows -> ~2 broad staggered columns in center 55%)
    int2 grid = int2(4, 15);
    float2 fgrid = float2(float(grid.x), float(grid.y) * (1.0f + flex * 0.65f));
    float2 q = float2(frac(uv_w.x) * fgrid.x, frac(uv_w.y) * fgrid.y);
    int base_y = int(floor(q.y));
    float fy = q.y - float(base_y);

    float edge_n1 = mk_fbm_tile(uv_w, int2(14, 30), 3, 0.52f, seed + 53u) * 2.0f - 1.0f;
    float edge_n2 = mk_vnoise_tile(uv_w, int2(40, 80), seed + 79u) * 2.0f - 1.0f;
    float lip_notch = edge_n1 * 0.068f + edge_n2 * 0.028f;

    // Crisp fine vertical keratin wear striations & micro-fluting across horizontal plates
    float vert_stria = saturate(
        mk_ridged_tile(uv_w, int2(160, 18), 3, 0.55f, seed + 97u) * 0.66f +
        mk_fbm_tile(uv_w, int2(88, 12), 2, 0.52f, seed + 113u) * 0.34f
    );

    float best_prio = -1e9f, best_h = -2.3f, second_h = -2.6f, best_dedge = -1.0f;
    float best_lip = 0.0f, best_crown = 0.0f, best_tone = 0.5f, best_warm = 0.5f;
    float sh_m2 = 0.0f, sh_m1 = 0.0f, sh_0 = 0.0f;
    int best_dy = 99, y_per = max(int(round(fgrid.y)), 1);

    for (int dy = -2; dy <= 1; ++dy) {
        int row_w = mk_wrap_i(base_y + dy, y_per);
        float row_stagger = ((row_w & 1) != 0) ? 0.42f : 0.0f;
        float row_drift   = (mk_hash21(int2(row_w, 5), seed + 131u) - 0.5f) * 0.28f;
        float qx_row      = q.x - row_stagger - row_drift;
        int base_x        = int(floor(qx_row));
        float fx_row      = qx_row - float(base_x);

        for (int dx = -1; dx <= 1; ++dx) {
            int col_w = mk_wrap_i(base_x + dx, grid.x);
            int2 cid = int2(col_w, row_w);
            float2 rnd  = mk_hash22(cid, seed + 173u);
            float  rnd3 = mk_hash21(cid, seed + 227u);
            float  rnd4 = mk_hash21(cid, seed + 281u);

            float2 diff = float2(fx_row - (float(dx) + 0.5f + (rnd.x - 0.5f) * 0.22f),
                                 fy     - (float(dy) + 0.5f + (rnd.y - 0.5f) * 0.22f));
            float2 loc = mk_rot2(diff, (rnd3 - 0.5f) * 0.14f);
            loc = float2(loc.x * (1.70f / lerp(0.82f, 1.20f, rnd.x)),
                         loc.y * (1.28f / lerp(0.82f, 1.20f, rnd.y)));

            float d_edge = ap_scute_sdf(loc, rnd4, lip_notch);

            // Deep horizontal contact AO groove tucked directly under overhanging distal lip
            if (d_edge > -0.44f && d_edge <= 0.03f && loc.y > 0.14f) {
                float sh = smoothstep(-0.42f, 0.02f, d_edge);
                if (dy == -2) sh_m2 = max(sh_m2, sh);
                else if (dy == -1) sh_m1 = max(sh_m1, sh);
                else if (dy == 0)  sh_0  = max(sh_0, sh);
            }

            if (d_edge > 0.0f) {
                float ramp = smoothstep(-0.74f, 0.56f, loc.y);
                float bevel = smoothstep(0.0f, 0.23f, d_edge);
                float bevel_round = sqrt(saturate(bevel * (2.0f - bevel)));
                float dome = sqrt(saturate(1.0f - (loc.x * loc.x) * 0.48f) * saturate(1.0f - (loc.y * loc.y) * 0.50f));
                float lip_band = smoothstep(0.02f, 0.12f, d_edge) * (1.0f - smoothstep(0.12f, 0.34f, d_edge))
                               * smoothstep(0.06f, 0.54f, loc.y);
                float growth_band = sin(loc.y * 12.0f + rnd4 * MK_TAU) * 0.5f + 0.5f;

                float step_mm = (2.30f + 0.45f * flex) * lerp(0.82f, 1.20f, rnd3);
                float h_mm = -2.35f + step_mm * bevel_round * (0.42f + 0.58f * ramp)
                           + dome * 1.48f * bevel + lip_band * 0.62f
                           + (vert_stria - 0.5f) * 0.54f * bevel + (growth_band - 0.5f) * 0.22f * bevel;

                float prio = float(-dy) * 10.0f + bevel * 1.6f + rnd3 * 0.12f;
                if (prio > best_prio) {
                    second_h = best_h; best_prio = prio; best_dy = dy; best_h = h_mm;
                    best_dedge = d_edge; best_lip = lip_band;
                    best_crown = smoothstep(0.12f, 0.42f, d_edge) * dome;
                    best_tone = rnd.x; best_warm = rnd4;
                } else if (h_mm > second_h) {
                    second_h = h_mm;
                }
            }
        }
    }

    float up_shadow = 0.0f;
    if (best_dy > -2) up_shadow = max(up_shadow, sh_m2);
    if (best_dy > -1) up_shadow = max(up_shadow, sh_m1);
    if (best_dy > 0)  up_shadow = max(up_shadow, sh_0);

    ApZoneSample o;
    float in_plate = (best_dedge > 0.0f) ? 1.0f : 0.0f;
    float hinge_h  = -3.05f - flex * 0.40f;
    o.height_mm = (in_plate > 0.5f) ? lerp(max(second_h, hinge_h), best_h, smoothstep(0.0f, 0.082f, best_dedge)) : hinge_h;
    o.crown     = best_crown * in_plate;
    o.lip_dry   = best_lip * in_plate;
    o.groove    = saturate(max(1.0f - smoothstep(0.0f, 0.048f, best_dedge), up_shadow * 0.54f));
    o.under_ao  = saturate(up_shadow * (0.92f + 0.08f * flex) + (1.0f - in_plate) * 0.90f);
    o.stria_v   = vert_stria;
    o.cell_tone = best_tone;
    o.cell_warm = best_warm;
    return o;
}

// Zone 2: Non-overlapping plump convex pebble reticula (ZERO Voronoi mud cracks!).
static ApZoneSample ap_eval_reticula(float2 uv01, float scutella_stretch, uint seed) {
    float2 uv_w = mk_domain_warp_tile(uv01, int2(3, 3), 0.042f, seed + 311u);
    uv_w = mk_domain_warp_tile(uv_w, int2(8, 8), 0.014f, seed + 353u);

    int2 grid = int2(22, 23);
    float2 q = frac(uv_w) * float2(grid);
    int2 base = clamp(int2(floor(q)), int2(0, 0), grid - int2(1, 1));
    float2 f = q - float2(base);

    float best_dome = 0.0f, second_dome = 0.0f, best_h = 0.0f;
    float2 best_id = float2(0.5f, 0.5f);

    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            int2 cell = mk_wrap_step1_i2(base + int2(dx, dy), grid);
            float2 rnd  = mk_hash22(cell, seed + 389u);
            float  rnd3 = mk_hash21(cell, seed + 431u);
            float2 ctr  = float2(float(dx), float(dy)) + lerp(float2(0.20f, 0.20f), float2(0.80f, 0.80f), rnd);
            float2 loc  = mk_rot2(f - ctr, (rnd3 - 0.5f) * 1.20f * (1.0f - scutella_stretch * 0.65f));
            float rx = lerp(0.56f, 0.76f, rnd.x) * (1.0f + scutella_stretch * 0.36f);
            float ry = lerp(0.52f, 0.72f, rnd.y) * (1.0f - scutella_stretch * 0.05f);
            float2 u = float2(loc.x / rx, loc.y / ry);
            float r2 = dot(u, u);

            float d = max(sqrt(saturate(1.0f - r2 * 0.90f)), exp2(-r2 * 1.90f) * 0.20f) * lerp(0.80f, 1.20f, rnd3);
            if (d > best_dome) {
                second_dome = best_dome; best_dome = d;
                best_h = lerp(0.80f, 1.24f, rnd3); best_id = rnd;
            } else if (d > second_dome) {
                second_dome = d;
            }
        }
    }

    float dome_sep   = max(best_dome - second_dome, 0.0f);
    float pebble_cap = saturate(best_dome * 0.92f);
    float valley     = smoothstep(0.30f, 0.02f, dome_sep) * (1.0f - smoothstep(0.52f, 0.94f, pebble_cap));
    float micro_tex  = mk_fbm_tile(uv_w, int2(64, 64), 3, 0.55f, seed + 467u);

    ApZoneSample o;
    o.height_mm = -2.45f + pebble_cap * 2.85f * best_h - valley * 0.58f + (micro_tex - 0.5f) * 0.28f;
    o.crown     = smoothstep(0.38f, 0.90f, pebble_cap);
    o.lip_dry   = smoothstep(0.66f, 0.96f, pebble_cap) * 0.36f;
    o.groove    = saturate(valley * 0.86f + (1.0f - smoothstep(0.18f, 0.54f, pebble_cap)) * 0.48f);
    o.under_ao  = saturate(valley * 0.78f + (1.0f - smoothstep(0.22f, 0.70f, pebble_cap)) * 0.42f);
    o.stria_v   = micro_tex;
    o.cell_tone = best_id.x;
    o.cell_warm = best_id.y;
    return o;
}

static ApZoneSample ap_blend_zone(ApZoneSample a, ApZoneSample b, float t) {
    ApZoneSample o;
    o.height_mm = lerp(a.height_mm, b.height_mm, t); o.crown     = lerp(a.crown,     b.crown,     t);
    o.lip_dry   = lerp(a.lip_dry,   b.lip_dry,   t); o.groove    = lerp(a.groove,    b.groove,    t);
    o.under_ao  = lerp(a.under_ao,  b.under_ao,  t); o.stria_v   = lerp(a.stria_v,   b.stria_v,   t);
    o.cell_tone = lerp(a.cell_tone, b.cell_tone, t); o.cell_warm = lerp(a.cell_warm, b.cell_warm, t);
    return o;
}

static MaterialEvalOut ap_eval_core(float2 uv01, float scute_mask, float joint_flex, MaterialEcoTraits eco) {
    uint s = eco.seed;
    float wear = saturate(mk_finite_safe(eco.wear, 0.38f));
    float dust = saturate(mk_finite_safe(eco.dust, 0.08f));
    float sm   = saturate(mk_finite_safe(scute_mask, 0.5f));
    float flex = saturate(mk_finite_safe(joint_flex, 0.0f));

    float macro_wave = mk_fbm_tile(uv01, int2(2, 2), 3, 0.50f, s + 17u);
    float mid_mottle = mk_fbm_tile(uv01, int2(4, 4), 4, 0.54f, s + 43u);
    float blotch_var = mk_fbm_tile(uv01, int2(7, 7), 3, 0.54f, s + 67u);

    float edge_jitter = (mk_fbm_tile(uv01, int2(4, 9), 3, 0.54f, s + 701u) - 0.5f) * 0.34f;
    float sm_org = saturate(sm + edge_jitter * smoothstep(0.0f, 0.25f, sm) * smoothstep(1.0f, 0.75f, sm));

    ApZoneSample z_scute = ap_eval_scutes(uv01, flex, s);
    ApZoneSample z_retic = ap_eval_reticula(uv01, smoothstep(0.14f, 0.66f, sm_org), s + 503u);

    float h_bias  = saturate((z_scute.height_mm - z_retic.height_mm) * 0.42f + 0.5f);
    float w_scute = smoothstep(0.42f, 0.62f, sm_org + (h_bias - 0.5f) * 0.30f);
    ApZoneSample z = ap_blend_zone(z_retic, z_scute, w_scute);

    // Broadband high-frequency keratin micro-relief (epidermal grain, pores, dry lip flakes, scuffs)
    float2 uv_mic      = mk_domain_warp_tile(uv01, int2(7, 7), 0.018f, s + 733u);
    float micro_grain  = mk_fbm_tile(uv_mic, int2(72, 72), 4, 0.58f, s + 757u);
    float ultra_grain  = mk_fbm_tile(uv_mic, int2(184, 184), 3, 0.56f, s + 787u);
    float fine_pore    = mk_vnoise_tile(uv_mic, int2(256, 256), s + 811u);
    float keratin_cell = mk_ridged_tile(uv_mic, int2(104, 104), 3, 0.54f, s + 827u);
    float lip_flake    = smoothstep(0.52f, 0.82f, mk_ridged_tile(uv_mic, int2(44, 56), 3, 0.54f, s + 839u))
                       * z.lip_dry * (0.50f + 0.50f * wear);
    float skin_wrinkle = mk_ridged_tile(uv_mic, int2(56, 92), 3, 0.54f, s + 863u);

    float h_mm = (sm - 0.5f) * 1.25f + (macro_wave - 0.5f) * 2.15f + z.height_mm
               + (micro_grain - 0.5f) * 0.78f * (1.0f - z.groove * 0.45f)
               + (ultra_grain - 0.5f) * 0.40f
               + (keratin_cell - 0.5f) * 0.48f * (1.0f - z.groove * 0.50f)
               + lip_flake * 0.44f - z.groove * (1.0f - skin_wrinkle) * 0.44f;

    // Linear RGB palette: rich eagle golden-saffron / warm-amber keratin (100% dielectric)
    float3 col_groove  = float3(0.042f, 0.021f, 0.004f);
    float3 col_base    = float3(0.365f, 0.205f, 0.014f);
    float3 col_crown   = float3(0.705f, 0.450f, 0.028f);
    float3 col_mottle  = float3(0.235f, 0.125f, 0.010f);
    float3 col_lip_dry = float3(0.835f, 0.620f, 0.115f);
    float3 col_dust    = float3(0.245f, 0.192f, 0.098f);

    float3 k_col = lerp(col_base, col_crown, saturate(z.crown * 0.86f + z.stria_v * 0.20f));
    k_col = lerp(k_col, col_mottle, smoothstep(0.40f, 0.80f, blotch_var) * 0.40f);
    k_col *= lerp(0.80f, 1.20f, z.cell_tone);
    k_col *= lerp(float3(0.94f, 0.99f, 1.05f), float3(1.07f, 0.99f, 0.89f), z.cell_warm);
    k_col *= lerp(0.82f, 1.18f, mid_mottle);
    float dry_edge = saturate(z.lip_dry * (0.58f + 0.42f * wear) + lip_flake * 0.65f);
    k_col = lerp(k_col, col_lip_dry, dry_edge * 0.56f);
    k_col *= lerp(0.86f, 1.12f, z.stria_v) * lerp(0.84f, 1.16f, micro_grain) * lerp(0.92f, 1.08f, fine_pore);

    float3 alb = lerp(k_col, col_groove, smoothstep(0.28f, 0.88f, z.groove) * 0.90f);
    alb *= lerp(1.0f, 0.30f, z.under_ao * 0.86f);
    alb  = lerp(alb, col_dust, dust * saturate(z.groove * 0.72f + z.under_ao * 0.42f) * 0.24f);

    // Dry-waxy avian keratin roughness [0.42, 0.68] vs dark matte grooves >= 0.85
    float keratin_r = clamp(lerp(0.62f, 0.42f, saturate(z.crown * 0.86f))
                          + dry_edge * 0.14f + (micro_grain - 0.5f) * 0.10f + (1.0f - z.stria_v) * 0.05f,
                            0.42f, 0.68f);
    float groove_r = lerp(0.86f, 0.94f, saturate(1.0f - skin_wrinkle * 0.45f + dust * 0.35f));
    float rough = lerp(keratin_r, groove_r, smoothstep(0.22f, 0.78f, z.groove));

    MaterialEvalOut o = mk_zero_eval_out();
    o.height_mm = h_mm;
    o.albedo    = alb;
    o.roughness = clamp(rough, 0.42f, 0.94f);
    o.metallic  = 0.0f;
    o.ao        = clamp(saturate(1.0f - z.groove * 0.52f - z.under_ao * 0.48f), 0.12f, 1.0f);
    o.cavity    = saturate(z.groove * 0.88f + z.under_ao * 0.52f);
    o.porosity  = lerp(0.30f, 0.72f, z.groove);
    mk_apply_porosity(o, eco.wetness);
    return mk_clamp_pbr(o);
}

// Showcase UV: central ~55% wide horizontal front scutes transitioning naturally into ~45% reticula.
static float ap_default_showcase_mask(float2 uv01, uint seed) {
    float2 uvw = mk_domain_warp_tile(uv01, int2(2, 4), 0.048f, seed + 919u);
    uvw = mk_domain_warp_tile(uvw, int2(5, 8), 0.014f, seed + 953u);
    return 1.0f - smoothstep(0.21f, 0.35f, abs(frac(uvw.x) - 0.5f));
}

MaterialEvalOut evalAvianPodothecaZones(float2 uv, float scute_mask, float joint_flex, uint seed) {
    return ap_eval_core(uv, scute_mask, joint_flex, defaultAvianPodothecaEcoTraits(seed));
}

MaterialEvalOut evalAvianPodotheca(float2 uv01, MaterialEcoTraits eco) {
    return ap_eval_core(uv01, ap_default_showcase_mask(uv01, eco.seed), 0.0f, eco);
}

MaterialEvalOut evalAvianPodotheca(float2 uv, uint seed) {
    return evalAvianPodotheca(uv, defaultAvianPodothecaEcoTraits(seed));
}
