// Bob 3D Procedural Avian Plumage (SH_PLUMAGE=24) & Sub-Millimeter Down (SH_DOWN=25)
// Evaluates in Rest-Pose Object-Space (pos_bind) with infinite resolution and 0 static PNGs.
// Isolated module (imports `shared` + `proc_plumage_avian`) — compiles to Metal MSL & Vulkan SPIR-V.
module proc_plumage;

import shared;
import proc_plumage_avian;

public static const uint SH_PLUMAGE = 24u;
public static const uint SH_DOWN = 25u;
public static const uint FLAG_PROC_CARD = 8u;
public static const uint FLAG_PROC_DOWN_SHELL = 16u;

struct FeatherCell {
    float height;
    float barbs;
    float rachis;
    float edge_rim;
    float cell_id;
    float2 dh;
};

// Staggered imbricated roof-shingle feather cells + fine angled V-barbs + central rachis.
static FeatherCell eval_feather_grid(float2 uv, float barb_freq, float warp_v) {
    FeatherCell best;
    best.height = 0.0f; best.barbs = 0.5f; best.rachis = 0.0f;
    best.edge_rim = 0.0f; best.cell_id = 0.5f; best.dh = float2(0.0f);
    float best_score = -1.0f;
    float2 base_cell = floor(uv);
    for (int ry = -1; ry <= 0; ++ry) {
        int64_t cy = int64_t(base_cell.y) + int64_t(ry);
        float ux = uv.x + float(cy & 1ll) * 0.5f;
        int64_t cx0 = int64_t(floor(ux));
        for (int rx = -1; rx <= 1; ++rx) {
            int64_t cx = cx0 + int64_t(rx);
            float h0 = pl_hash3(cx, cy, 17), h1 = pl_hash3(cx, cy, 31), h2 = pl_hash3(cx, cy, 47);
            float lu = ux - (float(cx) + 0.5f + (h0 - 0.5f) * 0.16f);
            float lv = (uv.y - (float(cy) + (h1 - 0.5f) * 0.14f)) / (1.35f + 0.25f * h2);
            if (lv < 0.0f || lv > 1.08f) continue;
            float wp = max(0.54f * (1.0f - 0.52f * lv * lv) * smoothstep(0.0f, 0.14f, lv), 0.04f);
            float au = abs(lu) / wp;
            float vane = smoothstep(1.05f, 0.58f, au) * smoothstep(0.0f, 0.12f, lv) * smoothstep(1.04f, 0.72f, lv);
            if (vane <= 1e-4f) continue;

            float rachis = exp(-lu * lu * 240.0f) * (1.0f - 0.45f * lv) * vane;
            float b_ph = (abs(lu) * 1.18f - lv * 0.82f) * barb_freq + warp_v * 3.2f + h0 * 6.283f;
            float sb = sin(b_ph), cb = cos(b_ph);
            float barbs = 0.5f + 0.5f * sb;
            float notch = smoothstep(0.65f, 1.02f, au) * (0.35f + 0.65f * barbs);
            float h_val = saturate((0.42f + 0.46f * lv + 0.12f * barbs + 0.20f * rachis - 0.18f * notch) * vane);
            float score = h_val + float(ry) * 0.22f + 0.08f * h2;
            if (score > best_score) {
                best_score = score;
                best.height = h_val; best.barbs = barbs; best.rachis = rachis;
                best.edge_rim = smoothstep(0.55f, 0.96f, max(au, lv * 0.96f)) * vane;
                best.cell_id = h0;
                float sgn_u = lu >= 0.0f ? 1.0f : -1.0f;
                best.dh = float2(cb * sgn_u * 1.18f * 0.28f * vane - lu * 480.0f * rachis * 0.04f - lu * 0.58f * vane,
                                 -cb * 0.82f * 0.24f * vane + (0.35f - 0.60f * lv) * vane);
            }
        }
    }
    return best;
}

