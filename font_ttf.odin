package tea_merchant

import "core:c"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import stbtt "vendor:stb/truetype"

TTF_ATLAS_W    :: 1024
TTF_ATLAS_H    :: 1152
TTF_FIRST_CHAR :: 32
TTF_NUM_CHARS  :: 95 // ASCII 32..126

TTF_BODY_Y_OFFSET :: 8
TTF_BODY_SLICE_H  :: 432 // rows 8..440
TTF_BODY_PX       :: f32(32.0)

TTF_TITLE_Y_OFFSET :: 448
TTF_TITLE_SLICE_H  :: 568 // rows 448..1016
TTF_TITLE_PX       :: f32(72.0)

TTF_TITLE_MIN_PX :: f32(34.0)

Font_Face_Data :: struct {
	loaded:         bool,
	pixel_height:   f32,
	ascent:         f32,
	descent:        f32,
	line_height:    f32,
	chars:          [TTF_NUM_CHARS]stbtt.bakedchar,
	atlas_y_offset: int,
	atlas_slice_h:  int,
}

Font_Atlas_System :: struct {
	using_ttf: bool,
	tex_w:     u32,
	tex_h:     u32,
	body:      Font_Face_Data,
	title:     Font_Face_Data,
	white_uv:  Vec2,
	seal_loaded: bool, // the characters in SEAL_CHARS are in the atlas
}

@(private)
BODY_FONT_CANDIDATES :: [4]string{
	"data/font.ttf",
	"C:/Windows/Fonts/pala.ttf",
	"C:/Windows/Fonts/georgia.ttf",
	"C:/Windows/Fonts/times.ttf",
}

@(private)
BODY_BAKE_HEIGHTS :: [3]f32{32.0, 28.0, 24.0}

@(private)
TITLE_BAKE_HEIGHTS :: [5]f32{72.0, 64.0, 56.0, 48.0, 36.0}

// Builds the font atlas RGBA8 texture.
// Returns heap-allocated rgba_pixels; caller must free with delete(rgba_pixels) after GPU upload.
// Attempts authentic classical serif TTFs first (two crisp tiers in a single 1024x1024 atlas)
// and falls back cleanly to the built-in 5x7 bitmap atlas if no TTF can be loaded.
build_serif_font_atlas :: proc() -> (sys: Font_Atlas_System, rgba_pixels: []u8) {
	body_data: []u8
	body_path: string

	// Allocate single-channel scratch band large enough for the taller title tier.
	max_band_h := max(TTF_BODY_SLICE_H, TTF_TITLE_SLICE_H)
	band_alpha := make([]u8, TTF_ATLAS_W * max_band_h)
	defer delete(band_alpha)

	// Try candidate serif TTFs in priority order until one validates and bakes the body tier.
	body_heights := BODY_BAKE_HEIGHTS
	title_heights := TITLE_BAKE_HEIGHTS
	body_face: Font_Face_Data
	for candidate in BODY_FONT_CANDIDATES {
		data, err := os.read_entire_file(candidate, context.allocator)
		if err != nil {
			continue
		}
		if bake_font_tier(data, body_heights[:], TTF_BODY_Y_OFFSET, TTF_BODY_SLICE_H, band_alpha, &body_face) {
			body_data = data
			body_path = candidate
			break
		}
		delete(data)
	}

	if body_data == nil {
		return build_bitmap_fallback_atlas()
	}
	defer delete(body_data)

	// Allocate the RGBA8 atlas initialized to white RGB with 0 alpha so bilinear
	// filtering around antialiased glyphs never bleeds dark fringes.
	rgba_pixels = make([]u8, TTF_ATLAS_W * TTF_ATLAS_H * 4)
	for i := 0; i < len(rgba_pixels); i += 4 {
		rgba_pixels[i + 0] = 255
		rgba_pixels[i + 1] = 255
		rgba_pixels[i + 2] = 255
		rgba_pixels[i + 3] = 0
	}

	// Copy baked body tier into rows [TTF_BODY_Y_OFFSET ..< TTF_BODY_Y_OFFSET + TTF_BODY_SLICE_H].
	blit_alpha_band(rgba_pixels, TTF_ATLAS_W, band_alpha, TTF_BODY_Y_OFFSET, TTF_BODY_SLICE_H)

	// Bake display title tier (prefer matching bold serif for extra regal title weight).
	title_face: Font_Face_Data
	title_path := body_path
	bold_candidates := matching_bold_candidates(body_path)
	for bold_path in bold_candidates {
		if len(bold_path) == 0 {
			continue
		}
		bold_data, err := os.read_entire_file(bold_path, context.allocator)
		if err != nil {
			continue
		}
		if bake_font_tier(bold_data, title_heights[:], TTF_TITLE_Y_OFFSET, TTF_TITLE_SLICE_H, band_alpha, &title_face) {
			title_path = bold_path
			delete(bold_data)
			break
		}
		delete(bold_data)
	}
	if !title_face.loaded {
		if bake_font_tier(body_data, title_heights[:], TTF_TITLE_Y_OFFSET, TTF_TITLE_SLICE_H, band_alpha, &title_face) {
			title_path = body_path
		}
	}
	if title_face.loaded {
		blit_alpha_band(rgba_pixels, TTF_ATLAS_W, band_alpha, TTF_TITLE_Y_OFFSET, TTF_TITLE_SLICE_H)
	}

	seal_loaded := bake_seal_chars(rgba_pixels)

	// Stamp a 4x4 opaque white patch at (0..3, 0..3) so white_uv samples pure white under linear filtering.
	for py in 0 ..< 4 {
		for px in 0 ..< 4 {
			off := (py * TTF_ATLAS_W + px) * 4
			rgba_pixels[off + 0] = 255
			rgba_pixels[off + 1] = 255
			rgba_pixels[off + 2] = 255
			rgba_pixels[off + 3] = 255
		}
	}

	sys = Font_Atlas_System{
		using_ttf = true,
		tex_w     = TTF_ATLAS_W,
		tex_h     = TTF_ATLAS_H,
		body      = body_face,
		title     = title_face,
		white_uv  = {2.0 / f32(TTF_ATLAS_W), 2.0 / f32(TTF_ATLAS_H)},
		seal_loaded = seal_loaded,
	}

	fmt.println("Loaded TTF serif atlas: body=", body_path, body_face.pixel_height, "px, title=", title_path, title_face.pixel_height, "px")
	return sys, rgba_pixels
}

