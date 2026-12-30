// =============================================================================
// Bob Express Material: Avian Natal Down & Piloerection Variants (AAA Relief)
// License: MIT (clean-room implementation, zero external dependencies).
// Targets: Metal MSL/AIR (macOS), Vulkan SPIR-V 1.5, D3D12 HLSL SM 6.0 (Windows).
// Variants: 0=natal_down, 1=adult_breast_down, 2=semiplume_bristle.
// Piloerection [0..1]: 0.0=sleek (~10deg), 0.5=semi-erect (~35deg), 1.0=puffed (~70deg).
// =============================================================================
#pragma once
#include "../../material_kit.slang"

MaterialEcoTraits defaultDownPlumageVariantsEcoTraits(uint seed = 42u) {
    MaterialEcoTraits e = mk_default_eco_traits(seed);
    e.wetness    = 0.0f;
    e.wear       = 0.10f;
    e.moss_cover = 0.0f;
    e.dust       = 0.02f;
    e.scale_m    = 0.90f;
    return e;
}

// Ultra-soft Charlie Sheen / Fuzz BRDF lobe (Estevez & Kulla 2017 microcylinder grazing fuzz)
static float3 dpv_charlie_sheen_fuzz(float NdotV, float roughness, float3 tint) {
    float nv    = clamp(mk_finite_safe(NdotV, 0.5f), 0.0f, 1.0f);
    float r     = clamp(mk_finite_safe(roughness, 0.84f), 0.10f, 1.0f);
    float invr  = 1.0f / r;
    float sin_t = sqrt(saturate(1.0f - nv * nv));
    float ndf   = (2.0f + invr) * pow(max(sin_t, 1e-4f), invr) * (1.0f / MK_TAU);
    float vis   = 1.0f / (1.0f + 2.1f * nv);
    return max(mk_finite_safe3(tint, float3(0.0f)), float3(0.0f)) * saturate(ndf * vis);
}

// Aperiodic 1D quintic ridged noise: crisp bright gossamer hair strands with zero FFT spikes
static float dpv_strand1d(float x, uint seed) {
    float fl = floor(x);
    int i0 = int(fl);
    float f = x - fl;
    float u = f * f * f * (f * (f * 6.0f - 15.0f) + 10.0f);
    uint sm = seed * 0x9E3779B9u;
    const float inv24 = 1.0f / 16777216.0f;
    float v0 = float(mk_pcg(asuint(i0) ^ sm) & 0x00FFFFFFu) * inv24;
    float v1 = float(mk_pcg(asuint(i0 + 1) ^ sm) & 0x00FFFFFFu) * inv24;
    float n = lerp(v0, v1, u) * 2.0f - 1.0f;
    float r = saturate(1.0f - abs(n));
    return r * r; // positive-peaked fine bright hair ridge (never dark carved trench)
}

struct DpvClusterOut {
    float height;    // [0, 1] overlapping lofted down tuft elevation
    float tip_mask;  // [0, 1] root-to-tip longitudinal parameter (0=root, 1=wispy tip)
    float filament;  // [0, 1] ultra-fine gossamer barbule/filament signal
    float tone;      // [0, 1] per-tuft natural pigment variation
    float root_ao;   // [0, 1] warm under-fluff occlusion (0=deep pocket, 1=exposed crown)
    float coverage;  // [0, 1] soft plume density mask
};

