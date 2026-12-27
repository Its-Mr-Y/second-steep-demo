// Pass 2: Full-Screen Atmospheric, Contact-SSAO, Multi-Pass Bloom & Painterly Post-Process Pass
// - Luminous Morning/Midday Mineral Sky & Volumetric-Lit Sunlit Scroll Clouds + Crescent Moon
// - Clean 1st-Person Tea Counter Vogel-Disk Depth-of-Field Bokeh (strict foreground protection)
// - Silky 12-Tap Golden-Angle View-Space SSAO with Bilateral Depth Rejection & Mineral Tint
// - Ultra-Clean Anti-Aliased Weighted Calligraphic Ink Outlines (architecture, rocks & hero props)
// - Enriched Golden Hour / Dawn Valley Air & 28-Tap IGN-Jittered Volumetric Crepuscular God-Rays
// - Creamy 4-Tap Tent Composite from Multi-Pass HDR Kawase Bloom Pyramid (bloom_tex, slot 3)
// - Strictly Weather-Gated 3-Depth Translucent Rain Streaks (weather_rain > 0.04 ONLY!)
// - C1-Continuous Qing Mineral Filmic Tonemapper + Ultra-Subtle Static Xuan-Paper Tooth
//
// Locked Wave-2 GPU ABI:
//   - post_vs.dxil: 0 samplers, 0 cbuffers
//   - post_ps.dxil: 4 samplers (t0/s0..t3/s3 space2), 1 cbuffer (PostUniforms, 144 bytes, b0 space3)

Texture2D    scene_tex   : register(t0, space2);
SamplerState scene_samp  : register(s0, space2);
Texture2D    depth_tex   : register(t1, space2);
SamplerState depth_samp  : register(s1, space2);
Texture2D    normal_tex  : register(t2, space2);
SamplerState normal_samp : register(s2, space2);
Texture2D    bloom_tex   : register(t3, space2); // Multi-pass Kawase HDR bloom buffer
SamplerState bloom_samp  : register(s3, space2);

// Exact 9 float4 = 144 bytes (locked ABI with renderer.odin)
cbuffer PostUniforms : register(b0, space3) {
    float4 params0;      // x = inv_w, y = inv_h, z = style_mode (0=Shan-Shui, 1=Sumi-e, 2=Woodblock), w = time
    float4 params1;      // rgb = fog_color, a = night_glow
    float4 cam_fwd_fov;  // xyz = camera forward, w = tan(fovy * 0.5)
    float4 cam_right_ap; // xyz = camera right, w = aspect
    float4 cam_up_dof;   // xyz = camera up, w = dof_strength (0=exploring, 1=1st-person brewing)
    float4 sun_dir_day;  // xyz = normalized sun/moon dir, w = day_time (0..1)
    float4 sun_uv_vis;   // xy = projected sun screen UV, z = godray visibility (0..1), w = is_night (0 or 1)
    float4 sky_horizon;  // rgb = warm horizon tint, a = godray intensity
    float4 sky_zenith;   // rgb = deep upper sky tint, a = weather_rain (0..1)
};

static const float CAM_NEAR = 0.12;
static const float CAM_FAR  = 220.0;

struct VSOutput {
    float4 sv_pos : SV_Position;
    float2 uv     : TEXCOORD0;
};

