// Pass 0: Orthographic directional sun/moon shadow map pass (4096x4096 D32_FLOAT).
// Matches the exact locked Vertex3D layout (pos, normal, color, uv), wind sway modes,
// and painted foliage-atlas alpha cutout of shaders/world.hlsl so Huangshan pines,
// autumn maples, bamboo groves, reeds, and mountain grass cast authentic dappled shadows.
//
// Locked Wave-2 GPU ABI:
//   - shadow_vs.dxil: 0 samplers, 1 cbuffer (ShadowUniforms, 144 bytes, b0 space1)
//   - shadow_ps.dxil: 1 fragment sampler (fol_tex Texture2DArray, t0/s0 space2), 0 cbuffers

cbuffer ShadowUniforms : register(b0, space1) {
    float4x4 light_vp;
    float4x4 model;
    float4   time_and_flags; // x = time, y = wind_strength, z = sway_mode, w = pass_mode
};

Texture2DArray fol_tex  : register(t0, space2); // 512x512x4 Painted Foliage RGBA
SamplerState   fol_samp : register(s0, space2);

struct VSInput {
    float3 position : TEXCOORD0;
    float3 normal   : TEXCOORD1;
    float4 color    : TEXCOORD2;
    float2 uv       : TEXCOORD3;
};

struct VSOutput {
    float4 sv_pos    : SV_Position;
    float2 uv        : TEXCOORD0;
    float  species   : TEXCOORD1;
    nointerpolation float pass_mode : TEXCOORD2;
};

// Shared painted foliage atlas layer mapping (100% locked with world.hlsl & textures.odin):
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

VSOutput VSMain(VSInput input) {
    VSOutput o;
    float3 local_pos = input.position;
    float t          = time_and_flags.x;
    float wind_str   = time_and_flags.y;
    float sway_mode  = time_and_flags.z;
    float pass_mode  = time_and_flags.w;

    float4 wp = mul(model, float4(local_pos, 1.0));

    if (sway_mode > 0.5 && sway_mode < 1.5) {
        // Tree & bamboo canopy gentle mountain breeze (world-coherent + tip flutter on cards)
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
        // Rolling Ghost-of-Tsushima travelling diagonal wind gust wave (pinned strictly at uv.y = 0)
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

    o.sv_pos    = mul(light_vp, wp);
    o.uv        = input.uv;
    o.species   = input.color.a;
    o.pass_mode = pass_mode;
    return o;
}

void PSMain(VSOutput input) {
    // Unconditional UV derivatives before branch for zero DXC gradient warnings
    float2 uv = saturate(input.uv);
    float2 duv_dx = ddx(uv);
    float2 duv_dy = ddy(uv);

    // Real painted pine-needle, maple-leaf, bamboo & grass dappled shadows (pass_mode ~ 2.0)
    if (input.pass_mode > 1.5 && input.pass_mode < 2.5) {
        float layer = foliage_atlas_layer(input.species);
        float a = fol_tex.SampleGrad(fol_samp, float3(uv, layer), duv_dx, duv_dy).a;
        clip(a - 0.42);
    }
}