// Evaluates one organic periodic layer of overlapping avian down tufts.
static DpvClusterOut dpv_eval_down_cluster(
    float2 uv_flow, int2 period, float tuft_len, float tuft_wid, float splay_rad,
    float fil_freq, float phase_jit, float silky_bed, float pilo,
    float radial_puff, float semiplume_tip, uint seed
) {
    int2 per = max(period, int2(2, 2));
    float2 fper = float2(per);
    float2 q = frac(uv_flow) * fper;
    int2 base = clamp(int2(floor(q)), int2(0, 0), per - int2(1, 1));
    float2 f = q - float2(base);

    // Physical tilt angle: 10 deg (sleek) -> 35 deg (semi-erect) -> 70 deg (fully puffed)
    float tilt_rad = lerp(0.1745329f, 1.2217305f, pilo);
    float cos_tilt = cos(tilt_rad);
    float sin_tilt = sin(tilt_rad);

    float w_sum = 0.0f, h_sum = 0.0f, tip_sum = 0.0f, fil_sum = 0.0f;
    float ton_sum = 0.0f, cov_acc = 0.0f, max_h = 0.0f;

    for (int dy = -2; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            int2 cell = mk_wrap_i2(base + int2(dx, dy), per);
            uint cseed = mk_pcg(asuint(cell.x) ^ mk_pcg(asuint(cell.y) ^ seed));

            float2 rnd = mk_hash22(cell, seed + 17u);
            float  r_a = mk_hash21(cell, seed + 53u);
            float  r_l = mk_hash21(cell, seed + 89u);
            float  r_t = mk_hash21(cell, seed + 131u);
            float  r_b = mk_hash21(cell, seed + 197u);

            float stagger = ((cell.y & 1) != 0) ? 0.5f : 0.0f;
            float2 root_pt = float2(float(dx) + stagger, float(dy))
                           + lerp(float2(0.12f, 0.12f), float2(0.88f, 0.86f), rnd);

            float2 diff = f - root_pt;
            float eff_splay = splay_rad * lerp(0.55f, 1.45f, pilo);
            float ang = (r_a - 0.5f) * 2.0f * eff_splay;
            float2 loc = mk_rot2(diff, ang);

            float proj_scale = lerp(0.64f, 1.12f, cos_tilt);
            float len_i = min(tuft_len * proj_scale * lerp(0.76f, 1.20f, r_l), 1.32f);
            float wid_i = min(tuft_wid * lerp(0.86f, 1.15f, pilo) * lerp(0.78f, 1.18f, r_b), 0.88f);

            float t = loc.y / max(len_i, 0.14f);
            if (t < -0.16f || t > 1.12f) continue;

            float curve = (r_b - 0.5f) * lerp(0.38f, 0.68f, pilo) * wid_i;
            float lx = loc.x - curve * t * t;

            float w_env  = sin(saturate(t) * MK_PI);
            float tip_taper = lerp(1.0f, 1.0f - 0.34f * smoothstep(0.55f, 1.0f, t), semiplume_tip);
            float w_prof = wid_i * (0.40f + 0.60f * pow(max(w_env, 1e-4f), 0.45f)) * tip_taper;
            float side   = abs(lx) / max(w_prof, 0.05f);
            if (side > 1.30f) continue;

            // Broadband aperiodic ridged gossamer strands (crisp micro-hairs, zero FFT grid)
            float rad_ang = atan2(lx, max(loc.y + 0.20f * len_i, 0.05f));
            float bf_i = fil_freq * lerp(0.65f, 1.45f, r_a);
            float dir_coord = lx * bf_i - t * (bf_i * lerp(0.26f, 0.44f, semiplume_tip));
            float rad_coord = rad_ang * (bf_i * 0.78f) + t * 0.48f;
            float f_coord   = lerp(dir_coord, rad_coord, radial_puff * lerp(0.50f, 0.85f, pilo))
                            + phase_jit * 3.4f;

            float s1 = dpv_strand1d(f_coord, cseed + 11u);
            float s2 = dpv_strand1d(f_coord * 1.93f + t * 1.6f, cseed + 47u);
            float s3 = dpv_strand1d(f_coord * 3.41f - t * 2.1f, cseed + 83u);
            float fil_raw = saturate(s1 * 0.48f + s2 * 0.32f + s3 * 0.20f);
            float fil_sig = saturate(fil_raw * 0.62f + silky_bed * 0.38f);

            // Feathered gossamer edges dissolve tufts into continuous airy fluff
            float fray = (fil_raw - 0.35f) * lerp(0.32f, 0.76f, saturate(t)) * lerp(0.85f, 1.20f, pilo);
            float lat_mask  = 1.0f - smoothstep(0.26f, 1.22f, side + fray * 0.45f);
            float root_mask = smoothstep(-0.14f, 0.26f, t);
            float tip_mask  = 1.0f - smoothstep(0.48f + fray * 0.30f, 1.08f, t);
            float cov = saturate(lat_mask * root_mask * tip_mask);
            if (cov <= 1e-4f) continue;

            // Plush billowing dome + fine raised positive gossamer strands (ZERO rigid rachis for natal down)
            float arch = sqrt(saturate(1.0f - min(side * side * 0.65f, 1.0f)));
            float semi_spine = semiplume_tip * exp2(-side * side * 24.0f)
                             * smoothstep(0.36f, 0.74f, t) * (1.0f - smoothstep(0.78f, 1.02f, t)) * 0.14f;
            float lift = smoothstep(0.0f, 0.48f, t) * (1.0f - 0.18f * smoothstep(0.72f, 1.05f, t));
            float puff_boost = lerp(0.82f, 1.18f, sin_tilt);
            float local_h = cov * saturate(
                (0.28f + 0.40f * lift + 0.22f * arch + semi_spine) * puff_boost
                + fil_sig * lerp(0.16f, 0.24f, pilo)
            );

            // Gentle smooth-max imbrication prevents hard dark crack seams between tufts
            float order_z = -float(dy) * lerp(0.30f, 0.14f, pilo) + local_h * 0.80f + (r_l - 0.5f) * 0.30f;
            float w = cov * exp2(clamp(order_z * 3.1f, -8.0f, 8.0f));

            w_sum   += w;
            h_sum   += w * local_h;
            tip_sum += w * saturate(t);
            fil_sum += w * fil_sig;
            ton_sum += w * saturate(r_t * 0.65f + r_a * 0.35f);
            cov_acc += cov;
            max_h    = max(max_h, local_h);
        }
    }

    float inv_w = (w_sum > 1e-5f) ? rcp(w_sum) : 0.0f;
    DpvClusterOut o;
    o.height   = (w_sum > 1e-5f) ? saturate(lerp(h_sum * inv_w, max_h, 0.28f)) : (0.24f + 0.20f * silky_bed);
    o.tip_mask = (w_sum > 1e-5f) ? saturate(tip_sum * inv_w) : 0.20f;
    o.filament = (w_sum > 1e-5f) ? saturate(fil_sum * inv_w) : silky_bed;
    o.tone     = (w_sum > 1e-5f) ? saturate(ton_sum * inv_w) : 0.50f;
    o.coverage = saturate(1.0f - exp2(-cov_acc * 1.55f));
    float ao_floor = lerp(0.54f, 0.20f, pilo);
    o.root_ao = saturate(lerp(ao_floor, 1.0f, smoothstep(0.05f, 0.72f, o.tip_mask)) * (0.50f + 0.50f * o.height));
    return o;
}