// Maps common Unicode typography & stray non-ASCII runes to visible ASCII glyphs so
// direct font_measure_text / font_emit_text callers never silently drop characters.
@(private)
normalize_render_rune :: proc(r: rune) -> rune {
	if r >= 32 && r < 127 {
		return r
	}
	switch r {
	case '\t', 0x00A0:
		return ' '
	case 0x2018, 0x2019, 0x02BC:
		return '\''
	case 0x201C, 0x201D:
		return '"'
	case 0x2013, 0x2014, 0x2212:
		return '-'
	case 0x00B7, 0x2022:
		return '*'
	case 0x2026:
		return '.'
	case 0x00D7:
		return 'x'
	case 0x2190:
		return '<'
	case 0x2192:
		return '>'
	}
	return '?'
}

// Measures the horizontal advance width (in virtual pixels) of text rendered at px_size.
// For multi-line text containing '\n', returns the width of the widest line.
font_measure_text :: proc(sys: ^Font_Atlas_System, text: string, px_size: f32) -> f32 {
	if sys == nil || len(text) == 0 || px_size <= 0.0 {
		return 0.0
	}

	if !sys.using_ttf {
		bmp_scale := px_size / 8.0
		step := 6.0 * bmp_scale
		cur_w: f32 = 0.0
		max_w: f32 = 0.0
		for raw_r in text {
			if raw_r == '\n' {
				if cur_w > max_w { max_w = cur_w }
				cur_w = 0.0
				continue
			}
			r := normalize_render_rune(raw_r)
			if r < 32 || r >= 127 {
				continue
			}
			cur_w += step
		}
		return max(max_w, cur_w)
	}

	face := select_font_face(sys, px_size)
	if face == nil || face.pixel_height <= 0.0 {
		return 0.0
	}
	scale := px_size / face.pixel_height
	cur_w: f32 = 0.0
	max_w: f32 = 0.0
	for raw_r in text {
		if raw_r == '\n' {
			if cur_w > max_w { max_w = cur_w }
			cur_w = 0.0
			continue
		}
		r := normalize_render_rune(raw_r)
		idx := int(r) - TTF_FIRST_CHAR
		if idx < 0 || idx >= TTF_NUM_CHARS {
			continue
		}
		cur_w += face.chars[idx].xadvance * scale
	}
	return max(max_w, cur_w)
}

