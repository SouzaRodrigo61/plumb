// Bob 3D Procedural Avian Biological Surface Shaders (MIT, clean-room, 0 PNGs)
// Integrates math from all 8 avian bio-surface shaders:
//   1. feather_layered (fl_kajiya_kay_sheen, fl_iridescence_tint)
//   2. down_plumage & 3. down_plumage_variants (dp_charlie_sheen_fuzz, variants 0/1/2)
//   4. organic_skin_pores (papilla_vs_pore=1.0 comb/face/wattle dermal papillae)
//   5. avian_podotheca (arched front scutes + convex pebble reticula + joint flex)
//   6. avian_hackle_saddle (lanceolate silky golden-copper plumes + Kajiya-Kay)
//   7. avian_flight_tail_feather (style_id=0 hen barred, style_id=1 rooster iridescent)
//   8. avian_beak_horn (laminated striated keratin + tip wear scratches)
module proc_plumage_avian;

import shared;

public static const float AV_TAU = 6.2831853f;

public float pl_hash3(int64_t x, int64_t y, int64_t z) {
    uint64_t h = (uint64_t(x) * 73856093ull) ^ (uint64_t(y) * 19349663ull) ^ (uint64_t(z) * 83492791ull);
    h = (h ^ (h >> 33u)) * 0xff51afd7ed558ccdull;
    h = (h ^ (h >> 33u)) * 0xc4ceb9fe1a85ec53ull;
    return float((h ^ (h >> 33u)) & 0xFFFFFFull) * (1.0f / 16777216.0f);
}

public float4 pl_noise3(float3 p) {
    float3 cell = floor(p);
    float3 cc = clamp(cell, float3(-4.6e18f), float3(4.6e18f));
    int64_t cx = int64_t(cc.x), cy = int64_t(cc.y), cz = int64_t(cc.z);
    float3 t = p - cell;
    float3 f = t * t * (3.0f - 2.0f * t);
    float v000 = pl_hash3(cx, cy, cz), v100 = pl_hash3(cx + 1, cy, cz);
    float v010 = pl_hash3(cx, cy + 1, cz), v110 = pl_hash3(cx + 1, cy + 1, cz);
    float v001 = pl_hash3(cx, cy, cz + 1), v101 = pl_hash3(cx + 1, cy, cz + 1);
    float v011 = pl_hash3(cx, cy + 1, cz + 1), v111 = pl_hash3(cx + 1, cy + 1, cz + 1);
    float3 k = float3(v100, v010, v001) - v000;
    float xy = v110 - v010 - k.x, yz = v011 - v001 - k.y, zx = v101 - v001 - k.x;
    float xyz = v111 - v011 - v101 + v001 - xy;
    float value = v000 + dot(k, f) + xy * f.x * f.y + yz * f.y * f.z + zx * f.z * f.x + xyz * f.x * f.y * f.z;
    float3 grad = k + float3(xy * f.y + zx * f.z, xy * f.x + yz * f.z, yz * f.y + zx * f.x) + xyz * f.yzx * f.zxy;
    return float4(6.0f * t * (1.0f - t) * grad, value);
}

public float pl_fbm3(float3 q, uint octaves) {
    float acc = 0.0f, amp = 0.5f;
    for (uint i = 0u; i < octaves; ++i) {
        acc += pl_noise3(q).w * amp;
        q = q * 2.03f + float3(1.7f, 9.2f, 3.1f);
        amp *= 0.5f;
    }
    return acc / (1.0f - 2.0f * amp);
}

public float pl_ridged3(float3 q, uint octaves) {
    float acc = 0.0f, amp = 0.5f;
    for (uint i = 0u; i < octaves; ++i) {
        float r = 1.0f - abs(pl_noise3(q).w * 2.0f - 1.0f);
        acc += r * r * amp;
        q = q * 2.07f + float3(3.1f, 5.7f, 2.3f);
        amp *= 0.5f;
    }
    return acc / (1.0f - 2.0f * amp);
}