// SH_PLUMAGE (24): Dispatches all 8 avian biological surface shaders via tract_mode (m.pattern.z):
//   0=sculpted lock, 1=rooster body (feather_layered+hackle+skin+down), 2=hen body,
//   3=rooster sickle tail (avian_flight_tail style=1), 4=rooster wing bar (style=1),
//   5=comb/face/wattles (organic_skin_pores), 6=beak/spur/claw (avian_beak_horn),
//   7=leg scutes (avian_podotheca mask=1), 8=leg reticula (avian_podotheca mask=0),
//   9=hackle/saddle lock (avian_hackle_saddle), 10=hen flight/tail (avian_flight_tail style=0).
public void eval_plumage_3d(RawMat m, float3 local, inout float3 n, float fp, Sheet sheet,
                            inout Mat o_mat) {
    float tract_mode = m.pattern.z;
    if (tract_mode >= 4.5f && tract_mode < 5.5f) { eval_avian_comb_skin(m, local, n, fp, o_mat); return; }
    if (tract_mode >= 5.5f && tract_mode < 6.5f) { eval_avian_beak_horn(m, local, n, fp, o_mat); return; }
    if (tract_mode >= 6.5f && tract_mode < 8.5f) { eval_avian_podotheca(m, local, n, fp, tract_mode < 7.5f ? 1.0f : 0.0f, o_mat); return; }

    float scale = max(m.secondary.w, 4.0f);
    float bump = max(m.pattern.y, 0.0f);
    float half_h = max(m.tex.w, 1e-4f);
    float hz = saturate(0.5f + 0.5f * local.z / half_h);
    float hy = local.y / half_h;
    bool is_card = (m.images.w & FLAG_PROC_CARD) != 0u;

    float neck_w = smoothstep(0.46f, 0.72f, hz) * smoothstep(0.32f, -0.05f, hy);
    float3 flow_dir = unit(lerp(float3(0.0f, 0.74f, -0.67f), float3(0.0f, 0.26f, -0.965f), neck_w));
    float3 f_proj = flow_dir - n * dot(flow_dir, n);
    float3 t_flow = dot(f_proj, f_proj) > 1e-6f ? unit(f_proj) : unit(cross(n, float3(1.0f, 0.0f, 0.0f)));
    float3 b_side = unit(cross(n, t_flow));
    if (is_card && sheet.at.z > 0.0f) { t_flow = unit_or_z(sheet.v); b_side = unit_or_z(sheet.u); }

    if (tract_mode >= 8.5f && tract_mode < 9.5f) { eval_avian_hackle_saddle(m, local, n, fp, t_flow, b_side, o_mat); return; }
    if (tract_mode >= 9.5f) { eval_avian_flight_tail(m, local, n, fp, t_flow, b_side, 0u, false, o_mat); return; }
    if (tract_mode >= 2.5f && tract_mode < 4.5f) { eval_avian_flight_tail(m, local, n, fp, t_flow, b_side, 1u, tract_mode >= 3.5f, o_mat); return; }

    float local_scale = scale * lerp(1.0f, 2.5f, smoothstep(0.70f, 0.92f, hz));
    float warp_n = pl_fbm3(local * (local_scale * 0.35f) + float3(3.1f, 7.4f, 1.9f), 3u) - 0.5f;
    float fine_n = pl_fbm3(local * (local_scale * 1.4f) + float3(9.2f, 2.7f, 5.3f), 2u);
    bool is_lock = (tract_mode <= 0.5f);
    FeatherCell fc;
    if (is_lock) {
        float b_ph = (dot(local, b_side) * 4.6f - dot(local, t_flow) * 2.2f) * local_scale + warp_n * 3.0f;
        float sb = sin(b_ph), cb = cos(b_ph);
        fc.barbs = 0.5f + 0.5f * sb;
        fc.height = saturate(0.32f + 0.44f * fine_n + 0.24f * fc.barbs);
        fc.rachis = 0.0f; fc.edge_rim = smoothstep(0.55f, 0.95f, fine_n); fc.cell_id = fine_n;
        fc.dh = float2(cb * 0.22f, -cb * 0.10f);
    } else if (is_card && sheet.at.z > 0.0f) {
        fc = eval_feather_grid(float2((sheet.at.x - 0.5f) * 2.2f, sheet.at.y * 1.4f), 46.0f, warp_n * 0.4f);
    } else {
        float v_along = (local.y * 0.72f - local.z * 0.69f) * local_scale * lerp(0.68f, 0.36f, neck_w) + warp_n * 0.20f;
        FeatherCell fc_d = eval_feather_grid(float2(local.x * local_scale + warp_n * 0.16f, v_along), 76.0f, warp_n);
        FeatherCell fc_l = eval_feather_grid(float2((local.z * 0.72f + local.y * 0.69f) * local_scale + warp_n * 0.16f, v_along), 76.0f, warp_n);
        float blend = pl_height_blend(fc_d.height, fc_l.height, smoothstep(0.32f, 0.76f, abs(n.x)), 0.18f);
        fc.height = lerp(fc_d.height, fc_l.height, blend); fc.barbs = lerp(fc_d.barbs, fc_l.barbs, blend);
        fc.rachis = lerp(fc_d.rachis, fc_l.rachis, blend); fc.edge_rim = lerp(fc_d.edge_rim, fc_l.edge_rim, blend);
        fc.cell_id = lerp(fc_d.cell_id, fc_l.cell_id, blend); fc.dh = lerp(fc_d.dh, fc_l.dh, blend);
    }

    float3 col = lerp(m.color.xyz, m.secondary.xyz, saturate(0.18f + 0.56f * fc.height + 0.26f * fc.edge_rim));
    float face_mask = 0.0f, down_mask = 0.0f;
    float4 pap0 = pl_noise3(local * 2400.0f), pap1 = pl_noise3(local * 4800.0f + float3(5.3f, 2.1f, 8.7f));
    float pap_h = smoothstep(0.22f, 0.80f, 0.56f * pap0.w + 0.44f * pap1.w);
    float3 pap_g = pap0.xyz * 0.25f + pap1.xyz * 0.35f;
    float kk = fl_kajiya_kay_sheen(t_flow, unit(float3(0.26f, 0.34f, 0.90f)), 0.52f);

    if (tract_mode > 0.5f && tract_mode < 1.5f) {
        // Rooster body: feather_layered breast + avian_hackle_saddle neck/saddle + organic_skin_pores face + down_plumage thighs
        float3 c_breast = lerp(lerp(float3(0.007f, 0.008f, 0.010f), float3(0.020f, 0.022f, 0.026f), fc.height), float3(0.068f, 0.028f, 0.009f), fc.edge_rim * 0.44f);
        c_breast += fl_iridescence_tint(saturate(0.35f + 0.55f * abs(n.x)), 0.08f) * (0.35f + 0.65f * kk);
        float3 c_back = lerp(float3(0.048f, 0.011f, 0.002f), float3(0.210f, 0.056f, 0.008f), saturate(fc.height + 0.16f * fc.edge_rim));
        float3 c_hackle = lerp(float3(0.110f, 0.024f, 0.003f), float3(0.360f, 0.115f, 0.010f), saturate(0.20f + 0.58f * fc.barbs + 0.22f * fc.rachis));
        c_hackle += float3(0.08f, 0.036f, 0.006f) * kk * (0.40f + 0.60f * fc.barbs);
        float m_dorsal = smoothstep(0.25f, 0.65f, n.z) * smoothstep(0.30f, 0.48f, hz);
        float m_back = max(smoothstep(-0.18f, 0.28f, hy + warp_n * 0.18f) * smoothstep(0.24f, 0.50f, hz + warp_n * 0.12f), m_dorsal);
        float m_hackle = smoothstep(0.40f, 0.64f, hz + warp_n * 0.16f) * smoothstep(0.28f, -0.08f, hy + warp_n * 0.18f);
        float m_wing = smoothstep(0.44f, 0.54f, abs(local.x) / half_h) * smoothstep(0.26f, 0.38f, hz);
        face_mask = smoothstep(0.78f, 0.84f, hz) * smoothstep(0.995f, 0.960f, hz) * smoothstep(-0.56f, -0.70f, hy);
        down_mask = smoothstep(0.30f, 0.12f, hz + warp_n * 0.08f);
        col = lerp(c_breast, c_back, pl_height_blend(fc.height, fc.height * 0.95f + 0.08f, max(m_back, m_wing), 0.22f));
        col = lerp(col, c_hackle, pl_height_blend(fc.height, fc.height + 0.14f, max(m_hackle, m_back * smoothstep(0.12f, 0.38f, hy)), 0.20f));
        col = lerp(col, c_hackle * 0.88f, pl_height_blend(fc.height, fc.height + 0.08f, smoothstep(0.74f, 0.88f, hz + warp_n * 0.08f), 0.18f));
        float3 c_thigh = lerp(float3(0.012f, 0.009f, 0.007f), float3(0.032f, 0.022f, 0.014f), fine_n) + dp_charlie_sheen_fuzz(saturate(abs(n.x)), 0.82f, float3(0.035f, 0.022f, 0.012f));
        col = lerp(col, c_thigh, down_mask * 0.72f);
        col = lerp(col, lerp(float3(0.115f, 0.0055f, 0.0070f), float3(0.255f, 0.0140f, 0.0165f), pap_h), face_mask);
    } else if (tract_mode >= 1.5f && tract_mode < 2.5f) {
        // Hen body: warm russet-chestnut barred contour + soft downy belly + crimson face
        float3 c_torso = lerp(float3(0.052f, 0.016f, 0.005f), float3(0.195f, 0.068f, 0.018f), saturate(fc.height * 0.85f + 0.20f * fc.edge_rim));
        float3 c_neck = lerp(float3(0.068f, 0.022f, 0.006f), float3(0.270f, 0.098f, 0.025f), saturate(0.25f + 0.52f * fc.barbs + 0.20f * fc.rachis));
        float3 c_belly = lerp(float3(0.075f, 0.028f, 0.010f), float3(0.215f, 0.086f, 0.030f), fc.height) + dp_charlie_sheen_fuzz(saturate(abs(n.x)), 0.82f, float3(0.08f, 0.05f, 0.02f));
        face_mask = smoothstep(0.76f, 0.85f, hz) * smoothstep(-0.18f, -0.35f, hy) * 0.88f;
        down_mask = smoothstep(0.32f, 0.14f, hz + warp_n * 0.12f);
        col = lerp(c_torso, c_neck, pl_height_blend(fc.height, fc.height + 0.10f, smoothstep(0.48f, 0.74f, hz + warp_n * 0.16f), 0.22f));
        col = lerp(col, c_belly, pl_height_blend(fc.height, fc.height + 0.06f, down_mask, 0.24f));
        col = lerp(col, lerp(float3(0.180f, 0.012f, 0.011f), float3(0.420f, 0.028f, 0.024f), pap_h), face_mask);
    }

    float root_ao = lerp(lerp(0.54f, 1.04f, saturate(fc.height * 0.85f + 0.15f * fine_n)), 0.76f + 0.24f * pap_h, face_mask);
    o_mat.base = col * (root_ao * lerp(0.86f + 0.28f * fc.cell_id, 1.0f, face_mask));
    float r_f = clamp(m.pbr.y + (0.5f - fc.barbs) * 0.10f - fc.rachis * 0.08f + down_mask * 0.14f, 0.26f, 0.92f);
    o_mat.rough = lerp(r_f, 0.66f - 0.08f * pap_h, face_mask);
    o_mat.sheen = lerp(-max(m.finish.y, 0.08f), 0.0f, face_mask);
    o_mat.asp = lerp(0.66f, 1.0f, face_mask);
    o_mat.bt = t_flow;

    if (bump > 0.0f) {
        float aa = saturate(1.0f - fp * scale * 0.30f);
        float2 dh_pap = float2(dot(pap_g, b_side), dot(pap_g, t_flow)) * 0.44f;
        n = pl_rnm_perturb(n, b_side, t_flow, lerp(fc.dh, dh_pap, face_mask), bump * (is_lock ? 0.38f : 0.64f) * aa);
    }
}