// Core evaluator supporting variant_id (0=natal_down, 1=adult_breast_down, 2=semiplume_bristle)
// and continuous physical piloerection in [0, 1] (0=sleek ~10deg, 0.5=semi-erect ~35deg, 1=puffed ~70deg).
MaterialEvalOut evalDownPlumageState(
    float2 uv, float2 flow_dir, uint variant_id, float piloerection, uint seed
) {
    uint vid  = min(variant_id, 2u);
    float pilo = saturate(mk_finite_safe(piloerection, 0.5f));
    float tilt_rad = lerp(0.1745329f, 1.2217305f, pilo);
    float sin_tilt = sin(tilt_rad);

    float2 fd = mk_finite_safe3(float3(flow_dir, 0.0f), float3(0.0f, 1.0f, 0.0f)).xy;
    float fd_len = length(fd);
    float2 dir  = (fd_len > 1e-5f) ? (fd / fd_len) : float2(0.0f, 1.0f);
    float2 perp = float2(dir.y, -dir.x);
    float2 uv_flow = float2(dot(uv, perp), dot(uv, dir));

    // Variant traits: natal_down has wide multi-directional fluff whorls (zero parallel stripe FFT peak)
    float radial_puff   = (vid == 0u) ? 0.90f : ((vid == 1u) ? 0.18f : 0.42f);
    float semiplume_tip = (vid == 2u) ? 0.85f : 0.0f;
    float warp_amp      = (vid == 0u) ? 0.115f : ((vid == 1u) ? 0.085f : 0.098f);
    float base_splay    = (vid == 0u) ? 1.12f : ((vid == 1u) ? 0.32f : 0.46f);
    float base_len      = (vid == 0u) ? 1.22f : ((vid == 1u) ? 1.44f : 1.38f);
    float base_wid      = (vid == 0u) ? 0.94f : ((vid == 1u) ? 0.80f : 0.82f);
    float base_fil_freq = (vid == 0u) ? 17.5f : ((vid == 1u) ? 12.5f : 14.0f);

    // 1. Multi-scale swirling organic flow warp & billowing macro cushions (fold-free Jacobian)
    float2 w1 = mk_domain_warp_tile(uv_flow, int2(2, 2), warp_amp * lerp(0.85f, 1.12f, pilo), seed + 11u);
    float2 w2 = mk_domain_warp_tile(w1, int2(4, 3), 0.044f, seed + 29u);
    float  macro_loft = mk_fbm_tile(w1, int2(3, 2), 3, 0.54f, seed + 41u);
    float  macro_warm = mk_fbm_tile(w1, int2(2, 2), 3, 0.55f, seed + 67u);
    float  phase_jit  = mk_fbm_tile(w2, int2(6, 5), 3, 0.55f, seed + 79u);

    // 2. Multi-directional crisp gossamer under-filament web (4 broadband angles -> low FFT peak)
    float2 uv_fil = mk_domain_warp_tile(w2, int2(11, 9), 0.040f, seed + 389u);
    float  fil_a  = mk_ridged_tile(uv_fil, int2(127, 43), 3, 0.56f, seed + 401u);
    float  fil_b  = mk_ridged_tile(frac(uv_fil + float2(uv_fil.y, -uv_fil.x)), int2(113, 53), 3, 0.55f, seed + 467u);
    float  fil_c  = mk_ridged_tile(frac(uv_fil + float2(-uv_fil.y, uv_fil.x)), int2(181, 79), 2, 0.52f, seed + 521u);
    float  fil_d  = mk_vnoise_tile(uv_fil + float2(0.41f, 0.23f), int2(263, 197), seed + 577u);
    float  silky_bed = saturate(fil_a * 0.30f + fil_b * 0.28f + fil_c * 0.24f + fil_d * 0.18f);

    // 3. Three coprime overlapping scales (45-deg periodic shear on L1/L2 eliminates axis FFT peaks)
    DpvClusterOut L0 = dpv_eval_down_cluster(
        w1, int2(11, 7), base_len, base_wid, base_splay,
        base_fil_freq * 0.80f, phase_jit, silky_bed, pilo, radial_puff, semiplume_tip, seed + 101u
    );
    float2 w2_d1 = (vid == 0u) ? frac(float2(w2.x + w2.y, w2.y - w2.x) + float2(0.27f, 0.43f)) : (w2 + float2(0.27f, 0.43f));
    float2 w2_d2 = (vid == 0u) ? frac(float2(w2.x - w2.y, w2.x + w2.y) + float2(0.61f, 0.17f)) : (w2 + float2(0.61f, 0.17f));
    DpvClusterOut L1 = dpv_eval_down_cluster(
        w2_d1, int2(17, 13), base_len * 1.02f, base_wid * 0.94f, base_splay * 1.05f,
        base_fil_freq * 1.08f, phase_jit, silky_bed, pilo, radial_puff, semiplume_tip, seed + 211u
    );
    DpvClusterOut L2 = dpv_eval_down_cluster(
        w2_d2, int2(29, 23), base_len * 0.96f, base_wid * 0.88f, base_splay * 1.12f,
        base_fil_freq * 1.38f, phase_jit, silky_bed, pilo, radial_puff, semiplume_tip * 0.65f, seed + 307u
    );

    float m1 = smoothstep(0.08f, 0.72f, L1.height * 0.82f + L1.coverage * 0.24f);
    float m2 = smoothstep(0.12f, 0.78f, L2.height * 0.80f + L2.coverage * 0.24f) * lerp(0.64f, 0.95f, pilo);

    float h_tufts  = lerp(L0.height * 0.76f, L1.height, m1);
    h_tufts        = lerp(h_tufts, max(h_tufts * 0.86f, L2.height * 1.04f), m2 * 0.76f);
    float tip_eff  = lerp(lerp(L0.tip_mask, L1.tip_mask, m1), L2.tip_mask, m2 * 0.72f);
    float fil_eff  = lerp(lerp(L0.filament, L1.filament, m1), L2.filament, m2 * 0.76f);
    float tone_eff = lerp(lerp(L0.tone, L1.tone, m1), L2.tone, m2 * 0.56f);

    float micro_fil = saturate(fil_eff * 0.52f + silky_bed * 0.48f);
    float wisp_pos  = pow(micro_fil, 1.55f); // positive-peaked raised gossamer hairs

    // 4. Metric height relief (mm): soft billowing loft + raised positive gossamer wisps (no dark cracks)
    float loft_scale = lerp(0.55f, 1.48f, saturate((sin_tilt - 0.17f) / 0.77f));
    float h_mm = (macro_loft - 0.5f) * 1.05f * lerp(0.70f, 1.28f, pilo)
               + (h_tufts - 0.48f) * 3.6f * loft_scale
               + (wisp_pos - 0.25f) * 3.05f * (0.50f + 0.50f * h_tufts) * lerp(0.78f, 1.28f, pilo);

    // 5. Warm root AO & cavity depth (piloerection=1 exposes deeper warm crevices between wisps)
    float ao_base = lerp(L0.root_ao, L1.root_ao, m1 * 0.76f);
    ao_base       = lerp(ao_base, L2.root_ao, m2 * 0.60f);
    float ao_min  = lerp(0.50f, 0.16f, pilo);
    float root_ao = saturate(ao_min + (1.0f - ao_min) * (ao_base * (0.78f + 0.22f * macro_loft) * (0.82f + 0.18f * micro_fil)));
    float cav_raw = 1.0f - smoothstep(0.10f, 0.84f, ao_base * 0.65f + tip_eff * 0.35f);
    float cavity  = saturate(cav_raw * lerp(0.50f, 1.26f, pilo) + (1.0f - root_ao) * lerp(0.10f, 0.34f, pilo));

    // 6. Variant-specific biological linear albedo + warm subsurface scattering (SSS)
    float3 c_root, c_mid, c_upper, c_tip, sss_tint, sheen_tint;
    if (vid == 0u) {
        // Natal down (chick): rich warm peach-apricot cushion + bright luminous ivory-cream wisps
        c_root     = float3(0.220f, 0.125f, 0.048f); // warm honey-ochre under-fluff
        c_mid      = float3(0.425f, 0.275f, 0.125f); // warm apricot-buff body (broad midtone -> positive skew)
        c_upper    = float3(0.655f, 0.515f, 0.305f); // golden-cream chick down
        c_tip      = float3(0.950f, 0.915f, 0.785f); // bright luminous ivory-cream gossamer hair tips
        sss_tint   = float3(0.095f, 0.056f, 0.020f); // warm golden-peach subsurface bounce
        sheen_tint = float3(0.320f, 0.285f, 0.205f); // translucent golden-cream fuzz halo
    } else if (vid == 1u) {
        // Adult breast down: silky directional pale pearl-cream / warm bisque under-plumage
        c_root     = float3(0.185f, 0.158f, 0.128f);
        c_mid      = float3(0.445f, 0.392f, 0.325f);
        c_upper    = float3(0.685f, 0.622f, 0.530f);
        c_tip      = float3(0.845f, 0.798f, 0.715f);
        sss_tint   = float3(0.065f, 0.050f, 0.032f);
        sheen_tint = float3(0.175f, 0.160f, 0.128f);
    } else {
        // Semiplume bristle: fluffy russet-buff base -> wispy semi-closed warm chestnut-amber tips
        c_root     = float3(0.115f, 0.056f, 0.022f);
        c_mid      = float3(0.325f, 0.175f, 0.068f);
        c_upper    = float3(0.515f, 0.305f, 0.125f);
        c_tip      = float3(0.695f, 0.465f, 0.215f);
        sss_tint   = float3(0.068f, 0.034f, 0.012f);
        sheen_tint = float3(0.155f, 0.110f, 0.052f);
    }

    float grad_t = saturate(tip_eff * 0.46f + h_tufts * 0.54f);
    float3 col = lerp(c_root, c_mid, smoothstep(0.04f, 0.42f, grad_t));
    col = lerp(col, c_upper, smoothstep(0.32f, 0.78f, grad_t));
    // Strong positive-skewed bright ivory gossamer hairs sparkling above the warm golden-peach bed
    float wisp_hi = pow(smoothstep(0.28f, 0.90f, micro_fil), 1.95f);
    col = lerp(col, c_tip, saturate(smoothstep(0.66f, 0.98f, grad_t) * 0.28f + wisp_hi * 0.88f));

    float3 warm_shift = lerp(float3(0.89f, 0.93f, 0.99f), float3(1.09f, 0.96f, 0.81f), macro_warm);
    float3 var_tint   = lerp(float3(0.82f, 0.79f, 0.76f), float3(1.16f, 1.13f, 1.06f), tone_eff);
    col *= warm_shift * var_tint * lerp(0.88f, 1.32f, wisp_pos);

    // Warm translucent subsurface scattering in thin semi-erect down pockets
    float sss_mask = saturate((1.0f - grad_t * 0.58f) * (0.45f + 0.55f * micro_fil) * lerp(0.75f, 1.25f, pilo));
    col += sss_tint * sss_mask * (0.55f + 0.45f * root_ao);

    // Ultra-soft Charlie Sheen / Fuzz translucent grazing halo on raised silky tips
    float crown_nv = saturate(1.0f - (h_tufts * 0.46f + tip_eff * 0.34f) * lerp(0.80f, 1.16f, pilo));
    float fuzz_r   = (vid == 0u) ? 0.86f : 0.80f;
    float3 halo = dpv_charlie_sheen_fuzz(crown_nv, fuzz_r, sheen_tint)
                * (0.35f + 0.65f * wisp_hi) * smoothstep(0.18f, 0.82f, grad_t) * lerp(0.78f, 1.28f, pilo);
    float3 alb = col + halo;

    // 7. Ultra-soft silky-matte PBR: roughness strictly in [0.76, 0.94] dry, metallic == 0.0
    float r_hi = (vid == 0u) ? 0.93f : ((vid == 1u) ? 0.88f : 0.90f);
    float r_lo = (vid == 0u) ? 0.80f : ((vid == 1u) ? 0.76f : 0.77f);
    float rough = lerp(r_hi, r_lo, saturate(tip_eff * 0.44f + micro_fil * 0.40f + h_tufts * 0.16f));
    rough = clamp(rough + (1.0f - root_ao) * 0.03f, 0.76f, 0.94f);

    MaterialEvalOut o = mk_zero_eval_out();
    o.height_mm = h_mm;
    o.albedo    = alb;
    o.roughness = rough;
    o.metallic  = 0.0f;
    o.ao        = root_ao;
    o.cavity    = cavity;
    o.porosity  = (vid == 0u) ? 0.84f : 0.78f;
    return mk_clamp_pbr(o);
}

MaterialEvalOut evalDownPlumageVariants(float2 uv, MaterialEcoTraits eco) {
    float pilo = clamp(0.5f - (eco.wear - 0.10f) * 0.25f, 0.15f, 0.85f);
    MaterialEvalOut o = evalDownPlumageState(uv, float2(0.0f, 1.0f), 0u, pilo, eco.seed);
    if (eco.dust > 1e-4f) {
        o.albedo = lerp(o.albedo, float3(0.58f, 0.48f, 0.34f), saturate(eco.dust * 0.10f) * o.ao);
    }
    mk_apply_porosity(o, eco.wetness);
    if (eco.wetness <= 1e-4f) {
        o.roughness = clamp(o.roughness, 0.76f, 0.94f);
    }
    return mk_clamp_pbr(o);
}

MaterialEvalOut evalDownPlumageVariants(float2 uv, uint seed) {
    return evalDownPlumageVariants(uv, defaultDownPlumageVariantsEcoTraits(seed));
}
