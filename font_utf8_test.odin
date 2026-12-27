package tea_merchant

import "core:testing"

@(test)
non_ascii_runes_normalize_to_visible_glyphs :: proc(t: ^testing.T) {
	testing.expect_value(t, normalize_render_rune('A'), 'A')
	testing.expect_value(t, normalize_render_rune(0x2014), '-') // em-dash
	testing.expect_value(t, normalize_render_rune(0x2013), '-') // en-dash
	testing.expect_value(t, normalize_render_rune(0x2019), '\'') // right single quote
	testing.expect_value(t, normalize_render_rune(0x201C), '"') // left double quote
	testing.expect_value(t, normalize_render_rune(0x00B7), '*') // middle dot
	testing.expect_value(t, normalize_render_rune(0x00D7), 'x') // multiply sign
	testing.expect_value(t, normalize_render_rune(0x4E2D), '?') // unknown non-ASCII -> visible fallback

	// Bitmap fallback measurement includes normalized runes instead of dropping them to 0 width.
	sys := Font_Atlas_System{using_ttf = false}
	w := font_measure_text(&sys, "a\u2014b", 16.0)
	testing.expect(t, w > 30.0, "em-dash contributes advance width instead of being dropped")

	// Bitmap fallback renders backtick and curly braces with non-empty glyph rows.
	for ch in ([3]u8{'`', '{', '}'}) {
		rows := glyph_rows(ch)
		non_zero := false
		for b in rows {
			if b != 0 { non_zero = true }
		}
		testing.expect(t, non_zero, "printable ASCII bitmap glyph must not be blank")
	}

	// ui_ascii_normalize preserves visible fallback for unsupported runes and maps modifier apostrophe.
	testing.expect_value(t, ui_ascii_normalize("A\u02BCs"), "A's")
	testing.expect_value(t, ui_ascii_normalize("x\u4E2Dy"), "x?y")
}
