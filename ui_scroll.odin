package tea_merchant

import "core:c"
import "core:fmt"
import "core:math"
import "core:os"
import stbtt "vendor:stb/truetype"

// The look of the UI: ink on paper scrolls, with brush strokes and red seals. ui.hlsl draws them.

// Matches the KIND_ values in ui.hlsl
UI_Kind :: enum int {
	Glyph,
	Handscroll,     // HUD strip between two upright rods
	Hanging_Scroll, // window: silk mount, rods above and below, and a cord
	Small_Scroll,   // the same without the cord or the painted mountains
	Slip,           // torn slip of paper, for one line
	Card,           // washed box drawn on a scroll
	Wash,           // broad thin stroke, behind a selected row or in a bar
	Brush,          // long thin stroke, for dividers
	Seal,
}

UI_CINNABAR :: Vec4{0.700, 0.130, 0.085, 1.0}

@(private)
ui_shape :: proc(r: ^Renderer, kind: UI_Kind, x, y, w, h, margin: f32, col: Vec4, extra: f32, upright := false) {
	if w <= 0.0 || h <= 0.0 || len(r.ui_verts) + 6 > MAX_UI_VERTS { return }
	x0 := math.floor(x + 0.5)
	y0 := math.floor(y + 0.5)
	param := Vec4{w, h, f32(kind), extra}
	if upright {
		param.x, param.y = h, w
	}
	corner :: proc(x0, y0, lx, ly: f32, col, param: Vec4, upright: bool) -> VertexUI {
		uv := upright ? Vec2{ly, lx} : Vec2{lx, ly}
		return VertexUI{{x0 + lx, y0 + ly}, uv, col, param}
	}
	a := corner(x0, y0, -margin,    -margin,    col, param, upright)
	b := corner(x0, y0, w + margin, -margin,    col, param, upright)
	d := corner(x0, y0, w + margin, h + margin, col, param, upright)
	e := corner(x0, y0, -margin,    h + margin, col, param, upright)
	append(&r.ui_verts, a, b, d, a, d, e)
}

@(private)
ui_handscroll :: proc(r: ^Renderer, x, y, w, h: f32) {
	ui_shape(r, .Handscroll, x, y, w, h, 18.0, {1, 1, 1, 1}, r.ui_light)
}

@(private)
ui_hanging_scroll :: proc(r: ^Renderer, x, y, w, h: f32) {
	ui_shape(r, .Hanging_Scroll, x, y, w, h, 32.0, {1, 1, 1, 1}, r.ui_light)
}

@(private)
ui_small_scroll :: proc(r: ^Renderer, x, y, w, h: f32) {
	ui_shape(r, .Small_Scroll, x, y, w, h, 20.0, {1, 1, 1, 1}, r.ui_light)
}

// The accent's alpha fades the whole slip
@(private)
ui_slip :: proc(r: ^Renderer, x, y, w, h: f32, accent: Vec4) {
	ui_shape(r, .Slip, x, y, w, h, 10.0, accent, r.ui_light)
}

@(private)
ui_card :: proc(r: ^Renderer, x, y, w, h: f32, accent: Vec4, wash: f32 = 1.0) {
	ui_shape(r, .Card, x, y, w, h, 3.0, accent, wash)
}

@(private)
ui_wash :: proc(r: ^Renderer, x, y, w, h: f32, col: Vec4) {
	ui_shape(r, .Wash, x, y, w, h, 6.0, col, 0.0)
}

// A divider, across or upright
@(private)
ui_brush :: proc(r: ^Renderer, x, y, w, h: f32, col: Vec4) {
	ui_shape(r, .Brush, x, y, w, h, 3.0, col, 0.0, upright = h > w)
}

@(private)
ui_seal :: proc(r: ^Renderer, x, y, size: f32, char: rune) {
	ui_shape(r, .Seal, x, y, size, size, 3.0, UI_CINNABAR, r.ui_light)
	paper := Vec4{0.965 * r.ui_light, 0.915 * r.ui_light, 0.810 * r.ui_light, 1.0}
	if r.font_sys.seal_loaded {
		ui_seal_char(r, x + size * 0.09, y + size * 0.09, size * 0.82, paper, char)
	} else {
		// No Chinese font on this machine: carve a plain frame instead
		ui_card(r, x + size * 0.2, y + size * 0.2, size * 0.6, size * 0.6, paper, 0.0)
	}
}