// Appends textured UI quad vertices for mixed-case serif text (or bitmap fallback) at (x, y)
// where y is the top of the line box and px_size is the desired pixel height in virtual space.
font_emit_text :: proc(sys: ^Font_Atlas_System, verts: ^[dynamic]VertexUI, max_verts: int, x, y, px_size: f32, col: Vec4, text: string) {
	if sys == nil || verts == nil || len(text) == 0 || px_size <= 0.0 || sys.tex_w == 0 || sys.tex_h == 0 {
		return
	}

	if !sys.using_ttf {
		emit_bitmap_text_fallback(verts, max_verts, x, y, px_size, col, text)
		return
	}

	face := select_font_face(sys, px_size)
	if face == nil || face.pixel_height <= 0.0 {
		return
	}

	scale := px_size / face.pixel_height
	inv_w := 1.0 / f32(sys.tex_w)
	inv_h := 1.0 / f32(sys.tex_h)

	pen_x := x
	baseline := y + face.ascent * scale
	line_step := face.line_height * scale

	for raw_r in text {
		if raw_r == '\n' {
			pen_x = x
			baseline += line_step
			continue
		}
		r := normalize_render_rune(raw_r)
		idx := int(r) - TTF_FIRST_CHAR
		if idx < 0 || idx >= TTF_NUM_CHARS {
			continue
		}

		ch := &face.chars[idx]
		gw_tex := int(ch.x1) - int(ch.x0)
		gh_tex := int(ch.y1) - int(ch.y0)
		if gw_tex > 0 && gh_tex > 0 {
			if len(verts^) + 6 > max_verts {
				return
			}
			gx0 := pen_x + ch.xoff * scale
			gy0 := math.round(baseline) + ch.yoff * scale
			gx1 := gx0 + f32(gw_tex) * scale
			gy1 := gy0 + f32(gh_tex) * scale

			u0 := f32(ch.x0) * inv_w
			v0 := f32(int(ch.y0) + face.atlas_y_offset) * inv_h
			u1 := f32(ch.x1) * inv_w
			v1 := f32(int(ch.y1) + face.atlas_y_offset) * inv_h

			append(verts,
				VertexUI{{gx0, gy0}, {u0, v0}, col, {}},
				VertexUI{{gx1, gy0}, {u1, v0}, col, {}},
				VertexUI{{gx1, gy1}, {u1, v1}, col, {}},
				VertexUI{{gx0, gy0}, {u0, v0}, col, {}},
				VertexUI{{gx1, gy1}, {u1, v1}, col, {}},
				VertexUI{{gx0, gy1}, {u0, v1}, col, {}},
			)
		}
		pen_x += ch.xadvance * scale
	}
}

@(private)
select_font_face :: proc(sys: ^Font_Atlas_System, px_size: f32) -> ^Font_Face_Data {
	if px_size >= TTF_TITLE_MIN_PX && sys.title.loaded {
		return &sys.title
	}
	if sys.body.loaded {
		return &sys.body
	}
	if sys.title.loaded {
		return &sys.title
	}
	return nil
}

@(private)
matching_bold_candidates :: proc(body_path: string) -> [3]string {
	switch body_path {
	case "data/font.ttf":
		return {"data/font_bold.ttf", "", ""}
	case "C:/Windows/Fonts/pala.ttf":
		return {"C:/Windows/Fonts/palab.ttf", "C:/Windows/Fonts/georgiab.ttf", ""}
	case "C:/Windows/Fonts/georgia.ttf":
		return {"C:/Windows/Fonts/georgiab.ttf", "C:/Windows/Fonts/palab.ttf", ""}
	case "C:/Windows/Fonts/times.ttf":
		return {"C:/Windows/Fonts/timesbd.ttf", "C:/Windows/Fonts/palab.ttf", "C:/Windows/Fonts/georgiab.ttf"}
	}
	return {"", "", ""}
}

