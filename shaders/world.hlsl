// Pass 1: Living Shan-Shui 3D World Shader — Wave-2 AAA Craft & Atmosphere
// - Per-Pixel Analytical Terrain Splatting (wagon-rut wear, Sichuan mineral hillsides, tea terraces, cliffs)
// - Triplanar Tangent-Space Normal Mapping + Roughness + Cavity AO (mat_tex + mat_nrm D2_ARRAY)
// - Painted 512x512x4 Botanical Foliage Atlas + Normal/SSS/AO (fol_tex + fol_nrm D2_ARRAY)
// - Calibrated 4096x4096 16-Tap IGN-Rotated Vogel-Disk PCF Soft Shadows + Drifting Cloud Shadows
// - Capillary Waterline Wetness & Waterfall Splash Darkening + Sunlit Underwater Riverbed Caustics
// - Painterly Jade River Reflections (Sky + Silhouetted Mountains + 12 Dynamic Lantern Trails)
// - Smooth Physically-Inspired 12-Lantern Attenuation + Translucent Vertical Lantern Silk Glow
// - Warm Skin SSS, Silk Sheen, Oiled Walnut Timber & Gossamer Curl-Noise Translucent Steam/Mist
// - Layered Mineral Aerial Perspective + F1 Shan-Shui / F2 Sumi-e / F3 Qing Woodblock Modes
//
// Locked Wave-2 GPU ABI:
//   - world_vs.dxil: 0 samplers, 1 cbuffer (VertexUniforms, 224 bytes, b0 space1)
//   - world_ps.dxil: 5 samplers (t0/s0..t4/s4 space2), 1 cbuffer (FragmentUniforms, 512 bytes, b0 space3)

cbuffer VertexUniforms : register(b0, space1) {
    float4x4 view_proj;
    float4x4 model;
    float4x4 light_vp;
    float4   time_and_flags; // x = time, y = wind_strength, z = sway_mode (0..6), w = pass_mode (0..4)
    float4   color_override; // rgb = dynamic tint/liquor color, a = override blend
};

Texture2D      shadow_tex   : register(t0, space2); // 4096x4096 D32_FLOAT
SamplerState   shadow_samp  : register(s0, space2);
Texture2DArray mat_tex      : register(t1, space2); // 1024x1024x8 Albedo + Cavity AO
SamplerState   mat_samp     : register(s1, space2);
Texture2DArray mat_nrm      : register(t2, space2); // 1024x1024x8 NormalXY + Roughness + Height
SamplerState   mat_nrm_samp : register(s2, space2);
Texture2DArray fol_tex      : register(t3, space2); // 512x512x4 Painted Foliage RGBA
SamplerState   fol_samp     : register(s3, space2);
Texture2DArray fol_nrm      : register(t4, space2); // 512x512x4 Foliage NormalXY + SSS + AO
SamplerState   fol_nrm_samp : register(s4, space2);

// Exact 32 float4 = 512 bytes (locked ABI with renderer.odin)
cbuffer FragmentUniforms : register(b0, space3) {
    float4 camera_pos;      // xyz = cam pos, w = style_mode (0=Shan-Shui, 1=Sumi-e, 2=Woodblock)
    float4 sun_dir;         // xyz = normalized toward sun/moon, w = day_time (0..1)
    float4 sun_color;       // rgb = key light color, a = intensity
    float4 shadow_color;    // rgb = mineral shadow color, a = ambient strength
    float4 fog_color;       // rgb = valley mist color, a = fog density
    float4 fog_params;      // x = fog_start, y = fog_end, z = height_fog_base, w = height_fog_falloff
    float4 light_pos[12];   // xyz = world pos, w = radius (0 = off)
    float4 light_color[12]; // rgb = color, a = intensity
    float4 misc;            // x = time, y = rain_wetness (0..1), z = shadow_texel_size (1/4096), w = shadow_strength
    float4 wind_params;     // xy = wind dir, z = wind strength, w = weather_rain (0..1)
};

struct VSInput {
    float3 position : TEXCOORD0;
    float3 normal   : TEXCOORD1;
    float4 color    : TEXCOORD2;
    float2 uv       : TEXCOORD3;
};

struct VSOutput {
    float4 sv_pos        : SV_Position;
    float3 world_pos     : TEXCOORD0;
    float3 world_nrm     : TEXCOORD1;
    float4 color         : TEXCOORD2;
    float4 shadow_pos    : TEXCOORD3;
    float2 uv            : TEXCOORD4;
    float3 shadow_normal : TEXCOORD5;
    float3 local_pos     : TEXCOORD6;
    nointerpolation float3 flags : TEXCOORD7; // x = tea_mask, y = pass_mode, z = mist_opacity
};

struct PSOutput {
    float4 color  : SV_Target0; // rgb = HDR scene color, a = bloom mask (opaque) or alpha (translucent)
    float4 normal : SV_Target1; // rgb = encoded world normal (0..1), a = outline & SSAO eligibility weight
};

struct MatSample {
    float3 albedo;
    float  ao;
    float3 world_nrm;
    float  roughness;
    float  height;
};

float3 safe_normalize(float3 v) {
    return v * rsqrt(max(dot(v, v), 1e-6));
}

float2 safe_normalize2(float2 v) {
    return v * rsqrt(max(dot(v, v), 1e-6));
}

// =========================================================================
// VERTEX SHADER (All 7 Sway Modes Synchronized with shadow.hlsl)
// =========================================================================
VSOutput VSMain(VSInput input) {
    VSOutput o;
    float3 local_pos = input.position;
    float t         = time_and_flags.x;
    float wind_str  = time_and_flags.y;
    float sway_mode = time_and_flags.z;
    float pass_mode = time_and_flags.w;

    if (sway_mode >= 1.5 && sway_mode < 2.5) {
        // Curling stylized tea / kettle / chimney steam drift
        float h = (input.uv.y > 0.0001) ? saturate(input.uv.y) : saturate(local_pos.y);
        float amp = (wind_str > 0.001) ? wind_str : 1.0;
        float seed_s = model._m03 * 0.73 + model._m23 * 1.19;
        local_pos.x += (sin(t * 2.1 + h * 5.2 + seed_s) * 0.055 + h * 0.085 * amp) * h;
        local_pos.z += (cos(t * 1.8 + h * 4.4 + seed_s) * 0.048 + h * 0.045 * amp) * h;
    } else if (sway_mode >= 2.5 && sway_mode < 3.5) {
        // Gently floating dusk fireflies & embers
        float3 p0 = input.position * 0.4;
        float seed = dot(p0, float3(1.13, 0.77, 1.41)) + model._m03 * 0.53 + model._m23 * 0.71;
        float amp = (wind_str > 0.001) ? wind_str : 1.0;
        local_pos.x += sin(t * 0.95 + seed * 2.1) * 0.16 * amp;
        local_pos.y += sin(t * 0.72 + seed * 1.7) * 0.13 * amp + cos(t * 1.35 + seed * 0.9) * 0.04 * amp;
        local_pos.z += cos(t * 0.88 + seed * 1.9) * 0.16 * amp;
    } else if (sway_mode >= 3.5 && sway_mode < 4.5) {
        // Waterfall water curtain & mist spray shimmer (never bob static framing rock!)
        float v_mat = input.color.a;
        float v_is_mist  = max(step(0.15f, v_mat) * (1.0f - step(0.25f, v_mat)), step(2.5f, pass_mode) * (1.0f - step(3.5f, pass_mode)));
        float v_is_water = (v_is_mist < 0.5f) ? max(step(0.45f, v_mat) * (1.0f - step(0.58f, v_mat)), step(3.5f, pass_mode) * (1.0f - step(4.5f, pass_mode))) : 0.0f;
        float amp = (wind_str > 0.001) ? wind_str : 1.0;
        float wave = t * 4.2 + local_pos.y * 1.65 + local_pos.x * 0.85 + model._m03 * 0.37;
        float shimmer = sin(wave) * 0.5 + 0.5;
        if (v_is_water > 0.5 && input.normal.y < 0.9999) {
            local_pos.y -= (0.04 + 0.075 * shimmer) * amp;
            local_pos.x += sin(wave * 0.73 + local_pos.z * 1.1) * 0.032 * amp;
            local_pos.z += cos(wave * 0.91 + local_pos.x * 0.6) * 0.040 * amp;
        } else if (v_is_mist > 0.5) {
            local_pos.y += sin(t * 2.1 + local_pos.x * 1.3 + local_pos.z * 1.1) * 0.14 * amp;
            local_pos.x += cos(t * 1.3 + local_pos.y * 0.9) * 0.09 * amp;
            local_pos.z += sin(t * 1.5 + local_pos.y * 0.8) * 0.09 * amp;
        }
    } else if (sway_mode >= 4.5 && sway_mode < 5.5) {
        // Drifting golden osmanthus blossom petal fall:
        // Per-petal seed stored identically on all 4 quad vertices in input.uv.x (zero 8.5m spikes!).
        float amp = (wind_str > 0.001) ? wind_str : 1.0;
        float seed = input.uv.x;
        float fall_span = 8.5;
        float fall_phase = frac(t * (0.06 + frac(seed * 2.71) * 0.03) + seed);
        float swirl_a = t * (0.90 + frac(seed * 3.17) * 0.50) + seed * 6.28318;
        local_pos.y -= fall_phase * fall_span;
        local_pos.x += (sin(swirl_a) * 0.85 + sin(t * 0.32 + seed * 4.0) * 0.55) * amp;
        local_pos.z += (cos(swirl_a * 0.92) * 0.78 + cos(t * 0.27 + seed * 3.0) * 0.48) * amp;
        local_pos.y += sin(t * 2.6 + seed * 9.0) * 0.07 * amp;
    }

    float4 wp = mul(model, float4(local_pos, 1.0));

    if (sway_mode > 0.5 && sway_mode < 1.5) {
        // Tree & bamboo canopy gentle mountain breeze (100% locked to shadow.hlsl)
        float h = saturate(local_pos.y * 0.25);
        float amp = clamp(wind_str, 0.15, 2.2);
        float phase = dot(wp.xz, float2(0.42, 0.29)) + wp.y * 0.55;
        float gust = sin(t * 1.45 + phase) + 0.32 * sin(t * 2.55 + phase * 1.6);
        wp.x += gust * 0.065 * h * amp;
        wp.z += cos(t * 1.25 + phase * 0.9 + wp.x * 0.35) * 0.050 * h * amp;
        if (pass_mode > 1.5 && pass_mode < 2.5) {
            float tip_w = saturate(input.uv.y);
            tip_w *= tip_w;
            float fl = sin(t * 3.8 + dot(wp.xz, float2(2.3, 1.7)) + wp.y * 1.9);
            wp.xz += float2(0.036, 0.024) * fl * tip_w * amp;
            wp.y  += 0.018 * cos(t * 3.1 + phase * 2.0) * tip_w * amp;
        }
    } else if (sway_mode >= 5.5 && sway_mode < 6.5) {
        // Rolling Ghost-of-Tsushima travelling diagonal wind gust wave (pinned at uv.y = 0)
        float w = saturate(input.uv.y);
        w *= w;
        float amp = clamp(max(wind_str, 0.25), 0.15, 2.2);
        const float2 D = float2(0.82, 0.57);
        const float2 T = float2(-0.57, 0.82);
        float along = dot(wp.xz, D);
        float across = dot(wp.xz, T);
        float gust_phase = along * 0.44 - t * 2.15 + 0.85 * sin(across * 0.26 + t * 0.38);
        float gust = smoothstep(-0.25, 0.95, sin(gust_phase));
        float wave = sin(along * 1.15 - t * 3.10 + across * 0.35);
        float flutter = sin(dot(wp.xz, float2(3.7, 2.3)) - t * 6.4);
        float bend = w * amp * (0.045 + 0.145 * gust + 0.036 * wave + 0.014 * flutter);
        float side = w * amp * (0.024 * sin(across * 0.9 - t * 2.3) + 0.012 * flutter);
        wp.xz += D * bend + T * side;
        wp.y  -= abs(bend) * 0.28;
    }

    float3x3 m3 = (float3x3)model;
    float3 cof0 = cross(m3[1], m3[2]);
    float3 cof1 = cross(m3[2], m3[0]);
    float3 cof2 = cross(m3[0], m3[1]);
    float det = dot(m3[0], cof0);
    float3 wn_raw = (abs(det) > 1e-12f)
        ? (float3(dot(cof0, input.normal), dot(cof1, input.normal), dot(cof2, input.normal)) / det)
        : mul(m3, input.normal);
    float3 wn = safe_normalize(wn_raw);
    float light_scale = max(length(light_vp[0].xyz), 1e-6);
    float world_span = 2.0 / light_scale;

    o.world_pos     = wp.xyz;
    o.world_nrm     = wn;
    o.sv_pos        = mul(view_proj, wp);
    o.shadow_pos    = mul(light_vp, wp);
    o.shadow_normal = mul((float3x3)light_vp, wn * world_span);
    o.uv            = input.uv;
    o.local_pos     = local_pos;
    o.color         = float4(lerp(input.color.rgb, color_override.rgb, color_override.a), input.color.a);
    float tea_mask  = step(0.99, color_override.a) * step(0.82, input.color.a) * (1.0 - step(0.5, pass_mode));
    float is_valley_mist = step(0.15f, input.color.a) * (1.0f - step(0.25f, input.color.a)) * (1.0f - step(0.5f, pass_mode));
    float mist_opacity = (is_valley_mist > 0.5f && color_override.a > 0.001f) ? saturate(color_override.a) : 1.0f;
    o.flags         = float3(tea_mask, pass_mode, mist_opacity);
    return o;
}