public float pl_height_blend(float h1, float h2, float mask, float depth) {
    float a1 = h1 + (1.0f - mask), a2 = h2 + mask;
    float ma = max(a1, a2) - max(depth, 1e-4f);
    float b1 = max(a1 - ma, 0.0f), b2 = max(a2 - ma, 0.0f);
    return b2 / max(b1 + b2, 1e-6f);
}

public float3 pl_rnm_perturb(float3 n_surf, float3 t_vec, float3 b_vec, float2 dh, float strength) {
    float3 n_det = unit(float3(-dh.x * strength, -dh.y * strength, 1.0f));
    return unit(t_vec * n_det.x + b_vec * n_det.y + n_surf * n_det.z);
}

static float av_smax(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0f) / max(k, 1e-5f);
    return max(a, b) + h * h * k * 0.25f;
}

// Kajiya-Kay anisotropic sheen lobe (feather_layered & avian_hackle_saddle).
public float fl_kajiya_kay_sheen(float3 t_barb, float3 h_vec, float rough) {
    float r = clamp(rough, 0.08f, 0.98f);
    float tdh = clamp(dot(unit_or_z(t_barb), unit_or_z(h_vec)), -1.0f, 1.0f);
    float sin_th = sqrt(saturate(1.0f - tdh * tdh));
    return saturate(exp2(log2(max(sin_th, 1e-4f)) * lerp(56.0f, 4.5f, r * r)));
}

// Thin-film iridescence tint (feather_layered): gold-copper -> petrol-blue -> emerald-black.
public float3 fl_iridescence_tint(float ndotv, float amt) {
    float nv = saturate(ndotv);
    float3 irid = (nv < 0.5f)
        ? lerp(float3(0.470f, 0.250f, 0.052f), float3(0.022f, 0.100f, 0.155f), smoothstep(0.05f, 0.50f, nv))
        : lerp(float3(0.022f, 0.100f, 0.155f), float3(0.018f, 0.120f, 0.068f), smoothstep(0.50f, 0.95f, nv));
    return irid * saturate(amt);
}

// Flight & sickle tail structural iridescence + Kajiya-Kay barb sheen (avian_flight_tail_feather).
public float3 aft_iridescence_sheen(float ndotv, float3 t_barb, float3 h_vec, float rough, float amt) {
    float nv = saturate(ndotv);
    float kk = fl_kajiya_kay_sheen(t_barb, h_vec, rough);
    float3 irid = (nv < 0.48f)
        ? lerp(float3(0.045f, 0.140f, 0.165f), float3(0.016f, 0.135f, 0.245f), smoothstep(0.04f, 0.48f, nv))
        : lerp(float3(0.016f, 0.135f, 0.245f), float3(0.018f, 0.220f, 0.095f), smoothstep(0.48f, 0.94f, nv));
    return irid * (saturate(amt) * (0.28f + 0.72f * kk));
}

// Charlie Sheen grazing fuzz lobe (down_plumage & down_plumage_variants).
public float3 dp_charlie_sheen_fuzz(float ndotv, float rough, float3 tint) {
    float nv = saturate(ndotv), r = clamp(rough, 0.10f, 1.0f), invr = 1.0f / r;
    float sin_t = sqrt(saturate(1.0f - nv * nv));
    float ndf = (2.0f + invr) * exp2(log2(max(sin_t, 1e-4f)) * invr) * (1.0f / AV_TAU);
    return max(tint, float3(0.0f)) * saturate(ndf / (1.0f + 2.15f * nv));
}

