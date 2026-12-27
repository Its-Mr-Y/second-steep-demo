// Pass 3: 2D UI. Text and flat shapes, plus paper scrolls, brush strokes and seals drawn from noise.
//
// Every quad carries `param`: x,y = size in UI pixels, z = kind, w = extra.
// Kind 0 is a glyph or a flat shape, and uv is an atlas coordinate. For every other kind uv is
// the position in UI pixels from the shape's top-left corner. Kinds match UI_Kind in ui_scroll.odin.
//
// Literals added together inside ternaries need an f suffix, or dxc makes them doubles, which some
// GPUs can't run.

cbuffer UIUniforms : register(b0, space1) {
    float4 screen_size; // xy = width, height
};

Texture2D    font_tex  : register(t0, space2);
SamplerState font_samp : register(s0, space2);

#define KIND_HANDSCROLL     1
#define KIND_HANGING_SCROLL 2
#define KIND_SMALL_SCROLL   3
#define KIND_SLIP           4
#define KIND_CARD           5
#define KIND_WASH           6
#define KIND_BRUSH          7
#define KIND_SEAL           8

struct VSInput {
    float2 pos   : TEXCOORD0;
    float2 uv    : TEXCOORD1;
    float4 color : TEXCOORD2;
    float4 param : TEXCOORD3;
};

struct VSOutput {
    float4 sv_pos : SV_Position;
    float2 uv     : TEXCOORD0;
    float4 color  : TEXCOORD1;
    nointerpolation float4 param : TEXCOORD2;
};

VSOutput VSMain(VSInput input) {
    VSOutput o;
    float2 ndc;
    ndc.x = (input.pos.x / max(screen_size.x, 1.0)) * 2.0 - 1.0;
    ndc.y = 1.0 - (input.pos.y / max(screen_size.y, 1.0)) * 2.0;
    o.sv_pos = float4(ndc, 0.0, 1.0);
    o.uv = input.uv;
    o.color = input.color;
    o.param = input.param;
    return o;
}

float hash21(float2 p) {
    p = frac(p * float2(123.34, 345.45));
    p += dot(p, p + 34.345);
    return frac(p.x * p.y);
}

float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(hash21(i), hash21(i + float2(1, 0)), f.x),
                lerp(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), f.x), f.y);
}

float fbm(float2 p) {
    return vnoise(p) * 0.55 + vnoise(p * 2.03 + 17.1) * 0.29 + vnoise(p * 4.11 + 5.7) * 0.16;
}