// =========================================================================
// NOISE, INTERLEAVED GRADIENT NOISE, AND ANALYTIC LANDSCAPE HELPERS
// =========================================================================
float hash21(float2 p) {
    p = frac(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return frac(p.x * p.y);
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

float shadow_ign(float2 pixel) {
    return frac(52.9829189 * frac(dot(floor(pixel), float2(0.06711056, 0.00583715))));
}

float bayer4x4(float2 sp) {
    int2 p = int2(floor(max(sp, 0.0))) & 3;
    int idx = p.y * 4 + p.x;
    const float m[16] = {
         0.0/16.0,  8.0/16.0,  2.0/16.0, 10.0/16.0,
        12.0/16.0,  4.0/16.0, 14.0/16.0,  6.0/16.0,
         3.0/16.0, 11.0/16.0,  1.0/16.0,  9.0/16.0,
        15.0/16.0,  7.0/16.0, 13.0/16.0,  5.0/16.0
    };
    return m[clamp(idx, 0, 15)];
}

float road_center_x(float z) {
    return sin(z * 0.068) * 5.2 + cos(z * 0.032) * 1.4;
}

float road_slope_x(float z) {
    return cos(z * 0.068) * (5.2 * 0.068) - sin(z * 0.032) * (1.4 * 0.032);
}

float river_center_z(float x) {
    return 8.0 + sin(x * 0.09) * 1.6;
}

// Shared painted foliage atlas layer mapping (100% locked with shadow.hlsl & textures.odin):
//   species < 0.38 : Layer 3 (Mountain Grass / Reeds / Ferns)
//   species < 0.62 : Layer 2 (Airy Bamboo Leaf Spray)
//   species < 0.81 : Layer 0 (Huangshan Pine Needle Bough)
//   species < 0.92 : Layer 1 (Autumn Crimson/Gold Maple Branch, FOL_MAPLE = 0.86)
//   else (>= 0.92) : Layer 3 (Ground Wildflower & Grass Tuft, FOL_WILDFLOWER = 0.96)
float foliage_atlas_layer(float species) {
    if (species < 0.38) return 3.0;
    if (species < 0.62) return 2.0;
    if (species < 0.81) return 0.0;
    if (species < 0.92) return 1.0;
    return 3.0;
}

// =========================================================================
// DRIFTING ANIMATED CLOUD SHADOWS (GENTLE 0.80..1.00 DIRECT SUN MODULATION)
// =========================================================================
float3 eval_cloud_shadow(float3 wp, float3 sdir, float t, float daylight, float rain_now) {
    [branch]
    if (daylight < 0.002) {
        return float3(1.0, 1.0, 1.0);
    }

    float height = max(48.0 - wp.y, 0.0);
    float2 projected = wp.xz + sdir.xz * (height / max(sdir.y, 0.24));
    float2 cp = projected * float2(0.024, 0.035) + float2(0.015, -0.004) * t;

    // 2-octave scrolling FBM cloud shadow bands
    float c0 = value_noise(cp);
    float c1 = value_noise(cp * 2.08 + float2(17.3, 9.1));
    float fbm = c0 * 0.65 + c1 * 0.35;
    float cover = smoothstep(0.38, 0.72, fbm);

    float strength = daylight * lerp(1.0, 0.32, saturate(rain_now));
    return lerp(float3(1.0, 1.0, 1.0), float3(0.80, 0.83, 0.87), cover * strength);
}

// =========================================================================
// CAPILLARY WATERLINE WETNESS & WATERFALL SPLASH ROCK DARKENING
// =========================================================================
// Returns: x = waterfall splash saturation, y = capillary riverbank waterline saturation
float2 eval_waterline_wetness(float3 p, float3 geom_n) {
    const float WATER_Y = -0.35;

    // Waterfall splash cliff envelope: x in [-27..-11], z in [3..10]
    float wx = smoothstep(-27.2, -24.8, p.x) * (1.0 - smoothstep(-13.2, -10.8, p.x));
    float wz = smoothstep(2.8, 4.1, p.z) * (1.0 - smoothstep(8.7, 10.2, p.z));

    float streak = value_noise(p.xz * 2.55 + float2(0.13, 0.19) * p.y);
    float grain  = value_noise(p.xz * 8.40 + float2(1.17, -0.83) * p.y);

    float spray = wx * wz * (1.0 - smoothstep(4.2, 9.2, p.y));
    spray *= (0.72 + 0.20 * streak + 0.08 * grain) * (0.86 + 0.14 * saturate(geom_n.y));

    // Capillary waterline rise (up to 0.42m above river y = -0.35) along river & bridge piers
    float rz = river_center_z(p.x);
    float lat = abs(p.z - rz);
    float corridor = 1.0 - smoothstep(4.8, 7.8, lat);
    float cap_rise = 0.26 + 0.11 * streak + 0.05 * grain; // irregular capillary tide mark <= 0.42m
    float h_above = p.y - WATER_Y;
    float capillary = corridor * (1.0 - smoothstep(-0.04, cap_rise, h_above));

    return saturate(float2(spray, capillary));
}

// =========================================================================
// UNDERWATER SUNLIT RIVERBED VORONOI / INTERFERENCE CAUSTICS
// =========================================================================
float caustic_cells(float2 p, float t) {
    float2 cell = floor(p);
    float2 f = frac(p);
    float d1 = 8.0;
    float d2 = 8.0;

    [unroll]
    for (int y = -1; y <= 1; ++y) {
        [unroll]
        for (int x = -1; x <= 1; ++x) {
            float2 g = float2(float(x), float(y));
            float2 id = cell + g;
            float2 rnd = float2(
                hash21(id),
                hash21(id + float2(19.73, 83.17))
            );
            float2 site = 0.5 + 0.37 * sin(6.2831853 * rnd + t);
            float2 delta = g + site - f;
            float d = dot(delta, delta);
            d2 = min(d2, max(d1, d));
            d1 = min(d1, d);
        }
    }

    float edge = sqrt(max(d2, 0.0)) - sqrt(max(d1, 0.0));
    float sharp = 1.0 - smoothstep(0.008, 0.070, edge);
    float halo  = 1.0 - smoothstep(0.018, 0.135, edge);
    return saturate(sharp * 0.78 + halo * 0.28);
}

float eval_river_caustics(float2 world_xz, float depth, float3 sdir, float t, float rain_now) {
    float safe_depth = max(depth, 0.0);
    // Refracted sunlight projection through water (IOR 1.333)
    float2 refr_xz = sdir.xz * 0.75019;
    float refr_y = sqrt(max(0.04, 1.0 - dot(refr_xz, refr_xz)));
    float2 p = world_xz + refr_xz * (safe_depth / refr_y);

    // Gentle lens ripple distortion breaks straight cell ridges
    p += 0.075 * sin(p.yx * 3.1 + float2(t * 0.63, -t * 0.48));
    float2 q = float2(p.x * 0.8 - p.y * 0.6, p.x * 0.6 + p.y * 0.8);

    float a = caustic_cells(p * 1.85 + float2( 0.115, -0.074) * t,  t * 0.78);
    float b = caustic_cells(q * 2.53 + float2(-0.083,  0.094) * t, -t * 0.61);

    float pattern = 0.46 * a + 0.30 * b + 0.72 * a * b;
    float shallow = smoothstep(0.012, 0.14, safe_depth);
    float absorb  = exp2(-1.12 * safe_depth);
    float elev    = smoothstep(0.06, 0.55, sdir.y);
    float rain_f  = 1.0 - 0.82 * saturate(rain_now);

    return pattern * shallow * absorb * elev * rain_f;
}

// =========================================================================
// PAINTERLY RIVER WATER REFLECTIONS (SKY + MOUNTAINS + 12 LANTERN TRAILS)
// =========================================================================
float3 eval_river_reflected_env(float3 R, float3 sdir, float daylight) {
    float h = saturate(R.y);
    float2 d = R.xz * rsqrt(max(dot(R.xz, R.xz), 1e-5));
    float dusk = smoothstep(0.28, 0.58, sun_dir.w) * daylight;

    float3 zenith = lerp(
        float3(0.024, 0.056, 0.125),
        lerp(float3(0.19, 0.49, 0.71), float3(0.28, 0.34, 0.51), dusk),
        daylight
    );
    float3 horizon = lerp(
        float3(0.085, 0.145, 0.225),
        lerp(float3(0.82, 0.87, 0.81), float3(0.98, 0.65, 0.38), dusk),
        daylight
    );
    horizon = lerp(horizon, fog_color.rgb, 0.44);

    float3 sky = lerp(horizon, zenith, pow(max(h, 1e-5), 0.62));

    // Two-tier Song-Dynasty silhouetted mountain reflection band with grazing jade haze
    float broad = value_noise(d * 4.7 + 12.3);
    float crags = value_noise(d * 17.5 + 7.2);
    float teeth = value_noise(d * 46.0);

    float far_h  = 0.11 + broad * 0.24 + crags * 0.07 + teeth * 0.018;
    float near_h = 0.04 + value_noise(d * 7.9 + 31.0) * 0.18 + crags * 0.042;

    float far_band  = 1.0 - smoothstep(far_h - 0.018, far_h + 0.018, h);
    float near_band = 1.0 - smoothstep(near_h - 0.012, near_h + 0.012, h);

    float grazing = 1.0 - smoothstep(0.035, 0.48, abs(R.y));
    float3 jade_haze = lerp(float3(0.045, 0.085, 0.145), float3(0.45, 0.65, 0.66), daylight);
    sky = lerp(sky, jade_haze, grazing * 0.12);

    float3 far_ink = lerp(float3(0.034, 0.062, 0.105), float3(0.17, 0.33, 0.35), daylight);
    float3 near_ink = lerp(float3(0.015, 0.032, 0.048), float3(0.055, 0.145, 0.135), daylight);

    sky = lerp(sky, far_ink, far_band * (0.76 + grazing * 0.09));
    sky = lerp(sky, near_ink, near_band * (0.86 + grazing * 0.09));

    // Silky three-lobe reflected solar glitter path (soft halo + golden ribbon + crisp crest)
    float alignment = saturate(dot(R, sdir));
    float sun_vis = daylight * sun_color.a * (1.0 - near_band * 0.90);
    float sunset_w = 1.0 - smoothstep(0.08, 0.42, sdir.y);
    float3 solar_col = sun_color.rgb * lerp(float3(1.00, 0.98, 0.93), float3(1.14, 0.78, 0.44), sunset_w);
    float broad_g = pow(max(alignment, 1e-5), 12.0);
    float path_g  = pow(max(alignment, 1e-5), 68.0);
    float crest_g = pow(max(alignment, 1e-5), 240.0);
    sky += solar_col * (sun_vis * (0.16 * broad_g + 0.44 * path_g + 0.68 * crest_g));

    return sky;
}

// =========================================================================
// TRIPLANAR PBR (ALBEDO + CAVITY AO + WHITEOUT NORMAL + ROUGHNESS + HEIGHT)
// =========================================================================
float3 decode_ts_normal(float2 rg, float strength) {
    float2 nxy = (rg * 2.0 - 1.0) * strength;
    float nz = sqrt(saturate(1.0 - dot(nxy, nxy)));
    return float3(nxy, nz);
}

MatSample sample_triplanar_pbr(
    float3 wp, float3 dpdx, float3 dpdy, float3 n,
    float layer, float scale, float nrm_strength)
{
    MatSample ms;
    float3 an = abs(n);
    float3 an2 = an * an;
    float3 w = an2 * an2;
    float wx = (w.x > 0.01) ? w.x : 0.0;
    float wy = (w.y > 0.01) ? w.y : 0.0;
    float wz = (w.z > 0.01) ? w.z : 0.0;
    float wsum = max(wx + wy + wz, 1e-5);
    wx /= wsum;
    wy /= wsum;
    wz /= wsum;

    float4 alb = float4(0.0, 0.0, 0.0, 0.0);
    float3 wn  = float3(0.0, 0.0, 0.0);
    float2 rh  = float2(0.0, 0.0);

    if (wx > 0.0) {
        float2 uv = wp.zy * scale;
        float2 dx = dpdx.zy * scale;
        float2 dy = dpdy.zy * scale;
        alb += mat_tex.SampleGrad(mat_samp, float3(uv, layer), dx, dy) * wx;
        float4 nr = mat_nrm.SampleGrad(mat_nrm_samp, float3(uv, layer), dx, dy);
        float3 tn = decode_ts_normal(nr.rg, nrm_strength);
        wn  += float3(n.x * tn.z, tn.y + n.y, tn.x + n.z) * wx;
        rh  += nr.ba * wx;
    }
    if (wy > 0.0) {
        float2 uv = wp.xz * scale;
        float2 dx = dpdx.xz * scale;
        float2 dy = dpdy.xz * scale;
        alb += mat_tex.SampleGrad(mat_samp, float3(uv, layer), dx, dy) * wy;
        float4 nr = mat_nrm.SampleGrad(mat_nrm_samp, float3(uv, layer), dx, dy);
        float3 tn = decode_ts_normal(nr.rg, nrm_strength);
        wn  += float3(tn.x + n.x, n.y * tn.z, tn.y + n.z) * wy;
        rh  += nr.ba * wy;
    }
    if (wz > 0.0) {
        float2 uv = wp.xy * scale;
        float2 dx = dpdx.xy * scale;
        float2 dy = dpdy.xy * scale;
        alb += mat_tex.SampleGrad(mat_samp, float3(uv, layer), dx, dy) * wz;
        float4 nr = mat_nrm.SampleGrad(mat_nrm_samp, float3(uv, layer), dx, dy);
        float3 tn = decode_ts_normal(nr.rg, nrm_strength);
        wn  += float3(tn.x + n.x, tn.y + n.y, n.z * tn.z) * wz;
        rh  += nr.ba * wz;
    }

    ms.albedo    = alb.rgb;
    ms.ao        = saturate(alb.a);
    ms.world_nrm = safe_normalize(wn + n * 1e-5);
    ms.roughness = saturate(rh.x);
    ms.height    = saturate(rh.y);
    return ms;
}

// Dual-scale anti-tiling triplanar with rotated macro mineral pigment wash
MatSample sample_triplanar_dual(
    float3 wp, float3 dpdx, float3 dpdy, float3 n,
    float layer, float scale, float nrm_strength, float macro_layer, float macro_strength)
{
    MatSample micro = sample_triplanar_pbr(wp, dpdx, dpdy, n, layer, scale, nrm_strength);

    const float3x3 R = float3x3(
         0.798636, 0.0, 0.601815,
         0.0,      1.0, 0.0,
        -0.601815, 0.0, 0.798636
    );
    float3 mp = mul(R, wp) + float3(17.31, 8.57, -23.19);
    float3 mdx = mul(R, dpdx);
    float3 mdy = mul(R, dpdy);
    float3 mn  = mul(R, n);
    float mscale = scale * 0.193;

    float3 man = abs(mn);
    float3 man2 = man * man;
    float3 mw = man2 * man2;
    mw /= max(mw.x + mw.y + mw.z, 1e-5);
    float3 mcol = float3(0.0, 0.0, 0.0);
    if (mw.x > 0.02) mcol += mat_tex.SampleGrad(mat_samp, float3(mp.zy * mscale, macro_layer), mdx.zy * mscale, mdy.zy * mscale).rgb * mw.x;
    if (mw.y > 0.02) mcol += mat_tex.SampleGrad(mat_samp, float3(mp.xz * mscale, macro_layer), mdx.xz * mscale, mdy.xz * mscale).rgb * mw.y;
    if (mw.z > 0.02) mcol += mat_tex.SampleGrad(mat_samp, float3(mp.xy * mscale, macro_layer), mdx.xy * mscale, mdy.xy * mscale).rgb * mw.z;

    float mlum = dot(mcol, float3(0.299, 0.587, 0.114));
    float wash = value_noise(wp.xz * 0.068 + wp.y * float2(0.029, -0.041));
    float pigment = saturate(0.5 + (mlum - 0.5) * 0.85 + (wash - 0.5) * 0.85);
    float3 cool = (layer > 4.5) ? float3(0.82, 0.94, 1.04) : float3(0.85, 0.94, 1.06);
    float3 warm = (layer > 4.5) ? float3(1.12, 1.03, 0.82) : float3(1.11, 1.04, 0.91);
    float3 tint = lerp(cool, warm, pigment);
    micro.albedo = saturate(micro.albedo * lerp(float3(1.0, 1.0, 1.0), tint, macro_strength));
    return micro;
}

// =========================================================================
// WATER FLOW HEIGHT & RAINDROP IMPACT RIPPLES
// =========================================================================
float water_height_flow(float2 p, float2 flow_dir, float t) {
    float2 side = float2(-flow_dir.y, flow_dir.x);
    float2 q = float2(dot(p, flow_dir), dot(p, side));
    float2 w_drift = wind_params.xy * (wind_params.z * 0.12 * t);
    float h0 = value_noise(q * float2(0.78, 1.35) - float2(t * 0.62,  t * 0.08) + w_drift);
    float h1 = value_noise(q * float2(1.95, 3.10) - float2(t * 1.12, -t * 0.28) - w_drift * 0.7);
    float h2 = value_noise(q * float2(4.40, 6.20) - float2(t * 1.75,  t * 0.46));
    return h0 * 0.46 + h1 * 0.34 + h2 * 0.20;
}

float2 rain_ripple_layer(float2 p, float t, float scale, float speed, float seed_off) {
    float2 g = p * scale + float2(seed_off * 1.73, seed_off * 3.19);
    float2 cell = floor(g);
    float2 f = frac(g) - 0.5;
    float h = hash21(cell + seed_off);
    float2 center = (float2(hash21(cell + float2(19.7, 41.3)), hash21(cell + float2(67.1, 13.9))) - 0.5) * 0.42;
    float2 d = f - center;
    float r2 = dot(d, d);
    float r = sqrt(max(r2, 1e-6));
    float phase = frac(t * (speed + h * 0.34) + h * 7.13);
    float ring_r = phase * 0.40;
    float dist_ring = r - ring_r;
    float env = exp2(-460.0 * dist_ring * dist_ring)
              * smoothstep(0.0, 0.07, phase)
              * (1.0 - smoothstep(0.46, 1.0, phase))
              * (1.0 - smoothstep(0.32, 0.43, r))
              * smoothstep(0.005, 0.025, r);
    float wave = sin(dist_ring * 92.0) * env;
    return (d * rsqrt(max(r2, 1e-6))) * wave;
}

float2 rain_ripple_grad(float2 p, float t, float rain01) {
    if (rain01 < 0.04) return float2(0.0, 0.0);
    float2 r0 = rain_ripple_layer(p, t, 1.65, 0.72, 1.3);
    float2 r1 = rain_ripple_layer(p, t, 2.38, 0.94, 9.7);
    return (r0 * 0.30 + r1 * 0.22) * saturate(rain01);
}

// =========================================================================
// CALIBRATED 4096x4096 16-TAP IGN-ROTATED VOGEL-DISK PCF SOFT SHADOWS
// =========================================================================
float sample_shadow_pcf(float4 shadow_pos, float3 shadow_normal, float ndl_raw, float2 pixel, bool is_foliage) {
    float texel = max(misc.z, 1e-7);

    // For thin double-sided foliage cards, flip shadow normal toward sun so backlit leaves glow cleanly
    float3 sn = (is_foliage && ndl_raw < 0.0) ? -shadow_normal : shadow_normal;
    float ndl = is_foliage ? saturate(abs(ndl_raw)) : saturate(ndl_raw);
    float slope = sqrt(saturate(1.0 - ndl * ndl));

    // Calibrated geometric normal offset for 4096x4096 (zero acne, zero peter-panning)
    float normal_offset = lerp(0.30, 1.22, slope);
    float3 shifted = shadow_pos.xyz + sn * (normal_offset * texel);
    float3 proj = shifted / max(shadow_pos.w, 1e-5);
    float2 suv = proj.xy * float2(0.5, -0.5) + 0.5;

    float2 border = min(suv, 1.0 - suv);
    float edge = min(border.x, border.y);
    if (edge <= 0.006 || proj.z <= 0.0 || proj.z >= 1.0 || misc.w <= 0.001) {
        return 1.0;
    }

    float edge_fade = smoothstep(0.006, 0.085, edge);
    float bias = texel * lerp(0.36, 0.09, ndl);
    float cur_z = proj.z - bias;

    // Crisp 4096x4096 penumbra (~2.0 texels) preserves painted pine-needle & eave filigree
    float radius = texel * 2.05;
    float angle = shadow_ign(pixel) * 6.28318530718;
    float sn_a, cs_a;
    sincos(angle, sn_a, cs_a);
    float2 dir = float2(cs_a, sn_a);
    const float2 golden = float2(-0.7373688781, 0.6754902943);

    float lit = 0.0;
    [unroll]
    for (int i = 0; i < 16; ++i) {
        float r = sqrt((float(i) + 0.5) * 0.0625);
        float2 offset = dir * (r * radius);
        float d = shadow_tex.SampleLevel(shadow_samp, suv + offset, 0.0).r;
        lit += step(cur_z, d);
        dir = float2(dir.x * golden.x - dir.y * golden.y,
                     dir.x * golden.y + dir.y * golden.x);
    }

    return lerp(1.0, lit * 0.0625, edge_fade * saturate(misc.w));
}

// =========================================================================
// CRAFT MATERIAL SPECULAR + SMOOTH 12-LANTERN ATTENUATION + RIVER TRAILS
// =========================================================================
float pow5(float x) {
    float x2 = x * x;
    return x2 * x2 * x;
}

float3 craft_spec(float3 N, float3 V, float3 L, float3 F0, float rough) {
    float nl = saturate(dot(N, L));
    float nv = max(saturate(dot(N, V)), 0.045);
    float3 hv = V + L;
    float3 H = hv * rsqrt(max(dot(hv, hv), 1e-6));
    float nh = saturate(dot(N, H));
    float vh = saturate(dot(V, H));

    float r = clamp(rough, 0.14, 0.96);
    float a = r * r;
    float a2 = a * a;
    float denom = nh * nh * (a2 - 1.0) + 1.0;
    float D = a2 / max(3.14159265 * denom * denom, 1e-6);

    float k = (r + 1.0) * (r + 1.0) * 0.125;
    float gv = nv * (1.0 - k) + k;
    float gl = nl * (1.0 - k) + k;

    float3 F = F0 + (1.0 - F0) * pow5(1.0 - vh);
    float3 s = (F * D * nl) / max(4.0 * gv * gl, 1e-5);
    return s / (1.0 + s * 0.78);
}

// Cool moonlit mineral blue-silver rim & ridge sheen on wet Qing clay wa tiles, stone & pine needles at night
float3 eval_moonlit_wet_rim(
    float3 N, float3 V, float3 L,
    float night01, float rain_wet, float shadow_vis,
    float style_mode, float strength, float spec_exp)
{
    float gate = smoothstep(0.28, 0.85, saturate(night01)) * smoothstep(0.04, 0.78, saturate(rain_wet)) * smoothstep(0.62f, 0.68f, sun_dir.w);
    if (gate < 0.001) return float3(0.0, 0.0, 0.0);

    float nv = saturate(dot(N, V));
    float nl = saturate(dot(N, L));
    float3 H = safe_normalize(V + L);
    float nh = saturate(dot(N, H));

    float fresnel = pow(max(1.0 - nv, 1e-5), 3.2);
    float facing = smoothstep(0.01, 0.44, nl);
    float glint = pow(max(nh, 1e-5), spec_exp) * facing * lerp(0.35, 1.0, saturate(shadow_vis));
    float rim = fresnel * (0.28 + 0.72 * nl) * lerp(0.45, 1.0, saturate(shadow_vis));

    float style_k = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.62 : 0.74);
    float3 tint = (style_mode >= 0.5 && style_mode < 1.5)
        ? float3(0.76, 0.82, 0.88)
        : float3(0.54, 0.76, 1.00);

    return tint * ((0.64 * rim + 0.62 * glint) * gate * strength * style_k);
}

void eval_12_lanterns(
    float3 wp, float3 n, float3 v, float3 F0, float rough, float puddle, float is_water,
    out float3 out_diff, out float3 out_spec, out float3 out_water_refl)
{
    out_diff = float3(0.0, 0.0, 0.0);
    out_spec = float3(0.0, 0.0, 0.0);
    out_water_refl = float3(0.0, 0.0, 0.0);

    float t = misc.x;
    float2 along = v.xz * rsqrt(max(dot(v.xz, v.xz), 1e-5));
    float2 across = float2(-along.y, along.x);
    float3 R_refl = reflect(-v, n);

    // Broken shimmering water ripple modulation for elongated golden river lantern trails
    float glitter = 1.0;
    if (is_water > 0.5) {
        float2 rib_uv = float2(dot(wp.xz, across), dot(wp.xz, along));
        float rib_lo = value_noise(rib_uv * float2(1.85, 8.60) + float2(t * 0.19, -t * 0.83));
        float rib_hi = value_noise(rib_uv * float2(4.20, 17.50) + float2(-t * 0.27, t * 1.16));
        glitter = lerp(0.52, 1.48, smoothstep(0.22, 0.82, rib_lo * 0.70 + rib_hi * 0.30));
    }

    [loop]
    for (int i = 0; i < 12; ++i) {
        float4 lpos = light_pos[i];
        float4 lcol = light_color[i];
        if (lpos.w <= 0.01 || lcol.a <= 0.001) continue;

        float3 to_l = lpos.xyz - wp;
        float d2 = dot(to_l, to_l);
        float max_r = (is_water > 0.5) ? (lpos.w * 1.72) : ((puddle > 0.005) ? (lpos.w * 1.48) : lpos.w);
        if (d2 >= max_r * max_r) continue;

        float dist = sqrt(max(d2, 1e-6));
        float3 ldir = to_l / dist;

        // Subtle organic candle breath per lantern
        float seed = float(i) * 2.399963;
        float flame = sin(t * 6.8 + seed) * 0.042 + sin(t * 13.3 + seed * 2.1) * 0.020;
        float inten = lcol.a * (1.0 + flame);

        if (dist < lpos.w) {
            // Smooth physically-inspired finite-radius lantern attenuation (fixes Inn wall orange blowout!)
            float r2 = max(lpos.w * lpos.w, 1e-4);
            float w = saturate(1.0 - d2 / r2);
            float atten = (w * w) / (1.0 + 0.38 * d2);

            float ndl = saturate(dot(n, ldir) * 0.84 + 0.16);
            float3 rad = lcol.rgb * (inten * atten);
            out_diff += rad * ndl;

            float eff_r = lerp(rough, 0.14, puddle * 0.88);
            float3 eff_f0 = lerp(F0, float3(0.045, 0.045, 0.048), puddle * 0.72);
            out_spec += rad * craft_spec(n, v, ldir, eff_f0, eff_r) * (1.12 + puddle * 2.45);
        }

        // Anisotropic dancing golden reflection trails across flowing river ripples
        if (is_water > 0.5 && to_l.y > 0.0) {
            float3 H = safe_normalize(ldir + v);
            float2 delta = H.xz - n.xz;
            float side = dot(delta, across);
            float longitudinal = dot(delta, along);

            float lobe = exp2(-side * side * 290.0 - longitudinal * longitudinal * 17.0);
            float fade = saturate(1.0 - d2 / max(max_r * max_r, 1e-4));
            float att_w = (fade * fade) / (1.0 + 0.075 * d2);
            out_water_refl += lcol.rgb * (inten * att_w * lobe * glitter * 2.35);
        }
        // Mirror-like Fresnel lantern reflection streaks & cores inside wet cobblestone rain puddles
        else if (puddle > 0.005 && to_l.y > 0.0) {
            float align = saturate(dot(R_refl, ldir));
            float p_core = pow(max(align, 1e-5), 190.0);
            float p_halo = pow(max(align, 1e-5), 34.0);
            float3 H = safe_normalize(ldir + v);
            float2 delta = H.xz - n.xz;
            float side = dot(delta, across);
            float longitudinal = dot(delta, along);
            float streak = exp2(-side * side * 260.0 - longitudinal * longitudinal * 22.0);
            float fade = saturate(1.0 - d2 / max(max_r * max_r, 1e-4));
            float att_p = (fade * fade) / (1.0 + 0.14 * d2);
            out_water_refl += lcol.rgb * (inten * att_p * (2.65 * p_core + 0.42 * p_halo + 1.35 * streak));
        }
    }

    // Gentle shoulder prevents multi-lantern overlap from clipping bright plaster walls to flat neon orange
    float diff_peak = max(out_diff.r, max(out_diff.g, out_diff.b));
    out_diff /= (1.0 + 0.14 * diff_peak);

    // Soft HDR shoulder on river & puddle reflections keeps golden trails luminous without harsh aliasing
    out_water_refl /= (1.0 + out_water_refl * 0.16);
}

// Dappled canopy sunlight dancing softly across foliage & grass
float3 eval_foliage_dapple(float3 wp, float t) {
    float2 p = wp.xz + wp.y * float2(0.19, -0.13);
    float ts = t * 0.34;
    float a = sin(dot(p, float2(1.55, 2.15)) + ts);
    float b = sin(dot(p, float2(-2.85, 1.35)) - ts * 0.71);
    float c = sin(dot(p, float2(4.60, 3.40)) + a * 1.25);
    float wash = smoothstep(-0.45, 0.72, a * 0.45 + b * 0.35 + c * 0.20);
    return lerp(float3(0.84, 0.90, 0.93), float3(1.12, 1.07, 0.94), wash);
}

// =========================================================================
// PIXEL SHADER
// =========================================================================
PSOutput PSMain(VSOutput input) {
    PSOutput out_ps;

    // Unconditional screen-space derivatives before any control flow (zero DXC gradient warnings!)
    float3 dpdx = ddx(input.world_pos);
    float3 dpdy = ddy(input.world_pos);
    float3 dnx  = ddx(input.world_nrm);
    float3 dny  = ddy(input.world_nrm);
    float2 fol_uv  = saturate(input.uv);
    float2 dfol_dx = ddx(fol_uv);
    float2 dfol_dy = ddy(fol_uv);
    float nrm_curv = length(dnx) + length(dny);
    float px_footprint = max(length(dpdx.xz), length(dpdy.xz));

    float3 geom_N = safe_normalize(input.world_nrm);
    float3 N = geom_N;
    float3 cam_delta = camera_pos.xyz - input.world_pos;
    float dist = sqrt(max(dot(cam_delta, cam_delta), 1e-6));
    float3 V = cam_delta / dist;
    float3 L = safe_normalize(sun_dir.xyz);

    float style_mode = camera_pos.w;
    float pass_mode  = input.flags.y;
    float tea_mask   = input.flags.x;
    float mat_tag    = input.color.a;
    float3 base_col  = input.color.rgb;
    float time       = misc.x;
    float rain_wet   = saturate(misc.y);
    float rain_now   = saturate(wind_params.w);

    bool is_terrain_pass = (pass_mode > 0.5 && pass_mode < 1.5);
    bool is_foliage_pass = (pass_mode > 1.5 && pass_mode < 2.5);
    bool is_steam_pass   = (pass_mode > 2.5 && pass_mode < 3.5);
    bool is_water_pass   = (pass_mode > 3.5 && pass_mode < 4.5);

    // Distance fade for normal maps (crisp close-up relief, silky far-horizon peace; calmer in F3 woodblock)
    float nrm_fade = (1.0 - smoothstep(14.0, 52.0, dist)) * ((style_mode >= 1.5) ? 0.72 : 1.0);

    // Classify opaque material band cleanly (allow MAT_MIST spray vertices inside waterfall pass_mode=4)
    float tag_is_mist = step(0.15, mat_tag) * (1.0 - step(0.25, mat_tag));
    float is_matte    = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (1.0 - step(0.06, mat_tag)) : 0.0;
    float is_rock     = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.06, mat_tag) * (1.0 - step(0.15, mat_tag))) : 0.0;
    float is_mist     = is_steam_pass ? 1.0 : ((!is_terrain_pass && !is_foliage_pass) ? tag_is_mist : 0.0);
    float is_cobble   = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.25, mat_tag) * (1.0 - step(0.35, mat_tag))) : 0.0;
    float is_wood     = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.35, mat_tag) * (1.0 - step(0.45, mat_tag))) : 0.0;
    float is_water    = (is_water_pass && is_mist < 0.5) ? 1.0 : ((!is_terrain_pass && !is_foliage_pass && !is_steam_pass && is_mist < 0.5) ? (step(0.45, mat_tag) * (1.0 - step(0.58, mat_tag))) : 0.0);
    float is_glazed   = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.58, mat_tag) * (1.0 - step(0.69, mat_tag))) : 0.0;
    float is_roof     = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.69, mat_tag) * (1.0 - step(0.74, mat_tag))) : 0.0;
    float is_bamboo   = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? (step(0.74, mat_tag) * (1.0 - step(0.82, mat_tag))) : 0.0;
    float is_emissive = (!is_terrain_pass && !is_foliage_pass && !is_steam_pass && !is_water_pass) ? step(0.82, mat_tag) : 0.0;

    // World-space painterly brushwork variation
    float brush_a = value_noise(input.world_pos.xz * 0.85 + input.world_pos.y * 0.45);
    float brush_b = value_noise(input.world_pos.xz * 2.70 - input.world_pos.y * 1.30);
    float brushwork = (brush_a * 0.65 + brush_b * 0.35) - 0.5;
    float brush_amp = (style_mode >= 1.5) ? 0.048 : 0.085;
    if (is_emissive < 0.5 && is_mist < 0.5 && !is_terrain_pass && !is_foliage_pass) {
        base_col = saturate(base_col * (1.0 + brushwork * brush_amp));
    }

    float mat_ao        = 1.0;
    float mat_rough     = 0.72;
    float3 mat_F0       = float3(0.035, 0.035, 0.038);
    float metallic_dim  = 1.0;
    float puddle        = 0.0;
    float water_foam    = 0.0;
    float is_fall_water = 0.0;
    float water_alpha   = 1.0;
    float water_depth_m = 2.0;
    float water_fresnel = 0.0;
    float sss_weight    = 0.0;
    float3 sss_tint     = float3(0.76, 0.94, 0.30);
    float skin_mask     = 0.0;
    float silk_mask     = 0.0;
    float nrm_weight    = 0.78;
    float roof_ridge_h  = 0.5;
    float fol_species   = -1.0;
    float3 fol_atlas_rgb = float3(0.0, 0.0, 0.0);
    float is_fine_glaze = 0.0;
    float is_zisha_clay = 0.0;

    float night_mask = smoothstep(0.57f, 0.63f, sun_dir.w) * (1.0f - smoothstep(0.96f, 1.00f, sun_dir.w));
    float daylight = smoothstep(-0.04f, 0.18f, L.y) * smoothstep(0.02f, 0.30f, sun_color.a) * (1.0f - night_mask);
    float night_wb = smoothstep(0.50f, 0.68f, sun_dir.w) * (1.0f - smoothstep(0.95f, 1.00f, sun_dir.w));

    // =====================================================================
    // 1. PER-PIXEL ANALYTICAL TERRAIN SPLATTING (pass_mode ~ 1.0)
    // =====================================================================
    if (is_terrain_pass) {
        float3 wp = input.world_pos;
        float2 p  = wp.xz;
        float rcx = road_center_x(p.y);
        float rsl = road_slope_x(p.y);
        float signed_road = (p.x - rcx) * rsqrt(1.0 + rsl * rsl);
        float perp_road   = abs(signed_road);
        float rz = river_center_z(p.x);
        float river_dist = abs(p.y - rz);

        // Exact bridge vault footprint so riverbed beneath arch stays wet shingle (never paved road)
        float2 bp = p - float2(3.9624, 8.5698);
        float2 bl = float2(bp.x * 0.9641 - bp.y * 0.2656, bp.x * 0.2656 + bp.y * 0.9641);
        float vault_mask = (1.0 - smoothstep(2.45, 3.05, abs(bl.x))) * (1.0 - smoothstep(4.55, 5.25, abs(bl.y))) * (1.0 - smoothstep(1.2, 2.0, wp.y));

        // Analytical road, overlook plaza, and village square signed distances
        float road_end = smoothstep(-56.8, -54.2, p.y);
        float road_sd = lerp(12.0, perp_road - 2.38, road_end * (1.0 - vault_mask));

        float ov_sd = length(p - float2(5.8, -17.0)) - 4.20;

        float2 sq_q = abs(p - float2(0.0, 31.5)) - float2(13.5, 8.5) + 2.2;
        float sq_sd = length(max(sq_q, 0.0)) + min(max(sq_q.x, sq_q.y), 0.0) - 2.2;

        float stone_sd = min(min(road_sd, sq_sd), ov_sd);

        // Dual-scale PBR triplanar samples for grass/meadow, flagstones, and cliff rock
        MatSample m_grass  = sample_triplanar_dual(wp, dpdx, dpdy, geom_N, 5.0, 0.36, 0.42 * nrm_fade, 5.0, 0.62);
        MatSample m_cobble = sample_triplanar_dual(wp, dpdx, dpdy, geom_N, 2.0, 0.32, 0.72 * nrm_fade, 1.0, 0.40);
        MatSample m_rock   = sample_triplanar_dual(wp, dpdx, dpdy, geom_N, 1.0, 0.20, 0.78 * nrm_fade, 1.0, 0.65);

        // Multi-scale organic boundary erosion (pixel-sharp, zero vertex staircase!)
        float n_lo = value_noise(p * 0.55) - 0.5;
        float n_md = value_noise(p * 2.35) - 0.5;
        float n_hi = value_noise(p * 7.80) - 0.5;
        float erosion = n_lo * 0.44 + n_md * 0.16 + n_hi * 0.05;
        float aa = clamp(0.035 + px_footprint * 0.55, 0.035, 0.22);

        // Height-blended flagstone edge: raised stone crowns poke naturally into mossy earth verge
        float stone_h = m_cobble.height;
        float verge_zone = smoothstep(-0.95, 0.25, stone_sd + erosion);
        float d_stone = (stone_sd + erosion) - verge_zone * (stone_h - 0.46) * 0.58;
        float w_stone = 1.0 - smoothstep(-aa, aa, d_stone);

        // Warm ochre packed-earth verge hugging road & plaza edges
        float w_verge = (1.0 - smoothstep(0.05, 1.15, stone_sd + erosion * 0.75)) * (1.0 - w_stone);

        // Damp river-pebble & slate bank strictly inside the river gorge
        float bank_noise = n_lo * 0.45 + n_md * 0.20;
        float in_gorge = 1.0 - smoothstep(5.4, 8.2, river_dist + bank_noise * 0.8);
        float w_bank = in_gorge * (1.0 - smoothstep(0.18, 0.92, wp.y + bank_noise * 0.25)) * (1.0 - w_stone * 0.85);
        float w_submerged = in_gorge * (1.0 - smoothstep(-0.32, 0.06, wp.y));

        // Eastern Sichuan sculpted tea terraces
        float village_t = smoothstep(14.0, 26.0, p.y);
        float terrace_zone = smoothstep(rcx + 2.8, rcx + 4.4, p.x)
                           * (1.0 - smoothstep(19.5, 24.5, p.y))
                           * smoothstep(-38.0, -33.0, p.y)
                           * smoothstep(5.2, 6.8, river_dist)
                           * (1.0 - w_stone) * (1.0 - w_verge * 0.7);
        float drop = max(p.x - rcx - 3.4, 0.0) * 0.26 * (1.0 - village_t * 0.85);
        float t_phase = frac(drop * 1.6 + n_lo * 0.09);
        float t_aa = clamp(0.03 + px_footprint * 0.14, 0.03, 0.16);
        float is_tea_hedge = (1.0 - smoothstep(0.56 - t_aa, 0.62 + t_aa, t_phase))
                           * smoothstep(0.0, 0.06 + t_aa, t_phase);

        // Chiseled fupicun mineral cliff rock on steep slopes, western wall & northern ridge
        float steep_mask = 1.0 - smoothstep(0.60, 0.84, geom_N.y + n_md * 0.14 + (m_rock.height - 0.5) * 0.14);
        float west_wall  = (1.0 - smoothstep(rcx - 5.2, rcx - 3.4, p.x)) * (1.0 - village_t * 0.82);
        float north_wall = 1.0 - smoothstep(-58.5, -55.0, p.y);
        float cliff_raw  = saturate(max(steep_mask * (1.0 - terrace_zone * 0.88), max(west_wall * 0.85, north_wall)));
        float w_rock     = cliff_raw * (1.0 - w_stone) * (1.0 - w_bank * 0.5);

        float w_sum_top = saturate(w_stone + w_rock + w_bank + w_verge);
        float w_meadow = saturate(1.0 - w_sum_top);
        float total_w = max(w_stone + w_rock + w_bank + w_verge + w_meadow, 1e-5);
        w_stone  /= total_w;
        w_rock   /= total_w;
        w_bank   /= total_w;
        w_verge  /= total_w;
        w_meadow /= total_w;

        // 1A. Harmonized Sichuan Mineral Hillside Greens (malachite, deep pine moss, golden-olive sunlit slopes)
        float macro_hill = value_noise(p * 0.085 + float2(17.3, 8.1));
        float patch_hill = value_noise(p * 0.36  + float2(4.7, 31.2));
        float sun_slope  = saturate(dot(geom_N, L));
        float warm_dry   = smoothstep(0.36, 0.78, macro_hill * 0.62 + patch_hill * 0.38);

        float3 pine_moss   = float3(0.115, 0.245, 0.158); // deep nephrite pine moss
        float3 malachite   = float3(0.168, 0.348, 0.228); // Song-dynasty Sichuan malachite
        float3 sunlit_oliv = float3(0.335, 0.385, 0.195); // warm golden-olive slope
        float3 mineral_och = float3(0.420, 0.355, 0.195); // subtle exposed ochre ridge

        float3 meadow_pig = lerp(pine_moss, malachite, patch_hill);
        meadow_pig = lerp(meadow_pig, sunlit_oliv, warm_dry * (0.42 + 0.44 * sun_slope));
        meadow_pig = lerp(meadow_pig, mineral_och, warm_dry * sun_slope * 0.26);

        // Preserve underlying high-res grass texture detail & luminance relief without neon lime saturation
        float grass_lum = dot(m_grass.albedo, float3(0.2126, 0.7152, 0.0722));
        float3 col_meadow = saturate(meadow_pig * clamp(grass_lum * 2.15, 0.62, 1.42));
        // Preserve delicate warm wildflower flecks on sunny meadows
        float flw_hint = saturate((m_grass.albedo.r - m_grass.albedo.g) * 2.6) * smoothstep(0.72, 0.92, geom_N.y);
        col_meadow = lerp(col_meadow, m_grass.albedo * 0.96, flw_hint * 0.60);

        // Sichuan tea terraces (deep jade tea rows + warm clay risers + contour brushwork)
        float shoot = smoothstep(0.52, 0.86, value_noise(p * 3.2));
        float contour = value_noise(float2(dot(p, float2(0.065, -0.043)), wp.y * 0.61 + macro_hill * 0.85));
        float3 tea_tread = lerp(float3(0.125, 0.325, 0.185), float3(0.275, 0.435, 0.215), shoot * 0.72 + contour * 0.28)
                         * clamp(grass_lum * 2.05, 0.74, 1.30);
        float3 tea_riser = float3(0.45, 0.34, 0.22) * (0.86 + m_rock.height * 0.28 + n_md * 0.14);
        float3 col_terrace = lerp(tea_riser, tea_tread, is_tea_hedge);
        col_meadow = lerp(col_meadow, saturate(col_terrace), terrace_zone);

        // 1B. Warm ochre packed-earth road verge with scattered gravel & creeping moss
        float gravel_n = value_noise(p * 9.5);
        float3 col_verge = lerp(float3(0.44, 0.34, 0.22), float3(0.54, 0.44, 0.30), gravel_n) * (0.88 + n_md * 0.20 + n_hi * 0.10);
        col_verge = lerp(col_verge, col_meadow * 0.90, smoothstep(0.46, 0.84, value_noise(p * 1.9)) * 0.32);

        // 1C. Qing flagstones + Tea Horse Road wagon-rut & footpath wear (abs(dx) ~ 0.62m)
        float is_ov = 1.0 - smoothstep(3.6, 4.8, length(p - float2(5.8, -17.0)));
        float is_sq = 1.0 - smoothstep(-0.5, 1.5, sq_sd);
        float3 stone_base = lerp(float3(0.58, 0.54, 0.45), float3(0.54, 0.52, 0.47), is_sq);
        stone_base = lerp(stone_base, float3(0.68, 0.63, 0.51), is_ov);
        float moss_seam = saturate((m_cobble.albedo.g - m_cobble.albedo.r) * 2.4) + (1.0 - smoothstep(0.15, 0.42, stone_h)) * verge_zone * 0.48;
        float3 col_stone = saturate(stone_base * m_cobble.albedo * 1.24);
        col_stone = lerp(col_stone, float3(0.22, 0.34, 0.20), saturate(moss_seam) * 0.38);

        // Paired dusty wagon ruts (abs(dx) ~ 0.62m) & central porter footpath along Tea Horse Road
        float road_zone = road_end * (1.0 - vault_mask) * smoothstep(-0.2, 2.2, sq_sd) * smoothstep(-0.2, 1.8, ov_sd);
        float rut_drift = (value_noise(float2(p.y * 0.22, 8.1)) - 0.5) * 0.10;
        float d_rut_abs = abs(signed_road - rut_drift);
        float rut_band  = 1.0 - smoothstep(0.045, 0.155 + aa * 0.5, abs(d_rut_abs - 0.62));
        float foot_band = 1.0 - smoothstep(0.10, 0.42 + aa * 0.5, d_rut_abs);
        float wear_pat  = 0.58 + 0.42 * value_noise(p * 0.47 + float2(31.7, 11.3));
        float road_wear = saturate(rut_band + foot_band * 0.34) * wear_pat * road_zone;
        float3 dust_col = lerp(float3(0.32, 0.25, 0.18), float3(0.48, 0.40, 0.29), value_noise(p * 5.7)) * lerp(1.0, 0.68, rain_wet);
        col_stone = lerp(col_stone, dust_col, road_wear * 0.44);

        // 1D. Chiseled fupicun mineral cliff rock
        float rock_t = saturate((wp.y - 3.5) / 9.5);
        float3 rock_tint = lerp(float3(0.25, 0.40, 0.40), float3(0.43, 0.47, 0.37), rock_t);
        float strata = lerp(
            value_noise(float2(wp.z * 0.42, wp.y * 1.45)),
            value_noise(float2(wp.x * 0.42, wp.y * 1.45)),
            abs(geom_N.z) / max(abs(geom_N.x) + abs(geom_N.z), 0.001)
        );
        float3 col_rock = rock_tint * lerp(float3(0.76, 0.86, 0.96), float3(1.12, 1.05, 0.92), smoothstep(0.26, 0.76, strata));
        col_rock = saturate(col_rock * lerp(float3(1.0, 1.0, 1.0), m_rock.albedo * 1.26, 0.80));
        float cliff_moss = smoothstep(0.36, 0.78, geom_N.y) * smoothstep(0.38, 0.72, value_noise(p * 0.45));
        col_rock = lerp(col_rock, col_rock * float3(0.64, 0.98, 0.62), cliff_moss * 0.54);

        // 1E. Damp riverbank shingle & submerged river pebbles
        float pebble_var = value_noise(p * 4.8);
        float3 col_bank = lerp(float3(0.24, 0.30, 0.30), float3(0.44, 0.42, 0.35), smoothstep(0.25, 0.78, pebble_var)) * lerp(0.82, 1.18, m_cobble.height);
        col_bank *= lerp(1.0, 0.62, saturate(w_submerged * 0.85 + 0.35));

        // Composite terrain albedo, normal, roughness, and cavity AO
        base_col = col_meadow * w_meadow + col_verge * w_verge + col_stone * w_stone + col_rock * w_rock + col_bank * w_bank;
        N = safe_normalize(m_grass.world_nrm * (w_meadow + w_verge) + m_cobble.world_nrm * (w_stone + w_bank) + m_rock.world_nrm * w_rock);
        mat_ao = saturate(m_grass.ao * (w_meadow + w_verge) + m_cobble.ao * (w_stone + w_bank) + m_rock.ao * w_rock);
        mat_ao *= (1.0 - 0.055 * rut_band * road_zone * w_stone);
        mat_rough = saturate(lerp(0.85, 0.64, w_stone) * (1.0 - w_bank * 0.35) * lerp(0.86, 1.14, m_cobble.roughness));
        mat_rough = lerp(mat_rough, 0.62, road_wear * w_stone * 0.45);

        // Capillary waterline & waterfall splash darkening on riverside rock/stone/bank
        float2 w_zones = eval_waterline_wetness(wp, geom_N);
        float wet_terrain_stone = max(w_zones.x, w_zones.y) * saturate(w_rock + w_bank + w_stone);
        if (wet_terrain_stone > 0.002) {
            float3 wet_abs = lerp(float3(0.56, 0.62, 0.64), float3(0.45, 0.53, 0.56), w_zones.x);
            base_col *= lerp(float3(1.0, 1.0, 1.0), wet_abs, wet_terrain_stone);
            float film_r = lerp(0.24, 0.18, max(w_zones.x, w_zones.y * 0.85));
            mat_rough = lerp(mat_rough, min(mat_rough, film_r), wet_terrain_stone);
            mat_ao *= (1.0 - 0.06 * wet_terrain_stone);
        }

        // Rain wetness & mirror-like standing puddles in flat flagstone hollows / mortar seams
        float flat_ground = smoothstep(0.76, 0.96, geom_N.y);
        float basin = value_noise(p * 0.46 + float2(1.7, 3.1));
        puddle = smoothstep(0.36, 0.66, basin + (1.0 - stone_h) * 0.34) * rain_wet * flat_ground * saturate(w_stone + w_verge * 0.45 + w_bank * 0.65);
        float rain_extra = saturate(rain_wet - wet_terrain_stone * 0.75);
        base_col *= (1.0 - rain_extra * 0.10 * (w_stone + w_rock + w_verge) - puddle * 0.28);
        mat_rough = lerp(mat_rough, 0.12, saturate(puddle + w_bank * 0.35 + rain_wet * 0.25 * w_stone));

        if (puddle > 0.01) {
            float rip_d = 1.0 - smoothstep(7.0, 24.0, dist);
            float2 rg = rain_ripple_grad(p, time, rain_now) * (puddle * rip_d * 1.15);
            float3 puddle_n = safe_normalize(lerp(geom_N, float3(0.0, 1.0, 0.0), 0.94) + float3(-rg.x, 0.0, -rg.y));
            N = safe_normalize(lerp(N, puddle_n, puddle * 0.94));
        }

        nrm_weight = lerp(0.22, 0.44, w_rock);
    }
    // =====================================================================
    // 2. PAINTED-ATLAS BOTANICAL FOLIAGE (512x512x4 fol_tex + fol_nrm)
    // =====================================================================
    else if (is_foliage_pass) {
        float species = mat_tag;
        fol_species = species;
        float layer = foliage_atlas_layer(species);
        float3 uvw = float3(fol_uv, layer);

        float4 ft = fol_tex.SampleGrad(fol_samp, uvw, dfol_dx, dfol_dy);
        float4 fn = fol_nrm.SampleGrad(fol_nrm_samp, uvw, dfol_dx, dfol_dy);
        fol_atlas_rgb = ft.rgb;

        // Derivative-sharpened alpha cutout (matches shadow.hlsl 0.42 cutoff cleanly)
        float alpha_fw = max(fwidth(ft.a), 0.14);
        float alpha = (ft.a - 0.42) / alpha_fw + 0.5;
        clip(alpha - 0.5);

        bool is_wildflower = (species >= 0.92);
        bool is_maple_fol  = (species >= 0.81 && species < 0.92);
        bool is_pine_fol   = (species >= 0.62 && species < 0.81);
        bool is_grass_tuft = (species < 0.38 || is_wildflower);

        // Combine painted branch/leaf pigment with per-vertex canopy AO & sunlit variation tint
        base_col = saturate(ft.rgb * input.color.rgb);

        // Delicate sunlit floral tip highlights on ground wildflower tufts (uv.y = 0 root -> 1 tip)
        if (is_wildflower) {
            float tip_w = smoothstep(0.50, 0.86, fol_uv.y);
            float fleck = smoothstep(0.45, 0.78, max(ft.r, ft.g));
            float3 floral_hi = lerp(float3(0.95, 0.90, 0.74), float3(0.96, 0.76, 0.38), 0.32);
            base_col = lerp(base_col, saturate(base_col * 0.45 + floral_hi * 0.68), 0.36 * tip_w * fleck);
        }

        // Soft canopy-biased two-sided normal gently perturbed by painted botanical normal map
        float3 fN = safe_normalize(lerp(geom_N, float3(0.0, 1.0, 0.0), 0.34));
        fN *= (dot(fN, V) < 0.0) ? -1.0 : 1.0;

        float det = dfol_dx.x * dfol_dy.y - dfol_dx.y * dfol_dy.x;
        float handed = (det < 0.0) ? -1.0 : 1.0;
        float3 fT = (dpdx * dfol_dy.y - dpdy * dfol_dx.y) * handed;
        float3 fB = (dpdy * dfol_dx.x - dpdx * dfol_dy.x) * handed;
        fT -= fN * dot(fN, fT);
        fB -= fN * dot(fN, fB);
        float fT2 = dot(fT, fT);
        float fB2 = dot(fB, fB);
        fT = (fT2 > 1e-12) ? (fT * rsqrt(fT2)) : float3(1.0, 0.0, 0.0);
        fB = (fB2 > 1e-12) ? (fB * rsqrt(fB2)) : float3(0.0, 0.0, 1.0);

        float2 fn_xy = (fn.rg * 2.0 - 1.0) * (0.52 * nrm_fade);
        float fn_z = sqrt(saturate(1.0 - dot(fn_xy, fn_xy)));
        N = safe_normalize(fN * fn_z + fT * fn_xy.x + fB * fn_xy.y);

        // Multiply indirect by foliage atlas AO (fn.a) + gentle ground root contact on meadow tufts
        float grass_root = is_grass_tuft ? lerp(0.76, 1.0, smoothstep(0.0, 0.40, fol_uv.y)) : 1.0;
        mat_ao = saturate(lerp(0.54, 1.0, fn.a) * grass_root);

        // Deep mineral-jade underside nuance on pine, bamboo & autumn maple crowns
        if (!is_grass_tuft) {
            float up_canopy = saturate(geom_N.y * 0.5 + 0.5);
            float under = 1.0 - smoothstep(0.22, 0.72, up_canopy);
            base_col *= lerp(float3(1.0, 1.0, 1.0), float3(0.84, 0.96, 1.04), under * 0.48);
        }

        // Scale backlit warm golden-jade / crimson-amber SSS translucency by fol_nrm.b
        float sss_map = saturate(fn.b);
        mat_rough = lerp(0.80, 0.54, sss_map);

        if (species < 0.38) {
            sss_weight = 0.94 * sss_map;
            sss_tint = lerp(base_col * 1.24, float3(0.92, 0.94, 0.36), 0.44);
        } else if (species < 0.62) {
            sss_weight = 0.90 * sss_map;
            sss_tint = lerp(base_col * 1.28, float3(0.82, 0.96, 0.38), 0.42);
        } else if (is_pine_fol) {
            sss_weight = 0.76 * sss_map;
            sss_tint = lerp(base_col * 1.24, float3(0.76, 0.94, 0.38), 0.40);
        } else if (is_maple_fol) {
            sss_weight = 0.98 * sss_map;
            sss_tint = base_col * float3(1.36, 1.16, 0.72) + float3(0.14, 0.05, 0.01);
        } else {
            // Ground wildflower meadow tufts (Layer 3): warm sunlit ivory-gold blossom translucency
            sss_weight = 0.92 * sss_map;
            sss_tint = lerp(base_col * 1.24, float3(0.98, 0.92, 0.66), 0.38);
        }

        // Strict outline suppression (normal.a = 0.06) so painted needles, maples & wildflowers stay airy!
        nrm_weight = 0.06;
    }
    // =====================================================================
    // 3. TRANSLUCENT STYLIZED RIVER WATER & WATERFALL CURTAINS (pass_mode ~ 4.0)
    // =====================================================================
    else if (is_water > 0.5) {
        is_fall_water = (mat_tag > 0.52f) ? 1.0f : (1.0f - smoothstep(0.35f, 0.72f, abs(geom_N.y)));
        if (is_fall_water > 0.5) {
            // "Flying Silk, Broken Jade" continuous vertical whitewater cascade
            float horiz_coord = input.world_pos.x * abs(geom_N.z) + input.world_pos.z * abs(geom_N.x);
            float h_du = dpdx.x * abs(geom_N.z) + dpdx.z * abs(geom_N.x);
            float h_dv = dpdy.x * abs(geom_N.z) + dpdy.z * abs(geom_N.x);
            float2 fall_uv = float2(horiz_coord * 0.44, (input.world_pos.y + time * 2.45) * 0.18);
            float3 f_tex = mat_tex.SampleGrad(mat_samp, float3(fall_uv, 1.0), float2(h_du * 0.44, dpdx.y * 0.18), float2(h_dv * 0.44, dpdy.y * 0.18)).rgb;

            float flow_y = input.world_pos.y + time * 4.45;
            float bend = value_noise(float2(horiz_coord * 1.45, flow_y * 0.36)) - 0.5;
            float fx = horiz_coord + bend * 0.14;

            float f_c = value_noise(float2(fx * 3.1, input.world_pos.y * 0.72 + time * 3.25));
            float f_u = value_noise(float2((fx + 0.07) * 3.1, input.world_pos.y * 0.72 + time * 3.25));
            float f_v = value_noise(float2(fx * 3.1, (input.world_pos.y + 0.07) * 0.72 + time * 3.25));
            float f_fibers = value_noise(float2(fx * 11.5, flow_y * 1.10));
            float f_lod = 1.0 - smoothstep(14.0, 44.0, dist);
            float f_fine = lerp(0.5, value_noise(float2(fx * 22.0 + 7.3, (input.world_pos.y + time * 5.6) * 1.85)), f_lod);

            float3 tang = safe_normalize(cross(float3(0.0, 1.0, 0.0), geom_N) + float3(0.0001, 0.0, 0.0));
            N = safe_normalize(geom_N + tang * ((f_c - f_u) * 2.1) + float3(0.0, (f_c - f_v) * 1.35, 0.0));

            float tex_lum = dot(f_tex, float3(0.25, 0.50, 0.25));
            float silk_streaks = smoothstep(0.32, 0.76, f_fibers * 0.46 + f_fine * 0.24 + f_c * 0.20 + tex_lum * 0.16);
            float lip_aerate   = (1.0 - smoothstep(0.02, 0.16, saturate(input.uv.y))) * smoothstep(0.001, 0.02, input.uv.y + input.uv.x);
            float plunge_boost = 1.0 - smoothstep(-0.35, 1.45, input.world_pos.y);
            water_foam = saturate(max(silk_streaks * 0.88 + lip_aerate * 0.45, plunge_boost * 0.78));

            float3 jade_core = float3(0.11, 0.42, 0.42);
            float3 white_silk = lerp(float3(0.76, 0.91, 0.90), float3(0.97, 1.00, 0.98), water_foam);
            base_col = lerp(lerp(jade_core, base_col, 0.38), white_silk, water_foam * 0.88);
            water_alpha = is_water_pass ? lerp(0.62, 0.95, water_foam) : 1.0;
            mat_rough = 0.22;
        } else {
            // Translucent depth-absorbing jade river water with organic foam dissolution & shallow caustics
            float2 p = input.world_pos.xz;
            float2 flow_dir = safe_normalize2(float2(1.0, cos(p.x * 0.09) * 0.144));

            bool has_water_uv = (input.uv.x > 0.0005 || input.uv.y > 0.0005);
            float rz = river_center_z(p.x);
            float fallback_depth = 1.65 * saturate(1.0 - abs(p.y - rz) / 6.6);
            float depth_m = has_water_uv ? max(input.uv.x, 0.0) : fallback_depth;
            float prox_foam = has_water_uv ? saturate(input.uv.y) : smoothstep(4.6, 6.4, abs(p.y - rz));
            water_depth_m = depth_m;

            float rip_fade = 1.0 - smoothstep(26.0, 74.0, dist);
            float h_c = water_height_flow(p, flow_dir, time);
            float h_x = water_height_flow(p + float2(0.06, 0.0), flow_dir, time);
            float h_z = water_height_flow(p + float2(0.0, 0.06), flow_dir, time);
            float2 w_grad = float2(h_x - h_c, h_z - h_c) * (3.5 * rip_fade);
            float rain_rip_fade = 1.0 - smoothstep(9.0, 28.0, dist);
            w_grad += rain_ripple_grad(p, time, rain_now) * (0.95 * rain_rip_fade);
            N = safe_normalize(geom_N + float3(-w_grad.x, 0.0, -w_grad.y));

            // Depth-driven Beer-Lambert absorption: crystal shallow jade -> deep emerald-teal
            float shallow_t = 1.0 - exp(-max(depth_m, 0.0) * 1.12);
            float3 col_shallow = float3(0.24, 0.65, 0.56);
            float3 col_mid     = float3(0.09, 0.42, 0.44);
            float3 col_deep    = float3(0.025, 0.170, 0.240);
            float3 water_body  = lerp(col_shallow, col_mid, smoothstep(0.0, 0.52, shallow_t));
            water_body         = lerp(water_body, col_deep, smoothstep(0.42, 0.96, shallow_t));

            float2 r_uv1 = p * 0.20 - flow_dir * (time * 0.12);
            float2 r_uv5 = p * 0.30 + float2(-time * 0.07, time * 0.05);
            float3 r_tex1 = mat_tex.SampleGrad(mat_samp, float3(r_uv1, 1.0), dpdx.xz * 0.20, dpdy.xz * 0.20).rgb;
            float3 r_tex5 = mat_tex.SampleGrad(mat_samp, float3(r_uv5, 5.0), dpdx.xz * 0.30, dpdy.xz * 0.30).rgb;
            float shimmer = (dot(r_tex1, float3(0.3, 0.4, 0.3)) + dot(r_tex5, float3(0.3, 0.5, 0.2))) * 0.5;
            water_body = saturate(water_body * lerp(0.88, 1.14, shimmer));

            // Organic 3-scale painterly noise dissolution on shoreline, pier & boulder foam (zero hard rims!)
            float foam_n = value_noise(p * 2.4 - flow_dir * (time * 0.88));
            float foam_f = value_noise(p * 7.2 - flow_dir * (time * 1.55));
            float foam_m = lerp(0.5, value_noise(p * 14.5 - flow_dir * (time * 2.05)), rip_fade);
            float dissolve = foam_n * 0.54 + foam_f * 0.32 + foam_m * 0.14;
            float edge_warp = (dissolve - 0.5) * 0.46;
            float lace_mask = lerp(0.30, 1.0, smoothstep(0.22, 0.75, dissolve));

            float shore_core = smoothstep(0.35, 0.92, prox_foam + edge_warp) * lace_mask;
            float ring_wave  = sin(prox_foam * 17.0 + time * 2.35 + foam_n * 4.5) * 0.5 + 0.5;
            float shore_lace = smoothstep(0.12, 0.70, prox_foam) * smoothstep(0.50, 0.86, ring_wave * 0.55 + foam_f * 0.32 + foam_m * 0.18);
            float base_lum   = dot(input.color.rgb, float3(0.299, 0.587, 0.114));
            float pool_ring  = smoothstep(0.62, 0.86, base_lum) * lerp(0.45, 1.0, smoothstep(0.24, 0.74, dissolve));
            float crest_foam = smoothstep(0.70, 0.89, h_c + (foam_f - 0.5) * 0.18) * 0.28 * lace_mask;
            water_foam = saturate(max(max(shore_core * 0.84, shore_lace * 0.68), max(pool_ring * 0.82, crest_foam)));

            // Enhanced painterly Fresnel sky gradient + silhouetted mountain reflection band (grazing NaN-safe)
            float3 R = reflect(-V, N);
            float nv_w = saturate(dot(N, V));
            float fresnel_phys = 0.0204 + 0.9796 * pow5(1.0 - nv_w);
            float fresnel = min(0.90, fresnel_phys + 0.085 * (1.0 - smoothstep(0.08, 0.58, nv_w)));
            water_fresnel = fresnel;
            float3 env_refl = eval_river_reflected_env(R, L, daylight);
            float refl_w = saturate(0.11 + 0.76 * fresnel) * (1.0 - water_foam * 0.86);
            if (style_mode >= 0.5 && style_mode < 1.5) refl_w *= 0.55;
            else if (style_mode >= 1.5) refl_w *= 0.70;

            float3 foam_pigment = lerp(float3(0.40, 0.56, 0.60), float3(0.86, 0.93, 0.89), daylight);
            base_col = lerp(water_body, env_refl, refl_w);
            base_col = lerp(base_col, foam_pigment, water_foam * 0.78);

            float shore_feather = smoothstep(0.0, 0.065, depth_m);
            float base_alpha = lerp(0.24, 0.90, shallow_t) * lerp(0.52, 1.0, shore_feather);
            water_alpha = is_water_pass
                ? clamp(base_alpha + fresnel * 0.34 + water_foam * 0.42, 0.18, 0.94)
                : 1.0;
            mat_rough = 0.14;
        }
        nrm_weight = 0.0;
    }
    // =====================================================================
    // 4. STANDARD OPAQUE WORLD / ARCHITECTURE / CHARACTERS / TEAWARE (pass_mode ~ 0.0)
    // =====================================================================
    else if (is_matte > 0.5) {
        float green_dom = base_col.g - max(base_col.r, base_col.b);
        float foliage_w = smoothstep(0.015, 0.06, green_dom);
        if (foliage_w > 0.5) {
            MatSample mf = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 5.0, 0.36, 0.42 * nrm_fade);
            float meadow_mask = smoothstep(0.65, 0.90, geom_N.y) * smoothstep(0.36, 0.44, base_col.g);
            float flower_hint = saturate((mf.albedo.r - mf.albedo.g) * 2.8) * meadow_mask;
            // Harmonize solid shrub/bush greens toward rich malachite (zero neon lime)
            float3 calmed_base = lerp(base_col, float3(base_col.r * 0.96, base_col.g * 0.89, base_col.b * 1.06), 0.35);
            float3 leafy = calmed_base * mf.albedo * 1.15;
            leafy = lerp(leafy, mf.albedo * 0.96, flower_hint * 0.65);
            base_col = saturate(lerp(calmed_base, leafy, 0.72));
            N = mf.world_nrm;
            mat_ao = lerp(1.0, mf.ao, 0.75);
            mat_rough = 0.68;
            sss_weight = 0.55;
            sss_tint = float3(0.76, 0.92, 0.30);
            nrm_weight = 0.10;
        } else {
            // Detect human skin (faces & 1st-person brewing hands) vs unglazed Yixing zisha clay vs dyed silk robes vs plaster
            skin_mask = smoothstep(0.14, 0.28, base_col.r - base_col.b)
                      * smoothstep(0.08, 0.18, base_col.r - base_col.g)
                      * smoothstep(0.06, 0.14, base_col.g - base_col.b)
                      * smoothstep(0.55, 0.72, base_col.r)
                      * (1.0 - smoothstep(0.26, 0.38, base_col.r - base_col.g))
                      * (1.0f - step(0.02f, mat_tag));
            is_zisha_clay = smoothstep(0.20, 0.30, base_col.r) * (1.0 - smoothstep(0.48, 0.58, base_col.r))
                          * smoothstep(0.09, 0.18, base_col.r - base_col.b)
                          * smoothstep(0.06, 0.15, base_col.r - base_col.g)
                          * (1.0 - skin_mask)
                          * (1.0 - smoothstep(2.6, 5.2, dist))
                          * smoothstep(0.002, 0.012, nrm_curv);
            float chroma_sat = max(base_col.r, max(base_col.g, base_col.b)) - min(base_col.r, min(base_col.g, base_col.b));
            silk_mask = smoothstep(0.07, 0.16, chroma_sat) * (1.0 - skin_mask) * (1.0 - is_zisha_clay) * smoothstep(0.002, 0.014, nrm_curv);

            float plaster_nrm_s = lerp(lerp(0.46, 0.16, skin_mask), 0.28, is_zisha_clay) * nrm_fade;
            MatSample mp = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 0.0, lerp(0.52, 2.80, is_zisha_clay), plaster_nrm_s);
            base_col = saturate(lerp(base_col, base_col * mp.albedo * 1.10, lerp(lerp(0.58, 0.22, skin_mask), 0.34, is_zisha_clay)));
            if (is_zisha_clay > 0.05) {
                // Fine unglazed Yixing iron-mica satin clay micro-grain (footprint-faded, zero shimmer!)
                float grain_fade = 1.0 - smoothstep(0.0012, 0.0045, px_footprint);
                float clay_grain = (hash21(floor(input.local_pos.xz * 420.0 + input.local_pos.y * 310.0)) - 0.5) * grain_fade;
                base_col = saturate(base_col * (1.0 + clay_grain * 0.09 * is_zisha_clay));
            }
            N = mp.world_nrm;
            mat_ao = lerp(1.0, mp.ao, lerp(0.65, 0.30, max(skin_mask, is_zisha_clay * 0.6)));
            mat_rough = lerp(lerp(0.70, 0.90, mp.roughness), 0.56, skin_mask);
            mat_rough = lerp(mat_rough, lerp(0.54, 0.66, mp.roughness), is_zisha_clay);
            mat_rough = lerp(mat_rough, 0.62, silk_mask * 0.65);
            mat_F0 = lerp(float3(0.028, 0.029, 0.032), float3(0.038, 0.032, 0.028), skin_mask);
            mat_F0 = lerp(mat_F0, float3(0.036, 0.033, 0.030), is_zisha_clay);
            nrm_weight = lerp(0.78, 0.96, is_zisha_clay);
        }
    } else if (is_rock > 0.5) {
        MatSample mr = sample_triplanar_dual(input.world_pos, dpdx, dpdy, geom_N, 1.0, 0.20, 0.80 * nrm_fade, 1.0, 0.62);
        float3 rp = input.world_pos;
        float strata = lerp(
            value_noise(float2(rp.z * 0.42, rp.y * 1.45)),
            value_noise(float2(rp.x * 0.42, rp.y * 1.45)),
            abs(geom_N.z) / max(abs(geom_N.x) + abs(geom_N.z), 0.001)
        );
        float3 strata_col = lerp(base_col * float3(0.76, 0.85, 0.94), base_col * float3(1.10, 1.06, 0.95), smoothstep(0.28, 0.74, strata));
        base_col = saturate(lerp(strata_col, strata_col * mr.albedo * 1.24, 0.78));
        float cliff_moss = smoothstep(0.28, 0.76, geom_N.y) * smoothstep(0.40, 0.70, value_noise(rp.xz * 0.48));
        base_col = lerp(base_col, base_col * float3(0.64, 0.98, 0.62), cliff_moss * 0.48);

        // Capillary waterline wetness & waterfall splash rock darkening (roughness -> 0.18!)
        float2 w_zones = eval_waterline_wetness(rp, geom_N);
        float wet_rock = max(w_zones.x, w_zones.y);
        float3 wet_abs = lerp(float3(0.54, 0.61, 0.64), float3(0.44, 0.52, 0.56), w_zones.x);
        base_col *= lerp(float3(1.0, 1.0, 1.0), wet_abs, wet_rock);
        float rain_ex = saturate(rain_wet - wet_rock * 0.75);
        base_col *= (1.0 - rain_ex * 0.14);

        N = mr.world_nrm;
        mat_ao = mr.ao * (1.0 - 0.06 * wet_rock);
        float dry_r = lerp(0.62, 0.88, mr.roughness);
        float wet_r = lerp(0.24, 0.18, max(w_zones.x, w_zones.y * 0.85));
        mat_rough = lerp(lerp(dry_r, 0.34, rain_wet * 0.65), wet_r, wet_rock);
        nrm_weight = 0.45;
    } else if (is_cobble > 0.5) {
        MatSample mc = sample_triplanar_dual(input.world_pos, dpdx, dpdy, geom_N, 2.0, 0.32, 0.76 * nrm_fade, 1.0, 0.38);
        float moss_hint = saturate((mc.albedo.g - mc.albedo.r) * 2.8);
        float3 cobble_lit = lerp(base_col * mc.albedo * 1.22, mc.albedo * float3(0.76, 0.88, 0.70), moss_hint * 0.36);
        base_col = saturate(lerp(base_col, cobble_lit, 0.82));
        N = mc.world_nrm;
        mat_ao = mc.ao;

        // Capillary waterline wetness on stone bridge piers & riverside masonry
        float2 w_zones = eval_waterline_wetness(input.world_pos, geom_N);
        float wet_pier = max(w_zones.x, w_zones.y);
        if (wet_pier > 0.002) {
            float3 wet_abs = lerp(float3(0.54, 0.61, 0.64), float3(0.45, 0.53, 0.56), w_zones.x);
            base_col *= lerp(float3(1.0, 1.0, 1.0), wet_abs, wet_pier);
            mat_ao *= (1.0 - 0.06 * wet_pier);
        }

        float p_noise = value_noise(input.world_pos.xz * 0.48 + float2(1.7, 3.1));
        float flat_stone = smoothstep(0.60, 0.88, geom_N.y);
        puddle = smoothstep(0.36, 0.66, p_noise + (1.0 - mc.height) * 0.32) * rain_wet * flat_stone;
        float rain_ex = saturate(rain_wet - wet_pier * 0.75);
        base_col *= (1.0 - 0.10 * rain_ex - 0.28 * puddle);
        mat_rough = lerp(lerp(0.52, 0.78, mc.roughness), 0.12, saturate(puddle + rain_wet * 0.35));
        mat_rough = lerp(mat_rough, min(mat_rough, 0.18), wet_pier);
        if (puddle > 0.01) {
            float rip_d = 1.0 - smoothstep(7.0, 24.0, dist);
            float2 rg = rain_ripple_grad(input.world_pos.xz, time, rain_now) * (puddle * rip_d * 1.15);
            float3 pn = safe_normalize(lerp(geom_N, float3(0.0, 1.0, 0.0), 0.94) + float3(-rg.x, 0.0, -rg.y));
            N = safe_normalize(lerp(N, pn, puddle * 0.94));
        }
        nrm_weight = 0.52;
    } else if (is_wood > 0.5) {
        // Hand-rubbed oiled walnut & chestnut timber finish + capillary waterline on river piers
        MatSample mw = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 3.0, 1.45, 0.60 * nrm_fade);
        float raised = smoothstep(0.42, 0.78, mw.height);
        float pore   = 1.0 - smoothstep(0.18, 0.43, mw.height);
        float3 wood_tex = mw.albedo * lerp(float3(1.0, 1.0, 1.0), float3(0.84, 0.80, 0.78), pore) * (0.96 + 0.08 * raised);
        base_col = saturate(lerp(base_col, base_col * wood_tex * 1.18, 0.72));

        float2 w_zones = eval_waterline_wetness(input.world_pos, geom_N);
        float wet_wood = max(w_zones.x * 0.75, w_zones.y);
        base_col *= lerp(float3(1.0, 1.0, 1.0), float3(0.52, 0.54, 0.55), wet_wood);

        N = mw.world_nrm;
        mat_ao = mw.ao * (1.0 - 0.05 * wet_wood);
        float oil_rough = lerp(0.56, 0.32, raised) + 0.09 * pore + 0.08 * (1.0 - mw.ao);
        mat_rough = clamp(lerp(lerp(0.34, 0.58, mw.roughness), oil_rough, 0.65) - rain_wet * 0.08, 0.24, 0.78);
        mat_rough = lerp(mat_rough, min(mat_rough, 0.20), wet_wood);
        mat_F0 = float3(0.052, 0.044, 0.034);
        nrm_weight = 0.78;
    } else if (is_glazed > 0.5) {
        // Distinct tactile craft: vitreous Jingdezhen celadon/ivory porcelain vs matte-satin Yixing collar vs iron & brass
        MatSample mg = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 7.0, 4.40, 0.44 * nrm_fade);
        base_col = saturate(lerp(base_col, base_col * mg.albedo * 1.08, 0.58));
        N = mg.world_nrm;
        mat_ao = lerp(1.0, mg.ao, 0.65);

        float is_brass     = smoothstep(0.28, 0.48, base_col.r - base_col.b) * smoothstep(0.55, 0.75, base_col.r) * smoothstep(0.45, 0.65, base_col.g);
        float is_porcelain = smoothstep(0.70, 0.88, dot(base_col, float3(0.33, 0.34, 0.33)));
        float is_celadon   = smoothstep(0.03, 0.14, base_col.g - base_col.r) * smoothstep(0.35, 0.58, base_col.g) * (1.0 - is_brass);
        float is_cobalt    = smoothstep(0.10, 0.26, base_col.b - base_col.r) * smoothstep(0.30, 0.52, base_col.b) * (1.0 - is_brass);
        is_fine_glaze      = saturate(max(is_porcelain, max(is_celadon, is_cobalt)));
        float is_zisha_rim = smoothstep(0.06, 0.16, base_col.r - base_col.b) * (1.0 - smoothstep(0.36, 0.52, base_col.r)) * (1.0 - is_brass);
        is_zisha_clay      = is_zisha_rim;

        // Crisp glassy glaze (0.14..0.22) on celadon/porcelain vs broad burnished satin (0.48..0.62) on Yixing clay
        mat_rough = lerp(lerp(0.34, 0.46, mg.roughness), lerp(0.14, 0.22, mg.roughness), is_fine_glaze);
        mat_rough = lerp(mat_rough, lerp(0.48, 0.62, mg.roughness), is_zisha_rim);
        mat_rough = lerp(mat_rough, lerp(0.22, 0.36, mg.roughness), is_brass);

        mat_F0 = lerp(float3(0.055, 0.058, 0.062), float3(0.048, 0.052, 0.056), is_fine_glaze);
        mat_F0 = lerp(mat_F0, float3(0.034, 0.031, 0.029), is_zisha_rim);
        mat_F0 = lerp(mat_F0, float3(0.86, 0.62, 0.25), is_brass);
        metallic_dim = lerp(1.0, 0.30, is_brass);
        nrm_weight = 1.00;
    } else if (is_roof > 0.5) {
        MatSample mrf = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 4.0, 0.38, 0.80 * nrm_fade);
        base_col = saturate(lerp(base_col, base_col * mrf.albedo * 1.24, 0.84));
        N = mrf.world_nrm;
        mat_ao = mrf.ao;
        roof_ridge_h = mrf.height;
        float wet_tile_r = lerp(0.26, 0.17, mrf.height);
        mat_rough = lerp(lerp(0.52, 0.76, mrf.roughness), wet_tile_r, rain_wet * 0.78);
        mat_F0 = lerp(float3(0.036, 0.038, 0.042), float3(0.052, 0.058, 0.068), rain_wet);
        base_col *= (1.0 - rain_wet * 0.12);
        nrm_weight = 0.78;
    } else if (is_bamboo > 0.5) {
        MatSample mb = sample_triplanar_pbr(input.world_pos, dpdx, dpdy, geom_N, 6.0, 1.28, 0.66 * nrm_fade);
        base_col = saturate(lerp(base_col, base_col * mb.albedo * 1.26, 0.78));
        N = mb.world_nrm;
        mat_ao = mb.ao;
        mat_rough = lerp(0.46, 0.68, mb.roughness);
        nrm_weight = 0.68;
    } else if (is_emissive > 0.5 || is_mist > 0.5) {
        nrm_weight = 0.0;
    }

    // =====================================================================
    // 5. GOSSAMER CURL-NOISE TRANSLUCENT STEAM / CHIMNEY SMOKE / SPRAY (pass_mode ~ 3.0)
    // =====================================================================
    if (is_mist > 0.5) {
        bool has_uv = (dot(input.uv, input.uv) > 1e-6);
        float h = has_uv ? saturate(input.uv.y) : saturate(input.local_pos.y);

        float curv_t = smoothstep(0.004, 0.022, nrm_curv);
        float facing = abs(dot(geom_N, V));
        float edge_u = has_uv ? (1.0 - smoothstep(0.14, 0.96, abs(input.uv.x * 2.0 - 1.0))) : 1.0;
        float ribbon_fade = edge_u * smoothstep(0.06, 0.44, facing);
        float tube_fade   = smoothstep(0.05, 0.72, facing);
        float radial_fade = lerp(ribbon_fade, tube_fade, curv_t);

        float vert_fade = has_uv
            ? (smoothstep(0.0, 0.16, h) * (1.0 - smoothstep(0.36, 1.0, h)))
            : 1.0;

        float2 w_shift = wind_params.xy * (wind_params.z * 0.25 * time);
        float2 st_uv = has_uv
            ? float2(input.uv.x * 3.6 + input.world_pos.x * 0.8 + input.world_pos.z * 0.8, h * 3.4 - time * 0.85) + w_shift * 0.25
            : float2(input.world_pos.x * 0.28 + input.world_pos.z * 0.22 - time * 0.16, input.world_pos.y * 0.55 - time * 0.28) + w_shift * 0.4;
        float2 ce = float2(0.065, 0.0);
        float2 curl = float2(
            value_noise(st_uv + ce.yx) - value_noise(st_uv - ce.yx),
            value_noise(st_uv - ce.xy) - value_noise(st_uv + ce.xy)
        ) * 4.4;
        float2 wp_s = st_uv + curl * 0.34;
        float w1 = value_noise(wp_s * 1.15);
        float w2 = value_noise(wp_s * 2.45 + float2(3.7, -time * 0.48));
        float w3 = value_noise(wp_s * 5.20 + float2(-2.3, -time * 0.82));
        float density = w1 * 0.52 + w2 * 0.32 + w3 * 0.16;
        float wisp = smoothstep(0.28, 0.80, density);

        float peak_a = is_steam_pass ? 0.44 : 0.34;
        float steam_alpha = saturate(wisp * radial_fade * vert_fade * peak_a * input.flags.z);

        float back_align = saturate(dot(V, -L));
        float back_s = (back_align * back_align * back_align) * smoothstep(-0.04, 0.18, L.y);
        float3 pt_diff, pt_spec, pt_wrefl;
        eval_12_lanterns(input.world_pos, geom_N, V, float3(0.03, 0.03, 0.03), 0.9, 0.0, 0.0, pt_diff, pt_spec, pt_wrefl);

        float3 ivory_steam = lerp(float3(0.84, 0.88, 0.88), float3(0.98, 0.94, 0.85), 0.55);
        float3 steam_col = lerp(ivory_steam, base_col, 0.42) * (0.62 + 0.42 * saturate(sun_color.a));
        steam_col += sun_color.rgb * (back_s * 0.42 * sun_color.a) + pt_diff * 0.48;
        steam_col = lerp(steam_col, fog_color.rgb * 1.04, is_steam_pass ? 0.18 : 0.48);

        float dist_fog_m = saturate((dist - fog_params.x) / max(fog_params.y - fog_params.x, 1.0));
        float h_fac_m = exp(-max(input.world_pos.y - fog_params.z, 0.0) * max(fog_params.w, 0.12));
        float fog_m = saturate(dist_fog_m * (0.76 + 0.24 * h_fac_m) * fog_color.a);

        if (style_mode >= 0.5 && style_mode < 1.5) {
            float l = dot(steam_col, float3(0.299, 0.587, 0.114));
            steam_col = lerp(float3(0.10, 0.12, 0.14), float3(0.94, 0.91, 0.84), smoothstep(0.05, 0.95, l));
        } else {
            steam_col = lerp(steam_col, fog_color.rgb, fog_m);
        }

        out_ps.color  = float4(max(steam_col, 0.0), steam_alpha);
        out_ps.normal = float4(geom_N * 0.5 + 0.5, 0.0);
        return out_ps;
    }

    // =====================================================================
    // 6. DIRECTIONAL MINERAL-PIGMENT LIGHTING + 4096 PCF + CLOUD SHADOWS + 12 LANTERNS
    // =====================================================================
    float ndl_geom = dot(geom_N, L);
    float ndl_cos  = dot(N, L);
    float shadow_lit_f = (is_emissive > 0.5) ? 1.0 : sample_shadow_pcf(input.shadow_pos, input.shadow_normal, ndl_geom, input.sv_pos.xy, is_foliage_pass);
    float3 cloud_shadow = (is_emissive > 0.5) ? float3(1.0, 1.0, 1.0) : eval_cloud_shadow(input.world_pos, L, time, daylight, rain_now);

    // Painterly wrapped diffuse (softer wrap on foliage and skin)
    float wrap_amt = is_foliage_pass ? 0.42 : lerp(0.22, 0.36, skin_mask);
    float wrapped  = saturate((ndl_cos + wrap_amt) / (1.0 + wrap_amt) + brushwork * 0.030);
    float direct_term = 0.0;
    if (style_mode < 0.5) {
        float soft_s = smoothstep(0.04, 0.96, wrapped);
        direct_term = lerp(wrapped, soft_s, 0.28) * shadow_lit_f;
    } else if (style_mode < 1.5) {
        float ndl_sh = lerp(wrapped * 0.38, wrapped, shadow_lit_f);
        direct_term = smoothstep(0.14, 0.86, ndl_sh);
    } else {
        float ndl_sh = lerp(wrapped * 0.42, wrapped, shadow_lit_f);
        float d = (bayer4x4(input.sv_pos.xy) - 0.5) * 0.18;
        float v = saturate(ndl_sh + d);
        float q = min(floor(v * 3.0), 2.0) / 2.0;
        direct_term = lerp(q, ndl_sh, 0.40 * night_wb);
    }

    float3 dapple = (is_foliage_pass || sss_weight > 0.4) ? eval_foliage_dapple(input.world_pos, time) : float3(1.0, 1.0, 1.0);

    // Cool azurite-malachite sky hemisphere + warm sunlit earth bounce under eaves
    float hemi = saturate(N.y * 0.5 + 0.5);
    float horiz_b = 4.0 * hemi * (1.0 - hemi);
    float3 cool_sky = lerp(shadow_color.rgb, float3(0.46, 0.68, 0.88), 0.32 * daylight);
    float3 jade_mid = lerp(cool_sky, float3(0.50, 0.72, 0.64), 0.24 * daylight);
    float3 warm_earth = lerp(cool_sky * float3(0.92, 0.82, 0.74), float3(0.62, 0.48, 0.34), 0.42 * daylight * (1.0 - rain_wet * 0.6));
    float3 hemi_fill = lerp(warm_earth, cool_sky, hemi);
    hemi_fill = lerp(hemi_fill, jade_mid, horiz_b * 0.35);

    float ao_indirect = lerp(0.56, 1.0, mat_ao);
    float3 ambient_lit = hemi_fill * (shadow_color.a * 1.12) * ao_indirect;

    float3 sun_warmth = (style_mode < 0.5) ? lerp(float3(1.0, 1.0, 1.0), float3(1.08, 1.02, 0.89), daylight * 0.55) : float3(1.0, 1.0, 1.0);
    float3 key_lit = sun_color.rgb * sun_color.a * sun_warmth * dapple * cloud_shadow * direct_term * lerp(0.84, 1.0, mat_ao);

    // Backlit Foliage Subsurface Translucency (SSS) scaled by fol_nrm.b
    float3 sss_lit = float3(0.0, 0.0, 0.0);
    if (sss_weight > 0.001 && daylight > 0.001) {
        float align = saturate(dot(V, -L));
        float a2 = align * align;
        float a4 = a2 * a2;
        float phase = 0.16 + 0.50 * a4 + 0.34 * a4 * a4;
        float back_facing = saturate(-dot(geom_N, L) * 0.55 + 0.55);
        float sss_style = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.15 : 0.45);
        sss_lit = sss_tint * sun_color.rgb * sun_color.a * cloud_shadow
                * (sss_weight * phase * back_facing * daylight * shadow_lit_f * sss_style * lerp(1.0, 0.82, rain_wet) * 0.88);
    }

    // Warm Skin Subsurface Scatter along the shadow terminator (faces & 1st-person hands)
    float3 skin_sss = float3(0.0, 0.0, 0.0);
    if (skin_mask > 0.01) {
        float term_band = smoothstep(-0.35, 0.25, ndl_cos) * (1.0 - smoothstep(0.15, 0.72, ndl_cos));
        skin_sss = float3(0.28, 0.10, 0.045) * sun_color.rgb * sun_color.a * cloud_shadow * (term_band * skin_mask * shadow_lit_f * 0.85);
    }

    // Directional Specular + Subtle Silk Sheen on Robes
    float ndv = saturate(dot(N, V));
    float3 H = safe_normalize(L + V);
    float ndh = saturate(dot(N, H));
    float3 dir_spec = float3(0.0, 0.0, 0.0);
    if (is_water > 0.5) {
        float w_tight = pow(max(ndh, 1e-5), 240.0) * 2.50;
        float w_halo  = pow(max(ndh, 1e-5), 36.0) * 0.28;
        float foam_atten = 1.0 - water_foam * (1.0 - 0.25 * is_fall_water);
        float w_spec = (w_tight * (1.0 - water_foam) + w_halo * foam_atten) * max(sun_color.a, 0.10) * shadow_lit_f;
        float3 glint_tint = lerp(sun_color.rgb, float3(1.00, 0.95, 0.82), 0.38);
        dir_spec = glint_tint * cloud_shadow * w_spec;
    } else if (!is_foliage_pass && is_emissive < 0.5) {
        float3 spec_brdf = craft_spec(N, V, L, mat_F0, mat_rough);
        float spec_style = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.25 : 0.55);
        dir_spec = spec_brdf * sun_color.rgb * sun_color.a * cloud_shadow * shadow_lit_f * spec_style;
        float glaze_rim_w = lerp(is_glazed * 0.09, 0.17, is_fine_glaze) * (1.0 - is_zisha_clay * 0.72) + puddle * 0.14;
        float rim_glaze = pow5(1.0 - ndv) * glaze_rim_w * (sun_color.a + 0.25) * spec_style;
        dir_spec += lerp(float3(0.78, 0.90, 1.00), sun_color.rgb, 0.42) * rim_glaze;
        if (silk_mask > 0.01) {
            float silk_rim = pow(max(1.0 - ndv, 1e-5), 3.2) * (0.28 + 0.72 * saturate(ndl_cos + 0.35));
            float3 silk_col = lerp(base_col, float3(1.0, 0.96, 0.90), 0.35);
            dir_spec += silk_col * (silk_rim * silk_mask * (0.14 * sun_color.a * shadow_lit_f + 0.05) * spec_style);
        }
    }

    // Evaluate all 12 Dynamic Lantern & Brazier Point Lights (river trails on water; mirror reflections on puddles)
    float is_river_water = is_water * (1.0 - is_fall_water);
    float3 pt_diff, pt_spec, pt_water_refl;
    eval_12_lanterns(input.world_pos, N, V, mat_F0, mat_rough, puddle, is_river_water, pt_diff, pt_spec, pt_water_refl);

    // Subtle warm lantern skin-wrap glow near teahouse & counter braziers
    if (skin_mask > 0.01) {
        skin_sss += float3(0.24, 0.09, 0.03) * pt_diff * (skin_mask * 0.32);
    }

    float3 col = base_col * metallic_dim * (ambient_lit + key_lit + pt_diff)
               + sss_lit
               + skin_sss
               + dir_spec
               + pt_spec
               + pt_water_refl * is_river_water * (1.0 - water_foam * 0.84) * lerp(0.32, 1.0, water_fresnel);

    // Cool moonlit blue-silver rim sheen on wet Qing clay wa roof tiles, wet stone & wet pine needles at night
    if (night_wb > 0.05 && rain_wet > 0.04) {
        if (is_roof > 0.5) {
            col += eval_moonlit_wet_rim(N, V, L, night_wb, rain_wet, shadow_lit_f, style_mode, 0.19, 52.0) * lerp(0.45, 1.25, roof_ridge_h);
        } else if (is_cobble > 0.5) {
            col += eval_moonlit_wet_rim(N, V, L, night_wb, rain_wet, shadow_lit_f, style_mode, 0.068, 28.0);
        } else if (is_foliage_pass && fol_species >= 0.62 && fol_species < 0.81) {
            col += eval_moonlit_wet_rim(N, V, L, night_wb, rain_wet, shadow_lit_f, style_mode, 0.050, 34.0);
        }
    }

    // Restrained warm golden-hour solar rim accent on sunlit silhouettes (clear dusk only)
    float golden_rim_w = daylight * smoothstep(0.30f, 0.55f, sun_dir.w) * (1.0f - smoothstep(0.57f, 0.63f, sun_dir.w)) * (1.0f - smoothstep(0.08f, 0.58f, rain_now));
    if (golden_rim_w > 0.002 && is_water < 0.5 && is_emissive < 0.5 && style_mode < 0.5) {
        float g_rim_b = 1.0 - ndv;
        float g_rim = (g_rim_b * g_rim_b * g_rim_b) * smoothstep(-0.08, 0.42, ndl_cos);
        col += float3(1.00, 0.62, 0.28) * (g_rim * golden_rim_w * shadow_lit_f * 0.085);
    }

    // Underwater Sunlit Riverbed Caustics (submerged riverbed terrain & shallow translucent water < 1.35m)
    float caustic_dist_fade = 1.0 - smoothstep(20.0, 40.0, dist);
    float caustic_style = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.22 : 0.45);
    [branch]
    if (daylight > 0.01 && caustic_dist_fade > 0.005 && shadow_lit_f > 0.01) {
        if (is_terrain_pass && input.world_pos.y < -0.35) {
            float bed_depth = -0.35 - input.world_pos.y;
            float r_dist = abs(input.world_pos.z - river_center_z(input.world_pos.x));
            if (bed_depth > 0.0 && bed_depth < 2.8 && r_dist < 6.8) {
                float c = eval_river_caustics(input.world_pos.xz, bed_depth, L, time, rain_now);
                float channel = 1.0 - smoothstep(4.8, 6.8, r_dist);
                col += float3(0.70, 1.00, 0.86) * sun_color.rgb * sun_color.a * cloud_shadow
                     * (0.86 * c * saturate(geom_N.y) * channel * shadow_lit_f * daylight * caustic_dist_fade * caustic_style);
            }
        } else if (is_water > 0.5 && is_fall_water < 0.5 && water_depth_m < 1.35) {
            float c = eval_river_caustics(input.world_pos.xz, water_depth_m, L, time, rain_now);
            float shore_w = 1.0 - smoothstep(0.55, 1.35, water_depth_m);
            float transmit = (1.0 - saturate(water_fresnel) * 0.85) * (1.0 - water_foam);
            col += float3(0.62, 0.98, 0.86) * sun_color.rgb * sun_color.a * cloud_shadow
                 * (0.42 * c * shore_w * transmit * shadow_lit_f * daylight * caustic_dist_fade * caustic_style);
        }
    }

    // Mirror-like Fresnel lantern & moonlit-sky reflections in wet cobblestone rain puddles
    if (puddle > 0.005 && is_water < 0.5) {
        float3 R_pud = reflect(-V, N);
        float p_fres_phys = 0.0204 + 0.9796 * pow5(1.0 - ndv);
        float p_fres = saturate(p_fres_phys + 0.14 * night_wb * (1.0 - smoothstep(0.08, 0.55, ndv)));

        float3 night_p_sky = lerp(float3(0.145, 0.225, 0.365), float3(0.022, 0.052, 0.135), sqrt(saturate(R_pud.y)));
        float moon_pud_gl = pow(max(saturate(dot(R_pud, L)), 1e-5), 48.0) * night_wb * lerp(0.45, 1.0, shadow_lit_f);
        night_p_sky += float3(0.56, 0.76, 1.00) * (moon_pud_gl * 0.42);

        float3 day_p_sky = lerp(fog_color.rgb * 0.90, float3(0.24, 0.46, 0.64), saturate(R_pud.y));
        float3 p_sky = lerp(night_p_sky, day_p_sky, daylight * 0.88);

        float3 lantern_mirror = pt_water_refl * lerp(0.70, 1.48, night_wb);
        float3 refl_col = p_sky + lantern_mirror + pt_diff * 0.46 + pt_spec * 0.42;
        float pud_style = (style_mode < 0.5) ? 1.0 : ((style_mode < 1.5) ? 0.65 : 0.78);
        col = lerp(col, refl_col, saturate(puddle * (0.18 + 0.78 * p_fres) * pud_style));
    }

    // Curved Pouring Tea Stream & Rising Cup Liquor (glossy translucent amber/jade rim + liquid flow shimmer)
    float tea_bloom_w = 1.0;
    if (tea_mask > 0.5) {
        float is_meniscus = smoothstep(0.55, 0.82, abs(geom_N.y));
        float is_stream   = 1.0 - is_meniscus;

        // Traveling liquid surface-tension wave shimmer down the curved stream (uv.y = 0 spout -> 1 cup)
        float flow_a = sin(input.uv.y * 34.0 - time * 11.5);
        float flow_b = sin(input.uv.y * 19.0 - time * 6.2 + input.uv.x * 6.283185);
        float flow_wave = flow_a * 0.62 + flow_b * 0.38;

        // Concentric expanding pour impact ripples on cup tea meniscus
        float r_cup = sqrt(max(dot(input.local_pos.xz, input.local_pos.xz), 1e-6));
        float cup_rip = sin(r_cup * 28.0 - time * 9.5) * exp(-r_cup * 2.2) * is_meniscus;

        float3 N_tea = safe_normalize(geom_N + float3(0.0, 0.14 * flow_wave * is_stream, 0.0)
                     + float3(input.local_pos.x, 0.0, input.local_pos.z) * (cup_rip * 0.35));
        float nv_tea = saturate(dot(N_tea, V));
        float fres_tea = pow(max(1.0 - nv_tea, 1e-5), 2.5);

        // Adaptive translucent warm amber or luminous jade rim highlight matching exact tea liquor RGB
        float3 core_liq = base_col * (0.84 + 0.10 * flow_wave * is_stream + 0.08 * cup_rip);
        float3 rim_tint = lerp(base_col * float3(1.58, 1.42, 0.88), float3(1.00, 0.88, 0.56), 0.32);

        float3 H_tea = safe_normalize(L + V);
        float glint_sun = pow(max(saturate(dot(N_tea, H_tea)), 1e-5), 96.0);
        float3 tea_spec = (sun_color.rgb * (0.48 + 0.16 * flow_wave) * glint_sun + pt_spec * 0.65)
                        + craft_spec(N_tea, V, L, float3(0.045, 0.045, 0.045), 0.13) * (sun_color.rgb * max(sun_color.a, 0.35));

        float3 meniscus_edge = rim_tint * (smoothstep(0.28, 0.48, r_cup) * is_meniscus * 0.36);
        float3 tea_lit = core_liq * (0.58 + 0.42 * saturate(dot(N_tea, L) * 0.5 + 0.5))
                       + rim_tint * (fres_tea * (0.68 * is_stream + 0.42 * is_meniscus))
                       + meniscus_edge
                       + tea_spec * 0.68
                       + pt_diff * base_col * 0.32;

        col = max(tea_lit, 0.0);
        tea_bloom_w = 0.24 + 0.36 * fres_tea;
    }
    // Translucent Vertical Lantern Silk Glow, Embers, Windows & Blossoms
    // Preserves warm amber-gold core -> crimson-vermilion poles without bleaching to flat white!
    else if (is_emissive > 0.5) {
        float pole = saturate(abs(geom_N.y));
        float equator_glow = 1.0 - pole * pole;
        float core_view = 0.72 + 0.28 * pow(max(ndv, 1e-5), 1.35);
        float silk_warmth = smoothstep(0.10, 0.35, base_col.r - base_col.b);
        float lantern_prof = lerp(1.0, (0.76 + 0.58 * equator_glow) * core_view, silk_warmth);
        float3 rich_core = lerp(base_col * 1.14, base_col * float3(1.60, 1.24, 0.74), equator_glow * silk_warmth);
        float3 em_col = rich_core * lantern_prof * lerp(0.94, 1.34, night_wb);
        col = lerp(col * 0.22 + em_col * 0.84, em_col, 0.84);
    }

    // Subtle per-object Fresnel ink accent (strictly suppressed on foliage, terrain, water, emissives)
    float is_soft_surf = saturate((is_foliage_pass ? 1.0f : 0.0f) + (is_terrain_pass ? 0.85f : 0.0f) + is_water + is_emissive);
    float rim = 1.0 - ndv;
    float edge_fade = 1.0 - saturate((dist - 10.0) / 46.0);
    float vertical_mask = 1.0 - smoothstep(0.62, 0.92, abs(geom_N.y));
    float ink_thresh = (style_mode >= 1.5) ? 0.60 : 0.70;
    float ink_edge = smoothstep(ink_thresh, ink_thresh + 0.16, rim) * edge_fade * vertical_mask * (1.0 - is_soft_surf);
    float3 ink_color = float3(0.08, 0.11, 0.14);
    float rim_strength = (style_mode < 0.5) ? 0.12 : ((style_mode < 1.5) ? 0.30 : 0.36);
    col = lerp(col, ink_color, ink_edge * rim_strength);

    // =====================================================================
    // 7. AERIAL PERSPECTIVE, VALLEY HEIGHT MIST & WARM SUN-INSCATTERING
    // =====================================================================
    float dist_fog = saturate((dist - fog_params.x) / max(fog_params.y - fog_params.x, 1.0));
    float dist_curve = pow(max(dist_fog, 1e-5), 1.15);
    float height_factor = exp(-max(input.world_pos.y - fog_params.z, 0.0) * max(fog_params.w, 0.12));
    float fog_amount = saturate(dist_curve * (0.72 + 0.28 * height_factor) * fog_color.a);

    float mu_sun = saturate(dot(-V, L));
    float mu_s2 = mu_sun * mu_sun;
    float mu_s6 = mu_s2 * mu_s2 * mu_s2;
    float mu_s12 = mu_s6 * mu_s6;
    float inscatter = (mu_s6 * 0.42 + (mu_s12 * mu_s12) * 0.28) * daylight * (1.0 - rain_now * 0.78);
    float3 jade_valley_mist = lerp(fog_color.rgb, float3(0.56, 0.77, 0.78), 0.22 * height_factor * daylight);
    float3 aerial_fog = jade_valley_mist + sun_color.rgb * (inscatter * 0.36 * saturate(dist_fog * 1.4));

    // Style-specific pigment grading
    if (style_mode >= 0.5 && style_mode < 1.5) {
        // F2: Museum-Grade Selective-Color Song Sumi-e
        float luma_c = dot(col, float3(0.2126, 0.7152, 0.0722));
        float temp = saturate((sun_color.r - sun_color.b) + 0.5);
        float3 paper_hi = lerp(float3(0.86, 0.89, 0.93), float3(0.96, 0.90, 0.80), temp);
        float3 carbon_lo = float3(0.025, 0.032, 0.040);

        float ink_t = smoothstep(0.04, 0.93, luma_c * 1.05);
        // Deep crisp carbon-black brushwork on painted pine & bamboo needles
        if (is_foliage_pass) {
            ink_t = lerp(ink_t, pow(max(smoothstep(0.02, 0.72, luma_c), 1e-5), 0.86) * 0.72, 0.55);
        }
        float3 paper_tone = lerp(carbon_lo, paper_hi, ink_t);

        // Silver-ink translucent river wash with exposed white-paper wave glints & foam
        if (is_water > 0.5 && is_fall_water < 0.5) {
            float3 river_ink = lerp(float3(0.035, 0.048, 0.062), paper_hi * float3(0.96, 0.99, 1.02), ink_t);
            float crest = (1.0 - ndv) * 0.68 + water_fresnel * 0.32;
            float glint = smoothstep(0.65, 0.76, crest) * smoothstep(0.32, 0.82, luma_c);
            float reserve = saturate(max(glint * 0.75, water_foam * 0.78)) * lerp(0.28, 1.0, daylight);
            paper_tone = lerp(river_ink, paper_hi, reserve);
        }

        // Restrained seal-vermilion selective wash ONLY on Autumn Maple leaves (excludes wildflowers >= 0.92!)
        if (is_foliage_pass && fol_species >= 0.81 && fol_species < 0.92) {
            float leaf_red = smoothstep(0.05, 0.25, fol_atlas_rgb.r - fol_atlas_rgb.g)
                           * smoothstep(0.08, 0.32, fol_atlas_rgb.r - fol_atlas_rgb.b);
            float wash_band = smoothstep(0.03, 0.18, luma_c) * (1.0 - smoothstep(0.72, 0.98, luma_c));
            float3 vermilion = float3(0.70, 0.12, 0.075) * (max(luma_c, 0.06) / 0.24);
            paper_tone = lerp(paper_tone, saturate(vermilion), leaf_red * wash_band * 0.36);
        }

        float fog_luma = dot(fog_color.rgb, float3(0.2126, 0.7152, 0.0722));
        float3 paper_fog = lerp(float3(0.06, 0.08, 0.10), paper_hi, smoothstep(0.04, 0.94, fog_luma * 1.04));

        // Preserve selective warm crimson/gold lanterns, embers & pouring tea liquor!
        float warm_keep = saturate(is_emissive * (1.0 - tea_mask) + length(pt_diff) * 1.18 + length(pt_water_refl) * is_river_water * 0.85);
        col = lerp(paper_tone, col, warm_keep);
        if (tea_mask > 0.5) {
            float tea_y = dot(col, float3(0.2126, 0.7152, 0.0722));
            col = max(lerp(tea_y.xxx, col, 1.24), 0.0);
        }
        col = lerp(col, paper_fog, fog_amount);
    } else if (style_mode >= 1.5) {
        // F3: Museum-Grade Qing Woodblock Print (perceptual sqrt-space tonal steps preserve nocturnal hierarchy!)
        float wb_luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        float3 wb_col = max(lerp(wb_luma.xxx, col, 1.24), 0.0);
        float wb_grain = (value_noise(float2(input.world_pos.x * 0.45 + input.world_pos.z * 0.45, input.world_pos.y * 5.2)) - 0.5) * 0.036;
        float wb_l = max(dot(wb_col, float3(0.2126, 0.7152, 0.0722)), 1e-4);
        float wb_p = sqrt(wb_l);
        float wb_qp = floor(max(wb_p + wb_grain, 0.0) * 7.0 + 0.5) / 7.0;
        float wb_q = wb_qp * wb_qp;
        float wb_strength = lerp(0.58, 0.34, night_wb) * (1.0 - is_emissive) * (1.0 - is_water * 0.55);
        float wb_ratio = lerp(1.0, wb_q / max(wb_l, lerp(0.05, 0.015, night_wb)), wb_strength);
        wb_col = max(wb_col * wb_ratio, 0.0);
        // Subtle Prussian-indigo night ink floor prevents crushed neutral black eaves at night
        wb_col = max(wb_col, float3(0.006, 0.010, 0.022) * night_wb);
        float wb_fog = floor(fog_amount * 5.0 + 0.35) / 5.0;
        col = lerp(wb_col, aerial_fog, lerp(fog_amount, wb_fog, lerp(0.45, 0.18, night_wb)));
    } else {
        float ss_luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = max(lerp(ss_luma.xxx, col, lerp(1.06, 0.90, fog_amount)), 0.0);
        col = lerp(col, aerial_fog, fog_amount);
    }

    float bloom_mask = is_emissive * lerp(1.0, tea_bloom_w, tea_mask) * (1.0 - fog_amount);
    float out_alpha = is_water_pass ? water_alpha : bloom_mask;

    out_ps.color  = float4(clamp(col, 0.0, 64.0), out_alpha);
    out_ps.normal = float4(geom_N * 0.5 + 0.5, nrm_weight);
    return out_ps;
}