// 1. organic_skin_pores (papilla_vs_pore=1.0): Comb, Wattles, Earlobes, Eyelids & Facial Skin.
public void eval_avian_comb_skin(RawMat m, float3 local, inout float3 n, float fp, inout Mat o_mat) {
    float sc = max(m.secondary.w, 60.0f), bump = max(m.pattern.y, 0.0f);
    float3 t_v, b_v;
    onb(n, t_v, b_v);
    float3 pw = local * sc;
    float macro_sw = pl_fbm3(pw * 0.08f + float3(1.3f, 4.7f, 2.9f), 3u);
    float vasc_m = pl_fbm3(pw * 0.22f + float3(6.1f, 2.3f, 8.4f), 3u);
    float crease = smoothstep(0.68f, 0.94f, pl_ridged3(pw * 0.14f + float3(2.7f, 8.1f, 1.5f), 2u));

    // Smooth-max multi-scale hemispherical papilla packing in 3D (0 UV seams!)
    float3 p_cell = pw * 0.85f + (pl_noise3(pw * 0.25f).xyz) * 0.18f;
    float3 base_c = floor(p_cell), f_c = p_cell - base_c;
    float3 bc = clamp(base_c, float3(-4.6e18f), float3(4.6e18f));
    int64_t ix = int64_t(bc.x), iy = int64_t(bc.y), iz = int64_t(bc.z);
    float h_best = 0.0f, h_raw = 0.0f, c_var = 0.5f;
    float3 dh3 = float3(0.0f);
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dy = -1; dy <= 1; ++dy) {
            for (int dx = -1; dx <= 1; ++dx) {
                int64_t cx = ix + dx, cy = iy + dy, cz = iz + dz;
                float r0 = pl_hash3(cx, cy, cz), r1 = pl_hash3(cx + 19, cy + 7, cz + 31);
                float r2 = pl_hash3(cx + 43, cy + 11, cz + 59), r3 = pl_hash3(cx + 71, cy + 23, cz + 13);
                float3 ctr = float3(float(dx), float(dy), float(dz)) + lerp(float3(0.12f), float3(0.88f), float3(r0, r1, r2));
                float3 d = f_c - ctr;
                float rad = lerp(0.46f, 0.72f, r3) * lerp(0.88f, 1.12f, macro_sw);
                float u = saturate(1.0f - dot(d, d) / max(rad * rad, 1e-4f));
                float dome = lerp(0.68f, 1.16f, r1) * u * sqrt(u + 0.05f);
                h_best = av_smax(h_best, dome, 0.11f);
                if (dome > h_raw) { h_raw = dome; c_var = r0; dh3 = -d * (1.8f * sqrt(u + 0.05f) / max(rad * rad, 1e-4f)); }
            }
        }
    }
    float4 mic = pl_noise3(pw * 2.6f + float3(5.3f, 2.1f, 8.7f));
    float pap = saturate(h_best * 0.90f + (mic.w - 0.5f) * 0.16f);
    float crown = smoothstep(0.38f, 0.86f, pap) * (1.0f - crease * 0.45f);
    float valley = saturate((1.0f - smoothstep(0.06f, 0.46f, pap)) * 0.90f + crease * 0.58f);

    bool is_chick = m.color.y > 0.30f;
    float3 c_crev = is_chick ? float3(0.42f, 0.22f, 0.18f) : float3(0.024f, 0.0012f, 0.0015f);
    float3 c_mid  = is_chick ? float3(0.76f, 0.46f, 0.38f) : float3(0.145f, 0.0065f, 0.0085f);
    float3 c_crn  = is_chick ? float3(0.88f, 0.62f, 0.54f) : float3(0.265f, 0.0145f, 0.0175f);
    float3 c_tip  = is_chick ? float3(0.94f, 0.74f, 0.66f) : float3(0.310f, 0.0240f, 0.0260f);
    float3 alb = lerp(c_crev, c_mid, smoothstep(0.04f, 0.50f, pap));
    alb = lerp(alb, c_crn, crown * 0.86f);
    alb = lerp(alb, c_tip, smoothstep(0.72f, 0.96f, pap) * (0.18f + 0.16f * macro_sw) * 0.28f);
    alb = lerp(alb, c_mid * 0.58f, smoothstep(0.46f, 0.82f, vasc_m) * 0.35f);
    alb *= lerp(0.86f, 1.14f, macro_sw) * lerp(0.86f, 1.14f, c_var) * lerp(0.90f, 1.10f, mic.w);
    alb += (is_chick ? float3(0.02f, 0.01f, 0.008f) : float3(0.018f, 0.0012f, 0.0014f)) * valley;
    float ao = clamp(1.0f - valley * 0.42f - crease * 0.22f, 0.36f, 1.0f);

    o_mat.base = alb * ao;
    o_mat.rough = clamp(lerp(lerp(0.64f, 0.58f, crown), lerp(0.68f, 0.74f, crease), smoothstep(0.18f, 0.80f, valley)), 0.58f, 0.74f);
    o_mat.metallic = 0.0f; o_mat.sheen = 0.0f; o_mat.asp = 1.0f; o_mat.bt = t_v;
    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * sc * 0.28f);
        float3 g = dh3 * 0.48f + mic.xyz * 0.26f;
        n = pl_rnm_perturb(n, t_v, b_v, float2(dot(g, t_v), dot(g, b_v)), bump * 0.55f * aa);
    }
}