// SH_DOWN (25): Infinite-resolution 3D sub-millimeter downy strand alpha (zero PNG atlas!).
public float eval_down_alpha(RawMat m, float3 local, float3 n, float hit_ao) {
    float shell_t = saturate((hit_ao - 0.54f) / 0.46f);
    float freq = clamp(m.secondary.w, 60.0f, 1400.0f);
    float h_len = m.pattern.y > 0.0f ? m.pattern.y : 0.0085f;
    float droop = max(m.pattern.z, 0.0f);
    float3 nu = unit_or_z(n);
    float3 p_root = local - nu * (h_len * shell_t) + float3(0.0f, 0.0f, droop * shell_t * shell_t)
                  + float3(0.0f, -0.45f, 0.22f) * (h_len * shell_t * shell_t * 0.9f);
    float clump = pl_fbm3(p_root * (freq * 0.10f) + float3(2.3f, 5.1f, 7.9f), 2u);
    float3 pf = p_root * freq + (pl_noise3(p_root * (freq * 0.18f) + float3(1.1f, 8.4f, 3.7f)).xyz) * (0.20f * shell_t * shell_t);
    float3 bc = clamp(floor(pf - 0.5f), float3(-4.6e18f), float3(4.6e18f));
    int64_t ix = int64_t(bc.x), iy = int64_t(bc.y), iz = int64_t(bc.z);
    float best_a = 0.0f;
    for (int dz = 0; dz <= 1; ++dz) {
        for (int dy = 0; dy <= 1; ++dy) {
            for (int dx = 0; dx <= 1; ++dx) {
                int64_t cx = ix + dx, cy = iy + dy, cz = iz + dz;
                float r1 = pl_hash3(cx, cy, cz), r2 = pl_hash3(cy + 19, cz + 7, cx + 31), r3 = pl_hash3(cz + 43, cx + 11, cy + 59);
                float sh_len = clamp(0.30f + 0.70f * r3 + (clump - 0.5f) * 0.22f, 0.20f, 1.0f);
                if (shell_t >= sh_len) continue;
                float3 dv = pf - (float3(float(cx), float(cy), float(cz)) + float3(0.18f + 0.64f * r1, 0.18f + 0.64f * r2, 0.18f + 0.64f * r3));
                float rad = (0.25f + 0.12f * r1) * pow(max(1.0f - shell_t / sh_len, 0.0f), 1.5f);
                best_a = max(best_a, smoothstep(rad + 0.09f, max(rad - 0.03f, 0.0f), length(dv - nu * dot(dv, nu))));
            }
        }
    }
    return best_a;
}