@(private)
ui_seal_char :: proc(r: ^Renderer, x, y, size: f32, col: Vec4, char: rune) {
	if !r.font_sys.seal_loaded || len(r.ui_verts) + 6 > MAX_UI_VERTS { return }
	cell := 0
	found := false
	for ch in SEAL_CHARS {
		if ch == char {
			found = true
			break
		}
		cell += 1
	}
	if !found || cell * SEAL_CELL >= TTF_ATLAS_W { return }
	u0 := f32(cell * SEAL_CELL) / f32(TTF_ATLAS_W)
	u1 := f32((cell + 1) * SEAL_CELL) / f32(TTF_ATLAS_W)
	v0 := f32(SEAL_Y_OFFSET) / f32(TTF_ATLAS_H)
	v1 := f32(SEAL_Y_OFFSET + SEAL_CELL) / f32(TTF_ATLAS_H)
	append(&r.ui_verts,
		VertexUI{{x, y},               {u0, v0}, col, {}},
		VertexUI{{x + size, y},        {u1, v0}, col, {}},
		VertexUI{{x + size, y + size}, {u1, v1}, col, {}},
		VertexUI{{x, y},               {u0, v0}, col, {}},
		VertexUI{{x + size, y + size}, {u1, v1}, col, {}},
		VertexUI{{x, y + size},        {u0, v1}, col, {}},
	)
}

// Seals and the title's column use these characters, one atlas cell each, in traditional forms:
// tea, "second steeping" (three), official, night, record, secret, end, meet, market, rest, morning, quest/task
SEAL_CHARS :: "茶第二泡官夜記秘終遇市歇晨務"
SEAL_CELL     :: 64
SEAL_PX       :: f32(58.0)
SEAL_Y_OFFSET :: 1032 // below the title tier

@(private)
SEAL_FONT_CANDIDATES :: [5]string{
	"data/seal.ttf",
	"C:/Windows/Fonts/simkai.ttf",
	"C:/Windows/Fonts/STKAITI.TTF",
	"C:/Windows/Fonts/simsun.ttc",
	"C:/Windows/Fonts/msjhbd.ttc",
}

// Bakes SEAL_CHARS into the atlas from the first font that has them all. False if none does.
@(private)
bake_seal_chars :: proc(rgba_pixels: []u8) -> bool {
	for path in SEAL_FONT_CANDIDATES {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil { continue }
		defer delete(data)
		if len(data) == 0 { continue }
		offset := stbtt.GetFontOffsetForIndex(raw_data(data), 0)
		info: stbtt.fontinfo
		if offset < 0 || !stbtt.InitFont(&info, raw_data(data), offset) { continue }

		complete := true
		for ch in SEAL_CHARS {
			if stbtt.FindGlyphIndex(&info, ch) == 0 {
				complete = false
				break
			}
		}
		if !complete { continue }

		scale := stbtt.ScaleForPixelHeight(&info, SEAL_PX)
		cell := 0
		for ch in SEAL_CHARS {
			ix0, iy0, ix1, iy1: c.int
			stbtt.GetCodepointBitmapBox(&info, ch, scale, scale, &ix0, &iy0, &ix1, &iy1)
			gw := min(int(ix1 - ix0), SEAL_CELL - 4)
			gh := min(int(iy1 - iy0), SEAL_CELL - 4)
			bitmap: [SEAL_CELL * SEAL_CELL]u8
			ox := (SEAL_CELL - gw) / 2
			oy := (SEAL_CELL - gh) / 2
			stbtt.MakeCodepointBitmap(&info, raw_data(bitmap[oy * SEAL_CELL + ox:]), c.int(gw), c.int(gh), SEAL_CELL, scale, scale, ch)

			// Thicken the strokes by a pixel, so they read as carved at seal size
			for y in 1 ..< SEAL_CELL - 1 {
				for x in 1 ..< SEAL_CELL - 1 {
					i := y * SEAL_CELL + x
					a := max(bitmap[i], bitmap[i - 1], bitmap[i + 1], bitmap[i - SEAL_CELL], bitmap[i + SEAL_CELL])
					px := (SEAL_Y_OFFSET + y) * TTF_ATLAS_W + cell * SEAL_CELL + x
					rgba_pixels[px * 4 + 3] = a
				}
			}
			cell += 1
		}
		fmt.println("Loaded seal characters:", path)
		return true
	}
	fmt.println("No Chinese font found - seals are drawn without characters")
	return false
}