// 2. avian_beak_horn: Laminated beta-keratin beak, spurs & claws with wear scratches.
public void eval_avian_beak_horn(RawMat m, float3 local, inout float3 n, float fp, inout Mat o_mat) {
    float sc = max(m.secondary.w, 40.0f), bump = max(m.pattern.y, 0.0f);
    float wear = m.fx.y > 0.0f ? saturate(m.fx.y) : 0.36f;
    float half_h = max(m.tex.w, 1e-4f);
    float3 t_v, b_v;
    onb(n, t_v, b_v);
    // Longitudinal axis along beak (-Y) or claw/spur
    float tip_t = saturate(0.5f - 0.5f * local.y / half_h);
    float3 p = local * sc;
    float base_f = pl_fbm3(p * 0.14f + float3(2.1f, 5.4f, 1.8f), 3u);
    float base_mask = saturate(smoothstep(0.18f, 0.82f, (1.0f - tip_t) * 0.72f + base_f * 0.28f));
    float tip_zone = saturate(1.0f - base_mask * 0.60f);

    // 3-scale longitudinal fibrous keratin striations + transverse growth lamellae
    float3 p_lon = float3(p.x * 2.4f, p.y * 0.32f, p.z * 2.4f);
    float s_med = pl_fbm3(p_lon + float3(1.7f, 3.2f, 6.4f), 3u);
    float s_fin = pl_ridged3(p_lon * 2.8f + float3(8.1f, 1.9f, 4.3f), 2u);
    float4 mic = pl_noise3(p * 3.8f + float3(3.7f, 9.1f, 2.2f));
    float fiber = saturate(s_med * 0.52f + s_fin * 0.48f);
    float lam = pl_ridged3(float3(p.x * 0.35f, p.y * 1.9f, p.z * 0.35f) + float3(4.2f, 1.1f, 7.3f), 2u);
    float lam_lip = smoothstep(0.64f, 0.90f, lam) * smoothstep(0.32f, 0.78f, base_f);

    // Fine foraging micro-scratches concentrated on worn tip/tomia
    float sc_raw = pl_ridged3(float3(p.x * 1.8f + p.y * 1.1f, p.y * 2.2f - p.z * 1.3f, p.z * 1.8f), 2u);
    float scratch = smoothstep(0.76f, 0.96f, sc_raw) * wear * (0.45f + 0.55f * tip_zone);
    float sc_lip = smoothstep(0.64f, 0.78f, sc_raw) * (1.0f - scratch) * wear * tip_zone;

    float3 c_base = max3(m.color.xyz) > 1e-4f ? m.color.xyz : float3(0.075f, 0.068f, 0.062f);
    float3 c_tip  = max3(m.secondary.xyz) > 1e-4f ? m.secondary.xyz : float3(0.400f, 0.340f, 0.260f);
    float3 c_mid  = lerp(c_base, c_tip, 0.54f);
    float3 alb = lerp(lerp(c_mid, c_tip, saturate(0.35f + 0.55f * (1.0f - base_mask))), c_base, base_mask * 0.86f);
    alb *= lerp(0.78f, 1.22f, fiber) * lerp(0.90f, 1.10f, mic.w);
    alb = lerp(alb, c_tip * 1.08f, saturate(lam_lip * 0.42f + sc_lip * 0.52f));
    alb *= lerp(1.0f, 0.52f, scratch * 0.75f);
    float ao = clamp(1.0f - scratch * 0.52f - (1.0f - fiber) * 0.16f, 0.28f, 1.0f);

    o_mat.base = alb * ao;
    float r_body = clamp(lerp(0.38f, 0.48f, saturate(base_mask * 0.40f + (1.0f - fiber) * 0.45f)), 0.38f, 0.48f);
    o_mat.rough = lerp(r_body, lerp(0.56f, 0.72f, scratch), smoothstep(0.08f, 0.52f, max(scratch, lam_lip * 0.55f)));
    o_mat.metallic = 0.0f; o_mat.sheen = 0.0f; o_mat.asp = 1.0f; o_mat.bt = t_v;
    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * sc * 0.25f);
        float2 dh = float2((s_fin - 0.5f) * 0.45f + (mic.x - 0.5f) * 0.22f, (lam_lip - scratch) * 0.55f);
        n = pl_rnm_perturb(n, t_v, b_v, dh, bump * 0.48f * aa);
    }
}