VSOutput VSMain(uint vid : SV_VertexID) {
    VSOutput o;
    float2 uv = float2((vid << 1) & 2, vid & 2);
    o.sv_pos = float4(uv * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    o.uv = uv;
    return o;
}

float hash21(float2 p) {
    p = frac(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return frac(p.x * p.y);
}

// Temporally static Interleaved Gradient Noise for silky, buzz-free SSAO, rays & bokeh
float ign(float2 sp) {
    return frac(52.9829189 * frac(dot(floor(sp), float2(0.06711056, 0.00583715))));
}

float value_noise(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

float fbm_clouds(float2 p) {
    float v = 0.0;
    float amp = 0.55;
    [unroll]
    for (int i = 0; i < 4; ++i) {
        v += value_noise(p) * amp;
        p = p * 2.08 + float2(17.3, 9.1);
        amp *= 0.48;
    }
    return v;
}

float3 safe_normalize(float3 v) {
    return v * rsqrt(max(dot(v, v), 1e-6));
}

float luma(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

float linearize_depth(float z) {
    return (CAM_NEAR * CAM_FAR) / max(CAM_FAR - saturate(z) * (CAM_FAR - CAM_NEAR), 1e-5);
}

float sample_lin_depth(float2 uv) {
    return linearize_depth(depth_tex.SampleLevel(depth_samp, uv, 0).r);
}

// Positive-forward view-space position from UV & linear depth
float3 view_pos_from_depth(float2 uv, float z) {
    float2 p = uv * float2(2.0, -2.0) + float2(-1.0, 1.0);
    p *= float2(cam_right_ap.w, 1.0) * cam_fwd_fov.w;
    return float3(p, 1.0) * z;
}

// Optical background Circle of Confusion protecting 0..3.6m foreground brewing counter & customer
float brew_coc(float z) {
    float optical = saturate(1.0 - 3.6 / max(z, 0.12));
    return optical * smoothstep(3.6, 6.8, z);
}

// =========================================================================
// SMOOTHER 12-TAP GOLDEN-ANGLE VIEW-SPACE SSAO WITH BILATERAL DEPTH REJECTION
// =========================================================================
float eval_mineral_ssao(float2 uv, float z, float3 world_n, float2x2 rot, float2 texel, int2 dims) {
    [branch]
    if (z >= 44.0 || z <= CAM_NEAR) {
        return 0.0;
    }

    static const float2 spiral[12] = {
        float2( 0.1050,  0.0000),
        float2(-0.1327,  0.1216),
        float2( 0.0223, -0.2540),
        float2( 0.2008,  0.2619),
        float2(-0.3988, -0.0705),
        float2( 0.4050, -0.2577),
        float2(-0.1441,  0.5359),
        float2(-0.2904, -0.5591),
        float2( 0.6622,  0.2418),
        float2(-0.7210,  0.2976),
        float2( 0.3624, -0.7745),
        float2( 0.2783,  0.8874)
    };

    float3 P = view_pos_from_depth(uv, z);
    float3 N = float3(
        dot(world_n, cam_right_ap.xyz),
        dot(world_n, cam_up_dof.xyz),
        dot(world_n, cam_fwd_fov.xyz)
    );
    N *= rsqrt(max(dot(N, N), 1e-5));

    // Adaptive contact-scale radius: crisp saucer/teacup contacts close-up -> creamy eave/bridge recesses
    float radius = lerp(0.072, 0.56, smoothstep(0.7, 7.0, z));
    float focal_px = 0.5 / max(texel.y * cam_fwd_fov.w, 1e-5);
    float radius_px = min((radius * focal_px) / max(z, 0.12), 28.0);
    float inv_r = rcp(max(radius, 1e-4));
    float bias = max(0.0014, radius * 0.018);

    int2 center = int2(uv * float2(dims));
    float occ = 0.0;
    float weight_sum = 0.0;

    [unroll]
    for (int i = 0; i < 12; ++i) {
        float2 off = mul(rot, spiral[i]) * radius_px;
        int2 q = center + int2(round(off));
        bool valid = all(q >= int2(0, 0)) && all(q < dims);
        q = clamp(q, int2(0, 0), dims - 1);

        float raw = depth_tex.Load(int3(q, 0)).r;
        float sz = linearize_depth(raw);
        float2 suv = (float2(q) + 0.5) * texel;

        float3 V = view_pos_from_depth(suv, sz) - P;
        float d2 = max(dot(V, V), 1e-7);
        float ndv = (dot(N, V) - bias) * rsqrt(d2);

        // Smooth grazing-angle rejection eliminates false self-shadowing on flat surfaces
        float horizon = saturate(ndv - 0.050);
        horizon *= smoothstep(0.0, 0.16, horizon);

        // Compact spatial support + bilateral depth rejection + asymmetric foreground silhouette edge guard
        float spatial = saturate(1.0 - d2 * inv_r * inv_r);
        float dz = (sz - z) * inv_r;
        float bilateral = exp2(-3.4 * dz * dz);
        float edge_guard = 1.0 - smoothstep(0.32, 0.72, -dz);

        float accept = (valid && raw < 0.99998 && any(q != center)) ? 1.0 : 0.0;
        float w = spatial * spatial * bilateral * edge_guard * accept;

        occ += horizon * w;
        weight_sum += w;
    }

    float ao = 1.88 * occ / max(weight_sum, 6.2);
    float dist_fade = 1.0 - smoothstep(16.0, 42.0, z);
    float fp_fade = smoothstep(1.5, 4.0, radius_px);
    return min(saturate(ao), 0.42) * dist_fade * fp_fade;
}

// =========================================================================
// LAYERED DAWN, CLEAR-DAY & GOLDEN HOUR VALLEY AERIAL PERSPECTIVE
// =========================================================================
float2 ss_twilight_weights() {
    float day = sun_dir_day.w;
    float clear = (1.0 - saturate(sun_uv_vis.w)) * (1.0 - 0.72 * saturate(sky_zenith.a));
    float dawn = 1.0 - smoothstep(0.04, 0.23, day);
    float dusk = smoothstep(0.30, 0.55, day);
    return float2(dawn, dusk) * clear;
}

float3 ss_valley_air(float3 color, float2 uv, float z, float time, float style_mode) {
    float2 tw = ss_twilight_weights();
    float night = saturate(sun_uv_vis.w);
    float rain  = saturate(sky_zenith.a);
    float clear = (1.0 - night) * (1.0 - smoothstep(0.12, 0.82, rain));

    float twilight = saturate(tw.x + tw.y);
    float clear_mid = clear * (1.0 - twilight);
    float strength = saturate(twilight + 0.36 * clear_mid);

    if (strength < 0.002 || z < 6.0) {
        return color;
    }

    float3 v = safe_normalize(view_pos_from_depth(uv, z));
    float3 ray = safe_normalize(
        cam_right_ap.xyz * v.x +
        cam_up_dof.xyz   * v.y +
        cam_fwd_fov.xyz  * v.z
    );

    float dist = z / max(v.z, 0.15);
    float mu = saturate(dot(ray, safe_normalize(sun_dir_day.xyz)));
    float mu2 = mu * mu;
    float forward = mu2 * mu2 * mu2;
    float valley = exp2(-7.5 * abs(ray.y + 0.045));

    float mid_air = smoothstep(7.5, 32.0, dist);
    float far_air = smoothstep(34.0, 108.0, dist);
    float grounding = smoothstep(6.0, 18.0, z);

    float3 jade = lerp(float3(0.32, 0.60, 0.62), float3(0.40, 0.54, 0.53), tw.y);
    float3 gold = lerp(float3(0.99, 0.81, 0.58), float3(1.10, 0.64, 0.32), tw.y);

    float3 air = lerp(jade, gold, saturate(0.14 + 0.34 * far_air + 0.46 * forward));
    air = lerp(air, sky_horizon.rgb, 0.34 * far_air);
    air += float3(1.00, 0.68, 0.34) * (clear * forward * valley * mid_air * (0.055 + 0.095 * twilight));

    float optical = (mid_air * (0.052 + 0.072 * valley)
                  + far_air * 0.165
                  + tw.x * valley * mid_air * 0.095);

    float trans = exp2(-optical * strength * grounding);
    float3 result = lerp(air, color, trans);

    // Subtle cool plum-indigo valley shadow opposition during golden hour
    float golden = tw.y * (1.0 - smoothstep(0.08, 0.58, rain));
    if (golden > 0.002 && style_mode < 0.5) {
        float shade = 1.0 - smoothstep(0.12, 0.48, luma(color));
        result *= lerp(float3(1.0, 1.0, 1.0), float3(0.965, 0.952, 1.052), shade * golden * mid_air * grounding);
    }

    // Gently rolling turquoise-gold dawn mist silk for Northern Pass (protects lanterns & vermilion banners)
    float dawn = tw.x * (1.0 - smoothstep(0.08, 0.62, rain));
    if (dawn > 0.002 && style_mode < 0.5) {
        float2 p_m = ray.xz * 3.8 + float2(time * 0.012, -time * 0.004);
        float n0 = value_noise(p_m);
        float n1 = value_noise(p_m * 2.31 + float2(7.4, time * 0.009));
        float ridge = -0.038 + (n0 - 0.5) * 0.065 + (n1 - 0.5) * 0.022;
        float dy = ray.y - ridge;
        float silk = exp2(-115.0 * dy * dy);
        float dmask = smoothstep(12.0, 48.0, dist);
        float density = dawn * silk * dmask * (0.085 + 0.100 * n0 + 0.045 * n1);

        float sunlight = mu2 * mu2;
        float3 mist = lerp(float3(0.315, 0.665, 0.680), float3(1.08, 0.805, 0.505), saturate(0.14 + 0.74 * sunlight));

        float hot = smoothstep(0.72, 1.45, luma(color));
        float red = smoothstep(0.12, 0.38, color.r - max(color.g, color.b));
        density *= (1.0 - 0.70 * hot) * (1.0 - 0.38 * red);
        result = lerp(mist, result, exp2(-density));
    }

    return result;
}

// =========================================================================
// LUMINOUS MORNING/MIDDAY MINERAL SKY & VOLUMETRIC-LIT SCROLL CLOUDS
// =========================================================================
float3 compute_sky_color(float2 uv, float style_mode, float time) {
    float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
    float3 ray = safe_normalize(
        cam_fwd_fov.xyz +
        cam_right_ap.xyz * (ndc.x * cam_right_ap.w * cam_fwd_fov.w) +
        cam_up_dof.xyz   * (ndc.y * cam_fwd_fov.w)
    );

    float3 sdir = safe_normalize(sun_dir_day.xyz);
    float mu = clamp(dot(ray, sdir), -1.0, 1.0);
    float night = saturate(sun_uv_vis.w);
    float rain = saturate(sky_zenith.a);
    float h = saturate(ray.y);

    float dusk_fac = smoothstep(0.30, 0.58, sun_dir_day.w) * (1.0 - night);
    float dawn_fac = (1.0 - smoothstep(0.0, 0.22, sun_dir_day.w)) * (1.0 - night);
    float sunset = max(dusk_fac, dawn_fac * 0.70);
    float clear_day = (1.0 - night) * (1.0 - smoothstep(0.12, 0.82, rain)) * (1.0 - smoothstep(0.28, 0.92, sunset));

    float h_grad = (style_mode >= 1.5) ? lerp(h, floor(h * 7.0 + 0.35) / 7.0, 0.56) : h;
    float3 zen = lerp(sky_zenith.rgb, float3(0.18, 0.48, 0.70), 0.24 * (1.0 - night) * (1.0 - sunset) * (1.0 - rain));
    float3 col = lerp(sky_horizon.rgb, zen, pow(max(h_grad, 1e-5), 0.56));

    // Rayleigh upper sky vibrancy + Henyey-Greenstein solar Mie horizon bloom
    float3 sun_tint = lerp(float3(1.00, 0.90, 0.68), float3(1.00, 0.56, 0.24), sunset);
    float3 light_col = lerp(sun_tint, float3(0.46, 0.64, 0.94), night);
    float rayleigh = 0.75 * (1.0 + mu * mu);
    float mie_hg = 0.3276 * pow(max(1.6724 - 1.64 * mu, 0.0324), -1.5);
    float mie_h1 = saturate(mu * 0.5 + 0.5);
    float mie_h2 = mie_h1 * mie_h1;
    float mie_horiz = (mie_h2 * mie_h2) * exp(-max(ray.y, 0.0) * 4.2);

    col += float3(0.028, 0.062, 0.105) * rayleigh * pow(max(h, 1e-5), 0.65) * (1.0 - night) * (1.0 - 0.7 * rain);
    col += light_col * (min(mie_hg * 0.013, 0.52) + mie_horiz * lerp(0.32, 0.14, night)) * (1.0 - 0.78 * rain);

    // Clear morning/afternoon Song-Dynasty mineral sky lift (preserves dusk, dawn, night & rain!)
    if (clear_day > 0.002) {
        float3 ivory   = float3(1.090, 0.942, 0.735);
        float3 silk    = float3(0.745, 0.912, 0.938);
        float3 azure   = float3(0.200, 0.645, 0.870);
        float3 mineral = float3(0.068, 0.400, 0.700);

        float3 painted = lerp(ivory, silk, smoothstep(0.0, 0.215, h_grad));
        painted = lerp(painted, azure, smoothstep(0.105, 0.595, h_grad));
        painted = lerp(painted, mineral, smoothstep(0.48, 1.0, h_grad));

        float solar = saturate(mu);
        float haze = exp2(-h * 8.4);
        float aureole = pow(max(solar, 1e-5), 10.0) * 0.145 + pow(max(solar, 1e-5), 56.0) * 0.175;
        painted += float3(1.00, 0.835, 0.54) * haze * (0.052 + 0.115 * solar * solar);
        painted += sun_tint * aureole;

        col = lerp(col, painted, clear_day * 0.78);
    }

    // Celestial disc, multi-layer lunar corona & varied starfield BEFORE clouds
    float night_cel = smoothstep(0.42, 0.68, night);
    float day_cel   = 1.0 - smoothstep(0.32, 0.58, night);
    if (night_cel > 0.002) {
        float wet = smoothstep(0.04, 0.94, rain);
        float clear_n = 1.0 - wet;
        if (ray.y > 0.10) {
            float2 star_p = (ray.xz / (ray.y + 0.34)) * 115.0;
            float2 star_grid = floor(star_p);
            float sh = hash21(star_grid);
            if (sh > 0.986) {
                float mag = hash21(star_grid + 31.73);
                float star_r = lerp(0.135, 0.255, mag);
                float pin = 1.0 - smoothstep(0.025, star_r, length(frac(star_p) - 0.5));
                float tw = 0.82 + 0.18 * sin(time * (1.1 + mag) + hash21(star_grid + 17.3) * 6.283185);
                float moon_fade = 1.0 - 0.92 * smoothstep(0.985, 0.999, mu);
                float3 stellar = lerp(float3(0.72, 0.85, 1.00), float3(1.00, 0.95, 0.84), mag);
                col += stellar * tw * pin * smoothstep(0.10, 0.36, ray.y) * moon_fade * lerp(0.50, 1.18, mag) * clear_n * clear_n * night_cel;
            }
        }
        if (mu > 0.88) {
            float3 ref_axis = (abs(sdir.y) > 0.995) ? float3(1.0, 0.0, 0.0) : float3(0.0, 1.0, 0.0);
            float3 m_right = safe_normalize(cross(ref_axis, sdir));
            float3 m_up = cross(sdir, m_right);
            float2 m_off = float2(dot(ray, m_right), dot(ray, m_up));
            float r_main = length(m_off);
            float r_cut  = length(m_off - float2(0.016, 0.008));
            float aa_m   = lerp(0.0015, 0.0032, wet);
            float moon_body = (1.0 - smoothstep(0.0325 - aa_m, 0.0325 + aa_m, r_main))
                            * smoothstep(0.0305 - aa_m, 0.0305 + aa_m, r_cut);
            float edge = max(r_main - 0.0325, 0.0);
            float halo = (exp2(-90.0 * edge) * 0.11 + exp2(-22.0 * edge) * 0.115 + exp2(-11.0 * edge) * 0.065)
                       * smoothstep(0.88, 0.97, mu);
            col += float3(0.56, 0.74, 1.00) * halo * (1.0 - 0.76 * wet) * night_cel;
            col = lerp(col, float3(1.05, 1.04, 0.96), moon_body * (1.0 - 0.72 * wet) * night_cel);
        }
    }
    if (day_cel > 0.002) {
        float sun_disc = smoothstep(0.9986, 0.9993, mu);
        float sun_corona = exp(-max(1.0 - mu, 0.0) * 145.0) * 0.54 + pow(max(saturate(mu), 1e-5), 18.0) * 0.30;
        col += sun_tint * sun_corona * (1.0 - 0.80 * rain) * day_cel;
        col = lerp(col, float3(1.00, 0.98, 0.90), sun_disc * 0.94 * (1.0 - 0.85 * rain) * day_cel);
    }

    // Two-layer silk-scroll & volumetric-lit sunlit billowing cumulus clouds
    if (ray.y > 0.015) {
        float2 sky_p = ray.xz / (ray.y + 0.21);
        float horiz_fade = smoothstep(0.015, 0.20, ray.y) * (1.0 - smoothstep(0.62, 0.95, ray.y));

        // High gossamer silk cirrus veil
        float2 uv_veil = sky_p * float2(0.42, 0.88) + float2(time * 0.008, time * 0.003);
        float veil = smoothstep(0.46, 0.76, fbm_clouds(uv_veil));

        // Domain-warped cumulus scroll billows with two-probe volumetric sun relief
        float2 uv_billow = sky_p * float2(0.84, 1.42) + float2(time * 0.015, -time * 0.004) + veil * 0.26;
        float curl = value_noise(uv_billow * 2.3 + 8.7);
        uv_billow += clear_day * float2((curl - 0.5) * 0.30, (veil - 0.5) * 0.14);

        float c_raw = fbm_clouds(uv_billow);
        float2 light_dir = sdir.xz * rsqrt(max(dot(sdir.xz, sdir.xz), 1e-5));
        float2 sun_step = light_dir * 0.18;
        float c_toward = fbm_clouds(uv_billow + sun_step);
        float c_far = value_noise(uv_billow + sun_step * 2.5);

        float cloud_edge = smoothstep(0.41 - 0.10 * rain + 0.032 * clear_day, 0.74 - 0.052 * clear_day, c_raw);
        float relief = (c_raw - c_toward) * 3.35;
        float c_lit = saturate(0.48 + relief + clear_day * (0.5 - c_far) * 0.34);

        if (style_mode >= 1.5) {
            // F3 Qing Woodblock: smooth 3-tier carved cloud impressions (zero jagged pixel steps!)
            float b0 = smoothstep(0.40, 0.45, c_raw);
            float b1 = smoothstep(0.52, 0.58, c_raw);
            float b2 = smoothstep(0.66, 0.73, c_raw);
            cloud_edge = b0 * 0.34 + b1 * 0.34 + b2 * 0.32;
            c_lit = saturate(lerp(c_lit, floor(c_lit * 3.0 + 0.35) / 2.0, 0.72));
        }

        float3 cloud_belly = lerp(lerp(float3(0.42, 0.57, 0.70), float3(0.50, 0.35, 0.42), sunset), float3(0.11, 0.16, 0.27), night);
        cloud_belly = lerp(cloud_belly, sky_zenith.rgb * 0.65 + sky_horizon.rgb * 0.35, 0.35);
        float3 cloud_crest = lerp(lerp(float3(1.04, 1.00, 0.91), float3(1.06, 0.78, 0.46), sunset), float3(0.42, 0.52, 0.70), night);
        float3 cloud_col = lerp(cloud_belly, cloud_crest, c_lit);

        // Sunlit silver-lining rim around wispy cloud edges facing the sun
        float rim_edge = 4.0 * cloud_edge * (1.0 - cloud_edge);
        float sun_face = smoothstep(-0.035, 0.135, c_raw - c_toward);
        float mu_pos = saturate(mu);
        float mu_p2 = mu_pos * mu_pos;
        float mu_p4 = mu_p2 * mu_p2;
        float silver = (mu_p4 * mu_p4) * rim_edge * smoothstep(-0.02, 0.14, c_raw - c_toward + 0.04);
        cloud_col += sun_tint * silver * 1.22 * (1.0 - night) * (1.0 - 0.75 * rain);

        // Localized moonlit silver edge glow on drifting night clouds near the crescent moon
        if (night > 0.5 && mu > 0.88) {
            float lunar_sc = exp2(-110.0 * max(1.0 - mu, 0.0)) * rim_edge * (0.32 + 0.68 * sun_face) * (1.0 - 0.80 * smoothstep(0.04, 0.94, rain));
            cloud_col += float3(0.22, 0.31, 0.45) * lunar_sc;
        }

        // Volumetric jade-cerulean undersides & luminous golden-ivory crests in clear daylight
        if (clear_day > 0.002) {
            float3 jade_shadow = float3(0.355, 0.545, 0.700);
            float3 pearl_body  = float3(0.935, 0.975, 0.990);
            float3 gold_crest  = float3(1.220, 1.110, 0.870);
            float lit_s = saturate(c_lit + 0.095 * sun_face);
            float3 sculpted = lerp(jade_shadow, pearl_body, smoothstep(0.035, 0.70, lit_s));
            sculpted = lerp(sculpted, gold_crest, smoothstep(0.56, 0.985, lit_s));
            float broad_sun = mu_p2 * mu_pos;
            sculpted += float3(1.00, 0.885, 0.650) * (rim_edge * sun_face * (0.12 + 0.13 * broad_sun) + 0.46 * silver);
            float distant = 1.0 - smoothstep(0.055, 0.32, h);
            sculpted = lerp(sculpted, col, distant * 0.20);
            cloud_col = lerp(cloud_col, sculpted, clear_day * 0.88);
        }

        // Selective coral-amber & pearl crest lift across golden hour and afternoon
        float crest_clear = (1.0 - night) * (1.0 - smoothstep(0.10, 0.76, rain));
        float crest_mask = smoothstep(0.48, 0.94, c_lit);
        float solar_wrap = 0.38 + 0.62 * saturate(mu);
        float crest_style = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.28 : 0.48);
        float3 crest_light = lerp(float3(0.084, 0.079, 0.064), float3(0.145, 0.084, 0.036), sunset);
        cloud_col += crest_light * (crest_mask * solar_wrap * crest_clear * crest_style);

        float3 veil_col = lerp(cloud_crest, sky_horizon.rgb * 1.06, 0.35);
        col = lerp(col, veil_col, veil * horiz_fade * (0.20 - 0.10 * night));

        float c_alpha = ((style_mode >= 1.5) ? 0.78 : lerp(0.70, 0.88, clear_day)) * (1.0 - 0.32 * night);
        col = lerp(col, cloud_col, cloud_edge * horiz_fade * c_alpha);
    }

    if (style_mode >= 0.5 && style_mode < 1.5) {
        float l = luma(col);
        col = lerp(float3(0.075, 0.095, 0.125), float3(0.95, 0.92, 0.84), smoothstep(0.035, 0.95, l));
    }
    return col;
}

// =========================================================================
// WIND-DRIVEN TAPERED SILKY RAINDROP LAYER (STRICTLY GATED ON weather_rain > 0.04)
// =========================================================================
float eval_rain_layer(
    float2 p, float t, float slope, float speed,
    float2 cell_size, float half_w, float streak_len, float density, float seed)
{
    p.x -= p.y * slope;
    p.y -= t * speed;
    p += float2(seed * 37.13, seed * 91.71);

    float2 grid = p / max(cell_size, float2(1e-4, 1e-4));
    float2 id = floor(grid);
    id.y = id.y - 1024.0f * floor(id.y / 1024.0f);
    float2 loc = frac(grid);

    float h0 = hash21(id + seed);
    float h1 = hash21(id + float2(13.71, 83.19));
    float h2 = hash21(id + float2(57.31, 29.83));

    float active = 1.0 - smoothstep(density, density + 0.035, h0);
    float cx = lerp(0.14, 0.86, h1);
    float cy = lerp(0.32, 0.68, h2);

    float2 q = (loc - float2(cx, cy)) * cell_size;
    float len = streak_len * lerp(0.68, 1.22, h1);
    float along = q.y / max(len, 0.001) + 0.5;
    float tail = smoothstep(0.0, 0.74, along);
    float head = 1.0 - smoothstep(0.78, 1.0, along);
    float w = half_w * lerp(0.45, 1.0, tail);

    // Pixel-integrated silk droplet coverage + concentrated leading-head glint
    float dx = abs(q.x);
    float coverage = saturate(min(dx + 0.5, w) - max(dx - 0.5, -w));
    float glint_d = along - 0.80;
    float glint = exp2(-96.0 * glint_d * glint_d);
    float filament = 0.36 + 0.38 * tail + 0.26 * glint;

    return active * coverage * tail * head * filament * lerp(0.58, 1.0, h2);
}

// =========================================================================
// C1-CONTINUOUS QING MINERAL FILMIC TONEMAPPER + SOFT GAMUT BOUNDARY
// =========================================================================
float ss_film_curve(float x) {
    x = max(x, 0.0);
    // Deep ink toe, clean middle gray, luminous upper mids
    float toe = 0.003 + x * (0.82 + 0.30 * x / (x + 0.12));
    // Exact C1-matched value & slope at x = 0.60
    float t = max(x - 0.60, 0.0);
    float shoulder = 0.645 + 0.355 * t / (t + 0.31934);
    return (x < 0.60) ? toe : shoulder;
}

float3 ss_chroma(float3 c) {
    return c - luma(c).xxx;
}

float3 ss_mineral_gamut(float L, float3 C) {
    float hi = max(C.r, max(C.g, C.b));
    float lo = max(-C.r, max(-C.g, -C.b));
    float pressure = max(hi / max(1.0 - L, 1e-5), lo / max(L, 1e-5));
    float knee = 0.84;
    float excess = max(pressure - knee, 0.0);
    float mapped = knee + excess * (1.0 - knee) / max(1.0 - knee + excess, 1e-5);
    float scale = min(1.0, mapped / max(pressure, 1e-5));
    return saturate(L.xxx + C * scale);
}

float3 ss_filmic_grade(float3 rgb, float style_mode) {
    float3 c = max(rgb, 0.0);
    float night = saturate(sun_uv_vis.w);
    float rain  = saturate(sky_zenith.a);
    float daylight = 1.0 - night;
    float golden = daylight * (1.0 - smoothstep(0.08, 0.42, abs(sun_dir_day.y))) * (1.0 - 0.78 * rain);

    float mineral = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.0 : 0.42);
    float clear_light = daylight * (1.0 - 0.72 * rain);
    c *= (1.0 + 0.036 * clear_light * mineral);
    c *= lerp(float3(1.0, 1.0, 1.0), float3(1.042, 1.012, 0.968), golden * mineral);

    float Y = luma(c);
    float L = ss_film_curve(Y);

    // Hue-preserving chroma projection through HDR shoulder
    float3 chroma = (c - Y.xxx) * (L / max(Y, 0.003));

    float shadow = 1.0 - smoothstep(0.045, 0.36, L);
    float light  = smoothstep(0.46, 0.88, L);
    float mid    = 4.0 * L * (1.0 - L);

    // Restrain any residual neon-green dominance into Song malachite
    float green_excess = (c.g - max(c.r, c.b)) / max(Y, 0.04);
    float green_m = smoothstep(0.08, 0.44, green_excess) * smoothstep(0.025, 0.16, L) * mineral;
    chroma *= (1.0 - 0.14 * green_m);
    chroma += ss_chroma(float3(0.018, -0.010, 0.032)) * (green_m * L);

    // Selective pigment saturation (lifts muted mineral pigments while protecting already vivid lanterns/maples)
    float peak_c = max(abs(chroma.r), max(abs(chroma.g), abs(chroma.b)));
    float richness = peak_c / max(L, 0.055);
    float pigment = smoothstep(0.025, 0.16, richness) * (1.0 - smoothstep(0.42, 0.88, richness));
    float sat = 1.0 + mineral * (mid * (0.024 + 0.068 * pigment) - 0.068 * shadow);
    sat *= (1.0 - 0.08 * mineral * smoothstep(0.68, 1.12, richness));
    sat *= (1.0 - 0.21 * smoothstep(0.75, 0.99, L));
    chroma *= sat;

    // Subtle mineral split-tone: indigo ink shadows / warm ivory-ochre sunlit highlights
    float3 ink_tone  = ss_chroma(float3(-0.042, 0.008, 0.070));
    float3 gold_tone = ss_chroma(float3( 0.062, 0.018, -0.054));
    chroma += mineral * (ink_tone * shadow * L + gold_tone * light * (1.0 - L));

    // Hue-preserving soft gamut boundary prevents harsh RGB clipping on lanterns & sunset clouds
    float3 film = ss_mineral_gamut(L, chroma);

    // Localized night-rain detail guard: keep wet cobblestone mortar readable & lantern cores unclipped
    float wet_night_g = smoothstep(0.50, 0.95, night) * smoothstep(0.08, 0.65, rain) * ((style_mode < 0.5) ? 1.0 : 0.0);
    if (wet_night_g > 0.001) {
        float fy = luma(film);
        float3 fc = film - fy.xxx;
        float toe_lift = smoothstep(0.003, 0.024, fy) * (1.0 - smoothstep(0.045, 0.155, fy));
        float fL = max(fy + 0.006 * toe_lift, 0.003);
        float ft = max(fL - 0.90, 0.0);
        fL = min(fL, 0.90) + 0.09 * ft / (0.09 + ft);
        film = lerp(film, ss_mineral_gamut(fL, fc), wet_night_g);
    }

    float strength = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.42 : 0.58);
    return saturate(lerp(c, film, strength));
}

// =========================================================================
// MAIN POST-PROCESS PIXEL SHADER
// =========================================================================
float4 PSMain(VSOutput input) : SV_Target {
    float2 uv = input.uv;
    float2 texel = params0.xy;
    float style_mode = params0.z;
    float time = params0.w;
    float3 fog_col = params1.rgb;
    float night_glow = saturate(params1.a);
    float weather_rain = saturate(sky_zenith.a);

    // Pass 1B.5 sky-only mode (cam_up_dof.w < -0.5): paint procedural sky into scene_color_tex
    // BEFORE translucent water, steam, smoke & valley mist so sky never erases them!
    if (cam_up_dof.w < -0.5f) {
        uint dw, dh;
        depth_tex.GetDimensions(dw, dh);
        int2 d_dims = int2(dw, dh);
        int2 d_px = clamp(int2(input.sv_pos.xy), int2(0, 0), d_dims - 1);
        float raw_d = depth_tex.Load(int3(d_px, 0)).r;
        if (raw_d < 1.0f) {
            discard;
        }
        return float4(compute_sky_color(uv, style_mode, time), 0.0f);
    }

    uint sw, sh;
    scene_tex.GetDimensions(sw, sh);
    int2 dims = int2(sw, sh);
    int2 px = clamp(int2(input.sv_pos.xy), int2(0, 0), dims - 1);

    float res_scale = clamp((1.0 / max(texel.y, 1e-5)) / 720.0, 0.85, 2.0);
    float2 step_uv = texel * res_scale;

    float4 scene_rgba = scene_tex.SampleLevel(scene_samp, uv, 0);
    float raw_depth = depth_tex.Load(int3(px, 0)).r;
    float d_c = linearize_depth(raw_depth);

    float is_sky = step(1.0f, raw_depth);
    float3 scene_col = scene_rgba.rgb;

    float dither = ign(input.sv_pos.xy);
    float j_ang = dither * 6.28318530718;
    float j_sin, j_cos;
    sincos(j_ang, j_sin, j_cos);
    float2x2 j_rot = float2x2(j_cos, -j_sin, j_sin, j_cos);

    // ---------------------------------------------------------------------
    // 1. Clean 1st-Person Tea Counter Vogel-Disk DoF Bokeh (Zero Foreground Bleed!)
    // ---------------------------------------------------------------------
    float dof_amt = saturate(cam_up_dof.w);
    float bg_coc = brew_coc(d_c) * dof_amt;
    [branch]
    if (bg_coc > 0.015 && is_sky < 0.5) {
        float max_rad = (style_mode < 0.5) ? 6.8 : ((style_mode < 1.5) ? 4.4 : 3.8);
        float2 rad = step_uv * (max_rad * bg_coc);
        float3 acc = scene_col;
        float wsum = 1.0;

        float2 dir = float2(j_cos, j_sin);
        const float2 golden = float2(-0.7373688781, 0.6754902943);

        [unroll]
        for (int i = 0; i < 16; ++i) {
            float tap_r = sqrt((float(i) + 0.5) * 0.0625);
            float2 suv = uv + dir * (tap_r * rad);
            dir = float2(dir.x * golden.x - dir.y * golden.y,
                         dir.x * golden.y + dir.y * golden.x);

            if (any(suv < 0.0) || any(suv >= 1.0)) continue;
            int2 sp = clamp(int2(suv * float2(dims)), int2(0, 0), dims - 1);
            float raw_s = depth_tex.Load(int3(sp, 0)).r;
            if (raw_s >= 1.0f) continue;

            float sz = linearize_depth(raw_s);
            if (sz <= 3.6) continue;

            float tap_coc = brew_coc(sz) * dof_amt;
            float depth_w = smoothstep(0.70, 0.96, sz / max(d_c, 0.12));
            float foot_w  = 1.0 - smoothstep(tap_coc * 0.80, tap_coc + 0.03, tap_r * bg_coc);
            float w = depth_w * foot_w;
            if (w < 0.002) continue;

            float4 sc = scene_tex.Load(int3(sp, 0));
            float hot = saturate(sc.a) * smoothstep(0.32, 0.88, luma(sc.rgb));
            float3 bokeh_tint = (style_mode < 0.5) ? float3(1.12, 0.95, 0.74) : float3(1.0, 1.0, 1.0);
            float3 tap_col = sc.rgb * lerp(float3(1.0, 1.0, 1.0), bokeh_tint, hot);
            w *= (1.0 + hot * 2.4);
            acc += tap_col * w;
            wsum += w;
        }
        scene_col = lerp(scene_col, acc / wsum, smoothstep(0.015, 0.14, bg_coc));
    }

    // ---------------------------------------------------------------------
    // 2. Ultra-Clean Anti-Aliased Calligraphic Ink Outlines + 12-Tap SSAO
    // ---------------------------------------------------------------------
    // Distance-adaptive subpixel filter radius eliminates diagonal aliasing & thick far lines
    float ink_width = lerp(1.04, 0.72, smoothstep(4.0, 26.0, d_c));
    float2 ink_step = step_uv * ink_width;

    float d_tl = sample_lin_depth(saturate(uv + float2(-ink_step.x, -ink_step.y)));
    float d_tc = sample_lin_depth(saturate(uv + float2( 0.0,        -ink_step.y)));
    float d_tr = sample_lin_depth(saturate(uv + float2( ink_step.x, -ink_step.y)));
    float d_ml = sample_lin_depth(saturate(uv + float2(-ink_step.x,  0.0)));
    float d_mr = sample_lin_depth(saturate(uv + float2( ink_step.x,  0.0)));
    float d_bl = sample_lin_depth(saturate(uv + float2(-ink_step.x,  ink_step.y)));
    float d_bc = sample_lin_depth(saturate(uv + float2( 0.0,         ink_step.y)));
    float d_br = sample_lin_depth(saturate(uv + float2( ink_step.x,  ink_step.y)));

    // Inverse-depth curvature gate eliminates false ink on flat grazing roads
    float inv_dc = 1.0 / max(d_c, 0.5);
    float lap_x  = abs(1.0 / max(d_ml, 0.5) + 1.0 / max(d_mr, 0.5) - 2.0 * inv_dc);
    float lap_y  = abs(1.0 / max(d_tc, 0.5) + 1.0 / max(d_bc, 0.5) - 2.0 * inv_dc);
    float lap_d1 = abs(1.0 / max(d_tl, 0.5) + 1.0 / max(d_br, 0.5) - 2.0 * inv_dc);
    float lap_d2 = abs(1.0 / max(d_tr, 0.5) + 1.0 / max(d_bl, 0.5) - 2.0 * inv_dc);
    float inv_lap = max(max(lap_x, lap_y), max(lap_d1, lap_d2)) * max(d_c, 0.5);
    float geom_gate = smoothstep(0.016, 0.052, inv_lap);

    // Weighted 8-neighbor foreground-owned silhouette detector (smooth anti-aliased contours!)
    float sil_w =
        0.16666667 * (smoothstep(0.016, 0.072, (d_tc - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_bc - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_ml - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_mr - d_c) * inv_dc)) +
        0.08333333 * (smoothstep(0.016, 0.072, (d_tl - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_tr - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_bl - d_c) * inv_dc) +
                      smoothstep(0.016, 0.072, (d_br - d_c) * inv_dc));

    float near_d = min(min(d_ml, d_mr), min(d_tc, d_bc));
    float far_d  = max(max(d_ml, d_mr), max(d_tc, d_bc));
    float outward = max(far_d - d_c, 0.0) * inv_dc;
    float inward  = max(d_c - near_d, 0.0) * inv_dc;
    float fg_guard = 1.0 - smoothstep(0.042, 0.19, inward);

    // Point-loaded normal & eligibility tag (0.0=water/steam, 0.06=foliage, 0.22=terrain, 0.45=rock, 0.78=arch, 1.0=hero)
    float4 nc  = normal_tex.Load(int3(px, 0));
    float3 n_c = nc.rgb * 2.0 - 1.0;
    float3 n_l = normal_tex.SampleLevel(normal_samp, saturate(uv + float2(-ink_step.x, 0.0)), 0).rgb * 2.0 - 1.0;
    float3 n_r = normal_tex.SampleLevel(normal_samp, saturate(uv + float2( ink_step.x, 0.0)), 0).rgb * 2.0 - 1.0;
    float3 n_t = normal_tex.SampleLevel(normal_samp, saturate(uv + float2(0.0, -ink_step.y)), 0).rgb * 2.0 - 1.0;
    float3 n_b = normal_tex.SampleLevel(normal_samp, saturate(uv + float2(0.0,  ink_step.y)), 0).rgb * 2.0 - 1.0;
    float nrm_diff = max(max(length(n_c - n_l), length(n_c - n_r)), max(length(n_c - n_t), length(n_c - n_b)));

    // Strictly suppress outlines on foliage (0.06), water/steam (0.0), and flat terrain
    float ink_elig = smoothstep(0.16, 0.42, nc.a);
    float hero_w   = smoothstep(0.86, 0.96, nc.a);
    float rock_w   = smoothstep(0.32, 0.44, nc.a) * (1.0 - smoothstep(0.56, 0.70, nc.a));

    // Static paper-anchored dry-brush pressure for natural variable-weight calligraphy
    float2 paper_px = input.sv_pos.xy / res_scale;
    float brush_wash  = value_noise(paper_px * 0.028);
    float brush_fiber = value_noise(paper_px * float2(0.105, 0.044) + float2(7.3, 19.4));
    float pressure    = saturate(0.72 * brush_wash + 0.28 * brush_fiber);
    float taper       = lerp(1.18, 0.84, pressure);

    float3 ink_col;
    float ink_strength;
    float sil_lo;
    float sil_hi;
    float fade_start;
    float fade_end;
    float bloom_strength;
    float vig_strength;
    float vig_inner;
    float vig_outer;
    float grain_amt;

    if (style_mode < 0.5) {
        // F1 Flagship: Living Shan-Shui — refined warm-indigo calligraphic ink accents
        ink_col        = lerp(float3(0.095, 0.125, 0.160), float3(0.160, 0.132, 0.105), saturate(sun_dir_day.y * 0.65 + 0.18));
        ink_strength   = 0.34;
        sil_lo         = 0.055;
        sil_hi         = 0.46;
        fade_start     = 9.0;
        fade_end       = 44.0;
        bloom_strength = 0.56;
        vig_strength   = 0.17;
        vig_inner      = 0.46;
        vig_outer      = 0.90;
        grain_amt      = 0.0095;
    } else if (style_mode < 1.5) {
        // F2: Selective-Color Sumi-e
        ink_col        = float3(0.055, 0.068, 0.078);
        ink_strength   = 0.76;
        sil_lo         = 0.038;
        sil_hi         = 0.36;
        fade_start     = 10.0;
        fade_end       = 62.0;
        bloom_strength = 0.62;
        vig_strength   = 0.30;
        vig_inner      = 0.40;
        vig_outer      = 0.86;
        grain_amt      = 0.020;
    } else {
        // F3: Qing Woodblock (warm sepia key-block day -> Prussian blue-black ink at night)
        ink_col        = lerp(float3(0.062, 0.050, 0.042), float3(0.020, 0.030, 0.052), saturate(sun_uv_vis.w));
        ink_strength   = 0.82;
        sil_lo         = 0.042;
        sil_hi         = 0.34;
        fade_start     = 12.0;
        fade_end       = 64.0;
        bloom_strength = 0.46;
        vig_strength   = 0.32;
        vig_inner      = 0.39;
        vig_outer      = 0.83;
        grain_amt      = 0.019;
    }

    float sil_edge = smoothstep(sil_lo * taper, sil_hi * taper, sil_w) * geom_gate * fg_guard;
    float fold = smoothstep(0.54, 1.04, nrm_diff);
    float crease = fold * (1.0 - smoothstep(0.04, 0.15, max(outward, inward)));
    float nrm_fade = 1.0 - smoothstep(4.0, 21.0, d_c);
    crease *= lerp(0.24, 0.42, hero_w) * nrm_fade;

    float dry = lerp(0.64, 1.0, pressure) * lerp(1.0, smoothstep(0.24, 0.60, pressure), rock_w);
    float dist_fade = 1.0 - smoothstep(fade_start, fade_end, d_c);
    float ink_fade = dist_fade * sqrt(max(dist_fade, 0.0)) * (1.0 - bg_coc * 0.72);
    float sky_mask = 1.0 - is_sky;
    float ink_mask = saturate(max(sil_edge, crease) * ink_elig * ink_fade * sky_mask * ink_strength * dry);

    // 2B. 12-Tap Golden-Angle View-Space SSAO (suppressed cleanly on sky, foliage, water & emissives)
    float ssao_elig = smoothstep(0.12, 0.20, nc.a);
    [branch]
    if (is_sky < 0.5 && d_c < 44.0 && ssao_elig > 0.01 && dot(n_c, n_c) > 0.25) {
        float ao = eval_mineral_ssao(uv, d_c, n_c, j_rot, texel, dims);
        ao *= ssao_elig;
        ao *= (1.0 - 0.45 * ink_mask);
        ao *= (1.0 - 0.88 * saturate(scene_rgba.a));
        ao *= (1.0 - 0.55 * bg_coc);

        // Style-aware contact shadow pigment (F1 mineral indigo-slate, F2 diluted sumi-ink, F3 carved sepia-indigo)
        float3 absorb = (style_mode < 0.5)
            ? float3(0.62, 0.50, 0.36)
            : ((style_mode < 1.5)
                ? float3(0.46, 0.46, 0.45)
                : float3(0.42, 0.50, 0.58));
        float ao_cap = (style_mode >= 0.5 && style_mode < 1.5) ? 0.38 : 0.44;
        scene_col *= saturate(1.0 - absorb * min(ao, ao_cap));
    }

    float3 shaded_ink_fog = fog_col;
    if (style_mode >= 0.5 && style_mode < 1.5) {
        float fl = luma(fog_col);
        shaded_ink_fog = lerp(float3(0.08, 0.10, 0.12), float3(0.94, 0.91, 0.83), smoothstep(0.04, 0.94, fl));
    }
    float3 shaded_ink = lerp(ink_col, shaded_ink_fog, (1.0 - dist_fade) * 0.65);
    float3 ink_target = (style_mode < 0.5) ? min(scene_col, shaded_ink + scene_col * 0.16) : min(scene_col, shaded_ink);
    float3 col = lerp(scene_col, ink_target, ink_mask);

    // ---------------------------------------------------------------------
    // 3. Layered Dawn / Midday / Golden Hour Valley Air & 28-Tap God-Rays
    // ---------------------------------------------------------------------
    if (is_sky < 0.5 && style_mode < 0.5) {
        col = ss_valley_air(col, uv, d_c, time, style_mode);
    }

    [branch]
    if (sun_uv_vis.z > 0.01 && sky_horizon.a > 0.01 && d_c > 0.65) {
        float2 to_sun = sun_uv_vis.xy - uv;
        float2 to_sun_ac = float2(to_sun.x * cam_right_ap.w, to_sun.y);
        float sun_dist = length(to_sun_ac);
        if (sun_dist < 1.65) {
            float ray_acc = 0.0;
            float w_sum = 0.0;
            [unroll]
            for (int r = 0; r < 28; ++r) {
                float frac_t = (float(r) + dither) / 28.0;
                float u_step = frac_t * (0.58 + 0.42 * frac_t);
                float2 ruv = uv + to_sun * (u_step * 0.88);
                float weight = exp2(-2.35 * u_step);
                float in_b = smoothstep(0.0, 0.02, ruv.x) * smoothstep(1.0, 0.98, ruv.x) *
                             smoothstep(0.0, 0.02, ruv.y) * smoothstep(1.0, 0.98, ruv.y);
                float rd = depth_tex.SampleLevel(depth_samp, saturate(ruv), 0).r;
                ray_acc += step(1.0f, rd) * weight * in_b;
                w_sum += weight;
            }
            float shaft = ray_acc / max(w_sum, 1e-4);
            shaft *= smoothstep(0.008, 0.17, shaft);

            float radial = pow(max(saturate(1.0 - sun_dist * 0.60), 1e-5), 1.68);
            float halo_boost = 1.0 + 0.48 * exp2(-2.5 * sun_dist * sun_dist);
            // Protect foreground brewing hands & faces while letting mid/far shafts stream richly
            float medium = (1.0 - exp2(-d_c * 0.12)) * lerp(0.28, 1.0, smoothstep(2.2, 11.5, d_c));
            float elev_fade = smoothstep(-0.02, 0.14, sun_dir_day.y);
            float dawn_warm = 1.0 - smoothstep(0.0, 0.22, sun_dir_day.w);
            float dusk_warm = smoothstep(0.30, 0.58, sun_dir_day.w);
            float golden_boost = 1.0 + 0.52 * max(dusk_warm, dawn_warm * 0.76);

            float3 shaft_col = lerp(float3(1.00, 0.91, 0.68), float3(1.06, 0.83, 0.48), dawn_warm);
            shaft_col = lerp(shaft_col, float3(1.16, 0.65, 0.29), dusk_warm);
            if (style_mode >= 0.5 && style_mode < 1.5) {
                shaft_col = float3(0.95, 0.91, 0.82);
            }

            float3 headroom = 1.0 - saturate(col);
            float3 ray_add = shaft_col * (shaft * radial * halo_boost * medium * elev_fade
                           * sun_uv_vis.z * sky_horizon.a * (1.0 - 0.72 * weather_rain) * 0.42 * golden_boost);
            col += ray_add * lerp(float3(0.42, 0.42, 0.42), headroom, 0.74);
        }
    }

    // ---------------------------------------------------------------------
    // 4. Velvety Multi-Pass HDR Kawase Bloom Composite + Night-Rain Scatter
    // ---------------------------------------------------------------------
    uint bw, bh;
    bloom_tex.GetDimensions(bw, bh);
    float2 b_inv = rcp(max(float2(bw, bh), float2(1.0, 1.0)));
    float2 b_off = b_inv * 0.75;
    float3 b_raw = (
        bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2(-b_off.x, -b_off.y)), 0).rgb +
        bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2( b_off.x, -b_off.y)), 0).rgb +
        bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2(-b_off.x,  b_off.y)), 0).rgb +
        bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2( b_off.x,  b_off.y)), 0).rgb
    ) * 0.25;
    b_raw = max(b_raw, 0.0);

    // Enriched velvety warm atmospheric rain-moisture scatter strictly during rainy nights
    float wet_night = saturate(sun_uv_vis.w) * smoothstep(0.06, 0.78, weather_rain);
    float3 b_scatter = float3(0.0, 0.0, 0.0);
    [branch]
    if (wet_night > 0.01) {
        float2 b_wide_off = b_inv * 2.35;
        float3 b_wide = (
            bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2(-b_wide_off.x, -b_wide_off.y)), 0).rgb +
            bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2( b_wide_off.x, -b_wide_off.y)), 0).rgb +
            bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2(-b_wide_off.x,  b_wide_off.y)), 0).rgb +
            bloom_tex.SampleLevel(bloom_samp, saturate(uv + float2( b_wide_off.x,  b_wide_off.y)), 0).rgb
        ) * 0.25;
        b_wide = max(b_wide, 0.0);
        float bw_y = luma(b_wide);
        // Select warm lantern/candlelit window radiance; reject cool moonlit blue roofs
        float amber_sel = smoothstep(0.14, 0.78, (b_wide.r - b_wide.b) / max(bw_y, 0.015));
        float shoulder = rcp(1.0 + 1.55 * bw_y);
        float3 warm_veil = lerp(b_wide, float3(1.00, 0.70, 0.34) * (bw_y / 0.73), 0.20);
        b_scatter = warm_veil * (wet_night * amber_sel * shoulder * 0.42);
    }

    float b_energy = luma(b_raw);
    float3 b_comp = b_raw / (1.0 + 0.28 * b_energy);

    // Warm champagne-gold inner glow -> soft amber-mist outer halo (richer at dusk/night)
    float3 halo_tint = lerp(float3(1.05, 0.97, 0.87), float3(1.14, 0.90, 0.70), night_glow);
    float tail_w = 1.0 - smoothstep(0.03, 0.36, b_energy);
    b_comp *= lerp(float3(1.0, 1.0, 1.0), halo_tint, 0.35 + 0.65 * tail_w);

    // Clean, restrained clear-day bloom; velvety cinema-grade night-rain lantern atmosphere
    float mist_scatter = 1.0 + 0.28 * weather_rain + 0.12 * saturate(0.85 - luma(fog_col));
    float bloom_gain = bloom_strength * lerp(0.27, 0.98, night_glow) * mist_scatter;
    float scene_lum = luma(max(col, 0.0));
    float bloom_headroom = rcp(1.0 + 0.36 * scene_lum * (1.0 - 0.58 * night_glow));

    float3 b_acc = (b_comp + b_scatter) * (bloom_gain * bloom_headroom);
    if (style_mode >= 0.5 && style_mode < 1.5) {
        // F2 Sumi-e: selectively warm gold/cinnabar lantern & tea halos over geometry; ZERO color tint on monochrome ink sky!
        float b_acc_y = luma(b_acc);
        float b_warm = smoothstep(0.14, 0.56, (b_raw.r - b_raw.b) / max(b_energy, 0.02));
        float b_red  = smoothstep(0.16, 0.58, (b_raw.r - b_raw.g) / max(b_raw.r, 0.02));
        float3 sumi_pigment = lerp(float3(1.00, 0.68, 0.24), float3(1.00, 0.28, 0.12), b_red) * (b_acc_y * 1.18);
        float3 geo_bloom = lerp(b_acc_y.xxx * 0.58, sumi_pigment, b_warm);
        float3 sky_bloom = b_acc_y.xxx * 0.40; // Strictly achromatic ink-silver over sky!
        b_acc = lerp(geo_bloom, sky_bloom, is_sky);
    } else if (style_mode >= 1.5) {
        // F3 Woodblock: restrained crisp lantern halos (slightly enriched in night-rain without washing lattice)
        b_acc *= lerp(0.68, 0.80, wet_night);
    }
    col += b_acc;

    // ---------------------------------------------------------------------
    // 5. Strictly Weather-Gated 3-Depth Translucent Rain Streaks (weather_rain > 0.04 ONLY!)
    // ---------------------------------------------------------------------
    [branch]
    if (weather_rain > 0.04) {
        float rain = smoothstep(0.04, 1.0, weather_rain);
        float2 rp = uv * float2(cam_right_ap.w, 1.0) * 720.0;
        float wind_slope = 0.17 + 0.042 * sin(time * 0.72) + 0.018 * sin(time * 1.58);

        float far_r  = eval_rain_layer(rp, time, wind_slope * 0.90, 245.0, float2(13.0, 42.0), 0.34, 11.0, 0.14 + rain * 0.36, 2.31);
        float mid_r  = eval_rain_layer(rp, time, wind_slope * 1.00, 385.0, float2(21.0, 62.0), 0.48, 18.0, 0.09 + rain * 0.30, 5.79);
        float near_r = eval_rain_layer(rp, time, wind_slope * 1.12, 560.0, float2(34.0, 86.0), 0.68, 26.0, 0.05 + rain * 0.24, 9.17);

        // Protect foreground hands & teaware during 1st-person brewing
        float far_vis  = smoothstep(4.5, 12.5, d_c);
        float mid_vis  = smoothstep(1.8, 5.2, d_c);
        float near_vis = smoothstep(0.55, 2.2, d_c) * (1.0 - dof_amt * 0.45);
        float streak = rain * (far_r * far_vis * 0.125 + mid_r * mid_vis * 0.195 + near_r * near_vis * 0.255);

        float3 base_rain = (style_mode >= 0.5 && style_mode < 1.5)
            ? float3(0.76, 0.75, 0.72)
            : lerp(float3(0.66, 0.78, 0.88), float3(0.40, 0.56, 0.78), night_glow);
        // Catch glowing amber light from the wide multi-pass lantern bloom pyramid!
        float amber_bloom = max(b_raw.r - 0.55 * b_raw.b - 0.15 * b_raw.g, 0.0);
        float lantern_catch = saturate(amber_bloom * 3.2 + luma(b_scatter) * 2.8);
        float3 rain_col = lerp(base_rain, float3(1.16, 0.76, 0.36), lantern_catch * ((style_mode >= 0.5 && style_mode < 1.5) ? 0.65 : 1.0));
        col += rain_col * streak * (0.58 + lantern_catch * 1.35);
    }

    // ---------------------------------------------------------------------
    // 6. C1-Continuous Qing Mineral Filmic Tonemapper + F3 Nocturnal Woodblock Polish
    // ---------------------------------------------------------------------
    float3 pre_grade_hdr = col;
    col = ss_filmic_grade(col, style_mode);

    if (style_mode >= 1.5) {
        // F3 Qing Woodblock Night & Mineral Plate Finish (preserves Prussian-indigo sky & warm lanterns!)
        float wb_night = saturate(sun_uv_vis.w);
        if (wb_night > 0.01) {
            float cy = luma(col);
            float cp = sqrt(max(cy, 0.0));
            float cq = floor(cp * 7.0 + 0.5) / 7.0;
            float plate = lerp(cp, cq, 0.44);

            float3 ink_n    = float3(0.012, 0.018, 0.036);
            float3 indigo_n = float3(0.028, 0.056, 0.124);
            float3 pruss_n  = float3(0.088, 0.165, 0.280);
            float3 n_plate  = lerp(ink_n, indigo_n, smoothstep(0.0, 0.32, plate));
            n_plate         = lerp(n_plate, pruss_n, smoothstep(0.32, 0.68, plate));

            float warm_n = smoothstep(0.03, 0.22, pre_grade_hdr.r - pre_grade_hdr.b) * smoothstep(0.06, 0.38, pre_grade_hdr.r);
            float sh_n = 1.0 - smoothstep(0.14, 0.44, cy);
            float3 carved = lerp(col, n_plate, sh_n * (1.0 - warm_n) * 0.48);
            carved = max(carved, ink_n);
            float3 lan_boost = col * float3(1.06, 0.99, 0.93);
            carved = lerp(carved, lerp(lan_boost, col, smoothstep(0.58, 0.92, cy)), warm_n * 0.72);
            col = lerp(col, saturate(carved), wb_night);
        }
    }

    // ---------------------------------------------------------------------
    // 7. Soft Scroll Vignette & Ultra-Subtle Static Warm Xuan-Paper Tooth
    // ---------------------------------------------------------------------
    float2 paper_p = input.sv_pos.xy * (720.0 * texel.y);
    float fiber = value_noise(paper_p * float2(0.18, 0.52)) - 0.5;
    float fine  = dither - 0.5;
    float paper = fiber * 0.66 + fine * 0.34;

    float day_fac = saturate(luma(fog_col) * 1.25 * (1.0 - night_glow * 0.55));
    float2 vig_uv = (uv - 0.5) * float2(1.05, 0.90);
    float edge_warp = (value_noise(uv * 6.5) - 0.5) * 0.04;
    float vig = smoothstep(vig_inner, vig_outer, length(vig_uv) + edge_warp);

    float3 vig_tint = (style_mode >= 0.5 && style_mode < 1.5)
        ? float3(0.045, 0.052, 0.062)
        : lerp(float3(0.04, 0.06, 0.10), float3(0.29, 0.22, 0.14), day_fac * 0.70);
    float vig_amt = saturate(vig * vig_strength * (1.0 + paper * 0.14));
    col = lerp(col, vig_tint, vig_amt);

    float y_mid = saturate(luma(col));
    float tooth_mask = 0.26 + 0.74 * (4.0 * y_mid * (1.0 - y_mid));
    float3 tooth_tint = (style_mode >= 0.5 && style_mode < 1.5)
        ? float3(1.00, 0.99, 0.95)
        : float3(1.03, 0.99, 0.92);
    col += paper * grain_amt * tooth_mask * tooth_tint;

    return float4(saturate(col), 1.0);
}