@(private)
bake_font_tier :: proc(
	font_data: []u8,
	heights: []f32,
	y_offset: int,
	slice_h: int,
	band_alpha: []u8,
	out_face: ^Font_Face_Data,
) -> bool {
	if len(font_data) == 0 || slice_h <= 0 || len(band_alpha) < TTF_ATLAS_W * slice_h {
		return false
	}
	offset := stbtt.GetFontOffsetForIndex(raw_data(font_data), 0)
	if offset < 0 {
		return false
	}
	info: stbtt.fontinfo
	if !stbtt.InitFont(&info, raw_data(font_data), offset) {
		return false
	}

	band := band_alpha[:TTF_ATLAS_W * slice_h]
	for px_h in heights {
		mem.zero_slice(band)
		chars: [TTF_NUM_CHARS]stbtt.bakedchar
		res := stbtt.BakeFontBitmap(
			raw_data(font_data),
			offset,
			px_h,
			raw_data(band),
			c.int(TTF_ATLAS_W),
			c.int(slice_h),
			c.int(TTF_FIRST_CHAR),
			c.int(TTF_NUM_CHARS),
			raw_data(chars[:]),
		)
		if res > 0 {
			ascent, descent, line_gap: f32
			stbtt.GetScaledFontVMetrics(raw_data(font_data), 0, px_h, &ascent, &descent, &line_gap)
			line_h := ascent - descent + line_gap
			if line_h <= 0.0 {
				line_h = px_h
			}
			out_face^ = Font_Face_Data{
				loaded         = true,
				pixel_height   = px_h,
				ascent         = ascent,
				descent        = descent,
				line_height    = line_h,
				chars          = chars,
				atlas_y_offset = y_offset,
				atlas_slice_h  = slice_h,
			}
			return true
		}
	}
	return false
}

@(private)
blit_alpha_band :: proc(rgba_pixels: []u8, atlas_w: int, band_alpha: []u8, y_offset: int, slice_h: int) {
	for by in 0 ..< slice_h {
		dst_row := (y_offset + by) * atlas_w
		src_row := by * atlas_w
		for bx in 0 ..< atlas_w {
			alpha := band_alpha[src_row + bx]
			if alpha > 0 {
				rgba_pixels[(dst_row + bx) * 4 + 3] = alpha
			}
		}
	}
}

@(private)
build_bitmap_fallback_atlas :: proc() -> (sys: Font_Atlas_System, rgba_pixels: []u8) {
	bmp := build_font_atlas_rgba()
	rgba_pixels = make([]u8, len(bmp))
	copy(rgba_pixels, bmp[:])
	sys = Font_Atlas_System{
		using_ttf = false,
		tex_w     = FONT_ATLAS_W,
		tex_h     = FONT_ATLAS_H,
		white_uv  = {0.5 / f32(FONT_ATLAS_W), 0.5 / f32(FONT_ATLAS_H)},
	}
	fmt.println("No serif TTF found - falling back to built-in 5x7 bitmap font atlas")
	return sys, rgba_pixels
}

@(private)
emit_bitmap_text_fallback :: proc(verts: ^[dynamic]VertexUI, max_verts: int, x, y, px_size: f32, col: Vec4, text: string) {
	bmp_scale := px_size / 8.0
	cx := math.round(x)
	sy := math.round(y)
	step := 6.0 * bmp_scale
	gw := max(math.round(6.0 * bmp_scale), 1.0)
	gh := max(math.round(8.0 * bmp_scale), 1.0)
	inv_w := 1.0 / f32(FONT_ATLAS_W)
	inv_h := 1.0 / f32(FONT_ATLAS_H)

	for raw_r in text {
		if raw_r == '\n' {
			cx = math.round(x)
			sy = math.round(sy + gh)
			continue
		}
		r := normalize_render_rune(raw_r)
		if r == ' ' {
			cx += step
			continue
		}
		if r < 33 || r >= 127 {
			continue
		}
		if len(verts^) + 6 > max_verts {
			return
		}
		idx := int(r) - 32
		tx := f32((idx % 16) * 8 + 1)
		ty := f32((idx / 16) * 8 + 1)
		u0 := tx * inv_w
		v0 := ty * inv_h
		u1 := (tx + 5.0) * inv_w
		v1 := (ty + 7.0) * inv_h
		gx := math.floor(cx + 0.5)

		append(verts,
			VertexUI{{gx,      sy},      {u0, v0}, col, {}},
			VertexUI{{gx + gw, sy},      {u1, v0}, col, {}},
			VertexUI{{gx + gw, sy + gh}, {u1, v1}, col, {}},
			VertexUI{{gx,      sy},      {u0, v0}, col, {}},
			VertexUI{{gx + gw, sy + gh}, {u1, v1}, col, {}},
			VertexUI{{gx,      sy + gh}, {u0, v1}, col, {}},
		)
		cx += step
	}
}