// 3. avian_podotheca: Tarsus & Toe Scutes (scute_mask=1) vs Convex Pebble Reticula (scute_mask=0).
public void eval_avian_podotheca(RawMat m, float3 local, inout float3 n, float fp, float scute_mask, inout Mat o_mat) {
    float sc = max(m.secondary.w, 32.0f), bump = max(m.pattern.y, 0.0f);
    float3 t_v, b_v;
    onb(n, t_v, b_v);
    float3 p = local * sc;
    float macro_w = pl_fbm3(p * 0.12f + float3(2.3f, 7.1f, 4.9f), 3u);
    float blotch = pl_fbm3(p * 0.34f + float3(9.1f, 3.3f, 1.7f), 3u);
    float4 mic = pl_noise3(p * 2.8f + float3(4.1f, 8.2f, 6.3f));

    // Cylindrical-ish anterior/dorsal wrap coordinates for arched scutes
    float u_wrap = atan2(local.x, -local.y + 1e-5f) * 0.55f;
    float v_limb = (local.z * 0.85f - local.y * 0.52f) * sc * 0.58f;
    float2 q_sc = float2(u_wrap * sc * 0.16f, v_limb) + float2((macro_w - 0.5f) * 0.22f, (blotch - 0.5f) * 0.18f);
    int64_t ry = int64_t(floor(q_sc.y));
    float fy = frac(q_sc.y), fx = frac(q_sc.x + float(ry & 1ll) * 0.44f);
    float ax = abs(fx - 0.5f) * 2.0f;
    float arch = 0.18f * (1.0f - ax * ax);
    float d_lip = saturate((fy + arch) * 1.15f);
    float groove_sc = smoothstep(0.88f, 0.99f, fy + arch) + (1.0f - smoothstep(0.0f, 0.10f, fy)) * 0.72f + smoothstep(0.84f, 0.99f, ax) * 0.68f;
    groove_sc = saturate(groove_sc);
    float crown_sc = smoothstep(0.18f, 0.72f, fy) * (1.0f - smoothstep(0.76f, 0.96f, ax));
    float lip_dry = smoothstep(0.68f, 0.88f, fy + arch) * (1.0f - groove_sc);
    float stria_v = pl_ridged3(float3(p.x * 2.8f, p.y * 2.8f, p.z * 0.45f), 2u);

    // Non-overlapping plump convex pebble reticula in 3D (ZERO Voronoi mud cracks!)
    float3 pr = p * 0.95f + (pl_noise3(p * 0.22f).xyz) * 0.15f;
    float3 br = floor(pr), fr = pr - br;
    float3 brc = clamp(br, float3(-4.6e18f), float3(4.6e18f));
    int64_t rx0 = int64_t(brc.x), ry0 = int64_t(brc.y), rz0 = int64_t(brc.z);
    float d1 = 0.0f, d2 = 0.0f, r_tone = 0.5f;
    float3 r_dh = float3(0.0f);
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dy = -1; dy <= 1; ++dy) {
            for (int dx = -1; dx <= 1; ++dx) {
                int64_t cx = rx0 + dx, cy = ry0 + dy, cz = rz0 + dz;
                float h0 = pl_hash3(cx, cy, cz), h1 = pl_hash3(cx + 17, cy + 31, cz + 7), h2 = pl_hash3(cx + 53, cy + 11, cz + 29);
                float3 dv = fr - (float3(float(dx), float(dy), float(dz)) + lerp(float3(0.20f), float3(0.80f), float3(h0, h1, h2)));
                float dm = sqrt(saturate(1.0f - dot(dv, dv) * 1.45f)) * lerp(0.84f, 1.18f, h2);
                if (dm > d1) { d2 = d1; d1 = dm; r_tone = h0; r_dh = -dv * 1.45f; }
                else if (dm > d2) { d2 = dm; }
            }
        }
    }
    float sep = max(d1 - d2, 0.0f);
    float groove_rt = saturate(smoothstep(0.24f, 0.02f, sep) * (1.0f - smoothstep(0.50f, 0.88f, d1)));
    float crown_rt = smoothstep(0.32f, 0.86f, d1);

    float w_sc = saturate(scute_mask);
    float crown = lerp(crown_rt, crown_sc, w_sc);
    float groove = lerp(groove_rt * 0.52f, groove_sc * 0.24f, w_sc);
    float dry = lerp(smoothstep(0.68f, 0.94f, d1) * 0.28f, lip_dry * 0.65f, w_sc);
    float tone = lerp(r_tone, pl_hash3(ry, int64_t(floor(q_sc.x)), 19), w_sc);

    float3 c_grv = float3(0.115f, 0.075f, 0.036f);
    float3 c_base = float3(0.265f, 0.185f, 0.082f);
    float3 c_crn = float3(0.465f, 0.345f, 0.175f);
    float3 c_dry = float3(0.580f, 0.475f, 0.305f);
    float3 alb = lerp(c_base, c_crn, saturate(crown * 0.82f + stria_v * 0.18f));
    alb = lerp(alb, float3(0.195f, 0.135f, 0.062f), smoothstep(0.42f, 0.82f, blotch) * 0.32f);
    alb *= lerp(0.86f, 1.14f, tone) * lerp(0.88f, 1.12f, macro_w) * lerp(0.90f, 1.10f, mic.w);
    alb = lerp(alb, c_dry, dry * 0.45f);
    alb = lerp(alb, c_grv, smoothstep(0.22f, 0.84f, groove) * 0.62f);
    float ao = clamp(1.0f - groove * 0.38f, 0.42f, 1.0f);

    o_mat.base = alb * ao;
    float r_ker = clamp(lerp(0.68f, 0.50f, crown) + dry * 0.10f + (mic.w - 0.5f) * 0.08f, 0.48f, 0.74f);
    o_mat.rough = lerp(r_ker, 0.88f, smoothstep(0.24f, 0.78f, groove));
    o_mat.metallic = 0.0f; o_mat.sheen = 0.0f; o_mat.asp = 1.0f; o_mat.bt = t_v;
    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * sc * 0.25f);
        float2 dh_sc = float2((stria_v - 0.5f) * 0.40f, (d_lip - groove_sc) * 0.75f);
        float2 dh_rt = float2(dot(r_dh, t_v), dot(r_dh, b_v)) * 0.65f;
        n = pl_rnm_perturb(n, t_v, b_v, lerp(dh_rt, dh_sc, w_sc), bump * 0.58f * aa);
    }
}

