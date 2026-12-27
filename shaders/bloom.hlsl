// Multi-Pass HDR Lantern & Highlight Bloom (Dual-Scale Jimenez 13-Tap + 9-Tap Tent Pyramid)
// Locked Wave-2 GPU ABI with renderer.odin & build.bat:
//   - bloom_vs.dxil           (VSMain)      : 0 samplers, 0 cbuffers (fullscreen triangle)
//   - bloom_prefilter_ps.dxil (PSPrefilter) : 1 sampler (t0/s0, space2), 1 cbuffer (b0, space3 = 16B)
//   - bloom_down_ps.dxil      (PSDown)      : 1 sampler (t0/s0, space2), 1 cbuffer (b0, space3 = 16B)
//   - bloom_up_ps.dxil        (PSUp)        : 1 sampler (t0/s0, space2), 1 cbuffer (b0, space3 = 16B)

Texture2D    src_tex  : register(t0, space2);
SamplerState src_samp : register(s0, space2);

cbuffer BloomUniforms : register(b0, space3) {
    float4 params; // xy = src_inv_wh, z = threshold_or_radius, w = knee_or_weight
};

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

float bloom_luma(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

// Dual-channel HDR + explicit emissive extraction with warm amber-vermilion chroma preservation:
//   1. Explicit emissive glow (c.a > 0.04: lanterns, embers, windows, fireflies) survives richly
//      even below the HDR threshold while preserving crimson-amber silk hue (zero bleached white cores).
//   2. Bright HDR peaks (luma > threshold: sunlit river glints, waterfall crests, wet stone gleams)
//      enter smoothly through a C1 soft-knee curve without letting white plaster walls bleed.
float3 extract_bloom_sample(float4 c, float threshold, float knee) {
    float3 rgb = clamp(c.rgb, 0.0, 64.0);
    float lum = bloom_luma(rgb);
    float peak = max(rgb.r, max(rgb.g, rgb.b));

    float rq = clamp(lum - threshold + knee, 0.0, 2.0 * knee);
    float soft = (rq * rq) / max(4.0 * knee, 1e-5);
    float hdr_gain = max(lum - threshold, soft) / max(lum, 1e-4);

    float mask = saturate(c.a);
    float em_active = mask * smoothstep(0.04, 0.16, mask);

    // Union via max() prevents double-counting glowing HDR lantern cores
    float gain = max(hdr_gain, em_active * 0.94);

    // Preserve warm cinnabar-amber silk lantern chroma during bright extraction
    float3 hue = rgb * rcp(max(peak, 1e-4));
    float warm_sel = smoothstep(0.10, 0.40, hue.r - hue.b)
                   * smoothstep(0.02, 0.20, hue.r - hue.g)
                   * smoothstep(0.02, 0.16, hue.g - hue.b);
    float chroma_mask = warm_sel * max(em_active, smoothstep(0.76, 1.60, peak));

    // Warm silk-amber tint strictly on authored emissive emitters; keep neutral/cool glints pure
    float3 tint = lerp(float3(1.0, 1.0, 1.0), float3(1.10, 0.92, 0.72), em_active * (0.45 + 0.55 * warm_sel));
    float3 extracted = (rgb * tint * gain) / (1.0 + 0.10 * peak);

    // Attenuate excess achromatic blue/green bleed inside bright warm lanterns without amplifying peaks
    float ex_peak = max(extracted.r, max(extracted.g, extracted.b));
    float3 chroma_cap = ex_peak * float3(1.0, clamp(hue.g * 0.95, 0.0, 1.0), clamp(hue.b * 0.64, 0.0, 1.0));
    float3 rich = min(extracted, chroma_cap);
    rich *= lerp(float3(1.0, 1.0, 1.0), float3(1.06, 0.93, 0.70), em_active * warm_sel * 0.50);

    return max(lerp(extracted, rich, 0.72 * chroma_mask), 0.0);
}

float3 prefilter_tap(float2 uv, float2 off, float2 inv_wh, float threshold, float knee) {
    float4 s = src_tex.SampleLevel(src_samp, saturate(uv + off * inv_wh), 0.0);
    return extract_bloom_sample(s, threshold, knee);
}

// Karis group average suppresses single-pixel fireflies without dimming uniform emitters
float4 karis_group(float3 avg_rgb, float spatial_w) {
    float w = spatial_w / max(1.0 + bloom_luma(avg_rgb), 1e-5);
    return float4(avg_rgb * w, w);
}

// =========================================================================
// PASS A: 13-TAP KARIS-WEIGHTED HDR PREFILTER & FIRST DOWNSAMPLE
// =========================================================================
float4 PSPrefilter(VSOutput input) : SV_Target0 {
    float2 uv = input.uv;
    float2 d = params.xy;
    float threshold = max(params.z, 0.05);
    float knee = max(params.w, 0.05);

    // 13-tap Jimenez filter layout:
    //   A   B   C
    //     D   E
    //   F   G   H
    //     I   J
    //   K   L   M
    float3 A = prefilter_tap(uv, float2(-2.0, -2.0), d, threshold, knee);
    float3 B = prefilter_tap(uv, float2( 0.0, -2.0), d, threshold, knee);
    float3 C = prefilter_tap(uv, float2( 2.0, -2.0), d, threshold, knee);
    float3 D = prefilter_tap(uv, float2(-1.0, -1.0), d, threshold, knee);
    float3 E = prefilter_tap(uv, float2( 1.0, -1.0), d, threshold, knee);
    float3 F = prefilter_tap(uv, float2(-2.0,  0.0), d, threshold, knee);
    float3 G = prefilter_tap(uv, float2( 0.0,  0.0), d, threshold, knee);
    float3 H = prefilter_tap(uv, float2( 2.0,  0.0), d, threshold, knee);
    float3 I = prefilter_tap(uv, float2(-1.0,  1.0), d, threshold, knee);
    float3 J = prefilter_tap(uv, float2( 1.0,  1.0), d, threshold, knee);
    float3 K = prefilter_tap(uv, float2(-2.0,  2.0), d, threshold, knee);
    float3 L = prefilter_tap(uv, float2( 0.0,  2.0), d, threshold, knee);
    float3 M = prefilter_tap(uv, float2( 2.0,  2.0), d, threshold, knee);

    float4 acc = karis_group((D + E + I + J) * 0.25, 0.500);
    acc       += karis_group((A + B + F + G) * 0.25, 0.125);
    acc       += karis_group((B + C + G + H) * 0.25, 0.125);
    acc       += karis_group((F + G + K + L) * 0.25, 0.125);
    acc       += karis_group((G + H + L + M) * 0.25, 0.125);

    float3 bloom_rgb = max(acc.rgb / max(acc.a, 1e-5), 0.0);
    return float4(bloom_rgb, 1.0);
}

// =========================================================================
// PASS B: 13-TAP JIMENEZ ENERGY-PRESERVING DOWNSAMPLE
// =========================================================================
float3 down_tap(float2 uv, float2 off, float2 inv_wh) {
    return clamp(src_tex.SampleLevel(src_samp, saturate(uv + off * inv_wh), 0.0).rgb, 0.0, 64.0);
}

float4 PSDown(VSOutput input) : SV_Target0 {
    float2 uv = input.uv;
    float step_scale = (params.z > 0.01) ? params.z : 1.0;
    float2 d = params.xy * step_scale;

    float3 A = down_tap(uv, float2(-2.0, -2.0), d);
    float3 B = down_tap(uv, float2( 0.0, -2.0), d);
    float3 C = down_tap(uv, float2( 2.0, -2.0), d);
    float3 D = down_tap(uv, float2(-1.0, -1.0), d);
    float3 E = down_tap(uv, float2( 1.0, -1.0), d);
    float3 F = down_tap(uv, float2(-2.0,  0.0), d);
    float3 G = down_tap(uv, float2( 0.0,  0.0), d);
    float3 H = down_tap(uv, float2( 2.0,  0.0), d);
    float3 I = down_tap(uv, float2(-1.0,  1.0), d);
    float3 J = down_tap(uv, float2( 1.0,  1.0), d);
    float3 K = down_tap(uv, float2(-2.0,  2.0), d);
    float3 L = down_tap(uv, float2( 0.0,  2.0), d);
    float3 M = down_tap(uv, float2( 2.0,  2.0), d);

    // Exact normalized weights summing to 1.0:
    //   0.125*(D+E+I+J) + 0.125*G + 0.0625*(B+F+H+L) + 0.03125*(A+C+K+M)
    float3 rgb = (D + E + I + J + G) * 0.125
               + (B + F + H + L) * 0.0625
               + (A + C + K + M) * 0.03125;

    return float4(clamp(rgb, 0.0, 64.0), 1.0);
}

// =========================================================================
// PASS C: 9-TAP TENT FILTER UPSAMPLE (ADDITIVE ONE/ONE BLEND ONTO HIGHER MIP)
// =========================================================================
float3 up_tap(float2 uv) {
    return clamp(src_tex.SampleLevel(src_samp, saturate(uv), 0.0).rgb, 0.0, 64.0);
}

float4 PSUp(VSOutput input) : SV_Target0 {
    float2 uv = input.uv;
    float radius = (params.z > 0.01) ? params.z : 1.0;
    float weight = max(params.w, 0.0);
    float2 d = params.xy * radius;

    float2 ox = float2(d.x, 0.0);
    float2 oy = float2(0.0, d.y);

    // Separable [1 2 1] x [1 2 1] / 16 tent kernel
    float3 c = up_tap(uv) * 4.0;

    c += (up_tap(uv - ox)
        + up_tap(uv + ox)
        + up_tap(uv - oy)
        + up_tap(uv + oy)) * 2.0;

    c += up_tap(uv - ox - oy)
       + up_tap(uv + ox - oy)
       + up_tap(uv - ox + oy)
       + up_tap(uv + ox + oy);

    float3 rgb = clamp(c * (0.0625 * weight), 0.0, 64.0);
    return float4(rgb, 1.0);
}