// Signed distance to the box from lo to hi, negative inside
float box(float2 p, float2 lo, float2 hi) {
    float2 q = abs(p - (lo + hi) * 0.5) - (hi - lo) * 0.5;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

float segment(float2 p, float2 a, float2 b) {
    float2 d = b - a;
    return length(p - a - d * saturate(dot(p - a, d) / dot(d, d)));
}

void over(inout float4 dst, float3 rgb, float a) {
    float oa = a + dst.a * (1.0 - a);
    dst.rgb = (rgb * a + dst.rgb * dst.a * (1.0 - a)) / max(oa, 1e-4);
    dst.a = oa;
}

// Mulberry paper: cloudy tone, long fibers, fine grain and a browned edge
float3 paper_rgb(float2 p, float2 lo, float2 hi, float seed) {
    float blot  = fbm(p * 0.013 + seed);
    float fiber = vnoise(float2(p.x * 0.05, p.y * 1.10) + seed) * 0.5 + vnoise(float2(p.x * 0.90, p.y * 0.06) + seed) * 0.5;
    float3 c = lerp(float3(0.895, 0.830, 0.690), float3(0.950, 0.908, 0.805), smoothstep(0.25, 0.72, blot));
    c *= 0.965 + 0.050 * fiber + 0.022 * (hash21(floor(p) + seed) - 0.5);
    float edge = -box(p, lo, hi) + 9.0 * (blot - 0.5);
    return c * lerp(float3(0.86, 0.77, 0.63), float3(1, 1, 1), smoothstep(-3.0, 15.0, edge));
}

// A wooden rod from lo to hi, seen from the side, with lacquered knobs `knob` long at both ends
void rod(inout float4 o, float2 p, float2 lo, float2 hi, float knob, bool along_x, float aa, float light) {
    float2 q  = along_x ? p : p.yx;
    float2 l  = along_x ? lo : lo.yx;
    float2 h  = along_x ? hi : hi.yx;
    bool is_knob = q.x < l.x + knob || q.x > h.x - knob;
    float mid  = (l.y + h.y) * 0.5;
    float half_w = (h.y - l.y) * 0.5 + (is_knob ? 1.5 : 0.0);
    float t    = (q.y - mid) / half_w;
    float lit  = sqrt(saturate(1.0 - t * t));
    float spec = exp(-pow((t + 0.42) * 5.0, 2.0));
    float grain = vnoise(float2(q.x * 0.07, q.y * 1.7));
    float3 wood = float3(0.33, 0.175, 0.095) * (0.78 + 0.44 * grain);
    float3 lacquer = float3(0.52, 0.10, 0.06);
    float3 c = (is_knob ? lacquer : wood) * (0.38 + 0.85 * lit) + spec * (is_knob ? 0.30 : 0.13);
    float d = box(q, float2(l.x, mid - half_w), float2(h.x, mid + half_w)) ;
    over(o, c * light, saturate(0.5 - d / aa));
}

// Ink-wash ridges fading into mist along the bottom of the paper: x = ink
float mountains(float2 p, float2 size, float seed) {
    float reach = min(size.y * 0.42, 150.0);
    float ink = 0.0;
    for (int i = 0; i < 3; i++) {
        float fi = (float)i;
        float n = fbm(float2(p.x * (0.0065 + 0.0035 * fi) + seed + fi * 9.3, fi * 3.1));
        float ridge = size.y - reach * (1.15 - 0.27 * fi) * smoothstep(0.18, 0.80, n);
        float below = p.y - ridge;
        float body = smoothstep(0.0, 1.6, below) * exp(-max(below, 0.0) / (20.0 + 9.0 * fi));
        ink = max(ink, body * (0.10 + 0.045 * fi) * (0.75 + 0.5 * vnoise(p * 0.11)));
    }
    return ink;
}

float4 draw_scroll(int kind, float2 p, float2 size, float aa, float light) {
    float seed = frac(dot(size, float2(0.137, 0.071))) * 40.0;
    float4 o = float4(0, 0, 0, 0);

    float drop = box(p, float2(0, 5), size + float2(0, 5));
    over(o, float3(0.05, 0.03, 0.02), 0.42 * smoothstep(12.0, -4.0, drop));

    if (kind == KIND_HANDSCROLL) {
        float d = box(p, float2(0, 0), size) + (vnoise(p * 0.22 + seed) - 0.5) * 1.1;
        float3 c = paper_rgb(p, float2(-30, 0), size + float2(30, 0), seed);
        c *= lerp(0.66, 1.0, smoothstep(0.0, 13.0, min(p.x, size.x - p.x) - 2.0)); // the paper curls onto the rods
        float rule = abs(box(p, float2(-20, 3.5), float2(size.x + 20.0, size.y - 3.5)));
        c = lerp(c, float3(0.40, 0.26, 0.12), 0.42 * saturate(1.0 - rule / aa));
        over(o, c * light, 0.965 * saturate(0.5 - d / aa));
        rod(o, p, float2(-6, -5), float2(3, size.y + 5.0), 5.0, false, aa, light);
        rod(o, p, float2(size.x - 3.0, -5), float2(size.x + 6.0, size.y + 5.0), 5.0, false, aa, light);
        return o;
    }

    bool hanging = kind == KIND_HANGING_SCROLL;
    if (hanging) {
        float mid = size.x * 0.5;
        float cord = min(segment(p, float2(mid - 80.0, -8), float2(mid, -28)), segment(p, float2(mid + 80.0, -8), float2(mid, -28)));
        over(o, float3(0.42, 0.13, 0.08) * light, saturate(0.5 - (cord - 0.9) / aa));
    }

    // Silk mount with a small lozenge weave, then the paper laid on it
    float2 inset = hanging ? float2(9, 11) : float2(5, 6);
    float2 w = frac(float2(p.x + p.y, p.x - p.y) / 10.0) - 0.5;
    float weave = smoothstep(0.40, 0.48, max(abs(w.x), abs(w.y))) + smoothstep(0.13, 0.08, length(w));
    float3 silk = lerp(float3(0.225, 0.330, 0.330), float3(0.560, 0.500, 0.310), 0.55 * saturate(weave));
    silk *= 0.90 + 0.16 * vnoise(float2(p.x * 1.7, p.y * 0.2));
    over(o, silk * light, saturate(0.5 - box(p, float2(0, 0), size) / aa));

    float2 lo = inset;
    float2 hi = size - inset;
    float pd = box(p, lo, hi);
    float3 c = paper_rgb(p, lo, hi, seed);
    if (hanging) {
        c = lerp(c, float3(0.16, 0.20, 0.21), mountains(p - lo, hi - lo, seed));
    }
    over(o, float3(0.62, 0.48, 0.24) * light, saturate(0.5 - (pd - 1.2) / aa)); // gilt edge
    over(o, c * light, saturate(0.5 - pd / aa));

    float over_x = hanging ? 14.0 : 7.0;
    rod(o, p, float2(-over_x, -10), float2(size.x + over_x, 2), over_x - 1.0, true, aa, light);
    rod(o, p, float2(-over_x, size.y - 2.0), float2(size.x + over_x, size.y + 10.0), over_x - 1.0, true, aa, light);
    return o;
}

// A brush-drawn outline: its weight and its ink vary along the way
float brush_outline(float2 p, float2 size, float aa, float seed) {
    float n = vnoise(p * 0.035 + seed);
    float d = abs(box(p, float2(0.5, 0.5), size - 0.5) + (vnoise(p * 0.045 + seed) - 0.5) * 1.4);
    float ink = saturate(0.5 - (d - (0.30 + 0.80 * n)) / aa);
    return ink * lerp(0.50, 1.0, smoothstep(0.20, 0.55, vnoise(p * 0.09 + seed * 1.7)));
}

float4 PSMain(VSOutput input) : SV_Target {
    float glyph = font_tex.Sample(font_samp, input.uv).a;
    float2 p = input.uv;
    float aa = max(max(fwidth(p.x), fwidth(p.y)), 1e-3);

    int kind = (int)(input.param.z + 0.5);
    if (kind == 0) {
        return float4(input.color.rgb, input.color.a * pow(saturate(glyph), 0.90));
    }

    float2 size  = input.param.xy;
    float  extra = input.param.w;
    float4 tint  = input.color;
    float  seed  = frac(dot(size, float2(0.137, 0.071))) * 40.0;

    if (kind <= KIND_SMALL_SCROLL) {
        float4 o = draw_scroll(kind, p, size, aa, extra);
        o.a *= tint.a;
        return o;
    }

    if (kind == KIND_SLIP) {
        // A torn slip of paper with a brushed border; extra = paper light
        float4 o = float4(0, 0, 0, 0);
        over(o, float3(0.05, 0.03, 0.02), 0.34 * smoothstep(6.0, -2.0, box(p, float2(0, 3), size + float2(0, 3))));
        float torn = box(p, float2(-3, -3), size + 3.0) + (vnoise(p * 0.40 + seed) - 0.5) * 1.8;
        over(o, paper_rgb(p, float2(-5, -5), size + 5.0, seed) * extra, 0.96 * saturate(0.5 - torn / aa));
        over(o, tint.rgb, 0.60 * brush_outline(p, size, aa, seed));
        o.a *= tint.a;
        return o;
    }

    if (kind == KIND_CARD) {
        // A thin wash inside a brushed border, on paper already there; extra = wash strength
        float d = box(p, float2(0, 0), size) + (vnoise(p * 0.045 + seed) - 0.5) * 1.4;
        float pool = smoothstep(-9.0, 0.0, d) * 0.45; // pigment gathers where the wash dries
        float wash = (0.075 + 0.075 * fbm(p * 0.030 + seed) + 0.09 * pool) * extra;
        float4 o = float4(tint.rgb, wash * saturate(0.5 - d / aa));
        over(o, tint.rgb, 0.85 * brush_outline(p, size, aa, seed));
        o.a *= tint.a;
        return o;
    }

    if (kind == KIND_WASH) {
        // One broad stroke of thin ink with ragged ends (seed independent of animating size.x)
        seed = frac(size.y * 0.071f) * 40.0f;
        float streak = vnoise(float2(p.x * 0.012 + seed, p.y * 0.85));
        float ragged = (streak - 0.5) * min(size.y * 0.55, 9.0);
        float ends = min(p.x, size.x - p.x) + ragged;
        float sides = min(p.y, size.y - p.y) + (vnoise(float2(p.x * 0.06, seed)) - 0.5) * 1.5;
        float a = saturate(0.5 + ends / (aa * 1.6)) * saturate(0.5 + sides / (aa * 1.2));
        return float4(tint.rgb, tint.a * a * (0.72 + 0.42 * streak));
    }

    if (kind == KIND_BRUSH) {
        // A long stroke: pressed in, thinning out, drying at the tail
        float t = saturate(p.x / max(size.x, 1.0));
        float press = smoothstep(0.0, 0.03, t) * lerp(1.0, 0.45, smoothstep(0.35, 1.0, t));
        float half_w = size.y * 0.62 * press * (0.70 + 0.60 * vnoise(float2(p.x * 0.045 + seed, 1.7)));
        float center = size.y * 0.5 + (vnoise(float2(p.x * 0.013 + seed, 4.2)) - 0.5) * 1.8;
        float a = saturate(0.5 - (abs(p.y - center) - half_w) / aa);
        a *= step(0.0, p.x) * step(p.x, size.x);
        float dry = vnoise(float2(p.x * 0.05, p.y * 1.6) + seed);
        a *= lerp(1.0, smoothstep(0.25, 0.55, dry), smoothstep(0.55, 1.0, t));
        return float4(tint.rgb, tint.a * a);
    }

    // KIND_SEAL: a carved stone stamp, unevenly inked and chipped at the edge; extra = paper light
    float2 corner = abs(p - size * 0.5) - size * 0.5 + 3.5;
    float sd = length(max(corner, 0.0)) + min(max(corner.x, corner.y), 0.0) - 3.5;
    sd += (vnoise(p * 0.42 + seed) - 0.5) * 2.4;
    float inked = 0.86 + 0.14 * smoothstep(0.30, 0.50, vnoise(p * 0.55 + 3.0));
    inked *= 1.0 - 0.75 * smoothstep(0.80, 0.90, vnoise(p * 1.15 + 11.0));
    return float4(tint.rgb * extra, tint.a * inked * saturate(0.5 - sd / aa));
}