// 4. avian_hackle_saddle: Lanceolate fiery golden-copper silky plumes + Kajiya-Kay sheen.
public void eval_avian_hackle_saddle(RawMat m, float3 local, inout float3 n, float fp, float3 t_flow, float3 b_side, inout Mat o_mat) {
    float sc = max(m.secondary.w, 48.0f), bump = max(m.pattern.y, 0.0f);
    float warp = pl_fbm3(local * (sc * 0.28f) + float3(2.4f, 6.1f, 3.7f), 3u) - 0.5f;
    float patch_n = pl_fbm3(local * (sc * 0.14f) + float3(7.1f, 1.9f, 4.3f), 2u);
    float u_ax = dot(local, b_side) * sc * 1.35f + warp * 0.42f;
    float v_ax = dot(local, t_flow) * sc * 0.28f + warp * 0.16f;
    int64_t cx = int64_t(floor(u_ax)), cy = int64_t(floor(v_ax));
    float lu = frac(u_ax) - 0.5f, lv = frac(v_ax);
    float h0 = pl_hash3(cx, cy, 17), h1 = pl_hash3(cx, cy, 73);
    float au = abs(lu) * 2.0f;
    float rachis = exp(-lu * lu * 280.0f) * smoothstep(0.98f, 0.78f, lv);
    float b_ph = (lv * 2.8f - au * 1.75f) * 26.0f + warp * 4.5f + h0 * AV_TAU;
    float sb = sin(b_ph), cb = cos(b_ph);
    float barb = saturate(0.5f + 0.5f * sb * 0.72f + (pl_noise3(local * sc * 2.4f).w - 0.5f) * 0.28f);
    float tone = saturate(h1 * 0.52f + patch_n * 0.48f);

    float3 c_root = float3(0.032f, 0.005f, 0.001f);
    float3 c_mid  = lerp(float3(0.240f, 0.040f, 0.004f), float3(0.500f, 0.115f, 0.008f), tone);
    float3 c_tip  = lerp(float3(0.540f, 0.185f, 0.015f), float3(0.840f, 0.365f, 0.038f), tone);
    float3 c_rach = lerp(float3(0.260f, 0.072f, 0.008f), float3(0.850f, 0.440f, 0.082f), smoothstep(0.08f, 0.86f, lv));
    float3 alb = lerp(c_root, c_mid, smoothstep(0.05f, 0.46f, lv));
    alb = lerp(alb, c_tip, saturate(smoothstep(0.42f, 0.94f, lv) + smoothstep(0.35f, 0.95f, au) * 0.38f));
    alb *= lerp(0.58f, 1.34f, barb);
    alb = lerp(alb, c_rach, rachis * 0.82f);

    float3 t_barb = unit_or_z(t_flow * 0.86f + b_side * (lu >= 0.0f ? 0.51f : -0.51f));
    float kk = fl_kajiya_kay_sheen(t_barb, unit(float3(0.24f, 0.32f, 0.91f)), lerp(0.34f, 0.54f, 1.0f - lv));
    alb += lerp(float3(0.22f, 0.080f, 0.010f), float3(0.34f, 0.165f, 0.022f), lv) * kk * (0.42f + 0.58f * barb);
    float ao = saturate(lerp(0.42f, 1.0f, smoothstep(0.04f, 0.44f, lv)) * lerp(0.72f, 1.0f, barb));

    o_mat.base = alb * ao;
    o_mat.rough = clamp(lerp(0.35f, 0.62f, saturate(0.34f + (1.0f - barb) * 0.34f - rachis * 0.22f - kk * 0.10f)), 0.34f, 0.64f);
    o_mat.metallic = 0.0f; o_mat.sheen = -max(m.finish.y, 0.12f); o_mat.asp = 0.58f; o_mat.bt = t_flow;
    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * sc * 0.26f);
        n = pl_rnm_perturb(n, b_side, t_flow, float2(cb * 0.28f - lu * rachis * 4.0f, -cb * 0.14f), bump * 0.46f * aa);
    }
}