// SH_DOWN (25): Down plumage variants (natal_down / adult_breast_down / semiplume) + Charlie Sheen fuzz.
public void eval_down_3d(RawMat m, float3 local, inout float3 n, float fp, float hit_ao,
                         inout Mat o_mat, out float proc_alpha) {
    bool is_shell = (m.images.w & FLAG_PROC_DOWN_SHELL) != 0u;
    float shell_t = saturate((hit_ao - 0.54f) / 0.46f);
    float freq = clamp(m.secondary.w, 60.0f, 1400.0f);
    float micro = pl_fbm3(local * (freq * 0.35f) + float3(4.1f, 1.7f, 8.3f), 2u);
    float wisp = pow(pl_ridged3(local * (freq * 0.55f) + float3(1.9f, 6.4f, 3.2f), 2u), 1.45f);
    float3 c_tip = m.color.xyz;
    float3 c_root = max3(m.secondary.xyz) > 1e-4f ? m.secondary.xyz : (c_tip * float3(0.80f, 0.64f, 0.34f));
    float grad_t = is_shell ? saturate(0.32f + 0.68f * shell_t + (micro - 0.5f) * 0.10f) : saturate(0.30f + 0.50f * micro + 0.25f * wisp);
    float3 base = lerp(c_root, c_tip, grad_t);
    float3 warm_ao = is_shell ? lerp(float3(1.26f, 1.08f, 0.74f), float3(1.03f, 1.02f, 0.98f), shell_t) : float3(1.0f);
    float3 halo = dp_charlie_sheen_fuzz(saturate(1.0f - grad_t * 0.62f), 0.82f, c_tip * 0.18f) * (0.35f + 0.65f * wisp);
    o_mat.base = base * warm_ao + halo;
    o_mat.rough = clamp(m.pbr.y - 0.10f * grad_t + (micro - 0.5f) * 0.08f, 0.72f, 0.95f);
    o_mat.sheen = -max(m.finish.y, 0.20f);
    o_mat.asp = 0.78f;
    float3 t, b;
    onb(n, t, b);
    o_mat.bt = t;
    if (fp * freq < 0.8f) {
        float4 g = pl_noise3(local * (freq * 0.85f));
        n = pl_rnm_perturb(n, t, b, float2(dot(g.xyz, t), dot(g.xyz, b)), 0.16f * saturate(1.0f - fp * freq));
    }
    proc_alpha = is_shell ? eval_down_alpha(m, local, n, hit_ao) : 1.0f;
}
