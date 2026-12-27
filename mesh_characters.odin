package tea_merchant

import "core:math"

// =========================================================================
// 4. HEROIC STYLIZED MID-QING CHARACTERS (Ashen / Dragonwilds / Undaunted)
//    Museum-grade procedural sculpting: Elder Lao Gu (age 61), close-up
//    articulated 1st-person hands, all 5 Mid-Qing traveler classes, Lin Cheng,
//    seated counter heroes, Qing cloth boots & bangtui, donkey head & crane.
// =========================================================================

// Warm sculptural mineral-ochre skin palette calibrated to activate world.hlsl skin_mask = 1.0
// (warm subsurface scattering, clean satin skin roughness, ZERO plaster grain!).
@(private)
SKIN_SUNLIT :: Vec4{0.84, 0.62, 0.45, MAT_MATTE}
@(private)
SKIN_BROW   :: Vec4{0.88, 0.66, 0.49, MAT_MATTE}
@(private)
SKIN_CHEEK  :: Vec4{0.82, 0.58, 0.42, MAT_MATTE}
@(private)
SKIN_SHADE  :: Vec4{0.78, 0.555, 0.40, MAT_MATTE}
@(private)
SKIN_SOCKET :: Vec4{0.775, 0.550, 0.395, MAT_MATTE}
@(private)
SKIN_HAND   :: Vec4{0.84, 0.62, 0.45, MAT_MATTE}


// =========================================================================
// 4A. FILE-PRIVATE SCULPTING & SAFETY HELPERS (Zero NaN, Outward Winding)
// =========================================================================
@(private="file")
is_finite_f32 :: proc(x: f32) -> bool {
	return !math.is_nan(x) && !math.is_inf(x)
}

@(private="file")
is_finite_vec3 :: proc(v: Vec3) -> bool {
	return is_finite_f32(v.x) && is_finite_f32(v.y) && is_finite_f32(v.z)
}

// Keeps dermal skin RGB cleanly on the world.hlsl skin_mask == 1.0 plateau
// (accounting for [0.9575, 1.0425] brush gain) while preserving exact .w tag.
@(private="file")
apex_skin :: proc(c: Vec4) -> Vec4 {
	r  := clamp(c.x, f32(0.760), f32(0.935))
	rg := clamp(c.x - c.y, f32(0.195), f32(0.245))
	gb := clamp(c.y - c.z, f32(0.150), f32(0.185))
	return {r, r - rg, r - rg - gb, c.w}
}

// Pass-5 Singularity dermal shading harmony: warm subsurface blush & anatomical AO strictly inside world.hlsl skin_mask == 1.0.
@(private="file")
z1_skin :: proc(c: Vec4, blush, ao: f32) -> Vec4 {
	b := clamp(blush, f32(0.0), f32(1.0))
	a := clamp(ao, f32(0.0), f32(1.0))
	s := apex_skin(c)
	r  := clamp(s.x + 0.016 * b - 0.040 * a, f32(0.770), f32(0.932))
	rg := clamp((s.x - s.y) + 0.018 * b - 0.009 * a, f32(0.196), f32(0.244))
	gb := clamp((s.y - s.z) - 0.010 * b - 0.005 * a, f32(0.152), f32(0.184))
	return {r, r - rg, r - rg - gb, c.w}
}

@(private="file")
z1_ellip_weight :: proc(q, C, R: Vec3) -> f32 {
	dx := (q.x - C.x) / R.x
	dy := (q.y - C.y) / R.y
	dz := (q.z - C.z) / R.z
	t := max(f32(0.0), 1.0 - (dx * dx + dy * dy + dz * dz))
	return t * t * (3.0 - 2.0 * t)
}

@(private="file")
z1_head_dermal_weights :: proc(pos, p: Vec3, is_neck := false) -> (blush, ao: f32) {
	q := pos - p
	q.x = abs(q.x)
	blush = max(
		0.94 * z1_ellip_weight(q, {0.064, -0.025,  0.105}, {0.046, 0.034, 0.038}),
		max(
			0.68 * z1_ellip_weight(q, {0.000, -0.026,  0.145}, {0.021, 0.018, 0.024}),
			0.88 * z1_ellip_weight(q, {0.109, -0.013, -0.012}, {0.025, 0.048, 0.030}),
		),
	)
	ao = max(
		0.87 * z1_ellip_weight(q, {0.047,  0.019, 0.103}, {0.042, 0.019, 0.034}),
		max(
			0.92 * z1_ellip_weight(q, {0.012, -0.044, 0.119}, {0.013, 0.012, 0.024}),
			max(
				0.74 * z1_ellip_weight(q, {0.000, -0.079, 0.107}, {0.037, 0.014, 0.022}),
				0.79 * z1_ellip_weight(q, {0.047, -0.106, 0.054}, {0.062, 0.029, 0.068}),
			),
		),
	)
	if is_neck {
		tc := max(f32(0.0), 1.0 - abs(q.y + 0.190) / 0.047)
		ao = max(ao, 0.91 * tc * tc * (3.0 - 2.0 * tc))
	}
	return blush, ao
}

// Pass-5 scalar Catmull-Rom spline evaluator for smooth lathe profiles.
@(private="file")
s1_catmull_rom_f32 :: proc(p0, p1, p2, p3, t: f32) -> f32 {
	t2 := t * t
	t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
}

// Pass-5 curved tapered filament tube with parallel-transport frames and dedicated flat cap rims.
@(private="file")
s1_emit_curved_filament :: proc(
	m: ^Mesh_Data,
	p: Vec3,
	s: f32,
	A, B, C, D: Vec3,
	r0: f32,
	k_seed: int,
	ax_steps, rad_segs: int,
	lo, mid, hi: Vec4,
	add_wave := true,
) {
	if ax_steps < 2 || rad_segs < 3 || r0 <= 1e-6 {
		return
	}
	n_pts := ax_steps + 1
	pts := make([]Vec3, n_pts, context.temp_allocator)
	rads := make([]f32, n_pts, context.temp_allocator)
	cols := make([]Vec4, n_pts, context.temp_allocator)
	fk := f32(k_seed)
	blend_hi := mix_rgb(mid, hi, 0.22 + 0.19 * f32(k_seed % 4))
	for i in 0 ..= ax_steps {
		t := f32(i) / f32(ax_steps)
		q := cubic_bezier(A, B, C, D, t)
		if add_wave {
			q.x += r0 * 0.46 * math.sin(math.TAU * t + 1.7 * fk) * math.sin(math.PI * t)
		}
		pts[i] = p + Vec3{s * q.x, q.y, q.z}
		rads[i] = max(r0 * (1.0 - 0.91 * t) * (1.0 + 0.18 * math.sin(math.PI * t)), f32(5e-5))
		vc := mix_rgb(lo, blend_hi, 0.32 + 0.68 * t)
		vc.w = MAT_MATTE
		cols[i] = vc
	}
	add_clean_tube_polyline(m, pts, rads, cols, rad_segs, false, true, {0, 0, 1})
}

// Pass-5 discrete healed Chan monk forehead ordination incense dots (6 jieba in 2 rows)
// projected directly onto the refined 32x24 forehead triangles via XY barycentrics.
@(private="file")
s1_emit_monk_jieba_dots :: proc(
	m: ^Mesh_Data,
	G_all: ^[2][32][24]Vec3,
	N_all: ^[2][32][24]Vec3,
	p: Vec3,
	local_skin: Vec4,
) {
	project_forehead :: proc(G_all, N_all: ^[2][32][24]Vec3, tx, ty: f32) -> (hit_p, hit_n: Vec3, ok: bool) {
		best_z := f32(-1e9)
		best_p := Vec3{tx, ty, 0}
		best_n := Vec3{0, 0, 1}
		found := false

		test_tri :: proc(a, b, c, na, nb, nc: Vec3, tx, ty: f32) -> (hp, hn: Vec3, valid: bool) {
			d0x, d0y := b.x - a.x, b.y - a.y
			d1x, d1y := c.x - a.x, c.y - a.y
			denom := d0x * d1y - d1x * d0y
			if abs(denom) < 1e-12 {
				return {}, {}, false
			}
			inv := 1.0 / denom
			rx, ry := tx - a.x, ty - a.y
			u := (rx * d1y - d1x * ry) * inv
			v := (d0x * ry - rx * d0y) * inv
			w := 1.0 - u - v
			if u >= -2e-3 && v >= -2e-3 && w >= -2e-3 {
				cu := clamp(u, f32(0.0), f32(1.0))
				cv := clamp(v, f32(0.0), f32(1.0))
				cw := max(f32(0.0), 1.0 - cu - cv)
				s_w := cu + cv + cw
				if s_w > 1e-6 {
					cu /= s_w; cv /= s_w; cw /= s_w
				}
				hp = a * cw + b * cu + c * cv
				hn = safe_norm(na * cw + nb * cu + nc * cv, {0, 0, 1})
				return hp, hn, true
			}
			return {}, {}, false
		}

		for hi in 0 ..< 2 {
			for r in 26 ..< 31 {
				for j in 0 ..< 10 {
					p00 := G_all[hi][r][j]
					p01 := G_all[hi][r][j + 1]
					p10 := G_all[hi][r + 1][j]
					p11 := G_all[hi][r + 1][j + 1]
					n00 := N_all[hi][r][j]
					n01 := N_all[hi][r][j + 1]
					n10 := N_all[hi][r + 1][j]
					n11 := N_all[hi][r + 1][j + 1]
					if hp, hn, v0 := test_tri(p00, p01, p11, n00, n01, n11, tx, ty); v0 && hp.z > best_z {
						best_z = hp.z; best_p = hp; best_n = hn; found = true
					}
					if hp, hn, v1 := test_tri(p00, p11, p10, n00, n11, n10, tx, ty); v1 && hp.z > best_z {
						best_z = hp.z; best_p = hp; best_n = hn; found = true
					}
				}
			}
		}
		return best_p, best_n, found
	}

	xs := [3]f32{-0.014, 0.0, 0.014}
	ys := [2]f32{0.071, 0.084}
	radii := [4]f32{0.00105, 0.00178, 0.00218, 0.00252}
	heights := [4]f32{0.00024, 0.00038, 0.00029, 0.000065}
	ochre_dark := Vec4{0.335, 0.167, 0.071, MAT_MATTE}
	c_center := Vec4{0.215, 0.102, 0.042, MAT_MATTE}
	ring_cols := [4]Vec4{
		{0.265, 0.128, 0.052, MAT_MATTE},
		{0.335, 0.167, 0.071, MAT_MATTE},
		{0.425, 0.235, 0.116, MAT_MATTE},
		mix_rgb(local_skin, ochre_dark, 0.18),
	}
	ring_cols[3].w = MAT_MATTE

	SECS :: 24
	for yi in 0 ..< 2 {
		for xi in 0 ..< 3 {
			cx := p.x + xs[xi]
			cy := p.y + ys[yi]
			cp, cn, cok := project_forehead(G_all, N_all, cx, cy)
			if !cok {
				continue
			}
			center_pos := cp + cn * 0.00018
			rpos: [4][SECS]Vec3
			rsrf_n: [4][SECS]Vec3
			for ri in 0 ..< 4 {
				for j in 0 ..< SECS {
					a := math.TAU * f32(j) / f32(SECS)
					sx := cx + radii[ri] * math.cos(a)
					sy := cy + radii[ri] * 0.92 * math.sin(a)
					sp, sn, sok := project_forehead(G_all, N_all, sx, sy)
					if !sok {
						sp = cp + Vec3{sx - cx, sy - cy, 0}
						sn = cn
					}
					rpos[ri][j] = sp + sn * heights[ri]
					rsrf_n[ri][j] = sn
				}
			}

			// Area-weighted outward smooth normals (blending outer ring cleanly into surface normal)
			cn_acc := Vec3{0, 0, 0}
			rn_acc: [4][SECS]Vec3
			for j in 0 ..< SECS {
				jn := (j + 1) % SECS
				cr := vec3_cross(rpos[0][j] - center_pos, rpos[0][jn] - center_pos)
				if mesh_dot(cr, cn) < 0 { cr = -cr }
				cn_acc += cr
				rn_acc[0][j] += cr
				rn_acc[0][jn] += cr
			}
			for ri in 0 ..< 3 {
				for j in 0 ..< SECS {
					jn := (j + 1) % SECS
					a_p := rpos[ri][j]
					b_p := rpos[ri][jn]
					c_p := rpos[ri + 1][jn]
					d_p := rpos[ri + 1][j]
					cr0 := vec3_cross(b_p - a_p, c_p - a_p)
					if mesh_dot(cr0, rsrf_n[ri][j]) < 0 { cr0 = -cr0 }
					cr1 := vec3_cross(c_p - a_p, d_p - a_p)
					if mesh_dot(cr1, rsrf_n[ri][j]) < 0 { cr1 = -cr1 }
					rn_acc[ri][j] += cr0 + cr1
					rn_acc[ri][jn] += cr0
					rn_acc[ri + 1][jn] += cr0 + cr1
					rn_acc[ri + 1][j] += cr1
				}
			}

			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{center_pos, safe_norm(cn_acc, cn), c_center, {0.5, 0.5}})
			rbase := u32(len(m.verts))
			for ri in 0 ..< 4 {
				for j in 0 ..< SECS {
					nrm := safe_norm(rn_acc[ri][j], rsrf_n[ri][j])
					if ri == 3 {
						nrm = safe_norm(lerp_vec3(nrm, rsrf_n[ri][j], 0.72), rsrf_n[ri][j])
					}
					append(&m.verts, Vertex3D{rpos[ri][j], nrm, ring_cols[ri], {f32(j) / f32(SECS), f32(ri + 1) / 4.0}})
				}
			}
			for j in 0 ..< SECS {
				jn := (j + 1) % SECS
				emit_indexed_tri_out(m, c_idx, rbase + u32(j), rbase + u32(jn), 1e-22)
			}
			for ri in 0 ..< 3 {
				row0 := rbase + u32(ri * SECS)
				row1 := rbase + u32((ri + 1) * SECS)
				for j in 0 ..< SECS {
					jn := (j + 1) % SECS
					emit_indexed_tri_out(m, row0 + u32(j), row0 + u32(jn), row1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, row0 + u32(j), row1 + u32(jn), row1 + u32(j), 1e-22)
				}
			}
		}
	}
}

@(private="file")
z1_monotone_slopes :: proc(xs, ys, ds: []f32, zero_first := false) {
	n := len(ys)
	if n < 2 {
		return
	}
	secs := make([]f32, n - 1, context.temp_allocator)
	for i in 0 ..< n - 1 {
		dx := xs[i + 1] - xs[i]
		secs[i] = (abs(dx) > 1e-7) ? ((ys[i + 1] - ys[i]) / dx) : 0.0
	}
	ds[0] = zero_first ? 0.0 : secs[0]
	ds[n - 1] = secs[n - 2]
	for i in 1 ..< n - 1 {
		d0, d1 := secs[i - 1], secs[i]
		if d0 * d1 > 0.0 {
			ds[i] = 2.0 * d0 * d1 / (d0 + d1)
		} else {
			ds[i] = 0.0
		}
	}
}

@(private="file")
z1_hermite_seg :: proc(y0, y1, m0, m1, h, u: f32) -> f32 {
	u2 := u * u
	u3 := u2 * u
	return (2.0 * u3 - 3.0 * u2 + 1.0) * y0 +
		(u3 - 2.0 * u2 + u) * h * m0 +
		(-2.0 * u3 + 3.0 * u2) * y1 +
		(u3 - u2) * h * m1
}

// Monotone angular zipper seamlessly connecting two closed periodic rings of unequal sector counts.
@(private="file")
z1_zip_periodic_rings :: proc(m: ^Mesh_Data, ring_a, ring_b: []u32) {
	na := len(ring_a)
	nb := len(ring_b)
	if na < 3 || nb < 3 {
		return
	}
	ia, ib := 0, 0
	for ia < na || ib < nb {
		next_a := (ia < na) ? (f32(ia + 1) / f32(na)) : f32(2.0)
		next_b := (ib < nb) ? (f32(ib + 1) / f32(nb)) : f32(2.0)
		a0 := ring_a[ia % na]
		b0 := ring_b[ib % nb]
		if ia < na && ib < nb && abs(next_a - next_b) < 1e-5 {
			a1 := ring_a[(ia + 1) % na]
			b1 := ring_b[(ib + 1) % nb]
			emit_indexed_tri_out(m, a0, a1, b1, 1e-18)
			emit_indexed_tri_out(m, a0, b1, b0, 1e-18)
			ia += 1
			ib += 1
		} else if next_a < next_b {
			a1 := ring_a[(ia + 1) % na]
			emit_indexed_tri_out(m, a0, a1, b0, 1e-18)
			ia += 1
		} else {
			b1 := ring_b[(ib + 1) % nb]
			emit_indexed_tri_out(m, a0, b1, b0, 1e-18)
			ib += 1
		}
	}
}

// Pass-4 seamless continuous clavicle-deltoid-bicep raglan sleeve loft (80x64 periodic rings).
// Eliminates boxy or proud protruding shoulder domes by curving smoothly inward over the shoulder
// and sloping naturally downward into the upper-arm sleeve with soft gravity cloth creases.
@(private="file")
z1_add_continuous_raglan_sleeve :: proc(
	m: ^Mesh_Data,
	S, E: Vec3,
	s, r, h: f32,
	cloth, thread: Vec4,
	sip_mode := false,
	out_ring_idx: ^[80]u32 = nil,
	out_u: ^Vec3 = nil,
	out_v: ^Vec3 = nil,
) {
	N :: 80
	H :: 64
	axis := E - S
	L := math.sqrt(mesh_dot(axis, axis))
	if L <= 0.10 || r <= 1e-4 || h <= 1e-4 {
		return
	}
	D := axis / L
	U := safe_norm(vec3_cross(D, {0, 0, 1}), {1, 0, 0})
	V := vec3_cross(D, U)
	if out_u != nil { out_u^ = U }
	if out_v != nil { out_v^ = V }

	ax_mul: f32 = sip_mode ? (0.82 / 0.54) : 1.0
	t_st := [9]f32{0.000, 0.125, 0.250, 0.375, 0.500, 0.625, 0.750, 0.875, 1.000}
	ax_st := [9]f32{-h, -0.92 * h, -0.68 * h, -0.31 * h, 0.0, 0.13 * L * ax_mul, 0.26 * L * ax_mul, 0.40 * L * ax_mul, 0.54 * L * ax_mul}
	of_st := [9]f32{0.042, 0.038, 0.029, 0.017, 0.008, 0.003, 0.0, 0.0, 0.0}
	ru_st := [9]f32{0.000, 0.390, 0.690, 0.890, 0.985, 1.045, 1.070, 1.045, 1.020}
	rv_st := [9]f32{0.000, 0.440, 0.760, 0.950, 1.035, 1.065, 1.070, 1.045, 1.020}

	d_ax, d_of, d_ru, d_rv: [9]f32
	z1_monotone_slopes(t_st[:], ax_st[:], d_ax[:], true)
	z1_monotone_slopes(t_st[:], of_st[:], d_of[:], true)
	z1_monotone_slopes(t_st[:], ru_st[:], d_ru[:], false)
	z1_monotone_slopes(t_st[:], rv_st[:], d_rv[:], false)

	ca_arr, sa_arr: [N]f32
	for j in 0 ..< N {
		a := math.TAU * f32(j) / f32(N)
		ca_arr[j] = math.cos(a)
		sa_arr[j] = math.sin(a)
	}

	grid := make([][N]Vec3, H + 1, context.temp_allocator)
	qdir := make([][N]Vec3, H + 1, context.temp_allocator)
	vcol := make([][N]Vec4, H + 1, context.temp_allocator)

	crown_p := S + D * (-h) - Vec3{s * 0.042, 0, 0}
	crown_c := cloth
	crown_c.w = cloth.w

	for i in 1 ..= H {
		t := f32(i) / f32(H)
		seg := min(int(t * 8.0), 7)
		u := t * 8.0 - f32(seg)
		step_h := f32(0.125)
		axial  := z1_hermite_seg(ax_st[seg], ax_st[seg + 1], d_ax[seg], d_ax[seg + 1], step_h, u)
		offset := z1_hermite_seg(of_st[seg], of_st[seg + 1], d_of[seg], d_of[seg + 1], step_h, u)
		ru     := max(z1_hermite_seg(ru_st[seg], ru_st[seg + 1], d_ru[seg], d_ru[seg + 1], step_h, u), f32(0.01))
		rv     := max(z1_hermite_seg(rv_st[seg], rv_st[seg + 1], d_rv[seg], d_rv[seg + 1], step_h, u), f32(0.01))

		ru_eff := r * ru
		rv_eff := r * rv
		if sip_mode && i >= H - 16 {
			bl := smoothstep(f32(H - 16), f32(H), f32(i))
			ru_eff = lerp_f32(ru_eff, 0.082, bl)
			rv_eff = lerp_f32(rv_eff, 0.082, bl)
		}

		C := S + D * axial - Vec3{s * offset, 0, 0}
		st_s := math.sin(math.PI * t)
		w := st_s * st_s * smoothstep(0.18, 0.52, t)

		for j in 0 ..< N {
			a := math.TAU * f32(j) / f32(N)
			ca, sa := ca_arr[j], sa_arr[j]
			Q := U * ca + V * sa
			g := max(f32(0.0), -s * Q.x)
			dr := w * (0.00115 * math.cos(7.0 * a + 1.7 * t) + 0.00055 * math.cos(13.0 * a - 2.4 * t) - 0.00135 * g * g)
			if sip_mode && i >= H - 16 {
				dr *= (1.0 - smoothstep(f32(H - 16), f32(H), f32(i)))
			}
			P := C + U * ((ru_eff + dr) * ca) + V * ((rv_eff + dr) * sa) - Vec3{0, 0.0016 * w * g, 0}
			grid[i][j] = P
			qdir[i][j] = Q

			ao_f := 1.0 - 0.105 * w * g * g
			seam_cos := max(f32(0.0), math.cos(a - 0.72 * s))
			seam_t := 0.045 * w * math.pow(seam_cos, 96.0)
			vc := mix_rgb(scale_rgb(cloth, ao_f), thread, seam_t)
			vc.w = cloth.w
			vcol[i][j] = vc
		}
	}
	for j in 0 ..< N {
		grid[0][j] = crown_p
	}

	crown_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{crown_p, -D, crown_c, {0.5, 0.0}})

	ring_base := u32(len(m.verts))
	for i in 1 ..= H {
		for j in 0 ..< N {
			jp := (j + N - 1) % N
			jn := (j + 1) % N
			pa := grid[i][jn] - grid[i][jp]
			pt := (i == H) ? (grid[H][j] - grid[H - 1][j]) : (grid[i + 1][j] - grid[i - 1][j])
			cr := vec3_cross(pa, pt)
			nrm := safe_norm(cr, qdir[i][j])
			if mesh_dot(nrm, qdir[i][j]) < 0 {
				nrm = -nrm
			}
			append(&m.verts, Vertex3D{grid[i][j], nrm, vcol[i][j], {f32(j) / f32(N), f32(i) / f32(H)}})
		}
	}

	// Single crown pole fan
	for j in 0 ..< N {
		jn := (j + 1) % N
		emit_indexed_tri_out(m, crown_idx, ring_base + u32(jn), ring_base + u32(j), 1e-18)
	}
	// Interior rings
	st := u32(N)
	for i in 0 ..< H - 1 {
		r0 := ring_base + u32(i) * st
		r1 := ring_base + u32(i + 1) * st
		for j in 0 ..< N {
			jn := (j + 1) % N
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
		}
	}

	if out_ring_idx != nil {
		last_r := ring_base + u32(H - 1) * st
		for j in 0 ..< N {
			out_ring_idx[j] = last_r + u32(j)
		}
	}
}

// Pass-4 high-resolution contrasting cloth mend patch with 40 individual diagonal whip-stitches (10 per edge).
@(private="file")
z1_emit_whip_stitched_patch :: proc(
	m: ^Mesh_Data,
	nx, ny: int,
	pg: []Vec3, // (ny+1)*(nx+1) lifted patch surface
	pn: []Vec3, // (ny+1)*(nx+1) underlying cloth outward unit normals
	bg: []Vec3, // (ny+1)*(nx+1) unlifted underlying cloth surface (for whip-stitch anchoring)
	patch_col: Vec4,
) {
	if nx < 2 || ny < 2 {
		return
	}
	stride := nx + 1
	n_out := make([]Vec3, (ny + 1) * stride, context.temp_allocator)
	for iy in 0 ..= ny {
		for ix in 0 ..= nx {
			du := pg[iy * stride + min(ix + 1, nx)] - pg[iy * stride + max(ix - 1, 0)]
			dv := pg[min(iy + 1, ny) * stride + ix] - pg[max(iy - 1, 0) * stride + ix]
			n := safe_norm(vec3_cross(du, dv), pn[iy * stride + ix])
			if mesh_dot(n, pn[iy * stride + ix]) < 0 {
				n = -n
			}
			n_out[iy * stride + ix] = n
		}
	}
	base := u32(len(m.verts))
	for iy in 0 ..= ny {
		for ix in 0 ..= nx {
			is_edge := (ix == 0 || ix == nx || iy == 0 || iy == ny)
			vc := is_edge ? scale_rgb(patch_col, 0.91) : patch_col
			vc.w = patch_col.w
			append(&m.verts, Vertex3D{pg[iy * stride + ix], n_out[iy * stride + ix], vc, {f32(ix) / f32(nx), f32(iy) / f32(ny)}})
		}
	}
	for iy in 0 ..< ny {
		for ix in 0 ..< nx {
			a := base + u32(iy * stride + ix)
			b := a + 1
			c := a + u32(stride) + 1
			d := a + u32(stride)
			emit_indexed_tri_out(m, a, b, c, 1e-20)
			emit_indexed_tri_out(m, a, c, d, 1e-20)
		}
	}

	// Bilinear sampler extending smoothly slightly beyond patch rim [-1.15, 1.15] onto underlying cloth
	sample_grid_ext :: proc(arr: []Vec3, nx, ny: int, a, b: f32) -> Vec3 {
		st := nx + 1
		fx := (a + 1.0) * 0.5 * f32(nx)
		fy := (b + 1.0) * 0.5 * f32(ny)
		ix := clamp(int(math.floor(fx)), 0, nx - 1)
		iy := clamp(int(math.floor(fy)), 0, ny - 1)
		ux := fx - f32(ix)
		uy := fy - f32(iy)
		p0 := arr[iy * st + ix] * (1.0 - ux) + arr[iy * st + ix + 1] * ux
		p1 := arr[(iy + 1) * st + ix] * (1.0 - ux) + arr[(iy + 1) * st + ix + 1] * ux
		return p0 * (1.0 - uy) + p1 * uy
	}

	th_a := Vec4{0.545, 0.482, 0.350, MAT_MATTE}
	th_b := Vec4{0.443, 0.403, 0.318, MAT_MATTE}
	corners := [4]Vec2{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
	for ei in 0 ..< 4 {
		A := corners[ei]
		B := corners[(ei + 1) % 4]
		T := (B - A) * 0.5
		W := Vec2{T.y, -T.x} // outward in patch UV
		for k in 0 ..< 10 {
			M := A + (B - A) * ((f32(k) + 0.5) / 10.0)
			col := ((ei * 10 + k) % 2 == 0) ? th_a : th_b
			spts: [13]Vec3
			srad: [13]f32
			scol: [13]Vec4
			for i in 0 ..= 12 {
				t := f32(i) / 12.0
				uv := M + T * (0.115 * (t - 0.5)) + W * (0.22 * (t - 0.5))
				H := sample_grid_ext(bg, nx, ny, uv.x, uv.y)
				N := safe_norm(sample_grid_ext(pn, nx, ny, uv.x, uv.y), {0, 0, 1})
				spts[i] = H + N * (0.00020 + 0.00135 * (1.0 - t) + 0.00135 * math.sin(math.PI * t))
				srad[i] = 0.00043
				scol[i] = col
			}
			add_clean_tube_polyline(m, spts[:], srad[:], scol[:], 8, false, true, {0, 1, 0})
		}
	}
}

@(private="file")
emit_indexed_tri_out :: proc(m: ^Mesh_Data, a, b, c: u32, eps2 := f32(1e-20)) {
	if a == b || b == c || c == a {
		return
	}
	pa, pb, pc := m.verts[a].pos, m.verts[b].pos, m.verts[c].pos
	if !is_finite_vec3(pa) || !is_finite_vec3(pb) || !is_finite_vec3(pc) {
		return
	}
	cr := vec3_cross(pb - pa, pc - pa)
	l2 := mesh_dot(cr, cr)
	if !is_finite_f32(l2) || l2 <= eps2 {
		return
	}
	nref := m.verts[a].normal + m.verts[b].normal + m.verts[c].normal
	d := mesh_dot(cr, nref)
	if d > 0 {
		append(&m.indices, a, b, c)
	} else if d < 0 {
		append(&m.indices, a, c, b)
	}
}

// Single-source-of-truth flexed bamboo biandan carrying pole center & radius for Lao Gu.
@(private="file")
merchant_pole_pt :: proc(x: f32) -> Vec3 {
	u := abs(x)
	t := u / 0.655
	h := clamp((u - 0.500) / 0.155, f32(0.0), f32(1.0))
	w := h * h * (3.0 - 2.0 * h)
	q := t * t * (1.0 - 0.22 * w) + 0.22 * w
	if u >= 0.655 {
		return {x, 1.292 - (u - 0.655) * 0.02, -0.135 - (u - 0.655) * 0.02}
	}
	return {x, 1.355 - 0.063 * q, -0.075 - 0.060 * q}
}

@(private="file")
merchant_pole_rad :: proc(x: f32) -> f32 {
	t := min(abs(x) / 0.655, f32(1.0))
	return 0.026 - 0.0052 * t * t
}
@(private="file")
safe_norm :: proc(v, fallback: Vec3) -> Vec3 {
	for q in ([2]Vec3{v, fallback}) {
		l2 := mesh_dot(q, q)
		if l2 > 1e-20 && l2 < 1e30 {
			return q / math.sqrt(l2)
		}
	}
	return {0, 1, 0}
}

@(private="file")
scale_rgb :: proc(c: Vec4, k: f32) -> Vec4 {
	return {
		clamp(c.x * k, f32(0.0), f32(1.0)),
		clamp(c.y * k, f32(0.0), f32(1.0)),
		clamp(c.z * k, f32(0.0), f32(1.0)),
		c.w,
	}
}

@(private="file")
mix_rgb :: proc(a, b: Vec4, t: f32) -> Vec4 {
	u := clamp(t, f32(0.0), f32(1.0))
	return {
		lerp_f32(a.x, b.x, u),
		lerp_f32(a.y, b.y, u),
		lerp_f32(a.z, b.z, u),
		a.w,
	}
}

// RGB-only subtle baked ambient occlusion & warm/cool bounce shift preserving exact MAT tag in .w.
@(private="file")
char_ao :: proc(c: Vec4, occlusion, warmth: f32) -> Vec4 {
	a := clamp(occlusion, f32(0.0), f32(0.22))
	w := clamp(warmth, f32(-1.0), f32(1.0))
	return {
		clamp(c.x * (1.0 - a) * (1.0 + 0.046 * w), f32(0.0), f32(1.0)),
		clamp(c.y * (1.0 - a) * (1.0 + 0.009 * w), f32(0.0), f32(1.0)),
		clamp(c.z * (1.0 - a) * (1.0 - 0.038 * w), f32(0.0), f32(1.0)),
		c.w,
	}
}

@(private="file")
spow :: proc(v, p: f32) -> f32 {
	if abs(v) < 1e-6 {
		return 0.0
	}
	r := math.pow(abs(v), p)
	return (v < 0) ? -r : r
}

@(private="file")
emit_tri_flat_out :: proc(m: ^Mesh_Data, a, b, c, out_ref: Vec3, col: Vec4) {
	cr := vec3_cross(b - a, c - a)
	l2 := mesh_dot(cr, cr)
	if l2 < 1e-16 {
		return
	}
	n := cr / math.sqrt(l2)
	base := u32(len(m.verts))
	if mesh_dot(n, out_ref) < 0 {
		n = -n
		append(&m.verts, Vertex3D{a, n, col, {0, 0}}, Vertex3D{c, n, col, {0, 0}}, Vertex3D{b, n, col, {0, 0}})
	} else {
		append(&m.verts, Vertex3D{a, n, col, {0, 0}}, Vertex3D{b, n, col, {0, 0}}, Vertex3D{c, n, col, {0, 0}})
	}
	append(&m.indices, base, base + 1, base + 2)
}

@(private="file")
emit_quad_flat_out :: proc(m: ^Mesh_Data, a, b, c, d, out_ref: Vec3, col: Vec4) {
	cr0 := vec3_cross(b - a, c - a)
	cr1 := vec3_cross(c - a, d - a)
	raw := cr0 + cr1
	l2 := mesh_dot(raw, raw)
	if l2 < 1e-16 {
		emit_tri_flat_out(m, a, b, c, out_ref, col)
		emit_tri_flat_out(m, a, c, d, out_ref, col)
		return
	}
	n := raw / math.sqrt(l2)
	flip := mesh_dot(n, out_ref) < 0
	if flip {
		n = -n
	}
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{a, n, col, {0, 0}},
		Vertex3D{b, n, col, {0, 0}},
		Vertex3D{c, n, col, {0, 0}},
		Vertex3D{d, n, col, {0, 0}},
	)
	if flip {
		append(&m.indices, base, base + 2, base + 1, base, base + 3, base + 2)
	} else {
		append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
	}
}

@(private="file")
emit_tri_smooth_out :: proc(m: ^Mesh_Data, a, b, c, na, nb, nc: Vec3, ca, cb, cc: Vec4) {
	cr := vec3_cross(b - a, c - a)
	if mesh_dot(cr, cr) < 1e-16 {
		return
	}
	out_ref := na + nb + nc
	base := u32(len(m.verts))
	if mesh_dot(cr, out_ref) < 0 {
		append(&m.verts, Vertex3D{a, na, ca, {0, 0}}, Vertex3D{c, nc, cc, {0, 0}}, Vertex3D{b, nb, cb, {0, 0}})
	} else {
		append(&m.verts, Vertex3D{a, na, ca, {0, 0}}, Vertex3D{b, nb, cb, {0, 0}}, Vertex3D{c, nc, cc, {0, 0}})
	}
	append(&m.indices, base, base + 1, base + 2)
}

// Degenerate-free sculpted ellipsoid with unique south & north pole fans (ZERO zero-area pole triangles!).
@(private="file")
add_sculpted_ellipsoid :: proc(m: ^Mesh_Data, center, radii: Vec3, yaw: f32, rings, segs: int, col: Vec4) {
	if rings < 2 || segs < 3 || radii.x < 1e-6 || radii.y < 1e-6 || radii.z < 1e-6 {
		return
	}
	inv_r := Vec3{1.0 / radii.x, 1.0 / radii.y, 1.0 / radii.z}
	south_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + rot_y({0, -radii.y, 0}, yaw), {0, -1, 0}, col, {0.5, 0.0}})
	north_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + rot_y({0,  radii.y, 0}, yaw), {0,  1, 0}, col, {0.5, 1.0}})

	inner_rings := rings - 1
	ring_start := u32(len(m.verts))
	for r in 1 ..< rings {
		phi := -math.PI * 0.5 + math.PI * f32(r) / f32(rings)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< segs {
			t := math.TAU * f32(s) / f32(segs)
			l := Vec3{math.cos(t) * cy, sy, math.sin(t) * cy}
			p := center + rot_y(l * radii, yaw)
			n := safe_norm(rot_y(l * inv_r, yaw), l)
			append(&m.verts, Vertex3D{p, n, col, {f32(s) / f32(segs), f32(r) / f32(rings)}})
		}
	}

	st := u32(segs)
	// South pole cap fan (r=1 ring)
	for s in 0 ..< segs {
		sn := (s + 1) % segs
		a := south_idx
		b := ring_start + u32(s)
		c := ring_start + u32(sn)
		cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
		if mesh_dot(cr, {0, -1, 0}) >= 0 {
			append(&m.indices, a, b, c)
		} else {
			append(&m.indices, a, c, b)
		}
	}
	// Middle latitude quads
	for r in 0 ..< inner_rings - 1 {
		r0 := ring_start + u32(r) * st
		r1 := ring_start + u32(r + 1) * st
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			p00 := r0 + u32(s)
			p01 := r0 + u32(sn)
			p10 := r1 + u32(s)
			p11 := r1 + u32(sn)
			cr := vec3_cross(m.verts[p10].pos - m.verts[p00].pos, m.verts[p11].pos - m.verts[p00].pos)
			if mesh_dot(cr, m.verts[p00].normal) >= 0 {
				append(&m.indices, p00, p10, p11, p00, p11, p01)
			} else {
				append(&m.indices, p00, p11, p10, p00, p01, p11)
			}
		}
	}
	// North pole cap fan (r=rings-1 ring)
	last_r := ring_start + u32(inner_rings - 1) * st
	for s in 0 ..< segs {
		sn := (s + 1) % segs
		a := north_idx
		b := last_r + u32(sn)
		c := last_r + u32(s)
		cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
		if mesh_dot(cr, {0, 1, 0}) >= 0 {
			append(&m.indices, a, b, c)
		} else {
			append(&m.indices, a, c, b)
		}
	}
}

// Clean straight capped/open frustum with independent flat cap rims (zero inverted cap normals!).
@(private="file")
add_clean_tube_seg :: proc(
	m: ^Mesh_Data,
	a, b: Vec3,
	r0, r1: f32,
	segs: int,
	col0, col1: Vec4,
	cap0 := true,
	cap1 := true,
) {
	if segs < 3 || r0 <= 1e-6 || r1 <= 1e-6 || !is_finite_vec3(a) || !is_finite_vec3(b) {
		return
	}
	axis := b - a
	l2 := mesh_dot(axis, axis)
	if l2 <= 1e-14 {
		return
	}
	l := math.sqrt(l2)
	T := axis / l
	ref := (abs(T.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	U := safe_norm(vec3_cross(ref, T), {1, 0, 0})
	V := vec3_cross(T, U)
	slope := (r0 - r1) / l

	base := u32(len(m.verts))
	for j in 0 ..< segs {
		ang := math.TAU * f32(j) / f32(segs)
		d := U * math.cos(ang) + V * math.sin(ang)
		n := safe_norm(d + T * slope, d)
		append(&m.verts, Vertex3D{a + d * r0, n, col0, {f32(j) / f32(segs), 0.0}})
	}
	for j in 0 ..< segs {
		ang := math.TAU * f32(j) / f32(segs)
		d := U * math.cos(ang) + V * math.sin(ang)
		n := safe_norm(d + T * slope, d)
		append(&m.verts, Vertex3D{b + d * r1, n, col1, {f32(j) / f32(segs), 1.0}})
	}
	st := u32(segs)
	for j in 0 ..< segs {
		jn := (j + 1) % segs
		p00 := base + u32(j)
		p01 := base + u32(jn)
		p10 := base + st + u32(j)
		p11 := base + st + u32(jn)
		emit_indexed_tri_out(m, p00, p01, p11, 1e-22)
		emit_indexed_tri_out(m, p00, p11, p10, 1e-22)
	}
	if cap0 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{a, -T, col0, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[base + u32(j)].pos, -T, col0, {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, c_idx, rim + u32(jn), rim + u32(j), 1e-22)
		}
	}
	if cap1 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{b, T, col1, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[base + st + u32(j)].pos, T, col1, {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, c_idx, rim + u32(j), rim + u32(jn), 1e-22)
		}
	}
}

// Smooth parallel-transport indexed tube (open with independent flat cap rims, or closed periodic ring).
@(private="file")
add_clean_tube_polyline :: proc(
	m: ^Mesh_Data,
	pts: []Vec3,
	rads: []f32,
	cols: []Vec4,
	segs: int,
	closed: bool,
	cap_ends: bool,
	ref_hint := Vec3{0, 1, 0},
) {
	n := len(pts)
	if n < 2 || len(rads) < n || len(cols) < n || segs < 3 {
		return
	}
	if closed && n < 3 {
		return
	}
	ts := make([]Vec3, n, context.temp_allocator)
	us := make([]Vec3, n, context.temp_allocator)
	vs := make([]Vec3, n, context.temp_allocator)

	d0 := closed ? (pts[1] - pts[n - 1]) : (pts[1] - pts[0])
	t0 := safe_norm(d0, {0, 0, 1})
	u_proj := ref_hint - t0 * mesh_dot(ref_hint, t0)
	if mesh_dot(u_proj, u_proj) < 1e-6 {
		alt := (abs(t0.y) < 0.85) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		u_proj = alt - t0 * mesh_dot(alt, t0)
	}
	u := safe_norm(u_proj, {1, 0, 0})
	v := safe_norm(vec3_cross(t0, u), {0, 0, 1})

	for i in 0 ..< n {
		delta: Vec3
		if closed {
			delta = pts[(i + 1) % n] - pts[(i + n - 1) % n]
		} else if i == 0 {
			delta = pts[1] - pts[0]
		} else if i == n - 1 {
			delta = pts[n - 1] - pts[n - 2]
		} else {
			delta = pts[i + 1] - pts[i - 1]
		}
		t := safe_norm(delta, (i == 0) ? t0 : ts[i - 1])
		if i > 0 {
			up := u - t * mesh_dot(u, t)
			if mesh_dot(up, up) > 1e-8 {
				u = safe_norm(up, u)
			}
			v = safe_norm(vec3_cross(t, u), v)
		}
		ts[i] = t
		us[i] = u
		vs[i] = v
	}

	if closed {
		// Remove holonomy twist across periodic seam
		u_wrap := us[n - 1] - ts[0] * mesh_dot(us[n - 1], ts[0])
		if mesh_dot(u_wrap, u_wrap) > 1e-8 {
			u_wrap = safe_norm(u_wrap, us[0])
			twist := math.atan2(mesh_dot(u_wrap, vs[0]), mesh_dot(u_wrap, us[0]))
			for i in 0 ..< n {
				ang := -twist * (f32(i) / f32(n))
				ca, sa := math.cos(ang), math.sin(ang)
				ui := us[i] * ca + vs[i] * sa
				vi := vs[i] * ca - us[i] * sa
				us[i] = ui
				vs[i] = vi
			}
		}
	}

	base := u32(len(m.verts))
	for i in 0 ..< n {
		ri := max(rads[i], f32(1e-5))
		for j in 0 ..< segs {
			ang := math.TAU * f32(j) / f32(segs)
			rad_dir := us[i] * math.cos(ang) + vs[i] * math.sin(ang)
			pos := pts[i] + rad_dir * ri
			append(&m.verts, Vertex3D{pos, safe_norm(rad_dir, {0, 1, 0}), cols[i], {f32(j) / f32(segs), f32(i) / f32(max(n - 1, 1))}})
		}
	}
	// Refine smooth lateral normals from actual displaced rings (accounting for taper)
	st := u32(segs)
	for i in 0 ..< n {
		im := closed ? ((i + n - 1) % n) : max(i - 1, 0)
		ip := closed ? ((i + 1) % n) : min(i + 1, n - 1)
		for j in 0 ..< segs {
			jm := (j + segs - 1) % segs
			jp := (j + 1) % segs
			da := m.verts[base + u32(i) * st + u32(jp)].pos - m.verts[base + u32(i) * st + u32(jm)].pos
			dl := m.verts[base + u32(ip) * st + u32(j)].pos - m.verts[base + u32(im) * st + u32(j)].pos
			rad_ref := m.verts[base + u32(i) * st + u32(j)].normal
			nrm := safe_norm(vec3_cross(da, dl), rad_ref)
			if mesh_dot(nrm, rad_ref) < 0 {
				nrm = -nrm
			}
			m.verts[base + u32(i) * st + u32(j)].normal = nrm
		}
	}

	n_spans := closed ? n : (n - 1)
	for i in 0 ..< n_spans {
		inext := (i + 1) % n
		r0 := base + u32(i) * st
		r1 := base + u32(inext) * st
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
		}
	}

	if !closed && cap_ends {
		// Start cap (dedicated flat rim)
		c0 := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[0], -ts[0], cols[0], {0.5, 0.5}})
		rim0 := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[base + u32(j)].pos, -ts[0], cols[0], {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, c0, rim0 + u32(jn), rim0 + u32(j), 1e-22)
		}
		// End cap (dedicated flat rim)
		last_r := base + u32(n - 1) * st
		c1 := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[n - 1], ts[n - 1], cols[n - 1], {0.5, 0.5}})
		rim1 := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[last_r + u32(j)].pos, ts[n - 1], cols[n - 1], {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, c1, rim1 + u32(j), rim1 + u32(jn), 1e-22)
		}
	}
}

// Smoothly lofted organic cloth-draped deltoid shoulder dome with raglan seam piping & 16 stitches
// (Pass-3 Recipe 001: eliminates boxy seated & standing shoulder caps!).
@(private="file")
eval_raglan_pt :: proc(C, R: Vec3, s, k, a, b: f32, pin_pole := false) -> Vec3 {
	u := math.cos(b) * math.cos(a)
	v := math.sin(b)
	w := math.cos(b) * math.sin(a)
	F := 1.0 - 0.095 * v
	D := 1.0 - 0.065 * v
	G := 0.0016 * (1.0 - v * v) * (1.0 - v) * math.cos(8.0 * a + 0.35 * v)
	p := C + Vec3{
		s * (R.x * u * F - 0.009 * v),
		R.y * v - k * u * F - 0.006 * u * u + G,
		R.z * w * D + 0.004 * (1.0 - v * v),
	}
	if pin_pole && v > 0.0 {
		pp := merchant_pole_pt(p.x)
		pr := merchant_pole_rad(p.x)
		dz := abs(p.z - pp.z)
		if dz < 0.024 {
			w_pin := smoothstep(0.024, 0.0, dz) * smoothstep(0.0, 0.30, v)
			lim := pp.y - pr + 0.002
			if p.y > lim {
				p.y = lerp_f32(p.y, lim, w_pin)
			}
		}
	}
	return p
}

@(private="file")
eval_raglan_nrm :: proc(C, R: Vec3, s, k, a, b: f32, pin_pole := false) -> Vec3 {
	h :: f32(0.001)
	b_lo := max(b - h, -math.PI * 0.499)
	b_hi := min(b + h,  math.PI * 0.499)
	pb := eval_raglan_pt(C, R, s, k, a, b_hi, pin_pole) - eval_raglan_pt(C, R, s, k, a, b_lo, pin_pole)
	pa := eval_raglan_pt(C, R, s, k, a + h, b, pin_pole) - eval_raglan_pt(C, R, s, k, a - h, b, pin_pole)
	p0 := eval_raglan_pt(C, R, s, k, a, b, pin_pole)
	fallback := safe_norm(p0 - C, {0, 1, 0})
	n := safe_norm(vec3_cross(pb, pa) * s, fallback)
	if mesh_dot(n, fallback) < 0 {
		n = -n
	}
	return n
}

@(private="file")
add_raglan_cap :: proc(m: ^Mesh_Data, C, R: Vec3, s, k: f32, col, thread: Vec4, pin_pole := false) {
	N :: 40
	H :: 20

	p_lo := C + Vec3{ s * 0.009, -R.y, 0.0}
	p_hi := C + Vec3{-s * 0.009,  R.y, 0.0}
	if pin_pole {
		pp := merchant_pole_pt(p_hi.x)
		pr := merchant_pole_rad(p_hi.x)
		dz := abs(p_hi.z - pp.z)
		if dz < 0.024 {
			w_pin := smoothstep(0.024, 0.0, dz)
			lim := pp.y - pr + 0.002
			if p_hi.y > lim {
				p_hi.y = lerp_f32(p_hi.y, lim, w_pin)
			}
		}
	}

	c_lo := scale_rgb(col, 0.90)
	c_lo.w = col.w
	c_hi := scale_rgb(col, 1.00)
	c_hi.w = col.w

	lo_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{p_lo, {0, -1, 0}, c_lo, {0.5, 0.0}})
	hi_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{p_hi, {0,  1, 0}, c_hi, {0.5, 1.0}})

	ring_base := u32(len(m.verts))
	for j in 1 ..< H {
		b := math.PI * (f32(j) / f32(H) - 0.5)
		v := math.sin(b)
		for i in 0 ..< N {
			a := math.TAU * f32(i) / f32(N)
			pos := eval_raglan_pt(C, R, s, k, a, b, pin_pole)
			nrm := eval_raglan_nrm(C, R, s, k, a, b, pin_pole)
			vc := scale_rgb(col, 0.95 + 0.05 * v + 0.025 * (1.0 - v * v) * math.cos(8.0 * a + 0.35 * v))
			vc.w = col.w
			append(&m.verts, Vertex3D{pos, nrm, vc, {f32(i) / f32(N), f32(j) / f32(H)}})
		}
	}

	st := u32(N)
	// Accumulate outward incident face crosses for accurate pole normals
	lo_sum := Vec3{0, 0, 0}
	for i in 0 ..< N {
		inext := (i + 1) % N
		pa := m.verts[lo_idx].pos
		pb := m.verts[ring_base + u32(i)].pos
		pc := m.verts[ring_base + u32(inext)].pos
		cr := vec3_cross(pb - pa, pc - pa)
		if mesh_dot(cr, (pa + pb + pc) * (1.0 / 3.0) - C) < 0 {
			cr = -cr
		}
		lo_sum += cr
	}
	m.verts[lo_idx].normal = safe_norm(lo_sum, {0, -1, 0})

	last_ring := ring_base + u32(H - 2) * st
	hi_sum := Vec3{0, 0, 0}
	for i in 0 ..< N {
		inext := (i + 1) % N
		pa := m.verts[hi_idx].pos
		pb := m.verts[last_ring + u32(inext)].pos
		pc := m.verts[last_ring + u32(i)].pos
		cr := vec3_cross(pb - pa, pc - pa)
		if mesh_dot(cr, (pa + pb + pc) * (1.0 / 3.0) - C) < 0 {
			cr = -cr
		}
		hi_sum += cr
	}
	m.verts[hi_idx].normal = safe_norm(hi_sum, {0, 1, 0})

	// South pole fan
	for i in 0 ..< N {
		inext := (i + 1) % N
		emit_indexed_tri_out(m, lo_idx, ring_base + u32(i), ring_base + u32(inext), 1e-18)
	}
	// Interior rings
	for j in 0 ..< H - 2 {
		r0 := ring_base + u32(j) * st
		r1 := ring_base + u32(j + 1) * st
		for i in 0 ..< N {
			inext := (i + 1) % N
			emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(i), r1 + u32(inext), 1e-18)
			emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext), 1e-18)
		}
	}
	// North pole fan
	for i in 0 ..< N {
		inext := (i + 1) % N
		emit_indexed_tri_out(m, hi_idx, last_ring + u32(inext), last_ring + u32(i), 1e-18)
	}

	// Raglan seam piping (33x8 indexed rings with flat caps) + 16 raised diagonal stitches!
	L_arr: [33]Vec3
	N_arr: [33]Vec3
	A_arr: [33]Vec3
	for ti in 0 ..= 32 {
		t := f32(ti) / 32.0
		q := -1.24 + 2.48 * t
		x := -0.43 + 0.63 * math.sin(q) * math.sin(q)
		d := math.sqrt(max(1.0 - x * x, f32(1e-6)))
		u := x
		v := clamp(d * math.cos(q), f32(-0.999), f32(0.999))
		w := d * math.sin(q)
		a := math.atan2(w, u)
		b := math.asin(v)
		pos := eval_raglan_pt(C, R, s, k, a, b, pin_pole)
		nrm := eval_raglan_nrm(C, R, s, k, a, b, pin_pole)
		L_arr[ti] = pos + nrm * 0.0008
		N_arr[ti] = nrm
	}
	pipe_col := thread
	pipe_base := u32(len(m.verts))
	T_arr: [33]Vec3
	for ti in 0 ..= 32 {
		delta := (ti == 0) ? (L_arr[1] - L_arr[0]) : ((ti == 32) ? (L_arr[32] - L_arr[31]) : (L_arr[ti + 1] - L_arr[ti - 1]))
		T := safe_norm(delta, {0, 0, 1})
		B := safe_norm(vec3_cross(T, N_arr[ti]), {1, 0, 0})
		A := safe_norm(vec3_cross(B, T), N_arr[ti])
		T_arr[ti] = T
		A_arr[ti] = A
		for j in 0 ..< 8 {
			ang := math.TAU * f32(j) / 8.0
			rad := A * math.cos(ang) + B * math.sin(ang)
			append(&m.verts, Vertex3D{L_arr[ti] + rad * 0.00165, safe_norm(rad, A), pipe_col, {f32(j) / 8.0, f32(ti) / 32.0}})
		}
	}
	for ti in 0 ..< 32 {
		r0 := pipe_base + u32(ti * 8)
		r1 := pipe_base + u32((ti + 1) * 8)
		for j in 0 ..< 8 {
			jn := (j + 1) % 8
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
		}
	}
	// Pipe end caps (dedicated flat rims)
	for end_k in 0 ..< 2 {
		ti := (end_k == 0) ? 0 : 32
		cn := (end_k == 0) ? -T_arr[0] : T_arr[32]
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{L_arr[ti], cn, pipe_col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		r_src := pipe_base + u32(ti * 8)
		for j in 0 ..< 8 {
			append(&m.verts, Vertex3D{m.verts[r_src + u32(j)].pos, cn, pipe_col, {0.5, 0.5}})
		}
		for j in 0 ..< 8 {
			jn := (j + 1) % 8
			if end_k == 0 {
				emit_indexed_tri_out(m, c_idx, rim + u32(jn), rim + u32(j), 1e-22)
			} else {
				emit_indexed_tri_out(m, c_idx, rim + u32(j), rim + u32(jn), 1e-22)
			}
		}
	}

	// 16 individual 6-sector capped raglan stitches sitting cleanly atop piping
	st_col := scale_rgb(thread, 1.16)
	st_col.w = thread.w
	for si in 0 ..< 16 {
		i0 := 2 * si
		i1 := 2 * si + 1
		p0 := L_arr[i0] + A_arr[i0] * 0.00175
		p1 := L_arr[i1] + A_arr[i1] * 0.00175
		add_clean_tube_seg(m, p0, p1, 0.00048, 0.00048, 6, st_col, st_col, true, true)
	}
}

// Smooth axisymmetric X-aligned arm-local deltoid socket cap concealing shoulder pivot across +-0.55 rad swing!
// (Pass-4 Recipe 023: 48x96 X-axisymmetric ellipsoid, strictly invariant under Rx(theta) arm pitch).
@(private="file")
add_deltoid_cap :: proc(m: ^Mesh_Data, rx, ry, rz: f32, col: Vec4) {
	R :: 48
	N :: 96
	r := 0.5 * (ry + rz)
	if rx <= 1e-5 || r <= 1e-5 {
		return
	}
	neg_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{{-rx, 0, 0}, {-1, 0, 0}, col, {0.0, 0.5}})
	pos_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{{ rx, 0, 0}, { 1, 0, 0}, col, {1.0, 0.5}})

	base := u32(len(m.verts))
	for i in 1 ..< R {
		u := math.PI * (f32(i) / f32(R) - 0.5)
		su, cu := math.sin(u), math.cos(u)
		for j in 0 ..< N {
			a := math.TAU * f32(j) / f32(N)
			ca, sa := math.cos(a), math.sin(a)
			p := Vec3{rx * su, r * cu * ca, r * cu * sa}
			n := safe_norm(Vec3{p.x / (rx * rx), p.y / (r * r), p.z / (r * r)}, {0, 1, 0})
			vc := char_ao(col, 0.065 * max(-n.y, f32(0.0)), 0.22 * n.y + 0.08 * n.z)
			vc.w = col.w
			append(&m.verts, Vertex3D{p, n, vc, {f32(i) / f32(R), f32(j) / f32(N)}})
		}
	}

	st := u32(N)
	for j in 0 ..< N {
		jn := (j + 1) % N
		emit_indexed_tri_out(m, neg_idx, base + u32(jn), base + u32(j), 1e-18)
	}
	for i in 1 ..< R - 1 {
		r0 := base + u32(i - 1) * st
		r1 := base + u32(i) * st
		for j in 0 ..< N {
			jn := (j + 1) % N
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
		}
	}
	last_r := base + u32(R - 2) * st
	for j in 0 ..< N {
		jn := (j + 1) % N
		emit_indexed_tri_out(m, pos_idx, last_r + u32(j), last_r + u32(jn), 1e-18)
	}
}

// Helper for Lao Gu's 12x12 conformal wear patches + 20 perimeter flax X cross-stitches (Recipe 004).
@(private="file")
emit_cross_stitched_patch :: proc(
	m: ^Mesh_Data,
	pg: ^[13][13]Vec3,
	pn: ^[13][13]Vec3,
	wear, faded, flax: Vec4,
) {
	// Recompute accurate smooth normals from displaced 13x13 patch surface
	n_out: [13][13]Vec3
	for iy in 0 ..= 12 {
		for ix in 0 ..= 12 {
			du := pg[iy][min(ix + 1, 12)] - pg[iy][max(ix - 1, 0)]
			dv := pg[min(iy + 1, 12)][ix] - pg[max(iy - 1, 0)][ix]
			n := safe_norm(vec3_cross(du, dv), pn[iy][ix])
			if mesh_dot(n, pn[iy][ix]) < 0 {
				n = -n
			}
			n_out[iy][ix] = n
		}
	}
	base := u32(len(m.verts))
	for iy in 0 ..= 12 {
		for ix in 0 ..= 12 {
			is_edge := (ix == 0 || ix == 12 || iy == 0 || iy == 12)
			vc := is_edge ? wear : faded
			append(&m.verts, Vertex3D{pg[iy][ix], n_out[iy][ix], vc, {f32(ix) / 12.0, f32(iy) / 12.0}})
		}
	}
	for iy in 0 ..< 12 {
		for ix in 0 ..< 12 {
			a := base + u32(iy * 13 + ix)
			b := a + 1
			c := a + 14
			d := a + 13
			emit_indexed_tri_out(m, a, b, c, 1e-22)
			emit_indexed_tri_out(m, a, c, d, 1e-22)
		}
	}

	// Sample 13x13 patch bilinearly at patch coordinates (a, b) in [-1, 1]
	sample_patch :: proc(pg, n_out: ^[13][13]Vec3, a, b: f32) -> (Vec3, Vec3) {
		fx := clamp((a + 1.0) * 6.0, f32(0.0), f32(11.999))
		fy := clamp((b + 1.0) * 6.0, f32(0.0), f32(11.999))
		ix := int(fx)
		iy := int(fy)
		ux := fx - f32(ix)
		uy := fy - f32(iy)
		p0 := lerp_vec3(pg[iy][ix], pg[iy][ix + 1], ux)
		p1 := lerp_vec3(pg[iy + 1][ix], pg[iy + 1][ix + 1], ux)
		n0 := lerp_vec3(n_out[iy][ix], n_out[iy][ix + 1], ux)
		n1 := lerp_vec3(n_out[iy + 1][ix], n_out[iy + 1][ix + 1], ux)
		return lerp_vec3(p0, p1, uy), safe_norm(lerp_vec3(n0, n1, uy), {0, 0, 1})
	}

	emit_x_stitch :: proc(m: ^Mesh_Data, pg, n_out: ^[13][13]Vec3, ca, cb: f32, flax: Vec4) {
		d :: f32(0.064)
		// Diagonal 1 (lower thread +0.00058)
		p0, n0 := sample_patch(pg, n_out, ca - d, cb - d)
		p1, n1 := sample_patch(pg, n_out, ca + d, cb + d)
		add_clean_tube_seg(m, p0 + n0 * 0.00058, p1 + n1 * 0.00058, 0.00042, 0.00042, 6, flax, flax, true, true)
		// Diagonal 2 (upper crossing thread +0.00146)
		q0, m0 := sample_patch(pg, n_out, ca - d, cb + d)
		q1, m1 := sample_patch(pg, n_out, ca + d, cb - d)
		add_clean_tube_seg(m, q0 + m0 * 0.00146, q1 + m1 * 0.00146, 0.00042, 0.00042, 6, scale_rgb(flax, 1.05), scale_rgb(flax, 1.05), true, true)
	}

	for k in 0 ..< 5 {
		q := -0.72 + 0.36 * f32(k)
		emit_x_stitch(m, pg, &n_out, q, -0.86, flax)
		emit_x_stitch(m, pg, &n_out, q,  0.86, flax)
		emit_x_stitch(m, pg, &n_out, -0.86, q, flax)
		emit_x_stitch(m, pg, &n_out,  0.86, q, flax)
	}
}

// Oriented closed torus (for brass bit rings, jade bi-discs, cord bindings, thrown ribs, cuff welts).
@(private="file")
add_sculpted_torus :: proc(
	m: ^Mesh_Data,
	center, axis_u, axis_v: Vec3,
	major_r, minor_r: f32,
	maj_segs, min_segs: int,
	col: Vec4,
	col_alt := Vec4{-1, 0, 0, 0},
) {
	if maj_segs < 4 || min_segs < 4 || major_r < 1e-5 || minor_r < 1e-5 {
		return
	}
	u := safe_norm(axis_u, {1, 0, 0})
	v := safe_norm(axis_v - u * mesh_dot(axis_v, u), {0, 0, 1})
	w := vec3_cross(u, v)
	has_alt := col_alt.x >= 0.0

	start := u32(len(m.verts))
	for i in 0 ..< maj_segs {
		a := math.TAU * f32(i) / f32(maj_segs)
		ca, sa := math.cos(a), math.sin(a)
		rad := u * ca + v * sa
		ring_c := center + rad * major_r
		for j in 0 ..< min_segs {
			b := math.TAU * f32(j) / f32(min_segs)
			cb, sb := math.cos(b), math.sin(b)
			nrm := safe_norm(rad * cb + w * sb, rad)
			pos := ring_c + nrm * minor_r
			vc := col
			if has_alt {
				k := ((i + j * 2) % 4 == 0) ? f32(0.85) : f32(0.15)
				vc = mix_rgb(col, col_alt, k)
			}
			append(&m.verts, Vertex3D{pos, nrm, vc, {f32(i) / f32(maj_segs), f32(j) / f32(min_segs)}})
		}
	}

	stride := u32(min_segs)
	for i in 0 ..< maj_segs {
		inext := (i + 1) % maj_segs
		r0 := start + u32(i) * stride
		r1 := start + u32(inext) * stride
		for j in 0 ..< min_segs {
			jn := (j + 1) % min_segs
			p00 := r0 + u32(j)
			p01 := r0 + u32(jn)
			p10 := r1 + u32(j)
			p11 := r1 + u32(jn)
			// Verify winding on first quad once by checking cross against nrm
			a_pos := m.verts[p00].pos
			b_pos := m.verts[p10].pos
			c_pos := m.verts[p11].pos
			cr := vec3_cross(b_pos - a_pos, c_pos - a_pos)
			if mesh_dot(cr, m.verts[p00].normal) >= 0 {
				append(&m.indices, p00, p10, p11, p00, p11, p01)
			} else {
				append(&m.indices, p00, p11, p10, p00, p01, p11)
			}
		}
	}
}

// Crisp carved-plane Bezier tapered lock for silver mustache, goatee/beard, donkey forelock, and feathers.
// Zero spheres! Flat-faceted planes with parallel-transport framing, subtle crest highlights & unique apex pole.
@(private="file")
add_bezier_lock :: proc(
	m: ^Mesh_Data,
	p0, p1, p2, p3: Vec3,
	rx0, rz0: f32,
	len_segs, rad_segs: int,
	base_col, hi_col: Vec4,
	up_hint := Vec3{0, 0, 1},
	belly_swell := f32(0.28),
) {
	if len_segs < 2 || rad_segs < 3 || rx0 < 1e-5 || rz0 < 1e-5 {
		return
	}
	ls := clamp(len_segs, 2, 24)
	rs := clamp(rad_segs, 3, 12)

	t0 := safe_norm(cubic_bezier(p0, p1, p2, p3, 0.05) - p0, {0, -1, 0})
	u_proj := up_hint - t0 * mesh_dot(up_hint, t0)
	if mesh_dot(u_proj, u_proj) < 1e-5 {
		alt := (abs(t0.x) < 0.8) ? Vec3{1, 0, 0} : Vec3{0, 1, 0}
		u_proj = alt - t0 * mesh_dot(alt, t0)
	}
	u := safe_norm(u_proj, {0, 0, 1})
	v := safe_norm(vec3_cross(t0, u), {1, 0, 0})

	rings: [25][12]Vec3
	centers: [25]Vec3
	for i in 0 ..< ls {
		t := f32(i) / f32(ls)
		c := cubic_bezier(p0, p1, p2, p3, t)
		centers[i] = c
		t_prev := max(t - 0.02, f32(0.0))
		t_next := min(t + 0.02, f32(1.0))
		tg := safe_norm(cubic_bezier(p0, p1, p2, p3, t_next) - cubic_bezier(p0, p1, p2, p3, t_prev), t0)
		if i > 0 {
			up_n := u - tg * mesh_dot(u, tg)
			if mesh_dot(up_n, up_n) > 1e-6 {
				u = safe_norm(up_n, u)
			}
			v = safe_norm(vec3_cross(tg, u), v)
		}
		taper := (1.0 - t) * (1.0 + belly_swell * math.sin(math.PI * t)) + 0.06 * t
		for j in 0 ..< rs {
			a := math.TAU * f32(j) / f32(rs)
			ca, sa := math.cos(a), math.sin(a)
			// Slight carved flute ridge along crest
			flute := 1.0 + 0.07 * math.cos(3.0 * a)
			rings[i][j] = c + (u * (rz0 * ca) + v * (rx0 * sa)) * (taper * flute)
		}
	}

	// Emitted crisp faceted bands
	for i in 0 ..< ls - 1 {
		t_mid := (f32(i) + 0.5) / f32(ls)
		c_mid := (centers[i] + centers[i + 1]) * 0.5
		for j in 0 ..< rs {
			jn := (j + 1) % rs
			a := rings[i][j]
			b := rings[i][jn]
			c := rings[i + 1][jn]
			d := rings[i + 1][j]
			fc := (a + b + c + d) * 0.25
			out_v := fc - c_mid
			// Highlight forward/upward facets for crisp Ashen/Dragonwilds carved planes
			ang_mid := math.TAU * (f32(j) + 0.5) / f32(rs)
			crest := clamp(0.45 + 0.35 * math.cos(ang_mid) + 0.20 * t_mid, f32(0.0), f32(1.0))
			col := mix_rgb(base_col, hi_col, crest)
			if j % 2 == 0 {
				col = scale_rgb(col, 1.04)
			}
			emit_quad_flat_out(m, a, b, c, d, out_v, col)
		}
	}

	// Root cap (buried cleanly in skin/skull)
	for j in 0 ..< rs {
		jn := (j + 1) % rs
		emit_tri_flat_out(m, centers[0], rings[0][jn], rings[0][j], -t0, base_col)
	}
	// Pointed tip fan converging cleanly to p3
	tip_dir := safe_norm(p3 - centers[ls - 1], t0)
	for j in 0 ..< rs {
		jn := (j + 1) % rs
		a := rings[ls - 1][j]
		b := rings[ls - 1][jn]
		out_v := (a + b) * 0.5 - centers[ls - 1] + tip_dir * 0.004
		col := mix_rgb(base_col, hi_col, 0.72)
		emit_tri_flat_out(m, a, b, p3, out_v, col)
	}
}

// Smooth indexed elliptical garment loft with vertical cloth drape flutes & rim-lit tonal gradient.
// Each row in `rows` specifies {y, rx, rz, z_off}, ascending in y.
@(private="file")
add_cloth_loft :: proc(
	m: ^Mesh_Data,
	origin: Vec3,
	rows: [][4]f32,
	segs: int,
	fold_freq: f32,
	fold_amp: f32,
	col: Vec4,
	cap_bot := true,
	cap_top := true,
	sx := f32(1.0),
) {
	nr := len(rows)
	if nr < 2 || segs < 6 || nr > 48 || segs > 64 {
		return
	}
	grid: [48][64]Vec3
	sec_freq := math.floor(fold_freq * 1.7 + 0.5)
	for r in 0 ..< nr {
		y := rows[r][0]
		rx := rows[r][1] * sx
		rz := rows[r][2]
		cz := rows[r][3]
		t := f32(r) / f32(nr - 1)
		env := math.sin(math.PI * t)
		for j in 0 ..< segs {
			a := math.TAU * f32(j) / f32(segs)
			fl := fold_amp * (0.35 + 0.65 * env) * (math.sin(fold_freq * a + 2.2 * y) + 0.30 * math.cos(sec_freq * a - 1.4 * y))
			grid[r][j] = origin + Vec3{(rx + fl) * math.sin(a), y, cz + (rz + fl) * math.cos(a)}
		}
	}

	start := u32(len(m.verts))
	for r in 0 ..< nr {
		r0 := max(r - 1, 0)
		r1 := min(r + 1, nr - 1)
		t := f32(r) / f32(nr - 1)
		// Subtle sunlit shoulder / chest elevation highlight (preserves exact MAT_MATTE alpha)
		k_row := lerp_f32(0.91, 1.07, smoothstep(0.15, 0.85, t))
		c_row := origin + Vec3{0, rows[r][0], rows[r][3]}
		for j in 0 ..< segs {
			jp := (j + segs - 1) % segs
			jn := (j + 1) % segs
			da := grid[r][jn] - grid[r][jp]
			dy := grid[r1][j] - grid[r0][j]
			a_fold := math.TAU * f32(j) / f32(segs)
			out_r := safe_norm(grid[r][j] - c_row, {math.sin(a_fold), 0, math.cos(a_fold)})
			n := safe_norm(vec3_cross(da, dy), out_r)
			if mesh_dot(n, out_r) < 0 {
				n = -n
			}
			k := k_row * (0.96 + 0.05 * abs(n.x) + 0.03 * max(n.z, 0.0))
			vc := scale_rgb(col, k)
			phase := fold_freq * a_fold + 2.2 * rows[r][0]
			valley := max(-math.sin(phase), f32(0.0)) * min(abs(fold_amp) * 400.0, f32(1.0))
			sash_ao: f32 = (nr == 3 && rows[0][0] == 0.840 && rows[2][0] == 0.955) ? (0.095 * abs(2.0 * t - 1.0)) : 0.0
			vc = char_ao(vc, 0.078 * valley + sash_ao, 0.38 * n.y + 0.22 * n.z - 0.55 * valley)
			append(&m.verts, Vertex3D{grid[r][j], n, vc, {f32(j) / f32(segs), t}})
		}
	}

	stride := u32(segs)
	for r in 0 ..< nr - 1 {
		row0 := start + u32(r) * stride
		row1 := start + u32(r + 1) * stride
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			a := row0 + u32(j)
			b := row0 + u32(jn)
			c := row1 + u32(jn)
			d := row1 + u32(j)
			// a->b increases angle (+a), a->d increases y (+Y); cross(b-a, d-a) points outward
			append(&m.indices, a, b, c, a, c, d)
		}
	}

	if cap_bot {
		c_bot := origin + Vec3{0, rows[0][0], rows[0][3]}
		c_col := scale_rgb(col, 0.86)
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_bot, {0, -1, 0}, c_col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{grid[0][j], {0, -1, 0}, c_col, {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			append(&m.indices, c_idx, rim + u32(jn), rim + u32(j))
		}
	}
	if cap_top {
		last := nr - 1
		c_top := origin + Vec3{0, rows[last][0], rows[last][3]}
		c_col := scale_rgb(col, 1.04)
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_top, {0, 1, 0}, c_col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{grid[last][j], {0, 1, 0}, c_col, {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			append(&m.indices, c_idx, rim + u32(j), rim + u32(jn))
		}
	}
}

// Evaluates front +Z surface point on a piecewise-linear torso profile rows[i]={y, rx, rz, cz}.
@(private="file")
sample_torso_front :: proc(rows: [][4]f32, sx, x, y, lift: f32) -> (pos: Vec3, nrm: Vec3) {
	nr := len(rows)
	rx := rows[0][1] * sx
	rz := rows[0][2]
	cz := rows[0][3]
	if y <= rows[0][0] {
		rx, rz, cz = rows[0][1] * sx, rows[0][2], rows[0][3]
	} else if y >= rows[nr - 1][0] {
		rx, rz, cz = rows[nr - 1][1] * sx, rows[nr - 1][2], rows[nr - 1][3]
	} else {
		for i in 0 ..< nr - 1 {
			if y >= rows[i][0] && y <= rows[i + 1][0] {
				t := (y - rows[i][0]) / max(rows[i + 1][0] - rows[i][0], f32(1e-5))
				rx = lerp_f32(rows[i][1], rows[i + 1][1], t) * sx
				rz = lerp_f32(rows[i][2], rows[i + 1][2], t)
				cz = lerp_f32(rows[i][3], rows[i + 1][3], t)
				break
			}
		}
	}
	u := clamp(x / max(rx, f32(0.02)), f32(-0.92), f32(0.92))
	sq := math.sqrt(max(1.0 - u * u, f32(0.01)))
	z := cz + rz * sq
	n := safe_norm({u / max(rx, 0.02), 0.0, sq / max(rz, 0.02)}, {0, 0, 1})
	return {x + n.x * lift, y, z + n.z * lift}, n
}

// Carved open-throat Mid-Qing standing Mandarin collar with cream inner linen peek,
// stitched top piping, and miniature bronze/silk throat frog clasp!
@(private="file")
add_mandarin_collar :: proc(
	m: ^Mesh_Data,
	base_pos: Vec3,
	collar_col, linen_col, piping_col, frog_col: Vec4,
	scale := f32(1.0),
) {
	SEGS :: 36
	// Outer & inner walls with genuine open front throat slit (a in 0.065..TAU-0.065)
	prof := [6][3]f32{
		{0.116, 0.110, 0.00},
		{0.111, 0.106, 0.45},
		{0.107, 0.103, 0.96},
		{0.103, 0.099, 1.00},
		{0.099, 0.095, 0.94},
		{0.104, 0.099, 0.08},
	}
	grid: [SEGS + 1][6]Vec3
	for i in 0 ..= SEGS {
		u := f32(i) / f32(SEGS)
		a := 0.065 + (math.TAU - 0.130) * u
		sa, ca := math.sin(a), math.cos(a)
		dip := max(ca, f32(0.0))
		h := (0.056 + 0.003 * (1.0 - ca) - 0.007 * dip * dip * dip) * scale
		for k in 0 ..< 6 {
			rx := prof[k][0] * scale
			rz := prof[k][1] * scale
			grid[i][k] = base_pos + Vec3{rx * sa, h * prof[k][2], rz * ca}
		}
	}
	collar_ao := [5]f32{0.148, 0.042, 0.000, 0.078, 0.178}
	collar_w  := [5]f32{-0.62, 0.10, 0.65, -0.26, -0.78}
	for i in 0 ..< SEGS {
		u_mid := (f32(i) + 0.5) / f32(SEGS)
		a_mid := 0.065 + (math.TAU - 0.130) * u_mid
		rad_out := Vec3{math.sin(a_mid), 0, math.cos(a_mid)}
		for k in 0 ..< 5 {
			a := grid[i][k]
			b := grid[i + 1][k]
			c := grid[i + 1][k + 1]
			d := grid[i][k + 1]
			out_v := rad_out
			vc := collar_col
			if k == 2 {
				out_v = {0, 1, 0}
				vc = piping_col
			} else if k >= 3 {
				out_v = -rad_out
				vc = scale_rgb(collar_col, 0.72)
			}
			vc = char_ao(vc, collar_ao[k], collar_w[k])
			emit_quad_flat_out(m, a, b, c, d, out_v, vc)
		}
		// Close original collar underside watertight (Recipe 020)
		emit_quad_flat_out(m, grid[i][5], grid[i + 1][5], grid[i + 1][0], grid[i][0], {0, -1, 0}, char_ao(scale_rgb(collar_col, 0.72), 0.18, -0.5))
	}
	// Close the two front throat-slit end faces with exact 4-triangle fan (Recipe 020)
	for ei in ([2]int{0, SEGS}) {
		dir_s: f32 = (ei == 0) ? -1.0 : 1.0
		for k in 0 ..< 4 {
			emit_tri_flat_out(m, grid[ei][5], grid[ei][k], grid[ei][k + 1], {dir_s, 0, 0.2}, collar_col)
		}
	}

	// Inner folded cream linen shirt collar peeking cleanly above the Mandarin collar rim
	lin_prof := [4][2]f32{
		{0.097 * scale, 0.044 * scale},
		{0.098 * scale, 0.061 * scale},
		{0.093 * scale, 0.062 * scale},
		{0.092 * scale, 0.044 * scale},
	}
	add_lathe(m, base_pos, lin_prof[:], 32, linen_col, false, false)

	// Closed 64-sector recessed linen throat gusset sealing annular neck clearance cleanly (Recipe 020)
	fit := [8][4]f32{
		{0.1050, 0.1010, 0.0210,  0.0000},
		{0.1035, 0.0995, 0.0390,  0.0000},
		{0.0970, 0.0960, 0.0480,  0.0000},
		{0.0940, 0.0940, 0.0520,  0.0000},
		{0.0870, 0.0860, 0.0505, -0.0010},
		{0.0740, 0.0730, 0.0470, -0.0020},
		{0.0540, 0.0540, 0.0430, -0.0030},
		{0.0540, 0.0540, 0.0210, -0.0030},
	}
	gain := [8]f32{0.48, 0.62, 0.84, 0.91, 0.79, 0.64, 0.42, 0.38}
	G_SEGS :: 64
	g_ring: [G_SEGS][8]Vec3
	for i in 0 ..< G_SEGS {
		a := math.TAU * f32(i) / f32(G_SEGS)
		sa, ca := math.sin(a), math.cos(a)
		for k in 0 ..< 8 {
			rk := fit[k]
			g_ring[i][k] = base_pos + Vec3{rk[0] * sa, rk[2], rk[1] * ca + rk[3]} * scale
		}
	}
	for i in 0 ..< G_SEGS {
		jn := (i + 1) % G_SEGS
		mid := math.TAU * (f32(i) + 0.5) / f32(G_SEGS)
		radial := Vec3{math.sin(mid), 0, math.cos(mid)}
		for k in 0 ..< 8 {
			kn := (k + 1) % 8
			ref := Vec3{0, 1, 0}
			if k == 0 {
				ref = radial
			} else if k == 6 {
				ref = -radial
			} else if k == 7 {
				ref = {0, -1, 0}
			}
			vc := scale_rgb(linen_col, gain[k])
			vc.w = linen_col.w
			emit_quad_flat_out(m, g_ring[i][k], g_ring[jn][k], g_ring[jn][kn], g_ring[i][kn], ref, vc)
		}
	}

	// Stitched piping ridge along upper collar lip & sculpted throat frog clasp at +Z
	pip_pts: [SEGS + 1]Vec3
	pip_rad: [SEGS + 1]f32
	for i in 0 ..= SEGS {
		pip_pts[i] = grid[i][2] + Vec3{0, 0.001 * scale, 0}
		pip_rad[i] = 0.0024 * scale
	}
	add_tube_path(m, pip_pts[:], pip_rad[:], 8, piping_col, true)

	// Miniature frog toggle bridging the front throat slit
	fa := base_pos + Vec3{-0.018 * scale, 0.036 * scale, 0.104 * scale}
	fb := base_pos + Vec3{ 0.018 * scale, 0.036 * scale, 0.104 * scale}
	add_cylinder_between(m, fa, fb, 0.0032 * scale, 0.0032 * scale, 8, frog_col, true)
	add_sculpted_ellipsoid(m, base_pos + Vec3{0.0, 0.036 * scale, 0.108 * scale}, Vec3{0.0068, 0.0064, 0.0056} * scale, 0, 6, 12, frog_col)
}

// Pass-5 seated-only smooth cubic-Hermite 96-sector Mandarin collar with rolled lip, open throat & flat slit caps (Agent 015)
@(private="file")
s1_add_seated_mandarin_collar :: proc(
	m: ^Mesh_Data,
	base_pos: Vec3,
	collar_col, linen_col, piping_col, frog_col: Vec4,
	scale := f32(0.96),
) {
	SEGS :: 96
	SUB  :: 4
	NP   :: 5 * SUB + 1 // 21 smooth Hermite stations across 6 profile knots
	prof := [6][3]f32{
		{0.116, 0.110, 0.00},
		{0.111, 0.106, 0.45},
		{0.107, 0.103, 0.96},
		{0.103, 0.099, 1.00},
		{0.099, 0.095, 0.94},
		{0.104, 0.099, 0.08},
	}
	m_rx, m_rz, m_h: [6]f32
	for p in 0 ..< 6 {
		if p == 0 {
			m_rx[p] = prof[1][0] - prof[0][0]
			m_rz[p] = prof[1][1] - prof[0][1]
			m_h[p]  = prof[1][2] - prof[0][2]
		} else if p == 5 {
			m_rx[p] = prof[5][0] - prof[4][0]
			m_rz[p] = prof[5][1] - prof[4][1]
			m_h[p]  = prof[5][2] - prof[4][2]
		} else {
			m_rx[p] = 0.5 * (prof[p + 1][0] - prof[p - 1][0])
			m_rz[p] = 0.5 * (prof[p + 1][1] - prof[p - 1][1])
			m_h[p]  = 0.5 * (prof[p + 1][2] - prof[p - 1][2])
		}
	}
	s_rx, s_rz, s_h: [NP]f32
	for k in 0 ..< NP {
		sp := min(k / SUB, 4)
		u_p := f32(k - sp * SUB) / f32(SUB)
		s_rx[k] = z1_hermite_seg(prof[sp][0], prof[sp + 1][0], m_rx[sp], m_rx[sp + 1], 1.0, u_p)
		s_rz[k] = z1_hermite_seg(prof[sp][1], prof[sp + 1][1], m_rz[sp], m_rz[sp + 1], 1.0, u_p)
		s_h[k]  = z1_hermite_seg(prof[sp][2], prof[sp + 1][2], m_h[sp],  m_h[sp + 1],  1.0, u_p)
	}

	grid := make([][NP]Vec3, SEGS + 1, context.temp_allocator)
	for i in 0 ..= SEGS {
		u := f32(i) / f32(SEGS)
		a := 0.065 + (math.TAU - 0.130) * u
		sa, ca := math.sin(a), math.cos(a)
		dip := max(ca, f32(0.0))
		h := (0.056 + 0.003 * (1.0 - ca) - 0.007 * dip * dip * dip) * scale
		for k in 0 ..< NP {
			grid[i][k] = base_pos + Vec3{s_rx[k] * scale * sa, h * s_h[k], s_rz[k] * scale * ca}
		}
	}

	collar_ao := [6]f32{0.148, 0.042, 0.000, 0.078, 0.178, 0.190}
	collar_w  := [6]f32{-0.62, 0.10, 0.65, -0.26, -0.78, -0.72}
	cb := u32(len(m.verts))
	for i in 0 ..= SEGS {
		u := f32(i) / f32(SEGS)
		a := 0.065 + (math.TAU - 0.130) * u
		rad_out := Vec3{math.sin(a), 0, math.cos(a)}
		for k in 0 ..< NP {
			kp := max(k - 1, 0)
			kn := min(k + 1, NP - 1)
			dr := 0.5 * ((s_rx[kn] - s_rx[kp]) + (s_rz[kn] - s_rz[kp]))
			dh := (s_h[kn] - s_h[kp]) * 0.056
			out_r := safe_norm(rad_out * dh + Vec3{0, -dr, 0}, rad_out)
			da := grid[min(i + 1, SEGS)][k] - grid[max(i - 1, 0)][k]
			dk := grid[i][kn] - grid[i][kp]
			nv := safe_norm(vec3_cross(da, dk), out_r)
			if mesh_dot(nv, out_r) < 0 { nv = -nv }
			sp := min(k / SUB, 4)
			uf := f32(k - sp * SUB) / f32(SUB)
			ao_v := lerp_f32(collar_ao[sp], collar_ao[sp + 1], uf)
			w_v  := lerp_f32(collar_w[sp],  collar_w[sp + 1],  uf)
			vc := collar_col
			if k >= 2 * SUB && k <= 3 * SUB {
				vc = piping_col
			} else if k > 3 * SUB {
				vc = scale_rgb(collar_col, 0.72)
			}
			vc = char_ao(vc, ao_v, w_v)
			vc.w = MAT_MATTE
			append(&m.verts, Vertex3D{grid[i][k], nv, vc, {u, f32(k) / f32(NP - 1)}})
		}
	}
	for i in 0 ..< SEGS {
		r0 := cb + u32(i * NP)
		r1 := cb + u32((i + 1) * NP)
		for k in 0 ..< NP - 1 {
			emit_indexed_tri_out(m, r0 + u32(k), r1 + u32(k), r1 + u32(k + 1), 1e-20)
			emit_indexed_tri_out(m, r0 + u32(k), r1 + u32(k + 1), r0 + u32(k + 1), 1e-20)
		}
		emit_quad_flat_out(m, grid[i][NP - 1], grid[i + 1][NP - 1], grid[i + 1][0], grid[i][0], {0, -1, 0}, char_ao(scale_rgb(collar_col, 0.72), 0.18, -0.5))
	}
	// Distinct hard-normal flat slit-cap fans sealing both open front throat edges
	for ei in ([2]int{0, SEGS}) {
		dir_s: f32 = (ei == 0) ? -1.0 : 1.0
		for k in 0 ..< NP - 2 {
			emit_tri_flat_out(m, grid[ei][NP - 1], grid[ei][k], grid[ei][k + 1], {dir_s, 0, 0.2}, collar_col)
		}
	}

	// Inner folded cream linen shirt collar + 64-sector recessed throat gusset
	lin_prof := [4][2]f32{
		{0.097 * scale, 0.044 * scale},
		{0.098 * scale, 0.061 * scale},
		{0.093 * scale, 0.062 * scale},
		{0.092 * scale, 0.044 * scale},
	}
	add_lathe(m, base_pos, lin_prof[:], 64, linen_col, false, false)

	fit := [8][4]f32{
		{0.1050, 0.1010, 0.0210,  0.0000},
		{0.1035, 0.0995, 0.0390,  0.0000},
		{0.0970, 0.0960, 0.0480,  0.0000},
		{0.0940, 0.0940, 0.0520,  0.0000},
		{0.0870, 0.0860, 0.0505, -0.0010},
		{0.0740, 0.0730, 0.0470, -0.0020},
		{0.0540, 0.0540, 0.0430, -0.0030},
		{0.0540, 0.0540, 0.0210, -0.0030},
	}
	gain := [8]f32{0.48, 0.62, 0.84, 0.91, 0.79, 0.64, 0.42, 0.38}
	G_SEGS :: 64
	g_ring: [G_SEGS][8]Vec3
	for i in 0 ..< G_SEGS {
		a := math.TAU * f32(i) / f32(G_SEGS)
		sa, ca := math.sin(a), math.cos(a)
		for k in 0 ..< 8 {
			rk := fit[k]
			g_ring[i][k] = base_pos + Vec3{rk[0] * sa, rk[2], rk[1] * ca + rk[3]} * scale
		}
	}
	for i in 0 ..< G_SEGS {
		jn := (i + 1) % G_SEGS
		mid := math.TAU * (f32(i) + 0.5) / f32(G_SEGS)
		radial := Vec3{math.sin(mid), 0, math.cos(mid)}
		for k in 0 ..< 8 {
			kn := (k + 1) % 8
			ref := Vec3{0, 1, 0}
			if k == 0 {
				ref = radial
			} else if k == 6 {
				ref = -radial
			} else if k == 7 {
				ref = {0, -1, 0}
			}
			vc := scale_rgb(linen_col, gain[k])
			vc.w = linen_col.w
			emit_quad_flat_out(m, g_ring[i][k], g_ring[jn][k], g_ring[jn][kn], g_ring[i][kn], ref, vc)
		}
	}

	pip_pts: [SEGS + 1]Vec3
	pip_rad: [SEGS + 1]f32
	for i in 0 ..= SEGS {
		pip_pts[i] = grid[i][2 * SUB] + Vec3{0, 0.001 * scale, 0}
		pip_rad[i] = 0.0024 * scale
	}
	add_tube_path(m, pip_pts[:], pip_rad[:], 8, piping_col, true)

	fa := base_pos + Vec3{-0.018 * scale, 0.036 * scale, 0.104 * scale}
	fb := base_pos + Vec3{ 0.018 * scale, 0.036 * scale, 0.104 * scale}
	add_cylinder_between(m, fa, fb, 0.0032 * scale, 0.0032 * scale, 8, frog_col, true)
	add_sculpted_ellipsoid(m, base_pos + Vec3{0.0, 0.036 * scale, 0.108 * scale}, Vec3{0.0068, 0.0064, 0.0056} * scale, 0, 8, 16, frog_col)
}

// True overlapping diagonal right-fastening Mid-Qing dajin lapel placket + knotted bronze/silk frog clasps!
@(private="file")
add_dajin_lapel :: proc(
	m: ^Mesh_Data,
	rows: [][4]f32,
	sx: f32,
	cloth_col, piping_col, frog_col, knot_col: Vec4,
	n_frogs: int,
	y_bot := f32(0.955),
	merchant_pankou := false,
) {
	// Curve runs from throat center-left down-right across upper chest, then vertically down right side
	c0 := Vec2{-0.038 * sx, 1.350}
	c1 := Vec2{ 0.025 * sx, 1.292}
	c2 := Vec2{ 0.128 * sx, 1.224}
	c3 := Vec2{ 0.136 * sx, 1.138}

	eval_seam :: proc(c0, c1, c2, c3: Vec2, y_bot, u: f32) -> Vec2 {
		if u <= 0.62 {
			t := u / 0.62
			s := 1.0 - t
			return c0 * (s * s * s) + c1 * (3.0 * s * s * t) + c2 * (3.0 * s * t * t) + c3 * (t * t * t)
		}
		t := (u - 0.62) / 0.38
		return {c3.x - 0.004 * t, lerp_f32(c3.y, y_bot, t)}
	}

	N_STEPS :: 32
	W_STEPS :: 6
	grid: [N_STEPS + 1][W_STEPS + 1]Vec3
	nrms: [N_STEPS + 1][W_STEPS + 1]Vec3
	seam_pts: [N_STEPS + 1]Vec3
	seam_rad: [N_STEPS + 1]f32
	pip2_pts: [N_STEPS + 1]Vec3
	pip2_rad: [N_STEPS + 1]f32

	for i in 0 ..= N_STEPS {
		u := f32(i) / f32(N_STEPS)
		sp := eval_seam(c0, c1, c2, c3, y_bot, u)
		for j in 0 ..= W_STEPS {
			v := f32(j) / f32(W_STEPS)
			// Lapel band spans from 0.038m left of seam out to seam edge
			x := sp.x - (1.0 - v) * 0.038 * sx
			lift := 0.0035 + 0.0045 * math.sin(math.PI * v * 0.85)
			p, n := sample_torso_front(rows, sx, x, sp.y, lift)
			grid[i][j] = p
			nrms[i][j] = n
		}
		p_edge, _ := sample_torso_front(rows, sx, sp.x, sp.y, 0.0086)
		seam_pts[i] = p_edge
		seam_rad[i] = 0.0034
		p_in, _ := sample_torso_front(rows, sx, sp.x - 0.011 * sx, sp.y, 0.0082)
		pip2_pts[i] = p_in
		pip2_rad[i] = 0.0018
	}

	// Smoothly shaded overlapping lapel cloth strip + crisp stepped right outer edge lip
	for i in 0 ..< N_STEPS {
		for j in 0 ..< W_STEPS {
			col := (j == W_STEPS - 1) ? piping_col : cloth_col
			if j == W_STEPS - 2 {
				col = mix_rgb(cloth_col, piping_col, 0.28)
			}
			a, b := grid[i][j], grid[i][j + 1]
			c, d := grid[i + 1][j + 1], grid[i + 1][j]
			na, nb := nrms[i][j], nrms[i][j + 1]
			nc, nd := nrms[i + 1][j + 1], nrms[i + 1][j]
			emit_tri_smooth_out(m, a, b, c, na, nb, nc, col, col, col)
			emit_tri_smooth_out(m, a, c, d, na, nc, nd, col, col, col)
		}
		// Stepped lapel drop-off wall into torso so overlap casts real crisp shadow!
		p0 := grid[i][W_STEPS]
		p1 := grid[i + 1][W_STEPS]
		q0 := p0 - nrms[i][W_STEPS] * 0.0065
		q1 := p1 - nrms[i + 1][W_STEPS] * 0.0065
		emit_quad_flat_out(m, p0, q0, q1, p1, {1, 0, 0.2}, scale_rgb(piping_col, 0.65))
	}
	// Raised trim cord & inner piping along the overlapping dajin seam
	add_tube_path(m, seam_pts[:], seam_rad[:], 10, piping_col, true)
	add_tube_path(m, pip2_pts[:], pip2_rad[:], 8, scale_rgb(frog_col, 0.85), true)

	// Knotted bronze / silk frog clasps (pankou: raised figure-8 over-under cord + braided button loop + brass core!)
	nf := clamp(n_frogs, 1, 6)
	brass_core := Vec4{0.79, 0.56, 0.24, MAT_GLAZED}
	btn_silk := mix_rgb(frog_col, knot_col, 0.32)
	btn_silk.w = MAT_MATTE
	for fi in 0 ..< nf {
		u := lerp_f32(0.14, 0.90, (nf == 1) ? 0.5 : f32(fi) / f32(nf - 1))
		sp := eval_seam(c0, c1, c2, c3, y_bot, u)
		c_pos, c_n := sample_torso_front(rows, sx, sp.x, sp.y, 0.0115)
		tan_x := safe_norm(vec3_cross({0, 1, 0}, c_n), {1, 0, 0})
		X := tan_x
		N := c_n
		Y := safe_norm(vec3_cross(N, X), {0, 1, 0})
		C := c_pos + N * 0.0040

		// Continuous raised figure-8 over-under pankou cord (144x12 braided silk for Lao Gu, 48x8 for travelers)
		if merchant_pankou {
			F8_M :: 144
			M_SG :: 12
			pankou_silk := Vec4{0.325, 0.248, 0.164, MAT_MATTE}
			f8m_pts: [F8_M]Vec3
			f8m_rad: [F8_M]f32
			for k in 0 ..< F8_M {
				a := math.TAU * f32(k) / f32(F8_M)
				f8m_pts[k] = C + X * (0.026 * sx * math.sin(a)) + Y * (0.0076 * math.sin(2.0 * a)) + N * (0.0010 + 0.0030 * math.cos(a))
				f8m_rad[k] = 0.00172 + 0.00010 * math.cos(4.0 * a)
			}
			f8m_base := u32(len(m.verts))
			for k in 0 ..< F8_M {
				kp := (k + F8_M - 1) % F8_M
				kn := (k + 1) % F8_M
				a := math.TAU * f32(k) / f32(F8_M)
				T := safe_norm(f8m_pts[kn] - f8m_pts[kp], X)
				U := safe_norm(vec3_cross(N, T), Y)
				V := safe_norm(vec3_cross(T, U), N)
				for j in 0 ..< M_SG {
					theta := math.TAU * f32(j) / f32(M_SG)
					D := U * math.cos(theta) + V * math.sin(theta)
					vc := scale_rgb(pankou_silk, 0.94 + 0.06 * math.cos(3.0 * theta - 12.0 * a))
					vc.w = MAT_MATTE
					append(&m.verts, Vertex3D{f8m_pts[k] + D * f8m_rad[k], safe_norm(D, N), vc, {f32(k) / f32(F8_M), f32(j) / f32(M_SG)}})
				}
			}
			for k in 0 ..< F8_M {
				kn := (k + 1) % F8_M
				r0 := f8m_base + u32(k * M_SG)
				r1 := f8m_base + u32(kn * M_SG)
				for j in 0 ..< M_SG {
					jn := (j + 1) % M_SG
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
		} else {
			F8_N :: 48
			f8_pts: [F8_N]Vec3
			f8_rad: [F8_N]f32
			f8_col: [F8_N]Vec4
			for k in 0 ..< F8_N {
				a := math.TAU * f32(k) / f32(F8_N)
				f8_pts[k] = C + X * (0.026 * sx * math.sin(a)) + Y * (0.0068 * math.sin(2.0 * a)) + N * (0.0026 * math.cos(a))
				f8_rad[k] = 0.00185 + 0.00015 * math.cos(4.0 * a)
				cc := scale_rgb(frog_col, 0.94 + 0.06 * math.cos(6.0 * a))
				cc.w = MAT_MATTE
				f8_col[k] = cc
			}
			f8_base := u32(len(m.verts))
			for k in 0 ..< F8_N {
				kp := (k + F8_N - 1) % F8_N
				kn := (k + 1) % F8_N
				T := safe_norm(f8_pts[kn] - f8_pts[kp], X)
				U := safe_norm(vec3_cross(N, T), Y)
				V := safe_norm(vec3_cross(T, U), N)
				for j in 0 ..< 8 {
					h := math.TAU * f32(j) / 8.0
					D := U * math.cos(h) + V * math.sin(h)
					append(&m.verts, Vertex3D{f8_pts[k] + D * f8_rad[k], safe_norm(D, N), f8_col[k], {f32(k) / f32(F8_N), f32(j) / 8.0}})
				}
			}
			for k in 0 ..< F8_N {
				kn := (k + 1) % F8_N
				r0 := f8_base + u32(k * 8)
				r1 := f8_base + u32(kn * 8)
				for j in 0 ..< 8 {
					jn := (j + 1) % 8
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
		}

		// Cross-bar spindle + braided button loop (24x8 closed sweep) + central brass bead core!
		add_cylinder_between(m, c_pos - tan_x * 0.016, c_pos + tan_x * 0.016, 0.0032, 0.0032, 8, frog_col, true)
		B := C + N * 0.0058
		BL_N :: 24
		bl_pts: [BL_N]Vec3
		for k in 0 ..< BL_N {
			b := math.TAU * f32(k) / f32(BL_N)
			bl_pts[k] = B + X * (0.0054 * math.cos(b)) + Y * (0.0048 * math.sin(b)) + N * (0.00085 * math.sin(3.0 * b))
		}
		bl_base := u32(len(m.verts))
		for k in 0 ..< BL_N {
			kp := (k + BL_N - 1) % BL_N
			kn := (k + 1) % BL_N
			T := safe_norm(bl_pts[kn] - bl_pts[kp], X)
			U := safe_norm(vec3_cross(N, T), Y)
			V := safe_norm(vec3_cross(T, U), N)
			for j in 0 ..< 8 {
				h := math.TAU * f32(j) / 8.0
				D := U * math.cos(h) + V * math.sin(h)
				append(&m.verts, Vertex3D{bl_pts[k] + D * 0.00145, safe_norm(D, N), btn_silk, {f32(k) / f32(BL_N), f32(j) / 8.0}})
			}
		}
		for k in 0 ..< BL_N {
			kn := (k + 1) % BL_N
			r0 := bl_base + u32(k * 8)
			r1 := bl_base + u32(kn * 8)
			for j in 0 ..< 8 {
				jn := (j + 1) % 8
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		add_sculpted_ellipsoid(m, B + N * 0.0007, {0.0039, 0.0039, 0.0039}, 0, 6, 12, brass_core)
	}
}

// Open octagonal chamfered brass belt buckle with angled pin tongue & crisp metallic bevel facets.
@(private="file")
add_chamfered_buckle :: proc(m: ^Mesh_Data, p: Vec3, w, h, d, face: f32, c: Vec4) {
	q := [8][2]f32{{-0.82, -1}, {0.82, -1}, {1, -0.74}, {1, 0.74}, {0.82, 1}, {-0.82, 1}, {-1, 0.74}, {-1, -0.74}}
	profile := [8][3]f32{
		{0.94, 0.91, -1.00}, {1.00, 1.00, -0.62}, {1.00, 1.00, 0.62}, {0.94, 0.91, 1.00},
		{0.76, 0.68,  1.00}, {0.70, 0.59,  0.62}, {0.70, 0.59, -0.62}, {0.76, 0.68, -1.00},
	}
	lum := [8]f32{0.78, 0.89, 1.08, 1.00, 0.92, 0.69, 0.72, 0.76}
	g: [8][8]Vec3
	for i in 0 ..< 8 {
		for j in 0 ..< 8 {
			g[i][j] = p + Vec3{w * q[i][0] * profile[j][0], h * q[i][1] * profile[j][1], face * d * profile[j][2]}
		}
	}
	for i in 0 ..< 8 {
		k := (i + 1) % 8
		for j in 0 ..< 8 {
			l := (j + 1) % 8
			a, b, e, f := g[i][j], g[k][j], g[k][l], g[i][l]
			n := vec3_cross(b - a, f - a) * face
			emit_quad_flat_out(m, a, b, e, f, n, scale_rgb(c, lum[j]))
		}
	}
	add_cylinder_between(m, p + Vec3{-0.84 * w, 0, 0}, p + Vec3{0.82 * w, 0, 0.62 * d * face}, 0.10 * h, 0.055 * h, 10, c, true)
}

// Smoothly draped double-sided pleated cloth sash ribbon with gentle sinusoidal fold waves & contrasting trim hem!
@(private="file")
add_pleated_sash_tail :: proc(
	m: ^Mesh_Data,
	cx, cy, cz, w, l, sway, pitch: f32,
	col, trim_col: Vec4,
) {
	NI :: 24
	NJ :: 12
	gf, gb: [NI + 1][NJ + 1]Vec3
	for i in 0 ..= NI {
		t := f32(i) / f32(NI)
		for j in 0 ..= NJ {
			u := 2.0 * f32(j) / f32(NJ) - 1.0
			x := cx + 0.5 * w * u * (1.0 - 0.09 * t) + sway * l * (t - 0.5)
			y := cy + l * (0.5 - t) + 0.004 * u * u * t * t
			z := cz - pitch * l * (t - 0.5) + 0.0038 * math.sin(3.0 * math.PI * u + 1.2 * t) * (0.35 + 0.65 * t)
			gf[i][j] = {x, y, z}
			gb[i][j] = {x, y, z - 0.0035}
		}
	}
	// Smooth front & back surfaces (directly indexed!)
	for side in 0 ..< 2 {
		is_back := side == 1
		base := u32(len(m.verts))
		for i in 0 ..= NI {
			is_hem := i >= NI - 3
			vc_row := is_hem ? trim_col : col
			for j in 0 ..= NJ {
				p := is_back ? gb[i][j] : gf[i][j]
				dt := (is_back ? gb[min(i + 1, NI)][j] : gf[min(i + 1, NI)][j]) - (is_back ? gb[max(i - 1, 0)][j] : gf[max(i - 1, 0)][j])
				du := (is_back ? gb[i][min(j + 1, NJ)] : gf[i][min(j + 1, NJ)]) - (is_back ? gb[i][max(j - 1, 0)] : gf[i][max(j - 1, 0)])
				n := safe_norm(vec3_cross(dt, du), {0, 0, 1})
				if is_back {
					n = -n
				}
				if (is_back && n.z > 0) || (!is_back && n.z < 0) {
					n = -n
				}
				sh := is_back ? f32(0.84) : (0.95 + 0.06 * max(n.z, f32(0.0)))
				append(&m.verts, Vertex3D{p, n, scale_rgb(vc_row, sh), {f32(j) / f32(NJ), f32(i) / f32(NI)}})
			}
		}
		stride := u32(NJ + 1)
		for i in 0 ..< NI {
			for j in 0 ..< NJ {
				a := base + u32(i) * stride + u32(j)
				b := a + 1
				c := a + stride + 1
				d := a + stride
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, m.verts[a].normal) >= 0 {
					append(&m.indices, a, b, c, a, c, d)
				} else {
					append(&m.indices, a, c, b, a, d, c)
				}
			}
		}
	}
	// Close side & bottom ribbon perimeter edges
	for i in 0 ..< NI {
		vc := (i >= NI - 3) ? trim_col : scale_rgb(col, 0.88)
		emit_quad_flat_out(m, gf[i][0], gb[i][0], gb[i + 1][0], gf[i + 1][0], {-1, 0, 0}, vc)
		emit_quad_flat_out(m, gf[i][NJ], gf[i + 1][NJ], gb[i + 1][NJ], gb[i][NJ], {1, 0, 0}, vc)
	}
	for j in 0 ..< NJ {
		emit_quad_flat_out(m, gf[NI][j], gb[NI][j], gb[NI][j + 1], gf[NI][j + 1], {0, -1, 0}, trim_col)
	}
}

// Contoured rounded superquadric cloth/leather hip pouch with conformal overhanging flap,
// running linen stitches & gleaming sculpted toggle clasp!
@(private="file")
add_stitched_pouch :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	rx, ry, rz, yaw: f32,
	body_col, flap_col, stitch_col, toggle_col: Vec4,
	jade_toggle := false,
	gao_rivets := false,
) {
	// 1. Rounded superquadric body (16 lat x 28 lon, directly indexed smooth normals)
	NR :: 16
	NS :: 28
	bg: [NR + 1][NS]Vec3
	for r in 0 ..= NR {
		phi := -math.PI * 0.5 + math.PI * f32(r) / f32(NR)
		cp := spow(math.cos(phi), 0.65)
		sp := spow(math.sin(phi), 0.65)
		for s in 0 ..< NS {
			th := math.TAU * f32(s) / f32(NS)
			lx := rx * cp * spow(math.cos(th), 0.70)
			ly := ry * sp
			lz := rz * cp * spow(math.sin(th), 0.70)
			bg[r][s] = center + rot_y({lx, ly, lz}, yaw)
		}
	}
	base := u32(len(m.verts))
	for r in 0 ..= NR {
		for s in 0 ..< NS {
			p := bg[r][s]
			out_r := safe_norm(p - center, {0, 0, 1})
			n := out_r
			if r > 0 && r < NR {
				da := bg[r][(s + 1) % NS] - bg[r][(s + NS - 1) % NS]
				dp := bg[r + 1][s] - bg[r - 1][s]
				n = safe_norm(vec3_cross(da, dp), out_r)
				if mesh_dot(n, out_r) < 0 {
					n = -n
				}
			} else {
				n = (r == 0) ? Vec3{0, -1, 0} : Vec3{0, 1, 0}
			}
			vc := char_ao(body_col, (r < 3) ? f32(0.08) : f32(0.0), 0.35 * n.y)
			append(&m.verts, Vertex3D{p, n, vc, {f32(s) / f32(NS), f32(r) / f32(NR)}})
		}
	}
	for r in 0 ..< NR {
		for s in 0 ..< NS {
			sn := (s + 1) % NS
			a := base + u32(r * NS + s)
			b := base + u32(r * NS + sn)
			c := base + u32((r + 1) * NS + sn)
			d := base + u32((r + 1) * NS + s)
			if r == 0 {
				cr := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[d].pos - m.verts[a].pos)
				if mesh_dot(cr, {0, -1, 0}) >= 0 {
					append(&m.indices, a, c, d)
				} else {
					append(&m.indices, a, d, c)
				}
			} else if r == NR - 1 {
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, {0, 1, 0}) >= 0 {
					append(&m.indices, a, b, c)
				} else {
					append(&m.indices, a, c, b)
				}
			} else {
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, m.verts[a].normal) >= 0 {
					append(&m.indices, a, b, c, a, c, d)
				} else {
					append(&m.indices, a, c, b, a, d, c)
				}
			}
		}
	}

	// 2. Conformal curved overhanging front flap + running hemp hem stitches + sculpted toggle clasp!
	eval_front_z :: proc(rx, ry, rz, lx, ly: f32) -> f32 {
		ny := clamp(ly / max(ry, f32(0.01)), f32(-0.98), f32(0.98))
		cp := math.pow(max(1.0 - math.pow(abs(ny), 2.0 / 0.65), f32(0.01)), 0.65 * 0.5)
		nx := clamp(lx / max(rx * cp, f32(0.005)), f32(-0.96), f32(0.96))
		sz := math.pow(max(1.0 - math.pow(abs(nx), 2.0 / 0.70), f32(0.01)), 0.70 * 0.5)
		return rz * cp * sz
	}
	FNU :: 14
	FNV :: 8
	fg: [FNV + 1][FNU + 1]Vec3
	for iv in 0 ..= FNV {
		t := f32(iv) / f32(FNV)
		for iu in 0 ..= FNU {
			u := 2.0 * f32(iu) / f32(FNU) - 1.0
			lx := rx * 0.90 * u
			ly := ry * (0.82 - 0.88 * t + 0.12 * t * u * u)
			lz := eval_front_z(rx, ry, rz, lx, ly) + 0.0038 + 0.0018 * math.sin(math.PI * t)
			fg[iv][iu] = center + rot_y({lx, ly, lz}, yaw)
		}
	}
	fwd_w := rot_y({0, 0, 1}, yaw)
	for iv in 0 ..< FNV {
		for iu in 0 ..< FNU {
			is_hem := iv == FNV - 1 || iu == 0 || iu == FNU - 1
			vc := is_hem ? scale_rgb(flap_col, 0.86) : flap_col
			emit_quad_flat_out(m, fg[iv][iu], fg[iv][iu + 1], fg[iv + 1][iu + 1], fg[iv + 1][iu], fwd_w, vc)
		}
	}
	// 10 crisp running stitches along the curved flap hem
	for si in 0 ..< 10 {
		u0 := -0.82 + f32(si) * 0.17
		u1 := u0 + 0.095
		ly0 := ry * (0.82 - 0.88 * 0.92 + 0.12 * 0.92 * u0 * u0)
		ly1 := ry * (0.82 - 0.88 * 0.92 + 0.12 * 0.92 * u1 * u1)
		lx0, lx1 := rx * 0.88 * u0, rx * 0.88 * u1
		p0 := center + rot_y({lx0, ly0, eval_front_z(rx, ry, rz, lx0, ly0) + 0.0056}, yaw)
		p1 := center + rot_y({lx1, ly1, eval_front_z(rx, ry, rz, lx1, ly1) + 0.0056}, yaw)
		add_cylinder_between(m, p0, p1, 0.0009, 0.0009, 5, stitch_col, true)
	}
	// Optional hammered brass corner rivets on Old Iron-Back Gao's leather tool pouch (Recipe 006)
	if gao_rivets {
		r_prof := [3][2]f32{{0.0038, -0.0004}, {0.0035, 0.0009}, {0.0023, 0.0018}}
		for iu in ([2]int{2, 12}) {
			for iv in ([4]int{1, 3, 5, 7}) {
				P := fg[iv][iu]
				U := fg[iv][iu + 1] - fg[iv][iu - 1]
				V := fg[iv + 1][iu] - fg[iv - 1][iu]
				N := safe_norm(vec3_cross(V, U), fwd_w)
				if mesh_dot(N, fwd_w) < 0 {
					N = -N
				}
				E := safe_norm(U - N * mesh_dot(U, N), rot_y({1, 0, 0}, yaw))
				F := vec3_cross(N, E)
				R_SEGS :: 12
				r_base := u32(len(m.verts))
				for ri in 0 ..< 3 {
					for j in 0 ..< R_SEGS {
						th := math.TAU * f32(j) / f32(R_SEGS)
						D := E * math.cos(th) + F * math.sin(th)
						pos := P + D * r_prof[ri][0] + N * r_prof[ri][1]
						// Outward domed stud normal
						k_n := (ri == 0) ? f32(0.15) : ((ri == 1) ? f32(0.45) : f32(0.75))
						nrm := safe_norm(D * (1.0 - k_n) + N * k_n, N)
						append(&m.verts, Vertex3D{pos, nrm, toggle_col, {f32(j) / f32(R_SEGS), f32(ri) / 3.0}})
					}
				}
				apex_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{P + N * 0.00225, N, toggle_col, {0.5, 1.0}})
				for ri in 0 ..< 2 {
					r0 := r_base + u32(ri * R_SEGS)
					r1 := r_base + u32((ri + 1) * R_SEGS)
					for j in 0 ..< R_SEGS {
						jn := (j + 1) % R_SEGS
						emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
						emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
					}
				}
				top_r := r_base + u32(2 * R_SEGS)
				for j in 0 ..< R_SEGS {
					jn := (j + 1) % R_SEGS
					emit_indexed_tri_out(m, top_r + u32(j), top_r + u32(jn), apex_idx, 1e-22)
				}
			}
		}
	}
	// Gleaming horizontal brass toggle clasp OR Lao Gu's miniature carved fluted jade toggle (Recipe 004)!
	tz := eval_front_z(rx, ry, rz, 0, ry * 0.04) + 0.0072
	if jade_toggle {
		jade := Vec4{0.215, 0.465, 0.356, MAT_GLAZED}
		jade_dk := scale_rgb(jade, 0.68)
		C := center + rot_y({0, ry * 0.04, tz}, yaw)
		// 13-ring symmetric fluted profile along local X (in meters)
		j_prof := [13][2]f32{
			{-0.012, 0.0018}, {-0.011, 0.0040}, {-0.009, 0.0050}, {-0.007, 0.0044},
			{-0.006, 0.0036}, {-0.005, 0.0045}, { 0.000, 0.0050}, { 0.005, 0.0045},
			{ 0.006, 0.0036}, { 0.007, 0.0044}, { 0.009, 0.0050}, { 0.011, 0.0040},
			{ 0.012, 0.0018},
		}
		J_SEGS :: 24
		jg: [13][J_SEGS]Vec3
		for r in 0 ..< 13 {
			for j in 0 ..< J_SEGS {
				a := math.TAU * f32(j) / f32(J_SEGS)
				rad := j_prof[r][1] * (1.0 + 0.038 * math.cos(8.0 * a))
				loc := Vec3{j_prof[r][0], rad * math.cos(a), rad * math.sin(a)}
				jg[r][j] = C + rot_y(loc, yaw)
			}
		}
		jb := u32(len(m.verts))
		for r in 0 ..< 13 {
			vc := (r == 4 || r == 8) ? jade_dk : jade
			rc := C + rot_y({j_prof[r][0], 0, 0}, yaw)
			for j in 0 ..< J_SEGS {
				da := jg[r][(j + 1) % J_SEGS] - jg[r][(j + J_SEGS - 1) % J_SEGS]
				dx := jg[min(r + 1, 12)][j] - jg[max(r - 1, 0)][j]
				out_r := safe_norm(jg[r][j] - rc, {0, 1, 0})
				nrm := safe_norm(vec3_cross(da, dx), out_r)
				if mesh_dot(nrm, out_r) < 0 {
					nrm = -nrm
				}
				append(&m.verts, Vertex3D{jg[r][j], nrm, vc, {f32(j) / f32(J_SEGS), f32(r) / 12.0}})
			}
		}
		for r in 0 ..< 12 {
			r0 := jb + u32(r * J_SEGS)
			r1 := jb + u32((r + 1) * J_SEGS)
			for j in 0 ..< J_SEGS {
				jn := (j + 1) % J_SEGS
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// Distinct flat end cap fans along -X and +X
		for end_k in 0 ..< 2 {
			r := (end_k == 0) ? 0 : 12
			cn := rot_y({(end_k == 0) ? f32(-1) : f32(1), 0, 0}, yaw)
			cp := C + rot_y({j_prof[r][0], 0, 0}, yaw)
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{cp, cn, jade, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< J_SEGS {
				append(&m.verts, Vertex3D{jg[r][j], cn, jade, {0.5, 0.5}})
			}
			for j in 0 ..< J_SEGS {
				jn := (j + 1) % J_SEGS
				emit_indexed_tri_out(m, c_idx, rim + u32(j), rim + u32(jn), 1e-22)
			}
		}
	} else {
		add_sculpted_ellipsoid(m, center + rot_y({0, ry * 0.04, tz}, yaw), {0.012, 0.0052, 0.0052}, yaw, 8, 16, toggle_col)
	}
}

// Conformal stitched cloth patch resting smoothly over a torso loft (with individual running hemp stitches!).
@(private="file")
add_cloth_patch_on_loft :: proc(
	m: ^Mesh_Data,
	rows: [][4]f32,
	sx, cx, cy, pw, ph, rot_z_ang: f32,
	patch_col, stitch_col: Vec4,
) {
	NX :: 5
	NY :: 5
	grid: [NY + 1][NX + 1]Vec3
	nrms: [NY + 1][NX + 1]Vec3
	ca, sa := math.cos(rot_z_ang), math.sin(rot_z_ang)

	for j in 0 ..= NY {
		v := f32(j) / f32(NY) - 0.5
		for i in 0 ..= NX {
			u := f32(i) / f32(NX) - 0.5
			lx := u * pw
			ly := v * ph
			wx := cx + lx * ca - ly * sa
			wy := cy + lx * sa + ly * ca
			edge_lift := 0.0028 + 0.0012 * math.sin(math.PI * (u + 0.5)) * math.sin(math.PI * (v + 0.5))
			p, n := sample_torso_front(rows, sx, wx, wy, edge_lift)
			grid[j][i] = p
			nrms[j][i] = n
		}
	}
	for j in 0 ..< NY {
		for i in 0 ..< NX {
			is_border := (i == 0 || i == NX - 1 || j == 0 || j == NY - 1)
			vc := is_border ? scale_rgb(patch_col, 0.84) : patch_col
			out_v := nrms[j][i] + nrms[j + 1][i + 1]
			emit_quad_flat_out(m, grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i], out_v, vc)
		}
	}

	// Individual tiny cream hemp running stitches along all 4 perimeter edges
	emit_edge_stitches :: proc(m: ^Mesh_Data, rows: [][4]f32, sx, cx, cy, pw, ph, ca, sa: f32, edge: int, stitch_col: Vec4) {
		N_ST :: 5
		for k in 0 ..< N_ST {
			t0 := -0.44 + f32(k) * (0.88 / f32(N_ST))
			t1 := t0 + (0.50 / f32(N_ST))
			lx0, ly0, lx1, ly1: f32
			switch edge {
			case 0: lx0, ly0, lx1, ly1 = t0 * pw, -0.44 * ph, t1 * pw, -0.44 * ph
			case 1: lx0, ly0, lx1, ly1 = t0 * pw,  0.44 * ph, t1 * pw,  0.44 * ph
			case 2: lx0, ly0, lx1, ly1 = -0.44 * pw, t0 * ph, -0.44 * pw, t1 * ph
			case:   lx0, ly0, lx1, ly1 =  0.44 * pw, t0 * ph,  0.44 * pw, t1 * ph
			}
			p0, _ := sample_torso_front(rows, sx, cx + lx0 * ca - ly0 * sa, cy + lx0 * sa + ly0 * ca, 0.0046)
			p1, _ := sample_torso_front(rows, sx, cx + lx1 * ca - ly1 * sa, cy + lx1 * sa + ly1 * ca, 0.0046)
			add_cylinder_between(m, p0, p1, 0.0011, 0.0011, 4, stitch_col, true)
		}
	}
	for e in 0 ..< 4 {
		emit_edge_stitches(m, rows, sx, cx, cy, pw, ph, ca, sa, e, stitch_col)
	}
}

// Sculpted 5-plane chiseled stylized hand with beveled knuckle ridge, tapered finger wedge & opposable 2-segment thumb.
@(private="file")
add_sculpted_5plane_hand :: proc(m: ^Mesh_Data, wrist, dir, inward: Vec3, r_wr: f32, skin: Vec4) {
	d := safe_norm(dir, {0, -1, 0})
	inw := safe_norm(inward - d * mesh_dot(inward, d), {1, 0, 0})
	fwd := safe_norm(vec3_cross(d, inw), {0, 0, 1})

	// 5-plane pentagon cross-section (flat dorsal back, beveled radial/ulnar sides, cupped palm)
	pent := [5][2]f32{
		{ 0.88, -0.64},
		{ 0.88,  0.56},
		{ 0.12,  1.00},
		{-0.96,  0.46},
		{-0.79, -0.82},
	}
	plane_mul := [5]f32{0.96, 1.03, 1.05, 0.90, 0.94}
	// Longitudinal stations {dist, inward_off, rx_inw, rz_fwd}
	stations := [6][4]f32{
		{-0.005, 0.000, r_wr * 0.78, r_wr * 0.72},
		{ 0.016, 0.000, r_wr * 0.86, r_wr * 0.78},
		{ 0.038, 0.001, r_wr * 0.98, r_wr * 0.84},
		{ 0.062, 0.002, r_wr * 0.90, r_wr * 0.78}, // beveled knuckle ridge
		{ 0.082, 0.006, r_wr * 0.72, r_wr * 0.62},
		{ 0.095, 0.009, r_wr * 0.48, r_wr * 0.42},
	}

	rings: [6][5]Vec3
	ctrs: [6]Vec3
	for r in 0 ..< 6 {
		st := stations[r]
		c := wrist + d * st[0] + inw * st[1]
		ctrs[r] = c
		for k in 0 ..< 5 {
			rings[r][k] = c + inw * (pent[k][0] * st[2]) + fwd * (pent[k][1] * st[3])
		}
	}
	// Sculpted 5-plane hand kept as legacy fallback; standing & seated characters now use true 5-finger articulated hands!
	hand_ao := [5]f32{0.085, 0.035, 0.012, 0.000, 0.055}
	for r in 0 ..< 5 {
		c_mid := (ctrs[r] + ctrs[r + 1]) * 0.5
		for k in 0 ..< 5 {
			kn := (k + 1) % 5
			a, b := rings[r][k], rings[r][kn]
			c, e := rings[r + 1][kn], rings[r + 1][k]
			out_v := (a + b + c + e) * 0.25 - c_mid
			k_tone := plane_mul[k] * ((r == 3) ? f32(1.04) : f32(1.0))
			emit_quad_flat_out(m, a, b, c, e, out_v, char_ao(scale_rgb(skin, k_tone), hand_ao[r], (r == 3) ? 0.85 : 0.18))
		}
	}
	// Tip cap & root cap
	tip_c := ctrs[5] + d * 0.004
	for k in 0 ..< 5 {
		kn := (k + 1) % 5
		emit_tri_flat_out(m, rings[5][k], rings[5][kn], tip_c, d, scale_rgb(skin, 0.98))
		emit_tri_flat_out(m, rings[0][kn], rings[0][k], ctrs[0], -d, scale_rgb(skin, 0.88))
	}

	// Articulated 2-segment sculpted opposable thumb
	t0 := wrist + d * 0.026 + inw * 0.020 + fwd * 0.004
	t1 := t0 + d * 0.020 + inw * 0.015 + fwd * 0.011
	t2 := t1 + d * 0.018 + inw * 0.007 + fwd * 0.011
	add_faceted_cylinder_between(m, t0, t1, 0.019, 0.017, 6, skin, false)
	add_faceted_cylinder_between(m, t1, t2, 0.017, 0.011, 6, scale_rgb(skin, 1.03), true)
}

// True 5-finger articulated standing hand (Pass-5 Singularity: 41x32 phalanges with PIP/DIP creases,
// sculpted 9x32 curved nail beds, 12x24 MCP knuckles, 16x32 thenar pad & 8x40 pleated linen cuff emergence!).
// When `grip == true`, fingers & thumb wrap tightly around Lao Gu's flexed biandan pole!
@(private="file")
add_standing_hand :: proc(m: ^Mesh_Data, w, d0, h: Vec3, grip: bool) {
	d := safe_norm(d0, {0, -1, 0})
	u := safe_norm(h - d * mesh_dot(h, d), {1, 0, 0})
	f := safe_norm(vec3_cross(d, u), {0, 0, 1})
	if f.z < 0 {
		f = -f
	}
	skin   := SKIN_HAND
	knuck  := Vec4{0.885, 0.640, 0.468, MAT_MATTE}
	finger := scale_rgb(skin, 1.015)

	// Smooth wrist-to-palm bridge connecting cleanly inside the sleeve cuff
	if grip {
		q0: f32 = (0.355 * 0.355) / 0.429025
		palm_mid := Vec3{0.355, 1.355 - 0.063 * q0 - 0.026, -0.075 - 0.060 * q0 - 0.037}
		add_cylinder_between(m, w - d * 0.014, palm_mid, 0.024, 0.021, 10, apex_skin(char_ao(skin, 0.06, 0.15)), true)
	} else {
		// Anatomically contoured 6-ring x 16-side resting wrist bridge
		wd := [6]f32{-0.010, -0.003, 0.004, 0.013, 0.024, 0.034}
		wu := [6]f32{ 0.000,  0.000, 0.0003, 0.0008, 0.0015, 0.002}
		wr := [6]f32{ 0.024,  0.0239, 0.0234, 0.0226, 0.0222, 0.022}
		wp: [6]Vec3
		for i in 0 ..< 6 {
			wp[i] = w + d * wd[i] + u * wu[i]
		}
		add_tube_path(m, wp[:], wr[:], 16, apex_skin(char_ao(skin, 0.06, 0.15)), true)
	}

	// Pass-5 pleated linen inner-cuff emergence (8x40 open indexed rings around wrist)
	{
		axial_mm  := [8]f32{-5.0, -3.0, -1.0, 0.0, 1.5, 3.0, 4.0, 4.5}
		radius_mm := [8]f32{27.0, 27.5, 27.8, 28.0, 27.6, 26.7, 25.6, 24.0}
		linen_c   := Vec4{0.761, 0.690, 0.552, MAT_MATTE}
		linen_end := scale_rgb(linen_c, 0.86)
		linen_end.w = MAT_MATTE
		CS_N :: 40
		cg: [8][CS_N]Vec3
		cv: [8][CS_N]Vec3
		for ri in 0 ..< 8 {
			for si in 0 ..< CS_N {
				A := math.TAU * f32(si) / f32(CS_N)
				R_c := 0.001 * radius_mm[ri] + 0.00034 * math.cos(10.0 * A + 0.19 * f32(ri))
				V_c := u * math.cos(A) + f * math.sin(A)
				cg[ri][si] = w + d * (0.001 * axial_mm[ri] + 0.00028 * math.sin(5.0 * A)) + V_c * R_c
				cv[ri][si] = V_c
			}
		}
		cb := u32(len(m.verts))
		for ri in 0 ..< 8 {
			vc := (ri == 7) ? linen_end : linen_c
			for si in 0 ..< CS_N {
				da := cg[ri][(si + 1) % CS_N] - cg[ri][(si + CS_N - 1) % CS_N]
				dr := cg[min(ri + 1, 7)][si] - cg[max(ri - 1, 0)][si]
				nv := safe_norm(vec3_cross(da, dr), cv[ri][si])
				if mesh_dot(nv, cv[ri][si]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{cg[ri][si], nv, vc, {f32(si) / f32(CS_N), f32(ri) / 7.0}})
			}
		}
		for ri in 0 ..< 7 {
			r0 := cb + u32(ri * CS_N)
			r1 := cb + u32((ri + 1) * CS_N)
			for si in 0 ..< CS_N {
				sn := (si + 1) % CS_N
				emit_indexed_tri_out(m, r0 + u32(si), r0 + u32(sn), r1 + u32(sn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(si), r1 + u32(sn), r1 + u32(si), 1e-22)
			}
		}
	}

	// Curved anatomical metacarpal palm bar
	p: [11]Vec3
	r: [11]f32
	for i in 0 ..= 10 {
		t := f32(i) / 10.0
		if grip {
			x := 0.355 + 0.078 * (t - 0.5)
			q := (x * x) / 0.429025
			p[i] = {x, 1.355 - 0.063 * q - 0.026, -0.075 - 0.060 * q - 0.037}
		} else {
			p[i] = w + d * (0.033 + 0.007 * math.sin(math.PI * t)) + f * (0.078 * (t - 0.5)) + u * 0.002
		}
		r[i] = 0.007 + 0.0175 * math.sqrt(max(4.0 * t * (1.0 - t), f32(0.01)))
	}
	add_tube_path(m, p[:], r[:], 14, apex_skin(skin), true)

	// 4 individually articulated tapered fingers (pinky..index) + 2-segment opposable thumb (41x32 + 9x32 nail beds)!
	G_sh :: proc(t, c, s: f32) -> f32 {
		q := (t - c) / s
		return math.exp(-(q * q))
	}
	lens := [5]f32{0.044, 0.050, 0.053, 0.048, 0.042}
	curl := [4]f32{0.014, 0.012, 0.010, 0.007}
	loss := [4]f32{0.008, 0.007, 0.006, 0.004}
	nail_in  := Vec4{0.914, 0.712, 0.585, MAT_MATTE}
	nail_out := Vec4{0.839, 0.596, 0.451, MAT_MATTE}
	fp: [41]Vec3
	fr: [41]f32
	for k in 0 ..< 5 {
		a := f32(k) - 1.5
		b_j: f32 = 0.0
		for i in 0 ..= 40 {
			t := f32(i) / 40.0
			z := t * t * (3.0 - 2.0 * t)
			pip := G_sh(t, 0.405, 0.066)
			dip := G_sh(t, 0.710, 0.052)
			crease := G_sh(t, 0.475, 0.027) + G_sh(t, 0.767, 0.024)
			cos_c: f32 = grip ? 0.0006 : 0.00045
			ri := (0.0082 - 0.0015 * t + cos_c * math.cos(4.0 * math.PI * t)) * math.sqrt(max(1.0 - 0.94 * t * t * t * t * t * t, f32(0.04)))
			ri += 0.00048 * pip + 0.00032 * dip - 0.00017 * crease
			if grip {
				s_g := max(f32(0.0), 2.0 * t - 1.0)
				x := 0.355 + 0.019 * a
				b := -0.56 + 3.30 * t
				if k == 4 {
					x = 0.321 - 0.007 * t
					b = -0.65 - 1.60 * t + 0.22 * s_g
					ri *= 1.12
				}
				if i == 33 { b_j = b }
				q := (x * x) / 0.429025
				rr := 0.0275 + ri
				fp[i] = {x, 1.355 - 0.063 * q + rr * math.sin(b), -0.075 - 0.060 * q - rr * math.cos(b)}
			} else {
				if k == 4 {
					fp[i] = w + d * (0.021 + 0.040 * t) + u * (0.011 + 0.031 * t - 0.013 * t * t) + f * (0.012 + 0.024 * t)
					ri *= 1.32 + 0.055 * (1.0 - z)
					ri += 0.00068 * G_sh(t, 0.795, 0.115)
				} else {
					fp[i] = w + d * (0.043 + lens[k] * t - loss[k] * t * t * t) + f * (0.017 * a) + u * (0.002 + 0.005 * t + curl[k] * t * t * t)
				}
			}
			fr[i] = ri
		}
		add_tube_path(m, fp[:], fr[:], 32, apex_skin(finger), true)

		// Sculpted curved anatomical nail bed (9 radial rings x 32 sides + shared center)
		{
			j_n :: 33
			T_n := safe_norm(fp[j_n + 1] - fp[j_n - 1], d)
			D_n := grip ? Vec3{0, math.sin(b_j), -math.cos(b_j)} : (-u)
			N_n := safe_norm(D_n - T_n * mesh_dot(D_n, T_n), f)
			B_n := safe_norm(vec3_cross(T_n, N_n), u)
			C_n := fp[j_n] + N_n * (fr[j_n] - 0.00038)
			rx_n: f32 = (k == 4) ? (0.00318 * 1.22) : 0.00318
			ry_n: f32 = (k == 4) ? (0.00418 * 1.09) : 0.00418
			NR_N :: 9
			NS_N :: 32
			ng: [NR_N][NS_N]Vec3
			for ri in 1 ..= NR_N {
				rho := f32(ri) / f32(NR_N)
				for si in 0 ..< NS_N {
					th := math.TAU * f32(si) / f32(NS_N)
					xn := rx_n * rho * math.cos(th)
					yn := ry_n * rho * math.sin(th)
					ng[ri - 1][si] = C_n + B_n * xn + T_n * yn + N_n * (0.00076 * (1.0 - rho * rho) - 0.00026 * rho * rho)
				}
			}
			nc_p := C_n + N_n * 0.00076
			nc_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{nc_p, N_n, nail_in, {0.5, 0.5}})
			nb := u32(len(m.verts))
			for ri in 0 ..< NR_N {
				vc := (ri == NR_N - 1) ? nail_out : mix_rgb(nail_in, nail_out, f32(ri) / f32(NR_N - 1) * 0.45)
				vc.w = MAT_MATTE
				for si in 0 ..< NS_N {
					da := ng[ri][(si + 1) % NS_N] - ng[ri][(si + NS_N - 1) % NS_N]
					prev_p := (ri == 0) ? nc_p : ng[ri - 1][si]
					next_p := (ri == NR_N - 1) ? ng[ri][si] : ng[ri + 1][si]
					dr := next_p - prev_p
					nv := safe_norm(vec3_cross(da, dr), N_n)
					if mesh_dot(nv, N_n) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{ng[ri][si], nv, vc, {f32(si) / f32(NS_N), f32(ri + 1) / f32(NR_N)}})
				}
			}
			for si in 0 ..< NS_N {
				sn := (si + 1) % NS_N
				emit_indexed_tri_out(m, nc_idx, nb + u32(si), nb + u32(sn), 1e-22)
			}
			for ri in 0 ..< NR_N - 1 {
				r0 := nb + u32(ri * NS_N)
				r1 := nb + u32((ri + 1) * NS_N)
				for si in 0 ..< NS_N {
					sn := (si + 1) % NS_N
					emit_indexed_tri_out(m, r0 + u32(si), r0 + u32(sn), r1 + u32(sn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(si), r1 + u32(sn), r1 + u32(si), 1e-22)
				}
			}
		}

		// MCP knuckle pads (12x24)
		if k < 4 {
			k_pos := grip ? (fp[0] - u * 0.003) : (fp[0] + d * 0.005 - u * 0.004)
			add_sculpted_ellipsoid(m, k_pos, {0.0075, 0.0075, 0.0075}, 0, 12, 24, apex_skin(knuck))
		}
	}
	if !grip {
		// Rounded thumb thenar pad (16x32)
		add_sculpted_ellipsoid(m, w + d * 0.036 + u * 0.017 + f * 0.021, {0.010, 0.010, 0.010}, 0, 16, 32, apex_skin(skin))
	}
}

// Genuine 2-strand twisted braided hemp rope between points a and b.
@(private="file")
add_braided_rope_segment :: proc(
	m: ^Mesh_Data,
	a, b: Vec3,
	strand_r: f32,
	twists: f32,
	steps: int,
	col1, col2: Vec4,
) {
	axis := b - a
	len_a := math.sqrt(mesh_dot(axis, axis))
	if len_a < 1e-4 || steps < 2 || steps > 32 {
		return
	}
	dir := axis / len_a
	ref := (abs(dir.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := safe_norm(vec3_cross(ref, dir), {1, 0, 0})
	v := vec3_cross(dir, u)

	pts: [33]Vec3
	rads: [33]f32
	for s in 0 ..< 2 {
		phase := f32(s) * math.PI
		for i in 0 ..= steps {
			t := f32(i) / f32(steps)
			ang := math.TAU * twists * t + phase
			off := (u * math.cos(ang) + v * math.sin(ang)) * (strand_r * 0.72)
			pts[i] = lerp_vec3(a, b, t) + off
			rads[i] = strand_r
		}
		add_tube_path(m, pts[:steps + 1], rads[:steps + 1], 5, (s == 0) ? col1 : col2, true)
	}
}

// Sculpted embroidered Mandarin chest rank-square (buzi): double gold thread border,
// 3D curved-neck ivory crane with splayed wings, vermilion sun disc & jade cloud/wave bars!
@(private="file")
add_buzi_rank_square :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	half_w, half_h: f32,
	gold, bg, ivory, red, jade: Vec4,
) {
	// Outer beveled brass/gold woven border + beveled deep navy brocade ground
	add_beveled_box(m, center, {half_w * 2.0, half_h * 2.0, 0.020}, 0, 0.003, gold)
	add_beveled_box(m, center + Vec3{0, 0, 0.008}, {half_w * 1.76, half_h * 1.76, 0.010}, 0, 0.002, bg)

	// Inner thin embroidered gold key-border frame
	iw := half_w * 0.78
	ih := half_h * 0.78
	fz := center.z + 0.0145
	frame := [5]Vec3{
		{center.x - iw, center.y - ih, fz},
		{center.x + iw, center.y - ih, fz},
		{center.x + iw, center.y + ih, fz},
		{center.x - iw, center.y + ih, fz},
		{center.x - iw, center.y - ih, fz},
	}
	frad := [5]f32{0.0022, 0.0022, 0.0022, 0.0022, 0.0022}
	add_tube_path(m, frame[:], frad[:], 6, gold, false)

	// Sculpted 3D embroidered white crane + bilateral golden cloud-scrolls at center of buzi
	cz := center.z + 0.0165
	sc := half_w / 0.105
	for s in ([2]f32{-1.0, 1.0}) {
		cp: [13]Vec3
		cr: [13]f32
		for j in 0 ..< 13 {
			u := f32(j) / 12.0
			cp[j] = center + Vec3{s * (0.014 + 0.052 * u) * sc, (-0.037 + 0.005 * math.sin(4.0 * math.PI * u)) * sc, 0.0145}
			cr[j] = 0.0015 + 0.0004 * math.sin(math.PI * u)
		}
		add_tube_path(m, cp[:], cr[:], 6, gold, true)
	}
	add_sculpted_ellipsoid(m, {center.x - 0.008 * sc, center.y - 0.008 * sc, cz}, {0.030 * sc, 0.015 * sc, 0.0045}, 0, 6, 12, ivory)
	neck := [5]Vec3{
		{center.x - 0.002 * sc, center.y - 0.002 * sc, cz + 0.001},
		{center.x + 0.022 * sc, center.y + 0.008 * sc, cz + 0.002},
		{center.x + 0.006 * sc, center.y + 0.024 * sc, cz + 0.002},
		{center.x - 0.004 * sc, center.y + 0.036 * sc, cz + 0.002},
		{center.x + 0.014 * sc, center.y + 0.044 * sc, cz + 0.002},
	}
	nrad := [5]f32{0.0042 * sc, 0.0038 * sc, 0.0034 * sc, 0.0033 * sc, 0.0040 * sc}
	add_tube_path(m, neck[:], nrad[:], 8, ivory, true)
	add_sculpted_ellipsoid(m, {center.x + 0.018 * sc, center.y + 0.045 * sc, cz + 0.002}, {0.009 * sc, 0.007 * sc, 0.004}, 0, 5, 10, ivory)
	add_cylinder_between(m, {center.x + 0.024 * sc, center.y + 0.045 * sc, cz + 0.0025}, {center.x + 0.044 * sc, center.y + 0.040 * sc, cz + 0.0025}, 0.0022 * sc, 0.0006 * sc, 6, gold, true)

	// Splayed multi-feather crane wings (7 sculpted feathers per side)
	for s in ([2]f32{-1.0, 1.0}) {
		for fi in 0 ..< 7 {
			u := f32(fi) / 6.0
			wa := Vec3{center.x - 0.005 * sc, center.y - 0.004 * sc, cz + 0.0015}
			wb := Vec3{center.x + s * (0.040 + 0.028 * u) * sc, center.y + (0.046 - 0.044 * u) * sc, cz + 0.0025}
			add_cylinder_between(m, wa, wb, 0.0030 * sc, 0.0012 * sc, 8, (fi == 0) ? gold : ivory, true)
		}
	}

	// Vermilion sun disc in upper-right corner & jade sea-wave bands along bottom
	add_cylinder_between(m, {center.x + 0.056 * sc, center.y + 0.056 * sc, cz - 0.002}, {center.x + 0.056 * sc, center.y + 0.056 * sc, cz + 0.0025}, 0.013 * sc, 0.013 * sc, 24, red, true)
	for wi in 0 ..< 2 {
		wy := center.y - (0.058 + f32(wi) * 0.014) * sc
		wpts: [9]Vec3
		wrad: [9]f32
		for k in 0 ..< 9 {
			u := f32(k) / 8.0 * 2.0 - 1.0
			wpts[k] = {center.x + u * 0.072 * sc, wy + 0.004 * sc * math.sin(u * math.PI * 2.5 + f32(wi)), cz + 0.0015}
			wrad[k] = 0.0022 * sc
		}
		add_tube_path(m, wpts[:], wrad[:], 6, jade, true)
	}

	// Pass-3 layered gilt cloud undercurls & crisp wave crest embroidered stitches (Recipe 008)!
	H_st := Vec4{0.98, 0.79, 0.39, MAT_GLAZED}
	J_st := Vec4{0.20, 0.53, 0.48, MAT_MATTE}
	for s in ([2]f32{-1.0, 1.0}) {
		c_pts: [49]Vec3
		c_rad: [49]f32
		c_col: [49]Vec4
		for i in 0 ..= 48 {
			u := f32(i) / 48.0
			a := 4.0 * math.PI * u
			c_pts[i] = center + Vec3{s * (0.015 + 0.051 * u) * sc, (-0.0435 + 0.0032 * math.sin(a)) * sc, 0.0154}
			c_rad[i] = 0.00105 * sc
			c_col[i] = H_st
		}
		add_clean_tube_polyline(m, c_pts[:], c_rad[:], c_col[:], 6, false, true, {0, 0, 1})
	}
	for k in 0 ..< 2 {
		wv_pts: [65]Vec3
		wv_rad: [65]f32
		wv_col: [65]Vec4
		col_w := (k == 0) ? H_st : J_st
		for i in 0 ..= 64 {
			u := f32(i) / 64.0
			x := 2.0 * u - 1.0
			wv_pts[i] = center + Vec3{0.072 * x * sc, (-0.055 - 0.014 * f32(k) + 0.004 * math.sin(2.5 * math.PI * x + f32(k))) * sc, 0.0192}
			wv_rad[i] = 0.00095 * sc
			wv_col[i] = col_w
		}
		add_clean_tube_polyline(m, wv_pts[:], wv_rad[:], wv_col[:], 6, false, true, {0, 0, 1})
	}

	// Pass-4 Zenith buzi embroidery: double rounded satin/gilt inset frames, 96 border couching stitches,
	// 14 raised crane feather rachises + 84 diagonal feather barbs, crimson crown + eye, and 10 pearl wave-foam curls!
	satin := Vec4{0.115, 0.205, 0.315, MAT_GLAZED}
	pearl := Vec4{0.965, 0.923, 0.795, MAT_GLAZED}
	gilt  := H_st
	inset_ext := [2][2]f32{{0.088 * sc, 0.086 * sc}, {0.091 * sc, 0.089 * sc}}
	inset_col := [2]Vec4{satin, gilt}
	for fi in 0 ..< 2 {
		hx := inset_ext[fi][0]
		hy := inset_ext[fi][1]
		rc := f32(0.004) * sc
		ipts: [80]Vec3
		irad: [80]f32
		icol: [80]Vec4
		idx := 0
		for edge in 0 ..< 4 {
			a0, a1: Vec2
			cc: Vec2
			ang0: f32
			switch edge {
			case 0: a0 = {-hx + rc, -hy}; a1 = { hx - rc, -hy}; cc = { hx - rc, -hy + rc}; ang0 = -math.PI * 0.5
			case 1: a0 = { hx, -hy + rc}; a1 = { hx,  hy - rc}; cc = { hx - rc,  hy - rc}; ang0 =  0.0
			case 2: a0 = { hx - rc,  hy}; a1 = {-hx + rc,  hy}; cc = {-hx + rc,  hy - rc}; ang0 =  math.PI * 0.5
			case:   a0 = {-hx,  hy - rc}; a1 = {-hx, -hy + rc}; cc = {-hx + rc, -hy + rc}; ang0 =  math.PI
			}
			for j in 0 ..< 12 {
				t := f32(j) / 12.0
				px := lerp_f32(a0.x, a1.x, t)
				py := lerp_f32(a0.y, a1.y, t)
				ipts[idx] = {center.x + px, center.y + py, center.z + 0.01365}
				irad[idx] = 0.00075
				icol[idx] = inset_col[fi]
				idx += 1
			}
			for j in 0 ..< 8 {
				ang := ang0 + (math.PI * 0.5) * f32(j) / 8.0
				px := cc.x + rc * math.cos(ang)
				py := cc.y + rc * math.sin(ang)
				ipts[idx] = {center.x + px, center.y + py, center.z + 0.01365}
				irad[idx] = 0.00075
				icol[idx] = inset_col[fi]
				idx += 1
			}
		}
		add_clean_tube_polyline(m, ipts[:], irad[:], icol[:], 6, true, false, {0, 0, 1})
	}
	// 96 gilt couching stitches around the inner border perimeter (4 edges x 24)
	bc_hx := 0.0895 * sc
	bc_hy := 0.0875 * sc
	bc_pad := 0.006 * sc
	for edge in 0 ..< 4 {
		e0, e1, T_e, B_e: Vec3
		switch edge {
		case 0:
			e0 = {center.x - bc_hx + bc_pad, center.y - bc_hy, center.z + 0.01445}
			e1 = {center.x + bc_hx - bc_pad, center.y - bc_hy, center.z + 0.01445}
			T_e = {1, 0, 0}; B_e = {0, 1, 0}
		case 1:
			e0 = {center.x + bc_hx, center.y - bc_hy + bc_pad, center.z + 0.01445}
			e1 = {center.x + bc_hx, center.y + bc_hy - bc_pad, center.z + 0.01445}
			T_e = {0, 1, 0}; B_e = {-1, 0, 0}
		case 2:
			e0 = {center.x + bc_hx - bc_pad, center.y + bc_hy, center.z + 0.01445}
			e1 = {center.x - bc_hx + bc_pad, center.y + bc_hy, center.z + 0.01445}
			T_e = {-1, 0, 0}; B_e = {0, -1, 0}
		case:
			e0 = {center.x - bc_hx, center.y + bc_hy - bc_pad, center.z + 0.01445}
			e1 = {center.x - bc_hx, center.y - bc_hy + bc_pad, center.z + 0.01445}
			T_e = {0, -1, 0}; B_e = {1, 0, 0}
		}
		for i in 0 ..< 24 {
			t := (f32(i) + 0.5) / 24.0
			P_st := lerp_vec3(e0, e1, t)
			add_clean_tube_seg(m, P_st - T_e * 0.00115 - B_e * 0.00165, P_st + T_e * 0.00115 + B_e * 0.00165, 0.00048, 0.00048, 6, gilt, gilt, true, true)
		}
	}
	// 14 embroidered pearl & gilt crane feather rachises + 84 diagonal feather barbs
	for s in ([2]f32{-1.0, 1.0}) {
		for fi in 0 ..< 7 {
			u := f32(fi) / 6.0
			wa := Vec3{center.x - 0.005 * sc, center.y - 0.004 * sc, cz + 0.0015}
			wb := Vec3{center.x + s * (0.040 + 0.028 * u) * sc, center.y + (0.046 - 0.044 * u) * sc, cz + 0.0025}
			r_col := (fi % 3 == 0) ? gilt : pearl
			rpts: [11]Vec3
			rrad: [11]f32
			rcol: [11]Vec4
			for j in 0 ..< 11 {
				t := 0.25 + 0.70 * f32(j) / 10.0
				Q := lerp_vec3(wa, wb, t)
				Q.z += 0.0030 - 0.0018 * t + 0.00022
				rpts[j] = Q
				rrad[j] = 0.00052 - 0.00024 * t
				rcol[j] = r_col
			}
			add_clean_tube_polyline(m, rpts[:], rrad[:], rcol[:], 6, false, true, {0, 0, 1})
			D_f := safe_norm({wb.x - wa.x, wb.y - wa.y, 0.0}, {1, 0, 0})
			B_f := Vec3{-D_f.y, D_f.x, 0.0}
			for tb in ([3]f32{0.52, 0.65, 0.78}) {
				Q := lerp_vec3(wa, wb, tb)
				Q.z += 0.0030 - 0.0018 * tb + 0.00022
				for sb in ([2]f32{-1.0, 1.0}) {
					add_clean_tube_seg(m, Q, Q - D_f * 0.0021 + B_f * (sb * 0.0011) - Vec3{0, 0, 0.0005}, 0.00036, 0.00022, 5, pearl, pearl, true, true)
				}
			}
		}
	}
	// Crimson red-crowned crane crest & dark bead eye
	add_sculpted_ellipsoid(m, center + Vec3{0.018 * sc, 0.049 * sc, 0.0218}, {0.0042 * sc, 0.0021 * sc, 0.0018}, 0, 6, 12, red)
	add_sculpted_ellipsoid(m, center + Vec3{0.021 * sc, 0.045 * sc, 0.0224}, {0.0011 * sc, 0.0011 * sc, 0.0011}, 0, 5, 10, bg)
	// 10 curling pearl sea-wave foam threads
	for k in 0 ..< 2 {
		for i in 0 ..< 5 {
			u := -0.8 + 0.4 * f32(i)
			A_w := 2.5 * math.PI * u + f32(k)
			fpts: [13]Vec3
			frad: [13]f32
			fcol: [13]Vec4
			for j in 0 ..= 12 {
				v := f32(j) / 12.0
				fpts[j] = center + Vec3{
					(0.072 * u + 0.005 * v) * sc,
					(-0.055 - 0.014 * f32(k) + 0.004 * math.sin(A_w) + 0.003 * math.sin(math.PI * v)) * sc,
					0.0201,
				}
				frad[j] = 0.00072 - 0.00036 * v
				fcol[j] = pearl
			}
			add_clean_tube_polyline(m, fpts[:], frad[:], fcol[:], 6, false, true, {0, 0, 1})
		}
	}

	// PASS-5 SINGULARITY OFFICIAL BUZI GRANDEUR (Agent 012):
	// Satin ground warp sheen, 2-strand twisted outer gilt braid, 13 silver crane breast scallops,
	// paired silver wing feather filaments & 3-row breaking frost-and-jade sea crests!
	{
		silver_b := Vec4{0.84, 0.90, 0.96, MAT_GLAZED}
		frost_b  := Vec4{0.98, 0.98, 0.94, MAT_GLAZED}
		jade_b   := Vec4{0.24, 0.57, 0.43, MAT_GLAZED}
		indigo_b := Vec4{0.095, 0.175, 0.295, MAT_GLAZED}
		ind_hi   := scale_rgb(indigo_b, 1.12)
		ind_hi.w = MAT_GLAZED

		// 1. Satin ground horizontal warp tubes (48 x 24 x 5) recessed behind embroidery
		for wi in 0 ..< 48 {
			w_c := (wi % 2 == 0) ? indigo_b : ind_hi
			wpts: [25]Vec3
			wrad: [25]f32
			wcol: [25]Vec4
			wy := (-0.078 + 0.156 * f32(wi) / 47.0) * sc
			for j in 0 ..= 24 {
				t := f32(j) / 24.0
				A := math.TAU * t
				wpts[j] = center + Vec3{(-0.079 + 0.158 * t) * sc, wy, 0.01312 + 0.00009 * math.sin(12.0 * A + f32(wi))}
				wrad[j] = 0.00024
				wcol[j] = w_c
			}
			add_clean_tube_polyline(m, wpts[:], wrad[:], wcol[:], 5, false, true, {0, 0, 1})
		}

		// 2. Outer twisted 2-strand gilt braid along all 4 square borders (8 x 64 x 6)
		for side_s in ([2]f32{-1.0, 1.0}) {
			for ks in 0 ..< 2 {
				b_c := (ks == 0) ? gilt : gold
				// Horizontal top/bottom braid
				hpts: [65]Vec3
				hrad: [65]f32
				hcol: [65]Vec4
				for j in 0 ..= 64 {
					t := f32(j) / 64.0
					A := math.TAU * t
					hpts[j] = center + Vec3{
						(-0.094 + 0.188 * t) * sc,
						side_s * (0.097 + 0.00072 * math.cos(18.0 * A + f32(ks) * math.PI)) * sc,
						0.01065 + 0.00072 * math.sin(18.0 * A + f32(ks) * math.PI),
					}
					hrad[j] = 0.00057 * sc
					hcol[j] = b_c
				}
				add_clean_tube_polyline(m, hpts[:], hrad[:], hcol[:], 6, false, true, {0, 0, 1})
				// Vertical left/right braid
				vpts: [65]Vec3
				vrad: [65]f32
				vcol: [65]Vec4
				for j in 0 ..= 64 {
					t := f32(j) / 64.0
					A := math.TAU * t
					vpts[j] = center + Vec3{
						side_s * (0.099 + 0.00072 * math.cos(18.0 * A + f32(ks) * math.PI)) * sc,
						(-0.092 + 0.184 * t) * sc,
						0.01065 + 0.00072 * math.sin(18.0 * A + f32(ks) * math.PI),
					}
					vrad[j] = 0.00057 * sc
					vcol[j] = b_c
				}
				add_clean_tube_polyline(m, vpts[:], vrad[:], vcol[:], 6, false, true, {0, 0, 1})
			}
		}

		// 3. 13 overlapping silver crane breast plumage scallops
		for bi in 0 ..< 13 {
			bx := (-0.029 + 0.0035 * f32(bi)) * sc
			spts: [13]Vec3
			srad: [13]f32
			scol: [13]Vec4
			for j in 0 ..= 12 {
				t := f32(j) / 12.0
				spts[j] = center + Vec3{
					bx + 0.0021 * sc * math.cos(math.PI * t),
					(-0.008 - 0.004 * math.sin(math.PI * t)) * sc,
					0.0205 + 0.00028 * math.sin(math.PI * t),
				}
				srad[j] = 0.00043 * sc
				scol[j] = silver_b
			}
			add_clean_tube_polyline(m, spts[:], srad[:], scol[:], 6, false, true, {0, 0, 1})
		}

		// 4. Twin silver satin embroidery filaments flanking each of the 14 crane wing feathers
		for s in ([2]f32{-1.0, 1.0}) {
			for fi in 0 ..< 7 {
				u := f32(fi) / 6.0
				wa := Vec3{center.x - 0.005 * sc, center.y - 0.004 * sc, cz + 0.0015}
				wb := Vec3{center.x + s * (0.040 + 0.028 * u) * sc, center.y + (0.046 - 0.044 * u) * sc, cz + 0.0025}
				D_w := wb - wa
				U_w := safe_norm({-D_w.y, D_w.x, 0.0}, {1, 0, 0})
				for side_f in ([2]f32{-1.0, 1.0}) {
					fpts: [17]Vec3
					frad: [17]f32
					fcol: [17]Vec4
					for j in 0 ..= 16 {
						q := 0.24 + 0.70 * f32(j) / 16.0
						fpts[j] = wa + D_w * q + U_w * (side_f * (0.00145 - 0.00065 * q) * sc) + Vec3{0, 0, 0.0021 - 0.00065 * q}
						frad[j] = 0.00029 * sc
						fcol[j] = silver_b
					}
					add_clean_tube_polyline(m, fpts[:], frad[:], fcol[:], 6, false, true, {0, 0, 1})
				}
			}
		}

		// 5. 3 rows x 9 breaking frost-and-jade sea crests along the lower wave band
		crest_cols := [3]Vec4{frost_b, jade_b, frost_b}
		for rk in 0 ..< 3 {
			for ci in 0 ..< 9 {
				cpts: [13]Vec3
				crad: [13]f32
				ccol: [13]Vec4
				for j in 0 ..= 12 {
					t := f32(j) / 12.0
					cpts[j] = center + Vec3{
						(-0.068 + 0.017 * f32(ci) + 0.0068 * t) * sc,
						(-0.049 - 0.007 * f32(rk) + 0.0026 * math.sin(math.PI * t)) * sc,
						0.0163 + 0.00045 * math.sin(math.PI * t),
					}
					crad[j] = 0.00048 * sc
					ccol[j] = crest_cols[rk]
				}
				add_clean_tube_polyline(m, cpts[:], crad[:], ccol[:], 6, false, true, {0, 0, 1})
			}
		}
	}
}


// =========================================================================
// 4B. HIGH-DENSITY 18x12 ORGANIC SCULPTED HEAD, ELDER LAO GU 9-LOCK BEARD
//     & SMOOTH 3-STRAND BRAIDED QUEUE
// =========================================================================

// Smooth tapered cubic Bezier hair/brow/mustache/beard lock with parallel-transport rings.
@(private="file")
gu_lock :: proc(m: ^Mesh_Data, p: Vec3, s: f32, a, b, c, d: Vec3, r: f32, col: Vec4) {
	pts: [15]Vec3
	rad: [15]f32
	for i in 0 ..= 14 {
		t := f32(i) / 14.0
		q := cubic_bezier(a, b, c, d, t)
		q.x *= s
		pts[i] = p + q
		rad[i] = r * (1.0 - 0.955 * t) * (1.0 + 0.44 * math.sin(math.PI * t))
	}
	add_tube_path(m, pts[:], rad[:], 10, col, true)
}

// Pass-4 multi-strand layered hair/eyebrow/mustache/beard bundle (5 curved strands x 18 axial x 8 radial)
// with root-to-tip tonal shading, gentle strand curl separation & capped tips!
@(private="file")
z1_strand_bundle :: proc(m: ^Mesh_Data, p: Vec3, s: f32, a, b, c, d: Vec3, r: f32, col: Vec4, elder: bool) {
	AX :: 18
	RD :: 8
	grey := Vec4{0.40, 0.38, 0.35, MAT_MATTE}
	root_c := elder ? Vec4{0.265, 0.255, 0.240, MAT_MATTE} : Vec4{0.065, 0.052, 0.047, MAT_MATTE}
	tip_c  := elder ? Vec4{0.865, 0.850, 0.805, MAT_MATTE} : mix_rgb(col, grey, 0.28)

	// Precompute parent curve centers & parallel-transported frames AFTER mirroring
	p_pos: [AX + 1]Vec3
	p_tan: [AX + 1]Vec3
	p_u:   [AX + 1]Vec3
	p_v:   [AX + 1]Vec3
	prev_t := Vec3{0, -1, 0}
	cur_u  := Vec3{1, 0, 0}
	for i in 0 ..= AX {
		t := f32(i) / f32(AX)
		q := cubic_bezier(a, b, c, d, t)
		q.x *= s
		p_pos[i] = p + q
		D := ((b - a) * ((1.0 - t) * (1.0 - t)) + (c - b) * (2.0 * t * (1.0 - t)) + (d - c) * (t * t)) * 3.0
		D.x *= s
		T := (mesh_dot(D, D) > 1e-12) ? vec3_norm(D) : prev_t
		if i == 0 {
			ref := (abs(T.z) < 0.90) ? Vec3{0, 0, 1} : Vec3{0, 1, 0}
			cur_u = safe_norm(vec3_cross(ref, T), {1, 0, 0})
		} else {
			up := cur_u - T * mesh_dot(cur_u, T)
			if mesh_dot(up, up) > 1e-10 {
				cur_u = safe_norm(up, cur_u)
			}
		}
		p_tan[i] = T
		p_u[i]   = cur_u
		p_v[i]   = safe_norm(vec3_cross(T, cur_u), {0, 0, 1})
		prev_t = T
	}

	ca_arr, sa_arr: [RD]f32
	for j in 0 ..< RD {
		th := math.TAU * f32(j) / f32(RD)
		ca_arr[j] = math.cos(th)
		sa_arr[j] = math.sin(th)
	}

	for k in 0 ..< 5 {
		h := f32(k) - 2.0
		phase := 1.37 * f32(k)
		gain := 0.94 + 0.025 * f32(k)

		C_st: [AX + 1]Vec3
		R_st: [AX + 1]f32
		col_st: [AX + 1]Vec4
		for i in 0 ..= AX {
			t := f32(i) / f32(AX)
			w := t * t * (3.0 - 2.0 * t)
			wave := math.sin(math.PI * t)
			curl := math.sin(math.TAU * t + phase) * wave
			lateral := r * (0.325 * h * (1.0 - 0.36 * w) + 0.075 * curl)
			depth   := r * (0.24 - 0.055 * h * h + 0.065 * curl)
			C_st[i] = p_pos[i] + p_u[i] * lateral + p_v[i] * depth
			R_st[i] = max(r * (0.41 - 0.035 * abs(h)) * (1.0 - 0.89 * t) * (1.0 + 0.21 * wave), f32(1e-4))
			tint := mix_rgb(mix_rgb(root_c, col, 0.68), tip_c, w)
			vc := scale_rgb(tint, gain)
			vc.w = MAT_MATTE
			col_st[i] = vc
		}

		// Independent strand parallel-transport frames & ring emission
		s_tan: [AX + 1]Vec3
		s_u:   [AX + 1]Vec3
		s_v:   [AX + 1]Vec3
		st_prev := p_tan[0]
		su := p_u[0]
		for i in 0 ..= AX {
			lo := max(i - 1, 0)
			hi := min(i + 1, AX)
			dl := C_st[hi] - C_st[lo]
			T := (mesh_dot(dl, dl) > 1e-12) ? vec3_norm(dl) : st_prev
			if i == 0 {
				up := su - T * mesh_dot(su, T)
				if mesh_dot(up, up) > 1e-10 {
					su = safe_norm(up, su)
				} else {
					ref := (abs(T.z) < 0.90) ? Vec3{0, 0, 1} : Vec3{0, 1, 0}
					su = safe_norm(vec3_cross(ref, T), {1, 0, 0})
				}
			} else {
				up := su - T * mesh_dot(su, T)
				if mesh_dot(up, up) > 1e-10 {
					su = safe_norm(up, su)
				}
			}
			s_tan[i] = T
			s_u[i] = su
			s_v[i] = safe_norm(vec3_cross(T, su), p_v[i])
			st_prev = T
		}

		base := u32(len(m.verts))
		for i in 0 ..= AX {
			lo := max(i - 1, 0)
			hi := min(i + 1, AX)
			d_len := math.sqrt(max(mesh_dot(C_st[hi] - C_st[lo], C_st[hi] - C_st[lo]), f32(1e-12)))
			slope := (R_st[lo] - R_st[hi]) / max(d_len, f32(1e-6))
			for j in 0 ..< RD {
				N_r := s_u[i] * ca_arr[j] + s_v[i] * sa_arr[j]
				pos := C_st[i] + N_r * R_st[i]
				nrm := safe_norm(N_r + s_tan[i] * slope, N_r)
				append(&m.verts, Vertex3D{pos, nrm, col_st[i], {0, 0}})
			}
		}
		for i in 0 ..< AX {
			r0 := base + u32(i * RD)
			r1 := base + u32((i + 1) * RD)
			for j in 0 ..< RD {
				jn := (j + 1) % RD
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// Root & tip flat cap rims with single center fan
		rc_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{C_st[0], -s_tan[0], col_st[0], {0, 0}})
		rrim := u32(len(m.verts))
		for j in 0 ..< RD {
			append(&m.verts, Vertex3D{m.verts[base + u32(j)].pos, -s_tan[0], col_st[0], {0, 0}})
		}
		for j in 0 ..< RD {
			jn := (j + 1) % RD
			emit_indexed_tri_out(m, rc_idx, rrim + u32(jn), rrim + u32(j), 1e-22)
		}

		last_r := base + u32(AX * RD)
		tc_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{C_st[AX], s_tan[AX], col_st[AX], {0, 0}})
		trim_r := u32(len(m.verts))
		for j in 0 ..< RD {
			append(&m.verts, Vertex3D{m.verts[last_r + u32(j)].pos, s_tan[AX], col_st[AX], {0, 0}})
		}
		for j in 0 ..< RD {
			jn := (j + 1) % RD
			emit_indexed_tri_out(m, tc_idx, trim_r + u32(j), trim_r + u32(jn), 1e-22)
		}
	}
}

@(private="file")
add_sculpted_head :: proc(m: ^Mesh_Data, p: Vec3, skin: Vec4, style := "", female := false, clean_shaven := false) {
	_ = skin
	// Warm sculptural mineral-ochre palette (activates world.hlsl skin_mask = 1.0, ZERO harsh black sunglasses!)
	face    := SKIN_SUNLIT
	brow_c  := SKIN_BROW
	cheek   := SKIN_CHEEK
	jaw     := SKIN_SHADE
	socket  := SKIN_SOCKET                          // {0.775, 0.550, 0.395, MAT_MATTE}
	under_b := Vec4{0.760, 0.520, 0.365, MAT_MATTE}
	eye_sep := Vec4{0.245, 0.155, 0.105, MAT_MATTE} // quiet recessed warm dark-sepia eye recess
	lip_up  := female ? Vec4{0.825, 0.500, 0.390, MAT_MATTE} : Vec4{0.795, 0.550, 0.395, MAT_MATTE}
	lip_lo  := female ? Vec4{0.875, 0.555, 0.440, MAT_MATTE} : Vec4{0.845, 0.600, 0.445, MAT_MATTE}
	ink     := Vec4{0.11, 0.085, 0.075, MAT_MATTE}
	grey    := Vec4{0.40, 0.38, 0.35, MAT_MATTE}
	silver  := Vec4{0.72, 0.71, 0.68, MAT_MATTE}

	is_merchant := style == "merchant" && !female
	is_official := style == "official" && !female
	is_scholar  := style == "scholar"  && !female
	is_rugged   := style == "douli"    && !female
	is_monk     := style == "monk"     && !female

	hair_col := ink
	if is_official {
		hair_col = grey
	} else if is_merchant {
		// Heroic Elder Lao Gu (age 61): warm weathered elder skin + silver-streaked hair!
		hair_col = {0.42, 0.41, 0.39, MAT_MATTE}
		face     = {0.82, 0.59, 0.43, MAT_MATTE}
		brow_c   = {0.87, 0.65, 0.48, MAT_MATTE}
		cheek    = {0.835, 0.590, 0.420, MAT_MATTE}
		jaw      = {0.780, 0.555, 0.400, MAT_MATTE}
	}

	// Pass-4 anatomical sculpted neck descending into open-throat Mandarin collar (33 rings x 64 sectors)
	// with organic sternocleidomastoid tendons, subtle Adam's apple & collar-shadow dermal harmony!
	neck_rows := [5][4]f32{
		{-0.220, 0.088, 0.082, -0.008},
		{-0.180, 0.076, 0.074, -0.008},
		{-0.145, 0.069, 0.069, -0.008},
		{-0.112, 0.070, 0.070, -0.007},
		{-0.088, 0.075, 0.073, -0.005},
	}
	{
		NK_SUB :: 8
		NK_R   :: 4 * NK_SUB // 32 intervals -> 33 rings
		NK_S   :: 64
		nk_g := make([][NK_S]Vec3, NK_R + 1, context.temp_allocator)
		nk_c := make([][NK_S]Vec4, NK_R + 1, context.temp_allocator)
		nk_ref := make([][NK_S]Vec3, NK_R + 1, context.temp_allocator)
		gauss_nk :: proc(q: f32) -> f32 { return math.exp(-q * q) }
		for r in 0 ..= NK_R {
			sp := min(r / NK_SUB, 3)
			fr := f32(r - sp * NK_SUB) / f32(NK_SUB)
			y  := lerp_f32(neck_rows[sp][0], neck_rows[sp + 1][0], fr)
			rx := lerp_f32(neck_rows[sp][1], neck_rows[sp + 1][1], fr)
			rz := lerp_f32(neck_rows[sp][2], neck_rows[sp + 1][2], fr)
			cz := lerp_f32(neck_rows[sp][3], neck_rows[sp + 1][3], fr)
			t := clamp((y + 0.200) / 0.106, f32(0.0), f32(1.0))
			h_scm := 0.34 + 1.28 * t
			F_env := math.sin(math.PI * t)
			F_env *= F_env
			for j in 0 ..< NK_S {
				a := math.TAU * f32(j) / f32(NK_S)
				sa, ca := math.sin(a), math.cos(a)
				D_scm := 0.0032 * F_env * (gauss_nk((a - h_scm) / 0.145) + gauss_nk((a - (math.TAU - h_scm)) / 0.145))
				A_lry := 0.0038 * gauss_nk((y + 0.143) / 0.011) * gauss_nk(sa / 0.215) * max(f32(0.0), ca) * F_env
				pos := p + Vec3{(rx + D_scm) * sa, y, cz + (rz + D_scm) * ca + A_lry}
				nk_g[r][j] = pos
				nk_ref[r][j] = safe_norm({sa / rx, 0.0, ca / rz}, {sa, 0.0, ca})
				bl, ao := z1_head_dermal_weights(pos, p, true)
				base_n := char_ao(jaw, 0.06 - 0.018 * clamp((D_scm + A_lry) / 0.004, f32(0.0), f32(1.0)), -0.15)
				nk_c[r][j] = z1_skin(base_n, bl, ao)
			}
		}
		nkb := u32(len(m.verts))
		for r in 0 ..= NK_R {
			r0 := max(r - 1, 0)
			r1 := min(r + 1, NK_R)
			for j in 0 ..< NK_S {
				jp := (j + NK_S - 1) % NK_S
				jn := (j + 1) % NK_S
				da := nk_g[r][jn] - nk_g[r][jp]
				dy := nk_g[r1][j] - nk_g[r0][j]
				nrm := safe_norm(vec3_cross(da, dy), nk_ref[r][j])
				if mesh_dot(nrm, nk_ref[r][j]) < 0 { nrm = -nrm }
				append(&m.verts, Vertex3D{nk_g[r][j], nrm, nk_c[r][j], {f32(j) / f32(NK_S), f32(r) / f32(NK_R)}})
			}
		}
		for r in 0 ..< NK_R {
			row0 := nkb + u32(r * NK_S)
			row1 := nkb + u32((r + 1) * NK_S)
			for j in 0 ..< NK_S {
				jn := (j + 1) % NK_S
				emit_indexed_tri_out(m, row0 + u32(j), row0 + u32(jn), row1 + u32(jn), 1e-20)
				emit_indexed_tri_out(m, row0 + u32(j), row1 + u32(jn), row1 + u32(j), 1e-20)
			}
		}
		// Flat bottom & top neck end caps
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : NK_R
			ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
			nr_src := (end_k == 0) ? neck_rows[0] : neck_rows[4]
			cp := p + Vec3{0, nr_src[0], nr_src[3]}
			bl, ao := z1_head_dermal_weights(cp, p, true)
			cc := z1_skin(char_ao(jaw, 0.06, -0.15), bl, ao)
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{cp, {0, ny, 0}, cc, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< NK_S {
				append(&m.verts, Vertex3D{nk_g[ri][j], {0, ny, 0}, cc, {0.5, 0.5}})
			}
			for j in 0 ..< NK_S {
				jn := (j + 1) % NK_S
				if end_k == 0 {
					emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-20)
				} else {
					emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-20)
				}
			}
		}
	}

	// Base anatomical skull & face control rows: {y, half_w, z_center, z_inner, z_cheek, z_rear}
	rows := [10][6]f32{
		{-0.120, 0.043, 0.087, 0.081, 0.053, 0.046}, // 0: tapered chin point
		{-0.092, 0.077, 0.103, 0.095, 0.071, 0.070}, // 1: lower jaw & chin plane
		{-0.066, 0.095, 0.111, 0.101, 0.085, 0.090}, // 2: mouth & jaw angle
		{-0.046, 0.103, 0.115, 0.105, 0.095, 0.102}, // 3: under-nose / philtrum
		{-0.026, 0.109, 0.145, 0.109, 0.109, 0.110}, // 4: nose tip & cheekbone peak
		{-0.004, 0.109, 0.131, 0.093, 0.098, 0.114}, // 5: lower eye socket & nose bridge
		{ 0.016, 0.108, 0.124, 0.091, 0.092, 0.116}, // 6: upper orbital recess
		{ 0.036, 0.111, 0.128, 0.122, 0.114, 0.118}, // 7: projecting brow ridge
		{ 0.082, 0.106, 0.114, 0.108, 0.094, 0.114}, // 8: forehead plane
		{ 0.118, 0.076, 0.082, 0.076, 0.062, 0.086}, // 9: upper cranium bevel
	}

	// Per-class sculptural expression profile:
	// {cheek_proj, brow_lift, brow_rad, must_span, must_drop, must_rad, beard_len, beard_rad}
	fp := [8]f32{0.003, 0.006, 0.0052, 0.048, -0.066, 0.0058, 0.032, 0.016} // guapimao: jovial
	if female {
		// Graceful Mid-Qing feminine brow arch (liuyemei), zero mustache, zero goatee/beard
		fp = {0.002, 0.0075, 0.0029, 0.0, 0.0, 0.0, 0.0, 0.0}
	} else {
		switch style {
		case "merchant": fp = { 0.001, 0.0045, 0.0058, 0.062, -0.088, 0.0078, 0.095, 0.022} // Elder Lao Gu
		case "douli":    fp = {-0.001, 0.0030, 0.0074, 0.047, -0.074, 0.0072, 0.048, 0.022} // Old Iron-Back Gao
		case "scholar":  fp = {-0.004, 0.0070, 0.0040, 0.044, -0.082, 0.0046, 0.078, 0.012} // Xu Wenyuan
		case "official": fp = {-0.002, 0.0040, 0.0050, 0.000,  0.000, 0.0000, 0.000, 0.000} // Lin Cheng
		case "monk":     fp = { 0.002, 0.0050, 0.0034, 0.000,  0.000, 0.0000, 0.000, 0.000} // Chan Monk
		}
		if clean_shaven {
			fp[3] = 0.0; fp[4] = 0.0; fp[5] = 0.0; fp[6] = 0.0; fp[7] = 0.0
		}
	}
	cheek_w := [4]f32{0.25, 0.75, 1.0, 0.35}
	for r in 2 ..= 5 {
		rows[r][4] += fp[0] * cheek_w[r - 2]
	}

	crown_tip := p + Vec3{0, 0.133, -0.006}
	jaw_bot   := p + Vec3{0, -0.128, -0.010}

	// High-density 18x12 smooth-shaded organic bilateral anatomical head sculpt (directly indexed!)
	t_levels := [18]f32{0, 1, 1.50, 1.73, 2, 3, 3.55, 4, 5, 5.24, 5.48, 5.72, 6, 6.58, 7, 7.28, 8, 9}
	u_cols   := [12]f32{0, 0.13, 0.24, 0.36, 0.48, 0.64, 0.83, 0.96, 1.00, 0.96, 0.68, 0}
	lip_dz   := [3]f32{0.0050, 0.0008, 0.0044}
	eye_dy   := [5]f32{-0.010, -0.004, 0.000, 0.005, 0.010}
	eye_dz   := [5]f32{0.001, 0.0042, -0.0024, 0.0044, -0.0012}

	// Monotone normalized arc-length perimeter zipper helper (Recipe 002)
	zip_chains :: proc(m: ^Mesh_Data, outer: []u32, inner: []u32) {
		no := len(outer)
		ni := len(inner)
		if no < 2 || ni < 2 {
			return
		}
		to := make([]f32, no, context.temp_allocator)
		ti := make([]f32, ni, context.temp_allocator)
		to[0] = 0
		for k in 1 ..< no {
			d := m.verts[outer[k]].pos - m.verts[outer[k - 1]].pos
			to[k] = to[k - 1] + math.sqrt(max(mesh_dot(d, d), f32(0)))
		}
		if to[no - 1] > 1e-8 {
			inv := 1.0 / to[no - 1]
			for k in 0 ..< no { to[k] *= inv }
		}
		to[no - 1] = 1.0

		ti[0] = 0
		for k in 1 ..< ni {
			d := m.verts[inner[k]].pos - m.verts[inner[k - 1]].pos
			ti[k] = ti[k - 1] + math.sqrt(max(mesh_dot(d, d), f32(0)))
		}
		if ti[ni - 1] > 1e-8 {
			inv := 1.0 / ti[ni - 1]
			for k in 0 ..< ni { ti[k] *= inv }
		}
		ti[ni - 1] = 1.0

		io, ii := 0, 0
		for io < no - 1 || ii < ni - 1 {
			if io == no - 1 {
				emit_indexed_tri_out(m, outer[io], inner[ii], inner[ii + 1], 1e-18)
				ii += 1
			} else if ii == ni - 1 {
				emit_indexed_tri_out(m, outer[io], inner[ii], outer[io + 1], 1e-18)
				io += 1
			} else if ti[ii + 1] <= to[io + 1] {
				emit_indexed_tri_out(m, outer[io], inner[ii], inner[ii + 1], 1e-18)
				ii += 1
			} else {
				emit_indexed_tri_out(m, outer[io], inner[ii], outer[io + 1], 1e-18)
				io += 1
			}
		}
	}

	monk_G_all: ^[2][32][24]Vec3 = nil
	monk_N_all: ^[2][32][24]Vec3 = nil
	if is_monk {
		monk_G_all = new([2][32][24]Vec3, context.temp_allocator)
		monk_N_all = new([2][32][24]Vec3, context.temp_allocator)
	}

	for s in ([2]f32{-1.0, 1.0}) {
		g, n: [18][12]Vec3
		tint: [18][12]Vec4
		is_dermal: [18][12]bool

		for r in 0 ..< 18 {
			t := t_levels[r]
			k := min(int(t), 8)
			f := t - f32(k)
			q: [6]f32
			for h in 0 ..< 6 {
				q[h] = lerp_f32(rows[k][h], rows[k + 1][h], f)
			}
			for j in 0 ..< 12 {
				u := u_cols[j]
				x := q[1] * u
				y := q[0]
				c := face
				dermal := true
				// Strictly monotonic rear-jaw-safe Z profile around cranium & face
				z := ([12]f32{
					q[2],
					0.42 * q[2] + 0.58 * q[3],
					q[3],
					0.70 * q[3] + 0.30 * q[4],
					0.39 * q[3] + 0.61 * q[4],
					q[4],
					0.64 * q[4],
					0.28 * q[4],
					-0.14 * q[5],
					-0.42 * q[5],
					-0.78 * q[5],
					-q[5],
				})[j]

				// Almond orbital envelope centered over eye (u ~ 0.44)
				a := max(f32(0.0), 1.0 - ((u - 0.44) / 0.24) * ((u - 0.44) / 0.24))
				a_warm := max(f32(0.0), 1.0 - ((u - 0.44) / 0.20) * ((u - 0.44) / 0.20))

				// Chin & jawline sculpt
				if r <= 1 {
					c = jaw
					z += 0.0032 * max(f32(0.0), 1.0 - u * 3.0)
				}
				// Carved upper & lower lip planes + recessed mouth parting crease
				if r >= 2 && r <= 4 && j <= 2 {
					z += lip_dz[r - 2] * max(f32(0.0), 1.0 - u * 3.0)
					c = (r == 2) ? lip_lo : ((r == 3) ? under_b : lip_up)
				}
				// Crisp nose underside shadow & sunlit nose bridge + subtle nostril wing (ala)
				if r == 5 && j == 0 {
					c = jaw
				}
				if r >= 6 && r <= 11 && j == 0 {
					c = brow_c
				}
				if r == 6 && j == 1 {
					z -= 0.0055
					y += 0.0020
					c = under_b
				}
				if r == 7 && j == 1 {
					z += 0.0042
					c = brow_c
				}
				// Contoured cheekbones & subtle elder laugh-line hollow on Lao Gu
				if r >= 5 && r <= 8 && j >= 4 && j <= 6 {
					z += 0.0032
					c = cheek
				}
				if is_merchant && r == 4 && j >= 3 && j <= 5 {
					c = mix_rgb(cheek, jaw, 0.32)
				}
				// Warm cheekbone-to-orbital glow (Recipe 002)
				if (r == 6 || r == 7) && j >= 3 && j <= 5 {
					c = mix_rgb(c, Vec4{0.86, 0.555, 0.375, MAT_MATTE}, 0.18 * a_warm)
				}
				// Contoured almond upper & lower eyelid planes (perimeter reference + Lao Gu F(c,r) basis)
				if r >= 8 && r <= 12 && j >= 2 && j <= 5 {
					y = 0.006 + 0.004 * (u - 0.44) + eye_dy[r - 8] * (0.18 + 0.82 * a)
					z += eye_dz[r - 8] * a
					if r == 10 {
						c = mix_rgb(socket, eye_sep, a)
						dermal = false
					} else if r == 12 {
						c = mix_rgb(face, socket, 0.72 * a)
					} else if r == 9 || r == 11 {
						c = mix_rgb(face, brow_c, 0.35 * a)
					}
				}
				// Smooth arched brow ridge shelf + warm orbital brow highlight (Recipe 002)
				if r >= 13 && r <= 15 && j >= 1 && j <= 5 {
					y += fp[1] * a
					z += 0.0032 * a
					if r == 14 {
						brow_tint := is_merchant ? silver : (is_monk ? jaw : hair_col)
						c = mix_rgb(brow_c, brow_tint, 0.42 * a)
						if !is_monk && a > 0.05 {
							dermal = false
						}
					} else {
						c = brow_c
						if j >= 2 {
							c = mix_rgb(c, Vec4{0.89, 0.655, 0.465, MAT_MATTE}, 0.14 * a_warm)
						}
					}
				}
				// Rugged lower chin stubble hint on Gao
				if is_rugged && r == 0 && j <= 3 {
					c = mix_rgb(jaw, hair_col, 0.45)
					dermal = false
				}
				// Cranial hairline & silver-streaked temples on Elder Lao Gu
				if !is_monk && (r >= 16 || (r >= 14 && j >= 7) || (r >= 9 && j >= 9)) {
					c = hair_col
					if is_merchant && (j == 7 || (r >= 13 && r <= 15 && j == 8)) {
						c = {0.63, 0.62, 0.59, MAT_MATTE}
					}
					dermal = false
				}
				g[r][j] = p + Vec3{s * x, y, z}
				// Subtle hat-brim forehead ambient occlusion (Recipe 019)
				if dermal {
					q_fh := g[r][j] - p
					front_fh := smoothstep(0.018, 0.094, q_fh.z)
					sh_fh := smoothstep(0.026, 0.084, q_fh.y) * (1.0 - smoothstep(0.105, 0.145, q_fh.y)) * front_fh
					gain_fh: f32 = (style == "douli") ? 0.152 : ((style == "official") ? 0.128 : 0.084)
					if style == "monk" || style == "" {
						gain_fh = 0.0
					}
					if gain_fh * sh_fh > 0.0 {
						c = char_ao(c, gain_fh * sh_fh, -0.42 * sh_fh)
					}
					c = apex_skin(c)
				}
				tint[r][j] = c
				is_dermal[r][j] = dermal
			}
		}

		// PASS-5 SINGULARITY 32x24 PORTRAIT BUST TOPOLOGY (Agents 001 + 002):
		// Smooth supraorbital-to-nasal-bridge transition, softer cheekbone/chin volume,
		// sculpted lip vermilion border & Cupid's bow, and rounded monk cranium contour.
		R_ref := [32]f32{0, 0.5, 1, 1.25, 1.5, 1.75, 2, 2.25, 2.5, 2.75, 3, 3.25, 3.5, 3.75, 4, 4.25, 4.5, 4.75, 5, 5.5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17}
		C_ref := [24]f32{0, 0.25, 0.5, 0.75, 1, 1.33, 1.67, 2, 2.5, 3, 3.5, 4, 5, 5.5, 6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10, 11}
		face_B :: proc(d, w: f32) -> f32 {
			t := max(f32(0.0), 1.0 - (d / w) * (d / w))
			return t * t
		}
		face_F :: proc(x, y, cx, cy, wx, wy: f32) -> f32 {
			return face_B(x - cx, wx) * face_B(y - cy, wy)
		}

		G_hi: [32][24]Vec3
		N_hi: [32][24]Vec3
		T_hi: [32][24]Vec4
		for r in 0 ..< 32 {
			a_idx := min(int(R_ref[r]), 16)
			v_f := R_ref[r] - f32(a_idx)
			r_near := clamp(int(math.floor(R_ref[r] + 0.5)), 0, 17)
			for j in 0 ..< 24 {
				b_idx := min(int(C_ref[j]), 10)
				u_f := C_ref[j] - f32(b_idx)
				c_near := clamp(int(math.floor(C_ref[j] + 0.5)), 0, 11)

				// Bilinear interpolation (columns first)
				p0 := lerp_vec3(g[a_idx][b_idx], g[a_idx][b_idx + 1], u_f)
				p1 := lerp_vec3(g[a_idx + 1][b_idx], g[a_idx + 1][b_idx + 1], u_f)
				P_w := lerp_vec3(p0, p1, v_f)

				c0 := mix_rgb(tint[a_idx][b_idx], tint[a_idx][b_idx + 1], u_f)
				c1 := mix_rgb(tint[a_idx + 1][b_idx], tint[a_idx + 1][b_idx + 1], u_f)
				C_v := mix_rgb(c0, c1, v_f)
				C_v.w = tint[r_near][c_near].w

				P_loc := P_w - p
				if j <= 14 {
					ax := abs(P_loc.x)
					ay := P_loc.y
					dz: f32 = 0.0
					dz += 0.0034 * face_F(ax, ay, 0.044,  0.035, 0.045, 0.022)   // smoother supraorbital brow shelf
					dz += 0.0024 * face_F(ax, ay, 0.000,  0.025, 0.025, 0.029)   // glabella-to-nasal transition
					dz -= 0.0030 * face_F(ax, ay, 0.048,  0.006, 0.041, 0.025)   // orbital hollow
					dz += 0.0042 * face_F(ax, ay, 0.065, -0.025, 0.037, 0.030)   // softer cheekbone volume
					dz -= 0.0020 * face_F(ax, ay, 0.072, -0.055, 0.033, 0.026)   // gentle submalar contour
					dz += 0.0026 * face_F(ax, ay, 0.000,  0.002, 0.018, 0.037)   // nasal dorsum bridge
					dz += 0.0052 * face_F(ax, ay, 0.021, -0.032, 0.012, 0.013)   // alar nostril flare
					dz -= 0.0028 * face_F(ax, ay, 0.013, -0.039, 0.007, 0.008)   // nostril undercut
					dz -= 0.0030 * face_F(ax, ay, 0.000, -0.050, 0.008, 0.010)   // philtrum hollow
					dz += 0.0018 * face_F(ax, ay, 0.009, -0.050, 0.007, 0.011)   // philtral columns
					dz += 0.0032 * face_F(ax, ay, 0.010, -0.066, 0.015, 0.007)   // Cupid's bow crest
					dz -= 0.0009 * face_F(ax, ay, 0.000, -0.066, 0.006, 0.006)   // Cupid's bow dip
					dz -= 0.0016 * face_F(ax, ay, 0.000, -0.07302, 0.033, 0.0045) // mouth parting crease
					dz += 0.0036 * face_F(ax, ay, 0.000, -0.079, 0.032, 0.0075)  // lower vermilion fullness
					dz += 0.0029 * face_F(ax, ay, 0.011, -0.096, 0.030, 0.021)   // softer chin pad
					dz -= 0.0013 * face_F(ax, ay, 0.000, -0.095, 0.009, 0.014)   // subtle chin cleft
					// Sculpted lip vermilion border & Cupid's bow contour
					bow := -0.0665 + 0.0021 * face_B(ax - 0.010, 0.009) - 0.0008 * face_B(ax, 0.006) - 0.0030 * (ax / 0.036) * (ax / 0.036)
					vu := face_B(ay - bow, 0.0048) * face_B(ax, 0.038)
					vl := face_B(ay + 0.080, 0.0055) * face_B(ax, 0.035)
					dz += 0.00115 * vu + 0.00085 * vl
					if is_dermal[r_near][c_near] {
						C_v = mix_rgb(mix_rgb(C_v, lip_up, 0.42 * vu), lip_lo, 0.38 * vl)
					}
					P_loc.x *= 1.0 - 0.036 * face_B(ay + 0.099, 0.023) * face_B(ax - 0.062, 0.040)
					P_loc.z += dz
				}
				if is_monk && r >= 28 {
					h_cr := math.sin(math.PI * f32(r - 28) / 3.0)
					P_loc.x *= 1.0 + 0.012 * h_cr
					P_loc.y += 0.00125 * h_cr
					P_loc.z += 0.00085 * h_cr * smoothstep(0.015, 0.080, P_loc.z)
				}
				G_hi[r][j] = p + P_loc
				if is_dermal[r_near][c_near] {
					bl, ao := z1_head_dermal_weights(G_hi[r][j], p, false)
					C_v = z1_skin(C_v, bl, ao)
				}
				T_hi[r][j] = C_v
			}
		}

		// Smooth normals on 32x24 hemisphere (zero sagittal seam at j == 0 and j == 23!)
		for r in 0 ..< 32 {
			for j in 0 ..< 24 {
				dx := G_hi[r][min(j + 1, 23)] - G_hi[r][max(j - 1, 0)]
				dy := G_hi[min(r + 1, 31)][j] - G_hi[max(r - 1, 0)][j]
				v := vec3_cross(dx, dy) * s
				if j == 0 || j == 23 {
					v.x = 0
				}
				N_hi[r][j] = safe_norm(v, {0, 0, (j < 16) ? f32(1) : f32(-1)})
			}
		}
		if is_monk && monk_G_all != nil && monk_N_all != nil {
			hi_idx := (s < 0) ? 0 : 1
			monk_G_all[hi_idx] = G_hi
			monk_N_all[hi_idx] = N_hi
		}

		// Resample refined 32x24 positions & normals back onto original 18x12 knots for eval_head_surf wrinkles!
		R_knot := [18]int{0, 2, 6, 10, 14, 18, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31}
		C_knot := [12]int{0, 4, 7, 9, 11, 12, 14, 16, 18, 20, 22, 23}
		for orig_r in 0 ..< 18 {
			rr := R_knot[orig_r]
			for orig_j in 0 ..< 12 {
				jj := C_knot[orig_j]
				g[orig_r][orig_j] = G_hi[rr][jj]
				n[orig_r][orig_j] = N_hi[rr][jj]
			}
		}

		// Emit directly indexed smooth 32x24 organic hemisphere (omitting eye cutout r=21..<27, j=4..<14)
		base := u32(len(m.verts))
		for r in 0 ..< 32 {
			for j in 0 ..< 24 {
				append(&m.verts, Vertex3D{G_hi[r][j], N_hi[r][j], T_hi[r][j], {C_ref[j] / 11.0, R_ref[r] / 17.0}})
			}
		}
		for r in 0 ..< 31 {
			for j in 0 ..< 23 {
				if r >= 21 && r < 27 && j >= 4 && j < 14 {
					continue
				}
				i00 := base + u32(r * 24 + j)
				i01 := i00 + 1
				i10 := i00 + 24
				i11 := i10 + 1
				emit_indexed_tri_out(m, i00, i01, i11, 1e-16)
				emit_indexed_tri_out(m, i00, i11, i10, 1e-16)
			}
		}

		// PASS-5 CLEARLY OPEN SOULFUL ALMOND EYES + LOWER-EYELID TEAR-TROUGH FOLD + RADIAL CURVED LASHES!
		eye_dy2 := [13]f32{-0.010, -0.006, -0.0042, -0.0033, -0.0015, 0.0, 0.0018, 0.0032, 0.0040, 0.0052, 0.0068, 0.0078, 0.010}
		dy_open := [13]f32{-0.010, -0.0088, -0.0073, -0.0060, -0.0040, -0.0020, 0.0, 0.0025, 0.0050, 0.0072, 0.0082, 0.0091, 0.010}
		dz_open := [13]f32{ 0.001,  0.0018,  0.0035,  0.0020,  0.0031,  0.0039, 0.0042, 0.0040, 0.0033, 0.0020, 0.0043, 0.0001, 0.0004}

		is_hero_eye := is_scholar || is_merchant
		EK := is_hero_eye ? 48 : 32
		EI := is_hero_eye ? 96 : 64
		ew := EI + 1
		eg := make([]Vec3, (EK + 1) * ew, context.temp_allocator)
		en := make([]Vec3, (EK + 1) * ew, context.temp_allocator)
		ec := make([]Vec4, (EK + 1) * ew, context.temp_allocator)

		for i in 0 ..= EI {
			t := f32(i) / f32(EI)
			h := 2.0 * t - 1.0
			A := max(f32(0.0), 1.0 - h * h)
			E := 0.24 + 0.76 * A
			x := 0.1085 * (0.24 + 0.40 * t)
			Y := 0.006 + 0.0016 * h
			Z := 0.0925 + 0.0028 * t + 0.175 * fp[0] * t
			blend_a := min(f32(1.0), 0.22 + 4.0 * A)
			L_ap := E * (-0.0033 - 0.0027 * A)
			U_ap := E * ( 0.0052 + 0.0020 * A)

			for k in 0 ..= EK {
				kf := f32(k) * 48.0 / f32(EK)
				jj := min(int(kf * 0.25), 11)
				f_frac := (kf - 4.0 * f32(jj)) * 0.25
				d_v := dy_open[jj] + f_frac * (dy_open[jj + 1] - dy_open[jj])
				q_v := dz_open[jj] + f_frac * (dz_open[jj + 1] - dz_open[jj])
				old := eye_dy2[jj] + f_frac * (eye_dy2[jj + 1] - eye_dy2[jj])
				v := E * (old + (d_v - old) * A)
				orb_dz := -0.0030 * face_F(x, Y + v, 0.048, 0.006, 0.041, 0.025)

				P := p + Vec3{s * x, Y + v, Z + q_v * A + orb_dz}
				C := apex_skin(mix_rgb(face, socket, 0.38))
				is_skin_lid := true

				if kf >= 12.0 && kf <= 36.0 {
					w_ap := clamp((v - L_ap) / max(U_ap - L_ap, f32(1e-5)), f32(0.0), f32(1.0))
					P.z = p.z + Z + orb_dz + A * (0.0020 + 0.0024 * 4.0 * w_ap * (1.0 - w_ap))
					// Curved warm-ivory sclera dome shaded gently beneath the upper eyelid
					C = mix_rgb(Vec4{0.925, 0.853, 0.741, MAT_MATTE}, Vec4{0.665, 0.515, 0.412, MAT_MATTE}, 0.32 * w_ap * w_ap)
					X_ir := s * (x - 0.04774)
					V_ir := Y + v - 0.00645
					R2 := X_ir * X_ir + V_ir * V_ir
					if R2 <= 0.00003025 {
						C = {0.105, 0.055, 0.034, MAT_MATTE} // dark limbal ring (r = 5.50mm)
					}
					if R2 <= 0.00002401 {
						C = {0.295, 0.138, 0.068, MAT_MATTE} // rich warm chestnut-sepia iris (r = 4.90mm)
					}
					if R2 <= 0.00000729 {
						C = {0.039, 0.022, 0.018, MAT_MATTE} // crisp dark pupil (r = 2.70mm)
					}
					// Tiny warm specular catchlight glint bead integrated into cornea dome
					G_gl := (X_ir + 0.00155) * (X_ir + 0.00155) + (V_ir - 0.00185) * (V_ir - 0.00185)
					if G_gl < 0.00000121 {
						b_gl := 1.0 - G_gl / 0.00000121
						P.z += 0.00048 * b_gl * b_gl
						C = {1.000, 0.968, 0.875, MAT_MATTE}
					}
					is_skin_lid = false
				} else if kf >= 6.0 && kf <= 10.5 {
					C = apex_skin(mix_rgb(cheek, face, 0.64))
				} else if kf > 10.5 && kf < 12.0 {
					C = {0.485, 0.274, 0.186, MAT_MATTE} // lower lash margin
					is_skin_lid = false
				} else if kf > 36.0 && kf <= 38.5 {
					C = {0.105, 0.052, 0.033, MAT_MATTE} // fine curved dark upper lashes
					P.z += 0.00038 * A * max(f32(0.0), 1.0 - 0.35 * (kf - 36.0))
					is_skin_lid = false
				} else if kf > 38.5 && kf <= 42.5 {
					C = apex_skin(mix_rgb(face, cheek, 0.24)) // sculpted upper eyelid skin fold
				} else if kf > 42.5 && kf <= 45.5 {
					C = {0.389, 0.218, 0.149, MAT_MATTE} // incised upper orbital fold crease
					is_skin_lid = false
				}

				// Subtle lower-eyelid tear-trough fold & fullness (Agent 001)
				if kf < 10.5 {
					D_tt := A * face_B(kf - 5.0 - 1.2 * h, 3.8)
					P.z += 0.00045 * A * face_B(kf - 8.5, 2.0) - 0.00065 * D_tt
					C = mix_rgb(C, under_b, 0.22 * D_tt)
				}

				if is_skin_lid {
					bl, ao := z1_head_dermal_weights(P, p, false)
					C = z1_skin(C, bl, ao)
				}
				C = mix_rgb(socket, C, blend_a)
				C.w = MAT_MATTE
				if is_skin_lid {
					C = apex_skin(C)
				}
				eg[k * ew + i] = P
				ec[k * ew + i] = C
			}
		}

		for k in 0 ..= EK {
			for i in 0 ..= EI {
				dx := eg[k * ew + min(i + 1, EI)] - eg[k * ew + max(i - 1, 0)]
				dyv := eg[min(k + 1, EK) * ew + i] - eg[max(k - 1, 0) * ew + i]
				nv := safe_norm(vec3_cross(dx, dyv) * s, {0, 0, 1})
				if nv.z < 0 { nv = -nv }
				en[k * ew + i] = nv
			}
		}

		ebase := u32(len(m.verts))
		for k in 0 ..= EK {
			for i in 0 ..= EI {
				append(&m.verts, Vertex3D{eg[k * ew + i], en[k * ew + i], ec[k * ew + i], {f32(i) / f32(EI), f32(k) / f32(EK)}})
			}
		}
		for k in 0 ..< EK {
			for i in 0 ..< EI {
				a0 := ebase + u32(k * ew + i)
				a1 := a0 + 1
				b0 := a0 + u32(ew)
				b1 := b0 + 1
				emit_indexed_tri_out(m, a0, a1, b1, 1e-18)
				emit_indexed_tri_out(m, a0, b1, b0, 1e-18)
			}
		}

		// Stitch 4 perimeter chains seamlessly onto the 32x24 cutout border (rows 21/27, cols 4..=14)
		bot_out: [11]u32
		top_out: [11]u32
		for idx in 0 ..< 11 {
			bot_out[idx] = base + u32(21 * 24 + (4 + idx))
			top_out[idx] = base + u32(27 * 24 + (4 + idx))
		}
		bot_in := make([]u32, ew, context.temp_allocator)
		top_in := make([]u32, ew, context.temp_allocator)
		for i in 0 ..= EI {
			bot_in[i] = ebase + u32(0 * ew + i)
			top_in[i] = ebase + u32(EK * ew + i)
		}
		med_out: [7]u32
		lat_out: [7]u32
		for idx in 0 ..< 7 {
			med_out[idx] = base + u32((21 + idx) * 24 + 4)
			lat_out[idx] = base + u32((21 + idx) * 24 + 14)
		}
		med_in := make([]u32, EK + 1, context.temp_allocator)
		lat_in := make([]u32, EK + 1, context.temp_allocator)
		for k in 0 ..= EK {
			med_in[k] = ebase + u32(k * ew + 0)
			lat_in[k] = ebase + u32(k * ew + EI)
		}
		zip_chains(m, bot_out[:], bot_in)
		zip_chains(m, top_out[:], top_in)
		zip_chains(m, med_out[:], med_in)
		zip_chains(m, lat_out[:], lat_in)

		// Pass-5 radial curved upper eyelash fans (16 sculpted lashes per eye, 7 rings x 6 sectors + dedicated flat caps)
		{
			lash_col := Vec4{0.125, 0.068, 0.044, MAT_MATTE}
			lash_row := 3 * EK / 4 + 1
			for l in 0 ..< 16 {
				t_l := 0.12 + 0.76 * f32(l) / 15.0
				h_l := 2.0 * t_l - 1.0
				i_l := clamp(int(t_l * f32(EI) + 0.5), 0, EI)
				root_l := eg[lash_row * ew + i_l]
				L_l := 0.0032 + 0.0016 * (1.0 - h_l * h_l) + 0.00055 * t_l

				lbase := u32(len(m.verts))
				l_ctrs: [7]Vec3
				l_tans: [7]Vec3
				for k in 0 ..= 6 {
					q := f32(k) / 6.0
					ctr := root_l + Vec3{
						L_l * s * (0.34 * h_l + 0.12) * q,
						L_l * (0.48 * q + 0.32 * q * q),
						L_l * (0.88 * q - 0.17 * q * q),
					}
					dC := Vec3{
						L_l * s * (0.34 * h_l + 0.12),
						L_l * (0.48 + 0.64 * q),
						L_l * (0.88 - 0.34 * q),
					}
					dlen := math.sqrt(max(mesh_dot(dC, dC), f32(1e-12)))
					T_l := dC / dlen
					U_l := safe_norm(vec3_cross({0, 1, 0}, T_l), {1, 0, 0})
					V_l := vec3_cross(T_l, U_l)
					rad_l := 0.00019 * (1.0 - 0.88 * q)
					l_ctrs[k] = ctr
					l_tans[k] = T_l
					slope_l := 0.0001672 / dlen
					for j in 0 ..< 6 {
						ang := math.TAU * f32(j) / 6.0
						radial := U_l * math.cos(ang) + V_l * math.sin(ang)
						nrm := safe_norm(radial + T_l * slope_l, radial)
						append(&m.verts, Vertex3D{ctr + radial * rad_l, nrm, lash_col, {f32(j) / 6.0, q}})
					}
				}
				for k in 0 ..< 6 {
					r0 := lbase + u32(k * 6)
					r1 := lbase + u32((k + 1) * 6)
					for j in 0 ..< 6 {
						jn := (j + 1) % 6
						emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
						emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
					}
				}
				// Dedicated flat root & tip cap fans
				for end_k in 0 ..< 2 {
					ki := (end_k == 0) ? 0 : 6
					cn := (end_k == 0) ? -l_tans[0] : l_tans[6]
					ci := u32(len(m.verts))
					append(&m.verts, Vertex3D{l_ctrs[ki], cn, lash_col, {0.5, 0.5}})
					rim := u32(len(m.verts))
					rsrc := lbase + u32(ki * 6)
					for j in 0 ..< 6 {
						append(&m.verts, Vertex3D{m.verts[rsrc + u32(j)].pos, cn, lash_col, {0.5, 0.5}})
					}
					for j in 0 ..< 6 {
						jn := (j + 1) % 6
						if end_k == 0 {
							emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-22)
						} else {
							emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
						}
					}
				}
			}
		}

		// Closed watertight crown cap & jaw underside (23 intervals along j = 0..<23)
		for j in 0 ..< 23 {
			emit_tri_flat_out(m, G_hi[31][j], G_hi[31][j + 1], crown_tip, {0, 1, 0}, is_monk ? z1_skin(brow_c, 0.0, 0.0) : hair_col)
			emit_tri_flat_out(m, G_hi[0][j], G_hi[0][j + 1], jaw_bot, {0, -1, 0}, z1_skin(jaw, 0.0, 0.55))
		}

		// PASS-5 MULTI-CHAMBER ANATOMICAL OUTER EAR (64x96 pinna with cymba/cavum concha chambers,
		// helix crus septum, scapha fossa, helix, antihelix, superior crus, tragus & ear lobe)!
		{
			ear_c := p + Vec3{s * 0.109, -0.013, -0.012}
			ear_pt :: proc(ear_c: Vec3, s, x, y, z: f32) -> Vec3 {
				return ear_c + rot_y(Vec3{s * x, y, z}, s * 0.24)
			}
			gauss_e :: proc(q: f32) -> f32 { return math.exp(-q * q) }

			EL :: 64
			ES :: 96
			eg_p := make([][ES]Vec3, EL - 1)
			defer delete(eg_p)
			ec_p := make([][ES]Vec4, EL - 1)
			defer delete(ec_p)
			er_p := make([][ES]Vec3, EL - 1)
			defer delete(er_p)
			p_south := ear_pt(ear_c, s, 0.0, -0.034,  0.002)
			p_north := ear_pt(ear_c, s, 0.0,  0.034, -0.002)
			for i in 1 ..< EL {
				b := math.PI * (f32(i) / f32(EL) - 0.5)
				cb, sb := math.cos(b), math.sin(b)
				for j in 0 ..< ES {
					a := math.TAU * f32(j) / f32(ES)
					ca, sa := math.cos(a), math.sin(a)
					u := cb * sa
					v := sb
					w := max(f32(0.0), cb * ca)
					cym := gauss_e((u + 0.12) / 0.31) * gauss_e((v - 0.25) / 0.22)
					cav := gauss_e((u - 0.16) / 0.34) * gauss_e((v + 0.15) / 0.27)
					sep := gauss_e((u - 0.02) / 0.44) * gauss_e((v - 0.065) / 0.085)
					scapha := gauss_e((u + 0.39) / 0.13) * gauss_e((v - 0.13) / 0.39)
					lx := 0.012 * cb * ca - 0.0042 * w * w * gauss_e((u - 0.12) / 0.52) * gauss_e((v + 0.04) / 0.58)
					lx += w * w * (0.00145 * sep - 0.00120 * cym - 0.00105 * cav + 0.00085 * scapha)
					ly := 0.034 * v
					lz := 0.017 * u * (1.0 + 0.10 * v) - 0.002 * v
					P := ear_pt(ear_c, s, lx, ly, lz)
					eg_p[i - 1][j] = P
					er_p[i - 1][j] = safe_norm(rot_y(Vec3{s * cb * ca / 0.012, v / 0.034, u / 0.017}, s * 0.24), {s, 0, 0})
					bl, ao := z1_head_dermal_weights(P, p, false)
					concha_ao := 0.045 + 0.095 * w * gauss_e(u / 0.52) * gauss_e(v / 0.58)
					concha_ao += w * w * (0.048 * cym + 0.055 * cav - 0.018 * sep)
					ec_p[i - 1][j] = z1_skin(char_ao(cheek, concha_ao, 0.48), bl, ao)
				}
			}
			bl_e, ao_e := z1_head_dermal_weights(ear_c, p, false)
			pole_c := z1_skin(char_ao(cheek, 0.045, 0.48), bl_e, ao_e)
			si_e := u32(len(m.verts))
			append(&m.verts, Vertex3D{p_south, {0, -1, 0}, pole_c, {0.5, 0.0}})
			ni_e := u32(len(m.verts))
			append(&m.verts, Vertex3D{p_north, {0,  1, 0}, pole_c, {0.5, 1.0}})
			eb_p := u32(len(m.verts))
			for i in 0 ..< EL - 1 {
				for j in 0 ..< ES {
					jp := (j + ES - 1) % ES
					jn := (j + 1) % ES
					da := eg_p[i][jn] - eg_p[i][jp]
					prev_p := (i == 0) ? p_south : eg_p[i - 1][j]
					next_p := (i == EL - 2) ? p_north : eg_p[i + 1][j]
					db := next_p - prev_p
					nrm := safe_norm(vec3_cross(da, db), er_p[i][j])
					if mesh_dot(nrm, er_p[i][j]) < 0 { nrm = -nrm }
					append(&m.verts, Vertex3D{eg_p[i][j], nrm, ec_p[i][j], {f32(j) / f32(ES), f32(i + 1) / f32(EL)}})
				}
			}
			for j in 0 ..< ES {
				jn := (j + 1) % ES
				emit_indexed_tri_out(m, si_e, eb_p + u32(jn), eb_p + u32(j), 1e-22)
			}
			for i in 0 ..< EL - 2 {
				r0 := eb_p + u32(i * ES)
				r1 := eb_p + u32((i + 1) * ES)
				for j in 0 ..< ES {
					jn := (j + 1) % ES
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			last_ep := eb_p + u32((EL - 2) * ES)
			for j in 0 ..< ES {
				jn := (j + 1) % ES
				emit_indexed_tri_out(m, ni_e, last_ep + u32(j), last_ep + u32(jn), 1e-22)
			}

			// 2. Curved outer helix rim (40x12 capped sweep)
			hel_c := z1_skin(char_ao(brow_c, 0.012, 0.72), bl_e, ao_e)
			hpts: [41]Vec3
			hrad: [41]f32
			hcol: [41]Vec4
			for i in 0 ..= 40 {
				t := f32(i) / 40.0
				a := 0.18 + 4.48 * t
				hpts[i] = ear_pt(ear_c, s, 0.0055 + 0.0012 * math.sin(a), 0.031 * math.sin(a), 0.0153 * math.cos(a) - 0.002 * math.sin(a))
				hrad[i] = 0.0038 - 0.0011 * t + 0.00035 * math.sin(math.PI * t)
				hcol[i] = hel_c
			}
			add_clean_tube_polyline(m, hpts[:], hrad[:], hcol[:], 12, false, true, {s, 0, 0})

			// 3. Sculpted inner antihelix ridge (28x10 cubic Bezier sweep) + superior crus (16x8)
			ah_c := z1_skin(char_ao(cheek, 0.022, 0.56), bl_e, ao_e)
			ah_a := ear_pt(ear_c, s, 0.009, -0.019, -0.003)
			ah_b := ear_pt(ear_c, s, 0.012, -0.009, -0.012)
			ah_c0 := ear_pt(ear_c, s, 0.011,  0.009, -0.010)
			ah_d := ear_pt(ear_c, s, 0.009,  0.021,  0.001)
			ah_pts: [29]Vec3
			ah_rad: [29]f32
			ah_col: [29]Vec4
			for i in 0 ..= 28 {
				t := f32(i) / 28.0
				ah_pts[i] = cubic_bezier(ah_a, ah_b, ah_c0, ah_d, t)
				ah_rad[i] = 0.00145 + 0.00085 * math.sin(math.PI * t)
				ah_col[i] = ah_c
			}
			add_clean_tube_polyline(m, ah_pts[:], ah_rad[:], ah_col[:], 10, false, true, {s, 0, 0})

			sc_a := ear_pt(ear_c, s, 0.011, 0.005, -0.007)
			sc_b := ear_pt(ear_c, s, 0.011, 0.011, -0.009)
			sc_c := ear_pt(ear_c, s, 0.009, 0.017, -0.010)
			sc_d := ear_pt(ear_c, s, 0.007, 0.023, -0.008)
			sc_pts: [17]Vec3
			sc_rad: [17]f32
			sc_col: [17]Vec4
			for i in 0 ..= 16 {
				t := f32(i) / 16.0
				sc_pts[i] = cubic_bezier(sc_a, sc_b, sc_c, sc_d, t)
				sc_rad[i] = 0.0018 - 0.0007 * t
				sc_col[i] = ah_c
			}
			add_clean_tube_polyline(m, sc_pts[:], sc_rad[:], sc_col[:], 8, false, true, {s, 0, 0})

			// 4. Sculpted tragus & ear lobe
			add_sculpted_ellipsoid(m, ear_pt(ear_c, s, 0.010, -0.005, 0.010), {0.004, 0.0065, 0.0045}, s * 0.24, 12, 20, z1_skin(cheek, bl_e, ao_e))
			add_sculpted_ellipsoid(m, ear_pt(ear_c, s, 0.001, -0.029, 0.004), {0.009, 0.0105, 0.0105}, s * 0.22, 16, 24, z1_skin(char_ao(cheek, 0.025, 0.88), bl_e, ao_e))
		}

		// Sculpted expressive brows, temples, mustaches, Elder Lao Gu facial folds & lateral beard locks!
		if is_merchant {
			hi  := Vec4{0.82, 0.81, 0.77, MAT_MATTE}
			mid := Vec4{0.61, 0.60, 0.57, MAT_MATTE}
			lo  := Vec4{0.42, 0.41, 0.39, MAT_MATTE}

			// PASS-5 ELDER LAO GU WARM BITTERSWEET EXPRESSION (Agent 021):
			// 32x8 high-density crow's-feet & nasolabial smile folds, warm inner-elevated silver brows,
			// plus 128 individual curved silver eyebrow, mustache & beard filaments!
			eval_head_surf :: proc(g, n: ^[18][12]Vec3, col_f, row_f: f32) -> (Vec3, Vec3) {
				ci := clamp(int(math.floor(col_f)), 0, 10)
				rj := clamp(int(math.floor(row_f)), 0, 16)
				u := clamp(col_f - f32(ci), f32(0.0), f32(1.0))
				v := clamp(row_f - f32(rj), f32(0.0), f32(1.0))
				A, B, C, D := g[rj][ci], g[rj][ci + 1], g[rj + 1][ci], g[rj + 1][ci + 1]
				nA, nB, nC, nD := n[rj][ci], n[rj][ci + 1], n[rj + 1][ci], n[rj + 1][ci + 1]
				pos, nrm: Vec3
				if u >= v {
					pos = A * (1.0 - u) + B * (u - v) + D * v
					nrm = nA * (1.0 - u) + nB * (u - v) + nD * v
				} else {
					pos = A * (1.0 - v) + C * (v - u) + D * u
					nrm = nA * (1.0 - v) + nC * (v - u) + nD * u
				}
				return pos, safe_norm(nrm, {0, 0, 1})
			}

			fold_curves := [4][4]Vec2{
				{{5.04, 10.22}, {5.27, 10.48}, {5.61, 10.91}, {5.91, 11.43}}, // upper crow's-foot
				{{5.06, 10.04}, {5.36, 10.11}, {5.73, 10.06}, {6.08,  9.85}}, // middle crow's-foot
				{{5.04,  9.80}, {5.33,  9.57}, {5.62,  9.08}, {5.87,  8.46}}, // lower crow's-foot
				{{1.72,  6.42}, {2.46,  6.12}, {3.71,  5.48}, {3.78,  4.23}}, // warm nasolabial smile fold
			}
			f_heights := [9]f32{0.14, 0.21, 0.36, 0.29, 0.15, 0.32, 0.43, 0.24, 0.14} // mm
			f_shades  := [9]f32{0.0, 0.014, 0.029, -0.032, -0.086, -0.024, 0.038, 0.016, 0.0}
			for ci in 0 ..< 4 {
				is_smile := (ci == 3)
				h_mul: f32 = is_smile ? 1.35 : 1.0
				extra_lift: f32 = is_smile ? 0.0 : 0.00032
				base_rgb := is_smile ? Vec4{0.83, 0.57, 0.40, MAT_MATTE} : Vec4{0.82, 0.59, 0.43, MAT_MATTE}
				w_off := is_smile ? Vec2{0.116, 0.0} : Vec2{0.0, 0.158}
				c0, c1, c2, c3 := fold_curves[ci][0], fold_curves[ci][1], fold_curves[ci][2], fold_curves[ci][3]
				rg: [33][9]Vec3
				rn: [33][9]Vec3
				rc: [33][9]Vec4
				for i in 0 ..= 32 {
					t := f32(i) / 32.0
					s1 := 1.0 - t
					cr := c0 * (s1 * s1 * s1) + c1 * (3.0 * s1 * s1 * t) + c2 * (3.0 * s1 * t * t) + c3 * (t * t * t)
					E := 0.12 + 0.88 * math.sin(math.PI * t)
					for j in 0 ..< 9 {
						w := f32(j) / 4.0 - 1.0
						uv := cr + w_off * (w * E)
						fp_s, fn_s := eval_head_surf(&g, &n, uv.x, uv.y)
						ht := 0.00014 + 0.001 * (f_heights[j] - 0.14) * E * h_mul + extra_lift
						rg[i][j] = fp_s + fn_s * ht
						rn[i][j] = fn_s
						vc := scale_rgb(base_rgb, 1.0 + E * f_shades[j])
						vc.w = MAT_MATTE
						rc[i][j] = apex_skin(vc)
					}
				}
				rb := u32(len(m.verts))
				for i in 0 ..= 32 {
					for j in 0 ..< 9 {
						d_long := rg[min(i + 1, 32)][j] - rg[max(i - 1, 0)][j]
						d_wid  := rg[i][min(j + 1, 8)] - rg[i][max(j - 1, 0)]
						nv := safe_norm(vec3_cross(d_long, d_wid), rn[i][j])
						if mesh_dot(nv, rn[i][j]) < 0 {
							nv = -nv
						}
						append(&m.verts, Vertex3D{rg[i][j], nv, rc[i][j], {f32(j) / 8.0, f32(i) / 32.0}})
					}
				}
				for i in 0 ..< 32 {
					for j in 0 ..< 8 {
						a0 := rb + u32(i * 9 + j)
						a1 := a0 + 1
						b0 := a0 + 9
						b1 := b0 + 1
						emit_indexed_tri_out(m, a0, a1, b1, 1e-18)
						emit_indexed_tri_out(m, a0, b1, b0, 1e-18)
					}
				}
			}

			// Warm bittersweet elder inner-brow elevation tilt
			by0 := 0.0032 + 0.0006 * s
			by1 := 0.0018 + 0.0004 * s
			by2 := f32(-0.0012)
			by3 := f32(-0.0024)

			// 4 fine tapered silver brow hair locks per side (16x8 capped cubic tubes, tilted warmly)
			brow_cols := [4]Vec4{mid, silver, hi, silver}
			for k in 0 ..< 4 {
				hk := f32(k) - 1.5
				A := Vec3{0.019 + 0.002 * f32(k), 0.036 + by0 + 0.00165 * hk, 0.126}
				B := Vec3{0.035,                  0.050 + by1 + 0.0021  * hk, 0.130}
				C := Vec3{0.061,                  0.049 + by2 + 0.0018  * hk, 0.121}
				D := Vec3{0.078 + 0.001 * f32(k), 0.032 + by3 + 0.0013  * hk, 0.100}
				r0 := 0.00114 - 0.00007 * f32(k)
				bpts: [17]Vec3
				brad: [17]f32
				bcol: [17]Vec4
				for i in 0 ..= 16 {
					t := f32(i) / 16.0
					q := cubic_bezier(A, B, C, D, t)
					bpts[i] = p + Vec3{s * q.x, q.y, q.z}
					brad[i] = r0 * (1.0 - 0.84 * t) * (1.0 + 0.24 * math.sin(math.PI * t))
					bcol[i] = brow_cols[k]
				}
				add_clean_tube_polyline(m, bpts[:], brad[:], bcol[:], 8, false, true, {0, 0, 1})
			}

			// 10 fine individual silver eyebrow filaments per side (Agent 021)
			for k in 0 ..< 10 {
				hk := f32(k) - 4.5
				lk := f32(k % 3)
				A := Vec3{0.018 + 0.0007 * lk, 0.0392 + 0.00078 * hk + 0.0006 * s, 0.126 + 0.00035 * lk}
				B := Vec3{0.034,               0.0520 + 0.00091 * hk + 0.0004 * s, 0.130 + 0.00045 * lk}
				C := Vec3{0.060,               0.0470 + 0.00074 * hk,              0.122 + 0.00036 * lk}
				D := Vec3{0.077 + 0.0009 * lk, 0.0296 + 0.00057 * hk,              0.101 + 0.00041 * lk}
				s1_emit_curved_filament(m, p, s, A, B, C, D, 0.00061 - 0.000045 * lk, k, 20, 8, lo, mid, hi, true)
			}

			// 4 fine silver sideburn-to-beard transition locks per side (16x8 capped cubic tubes)
			for k in 0 ..< 4 {
				u := f32(k) / 3.0
				A := lerp_vec3({0.105,  0.019, 0.037}, {0.109,  0.014, 0.019}, u)
				B := lerp_vec3({0.110, -0.008, 0.052}, {0.113, -0.019, 0.034}, u)
				C := lerp_vec3({0.089, -0.053, 0.083}, {0.095, -0.059, 0.070}, u)
				D := lerp_vec3({0.060, -0.086, 0.102}, {0.040, -0.101, 0.098}, u)
				r0 := 0.00245 - 0.00035 * u
				base_sb := mix_rgb(lo, mid, u)
				spts: [17]Vec3
				srad: [17]f32
				scol: [17]Vec4
				for i in 0 ..= 16 {
					t := f32(i) / 16.0
					q := cubic_bezier(A, B, C, D, t)
					spts[i] = p + Vec3{s * q.x, q.y, q.z}
					srad[i] = r0 * (1.0 - 0.84 * t) * (1.0 + 0.24 * math.sin(math.PI * t))
					scol[i] = mix_rgb(base_sb, silver, 0.68 * t)
				}
				add_clean_tube_polyline(m, spts[:], srad[:], scol[:], 8, false, true, {0, 0, 1})
			}

			// Kindly arched multi-strand silver elder brows, temples, mustache & 8 lateral beard locks
			z1_strand_bundle(m, p, s, {0.018, 0.036 + by0, 0.122}, {0.036, 0.049 + by1, 0.126}, {0.061, 0.048 + by2, 0.117}, {0.079, 0.032 + by3, 0.099}, 0.0058, hi, true)
			z1_strand_bundle(m, p, s, {0.096, 0.058, 0.049}, {0.106, 0.046, 0.044}, {0.110, 0.018, 0.033}, {0.105, -0.009, 0.045}, 0.0048, mid, true)
			z1_strand_bundle(m, p, s, {0.103, 0.054, 0.021}, {0.113, 0.034, 0.016}, {0.112, 0.010, 0.013}, {0.109, -0.020, 0.022}, 0.0036, hi, true)

			must_cubics := [3][4]Vec3{
				{{0.003, -0.053, 0.111}, {0.021, -0.047, 0.128}, {0.047, -0.063, 0.119}, {0.064, -0.088, 0.102}},
				{{0.007, -0.057, 0.110}, {0.026, -0.058, 0.124}, {0.042, -0.077, 0.117}, {0.049, -0.097, 0.107}},
				{{0.011, -0.062, 0.106}, {0.025, -0.069, 0.118}, {0.035, -0.085, 0.114}, {0.036, -0.104, 0.109}},
			}
			must_rads := [3]f32{0.0080, 0.0064, 0.0045}
			must_cols := [3]Vec4{hi, mid, lo}
			for mi in 0 ..< 3 {
				mc := must_cubics[mi]
				z1_strand_bundle(m, p, s, mc[0], mc[1], mc[2], mc[3], must_rads[mi], must_cols[mi], true)
				// 6 fine silver mustache filaments per cubic (36 total)
				for kf in 0 ..< 6 {
					hf := f32(kf) - 2.5
					s1_emit_curved_filament(
						m, p, s,
						mc[0] + Vec3{0.0,           0.00091 * hf,           0.0028},
						mc[1] + Vec3{0.0,           0.00113 * hf,           0.0041},
						mc[2] + Vec3{0.00072 * hf,  0.00104 * hf,           0.0037},
						mc[3] + Vec3{0.00125 * hf,  0.00150 * hf + 0.0022,  0.0018},
						0.00079, mi * 6 + kf, 20, 8, lo, mid, hi, true,
					)
				}
			}

			for k in 1 ..= 4 {
				u := f32(k)
				bx := 0.008 * u
				bA := Vec3{bx,        -0.091,             0.100 - 0.002 * u}
				bB := Vec3{bx * 1.24, -0.114,             0.121 - 0.003 * u}
				bC := Vec3{bx * 0.93, -0.148 + 0.004 * u, 0.122 - 0.003 * u}
				bD := Vec3{bx * 0.72, -0.190 + 0.008 * u, 0.115 - 0.002 * u}
				z1_strand_bundle(m, p, s, bA, bB, bC, bD, 0.0068 - 0.0005 * u, mix_rgb(hi, lo, u * 0.18), true)
				// 8 fine silver lateral beard filaments per cubic (64 lateral total)
				for kf in 0 ..< 8 {
					hf := f32(kf) - 3.5
					s1_emit_curved_filament(
						m, p, s,
						bA + Vec3{0.00102 * hf, 0.0,               0.0026},
						bB + Vec3{0.00131 * hf, 0.0,               0.0044},
						bC + Vec3{0.00109 * hf, 0.0,               0.0048},
						bD + Vec3{0.00088 * hf, 0.00065 * abs(hf), 0.0016},
						0.00084, k * 8 + kf, 20, 8, lo, mid, hi, true,
					)
				}
			}
		} else {
			// Expressive multi-strand organic arched brows, mustaches & scholar sideburn locks!
			bc := is_monk ? Vec4{0.34, 0.23, 0.17, MAT_MATTE} : hair_col
			rise: f32 = is_rugged ? -0.0035 : (is_official ? 0.0015 : fp[1])
			z1_strand_bundle(
				m, p, s,
				{0.018, 0.036, 0.121},
				{0.035, 0.039 + rise, 0.127},
				{0.055, 0.041 + rise, 0.121},
				{0.074, 0.036 + rise, 0.106},
				fp[2], bc, false,
			)
			if is_scholar {
				z1_strand_bundle(m, p, s, {0.095, 0.057, 0.050}, {0.107, 0.039, 0.049}, {0.109, 0.012, 0.044}, {0.101, -0.025, 0.055}, 0.0046, ink, false)
				z1_strand_bundle(m, p, s, {0.103, 0.051, 0.032}, {0.111, 0.030, 0.029}, {0.111, 0.004, 0.032}, {0.104, -0.016, 0.043}, 0.0034, ink, false)
			}
			if fp[5] > 0.0 {
				z1_strand_bundle(
					m, p, s,
					{0.004,         -0.052,         0.112},
					{fp[3] * 0.42,  -0.050,         0.123},
					{fp[3] * 0.82,   fp[4] * 0.80,  0.114},
					{fp[3],          fp[4],         0.105},
					fp[5], hair_col, false,
				)
			}
		}
	}

	// Pass-5 Chan monk 6 discrete forehead ordination incense dots (jieba) in 2 rows!
	if is_monk && monk_G_all != nil && monk_N_all != nil {
		s1_emit_monk_jieba_dots(m, monk_G_all, monk_N_all, p, z1_skin(brow_c, 0.0, 0.0))
	}

	// Central sculpted multi-strand beard / scholar goatee
	if is_merchant {
		cA := Vec3{ 0.000, -0.092, 0.100}
		cB := Vec3{-0.002, -0.122, 0.121}
		cC := Vec3{ 0.003, -0.160, 0.120}
		cD := Vec3{ 0.001, -0.190, 0.115}
		z1_strand_bundle(m, p, 1.0, cA, cB, cC, cD, 0.0085, silver, true)
		hi_c  := Vec4{0.82, 0.81, 0.77, MAT_MATTE}
		mid_c := Vec4{0.61, 0.60, 0.57, MAT_MATTE}
		lo_c  := Vec4{0.42, 0.41, 0.39, MAT_MATTE}
		for kf in 0 ..< 8 {
			hf := f32(kf) - 3.5
			s1_emit_curved_filament(
				m, p, 1.0,
				cA + Vec3{0.00102 * hf, 0.0,               0.0026},
				cB + Vec3{0.00131 * hf, 0.0,               0.0044},
				cC + Vec3{0.00109 * hf, 0.0,               0.0048},
				cD + Vec3{0.00088 * hf, 0.00065 * abs(hf), 0.0016},
				0.00084, 70 + kf, 20, 8, lo_c, mid_c, hi_c, true,
			)
		}
	} else if fp[6] > 0.0 {
		z1_strand_bundle(
			m, p, 1.0,
			{0, -0.095, 0.099},
			{0, -0.095 - fp[6] * 0.34, 0.112},
			{0, -0.095 - fp[6] * 0.72, 0.113},
			{0, -0.095 - fp[6],        0.106},
			fp[7] * 0.56, hair_col, false,
		)
		for s in ([2]f32{-1.0, 1.0}) {
			z1_strand_bundle(
				m, p, s,
				{0.012, -0.096, 0.097},
				{0.013, -0.096 - fp[6] * 0.36, 0.108},
				{0.009, -0.096 - fp[6] * 0.70, 0.108},
				{0.006, -0.096 - fp[6] * 0.86, 0.104},
				fp[7] * 0.34, scale_rgb(hair_col, 1.15), false,
			)
		}
	}
}

// Smooth 3-strand braided Qing hair queue hanging cleanly down the back with cinnabar tie & loose tuft.
@(private="file")
add_braided_queue :: proc(m: ^Mesh_Data, top: Vec3, segs: int, hair: Vec4) {
	cinn := Vec4{0.66, 0.16, 0.10, MAT_MATTE}
	hi_h := scale_rgb(hair, 1.18)
	dk_h := scale_rgb(hair, 0.78)
	n_st := clamp(segs * 4, 16, 36)

	// Spine centerline gently curving down behind the shoulders
	spine: [37]Vec3
	for i in 0 ..= n_st {
		t := f32(i) / f32(n_st)
		fi := t * f32(segs)
		spine[i] = top + Vec3{0.004 * math.sin(fi * 1.8), -fi * 0.068, -0.011 * fi - 0.008 * math.sin(t * math.PI)}
	}

	// 3 intertwined tapered plait strands (upgraded to 12 radial sectors, Agent 024)
	for k in 0 ..< 3 {
		pts: [37]Vec3
		rads: [37]f32
		col := (k == 0) ? hair : ((k == 1) ? hi_h : dk_h)
		for i in 0 ..= n_st {
			t := f32(i) / f32(n_st)
			R := max(0.024 - t * 0.012, f32(0.010))
			b := math.TAU * (3.6 * t + f32(k) / 3.0)
			pts[i] = spine[i] + Vec3{R * 0.52 * math.cos(b), 0, R * 0.30 * math.sin(2.0 * b)}
			rads[i] = R * 0.48
		}
		add_tube_path(m, pts[:n_st + 1], rads[:n_st + 1], 12, col, true)
	}

	// Cinnabar tie wrap + trailing silk tassel tuft
	end_p := spine[n_st]
	add_cylinder_between(m, end_p - Vec3{0, 0.006, 0}, end_p - Vec3{0, 0.026, 0}, 0.0135, 0.0125, 12, cinn, true)
	add_cylinder_between(m, end_p - Vec3{0, 0.024, 0}, end_p - Vec3{0, 0.070, 0}, 0.0115, 0.0045, 10, hair, true)
}


// =========================================================================
// 4C. ORGANIC PLEATED SLEEVES, 5-PLANE HANDS & SPLIT ROBE HEMS
// =========================================================================
@(private="file")
add_organic_sleeve :: proc(
	m: ^Mesh_Data,
	shoulder, elbow, wrist: Vec3,
	r_sh, r_el, r_wr: f32,
	robe, cuff, skin: Vec4,
	patched_cuff := false,
	omit_hand := false,
	scholar_cuff := false,
	raglan_side := f32(0.0),
	raglan_h := f32(0.0),
	raglan_thread := Vec4{0, 0, 0, 0},
	seated_elbow := false,
) {
	leather := Vec4{0.29, 0.16, 0.095, MAT_MATTE}
	edge    := Vec4{0.46, 0.28, 0.15,  MAT_MATTE}
	crease  := scale_rgb(robe, 0.56)
	fold_hi := scale_rgb(robe, 1.14)
	brass   := Vec4{0.76, 0.54, 0.23, MAT_GLAZED}
	patch_c := Vec4{min(robe.x + 0.08, 0.48), min(robe.y + 0.08, 0.55), min(robe.z + 0.07, 0.62), MAT_MATTE}

	// Smooth 14-sector pleated upper sleeve with folded cloth elbow pleats & subtle underarm AO!
	upper_t := [8]f32{0.00, 0.22, 0.54, 0.78, 0.88, 0.96, 1.04, 1.18}
	upper_r := [8]f32{
		r_sh * 0.88, r_sh * 1.08, r_sh * 1.02, r_el * 1.12,
		r_el * 0.94, r_el * 1.10, r_el * 0.92, r_el * 1.08,
	}
	u_pts: [8]Vec3
	for i in 0 ..< 8 {
		t := upper_t[i]
		if t <= 1.0 {
			u_pts[i] = lerp_vec3(shoulder, elbow, t)
		} else {
			u_pts[i] = lerp_vec3(elbow, wrist, t - 1.0)
		}
	}
	u_pts[0] = shoulder + Vec3{0, r_sh * 0.44, 0}

	sleeve_start := len(m.verts)
	start_span := 0
	if raglan_side != 0.0 && raglan_h > 1e-4 {
		// Pass-4 seamless continuous clavicle-deltoid-bicep raglan loft replacing spans i=0,1 + 80->14 zipper onto i=2!
		th_c := (raglan_thread.x > 0 || raglan_thread.y > 0 || raglan_thread.z > 0) ? raglan_thread : scale_rgb(robe, 1.18)
		rag_ring: [80]u32
		rag_u, rag_v: Vec3
		z1_add_continuous_raglan_sleeve(m, shoulder, elbow, raglan_side, r_sh, raglan_h, robe, th_c, false, &rag_ring, &rag_u, &rag_v)
		// Build span i=2 end ring (u_pts[3], 14 sectors) in the exact same (rag_u, rag_v) frame & zipper 80->14
		M_SEC :: 14
		ring14: [M_SEC]u32
		dir2 := safe_norm(u_pts[3] - u_pts[2], {0, -1, 0})
		len2 := math.sqrt(max(mesh_dot(u_pts[3] - u_pts[2], u_pts[3] - u_pts[2]), f32(1e-8)))
		slope2 := (upper_r[2] - upper_r[3]) / len2
		for q in 0 ..< M_SEC {
			a := math.TAU * f32(q) / f32(M_SEC)
			rad_d := rag_u * math.cos(a) + rag_v * math.sin(a)
			nrm := safe_norm(rad_d + dir2 * slope2, rad_d)
			ring14[q] = u32(len(m.verts))
			append(&m.verts, Vertex3D{u_pts[3] + rad_d * upper_r[3], nrm, robe, {f32(q) / f32(M_SEC), 1.0}})
		}
		z1_zip_periodic_rings(m, rag_ring[:], ring14[:])
		if seated_elbow {
			// Pass-5 smooth seated elbow tension folds (4 spans x 8 intervals x 56 sectors, Agent 015)
			EL_R :: 32
			EL_S :: 56
			eg_el := make([][EL_S]Vec3, EL_R + 1, context.temp_allocator)
			ec_el := make([][EL_S]Vec4, EL_R + 1, context.temp_allocator)
			er_el := make([][EL_S]Vec3, EL_R + 1, context.temp_allocator)
			for step in 0 ..= EL_R {
				sp := min(step / 8, 3)
				kk := step - sp * 8
				i_u := 3 + sp
				f_u := f32(kk) / 8.0
				t_el := f32(step) / f32(EL_R)
				ctr := lerp_vec3(u_pts[i_u], u_pts[i_u + 1], f_u)
				rad_b := lerp_f32(upper_r[i_u], upper_r[i_u + 1], f_u)
				h_el := math.sin(math.PI * t_el)
				for j in 0 ..< EL_S {
					a := math.TAU * f32(j) / f32(EL_S)
					radial := rag_u * math.cos(a) + rag_v * math.sin(a)
					p_el := 19.0 * t_el + 3.0 * a + 0.8 * math.sin(a)
					wave := math.sin(p_el) + 0.32 * math.sin(2.0 * p_el + 0.5) + 0.17 * math.sin(3.0 * p_el - 0.2)
					dr := h_el * h_el * (0.00225 * math.sin(p_el) + 0.00072 * math.sin(2.0 * p_el + 0.5) + 0.00038 * math.sin(3.0 * p_el - 0.2))
					eg_el[step][j] = ctr + radial * (rad_b + dr)
					er_el[step][j] = radial
					vc := (wave < -0.25) ? mix_rgb(robe, crease, clamp(-0.42 * wave * h_el * h_el, f32(0.0), f32(0.55))) : mix_rgb(robe, fold_hi, clamp(0.32 * max(f32(0.0), wave) * h_el * h_el, f32(0.0), f32(0.45)))
					vc.w = robe.w
					ec_el[step][j] = vc
				}
			}
			// Emit interior rings 1..EL_R-1 (56 sectors), zip ring14 -> ring[1] and ring[EL_R-1] -> end ring14!
			eb_el := u32(len(m.verts))
			for step in 1 ..< EL_R {
				for j in 0 ..< EL_S {
					da := eg_el[step][(j + 1) % EL_S] - eg_el[step][(j + EL_S - 1) % EL_S]
					dt := eg_el[step + 1][j] - eg_el[step - 1][j]
					nv := safe_norm(vec3_cross(da, dt), er_el[step][j])
					if mesh_dot(nv, er_el[step][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{eg_el[step][j], nv, ec_el[step][j], {f32(j) / f32(EL_S), f32(step) / f32(EL_R)}})
				}
			}
			first_56: [EL_S]u32
			last_56:  [EL_S]u32
			for j in 0 ..< EL_S {
				first_56[j] = eb_el + u32(j)
				last_56[j]  = eb_el + u32((EL_R - 2) * EL_S + j)
			}
			z1_zip_periodic_rings(m, ring14[:], first_56[:])
			for step in 0 ..< EL_R - 2 {
				r0 := eb_el + u32(step * EL_S)
				r1 := eb_el + u32((step + 1) * EL_S)
				for j in 0 ..< EL_S {
					jn := (j + 1) % EL_S
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
				}
			}
			end14: [M_SEC]u32
			for q in 0 ..< M_SEC {
				a := math.TAU * f32(q) / f32(M_SEC)
				rad_d := rag_u * math.cos(a) + rag_v * math.sin(a)
				end14[q] = u32(len(m.verts))
				append(&m.verts, Vertex3D{u_pts[7] + rad_d * upper_r[7], rad_d, robe, {f32(q) / f32(M_SEC), 1.0}})
			}
			z1_zip_periodic_rings(m, last_56[:], end14[:])
			start_span = 7
		} else {
			start_span = 3
		}
	}
	for i in start_span ..< 7 {
		is_groove := (i == 3 || i == 5)
		is_pleat  := (i == 4 || i == 6)
		col := is_groove ? crease : (is_pleat ? fold_hi : robe)
		add_cylinder_between(m, u_pts[i], u_pts[i + 1], upper_r[i], upper_r[i + 1], 14, col, i == 0)
	}
	// Upgraded inner-armpit & crease ambient occlusion (Recipe 019)
	side_sh: f32 = (raglan_side != 0.0) ? raglan_side : ((shoulder.x < 0) ? f32(-1.0) : f32(1.0))
	for vi in sleeve_start ..< len(m.verts) {
		v := &m.verts[vi]
		q := v.pos - shoulder
		d := math.sqrt(max(mesh_dot(q, q), f32(0.0)))
		inner := 1.0 - smoothstep(-0.045, 0.055, side_sh * q.x)
		pit := (1.0 - smoothstep(0.055, 0.195, d)) * (1.0 - smoothstep(-0.040, 0.048, q.y))
		ao := pit * (0.105 + 0.092 * inner)
		v.color = char_ao(v.color, ao, 0.28 * v.normal.y - 0.72 * pit)
	}

	// Pass-4 Lao Gu right-elbow 28x24 contrasting mend patch + 40 individual diagonal whip-stitches (Agent 008)!
	if patched_cuff {
		elbow_patch_c := Vec4{0.137, 0.212, 0.318, MAT_MATTE}
		ax := u_pts[3] - u_pts[2]
		T := safe_norm(ax, {0, -1, 0})
		ref := (abs(T.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		U := safe_norm(vec3_cross(ref, T), {1, 0, 0})
		V := vec3_cross(T, U)
		a_center := math.atan2(V.x, U.x)
		sector_step := f32(math.TAU / 14.0)
		EX :: 28
		EY :: 24
		pg := make([]Vec3, (EY + 1) * (EX + 1), context.temp_allocator)
		pn := make([]Vec3, (EY + 1) * (EX + 1), context.temp_allocator)
		bg := make([]Vec3, (EY + 1) * (EX + 1), context.temp_allocator)
		for iy in 0 ..= EY {
			b := 2.0 * f32(iy) / f32(EY) - 1.0
			f_lon := clamp(0.52 + 0.42 * b, f32(0.05), f32(0.95))
			ctr := lerp_vec3(u_pts[2], u_pts[3], f_lon)
			rad := lerp_f32(upper_r[2], upper_r[3], f_lon)
			for ix in 0 ..= EX {
				a_p := 2.0 * f32(ix) / f32(EX) - 1.0
				ang := a_center + (0.98 * a_p + 0.06 * b) * sector_step
				sec_f := ang / sector_step
				s0 := math.floor(sec_f)
				frac := sec_f - s0
				ang0 := s0 * sector_step
				ang1 := (s0 + 1.0) * sector_step
				d0 := U * math.cos(ang0) + V * math.sin(ang0)
				d1 := U * math.cos(ang1) + V * math.sin(ang1)
				base_p := ctr + lerp_vec3(d0, d1, frac) * rad
				nrm := safe_norm(lerp_vec3(d0, d1, frac), U)
				lift := 0.00130 + 0.00030 * (1.0 - a_p * a_p) * (1.0 - b * b)
				idx := iy * (EX + 1) + ix
				bg[idx] = base_p
				pg[idx] = base_p + nrm * lift
				pn[idx] = nrm
			}
		}
		z1_emit_whip_stitched_patch(m, EX, EY, pg, pn, bg, elbow_patch_c)
	}

	// Forearm cuff & bracer / patched scholar copyist cuff
	f0 := lerp_vec3(elbow, wrist, 0.18)
	f1 := lerp_vec3(elbow, wrist, 0.32)
	f2 := lerp_vec3(elbow, wrist, 0.74)
	f3 := lerp_vec3(elbow, wrist, 0.86)
	b0 := lerp_vec3(elbow, wrist, 0.50)
	b1 := lerp_vec3(elbow, wrist, 0.58)

	if patched_cuff {
		// Lao Gu's copyist forearm: wrapped linen arm-guard + patched faded indigo cuff + cream inner hem
		add_cylinder_between(m, f0, f1, r_el * 1.06, r_el * 0.98, 14, robe, false)
		add_cylinder_between(m, f1, f2, r_el * 0.96, r_wr * 1.14, 14, {0.26, 0.30, 0.33, MAT_MATTE}, false)
		// Twin cloth binding wraps over forearm
		add_cylinder_between(m, b0, b1, r_el * 0.93, r_el * 0.90, 14, {0.58, 0.54, 0.44, MAT_MATTE}, false)
		// Turned patched indigo scholar cuff + cream inner linen hem
		add_cylinder_between(m, f2, f3, r_wr * 1.24, r_wr * 1.18, 14, patch_c, true)
		add_cylinder_between(m, f3, wrist, r_wr * 1.10, r_wr * 0.94, 14, cuff, true)
	} else {
		add_cylinder_between(m, f0, f1, r_el * 1.06, r_el * 1.08, 14, robe, false)
		add_cylinder_between(m, f1, lerp_vec3(elbow, wrist, 0.40), r_el * 1.10, r_el * 1.00, 14, cuff, true)
		add_cylinder_between(m, lerp_vec3(elbow, wrist, 0.40), f2, r_el * 0.98, r_wr * 1.10, 14, leather, false)
		add_cylinder_between(m, b0, b1, r_el * 1.00, r_el * 0.96, 14, brass, true)
		if !scholar_cuff {
			add_cylinder_between(m, f2, f3, r_wr * 1.16, r_wr * 1.12, 14, edge, true)
		}
		if scholar_cuff {
			// Pass-5 Xu Wenyuan 192x16 raised cloud-scroll jacquard brocade cuff band + 96-sector cream silk return (Agent 011)!
			D := safe_norm(wrist - elbow, {0, -1, 0})
			U := safe_norm(vec3_cross(D, {0, 0, 1}), {1, 0, 0})
			V := vec3_cross(D, U)
			slate_c := Vec4{0.176, 0.267, 0.382, MAT_MATTE}
			yarn_c  := Vec4{0.527, 0.637, 0.682, MAT_MATTE}
			BC_S :: 192
			BC_R :: 16
			bg_c := make([][BC_S]Vec3, BC_R + 1, context.temp_allocator)
			bq_c := make([][BC_S]Vec3, BC_R + 1, context.temp_allocator)
			bc_c := make([][BC_S]Vec4, BC_R + 1, context.temp_allocator)
			for j in 0 ..= BC_R {
				t := f32(j) / f32(BC_R)
				ctr := lerp_vec3(f2, f3, t)
				E_b := math.sin(math.PI * t)
				E_b *= E_b
				for i in 0 ..< BC_S {
					a := math.TAU * f32(i) / f32(BC_S)
					Q := U * math.cos(a) + V * math.sin(a)
					h_b := 8.0 * a + 1.15 * math.sin(math.TAU * t)
					C_b := math.cos(h_b) + 0.28 * math.cos(2.0 * h_b - math.TAU * t)
					r_b := r_wr * (1.16 - 0.04 * t) + 0.00054 * E_b * C_b + 0.00019 * math.cos(4.0 * math.PI * t)
					bg_c[j][i] = ctr + Q * r_b
					bq_c[j][i] = Q
					vc := mix_rgb(slate_c, yarn_c, 0.08 + 0.42 * E_b * max(f32(0.0), C_b))
					vc.w = MAT_MATTE
					bc_c[j][i] = vc
				}
			}
			bcb := u32(len(m.verts))
			for j in 0 ..= BC_R {
				for i in 0 ..< BC_S {
					da := bg_c[j][(i + 1) % BC_S] - bg_c[j][(i + BC_S - 1) % BC_S]
					dt := bg_c[min(j + 1, BC_R)][i] - bg_c[max(j - 1, 0)][i]
					nv := safe_norm(vec3_cross(da, dt), bq_c[j][i])
					if mesh_dot(nv, bq_c[j][i]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{bg_c[j][i], nv, bc_c[j][i], {f32(i) / f32(BC_S), f32(j) / f32(BC_R)}})
				}
			}
			for j in 0 ..< BC_R {
				r0 := bcb + u32(j * BC_S)
				r1 := bcb + u32((j + 1) * BC_S)
				for i in 0 ..< BC_S {
					inext := (i + 1) % BC_S
					emit_indexed_tri_out(m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-20)
					emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-20)
				}
			}

			// Crisp 96-sector fluted turned cream scholar silk cuff with recessed return
			r_scale := r_wr / 0.049
			c_prof := [6][2]f32{
				{0.860, 0.05194 * r_scale}, {0.890, 0.05145 * r_scale}, {0.965, 0.0468 * r_scale},
				{1.000, 0.04508 * r_scale}, {1.000, 0.0415  * r_scale}, {0.945, 0.0412 * r_scale},
			}
			cream := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
			c_lip := scale_rgb(cream, 1.045)
			c_ret := scale_rgb(cream, 0.79)
			CS :: 96
			cg: [6][CS]Vec3
			for ri in 0 ..< 6 {
				ctr := lerp_vec3(elbow, wrist, c_prof[ri][0])
				for i in 0 ..< CS {
					a := math.TAU * f32(i) / f32(CS)
					rad := c_prof[ri][1] - 0.00055 * (1.0 - math.cos(12.0 * a))
					cg[ri][i] = ctr + (U * math.cos(a) + V * math.sin(a)) * rad
				}
			}
			// Emit outer wall (0..3), crisp split lip (3..4), recessed inner return (4..5)
			for ri in 0 ..< 5 {
				is_lip := (ri == 3)
				is_in  := (ri == 4)
				col_s := is_lip ? c_lip : (is_in ? c_ret : cream)
				rb := u32(len(m.verts))
				for rr in 0 ..< 2 {
					row_i := ri + rr
					for i in 0 ..< CS {
						a := math.TAU * f32(i) / f32(CS)
						rad_v := U * math.cos(a) + V * math.sin(a)
						nrm := is_lip ? D : (is_in ? -rad_v : rad_v)
						if !is_lip {
							da := cg[row_i][(i + 1) % CS] - cg[row_i][(i + CS - 1) % CS]
							dl := cg[ri + 1][i] - cg[ri][i]
							cn := safe_norm(vec3_cross(da, dl), nrm)
							if mesh_dot(cn, nrm) < 0 { cn = -cn }
							nrm = cn
						}
						append(&m.verts, Vertex3D{cg[row_i][i], nrm, col_s, {f32(i) / f32(CS), f32(rr)}})
					}
				}
				for i in 0 ..< CS {
					inext := (i + 1) % CS
					emit_indexed_tri_out(m, rb + u32(i), rb + u32(inext), rb + u32(CS + inext), 1e-22)
					emit_indexed_tri_out(m, rb + u32(i), rb + u32(CS + inext), rb + u32(CS + i), 1e-22)
				}
			}
		} else {
			add_cylinder_between(m, f3, wrist, r_wr * 1.06, r_wr * 0.92, 14, cuff, true)
		}
	}

	if !omit_hand {
		// True 5-finger articulated standing hand (with biandan pole grip when patched_cuff == true)!
		dir := safe_norm(wrist - elbow, {0, -1, 0})
		inward_x: f32 = (wrist.x < shoulder.x) ? 1.0 : -1.0
		if r_wr == 0.049 {
			add_standing_hand(m, wrist, dir, {inward_x, 0, 0}, patched_cuff)
		} else {
			add_sculpted_5plane_hand(m, wrist, dir, {inward_x, 0, 0}, r_wr, skin)
		}
	}
}

// Semi-creased sculpted quad helper (blends smooth & flat normals by hardness, guarantees outward winding).
@(private="file")
add_sculpted_quad :: proc(m: ^Mesh_Data, p, smooth: [4]Vec3, col: Vec4, hardness: f32) {
	raw := vec3_cross(p[1] - p[0], p[2] - p[0]) + vec3_cross(p[2] - p[0], p[3] - p[0])
	if mesh_dot(raw, raw) < 1e-12 {
		return
	}
	face := vec3_norm(raw)
	outward := smooth[0] + smooth[1] + smooth[2] + smooth[3]
	flip := mesh_dot(face, outward) < 0
	if flip {
		face = -face
	}
	h := clamp(hardness, f32(0.0), f32(1.0))
	base := u32(len(m.verts))
	for i in 0 ..< 4 {
		n := safe_norm(smooth[i] * (1.0 - h) + face * h, face)
		append(&m.verts, Vertex3D{p[i], n, col, {0, 0}})
	}
	if flip {
		append(&m.indices, base, base + 2, base + 1, base, base + 3, base + 2)
	} else {
		append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
	}
}

// Smoothly pleated 48-sector ceremonial split coat panel with knee trough, gather, hem ripples,
// stitch-shaded trim hem & tucked contrast vent lining (Recipes 013 + 019)!
@(private="file")
add_split_robe_panel :: proc(
	m: ^Mesh_Data,
	face_sign: f32,
	scale_x: f32,
	robe, trim: Vec4,
	hem_y := f32(0.46),
) {
	COLS :: 48
	ROWS :: 8
	ys:   [ROWS + 1]f32
	rxs  := [ROWS + 1]f32{0.258, 0.253, 0.247, 0.240, 0.232, 0.223, 0.214, 0.204, 0.194}
	rzs  := [ROWS + 1]f32{0.232, 0.224, 0.215, 0.205, 0.195, 0.185, 0.175, 0.165, 0.156}
	span := [ROWS + 1]f32{0.94, 0.99, 1.05, 1.12, 1.19, 1.26, 1.33, 1.40, 1.48}
	for r in 0 ..= ROWS {
		t := f32(r) / f32(ROWS)
		ys[r] = lerp_f32(hem_y, 0.870, t)
	}

	stride :: COLS + 1
	grid: [(ROWS + 1) * (COLS + 1)]Vec3
	normals: [(ROWS + 1) * (COLS + 1)]Vec3
	for r in 0 ..= ROWS {
		t_v := f32(r) / f32(ROWS)
		w := t_v * (1.0 - t_v)
		q_h := 1.0 - t_v
		for c in 0 ..= COLS {
			u := 2.0 * f32(c) / f32(COLS) - 1.0
			ang := u * span[r]
			gather := 0.0036 * w * 4.0 * t_v * math.cos(8.0 * math.PI * u)
			knee := (t_v - 0.245 - 0.055 * u) / 0.145
			trough := 0.0032 * math.exp(-knee * knee) * (1.0 - u * u)
			env := q_h * q_h * q_h * (1.0 - u * u)
			phase := 9.0 * math.PI * u + 0.65 * t_v + 0.22 * face_sign
			pleat := 0.0078 * (1.0 - 0.78 * t_v) * (math.cos(3.0 * math.PI * u) + 0.30 * math.cos(5.0 * math.PI * u)) + gather - trough
			pleat += env * (0.00165 * math.sin(phase) - 0.00165)
			x := math.sin(ang) * (rxs[r] * scale_x + pleat)
			z := face_sign * math.cos(ang) * (rzs[r] + pleat)
			slit_lift := (1.0 - t_v) * (1.0 - t_v) * (u * u * u * u) * 0.048
			grid[r * stride + c] = {x, ys[r] + slit_lift + 0.0018 * env * (1.0 + math.cos(phase)), z}
		}
	}
	for r in 0 ..= ROWS {
		for c in 0 ..= COLS {
			k := r * stride + c
			dx := grid[r * stride + min(c + 1, COLS)] - grid[r * stride + max(c - 1, 0)]
			dy := grid[min(r + 1, ROWS) * stride + c] - grid[max(r - 1, 0) * stride + c]
			n := safe_norm(vec3_cross(dx, dy), {0, 0, face_sign})
			p := grid[k]
			if mesh_dot(n, {p.x, 0, p.z}) < 0 {
				n = -n
			}
			normals[k] = n
		}
	}
	// Pass-4 2x2 smooth motion-fold subdivision on interior rows (r = 1..ROWS -> 96x14 cells, Agent 018)
	// Preserves exact perimeter positions along trim (r=1), waist (r=ROWS), and vents (c=0, COLS)!
	{
		SC :: COLS * 2
		SR :: (ROWS - 1) * 2
		sw := SC + 1
		sg := make([]Vec3, (SR + 1) * sw, context.temp_allocator)
		sn := make([]Vec3, (SR + 1) * sw, context.temp_allocator)
		sc_col := make([]Vec4, (SR + 1) * sw, context.temp_allocator)
		for sr in 0 ..= SR {
			rf := 1.0 + f32(sr) * 0.5
			r0 := min(int(rf), ROWS - 1)
			fr := rf - f32(r0)
			V_n := f32(sr) / f32(SR)
			h_m := 1.0 - V_n
			t_v := rf / f32(ROWS)
			H_s := math.sin(math.PI * V_n)
			for sc in 0 ..= SC {
				cf := f32(sc) * 0.5
				c0 := min(int(cf), COLS - 1)
				fc := cf - f32(c0)
				U_n := f32(sc) / f32(SC)
				u := 2.0 * U_n - 1.0

				p0 := lerp_vec3(grid[r0 * stride + c0], grid[r0 * stride + c0 + 1], fc)
				p1 := lerp_vec3(grid[(r0 + 1) * stride + c0], grid[(r0 + 1) * stride + c0 + 1], fc)
				P := lerp_vec3(p0, p1, fr)

				E_s := math.sin(math.PI * U_n)
				A_m := E_s * E_s * H_s * H_s
				ph_m := math.TAU * (11.0 * U_n + 0.065 * h_m + 0.035 * face_sign)
				d_m := A_m * (0.0022 + 0.0031 * h_m) * (0.72 * math.sin(ph_m) + 0.28 * math.sin(2.0 * ph_m + 0.42) - 1.0)
				R_dir := safe_norm({P.x, 0, P.z}, {0, 0, face_sign})
				P.x += R_dir.x * d_m
				P.z += R_dir.z * d_m
				sg[sr * sw + sc] = P

				shade := (0.975 + 0.028 * math.cos(3.0 * math.PI * u)) * (1.0 + 0.085 * d_m / 0.0106)
				h_k := (t_v - 0.245 - 0.055 * u) / 0.145
				valley := math.exp(-h_k * h_k) * (1.0 - u * u)
				ao := 0.105 * valley + 0.060 * smoothstep(0.78, 1.0, t_v)
				vc := char_ao(scale_rgb(robe, shade), ao, -0.48 * valley)
				vc.w = robe.w
				sc_col[sr * sw + sc] = vc
			}
		}
		for sr in 0 ..= SR {
			for sc in 0 ..= SC {
				dx := sg[sr * sw + min(sc + 1, SC)] - sg[sr * sw + max(sc - 1, 0)]
				dy := sg[min(sr + 1, SR) * sw + sc] - sg[max(sr - 1, 0) * sw + sc]
				P := sg[sr * sw + sc]
				out_r := safe_norm({P.x, 0, P.z}, {0, 0, face_sign})
				nv := safe_norm(vec3_cross(dx, dy), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				sn[sr * sw + sc] = nv
			}
		}
		base := u32(len(m.verts))
		for sr in 0 ..= SR {
			for sc in 0 ..= SC {
				idx := sr * sw + sc
				vc := char_ao(sc_col[idx], 0.0, 0.25 * sn[idx].y)
				vc.w = robe.w
				append(&m.verts, Vertex3D{sg[idx], sn[idx], vc, {f32(sc) / f32(SC), (1.0 + f32(sr) * 0.5) / f32(ROWS)}})
			}
		}
		for sr in 0 ..< SR {
			for sc in 0 ..< SC {
				a := base + u32(sr * sw + sc)
				b := a + 1
				d := a + u32(sw)
				e := d + 1
				emit_indexed_tri_out(m, a, b, e, 1e-18)
				emit_indexed_tri_out(m, a, e, d, 1e-18)
			}
		}
	}
	// Crisp stitch-shaded hem row (r = 0) with cosine tonal texture (Recipe 013)
	for c in 0 ..< COLS {
		a := c
		b := c + 1
		d := stride + c
		e := d + 1
		vc := scale_rgb(trim, 0.95 + 0.045 * math.cos(math.PI * f32(c)))
		vc.w = trim.w
		add_sculpted_quad(
			m,
			{grid[a], grid[b], grid[e], grid[d]},
			{normals[a], normals[b], normals[e], normals[d]},
			vc,
			0.24,
		)
	}
	// Pass-4 overlapping 8x16 side-vent returns & subtle shaded trouser reveal (Agent 018)
	{
		y_min := hem_y + 0.052
		y_max := f32(0.830)
		if y_max > y_min + 0.02 {
			trou_c := Vec4{0.11, 0.145, 0.185, MAT_MATTE}
			for side_idx in 0 ..< 2 {
				edge_c := (side_idx == 0) ? 0 : COLS
				s_x: f32 = (grid[ROWS * stride + edge_c].x < 0) ? -1.0 : 1.0
				ret_g: [17][9]Vec3
				for iv in 0 ..= 16 {
					t := f32(iv) / 16.0
					y := lerp_f32(y_min, y_max, t)
					rf := clamp((y - hem_y) / max(0.870 - hem_y, f32(0.05)) * f32(ROWS), f32(0.0), f32(ROWS - 1) + 0.999)
					r0 := min(int(rf), ROWS - 1)
					fr := rf - f32(r0)
					edge_p := lerp_vec3(grid[r0 * stride + edge_c], grid[(r0 + 1) * stride + edge_c], fr)
					X_abs := abs(edge_p.x)
					gap := 0.026 * (1.0 - t) * (1.0 - t) - 0.009 * t
					z_t := (face_sign > 0) ? gap : -gap
					x_in := s_x * (X_abs - ((face_sign > 0) ? f32(0.004) : f32(0.012)))
					for iu in 0 ..= 8 {
						q := f32(iu) / 8.0
						P := lerp_vec3(edge_p, {x_in, y, z_t}, q)
						P.x -= s_x * 0.0025 * math.sin(math.PI * q)
						ret_g[iv][iu] = P
					}
				}
				rb := u32(len(m.verts))
				for iv in 0 ..= 16 {
					for iu in 0 ..= 8 {
						du := ret_g[iv][min(iu + 1, 8)] - ret_g[iv][max(iu - 1, 0)]
						dv := ret_g[min(iv + 1, 16)][iu] - ret_g[max(iv - 1, 0)][iu]
						nv := safe_norm(vec3_cross(du, dv), {s_x, 0, 0})
						if nv.x * s_x < 0 { nv = -nv }
						vc := (iu == 8) ? trim : robe
						append(&m.verts, Vertex3D{ret_g[iv][iu], nv, vc, {f32(iu) / 8.0, f32(iv) / 16.0}})
					}
				}
				for iv in 0 ..< 16 {
					for iu in 0 ..< 8 {
						a := rb + u32(iv * 9 + iu)
						b := a + 1
						c := a + 10
						d := a + 9
						emit_indexed_tri_out(m, a, b, c, 1e-18)
						emit_indexed_tri_out(m, a, c, d, 1e-18)
					}
				}
				if face_sign > 0 {
					// Shaded trouser reveal panel tucked behind open side vents (emitted once per side)
					tr_g: [17][9]Vec3
					for iv in 0 ..= 16 {
						t := f32(iv) / 16.0
						y := lerp_f32(y_min, y_max, t)
						rf := clamp((y - hem_y) / max(0.870 - hem_y, f32(0.05)) * f32(ROWS), f32(0.0), f32(ROWS - 1) + 0.999)
						r0 := min(int(rf), ROWS - 1)
						fr := rf - f32(r0)
						X_abs := abs(lerp_vec3(grid[r0 * stride + edge_c], grid[(r0 + 1) * stride + edge_c], fr).x)
						for iu in 0 ..= 8 {
							a := 2.0 * f32(iu) / 8.0 - 1.0
							tr_g[iv][iu] = {s_x * (X_abs - 0.022 - 0.009 * a * a), y, 0.044 * a}
						}
					}
					tb := u32(len(m.verts))
					for iv in 0 ..= 16 {
						t := f32(iv) / 16.0
						for iu in 0 ..= 8 {
							a := 2.0 * f32(iu) / 8.0 - 1.0
							du := tr_g[iv][min(iu + 1, 8)] - tr_g[iv][max(iu - 1, 0)]
							dv := tr_g[min(iv + 1, 16)][iu] - tr_g[max(iv - 1, 0)][iu]
							nv := safe_norm(vec3_cross(du, dv), {s_x, 0, 0})
							if nv.x * s_x < 0 { nv = -nv }
							vc := scale_rgb(trou_c, 0.84 + 0.10 * t + 0.06 * math.cos(3.0 * math.PI * a))
							vc.w = MAT_MATTE
							append(&m.verts, Vertex3D{tr_g[iv][iu], nv, vc, {f32(iu) / 8.0, t}})
						}
					}
					for iv in 0 ..< 16 {
						for iu in 0 ..< 8 {
							a := tb + u32(iv * 9 + iu)
							b := a + 1
							c := a + 10
							d := a + 9
							emit_indexed_tri_out(m, a, b, c, 1e-18)
							emit_indexed_tri_out(m, a, c, d, 1e-18)
						}
					}
				}
			}
		}
	}
	// Tucked warm-ivory contrast vent lining along side vents c = 0, COLS over r = 0..3 (Recipe 013)
	lining_col := mix_rgb(robe, Vec4{0.89, 0.83, 0.68, MAT_MATTE}, 0.38)
	lining_col.w = MAT_MATTE
	for edge_c in ([2]int{0, COLS}) {
		adj_c := (edge_c == 0) ? 1 : (COLS - 1)
		lg: [4][4]Vec3
		lo: [4]Vec3
		for r in 0 ..= 3 {
			E := grid[r * stride + edge_c]
			A := grid[r * stride + adj_c]
			O := normals[r * stride + edge_c]
			lo[r] = O
			I := safe_norm(A - E, {0, 0, face_sign})
			d_f := f32(r) / 3.0
			wid := 0.0035 + 0.0055 * (1.0 - d_f)
			for l in 0 ..= 3 {
				t_l := f32(l) / 3.0
				lg[r][l] = E + I * (wid * t_l) - O * (0.0018 * math.sin(0.5 * math.PI * t_l))
			}
		}
		lb := u32(len(m.verts))
		for r in 0 ..= 3 {
			target := -lo[r]
			for l in 0 ..= 3 {
				du := lg[r][min(l + 1, 3)] - lg[r][max(l - 1, 0)]
				dv := lg[min(r + 1, 3)][l] - lg[max(r - 1, 0)][l]
				nv := safe_norm(vec3_cross(du, dv), target)
				if mesh_dot(nv, target) < 0 {
					nv = -nv
				}
				append(&m.verts, Vertex3D{lg[r][l], nv, lining_col, {f32(l) / 3.0, f32(r) / 3.0}})
			}
		}
		for r in 0 ..< 3 {
			for l in 0 ..< 3 {
				a := lb + u32(r * 4 + l)
				b := a + 1
				c := a + 5
				d := a + 4
				emit_indexed_tri_out(m, a, b, c, 1e-18)
				emit_indexed_tri_out(m, a, c, d, 1e-18)
			}
		}
	}
}

// Smoothly pleated split-hem traveler coat tails (Pass-4: Lao Gu 96x10 deep gravity pleats +
// contrasting left-knee 32x28 mend patch with 40 individual whip-stitches + 96 loose frayed hem fibers;
// travelers 64x18 smooth motion-fold subdivision + overlapping side vent lining, Agents 008 + 018)!
// Terminates cleanly at mid-thigh (y = 0.54) so bangtui puttees & Qing cloth boots read crisply!
@(private="file")
add_heroic_split_tails :: proc(m: ^Mesh_Data, sx: f32, robe, vest, trim: Vec4, merchant_detail := false) {
	flax := Vec4{0.79, 0.687, 0.478, MAT_MATTE}
	knee_patch_c := Vec4{0.218, 0.302, 0.397, MAT_MATTE}

	// Pleated front twin coat tails + flared rear riding tails (4 curved smooth-indexed drape panels)
	for s in ([2]f32{-1.0, 1.0}) {
		for f_dir in ([2]f32{1.0, -1.0}) {
			col_p := (f_dir > 0) ? robe : vest
			y_bot := (f_dir > 0) ? f32(0.556) : f32(0.518)
			NU := (merchant_detail && f_dir < 0) ? 128 : (merchant_detail ? 96 : 32)
			NV := (merchant_detail && f_dir < 0) ? 20 : 10
			pw := NU + 1
			g := make([]Vec3, (NV + 1) * pw, context.temp_allocator)
			ns := make([]Vec3, (NV + 1) * pw, context.temp_allocator)
			for j in 0 ..= NV {
				v := f32(j) / f32(NV)
				y := lerp_f32(0.858, y_bot, v)
				rx := sx * (0.194 + 0.032 * v)
				rz := 0.152 + 0.042 * v
				for i in 0 ..= NU {
					u := f32(i) / f32(NU)
					a := lerp_f32(0.08 + 0.05 * v, 1.24 - 0.14 * v * v, u)
					k := (v - 0.77 - 0.06 * u) / 0.105
					pleat := math.sin(math.PI * u) * (0.0075 * v * math.sin(3.0 * math.PI * u) + 0.0032 * 4.0 * v * (1.0 - v) * math.sin(7.0 * math.PI * u) - 0.0028 * math.exp(-k * k))
					env := v * v * v * math.sin(math.PI * u)
					phase := 11.0 * math.PI * u + 0.72 * v + 0.24 * s * f_dir
					pleat += 0.00145 * env * (math.sin(phase) - 1.0)
					y_local := y + 0.0016 * env * (1.0 + math.cos(phase))
					if merchant_detail {
						h_m := math.sin(math.PI * u)
						q_m := 12.0 * math.PI * u + 0.34 * v + 0.16 * s * f_dir
						pleat += h_m * h_m * v * (0.0082 * math.sin(q_m) + 0.0021 * math.sin(2.0 * q_m + 0.38) - 0.0030)
						if f_dir < 0 {
							// Pass-5 billowing rear scholar robe pleats for hero 3rd-person back view (Agent 004)
							w_b := v * v * (3.0 - 2.0 * v)
							p_b := 12.0 * math.PI * u + 0.65 * v + 0.23 * s
							pleat += h_m * h_m * w_b * (0.0095 + 0.008 * math.cos(p_b) + 0.0024 * math.cos(2.0 * p_b))
							pleat += 0.010 * h_m * h_m * math.sin(math.PI * v)
							y_local += 0.0035 * h_m * v * v * math.cos(p_b)
						}
					}
					g[j * pw + i] = {s * (rx + pleat) * math.sin(a), y_local, f_dir * (rz + pleat) * math.cos(a)}
				}
			}
			for j in 0 ..= NV {
				for i in 0 ..= NU {
					du := g[j * pw + min(i + 1, NU)] - g[j * pw + max(i - 1, 0)]
					dv := g[min(j + 1, NV) * pw + i] - g[max(j - 1, 0) * pw + i]
					P := g[j * pw + i]
					out_r := safe_norm({P.x, 0, P.z}, {0, 0, f_dir})
					n := safe_norm(vec3_cross(du, dv) * (-s * f_dir), out_r)
					if mesh_dot(n, out_r) < 0 {
						n = -n
					}
					ns[j * pw + i] = n
				}
			}
			// Smooth indexed main body (j = 0..NV-1): direct 96x9 for Lao Gu, 2x2 motion-fold 64x18 for travelers!
			if merchant_detail {
				base := u32(len(m.verts))
				for j in 0 ..< NV {
					v := f32(j) / f32(NV)
					for i in 0 ..= NU {
						u := f32(i) / f32(NU)
						q_m := 12.0 * math.PI * u + 0.34 * v + 0.16 * s * f_dir
						sh := (0.97 + 0.035 * math.sin(3.0 * math.PI * u)) * (0.96 + 0.055 * math.sin(q_m))
						vc := char_ao(scale_rgb(col_p, sh), (j == 0) ? f32(0.07) : f32(0.0), 0.25 * ns[j * pw + i].y)
						vc.w = col_p.w
						append(&m.verts, Vertex3D{g[j * pw + i], ns[j * pw + i], vc, {u, v}})
					}
				}
				st := u32(pw)
				for j in 0 ..< NV - 1 {
					for i in 0 ..< NU {
						a := base + u32(j) * st + u32(i)
						b := a + 1
						c := a + st + 1
						d := a + st
						emit_indexed_tri_out(m, a, b, c, 1e-18)
						emit_indexed_tri_out(m, a, c, d, 1e-18)
					}
				}
			} else {
				SU :: 64
				SV := (NV - 1) * 2
				sw := SU + 1
				sg := make([]Vec3, (SV + 1) * sw, context.temp_allocator)
				sn := make([]Vec3, (SV + 1) * sw, context.temp_allocator)
				sc_c := make([]Vec4, (SV + 1) * sw, context.temp_allocator)
				for sv in 0 ..= SV {
					jf := f32(sv) * 0.5
					j0 := min(int(jf), NV - 2)
					fj := jf - f32(j0)
					V_n := f32(sv) / f32(SV)
					H_s := math.sin(math.PI * V_n)
					for su in 0 ..= SU {
						if_v := f32(su) * 0.5
						i0 := min(int(if_v), NU - 1)
						fi := if_v - f32(i0)
						U_n := f32(su) / f32(SU)
						p0 := lerp_vec3(g[j0 * pw + i0], g[j0 * pw + i0 + 1], fi)
						p1 := lerp_vec3(g[(j0 + 1) * pw + i0], g[(j0 + 1) * pw + i0 + 1], fi)
						P := lerp_vec3(p0, p1, fj)
						E_s := math.sin(math.PI * U_n)
						A_m := E_s * E_s * H_s * H_s
						ph_m := math.TAU * (5.0 * U_n + 0.065 * V_n + 0.035 * f_dir)
						d_m := A_m * (0.0022 + 0.0031 * V_n) * (0.72 * math.sin(ph_m) + 0.28 * math.sin(2.0 * ph_m + 0.42) - 1.0)
						R_dir := safe_norm({P.x, 0, P.z}, {0, 0, f_dir})
						P.x += R_dir.x * d_m
						P.z += R_dir.z * d_m
						sg[sv * sw + su] = P
						sh := (0.97 + 0.035 * math.sin(3.0 * math.PI * U_n)) * (1.0 + 0.085 * d_m / 0.0106)
						vc := char_ao(scale_rgb(col_p, sh), (sv == 0) ? f32(0.07) : f32(0.0), 0.0)
						vc.w = col_p.w
						sc_c[sv * sw + su] = vc
					}
				}
				for sv in 0 ..= SV {
					for su in 0 ..= SU {
						du := sg[sv * sw + min(su + 1, SU)] - sg[sv * sw + max(su - 1, 0)]
						dv := sg[min(sv + 1, SV) * sw + su] - sg[max(sv - 1, 0) * sw + su]
						P := sg[sv * sw + su]
						out_r := safe_norm({P.x, 0, P.z}, {0, 0, f_dir})
						nv := safe_norm(vec3_cross(du, dv) * (-s * f_dir), out_r)
						if mesh_dot(nv, out_r) < 0 { nv = -nv }
						sn[sv * sw + su] = nv
					}
				}
				base := u32(len(m.verts))
				for sv in 0 ..= SV {
					for su in 0 ..= SU {
						idx := sv * sw + su
						vc := char_ao(sc_c[idx], 0.0, 0.25 * sn[idx].y)
						vc.w = col_p.w
						append(&m.verts, Vertex3D{sg[idx], sn[idx], vc, {f32(su) / f32(SU), f32(sv) / f32(SV)}})
					}
				}
				for sv in 0 ..< SV {
					for su in 0 ..< SU {
						a := base + u32(sv * sw + su)
						b := a + 1
						c := a + u32(sw) + 1
						d := a + u32(sw)
						emit_indexed_tri_out(m, a, b, c, 1e-18)
						emit_indexed_tri_out(m, a, c, d, 1e-18)
					}
				}
			}
			// Crisp stitch-shaded bottom trim hem (j = NV-1..NV)
			for i in 0 ..< NU {
				vc := scale_rgb(trim, 0.95 + 0.045 * math.cos(math.PI * f32(i)))
				vc.w = trim.w
				add_sculpted_quad(
					m,
					{g[(NV - 1) * pw + i], g[(NV - 1) * pw + i + 1], g[NV * pw + i + 1], g[NV * pw + i]},
					{ns[(NV - 1) * pw + i], ns[(NV - 1) * pw + i + 1], ns[NV * pw + i + 1], ns[NV * pw + i]},
					vc,
					0.22,
				)
			}
			// Tucked warm-ivory contrast vent lining along outer side vent i = NU, j = NV-3..NV (Recipe 013)
			lining_col := mix_rgb(col_p, Vec4{0.89, 0.83, 0.68, MAT_MATTE}, 0.38)
			lining_col.w = MAT_MATTE
			lg: [4][4]Vec3
			lo: [4]Vec3
			for r in 0 ..= 3 {
				jj := NV - r
				E := g[jj * pw + NU]
				A := g[jj * pw + NU - 1]
				O := ns[jj * pw + NU]
				lo[r] = O
				I := safe_norm(A - E, {0, 0, f_dir})
				d_f := f32(r) / 3.0
				wid := 0.0035 + 0.0055 * (1.0 - d_f)
				for l in 0 ..= 3 {
					t_l := f32(l) / 3.0
					lg[r][l] = E + I * (wid * t_l) - O * (0.0018 * math.sin(0.5 * math.PI * t_l))
				}
			}
			lb := u32(len(m.verts))
			for r in 0 ..= 3 {
				target := -lo[r]
				for l in 0 ..= 3 {
					du := lg[r][min(l + 1, 3)] - lg[r][max(l - 1, 0)]
					dv := lg[min(r + 1, 3)][l] - lg[max(r - 1, 0)][l]
					nv := safe_norm(vec3_cross(du, dv), target)
					if mesh_dot(nv, target) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{lg[r][l], nv, lining_col, {f32(l) / 3.0, f32(r) / 3.0}})
				}
			}
			for r in 0 ..< 3 {
				for l in 0 ..< 3 {
					a := lb + u32(r * 4 + l)
					b := a + 1
					c := a + 5
					d := a + 4
					emit_indexed_tri_out(m, a, b, c, 1e-18)
					emit_indexed_tri_out(m, a, c, d, 1e-18)
				}
			}

			// Pass-4 Lao Gu honest-poverty details: stitched hem trim, 24 frayed hem warp fibers/panel (96 total!),
			// and contrasting left-knee 32x28 mend patch with 40 individual diagonal whip-stitches (Agent 008)!
			if merchant_detail {
				sample_panel :: proc(g, ns: []Vec3, nu, nv: int, xf, yf: f32) -> (Vec3, Vec3) {
					pw := nu + 1
					ix := clamp(int(math.floor(xf)), 0, nu - 1)
					iy := clamp(int(math.floor(yf)), 0, nv - 1)
					ux := clamp(xf - f32(ix), f32(0.0), f32(1.0))
					uy := clamp(yf - f32(iy), f32(0.0), f32(1.0))
					A := g[iy * pw + ix];       B := g[iy * pw + ix + 1]
					C := g[(iy + 1) * pw + ix]; D := g[(iy + 1) * pw + ix + 1]
					nA := ns[iy * pw + ix];       nB := ns[iy * pw + ix + 1]
					nC := ns[(iy + 1) * pw + ix]; nD := ns[(iy + 1) * pw + ix + 1]
					pos, nrm: Vec3
					if ux >= uy {
						pos = A * (1.0 - ux) + B * (ux - uy) + D * uy
						nrm = nA * (1.0 - ux) + nB * (ux - uy) + nD * uy
					} else {
						pos = A * (1.0 - uy) + C * (uy - ux) + D * ux
						nrm = nA * (1.0 - uy) + nC * (uy - ux) + nD * ux
					}
					return pos, safe_norm(nrm, {0, 0, 1})
				}
				// 48 running stitched hem trim dashes across each coat tail panel
				scale_nu := f32(NU) / 16.0
				y_stitch := f32(NV) - 0.28
				for k in 0 ..< 48 {
					x0 := ((f32(k) + 0.12) / 3.0) * scale_nu
					x1 := ((f32(k) + 0.78) / 3.0) * scale_nu
					p0, n0 := sample_panel(g, ns, NU, NV, x0, y_stitch)
					p1, n1 := sample_panel(g, ns, NU, NV, x1, y_stitch)
					st_c := (k % 2 == 0) ? flax : scale_rgb(flax, 0.86)
					add_clean_tube_seg(m, p0 + n0 * 0.00082, p1 + n1 * 0.00082, 0.00055, 0.00055, 6, st_c, st_c, true, true)
				}
				if f_dir < 0 {
					// Pass-5 rear scholar robe inner-edge split seam piping (48x8, never spans split) + 36 frayed rear hem tufts (Agent 004)
					sm_pts: [49]Vec3
					sm_rad: [49]f32
					sm_col: [49]Vec4
					for si in 0 ..= 48 {
						yf_s := f32(si) / 48.0 * f32(NV)
						sp_e, sn_e := sample_panel(g, ns, NU, NV, 0.0, min(yf_s, f32(NV) - 1e-4))
						sm_pts[si] = sp_e + sn_e * 0.0012
						sm_rad[si] = 0.0013
						sm_col[si] = trim
					}
					add_clean_tube_polyline(m, sm_pts[:], sm_rad[:], sm_col[:], 8, false, true, {0, 0, -1})

					pipe_f := Vec4{0.72, 0.62, 0.44, MAT_MATTE}
					for k in 0 ..< 36 {
						u_f := (f32(k) + 0.5) / 36.0
						Phem, N_fr := sample_panel(g, ns, NU, NV, clamp(u_f * f32(NU), f32(0.0), f32(NU) - 1e-4), f32(NV) - 0.001)
						L_fr := 0.003 + 0.006 * (0.5 + 0.5 * math.sin(17.13 * f32(k) + 2.0 * s))
						f_col := (k % 6 == 5) ? pipe_f : scale_rgb(robe, 1.08 + 0.07 * math.cos(2.3 * f32(k)))
						f_col.w = MAT_MATTE
						fpts: [7]Vec3
						frad: [7]f32
						fcs:  [7]Vec4
						for i in 0 ..= 6 {
							t := f32(i) / 6.0
							fpts[i] = Phem + N_fr * 0.0015 + Vec3{0.0018 * math.sin(9.0 * f32(k)) * t, -L_fr * t, -0.0014 * t * t}
							frad[i] = lerp_f32(0.00065, 0.00014, t)
							fcs[i]  = f_col
						}
						add_clean_tube_polyline(m, fpts[:], frad[:], fcs[:], 5, false, true, N_fr)
					}
				} else {
					// 24 gently frayed loose hem warp threads per front coat-tail panel
					for k in 0 ..< 24 {
						u_f := (f32(k) + 0.35 + 0.13 * math.sin(7.0 * f32(k))) / 24.0
						H_fr, N_fr := sample_panel(g, ns, NU, NV, clamp(u_f * f32(NU), f32(0.0), f32(NU) - 1e-4), f32(NV) - 0.001)
						T_fr := safe_norm(vec3_cross({0, 1, 0}, N_fr), {1, 0, 0})
						ph_f := 2.39996 * f32(k)
						L_fr := 0.0045 + 0.0030 * (1.0 + math.sin(ph_f))
						f_col := scale_rgb(col_p, 1.14 + 0.09 * math.cos(ph_f))
						f_col.w = MAT_MATTE
						fpts: [13]Vec3
						frad: [13]f32
						fcs:  [13]Vec4
						for i in 0 ..= 12 {
							t := f32(i) / 12.0
							fpts[i] = H_fr + N_fr * (0.00055 + 0.0010 * t * t) + Vec3{0, -L_fr * t, 0} + T_fr * (0.0014 * t * math.sin(ph_f + 2.1 * t))
							frad[i] = 0.00034 - 0.00020 * t
							fcs[i]  = f_col
						}
						add_clean_tube_polyline(m, fpts[:], frad[:], fcs[:], 8, false, true, N_fr)
					}
				}
				// ONE contrasting 32x28 left-front-knee mend patch + 40 individual diagonal whip-stitches!
				if f_dir > 0 && s < 0 {
					KX :: 32
					KY :: 28
					pg := make([]Vec3, (KY + 1) * (KX + 1), context.temp_allocator)
					pn := make([]Vec3, (KY + 1) * (KX + 1), context.temp_allocator)
					bg := make([]Vec3, (KY + 1) * (KX + 1), context.temp_allocator)
					for iy in 0 ..= KY {
						b := 2.0 * f32(iy) / f32(KY) - 1.0
						for ix in 0 ..= KX {
							a := 2.0 * f32(ix) / f32(KX) - 1.0
							px := (7.35 + 2.05 * a + 0.18 * b) * scale_nu
							py := 7.80 + 0.91 * b - 0.075 * a
							sp, sn := sample_panel(g, ns, NU, NV, px, py)
							lift := 0.00135 + 0.00038 * (1.0 - a * a) * (1.0 - b * b)
							idx := iy * (KX + 1) + ix
							bg[idx] = sp
							pg[idx] = sp + sn * lift
							pn[idx] = sn
						}
					}
					z1_emit_whip_stitched_patch(m, KX, KY, pg, pn, bg, knee_patch_c)
				}
			}
		}
		// Sculpted angled beveled hip flaps (tassets) framing waist props cleanly
		add_beveled_box(m, {s * 0.198 * sx, 0.742, 0.000}, {0.036, 0.236, 0.214}, 0, 0.005, vest)
		add_beveled_box(m, {s * 0.212 * sx, 0.630, 0.000}, {0.040, 0.024, 0.218}, 0, 0.004, trim)
	}
}

// Shared quilted brocade diamond embroidery trim + silk hem piping on Merchant waistcoat bands (Recipe 009).
@(private="file")
add_quilted_brocade_trim :: proc(
	m: ^Mesh_Data,
	rows: [][4]f32,
	segs: int,
	fold_freq, fold_amp, sx: f32,
	v_lo, v_mid, v_hi: f32,
) {
	nr := len(rows)
	if nr < 2 || segs < 6 || nr > 8 || segs > 64 {
		return
	}
	grid: [8][64]Vec3
	nrms: [8][64]Vec3
	sec_freq := math.floor(fold_freq * 1.7 + 0.5)
	for r in 0 ..< nr {
		y := rows[r][0]
		rx := rows[r][1] * sx
		rz := rows[r][2]
		cz := rows[r][3]
		t := f32(r) / f32(nr - 1)
		env := math.sin(math.PI * t)
		for j in 0 ..< segs {
			a := math.TAU * f32(j) / f32(segs)
			fl := fold_amp * (0.35 + 0.65 * env) * (math.sin(fold_freq * a + 2.2 * y) + 0.30 * math.cos(sec_freq * a - 1.4 * y))
			grid[r][j] = {(rx + fl) * math.sin(a), y, cz + (rz + fl) * math.cos(a)}
		}
	}
	for r in 0 ..< nr {
		r0 := max(r - 1, 0)
		r1 := min(r + 1, nr - 1)
		c_row := Vec3{0, rows[r][0], rows[r][3]}
		for j in 0 ..< segs {
			jp := (j + segs - 1) % segs
			jn := (j + 1) % segs
			da := grid[r][jn] - grid[r][jp]
			dy := grid[r1][j] - grid[r0][j]
			out_r := safe_norm(grid[r][j] - c_row, {0, 0, 1})
			n := safe_norm(vec3_cross(da, dy), out_r)
			if mesh_dot(n, out_r) < 0 { n = -n }
			nrms[r][j] = n
		}
	}

	sample_q :: proc(grid, nrms: ^[8][64]Vec3, nr, segs: int, u_f, v_f: f32) -> (Vec3, Vec3) {
		uf := math.mod(u_f, f32(segs))
		if uf < 0 { uf += f32(segs) }
		i0 := int(math.floor(uf)) % segs
		i1 := (i0 + 1) % segs
		tu := uf - math.floor(uf)
		vf := clamp(v_f, f32(0.0), f32(nr - 1) - 1e-4)
		r0 := int(math.floor(vf))
		r1 := min(r0 + 1, nr - 1)
		tv := vf - f32(r0)
		A, B, C, D := grid[r0][i0], grid[r0][i1], grid[r1][i0], grid[r1][i1]
		nA, nB, nC, nD := nrms[r0][i0], nrms[r0][i1], nrms[r1][i0], nrms[r1][i1]
		pos, nrm: Vec3
		if tu >= tv {
			pos = A * (1.0 - tu) + B * (tu - tv) + D * tv
			nrm = nA * (1.0 - tu) + nB * (tu - tv) + nD * tv
		} else {
			pos = A * (1.0 - tv) + C * (tv - tu) + D * tu
			nrm = nA * (1.0 - tv) + nC * (tv - tu) + nD * tu
		}
		return pos, safe_norm(nrm, {0, 0, 1})
	}

	gold_th := Vec4{0.795, 0.565, 0.265, MAT_MATTE}
	brnz_th := Vec4{0.625, 0.375, 0.155, MAT_MATTE}
	silk_p  := Vec4{0.73, 0.425, 0.165, MAT_MATTE}

	// Diamond brocade embroidery loops + Pass-4 crisp raised gold/bronze diamond-edge stitches (Agent 014)!
	for k in 0 ..< segs {
		fk := f32(k)
		uvs := [4][2]f32{{fk, v_lo}, {fk + 0.5, v_mid}, {fk, v_hi}, {fk - 0.5, v_mid}}
		dpts: [4]Vec3
		drad: [4]f32
		dcol: [4]Vec4
		th_c := (k % 2 == 0) ? gold_th : brnz_th
		for ci in 0 ..< 4 {
			sp, sn := sample_q(&grid, &nrms, nr, segs, uvs[ci][0], uvs[ci][1])
			dpts[ci] = sp + sn * 0.00062
			drad[ci] = 0.00078
			dcol[ci] = th_c
		}
		add_clean_tube_polyline(m, dpts[:], drad[:], dcol[:], 6, true, false, {0, 1, 0})

		// Crisp gold & bronze running embroidery stitches along all 4 diamond edges
		e_uvs := [4][2]f32{{fk, v_mid}, {fk + 0.5, v_hi}, {fk + 1.0, v_mid}, {fk + 0.5, v_lo}}
		for ei in 0 ..< 4 {
			a_uv := e_uvs[ei]
			b_uv := e_uvs[(ei + 1) % 4]
			for si in 0 ..< 2 {
				t0 := (f32(si) + 0.14) / 2.0
				t1 := (f32(si) + 0.86) / 2.0
				p0, n0 := sample_q(&grid, &nrms, nr, segs, lerp_f32(a_uv[0], b_uv[0], t0), lerp_f32(a_uv[1], b_uv[1], t0))
				p1, n1 := sample_q(&grid, &nrms, nr, segs, lerp_f32(a_uv[0], b_uv[0], t1), lerp_f32(a_uv[1], b_uv[1], t1))
				sc := ((k + si) % 2 == 0) ? gold_th : brnz_th
				add_clean_tube_seg(m, p0 + n0 * 0.00155, p1 + n1 * 0.00155, 0.00047, 0.00047, 6, sc, sc, true, true)
			}
		}
	}

	// Silk hem piping ring at v = 0.24
	ppts := make([]Vec3, segs, context.temp_allocator)
	prad := make([]f32, segs, context.temp_allocator)
	pcol := make([]Vec4, segs, context.temp_allocator)
	for k in 0 ..< segs {
		sp, sn := sample_q(&grid, &nrms, nr, segs, f32(k), 0.24)
		ppts[k] = sp + sn * 0.00115
		prad[k] = 0.00165
		pcol[k] = silk_p
	}
	add_clean_tube_polyline(m, ppts, prad, pcol, 8, true, false, {0, 1, 0})
}

// Pass-5 Merchant quilted brocade pillowed diamond overlay + closed trefoil silk/brass knot (Agent 013).
@(private="file")
s1_add_merchant_quilt_overlay :: proc(
	m: ^Mesh_Data,
	rows: [][4]f32,
	fold_freq, fold_amp, sx: f32,
	band_col, brass_col: Vec4,
) {
	nr := len(rows)
	if nr < 2 {
		return
	}
	QK :: 20
	QJ :: 96
	sec_freq := math.floor(fold_freq * 1.7 + 0.5)

	eval_quilt_pt :: proc(rows: [][4]f32, nr: int, fold_freq, sec_freq, fold_amp, sx, a, v: f32) -> (P, N: Vec3, D: f32) {
		y := lerp_f32(rows[0][0], rows[nr - 1][0], v)
		rx := rows[0][1] * sx
		rz := rows[0][2]
		cz := rows[0][3]
		h := f32(0.0)
		if y >= rows[nr - 1][0] {
			rx = rows[nr - 1][1] * sx
			rz = rows[nr - 1][2]
			cz = rows[nr - 1][3]
			h = f32(nr - 1)
		} else {
			for ri in 0 ..< nr - 1 {
				if y >= rows[ri][0] && y <= rows[ri + 1][0] {
					f := (y - rows[ri][0]) / max(rows[ri + 1][0] - rows[ri][0], f32(1e-5))
					rx = lerp_f32(rows[ri][1], rows[ri + 1][1], f) * sx
					rz = lerp_f32(rows[ri][2], rows[ri + 1][2], f)
					cz = lerp_f32(rows[ri][3], rows[ri + 1][3], f)
					h = f32(ri) + f
					break
				}
			}
		}
		sa, ca := math.sin(a), math.cos(a)
		F := fold_amp * (0.35 + 0.65 * math.sin(math.PI * h / f32(nr - 1))) * (math.sin(fold_freq * a + 2.2 * y) + 0.30 * math.cos(sec_freq * a - 1.4 * y))
		P = {(rx + F) * sa, y, cz + (rz + F) * ca}
		D = abs(math.sin(8.0 * a + math.TAU * v) * math.sin(8.0 * a - math.TAU * v))
		E := math.sin(math.PI * v)
		N = safe_norm({sa / max(rx, f32(0.02)), 0.0, ca / max(rz, f32(0.02))}, {0, 0, 1})
		P += N * (0.00035 + E * (0.00065 + 0.0036 * D * D))
		return
	}

	qg := make([][QJ]Vec3, QK + 1, context.temp_allocator)
	qn := make([][QJ]Vec3, QK + 1, context.temp_allocator)
	qc := make([][QJ]Vec4, QK + 1, context.temp_allocator)
	for k in 0 ..= QK {
		v := f32(k) / f32(QK)
		for j in 0 ..< QJ {
			a := math.TAU * f32(j) / f32(QJ)
			P, N, D := eval_quilt_pt(rows, nr, fold_freq, sec_freq, fold_amp, sx, a, v)
			qg[k][j] = P
			qn[k][j] = N
			vc := scale_rgb(band_col, 0.91 + 0.17 * D)
			vc.w = MAT_MATTE
			qc[k][j] = vc
		}
	}
	qb := u32(len(m.verts))
	for k in 0 ..= QK {
		k0 := max(k - 1, 0)
		k1 := min(k + 1, QK)
		for j in 0 ..< QJ {
			da := qg[k][(j + 1) % QJ] - qg[k][(j + QJ - 1) % QJ]
			dv := qg[k1][j] - qg[k0][j]
			nv := safe_norm(vec3_cross(da, dv), qn[k][j])
			if mesh_dot(nv, qn[k][j]) < 0 { nv = -nv }
			append(&m.verts, Vertex3D{qg[k][j], nv, qc[k][j], {f32(j) / f32(QJ), f32(k) / f32(QK)}})
		}
	}
	for k in 0 ..< QK {
		r0 := qb + u32(k * QJ)
		r1 := qb + u32((k + 1) * QJ)
		for j in 0 ..< QJ {
			jn := (j + 1) % QJ
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
		}
	}

	// Closed 48x8 trefoil brocade silk/brass frog knot on each band at a = 0.245, v = 0.50
	a_kn :: f32(0.245)
	P_k, N_k, _ := eval_quilt_pt(rows, nr, fold_freq, sec_freq, fold_amp, sx, a_kn, 0.50)
	C_k := P_k + N_k * 0.0026
	U_k := Vec3{math.cos(a_kn), 0.0, -math.sin(a_kn)}
	V_k := Vec3{0.0, 1.0, 0.0}
	silk_kn := Vec4{0.765, 0.335, 0.165, MAT_MATTE}
	kpts: [48]Vec3
	krad: [48]f32
	kcol: [48]Vec4
	for i in 0 ..< 48 {
		t := math.TAU * f32(i) / 48.0
		kpts[i] = C_k + U_k * (0.0018 * (math.sin(t) + 2.0 * math.sin(2.0 * t))) + V_k * (0.0018 * (math.cos(t) - 2.0 * math.cos(2.0 * t))) - N_k * (0.00125 * math.sin(3.0 * t))
		krad[i] = 0.00092
		kcol[i] = ((i / 8) % 2 == 0) ? silk_kn : brass_col
	}
	add_clean_tube_polyline(m, kpts[:], krad[:], kcol[:], 8, true, false, N_k)
}


// =========================================================================
// 4D. LAO GU BELT STORYTELLING PROPS: BITONG WITH 3 WOLF-HAIR BRUSHES,
//     STITCHED ANALECTS SATCHEL, 12-FLUTE CELADON GOURD
//     AND XIAO-HE'S CLOTH-WRAPPED CHIPPED CLAY CUP BUNDLE!
// =========================================================================
@(private="file")
add_laogu_waist_props :: proc(m: ^Mesh_Data) {
	culm   := Vec4{0.69, 0.49, 0.225, MAT_BAMBOO}
	node_c := Vec4{0.43, 0.275, 0.115, MAT_BAMBOO}
	blue   := Vec4{0.10, 0.19, 0.36, MAT_MATTE}
	edge_b := Vec4{0.18, 0.32, 0.49, MAT_MATTE}
	thread := Vec4{0.82, 0.74, 0.54, MAT_MATTE}
	bone_c := Vec4{0.86, 0.78, 0.60, MAT_MATTE}
	gold   := Vec4{0.76, 0.52, 0.21, MAT_GLAZED}
	hide   := Vec4{0.25, 0.13, 0.075, MAT_MATTE}
	hide_l := Vec4{0.44, 0.27, 0.15, MAT_MATTE}
	cinn   := Vec4{0.66, 0.16, 0.10, MAT_MATTE}

	// 1. CARVED FLUTED BAMBOO COPYIST BRUSH-TUBE (BITONG) at EXACT {-0.175, 0.89, 0.10}
	//    with 3 distinct tapered wolf-hair writing brushes & pale bone caps!
	bt := Vec3{-0.175, 0.890, 0.100}
	bp := [14][2]f32{
		{0.020, -0.062}, {0.023, -0.060}, {0.025, -0.056}, {0.023, -0.052},
		{0.0228, -0.014}, {0.0255, -0.008}, {0.0235, -0.003},
		{0.024,  0.043}, {0.026,  0.048}, {0.025,  0.051},
		{0.022,  0.052}, {0.020,  0.051}, {0.019,  0.048}, {0.019, -0.036},
	}
	add_lathe(m, bt, bp[:], 36, culm, true, false)
	for ny in ([3]f32{-0.056, -0.008, 0.048}) {
		add_sculpted_torus(m, bt + Vec3{0, ny, 0}, {1, 0, 0}, {0, 0, 1}, 0.025, 0.0015, 36, 8, node_c)
	}
	add_cylinder(m, bt + Vec3{0, -0.036, 0}, 0.0185, 0.0185, 0.004, 24, scale_rgb(culm, 0.45))
	// Leather hanging loop tying bitong to Lao Gu's belt
	add_beveled_box(m, bt + Vec3{0.014, 0.018, -0.020}, {0.014, 0.056, 0.012}, -0.22, 0.002, hide)

	// 3 distinct tapered wolf-hair writing brushes with carved bone caps & twin gold ferrule rings!
	b_heights := [3]f32{0.114, 0.098, 0.106}
	for j in 0 ..< 3 {
		a := math.TAU * f32(j) / 3.0
		u := Vec3{math.cos(a), 0, math.sin(a)}
		h := b_heights[j]
		p := bt + u * 0.009 + Vec3{0, h, 0}
		add_cylinder_between(m, bt + u * 0.007 + Vec3{0, -0.036, 0}, p - Vec3{0, 0.016, 0}, 0.0034, 0.0039, 16, culm, true)
		fp := [5][2]f32{{0.0039, -0.016}, {0.0046, -0.015}, {0.0046, -0.004}, {0.0049, -0.003}, {0.0042, 0.000}}
		add_lathe(m, p, fp[:], 20, bone_c, false, false)
		for fy in ([2]f32{-0.013, -0.005}) {
			add_sculpted_torus(m, p + Vec3{0, fy, 0}, {1, 0, 0}, {0, 0, 1}, 0.0046, 0.00045, 20, 6, gold)
		}
		// Gently curved tapered wolf-hair bristles with crisp wet ink-dipped black tips (13x24, Recipe 004)!
		hp := [7][2]f32{
			{0.0042, 0.000}, {0.0048, 0.004}, {0.0050, 0.008},
			{0.0044, 0.013}, {0.0030, 0.019}, {0.0014, 0.024}, {0.00015, 0.027},
		}
		BR_S :: 24
		bg_b: [12][BR_S]Vec3
		bc_b: [12][BR_S]Vec4
		b_ctr: [12]Vec3
		for r in 0 ..< 12 {
			t := f32(r) / 12.0
			kf := t * 6.0
			k0 := min(int(kf), 5)
			fr := kf - f32(k0)
			rad := lerp_f32(hp[k0][0], hp[k0 + 1][0], fr)
			hy  := lerp_f32(hp[k0][1], hp[k0 + 1][1], fr)
			ctr := p + u * (0.0025 * t * t) + Vec3{0, hy, 0}
			b_ctr[r] = ctr
			for i in 0 ..< BR_S {
				a := math.TAU * f32(i) / f32(BR_S)
				bg_b[r][i] = ctr + Vec3{math.cos(a) * rad, 0, math.sin(a) * rad}
				ink_w := smoothstep(0.59, 0.84, t + 0.025 * math.sin(5.0 * a + f32(j)))
				bc_b[r][i] = mix_rgb(Vec4{0.78, 0.65, 0.43, MAT_MATTE}, Vec4{0.026, 0.032, 0.038, MAT_MATTE}, ink_w)
			}
		}
		tip_p := p + u * 0.0025 + Vec3{0, hp[6][1], 0}
		tip_col := Vec4{0.026, 0.032, 0.038, MAT_MATTE}
		bb_idx := u32(len(m.verts))
		for r in 0 ..< 12 {
			for i in 0 ..< BR_S {
				da := bg_b[r][(i + 1) % BR_S] - bg_b[r][(i + BR_S - 1) % BR_S]
				next_p := (r == 11) ? tip_p : bg_b[r + 1][i]
				prev_p := (r == 0) ? bg_b[0][i] : bg_b[r - 1][i]
				dy := next_p - prev_p
				out_r := safe_norm(bg_b[r][i] - b_ctr[r], {1, 0, 0})
				nv := safe_norm(vec3_cross(dy, da), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{bg_b[r][i], nv, bc_b[r][i], {f32(i) / f32(BR_S), f32(r) / 12.0}})
			}
		}
		tip_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{tip_p, {0, 1, 0}, tip_col, {0.5, 1.0}})
		for r in 0 ..< 11 {
			r0 := bb_idx + u32(r * BR_S)
			r1 := bb_idx + u32((r + 1) * BR_S)
			for i in 0 ..< BR_S {
				inext := (i + 1) % BR_S
				emit_indexed_tri_out(m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
			}
		}
		last_br := bb_idx + u32(11 * BR_S)
		for i in 0 ..< BR_S {
			inext := (i + 1) % BR_S
			emit_indexed_tri_out(m, last_br + u32(i), last_br + u32(inext), tip_idx, 1e-22)
		}
	}

	// 2. ROUNDED STITCHED BLUE ANALECTS SATCHEL on left hip below bitong with brass toggle,
	//    conformal lower cloth wrap, 3-strand braided strap, lacquered HUATONG scroll tube & brass MOHE ink-box (Agent 009)!
	sat := Vec3{-0.208, 0.768, 0.072}
	add_stitched_pouch(m, sat, 0.056, 0.074, 0.039, -0.18, blue, edge_b, thread, gold, false, false)
	// Dual leather belt hangers
	for hx in ([2]f32{-0.032, 0.032}) {
		add_beveled_box(m, sat + rot_y({hx, 0.092, -0.010}, -0.18), {0.015, 0.068, 0.010}, -0.18, 0.002, hide)
	}
	{
		lacquer := Vec4{0.305, 0.087, 0.038, MAT_GLAZED}
		grain   := Vec4{0.415, 0.142, 0.055, MAT_GLAZED}
		brass_k := Vec4{0.80, 0.57, 0.23, MAT_GLAZED}
		patina  := Vec4{0.43, 0.285, 0.105, MAT_GLAZED}
		wrap_c  := Vec4{0.245, 0.315, 0.425, MAT_MATTE}

		sat_pt :: proc(sat, q: Vec3) -> Vec3 { return sat + rot_y(q, -0.18) }

		// 2A. Conformal lower cloth wrap band around Analects satchel (64x12) + 3-strand braided strap (96 spans)
		WN :: 64
		WR :: 12
		wg := make([][WN]Vec3, WR + 1, context.temp_allocator)
		wr_ref := make([][WN]Vec3, WR + 1, context.temp_allocator)
		for ri in 0 ..= WR {
			t := f32(ri) / f32(WR)
			for j in 0 ..< WN {
				a := math.TAU * f32(j) / f32(WN)
				ca, sa := math.cos(a), math.sin(a)
				yl := -0.047 + 0.021 * t + 0.003 * sa
				fy := math.pow(max(f32(0.0001), 1.0 - math.pow(abs(yl) / 0.074, 2.0 / 0.65)), 0.65 * 0.5)
				d_w := 0.0012 + 0.00045 * math.cos(12.0 * a + 2.0 * t)
				loc := Vec3{(0.056 * fy + d_w) * spow(ca, 0.70), yl, (0.039 * fy + d_w) * spow(sa, 0.70)}
				wg[ri][j] = sat_pt(sat, loc)
				wr_ref[ri][j] = safe_norm(rot_y({ca / 0.056, 0, sa / 0.039}, -0.18), {0, 0, 1})
			}
		}
		wb := u32(len(m.verts))
		for ri in 0 ..= WR {
			vc := (ri == 0 || ri == WR) ? edge_b : wrap_c
			for j in 0 ..< WN {
				da := wg[ri][(j + 1) % WN] - wg[ri][(j + WN - 1) % WN]
				dt := wg[min(ri + 1, WR)][j] - wg[max(ri - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, dt), wr_ref[ri][j])
				if mesh_dot(nv, wr_ref[ri][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{wg[ri][j], nv, vc, {f32(j) / f32(WN), f32(ri) / f32(WR)}})
			}
		}
		for ri in 0 ..< WR {
			r0 := wb + u32(ri * WN)
			r1 := wb + u32((ri + 1) * WN)
			for j in 0 ..< WN {
				jn := (j + 1) % WN
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// 3-strand braided strap from satchel buckle up to waist sash
		sb0 := sat_pt(sat, {-0.043, 0.046,  0.026})
		sb1 := sat_pt(sat, {-0.066, 0.112,  0.036})
		sb2 := sat_pt(sat, {-0.016, 0.151, -0.012})
		strap_cols := [3]Vec4{hide_l, thread, hide}
		st_f: [97]Vec3
		st_g: [97]Vec3
		st_q: [97]Vec3
		prev_t := safe_norm((sb1 - sb0) * 2.0, {0, 1, 0})
		cur_f := safe_norm(vec3_cross({0, 0, 1}, prev_t), {1, 0, 0})
		for i in 0 ..= 96 {
			t := f32(i) / 96.0
			st_q[i] = quad_bezier(sb0, sb1, sb2, t)
			dp := (sb1 - sb0) * (2.0 * (1.0 - t)) + (sb2 - sb1) * (2.0 * t)
			T := safe_norm(dp, prev_t)
			if i > 0 {
				fp := cur_f - T * mesh_dot(cur_f, T)
				if mesh_dot(fp, fp) > 1e-8 { cur_f = safe_norm(fp, cur_f) }
			}
			st_f[i] = cur_f
			st_g[i] = safe_norm(vec3_cross(T, cur_f), {0, 0, 1})
			prev_t = T
		}
		for k in 0 ..< 3 {
			pts: [97]Vec3
			rads: [97]f32
			for i in 0 ..= 96 {
				t := f32(i) / 96.0
				b := math.TAU * (5.0 * t + f32(k) / 3.0)
				pts[i] = st_q[i] + (st_f[i] * math.cos(b) + st_g[i] * math.sin(b)) * 0.0021
				rads[i] = 0.00135
			}
			add_tube_path(m, pts[:], rads[:], 10, strap_cols[k], true)
		}

		// 2B. LACQUERED WOODEN SCROLL TUBE (HUATONG) with turned brass end-caps & hide suspension bands!
		ht_c := Vec3{0.091, 0.859, 0.153}
		ht_a := safe_norm({0.255, 0.966, -0.040}, {0, 1, 0})
		ht_u := safe_norm(vec3_cross(ht_a, {0, 0, 1}), {1, 0, 0})
		ht_v := vec3_cross(ht_a, ht_u)
		HT_S :: 64
		HT_R :: 32
		hg := make([][HT_S]Vec3, HT_R + 1, context.temp_allocator)
		hc := make([][HT_S]Vec4, HT_R + 1, context.temp_allocator)
		for i in 0 ..= HT_R {
			t := f32(i) / f32(HT_R)
			h := 0.142 * t - 0.071
			for j in 0 ..< HT_S {
				a := math.TAU * f32(j) / f32(HT_S)
				E := ht_u * math.cos(a) + ht_v * math.sin(a)
				gr := math.cos(9.0 * a + 0.72 * math.sin(5.0 * t))
				r := 0.0172 + 0.00024 * gr + 0.00012 * math.cos(23.0 * a + 2.0 * t)
				hg[i][j] = ht_c + ht_a * h + E * r
				vc := mix_rgb(lacquer, grain, 0.14 + 0.12 * gr)
				vc.w = lacquer.w
				hc[i][j] = vc
			}
		}
		htb := u32(len(m.verts))
		for i in 0 ..= HT_R {
			for j in 0 ..< HT_S {
				a := math.TAU * f32(j) / f32(HT_S)
				E := ht_u * math.cos(a) + ht_v * math.sin(a)
				da := hg[i][(j + 1) % HT_S] - hg[i][(j + HT_S - 1) % HT_S]
				dh := hg[min(i + 1, HT_R)][j] - hg[max(i - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, dh), E)
				if mesh_dot(nv, E) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{hg[i][j], nv, hc[i][j], {f32(j) / f32(HT_S), f32(i) / f32(HT_R)}})
			}
		}
		for i in 0 ..< HT_R {
			r0 := htb + u32(i * HT_S)
			r1 := htb + u32((i + 1) * HT_S)
			for j in 0 ..< HT_S {
				jn := (j + 1) % HT_S
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// Twin turned 64-sector brass end-caps + flat outer disks + patina collar tori
		cap_p := [6][2]f32{{0.065, 0.0178}, {0.066, 0.0188}, {0.069, 0.0188}, {0.070, 0.0181}, {0.074, 0.0181}, {0.076, 0.0165}}
		for s_end in ([2]f32{-1.0, 1.0}) {
			cg: [6][HT_S]Vec3
			for ri in 0 ..< 6 {
				for j in 0 ..< HT_S {
					a := math.TAU * f32(j) / f32(HT_S)
					E := ht_u * math.cos(a) + ht_v * math.sin(a)
					cg[ri][j] = ht_c + ht_a * (s_end * cap_p[ri][0]) + E * cap_p[ri][1]
				}
			}
			cb := u32(len(m.verts))
			for ri in 0 ..< 6 {
				for j in 0 ..< HT_S {
					a := math.TAU * f32(j) / f32(HT_S)
					E := ht_u * math.cos(a) + ht_v * math.sin(a)
					da := cg[ri][(j + 1) % HT_S] - cg[ri][(j + HT_S - 1) % HT_S]
					dh := cg[min(ri + 1, 5)][j] - cg[max(ri - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dh), E)
					if mesh_dot(nv, E) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{cg[ri][j], nv, brass_k, {f32(j) / f32(HT_S), f32(ri) / 5.0}})
				}
			}
			for ri in 0 ..< 5 {
				r0 := cb + u32(ri * HT_S)
				r1 := cb + u32((ri + 1) * HT_S)
				for j in 0 ..< HT_S {
					jn := (j + 1) % HT_S
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			cn := ht_a * s_end
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{ht_c + ht_a * (s_end * 0.076), cn, brass_k, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< HT_S {
				append(&m.verts, Vertex3D{cg[5][j], cn, brass_k, {0.5, 0.5}})
			}
			for j in 0 ..< HT_S {
				jn := (j + 1) % HT_S
				emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
			}
			add_sculpted_torus(m, ht_c + ht_a * (s_end * 0.068), ht_u, ht_v, 0.0188, 0.00055, 64, 8, patina)
		}
		// Twin hide suspension bands & rear belt ties
		tie_ends := [2]Vec3{{0.075, 0.921, 0.130}, {0.108, 0.921, 0.118}}
		tie_hs := [2]f32{-0.033, 0.033}
		for ti in 0 ..< 2 {
			bc := ht_c + ht_a * tie_hs[ti]
			add_sculpted_torus(m, bc, ht_u, ht_v, 0.01755, 0.00165, 48, 10, hide)
			add_clean_tube_seg(m, bc - Vec3{0, 0, 0.017}, tie_ends[ti], 0.0032, 0.0032, 12, hide, hide, true, true)
		}

		// 2C. POCKET BRASS INK-BOX (MOHE) with patina lid seam, finial, curved dropper spout & belt tab!
		mo_c := Vec3{0.023, 0.885, 0.166}
		mo_prof := [9][2]f32{
			{0.014, -0.021}, {0.020, -0.019}, {0.023, -0.014}, {0.023, 0.009},
			{0.024,  0.011}, {0.024,  0.014}, {0.020,  0.018}, {0.009, 0.020}, {0.006, 0.023},
		}
		add_lathe(m, mo_c, mo_prof[:], 48, brass_k, true, true)
		add_sculpted_torus(m, mo_c + Vec3{0, 0.010, 0}, {1, 0, 0}, {0, 0, 1}, 0.0236, 0.0008, 48, 8, patina)
		add_faceted_cylinder(m, mo_c + Vec3{0, 0.023, 0}, 0.0055, 0.0032, 0.005, 24, brass_k, true)
		// Curved water-dropper spout (16x16 sweep) + recessed dark mouth disk
		sp0 := mo_c + Vec3{-0.017, 0.004, 0}
		sp1 := mo_c + Vec3{-0.033, 0.006, 0}
		sp2 := mo_c + Vec3{-0.035, 0.021, 0}
		sp_pts: [17]Vec3
		sp_rad: [17]f32
		sp_col: [17]Vec4
		for i in 0 ..= 16 {
			t := f32(i) / 16.0
			sp_pts[i] = quad_bezier(sp0, sp1, sp2, t)
			sp_rad[i] = 0.0048 - 0.0021 * t
			sp_col[i] = brass_k
		}
		add_clean_tube_polyline(m, sp_pts[:], sp_rad[:], sp_col[:], 16, false, true, {0, 0, 1})
		sp_dir := safe_norm(sp2 - sp1, {0, 1, 0})
		add_clean_tube_seg(m, sp2 - sp_dir * 0.00045, sp2 + sp_dir * 0.00015, 0.0016, 0.0016, 12, {0.05, 0.04, 0.04, MAT_MATTE}, {0.05, 0.04, 0.04, MAT_MATTE}, false, true)
		add_clean_tube_seg(m, mo_c + Vec3{0, 0.015, -0.019}, {0.023, 0.923, 0.143}, 0.004, 0.004, 12, hide, hide, true, true)
	}

	// 3. 12-RIB FLUTED WAIST CELADON GOURD at EXACT {-0.165, 0.85, -0.14} (with analytical flute normals!)
	g_c := Vec3{-0.165, 0.850, -0.140}
	cel := Vec4{0.44, 0.69, 0.59, MAT_GLAZED}
	gourd_prof := [10][2]f32{
		{0.022, -0.098}, {0.044, -0.086}, {0.052, -0.056}, {0.045, -0.026},
		{0.026, -0.008}, // gourd waist
		{0.036,  0.016}, {0.038,  0.038}, {0.022,  0.060}, {0.016,  0.072}, {0.015,  0.080},
	}
	G_SEGS :: 60
	g0 := len(m.verts)
	add_lathe(m, g_c, gourd_prof[:], G_SEGS, cel, true, true)
	for r in 1 ..< 9 {
		for i in 0 ..< G_SEGS {
			a := math.TAU * f32(i) / f32(G_SEGS)
			v := &m.verts[g0 + r * G_SEGS + i]
			e := Vec3{math.cos(a), 0, math.sin(a)}
			d := f32(0.00068) * (1.0 - math.cos(12.0 * a))
			v.pos -= e * d
			v.normal = safe_norm(v.normal + Vec3{-e.z, 0, e.x} * (0.00816 * math.sin(12.0 * a) / max(gourd_prof[r][0] - d, 0.006)), v.normal)
		}
	}
	add_cylinder_between(m, g_c + Vec3{0, 0.078, 0}, g_c + Vec3{0, 0.098, 0}, 0.018, 0.014, 18, gold, true)
	add_sculpted_torus(m, g_c + Vec3{0, -0.008, 0}, {1, 0, 0}, {0, 0, 1}, 0.028, 0.0032, 32, 8, cinn)
	add_cylinder_between(m, g_c + Vec3{0, -0.006, 0.026}, {-0.145, 0.905, -0.115}, 0.0045, 0.0045, 8, cinn, false)

	// 4. XIAO-HE'S CLOTH-WRAPPED CHIPPED CLAY CUP BUNDLE right beside the celadon gourd!
	//    Center {-0.265, 0.822, -0.125} -- 48-sector chipped clay cup with crisp V-chip rim notch
	//    wrapped in smooth 48-sector pleated oiled indigo cloth + hemp cord bindings & knot!
	cup_c := Vec3{-0.265, 0.822, -0.125}
	clay_body := Vec4{0.58, 0.25, 0.14, MAT_MATTE}
	clay_lip  := Vec4{0.74, 0.39, 0.21, MAT_GLAZED}
	clay_chip := Vec4{0.88, 0.64, 0.40, MAT_MATTE} // pale exposed stoneware where cup is chipped!
	clay_in   := Vec4{0.31, 0.13, 0.08, MAT_MATTE}
	oiled_ind := Vec4{0.21, 0.30, 0.38, MAT_MATTE}
	cloth_hem := Vec4{0.44, 0.53, 0.56, MAT_MATTE}
	hemp_c    := Vec4{0.73, 0.54, 0.30, MAT_MATTE}
	hemp_lt   := Vec4{0.86, 0.69, 0.43, MAT_MATTE}

	CUP_N :: 48
	c_rings := [10][2]f32{
		{0.022, -0.032}, {0.028, -0.024}, {0.037, -0.006}, {0.042, 0.016},
		{0.044,  0.034}, {0.043,  0.038}, {0.039,  0.038}, {0.037, 0.032},
		{0.033,  0.008}, {0.024, -0.018},
	}
	cg: [10][CUP_N]Vec3
	for r in 0 ..< 10 {
		for i in 0 ..< CUP_N {
			a := math.TAU * f32(i) / f32(CUP_N)
			y := c_rings[r][1]
			// Crisp carved V-chip rim notch on outer-rear quadrant centered at i = 32
			if r >= 4 && r <= 7 {
				d_chip := abs(i - 32)
				if d_chip < 4 {
					y -= 0.0088 * (1.0 - f32(d_chip) / 4.0)
				}
			}
			cg[r][i] = cup_c + Vec3{c_rings[r][0] * math.cos(a), y, c_rings[r][0] * math.sin(a)}
		}
	}
	for r in 0 ..< 9 {
		for i in 0 ..< CUP_N {
			inext := (i + 1) % CUP_N
			a, b := cg[r][i], cg[r][inext]
			c, d := cg[r + 1][inext], cg[r + 1][i]
			cm := (a + b + c + d) * 0.25
			out_v := Vec3{cm.x - cup_c.x, 0, cm.z - cup_c.z}
			if r == 5 {
				out_v = {0, 1, 0}
			} else if r >= 6 {
				out_v = -out_v
			}
			vc := clay_body
			if r >= 4 && r <= 6 {
				if i >= 28 && i <= 35 {
					vc = clay_chip
				} else {
					vc = clay_lip
				}
			} else if r >= 7 {
				vc = clay_in
			}
			emit_quad_flat_out(m, a, b, c, d, out_v, vc)
		}
	}
	for i in 0 ..< CUP_N {
		inext := (i + 1) % CUP_N
		emit_tri_flat_out(m, cup_c + Vec3{0, -0.032, 0}, cg[0][inext], cg[0][i], {0, -1, 0}, clay_body)
		emit_tri_flat_out(m, cup_c + Vec3{0, -0.018, 0}, cg[9][i], cg[9][inext], {0,  1, 0}, clay_in)
	}

	// Smoothly pleated 48-sector oiled indigo hemp cloth wrapping lower 2/3 of the chipped clay cup
	CL_N :: 48
	cl_rows := [6][3]f32{
		{0.023, -0.039, 0.0010}, {0.036, -0.034, 0.0020}, {0.044, -0.018, 0.0030},
		{0.047, -0.001, 0.0022}, {0.048,  0.013, 0.0030}, {0.046,  0.020, 0.0015},
	}
	clg: [6][CL_N]Vec3
	for r in 0 ..< 6 {
		for i in 0 ..< CL_N {
			a := math.TAU * f32(i) / f32(CL_N)
			rad := cl_rows[r][0] + cl_rows[r][2] * math.cos(12.0 * a + 18.0 * cl_rows[r][1])
			y := cl_rows[r][1] + ((r >= 4) ? 0.004 * math.sin(3.0 * a + 0.5) : 0.0)
			clg[r][i] = cup_c + Vec3{rad * math.cos(a), y, rad * math.sin(a)}
		}
	}
	cl_base := u32(len(m.verts))
	for r in 0 ..< 6 {
		for i in 0 ..< CL_N {
			da := clg[r][(i + 1) % CL_N] - clg[r][(i + CL_N - 1) % CL_N]
			dy := clg[min(r + 1, 5)][i] - clg[max(r - 1, 0)][i]
			out_r := safe_norm({clg[r][i].x - cup_c.x, 0, clg[r][i].z - cup_c.z}, {1, 0, 0})
			n := safe_norm(vec3_cross(dy, da), out_r)
			if mesh_dot(n, out_r) < 0 {
				n = -n
			}
			vc := (r >= 5) ? cloth_hem : oiled_ind
			append(&m.verts, Vertex3D{clg[r][i], n, vc, {f32(i) / f32(CL_N), f32(r) / 5.0}})
		}
	}
	for r in 0 ..< 5 {
		for i in 0 ..< CL_N {
			inext := (i + 1) % CL_N
			a := cl_base + u32(r * CL_N + i)
			b := cl_base + u32(r * CL_N + inext)
			c := cl_base + u32((r + 1) * CL_N + inext)
			d := cl_base + u32((r + 1) * CL_N + i)
			cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
			if mesh_dot(cr, m.verts[a].normal) >= 0 {
				append(&m.indices, a, b, c, a, c, d)
			} else {
				append(&m.indices, a, c, b, a, d, c)
			}
		}
	}
	for i in 0 ..< CL_N {
		inext := (i + 1) % CL_N
		emit_tri_flat_out(m, cup_c + Vec3{0, -0.039, 0}, clg[0][inext], clg[0][i], {0, -1, 0}, scale_rgb(oiled_ind, 0.80))
	}

	// Twin hemp cord bindings around the wrapped bundle + tied cloth knot + trailing cord tails + hanger
	add_rope_coil(m, cup_c + Vec3{0, 0.000, 0}, 0.0485, 0.0024, 2, 0.0052, hemp_c)
	knot_p := cup_c + Vec3{-0.035, 0.002, -0.035}
	add_sculpted_ellipsoid(m, knot_p, {0.011, 0.009, 0.010}, 0.5, 6, 12, oiled_ind)
	add_beveled_box(m, knot_p + Vec3{-0.010, 0.010, -0.006}, {0.014, 0.022, 0.007}, 0.6, 0.002, cloth_hem)
	add_beveled_box(m, knot_p + Vec3{ 0.004, 0.012, -0.012}, {0.012, 0.018, 0.006}, -0.4, 0.002, oiled_ind)
	t1 := [4]Vec3{knot_p, knot_p + {-0.007, -0.010, -0.005}, knot_p + {-0.010, -0.028, -0.007}, knot_p + {-0.006, -0.042, -0.008}}
	t2 := [4]Vec3{knot_p, knot_p + { 0.005, -0.011, -0.008}, knot_p + { 0.010, -0.024, -0.012}, knot_p + { 0.015, -0.034, -0.010}}
	tr := [4]f32{0.0028, 0.0025, 0.0021, 0.0014}
	add_tube_path(m, t1[:], tr[:], 8, hemp_c, true)
	add_tube_path(m, t2[:], tr[:], 8, hemp_lt, true)
	add_cylinder_between(m, cup_c + Vec3{0.020, 0.012, 0.020}, {-0.163, 0.900, -0.075}, 0.0042, 0.0042, 8, hemp_c, false)

	// 5. Rounded stitched weathered leather tea-sample pouch on Lao Gu's right hip (+X)
	rp := Vec3{0.205, 0.785, 0.105}
	add_stitched_pouch(m, rp, 0.0475, 0.0625, 0.034, 0.22, hide, hide_l, thread, gold)
}


// Pass-4 reusable Xu Wenyuan scholar draped jiaoling cross-lapels, cream zhongyi silk under-collar,
// cloud-scroll embroidered lower vest hem band & deeply carved 160x40 celadon jade yupei (Agent 012)!
@(private="file")
z1_add_scholar_jiaoling_and_hem :: proc(
	m: ^Mesh_Data,
	rows: [][4]f32,
	sx: f32,
	robe, vest, trim: Vec4,
	seated: bool,
) {
	cream := Vec4{0.884, 0.821, 0.681, MAT_MATTE}
	c_s := seated ? [4]Vec2{{-0.070, 1.045}, {-0.044, 0.982}, {0.061, 0.900}, {0.126, 0.789}} :
	                [4]Vec2{{-0.080, 1.350}, {-0.047, 1.274}, {0.064, 1.194}, {0.136, 1.085}}
	eval_b2 :: proc(c: [4]Vec2, u: f32) -> (p, d: Vec2) {
		s := 1.0 - u
		p = c[0] * (s * s * s) + c[1] * (3.0 * s * s * u) + c[2] * (3.0 * s * u * u) + c[3] * (u * u * u)
		dp := (c[1] - c[0]) * (3.0 * s * s) + (c[2] - c[1]) * (6.0 * s * u) + (c[3] - c[2]) * (3.0 * u * u)
		l := math.sqrt(max(dp.x * dp.x + dp.y * dp.y, f32(1e-10)))
		return p, dp / l
	}

	NU :: 112
	NV :: 20
	for side_s in ([2]f32{-1.0, 1.0}) {
		fg := make([][NV + 1]Vec3, NU + 1, context.temp_allocator)
		fn := make([][NV + 1]Vec3, NU + 1, context.temp_allocator)
		fc := make([][NV + 1]Vec4, NU + 1, context.temp_allocator)
		base_col := (side_s > 0) ? robe : vest
		for i in 0 ..= NU {
			u := f32(i) / f32(NU)
			B, D := eval_b2(c_s, u)
			W := 0.031 + 0.009 * math.sin(math.PI * u)
			for j in 0 ..= NV {
				v := f32(j) / f32(NV)
				x := side_s * sx * (B.x - D.y * W * (2.0 * v - 1.0))
				y := B.y + D.x * W * (2.0 * v - 1.0)
				P, N := sample_torso_front(rows, sx, x, y, 0.0)
				lift := 0.006 + 0.003 * math.sin(math.PI * v) + 0.00065 * math.cos(6.0 * math.PI * v)
				if side_s > 0 { lift += 0.006 }
				fg[i][j] = P + N * lift
				fn[i][j] = N
				vc := scale_rgb(base_col, 0.96 + 0.06 * math.sin(math.PI * v))
				vc.w = base_col.w
				fc[i][j] = vc
			}
		}
		jb := u32(len(m.verts))
		for i in 0 ..= NU {
			for j in 0 ..= NV {
				du := fg[min(i + 1, NU)][j] - fg[max(i - 1, 0)][j]
				dv := fg[i][min(j + 1, NV)] - fg[i][max(j - 1, 0)]
				nv := safe_norm(vec3_cross(du, dv), fn[i][j])
				if mesh_dot(nv, fn[i][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{fg[i][j], nv, fc[i][j], {f32(j) / f32(NV), f32(i) / f32(NU)}})
			}
		}
		st := u32(NV + 1)
		for i in 0 ..< NU {
			for j in 0 ..< NV {
				a := jb + u32(i) * st + u32(j)
				b := a + 1
				c := a + st + 1
				d := a + st
				emit_indexed_tri_out(m, a, b, c, 1e-20)
				emit_indexed_tri_out(m, a, c, d, 1e-20)
			}
		}

		// Pass-5 cream silk inner zhongyi under-collar (112x16) + rolled inner selvage (112x8, Agent 011)
		NZ :: 16
		zg := make([][NZ + 1]Vec3, NU + 1, context.temp_allocator)
		zn := make([][NZ + 1]Vec3, NU + 1, context.temp_allocator)
		zc_g := make([][NZ + 1]Vec4, NU + 1, context.temp_allocator)
		wpts := make([]Vec3, NU + 1, context.temp_allocator)
		wrad := make([]f32, NU + 1, context.temp_allocator)
		wcol := make([]Vec4, NU + 1, context.temp_allocator)
		spts := make([]Vec3, NU + 1, context.temp_allocator)
		srad := make([]f32, NU + 1, context.temp_allocator)
		scol := make([]Vec4, NU + 1, context.temp_allocator)
		selv_c := Vec4{0.947, 0.893, 0.766, MAT_MATTE}
		for i in 0 ..= NU {
			u := f32(i) / f32(NU)
			B, D := eval_b2(c_s, u)
			W := 0.031 + 0.009 * math.sin(math.PI * u)
			for j in 0 ..= NZ {
				q := f32(j) / f32(NZ)
				vj := -0.268 + 0.268 * q
				x := side_s * sx * (B.x - D.y * W * (2.0 * vj - 1.0))
				y := B.y + D.x * W * (2.0 * vj - 1.0)
				P, N := sample_torso_front(rows, sx, x, y, 0.0)
				E_z := math.sin(math.PI * u) * math.sin(math.PI * q)
				lift := 0.0055 + 0.00105 * math.sin(math.PI * q) + 0.00024 * E_z * math.cos(10.0 * math.PI * q + 1.2 * math.sin(math.TAU * u)) + ((side_s > 0) ? f32(0.006) : f32(0.0))
				zg[i][j] = P + N * lift
				zn[i][j] = N
				vc_z := scale_rgb(cream, 0.975 + 0.025 * math.cos(10.0 * math.PI * q) + 0.033 * math.sin(math.PI * q))
				vc_z.w = MAT_MATTE
				zc_g[i][j] = vc_z
			}
			wpts[i] = zg[i][NZ] + zn[i][NZ] * 0.0010
			wrad[i] = 0.00115
			wcol[i] = trim
			spts[i] = zg[i][1] + zn[i][1] * 0.00045
			srad[i] = 0.00064
			scol[i] = selv_c
		}
		zb := u32(len(m.verts))
		for i in 0 ..= NU {
			for j in 0 ..= NZ {
				du := zg[min(i + 1, NU)][j] - zg[max(i - 1, 0)][j]
				dv := zg[i][min(j + 1, NZ)] - zg[i][max(j - 1, 0)]
				nv := safe_norm(vec3_cross(du, dv), zn[i][j])
				if mesh_dot(nv, zn[i][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{zg[i][j], nv, zc_g[i][j], {f32(j) / f32(NZ), f32(i) / f32(NU)}})
			}
		}
		zst := u32(NZ + 1)
		for i in 0 ..< NU {
			for j in 0 ..< NZ {
				a := zb + u32(i) * zst + u32(j)
				b := a + 1
				c := a + zst + 1
				d := a + zst
				emit_indexed_tri_out(m, a, b, c, 1e-20)
				emit_indexed_tri_out(m, a, c, d, 1e-20)
			}
		}
		add_clean_tube_polyline(m, wpts, wrad, wcol, 8, false, true, {0, 0, 1})
		add_clean_tube_polyline(m, spts, srad, scol, 8, false, true, {0, 0, 1})
	}

	// Pass-5 cloud-scroll jacquard embroidered lower vest hem band (384x24 + twin 384x8 couching tubes, Agent 011)!
	HN :: 384
	HR :: 24
	y_lo := seated ? f32(0.700) : f32(0.944)
	y_hi := seated ? f32(0.732) : f32(0.984)
	slate_h := Vec4{0.176, 0.267, 0.382, MAT_MATTE}
	yarn_h  := Vec4{0.527, 0.637, 0.682, MAT_MATTE}
	nr := len(rows)
	hg := make([][HN]Vec3, HR + 1)
	defer delete(hg)
	hc := make([][HN]Vec4, HR + 1)
	defer delete(hc)
	hn_r := make([][HN]Vec3, HR + 1)
	defer delete(hn_r)
	for j in 0 ..= HR {
		t := f32(j) / f32(HR)
		y := lerp_f32(y_lo, y_hi, t)
		rx, rz, zc := rows[0][1], rows[0][2], rows[0][3]
		if y >= rows[nr - 1][0] {
			rx, rz, zc = rows[nr - 1][1], rows[nr - 1][2], rows[nr - 1][3]
		} else {
			for k in 0 ..< nr - 1 {
				if y >= rows[k][0] && y <= rows[k + 1][0] {
					f := (y - rows[k][0]) / max(rows[k + 1][0] - rows[k][0], f32(1e-5))
					rx = lerp_f32(rows[k][1], rows[k + 1][1], f)
					rz = lerp_f32(rows[k][2], rows[k + 1][2], f)
					zc = lerp_f32(rows[k][3], rows[k + 1][3], f)
					break
				}
			}
		}
		g_env := math.sin(math.PI * t)
		g_env *= g_env
		for i in 0 ..< HN {
			a := math.TAU * f32(i) / f32(HN)
			sa, ca := math.sin(a), math.cos(a)
			R := Vec3{sx * rx * sa, 0, rz * ca}
			N := safe_norm({sa / max(sx * rx, 0.02), 0, ca / max(rz, 0.02)}, {sa, 0, ca})
			h_cl := 16.0 * a + 1.35 * math.sin(math.TAU * t)
			cloud := math.cos(h_cl) + 0.32 * math.cos(2.0 * h_cl - math.TAU * t)
			lift := 0.006 + 0.00085 * g_env * cloud + 0.00043 * math.cos(4.0 * math.PI * t) + 0.00012 * g_env * math.cos(96.0 * a + 12.0 * math.PI * t)
			hg[j][i] = Vec3{0, y, zc} + R + N * lift
			hn_r[j][i] = N
			vc := mix_rgb(slate_h, yarn_h, 0.08 + 0.42 * g_env * max(f32(0.0), cloud))
			vc.w = MAT_MATTE
			hc[j][i] = vc
		}
	}
	hb := u32(len(m.verts))
	for j in 0 ..= HR {
		for i in 0 ..< HN {
			da := hg[j][(i + 1) % HN] - hg[j][(i + HN - 1) % HN]
			dy := hg[min(j + 1, HR)][i] - hg[max(j - 1, 0)][i]
			nv := safe_norm(vec3_cross(da, dy), hn_r[j][i])
			if mesh_dot(nv, hn_r[j][i]) < 0 { nv = -nv }
			append(&m.verts, Vertex3D{hg[j][i], nv, hc[j][i], {f32(i) / f32(HN), f32(j) / f32(HR)}})
		}
	}
	for j in 0 ..< HR {
		r0 := hb + u32(j * HN)
		r1 := hb + u32((j + 1) * HN)
		for i in 0 ..< HN {
			inext := (i + 1) % HN
			emit_indexed_tri_out(m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-20)
			emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-20)
		}
	}
	// Twin closed jacquard couching cords bordering the cloud-scroll hem (384x8 each)
	cpts := make([]Vec3, HN, context.temp_allocator)
	crad := make([]f32, HN, context.temp_allocator)
	ccol := make([]Vec4, HN, context.temp_allocator)
	for j_c in ([2]int{2, 22}) {
		for i in 0 ..< HN {
			cpts[i] = hg[j_c][i] + hn_r[j_c][i] * 0.00038
			crad[i] = 0.00057
			ccol[i] = yarn_h
		}
		add_clean_tube_polyline(m, cpts, crad, ccol, 8, true, false, {0, 1, 0})
	}
}

// Pass-4 deeply carved celadon jade yupei bi-disc (160x40 periodic relief torus, Agent 012)!
@(private="file")
z1_add_carved_yupei :: proc(m: ^Mesh_Data, center: Vec3, R, r: f32) {
	celadon := Vec4{0.285, 0.625, 0.486, MAT_GLAZED}
	YU_A :: 160
	YU_B :: 40
	yp := make([][YU_B]Vec3, YU_A, context.temp_allocator)
	yl := make([][YU_B]Vec3, YU_A, context.temp_allocator)
	yc := make([][YU_B]Vec4, YU_A, context.temp_allocator)
	for i in 0 ..< YU_A {
		a := math.TAU * f32(i) / f32(YU_A)
		E := Vec3{math.cos(a), math.sin(a), 0.0}
		for j in 0 ..< YU_B {
			b := math.TAU * f32(j) / f32(YU_B)
			sb, cb := math.sin(b), math.cos(b)
			L := E * cb + Vec3{0, 0, sb}
			g_rel := math.pow(max(f32(0.0), sb), 4.0)
			h := 16.0 * a + 1.65 * cb
			g0 := 0.5 + 0.5 * math.cos(h)
			groove := g0 * g0 * g0
			rho := r + g_rel * (0.00036 * math.cos(2.0 * h) - 0.00142 * groove)
			yp[i][j] = center + E * R + L * rho
			yl[i][j] = L
			vc := scale_rgb(celadon, 1.0 + 0.055 * g_rel * math.cos(2.0 * h) - 0.17 * g_rel * groove)
			vc.w = MAT_GLAZED
			yc[i][j] = vc
		}
	}
	yb := u32(len(m.verts))
	for i in 0 ..< YU_A {
		ip := (i + YU_A - 1) % YU_A
		inext := (i + 1) % YU_A
		for j in 0 ..< YU_B {
			jp := (j + YU_B - 1) % YU_B
			jn := (j + 1) % YU_B
			da := yp[inext][j] - yp[ip][j]
			db := yp[i][jn] - yp[i][jp]
			nv := safe_norm(vec3_cross(da, db), yl[i][j])
			if mesh_dot(nv, yl[i][j]) < 0 { nv = -nv }
			append(&m.verts, Vertex3D{yp[i][j], nv, yc[i][j], {f32(i) / f32(YU_A), f32(j) / f32(YU_B)}})
		}
	}
	for i in 0 ..< YU_A {
		inext := (i + 1) % YU_A
		r0 := yb + u32(i * YU_B)
		r1 := yb + u32(inext * YU_B)
		for j in 0 ..< YU_B {
			jn := (j + 1) % YU_B
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
		}
	}
}


// =========================================================================
// 4E. HEROIC TAILORED CHANGSHAN & ALL 5 MID-QING TRAVELER CLASSES
// =========================================================================
@(private="file")
add_tailored_changshan :: proc(
	m: ^Mesh_Data,
	robe, sash, trim: Vec4,
	style: string,
	is_official := false,
	skip_official_hip_props := false,
) {
	ivory   := Vec4{0.89, 0.83, 0.68, MAT_MATTE}
	leather := Vec4{0.25, 0.14, 0.085, MAT_MATTE}
	hide_lt := Vec4{0.44, 0.27, 0.145, MAT_MATTE}
	brass   := Vec4{0.79, 0.56, 0.24, MAT_GLAZED}
	jade    := Vec4{0.28, 0.62, 0.47, MAT_GLAZED}
	cord    := Vec4{0.62, 0.15, 0.10, MAT_MATTE}
	trouser := Vec4{0.11, 0.145, 0.185, MAT_MATTE}
	vest    := Vec4{max(robe.x * 0.66, 0.05), max(robe.y * 0.68, 0.06), max(robe.z * 0.72, 0.07), MAT_MATTE}
	hemp    := Vec4{0.66, 0.51, 0.30, MAT_MATTE}
	rope    := Vec4{0.48, 0.34, 0.19, MAT_MATTE}
	oxblood := Vec4{0.46, 0.15, 0.10, MAT_MATTE}

	sx: f32 = 1.00
	switch style {
	case "scholar":  sx = 0.95
	case "monk":     sx = 1.03
	case "official": sx = 1.08
	case "douli":    sx = 1.05
	}
	if is_official {
		sx = 1.08
	}

	// 1. Compact woolen trouser pelvis core (y = 0.565..0.840) for clean leg separation
	pelvis_rows := [3][4]f32{
		{0.565, 0.160, 0.118, 0.000},
		{0.700, 0.176, 0.132, 0.000},
		{0.840, 0.174, 0.130, 0.000},
	}
	add_cloth_loft(m, {0, 0, 0}, pelvis_rows[:], 24, 6.0, 0.0018, trouser, true, true, 1.0)

	// 2. Heroic V-tapered sculpted torso core (24-seg travelers, 32-seg Hero Lao Gu!)
	torso_rows := [7][4]f32{
		{0.780, 0.184, 0.134, 0.000},
		{0.885, 0.166, 0.122, 0.002},
		{1.015, 0.184, 0.135, 0.006},
		{1.165, 0.222, 0.154, 0.010},
		{1.275, 0.244, 0.150, 0.004},
		{1.348, 0.180, 0.118, 0.000},
		{1.388, 0.102, 0.094, 0.000},
	}
	torso_segs := (style == "merchant") ? 32 : 24
	add_cloth_loft(m, {0, 0, 0}, torso_rows[:], torso_segs, 9.0, 0.0032, robe, true, true, sx)

	// 3. Carved open-throat standing Mandarin collar + cream linen inner peek + stitched piping!
	piping_c := (style == "merchant" || is_official || style == "official") ? brass : scale_rgb(sash, 1.28)
	add_mandarin_collar(m, {0, 1.356, 0}, sash, ivory, piping_c, brass, 1.0)

	// 4. Cinched thick weathered leather & cloth waist belt (y = 0.855..0.955) + chamfered open brass buckle!
	belt_sash_rows := [3][4]f32{
		{0.840, 0.186, 0.140, 0.002},
		{0.896, 0.182, 0.138, 0.002},
		{0.955, 0.188, 0.142, 0.003},
	}
	sash_v0 := len(m.verts)
	add_cloth_loft(m, {0, 0, 0}, belt_sash_rows[:], 32, 6.0, 0.0015, sash, true, true, sx)
	// Waist belt contact shadow AO along upper & lower leather belt edges (Recipe 019)
	for vi in sash_v0 ..< len(m.verts) {
		v := &m.verts[vi]
		lo := (v.pos.y - 0.862) / 0.024
		hi := (v.pos.y - 0.942) / 0.022
		a_w := 0.115 * math.exp(-lo * lo) + 0.082 * math.exp(-hi * hi)
		v.color = char_ao(v.color, a_w, -3.2 * a_w)
	}

	belt_col := (style == "monk") ? oxblood : leather
	belt_rows := [4][4]f32{
		{0.862, 0.194, 0.146, 0.004},
		{0.876, 0.200, 0.152, 0.005},
		{0.928, 0.200, 0.152, 0.005},
		{0.942, 0.194, 0.146, 0.004},
	}
	add_cloth_loft(m, {0, 0, 0}, belt_rows[:], 32, 0.0, 0.0, belt_col, true, true, sx)
	if style != "monk" {
		add_chamfered_buckle(m, {0, 0.902, 0.160}, 0.048, 0.033, 0.012, 1.0, brass)
	}

	// 5. Class-Specific Layered Upper Garments, Dajin Lapels, Frogs, Coat Tails & Waist Props!
	if is_official || style == "official" {
		// QING CEREMONIAL SURCOAT (BUFU): broad shoulder mantle, sculpted embroidered crane buzi & flared skirts
		edge := Vec4{0.065, 0.095, 0.155, MAT_MATTE}
		red  := Vec4{0.70, 0.14, 0.09, MAT_MATTE}
		mantle_rows := [4][4]f32{
			{1.195, 0.278, 0.172, 0.004},
			{1.250, 0.292, 0.174, 0.004},
			{1.318, 0.236, 0.148, 0.002},
			{1.372, 0.118, 0.106, 0.000},
		}
		add_cloth_loft(m, {0, 0, 0}, mantle_rows[:], 28, 8.0, 0.0025, edge, true, true, sx)
		trim_rows := [2][4]f32{
			{1.186, 0.284, 0.176, 0.004},
			{1.206, 0.286, 0.177, 0.004},
		}
		add_cloth_loft(m, {0, 0, 0}, trim_rows[:], 28, 0.0, 0.0, sash, false, false, sx)

		// Twin closed gilt brocade piping cords along official mantle edge (112x8, Recipe 008)!
		gilt_g := Vec4{0.84, 0.60, 0.25, MAT_GLAZED}
		gilt_h := Vec4{0.98, 0.79, 0.39, MAT_GLAZED}
		for k in 0 ..< 2 {
			t_c := 0.12 + 0.76 * f32(k)
			y_c := 1.186 + 0.020 * t_c
			rx_c := (0.284 + 0.002 * t_c) * sx
			rz_c := 0.176 + 0.001 * t_c
			r_cord: f32 = (k == 0) ? 0.00145 : 0.00110
			c_cord := (k == 0) ? gilt_g : gilt_h
			cpts: [112]Vec3
			crad: [112]f32
			ccol: [112]Vec4
			for j in 0 ..< 28 {
				a0 := math.TAU * f32(j) / 28.0
				a1 := math.TAU * f32(j + 1) / 28.0
				e0 := Vec3{rx_c * math.sin(a0), y_c, 0.004 + rz_c * math.cos(a0)}
				e1 := Vec3{rx_c * math.sin(a1), y_c, 0.004 + rz_c * math.cos(a1)}
				for q in 0 ..< 4 {
					idx := j * 4 + q
					p_c := lerp_vec3(e0, e1, f32(q) / 4.0)
					en := safe_norm({p_c.x / (rx_c * rx_c), 0.0, (p_c.z - 0.004) / (rz_c * rz_c)}, {0, 0, 1})
					cpts[idx] = p_c + en * 0.00065
					crad[idx] = r_cord
					ccol[idx] = c_cord
				}
			}
			add_clean_tube_polyline(m, cpts[:], crad[:], ccol[:], 8, true, false, {0, 1, 0})
		}

		// Sculpted embroidered Mandarin chest rank-square (buzi) with 3D crane, clouds, sun & waves!
		add_buzi_rank_square(m, {0, 1.116, 0.168}, 0.106, 0.104, brass, edge, ivory, red, jade)

		// Pass-4 curved brass-studded Qing official belt plaques (yudai, 12 curved jade-inlaid plaques x 4 brass studs, Agent 013)!
		{
			jade_p := Vec4{0.215, 0.405, 0.335, MAT_GLAZED}
			stud_g := Vec4{0.98, 0.79, 0.39, MAT_GLAZED}
			eval_belt_pt :: proc(sx, a, y: f32) -> (p, n: Vec3) {
				p = {0.200 * sx * math.sin(a), y, 0.005 + 0.152 * math.cos(a)}
				n = safe_norm({math.sin(a) / (0.200 * sx), 0.0, math.cos(a) / 0.152}, {0, 0, 1})
				return
			}
			sec_yl := [4][2]f32{{0.882, 0.0003}, {0.885, 0.0038}, {0.919, 0.0038}, {0.922, 0.0003}}
			for pi in 2 ..= 13 {
				a_c := math.TAU * f32(pi) / 16.0
				pg_y: [4][9]Vec3
				pn_y: [4][9]Vec3
				for k in 0 ..= 8 {
					a := a_c - 0.139 + 0.278 * f32(k) / 8.0
					for ri in 0 ..< 4 {
						bp, bn := eval_belt_pt(sx, a, sec_yl[ri][0])
						pg_y[ri][k] = bp + bn * sec_yl[ri][1]
						pn_y[ri][k] = bn
					}
				}
				// Lower brass bevel, jade center face, upper brass bevel (split normals per strip)
				for ri in 0 ..< 3 {
					col_s := (ri == 1) ? jade_p : brass
					for k in 0 ..< 8 {
						emit_quad_flat_out(m, pg_y[ri][k], pg_y[ri][k + 1], pg_y[ri + 1][k + 1], pg_y[ri + 1][k], pn_y[ri][k] + pn_y[ri + 1][k + 1], col_s)
					}
				}
				// Close left & right beveled plaque end caps
				for ei in ([2]int{0, 8}) {
					t_dir := Vec3{math.cos(a_c), 0, -math.sin(a_c)} * ((ei == 0) ? f32(-1) : f32(1))
					emit_quad_flat_out(m, pg_y[0][ei], pg_y[1][ei], pg_y[2][ei], pg_y[3][ei], t_dir + pn_y[1][ei] * 0.2, brass)
				}
				// 4 raised tapered 10-gon brass corner studs per plaque
				for da_s in ([2]f32{-0.102, 0.102}) {
					for y_s in ([2]f32{0.891, 0.913}) {
						sp, sn := eval_belt_pt(sx, a_c + da_s, y_s)
						add_clean_tube_seg(m, sp + sn * 0.0034, sp + sn * 0.0064, 0.0032, 0.0021, 10, stud_g, stud_g, false, true)
					}
				}
				// Pass-5 16-facet domed jade cabochon + closed 36x8 gilt bezel on every yudai plaque (Agent 012)
				{
					jade_cab := Vec4{0.24, 0.57, 0.43, MAT_GLAZED}
					jade_hi  := scale_rgb(jade_cab, 1.13)
					jade_hi.w = MAT_GLAZED
					cab_rings := [4][3]f32{{0.077, 0.009, 0.00365}, {0.069, 0.008, 0.00530}, {0.046, 0.005, 0.00680}, {0.022, 0.0025, 0.00750}}
					c_pos: [4][16]Vec3
					c_nrm: [4][16]Vec3
					for ri in 0 ..< 4 {
						for j in 0 ..< 16 {
							ang := math.TAU * f32(j) / 16.0
							bp, bn := eval_belt_pt(sx, a_c + cab_rings[ri][0] * math.cos(ang), 0.902 + cab_rings[ri][1] * math.sin(ang))
							c_pos[ri][j] = bp + bn * cab_rings[ri][2]
							c_nrm[ri][j] = bn
						}
					}
					for ri in 0 ..< 3 {
						for j in 0 ..< 16 {
							jn := (j + 1) % 16
							vc_j := ((ri + j) % 2 == 0) ? jade_cab : jade_hi
							emit_quad_flat_out(m, c_pos[ri][j], c_pos[ri][jn], c_pos[ri + 1][jn], c_pos[ri + 1][j], c_nrm[ri][j], vc_j)
						}
					}
					cp_ctr, cn_ctr := eval_belt_pt(sx, a_c, 0.902)
					cab_apex := cp_ctr + cn_ctr * 0.0077
					for j in 0 ..< 16 {
						jn := (j + 1) % 16
						vc_j := (j % 2 == 0) ? jade_cab : jade_hi
						emit_tri_flat_out(m, cab_apex, c_pos[3][j], c_pos[3][jn], cn_ctr, vc_j)
					}
					bz_pts: [36]Vec3
					bz_rad: [36]f32
					bz_col: [36]Vec4
					for j in 0 ..< 36 {
						ang := math.TAU * f32(j) / 36.0
						bp, bn := eval_belt_pt(sx, a_c + 0.080 * math.cos(ang), 0.902 + 0.0096 * math.sin(ang))
						bz_pts[j] = bp + bn * 0.00425
						bz_rad[j] = 0.00072
						bz_col[j] = stud_g
					}
					add_clean_tube_polyline(m, bz_pts[:], bz_rad[:], bz_col[:], 8, true, false, cn_ctr)
				}
			}
		}

		// Ceremonial split pleated skirt panels + beveled hip flaps
		add_split_robe_panel(m,  1.0, sx, robe, brass, 0.45)
		add_split_robe_panel(m, -1.0, sx, robe, edge,  0.45)
		for s in ([2]f32{-1.0, 1.0}) {
			add_beveled_box(m, {s * 0.215 * sx, 0.720, 0.0}, {0.040, 0.270, 0.220}, 0, 0.005, edge)
		}

		if !skip_official_hip_props {
			// Magistrate tally tablet (lingpai) at right hip & vermilion seal case at left hip
			add_beveled_box(m, {0.176 * sx, 0.870, 0.142}, {0.056, 0.184, 0.018}, 0, 0.003, leather)
			add_box_rot(m, { 0.184 * sx, 0.922, 0.154}, {0.030, 0.034, 0.008}, 0, 0, -0.16, red)
			add_beveled_box(m, {-0.175 * sx, 0.815, 0.132}, {0.096, 0.118, 0.056}, -0.28, 0.005, red)
			add_box_rot(m, {-0.182 * sx, 0.815, 0.162}, {0.054, 0.072, 0.008}, 0, -0.28, -0.06, ivory)
		}
		return
	}

	switch style {
	case "douli":
		// MOUNTAIN PORTER / MULETEER (Old Iron-Back Gao): Pass-4 diamond-quilted padded hemp vest (beixin),
		// historical wooden T-shaped tea-porter resting crutch (dingzi) hooked across lower back,
		// diagonal dajin lapel, 40x60 riveted brass-studded leather shoulder wear pads, draped cotton towel & pouch (Agent 011)!
		vest_rows := [4][4]f32{
			{0.945, 0.194, 0.144, 0.004},
			{1.145, 0.236, 0.162, 0.008},
			{1.275, 0.262, 0.160, 0.004},
			{1.368, 0.118, 0.104, 0.000},
		}
		// Dedicated 96x64 diamond-quilted padded hemp vest loft replacing 24-sector vest loft
		{
			VN :: 96
			VR :: 64
			v_spans := [3]int{30, 20, 14} // sums to 64
			vg := make([][VN]Vec3, VR + 1, context.temp_allocator)
			vc_g := make([][VN]Vec4, VR + 1, context.temp_allocator)
			v_cz := make([]f32, VR + 1, context.temp_allocator)
			v_y  := make([]f32, VR + 1, context.temp_allocator)
			row_idx := 0
			for sp in 0 ..< 3 {
				n_st := v_spans[sp]
				end_k := (sp == 2) ? n_st : (n_st - 1)
				for kk in 0 ..= end_k {
					f := f32(kk) / f32(n_st)
					y  := lerp_f32(vest_rows[sp][0], vest_rows[sp + 1][0], f)
					rx := lerp_f32(vest_rows[sp][1], vest_rows[sp + 1][1], f)
					rz := lerp_f32(vest_rows[sp][2], vest_rows[sp + 1][2], f)
					cz := lerp_f32(vest_rows[sp][3], vest_rows[sp + 1][3], f)
					v_y[row_idx]  = y
					v_cz[row_idx] = cz
					h := clamp((y - 0.945) / 0.423, f32(0.0), f32(1.0))
					env := smoothstep(0.0, 0.055, min(h, 1.0 - h))
					for j in 0 ..< VN {
						a := math.TAU * f32(j) / f32(VN)
						fl := 0.0028 * (0.35 + 0.65 * math.sin(math.PI * h)) * (math.sin(8.0 * a + 2.2 * y) + 0.30 * math.cos(14.0 * a - 1.4 * y))
						U_q := 8.0 * a / math.TAU
						V_q := 5.0 * h
						s1 := math.sin(math.PI * (U_q + V_q))
						s2 := math.sin(math.PI * (U_q - V_q))
						Q := s1 * s1 * s2 * s2
						rel := 0.0038 * Q * env
						vg[row_idx][j] = {(rx * sx + fl + rel) * math.sin(a), y, cz + (rz + fl + rel) * math.cos(a)}
						col_v := scale_rgb(vest, 0.86 + 0.20 * Q + 0.025 * math.cos(32.0 * a + 17.0 * h))
						col_v.w = MAT_MATTE
						vc_g[row_idx][j] = col_v
					}
					row_idx += 1
				}
			}
			vb := u32(len(m.verts))
			for r in 0 ..= VR {
				r0 := max(r - 1, 0)
				r1 := min(r + 1, VR)
				c_row := Vec3{0, v_y[r], v_cz[r]}
				for j in 0 ..< VN {
					da := vg[r][(j + 1) % VN] - vg[r][(j + VN - 1) % VN]
					dy := vg[r1][j] - vg[r0][j]
					out_r := safe_norm(vg[r][j] - c_row, {0, 0, 1})
					nv := safe_norm(vec3_cross(da, dy), out_r)
					if mesh_dot(nv, out_r) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{vg[r][j], nv, vc_g[r][j], {f32(j) / f32(VN), f32(r) / f32(VR)}})
				}
			}
			for r in 0 ..< VR {
				row0 := vb + u32(r * VN)
				row1 := vb + u32((r + 1) * VN)
				for j in 0 ..< VN {
					jn := (j + 1) % VN
					emit_indexed_tri_out(m, row0 + u32(j), row0 + u32(jn), row1 + u32(jn), 1e-20)
					emit_indexed_tri_out(m, row0 + u32(j), row1 + u32(jn), row1 + u32(j), 1e-20)
				}
			}
			// Flat bottom & top vest caps
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : VR
				ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
				cc := scale_rgb(vest, (end_k == 0) ? 0.86 : 1.04)
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{{0, v_y[ri], v_cz[ri]}, {0, ny, 0}, cc, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< VN {
					append(&m.verts, Vertex3D{vg[ri][j], {0, ny, 0}, cc, {0.5, 0.5}})
				}
				for j in 0 ..< VN {
					jn := (j + 1) % VN
					if end_k == 0 {
						emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-20)
					} else {
						emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-20)
					}
				}
			}
		}

		// Historical wooden T-shaped tea-porter resting crutch (DINGZI) hooked cleanly across Gao's lower back!
		{
			// Compact hemp pack backing (48x16 rounded elliptical loft)
			bk_rows := [4][4]f32{
				{0.936, 0.132, 0.034, -0.132},
				{0.954, 0.158, 0.046, -0.139},
				{1.158, 0.166, 0.048, -0.143},
				{1.182, 0.138, 0.036, -0.140},
			}
			add_cloth_loft(m, {0, 0, 0}, bk_rows[:], 48, 6.0, 0.0012, hemp, true, true, 1.0)

			// Pass-5 Hardwood dingzi shaft (152x32 organic grain sweep) + forged iron stepped bottom ferrule (12x32)
			// + T-saddle (40x24) with twin fitted wrapped leather grip sleeves (96x40 each, Agent 008)!
			A_dz := Vec3{-0.178, 0.951, -0.207}
			B_dz := Vec3{ 0.154, 1.143, -0.207}
			D_dz := safe_norm(B_dz - A_dz, {1, 0, 0})
			E_dz := Vec3{-D_dz.y, D_dz.x, 0.0}
			F_dz := Vec3{0.0, 0.0, 1.0}
			wood_dz := Vec4{0.365, 0.196, 0.082, MAT_WOOD}
			iron_dz := Vec4{0.185, 0.165, 0.142, MAT_MATTE}

			// Shaft (152x32)
			DS_L :: 152
			DS_R :: 32
			dg := make([][DS_R]Vec3, DS_L + 1, context.temp_allocator)
			dc := make([][DS_R]Vec4, DS_L + 1, context.temp_allocator)
			dr_v := make([][DS_R]Vec3, DS_L + 1, context.temp_allocator)
			for i in 0 ..= DS_L {
				t := f32(i) / f32(DS_L)
				C := lerp_vec3(A_dz, B_dz, t) + E_dz * (0.002 * math.sin(math.PI * t))
				t8 := t * t; t8 = t8 * t8; t8 = t8 * t8
				r_b := 0.0105 + 0.0035 * t + 0.0018 * t8
				for j in 0 ..< DS_R {
					a := math.TAU * f32(j) / f32(DS_R)
					rad_d := E_dz * math.cos(a) + F_dz * math.sin(a)
					r := r_b * (1.0 + 0.022 * math.cos(5.0 * a + 3.0 * t) + 0.008 * math.cos(11.0 * a - 17.0 * t))
					dg[i][j] = C + rad_d * r
					dr_v[i][j] = rad_d
					wc := scale_rgb(wood_dz, 0.93 + 0.055 * math.cos(7.0 * a + 13.0 * t) + 0.025 * math.cos(11.0 * a - 17.0 * t))
					wc.w = MAT_WOOD
					dc[i][j] = wc
				}
			}
			db := u32(len(m.verts))
			for i in 0 ..= DS_L {
				for j in 0 ..< DS_R {
					da := dg[i][(j + 1) % DS_R] - dg[i][(j + DS_R - 1) % DS_R]
					dt := dg[min(i + 1, DS_L)][j] - dg[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), dr_v[i][j])
					if mesh_dot(nv, dr_v[i][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{dg[i][j], nv, dc[i][j], {f32(j) / f32(DS_R), f32(i) / f32(DS_L)}})
				}
			}
			for i in 0 ..< DS_L {
				r0 := db + u32(i * DS_R)
				r1 := db + u32((i + 1) * DS_R)
				for j in 0 ..< DS_R {
					jn := (j + 1) % DS_R
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			// Weathered forged iron bottom ferrule (12x32 stepped indexed loft sealing shaft tip A_dz)
			{
				fer_prof := [13][2]f32{
					{-0.003, 0.0098}, {-0.002, 0.0120}, {0.000, 0.0126}, {0.003, 0.0126},
					{ 0.005, 0.0119}, { 0.009, 0.0119}, {0.012, 0.0123}, {0.015, 0.0123},
					{ 0.018, 0.0118}, { 0.025, 0.0120}, {0.028, 0.0130}, {0.031, 0.0130},
					{ 0.032, 0.0124},
				}
				fg_ir: [13][DS_R]Vec3
				fr_ir: [13][DS_R]Vec3
				fc_ir: [13]Vec4
				for ri in 0 ..< 13 {
					s_ax := fer_prof[ri][0]
					r_ax := fer_prof[ri][1]
					sh_f: f32 = 1.0
					if ri == 2 || ri == 3 || ri == 10 || ri == 11 {
						sh_f = 1.28
					} else if ri == 4 || ri == 5 || ri == 8 {
						sh_f = 0.78
					}
					fc_ir[ri] = scale_rgb(iron_dz, sh_f)
					fc_ir[ri].w = MAT_MATTE
					for j in 0 ..< DS_R {
						a := math.TAU * f32(j) / f32(DS_R)
						rad_d := E_dz * math.cos(a) + F_dz * math.sin(a)
						r_f := r_ax * (1.0 + 0.012 * math.cos(8.0 * a + 41.0 * s_ax))
						fg_ir[ri][j] = A_dz + D_dz * s_ax + rad_d * r_f
						fr_ir[ri][j] = rad_d
					}
				}
				fb_ir := u32(len(m.verts))
				for ri in 0 ..< 13 {
					for j in 0 ..< DS_R {
						da := fg_ir[ri][(j + 1) % DS_R] - fg_ir[ri][(j + DS_R - 1) % DS_R]
						ds := fg_ir[min(ri + 1, 12)][j] - fg_ir[max(ri - 1, 0)][j]
						nv := safe_norm(vec3_cross(da, ds), fr_ir[ri][j])
						if mesh_dot(nv, fr_ir[ri][j]) < 0 { nv = -nv }
						append(&m.verts, Vertex3D{fg_ir[ri][j], nv, fc_ir[ri], {f32(j) / f32(DS_R), f32(ri) / 12.0}})
					}
				}
				for ri in 0 ..< 12 {
					r0 := fb_ir + u32(ri * DS_R)
					r1 := fb_ir + u32((ri + 1) * DS_R)
					for j in 0 ..< DS_R {
						jn := (j + 1) % DS_R
						emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
						emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
					}
				}
				// Dedicated flat ground face cap at s = -0.003 (N = -D_dz)
				gc_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{A_dz - D_dz * 0.003, -D_dz, fc_ir[0], {0.5, 0.5}})
				grim := u32(len(m.verts))
				for j in 0 ..< DS_R {
					append(&m.verts, Vertex3D{fg_ir[0][j], -D_dz, fc_ir[0], {0.5, 0.5}})
				}
				for j in 0 ..< DS_R {
					jn := (j + 1) % DS_R
					emit_indexed_tri_out(m, gc_idx, grim + u32(jn), grim + u32(j), 1e-22)
				}
			}

			// Sculpted T-saddle crosspiece at B_dz (40x24 elliptical hardwood bar)
			TS_L :: 40
			TS_R :: 24
			tg := make([][TS_R]Vec3, TS_L + 1, context.temp_allocator)
			tc := make([][TS_R]Vec4, TS_L + 1, context.temp_allocator)
			tr_v := make([][TS_R]Vec3, TS_L + 1, context.temp_allocator)
			t_ctr: [TS_L + 1]Vec3
			for i in 0 ..= TS_L {
				t := f32(i) / f32(TS_L)
				C := B_dz + E_dz * (0.172 * (t - 0.5)) + D_dz * (0.004 * math.cos(math.TAU * t))
				t_ctr[i] = C
				sw := 0.92 + 0.08 * math.cos(math.TAU * t)
				r_d := 0.017 * sw
				r_f := 0.014 * sw
				for j in 0 ..< TS_R {
					a := math.TAU * f32(j) / f32(TS_R)
					ca, sa := math.cos(a), math.sin(a)
					tg[i][j] = C + D_dz * (r_d * ca) + F_dz * (r_f * sa)
					tr_v[i][j] = safe_norm(D_dz * (ca / r_d) + F_dz * (sa / r_f), D_dz * ca + F_dz * sa)
					wc := scale_rgb(wood_dz, 0.94 + 0.06 * math.cos(7.0 * a + 13.0 * t))
					wc.w = MAT_WOOD
					tc[i][j] = wc
				}
			}
			tb := u32(len(m.verts))
			for i in 0 ..= TS_L {
				for j in 0 ..< TS_R {
					da := tg[i][(j + 1) % TS_R] - tg[i][(j + TS_R - 1) % TS_R]
					dt := tg[min(i + 1, TS_L)][j] - tg[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), tr_v[i][j])
					if mesh_dot(nv, tr_v[i][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{tg[i][j], nv, tc[i][j], {f32(j) / f32(TS_R), f32(i) / f32(TS_L)}})
				}
			}
			for i in 0 ..< TS_L {
				r0 := tb + u32(i * TS_R)
				r1 := tb + u32((i + 1) * TS_R)
				for j in 0 ..< TS_R {
					jn := (j + 1) % TS_R
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : TS_L
				cn := (end_k == 0) ? -E_dz : E_dz
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{t_ctr[ri], cn, wood_dz, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< TS_R {
					append(&m.verts, Vertex3D{tg[ri][j], cn, wood_dz, {0.5, 0.5}})
				}
				for j in 0 ..< TS_R {
					jn := (j + 1) % TS_R
					emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
				}
			}
			// Two fitted wrapped leather grip sleeves on the T-saddle (96x40 each, 6 helical windings, Agent 008)
			{
				LG_L :: 96
				LG_R :: 40
				lg_g := make([][LG_R]Vec3, LG_L + 1, context.temp_allocator)
				lg_r := make([][LG_R]Vec3, LG_L + 1, context.temp_allocator)
				lg_c := make([][LG_R]Vec4, LG_L + 1, context.temp_allocator)
				t_starts := [2]f32{0.055, 0.610}
				for t_s in t_starts {
					for i in 0 ..= LG_L {
						q := f32(i) / f32(LG_L)
						t := t_s + 0.335 * q
						C := B_dz + E_dz * (0.172 * (t - 0.5)) + D_dz * (0.004 * math.cos(math.TAU * t))
						sw := 0.92 + 0.08 * math.cos(math.TAU * t)
						end_taper := min(f32(i) / 3.0, f32(LG_L - i) / 3.0)
						end_w := clamp(end_taper, f32(0.0), f32(1.0))
						for j in 0 ..< LG_R {
							a := math.TAU * f32(j) / f32(LG_R)
							ca, sa := math.cos(a), math.sin(a)
							h_raw := 0.00115 + 0.00032 * math.cos(a - 6.0 * math.TAU * q) + 0.00012 * math.cos(3.0 * a + 11.0 * q)
							h_l := lerp_f32(-0.0003, h_raw, end_w)
							rd_l := 0.017 * sw + h_l
							rf_l := 0.014 * sw + h_l
							lg_g[i][j] = C + D_dz * (rd_l * ca) + F_dz * (rf_l * sa)
							lg_r[i][j] = safe_norm(D_dz * (ca / rd_l) + F_dz * (sa / rf_l), D_dz * ca + F_dz * sa)
							vc_l := mix_rgb(leather, hide_lt, 0.35 + 0.25 * math.cos(a - 6.0 * math.TAU * q))
							vc_l.w = MAT_MATTE
							lg_c[i][j] = vc_l
						}
					}
					lgb := u32(len(m.verts))
					for i in 0 ..= LG_L {
						for j in 0 ..< LG_R {
							da := lg_g[i][(j + 1) % LG_R] - lg_g[i][(j + LG_R - 1) % LG_R]
							dt := lg_g[min(i + 1, LG_L)][j] - lg_g[max(i - 1, 0)][j]
							nv := safe_norm(vec3_cross(da, dt), lg_r[i][j])
							if mesh_dot(nv, lg_r[i][j]) < 0 { nv = -nv }
							append(&m.verts, Vertex3D{lg_g[i][j], nv, lg_c[i][j], {f32(j) / f32(LG_R), f32(i) / f32(LG_L)}})
						}
					}
					for i in 0 ..< LG_L {
						r0 := lgb + u32(i * LG_R)
						r1 := lgb + u32((i + 1) * LG_R)
						for j in 0 ..< LG_R {
							jn := (j + 1) % LG_R
							emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
							emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
						}
					}
				}
			}

			// Twin hooked leather retainers (t = 0.24, 0.72) + 3 closed 32x6 hemp rope turns each!
			for t_ret in ([2]f32{0.24, 0.72}) {
				C_r := lerp_vec3(A_dz, B_dz, t_ret) + E_dz * (0.002 * math.sin(math.PI * t_ret))
				st_pts: [27]Vec3
				st_rad: [27]f32
				st_col: [27]Vec4
				st_pts[0] = C_r + E_dz * 0.019 + Vec3{0, 0, -0.175 - C_r.z}
				st_rad[0] = 0.0055
				st_col[0] = leather
				for i in 0 ..= 24 {
					b := math.PI * f32(i) / 24.0
					st_pts[i + 1] = C_r + E_dz * (0.019 * math.cos(b)) - F_dz * (0.019 * math.sin(b))
					st_rad[i + 1] = 0.0055
					st_col[i + 1] = leather
				}
				st_pts[26] = C_r - E_dz * 0.019 + Vec3{0, 0, -0.175 - C_r.z}
				st_rad[26] = 0.0055
				st_col[26] = leather
				add_clean_tube_polyline(m, st_pts[:], st_rad[:], st_col[:], 10, false, true, D_dz)
				for rk in -1 ..= 1 {
					add_sculpted_torus(m, C_r + D_dz * (0.004 * f32(rk)), E_dz, F_dz, 0.016, 0.0015, 32, 6, rope)
				}
			}
		}

		add_dajin_lapel(m, vest_rows[:], sx, vest, trim, rope, brass, 3, 0.960)

		// PASS-5 SHOT-16 FIX (Agent 007): darkened shoulder domes + flush supple stitched dark-ochre/chestnut
		// oilskin strap reinforcements (80x120, ZERO light-tan crescent!), refined brass rivets & 160 hemp saddle stitches!
		gao_dome_c := Vec4{0.365, 0.254, 0.139, MAT_MATTE}
		gao_th_c   := Vec4{0.315, 0.210, 0.108, MAT_MATTE}
		oilskin_c  := Vec4{0.194, 0.103, 0.046, MAT_MATTE}
		rivet_c    := Vec4{0.485, 0.304, 0.105, MAT_GLAZED}
		st_a_gao   := Vec4{0.414, 0.294, 0.153, MAT_MATTE}
		st_b_gao   := Vec4{0.347, 0.226, 0.112, MAT_MATTE}
		for s in ([2]f32{-1.0, 1.0}) {
			cap_c := Vec3{s * 0.205, 1.300, -0.004}
			cap_r := Vec3{0.095, 0.064, 0.139}
			R_pad := cap_r - Vec3{0.006, 0.006, 0.006}
			add_raglan_cap(m, cap_c, R_pad, s, 0.021, gao_dome_c, gao_th_c)

			QU :: 80
			QV :: 120
			qg := make([][QU + 1]Vec3, QV + 1)
			defer delete(qg)
			qn := make([][QU + 1]Vec3, QV + 1)
			defer delete(qn)
			qc := make([][QU + 1]Vec4, QV + 1)
			defer delete(qc)
			for iv in 0 ..= QV {
				v := f32(iv) / f32(QV)
				qz := 2.0 * v - 1.0
				for iu in 0 ..= QU {
					u := f32(iu) / f32(QU)
					qx := 2.0 * u - 1.0
					sx_d := qx * math.sqrt(max(1.0 - 0.5 * qz * qz, f32(0.0))) * 0.76
					sz_d := qz * math.sqrt(max(1.0 - 0.5 * qx * qx, f32(0.0))) * 0.86
					rho := math.sqrt(sx_d * sx_d + sz_d * sz_d)
					a_s := (rho < 0.000001) ? f32(0.0) : math.atan2(sz_d, sx_d)
					b_s := math.acos(clamp(rho, f32(0.0), f32(1.0)))
					p_cap := eval_raglan_pt(cap_c, R_pad, s, 0.021, a_s, b_s)
					n_cap := (rho < 0.000001) ? safe_norm(Vec3{s * 0.021, 0.089, 0.0}, {0, 1, 0}) : eval_raglan_nrm(cap_c, R_pad, s, 0.021, a_s, b_s)
					d_e := min(min(u, 1.0 - u), min(v, 1.0 - v))
					E_e := smoothstep(0.0, 0.085, d_e)
					qa := math.sin(math.PI * (4.0 * u + 6.0 * v))
					qb := math.sin(math.PI * (4.0 * u - 6.0 * v))
					Q := qa * qa * qb * qb
					G_gr := math.sin(math.TAU * (17.0 * u + 3.0 * v)) * math.sin(math.TAU * (9.0 * v - 2.0 * u))
					qg[iv][iu] = p_cap + n_cap * (0.00085 + E_e * (0.00125 + 0.00085 * Q + 0.000075 * G_gr))
					qn[iv][iu] = n_cap
					col_q := scale_rgb(oilskin_c, 0.74 + 0.23 * E_e + 0.095 * Q * E_e + 0.025 * G_gr)
					col_q.w = MAT_MATTE
					qc[iv][iu] = col_q
				}
			}
			qb_idx := u32(len(m.verts))
			for iv in 0 ..= QV {
				for iu in 0 ..= QU {
					du := qg[iv][min(iu + 1, QU)] - qg[iv][max(iu - 1, 0)]
					dv := qg[min(iv + 1, QV)][iu] - qg[max(iv - 1, 0)][iu]
					nv := safe_norm(vec3_cross(dv, du), qn[iv][iu])
					if mesh_dot(nv, qn[iv][iu]) < 0 { nv = -nv }
					qn[iv][iu] = nv
					append(&m.verts, Vertex3D{qg[iv][iu], nv, qc[iv][iu], {f32(iu) / f32(QU), f32(iv) / f32(QV)}})
				}
			}
			qst := u32(QU + 1)
			for iv in 0 ..< QV {
				for iu in 0 ..< QU {
					a0 := qb_idx + u32(iv) * qst + u32(iu)
					a1 := a0 + 1
					b0 := a0 + qst
					b1 := b0 + 1
					emit_indexed_tri_out(m, a0, a1, b1, 1e-20)
					emit_indexed_tri_out(m, a0, b1, b0, 1e-20)
				}
			}
			// 12 toned brass dome rivets seated flush into dark-ochre oilskin strap (0.00185 / 0.00105)
			for iu_s in ([2]int{8, 72}) {
				for iv_s in ([6]int{14, 32, 50, 70, 88, 106}) {
					N_st := qn[iv_s][iu_s]
					C_st := qg[iv_s][iu_s] - N_st * 0.00012
					E_st := safe_norm(vec3_cross(N_st, {0, 0, 1}), {1, 0, 0})
					F_st := vec3_cross(N_st, E_st)
					ST_S :: 12
					ST_L :: 5
					stb := u32(len(m.verts))
					for li in 0 ..< ST_L {
						ph := (math.PI * 0.5) * f32(li) / f32(ST_L)
						cp, sp := math.cos(ph), math.sin(ph)
						for j in 0 ..< ST_S {
							ang := math.TAU * f32(j) / f32(ST_S)
							D_r := E_st * math.cos(ang) + F_st * math.sin(ang)
							pos := C_st + D_r * (0.00185 * cp) + N_st * (0.00105 * sp)
							nrm := safe_norm(D_r * (cp / 0.00185) + N_st * (sp / 0.00105), N_st)
							append(&m.verts, Vertex3D{pos, nrm, rivet_c, {f32(j) / f32(ST_S), f32(li) / f32(ST_L)}})
						}
					}
					apex_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{C_st + N_st * 0.00105, N_st, rivet_c, {0.5, 1.0}})
					for li in 0 ..< ST_L - 1 {
						r0 := stb + u32(li * ST_S)
						r1 := stb + u32((li + 1) * ST_S)
						for j in 0 ..< ST_S {
							jn := (j + 1) % ST_S
							emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
							emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
						}
					}
					top_r := stb + u32((ST_L - 1) * ST_S)
					for j in 0 ..< ST_S {
						jn := (j + 1) % ST_S
						emit_indexed_tri_out(m, top_r + u32(j), top_r + u32(jn), apex_i, 1e-22)
					}
				}
			}
			// 80 hemp saddle stitches per shoulder (2 longitudinal rails x 24 + 2 transverse rails x 16)
			sample_oilskin :: proc(qg, qn: [][QU + 1]Vec3, u_in, v_in: f32) -> (Vec3, Vec3) {
				fu := clamp(u_in, f32(0.0), f32(1.0)) * f32(QU)
				fv := clamp(v_in, f32(0.0), f32(1.0)) * f32(QV)
				iu0 := min(int(math.floor(fu)), QU - 1)
				iv0 := min(int(math.floor(fv)), QV - 1)
				tu := fu - f32(iu0)
				tv := fv - f32(iv0)
				p0 := lerp_vec3(qg[iv0][iu0], qg[iv0][iu0 + 1], tu)
				p1 := lerp_vec3(qg[iv0 + 1][iu0], qg[iv0 + 1][iu0 + 1], tu)
				n0 := lerp_vec3(qn[iv0][iu0], qn[iv0][iu0 + 1], tu)
				n1 := lerp_vec3(qn[iv0 + 1][iu0], qn[iv0 + 1][iu0 + 1], tu)
				return lerp_vec3(p0, p1, tv), safe_norm(lerp_vec3(n0, n1, tv), {0, 1, 0})
			}
			for rail_k in 0 ..< 4 {
				is_lon := (rail_k < 2)
				fixed_uv: f32 = (rail_k % 2 == 0) ? 0.05 : 0.95
				K_cnt := is_lon ? 24 : 16
				for j_d in 0 ..< K_cnt {
					H_st: [7]Vec3
					N_st_arr: [7]Vec3
					for i_s in 0 ..= 6 {
						t := f32(i_s) / 6.0
						var_uv := 0.075 + 0.85 * (f32(j_d) + 0.14 + 0.72 * t) / f32(K_cnt)
						u_s := is_lon ? fixed_uv : var_uv
						v_s := is_lon ? var_uv : fixed_uv
						P_s, N_s := sample_oilskin(qg, qn, u_s, v_s)
						lift := 0.00010 + 0.00038 * math.sin(math.PI * t)
						if i_s == 0 || i_s == 6 { lift -= 0.00048 }
						H_st[i_s] = P_s + N_s * lift
						N_st_arr[i_s] = N_s
					}
					sb_s := u32(len(m.verts))
					for i_s in 0 ..= 6 {
						T_s := safe_norm(H_st[min(i_s + 1, 6)] - H_st[max(i_s - 1, 0)], {0, 0, 1})
						U_s := safe_norm(vec3_cross(N_st_arr[i_s], T_s), {1, 0, 0})
						V_s := vec3_cross(T_s, U_s)
						for k_s in 0 ..< 6 {
							th := math.TAU * f32(k_s) / 6.0
							D_s := U_s * math.cos(th) + V_s * math.sin(th)
							vc_s := ((i_s + k_s) % 2 == 0) ? st_a_gao : st_b_gao
							append(&m.verts, Vertex3D{H_st[i_s] + D_s * 0.00029, safe_norm(D_s, N_st_arr[i_s]), vc_s, {f32(k_s) / 6.0, f32(i_s) / 6.0}})
						}
					}
					for i_s in 0 ..< 6 {
						r0 := sb_s + u32(i_s * 6)
						r1 := sb_s + u32((i_s + 1) * 6)
						for k_s in 0 ..< 6 {
							kn := (k_s + 1) % 6
							emit_indexed_tri_out(m, r0 + u32(k_s), r0 + u32(kn), r1 + u32(kn), 1e-22)
							emit_indexed_tri_out(m, r0 + u32(k_s), r1 + u32(kn), r1 + u32(k_s), 1e-22)
						}
					}
				}
			}
		}

		// Smoothly draped double-sided curved cotton sweat towel conforming tightly over RIGHT (+X) shoulder,
		// collar & upper chest/back with woven indigo stripes, cloth ripples & 24 fringed cotton tassel ends!
		towel_c := Vec4{0.73, 0.64, 0.46, MAT_MATTE}
		towel_b := Vec4{0.18, 0.28, 0.34, MAT_MATTE}
		tp := [11]Vec3{
			{0.148, 1.035,  0.146},
			{0.154, 1.135,  0.153},
			{0.162, 1.235,  0.152},
			{0.172, 1.320,  0.138},
			{0.179, 1.372,  0.092},
			{0.181, 1.378,  0.000},
			{0.179, 1.372, -0.092},
			{0.171, 1.320, -0.142},
			{0.160, 1.235, -0.152},
			{0.152, 1.150, -0.148},
			{0.146, 1.075, -0.140},
		}
		TW_L :: 48
		TW_W :: 16
		tg_out: [TW_L + 1][TW_W + 1]Vec3
		tg_in:  [TW_L + 1][TW_W + 1]Vec3
		tn_out: [TW_L + 1][TW_W + 1]Vec3
		for i in 0 ..= TW_L {
			u_spl := f32(i) / f32(TW_L) * 10.0
			k := min(int(u_spl), 9)
			t := u_spl - f32(k)
			p := mesh_catmull_rom(tp[max(k - 1, 0)], tp[k], tp[min(k + 1, 10)], tp[min(k + 2, 10)], t)
			w := f32(i) / f32(TW_L)
			h := math.sin(math.PI * w)
			for j in 0 ..= TW_W {
				u := 2.0 * f32(j) / f32(TW_W) - 1.0
				x := u * (0.042 - 0.004 * h)
				fold := 0.0024 * math.sin(3.0 * math.PI * u + 1.2 * w) + 0.0011 * math.cos(5.0 * math.PI * u - 2.0 * w)
				tg_out[i][j] = p + Vec3{x, h * (fold - 0.224 * x), math.cos(math.PI * w) * (fold - 0.011 * u * u)}
			}
		}
		for i in 0 ..= TW_L {
			for j in 0 ..= TW_W {
				dx := tg_out[i][min(j + 1, TW_W)] - tg_out[i][max(j - 1, 0)]
				ds := tg_out[min(i + 1, TW_L)][j] - tg_out[max(i - 1, 0)][j]
				n := safe_norm(vec3_cross(dx, ds), {0, 1, 0})
				tn_out[i][j] = n
				tg_in[i][j] = tg_out[i][j] - n * 0.0036
			}
		}
		// Outer & inner smooth cloth faces (directly indexed)
		for side in 0 ..< 2 {
			is_in := side == 1
			tb := u32(len(m.verts))
			for i in 0 ..= TW_L {
				e := min(i, TW_L - i)
				for j in 0 ..= TW_W {
					is_stripe := (e == 2 || e == 3 || e == 5 || j == 1 || j == TW_W - 1)
					c := is_stripe ? towel_b : towel_c
					n := is_in ? -tn_out[i][j] : tn_out[i][j]
					p := is_in ? tg_in[i][j] : tg_out[i][j]
					vc := char_ao(c, is_in ? f32(0.12) : f32(0.02), 0.30 * n.y)
					append(&m.verts, Vertex3D{p, n, vc, {f32(j) / f32(TW_W), f32(i) / f32(TW_L)}})
				}
			}
			st := u32(TW_W + 1)
			for i in 0 ..< TW_L {
				for j in 0 ..< TW_W {
					a := tb + u32(i) * st + u32(j)
					b := a + 1
					c := a + st + 1
					d := a + st
					if !is_in {
						append(&m.indices, a, b, c, a, c, d)
					} else {
						append(&m.indices, a, c, b, a, d, c)
					}
				}
			}
		}
		// Close side & end thickness walls
		for i in 0 ..< TW_L {
			emit_quad_flat_out(m, tg_out[i][0], tg_in[i][0], tg_in[i + 1][0], tg_out[i + 1][0], {-1, 0, 0}, towel_c)
			emit_quad_flat_out(m, tg_out[i][TW_W], tg_out[i + 1][TW_W], tg_in[i + 1][TW_W], tg_in[i][TW_W], {1, 0, 0}, towel_c)
		}
		// 24 fringed cotton tassel ends hanging cleanly from both front & rear towel hems
		for ei in ([2]int{0, TW_L}) {
			fz: f32 = (ei == 0) ? 1.0 : -1.0
			for j in 0 ..< 8 {
				ja := j * 2
				jb := min(ja + 1, TW_W)
				a := tg_out[ei][ja]
				b := tg_out[ei][jb]
				d := Vec3{0.0012 * math.sin(f32(j) * 1.4), -0.015 - 0.0025 * f32(j % 3), 0.0}
				emit_quad_flat_out(m, a, b, b + d, a + d, {0, 0, fz}, towel_c)
				emit_quad_flat_out(m, b, a, a + d, b + d, {0, 0, -fz}, scale_rgb(towel_c, 0.86))
				// 3 fine tapered cotton fringe micro-strands per tassel (Recipe 006)
				for k in 0 ..< 3 {
					q_f := f32(k + 1) * 0.25
					A := a + (b - a) * q_f + d * 0.86
					h_v := f32((7 * j + 3 * k + ei) % 5)
					B := A + Vec3{0.0007 * (q_f - 0.5), -0.0032 - 0.0004 * h_v, 0.00045 * fz}
					C := B + Vec3{0.0016 * (q_f - 0.5), -0.0026 - 0.0005 * h_v, 0.00065 * fz}
					s_col := scale_rgb(towel_c, 0.78 + 0.035 * h_v)
					s_pts := [3]Vec3{A, B, C}
					s_rad := [3]f32{0.00048, 0.00034, 0.00016}
					s_cs  := [3]Vec4{s_col, s_col, s_col}
					add_clean_tube_polyline(m, s_pts[:], s_rad[:], s_cs[:], 5, false, true, {0, 0, fz})
				}
			}
		}

		add_heroic_split_tails(m, sx, robe, vest, trim)

		// Contoured stitched weathered leather tool pouch with 8 hammered brass rivets
		// + Pass-5 512x24 3-strand-textured waist hemp rope coil + 80x80 fluted belt gourd (Agent 008)!
		add_stitched_pouch(m, {0.192, 0.790, 0.118}, 0.063, 0.075, 0.040, 0.24, leather, hide_lt, ivory, brass, false, true)
		{
			RC_L :: 512
			RC_R :: 24
			rc_ctr := Vec3{-0.222, 0.818, 0.045}
			rc_g := make([][RC_R]Vec3, RC_L + 1)
			defer delete(rc_g)
			rc_ref := make([][RC_R]Vec3, RC_L + 1)
			defer delete(rc_ref)
			rc_col := make([][RC_R]Vec4, RC_L + 1)
			defer delete(rc_col)
			c0_rc, c1_rc, t0_rc, t1_rc: Vec3
			for i in 0 ..= RC_L {
				t := f32(i) / 128.0
				a := math.TAU * t
				U_r := Vec3{math.cos(a), 0.0, math.sin(a)}
				C_r := rc_ctr + U_r * 0.044 + Vec3{0.0, 0.019 * (t - 2.0), 0.0}
				T_r := safe_norm(Vec3{-0.044 * math.TAU * math.sin(a), 0.019, 0.044 * math.TAU * math.cos(a)}, {0, 1, 0})
				V_r := vec3_cross(T_r, U_r)
				if i == 0 { c0_rc = C_r; t0_rc = T_r }
				if i == RC_L { c1_rc = C_r; t1_rc = T_r }
				for j in 0 ..< RC_R {
					b := math.TAU * f32(j) / f32(RC_R)
					ph := 3.0 * b - 11.0 * a
					rad_r := 0.00795 + 0.00055 * math.cos(ph)
					rad_d := U_r * math.cos(b) + V_r * math.sin(b)
					rc_g[i][j] = C_r + rad_d * rad_r
					rc_ref[i][j] = rad_d
					vc_r := scale_rgb(rope, 1.04 + 0.13 * math.cos(ph) + 0.035 * math.cos(6.0 * b - 22.0 * a))
					vc_r.w = MAT_MATTE
					rc_col[i][j] = vc_r
				}
			}
			rcb := u32(len(m.verts))
			for i in 0 ..= RC_L {
				for j in 0 ..< RC_R {
					da := rc_g[i][(j + 1) % RC_R] - rc_g[i][(j + RC_R - 1) % RC_R]
					dt := rc_g[min(i + 1, RC_L)][j] - rc_g[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), rc_ref[i][j])
					if mesh_dot(nv, rc_ref[i][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{rc_g[i][j], nv, rc_col[i][j], {f32(j) / f32(RC_R), f32(i) / f32(RC_L)}})
				}
			}
			for i in 0 ..< RC_L {
				r0 := rcb + u32(i * RC_R)
				r1 := rcb + u32((i + 1) * RC_R)
				for j in 0 ..< RC_R {
					jn := (j + 1) % RC_R
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			// Flat end fans at coil ends
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : RC_L
				cp_e := (end_k == 0) ? c0_rc : c1_rc
				cn_e := (end_k == 0) ? -t0_rc : t1_rc
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{cp_e, cn_e, rope, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< RC_R {
					append(&m.verts, Vertex3D{rc_g[ri][j], cn_e, rope, {0.5, 0.5}})
				}
				for j in 0 ..< RC_R {
					jn := (j + 1) % RC_R
					if end_k == 0 {
						emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-22)
					} else {
						emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
					}
				}
			}
		}

		// Gao's Pass-5 80x80 incised-flute weathered traveler belt gourd + fluted wooden stopper + twin red silk cords
		G_fl := Vec3{-0.159, 0.833, -0.137}
		g_body := [11][2]f32{
			{0.014, -0.067}, {0.030, -0.060}, {0.039, -0.043}, {0.037, -0.026}, {0.022, -0.010},
			{0.020, -0.004}, {0.029,  0.009}, {0.030,  0.024}, {0.022,  0.038}, {0.012,  0.046}, {0.012,  0.054},
		}
		g_col := Vec4{0.49, 0.285, 0.105, MAT_MATTE}
		{
			GR_N :: 80
			GA_N :: 80
			gg_fl := make([][GA_N]Vec3, GR_N + 1)
			defer delete(gg_fl)
			gc_fl := make([][GA_N]Vec4, GR_N + 1)
			defer delete(gc_fl)
			for i in 0 ..= GR_N {
				sp := min(i / 8, 9)
				fr := f32(i - sp * 8) / 8.0
				r0 := lerp_f32(g_body[sp][0], g_body[sp + 1][0], fr)
				y  := lerp_f32(g_body[sp][1], g_body[sp + 1][1], fr)
				u := f32(i) / f32(GR_N)
				w_g := math.sin(math.PI * u)
				for j in 0 ..< GA_N {
					a := math.TAU * f32(j) / f32(GA_N)
					c10 := 0.5 + 0.5 * math.cos(10.0 * a + 4.0 * u)
					c10_2 := c10 * c10
					cut := 0.00085 * w_g * w_g * c10_2 * c10_2
					rad := r0 - cut
					gg_fl[i][j] = G_fl + Vec3{rad * math.cos(a), y, rad * math.sin(a)}
					vc_g := scale_rgb(g_col, 0.97 + 0.055 * math.cos(5.0 * a + 7.0 * u) - 190.0 * cut)
					vc_g.w = MAT_MATTE
					gc_fl[i][j] = vc_g
				}
			}
			gb_fl := u32(len(m.verts))
			for i in 0 ..= GR_N {
				for j in 0 ..< GA_N {
					a := math.TAU * f32(j) / f32(GA_N)
					rad_ref := Vec3{math.cos(a), 0, math.sin(a)}
					da := gg_fl[i][(j + 1) % GA_N] - gg_fl[i][(j + GA_N - 1) % GA_N]
					dt := gg_fl[min(i + 1, GR_N)][j] - gg_fl[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), rad_ref)
					if mesh_dot(nv, rad_ref) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{gg_fl[i][j], nv, gc_fl[i][j], {f32(j) / f32(GA_N), f32(i) / f32(GR_N)}})
				}
			}
			for i in 0 ..< GR_N {
				r0 := gb_fl + u32(i * GA_N)
				r1 := gb_fl + u32((i + 1) * GA_N)
				for j in 0 ..< GA_N {
					jn := (j + 1) % GA_N
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : GR_N
				ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
				ey := (end_k == 0) ? g_body[0][1] : g_body[10][1]
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{G_fl + Vec3{0, ey, 0}, {0, ny, 0}, g_col, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< GA_N {
					append(&m.verts, Vertex3D{gg_fl[ri][j], {0, ny, 0}, g_col, {0.5, 0.5}})
				}
				for j in 0 ..< GA_N {
					jn := (j + 1) % GA_N
					if end_k == 0 {
						emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-22)
					} else {
						emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
					}
				}
			}
		}
		// Fluted carved wooden stopper (24 sectors, carved rings 3..6 with displaced finite-difference normals)
		st_prof := [8][2]f32{
			{0.009, 0.052}, {0.010, 0.055}, {0.014, 0.057}, {0.014, 0.060},
			{0.012, 0.062}, {0.014, 0.064}, {0.014, 0.068}, {0.011, 0.071},
		}
		st_col := Vec4{0.31, 0.145, 0.062, MAT_MATTE}
		ST_S :: 24
		sg_g: [8][ST_S]Vec3
		for r in 0 ..< 8 {
			for i in 0 ..< ST_S {
				th := math.TAU * f32(i) / f32(ST_S)
				rad := st_prof[r][0]
				if r >= 3 && r <= 6 {
					rad -= 0.00055 * (1.0 + math.cos(8.0 * th))
				}
				sg_g[r][i] = G_fl + Vec3{rad * math.cos(th), st_prof[r][1], rad * math.sin(th)}
			}
		}
		sb_g := u32(len(m.verts))
		for r in 0 ..< 8 {
			rc := G_fl + Vec3{0, st_prof[r][1], 0}
			for i in 0 ..< ST_S {
				da := sg_g[r][(i + 1) % ST_S] - sg_g[r][(i + ST_S - 1) % ST_S]
				dy := sg_g[min(r + 1, 7)][i] - sg_g[max(r - 1, 0)][i]
				out_r := safe_norm(sg_g[r][i] - rc, {1, 0, 0})
				nv := safe_norm(vec3_cross(dy, da), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{sg_g[r][i], nv, st_col, {f32(i) / f32(ST_S), f32(r) / 7.0}})
			}
		}
		for r in 0 ..< 7 {
			r0 := sb_g + u32(r * ST_S)
			r1 := sb_g + u32((r + 1) * ST_S)
			for i in 0 ..< ST_S {
				inext := (i + 1) % ST_S
				emit_indexed_tri_out(m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
			}
		}
		// Top & bottom flat stopper caps
		for i in 0 ..< ST_S {
			inext := (i + 1) % ST_S
			emit_tri_flat_out(m, G_fl + Vec3{0, st_prof[7][1], 0}, sg_g[7][i], sg_g[7][inext], {0, 1, 0}, st_col)
			emit_tri_flat_out(m, G_fl + Vec3{0, st_prof[0][1], 0}, sg_g[0][inext], sg_g[0][i], {0, -1, 0}, st_col)
		}
		// Twin red silk neck binding cords
		red_cord := Vec4{0.57, 0.075, 0.045, MAT_MATTE}
		for k in 0 ..< 2 {
			add_sculpted_torus(m, G_fl + Vec3{0, 0.049 + 0.0034 * f32(k), 0}, {1, 0, 0}, {0, 0, 1}, 0.0130, 0.00165, 32, 6, red_cord)
		}

	case "scholar":
		// DISGRACED XIUCAI / POET (Xu Wenyuan): layered outer vest, raglan organic shoulders, sweeping crossed
		// ivory & silk dajin lapel, knotted frogs, draped pleated sash ribbons, carved-relief jade yupei & tasseled scroll!
		vest_rows := [5][4]f32{
			{0.935, 0.186, 0.136, 0.002},
			{1.100, 0.212, 0.152, 0.006},
			{1.245, 0.244, 0.154, 0.004},
			{1.320, 0.206, 0.132, 0.000},
			{1.368, 0.112, 0.102, 0.000},
		}
		add_cloth_loft(m, {0, 0, 0}, vest_rows[:], 24, 8.0, 0.0024, vest, true, true, sx)
		for s in ([2]f32{-1.0, 1.0}) {
			add_raglan_cap(m, {s * 0.184, 1.295, 0.002}, {0.078, 0.041, 0.126}, s, 0.018, robe, vest)
		}
		// Pass-4 draped layered jiaoling cross-lapels + cream zhongyi silk under-collar + cloud-scroll hem (Agent 012)!
		z1_add_scholar_jiaoling_and_hem(m, vest_rows[:], sx, robe, vest, trim, false)
		add_dajin_lapel(m, vest_rows[:], sx, robe, ivory, trim, jade, 4, 0.950)

		// Long stately pleated split coat panels + smoothly draped curved hanging silk sash ribbons!
		add_split_robe_panel(m,  1.0, sx, robe, trim, 0.44)
		add_split_robe_panel(m, -1.0, sx, vest, trim, 0.44)
		add_pleated_sash_tail(m, -0.068, 0.655, 0.194, 0.058, 0.455, -0.09, -0.14, sash, trim)
		add_pleated_sash_tail(m, -0.122, 0.706, 0.188, 0.042, 0.355,  0.14, -0.14, vest, trim)

		// Pass-4 deeply carved celadon jade yupei bi-disc (160x40) + cinnabar silk cord + hanging tassel (Agent 012)
		j_c := Vec3{0.126, 0.710, 0.198}
		add_cylinder_between(m, {0.105, 0.892, 0.125}, j_c + Vec3{0, 0.030, 0}, 0.0045, 0.0045, 8, cord, false)
		z1_add_carved_yupei(m, j_c, 0.024, 0.0085)
		add_sculpted_ellipsoid(m, j_c + Vec3{0, 0.032, 0}, {0.007, 0.007, 0.007}, 0, 6, 12, brass)
		add_cylinder_between(m, j_c - Vec3{0, 0.030, 0}, j_c - Vec3{0, 0.098, -0.008}, 0.0055, 0.010, 10, cord, true)

		// Rolled ivory scholar exam scroll with 64-sector layered roll, bamboo spindle finials & 9-strand curved fringes!
		sa := Vec3{-0.228, 0.585,  0.072}
		sb := Vec3{-0.196, 0.905, -0.018}
		sd := safe_norm(sb - sa, {0, 1, 0})
		reed := Vec4{0.66, 0.46, 0.22, MAT_BAMBOO}
		add_cylinder_between(m, sa, sb, 0.036, 0.036, 64, ivory, true)
		add_cylinder_between(m, sa - sd * 0.024, sb + sd * 0.024, 0.012, 0.012, 24, reed, true)
		u_scr := safe_norm(vec3_cross(sd, {0, 0, 1}), {1, 0, 0})
		v_scr := vec3_cross(sd, u_scr)
		for v_end in ([2]Vec3{sa, sb}) {
			for r_ring in ([3]f32{0.020, 0.026, 0.032}) {
				add_sculpted_torus(m, v_end, u_scr, v_scr, r_ring, 0.0014, 40, 6, scale_rgb(ivory, 0.88))
			}
		}
		add_sculpted_ellipsoid(m, sa - sd * 0.024, {0.0135, 0.0135, 0.0135}, 0, 8, 16, brass)
		add_sculpted_ellipsoid(m, sb + sd * 0.024, {0.0135, 0.0135, 0.0135}, 0, 8, 16, brass)
		for t in ([2]f32{0.26, 0.74}) {
			add_cylinder_between(m, lerp_vec3(sa, sb, t), lerp_vec3(sa, sb, t + 0.05), 0.0385, 0.0385, 48, cord, false)
		}
		add_sculpted_ellipsoid(m, lerp_vec3(sa, sb, 0.76) + Vec3{0, 0, 0.036}, {0.010, 0.008, 0.007}, 0, 8, 16, brass)
		// Silk tassel knots & 9 hanging strands at both scroll ties (t = 0.285, 0.765)
		for t_kn in ([2]f32{0.285, 0.765}) {
			A := lerp_vec3(sa, sb, t_kn) - v_scr * 0.0385
			K := A + Vec3{-0.009, -0.012, 0.007}
			add_cylinder_between(m, A, K, 0.00165, 0.00145, 8, cord, false)
			for s_l in ([2]f32{-1.0, 1.0}) {
				add_sculpted_torus(m, K + Vec3{s_l * 0.0035, 0, s_l * 0.0007}, {1, 0, 0}, {0, 1, 0}, 0.0038, 0.00135, 24, 8, cord)
			}
			add_sculpted_ellipsoid(m, K, {0.0034, 0.0042, 0.0032}, 0, 6, 12, scale_rgb(cord, 0.82))
			add_cylinder_between(m, K - Vec3{0, 0.003, 0}, K - Vec3{0, 0.008, 0}, 0.0036, 0.0031, 12, brass, true)
			for j in 0 ..< 9 {
				q_s := f32(j) - 4.0
				sc_col := (j % 2 == 0) ? cord : scale_rgb(cord, 0.86)
				st_pts: [9]Vec3
				st_rad: [9]f32
				st_col: [9]Vec4
				for i in 0 ..= 8 {
					u := f32(i) / 8.0
					st_pts[i] = K + Vec3{
						q_s * (0.0007 + 0.0011 * u) + 0.0012 * math.sin(math.PI * u),
						-0.007 - u * (0.045 - 0.0008 * q_s * q_s),
						0.002 * u + 0.00065 * math.cos(q_s),
					}
					st_rad[i] = 0.00064 - 0.00018 * u
					st_col[i] = sc_col
				}
				add_clean_tube_polyline(m, st_pts[:], st_rad[:], st_col[:], 6, false, true, {0, 0, 1})
			}
		}

	case "monk":
		// WANDERING CHAN MONK: austere split traveler robe (folded saffron kasaya & wooden fozhu added in add_monk_mala!)
		add_heroic_split_tails(m, sx, robe, vest, oxblood)
		add_sculpted_ellipsoid(m, {0.188, 1.288, 0.0}, {0.074, 0.034, 0.112}, 0, 10, 20, vest)

	case "merchant":
		// HEROIC ELDER LAO GU (Gu Fuyuan, age 61):
		// Patched faded scholar-indigo copyist coat + cropped dark-slate magua vest with raglan shoulders,
		// diagonal dajin lapel placket, 5 knotted bronze frog clasps, cross-stitched wear patches,
		// fine stitched hem trim, bamboo bitong with 3 ink-dipped wolf-hair brushes, Analects satchel with jade toggle,
		// 12-flute celadon gourd & Xiao-He's wrapped clay cup!
		magua   := Vec4{0.105, 0.150, 0.215, MAT_MATTE}
		edging  := Vec4{0.140, 0.195, 0.245, MAT_MATTE}
		faded_p := Vec4{0.255, 0.345, 0.445, MAT_MATTE}
		thread  := Vec4{0.76, 0.69, 0.52, MAT_MATTE}

		vest_rows := [5][4]f32{
			{0.946, 0.194, 0.144, 0.005},
			{1.115, 0.228, 0.160, 0.009},
			{1.245, 0.256, 0.162, 0.005},
			{1.318, 0.214, 0.138, 0.001},
			{1.368, 0.118, 0.105, 0.000},
		}
		add_cloth_loft(m, {0, 0, 0}, vest_rows[:], 32, 8.0, 0.0022, magua, true, true, 1.0)

		// Smoothly lofted organic magua raglan shoulder mantles + piped magua hem (Recipe 001)
		for s in ([2]f32{-1.0, 1.0}) {
			add_raglan_cap(m, {s * 0.202, 1.292, -0.005}, {0.086, 0.038, 0.121}, s, 0.017, magua, edging)
		}
		pipe_rows := [2][4]f32{
			{0.938, 0.200, 0.148, 0.005},
			{0.956, 0.200, 0.148, 0.005},
		}
		add_cloth_loft(m, {0, 0, 0}, pipe_rows[:], 32, 0.0, 0.0, edging, false, false, 1.0)

		// True overlapping diagonal dajin lapel placket + 5 raised 144x12 braided silk pankou frog clasps (Agent 008)!
		add_dajin_lapel(m, vest_rows[:], 1.0, magua, edging, brass, brass, 5, 0.962, true)

		// Subtle stitched faded-indigo cloth patches on Lao Gu's weathered copyist coat
		add_cloth_patch_on_loft(m, torso_rows[:], 1.0, -0.088, 0.815, 0.074, 0.080, -0.10, faded_p, thread)
		add_cloth_patch_on_loft(m, vest_rows[:],  1.0, -0.095, 1.075, 0.058, 0.062,  0.08, faded_p, thread)

		add_heroic_split_tails(m, sx, robe, magua, trim, true)

		// Lao Gu's iconic belt storytelling kit (bitong + 3 ink-dipped brushes, Analects satchel + jade toggle, celadon gourd, Xiao-He's wrapped clay cup!)
		add_laogu_waist_props(m)

	case: // "guapimao" -- CARAVAN MERCHANT / ARTISAN: Pass-5 pillowed quilted brocade vest + trefoil knots,
		// dajin lapel + frogs, scalloped lotus coin pouch & 16-pleat painted mountain-ink fan with 33x24 bone sleeves (Agent 013)!
		pad := Vec4{min(robe.x + 0.09, 0.90), min(robe.y + 0.09, 0.90), min(robe.z + 0.09, 0.90), MAT_MATTE}
		for i in 0 ..< 3 {
			y0 := 0.960 + f32(i) * 0.088
			r_x := 0.200 + f32(i) * 0.015
			r_z := 0.146 + f32(i) * 0.008
			q_rows := [4][4]f32{
				{y0,         r_x,         r_z,         0.004},
				{y0 + 0.016, r_x + 0.014, r_z + 0.010, 0.006},
				{y0 + 0.064, r_x + 0.014, r_z + 0.010, 0.006},
				{y0 + 0.082, r_x + 0.002, r_z + 0.002, 0.004},
			}
			band_c := (i % 2 == 0) ? pad : vest
			add_cloth_loft(m, {0, 0, 0}, q_rows[:], 32, 12.0, 0.0025, band_c, true, true, sx)
			s1_add_merchant_quilt_overlay(m, q_rows[:], 12.0, 0.0025, sx, band_c, brass)
			add_quilted_brocade_trim(m, q_rows[:], 32, 12.0, 0.0025, sx, 1.06, 1.50, 1.94)
		}
		m_rows := [3][4]f32{
			{1.236, 0.264, 0.164, 0.004},
			{1.300, 0.252, 0.156, 0.002},
			{1.368, 0.116, 0.102, 0.000},
		}
		add_cloth_loft(m, {0, 0, 0}, m_rows[:], 32, 6.0, 0.0018, vest, true, true, sx)

		// Diagonal dajin lapel with gilt piping & 4 knotted frogs
		vest_env := [4][4]f32{
			{0.955, 0.214, 0.156, 0.006},
			{1.060, 0.229, 0.164, 0.006},
			{1.180, 0.244, 0.172, 0.006},
			{1.355, 0.145, 0.118, 0.002},
		}
		add_dajin_lapel(m, vest_env[:], sx, vest, brass, brass, brass, 4, 0.968)

		add_heroic_split_tails(m, sx, robe, vest, trim)

		// Gathered pleated silk coin pouch with cinnabar drawstring, gilt stud, lotus medallion & 8 gold-thread scallops
		pc := Vec3{-0.168, 0.802, 0.146}
		pr := [7][4]f32{
			{-0.068, 0.018, 0.018, 0}, {-0.056, 0.044, 0.044, 0}, {-0.025, 0.052, 0.052, 0},
			{ 0.012, 0.050, 0.050, 0}, { 0.040, 0.030, 0.030, 0}, { 0.050, 0.028, 0.028, 0},
			{ 0.062, 0.036, 0.036, 0},
		}
		add_cloth_loft(m, pc, pr[:], 32, 12.0, 0.0020, oxblood, true, true, 1.0)
		add_sculpted_torus(m, pc + Vec3{0, 0.044, 0}, {1, 0, 0}, {0, 0, 1}, 0.032, 0.0032, 32, 8, cord)
		add_sculpted_ellipsoid(m, pc + Vec3{0, 0.004, 0.050}, {0.009, 0.009, 0.006}, 0, 8, 16, brass)
		add_beveled_box(m, pc + Vec3{0.010, 0.078, -0.016}, {0.024, 0.072, 0.014}, -0.26, 0.002, leather)
		{
			gold_th := Vec4{0.795, 0.565, 0.265, MAT_MATTE}
			eval_pr :: proc(pr: [7][4]f32, y: f32) -> f32 {
				if y <= pr[0][0] { return pr[0][1] }
				if y >= pr[6][0] { return pr[6][1] }
				for k in 0 ..< 6 {
					if y >= pr[k][0] && y <= pr[k + 1][0] {
						t := (y - pr[k][0]) / max(pr[k + 1][0] - pr[k][0], f32(1e-5))
						return lerp_f32(pr[k][1], pr[k + 1][1], t)
					}
				}
				return pr[6][1]
			}
			for pj in 0 ..< 8 {
				a := math.TAU * f32(pj) / 8.0
				ca, sa := math.cos(a), math.sin(a)
				ppts: [16]Vec3
				prad: [16]f32
				pcol: [16]Vec4
				for pk in 0 ..< 16 {
					b := math.TAU * f32(pk) / 16.0
					x := (0.014 + 0.009 * math.cos(b)) * ca - 0.004 * math.sin(b) * sa
					y := -0.021 + (0.014 + 0.009 * math.cos(b)) * sa + 0.004 * math.sin(b) * ca
					r_p := eval_pr(pr, y)
					z := math.sqrt(max(r_p * r_p - x * x, f32(1e-8))) + 0.0025
					ppts[pk] = pc + Vec3{x, y, z}
					prad[pk] = 0.00068
					pcol[pk] = gold_th
				}
				add_clean_tube_polyline(m, ppts[:], prad[:], pcol[:], 6, true, false, {0, 0, 1})
			}
			// Pass-5 8 closed 48x6 gold-thread embroidered scallops around silk coin pouch belly (Agent 013)
			for l_sc in 0 ..< 8 {
				spts: [48]Vec3
				srad: [48]f32
				scol: [48]Vec4
				for i_sc in 0 ..< 48 {
					t_sc := math.TAU * f32(i_sc) / 48.0
					a_sc := math.TAU * f32(l_sc) / 8.0 + 0.29 * math.cos(t_sc)
					y_sc := 0.011 + 0.019 * math.sin(t_sc)
					r_sc := eval_pr(pr, y_sc) + 0.0028
					spts[i_sc] = pc + Vec3{r_sc * math.sin(a_sc), y_sc, r_sc * math.cos(a_sc)}
					srad[i_sc] = 0.00058
					scol[i_sc] = gold_th
				}
				add_clean_tube_polyline(m, spts[:], srad[:], scol[:], 6, true, false, {0, 1, 0})
			}
		}

		// Folded 9-rib bamboo & painted Shan-Shui mountain-ink fan with 33x24 spiral-fluted carved bone sleeves (Agent 013)!
		fc := Vec3{0.152, 0.812, 0.162}
		bone_grv := Vec4{0.58, 0.395, 0.215, MAT_MATTE}
		bone_ts  := [9]f32{0.775, 0.795, 0.810, 0.825, 0.910, 0.926, 0.942, 0.976, 1.000}
		bone_rs  := [9]f32{0.00162, 0.00192, 0.00167, 0.00193, 0.00194, 0.00168, 0.00195, 0.00187, 0.00160}
		b_ts17: [17]f32
		b_rs17: [17]f32
		for ri in 0 ..< 17 {
			k := ri / 2
			if ri % 2 == 0 {
				b_ts17[ri] = bone_ts[k]
				b_rs17[ri] = bone_rs[k]
			} else {
				b_ts17[ri] = 0.5 * (bone_ts[k] + bone_ts[k + 1])
				b_rs17[ri] = 0.5 * (bone_rs[k] + bone_rs[k + 1])
			}
		}
		b_ts33: [33]f32
		b_rs33: [33]f32
		for ri in 0 ..< 33 {
			k := ri / 2
			if ri % 2 == 0 {
				b_ts33[ri] = b_ts17[k]
				b_rs33[ri] = b_rs17[k]
			} else {
				b_ts33[ri] = 0.5 * (b_ts17[k] + b_ts17[k + 1])
				b_rs33[ri] = 0.5 * (b_rs17[k] + b_rs17[k + 1])
			}
		}
		for i in 0 ..< 9 {
			fx := 0.0032 * f32(i - 4)
			A := fc + rot_euler({0, -0.098, 0}, 0.06, 0.22, -0.26)
			B := fc + rot_euler({fx, 0.110, 0}, 0.06, 0.22, -0.26)
			add_cylinder_between(m, A, B, 0.0014, 0.0016, 6, {0.78, 0.56, 0.26, MAT_BAMBOO}, true)
			T := safe_norm(B - A, {0, 1, 0})
			U := safe_norm(vec3_cross(T, {0, 0, 1}), {1, 0, 0})
			V := vec3_cross(T, U)
			FS :: 24
			fg_b: [33][FS]Vec3
			fc_b: [33]Vec4
			for ri in 0 ..< 33 {
				C_r := A + (B - A) * b_ts33[ri]
				fc_b[ri] = (ri == 8 || ri == 20) ? bone_grv : ivory
				for j in 0 ..< FS {
					ang := math.TAU * f32(j) / f32(FS)
					rad := b_rs33[ri] - 0.00012 * (0.5 + 0.5 * math.cos(8.0 * ang + 0.325 * f32(ri)))
					rad_d := U * math.cos(ang) + V * math.sin(ang)
					fg_b[ri][j] = C_r + rad_d * rad
				}
			}
			fb_base := u32(len(m.verts))
			for ri in 0 ..< 33 {
				C_r := A + (B - A) * b_ts33[ri]
				for j in 0 ..< FS {
					da := fg_b[ri][(j + 1) % FS] - fg_b[ri][(j + FS - 1) % FS]
					dt := fg_b[min(ri + 1, 32)][j] - fg_b[max(ri - 1, 0)][j]
					out_r := safe_norm(fg_b[ri][j] - C_r, U)
					nrm := safe_norm(vec3_cross(da, dt), out_r)
					if mesh_dot(nrm, out_r) < 0 { nrm = -nrm }
					append(&m.verts, Vertex3D{fg_b[ri][j], nrm, fc_b[ri], {f32(j) / f32(FS), f32(ri) / 32.0}})
				}
			}
			for ri in 0 ..< 32 {
				r0 := fb_base + u32(ri * FS)
				r1 := fb_base + u32((ri + 1) * FS)
				for j in 0 ..< FS {
					jn := (j + 1) % FS
					emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : 32
				cn := (end_k == 0) ? -T : T
				C_r := A + (B - A) * b_ts33[ri]
				c_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{C_r, cn, ivory, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< FS {
					append(&m.verts, Vertex3D{fg_b[ri][j], cn, ivory, {0.5, 0.5}})
				}
				for j in 0 ..< FS {
					jn := (j + 1) % FS
					if end_k == 0 {
						emit_indexed_tri_out(m, c_idx, rim + u32(jn), rim + u32(j), 1e-22)
					} else {
						emit_indexed_tri_out(m, c_idx, rim + u32(j), rim + u32(jn), 1e-22)
					}
				}
			}
		}
		// 16 independent painted Shan-Shui mountain-ink pleated paper fan panels (replacing ivory box, Agent 013)
		{
			ink_near := Vec4{0.205, 0.255, 0.235, MAT_MATTE}
			ink_far  := Vec4{0.515, 0.550, 0.485, MAT_MATTE}
			ink_sky  := Vec4{0.910, 0.835, 0.655, MAT_MATTE}
			ink_crest := Vec4{0.105, 0.145, 0.135, MAT_MATTE}
			fan_trim := Vec4{0.79, 0.56, 0.24, MAT_MATTE}
			fwd_fan := rot_euler({0, 0, 1}, 0.06, 0.22, -0.26)
			PK :: 24
			for pleat in 0 ..< 16 {
				gf_p: [PK + 1][5]Vec3
				gb_p: [PK + 1][5]Vec3
				gc_p: [PK + 1][5]Vec4
				for k in 0 ..= PK {
					v := f32(k) / f32(PK)
					t_f := 0.310 + 0.465 * v
					yf := -0.098 + 0.208 * t_f
					for j in 0 ..< 5 {
						u := (f32(pleat) + f32(j) / 4.0) / 16.0
						xf := 0.0256 * (u - 0.5) * t_f
						fr8 := 8.0 * u - math.floor(8.0 * u)
						zf := 0.00215 + 0.00105 * abs(2.0 * fr8 - 1.0)
						gf_p[k][j] = fc + rot_euler({xf, yf, zf + 0.00016}, 0.06, 0.22, -0.26)
						gb_p[k][j] = fc + rot_euler({xf, yf, zf - 0.00016}, 0.06, 0.22, -0.26)
						H_m := 0.39 + 0.155 * math.sin(13.0 * u + 0.4) + 0.095 * math.sin(29.0 * u) + 0.045 * math.cos(47.0 * u)
						G_m := 0.64 + 0.105 * math.cos(16.0 * u)
						vc_f := (v < H_m) ? ink_near : ((v < G_m) ? ink_far : ink_sky)
						if abs(v - H_m) < 0.024 { vc_f = ink_crest }
						if v < 0.032 || v > 0.968 { vc_f = fan_trim }
						gc_p[k][j] = vc_f
					}
				}
				// Front & back faces (sharp independent pleat normals!)
				for side_s in 0 ..< 2 {
					is_back := (side_s == 1)
					f_ref := is_back ? -fwd_fan : fwd_fan
					pb := u32(len(m.verts))
					for k in 0 ..= PK {
						for j in 0 ..< 5 {
							P_c := is_back ? gb_p[k][j] : gf_p[k][j]
							du := (is_back ? gb_p[k][min(j + 1, 4)] : gf_p[k][min(j + 1, 4)]) - (is_back ? gb_p[k][max(j - 1, 0)] : gf_p[k][max(j - 1, 0)])
							dv := (is_back ? gb_p[min(k + 1, PK)][j] : gf_p[min(k + 1, PK)][j]) - (is_back ? gb_p[max(k - 1, 0)][j] : gf_p[max(k - 1, 0)][j])
							nv := safe_norm(vec3_cross(du, dv), f_ref)
							if mesh_dot(nv, f_ref) < 0 { nv = -nv }
							vc_s := is_back ? scale_rgb(ink_sky, 0.92) : gc_p[k][j]
							vc_s.w = MAT_MATTE
							append(&m.verts, Vertex3D{P_c, nv, vc_s, {f32(j) / 4.0, f32(k) / f32(PK)}})
						}
					}
					for k in 0 ..< PK {
						for j in 0 ..< 4 {
							a0 := pb + u32(k * 5 + j)
							a1 := a0 + 1
							b0 := a0 + 5
							b1 := b0 + 1
							emit_indexed_tri_out(m, a0, a1, b1, 1e-22)
							emit_indexed_tri_out(m, a0, b1, b0, 1e-22)
						}
					}
				}
				// Bridge top & bottom pleat perimeter edges
				up_fan := rot_euler({0, 1, 0}, 0.06, 0.22, -0.26)
				for j in 0 ..< 4 {
					emit_quad_flat_out(m, gf_p[0][j], gb_p[0][j], gb_p[0][j + 1], gf_p[0][j + 1], -up_fan, fan_trim)
					emit_quad_flat_out(m, gf_p[PK][j], gf_p[PK][j + 1], gb_p[PK][j + 1], gb_p[PK][j], up_fan, fan_trim)
				}
			}
		}
		add_sculpted_ellipsoid(m, fc + rot_euler({0, -0.098, 0.008}, 0.06, 0.22, -0.26), {0.008, 0.008, 0.008}, 0, 6, 12, brass)
	}
}


// =========================================================================
// 4F. ULTRA-DETAILED CLASS HEADGEAR & MONK KASAYA / FOZHU BEADS
// =========================================================================

// 32-rib braided herringbone woven bamboo conical douli hat with 12 undulating weft bands,
// counter-braided helical dark cane rim hoop, 16 underside structural ribs, headband & curved chin cord!
@(private="file")
add_woven_douli :: proc(m: ^Mesh_Data, p: Vec3, r_outer: f32) {
	straw   := Vec4{0.73, 0.56, 0.30, MAT_BAMBOO}
	splint1 := Vec4{0.83, 0.66, 0.37, MAT_BAMBOO}
	splint2 := Vec4{0.76, 0.58, 0.31, MAT_BAMBOO}
	weft_c  := Vec4{0.61, 0.44, 0.22, MAT_BAMBOO}
	under   := Vec4{0.30, 0.21, 0.14, MAT_BAMBOO}
	reed    := Vec4{0.50, 0.34, 0.17, MAT_BAMBOO}
	rim_dk  := Vec4{0.27, 0.16, 0.085, MAT_BAMBOO}
	braid_c := Vec4{0.40, 0.26, 0.13, MAT_BAMBOO}
	band    := Vec4{0.28, 0.17, 0.10, MAT_WOOD}
	cord    := Vec4{0.12, 0.09, 0.075, MAT_MATTE}
	knot    := Vec4{0.62, 0.15, 0.10, MAT_MATTE}

	h := p + Vec3{0, -0.056, 0}

	// Piecewise profile height H(t) for t in [0..1] (0=apex, 1=outer rim)
	prof := [7][2]f32{
		{0.020, 0.252}, {0.160, 0.232}, {0.340, 0.194},
		{0.540, 0.152}, {0.740, 0.118}, {0.900, 0.098}, {1.000, 0.094},
	}
	eval_h :: proc(prof: [7][2]f32, t: f32) -> f32 {
		if t <= prof[0][0] { return prof[0][1] }
		if t >= prof[6][0] { return prof[6][1] }
		for i in 0 ..< 6 {
			if t >= prof[i][0] && t <= prof[i + 1][0] {
				u := (t - prof[i][0]) / (prof[i + 1][0] - prof[i][0])
				return lerp_f32(prof[i][1], prof[i + 1][1], u)
			}
		}
		return prof[6][1]
	}

	// 1. Smooth 48-sector upper & lower conical bamboo shell
	top_prof: [7][2]f32
	bot_prof: [7][2]f32
	for i in 0 ..< 7 {
		top_prof[i] = {prof[6 - i][0] * r_outer, prof[6 - i][1]}
		bot_prof[i] = {prof[i][0] * r_outer, prof[i][1] - 0.009}
	}
	add_lathe(m, h, top_prof[:], 48, straw, false, true)
	add_lathe(m, h, bot_prof[:], 48, under, true, false)

	// 2. 32 radial raised bamboo ribs + 16 underside structural bamboo reed struts!
	for i in 0 ..< 32 {
		a := math.TAU * f32(i) / 32.0
		d := Vec3{math.cos(a), 0, math.sin(a)}
		q, b: [11]Vec3
		qr, br: [11]f32
		for j in 0 ..= 10 {
			u := f32(j) / 10.0
			t := 0.058 + 0.932 * u
			v := 0.30 + 0.69 * u
			q[j] = h + d * (r_outer * t) + Vec3{0, eval_h(prof, t) + 0.0014, 0}
			qr[j] = 0.0021 + 0.0015 * u
			b[j] = h + d * (r_outer * v) + Vec3{0, eval_h(prof, v) - 0.0105, 0}
			br[j] = 0.0041 - 0.0011 * u
		}
		add_tube_path(m, q[:], qr[:], 6, (i % 2 == 0) ? splint1 : splint2, false)
		if i % 2 == 0 {
			add_tube_path(m, b[:], br[:], 5, reed, false)
		}
	}

	// 3. Pass-4 12 concentric split-bamboo weft courses weaving over/under the 32 radial ribs (128x5 closed, Agent 015)!
	for w in 0 ..< 12 {
		q: [129]Vec3
		r: [129]f32
		t := 0.125 + 0.073 * f32(w)
		base_w := (w % 2 == 0) ? weft_c : splint2
		w_col := scale_rgb(base_w, 0.94 + 0.04 * f32(w % 3))
		w_col.w = MAT_BAMBOO
		for j in 0 ..= 128 {
			a := math.TAU * f32(j % 128) / 128.0
			b := 16.0 * a + math.PI * f32(w)
			v := t + 0.003 * math.sin(2.0 * b)
			e := 0.0021 + 0.00165 * math.cos(b)
			q[j] = h + Vec3{r_outer * v * math.cos(a), eval_h(prof, v) + e, r_outer * v * math.sin(a)}
			r[j] = 0.00185 + 0.00018 * math.cos(2.0 * b)
		}
		add_tube_path(m, q[:], r[:], 5, w_col, false)
	}

	// 4. Braided dark bamboo rim hoop + twin 384x6 counter-braided helical cane lashings + crown cap & headband
	add_sculpted_torus(m, h + Vec3{0, 0.093, 0}, {1, 0, 0}, {0, 0, 1}, r_outer + 0.003, 0.0085, 64, 8, rim_dk, braid_c)
	for s in 0 ..< 2 {
		q := make([]Vec3, 385, context.temp_allocator)
		r := make([]f32, 385, context.temp_allocator)
		for j in 0 ..= 384 {
			a := math.TAU * f32(j % 384) / 384.0
			b := 24.0 * a + math.PI * f32(s)
			rho := 0.0078 + 0.00035 * math.cos(2.0 * b)
			x := r_outer + 0.003 + rho * math.cos(b)
			q[j] = h + Vec3{x * math.cos(a), 0.093 + rho * math.sin(b), x * math.sin(a)}
			r[j] = 0.00185
		}
		add_tube_path(m, q, r, 6, (s == 0) ? braid_c : rim_dk, false)
	}
	add_faceted_cylinder(m, h + Vec3{0, 0.244, 0}, 0.028, 0.014, 0.022, 24, rim_dk, true)
	bp := [6][2]f32{{0.115, 0.098}, {0.117, 0.100}, {0.118, 0.104}, {0.118, 0.187}, {0.117, 0.193}, {0.115, 0.196}}
	add_lathe(m, h, bp[:], 36, band, false, false)

	// 5. Pass-4 3-strand twisted dark cotton chin cords (48x5 per strand) & cinnabar bead knot beneath jaw!
	tie_end := p + Vec3{0, -0.124, 0.078}
	for s in ([2]f32{-1.0, 1.0}) {
		cA := p + Vec3{s * 0.112,  0.044, 0.016}
		cB := p + Vec3{s * 0.106, -0.022, 0.040}
		cC := p + Vec3{s * 0.074, -0.084, 0.068}
		cE := tie_end
		for k in 0 ..< 3 {
			q: [49]Vec3
			r: [49]f32
			sc := scale_rgb(cord, 0.93 + 0.12 * f32(k))
			sc.w = MAT_MATTE
			for j in 0 ..= 48 {
				u := f32(j) / 48.0
				C := cubic_bezier(cA, cB, cC, cE, u)
				D_t := (cB - cA) * ((1.0 - u) * (1.0 - u)) + (cC - cB) * (2.0 * u * (1.0 - u)) + (cE - cC) * (u * u)
				T := safe_norm(D_t, {0, -1, 0})
				U := safe_norm(vec3_cross({0, 0, 1}, T), {1, 0, 0})
				V := vec3_cross(T, U)
				b := math.TAU * (6.0 * u + f32(k) / 3.0)
				q[j] = C + (U * math.cos(b) + V * math.sin(b)) * (0.00155 * math.sin(math.PI * u))
				r[j] = 0.00145
			}
			add_tube_path(m, q[:], r[:], 5, sc, false)
		}
	}
	add_sculpted_ellipsoid(m, tie_end, {0.009, 0.010, 0.009}, 0, 6, 12, knot)

	// 6. PASS-4 MICRO-CRAFT (Agent 015): interlocking crisscross hexagonal split-reed bamboo twill tiles (32x11x6),
	//    16 transverse rattan rim lashings, 48-sector 8-ring carved wooden rain-cap finial & drooping silk chin loops!
	eval_hat_p :: proc(h: Vec3, prof: [7][2]f32, r_outer, a, t, e: f32) -> Vec3 {
		ht := prof[6][1]
		if t <= prof[0][0] {
			ht = prof[0][1]
		} else if t < prof[6][0] {
			for i in 0 ..< 6 {
				if t >= prof[i][0] && t <= prof[i + 1][0] {
					u := (t - prof[i][0]) / (prof[i + 1][0] - prof[i][0])
					ht = lerp_f32(prof[i][1], prof[i + 1][1], u)
					break
				}
			}
		}
		return h + Vec3{math.cos(a) * r_outer * t, ht + e, math.sin(a) * r_outer * t}
	}

	// PASS-5 INTERLOCKING 5-RING SCULPTED HEXAGONAL BAMBOO TWILL TILES (32 sectors x 11 courses, Agent 017)
	hex_uv := [6][2]f32{{-0.41, -0.016}, {-0.25, -0.030}, {0.24, -0.025}, {0.41, 0.016}, {0.25, 0.030}, {-0.24, 0.025}}
	hex_sh := [6]f32{0.84, 1.04, 0.93, 0.79, 1.08, 0.96}
	hex_L  := [5]f32{1.000, 0.914, 0.822, 0.705, 0.335}
	hex_E  := [5]f32{0.00265, 0.00318, 0.00460, 0.00382, 0.00494}
	hex_B  := [5]f32{0.825, 0.946, 1.095, 0.912, 1.038}
	da_tw := f32(math.TAU / 32.0)
	for i in 0 ..< 32 {
		a := (f32(i) + 0.5) * da_tw
		for j in 0 ..< 11 {
			t := 0.1615 + 0.073 * f32(j)
			s_t: f32 = ((i + j) % 2 == 0) ? 1.0 : -1.0
			base_sp := (s_t > 0) ? splint1 : splint2
			P_ring: [5][6]Vec3
			C_ring: [5][6]Vec4
			for d in 0 ..< 5 {
				for k in 0 ..< 6 {
					A_h := a + s_t * hex_uv[k][0] * da_tw * hex_L[d]
					T_h := t + hex_uv[k][1] * hex_L[d]
					W_h := 0.00032 * math.cos(math.TAU * f32(k) / 3.0) * hex_L[d] + 0.00012 * s_t * math.sin(3.0 * A_h)
					P_ring[d][k] = eval_hat_p(h, prof, r_outer, A_h, T_h, hex_E[d] + W_h)
					M_h := 0.961 + 0.006 * f32((37 * i + 19 * j + 11 * k + 7 * i * j) % 13)
					vc_h := scale_rgb(base_sp, M_h * hex_B[d] * (0.82 + 0.18 * hex_sh[k]))
					vc_h.w = MAT_BAMBOO
					C_ring[d][k] = vc_h
				}
			}
			apex_h := eval_hat_p(h, prof, r_outer, a, t, 0.00565)
			apex_c := scale_rgb(base_sp, 1.06)
			apex_c.w = MAT_BAMBOO
			hb_hex := u32(len(m.verts))
			for d in 0 ..< 5 {
				for k in 0 ..< 6 {
					da_p := P_ring[d][(k + 1) % 6] - P_ring[d][(k + 5) % 6]
					dr_p := P_ring[min(d + 1, 4)][k] - P_ring[max(d - 1, 0)][k]
					nv := safe_norm(vec3_cross(da_p, dr_p), {0, 1, 0})
					if nv.y < 0 { nv = -nv }
					append(&m.verts, Vertex3D{P_ring[d][k], nv, C_ring[d][k], {0.5, 0.5}})
				}
			}
			ap_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{apex_h, {0, 1, 0}, apex_c, {0.5, 0.5}})
			for d in 0 ..< 4 {
				r0 := hb_hex + u32(d * 6)
				r1 := hb_hex + u32((d + 1) * 6)
				for k in 0 ..< 6 {
					kn := (k + 1) % 6
					emit_indexed_tri_out(m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(k), r1 + u32(kn), r1 + u32(k), 1e-22)
				}
			}
			top_r := hb_hex + u32(4 * 6)
			for k in 0 ..< 6 {
				kn := (k + 1) % 6
				emit_indexed_tri_out(m, top_r + u32(k), top_r + u32(kn), ap_idx, 1e-22)
			}
		}
	}

	// Pass-5 twin intertwined dark-rattan satellite rim braid splints (2 x 768 x 6 periodic sweeps, Agent 017)
	{
		rat_a := Vec4{0.315, 0.184, 0.092, MAT_BAMBOO}
		rat_b := Vec4{0.445, 0.282, 0.137, MAT_BAMBOO}
		RB_N :: 768
		q_rat := make([]Vec3, RB_N)
		defer delete(q_rat)
		u_rat := make([]Vec3, RB_N)
		defer delete(u_rat)
		for s_r in 0 ..< 2 {
			r_col := (s_r == 0) ? rat_a : rat_b
			for j in 0 ..< RB_N {
				a := math.TAU * f32(j) / f32(RB_N)
				b := 24.0 * a + math.PI * f32(s_r)
				c := 96.0 * a + math.PI * f32(s_r)
				D := Vec3{math.cos(a), 0, math.sin(a)}
				Y := Vec3{0, 1, 0}
				U := D * math.cos(b) + Y * math.sin(b)
				V := Y * math.cos(b) - D * math.sin(b)
				q_rat[j] = h + D * (r_outer + 0.003) + Y * 0.093 + U * (0.00915 + 0.00052 * math.cos(c)) + V * (0.00105 * math.sin(c))
				u_rat[j] = U
			}
			rb_base := u32(len(m.verts))
			for j in 0 ..< RB_N {
				T_r := safe_norm(q_rat[(j + 1) % RB_N] - q_rat[(j + RB_N - 1) % RB_N], {1, 0, 0})
				U_r := safe_norm(u_rat[j] - T_r * mesh_dot(u_rat[j], T_r), {0, 1, 0})
				V_r := vec3_cross(T_r, U_r)
				for k in 0 ..< 6 {
					phi := math.TAU * f32(k) / 6.0
					N_r := safe_norm(U_r * math.cos(phi) + V_r * math.sin(phi), U_r)
					append(&m.verts, Vertex3D{q_rat[j] + N_r * 0.00128, N_r, r_col, {0.5, 0.5}})
				}
			}
			for j in 0 ..< RB_N {
				jn := (j + 1) % RB_N
				r0 := rb_base + u32(j * 6)
				r1 := rb_base + u32(jn * 6)
				for k in 0 ..< 6 {
					kn := (k + 1) % 6
					emit_indexed_tri_out(m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn), 1e-22)
					emit_indexed_tri_out(m, r0 + u32(k), r1 + u32(kn), r1 + u32(k), 1e-22)
				}
			}
		}
	}

	// 16 transverse rattan rim lashings wrapping tightly around the rim hoop
	lash_alt := Vec4{0.34, 0.205, 0.105, MAT_BAMBOO}
	for i in 0 ..< 16 {
		a := math.TAU * (f32(i) + 0.5) / 16.0
		Da := Vec3{math.cos(a), 0, math.sin(a)}
		O := h + Da * (r_outer + 0.003) + Vec3{0, 0.093, 0}
		lpts: [12]Vec3
		lrad: [12]f32
		lcol: [12]Vec4
		lc := (i % 2 == 0) ? braid_c : lash_alt
		for j in 0 ..< 12 {
			b := math.TAU * f32(j) / 12.0
			lpts[j] = O + (Da * math.cos(b) + Vec3{0, math.sin(b), 0}) * 0.0102
			lrad[j] = 0.00095
			lcol[j] = lc
		}
		add_clean_tube_polyline(m, lpts[:], lrad[:], lcol[:], 4, true, false, {-math.sin(a), 0, math.cos(a)})
	}

	// 48-sector 8-ring fluted carved wooden rain-cap finial atop the douli crown (MAT_WOOD, Agent 015)
	fin_prof := [8][2]f32{
		{0.0148, 0.2630}, {0.0162, 0.2660}, {0.0124, 0.2690}, {0.0108, 0.2720},
		{0.0120, 0.2740}, {0.0112, 0.2760}, {0.0084, 0.2776}, {0.0042, 0.2786},
	}
	fin_sh := [7]f32{0.72, 1.13, 0.83, 1.06, 0.94, 1.10, 0.98}
	fin_wood := Vec4{0.36, 0.205, 0.105, MAT_WOOD}
	FIN_S :: 48
	fg_fin: [8][FIN_S]Vec3
	for r in 0 ..< 8 {
		for i in 0 ..< FIN_S {
			a := math.TAU * f32(i) / f32(FIN_S)
			rad := fin_prof[r][0] * (1.0 + 0.045 * math.cos(8.0 * a))
			fg_fin[r][i] = h + Vec3{rad * math.cos(a), fin_prof[r][1], rad * math.sin(a)}
		}
	}
	for r in 0 ..< 7 {
		dr := fin_prof[r + 1][0] - fin_prof[r][0]
		dy := fin_prof[r + 1][1] - fin_prof[r][1]
		col_f := scale_rgb(fin_wood, fin_sh[r])
		col_f.w = MAT_WOOD
		for i in 0 ..< FIN_S {
			inext := (i + 1) % FIN_S
			mid_a := math.TAU * (f32(i) + 0.5) / f32(FIN_S)
			ref_n := Vec3{math.cos(mid_a) * dy, -dr, math.sin(mid_a) * dy}
			emit_quad_flat_out(m, fg_fin[r][i], fg_fin[r][inext], fg_fin[r + 1][inext], fg_fin[r + 1][i], ref_n, col_f)
		}
	}
	fin_top := h + Vec3{0, 0.279, 0}
	for i in 0 ..< FIN_S {
		inext := (i + 1) % FIN_S
		emit_tri_flat_out(m, fin_top, fg_fin[7][i], fg_fin[7][inext], {0, 1, 0}, scale_rgb(fin_wood, 1.04))
	}

	// Pass-5 96x8 bamboo-node crown collar around wooden finial + 144x6 trefoil cotton chin-cord knot (Agent 017)
	{
		col_base := Vec4{0.625, 0.407, 0.184, MAT_BAMBOO}
		cb_col := u32(len(m.verts))
		for i in 0 ..< 96 {
			a := math.TAU * f32(i) / 96.0
			D := Vec3{math.cos(a), 0, math.sin(a)}
			vc := scale_rgb(col_base, 0.935 + 0.065 * math.cos(16.0 * a))
			vc.w = MAT_BAMBOO
			for j in 0 ..< 8 {
				b := math.TAU * f32(j) / 8.0
				r_c := 0.01585 + 0.00062 * math.cos(8.0 * a) + 0.00118 * math.cos(b)
				P := h + D * r_c + Vec3{0, 0.2661 + 0.00124 * math.sin(b) + 0.00016 * math.sin(16.0 * a), 0}
				N := safe_norm(D * math.cos(b) + Vec3{0, math.sin(b), 0}, D)
				append(&m.verts, Vertex3D{P, N, vc, {0.5, 0.5}})
			}
		}
		for i in 0 ..< 96 {
			inext := (i + 1) % 96
			r0 := cb_col + u32(i * 8)
			r1 := cb_col + u32(inext * 8)
			for j in 0 ..< 8 {
				jn := (j + 1) % 8
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}

		cot_kn := Vec4{0.235, 0.165, 0.105, MAT_MATTE}
		TK_N :: 144
		tk_q: [TK_N]Vec3
		for j in 0 ..< TK_N {
			u := math.TAU * f32(j) / f32(TK_N)
			r_k := 0.00855 + 0.00165 * math.cos(3.0 * u)
			tk_q[j] = tie_end + Vec3{r_k * math.cos(2.0 * u), r_k * math.sin(2.0 * u), 0.00315 * math.sin(3.0 * u)}
		}
		tk_b := u32(len(m.verts))
		for j in 0 ..< TK_N {
			T_k := safe_norm(tk_q[(j + 1) % TK_N] - tk_q[(j + TK_N - 1) % TK_N], {1, 0, 0})
			U_k := safe_norm(Vec3{0, 0, 1} - T_k * T_k.z, {0, 1, 0})
			V_k := vec3_cross(T_k, U_k)
			for k in 0 ..< 6 {
				phi := math.TAU * f32(k) / 6.0
				N_k := safe_norm(U_k * math.cos(phi) + V_k * math.sin(phi), U_k)
				append(&m.verts, Vertex3D{tk_q[j] + N_k * 0.00114, N_k, cot_kn, {0.5, 0.5}})
			}
		}
		for j in 0 ..< TK_N {
			jn := (j + 1) % TK_N
			r0 := tk_b + u32(j * 6)
			r1 := tk_b + u32(jn * 6)
			for k in 0 ..< 6 {
				kn := (k + 1) % 6
				emit_indexed_tri_out(m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(k), r1 + u32(kn), r1 + u32(k), 1e-22)
			}
		}
	}

	// Paired drooping silk chin-cord knot loops hanging beneath tie_end
	for s in ([2]f32{-1.0, 1.0}) {
		k0 := tie_end + Vec3{s * 0.003, -0.003, 0.004}
		k1 := tie_end + Vec3{s * 0.019, -0.003, 0.009}
		k2 := tie_end + Vec3{s * 0.014, -0.024, 0.012}
		k3 := tie_end + Vec3{s * 0.002, -0.006, 0.005}
		lpts: [13]Vec3
		lrad: [13]f32
		lcol: [13]Vec4
		for j in 0 ..= 12 {
			lpts[j] = cubic_bezier(k0, k1, k2, k3, f32(j) / 12.0)
			lrad[j] = 0.00165
			lcol[j] = cord
		}
		add_clean_tube_polyline(m, lpts[:], lrad[:], lcol[:], 5, false, true, {0, 0, 1})
	}
}

// Qing court official hat (nuanmao): 40-seg upturned velvet brim, crimson dome,
// 24 radiating radiant crimson/wine silk fringe strands, fluted brass lotus finial with filigree rings & ruby knob!
@(private="file")
add_qing_official_hat :: proc(m: ^Mesh_Data, p: Vec3) {
	h      := p + Vec3{0, -0.028, 0}
	velvet := Vec4{0.058, 0.048, 0.070, MAT_MATTE}
	welt   := Vec4{0.115, 0.092, 0.125, MAT_MATTE}
	dome   := Vec4{0.42, 0.05, 0.048, MAT_MATTE}
	silk   := Vec4{0.79, 0.085, 0.060, MAT_GLAZED}
	wine   := Vec4{0.56, 0.042, 0.048, MAT_GLAZED}
	gold   := Vec4{0.86, 0.60, 0.22, MAT_GLAZED}
	ruby   := Vec4{0.76, 0.06, 0.08, MAT_GLAZED}

	// Upturned dark velvet court brim + rolled welt rim
	brim := [8][2]f32{
		{0.114, 0.062}, {0.165, 0.068}, {0.198, 0.092},
		{0.204, 0.124}, {0.196, 0.145}, {0.182, 0.152},
		{0.152, 0.146}, {0.122, 0.134},
	}
	add_lathe(m, h, brim[:], 40, velvet, true, true)
	add_sculpted_torus(m, h + Vec3{0, 0.145, 0}, {1, 0, 0}, {0, 0, 1}, 0.194, 0.0055, 40, 8, welt)

	// Conical crimson under-dome
	crown := [6][2]f32{
		{0.150, 0.132}, {0.140, 0.158}, {0.116, 0.184},
		{0.082, 0.206}, {0.044, 0.219}, {0.018, 0.224},
	}
	add_lathe(m, h, crown[:], 40, dome, true, true)

	// Pass-5 40 radiating crimson/wine silk fringe strands conforming smoothly over the crown (33x8 capped clean tubes, Agent 012)!
	for i in 0 ..< 40 {
		a := math.TAU * f32(i) / 40.0
		fc := (i % 4 == 0) ? wine : silk
		ps: [33]Vec3
		rs: [33]f32
		cs: [33]Vec4
		for j in 0 ..< 33 {
			u := f32(j) / 32.0
			kf := u * 5.0
			k := min(int(kf), 4)
			t := kf - f32(k)
			r := lerp_f32(crown[5 - k][0], crown[4 - k][0], t)
			y := lerp_f32(crown[5 - k][1], crown[4 - k][1], t)
			b := a + 0.014 * math.sin(math.PI * u) * math.sin(2.3 * f32(i)) + 0.004 * math.sin(4.0 * math.PI * u)
			rs[j] = 0.0011 + 0.0034 * u
			ps[j] = h + Vec3{(r + 0.00065) * math.cos(b), y + 0.00085, (r + 0.00065) * math.sin(b)}
			vc_f := scale_rgb(fc, 0.92 + 0.12 * math.sin(math.PI * u))
			vc_f.w = fc.w
			cs[j] = vc_f
		}
		add_clean_tube_polyline(m, ps[:], rs[:], cs[:], 8, false, true, {0, 1, 0})
	}

	// 8-petal fluted brass lotus finial seat + twin brass filigree torus rings + ruby rank knob!
	lotus_rings := [5][4]f32{
		{0, 0.218, 0, 0.024}, {0, 0.226, 0, 0.036},
		{0, 0.233, 0, 0.033}, {0, 0.242, 0, 0.020}, {0, 0.251, 0, 0.022},
	}
	add_fluted_loft(m, h, lotus_rings[:], 40, 8, 0.12, 0.0, gold, scale_rgb(gold, 1.06), true, true)
	for fy in ([2]f32{0.227, 0.247}) {
		add_sculpted_torus(m, h + Vec3{0, fy, 0}, {1, 0, 0}, {0, 0, 1}, (fy < 0.24) ? 0.033 : 0.020, 0.0022, 32, 6, gold)
	}
	knob := [5][2]f32{
		{0.015, 0.249}, {0.024, 0.258}, {0.026, 0.270},
		{0.019, 0.281}, {0.008, 0.287},
	}
	add_lathe(m, h, knob[:], 20, ruby, true, true)
	add_faceted_cylinder(m, h + Vec3{0, 0.285, 0}, 0.010, 0.003, 0.012, 16, gold, true)
}

// Structured pleated square scholar's fangjin cap with gold-set jade cabochon medallion,
// 32 sculpted vertical silk crown pleats & twin flowing rear silk ribbons!
@(private="file")
add_scholar_fangjin :: proc(m: ^Mesh_Data, p: Vec3, trim: Vec4) {
	ink  := Vec4{0.065, 0.088, 0.128, MAT_MATTE}
	silk := Vec4{0.105, 0.138, 0.188, MAT_GLAZED}
	fold := Vec4{max(trim.x * 1.15, 0.14), max(trim.y * 1.15, 0.17), max(trim.z * 1.15, 0.22), MAT_MATTE}
	jade := Vec4{0.28, 0.63, 0.48, MAT_GLAZED}
	gold := Vec4{0.80, 0.57, 0.24, MAT_GLAZED}

	// Smooth 48-sector rounded-square stepped headband hugging the cranium
	band_rows := [3][3]f32{
		{0.044, 0.120, 0.126},
		{0.062, 0.126, 0.132},
		{0.082, 0.120, 0.126},
	}
	B_N :: 48
	bg: [3][B_N]Vec3
	for r in 0 ..< 3 {
		for i in 0 ..< B_N {
			a := math.TAU * f32(i) / f32(B_N)
			sx_a, cz_a := math.sin(a), math.cos(a)
			k := 1.0 / math.pow(math.pow(abs(sx_a), 4.0) + math.pow(abs(cz_a), 4.0), 0.25)
			bg[r][i] = p + Vec3{band_rows[r][1] * k * sx_a, band_rows[r][0], -0.004 + band_rows[r][2] * k * cz_a}
		}
	}
	for r in 0 ..< 2 {
		for i in 0 ..< B_N {
			inext := (i + 1) % B_N
			a, b := bg[r][i], bg[r][inext]
			c, d := bg[r + 1][inext], bg[r + 1][i]
			cm := (a + b + c + d) * 0.25
			emit_quad_flat_out(m, a, b, c, d, {cm.x - p.x, 0, cm.z - p.z}, (r == 0) ? ink : silk)
		}
	}

	// Pass-5 gold bezel, 96x12 filigree torus, 24x48 cabochon celadon jade medallion + 16 gold granules (Agent 011)
	F_cl := p + Vec3{0, 0.064, 0.134}
	add_cylinder_between(m, p + Vec3{0, 0.064, 0.124}, F_cl, 0.021, 0.019, 64, gold, true)
	add_sculpted_torus(m, F_cl, {1, 0, 0}, {0, 1, 0}, 0.0165, 0.0025, 96, 12, gold)
	add_sculpted_ellipsoid(m, F_cl, {0.015, 0.015, 0.009}, 0, 24, 48, jade)
	for gk in 0 ..< 16 {
		ag := math.TAU * f32(gk) / 16.0
		add_sculpted_ellipsoid(m, F_cl + Vec3{0.0165 * math.cos(ag), 0.0165 * math.sin(ag), 0.00215}, {0.00086, 0.00086, 0.00064}, 0, 6, 10, gold)
	}

	// Pass-5 48-pleat harmonic square superellipse fangjin crown (FN=576, 24 smooth-indexed rings, Agent 011)!
	FN :: 576
	prof := [9][3]f32{
		{0.082, 0.103, 0.0000}, {0.086, 0.105, 0.0010}, {0.105, 0.104, 0.0030},
		{0.145, 0.103, 0.0035}, {0.192, 0.104, 0.0030}, {0.197, 0.105, 0.0000},
		{0.201, 0.112, 0.0000}, {0.216, 0.112, 0.0000}, {0.222, 0.106, 0.0000},
	}
	// Subdivide prof[0..5] into 4 linear intervals each (21 rings: 0..20) + prof[6..8] (rings 21..23) -> 24 rings
	f_rings: [24][3]f32
	for sp in 0 ..< 5 {
		for sub in 0 ..< 4 {
			t := f32(sub) / 4.0
			for c_k in 0 ..< 3 {
				f_rings[sp * 4 + sub][c_k] = lerp_f32(prof[sp][c_k], prof[sp + 1][c_k], t)
			}
		}
	}
	f_rings[20] = prof[5]
	f_rings[21] = prof[6]
	f_rings[22] = prof[7]
	f_rings[23] = prof[8]

	fg := make([][FN]Vec3, 24)
	defer delete(fg)
	fc_g := make([][FN]Vec4, 24)
	defer delete(fc_g)
	for r in 0 ..< 24 {
		h_r := (f_rings[r][0] - 0.082) / 0.140
		for i in 0 ..< FN {
			a := math.TAU * f32(i) / f32(FN)
			x, z := math.sin(a), math.cos(a)
			k := math.pow(math.pow(abs(x), 12.0) + math.pow(abs(z), 12.0), -1.0 / 12.0)
			w_pl := 48.0 * a + 0.22 * math.sin(math.PI * h_r)
			rad := k * (f_rings[r][1] + f_rings[r][2] * (0.74 * math.cos(w_pl) + 0.19 * math.cos(2.0 * w_pl) + 0.07 * math.cos(3.0 * w_pl)))
			fg[r][i] = p + Vec3{x * rad, f_rings[r][0], z * rad - 0.004}
			vc := scale_rgb(silk, 0.88 + 0.12 * math.cos(w_pl))
			vc.w = MAT_GLAZED
			fc_g[r][i] = vc
		}
	}
	// Shared indexed smooth pleated side wall (rings 0..20)
	f_base := u32(len(m.verts))
	for r in 0 ..= 20 {
		for i in 0 ..< FN {
			out_r := safe_norm({fg[r][i].x - p.x, 0, fg[r][i].z - (p.z - 0.004)}, {0, 0, 1})
			da := fg[r][(i + 1) % FN] - fg[r][(i + FN - 1) % FN]
			dy := fg[min(r + 1, 20)][i] - fg[max(r - 1, 0)][i]
			nv := safe_norm(vec3_cross(da, dy), out_r)
			if mesh_dot(nv, out_r) < 0 { nv = -nv }
			append(&m.verts, Vertex3D{fg[r][i], nv, fc_g[r][i], {f32(i) / f32(FN), f32(r) / 20.0}})
		}
	}
	for r in 0 ..< 20 {
		r0 := f_base + u32(r * FN)
		r1 := f_base + u32((r + 1) * FN)
		for i in 0 ..< FN {
			j := (i + 1) % FN
			emit_indexed_tri_out(m, r0 + u32(i), r0 + u32(j), r1 + u32(j), 1e-20)
			emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(j), r1 + u32(i), 1e-20)
		}
	}
	// Crisp split-normal roof eaves & flat roof cap (rings 20..23)
	for r in 20 ..< 23 {
		for i in 0 ..< FN {
			j := (i + 1) % FN
			out_r := safe_norm({fg[r][i].x - p.x, 0.15, fg[r][i].z - (p.z - 0.004)}, {0, 1, 0})
			emit_quad_flat_out(m, fg[r][i], fg[r][j], fg[r + 1][j], fg[r + 1][i], out_r, silk)
		}
	}
	roof_c := p + Vec3{0, 0.222, -0.004}
	rc_i := u32(len(m.verts))
	append(&m.verts, Vertex3D{roof_c, {0, 1, 0}, ink, {0.5, 0.5}})
	rrim := u32(len(m.verts))
	for i in 0 ..< FN {
		append(&m.verts, Vertex3D{fg[23][i], {0, 1, 0}, ink, {0.5, 0.5}})
	}
	for i in 0 ..< FN {
		j := (i + 1) % FN
		emit_indexed_tri_out(m, rc_i, rrim + u32(i), rrim + u32(j), 1e-20)
	}

	// Twin closed gold couching border threads around the pleated fangjin roof eaves (192x6, Recipe 007)
	g_thread := scale_rgb(gold, 0.78)
	g_thread.w = MAT_GLAZED
	for y_th in ([2]f32{0.2035, 0.2135}) {
		tpts: [192]Vec3
		trad: [192]f32
		tcol: [192]Vec4
		for i in 0 ..< 192 {
			a := math.TAU * f32(i) / 192.0
			x, z := math.sin(a), math.cos(a)
			k := math.pow(math.pow(abs(x), 12.0) + math.pow(abs(z), 12.0), -1.0 / 12.0)
			tpts[i] = p + Vec3{0.112 * k * x, y_th, 0.112 * k * z - 0.004}
			trad[i] = 0.00052
			tcol[i] = g_thread
		}
		add_clean_tube_polyline(m, tpts[:], trad[:], tcol[:], 6, true, false, {0, 1, 0})
	}

	// Pass-5 twin gracefully undulating rear silk fangjin ribbon tails (piaodai, 96x28 wrapped sweeps, Agent 011)!
	for s in ([2]f32{-1.0, 1.0}) {
		r0 := p + Vec3{s * 0.060,  0.072, -0.125}
		r1 := p + Vec3{s * 0.092,  0.005, -0.163}
		r2 := p + Vec3{s * 0.049, -0.120, -0.176}
		r3 := p + Vec3{s * 0.080, -0.203, -0.182}
		PL :: 96
		PS :: 28
		pg_p := make([][PS]Vec3, PL + 1, context.temp_allocator)
		pr_p := make([][PS]Vec3, PL + 1, context.temp_allocator)
		pc_p := make([][PS]Vec4, PL + 1, context.temp_allocator)
		pctr: [PL + 1]Vec3
		ptan: [PL + 1]Vec3
		for i in 0 ..= PL {
			u := f32(i) / f32(PL)
			C := cubic_bezier(r0, r1, r2, r3, u)
			pctr[i] = C
			dp := ((r1 - r0) * ((1.0 - u) * (1.0 - u)) + (r2 - r1) * (2.0 * u * (1.0 - u)) + (r3 - r2) * (u * u)) * 3.0
			T := safe_norm(dp, {0, -1, 0})
			ptan[i] = T
			A := safe_norm(vec3_cross(T, {0, 0, 1}), {1, 0, 0})
			B := vec3_cross(T, A)
			tw := 0.14 * s * math.sin(math.PI * u)
			ct, st_t := math.cos(tw), math.sin(tw)
			U := A * ct + B * st_t
			V := B * ct - A * st_t
			w_r := 0.017 * (1.0 - 0.24 * u)
			d_r := 0.0022 * (1.0 - 0.30 * u)
			for j in 0 ..< PS {
				q := math.TAU * f32(j) / f32(PS)
				cq, sq := math.cos(q), math.sin(q)
				cq2 := cq * cq
				cq4 := cq2 * cq2
				off := U * (w_r * cq) + V * (d_r * sq + 0.00052 * math.sin(4.0 * math.PI * cq) * math.sin(math.PI * u))
				pg_p[i][j] = C + off
				pr_p[i][j] = safe_norm(U * (cq / w_r) + V * (sq / d_r), off)
				vc := mix_rgb(ink, fold, 0.32 + 0.35 * max(f32(0.0), sq) + 0.22 * cq4 * cq4)
				vc.w = MAT_MATTE
				pc_p[i][j] = vc
			}
		}
		pb := u32(len(m.verts))
		for i in 0 ..= PL {
			for j in 0 ..< PS {
				da := pg_p[i][(j + 1) % PS] - pg_p[i][(j + PS - 1) % PS]
				du := pg_p[min(i + 1, PL)][j] - pg_p[max(i - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, du), pr_p[i][j])
				if mesh_dot(nv, pr_p[i][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{pg_p[i][j], nv, pc_p[i][j], {f32(j) / f32(PS), f32(i) / f32(PL)}})
			}
		}
		for i in 0 ..< PL {
			row0 := pb + u32(i * PS)
			row1 := pb + u32((i + 1) * PS)
			for j in 0 ..< PS {
				jn := (j + 1) % PS
				emit_indexed_tri_out(m, row0 + u32(j), row0 + u32(jn), row1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, row0 + u32(j), row1 + u32(jn), row1 + u32(j), 1e-22)
			}
		}
		// Flat root & tip ribbon caps
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : PL
			cn := (end_k == 0) ? -ptan[0] : ptan[PL]
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{pctr[ri], cn, ink, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< PS {
				append(&m.verts, Vertex3D{pg_p[ri][j], cn, ink, {0.5, 0.5}})
			}
			for j in 0 ..< PS {
				jn := (j + 1) % PS
				if end_k == 0 {
					emit_indexed_tri_out(m, ci, rim + u32(jn), rim + u32(j), 1e-22)
				} else {
					emit_indexed_tri_out(m, ci, rim + u32(j), rim + u32(jn), 1e-22)
				}
			}
		}
	}
}

@(private="file")
add_qing_headgear :: proc(m: ^Mesh_Data, p: Vec3, style: string, trim: Vec4) {
	silk  := Vec4{0.09, 0.125, 0.165, MAT_GLAZED}
	rib_c := Vec4{0.16, 0.22, 0.25, MAT_GLAZED}
	gold  := Vec4{0.84, 0.61, 0.24, MAT_GLAZED}
	pearl := Vec4{0.94, 0.91, 0.80, MAT_GLAZED}

	switch style {
	case "douli":
		add_woven_douli(m, p, 0.405)
	case "merchant":
		add_woven_douli(m, p, 0.386)
	case "official":
		add_qing_official_hat(m, p)
	case "scholar":
		add_scholar_fangjin(m, p, trim)
	case "monk":
		// Serene shaved Chan monk cranium (folded kasaya & carved wooden fozhu added in add_monk_mala!)
	case: // "guapimao" -- 48-sector 6-panel ribbed silk cap with stepped band, gilt piping & luminous pearl button!
		cap_prof := [7][2]f32{
			{0.124, 0.038}, {0.128, 0.060}, {0.124, 0.088},
			{0.112, 0.118}, {0.092, 0.142}, {0.056, 0.160}, {0.016, 0.170},
		}
		N_CAP :: 48
		cg: [7][N_CAP]Vec3
		for r in 0 ..< 7 {
			u := (cap_prof[r][1] - 0.038) / 0.132
			for i in 0 ..< N_CAP {
				a := math.TAU * f32(i) / f32(N_CAP)
				s3 := math.sin(3.0 * a)
				swell := 0.0038 * math.sin(math.PI * u) * s3 * s3
				rad := cap_prof[r][0] + swell
				cg[r][i] = p + Vec3{rad * math.sin(a), cap_prof[r][1], rad * math.cos(a)}
			}
		}
		c_base := u32(len(m.verts))
		for r in 0 ..< 7 {
			for i in 0 ..< N_CAP {
				da := cg[r][(i + 1) % N_CAP] - cg[r][(i + N_CAP - 1) % N_CAP]
				dr := cg[min(r + 1, 6)][i] - cg[max(r - 1, 0)][i]
				out_r := safe_norm(cg[r][i] - (p + Vec3{0, 0.04, 0}), {0, 1, 0})
				n := safe_norm(vec3_cross(da, dr), out_r)
				if mesh_dot(n, out_r) < 0 {
					n = -n
				}
				gore := (i / 8) % 2
				vc := (gore == 0) ? silk : scale_rgb(silk, 1.12)
				append(&m.verts, Vertex3D{cg[r][i], n, vc, {f32(i) / f32(N_CAP), f32(r) / 6.0}})
			}
		}
		for r in 0 ..< 6 {
			for i in 0 ..< N_CAP {
				inext := (i + 1) % N_CAP
				a := c_base + u32(r * N_CAP + i)
				b := c_base + u32(r * N_CAP + inext)
				c := c_base + u32((r + 1) * N_CAP + inext)
				d := c_base + u32((r + 1) * N_CAP + i)
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, m.verts[a].normal) >= 0 {
					append(&m.indices, a, b, c, a, c, d)
				} else {
					append(&m.indices, a, c, b, a, d, c)
				}
			}
		}
		// 6 raised curved meridian seam ribs between the 6 silk panels
		for k in 0 ..< 6 {
			a := f32(k) * (math.TAU / 6.0)
			rpts: [7]Vec3
			rrad: [7]f32
			for r in 0 ..< 7 {
				rad := cap_prof[r][0] + 0.0022
				rpts[r] = p + Vec3{rad * math.sin(a), cap_prof[r][1], rad * math.cos(a)}
				rrad[r] = 0.0024
			}
			add_tube_path(m, rpts[:], rrad[:], 6, rib_c, false)
		}
		// Stepped brim band + twin gilt piping rings + brass lotus socket + luminous pearl button!
		band_prof := [4][2]f32{{0.127, 0.035}, {0.132, 0.039}, {0.132, 0.058}, {0.128, 0.063}}
		add_lathe(m, p, band_prof[:], 36, trim, false, false)
		add_sculpted_torus(m, p + Vec3{0, 0.040, 0}, {1, 0, 0}, {0, 0, 1}, 0.132, 0.0020, 36, 6, gold)
		add_sculpted_torus(m, p + Vec3{0, 0.058, 0}, {1, 0, 0}, {0, 0, 1}, 0.132, 0.0020, 36, 6, gold)
		add_faceted_cylinder(m, p + Vec3{0, 0.166, 0}, 0.025, 0.018, 0.015, 20, gold, true)
		add_sculpted_ellipsoid(m, p + Vec3{0, 0.189, 0}, {0.017, 0.016, 0.017}, 0, 10, 20, pearl)
	}
}

// Dramatic asymmetric folded saffron Chan monk kasaya shoulder cloak, brass clasp ring
// & 24 individually turned grooved wooden fozhu prayer beads!
@(private="file")
add_monk_mala :: proc(m: ^Mesh_Data, head_p: Vec3) {
	p      := head_p
	seated := p.y < 1.40
	s_y: f32 = seated ? 0.84 : 1.0
	ochre  := Vec4{0.73, 0.37, 0.11, MAT_MATTE}
	saff   := Vec4{0.83, 0.44, 0.11, MAT_MATTE}
	rust   := Vec4{0.48, 0.18, 0.065, MAT_MATTE}
	gold   := Vec4{0.90, 0.60, 0.21, MAT_MATTE}
	wood   := Vec4{0.28, 0.12, 0.05, MAT_WOOD}
	honey  := Vec4{0.51, 0.26, 0.10, MAT_WOOD}
	groove := Vec4{0.13, 0.05, 0.02, MAT_WOOD}
	jade   := Vec4{0.24, 0.54, 0.39, MAT_GLAZED}

	// Smooth sculpted asymmetric left-shoulder kasaya mantle + front & rear smooth pleated drape grids!
	add_sculpted_ellipsoid(m, p + Vec3{-0.184, -0.272 * s_y, 0.002}, {0.097, 0.045 * s_y, 0.131}, 0, 10, 24, rust)
	add_sculpted_ellipsoid(m, p + Vec3{-0.168, -0.242 * s_y, 0.012}, {0.093, 0.036 * s_y, 0.126}, 0, 10, 24, saff)

	// Pass-5 draped multi-harmonic saffron-ochre folded kasaya shoulder pleats (64x48 per side, Agent 002)!
	NT :: 64
	NU :: 48
	for side_z in ([2]f32{1.0, -1.0}) {
		kg := make([][NU + 1]Vec3, NT + 1)
		defer delete(kg)
		kn := make([][NU + 1]Vec3, NT + 1)
		defer delete(kn)
		kf2 := make([][NU + 1]f32, NT + 1)
		defer delete(kf2)
		for i in 0 ..= NT {
			t := f32(i) / f32(NT)
			arc := math.sin(math.PI * t)
			w := 0.095 + 0.016 * arc - 0.014 * t
			for j in 0 ..= NU {
				u := f32(j) / f32(NU)
				x := -0.145 + 0.248 * t + (2.0 * u - 1.0) * w
				y := (-0.230 - 0.385 * t + 0.036 * (2.0 * u - 1.0) - 0.015 * arc) * s_y - 0.009 * s_y * arc * math.sin(math.PI * u)
				phi := math.PI * (4.0 * u + 0.065 * arc + 0.042 * arc * math.sin(math.TAU * u))
				f_w := math.sin(phi)
				f2 := f_w * f_w
				h := (0.008 + 0.004 * arc) * f2 + 0.00165 * arc * f2 * math.sin(2.0 * phi + 0.65) + 0.00055 * arc * math.sin(6.0 * phi)
				z := side_z * (0.150 + 0.022 * arc - 0.022 * t * t - 0.028 * (x / 0.25) * (x / 0.25) + h + 0.008)
				kg[i][j] = p + Vec3{x, y, z}
				kf2[i][j] = f2
			}
		}
		for i in 0 ..= NT {
			for j in 0 ..= NU {
				du := kg[i][min(j + 1, NU)] - kg[i][max(j - 1, 0)]
				dt := kg[min(i + 1, NT)][j] - kg[max(i - 1, 0)][j]
				n := safe_norm(vec3_cross(du, dt), {0, 0, side_z})
				if n.z * side_z < 0 {
					n = -n
				}
				kn[i][j] = n
			}
		}
		kb := u32(len(m.verts))
		for i in 0 ..= NT {
			for j in 0 ..= NU {
				vc := (j < 12) ? rust : ((j < 24) ? ochre : ((j >= 45) ? gold : saff))
				vc = char_ao(vc, 0.095 * (1.0 - kf2[i][j]), 0.25 * kn[i][j].y)
				vc.w = MAT_MATTE
				append(&m.verts, Vertex3D{kg[i][j], kn[i][j], vc, {f32(j) / f32(NU), f32(i) / f32(NT)}})
			}
		}
		st := u32(NU + 1)
		for i in 0 ..< NT {
			for j in 0 ..< NU {
				a := kb + u32(i) * st + u32(j)
				b := a + 1
				c := a + st + 1
				d := a + st
				emit_indexed_tri_out(m, a, b, c, 1e-18)
				emit_indexed_tri_out(m, a, c, d, 1e-18)
			}
		}
	}
	// Pass-4 deeply engraved 128x20 dual-harmonic bronze kasaya clasp ring + clasp tongue pin (Agent 014)!
	{
		cl_c := p + Vec3{-0.168, -0.247 * s_y, 0.150}
		CL_A :: 128
		CL_B :: 20
		cp_g := make([][CL_B]Vec3, CL_A, context.temp_allocator)
		cl_n := make([][CL_B]Vec3, CL_A, context.temp_allocator)
		cl_c4 := make([][CL_B]Vec4, CL_A, context.temp_allocator)
		br_hi := Vec4{0.76, 0.465, 0.175, MAT_GLAZED}
		br_lo := Vec4{0.295, 0.143, 0.047, MAT_GLAZED}
		for i in 0 ..< CL_A {
			a := math.TAU * f32(i) / f32(CL_A)
			D := Vec3{math.cos(a), math.sin(a), 0.0}
			for j in 0 ..< CL_B {
				b := math.TAU * f32(j) / f32(CL_B)
				E := 0.5 + 0.5 * math.cos(12.0 * a + 2.0 * b)
				F := 0.5 + 0.5 * math.cos(24.0 * a - 2.0 * b)
				r_cl := 0.0036 - 0.00038 * E * E - 0.00016 * F * F
				L := D * math.cos(b) + Vec3{0, 0, math.sin(b)}
				cp_g[i][j] = cl_c + D * 0.020 + L * r_cl
				cl_n[i][j] = L
				vc := mix_rgb(br_hi, br_lo, clamp(E * E + 0.35 * F * F, f32(0.0), f32(1.0)))
				vc.w = MAT_GLAZED
				cl_c4[i][j] = vc
			}
		}
		cb_idx := u32(len(m.verts))
		for i in 0 ..< CL_A {
			ip := (i + CL_A - 1) % CL_A
			inext := (i + 1) % CL_A
			for j in 0 ..< CL_B {
				jp := (j + CL_B - 1) % CL_B
				jn := (j + 1) % CL_B
				da := cp_g[inext][j] - cp_g[ip][j]
				db := cp_g[i][jn] - cp_g[i][jp]
				nv := safe_norm(vec3_cross(da, db), cl_n[i][j])
				if mesh_dot(nv, cl_n[i][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{cp_g[i][j], nv, cl_c4[i][j], {f32(i) / f32(CL_A), f32(j) / f32(CL_B)}})
			}
		}
		for i in 0 ..< CL_A {
			inext := (i + 1) % CL_A
			r0 := cb_idx + u32(i * CL_B)
			r1 := cb_idx + u32(inext * CL_B)
			for j in 0 ..< CL_B {
				jn := (j + 1) % CL_B
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		add_clean_tube_seg(m, cl_c + Vec3{-0.019, 0, 0.001}, cl_c + Vec3{0.018, 0, 0.001}, 0.0017, 0.0011, 12, br_hi, br_hi, true, true)
	}

	// 24 Pass-4 flat-faceted sandalwood fozhu prayer beads strung on a continuous cord
	// with 24x8 knotted crimson silk spacers, 4 hanging crimson tassel drops & jade guru bead (Agent 014)!
	N_BEADS :: 24
	cord_pts: [N_BEADS + 1]Vec3
	cord_rad: [N_BEADS + 1]f32
	for i in 0 ..= N_BEADS {
		a := math.PI * f32(i) / f32(N_BEADS)
		f_s := math.sin(a)
		cord_pts[i] = p + Vec3{
			-0.168 * math.cos(a),
			(-0.234 - 0.245 * f_s) * s_y,
			 0.130 + 0.088 * f_s,
		}
		cord_rad[i] = 0.0040
	}
	add_tube_path(m, cord_pts[:], cord_rad[:], 6, groove, false)

	// 24 interlocked 24x8 twin-loop crimson silk spacers + 4 crimson knot & 6-strand tassel drops
	silk_a := Vec4{0.53, 0.034, 0.041, MAT_MATTE}
	silk_b := Vec4{0.78, 0.095, 0.064, MAT_MATTE}
	for i in 0 ..< N_BEADS {
		A := cord_pts[i]
		B := cord_pts[i + 1]
		C := (A + B) * 0.5
		T := safe_norm(B - A, {1, 0, 0})
		U := safe_norm(vec3_cross(T, {0, 0, 1}), {0, 1, 0})
		V := vec3_cross(T, U)
		for s_k in ([2]f32{-1.0, 1.0}) {
			ax_v := safe_norm(V + T * (s_k * 0.46), V)
			sc := (s_k < 0) ? silk_a : silk_b
			add_sculpted_torus(m, C + T * (s_k * 0.00072), U, ax_v, 0.00465, 0.00118, 24, 8, sc)
		}
		if i == 4 || i == 8 || i == 15 || i == 19 {
			K := C + Vec3{0, -0.004, 0.004}
			add_sculpted_ellipsoid(m, K, {0.0048, 0.0056, 0.0048}, 0, 8, 12, silk_a)
			for j in 0 ..< 6 {
				ang := math.TAU * f32(j) / 6.0
				tpts: [9]Vec3
				trad: [9]f32
				tcol: [9]Vec4
				tc := (j % 2 == 0) ? silk_a : silk_b
				for k in 0 ..= 8 {
					t := f32(k) / 8.0
					r_t := 0.0014 + 0.0024 * t
					tpts[k] = K + Vec3{r_t * math.cos(ang + 1.2 * t), -(0.003 + 0.026 * t) * s_y, 0.002 * t + r_t * math.sin(ang + 1.2 * t)}
					trad[k] = 0.00072 - 0.00025 * t
					tcol[k] = tc
				}
				add_clean_tube_polyline(m, tpts[:], trad[:], tcol[:], 6, false, true, {0, 0, 1})
			}
		}
	}

	for i in 0 ..= N_BEADS {
		q := cord_pts[i]
		is_guru := (i == N_BEADS / 2)
		if is_guru {
			add_sculpted_ellipsoid(m, q + Vec3{0, -0.016, 0.008}, {0.019, 0.022, 0.016}, 0, 8, 16, jade)
			add_cylinder_between(m, q + Vec3{0, -0.036, 0.008}, q + Vec3{0, -0.078, 0.010}, 0.0045, 0.0085, 8, rust, true)
		} else {
			// Pass-5 32-sector x 12-latitude carved wood-grain sandalwood prayer bead + twin dark groove rings (Agent 002)!
			T_b := safe_norm(cord_pts[min(i + 1, N_BEADS)] - cord_pts[max(i - 1, 0)], {1, 0, 0})
			U_b := safe_norm(vec3_cross(T_b, {0, 0, 1}), {0, 1, 0})
			V_b := vec3_cross(T_b, U_b)
			col := (i % 3 == 0) ? honey : wood
			BS :: 32
			BL :: 12
			bg_b: [BL - 1][BS]Vec3
			for k in 1 ..< BL {
				b := math.PI * f32(k) / f32(BL)
				sb := math.sin(b)
				for j in 0 ..< BS {
					a := math.TAU * f32(j) / f32(BS) + 0.4 * f32(i)
					g_w := math.sin(5.0 * a + 1.35 * math.sin(3.0 * b) + 0.73 * f32(i))
					R_b := 0.0108 * sb * (1.0 - 0.033 * math.cos(6.0 * b)) * (1.0 - 0.012 * g_w * g_w * sb)
					bg_b[k - 1][j] = q + T_b * (0.0105 * math.cos(b)) + (U_b * math.cos(a) + V_b * math.sin(a)) * R_b
				}
			}
			pole_hi := q + T_b * 0.0105
			pole_lo := q - T_b * 0.0105
			for j in 0 ..< BS {
				jn := (j + 1) % BS
				am := math.TAU * (f32(j) + 0.5) / f32(BS) + 0.4 * f32(i)
				b0 := math.PI * 0.5 / f32(BL)
				b1 := math.PI * (f32(BL) - 0.5) / f32(BL)
				g0 := math.sin(5.0 * am + 1.35 * math.sin(3.0 * b0) + 0.73 * f32(i))
				g1 := math.sin(5.0 * am + 1.35 * math.sin(3.0 * b1) + 0.73 * f32(i))
				c0 := scale_rgb(col, 0.89 + 0.11 * g0 * g0); c0.w = MAT_WOOD
				c1 := scale_rgb(col, 0.89 + 0.11 * g1 * g1); c1.w = MAT_WOOD
				m0 := (pole_hi + bg_b[0][j] + bg_b[0][jn]) * (1.0 / 3.0) - q
				emit_tri_flat_out(m, pole_hi, bg_b[0][j], bg_b[0][jn], m0, c0)
				m1 := (pole_lo + bg_b[BL - 2][jn] + bg_b[BL - 2][j]) * (1.0 / 3.0) - q
				emit_tri_flat_out(m, pole_lo, bg_b[BL - 2][jn], bg_b[BL - 2][j], m1, c1)
			}
			for k in 0 ..< BL - 2 {
				bm := math.PI * (f32(k) + 1.5) / f32(BL)
				for j in 0 ..< BS {
					jn := (j + 1) % BS
					a0, b0 := bg_b[k][j], bg_b[k][jn]
					c0, d0 := bg_b[k + 1][jn], bg_b[k + 1][j]
					am := math.TAU * (f32(j) + 0.5) / f32(BS) + 0.4 * f32(i)
					gm := math.sin(5.0 * am + 1.35 * math.sin(3.0 * bm) + 0.73 * f32(i))
					fc := scale_rgb(col, 0.89 + 0.11 * gm * gm)
					fc.w = MAT_WOOD
					out0 := (a0 + b0 + c0) * (1.0 / 3.0) - q
					out1 := (a0 + c0 + d0) * (1.0 / 3.0) - q
					emit_tri_flat_out(m, a0, b0, c0, out0, fc)
					emit_tri_flat_out(m, a0, c0, d0, out1, fc)
				}
			}
			// Twin carved equatorial groove rings per bead
			for gs in ([2]f32{-1.0, 1.0}) {
				add_sculpted_torus(m, q + T_b * (gs * 0.00385), U_b, V_b, 0.01005, 0.00048, 20, 6, groove)
			}
		}
	}

	// Turned thick-walled wooden alms bowl strapped at right hip (standing only, clear of seated lap!)
	if !seated {
		bc := Vec3{0.185, 0.805, 0.185}
		bowl_prof := [14][2]f32{
			{0.030, -0.048}, {0.036, -0.048}, {0.039, -0.045}, {0.052, -0.039},
			{0.063, -0.025}, {0.071, -0.006}, {0.074,  0.016}, {0.074,  0.026},
			{0.072,  0.030}, {0.068,  0.032}, {0.064,  0.028}, {0.060,  0.004},
			{0.050, -0.018}, {0.030, -0.032},
		}
		add_lathe(m, bc, bowl_prof[:], 36, wood, true, true)
		add_sculpted_torus(m, bc + Vec3{0, 0.030, 0}, {1, 0, 0}, {0, 0, 1}, 0.072, 0.0032, 36, 8, honey)
		add_cylinder_between(m, bc + Vec3{-0.045, 0.028, -0.045}, {0.135, 0.910, 0.110}, 0.0045, 0.0045, 6, rust, false)
	}
}


// =========================================================================
// 4G. LOCKED ARTICULATED CHARACTER SUB-MESHES (TEAM M1 <-> RENDERER CONTRACT)
// =========================================================================

// 1. Lao Gu's articulated free left arm: continuous 16-sector indigo sleeve with folded cloth elbow pleats,
//    wrapped linen arm-guard, patched indigo copyist cuff with cream inner trim & running stitches,
//    and sculpted 5-plane hand with opposable thumb!
//    Pivoted at EXACT shoulder {0, 0, 0}, attached by renderer.odin at {-0.21, 1.28, 0.0}.
build_merchant_arm_l_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 32768)
	reserve(&m.indices, 196608)
	indigo   := Vec4{0.16, 0.255, 0.385, MAT_MATTE}
	ind_grv  := Vec4{0.105, 0.175, 0.280, MAT_MATTE}
	ind_cuff := Vec4{0.115, 0.190, 0.310, MAT_MATTE}
	magua    := Vec4{0.105, 0.150, 0.215, MAT_MATTE}
	guard_c  := Vec4{0.28, 0.33, 0.35, MAT_MATTE}
	bind_a   := Vec4{0.58, 0.54, 0.44, MAT_MATTE}
	bind_b   := Vec4{0.48, 0.45, 0.36, MAT_MATTE}
	cuff     := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
	patch    := Vec4{0.23, 0.335, 0.450, MAT_MATTE}
	stitch   := Vec4{0.80, 0.73, 0.56, MAT_MATTE}

	S := Vec3{ 0.000,  0.000, 0.000}
	E := Vec3{-0.100, -0.210, 0.032}
	W := Vec3{-0.165, -0.405, 0.072}

	eval_arm_c :: proc(S, E, W: Vec3, s_mm: f32) -> Vec3 {
		if s_mm <= 210.0 {
			return lerp_vec3(S, E, clamp(s_mm / 210.0, f32(0.0), f32(1.0)))
		}
		return lerp_vec3(E, W, clamp((s_mm - 210.0) / 195.0, f32(0.0), f32(1.0)))
	}

	// Pass-5 smooth 48-sector x 43-ring folded cloth sleeve from shoulder through elbow pleats -> forearm -> patched cuff!
	arm_prof := [22][4]f32{
		{  0, 96, 94, 0}, { 45, 92, 91, 0}, {100, 86, 85, 0}, {152, 79, 78, 0},
		{174, 83, 81, 0}, {184, 73, 72, 1}, {193, 84, 81, 0}, {202, 74, 72, 1},
		{212, 82, 79, 0}, {222, 72, 70, 1}, {232, 79, 76, 0}, {244, 70, 69, 1},
		{256, 73, 71, 0}, {270, 65, 64, 0}, {278, 63, 62, 2}, {315, 59, 58, 2},
		{352, 54, 53, 2}, {362, 57, 56, 3}, {368, 60, 59, 4}, {392, 56, 55, 3},
		{400, 56, 55, 4}, {405, 50, 49, 4},
	}
	AR_N :: 43
	ASEG :: 48
	ag := make([][ASEG]Vec3, AR_N, context.temp_allocator)
	ac: [AR_N]Vec3
	az_id: [AR_N]int
	for r in 0 ..< AR_N {
		k0 := min(r / 2, 20)
		fr := f32(r - k0 * 2) * 0.5
		s_mm := lerp_f32(arm_prof[k0][0], arm_prof[k0 + 1][0], fr)
		rx   := lerp_f32(arm_prof[k0][1], arm_prof[k0 + 1][1], fr) * 0.001
		rz   := lerp_f32(arm_prof[k0][2], arm_prof[k0 + 1][2], fr) * 0.001
		az_id[r] = int(arm_prof[(fr < 0.5) ? k0 : (k0 + 1)][3])
		c0 := eval_arm_c(S, E, W, s_mm)
		ac[r] = c0
		tg := safe_norm(eval_arm_c(S, E, W, min(s_mm + 4.0, 405.0)) - eval_arm_c(S, E, W, max(s_mm - 4.0, 0.0)), {0, -1, 0})
		B := safe_norm(vec3_cross(tg, {1, 0, 0}), {0, 0, 1})
		A := safe_norm(vec3_cross(B, tg), {1, 0, 0})
		for j in 0 ..< ASEG {
			a := math.TAU * f32(j) / f32(ASEG)
			dr := (s_mm < 272.0) ? (0.0018 * math.cos(7.0 * a + 0.022 * s_mm)) : 0.0
			s_shift := 3.5 * math.sin(2.0 * a + 0.04 * s_mm) * clamp(1.0 - abs(s_mm - 210.0) / 55.0, f32(0.0), f32(1.0))
			c_p := eval_arm_c(S, E, W, clamp(s_mm + s_shift, f32(0.0), f32(405.0)))
			ag[r][j] = c_p + A * ((rx + dr) * math.cos(a)) + B * ((rz + dr) * math.sin(a))
		}
	}
	ab := u32(len(m.verts))
	for r in 0 ..< AR_N {
		z_id := az_id[r]
		col := indigo
		switch z_id {
		case 1: col = ind_grv
		case 2: col = guard_c
		case 3: col = ind_cuff
		case 4: col = cuff
		}
		for j in 0 ..< ASEG {
			da := ag[r][(j + 1) % ASEG] - ag[r][(j + ASEG - 1) % ASEG]
			ds := ag[min(r + 1, AR_N - 1)][j] - ag[max(r - 1, 0)][j]
			out_r := safe_norm(ag[r][j] - ac[r], {1, 0, 0})
			n := safe_norm(vec3_cross(da, ds), out_r)
			if mesh_dot(n, out_r) < 0 {
				n = -n
			}
			vc := char_ao(col, (z_id == 1) ? f32(0.10) : f32(0.0), 0.25 * n.y)
			append(&m.verts, Vertex3D{ag[r][j], n, vc, {f32(j) / f32(ASEG), f32(r) / f32(AR_N - 1)}})
		}
	}
	for r in 0 ..< AR_N - 1 {
		for j in 0 ..< ASEG {
			jn := (j + 1) % ASEG
			a := ab + u32(r * ASEG + j)
			b := ab + u32(r * ASEG + jn)
			c := ab + u32((r + 1) * ASEG + jn)
			d := ab + u32((r + 1) * ASEG + j)
			emit_indexed_tri_out(&m, a, b, c, 1e-20)
			emit_indexed_tri_out(&m, a, c, d, 1e-20)
		}
	}

	// Helical cloth bindings wrapped around forearm guard (s = 282..354mm)
	HB_N :: 48
	hb_pts: [HB_N + 1]Vec3
	hb_rad: [HB_N + 1]f32
	for i in 0 ..= HB_N {
		u := f32(i) / f32(HB_N)
		s_mm := lerp_f32(282.0, 354.0, u)
		r_g  := lerp_f32(0.064, 0.055, u)
		c0   := eval_arm_c(S, E, W, s_mm)
		tg   := safe_norm(W - E, {0, -1, 0})
		B    := safe_norm(vec3_cross(tg, {1, 0, 0}), {0, 0, 1})
		A    := safe_norm(vec3_cross(B, tg), {1, 0, 0})
		ang  := math.TAU * 3.5 * u
		hb_pts[i] = c0 + A * (r_g * math.cos(ang)) + B * (r_g * math.sin(ang))
		hb_rad[i] = 0.0040
	}
	add_tube_path(&m, hb_pts[:], hb_rad[:], 8, bind_a, true)
	add_cylinder_between(&m, eval_arm_c(S, E, W, 310), eval_arm_c(S, E, W, 326), 0.061, 0.059, 24, bind_b, false)

	// Conformal patched cloth square + tiny running hemp stitches on outer patched indigo cuff
	dir_f := safe_norm(W - E, {0, -1, 0})
	out_l := safe_norm({-1.0, 0.0, 0.25}, {-1, 0, 0})
	p_c := eval_arm_c(S, E, W, 382.0) + out_l * 0.058
	add_beveled_box(&m, p_c, {0.010, 0.036, 0.036}, 0.22, 0.002, patch)
	for si in 0 ..< 4 {
		dy := -0.013 + f32(si) * 0.0088
		sp0 := p_c + dir_f * dy + out_l * 0.0055 + Vec3{0, 0, -0.015}
		sp1 := p_c + dir_f * dy + out_l * 0.0055 + Vec3{0, 0,  0.015}
		add_cylinder_between(&m, sp0, sp1, 0.0011, 0.0011, 6, stitch, true)
	}

	// Lao Gu left elbow 12x12 cross-stitched wear patch sampled directly from ag[r][j]!
	{
		flax  := Vec4{0.79, 0.687, 0.478, MAT_MATTE}
		faded := Vec4{0.224, 0.316, 0.418, MAT_MATTE}
		wear  := Vec4{0.151, 0.219, 0.305, MAT_MATTE}
		an := make([][ASEG]Vec3, AR_N, context.temp_allocator)
		for r in 0 ..< AR_N {
			for j in 0 ..< ASEG {
				da := ag[r][(j + 1) % ASEG] - ag[r][(j + ASEG - 1) % ASEG]
				ds := ag[min(r + 1, AR_N - 1)][j] - ag[max(r - 1, 0)][j]
				out_r := safe_norm(ag[r][j] - ac[r], {-1, 0, 0})
				nv := safe_norm(vec3_cross(da, ds), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				an[r][j] = nv
			}
		}
		pg: [13][13]Vec3
		pn: [13][13]Vec3
		for iy in 0 ..= 12 {
			b := f32(iy) / 6.0 - 1.0
			for ix in 0 ..= 12 {
				a := f32(ix) / 6.0 - 1.0
				rf := clamp(16.0 + 5.70 * b, f32(0.0), f32(AR_N - 2) + 0.999)
				jf := math.mod(24.0 + 3.30 * a + 0.24 * b, f32(ASEG))
				if jf < 0 { jf += f32(ASEG) }
				r0 := int(math.floor(rf))
				r1 := min(r0 + 1, AR_N - 1)
				tr := rf - f32(r0)
				j0 := int(math.floor(jf)) % ASEG
				j1 := (j0 + 1) % ASEG
				tj := jf - math.floor(jf)
				p0 := lerp_vec3(ag[r0][j0], ag[r0][j1], tj)
				p1 := lerp_vec3(ag[r1][j0], ag[r1][j1], tj)
				n0 := lerp_vec3(an[r0][j0], an[r0][j1], tj)
				n1 := lerp_vec3(an[r1][j0], an[r1][j1], tj)
				sp := lerp_vec3(p0, p1, tr)
				sn := safe_norm(lerp_vec3(n0, n1, tr), {-1, 0, 0})
				lift := 0.00110 + 0.00032 * (1.0 - a * a) * (1.0 - b * b)
				pg[iy][ix] = sp + sn * lift
				pn[iy][ix] = sn
			}
		}
		emit_cross_stitched_patch(&m, &pg, &pn, wear, faded, flax)
	}

	// True 5-finger articulated hanging hand!
	add_standing_hand(&m, W, dir_f, {1.0, 0.0, 0.0}, false)

	// Smooth axisymmetric X-aligned magua deltoid shoulder cap concealing +-0.55 rad arm swing (Agent 023)!
	add_deltoid_cap(&m, 0.104, 0.100, 0.100, magua)
	return m
}

// 2. Lao Gu's articulated twin CURVED HEXAGONAL WOVEN-WICKER TEA CHESTS:
//    Pass-4 ultra-crisp checkerboard over-under woven split-bamboo, dark inner bamboo liner,
//    braided 288x7 rattan rim, paired forged iron C-hooks, hinged ajar lid flap with 7 splints,
//    peeking paper-wrapped pleated tea cakes, and cinnabar silk tag with gold calligraphy bars (Agent 010)!
//    Pivoted at EXACT local {0, 0, 0} (= {0.0, 1.292, -0.135} in merchant space)
//    with twin hooks at {+-0.655, 0.0, 0.0} and chest bottoms at y = -0.660!
build_merchant_baskets_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 163840)
	reserve(&m.indices, 983040)
	cedar   := Vec4{0.34, 0.20, 0.11, MAT_WOOD}
	liner_c := Vec4{0.145, 0.078, 0.035, MAT_BAMBOO}
	wicker  := Vec4{0.58, 0.40, 0.20, MAT_BAMBOO}
	wicker2 := Vec4{0.66, 0.48, 0.24, MAT_BAMBOO}
	bamboo  := Vec4{0.73, 0.55, 0.27, MAT_BAMBOO}
	hemp    := Vec4{0.54, 0.41, 0.23, MAT_MATTE}
	hemp2   := Vec4{0.44, 0.32, 0.17, MAT_MATTE}
	leather := Vec4{0.27, 0.125, 0.065, MAT_MATTE}
	brass   := Vec4{0.82, 0.59, 0.25, MAT_GLAZED}
	gold_t  := Vec4{0.94, 0.705, 0.285, MAT_GLAZED}
	iron_h  := Vec4{0.185, 0.166, 0.145, MAT_GLAZED}
	cinn    := Vec4{0.68, 0.16, 0.10, MAT_MATTE}
	paper   := Vec4{0.78, 0.635, 0.405, MAT_MATTE}
	cotton  := Vec4{0.835, 0.745, 0.565, MAT_MATTE}
	tea     := Vec4{0.205, 0.115, 0.055, MAT_MATTE}
	silk    := Vec4{0.805, 0.195, 0.105, MAT_MATTE}

	chest_r :: proc(y: f32) -> f32 {
		h := clamp(y / 0.265, f32(0.0), f32(1.0))
		return 0.136 + 0.032 * h + 0.006 * math.sin(math.PI * h)
	}

	for s in ([2]f32{-1.0, 1.0}) {
		x := s * 0.655
		hook := Vec3{x, 0.0, 0.0}
		c := Vec3{x, -0.660, 0.0}

		// Cinnabar load-bearing pole-lashing collar + turned multi-bevel brass ring at EXACT hook {+-0.655, 0, 0}!
		add_faceted_cylinder_between(&m, hook - Vec3{0.044, 0, 0}, hook + Vec3{0.044, 0, 0}, 0.032, 0.032, 16, cinn, true)
		{
			b_prof := [6][2]f32{
				{-0.015, 0.032}, {-0.014, 0.034}, {-0.012, 0.036},
				{ 0.012, 0.036}, { 0.014, 0.034}, { 0.015, 0.032},
			}
			for i in 0 ..< 16 {
				a := math.TAU * f32(i) / 16.0
				b := math.TAU * f32((i + 1) % 16) / 16.0
				u := Vec3{0, math.sin(a), -math.cos(a)}
				v := Vec3{0, math.sin(b), -math.cos(b)}
				for j in 0 ..< 5 {
					x0, r0 := b_prof[j][0], b_prof[j][1]
					x1, r1 := b_prof[j + 1][0], b_prof[j + 1][1]
					p0 := hook + Vec3{x0, 0, 0}
					q0 := hook + Vec3{x1, 0, 0}
					emit_quad_flat_out(&m, p0 + u * r0, p0 + v * r0, q0 + v * r1, q0 + u * r1, u + v, brass)
				}
			}
		}

		// Pass-4 paired forged iron suspension C-hooks & lower tapered shackles (Agent 010)!
		for h_s in ([2]f32{-1.0, 1.0}) {
			hpts: [33]Vec3
			hrad: [33]f32
			for j in 0 ..= 32 {
				ang := (-155.0 + 310.0 * f32(j) / 32.0) * (math.PI / 180.0)
				hpts[j] = hook + Vec3{h_s * 0.010, -0.009 + 0.041 * math.cos(ang), 0.041 * math.sin(ang)}
				hrad[j] = 0.0034 + 0.00065 * math.sin(math.PI * f32(j) / 32.0)
			}
			add_tube_path(&m, hpts[:], hrad[:], 8, iron_h, true)
			add_clean_tube_seg(&m, hpts[0], hook + Vec3{h_s * 0.010, -0.056, 0}, 0.0034, 0.0027, 8, iron_h, iron_h, true, true)
			add_clean_tube_seg(&m, hpts[32], hook + Vec3{h_s * 0.010, -0.056, 0}, 0.0034, 0.0027, 8, iron_h, iron_h, true, true)
		}

		// Helical hemp lashing coils flanking the hook collar along the pole axis (X)
		for side_x in ([2]f32{-1.0, 1.0}) {
			coil_pts: [25]Vec3
			coil_rad: [25]f32
			for k in 0 ..= 24 {
				v := f32(k) / 24.0
				ang := math.TAU * 3.0 * v
				coil_pts[k] = hook + Vec3{side_x * (0.017 + 0.024 * v), 0.0335 * math.cos(ang), 0.0335 * math.sin(ang)}
				coil_rad[k] = 0.0028
			}
			add_tube_path(&m, coil_pts[:], coil_rad[:], 6, hemp, true)
		}
		add_rope_coil(&m, hook + Vec3{0, -0.041, 0}, 0.014, 0.0045, 4, 0.0085, hemp)

		// Pass-5 four 3-strand 49-station braided hemp slings + slip-knots connecting hook to 36x10 forged iron dome eyes (Agent 006)!
		eye_y: f32 = 0.312 - 0.028 * (0.095 / 0.172) * (0.095 / 0.172) + 0.007
		for i in 0 ..< 4 {
			a := f32(i) * (math.PI * 0.5) + math.PI * 0.25
			dir := Vec3{math.cos(a), 0, math.sin(a)}
			q := c + dir * 0.095 + Vec3{0, eye_y, 0}
			// Forged iron 36x10 eye torus with hammered minor-radius facets
			{
				u_e := safe_norm(dir, {1, 0, 0})
				v_e := Vec3{0, 1, 0}
				w_e := vec3_cross(u_e, v_e)
				eb_i := u32(len(m.verts))
				for mi in 0 ..< 36 {
					ang_m := math.TAU * f32(mi) / 36.0
					rad_m := u_e * math.cos(ang_m) + v_e * math.sin(ang_m)
					rc_m := q + rad_m * 0.011
					min_r := 0.0030 * (1.0 + 0.055 * math.cos(8.0 * ang_m))
					for nj in 0 ..< 10 {
						ang_n := math.TAU * f32(nj) / 10.0
						nrm := safe_norm(rad_m * math.cos(ang_n) + w_e * math.sin(ang_n), rad_m)
						append(&m.verts, Vertex3D{rc_m + nrm * min_r, nrm, iron_h, {f32(mi) / 36.0, f32(nj) / 10.0}})
					}
				}
				for mi in 0 ..< 36 {
					mn := (mi + 1) % 36
					r0 := eb_i + u32(mi * 10)
					r1 := eb_i + u32(mn * 10)
					for nj in 0 ..< 10 {
						nn := (nj + 1) % 10
						emit_indexed_tri_out(&m, r0 + u32(nj), r1 + u32(nj), r1 + u32(nn), 1e-22)
						emit_indexed_tri_out(&m, r0 + u32(nj), r1 + u32(nn), r0 + u32(nn), 1e-22)
					}
				}
			}
			add_clean_tube_seg(&m, q - Vec3{0, 0.012, 0}, q - Vec3{0, 0.005, 0}, 0.0062, 0.0044, 10, brass, brass, true, true)

			p0 := hook + dir * 0.012 + Vec3{0, -0.056, 0}
			e0 := q + Vec3{0, 0.011, 0}
			t_ax := safe_norm(e0 - p0, {0, -1, 0})
			b_ax := safe_norm(vec3_cross(t_ax, dir), {1, 0, 0})
			n_ax := vec3_cross(b_ax, t_ax)
			for j in 0 ..< 3 {
				pts: [49]Vec3
				rr: [49]f32
				for k in 0 ..= 48 {
					v := f32(k) / 48.0
					ang := math.TAU * (6.0 * v + f32(j) / 3.0)
					pts[k] = p0 + (e0 - p0) * v + (b_ax * math.cos(ang) + n_ax * math.sin(ang)) * 0.0022
					rr[k] = 0.00192
				}
				add_tube_path(&m, pts[:], rr[:], 6, (j == 1) ? hemp2 : hemp, true)
			}
			// Helical slip-knot binding at eye e0 + tucked tail
			sk_pts: [37]Vec3
			sk_rad: [37]f32
			sk_col: [37]Vec4
			for k in 0 ..= 32 {
				t_s := f32(k) / 32.0
				a_s := math.TAU * 2.5 * t_s
				A_s := e0 - t_ax * (0.009 + 0.012 * t_s)
				sk_pts[k] = A_s + (b_ax * math.cos(a_s) + n_ax * math.sin(a_s)) * 0.0051
				sk_rad[k] = 0.00165
				sk_col[k] = hemp2
			}
			tuck_start := sk_pts[32]
			tuck_end   := e0 - t_ax * 0.025
			for tk in 1 ..= 4 {
				u_t := f32(tk) / 4.0
				sk_pts[32 + tk] = lerp_vec3(tuck_start, tuck_end, u_t)
				sk_rad[32 + tk] = lerp_f32(0.00155, 0.00055, u_t)
				sk_col[32 + tk] = hemp2
			}
			add_clean_tube_polyline(&m, sk_pts[:], sk_rad[:], sk_col[:], 6, false, true, b_ax)
		}

		// Curved belly-tapered hexagonal cedar inner core (y = 0..0.258)
		core_prof := [6][2]f32{
			{chest_r(0.000) - 0.005, 0.000}, {chest_r(0.055) - 0.005, 0.055},
			{chest_r(0.115) - 0.005, 0.115}, {chest_r(0.175) - 0.005, 0.175},
			{chest_r(0.230) - 0.005, 0.230}, {chest_r(0.258) - 0.005, 0.258},
		}
		add_lathe(&m, c, core_prof[:], 6, cedar, true, true)

		// PASS-5 ULTRA-FINE 2-OVER/2-UNDER DIAGONAL TWILL SPLIT-BAMBOO WEAVE (18x18 x 6 crowned splints, Agent 006)!
		twill_W :: proc(t: f32) -> f32 {
			return clamp(1.41421356 * math.cos(math.PI * 0.5 * (t - 0.5)), f32(-1.0), f32(1.0))
		}
		NW_T :: 18
		NH_T :: 18
		LU_T :: 36 // 37 longitudinal weft stations
		LV_T :: 36 // 37 longitudinal warp stations

		for fi in 0 ..< 6 {
			am := (f32(fi) + 0.5) * (math.TAU / 6.0)
			fn := Vec3{math.cos(am), 0, math.sin(am)}
			fu := Vec3{-math.sin(am), 0, math.cos(am)}

			// Dark woven bamboo shadow liner (25x15 face grid) recessed cleanly behind weave splints
			lb := u32(len(m.verts))
			for iy in 0 ..= 14 {
				vy := lerp_f32(0.008, 0.256, f32(iy) / 14.0)
				rl := chest_r(vy) - 0.0035
				for ix in 0 ..= 24 {
					ux := f32(ix) / 24.0
					P := c + fn * (0.8660254 * rl) + fu * ((ux - 0.5) * rl) + Vec3{0, vy, 0}
					append(&m.verts, Vertex3D{P, fn, liner_c, {ux, f32(iy) / 14.0}})
				}
			}
			for iy in 0 ..< 14 {
				for ix in 0 ..< 24 {
					a_i := lb + u32(iy * 25 + ix)
					b_i := a_i + 1
					c_i := a_i + 26
					d_i := a_i + 25
					emit_indexed_tri_out(&m, a_i, b_i, c_i, 1e-18)
					emit_indexed_tri_out(&m, a_i, c_i, d_i, 1e-18)
				}
			}

			// 18 horizontal 2-over/2-under diagonal twill weft courses (37x6 indexed grids per hex face)
			for jw in 0 ..< NH_T {
				wc := (jw % 3 == 0) ? wicker2 : wicker
				sg: [LU_T + 1][6]Vec3
				for i_u in 0 ..= LU_T {
					u := f32(i_u) / f32(LU_T)
					wv := twill_W(f32(NW_T) * u - 0.5 - f32(jw))
					for k in 0 ..< 6 {
						b := f32(k) / 5.0 - 0.5
						y_p := 0.008 + 0.248 * (f32(jw) + 0.5 + 0.92 * b) / f32(NH_T)
						r_p := chest_r(y_p)
						d_w := 0.00165 + 0.00115 * wv + 0.00032 * (1.0 - 4.0 * b * b)
						sg[i_u][k] = c + fn * (0.8660254 * r_p + d_w) + fu * ((u - 0.5) * r_p) + Vec3{0, y_p, 0}
					}
				}
				hb := u32(len(m.verts))
				for i_u in 0 ..= LU_T {
					for k in 0 ..< 6 {
						du := sg[min(i_u + 1, LU_T)][k] - sg[max(i_u - 1, 0)][k]
						dv := sg[i_u][min(k + 1, 5)] - sg[i_u][max(k - 1, 0)]
						nv := safe_norm(vec3_cross(du, dv), fn)
						if mesh_dot(nv, fn) < 0 { nv = -nv }
						vc := (k == 0 || k == 5) ? scale_rgb(wc, 0.82) : ((k == 2 || k == 3) ? scale_rgb(wc, 1.04) : wc)
						vc.w = MAT_BAMBOO
						append(&m.verts, Vertex3D{sg[i_u][k], nv, vc, {f32(i_u) / f32(LU_T), f32(k) / 5.0}})
					}
				}
				for i_u in 0 ..< LU_T {
					for k in 0 ..< 5 {
						a_i := hb + u32(i_u * 6 + k)
						b_i := hb + u32((i_u + 1) * 6 + k)
						c_i := b_i + 1
						d_i := a_i + 1
						emit_indexed_tri_out(&m, a_i, b_i, c_i, 1e-18)
						emit_indexed_tri_out(&m, a_i, c_i, d_i, 1e-18)
					}
				}
			}

			// 18 vertical 2-over/2-under diagonal twill warp splints (37x6 indexed grids per hex face)
			for jw in 0 ..< NW_T {
				bc := (jw % 4 == 0) ? wicker2 : bamboo
				vg: [LV_T + 1][6]Vec3
				for i_v in 0 ..= LV_T {
					v := f32(i_v) / f32(LV_T)
					y_p := 0.008 + 0.248 * v
					r_p := chest_r(y_p)
					wv := twill_W(f32(jw) - (f32(NH_T) * v - 0.5))
					for k in 0 ..< 6 {
						b := f32(k) / 5.0 - 0.5
						u := (f32(jw) + 0.5 + 0.90 * b) / f32(NW_T)
						d_w := 0.00165 - 0.00115 * wv + 0.00029 * (1.0 - 4.0 * b * b)
						vg[i_v][k] = c + fn * (0.8660254 * r_p + d_w) + fu * ((u - 0.5) * r_p) + Vec3{0, y_p, 0}
					}
				}
				vb := u32(len(m.verts))
				for i_v in 0 ..= LV_T {
					for k in 0 ..< 6 {
						du := vg[min(i_v + 1, LV_T)][k] - vg[max(i_v - 1, 0)][k]
						dv := vg[i_v][min(k + 1, 5)] - vg[i_v][max(k - 1, 0)]
						nv := safe_norm(vec3_cross(du, dv), fn)
						if mesh_dot(nv, fn) < 0 { nv = -nv }
						vc := (k == 0 || k == 5) ? scale_rgb(bc, 0.82) : ((k == 2 || k == 3) ? scale_rgb(bc, 1.04) : bc)
						vc.w = MAT_BAMBOO
						append(&m.verts, Vertex3D{vg[i_v][k], nv, vc, {f32(k) / 5.0, f32(i_v) / f32(LV_T)}})
					}
				}
				for i_v in 0 ..< LV_T {
					for k in 0 ..< 5 {
						a_i := vb + u32(i_v * 6 + k)
						b_i := vb + u32((i_v + 1) * 6 + k)
						c_i := b_i + 1
						d_i := a_i + 1
						emit_indexed_tri_out(&m, a_i, b_i, c_i, 1e-18)
						emit_indexed_tri_out(&m, a_i, c_i, d_i, 1e-18)
					}
				}
			}
		}

		// Pass-4 twin closed 288x7 twisted braided rattan upper rim tubes (18 complete twists, Agent 010)!
		for l in 0 ..< 2 {
			br_pts := make([]Vec3, 288, context.temp_allocator)
			br_rad := make([]f32, 288, context.temp_allocator)
			br_col := make([]Vec4, 288, context.temp_allocator)
			col_r := (l == 0) ? wicker2 : bamboo
			for j in 0 ..< 288 {
				fi := j / 48
				u := f32(j % 48) / 48.0
				a0 := f32(fi) * (math.TAU / 6.0)
				a1 := f32((fi + 1) % 6) * (math.TAU / 6.0)
				A_c := Vec3{math.cos(a0), 0, math.sin(a0)}
				B_c := Vec3{math.cos(a1), 0, math.sin(a1)}
				D_h := A_c + (B_c - A_c) * u
				D_n := safe_norm(D_h, A_c)
				ang := math.TAU * 18.0 * f32(j) / 288.0 + math.PI * f32(l)
				br_pts[j] = c + D_h * 0.1735 + Vec3{0, 0.251, 0} + (D_n * math.cos(ang) + Vec3{0, math.sin(ang), 0}) * 0.00315
				br_rad[j] = 0.00255
				br_col[j] = col_r
			}
			add_clean_tube_polyline(&m, br_pts, br_rad, br_col, 7, true, false, {0, 1, 0})
		}

		// Upper, middle & lower structural reinforcing hoops (brass top/bottom, cedar center)
		hoop_ys := [3]f32{0.016, 0.132, 0.252}
		for hi in 0 ..< 3 {
			yh := hoop_ys[hi]
			rh := chest_r(yh) + 0.0055
			hc := (hi == 1) ? cedar : brass
			hpts: [7]Vec3
			hrad: [7]f32
			for k in 0 ..= 6 {
				ak := f32(k % 6) * (math.TAU / 6.0)
				hpts[k] = c + Vec3{math.cos(ak) * rh, yh, math.sin(ak) * rh}
				hrad[k] = 0.0075
			}
			add_tube_path(&m, hpts[:], hrad[:], 6, hc, false)
		}

		// 6 vertical cedar corner posts + twin rattan reinforcing ribs + tapered stitched riveted leather corner cuffs!
		for ci in 0 ..< 6 {
			a := f32(ci) * (math.TAU / 6.0)
			ca, sa := math.cos(a), math.sin(a)
			D := Vec3{ca, 0, sa}
			T_c := Vec3{-sa, 0, ca}
			p0 := c + D * (chest_r(0.002) + 0.002) + Vec3{0, 0.002, 0}
			p1 := c + D * (chest_r(0.264) + 0.002) + Vec3{0, 0.264, 0}
			add_faceted_cylinder_between(&m, p0, p1, 0.011, 0.011, 8, cedar, true)

			// Pass-5 twin curved split-rattan corner ribs (33x7 each, Agent 006)
			for h_r in ([2]f32{-1.0, 1.0}) {
				rpts: [33]Vec3
				rrad: [33]f32
				rcol: [33]Vec4
				rc_rib := (h_r < 0) ? bamboo : wicker
				for ri in 0 ..= 32 {
					t_r := f32(ri) / 32.0
					yr := 0.020 + 0.226 * t_r
					rpts[ri] = c + D * (chest_r(yr) + 0.0108) + T_c * (h_r * 0.0062) + Vec3{0, yr, 0}
					rrad[ri] = 0.0021 + 0.00035 * math.sin(math.PI * t_r)
					rcol[ri] = rc_rib
				}
				add_clean_tube_polyline(&m, rpts[:], rrad[:], rcol[:], 7, false, true, D)
			}

			for cy_c in ([2]f32{0.036, 0.224}) {
				rc := chest_r(cy_c) + 0.003
				cc := c + D * rc + Vec3{0, cy_c, 0}
				cuff_p := [4][2]f32{{0.011, -0.019}, {0.014, -0.016}, {0.014, 0.016}, {0.011, 0.019}}
				add_lathe(&m, cc, cuff_p[:], 10, leather, true, true)
				for st_s in ([2]f32{-0.007, 0.007}) {
					for sk in 0 ..< 4 {
						sy := cy_c - 0.012 + 0.008 * f32(sk)
						sp_c := c + D * (rc + 0.0132) + T_c * st_s + Vec3{0, sy, 0}
						add_cylinder_between(&m, sp_c - Vec3{0, 0.002, 0}, sp_c + Vec3{0, 0.002, 0}, 0.0008, 0.0008, 5, hemp, true)
					}
				}
				add_sculpted_ellipsoid(&m, c + D * (rc + 0.0145) + Vec3{0, cy_c, 0}, {0.0038, 0.0038, 0.0038}, 0, 5, 10, brass)
			}
		}

		// Beveled overhanging hexagonal cedar rim + smooth domed woven hexagonal basket lid + ajar hinged flap!
		lid_prof := [4][2]f32{{0.178, 0.258}, {0.184, 0.262}, {0.184, 0.280}, {0.172, 0.284}}
		add_lathe(&m, c, lid_prof[:], 6, cedar, true, false)

		DR :: 8
		DS :: 30
		dg: [DR][DS]Vec3
		for k in 0 ..< DR {
			R := 0.172 * (1.0 - f32(k) / f32(DR))
			Y := 0.312 - 0.028 * (R / 0.172) * (R / 0.172)
			for i in 0 ..< DS {
				th := math.TAU * f32(i) / f32(DS)
				rem := math.mod(th, math.PI / 3.0) - math.PI / 6.0
				hex_k := 0.8660254 / math.cos(rem)
				rad := R * hex_k
				dg[k][i] = c + Vec3{rad * math.cos(th), Y, rad * math.sin(th)}
			}
		}
		apex := c + Vec3{0, 0.312, 0}
		for k in 0 ..< DR - 1 {
			col_d := (k % 2 == 0) ? bamboo : wicker2
			for i in 0 ..< DS {
				if k >= 1 && k < 5 && i >= 6 && i < 9 {
					continue
				}
				inext := (i + 1) % DS
				emit_quad_flat_out(&m, dg[k][i], dg[k][inext], dg[k + 1][inext], dg[k + 1][i], {0, 1, 0}, col_d)
			}
		}
		for i in 0 ..< DS {
			inext := (i + 1) % DS
			emit_tri_flat_out(&m, dg[DR - 1][i], dg[DR - 1][inext], apex, {0, 1, 0}, bamboo)
		}

		// Pass-4 hinged ajar wicker lid flap lifted smoothly up to +0.019m (hinged at k=5) + 7 raised splints!
		fg_flap: [5][4]Vec3
		for kf in 0 ..= 4 {
			k_orig := 1 + kf
			lift_y := 0.019 * f32(5 - k_orig) / 4.0
			for ii in 0 ..= 3 {
				fg_flap[kf][ii] = dg[k_orig][6 + ii] + Vec3{0, lift_y, 0}
			}
		}
		for kf in 0 ..< 4 {
			for ii in 0 ..< 3 {
				emit_quad_flat_out(&m, fg_flap[kf][ii], fg_flap[kf][ii + 1], fg_flap[kf + 1][ii + 1], fg_flap[kf + 1][ii], {0, 1, 0}, wicker2)
			}
		}
		for sj in 0 ..< 7 {
			u_ang := (f32(sj) + 0.5) / 7.0 * 3.0
			i0 := min(int(u_ang), 2)
			fi_u := u_ang - f32(i0)
			th := math.TAU * (6.0 + u_ang) / f32(DS)
			tang := Vec3{-math.sin(th), 0, math.cos(th)} * 0.0018
			sp_a: [17]Vec3
			sp_b: [17]Vec3
			for t_i in 0 ..= 16 {
				v_k := f32(t_i) / 16.0 * 4.0
				k0 := min(int(v_k), 3)
				fr := v_k - f32(k0)
				p0 := lerp_vec3(fg_flap[k0][i0], fg_flap[k0][i0 + 1], fi_u)
				p1 := lerp_vec3(fg_flap[k0 + 1][i0], fg_flap[k0 + 1][i0 + 1], fi_u)
				bp := lerp_vec3(p0, p1, fr) + Vec3{0, 0.0009, 0}
				sp_a[t_i] = bp - tang
				sp_b[t_i] = bp + tang
			}
			for t_i in 0 ..< 16 {
				emit_quad_flat_out(&m, sp_a[t_i], sp_b[t_i], sp_b[t_i + 1], sp_a[t_i + 1], {0, 1, 0}, bamboo)
			}
		}

		// Pass-5 2x2 layered cotton-wrapped aged Pu'er tea bricks with fold seams & cinnabar seals peeking under ajar lid (Agent 006)!
		{
			half := Vec3{0.0145, 0.0045, 0.0210}
			bev  :: f32(0.0016)
			inner_h := half - Vec3{bev, bev, bev}
			face_n := [6]Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}
			face_u := [6]Vec3{{0, 0, 1}, {0, 0, -1}, {1, 0, 0}, {1, 0, 0}, {-1, 0, 0}, {1, 0, 0}}
			face_v := [6]Vec3{{0, 1, 0}, {0, 1, 0}, {0, 0, 1}, {0, 0, -1}, {0, 1, 0}, {0, 1, 0}}

			for l_b in 0 ..< 2 {
				for h_b in ([2]f32{-1.0, 1.0}) {
					B_pk := c + Vec3{h_b * 0.0155, 0.2825 + 0.0095 * f32(l_b), 0.099}
					// Rounded beveled cotton-wrapped brick (6 indexed 9x9 face grids)
					for fi_b in 0 ..< 6 {
						fn_b := face_n[fi_b]
						fu_b := face_u[fi_b]
						fv_b := face_v[fi_b]
						bg_pk: [9][9]Vec3
						bn_pk: [9][9]Vec3
						for iv in 0 ..< 9 {
							v := 2.0 * f32(iv) / 8.0 - 1.0
							for iu in 0 ..< 9 {
								u := 2.0 * f32(iu) / 8.0 - 1.0
								loc := (fn_b + fu_b * u + fv_b * v) * half
								q_cl := Vec3{
									clamp(loc.x, -inner_h.x, inner_h.x),
									clamp(loc.y, -inner_h.y, inner_h.y),
									clamp(loc.z, -inner_h.z, inner_h.z),
								}
								N_b := safe_norm(loc - q_cl, fn_b)
								bg_pk[iv][iu] = B_pk + q_cl + N_b * bev
								bn_pk[iv][iu] = N_b
							}
						}
						bb_pk := u32(len(m.verts))
						for iv in 0 ..< 9 {
							for iu in 0 ..< 9 {
								sh := (fi_b == 2) ? f32(1.03) : ((fi_b == 3) ? f32(0.84) : f32(0.95))
								vc := scale_rgb(cotton, sh)
								vc.w = MAT_MATTE
								append(&m.verts, Vertex3D{bg_pk[iv][iu], bn_pk[iv][iu], vc, {f32(iu) / 8.0, f32(iv) / 8.0}})
							}
						}
						for iv in 0 ..< 8 {
							for iu in 0 ..< 8 {
								a0 := bb_pk + u32(iv * 9 + iu)
								a1 := a0 + 1
								b0 := a0 + 9
								b1 := b0 + 1
								emit_indexed_tri_out(&m, a0, a1, b1, 1e-22)
								emit_indexed_tri_out(&m, a0, b1, b0, 1e-22)
							}
						}
					}
					// 5 diagonal cotton fold seam ridges across brick top face
					for fi_r in 0 ..< 5 {
						zr := -0.016 + 0.007 * f32(fi_r)
						add_clean_tube_seg(
							&m,
							B_pk + Vec3{-0.011, 0.0046, zr},
							B_pk + Vec3{ 0.011, 0.0046, zr + 0.003},
							0.00032, 0.00032, 5, paper, paper, true, true,
						)
					}
					// Exposed aged dark Pu'er tea end inset peeking at +Z end of wrapper
					tz_f := B_pk.z + 0.02115
					emit_quad_flat_out(
						&m,
						{B_pk.x - 0.009, B_pk.y - 0.002, tz_f},
						{B_pk.x + 0.009, B_pk.y - 0.002, tz_f},
						{B_pk.x + 0.009, B_pk.y + 0.002, tz_f},
						{B_pk.x - 0.009, B_pk.y + 0.002, tz_f},
						{0, 0, 1}, tea,
					)
					// Upper brick red cinnabar seal & crossed brush-stroke paper characters
					if l_b == 1 {
						S_c := B_pk + Vec3{0, 0.00495, 0.010}
						add_clean_tube_seg(&m, S_c - Vec3{0, 0.00055, 0}, S_c, 0.0042, 0.0042, 16, cinn, cinn, false, true)
						sy_c := S_c.y + 0.00010
						emit_quad_flat_out(
							&m,
							{S_c.x - 0.0024, sy_c, S_c.z - 0.00028},
							{S_c.x + 0.0024, sy_c, S_c.z - 0.00028},
							{S_c.x + 0.0024, sy_c, S_c.z + 0.00028},
							{S_c.x - 0.0024, sy_c, S_c.z + 0.00028},
							{0, 1, 0}, paper,
						)
						emit_quad_flat_out(
							&m,
							{S_c.x - 0.00028, sy_c + 0.00004, S_c.z - 0.0024},
							{S_c.x + 0.00028, sy_c + 0.00004, S_c.z - 0.0024},
							{S_c.x + 0.00028, sy_c + 0.00004, S_c.z + 0.0024},
							{S_c.x - 0.00028, sy_c + 0.00004, S_c.z + 0.0024},
							{0, 1, 0}, paper,
						)
					}
				}
			}
		}

		// Central cinnabar ring-torus handle & brass finial collar on dome apex
		add_sculpted_torus(&m, c + Vec3{0, 0.321, 0}, {1, 0, 0}, {0, 1, 0}, 0.013, 0.0034, 24, 8, cinn)
		add_sculpted_ellipsoid(&m, c + Vec3{0, 0.313, 0}, {0.016, 0.005, 0.016}, 0, 5, 12, brass)

		// Decorative outer cinnabar basket tassel + dangling cinnabar silk merchant tag with brass seal & gold calligraphy!
		ts_top := c + Vec3{s * 0.180, 0.258, 0}
		add_cylinder_between(&m, ts_top, ts_top - Vec3{0, 0.024, 0}, 0.009, 0.012, 10, brass, true)
		add_cylinder_between(&m, ts_top - Vec3{0, 0.024, 0}, ts_top - Vec3{0, 0.105, 0}, 0.010, 0.018, 12, cinn, true)

		tag_a := c + Vec3{s * 0.174, 0.257, 0.026}
		add_clean_tube_seg(&m, ts_top, tag_a, 0.0014, 0.0014, 6, hemp, hemp, true, true)
		tg_f: [13][3]Vec3
		tg_b: [13][3]Vec3
		for j in 0 ..= 12 {
			v := f32(j) / 12.0
			for ui in 0 ..< 3 {
				u := f32(ui - 1)
				pt := tag_a + Vec3{s * (0.004 * math.sin(math.PI * v) + 0.001 * u * u), -0.074 * v, 0.011 * u + 0.004 * v}
				tg_f[j][ui] = pt
				tg_b[j][ui] = pt - Vec3{s * 0.0006, 0, 0}
			}
		}
		for j in 0 ..< 12 {
			for ui in 0 ..< 2 {
				emit_quad_flat_out(&m, tg_f[j][ui], tg_f[j][ui + 1], tg_f[j + 1][ui + 1], tg_f[j + 1][ui], {s, 0, 0}, silk)
				emit_quad_flat_out(&m, tg_b[j][ui], tg_b[j + 1][ui], tg_b[j + 1][ui + 1], tg_b[j][ui + 1], {-s, 0, 0}, cinn)
			}
			emit_quad_flat_out(&m, tg_f[j][0], tg_b[j][0], tg_b[j + 1][0], tg_f[j + 1][0], {0, 0, -1}, cinn)
			emit_quad_flat_out(&m, tg_f[j][2], tg_f[j + 1][2], tg_b[j + 1][2], tg_b[j][2], {0, 0, 1}, cinn)
		}
		for ui in 0 ..< 2 {
			emit_quad_flat_out(&m, tg_f[0][ui], tg_b[0][ui], tg_b[0][ui + 1], tg_f[0][ui + 1], {0, 1, 0}, cinn)
			emit_quad_flat_out(&m, tg_f[12][ui], tg_f[12][ui + 1], tg_b[12][ui + 1], tg_b[12][ui], {0, -1, 0}, cinn)
		}
		// 5 raised gold calligraphy brush-stroke bars evaluated on tg_f
		eval_tg_f :: proc(tg_f: ^[13][3]Vec3, u, v, s: f32) -> Vec3 {
			vf := clamp(v * 12.0, f32(0.0), f32(11.999))
			j0 := int(vf)
			fj := vf - f32(j0)
			uf := clamp(u + 1.0, f32(0.0), f32(1.999))
			u0 := int(uf)
			fu := uf - f32(u0)
			p0 := lerp_vec3(tg_f[j0][u0], tg_f[j0][u0 + 1], fu)
			p1 := lerp_vec3(tg_f[j0 + 1][u0], tg_f[j0 + 1][u0 + 1], fu)
			return lerp_vec3(p0, p1, fj) + Vec3{s * 0.00032, 0, 0}
		}
		gold_bars := [5][4]f32{
			{-0.62, 0.62, 0.130, 0.155},
			{-0.09, 0.09, 0.165, 0.320},
			{-0.48, 0.48, 0.235, 0.260},
			{-0.57, 0.57, 0.350, 0.375},
			{-0.08, 0.08, 0.390, 0.510},
		}
		for gb in gold_bars {
			// Subdivide cleanly across u=0 and v steps so bars hug the curved tag face flush
			u_s := [3]f32{gb[0], (gb[0] < 0 && gb[1] > 0) ? f32(0.0) : (0.5 * (gb[0] + gb[1])), gb[1]}
			for ui in 0 ..< 2 {
				for vi in 0 ..< 3 {
					va := lerp_f32(gb[2], gb[3], f32(vi) / 3.0)
					vb := lerp_f32(gb[2], gb[3], f32(vi + 1) / 3.0)
					emit_quad_flat_out(
						&m,
						eval_tg_f(&tg_f, u_s[ui], va, s),
						eval_tg_f(&tg_f, u_s[ui + 1], va, s),
						eval_tg_f(&tg_f, u_s[ui + 1], vb, s),
						eval_tg_f(&tg_f, u_s[ui], vb, s),
						{s, 0, 0}, gold_t,
					)
				}
			}
		}
		// Brass merchant stamp seal centered at v = 0.65 on outer tag face
		seal_c := tag_a + Vec3{s * (0.004 * math.sin(f32(math.PI * 0.65))), -0.074 * 0.65, 0.004 * 0.65}
		add_clean_tube_seg(&m, seal_c - Vec3{s * 0.0004, 0, 0}, seal_c + Vec3{s * 0.0012, 0, 0}, 0.0045, 0.0045, 10, brass, brass, true, true)
	}
	return m
}

// 3. Universal articulated standing traveler & Tax Clerk arm (side = -1.0 left, +1.0 right)
//    pivoted at EXACT shoulder {0, 0, 0}, attached by renderer.odin at {side * 0.21, 1.26, 0.0}.
build_traveler_arm_mesh :: proc(side: f32) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 20480)
	reserve(&m.indices, 110000)
	sleeve := Vec4{0.20, 0.19, 0.18, MAT_MATTE}
	cuff   := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
	// Pass-4 seamless continuous clavicle-deltoid-bicep raglan sleeve loft (Agent 001)!
	add_organic_sleeve(
		&m,
		{0.0, 0.0, 0.0},
		{side * 0.056, -0.215, 0.024},
		{side * 0.064, -0.405, 0.052},
		0.094, 0.074, 0.049,
		sleeve, cuff, SKIN_HAND,
		false, false, false,
		side, 0.104, scale_rgb(sleeve, 1.18),
	)
	// Tucked axisymmetric inner socket seal (stays cleanly inside raglan sleeve across +-0.55 rad swing, zero bulge!)
	add_deltoid_cap(&m, 0.086, 0.086, 0.086, sleeve)
	return m
}

// 4. Seated traveler's articulated right sipping arm + Pass-4 continuous raglan shoulder + 56x112 gravity-draped
//    forearm cuff + 40x20/56x20 articulated fingers with graceful scholar pinky cradling 160-sector Jingdezhen
//    celadon teacup & emerald tea meniscus (Agents 001 + 017)!
//    Pivoted at EXACT right shoulder {0, 0, 0} (attached by renderer.odin at {0.20, 0.98, 0.06} with -sip_pitch).
build_seated_sip_arm_mesh :: proc(robe_rgb := [3]f32{0.20, 0.19, 0.18}) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 98304)
	reserve(&m.indices, 557056)
	sleeve  := Vec4{robe_rgb[0], robe_rgb[1], robe_rgb[2], MAT_MATTE}
	crease  := scale_rgb(sleeve, 0.55)
	leather := Vec4{0.29, 0.16, 0.095, MAT_MATTE}
	cuff    := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
	brass   := Vec4{0.78, 0.56, 0.24, MAT_GLAZED}
	celadon := Vec4{0.46, 0.71, 0.61, MAT_GLAZED}
	cel_in  := Vec4{0.66, 0.84, 0.74, MAT_GLAZED}
	cobalt  := Vec4{0.15, 0.29, 0.56, MAT_GLAZED}
	emerald := Vec4{0.26, 0.56, 0.22, MAT_GLAZED}
	em_edge := Vec4{0.46, 0.70, 0.28, MAT_GLAZED}
	nail_c  := Vec4{0.92, 0.74, 0.62, MAT_MATTE}

	sh := Vec3{ 0.000,  0.000, 0.000}
	el := Vec3{ 0.032, -0.155, 0.078}
	fa := Vec3{-0.008, -0.140, 0.154}
	br := Vec3{-0.054, -0.112, 0.200}
	wr := Vec3{-0.080, -0.098, 0.224}

	// Pass-4 seamless continuous raglan shoulder sleeve (80x64) zippered cleanly onto 16-sector elbow fold!
	{
		rag_ring: [80]u32
		rag_u, rag_v: Vec3
		z1_add_continuous_raglan_sleeve(&m, sh, el, 1.0, 0.072, 0.064, sleeve, crease, true, &rag_ring, &rag_u, &rag_v)
		el_a := lerp_vec3(sh, el, 0.82)
		el_b := lerp_vec3(el, fa, 0.18)
		ring16: [16]u32
		for q in 0 ..< 16 {
			a := math.TAU * f32(q) / 16.0
			rad_d := rag_u * math.cos(a) + rag_v * math.sin(a)
			ring16[q] = u32(len(m.verts))
			append(&m.verts, Vertex3D{el_a + rad_d * 0.074, rad_d, crease, {f32(q) / 16.0, 1.0}})
		}
		z1_zip_periodic_rings(&m, rag_ring[:], ring16[:])
		add_cylinder_between(&m, el_a, el_b, 0.074, 0.074, 16, crease, false)
	}

	// Pass-5 double-wall draped silk forearm cuff (96x192 outer + inner lining + 8-span rolled wrist hem, Agent 016)
	{
		A_sl := lerp_vec3(el, fa, 0.18)
		D_sl := safe_norm(fa - A_sl, {0, 0, 1})
		V_sl := safe_norm(Vec3{0, -1, 0} - D_sl * mesh_dot(D_sl, {0, -1, 0}), {0, -1, 0})
		U_sl := vec3_cross(V_sl, D_sl)
		DR_K :: 96
		DR_A :: 192
		dg_s := make([][DR_A]Vec3, DR_K + 1)
		defer delete(dg_s)
		dg_in := make([][DR_A]Vec3, DR_K + 1)
		defer delete(dg_in)
		de_s := make([][DR_A]Vec3, DR_K + 1)
		defer delete(de_s)
		dc_s := make([][DR_A]Vec4, DR_K + 1)
		defer delete(dc_s)
		dc_in := make([][DR_A]Vec4, DR_K + 1)
		defer delete(dc_in)
		for k in 0 ..= DR_K {
			t := f32(k) / f32(DR_K)
			w := math.sin(math.PI * t)
			W2 := w * w
			ctr := lerp_vec3(A_sl, fa, t)
			for i in 0 ..< DR_A {
				a := math.TAU * f32(i) / f32(DR_A)
				E := U_sl * math.cos(a) + V_sl * math.sin(a)
				g_v := max(f32(0.0), math.sin(a))
				p_ph := 8.0 * a + 1.20 * w + 0.85 * t + 0.32 * g_v * w
				b_c := math.cos(p_ph)
				r_sl := 0.080 - 0.006 * t - w * (0.0038 + 0.0031 * b_c + 0.00085 * math.cos(2.0 * p_ph)) + 0.003 * W2 * g_v
				sag := W2 * g_v * g_v * (0.022 - 0.0042 * b_c + 0.0011 * math.cos(3.0 * p_ph))
				P_out := ctr + E * r_sl + V_sl * sag
				dg_s[k][i] = P_out
				dg_in[k][i] = P_out - E * 0.0024
				de_s[k][i] = E
				vc := scale_rgb(sleeve, 1.0 - w * (0.095 + 0.078 * b_c) - 0.065 * W2 * g_v * g_v)
				vc.w = MAT_MATTE
				dc_s[k][i] = vc
				vi := scale_rgb(cuff, 0.72 - 0.09 * b_c * w)
				vi.w = MAT_MATTE
				dc_in[k][i] = vi
			}
		}
		sb_d := u32(len(m.verts))
		for k in 0 ..= DR_K {
			for i in 0 ..< DR_A {
				da := dg_s[k][(i + 1) % DR_A] - dg_s[k][(i + DR_A - 1) % DR_A]
				dt := dg_s[min(k + 1, DR_K)][i] - dg_s[max(k - 1, 0)][i]
				nv := safe_norm(vec3_cross(da, dt), de_s[k][i])
				if mesh_dot(nv, de_s[k][i]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{dg_s[k][i], nv, dc_s[k][i], {f32(i) / f32(DR_A), f32(k) / f32(DR_K)}})
			}
		}
		for k in 0 ..< DR_K {
			r0 := sb_d + u32(k * DR_A)
			r1 := sb_d + u32((k + 1) * DR_A)
			for i in 0 ..< DR_A {
				inext := (i + 1) % DR_A
				emit_indexed_tri_out(&m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-20)
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-20)
			}
		}
		sb_in := u32(len(m.verts))
		for k in 0 ..= DR_K {
			for i in 0 ..< DR_A {
				da := dg_in[k][(i + 1) % DR_A] - dg_in[k][(i + DR_A - 1) % DR_A]
				dt := dg_in[min(k + 1, DR_K)][i] - dg_in[max(k - 1, 0)][i]
				nv := safe_norm(vec3_cross(da, dt), -de_s[k][i])
				if mesh_dot(nv, -de_s[k][i]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{dg_in[k][i], nv, dc_in[k][i], {f32(i) / f32(DR_A), f32(k) / f32(DR_K)}})
			}
		}
		for k in 0 ..< DR_K {
			r0 := sb_in + u32(k * DR_A)
			r1 := sb_in + u32((k + 1) * DR_A)
			for i in 0 ..< DR_A {
				inext := (i + 1) % DR_A
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext), 1e-20)
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(i), r1 + u32(inext), 1e-20)
			}
		}
		// 8-span smooth rolled wrist hem bridging outer & inner silk sleeve rims at k == DR_K
		hem_c := mix_rgb(cuff, sleeve, 0.35)
		hem_c.w = MAT_MATTE
		out_rim := sb_d  + u32(DR_K * DR_A)
		in_rim  := sb_in + u32(DR_K * DR_A)
		hb_roll := u32(len(m.verts))
		for j in 1 ..< 8 {
			q := math.PI * f32(j) / 8.0
			cq, sq := math.cos(q), math.sin(q)
			for i in 0 ..< DR_A {
				E := de_s[DR_K][i]
				H_p := dg_s[DR_K][i] - E * (0.0012 * (1.0 - cq)) + D_sl * (0.0012 * sq)
				H_n := safe_norm(E * cq + D_sl * sq, D_sl)
				append(&m.verts, Vertex3D{H_p, H_n, hem_c, {f32(i) / f32(DR_A), f32(j) / 8.0}})
			}
		}
		for j in 0 ..< 8 {
			r0 := (j == 0) ? out_rim : (hb_roll + u32((j - 1) * DR_A))
			r1 := (j == 7) ? in_rim  : (hb_roll + u32(j * DR_A))
			for i in 0 ..< DR_A {
				inext := (i + 1) % DR_A
				emit_indexed_tri_out(&m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
			}
		}
	}
	add_cylinder_between(&m, fa, br, 0.070, 0.055, 16, leather, false)
	add_cylinder_between(&m, lerp_vec3(fa, br, 0.42), lerp_vec3(fa, br, 0.56), 0.064, 0.061, 16, brass, false)
	add_cylinder_between(&m, br, wr, 0.058, 0.045, 16, cuff, true)

	// Sculpted palm cradling the outside of the flared celadon cup (zero wall penetration!)
	cup_base := Vec3{-0.148, -0.118, 0.244}
	palm_c := Vec3{-0.086, -0.094, 0.234}
	add_cylinder_between(&m, wr, palm_c, 0.022, 0.021, 14, SKIN_HAND, true)
	add_sculpted_ellipsoid(&m, palm_c, {0.017, 0.026, 0.025}, -0.24, 12, 24, SKIN_HAND)

	// Exact flared Jingdezhen celadon teacup profile + lip outer branch for strict finger clearance
	outer_prof := [8][2]f32{
		{0.021, 0.000}, {0.024, 0.003}, {0.025, 0.006}, {0.033, 0.013},
		{0.041, 0.027}, {0.046, 0.040}, {0.050, 0.054}, {0.0525, 0.061},
	}
	lip_prof := [11][2]f32{
		{0.0525,  0.0610}, {0.05285, 0.0628}, {0.05300, 0.0635}, {0.05305, 0.0640}, {0.05290, 0.06445},
		{0.05255, 0.06480}, {0.05210, 0.06495}, {0.05160, 0.06485}, {0.05125, 0.06455}, {0.05105, 0.06410},
		{0.05090, 0.06350},
	}
	eval_cup_r :: proc(prof: [8][2]f32, lip: [11][2]f32, h: f32) -> f32 {
		if h <= prof[0][1] { return prof[0][0] }
		if h >= prof[7][1] {
			if h <= lip[6][1] {
				for i in 0 ..< 6 {
					if h >= lip[i][1] && h <= lip[i + 1][1] {
						t := (h - lip[i][1]) / max(lip[i + 1][1] - lip[i][1], f32(1e-5))
						return lerp_f32(lip[i][0], lip[i + 1][0], t)
					}
				}
			}
			return lip[3][0]
		}
		for i in 0 ..< 7 {
			if h >= prof[i][1] && h <= prof[i + 1][1] {
				t := (h - prof[i][1]) / max(prof[i + 1][1] - prof[i][1], f32(1e-5))
				return lerp_f32(prof[i][0], prof[i + 1][0], t)
			}
		}
		return prof[7][0]
	}
	cup_min_rho :: proc(prof: [8][2]f32, lip: [11][2]f32, h, r: f32) -> f32 {
		best := f32(0.0)
		for j in -16 ..= 16 {
			fj := f32(j) / 16.0
			req := eval_cup_r(prof, lip, h + fj * r) + r * math.sqrt(max(f32(0.0), 1.0 - fj * fj)) + 0.00005
			if req > best { best = req }
		}
		return best
	}

	// Shared Pass-4 smooth swept sip digit emitter with 6-band hemispherical tip dome & curved fingernail (Agent 017)
	emit_sip_digit_zenith :: proc(m: ^Mesh_Data, pts: []Vec3, rads: []f32, segs: int, nail_c: Vec4) {
		n := len(pts)
		if n < 3 || segs < 6 { return }
		ts := make([]Vec3, n, context.temp_allocator)
		us := make([]Vec3, n, context.temp_allocator)
		vs := make([]Vec3, n, context.temp_allocator)
		t0 := safe_norm(pts[1] - pts[0], {0, 0, 1})
		u := safe_norm(Vec3{0, 1, 0} - t0 * t0.y, {1, 0, 0})
		v := safe_norm(vec3_cross(t0, u), {0, 0, 1})
		for i in 0 ..< n {
			dl := (i == 0) ? (pts[1] - pts[0]) : ((i == n - 1) ? (pts[n - 1] - pts[n - 2]) : (pts[i + 1] - pts[i - 1]))
			t := safe_norm(dl, (i == 0) ? t0 : ts[i - 1])
			if i > 0 {
				up := u - t * mesh_dot(u, t)
				if mesh_dot(up, up) > 1e-8 { u = safe_norm(up, u) }
				v = safe_norm(vec3_cross(t, u), v)
			}
			ts[i] = t
			us[i] = u
			vs[i] = v
		}
		sb := u32(len(m.verts))
		for i in 0 ..< n {
			r := max(rads[i], f32(1e-4))
			for j in 0 ..< segs {
				a := math.TAU * f32(j) / f32(segs)
				rad_d := us[i] * math.cos(a) + vs[i] * math.sin(a)
				append(&m.verts, Vertex3D{pts[i] + rad_d * r, safe_norm(rad_d, {0, 1, 0}), SKIN_HAND, {f32(j) / f32(segs), f32(i) / f32(n - 1)}})
			}
		}
		st := u32(segs)
		for i in 0 ..< n {
			im := max(i - 1, 0)
			ip := min(i + 1, n - 1)
			for j in 0 ..< segs {
				jm := (j + segs - 1) % segs
				jp := (j + 1) % segs
				da := m.verts[sb + u32(i) * st + u32(jp)].pos - m.verts[sb + u32(i) * st + u32(jm)].pos
				dl := m.verts[sb + u32(ip) * st + u32(j)].pos - m.verts[sb + u32(im) * st + u32(j)].pos
				ref := m.verts[sb + u32(i) * st + u32(j)].normal
				nv := safe_norm(vec3_cross(da, dl), ref)
				if mesh_dot(nv, ref) < 0 { nv = -nv }
				m.verts[sb + u32(i) * st + u32(j)].normal = nv
			}
		}
		for i in 0 ..< n - 1 {
			r0 := sb + u32(i) * st
			r1 := sb + u32(i + 1) * st
			for j in 0 ..< segs {
				jn := (j + 1) % segs
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// Flat root cap
		rc_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[0], -ts[0], SKIN_HAND, {0.5, 0.5}})
		rrim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[sb + u32(j)].pos, -ts[0], SKIN_HAND, {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, rc_i, rrim + u32(jn), rrim + u32(j), 1e-22)
		}
		// 6 hemispherical tip dome bands converging cleanly to a single pole
		tip_c := pts[n - 1]
		tip_t := ts[n - 1]
		tip_r := max(rads[n - 1], f32(1e-4))
		prev_r := sb + u32(n - 1) * st
		for hi in 1 ..= 6 {
			q := f32(hi) * (math.PI * 0.5 / 7.0)
			cq, sq := math.cos(q), math.sin(q)
			curr_r := u32(len(m.verts))
			for j in 0 ..< segs {
				a := math.TAU * f32(j) / f32(segs)
				rad_d := us[n - 1] * math.cos(a) + vs[n - 1] * math.sin(a)
				pos := tip_c + tip_t * (tip_r * sq) + rad_d * (tip_r * cq)
				nrm := safe_norm(rad_d * cq + tip_t * sq, tip_t)
				append(&m.verts, Vertex3D{pos, nrm, SKIN_HAND, {f32(j) / f32(segs), 1.0}})
			}
			for j in 0 ..< segs {
				jn := (j + 1) % segs
				emit_indexed_tri_out(m, prev_r + u32(j), prev_r + u32(jn), curr_r + u32(jn), 1e-22)
				emit_indexed_tri_out(m, prev_r + u32(j), curr_r + u32(jn), curr_r + u32(j), 1e-22)
			}
			prev_r = curr_r
		}
		pole_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{tip_c + tip_t * tip_r, tip_t, SKIN_HAND, {0.5, 1.0}})
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			emit_indexed_tri_out(m, prev_r + u32(j), prev_r + u32(jn), pole_i, 1e-22)
		}
		// Sculpted curved fingernail oriented along tip tangent (8x16)
		nr_idx := max(n - 3, 0)
		rn := max(rads[nr_idx], f32(1e-4))
		out_n := us[nr_idx]
		if out_n.y < 0 { out_n = -out_n }
		nail_p := pts[nr_idx] + out_n * (0.82 * rn)
		yaw_n := math.atan2(ts[nr_idx].x, ts[nr_idx].z)
		add_sculpted_ellipsoid(m, nail_p, {0.60 * rn, 0.18 * rn, 0.74 * rn}, yaw_n, 8, 16, nail_c)
	}

	// Pass-5 index, middle & ring fingers (80x32 each) cradling the flared celadon rim & belly (Agent 016)!
	f_h0 := [3]f32{0.044, 0.032, 0.021}
	f_h1 := [3]f32{0.0605, 0.038, 0.0058}
	f_ang := [3]f32{1.36, 1.22, 1.10}
	f_mul := [3]f32{1.08, 1.12, 1.54}
	f_rad0 := [3]f32{0.0054, 0.0055, 0.0051}
	for fi in 0 ..< 3 {
		fpts: [81]Vec3
		frad: [81]f32
		for k in 0 ..= 80 {
			t := f32(k) / 80.0
			s := t * t * (3.0 - 2.0 * t)
			u := math.sin(math.PI * t)
			h := lerp_f32(f_h0[fi], f_h1[fi], s) + 0.0012 * u + 0.00065 * u * math.sin(math.TAU * t)
			ang := 0.10 + f_ang[fi] * t + 0.025 * u * u
			rk := f_rad0[fi] * (1.0 - 0.24 * t + 0.032 * math.sin(4.0 * math.PI * t))
			rho := eval_cup_r(outer_prof, lip_prof, h) + f_mul[fi] * rk + 0.008 * (1.0 - t) * (1.0 - t) * (1.0 - t)
			rho = max(rho, cup_min_rho(outer_prof, lip_prof, h, rk) + 0.00015)
			if fi == 2 && h <= 0.010 {
				rho = max(rho, 0.0245 + 0.0014 + rk + 0.00020)
			}
			fpts[k] = cup_base + Vec3{rho * math.cos(ang), h, rho * math.sin(ang)}
			frad[k] = rk
		}
		emit_sip_digit_zenith(&m, fpts[:], frad[:], 32, nail_c)
	}

	// Graceful articulated scholar pinky curl (96 spans x 32 sectors with outward arch & inward hook, Agent 016)!
	{
		pk_pts: [97]Vec3
		pk_rad: [97]f32
		for k in 0 ..= 96 {
			t := f32(k) / 96.0
			s := t * t * (3.0 - 2.0 * t)
			u := math.sin(math.PI * t)
			a := 0.10 + 1.42 * t - 0.24 * s + 0.065 * u
			h := 0.016 - 0.012 * s + 0.0042 * math.sin(math.TAU * t) + 0.0018 * s * s
			q := 0.0046 * (1.0 - 0.28 * t + 0.025 * math.sin(4.0 * math.PI * t))
			rho := cup_min_rho(outer_prof, lip_prof, h, q) + 0.009 * (1.0 - t) * (1.0 - t) + 0.020 * s + 0.006 * u - 0.004 * s * s
			pk_pts[k] = cup_base + Vec3{rho * math.cos(a), h, rho * math.sin(a)}
			pk_rad[k] = q
		}
		emit_sip_digit_zenith(&m, pk_pts[:], pk_rad[:], 32, nail_c)
	}

	// Opposable sculpted thumb (80 spans x 32 sectors) pinching upper-rear flared celadon rim!
	{
		t_pts: [81]Vec3
		t_rad: [81]f32
		for k in 0 ..= 80 {
			t := f32(k) / 80.0
			p_t := cubic_bezier({-0.076, -0.078, 0.221}, {-0.078, -0.061, 0.204}, {-0.100, -0.055, 0.194}, {-0.123, -0.054, 0.190}, t)
			rk := 0.0084 * (1.0 - 0.24 * t + 0.030 * math.sin(4.0 * math.PI * t))
			dx := p_t.x - cup_base.x
			dz := p_t.z - cup_base.z
			rho := math.sqrt(dx * dx + dz * dz)
			min_r := cup_min_rho(outer_prof, lip_prof, p_t.y - cup_base.y, rk)
			if rho < min_r && rho > 1e-5 {
				scale := min_r / rho
				p_t.x = cup_base.x + dx * scale
				p_t.z = cup_base.z + dz * scale
			}
			t_pts[k] = p_t
			t_rad[k] = rk
		}
		emit_sip_digit_zenith(&m, t_pts[:], t_rad[:], 32, nail_c)
	}

	// Pass-4 160-sector thin-walled flared Jingdezhen celadon porcelain teacup with cobalt rim stripe,
	// pale translucent lip crest highlight, curved emerald tea meniscus & 2 subtle rising steam wisps (Agent 017)!
	CUP_S :: 160
	emit_cup_lathe_160 :: proc(m: ^Mesh_Data, base: Vec3, prof: [][2]f32, cols: []Vec4, close_bot: bool) {
		nr := len(prof)
		if nr < 2 { return }
		vb := u32(len(m.verts))
		for ri in 0 ..< nr {
			r := prof[ri][0]
			h := prof[ri][1]
			p0 := max(ri - 1, 0)
			p1 := min(ri + 1, nr - 1)
			dr := prof[p1][0] - prof[p0][0]
			dh := prof[p1][1] - prof[p0][1]
			for i in 0 ..< CUP_S {
				a := math.TAU * f32(i) / f32(CUP_S)
				ca, sa := math.cos(a), math.sin(a)
				pos := base + Vec3{r * ca, h, r * sa}
				nrm := safe_norm({dh * ca, -dr, dh * sa}, {ca, 0, sa})
				append(&m.verts, Vertex3D{pos, nrm, cols[ri], {f32(i) / f32(CUP_S), f32(ri) / f32(nr - 1)}})
			}
		}
		for ri in 0 ..< nr - 1 {
			r0 := vb + u32(ri * CUP_S)
			r1 := vb + u32((ri + 1) * CUP_S)
			for i in 0 ..< CUP_S {
				inext := (i + 1) % CUP_S
				emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(i), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext), 1e-22)
			}
		}
		if close_bot {
			r := prof[0][0]
			h := prof[0][1]
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{base + Vec3{0, h, 0}, {0, -1, 0}, cols[0], {0.5, 0.5}})
			rim := u32(len(m.verts))
			for i in 0 ..< CUP_S {
				a := math.TAU * f32(i) / f32(CUP_S)
				append(&m.verts, Vertex3D{base + Vec3{r * math.cos(a), h, r * math.sin(a)}, {0, -1, 0}, cols[0], {0.5, 0.5}})
			}
			for i in 0 ..< CUP_S {
				inext := (i + 1) % CUP_S
				emit_indexed_tri_out(m, c_idx, rim + u32(i), rim + u32(inext), 1e-22)
			}
		}
	}

	out_cols := [8]Vec4{celadon, celadon, celadon, celadon, celadon, celadon, celadon, celadon}
	emit_cup_lathe_160(&m, cup_base, outer_prof[:], out_cols[:], true)

	lip_crest := Vec4{0.79, 0.91, 0.82, MAT_GLAZED}
	lip_cols := [11]Vec4{
		celadon, mix_rgb(celadon, lip_crest, 0.25), cobalt, cobalt, mix_rgb(celadon, lip_crest, 0.72),
		mix_rgb(celadon, lip_crest, 0.90), lip_crest,
		mix_rgb(lip_crest, cel_in, 0.35), mix_rgb(lip_crest, cel_in, 0.65), mix_rgb(lip_crest, cel_in, 0.85), cel_in,
	}
	for li in 0 ..< 11 { lip_cols[li].w = MAT_GLAZED }
	emit_cup_lathe_160(&m, cup_base, lip_prof[:], lip_cols[:], false)
	add_sculpted_torus(&m, cup_base + Vec3{0, 0.004, 0}, {1, 0, 0}, {0, 0, 1}, 0.0245, 0.0014, 48, 8, cobalt)

	inner_prof := [6][2]f32{
		{0.05090, 0.06350}, {0.04860, 0.058}, {0.04710, 0.054},
		{0.041,   0.036},   {0.032,   0.020}, {0.018,   0.012},
	}
	in_cols := [6]Vec4{cel_in, cel_in, cel_in, cel_in, cel_in, cel_in}
	emit_cup_lathe_160(&m, cup_base, inner_prof[:], in_cols[:], false)

	// Pass-5 61-ring x 160-sector curved concave jade tea meniscus with crescent specular glint (Agent 016)!
	men_prof := [6][2]f32{
		{0.024, 0.05450}, {0.038, 0.05450}, {0.043, 0.05455},
		{0.0455, 0.05472}, {0.0468, 0.05505}, {0.0476625, 0.05550},
	}
	men_cols := [6]Vec4{emerald, emerald, emerald, {0.31, 0.61, 0.23, MAT_GLAZED}, em_edge, em_edge}
	glint_tea := Vec4{0.72, 0.91, 0.57, MAT_GLAZED}
	MEN_R :: 60 // 61 rings (12 linear spans per interval)
	men_r_arr: [MEN_R + 1]f32
	men_h_arr: [MEN_R + 1]f32
	men_c_arr: [MEN_R + 1]Vec4
	for ri in 0 ..= MEN_R {
		sp := min(ri / 12, 4)
		fr := f32(ri - sp * 12) / 12.0
		men_r_arr[ri] = lerp_f32(men_prof[sp][0], men_prof[sp + 1][0], fr)
		men_h_arr[ri] = lerp_f32(men_prof[sp][1], men_prof[sp + 1][1], fr)
		mc := mix_rgb(men_cols[sp], men_cols[sp + 1], fr)
		mc.w = MAT_GLAZED
		men_c_arr[ri] = mc
	}
	c_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{cup_base + Vec3{0, 0.05450, 0}, {0, 1, 0}, emerald, {0.5, 0.5}})
	mb_tea := u32(len(m.verts))
	for ri in 0 ..= MEN_R {
		r := men_r_arr[ri]
		h := men_h_arr[ri]
		p0 := max(ri - 1, 0)
		p1 := min(ri + 1, MEN_R)
		dr := men_r_arr[p1] - men_r_arr[p0]
		dh := men_h_arr[p1] - men_h_arr[p0]
		g_rad := math.exp(-((r - 0.0438) * (r - 0.0438)) / 0.00000144)
		for i in 0 ..< CUP_S {
			a := math.TAU * f32(i) / f32(CUP_S)
			ca, sa := math.cos(a), math.sin(a)
			nrm := safe_norm({-dh * ca, dr, -dh * sa}, {0, 1, 0})
			glint := g_rad * math.pow(max(f32(0.0), math.cos(a - 2.25)), f32(32.0))
			vc_t := mix_rgb(men_c_arr[ri], glint_tea, 0.32 * glint)
			vc_t.w = MAT_GLAZED
			append(&m.verts, Vertex3D{cup_base + Vec3{r * ca, h, r * sa}, nrm, vc_t, {0.5, 0.5}})
		}
	}
	for i in 0 ..< CUP_S {
		inext := (i + 1) % CUP_S
		emit_indexed_tri_out(&m, c_idx, mb_tea + u32(inext), mb_tea + u32(i), 1e-22)
	}
	for ri in 0 ..< MEN_R {
		r0 := mb_tea + u32(ri * CUP_S)
		r1 := mb_tea + u32((ri + 1) * CUP_S)
		for i in 0 ..< CUP_S {
			inext := (i + 1) % CUP_S
			emit_indexed_tri_out(&m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
			emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
		}
	}

	// Two delicate restrained rising tea steam wisps inside the cup silhouette (16x6 capped tubes)
	steam_c := Vec4{0.70, 0.83, 0.74, MAT_MATTE}
	for j in 0 ..< 2 {
		sw_pts: [17]Vec3
		sw_rad: [17]f32
		sw_col: [17]Vec4
		for k in 0 ..= 16 {
			t := f32(k) / 16.0
			b := math.TAU * t + math.PI * f32(j)
			sw_pts[k] = cup_base + Vec3{0.009 * (2.0 * f32(j) - 1.0) + 0.0022 * math.sin(b), 0.05465 + 0.0100 * t, 0.003 * math.cos(b)}
			sw_rad[k] = 0.00042 - 0.00032 * t
			sw_col[k] = steam_c
		}
		add_clean_tube_polyline(&m, sw_pts[:], sw_rad[:], sw_col[:], 6, false, true, {1, 0, 0})
	}

	return m
}


// =========================================================================
// 4H. HEROIC ELDER LAO GU (build_merchant_mesh) -- AGE 61 TEA MASTER
//     Exact locked pivots:
//       left arm socket: {-0.21, 1.28, 0.0}
//       basket hooks:    {+-0.655, 1.292, -0.135}
// =========================================================================
build_merchant_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 294912)
	reserve(&m.indices, 1638400)
	indigo  := Vec4{0.17, 0.255, 0.375, MAT_MATTE} // faded scholar-indigo copyist coat
	magua   := Vec4{0.105, 0.150, 0.215, MAT_MATTE}
	sash    := Vec4{0.27, 0.18, 0.12, MAT_MATTE}
	trim    := Vec4{0.10, 0.16, 0.26, MAT_MATTE}
	cuff    := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
	pipe_c  := Vec4{0.72, 0.62, 0.44, MAT_MATTE}
	q_silv  := Vec4{0.58, 0.56, 0.54, MAT_MATTE}   // weathered silver-gray braided Qing queue!
	bamboo  := Vec4{0.66, 0.48, 0.22, MAT_BAMBOO}
	node_b  := Vec4{0.44, 0.29, 0.13, MAT_BAMBOO}
	end_b   := Vec4{0.38, 0.24, 0.10, MAT_BAMBOO}
	hemp    := Vec4{0.50, 0.37, 0.21, MAT_MATTE}
	hemp2   := Vec4{0.40, 0.29, 0.16, MAT_MATTE}
	leather := Vec4{0.26, 0.15, 0.09, MAT_MATTE}
	brass   := Vec4{0.80, 0.57, 0.23, MAT_GLAZED}
	cinn    := Vec4{0.66, 0.16, 0.10, MAT_MATTE}
	canvas  := Vec4{0.58, 0.50, 0.36, MAT_MATTE}
	fold_c  := Vec4{0.41, 0.33, 0.22, MAT_MATTE}
	celadon := Vec4{0.44, 0.68, 0.59, MAT_GLAZED}
	jade_gl := Vec4{0.24, 0.48, 0.40, MAT_GLAZED}

	// 1. Patched faded scholar-indigo copyist coat + cropped slate magua + dajin lapel + 5 bronze frogs
	//    + front waist kit + Pass-5 billowing rear scholar pleats & frayed hem!
	add_tailored_changshan(&m, indigo, sash, trim, "merchant", false)

	// 1B. Pass-5 Hero 3rd-Person Back-View Kit (Agent 004):
	//     Stitched center-back scholar robe seam, carved segmented bamboo bitong holding 5 wolf/goat-hair
	//     brushes (collision-free rear-left waist), and hanging carved jade/bamboo road-token!
	{
		// Stitched center-back seam along x = 0 rear (a = PI in add_cloth_loft), cleanly split at waist belt & magua piping
		eval_rear_loft_z :: proc(rows: [][4]f32, fold_freq, fold_amp, y: f32) -> f32 {
			nr := len(rows)
			yc := clamp(y, rows[0][0], rows[nr - 1][0])
			seg := 0
			for r in 0 ..< nr - 1 {
				if yc >= rows[r][0] && yc <= rows[r + 1][0] {
					seg = r
					break
				}
			}
			span := max(rows[seg + 1][0] - rows[seg][0], f32(1e-5))
			u := (yc - rows[seg][0]) / span
			rz := lerp_f32(rows[seg][2], rows[seg + 1][2], u)
			cz := lerp_f32(rows[seg][3], rows[seg + 1][3], u)
			t_row := (f32(seg) + u) / f32(nr - 1)
			env := math.sin(math.PI * t_row)
			sec_freq := math.floor(fold_freq * 1.7 + 0.5)
			fl := fold_amp * (0.35 + 0.65 * env) * (math.sin(fold_freq * math.PI + 2.2 * yc) + 0.30 * math.cos(sec_freq * math.PI - 1.4 * yc))
			return cz - (rz + fl)
		}
		m_torso_rows := [7][4]f32{
			{0.780, 0.184, 0.134, 0.000},
			{0.885, 0.166, 0.122, 0.002},
			{1.015, 0.184, 0.135, 0.006},
			{1.165, 0.222, 0.154, 0.010},
			{1.275, 0.244, 0.150, 0.004},
			{1.348, 0.180, 0.118, 0.000},
			{1.388, 0.102, 0.094, 0.000},
		}
		m_vest_rows := [5][4]f32{
			{0.946, 0.194, 0.144, 0.005},
			{1.115, 0.228, 0.160, 0.009},
			{1.245, 0.256, 0.162, 0.005},
			{1.318, 0.214, 0.138, 0.001},
			{1.368, 0.118, 0.105, 0.000},
		}
		// Upper magua back seam (y = 0.958..1.362) + 38 alternating running stitches
		{
			SN_U :: 64
			s_pts: [SN_U + 1]Vec3
			s_rad: [SN_U + 1]f32
			s_col: [SN_U + 1]Vec4
			for i in 0 ..= SN_U {
				y := lerp_f32(0.958, 1.362, f32(i) / f32(SN_U))
				z := eval_rear_loft_z(m_vest_rows[:], 8.0, 0.0022, y) - 0.0018
				s_pts[i] = {0.0, y, z}
				s_rad[i] = 0.0017
				s_col[i] = trim
			}
			add_clean_tube_polyline(&m, s_pts[:], s_rad[:], s_col[:], 8, false, true, {1, 0, 0})
			for k in 0 ..< 38 {
				y0 := lerp_f32(0.964, 1.352, f32(k) / 38.0)
				sx_st: f32 = (k % 2 == 0) ? 0.0012 : -0.0012
				d_pts: [6]Vec3
				d_rad: [6]f32
				d_col: [6]Vec4
				for q in 0 ..= 5 {
					tq := f32(q) / 5.0
					yq := y0 + 0.0062 * tq
					zq := eval_rear_loft_z(m_vest_rows[:], 8.0, 0.0022, yq) - 0.0025 - 0.0008 * math.sin(math.PI * tq)
					d_pts[q] = {sx_st, yq, zq}
					d_rad[q] = 0.00048
					d_col[q] = pipe_c
				}
				add_clean_tube_polyline(&m, d_pts[:], d_rad[:], d_col[:], 6, false, true, {1, 0, 0})
			}
		}
		// Lower coat back seam below waist sash (y = 0.790..0.858) + 7 running stitches
		{
			SN_L :: 16
			s_pts: [SN_L + 1]Vec3
			s_rad: [SN_L + 1]f32
			s_col: [SN_L + 1]Vec4
			for i in 0 ..= SN_L {
				y := lerp_f32(0.790, 0.858, f32(i) / f32(SN_L))
				z := eval_rear_loft_z(m_torso_rows[:], 9.0, 0.0032, y) - 0.0018
				s_pts[i] = {0.0, y, z}
				s_rad[i] = 0.0017
				s_col[i] = trim
			}
			add_clean_tube_polyline(&m, s_pts[:], s_rad[:], s_col[:], 8, false, true, {1, 0, 0})
			for k in 0 ..< 7 {
				y0 := lerp_f32(0.795, 0.848, f32(k) / 7.0)
				sx_st: f32 = (k % 2 == 0) ? 0.0012 : -0.0012
				d_pts: [6]Vec3
				d_rad: [6]f32
				d_col: [6]Vec4
				for q in 0 ..= 5 {
					tq := f32(q) / 5.0
					yq := y0 + 0.0060 * tq
					zq := eval_rear_loft_z(m_torso_rows[:], 9.0, 0.0032, yq) - 0.0025 - 0.0008 * math.sin(math.PI * tq)
					d_pts[q] = {sx_st, yq, zq}
					d_rad[q] = 0.00048
					d_col[q] = pipe_c
				}
				add_clean_tube_polyline(&m, d_pts[:], d_rad[:], d_col[:], 6, false, true, {1, 0, 0})
			}
		}

		// Carved segmented bamboo brush-case (bitong) slung cleanly at lower-left back, holding 5 wolf/goat-hair brushes!
		// Collision-free anchor clearing waist celadon gourd, rear celadon kettle & bedroll underside cleanly.
		C_bt0 := Vec3{-0.085, 0.695, -0.224}
		C_bt1 := Vec3{-0.103, 0.863, -0.238}
		T_bt  := safe_norm(C_bt1 - C_bt0, {0, 1, 0})
		U_bt  := safe_norm(vec3_cross(T_bt, {0, 0, 1}), {1, 0, 0})
		V_bt  := vec3_cross(T_bt, U_bt)
		bt_ctr :: proc(c0, c1: Vec3, t: f32) -> Vec3 { return lerp_vec3(c0, c1, t) }
		bt_rad :: proc(a, t: f32) -> f32 {
			return 0.032 + 0.002 * t + 0.00065 * math.cos(24.0 * a + 0.38 * t) + 0.00025 * math.sin(47.0 * a)
		}
		BT_A :: 64
		BT_L :: 28
		// Outer fluted bamboo culm
		{
			og := make([][BT_A]Vec3, BT_L + 1, context.temp_allocator)
			for i in 0 ..= BT_L {
				t := f32(i) / f32(BT_L)
				C := bt_ctr(C_bt0, C_bt1, t)
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					og[i][j] = C + D * bt_rad(a, t)
				}
			}
			ob := u32(len(m.verts))
			for i in 0 ..= BT_L {
				t := f32(i) / f32(BT_L)
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					da := og[i][(j + 1) % BT_A] - og[i][(j + BT_A - 1) % BT_A]
					dt := og[min(i + 1, BT_L)][j] - og[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), D)
					if mesh_dot(nv, D) < 0 { nv = -nv }
					sh := 0.94 + 0.06 * math.cos(24.0 * a + 0.38 * t) + 0.03 * math.sin(47.0 * a)
					vc := scale_rgb(bamboo, sh)
					vc.w = MAT_BAMBOO
					append(&m.verts, Vertex3D{og[i][j], nv, vc, {f32(j) / f32(BT_A), t}})
				}
			}
			for i in 0 ..< BT_L {
				r0 := ob + u32(i * BT_A)
				r1 := ob + u32((i + 1) * BT_A)
				for j in 0 ..< BT_A {
					jn := (j + 1) % BT_A
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-20)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-20)
				}
			}
			// Flat sealed bottom cap
			bc_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{C_bt0, -T_bt, end_b, {0.5, 0.5}})
			brim := u32(len(m.verts))
			for j in 0 ..< BT_A {
				append(&m.verts, Vertex3D{og[0][j], -T_bt, end_b, {0.5, 0.5}})
			}
			for j in 0 ..< BT_A {
				jn := (j + 1) % BT_A
				emit_indexed_tri_out(&m, bc_idx, brim + u32(jn), brim + u32(j), 1e-20)
			}
		}
		// Inner dark hollow bore (inward normals) + rounded annular bamboo lip
		{
			IB_L :: 12
			ig := make([][BT_A]Vec3, IB_L + 1, context.temp_allocator)
			bore_c := scale_rgb(end_b, 0.72)
			bore_c.w = MAT_BAMBOO
			for i in 0 ..= IB_L {
				t := lerp_f32(0.045, 1.0, f32(i) / f32(IB_L))
				C := bt_ctr(C_bt0, C_bt1, t)
				r_in := 0.028 + 0.001 * t
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					ig[i][j] = C + D * r_in
				}
			}
			ib := u32(len(m.verts))
			for i in 0 ..= IB_L {
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					in_r := -(U_bt * math.cos(a) + V_bt * math.sin(a))
					da := ig[i][(j + 1) % BT_A] - ig[i][(j + BT_A - 1) % BT_A]
					dt := ig[min(i + 1, IB_L)][j] - ig[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(dt, da), in_r)
					if mesh_dot(nv, in_r) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{ig[i][j], nv, bore_c, {f32(j) / f32(BT_A), f32(i) / f32(IB_L)}})
				}
			}
			for i in 0 ..< IB_L {
				r0 := ib + u32(i * BT_A)
				r1 := ib + u32((i + 1) * BT_A)
				for j in 0 ..< BT_A {
					jn := (j + 1) % BT_A
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r0 + u32(jn), 1e-20)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(j), r1 + u32(jn), 1e-20)
				}
			}
			// Inner floor plug
			fc_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{bt_ctr(C_bt0, C_bt1, 0.045), T_bt, bore_c, {0.5, 0.5}})
			frim := u32(len(m.verts))
			for j in 0 ..< BT_A {
				append(&m.verts, Vertex3D{ig[0][j], T_bt, bore_c, {0.5, 0.5}})
			}
			for j in 0 ..< BT_A {
				jn := (j + 1) % BT_A
				emit_indexed_tri_out(&m, fc_idx, frim + u32(j), frim + u32(jn), 1e-20)
			}
			// Rounded annular top lip (64x6)
			LP_S :: 6
			lg: [LP_S + 1][BT_A]Vec3
			for k in 0 ..= LP_S {
				ang_l := math.PI * f32(k) / f32(LP_S)
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					r_out := bt_rad(a, 1.0)
					r_mid := 0.5 * (r_out + 0.029)
					r_hlf := 0.5 * (r_out - 0.029)
					lg[k][j] = C_bt1 + D * (r_mid + r_hlf * math.cos(ang_l)) + T_bt * (r_hlf * math.sin(ang_l))
				}
			}
			lb := u32(len(m.verts))
			for k in 0 ..= LP_S {
				ang_l := math.PI * f32(k) / f32(LP_S)
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					nv := safe_norm(D * math.cos(ang_l) + T_bt * math.sin(ang_l), T_bt)
					append(&m.verts, Vertex3D{lg[k][j], nv, node_b, {f32(j) / f32(BT_A), f32(k) / f32(LP_S)}})
				}
			}
			for k in 0 ..< LP_S {
				r0 := lb + u32(k * BT_A)
				r1 := lb + u32((k + 1) * BT_A)
				for j in 0 ..< BT_A {
					jn := (j + 1) % BT_A
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-20)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-20)
				}
			}
		}
		// 3 carved segmented bamboo culm nodes (t = 0.085, 0.475, 0.915)
		node_ts := [3]f32{0.085, 0.475, 0.915}
		nd_ax   := [9]f32{-0.005, -0.004, -0.003, -0.001, 0.001, 0.003, 0.004, 0.005, 0.006}
		nd_dr   := [9]f32{0.0, 0.0006, 0.0018, 0.0025, 0.0025, 0.0018, 0.0008, 0.0003, 0.0}
		for nt in node_ts {
			ng: [9][BT_A]Vec3
			for k in 0 ..< 9 {
				t_k := clamp(nt + nd_ax[k] / 0.168, f32(0.0), f32(1.0))
				C_k := bt_ctr(C_bt0, C_bt1, nt) + T_bt * nd_ax[k]
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					ng[k][j] = C_k + D * (bt_rad(a, t_k) + nd_dr[k])
				}
			}
			nb_n := u32(len(m.verts))
			for k in 0 ..< 9 {
				vc_n := (k == 3 || k == 4) ? scale_rgb(bamboo, 1.12) : node_b
				vc_n.w = MAT_BAMBOO
				for j in 0 ..< BT_A {
					a := math.TAU * f32(j) / f32(BT_A)
					D := U_bt * math.cos(a) + V_bt * math.sin(a)
					da := ng[k][(j + 1) % BT_A] - ng[k][(j + BT_A - 1) % BT_A]
					dt := ng[min(k + 1, 8)][j] - ng[max(k - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), D)
					if mesh_dot(nv, D) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{ng[k][j], nv, vc_n, {f32(j) / f32(BT_A), f32(k) / 8.0}})
				}
			}
			for k in 0 ..< 8 {
				r0 := nb_n + u32(k * BT_A)
				r1 := nb_n + u32((k + 1) * BT_A)
				for j in 0 ..< BT_A {
					jn := (j + 1) % BT_A
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-20)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-20)
				}
			}
		}
		// 3 incised mountain-relief circumferential carving paths around upper bitong body
		for mk in 0 ..< 3 {
			MP_N :: 72
			mp_pts: [MP_N]Vec3
			mp_rad: [MP_N]f32
			mp_col: [MP_N]Vec4
			for j in 0 ..< MP_N {
				a := math.TAU * f32(j) / f32(MP_N)
				t_m := clamp(0.63 + 0.052 * f32(mk) + 0.052 * math.sin(5.0 * a) + 0.018 * math.sin(11.0 * a), f32(0.15), f32(0.86))
				D := U_bt * math.cos(a) + V_bt * math.sin(a)
				mp_pts[j] = bt_ctr(C_bt0, C_bt1, t_m) + D * (bt_rad(a, t_m) + 0.0002)
				mp_rad[j] = 0.00065
				mp_col[j] = end_b
			}
			add_clean_tube_polyline(&m, mp_pts[:], mp_rad[:], mp_col[:], 6, true, false, T_bt)
		}
		// Twin leather suspension loops anchoring bitong cleanly to Lao Gu's rear waist sash
		for lk in 0 ..< 2 {
			dx_l := 0.018 * f32(lk) - 0.009
			lp0 := Vec3{-0.082 + dx_l, 0.916, -0.145}
			lp1 := Vec3{-0.095 + dx_l, 0.922, -0.195}
			lp2 := Vec3{-0.105 + dx_l, 0.878, -0.236}
			lp3 := Vec3{-0.100 + dx_l, 0.840, -0.234}
			l_pts: [25]Vec3
			l_rad: [25]f32
			l_col: [25]Vec4
			for i in 0 ..= 24 {
				u := f32(i) / 24.0
				l_pts[i] = cubic_bezier(lp0, lp1, lp2, lp3, u)
				l_rad[i] = 0.0032
				l_col[i] = leather
			}
			add_clean_tube_polyline(&m, l_pts[:], l_rad[:], l_col[:], 8, false, true, {1, 0, 0})
		}

		// 5 distinct tapering wolf-hair & goat-hair calligraphy brushes fanning from bitong mouth!
		br_uv := [5][2]f32{{-0.017, -0.007}, {-0.008, 0.013}, {0.0, -0.012}, {0.010, 0.011}, {0.017, -0.006}}
		br_len := [5]f32{0.107, 0.126, 0.116, 0.137, 0.101}
		br_lean := [5][2]f32{{-0.017, -0.007}, {-0.009, 0.005}, {0.0, -0.013}, {0.009, 0.004}, {0.017, -0.008}}
		br_sh_col := [5]Vec4{node_b, bamboo, end_b, cinn, bamboo}
		br_hl := [5]f32{0.028, 0.034, 0.031, 0.036, 0.026}
		br_hr := [5]f32{0.0052, 0.0061, 0.0055, 0.0064, 0.0049}
		wolf_c := Vec4{0.49, 0.29, 0.15, MAT_MATTE}
		wet_ink := Vec4{0.035, 0.029, 0.025, MAT_MATTE}
		for bk in 0 ..< 5 {
			O_br := C_bt1 + U_bt * br_uv[bk][0] + V_bt * br_uv[bk][1]
			E_br := O_br + Vec3{br_lean[bk][0], br_len[bk], br_lean[bk][1]}
			A_br := safe_norm(E_br - O_br, {0, 1, 0})
			Ub_r := safe_norm(vec3_cross(A_br, {0, 0, 1}), {1, 0, 0})
			Vb_r := vec3_cross(A_br, Ub_r)
			// Bamboo/lacquer brush shaft descending inside bitong bore
			S0_br := O_br - T_bt * 0.072
			sh_pts: [17]Vec3
			sh_rad: [17]f32
			sh_col: [17]Vec4
			for si in 0 ..= 16 {
				ts := f32(si) / 16.0
				sh_pts[si] = lerp_vec3(S0_br, E_br, ts)
				sh_rad[si] = 0.0042 - 0.0009 * ts + 0.00018 * math.sin(8.0 * math.PI * ts)
				sh_col[si] = br_sh_col[bk]
			}
			add_clean_tube_polyline(&m, sh_pts[:], sh_rad[:], sh_col[:], 10, false, true, {1, 0, 0})
			// Bone ferrule & twin chased brass collars
			add_clean_tube_seg(&m, E_br - A_br * 0.012, E_br, 0.0048, 0.0048, 16, cuff, cuff, true, false)
			add_clean_tube_seg(&m, E_br - A_br * 0.011, E_br - A_br * 0.009, 0.0052, 0.0052, 16, brass, brass, true, true)
			add_clean_tube_seg(&m, E_br - A_br * 0.003, E_br - A_br * 0.001, 0.0052, 0.0052, 16, brass, brass, true, true)
			// Tapered ink-dipped wolf/goat-hair brush belly & tip (28x16 + single-pole tip fan)
			HL :: 28
			HR :: 16
			hg: [HL][HR]Vec3
			hc: [HL]Vec4
			h_base_c := (bk == 1 || bk == 3) ? cuff : wolf_c
			for i in 0 ..< HL {
				t_h := f32(i) / f32(HL)
				C_h := E_br + A_br * (br_hl[bk] * t_h) + U_bt * (0.003 * f32(bk - 2) * t_h * t_h)
				r_b := max(f32(0.00018), br_hr[bk] * (0.78 + 0.45 * math.sin(math.PI * t_h)) * math.pow(1.0 - t_h, f32(0.78)))
				ink_f := smoothstep(0.67, 0.91, t_h)
				vc_h := mix_rgb(h_base_c, wet_ink, ink_f)
				vc_h.w = MAT_MATTE
				hc[i] = vc_h
				for j in 0 ..< HR {
					a := math.TAU * f32(j) / f32(HR)
					r_j := r_b * (1.0 + 0.035 * math.cos(12.0 * a))
					hg[i][j] = C_h + (Ub_r * math.cos(a) + Vb_r * math.sin(a)) * r_j
				}
			}
			hb_idx := u32(len(m.verts))
			for i in 0 ..< HL {
				for j in 0 ..< HR {
					a := math.TAU * f32(j) / f32(HR)
					rad_d := Ub_r * math.cos(a) + Vb_r * math.sin(a)
					da := hg[i][(j + 1) % HR] - hg[i][(j + HR - 1) % HR]
					dt := hg[min(i + 1, HL - 1)][j] - hg[max(i - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dt), rad_d)
					if mesh_dot(nv, rad_d) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{hg[i][j], nv, hc[i], {f32(j) / f32(HR), f32(i) / f32(HL)}})
				}
			}
			for i in 0 ..< HL - 1 {
				r0 := hb_idx + u32(i * HR)
				r1 := hb_idx + u32((i + 1) * HR)
				for j in 0 ..< HR {
					jn := (j + 1) % HR
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			// Single-pole closed brush tip fan
			tip_p := E_br + A_br * br_hl[bk] + U_bt * (0.003 * f32(bk - 2))
			tip_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{tip_p, A_br, wet_ink, {0.5, 1.0}})
			last_r := hb_idx + u32((HL - 1) * HR)
			for j in 0 ..< HR {
				jn := (j + 1) % HR
				emit_indexed_tri_out(&m, last_r + u32(j), last_r + u32(jn), tip_idx, 1e-22)
			}
		}

		// Hanging carved jade & bamboo mountain road-token (lu-yin) at rear-right hip (clears kettle by 5.1cm)
		J_tok := Vec3{0.112, 0.750, -0.193}
		{
			JA :: 64
			JB :: 12
			jg: [JA][JB]Vec3
			for i in 0 ..< JA {
				a := math.TAU * f32(i) / f32(JA)
				ca, sa := math.cos(a), math.sin(a)
				for k in 0 ..< JB {
					b := math.TAU * f32(k) / f32(JB)
					cb, sb := math.cos(b), math.sin(b)
					jg[i][k] = J_tok + Vec3{(0.021 + 0.006 * cb) * ca, (0.030 + 0.006 * cb) * sa, 0.0045 * sb}
				}
			}
			jb_base := u32(len(m.verts))
			for i in 0 ..< JA {
				a := math.TAU * f32(i) / f32(JA)
				ca, sa := math.cos(a), math.sin(a)
				for k in 0 ..< JB {
					b := math.TAU * f32(k) / f32(JB)
					out_r := safe_norm({math.cos(b) * ca, math.cos(b) * sa, math.sin(b)}, {0, 0, -1})
					da := jg[(i + 1) % JA][k] - jg[(i + JA - 1) % JA][k]
					db := jg[i][(k + 1) % JB] - jg[i][(k + JB - 1) % JB]
					nv := safe_norm(vec3_cross(da, db), out_r)
					if mesh_dot(nv, out_r) < 0 { nv = -nv }
					vc_j := scale_rgb(jade_gl, 0.94 + 0.08 * math.cos(b))
					vc_j.w = MAT_GLAZED
					append(&m.verts, Vertex3D{jg[i][k], nv, vc_j, {f32(i) / f32(JA), f32(k) / f32(JB)}})
				}
			}
			for i in 0 ..< JA {
				inext := (i + 1) % JA
				r0 := jb_base + u32(i * JB)
				r1 := jb_base + u32(inext * JB)
				for k in 0 ..< JB {
					kn := (k + 1) % JB
					emit_indexed_tri_out(&m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(k), r1 + u32(kn), r1 + u32(k), 1e-22)
				}
			}
			// Beveled bamboo oval core inset (40x6)
			BA_N :: 40
			b_prof := [6][2]f32{{0.85, -0.0036}, {0.98, -0.0028}, {1.00, -0.0010}, {1.00, 0.0010}, {0.98, 0.0028}, {0.85, 0.0036}}
			bg_in: [6][BA_N]Vec3
			for k in 0 ..< 6 {
				for i in 0 ..< BA_N {
					a := math.TAU * f32(i) / f32(BA_N)
					bg_in[k][i] = J_tok + Vec3{0.016 * b_prof[k][0] * math.cos(a), 0.025 * b_prof[k][0] * math.sin(a), b_prof[k][1]}
				}
			}
			bb_in := u32(len(m.verts))
			for k in 0 ..< 6 {
				for i in 0 ..< BA_N {
					a := math.TAU * f32(i) / f32(BA_N)
					out_r := safe_norm({math.cos(a), math.sin(a), (k < 2) ? f32(-0.5) : ((k > 3) ? f32(0.5) : f32(0.0))}, {0, 0, -1})
					da := bg_in[k][(i + 1) % BA_N] - bg_in[k][(i + BA_N - 1) % BA_N]
					dk := bg_in[min(k + 1, 5)][i] - bg_in[max(k - 1, 0)][i]
					nv := safe_norm(vec3_cross(da, dk), out_r)
					if mesh_dot(nv, out_r) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{bg_in[k][i], nv, node_b, {f32(i) / f32(BA_N), f32(k) / 5.0}})
				}
			}
			for k in 0 ..< 5 {
				r0 := bb_in + u32(k * BA_N)
				r1 := bb_in + u32((k + 1) * BA_N)
				for i in 0 ..< BA_N {
					inext := (i + 1) % BA_N
					emit_indexed_tri_out(&m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
				}
			}
			for end_k in 0 ..< 2 {
				ki := (end_k == 0) ? 0 : 5
				nz := (end_k == 0) ? f32(-1.0) : f32(1.0)
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{J_tok + Vec3{0, 0, b_prof[ki][1]}, {0, 0, nz}, node_b, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for i in 0 ..< BA_N {
					append(&m.verts, Vertex3D{bg_in[ki][i], {0, 0, nz}, node_b, {0.5, 0.5}})
				}
				for i in 0 ..< BA_N {
					inext := (i + 1) % BA_N
					emit_indexed_tri_out(&m, ci, rim + u32(i), rim + u32(inext), 1e-22)
				}
			}
			// Rear-facing raised celadon rim + incised mountain-road glyph
			rm_pts: [48]Vec3
			rm_rad: [48]f32
			rm_col: [48]Vec4
			for i in 0 ..< 48 {
				a := math.TAU * f32(i) / 48.0
				rm_pts[i] = {J_tok.x + 0.014 * math.cos(a), J_tok.y + 0.022 * math.sin(a), -0.197}
				rm_rad[i] = 0.0008
				rm_col[i] = celadon
			}
			add_clean_tube_polyline(&m, rm_pts[:], rm_rad[:], rm_col[:], 8, true, false, {0, 0, -1})

			gl_ctrl := [6]Vec2{{-0.009, -0.012}, {-0.003, -0.006}, {-0.006, 0.0}, {0.005, 0.006}, {0.002, 0.012}, {0.009, 0.016}}
			gl_pts: [33]Vec3
			gl_rad: [33]f32
			gl_col: [33]Vec4
			for i in 0 ..= 32 {
				u := f32(i) / 32.0 * 5.0
				sg := min(int(u), 4)
				lt := u - f32(sg)
				gx := s1_catmull_rom_f32(gl_ctrl[max(sg - 1, 0)].x, gl_ctrl[sg].x, gl_ctrl[sg + 1].x, gl_ctrl[min(sg + 2, 5)].x, lt)
				gy := s1_catmull_rom_f32(gl_ctrl[max(sg - 1, 0)].y, gl_ctrl[sg].y, gl_ctrl[sg + 1].y, gl_ctrl[min(sg + 2, 5)].y, lt)
				gl_pts[i] = {J_tok.x + gx, J_tok.y + gy, -0.1973}
				gl_rad[i] = 0.00075
				gl_col[i] = end_b
			}
			add_clean_tube_polyline(&m, gl_pts[:], gl_rad[:], gl_col[:], 6, false, true, {0, 0, -1})

			// Twin cinnabar silk suspension cords & brass clasp
			for cs in ([2]f32{-0.002, 0.002}) {
				c_pts: [25]Vec3
				c_rad: [25]f32
				c_col: [25]Vec4
				for i in 0 ..= 24 {
					u := f32(i) / 24.0
					c_pts[i] = quad_bezier({0.092 + cs, 0.909, -0.117}, {0.125 + cs, 0.853, -0.161}, {0.112 + cs, 0.784, -0.193}, u)
					c_rad[i] = 0.0018
					c_col[i] = cinn
				}
				add_clean_tube_polyline(&m, c_pts[:], c_rad[:], c_col[:], 8, false, true, {1, 0, 0})
			}
			add_sculpted_ellipsoid(&m, {0.112, 0.784, -0.193}, {0.004, 0.004, 0.004}, 0, 8, 16, brass)
		}
	}

	// 2. Heroic Elder Lao Gu head (32x24 organic face, warm elder expression, 128 curved silver filaments)
	//    + 5-ring hex-twill braided bamboo douli hat + finer 3-strand silver-gray braided Qing queue!
	hp := Vec3{0, 1.560, 0}
	add_sculpted_head(&m, hp, SKIN_SUNLIT, "merchant")
	add_qing_headgear(&m, hp, "merchant", trim)

	// Finer weathered silver-gray 3-strand braided Qing queue clearing pole & bedroll cleanly
	braid_ctrl := [7]Vec3{
		{ 0.000, 1.495, -0.085}, { 0.006, 1.425, -0.145},
		{-0.004, 1.352, -0.185}, { 0.008, 1.280, -0.248},
		{ 0.018, 1.205, -0.322}, { 0.026, 1.115, -0.334},
		{ 0.022, 1.035, -0.302},
	}
	BR_N :: 64
	q_spine: [BR_N + 1]Vec3
	for i in 0 ..= BR_N {
		u := f32(i) / f32(BR_N) * 6.0
		seg := min(int(u), 5)
		lt := u - f32(seg)
		p0 := braid_ctrl[max(seg - 1, 0)]
		p1 := braid_ctrl[seg]
		p2 := braid_ctrl[seg + 1]
		p3 := braid_ctrl[min(seg + 2, 6)]
		q_spine[i] = mesh_catmull_rom(p0, p1, p2, p3, lt)
	}
	strand_cols := [3]Vec4{
		q_silv,
		{0.72, 0.70, 0.67, MAT_MATTE},
		{0.40, 0.39, 0.38, MAT_MATTE},
	}
	for k in 0 ..< 3 {
		spts: [BR_N + 1]Vec3
		srad: [BR_N + 1]f32
		for i in 0 ..= BR_N {
			t := f32(i) / f32(BR_N)
			R := 0.023 - 0.0115 * t
			b := math.TAU * (4.0 * t + f32(k) / 3.0)
			spts[i] = q_spine[i] + Vec3{R * 0.44 * math.cos(b), 0, R * 0.24 * math.sin(2.0 * b)}
			srad[i] = R * 0.42
		}
		add_tube_path(&m, spts[:], srad[:], 10, strand_cols[k], true)
	}
	// Cinnabar tie wrap + silver-gray tassel tuft at queue tip
	add_cylinder_between(&m, braid_ctrl[6] - Vec3{0, 0.005, 0}, braid_ctrl[6] - Vec3{0, 0.025, 0}, 0.014, 0.013, 14, cinn, true)
	add_cylinder_between(&m, braid_ctrl[6] - Vec3{0, 0.024, 0}, braid_ctrl[6] - Vec3{0, 0.068, 0}, 0.012, 0.0045, 12, q_silv, true)

	// 3. Smoothly lofted raglan left shoulder dome concealing articulated build_merchant_arm_l_mesh at {-0.21, 1.28, 0.0}
	add_raglan_cap(&m, {-0.210, 1.285, 0.0}, {0.070, 0.060, 0.072}, -1.0, 0.011, magua, pipe_c)

	// 4. Pass-5 Quilted Indigo Collarbone Shoulder Pole Cushions with diamond quilting & saddle stitches (Agent 005)!
	for s in ([2]f32{-1.0, 1.0}) {
		C_pad := Vec3{s * 0.192, 1.318, -0.078}
		R_pad := Vec3{0.084, 0.039, 0.066}
		QP_A :: 48
		QP_B :: 24
		pg := make([][QP_A]Vec3, QP_B + 1, context.temp_allocator)
		pn := make([][QP_A]Vec3, QP_B + 1, context.temp_allocator)
		pc := make([][QP_A]Vec4, QP_B + 1, context.temp_allocator)
		for ib in 0 ..= QP_B {
			b := math.PI * 0.495 * f32(ib) / f32(QP_B)
			vb := math.sin(b)
			cb := math.cos(b)
			for ia in 0 ..< QP_A {
				a := math.TAU * f32(ia) / f32(QP_A)
				p0 := eval_raglan_pt(C_pad, R_pad, s, 0.006, a, b, true)
				n0 := eval_raglan_nrm(C_pad, R_pad, s, 0.006, a, b, true)
				dz := abs(p0.z - merchant_pole_pt(p0.x).z)
				M := smoothstep(0.02, 0.30, vb) * smoothstep(0.027, 0.038, dz) * cb * cb
				A_q := 6.0 * a + 8.0 * b
				F_q := 6.0 * a - 8.0 * b
				sA := math.sin(A_q)
				sF := math.sin(F_q)
				Q := sA * sA * sF * sF
				pg[ib][ia] = p0 + n0 * (0.0022 * M * Q)
				pn[ib][ia] = n0
				vc := scale_rgb(magua, 0.88 + 0.18 * Q)
				vc.w = MAT_MATTE
				pc[ib][ia] = vc
			}
		}
		pb_base := u32(len(m.verts))
		for ib in 0 ..= QP_B {
			for ia in 0 ..< QP_A {
				da := pg[ib][(ia + 1) % QP_A] - pg[ib][(ia + QP_A - 1) % QP_A]
				db := pg[min(ib + 1, QP_B)][ia] - pg[max(ib - 1, 0)][ia]
				nv := safe_norm(vec3_cross(da, db), pn[ib][ia])
				if mesh_dot(nv, pn[ib][ia]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{pg[ib][ia], nv, pc[ib][ia], {f32(ia) / f32(QP_A), f32(ib) / f32(QP_B)}})
			}
		}
		for ib in 0 ..< QP_B {
			r0 := pb_base + u32(ib * QP_A)
			r1 := pb_base + u32((ib + 1) * QP_A)
			for ia in 0 ..< QP_A {
				inext := (ia + 1) % QP_A
				emit_indexed_tri_out(&m, r0 + u32(ia), r0 + u32(inext), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(ia), r1 + u32(inext), r1 + u32(ia), 1e-22)
			}
		}
		// Closed pole apex fan
		pole_p := eval_raglan_pt(C_pad, R_pad, s, 0.006, 0.0, f32(math.PI * 0.5), true)
		pole_n := eval_raglan_nrm(C_pad, R_pad, s, 0.006, 0.0, f32(math.PI * 0.5), true)
		p_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pole_p, pole_n, magua, {0.5, 1.0}})
		top_r := pb_base + u32(QP_B * QP_A)
		for ia in 0 ..< QP_A {
			inext := (ia + 1) % QP_A
			emit_indexed_tri_out(&m, top_r + u32(ia), top_r + u32(inext), p_idx, 1e-22)
		}
		// 2 rows x 24 hemp saddle stitches per quilted pad (skipping pole-contact groove dz < 0.029)
		for br_st in ([2]f32{0.12, 0.34}) {
			vb := math.sin(br_st)
			cb := math.cos(br_st)
			for j in 0 ..< 24 {
				st_pts: [6]Vec3
				st_rad: [6]f32
				st_col: [6]Vec4
				skip_st := false
				for ti in 0 ..= 5 {
					t_s := f32(ti) / 5.0
					a_s := math.TAU * (f32(j) + 0.12 + 0.62 * t_s) / 24.0
					p0 := eval_raglan_pt(C_pad, R_pad, s, 0.006, a_s, br_st, true)
					n0 := eval_raglan_nrm(C_pad, R_pad, s, 0.006, a_s, br_st, true)
					dz := abs(p0.z - merchant_pole_pt(p0.x).z)
					if dz < 0.029 {
						skip_st = true
						break
					}
					M := smoothstep(0.02, 0.30, vb) * smoothstep(0.027, 0.038, dz) * cb * cb
					sA := math.sin(6.0 * a_s + 8.0 * br_st)
					sF := math.sin(6.0 * a_s - 8.0 * br_st)
					q_p := p0 + n0 * (0.0022 * M * sA * sA * sF * sF)
					st_pts[ti] = q_p + n0 * (0.00025 + 0.00038 * math.sin(math.PI * t_s))
					st_rad[ti] = 0.00043
					st_col[ti] = pipe_c
				}
				if !skip_st {
					add_clean_tube_polyline(&m, st_pts[:], st_rad[:], st_col[:], 5, false, true, {0, 1, 0})
				}
			}
		}
	}

	// 5. Pass-5 Polished Split-Bamboo Biandan Carrying Pole passing through EXACT locked hooks {+-0.655, 1.292, -0.135}:
	//    128x36 split-grain shaft, 12 fiber fillets, 10 smooth indexed culm nodes, chased brass end-ferrules & braided hemp stops (Agent 005)!
	{
		pole_frame :: proc(x: f32) -> (P, T, U, B_ax: Vec3, R: f32) {
			P = merchant_pole_pt(x)
			R = merchant_pole_rad(x)
			T = safe_norm(merchant_pole_pt(x + 0.0005) - merchant_pole_pt(x - 0.0005), {1, 0, 0})
			B_ax = safe_norm(vec3_cross(T, {0, 1, 0}), {0, 0, 1})
			U = vec3_cross(B_ax, T)
			return
		}
		pole_wear :: proc(x: f32) -> f32 {
			w_g := 1.0 - smoothstep(0.285, 0.305, x) * (1.0 - smoothstep(0.415, 0.435, x))
			return w_g * smoothstep(0.018, 0.034, abs(abs(x) - 0.655))
		}
		pole_x_at :: proc(fi, n_ax: int) -> f32 {
			// Retain exact 64-station spacing subdivided cleanly
			u_s := f32(fi) * 64.0 / f32(n_ax)
			d_c := abs(u_s - 32.0)
			sgn: f32 = (u_s < 32.0) ? -1.0 : 1.0
			return sgn * ((d_c <= 28.0) ? (0.655 * d_c / 28.0) : (0.655 + 0.095 * (d_c - 28.0) / 4.0))
		}

		PS_AX :: 128
		PS_RD :: 36
		pg_p := make([][PS_RD]Vec3, PS_AX + 1, context.temp_allocator)
		pd_p := make([][PS_RD]Vec3, PS_AX + 1, context.temp_allocator)
		pc_p := make([][PS_RD]Vec4, PS_AX + 1, context.temp_allocator)
		for i in 0 ..= PS_AX {
			x := pole_x_at(i, PS_AX)
			P, _, U, B_ax, R := pole_frame(x)
			W := pole_wear(x)
			for j in 0 ..< PS_RD {
				a := math.TAU * f32(j) / f32(PS_RD)
				g := a + 0.021 * math.sin(13.0 * x) + 0.009 * math.sin(37.0 * x + 2.0 * a)
				dr := W * (0.00019 * math.cos(18.0 * g) + 0.000085 * math.cos(31.0 * g + 6.0 * x) - 0.00032 * math.pow(abs(math.cos(g)), f32(24.0)))
				D := U * math.cos(a) + B_ax * math.sin(a)
				pg_p[i][j] = P + D * (R + dr)
				pd_p[i][j] = D
				vc := scale_rgb(bamboo, 1.0 + 0.075 * math.cos(18.0 * g) + 0.035 * math.cos(31.0 * g + 6.0 * x) + 0.028 * math.sin(11.0 * x))
				vc.w = MAT_BAMBOO
				pc_p[i][j] = vc
			}
		}
		pb_p := u32(len(m.verts))
		for i in 0 ..= PS_AX {
			for j in 0 ..< PS_RD {
				da := pg_p[i][(j + 1) % PS_RD] - pg_p[i][(j + PS_RD - 1) % PS_RD]
				dx := pg_p[min(i + 1, PS_AX)][j] - pg_p[max(i - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, dx), pd_p[i][j])
				if mesh_dot(nv, pd_p[i][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{pg_p[i][j], nv, pc_p[i][j], {f32(j) / f32(PS_RD), f32(i) / f32(PS_AX)}})
			}
		}
		for i in 0 ..< PS_AX {
			r0 := pb_p + u32(i * PS_RD)
			r1 := pb_p + u32((i + 1) * PS_RD)
			for j in 0 ..< PS_RD {
				jn := (j + 1) % PS_RD
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}

		// 12 longitudinal split-bamboo fiber fillets (cleanly breaking across wear/grip zones)
		fil_c0 := scale_rgb(bamboo, 1.16)
		fil_c0.w = MAT_BAMBOO
		fil_c1 := scale_rgb(node_b, 1.18)
		fil_c1.w = MAT_BAMBOO
		for fk in 0 ..< 12 {
			FC_N :: 64
			f_col := (fk % 2 == 0) ? fil_c0 : fil_c1
			run_pts: [FC_N + 1]Vec3
			run_rad: [FC_N + 1]f32
			run_col: [FC_N + 1]Vec4
			run_len := 0
			for i in 0 ..= FC_N {
				x := lerp_f32(-0.700, 0.700, f32(i) / f32(FC_N))
				W := pole_wear(x)
				if W < 0.05 {
					if run_len >= 3 {
						add_clean_tube_polyline(&m, run_pts[:run_len], run_rad[:run_len], run_col[:run_len], 5, false, true, {0, 1, 0})
					}
					run_len = 0
					continue
				}
				P, _, U, B_ax, R := pole_frame(x)
				a := math.TAU * f32(fk) / 12.0 + 0.014 * math.sin(17.0 * x + f32(fk))
				D := U * math.cos(a) + B_ax * math.sin(a)
				run_pts[run_len] = P + D * (R - 0.00012)
				run_rad[run_len] = max(f32(0.00006), 0.00024 * W)
				run_col[run_len] = f_col
				run_len += 1
			}
			if run_len >= 3 {
				add_clean_tube_polyline(&m, run_pts[:run_len], run_rad[:run_len], run_col[:run_len], 5, false, true, {0, 1, 0})
			}
		}

		// 10 smooth 8x36 indexed bamboo culm nodes (leaving right-hand grip x = 0.31..0.41 smooth!)
		node_xs := [10]f32{-0.715, -0.565, -0.445, -0.290, -0.080, 0.080, 0.255, 0.455, 0.568, 0.715}
		nd_off  := [9]f32{-0.009, -0.007, -0.005, -0.003, 0.0, 0.003, 0.005, 0.007, 0.009}
		nd_inc  := [9]f32{-0.00035, 0.0017, 0.0031, 0.0039, 0.0042, 0.0039, 0.0031, 0.0017, -0.00035}
		nd_mul  := [9]f32{0.82, 0.92, 1.14, 1.30, 1.48, 1.24, 1.08, 0.90, 0.80}
		for nx in node_xs {
			ng: [9][PS_RD]Vec3
			nd: [9][PS_RD]Vec3
			for k in 0 ..< 9 {
				P, _, U, B_ax, R := pole_frame(nx + nd_off[k])
				for j in 0 ..< PS_RD {
					a := math.TAU * f32(j) / f32(PS_RD)
					D := U * math.cos(a) + B_ax * math.sin(a)
					ng[k][j] = P + D * (R + nd_inc[k])
					nd[k][j] = D
				}
			}
			nb_p := u32(len(m.verts))
			for k in 0 ..< 9 {
				vc := (k == 4) ? scale_rgb(bamboo, 1.12) : scale_rgb(node_b, nd_mul[k])
				vc.w = MAT_BAMBOO
				for j in 0 ..< PS_RD {
					da := ng[k][(j + 1) % PS_RD] - ng[k][(j + PS_RD - 1) % PS_RD]
					dx := ng[min(k + 1, 8)][j] - ng[max(k - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dx), nd[k][j])
					if mesh_dot(nv, nd[k][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{ng[k][j], nv, vc, {f32(j) / f32(PS_RD), f32(k) / 8.0}})
				}
			}
			for k in 0 ..< 8 {
				r0 := nb_p + u32(k * PS_RD)
				r1 := nb_p + u32((k + 1) * PS_RD)
				for j in 0 ..< PS_RD {
					jn := (j + 1) % PS_RD
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
		}

		// Chased stepped brass end-ferrules (12x48 + flat distal cap + inset end_b core + 16 chased chevrons/end)
		// + twin braided hemp basket stop-coils (u = 0.682..0.700)!
		fer_u := [13]f32{0.724, 0.726, 0.729, 0.732, 0.734, 0.736, 0.738, 0.740, 0.743, 0.746, 0.749, 0.752, 0.754}
		fer_r := [13]f32{0.0215, 0.023, 0.025, 0.027, 0.026, 0.029, 0.031, 0.030, 0.027, 0.025, 0.023, 0.021, 0.019}
		eval_fer_r :: proc(fer_u, fer_r: [13]f32, u: f32) -> f32 {
			for k in 0 ..< 12 {
				if u >= fer_u[k] && u <= fer_u[k + 1] {
					t := (u - fer_u[k]) / max(fer_u[k + 1] - fer_u[k], f32(1e-5))
					return lerp_f32(fer_r[k], fer_r[k + 1], t)
				}
			}
			return fer_r[12]
		}
		br_dark := scale_rgb(brass, 0.62)
		br_dark.w = MAT_GLAZED
		for s in ([2]f32{-1.0, 1.0}) {
			FR_S :: 48
			fg_f: [13][FR_S]Vec3
			fd_f: [13][FR_S]Vec3
			for k in 0 ..< 13 {
				P, _, U, B_ax, _ := pole_frame(s * fer_u[k])
				for j in 0 ..< FR_S {
					a := math.TAU * f32(j) / f32(FR_S)
					D := U * math.cos(a) + B_ax * math.sin(a)
					fg_f[k][j] = P + D * fer_r[k]
					fd_f[k][j] = D
				}
			}
			fb_f := u32(len(m.verts))
			for k in 0 ..< 13 {
				vc := brass
				if k == 4 {
					vc = scale_rgb(brass, 0.48)
				} else if k == 6 || k == 12 {
					vc = scale_rgb(brass, 1.13)
				}
				vc.w = MAT_GLAZED
				for j in 0 ..< FR_S {
					da := fg_f[k][(j + 1) % FR_S] - fg_f[k][(j + FR_S - 1) % FR_S]
					dk := fg_f[min(k + 1, 12)][j] - fg_f[max(k - 1, 0)][j]
					nv := safe_norm(vec3_cross(da, dk), fd_f[k][j])
					if mesh_dot(nv, fd_f[k][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{fg_f[k][j], nv, vc, {f32(j) / f32(FR_S), f32(k) / 12.0}})
				}
			}
			for k in 0 ..< 12 {
				r0 := fb_f + u32(k * FR_S)
				r1 := fb_f + u32((k + 1) * FR_S)
				for j in 0 ..< FR_S {
					jn := (j + 1) % FR_S
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			// Flat distal brass cap + inset bamboo end-grain core disk
			P_end, T_end, U_end, B_end, _ := pole_frame(s * 0.754)
			cap_n := T_end * s
			ec_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{P_end, cap_n, scale_rgb(brass, 1.08), {0.5, 0.5}})
			erim := u32(len(m.verts))
			for j in 0 ..< FR_S {
				append(&m.verts, Vertex3D{fg_f[12][j], cap_n, scale_rgb(brass, 1.08), {0.5, 0.5}})
			}
			for j in 0 ..< FR_S {
				jn := (j + 1) % FR_S
				emit_indexed_tri_out(&m, ec_idx, erim + u32(j), erim + u32(jn), 1e-22)
			}
			P_in := P_end + cap_n * 0.00035
			ic_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{P_in, cap_n, end_b, {0.5, 0.5}})
			irim := u32(len(m.verts))
			for j in 0 ..< FR_S {
				a := math.TAU * f32(j) / f32(FR_S)
				append(&m.verts, Vertex3D{P_in + (U_end * math.cos(a) + B_end * math.sin(a)) * 0.014, cap_n, end_b, {0.5, 0.5}})
			}
			for j in 0 ..< FR_S {
				jn := (j + 1) % FR_S
				emit_indexed_tri_out(&m, ic_idx, irim + u32(j), irim + u32(jn), 1e-22)
			}
			// 16 chased brass chevron engravings per ferrule
			for ck in 0 ..< 16 {
				ch_pts: [9]Vec3
				ch_rad: [9]f32
				ch_col: [9]Vec4
				for ti in 0 ..= 8 {
					t_c := f32(ti) / 8.0
					a_c := math.TAU * (f32(ck) + 0.12 + 0.76 * t_c) / 16.0
					u_c := 0.739 + 0.004 * (1.0 - abs(2.0 * t_c - 1.0))
					Pc, _, Uc, Bc, _ := pole_frame(s * u_c)
					D_c := Uc * math.cos(a_c) + Bc * math.sin(a_c)
					ch_pts[ti] = Pc + D_c * (eval_fer_r(fer_u, fer_r, u_c) + 0.00010)
					ch_rad[ti] = 0.00032
					ch_col[ti] = br_dark
				}
				add_clean_tube_polyline(&m, ch_pts[:], ch_rad[:], ch_col[:], 5, false, true, {0, 1, 0})
			}

			// Braided hemp basket stop-coil (main 120x8 helix + 3 twisted 144x5 micro-fibers)
			HS_N :: 120
			h_pts: [HS_N + 1]Vec3
			h_rad: [HS_N + 1]f32
			h_col: [HS_N + 1]Vec4
			for i in 0 ..= HS_N {
				t_h := f32(i) / f32(HS_N)
				u_h := 0.682 + 0.018 * t_h
				a_h := 10.0 * math.PI * t_h + s * 0.23
				Ph, _, Uh, Bh, Rh := pole_frame(s * u_h)
				Dh := Uh * math.cos(a_h) + Bh * math.sin(a_h)
				bury := (1.0 - smoothstep(0.0, 0.025, t_h)) + smoothstep(0.975, 1.0, t_h)
				h_pts[i] = Ph + Dh * (Rh + 0.00145 - 0.0018 * bury)
				h_rad[i] = 0.00185
				h_col[i] = hemp
			}
			add_clean_tube_polyline(&m, h_pts[:], h_rad[:], h_col[:], 8, false, true, {0, 1, 0})
			for fk in 0 ..< 3 {
				MF_N :: 144
				f_pts: [MF_N + 1]Vec3
				f_rad: [MF_N + 1]f32
				f_col: [MF_N + 1]Vec4
				for i in 0 ..= MF_N {
					t_f := f32(i) / f32(MF_N)
					u_f := 0.682 + 0.018 * t_f
					a_f := 10.0 * math.PI * t_f + s * 0.23
					Pf, Tf, Uf, Bf, Rf := pole_frame(s * u_f)
					Df := Uf * math.cos(a_f) + Bf * math.sin(a_f)
					Tang := safe_norm((-Uf * math.sin(a_f) + Bf * math.cos(a_f)) * (10.0 * math.PI * Rf) + Tf * (s * 0.018), {0, 1, 0})
					N1 := safe_norm(Df - Tang * mesh_dot(Df, Tang), {0, 1, 0})
					N2 := vec3_cross(Tang, N1)
					bury := (1.0 - smoothstep(0.0, 0.025, t_f)) + smoothstep(0.975, 1.0, t_f)
					C_h := Pf + Df * (Rf + 0.00145 - 0.0018 * bury)
					ph := math.TAU * (31.0 * t_f + f32(fk) / 3.0)
					f_pts[i] = C_h + (N1 * math.cos(ph) + N2 * math.sin(ph)) * 0.00162
					f_rad[i] = 0.00030
					f_col[i] = hemp2
				}
				add_clean_tube_polyline(&m, f_pts[:], f_rad[:], f_col[:], 5, false, true, {0, 1, 0})
			}
		}
	}

	// 6. Lao Gu's static right arm reaching firmly up with 5-finger articulated grip around flexed biandan pole!
	add_organic_sleeve(
		&m,
		{0.21, 1.28, 0.0},
		{0.31, 1.18, 0.02},
		{0.355, 1.312, -0.090},
		0.096, 0.074, 0.049,
		indigo, cuff, SKIN_HAND,
		true,
	)

	// 7. Pass-5 Tightly Stitched Canvas Bedroll strapped across upper-mid back (Agent 003):
	//    96x64 stitched canvas shell + rear overlapped welt + 96 saddle stitches + multi-spiral folded wool
	//    blanket ends + conformal leather cinch straps, brass prong buckles & leather keeper loops!
	B := Vec3{0, 1.145, -0.218}
	eval_bedroll_r :: proc(x, a: f32) -> f32 {
		d := (abs(x) - 0.148) / 0.024
		return 0.077 - 0.0048 * math.exp(-d * d) + 0.0018 * math.sin(6.0 * a + 11.0 * x) + 0.00042 * math.sin(19.0 * a - 34.0 * x)
	}
	{
		BR_AX :: 96
		BR_RD :: 64
		roll_g := make([][BR_RD]Vec3, BR_AX + 1, context.temp_allocator)
		for i in 0 ..= BR_AX {
			x := -0.242 + 0.484 * f32(i) / f32(BR_AX)
			for j in 0 ..< BR_RD {
				a := math.TAU * f32(j) / f32(BR_RD)
				r := eval_bedroll_r(x, a)
				roll_g[i][j] = B + Vec3{x, r * math.cos(a), r * math.sin(a)}
			}
		}
		rb := u32(len(m.verts))
		for i in 0 ..= BR_AX {
			x := -0.242 + 0.484 * f32(i) / f32(BR_AX)
			for j in 0 ..< BR_RD {
				a := math.TAU * f32(j) / f32(BR_RD)
				dx := roll_g[min(i + 1, BR_AX)][j] - roll_g[max(i - 1, 0)][j]
				da := roll_g[i][(j + 1) % BR_RD] - roll_g[i][(j + BR_RD - 1) % BR_RD]
				out_r := Vec3{0, math.cos(a), math.sin(a)}
				n := safe_norm(vec3_cross(da, dx), out_r)
				if mesh_dot(n, out_r) < 0 { n = -n }
				shade := 0.95 + 0.055 * math.cos(a) + 0.025 * math.sin(19.0 * a - 34.0 * x)
				append(&m.verts, Vertex3D{roll_g[i][j], n, scale_rgb(canvas, shade), {f32(i) / f32(BR_AX), f32(j) / f32(BR_RD)}})
			}
		}
		for i in 0 ..< BR_AX {
			r0 := rb + u32(i * BR_RD)
			r1 := rb + u32((i + 1) * BR_RD)
			for j in 0 ..< BR_RD {
				jn := (j + 1) % BR_RD
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		// Rear overlapped canvas welt seam + 2 rows of 48 hemp saddle stitches (omitting cinch zones)
		wl_pts: [BR_AX + 1]Vec3
		wl_rad: [BR_AX + 1]f32
		wl_col: [BR_AX + 1]Vec4
		for i in 0 ..= BR_AX {
			x := -0.242 + 0.484 * f32(i) / f32(BR_AX)
			a := -1.72 + 0.035 * math.sin(18.0 * x)
			E := Vec3{0, math.cos(a), math.sin(a)}
			wl_pts[i] = B + Vec3{x, 0, 0} + E * (eval_bedroll_r(x, a) + 0.0007)
			wl_rad[i] = 0.00135
			wl_col[i] = fold_c
		}
		add_clean_tube_polyline(&m, wl_pts[:], wl_rad[:], wl_col[:], 8, false, true, {0, 1, 0})
		for rs in ([2]f32{-1.0, 1.0}) {
			for si in 0 ..< 48 {
				x_mid := -0.238 + 0.0099 * f32(si) + 0.0030
				if abs(abs(x_mid) - 0.148) < 0.020 { continue }
				st_pts: [6]Vec3
				st_rad: [6]f32
				st_col: [6]Vec4
				for q in 0 ..= 5 {
					u := f32(q) / 5.0
					x := -0.238 + 0.0099 * f32(si) + 0.0060 * u
					a := -1.72 + 0.035 * math.sin(18.0 * x) + rs * 0.037
					E := Vec3{0, math.cos(a), math.sin(a)}
					st_pts[q] = B + Vec3{x, 0, 0} + E * (eval_bedroll_r(x, a) + 0.00035 + 0.00048 * math.sin(math.PI * u))
					st_rad[q] = 0.00042
					st_col[q] = pipe_c
				}
				add_clean_tube_polyline(&m, st_pts[:], st_rad[:], st_col[:], 5, false, true, {0, 1, 0})
			}
		}

		wool_c := Vec4{0.69, 0.585, 0.425, MAT_MATTE}
		l_pipe := scale_rgb(leather, 1.35)
		br_hi  := scale_rgb(brass, 1.08)
		for s in ([2]f32{-1.0, 1.0}) {
			end_i := (s < 0) ? 0 : BR_AX
			ec := B + Vec3{s * 0.242, 0, 0}
			for j in 0 ..< BR_RD {
				jn := (j + 1) % BR_RD
				emit_tri_flat_out(&m, ec, roll_g[end_i][j], roll_g[end_i][jn], {s, 0, 0}, fold_c)
			}

			// Multi-spiral folded wool blanket end ribbon (160x16 closed elliptical sweep, 5.25 turns + selvage & crease)
			WR_U :: 160
			WR_V :: 16
			wg := make([][WR_V]Vec3, WR_U + 1, context.temp_allocator)
			wr := make([][WR_V]Vec3, WR_U + 1, context.temp_allocator)
			wc := make([][WR_V]Vec4, WR_U + 1, context.temp_allocator)
			sv_pts: [WR_U + 1]Vec3
			sv_rad: [WR_U + 1]f32
			sv_col: [WR_U + 1]Vec4
			cr_pts: [WR_U + 1]Vec3
			cr_rad: [WR_U + 1]f32
			cr_col: [WR_U + 1]Vec4
			for i_u in 0 ..= WR_U {
				u := f32(i_u) / f32(WR_U)
				A_w := 0.35 + 5.25 * math.TAU * u
				F_w := Vec3{0, math.cos(A_w), s * math.sin(A_w)}
				D_w := B + Vec3{s * (0.2435 + 0.00055 * math.sin(3.0 * A_w)), 0, 0} + F_w * (0.008 + 0.063 * u)
				sv_pts[i_u] = D_w + Vec3{s * 0.00405, 0, 0} + F_w * 0.0011
				sv_rad[i_u] = 0.00058
				sv_col[i_u] = pipe_c
				cr_pts[i_u] = D_w - F_w * 0.00548 + Vec3{s * 0.0003, 0, 0}
				cr_rad[i_u] = 0.00055
				cr_col[i_u] = fold_c
				for j in 0 ..< WR_V {
					b := math.TAU * f32(j) / f32(WR_V)
					cb, sb := math.cos(b), math.sin(b)
					wg[i_u][j] = D_w + F_w * (0.00555 * cb) + Vec3{s * 0.00415 * sb, 0, 0}
					wr[i_u][j] = safe_norm(F_w * (cb / 0.00555) + Vec3{s * sb / 0.00415, 0, 0}, {s, 0, 0})
					sh := 0.90 + 0.09 * sb + 0.025 * math.cos(7.0 * A_w)
					vc := scale_rgb(wool_c, sh)
					vc.w = MAT_MATTE
					wc[i_u][j] = vc
				}
			}
			wb_r := u32(len(m.verts))
			for i_u in 0 ..= WR_U {
				for j in 0 ..< WR_V {
					du := wg[min(i_u + 1, WR_U)][j] - wg[max(i_u - 1, 0)][j]
					db := wg[i_u][(j + 1) % WR_V] - wg[i_u][(j + WR_V - 1) % WR_V]
					nv := safe_norm(vec3_cross(db, du), wr[i_u][j])
					if mesh_dot(nv, wr[i_u][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{wg[i_u][j], nv, wc[i_u][j], {f32(j) / f32(WR_V), f32(i_u) / f32(WR_U)}})
				}
			}
			for i_u in 0 ..< WR_U {
				r0 := wb_r + u32(i_u * WR_V)
				r1 := wb_r + u32((i_u + 1) * WR_V)
				for j in 0 ..< WR_V {
					jn := (j + 1) % WR_V
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
			// Cap both wool ribbon ends
			for end_k in 0 ..< 2 {
				ri := (end_k == 0) ? 0 : WR_U
				u := (end_k == 0) ? f32(0.0) : f32(1.0)
				A_w := 0.35 + 5.25 * math.TAU * u
				F_w := Vec3{0, math.cos(A_w), s * math.sin(A_w)}
				D_w := B + Vec3{s * (0.2435 + 0.00055 * math.sin(3.0 * A_w)), 0, 0} + F_w * (0.008 + 0.063 * u)
				cn := safe_norm(Vec3{0, -math.sin(A_w), s * math.cos(A_w)} * ((end_k == 0) ? f32(-1.0) : f32(1.0)), {0, 1, 0})
				ci := u32(len(m.verts))
				append(&m.verts, Vertex3D{D_w, cn, wool_c, {0.5, 0.5}})
				rim := u32(len(m.verts))
				for j in 0 ..< WR_V {
					append(&m.verts, Vertex3D{wg[ri][j], cn, wool_c, {0.5, 0.5}})
				}
				for j in 0 ..< WR_V {
					jn := (j + 1) % WR_V
					emit_indexed_tri_out(&m, ci, rim + u32(j), rim + u32(jn), 1e-22)
				}
			}
			add_clean_tube_polyline(&m, sv_pts[:], sv_rad[:], sv_col[:], 5, false, true, {s, 0, 0})
			add_clean_tube_polyline(&m, cr_pts[:], cr_rad[:], cr_col[:], 5, false, true, {s, 0, 0})
			add_sculpted_torus(&m, B + Vec3{s * 0.236, 0, 0}, {0, 1, 0}, {0, 0, 1}, 0.077, 0.0038, 64, 10, pipe_c)

			// Conformal leather cinch strap hugging pinched canvas + twin raised piping cords
			CN_A :: 80
			CN_B :: 16
			cg := make([][CN_B]Vec3, CN_A, context.temp_allocator)
			cr_n := make([][CN_B]Vec3, CN_A, context.temp_allocator)
			for ia in 0 ..< CN_A {
				a := math.TAU * f32(ia) / f32(CN_A)
				E := Vec3{0, math.cos(a), math.sin(a)}
				for ib in 0 ..< CN_B {
					b := math.TAU * f32(ib) / f32(CN_B)
					x_c := s * 0.148 + 0.018 * math.cos(b)
					r_c := eval_bedroll_r(x_c, a) + 0.0024 + 0.0026 * math.sin(b)
					cg[ia][ib] = B + Vec3{x_c, 0, 0} + E * r_c
					cr_n[ia][ib] = safe_norm(Vec3{math.cos(b) / 0.018, 0, 0} + E * (math.sin(b) / 0.0026), E)
				}
			}
			cb_st := u32(len(m.verts))
			for ia in 0 ..< CN_A {
				for ib in 0 ..< CN_B {
					da := cg[(ia + 1) % CN_A][ib] - cg[(ia + CN_A - 1) % CN_A][ib]
					db := cg[ia][(ib + 1) % CN_B] - cg[ia][(ib + CN_B - 1) % CN_B]
					nv := safe_norm(vec3_cross(da, db), cr_n[ia][ib])
					if mesh_dot(nv, cr_n[ia][ib]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{cg[ia][ib], nv, leather, {f32(ia) / f32(CN_A), f32(ib) / f32(CN_B)}})
				}
			}
			for ia in 0 ..< CN_A {
				inext := (ia + 1) % CN_A
				r0 := cb_st + u32(ia * CN_B)
				r1 := cb_st + u32(inext * CN_B)
				for ib in 0 ..< CN_B {
					ibn := (ib + 1) % CN_B
					emit_indexed_tri_out(&m, r0 + u32(ib), r0 + u32(ibn), r1 + u32(ibn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(ib), r1 + u32(ibn), r1 + u32(ib), 1e-22)
				}
			}
			for q_p in ([2]f32{-1.0, 1.0}) {
				pp_pts: [CN_A]Vec3
				pp_rad: [CN_A]f32
				pp_col: [CN_A]Vec4
				x_p := s * 0.148 + q_p * 0.015
				for ia in 0 ..< CN_A {
					a := math.TAU * f32(ia) / f32(CN_A)
					E := Vec3{0, math.cos(a), math.sin(a)}
					pp_pts[ia] = B + Vec3{x_p, 0, 0} + E * (eval_bedroll_r(x_p, a) + 0.0044)
					pp_rad[ia] = 0.0011
					pp_col[ia] = l_pipe
				}
				add_clean_tube_polyline(&m, pp_pts[:], pp_rad[:], pp_col[:], 6, true, false, {1, 0, 0})
			}

			// Chamfered brass buckle, 20-sec hinge barrel, tapered prong, twin collars & leather keeper loop!
			bp := B + Vec3{s * 0.148, 0, 0}
			C_bk := B + Vec3{s * 0.148, 0.010, -0.078}
			add_chamfered_buckle(&m, C_bk, 0.018, 0.014, 0.005, -1.0, brass)
			add_clean_tube_seg(&m, C_bk + Vec3{-0.0105, -0.0036, -0.0022}, C_bk + Vec3{-0.0105, 0.0036, -0.0022}, 0.00175, 0.00175, 20, brass, brass, true, true)
			pr_pts: [25]Vec3
			pr_rad: [25]f32
			pr_col: [25]Vec4
			for pi in 0 ..= 24 {
				u := f32(pi) / 24.0
				pr_pts[pi] = C_bk + quad_bezier({-0.0105, 0, -0.0022}, {0, 0, -0.0060}, {0.0144, 0, -0.0035}, u)
				pr_rad[pi] = 0.00118 - 0.00048 * u
				pr_col[pi] = br_hi
			}
			add_clean_tube_polyline(&m, pr_pts[:], pr_rad[:], pr_col[:], 10, false, true, {0, 1, 0})
			for hy in ([2]f32{-0.00255, 0.00255}) {
				add_sculpted_torus(&m, C_bk + Vec3{-0.0105, hy, -0.0022}, {1, 0, 0}, {0, 0, 1}, 0.00178, 0.00038, 24, 8, brass)
			}
			// Conformal leather keeper loop at a = -1.99
			{
				a_kp := f32(-1.99)
				E_kp := Vec3{0, math.cos(a_kp), math.sin(a_kp)}
				H_kp := B + Vec3{s * 0.148, 0, 0} + E_kp * 0.077
				kp_pts: [48]Vec3
				kp_rad: [48]f32
				kp_col: [48]Vec4
				for ki in 0 ..< 48 {
					bk := math.TAU * f32(ki) / 48.0
					kp_pts[ki] = H_kp + Vec3{0.020 * math.cos(bk), 0, 0} + E_kp * (0.0048 * math.sin(bk))
					kp_rad[ki] = 0.0023
					kp_col[ki] = leather
				}
				add_clean_tube_polyline(&m, kp_pts[:], kp_rad[:], kp_col[:], 10, true, false, {0, -math.sin(a_kp), math.cos(a_kp)})
			}
			add_cylinder_between(&m, bp, {s * 0.145, 1.320, -0.078}, 0.011, 0.011, 10, leather, false)
		}
	}

	// 8. Pass-5 Sculpted Celadon Traveling Kettle slung cleanly beneath the bedroll (Agent 003):
	//    Catmull-Rom 16-flute celadon body, 5 thrown ribs, domed lid, forged brass bail & sockets,
	//    hollow rolled-lip spout, twin suspension ropes & 3-strand knotted silk lid lanyard with trefoil knot!
	k := Vec3{0.105, 0.905, -0.228}
	k_prof := [10][2]f32{
		{0.050, -0.068}, {0.058, -0.060}, {0.076, -0.042}, {0.088, -0.020},
		{0.089,  0.008}, {0.084,  0.036}, {0.070,  0.058}, {0.052,  0.074},
		{0.036,  0.084}, {0.036,  0.092},
	}
	{
		KT_SUB :: 6
		KT_R :: 9 * KT_SUB
		KT_A :: 96
		kg := make([][KT_A]Vec3, KT_R + 1, context.temp_allocator)
		kc := make([][KT_A]Vec4, KT_R + 1, context.temp_allocator)
		kh: [KT_R + 1]f32
		for r in 0 ..= KT_R {
			sp := min(r / KT_SUB, 8)
			lt := f32(r - sp * KT_SUB) / f32(KT_SUB)
			u_g := f32(r) / f32(KT_R)
			i0 := max(sp - 1, 0)
			i1 := sp
			i2 := sp + 1
			i3 := min(sp + 2, 9)
			rad0 := s1_catmull_rom_f32(k_prof[i0][0], k_prof[i1][0], k_prof[i2][0], k_prof[i3][0], lt)
			h0   := s1_catmull_rom_f32(k_prof[i0][1], k_prof[i1][1], k_prof[i2][1], k_prof[i3][1], lt)
			kh[r] = h0
			f_fl := math.sin(math.PI * u_g)
			for j in 0 ..< KT_A {
				a := math.TAU * f32(j) / f32(KT_A)
				rho := rad0 + 0.00125 * f_fl * f_fl * math.cos(16.0 * a + 0.22 * f_fl)
				kg[r][j] = k + Vec3{rho * math.cos(a), h0, rho * math.sin(a)}
				vc := scale_rgb(celadon, 0.93 + 0.055 * math.cos(16.0 * a) + 0.055 * u_g)
				vc.w = MAT_GLAZED
				kc[r][j] = vc
			}
		}
		kb_b := u32(len(m.verts))
		for r in 0 ..= KT_R {
			for j in 0 ..< KT_A {
				a := math.TAU * f32(j) / f32(KT_A)
				out_r := Vec3{math.cos(a), 0, math.sin(a)}
				da := kg[r][(j + 1) % KT_A] - kg[r][(j + KT_A - 1) % KT_A]
				du := kg[min(r + 1, KT_R)][j] - kg[max(r - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, du), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{kg[r][j], nv, kc[r][j], {f32(j) / f32(KT_A), f32(r) / f32(KT_R)}})
			}
		}
		for r in 0 ..< KT_R {
			r0 := kb_b + u32(r * KT_A)
			r1 := kb_b + u32((r + 1) * KT_A)
			for j in 0 ..< KT_A {
				jn := (j + 1) % KT_A
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : KT_R
			ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{k + Vec3{0, kh[ri], 0}, {0, ny, 0}, celadon, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< KT_A {
				append(&m.verts, Vertex3D{kg[ri][j], {0, ny, 0}, celadon, {0.5, 0.5}})
			}
			for j in 0 ..< KT_A {
				jn := (j + 1) % KT_A
				if end_k == 0 {
					emit_indexed_tri_out(&m, ci, rim + u32(jn), rim + u32(j), 1e-22)
				} else {
					emit_indexed_tri_out(&m, ci, rim + u32(j), rim + u32(jn), 1e-22)
				}
			}
		}
	}
	rib_yr := [5][2]f32{{-0.036, 0.080}, {-0.018, 0.088}, {0.004, 0.089}, {0.024, 0.086}, {0.044, 0.079}}
	for ry in rib_yr {
		add_sculpted_torus(&m, k + Vec3{0, ry[0], 0}, {1, 0, 0}, {0, 0, 1}, ry[1], 0.0025, 64, 8, scale_rgb(celadon, 1.06))
	}
	add_sculpted_torus(&m, k + Vec3{0, -0.062, 0}, {1, 0, 0}, {0, 0, 1}, 0.056, 0.0032, 64, 8, jade_gl)
	add_sculpted_torus(&m, k + Vec3{0,  0.085, 0}, {1, 0, 0}, {0, 0, 1}, 0.036, 0.0026, 64, 8, jade_gl)
	add_sculpted_torus(&m, k + Vec3{0,  0.091, 0}, {1, 0, 0}, {0, 0, 1}, 0.037, 0.0014, 64, 8, brass)

	// Catmull-Rom smooth domed kettle lid (24x64) + cinnabar finial knob
	klid := [4][2]f32{{0.040, 0.091}, {0.042, 0.096}, {0.028, 0.103}, {0.008, 0.107}}
	{
		KL_SUB :: 8
		KL_R :: 3 * KL_SUB
		KL_A :: 64
		lg := make([][KL_A]Vec3, KL_R + 1, context.temp_allocator)
		lh: [KL_R + 1]f32
		for r in 0 ..= KL_R {
			sp := min(r / KL_SUB, 2)
			lt := f32(r - sp * KL_SUB) / f32(KL_SUB)
			i0 := max(sp - 1, 0)
			i1 := sp
			i2 := sp + 1
			i3 := min(sp + 2, 3)
			rad0 := max(f32(0.002), s1_catmull_rom_f32(klid[i0][0], klid[i1][0], klid[i2][0], klid[i3][0], lt))
			h0   := s1_catmull_rom_f32(klid[i0][1], klid[i1][1], klid[i2][1], klid[i3][1], lt)
			lh[r] = h0
			for j in 0 ..< KL_A {
				a := math.TAU * f32(j) / f32(KL_A)
				lg[r][j] = k + Vec3{rad0 * math.cos(a), h0, rad0 * math.sin(a)}
			}
		}
		lb_l := u32(len(m.verts))
		for r in 0 ..= KL_R {
			for j in 0 ..< KL_A {
				a := math.TAU * f32(j) / f32(KL_A)
				out_r := safe_norm({math.cos(a), 0.35, math.sin(a)}, {0, 1, 0})
				da := lg[r][(j + 1) % KL_A] - lg[r][(j + KL_A - 1) % KL_A]
				du := lg[min(r + 1, KL_R)][j] - lg[max(r - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, du), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{lg[r][j], nv, celadon, {f32(j) / f32(KL_A), f32(r) / f32(KL_R)}})
			}
		}
		for r in 0 ..< KL_R {
			r0 := lb_l + u32(r * KL_A)
			r1 := lb_l + u32((r + 1) * KL_A)
			for j in 0 ..< KL_A {
				jn := (j + 1) % KL_A
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : KL_R
			ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{k + Vec3{0, lh[ri], 0}, {0, ny, 0}, celadon, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< KL_A {
				append(&m.verts, Vertex3D{lg[ri][j], {0, ny, 0}, celadon, {0.5, 0.5}})
			}
			for j in 0 ..< KL_A {
				jn := (j + 1) % KL_A
				if end_k == 0 {
					emit_indexed_tri_out(&m, ci, rim + u32(jn), rim + u32(j), 1e-22)
				} else {
					emit_indexed_tri_out(&m, ci, rim + u32(j), rim + u32(jn), 1e-22)
				}
			}
		}
	}
	add_sculpted_ellipsoid(&m, k + Vec3{0, 0.112, 0}, {0.010, 0.009, 0.010}, 0, 16, 32, cinn)
	add_sculpted_torus(&m, k + Vec3{0, 0.112, 0}, {1, 0, 0}, {0, 1, 0}, 0.009, 0.0026, 24, 8, cinn)

	// Continuous hollow rolled-lip celadon kettle spout (32+9 rings x 24 sectors + dark recessed bore)
	{
		SP_R :: 42 // 33 shaft rings (0..32) + 9 lip/bore rings (33..41)
		SP_A :: 24
		sg_sp: [SP_R][SP_A]Vec3
		sr_sp: [SP_R][SP_A]Vec3
		sc_sp: [SP_R]Vec4
		cel_lip := scale_rgb(celadon, 1.08)
		for i in 0 ..= 32 {
			u := f32(i) / 32.0
			C := k + quad_bezier({0.068, 0.0, 0.0}, {0.114, 0.010, 0.0}, {0.136, 0.060, 0.0}, u)
			T := safe_norm(lerp_vec3({0.046, 0.010, 0.0}, {0.022, 0.050, 0.0}, u), {1, 0, 0})
			U := Vec3{-T.y, T.x, 0.0}
			V := Vec3{0.0, 0.0, 1.0}
			r_sp := 0.025 - 0.013 * u
			sc_sp[i] = celadon
			for j in 0 ..< SP_A {
				a := math.TAU * f32(j) / f32(SP_A)
				E := U * math.cos(a) + V * math.sin(a)
				sg_sp[i][j] = C + E * r_sp
				sr_sp[i][j] = E
			}
		}
		F_end := k + Vec3{0.136, 0.060, 0.0}
		T_end := safe_norm({0.022, 0.050, 0.0}, {0, 1, 0})
		U_end := Vec3{-T_end.y, T_end.x, 0.0}
		V_end := Vec3{0.0, 0.0, 1.0}
		lip_h := [9][2]f32{
			{ 0.0015, 0.0125}, { 0.0030, 0.0133}, { 0.0042, 0.0131}, { 0.0050, 0.0121}, { 0.0052, 0.0106},
			{ 0.0045, 0.0095}, { 0.0030, 0.0090}, {-0.0010, 0.0088}, {-0.0070, 0.0084},
		}
		for li in 0 ..< 9 {
			ri := 33 + li
			sc_sp[ri] = (li < 5) ? cel_lip : jade_gl
			for j in 0 ..< SP_A {
				a := math.TAU * f32(j) / f32(SP_A)
				E := U_end * math.cos(a) + V_end * math.sin(a)
				sg_sp[ri][j] = F_end + T_end * lip_h[li][0] + E * lip_h[li][1]
				sr_sp[ri][j] = (li >= 5) ? -E : ((li == 4) ? T_end : E)
			}
		}
		sb_sp := u32(len(m.verts))
		for ri in 0 ..< SP_R {
			for j in 0 ..< SP_A {
				da := sg_sp[ri][(j + 1) % SP_A] - sg_sp[ri][(j + SP_A - 1) % SP_A]
				dp := sg_sp[min(ri + 1, SP_R - 1)][j] - sg_sp[max(ri - 1, 0)][j]
				nv := safe_norm(vec3_cross(da, dp), sr_sp[ri][j])
				if mesh_dot(nv, sr_sp[ri][j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{sg_sp[ri][j], nv, sc_sp[ri], {f32(j) / f32(SP_A), f32(ri) / f32(SP_R - 1)}})
			}
		}
		for ri in 0 ..< SP_R - 1 {
			r0 := sb_sp + u32(ri * SP_A)
			r1 := sb_sp + u32((ri + 1) * SP_A)
			for j in 0 ..< SP_A {
				jn := (j + 1) % SP_A
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
			}
		}
		bore_col := scale_rgb(jade_gl, 0.48)
		bc_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{F_end - T_end * 0.0070, T_end, bore_col, {0.5, 0.5}})
		brim := u32(len(m.verts))
		for j in 0 ..< SP_A {
			append(&m.verts, Vertex3D{sg_sp[SP_R - 1][j], T_end, bore_col, {0.5, 0.5}})
		}
		for j in 0 ..< SP_A {
			jn := (j + 1) % SP_A
			emit_indexed_tri_out(&m, bc_idx, brim + u32(j), brim + u32(jn), 1e-22)
		}
	}

	// Forged arched brass kettle bail + twin brass lug sockets + solid rivets (Agent 003)
	{
		BL_N :: 96
		bl_pts: [BL_N + 1]Vec3
		bl_rad: [BL_N + 1]f32
		bl_col: [BL_N + 1]Vec4
		for i in 0 ..= BL_N {
			u := f32(i) / f32(BL_N)
			t_b := math.PI * u
			s8 := math.sin(8.0 * t_b)
			bl_pts[i] = k + Vec3{0.082 * math.cos(t_b), 0.031 + 0.119 * math.sin(t_b), -0.026 - 0.010 * math.sin(t_b)}
			bl_rad[i] = 0.0035 + 0.00045 * s8 * s8
			bl_col[i] = brass
		}
		add_clean_tube_polyline(&m, bl_pts[:], bl_rad[:], bl_col[:], 12, false, true, {0, 0, -1})
		for s in ([2]f32{-1.0, 1.0}) {
			sk_c := k + Vec3{s * 0.080, 0.031, -0.026}
			add_sculpted_torus(&m, sk_c, {1, 0, 0}, {0, 1, 0}, 0.0062, 0.0018, 36, 10, brass)
			add_clean_tube_seg(&m, sk_c - Vec3{0, 0, 0.005}, sk_c + Vec3{0, 0, 0.005}, 0.0032, 0.0032, 24, brass, brass, true, true)
		}
	}

	// Twin suspension ropes + 3-strand knotted cinnabar & gold silk lid lanyard + sculpted trefoil knot!
	for s in ([2]f32{-1.0, 1.0}) {
		add_braided_rope_segment(&m, k + Vec3{s * 0.068, 0.032, -0.024}, {0.148, 1.125, -0.282}, 0.0038, 4.0, 12, hemp, hemp2)
	}
	{
		cinn_dk := scale_rgb(cinn, 0.72)
		lan_cols := [3]Vec4{cinn, pipe_c, cinn_dk}
		p0_l := Vec3{0.0, 0.112, -0.008}
		p1_l := Vec3{-0.044, 0.128, -0.049}
		p2_l := Vec3{-0.064, 0.048, -0.043}
		for st_i in 0 ..< 3 {
			LN_N :: 96
			lpts: [LN_N + 1]Vec3
			lrad: [LN_N + 1]f32
			lcol: [LN_N + 1]Vec4
			for i in 0 ..= LN_N {
				u := f32(i) / f32(LN_N)
				D := k + quad_bezier(p0_l, p1_l, p2_l, u)
				dp := (p1_l - p0_l) * (2.0 * (1.0 - u)) + (p2_l - p1_l) * (2.0 * u)
				T := safe_norm(dp, {0, -1, 0})
				U := safe_norm(vec3_cross(T, {1, 0, 0}), {0, 1, 0})
				V := vec3_cross(T, U)
				ang := math.TAU * (6.0 * u + f32(st_i) / 3.0)
				lpts[i] = D + (U * math.cos(ang) + V * math.sin(ang)) * 0.00142
				lrad[i] = 0.00119
				lcol[i] = lan_cols[st_i]
			}
			add_clean_tube_polyline(&m, lpts[:], lrad[:], lcol[:], 6, false, true, {1, 0, 0})
		}
		// Sculpted cinnabar trefoil silk knot along lid lanyard at t = 0.58
		K_tr := k + quad_bezier(p0_l, p1_l, p2_l, 0.58)
		tk_pts: [96]Vec3
		tk_rad: [96]f32
		tk_col: [96]Vec4
		for i in 0 ..< 96 {
			a := math.TAU * f32(i) / 96.0
			tk_pts[i] = K_tr + Vec3{
				math.sin(a) + 2.0 * math.sin(2.0 * a),
				math.cos(a) - 2.0 * math.cos(2.0 * a),
				-math.sin(3.0 * a),
			} * 0.00225
			tk_rad[i] = 0.00083
			tk_col[i] = cinn
		}
		add_clean_tube_polyline(&m, tk_pts[:], tk_rad[:], tk_col[:], 8, true, false, {0, 0, -1})
	}

	return m
}


// =========================================================================
// 4I. STANDING TRAVELERS, SEATED COUNTER HEROES, LEGS/BOOTS & TAX CLERK LIN CHENG
// =========================================================================
build_customer_mesh :: proc(robe_rgb: [3]f32) -> Mesh_Data {
	return build_customer_mesh_styled(robe_rgb, "guapimao")
}

// Mid-Qing women's sculpted dark-silk parted hair crown, soft temple sweeps, coiled chignon bun (jiji)
// & carved celadon-jade / gilt floral hairpin (fazan) -- replaces male Manchu queue & skullcap!
@(private="file")
add_qing_female_coiffure :: proc(m: ^Mesh_Data, p: Vec3, trim: Vec4, under_douli: bool) {
	hair_dk := Vec4{0.10, 0.08, 0.07, MAT_MATTE}
	hair_hi := Vec4{0.16, 0.13, 0.11, MAT_MATTE}
	jade    := Vec4{0.24, 0.62, 0.46, MAT_GLAZED}
	gold    := Vec4{0.82, 0.62, 0.24, MAT_GLAZED}
	ribbon  := Vec4{0.68, 0.16, 0.12, MAT_MATTE}
	_ = trim

	// Glossy parted hair crown & full nape cap (never a shaved forehead!)
	if !under_douli {
		add_sculpted_ellipsoid(m, p + Vec3{0, 0.056, -0.008}, {0.118, 0.095, 0.122}, 0.0, 14, 28, hair_dk)
	}
	add_sculpted_ellipsoid(m, p + Vec3{0, 0.018, -0.032}, {0.116, 0.102, 0.106}, 0.0, 12, 24, hair_dk)

	// Soft swept temple hair waves framing both cheeks cleanly behind the brow
	for s in ([2]f32{-1.0, 1.0}) {
		z1_strand_bundle(
			m, p, s,
			{0.016, 0.088, 0.078},
			{0.068, 0.076, 0.076},
			{0.106, 0.038, 0.046},
			{0.096, -0.022, -0.028},
			0.014, hair_hi, false,
		)
		z1_strand_bundle(
			m, p, s,
			{0.028, 0.078, 0.084},
			{0.076, 0.062, 0.068},
			{0.110, 0.018, 0.026},
			{0.086, -0.044, -0.056},
			0.011, hair_dk, false,
		)
	}

	// Coiled Qing chignon bun (jiji) -- tucked low beneath a douli brim, or worn gracefully high bare-headed
	bun_c := under_douli ? (p + Vec3{0.0, -0.028, -0.122}) : (p + Vec3{0.0, 0.066, -0.102})
	bun_r := under_douli ? Vec3{0.062, 0.048, 0.050} : Vec3{0.068, 0.054, 0.056}
	add_sculpted_ellipsoid(m, bun_c, bun_r, 0.0, 14, 28, hair_dk)
	add_sculpted_torus(m, bun_c + Vec3{0, 0, 0.012}, {1, 0, 0}, {0, 1, 0}, bun_r.x * 0.84, 0.016, 28, 10, hair_hi)
	// Crimson silk bun-tie ribbon wrapping base of chignon
	add_sculpted_torus(m, bun_c + Vec3{0, 0, 0.024}, {1, 0, 0}, {0, 1, 0}, bun_r.x * 0.68, 0.0075, 24, 8, ribbon)

	// Carved celadon-jade & gold floral hairpin (fazan) skewering the chignon cleanly
	pin_a := bun_c + Vec3{-0.092, -0.016, -0.008}
	pin_b := bun_c + Vec3{ 0.096,  0.022, -0.004}
	add_cylinder_between(m, pin_a, pin_b, 0.0038, 0.0044, 14, jade, true)
	add_sculpted_ellipsoid(m, pin_b, {0.013, 0.013, 0.010}, 0.0, 8, 16, gold)
	add_sculpted_ellipsoid(m, pin_b + Vec3{0.005, 0.004, 0.005}, {0.008, 0.008, 0.007}, 0.0, 8, 14, jade)
	if !under_douli {
		// Graceful silk ribbon headband & front jade plum ornament
		add_sculpted_torus(m, p + Vec3{0, 0.072, 0.006}, {1, 0, 0}, {0, 0, 1}, 0.114, 0.0075, 32, 8, ribbon)
		add_sculpted_ellipsoid(m, p + Vec3{0, 0.076, 0.118}, {0.014, 0.010, 0.008}, 0.0, 8, 16, gold)
		add_sculpted_ellipsoid(m, p + Vec3{0, 0.076, 0.123}, {0.009, 0.007, 0.006}, 0.0, 8, 14, jade)
	}
}

// Heroic stylized standing traveler silhouette supporting "guapimao", "douli", "scholar", "monk", and "official".
// Static arms removed (smooth shoulder caps at {+-0.21, 1.26, 0.0} meet articulated build_traveler_arm_mesh!).
build_customer_mesh_styled :: proc(robe_rgb: [3]f32, hat_style: string, female := false, clean_shaven := false) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 163840)
	reserve(&m.indices, 884736)
	robe := Vec4{robe_rgb[0], robe_rgb[1], robe_rgb[2], MAT_MATTE}
	trim := Vec4{max(robe_rgb[0] - 0.12, 0.04), max(robe_rgb[1] - 0.12, 0.04), max(robe_rgb[2] - 0.12, 0.04), MAT_MATTE}
	hair := Vec4{0.11, 0.09, 0.08, MAT_MATTE}
	if hat_style == "official" && !female {
		hair = {0.40, 0.38, 0.35, MAT_MATTE}
	}

	add_tailored_changshan(&m, robe, trim, trim, hat_style, hat_style == "official" && !female, false)

	head_y: f32 = 1.555
	lean_z: f32 = 0.0
	sh_w:   f32 = 0.132
	switch hat_style {
	case "scholar":
		head_y = 1.575
		sh_w   = 0.122
	case "monk":
		head_y = 1.555
		sh_w   = 0.138
	case "official":
		head_y = 1.568
		sh_w   = 0.146
	case "douli":
		head_y = 1.545
		lean_z = 0.012
		sh_w   = 0.142
	}

	hp := Vec3{0, head_y, lean_z}
	add_sculpted_head(&m, hp, SKIN_SUNLIT, hat_style, female, clean_shaven)

	// Slim tucked shoulder socket transition sitting flush inside build_traveler_arm_mesh continuous raglan sleeve (Agent 001)
	for s in ([2]f32{-1.0, 1.0}) {
		add_raglan_cap(&m, {s * 0.198, 1.262, 0.0}, {sh_w * 0.44, 0.046, 0.064}, s, 0.018, robe, scale_rgb(robe, 1.18))
	}

	if female {
		if hat_style == "douli" {
			add_qing_headgear(&m, hp, "douli", trim)
			add_qing_female_coiffure(&m, hp, trim, true)
		} else {
			add_qing_female_coiffure(&m, hp, trim, false)
		}
	} else {
		add_qing_headgear(&m, hp, hat_style, trim)
		if hat_style == "monk" {
			add_monk_mala(&m, hp)
		} else {
			add_braided_queue(&m, hp + Vec3{0, -0.055, -0.092}, 7, hair)
		}
	}

	return m
}

DONKEY_HEAD_STALL_LOCAL :: Vec3{-2.1726, 0.90, 0.3822} // {-2.32, 0, -0.22} + rot_y({0, 0.90, 0.62}, 0.24)
DONKEY_STALL_YAW        :: f32(0.24)

// Stitched multi-layer Qing cloth boot + upturned toe cap + crossed spiral bangtui shin bindings!
// Used for both standing legs (`local_base = {0, -0.440, 0}`, `seated = false`)
// and seated counter heroes (`local_base = {sx * 0.124, 0, 0.288}`, `seated = true`).
@(private="file")
add_qing_boot_and_bangtui :: proc(m: ^Mesh_Data, p: Vec3, seated: bool) {
	sole_dk := Vec4{0.10, 0.07, 0.05, MAT_MATTE}
	cloth_a := Vec4{0.72, 0.60, 0.42, MAT_MATTE} // compressed multi-layer Qing cloth sole!
	cloth_b := Vec4{0.58, 0.45, 0.30, MAT_MATTE}
	welt    := Vec4{0.46, 0.30, 0.16, MAT_MATTE}
	thread  := Vec4{0.82, 0.72, 0.52, MAT_MATTE}
	hide    := Vec4{0.23, 0.13, 0.08, MAT_MATTE}
	toe_dk  := Vec4{0.16, 0.09, 0.055, MAT_MATTE}
	cuff_l  := Vec4{0.31, 0.17, 0.095, MAT_MATTE}
	puttee  := Vec4{0.55, 0.46, 0.33, MAT_MATTE}
	put_lt  := Vec4{0.66, 0.56, 0.41, MAT_MATTE}
	wrap    := Vec4{0.76, 0.66, 0.49, MAT_MATTE}
	cord    := Vec4{0.34, 0.20, 0.12, MAT_MATTE}

	sx_b: f32 = seated ? 0.95 : 1.0
	sy_b: f32 = seated ? 0.90 : 1.0
	sz_b: f32 = seated ? 0.94 : 1.0

	// Helper to emit a smooth 24-sector rounded-boot-profile loft with upturned Qing toe spring!
	N_B :: 24
	emit_boot_section :: proc(
		m: ^Mesh_Data, p: Vec3, sx_b, sy_b, sz_b: f32,
		rows: [][4]f32, col: Vec4, toe_spring: bool, cap_bot, cap_top: bool,
	) {
		nr := len(rows)
		if nr < 2 || nr > 10 { return }
		g: [10][N_B]Vec3
		for r in 0 ..< nr {
			y := rows[r][0] * sy_b
			rx := rows[r][1] * sx_b
			rz := rows[r][2] * sz_b
			cz := rows[r][3] * sz_b
			for i in 0 ..< N_B {
				a := math.TAU * f32(i) / f32(N_B)
				ca, sa := math.cos(a), math.sin(a)
				lx := rx * spow(ca, 0.78) * (1.0 + 0.04 * sa)
				lz := cz + rz * spow(sa, 0.78)
				ly := y
				if toe_spring && r > 0 && lz > 0.100 * sz_b {
					k := clamp((lz - 0.100 * sz_b) / (0.085 * sz_b), f32(0.0), f32(1.0))
					ly += 0.013 * sy_b * k * k
				}
				g[r][i] = p + Vec3{lx, ly, lz}
			}
		}
		bb := u32(len(m.verts))
		for r in 0 ..< nr {
			c_r := p + Vec3{0, rows[r][0] * sy_b, rows[r][3] * sz_b}
			for i in 0 ..< N_B {
				da := g[r][(i + 1) % N_B] - g[r][(i + N_B - 1) % N_B]
				dy := g[min(r + 1, nr - 1)][i] - g[max(r - 1, 0)][i]
				out_r := safe_norm(g[r][i] - c_r, {1, 0, 0})
				n := safe_norm(vec3_cross(dy, da), out_r)
				if mesh_dot(n, out_r) < 0 {
					n = -n
				}
				append(&m.verts, Vertex3D{g[r][i], n, col, {f32(i) / f32(N_B), f32(r) / f32(nr - 1)}})
			}
		}
		for r in 0 ..< nr - 1 {
			for i in 0 ..< N_B {
				inext := (i + 1) % N_B
				a := bb + u32(r * N_B + i)
				b := bb + u32(r * N_B + inext)
				c := bb + u32((r + 1) * N_B + inext)
				d := bb + u32((r + 1) * N_B + i)
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, m.verts[a].normal) >= 0 {
					append(&m.indices, a, b, c, a, c, d)
				} else {
					append(&m.indices, a, c, b, a, d, c)
				}
			}
		}
		if cap_bot {
			cb := p + Vec3{0, rows[0][0] * sy_b, rows[0][3] * sz_b}
			for i in 0 ..< N_B {
				inext := (i + 1) % N_B
				emit_tri_flat_out(m, cb, g[0][inext], g[0][i], {0, -1, 0}, scale_rgb(col, 0.85))
			}
		}
		if cap_top {
			last := nr - 1
			ct := p + Vec3{0, rows[last][0] * sy_b, rows[last][3] * sz_b}
			for i in 0 ..< N_B {
				inext := (i + 1) % N_B
				emit_tri_flat_out(m, ct, g[last][i], g[last][inext], {0, 1, 0}, col)
			}
		}
	}

	// 1. Multi-layer stitched Qing cloth sole stack resting flush at y = p.y (y = -0.440 standing, 0.0 seated!)
	tread := [3][4]f32{{0.000, 0.074, 0.138, 0.048}, {0.006, 0.079, 0.144, 0.048}, {0.012, 0.080, 0.146, 0.048}}
	emit_boot_section(m, p, sx_b, sy_b, sz_b, tread[:], sole_dk, false, true, false)

	// Alternating layered compressed cloth sole tiers (classic stacked white/tan Qing cloth boot sole!)
	cl1 := [2][4]f32{{0.012, 0.0795, 0.1455, 0.048}, {0.019, 0.080, 0.146, 0.048}}
	cl2 := [2][4]f32{{0.019, 0.079,  0.145,  0.048}, {0.025, 0.0795, 0.1455, 0.048}}
	emit_boot_section(m, p, sx_b, sy_b, sz_b, cl1[:], cloth_a, false, false, false)
	emit_boot_section(m, p, sx_b, sy_b, sz_b, cl2[:], cloth_b, false, false, false)

	// Stitched leather welt & individual welt stitches around sole perimeter!
	welt_r := [3][4]f32{{0.025, 0.079, 0.145, 0.048}, {0.031, 0.081, 0.147, 0.048}, {0.036, 0.078, 0.143, 0.048}}
	emit_boot_section(m, p, sx_b, sy_b, sz_b, welt_r[:], welt, false, false, false)
	for si in 0 ..< 16 {
		a0 := math.TAU * f32(si) / 16.0
		a1 := a0 + 0.19
		s0 := p + Vec3{0.0815 * sx_b * spow(math.cos(a0), 0.78), 0.030 * sy_b, (0.048 + 0.1475 * spow(math.sin(a0), 0.78)) * sz_b}
		s1 := p + Vec3{0.0815 * sx_b * spow(math.cos(a1), 0.78), 0.030 * sy_b, (0.048 + 0.1475 * spow(math.sin(a1), 0.78)) * sz_b}
		add_cylinder_between(m, s0, s1, 0.0014, 0.0014, 4, thread, true)
	}

	// 2. Sculpted boot upper with upturned Qing toe spring + reinforced dark toe cap + stitched instep ridge!
	upper := [7][4]f32{
		{0.036, 0.078, 0.143, 0.048},
		{0.056, 0.074, 0.135, 0.045},
		{0.076, 0.071, 0.122, 0.037},
		{0.096, 0.067, 0.102, 0.022},
		{0.116, 0.063, 0.082, 0.008},
		{0.134, 0.062, 0.071, 0.000},
		{0.152, 0.066, 0.071, 0.000},
	}
	emit_boot_section(m, p, sx_b, sy_b, sz_b, upper[:], hide, true, false, true)

	// Upturned reinforced leather Qing toe cap & stitched center vamp seam
	add_box_rot(m, p + Vec3{0, 0.058 * sy_b, 0.162 * sz_b}, {0.102 * sx_b, 0.042 * sy_b, 0.056 * sz_b}, -0.28, 0, 0, toe_dk)
	add_box_rot(m, p + Vec3{0, 0.078 * sy_b, 0.172 * sz_b}, {0.090 * sx_b, 0.012 * sy_b, 0.026 * sz_b}, -0.28, 0, 0, welt)
	// Center instep stitch seam
	seam_a := p + Vec3{0, 0.072 * sy_b, 0.146 * sz_b}
	seam_b := p + Vec3{0, 0.128 * sy_b, 0.074 * sz_b}
	add_cylinder_between(m, seam_a, seam_b, 0.0024, 0.0024, 5, toe_dk, true)
	for k in 0 ..< 5 {
		t0 := 0.10 + f32(k) * 0.18
		add_cylinder_between(m, lerp_vec3(seam_a, seam_b, t0) + Vec3{0, 0.002, 0.002}, lerp_vec3(seam_a, seam_b, t0 + 0.09) + Vec3{0, 0.002, 0.002}, 0.0012, 0.0012, 4, thread, true)
	}
	// Rolled leather boot cuff collar with twin thread piping
	cuff_r := [3][4]f32{{0.132, 0.066, 0.075, 0.000}, {0.144, 0.070, 0.078, 0.000}, {0.155, 0.066, 0.072, 0.000}}
	emit_boot_section(m, p, sx_b, sy_b, sz_b, cuff_r[:], cuff_l, false, false, false)

	// 3. Athletic shin wrapped in crisp crossed spiral bangtui puttee bindings!
	shin_y0: f32 = seated ? 0.132 : 0.102
	shin_y1: f32 = seated ? 0.445 : 0.382
	shin_rows := [5][4]f32{
		{shin_y0,                                    0.054, 0.060,  0.000},
		{lerp_f32(shin_y0, shin_y1, 0.26),           0.059, 0.066, seated ? 0.004 : -0.004},
		{lerp_f32(shin_y0, shin_y1, 0.58),           0.073, 0.080, seated ? 0.008 : -0.010},
		{lerp_f32(shin_y0, shin_y1, 0.84),           0.075, 0.080, seated ? 0.012 : -0.006},
		{shin_y1,                                    0.071, 0.075, seated ? 0.014 :  0.000},
	}
	add_cloth_loft(m, p, shin_rows[:], 14, 0.0, 0.0, puttee, true, true, 1.0)

	// 6 tilted overlapping spiral bangtui cloth wrap bands ascending the calf
	N_BANDS :: 6
	for bi in 0 ..< N_BANDS {
		tb := (f32(bi) + 0.5) / f32(N_BANDS)
		yb := lerp_f32(shin_y0 + 0.045, shin_y1 - 0.024, tb)
		rb := lerp_f32(0.060, 0.077, smoothstep(0.0, 0.72, tb))
		zb := seated ? lerp_f32(0.002, 0.013, tb) : lerp_f32(-0.002, -0.008, math.sin(tb * math.PI))
		bc := (bi % 2 == 0) ? put_lt : puttee
		// Tilted spiral cloth band ring
		S_SEG :: 14
		lo_r, hi_r: [S_SEG]Vec3
		for j in 0 ..< S_SEG {
			a := math.TAU * f32(j) / f32(S_SEG)
			tilt := 0.0075 * math.sin(a + f32(bi) * 0.7)
			lo_r[j] = p + Vec3{rb * math.cos(a), yb - 0.015 + tilt, zb + (rb + 0.005) * math.sin(a)}
			hi_r[j] = p + Vec3{(rb + 0.003) * math.cos(a), yb + 0.016 + tilt, zb + (rb + 0.008) * math.sin(a)}
		}
		for j in 0 ..< S_SEG {
			jn := (j + 1) % S_SEG
			cm := (lo_r[j] + lo_r[jn] + hi_r[jn] + hi_r[j]) * 0.25
			emit_quad_flat_out(m, lo_r[j], lo_r[jn], hi_r[jn], hi_r[j], {cm.x - p.x, 0, cm.z - p.z - zb}, bc)
		}
	}

	// Crisp raised crisscrossed helical bangtui front/wrap bindings ascending the calf!
	for dir_s in ([2]f32{-1.0, 1.0}) {
		CR_N :: 18
		cpts: [CR_N + 1]Vec3
		crad: [CR_N + 1]f32
		for i in 0 ..= CR_N {
			u := f32(i) / f32(CR_N)
			a := math.PI * 0.5 + dir_s * 3.0 * math.PI * u
			yc := lerp_f32(shin_y0 + 0.042, shin_y1 - 0.018, u)
			rc := lerp_f32(0.062, 0.079, smoothstep(0.0, 0.72, u)) + ((dir_s > 0) ? f32(0.0028) : f32(0.0))
			zc := seated ? lerp_f32(0.002, 0.013, u) : lerp_f32(-0.002, -0.008, math.sin(u * math.PI))
			cpts[i] = p + Vec3{rc * math.cos(a), yc, zc + (rc + 0.005) * math.sin(a)}
			crad[i] = 0.0046
		}
		add_tube_path(m, cpts[:], crad[:], 4, (dir_s > 0) ? wrap : put_lt, true)
	}

	// Upper knee-tie garter cord separating trouser hem from bangtui puttees
	add_sculpted_torus(m, p + Vec3{0, shin_y1 - 0.010, seated ? 0.013 : 0.0}, {1, 0, 0}, {0, 0, 1}, 0.077, 0.0058, 16, 6, cord)
}

// Heroic stylized seated traveler resting squarely atop the stall stool (top y = 0.46, center {0, 0, 0}, facing +Z).
// Static right forearm & cup removed (attached via articulated build_seated_sip_arm_mesh at {0.20, 0.98, 0.06}!).
build_customer_seated_mesh_styled :: proc(robe_rgb: [3]f32, hat_style: string, female := false, clean_shaven := false) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 180224)
	reserve(&m.indices, 983040)
	robe    := Vec4{robe_rgb[0], robe_rgb[1], robe_rgb[2], MAT_MATTE}
	trim    := Vec4{max(robe_rgb[0] - 0.12, 0.04), max(robe_rgb[1] - 0.12, 0.04), max(robe_rgb[2] - 0.12, 0.04), MAT_MATTE}
	vest    := Vec4{max(robe.x * 0.66, 0.05), max(robe.y * 0.68, 0.06), max(robe.z * 0.72, 0.07), MAT_MATTE}
	cuff    := Vec4{0.87, 0.81, 0.67, MAT_MATTE}
	ivory   := Vec4{0.89, 0.83, 0.68, MAT_MATTE}
	hair    := Vec4{0.11, 0.09, 0.08, MAT_MATTE}
	if hat_style == "official" {
		hair = {0.40, 0.38, 0.35, MAT_MATTE}
	}
	trouser := Vec4{0.12, 0.155, 0.195, MAT_MATTE}
	leather := Vec4{0.25, 0.14, 0.085, MAT_MATTE}
	gold    := Vec4{0.80, 0.58, 0.25, MAT_GLAZED}
	jade    := Vec4{0.28, 0.62, 0.47, MAT_GLAZED}
	cord    := Vec4{0.62, 0.15, 0.10, MAT_MATTE}
	red     := Vec4{0.68, 0.15, 0.10, MAT_MATTE}

	// 1. Stitched Qing cloth boots flush at y = 0.000, spiral bangtui shin wraps & stool-flush elliptical seated thighs (Recipe 021)!
	stool_smooth :: proc(t: f32) -> f32 {
		c := clamp(t, f32(0.0), f32(1.0))
		return c * c * (3.0 - 2.0 * c)
	}
	for s in ([2]f32{-1.0, 1.0}) {
		bx := s * 0.124
		add_qing_boot_and_bangtui(&m, {bx, 0.0, 0.288}, true)

		// 32-sector x 24-interval sculpted elliptical thigh sweep clearing stool plank (y >= 0.462 over z <= 0.182)
		TH_L :: 24
		TH_S :: 32
		tg: [TH_L + 1][TH_S]Vec3
		tc: [TH_L + 1]Vec3
		for i in 0 ..= TH_L {
			t := f32(i) / f32(TH_L)
			z := 0.015 + 0.277 * t
			h := stool_smooth((z - 0.182) / 0.088)
			rx := 0.088 - 0.006 * t
			top_y := 0.636 - 0.034 * t
			bot_y := 0.462 - 0.024 * h
			yc := 0.5 * (top_y + bot_y)
			ry := 0.5 * (top_y - bot_y)
			tc[i] = {bx, yc, z}
			for j in 0 ..< TH_S {
				a := math.TAU * f32(j) / f32(TH_S)
				tg[i][j] = {bx + rx * math.cos(a), yc + ry * math.sin(a), z}
			}
		}
		tb := u32(len(m.verts))
		for i in 0 ..= TH_L {
			for j in 0 ..< TH_S {
				da := tg[i][(j + 1) % TH_S] - tg[i][(j + TH_S - 1) % TH_S]
				dt := tg[min(i + 1, TH_L)][j] - tg[max(i - 1, 0)][j]
				out_r := safe_norm(tg[i][j] - tc[i], {0, 1, 0})
				nv := safe_norm(vec3_cross(da, dt), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{tg[i][j], nv, trouser, {f32(j) / f32(TH_S), f32(i) / f32(TH_L)}})
			}
		}
		for i in 0 ..< TH_L {
			r0 := tb + u32(i * TH_S)
			r1 := tb + u32((i + 1) * TH_S)
			for j in 0 ..< TH_S {
				jn := (j + 1) % TH_S
				emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
				emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
			}
		}
		// Flat thigh end fans (-Z back, +Z knee)
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : TH_L
			cn := Vec3{0, 0, (end_k == 0) ? f32(-1) : f32(1)}
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{tc[ri], cn, trouser, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for j in 0 ..< TH_S {
				append(&m.verts, Vertex3D{tg[ri][j], cn, trouser, {0.5, 0.5}})
			}
			for j in 0 ..< TH_S {
				jn := (j + 1) % TH_S
				emit_indexed_tri_out(&m, c_idx, rim + u32(j), rim + u32(jn), 1e-18)
			}
		}
		add_sculpted_ellipsoid(&m, {bx, 0.496, 0.302}, {0.068, 0.064, 0.060}, 0, 12, 24, trouser)
	}

	// 2. Stool-flush seated pelvis (strict y >= 0.462, Agent 023) + Pass-5 multi-harmonic draped lap cloth grids (48x40, Agent 015)!
	pelvis_rows := [6][4]f32{
		{0.462, 0.178, 0.128, 0.022},
		{0.465, 0.202, 0.144, 0.024},
		{0.480, 0.214, 0.153, 0.029},
		{0.510, 0.219, 0.166, 0.037},
		{0.535, 0.216, 0.172, 0.042},
		{0.605, 0.194, 0.150, 0.036},
	}
	add_cloth_loft(&m, {0, 0, 0}, pelvis_rows[:], 40, 8.0, 0.0016, robe, true, true, 1.0)

	for s in ([2]f32{-1.0, 1.0}) {
		// Double-sided 48x40 multi-harmonic draped lap cloth grid conforming over each thigh (Agent 015)
		LU :: 48
		LV :: 40
		lo_g := make([][LU + 1]Vec3, LV + 1, context.temp_allocator)
		li_g := make([][LU + 1]Vec3, LV + 1, context.temp_allocator)
		ln_g := make([][LU + 1]Vec3, LV + 1, context.temp_allocator)
		for j in 0 ..= LV {
			v := f32(j) / f32(LV)
			z := 0.078 + 0.252 * v
			for i in 0 ..= LU {
				u := f32(i) / f32(LU)
				x := s * (0.017 + 0.178 * u + 0.006 * math.sin(math.PI * v) * u)
				d_th := (abs(x) - 0.124) / 0.088
				y := 0.638 - 0.032 * v - 0.046 * d_th * d_th - 0.019 * stool_smooth((v - 0.82) / 0.18)
				e_l := math.sin(math.PI * u) * math.sin(math.PI * v)
				e_l *= e_l
				p_l := 19.0 * u - 7.5 * v + 2.4 * u * v + 0.45 * s
				q_l := 31.0 * u + 9.0 * v - 3.0 * v * v
				y += e_l * (0.00315 * math.sin(p_l) + 0.00105 * math.sin(2.0 * p_l + 0.48) + 0.00055 * math.sin(3.0 * p_l - 0.24) + 0.00115 * math.sin(q_l))
				lo_g[j][i] = {x, y, z}
				li_g[j][i] = {x, y - 0.003, z}
			}
		}
		for j in 0 ..= LV {
			for i in 0 ..= LU {
				du := lo_g[j][min(i + 1, LU)] - lo_g[j][max(i - 1, 0)]
				dv := lo_g[min(j + 1, LV)][i] - lo_g[max(j - 1, 0)][i]
				nv := safe_norm(vec3_cross(du, dv) * (-s), {0, 1, 0})
				if nv.y < 0 { nv = -nv }
				ln_g[j][i] = nv
			}
		}
		for side_k in 0 ..< 2 {
			is_in := (side_k == 1)
			lb := u32(len(m.verts))
			for j in 0 ..= LV {
				vc_row := (j >= LV - 3) ? trim : robe
				if is_in { vc_row = scale_rgb(vc_row, 0.82) }
				for i in 0 ..= LU {
					pos := is_in ? li_g[j][i] : lo_g[j][i]
					nrm := is_in ? -ln_g[j][i] : ln_g[j][i]
					append(&m.verts, Vertex3D{pos, nrm, vc_row, {f32(i) / f32(LU), f32(j) / f32(LV)}})
				}
			}
			st := u32(LU + 1)
			for j in 0 ..< LV {
				for i in 0 ..< LU {
					a := lb + u32(j) * st + u32(i)
					b := a + 1
					c := a + st + 1
					d := a + st
					emit_indexed_tri_out(&m, a, b, c, 1e-18)
					emit_indexed_tri_out(&m, a, c, d, 1e-18)
				}
			}
		}
		// Stitch lap cloth perimeter edges
		for i in 0 ..< LU {
			emit_quad_flat_out(&m, lo_g[0][i], li_g[0][i], li_g[0][i + 1], lo_g[0][i + 1], {0, 0, -1}, robe)
			emit_quad_flat_out(&m, lo_g[LV][i], lo_g[LV][i + 1], li_g[LV][i + 1], li_g[LV][i], {0, 0, 1}, trim)
		}
		for j in 0 ..< LV {
			vc_e := (j >= LV - 3) ? trim : robe
			emit_quad_flat_out(&m, lo_g[j][0], lo_g[j + 1][0], li_g[j + 1][0], li_g[j][0], {-s, 0, 0}, vc_e)
			emit_quad_flat_out(&m, lo_g[j][LU], li_g[j][LU], li_g[j + 1][LU], lo_g[j + 1][LU], {s, 0, 0}, vc_e)
		}

		// Double-sided 24x32 outer waterfall side skirt clearing stool plank cleanly (y >= 0.463 over z <= 0.182)
		WU :: 24
		WV :: 32
		wo_g: [WV + 1][WU + 1]Vec3
		wi_g: [WV + 1][WU + 1]Vec3
		wn_g: [WV + 1][WU + 1]Vec3
		for j in 0 ..= WV {
			v := f32(j) / f32(WV)
			z := -0.045 + 0.300 * v
			h := stool_smooth((z - 0.182) / 0.065)
			for i in 0 ..= WU {
				u := f32(i) / f32(WU)
				x := s * (0.192 + 0.033 * math.sin(0.5 * math.PI * u) + 0.004 * u * math.sin(6.0 * math.PI * v))
				y := lerp_f32(0.600 - 0.020 * v, 0.463 - 0.063 * h, u) + 0.002 * u * (1.0 - u) * math.cos(6.0 * math.PI * v)
				wo_g[j][i] = {x, y, z}
				wi_g[j][i] = {x - s * 0.003, y, z}
			}
		}
		for j in 0 ..= WV {
			for i in 0 ..= WU {
				du := wo_g[j][min(i + 1, WU)] - wo_g[j][max(i - 1, 0)]
				dv := wo_g[min(j + 1, WV)][i] - wo_g[max(j - 1, 0)][i]
				nv := safe_norm(vec3_cross(du, dv) * (-s), {s, 0, 0})
				if nv.x * s < 0 { nv = -nv }
				wn_g[j][i] = nv
			}
		}
		for side_k in 0 ..< 2 {
			is_in := (side_k == 1)
			wb := u32(len(m.verts))
			for j in 0 ..= WV {
				for i in 0 ..= WU {
					vc_w := (i >= WU - 2) ? trim : vest
					if is_in { vc_w = scale_rgb(vc_w, 0.82) }
					pos := is_in ? wi_g[j][i] : wo_g[j][i]
					nrm := is_in ? -wn_g[j][i] : wn_g[j][i]
					append(&m.verts, Vertex3D{pos, nrm, vc_w, {f32(i) / f32(WU), f32(j) / f32(WV)}})
				}
			}
			st := u32(WU + 1)
			for j in 0 ..< WV {
				for i in 0 ..< WU {
					a := wb + u32(j) * st + u32(i)
					b := a + 1
					c := a + st + 1
					d := a + st
					emit_indexed_tri_out(&m, a, b, c, 1e-18)
					emit_indexed_tri_out(&m, a, c, d, 1e-18)
				}
			}
		}
		for i in 0 ..< WU {
			vc_w := (i >= WU - 2) ? trim : vest
			emit_quad_flat_out(&m, wo_g[0][i], wi_g[0][i], wi_g[0][i + 1], wo_g[0][i + 1], {0, 0, -1}, vc_w)
			emit_quad_flat_out(&m, wo_g[WV][i], wo_g[WV][i + 1], wi_g[WV][i + 1], wi_g[WV][i], {0, 0, 1}, vc_w)
		}
		for j in 0 ..< WV {
			emit_quad_flat_out(&m, wo_g[j][0], wo_g[j + 1][0], wi_g[j + 1][0], wi_g[j][0], {0, 1, 0}, vest)
			emit_quad_flat_out(&m, wo_g[j][WU], wi_g[j][WU], wi_g[j + 1][WU], wo_g[j + 1][WU], {0, -1, 0}, trim)
		}
	}
	// Smoothly draped curved pleated coat-tail fold hanging between the knees!
	add_pleated_sash_tail(&m, 0.0, 0.420, 0.310, 0.112, 0.290, 0.0, -0.06, robe, trim)

	// 3. Pass-4 close-up sculpted seated upper torso (y = 0.56..1.062): dedicated 61x96 monotone-Hermite
	//    seated chest/belly drape with organic seated rib & waist compression creases (Agent 016)!
	sx: f32 = (hat_style == "official") ? 1.07 : ((hat_style == "scholar") ? 0.96 : 1.02)
	torso_rows := [6][4]f32{
		{0.560, 0.186, 0.136, 0.032},
		{0.655, 0.174, 0.128, 0.036},
		{0.780, 0.204, 0.148, 0.044},
		{0.935, 0.244, 0.154, 0.048},
		{1.020, 0.188, 0.122, 0.046},
		{1.062, 0.104, 0.094, 0.046},
	}
	drape: [21][4]f32
	for i in 0 ..= 20 {
		j := min(i / 4, 4)
		t := f32(i - 4 * j) / 4.0
		for k in 0 ..< 4 {
			drape[i][k] = lerp_f32(torso_rows[j][k], torso_rows[j + 1][k], t)
		}
		drape[i][2] += 0.0024 * math.sin(math.PI * t) * math.sin(math.PI * f32(i) / 20.0)
	}
	tr_y  := [6]f32{0.560, 0.655, 0.780, 0.935, 1.020, 1.062}
	tr_rx := [6]f32{0.186, 0.174, 0.204, 0.244, 0.188, 0.104}
	tr_rz := [6]f32{0.136, 0.128, 0.148, 0.154, 0.122, 0.094}
	tr_cz := [6]f32{0.032, 0.036, 0.044, 0.048, 0.046, 0.046}
	d_rx, d_rz, d_cz: [6]f32
	z1_monotone_slopes(tr_y[:], tr_rx[:], d_rx[:], false)
	z1_monotone_slopes(tr_y[:], tr_rz[:], d_rz[:], false)
	z1_monotone_slopes(tr_y[:], tr_cz[:], d_cz[:], false)

	eval_seated_front_z :: proc(tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz: [6]f32, sx, x, y: f32) -> f32 {
		yc := clamp(y, tr_y[0], tr_y[5])
		seg := 0
		for k in 0 ..< 5 {
			if yc >= tr_y[k] && yc <= tr_y[k + 1] { seg = k; break }
		}
		h_s := max(tr_y[seg + 1] - tr_y[seg], f32(1e-5))
		u := (yc - tr_y[seg]) / h_s
		rx := z1_hermite_seg(tr_rx[seg], tr_rx[seg + 1], d_rx[seg], d_rx[seg + 1], h_s, u)
		rz := z1_hermite_seg(tr_rz[seg], tr_rz[seg + 1], d_rz[seg], d_rz[seg + 1], h_s, u)
		cz := z1_hermite_seg(tr_cz[seg], tr_cz[seg + 1], d_cz[seg], d_cz[seg + 1], h_s, u)
		sa := clamp(x / max(sx * rx, f32(0.02)), f32(-0.96), f32(0.96))
		ca := math.sqrt(max(f32(0.0), 1.0 - sa * sa))
		a := math.atan2(sa, ca)
		g_s :: proc(q: f32) -> f32 { return math.exp(-q * q) }
		F := ca * ca * ca * ca
		es := math.sin(math.PI * (yc - 0.560) / 0.502)
		E := es * es
		B := 0.010 * g_s((yc - 0.754) / 0.073) + 0.005 * g_s((yc - 0.902) / 0.068)
		hf := yc + 0.034 * sa * sa - 0.009 * sa
		D := 0.0048 * g_s((hf - 0.730) / 0.014) - 0.0026 * g_s((hf - 0.751) / 0.011) + 0.0035 * g_s((hf - 0.784) / 0.018)
		D += 0.0032 * g_s((hf - 0.820) / 0.021) - 0.0018 * g_s((hf - 0.844) / 0.014)
		W := 0.0022 * E * math.sin(10.0 * a + 7.0 * yc)
		p_f := 67.0 * (yc - 0.790) + 8.4 * sa + 1.7 * sa * sa + 0.55 * math.sin(5.0 * sa)
		q_f := 91.0 * (yc - 0.865) - 10.5 * sa + 2.2 * sa * sa
		dz := F * E * (0.00265 * g_s((yc - 0.854) / 0.116) * (math.sin(p_f) + 0.31 * math.sin(2.0 * p_f + 0.62) + 0.11 * math.sin(3.0 * p_f - 0.31)) + 0.00125 * g_s((yc - 0.923) / 0.069) * math.sin(q_f))
		b_f := 23.0 * sa + 1.8 * math.sin(4.0 * sa) + 16.0 * (yc - 0.692)
		dz += F * g_s((yc - 0.709) / 0.023) * smoothstep(0.692, 0.703, yc) * (0.0024 * math.sin(b_f) - 0.00085 * math.cos(2.0 * b_f))
		return cz + (rz + W) * ca + F * E * (B + D) + dz
	}

	{
		ST_R :: 120
		ST_K :: 144
		sg := make([][ST_K]Vec3, ST_R + 1, context.temp_allocator)
		sy_arr: [ST_R + 1]f32
		scz_arr: [ST_R + 1]f32
		g_s :: proc(q: f32) -> f32 { return math.exp(-q * q) }
		for i in 0 ..= ST_R {
			j := min(i / 24, 4)
			t := f32(i - 24 * j) / 24.0
			h_s := tr_y[j + 1] - tr_y[j]
			y := lerp_f32(tr_y[j], tr_y[j + 1], t)
			rx := z1_hermite_seg(tr_rx[j], tr_rx[j + 1], d_rx[j], d_rx[j + 1], h_s, t)
			rz := z1_hermite_seg(tr_rz[j], tr_rz[j + 1], d_rz[j], d_rz[j + 1], h_s, t)
			cz := z1_hermite_seg(tr_cz[j], tr_cz[j + 1], d_cz[j], d_cz[j + 1], h_s, t)
			sy_arr[i] = y
			scz_arr[i] = cz
			es := math.sin(math.PI * (y - 0.560) / 0.502)
			E := es * es
			B := 0.010 * g_s((y - 0.754) / 0.073) + 0.005 * g_s((y - 0.902) / 0.068)
			for k in 0 ..< ST_K {
				a := math.TAU * f32(k) / f32(ST_K)
				sa, ca := math.sin(a), math.cos(a)
				fc := max(ca, f32(0.0))
				F := fc * fc * fc * fc
				hf := y + 0.034 * sa * sa - 0.009 * sa
				D := 0.0048 * g_s((hf - 0.730) / 0.014) - 0.0026 * g_s((hf - 0.751) / 0.011) + 0.0035 * g_s((hf - 0.784) / 0.018)
				D += 0.0032 * g_s((hf - 0.820) / 0.021) - 0.0018 * g_s((hf - 0.844) / 0.014)
				W := 0.0022 * E * math.sin(10.0 * a + 7.0 * y)
				p_f := 67.0 * (y - 0.790) + 8.4 * sa + 1.7 * sa * sa + 0.55 * math.sin(5.0 * sa)
				q_f := 91.0 * (y - 0.865) - 10.5 * sa + 2.2 * sa * sa
				dz := F * E * (0.00265 * g_s((y - 0.854) / 0.116) * (math.sin(p_f) + 0.31 * math.sin(2.0 * p_f + 0.62) + 0.11 * math.sin(3.0 * p_f - 0.31)) + 0.00125 * g_s((y - 0.923) / 0.069) * math.sin(q_f))
				b_f := 23.0 * sa + 1.8 * math.sin(4.0 * sa) + 16.0 * (y - 0.692)
				dz += F * g_s((y - 0.709) / 0.023) * smoothstep(0.692, 0.703, y) * (0.0024 * math.sin(b_f) - 0.00085 * math.cos(2.0 * b_f))
				sg[i][k] = {sx * rx * sa, y, cz + (rz + W) * ca + F * E * (B + D) + dz}
			}
		}
		sb := u32(len(m.verts))
		for i in 0 ..= ST_R {
			ti := f32(i) / f32(ST_R)
			k_row := lerp_f32(0.91, 1.07, smoothstep(0.15, 0.85, ti))
			for k in 0 ..< ST_K {
				a := math.TAU * f32(k) / f32(ST_K)
				out_r := Vec3{math.sin(a), 0, math.cos(a)}
				da := sg[i][(k + 1) % ST_K] - sg[i][(k + ST_K - 1) % ST_K]
				dy := sg[min(i + 1, ST_R)][k] - sg[max(i - 1, 0)][k]
				nv := safe_norm(vec3_cross(da, dy), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				vc := scale_rgb(robe, k_row * (0.96 + 0.05 * abs(nv.x) + 0.03 * max(nv.z, f32(0.0))))
				vc = char_ao(vc, 0.0, 0.32 * nv.y + 0.18 * nv.z)
				vc.w = robe.w
				append(&m.verts, Vertex3D{sg[i][k], nv, vc, {f32(k) / f32(ST_K), ti}})
			}
		}
		for i in 0 ..< ST_R {
			r0 := sb + u32(i * ST_K)
			r1 := sb + u32((i + 1) * ST_K)
			for k in 0 ..< ST_K {
				kn := (k + 1) % ST_K
				emit_indexed_tri_out(&m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn), 1e-18)
				emit_indexed_tri_out(&m, r0 + u32(k), r1 + u32(kn), r1 + u32(k), 1e-18)
			}
		}
		for end_k in 0 ..< 2 {
			ri := (end_k == 0) ? 0 : ST_R
			ny := (end_k == 0) ? f32(-1.0) : f32(1.0)
			cc := scale_rgb(robe, (end_k == 0) ? 0.86 : 1.04)
			ci := u32(len(m.verts))
			append(&m.verts, Vertex3D{{0, sy_arr[ri], scz_arr[ri]}, {0, ny, 0}, cc, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for k in 0 ..< ST_K {
				append(&m.verts, Vertex3D{sg[ri][k], {0, ny, 0}, cc, {0.5, 0.5}})
			}
			for k in 0 ..< ST_K {
				kn := (k + 1) % ST_K
				if end_k == 0 {
					emit_indexed_tri_out(&m, ci, rim + u32(kn), rim + u32(k), 1e-18)
				} else {
					emit_indexed_tri_out(&m, ci, rim + u32(k), rim + u32(kn), 1e-18)
				}
			}
		}
	}

	// Heavy weathered waist belt + chamfered brass buckle + Pass-4 double-loop silk sash knot + open-throat Mandarin collar!
	belt_rows := [3][4]f32{
		{0.618, 0.196, 0.146, 0.036},
		{0.660, 0.200, 0.150, 0.038},
		{0.692, 0.194, 0.145, 0.038},
	}
	add_cloth_loft(&m, {0, 0, 0}, belt_rows[:], 32, 0.0, 0.0, (hat_style == "monk") ? trim : leather, true, true, sx)
	if hat_style != "monk" {
		add_chamfered_buckle(&m, {0.0, 0.656, 0.196}, 0.045, 0.030, 0.011, 1.0, gold)
	}
	// Sculpted double-loop silk sash knot at right waist (Agent 016)
	{
		K_sn := Vec3{0.081 * sx, 0.655, 0.177}
		loop_c := (hat_style == "monk") ? robe : vest
		for d_s in ([2]f32{-1.0, 1.0}) {
			LP_N :: 40
			LP_S :: 12
			lg: [LP_N][LP_S]Vec3
			lr: [LP_N][LP_S]Vec3
			lctr: [LP_N]Vec3
			for i in 0 ..< LP_N {
				a := math.TAU * f32(i) / f32(LP_N)
				lctr[i] = K_sn + Vec3{d_s * (0.012 + 0.014 * math.cos(a)), 0.013 * math.sin(a), 0.003 * math.cos(2.0 * a)}
			}
			for i in 0 ..< LP_N {
				T := safe_norm(lctr[(i + 1) % LP_N] - lctr[(i + LP_N - 1) % LP_N], {1, 0, 0})
				U := safe_norm(vec3_cross({0, 0, 1}, T), {0, 1, 0})
				V := vec3_cross(T, U)
				for j in 0 ..< LP_S {
					b := math.TAU * f32(j) / f32(LP_S)
					off := U * (0.0058 * math.cos(b)) + V * (0.0034 * math.sin(b))
					lg[i][j] = lctr[i] + off
					lr[i][j] = safe_norm(off, {0, 0, 1})
				}
			}
			lb := u32(len(m.verts))
			for i in 0 ..< LP_N {
				for j in 0 ..< LP_S {
					da := lg[(i + 1) % LP_N][j] - lg[(i + LP_N - 1) % LP_N][j]
					db := lg[i][(j + 1) % LP_S] - lg[i][(j + LP_S - 1) % LP_S]
					nv := safe_norm(vec3_cross(da, db), lr[i][j])
					if mesh_dot(nv, lr[i][j]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{lg[i][j], nv, loop_c, {f32(i) / f32(LP_N), f32(j) / f32(LP_S)}})
				}
			}
			for i in 0 ..< LP_N {
				inext := (i + 1) % LP_N
				r0 := lb + u32(i * LP_S)
				r1 := lb + u32(inext * LP_S)
				for j in 0 ..< LP_S {
					jn := (j + 1) % LP_S
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-22)
				}
			}
		}
		add_sculpted_ellipsoid(&m, K_sn + Vec3{0, 0, 0.005}, {0.009, 0.016, 0.007}, 0, 12, 24, trim)
	}
	s1_add_seated_mandarin_collar(&m, {0.0, 1.024, 0.046}, trim, ivory, (hat_style == "official") ? gold : scale_rgb(trim, 1.3), gold, 0.96)

	// Pass-4 close-up layered inner+outer curved dajin lapel ribbons, piping & 3 chest frogs (Agent 016)!
	if hat_style != "monk" && hat_style != "official" {
		// Emit curved lapel ribbon conforming cleanly onto seated torso Z(x,y)
		emit_seated_lapel :: proc(
			m: ^Mesh_Data,
			tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz: [6]f32,
			sx: f32,
			ctrl: [4]Vec2,
			hw0, hw1, base_z: f32,
			body_c, edge_c: Vec4,
			is_outer: bool,
		) {
			NU :: 48
			NV :: 12
			rg := make([][NV + 1]Vec3, NU + 1, context.temp_allocator)
			for i in 0 ..= NU {
				u := f32(i) / f32(NU)
				s1 := 1.0 - u
				C := ctrl[0] * (s1 * s1 * s1) + ctrl[1] * (3.0 * s1 * s1 * u) + ctrl[2] * (3.0 * s1 * u * u) + ctrl[3] * (u * u * u)
				dp := (ctrl[1] - ctrl[0]) * (3.0 * s1 * s1) + (ctrl[2] - ctrl[1]) * (6.0 * s1 * u) + (ctrl[3] - ctrl[2]) * (3.0 * u * u)
				dl := math.sqrt(max(dp.x * dp.x + dp.y * dp.y, f32(1e-10)))
				N2 := Vec2{-dp.y / dl, dp.x / dl}
				hw := lerp_f32(hw0, hw1, u)
				for j in 0 ..= NV {
					v := 2.0 * f32(j) / f32(NV) - 1.0
					Q := C + N2 * (v * hw)
					R_v := 1.0 - v * v
					z := eval_seated_front_z(tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz, sx, Q.x, Q.y) + base_z + 0.0042 * R_v + 0.0012 * math.cos(math.PI * v)
					rg[i][j] = {Q.x, Q.y, z}
				}
			}
			rb := u32(len(m.verts))
			for i in 0 ..= NU {
				for j in 0 ..= NV {
					v := 2.0 * f32(j) / f32(NV) - 1.0
					du := rg[min(i + 1, NU)][j] - rg[max(i - 1, 0)][j]
					dv := rg[i][min(j + 1, NV)] - rg[i][max(j - 1, 0)]
					nv := safe_norm(vec3_cross(du, dv), {0, 0, 1})
					if nv.z < 0 { nv = -nv }
					vc := (is_outer && abs(v) >= 0.82) ? edge_c : body_c
					append(&m.verts, Vertex3D{rg[i][j], nv, vc, {f32(j) / f32(NV), f32(i) / f32(NU)}})
				}
			}
			st := u32(NV + 1)
			for i in 0 ..< NU {
				for j in 0 ..< NV {
					a := rb + u32(i) * st + u32(j)
					b := a + 1
					c := a + st + 1
					d := a + st
					emit_indexed_tri_out(m, a, b, c, 1e-20)
					emit_indexed_tri_out(m, a, c, d, 1e-20)
				}
			}
		}

		in_ctrl := [4]Vec2{{0.057 * sx, 1.034}, {0.024 * sx, 0.995}, {-0.066 * sx, 0.945}, {-0.084 * sx, 0.852}}
		out_ctrl := [4]Vec2{{-0.047 * sx, 1.033}, {0.012 * sx, 0.985}, {0.126 * sx, 0.938}, {0.130 * sx, 0.850}}
		emit_seated_lapel(&m, tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz, sx, in_ctrl, 0.019, 0.025, 0.0035, ivory, ivory, false)
		emit_seated_lapel(&m, tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz, sx, out_ctrl, 0.023, 0.028, 0.0120, vest, trim, true)

		// Matching piping & 3 chest frogs evaluated cleanly over seated torso Z(x,y)
		c0 := Vec2{-0.036 * sx, 1.022}
		c1 := Vec2{ 0.028 * sx, 0.975}
		c2 := Vec2{ 0.122 * sx, 0.920}
		c3 := Vec2{ 0.130 * sx, 0.850}
		SN :: 36
		spts: [SN + 1]Vec3
		srad: [SN + 1]f32
		for i in 0 ..= SN {
			u := f32(i) / f32(SN)
			sp: Vec2
			if u <= 0.65 {
				t := u / 0.65
				s1 := 1.0 - t
				sp = c0 * (s1 * s1 * s1) + c1 * (3.0 * s1 * s1 * t) + c2 * (3.0 * s1 * t * t) + c3 * (t * t * t)
			} else {
				t := (u - 0.65) / 0.35
				sp = {c3.x, lerp_f32(c3.y, 0.705, t)}
			}
			zf := eval_seated_front_z(tr_y, tr_rx, tr_rz, tr_cz, d_rx, d_rz, d_cz, sx, sp.x, sp.y)
			spts[i] = {sp.x, sp.y, zf + 0.0165}
			srad[i] = 0.0028
		}
		pip_c := (hat_style == "scholar") ? ivory : trim
		add_tube_path(&m, spts[:], srad[:], 12, pip_c, true)
		for fi in 0 ..< 3 {
			idx := 9 + fi * 12
			fp := spts[min(idx, SN)] + Vec3{0, 0, 0.0025}
			add_cylinder_between(&m, fp - Vec3{0.018, 0, -0.002}, fp + Vec3{0.018, 0, -0.002}, 0.0028, 0.0028, 8, gold, true)
			add_sculpted_ellipsoid(&m, fp + Vec3{0, 0, 0.004}, {0.0068, 0.0056, 0.005}, 0, 5, 10, (hat_style == "scholar") ? jade : gold)
		}
	}

	// 4. Class-distinct seated upper-body layers (recognizable right across the 1st-person tea counter!)
	switch hat_style {
	case "official":
		edge := Vec4{0.065, 0.095, 0.155, MAT_MATTE}
		m_rows := [3][4]f32{
			{0.895, 0.278, 0.168, 0.048},
			{0.975, 0.264, 0.162, 0.046},
			{1.045, 0.122, 0.106, 0.046},
		}
		add_cloth_loft(&m, {0, 0, 0}, m_rows[:], 28, 6.0, 0.0020, edge, true, true, sx)
		add_buzi_rank_square(&m, {0.0, 0.835, 0.204}, 0.096, 0.092, gold, edge, ivory, red, jade)
	case "douli":
		// Redundant protruding shoulder domes removed (Agent 001): seated continuous raglan sleeves provide clean natural shoulder slope!
	case "scholar":
		// Pass-4 draped layered jiaoling cross-lapels, cream zhongyi silk under-collar, cloud hem & 160x40 carved celadon yupei (Agent 012)!
		z1_add_scholar_jiaoling_and_hem(&m, drape[:], sx, robe, vest, trim, true)
		add_cylinder_between(&m, {0.165, 0.650, 0.178}, {0.185, 0.562, 0.198}, 0.0045, 0.0045, 6, cord, false)
		z1_add_carved_yupei(&m, {0.185, 0.546, 0.200}, 0.021, 0.007)
	case "guapimao":
		pad := Vec4{min(robe.x + 0.09, 0.90), min(robe.y + 0.09, 0.90), min(robe.z + 0.09, 0.90), MAT_MATTE}
		for i in 0 ..< 2 {
			y0 := 0.725 + f32(i) * 0.092
			q_rows := [3][4]f32{
				{y0,         0.214 + f32(i) * 0.016, 0.156 + f32(i) * 0.006, 0.044},
				{y0 + 0.042, 0.228 + f32(i) * 0.016, 0.164 + f32(i) * 0.006, 0.046},
				{y0 + 0.078, 0.216 + f32(i) * 0.016, 0.158 + f32(i) * 0.006, 0.046},
			}
			band_c := (i == 0) ? pad : vest
			add_cloth_loft(&m, {0, 0, 0}, q_rows[:], 28, 10.0, 0.0020, band_c, true, true, 1.0)
			s1_add_merchant_quilt_overlay(&m, q_rows[:], 10.0, 0.0020, 1.0, band_c, gold)
			add_quilted_brocade_trim(&m, q_rows[:], 28, 10.0, 0.0020, 1.0, 0.43, 1.00, 1.57)
		}
	}

	// 5. High-density 32x24 portrait face with clearly open soulful eyes right across the tea counter at {0, 1.215, 0.052}
	hp := Vec3{0.0, 1.215, 0.052}
	add_sculpted_head(&m, hp, SKIN_SUNLIT, hat_style, female, clean_shaven)

	// 6. Sculpted left resting arm (-X) with Pass-5 SEAMLESS CONTINUOUS RAGLAN SLEEVE + harmonic elbow folds (Agent 015)
	//    + articulated scroll-holding fingers for seated Xu Wenyuan / 5-finger knee-resting hand & carved jade thumb ring!
	add_organic_sleeve(
		&m,
		{-0.200, 0.980, 0.055},
		{-0.245, 0.780, 0.135},
		{-0.155, 0.655, 0.245},
		0.090, 0.074, 0.048,
		robe, cuff, SKIN_HAND,
		false, true, hat_style == "scholar",
		-1.0, 0.065, trim,
		true,
	)
	if hat_style == "scholar" {
		// Pass-5 Seated Xu Wenyuan: articulated 36x14 scroll-holding fingers & 40x16 thumb cradling a rolled ivory poem-scroll across left lap!
		sa_sc := Vec3{-0.214, 0.606, 0.305}
		sb_sc := Vec3{-0.068, 0.602, 0.302}
		sd_sc := safe_norm(sb_sc - sa_sc, {1, 0, 0})
		u_sc  := safe_norm(vec3_cross(sd_sc, {0, 1, 0}), {0, 0, 1})
		v_sc  := vec3_cross(sd_sc, u_sc)
		if v_sc.y < 0 { v_sc = -v_sc; u_sc = -u_sc }
		reed_sc := Vec4{0.66, 0.46, 0.22, MAT_BAMBOO}
		r_sc :: f32(0.0155)
		add_cylinder_between(&m, sa_sc, sb_sc, r_sc, r_sc, 48, ivory, true)
		add_cylinder_between(&m, sa_sc - sd_sc * 0.015, sb_sc + sd_sc * 0.015, 0.0055, 0.0055, 20, reed_sc, true)
		for v_end in ([2]Vec3{sa_sc, sb_sc}) {
			for r_rg in ([3]f32{0.0085, 0.0115, 0.0140}) {
				add_sculpted_torus(&m, v_end, u_sc, v_sc, r_rg, 0.0008, 32, 6, scale_rgb(ivory, 0.88))
			}
		}
		add_sculpted_ellipsoid(&m, sa_sc - sd_sc * 0.015, {0.0065, 0.0065, 0.0065}, 0, 8, 16, gold)
		add_sculpted_ellipsoid(&m, sb_sc + sd_sc * 0.015, {0.0065, 0.0065, 0.0065}, 0, 8, 16, gold)
		add_cylinder_between(&m, lerp_vec3(sa_sc, sb_sc, 0.18), lerp_vec3(sa_sc, sb_sc, 0.24), r_sc + 0.0014, r_sc + 0.0014, 36, cord, false)
		// Tapered wrist-to-palm bridge & palm cradling the upper-rear face of the poem-scroll
		palm_sc := lerp_vec3(sa_sc, sb_sc, 0.48) - u_sc * 0.020 + v_sc * 0.026
		w_pts: [25]Vec3
		w_rad: [25]f32
		for i in 0 ..= 24 {
			t := f32(i) / 24.0
			w_pts[i] = lerp_vec3({-0.155, 0.655, 0.245}, palm_sc, t)
			w_rad[i] = lerp_f32(0.020, 0.016, t)
		}
		add_tube_path(&m, w_pts[:], w_rad[:], 16, SKIN_HAND, true)
		add_sculpted_ellipsoid(&m, palm_sc, {0.032, 0.016, 0.028}, 0.12, 16, 32, SKIN_HAND)
		// 4 articulated 36x14 fingers curling cleanly over the rolled scroll + sculpted nail beds
		f_rads := [4]f32{0.0064, 0.0066, 0.0062, 0.0054}
		nail_sc := Vec4{0.914, 0.712, 0.585, MAT_MATTE}
		for fi in 0 ..< 4 {
			t_b := 0.36 + 0.11 * f32(fi)
			B_f := lerp_vec3(sa_sc, sb_sc, t_b)
			q_f := f_rads[fi]
			f_pts: [37]Vec3
			f_rad: [37]f32
			for k in 0 ..= 36 {
				u_k := f32(k) / 36.0
				a_k := -0.95 + u_k * (2.35 - 0.10 * f32(fi))
				R_k := v_sc * math.cos(a_k) + u_sc * math.sin(a_k)
				rk  := q_f * (1.0 - 0.22 * u_k + 0.042 * math.cos(4.0 * math.PI * u_k))
				f_pts[k] = B_f + R_k * (r_sc + rk + 0.0005) + sd_sc * (0.0016 * math.sin(math.PI * u_k))
				f_rad[k] = rk
			}
			add_tube_path(&m, f_pts[:], f_rad[:], 14, SKIN_HAND, true)
			add_sculpted_ellipsoid(&m, f_pts[36], {0.77 * q_f, 0.77 * q_f, 0.77 * q_f}, 0, 8, 14, SKIN_HAND)
			a_nl := -0.95 + 0.86 * (2.35 - 0.10 * f32(fi))
			R_nl := v_sc * math.cos(a_nl) + u_sc * math.sin(a_nl)
			add_sculpted_ellipsoid(&m, f_pts[31] + R_nl * (f_rad[31] * 0.78), {0.0028, 0.0024, 0.0036}, 0, 6, 12, nail_sc)
		}
		// Opposing 40x16 articulated scholar thumb steadying inner-top scroll edge
		th_pts: [41]Vec3
		th_rad: [41]f32
		for k in 0 ..= 40 {
			u_k := f32(k) / 40.0
			B_t := lerp_vec3(sa_sc, sb_sc, 0.74 - 0.14 * u_k)
			a_k := -1.10 + 1.05 * u_k
			R_k := v_sc * math.cos(a_k) + u_sc * math.sin(a_k)
			rk  := 0.0076 * (1.0 - 0.20 * u_k + 0.036 * math.cos(3.0 * math.PI * u_k))
			th_pts[k] = B_t + R_k * (r_sc + rk + 0.0006)
			th_rad[k] = rk
		}
		add_tube_path(&m, th_pts[:], th_rad[:], 16, SKIN_HAND, true)
		add_sculpted_ellipsoid(&m, th_pts[40], {0.0058, 0.0058, 0.0058}, 0, 8, 14, SKIN_HAND)
	} else {
		// Smooth sculpted 5-finger left resting hand draping naturally over left knee!
		add_cylinder_between(&m, {-0.155, 0.655, 0.245}, {-0.143, 0.629, 0.276}, 0.022, 0.020, 12, SKIN_HAND, true)
		add_sculpted_ellipsoid(&m, {-0.143, 0.629, 0.276}, {0.035, 0.019, 0.035}, 0.15, 10, 20, SKIN_HAND)
		emit_seated_digit :: proc(m: ^Mesh_Data, a, b, c, d: Vec3, q: f32) {
			p: [15]Vec3
			r: [15]f32
			for i in 0 ..= 14 {
				t := f32(i) / 14.0
				p[i] = cubic_bezier(a, b, c, d, t)
				r[i] = q * (1.0 - 0.24 * t + 0.036 * math.sin(4.0 * math.PI * t))
			}
			add_tube_path(m, p[:], r[:], 10, SKIN_HAND, true)
			add_sculpted_ellipsoid(m, d, {0.76 * q, 0.76 * q, 0.76 * q}, 0, 5, 10, SKIN_HAND)
		}
		for i in 0 ..< 4 {
			fx := -0.164 + 0.013 * f32(i)
			emit_seated_digit(&m, {fx, 0.630, 0.291}, {fx, 0.628, 0.315}, {fx, 0.610, 0.334}, {fx, 0.592, 0.338 - 0.004 * abs(f32(i) - 1.5)}, 0.0062)
		}
		th_a := Vec3{-0.120, 0.632, 0.269}
		th_b := Vec3{-0.102, 0.626, 0.275}
		th_c := Vec3{-0.097, 0.618, 0.292}
		th_d := Vec3{-0.101, 0.613, 0.303}
		emit_seated_digit(&m, th_a, th_b, th_c, th_d, 0.0078)
		if hat_style == "guapimao" {
			// Pass-5 64x20 spiral-carved celadon jade merchant thumb ring aligned seamlessly onto left thumb (Agent 013)!
			q_r := cubic_bezier(th_a, th_b, th_c, th_d, 0.43)
			T_r := safe_norm(cubic_bezier(th_a, th_b, th_c, th_d, 0.47) - cubic_bezier(th_a, th_b, th_c, th_d, 0.39), {1, 0, 0})
			U_r := safe_norm(vec3_cross(T_r, {0, 1, 0}), {0, 0, 1})
			V_r := vec3_cross(T_r, U_r)
			JA_T :: 64
			JB_T :: 20
			jg_r := make([][JB_T]Vec3, JA_T, context.temp_allocator)
			jr_r := make([][JB_T]Vec3, JA_T, context.temp_allocator)
			jc_r := make([][JB_T]Vec4, JA_T, context.temp_allocator)
			jade_ring := Vec4{0.175, 0.505, 0.365, MAT_GLAZED}
			for ia in 0 ..< JA_T {
				a_j := math.TAU * f32(ia) / f32(JA_T)
				W_j := U_r * math.cos(a_j) + V_r * math.sin(a_j)
				for jb in 0 ..< JB_T {
					b_j := math.TAU * f32(jb) / f32(JB_T)
					r_j := 0.00165 - 0.00019 * (0.5 + 0.5 * math.cos(8.0 * a_j + 2.0 * b_j))
					jg_r[ia][jb] = q_r + W_j * (0.0079 + r_j * math.cos(b_j)) + T_r * (r_j * math.sin(b_j))
					jr_r[ia][jb] = safe_norm(W_j * math.cos(b_j) + T_r * math.sin(b_j), W_j)
					vc_j := scale_rgb(jade_ring, 0.88 + 0.12 * math.cos(8.0 * a_j + 2.0 * b_j))
					vc_j.w = MAT_GLAZED
					jc_r[ia][jb] = vc_j
				}
			}
			jbase := u32(len(m.verts))
			for ia in 0 ..< JA_T {
				for jb in 0 ..< JB_T {
					da := jg_r[(ia + 1) % JA_T][jb] - jg_r[(ia + JA_T - 1) % JA_T][jb]
					db := jg_r[ia][(jb + 1) % JB_T] - jg_r[ia][(jb + JB_T - 1) % JB_T]
					nv := safe_norm(vec3_cross(da, db), jr_r[ia][jb])
					if mesh_dot(nv, jr_r[ia][jb]) < 0 { nv = -nv }
					append(&m.verts, Vertex3D{jg_r[ia][jb], nv, jc_r[ia][jb], {f32(ia) / f32(JA_T), f32(jb) / f32(JB_T)}})
				}
			}
			for ia in 0 ..< JA_T {
				inext := (ia + 1) % JA_T
				r0 := jbase + u32(ia * JB_T)
				r1 := jbase + u32(inext * JB_T)
				for jb in 0 ..< JB_T {
					jbn := (jb + 1) % JB_T
					emit_indexed_tri_out(&m, r0 + u32(jb), r0 + u32(jbn), r1 + u32(jbn), 1e-22)
					emit_indexed_tri_out(&m, r0 + u32(jb), r1 + u32(jbn), r1 + u32(jb), 1e-22)
				}
			}
		}
	}

	// Slim tucked right clavicular socket seal sitting flush inside build_seated_sip_arm_mesh continuous raglan sleeve!
	add_raglan_cap(&m, {0.184, 0.980, 0.056}, {0.056, 0.044, 0.064}, 1.0, 0.016, robe, trim)

	if female {
		if hat_style == "douli" {
			add_qing_headgear(&m, hp, "douli", trim)
			add_qing_female_coiffure(&m, hp, trim, true)
		} else {
			add_qing_female_coiffure(&m, hp, trim, false)
		}
	} else {
		add_qing_headgear(&m, hp, hat_style, trim)
		if hat_style == "monk" {
			add_monk_mala(&m, hp)
		} else {
			add_braided_queue(&m, hp + Vec3{0, -0.052, -0.095}, 6, hair)
		}
	}

	return m
}

// Continuous smooth-indexed standing traveler leg pivoted at EXACT {0, 0, 0} (= character local y = 0.44):
// Pass-4: 6-ply white-sole qianchengdi + 48 vertical cotton through-stitches, 48 welt stitches,
// reinforced double-piped toe cap, arched heel counter, 8 ascending overlapping spiral bangtui puttees
// with draped folded tie-knot tails, resting flush at EXACT y = -0.440 (Agent 019)!
build_leg_mesh :: proc(col: Vec4) -> Mesh_Data {
	m: Mesh_Data
	N :: 144
	S := [19]int{18, 18, 54, 18, 18, 24, 24, 24, 18, 18, 18, 18, 36, 36, 36, 36, 18, 18, 18}
	R :: 468
	A: [20]int
	for k in 0 ..< 19 {
		A[k + 1] = A[k] + S[k]
	}
	reserve(&m.verts, 69632)
	reserve(&m.indices, 417792)

	bump_b :: proc(x: f32) -> f32 {
		v := max(f32(0.0), 1.0 - x * x)
		return v * v
	}
	fract_f :: proc(x: f32) -> f32 {
		return x - math.floor(x)
	}

	// Local height above sole (m), X radius, Z radius, Z center
	P := [20][4]f32{
		{0.000, 0.074, 0.138,  0.048}, {0.006, 0.079, 0.144,  0.048}, {0.012, 0.080, 0.146,  0.048},
		{0.025, 0.0795, 0.1455, 0.048}, {0.031, 0.081, 0.147,  0.048}, {0.036, 0.078, 0.143,  0.048},
		{0.056, 0.074, 0.135,  0.045}, {0.076, 0.071, 0.122,  0.037}, {0.096, 0.067, 0.102,  0.022},
		{0.116, 0.063, 0.082,  0.008}, {0.134, 0.064, 0.073,  0.000}, {0.144, 0.070, 0.078,  0.000},
		{0.155, 0.060, 0.067,  0.000}, {0.202, 0.063, 0.070, -0.005}, {0.264, 0.073, 0.080, -0.010},
		{0.337, 0.075, 0.080, -0.006}, {0.365, 0.067, 0.071,  0.002}, {0.425, 0.074, 0.080,  0.010},
		{0.550, 0.080, 0.084,  0.003}, {0.665, 0.072, 0.076, -0.002},
	}

	g := make([][N]Vec3, R + 1, context.temp_allocator)
	vcol := make([][N]Vec4, R + 1, context.temp_allocator)
	welt_c   := Vec4{0.34, 0.20, 0.12, MAT_MATTE}
	welt_st  := Vec4{0.99, 0.94, 0.81, MAT_MATTE}
	vamp_c   := Vec4{0.19, 0.15, 0.13, MAT_MATTE}
	cap_c    := Vec4{0.245, 0.145, 0.090, MAT_MATTE}
	heel_c   := Vec4{0.205, 0.115, 0.070, MAT_MATTE}
	shin_lo  := Vec4{0.40, 0.33, 0.245, MAT_MATTE}
	shin_hi  := Vec4{0.715, 0.625, 0.475, MAT_MATTE}
	tail_c   := Vec4{0.805, 0.705, 0.535, MAT_MATTE}

	for r in 0 ..= R {
		j := 0
		for j < 18 && r >= A[j + 1] {
			j += 1
		}
		t := f32(r - A[j]) / f32(S[j])
		q: [4]f32
		for k in 0 ..< 4 {
			q[k] = lerp_f32(P[j][k], P[j + 1][k], t)
		}
		h := q[0]
		e := lerp_f32(0.78, 1.0, smoothstep(0.096, 0.155, h))
		for i in 0 ..< N {
			a := math.TAU * f32(i) / f32(N)
			c, s := math.cos(a), math.sin(a)
			d: f32 = 0.0
			vc := Vec4{col.x, col.y, col.z, MAT_MATTE}

			if r < A[2] {
				vc = {0.10, 0.07, 0.05, MAT_MATTE}
			} else if r < A[3] {
				// Pass-5 6-ply white qianchengdi stacked cloth sole (54 axial rings = 9/ply) + 48 vertical cotton stitches (Agent 018)!
				p_q := 6.0 * (h - 0.012) / 0.013
				w_q := fract_f(p_q)
				B_q := math.sin(math.PI * w_q)
				B_q *= B_q
				J_q := bump_b((fract_f(48.0 * a / math.TAU + 0.5) - 0.5) / 0.37) * bump_b((h - 0.0185) / 0.0065)
				F_q := 0.5 + 0.5 * math.cos(48.0 * a + math.TAU * p_q)
				d = 0.00091 * B_q + 0.00038 * J_q + 0.00009 * B_q * F_q
				vc = mix_rgb(Vec4{0.715, 0.665, 0.565, MAT_MATTE}, Vec4{0.995, 0.975, 0.925, MAT_MATTE}, B_q)
				vc = mix_rgb(vc, welt_st, J_q)
			} else if r < A[5] {
				// 48 crisp leather welt stitches
				J := bump_b((h - 0.031) / 0.0018) * bump_b((fract_f(48.0 * a / math.TAU + 0.5) - 0.5) / 0.36)
				d += 0.00065 * J
				vc = mix_rgb(welt_c, welt_st, J)
			} else if r < A[12] {
				// Vamp compression folds, double-piped reinforced toe cap, heel counter & Pass-5 topstitching (Agent 018)!
				z0 := q[3] + q[2] * spow(s, e)
				E_v := smoothstep(0.036, 0.052, h) * (1.0 - smoothstep(0.112, 0.134, h))
				if r < A[10] {
					A_v := smoothstep(0.22, 0.83, s)
					for kf in 0 ..< 3 {
						H_f := 0.073 + 0.012 * f32(kf) + 0.005 * c * c + 0.0016 * math.sin(3.0 * a + f32(kf))
						d += A_v * E_v * (0.00048 * bump_b((h - H_f + 0.003) / 0.0035) - 0.00105 * bump_b((h - H_f) / 0.0032))
					}
				}
				C_toe := bump_b((z0 - 0.116 - 0.003 * c * c) / 0.005)
				d += E_v * (0.00088 * C_toe - 0.00038 * bump_b((z0 - 0.109) / 0.003))
				T_cap := smoothstep(0.112, 0.175, z0) * E_v
				d += 0.00125 * T_cap * (1.0 - 0.35 * c * c)
				d += 0.00054 * E_v * bump_b((z0 - 0.124 - 0.004 * c * c) / 0.0035)
				vc = mix_rgb(vamp_c, cap_c, max(smoothstep(0.112, 0.120, z0), T_cap))
				vc = scale_rgb(vc, 1.0 - 0.18 * C_toe)

				// Sculpted reinforced heel counter & back seam ridge (0.036 <= h < 0.144)
				H_hc := 0.108 + 0.019 * smoothstep(0.35, 0.95, -s)
				A_hc := smoothstep(0.30, 0.78, -s) * smoothstep(0.036, 0.046, h)
				K_hc := A_hc * (1.0 - smoothstep(H_hc - 0.004, H_hc + 0.004, h))
				d += 0.00165 * K_hc + 0.00085 * A_hc * bump_b((h - H_hc) / 0.0035) + 0.00055 * K_hc * bump_b(c / 0.065)
				vc = mix_rgb(vc, heel_c, K_hc)
				if r >= A[10] {
					vc = mix_rgb(Vec4{0.23, 0.13, 0.08, MAT_MATTE}, heel_c, K_hc)
				}
				// Pass-5 leather toe-cap piping, 36-stitch vamp topstitching & heel counter seam stitches
				D_lt := z0 - 0.116 - 0.003 * c * c
				T_lt := E_v * bump_b((D_lt - 0.004) / 0.0038)
				Q_lt := E_v * bump_b((D_lt + 0.005) / 0.0045) * bump_b((fract_f(36.0 * a / math.TAU + 0.5) - 0.5) / 0.39)
				d += 0.00068 * T_lt + 0.00038 * Q_lt
				vc = mix_rgb(vc, Vec4{0.385, 0.225, 0.125, MAT_MATTE}, T_lt)
				vc = mix_rgb(vc, welt_st, 0.78 * Q_lt)
				H_st := A_hc * bump_b((h - H_hc + 0.005) / 0.0028) * bump_b((fract_f(36.0 * a / math.TAU + 0.5) - 0.5) / 0.39)
				K_st := K_hc * bump_b((abs(c) - 0.125) / 0.065) * bump_b((fract_f((h - 0.046) / 0.006 + 0.5) - 0.5) / 0.39)
				d += 0.00042 * (H_st + K_st)
				vc = mix_rgb(vc, Vec4{0.875, 0.735, 0.515, MAT_MATTE}, max(H_st, K_st))
			} else if r < A[16] {
				// Pass-5 high-density spiral bangtui puttee wraps (36 rings/span) + shadow groove, cloth weave & tie-knot tails (Agent 018)!
				u := (h - 0.155) / 0.210
				L := math.sin(math.PI * u)
				w := fract_f(8.0 * u - a / math.TAU + 0.025 * math.sin(2.0 * a))
				F_w := smoothstep(0.0, 0.115, w) * (1.0 - smoothstep(0.115, 1.0, w))
				lip := bump_b((w - 0.125) / 0.115)
				G_b := bump_b((w - 0.925) / 0.075)
				W_b := math.cos(48.0 * a + math.TAU * 3.0 * w)
				d = L * (0.00245 * F_w + 0.00124 * lip - 0.00031 * G_b + 0.000105 * W_b)
				for b_s in ([2]f32{-1.0, 1.0}) {
					xk := (c - 0.12 * b_s) / 0.105
					yk := (h - 0.332 - 0.006 * b_s * c) / 0.010
					d += 0.0052 * max(f32(0.0), 1.0 - xk * xk - yk * yk) * max(f32(0.0), s)
				}
				vc = mix_rgb(shin_lo, shin_hi, 0.25 + 0.75 * F_w)
				vc = mix_rgb(vc, tail_c, 0.42 * lip)
				vc = scale_rgb(vc, 1.0 - 0.19 * G_b)
				for b_s in ([2]f32{-1.0, 1.0}) {
					tt := (0.334 - h) / (0.040 + 0.006 * b_s)
					if tt > 0.0 && tt < 1.0 {
						X_t := b_s * (0.008 + 0.014 * tt + 0.0035 * math.sin(math.PI * tt))
						V_t := (q[1] * c - X_t) / (0.0075 - 0.0018 * tt)
						M_t := bump_b(V_t) * smoothstep(0.0, 0.12, tt) * (1.0 - smoothstep(0.89, 1.0, tt)) * smoothstep(0.76, 0.96, s)
						d += M_t * (0.00355 + 0.00062 * math.cos(5.0 * V_t) + 0.00048 * math.sin(3.0 * math.PI * tt))
						vc = mix_rgb(vc, tail_c, M_t)
					}
				}
			} else {
				// Pleated trouser thigh drape (r >= A[16])
				u := (h - 0.365) / 0.300
				d = 0.0028 * math.sin(math.PI * u) * math.cos(8.0 * a + 1.6 * u + 0.45 * math.sin(13.0 * u))
			}

			z := clamp(q[3] + (q[2] + d) * spow(s, e), f32(-0.099), f32(0.196))
			kl := clamp((z - 0.100) / 0.085, f32(0.0), f32(1.0))
			lift := 0.013 * kl * kl * smoothstep(0.0, 0.036, h)
			lift += 0.004 * kl * kl * kl * smoothstep(0.036, 0.065, h) * (1.0 - smoothstep(0.096, 0.134, h))
			lx := clamp((q[1] + d) * spow(c, e) * (1.0 + 0.04 * s * (1.0 - smoothstep(0.096, 0.155, h))), f32(-0.082), f32(0.082))
			g[r][i] = {lx, h - 0.440 + lift, z}
			vc.w = MAT_MATTE
			vcol[r][i] = vc
		}
	}

	for r in 0 ..= R {
		for i in 0 ..< N {
			p := g[r][i]
			a := math.TAU * f32(i) / f32(N)
			n := safe_norm(vec3_cross(g[min(r + 1, R)][i] - g[max(r - 1, 0)][i], g[r][(i + 1) % N] - g[r][(i + N - 1) % N]), {math.cos(a), 0, math.sin(a)})
			v := char_ao(vcol[r][i], (r == A[16]) ? f32(0.10) : f32(0.0), 0.28 * n.y)
			append(&m.verts, Vertex3D{p, n, v, {f32(i) / f32(N), f32(r) / f32(R)}})
		}
	}
	for r in 0 ..< R {
		for i in 0 ..< N {
			b := u32(r * N + i)
			c := u32(r * N + (i + 1) % N)
			emit_indexed_tri_out(&m, b, b + N, c, 1e-20)
			emit_indexed_tri_out(&m, c, b + N, c + N, 1e-20)
		}
	}
	// Watertight flat sole underside at EXACT y = -0.440 & top thigh cap at y = +0.225
	for i in 0 ..< N {
		j := (i + 1) % N
		emit_tri_flat_out(&m, {0, -0.440, 0.048}, g[0][i], g[0][j], {0, -1, 0}, {0.10, 0.07, 0.05, MAT_MATTE})
		emit_tri_flat_out(&m, {0,  0.225, -0.002}, g[R][j], g[R][i], {0, 1, 0}, {col.x, col.y, col.z, MAT_MATTE})
	}
	// Sculpted knee-tie garter cord separating trouser hem from bangtui puttees
	add_sculpted_torus(&m, {0, -0.085, 0.0}, {1, 0, 0}, {0, 0, 1}, 0.074, 0.0048, 28, 6, {0.34, 0.20, 0.12, MAT_MATTE})

	return m
}

// Tax Clerk Lin Cheng (`build_tax_clerk_mesh`):
// Ceremonial Qing bufu with gilt brocade piping, layered cloud-wave embroidered crane chest buzi,
// 24-strand radiant crimson silk fringe nuanmao court hat, raglan shoulder domes, brass-clasped waxed ledger,
// crisp 7-rod 49-bead ebony-brass abacus, and iron-framed glowing hexagonal patrol lantern with inner window reflections!
// Static arms removed (smooth raglan shoulder caps at {+-0.21, 1.26, 0.0} meet articulated build_traveler_arm_mesh!).
build_tax_clerk_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 163840)
	reserve(&m.indices, 884732)
	bufu_robe := Vec4{0.10, 0.16, 0.245, MAT_MATTE}
	navy_trim := Vec4{0.06, 0.09, 0.145, MAT_MATTE}
	crimson   := Vec4{0.58, 0.13, 0.095, MAT_MATTE}
	hair      := Vec4{0.40, 0.38, 0.35, MAT_MATTE}
	cinnabar  := Vec4{0.72, 0.15, 0.10, MAT_GLAZED}
	wax_red   := Vec4{0.56, 0.09, 0.06, MAT_GLAZED}
	brass     := Vec4{0.84, 0.60, 0.25, MAT_GLAZED}
	brass_hi  := Vec4{0.98, 0.79, 0.39, MAT_GLAZED}
	pages     := Vec4{0.92, 0.87, 0.75, MAT_MATTE}
	ebony     := Vec4{0.14, 0.08, 0.045, MAT_WOOD}
	iron      := Vec4{0.105, 0.115, 0.125, MAT_MATTE}
	thread    := Vec4{0.88, 0.78, 0.54, MAT_MATTE}

	add_tailored_changshan(&m, bufu_robe, crimson, navy_trim, "official", true, true)
	hp := Vec3{0.0, 1.565, 0.0}
	add_sculpted_head(&m, hp, SKIN_SUNLIT, "official")
	add_braided_queue(&m, hp + Vec3{0.0, -0.055, -0.092}, 7, hair)
	add_qing_headgear(&m, hp, "official", navy_trim)

	// Slim tucked ceremonial shoulder socket domes sitting flush inside build_traveler_arm_mesh continuous raglan sleeve!
	for s in ([2]f32{-1.0, 1.0}) {
		add_raglan_cap(&m, {s * 0.200, 1.262, 0.0}, {0.062, 0.048, 0.066}, s, 0.018, navy_trim, thread)
	}

	// Central ceremonial brass & vermilion mantle clasp
	add_beveled_box(&m, {0, 1.278, 0.172}, {0.062, 0.048, 0.018}, 0, 0.003, brass)
	add_beveled_box(&m, {0, 1.278, 0.182}, {0.034, 0.028, 0.010}, 0, 0.002, cinnabar)

	// 1. HIP WAXED TALLY LEDGER at left-front hip ({-0.132, 0.835, 0.174}, 8 binding stitches + front tie + brass clasps!)
	bk := Vec3{-0.132, 0.835, 0.174}
	bk_yaw: f32 = -0.22
	bk_roll: f32 = 0.09
	add_box_rot(&m, bk, {0.106, 0.146, 0.020}, 0, bk_yaw, bk_roll, pages)
	add_box_rot(&m, bk + rot_y({0, 0,  0.0125}, bk_yaw), {0.114, 0.154, 0.005}, 0, bk_yaw, bk_roll, wax_red)
	add_box_rot(&m, bk + rot_y({0, 0, -0.0125}, bk_yaw), {0.114, 0.154, 0.005}, 0, bk_yaw, bk_roll, wax_red)
	add_box_rot(&m, bk + rot_y({-0.054, 0, 0}, bk_yaw), {0.010, 0.154, 0.030}, 0, bk_yaw, bk_roll, ebony)
	add_box_rot(&m, bk + rot_y({0.020, 0.018, 0.0165}, bk_yaw), {0.028, 0.082, 0.003}, 0, bk_yaw, bk_roll, pages)
	for bi in 0 ..< 8 {
		by := -0.060 + f32(bi) * 0.0172
		p0 := bk + rot_y({-0.055, by, 0.0155}, bk_yaw)
		p1 := bk + rot_y({-0.038, by, 0.0160}, bk_yaw)
		add_cylinder_between(&m, p0, p1, 0.0016, 0.0016, 6, thread, true)
	}
	// Front linen ledger tie cord below title slip
	add_cylinder_between(&m, bk + rot_y({-0.053, -0.045, 0.0155}, bk_yaw), bk + rot_y({0.053, -0.0354, 0.0155}, bk_yaw), 0.0016, 0.0016, 8, thread, true)
	// Twin hammered brass ledger edge clasps, gilt oval surrounds, 3 brass hinge knuckles, 24 exposed page ribs & vermilion wax seal (Agent 012)!
	L_bk :: proc(bk: Vec3, bk_yaw, bk_roll: f32, v_mm: Vec3) -> Vec3 {
		return bk + rot_euler(v_mm * 0.001, 0, bk_yaw, bk_roll)
	}
	pages_dk := scale_rgb(pages, 0.84)
	for pi in 0 ..< 24 {
		p_pts: [13]Vec3
		p_rad: [13]f32
		p_col: [13]Vec4
		zc_p := -9.0 + 18.0 * f32(pi) / 23.0
		pc_r := (pi % 2 == 0) ? pages : pages_dk
		for j in 0 ..= 12 {
			t := f32(j) / 12.0
			p_pts[j] = L_bk(bk, bk_yaw, bk_roll, {53.1, -70.0 + 140.0 * t, zc_p})
			p_rad[j] = 0.00024
			p_col[j] = pc_r
		}
		add_clean_tube_polyline(&m, p_pts[:], p_rad[:], p_col[:], 5, false, true, {1, 0, 0})
	}
	for v_cl in ([2]f32{-0.059, 0.062}) {
		add_box_rot(&m, bk + rot_euler({0.048,  v_cl, 0.0164}, 0, bk_yaw, bk_roll), {0.020,  0.009, 0.0028}, 0, bk_yaw, bk_roll, brass)
		add_box_rot(&m, bk + rot_euler({0.0578, v_cl, 0.0000}, 0, bk_yaw, bk_roll), {0.0026, 0.009, 0.0320}, 0, bk_yaw, bk_roll, brass)
		r_a := bk + rot_euler({0.042, v_cl, 0.0176}, 0, bk_yaw, bk_roll)
		r_b := bk + rot_euler({0.042, v_cl, 0.0196}, 0, bk_yaw, bk_roll)
		add_clean_tube_seg(&m, r_a, r_b, 0.0024, 0.0019, 10, brass_hi, brass_hi, true, true)
		// Closed 32x6 gilt oval surround + 3 brass hinge knuckles
		ov_pts: [32]Vec3
		ov_rad: [32]f32
		ov_col: [32]Vec4
		for j in 0 ..< 32 {
			a := math.TAU * f32(j) / 32.0
			ov_pts[j] = L_bk(bk, bk_yaw, bk_roll, {49.0 + 7.0 * math.cos(a), 1000.0 * v_cl + 3.1 * math.sin(a), 18.05})
			ov_rad[j] = 0.00038
			ov_col[j] = brass_hi
		}
		add_clean_tube_polyline(&m, ov_pts[:], ov_rad[:], ov_col[:], 6, true, false, {0, 0, 1})
		for dy_k in ([3]f32{-3.0, 0.0, 3.0}) {
			ka := L_bk(bk, bk_yaw, bk_roll, {58.0, 1000.0 * v_cl + dy_k - 1.3, 14.8})
			kb := L_bk(bk, bk_yaw, bk_roll, {58.0, 1000.0 * v_cl + dy_k + 1.3, 14.8})
			add_clean_tube_seg(&m, ka, kb, 0.00135, 0.00135, 12, brass_hi, brass_hi, true, true)
		}
	}
	// Vermilion stamped wax seal & raised gilt bezel rim on front ledger cover
	add_clean_tube_seg(&m, L_bk(bk, bk_yaw, bk_roll, {-15.0, 25.0, 15.1}), L_bk(bk, bk_yaw, bk_roll, {-15.0, 25.0, 18.2}), 0.010, 0.009, 32, wax_red, wax_red, true, true)
	{
		ws_pts: [32]Vec3
		ws_rad: [32]f32
		ws_col: [32]Vec4
		for j in 0 ..< 32 {
			a := math.TAU * f32(j) / 32.0
			ws_pts[j] = L_bk(bk, bk_yaw, bk_roll, {-15.0 + 7.3 * math.cos(a), 25.0 + 7.3 * math.sin(a), 18.4})
			ws_rad[j] = 0.00045
			ws_col[j] = brass_hi
		}
		add_clean_tube_polyline(&m, ws_pts[:], ws_rad[:], ws_col[:], 6, true, false, {0, 0, 1})
	}
	add_box_rot(&m, bk + Vec3{0.005, 0.080, -0.028}, {0.020, 0.058, 0.048}, 0, bk_yaw, 0, ebony)
	add_sculpted_ellipsoid(&m, bk + Vec3{0.005, 0.095, -0.002}, {0.006, 0.006, 0.005}, 0, 5, 10, brass)

	// 1B. CARVED WOODEN YAOPAI OFFICIAL TALLY TOKEN suspended cleanly at center-front waist (Agent 012)!
	{
		cedar := Vec4{0.49, 0.255, 0.105, MAT_WOOD}
		T_yp := Vec3{0.0, 0.811, 0.191}
		add_beveled_box(&m, T_yp, {0.044, 0.088, 0.009}, 0, 0.003, cedar)
		add_beveled_box(&m, T_yp + Vec3{0.0, -0.003, 0.0048}, {0.033, 0.063, 0.0012}, 0, 0.0005, ebony)
		for s in ([2]f32{-1.0, 1.0}) {
			c_pts: [25]Vec3
			c_rad: [25]f32
			c_col: [25]Vec4
			for j in 0 ..= 24 {
				t := f32(j) / 24.0
				c_pts[j] = Vec3{s * (13.0 - 6.0 * t), 903.0 - 50.0 * t, 159.0 + 34.0 * t + 4.0 * math.sin(math.PI * t)} * 0.001
				c_rad[j] = 0.00135
				c_col[j] = crimson
			}
			add_clean_tube_polyline(&m, c_pts[:], c_rad[:], c_col[:], 8, false, true, {0, 0, 1})
			add_sculpted_torus(&m, T_yp + Vec3{s * 0.007, 0.039, 0.0051}, {1, 0, 0}, {0, 1, 0}, 0.0031, 0.00085, 24, 8, brass)
		}
		// 5 incised gilt tally strokes + 1 diagonal gilt crossing stroke
		for ti in 0 ..< 5 {
			t_pts: [7]Vec3
			t_rad: [7]f32
			t_col: [7]Vec4
			for j in 0 ..= 6 {
				t := f32(j) / 6.0
				t_pts[j] = T_yp + Vec3{-10.0 + 5.0 * f32(ti), -11.0 + 22.0 * t, 5.55} * 0.001
				t_rad[j] = 0.00048
				t_col[j] = brass_hi
			}
			add_clean_tube_polyline(&m, t_pts[:], t_rad[:], t_col[:], 5, false, true, {0, 0, 1})
		}
		d_pts: [7]Vec3
		d_rad: [7]f32
		d_col: [7]Vec4
		for j in 0 ..= 6 {
			t := f32(j) / 6.0
			d_pts[j] = T_yp + Vec3{-13.0 + 26.0 * t, -9.0 + 18.0 * t, 5.9} * 0.001
			d_rad[j] = 0.00048
			d_col[j] = brass_hi
		}
		add_clean_tube_polyline(&m, d_pts[:], d_rad[:], d_col[:], 5, false, true, {0, 0, 1})
	}

	// 2. CRISP 7-ROD 49-BEAD EBONY-BRASS ABACUS at right-front hip ({+0.132, 0.838, 0.175})!
	ab := Vec3{0.132, 0.838, 0.175}
	ab_yaw: f32 = 0.22
	ab_pt :: proc(ab: Vec3, loc: Vec3, yaw: f32) -> Vec3 { return ab + rot_y(loc, yaw) }

	add_beveled_box(&m, ab_pt(ab, {0,  0.068, 0}, ab_yaw), {0.118, 0.010, 0.016}, ab_yaw, 0.002, ebony)
	add_beveled_box(&m, ab_pt(ab, {0, -0.068, 0}, ab_yaw), {0.118, 0.010, 0.016}, ab_yaw, 0.002, ebony)
	add_beveled_box(&m, ab_pt(ab, {-0.055, 0, 0}, ab_yaw), {0.010, 0.144, 0.016}, ab_yaw, 0.002, ebony)
	add_beveled_box(&m, ab_pt(ab, { 0.055, 0, 0}, ab_yaw), {0.010, 0.144, 0.016}, ab_yaw, 0.002, ebony)
	add_beveled_box(&m, ab_pt(ab, {0, 0.022, 0}, ab_yaw), {0.104, 0.007, 0.015}, ab_yaw, 0.0012, brass)
	for sx_b in ([2]f32{-0.055, 0.055}) {
		for sy_b in ([2]f32{-0.068, 0.068}) {
			add_beveled_box(&m, ab_pt(ab, {sx_b, sy_b, 0}, ab_yaw), {0.014, 0.014, 0.019}, ab_yaw, 0.0012, brass)
		}
	}
	for ri in 0 ..< 7 {
		rx := f32(ri - 3) * 0.014
		add_cylinder_between(&m, ab_pt(ab, {rx, -0.064, 0}, ab_yaw), ab_pt(ab, {rx, 0.064, 0}, ab_yaw), 0.0014, 0.0014, 8, brass, false)
		for ub in 0 ..< 2 {
			by := 0.036 + f32(ub) * 0.014
			add_sculpted_ellipsoid(&m, ab_pt(ab, {rx, by, 0}, ab_yaw), {0.0062, 0.0046, 0.0062}, ab_yaw, 5, 10, cinnabar)
		}
		shift := (ri % 2 == 1) ? f32(0.007) : f32(0.0)
		for lb in 0 ..< 5 {
			by := -0.056 + f32(lb) * 0.0125 + ((lb >= 3) ? shift : 0.0)
			add_sculpted_ellipsoid(&m, ab_pt(ab, {rx, by, 0}, ab_yaw), {0.0062, 0.0046, 0.0062}, ab_yaw, 5, 10, ebony)
		}
	}
	add_box_rot(&m, ab + Vec3{-0.005, 0.078, -0.028}, {0.020, 0.056, 0.046}, 0, ab_yaw, 0, ebony)
	add_sculpted_ellipsoid(&m, ab + Vec3{-0.005, 0.092, -0.002}, {0.006, 0.006, 0.005}, 0, 5, 10, brass)

	// 3. IRON-FRAMED NIGHT PATROL WAIST LANTERN on outer left belt (emissive amber core + 6 mullions + inner glow reflections!)
	lamp := Vec3{-0.258, 0.735, 0.082}
	add_cylinder_between(&m, {-0.205, 0.905, 0.082}, lamp + Vec3{0, 0.058, 0}, 0.006, 0.006, 8, brass, false)
	add_faceted_cylinder(&m, lamp - Vec3{0, 0.052, 0}, 0.042, 0.042, 0.104, 6, {1.00, 0.52, 0.14, MAT_EMISSIVE}, true)
	for s in ([2]f32{-1.0, 1.0}) {
		add_faceted_cylinder(&m, lamp + Vec3{0, s * 0.054 - 0.006, 0}, 0.048, 0.048, 0.014, 6, brass, true)
	}
	for i in 0 ..< 6 {
		a := math.TAU * f32(i) / 6.0
		q := lamp + Vec3{0.043 * math.cos(a), 0, 0.043 * math.sin(a)}
		add_cylinder_between(&m, q - Vec3{0, 0.048, 0}, q + Vec3{0, 0.048, 0}, 0.003, 0.003, 8, iron, false)
	}
	// Warm amber inner glow strips, cool glints, Pass-4 iron mullions, brass diamond lattice & beveled glass facets (Agent 013)!
	amber_ref := Vec4{1.00, 0.79, 0.36, MAT_EMISSIVE}
	cool_glint := Vec4{0.91, 0.91, 0.76, MAT_GLAZED}
	glass_bev  := Vec4{0.86, 0.69, 0.39, MAT_GLAZED}
	apothem := f32(0.042) * math.cos(f32(math.PI / 6.0))
	for i in 0 ..< 6 {
		a := math.TAU * (f32(i) + 0.5) / 6.0
		N := Vec3{math.sin(a), 0, math.cos(a)}
		U := Vec3{math.cos(a), 0, -math.sin(a)}
		W_p :: proc(lamp, N, U: Vec3, apothem, x, y, d: f32) -> Vec3 {
			return lamp + N * (apothem + d) + U * x + Vec3{0, y, 0}
		}
		emit_quad_flat_out(
			&m,
			W_p(lamp, N, U, apothem, -0.013, -0.025, 0.00055),
			W_p(lamp, N, U, apothem, -0.010, -0.025, 0.00055),
			W_p(lamp, N, U, apothem, -0.005,  0.035, 0.00055),
			W_p(lamp, N, U, apothem, -0.008,  0.035, 0.00055),
			N, amber_ref,
		)
		emit_quad_flat_out(
			&m,
			W_p(lamp, N, U, apothem, 0.006, 0.009, 0.00065),
			W_p(lamp, N, U, apothem, 0.008, 0.009, 0.00065),
			W_p(lamp, N, U, apothem, 0.011, 0.032, 0.00065),
			W_p(lamp, N, U, apothem, 0.009, 0.032, 0.00065),
			N, cool_glint,
		)
		// Iron vertical mullion + twin transverse rails
		add_clean_tube_seg(&m, W_p(lamp, N, U, apothem, 0.0, -0.046, 0.00155), W_p(lamp, N, U, apothem, 0.0, 0.046, 0.00155), 0.00085, 0.00085, 8, iron, iron, true, true)
		for yr in ([2]f32{-0.018, 0.018}) {
			add_clean_tube_seg(&m, W_p(lamp, N, U, apothem, -0.018, yr, 0.00155), W_p(lamp, N, U, apothem, 0.018, yr, 0.00155), 0.00085, 0.00085, 8, iron, iron, true, true)
		}
		// Brass central diamond lattice & 4 beveled glass pane facets
		dv := [4][2]f32{{0.0, 0.016}, {0.009, 0.0}, {0.0, -0.016}, {-0.009, 0.0}}
		for di in 0 ..< 4 {
			dn := (di + 1) % 4
			add_clean_tube_seg(
				&m,
				W_p(lamp, N, U, apothem, dv[di][0], dv[di][1], 0.00225),
				W_p(lamp, N, U, apothem, dv[dn][0], dv[dn][1], 0.00225),
				0.00062, 0.00062, 6, brass, brass, true, true,
			)
			emit_quad_flat_out(
				&m,
				W_p(lamp, N, U, apothem, dv[di][0],        dv[di][1],        0.00115),
				W_p(lamp, N, U, apothem, dv[dn][0],        dv[dn][1],        0.00115),
				W_p(lamp, N, U, apothem, dv[dn][0] * 0.78, dv[dn][1] * 0.78, 0.00185),
				W_p(lamp, N, U, apothem, dv[di][0] * 0.78, dv[di][1] * 0.78, 0.00185),
				N, glass_bev,
			)
		}
	}

	return m
}


// =========================================================================
// 4J. HERO SCULPTED DONKEY HEAD (Pivoted at {0, 0, 0}, attached at DONKEY_HEAD_STALL_LOCAL)
//     Pass-4 80x31 cranium + 40x80 muzzle with flaring nostrils, whiskers, upper lashes,
//     glossy catchlights, hemp-braided bridle with petaled brass rosettes & 64-seg hollow bell (Agent 020)!
// =========================================================================
build_donkey_head_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 65536)
	reserve(&m.indices, 393216)
	coat   := Vec4{0.54, 0.40, 0.28, MAT_MATTE}
	brow   := Vec4{0.40, 0.29, 0.21, MAT_MATTE}
	sand   := Vec4{0.75, 0.63, 0.47, MAT_MATTE}
	dark   := Vec4{0.16, 0.125, 0.105, MAT_MATTE}
	iris_c := Vec4{0.29, 0.135, 0.055, MAT_GLAZED}
	eye_gl := Vec4{0.06, 0.045, 0.038, MAT_GLAZED}
	rose   := Vec4{0.64, 0.41, 0.33, MAT_MATTE}
	rose_d := Vec4{0.44, 0.25, 0.20, MAT_MATTE}
	halter := Vec4{0.31, 0.16, 0.09, MAT_WOOD}
	welt   := Vec4{0.47, 0.27, 0.14, MAT_WOOD}
	brass  := Vec4{0.82, 0.59, 0.24, MAT_GLAZED}
	hemp   := Vec4{0.64, 0.47, 0.26, MAT_MATTE}

	gauss_d :: proc(u: f32) -> f32 { return math.exp(-u * u) }

	// 1. Pass-5 smooth 160x61 anatomical donkey cranium loft (z = -0.015..0.448) with brow bone,
	//    zygomatic crest, masseter cheek fullness, convex nasal bridge & infraorbital hollow (Agent 019)!
	h_rows := [11][4]f32{
		{-0.015, 0.025, 0.122, 0.122}, { 0.052, 0.059, 0.137, 0.137}, { 0.125, 0.084, 0.144, 0.144},
		{ 0.182, 0.070, 0.132, 0.130}, { 0.236, 0.055, 0.116, 0.115}, { 0.286, 0.041, 0.103, 0.104},
		{ 0.305, 0.036, 0.098, 0.098}, { 0.346, 0.024, 0.094, 0.096}, { 0.390, 0.010, 0.092, 0.091},
		{ 0.425, -0.001, 0.089, 0.084}, { 0.448, -0.006, 0.082, 0.076},
	}
	H_N :: 160
	H_R :: 60 // 61 rings (6 linear steps per interval)
	hg := make([][H_N]Vec3, H_R + 1, context.temp_allocator)
	hy_c: [H_R + 1]f32
	hz_c: [H_R + 1]f32
	for r in 0 ..= H_R {
		sp := min(r / 6, 9)
		fr := f32(r - sp * 6) / 6.0
		z  := lerp_f32(h_rows[sp][0], h_rows[sp + 1][0], fr)
		yc := lerp_f32(h_rows[sp][1], h_rows[sp + 1][1], fr)
		rx := lerp_f32(h_rows[sp][2], h_rows[sp + 1][2], fr)
		ry := lerp_f32(h_rows[sp][3], h_rows[sp + 1][3], fr)
		hy_c[r] = yc
		hz_c[r] = z
		for i in 0 ..< H_N {
			a := math.TAU * f32(i) / f32(H_N)
			C_a, S_a := math.cos(a), math.sin(a)
			x := rx * C_a
			y := yc + ry * S_a
			if r > 0 && r < H_R {
				x += 0.0065 * C_a * gauss_d((z - 0.177) / 0.044) * gauss_d((S_a - 0.48) / 0.29) // supraorbital bone
				y += 0.0080 * gauss_d((z - 0.254) / 0.087) * gauss_d(C_a / 0.32) * max(S_a, f32(0.0)) // convex nasal bridge
				x -= 0.0035 * C_a * gauss_d((z - 0.249) / 0.038) * gauss_d((S_a - 0.12) / 0.29) // infraorbital hollow
				w_z := gauss_d((z - 0.178) / 0.071)
				h_z := S_a + 0.145 + 1.65 * (z - 0.178)
				x += C_a * w_z * (0.0092 * gauss_d(h_z / 0.135) - 0.0031 * gauss_d((h_z + 0.205) / 0.16)) // zygomatic crest
				y += 0.0021 * w_z * gauss_d(h_z / 0.15)
				x += 0.0048 * C_a * gauss_d((z - 0.112) / 0.052) * gauss_d((S_a + 0.43) / 0.245) // masseter cheek fullness
			}
			hg[r][i] = {x, y, z}
		}
	}
	hb := u32(len(m.verts))
	for r in 0 ..= H_R {
		mz_t := smoothstep(0.285, 0.355, hz_c[r])
		base_c := mix_rgb(coat, sand, mz_t)
		w_z := gauss_d((hz_c[r] - 0.178) / 0.071)
		for i in 0 ..< H_N {
			u := hg[r][(i + 1) % H_N] - hg[r][(i + H_N - 1) % H_N]
			v := hg[min(r + 1, H_R)][i] - hg[max(r - 1, 0)][i]
			out_r := safe_norm({hg[r][i].x, hg[r][i].y - hy_c[r], 0.02}, {0, 1, 0})
			n := safe_norm(vec3_cross(u, v), out_r)
			if mesh_dot(n, out_r) < 0 {
				n = -n
			}
			ang := math.TAU * f32(i) / f32(H_N)
			sa := math.sin(ang)
			sh := (sa < -0.25) ? f32(0.84) : f32(1.0)
			h_z := sa + 0.145 + 1.65 * (hz_c[r] - 0.178)
			crest_hl := 1.0 + 0.045 * w_z * gauss_d(h_z / 0.15)
			append(&m.verts, Vertex3D{hg[r][i], n, scale_rgb(base_c, sh * crest_hl), {f32(i) / f32(H_N), f32(r) / f32(H_R)}})
		}
	}
	for r in 0 ..< H_R {
		for i in 0 ..< H_N {
			inext := (i + 1) % H_N
			a := hb + u32(r * H_N + i)
			b := hb + u32(r * H_N + inext)
			c := hb + u32((r + 1) * H_N + inext)
			d := hb + u32((r + 1) * H_N + i)
			emit_indexed_tri_out(&m, a, b, c, 1e-20)
			emit_indexed_tri_out(&m, a, c, d, 1e-20)
		}
	}
	for i in 0 ..< H_N {
		inext := (i + 1) % H_N
		emit_tri_flat_out(&m, {0, 0.025, -0.015}, hg[0][inext], hg[0][i], {0, 0, -1}, brow)
	}

	// 2. Pass-5 smooth 80x160 sandstone muzzle WITH ALAR NOSTRIL CURL, velvety rim & sculpted lower lip (Agent 019)!
	M_RAD :: 80
	mg := make([][H_N]Vec3, M_RAD + 1, context.temp_allocator)
	for jr in 0 ..= M_RAD {
		rf := f32(jr) / f32(M_RAD)
		fade_r := 1.0 - smoothstep(0.84, 1.0, rf)
		for i in 0 ..< H_N {
			a := math.TAU * f32(i) / f32(H_N)
			lx := 0.082 * rf * math.cos(a)
			ly := -0.006 + 0.076 * rf * math.sin(a)
			qx := (abs(lx) - 0.042) / 0.019
			qy := (ly - 0.008 - 0.24 * (abs(lx) - 0.042)) / 0.014
			q2 := qx * qx + qy * qy
			q  := math.sqrt(q2)
			dome := (1.0 - rf * rf) * 0.022
			flare := 0.010 * gauss_d((q - 1.03) / 0.225) * (1.0 - 0.60 * rf * rf) * fade_r
			alar := fade_r * (0.0028 * gauss_d((q - 1.23) / 0.105) - 0.0017 * gauss_d((q - 1.42) / 0.125)) * gauss_d((qy - 0.32) / 0.93)
			cavity := -0.028 * math.exp(-2.35 * q2) * fade_r
			cleft := -0.006 * math.exp(-(lx / 0.008) * (lx / 0.008)) * (1.0 - smoothstep(-0.048, -0.010, ly))
			lz := 0.448 + dome + flare + alar + cavity + cleft
			mg[jr][i] = {lx, ly, lz}
		}
	}
	for i in 0 ..< H_N {
		mg[M_RAD][i] = hg[H_R][i]
	}
	// Sculpt bilateral whisker pads & warm chin fullness before normal computation
	for jr in 1 ..< M_RAD {
		f_m := f32(jr) / f32(M_RAD)
		sf := math.sin(math.PI * f_m)
		for i in 0 ..< H_N {
			p := mg[jr][i]
			qx_w := (abs(p.x) - 0.031) / 0.025
			qy_w := (p.y + 0.034) / 0.016
			g_w := math.exp(-(qx_w * qx_w) - (qy_w * qy_w))
			qx_c := p.x / 0.035
			qy_c := (p.y + 0.059) / 0.014
			g_c := math.exp(-(qx_c * qx_c) - (qy_c * qy_c))
			p.z += (0.0038 * g_w + 0.0042 * g_c) * sf
			mg[jr][i] = p
		}
	}
	m_apex := mg[0][0]
	for i in 0 ..< H_N {
		inext := (i + 1) % H_N
		emit_tri_flat_out(&m, m_apex, mg[1][i], mg[1][inext], {0, 0, 1}, sand)
	}
	mb := u32(len(m.verts))
	for jr in 1 ..= M_RAD {
		for i in 0 ..< H_N {
			p := mg[jr][i]
			u := mg[jr][(i + 1) % H_N] - mg[jr][(i + H_N - 1) % H_N]
			v := mg[min(jr + 1, M_RAD)][i] - mg[max(jr - 1, 0)][i]
			n := safe_norm(-vec3_cross(u, v), {0, 0, 1})
			qx := (abs(p.x) - 0.042) / 0.019
			qy := (p.y - 0.008 - 0.24 * (abs(p.x) - 0.042)) / 0.014
			q := math.sqrt(qx * qx + qy * qy)
			vc := mix_rgb(dark, sand, smoothstep(0.54, 1.18, q))
			vc = scale_rgb(vc, (1.0 - 0.14 * gauss_d((q - 1.38) / 0.13)) * (0.96 + 0.04 * gauss_d((p.y + 0.021) / 0.025)))
			vc.w = MAT_MATTE
			append(&m.verts, Vertex3D{p, n, vc, {f32(i) / f32(H_N), f32(jr) / f32(M_RAD)}})
		}
	}
	for jr in 0 ..< M_RAD - 1 {
		for i in 0 ..< H_N {
			inext := (i + 1) % H_N
			a := mb + u32(jr * H_N + i)
			b := mb + u32(jr * H_N + inext)
			c := mb + u32((jr + 1) * H_N + inext)
			d := mb + u32((jr + 1) * H_N + i)
			emit_indexed_tri_out(&m, a, b, c, 1e-20)
			emit_indexed_tri_out(&m, a, c, d, 1e-20)
		}
	}
	// Smooth sculpted lower jaw (16x32) & plush velvety lower lip (12x28)
	add_sculpted_ellipsoid(&m, {0, -0.046, 0.365}, {0.068, 0.032, 0.088}, 0, 16, 32, brow)
	add_sculpted_ellipsoid(&m, {0, -0.057, 0.451}, {0.043, 0.011, 0.012}, 0, 12, 28, mix_rgb(sand, brow, 0.36))

	// Shared quadratic Bezier tapered elliptical sweep helper for donkey whiskers, lip seam, lashes, stitches & ear fuzz
	emit_donkey_sweep :: proc(
		m: ^Mesh_Data,
		A, B, D, ref_v: Vec3,
		S, N: int,
		rx0, rx1, ry_ratio: f32,
		col0, col1: Vec4,
		tip_fan: bool,
	) {
		if S < 2 || N < 3 { return }
		n_rings := tip_fan ? S : (S + 1)
		pts := make([]Vec3, n_rings * N, context.temp_allocator)
		rads := make([]Vec3, n_rings * N, context.temp_allocator)
		cols := make([]Vec4, n_rings, context.temp_allocator)
		ctrs := make([]Vec3, n_rings, context.temp_allocator)

		t0 := safe_norm((B - A) * 2.0, {0, 1, 0})
		u_proj := ref_v - t0 * mesh_dot(ref_v, t0)
		if mesh_dot(u_proj, u_proj) < 1e-6 {
			alt := (abs(t0.y) < 0.85) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
			u_proj = alt - t0 * mesh_dot(alt, t0)
		}
		U := safe_norm(u_proj, {1, 0, 0})
		V := safe_norm(vec3_cross(t0, U), {0, 0, 1})

		for i in 0 ..< n_rings {
			t := f32(i) / f32(S)
			C := quad_bezier(A, B, D, t)
			ctrs[i] = C
			dp := (B - A) * (2.0 * (1.0 - t)) + (D - B) * (2.0 * t)
			T := safe_norm(dp, t0)
			if i > 0 {
				up := U - T * mesh_dot(U, T)
				if mesh_dot(up, up) > 1e-8 { U = safe_norm(up, U) }
				V = safe_norm(vec3_cross(T, U), V)
			}
			rx := lerp_f32(rx0, rx1, t)
			if tip_fan && ry_ratio == 1.0 {
				rx = rx1 + (rx0 - rx1) * (1.0 - t) * (1.0 - t)
			}
			ry := rx * ry_ratio
			cols[i] = mix_rgb(col0, col1, t)
			for j in 0 ..< N {
				ang := math.TAU * f32(j) / f32(N)
				off := U * (rx * math.cos(ang)) + V * (ry * math.sin(ang))
				pts[i * N + j] = C + off
				rads[i * N + j] = safe_norm(U * (math.cos(ang) / max(rx, 1e-5)) + V * (math.sin(ang) / max(ry, 1e-5)), off)
			}
		}

		sb := u32(len(m.verts))
		for i in 0 ..< n_rings {
			for j in 0 ..< N {
				jn := (j + 1) % N
				jp := (j + N - 1) % N
				da := pts[i * N + jn] - pts[i * N + jp]
				next_p := (i + 1 < n_rings) ? pts[(i + 1) * N + j] : D
				prev_p := (i > 0) ? pts[(i - 1) * N + j] : pts[i * N + j]
				dt := next_p - prev_p
				nv := safe_norm(vec3_cross(da, dt), rads[i * N + j])
				if mesh_dot(nv, rads[i * N + j]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{pts[i * N + j], nv, cols[i], {f32(j) / f32(N), f32(i) / f32(S)}})
			}
		}
		for i in 0 ..< n_rings - 1 {
			r0 := sb + u32(i * N)
			r1 := sb + u32((i + 1) * N)
			for j in 0 ..< N {
				jn := (j + 1) % N
				emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-24)
				emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-24)
			}
		}
		if tip_fan {
			tip_t := safe_norm((D - B) * 2.0, t0)
			tip_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{D, tip_t, col1, {0.5, 1.0}})
			last_r := sb + u32((n_rings - 1) * N)
			for j in 0 ..< N {
				jn := (j + 1) % N
				emit_indexed_tri_out(m, last_r + u32(j), last_r + u32(jn), tip_idx, 1e-24)
			}
		}
	}

	// Dark curved mouth/lip parting seam (20x7)
	emit_donkey_sweep(&m, {-0.034, -0.045, 0.454}, {0.0, -0.054, 0.471}, {0.034, -0.045, 0.454}, {0, 1, 0}, 20, 7, 0.0012, 0.0008, 0.72, dark, dark, false)

	// 24 curved tactile muzzle whiskers (10x7) + 24 fine chin whiskers (12/side, 10x6, Agent 019)!
	w_root := Vec4{0.53, 0.40, 0.29, MAT_MATTE}
	w_tip  := Vec4{0.83, 0.73, 0.57, MAT_MATTE}
	for sx in ([2]f32{-1.0, 1.0}) {
		for r in 0 ..< 3 {
			for k in 0 ..< 4 {
				j := 4 * (37 - r - k)
				idx := (sx > 0) ? j : ((80 - j + 160) % 160)
				A := mg[56 + 4 * r][idx] - Vec3{0, 0, 0.00045}
				L := 0.011 + 0.0018 * f32(k) + 0.001 * f32(r)
				h := f32(k) - 1.5
				B := A + Vec3{sx * L * 0.48, -0.001 + 0.001 * h, 0.006}
				D := A + Vec3{sx * L, -0.004 + 0.0016 * h, 0.009 - 0.001 * f32(r)}
				emit_donkey_sweep(&m, A, B, D, {0, 1, 0}, 10, 7, 0.00056, 0.00013, 1.0, w_root, w_tip, true)
			}
		}
		for j in 0 ..< 12 {
			t := f32(j) / 11.0
			i_c := 112 + j
			idx_c := (sx < 0) ? i_c : ((240 - i_c) % 160)
			A := mg[64 + j % 4][idx_c] - Vec3{0, 0, 0.00032}
			B := A + Vec3{sx * 0.004, -0.006, 0.006}
			D := A + Vec3{sx * (0.009 + 0.005 * t), -0.014 + 0.003 * t, 0.009}
			emit_donkey_sweep(&m, A, B, D, {1, 0, 0}, 10, 6, 0.00039, 0.00007, 0.85, w_root, w_tip, true)
		}
	}

	// 3. Stitched leather bridle straps (96-seg noseband, 72x10 welt tori), 12-petal rosettes & 96-seg CHASED HOLLOW brass bell (Agent 019)!
	add_cylinder_between(&m, {0, 0.032, 0.286}, {0, 0.018, 0.330}, 0.107, 0.103, 96, halter, false)
	add_sculpted_torus(&m, {0, 0.031, 0.289}, {1, 0, 0}, {0, 1, 0}, 0.108, 0.0024, 72, 10, welt)
	add_sculpted_torus(&m, {0, 0.019, 0.327}, {1, 0, 0}, {0, 1, 0}, 0.104, 0.0024, 72, 10, welt)
	brow_pts := [5]Vec3{
		{-0.118, 0.148, 0.095}, {-0.072, 0.184, 0.185}, {0.000, 0.200, 0.210},
		{ 0.072, 0.184, 0.185}, { 0.118, 0.148, 0.095},
	}
	brow_rad := [5]f32{0.0085, 0.009, 0.0095, 0.009, 0.0085}
	add_tube_path(&m, brow_pts[:], brow_rad[:], 16, halter, true)
	add_sculpted_ellipsoid(&m, {0, 0.205, 0.214}, {0.011, 0.011, 0.006}, 0, 8, 16, brass)

	// Braided hemp throat latch (20 steps) + 13x96 chased hollow brass bell + twin chased tori + bronze clapper!
	add_braided_rope_segment(&m, {0, -0.068, 0.308}, {0, -0.108, 0.308}, 0.0042, 2.0, 20, hemp, welt)
	bell_base := Vec3{0, 0, 0.308}
	bell_prof := [7][2]f32{
		{0.028, -0.152}, {0.028, -0.150}, {0.026, -0.147}, {0.025, -0.141},
		{0.020, -0.128}, {0.014, -0.114}, {0.009, -0.108},
	}
	{
		B_S :: 96
		B_R :: 13 // 6 spans subdivided 2x -> 13 rings per wall
		in_prof := [7][2]f32{
			{0.0255, -0.152}, {0.0255, -0.150}, {0.0235, -0.147}, {0.0225, -0.141},
			{0.0175, -0.128}, {0.0115, -0.114}, {0.0070, -0.111},
		}
		og_b := make([][B_S]Vec3, B_R, context.temp_allocator)
		ig_b := make([][B_S]Vec3, B_R, context.temp_allocator)
		for ri in 0 ..< B_R {
			sp := min(ri / 2, 5)
			fr := f32(ri - sp * 2) * 0.5
			ro0 := lerp_f32(bell_prof[sp][0], bell_prof[sp + 1][0], fr)
			yo0 := lerp_f32(bell_prof[sp][1], bell_prof[sp + 1][1], fr)
			ri0 := lerp_f32(in_prof[sp][0], in_prof[sp + 1][0], fr)
			yi0 := lerp_f32(in_prof[sp][1], in_prof[sp + 1][1], fr)
			chase_env := (ri > 0 && ri < B_R - 1) ? gauss_d((yo0 + 0.134) / 0.005) : f32(0.0)
			for i in 0 ..< B_S {
				a := math.TAU * f32(i) / f32(B_S)
				ca, sa := math.cos(a), math.sin(a)
				ro := ro0 + 0.00038 * math.sin(12.0 * a) * chase_env
				og_b[ri][i] = bell_base + Vec3{ro * ca, yo0, ro * sa}
				ig_b[ri][i] = bell_base + Vec3{ri0 * ca, yi0, ri0 * sa}
			}
		}
		ob_b := u32(len(m.verts))
		for ri in 0 ..< B_R {
			for i in 0 ..< B_S {
				a := math.TAU * f32(i) / f32(B_S)
				out_r := Vec3{math.cos(a), 0, math.sin(a)}
				da := og_b[ri][(i + 1) % B_S] - og_b[ri][(i + B_S - 1) % B_S]
				dr := og_b[min(ri + 1, B_R - 1)][i] - og_b[max(ri - 1, 0)][i]
				nv := safe_norm(vec3_cross(da, dr), out_r)
				if mesh_dot(nv, out_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{og_b[ri][i], nv, brass, {f32(i) / f32(B_S), f32(ri) / f32(B_R - 1)}})
			}
		}
		for ri in 0 ..< B_R - 1 {
			r0 := ob_b + u32(ri * B_S)
			r1 := ob_b + u32((ri + 1) * B_S)
			for i in 0 ..< B_S {
				inext := (i + 1) % B_S
				emit_indexed_tri_out(&m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r1 + u32(i), 1e-22)
			}
		}
		// Sealed bell crown cap (+Y)
		for i in 0 ..< B_S {
			inext := (i + 1) % B_S
			emit_tri_flat_out(&m, bell_base + Vec3{0, -0.108, 0}, og_b[B_R - 1][i], og_b[B_R - 1][inext], {0, 1, 0}, brass)
		}
		br_in := scale_rgb(brass, 0.65)
		br_in.w = MAT_GLAZED
		ib_b := u32(len(m.verts))
		for ri in 0 ..< B_R {
			for i in 0 ..< B_S {
				a := math.TAU * f32(i) / f32(B_S)
				in_r := Vec3{-math.cos(a), 0, -math.sin(a)}
				da := ig_b[ri][(i + 1) % B_S] - ig_b[ri][(i + B_S - 1) % B_S]
				dr := ig_b[min(ri + 1, B_R - 1)][i] - ig_b[max(ri - 1, 0)][i]
				nv := safe_norm(vec3_cross(dr, da), in_r)
				if mesh_dot(nv, in_r) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{ig_b[ri][i], nv, br_in, {f32(i) / f32(B_S), f32(ri) / f32(B_R - 1)}})
			}
		}
		for ri in 0 ..< B_R - 1 {
			r0 := ib_b + u32(ri * B_S)
			r1 := ib_b + u32((ri + 1) * B_S)
			for i in 0 ..< B_S {
				inext := (i + 1) % B_S
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(i), r1 + u32(i), r1 + u32(inext), 1e-22)
			}
		}
		for i in 0 ..< B_S {
			inext := (i + 1) % B_S
			emit_tri_flat_out(&m, bell_base + Vec3{0, -0.111, 0}, ig_b[B_R - 1][inext], ig_b[B_R - 1][i], {0, -1, 0}, br_in)
			emit_quad_flat_out(&m, og_b[0][i], og_b[0][inext], ig_b[0][inext], ig_b[0][i], {0, -1, 0}, brass)
		}
		add_sculpted_torus(&m, {0, -0.141, 0.308}, {1, 0, 0}, {0, 0, 1}, 0.025, 0.00072, 64, 8, brass)
		add_sculpted_torus(&m, {0, -0.128, 0.308}, {1, 0, 0}, {0, 0, 1}, 0.020, 0.00072, 64, 8, brass)
		add_cylinder_between(&m, {0, -0.110, 0.308}, {0, -0.151, 0.308}, 0.0022, 0.0017, 24, brass, false)
		add_sculpted_ellipsoid(&m, {0, -0.154, 0.308}, {0.0068, 0.0080, 0.0068}, 0, 18, 32, {0.64, 0.405, 0.135, MAT_GLAZED})
	}

	// 4. Tufted dark-mane forelock (9 curved tapered Bezier locks cascading between the ears!)
	for k in -4 ..= 4 {
		fk := f32(k)
		u := fk / 4.0
		p0 := Vec3{0.009 * fk, 0.205, 0.068}
		p1 := Vec3{0.012 * fk, 0.252 - 0.016 * u * u, 0.132}
		p2 := Vec3{0.011 * fk + 0.006, 0.228 - 0.010 * u * u, 0.176}
		p3 := Vec3{0.010 * fk + 0.010, 0.184 + 0.016 * u * u, 0.194 - 0.014 * u * u}
		add_bezier_lock(&m, p0, p1, p2, p3, 0.0095, 0.0058, 8, 6, dark, brow, {0, 1, 0}, 0.18)
	}

	// 5. Bilateral warm soulful eyes with 13 curved lashes & dual warm+cool catchlights, hemp-braided cheek straps,
	//    12-petal embossed brass bridle rosettes, 40x10 bit rings & CONCAVE VELVETY EARS (Agent 019)!
	hemp_dk := scale_rgb(hemp, 0.76)
	for sx in ([2]f32{-1.0, 1.0}) {
		add_bezier_lock(&m, {sx * 0.131, 0.115, 0.171}, {sx * 0.131, 0.150, 0.196}, {sx * 0.116, 0.146, 0.226}, {sx * 0.106, 0.118, 0.243}, 0.011, 0.006, 20, 10, brow, coat, {0, 1, 0}, 0.12)
		add_sculpted_ellipsoid(&m, {sx * 0.116, 0.098, 0.214}, {0.015, 0.018, 0.028}, sx * 0.16, 16, 32, brow)
		add_sculpted_ellipsoid(&m, {sx * 0.121, 0.098, 0.216}, {0.013, 0.014, 0.022}, sx * 0.16, 20, 40, iris_c)
		add_sculpted_ellipsoid(&m, {sx * 0.131, 0.098, 0.219}, {0.0053, 0.0085, 0.0135}, 0, 18, 36, eye_gl)
		add_sculpted_ellipsoid(&m, {sx * 0.1355, 0.1025, 0.222}, {0.0016, 0.0022, 0.0019}, 0, 9, 16, {0.98, 0.93, 0.81, MAT_GLAZED})
		add_sculpted_ellipsoid(&m, {sx * 0.1354, 0.0960, 0.213}, {0.00085, 0.00082, 0.0011}, 0, 6, 10, {0.70, 0.79, 0.83, MAT_GLAZED})
		// 13 curved dark upper eyelashes per eye (8x6)
		for j in 0 ..= 12 {
			t := f32(j) / 12.0
			A := Vec3{sx * (0.127 + 0.003 * math.sin(math.PI * t)), 0.105 + 0.006 * math.sin(math.PI * t), 0.201 + 0.031 * t}
			B := A + Vec3{sx * 0.005, 0.005, 0.001}
			D := A + Vec3{sx * 0.009, 0.008 - 0.003 * t, 0.004 * t}
			emit_donkey_sweep(&m, A, B, D, {0, 0, 1}, 8, 6, 0.00058, 0.00012, 1.0, dark, dark, true)
		}

		// Curved hemp-braided cheek strap (16 sides, 24-step braid, 8 stitches/edge) + 12-petal embossed rosette!
		cs_pts := [4]Vec3{
			{sx * 0.114, 0.148, 0.088}, {sx * 0.136, 0.092, 0.148},
			{sx * 0.122, 0.048, 0.224}, {sx * 0.106, 0.020, 0.308},
		}
		cs_rad := [4]f32{0.0095, 0.0095, 0.0092, 0.0090}
		add_tube_path(&m, cs_pts[:], cs_rad[:], 16, halter, true)
		for k in 0 ..< 3 {
			add_braided_rope_segment(&m, cs_pts[k], cs_pts[k + 1], 0.0098, 3.0, 24, hemp, hemp_dk)
			T_cs := safe_norm(cs_pts[k + 1] - cs_pts[k], {0, -1, 0})
			X_cs := Vec3{sx, 0, 0}
			E_cs := safe_norm(X_cs - T_cs * mesh_dot(X_cs, T_cs), X_cs)
			W_cs := vec3_cross(T_cs, E_cs)
			for q_s in ([2]f32{-1.0, 1.0}) {
				for n_st in 0 ..< 8 {
					u_st := 0.1875 + 0.089 * f32(n_st)
					F := lerp_vec3(cs_pts[k], cs_pts[k + 1], u_st) + E_cs * 0.0102 + W_cs * (q_s * 0.0038)
					emit_donkey_sweep(
						&m,
						F - T_cs * 0.0026 - E_cs * 0.00065,
						F + E_cs * 0.00125,
						F + T_cs * 0.0026 - E_cs * 0.00065,
						W_cs, 6, 6, 0.00053, 0.00053, 1.0, hemp, hemp, false,
					)
				}
			}
			for u_rv in ([2]f32{0.15, 0.85}) {
				if (k == 0 && u_rv > 0.5) || (k == 1 && u_rv < 0.5) || (k == 2 && u_rv > 0.5) {
					continue
				}
				R_rv := lerp_vec3(cs_pts[k], cs_pts[k + 1], u_rv) + E_cs * 0.0105
				RR_L :: 6
				RR_S :: 12
				rr_rad := Vec3{0.0021, 0.0032, 0.0032}
				s_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{R_rv - W_cs * rr_rad.y, -W_cs, brass, {0.5, 0.0}})
				n_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{R_rv + W_cs * rr_rad.y,  W_cs, brass, {0.5, 1.0}})
				rbase := u32(len(m.verts))
				for ri in 1 ..< RR_L {
					phi := -math.PI * 0.5 + math.PI * f32(ri) / f32(RR_L)
					sy, cy := math.sin(phi), math.cos(phi)
					for sj in 0 ..< RR_S {
						th := math.TAU * f32(sj) / f32(RR_S)
						lx, ly, lz := math.cos(th) * cy, sy, math.sin(th) * cy
						pos := R_rv + E_cs * (lx * rr_rad.x) + W_cs * (ly * rr_rad.y) + T_cs * (lz * rr_rad.z)
						nrm := safe_norm(E_cs * (lx / rr_rad.x) + W_cs * (ly / rr_rad.y) + T_cs * (lz / rr_rad.z), E_cs)
						append(&m.verts, Vertex3D{pos, nrm, brass, {f32(sj) / f32(RR_S), f32(ri) / f32(RR_L)}})
					}
				}
				for sj in 0 ..< RR_S {
					sn := (sj + 1) % RR_S
					emit_indexed_tri_out(&m, s_idx, rbase + u32(sj), rbase + u32(sn), 1e-24)
				}
				for ri in 0 ..< RR_L - 2 {
					r0 := rbase + u32(ri * RR_S)
					r1 := rbase + u32((ri + 1) * RR_S)
					for sj in 0 ..< RR_S {
						sn := (sj + 1) % RR_S
						emit_indexed_tri_out(&m, r0 + u32(sj), r1 + u32(sj), r1 + u32(sn), 1e-24)
						emit_indexed_tri_out(&m, r0 + u32(sj), r1 + u32(sn), r0 + u32(sn), 1e-24)
					}
				}
				last_r := rbase + u32((RR_L - 2) * RR_S)
				for sj in 0 ..< RR_S {
					sn := (sj + 1) % RR_S
					emit_indexed_tri_out(&m, n_idx, last_r + u32(sn), last_r + u32(sj), 1e-24)
				}
			}
		}
		add_sculpted_torus(&m, cs_pts[1], {0, 1, 0}, {0, 0, 1}, 0.012, 0.003, 48, 12, brass)
		add_sculpted_ellipsoid(&m, cs_pts[1], {0.012, 0.011, 0.011}, 0, 12, 24, brass)
		for pj in 0 ..< 12 {
			ang := math.TAU * f32(pj) / 12.0
			add_sculpted_ellipsoid(&m, cs_pts[1] + Vec3{sx * 0.009, 0.009 * math.cos(ang), 0.009 * math.sin(ang)}, {0.0034, 0.00228, 0.00228}, 0, 7, 12, brass)
		}
		add_sculpted_ellipsoid(&m, cs_pts[1] + Vec3{sx * 0.0114, 0, 0}, {0.0021, 0.0042, 0.0042}, 0, 10, 18, brass)

		add_sculpted_torus(&m, {sx * 0.112, 0.020, 0.308}, {0, 1, 0}, {0, 0, 1}, 0.022, 0.0042, 40, 10, brass)
		add_sculpted_ellipsoid(&m, {sx * 0.112, 0.038, 0.296}, {0.007, 0.007, 0.007}, 0, 5, 10, brass)

		// SMOOTH CONCAVE VELVETY DONKEY EARS (16 axial x 24 radial smooth-indexed shell + inner fuzz tufts!)
		ea := Vec3{sx * 0.066, 0.155, 0.072}
		eb := Vec3{sx * 0.114, 0.342, 0.044}
		ec := Vec3{sx * 0.154, 0.482, 0.020}
		ear_u := safe_norm({0.95, -sx * 0.28, 0.0}, {1, 0, 0})

		EA_AX :: 16
		EA_RD :: 24
		eg: [EA_AX + 1][EA_RD]Vec3
		for i in 0 ..= EA_AX {
			t := f32(i) / f32(EA_AX)
			c := (t <= 0.56) ? lerp_vec3(ea, eb, t / 0.56) : lerp_vec3(eb, ec, (t - 0.56) / 0.44)
			w: f32
			if t < 0.25 {
				w = lerp_f32(0.039, 0.049, t / 0.25)
			} else if t < 0.62 {
				w = lerp_f32(0.049, 0.045, (t - 0.25) / 0.37)
			} else {
				w = lerp_f32(0.045, 0.005, (t - 0.62) / 0.38)
			}
			d := w * 0.56
			scoop_env := math.sin(math.PI * t)
			for j in 0 ..< EA_RD {
				a := math.TAU * f32(j) / f32(EA_RD)
				ca, sa := math.cos(a), math.sin(a)
				scoop := 1.28 * math.pow(max(sa, f32(0.0)), 3.0) * scoop_env
				eg[i][j] = c + ear_u * (w * ca) + Vec3{0, 0, d * (sa - scoop)}
			}
		}
		// Delicate 3D velvety inner-ear fuzz locks along concave pinna hollow (5x6 elliptical sweeps, Recipe 017)
		for i in 4 ..< 13 {
			for j in 4 ..< 9 {
				A := (eg[i][j] + eg[i][j + 1]) * 0.5 - Vec3{0, 0, 0.00035}
				h_e := f32(j) - 6.0
				L_e := 0.0065 + 0.001 * f32((i + j) % 3)
				B := A + Vec3{sx * 0.0007, 0.55 * L_e, 0.0034}
				D := A + Vec3{sx * 0.0015 - 0.00055 * h_e, L_e, 0.0026}
				emit_donkey_sweep(&m, A, B, D, {0, 0, 1}, 5, 6, 0.00122, 0.00017, 0.54, mix_rgb(rose, coat, 0.30), mix_rgb(rose, coat, 0.84), true)
			}
		}
		ebase := u32(len(m.verts))
		for i in 0 ..= EA_AX {
			t := f32(i) / f32(EA_AX)
			for j in 0 ..< EA_RD {
				u := eg[i][(j + 1) % EA_RD] - eg[i][(j + EA_RD - 1) % EA_RD]
				v := eg[min(i + 1, EA_AX)][j] - eg[max(i - 1, 0)][j]
				n := safe_norm(-vec3_cross(u, v), {0, 0, 1})
				ang := math.TAU * f32(j) / f32(EA_RD)
				sa := math.sin(ang)
				vc := coat
				if t > 0.80 {
					vc = mix_rgb(coat, dark, (t - 0.80) / 0.20)
				} else if sa > 0.38 {
					inner_t := smoothstep(0.38, 0.82, sa) * math.sin(math.PI * t)
					vc = mix_rgb(coat, (sa > 0.72) ? rose_d : rose, inner_t)
				}
				append(&m.verts, Vertex3D{eg[i][j], n, vc, {f32(j) / f32(EA_RD), t}})
			}
		}
		for i in 0 ..< EA_AX {
			for j in 0 ..< EA_RD {
				jn := (j + 1) % EA_RD
				a := ebase + u32(i * EA_RD + j)
				b := ebase + u32(i * EA_RD + jn)
				c := ebase + u32((i + 1) * EA_RD + jn)
				d := ebase + u32((i + 1) * EA_RD + j)
				cr := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
				if mesh_dot(cr, m.verts[a].normal) >= 0 {
					append(&m.indices, a, b, c, a, c, d)
				} else {
					append(&m.indices, a, c, b, a, d, c)
				}
			}
		}
		tip_p := ec + Vec3{sx * 0.006, 0.012, -0.002}
		for j in 0 ..< EA_RD {
			jn := (j + 1) % EA_RD
			emit_tri_flat_out(&m, eg[EA_AX][j], eg[EA_AX][jn], tip_p, {0, 1, 0}, dark)
		}
	}

	return m
}


// =========================================================================
// 4K. AAA CLOSE-UP 1ST-PERSON HANDS & LAO GU PATCHED INDIGO SCHOLAR CUFFS
//     NATURAL RIGHT-HAND CHIRALITY (+X = SCREEN-LEFT, -X = SCREEN-RIGHT!)
//     - Unified smooth sinusoidal pleated indigo sleeve + folded cream linen cuff
//       + hand-stitched faded-indigo patch & subtle copyist ink smudge
//     - Smooth continuous organic palm/knuckle/phalanx blending (ZERO cylinder seams!)
//     - Warm knuckle & fingertip subsurface blush shading + crisp curved fingernails
//     - EXACT teapot handle grip ({-0.168, 0.112, 0.0}), left y >= 0.007,
//       right y >= 0.001 & saucer guard dist >= 0.102!
// =========================================================================

// Pass-5 Singularity FP hand dermal blush helper: continuous knuckle & thumb warmth strictly inside skin_mask == 1.0.
@(private="file")
z1_fp_blush :: proc(pos: Vec3, is_right: bool) -> f32 {
	blush: f32 = 0.0
	w_k := [3]f32{0.91, 0.76, 0.53}
	if is_right {
		r_fingers := [4][3]Vec3{
			{{-0.202, 0.1400, -0.008}, {-0.185, 0.1410, 0.024}, {-0.157, 0.1400, 0.026}},
			{{-0.202, 0.1205, -0.008}, {-0.187, 0.1210, 0.022}, {-0.161, 0.1205, 0.025}},
			{{-0.202, 0.1010, -0.008}, {-0.186, 0.1010, 0.021}, {-0.161, 0.1010, 0.024}},
			{{-0.202, 0.0815, -0.008}, {-0.181, 0.0820, 0.019}, {-0.156, 0.0820, 0.023}},
		}
		r_rads := [4]f32{0.0100, 0.0102, 0.0096, 0.0085}
		for fi in 0 ..< 4 {
			rad := Vec3{r_rads[fi] * 2.1, r_rads[fi] * 1.65, r_rads[fi] * 2.1}
			for k in 0 ..< 3 {
				blush = max(blush, w_k[k] * z1_ellip_weight(pos, r_fingers[fi][k], rad))
			}
		}
		blush = max(blush, 0.62 * z1_ellip_weight(pos, {-0.177, 0.167, -0.030}, {0.022, 0.021, 0.023}))
	} else {
		l_fingers := [4][3]Vec3{
			{{0.122, 0.080, 0.059}, {0.122, 0.082, 0.104}, {0.109, 0.084, 0.146}},
			{{0.122, 0.062, 0.061}, {0.122, 0.063, 0.108}, {0.108, 0.063, 0.151}},
			{{0.123, 0.044, 0.060}, {0.122, 0.045, 0.105}, {0.109, 0.046, 0.146}},
			{{0.125, 0.032, 0.057}, {0.124, 0.036, 0.098}, {0.112, 0.041, 0.137}},
		}
		l_rads := [4]f32{0.0094, 0.0096, 0.0090, 0.0080}
		for fi in 0 ..< 4 {
			rad := Vec3{l_rads[fi] * 2.1, l_rads[fi] * 1.65, l_rads[fi] * 2.1}
			for k in 0 ..< 3 {
				blush = max(blush, w_k[k] * z1_ellip_weight(pos, l_fingers[fi][k], rad))
			}
		}
		blush = max(blush, 0.62 * z1_ellip_weight(pos, {0.104, 0.091, 0.017}, {0.022, 0.021, 0.023}))
	}
	return blush
}

// Unified smooth-indexed flared indigo scholar sleeve mouth wrapping a pleated ivory-linen inner cuff,
// gold-and-indigo cuff embroidery trim, integrated hand-stitched patch & right-cuff copyist ink smudge!
@(private="file")
add_fp_laogu_sleeve_cuff :: proc(m: ^Mesh_Data, elbow, cuff, wrist: Vec3, is_right: bool) {
	indigo    := Vec4{0.125, 0.205, 0.325, MAT_MATTE}
	ind_ridge := Vec4{0.185, 0.285, 0.415, MAT_MATTE}
	ind_seam  := Vec4{0.075, 0.115, 0.185, MAT_MATTE}
	gold_emb  := Vec4{0.855, 0.655, 0.305, MAT_MATTE}
	patch_c   := Vec4{0.215, 0.315, 0.415, MAT_MATTE}
	stitch_c  := Vec4{0.78, 0.71, 0.54, MAT_MATTE}
	linen_rdg := Vec4{0.965, 0.915, 0.805, MAT_MATTE}
	linen_val := Vec4{0.665, 0.575, 0.445, MAT_MATTE}
	ink_stain := Vec4{0.14, 0.19, 0.25, MAT_MATTE}

	d := cuff - elbow
	s := wrist - cuff
	T := safe_norm(s, {0, 0, 1})
	U := safe_norm(vec3_cross({0, 1, 0}, T), {1, 0, 0})
	V := vec3_cross(T, U)

	// 22 continuous stations: forearm -> flared indigo mouth -> rolled pocket return -> 16-pleat ivory linen -> tapered wrist tuck
	N_ST :: 22
	st_rows := [N_ST][4]f32{
		{0.00, 0.112, 0.104, 0.0035}, {0.25, 0.104, 0.096, 0.0030},
		{0.50, 0.094, 0.087, 0.0028}, {0.68, 0.090, 0.083, 0.0026},
		{0.76, 0.095, 0.088, 0.0024}, {0.84, 0.086, 0.080, 0.0020},
		{0.92, 0.089, 0.083, 0.0022}, {1.00, 0.082, 0.076, 0.0020},
		{1.18, 0.076, 0.071, 0.0018}, {1.34, 0.070, 0.065, 0.0015},
		{1.46, 0.071, 0.066, 0.0016}, {1.535, 0.073, 0.068, 0.0014},
		{1.575, 0.071, 0.066, 0.0010}, {1.590, 0.066, 0.061, 0.0006},
		{1.570, 0.060, 0.055, 0.0004}, {1.520, 0.056, 0.051, 0.0003},
		{1.650, 0.054, 0.049, 0.0018}, {1.755, 0.052, 0.047, 0.0022},
		{1.825, 0.049, 0.044, 0.0018}, {1.860, 0.045, 0.041, 0.0011},
		{1.845, 0.039, 0.037, 0.0005}, {1.790, 0.034, 0.032, 0.0000},
	}

	xs, st_t, st_rx, st_ry, st_amp: [N_ST]f32
	mt, mrx, mry, mamp: [N_ST]f32
	for k in 0 ..< N_ST {
		xs[k]     = f32(k)
		st_t[k]   = st_rows[k][0]
		st_rx[k]  = st_rows[k][1]
		st_ry[k]  = st_rows[k][2]
		st_amp[k] = st_rows[k][3]
	}
	z1_monotone_slopes(xs[:], st_t[:],   mt[:])
	z1_monotone_slopes(xs[:], st_rx[:],  mrx[:])
	z1_monotone_slopes(xs[:], st_ry[:],  mry[:])
	z1_monotone_slopes(xs[:], st_amp[:], mamp[:])

	N_ANG :: 240
	SUB   :: 6
	R     :: (N_ST - 1) * SUB // 126 axial rings (Pass-5 homespun weave + 20-pleat cuff, calibrated for 75k/hand!)

	ca_tab, sa_tab: [N_ANG]f32
	for j in 0 ..< N_ANG {
		a := math.TAU * f32(j) / f32(N_ANG)
		ca_tab[j] = math.cos(a)
		sa_tab[j] = math.sin(a)
	}

	g := make([][N_ANG]Vec3, R + 1)
	defer delete(g)
	col := make([][N_ANG]Vec4, R + 1)
	defer delete(col)

	floor_y: f32 = is_right ? 0.001 : 0.007
	patch_j0 := is_right ? 28 : 33

	for i in 0 ..= R {
		k := min(i / SUB, N_ST - 2)
		v := f32(i - SUB * k) / f32(SUB)
		r_f := f32(i) / f32(SUB)
		t   := z1_hermite_seg(st_t[k],   st_t[k + 1],   mt[k],   mt[k + 1],   1.0, v)
		x   := z1_hermite_seg(st_rx[k],  st_rx[k + 1],  mrx[k],  mrx[k + 1],  1.0, v)
		y   := z1_hermite_seg(st_ry[k],  st_ry[k + 1],  mry[k],  mry[k + 1],  1.0, v)
		amp := max(f32(0.0), z1_hermite_seg(st_amp[k], st_amp[k + 1], mamp[k], mamp[k + 1], 1.0, v))
		ctr := (t <= 1.0) ? (elbow + d * t) : (cuff + s * (t - 1.0))

		F_pleat := smoothstep(14.0, 16.0, r_f)
		flare_hi := smoothstep(9.0, 11.2, r_f) * (1.0 - smoothstep(12.2, 13.8, r_f))
		deep_pl := smoothstep(15.2, 16.4, r_f) * (1.0 - smoothstep(18.4, 19.6, r_f))
		W_wv := smoothstep(3.0, 5.0, r_f) * (1.0 - smoothstep(11.8, 13.0, r_f))

		for j in 0 ..< N_ANG {
			a := math.TAU * f32(j) / f32(N_ANG)
			j_eq := (j * 2) / 3
			w := math.sin(7.0 * a + 2.4 * t + 0.32 * math.sin(3.0 * a))
			h := amp * (w + 0.36 * math.sin(13.0 * a - 3.2 * t) + 0.14 * math.sin(19.0 * a + 4.0 * t))

			// 20-pleat ivory-linen harmonic waves emerging cleanly from inside the flared indigo mouth (Agent 010)
			q_pl := 20.0 * a + 0.38 * math.sin(4.0 * a) + 1.7 * (t - 1.65)
			P_pl := 0.80 * math.cos(q_pl) + 0.20 * math.cos(2.0 * q_pl)
			h = lerp_f32(h, amp * (1.0 + 0.32 * deep_pl) * P_pl, F_pleat)

			c: Vec4
			if r_f < 14.95 {
				c = mix_rgb(indigo, ind_ridge, clamp(0.32 + 0.27 * w + 0.18 * flare_hi, f32(0.0), f32(1.0)))
				// 48 diagonal warp + 32 counter-weft homespun indigo cloth micro-ridges (Agent 010)
				warp := math.cos(48.0 * a + 5.20 * r_f + 0.23 * math.sin(7.0 * a))
				weft := math.cos(32.0 * a - 3.60 * r_f)
				h += W_wv * (0.000115 * warp + 0.000045 * weft)
				c = mix_rgb(c, ind_ridge, 0.055 * W_wv * (1.0 + warp))
				// Two staggered 40-stitch gold-and-ivory silk brocade cuff courses along flared indigo mouth
				if r_f >= 9.4 && r_f <= 12.1 {
					for row in 0 ..< 2 {
						b_em := (r_f - (10.38 + 0.55 * f32(row)) - 0.035 * math.sin(8.0 * a)) / 0.145
						band := math.exp(-(b_em * b_em))
						dash := smoothstep(-0.42, 0.34, math.cos(40.0 * a + math.PI * f32(row)))
						h += band * (0.00019 + 0.00049 * dash)
						c = mix_rgb(mix_rgb(c, ind_seam, 0.52 * band), (row == 0) ? gold_emb : linen_rdg, band * dash)
					}
				}
				if r_f > 13.0 {
					c = mix_rgb(c, ind_seam, smoothstep(13.0, 14.1, r_f))
				}
			} else {
				// Pleated ivory-linen inner cuff lining with sunlit crest / warm shadow valley modulation
				pleat_t := clamp((P_pl + 1.0) * 0.5, f32(0.0), f32(1.0))
				c = mix_rgb(linen_val, linen_rdg, pleat_t)
				if r_f < 16.2 {
					c = mix_rgb(c, linen_val, (1.0 - smoothstep(15.0, 16.2, r_f)) * 0.48)
				}
				if r_f > 19.2 {
					c = mix_rgb(c, linen_val, smoothstep(19.2, 20.8, r_f) * 0.62)
				}
				// Crisp hand-stitched linen cuff hem groove & interrupted running stitches near folded rim
				if r_f >= 17.75 && r_f <= 18.75 {
					b_s := (r_f - 18.25) * 4.0 - 0.17 * math.sin(5.0 * a)
					seam := math.exp(-(b_s / 0.69) * (b_s / 0.69))
					h -= 0.00020 * seam
					c = mix_rgb(c, linen_val, 0.30 * seam)
					if (j_eq % 5 == 0) || (j_eq % 5 == 1) {
						bh := (b_s - 0.13 * math.sin(17.0 * a)) / 0.58
						H_st := math.exp(-(bh * bh))
						h += 0.00042 * H_st
						c = mix_rgb(c, stitch_c, 0.85 * H_st)
					}
				}
				// Poet-copyist dual-droplet ink smudge + thumb-facing ink wick stain on right inner linen cuff (Agent 010)
				if is_right && r_f >= 15.0 && r_f <= 19.4 {
					A_ink := (a - 1.70) / 0.155
					B_ink := (t - 1.72) / 0.074
					I_ink := math.exp(-((A_ink + 0.29 * B_ink) * (A_ink + 0.29 * B_ink))) * math.exp(-(B_ink * B_ink))
					A2 := (a - 1.865) / 0.051
					B2 := (t - 1.755) / 0.028
					c = mix_rgb(c, ink_stain, 0.28 * I_ink + 0.095 * math.exp(-(A2 * A2)) * math.exp(-(B2 * B2)))
					ai := (a - 1.48) / 0.105
					bi := (t - 1.795) / 0.036
					c = mix_rgb(c, ink_stain, 0.24 * math.exp(-((ai + 0.38 * bi) * (ai + 0.38 * bi) + bi * bi)) * (0.88 + 0.12 * math.cos(q_pl)))
				}
			}

			// Integrated faded-indigo copyist cloth patch with hand-stitched cream hemp border
			u_p := j_eq - patch_j0
			b_p := (i * 5) / 6 - 35
			if u_p >= 0 && u_p <= 19 && b_p >= 0 && b_p <= 10 {
				edge := min(min(u_p, 19 - u_p), min(b_p, 10 - b_p))
				du_s := f32(u_p - 12) * (11.0 / 19.0)
				db_s := f32(b_p - 6) * (8.0 / 10.0)
				c = mix_rgb(patch_c, ink_stain, 0.34 * math.exp(-0.15 * (du_s * du_s + db_s * db_s)))
				h += 0.00070 * f32(min(edge, 2))
				if edge == 0 {
					c = scale_rgb(patch_c, 0.82)
				}
				if edge == 1 && (u_p + b_p) % 2 == 0 {
					c = stitch_c
					h += 0.00055
				}
			}
			c.w = MAT_MATTE

			p := ctr + U * ((x + h) * ca_tab[j]) + V * ((y + h) * sa_tab[j])
			p.y = max(p.y, floor_y)
			g[i][j] = p
			col[i][j] = c
		}
	}

	sb := u32(len(m.verts))
	for i in 0 ..= R {
		r_f := f32(i) / f32(SUB)
		pocket_ao := (r_f >= 13.2 && r_f <= 16.4) ? (0.18 * math.exp(-((r_f - 14.85) / 0.85) * ((r_f - 14.85) / 0.85))) : f32(0.0)
		for j in 0 ..< N_ANG {
			da := g[i][(j + 1) % N_ANG] - g[i][(j + N_ANG - 1) % N_ANG]
			di := g[min(i + 1, R)][j] - g[max(i - 1, 0)][j]
			// Analytic tangent cross naturally points outward on outer sleeve AND inward on inner cuff pocket returns
			n := safe_norm(vec3_cross(da, di), U)
			vc := char_ao(col[i][j], pocket_ao, 0.22 * n.y)
			vc.w = MAT_MATTE
			append(&m.verts, Vertex3D{g[i][j], n, vc, {f32(j) / f32(N_ANG), f32(i) / f32(R)}})
		}
	}
	for i in 0 ..< R {
		for j in 0 ..< N_ANG {
			l := (j + 1) % N_ANG
			a := sb + u32(i * N_ANG + j)
			b := sb + u32(i * N_ANG + l)
			c := sb + u32((i + 1) * N_ANG + l)
			d := sb + u32((i + 1) * N_ANG + j)
			cr0 := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
			if mesh_dot(cr0, cr0) > 1e-16 {
				nd0 := mesh_dot(cr0, m.verts[a].normal + m.verts[b].normal + m.verts[c].normal)
				if nd0 > 0 {
					append(&m.indices, a, b, c)
				} else if nd0 < 0 {
					append(&m.indices, a, c, b)
				}
			}
			cr1 := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[d].pos - m.verts[a].pos)
			if mesh_dot(cr1, cr1) > 1e-16 {
				nd1 := mesh_dot(cr1, m.verts[a].normal + m.verts[c].normal + m.verts[d].normal)
				if nd1 > 0 {
					append(&m.indices, a, c, d)
				} else if nd1 < 0 {
					append(&m.indices, a, d, c)
				}
			}
		}
	}
}

// AAA close-up smooth-indexed 3-phalanx articulated finger / 2-phalanx thumb (32 radial sectors):
// continuous organic knuckle/phalanx blending, transverse knuckle skin-fold ridges & raised lips,
// z1_skin dermal blush harmony, 5-ring hemispherical tip & crisp 28x20 curved conformal fingernail!
@(private="file")
add_fp_articulated_digit :: proc(
	m: ^Mesh_Data,
	pts_in: []Vec3,
	base_r: f32,
	aspect: f32,
	dorsal_hint: Vec3,
	tone_scale: f32,
	is_thumb: bool,
	cup_guard_radius := f32(0.0), // >0 enforces cup XZ clearance around {0, y, 0.12} + saucer dist >= 0.102
	handle_guard := false,        // true enforces teapot -X handle clearance around {-0.168, 0.112, 0.0}
) {
	n_ctrl := len(pts_in)
	if n_ctrl < 3 || n_ctrl > 4 {
		return
	}
	is_right_hand := (cup_guard_radius <= 0.0)
	y_floor: f32 = is_right_hand ? 0.001 : 0.007

	ctrl: [4]Vec3
	for i in 0 ..< n_ctrl {
		ctrl[i] = pts_in[i]
	}

	S_LEN   :: 32
	n_steps := is_thumb ? 24 : 32
	segs_r  :: 36

	tans: [4]Vec3
	for i in 0 ..< n_ctrl {
		if i == 0 {
			tans[i] = ctrl[1] - ctrl[0]
		} else if i == n_ctrl - 1 {
			tans[i] = ctrl[n_ctrl - 1] - ctrl[n_ctrl - 2]
		} else {
			tans[i] = (ctrl[i + 1] - ctrl[i - 1]) * 0.46
		}
	}

	eval_digit_c :: proc(ctrl, tans: [4]Vec3, n_ctrl: int, s_param: f32) -> Vec3 {
		max_s := f32(n_ctrl - 1)
		sp := clamp(s_param, f32(0.0), max_s)
		seg := min(int(sp), n_ctrl - 2)
		t := sp - f32(seg)
		t2 := t * t
		t3 := t2 * t
		a, b := ctrl[seg], ctrl[seg + 1]
		da, db := tans[seg], tans[seg + 1]
		return a * (2.0 * t3 - 3.0 * t2 + 1.0) +
			da * (t3 - 2.0 * t2 + t) +
			b * (-2.0 * t3 + 3.0 * t2) +
			db * (t3 - t2)
	}

	eval_digit_r :: proc(s_param: f32, base_r: f32, is_thumb: bool) -> f32 {
		root_flare := 0.09 * math.exp(-36.0 * s_param * s_param)
		if is_thumb {
			u := clamp(s_param / 2.0, f32(0.0), f32(1.0))
			kn := math.exp(-24.0 * (s_param - 1.0) * (s_param - 1.0))
			return base_r * (1.06 + root_flare - 0.30 * u + 0.075 * kn)
		}
		u := clamp(s_param / 3.0, f32(0.0), f32(1.0))
		kn1 := math.exp(-26.0 * (s_param - 1.0) * (s_param - 1.0))
		kn2 := math.exp(-28.0 * (s_param - 2.0) * (s_param - 2.0))
		return base_r * (1.04 + root_flare - 0.32 * u + 0.085 * kn1 + 0.055 * kn2)
	}

	guard_surf_pt :: proc(p_in: Vec3, cup_r: f32, h_guard, thumb: bool, yf: f32) -> Vec3 {
		p := p_in
		if cup_r > 0.0 {
			dx := p.x
			dz := p.z - 0.120
			dist := math.sqrt(dx * dx + dz * dz)
			min_d := cup_r + 0.0008
			if dist < min_d && dist > 1e-5 {
				push := min_d / dist
				p.x = dx * push
				p.z = 0.120 + dz * push
			}
			if dist < 0.114 {
				saucer_w := 1.0 - smoothstep(0.102, 0.114, dist)
				p.y = max(p.y, lerp_f32(p.y, 0.036, saucer_w))
			}
		}
		if h_guard && !thumb {
			best_d2: f32 = 1e9
			best_hp: Vec3
			best_hr: f32 = 0.013
			for hi in 0 ..= 20 {
				hu := f32(hi) / 20.0
				hp := cubic_bezier({-0.092, 0.156, 0}, {-0.196, 0.190, 0}, {-0.198, 0.036, 0}, {-0.090, 0.050, 0}, hu)
				cc := math.cos(math.PI * (hu - 0.5))
				hr := 0.0125 + 0.0038 * (1.0 - cc * cc)
				dv := p - hp
				d2 := mesh_dot(dv, dv)
				if d2 < best_d2 {
					best_d2 = d2
					best_hp = hp
					best_hr = hr
				}
			}
			dist := math.sqrt(best_d2)
			min_d := best_hr + 0.0005
			if dist < min_d && dist > 1e-5 {
				p = best_hp + (p - best_hp) * (min_d / dist)
			}
		}
		p.y = max(p.y, yf)
		return p
	}

	ctrs: [S_LEN + 1]Vec3
	rads: [S_LEN + 1]f32
	for i in 0 ..= n_steps {
		sp := f32(i) / f32(n_steps) * f32(n_ctrl - 1)
		c := eval_digit_c(ctrl, tans, n_ctrl, sp)
		r := eval_digit_r(sp, base_r, is_thumb)
		if cup_guard_radius > 0.0 && i > 0 {
			dx := c.x
			dz := c.z - 0.120
			dist := math.sqrt(dx * dx + dz * dz)
			min_d := cup_guard_radius + r + 0.0010
			if dist < min_d && dist > 1e-5 {
				push := min_d / dist
				c.x = dx * push
				c.z = 0.120 + dz * push
			}
			if dist < 0.114 + r {
				saucer_w := 1.0 - smoothstep(0.102 + r, 0.114 + r, dist)
				c.y = max(c.y, lerp_f32(c.y, 0.036 + r, saucer_w))
			}
		}
		if handle_guard && i > 0 && !is_thumb {
			best_d2: f32 = 1e9
			best_hp: Vec3
			best_hr: f32 = 0.013
			for hi in 0 ..= 20 {
				hu := f32(hi) / 20.0
				hp := cubic_bezier({-0.092, 0.156, 0}, {-0.196, 0.190, 0}, {-0.198, 0.036, 0}, {-0.090, 0.050, 0}, hu)
				cc := math.cos(math.PI * (hu - 0.5))
				hr := 0.0125 + 0.0038 * (1.0 - cc * cc)
				dv := c - hp
				d2 := mesh_dot(dv, dv)
				if d2 < best_d2 {
					best_d2 = d2
					best_hp = hp
					best_hr = hr
				}
			}
			dist := math.sqrt(best_d2)
			min_d := best_hr + r + 0.0005
			if dist < min_d && dist > 1e-5 {
				c = best_hp + (c - best_hp) * (min_d / dist)
			}
		}
		ctrs[i] = c
		rads[i] = r
	}

	t0 := safe_norm(ctrs[1] - ctrs[0], {0, 0, 1})
	n_proj := dorsal_hint - t0 * mesh_dot(dorsal_hint, t0)
	if mesh_dot(n_proj, n_proj) < 1e-5 {
		alt := (abs(t0.y) < 0.8) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		n_proj = alt - t0 * mesh_dot(alt, t0)
	}
	N_ax := safe_norm(n_proj, {0, 1, 0})
	B_ax := safe_norm(vec3_cross(t0, N_ax), {1, 0, 0})

	skin_base  := Vec4{0.785 * tone_scale, 0.560 * tone_scale, 0.402 * tone_scale, MAT_MATTE}
	skin_shaft := Vec4{0.835 * tone_scale, 0.610 * tone_scale, 0.440 * tone_scale, MAT_MATTE}
	skin_knuck := Vec4{0.905 * tone_scale, 0.624 * tone_scale, 0.457 * tone_scale, MAT_MATTE}
	skin_pad   := Vec4{0.895 * tone_scale, 0.578 * tone_scale, 0.425 * tone_scale, MAT_MATTE}
	skin_crea  := Vec4{0.695 * tone_scale, 0.468 * tone_scale, 0.342 * tone_scale, MAT_MATTE}
	rose_blush := Vec4{0.933 * tone_scale, 0.598 * tone_scale, 0.441 * tone_scale, MAT_MATTE}
	nail_lun   := Vec4{0.945 * tone_scale, 0.820 * tone_scale, 0.720 * tone_scale, MAT_MATTE}
	nail_bed   := Vec4{0.925 * tone_scale, 0.729 * tone_scale, 0.622 * tone_scale, MAT_MATTE}
	nail_tip   := Vec4{0.958 * tone_scale, 0.841 * tone_scale, 0.728 * tone_scale, MAT_MATTE}

	t_arr: [S_LEN + 1]Vec3
	n_arr: [S_LEN + 1]Vec3
	b_arr: [S_LEN + 1]Vec3
	for i in 0 ..= n_steps {
		tg: Vec3
		if i == 0 {
			tg = safe_norm(ctrs[1] - ctrs[0], t0)
		} else if i == n_steps {
			tg = safe_norm(ctrs[n_steps] - ctrs[n_steps - 1], t0)
		} else {
			tg = safe_norm(ctrs[i + 1] - ctrs[i - 1], t0)
		}
		if i > 0 {
			np := N_ax - tg * mesh_dot(N_ax, tg)
			if mesh_dot(np, np) > 1e-6 {
				N_ax = safe_norm(np, N_ax)
			}
			B_ax = safe_norm(vec3_cross(tg, N_ax), B_ax)
		}
		t_arr[i] = tg
		n_arr[i] = N_ax
		b_arr[i] = B_ax
	}

	SUB_D      :: 5
	S_LEN_FINE :: 160
	fine_steps := SUB_D * n_steps
	f_ctrs: [S_LEN_FINE + 1]Vec3
	f_rads: [S_LEN_FINE + 1]f32
	f_n_ax: [S_LEN_FINE + 1]Vec3
	f_b_ax: [S_LEN_FINE + 1]Vec3
	for k in 0 ..= fine_steps {
		i := min(k / SUB_D, n_steps - 1)
		f := f32(k - SUB_D * i) / f32(SUB_D)
		c_f := lerp_vec3(ctrs[i], ctrs[i + 1], f)
		r_f := lerp_f32(rads[i], rads[i + 1], f)
		tf := safe_norm(lerp_vec3(t_arr[i], t_arr[i + 1], f), t_arr[i])
		nf := safe_norm(lerp_vec3(n_arr[i], n_arr[i + 1], f), n_arr[i])
		nf = safe_norm(nf - tf * mesh_dot(nf, tf), nf)
		bf := safe_norm(vec3_cross(tf, nf), b_arr[i])
		f_ctrs[k] = c_f
		f_rads[k] = r_f
		f_n_ax[k] = nf
		f_b_ax[k] = bf
	}
	if is_thumb {
		r_copy := f_rads
		for k in 1 ..< fine_steps {
			sp := f32(k) * f32(n_ctrl - 1) / f32(fine_steps)
			if sp > 0.0 && sp < 0.60 {
				W_tw := math.sin(math.PI * sp / 0.60)
				W_tw = W_tw * W_tw
				r_avg := (r_copy[k - 1] + 2.0 * r_copy[k] + r_copy[k + 1]) * 0.25
				red := min(W_tw * max(f32(0.0), r_copy[k] - r_avg), f32(0.00035))
				f_rads[k] = r_copy[k] - red
			}
		}
	}

	rings := make([][segs_r]Vec3, fine_steps + 1)
	defer delete(rings)
	nrms := make([][segs_r]Vec3, fine_steps + 1)
	defer delete(nrms)
	cols := make([][segs_r]Vec4, fine_steps + 1)
	defer delete(cols)
	gauss :: proc(x: f32) -> f32 { return math.exp(-(x * x)) }

	ca_r, sa_r: [segs_r]f32
	for j in 0 ..< segs_r {
		a := math.TAU * f32(j) / f32(segs_r)
		ca_r[j] = math.cos(a)
		sa_r[j] = math.sin(a)
	}

	for k in 0 ..= fine_steps {
		sp := f32(k) * f32(n_ctrl - 1) / f32(fine_steps)
		u := f32(k) / f32(fine_steps)
		r := f_rads[k]
		Nf := f_n_ax[k]
		Bf := f_b_ax[k]

		k_j: f32 = math.exp(-26.0 * (sp - 1.0) * (sp - 1.0))
		if !is_thumb {
			k_j += 0.80 * math.exp(-28.0 * (sp - 2.0) * (sp - 2.0))
		}

		for j in 0 ..< segs_r {
			a := math.TAU * f32(j) / f32(segs_r)
			ca, sa := ca_r[j], sa_r[j]
			sq_bev := 1.0 - 0.018 * math.cos(4.0 * a)
			kn_lift := 1.0 + 0.066 * k_j * max(ca, f32(0.0)) - 0.048 * k_j * max(-ca, f32(0.0)) * max(-ca, f32(0.0))

			// Pass-5 transverse dorsal skin-fold creases across ALL 3 joints of ALL 5 elder fingers + soft knuckle pads (Agent 009)!
			D_dors := smoothstep(0.38, 0.93, ca)
			centers := is_thumb ? [3]f32{0.105, 0.475, 1.0} : [3]f32{0.115, 1.0, 2.0}
			K_max: f32 = 0.0
			F_sum: f32 = 0.0
			lip_sum: f32 = 0.0
			for q_j in 0 ..< 3 {
				dj := sp - centers[q_j] - 0.026 * sa * sa - 0.009 * sa
				Kj := gauss(dj / 0.152)
				if Kj > K_max { K_max = Kj }
				Fj := D_dors * (0.68 * gauss((dj + 0.052) / 0.023) + gauss(dj / 0.021) + 0.53 * gauss((dj - 0.049) / 0.025))
				F_sum += Fj
				lip_sum += D_dors * (gauss((dj + 0.079) / 0.032) + 0.76 * gauss((dj - 0.078) / 0.033))
			}
			fold_cut := min(f32(0.00021), f32(0.000165) * F_sum)
			r_eff := max(r - fold_cut + 0.000105 * lip_sum + 0.00034 * D_dors * K_max, f32(0.002))

			off := Nf * (r_eff * ca * sq_bev * kn_lift) + Bf * (r_eff * aspect * sa * sq_bev)
			p := f_ctrs[k] + off
			if k > 0 {
				p = guard_surf_pt(p, cup_guard_radius, handle_guard, is_thumb, y_floor)
			} else {
				p.y = max(p.y, y_floor)
			}
			rings[k][j] = p
			nrms[k][j] = safe_norm(Nf * ca + Bf * (sa / max(aspect, 0.3)), off)

			vc := mix_rgb(skin_base, skin_shaft, smoothstep(0.0, 0.25, u))
			vc = mix_rgb(vc, skin_knuck, clamp(k_j * max(ca, f32(0.0)) * 0.85, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, skin_crea, clamp(k_j * max(-ca, f32(0.0)) * 0.55, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, skin_pad, clamp(0.38 * max(-ca, f32(0.0)) + 0.52 * u * u, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, skin_crea, min(f32(0.26), f32(0.21) * F_sum))
			vc = mix_rgb(vc, rose_blush, clamp(0.105 * D_dors * K_max + 0.085 * smoothstep(0.78, 1.0, u), f32(0.0), f32(1.0)))
			cols[k][j] = vc
		}
	}

	for k in 0 ..= fine_steps {
		for j in 0 ..< segs_r {
			da := rings[k][(j + 1) % segs_r] - rings[k][(j + segs_r - 1) % segs_r]
			ds := rings[min(k + 1, fine_steps)][j] - rings[max(k - 1, 0)][j]
			n := safe_norm(vec3_cross(da, ds), nrms[k][j])
			if mesh_dot(n, nrms[k][j]) < 0 {
				n = -n
			}
			nrms[k][j] = n
		}
	}
	if is_thumb {
		n_copy := make([][segs_r]Vec3, fine_steps + 1)
		defer delete(n_copy)
		copy(n_copy, nrms)
		for k in 1 ..< fine_steps {
			sp := f32(k) * f32(n_ctrl - 1) / f32(fine_steps)
			if sp > 0.0 && sp < 0.60 {
				W_tw := math.sin(math.PI * sp / 0.60)
				W_tw = W_tw * W_tw
				for j in 0 ..< segs_r {
					n_adj := safe_norm(n_copy[k - 1][j] + n_copy[k + 1][j], n_copy[k][j])
					nrms[k][j] = safe_norm(lerp_vec3(n_copy[k][j], n_adj, 0.28 * W_tw), n_copy[k][j])
				}
			}
		}
	}
	for k in 0 ..= fine_steps {
		for j in 0 ..< segs_r {
			up_sh := lerp_f32(0.90, 1.02, clamp(nrms[k][j].y * 0.5 + 0.5, f32(0.0), f32(1.0)))
			bl := z1_fp_blush(rings[k][j], is_right_hand)
			cols[k][j] = z1_skin(scale_rgb(cols[k][j], up_sh), bl, 0.0)
		}
	}

	db := u32(len(m.verts))
	for k in 0 ..= fine_steps {
		for j in 0 ..< segs_r {
			append(&m.verts, Vertex3D{rings[k][j], nrms[k][j], cols[k][j], {f32(j) / f32(segs_r), f32(k) / f32(fine_steps)}})
		}
	}
	for k in 0 ..< fine_steps {
		for j in 0 ..< segs_r {
			jn := (j + 1) % segs_r
			a := db + u32(k * segs_r + j)
			b := db + u32(k * segs_r + jn)
			c := db + u32((k + 1) * segs_r + jn)
			d := db + u32((k + 1) * segs_r + j)
			emit_indexed_tri_out(m, a, b, c, 1e-20)
			emit_indexed_tri_out(m, a, c, d, 1e-20)
		}
	}

	root_col := z1_skin(skin_base, z1_fp_blush(f_ctrs[0], is_right_hand), 0.0)
	for j in 0 ..< segs_r {
		jn := (j + 1) % segs_r
		emit_tri_flat_out(m, f_ctrs[0], rings[0][jn], rings[0][j], -t_arr[0], root_col)
	}

	// Smooth 5-ring hemispherical fingertip dome sharing exact boundary ring + vessel/floor re-guards
	tip_c := f_ctrs[fine_steps]
	tip_t := t_arr[n_steps]
	tip_r := f_rads[fine_steps]
	prev_row := db + u32(fine_steps * segs_r)
	for hi in 1 ..= 5 {
		q := f32(hi) * (math.PI * 0.5 / 6.0)
		cq, sq := math.cos(q), math.sin(q)
		curr_row := u32(len(m.verts))
		for j in 0 ..< segs_r {
			off_end := rings[fine_steps][j] - tip_c
			p := guard_surf_pt(tip_c + tip_t * (tip_r * 0.92 * sq) + off_end * cq, cup_guard_radius, handle_guard, is_thumb, y_floor)
			n := safe_norm(nrms[fine_steps][j] * cq + tip_t * sq, tip_t)
			vc := mix_rgb(cols[fine_steps][j], mix_rgb(skin_pad, rose_blush, 0.10 * sq), sq)
			append(&m.verts, Vertex3D{p, n, z1_skin(vc, max(z1_fp_blush(p, is_right_hand), 0.32 * sq), 0.0), {f32(j) / f32(segs_r), 1.0}})
		}
		for j in 0 ..< segs_r {
			jn := (j + 1) % segs_r
			a := prev_row + u32(j)
			b := prev_row + u32(jn)
			c := curr_row + u32(jn)
			d := curr_row + u32(j)
			emit_indexed_tri_out(m, a, b, c, 1e-20)
			emit_indexed_tri_out(m, a, c, d, 1e-20)
		}
		prev_row = curr_row
	}
	pole_p := guard_surf_pt(tip_c + tip_t * (tip_r * 0.94), cup_guard_radius, handle_guard, is_thumb, y_floor)
	pole_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{pole_p, tip_t, z1_skin(mix_rgb(skin_pad, rose_blush, 0.10), 0.35, 0.0), {0.5, 1.0}})
	for j in 0 ..< segs_r {
		jn := (j + 1) % segs_r
		a := prev_row + u32(j)
		b := prev_row + u32(jn)
		emit_indexed_tri_out(m, a, b, pole_idx, 1e-20)
	}

	// Crisp 36x24 directly indexed curved translucent-gradient fingernail with crescent lunula & vessel/floor guards (Agent 009)!
	NU_N :: 36
	NV_N :: 24
	ng: [NU_N + 1][NV_N + 1]Vec3
	nn: [NU_N + 1][NV_N + 1]Vec3
	i_start := is_thumb ? (n_steps - 6) : (n_steps - 8)
	nail_half_ang: f32 = is_thumb ? 0.68 : 0.62
	for iu in 0 ..= NU_N {
		u := f32(iu) / f32(NU_N)
		w_env := math.sqrt(max(1.0 - 0.56 * math.pow(2.0 * u - 1.0, 4.0), f32(0.10)))
		for iv in 0 ..= NV_N {
			v := f32(iv) / f32(NV_N)
			x := 2.0 * v - 1.0
			fi := lerp_f32(f32(i_start) + 1.0 + 0.32 * x * x, f32(n_steps) - 0.22 - 0.54 * x * x, u)
			i0 := clamp(int(fi), 0, n_steps - 1)
			i1 := min(i0 + 1, n_steps)
			frac := clamp(fi - f32(i0), f32(0.0), f32(1.0))
			c_loc := lerp_vec3(ctrs[i0], ctrs[i1], frac)
			r_loc := lerp_f32(rads[i0], rads[i1], frac)
			nl := safe_norm(lerp_vec3(n_arr[i0], n_arr[i1], frac), n_arr[n_steps])
			bl := safe_norm(lerp_vec3(b_arr[i0], b_arr[i1], frac), b_arr[n_steps])
			ang := nail_half_ang * x * w_env
			ca, sa := math.cos(ang), math.sin(ang)
			nrm_d := safe_norm(nl * ca + bl * (sa / max(aspect, 0.3)), nl)
			lift := 0.00025 + 0.00046 * math.sin(math.PI * u) * (1.0 - x * x) + 0.00013 * gauss((u - 0.895) / 0.087)
			p := guard_surf_pt(c_loc + nl * (r_loc * ca) + bl * (r_loc * aspect * sa) + nrm_d * lift, cup_guard_radius, handle_guard, is_thumb, y_floor)
			ng[iu][iv] = p
			nn[iu][iv] = nrm_d
		}
	}
	nb := u32(len(m.verts))
	for iu in 0 ..= NU_N {
		u := f32(iu) / f32(NU_N)
		for iv in 0 ..= NV_N {
			v := f32(iv) / f32(NV_N)
			x := 2.0 * v - 1.0
			dv := ng[iu][min(iv + 1, NV_N)] - ng[iu][max(iv - 1, 0)]
			du := ng[min(iu + 1, NU_N)][iv] - ng[max(iu - 1, 0)][iv]
			nv := safe_norm(vec3_cross(dv, du), nn[iu][iv])
			if mesh_dot(nv, nn[iu][iv]) < 0 { nv = -nv }
			L_lun := 1.0 - smoothstep(0.145, 0.205, u + 0.158 * x * x)
			nc := mix_rgb(nail_bed, nail_lun, 0.77 * L_lun)
			nc = mix_rgb(nc, nail_tip, smoothstep(0.865, 0.938, u + 0.046 * x * x))
			nc.w = MAT_MATTE
			append(&m.verts, Vertex3D{ng[iu][iv], nv, nc, {v, u}})
		}
	}
	nst := u32(NV_N + 1)
	for iu in 0 ..< NU_N {
		for iv in 0 ..< NV_N {
			a := nb + u32(iu) * nst + u32(iv)
			b := a + 1
			c := a + nst + 1
			d := a + nst
			emit_indexed_tri_out(m, a, b, c, 1e-20)
			emit_indexed_tri_out(m, a, c, d, 1e-20)
		}
	}
}

// AAA close-up smooth-indexed anatomical metacarpal palm loft (96x76):
// tapered wrist radial/ulnar styloid bones, concave palmar arch, contoured thenar/hypothenar pads,
// arched palmar life/heart creases, raised dorsal metacarpal extensor tendons & z1_skin harmony!
@(private="file")
add_fp_anatomical_palm :: proc(
	m: ^Mesh_Data,
	stations: [][6]f32, // {t, cx, cy, cz, rx, ry}
	finger_ys: [4]f32,
	is_right: bool,
	tone_scale: f32,
) {
	NS :: 116
	NA :: 92
	n_st := len(stations)
	if n_st < 2 {
		return
	}
	y_floor: f32 = is_right ? 0.001 : 0.007

	eval_st :: proc(st: [][6]f32, t: f32) -> (c: Vec3, rx, ry: f32) {
		n := len(st)
		if t <= st[0][0] { return {st[0][1], st[0][2], st[0][3]}, st[0][4], st[0][5] }
		if t >= st[n - 1][0] { return {st[n - 1][1], st[n - 1][2], st[n - 1][3]}, st[n - 1][4], st[n - 1][5] }
		for i in 0 ..< n - 1 {
			if t >= st[i][0] && t <= st[i + 1][0] {
				u := (t - st[i][0]) / max(st[i + 1][0] - st[i][0], f32(1e-5))
				u = u * u * (3.0 - 2.0 * u)
				return {
					lerp_f32(st[i][1], st[i + 1][1], u),
					lerp_f32(st[i][2], st[i + 1][2], u),
					lerp_f32(st[i][3], st[i + 1][3], u),
				}, lerp_f32(st[i][4], st[i + 1][4], u), lerp_f32(st[i][5], st[i + 1][5], u)
			}
		}
		return {st[n - 1][1], st[n - 1][2], st[n - 1][3]}, st[n - 1][4], st[n - 1][5]
	}

	sq_f :: proc(q: f32) -> f32 { return q * q }
	G_p  :: proc(q: f32) -> f32 { return math.exp(-(q * q)) }

	volar_sign: f32 = is_right ? 1.0 : -1.0

	wrist_sh := Vec4{0.73 * tone_scale, 0.52 * tone_scale, 0.37 * tone_scale, MAT_MATTE}
	wrist_c  := Vec4{0.79 * tone_scale, 0.57 * tone_scale, 0.41 * tone_scale, MAT_MATTE}
	palm_c   := Vec4{0.835 * tone_scale, 0.610 * tone_scale, 0.440 * tone_scale, MAT_MATTE}
	knuck_c  := Vec4{0.900 * tone_scale, 0.632 * tone_scale, 0.469 * tone_scale, MAT_MATTE}
	thenar_c := Vec4{0.870 * tone_scale, 0.585 * tone_scale, 0.418 * tone_scale, MAT_MATTE}

	g := make([][NA]Vec3, NS + 1)
	defer delete(g)
	c_grid := make([][NA]Vec4, NS + 1)
	defer delete(c_grid)
	ctrs: [NS + 1]Vec3

	ca_p, sa_p: [NA]f32
	for j in 0 ..< NA {
		a := math.TAU * f32(j) / f32(NA)
		ca_p[j] = math.cos(a)
		sa_p[j] = math.sin(a)
	}

	for i in 0 ..= NS {
		t := f32(i) / f32(NS)
		ctr, rx, ry := eval_st(stations, t)
		ctrs[i] = ctr
		f_env := math.sin(math.PI * t)
		f_env = f_env * f_env
		E_wr := smoothstep(0.0, 0.055, t) * (1.0 - smoothstep(0.22, 0.34, t))
		mid_y := (finger_ys[0] + finger_ys[3]) * 0.5

		for j in 0 ..< NA {
			ca, sa := ca_p[j], sa_p[j]
			y := ctr.y + ry * spow(sa, 0.88)
			z := ctr.z
			x := ctr.x + rx * spow(ca, 0.88)

			volar  := clamp(ca * volar_sign,  f32(0.0), f32(1.0))
			dorsal := clamp(-ca * volar_sign, f32(0.0), f32(1.0))

			// Tapered wrist contour & anatomical radial / ulnar styloid bone prominences
			x -= 0.0016 * ca * E_wr
			rad_sty := 0.0026 * E_wr * math.exp(-sq_f((t - 0.165) / 0.065) - sq_f((sa - 0.94) / 0.22))
			uln_sty := 0.0020 * E_wr * math.exp(-sq_f((t - 0.115) / 0.055) - sq_f((sa + 0.94) / 0.24))
			y += rad_sty - uln_sty
			x -= volar_sign * 0.35 * dorsal * (rad_sty + uln_sty)

			arch := math.exp(-sq_f(sa / 0.48)) * math.exp(-sq_f((t - 0.72) / 0.22))
			x -= volar_sign * 0.0044 * volar * arch * f_env

			th := math.exp(-sq_f((t - 0.58) / 0.19)) * math.exp(-sq_f((sa - 0.48) / 0.34)) * volar
			hy := math.exp(-sq_f((t - 0.52) / 0.24)) * math.exp(-sq_f((sa + 0.56) / 0.30)) * volar
			x += volar_sign * (0.0096 * th + 0.0048 * hy) * f_env

			tendon_sum: f32 = 0.0
			knuck_sum:  f32 = 0.0
			ridge:      f32 = 0.0
			for k in 0 ..< 4 {
				fy := finger_ys[k]
				ty := lerp_f32(ctr.y + (fy - mid_y) * 0.30, fy, clamp((t - 0.18) / 0.70, f32(0.0), f32(1.0)))
				ty_s := lerp_f32(ctr.y + (fy - mid_y) * 0.30, fy, smoothstep(0.18, 0.88, t))
				tendon_sum += G_p((y - ty) / 0.00305)
				knuck_sum  += G_p((y - fy) / 0.0069)
				ridge      += G_p((y - ty_s) / 0.00265)
			}
			kn_env := G_p((t - 0.89) / 0.075)
			x -= volar_sign * dorsal * (0.00145 * tendon_sum * f_env + 0.0024 * knuck_sum * kn_env)
			dx_arch := (t - 0.62) / 0.29
			x -= volar_sign * dorsal * dorsal * 0.0028 * math.exp(-(dx_arch * dx_arch)) * f_env
			x -= volar_sign * dorsal * 0.00032 * tendon_sum * f_env

			// Pass-5 raised dorsal metacarpal tendon ridges, fuller palm pads, palmar creases & faint warm elder dorsal veins (Agent 009)
			x -= volar_sign * dorsal * dorsal * 0.00052 * ridge * G_p((t - 0.66) / 0.235) * f_env
			x += volar_sign * f_env * (0.00115 * th + 0.00085 * hy - 0.00105 * arch * volar)
			life := G_p((sa - 0.16 - 1.85 * (t - 0.59) * (t - 0.59)) / 0.075) * G_p((t - 0.59) / 0.245)
			heart := G_p((t - 0.775 + 0.085 * sa * sa) / 0.022) * G_p(sa / 0.78)
			x -= volar_sign * volar * f_env * (0.00034 * life + 0.00029 * heart)
			vy := ctr.y + 0.0065 + 0.0042 * math.sin(9.0 * t + 0.35) - 0.009 * t
			vein := G_p((y - vy) / 0.00215) + 0.68 * G_p((y - vy + 0.026 * (t - 0.31)) / 0.00185) * G_p((t - 0.59) / 0.21)
			vein *= dorsal * dorsal * smoothstep(0.12, 0.29, t) * (1.0 - smoothstep(0.72, 0.91, t))
			x -= volar_sign * 0.00027 * vein

			// Strict vessel clearance & counter floor clamps
			if is_right {
				if z >= -0.030 {
					x = min(x, -0.184)
				} else if z > -0.055 {
					lim := lerp_f32(-0.170, -0.184, smoothstep(-0.055, -0.030, z))
					x = min(x, lim)
				}
			} else {
				dx_c := x
				dz_c := z - 0.120
				dc := math.sqrt(dx_c * dx_c + dz_c * dz_c)
				if dc < 0.084 && dc > 1e-5 {
					x = dx_c * (0.084 / dc)
					z = 0.120 + dz_c * (0.084 / dc)
				}
			}
			y = max(y, y_floor)

			g[i][j] = {x, y, z}

			vc := mix_rgb(wrist_c, palm_c, t)
			vc = mix_rgb(vc, knuck_c, clamp(0.32 * tendon_sum * f_env * dorsal + 0.68 * knuck_sum * kn_env * dorsal, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, thenar_c, clamp(0.72 * th, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, wrist_sh, clamp(math.exp(-sq_f(t / 0.11)) + 0.16 * (life + heart) * volar * f_env, f32(0.0), f32(1.0)))
			vc = mix_rgb(vc, Vec4{0.665 * tone_scale, 0.501 * tone_scale, 0.424 * tone_scale, MAT_MATTE}, min(f32(0.17), 0.135 * vein))
			c_grid[i][j] = vc
		}
	}

	pb := u32(len(m.verts))
	for i in 0 ..= NS {
		i0 := max(i - 1, 0)
		i1 := min(i + 1, NS)
		for j in 0 ..< NA {
			jp := (j + NA - 1) % NA
			jn := (j + 1) % NA
			da := g[i][jn] - g[i][jp]
			dt := g[i1][j] - g[i0][j]
			out_r := safe_norm(g[i][j] - ctrs[i], {ca_p[j], sa_p[j], 0})
			n := safe_norm(vec3_cross(da, dt), out_r)
			if mesh_dot(n, out_r) < 0 {
				n = -n
			}
			up_t := clamp(n.y * 0.5 + 0.5, f32(0.0), f32(1.0))
			bl := z1_fp_blush(g[i][j], is_right)
			vc := z1_skin(scale_rgb(c_grid[i][j], lerp_f32(0.89, 1.01, up_t)), bl, 0.0)
			append(&m.verts, Vertex3D{g[i][j], n, vc, {f32(j) / f32(NA), f32(i) / f32(NS)}})
		}
	}
	for i in 0 ..< NS {
		for j in 0 ..< NA {
			jn := (j + 1) % NA
			a := pb + u32(i * NA + j)
			b := pb + u32(i * NA + jn)
			c := pb + u32((i + 1) * NA + jn)
			d := pb + u32((i + 1) * NA + j)
			emit_indexed_tri_out(m, a, b, c, 1e-20)
			emit_indexed_tri_out(m, a, c, d, 1e-20)
		}
	}

	// Proximal wrist & distal knuckle-bar caps
	for j in 0 ..< NA {
		jn := (j + 1) % NA
		emit_tri_flat_out(m, ctrs[0], g[0][jn], g[0][j], {0, 0, -1}, z1_skin(wrist_sh, 0.0, 0.0))
		emit_tri_flat_out(m, ctrs[NS], g[NS][j], g[NS][jn], {0, 0, 1}, z1_skin(knuck_c, z1_fp_blush(ctrs[NS], is_right), 0.0))
	}
}

// 1st-person stationary LEFT hand + Lao Gu's patched indigo scholar sleeve on SCREEN-LEFT (+X, anchored at {0, cy, 0})
// entering naturally from back-left (+X, -Z) to steady the central porcelain cup/saucer at {0, y, 0.12}!
build_fp_left_hand_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 81920)
	reserve(&m.indices, 491520)
	tone :: f32(0.95)
	c_elbow := Vec3{+0.38,  0.045, -0.58}
	c_cuff  := Vec3{+0.23,  0.056, -0.16}
	c_wrist := Vec3{+0.180, 0.054, -0.045}

	add_fp_laogu_sleeve_cuff(&m, c_elbow, c_cuff, c_wrist, false)

	l_palm_st := [7][6]f32{
		{0.00, 0.194, 0.052, -0.068, 0.030, 0.033},
		{0.14, 0.180, 0.054, -0.045, 0.029, 0.032},
		{0.34, 0.161, 0.053, -0.012, 0.027, 0.035},
		{0.55, 0.145, 0.054,  0.015, 0.025, 0.039},
		{0.76, 0.131, 0.054,  0.038, 0.022, 0.042},
		{0.90, 0.124, 0.054,  0.052, 0.018, 0.040},
		{1.00, 0.120, 0.053,  0.068, 0.013, 0.034},
	}
	l_fys := [4]f32{0.080, 0.062, 0.044, 0.028}
	add_fp_anatomical_palm(&m, l_palm_st[:], l_fys, false, tone)

	l_fingers := [4][4]Vec3{
		{{0.122, 0.080, 0.059}, {0.122, 0.082, 0.104}, {0.109, 0.084, 0.146}, {0.085, 0.083, 0.172}},
		{{0.122, 0.062, 0.061}, {0.122, 0.063, 0.108}, {0.108, 0.063, 0.151}, {0.084, 0.062, 0.176}},
		{{0.123, 0.044, 0.060}, {0.122, 0.045, 0.105}, {0.109, 0.046, 0.146}, {0.086, 0.045, 0.169}},
		{{0.125, 0.032, 0.057}, {0.124, 0.036, 0.098}, {0.112, 0.041, 0.137}, {0.091, 0.043, 0.158}},
	}
	l_rads := [4]f32{0.0094, 0.0096, 0.0090, 0.0080}
	for fi in 0 ..< 4 {
		add_fp_articulated_digit(&m, l_fingers[fi][:], l_rads[fi], 0.88, {+1.0, 0.15, 0.20}, tone, false, 0.0825, false)
	}

	l_thumb := [3]Vec3{
		{0.135, 0.072, 0.020},
		{0.104, 0.091, 0.017},
		{0.076, 0.079, 0.049},
	}
	add_fp_articulated_digit(&m, l_thumb[:], 0.0126, 0.85, {+0.30, 0.88, -0.35}, tone, true, 0.0825, false)

	return m
}

// 1st-person pouring RIGHT hand + Lao Gu's patched indigo scholar sleeve in TEAPOT-LOCAL space on SCREEN-RIGHT (-X),
// entering from back-right (-X, -Z) and gripping the EXACT -X teapot handle passing through {-0.168, 0.112, 0.0}!
build_fp_right_hand_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 81920)
	reserve(&m.indices, 491520)
	tone :: f32(1.00)
	p_elbow := Vec3{-0.40,  0.045, -0.68}
	p_cuff  := Vec3{-0.28,  0.062, -0.25}
	p_wrist := Vec3{-0.240, 0.072, -0.125}

	add_fp_laogu_sleeve_cuff(&m, p_elbow, p_cuff, p_wrist, true)

	r_palm_st := [8][6]f32{
		{0.00, -0.248, 0.063, -0.148, 0.0295, 0.0335},
		{0.12, -0.240, 0.072, -0.125, 0.0300, 0.0345},
		{0.28, -0.232, 0.081, -0.102, 0.0290, 0.0365},
		{0.46, -0.222, 0.092, -0.076, 0.0270, 0.0405},
		{0.64, -0.212, 0.101, -0.051, 0.0240, 0.0445},
		{0.80, -0.202, 0.106, -0.020, 0.0185, 0.0460},
		{0.91, -0.201, 0.109, -0.009, 0.0150, 0.0435},
		{1.00, -0.199, 0.110,  0.002, 0.0100, 0.0370},
	}
	r_fys := [4]f32{0.140, 0.1205, 0.101, 0.0815}
	add_fp_anatomical_palm(&m, r_palm_st[:], r_fys, true, tone)

	r_fingers := [4][4]Vec3{
		{{-0.202, 0.1400, -0.008}, {-0.185, 0.1410, 0.024}, {-0.157, 0.1400, 0.026}, {-0.139, 0.1380, 0.009}},
		{{-0.202, 0.1205, -0.008}, {-0.187, 0.1210, 0.022}, {-0.161, 0.1205, 0.025}, {-0.144, 0.1190, 0.006}},
		{{-0.202, 0.1010, -0.008}, {-0.186, 0.1010, 0.021}, {-0.161, 0.1010, 0.024}, {-0.144, 0.1000, 0.007}},
		{{-0.202, 0.0815, -0.008}, {-0.181, 0.0820, 0.019}, {-0.156, 0.0820, 0.023}, {-0.139, 0.0810, 0.010}},
	}
	r_rads := [4]f32{0.0100, 0.0102, 0.0096, 0.0085}
	for fi in 0 ..< 4 {
		add_fp_articulated_digit(&m, r_fingers[fi][:], r_rads[fi], 0.88, {-1.0, 0.08, 0.15}, tone, false, 0.0, true)
	}

	r_thumb := [3]Vec3{
		{-0.208, 0.130, -0.036},
		{-0.177, 0.167, -0.030},
		{-0.142, 0.173, -0.022},
	}
	add_fp_articulated_digit(&m, r_thumb[:], 0.0134, 0.84, {-0.25, 0.78, -0.56}, tone, true, 0.0, false)

	return m
}

// Combined 1st-person hands helper (kept for full exported API compatibility).
build_fp_hands_mesh :: proc() -> Mesh_Data {
	m := build_fp_left_hand_mesh()
	r := build_fp_right_hand_mesh()
	defer mesh_destroy(&r)
	reserve(&m.verts, len(m.verts) + len(r.verts))
	reserve(&m.indices, len(m.indices) + len(r.indices))
	base := u32(len(m.verts))
	offset := Vec3{-0.20, 0.0, 0.12}
	for v in r.verts {
		append(&m.verts, Vertex3D{v.pos + offset, v.normal, v.color, v.uv})
	}
	for idx in r.indices {
		append(&m.indices, base + idx)
	}
	return m
}


// =========================================================================
// 4L. SONG-DYNASTY SOARING RED-CROWNED CRANE (Gliding along +Z)
//     Splayed multi-feather black primary wingtips, sculpted white coverts,
//     cambered wing airfoils, graceful S-curved neck & crimson crown!
// =========================================================================
@(private="file")
add_crane_feather :: proc(m: ^Mesh_Data, root, tip: Vec3, half_w, half_h, bow: f32, col, col_tip: Vec4) {
	axis := tip - root
	l := math.sqrt(mesh_dot(axis, axis))
	if l < 1e-4 {
		return
	}
	T := axis / l
	U := safe_norm(vec3_cross({0, 1, 0}, T), {1, 0, 0})
	V := safe_norm(vec3_cross(T, U), {0, 1, 0})
	if V.y < 0 {
		V = -V
		U = -U
	}

	N_L :: 9
	N_R :: 8
	rings: [N_L - 1][N_R]Vec3
	ctrs:  [N_L - 1]Vec3
	for i in 1 ..< N_L {
		t := f32(i) / f32(N_L)
		env := math.sqrt(max(4.0 * t * (1.0 - t), f32(0.01))) * (1.14 - 0.42 * t)
		c := lerp_vec3(root, tip, t) + V * (4.0 * bow * t * (1.0 - t))
		ctrs[i - 1] = c
		for j in 0 ..< N_R {
			a := math.TAU * f32(j) / f32(N_R)
			rings[i - 1][j] = c + (U * (half_w * math.cos(a)) + V * (half_h * math.sin(a))) * env
		}
	}

	for j in 0 ..< N_R {
		jn := (j + 1) % N_R
		out0 := (rings[0][j] + rings[0][jn]) * 0.5 - ctrs[0] - T * 0.005
		emit_tri_flat_out(m, root, rings[0][jn], rings[0][j], out0, col)
		out1 := (rings[N_L - 2][j] + rings[N_L - 2][jn]) * 0.5 - ctrs[N_L - 2] + T * 0.005
		emit_tri_flat_out(m, rings[N_L - 2][j], rings[N_L - 2][jn], tip, out1, col_tip)
	}
	for i in 0 ..< N_L - 2 {
		t_m := (f32(i) + 1.5) / f32(N_L)
		fc := mix_rgb(col, col_tip, smoothstep(0.35, 0.90, t_m))
		cm := (ctrs[i] + ctrs[i + 1]) * 0.5
		for j in 0 ..< N_R {
			jn := (j + 1) % N_R
			a, b := rings[i][j], rings[i][jn]
			c, d := rings[i + 1][jn], rings[i + 1][j]
			out_v := (a + b + c + d) * 0.25 - cm
			shade := (out_v.y >= 0) ? f32(1.02) : f32(0.88)
			emit_quad_flat_out(m, a, b, c, d, out_v, scale_rgb(fc, shade))
		}
	}
}

// Pass-4 Zenith smooth-indexed crane feather (25x16) with sculpted dorsal rachis camber ridge (Agent 021).
@(private="file")
z1_add_crane_feather_indexed :: proc(
	m: ^Mesh_Data,
	root, tip: Vec3,
	half_w, half_h, bow: f32,
	col, col_tip: Vec4,
	tint_lo := f32(0.35),
	tint_hi := f32(0.90),
) {
	axis := tip - root
	l := math.sqrt(mesh_dot(axis, axis))
	if l < 1e-4 {
		return
	}
	T := axis / l
	U := safe_norm(vec3_cross({0, 1, 0}, T), {1, 0, 0})
	V := safe_norm(vec3_cross(T, U), {0, 1, 0})
	if V.y < 0 {
		V = -V
		U = -U
	}

	N_L :: 32
	N_R :: 20
	rings: [N_L - 1][N_R]Vec3
	ctrs:  [N_L - 1]Vec3
	q_tab, p_tab: [N_R]f32
	for j in 0 ..< N_R {
		a := math.TAU * f32(j) / f32(N_R)
		q_tab[j] = math.cos(a)
		p_tab[j] = math.sin(a)
	}
	for i in 1 ..< N_L {
		t := f32(i) / f32(N_L)
		E := math.sqrt(max(4.0 * t * (1.0 - t), f32(0.01))) * (1.14 - 0.42 * t)
		C := lerp_vec3(root, tip, t) + V * (4.0 * bow * t * (1.0 - t))
		ctrs[i - 1] = C
		for j in 0 ..< N_R {
			q, p := q_tab[j], p_tab[j]
			p2 := p * p
			p4 := p2 * p2
			d_r := max(f32(0.0), p)
			ridge := 0.00165 * d_r * d_r * d_r * d_r * d_r * d_r - 0.00048 * math.sin(math.PI * d_r) * d_r
			rings[i - 1][j] = C + U * (half_w * q * E) + V * (E * (half_h * p * (1.0 + 0.14 * p4) + 0.0012 * (1.0 - q * q) + ridge))
		}
	}

	c_root := col
	c_root.w = MAT_MATTE
	c_tip := col_tip
	c_tip.w = MAT_MATTE
	root_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{root, -T, c_root, {0.5, 0.0}})
	tip_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{tip, T, c_tip, {0.5, 1.0}})

	fbase := u32(len(m.verts))
	for i in 1 ..< N_L {
		t := f32(i) / f32(N_L)
		fc := mix_rgb(col, col_tip, smoothstep(tint_lo, tint_hi, t))
		for j in 0 ..< N_R {
			da := rings[i - 1][(j + 1) % N_R] - rings[i - 1][(j + N_R - 1) % N_R]
			prev_p := (i == 1) ? root : rings[i - 2][j]
			next_p := (i == N_L - 1) ? tip : rings[i][j]
			dt := next_p - prev_p
			out_r := safe_norm(rings[i - 1][j] - ctrs[i - 1], V)
			nv := safe_norm(vec3_cross(da, dt), out_r)
			if mesh_dot(nv, out_r) < 0 { nv = -nv }
			vc := scale_rgb(fc, 0.91 + 0.09 * max(f32(0.0), p_tab[j]))
			vc.w = MAT_MATTE
			append(&m.verts, Vertex3D{rings[i - 1][j], nv, vc, {f32(j) / f32(N_R), t}})
		}
	}
	for j in 0 ..< N_R {
		jn := (j + 1) % N_R
		emit_indexed_tri_out(m, root_idx, fbase + u32(jn), fbase + u32(j), 1e-18)
	}
	for i in 0 ..< N_L - 2 {
		r0 := fbase + u32(i * N_R)
		r1 := fbase + u32((i + 1) * N_R)
		for j in 0 ..< N_R {
			jn := (j + 1) % N_R
			emit_indexed_tri_out(m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
			emit_indexed_tri_out(m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
		}
	}
	last_f := fbase + u32((N_L - 2) * N_R)
	for j in 0 ..< N_R {
		jn := (j + 1) % N_R
		emit_indexed_tri_out(m, last_f + u32(j), last_f + u32(jn), tip_idx, 1e-18)
	}
}

build_crane_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 112640)
	reserve(&m.indices, 655360)
	ivory   := Vec4{0.965, 0.952, 0.912, MAT_MATTE}
	mist    := Vec4{0.835, 0.865, 0.850, MAT_MATTE}
	ink     := Vec4{0.065, 0.074, 0.098, MAT_MATTE}
	ink_sh  := Vec4{0.135, 0.155, 0.190, MAT_MATTE}
	crimson := Vec4{0.865, 0.105, 0.075, MAT_MATTE}
	beak_lo := Vec4{0.58, 0.55, 0.27, MAT_MATTE}
	beak_hi := Vec4{0.76, 0.57, 0.24, MAT_MATTE}
	eye_c   := Vec4{0.03, 0.025, 0.02, MAT_GLAZED}
	leg_c   := Vec4{0.15, 0.14, 0.13, MAT_MATTE}

	// 1. Streamlined aerodynamic ivory body + pale-mist breast keel
	add_sculpted_ellipsoid(&m, {0, 0.00, 0.00}, {0.16, 0.13, 0.44}, 0, 14, 24, ivory)
	add_sculpted_ellipsoid(&m, {0, -0.026, 0.18}, {0.132, 0.105, 0.225}, 0, 12, 20, mist)

	// 2. Smooth-indexed 120x40 Song-Dynasty S-curved neck with delicate feathered throat contour ripples!
	NK_N :: 120
	NK_R :: 40
	nk_rings := make([][NK_R]Vec3, NK_N + 1)
	defer delete(nk_rings)
	nk_ctrs: [NK_N + 1]Vec3
	np0 := Vec3{0,  0.020, 0.340}
	np1 := Vec3{0,  0.175, 0.535}
	np2 := Vec3{0, -0.045, 0.755}
	np3 := Vec3{0,  0.060, 0.925}
	ca_nk, sa_nk: [NK_R]f32
	for j in 0 ..< NK_R {
		a := math.TAU * f32(j) / f32(NK_R)
		ca_nk[j] = math.cos(a)
		sa_nk[j] = math.sin(a)
	}
	for i in 0 ..= NK_N {
		t := f32(i) / f32(NK_N)
		s1 := 1.0 - t
		c := cubic_bezier(np0, np1, np2, np3, t)
		nk_ctrs[i] = c
		tp := ((np1 - np0) * (s1 * s1) + (np2 - np1) * (2.0 * s1 * t) + (np3 - np2) * (t * t)) * 3.0
		tg := safe_norm(tp, {0, 0, 1})
		U := Vec3{1, 0, 0}
		V := safe_norm(vec3_cross(tg, U), {0, 1, 0})
		g_nk := smoothstep(0.08, 0.18, t) * (1.0 - smoothstep(0.82, 0.94, t))
		r := 0.069 * s1 * s1 * s1 + 0.034 * 3.0 * s1 * s1 * t + 0.030 * 3.0 * s1 * t * t + 0.043 * t * t * t
		r += 0.00085 * g_nk * (0.5 - 0.5 * math.cos(math.TAU * 12.0 * t))
		for j in 0 ..< NK_R {
			nk_rings[i][j] = c + (U * ca_nk[j] + V * sa_nk[j]) * r
		}
	}
	nkb := u32(len(m.verts))
	for i in 0 ..= NK_N {
		t := f32(i) / f32(NK_N)
		for j in 0 ..< NK_R {
			out_v := nk_rings[i][j] - nk_ctrs[i]
			da := nk_rings[i][(j + 1) % NK_R] - nk_rings[i][(j + NK_R - 1) % NK_R]
			dt := nk_rings[min(i + 1, NK_N)][j] - nk_rings[max(i - 1, 0)][j]
			n := safe_norm(vec3_cross(da, dt), safe_norm(out_v, {1, 0, 0}))
			if mesh_dot(n, out_v) < 0 { n = -n }
			fc := mix_rgb(ivory, ink, smoothstep(0.36, 0.49, t) * (1.0 - smoothstep(0.008, 0.021, out_v.y)))
			fc.w = MAT_MATTE
			append(&m.verts, Vertex3D{nk_rings[i][j], n, fc, {f32(j) / f32(NK_R), t}})
		}
	}
	for i in 0 ..< NK_N {
		for j in 0 ..< NK_R {
			jn := (j + 1) % NK_R
			a := nkb + u32(i * NK_R + j)
			b := nkb + u32(i * NK_R + jn)
			c := nkb + u32((i + 1) * NK_R + jn)
			d := nkb + u32((i + 1) * NK_R + j)
			emit_indexed_tri_out(&m, a, b, c, 1e-18)
			emit_indexed_tri_out(&m, a, c, d, 1e-18)
		}
	}
	// Pass-5 layered neck feather shingles (10 rows x 10 azimuths of 4x3 overlapping shingles, Agent 020)
	{
		sh_w := [4]f32{0.006, 0.012, 0.010, 0.002}
		sh_h := [4]f32{-0.0003, 0.0016, 0.0025, 0.0012}
		for row in 0 ..< 10 {
			ri := 22 + 8 * row
			for k in 0 ..< 10 {
				j := (4 * k + 2 * (row % 2)) % 40
				sg: [4][3]Vec3
				sr: [4][3]Vec3
				sc: [4][3]Vec4
				for l in 0 ..= 3 {
					ai := ri - 3 * l
					t_a := f32(ai) / f32(NK_N)
					out_v := nk_rings[ai][j] - nk_ctrs[ai]
					R_s := safe_norm(out_v, {1, 0, 0})
					B_s := safe_norm(nk_rings[ai][(j + 1) % 40] - nk_rings[ai][(j + 39) % 40], {0, 1, 0})
					fc_s := mix_rgb(ivory, ink, smoothstep(0.36, 0.49, t_a) * (1.0 - smoothstep(0.008, 0.021, out_v.y)))
					for vi in 0 ..< 3 {
						v_f := f32(vi - 1)
						sg[l][vi] = nk_rings[ai][j] + B_s * (v_f * sh_w[l]) + R_s * (sh_h[l] - 0.0008 * v_f * v_f)
						sr[l][vi] = R_s
						vc_s := scale_rgb(fc_s, 1.0 - 0.055 * abs(v_f))
						vc_s.w = MAT_MATTE
						sc[l][vi] = vc_s
					}
				}
				sb_s := u32(len(m.verts))
				for l in 0 ..< 4 {
					for vi in 0 ..< 3 {
						dl := sg[min(l + 1, 3)][vi] - sg[max(l - 1, 0)][vi]
						dv := sg[l][min(vi + 1, 2)] - sg[l][max(vi - 1, 0)]
						nv := safe_norm(vec3_cross(dv, dl), sr[l][vi])
						if mesh_dot(nv, sr[l][vi]) < 0 { nv = -nv }
						append(&m.verts, Vertex3D{sg[l][vi], nv, sc[l][vi], {f32(vi) * 0.5, f32(l) / 3.0}})
					}
				}
				for l in 0 ..< 3 {
					for vi in 0 ..< 2 {
						a0 := sb_s + u32(l * 3 + vi)
						a1 := a0 + 1
						b0 := a0 + 3
						b1 := b0 + 1
						emit_indexed_tri_out(&m, a0, a1, b1, 1e-22)
						emit_indexed_tri_out(&m, a0, b1, b0, 1e-22)
					}
				}
			}
		}
	}

	// 3. Sculpted ivory head, Pass-5 textured 24x40 bumpy crimson crown, glossy dark eyes & 40-sector tapered olive-gold bill!
	add_sculpted_ellipsoid(&m, {0, 0.060, 0.928}, {0.058, 0.052, 0.078}, 0, 14, 22, ivory)
	{
		CR_L :: 24
		CR_S :: 40
		cr_c := Vec3{0, 0.105, 0.924}
		cr_r := Vec3{0.042, 0.016, 0.050}
		cg := make([][CR_S]Vec3, CR_L - 1, context.temp_allocator)
		cn := make([][CR_S]Vec3, CR_L - 1, context.temp_allocator)
		cc := make([][CR_S]Vec4, CR_L - 1, context.temp_allocator)
		for ri in 1 ..< CR_L {
			phi := -math.PI * 0.5 + math.PI * f32(ri) / f32(CR_L)
			sp, cp := math.sin(phi), math.cos(phi)
			for sj in 0 ..< CR_S {
				th := math.TAU * f32(sj) / f32(CR_S)
				lx, ly, lz := math.cos(th) * cp, sp, math.sin(th) * cp
				inv_n := safe_norm({lx / cr_r.x, ly / cr_r.y, lz / cr_r.z}, {0, 1, 0})
				grain := math.cos(13.0 * th + 3.0 * phi) * math.cos(9.0 * phi) * cp
				cg[ri - 1][sj] = cr_c + Vec3{lx * cr_r.x, ly * cr_r.y, lz * cr_r.z} + inv_n * (0.00062 * grain)
				cn[ri - 1][sj] = inv_n
				vc := scale_rgb(crimson, 0.95 + 0.05 * grain)
				vc.w = MAT_MATTE
				cc[ri - 1][sj] = vc
			}
		}
		s_pole := u32(len(m.verts))
		append(&m.verts, Vertex3D{cr_c - Vec3{0, cr_r.y, 0}, {0, -1, 0}, crimson, {0.5, 0.0}})
		n_pole := u32(len(m.verts))
		append(&m.verts, Vertex3D{cr_c + Vec3{0, cr_r.y, 0}, {0,  1, 0}, crimson, {0.5, 1.0}})
		cbase := u32(len(m.verts))
		for ri in 0 ..< CR_L - 1 {
			for sj in 0 ..< CR_S {
				da := cg[ri][(sj + 1) % CR_S] - cg[ri][(sj + CR_S - 1) % CR_S]
				prev_p := (ri == 0) ? (cr_c - Vec3{0, cr_r.y, 0}) : cg[ri - 1][sj]
				next_p := (ri == CR_L - 2) ? (cr_c + Vec3{0, cr_r.y, 0}) : cg[ri + 1][sj]
				dt := next_p - prev_p
				nv := safe_norm(vec3_cross(da, dt), cn[ri][sj])
				if mesh_dot(nv, cn[ri][sj]) < 0 { nv = -nv }
				append(&m.verts, Vertex3D{cg[ri][sj], nv, cc[ri][sj], {f32(sj) / f32(CR_S), f32(ri + 1) / f32(CR_L)}})
			}
		}
		for sj in 0 ..< CR_S {
			sn := (sj + 1) % CR_S
			emit_indexed_tri_out(&m, s_pole, cbase + u32(sj), cbase + u32(sn), 1e-22)
		}
		for ri in 0 ..< CR_L - 2 {
			r0 := cbase + u32(ri * CR_S)
			r1 := cbase + u32((ri + 1) * CR_S)
			for sj in 0 ..< CR_S {
				sn := (sj + 1) % CR_S
				emit_indexed_tri_out(&m, r0 + u32(sj), r0 + u32(sn), r1 + u32(sn), 1e-22)
				emit_indexed_tri_out(&m, r0 + u32(sj), r1 + u32(sn), r1 + u32(sj), 1e-22)
			}
		}
		last_c := cbase + u32((CR_L - 2) * CR_S)
		for sj in 0 ..< CR_S {
			sn := (sj + 1) % CR_S
			emit_indexed_tri_out(&m, n_pole, last_c + u32(sn), last_c + u32(sj), 1e-22)
		}
	}
	for sx in ([2]f32{-1.0, 1.0}) {
		add_sculpted_ellipsoid(&m, {sx * 0.052, 0.068, 0.952}, {0.008, 0.009, 0.010}, 0, 6, 12, eye_c)
	}
	add_clean_tube_seg(&m, {0, 0.052, 0.980}, {0, 0.020, 1.190}, 0.022, 0.00055, 40, beak_lo, beak_hi, true, true)

	// 4. 9 fanned black ink tail plume feathers + 24-sector trailing crane legs & 16-sector splayed toes!
	for i in 0 ..< 9 {
		u := f32(i) / 4.0 - 1.0
		add_crane_feather(
			&m,
			{0.052 * u, 0.016, -0.310},
			{0.165 * u, -0.022 + 0.014 * u * u, -0.690 + 0.060 * u * u},
			0.026, 0.007, 0.019, ink_sh, ink,
		)
	}
	claw_c := scale_rgb(leg_c, 0.78)
	for sx in ([2]f32{-1.0, 1.0}) {
		A_leg := Vec3{sx * 0.055, -0.030, -0.280}
		B_leg := Vec3{sx * 0.061, -0.073, -0.605}
		C_leg := Vec3{sx * 0.059, -0.061, -0.872}
		add_clean_tube_seg(&m, A_leg, B_leg, 0.0125, 0.0082, 24, leg_c, leg_c, true, true)
		add_clean_tube_seg(&m, B_leg, C_leg, 0.0082, 0.0054, 24, leg_c, leg_c, true, true)
		for d_toe in ([3]f32{-1.0, 0.0, 1.0}) {
			D_toe := Vec3{sx * (0.059 + 0.019 * d_toe), -0.064 - 0.004 * abs(d_toe), -0.960 + 0.016 * abs(d_toe)}
			add_clean_tube_seg(&m, C_leg, D_toe, 0.0035, 0.00135, 16, leg_c, claw_c, true, true)
		}
	}

	// 5. Smooth 24-sector cambered arched wing airfoils + 3 staggered tiers of 25x16 indexed white coverts
	//    + 10 sweeping 25x16 black secondaries + 10 splayed 48x20 S-cambered primary wingtips!
	w_st := [5][5]f32{
		{0.105, 0.015,  0.010, 0.228, 0.042},
		{0.360, 0.112,  0.005, 0.232, 0.036},
		{0.610, 0.164, -0.030, 0.212, 0.029},
		{0.840, 0.125, -0.090, 0.182, 0.022},
		{1.030, 0.066, -0.172, 0.132, 0.012},
	}
	W_RAD :: 24
	for sx in ([2]f32{-1.0, 1.0}) {
		wg: [5][W_RAD]Vec3
		for s in 0 ..< 5 {
			st := w_st[s]
			for j in 0 ..< W_RAD {
				a := math.TAU * f32(j) / f32(W_RAD)
				ca, sa := math.cos(a), math.sin(a)
				camber := 0.022 * (1.0 - ca * ca) + 0.018 * ca
				wg[s][j] = {sx * st[0], st[1] + st[4] * sa + camber, st[2] + st[3] * ca}
			}
		}
		for s in 0 ..< 4 {
			for j in 0 ..< W_RAD {
				jn := (j + 1) % W_RAD
				a, b := wg[s][j], wg[s][jn]
				c, d := wg[s + 1][jn], wg[s + 1][j]
				is_upper := (j < W_RAD / 2)
				emit_quad_flat_out(&m, a, b, c, d, Vec3{0, is_upper ? 1.0 : -1.0, 0}, is_upper ? ivory : mist)
			}
		}
		tip_out := Vec3{sx, 0, 0}
		emit_tri_flat_out(&m, wg[4][0], wg[4][1], wg[4][W_RAD - 1], tip_out, mist)
		for k in 1 ..< W_RAD / 2 - 1 {
			emit_tri_flat_out(&m, wg[4][k], wg[4][k + 1], wg[4][W_RAD - k], tip_out, mist)
			emit_tri_flat_out(&m, wg[4][k + 1], wg[4][W_RAD - k - 1], wg[4][W_RAD - k], tip_out, mist)
		}
		emit_tri_flat_out(&m, wg[4][W_RAD / 2 - 1], wg[4][W_RAD / 2], wg[4][W_RAD / 2 + 1], tip_out, mist)

		// 3 staggered tiers x 12 smooth-indexed 32x20 WHITE WING COVERTS anchored on the cambered airfoil (Agent 020)!
		for row in 0 ..< 3 {
			r_row := f32(row)
			for ci in 0 ..< 12 {
				q := 0.18 + 0.272 * f32(ci) + 0.095 * r_row
				k := min(int(q), 3)
				f := q - f32(k)
				st: [5]f32
				for m_i in 0 ..< 5 {
					st[m_i] = lerp_f32(w_st[k][m_i], w_st[k + 1][m_i], f)
				}
				h := 0.65 - 0.43 * r_row
				y := st[1] + 0.022 * (1.0 - h * h) + 0.018 * h + 0.94 * st[4] * math.sqrt(max(1.0 - h * h, f32(0.01)))
				z := st[2] + st[3] * h
				z1_add_crane_feather_indexed(
					&m,
					{sx * st[0], y, z},
					{sx * (st[0] + 0.052 + 0.004 * r_row), y - 0.010 + 0.002 * r_row, z - 0.137 - 0.012 * r_row},
					0.036 + 0.001 * r_row, 0.0065, 0.014 + 0.002 * r_row, ivory, mist, 0.45, 0.96,
				)
			}
		}

		// 12 smooth-indexed 32x20 dark-ink SECONDARY FLIGHT FEATHERS forming the sweeping black trailing edge!
		for si in 0 ..< 12 {
			u := f32(si) / 11.0
			x := 0.155 + 0.650 * u
			y := 0.026 + 0.128 * math.sin(2.05 * u)
			z := -0.090 - 0.050 * u
			z1_add_crane_feather_indexed(
				&m,
				{sx * x, y, z},
				{sx * (x + 0.095 + 0.016 * u), y - 0.068, z - 0.280 - 0.085 * u},
				0.041, 0.0085, 0.023, ink_sh, ink, 0.35, 0.90,
			)
		}

		// 10 SPLAYED 64x24 S-CAMBERED NOTCHED BLACK PRIMARY WINGTIPS + PAIRED SHAFT GROOVES + 36 BARBS EACH (Agent 020)!
		for pi in 0 ..< 10 {
			u := f32(pi) / 9.0
			hv := 0.75 - 1.5 * u
			r_p := Vec3{sx * 0.840, 0.125 + 0.022 * (1.0 - hv * hv) + 0.018 * hv, -0.090 + 0.182 * hv}
			tip_lift := 0.022 * (1.0 - u) * (1.0 - u)
			t_p := Vec3{sx * (1.350 - 0.295 * u * u), -0.012 + 0.040 * u + tip_lift, -0.095 - 0.425 * u}

			T_f := safe_norm(t_p - r_p, {sx, 0, 0})
			U_f := safe_norm(vec3_cross({0, 1, 0}, T_f), {0, 0, 1})
			V_f := vec3_cross(T_f, U_f)
			if V_f.y < 0 {
				V_f = -V_f
				U_f = -U_f
			}

			PF_L :: 64
			PF_R :: 24
			pg_f := make([][PF_R]Vec3, PF_L - 1, context.temp_allocator)
			pc_f: [PF_L - 1]Vec3
			for i in 1 ..< PF_L {
				t := f32(i) / f32(PF_L)
				env := math.sqrt(4.0 * t * (1.0 - t)) * (1.14 - 0.42 * t)
				bow_s := t * (1.0 - t) * (0.110 - 0.160 * t)
				C := lerp_vec3(r_p, t_p, t) + V_f * bow_s
				pc_f[i - 1] = C
				W := (0.034 - 0.007 * u) * env
				b1 := max(f32(0.0), 1.0 - abs(t - 0.825) / 0.050)
				b2 := max(f32(0.0), 1.0 - abs(t - 0.900) / 0.050)
				for j in 0 ..< PF_R {
					a := math.TAU * f32(j) / f32(PF_R)
					q_a, p_a := math.cos(a), math.sin(a)
					d_p := max(f32(0.0), p_a)
					d4 := d_p * d_p * d_p * d_p
					H := 0.007 * env * (1.0 + 0.22 * d4 * d4)
					g_grv := max(f32(0.0), 1.0 - abs(abs(q_a) - 0.259) / 0.155)
					edge := max(f32(0.0), q_a * sx)
					opp  := max(f32(0.0), -q_a * sx)
					D_n := 1.0 - 0.42 * edge * edge * b1 - 0.32 * opp * opp * b2
					pg_f[i - 1][j] = C + U_f * (W * q_a * D_n) + V_f * (H * p_a - 0.00065 * env * g_grv * d_p)
				}
			}
			root_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{r_p, -T_f, ink_sh, {0.5, 0.0}})
			tip_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{t_p,  T_f, ink, {0.5, 1.0}})
			fbase := u32(len(m.verts))
			for i in 1 ..< PF_L {
				t := f32(i) / f32(PF_L)
				fc_base := mix_rgb(ink_sh, ink, smoothstep(0.35, 0.90, t))
				for j in 0 ..< PF_R {
					a := math.TAU * f32(j) / f32(PF_R)
					q_a, p_a := math.cos(a), math.sin(a)
					d_p := max(f32(0.0), p_a)
					d4 := d_p * d_p * d_p * d_p
					g_grv := max(f32(0.0), 1.0 - abs(abs(q_a) - 0.259) / 0.155)
					da := pg_f[i - 1][(j + 1) % PF_R] - pg_f[i - 1][(j + PF_R - 1) % PF_R]
					prev_p := (i == 1) ? r_p : pg_f[i - 2][j]
					next_p := (i == PF_L - 1) ? t_p : pg_f[i][j]
					dt := next_p - prev_p
					out_r := safe_norm(pg_f[i - 1][j] - pc_f[i - 1], V_f)
					nv := safe_norm(vec3_cross(da, dt), out_r)
					if mesh_dot(nv, out_r) < 0 { nv = -nv }
					vc := scale_rgb(fc_base, 0.91 + 0.09 * d_p + 0.16 * d4 * d4 - 0.07 * g_grv * d_p)
					vc.w = MAT_MATTE
					append(&m.verts, Vertex3D{pg_f[i - 1][j], nv, vc, {f32(j) / f32(PF_R), t}})
				}
			}
			for j in 0 ..< PF_R {
				jn := (j + 1) % PF_R
				emit_indexed_tri_out(&m, root_idx, fbase + u32(jn), fbase + u32(j), 1e-18)
			}
			for i in 0 ..< PF_L - 2 {
				r0 := fbase + u32(i * PF_R)
				r1 := fbase + u32((i + 1) * PF_R)
				for j in 0 ..< PF_R {
					jn := (j + 1) % PF_R
					emit_indexed_tri_out(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn), 1e-18)
					emit_indexed_tri_out(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j), 1e-18)
				}
			}
			last_f := fbase + u32((PF_L - 2) * PF_R)
			for j in 0 ..< PF_R {
				jn := (j + 1) % PF_R
				emit_indexed_tri_out(&m, last_f + u32(j), last_f + u32(jn), tip_idx, 1e-18)
			}

			// 36 splayed primary feather barbs tracking exact S-camber bow (18 per vane side, 6-vertex bipyramid)
			for b_s in ([2]f32{-1.0, 1.0}) {
				for kb in 0 ..< 18 {
					tb := 0.240 + 0.030 * f32(kb)
					te := tb + 0.061
					env_b := math.sqrt(4.0 * tb * (1.0 - tb)) * (1.14 - 0.42 * tb)
					env_e := math.sqrt(4.0 * te * (1.0 - te)) * (1.14 - 0.42 * te)
					bow_b := tb * (1.0 - tb) * (0.110 - 0.160 * tb)
					bow_e := te * (1.0 - te) * (0.110 - 0.160 * te)
					Cb := lerp_vec3(r_p, t_p, tb) + V_f * bow_b
					Ce := lerp_vec3(r_p, t_p, te) + V_f * bow_e
					Wb := (0.034 - 0.007 * u) * env_b
					Hb := 0.007 * env_b
					We := (0.034 - 0.007 * u) * env_e
					He := 0.007 * env_e
					A_b := Cb + U_f * (b_s * 0.17 * Wb) + V_f * (1.03 * Hb)
					Z_b := Ce + U_f * (b_s * 1.075 * We) + V_f * (0.12 * He)
					F_b := safe_norm(Z_b - A_b, T_f)
					L_b := safe_norm(vec3_cross(V_f, F_b), U_f)
					G_b := safe_norm(vec3_cross(F_b, L_b), V_f)
					M_b := A_b + (Z_b - A_b) * 0.43
					bcol := mix_rgb(ink, ink_sh, 0.40 + 0.12 * f32(kb % 3))
					bcol.w = MAT_MATTE
					bb := u32(len(m.verts))
					append(
						&m.verts,
						Vertex3D{A_b, -F_b, bcol, {0, 0}},
						Vertex3D{Z_b,  F_b, bcol, {1, 0}},
						Vertex3D{M_b + L_b * 0.00094,  L_b, bcol, {0.5, 0}},
						Vertex3D{M_b + G_b * 0.00061,  G_b, bcol, {0.5, 0.5}},
						Vertex3D{M_b - L_b * 0.00094, -L_b, bcol, {0.5, 1}},
						Vertex3D{M_b - G_b * 0.00061, -G_b, bcol, {0.5, 0.5}},
					)
					ring_b := [4]u32{bb + 2, bb + 3, bb + 4, bb + 5}
					for ri in 0 ..< 4 {
						rn := (ri + 1) % 4
						emit_indexed_tri_out(&m, bb + 0, ring_b[rn], ring_b[ri], 1e-22)
						emit_indexed_tri_out(&m, bb + 1, ring_b[ri], ring_b[rn], 1e-22)
					}
				}
			}
		}
	}

	return m
}