// 5. avian_flight_tail_feather: style_id=0 (hen barred russet) vs style_id=1 (rooster emerald/petrol iridescent).
public void eval_avian_flight_tail(RawMat m, float3 local, inout float3 n, float fp, float3 t_flow, float3 b_side, uint style_id, bool is_wing, inout Mat o_mat) {
    float sc = max(m.secondary.w, 60.0f), bump = max(m.pattern.y, 0.0f);
    float half_h = max(m.tex.w, 1e-4f);
    float hz = saturate(0.5f + 0.5f * local.z / half_h);
    float warp = pl_fbm3(local * (sc * 0.22f) + float3(3.7f, 1.9f, 6.2f), 2u) - 0.5f;
    float u_v = dot(local, b_side) * sc * 0.85f + warp * 0.25f;
    float v_v = dot(local, t_flow) * sc * 0.85f + warp * 0.35f;
    float u_c = frac(u_v) - 0.48f;
    float au = abs(u_c), sgn = u_c >= 0.0f ? 1.0f : -1.0f;
    float rachis = 1.0f - smoothstep(0.012f, 0.022f, au);
    float b_coord = (v_v * 14.0f - au * 9.5f) * 4.5f + warp * 4.0f;
    float b_ph = frac(b_coord), cb = cos(b_ph * AV_TAU);
    float inter_grv = smoothstep(0.02f, 0.12f, b_ph) * smoothstep(0.98f, 0.88f, b_ph);
    float barb_r = saturate(sin(saturate((b_ph - 0.05f) / 0.90f) * PI) * inter_grv);
    float3 t_barb = unit_or_z(t_flow * 0.82f + b_side * (sgn * 0.57f));
    float3 h_ref = unit(float3(0.28f, 0.34f, 0.90f));
    float nv_est = saturate(0.32f + 0.56f * abs(is_wing ? n.x : n.z) + 0.12f * barb_r);

    if (style_id == 0u) {
        // Hen barred flight/tail feather (warm russet-tan & dark barred melanin)
        float bar_w = 0.5f + 0.5f * cos((v_v * 0.65f + au * 0.55f + warp * 0.45f) * AV_TAU);
        float dark_bar = smoothstep(0.46f, 0.76f, bar_w);
        float3 warm_c = lerp(float3(0.560f, 0.320f, 0.105f), float3(0.380f, 0.115f, 0.016f), saturate(0.45f + warp));
        float3 dark_c = lerp(float3(0.016f, 0.016f, 0.018f), float3(0.140f, 0.148f, 0.138f), barb_r);
        float3 alb = lerp(warm_c, dark_c, dark_bar) * lerp(0.42f, 1.24f, inter_grv * 0.78f + 0.22f);
        alb = lerp(alb, float3(0.018f, 0.016f, 0.015f), rachis);
        o_mat.base = alb;
        o_mat.rough = clamp(lerp(0.34f, 0.64f, saturate(0.28f + (1.0f - barb_r) * 0.48f - rachis * 0.14f)), 0.28f, 0.66f);
    } else {
        // Rooster sickle tail & iridescent wing bar (deep obsidian-black + subtle dark emerald/petrol iridescence)
        float broad = saturate(0.18f + 0.82f * abs(n.x));
        float3 jet = lerp(float3(0.004f, 0.005f, 0.006f), float3(0.013f, 0.016f, 0.018f), barb_r * 0.70f);
        float3 irid = aft_iridescence_sheen(nv_est, t_barb, h_ref, is_wing ? 0.36f : 0.28f, is_wing ? 0.42f : 0.32f);
        if (is_wing) {
            float m_bar = smoothstep(0.26f, 0.38f, hz + warp * 0.06f) * smoothstep(0.58f, 0.46f, hz + warp * 0.06f);
            float3 base_w = lerp(m.color.xyz, m.secondary.xyz, saturate(0.20f + 0.58f * barb_r));
            float3 bar_c = float3(0.003f, 0.012f, 0.020f) + irid * float3(0.45f, 0.78f, 1.10f) * (0.45f + 0.55f * barb_r);
            o_mat.base = lerp(base_w, bar_c, m_bar);
            o_mat.rough = lerp(0.56f, 0.36f, m_bar);
        } else {
            float3 alb = (jet + irid * float3(0.50f, 0.95f, 0.62f) * (0.45f + 0.55f * barb_r) * broad) * lerp(0.26f, 1.0f, broad);
            alb = lerp(alb, float3(0.007f, 0.009f, 0.010f), rachis * 0.85f);
            o_mat.base = alb;
            o_mat.rough = clamp(lerp(0.24f, 0.44f, saturate(0.24f + (1.0f - barb_r) * 0.50f)) * lerp(1.15f, 0.88f, broad), 0.22f, 0.46f);
        }
    }
    o_mat.metallic = 0.0f; o_mat.sheen = -max(m.finish.y, 0.08f); o_mat.asp = 0.56f; o_mat.bt = t_flow;
    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * sc * 0.28f);
        n = pl_rnm_perturb(n, b_side, t_flow, float2(cb * 0.26f, -cb * 0.14f), bump * 0.44f * aa);
    }
}
