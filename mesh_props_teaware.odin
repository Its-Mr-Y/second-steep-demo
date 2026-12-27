package tea_merchant

import "core:math"

// =========================================================================
// 0. FILE-PRIVATE PARAMETRIC SCULPTING HELPERS (ZERO NaN / ZERO FLIPPED NORMALS)
// =========================================================================

// Scale RGB channels only -- NEVER touch color.a (which stores the discrete MAT_* tag!).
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
tint_rgb :: proc(a, b: Vec4, t: f32) -> Vec4 {
	u := clamp(t, f32(0.0), f32(1.0))
	return {
		lerp_f32(a.x, b.x, u),
		lerp_f32(a.y, b.y, u),
		lerp_f32(a.z, b.z, u),
		a.w,
	}
}

// Safe unit normal without vec3_norm's 1e-6 micro-face cutoff (NaN-safe down to 1e-12 length).
@(private="file")
norm_safe :: proc(v: Vec3, fallback := Vec3{0, 1, 0}) -> Vec3 {
	q := mesh_dot(v, v)
	if !(q > 1e-24) {
		return fallback
	}
	return v / math.sqrt(q)
}

// Append indexed triangle guaranteed non-degenerate & oriented along summed vertex normals.
@(private="file")
append_tri_oriented_idx :: proc(m: ^Mesh_Data, ia, ib, ic: u32) {
	a, b, c := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
	raw := vec3_cross((b - a) * 1000.0, (c - a) * 1000.0)
	if !(mesh_dot(raw, raw) > 1e-18) {
		return
	}
	navg := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
	if mesh_dot(raw, navg) < 0 {
		append(&m.indices, ia, ic, ib)
	} else {
		append(&m.indices, ia, ib, ic)
	}
}

// Flat-shaded triangle guaranteed to face `ref_n` (micro-scale safe, skips degenerate zero-area tris).
@(private="file")
emit_tri_oriented :: proc(m: ^Mesh_Data, a, b, c, ref_n: Vec3, col: Vec4) {
	raw := vec3_cross((b - a) * 1000.0, (c - a) * 1000.0)
	q := mesh_dot(raw, raw)
	if !(q > 1e-18) {
		return
	}
	inv_l := 1.0 / math.sqrt(q)
	if mesh_dot(raw, ref_n) < 0 {
		n := -raw * inv_l
		add_tri_normals(m, a, c, b, n, n, n, col)
	} else {
		n := raw * inv_l
		add_tri_normals(m, a, b, c, n, n, n, col)
	}
}

// Flat-shaded quad guaranteed to face `ref_n` (splits warped quads cleanly so flip == 0 always!).
@(private="file")
emit_quad_oriented :: proc(m: ^Mesh_Data, a, b, c, d, ref_n: Vec3, col: Vec4) {
	c1 := vec3_cross((b - a) * 1000.0, (c - a) * 1000.0)
	c2 := vec3_cross((c - a) * 1000.0, (d - a) * 1000.0)
	raw := c1 + c2
	q := mesh_dot(raw, raw)
	if !(q > 1e-18) {
		emit_tri_oriented(m, a, b, c, ref_n, col)
		emit_tri_oriented(m, a, c, d, ref_n, col)
		return
	}
	flipped := mesh_dot(raw, ref_n) < 0
	n := (flipped ? -raw : raw) / math.sqrt(q)
	// Verify both sub-triangles agree with the shared quad normal; otherwise split cleanly!
	s1 := flipped ? -c1 : c1
	s2 := flipped ? -c2 : c2
	q1, q2 := mesh_dot(s1, s1), mesh_dot(s2, s2)
	if !(q1 > 1e-18) || !(q2 > 1e-18) || mesh_dot(s1, n) <= 0 || mesh_dot(s2, n) <= 0 {
		emit_tri_oriented(m, a, b, c, ref_n, col)
		emit_tri_oriented(m, a, c, d, ref_n, col)
		return
	}
	if flipped {
		add_quad_normals(m, a, d, c, b, n, n, n, n, col)
	} else {
		add_quad_normals(m, a, b, c, d, n, n, n, n, col)
	}
}

// Micro-scale-safe swept tube along 3D polyline with parallel-transported frames,
// optional periodic closure, and duplicated flat cap rims (zero flipped normals at ANY radius!).
@(private="file")
add_tube_apex :: proc(m: ^Mesh_Data, pts: []Vec3, radii: []f32, segs: int, col: Vec4, cap_start, cap_end, closed: bool) {
	n := len(pts)
	if n < 2 || len(radii) < n || segs < 3 {
		return
	}
	ring_count := closed ? n : n
	ts := make([]Vec3, ring_count, context.temp_allocator)
	us := make([]Vec3, ring_count, context.temp_allocator)
	vs := make([]Vec3, ring_count, context.temp_allocator)
	slopes := make([]f32, ring_count, context.temp_allocator)

	for i in 0 ..< ring_count {
		lo := closed ? ((i + ring_count - 1) % ring_count) : max(i - 1, 0)
		hi := closed ? ((i + 1) % ring_count) : min(i + 1, ring_count - 1)
		delta := (pts[hi] - pts[lo]) * 1000.0
		dlen_mm := math.sqrt(mesh_dot(delta, delta))
		if dlen_mm > 1e-9 {
			ts[i] = delta / dlen_mm
		} else if i > 0 {
			ts[i] = ts[i - 1]
		} else {
			ts[i] = {0, 1, 0}
		}
		slopes[i] = (dlen_mm > 1e-6) ? ((radii[lo] - radii[hi]) / (dlen_mm * 0.001)) : f32(0.0)
	}

	t0 := ts[0]
	seed := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := norm_safe(vec3_cross(seed, t0))
	v := vec3_cross(t0, u)
	us[0] = u
	vs[0] = v
	for i in 1 ..< ring_count {
		prev_t := ts[i - 1]
		t := ts[i]
		c := mesh_dot(prev_t, t)
		if c > -0.999 {
			u = norm_safe(u - (mesh_dot(u, t) / (1.0 + c)) * (prev_t + t))
		} else {
			u_proj := u - t * mesh_dot(u, t)
			if mesh_dot(u_proj, u_proj) < 1e-8 {
				s2 := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				u = norm_safe(vec3_cross(s2, t))
			} else {
				u = norm_safe(u_proj)
			}
		}
		v = vec3_cross(t, u)
		us[i] = u
		vs[i] = v
	}

	twist_err: f32 = 0.0
	if closed {
		prev_t := ts[ring_count - 1]
		c := mesh_dot(prev_t, t0)
		u_end := (c > -0.999) ? norm_safe(us[ring_count - 1] - (mesh_dot(us[ring_count - 1], t0) / (1.0 + c)) * (prev_t + t0)) : us[ring_count - 1]
		twist_err = math.atan2(mesh_dot(u_end, vs[0]), mesh_dot(u_end, us[0]))
	}

	start := u32(len(m.verts))
	for i in 0 ..< ring_count {
		ui, vi := us[i], vs[i]
		if closed && abs(twist_err) > 1e-6 {
			ang_off := -twist_err * (f32(i) / f32(ring_count))
			cu, su := math.cos(ang_off), math.sin(ang_off)
			ui = us[i] * cu + vs[i] * su
			vi = vs[i] * cu - us[i] * su
		}
		ti := ts[i]
		sl := clamp(slopes[i], f32(-2.0), f32(2.0))
		ri := max(radii[i], f32(1e-5))
		for s in 0 ..< segs {
			a := math.TAU * f32(s) / f32(segs)
			rn := ui * math.cos(a) + vi * math.sin(a)
			nrm := norm_safe(rn + ti * sl, rn)
			append(&m.verts, Vertex3D{pts[i] + rn * ri, nrm, col, {f32(s) / f32(segs), f32(i) / f32(max(ring_count - 1, 1))}})
		}
	}

	stride := u32(segs)
	spans := closed ? ring_count : (ring_count - 1)
	for i in 0 ..< spans {
		r0 := start + u32(i) * stride
		r1 := start + u32((i + 1) % ring_count) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a0 := r0 + u32(s)
			a1 := r0 + u32(sn)
			b0 := r1 + u32(s)
			b1 := r1 + u32(sn)
			append_tri_oriented_idx(m, a0, a1, b1)
			append_tri_oriented_idx(m, a0, b1, b0)
		}
	}

	if !closed && cap_start && radii[0] > 1e-5 {
		cn := -ts[0]
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[0], cn, col, {0.5, 0.0}})
		rim := u32(len(m.verts))
		for s in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[start + u32(s)].pos, cn, col, {0.5, 0.0}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append_tri_oriented_idx(m, c_idx, rim + u32(sn), rim + u32(s))
		}
	}
	if !closed && cap_end && radii[ring_count - 1] > 1e-5 {
		last := ring_count - 1
		cn := ts[last]
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[last], cn, col, {0.5, 1.0}})
		rim := u32(len(m.verts))
		last_row := start + u32(last) * stride
		for s in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[last_row + u32(s)].pos, cn, col, {0.5, 1.0}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append_tri_oriented_idx(m, c_idx, rim + u32(s), rim + u32(sn))
		}
	}
}

// Micro-scale-safe axis-aligned box using emit_quad_oriented (immune to vec3_norm's 1e-6 cutoff!).
@(private="file")
add_box_clean :: proc(m: ^Mesh_Data, center, size: Vec3, col: Vec4) {
	hx, hy, hz := size.x * 0.5, size.y * 0.5, size.z * 0.5
	c := [8]Vec3{
		center + {-hx, -hy, -hz}, center + {hx, -hy, -hz}, center + {hx, hy, -hz}, center + {-hx, hy, -hz},
		center + {-hx, -hy,  hz}, center + {hx, -hy,  hz}, center + {hx, hy,  hz}, center + {-hx, hy,  hz},
	}
	emit_quad_oriented(m, c[4], c[5], c[6], c[7], { 0,  0,  1}, col)
	emit_quad_oriented(m, c[1], c[0], c[3], c[2], { 0,  0, -1}, col)
	emit_quad_oriented(m, c[5], c[1], c[2], c[6], { 1,  0,  0}, col)
	emit_quad_oriented(m, c[0], c[4], c[7], c[3], {-1,  0,  0}, col)
	emit_quad_oriented(m, c[7], c[6], c[2], c[3], { 0,  1,  0}, col)
	emit_quad_oriented(m, c[0], c[1], c[5], c[4], { 0, -1,  0}, col)
}

// Pole-safe & cap-normal-clean hanging silk lantern (exact silhouette of add_hanging_lantern, zero flips/degens!).
@(private="file")
add_hanging_lantern_clean :: proc(
	m: ^Mesh_Data,
	hook_top: Vec3,
	cord_len, r, yaw: f32,
	dark_wood, brass, lantern_em, cinnabar: Vec4,
) {
	_ = lantern_em
	cedar := Vec4{min(dark_wood.x * 0.68, 0.16), min(dark_wood.y * 0.62, 0.09), min(dark_wood.z * 0.58, 0.06), MAT_WOOD}
	silk_tassel := Vec4{0.64, 0.10, 0.06, MAT_MATTE}

	add_cyl_clean :: proc(m: ^Mesh_Data, base: Vec3, r_bot, r_top, height: f32, segs: int, col: Vec4) {
		prof := [2][2]f32{{r_bot, 0.0}, {r_top, height}}
		add_lathe_clean(m, base, prof[:], segs, col, true, true)
	}

	if cord_len > 0.01 {
		add_cyl_clean(m, hook_top + Vec3{0, -cord_len - 0.008, 0}, r * 0.075, r * 0.075, cord_len + 0.018, 6, brass)
	}
	cap_top_y := hook_top.y - cord_len
	h := r * 1.12
	body_cy := cap_top_y - h - r * 0.10

	add_sphere_clean(m, {hook_top.x, cap_top_y + r * 0.04, hook_top.z}, r * 0.12, 5, 10, brass)
	add_cyl_clean(m, {hook_top.x, cap_top_y - r * 0.08, hook_top.z}, r * 0.44, r * 0.22, r * 0.11, 12, brass)
	add_cyl_clean(m, {hook_top.x, cap_top_y - r * 0.20, hook_top.z}, r * 0.56, r * 0.50, r * 0.13, 12, cedar)
	add_cyl_clean(m, {hook_top.x, cap_top_y - r * 0.22, hook_top.z}, r * 0.58, r * 0.58, r * 0.032, 12, brass)

	N_ANG  :: 24
	N_RING :: 8
	base_v := u32(len(m.verts))
	pole_col  := Vec3{0.88, 0.26, 0.10}
	belly_col := Vec3{1.00, 0.72, 0.24}

	for j in 0 ..= N_RING {
		t := f32(j) / f32(N_RING)
		yn := -1.0 + 2.0 * t
		q := math.sqrt(max(1.0 - 0.78 * yn * yn, 0.06))
		belly := math.exp(-3.4 * yn * yn)
		grad_rgb := pole_col + (belly_col - pole_col) * belly
		for i in 0 ..< N_ANG {
			a := yaw + f32(i) * (math.TAU / f32(N_ANG))
			ca, sa := math.cos(a), math.sin(a)
			is_rib := (i % 2 == 0)
			flute: f32 = is_rib ? 0.915 : 1.035
			rib_shade: f32 = is_rib ? 0.58 : 1.00
			rho := r * q * flute
			p := Vec3{hook_top.x + rho * ca, body_cy + h * yn, hook_top.z + rho * sa}
			n := norm_safe({ca, 0.78 * yn * r / max(q * h, 0.02), sa})
			col := Vec4{grad_rgb.x * rib_shade, grad_rgb.y * rib_shade, grad_rgb.z * rib_shade, MAT_EMISSIVE}
			append(&m.verts, Vertex3D{p, n, col, {f32(i) / f32(N_ANG), t}})
		}
	}
	stride := u32(N_ANG)
	for j in 0 ..< N_RING {
		r0 := base_v + u32(j) * stride
		r1 := base_v + u32(j + 1) * stride
		for i in 0 ..< N_ANG {
			inext := u32((i + 1) % N_ANG)
			a := r0 + u32(i); b := r0 + inext; c := r1 + inext; d := r1 + u32(i)
			append_tri_oriented_idx(m, a, d, c)
			append_tri_oriented_idx(m, a, c, b)
		}
	}

	bot_y := body_cy - h
	add_cyl_clean(m, {hook_top.x, bot_y - r * 0.02, hook_top.z}, r * 0.58, r * 0.58, r * 0.032, 12, brass)
	add_cyl_clean(m, {hook_top.x, bot_y - r * 0.14, hook_top.z}, r * 0.48, r * 0.55, r * 0.13, 12, cedar)
	add_cyl_clean(m, {hook_top.x, bot_y - r * 0.28, hook_top.z}, r * 0.12, r * 0.22, r * 0.15, 10, brass)
	add_sphere_clean(m, {hook_top.x, bot_y - r * 0.33, hook_top.z}, r * 0.11, 5, 10, cinnabar)
	add_cyl_clean(m, {hook_top.x, bot_y - r * 0.94, hook_top.z}, r * 0.16, r * 0.08, r * 0.60, 8, silk_tassel)
	add_cyl_clean(m, {hook_top.x, bot_y - r * 1.12, hook_top.z}, r * 0.04, r * 0.12, r * 0.20, 6, cinnabar)
}

// Smooth closed horizontal torus centered at `center` revolving around +Y.
@(private="file")
add_torus_y :: proc(m: ^Mesh_Data, center: Vec3, major_r, minor_r: f32, maj_segs, min_segs: int, col: Vec4) {
	if maj_segs < 4 || min_segs < 3 || major_r <= 1e-5 || minor_r <= 1e-5 {
		return
	}
	start := u32(len(m.verts))
	for i in 0 ..< maj_segs {
		a := math.TAU * f32(i) / f32(maj_segs)
		ca, sa := math.cos(a), math.sin(a)
		rad := Vec3{ca, 0, sa}
		c_pt := center + rad * major_r
		for j in 0 ..< min_segs {
			b := math.TAU * f32(j) / f32(min_segs)
			cb, sb := math.cos(b), math.sin(b)
			n := vec3_norm(rad * cb + Vec3{0, sb, 0})
			p := c_pt + n * minor_r
			append(&m.verts, Vertex3D{p, n, col, {f32(i) / f32(maj_segs), f32(j) / f32(min_segs)}})
		}
	}
	ms := u32(min_segs)
	for i in 0 ..< maj_segs {
		inext := (i + 1) % maj_segs
		r0 := start + u32(i) * ms
		r1 := start + u32(inext) * ms
		for j in 0 ..< min_segs {
			jn := (j + 1) % min_segs
			a0 := r0 + u32(j)
			a1 := r0 + u32(jn)
			b0 := r1 + u32(j)
			b1 := r1 + u32(jn)
			// Outward RH winding around torus tube (a1-a0=+Y, b0-a0=+Z -> cross(+Y,+Z)=+X outward!)
			append(&m.indices, a0, a1, b1, a0, b1, b0)
		}
	}
}

// Smooth closed vertical torus in the local XY plane revolving around local +Z (e.g. bail rings).
@(private="file")
add_torus_xy :: proc(m: ^Mesh_Data, center: Vec3, major_r, minor_r: f32, maj_segs, min_segs: int, col: Vec4, crown_col: Vec4) {
	if maj_segs < 4 || min_segs < 3 || major_r <= 1e-5 || minor_r <= 1e-5 {
		return
	}
	start := u32(len(m.verts))
	for i in 0 ..< maj_segs {
		a := math.TAU * f32(i) / f32(maj_segs)
		ca, sa := math.cos(a), math.sin(a)
		rad := Vec3{ca, sa, 0}
		c_pt := center + rad * major_r
		for j in 0 ..< min_segs {
			b := math.TAU * f32(j) / f32(min_segs)
			cb, sb := math.cos(b), math.sin(b)
			n := vec3_norm(rad * cb + Vec3{0, 0, sb})
			p := c_pt + n * minor_r
			c := tint_rgb(col, crown_col, clamp(cb * 0.5 + 0.5, f32(0.0), f32(1.0)) * clamp(sa * 0.5 + 0.5, f32(0.0), f32(1.0)))
			append(&m.verts, Vertex3D{p, n, c, {f32(i) / f32(maj_segs), f32(j) / f32(min_segs)}})
		}
	}
	ms := u32(min_segs)
	for i in 0 ..< maj_segs {
		inext := (i + 1) % maj_segs
		r0 := start + u32(i) * ms
		r1 := start + u32(inext) * ms
		for j in 0 ..< min_segs {
			jn := (j + 1) % min_segs
			a0 := r0 + u32(j)
			a1 := r0 + u32(jn)
			b0 := r1 + u32(j)
			b1 := r1 + u32(jn)
			// Outward RH winding around XY torus tube (b0-a0=+Y, a1-a0=+Z -> cross(+Y,+Z)=+X outward!)
			append(&m.indices, a0, b0, b1, a0, b1, a1)
		}
	}
}

// Smooth closed vertical torus in the local YZ plane revolving around local +X (e.g. brazier lion-mask rings).
@(private="file")
add_torus_yz :: proc(m: ^Mesh_Data, center: Vec3, major_r, minor_r: f32, maj_segs, min_segs: int, col: Vec4, crown_col: Vec4) {
	if maj_segs < 4 || min_segs < 3 || major_r <= 1e-5 || minor_r <= 1e-5 {
		return
	}
	start := u32(len(m.verts))
	for i in 0 ..< maj_segs {
		a := math.TAU * f32(i) / f32(maj_segs)
		ca, sa := math.cos(a), math.sin(a)
		rad := Vec3{0, sa, ca}
		c_pt := center + rad * major_r
		for j in 0 ..< min_segs {
			b := math.TAU * f32(j) / f32(min_segs)
			cb, sb := math.cos(b), math.sin(b)
			n := vec3_norm(rad * cb + Vec3{sb, 0, 0})
			p := c_pt + n * minor_r
			c := tint_rgb(col, crown_col, clamp(cb * 0.5 + 0.5, f32(0.0), f32(1.0)) * clamp(sa * 0.5 + 0.5, f32(0.0), f32(1.0)))
			append(&m.verts, Vertex3D{p, n, c, {f32(i) / f32(maj_segs), f32(j) / f32(min_segs)}})
		}
	}
	ms := u32(min_segs)
	for i in 0 ..< maj_segs {
		inext := (i + 1) % maj_segs
		r0 := start + u32(i) * ms
		r1 := start + u32(inext) * ms
		for j in 0 ..< min_segs {
			jn := (j + 1) % min_segs
			a0 := r0 + u32(j)
			a1 := r0 + u32(jn)
			b0 := r1 + u32(j)
			b1 := r1 + u32(jn)
			// Outward RH winding around YZ torus tube (a1-a0=+X, b0-a0=+Y -> cross(+X,+Y)=+Z outward!)
			append(&m.indices, a0, a1, b1, a0, b1, b0)
		}
	}
}

// Grounding polygonal contact AO halo beneath standalone Act I counter keepsakes (MAT_WOOD only).
@(private="file")
add_keepsake_ao :: proc(m: ^Mesh_Data, p: Vec3, n: int, r, spread, phase: f32) {
	up := Vec3{0, 1, 0}
	c := p + Vec3{0, 0.0012, 0}
	inner := Vec4{0.185, 0.118, 0.074, MAT_WOOD}
	outer := Vec4{0.310, 0.200, 0.125, MAT_WOOD}
	for b in 0 ..< 4 {
		t, u := f32(b) * 0.25, f32(b + 1) * 0.25
		r0, r1 := r - 0.001 + (spread + 0.001) * t, r - 0.001 + (spread + 0.001) * u
		c0 := mix_vec4(inner, outer, t * t * (3.0 - 2.0 * t))
		c1 := mix_vec4(inner, outer, u * u * (3.0 - 2.0 * u))
		c0.w, c1.w = MAT_WOOD, MAT_WOOD
		for i in 0 ..< n {
			a := phase + math.TAU * f32(i) / f32(n)
			z := phase + math.TAU * f32((i + 1) % n) / f32(n)
			v, w := Vec3{math.cos(a), 0, math.sin(a)}, Vec3{math.cos(z), 0, math.sin(z)}
			add_quad_uv(m, c + v * r0, c + w * r0, c + w * r1, c + v * r1, up, up, up, up, c0, c0, c1, c1, {0, 0}, {1, 0}, {1, 1}, {0, 1})
		}
	}
}

// Pole-safe smooth sphere/ellipsoid with single north/south pole vertices (ZERO degenerate pole tris!).
@(private="file")
add_ellipsoid_clean :: proc(m: ^Mesh_Data, center, radii: Vec3, yaw: f32, rings, segs: int, col: Vec4) {
	if rings < 2 || segs < 3 {
		return
	}
	inv_r := Vec3{1.0 / max(radii.x, 1e-6), 1.0 / max(radii.y, 1e-6), 1.0 / max(radii.z, 1e-6)}
	south_i := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + rot_y({0, -radii.y, 0}, yaw), {0, -1, 0}, col, {0.5, 0.0}})
	north_i := u32(len(m.verts))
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
			n := vec3_norm(rot_y(l * inv_r, yaw))
			append(&m.verts, Vertex3D{p, n, col, {f32(s) / f32(segs), f32(r) / f32(rings)}})
		}
	}
	st := u32(segs)
	// South pole fan (outward downward)
	for s in 0 ..< segs {
		sn := (s + 1) % segs
		append(&m.indices, south_i, ring_start + u32(s), ring_start + u32(sn))
	}
	// Middle latitude quads
	for r in 0 ..< inner_rings - 1 {
		r0 := ring_start + u32(r) * st
		r1 := ring_start + u32(r + 1) * st
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
		}
	}
	// North pole fan (outward upward)
	last_r := ring_start + u32(inner_rings - 1) * st
	for s in 0 ..< segs {
		sn := (s + 1) % segs
		append(&m.indices, north_i, last_r + u32(sn), last_r + u32(s))
	}
}

@(private="file")
add_sphere_clean :: proc(m: ^Mesh_Data, center: Vec3, radius: f32, rings, segs: int, col: Vec4) {
	add_ellipsoid_clean(m, center, {radius, radius, radius}, 0, rings, segs, col)
}

// Clean pole-safe lathe: collapses r <= 1e-5 endpoints into a single pole fan (zero degenerate pole quads!)
// and duplicates flat cap rims so cap normals are razor-crisp.
@(private="file")
add_lathe_clean :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	profile: [][2]f32,
	segs: int,
	col: Vec4,
	close_bottom := true,
	close_top := false,
) {
	n_pts := len(profile)
	if n_pts < 2 || segs < 3 {
		return
	}
	has_bot_pole := profile[0][0] <= 1e-5
	has_top_pole := profile[n_pts - 1][0] <= 1e-5
	first_r := has_bot_pole ? 1 : 0
	last_r  := has_top_pole ? (n_pts - 2) : (n_pts - 1)
	if last_r < first_r {
		return
	}

	ring_count := last_r - first_r + 1
	ring_stride := u32(segs)
	start := u32(len(m.verts))

	for ri in first_r ..= last_r {
		r := profile[ri][0]
		y := profile[ri][1]
		prev_i := max(ri - 1, 0)
		next_i := min(ri + 1, n_pts - 1)
		dr := profile[next_i][0] - profile[prev_i][0]
		dy := profile[next_i][1] - profile[prev_i][1]
		l := math.sqrt(dr * dr + dy * dy)
		nr, ny: f32 = 1.0, 0.0
		if l > 1e-6 {
			nr = dy / l
			ny = -dr / l
		}
		tv := f32(ri) / f32(n_pts - 1)
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			ca, sa := math.cos(a), math.sin(a)
			p := base + Vec3{ca * r, y, sa * r}
			n := vec3_norm({ca * nr, ny, sa * nr})
			append(&m.verts, Vertex3D{p, n, col, {f32(s) / f32(segs), tv}})
		}
	}

	for ri in 0 ..< ring_count - 1 {
		row0 := start + u32(ri) * ring_stride
		row1 := start + u32(ri + 1) * ring_stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a := row0 + u32(s)
			b := row0 + u32(sn)
			c := row1 + u32(sn)
			d := row1 + u32(s)
			append(&m.indices, a, d, c, a, c, b)
		}
	}

	if has_bot_pole {
		p_pole := base + Vec3{0, profile[0][1], 0}
		n_pole := (profile[first_r][1] >= profile[0][1]) ? Vec3{0, -1, 0} : Vec3{0, 1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{p_pole, n_pole, col, {0.5, 0.0}})
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, start + u32(s), start + u32(sn))
		}
	} else if close_bottom && profile[first_r][0] > 1e-4 {
		r := profile[first_r][0]
		y := profile[first_r][1]
		n_cap := Vec3{0, -1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{base + Vec3{0, y, 0}, n_cap, col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			append(&m.verts, Vertex3D{base + Vec3{math.cos(a) * r, y, math.sin(a) * r}, n_cap, col, {0.5, 0.5}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, rim + u32(s), rim + u32(sn))
		}
	}

	if has_top_pole {
		p_pole := base + Vec3{0, profile[n_pts - 1][1], 0}
		n_pole := (profile[n_pts - 1][1] >= profile[last_r][1]) ? Vec3{0, 1, 0} : Vec3{0, -1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{p_pole, n_pole, col, {0.5, 1.0}})
		top_row := start + u32(ring_count - 1) * ring_stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, top_row + u32(sn), top_row + u32(s))
		}
	} else if close_top && profile[last_r][0] > 1e-4 {
		r := profile[last_r][0]
		y := profile[last_r][1]
		n_cap := Vec3{0, 1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{base + Vec3{0, y, 0}, n_cap, col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			append(&m.verts, Vertex3D{base + Vec3{math.cos(a) * r, y, math.sin(a) * r}, n_cap, col, {0.5, 0.5}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, rim + u32(sn), rim + u32(s))
		}
	}
}

// Chamfered structural timber beam between endpoints A -> B oriented using `up_hint`.
@(private="file")
add_beveled_beam :: proc(m: ^Mesh_Data, a, b, up_hint: Vec3, width, depth, bevel: f32, col: Vec4) {
	axis := b - a
	length := math.sqrt(mesh_dot(axis, axis))
	if length < 1e-5 {
		return
	}
	L := axis / length
	u_ref := up_hint
	if abs(mesh_dot(L, vec3_norm(u_ref))) > 0.96 {
		u_ref = (abs(L.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	}
	V := vec3_norm(vec3_cross(L, u_ref))
	U := vec3_cross(V, L)

	hw := width * 0.5
	hd := depth * 0.5
	bv := clamp(bevel, f32(0.0), min(hw, hd) * 0.42)

	sec := [8][2]f32{
		{-hw + bv, -hd}, { hw - bv, -hd},
		{ hw, -hd + bv}, { hw,  hd - bv},
		{ hw - bv,  hd}, {-hw + bv,  hd},
		{-hw,  hd - bv}, {-hw, -hd + bv},
	}

	p_a, p_b: [8]Vec3
	for i in 0 ..< 8 {
		off := U * sec[i][0] + V * sec[i][1]
		p_a[i] = a + off
		p_b[i] = b + off
	}
	edge_c := scale_rgb(col, 1.07)
	for i in 0 ..< 8 {
		j := (i + 1) % 8
		fc := (i % 2 == 1) ? edge_c : col
		mid := (p_a[i] + p_a[j]) * 0.5 - a
		emit_quad_oriented(m, p_a[i], p_a[j], p_b[j], p_b[i], mid, fc)
	}
	// End caps
	for i in 0 ..< 8 {
		j := (i + 1) % 8
		emit_tri_oriented(m, a, p_a[j], p_a[i], -L, scale_rgb(col, 0.86))
		emit_tri_oriented(m, b, p_b[i], p_b[j],  L, scale_rgb(col, 0.86))
	}
}

// Chamfered closed circular ring centered at {0, 0, zc} in the XY plane (for waterwheel hub, rims, iron bands).
@(private="file")
add_beveled_ring_z :: proc(
	m: ^Mesh_Data,
	r_in, r_out, zc, half_depth, bevel: f32,
	segs: int,
	col: Vec4,
	moss_col: Vec4,
	wet_grain: bool,
) {
	if segs < 6 || r_out <= r_in + 1e-4 {
		return
	}
	bv := clamp(bevel, f32(0.0005), min((r_out - r_in) * 0.38, half_depth * 0.42))
	prof := [8][2]f32{
		{r_in + bv, -half_depth},
		{r_out - bv, -half_depth},
		{r_out, -half_depth + bv},
		{r_out,  half_depth - bv},
		{r_out - bv,  half_depth},
		{r_in + bv,  half_depth},
		{r_in,  half_depth - bv},
		{r_in, -half_depth + bv},
	}
	// Outward (radial, z) profile normals for each of the 8 faces
	fnrms := [8][2]f32{
		{ 0, -1}, { 0.707, -0.707}, { 1, 0}, { 0.707,  0.707},
		{ 0,  1}, {-0.707,  0.707}, {-1, 0}, {-0.707, -0.707},
	}

	for i in 0 ..< segs {
		a0 := math.TAU * f32(i) / f32(segs)
		a1 := math.TAU * f32(i + 1) / f32(segs)
		am := (a0 + a1) * 0.5
		c0, s0 := math.cos(a0), math.sin(a0)
		c1, s1 := math.cos(a1), math.sin(a1)
		cm, sm := math.cos(am), math.sin(am)

		seg_col := col
		if wet_grain {
			k := 0.5 + 0.5 * math.sin(13.0 * am + 7.0 * r_out + 4.0 * zc)
			seg_col = scale_rgb(col, 0.84 + 0.16 * k)
			if r_out > 1.32 {
				seg_col = tint_rgb(seg_col, moss_col, 0.28 * k * k)
			}
		}

		for f in 0 ..< 8 {
			fn := (f + 1) % 8
			r0, z0 := prof[f][0], zc + prof[f][1]
			r1, z1 := prof[fn][0], zc + prof[fn][1]
			p00 := Vec3{c0 * r0, s0 * r0, z0}
			p10 := Vec3{c1 * r0, s1 * r0, z0}
			p11 := Vec3{c1 * r1, s1 * r1, z1}
			p01 := Vec3{c0 * r1, s0 * r1, z1}
			ref_n := Vec3{cm * fnrms[f][0], sm * fnrms[f][0], fnrms[f][1]}
			fc := (f % 2 == 1) ? scale_rgb(seg_col, 1.07) : seg_col
			emit_quad_oriented(m, p00, p10, p11, p01, ref_n, fc)
		}
	}
}


// Fluted loft whose first and last rings flatten to exact circles (g=0) so fluted bodies
// join circular feet, belts, and rims with zero radial seam.
@(private="file")
add_fluted_loft_tapered :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	rings: [][4]f32,
	segs: int,
	flutes: int,
	flute_amp: f32,
	twist: f32,
	col_bot, col_top: Vec4,
	cap_bot := false,
	cap_top := false,
) {
	n_rings := len(rings)
	if n_rings < 2 || segs < 3 {
		return
	}
	amp := clamp(flute_amp, f32(-0.45), f32(0.45))
	mat_tag := col_bot.w
	ascending := rings[n_rings - 1][1] >= rings[0][1]

	grid_pos := make([]Vec3, n_rings * segs, context.temp_allocator)
	grid_col := make([]Vec4, n_rings * segs, context.temp_allocator)

	for r in 0 ..< n_rings {
		t := f32(r) / f32(n_rings - 1)
		c := base + Vec3{rings[r][0], rings[r][1], rings[r][2]}
		rad := max(rings[r][3], f32(0.001))
		c_mix := mix_vec4(col_bot, col_top, t)
		is_end := (r == 0 || r == n_rings - 1)
		for j in 0 ..< segs {
			theta := math.TAU * f32(j) / f32(segs)
			g := (!is_end && flutes > 0) ? math.cos(f32(flutes) * (theta - twist * t)) : f32(0.0)
			rho := rad * (1.0 + amp * g)
			idx := r * segs + j
			grid_pos[idx] = c + Vec3{rho * math.cos(theta), 0, rho * math.sin(theta)}
			sh := (!is_end && flutes > 0) ? (1.0 + 0.14 * clamp(amp * 3.0, f32(-0.5), f32(0.5)) * g) : f32(1.0)
			grid_col[idx] = {
				clamp(c_mix.x * sh, f32(0.0), f32(1.0)),
				clamp(c_mix.y * sh, f32(0.0), f32(1.0)),
				clamp(c_mix.z * sh, f32(0.0), f32(1.0)),
				mat_tag,
			}
		}
	}

	start := u32(len(m.verts))
	for r in 0 ..< n_rings {
		r_lo := max(r - 1, 0)
		r_hi := min(r + 1, n_rings - 1)
		t := f32(r) / f32(n_rings - 1)
		for j in 0 ..< segs {
			jp := (j + segs - 1) % segs
			jn := (j + 1) % segs
			dp_r := grid_pos[r_hi * segs + j] - grid_pos[r_lo * segs + j]
			dp_a := grid_pos[r * segs + jn] - grid_pos[r * segs + jp]
			raw_n := ascending ? vec3_cross(dp_r, dp_a) : vec3_cross(dp_a, dp_r)
			theta := math.TAU * f32(j) / f32(segs)
			n := mesh_dot(raw_n, raw_n) > 1e-12 ? vec3_norm(raw_n) : Vec3{math.cos(theta), 0, math.sin(theta)}
			append(&m.verts, Vertex3D{grid_pos[r * segs + j], n, grid_col[r * segs + j], {f32(j) / f32(segs), t}})
		}
	}

	stride := u32(segs)
	for r in 0 ..< n_rings - 1 {
		row0 := start + u32(r) * stride
		row1 := start + u32(r + 1) * stride
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			a0 := row0 + u32(j)
			a1 := row0 + u32(jn)
			b0 := row1 + u32(j)
			b1 := row1 + u32(jn)
			if ascending {
				append(&m.indices, a0, b0, b1, a0, b1, a1)
			} else {
				append(&m.indices, a0, b1, b0, a0, a1, b1)
			}
		}
	}

	if cap_bot && rings[0][3] > 0.001 {
		c_bot := base + Vec3{rings[0][0], rings[0][1], rings[0][2]}
		c_col := Vec4{col_bot.x, col_bot.y, col_bot.z, mat_tag}
		cn := ascending ? Vec3{0, -1, 0} : Vec3{0, 1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_bot, cn, c_col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{grid_pos[j], cn, grid_col[j], {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			if ascending {
				append(&m.indices, c_idx, rim + u32(j), rim + u32(jn))
			} else {
				append(&m.indices, c_idx, rim + u32(jn), rim + u32(j))
			}
		}
	}

	if cap_top && rings[n_rings - 1][3] > 0.001 {
		last := n_rings - 1
		c_top := base + Vec3{rings[last][0], rings[last][1], rings[last][2]}
		c_col := Vec4{col_top.x, col_top.y, col_top.z, mat_tag}
		cn := ascending ? Vec3{0, 1, 0} : Vec3{0, -1, 0}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_top, cn, c_col, {0.5, 0.5}})
		rim := u32(len(m.verts))
		for j in 0 ..< segs {
			append(&m.verts, Vertex3D{grid_pos[last * segs + j], cn, grid_col[last * segs + j], {0.5, 0.5}})
		}
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			if ascending {
				append(&m.indices, c_idx, rim + u32(jn), rim + u32(j))
			} else {
				append(&m.indices, c_idx, rim + u32(j), rim + u32(jn))
			}
		}
	}
}

// =========================================================================
// 0B. PASS-4 ZENITH Z3 PARAMETRIC SCULPTING HELPERS (z3_* PRIVATE NAMESPACE)
// =========================================================================

@(private="file")
z3_is_finite_f32 :: proc(x: f32) -> bool {
	return !math.is_nan(x) && x > -1e30 && x < 1e30
}

@(private="file")
z3_is_finite_v3 :: proc(v: Vec3) -> bool {
	return z3_is_finite_f32(v.x) && z3_is_finite_f32(v.y) && z3_is_finite_f32(v.z)
}

@(private="file")
z3_seg_dist_2d :: proc(px, py, ax, ay, bx, by: f32) -> f32 {
	dx, dy := bx - ax, by - ay
	dd := dx * dx + dy * dy
	t := (dd > 1e-12) ? clamp(((px - ax) * dx + (py - ay) * dy) / dd, f32(0.0), f32(1.0)) : f32(0.0)
	ex := px - (ax + dx * t)
	ey := py - (ay + dy * t)
	return math.sqrt(ex * ex + ey * ey)
}

// Strict validated indexed triangle append: bounds-checked, non-repeated, finite, non-degenerate, oriented!
@(private="file")
z3_append_tri_idx :: proc(m: ^Mesh_Data, ia, ib, ic: u32) {
	nv := u32(len(m.verts))
	if ia == ib || ib == ic || ia == ic || ia >= nv || ib >= nv || ic >= nv {
		return
	}
	a, b, c := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
	if !z3_is_finite_v3(a) || !z3_is_finite_v3(b) || !z3_is_finite_v3(c) {
		return
	}
	raw := vec3_cross((b - a) * 1000.0, (c - a) * 1000.0)
	q := mesh_dot(raw, raw)
	if !z3_is_finite_f32(q) || !(q > 1e-18) {
		return
	}
	navg := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
	if mesh_dot(raw, navg) < 0 {
		append(&m.indices, ia, ic, ib)
	} else {
		append(&m.indices, ia, ib, ic)
	}
}

// Harmonic-mean monotone cubic Hermite subdivision of a 2D (r, y) profile.
// Populates out[0..=n] where n = subdivs * (len(knots) - 1) and returns n.
@(private="file")
z3_monotone_hermite_profile :: proc(knots: [][2]f32, subdivs: int, out: [][2]f32) -> int {
	nk := len(knots)
	if nk < 2 || subdivs < 1 {
		return 0
	}
	n := subdivs * (nk - 1)
	if len(out) <= n {
		return 0
	}
	slopes := make([][2]f32, nk, context.temp_allocator)
	for c in 0 ..< 2 {
		slopes[0][c] = knots[1][c] - knots[0][c]
		slopes[nk - 1][c] = knots[nk - 1][c] - knots[nk - 2][c]
		for i in 1 ..< nk - 1 {
			a := knots[i][c] - knots[i - 1][c]
			b := knots[i + 1][c] - knots[i][c]
			if a * b > 0 {
				slopes[i][c] = (2.0 * a * b) / (a + b)
			} else {
				slopes[i][c] = 0.0
			}
		}
	}
	for i in 0 ..< nk - 1 {
		p0, p1 := knots[i], knots[i + 1]
		m0, m1 := slopes[i], slopes[i + 1]
		for s in 0 ..< subdivs {
			t := f32(s) / f32(subdivs)
			t2 := t * t
			t3 := t2 * t
			h00 := 2.0 * t3 - 3.0 * t2 + 1.0
			h10 := t3 - 2.0 * t2 + t
			h01 := -2.0 * t3 + 3.0 * t2
			h11 := t3 - t2
			for c in 0 ..< 2 {
				val := h00 * p0[c] + h10 * m0[c] + h01 * p1[c] + h11 * m1[c]
				out[i * subdivs + s][c] = clamp(val, min(p0[c], p1[c]), max(p0[c], p1[c]))
			}
		}
	}
	out[n] = knots[nk - 1]
	return n
}

// Parallel-transported twist-free swept tube with per-ring colors, closed seam twist removal & flat cap rims.
@(private="file")
z3_add_tube_colored :: proc(
	m: ^Mesh_Data,
	pts: []Vec3,
	radii: []f32,
	cols: []Vec4,
	segs: int,
	cap_start, cap_end, closed: bool,
) {
	n := len(pts)
	if n < 2 || len(radii) < n || len(cols) < n || segs < 3 {
		return
	}
	ts := make([]Vec3, n, context.temp_allocator)
	us := make([]Vec3, n, context.temp_allocator)
	vs := make([]Vec3, n, context.temp_allocator)
	slopes := make([]f32, n, context.temp_allocator)

	for i in 0 ..< n {
		lo := closed ? ((i + n - 1) % n) : max(i - 1, 0)
		hi := closed ? ((i + 1) % n) : min(i + 1, n - 1)
		delta := (pts[hi] - pts[lo]) * 1000.0
		dlen_mm := math.sqrt(mesh_dot(delta, delta))
		if dlen_mm > 1e-9 {
			ts[i] = delta / dlen_mm
		} else if i > 0 {
			ts[i] = ts[i - 1]
		} else {
			ts[i] = {0, 1, 0}
		}
		slopes[i] = (dlen_mm > 1e-6) ? ((radii[lo] - radii[hi]) / (dlen_mm * 0.001)) : f32(0.0)
	}

	t0 := ts[0]
	seed := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := norm_safe(vec3_cross(seed, t0))
	v := vec3_cross(t0, u)
	us[0] = u
	vs[0] = v
	for i in 1 ..< n {
		prev_t := ts[i - 1]
		t := ts[i]
		c := mesh_dot(prev_t, t)
		if c > -0.999 {
			u = norm_safe(u - (mesh_dot(u, t) / (1.0 + c)) * (prev_t + t))
		} else {
			u_proj := u - t * mesh_dot(u, t)
			if mesh_dot(u_proj, u_proj) < 1e-8 {
				s2 := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				u = norm_safe(vec3_cross(s2, t))
			} else {
				u = norm_safe(u_proj)
			}
		}
		v = vec3_cross(t, u)
		us[i] = u
		vs[i] = v
	}

	twist_err: f32 = 0.0
	if closed {
		prev_t := ts[n - 1]
		c := mesh_dot(prev_t, t0)
		u_end := (c > -0.999) ? norm_safe(us[n - 1] - (mesh_dot(us[n - 1], t0) / (1.0 + c)) * (prev_t + t0)) : us[n - 1]
		twist_err = math.atan2(mesh_dot(u_end, vs[0]), mesh_dot(u_end, us[0]))
	}

	start := u32(len(m.verts))
	for i in 0 ..< n {
		ui, vi := us[i], vs[i]
		if closed && abs(twist_err) > 1e-6 {
			ang_off := -twist_err * (f32(i) / f32(n))
			cu, su := math.cos(ang_off), math.sin(ang_off)
			ui = us[i] * cu + vs[i] * su
			vi = vs[i] * cu - us[i] * su
		}
		ti := ts[i]
		sl := clamp(slopes[i], f32(-2.0), f32(2.0))
		ri := max(radii[i], f32(1e-5))
		ci := cols[i]
		for s in 0 ..< segs {
			a := math.TAU * f32(s) / f32(segs)
			rn := ui * math.cos(a) + vi * math.sin(a)
			nrm := norm_safe(rn + ti * sl, rn)
			append(&m.verts, Vertex3D{pts[i] + rn * ri, nrm, ci, {f32(s) / f32(segs), f32(i) / f32(max(n - 1, 1))}})
		}
	}

	stride := u32(segs)
	spans := closed ? n : (n - 1)
	for i in 0 ..< spans {
		r0 := start + u32(i) * stride
		r1 := start + u32((i + 1) % n) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a0 := r0 + u32(s)
			a1 := r0 + u32(sn)
			b0 := r1 + u32(s)
			b1 := r1 + u32(sn)
			z3_append_tri_idx(m, a0, a1, b1)
			z3_append_tri_idx(m, a0, b1, b0)
		}
	}

	if !closed && cap_start && radii[0] > 1e-5 {
		cn := -ts[0]
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[0], cn, cols[0], {0.5, 0.0}})
		rim := u32(len(m.verts))
		for s in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[start + u32(s)].pos, cn, cols[0], {0.5, 0.0}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			z3_append_tri_idx(m, c_idx, rim + u32(sn), rim + u32(s))
		}
	}
	if !closed && cap_end && radii[n - 1] > 1e-5 {
		last := n - 1
		cn := ts[last]
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[last], cn, cols[last], {0.5, 1.0}})
		rim := u32(len(m.verts))
		last_row := start + u32(last) * stride
		for s in 0 ..< segs {
			append(&m.verts, Vertex3D{m.verts[last_row + u32(s)].pos, cn, cols[last], {0.5, 1.0}})
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			z3_append_tri_idx(m, c_idx, rim + u32(s), rim + u32(sn))
		}
	}
}

// Indexed open (nu+1) x (nv+1) conformal grid with scaled central-difference normals oriented against gref.
@(private="file")
z3_add_conformal_grid :: proc(m: ^Mesh_Data, nu, nv: int, gpos, gref: []Vec3, gcol: []Vec4) {
	st := nu + 1
	start := u32(len(m.verts))
	for j in 0 ..= nv {
		j0, j1 := max(j - 1, 0), min(j + 1, nv)
		for i in 0 ..= nu {
			i0, i1 := max(i - 1, 0), min(i + 1, nu)
			idx := j * st + i
			du := (gpos[j * st + i1] - gpos[j * st + i0]) * 1000.0
			dv := (gpos[j1 * st + i] - gpos[j0 * st + i]) * 1000.0
			n := norm_safe(vec3_cross(du, dv), gref[idx])
			if mesh_dot(n, gref[idx]) < 0 { n = -n }
			append(&m.verts, Vertex3D{gpos[idx], n, gcol[idx], {f32(i) / f32(max(nu, 1)), f32(j) / f32(max(nv, 1))}})
		}
	}
	for j in 0 ..< nv {
		for i in 0 ..< nu {
			a := start + u32(j * st + i)
			b := a + 1
			c := a + u32(st) + 1
			d := c - 1
			z3_append_tri_idx(m, a, b, c)
			z3_append_tri_idx(m, a, c, d)
		}
	}
}

// Indexed grid with periodic modulo wrapping along u and/or v (zero seam vertex duplication!).
// When wrap_u is true, u has `nu` samples (0..<nu); when false, `nu+1` samples (0..=nu). Same for v.
@(private="file")
z3_add_wrapped_grid :: proc(m: ^Mesh_Data, nu, nv: int, gpos, gref: []Vec3, gcol: []Vec4, wrap_u, wrap_v: bool) {
	cu := wrap_u ? nu : (nu + 1)
	cv := wrap_v ? nv : (nv + 1)
	start := u32(len(m.verts))
	for j in 0 ..< cv {
		j0 := wrap_v ? ((j + cv - 1) % cv) : max(j - 1, 0)
		j1 := wrap_v ? ((j + 1) % cv) : min(j + 1, cv - 1)
		for i in 0 ..< cu {
			i0 := wrap_u ? ((i + cu - 1) % cu) : max(i - 1, 0)
			i1 := wrap_u ? ((i + 1) % cu) : min(i + 1, cu - 1)
			idx := j * cu + i
			du := (gpos[j * cu + i1] - gpos[j * cu + i0]) * 1000.0
			dv := (gpos[j1 * cu + i] - gpos[j0 * cu + i]) * 1000.0
			n := norm_safe(vec3_cross(du, dv), gref[idx])
			if mesh_dot(n, gref[idx]) < 0 { n = -n }
			append(&m.verts, Vertex3D{gpos[idx], n, gcol[idx], {f32(i) / f32(max(nu, 1)), f32(j) / f32(max(nv, 1))}})
		}
	}
	for j in 0 ..< nv {
		jn := wrap_v ? ((j + 1) % cv) : (j + 1)
		r0 := start + u32(j * cu)
		r1 := start + u32(jn * cu)
		for i in 0 ..< nu {
			inext := wrap_u ? ((i + 1) % cu) : (i + 1)
			a := r0 + u32(i)
			b := r0 + u32(inext)
			c := r1 + u32(inext)
			d := r1 + u32(i)
			z3_append_tri_idx(m, a, b, c)
			z3_append_tri_idx(m, a, c, d)
		}
	}
}

// =========================================================================
// 0C. PASS-5 SINGULARITY S3 HERO HELPERS (s3_* PRIVATE NAMESPACE)
// =========================================================================

// Carved Qing mortise-and-tenon rosewood tea-stall foreground corner pillar:
// 8 independent fluted octagonal wood-grain faces, stepped octagonal carved base collar,
// and upper pierced `queti` cloud-scroll mortise-and-tenon bracket (zero sightline obstruction!).
@(private="file")
s3_add_carved_pillar :: proc(
	m: ^Mesh_Data,
	sx, sz, base_y, top_y, apothem, bracket_y: f32,
	has_queti: bool,
) {
	s: f32 = (sx >= 0) ? 1.0 : -1.0
	sc := apothem / 0.060
	P :: proc(sx, sz, s, u, y, w: f32) -> Vec3 {
		return {sx - s * u, y, sz + w}
	}

	R := Vec4{0.315, 0.125, 0.076, MAT_WOOD}
	D := Vec4{0.145, 0.052, 0.032, MAT_WOOD}
	H := Vec4{0.465, 0.235, 0.125, MAT_WOOD}
	G := Vec4{0.755, 0.485, 0.205, MAT_GLAZED}

	// 1. Octagonal fluted rosewood shaft (8 split-crease faces + top/bottom 8-tri caps!)
	is_large := (apothem > 0.045)
	SU := is_large ? 24 : 20
	SV := is_large ? 48 : 44
	height := top_y - base_y
	oct_k :: f32(0.414213562)

	{
		cnt := (SU + 1) * (SV + 1)
		gpos := make([]Vec3, cnt, context.temp_allocator)
		gref := make([]Vec3, cnt, context.temp_allocator)
		gcol := make([]Vec4, cnt, context.temp_allocator)
		bot_ring: [8]Vec3
		top_ring: [8]Vec3
		for k in 0 ..< 8 {
			a := f32(k) * (math.PI * 0.25)
			ca, sa := math.cos(a), math.sin(a)
			N := Vec3{ca, 0, sa}
			T := Vec3{-sa, 0, ca}
			for j in 0 ..= SV {
				v := f32(j) / f32(SV)
				y := base_y + height * v
				sv := math.sin(math.PI * v)
				sv2 := sv * sv
				for i in 0 ..= SU {
					t := f32(i) / f32(SU)
					b := 2.0 * t - 1.0
					q := apothem * oct_k * b
					st := math.sin(math.PI * t)
					E := st * st * sv2
					phi := 12.0 * math.PI * t + 0.42 * math.sin(9.0 * v + f32(k)) + 0.17 * math.sin(23.0 * v + 3.0 * t)
					F := 0.5 + 0.5 * math.cos(phi)
					r := apothem - E * sc * (0.00135 * F * F + 0.00022 * math.sin(2.0 * phi + 5.0 * v))
					idx := j * (SU + 1) + i
					gpos[idx] = Vec3{sx, y, sz} + N * r + T * q
					gref[idx] = N
					gcol[idx] = scale_rgb(R, 0.96 + 0.065 * math.sin(phi + 0.7) + 0.035 * math.sin(2.0 * phi) - 0.13 * E * F * F)
				}
			}
			bot_ring[k] = gpos[0]
			top_ring[k] = gpos[SV * (SU + 1)]
			z3_add_conformal_grid(m, SU, SV, gpos, gref, gcol)
		}
		for k in 0 ..< 8 {
			kn := (k + 1) % 8
			emit_tri_oriented(m, {sx, base_y, sz}, bot_ring[k], bot_ring[kn], {0, -1, 0}, D)
			emit_tri_oriented(m, {sx, top_y, sz}, top_ring[kn], top_ring[k], {0,  1, 0}, D)
		}
	}

	// 2. Stepped Carved Octagonal Base Collar (14-station profile + 8-cell carved recess band!)
	{
		collar_base := base_y + (is_large ? f32(0.091) : f32(0.012))
		raw_prof := [14][2]f32{
			{0.000, 0.079}, {0.010, 0.083}, {0.022, 0.083}, {0.030, 0.076},
			{0.036, 0.073}, {0.050, 0.073}, {0.058, 0.078}, {0.070, 0.078},
			{0.078, 0.071}, {0.122, 0.069}, {0.130, 0.074}, {0.139, 0.074},
			{0.147, 0.065}, {0.154, 0.059},
		}
		// Build 21 axial stations (expanding row 8..9 into 8 carved axial cells!)
		c_prof: [21][2]f32
		c_is_carve: [21]f32
		c_cols: [21]Vec4
		for ri in 0 ..= 8 {
			c_prof[ri] = {collar_base + raw_prof[ri][0] * sc, raw_prof[ri][1] * sc}
		}
		for sub in 1 ..= 7 {
			h := f32(sub) / 8.0
			c_prof[8 + sub] = {
				collar_base + lerp_f32(raw_prof[8][0], raw_prof[9][0], h) * sc,
				lerp_f32(raw_prof[8][1], raw_prof[9][1], h) * sc,
			}
			c_is_carve[8 + sub] = math.sin(math.PI * h)
		}
		for ri in 9 ..< 14 {
			c_prof[7 + ri] = {collar_base + raw_prof[ri][0] * sc, raw_prof[ri][1] * sc}
		}
		for ri in 0 ..< 21 {
			if ri == 1 || ri == 2 || ri == 6 || ri == 7 || ri == 17 || ri == 18 {
				c_cols[ri] = H
			} else if ri == 3 || ri == 4 {
				c_cols[ri] = G
			} else if ri == 5 || ri == 8 || ri == 16 || ri == 19 {
				c_cols[ri] = D
			} else {
				c_cols[ri] = R
			}
		}

		CU :: 16
		CV :: 20
		cpos := make([]Vec3, (CU + 1) * (CV + 1), context.temp_allocator)
		cref := make([]Vec3, (CU + 1) * (CV + 1), context.temp_allocator)
		ccol := make([]Vec4, (CU + 1) * (CV + 1), context.temp_allocator)
		for k in 0 ..< 8 {
			a := f32(k) * (math.PI * 0.25)
			ca, sa := math.cos(a), math.sin(a)
			N := Vec3{ca, 0, sa}
			T := Vec3{-sa, 0, ca}
			for j in 0 ..= CV {
				yy, A0 := c_prof[j][0], c_prof[j][1]
				ch := c_is_carve[j]
				base_c := c_cols[j]
				for i in 0 ..= CU {
					t := f32(i) / f32(CU)
					b := 2.0 * t - 1.0
					s3 := math.sin(3.0 * math.PI * t)
					recess := s3 * s3 * ch
					A := A0 - 0.0018 * sc * recess
					idx := j * (CU + 1) + i
					cpos[idx] = Vec3{sx, yy, sz} + (N + T * (oct_k * b)) * A
					cref[idx] = N
					ccol[idx] = (ch > 0.01) ? tint_rgb(base_c, D, 0.68 * recess) : base_c
				}
			}
			z3_add_conformal_grid(m, CU, CV, cpos, cref, ccol)
		}
	}

	// 3. Upper Pierced `queti` Cloud-Scroll Bracket (mortise beam, through-tenon, dowels & open cloud curls!)
	if has_queti {
		// Upper horizontal tie-beam stub + projecting outer through-tenon + dark shoulder + twin dowels
		add_beveled_box(m, P(sx, sz, s, 0.190 * sc, bracket_y, 0), {0.390 * sc, 0.074 * sc, 0.086 * sc}, 0, 0.008 * sc, R)
		add_beveled_box(m, P(sx, sz, s, -0.056 * sc, bracket_y, 0), {0.012 * sc, 0.049 * sc, 0.058 * sc}, 0, 0.002 * sc, D)
		add_beveled_box(m, P(sx, sz, s, -0.064 * sc, bracket_y, 0), {0.020 * sc, 0.043 * sc, 0.052 * sc}, 0, 0.004 * sc, H)
		for dy_d in ([2]f32{-0.032, 0.026}) {
			add_cylinder_between(
				m,
				P(sx, sz, s, 0.031 * sc, bracket_y + dy_d * sc, -0.064 * sc),
				P(sx, sz, s, 0.031 * sc, bracket_y + dy_d * sc,  0.064 * sc),
				0.006 * sc, 0.006 * sc, 16, H, true,
			)
		}

		// Pierced lower curved cubic-Bezier arch (48 spans x 14 sides) + twin gilt accent bead rails!
		{
			AN :: 48
			apts: [AN + 1]Vec3
			arad: [AN + 1]f32
			a0 := Vec3{0.042, -0.321, 0} * sc
			a1 := Vec3{0.083, -0.149, 0} * sc
			a2 := Vec3{0.248, -0.161, 0} * sc
			a3 := Vec3{0.359, -0.020, 0} * sc
			for i in 0 ..= AN {
				t := f32(i) / f32(AN)
				q := cubic_bezier(a0, a1, a2, a3, t)
				apts[i] = P(sx, sz, s, q.x, bracket_y + q.y, 0)
				dt := 2.0 * t - 1.0
				arad[i] = (0.019 + 0.009 * dt * dt) * sc
			}
			add_tube_apex(m, apts[:], arad[:], 14, R, true, true, false)

			// Twin gilt highlight beading along front & back of lower arch
			for w_s in ([2]f32{-0.020, 0.020}) {
				bpts: [AN + 1]Vec3
				brad: [AN + 1]f32
				for i in 0 ..= AN {
					t := f32(i) / f32(AN)
					q := cubic_bezier(a0, a1, a2, a3, t)
					env := math.sin(math.PI * t)
					bpts[i] = P(sx, sz, s, q.x, bracket_y + q.y, w_s * sc * (0.45 + 0.55 * env))
					brad[i] = (0.0014 + 0.0018 * env) * sc
				}
				add_tube_apex(m, bpts[:], brad[:], 8, G, true, true, false)
			}
		}

		// Primary pierced cloud-scroll spiral (64 spans x 12 sides, honey highlight)
		{
			CN :: 64
			cpts: [CN + 1]Vec3
			crad: [CN + 1]f32
			for i in 0 ..= CN {
				t := f32(i) / f32(CN)
				theta := math.PI * 0.5 + 3.65 * math.PI * t
				rho := (0.077 - 0.064 * t) * sc
				cpts[i] = P(sx, sz, s, 0.151 * sc + rho * math.cos(theta), bracket_y - 0.103 * sc + rho * math.sin(theta), 0)
				crad[i] = (0.012 - 0.005 * t) * sc
			}
			add_tube_apex(m, cpts[:], crad[:], 12, H, true, true, false)
		}

		// Secondary pierced counter-curl spiral (48 spans x 10 sides, rosewood)
		{
			KN :: 48
			kpts: [KN + 1]Vec3
			krad: [KN + 1]f32
			for i in 0 ..= KN {
				t := f32(i) / f32(KN)
				theta := math.PI * 0.5 - 3.30 * math.PI * t
				rho := (0.043 - 0.034 * t) * sc
				kpts[i] = P(sx, sz, s, 0.278 * sc + rho * math.cos(theta), bracket_y - 0.072 * sc + rho * math.sin(theta), 0)
				krad[i] = (0.0085 - 0.0035 * t) * sc
			}
			add_tube_apex(m, kpts[:], krad[:], 10, R, true, true, false)
		}
	}
}

// Lived-in Qing Teahouse Soul Mounted on Foreground Corner Pillars (Handcart & Mobile Teahouse):
// Screen-Right Pillar (s = -1): Carved lacquered wooden tea-menu plaque (CHA / DI ER PAO) on forged brass rings.
// Screen-Left Pillar  (s = +1): Draped embroidered indigo-and-cream cotton tea-cloth (chajin) on forged brass wall peg.
@(private="file")
s3_add_pillar_menu_plaque_and_cloth :: proc(m: ^Mesh_Data, tier: Stall_Tier, cy: f32) {
	if tier == .Biandan_Mat { return }
	X, Z, R: f32
	if tier == .Handcart {
		X, Z, R = 0.995, 0.385, 0.034
	} else {
		X, Z, R = 1.320, 0.580, 0.060
	}
	y_off := cy - 1.02

	P :: proc(X, Z, R, s, u, y, d: f32) -> Vec3 {
		return {s * X - u, y, Z - R - d}
	}

	lacquer := Vec4{0.235, 0.030, 0.017, MAT_GLAZED}
	walnut  := Vec4{0.205, 0.083, 0.036, MAT_WOOD}
	gilt    := Vec4{0.885, 0.640, 0.255, MAT_GLAZED}
	brass   := Vec4{0.695, 0.455, 0.172, MAT_GLAZED}
	patina  := Vec4{0.257, 0.226, 0.112, MAT_GLAZED}
	ink     := Vec4{0.055, 0.118, 0.238, MAT_MATTE}
	cream   := Vec4{0.878, 0.795, 0.605, MAT_MATTE}

	// =========================================================================
	// A. SCREEN-RIGHT PILLAR (s = -1): CARVED LACQUERED TEA-MENU PLAQUE
	// =========================================================================
	{
		pl_y := 1.584 + y_off
		add_beveled_box(m, P(X, Z, R, -1.0, 0.0, pl_y, 0.049), {0.152, 0.326, 0.024}, 0, 0.006, walnut)
		add_box_clean(m, P(X, Z, R, -1.0, 0.0, pl_y, 0.062), {0.140, 0.314, 0.004}, lacquer)

		// Routed rounded-rectangle walnut frame & inner gilt keyline
		emit_rrect_tube :: proc(m: ^Mesh_Data, X, Z, R, pl_y, hu, hy, cr, d, rad: f32, segs: int, col: Vec4) {
			CS :: 8
			ST :: 4
			total := 4 * (CS + ST)
			pts := make([]Vec3, total, context.temp_allocator)
			rads := make([]f32, total, context.temp_allocator)
			c_u := [4]f32{ hu - cr, -(hu - cr), -(hu - cr),  hu - cr}
			c_y := [4]f32{ hy - cr,   hy - cr,  -(hy - cr), -(hy - cr)}
			idx := 0
			for ci in 0 ..< 4 {
				a0 := f32(ci) * (math.PI * 0.5)
				for k in 0 ..< CS {
					a := a0 + (f32(k) / f32(CS)) * (math.PI * 0.5)
					pts[idx] = P(X, Z, R, -1.0, c_u[ci] + cr * math.cos(a), pl_y + c_y[ci] + cr * math.sin(a), d)
					rads[idx] = rad
					idx += 1
				}
				cn := (ci + 1) % 4
				a_end := a0 + math.PI * 0.5
				p0 := Vec2{c_u[ci] + cr * math.cos(a_end), c_y[ci] + cr * math.sin(a_end)}
				p1 := Vec2{c_u[cn] + cr * math.cos(a_end), c_y[cn] + cr * math.sin(a_end)}
				for k in 0 ..< ST {
					t := f32(k) / f32(ST)
					pts[idx] = P(X, Z, R, -1.0, lerp_f32(p0.x, p1.x, t), pl_y + lerp_f32(p0.y, p1.y, t), d)
					rads[idx] = rad
					idx += 1
				}
			}
			add_tube_apex(m, pts, rads, segs, col, false, false, true)
		}
		emit_rrect_tube(m, X, Z, R, pl_y, 0.065, 0.151, 0.009, 0.0652, 0.0024, 10, scale_rgb(walnut, 1.18))
		emit_rrect_tube(m, X, Z, R, pl_y, 0.060, 0.146, 0.007, 0.0648, 0.00095, 8, gilt)

		// 4 Brass corner studs on plaque face
		for su in ([2]f32{-0.056, 0.056}) {
			for sy in ([2]f32{-0.142, 0.142}) {
				add_sphere_clean(m, P(X, Z, R, -1.0, su, pl_y + sy, 0.0645), 0.0028, 5, 10, brass)
			}
		}

		// Forged brass hanging bracket, rosette, crossbar & twin vertical elliptical suspension rings
		bar_y := 1.793 + y_off
		add_cylinder_between(m, P(X, Z, R, -1.0, 0, bar_y, -0.009), P(X, Z, R, -1.0, 0, bar_y, 0.048), 0.0065, 0.0065, 16, brass, true)
		add_cylinder_between(m, P(X, Z, R, -1.0, 0, bar_y, 0.000), P(X, Z, R, -1.0, 0, bar_y, 0.005), 0.015, 0.014, 24, patina, true)
		add_cylinder_between(m, P(X, Z, R, -1.0, -0.050, bar_y, 0.048), P(X, Z, R, -1.0, 0.050, bar_y, 0.048), 0.0045, 0.0045, 16, brass, true)
		for ru in ([2]f32{-0.035, 0.035}) {
			rpts: [48]Vec3
			rrad: [48]f32
			for k in 0 ..< 48 {
				a := math.TAU * f32(k) / 48.0
				rpts[k] = P(X, Z, R, -1.0, ru, 1.767 + y_off + 0.027 * math.sin(a), 0.048 + 0.016 * math.cos(a))
				rrad[k] = 0.0026
			}
			add_tube_apex(m, rpts[:], rrad[:], 10, brass, false, false, true)
		}

		// Raised gilded brush-stroke calligraphy on lacquer face: CHA (top), DI / ER / PAO (below)!
		emit_glyph_stroke :: proc(m: ^Mesh_Data, X, Z, R, yc, size: f32, pts_xy: [][2]f32, col: Vec4) {
			np := len(pts_xy)
			if np < 2 { return }
			for seg in 0 ..< np - 1 {
				SN :: 6
				spts: [SN + 1]Vec3
				srad: [SN + 1]f32
				u0 := (pts_xy[seg][0] - 4.5) * size / 9.0
				y0 := yc + (4.5 - pts_xy[seg][1]) * size / 9.0
				u1 := (pts_xy[seg + 1][0] - 4.5) * size / 9.0
				y1 := yc + (4.5 - pts_xy[seg + 1][1]) * size / 9.0
				for k in 0 ..= SN {
					t := f32(k) / f32(SN)
					spts[k] = P(X, Z, R, -1.0, lerp_f32(u0, u1, t), lerp_f32(y0, y1, t), 0.0652)
					srad[k] = size * 0.032 * (0.68 + 0.32 * math.sin(math.PI * t))
				}
				add_tube_apex(m, spts[:], srad[:], 8, col, true, true, false)
			}
		}

		// Character 1: CHA (tea) centered at y = 1.660 + y_off, size = 0.098
		cha_y := 1.660 + y_off
		cha_sz :: f32(0.098)
		cha_s0 := [2][2]f32{{0, 1}, {9, 1}}
		cha_s1 := [2][2]f32{{2, 0}, {2, 3}}
		cha_s2 := [2][2]f32{{7, 0}, {7, 3}}
		cha_s3 := [3][2]f32{{4, 2}, {2, 4}, {0, 5}}
		cha_s4 := [3][2]f32{{5, 2}, {7, 4}, {9, 5}}
		cha_s5 := [2][2]f32{{1, 5}, {8, 5}}
		cha_s6 := [2][2]f32{{4.5, 4}, {4.5, 9}}
		cha_s7 := [2][2]f32{{3, 6}, {1, 8}}
		cha_s8 := [2][2]f32{{6, 6}, {8, 8}}
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s0[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s1[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s2[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s3[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s4[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s5[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s6[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s7[:], gilt)
		emit_glyph_stroke(m, X, Z, R, cha_y, cha_sz, cha_s8[:], gilt)

		// Character 2: DI (second steep - ordinal) at y = 1.577 + y_off, size = 0.044
		sub_sz :: f32(0.044)
		di_y := 1.577 + y_off
		di_s0 := [2][2]f32{{1, 0}, {0, 2}}
		di_s1 := [2][2]f32{{1, 1}, {4, 1}}
		di_s2 := [2][2]f32{{2, 1}, {3, 2}}
		di_s3 := [2][2]f32{{6, 0}, {5, 2}}
		di_s4 := [2][2]f32{{6, 1}, {9, 1}}
		di_s5 := [2][2]f32{{7, 1}, {8, 2}}
		di_s6 := [8][2]f32{{1, 3}, {8, 3}, {8, 4}, {1, 4}, {1, 5}, {8, 5}, {8, 7}, {7, 7}}
		di_s7 := [2][2]f32{{4, 3}, {4, 9}}
		di_s8 := [3][2]f32{{4, 6}, {2, 8}, {0, 9}}
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s0[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s1[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s2[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s3[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s4[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s5[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s6[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s7[:], gilt)
		emit_glyph_stroke(m, X, Z, R, di_y, sub_sz, di_s8[:], gilt)

		// Character 3: ER (two) at y = 1.524 + y_off
		er_y := 1.524 + y_off
		er_s0 := [2][2]f32{{1, 2}, {8, 2}}
		er_s1 := [2][2]f32{{0, 7}, {9, 7}}
		emit_glyph_stroke(m, X, Z, R, er_y, sub_sz, er_s0[:], gilt)
		emit_glyph_stroke(m, X, Z, R, er_y, sub_sz, er_s1[:], gilt)

		// Character 4: PAO (steep) at y = 1.471 + y_off
		pao_y := 1.471 + y_off
		pao_s0 := [2][2]f32{{0, 0}, {2, 1}}
		pao_s1 := [2][2]f32{{0, 3}, {2, 4}}
		pao_s2 := [2][2]f32{{0, 8}, {2, 6}}
		pao_s3 := [2][2]f32{{5, 0}, {3, 2}}
		pao_s4 := [4][2]f32{{4, 1}, {9, 1}, {9, 6}, {8, 6}}
		pao_s5 := [7][2]f32{{4, 3}, {7, 3}, {7, 5}, {4, 5}, {4, 8}, {8, 8}, {9, 7}}
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s0[:], gilt)
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s1[:], gilt)
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s2[:], gilt)
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s3[:], gilt)
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s4[:], gilt)
		emit_glyph_stroke(m, X, Z, R, pao_y, sub_sz, pao_s5[:], gilt)
	}

	// =========================================================================
	// B. SCREEN-LEFT PILLAR (s = +1): DRAPED EMBROIDERED INDIGO CHAJIN CLOTH
	// =========================================================================
	{
		peg_y := 1.758 + y_off
		// Forged brass wall peg stem, patina rosette backplate, brass T-bar & turned end knobs
		add_cylinder_between(m, P(X, Z, R, 1.0, 0, peg_y, -0.009), P(X, Z, R, 1.0, 0, peg_y, 0.077), 0.007, 0.007, 16, brass, true)
		add_cylinder_between(m, P(X, Z, R, 1.0, 0, peg_y,  0.000), P(X, Z, R, 1.0, 0, peg_y, 0.006), 0.019, 0.017, 28, patina, true)
		add_cylinder_between(m, P(X, Z, R, 1.0, -0.072, peg_y, 0.070), P(X, Z, R, 1.0, 0.072, peg_y, 0.070), 0.009, 0.009, 24, brass, true)
		for ku in ([2]f32{-0.074, 0.074}) {
			add_sphere_clean(m, P(X, Z, R, 1.0, ku, peg_y, 0.070), 0.012, 8, 16, scale_rgb(brass, 1.12))
		}

		// Helper evaluating front/rear drop position & surface outward normal on draped chajin cloth
		chajin_drop_pt :: proc(X, Z, R, peg_y, a, t, q, L: f32) -> Vec3 {
			E := t * t * (3.0 - 2.0 * t)
			u := 0.065 * a * (1.0 + 0.095 * E) + 0.003 * E * math.sin(5.0 * a)
			y := peg_y - L * t + E * (0.006 * a + 0.002 * math.sin(9.0 * a))
			d := 0.070 + q * (0.011 + 0.008 * E) + E * (0.0048 * math.sin(4.0 * math.PI * a + 1.3 * t) + 0.0016 * math.sin(9.0 * math.PI * a - 2.0 * t))
			return P(X, Z, R, 1.0, u, y, d)
		}

		// Continuous indexed double-sided folded sheet: front drop (N_F=64) -> crown (N_C=16) -> rear drop (N_R=48)
		NW :: 64
		NF :: 64
		NC :: 16
		NR :: 48
		NT := NF + NC + NR // 128 longitudinal spans!
		st := NW + 1

		c_mid := make([]Vec3, (NT + 1) * st)
		c_nrm := make([]Vec3, (NT + 1) * st)
		c_col := make([]Vec4, (NT + 1) * st)
		defer delete(c_mid)
		defer delete(c_nrm)
		defer delete(c_col)

		for j in 0 ..= NT {
			for i in 0 ..= NW {
				a := 2.0 * f32(i) / f32(NW) - 1.0
				idx := j * st + i
				t_tex: f32 = 0.0
				if j <= NF {
					t := f32(NF - j) / f32(NF)
					t_tex = t
					c_mid[idx] = chajin_drop_pt(X, Z, R, peg_y, a, t, 1.0, 0.347)
				} else if j < NF + NC {
					theta := math.PI * f32(j - NF) / f32(NC)
					c_mid[idx] = P(X, Z, R, 1.0, 0.065 * a, peg_y + 0.011 * math.sin(theta), 0.070 + 0.011 * math.cos(theta))
				} else {
					t := f32(j - (NF + NC)) / f32(NR)
					t_tex = t
					c_mid[idx] = chajin_drop_pt(X, Z, R, peg_y, a, t, -1.0, 0.247)
				}
				sh := 0.94 + 0.035 * math.cos(math.PI * f32(i)) + 0.025 * math.sin(37.0 * a + 11.0 * t_tex)
				c_col[idx] = scale_rgb(ink, sh)
			}
		}
		for j in 0 ..= NT {
			j0, j1 := max(j - 1, 0), min(j + 1, NT)
			for i in 0 ..= NW {
				i0, i1 := max(i - 1, 0), min(i + 1, NW)
				idx := j * st + i
				da := (c_mid[j * st + i1] - c_mid[j * st + i0]) * 1000.0
				dt := (c_mid[j1 * st + i] - c_mid[j0 * st + i]) * 1000.0
				ref_n: Vec3
				if j < NF {
					ref_n = {0, 0, -1}
				} else if j <= NF + NC {
					theta := math.PI * f32(j - NF) / f32(NC)
					ref_n = {0, math.sin(theta), -math.cos(theta)}
				} else {
					ref_n = {0, 0, 1}
				}
				n := norm_safe(vec3_cross(da, dt), ref_n)
				if mesh_dot(n, ref_n) < 0 { n = -n }
				c_nrm[idx] = n
			}
		}

		// Emit outer (+0.0006*N) & inner (-0.0006*N) cotton surfaces + stitched perimeter quads!
		o_start := u32(len(m.verts))
		for j in 0 ..= NT {
			for i in 0 ..= NW {
				idx := j * st + i
				append(&m.verts, Vertex3D{c_mid[idx] + c_nrm[idx] * 0.0006, c_nrm[idx], c_col[idx], {f32(i) / f32(NW), f32(j) / f32(NT)}})
			}
		}
		i_start := u32(len(m.verts))
		for j in 0 ..= NT {
			for i in 0 ..= NW {
				idx := j * st + i
				append(&m.verts, Vertex3D{c_mid[idx] - c_nrm[idx] * 0.0006, -c_nrm[idx], scale_rgb(c_col[idx], 0.80), {f32(i) / f32(NW), f32(j) / f32(NT)}})
			}
		}
		for j in 0 ..< NT {
			for i in 0 ..< NW {
				oa := o_start + u32(j * st + i); ob := oa + 1; oc := oa + u32(st) + 1; od := oc - 1
				z3_append_tri_idx(m, oa, ob, oc)
				z3_append_tri_idx(m, oa, oc, od)
				ia := i_start + u32(j * st + i); ib := ia + 1; ic := ia + u32(st) + 1; id := ic - 1
				z3_append_tri_idx(m, ia, ic, ib)
				z3_append_tri_idx(m, ia, id, ic)
			}
		}
		edge_c := scale_rgb(ink, 0.88)
		for i in 0 ..< NW {
			emit_quad_oriented(m, m.verts[o_start + u32(i)].pos, m.verts[o_start + u32(i + 1)].pos, m.verts[i_start + u32(i + 1)].pos, m.verts[i_start + u32(i)].pos, {0, -1, 0}, edge_c)
			last := u32(NT * st)
			emit_quad_oriented(m, m.verts[o_start + last + u32(i)].pos, m.verts[i_start + last + u32(i)].pos, m.verts[i_start + last + u32(i + 1)].pos, m.verts[o_start + last + u32(i + 1)].pos, {0, -1, 0}, edge_c)
		}
		for j in 0 ..< NT {
			emit_quad_oriented(m, m.verts[o_start + u32(j * st)].pos, m.verts[i_start + u32(j * st)].pos, m.verts[i_start + u32((j + 1) * st)].pos, m.verts[o_start + u32((j + 1) * st)].pos, {1, 0, 0}, edge_c)
			emit_quad_oriented(m, m.verts[o_start + u32(j * st + NW)].pos, m.verts[o_start + u32((j + 1) * st + NW)].pos, m.verts[i_start + u32((j + 1) * st + NW)].pos, m.verts[i_start + u32(j * st + NW)].pos, {-1, 0, 0}, edge_c)
		}

		// Cream-gold decorative embroidery on front drop: 3 border cords + 8 linked diamond lozenges!
		front_pt_off :: proc(X, Z, R, peg_y, a, t: f32) -> Vec3 {
			return chajin_drop_pt(X, Z, R, peg_y, a, t, 1.0, 0.347) + Vec3{0, 0, -0.0014}
		}
		for bt in ([3]f32{0.855, 0.887, 0.957}) {
			epts: [NW + 1]Vec3
			erad: [NW + 1]f32
			for i in 0 ..= NW {
				a := 2.0 * f32(i) / f32(NW) - 1.0
				epts[i] = front_pt_off(X, Z, R, peg_y, a, bt)
				erad[i] = 0.00072
			}
			add_tube_apex(m, epts[:], erad[:], 6, cream, true, true, false)
		}
		loz_off := [4][2]f32{{0.0, -0.024}, {0.100, 0.0}, {0.0, 0.024}, {-0.100, 0.0}}
		for k in 0 ..< 8 {
			ac := -0.84 + 0.24 * f32(k)
			tc :: f32(0.922)
			lpts: [24]Vec3
			lrad: [24]f32
			for edge in 0 ..< 4 {
				en := (edge + 1) % 4
				for sub in 0 ..< 6 {
					u_e := f32(sub) / 6.0
					aa := ac + lerp_f32(loz_off[edge][0], loz_off[en][0], u_e)
					tt := tc + lerp_f32(loz_off[edge][1], loz_off[en][1], u_e)
					lpts[edge * 6 + sub] = front_pt_off(X, Z, R, peg_y, aa, tt)
					lrad[edge * 6 + sub] = 0.00068
				}
			}
			add_tube_apex(m, lpts[:], lrad[:], 6, cream, false, false, true)
		}

		// 24 Twisted cream cotton fringe pairs hanging cleanly from the lower front hem
		for k in 0 ..< 24 {
			a := -0.92 + 1.84 * f32(k) / 23.0
			root := chajin_drop_pt(X, Z, R, peg_y, a, 1.0, 1.0, 0.347)
			fl := 0.011 + 0.003 * math.sin(7.0 * f32(k))
			for strand in 0 ..< 2 {
				ph := f32(strand) * math.PI
				fpts: [9]Vec3
				frad: [9]f32
				for s_i in 0 ..= 8 {
					t := f32(s_i) / 8.0
					ang := 3.0 * math.TAU * t + ph
					fpts[s_i] = root + Vec3{0.00065 * math.cos(ang), -fl * t, 0.00065 * math.sin(ang)}
					frad[s_i] = 0.00040
				}
				add_tube_apex(m, fpts[:], frad[:], 5, scale_rgb(cream, (strand == 0) ? 1.0 : 0.90), true, true, false)
			}
		}
	}
}

// Pass-5 Singularity Hero Counter Craft: "Six Gentlemen of Tea" (chadao liujunzi) Carved Rosewood & Celadon Tool Vase!
// Strictly audited clear spot at C = {+0.356, cy, +0.172} (>= 19mm clearance from Brazier, Canister, Lin, Gao & Tray across ALL 3 tiers!)
@(private="file")
s3_add_chadao_liujunzi :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	C := Vec3{0.356, cy, 0.172}
	P :: proc(C: Vec3, x, y, z: f32) -> Vec3 {
		return C + Vec3{x, y, z} * 0.001
	}

	W := Vec4{0.245, 0.092, 0.052, MAT_WOOD}
	B := Vec4{0.735, 0.512, 0.248, MAT_BAMBOO}
	G := Vec4{0.495, 0.724, 0.635, MAT_GLAZED}
	D := Vec4{0.112, 0.041, 0.024, MAT_WOOD}
	A := Vec4{0.815, 0.615, 0.250, MAT_GLAZED}

	add_stall_contact_rim(m, C + Vec3{0, 0.002, 0}, 0.015, 0.015, 0, 0.004, ao_in, ao_out, false)

	// 1. Turned Rosewood Foot (96 sectors)
	foot_p := [6][2]f32{
		{0.0130, 0.0000}, {0.0150, 0.0006}, {0.0160, 0.0018},
		{0.0160, 0.0030}, {0.0148, 0.0040}, {0.0150, 0.0050},
	}
	add_lathe_clean(m, C, foot_p[:], 96, W, true, false)

	// 2. Monotone-Hermite Fluted Carved Rosewood Vase Body (128 sectors x 49 rings)
	vase_knots := [9][2]f32{
		{15.0, 5.0}, {16.0, 8.0}, {17.0, 14.0}, {17.8, 24.0}, {18.0, 35.0},
		{17.6, 44.0}, {16.8, 51.0}, {17.2, 55.0}, {18.0, 57.0},
	}
	q_vase: [49][2]f32
	nv := z3_monotone_hermite_profile(vase_knots[:], 6, q_vase[:])
	{
		VS :: 128
		vpos := make([]Vec3, (nv + 1) * VS, context.temp_allocator)
		vref := make([]Vec3, (nv + 1) * VS, context.temp_allocator)
		vcol := make([]Vec4, (nv + 1) * VS, context.temp_allocator)
		for ri in 0 ..= nv {
			r0, y0 := q_vase[ri][0], q_vase[ri][1]
			t := clamp((y0 - 5.0) / 52.0, f32(0.0), f32(1.0))
			st := math.sin(math.PI * t)
			st2 := st * st
			for j in 0 ..< VS {
				a := math.TAU * f32(j) / f32(VS)
				ph := 12.0 * a + 0.28 * st
				r := r0 + 0.65 * st2 * math.cos(ph)
				ca, sa := math.cos(a), math.sin(a)
				idx := ri * VS + j
				vpos[idx] = P(C, r * ca, y0, r * sa)
				vref[idx] = {ca, 0, sa}
				vcol[idx] = scale_rgb(W, 0.91 + 0.075 * math.cos(ph) + 0.035 * math.sin(36.0 * a + 9.0 * t + math.sin(17.0 * t)))
			}
		}
		z3_add_wrapped_grid(m, VS, nv, vpos, vref, vcol, true, false)
	}

	// 3. Glazed Celadon Rolled Lip & Dark Hollow Interior Return + Floor
	lip_p := [8][2]f32{
		{0.0180, 0.0570}, {0.0187, 0.0576}, {0.0190, 0.0585}, {0.0187, 0.0595},
		{0.0180, 0.0600}, {0.0164, 0.0600}, {0.0156, 0.0593}, {0.0155, 0.0580},
	}
	add_lathe_clean(m, C, lip_p[:], 128, G, false, false)

	ret_p := [6][2]f32{
		{0.0155, 0.0580}, {0.0154, 0.0530}, {0.0157, 0.0400},
		{0.0156, 0.0220}, {0.0140, 0.0090}, {0.0120, 0.0070},
	}
	add_lathe_clean(m, C, ret_p[:], 128, D, false, true)

	// 4. Twin Gilt Wire Inlays + 12 Carved Raised Rosewood Lotus Petals!
	add_torus_y(m, P(C, 0,  8.0, 0), 0.01615, 0.00024, 128, 10, A)
	add_torus_y(m, P(C, 0, 55.0, 0), 0.01738, 0.00024, 128, 10, A)
	petal_c := scale_rgb(W, 1.38)
	for k in 0 ..< 12 {
		ppts: [21]Vec3
		prad: [21]f32
		for i in 0 ..= 20 {
			u := f32(i) / 20.0
			a := f32(k) * (math.PI / 6.0) + 0.105 * math.sin(math.TAU * u)
			y0 := 15.0 + 29.0 * u
			t_v := (y0 - 5.0) / 52.0
			st := math.sin(math.PI * t_v)
			// Interpolate base vase radius along q_vase
			r_base: f32 = 17.6
			for ri in 0 ..< nv {
				if y0 >= q_vase[ri][1] && y0 <= q_vase[ri + 1][1] {
					f_y := (y0 - q_vase[ri][1]) / max(q_vase[ri + 1][1] - q_vase[ri][1], f32(1e-5))
					r_base = lerp_f32(q_vase[ri][0], q_vase[ri + 1][0], f_y)
					break
				}
			}
			rr := r_base + 0.65 * st * st * math.cos(12.0 * a + 0.28 * st) + 0.14
			ppts[i] = P(C, rr * math.cos(a), y0, rr * math.sin(a))
			su := math.sin(math.PI * u)
			prad[i] = (0.16 + 0.21 * su * su) * 0.001
		}
		add_tube_apex(m, ppts[:], prad[:], 10, petal_c, true, true, false)
	}

	// 5. Miniature Carved Bamboo Tea-Tweezers (chajia): Paired Elliptical Arms + Heel Dowel!
	for s_tw in ([2]f32{-1.0, 1.0}) {
		TN :: 36; TS :: 12
		tpos := make([]Vec3, (TN + 1) * TS, context.temp_allocator)
		tref := make([]Vec3, (TN + 1) * TS, context.temp_allocator)
		tcol := make([]Vec4, (TN + 1) * TS, context.temp_allocator)
		ctrs: [TN + 1]Vec3
		for i in 0 ..= TN {
			t := f32(i) / f32(TN)
			ctrs[i] = P(C, -7.0 + s_tw * (1.15 + 3.1 * t * t), 7.0 + 98.0 * t, -4.0 - 2.0 * t)
		}
		for i in 0 ..= TN {
			t := f32(i) / f32(TN)
			i0, i1 := max(i - 1, 0), min(i + 1, TN)
			Tg := norm_safe((ctrs[i1] - ctrs[i0]) * 1000.0, {0, 1, 0})
			U := norm_safe(vec3_cross({0, 0, 1}, Tg), {1, 0, 0})
			V := vec3_cross(Tg, U)
			ax_u := (0.78 + 0.30 * math.sin(math.PI * t)) * 0.001
			ax_v := (1.48 - 0.48 * t) * 0.001
			tc := scale_rgb(B, 0.94 + 0.09 * t)
			for j in 0 ..< TS {
				a := math.TAU * f32(j) / f32(TS)
				ca, sa := math.cos(a), math.sin(a)
				idx := i * TS + j
				tpos[idx] = ctrs[i] + U * (ax_u * ca) + V * (ax_v * sa)
				tref[idx] = norm_safe(U * (ca / ax_u) + V * (sa / ax_v))
				tcol[idx] = tc
			}
		}
		z3_add_wrapped_grid(m, TS, TN, tpos, tref, tcol, true, false)
		for j in 0 ..< TS {
			jn := (j + 1) % TS
			emit_tri_oriented(m, ctrs[0],  tpos[jn], tpos[j], {0, -1, 0}, B)
			emit_tri_oriented(m, ctrs[TN], tpos[TN * TS + j], tpos[TN * TS + jn], {0, 1, 0}, scale_rgb(B, 1.05))
		}
	}
	add_cylinder_between(m, P(C, -8.3, 9.0, -4.0), P(C, -5.7, 9.0, -4.0), 0.0009, 0.0009, 12, scale_rgb(B, 0.85), true)

	// 6. Miniature Hollow Celadon Tea-Funnel (chalou) w/ Open Bore & Gilt Rim Torus!
	{
		f_orig := P(C, 6.0, 0.0, 4.0)
		fn_p := [12][2]f32{
			{0.00200, 0.007}, {0.00200, 0.071}, {0.00250, 0.074}, {0.00500, 0.078},
			{0.00800, 0.081}, {0.00900, 0.083}, {0.00900, 0.084}, {0.00820, 0.0845},
			{0.00780, 0.083}, {0.00400, 0.079}, {0.00125, 0.074}, {0.00125, 0.007},
		}
		add_lathe_clean(m, f_orig, fn_p[:], 72, G, false, false)
		add_torus_y(m, f_orig + Vec3{0, 0.08425, 0}, 0.00855, 0.00022, 72, 10, A)
		// Annular bottom closure around funnel stem (r = 1.25mm .. 2.00mm at y = 7mm)
		for s in 0 ..< 72 {
			sn := (s + 1) % 72
			a0 := math.TAU * f32(s) / 72.0
			a1 := math.TAU * f32(sn) / 72.0
			o0 := f_orig + Vec3{0.00200 * math.cos(a0), 0.007, 0.00200 * math.sin(a0)}
			o1 := f_orig + Vec3{0.00200 * math.cos(a1), 0.007, 0.00200 * math.sin(a1)}
			i1 := f_orig + Vec3{0.00125 * math.cos(a1), 0.007, 0.00125 * math.sin(a1)}
			i0 := f_orig + Vec3{0.00125 * math.cos(a0), 0.007, 0.00125 * math.sin(a0)}
			emit_quad_oriented(m, o0, o1, i1, i0, {0, -1, 0}, G)
		}
	}

	// 7. Miniature Turned Rosewood Tea-Needle (chazhen) w/ 3 Gilt Grip Rings!
	{
		n_orig := P(C, -5.0, 0.0, 8.0)
		nd_p := [8][2]f32{
			{0.00160, 0.007}, {0.00170, 0.065}, {0.00240, 0.070}, {0.00260, 0.076},
			{0.00170, 0.081}, {0.00110, 0.088}, {0.00032, 0.109}, {0.00012, 0.112},
		}
		add_lathe_clean(m, n_orig, nd_p[:], 40, W, true, true)
		add_torus_y(m, n_orig + Vec3{0, 0.071, 0}, 0.00248, 0.00016, 40, 8, A)
		add_torus_y(m, n_orig + Vec3{0, 0.074, 0}, 0.00258, 0.00016, 40, 8, A)
		add_torus_y(m, n_orig + Vec3{0, 0.077, 0}, 0.00246, 0.00016, 40, 8, A)
	}

	// 8. Two Companion Carved Bamboo Implements (tea-scoop & tea-spoon)
	comp_cfgs := [2][3]f32{{1.0, -9.0, 94.0}, {8.0, -6.0, 99.0}}
	for cfg, ci in comp_cfgs {
		cpts: [25]Vec3
		crad: [25]f32
		for i in 0 ..= 24 {
			t := f32(i) / 24.0
			cpts[i] = P(C, cfg[0], 7.0 + (cfg[2] - 7.0) * t, cfg[1])
			st := math.sin(math.PI * t)
			crad[i] = (1.25 + 0.55 * st * st) * 0.001
		}
		add_tube_apex(m, cpts[:], crad[:], 16, scale_rgb(B, (ci == 0) ? 1.03 : 0.93), true, true, false)
	}
}

// =========================================================================
// 1. HERO ROCKERED RIVER SAMPAN (72-STATION CAULKED CLINKER HULL, 252 NAILS,
//    13 RIBS, 96-RIBBON HERRINGBONE CANOPY, ROLLED FLAPS & DRAGON YULOH)
// =========================================================================
build_sampan_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 120000)
	reserve(&m.indices, 660000)
	wood_col   := Vec4{0.38, 0.23, 0.12, MAT_WOOD}
	dark_wood  := Vec4{0.19, 0.11, 0.065, MAT_WOOD}
	caulk_col  := Vec4{0.105, 0.067, 0.042, MAT_WOOD}
	rib_wood   := Vec4{0.30, 0.17, 0.09, MAT_WOOD}
	deck_col   := Vec4{0.47, 0.31, 0.17, MAT_WOOD}
	oar_col    := Vec4{0.44, 0.26, 0.12, MAT_WOOD}
	blade_col  := Vec4{0.27, 0.15, 0.08, MAT_WOOD}
	bamboo_col := Vec4{0.73, 0.56, 0.30, MAT_BAMBOO}
	straw_col  := Vec4{0.85, 0.68, 0.38, MAT_BAMBOO}
	rope_col   := Vec4{0.62, 0.47, 0.27, MAT_BAMBOO}
	brass      := Vec4{0.82, 0.64, 0.26, MAT_GLAZED}
	jar_cel    := Vec4{0.16, 0.43, 0.39, MAT_GLAZED}
	jar_amber  := Vec4{0.46, 0.26, 0.10, MAT_GLAZED}
	lantern_em := Vec4{1.00, 0.58, 0.18, MAT_EMISSIVE}
	cinnabar   := Vec4{0.72, 0.18, 0.12, MAT_MATTE}
	curtain_c  := Vec4{0.69, 0.12, 0.085, MAT_MATTE}
	obi_crim   := Vec4{0.66, 0.105, 0.075, MAT_MATTE}
	obi_jade   := Vec4{0.12, 0.36, 0.33, MAT_MATTE}

	// Parametric rockered sampan hull evaluation (t in [-1, 1], +Z bow, -Z stern)
	hull_params :: proc(t: f32) -> (w, keel_y, sheer_y, z: f32) {
		q := t * t
		b := max(t, f32(0.0))
		a := max(-t, f32(0.0))
		w = 0.76 * (1.0 - 0.62 * q - 0.22 * b * b * b * b)
		keel_y = -0.18 + 0.115 * q + 0.105 * q * q
		sheer_y = 0.28 + 0.095 * q + 0.265 * b * b * b * b + 0.185 * a * a * a * a
		z = 2.45 * t
		return
	}
	side_frac :: proc(u: f32) -> f32 {
		// Smooth flared chine-to-gunwale curve (0 at keel edge -> 1 at sheer)
		return 0.48 + 0.52 * math.sin(u * math.PI * 0.5)
	}
	skin_pt :: proc(t, u, lap, side: f32) -> Vec3 {
		w, k, s, z := hull_params(t)
		return {side * (w * side_frac(u) + lap), k + (s - k) * u, z}
	}
	inner_pt :: proc(t, u, side: f32) -> Vec3 {
		w, k, s, z := hull_params(t)
		return {side * max(w * side_frac(u) - 0.028, f32(0.02)), k + 0.028 + (s - k - 0.028) * u, z}
	}

	N_HULL    :: 72
	N_STRAKES :: 7

	// 1A. Hollow 72-station 7-strake caulked clinker-planked outer & inner hull skins + rockered bottom sole
	{
		ob_start := u32(len(m.verts))
		for i in 0 ..= N_HULL {
			t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
			w, k, _, z := hull_params(t)
			u_v := f32(i) / f32(N_HULL)
			append(&m.verts, Vertex3D{{-w * 0.48, k, z}, {0, -1, 0}, dark_wood, {0, u_v}})
			append(&m.verts, Vertex3D{{ w * 0.48, k, z}, {0, -1, 0}, dark_wood, {1, u_v}})
		}
		for i in 0 ..< N_HULL {
			r0 := ob_start + u32(i * 2)
			r1 := r0 + 2
			z3_append_tri_idx(&m, r0, r0 + 1, r1 + 1)
			z3_append_tri_idx(&m, r0, r1 + 1, r1)
		}

		ib_start := u32(len(m.verts))
		for i in 0 ..= N_HULL {
			t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
			w, k, _, z := hull_params(t)
			iw := max(w * 0.48 - 0.028, f32(0.02))
			u_v := f32(i) / f32(N_HULL)
			append(&m.verts, Vertex3D{{-iw, k + 0.028, z}, {0, 1, 0}, rib_wood, {0, u_v}})
			append(&m.verts, Vertex3D{{ iw, k + 0.028, z}, {0, 1, 0}, rib_wood, {1, u_v}})
		}
		for i in 0 ..< N_HULL {
			r0 := ib_start + u32(i * 2)
			r1 := r0 + 2
			z3_append_tri_idx(&m, r0, r1, r1 + 1)
			z3_append_tri_idx(&m, r0, r1 + 1, r0 + 1)
		}

		// 7 smooth 5-row clinker-lapped outer strakes per side + 2-strip hard-edged caulked lap return!
		band_f   := [5]f32{0.00, 0.28, 0.61, 0.86, 0.94}
		band_lap := [5]f32{0.000, 0.001, 0.003, 0.005, 0.006}
		ret_f    := [3]f32{0.94, 0.975, 1.00}
		ret_lap  := [3]f32{0.006, 0.004, 0.000}
		st_cols  := N_HULL + 1
		strake_pts := make([]Vec3, 5 * st_cols, context.temp_allocator)
		for side in ([2]f32{-1.0, 1.0}) {
			for j in 0 ..< N_STRAKES {
				sc := scale_rgb(wood_col, 0.87 + 0.035 * f32((3 * j + 1) % 5))
				for b in 0 ..< 5 {
					u := (f32(j) + band_f[b]) / f32(N_STRAKES)
					lap := band_lap[b]
					for i in 0 ..= N_HULL {
						t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
						strake_pts[b * st_cols + i] = skin_pt(t, u, lap, side)
					}
				}
				start := u32(len(m.verts))
				for b in 0 ..< 5 {
					b0, b1 := max(b - 1, 0), min(b + 1, 4)
					for i in 0 ..= N_HULL {
						i0, i1 := max(i - 1, 0), min(i + 1, N_HULL)
						t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
						u_g := (f32(j) + band_f[b]) / f32(N_STRAKES)
						dpt := (strake_pts[b * st_cols + i1] - strake_pts[b * st_cols + i0]) * 1000.0
						dpu := (strake_pts[b1 * st_cols + i] - strake_pts[b0 * st_cols + i]) * 1000.0
						ref_n := Vec3{side, -0.25, 0}
						n := norm_safe(vec3_cross(dpu, dpt) * side, norm_safe(ref_n))
						if mesh_dot(n, ref_n) < 0 { n = -n }
						grain_k := 0.965 + 0.025 * math.sin(31.0 * t + 4.0 * u_g) + 0.010 * math.sin(83.0 * t + 11.0 * u_g)
						append(&m.verts, Vertex3D{strake_pts[b * st_cols + i], n, scale_rgb(sc, grain_k), {f32(i) / f32(N_HULL), f32(b) * 0.25}})
					}
				}
				st := u32(st_cols)
				for b in 0 ..< 4 {
					r0 := start + u32(b) * st
					r1 := start + u32(b + 1) * st
					for i in 0 ..< N_HULL {
						a0 := r0 + u32(i); a1 := a0 + 1
						b0 := r1 + u32(i); b1 := b0 + 1
						z3_append_tri_idx(&m, a0, b0, b1)
						z3_append_tri_idx(&m, a0, b1, a1)
					}
				}
				// Split 2-strip hard-edged clinker overlap return: bevel + recessed dark tarred caulk seam!
				for rs in 0 ..< 2 {
					ua := (f32(j) + ret_f[rs]) / f32(N_STRAKES)
					ub := (f32(j) + ret_f[rs + 1]) / f32(N_STRAKES)
					la, lb := ret_lap[rs], ret_lap[rs + 1]
					rc := (rs == 0) ? scale_rgb(sc, 0.72) : caulk_col
					ret_ref := norm_safe({side * 0.28, 1.0, 0})
					ret_s := u32(len(m.verts))
					for i in 0 ..= N_HULL {
						t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
						pa := skin_pt(t, ua, la, side)
						pb := skin_pt(t, ub, lb, side)
						append(&m.verts, Vertex3D{pa, ret_ref, rc, {f32(i) / f32(N_HULL), 0}})
						append(&m.verts, Vertex3D{pb, ret_ref, rc, {f32(i) / f32(N_HULL), 1}})
					}
					for i in 0 ..< N_HULL {
						a0 := ret_s + u32(i * 2); a1 := a0 + 1
						b0 := a0 + 2;             b1 := a0 + 3
						z3_append_tri_idx(&m, a0, a1, b1)
						z3_append_tri_idx(&m, a0, b1, b0)
					}
				}
			}

			// Pass-5 Singularity: 252 Recessed Iron Clinker Rivet-Nail Assemblies (2 sides x 7 strakes x 18)!
			{
				nail_iron := Vec4{0.145, 0.125, 0.095, MAT_WOOD}
				nail_rh := [4][2]f32{{0.0090, 0.0005}, {0.0070, 0.0022}, {0.0055, 0.0010}, {0.0040, 0.0014}}
				NS :: 12
				eps_n :: f32(0.001)
				for j in 0 ..< N_STRAKES {
					u_n := (f32(j) + 0.61) / f32(N_STRAKES)
					for k in 0 ..< 18 {
						t_n := -0.944444 + f32(k) / 9.0
						Pn := skin_pt(t_n, u_n, 0.003, side)
						Pt1 := skin_pt(min(t_n + eps_n, f32(1.0)), u_n, 0.003, side)
						Pt0 := skin_pt(max(t_n - eps_n, f32(-1.0)), u_n, 0.003, side)
						Pu1 := skin_pt(t_n, min(u_n + eps_n, f32(1.0)), 0.003, side)
						Pu0 := skin_pt(t_n, max(u_n - eps_n, f32(0.0)), 0.003, side)
						Tn := norm_safe((Pt1 - Pt0) * 1000.0, {0, 0, 1})
						dPu := (Pu1 - Pu0) * 1000.0
						Nn := norm_safe(vec3_cross(dPu, Tn) * side, {side, -0.25, 0})
						if mesh_dot(Nn, {side, -0.25, 0}) < 0 { Nn = -Nn }
						Bn := norm_safe(vec3_cross(Nn, Tn), {0, 1, 0})

						n_base := u32(len(m.verts))
						for ri in 0 ..< 4 {
							rr, hh := nail_rh[ri][0], nail_rh[ri][1]
							nc := (ri < 2) ? caulk_col : nail_iron
							for a_i in 0 ..< NS {
								a := math.TAU * f32(a_i) / f32(NS)
								rad_d := Tn * math.cos(a) + Bn * math.sin(a)
								pos := Pn + Nn * hh + rad_d * rr
								nrm := norm_safe(Nn + rad_d * ((ri == 0 || ri == 2) ? f32(0.35) : f32(-0.25)), Nn)
								append(&m.verts, Vertex3D{pos, nrm, nc, {f32(a_i) / f32(NS), f32(ri) / 3.0}})
							}
						}
						ctr_i := u32(len(m.verts))
						append(&m.verts, Vertex3D{Pn + Nn * 0.0015, Nn, scale_rgb(nail_iron, 1.15), {0.5, 1.0}})
						for ri in 0 ..< 3 {
							r0 := n_base + u32(ri * NS)
							r1 := r0 + u32(NS)
							for a_i in 0 ..< NS {
								an := (a_i + 1) % NS
								z3_append_tri_idx(&m, r0 + u32(a_i), r0 + u32(an), r1 + u32(an))
								z3_append_tri_idx(&m, r0 + u32(a_i), r1 + u32(an), r1 + u32(a_i))
							}
						}
						top_r := n_base + u32(3 * NS)
						for a_i in 0 ..< NS {
							an := (a_i + 1) % NS
							z3_append_tri_idx(&m, ctr_i, top_r + u32(a_i), top_r + u32(an))
						}
					}
				}
			}

			// Smooth inner hull skin (73 x 8 shared indexed vertices, zero chine gap!)
			in_start := u32(len(m.verts))
			for j in 0 ..= N_STRAKES {
				u := f32(j) / f32(N_STRAKES)
				for i in 0 ..= N_HULL {
					t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
					p := inner_pt(t, u, side)
					eps :: f32(0.001)
					dpt := (inner_pt(min(t + eps, f32(1.0)), u, side) - inner_pt(max(t - eps, f32(-1.0)), u, side)) * 1000.0
					dpu := (inner_pt(t, min(u + eps, f32(1.0)), side) - inner_pt(t, max(u - eps, f32(0.0)), side)) * 1000.0
					ref_n := Vec3{-side, 0.25, 0}
					n := norm_safe(vec3_cross(dpt, dpu) * side, norm_safe(ref_n))
					if mesh_dot(n, ref_n) < 0 { n = -n }
					ic := scale_rgb(rib_wood, 0.88 + 0.08 * u)
					append(&m.verts, Vertex3D{p, n, ic, {f32(i) / f32(N_HULL), u}})
				}
			}
			st := u32(N_HULL + 1)
			for j in 0 ..< N_STRAKES {
				r0 := in_start + u32(j) * st
				r1 := in_start + u32(j + 1) * st
				for i in 0 ..< N_HULL {
					a0 := r0 + u32(i); a1 := a0 + 1
					b0 := r1 + u32(i); b1 := b0 + 1
					z3_append_tri_idx(&m, a0, a1, b1)
					z3_append_tri_idx(&m, a0, b1, b0)
				}
			}

			// Continuous indexed 8-corner beveled swept dark-cedar gunwale rail + 37x8 outer rubbing wale
			gw_sec := [8][2]f32{
				{-0.028, 0.000}, {-0.034, 0.006}, {-0.034, 0.023}, {-0.027, 0.030},
				{ 0.009, 0.030}, { 0.016, 0.023}, { 0.016, 0.006}, { 0.000, 0.000},
			}
			gw_nrm := [8][2]f32{
				{-0.707, -0.707}, {-1.0, 0.0}, {-0.707, 0.707}, {0.0, 1.0},
				{ 0.707,  0.707}, { 1.0, 0.0}, { 0.707, -0.707}, {0.0, -1.0},
			}
			for f in 0 ..< 8 {
				fn := (f + 1) % 8
				fc := (f % 2 == 0) ? scale_rgb(dark_wood, 1.08) : dark_wood
				ref_f := Vec3{side * gw_nrm[f][0], gw_nrm[f][1], 0}
				g_pts := make([]Vec3, 2 * st_cols, context.temp_allocator)
				for i in 0 ..= N_HULL {
					t := -1.0 + 2.0 * f32(i) / f32(N_HULL)
					w, _, s, z := hull_params(t)
					g_pts[i * 2 + 0] = {side * (w + gw_sec[f][0]),  s + gw_sec[f][1],  z}
					g_pts[i * 2 + 1] = {side * (w + gw_sec[fn][0]), s + gw_sec[fn][1], z}
				}
				gs := u32(len(m.verts))
				for i in 0 ..= N_HULL {
					i0, i1 := max(i - 1, 0), min(i + 1, N_HULL)
					dt := (g_pts[i1 * 2] - g_pts[i0 * 2]) * 1000.0
					ds := (g_pts[i * 2 + 1] - g_pts[i * 2]) * 1000.0
					n_f := norm_safe(vec3_cross(ds, dt), norm_safe(ref_f))
					if mesh_dot(n_f, ref_f) < 0 { n_f = -n_f }
					append(&m.verts, Vertex3D{g_pts[i * 2 + 0], n_f, fc, {f32(i) / f32(N_HULL), 0}})
					append(&m.verts, Vertex3D{g_pts[i * 2 + 1], n_f, fc, {f32(i) / f32(N_HULL), 1}})
				}
				for i in 0 ..< N_HULL {
					a0 := gs + u32(i * 2); a1 := a0 + 1
					b0 := a0 + 2;          b1 := a0 + 3
					z3_append_tri_idx(&m, a0, b0, b1)
					z3_append_tri_idx(&m, a0, b1, a1)
				}
			}
			for end_t in ([2]f32{-1.0, 1.0}) {
				we, _, se, ze := hull_params(end_t)
				gc := Vec3{side * (we - 0.009), se + 0.015, ze}
				for f in 0 ..< 8 {
					fn := (f + 1) % 8
					pa := Vec3{side * (we + gw_sec[f][0]),  se + gw_sec[f][1],  ze}
					pb := Vec3{side * (we + gw_sec[fn][0]), se + gw_sec[fn][1], ze}
					emit_tri_oriented(&m, gc, pa, pb, {0, 0, end_t}, dark_wood)
				}
			}
			rw_pts: [37]Vec3
			rw_rad: [37]f32
			for i in 0 ..= 36 {
				t := -1.0 + 2.0 * f32(i) / 36.0
				rw_pts[i] = skin_pt(t, 0.78, 0.014, side)
				rw_rad[i] = 0.013
			}
			add_tube_apex(&m, rw_pts[:], rw_rad[:], 8, dark_wood, true, true, false)
		}
	}

	// Bow & stern transoms (stern transom features sculpted 16-segment curved U-notch for yuloh oar!)
	{
		wb, kb, sb, zb := hull_params(1.0)
		emit_quad_oriented(&m, {-wb * 0.48, kb, zb}, {wb * 0.48, kb, zb}, {wb, sb, zb}, {-wb, sb, zb}, {0, 0, 1}, dark_wood)
		emit_quad_oriented(&m, {-wb * 0.48 + 0.028, kb + 0.028, zb - 0.03}, {-wb + 0.028, sb, zb - 0.03}, {wb - 0.028, sb, zb - 0.03}, {wb * 0.48 - 0.028, kb + 0.028, zb - 0.03}, {0, 0, -1}, rib_wood)

		ws, ks, ss, zs := hull_params(-1.0)
		emit_quad_oriented(&m, {-ws * 0.48, ks, zs}, {-ws, ss, zs}, {-0.06, ss, zs}, {-0.06, ks, zs}, {0, 0, -1}, dark_wood)
		emit_quad_oriented(&m, { 0.06, ks, zs}, { 0.06, ss, zs}, { ws, ss, zs}, { ws * 0.48, ks, zs}, {0, 0, -1}, dark_wood)
		N_ARC :: 16
		for i in 0 ..< N_ARC {
			a0 := math.PI * f32(i) / f32(N_ARC)
			a1 := math.PI * f32(i + 1) / f32(N_ARC)
			x0, y0 := 0.060 * math.cos(a0), ss - 0.075 * math.sin(a0)
			x1, y1 := 0.060 * math.cos(a1), ss - 0.075 * math.sin(a1)
			emit_quad_oriented(&m, {x0, ks, zs}, {x0, y0, zs}, {x1, y1, zs}, {x1, ks, zs}, {0, 0, -1}, dark_wood)
			emit_quad_oriented(&m, {x0, ks + 0.028, zs + 0.03}, {x1, ks + 0.028, zs + 0.03}, {x1, y1, zs + 0.03}, {x0, y0, zs + 0.03}, {0, 0, 1}, rib_wood)
			am := (a0 + a1) * 0.5
			emit_quad_oriented(&m, {x0, y0, zs}, {x0, y0, zs + 0.03}, {x1, y1, zs + 0.03}, {x1, y1, zs}, {-math.cos(am), math.sin(am), 0}, wood_col)
		}
	}

	// 1B. 13 Continuous Curved Interior Bent-Wood Bilge Ribs (27 points x 10 sides each via add_tube_apex!)
	for rk in -6 ..= 6 {
		rz := f32(rk) * 0.30
		rt := rz / 2.45
		rpts: [27]Vec3
		rrad: [27]f32
		for j in 0 ..= 12 {
			u := 0.94 * f32(12 - j) / 12.0
			ip := inner_pt(rt, u, -1.0)
			rpts[j] = {ip.x + 0.014, ip.y + 0.012 * (1.0 - u), rz}
			rrad[j] = 0.016
		}
		_, rky, _, _ := hull_params(rt)
		rpts[13] = {0.0, rky + 0.044, rz}
		rrad[13] = 0.018
		for j in 0 ..= 12 {
			u := 0.94 * f32(j) / 12.0
			ip := inner_pt(rt, u, 1.0)
			rpts[14 + j] = {ip.x - 0.014, ip.y + 0.012 * (1.0 - u), rz}
			rrad[14 + j] = 0.016
		}
		add_tube_apex(&m, rpts[:], rrad[:], 14, scale_rgb(rib_wood, (rk % 2 == 0) ? 1.04 : 0.94), true, true, false)
	}

	// 1C. Slatted Wooden Bottom Decking (9 Continuous Rockered Beveled Floorboards Safely Above Waterline!)
	{
		for rk in -5 ..= 3 {
			bz := f32(rk) * 0.32
			wm, km, _, _ := hull_params(bz / 2.45)
			bhw := max(wm * 0.56 - 0.04, f32(0.10))
			y_top := max(f32(0.095), km + 0.205)
			add_box(&m, {0, y_top - 0.034, bz}, {bhw * 2.0, 0.024, 0.030}, 0, dark_wood)
		}

		SLATS :: 9
		SPANS :: 18
		bv :: f32(0.003)
		for pi in 0 ..< SLATS {
			pcol := scale_rgb(deck_col, 0.91 + 0.04 * f32((pi * 5) % 4))
			p_hi := scale_rgb(pcol, 0.72)
			p_sd := scale_rgb(pcol, 0.82)
			p_top := scale_rgb(pcol, 1.035)
			strip_n := [5]Vec3{{-1, 0, 0}, {-0.707, 0.707, 0}, {0, 1, 0}, {0.707, 0.707, 0}, {1, 0, 0}}
			strip_c := [5]Vec4{p_sd, p_hi, p_top, p_hi, p_sd}
			for f in 0 ..< 5 {
				ss := u32(len(m.verts))
				for seg in 0 ..= SPANS {
					z := -1.80 + 2.94 * f32(seg) / f32(SPANS)
					w, k, _, _ := hull_params(z / 2.45)
					h := max(w * 0.54 - 0.042, f32(0.12))
					x0 := -h + 2.0 * h * f32(pi) / f32(SLATS) + 0.003
					x1 := -h + 2.0 * h * f32(pi + 1) / f32(SLATS) - 0.003
					yt := max(f32(0.095), k + 0.205)
					yb := yt - 0.022
					prof := [6]Vec3{{x0, yb, z}, {x0, yt - bv, z}, {x0 + bv, yt, z}, {x1 - bv, yt, z}, {x1, yt - bv, z}, {x1, yb, z}}
					append(&m.verts, Vertex3D{prof[f],     strip_n[f], strip_c[f], {0, f32(seg) / f32(SPANS)}})
					append(&m.verts, Vertex3D{prof[f + 1], strip_n[f], strip_c[f], {1, f32(seg) / f32(SPANS)}})
				}
				for seg in 0 ..< SPANS {
					a0 := ss + u32(seg * 2); a1 := a0 + 1
					b0 := a0 + 2;            b1 := a0 + 3
					z3_append_tri_idx(&m, a0, b0, b1)
					z3_append_tri_idx(&m, a0, b1, a1)
				}
			}
			for end_i in ([2]int{0, SPANS}) {
				z := -1.80 + 2.94 * f32(end_i) / f32(SPANS)
				w, k, _, _ := hull_params(z / 2.45)
				h := max(w * 0.54 - 0.042, f32(0.12))
				x0 := -h + 2.0 * h * f32(pi) / f32(SLATS) + 0.003
				x1 := -h + 2.0 * h * f32(pi + 1) / f32(SLATS) - 0.003
				yt := max(f32(0.095), k + 0.205)
				nz: f32 = (end_i == 0) ? -1.0 : 1.0
				emit_quad_oriented(&m, {x0, yt - 0.022, z}, {x0, yt, z}, {x1, yt, z}, {x1, yt - 0.022, z}, {0, 0, nz}, p_sd)
			}
		}
	}

	// Curved foredeck planking (z = 1.14..2.34) supporting coiled painter & bow lantern pole
	foredeck_seg0_dy: f32 = 0.325
	for seg in 0 ..< 6 {
		za := lerp_f32(1.14, 2.34, f32(seg) / 6.0)
		zb := lerp_f32(1.14, 2.34, f32(seg + 1) / 6.0)
		zm := (za + zb) * 0.5
		wm, _, sm, _ := hull_params(zm / 2.45)
		dy := clamp(0.325 + 0.14 * max((zm - 1.50) / 0.85, f32(0.0)), f32(0.32), sm - 0.015)
		if seg == 0 {
			foredeck_seg0_dy = dy
		}
		add_beveled_box(&m, {0, dy, zm}, {max(wm * 1.88 - 0.06, f32(0.18)), 0.028, (zb - za) - 0.006}, 0, 0.004, scale_rgb(deck_col, 0.96 + 0.03 * f32(seg % 2)))
	}
	// Stern deck platform (z = -2.34..-1.78)
	for seg in 0 ..< 3 {
		za := lerp_f32(-2.34, -1.78, f32(seg) / 3.0)
		zb := lerp_f32(-2.34, -1.78, f32(seg + 1) / 3.0)
		zm := (za + zb) * 0.5
		wm, _, sm, _ := hull_params(zm / 2.45)
		add_beveled_box(&m, {0, sm - 0.04, zm}, {max(wm * 1.80 - 0.06, f32(0.22)), 0.026, (zb - za) - 0.006}, 0, 0.004, deck_col)
	}

	// Beveled cross thwart rower's bench + side support knees
	add_beveled_box(&m, {0, 0.32, 0.0}, {1.22, 0.055, 0.26}, 0, 0.008, wood_col)
	for sx in ([2]f32{-0.55, 0.55}) {
		add_beveled_box(&m, {sx, 0.21, 0.0}, {0.065, 0.17, 0.21}, 0, 0.006, dark_wood)
	}

	// 1D. Long Sweeping Carved Dragon-Scale Sculling Yuloh Oar seated in stern notch & trailing astern
	{
		oar_pts := [9]Vec3{
			{0.18, 0.64, -1.52},
			{0.11, 0.57, -1.96},
			{0.02, 0.50, -2.40}, // transom pivot collar (LOCKED!)
			{-0.06, 0.41, -2.78},
			{-0.14, 0.30, -3.14},
			{-0.21, 0.19, -3.46},
			{-0.27, 0.09, -3.76},
			{-0.32, 0.00, -4.02},
			{-0.35, -0.06, -4.22},
		}
		oar_rad := [9]f32{0.024, 0.029, 0.036, 0.034, 0.031, 0.028, 0.024, 0.019, 0.012}
		add_tube_path(&m, oar_pts[:6], oar_rad[:6], 20, oar_col, true)

		// Sculpted carved wooden dragon-head grip pommel (DSEG :: 24) + 120 carved neck scales + 12-strand crimson tassel!
		{
			d_axis := vec3_norm(oar_pts[0] - oar_pts[1])
			d_right := vec3_norm(vec3_cross({0, 1, 0}, d_axis))
			d_up := vec3_cross(d_axis, d_right)
			DSEG :: 24
			drings := [6][2]f32{
				{-0.020, 0.024}, {0.015, 0.030}, {0.048, 0.039},
				{0.082, 0.034}, {0.118, 0.026}, {0.142, 0.015},
			}
			dstart := u32(len(m.verts))
			for ri in 0 ..< 6 {
				ax := drings[ri][0]
				r0 := drings[ri][1]
				c := oar_pts[0] + d_axis * ax
				for s in 0 ..< DSEG {
					a := math.TAU * f32(s) / f32(DSEG)
					brow := (ri == 2 || ri == 3) ? (0.0075 * (math.exp(-8.0 * (a - 0.75) * (a - 0.75)) + math.exp(-8.0 * (a - (math.PI - 0.75)) * (a - (math.PI - 0.75))))) : f32(0.0)
					crest := (ri >= 1 && ri <= 3) ? (0.0085 * math.exp(-10.0 * (a - math.PI * 0.5) * (a - math.PI * 0.5))) : f32(0.0)
					jaw := (ri == 3 || ri == 4) ? (0.0045 * math.exp(-8.0 * (a - 1.5 * math.PI) * (a - 1.5 * math.PI))) : f32(0.0)
					rad := r0 + brow + crest + jaw
					rn := d_right * math.cos(a) + d_up * math.sin(a)
					dc := (brow > 0.002 || crest > 0.002) ? scale_rgb(oar_col, 1.16) : scale_rgb(oar_col, 0.90 + 0.10 * math.sin(a))
					append(&m.verts, Vertex3D{c + rn * rad, vec3_norm(rn), dc, {f32(s) / f32(DSEG), f32(ri) / 5.0}})
				}
			}
			ds := u32(DSEG)
			for ri in 0 ..< 5 {
				r0 := dstart + u32(ri) * ds
				r1 := dstart + u32(ri + 1) * ds
				for s in 0 ..< DSEG {
					sn := (s + 1) % DSEG
					z3_append_tri_idx(&m, r0 + u32(s), r0 + u32(sn), r1 + u32(sn))
					z3_append_tri_idx(&m, r0 + u32(s), r1 + u32(sn), r1 + u32(s))
				}
			}
			tip_p := oar_pts[0] + d_axis * 0.148
			t_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{tip_p, d_axis, scale_rgb(oar_col, 0.85), {0.5, 1.0}})
			last_r := dstart + 5 * ds
			for s in 0 ..< DSEG {
				sn := (s + 1) % DSEG
				z3_append_tri_idx(&m, t_idx, last_r + u32(s), last_r + u32(sn))
			}
			for sd in ([2]f32{-1.0, 1.0}) {
				eye_p := oar_pts[0] + d_axis * 0.068 + d_right * (sd * 0.028) + d_up * 0.016
				add_sphere_clean(&m, eye_p, 0.0068, 6, 12, brass)
				hpts := [4]Vec3{
					oar_pts[0] + d_axis * 0.042 + d_right * (sd * 0.022) + d_up * 0.028,
					oar_pts[0] + d_axis * 0.018 + d_right * (sd * 0.032) + d_up * 0.046,
					oar_pts[0] - d_axis * 0.016 + d_right * (sd * 0.036) + d_up * 0.052,
					oar_pts[0] - d_axis * 0.048 + d_right * (sd * 0.032) + d_up * 0.048,
				}
				hrad := [4]f32{0.0082, 0.0064, 0.0044, 0.0018}
				add_tube_apex(&m, hpts[:], hrad[:], 8, dark_wood, true, true, false)
			}

			// Pass-4 Zenith: 10 staggered rows x 12 hexagonal carved wooden dragon neck scales (120 scales!)
			{
				scale_off := [6][2]f32{
					{-0.235,  0.008}, { 0.000,  0.012}, { 0.235,  0.008},
					{ 0.210, -0.003}, { 0.000, -0.011}, {-0.210, -0.003},
				}
				for j in 0 ..< 10 {
					s_ax := -0.067 - 0.024 * f32(j)
					for k in 0 ..< 12 {
						a := math.TAU * (f32(k) + 0.5 * f32(j % 2)) / 12.0
						scol := ((j + k) % 2 == 0) ? scale_rgb(oar_col, 1.13) : rib_wood
						N_c := d_right * math.cos(a) + d_up * math.sin(a)
						rad_c := 0.024 - 0.005 * s_ax / 0.451 + 0.0007
						ctr := oar_pts[0] + d_axis * s_ax + N_c * (rad_c + 0.0025)
						perim: [6]Vec3
						for pi in 0 ..< 6 {
							da := scale_off[pi][0]
							ds_v := scale_off[pi][1]
							N_p := d_right * math.cos(a + da) + d_up * math.sin(a + da)
							rad_p := 0.024 - 0.005 * (s_ax + ds_v) / 0.451 + 0.0007
							perim[pi] = oar_pts[0] + d_axis * (s_ax + ds_v) + N_p * rad_p
						}
						fnrms: [6]Vec3
						n_ctr := Vec3{}
						for pi in 0 ..< 6 {
							pn := (pi + 1) % 6
							raw := vec3_cross((perim[pi] - ctr) * 1000.0, (perim[pn] - ctr) * 1000.0)
							if mesh_dot(raw, N_c) < 0 { raw = -raw }
							fn := norm_safe(raw, N_c)
							fnrms[pi] = fn
							n_ctr += fn
						}
						n_ctr = norm_safe(n_ctr, N_c)
						s_base := u32(len(m.verts))
						crown_c := scale_rgb(blade_col, 1.12)
						skirt_c := scale_rgb(blade_col, 0.74)
						append(&m.verts, Vertex3D{ctr, n_ctr, tint_rgb(scol, crown_c, 0.38), {0.5, 0.5}})
						for pi in 0 ..< 6 {
							np := norm_safe(fnrms[pi] + fnrms[(pi + 5) % 6], N_c)
							append(&m.verts, Vertex3D{perim[pi], np, tint_rgb(scol, skirt_c, 0.42), {0, 0}})
						}
						for pi in 0 ..< 6 {
							pn := (pi + 1) % 6
							z3_append_tri_idx(&m, s_base, s_base + 1 + u32(pi), s_base + 1 + u32(pn))
						}
					}
				}
				// Brass collar bead & 12 hanging crimson silk tassel strands (9 samples x 6 sides)
				H := oar_pts[0] - d_axis * 0.039 - d_up * 0.024
				add_sphere_clean(&m, H, 0.009, 6, 10, brass)
				for k in 0 ..< 12 {
					a := math.TAU * f32(k) / 12.0
					tpts: [9]Vec3
					trad: [9]f32
					for i in 0 ..= 8 {
						u := f32(i) / 8.0
						tpts[i] = H + Vec3{
							(0.005 + 0.011 * u) * math.cos(a) + 0.012 * u * u,
							-0.084 * u,
							(0.005 + 0.011 * u) * math.sin(a) - 0.009 * u * u,
						}
						trad[i] = 0.0015 - 0.0006 * u
					}
					add_tube_apex(&m, tpts[:], trad[:], 6, scale_rgb(curtain_c, 0.90 + 0.12 * f32(k % 2)), true, true, false)
				}
			}
		}

		add_cylinder_between(&m, oar_pts[1] * 0.2 + oar_pts[2] * 0.8, oar_pts[2] * 0.8 + oar_pts[3] * 0.2, 0.044, 0.044, 24, rope_col, true)
		for bi in 5 ..< 8 {
			p0 := oar_pts[bi]
			p1 := oar_pts[bi + 1]
			tg := vec3_norm(p1 - p0)
			u := vec3_norm(vec3_cross({0, 1, 0}, tg))
			v := vec3_cross(tg, u)
			for sub in 0 ..< 3 {
				f0 := f32(sub) / 3.0
				f1 := f32(sub + 1) / 3.0
				qa := p0 * (1.0 - f0) + p1 * f0
				qb := p0 * (1.0 - f1) + p1 * f1
				s0 := (f32(bi - 5) + f0) / 3.0
				s1 := (f32(bi - 5) + f1) / 3.0
				w0 := f32(0.032 + 0.068 * math.sin(s0 * math.PI * 0.88))
				w1 := f32(0.032 + 0.068 * math.sin(s1 * math.PI * 0.88))
				th0 := 0.014 - 0.009 * s0
				th1 := 0.014 - 0.009 * s1
				a0 := qa - u * w0 + v * th0; b0 := qa + u * w0 + v * th0
				c0 := qa + u * w0 - v * th0; d0 := qa - u * w0 - v * th0
				a1 := qb - u * w1 + v * th1; b1 := qb + u * w1 + v * th1
				c1 := qb + u * w1 - v * th1; d1 := qb - u * w1 - v * th1
				emit_quad_oriented(&m, a0, b0, b1, a1,  v, blade_col)
				emit_quad_oriented(&m, c0, d0, d1, c1, -v, scale_rgb(blade_col, 0.86))
				emit_quad_oriented(&m, b0, c0, c1, b1,  u, scale_rgb(blade_col, 0.92))
				emit_quad_oriented(&m, d0, a0, a1, d1, -u, scale_rgb(blade_col, 0.92))
				if bi == 7 && sub == 2 {
					emit_quad_oriented(&m, a1, b1, c1, d1, tg, blade_col)
				}
			}
		}
	}

	// 1E. 9-Hoop Arched Woven Herringbone Bamboo Canopy (64x32) + 8x6 3-Row Ribbons + Rolled Silk Side Flaps!
	ARCH_N  :: 64
	Z_SPANS :: 32
	arch_pt :: proc(t_rad, z, radial_off: f32) -> Vec3 {
		nx := 0.88 * math.cos(t_rad)
		ny := 0.66 * math.sin(t_rad)
		n := vec3_norm({nx, ny, 0})
		return Vec3{0.66 * math.cos(t_rad), 0.32 + 0.88 * math.sin(t_rad), z} + n * radial_off
	}

	// Indexed outer woven bamboo mat skin + closed front/rear rims!
	{
		out_start := u32(len(m.verts))
		for zi in 0 ..= Z_SPANS {
			z := lerp_f32(-0.96, 0.88, f32(zi) / f32(Z_SPANS))
			for ai in 0 ..= ARCH_N {
				a := math.PI * f32(ai) / f32(ARCH_N)
				n := norm_safe({0.88 * math.cos(a), 0.66 * math.sin(a), 0})
				is_light := ((ai + ((ai / 8) % 2 == 0 ? zi : (Z_SPANS - zi))) / 2) % 2 == 0
				wc := is_light ? straw_col : bamboo_col
				wc = scale_rgb(wc, 0.94 + 0.06 * math.cos(f32(ai * 3 + zi * 2)))
				append(&m.verts, Vertex3D{arch_pt(a, z, 0.008), n, wc, {f32(ai) / f32(ARCH_N), f32(zi) / f32(Z_SPANS)}})
			}
		}
		st := u32(ARCH_N + 1)
		for zi in 0 ..< Z_SPANS {
			r0 := out_start + u32(zi) * st
			r1 := out_start + u32(zi + 1) * st
			for ai in 0 ..< ARCH_N {
				a0 := r0 + u32(ai); a1 := a0 + 1
				b0 := r1 + u32(ai); b1 := b0 + 1
				z3_append_tri_idx(&m, a0, a1, b1)
				z3_append_tri_idx(&m, a0, b1, b0)
			}
		}
		for ai in 0 ..< ARCH_N {
			a0 := math.PI * f32(ai) / f32(ARCH_N)
			a1 := math.PI * f32(ai + 1) / f32(ARCH_N)
			emit_quad_oriented(&m, arch_pt(a0, -0.96, 0.008), arch_pt(a0, -0.96, -0.008), arch_pt(a1, -0.96, -0.008), arch_pt(a1, -0.96, 0.008), {0, 0, -1}, dark_wood)
			emit_quad_oriented(&m, arch_pt(a0,  0.88, 0.008), arch_pt(a1,  0.88,  0.008), arch_pt(a1,  0.88, -0.008), arch_pt(a0,  0.88, -0.008), {0, 0,  1}, dark_wood)
		}
	}
	// Smooth indexed inner dark bamboo mat lining
	{
		in_start := u32(len(m.verts))
		in_col := scale_rgb(bamboo_col, 0.68)
		for zi in 0 ..= Z_SPANS {
			z := lerp_f32(-0.96, 0.88, f32(zi) / f32(Z_SPANS))
			for ai in 0 ..= ARCH_N {
				a := math.PI * f32(ai) / f32(ARCH_N)
				n := -norm_safe({0.88 * math.cos(a), 0.66 * math.sin(a), 0})
				append(&m.verts, Vertex3D{arch_pt(a, z, -0.008), n, in_col, {f32(ai) / f32(ARCH_N), f32(zi) / f32(Z_SPANS)}})
			}
		}
		st := u32(ARCH_N + 1)
		for zi in 0 ..< Z_SPANS {
			r0 := in_start + u32(zi) * st
			r1 := in_start + u32(zi + 1) * st
			for ai in 0 ..< ARCH_N {
				a0 := r0 + u32(ai); a1 := a0 + 1
				b0 := r1 + u32(ai); b1 := b0 + 1
				z3_append_tri_idx(&m, a0, b0, b1)
				z3_append_tri_idx(&m, a0, b1, a1)
			}
		}
	}

	// 9 continuous smooth cedar arched hoop ribs + raised hemp lashing bindings
	for hk in 0 ..< 9 {
		hz := -0.936 + 0.224 * f32(hk)
		hr: f32 = (hk == 0 || hk == 8) ? 0.026 : 0.021
		p: [29]Vec3
		r: [29]f32
		for i in 0 ..= 28 {
			p[i] = arch_pt(math.PI * f32(i) / 28.0, hz, -0.028)
			r[i] = hr
		}
		add_tube_path(&m, p[:], r[:], 10, dark_wood, true)
		for k in ([3]int{4, 14, 24}) {
			add_cylinder_between(&m, p[k - 1], p[k + 1], hr + 0.0045, hr + 0.0045, 12, rope_col, true)
		}
	}

	// Pass-5 Singularity: 8 bays x 12 ultra-fine chevron herringbone bamboo weave ribbons (129 x 3 indexed strips!)
	{
		rib_prof := [3][2]f32{{-0.0080, 0.0045}, {0.000, 0.0072}, {0.0080, 0.0045}}
		rpos := make([]Vec3, 129 * 3, context.temp_allocator)
		rref := make([]Vec3, 129 * 3, context.temp_allocator)
		rcol_arr := make([]Vec4, 129 * 3, context.temp_allocator)
		for b in 0 ..< 8 {
			b_sgn: f32 = (b % 2 == 0) ? 1.0 : -1.0
			for j in 0 ..< 12 {
				rcol := ((b + j) % 2 == 0) ? bamboo_col : straw_col
				zc := -0.92 + 0.225 * (f32(b) + (f32(j) + 0.5) / 12.0)
				for i in 0 ..= 128 {
					v := f32(i) / 128.0
					a := math.PI * v
					dz := b_sgn * 0.0038 * (1.0 - 4.0 * abs(v - 0.5))
					wv := math.cos(32.0 * math.PI * v + math.PI * f32(j))
					weave := 0.0011 * wv
					ref_n := norm_safe({0.88 * math.cos(a), 0.66 * math.sin(a), 0})
					sh := 0.90 + 0.08 * wv
					for row in 0 ..< 3 {
						idx := row * 129 + i
						rpos[idx] = arch_pt(a, zc + dz + rib_prof[row][0], rib_prof[row][1] + weave)
						rref[idx] = ref_n
						rcol_arr[idx] = scale_rgb(rcol, sh * ((row == 1) ? f32(1.05) : f32(0.95)))
					}
				}
				z3_add_conformal_grid(&m, 128, 2, rpos, rref, rcol_arr)
			}
		}
	}

	// Pass-5 Singularity: Tied Roll-Up Crimson Silk Awning Side Flaps (48x24 fluted bolster + 32-seg hemp lashings!)
	{
		tie_z := [4]f32{-0.712, -0.264, 0.184, 0.632}
		for s in ([2]f32{-1.0, 1.0}) {
			RN :: 48; RS :: 24
			fpos := make([]Vec3, (RN + 1) * RS, context.temp_allocator)
			fref := make([]Vec3, (RN + 1) * RS, context.temp_allocator)
			fcol := make([]Vec4, (RN + 1) * RS, context.temp_allocator)
			for i in 0 ..= RN {
				z := lerp_f32(-0.888, 0.808, f32(i) / f32(RN))
				ctr := Vec3{s * 0.676, 0.424, z}
				for j in 0 ..< RS {
					a := math.TAU * f32(j) / f32(RS)
					rad := 0.034 + 0.0015 * math.cos(6.0 * a) + 0.0007 * math.sin(12.0 * a + 6.0 * z)
					d_r := Vec3{math.cos(a), math.sin(a), 0}
					idx := i * RS + j
					fpos[idx] = ctr + d_r * rad
					fref[idx] = d_r
					fcol[idx] = scale_rgb(curtain_c, 0.94 + 0.08 * math.cos(6.0 * a))
				}
			}
			z3_add_wrapped_grid(&m, RS, RN, fpos, fref, fcol, true, false)
			// Close roll ends with dark rolled silk spiral caps
			for end_i in ([2]int{0, RN}) {
				z_e := (end_i == 0) ? f32(-0.888) : f32(0.808)
				nz_e: f32 = (end_i == 0) ? -1.0 : 1.0
				ce := Vec3{s * 0.676, 0.424, z_e}
				end_c := scale_rgb(curtain_c, 0.64)
				for j in 0 ..< RS {
					jn := (j + 1) % RS
					emit_tri_oriented(&m, ce, fpos[end_i * RS + j], fpos[end_i * RS + jn], {0, 0, nz_e}, end_c)
				}
			}
			// Double-sided 48-span cloth connecting strip joining awning arch to roll (separate outer & inner normals!)
			a_edge := (s > 0) ? f32(0.16) : (math.PI - f32(0.16))
			for face_s in ([2]f32{1.0, -1.0}) {
				cs_start := u32(len(m.verts))
				c_nrm := Vec3{s * face_s, 0.18 * face_s, 0}
				c_nrm = norm_safe(c_nrm)
				cc := (face_s > 0) ? curtain_c : scale_rgb(curtain_c, 0.72)
				off_f := c_nrm * 0.0012
				for i in 0 ..= RN {
					z := lerp_f32(-0.888, 0.808, f32(i) / f32(RN))
					p_top := arch_pt(a_edge, z, 0.009) + off_f
					p_bot := Vec3{s * 0.676, 0.456, z} + off_f
					append(&m.verts, Vertex3D{p_top, c_nrm, cc, {0, f32(i) / f32(RN)}})
					append(&m.verts, Vertex3D{p_bot, c_nrm, cc, {1, f32(i) / f32(RN)}})
				}
				for i in 0 ..< RN {
					a0 := cs_start + u32(i * 2); a1 := a0 + 1
					b0 := a0 + 2;                b1 := a0 + 3
					z3_append_tri_idx(&m, a0, a1, b1)
					z3_append_tri_idx(&m, a0, b1, b0)
				}
			}
			// 4 Hemp tie-loops wrapping rolled side flap (32 samples!) + dangling tied tails!
			for tz in tie_z {
				lpts: [32]Vec3
				lrad: [32]f32
				for k in 0 ..< 32 {
					a := math.TAU * f32(k) / 32.0
					lpts[k] = {s * 0.676 + 0.036 * math.cos(a), 0.424 + 0.036 * math.sin(a), tz}
					lrad[k] = 0.0030
				}
				add_tube_apex(&m, lpts[:], lrad[:], 8, rope_col, false, false, true)
				for td in ([2]f32{-1.0, 1.0}) {
					tail_pts: [6]Vec3
					tail_rad: [6]f32
					for k in 0 ..= 5 {
						u := f32(k) / 5.0
						tail_pts[k] = {
							s * (0.676 + 0.038 + 0.008 * u),
							0.424 - 0.052 * u,
							tz + td * (0.004 + 0.012 * u),
						}
						tail_rad[k] = 0.0025 - 0.0005 * u
					}
					add_tube_apex(&m, tail_pts[:], tail_rad[:], 6, rope_col, true, true, false)
				}
			}
		}
	}

	// Rolled front crimson silk entrance curtain suspended below front canopy arch (z = +0.905)
	{
		roll_y: f32 = 0.945
		roll_z: f32 = 0.905
		add_cylinder_between(&m, {-0.38, roll_y, roll_z}, {0.38, roll_y, roll_z}, 0.054, 0.054, 32, curtain_c, true)
		for sx in ([2]f32{-0.33, 0.33}) {
			add_cylinder_between(&m, {sx - 0.010, roll_y, roll_z}, {sx + 0.010, roll_y, roll_z}, 0.056, 0.056, 24, brass, true)
		}
		for sx in ([2]f32{-0.24, 0.24}) {
			add_cylinder_between(&m, {sx - 0.015, roll_y, roll_z}, {sx + 0.015, roll_y, roll_z}, 0.060, 0.060, 16, rope_col, true)
			arch_a := math.acos(clamp(sx / 0.66, f32(-0.95), f32(0.95)))
			top_a := arch_pt(arch_a, 0.88, -0.014)
			add_cylinder_between(&m, {sx, roll_y + 0.052, roll_z}, top_a, 0.007, 0.007, 8, rope_col, true)
		}
		for sx in ([2]f32{-0.382, 0.382}) {
			add_cylinder_between(&m, {sx, roll_y, roll_z}, {sx + (sx > 0 ? 0.008 : -0.008), roll_y, roll_z}, 0.036, 0.036, 16, scale_rgb(curtain_c, 0.62), true)
		}
	}

	// 1F. Grounded 3-Turn Spiral Bow Painter Coil (193x8) + Bezier Lead to Starboard Cleat!
	{
		p_y := foredeck_seg0_dy + 0.025
		sp_pts: [193]Vec3
		sp_rad: [193]f32
		for i in 0 ..= 192 {
			u := f32(i) / 192.0
			a := 6.0 * math.PI * u
			R := 0.027 + 0.069 * u
			sp_pts[i] = {R * math.cos(a), p_y, 1.24 + R * math.sin(a)}
			sp_rad[i] = 0.011 * (1.0 + 0.035 * math.sin(48.0 * math.PI * u))
		}
		add_tube_apex(&m, sp_pts[:], sp_rad[:], 12, rope_col, true, true, false)

		ld_pts: [17]Vec3
		ld_rad: [17]f32
		for i in 0 ..= 16 {
			t := f32(i) / 16.0
			ld_pts[i] = cubic_bezier(sp_pts[192], {0.100, 0.375, 1.36}, {0.135, 0.397, 1.43}, {0.242, 0.385, 1.44}, t)
			ld_rad[i] = 0.0105 - 0.0015 * t
		}
		add_tube_apex(&m, ld_pts[:], ld_rad[:], 8, rope_col, true, true, false)
	}

	// Twin Carved Wooden Foredeck Mooring Cleats with Figure-8 Hemp Lines
	for sx in ([2]f32{-1.0, 1.0}) {
		C := Vec3{sx * 0.265, 0.339, 1.44}
		add_beveled_box(&m, C + Vec3{0, 0.009, 0}, {0.078, 0.018, 0.166}, 0, 0.004, wood_col)
		for sz_p in ([2]f32{-0.042, 0.042}) {
			add_cylinder_between(&m, C + Vec3{0, 0.017, sz_p}, C + Vec3{0, 0.064, sz_p}, 0.014, 0.011, 10, dark_wood, true)
		}
		cb_pts: [9]Vec3
		cb_rad := [9]f32{0.006, 0.011, 0.014, 0.015, 0.016, 0.015, 0.014, 0.011, 0.006}
		for i in 0 ..< 9 {
			u := f32(i) / 8.0
			du := 2.0 * u - 1.0
			cb_pts[i] = C + Vec3{0, 0.063 + 0.014 * du * du, 0.196 * (u - 0.5)}
		}
		add_tube_apex(&m, cb_pts[:], cb_rad[:], 10, rib_wood, true, true, false)
		for ef_s in ([2]f32{-1.0, 1.0}) {
			fa := C + Vec3{0, 0.075, ef_s * 0.088}
			fb := C + Vec3{0, 0.077, ef_s * 0.097}
			add_cylinder_between(&m, fa, fb, 0.011, 0.009, 8, brass, true)
		}
		for j in 0 ..< 2 {
			f8_pts: [48]Vec3
			f8_rad: [48]f32
			for i in 0 ..< 48 {
				a := math.TAU * f32(i) / 48.0
				f8_pts[i] = C + Vec3{0.024 * math.sin(2.0 * a), 0.030 + 0.012 * f32(j) + 0.005 * math.cos(a), 0.068 * math.sin(a)}
				f8_rad[i] = 0.0038
			}
			add_tube_apex(&m, f8_pts[:], f8_rad[:], 6, rope_col, false, false, true)
		}
	}

	// 1G. Curved Wooden Bow Lantern Pole with Hemp Lashings, Brass Ferrule & Glowing Bow Crimson Lantern
	bow_base := Vec3{0, 0.38, 1.78}
	bow_top  := Vec3{0, 1.44, 2.02}
	bow_tip  := Vec3{0, 1.40, 2.24}
	add_cylinder(&m, {0, 0.36, 1.78}, 0.062, 0.052, 0.065, 14, dark_wood)
	add_cylinder_between(&m, bow_base, bow_top, 0.034, 0.024, 12, wood_col)
	add_cylinder_between(&m, bow_top, bow_tip, 0.024, 0.020, 12, wood_col)
	add_rope_coil(&m, {0, 1.39, 2.01}, 0.029, 0.006, 3, 0.012, rope_col)
	add_cylinder_between(&m, bow_top * 0.22 + bow_tip * 0.78, bow_tip, 0.023, 0.021, 16, brass)
	// Three chased brass ferrule beads along bow river-lantern spar!
	{
		b_ax := norm_safe(bow_tip - bow_top)
		b_u := Vec3{1, 0, 0}
		b_v := vec3_cross(b_ax, b_u)
		for f_b in ([3]f32{0.81, 0.88, 0.95}) {
			Q := bow_top * (1.0 - f_b) + bow_tip * f_b
			fpts: [32]Vec3
			frad: [32]f32
			for k in 0 ..< 32 {
				a := math.TAU * f32(k) / 32.0
				fpts[k] = Q + (b_u * math.cos(a) + b_v * math.sin(a)) * 0.023
				frad[k] = 0.0018
			}
			add_tube_apex(&m, fpts[:], frad[:], 6, scale_rgb(brass, 1.12), false, false, true)
		}
	}
	add_hanging_lantern_clean(&m, bow_tip, 0.16, 0.145, 0, dark_wood, brass, lantern_em, cinnabar)

	// 1H. Stowed Silk-Wrapped Wooden Tea Chests & 56-Seg Glazed Ceramic Wine Jars Inside Hull!
	jar_prof := [10][2]f32{
		{0.062, 0.000}, {0.072, 0.009}, {0.086, 0.044}, {0.092, 0.090}, {0.091, 0.112},
		{0.083, 0.164}, {0.057, 0.192}, {0.048, 0.201}, {0.052, 0.210}, {0.052, 0.219},
	}
	for cz, ci in ([2]f32{-0.52, +0.58}) {
		_, ky, _, _ := hull_params(cz / 2.45)
		y_deck := max(f32(0.095), ky + 0.205)
		for j in 0 ..< 2 {
			cy := y_deck + 0.079 + 0.158 * f32(j)
			add_beveled_box(&m, {-0.119, cy, cz}, {0.292, 0.158, 0.284}, 0, 0.012, scale_rgb(wood_col, 0.96 + 0.08 * f32(j)))
			for sx in ([2]f32{-0.211, -0.027}) {
				for sz in ([2]f32{-1.0, 1.0}) {
					add_box(&m, {sx, cy, cz + sz * 0.144}, {0.021, 0.136, 0.006}, 0, dark_wood)
				}
				add_box(&m, {sx, cy + 0.080, cz}, {0.021, 0.006, 0.286}, 0, dark_wood)
			}
			// Silk merchant obi wrapping bands on both +/-X faces w/ bright silk edge sheen
			obi_c := ((ci + j) % 2 == 0) ? obi_crim : obi_jade
			for sx_f in ([2]f32{-1.0, 1.0}) {
				add_beveled_box(&m, {-0.119 + sx_f * 0.147, cy, cz}, {0.003, 0.132, 0.075}, 0, 0.001, scale_rgb(obi_c, 1.13))
			}
			// Upper lid crossed silk binding bands + vermilion merchant paper seal sitting cleanly above!
			if j == 1 {
				add_beveled_box(&m, {-0.119, cy + 0.0840, cz}, {0.270, 0.003, 0.020}, +0.62, 0.0008, scale_rgb(obi_c, 1.13))
				add_beveled_box(&m, {-0.119, cy + 0.0875, cz}, {0.270, 0.003, 0.020}, -0.62, 0.0008, scale_rgb(obi_c, 0.95))
				add_box(&m, {-0.119, cy + 0.0905, cz}, {0.068, 0.003, 0.092}, 0, cinnabar)
			}
		}
		// 56-seg Glazed ceramic wine jar on starboard side with twin brass accent bands & turned lid!
		jcol := (ci == 0) ? jar_cel : jar_amber
		add_lathe_clean(&m, {0.160, y_deck, cz}, jar_prof[:], 56, jcol, true, true)
		add_torus_y(&m, {0.160, y_deck + 0.044, cz}, 0.086, 0.0018, 56, 8, brass)
		add_torus_y(&m, {0.160, y_deck + 0.164, cz}, 0.083, 0.0018, 56, 8, brass)
		add_torus_y(&m, {0.160, y_deck + 0.198, cz}, 0.052, 0.0045, 48, 10, rope_col)
		lid_j := [3][2]f32{{0.048, 0.000}, {0.048, 0.004}, {0.039, 0.014}}
		add_lathe_clean(&m, {0.160, y_deck + 0.219, cz}, lid_j[:], 24, brass, false, true)
		add_sphere_clean(&m, {0.160, y_deck + 0.237, cz}, 0.012, 6, 12, brass)
	}

	// Pass-4 Zenith: 49x12 Bamboo Punting Pole w/ 7 Nodes & 36-Seg Woven Wicker Fish Creel w/ 16 Stakes!
	{
		pole_pts: [49]Vec3
		pole_rad: [49]f32
		for i in 0 ..= 48 {
			u := f32(i) / 48.0
			pole_pts[i] = {-0.317 - 0.009 * math.sin(math.PI * u), 0.116 + 0.031 * math.sin(math.PI * u), -0.85 + 1.70 * u}
			pole_rad[i] = 0.011 - 0.005 * u
		}
		add_tube_apex(&m, pole_pts[:], pole_rad[:], 12, bamboo_col, true, true, false)
		node_c := scale_rgb(bamboo_col, 0.76)
		for ni in 1 ..= 7 {
			idx := ni * 6
			tg := norm_safe(pole_pts[idx + 1] - pole_pts[idx - 1])
			add_cylinder_between(&m, pole_pts[idx] - tg * 0.0045, pole_pts[idx] + tg * 0.0045, pole_rad[idx] + 0.002, pole_rad[idx] + 0.002, 12, node_c, true)
		}

		// Open coiled woven wicker fishing creel resting on floorboards at B = {0.125, 0.095, 0.290}
		B := Vec3{0.125, 0.095, 0.290}
		creel_prof := [9][2]f32{
			{0.073, 0.000}, {0.083, 0.012}, {0.096, 0.102}, {0.078, 0.139}, {0.076, 0.146},
			{0.068, 0.146}, {0.070, 0.138}, {0.088, 0.100}, {0.075, 0.014},
		}
		add_lathe_clean(&m, B, creel_prof[:], 36, dark_wood, true, false)
		for s in 0 ..< 36 {
			a0 := math.TAU * f32(s) / 36.0
			a1 := math.TAU * f32((s + 1) % 36) / 36.0
			emit_tri_oriented(&m, B + Vec3{0, 0.014, 0}, B + Vec3{0.075 * math.cos(a1), 0.014, 0.075 * math.sin(a1)}, B + Vec3{0.075 * math.cos(a0), 0.014, 0.075 * math.sin(a0)}, {0, 1, 0}, dark_wood)
		}
		creel_r :: proc(h: f32) -> f32 {
			return (h <= 0.102) ? (0.083 + 0.013 * (h - 0.012) / 0.090) : (0.096 - 0.018 * (h - 0.102) / 0.037)
		}
		COIL_N :: 512
		c_pts: [COIL_N + 1]Vec3
		c_rad: [COIL_N + 1]f32
		c_col: [COIL_N + 1]Vec4
		for i in 0 ..= COIL_N {
			u := f32(i) / f32(COIL_N)
			a := 12.0 * math.TAU * u
			h := 0.014 + 0.124 * u
			R := creel_r(h) + 0.002 + 0.0008 * math.cos(16.0 * a + 12.0 * math.TAU * u)
			c_pts[i] = B + Vec3{R * math.cos(a), h, R * math.sin(a)}
			c_rad[i] = 0.0046
			c_col[i] = ((i / 16) % 2 == 0) ? rope_col : straw_col
		}
		z3_add_tube_colored(&m, c_pts[:], c_rad[:], c_col[:], 6, true, true, false)
		// 16 vertical undulating wicker stakes woven over/under the 12 horizontal coils!
		for k in 0 ..< 16 {
			a := math.TAU * f32(k) / 16.0
			st_pts: [17]Vec3
			st_rad: [17]f32
			for i in 0 ..= 16 {
				u := f32(i) / 16.0
				h := 0.014 + 0.124 * u
				R := creel_r(h) + 0.003 * math.cos(12.0 * math.TAU * u)
				st_pts[i] = B + Vec3{R * math.cos(a), h, R * math.sin(a)}
				st_rad[i] = 0.0023
			}
			add_tube_apex(&m, st_pts[:], st_rad[:], 5, straw_col, true, true, false)
		}
		add_torus_y(&m, B + Vec3{0, 0.146, 0}, 0.072, 0.005, 36, 8, straw_col)
	}

	return m
}


// =========================================================================
// 2. HERO RIVERSIDE MILL WATERWHEEL (~190k VERTS: BOLTED FLANGED OAK HUB,
//    DOUBLE-LAMINATED SPOKES + DUAL SUNMAO PEGS, 16 4-PLANK STRAPPED
//    PADDLES, TRAILING EMERALD MOSS STRANDS & 576 GLISTENING WATER BEADS!)
// =========================================================================
// Centered at {0, 0, 0}, rotating continuously around local +Z.
build_waterwheel_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 215000)
	reserve(&m.indices, 1080000)
	cedar    := Vec4{0.38, 0.24, 0.14, MAT_WOOD}
	oak      := Vec4{0.325, 0.196, 0.098, MAT_WOOD}
	worn     := Vec4{0.48, 0.33, 0.20, MAT_WOOD}
	wet_dark := Vec4{0.21, 0.16, 0.11, MAT_WOOD}
	moss_tin := Vec4{0.19, 0.27, 0.12, MAT_WOOD}
	moss_dp  := Vec4{0.148, 0.242, 0.081, MAT_WOOD}
	iron     := Vec4{0.15, 0.17, 0.18, MAT_GLAZED}
	iron_hi  := Vec4{0.28, 0.30, 0.30, MAT_GLAZED}
	patina   := Vec4{0.115, 0.145, 0.135, MAT_GLAZED}
	lichen   := Vec4{0.135, 0.205, 0.085, MAT_WOOD}
	dew      := Vec4{0.235, 0.335, 0.265, MAT_GLAZED}
	slick    := Vec4{0.183, 0.291, 0.217, MAT_GLAZED}
	Z_ax     := Vec3{0, 0, 1}

	r_outer: f32 = 1.80
	r_inner: f32 = 1.42
	half_w:  f32 = 0.38
	spokes  :: 12
	paddles :: 16

	// 2A. Heavy chamfered 96-seg wet-timber axle shaft, hub barrel, iron shrink-bands & hex bolts
	add_cylinder_between(&m, {0, 0, -0.726}, {0, 0, 0.726}, 0.160, 0.160, 96, wet_dark, false)
	for s in ([2]f32{-1.0, 1.0}) {
		add_cylinder_between(&m, {0, 0, s * 0.726}, {0, 0, s * 0.740}, 0.160, 0.146, 96, worn, false)
		c_end := Vec3{0, 0, s * 0.740}
		for ci in 0 ..< 96 {
			a0 := math.TAU * f32(ci) / 96.0
			a1 := math.TAU * f32((ci + 1) % 96) / 96.0
			emit_tri_oriented(&m, c_end, c_end + {math.cos(a0) * 0.146, math.sin(a0) * 0.146, 0}, c_end + {math.cos(a1) * 0.146, math.sin(a1) * 0.146, 0}, {0, 0, s}, worn)
		}
		add_cylinder_between(&m, {0, 0, s * 0.740}, {0, 0, s * 0.780}, 0.095, 0.089, 36, iron, true)
	}
	add_beveled_ring_z(&m, 0.155, 0.315, 0.0, 0.335, 0.024, 36, cedar, moss_tin, true)

	for sz in ([2]f32{-half_w, half_w}) {
		s: f32 = (sz > 0) ? 1.0 : -1.0
		// Outer hub cheek + iron shrink-hoops + Pass-4 96-seg iron-banded oak hub rings & face fillets!
		// (PRESERVING rear bearing clearance via `if s > 0`!)
		add_beveled_ring_z(&m, 0.154, 0.292, sz, 0.052, 0.012, 36, worn, moss_tin, true)
		add_beveled_ring_z(&m, 0.308, 0.334, s * 0.255, 0.036, 0.006, 36, iron, moss_tin, false)
		add_beveled_ring_z(&m, 0.156, 0.282, s * 0.432, 0.016, 0.004, 36, iron, moss_tin, false)
		add_beveled_ring_z(&m, 0.286, 0.309, s * 0.372, 0.029, 0.005, 96, oak, moss_tin, true)
		add_beveled_ring_z(&m, 0.301, 0.315, s * 0.381, 0.009, 0.002, 96, patina, moss_tin, false)
		add_beveled_ring_z(&m, 0.264, 0.277, s * 0.449, 0.003, 0.001, 96, iron_hi, moss_tin, false)
		// Pass-5 Singularity: Bolted iron-flanged oak hub collar & twin concentric raised iron_hi fillets!
		add_beveled_ring_z(&m, 0.193, 0.260, s * 0.448, 0.003, 0.001, 128, patina, moss_tin, false)
		add_beveled_ring_z(&m, 0.197, 0.202, s * 0.451, 0.0015, 0.0005, 128, iron_hi, moss_tin, false)
		add_beveled_ring_z(&m, 0.253, 0.258, s * 0.451, 0.0015, 0.0005, 128, iron_hi, moss_tin, false)
		if s > 0 {
			add_beveled_ring_z(&m, 0.155, 0.192, s * 0.666, 0.044, 0.007, 28, iron, moss_tin, false)
			// Front axle iron clamping straps, hex bolts & recessed keyways (s > 0 ONLY - preserves rear clearance!)
			for ai in 0 ..< 4 {
				a := math.TAU * f32(ai) / 4.0
				H := Vec3{math.cos(a), math.sin(a), 0}
				J := vec3_cross(Z_ax, H)
				add_beveled_beam(&m, H * 0.123 + Z_ax * 0.712, H * 0.187 + Z_ax * 0.712, J, 0.042, 0.012, 0.003, iron)
				for rb in ([2]f32{0.165, 0.179}) {
					bc := H * rb + Z_ax * 0.717
					b_prof := [3][2]f32{{0.0, 0.0055}, {0.004, 0.0055}, {0.006, 0.0042}}
					for q in 0 ..< 6 {
						qn := (q + 1) % 6
						a0 := math.TAU * f32(q) / 6.0
						a1 := math.TAU * f32(qn) / 6.0
						am := (a0 + a1) * 0.5
						r0 := H * math.cos(a0) + J * math.sin(a0)
						r1 := H * math.cos(a1) + J * math.sin(a1)
						rm := H * math.cos(am) + J * math.sin(am)
						for bi in 0 ..< 2 {
							p00 := bc + Z_ax * b_prof[bi][0] + r0 * b_prof[bi][1]
							p10 := bc + Z_ax * b_prof[bi][0] + r1 * b_prof[bi][1]
							p11 := bc + Z_ax * b_prof[bi + 1][0] + r1 * b_prof[bi + 1][1]
							p01 := bc + Z_ax * b_prof[bi + 1][0] + r0 * b_prof[bi + 1][1]
							emit_quad_oriented(&m, p00, p10, p11, p01, rm, (bi == 0) ? iron : iron_hi)
						}
						emit_tri_oriented(&m, bc + Z_ax * 0.006, bc + Z_ax * 0.006 + r0 * 0.0042, bc + Z_ax * 0.006 + r1 * 0.0042, Z_ax, iron_hi)
					}
				}
				if ai == 0 || ai == 2 {
					K := H * 0.153 + Z_ax * 0.718
					kloop := [4][3]f32{{0.009, 0.014, 0.0002}, {0.0075, 0.0125, 0.0025}, {0.005, 0.010, 0.0025}, {0.004, 0.009, 0.0005}}
					kcols := [3]Vec4{iron_hi, iron, patina}
					sgns  := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
					for li in 0 ..< 3 {
						for ci in 0 ..< 4 {
							cn := (ci + 1) % 4
							q00 := K + H * (sgns[ci][0] * kloop[li][0]) + J * (sgns[ci][1] * kloop[li][1]) + Z_ax * kloop[li][2]
							q10 := K + H * (sgns[cn][0] * kloop[li][0]) + J * (sgns[cn][1] * kloop[li][1]) + Z_ax * kloop[li][2]
							q11 := K + H * (sgns[cn][0] * kloop[li + 1][0]) + J * (sgns[cn][1] * kloop[li + 1][1]) + Z_ax * kloop[li + 1][2]
							q01 := K + H * (sgns[ci][0] * kloop[li + 1][0]) + J * (sgns[ci][1] * kloop[li + 1][1]) + Z_ax * kloop[li + 1][2]
							mid_dir := H * ((sgns[ci][0] + sgns[cn][0]) * 0.5) + J * ((sgns[ci][1] + sgns[cn][1]) * 0.5)
							ref := (li == 1) ? Z_ax : ((li == 2) ? -mid_dir : mid_dir)
							emit_quad_oriented(&m, q00, q10, q11, q01, ref, kcols[li])
						}
					}
					f0 := K + H * (-0.004) + J * (-0.009) + Z_ax * 0.0005
					f1 := K + H * ( 0.004) + J * (-0.009) + Z_ax * 0.0005
					f2 := K + H * ( 0.004) + J * ( 0.009) + Z_ax * 0.0005
					f3 := K + H * (-0.004) + J * ( 0.009) + Z_ax * 0.0005
					emit_quad_oriented(&m, f0, f1, f2, f3, Z_ax, patina)
				}
			}
		}
		// 12 seated iron washers + forged square chamfered hub bolt heads per face!
		for bi in 0 ..< 12 {
			ba := math.TAU * f32(bi) / 12.0 + math.PI / 12.0
			H_b := Vec3{math.cos(ba), math.sin(ba), 0}
			J_b := vec3_cross(Z_ax, H_b)
			bx, by := H_b.x * 0.236, H_b.y * 0.236
			add_cylinder_between(&m, {bx, by, s * 0.448}, {bx, by, s * 0.451}, 0.025, 0.024, 12, iron, false)
			hd_loops := [3][2]f32{{0.451, 0.014}, {0.456, 0.014}, {0.460, 0.011}}
			sg := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
			h_r: [3][4]Vec3
			for li in 0 ..< 3 {
				zz, ww := hd_loops[li][0], hd_loops[li][1]
				for ci in 0 ..< 4 {
					h_r[li][ci] = Vec3{bx, by, s * zz} + H_b * (sg[ci][0] * ww) + J_b * (sg[ci][1] * ww)
				}
			}
			for ci in 0 ..< 4 {
				cn := (ci + 1) % 4
				side_ref := H_b * ((sg[ci][0] + sg[cn][0]) * 0.5) + J_b * ((sg[ci][1] + sg[cn][1]) * 0.5)
				emit_quad_oriented(&m, h_r[0][ci], h_r[0][cn], h_r[1][cn], h_r[1][ci], side_ref, iron)
				emit_quad_oriented(&m, h_r[1][ci], h_r[1][cn], h_r[2][cn], h_r[2][ci], norm_safe(side_ref + Z_ax * (s * 0.65)), iron_hi)
			}
			emit_quad_oriented(&m, h_r[2][0], h_r[2][1], h_r[2][2], h_r[2][3], Z_ax * s, patina)
		}

		// 2B. Twin beveled 128-sector concentric inner & outer wooden felloe rims + forged iron tire band + rivets!
		add_beveled_ring_z(&m, 1.335, 1.445, sz, 0.060, 0.011, 128, cedar, moss_tin, true)
		add_beveled_ring_z(&m, 1.445, 1.502, sz, 0.054, 0.008, 128, worn, moss_tin, true)
		add_beveled_ring_z(&m, 1.502, 1.522, sz, 0.040, 0.005, 128, iron, moss_tin, false)
		for ri in 0 ..< 24 {
			ra := math.TAU * f32(ri) / 24.0
			rx, ry := math.cos(ra) * 1.430, math.sin(ra) * 1.430
			add_cylinder_between(&m, {rx, ry, sz + s * 0.060}, {rx, ry, sz + s * 0.063}, 0.017, 0.016, 8, iron, false)
			add_cylinder_between(&m, {rx, ry, sz + s * 0.063}, {rx, ry, sz + s * 0.074}, 0.013, 0.011, 6, iron_hi, true)
		}

		// 2C. 12 Double-Laminated Chamfered Spokes with Flared Shoulders, Dual Sunmao Wedge Pegs & Forged Gussets!
		for si in 0 ..< spokes {
			sa := math.TAU * f32(si) / f32(spokes)
			rad := Vec3{math.cos(sa), math.sin(sa), 0}
			tan := Vec3{-rad.y, rad.x, 0}
			for q_lam in ([2]f32{-1.0, 1.0}) {
				O_lam := Z_ax * sz + tan * (q_lam * 0.027)
				add_beveled_beam(&m, O_lam + rad * 0.265, O_lam + rad * 1.395, tan, 0.053, 0.088, 0.005, (q_lam < 0) ? oak : worn)
			}
			add_beveled_beam(&m, rad * 1.265 + Vec3{0, 0, sz}, rad * 1.365 + Vec3{0, 0, sz}, tan, 0.148, 0.106, 0.008, cedar)
			g := Vec3{0, 0, sz + s * 0.066}
			add_beveled_beam(&m, rad * 1.320 + g, rad * 1.418 + g, tan, 0.098, 0.014, 0.004, iron)
			for rv_r in ([2]f32{1.344, 1.396}) {
				for rv_t in ([2]f32{-0.028, 0.028}) {
					rp := rad * rv_r + tan * rv_t
					add_cylinder_between(&m, rp + Vec3{0, 0, sz + s * 0.072}, rp + Vec3{0, 0, sz + s * 0.081}, 0.010, 0.0085, 6, iron_hi, true)
				}
			}
			// Pass-5 Singularity: Dual Protruding Hardwood Mortise Wedge Pegs (sunmao) at Root (0.367) & Outer Shoulder (1.203)!
			peg_cfgs := [2][2]f32{{0.367, 1.00}, {1.203, 0.82}}
			for pcfg in peg_cfgs {
				r_peg, k_sc := pcfg[0], pcfg[1]
				C_p := rad * r_peg + Z_ax * (s * 0.421)
				peg_loops := [4][3]f32{
					{-0.012, 0.033 * k_sc, 0.023 * k_sc},
					{ 0.011, 0.033 * k_sc, 0.023 * k_sc},
					{ 0.026, 0.029 * k_sc, 0.019 * k_sc},
					{ 0.030, 0.025 * k_sc, 0.015 * k_sc},
				}
				peg_cols := [3]Vec4{oak, worn, wet_dark}
				psgns := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
				p_ring: [4][4]Vec3
				for li in 0 ..< 4 {
					d_out, hr, ht := peg_loops[li][0], peg_loops[li][1], peg_loops[li][2]
					for ci in 0 ..< 4 {
						p_ring[li][ci] = C_p + Z_ax * (s * d_out) + rad * (psgns[ci][0] * hr) + tan * (psgns[ci][1] * ht)
					}
				}
				for li in 0 ..< 3 {
					for ci in 0 ..< 4 {
						cn := (ci + 1) % 4
						mid_r := rad * ((psgns[ci][0] + psgns[cn][0]) * 0.5) + tan * ((psgns[ci][1] + psgns[cn][1]) * 0.5)
						emit_quad_oriented(&m, p_ring[li][ci], p_ring[li][cn], p_ring[li + 1][cn], p_ring[li + 1][ci], mid_r, peg_cols[li])
					}
				}
				emit_quad_oriented(&m, p_ring[3][0], p_ring[3][1], p_ring[3][2], p_ring[3][3], Z_ax * s, worn)
				// Dark wedge-split kerf stripe across peg crown face
				w_c := C_p + Z_ax * (s * (r_peg > 1.0 ? f32(0.03025) : f32(0.0305)))
				kh_r := (r_peg > 1.0) ? f32(0.019) : f32(0.024)
				kh_t := (r_peg > 1.0) ? f32(0.0012) : f32(0.0015)
				emit_quad_oriented(
					&m,
					w_c - rad * kh_r - tan * kh_t,
					w_c + rad * kh_r - tan * kh_t,
					w_c + rad * kh_r + tan * kh_t,
					w_c - rad * kh_r + tan * kh_t,
					Z_ax * s, wet_dark,
				)
			}

			// Three asymmetric drooping wet hanging moss fringes per spoke
			D := (tan.y > 0) ? -tan : tan
			for j in 0 ..< 3 {
				k_m := f32((si * 7 + j * 5) % 11) / 10.0
				C_m := rad * (0.535 + 0.205 * f32(j) + 0.038 * k_m) + Z_ax * (sz + s * 0.024) + D * 0.050
				L_m := 0.030 + 0.029 * k_m
				E_m := norm_safe(D - Vec3{0, 0.42, 0})
				U_m := norm_safe(vec3_cross(E_m, Z_ax))
				m_prof := [4][2]f32{{0.0, 0.013}, {0.42, 0.010}, {0.82, 0.0045}, {1.0, 0.0025}}
				m_cols := [3]Vec4{moss_tin, lichen, dew}
				for bi in 0 ..< 3 {
					t0, r0 := m_prof[bi][0], m_prof[bi][1]
					t1, r1 := m_prof[bi + 1][0], m_prof[bi + 1][1]
					for q in 0 ..< 5 {
						qn := (q + 1) % 5
						a0 := math.TAU * f32(q) / 5.0
						a1 := math.TAU * f32(qn) / 5.0
						am := (a0 + a1) * 0.5
						d0 := U_m * math.cos(a0) + Z_ax * math.sin(a0)
						d1 := U_m * math.cos(a1) + Z_ax * math.sin(a1)
						dm := U_m * math.cos(am) + Z_ax * math.sin(am)
						emit_quad_oriented(&m, C_m + E_m * (L_m * t0) + d0 * r0, C_m + E_m * (L_m * t0) + d1 * r0, C_m + E_m * (L_m * t1) + d1 * r1, C_m + E_m * (L_m * t1) + d0 * r1, dm, m_cols[bi])
					}
				}
				tip_m := C_m + E_m * (L_m + 0.003)
				for q in 0 ..< 5 {
					qn := (q + 1) % 5
					a0 := math.TAU * f32(q) / 5.0
					a1 := math.TAU * f32(qn) / 5.0
					p0 := C_m + E_m * L_m + (U_m * math.cos(a0) + Z_ax * math.sin(a0)) * 0.0025
					p1 := C_m + E_m * L_m + (U_m * math.cos(a1) + Z_ax * math.sin(a1)) * 0.0025
					emit_tri_oriented(&m, tip_m, p0, p1, E_m, dew)
				}
			}
		}
	}

	// 2D. 12 Mortised Diagonal Cross-Braces spanning twin wheel faces + 6 Forged Iron Tie-Bolts
	for si in 0 ..< spokes {
		sa := math.TAU * f32(si) / f32(spokes)
		sa_next := math.TAU * f32((si + 1) % spokes) / f32(spokes)
		r0 := Vec3{math.cos(sa), math.sin(sa), 0}
		r1 := Vec3{math.cos(sa_next), math.sin(sa_next), 0}
		add_beveled_beam(&m, r0 * 1.29 + Vec3{0, 0, -half_w}, r0 * 1.29 + Vec3{0, 0, half_w}, r0, 0.072, 0.082, 0.006, wet_dark)
		if si % 2 == 0 {
			add_beveled_beam(&m, r0 * 0.92 + Vec3{0, 0, -half_w + 0.04}, r1 * 1.24 + Vec3{0, 0, half_w - 0.04}, {0, 0, 1}, 0.056, 0.052, 0.005, cedar)
			add_cylinder_between(&m, r0 * 1.02 + Vec3{0, 0, -half_w - 0.06}, r0 * 1.02 + Vec3{0, 0, half_w + 0.06}, 0.022, 0.022, 10, iron)
			for s in ([2]f32{-1.0, 1.0}) {
				add_cylinder_between(&m, r0 * 1.02 + Vec3{0, 0, s * (half_w + 0.044)}, r0 * 1.02 + Vec3{0, 0, s * (half_w + 0.050)}, 0.046, 0.044, 12, iron)
				add_cylinder_between(&m, r0 * 1.02 + Vec3{0, 0, s * (half_w + 0.050)}, r0 * 1.02 + Vec3{0, 0, s * (half_w + 0.076)}, 0.038, 0.036, 6, iron_hi)
			}
		} else {
			add_beveled_beam(&m, r0 * 0.92 + Vec3{0, 0, half_w - 0.04}, r1 * 1.24 + Vec3{0, 0, -half_w + 0.04}, {0, 0, 1}, 0.056, 0.052, 0.005, cedar)
		}
	}

	// 2E. 16 Angled Multi-Plank Wooden Scoop Buckets w/ Wet-Wood Darkening, Side Shrouds & 192 Mossy Dripping Clusters!
	for pi in 0 ..< paddles {
		pa := math.TAU * f32(pi) / f32(paddles)
		R := Vec3{math.cos(pa), math.sin(pa), 0}
		T := Vec3{-R.y, R.x, 0}
		A := R * math.cos(f32(0.16)) + T * math.sin(f32(0.16))
		B := -R * math.sin(f32(0.16)) + T * math.cos(f32(0.16))
		origin := R * ((r_inner + r_outer) * 0.50)

		k_moss := 0.5 + 0.5 * math.sin(f32(pi) * 2.17)
		base_c := (pi % 3 == 0) ? worn : ((pi % 3 == 1) ? cedar : wet_dark)
		scoop_c := tint_rgb(base_c, moss_tin, 0.34 * k_moss)
		lip_c   := tint_rgb(wet_dark, moss_tin, 0.25 * (1.0 - k_moss))

		// Pass-5 Singularity: 4 Individually Planked Wet Oak Paddle Boards + 3 Wet Seams!
		for pj in 0 ..< 4 {
			x_off := -0.1335 + f32(pj) * 0.089
			pc := origin + A * x_off
			grain := tint_rgb(oak, wet_dark, 0.32 + 0.12 * f32((pj + pi) % 4))
			grain = tint_rgb(grain, moss_tin, 0.22 * k_moss)
			add_beveled_beam(&m, pc - Vec3{0, 0, 0.320}, pc + Vec3{0, 0, 0.320}, A, 0.088, 0.058, 0.0035, grain)
			for s in ([2]f32{-1.0, 1.0}) {
				add_beveled_beam(&m, pc + Vec3{0, 0, s * 0.320}, pc + Vec3{0, 0, s * 0.346}, A, 0.088, 0.058, 0.0035, tint_rgb(grain, moss_tin, 0.48 * k_moss))
			}
			for d_face in ([2]f32{-1.0, 1.0}) {
				N_f := B * d_face
				for e_end in ([2]f32{-1.0, 1.0}) {
					C_n := origin + A * x_off + B * (d_face * 0.0285) + Z_ax * (e_end * 0.286)
					n_prof := [3][2]f32{{0.0, 0.010}, {0.0025, 0.0105}, {0.005, 0.0075}}
					for q in 0 ..< 8 {
						qn := (q + 1) % 8
						a0 := math.TAU * f32(q) / 8.0
						a1 := math.TAU * f32(qn) / 8.0
						am := (a0 + a1) * 0.5
						r0 := A * math.cos(a0) + Z_ax * math.sin(a0)
						r1 := A * math.cos(a1) + Z_ax * math.sin(a1)
						rm := A * math.cos(am) + Z_ax * math.sin(am)
						for bi in 0 ..< 2 {
							p00 := C_n + N_f * n_prof[bi][0] + r0 * n_prof[bi][1]
							p10 := C_n + N_f * n_prof[bi][0] + r1 * n_prof[bi][1]
							p11 := C_n + N_f * n_prof[bi + 1][0] + r1 * n_prof[bi + 1][1]
							p01 := C_n + N_f * n_prof[bi + 1][0] + r0 * n_prof[bi + 1][1]
							emit_quad_oriented(&m, p00, p10, p11, p01, rm, (bi == 0) ? patina : iron_hi)
						}
						emit_tri_oriented(&m, C_n + N_f * 0.0052, C_n + N_f * 0.005 + r0 * 0.0075, C_n + N_f * 0.005 + r1 * 0.0075, N_f, iron)
					}
				}
			}
		}
		{
			seam_sh := tint_rgb(scoop_c, wet_dark, 0.55)
			for seam_x in ([3]f32{-0.089, 0.0, 0.089}) {
				for d_face in ([2]f32{-1.0, 1.0}) {
					y_in  := d_face * 0.0275
					y_out := d_face * 0.0292
					emit_quad_oriented(
						&m,
						origin + A * (seam_x - 0.0025) + B * y_in - Z_ax * 0.319,
						origin + A * (seam_x + 0.0025) + B * y_in - Z_ax * 0.319,
						origin + A * (seam_x + 0.0025) + B * y_in + Z_ax * 0.319,
						origin + A * (seam_x - 0.0025) + B * y_in + Z_ax * 0.319,
						B * d_face, wet_dark,
					)
					for sx_j in ([2]f32{-1.0, 1.0}) {
						emit_quad_oriented(
							&m,
							origin + A * (seam_x + sx_j * 0.0025) + B * y_in  - Z_ax * 0.319,
							origin + A * (seam_x + sx_j * 0.0050) + B * y_out - Z_ax * 0.319,
							origin + A * (seam_x + sx_j * 0.0050) + B * y_out + Z_ax * 0.319,
							origin + A * (seam_x + sx_j * 0.0025) + B * y_in  + Z_ax * 0.319,
							B * d_face - A * (sx_j * 0.68), seam_sh,
						)
					}
				}
			}
		}
		lip_c_pt := origin + A * (-0.155) + B * (-0.068)
		add_beveled_beam(&m, lip_c_pt + Vec3{0, 0, -half_w - 0.018}, lip_c_pt + Vec3{0, 0, half_w + 0.018}, B, 0.118, 0.046, 0.004, lip_c)

		poly := [4][2]f32{{-0.175, -0.125}, {0.182, -0.032}, {0.182, 0.026}, {-0.175, 0.026}}
		for s in ([2]f32{-1.0, 1.0}) {
			z_in  := s * (half_w - 0.034)
			z_out := s * (half_w - 0.006)
			q_in, q_out: [4]Vec3
			for k in 0 ..< 4 {
				xy := origin + A * poly[k][0] + B * poly[k][1]
				q_in[k]  = xy + Vec3{0, 0, z_in}
				q_out[k] = xy + Vec3{0, 0, z_out}
			}
			sh_col := tint_rgb(scale_rgb(scoop_c, 0.88), moss_tin, 0.22 * k_moss)
			emit_quad_oriented(&m, q_out[0], q_out[1], q_out[2], q_out[3], {0, 0, s}, sh_col)
			emit_quad_oriented(&m, q_in[0], q_in[3], q_in[2], q_in[1], {0, 0, -s}, scale_rgb(sh_col, 0.82))
			for k in 0 ..< 4 {
				kn := (k + 1) % 4
				edge_v := q_out[kn] - q_out[k]
				en := vec3_cross(edge_v, Vec3{0, 0, 1})
				emit_quad_oriented(&m, q_in[k], q_out[k], q_out[kn], q_in[kn], en, scale_rgb(sh_col, 0.90))
			}
			// Forged iron corner L-straps & 3 domed iron rivets binding every paddle trough shroud!
			sp0 := origin + A * (-0.169) + B * (-0.119) + Z_ax * (s * 0.376)
			sp1 := origin + A * ( 0.176) + B * (-0.029) + Z_ax * (s * 0.376)
			sp2 := origin + A * (-0.169) + B * ( 0.022) + Z_ax * (s * 0.376)
			add_beveled_beam(&m, sp0, sp1, Z_ax, 0.008, 0.014, 0.002, iron)
			add_beveled_beam(&m, sp0, sp2, Z_ax, 0.008, 0.014, 0.002, patina)
			for tr in ([3]f32{0.12, 0.50, 0.88}) {
				rv_c := sp0 * (1.0 - tr) + sp1 * tr
				add_cylinder_between(&m, rv_c + Z_ax * (s * 0.003), rv_c + Z_ax * (s * 0.009), 0.008, 0.006, 12, iron_hi, true)
			}
		}

		// Pass-5 Singularity: 192 Wet Moss Clusters + 192 Trailing Emerald Moss Strands + 576 Water-Bead Chains!
		{
			D_m := -B
			MS :: 8
			MI :: 6
			mpos: [(MI + 1) * MS]Vec3
			mref: [(MI + 1) * MS]Vec3
			mcol: [(MI + 1) * MS]Vec4
			moss_em := Vec4{0.105, 0.265, 0.128, MAT_WOOD}
			water_hi := Vec4{0.39, 0.51, 0.45, MAT_GLAZED}
			bead_cols := [3]Vec4{dew, slick, water_hi}
			bead_off  := [3]f32{0.003, 0.010, 0.0155}
			bead_rad  := [3]f32{0.0044, 0.0034, 0.0025}

			CS_N :: 12
			CS_S :: 10
			tpos: [(CS_N + 1) * CS_S]Vec3
			tref: [(CS_N + 1) * CS_S]Vec3
			tcol: [(CS_N + 1) * CS_S]Vec4
			c_trail: [CS_N + 1]Vec3

			for j in 0 ..< 12 {
				k_j := f32(j)
				z_m := -0.264 + 0.048 * k_j
				h_m := 0.5 + 0.5 * math.sin(2.17 * f32(pi) + 3.71 * k_j)
				C_m := origin + A * (0.119 + 0.032 * h_m) - B * 0.027 + Z_ax * z_m
				L_m := 0.019 + 0.036 * h_m
				for i in 0 ..= MI {
					u := f32(i) / f32(MI)
					ctr := C_m + D_m * (L_m * u) - A * (0.008 * u * u)
					r_b := (0.010 + 0.004 * h_m) * (1.0 - 0.78 * u)
					mc := tint_rgb(moss_dp, lichen, u)
					for s in 0 ..< MS {
						a := math.TAU * f32(s) / f32(MS)
						mod := 1.0 + 0.09 * math.sin(3.0 * a + 5.0 * u)
						ca, sa_m := math.cos(a), math.sin(a)
						off := A * (r_b * mod * ca) + Z_ax * (r_b * 0.79 * mod * sa_m)
						idx := i * MS + s
						mpos[idx] = ctr + off
						mref[idx] = norm_safe(off, A)
						mcol[idx] = mc
					}
				}
				z3_add_wrapped_grid(&m, MS, MI, mpos[:], mref[:], mcol[:], true, false)
				tip_c := C_m + D_m * (L_m + 0.0018) - A * 0.008
				for s in 0 ..< MS {
					sn := (s + 1) % MS
					emit_tri_oriented(&m, tip_c, mpos[MI * MS + s], mpos[MI * MS + sn], D_m, lichen)
				}
				bead_c := C_m + D_m * (L_m + 0.003) - A * 0.008
				add_ellipsoid_clean(&m, bead_c, {0.004, 0.006, 0.004}, 0, 4, 8, (j % 2 == 0) ? dew : slick)

				// Trailing companion emerald moss strand (13 x 10 indexed tube) + 3-bead dripping water chain!
				for i in 0 ..= CS_N {
					t := f32(i) / f32(CS_N)
					c_trail[i] = C_m - A * (0.013 + 0.012 * t * t) - B * ((0.025 + 0.038 * h_m) * t) + Z_ax * (0.005 * math.sin(math.PI * t))
				}
				for i in 0 ..= CS_N {
					t := f32(i) / f32(CS_N)
					i0, i1 := max(i - 1, 0), min(i + 1, CS_N)
					E_tr := norm_safe((c_trail[i1] - c_trail[i0]) * 1000.0, D_m)
					U_tr := norm_safe(vec3_cross(Z_ax, E_tr), A)
					V_tr := vec3_cross(E_tr, U_tr)
					r_tr := 0.0065 * (1.0 - 0.82 * t)
					tc_tr := tint_rgb(moss_em, lichen, t)
					for k in 0 ..< CS_S {
						a := math.TAU * f32(k) / f32(CS_S)
						W_tr := U_tr * math.cos(a) + V_tr * math.sin(a)
						idx := i * CS_S + k
						tpos[idx] = c_trail[i] + W_tr * r_tr
						tref[idx] = W_tr
						tcol[idx] = tc_tr
					}
				}
				z3_add_wrapped_grid(&m, CS_S, CS_N, tpos[:], tref[:], tcol[:], true, false)

				// 3 Glistening dripping teardrop water-bead ellipsoids (12 lon x 8 lat, single-pole fans = 86V/168T each!)
				for b_i in 0 ..< 3 {
					bc := c_trail[CS_N] - B * bead_off[b_i]
					d_r := bead_rad[b_i]
					ax_a, ax_b, ax_z := d_r, 1.22 * d_r, 0.90 * d_r
					bcol := bead_cols[(j + b_i) % 3]
					south_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{bc + B * ax_b, B, bcol, {0.5, 0.0}})
					north_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{bc - B * ax_b, -B, scale_rgb(bcol, 1.12), {0.5, 1.0}})
					ring_s := u32(len(m.verts))
					for r_i in 1 ..< 8 {
						phi := -math.PI * 0.5 + math.PI * f32(r_i) / 8.0
						sy, cy_p := math.sin(phi), math.cos(phi)
						for s_i in 0 ..< 12 {
							th := math.TAU * f32(s_i) / 12.0
							ux, uz := math.cos(th) * cy_p, math.sin(th) * cy_p
							pos := bc + A * (ax_a * ux) - B * (ax_b * sy) + Z_ax * (ax_z * uz)
							nrm := norm_safe(A * (ux / ax_a) - B * (sy / ax_b) + Z_ax * (uz / ax_z), -B)
							append(&m.verts, Vertex3D{pos, nrm, bcol, {f32(s_i) / 12.0, f32(r_i) / 8.0}})
						}
					}
					for s_i in 0 ..< 12 {
						sn := (s_i + 1) % 12
						z3_append_tri_idx(&m, south_i, ring_s + u32(s_i), ring_s + u32(sn))
					}
					for r_i in 0 ..< 6 {
						r0 := ring_s + u32(r_i * 12)
						r1 := r0 + 12
						for s_i in 0 ..< 12 {
							sn := (s_i + 1) % 12
							z3_append_tri_idx(&m, r0 + u32(s_i), r1 + u32(s_i), r1 + u32(sn))
							z3_append_tri_idx(&m, r0 + u32(s_i), r1 + u32(sn), r0 + u32(sn))
						}
					}
					last_r := ring_s + u32(6 * 12)
					for s_i in 0 ..< 12 {
						sn := (s_i + 1) % 12
						z3_append_tri_idx(&m, north_i, last_r + u32(sn), last_r + u32(s_i))
					}
				}
			}
			// 6 Glazed wet-film rim droplets along outer trailing bucket lip
			for dr_i in 0 ..< 6 {
				z_d := -0.250 + 0.100 * f32(dr_i)
				dc := origin + A * 0.178 - B * 0.025 + Z_ax * z_d
				add_ellipsoid_clean(&m, dc, {0.0055, 0.0075, 0.0055}, 0, 4, 8, slick)
			}
		}
	}

	return m
}


// =========================================================================
// 3. HERO 1ST-PERSON COUNTERTOP & SHARED TEAWARE / HEIRLOOM BUILDERS
// =========================================================================

// Museum-grade beveled oiled walnut planked countertop with inlaid marquetry butterfly dovetail keys (hudie sun),
// dual-harmonic hand-planed chamfered seams, recessed ebony wood-grain veins, dovetail end-cleats, dowel pegs,
// hammered brass corner guards & 24x6 domed rivets.
// Preserves exact `top_y` plane (`cy = 0.90 / 1.02 / 1.12`) and underside (`top_y - 0.088`) with zero raised top clutter!
@(private)
add_planked_counter_top :: proc(m: ^Mesh_Data, width, depth, top_y: f32, wood, dark_w: Vec4) {
	n := max(int(depth / 0.115 + 0.5), 4)
	d := depth / f32(n)
	hx := width * 0.5
	hz := depth * 0.5
	br    := Vec4{0.72, 0.505, 0.205, MAT_GLAZED}
	hi    := Vec4{0.91, 0.705, 0.315, MAT_GLAZED}
	peg   := Vec4{0.245, 0.119, 0.052, MAT_WOOD}
	key_c := Vec4{0.238, 0.065, 0.033, MAT_WOOD}
	ebony := Vec4{0.092, 0.042, 0.019, MAT_WOOD}
	elm   := Vec4{0.535, 0.308, 0.142, MAT_WOOD}

	// Beveled dark walnut underside substrate (underside exact top_y - 0.088)
	add_beveled_box(m, {0, top_y - 0.062, 0}, {width, 0.052, depth}, 0, 0.003, dark_w)

	bv :: f32(0.0032)
	X_in := hx - bv
	key_z   := [4]f32{0.0000, 0.0043, 0.0280, 0.0320}
	key_w   := [4]f32{0.0065, 0.0078, 0.0165, 0.0170}
	ch_off  := [5]f32{0.0011, 0.00155, 0.00235, 0.00335, 0.0043}
	ch_drop := [5]f32{0.0032, 0.00205, 0.00105, 0.00032, 0.0000}
	ch_mul  := [4]f32{0.735, 0.895, 1.018, 1.052}

	seam_key_xc :: proc(hx: f32, j: int, s: f32) -> f32 {
		return s * hx * (0.54 + 0.045 * f32(j % 3))
	}
	pour_wear_tint :: proc(col: Vec4, x, z: f32) -> (Vec4, f32) {
		dx := (x - 0.192) / 0.138
		dz := (z + 0.055) / 0.081
		w := max(f32(0.0), 1.0 - (dx * dx + dz * dz))
		w *= w
		w *= 0.94 + 0.06 * math.cos(94.0 * x + 31.0 * z)
		if w <= 1e-6 { return col, 0.0 }
		return {
			clamp(col.x * (1.0 + 0.108 * w), f32(0.0), f32(1.0)),
			clamp(col.y * (1.0 + 0.074 * w), f32(0.0), f32(1.0)),
			clamp(col.z * (1.0 + 0.033 * w), f32(0.0), f32(1.0)),
			col.w,
		}, w
	}

	for i in 0 ..< n {
		pz := -hz + (f32(i) + 0.5) * d
		v := (hash_u32(u32(i * 73 + 19)) - 0.5) * 0.044
		c := Vec4{
			clamp(wood.x + v, f32(0.05), f32(1.0)),
			clamp(wood.y + v * 0.72, f32(0.04), f32(1.0)),
			clamp(wood.z + v * 0.41, f32(0.03), f32(1.0)),
			MAT_WOOD,
		}
		// Alternating warm elm & walnut plank species contrast (MAT_WOOD preserved!)
		if i % 2 == 1 {
			c = tint_rgb(c, elm, 0.105)
		} else {
			c = scale_rgb(c, 0.975)
		}
		z_lo := pz - (d - 0.0022) * 0.5
		z_hi := pz + (d - 0.0022) * 0.5
		y_bot := top_y - 0.036
		y_mid := top_y - bv
		add_beveled_box(m, {0, (y_bot + y_mid) * 0.5, pz}, {width, y_mid - y_bot, z_hi - z_lo}, 0, bv * 0.65, c)

		has_front_seam := (i > 0)
		has_rear_seam  := (i < n - 1)
		z_top_lo := z_lo + bv
		z_top_hi := z_hi - bv

		emit_top_band_cutout :: proc(
			m: ^Mesh_Data,
			x_min, x_max, za, zb, top_y: f32,
			xcL, xcR, wa, wb: f32,
			col: Vec4,
		) {
			emit_quad_oriented(m, {x_min, top_y, za}, {x_min, top_y, zb}, {xcL - wb, top_y, zb}, {xcL - wa, top_y, za}, {0, 1, 0}, col)
			emit_quad_oriented(m, {xcL + wa, top_y, za}, {xcL + wb, top_y, zb}, {xcR - wb, top_y, zb}, {xcR - wa, top_y, za}, {0, 1, 0}, col)
			emit_quad_oriented(m, {xcR + wa, top_y, za}, {xcR + wb, top_y, zb}, {x_max, top_y, zb}, {x_max, top_y, za}, {0, 1, 0}, col)
		}

		z_mid_lo := z_top_lo
		z_mid_hi := z_top_hi
		if has_front_seam {
			z0 := -hz + f32(i) * d
			xcL := seam_key_xc(hx, i, -1.0)
			xcR := seam_key_xc(hx, i,  1.0)
			emit_top_band_cutout(m, -X_in, X_in, z0 + key_z[1], z0 + key_z[2], top_y, xcL, xcR, key_w[1], key_w[2], c)
			emit_top_band_cutout(m, -X_in, X_in, z0 + key_z[2], z0 + key_z[3], top_y, xcL, xcR, key_w[2], key_w[3], c)
			z_mid_lo = z0 + key_z[3]
		}
		if has_rear_seam {
			z1 := -hz + f32(i + 1) * d
			xcL := seam_key_xc(hx, i + 1, -1.0)
			xcR := seam_key_xc(hx, i + 1,  1.0)
			emit_top_band_cutout(m, -X_in, X_in, z1 - key_z[3], z1 - key_z[2], top_y, xcL, xcR, key_w[3], key_w[2], c)
			emit_top_band_cutout(m, -X_in, X_in, z1 - key_z[2], z1 - key_z[1], top_y, xcL, xcR, key_w[2], key_w[1], c)
			z_mid_hi = z1 - key_z[3]
		}

		// Pass-5 Singularity: 96-span flowing 3-harmonic hand-planed walnut grain strips + oil-rubbed satin pour sheen!
		{
			L := z_mid_lo
			H := z_mid_hi
			span_z := H - L
			if span_z > 0.005 {
				G_NX :: 96
				strip_cols := [6]Vec4{c, scale_rgb(c, 0.79), ebony, scale_rgb(ebony, 1.31), scale_rgb(c, 1.045), c}
				y_drops    := [7]f32{0.0, 0.0, 0.00024, 0.00049, 0.00021, 0.0, 0.0}
				z_rails: [G_NX + 1][7]f32
				x_rails: [G_NX + 1]f32
				e_rails: [G_NX + 1]f32
				margin := min(f32(0.0020), span_z * 0.25)
				for q in 0 ..= G_NX {
					t := f32(q) / f32(G_NX)
					x := X_in * (2.0 * t - 1.0)
					E := (q == 0 || q == G_NX) ? f32(0.0) : math.sin(math.PI * t)
					g_raw := 0.5 * (L + H) + E * (0.00235 * math.sin(8.0 * x + f32(i)) + 0.00072 * math.sin(23.0 * x + 0.7 * f32(i)) + 0.00024 * math.sin(47.0 * x))
					g := clamp(g_raw, L + margin, H - margin)
					x_rails[q] = x
					e_rails[q] = E
					z_rails[q] = {L, g - 0.00172, g - 0.00083, g, g + 0.00083, g + 0.00172, H}
					for k in 1 ..< 6 {
						z_rails[q][k] = clamp(z_rails[q][k], L + 0.0001 * f32(k), H - 0.0001 * f32(6 - k))
					}
				}
				for st_i in 0 ..< 6 {
					is_eb := (st_i == 2 || st_i == 3)
					sc0 := strip_cols[st_i]
					gs := u32(len(m.verts))
					for q in 0 ..= G_NX {
						q0, q1 := max(q - 1, 0), min(q + 1, G_NX)
						x := x_rails[q]
						E := e_rails[q]
						za := z_rails[q][st_i]
						zb := z_rails[q][st_i + 1]
						ya := top_y - E * y_drops[st_i]
						yb := top_y - E * y_drops[st_i + 1]
						Pa := Vec3{x, ya, za}
						Pb := Vec3{x, yb, zb}
						Pprev := Vec3{x_rails[q0], top_y - e_rails[q0] * y_drops[st_i], z_rails[q0][st_i]}
						Pnext := Vec3{x_rails[q1], top_y - e_rails[q1] * y_drops[st_i], z_rails[q1][st_i]}
						n_raw := norm_safe(vec3_cross((Pb - Pa) * 1000.0, (Pnext - Pprev) * 1000.0), {0, 1, 0})
						if n_raw.y < 0 { n_raw = -n_raw }
						ca, cb := sc0, sc0
						wa, wb: f32 = 0.0, 0.0
						if !is_eb {
							ca, wa = pour_wear_tint(sc0, x, za)
							cb, wb = pour_wear_tint(sc0, x, zb)
							grain_sh := 0.965 + 0.035 * math.sin(18.0 * math.PI * (f32(q) / f32(G_NX)) + 0.6 * f32(i))
							ca = scale_rgb(ca, grain_sh)
							cb = scale_rgb(cb, grain_sh)
						}
						na := is_eb ? n_raw : norm_safe(n_raw * (1.0 - 0.24 * wa) + Vec3{0, 1, 0} * (0.24 * wa), {0, 1, 0})
						nb := is_eb ? n_raw : norm_safe(n_raw * (1.0 - 0.24 * wb) + Vec3{0, 1, 0} * (0.24 * wb), {0, 1, 0})
						append(&m.verts, Vertex3D{Pa, na, ca, {f32(q) / f32(G_NX), 0}})
						append(&m.verts, Vertex3D{Pb, nb, cb, {f32(q) / f32(G_NX), 1}})
					}
					for q in 0 ..< G_NX {
						a0 := gs + u32(q * 2); a1 := a0 + 1
						b0 := a0 + 2;          b1 := a0 + 3
						z3_append_tri_idx(m, a0, a1, b1)
						z3_append_tri_idx(m, a0, b1, b0)
					}
				}
			} else {
				emit_quad_oriented(m, {-X_in, top_y, z_mid_lo}, {-X_in, top_y, z_mid_hi}, {X_in, top_y, z_mid_hi}, {X_in, top_y, z_mid_lo}, {0, 1, 0}, c)
			}
		}

		if !has_front_seam {
			emit_quad_oriented(m, {-X_in, y_mid, z_lo}, {-X_in, top_y, z_top_lo}, {X_in, top_y, z_top_lo}, {X_in, y_mid, z_lo}, {0, 1, -1}, scale_rgb(c, 1.04))
		}
		if !has_rear_seam {
			emit_quad_oriented(m, {-X_in, top_y, z_top_hi}, {-X_in, y_mid, z_hi}, {X_in, y_mid, z_hi}, {X_in, top_y, z_top_hi}, {0, 1, 1}, scale_rgb(c, 1.04))
		}

		for s in ([2]f32{-1.0, 1.0}) {
			emit_quad_oriented(m, {s * hx, y_mid, z_top_lo}, {s * hx, y_mid, z_top_hi}, {s * X_in, top_y, z_top_hi}, {s * X_in, top_y, z_top_lo}, {s, 1, 0}, scale_rgb(c, 1.04))
			emit_tri_oriented(m, {s * X_in, top_y, z_top_lo}, {s * hx, y_mid, z_top_lo}, {s * X_in, y_mid, z_lo}, {s, 1, -1}, scale_rgb(c, 1.06))
			emit_tri_oriented(m, {s * X_in, top_y, z_top_hi}, {s * X_in, y_mid, z_hi}, {s * hx, y_mid, z_top_hi}, {s, 1,  1}, scale_rgb(c, 1.06))
			emit_tri_oriented(m, {s * hx, y_mid, z_lo}, {s * hx, y_mid, z_top_lo}, {s * X_in, y_mid, z_lo}, {s, -1, -1}, scale_rgb(c, 0.90))
			emit_tri_oriented(m, {s * hx, y_mid, z_hi}, {s * X_in, y_mid, z_hi}, {s * hx, y_mid, z_top_hi}, {s, -1,  1}, scale_rgb(c, 0.90))
		}

		// Pass-4 Zenith: Dual-harmonic hand-planed curved internal seam chamfers (spans 16, 32, 16, indexed per strip!)
		for side_i in 0 ..< 2 {
			is_front := (side_i == 0)
			if (is_front && !has_front_seam) || (!is_front && !has_rear_seam) { continue }
			j := is_front ? i : (i + 1)
			u_s: f32 = is_front ? 1.0 : -1.0
			z0 := -hz + f32(j) * d
			xcL := seam_key_xc(hx, j, -1.0)
			xcR := seam_key_xc(hx, j,  1.0)

			w_edge := key_w[1]
			segs_x := [3][2]f32{
				{-X_in, xcL - w_edge},
				{xcL + w_edge, xcR - w_edge},
				{xcR + w_edge, X_in},
			}
			spans_x := [3]int{16, 32, 16}
			ref_ch := norm_safe({0, 1, -u_s})
			for seg_idx in 0 ..< 3 {
				xa_s, xb_s := segs_x[seg_idx][0], segs_x[seg_idx][1]
				n_sp := spans_x[seg_idx]
				for k in 0 ..< 4 {
					ck := scale_rgb(c, ch_mul[k])
					cs := u32(len(m.verts))
					for sx_i in 0 ..= n_sp {
						t := f32(sx_i) / f32(n_sp)
						x := lerp_f32(xa_s, xb_s, t)
						E := (sx_i == 0 || sx_i == n_sp) ? f32(0.0) : math.sin(math.PI * t)
						mult := 1.0 + E * (0.047 * math.sin(17.0 * x + 1.73 * f32(j)) + 0.018 * math.sin(43.0 * x + 0.61 * f32(i)))
						m_a := (k == 0) ? f32(1.0) : mult
						m_b := (k == 3) ? f32(1.0) : mult
						p0 := Vec3{x, top_y - ch_drop[k] * m_a,     z0 + u_s * ch_off[k]}
						p1 := Vec3{x, top_y - ch_drop[k + 1] * m_b, z0 + u_s * ch_off[k + 1]}
						append(&m.verts, Vertex3D{p0, ref_ch, ck, {t, 0}})
						append(&m.verts, Vertex3D{p1, ref_ch, ck, {t, 1}})
					}
					for sx_i in 0 ..< n_sp {
						a0 := cs + u32(sx_i * 2); a1 := a0 + 1
						b0 := a0 + 2;             b1 := a0 + 3
						z3_append_tri_idx(m, a0, b0, b1)
						z3_append_tri_idx(m, a0, b1, a1)
					}
				}
			}
		}

		// Exposed trapezoidal dovetail end-cleats & 16-seg turned walnut dowel pegs on +/-X counter ends
		for s in ([2]f32{-1.0, 1.0}) {
			p := Vec3{s * hx, top_y - 0.018, pz}
			a := Vec3{s * 0.0042, 0, 0}
			q := [4]Vec3{
				{0, -0.009, -0.020},
				{0,  0.009, -0.014},
				{0,  0.009,  0.014},
				{0, -0.009,  0.020},
			}
			for j in 0 ..< 4 {
				u := p + q[j]
				w := p + q[(j + 1) % 4]
				mid_n := (q[j] + q[(j + 1) % 4]) * 0.5
				emit_quad_oriented(m, u, w, w + a, u + a, mid_n, scale_rgb(c, 0.79))
			}
			emit_quad_oriented(m, p + a + q[0], p + a + q[1], p + a + q[2], p + a + q[3], {s, 0, 0}, scale_rgb(c, 0.88))
			add_cylinder_between(m, p + a, p + Vec3{s * 0.0062, 0, 0}, 0.0042, 0.0036, 16, peg)
		}
	}

	// Pass-5 Singularity: 16-Strip Rosewood Marquetry-Grained Inlaid Butterfly Dovetail Keys (hudie sun)!
	{
		full_z   := [7]f32{-0.032, -0.028, -0.0043, 0.0, 0.0043, 0.028, 0.032}
		full_w   := [7]f32{ 0.017,  0.0165, 0.0078, 0.0065, 0.0078, 0.0165, 0.017}
		a_rails  := [17]f32{-1.0, -0.94, -0.84, -0.71, -0.59, -0.43, -0.29, -0.13, 0.0, 0.13, 0.29, 0.43, 0.59, 0.71, 0.84, 0.94, 1.0}
		heart    := Vec4{0.411, 0.143, 0.063, MAT_WOOD}
		for j in 1 ..< n {
			z0 := -hz + f32(j) * d
			for s in ([2]f32{-1.0, 1.0}) {
				xc := seam_key_xc(hx, j, s)
				for ri in 0 ..< 16 {
					kc: Vec4
					if ri == 2 || ri == 6 || ri == 9 || ri == 13 {
						kc = heart
					} else if ri == 0 || ri == 15 {
						kc = scale_rgb(key_c, 0.67)
					} else {
						kc = scale_rgb(key_c, 0.91 + 0.16 * hash_u32(u32(ri * 41 + j * 17)))
					}
					aa, ab := a_rails[ri], a_rails[ri + 1]
					ks := u32(len(m.verts))
					for k in 0 ..< 7 {
						zk := z0 + full_z[k]
						wk := full_w[k]
						s_rip := math.sin(1.31 * f32(k) + 0.57 * f32(j))
						ara := aa + 0.022 * (1.0 - aa * aa) * s_rip
						arb := ab + 0.022 * (1.0 - ab * ab) * s_rip
						append(&m.verts, Vertex3D{{xc + ara * wk, top_y, zk}, {0, 1, 0}, kc, {0, f32(k) / 6.0}})
						append(&m.verts, Vertex3D{{xc + arb * wk, top_y, zk}, {0, 1, 0}, kc, {1, f32(k) / 6.0}})
					}
					for k in 0 ..< 6 {
						p0 := ks + u32(k * 2); p1 := p0 + 1
						q0 := p0 + 2;          q1 := p0 + 3
						z3_append_tri_idx(m, p0, q0, q1)
						z3_append_tri_idx(m, p0, q1, p1)
					}
				}
				y_sk := top_y - 0.0048
				for k in 2 ..< 4 {
					za, zb := z0 + full_z[k], z0 + full_z[k + 1]
					wa, wb := full_w[k], full_w[k + 1]
					for sd in ([2]f32{-1.0, 1.0}) {
						emit_quad_oriented(
							m,
							{xc + sd * wa, top_y, za},
							{xc + sd * wb, top_y, zb},
							{xc + sd * wb, y_sk,  zb},
							{xc + sd * wa, y_sk,  za},
							{sd, 0, 0}, scale_rgb(key_c, 0.72),
						)
					}
					emit_quad_oriented(m, {xc - wa, y_sk, za}, {xc + wa, y_sk, za}, {xc + wb, y_sk, zb}, {xc - wb, y_sk, zb}, {0, -1, 0}, scale_rgb(key_c, 0.65))
				}
			}
		}
	}

	// Pass-5 Singularity: Chased Wave-Hammered Antique Brass Corner Guards (28x12 & 24x12) + 32x8 Domed Rivets!
	emit_hammered_face :: proc(
		m: ^Mesh_Data,
		C, U, V, N: Vec3,
		hu, hv: f32,
		nu, nv: int,
		rivet_u: [2]f32,
		br: Vec4,
	) {
		pts := make([]Vec3, (nu + 1) * (nv + 1), context.temp_allocator)
		st := nu + 1
		for k in 0 ..= nv {
			b := -hv + 2.0 * hv * f32(k) / f32(nv)
			for i in 0 ..= nu {
				a := -hu + 2.0 * hu * f32(i) / f32(nu)
				h: f32 = 0.0
				if i > 0 && i < nu && k > 0 && k < nv {
					near_fillet := abs(abs(b) - 0.012) < 0.0015
					near_rivet := false
					for ru in rivet_u {
						du := a - ru
						if du * du + b * b < 0.0052 * 0.0052 { near_rivet = true }
					}
					if !near_fillet && !near_rivet {
						h = 0.000067 * (2.0 * hash_u32(u32(97 * i + 313 * k)) - 1.0) - 0.000038 * math.cos(485.0 * a + 1.6 * math.sin(320.0 * b))
					}
				}
				pts[k * st + i] = C + U * a + V * b + N * h
			}
		}
		for k in 0 ..< nv {
			bm := -hv + 2.0 * hv * (f32(k) + 0.5) / f32(nv)
			for i in 0 ..< nu {
				am := -hu + 2.0 * hu * (f32(i) + 0.5) / f32(nu)
				p00 := pts[k * st + i]
				p10 := pts[k * st + i + 1]
				p11 := pts[(k + 1) * st + i + 1]
				p01 := pts[(k + 1) * st + i]
				chase_m := 0.965 + 0.075 * math.cos(485.0 * am + 1.6 * math.sin(320.0 * bm))
				fc := scale_rgb(br, (0.905 + 0.155 * hash_u32(u32(137 * i + 401 * k))) * chase_m)
				emit_tri_oriented(m, p00, p10, p11, N, fc)
				emit_tri_oriented(m, p00, p11, p01, N, scale_rgb(fc, 0.97))
			}
		}
	}

	emit_domed_rivet :: proc(m: ^Mesh_Data, B, U, V, N: Vec3, col: Vec4) {
		AZ :: 32
		KR :: 8
		r0 :: f32(0.0038)
		h0 :: f32(0.0025)
		start := u32(len(m.verts))
		for k in 0 ..< KR {
			theta := 0.5 * math.PI * f32(k) / f32(KR)
			ct, st_v := math.cos(theta), math.sin(theta)
			for i in 0 ..< AZ {
				phi := math.TAU * f32(i) / f32(AZ)
				R := U * math.cos(phi) + V * math.sin(phi)
				P := B + R * (r0 * ct) + N * (h0 * st_v)
				nrm := norm_safe(R * (ct / r0) + N * (st_v / h0), N)
				append(&m.verts, Vertex3D{P, nrm, col, {f32(i) / f32(AZ), f32(k) / f32(KR)}})
			}
		}
		pole_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{B + N * h0, N, scale_rgb(col, 1.06), {0.5, 1.0}})
		stride := u32(AZ)
		for k in 0 ..< KR - 1 {
			r_a := start + u32(k) * stride
			r_b := r_a + stride
			for i in 0 ..< AZ {
				inext := (i + 1) % AZ
				z3_append_tri_idx(m, r_a + u32(i), r_a + u32(inext), r_b + u32(inext))
				z3_append_tri_idx(m, r_a + u32(i), r_b + u32(inext), r_b + u32(i))
			}
		}
		top_r := start + u32(KR - 1) * stride
		for i in 0 ..< AZ {
			inext := (i + 1) % AZ
			z3_append_tri_idx(m, pole_i, top_r + u32(i), top_r + u32(inext))
		}
	}

	for s in ([2]f32{-1.0, 1.0}) {
		for t in ([2]f32{-1.0, 1.0}) {
			add_beveled_box(m, {s * (hx - 0.047), top_y - 0.060, t * (hz + 0.0014)}, {0.088, 0.034, 0.0028}, 0, 0.00065, br)
			add_beveled_box(m, {s * (hx + 0.0014), top_y - 0.060, t * (hz - 0.037)}, {0.0028, 0.034, 0.068}, 0, 0.00065, br)
			emit_hammered_face(m, {s * (hx - 0.047), top_y - 0.060, t * (hz + 0.00305)}, {1, 0, 0}, {0, 1, 0}, {0, 0, t}, 0.04335, 0.01635, 28, 12, {s * 0.031, -s * 0.025}, br)
			emit_hammered_face(m, {s * (hx + 0.00305), top_y - 0.060, t * (hz - 0.037)}, {0, 0, 1}, {0, 1, 0}, {s, 0, 0}, 0.03335, 0.01635, 24, 12, {t * 0.021, -t * 0.019}, br)
			for h in ([2]f32{-0.012, 0.012}) {
				add_beveled_box(m, {s * (hx - 0.047), top_y - 0.060 + h, t * (hz + 0.0034)}, {0.080, 0.0012, 0.0006}, 0, 0.00013, hi)
				add_beveled_box(m, {s * (hx + 0.0034), top_y - 0.060 + h, t * (hz - 0.037)}, {0.0006, 0.0012, 0.060}, 0, 0.00013, hi)
			}
			for rv in ([2]f32{0.016, 0.072}) {
				emit_domed_rivet(m, {s * (hx - rv), top_y - 0.060, t * (hz + 0.00305)}, {1, 0, 0}, {0, 1, 0}, {0, 0, t}, hi)
			}
			for rv in ([2]f32{0.016, 0.056}) {
				emit_domed_rivet(m, {s * (hx + 0.00305), top_y - 0.060, t * (hz - rv)}, {0, 0, 1}, {0, 1, 0}, {s, 0, 0}, hi)
			}
		}
	}
}

// Irregular flat-faceted hardwood charcoal chunk (crisp chiseled faces, zero square boxes!).
@(private="file")
add_charcoal_lump :: proc(m: ^Mesh_Data, center, radii: Vec3, yaw: f32, seed: u32, col: Vec4) {
	SEGS :: 7
	bot := center + rot_y({(hash_u32(seed) - 0.5) * radii.x * 0.28, -radii.y * 0.92, (hash_u32(seed + 1) - 0.5) * radii.z * 0.28}, yaw)
	top := center + rot_y({(hash_u32(seed + 2) - 0.5) * radii.x * 0.34,  radii.y * (0.86 + 0.24 * hash_u32(seed + 3)), (hash_u32(seed + 4) - 0.5) * radii.z * 0.34}, yaw)
	lo: [SEGS]Vec3
	hi: [SEGS]Vec3
	for s in 0 ..< SEGS {
		k := seed + u32(13 + s * 11)
		a0 := math.TAU * f32(s) / f32(SEGS) + (hash_u32(k) - 0.5) * 0.26
		a1 := a0 + (hash_u32(k + 1) - 0.5) * 0.24
		rl := 0.78 + hash_u32(k + 2) * 0.42
		rh := 0.66 + hash_u32(k + 3) * 0.40
		yl := -radii.y * (0.34 + 0.18 * hash_u32(k + 4))
		yh :=  radii.y * (0.30 + 0.24 * hash_u32(k + 5))
		lo[s] = center + rot_y({math.cos(a0) * radii.x * rl, yl, math.sin(a0) * radii.z * rl}, yaw)
		hi[s] = center + rot_y({math.cos(a1) * radii.x * rh, yh, math.sin(a1) * radii.z * rh}, yaw)
	}
	for s in 0 ..< SEGS {
		sn := (s + 1) % SEGS
		fsh := 0.90 + 0.20 * hash_u32(seed + u32(101 + s * 7))
		fc := scale_rgb(col, fsh)
		add_tri(m, bot, lo[s], lo[sn], fc)
		add_tri(m, lo[s], hi[s], hi[sn], fc)
		add_tri(m, lo[s], hi[sn], lo[sn], fc)
		add_tri(m, hi[s], top, hi[sn], fc)
	}
}

// Pass-4 Zenith Fenglu Charcoal Bed: 64-sector glowing hearth & powdery ash perimeter
// + 7 beveled wrought-iron fire-grate bars + 24 organically jumbled fractured oak/binchotan charcoal logs
// stacked at criss-cross diagonal angles with blazing orange-red incandescent core fissures
// + 16 velvety silver-gray wood-ash blankets!
// Keeps max Y <= bz.y + 0.220 so charcoal clears the kettle bottom (bz.y + 0.245) by >= 25mm!
@(private="file")
add_fenglu_fuel :: proc(m: ^Mesh_Data, c: Vec3, r: f32) {
	red      := Vec4{0.96, 0.24, 0.03, MAT_EMISSIVE}
	hot      := Vec4{1.00, 0.62, 0.11, MAT_EMISSIVE}
	ash_bed  := Vec4{0.62, 0.58, 0.52, MAT_MATTE}
	ash_hi   := Vec4{0.76, 0.72, 0.66, MAT_MATTE}
	Y        := Vec3{0, 1, 0}

	// Contiguous 64-sector radial fuel bed with strictly split MAT_EMISSIVE center & MAT_MATTE outer ash rings!
	BED_N :: 64
	{
		em_prof := [3][2]f32{{0.000, 0.000}, {0.082, 0.0005}, {0.130, 0.000}}
		em_cols := [3]Vec4{hot, hot, red}
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c + Vec3{0, em_prof[0][1], 0}, Y, hot, {0.5, 0.5}})
		r1_s := u32(len(m.verts))
		for ri in 1 ..< 3 {
			rr := em_prof[ri][0] * (r / 0.174)
			yy := em_prof[ri][1]
			for s in 0 ..< BED_N {
				a := math.TAU * f32(s) / f32(BED_N)
				append(&m.verts, Vertex3D{c + Vec3{math.cos(a) * rr, yy, math.sin(a) * rr}, Y, em_cols[ri], {f32(s) / f32(BED_N), f32(ri) * 0.5}})
			}
		}
		for s in 0 ..< BED_N {
			sn := (s + 1) % BED_N
			append(&m.indices, c_idx, r1_s + u32(sn), r1_s + u32(s))
			a0 := r1_s + u32(s)
			a1 := r1_s + u32(sn)
			b0 := r1_s + u32(BED_N) + u32(s)
			b1 := r1_s + u32(BED_N) + u32(sn)
			append(&m.indices, a0, a1, b1, a0, b1, b0)
		}

		ash_prof := [3][2]f32{{0.130, 0.000}, {0.150, 0.003}, {0.174, -0.005}}
		ash_cols := [3]Vec4{ash_bed, ash_hi, scale_rgb(ash_bed, 0.84)}
		as_start := u32(len(m.verts))
		for ri in 0 ..< 3 {
			rr := ash_prof[ri][0] * (r / 0.174)
			yy := ash_prof[ri][1]
			for s in 0 ..< BED_N {
				a := math.TAU * f32(s) / f32(BED_N)
				dy := (ri == 1) ? (0.0012 * math.sin(7.0 * a) + 0.0008 * math.cos(13.0 * a)) : f32(0.0)
				append(&m.verts, Vertex3D{c + Vec3{math.cos(a) * rr, yy + dy, math.sin(a) * rr}, Y, ash_cols[ri], {f32(s) / f32(BED_N), f32(ri) * 0.5}})
			}
		}
		for ri in 0 ..< 2 {
			row0 := as_start + u32(ri * BED_N)
			row1 := as_start + u32((ri + 1) * BED_N)
			for s in 0 ..< BED_N {
				sn := (s + 1) % BED_N
				append(&m.indices, row0 + u32(s), row0 + u32(sn), row1 + u32(sn), row0 + u32(s), row1 + u32(sn), row1 + u32(s))
			}
		}
	}

	// 1. Seven Beveled Octagonal Dark Wrought-Iron Fire-Grate Bars Beneath the Charcoal (leaving ember slits exposed!)
	{
		grate_iron := Vec4{0.049, 0.043, 0.040, MAT_MATTE}
		grate_bev  := Vec4{0.147, 0.126, 0.105, MAT_MATTE}
		sec_zy := [8][2]f32{
			{-0.0030, -0.0018}, {-0.0020, -0.0028}, { 0.0020, -0.0028}, { 0.0030, -0.0018},
			{ 0.0030,  0.0018}, { 0.0020,  0.0028}, {-0.0020,  0.0028}, {-0.0030,  0.0018},
		}
		for b in -3 ..= 3 {
			z_bar := 0.039 * f32(b)
			L_bar := math.sqrt(max(f32(1e-6), 0.158 * 0.158 - z_bar * z_bar))
			ctr_l := c + Vec3{-L_bar, 0.0028, z_bar}
			ctr_r := c + Vec3{ L_bar, 0.0028, z_bar}
			pa, pb: [8]Vec3
			for k in 0 ..< 8 {
				off := Vec3{0, sec_zy[k][1], sec_zy[k][0]}
				pa[k] = ctr_l + off
				pb[k] = ctr_r + off
			}
			for k in 0 ..< 8 {
				kn := (k + 1) % 8
				zm := (sec_zy[k][0] + sec_zy[kn][0]) * 0.5
				ym := (sec_zy[k][1] + sec_zy[kn][1]) * 0.5
				fc := (k == 4 || k == 5 || k == 6) ? grate_bev : grate_iron
				emit_quad_oriented(m, pa[k], pb[k], pb[kn], pa[kn], {0, ym, zm}, fc)
				emit_tri_oriented(m, ctr_l, pa[kn], pa[k], {-1, 0, 0}, grate_iron)
				emit_tri_oriented(m, ctr_r, pb[k],  pb[kn], { 1, 0, 0}, grate_iron)
			}
		}
	}

	// 2. 24 Organically Jumbled Fractured Oak/Binchotan Charcoal Logs Stacked at Varied Diagonal Criss-Cross Angles!
	{
		Log_Spec :: struct {
			x_mm, z_mm, yaw, hl_mm, hw_mm: f32,
			layer: int,
		}
		logs := [24]Log_Spec{
			{-93, -72,  0.61, 37, 11, 0}, {-27, -106, -0.28, 42, 10, 0}, { 48, -98,  0.83, 39, 12, 0}, {106, -45,  1.22, 35, 10, 0},
			{-110, -9,  1.81, 38, 11, 0}, {-48,  -43, -0.73, 44, 13, 0}, { 21, -48,  0.31, 46, 11, 0}, { 68,   3, -1.14, 41, 12, 0},
			{-84,  55,  0.46, 43, 12, 0}, {-15,   23,  1.18, 47, 13, 0}, { 29,  72, -0.65, 42, 11, 0}, { 96,  65,  0.92, 34, 10, 0},
			{-41, 106, -0.19, 39, 10, 0}, { 37,  119,  0.24, 32,  9, 0}, { -5,  -6, -0.42, 38, 12, 0}, {112,  14,  1.39, 31,  9, 0},
			{-67, -67,  1.52, 39, 10, 1}, {  7,  -76, -0.97, 42, 11, 1}, { 69, -40,  0.57, 38, 10, 1}, {-71,   2, -0.54, 43, 11, 1},
			{-11, -16,  0.84, 45, 12, 1}, { 41,   15,  0.29, 42, 10, 1}, {-43,  66,  1.72, 36, 10, 1}, { 27,  79,  0.68, 35,  9, 1},
		}
		layer_y  := [2]f32{0.0062, 0.0176}
		layer_hh := [2]f32{0.0068, 0.0058}
		t_ax     := [13]f32{-1.0, -0.88, -0.69, -0.47, -0.26, -0.11, -0.045, 0.035, 0.12, 0.34, 0.59, 0.84, 1.0}
		sc_ax    := [13]f32{0.74, 0.99, 1.0, 0.94, 1.0, 0.98, 0.76, 0.80, 0.99, 0.96, 1.0, 0.93, 0.68}
		bark_base := Vec4{0.055, 0.043, 0.039, MAT_MATTE}
		end_dk    := Vec4{0.052, 0.039, 0.035, MAT_MATTE}
		end_lt    := Vec4{0.112, 0.088, 0.073, MAT_MATTE}
		em_lo     := Vec4{0.690, 0.043, 0.008, MAT_EMISSIVE}
		em_hi     := Vec4{1.000, 0.390, 0.038, MAT_EMISSIVE}

		for lg, i in logs {
			k := u32(52103 + i * 977)
			x := lg.x_mm * 0.001
			z := lg.z_mm * 0.001
			hl := lg.hl_mm * 0.001
			hw := lg.hw_mm * 0.001
			y_c := layer_y[lg.layer]
			hh  := layer_hh[lg.layer]
			P := c + Vec3{x, y_c, z}
			D := norm_safe({math.cos(lg.yaw), 0.026 * (hash_u32(k + 1) - 0.5), math.sin(lg.yaw)}, {1, 0, 0})
			S := norm_safe(vec3_cross(Y, D), {0, 0, 1})
			U := vec3_cross(D, S)
			heat := clamp(1.0 - math.sqrt(x * x + z * z) / 0.155, f32(0.0), f32(1.0))
			fissure_col := tint_rgb(em_lo, em_hi, heat)

			V: [13][12]Vec3
			for j in 0 ..< 13 {
				for o in 0 ..< 12 {
					a := math.TAU * f32(o) / 12.0 + 0.13 * hash_u32(k + 2)
					q := 0.89 + 0.17 * hash_u32(k + u32(30 + o)) + 0.035 * hash_u32(k + u32(100 + j * 12 + o))
					ax := t_ax[j] * hl
					if j == 0 {
						ax += hl * 0.095 * hash_u32(k + u32(400 + j * 12 + o))
					} else if j == 12 {
						ax -= hl * 0.095 * hash_u32(k + u32(400 + j * 12 + o))
					} else if j >= 5 && j <= 8 {
						ax += hl * 0.034 * (hash_u32(k + u32(600 + o)) - 0.5)
					}
					pt := P + D * ax + (S * (hw * math.cos(a)) + U * (hh * math.sin(a))) * (sc_ax[j] * q)
					// Clamp strictly within brazier hearth radius (<= 0.168) and kettle clearance ceiling (<= 0.0255)
					loc := pt - c
					lr := math.sqrt(loc.x * loc.x + loc.z * loc.z)
					if lr > 0.168 {
						sc_r := 0.168 / lr
						loc.x *= sc_r
						loc.z *= sc_r
					}
					if loc.y > 0.0255 {
						loc.y = 0.0255
					}
					V[j][o] = c + loc
				}
			}

			// Emit independent flat-faceted bark & deeply contracted 5-band incandescent fissure triangles!
			for j in 0 ..< 12 {
				if j == 6 {
					// Pass-5 Singularity: Deep 5-band incandescent glowing fissure recess inside every oak billet!
					f_sub := [4]f32{0.18, 0.39, 0.61, 0.82}
					c_sub := [4]f32{0.84, 0.58, 0.61, 0.86}
					f_cols := [5]Vec4{
						{0.48, 0.024, 0.004, MAT_EMISSIVE},
						{0.91, 0.095, 0.009, MAT_EMISSIVE},
						{1.00, 0.36 + 0.18 * heat, 0.027, MAT_EMISSIVE},
						{0.97, 0.145, 0.012, MAT_EMISSIVE},
						{0.58, 0.033, 0.005, MAT_EMISSIVE},
					}
					FR: [6][12]Vec3
					FR[0] = V[6]
					FR[5] = V[7]
					for n_r in 0 ..< 4 {
						for o in 0 ..< 12 {
							w := f_sub[n_r] + 0.035 * (hash_u32(k + u32(1700 + 12 * n_r + o)) - 0.5)
							Q := V[6][o] * (1.0 - w) + V[7][o] * w
							H_c := P + D * (hl * (-0.045 + 0.080 * w))
							Q = H_c + (Q - H_c) * c_sub[n_r]
							loc := Q - c
							lr := math.sqrt(loc.x * loc.x + loc.z * loc.z)
							if lr > 0.168 {
								sc_r := 0.168 / lr
								loc.x *= sc_r; loc.z *= sc_r
							}
							if loc.y > 0.0255 { loc.y = 0.0255 }
							FR[n_r + 1][o] = c + loc
						}
					}
					for sr in 0 ..< 5 {
						fc_s := f_cols[sr]
						for o in 0 ..< 12 {
							on := (o + 1) % 12
							a_mid := math.TAU * f32(o) / 12.0 + 0.13 * hash_u32(k + 2) + math.PI / 12.0
							ref_n := S * math.cos(a_mid) + U * math.sin(a_mid)
							p00, p10 := FR[sr][o], FR[sr][on]
							p11, p01 := FR[sr + 1][on], FR[sr + 1][o]
							if (sr + o + i) % 2 == 0 {
								emit_tri_oriented(m, p00, p10, p11, ref_n, fc_s)
								emit_tri_oriented(m, p00, p11, p01, ref_n, fc_s)
							} else {
								emit_tri_oriented(m, p00, p10, p01, ref_n, fc_s)
								emit_tri_oriented(m, p10, p11, p01, ref_n, fc_s)
							}
						}
					}
					continue
				}
				is_fiss := (j == 5 || j == 7)
				for o in 0 ..< 12 {
					on := (o + 1) % 12
					a_mid := math.TAU * f32(o) / 12.0 + 0.13 * hash_u32(k + 2) + math.PI / 12.0
					ref_n := S * math.cos(a_mid) + U * math.sin(a_mid)

					fc_bark := scale_rgb(bark_base, 0.73 + 0.55 * hash_u32(k + u32(800 + o)))
					if math.sin(a_mid) > 0.55 {
						fc_bark = tint_rgb(fc_bark, ash_hi, 0.18 + 0.43 * hash_u32(k + u32(850 + j * 12 + o)))
					}
					is_branch := (j == 4 && o == 2) || (j == 3 && o == 2) || (j == 2 && o == 3) ||
					             (j == 8 && o == 4) || (j == 9 && o == 4) || (j == 10 && o == 5)
					fc0, fc1: Vec4
					if is_fiss {
						fc0, fc1 = fissure_col, fissure_col
					} else if is_branch {
						fc0 = fissure_col
						fc1 = fc_bark
					} else {
						fc0, fc1 = fc_bark, fc_bark
					}

					p00, p10 := V[j][o], V[j][on]
					p11, p01 := V[j + 1][on], V[j + 1][o]
					if (j + o + i) % 2 == 0 {
						emit_tri_oriented(m, p00, p10, p11, ref_n, fc0)
						emit_tri_oriented(m, p00, p11, p01, ref_n, fc1)
					} else {
						emit_tri_oriented(m, p00, p10, p01, ref_n, fc0)
						emit_tri_oriented(m, p10, p11, p01, ref_n, fc1)
					}
				}
			}

			// Split-grain fractured end-cap fans (12 tris per end, clamped inside hearth & ceiling!)
			for end_s in ([2]f32{-1.0, 1.0}) {
				ec_loc := (P + D * (end_s * hl * 0.90)) - c
				elr := math.sqrt(ec_loc.x * ec_loc.x + ec_loc.z * ec_loc.z)
				if elr > 0.168 {
					sc_r := 0.168 / elr
					ec_loc.x *= sc_r
					ec_loc.z *= sc_r
				}
				ec_loc.y = min(ec_loc.y, f32(0.0255))
				ec := c + ec_loc
				ring_j := (end_s < 0) ? 0 : 12
				for o in 0 ..< 12 {
					on := (o + 1) % 12
					ecol := (o % 2 == 0) ? end_dk : end_lt
					if end_s < 0 {
						emit_tri_oriented(m, ec, V[ring_j][on], V[ring_j][o], -D, ecol)
					} else {
						emit_tri_oriented(m, ec, V[ring_j][o], V[ring_j][on],  D, ecol)
					}
				}
			}
		}
	}

	// 3. 16 Asymmetric Velvety Silver-Gray Wood-Ash Blankets Draped Between Charcoal Logs (5 rings x 16 sectors!)
	{
		ash_xz := [16][2]f32{
			{-107, -48}, {-64, -99}, {  9, -111}, { 83, -75}, {115, -12}, {-108, 29}, {-54, 22}, {16, -54},
			{  52,  44}, {-15,  64}, {-77,   83}, { 69,  93}, {-11, 119}, { 100, 36}, {-35, -17}, {23,  9},
		}
		ash_silver := Vec4{0.788, 0.774, 0.738, MAT_MATTE}
		ash_slate  := Vec4{0.416, 0.397, 0.369, MAT_MATTE}
		for pos_mm, i in ash_xz {
			k := u32(62001 + i * 131)
			yaw := 6.2831853 * hash_u32(k + 1)
			R := Vec3{math.cos(yaw), 0, math.sin(yaw)}
			T := Vec3{-R.z, 0, R.x}
			O := c + Vec3{pos_mm[0] * 0.001, 0.0, pos_mm[1] * 0.001}
			rx := 0.011 + 0.005 * hash_u32(k + 2)
			rt := 0.019 + 0.006 * hash_u32(k + 3)
			A_h := 0.008 + 0.005 * hash_u32(k + 4)

			dpos: [81]Vec3
			dnrm: [81]Vec3
			dcol: [81]Vec4
			dpos[0] = O + Y * A_h
			dcol[0] = ash_silver
			for j in 1 ..= 5 {
				f := f32(j) / 5.0
				col_r := tint_rgb(ash_silver, ash_slate, f * f)
				for o in 0 ..< 16 {
					a := math.TAU * f32(o) / 16.0
					g := 1.0 + 0.095 * math.cos(3.0 * a + yaw) + 0.048 * math.sin(5.0 * a)
					L := R * (rx * math.cos(a)) + T * (rt * math.sin(a))
					idx := 1 + (j - 1) * 16 + o
					dpos[idx] = O + L * (f * g) + Y * (A_h * (1.0 - f * f) * (1.0 - 0.18 * f * math.sin(2.0 * a)) - 0.0008 * f * f)
					dcol[idx] = col_r
				}
			}
			accum_ash_tri :: proc(dpos, dnrm: ^[81]Vec3, ia, ib, ic: int) {
				cr := vec3_cross((dpos[ib] - dpos[ia]) * 1000.0, (dpos[ic] - dpos[ia]) * 1000.0)
				if cr.y < 0 { cr = -cr }
				dnrm[ia] += cr; dnrm[ib] += cr; dnrm[ic] += cr
			}
			for o in 0 ..< 16 {
				on := (o + 1) % 16
				accum_ash_tri(&dpos, &dnrm, 0, 1 + on, 1 + o)
			}
			for j in 0 ..< 4 {
				r0 := 1 + j * 16
				r1 := r0 + 16
				for o in 0 ..< 16 {
					on := (o + 1) % 16
					accum_ash_tri(&dpos, &dnrm, r0 + o, r0 + on, r1 + on)
					accum_ash_tri(&dpos, &dnrm, r0 + o, r1 + on, r1 + o)
				}
			}
			d_base := u32(len(m.verts))
			for idx in 0 ..< 81 {
				append(&m.verts, Vertex3D{dpos[idx], norm_safe(dnrm[idx], Y), dcol[idx], {0.5, 0.5}})
			}
			for o in 0 ..< 16 {
				on := (o + 1) % 16
				z3_append_tri_idx(m, d_base, d_base + 1 + u32(on), d_base + 1 + u32(o))
			}
			for j in 0 ..< 4 {
				r0 := d_base + 1 + u32(j * 16)
				r1 := r0 + 16
				for o in 0 ..< 16 {
					on := (o + 1) % 16
					z3_append_tri_idx(m, r0 + u32(o), r0 + u32(on), r1 + u32(on))
					z3_append_tri_idx(m, r0 + u32(o), r1 + u32(on), r1 + u32(o))
				}
			}
		}
	}

	// 4. Pass-5 Singularity: 18 Suspended Incandescent Golden-Orange Ember-Spark Jewels Above Coals (MAT_EMISSIVE)!
	{
		spark_lo := Vec4{1.0, 0.78, 0.19, MAT_EMISSIVE}
		for i in 0 ..< 18 {
			h := f32(i) / 17.0
			a := 2.39996323 * f32(i) + 0.41
			r_s := 0.027 + 0.044 * hash_u32(u32(9100 + i))
			E := c + Vec3{r_s * math.cos(a), 0.0285 + 0.009 * h, r_s * math.sin(a)}
			w := 0.00048 + 0.00037 * hash_u32(u32(9200 + i))
			eq: [8]Vec3
			for j in 0 ..< 8 {
				t := math.TAU * f32(j) / 8.0
				eq[j] = E + Vec3{w * math.cos(t), 0, w * math.sin(t)}
			}
			up_tip := E + Vec3{0.38 * w, 2.5 * w, -0.24 * w}
			lo_tip := E - Y * (1.15 * w)
			spark_hi := Vec4{1.0, 0.39 + 0.27 * h, 0.035, MAT_EMISSIVE}
			for j in 0 ..< 8 {
				jn := (j + 1) % 8
				c_u := (eq[j] + eq[jn] + up_tip) * (1.0 / 3.0) - E
				c_l := (eq[j] + eq[jn] + lo_tip) * (1.0 / 3.0) - E
				emit_tri_oriented(m, eq[j], eq[jn], up_tip, c_u, spark_hi)
				emit_tri_oriented(m, eq[jn], eq[j], lo_tip, c_l, spark_lo)
			}
		}
	}
}

// Smooth vertex-interpolated contact ambient-occlusion rim grounding tabletop teaware & props.
@(private="file")
add_stall_contact_rim :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	rx, rz, yaw, spread: f32,
	col_in, col_out: Vec4,
	rectangular: bool,
) {
	up := Vec3{0, 1, 0}
	col_mid := mix_vec4(col_in, col_out, 0.38)
	col_mid.w = col_in.w
	col_end := Vec4{col_out.x, col_out.y, col_out.z, col_in.w}

	if rectangular {
		corners := [4][2]f32{{-1, -1}, {-1, 1}, {1, 1}, {1, -1}}
		bands := [3]f32{-0.002, spread * 0.38, spread}
		bcols := [3]Vec4{col_in, col_mid, col_end}
		for b in 0 ..< 2 {
			w0, w1 := bands[b], bands[b + 1]
			c0, c1 := bcols[b], bcols[b + 1]
			for i in 0 ..< 4 {
				ni := (i + 1) % 4
				s0, s1 := corners[i], corners[ni]
				p_in0  := center + rot_y({s0[0] * (rx + w0), 0, s0[1] * (rz + w0)}, yaw)
				p_in1  := center + rot_y({s1[0] * (rx + w0), 0, s1[1] * (rz + w0)}, yaw)
				p_out1 := center + rot_y({s1[0] * (rx + w1), 0, s1[1] * (rz + w1)}, yaw)
				p_out0 := center + rot_y({s0[0] * (rx + w1), 0, s0[1] * (rz + w1)}, yaw)
				add_quad_uv(m, p_in0, p_out0, p_out1, p_in1, up, up, up, up, c0, c1, c1, c0, {0, 0}, {0, 1}, {1, 1}, {1, 0})
			}
		}
		return
	}

	SEGS :: 48
	bands := [3]f32{-0.002, spread * 0.38, spread}
	bcols := [3]Vec4{col_in, col_mid, col_end}
	for b in 0 ..< 2 {
		w0, w1 := bands[b], bands[b + 1]
		c0, c1 := bcols[b], bcols[b + 1]
		for i in 0 ..< SEGS {
			a0 := f32(i) * math.TAU / f32(SEGS)
			a1 := f32((i + 1) % SEGS) * math.TAU / f32(SEGS)
			u0 := Vec3{math.cos(a0), 0, math.sin(a0)}
			u1 := Vec3{math.cos(a1), 0, math.sin(a1)}
			p_in0  := center + rot_y({u0.x * (rx + w0), 0, u0.z * (rz + w0)}, yaw)
			p_in1  := center + rot_y({u1.x * (rx + w0), 0, u1.z * (rz + w0)}, yaw)
			p_out1 := center + rot_y({u1.x * (rx + w1), 0, u1.z * (rz + w1)}, yaw)
			p_out0 := center + rot_y({u0.x * (rx + w1), 0, u0.z * (rz + w1)}, yaw)
			add_quad_uv(m, p_in0, p_in1, p_out1, p_out0, up, up, up, up, c0, c0, c1, c1, {0, 0}, {1, 0}, {1, 1}, {0, 1})
		}
	}
}

// 64-Segment Deep-Fluted Fenglu Clay Brazier + Archaic Squared Cloud-Fret Waist Frieze
// + Sculpted Bronze Lion-Mask Side Ring Handles (pushou) + Glowing Vent Grate + Rim Soot
// + 24 Organic Criss-Cross Charcoal Logs + Forged Claw Trivet + 5-Toothed Brass Tongs & Pleated Palm Fan!
@(private="file")
add_fenglu_brazier_and_tools :: proc(m: ^Mesh_Data, bz: Vec3, ao_in, ao_out: Vec4) {
	clay      := Vec4{0.48, 0.21, 0.12, MAT_MATTE}
	clay_lip  := Vec4{0.62, 0.30, 0.16, MAT_GLAZED}
	soot      := Vec4{0.08, 0.055, 0.048, MAT_MATTE}
	embers    := Vec4{1.00, 0.30, 0.04, MAT_EMISSIVE}
	ember_hot := Vec4{1.00, 0.66, 0.13, MAT_EMISSIVE}
	iron      := Vec4{0.13, 0.14, 0.15, MAT_GLAZED}
	bronze    := Vec4{0.58, 0.36, 0.15, MAT_GLAZED}
	bronze_hi := Vec4{0.72, 0.48, 0.22, MAT_GLAZED}
	patina    := Vec4{0.22, 0.18, 0.095, MAT_GLAZED}
	brass     := Vec4{0.78, 0.53, 0.20, MAT_GLAZED}
	brass_hi  := Vec4{0.92, 0.72, 0.34, MAT_GLAZED}
	jaw_dark  := Vec4{0.34, 0.22, 0.11, MAT_GLAZED}
	bamboo    := Vec4{0.68, 0.50, 0.24, MAT_BAMBOO}
	palm_lt   := Vec4{0.76, 0.60, 0.30, MAT_BAMBOO}
	palm_dk   := Vec4{0.54, 0.39, 0.18, MAT_BAMBOO}
	rim_cane  := Vec4{0.40, 0.24, 0.10, MAT_BAMBOO}
	cinnabar  := Vec4{0.64, 0.16, 0.07, MAT_MATTE}
	Y         := Vec3{0, 1, 0}

	add_stall_contact_rim(m, bz + Vec3{0, 0.002, 0}, 0.172, 0.172, 0, 0.022, ao_in, ao_out, false)

	// 64-segment ribbed terracotta Fenglu brazier body (256 angular samples = 4 samples per flute!)
	SEGS     :: 64
	RIB_SEGS :: 256
	body_prof := [22][2]f32{
		{0.165, 0.000}, {0.180, 0.005}, {0.186, 0.008}, {0.192, 0.016}, {0.187, 0.024}, {0.181, 0.032},
		{0.188, 0.048}, {0.195, 0.063}, {0.201, 0.078}, {0.207, 0.096}, {0.212, 0.114}, {0.215, 0.132},
		{0.217, 0.148}, {0.219, 0.166}, {0.220, 0.185}, {0.228, 0.196}, {0.234, 0.203}, {0.236, 0.208},
		{0.235, 0.216}, {0.232, 0.222}, {0.214, 0.228}, {0.188, 0.216},
	}

	VENT_S0 :: 180
	VENT_S1 :: 203
	{
		n_b :: 16
		grid := make([]Vec3, n_b * RIB_SEGS)
		defer delete(grid)
		for ri in 0 ..< n_b {
			r_base := body_prof[ri][0]
			y := body_prof[ri][1]
			rib_env := smoothstep(0.034, 0.056, y) * (1.0 - smoothstep(0.172, 0.192, y))
			if ri == 11 || ri == 12 { rib_env = 0.0 }
			for s in 0 ..< RIB_SEGS {
				a := math.TAU * f32(s) / f32(RIB_SEGS)
				flute := f32(0.0015 + 0.0027 * math.cos(64.0 * a))
				if math.sin(a) < -0.76 && y > 0.045 && y < 0.145 {
					flute *= 0.12
				}
				rad := r_base + flute * rib_env
				grid[ri * RIB_SEGS + s] = bz + Vec3{math.cos(a) * rad, y, math.sin(a) * rad}
			}
		}
		start := u32(len(m.verts))
		for ri in 0 ..< n_b {
			r_lo := max(ri - 1, 0)
			r_hi := min(ri + 1, n_b - 1)
			y := body_prof[ri][1]
			rib_env := smoothstep(0.034, 0.056, y) * (1.0 - smoothstep(0.172, 0.192, y))
			if ri == 11 || ri == 12 { rib_env = 0.0 }
			for s in 0 ..< RIB_SEGS {
				a := math.TAU * f32(s) / f32(RIB_SEGS)
				sp := (s + RIB_SEGS - 1) % RIB_SEGS
				sn := (s + 1) % RIB_SEGS
				dp_y := (grid[r_hi * RIB_SEGS + s] - grid[r_lo * RIB_SEGS + s]) * 1000.0
				dp_a := (grid[ri * RIB_SEGS + sn] - grid[ri * RIB_SEGS + sp]) * 1000.0
				R_a := Vec3{math.cos(a), 0, math.sin(a)}
				n := norm_safe(vec3_cross(dp_y, dp_a), R_a)
				if mesh_dot(n, R_a) < 0 { n = -n }
				sh := 1.0 + rib_env * (0.08 * math.cos(64.0 * a) - 0.02)
				append(&m.verts, Vertex3D{grid[ri * RIB_SEGS + s], n, scale_rgb(clay, sh), {f32(s) / f32(RIB_SEGS), f32(ri) / f32(n_b - 1)}})
			}
		}
		st := u32(RIB_SEGS)
		for ri in 0 ..< n_b - 1 {
			if ri == 11 { continue }
			row0 := start + u32(ri) * st
			row1 := start + u32(ri + 1) * st
			for s in 0 ..< RIB_SEGS {
				if ri >= 7 && ri <= 9 && s >= VENT_S0 && s < VENT_S1 {
					continue
				}
				sn := (s + 1) % RIB_SEGS
				z3_append_tri_idx(m, row0 + u32(s), row1 + u32(s), row1 + u32(sn))
				z3_append_tri_idx(m, row0 + u32(s), row1 + u32(sn), row0 + u32(sn))
			}
		}
		// Flat bottom triangle fan at row 0
		c_bot := u32(len(m.verts))
		bot_col := scale_rgb(clay, 0.72)
		append(&m.verts, Vertex3D{bz, {0, -1, 0}, bot_col, {0.5, 0.5}})
		b_rim := u32(len(m.verts))
		for s in 0 ..< RIB_SEGS {
			append(&m.verts, Vertex3D{grid[s], {0, -1, 0}, bot_col, {0.5, 0.5}})
		}
		for s in 0 ..< RIB_SEGS {
			sn := (s + 1) % RIB_SEGS
			z3_append_tri_idx(m, c_bot, b_rim + u32(s), b_rim + u32(sn))
		}

		// Vent aperture soot sills, curved recessed glowing ember backing & 8 mullions + 5 curved rails!
		for s in VENT_S0 ..< VENT_S1 {
			sn := s + 1
			for rv_i in ([2]int{7, 10}) {
				p0 := grid[rv_i * RIB_SEGS + s]
				p1 := grid[rv_i * RIB_SEGS + sn]
				r0 := norm_safe({p0.x - bz.x, 0, p0.z - bz.z})
				r1 := norm_safe({p1.x - bz.x, 0, p1.z - bz.z})
				q0 := p0 - r0 * 0.013
				q1 := p1 - r1 * 0.013
				ny: f32 = (rv_i == 7) ? 1.0 : -1.0
				emit_quad_oriented(m, p0, p1, q1, q0, {0, ny, 0}, soot)
			}
		}
		for ri in 7 ..< 10 {
			for sv_i in ([2]int{VENT_S0, VENT_S1}) {
				p0 := grid[ri * RIB_SEGS + sv_i]
				p1 := grid[(ri + 1) * RIB_SEGS + sv_i]
				r0 := norm_safe({p0.x - bz.x, 0, p0.z - bz.z})
				r1 := norm_safe({p1.x - bz.x, 0, p1.z - bz.z})
				q0 := p0 - r0 * 0.013
				q1 := p1 - r1 * 0.013
				a_j := math.TAU * f32(sv_i) / f32(RIB_SEGS)
				t_j := Vec3{-math.sin(a_j), 0, math.cos(a_j)}
				jamb_ref := (sv_i == VENT_S0) ? t_j : -t_j
				emit_quad_oriented(m, p0, q0, q1, p1, jamb_ref, soot)
			}
		}
		for ri in 7 ..< 10 {
			for s in VENT_S0 ..< VENT_S1 {
				sn := s + 1
				p00 := grid[ri * RIB_SEGS + s]
				p10 := grid[ri * RIB_SEGS + sn]
				p11 := grid[(ri + 1) * RIB_SEGS + sn]
				p01 := grid[(ri + 1) * RIB_SEGS + s]
				a_em := math.TAU * (f32(s) + 0.5) / f32(RIB_SEGS)
				R_em := Vec3{math.cos(a_em), 0, math.sin(a_em)}
				q00 := p00 - norm_safe({p00.x - bz.x, 0, p00.z - bz.z}) * 0.012
				q10 := p10 - norm_safe({p10.x - bz.x, 0, p10.z - bz.z}) * 0.012
				q11 := p11 - norm_safe({p11.x - bz.x, 0, p11.z - bz.z}) * 0.012
				q01 := p01 - norm_safe({p01.x - bz.x, 0, p01.z - bz.z}) * 0.012
				is_hot := (ri == 8 && s >= 185 && s <= 197)
				emit_quad_oriented(m, q00, q01, q11, q10, R_em, is_hot ? ember_hot : embers)
			}
		}
		// 8 Curved vertical mullions + 5 curved horizontal rails (18 chords each)
		mul_c  := scale_rgb(clay, 0.76)
		rail_c := scale_rgb(clay_lip, 0.72)
		for gi in 1 ..= 8 {
			ak := math.TAU * (f32(VENT_S0) + 23.0 * f32(gi) / 9.0) / f32(RIB_SEGS)
			d := Vec3{math.cos(ak), 0, math.sin(ak)}
			add_beveled_beam(m, bz + d * 0.193 + Y * 0.062, bz + d * 0.210 + Y * 0.115, d, 0.0058, 0.0064, 0.0011, mul_c)
		}
		for gy_i in 0 ..= 4 {
			t := f32(gy_i) / 4.0
			gy := 0.063 + 0.051 * t
			gr := 0.194 + 0.017 * t
			for sub in 0 ..< 18 {
				ak0 := math.TAU * (f32(VENT_S0) + 23.0 * f32(sub) / 18.0) / f32(RIB_SEGS)
				ak1 := math.TAU * (f32(VENT_S0) + 23.0 * f32(sub + 1) / 18.0) / f32(RIB_SEGS)
				add_beveled_beam(
					m,
					bz + Vec3{math.cos(ak0) * gr, gy, math.sin(ak0) * gr},
					bz + Vec3{math.cos(ak1) * gr, gy, math.sin(ak1) * gr},
					{0, 1, -0.25}, 0.0052, 0.0048, 0.00085, rail_c,
				)
			}
		}

		// Pass-4 Zenith: Archaic Squared Cloud-Fret Waist Frieze (256 x 21 shared indexed glazed relief belt!)
		{
			FJ :: 20
			fpos := make([]Vec3, (FJ + 1) * RIB_SEGS)
			fref := make([]Vec3, (FJ + 1) * RIB_SEGS)
			fcol := make([]Vec4, (FJ + 1) * RIB_SEGS)
			defer delete(fpos)
			defer delete(fref)
			defer delete(fcol)
			scroll_uv := [7][2]f32{
				{0.00, 0.25}, {0.75, 0.25}, {0.75, 0.75}, {0.25, 0.75},
				{0.25, 0.45}, {0.55, 0.45}, {0.55, 0.60},
			}
			for j in 0 ..= FJ {
				t := f32(j) / f32(FJ)
				y := 0.132 + 0.016 * t
				v_env := smoothstep(0.0, 0.15, t) * (1.0 - smoothstep(0.85, 1.0, t))
				rail := max(1.0 - smoothstep(0.018, 0.065, abs(t - 0.10)), 1.0 - smoothstep(0.018, 0.065, abs(t - 0.90)))
				for s in 0 ..< RIB_SEGS {
					a := math.TAU * f32(s) / f32(RIB_SEGS)
					R_a := Vec3{math.cos(a), 0, math.sin(a)}
					idx := j * RIB_SEGS + s
					if j == 0 {
						fpos[idx] = grid[11 * RIB_SEGS + s]
						fref[idx] = R_a
						fcol[idx] = scale_rgb(clay_lip, 0.77)
					} else if j == FJ {
						fpos[idx] = grid[12 * RIB_SEGS + s]
						fref[idx] = R_a
						fcol[idx] = scale_rgb(clay_lip, 0.77)
					} else {
						motif_i := s / 16
						u := f32(s % 16) / 16.0
						if motif_i % 2 == 1 { u = 1.0 - u }
						d_min: f32 = 2.0
						for seg_k in 0 ..< 6 {
							d_min = min(d_min, z3_seg_dist_2d(u, t, scroll_uv[seg_k][0], scroll_uv[seg_k][1], scroll_uv[seg_k + 1][0], scroll_uv[seg_k + 1][1]))
						}
						crest := (1.0 - smoothstep(0.045, 0.115, d_min)) * v_env
						rr := 0.215 + 0.002 * t + 0.00335 * crest + 0.00115 * rail
						fpos[idx] = bz + R_a * rr + Y * y
						fref[idx] = R_a
						fcol[idx] = scale_rgb(clay_lip, 0.77 + 0.31 * crest + 0.12 * rail)
					}
				}
			}
			z3_add_wrapped_grid(m, RIB_SEGS, FJ, fpos, fref, fcol, true, false)
		}
	}

	// Pass-4 Zenith: Glazed Rolled Clay Lip with Subtle Rim Soot Gradient (64x7 indexed grid) + 384x10 Scalloped Bead!
	{
		LIP_R :: 7 // body_prof[15..21]
		soot_muls := [7]f32{1.00, 0.99, 0.97, 0.94, 0.89, 0.82, 0.67}
		lpos := make([]Vec3, LIP_R * SEGS, context.temp_allocator)
		lref := make([]Vec3, LIP_R * SEGS, context.temp_allocator)
		lcol := make([]Vec4, LIP_R * SEGS, context.temp_allocator)
		for ri in 0 ..< LIP_R {
			p_idx := 15 + ri
			r := body_prof[p_idx][0]
			y := body_prof[p_idx][1]
			p_lo := 15 + max(ri - 1, 0)
			p_hi := 15 + min(ri + 1, LIP_R - 1)
			dr := body_prof[p_hi][0] - body_prof[p_lo][0]
			dy := body_prof[p_hi][1] - body_prof[p_lo][1]
			sm_y := smoothstep(0.203, 0.222, y)
			for s in 0 ..< SEGS {
				a := math.TAU * f32(s) / f32(SEGS)
				R_a := Vec3{math.cos(a), 0, math.sin(a)}
				idx := ri * SEGS + s
				lpos[idx] = bz + R_a * r + Y * y
				lref[idx] = norm_safe(R_a * dy - Y * dr, R_a)
				flicker := 1.0 - 0.035 * math.sin(7.0 * a + 0.6) * sm_y
				lcol[idx] = scale_rgb(clay_lip, soot_muls[ri] * flicker)
			}
		}
		z3_add_wrapped_grid(m, SEGS, LIP_R - 1, lpos, lref, lcol, true, false)
	}
	add_torus_y(m, bz + Vec3{0, 0.024, 0}, 0.187, 0.0032, 64, 12, clay_lip)
	add_torus_y(m, bz + Vec3{0, 0.188, 0}, 0.223, 0.0036, 64, 12, clay_lip)
	{
		RM_A :: 384
		RM_B :: 10
		rpos := make([]Vec3, RM_A * RM_B)
		rref := make([]Vec3, RM_A * RM_B)
		rcol := make([]Vec4, RM_A * RM_B)
		defer delete(rpos)
		defer delete(rref)
		defer delete(rcol)
		for i in 0 ..< RM_A {
			a := math.TAU * f32(i) / f32(RM_A)
			R := Vec3{math.cos(a), 0, math.sin(a)}
			c64 := math.cos(64.0 * a)
			h := 0.00165 + 0.00022 * c64
			for j in 0 ..< RM_B {
				b := math.TAU * f32(j) / f32(RM_B)
				Q := R * math.cos(b) + Y * math.sin(b)
				idx := i * RM_B + j
				rpos[idx] = bz + R * 0.23555 + Y * 0.212 + Q * h
				rref[idx] = Q
				rcol[idx] = scale_rgb(clay_lip, 0.88 + 0.09 * c64 + 0.06 * math.sin(b))
			}
		}
		z3_add_wrapped_grid(m, RM_B, RM_A, rpos, rref, rcol, true, true)
	}

	// Smoked soot inner bowl & floor beneath charcoal bed (64 segments)
	inner_prof := [4][2]f32{{0.188, 0.216}, {0.184, 0.185}, {0.172, 0.155}, {0.0, 0.152}}
	add_lathe_clean(m, bz, inner_prof[:], SEGS, soot, false, false)

	// Pass-4 Zenith: Sculpted Bronze Lion-Mask Side Ring Handles (pushou, 40x28 mane, eyes/pupils/jaws/fangs & 96x16 ring!)
	for sx in ([2]f32{-1.0, 1.0}) {
		MU :: 40
		MV :: 28
		st := MU + 1
		mpos := make([]Vec3, st * (MV + 1), context.temp_allocator)
		mref := make([]Vec3, st * (MV + 1), context.temp_allocator)
		mcol := make([]Vec4, st * (MV + 1), context.temp_allocator)
		for iv in 0 ..= MV {
			v := -1.0 + 2.0 * f32(iv) / f32(MV)
			y := 0.151 + v * 0.026
			for iu in 0 ..= MU {
				u := -1.0 + 2.0 * f32(iu) / f32(MU)
				z := u * 0.043
				q := max(f32(0.0), 1.0 - u * u - v * v)
				ang := (u * u + v * v < 1e-10) ? f32(0.0) : math.atan2(v, u)
				mane := 0.0032 * q * (1.0 - q) * (1.0 + math.cos(16.0 * ang))
				lift := 0.021 * q * q + mane + 0.004 * math.exp(-18.0 * (v - 0.30) * (v - 0.30) - 4.0 * u * u)
				r_wall := math.sqrt(max(f32(0.01), 0.217 * 0.217 - z * z))
				x := sx * (r_wall + lift)
				idx := iv * st + iu
				mpos[idx] = bz + Vec3{x, y, z}
				mref[idx] = {sx, 0, 0}
				mcol[idx] = tint_rgb(patina, bronze_hi, smoothstep(0.05, 0.72, q))
			}
		}
		z3_add_conformal_grid(m, MU, MV, mpos, mref, mcol)
		// Sculpted patinated eyes + bronze_hi pupils, refined muzzle, upper jaws, chin & fangs!
		for ez in ([2]f32{-0.014, 0.014}) {
			add_ellipsoid_clean(m, bz + Vec3{sx * 0.236, 0.158, ez}, {0.0050, 0.0038, 0.0060}, 0, 8, 16, patina)
			add_ellipsoid_clean(m, bz + Vec3{sx * 0.240, 0.158, ez}, {0.0018, 0.0021, 0.0024}, 0, 6, 12, bronze_hi)
		}
		add_ellipsoid_clean(m, bz + Vec3{sx * 0.241, 0.147, 0}, {0.010, 0.0085, 0.012}, 0, 10, 20, bronze_hi)
		for jz in ([2]f32{-0.0065, 0.0065}) {
			add_ellipsoid_clean(m, bz + Vec3{sx * 0.242, 0.143, jz}, {0.008, 0.0055, 0.006}, 0, 8, 16, bronze)
		}
		add_ellipsoid_clean(m, bz + Vec3{sx * 0.239, 0.137, 0}, {0.008, 0.004, 0.011}, 0, 8, 16, jaw_dark)
		for fz in ([2]f32{-0.005, 0.005}) {
			add_ellipsoid_clean(m, bz + Vec3{sx * 0.247, 0.140, fz}, {0.002, 0.004, 0.0019}, 0, 6, 12, bronze_hi)
		}
		add_torus_yz(m, bz + Vec3{sx * 0.246, 0.119, 0}, 0.030, 0.0032, 96, 16, bronze, bronze_hi)
	}

	// Pass-5 Singularity: 4 Pierced Archaic Taotie Beast-Mask Relief Medallions Around Brazier Waist (Genuine Openwork!)
	{
		taotie_pt :: proc(bz: Vec3, a, u_mm, v_mm, d_mm: f32) -> Vec3 {
			b := a + u_mm / 211.0
			rr := 0.207 + 0.00028 * v_mm + 0.001 * d_mm
			return bz + Vec3{math.cos(b) * rr, 0.096 + 0.001 * v_mm, math.sin(b) * rr}
		}
		for mi in 0 ..< 4 {
			a_m := math.PI * (0.25 + 0.5 * f32(mi))
			// 1. Outer scalloped openwork cartouche (64 x 10 closed tube, bronze)
			cart_pts: [64]Vec3
			cart_rad: [64]f32
			for i in 0 ..< 64 {
				t := math.TAU * f32(i) / 64.0
				q := 1.0 + 0.038 * math.cos(8.0 * t)
				cart_pts[i] = taotie_pt(bz, a_m, 32.0 * q * math.cos(t), 26.0 * q * math.sin(t), 5.1)
				cart_rad[i] = 0.00215
			}
			add_tube_apex(m, cart_pts[:], cart_rad[:], 10, bronze, false, false, true)

			// 2. Paired mirrored almond eye sockets, hooked ram horns & pierced nostrils
			for s_m in ([2]f32{-1.0, 1.0}) {
				eye_pts: [32]Vec3
				eye_rad: [32]f32
				for i in 0 ..< 32 {
					t := math.TAU * f32(i) / 32.0
					eye_pts[i] = taotie_pt(bz, a_m, s_m * (13.0 + 9.0 * math.cos(t)), 4.0 + 5.4 * math.sin(t) + 2.0 * math.cos(t), 7.0)
					eye_rad[i] = 0.00155
				}
				add_tube_apex(m, eye_pts[:], eye_rad[:], 10, bronze_hi, false, false, true)

				hrn_pts: [25]Vec3
				hrn_rad: [25]f32
				for i in 0 ..= 24 {
					h := f32(i) / 24.0
					t := 4.85 * h
					l := 11.0 - 7.0 * h
					hrn_pts[i] = taotie_pt(bz, a_m, s_m * (17.0 + l * math.cos(t)), 14.0 + l * math.sin(t), 6.2)
					hrn_rad[i] = (1.85 - 0.75 * h) * 0.001
				}
				add_tube_apex(m, hrn_pts[:], hrn_rad[:], 10, bronze, true, true, false)

				nos_pts: [16]Vec3
				nos_rad: [16]f32
				for i in 0 ..< 16 {
					t := math.TAU * f32(i) / 16.0
					nos_pts[i] = taotie_pt(bz, a_m, s_m * (6.0 + 4.2 * math.cos(t)), -9.0 + 3.1 * math.sin(t), 7.8)
					nos_rad[i] = 0.00125
				}
				add_tube_apex(m, nos_pts[:], nos_rad[:], 10, patina, false, false, true)
			}

			// 3. Central thunderbolt nasal ridge (16 x 10 open capped tube, bronze_hi)
			rdg_pts: [17]Vec3
			rdg_rad: [17]f32
			for i in 0 ..= 16 {
				h := f32(i) / 16.0
				rdg_pts[i] = taotie_pt(bz, a_m, 1.2 * math.sin(4.0 * math.PI * h), 22.0 - 43.0 * h, 6.5 + 2.0 * math.sin(math.PI * h))
				rdg_rad[i] = 0.0024
			}
			add_tube_apex(m, rdg_pts[:], rdg_rad[:], 10, bronze_hi, true, true, false)
		}
	}

	// Organic fractured oak charcoal logs, wrought-iron grate, velvety ash blankets & 18 golden sparks
	add_fenglu_fuel(m, bz + Vec3{0, 0.194, 0}, 0.174)

	// 3 Forged-iron claw trivet lugs rising cleanly to flat kettle seat y = bz.y + 0.245
	for ti in 0 ..< 3 {
		ta := f32(ti) * (math.TAU / 3.0) + 0.35
		d := Vec3{math.cos(ta), 0, math.sin(ta)}
		t_tan := Vec3{-d.z, 0, d.x}
		p0 := bz + d * 0.202 + Vec3{0, 0.220, 0}
		p1 := bz + d * 0.200 + Vec3{0, 0.236, 0}
		p2 := bz + d * 0.178 + Vec3{0, 0.242, 0}
		p3 := bz + d * 0.084 + Vec3{0, 0.242, 0}
		add_beveled_beam(m, p0, p1, t_tan, 0.018, 0.014, 0.0025, iron)
		add_beveled_beam(m, p1, p2, t_tan, 0.018, 0.012, 0.0022, iron)
		add_beveled_beam(m, p2, p3, t_tan, 0.018, 0.010, 0.0020, iron)
	}

	// --- Pass-4 Zenith Forged Brass Fire Tongs (13x40 Chased Grip Bands & 5-Toothed Forged Pinch Jaws!) ---
	{
		t_orig := Vec3{0.40, bz.y + 0.006, -0.34}
		t_yaw: f32 = 0.22
		add_stall_contact_rim(m, t_orig + rot_y({0, -0.004, 0.10}, t_yaw), 0.020, 0.105, t_yaw, 0.008, ao_in, ao_out, true)

		sp_pts: [25]Vec3
		sp_rad: [25]f32
		for i in 0 ..= 24 {
			a := math.PI * f32(i) / 24.0
			sp_pts[i] = t_orig + rot_y({math.cos(a) * 0.015, 0, -math.sin(a) * 0.016}, t_yaw)
			sp_rad[i] = 0.0040 + 0.0004 * math.sin(a)
		}
		add_tube_path(m, sp_pts[:], sp_rad[:], 16, brass, false)

		arm_prof := [6][3]f32{
			{0.000, 0.015, 0.000}, {0.045, 0.013, 0.000}, {0.105, 0.010, 0.001},
			{0.160, 0.014, 0.001}, {0.190, 0.016, 0.000}, {0.208, 0.009, 0.000},
		}
		arm_rads := [6]f32{0.0040, 0.0038, 0.0034, 0.0036, 0.0046, 0.0038}
		gb_dz := [13]f32{-1.72, -1.55, -1.36, -1.14, -0.92, -0.48, 0.0, 0.48, 0.92, 1.14, 1.36, 1.55, 1.72}
		gb_R  := [13]f32{ 4.70,  4.88,  5.08,  5.24,  5.29,  5.08, 5.00, 5.08, 5.29, 5.24, 5.08, 4.88, 4.70}
		tooth_lut := [4]f32{0.0, 0.42, 1.0, 0.24}

		for s in ([2]f32{-1.0, 1.0}) {
			pts: [21]Vec3
			rads: [21]f32
			for span in 0 ..< 5 {
				for sub in 0 ..< 4 {
					t := f32(sub) / 4.0
					idx := span * 4 + sub
					p_loc := Vec3{
						s * lerp_f32(arm_prof[span][1], arm_prof[span + 1][1], t),
						lerp_f32(arm_prof[span][2], arm_prof[span + 1][2], t),
						lerp_f32(arm_prof[span][0], arm_prof[span + 1][0], t),
					}
					pts[idx] = t_orig + rot_y(p_loc, t_yaw)
					rads[idx] = lerp_f32(arm_rads[span], arm_rads[span + 1], t)
				}
			}
			pts[20] = t_orig + rot_y({s * arm_prof[5][1], arm_prof[5][2], arm_prof[5][0]}, t_yaw)
			rads[20] = arm_rads[5]
			add_tube_path(m, pts[:13], rads[:13], 12, brass, false)
			add_tube_path(m, pts[12:], rads[12:], 12, jaw_dark, true)

			// 5 Chased 25 x 64 scalloped/knurled brass grip bands per arm (Pass-5 Singularity!)
			for gi in 0 ..< 5 {
				gz := 0.030 + f32(gi) * 0.0075
				gx := s * lerp_f32(0.015, 0.013, min(gz / 0.045, f32(1.0)))
				add_cylinder_between(
					m,
					t_orig + rot_y({gx, 0, gz - 0.0014}, t_yaw),
					t_orig + rot_y({gx, 0, gz + 0.0014}, t_yaw),
					0.0049, 0.0049, 12, brass_hi,
				)
				GB_S :: 64
				GB_K :: 25
				gpos := make([]Vec3, GB_K * GB_S, context.temp_allocator)
				gref := make([]Vec3, GB_K * GB_S, context.temp_allocator)
				gcol := make([]Vec4, GB_K * GB_S, context.temp_allocator)
				for k in 0 ..< GB_K {
					t_k := f32(k) / 24.0
					d_k := 2.0 * t_k - 1.0
					E_k := math.sin(math.PI * t_k)
					lo_i := min(k / 2, 11)
					fr_k := 12.0 * t_k - f32(lo_i)
					R_interp := lerp_f32(gb_R[lo_i], gb_R[lo_i + 1], fr_k)
					dz_interp := lerp_f32(gb_dz[lo_i], gb_dz[lo_i + 1], fr_k)
					gc := (k >= 11 && k <= 13) ? bronze : (((k >= 6 && k <= 8) || (k >= 16 && k <= 18)) ? brass_hi : brass)
					for j in 0 ..< GB_S {
						a := math.TAU * f32(j) / f32(GB_S)
						r := 0.001 * R_interp + E_k * (0.000082 * math.cos(12.0 * a + 1.8 * d_k) + 0.000034 * math.cos(24.0 * a - 3.0 * d_k))
						idx := k * GB_S + j
						gpos[idx] = t_orig + rot_y({gx + r * math.cos(a), r * math.sin(a), gz + 0.001 * dz_interp}, t_yaw)
						gref[idx] = rot_y({math.cos(a), math.sin(a), 0}, t_yaw)
						gcol[idx] = gc
					}
				}
				z3_add_wrapped_grid(m, GB_S, GB_K - 1, gpos, gref, gcol, true, false)
			}

			// 49 x 20 Curved Forged Pinch Jaws with 5 Inward-Facing Gripping Teeth + Flat Tip Cap!
			{
				A_h := Vec3{s * 0.0132, 0.0,     0.196}
				B_h := Vec3{s * 0.0094, 0.00035, 0.207}
				D_h := Vec3{s * 0.0046, 0.00065, 0.2074}
				JN :: 48
				JS :: 20
				jpos: [(JN + 1) * JS]Vec3
				jref: [(JN + 1) * JS]Vec3
				jcol: [(JN + 1) * JS]Vec4
				tip_d := Vec3{0, 0, 1}
				for i in 0 ..= JN {
					t := f32(i) / f32(JN)
					C_t := quad_bezier(A_h, B_h, D_h, t)
					D_t := (B_h - A_h) * (2.0 * (1.0 - t)) + (D_h - B_h) * (2.0 * t)
					U_t := norm_safe({-s * D_t.z, 0, s * D_t.x}, {-s, 0, 0})
					V_t := norm_safe(vec3_cross(D_t, U_t), {0, 1, 0})
					if i == JN { tip_d = norm_safe(rot_y(D_t, t_yaw), {0, 0, 1}) }
					tooth: f32 = (i >= 24 && i <= 44) ? tooth_lut[(i - 24) % 4] : 0.0
					r_base := 0.00315 - 0.00155 * t + 0.00018 * math.sin(math.PI * t)
					base_c := (i < 36) ? jaw_dark : bronze
					for j in 0 ..< JS {
						a := math.TAU * f32(j) / f32(JS)
						ca, sa := math.cos(a), math.sin(a)
						h_in := max(f32(0.0), ca)
						bump := 0.00038 * tooth * h_in * h_in
						off := U_t * (ca * (r_base + bump)) + V_t * (sa * r_base * 0.88)
						idx := i * JS + j
						jpos[idx] = t_orig + rot_y(C_t + off, t_yaw)
						jref[idx] = norm_safe(rot_y(off, t_yaw), Y)
						jcol[idx] = (tooth > 0.5 && h_in > 0.65) ? bronze_hi : base_c
					}
				}
				z3_add_wrapped_grid(m, JS, JN, jpos[:], jref[:], jcol[:], true, false)
				// Flat terminal cap with single center vertex & duplicated rim
				c_tip := t_orig + rot_y(D_h, t_yaw)
				ct_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{c_tip, tip_d, bronze, {0.5, 1.0}})
				trim := u32(len(m.verts))
				for j in 0 ..< JS {
					append(&m.verts, Vertex3D{jpos[JN * JS + j], tip_d, bronze, {0.5, 1.0}})
				}
				for j in 0 ..< JS {
					jn := (j + 1) % JS
					z3_append_tri_idx(m, ct_i, trim + u32(j), trim + u32(jn))
				}
			}
		}
	}

	// --- Pass-4 Zenith Stitched Woven Palm-Leaf Charcoal Bellows Fan (96x48 Pleated Blade + 13 Ribs + Silk Wrist Tassel!) ---
	{
		f_orig := Vec3{0.05, bz.y + 0.006, -0.35}
		f_yaw: f32 = 0.62
		add_stall_contact_rim(m, f_orig + rot_y({0, -0.004, 0.145}, f_yaw), 0.062, 0.072, f_yaw, 0.010, ao_in, ao_out, false)

		add_cylinder_between(m, f_orig, f_orig + rot_y({0, 0.001, 0.118}, f_yaw), 0.0060, 0.0044, 14, bamboo)
		for bi in 0 ..< 6 {
			bz0 := 0.064 + f32(bi) * 0.0044
			add_cylinder_between(
				m,
				f_orig + rot_y({0, 0.0005, bz0}, f_yaw),
				f_orig + rot_y({0, 0.0005, bz0 + 0.0026}, f_yaw),
				0.0056, 0.0056, 12, cinnabar,
			)
		}

		fan_pt :: proc(f_orig: Vec3, f_yaw, u, v: f32) -> Vec3 {
			w := 0.010 + 0.056 * math.sin(math.PI * 0.84 * v)
			x := u * w
			z := 0.088 + 0.132 * v - 0.010 * u * u * v
			y := 0.0012 + 0.0028 * v + 0.0018 * u * u
			return f_orig + rot_y({x, y, z}, f_yaw)
		}
		fan_relief_h :: proc(u, v: f32) -> f32 {
			W := math.sin(12.0 * math.PI * u) * math.sin(15.0 * math.PI * v)
			E := math.sin(math.PI * v) * (1.0 - u * u)
			A := 16.0 * math.PI * u
			return 0.00038 * W + E * (0.00112 * math.cos(A) + 0.00024 * math.cos(2.0 * A))
		}

		// High-res 144 x 64 shared indexed pleated palm-leaf fan blade + closed contoured backing
		NU :: 144
		NV :: 64
		st := NU + 1
		top_pts := make([]Vec3, st * (NV + 1))
		top_ref := make([]Vec3, st * (NV + 1))
		top_col := make([]Vec4, st * (NV + 1))
		bot_pts := make([]Vec3, st * (NV + 1))
		defer delete(top_pts)
		defer delete(top_ref)
		defer delete(top_col)
		defer delete(bot_pts)
		for iv in 0 ..= NV {
			v := f32(iv) / f32(NV)
			for iu in 0 ..= NU {
				u := -1.0 + 2.0 * f32(iu) / f32(NU)
				W := math.sin(12.0 * math.PI * u) * math.sin(15.0 * math.PI * v)
				A := 16.0 * math.PI * u
				H := fan_relief_h(u, v)
				p := fan_pt(f_orig, f_yaw, u, v)
				idx := iv * st + iu
				top_pts[idx] = p + Vec3{0, H, 0}
				top_ref[idx] = Y
				top_col[idx] = tint_rgb(palm_dk, palm_lt, clamp(0.47 + 0.24 * W + 0.24 * math.cos(A) + 0.05 * math.cos(2.0 * A), f32(0.0), f32(1.0)))
				bot_pts[idx] = p + Vec3{0, 0.32 * H - 0.0022, 0}
			}
		}
		z3_add_conformal_grid(m, NU, NV, top_pts, top_ref, top_col)
		bstart := u32(len(m.verts))
		bcol := scale_rgb(palm_dk, 0.78)
		for iv in 0 ..= NV {
			for iu in 0 ..= NU {
				append(&m.verts, Vertex3D{bot_pts[iv * st + iu], {0, -1, 0}, bcol, {f32(iu) / f32(NU), f32(iv) / f32(NV)}})
			}
		}
		for iv in 0 ..< NV {
			for iu in 0 ..< NU {
				ba := bstart + u32(iv * st + iu); bb := ba + 1
				bc := bstart + u32((iv + 1) * st + iu + 1); bd := bc - 1
				z3_append_tri_idx(m, ba, bb, bc)
				z3_append_tri_idx(m, ba, bc, bd)
			}
		}

		// Bound dark cane outer rim core + twin split-bamboo perimeter rails + 48 curved cinnabar stitches!
		RIM_NV :: 20
		RIM_NU :: 16
		bamboo_lt_f := scale_rgb(bamboo, 1.15)
		for side in ([2]f32{-1.0, 1.0}) {
			rpts: [RIM_NV + 1]Vec3
			rrad: [RIM_NV + 1]f32
			for iv in 0 ..= RIM_NV {
				rpts[iv] = fan_pt(f_orig, f_yaw, side, f32(iv) / f32(RIM_NV))
				rrad[iv] = 0.0022
			}
			add_tube_path(m, rpts[:], rrad[:], 8, rim_cane, true)
			// Twin split-bamboo perimeter rails along side edge (48 spans x 8 sides)
			for rs_s in ([2]f32{-1.0, 1.0}) {
				sb_pts: [49]Vec3
				sb_rad: [49]f32
				for k in 0 ..= 48 {
					vf := f32(k) / 48.0
					p0 := fan_pt(f_orig, f_yaw, side, max(vf - 0.01, f32(0.0)))
					p1 := fan_pt(f_orig, f_yaw, side, min(vf + 0.01, f32(1.0)))
					B_r := norm_safe(vec3_cross(Y, p1 - p0), {1, 0, 0})
					sb_pts[k] = fan_pt(f_orig, f_yaw, side, vf) + Y * 0.00165 + B_r * (rs_s * 0.00112)
					sb_rad[k] = 0.00067
				}
				add_tube_apex(m, sb_pts[:], sb_rad[:], 8, (rs_s < 0) ? bamboo : bamboo_lt_f, true, true, false)
			}
			// 18 Curved cinnabar binding stitches per side edge!
			for st_i in 0 ..< 18 {
				vm := (f32(st_i) + 0.5) / 18.0
				cpts: [11]Vec3
				crad: [11]f32
				for k in 0 ..= 10 {
					tk := f32(k) / 10.0
					uk := lerp_f32(side, 0.90 * side, tk)
					H_s := fan_relief_h(uk, vm)
					cpts[k] = fan_pt(f_orig, f_yaw, uk, vm) + Y * (H_s + 0.00135 + 0.00115 * math.cos(0.5 * math.PI * tk) + 0.00065 * math.sin(math.PI * tk))
					crad[k] = 0.00046
				}
				add_tube_apex(m, cpts[:], crad[:], 6, cinnabar, true, true, false)
			}
		}
		tpts: [RIM_NU + 1]Vec3
		trad: [RIM_NU + 1]f32
		for iu in 0 ..= RIM_NU {
			tpts[iu] = fan_pt(f_orig, f_yaw, -1.0 + 2.0 * f32(iu) / f32(RIM_NU), 1.0)
			trad[iu] = 0.0022
		}
		add_tube_path(m, tpts[:], trad[:], 8, rim_cane, true)
		for rs_s in ([2]f32{-1.0, 1.0}) {
			sb_pts: [41]Vec3
			sb_rad: [41]f32
			for k in 0 ..= 40 {
				uf := -1.0 + 2.0 * f32(k) / 40.0
				p0 := fan_pt(f_orig, f_yaw, max(uf - 0.02, f32(-1.0)), 1.0)
				p1 := fan_pt(f_orig, f_yaw, min(uf + 0.02, f32(1.0)), 1.0)
				B_r := norm_safe(vec3_cross(Y, p1 - p0), {0, 0, 1})
				sb_pts[k] = fan_pt(f_orig, f_yaw, uf, 1.0) + Y * 0.00165 + B_r * (rs_s * 0.00112)
				sb_rad[k] = 0.00067
			}
			add_tube_apex(m, sb_pts[:], sb_rad[:], 8, (rs_s < 0) ? bamboo : bamboo_lt_f, true, true, false)
		}
		for st_i in 0 ..< 12 {
			um := -1.0 + 2.0 * (f32(st_i) + 0.5) / 12.0
			cpts: [11]Vec3
			crad: [11]f32
			for k in 0 ..= 10 {
				tk := f32(k) / 10.0
				vk := lerp_f32(1.0, 0.94, tk)
				H_s := fan_relief_h(um, vk)
				cpts[k] = fan_pt(f_orig, f_yaw, um, vk) + Y * (H_s + 0.00135 + 0.00115 * math.cos(0.5 * math.PI * tk) + 0.00065 * math.sin(math.PI * tk))
				crad[k] = 0.00046
			}
			add_tube_apex(m, cpts[:], crad[:], 6, cinnabar, true, true, false)
		}

		// 13 Radiating Curved Palm-Rib Veins (49 samples x 10 sides each, seated cleanly on pleated blade!)
		for j in -6 ..= 6 {
			q := f32(j) / 6.0
			vpts: [49]Vec3
			vrad: [49]f32
			for i in 0 ..= 48 {
				t := f32(i) / 48.0
				v_f := 0.075 + 0.885 * t
				u_f := q * (0.24 + 0.62 * t + 0.075 * math.sin(math.PI * t))
				H := fan_relief_h(u_f, v_f)
				r_v := 0.00061 - 0.00034 * t
				vpts[i] = fan_pt(f_orig, f_yaw, u_f, v_f) + Vec3{0, H + 0.65 * r_v, 0}
				vrad[i] = r_v
			}
			vcol := (j == 0) ? palm_lt : tint_rgb(palm_dk, palm_lt, 0.82)
			add_tube_apex(m, vpts[:], vrad[:], 10, vcol, true, true, false)
		}

		// 6 Split-Frame Cane Binding Rails (49 samples x 10 sides each)
		inner_cane := Vec4{0.29, 0.16, 0.065, MAT_BAMBOO}
		rail_cols := [3]Vec4{rim_cane, bamboo, inner_cane}
		for side in ([2]f32{-1.0, 1.0}) {
			for k in 0 ..< 3 {
				spts: [49]Vec3
				srad: [49]f32
				u_f := side * (0.966 - 0.035 * f32(k))
				dy_s := 0.00148 - 0.00021 * f32(k)
				r_s := 0.00068 - 0.00009 * f32(k)
				for i in 0 ..= 48 {
					v_f := 0.045 + 0.91 * f32(i) / 48.0
					spts[i] = fan_pt(f_orig, f_yaw, u_f, v_f) + Vec3{0, dy_s, 0}
					srad[i] = r_s
				}
				add_tube_apex(m, spts[:], srad[:], 10, rail_cols[k], true, true, false)
			}
		}

		// 64 x 12 Cinnabar Silk Wrist Loop + 13 x 16 Spindle Tassel Knot + 9-Strand Flowing Fringe!
		{
			wpts: [64]Vec3
			wrad: [64]f32
			for i in 0 ..< 64 {
				a := math.TAU * f32(i) / 64.0
				L := Vec3{0.0105 * math.sin(a), 0.0012 + 0.0006 * math.sin(2.0 * a), 0.014 + 0.012 * math.cos(a)}
				wpts[i] = f_orig + rot_y(L, f_yaw)
				wrad[i] = 0.00082 + 0.000055 * math.cos(12.0 * a)
			}
			add_tube_apex(m, wpts[:], wrad[:], 12, cinnabar, false, false, true)

			kpts: [13]Vec3
			krad: [13]f32
			for i in 0 ..= 12 {
				t := f32(i) / 12.0
				kpts[i] = f_orig + rot_y({0.0105, 0.0012, 0.014 + 0.004 * t}, f_yaw)
				krad[i] = 0.00090 + 0.00062 * math.sin(math.PI * t)
			}
			add_tube_apex(m, kpts[:], krad[:], 16, cinnabar, true, true, false)

			cinn_dk := Vec4{0.48, 0.065, 0.035, MAT_MATTE}
			for j in 0 ..< 9 {
				b := math.TAU * f32(j) / 9.0
				fr_pts: [17]Vec3
				fr_rad: [17]f32
				for i in 0 ..= 16 {
					t := f32(i) / 16.0
					d_fr := 0.00062 + 0.00195 * t
					loc := Vec3{
						0.0105 + d_fr * math.cos(b) + 0.0012 * t * t,
						0.0012 + 0.42 * d_fr * math.sin(b) - 0.0016 * t,
						0.0175 + (0.011 + 0.001 * math.cos(3.0 * b)) * t,
					}
					fr_pts[i] = f_orig + rot_y(loc, f_yaw)
					fr_rad[i] = 0.00024 - 0.000095 * t
				}
				add_tube_apex(m, fr_pts[:], fr_rad[:], 8, (j % 2 == 0) ? cinnabar : cinn_dk, true, true, false)
			}
		}
	}
}

// Pass-4 Zenith 48-Segment Museum Cast-Iron Tetsubin Kettle with 144 3-Tier Beveled Arare Hobnails,
// 768x18 Sharper Chased Cloud-Band Lid Relief w/ Gilt Borders, Dragon-Scale Shoulder Frieze,
// Cast Bronze/Iron Cloud-Scroll & Dragon-Head Bail Lugs Riveted Into Shoulder Escutcheons,
// 48-Seg Fluted Lotus-Bud Brass Finial, Hollow Flared-Lip Spout & Counter-Wound Braided Rattan Bail Grip!
// Preserves exact seat `k_base = {+0.58, cy + 0.245, 0.05}` and steam anchor `{+0.58, cy + 0.45, 0.05}`!
@(private="file")
add_tetsubin_kettle :: proc(m: ^Mesh_Data, k_base: Vec3) {
	iron    := Vec4{0.145, 0.155, 0.168, MAT_GLAZED}
	iron_hi := Vec4{0.210, 0.220, 0.228, MAT_GLAZED}
	bronze  := Vec4{0.58, 0.36, 0.15, MAT_GLAZED}
	brass   := Vec4{0.80, 0.62, 0.26, MAT_GLAZED}
	rattan  := Vec4{0.56, 0.38, 0.18, MAT_BAMBOO}
	bore    := Vec4{0.06, 0.05, 0.05, MAT_MATTE}
	X       := Vec3{1, 0, 0}
	Y       := Vec3{0, 1, 0}

	body_prof := [14][2]f32{
		{0.088, 0.000}, {0.106, 0.006}, {0.126, 0.016}, {0.146, 0.033},
		{0.158, 0.050}, {0.165, 0.072}, {0.168, 0.098}, {0.165, 0.120},
		{0.154, 0.148}, {0.136, 0.168}, {0.112, 0.186}, {0.088, 0.197},
		{0.076, 0.202}, {0.078, 0.212},
	}
	add_lathe_clean(m, k_base, body_prof[:], 48, iron, true, false)

	lid_prof := [7][2]f32{
		{0.079, 0.211}, {0.082, 0.214}, {0.078, 0.218}, {0.062, 0.224},
		{0.044, 0.229}, {0.024, 0.231}, {0.012, 0.232},
	}
	add_lathe_clean(m, k_base, lid_prof[:], 48, iron_hi, false, true)

	add_torus_y(m, k_base + Vec3{0, 0.050, 0}, 0.158, 0.0018, 64, 12, iron_hi)
	add_torus_y(m, k_base + Vec3{0, 0.216, 0}, 0.080, 0.0020, 80, 12, bronze)

	chase  := Vec4{0.256, 0.264, 0.272, MAT_GLAZED}
	recess := Vec4{0.126, 0.136, 0.148, MAT_GLAZED}
	gilt   := Vec4{0.695, 0.467, 0.218, MAT_GLAZED}
	chase_motif_dist :: proc(u, v, tw, th: f32) -> f32 {
		cloud := [10][2]f32{
			{0.04, 0.36}, {0.12, 0.36}, {0.12, 0.57}, {0.21, 0.57}, {0.21, 0.76},
			{0.34, 0.76}, {0.42, 0.61}, {0.42, 0.43}, {0.31, 0.43}, {0.31, 0.55},
		}
		keyf := [8][2]f32{
			{0.49, 0.24}, {0.94, 0.24}, {0.94, 0.76}, {0.54, 0.76},
			{0.54, 0.42}, {0.81, 0.42}, {0.81, 0.59}, {0.68, 0.59},
		}
		px, py := u * tw, v * th
		best: f32 = 1.0
		for i in 0 ..< 9 {
			best = min(best, z3_seg_dist_2d(px, py, cloud[i][0] * tw, cloud[i][1] * th, cloud[i + 1][0] * tw, cloud[i + 1][1] * th))
		}
		for i in 0 ..< 7 {
			best = min(best, z3_seg_dist_2d(px, py, keyf[i][0] * tw, keyf[i][1] * th, keyf[i + 1][0] * tw, keyf[i + 1][1] * th))
		}
		return best
	}

	// Pass-5 Singularity: Ultra-Crisp Chased Bronze/Gilt Cloud & Key-Fret Lid Relief Band (1024 x 24 wrapped grid!)
	{
		LN :: 1024
		LJ :: 24
		lpos := make([]Vec3, (LJ + 1) * LN)
		lref := make([]Vec3, (LJ + 1) * LN)
		lcol := make([]Vec4, (LJ + 1) * LN)
		defer delete(lpos)
		defer delete(lref)
		defer delete(lcol)
		bronze_dk := scale_rgb(bronze, 0.72)
		for j in 0 ..= LJ {
			v := f32(j) / f32(LJ)
			r := 0.0758 - 0.0116 * v
			y := 0.218 + 0.375 * (0.078 - r)
			b_dist := min(abs(v - 0.085), abs(v - 0.915)) * 0.012389
			for i in 0 ..< LN {
				a := math.TAU * f32(i) / f32(LN)
				u := f32(i % 64) / 64.0
				R := Vec3{math.cos(a), 0, math.sin(a)}
				N := norm_safe(Y + R * 0.375, Y)
				dm := chase_motif_dist(u, v, 0.027489, 0.012389)
				d := min(dm, b_dist)
				w := clamp((0.00102 - d) / 0.00068, f32(0.0), f32(1.0))
				h := 0.00014 + 0.00122 * w * w * (3.0 - 2.0 * w)
				idx := j * LN + i
				lpos[idx] = k_base + R * r + Y * y + N * h
				lref[idx] = N
				if b_dist <= dm && w > 0.76 {
					lcol[idx] = brass
				} else if w < 0.22 {
					lcol[idx] = recess
				} else if w < 0.67 {
					lcol[idx] = bronze_dk
				} else {
					lcol[idx] = gilt
				}
			}
		}
		z3_add_wrapped_grid(m, LN, LJ, lpos, lref, lcol, true, false)
		for i in 0 ..< LN {
			inext := (i + 1) % LN
			a := math.TAU * (f32(i) + 0.5) / f32(LN)
			R := Vec3{math.cos(a), 0, math.sin(a)}
			p0, p1 := lpos[i], lpos[inext]
			emit_quad_oriented(m, p0, p1, p1 - lref[inext] * 0.00055, p0 - lref[i] * 0.00055, R, iron_hi)
			q0, q1 := lpos[LJ * LN + i], lpos[LJ * LN + inext]
			emit_quad_oriented(m, q0, q0 - lref[LJ * LN + i] * 0.00055, q1 - lref[LJ * LN + inext] * 0.00055, q1, -R, iron_hi)
		}
	}

	// Raised Iron Forge-Mark Seal on +X Upper Shoulder (16 x 16 conformal grid + sunk edge skirts)
	{
		SN :: 16
		st := SN + 1
		spos := make([]Vec3, st * st, context.temp_allocator)
		sref := make([]Vec3, st * st, context.temp_allocator)
		scol := make([]Vec4, st * st, context.temp_allocator)
		for j in 0 ..= SN {
			s_v := 0.014 * (f32(j) / f32(SN) - 0.5)
			y := 0.177 + 0.8 * s_v
			r := 0.136 - (y - 0.168) * 1.3333333
			for i in 0 ..= SN {
				x := 0.014 * (f32(i) / f32(SN) - 0.5)
				a := x / 0.124
				R := Vec3{math.cos(a), 0, math.sin(a)}
				N := norm_safe(R * 0.6 + Y * 0.8, Y)
				d_b := abs(max(abs(x), abs(s_v)) - 0.0059)
				d_s := min(
					z3_seg_dist_2d(x, s_v, -0.003,  0.003, 0.003,  0.003),
					min(
						z3_seg_dist_2d(x, s_v,  0.000,  0.004, 0.000, -0.004),
						z3_seg_dist_2d(x, s_v, -0.003, -0.002, 0.003, -0.002),
					),
				)
				d := min(d_b, d_s)
				lift := clamp((0.00105 - d) / 0.00070, f32(0.0), f32(1.0))
				h := 0.00032 + 0.00086 * lift
				idx := j * st + i
				spos[idx] = k_base + R * r + Y * y + N * h
				sref[idx] = N
				scol[idx] = (lift > 0.35) ? iron_hi : recess
			}
		}
		z3_add_conformal_grid(m, SN, SN, spos, sref, scol)
		for k in 0 ..< SN {
			p0, p1 := spos[k], spos[k + 1]
			emit_quad_oriented(m, p0, p1, p1 - sref[k + 1] * 0.00075, p0 - sref[k] * 0.00075, {0.8, -0.6, 0}, recess)
			q0, q1 := spos[SN * st + k], spos[SN * st + k + 1]
			emit_quad_oriented(m, q0, q0 - sref[SN * st + k] * 0.00075, q1 - sref[SN * st + k + 1] * 0.00075, q1, {-0.8, 0.6, 0}, recess)
			l0, l1 := spos[k * st], spos[(k + 1) * st]
			emit_quad_oriented(m, l0, l0 - sref[k * st] * 0.00075, l1 - sref[(k + 1) * st] * 0.00075, l1, {0, 0, -1}, recess)
			r0, r1 := spos[k * st + SN], spos[(k + 1) * st + SN]
			emit_quad_oriented(m, r0, r1, r1 - sref[(k + 1) * st + SN] * 0.00075, r0 - sref[k * st + SN] * 0.00075, {0, 0, 1}, recess)
		}
	}

	// Pass-5 Singularity: 144 Sharp 4-Tier Micro-Beveled Cast-Iron Arare Hobnail Studs w/ Chased Collar Glint!
	stud_rows := [6][3]f32{
		{0.060, 0.161182,  0.318182}, {0.075, 0.165346,  0.115385}, {0.090, 0.167077,  0.115385},
		{0.105, 0.167045, -0.136364}, {0.120, 0.165000, -0.264610}, {0.135, 0.159107, -0.392857},
	}
	cos_facet :: f32(0.997858923)
	ar_S := [5]f32{1.0, 0.845, 0.760, 0.675, 0.290}
	ar_H := [5]f32{0.0, 0.00172, 0.00215, 0.00248, 0.00545}
	ar_base := [4]Vec4{iron_hi, chase, iron_hi, iron_hi}
	ar_mul  := [4]f32{0.83, 1.12, 0.94, 0.99}
	for row_i in 0 ..< 6 {
		ry := stud_rows[row_i][0]
		rr := stud_rows[row_i][1] * cos_facet - 0.0006
		sl := stud_rows[row_i][2]
		for j in 0 ..< 24 {
			a := (f32(j) + 0.5 * f32(row_i % 2)) * (math.TAU / 24.0)
			ca, sa := math.cos(a), math.sin(a)
			if row_i >= 2 && ca < -0.975 {
				a += (sa >= 0) ? f32(0.11) : f32(-0.11)
				ca, sa = math.cos(a), math.sin(a)
			}
			R := Vec3{ca, 0, sa}
			T := Vec3{-sa, 0, ca}
			U := vec3_norm(Y + R * sl)
			N := vec3_norm(R - Y * sl)

			c := k_base + Vec3{0, ry, 0} + R * rr
			apex := c + N * 0.0068
			P_st: [5][6]Vec3
			for k in 0 ..< 6 {
				b := f32(k) * (math.TAU / 6.0)
				E_st := U * (0.0056 * math.cos(b)) + T * (0.0064 * math.sin(b))
				for l in 0 ..< 5 {
					P_st[l][k] = c + E_st * ar_S[l] + N * ar_H[l]
				}
			}
			for k in 0 ..< 6 {
				kn := (k + 1) % 6
				f_sh := f32((row_i * 73 + j * 37 + k * 17) % 101) / 100.0
				bm := (f32(k) + 0.5) * (math.TAU / 6.0)
				rad_ref := norm_safe(N + (U * math.cos(bm) + T * math.sin(bm)) * 0.45, N)
				for l in 0 ..< 4 {
					emit_quad_oriented(m, P_st[l][k], P_st[l][kn], P_st[l + 1][kn], P_st[l + 1][k], rad_ref, scale_rgb(ar_base[l], ar_mul[l] + 0.09 * f_sh))
				}
				emit_tri_oriented(m, P_st[4][k], P_st[4][kn], apex, N, scale_rgb(chase, 0.91 + 0.08 * f_sh))
			}
		}
	}

	// Pass-5 Singularity: Chased Bronze/Gilt Nested Dragon-Scale Relief Shoulder Frieze (26 scales, clearing +/-Z lugs!)
	{
		bronze_sh := scale_rgb(bronze, 0.72)
		for j in 0 ..< 32 {
			a := f32(j) * (math.TAU / 32.0)
			R := Vec3{math.cos(a), 0, math.sin(a)}
			T := Vec3{-R.z, 0, R.x}
			if abs(R.z) > 0.965 { continue }
			c := k_base + Vec3{0, 0.159, 0} + R * 0.1432
			U := vec3_norm(Y - R * 0.90)
			N := vec3_norm(R + Y * 0.90)
			q := [6]Vec3{
				c - U * 0.012, c - T * 0.009 - U * 0.003, c - T * 0.010 + U * 0.006,
				c + U * 0.010, c + T * 0.010 + U * 0.006, c + T * 0.009 - U * 0.003,
			}
			A := c + N * 0.0042
			B, H, J_sc, K_sc: [6]Vec3
			for k in 0 ..< 6 {
				B[k]    = q[k] * 0.82 + A * 0.18 + N * 0.00032
				H[k]    = q[k] * 0.72 + A * 0.28 + N * 0.00038
				J_sc[k] = H[k] * 0.76 + A * 0.24 + N * 0.00024
				K_sc[k] = H[k] * 0.66 + A * 0.34 + N * 0.00031
			}
			for k in 0 ..< 6 {
				l := (k + 1) % 6
				emit_quad_oriented(m, q[k], q[l], B[l], B[k], N, scale_rgb(iron_hi, 0.91))
				emit_quad_oriented(m, B[k], B[l], H[l], H[k], N, chase)
				emit_quad_oriented(m, H[k], H[l], J_sc[l], J_sc[k], N, bronze_sh)
				emit_quad_oriented(m, J_sc[k], J_sc[l], K_sc[l], K_sc[k], N, gilt)
				emit_tri_oriented(m, K_sc[k], K_sc[l], A, N, scale_rgb(iron_hi, 0.86 + 0.06 * f32(k % 3)))
			}
		}
	}

	// 48-Segment Fluted Lotus-Bud Brass Finial (12 lotus ribs, crown y = 0.267)
	{
		fin_prof := [9][2]f32{
			{0.014, 0.230}, {0.017, 0.233}, {0.015, 0.236}, {0.009, 0.239},
			{0.010, 0.243}, {0.018, 0.249}, {0.021, 0.255}, {0.016, 0.261}, {0.007, 0.265},
		}
		FSEGS :: 48
		fn := len(fin_prof)
		fgrid := make([]Vec3, fn * FSEGS, context.temp_allocator)
		for ri in 0 ..< fn {
			r := fin_prof[ri][0]
			y := fin_prof[ri][1]
			flute_on := (y >= 0.243)
			for s in 0 ..< FSEGS {
				a := math.TAU * f32(s) / f32(FSEGS)
				rf := flute_on ? (r * (1.0 + 0.095 * math.cos(12.0 * a))) : r
				fgrid[ri * FSEGS + s] = k_base + Vec3{math.cos(a) * rf, y, math.sin(a) * rf}
			}
		}
		fstart := u32(len(m.verts))
		for ri in 0 ..< fn {
			r_lo := max(ri - 1, 0)
			r_hi := min(ri + 1, fn - 1)
			for s in 0 ..< FSEGS {
				sp := (s + FSEGS - 1) % FSEGS
				sn := (s + 1) % FSEGS
				dp_y := fgrid[r_hi * FSEGS + s] - fgrid[r_lo * FSEGS + s]
				dp_a := fgrid[ri * FSEGS + sn] - fgrid[ri * FSEGS + sp]
				n := norm_safe(vec3_cross(dp_y * 1000.0, dp_a * 1000.0))
				if mesh_dot(n, fgrid[ri * FSEGS + s] - (k_base + Vec3{0, fin_prof[ri][1], 0})) < 0 { n = -n }
				fc := (ri >= 5 && (s % 4 < 2)) ? scale_rgb(brass, 1.09) : brass
				append(&m.verts, Vertex3D{fgrid[ri * FSEGS + s], n, fc, {f32(s) / f32(FSEGS), f32(ri) / f32(fn - 1)}})
			}
		}
		fs := u32(FSEGS)
		for ri in 0 ..< fn - 1 {
			r0 := fstart + u32(ri) * fs
			r1 := fstart + u32(ri + 1) * fs
			for s in 0 ..< FSEGS {
				sn := (s + 1) % FSEGS
				z3_append_tri_idx(m, r0 + u32(s), r1 + u32(s), r1 + u32(sn))
				z3_append_tri_idx(m, r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
			}
		}
		pole_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{k_base + Vec3{0, 0.267, 0}, Y, scale_rgb(brass, 1.10), {0.5, 1.0}})
		top_r := fstart + u32(fn - 1) * fs
		for s in 0 ..< FSEGS {
			sn := (s + 1) % FSEGS
			z3_append_tri_idx(m, pole_i, top_r + u32(sn), top_r + u32(s))
		}
	}

	// Pass-4 Zenith: Intricately Cast Bronze/Iron Cloud-Scroll & Dragon-Head Bail Lugs (er) Riveted Into Shoulder!
	for sz in ([2]f32{-1.0, 1.0}) {
		Z_l := Vec3{0, 0, sz}
		N_l := norm_safe(Z_l + Y * 0.90, Z_l)
		U_l := norm_safe(Y - Z_l * 0.90, Y)
		C_e := k_base + Y * 0.157 + Z_l * 0.145

		// 1. 48-sector contoured shoulder escutcheon plate buried into shoulder wall (iron_hi face, bronze outer bevel!)
		{
			ES :: 48
			esc_rh := [5][2]f32{{1.0, -0.0024}, {1.0, 0.0003}, {0.94, 0.0013}, {0.81, 0.0019}, {0.58, 0.0022}}
			epos: [5 * ES]Vec3
			eref: [5 * ES]Vec3
			ecol: [5 * ES]Vec4
			for ri in 0 ..< 5 {
				rr, hh := esc_rh[ri][0], esc_rh[ri][1]
				ec := (ri <= 2) ? bronze : iron_hi
				for i in 0 ..< ES {
					a := math.TAU * f32(i) / f32(ES)
					ca, sa := math.cos(a), math.sin(a)
					idx := ri * ES + i
					epos[idx] = C_e + X * (0.023 * ca * rr) + U_l * (0.012 * sa * rr) + N_l * hh
					eref[idx] = (ri == 0) ? norm_safe(X * ca + U_l * sa, N_l) : norm_safe(N_l + (X * ca + U_l * sa) * (0.4 * (1.0 - f32(ri) * 0.2)), N_l)
					ecol[idx] = ec
				}
			}
			z3_add_wrapped_grid(m, ES, 4, epos[:], eref[:], ecol[:], true, false)
			c_top := C_e + N_l * 0.0024
			for i in 0 ..< ES {
				inext := (i + 1) % ES
				emit_tri_oriented(m, c_top, epos[4 * ES + i], epos[4 * ES + inext], N_l, iron_hi)
			}
		}

		// 2. Paired cast-bronze cloud-scroll volutes (40 x 8 per side) + 4 domed 16-sided brass rivets per lug!
		for s_c in ([2]f32{-1.0, 1.0}) {
			cpts: [41]Vec3
			crad: [41]f32
			for i in 0 ..= 40 {
				t := f32(i) / 40.0
				a := 2.75 * math.PI * t
				r := 0.0052 - 0.0042 * t
				cpts[i] = C_e + X * (s_c * (0.012 + r * math.cos(a))) + U_l * (0.0008 + r * math.sin(a)) + N_l * (0.0022 + 0.00035 * t)
				crad[i] = 0.00083 - 0.00039 * t
			}
			add_tube_apex(m, cpts[:], crad[:], 8, bronze, true, true, false)

			for q_r in ([2]f32{-1.0, 1.0}) {
				B_rv := C_e + X * (s_c * 0.016) + U_l * (q_r * 0.0042) + N_l * 0.00145
				rv_rh := [4][2]f32{{0.0021, -0.0007}, {0.0021, 0.0003}, {0.00175, 0.0010}, {0.00095, 0.00155}}
				RS :: 16
				rpos: [4 * RS]Vec3
				rref: [4 * RS]Vec3
				rcol: [4 * RS]Vec4
				for ri in 0 ..< 4 {
					rr, hh := rv_rh[ri][0], rv_rh[ri][1]
					for i in 0 ..< RS {
						a := math.TAU * f32(i) / f32(RS)
						R_rv := X * math.cos(a) + U_l * math.sin(a)
						idx := ri * RS + i
						rpos[idx] = B_rv + R_rv * rr + N_l * hh
						rref[idx] = norm_safe(R_rv + N_l * (0.35 * f32(ri)), N_l)
						rcol[idx] = brass
					}
				}
				z3_add_wrapped_grid(m, RS, 3, rpos[:], rref[:], rcol[:], true, false)
				rv_pole := B_rv + N_l * 0.00175
				for i in 0 ..< RS {
					inext := (i + 1) % RS
					emit_tri_oriented(m, rv_pole, rpos[3 * RS + i], rpos[3 * RS + inext], N_l, scale_rgb(brass, 1.08))
				}
			}
		}

		// 3. 30-Interval Catmull-Rom x 20-Side Dragon Ear Sweep + Head + Horns + Whiskers + Nostrils + Cheek Scales!
		ear_ctrl := [6]Vec3{
			k_base + Vec3{-0.019, 0.148, sz * 0.137},
			k_base + Vec3{-0.013, 0.161, sz * 0.143},
			k_base + Vec3{ 0.000, 0.170, sz * 0.147},
			k_base + Vec3{ 0.014, 0.168, sz * 0.145},
			k_base + Vec3{ 0.022, 0.160, sz * 0.140},
			k_base + Vec3{ 0.017, 0.153, sz * 0.137},
		}
		ear_rc := [6]f32{0.008, 0.010, 0.012, 0.0095, 0.006, 0.0035}
		e_pts: [31]Vec3
		e_rad: [31]f32
		for i in 0 ..= 30 {
			ft := f32(i) / 6.0 // 5 spans x 6 subdivs = 30 intervals
			k0 := min(int(ft), 4)
			t := ft - f32(k0)
			p0 := ear_ctrl[max(k0 - 1, 0)]
			p1 := ear_ctrl[k0]
			p2 := ear_ctrl[k0 + 1]
			p3 := ear_ctrl[min(k0 + 2, 5)]
			t2 := t * t
			t3 := t2 * t
			e_pts[i] = (p1 * 2.0 + (p2 - p0) * t + (p0 * 2.0 - p1 * 5.0 + p2 * 4.0 - p3) * t2 + (-p0 + p1 * 3.0 - p2 * 3.0 + p3) * t3) * 0.5
			e_rad[i] = lerp_f32(ear_rc[k0], ear_rc[k0 + 1], t)
		}
		add_tube_apex(m, e_pts[:], e_rad[:], 20, bronze, true, true, false)

		add_ellipsoid_clean(m, k_base + Vec3{0.013, 0.165, sz * 0.148}, {0.012, 0.0075, 0.0075}, 0, 8, 14, bronze)
		add_sphere_clean(m, k_base + Vec3{0.011, 0.169, sz * 0.154}, 0.0028, 6, 10, brass)
		for q_n in ([2]f32{-1.0, 1.0}) {
			add_ellipsoid_clean(m, k_base + Vec3{0.021, 0.166 + q_n * 0.0017, sz * 0.151}, {0.0012, 0.00085, 0.0010}, 0, 6, 10, bore)
		}
		horn_pts := [3]Vec3{
			k_base + Vec3{-0.005, 0.172, sz * 0.147},
			k_base + Vec3{-0.011, 0.180, sz * 0.149},
			k_base + Vec3{-0.018, 0.184, sz * 0.146},
		}
		horn_rad := [3]f32{0.0042, 0.0028, 0.0012}
		add_tube_path(m, horn_pts[:], horn_rad[:], 10, brass, true)
		w_pts: [13]Vec3
		w_rad: [13]f32
		for i in 0 ..= 12 {
			t := f32(i) / 12.0
			w_pts[i] = k_base + cubic_bezier(
				{0.019, 0.165, sz * 0.152}, {0.032, 0.169, sz * 0.158},
				{0.037, 0.155, sz * 0.159}, {0.043, 0.160, sz * 0.155}, t,
			)
			w_rad[i] = 0.00165 - 0.00110 * t
		}
		add_tube_path(m, w_pts[:], w_rad[:], 8, bronze, true)

		hex_xy := [6][2]f32{
			{-0.0030, 0.0}, {-0.0018, 0.0022}, {0.0010, 0.0024},
			{ 0.0032, 0.0}, { 0.0010, -0.0024}, {-0.0018, -0.0022},
		}
		N_ck := Vec3{0, 0, sz}
		for ci in 0 ..< 3 {
			ctr := k_base + Vec3{0.006 + 0.004 * f32(ci), 0.164, sz * 0.155}
			A_ck := ctr + N_ck * 0.0011
			q_ck, B_ck, H_ck: [6]Vec3
			for k in 0 ..< 6 {
				q_ck[k] = ctr + Vec3{hex_xy[k][0], hex_xy[k][1], 0} - N_ck * 0.0016
				B_ck[k] = q_ck[k] * 0.82 + A_ck * 0.18 + N_ck * 0.00010
				H_ck[k] = q_ck[k] * 0.72 + A_ck * 0.28 + N_ck * 0.00013
			}
			for k in 0 ..< 6 {
				l := (k + 1) % 6
				emit_quad_oriented(m, q_ck[k], q_ck[l], B_ck[l], B_ck[k], N_ck, bronze)
				emit_quad_oriented(m, B_ck[k], B_ck[l], H_ck[l], H_ck[k], N_ck, gilt)
				emit_tri_oriented(m, H_ck[k], H_ck[l], A_ck, N_ck, scale_rgb(bronze, 1.05))
			}
		}
	}

	// Gracefully curved 32-interval hollow tapered cast-iron spout pointing inward (-X)
	{
		SP_N :: 32
		sp_pts: [SP_N + 1]Vec3
		sp_rad: [SP_N + 1]f32
		for i in 0 ..= SP_N {
			t := f32(i) / f32(SP_N)
			sp_pts[i] = k_base + cubic_bezier({-0.135, 0.105, 0}, {-0.190, 0.119, 0}, {-0.226, 0.167, 0}, {-0.258, 0.208, 0}, t)
			sp_rad[i] = 0.0105 + 0.016 * (1.0 - t) * (1.0 - t) + 0.0018 * math.sin(math.PI * t)
		}
		add_tube_path(m, sp_pts[:], sp_rad[:], 20, iron, false)

		// Pass-5 Singularity: Chased Bronze Dragon-Scale & Cloud Spout Root Collar (384 x 20 wrapped grid + sunk skirts!)
		{
			CN :: 384
			CJ :: 20
			cpos := make([]Vec3, (CJ + 1) * CN, context.temp_allocator)
			cref := make([]Vec3, (CJ + 1) * CN, context.temp_allocator)
			ccol := make([]Vec4, (CJ + 1) * CN, context.temp_allocator)
			p0 := Vec3{-0.135, 0.105, 0}
			p1 := Vec3{-0.190, 0.119, 0}
			p2 := Vec3{-0.226, 0.167, 0}
			p3 := Vec3{-0.258, 0.208, 0}
			U_c := Vec3{0, 0, 1}
			bronze_mid := scale_rgb(bronze, 0.76)
			for j in 0 ..= CJ {
				v := f32(j) / f32(CJ)
				t := 0.3125 + 0.09375 * v
				s_t := 1.0 - t
				C := k_base + cubic_bezier(p0, p1, p2, p3, t)
				D := norm_safe((p1 - p0) * (3.0 * s_t * s_t) + (p2 - p1) * (6.0 * s_t * t) + (p3 - p2) * (3.0 * t * t), {-1, 0, 0})
				V_c := vec3_cross(D, U_c)
				b_r := 0.0105 + 0.016 * s_t * s_t + 0.0018 * math.sin(math.PI * t)
				b_dist := min(abs(v - 0.10), abs(v - 0.90)) * 0.0140
				for i in 0 ..< CN {
					a := math.TAU * f32(i) / f32(CN)
					u := f32(i % 48) / 48.0
					x_s := 2.0 * u - 1.0
					W := U_c * math.cos(a) + V_c * math.sin(a)
					dm := chase_motif_dist(u, v, 0.0149, 0.0140)
					ds := abs(v - (0.31 + 0.38 * (1.0 - x_s * x_s))) * 0.0140
					d := min(min(dm, ds), b_dist)
					w := clamp((0.00088 - d) / 0.00059, f32(0.0), f32(1.0))
					h := 0.00045 + 0.00068 * w * w * (3.0 - 2.0 * w)
					idx := j * CN + i
					cpos[idx] = C + W * (b_r + h)
					cref[idx] = W
					if b_dist <= dm && b_dist <= ds && w > 0.72 {
						ccol[idx] = gilt
					} else if w < 0.22 {
						ccol[idx] = recess
					} else if w < 0.78 {
						ccol[idx] = bronze_mid
					} else {
						ccol[idx] = bronze
					}
				}
			}
			z3_add_wrapped_grid(m, CN, CJ, cpos, cref, ccol, true, false)
			for end_j in ([2]int{0, CJ}) {
				v := f32(end_j) / f32(CJ)
				t := 0.3125 + 0.09375 * v
				s_t := 1.0 - t
				C := k_base + cubic_bezier(p0, p1, p2, p3, t)
				D := norm_safe((p1 - p0) * (3.0 * s_t * s_t) + (p2 - p1) * (6.0 * s_t * t) + (p3 - p2) * (3.0 * t * t), {-1, 0, 0})
				b_r := 0.0105 + 0.016 * s_t * s_t + 0.0018 * math.sin(math.PI * t)
				ref_d := (end_j == 0) ? -D : D
				for i in 0 ..< CN {
					inext := (i + 1) % CN
					p_a := cpos[end_j * CN + i]
					p_b := cpos[end_j * CN + inext]
					s_a := C + cref[end_j * CN + i] * (b_r - 0.00055)
					s_b := C + cref[end_j * CN + inext] * (b_r - 0.00055)
					emit_quad_oriented(m, p_a, p_b, s_b, s_a, ref_d, iron_hi)
				}
			}
		}

		tip := sp_pts[SP_N]
		tip_dir := vec3_norm(sp_pts[SP_N] - sp_pts[SP_N - 1])
		U := Vec3{0, 0, 1}
		V := vec3_cross(tip_dir, U)
		lip_prof := [6][2]f32{
			{-0.0040, 0.0107}, {-0.0010, 0.0122}, {0.0020, 0.0115},
			{ 0.0024, 0.0090}, { 0.0010, 0.0076}, {-0.0120, 0.0076},
		}
		LSEG :: 24
		for ri in 0 ..< 5 {
			ax0, r0 := lip_prof[ri][0], lip_prof[ri][1]
			ax1, r1 := lip_prof[ri + 1][0], lip_prof[ri + 1][1]
			is_bore := (ri == 4)
			lcol := is_bore ? bore : bronze
			for s in 0 ..< LSEG {
				sn := (s + 1) % LSEG
				a0 := math.TAU * f32(s) / f32(LSEG)
				a1 := math.TAU * f32(sn) / f32(LSEG)
				d0 := U * math.cos(a0) + V * math.sin(a0)
				d1 := U * math.cos(a1) + V * math.sin(a1)
				dm := vec3_norm(d0 + d1)
				p00 := tip + tip_dir * ax0 + d0 * r0
				p10 := tip + tip_dir * ax0 + d1 * r0
				p11 := tip + tip_dir * ax1 + d1 * r1
				p01 := tip + tip_dir * ax1 + d0 * r1
				ref_n := is_bore ? -dm : (ri == 2 || ri == 3 ? tip_dir : dm)
				emit_quad_oriented(m, p00, p10, p11, p01, ref_n, lcol)
			}
		}
		bore_c := tip - tip_dir * 0.012
		for s in 0 ..< LSEG {
			sn := (s + 1) % LSEG
			a0 := math.TAU * f32(s) / f32(LSEG)
			a1 := math.TAU * f32(sn) / f32(LSEG)
			p0 := bore_c + (U * math.cos(a0) + V * math.sin(a0)) * 0.0076
			p1 := bore_c + (U * math.cos(a1) + V * math.sin(a1)) * 0.0076
			emit_tri_oriented(m, bore_c, p0, p1, tip_dir, bore)
		}
	}

	// Pass-4 Zenith: 48-Interval Wrought-Iron Bail Handle w/ Twin Counter-Wound Overlapping Braided Rattan Reeds!
	{
		BAIL_N :: 48
		b_pts: [BAIL_N + 1]Vec3
		b_rad: [BAIL_N + 1]f32
		for bi in 0 ..= BAIL_N {
			u := -1.0 + 2.0 * f32(bi) / f32(BAIL_N)
			ang := u * (math.PI * 0.5)
			b_pts[bi] = k_base + Vec3{0, 0.155 + math.cos(ang) * 0.188, math.sin(ang) * 0.145}
			b_rad[bi] = 0.0095
		}
		add_tube_path(m, b_pts[:], b_rad[:], 14, iron, true)

		// Two counter-wound overlapping braided rattan reed families (24 turns x 32 intervals/turn = 768 spans x 10 sides!)
		BRAID_S :: 768
		g_pts := make([]Vec3, BRAID_S + 1)
		g_rad := make([]f32, BRAID_S + 1)
		g_col := make([]Vec4, BRAID_S + 1)
		defer delete(g_pts)
		defer delete(g_rad)
		defer delete(g_col)
		for s_w in ([2]f32{-1.0, 1.0}) {
			for i in 0 ..= BRAID_S {
				t := f32(i) / f32(BRAID_S)
				a := (t - 0.5) * (math.PI / 3.0)
				H := k_base + Vec3{0, 0.155 + 0.188 * math.cos(a), 0.145 * math.sin(a)}
				D := norm_safe({0, 0.145 * math.cos(a), 0.188 * math.sin(a)}, Y)
				b := s_w * 24.0 * math.TAU * t
				W := X * math.cos(b) + D * math.sin(b)
				rho := 0.01008 + s_w * 0.00061 * math.cos(24.0 * math.TAU * t)
				g_pts[i] = H + W * rho
				g_rad[i] = 0.000652 + 0.000028 * math.cos(6.0 * b)
				g_col[i] = scale_rgb(rattan, 0.955 + 0.055 * s_w + 0.032 * math.sin(11.0 * b) + 0.014 * math.cos(6.0 * b))
			}
			z3_add_tube_colored(m, g_pts, g_rad, g_col, 10, true, true, false)
		}
		// Twin dark rattan end-binding collars sealing both ends of the braided grip!
		bind_c := scale_rgb(rattan, 0.82)
		for a_end in ([2]f32{-math.PI / 6.0, math.PI / 6.0}) {
			H := k_base + Vec3{0, 0.155 + 0.188 * math.cos(a_end), 0.145 * math.sin(a_end)}
			D := norm_safe({0, 0.145 * math.cos(a_end), 0.188 * math.sin(a_end)}, Y)
			eb_pts: [48]Vec3
			eb_rad: [48]f32
			for i in 0 ..< 48 {
				b := math.TAU * f32(i) / 48.0
				W := X * math.cos(b) + D * math.sin(b)
				eb_pts[i] = H + W * 0.01008
				eb_rad[i] = 0.00120
			}
			add_tube_apex(m, eb_pts[:], eb_rad[:], 8, bind_c, false, false, true)
		}
	}
}

// Pass-4 Zenith Gongfu Bamboo Tray (24-seg molded mitered frame w/ recessed mortise L-clasp pockets,
// shimmering 96x64 dark wet tea-catch reservoir, 15 rounded chamfered 24x32 bamboo slats, 6 glazed tea droplets)
// + 64-Segment Translucent-Thin Porcelain Cup (384x47 Song Shan-Shui panorama!) & 320-Seg Relief Lotus Saucer!
// Preserves exact tray {0, cy, 0.12}, cup_base {0, cy + 0.010, 0.12}, and PR #10 liquid disc clearance!
@(private="file")
add_gongfu_tray_and_hero_cup :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	tray_c    := Vec3{0.0, cy, 0.12}
	lacquer   := Vec4{0.085, 0.042, 0.030, MAT_GLAZED}
	wet_tea   := Vec4{0.047, 0.024, 0.016, MAT_GLAZED}
	bamboo    := Vec4{0.68, 0.49, 0.24, MAT_BAMBOO}
	bamboo_hi := Vec4{0.78, 0.60, 0.32, MAT_BAMBOO}
	brass     := Vec4{0.80, 0.56, 0.21, MAT_GLAZED}
	patina    := Vec4{0.34, 0.20, 0.07, MAT_GLAZED}
	porcelain := Vec4{0.935, 0.945, 0.905, MAT_GLAZED}
	lip_glow  := Vec4{0.975, 0.985, 0.960, MAT_GLAZED}
	lip_trans := Vec4{0.855, 0.961, 0.952, MAT_GLAZED}
	foot_raw  := Vec4{0.79, 0.80, 0.74, MAT_MATTE}
	cobalt    := Vec4{0.08, 0.20, 0.50, MAT_GLAZED}
	song_blue := Vec4{0.034, 0.146, 0.525, MAT_GLAZED}
	Y         := Vec3{0, 1, 0}

	// --- Gongfu Bamboo Tray (Cha Pan) ---
	add_stall_contact_rim(m, tray_c + Vec3{0, 0.002, 0}, 0.176, 0.126, 0, 0.016, ao_in, ao_out, true)

	// 1. Dark Wet Recessed Tea-Catch Reservoir (192x96 glossy amber rippled catch-basin + 576 skirt quads!)
	add_beveled_box(m, tray_c + Vec3{0, 0.00165, 0}, {0.320, 0.0033, 0.220}, 0, 0.0012, lacquer)
	add_beveled_box(m, tray_c + Vec3{0, 0.0079, 0.105}, {0.304, 0.0014, 0.006}, 0, 0.0005, patina)
	{
		WNX :: 192
		WNZ :: 96
		amber_ref := Vec4{0.46, 0.194, 0.049, MAT_GLAZED}
		st := WNX + 1
		w_start := u32(len(m.verts))
		for j in 0 ..= WNZ {
			v := f32(j) / f32(WNZ)
			z := 0.216 * (v - 0.5)
			for i in 0 ..= WNX {
				u := f32(i) / f32(WNX)
				x := 0.316 * (u - 0.5)
				ph := 91.0 * x + 43.0 * z
				q_r := 157.0 * x - 103.0 * z
				cz := math.cos(67.0 * z)
				sz := math.sin(67.0 * z)
				sp := math.sin(ph)
				cp := math.cos(ph)
				y := 0.00455 + 0.000075 * sp * cz + 0.000031 * math.sin(q_r)
				dy_dx := 0.000075 * 91.0 * cp * cz + 0.000031 * 157.0 * math.cos(q_r)
				dy_dz := 0.000075 * (43.0 * cp * cz - 67.0 * sp * sz) - 0.000031 * 103.0 * math.cos(q_r)
				n := norm_safe({-dy_dx, 1.0, -dy_dz}, Y)
				gap := 0.5 - 0.5 * math.cos(math.TAU * x / 0.0208)
				gl := 0.5 + 0.5 * math.cos(73.0 * x + 119.0 * z + 0.42 * math.sin(91.0 * z))
				gl2 := gl * gl
				vc := tint_rgb(wet_tea, amber_ref, 0.32 * gap * gap * gap * gl2 * gl2)
				append(&m.verts, Vertex3D{tray_c + Vec3{x, y, z}, n, vc, {u, v}})
			}
		}
		for j in 0 ..< WNZ {
			for i in 0 ..< WNX {
				a := w_start + u32(j * st + i); b := a + 1
				c := a + u32(st) + 1;           d := c - 1
				z3_append_tri_idx(m, a, d, c)
				z3_append_tri_idx(m, a, c, b)
			}
		}
		// Seal wet perimeter down to y = 0.0033 with 320 outward-facing skirt quads
		sk_c := scale_rgb(wet_tea, 0.72)
		for i in 0 ..< WNX {
			p0 := m.verts[w_start + u32(i)].pos
			p1 := m.verts[w_start + u32(i + 1)].pos
			emit_quad_oriented(m, {p0.x, tray_c.y + 0.0033, p0.z}, {p1.x, tray_c.y + 0.0033, p1.z}, p1, p0, {0, 0, -1}, sk_c)
			q0 := m.verts[w_start + u32(WNZ * st + i)].pos
			q1 := m.verts[w_start + u32(WNZ * st + i + 1)].pos
			emit_quad_oriented(m, {q0.x, tray_c.y + 0.0033, q0.z}, q0, q1, {q1.x, tray_c.y + 0.0033, q1.z}, {0, 0,  1}, sk_c)
		}
		for j in 0 ..< WNZ {
			p0 := m.verts[w_start + u32(j * st)].pos
			p1 := m.verts[w_start + u32((j + 1) * st)].pos
			emit_quad_oriented(m, {p0.x, tray_c.y + 0.0033, p0.z}, p0, p1, {p1.x, tray_c.y + 0.0033, p1.z}, {-1, 0, 0}, sk_c)
			q0 := m.verts[w_start + u32(j * st + WNX)].pos
			q1 := m.verts[w_start + u32((j + 1) * st + WNX)].pos
			emit_quad_oriented(m, {q0.x, tray_c.y + 0.0033, q0.z}, {q1.x, tray_c.y + 0.0033, q1.z}, q1, q0, { 1, 0, 0}, sk_c)
		}
	}
	// Two lacquer slat-support crossbars
	for z_cb in ([2]f32{-0.097, 0.091}) {
		add_beveled_box(m, tray_c + Vec3{0, 0.00525, z_cb}, {0.312, 0.0039, 0.006}, 0, 0.00055, lacquer)
	}

	// 2. 15 Rounded Chamfered Bamboo Drainage Slats (24 perimeter samples x 32 axial spans + 3 end-chamfer rings!)
	{
		SN_P  :: 24 // 4 corners x 6 points = 24 perimeter samples (5 intervals per quadrant + 4 straight edges!)
		S_AX  :: 32
		SL_R  :: 39 // 3 front chamfer + 33 axial + 3 rear chamfer rings = 39 rings (38 spans)
		perim_xy: [SN_P][2]f32
		perim_n:  [SN_P][2]f32
		quad_s := [4][2]f32{{1, 1}, {-1, 1}, {-1, -1}, {1, -1}}
		for q in 0 ..< 4 {
			a0 := f32(q) * (math.PI * 0.5)
			sx, sy := quad_s[q][0], quad_s[q][1]
			for k in 0 ..< 6 {
				a := a0 + (f32(k) / 5.0) * (math.PI * 0.5)
				ca, sa := math.cos(a), math.sin(a)
				idx := q * 6 + k
				perim_xy[idx] = {sx * 0.00745, sy * 0.00105}
				perim_n[idx]  = {ca, sa}
			}
		}

		for i in 0 ..< 15 {
			x0 := (f32(i) - 7.0) * 0.0208
			sl_base := scale_rgb(bamboo, 0.96 + 0.055 * math.sin(2.37 * f32(i)))
			r_start := u32(len(m.verts))
			for ri in 0 ..< SL_R {
				z_v, cr_d, nz_s: f32
				is_chamfer := false
				if ri < 3 {
					// Front (-Z) end chamfer: j = 3, 2, 1 (from outer chamfer edge inward to z = -0.1033)
					ang := math.PI * f32(3 - ri) / 6.0
					cr_d = 0.0007 * (1.0 - math.cos(ang))
					z_v  = -0.1033 - 0.0007 * math.sin(ang)
					nz_s = -math.sin(ang)
					is_chamfer = true
				} else if ri <= 3 + S_AX {
					z_v  = lerp_f32(-0.1033, 0.0973, f32(ri - 3) / f32(S_AX))
					cr_d = 0.0
					nz_s = 0.0
				} else {
					// Rear (+Z) end chamfer: j = 1, 2, 3
					ang := math.PI * f32(ri - (3 + S_AX)) / 6.0
					cr_d = 0.0007 * (1.0 - math.cos(ang))
					z_v  = 0.0973 + 0.0007 * math.sin(ang)
					nz_s = math.sin(ang)
					is_chamfer = true
				}
				c_nz := math.sqrt(max(f32(0.0), 1.0 - nz_s * nz_s))
				r_eff := 0.00135 - cr_d
				z_sh := 1.0 + 0.025 * math.sin(113.0 * z_v + 0.83 * f32(i))
				for p_i in 0 ..< SN_P {
					nx, ny := perim_n[p_i][0], perim_n[p_i][1]
					px := x0 + perim_xy[p_i][0] + nx * r_eff
					py := 0.0096 + perim_xy[p_i][1] + ny * r_eff
					n := norm_safe({c_nz * nx, c_nz * ny, nz_s}, {nx, ny, 0})
					vc := scale_rgb(sl_base, z_sh)
					if ny < -0.5 {
						vc = scale_rgb(vc, 0.69)
					} else if is_chamfer {
						vc = scale_rgb(vc, 1.09)
					}
					append(&m.verts, Vertex3D{tray_c + Vec3{px, py, z_v}, n, vc, {f32(p_i) / f32(SN_P), f32(ri) / f32(SL_R - 1)}})
				}
			}
			for ri in 0 ..< SL_R - 1 {
				r0 := r_start + u32(ri * SN_P)
				r1 := r0 + u32(SN_P)
				for p_i in 0 ..< SN_P {
					pn := (p_i + 1) % SN_P
					z3_append_tri_idx(m, r0 + u32(p_i), r0 + u32(pn), r1 + u32(pn))
					z3_append_tri_idx(m, r0 + u32(p_i), r1 + u32(pn), r1 + u32(p_i))
				}
			}
			// Flat +/-Z end cap fans (separate cap normals!)
			ec_f := tray_c + Vec3{x0, 0.0096, -0.1040}
			ec_b := tray_c + Vec3{x0, 0.0096,  0.0980}
			for p_i in 0 ..< SN_P {
				pn := (p_i + 1) % SN_P
				emit_tri_oriented(m, ec_f, m.verts[r_start + u32(pn)].pos, m.verts[r_start + u32(p_i)].pos, {0, 0, -1}, scale_rgb(sl_base, 0.85))
				last_r := r_start + u32((SL_R - 1) * SN_P)
				emit_tri_oriented(m, ec_b, m.verts[last_r + u32(p_i)].pos, m.verts[last_r + u32(pn)].pos, {0, 0,  1}, scale_rgb(sl_base, 0.85))
			}
		}
	}

	// 3. Six Gleaming Specular Tea-Droplet Beads Resting on Outer Bamboo Slats (20 x 7 glazed domes!)
	{
		Bead_Spec :: struct { slat_i: int, z, r: f32 }
		beads := [6]Bead_Spec{
			{ 1, 0.055, 0.00190}, { 2, 0.071, 0.00120}, { 3, 0.042, 0.00145},
			{11, 0.064, 0.00210}, {12, 0.038, 0.00135}, {13, 0.078, 0.00165},
		}
		bead_c := Vec4{0.53, 0.285, 0.105, MAT_GLAZED}
		bead_a := Vec4{0.93, 0.79, 0.54, MAT_GLAZED}
		BAZ :: 20
		BLA :: 7
		for bd in beads {
			x0 := (f32(bd.slat_i) - 7.0) * 0.0208
			C_b := tray_c + Vec3{x0, 0.0120, bd.z}
			apex_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{C_b + Vec3{0, 0.67 * bd.r, 0}, Y, bead_a, {0.5, 1.0}})
			r_s := u32(len(m.verts))
			for j in 1 ..= BLA {
				theta := math.PI * f32(j) / 14.0
				st_b, ct_b := math.sin(theta), math.cos(theta)
				bc := tint_rgb(bead_a, bead_c, smoothstep(0.0, 0.65, f32(j) / f32(BLA)))
				for k in 0 ..< BAZ {
					phi := math.TAU * f32(k) / f32(BAZ)
					cp, sp := math.cos(phi), math.sin(phi)
					P := C_b + Vec3{st_b * cp * bd.r, 0.67 * ct_b * bd.r, st_b * sp * bd.r}
					N := norm_safe({st_b * cp, ct_b / 0.67, st_b * sp}, Y)
					append(&m.verts, Vertex3D{P, N, bc, {f32(k) / f32(BAZ), 1.0 - f32(j) / f32(BLA)}})
				}
			}
			for k in 0 ..< BAZ {
				kn := (k + 1) % BAZ
				z3_append_tri_idx(m, apex_i, r_s + u32(kn), r_s + u32(k))
			}
			for j in 0 ..< BLA - 1 {
				r0 := r_s + u32(j * BAZ)
				r1 := r0 + u32(BAZ)
				for k in 0 ..< BAZ {
					kn := (k + 1) % BAZ
					z3_append_tri_idx(m, r0 + u32(k), r0 + u32(kn), r1 + u32(kn))
					z3_append_tri_idx(m, r0 + u32(k), r1 + u32(kn), r1 + u32(k))
				}
			}
		}
	}

	// 4. Pass-4 Zenith Molded 25-Point Mitered Bamboo Outer Frame Rails w/ Recessed Corner Clasp Pockets!
	{
		prof := [25][2]f32{
			{0.16000, 0.00000}, {0.17400, 0.00000}, {0.17600, 0.00200}, {0.17600, 0.00680},
			{0.17545, 0.00730}, {0.17545, 0.00810}, {0.17600, 0.00860}, {0.17600, 0.01450},
			{0.17580, 0.01530}, {0.17520, 0.01620}, {0.17430, 0.01680}, {0.17350, 0.01700},
			{0.17220, 0.01700}, {0.17180, 0.01655}, {0.17120, 0.01655}, {0.17080, 0.01700},
			{0.16520, 0.01700}, {0.16480, 0.01655}, {0.16420, 0.01655}, {0.16380, 0.01700},
			{0.16250, 0.01700}, {0.16130, 0.01665}, {0.16035, 0.01570}, {0.16000, 0.01450},
			{0.16000, 0.00000},
		}
		cx_s     := [4]f32{1, -1, -1, 1}
		cz_s     := [4]f32{1,  1, -1, -1}
		side_out := [4][2]f32{{0, 1}, {-1, 0}, {0, -1}, {1, 0}}
		rail_sp  := [4]int{96, 64, 96, 64}
		in_clasp_fp :: proc(ax, az: f32) -> bool {
			return (ax >= 0.146 && ax <= 0.173 && az >= 0.113 && az <= 0.123) ||
			       (ax >= 0.163 && ax <= 0.173 && az >= 0.097 && az <= 0.123)
		}

		for k in 0 ..< 4 {
			kn := (k + 1) % 4
			nsp := rail_sp[k]
			ox, oz := side_out[k][0], side_out[k][1]
			for j in 0 ..< 24 {
				r0, y0 := prof[j][0], prof[j][1]
				r1, y1 := prof[j + 1][0], prof[j + 1][1]
				dr, dy := r1 - r0, y1 - y0
				n_face := norm_safe({ox * dy, -dr, oz * dy}, {ox, 0, oz})
				is_groove := (j >= 3 && j <= 6) || (j >= 12 && j <= 14) || (j >= 16 && j <= 18)
				is_crown  := (j >= 9 && j <= 21) && !is_groove
				base_fc   := is_groove ? scale_rgb(bamboo, 0.61) : (is_crown ? bamboo_hi : bamboo)

				p0a := Vec3{cx_s[k] * r0,  y0, cz_s[k] * (r0 - 0.050)}
				p0b := Vec3{cx_s[kn] * r0, y0, cz_s[kn] * (r0 - 0.050)}
				p1a := Vec3{cx_s[k] * r1,  y1, cz_s[k] * (r1 - 0.050)}
				p1b := Vec3{cx_s[kn] * r1, y1, cz_s[kn] * (r1 - 0.050)}

				rs := u32(len(m.verts))
				for si in 0 ..= nsp {
					u := f32(si) / f32(nsp)
					qa := p0a * (1.0 - u) + p0b * u
					qb := p1a * (1.0 - u) + p1b * u
					// Recess covered rail crown into mortise pocket (y = 0.01625) so ZERO overlapping brass/wood top faces!
					if qa.y > 0.01625 && in_clasp_fp(abs(qa.x), abs(qa.z)) { qa.y = 0.01625 }
					if qb.y > 0.01625 && in_clasp_fp(abs(qb.x), abs(qb.z)) { qb.y = 0.01625 }
					vc := scale_rgb(base_fc, 0.96 + 0.032 * math.sin(37.0 * u + 1.7 * f32(k)))
					append(&m.verts, Vertex3D{tray_c + qa, n_face, vc, {u, 0}})
					append(&m.verts, Vertex3D{tray_c + qb, n_face, vc, {u, 1}})
				}
				for si in 0 ..< nsp {
					a0 := rs + u32(si * 2); a1 := a0 + 1
					b0 := a0 + 2;           b1 := a0 + 3
					z3_append_tri_idx(m, a0, a1, b1)
					z3_append_tri_idx(m, a0, b1, b0)
				}
			}
		}
	}

	// 5. Four Recessed Beveled Single-Solid Brass L-Clasps + 24-Seg Turned Rivets + Chased Spiral Filigree!
	rivet := [5][2]f32{{0.0019, 0.0}, {0.0018, 0.0005}, {0.0014, 0.0010}, {0.0008, 0.0013}, {0.0, 0.0014}}
	brass_bev := scale_rgb(brass, 1.17)
	l_poly := [6][2]f32{
		{0.146, 0.113}, {0.163, 0.113}, {0.163, 0.097},
		{0.173, 0.097}, {0.173, 0.123}, {0.146, 0.123},
	}
	// Exact inward inset directions for the 6 L-polygon vertices (concave corner at index 1 offsets by (+1, +1)!)
	l_in_dir := [6][2]f32{{1, 1}, {1, 1}, {1, 1}, {-1, 1}, {-1, -1}, {1, -1}}
	for s in ([2]f32{-1.0, 1.0}) {
		for t in ([2]f32{-1.0, 1.0}) {
			// Single beveled L-clasp solid from y = 0.01625 to y = 0.0188 with 3-interval top chamfer!
			ch_ins := [5]f32{0.0, 0.0, 0.00005, 0.00016, 0.00028}
			ch_y   := [5]f32{0.01625, 0.01852, 0.01866, 0.01876, 0.01880}
			l_rings: [5][6]Vec3
			for ri in 0 ..< 5 {
				ins, yy := ch_ins[ri], ch_y[ri]
				for k in 0 ..< 6 {
					l_rings[ri][k] = tray_c + Vec3{s * (l_poly[k][0] + l_in_dir[k][0] * ins), yy, t * (l_poly[k][1] + l_in_dir[k][1] * ins)}
				}
			}
			// Outward wall & 3-ring top chamfer quads
			out_2d := [6][2]f32{{0, -1}, {-1, 0}, {0, -1}, {1, 0}, {0, 1}, {-1, 0}}
			for ri in 0 ..< 4 {
				fc := (ri == 0) ? brass : brass_bev
				for k in 0 ..< 6 {
					kn := (k + 1) % 6
					ref := Vec3{s * out_2d[k][0], (ri == 0) ? f32(0.0) : f32(0.707), t * out_2d[k][1]}
					emit_quad_oriented(m, l_rings[ri][k], l_rings[ri][kn], l_rings[ri + 1][kn], l_rings[ri + 1][k], ref, fc)
				}
			}
			// Concave L-cap triangulated via exact ear-clipping (4 non-overlapping triangles, ZERO center-fan!)
			top_l := l_rings[4]
			emit_tri_oriented(m, top_l[0], top_l[1], top_l[5], Y, brass)
			emit_tri_oriented(m, top_l[1], top_l[4], top_l[5], Y, brass)
			emit_tri_oriented(m, top_l[1], top_l[2], top_l[4], Y, brass)
			emit_tri_oriented(m, top_l[2], top_l[3], top_l[4], Y, brass)

			// Chased patina grooves & 24-sector domed brass rivets
			add_box_clean(m, tray_c + Vec3{s * 0.157, 0.01895, t * 0.118}, {0.010, 0.0003, 0.0007}, patina)
			add_box_clean(m, tray_c + Vec3{s * 0.168, 0.01895, t * 0.112}, {0.0007, 0.0003, 0.012}, patina)
			for rv in ([2]Vec3{{s * 0.149, 0.0188, t * 0.118}, {s * 0.168, 0.0188, t * 0.101}}) {
				add_lathe_clean(m, tray_c + rv, rivet[:], 24, scale_rgb(brass, 1.15), false, false)
			}
			// Retained twin chased spiral filigree relief ribbons
			for ci in 0 ..< 2 {
				C_sp := (ci == 0) ? Vec2{0.157, 0.1204} : Vec2{0.1704, 0.111}
				SI :: 40
				SK :: 4
				st_s := SK + 1
				spos := make([]Vec3, (SI + 1) * st_s, context.temp_allocator)
				sref := make([]Vec3, (SI + 1) * st_s, context.temp_allocator)
				scol := make([]Vec4, (SI + 1) * st_s, context.temp_allocator)
				for i in 0 ..= SI {
					v := f32(i) / f32(SI)
					b := math.TAU * 1.35 * v
					r := 0.00165 - 0.00125 * v
					cb, sb := math.cos(b), math.sin(b)
					tx := -0.00125 * cb - r * math.TAU * 1.35 * sb
					ty := -0.00125 * sb + r * math.TAU * 1.35 * cb
					tl := math.sqrt(tx * tx + ty * ty)
					nx, ny := -ty / max(tl, 1e-6), tx / max(tl, 1e-6)
					sv := math.sin(math.PI * v)
					for k in 0 ..= SK {
						w := 0.5 * f32(k) - 1.0
						ox := r * cb + 0.000145 * w * nx
						oy := r * sb + 0.000145 * w * ny
						if ci == 1 { ox, oy = -oy, ox }
						qx := C_sp.x + ox
						qz := C_sp.y + oy
						y_r := 0.01878 + 0.00029 * (1.0 - w * w) * sv
						idx := i * st_s + k
						spos[idx] = tray_c + Vec3{s * qx, y_r, t * qz}
						sref[idx] = Y
						scol[idx] = (k == 0 || k == SK) ? patina : scale_rgb(brass, 1.16 - 0.12 * abs(w))
					}
				}
				z3_add_conformal_grid(m, SK, SI, spos, sref, scol)
			}
			// Pass-5 Singularity: Twin Chased Dragon-Scroll Brass Relief Ribbons (96 x 8) Along Both L-Clasp Arms!
			{
				DI :: 96; DK :: 8
				st_d := DK + 1
				dpos := make([]Vec3, (DI + 1) * st_d, context.temp_allocator)
				dref := make([]Vec3, (DI + 1) * st_d, context.temp_allocator)
				dcol := make([]Vec4, (DI + 1) * st_d, context.temp_allocator)
				brass_cr := scale_rgb(brass, 1.24)
				for arm in 0 ..< 2 {
					for i in 0 ..= DI {
						u := f32(i) / f32(DI)
						b := math.TAU * 2.25 * u
						e := math.sin(math.PI * u)
						A_d := 0.00112 * e
						D_d := A_d * math.sin(b)
						dx_d :: f32(0.010)
						dz_d := 0.00112 * math.PI * math.cos(math.PI * u) * math.sin(b) + A_d * math.TAU * 2.25 * math.cos(b)
						L_d := math.sqrt(dx_d * dx_d + dz_d * dz_d)
						c18 := math.cos(18.0 * math.TAU * u)
						W_d := 0.00017 + 0.00017 * e + 0.000025 * c18
						for k in 0 ..= DK {
							w := f32(k) / 4.0 - 1.0
							X_d := 0.010 * u - W_d * w * dz_d / L_d
							Z_d := D_d + W_d * w * dx_d / L_d
							H_d := 0.01878 + 0.000255 * (1.0 - w * w) * e
							idx := i * st_d + k
							if arm == 0 {
								dpos[idx] = tray_c + Vec3{s * (0.152 + X_d), H_d, t * (0.11555 + Z_d)}
							} else {
								dpos[idx] = tray_c + Vec3{s * (0.16555 + Z_d), H_d, t * (0.105 + X_d)}
							}
							dref[idx] = Y
							if k == 0 || k == DK {
								dcol[idx] = patina
							} else if k == 4 {
								dcol[idx] = brass_cr
							} else {
								dcol[idx] = tint_rgb(patina, brass, 0.54 + 0.19 * c18)
							}
						}
					}
					z3_add_conformal_grid(m, DK, DI, dpos, dref, dcol)
				}
			}
		}
	}

	// --- Pass-5 Singularity: 576-Seg 24-Petal Relief Lotus Saucer + 64-Seg Porcelain Cup w/ 384x96 Song Pavilions! ---
	cup_base := Vec3{0.0, cy + 0.010, 0.12}
	add_stall_contact_rim(m, Vec3{0.0, cy + 0.0126, 0.12}, 0.068, 0.068, 0, 0.019, ao_in, {0.42, 0.30, 0.16, MAT_WOOD}, false)

	// 24-petal scalloped porcelain saucer with carved upper-well lotus petal relief & midrib veins (576 sectors!)
	{
		SC_N :: 576
		s_knots := [14][2]f32{
			{0.040, 0.0020}, {0.054, 0.0020}, {0.060, 0.0034}, {0.066, 0.0052},
			{0.080, 0.0088}, {0.094, 0.0138}, {0.0975, 0.0155}, {0.0985, 0.0168},
			{0.0982, 0.0180}, {0.0965, 0.0188}, {0.093, 0.0177}, {0.088, 0.0155},
			{0.068, 0.0092}, {0.044, 0.0060},
		}
		SN_R :: 40
		s_prof: [SN_R][2]f32
		for ri in 0 ..= 11 { s_prof[ri] = s_knots[ri] }
		for k in 1 ..= 12 {
			t := f32(k) / 12.0
			s_prof[11 + k] = {lerp_f32(s_knots[11][0], s_knots[12][0], t), lerp_f32(s_knots[11][1], s_knots[12][1], t)}
		}
		for k in 1 ..= 16 {
			t := f32(k) / 16.0
			s_prof[23 + k] = {lerp_f32(s_knots[12][0], s_knots[13][0], t), lerp_f32(s_knots[12][1], s_knots[13][1], t)}
		}

		spos := make([]Vec3, SN_R * SC_N)
		sref := make([]Vec3, SN_R * SC_N)
		scol := make([]Vec4, SN_R * SC_N)
		defer delete(spos)
		defer delete(sref)
		defer delete(scol)
		for ri in 0 ..< SN_R {
			r0, y0 := s_prof[ri][0], s_prof[ri][1]
			r_lo, r_hi := max(ri - 1, 0), min(ri + 1, SN_R - 1)
			dr := s_prof[r_hi][0] - s_prof[r_lo][0]
			dy := s_prof[r_hi][1] - s_prof[r_lo][1]
			w := smoothstep(0.067, 0.098, r0)
			in_well := (ri >= 11 && r0 > 0.048 && r0 < 0.086)
			for s in 0 ..< SC_N {
				a := math.TAU * f32(s) / f32(SC_N)
				ca, sa := math.cos(a), math.sin(a)
				sc := math.cos(24.0 * a)
				r := r0 + 0.0024 * w * sc
				y := y0 + 0.0008 * w * sc
				col_s := (ri >= 7 && ri <= 9) ? lip_glow : porcelain
				if ri == 10 && s % 24 == 0 {
					col_s = cobalt
				} else if ri == 11 && (s % 24 == 2 || s % 24 == 22) {
					col_s = scale_rgb(cobalt, 1.18)
				}
				if in_well {
					u := (r0 - 0.048) / 0.038
					b_w := math.sin(math.PI * u)
					f_w := 0.5 + 0.5 * math.cos(24.0 * a + 0.34 * math.sin(math.TAU * u))
					b2 := b_w * b_w
					f2 := f_w * f_w
					s12 := math.sin(12.0 * a)
					y += b2 * (0.00049 * f2 + 0.00016 * f2 * f2 - 0.000065 * s12 * s12)
					col_s = tint_rgb(col_s, lip_glow, 0.79 * b2 * f_w)
				}
				idx := ri * SC_N + s
				spos[idx] = cup_base + Vec3{ca * r, y, sa * r}
				sref[idx] = norm_safe({dy * ca, -dr, dy * sa}, Y)
				scol[idx] = col_s
			}
		}
		z3_add_wrapped_grid(m, SC_N, SN_R - 1, spos, sref, scol, true, false)

		c_bot := u32(len(m.verts))
		append(&m.verts, Vertex3D{cup_base + Vec3{0, 0.0020, 0}, {0, -1, 0}, porcelain, {0.5, 0.5}})
		b_rim := u32(len(m.verts))
		for s in 0 ..< SC_N {
			append(&m.verts, Vertex3D{spos[s], {0, -1, 0}, porcelain, {0.5, 0.5}})
		}
		for s in 0 ..< SC_N {
			snx := (s + 1) % SC_N
			z3_append_tri_idx(m, c_bot, b_rim + u32(s), b_rim + u32(snx))
		}
		c_top := u32(len(m.verts))
		append(&m.verts, Vertex3D{cup_base + Vec3{0, 0.0060, 0}, Y, porcelain, {0.5, 0.5}})
		t_rim := u32(len(m.verts))
		for s in 0 ..< SC_N {
			append(&m.verts, Vertex3D{spos[(SN_R - 1) * SC_N + s], Y, porcelain, {0.5, 0.5}})
		}
		for s in 0 ..< SC_N {
			snx := (s + 1) % SC_N
			z3_append_tri_idx(m, c_top, t_rim + u32(snx), t_rim + u32(s))
		}
	}

	// 64-Segment Flared Porcelain Teacup + 384x95 Vivid Song Shan-Shui Mountain-Pavilion & Mist Panorama!
	// Inner wall analytically preserves EXACT clearance for rising liquid disc (cy + 0.024..0.080)!
	CUP_S        :: 64
	BAND_S       :: 384
	SCROLL_STEPS :: 96
	foot_prof := [4][2]f32{{0.038, 0.008}, {0.039, 0.006}, {0.043, 0.006}, {0.045, 0.009}}
	add_lathe_clean(m, cup_base, foot_prof[:], CUP_S, foot_raw, true, false)

	{
		base_lo := [8][2]f32{
			{0.045, 0.009}, {0.0505, 0.011}, {0.055, 0.014}, {0.0585, 0.019},
			{0.061, 0.024}, {0.067, 0.040}, {0.0735, 0.058}, {0.0785, 0.075},
		}
		base_hi := [14][2]f32{
			{0.0818, 0.0905}, {0.0815, 0.0911}, {0.0808, 0.0914}, {0.0798, 0.0914},
			{0.0792, 0.0910}, {0.0786, 0.0902}, {0.0778, 0.088}, {0.0745, 0.075},
			{0.0695, 0.058}, {0.0630, 0.040}, {0.0570, 0.024}, {0.0510, 0.014},
			{0.0460, 0.009}, {0.0400, 0.009},
		}
		prof := make([dynamic][2]f32, 0, 196, context.temp_allocator)
		for i in 0 ..< 7 {
			for sub in 0 ..< 4 {
				t := f32(sub) / 4.0
				append(&prof, [2]f32{lerp_f32(base_lo[i][0], base_lo[i + 1][0], t), lerp_f32(base_lo[i][1], base_lo[i + 1][1], t)})
			}
		}
		append(&prof, base_lo[7])
		band_start_r := len(prof) // first high-res band row (k = 1)
		for k in 1 ..= SCROLL_STEPS {
			h := f32(k) / f32(SCROLL_STEPS)
			append(&prof, [2]f32{0.0785 + 0.0033 * h, 0.075 + 0.014 * h})
		}
		band_end_r := len(prof) - 2 // k = 95 (k = 96 is coarse transition!)
		hi_start_r := len(prof)
		lip_pts: [21][2]f32
		z3_monotone_hermite_profile(base_hi[:6], 4, lip_pts[:])
		for lp in lip_pts {
			append(&prof, [2]f32{min(lp[0], f32(0.0818)), min(lp[1], f32(0.0914))})
		}
		for i in 5 ..< 13 {
			for sub in 1 ..= 4 {
				t := f32(sub) / 4.0
				append(&prof, [2]f32{lerp_f32(base_hi[i][0], base_hi[i + 1][0], t), lerp_f32(base_hi[i][1], base_hi[i + 1][1], t)})
			}
		}

		total_r := len(prof)
		row_starts := make([]u32, total_r, context.temp_allocator)
		row_counts := make([]int, total_r, context.temp_allocator)
		pav_ink := Vec4{0.018, 0.083, 0.435, MAT_GLAZED}

		for ri in 0 ..< total_r {
			r, y := prof[ri][0], prof[ri][1]
			prev_i := max(ri - 1, 0)
			next_i := min(ri + 1, total_r - 1)
			dr := prof[next_i][0] - prof[prev_i][0]
			dy := prof[next_i][1] - prof[prev_i][1]
			l := math.sqrt(dr * dr + dy * dy)
			nr, ny: f32 = 1.0, 0.0
			if l > 1e-6 {
				nr = dy / l
				ny = -dr / l
			}
			is_hi_band := (ri >= band_start_r && ri <= band_end_r)
			row_starts[ri] = u32(len(m.verts))
			row_counts[ri] = is_hi_band ? BAND_S : CUP_S

			if is_hi_band {
				k_b := ri - band_start_r + 1 // 1..95
				h := f32(k_b) / f32(SCROLL_STEPS)
				for j in 0 ..< BAND_S {
					a := math.TAU * f32(j) / f32(BAND_S)
					ca, sa := math.cos(a), math.sin(a)
					p := cup_base + Vec3{ca * r, y, sa * r}
					n := norm_safe({ca * nr, ny, sa * nr})

					// Vivid Song Shan-Shui mountain peaks, mist veil, waves & 4 cobalt-ink mountain pavilions!
					peak := 0.594 + 0.142 * math.cos(8.0 * a) + 0.071 * math.cos(16.0 * a + 0.55) + 0.037 * math.sin(24.0 * a) + 0.014 * math.cos(40.0 * a + 0.4)
					far  := 0.690 + 0.093 * math.cos(8.0 * a + 1.5) + 0.051 * math.sin(16.0 * a)
					wave := 0.247 + 0.053 * math.sin(16.0 * a + 0.7) + 0.024 * math.sin(32.0 * a)
					foam := wave + 0.070 + 0.014 * math.cos(48.0 * a)

					vc := porcelain
					if h < far && h > wave {
						vc = tint_rgb(porcelain, song_blue, 0.34)
					}
					if h > wave && h < peak {
						vc = scale_rgb(song_blue, 1.17 + 0.13 * math.cos(11.0 * a))
					}
					if abs(h - peak) < 0.016 || abs(h - wave) < 0.015 {
						vc = scale_rgb(song_blue, 0.72)
					}
					if abs(h - foam) < 0.014 && math.cos(16.0 * a) > -0.42 {
						vc = lip_glow
					}
					// Drifting Song mountain mist veil
					mist := 0.493 + 0.036 * math.sin(8.0 * a + 0.7) + 0.017 * math.cos(24.0 * a)
					M_m := 1.0 - smoothstep(0.006, 0.061, abs(h - mist))
					vc = tint_rgb(vc, lip_glow, 0.71 * M_m * (0.67 + 0.33 * math.cos(16.0 * a)))
					// 4 Delicate Song mountain pavilions (swept roof, lower eave, twin pillars, plinth, finial!)
					d_p := f32((j + 48) % 96 - 48) / 96.0
					xh := abs(d_p)
					roof := 0.722 - 1.18 * xh + 5.7 * xh * xh
					if xh <= 0.094 && abs(h - roof) < 0.019 { vc = pav_ink }
					if xh <= 0.073 && abs(h - 0.613) < 0.012 { vc = song_blue }
					if abs(xh - 0.052) < 0.008 && h > 0.478 && h < 0.617 { vc = pav_ink }
					if xh <= 0.083 && abs(h - 0.478) < 0.014 { vc = pav_ink }
					if xh < 0.007 && h > 0.719 && h < 0.778 { vc = cobalt }
					if k_b == 5 || k_b == 6 || k_b == 90 || k_b == 91 {
						vc = song_blue
					} else if k_b == 9 || k_b == 10 || k_b == 86 || k_b == 87 {
						vc = tint_rgb(porcelain, song_blue, 0.65)
					}
					append(&m.verts, Vertex3D{p, n, vc, {f32(j) / f32(BAND_S), f32(ri) / f32(total_r - 1)}})
				}
			} else {
				lip_i := ri - hi_start_r
				for s in 0 ..< CUP_S {
					a := math.TAU * f32(s) / f32(CUP_S)
					ca, sa := math.cos(a), math.sin(a)
					p := cup_base + Vec3{ca * r, y, sa * r}
					n := norm_safe({ca * nr, ny, sa * nr})
					vc := porcelain
					if lip_i == 0 || lip_i == 16 {
						vc = cobalt
					} else if lip_i >= 4 && lip_i <= 12 {
						vc = tint_rgb(lip_glow, lip_trans, 0.65)
					} else if lip_i >= 1 && lip_i <= 15 {
						vc = lip_glow
					}
					append(&m.verts, Vertex3D{p, n, vc, {f32(s) / f32(CUP_S), f32(ri) / f32(total_r - 1)}})
				}
			}
		}

		for ri in 0 ..< total_r - 1 {
			n0, n1 := row_counts[ri], row_counts[ri + 1]
			r0, r1 := row_starts[ri], row_starts[ri + 1]
			if n0 == n1 {
				for s in 0 ..< n0 {
					sn := (s + 1) % n0
					z3_append_tri_idx(m, r0 + u32(s), r1 + u32(s), r1 + u32(sn))
					z3_append_tri_idx(m, r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
				}
			} else if n0 == CUP_S && n1 == BAND_S {
				// Exact watertight 64 -> 384 7-triangle transition stitch!
				for q in 0 ..< CUP_S {
					L := r0 + u32(q)
					R := r0 + u32((q + 1) % CUP_S)
					H: [7]u32
					for hi in 0 ..= 6 { H[hi] = r1 + u32((6 * q + hi) % BAND_S) }
					z3_append_tri_idx(m, L, H[0], H[1])
					z3_append_tri_idx(m, L, H[1], H[2])
					z3_append_tri_idx(m, L, H[2], H[3])
					z3_append_tri_idx(m, L, H[3], R)
					z3_append_tri_idx(m, R, H[3], H[4])
					z3_append_tri_idx(m, R, H[4], H[5])
					z3_append_tri_idx(m, R, H[5], H[6])
				}
			} else {
				// Exact watertight 384 -> 64 7-triangle transition stitch!
				for q in 0 ..< CUP_S {
					L := r1 + u32(q)
					R := r1 + u32((q + 1) % CUP_S)
					H: [7]u32
					for hi in 0 ..= 6 { H[hi] = r0 + u32((6 * q + hi) % BAND_S) }
					z3_append_tri_idx(m, L, H[1], H[0])
					z3_append_tri_idx(m, L, H[2], H[1])
					z3_append_tri_idx(m, L, H[3], H[2])
					z3_append_tri_idx(m, L, R, H[3])
					z3_append_tri_idx(m, R, H[4], H[3])
					z3_append_tri_idx(m, R, H[5], H[4])
					z3_append_tri_idx(m, R, H[6], H[5])
				}
			}
		}
		// Inner cup floor cap at final ring (r = 0.040, y = 0.009)
		fc_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{cup_base + Vec3{0, 0.009, 0}, Y, porcelain, {0.5, 0.5}})
		f_rim := u32(len(m.verts))
		for s in 0 ..< CUP_S {
			a := math.TAU * f32(s) / f32(CUP_S)
			append(&m.verts, Vertex3D{cup_base + Vec3{math.cos(a) * 0.040, 0.009, math.sin(a) * 0.040}, Y, porcelain, {0.5, 0.5}})
		}
		for s in 0 ..< CUP_S {
			sn := (s + 1) % CUP_S
			z3_append_tri_idx(m, fc_idx, f_rim + u32(sn), f_rim + u32(s))
		}
	}
}

// HERO STORY PROP #1 - Xiao-He's Chipped Clay Cup on Multi-Layered Creased Indigo Hemp Cloth at {+0.12, cy, +0.34}!
// Pass-4 Zenith: 160x36 folded indigo textile w/ 3-ring cross-woven warp/weft hem; 128x145 wheel-thrown stoneware cup
// w/ multi-harmonic turning ridges, clay slip wash, double-stroke indigo hill painting, razor-crisp multi-facet
// raw terracotta -Z chip, glazed tea patina well & 23 branching floor crackle-glaze crazing ribbons!
@(private="file")
add_xiaohe_chipped_cup :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	anchor := Vec3{0.12, cy, 0.34}
	cl_yaw: f32 = -0.065

	hemp_dk := Vec4{0.085, 0.145, 0.215, MAT_MATTE}
	hemp_md := Vec4{0.125, 0.205, 0.285, MAT_MATTE}
	hemp_hi := Vec4{0.175, 0.275, 0.355, MAT_MATTE}
	stitch  := Vec4{0.52, 0.58, 0.66, MAT_MATTE}

	clay_ext  := Vec4{0.44, 0.265, 0.175, MAT_MATTE}
	clay_slip := Vec4{0.865, 0.758, 0.593, MAT_MATTE}
	clay_ft   := Vec4{0.58, 0.405, 0.275, MAT_MATTE}
	clay_in   := Vec4{0.565, 0.392, 0.252, MAT_GLAZED}
	chip_raw  := Vec4{0.755, 0.417, 0.251, MAT_MATTE}
	ink_mtn   := Vec4{0.105, 0.176, 0.253, MAT_MATTE}

	add_stall_contact_rim(m, anchor + Vec3{0, 0.002, 0}, 0.066, 0.066, cl_yaw, 0.007, ao_in, ao_out, true)

	// 1. 160 x 36 Continuous Multi-Layered Creased Indigo Hemp Cloth w/ 3-Ring Cross-Woven Warp/Weft Hem!
	cup_b := anchor + Vec3{0, 0.0088, 0}
	{
		P     :: 160
		RINGS :: 36
		fold := [12][2]f32{
			{0.0638, 0.0000}, {0.0647, 0.0006}, {0.0650, 0.0016}, {0.0644, 0.0027},
			{0.0630, 0.0033}, {0.0628, 0.0039}, {0.0628, 0.0047}, {0.0624, 0.0057},
			{0.0615, 0.0063}, {0.0614, 0.0069}, {0.0614, 0.0076}, {0.0610, 0.0084},
		}
		fp := make([]Vec3, RINGS * P)
		defer delete(fp)
		for j in 0 ..< RINGS {
			for i in 0 ..< P {
				edge_s := P / 4
				t := f32(i % edge_s) / f32(edge_s / 2) - 1.0
				u, v := t, f32(-1.0)
				switch i / edge_s {
				case 1: u, v =  1.0,  t
				case 2: u, v = -t,    1.0
				case 3: u, v = -1.0, -t
				}
				h, y: f32
				if j < 12 {
					h, y = fold[j][0], fold[j][1]
				} else {
					h = 0.061 * f32(RINGS - j) / 25.0
					y = 0.0088
				}
				au2 := abs(u) * abs(u); au4 := au2 * au2; au8 := au4 * au4
				av2 := abs(v) * abs(v); av4 := av2 * av2; av8 := av4 * av4
				x := h * u * (1.0 - 0.045 * av8)
				z := h * v * (1.0 - 0.045 * au8)
				w := smoothstep(0.027, 0.048, math.sqrt(x * x + z * z))
				if j >= 11 {
					y += w * (
						0.00042 * math.sin(121.0 * x + 43.0 * z) +
						0.00022 * math.cos(146.0 * z - 63.0 * x) +
						0.00018 * math.cos(310.0 * x + 90.0 * z) +
						0.000105 * math.sin(415.0 * x - 120.0 * z) +
						0.000065 * math.cos(390.0 * z + 82.0 * x)
					)
				}
				if j == 14 && (i % 5 < 3) {
					y += 0.00022
				}
				fp[j * P + i] = anchor + rot_y({x, y, z}, cl_yaw)
			}
		}
		fstart := u32(len(m.verts))
		for j in 0 ..< RINGS {
			j_lo, j_hi := max(j - 1, 0), min(j + 1, RINGS - 1)
			for i in 0 ..< P {
				ip := (i + P - 1) % P
				inext := (i + 1) % P
				dp_j := (fp[j_hi * P + i] - fp[j_lo * P + i]) * 1000.0
				dp_i := (fp[j * P + inext] - fp[j * P + ip]) * 1000.0
				n := norm_safe(vec3_cross(dp_j, dp_i), {0, 1, 0})
				fc := (j < 4) ? hemp_dk : ((j < 9) ? hemp_md : tint_rgb(hemp_md, hemp_hi, 0.48 + 0.24 * math.sin(f32(i) * 0.79)))
				if j == 14 && (i % 5 < 3) { fc = stitch }
				append(&m.verts, Vertex3D{fp[j * P + i], n, fc, {f32(i) / f32(P), f32(j) / f32(RINGS - 1)}})
			}
		}
		st := u32(P)
		for j in 0 ..< RINGS - 1 {
			r0 := fstart + u32(j) * st
			r1 := fstart + u32(j + 1) * st
			for i in 0 ..< P {
				inext := (i + 1) % P
				z3_append_tri_idx(m, r0 + u32(i), r1 + u32(i), r1 + u32(inext))
				z3_append_tri_idx(m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext))
			}
		}
		for i in 0 ..< P {
			b := (i + 1) % P
			emit_tri_oriented(m, anchor, fp[i], fp[b], {0, -1, 0}, hemp_dk)
			emit_tri_oriented(m, cup_b, fp[(RINGS - 1) * P + i], fp[(RINGS - 1) * P + b], {0, 1, 0}, hemp_md)
		}

		// 3-ring cross-woven hemp warp & weft threads along folded cloth hem (j = 12..14 inclusive!)
		warp_c := tint_rgb(hemp_hi, stitch, 0.24)
		weft_c := tint_rgb(hemp_md, hemp_hi, 0.65)
		warp_uv := [4][2]f32{{0.285, 0.055}, {0.335, 0.055}, {0.335, 0.605}, {0.285, 0.655}}
		weft_uv := [4][2]f32{{0.055, 0.285}, {0.655, 0.285}, {0.605, 0.335}, {0.055, 0.335}}
		for j in 12 ..= 14 {
			for i in 0 ..< P {
				b := (i + 1) % P
				tris := [2][3]Vec3{
					{fp[j * P + i], fp[(j + 1) * P + i], fp[(j + 1) * P + b]},
					{fp[j * P + i], fp[(j + 1) * P + b], fp[j * P + b]},
				}
				swap_h := ((i + j) % 2 == 1)
				h_warp := swap_h ? f32(0.000105) : f32(0.000045)
				h_weft := swap_h ? f32(0.000045) : f32(0.000105)
				for ti in 0 ..< 2 {
					A, B, C_t := tris[ti][0], tris[ti][1], tris[ti][2]
					N := norm_safe(vec3_cross((B - A) * 1000.0, (C_t - A) * 1000.0), {0, 1, 0})
					if N.y < 0 { N = -N }
					e1, e2 := B - A, C_t - A
					wq, fq: [4]Vec3
					for k in 0 ..< 4 {
						wq[k] = A + e1 * warp_uv[k][0] + e2 * warp_uv[k][1] + N * h_warp
						fq[k] = A + e1 * weft_uv[k][0] + e2 * weft_uv[k][1] + N * h_weft
					}
					emit_quad_oriented(m, wq[0], wq[1], wq[2], wq[3], N, warp_c)
					emit_quad_oriented(m, fq[0], fq[1], fq[2], fq[3], N, weft_c)
				}
			}
		}
	}

	// 2. 128 x 145 Wheel-Thrown Humble Stoneware Cup w/ Turning Ridges, Slip Wash, Double Indigo Hills,
	//    Razor-Crisp Multi-Facet Raw Terracotta -Z Chip & 23 Branching Crackle-Glaze Floor Crazing Ribbons!
	N_ANG   :: 128
	N_R     :: 145
	SPLIT_R :: 104
	src := [19][2]f32{
		{0.018, 0.0030}, {0.021, 0.0000}, {0.025, 0.0000}, {0.026, 0.0035},
		{0.029, 0.0070}, {0.035, 0.0145}, {0.039, 0.0250}, {0.042, 0.0365},
		{0.0435, 0.0465}, {0.0442, 0.0525}, {0.0440, 0.0550},
		{0.0430, 0.0562}, {0.0412, 0.0560}, {0.0402, 0.0544},
		{0.0385, 0.0455}, {0.0355, 0.0340}, {0.0310, 0.0220}, {0.0240, 0.0130}, {0.0160, 0.0102},
	}
	merid: [N_R][2]f32
	for ri in 0 ..< N_R {
		k := min(ri / 8, 17)
		t := f32(ri - 8 * k) * 0.125
		merid[ri] = src[k] * (1.0 - t) + src[k + 1] * t
	}

	chip_depth :: proc(idx: int) -> f32 {
		d := ((idx - 96 + 192) % 128) - 64
		if d < -8 || d > 8 { return 0.0 }
		lut := [17]f32{0, 0.24, 0.70, 1.65, 3.10, 4.60, 6.30, 7.85, 9.60, 7.48, 5.90, 4.21, 2.70, 1.32, 0.50, 0.19, 0}
		return lut[d + 8] * 0.001
	}

	cpos := make([]Vec3, N_R * N_ANG)
	cnrm := make([]Vec3, N_R * N_ANG)
	defer delete(cpos)
	defer delete(cnrm)

	for ri in 0 ..< N_R {
		r0 := merid[ri][0]
		y0 := merid[ri][1]
		w_chip := smoothstep(0.026, 0.054, y0)
		is_outer := (ri >= 24 && ri < 88)
		E := smoothstep(0.004, 0.012, y0) * (1.0 - smoothstep(0.043, 0.052, y0))
		for i in 0 ..< N_ANG {
			a := math.TAU * f32(i) / f32(N_ANG)
			wob := 1.0 + 0.010 * math.sin(3.0 * a + 0.4) + 0.005 * math.sin(7.0 * a + 32.0 * y0)
			cd := chip_depth(i)
			y := y0 - cd * w_chip
			r := r0 * wob - 0.0008 * w_chip * (cd / 0.0096)
			if is_outer {
				p_t := 1030.0 * y0 + 0.18 * math.sin(3.0 * a)
				r += E * (0.000125 * math.sin(p_t) + 0.000036 * math.sin(2.0 * p_t + 0.47) + 0.000021 * math.sin(710.0 * y0 + 0.3))
			}
			cpos[ri * N_ANG + i] = cup_b + Vec3{math.cos(a) * r, y, math.sin(a) * r}
		}
	}

	for ri in 0 ..< N_R {
		r_lo, r_hi := max(ri - 1, 0), min(ri + 1, N_R - 1)
		for i in 0 ..< N_ANG {
			ip := (i + N_ANG - 1) % N_ANG
			inext := (i + 1) % N_ANG
			dp_r := (cpos[r_hi * N_ANG + i] - cpos[r_lo * N_ANG + i]) * 1000.0
			dp_a := (cpos[ri * N_ANG + inext] - cpos[ri * N_ANG + ip]) * 1000.0
			cnrm[ri * N_ANG + i] = norm_safe(vec3_cross(dp_r, dp_a), {0, 1, 0})
		}
	}

	// Zone 1: Matte Stoneware Foot + Slipped Outer Belly w/ Double-Stroke Indigo Hills + Matte Lip (ri = 0..104)
	{
		ext_start := u32(len(m.verts))
		for ri in 0 ..= SPLIT_R {
			y0 := merid[ri][1]
			is_foot := ri < 24
			E := smoothstep(0.004, 0.012, y0) * (1.0 - smoothstep(0.043, 0.052, y0))
			q_m := f32(ri) * 0.5
			for i in 0 ..< N_ANG {
				a := math.TAU * f32(i) / f32(N_ANG)
				p_t := 1030.0 * y0 + 0.18 * math.sin(3.0 * a)
				fc: Vec4
				if is_foot {
					fc = scale_rgb(clay_ft, 0.94 + 0.10 * hash_u32(u32(i * 37 + ri * 131 + 19)))
				} else {
					fc = tint_rgb(clay_ext, clay_slip, 0.91 * E)
					fc = scale_rgb(fc, 0.982 + 0.018 * math.cos(p_t) + 0.024 * hash_u32(u32(i * 37 + ri * 131 + 19)))
				}
				if q_m >= 20.0 && q_m <= 35.0 {
					x_m := 0.5 * f32(i - 96)
					fade := 1.0 - smoothstep(6.0, 9.0, abs(x_m))
					if fade > 0.001 {
						h1 := 25.0 + 4.2 * math.exp(-0.08 * x_m * x_m) + 2.6 * math.exp(-0.18 * (x_m + 5.0) * (x_m + 5.0)) + 2.2 * math.exp(-0.18 * (x_m - 5.0) * (x_m - 5.0))
						h2 := 30.1 + 2.65 * math.exp(-0.125 * (x_m + 3.4) * (x_m + 3.4)) + 1.35 * math.exp(-0.21 * (x_m - 4.2) * (x_m - 4.2))
						fc = tint_rgb(fc, ink_mtn, fade * 0.72 * math.exp(-2.1 * (q_m - h1) * (q_m - h1)))
						fc = tint_rgb(fc, ink_mtn, fade * 0.34 * math.exp(-3.2 * (q_m - h2) * (q_m - h2)))
						if q_m < h1 {
							fc = tint_rgb(fc, ink_mtn, 0.13 * fade * smoothstep(20.0, h1, q_m))
						}
					}
				}
				append(&m.verts, Vertex3D{cpos[ri * N_ANG + i], cnrm[ri * N_ANG + i], fc, {f32(i) / f32(N_ANG), f32(ri) / f32(SPLIT_R)}})
			}
		}
		st := u32(N_ANG)
		for ri in 0 ..< SPLIT_R {
			is_lip := (ri >= 76 && ri < SPLIT_R)
			r0 := ext_start + u32(ri) * st
			r1 := ext_start + u32(ri + 1) * st
			if ri >= 44 && ri <= 67 {
				// Pass-5 Singularity: Subdivided wheel-thrown stoneware sheen band (MAT_GLAZED split rows, micro-turning ribs!)
				y0_m := (merid[ri][1] + merid[ri + 1][1]) * 0.5
				m_base := u32(len(m.verts))
				for row_k in 0 ..< 3 {
					for i in 0 ..< N_ANG {
						a := math.TAU * f32(i) / f32(N_ANG)
						v_lo := m.verts[r0 + u32(i)]
						v_hi := m.verts[r1 + u32(i)]
						pos: Vec3
						col: Vec4
						nrm: Vec3
						if row_k == 0 {
							pos, nrm, col = v_lo.pos, v_lo.normal, v_lo.color
						} else if row_k == 2 {
							pos, nrm, col = v_hi.pos, v_hi.normal, v_hi.color
						} else {
							ph_m := 2280.0 * y0_m + 0.31 * math.sin(3.0 * a)
							disp := 0.000034 * math.sin(ph_m) + 0.000012 * math.cos(3970.0 * y0_m + 2.0 * a)
							pos = (v_lo.pos + v_hi.pos) * 0.5 + Vec3{math.cos(a) * disp, 0, math.sin(a) * disp}
							nrm = norm_safe(v_lo.normal + v_hi.normal, {math.cos(a), 0, math.sin(a)})
							col = scale_rgb(tint_rgb(v_lo.color, v_hi.color, 0.5), 0.985 + 0.045 * math.cos(ph_m))
						}
						col.w = MAT_GLAZED
						append(&m.verts, Vertex3D{pos, nrm, col, {f32(i) / f32(N_ANG), (f32(ri) + 0.5 * f32(row_k)) / f32(SPLIT_R)}})
					}
				}
				// Recompute smooth differential normals on midpoint row
				for i in 0 ..< N_ANG {
					ip := (i + N_ANG - 1) % N_ANG
					inext := (i + 1) % N_ANG
					im := m_base + st + u32(i)
					dp_r := (m.verts[m_base + 2 * st + u32(i)].pos - m.verts[m_base + u32(i)].pos) * 1000.0
					dp_a := (m.verts[m_base + st + u32(inext)].pos - m.verts[m_base + st + u32(ip)].pos) * 1000.0
					ref_o := Vec3{m.verts[im].pos.x - cup_b.x, 0, m.verts[im].pos.z - cup_b.z}
					nn := norm_safe(vec3_cross(dp_r, dp_a), norm_safe(ref_o))
					if mesh_dot(nn, ref_o) < 0 { nn = -nn }
					m.verts[im].normal = nn
				}
				for sub_r in 0 ..< 2 {
					ra := m_base + u32(sub_r) * st
					rb := ra + st
					for i in 0 ..< N_ANG {
						inext := (i + 1) % N_ANG
						z3_append_tri_idx(m, ra + u32(i), rb + u32(i), rb + u32(inext))
						z3_append_tri_idx(m, ra + u32(i), rb + u32(inext), ra + u32(inext))
					}
				}
				continue
			}
			for i in 0 ..< N_ANG {
				inext := (i + 1) % N_ANG
				cd_max := max(chip_depth(i), chip_depth(inext))
				if is_lip && cd_max > 0.0 {
					A := cpos[ri * N_ANG + i]
					B := cpos[(ri + 1) * N_ANG + i]
					C_p := cpos[(ri + 1) * N_ANG + inext]
					D_p := cpos[ri * N_ANG + inext]
					n := norm_safe(cnrm[ri * N_ANG + i] + cnrm[(ri + 1) * N_ANG + i] + cnrm[(ri + 1) * N_ANG + inext] + cnrm[ri * N_ANG + inext], {0, 1, 0})
					F := A * 0.27 + B * 0.23 + C_p * 0.28 + D_p * 0.22 - n * (0.000012 + 0.000016 * hash_u32(u32(ri * 131 + i)))
					// Pass-5 Singularity: Nested 4-sided conchoidal raw terracotta fracture shelf!
					V_ch := [4]Vec3{A, B, C_p, D_p}
					H_ch: [4]Vec3
					for k in 0 ..< 4 {
						H_ch[k] = V_ch[k] * 0.43 + F * 0.57 - n * (0.000008 + 0.000018 * hash_u32(u32(ri * 521 + i * 17 + k)))
					}
					for k in 0 ..< 4 {
						l := (k + 1) % 4
						jk := 0.94 + 0.12 * hash_u32(u32(ri * 257 + i * 7 + k))
						emit_tri_oriented(m, V_ch[k], V_ch[l], H_ch[l], n, scale_rgb(chip_raw, 1.06 * jk))
						emit_tri_oriented(m, V_ch[k], H_ch[l], H_ch[k], n, scale_rgb(chip_raw, 0.89 * jk))
						emit_tri_oriented(m, H_ch[k], H_ch[l], F,       n, scale_rgb(chip_raw, 0.76 * jk))
					}
				} else {
					z3_append_tri_idx(m, r0 + u32(i), r1 + u32(i), r1 + u32(inext))
					z3_append_tri_idx(m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext))
				}
			}
		}

		// Zone 2: Glazed Tea-Stained Hollow Interior (ri = SPLIT_R..N_R-1, MAT_GLAZED)
		int_start := u32(len(m.verts))
		int_rows := N_R - SPLIT_R
		for ri in SPLIT_R ..< N_R {
			y0 := merid[ri][1]
			tea_sc := 0.88 - 0.19 * math.exp(-abs(y0 - 0.033) * 460.0)
			for i in 0 ..< N_ANG {
				fc := scale_rgb(clay_in, tea_sc + 0.045 * hash_u32(u32(i * 41 + ri * 97 + 7)))
				append(&m.verts, Vertex3D{cpos[ri * N_ANG + i], cnrm[ri * N_ANG + i], fc, {f32(i) / f32(N_ANG), f32(ri - SPLIT_R) / f32(int_rows - 1)}})
			}
		}
		for r_loc in 0 ..< int_rows - 1 {
			r0 := int_start + u32(r_loc) * st
			r1 := int_start + u32(r_loc + 1) * st
			for i in 0 ..< N_ANG {
				inext := (i + 1) % N_ANG
				z3_append_tri_idx(m, r0 + u32(i), r1 + u32(i), r1 + u32(inext))
				z3_append_tri_idx(m, r0 + u32(i), r1 + u32(inext), r0 + u32(inext))
			}
		}
	}

	// Bottom foot recessed well cap, hollow tea-stained floor cap, 192x4 patina ring & 23 branching crazing ribbons!
	{
		bot_c := cup_b + Vec3{0, 0.0030, 0}
		top_c := cup_b + Vec3{0, 0.0102, 0}
		base_fl := scale_rgb(clay_in, 0.72)
		stain_c := Vec4{0.095, 0.048, 0.025, MAT_GLAZED}
		for i in 0 ..< N_ANG {
			inext := (i + 1) % N_ANG
			emit_tri_oriented(m, bot_c, cpos[0 * N_ANG + i], cpos[0 * N_ANG + inext], {0, -1, 0}, scale_rgb(clay_ft, 0.85))
			emit_tri_oriented(m, top_c, cpos[(N_R - 1) * N_ANG + inext], cpos[(N_R - 1) * N_ANG + i], {0, 1, 0}, base_fl)
		}

		CZ_S :: 192
		cz_dr := [4]f32{-0.00031, -0.000095, 0.000085, 0.00029}
		cz_dy := [4]f32{0.000025,  0.000048, 0.000052, 0.000025}
		cz_wt := [4]f32{0.06,      0.72,     0.84,     0.08}
		cz_start := u32(len(m.verts))
		for j in 0 ..< 4 {
			for i in 0 ..< CZ_S {
				a := math.TAU * f32(i) / f32(CZ_S)
				r := 0.01165 + 0.00024 * math.sin(7.0 * a) + 0.00009 * math.sin(23.0 * a) + cz_dr[j]
				p_c := cup_b + Vec3{r * math.cos(a), 0.0102 + cz_dy[j], r * math.sin(a)}
				w_c := cz_wt[j] * (0.82 + 0.18 * math.cos(31.0 * a))
				append(&m.verts, Vertex3D{p_c, {0, 1, 0}, tint_rgb(base_fl, stain_c, w_c), {f32(i) / f32(CZ_S), f32(j) / 3.0}})
			}
		}
		for j in 0 ..< 3 {
			r0 := cz_start + u32(j * CZ_S)
			r1 := r0 + u32(CZ_S)
			for i in 0 ..< CZ_S {
				inext := (i + 1) % CZ_S
				z3_append_tri_idx(m, r0 + u32(i), r0 + u32(inext), r1 + u32(inext))
				z3_append_tri_idx(m, r0 + u32(i), r1 + u32(inext), r1 + u32(i))
			}
		}

		// 23 Independent radial floor crackle-glaze crazing ribbons (12 spans x 3 transverse samples each!)
		edge_cz := tint_rgb(base_fl, stain_c, 0.15)
		for k in 0 ..< 23 {
			b_ang := math.TAU * f32(k) / 23.0 + 0.046 * math.sin(f32(k) * 7.0)
			cs := u32(len(m.verts))
			for j in 0 ..= 12 {
				s := f32(j) / 12.0
				a := b_ang + 0.062 * math.sin(11.0 * s + f32(k)) + 0.021 * math.sin(25.0 * s)
				r := 0.0034 + 0.00755 * s
				T := Vec3{-math.sin(a), 0, math.cos(a)}
				w := 0.000047 + 0.000039 * math.sin(math.PI * s)
				ctr := cup_b + Vec3{r * math.cos(a), 0.010225, r * math.sin(a)}
				for l in 0 ..< 3 {
					cc := (l == 1) ? stain_c : edge_cz
					append(&m.verts, Vertex3D{ctr + T * (f32(l - 1) * w), {0, 1, 0}, cc, {s, f32(l) * 0.5}})
				}
			}
			for j in 0 ..< 12 {
				r0 := cs + u32(j * 3)
				r1 := r0 + 3
				z3_append_tri_idx(m, r0 + 0, r0 + 1, r1 + 1)
				z3_append_tri_idx(m, r0 + 0, r1 + 1, r1 + 0)
				z3_append_tri_idx(m, r0 + 1, r0 + 2, r1 + 2)
				z3_append_tri_idx(m, r0 + 1, r1 + 2, r1 + 1)
			}
		}
	}
}

// HERO STORY PROP #2 - Xiao-He's Folded Tea-Stained Xuan-Paper Crane at {-0.81, cy, -0.21} on ALL 3 TIERS!
// Pass-4 Zenith: 8-ring pleated Xuan-paper thickness bevels, 32x16 S-poised curved wingtips & creased tail ridge,
// pinched two-station sepia beak & subtle warm-ivory Xuan paper fiber grain!
@(private="file")
add_xiaohe_paper_crane :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	origin := Vec3{-0.81, cy + 0.0005, -0.21}
	yaw: f32 = 0.56

	xuan_hi   := Vec4{0.97, 0.93, 0.82, MAT_MATTE}
	xuan_top  := Vec4{0.94, 0.89, 0.77, MAT_MATTE}
	xuan_mid  := Vec4{0.88, 0.82, 0.70, MAT_MATTE}
	sepia_sub := Vec4{0.83, 0.76, 0.63, MAT_MATTE}
	sepia_dp  := Vec4{0.75, 0.67, 0.54, MAT_MATTE}
	tea_edge  := Vec4{0.78, 0.64, 0.46, MAT_MATTE}
	ivory_tr  := Vec4{0.995, 0.961, 0.874, MAT_MATTE}

	add_stall_contact_rim(m, origin + Vec3{0, 0.0014, 0}, 0.018, 0.022, yaw, 0.014, ao_in, ao_out, false)

	raw := [30]Vec3{
		{-4.5, 0.0,  10.0}, { 4.5, 0.0,  10.0}, { 4.5, 13.0,  10.0}, {-4.5, 13.0,  10.0},
		{-4.5, 0.0, -10.0}, { 4.5, 0.0, -10.0}, { 4.5, 13.0, -10.0}, {-4.5, 13.0, -10.0},
		{0.0, 25.8, -1.2}, {0.0, 0.0, 0.0},
		{-2.25, 34.6, 18.6}, { 2.25, 34.6, 18.6}, { 2.25, 41.2, 18.6}, {-2.25, 41.2, 18.6},
		{-1.65, 55.6, 24.0}, { 1.65, 55.6, 24.0}, { 1.65, 63.0, 24.0}, {-1.65, 63.0, 24.0},
		{0.0, 50.0, 38.0}, {0.0, 54.0, -40.0},
		{22.0, 20.0, 10.0}, {22.0, 20.0, -14.0}, {22.0, 24.5, -14.0}, {22.0, 27.0, 10.0},
		{45.0, 64.5, -6.0},
		{-22.0, 20.0, -14.0}, {-22.0, 20.0, 10.0}, {-45.0, 64.5, -6.0},
		{-22.0, 27.0, 10.0}, {-22.0, 24.5, -14.0},
	}

	P: [30]Vec3
	for i in 0 ..< 30 {
		P[i] = origin + rot_y(raw[i] * 0.001, yaw)
	}

	// Pass-4 Zenith: Eight concentric folded-paper bevel rings (49 tris/facet) w/ warm ivory sheen!
	origami_tri :: proc(m: ^Mesh_Data, a, b, c: Vec3, hi, top, mid, sub, dp, accent, iv_tr: Vec4, is_accent := false) {
		raw_n := vec3_cross(b - a, c - a)
		area2 := mesh_dot(raw_n, raw_n)
		if area2 < 1e-18 {
			return
		}
		n := norm_safe(raw_n)
		col := top
		if is_accent {
			col = (n.y >= 0) ? tint_rgb(top, accent, 0.55) : tint_rgb(sub, accent, 0.45)
		} else if n.y > 0.65 {
			col = hi
		} else if n.y > 0.15 {
			col = top
		} else if n.y > -0.15 {
			col = mid
		} else if n.y > -0.55 {
			col = sub
		} else {
			col = dp
		}
		col = tint_rgb(col, iv_tr, 0.08)
		if n.y < -0.9999 {
			add_tri_normals(m, a, b, c, n, n, n, col)
			return
		}

		facet :: proc(m: ^Mesh_Data, a, b, c, ref: Vec3, ink: Vec4) {
			rn := vec3_cross((b - a) * 1000.0, (c - a) * 1000.0)
			q := mesh_dot(rn, rn)
			if !(q > 1e-18) { return }
			if mesh_dot(rn, ref) < 0 {
				fn := -rn / math.sqrt(q)
				add_tri_normals(m, a, c, b, fn, fn, fn, ink)
			} else {
				fn := rn / math.sqrt(q)
				add_tri_normals(m, a, b, c, fn, fn, fn, ink)
			}
		}

		tri_scale := clamp(math.pow(area2, f32(0.25)) / 0.014, f32(0.25), f32(1.0))
		base := [3]Vec3{a, b, c}
		prev := base
		center := (a + b + c) * (1.0 / 3.0)
		inset := [8]f32{0.035, 0.070, 0.110, 0.155, 0.210, 0.275, 0.350, 0.445}
		depth := [8]f32{0.014, 0.033, 0.009, 0.041, 0.013, 0.055, 0.021, 0.006}
		shade := [8]f32{0.08,  0.21,  0.025, 0.24,  0.045, 0.27,  0.095, 0.018}
		for k in 0 ..< 8 {
			next: [3]Vec3
			for i in 0 ..< 3 {
				next[i] = base[i] + (center - base[i]) * inset[k] - n * (depth[k] * 0.001 * tri_scale)
			}
			ink := tint_rgb(col, dp, shade[k])
			ink.w = MAT_MATTE
			for i in 0 ..< 3 {
				j := (i + 1) % 3
				facet(m, prev[i], prev[j], next[j], n, ink)
				facet(m, prev[i], next[j], next[i], n, ink)
			}
			prev = next
		}
		facet(m, prev[0], prev[1], prev[2], n, col)
	}

	emit_fan :: proc(m: ^Mesh_Data, P: ^[30]Vec3, ring: [4]int, tip: int, hi, top, mid, sub, dp, acc, iv_tr: Vec4, accent := false) {
		for i in 0 ..< 4 {
			j := (i + 1) % 4
			origami_tri(m, P[ring[i]], P[ring[j]], P[tip], hi, top, mid, sub, dp, acc, iv_tr, accent)
		}
	}
	emit_loft :: proc(m: ^Mesh_Data, P: ^[30]Vec3, a_r, b_r: [4]int, hi, top, mid, sub, dp, acc, iv_tr: Vec4) {
		for i in 0 ..< 4 {
			j := (i + 1) % 4
			origami_tri(m, P[a_r[i]], P[a_r[j]], P[b_r[j]], hi, top, mid, sub, dp, acc, iv_tr)
			origami_tri(m, P[a_r[i]], P[b_r[j]], P[b_r[i]], hi, top, mid, sub, dp, acc, iv_tr)
		}
	}

	emit_fan(m, &P, {3, 2, 6, 7}, 8, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)
	emit_fan(m, &P, {4, 5, 1, 0}, 9, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)
	emit_loft(m, &P, {0, 1, 2, 3}, {10, 11, 12, 13}, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)
	emit_loft(m, &P, {10, 11, 12, 13}, {14, 15, 16, 17}, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)

	// Pass-4 Zenith: Pinched 2-Station Tapered Beak (root -> B0 -> B1 -> tip raw[18])!
	{
		B0_mm := [4]Vec3{{-0.82, 53.64, 31.0}, {0.82, 53.64, 31.0}, {0.82, 56.60, 31.0}, {-0.82, 56.60, 31.0}}
		B1_mm := [4]Vec3{{-0.23, 50.96, 36.0}, {0.23, 50.96, 36.0}, {0.23, 51.65, 36.0}, {-0.23, 51.65, 36.0}}
		b_ring := [3][4]Vec3{
			{P[14], P[15], P[16], P[17]},
			{
				origin + rot_y(B0_mm[0] * 0.001, yaw), origin + rot_y(B0_mm[1] * 0.001, yaw),
				origin + rot_y(B0_mm[2] * 0.001, yaw), origin + rot_y(B0_mm[3] * 0.001, yaw),
			},
			{
				origin + rot_y(B1_mm[0] * 0.001, yaw), origin + rot_y(B1_mm[1] * 0.001, yaw),
				origin + rot_y(B1_mm[2] * 0.001, yaw), origin + rot_y(B1_mm[3] * 0.001, yaw),
			},
		}
		b_cols := [3]Vec4{
			{0.895, 0.785, 0.610, MAT_MATTE},
			{0.845, 0.715, 0.525, MAT_MATTE},
			{0.775, 0.630, 0.440, MAT_MATTE},
		}
		b_refs := [4]Vec3{rot_y({0, -1, 0.2}, yaw), rot_y({1, 0, 0.2}, yaw), rot_y({0, 1, 0.2}, yaw), rot_y({-1, 0, 0.2}, yaw)}
		for st_i in 0 ..< 2 {
			for i in 0 ..< 4 {
				j := (i + 1) % 4
				emit_tri_oriented(m, b_ring[st_i][i], b_ring[st_i][j], b_ring[st_i + 1][j], b_refs[i], b_cols[st_i])
				emit_tri_oriented(m, b_ring[st_i][i], b_ring[st_i + 1][j], b_ring[st_i + 1][i], b_refs[i], b_cols[st_i])
			}
		}
		for i in 0 ..< 4 {
			j := (i + 1) % 4
			emit_tri_oriented(m, b_ring[2][i], b_ring[2][j], P[18], b_refs[i], b_cols[2])
		}
	}

	// Pass-4 Zenith: 32 x 16 Delicate Creased Tail Ridge on (7, 6, 19)
	{
		tail_r := [4]int{5, 4, 7, 6}
		for i in 0 ..< 4 {
			j := (i + 1) % 4
			if tail_r[i] == 7 && tail_r[j] == 6 {
				A_mm, B_mm, T_mm := raw[7], raw[6], raw[19]
				N_mm := norm_safe(vec3_cross(B_mm - A_mm, T_mm - A_mm))
				ref_w := rot_y(N_mm, yaw)
				h_prof := [9]f32{0.260, 0.091, -0.035, 0.038, -0.014, 0.011, 0.003, 0, 0}
				R_grid: [32][17]Vec3
				for k in 1 ..= 31 {
					t := f32(k) / 32.0
					env := 4.0 * t * (1.0 - t)
					for gj in 0 ..= 16 {
						u := f32(gj) / 16.0
						Q := (A_mm * (1.0 - u) + B_mm * u) * (1.0 - t) + T_mm * t
						Q += N_mm * (h_prof[abs(gj - 8)] * env)
						R_grid[k][gj] = origin + rot_y(Q * 0.001, yaw)
					}
				}
				tail_col :: proc(gj, k: int, t: f32, hi, top, mid, sub, iv_tr: Vec4) -> Vec4 {
					c := top
					if gj == 7 || gj == 8 { c = hi } else if gj == 6 || gj == 9 { c = sub } else if gj == 5 || gj == 10 { c = mid }
					c = tint_rgb(c, iv_tr, 0.06 + 0.16 * t * t)
					return scale_rgb(c, 1.0 + 0.009 * math.sin(f32(17 * gj + 5 * k)))
				}
				emit_tri_oriented(m, P[7], P[6], R_grid[1][16], ref_w, tail_col(15, 0, 0.015, xuan_hi, xuan_top, xuan_mid, sepia_sub, ivory_tr))
				for gj in 0 ..< 16 {
					emit_tri_oriented(m, P[7], R_grid[1][gj + 1], R_grid[1][gj], ref_w, tail_col(gj, 0, 0.015, xuan_hi, xuan_top, xuan_mid, sepia_sub, ivory_tr))
				}
				for k in 1 ..< 31 {
					tm := (f32(k) + 0.5) / 32.0
					for gj in 0 ..< 16 {
						c_t := tail_col(gj, k, tm, xuan_hi, xuan_top, xuan_mid, sepia_sub, ivory_tr)
						emit_tri_oriented(m, R_grid[k][gj], R_grid[k][gj + 1], R_grid[k + 1][gj + 1], ref_w, c_t)
						emit_tri_oriented(m, R_grid[k][gj], R_grid[k + 1][gj + 1], R_grid[k + 1][gj], ref_w, c_t)
					}
				}
				for gj in 0 ..< 16 {
					emit_tri_oriented(m, R_grid[31][gj], R_grid[31][gj + 1], P[19], ref_w, tail_col(gj, 31, 0.985, xuan_hi, xuan_top, xuan_mid, sepia_sub, ivory_tr))
				}
			} else {
				origami_tri(m, P[tail_r[i]], P[tail_r[j]], P[19], xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)
			}
		}
	}

	emit_loft(m, &P, {1, 5, 6, 2}, {20, 21, 22, 23}, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)
	emit_loft(m, &P, {4, 0, 3, 7}, {25, 26, 28, 29}, xuan_hi, xuan_top, xuan_mid, sepia_sub, sepia_dp, tea_edge, ivory_tr)

	// Pass-4 Zenith: 32 x 16 Doubled Paper-Thickness Wingtip Rim Bevels, S-Curve Poised Wing Curl & Tea Stain!
	{
		u_lut := [17]f32{0.0, 0.012, 0.027, 0.046, 0.070, 0.115, 0.22, 0.36, 0.50, 0.64, 0.78, 0.885, 0.930, 0.954, 0.973, 0.988, 1.0}
		H_rim := [9]f32{0.0, -0.040, -0.009, -0.065, -0.021, -0.035, -0.012, -0.026, -0.010}
		fold  := [9]f32{0.082, 0.019, -0.016, 0.012, 0.003, 0, 0, 0, 0}
		stain_tint := Vec4{0.64, 0.455, 0.285, MAT_MATTE}

		wing_rings := [2][4]int{{20, 21, 22, 23}, {25, 26, 28, 29}}
		wing_tips  := [2]int{24, 27}
		for wi in 0 ..< 2 {
			ring := wing_rings[wi]
			tip_i := wing_tips[wi]
			T_mm := raw[tip_i]
			curled_tip_w := origin + rot_y((T_mm + Vec3{0, 1.35, 0}) * 0.001, yaw)
			edges_w: [4][32]Vec3
			for ci in 0 ..< 4 {
				C_mm := raw[ring[ci]]
				for k in 1 ..= 31 {
					t := f32(k) / 32.0
					s_c := clamp((t - 0.42) / 0.58, f32(0.0), f32(1.0))
					Q := C_mm * (1.0 - t) + T_mm * t
					Q.y += 1.35 * s_c * s_c * (2.0 - s_c)
					edges_w[ci][k] = origin + rot_y(Q * 0.001, yaw)
				}
			}
			for fi in 0 ..< 4 {
				fn := (fi + 1) % 4
				ia, ib := ring[fi], ring[fn]
				A_mm, B_mm := raw[ia], raw[ib]
				N_mm := norm_safe(vec3_cross(B_mm - A_mm, T_mm - A_mm))
				ref_w := rot_y(N_mm, yaw)
				w_base := (N_mm.y >= 0) ? tint_rgb(xuan_top, tea_edge, 0.22) : tint_rgb(sepia_sub, tea_edge, 0.28)
				is_stain_face := (ia == 22 && ib == 23 && tip_i == 24)

				R_grid: [32][17]Vec3
				for k in 1 ..= 31 {
					t := f32(k) / 32.0
					s_c := clamp((t - 0.42) / 0.58, f32(0.0), f32(1.0))
					rim_env := (1.0 - t) * min(f32(1.0), 12.0 * t)
					f_env := 4.0 * t * (1.0 - t)
					R_grid[k][0]  = edges_w[fi][k]
					R_grid[k][16] = edges_w[fn][k]
					for gj in 1 ..< 16 {
						u := u_lut[gj]
						Q := (A_mm * (1.0 - u) + B_mm * u) * (1.0 - t) + T_mm * t
						Q.y += 1.35 * s_c * s_c * (2.0 - s_c)
						Q += N_mm * (H_rim[min(gj, 16 - gj)] * rim_env + fold[abs(gj - 8)] * f_env)
						R_grid[k][gj] = origin + rot_y(Q * 0.001, yaw)
					}
				}

				wing_strip_col :: proc(
					gj, k: int,
					U, V: f32,
					is_stain: bool,
					w_base, hi, mid, sub, dp, stain_c, iv_tr: Vec4,
				) -> Vec4 {
					p := min(gj, 15 - gj)
					c := w_base
					switch p {
					case 0: c = hi
					case 1: c = sub
					case 2: c = hi
					case 3: c = dp
					case 4: c = mid
					}
					if is_stain && p >= 5 {
						x_s := (U - 0.57) / 0.205
						z_s := (V - 0.795) / 0.084
						r2 := (x_s + 0.32 * z_s) * (x_s + 0.32 * z_s) + z_s * z_s
						b_s := 0.5 + 0.5 * math.sin(91.0 * U + 17.0 * V)
						op := clamp((1.12 - r2) * 1.65, f32(0.0), f32(1.0)) * (0.36 + 0.24 * b_s)
						c = tint_rgb(c, stain_c, op)
					}
					c = tint_rgb(c, iv_tr, 0.06 + 0.16 * V * V)
					c = scale_rgb(c, 1.0 + 0.009 * math.sin(f32(17 * gj + 5 * k)))
					c.w = MAT_MATTE
					return c
				}

				emit_tri_oriented(m, P[ia], P[ib], R_grid[1][16], ref_w, wing_strip_col(15, 0, 0.95, 0.02, is_stain_face, w_base, xuan_hi, xuan_mid, sepia_sub, sepia_dp, stain_tint, ivory_tr))
				for gj in 0 ..< 16 {
					um := (u_lut[gj] + u_lut[gj + 1]) * 0.5
					c_r := wing_strip_col(gj, 0, um, 1.0 / 96.0, is_stain_face, w_base, xuan_hi, xuan_mid, sepia_sub, sepia_dp, stain_tint, ivory_tr)
					emit_tri_oriented(m, P[ia], R_grid[1][gj + 1], R_grid[1][gj], ref_w, c_r)
				}
				for k in 1 ..< 31 {
					vm := (f32(k) + 0.5) / 32.0
					t0_k := f32(k) / 32.0
					t1_k := f32(k + 1) / 32.0
					rim_e0 := (1.0 - t0_k) * min(f32(1.0), 12.0 * t0_k)
					rim_e1 := (1.0 - t1_k) * min(f32(1.0), 12.0 * t1_k)
					for gj in 0 ..< 16 {
						um := (u_lut[gj] + u_lut[gj + 1]) * 0.5
						c_r := wing_strip_col(gj, k, um, vm, is_stain_face, w_base, xuan_hi, xuan_mid, sepia_sub, sepia_dp, stain_tint, ivory_tr)
						if gj == 1 || gj == 3 || gj == 12 || gj == 14 {
							// Pass-5 Singularity: Split translucent ivory/sepia fiber crease bevel on outer wing pleats!
							q0 := (R_grid[k][gj] + R_grid[k][gj + 1]) * 0.5 + ref_w * (0.000022 * rim_e0)
							q1 := (R_grid[k + 1][gj] + R_grid[k + 1][gj + 1]) * 0.5 + ref_w * (0.000022 * rim_e1)
							c_out := tint_rgb(c_r, ivory_tr, 0.48)
							c_in  := tint_rgb(c_r, sepia_dp, 0.31)
							ca_h := (gj < 8) ? c_out : c_in
							cb_h := (gj < 8) ? c_in  : c_out
							emit_tri_oriented(m, R_grid[k][gj], q0, q1, ref_w, ca_h)
							emit_tri_oriented(m, R_grid[k][gj], q1, R_grid[k + 1][gj], ref_w, ca_h)
							emit_tri_oriented(m, q0, R_grid[k][gj + 1], R_grid[k + 1][gj + 1], ref_w, cb_h)
							emit_tri_oriented(m, q0, R_grid[k + 1][gj + 1], q1, ref_w, cb_h)
						} else {
							emit_tri_oriented(m, R_grid[k][gj], R_grid[k][gj + 1], R_grid[k + 1][gj + 1], ref_w, c_r)
							emit_tri_oriented(m, R_grid[k][gj], R_grid[k + 1][gj + 1], R_grid[k + 1][gj], ref_w, c_r)
						}
					}
				}
				for gj in 0 ..< 16 {
					um := (u_lut[gj] + u_lut[gj + 1]) * 0.5
					c_r := wing_strip_col(gj, 31, um, 31.5 / 32.0, is_stain_face, w_base, xuan_hi, xuan_mid, sepia_sub, sepia_dp, stain_tint, ivory_tr)
					emit_tri_oriented(m, R_grid[31][gj], R_grid[31][gj + 1], curled_tip_w, ref_w, c_r)
				}
			}
		}
	}
}

// Open Thread-Bound Blue Silk *Analects* at {-0.68, cy, 0.02} (yaw = +0.18):
// Pass-4 Zenith: 24 layered fanned paper page-edges (`shuye`), authentic 4-hole white-silk stab-binding (`xianzhuangshu`),
// indigo silk corner guards w/ stitched hems, brighter Xiao-He cinnabar marginalia + 3 red `judou` proofreader circles,
// and a carved celadon-jade bar paperweight (`zhenzhi`) conformed gently to the upper-right blank margin!
@(private="file")
add_open_analects :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	bk := Vec3{-0.68, cy, 0.02}
	bk_yaw: f32 = +0.18

	book_blu   := Vec4{0.14, 0.23, 0.42, MAT_MATTE}
	piping     := Vec4{0.24, 0.36, 0.56, MAT_MATTE}
	silk_guard := Vec4{0.19, 0.32, 0.51, MAT_MATTE}
	gutter     := Vec4{0.07, 0.11, 0.18, MAT_MATTE}
	thread     := Vec4{0.975, 0.955, 0.865, MAT_MATTE}
	pages      := Vec4{0.925, 0.865, 0.72, MAT_MATTE}
	page_edg   := Vec4{0.78, 0.68, 0.50, MAT_MATTE}
	red_rule   := Vec4{0.68, 0.16, 0.11, MAT_MATTE}
	ink_col    := Vec4{0.10, 0.09, 0.10, MAT_MATTE}
	ribbon     := Vec4{0.76, 0.09, 0.06, MAT_GLAZED}
	gold       := Vec4{0.82, 0.61, 0.29, MAT_GLAZED}
	jade_pw    := Vec4{0.43, 0.68, 0.56, MAT_GLAZED}

	bk_pt :: proc(bk: Vec3, yaw: f32, p: Vec3) -> Vec3 {
		return bk + rot_y(p, yaw)
	}
	page_h :: proc(u, w: f32) -> f32 {
		a := clamp((u - 0.905) / 0.095, f32(0.0), f32(1.0))
		b := clamp((abs(w) - 0.850) / 0.150, f32(0.0), f32(1.0))
		curl := a * a * b * b * (0.0026 + 0.0006 * w)
		return 0.025 + 0.0048 * u + 0.0086 * math.sin(math.PI * u) - 0.0022 * u * u + 0.0008 * w * w + curl
	}

	add_stall_contact_rim(m, bk + Vec3{0, 0.002, 0}, 0.150, 0.110, bk_yaw, 0.012, ao_in, ao_out, true)

	// Beveled blue silk cover slab, crisp piping & recessed dark gutter
	add_beveled_box(m, bk + Vec3{0, 0.006, 0}, {0.296, 0.012, 0.216}, bk_yaw, 0.003, book_blu)
	add_beveled_box(m, bk + Vec3{0, 0.0125, 0}, {0.286, 0.001, 0.204}, bk_yaw, 0.0004, piping)
	add_beveled_box(m, bk + Vec3{0, 0.019, 0}, {0.012, 0.012, 0.192}, bk_yaw, 0.0008, gutter)

	// 4 Indigo Silk Triangular Corner Guards w/ Diagonal Hem Piping & 7 Inset White-Silk Stitches Each!
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			la := Vec3{sx * 0.142, 0.013, sz * 0.101}
			lb := Vec3{sx * 0.124, 0.013, sz * 0.101}
			lc := Vec3{sx * 0.142, 0.013, sz * 0.083}
			a := bk_pt(bk, bk_yaw, la)
			b := bk_pt(bk, bk_yaw, lb)
			c := bk_pt(bk, bk_yaw, lc)
			th := Vec3{0, 0.0008, 0}
			pts := [3]Vec3{a, b, c}
			for k in 0 ..< 3 {
				p := pts[k]
				q := pts[(k + 1) % 3]
				out_n := vec3_cross(q - p, Vec3{0, 1, 0}) * (sx * sz)
				emit_quad_oriented(m, p, q, q + th, p + th, out_n, silk_guard)
			}
			emit_tri_oriented(m, a + th, b + th, c + th, {0, 1, 0}, scale_rgb(silk_guard, 1.08))

			// Diagonal hem piping B -> C at y = 0.01391 (16x8 tube r = 0.00019)
			hpts: [17]Vec3
			hrad: [17]f32
			for k in 0 ..= 16 {
				t := f32(k) / 16.0
				lp := lb * (1.0 - t) + lc * t
				lp.y = 0.01391
				hpts[k] = bk_pt(bk, bk_yaw, lp)
				hrad[k] = 0.00019
			}
			add_tube_apex(m, hpts[:], hrad[:], 8, piping, true, true, false)

			// 7 Inset white-silk hem stitches offset toward corner A by 0.65mm
			in_dir := norm_safe(la - (lb + lc) * 0.5)
			for sk in 0 ..< 7 {
				tc := (f32(sk) + 0.5) / 7.0
				t0 := max(f32(0.02), tc - 0.032)
				t1 := min(f32(0.98), tc + 0.032)
				spts: [4]Vec3
				srad: [4]f32
				for q in 0 ..< 4 {
					tq := lerp_f32(t0, t1, f32(q) / 3.0)
					lp := lb * (1.0 - tq) + lc * tq + in_dir * 0.00065
					lp.y = 0.01401 + 0.00004 * math.sin(math.PI * f32(q) / 3.0)
					spts[q] = bk_pt(bk, bk_yaw, lp)
					srad[q] = 0.00013
				}
				add_tube_apex(m, spts[:], srad[:], 8, thread, true, true, false)
			}
		}
	}

	// Authentic 4-Hole White-Silk Thread Stab-Binding (`xianzhuangshu`) Along Indigo Spine!
	{
		hole_c := scale_rgb(gutter, 0.62)
		hz := [4]f32{-0.075, -0.025, 0.025, 0.075}
		for i in 0 ..< 4 {
			// 16-segment dark elliptical puncture disk at H_i
			hc := bk_pt(bk, bk_yaw, {-0.0036, 0.025055, hz[i]})
			for s in 0 ..< 16 {
				sn := (s + 1) % 16
				a0 := math.TAU * f32(s) / 16.0
				a1 := math.TAU * f32(sn) / 16.0
				p0 := bk_pt(bk, bk_yaw, {-0.0036 + 0.00128 * math.cos(a0), 0.025055, hz[i] + 0.00105 * math.sin(a0)})
				p1 := bk_pt(bk, bk_yaw, {-0.0036 + 0.00128 * math.cos(a1), 0.025055, hz[i] + 0.00105 * math.sin(a1)})
				emit_tri_oriented(m, hc, p1, p0, {0, 1, 0}, hole_c)
			}
			// 4 Transverse stitches arching across spine from hole H_i
			tpts: [25]Vec3
			trad: [25]f32
			for k in 0 ..= 24 {
				a := math.PI * f32(k) / 24.0
				tpts[k] = bk_pt(bk, bk_yaw, {-0.0036 * math.cos(a), 0.02465 + 0.00225 * math.sin(a), hz[i]})
				trad[k] = 0.00052
			}
			add_tube_apex(m, tpts[:], trad[:], 10, thread, true, true, false)
		}
		// 3 Longitudinal spine stitches connecting H_0->H_1->H_2->H_3
		for i in 0 ..< 3 {
			lpts: [25]Vec3
			lrad: [25]f32
			for k in 0 ..= 24 {
				t := f32(k) / 24.0
				lpts[k] = bk_pt(bk, bk_yaw, {-0.0036, 0.02465 + 0.00116 * math.sin(math.PI * t), hz[i] + 0.050 * t})
				lrad[k] = 0.00052
			}
			add_tube_apex(m, lpts[:], lrad[:], 10, thread, true, true, false)
		}
		// 2 End-return wrap stitches at head/tail (e = -1, +1)
		for e in ([2]f32{-1.0, 1.0}) {
			epts: [25]Vec3
			erad: [25]f32
			for k in 0 ..= 24 {
				t := f32(k) / 24.0
				s_pi := math.sin(math.PI * t)
				epts[k] = bk_pt(bk, bk_yaw, {-0.0036 + 0.0068 * s_pi, 0.02465 + 0.00158 * s_pi, e * (0.075 + 0.010 * s_pi + 0.003 * t)})
				erad[k] = 0.00052
			}
			add_tube_apex(m, epts[:], erad[:], 10, thread, true, true, false)
		}
		// Closed 32x8 elliptical silk binding tie at H_0
		kpts: [32]Vec3
		krad: [32]f32
		for k in 0 ..< 32 {
			a := math.TAU * f32(k) / 32.0
			kpts[k] = bk_pt(bk, bk_yaw, {-0.0036 + 0.00142 * math.cos(a), 0.02615, -0.075 + 0.00092 * math.sin(a)})
			krad[k] = 0.00024
		}
		add_tube_apex(m, kpts[:], krad[:], 8, scale_rgb(thread, 0.94), false, false, true)
	}

	// Curved arched multi-sheet open pages (48x32), 24 layered fanned paper strata (`shuye`), 7 vermilion column rules,
	// 3D raised ink brush strokes, 6 toroidal cinnabar `judou` rings & archaic dragon-fret celadon paperweight!
	NU :: 48
	NV :: 32
	rpage_base_y :: proc(x, z: f32) -> f32 {
		uf := clamp((abs(x) - 0.006) / 0.128, f32(0.0), f32(1.0)) * f32(NU)
		vf := clamp((z / 0.096 + 1.0) * 0.5, f32(0.0), f32(1.0)) * f32(NV)
		i0 := min(int(uf), NU - 1)
		j0 := min(int(vf), NV - 1)
		fx := uf - f32(i0)
		fz := vf - f32(j0)
		u0, u1 := f32(i0) / f32(NU), f32(i0 + 1) / f32(NU)
		w0, w1 := -1.0 + 2.0 * f32(j0) / f32(NV), -1.0 + 2.0 * f32(j0 + 1) / f32(NV)
		ha := page_h(u0, w0)
		hb := page_h(u1, w0)
		hc := page_h(u1, w1)
		hd := page_h(u0, w1)
		if fz >= fx {
			return (1.0 - fz) * ha + (fz - fx) * hd + fx * hc
		}
		return (1.0 - fx) * ha + (fx - fz) * hb + fz * hc
	}
	for s in ([2]f32{-1.0, 1.0}) {
		// 1. Curved open top page surface grid (shared indexed smooth normals!)
		gpts := make([]Vec3, (NU + 1) * (NV + 1), context.temp_allocator)
		for j in 0 ..= NV {
			v := f32(j) / f32(NV)
			w := 2.0 * v - 1.0
			lz := 0.096 * w
			for i in 0 ..= NU {
				u := f32(i) / f32(NU)
				lx := s * (0.006 + 0.128 * u)
				gpts[j * (NU + 1) + i] = bk_pt(bk, bk_yaw, {lx, page_h(u, w), lz})
			}
		}
		pstart := u32(len(m.verts))
		st := NU + 1
		for j in 0 ..= NV {
			j0, j1 := max(j - 1, 0), min(j + 1, NV)
			for i in 0 ..= NU {
				i0, i1 := max(i - 1, 0), min(i + 1, NU)
				u := f32(i) / f32(NU)
				du := (gpts[j * st + i1] - gpts[j * st + i0]) * 1000.0
				dv := (gpts[j1 * st + i] - gpts[j0 * st + i]) * 1000.0
				n := norm_safe(vec3_cross(dv, du), {0, 1, 0})
				if n.y < 0 { n = -n }
				pc := scale_rgb(pages, 0.93 + 0.07 * math.sin(math.PI * u))
				append(&m.verts, Vertex3D{gpts[j * st + i], n, pc, {u, f32(j) / f32(NV)}})
			}
		}
		for j in 0 ..< NV {
			for i in 0 ..< NU {
				a := pstart + u32(j * st + i)
				b := a + 1
				c := pstart + u32((j + 1) * st + i + 1)
				d := c - 1
				if s > 0 {
					append(&m.indices, a, d, c, a, c, b)
				} else {
					append(&m.indices, a, c, d, a, b, c)
				}
			}
		}

		// 2. Pass-4 Zenith: 24 Layered Fanned Individual Paper Page-Edges (`shuye`, 3 indexed rows/leaf, crisp seams!)
		LAYERS :: 24
		f_row := [3]f32{0.0, 0.72, 1.0}
		sh_row := [3]f32{0.81, 1.115, 0.91}
		fe_pos := make([]Vec3, (NV + 1) * 3, context.temp_allocator)
		fe_ref := make([]Vec3, (NV + 1) * 3, context.temp_allocator)
		fe_col := make([]Vec4, (NV + 1) * 3, context.temp_allocator)
		ht_pos := make([]Vec3, (NU + 1) * 3, context.temp_allocator)
		ht_ref := make([]Vec3, (NU + 1) * 3, context.temp_allocator)
		ht_col := make([]Vec4, (NU + 1) * 3, context.temp_allocator)

		fore_ref := rot_y({s, 0, 0}, bk_yaw)
		for li in 0 ..< LAYERS {
			l_mod3 := f32(li % 3)
			l_mod4 := f32(li % 4)
			// Fore-edge (u = 1, j = 0..NV)
			for q in 0 ..< 3 {
				t := (f32(li) + f_row[q]) / f32(LAYERS)
				d_t := ((li == 0 && q == 0) || (li == LAYERS - 1 && q == 2)) ? f32(0.0) : (0.00112 * math.sin(math.PI * t) + 0.00018 * math.sin(7.0 * math.PI * t))
				D := d_t + ((q == 1) ? (0.00024 + 0.000035 * l_mod3) : f32(0.0))
				rc := scale_rgb(page_edg, sh_row[q] + 0.018 * l_mod4)
				for j in 0 ..= NV {
					w := -1.0 + 2.0 * f32(j) / f32(NV)
					y := lerp_f32(0.013, page_h(1.0, w), t)
					idx := q * (NV + 1) + j
					fe_pos[idx] = bk_pt(bk, bk_yaw, {s * (0.134 + D), y, w * (0.096 + D)})
					fe_ref[idx] = fore_ref
					fe_col[idx] = rc
				}
			}
			z3_add_conformal_grid(m, NV, 2, fe_pos, fe_ref, fe_col)

			// Head & Tail edges (wz = -1, +1; i = 0..NU)
			for wz in ([2]f32{-1.0, 1.0}) {
				z_ref := rot_y({0, 0, wz}, bk_yaw)
				for q in 0 ..< 3 {
					t := (f32(li) + f_row[q]) / f32(LAYERS)
					d_t := ((li == 0 && q == 0) || (li == LAYERS - 1 && q == 2)) ? f32(0.0) : (0.00112 * math.sin(math.PI * t) + 0.00018 * math.sin(7.0 * math.PI * t))
					D := d_t + ((q == 1) ? (0.00024 + 0.000035 * l_mod3) : f32(0.0))
					rc := scale_rgb(page_edg, sh_row[q] + 0.018 * l_mod4)
					for i in 0 ..= NU {
						u := f32(i) / f32(NU)
						u2 := u * u
						u4 := u2 * u2
						y := lerp_f32(0.013, page_h(u, wz), t)
						idx := q * (NU + 1) + i
						ht_pos[idx] = bk_pt(bk, bk_yaw, {s * (0.006 + 0.128 * u + D * u4), y, wz * (0.096 + D)})
						ht_ref[idx] = z_ref
						ht_col[idx] = rc
					}
				}
				z3_add_conformal_grid(m, NU, 2, ht_pos, ht_ref, ht_col)
			}
		}

		// Helper to emit a thin conforming strip on curved page surface H(u, w) + lift
		emit_page_strip :: proc(m: ^Mesh_Data, bk: Vec3, yaw, s, u0, w0, u1, w1, half_w, lift: f32, col: Vec4) {
			x0 := s * (0.006 + 0.128 * u0)
			z0 := 0.096 * w0
			x1 := s * (0.006 + 0.128 * u1)
			z1 := 0.096 * w1
			dx, dz := x1 - x0, z1 - z0
			dl := math.sqrt(dx * dx + dz * dz)
			if dl < 1e-6 { return }
			px, pz := -dz / dl * half_w, dx / dl * half_w
			y0 := page_h(u0, w0) + lift
			y1 := page_h(u1, w1) + lift
			a := bk + rot_y({x0 - px, y0, z0 - pz}, yaw)
			b := bk + rot_y({x0 + px, y0, z0 + pz}, yaw)
			c := bk + rot_y({x1 + px, y1, z1 + pz}, yaw)
			d := bk + rot_y({x1 - px, y1, z1 - pz}, yaw)
			emit_quad_oriented(m, a, b, c, d, {0, 1, 0}, col)
		}

		// 3. Vermilion red classical woodblock border & 7 vertical column rules conforming smoothly to page arch
		for seg in 0 ..< 16 {
			ua := lerp_f32(0.10, 0.90, f32(seg) / 16.0)
			ub := lerp_f32(0.10, 0.90, f32(seg + 1) / 16.0)
			emit_page_strip(m, bk, bk_yaw, s, ua, -0.84, ub, -0.84, 0.00085, 0.00035, red_rule)
			emit_page_strip(m, bk, bk_yaw, s, ua,  0.84, ub,  0.84, 0.00085, 0.00035, red_rule)
		}
		for col_i in 0 ..= 7 {
			uc := lerp_f32(0.10, 0.90, f32(col_i) / 7.0)
			rw: f32 = (col_i == 0 || col_i == 7) ? 0.00085 : 0.00038
			for seg in 0 ..< 10 {
				wa := lerp_f32(-0.84, 0.84, f32(seg) / 10.0)
				wb := lerp_f32(-0.84, 0.84, f32(seg + 1) / 10.0)
				emit_page_strip(m, bk, bk_yaw, s, uc, wa, uc, wb, rw, 0.00035, red_rule)
			}
		}

		// 4. Pass-5 Singularity: Crisp 3D Raised Dark-Ink Vertical Calligraphic Brush-Stroke Bars (7x5 + skirts!)
		{
			emit_3d_ink_stroke :: proc(m: ^Mesh_Data, bk: Vec3, yaw, s, u0, w0, u1, w1: f32, stroke_id: int, seed: u32, ink_c: Vec4) {
				ax := s * (0.006 + 0.128 * u0)
				az := 0.096 * w0
				bx := s * (0.006 + 0.128 * u1)
				bz := 0.096 * w1
				dx, dz := bx - ax, bz - az
				L := math.sqrt(dx * dx + dz * dz)
				if L < 1e-6 { return }
				tx, tz := dx / L, dz / L
				qx, qz := -tz, tx
				k := hash_u32(seed + u32(stroke_id * 17))
				NI :: 6; NJ :: 4
				st_k := NI + 1
				spos: [(NI + 1) * (NJ + 1)]Vec3
				sref: [(NI + 1) * (NJ + 1)]Vec3
				scol: [(NI + 1) * (NJ + 1)]Vec4
				for j in 0 ..= NJ {
					q := f32(j) / 2.0 - 1.0
					col_j := scale_rgb(ink_c, 0.72 + 0.20 * q * q + 0.13 * k)
					for i in 0 ..= NI {
						t := f32(i) / f32(NI)
						st_p := math.sin(math.PI * t)
						W := 0.00068 * (0.84 + 0.24 * k) * (0.42 + 0.58 * math.sin(math.PI * (0.09 + 0.82 * t))) * (1.14 - 0.32 * t)
						lx := ax + dx * t + qx * (W * q + 0.00017 * (2.0 * k - 1.0) * st_p) + tx * (0.00014 * q * (1.0 - 2.0 * t))
						lz := az + dz * t + qz * (W * q + 0.00017 * (2.0 * k - 1.0) * st_p) + tz * (0.00014 * q * (1.0 - 2.0 * t))
						ly := rpage_base_y(lx, lz) + 0.000055 + 0.000035 * f32(stroke_id) + 0.00031 * (1.0 - q * q) * (0.64 + 0.36 * st_p)
						idx := j * st_k + i
						spos[idx] = bk + rot_y({lx, ly, lz}, yaw)
						sref[idx] = {0, 1, 0}
						scol[idx] = col_j
					}
				}
				z3_add_conformal_grid(m, NI, NJ, spos[:], sref[:], scol[:])
				// Drop crisp hard-edge dark ink skirts to page floor along long edges (j=0 and j=NJ)
				sk_c := scale_rgb(ink_c, 0.65)
				for i in 0 ..< NI {
					p0 := spos[i]; p1 := spos[i + 1]
					emit_quad_oriented(m, p0, p1, p1 - Vec3{0, 0.00024, 0}, p0 - Vec3{0, 0.00024, 0}, rot_y({-qx, 0, -qz}, yaw), sk_c)
					r0 := spos[NJ * st_k + i]; r1 := spos[NJ * st_k + i + 1]
					emit_quad_oriented(m, r0, r0 - Vec3{0, 0.00024, 0}, r1 - Vec3{0, 0.00024, 0}, r1, rot_y({qx, 0, qz}, yaw), sk_c)
				}
			}

			for col_i in 0 ..< 7 {
				uc := 0.10 + 0.80 * (f32(col_i) + 0.5) / 7.0
				n_glyphs := (col_i == 6) ? 7 : 11
				for gi in 0 ..< n_glyphs {
					wc := -0.73 + 0.146 * f32(gi)
					seed := u32(col_i * 37 + gi * 19 + (s > 0 ? 11 : 3))
					emit_3d_ink_stroke(m, bk, bk_yaw, s, uc, wc - 0.036, uc, wc + 0.036, 0, seed, ink_col)
					emit_3d_ink_stroke(m, bk, bk_yaw, s, uc - 0.029, wc - 0.021, uc + 0.028, wc - 0.024, 1, seed, ink_col)
					if hash_u32(seed + 5) > 0.25 {
						emit_3d_ink_stroke(m, bk, bk_yaw, s, uc - 0.024, wc + 0.004, uc + 0.023, wc + 0.001, 2, seed, ink_col)
					}
					if hash_u32(seed + 9) > 0.35 {
						emit_3d_ink_stroke(m, bk, bk_yaw, s, uc - 0.015, wc + 0.012, uc - 0.030, wc + 0.035, 3, seed, ink_col)
						emit_3d_ink_stroke(m, bk, bk_yaw, s, uc + 0.010, wc + 0.012, uc + 0.028, wc + 0.032, 4, seed, ink_col)
					}
				}
			}
		}

		// 4B. Pass-5 Singularity: Vivid Cinnabar Xiao-He Margin Annotations + 6 Raised 3D Toroidal `judou` Rings!
		{
			note := Vec4{0.88, 0.095, 0.038, MAT_MATTE}
			if s < 0 {
				note_wc   := [3]f32{-0.690, -0.245, 0.310}
				note_lens := [3]int{3, 4, 3}
				strokes   := [5][6]f32{
					{-0.018, -0.020, +0.016, -0.024, 0.00031, 0.00038},
					{+0.003, -0.029, -0.002, +0.025, 0.00039, 0.00046},
					{-0.015, -0.003, +0.014, +0.001, 0.00028, 0.00054},
					{-0.004, +0.006, -0.020, +0.024, 0.00030, 0.00062},
					{+0.006, +0.008, +0.019, +0.020, 0.00025, 0.00070},
				}
				for gr in 0 ..< 3 {
					for gi in 0 ..< note_lens[gr] {
						w_n := note_wc[gr] + 0.076 * f32(gi)
						u_n := 0.950 + 0.002 * math.sin(2.3 * f32(gi))
						for st_s in strokes {
							emit_page_strip(m, bk, bk_yaw, s, u_n + st_s[0], w_n + st_s[1], u_n + st_s[2], w_n + st_s[3], st_s[4] * 1.38, st_s[5], note)
						}
					}
				}
			}
			// 3 Raised 3D toroidal cinnabar `judou` punctuation rings per page (right-page rings clear jade bar!)
			judou_w := (s < 0) ? [3]f32{-0.785, -0.340, 0.215} : [3]f32{0.020, 0.315, 0.665}
			JA :: 48; JB :: 10
			jpos := make([]Vec3, JA * JB, context.temp_allocator)
			jref := make([]Vec3, JA * JB, context.temp_allocator)
			jcol := make([]Vec4, JA * JB, context.temp_allocator)
			for cw in judou_w {
				for i in 0 ..< JA {
					a := math.TAU * f32(i) / f32(JA)
					ca, sa := math.cos(a), math.sin(a)
					for j in 0 ..< JB {
						b := math.TAU * f32(j) / f32(JB)
						cb, sb := math.cos(b), math.sin(b)
						rr := 0.00228 + 0.00036 * cb
						lx := s * (0.006 + 0.128 * 0.950 + rr * ca)
						lz := 0.096 * cw + 0.97 * rr * sa
						ly := rpage_base_y(lx, lz) + 0.00022 + 0.00025 * sb
						idx := i * JB + j
						jpos[idx] = bk_pt(bk, bk_yaw, {lx, ly, lz})
						jref[idx] = rot_y(norm_safe({s * ca * cb, sb, sa * cb}), bk_yaw)
						jcol[idx] = scale_rgb(note, 0.88 + 0.12 * sb + 0.045 * math.cos(3.0 * a))
					}
				}
				z3_add_wrapped_grid(m, JB, JA, jpos, jref, jcol, true, true)
			}
		}

		// 4C. Pass-5 Singularity: Carved Celadon-Jade Bar Paperweight (`zhenzhi`) w/ Archaic Dragon-Fret Relief (s > 0)!
		if s > 0 {
			map_rrect :: proc(u, v, hx, hz, cr: f32) -> (rx, rz: f32) {
				rx = u * hx
				rz = v * hz
				bx := hx - cr
				bz := hz - cr
				ax, az := abs(rx), abs(rz)
				if ax > bx && az > bz {
					ox, oz := ax - bx, az - bz
					mc := max(ox / max(cr, 1e-6), oz / max(cr, 1e-6))
					ec := math.sqrt(ox * ox + oz * oz)
					if ec > 1e-8 {
						sc := (mc * cr) / ec
						ox *= sc
						oz *= sc
					}
					rx = (rx >= 0) ? (bx + ox) : -(bx + ox)
					rz = (rz >= 0) ? (bz + oz) : -(bz + oz)
				}
				return
			}

			PW_CX :: f32(0.128)
			PW_CZ :: f32(-0.049)
			PW_HX :: f32(0.0044)
			PW_HZ :: f32(0.0260)
			PW_CR :: f32(0.00165)
			GX :: 24
			GZ :: 128
			PERIM :: 2 * (GX + GZ) // 304 perimeter samples matching top grid boundary identically!

			p_uv: [PERIM][2]f32
			{
				pi := 0
				for ix in 0 ..< GX { p_uv[pi] = {-1.0 + 2.0 * f32(ix) / f32(GX), -1.0}; pi += 1 }
				for iz in 0 ..< GZ { p_uv[pi] = { 1.0, -1.0 + 2.0 * f32(iz) / f32(GZ)}; pi += 1 }
				for ix in 0 ..< GX { p_uv[pi] = { 1.0 - 2.0 * f32(ix) / f32(GX),  1.0}; pi += 1 }
				for iz in 0 ..< GZ { p_uv[pi] = {-1.0,  1.0 - 2.0 * f32(iz) / f32(GZ)}; pi += 1 }
			}

			rings_cfg := [4][2]f32{{0.0006, 0.0}, {0.0, 0.00065}, {0.0, 0.0044}, {0.00075, 0.0052}}
			ring_cols := [4]Vec4{scale_rgb(jade_pw, 0.84), jade_pw, jade_pw, scale_rgb(jade_pw, 1.12)}
			rpos := make([]Vec3, 4 * PERIM, context.temp_allocator)
			rref := make([]Vec3, 4 * PERIM, context.temp_allocator)
			rcol := make([]Vec4, 4 * PERIM, context.temp_allocator)

			for ri in 0 ..< 4 {
				ins, ht := rings_cfg[ri][0], rings_cfg[ri][1]
				hxr, hzr, crr := PW_HX - ins, PW_HZ - ins, max(PW_CR - ins, f32(0.0002))
				for k in 0 ..< PERIM {
					rx, rz := map_rrect(p_uv[k][0], p_uv[k][1], hxr, hzr, crr)
					lx, lz := PW_CX + rx, PW_CZ + rz
					ly := rpage_base_y(lx, lz) + ht
					idx := ri * PERIM + k
					rpos[idx] = bk_pt(bk, bk_yaw, {lx, ly, lz})
					out_y: f32 = (ri == 0) ? -0.35 : ((ri == 3) ? 0.55 : 0.0)
					rref[idx] = rot_y(norm_safe({rx / hxr, out_y, rz / hzr}), bk_yaw)
					rcol[idx] = ring_cols[ri]
				}
			}
			z3_add_wrapped_grid(m, PERIM, 3, rpos, rref, rcol, true, false)

			// Bottom conformed cap (shared exact boundary w/ ring 0, downward normal -Y)
			{
				bc_p := bk_pt(bk, bk_yaw, {PW_CX, rpage_base_y(PW_CX, PW_CZ), PW_CZ})
				bc_c := scale_rgb(jade_pw, 0.72)
				bc_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{bc_p, {0, -1, 0}, bc_c, {0.5, 0.5}})
				brim := u32(len(m.verts))
				for k in 0 ..< PERIM {
					append(&m.verts, Vertex3D{rpos[k], {0, -1, 0}, bc_c, {0.5, 0.5}})
				}
				for k in 0 ..< PERIM {
					kn := (k + 1) % PERIM
					z3_append_tri_idx(m, bc_i, brim + u32(k), brim + u32(kn))
				}
			}

			// Top carved 24 x 128 archaic dragon-fret celadon-jade relief surface (shared exact boundary w/ ring 3!)
			{
				hxt, hzt, crt := PW_HX - 0.00075, PW_HZ - 0.00075, PW_CR - 0.00075
				tpos := make([]Vec3, (GX + 1) * (GZ + 1), context.temp_allocator)
				tref := make([]Vec3, (GX + 1) * (GZ + 1), context.temp_allocator)
				tcol := make([]Vec4, (GX + 1) * (GZ + 1), context.temp_allocator)
				jade_hi  := scale_rgb(jade_pw, 1.12)
				fret_mm := [9][2]f32{
					{-2.5, -4.0}, {-2.5, -2.0}, { 2.1, -2.0}, { 2.1,  2.4},
					{-1.3,  2.4}, {-1.3, -0.5}, { 0.6, -0.5}, { 0.6,  0.9}, {-0.2, 0.9},
				}
				for iz in 0 ..= GZ {
					v := -1.0 + 2.0 * f32(iz) / f32(GZ)
					for ix in 0 ..= GX {
						u := -1.0 + 2.0 * f32(ix) / f32(GX)
						rx, rz := map_rrect(u, v, hxt, hzt, crt)
						lx, lz := PW_CX + rx, PW_CZ + rz
						d_edge := min(hxt - abs(rx), hzt - abs(rz))
						fade_e := (ix == 0 || ix == GX || iz == 0 || iz == GZ) ? f32(0.0) : clamp(d_edge / 0.0012, f32(0.0), f32(1.0))
						X_mm := rx * 1000.0
						Z_mm := rz * 1000.0
						cell := clamp(int(math.floor((Z_mm + 24.0) / 8.0)), 0, 5)
						v_mm := Z_mm + 20.0 - 8.0 * f32(cell)
						h_mm := (cell % 2 == 0) ? X_mm : -X_mm
						d_min: f32 = 10.0
						for fi in 0 ..< 8 {
							d_min = min(d_min, z3_seg_dist_2d(h_mm, v_mm, fret_mm[fi][0], fret_mm[fi][1], fret_mm[fi + 1][0], fret_mm[fi + 1][1]))
						}
						eye_d := abs(math.sqrt((h_mm + 1.85) * (h_mm + 1.85) + (v_mm - 0.8) * (v_mm - 0.8)) - 0.40)
						G_f := clamp(1.0 - min(d_min, eye_d) / 0.31, f32(0.0), f32(1.0))
						R_f := clamp(1.0 - abs(d_min - 0.52) / 0.22, f32(0.0), f32(1.0))
						ly := rpage_base_y(lx, lz) + 0.0052 + fade_e * (0.00015 * R_f - 0.00034 * G_f)
						idx := iz * (GX + 1) + ix
						tpos[idx] = bk_pt(bk, bk_yaw, {lx, ly, lz})
						tref[idx] = {0, 1, 0}
						base_t := (ix == 0 || ix == GX || iz == 0 || iz == GZ) ? jade_hi : jade_pw
						tcol[idx] = scale_rgb(base_t, 1.0 + fade_e * (0.13 * R_f - 0.29 * G_f))
					}
				}
				z3_add_conformal_grid(m, GX, GZ, tpos, tref, tcol)
			}
		}
	}

	// 5. Pass-5 Singularity: Graceful Curled Crimson-and-Gold Woven Silk Ribbon Bookmark + 7-Strand Tassel!
	{
		RB_N :: 96
		RB_W :: 16
		st_r := RB_W + 1
		rb_b0 := [4]Vec3{{0.0, 25.7, 88.0}, {0.0, 26.1, 93.0}, {0.5, 27.1, 99.0}, {2.0, 25.8, 104.0}}
		rb_b1 := [4]Vec3{{2.0, 25.8, 104.0}, {3.5, 24.5, 109.0}, {6.0, 7.0, 112.0}, {8.0, 4.0, 116.0}}
		rb_b2 := [4]Vec3{{8.0, 4.0, 116.0}, {10.0, 1.0, 120.0}, {13.0, 1.0, 122.0}, {12.0, 0.9, 126.0}}
		rb_eval :: proc(b0, b1, b2: [4]Vec3, t: f32) -> Vec3 {
			ft := clamp(t, f32(0.0), f32(1.0)) * 3.0
			if ft < 1.0 {
				return cubic_bezier(b0[0], b0[1], b0[2], b0[3], ft) * 0.001
			} else if ft < 2.0 {
				return cubic_bezier(b1[0], b1[1], b1[2], b1[3], ft - 1.0) * 0.001
			}
			return cubic_bezier(b2[0], b2[1], b2[2], b2[3], ft - 2.0) * 0.001
		}
		top_p := make([]Vec3, (RB_N + 1) * st_r, context.temp_allocator)
		top_r := make([]Vec3, (RB_N + 1) * st_r, context.temp_allocator)
		top_c := make([]Vec4, (RB_N + 1) * st_r, context.temp_allocator)
		bot_p := make([]Vec3, (RB_N + 1) * st_r, context.temp_allocator)
		bot_r := make([]Vec3, (RB_N + 1) * st_r, context.temp_allocator)
		bot_c := make([]Vec4, (RB_N + 1) * st_r, context.temp_allocator)
		for i in 0 ..= RB_N {
			t := f32(i) / f32(RB_N)
			C := rb_eval(rb_b0, rb_b1, rb_b2, t)
			Cp := rb_eval(rb_b0, rb_b1, rb_b2, min(t + 0.002, f32(1.0)))
			Cm := rb_eval(rb_b0, rb_b1, rb_b2, max(t - 0.002, f32(0.0)))
			T_r := norm_safe((Cp - Cm) * 1000.0, {0, 0, 1})
			U_r := norm_safe(vec3_cross({0, 1, 0}, T_r), {1, 0, 0})
			N_r := norm_safe(vec3_cross(T_r, U_r), {0, 1, 0})
			if N_r.y < 0 { N_r = -N_r; U_r = -U_r }
			tw := 0.14 * math.sin(math.TAU * t) * math.sin(math.PI * t)
			ctw, stw := math.cos(tw), math.sin(tw)
			V_r := U_r * ctw + N_r * stw
			F_r := N_r * ctw - U_r * stw
			hw := 0.0042 * (1.0 + 0.045 * math.sin(3.0 * math.PI * t))
			for j in 0 ..= RB_W {
				q := f32(j) / 8.0 - 1.0
				dome := 0.00019 * (1.0 - q * q) * math.sin(3.0 * math.PI * t)
				is_gold_lane := (j == 1 || j == 2 || j == 14 || j == 15)
				col_t := is_gold_lane ? gold : ribbon
				idx := i * st_r + j
				top_p[idx] = bk_pt(bk, bk_yaw, C + V_r * (hw * q) + F_r * (dome + 0.00021))
				bot_p[idx] = bk_pt(bk, bk_yaw, C + V_r * (hw * q) + F_r * (dome - 0.00021))
				fw := rot_y(F_r, bk_yaw)
				top_r[idx] = fw
				bot_r[idx] = -fw
				top_c[idx] = col_t
				bot_c[idx] = scale_rgb(col_t, 0.72)
			}
		}
		z3_add_conformal_grid(m, RB_W, RB_N, top_p, top_r, top_c)
		z3_add_conformal_grid(m, RB_W, RB_N, bot_p, bot_r, bot_c)
		// Close ribbon selvages & front/back ends cleanly
		for i in 0 ..< RB_N {
			emit_quad_oriented(m, top_p[i * st_r], bot_p[i * st_r], bot_p[(i + 1) * st_r], top_p[(i + 1) * st_r], {-1, 0, 0}, ribbon)
			emit_quad_oriented(m, top_p[i * st_r + RB_W], top_p[(i + 1) * st_r + RB_W], bot_p[(i + 1) * st_r + RB_W], bot_p[i * st_r + RB_W], {1, 0, 0}, ribbon)
		}
		for j in 0 ..< RB_W {
			emit_quad_oriented(m, top_p[j], top_p[j + 1], bot_p[j + 1], bot_p[j], {0, 0, -1}, ribbon)
			emit_quad_oriented(m, top_p[RB_N * st_r + j], bot_p[RB_N * st_r + j], bot_p[RB_N * st_r + j + 1], top_p[RB_N * st_r + j + 1], {0, 0, 1}, ribbon)
		}
		// Agent 073 audited clearance fix: gold bead center at h = 0.0023 (r = 0.0020 -> >= 0.3mm counter clearance!)
		add_sphere_clean(m, bk_pt(bk, bk_yaw, {0.012, 0.0023, 0.126}), 0.0020, 6, 12, gold)
		for si in 0 ..< 7 {
			for j in 0 ..< 3 {
				tpts: [25]Vec3
				trad: [25]f32
				for k in 0 ..= 24 {
					t := f32(k) / 24.0
					lx := 0.012 + 0.00105 * f32(si - 3) * (1.0 + 0.65 * t)
					ly := 0.0006 + 0.0008 * (1.0 - t)
					lz := 0.126 + 0.011 * t
					a := 4.0 * math.PI * t + math.TAU * f32(j) / 3.0
					R_b := 0.00028 - 0.00007 * t
					tpts[k] = bk_pt(bk, bk_yaw, {lx + R_b * math.cos(a), ly + R_b * math.sin(a), lz})
					trad[k] = 0.00017 - 0.00004 * t
				}
				add_tube_apex(m, tpts[:], trad[:], 6, scale_rgb(ribbon, 0.82 + 0.12 * f32(j)), true, true, false)
			}
		}
	}
}

// Pass-4 Zenith Storytelling Counter Prop -- Lao Gu's Duan-Stone Inkstone (`yantai`, 96-seg deeper purple-veined pool,
// 12 carved cloud-scroll border curls, glossy wet ink sheen plane), resting black pine-soot inkstick (`moding`) w/
// gilt `SAN`/`SHAN` relief bars, 3-peak celadon brush-rest (`bishan`) & 40-seg spotted-bamboo wolfhair brush at {-0.70, cy, -0.22}!
@(private="file")
add_apex_yantai :: proc(m: ^Mesh_Data, cy: f32) {
	O := Vec3{-0.700, cy, -0.220}
	pt_mm :: proc(O: Vec3, x, y, z: f32) -> Vec3 {
		return O + Vec3{x, y, z} * 0.001
	}

	duan   := Vec4{0.215, 0.174, 0.218, MAT_GLAZED}
	vein   := Vec4{0.346, 0.269, 0.296, MAT_GLAZED}
	ink    := Vec4{0.026, 0.022, 0.035, MAT_GLAZED}
	sheen  := Vec4{0.102, 0.088, 0.126, MAT_GLAZED}
	moding := Vec4{0.039, 0.032, 0.043, MAT_MATTE}
	gilt   := Vec4{0.818, 0.583, 0.224, MAT_GLAZED}
	jade   := Vec4{0.493, 0.735, 0.642, MAT_GLAZED}
	cane   := Vec4{0.708, 0.482, 0.228, MAT_BAMBOO}
	hair   := Vec4{0.142, 0.105, 0.084, MAT_MATTE}

	// 1. 96-Sector Carved Elliptical Duan-Stone Inkstone (`yantai`) w/ Deeper Purple-Veined Ink Pool & 12 Cloud-Scroll Curls!
	{
		YS :: 96
		NR :: 18
		prof := [NR][4]f32{
			{23.0, 34.0,  0.00,   0.0},
			{25.0, 36.0,  1.00,   0.0},
			{26.0, 37.0,  2.50,   0.0},
			{26.0, 37.0, 10.00,   0.0},
			{25.6, 36.6, 11.25,   0.0},
			{24.5, 35.5, 12.50,   0.0},
			{23.0, 34.0, 13.00,   0.0},
			{22.0, 33.0, 12.50,   0.0},
			{20.0, 30.0, 12.00,   0.0},
			{17.0, 17.0, 11.40, -10.0},
			{16.0, 16.0, 10.60, -10.0},
			{15.5, 15.5,  9.60, -10.0},
			{15.0, 15.0,  8.30, -10.0},
			{14.5, 14.5,  6.90, -10.0},
			{14.0, 14.0,  6.20, -10.0}, // Deep glossy ink pool boundary
			{13.65, 13.65, 6.02, -10.0},
			{13.1, 13.1,  5.94, -10.0},
			{12.5, 12.5,  5.90, -10.0},
		}
		ypos := make([]Vec3, NR * YS, context.temp_allocator)
		yref := make([]Vec3, NR * YS, context.temp_allocator)
		ycol := make([]Vec4, NR * YS, context.temp_allocator)
		for ri in 0 ..< NR {
			rx, rz, yy, oz := prof[ri][0], prof[ri][1], prof[ri][2], prof[ri][3]
			is_ink := (ri >= 14)
			for i in 0 ..< YS {
				t := math.TAU * f32(i) / f32(YS)
				ct, st := math.cos(t), math.sin(t)
				dy_rel := (ri >= 5 && ri <= 7) ? (0.22 * math.cos(6.0 * t) + 0.10 * math.sin(12.0 * t) + 0.045 * math.cos(24.0 * t)) : f32(0.0)
				idx := ri * YS + i
				ypos[idx] = pt_mm(O, -4.0 + rx * ct, yy + dy_rel, oz + rz * st)
				if ri <= 4 {
					yref[idx] = norm_safe({ct, (ri <= 1) ? f32(-0.4) : f32(0.0), st})
				} else if ri <= 8 || is_ink {
					yref[idx] = {0, 1, 0}
				} else {
					yref[idx] = norm_safe({-ct, 0.35, -st})
				}
				col := duan
				if is_ink {
					col = ink
				} else if ri == 6 {
					col = scale_rgb(vein, 0.86 + 0.08 * math.cos(6.0 * t))
				} else if ri == 8 {
					col = scale_rgb(duan, 0.90)
				} else if ri >= 9 && ri <= 13 {
					qv := math.sin(5.0 * t + 0.47 * f32(ri) + 0.38 * math.sin(11.0 * t))
					col = (abs(qv) < 0.19) ? vein : scale_rgb(duan, 0.84)
				}
				ycol[idx] = col
			}
		}
		z3_add_wrapped_grid(m, YS, NR - 1, ypos, yref, ycol, true, false)

		// Bottom center fan (-Y) and deep glossy ink pool center fan (+Y)
		c_bot := pt_mm(O, -4.0, 0.0, 0.0)
		c_ink := pt_mm(O, -4.0, 5.90, -10.0)
		bot_col := scale_rgb(duan, 0.78)
		bc_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_bot, {0, -1, 0}, bot_col, {0.5, 0.5}})
		brim := u32(len(m.verts))
		for i in 0 ..< YS {
			append(&m.verts, Vertex3D{ypos[i], {0, -1, 0}, bot_col, {0.5, 0.5}})
		}
		ic_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_ink, {0, 1, 0}, ink, {0.5, 0.5}})
		irim := u32(len(m.verts))
		for i in 0 ..< YS {
			append(&m.verts, Vertex3D{ypos[(NR - 1) * YS + i], {0, 1, 0}, ink, {0.5, 0.5}})
		}
		for i in 0 ..< YS {
			j := (i + 1) % YS
			z3_append_tri_idx(m, bc_i, brim + u32(i), brim + u32(j))
			z3_append_tri_idx(m, ic_i, irim + u32(j), irim + u32(i))
		}

		// 12 Carved Cloud-Scroll Border Relief Curls (24 spans x 6 sides each!)
		for k in 0 ..< 12 {
			a_c := math.TAU * (f32(k) + 0.5) / 12.0
			cpts: [25]Vec3
			crad: [25]f32
			for i in 0 ..= 24 {
				u := f32(i) / 24.0
				b := math.TAU * 1.35 * u
				h := 1.12 - 0.90 * u
				t := a_c + h * math.cos(b) / 23.0
				d := h * math.sin(b)
				dy_r := 0.22 * math.cos(6.0 * t) + 0.10 * math.sin(12.0 * t) + 0.045 * math.cos(24.0 * t)
				cpts[i] = pt_mm(O, -4.0 + (23.0 + d) * math.cos(t), 13.08 + dy_r - 0.50 * abs(d), (34.0 + d) * math.sin(t))
				crad[i] = 0.000125
			}
			add_tube_apex(m, cpts[:], crad[:], 6, vein, true, true, false)
		}

		// Pass-5 Singularity: Carved Twin Facing Relief Cranes on Duan Inkstone Crest Rim!
		{
			Crane_Stroke :: struct {
				p: [4]Vec2,
				w, h: f32,
				is_crown: bool,
			}
			crane_strokes := [10]Crane_Stroke{
				{{{-1.20,  0.00}, {-0.40, -0.88}, { 1.60, -0.74}, { 2.70,  0.02}}, 0.300, 0.245, false},
				{{{-1.20,  0.00}, { 0.00,  0.65}, { 1.40,  0.62}, { 2.70,  0.02}}, 0.240, 0.220, false},
				{{{-1.10,  0.02}, {-2.20,  0.77}, {-2.70, -0.63}, {-3.45,  0.12}}, 0.145, 0.205, false},
				{{{-3.45,  0.12}, {-3.65,  0.40}, {-3.91,  0.35}, {-4.03,  0.14}}, 0.200, 0.235, true},
				{{{-4.03,  0.14}, {-4.33,  0.11}, {-4.65,  0.04}, {-4.95, -0.04}}, 0.085, 0.155, false},
				{{{ 2.35,  0.04}, { 3.12,  0.31}, { 3.77,  0.36}, { 4.45,  0.16}}, 0.130, 0.175, false},
				{{{-0.64,  0.04}, { 0.21,  0.74}, { 1.83,  0.84}, { 3.25,  0.72}}, 0.092, 0.185, false},
				{{{-0.33,  0.04}, { 0.21,  0.53}, { 1.83,  0.59}, { 3.47,  0.41}}, 0.092, 0.197, false},
				{{{-0.02,  0.04}, { 0.21,  0.32}, { 1.83,  0.34}, { 3.69,  0.10}}, 0.092, 0.209, false},
				{{{ 0.29,  0.04}, { 0.21,  0.11}, { 1.83,  0.09}, { 3.91, -0.21}}, 0.092, 0.221, false},
			}
			bez2 :: proc(p: [4]Vec2, q: f32) -> (pos, der: Vec2) {
				s := 1.0 - q
				s2 := s * s; q2 := q * q
				pos = p[0] * (s2 * s) + p[1] * (3.0 * s2 * q) + p[2] * (3.0 * s * q2) + p[3] * (q2 * q)
				der = (p[1] - p[0]) * (3.0 * s2) + (p[2] - p[1]) * (6.0 * s * q) + (p[3] - p[2]) * (3.0 * q2)
				return
			}
			CN_U :: 40; CN_V :: 8
			st_c := CN_U + 1
			cpos := make([]Vec3, st_c * (CN_V + 1), context.temp_allocator)
			cref := make([]Vec3, st_c * (CN_V + 1), context.temp_allocator)
			ccol := make([]Vec4, st_c * (CN_V + 1), context.temp_allocator)
			crown_hi := scale_rgb(vein, 1.12)
			for s_cr in ([2]f32{-1.0, 1.0}) {
				for cs in crane_strokes {
					for j in 0 ..= CN_V {
						b := f32(j) / 4.0 - 1.0
						omb2 := 1.0 - b * b
						sc := cs.is_crown ? tint_rgb(duan, crown_hi, 0.28 + 0.68 * omb2) : tint_rgb(duan, vein, 0.22 + 0.62 * omb2)
						for i in 0 ..= CN_U {
							q := f32(i) / f32(CN_U)
							bp, bd := bez2(cs.p, q)
							dl := math.sqrt(bd.x * bd.x + bd.y * bd.y)
							lat := (dl > 1e-6) ? Vec2{-bd.y / dl, bd.x / dl} : Vec2{0, 1}
							uv := bp + lat * (b * cs.w * (0.21 + 0.79 * math.sin(math.PI * q)))
							t_r := 1.5707963 + s_cr * (0.405 + uv.x / 23.0)
							d_r := uv.y
							dy_rel := 0.22 * math.cos(6.0 * t_r) + 0.10 * math.sin(12.0 * t_r) + 0.045 * math.cos(24.0 * t_r)
							idx := j * st_c + i
							cpos[idx] = pt_mm(O, -4.0 + (23.0 + d_r) * math.cos(t_r), 13.0 - 0.39 * abs(d_r) + dy_rel + 0.045 + cs.h * omb2, (34.0 + d_r) * math.sin(t_r))
							cref[idx] = {0, 1, 0}
							ccol[idx] = sc
						}
					}
					z3_add_conformal_grid(m, CN_U, CN_V, cpos, cref, ccol)
				}
			}
		}

		// Glossy Wet Ink Sheen Plane (32-sector rotated elliptical highlight in deep pool!)
		{
			sc_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{pt_mm(O, -7.2, 5.945, -12.0), {0, 1, 0}, sheen, {0.5, 0.5}})
			srim := u32(len(m.verts))
			cr_s, sr_s := math.cos(f32(-0.32)), math.sin(f32(-0.32))
			for i in 0 ..< 32 {
				a := math.TAU * f32(i) / 32.0
				ex, ez := 4.10 * math.cos(a), 0.82 * math.sin(a)
				rx := ex * cr_s - ez * sr_s
				rz := ex * sr_s + ez * cr_s
				append(&m.verts, Vertex3D{pt_mm(O, -7.2 + rx, 5.945, -12.0 + rz), {0, 1, 0}, sheen, {0.5, 0.5}})
			}
			for i in 0 ..< 32 {
				j := (i + 1) % 32
				z3_append_tri_idx(m, sc_i, srim + u32(j), srim + u32(i))
			}
		}
	}

	// 1B. Grounded Black Pine-Soot Inkstick (`moding`) w/ Gilt `SAN` & `SHAN` Relief Bars!
	{
		// 4 corner quarter-arcs x 6 intervals = 28 perimeter samples
		MP :: 28
		m_rings := [4][2]f32{{0.0, 0.20}, {0.25, 0.0}, {4.45, 0.0}, {4.80, 0.35}}
		m_cols  := [4]Vec4{scale_rgb(moding, 0.85), moding, moding, scale_rgb(moding, 1.15)}
		mpos := make([]Vec3, 4 * MP, context.temp_allocator)
		mref := make([]Vec3, 4 * MP, context.temp_allocator)
		mcol := make([]Vec4, 4 * MP, context.temp_allocator)
		cx_m, cz_m :: f32(29.5), f32(26.0)
		for ri in 0 ..< 4 {
			yy, ins := m_rings[ri][0], m_rings[ri][1]
			hx, hz := 4.5 - ins, 16.0 - ins
			cr := max(0.85 - ins, f32(0.15))
			bx, bz := hx - cr, hz - cr
			corners := [4][3]f32{
				{ bx,  bz, 0.0},
				{-bx,  bz, math.PI * 0.5},
				{-bx, -bz, math.PI},
				{ bx, -bz, math.PI * 1.5},
			}
			pi := 0
			for ci in 0 ..< 4 {
				for si in 0 ..= 6 {
					a := corners[ci][2] + (math.PI * 0.5) * f32(si) / 6.0
					rx := corners[ci][0] + cr * math.cos(a)
					rz := corners[ci][1] + cr * math.sin(a)
					idx := ri * MP + pi
					mpos[idx] = pt_mm(O, cx_m + rx, yy, cz_m + rz)
					out_y: f32 = (ri == 0) ? -0.4 : ((ri == 3) ? 0.5 : 0.0)
					mref[idx] = norm_safe({rx / hx, out_y, rz / hz})
					mcol[idx] = m_cols[ri]
					pi += 1
				}
			}
		}
		z3_add_wrapped_grid(m, MP, 3, mpos, mref, mcol, true, false)

		// Bottom (-Y) & Top (+Y) inkstick caps
		bc_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{pt_mm(O, cx_m, 0.0, cz_m), {0, -1, 0}, scale_rgb(moding, 0.78), {0.5, 0.5}})
		brim := u32(len(m.verts))
		for k in 0 ..< MP { append(&m.verts, Vertex3D{mpos[k], {0, -1, 0}, scale_rgb(moding, 0.78), {0.5, 0.5}}) }
		tc_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{pt_mm(O, cx_m, 4.80, cz_m), {0, 1, 0}, moding, {0.5, 0.5}})
		trim := u32(len(m.verts))
		for k in 0 ..< MP { append(&m.verts, Vertex3D{mpos[3 * MP + k], {0, 1, 0}, moding, {0.5, 0.5}}) }
		for k in 0 ..< MP {
			kn := (k + 1) % MP
			z3_append_tri_idx(m, bc_i, brim + u32(k), brim + u32(kn))
			z3_append_tri_idx(m, tc_i, trim + u32(kn), trim + u32(k))
		}

		// Raised gilt seal bars (`SAN` & `SHAN`, y = [4.80, 5.02], width 0.32mm, omitting buried bottoms)
		emit_gilt_bar :: proc(m: ^Mesh_Data, O: Vec3, x0, x1, z0, z1: f32, gilt_c: Vec4) {
			y0, y1 :: f32(4.80), f32(5.02)
			b0 := O + Vec3{x0, y0, z0} * 0.001; b1 := O + Vec3{x1, y0, z0} * 0.001
			b2 := O + Vec3{x1, y0, z1} * 0.001; b3 := O + Vec3{x0, y0, z1} * 0.001
			t0 := O + Vec3{x0, y1, z0} * 0.001; t1 := O + Vec3{x1, y1, z0} * 0.001
			t2 := O + Vec3{x1, y1, z1} * 0.001; t3 := O + Vec3{x0, y1, z1} * 0.001
			emit_quad_oriented(m, t0, t1, t2, t3, {0, 1, 0}, scale_rgb(gilt_c, 1.08))
			emit_quad_oriented(m, b0, b1, t1, t0, {0, 0, -1}, gilt_c)
			emit_quad_oriented(m, b1, b2, t2, t1, {1, 0, 0}, gilt_c)
			emit_quad_oriented(m, b2, b3, t3, t2, {0, 0, 1}, gilt_c)
			emit_quad_oriented(m, b3, b0, t0, t3, {-1, 0, 0}, gilt_c)
		}
		for s_h in ([3][3]f32{{27.4, 31.6, 15.0}, {27.8, 31.2, 18.0}, {27.0, 32.0, 21.0}}) {
			emit_gilt_bar(m, O, s_h[0], s_h[1], s_h[2] - 0.16, s_h[2] + 0.16, gilt)
		}
		for s_v in ([3][3]f32{{27.3, 28.0, 34.0}, {29.5, 25.0, 34.0}, {31.7, 28.0, 34.0}}) {
			emit_gilt_bar(m, O, s_v[0] - 0.16, s_v[0] + 0.16, s_v[1], s_v[2], gilt)
		}
		emit_gilt_bar(m, O, 27.14, 31.86, 34.0, 34.32, gilt)

		// Pass-5 Singularity: Embossed Arched Gilt Seal-Script Crowns (32 x 8) on All 7 SAN/SHAN Bars!
		{
			mod_bars := [7][4]f32{
				{27.40, 15.00, 31.60, 15.00}, {27.80, 18.00, 31.20, 18.00}, {27.00, 21.00, 32.00, 21.00},
				{27.30, 28.00, 27.30, 34.00}, {29.50, 25.00, 29.50, 34.00}, {31.70, 28.00, 31.70, 34.00},
				{27.14, 34.16, 31.86, 34.16},
			}
			MU :: 32; MV :: 8
			st_m := MU + 1
			epos := make([]Vec3, st_m * (MV + 1), context.temp_allocator)
			eref := make([]Vec3, st_m * (MV + 1), context.temp_allocator)
			ecol := make([]Vec4, st_m * (MV + 1), context.temp_allocator)
			for mb in mod_bars {
				ax, az, bx, bz := mb[0], mb[1], mb[2], mb[3]
				dx, dz := bx - ax, bz - az
				dl := math.sqrt(dx * dx + dz * dz)
				px, pz := -dz / max(dl, 1e-5), dx / max(dl, 1e-5)
				for j in 0 ..= MV {
					b := f32(j) / 4.0 - 1.0
					omb2 := 1.0 - b * b
					for i in 0 ..= MU {
						q := f32(i) / f32(MU)
						u_l := 0.035 + 0.93 * q
						lat := 0.112 * b + 0.018 * math.sin(math.TAU * q)
						xx := lerp_f32(ax, bx, u_l) + px * lat
						zz := lerp_f32(az, bz, u_l) + pz * lat
						yy := 5.035 + 0.074 * omb2 * math.sin(math.PI * q)
						idx := j * st_m + i
						epos[idx] = pt_mm(O, xx, yy, zz)
						eref[idx] = {0, 1, 0}
						ecol[idx] = scale_rgb(gilt, 0.86 + 0.29 * omb2 + 0.035 * math.sin(19.0 * q))
					}
				}
				z3_add_conformal_grid(m, MU, MV, epos, eref, ecol)
			}
		}
	}

	// 2. Tiny 3-Peak Celadon Porcelain Mountain Brush-Rest (`bishan`) with Crisp Ridges & Exact Saddle Tangency!
	{
		bprof := [11][2]f32{
			{27.0, 3.0}, {29.0, 8.0}, {32.0, 12.0}, {35.0, 8.0}, {38.0, 15.0},
			{40.0, 9.75}, {42.0, 8.65}, {44.0, 9.75}, {47.0, 14.0}, {50.0, 8.0}, {53.0, 3.0},
		}
		top_c := scale_rgb(jade, 1.06)
		bot_c := scale_rgb(jade, 0.84)
		for i in 0 ..< 10 {
			x0, y0 := bprof[i][0], bprof[i][1]
			x1, y1 := bprof[i + 1][0], bprof[i + 1][1]
			dx, dy := x1 - x0, y1 - y0
			t_ref := norm_safe({-dy, dx, 0}, {0, 1, 0})
			emit_quad_oriented(m, pt_mm(O, x0, y0, -6.0), pt_mm(O, x0, y0, 6.0), pt_mm(O, x1, y1, 6.0), pt_mm(O, x1, y1, -6.0), t_ref, top_c)
			emit_quad_oriented(m, pt_mm(O, x0, 0.0, -6.0), pt_mm(O, x1, 0.0, -6.0), pt_mm(O, x1, 0.0, 6.0), pt_mm(O, x0, 0.0, 6.0), {0, -1, 0}, bot_c)
			emit_quad_oriented(m, pt_mm(O, x0, 0.0, -6.0), pt_mm(O, x0, y0, -6.0), pt_mm(O, x1, y1, -6.0), pt_mm(O, x1, 0.0, -6.0), {0, 0, -1}, jade)
			emit_quad_oriented(m, pt_mm(O, x0, 0.0,  6.0), pt_mm(O, x1, 0.0,  6.0), pt_mm(O, x1, y1,  6.0), pt_mm(O, x0, y0,  6.0), {0, 0,  1}, jade)
		}
		emit_quad_oriented(m, pt_mm(O, 27.0, 0.0, -6.0), pt_mm(O, 27.0, 0.0, 6.0), pt_mm(O, 27.0, 3.0, 6.0), pt_mm(O, 27.0, 3.0, -6.0), {-1, 0, 0}, bot_c)
		emit_quad_oriented(m, pt_mm(O, 53.0, 0.0, -6.0), pt_mm(O, 53.0, 3.0, -6.0), pt_mm(O, 53.0, 3.0, 6.0), pt_mm(O, 53.0, 0.0, 6.0), { 1, 0, 0}, bot_c)
	}

	// 3. 40-Sector Spotted-Bamboo & Wet-Tipped Wolfhair Calligraphy Brush Cradled in Exact Saddle Tangency!
	//    Strictly split material bands (wet ink MAT_GLAZED | dry hair MAT_MATTE | ferrule MAT_GLAZED | bamboo MAT_BAMBOO)!
	{
		BS :: 40
		by_mm := f32(8.65 + 2.5 * math.sqrt(f32(1.0 + 0.55 * 0.55)))

		emit_brush_band :: proc(m: ^Mesh_Data, O: Vec3, by_mm: f32, knots: [][2]f32, mode: int, ink_c, hair_c, cane_c: Vec4) {
			nk := len(knots)
			if nk < 2 { return }
			gpos := make([]Vec3, nk * BS, context.temp_allocator)
			gref := make([]Vec3, nk * BS, context.temp_allocator)
			gcol := make([]Vec4, nk * BS, context.temp_allocator)
			cane_sp := scale_rgb(cane_c, 0.54)
			cane_nd := scale_rgb(cane_c, 0.72)
			for ki in 0 ..< nk {
				zm, rm := knots[ki][0], knots[ki][1]
				k_lo, k_hi := max(ki - 1, 0), min(ki + 1, nk - 1)
				dz := knots[k_hi][0] - knots[k_lo][0]
				dr := knots[k_hi][1] - knots[k_lo][1]
				is_node := (mode == 3) && (abs(zm + 24.0) < 0.6 || abs(zm - 31.0) < 0.6)
				for i in 0 ..< BS {
					a := math.TAU * f32(i) / f32(BS)
					ca, sa := math.cos(a), math.sin(a)
					idx := ki * BS + i
					gpos[idx] = O + Vec3{42.0 + rm * ca, by_mm + rm * sa, zm} * 0.001
					gref[idx] = norm_safe({ca * dz, sa * dz, -dr}, {ca, sa, 0})
					col := ink_c
					if mode == 1 {
						col = scale_rgb(hair_c, 0.90 + 0.09 * math.cos(13.0 * a))
					} else if mode == 3 {
						if is_node {
							col = cane_nd
						} else {
							q_sp := math.sin(7.0 * a + 0.39 * zm) + 0.46 * math.cos(13.0 * a - 0.77 * zm)
							col = (q_sp > 1.06) ? cane_sp : cane_c
						}
					}
					gcol[idx] = col
				}
			}
			z3_add_wrapped_grid(m, BS, nk - 1, gpos, gref, gcol, true, false)
		}

		// Band 0: Wet-ink tapered wolfhair tip (z = -52..-47, MAT_GLAZED)
		wet_k := [4][2]f32{{-52.0, 0.14}, {-51.0, 0.46}, {-49.0, 1.04}, {-47.0, 1.54}}
		emit_brush_band(m, O, by_mm, wet_k[:], 0, ink, hair, cane)

		// Band 1: Dry wolfhair belly (z = -47..-38, MAT_MATTE)
		dry_k := [4][2]f32{{-47.0, 1.54}, {-44.0, 2.00}, {-40.0, 2.20}, {-38.0, 2.15}}
		emit_brush_band(m, O, by_mm, dry_k[:], 1, ink, hair, cane)

		// Band 2: Lacquer ferrule (z = -38..-33, MAT_GLAZED)
		fer_k := [4][2]f32{{-38.0, 2.15}, {-37.0, 2.50}, {-34.0, 2.50}, {-33.0, 2.25}}
		emit_brush_band(m, O, by_mm, fer_k[:], 2, ink, hair, cane)

		// Band 3: Spotted-bamboo shaft w/ 2mm subdivided stations & exact r=2.5 saddle (z = -33..49, MAT_BAMBOO)
		shaft_k: [dynamic][2]f32
		defer delete(shaft_k)
		reserve(&shaft_k, 48)
		add_sub :: proc(dst: ^[dynamic][2]f32, z0, r0, z1, r1: f32) {
			steps := max(1, int((z1 - z0) * 0.5 + 0.5))
			for s in 0 ..< steps {
				t := f32(s) / f32(steps)
				append(dst, [2]f32{lerp_f32(z0, z1, t), lerp_f32(r0, r1, t)})
			}
		}
		add_sub(&shaft_k, -33.0, 2.25, -25.0, 2.25)
		append(&shaft_k, [2]f32{-25.0, 2.25}, [2]f32{-24.0, 2.50})
		add_sub(&shaft_k, -23.0, 2.25,  -8.0, 2.25)
		append(&shaft_k, [2]f32{-8.0, 2.25}, [2]f32{-6.0, 2.50}, [2]f32{6.0, 2.50})
		add_sub(&shaft_k,   8.0, 2.25,  30.0, 2.04)
		append(&shaft_k, [2]f32{30.0, 2.04}, [2]f32{31.0, 2.30})
		add_sub(&shaft_k,  32.0, 2.02,  48.0, 1.78)
		append(&shaft_k, [2]f32{48.0, 1.78}, [2]f32{49.0, 1.60})
		emit_brush_band(m, O, by_mm, shaft_k[:], 3, ink, hair, cane)

		// Flat end caps: wet ink tip (-Z, r=0.14) and bamboo butt (+Z, r=1.60)
		c_tip  := pt_mm(O, 42.0, by_mm, -52.0)
		c_butt := pt_mm(O, 42.0, by_mm,  49.0)
		butt_c := scale_rgb(cane, 0.85)
		for i in 0 ..< BS {
			j := (i + 1) % BS
			a0 := math.TAU * f32(i) / f32(BS)
			a1 := math.TAU * f32(j) / f32(BS)
			emit_tri_oriented(m, c_tip,  pt_mm(O, 42.0 + 0.14 * math.cos(a1), by_mm + 0.14 * math.sin(a1), -52.0), pt_mm(O, 42.0 + 0.14 * math.cos(a0), by_mm + 0.14 * math.sin(a0), -52.0), {0, 0, -1}, ink)
			emit_tri_oriented(m, c_butt, pt_mm(O, 42.0 + 1.60 * math.cos(a0), by_mm + 1.60 * math.sin(a0),  49.0), pt_mm(O, 42.0 + 1.60 * math.cos(a1), by_mm + 1.60 * math.sin(a1),  49.0), {0, 0,  1}, butt_c)
		}
	}
}

// Pass-4 Zenith: 160-Segment 16-Lobe Deeply Melon-Ribbed Celadon Porcelain Canister, Turned Rosewood Stopper Lid
// w/ Brass Inlays & Upright Ring Pull, Rotated Thick Xuan-Paper Calligraphed Label Slip, and True 3D Chinese
// Crimson `panzhang` Decorative Silk Knot w/ Twin Flowing Weighted Silk Tassels at {+0.28, cy, 0.28}!
@(private="file")
add_celadon_canister :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	can_c    := Vec3{+0.28, cy, 0.28}
	cel_bot  := Vec4{0.44, 0.65, 0.57, MAT_GLAZED}
	cel_top  := Vec4{0.54, 0.76, 0.68, MAT_GLAZED}
	rosewood := Vec4{0.245, 0.092, 0.052, MAT_WOOD}
	brass    := Vec4{0.80, 0.61, 0.25, MAT_GLAZED}
	brass_dk := Vec4{0.52, 0.38, 0.14, MAT_GLAZED}
	cinn_a   := Vec4{0.74, 0.16, 0.09, MAT_MATTE}
	cinn_b   := Vec4{0.54, 0.08, 0.05, MAT_MATTE}
	pan_red  := Vec4{0.72, 0.035, 0.055, MAT_MATTE}
	paper    := Vec4{0.92, 0.87, 0.75, MAT_MATTE}

	add_stall_contact_rim(m, can_c + Vec3{0, 0.002, 0}, 0.050, 0.050, 0, 0.016, ao_in, ao_out, false)

	// 1. 160-Sector Foot Ring + 65-Ring x 160-Sector Monotone-Hermite 16-Lobe Melon-Ribbed Celadon Body!
	foot_p := [5][2]f32{{0.043, 0.000}, {0.045, 0.0008}, {0.047, 0.0025}, {0.047, 0.0065}, {0.046, 0.009}}
	add_lathe_clean(m, can_c, foot_p[:], 160, scale_rgb(cel_bot, 0.84), true, false)

	{
		body_knots := [17][2]f32{
			{0.0460, 0.009}, {0.0510, 0.012}, {0.0570, 0.017}, {0.0620, 0.024},
			{0.0655, 0.034}, {0.0680, 0.046}, {0.0695, 0.060}, {0.0700, 0.074},
			{0.0698, 0.089}, {0.0690, 0.102}, {0.0678, 0.114}, {0.0670, 0.122},
			{0.0645, 0.132}, {0.0600, 0.141}, {0.0520, 0.152}, {0.0460, 0.162},
			{0.0480, 0.168},
		}
		q_prof: [97][2]f32
		n_sp := z3_monotone_hermite_profile(body_knots[:], 6, q_prof[:])
		CAN_S :: 256
		cnt := (n_sp + 1) * CAN_S
		bpos := make([]Vec3, cnt)
		bref := make([]Vec3, cnt)
		bcol := make([]Vec4, cnt)
		defer delete(bpos)
		defer delete(bref)
		defer delete(bcol)
		valley := Vec4{0.285, 0.525, 0.465, MAT_GLAZED}
		for ri in 0 ..= n_sp {
			r_y, y := q_prof[ri][0], q_prof[ri][1]
			E := smoothstep(0.009, 0.034, y) * (1.0 - smoothstep(0.132, 0.168, y))
			t_y := clamp((y - 0.009) / 0.159, f32(0.0), f32(1.0))
			glaze_y := mix_vec4(cel_bot, cel_top, t_y)
			glaze_y.w = MAT_GLAZED
			for j in 0 ..< CAN_S {
				a := math.TAU * f32(j) / f32(CAN_S)
				q := 16.0 * a
				cq := math.cos(q)
				g := 0.5 + 0.5 * cq
				R := r_y + E * (1.65 * cq - 0.35 * math.cos(2.0 * q) - 0.10) * 0.001
				ca, sa := math.cos(a), math.sin(a)
				idx := ri * CAN_S + j
				bpos[idx] = can_c + Vec3{R * ca, y, R * sa}
				bref[idx] = {ca, 0, sa}
				vc := tint_rgb(glaze_y, valley, E * (1.0 - g) * (1.0 - g) * 0.72)
				g2 := g * g
				crest := g2 * g2 * g2
				col_c := scale_rgb(vc, 1.0 + E * (0.095 * crest + 0.018 * math.sin(3.0 * q + 24.0 * y) * g))
				col_c.w = MAT_GLAZED
				bcol[idx] = col_c
			}
		}
		z3_add_wrapped_grid(m, CAN_S, n_sp, bpos, bref, bcol, true, false)
	}

	// 2. 160-Sector Turned Rosewood Stopper Lid + Twin Brass Inlay Toruses + Brass Socket & Upright Ring Pull!
	{
		lid_p := [16][2]f32{
			{0.0480, 0.1680}, {0.0510, 0.1690}, {0.0520, 0.1700}, {0.0520, 0.1720},
			{0.0510, 0.1730}, {0.0480, 0.1740}, {0.0480, 0.1750}, {0.0500, 0.1760},
			{0.0505, 0.1780}, {0.0500, 0.1800}, {0.0480, 0.1810}, {0.0440, 0.1820},
			{0.0370, 0.1830}, {0.0260, 0.1840}, {0.0130, 0.1845}, {0.0070, 0.1850},
		}
		lid_v0 := len(m.verts)
		add_lathe_clean(m, can_c, lid_p[:], 160, rosewood, false, true)
		for vi in lid_v0 ..< len(m.verts) {
			lp := m.verts[vi].pos - can_c
			a := math.atan2(lp.z, lp.x)
			grain := 0.96 + 0.04 * math.sin(7.0 * a + 380.0 * lp.y + 0.6 * math.sin(3.0 * a))
			m.verts[vi].color = scale_rgb(rosewood, grain)
		}
		add_torus_y(m, can_c + Vec3{0, 0.1745, 0}, 0.0483, 0.00065, 128, 8, brass)
		add_torus_y(m, can_c + Vec3{0, 0.1804, 0}, 0.0492, 0.00055, 128, 8, brass)

		sock_p := [5][2]f32{{0.0050, 0.185}, {0.0055, 0.186}, {0.0045, 0.187}, {0.0030, 0.188}, {0.0030, 0.189}}
		add_lathe_clean(m, can_c, sock_p[:], 48, brass_dk, false, true)
		add_torus_xy(m, can_c + Vec3{0, 0.196, 0}, 0.0070, 0.00115, 64, 12, brass, scale_rgb(brass, 1.16))
	}

	// 3. 72-Segment Twin-Strand Braided Cinnabar Silk Waist Cord (r = 70.6mm, y = 121mm) + Front Knot Ties!
	BRAID_N :: 72
	for strand in 0 ..< 2 {
		bpts: [BRAID_N + 1]Vec3
		brad: [BRAID_N + 1]f32
		phase := f32(strand) * math.PI
		for i in 0 ..= BRAID_N {
			a := math.TAU * f32(i) / f32(BRAID_N)
			q := 16.0 * a + phase
			r := 0.0706 + 0.0016 * math.cos(q)
			y := 0.121 + 0.0016 * math.sin(q)
			bpts[i] = can_c + Vec3{math.cos(a) * r, y, math.sin(a) * r}
			brad[i] = 0.0016
		}
		add_tube_path(m, bpts[:], brad[:], 7, (strand == 0) ? cinn_a : cinn_b, false)
	}
	for s_t in ([2]f32{-1.0, 1.0}) {
		tpts := [3]Vec3{
			can_c + Vec3{0.005 * s_t, 0.121, -0.071},
			can_c + Vec3{0.005 * s_t, 0.120, -0.0732},
			can_c + Vec3{0.005 * s_t, 0.119, -0.074},
		}
		trad := [3]f32{0.0009, 0.0009, 0.0009}
		add_tube_apex(m, tpts[:], trad[:], 8, pan_red, true, true, false)
	}

	// 4. Rotated (-0.44 rad around Y) Thick 8x24 Xuan-Paper Label Slip w/ Subdivided Calligraphy & Vermilion Chop!
	{
		SLIP_YAW :: f32(-0.44)
		slip_pt :: proc(c: Vec3, u, v: f32) -> Vec3 {
			loc := Vec3{0.010 * u + 0.0015 * v, 0.119 - 0.044 * v, -0.0721 - 0.0012 * v - 0.0006 * math.sin(math.PI * v)}
			return c + rot_y(loc, SLIP_YAW)
		}
		front_n := norm_safe(rot_y({0, 0, -1}, SLIP_YAW))
		in_off := -front_n * 0.00045
		SU :: 16; SV :: 48
		cnt := (SU + 1) * (SV + 1)
		fpos := make([]Vec3, cnt, context.temp_allocator)
		fref := make([]Vec3, cnt, context.temp_allocator)
		fcol := make([]Vec4, cnt, context.temp_allocator)
		bpos := make([]Vec3, cnt, context.temp_allocator)
		bref := make([]Vec3, cnt, context.temp_allocator)
		bcol := make([]Vec4, cnt, context.temp_allocator)
		paper_bk := scale_rgb(paper, 0.85)
		paper_ed := scale_rgb(paper, 0.90)
		for iv in 0 ..= SV {
			v := f32(iv) / f32(SV)
			for iu in 0 ..= SU {
				u := -1.0 + 2.0 * f32(iu) / f32(SU)
				idx := iv * (SU + 1) + iu
				pf := slip_pt(can_c, u, v)
				fpos[idx] = pf
				fref[idx] = front_n
				fcol[idx] = scale_rgb(paper, 0.985 + 0.015 * math.sin(13.0 * u + 19.0 * v))
				bpos[idx] = pf + in_off
				bref[idx] = -front_n
				bcol[idx] = paper_bk
			}
		}
		z3_add_conformal_grid(m, SU, SV, fpos, fref, fcol)
		z3_add_conformal_grid(m, SU, SV, bpos, bref, bcol)
		// Close all 4 paper edges cleanly
		st := SU + 1
		side_r := norm_safe(rot_y({1, 0, 0}, SLIP_YAW))
		for iu in 0 ..< SU {
			emit_quad_oriented(m, fpos[iu], fpos[iu + 1], bpos[iu + 1], bpos[iu], {0, 1, 0}, paper_ed)
			emit_quad_oriented(m, fpos[SV * st + iu], bpos[SV * st + iu], bpos[SV * st + iu + 1], fpos[SV * st + iu + 1], {0, -1, 0}, paper_ed)
		}
		for iv in 0 ..< SV {
			emit_quad_oriented(m, fpos[iv * st], bpos[iv * st], bpos[(iv + 1) * st], fpos[(iv + 1) * st], -side_r, paper_ed)
			emit_quad_oriented(m, fpos[iv * st + SU], fpos[(iv + 1) * st + SU], bpos[(iv + 1) * st + SU], bpos[iv * st + SU], side_r, paper_ed)
		}

		// Conformal 16x16 vermilion chop stamp + 16-span curved calligraphy strokes & carved chop cuts!
		{
			CH_N :: 16
			ch_p := make([]Vec3, (CH_N + 1) * (CH_N + 1), context.temp_allocator)
			ch_r := make([]Vec3, (CH_N + 1) * (CH_N + 1), context.temp_allocator)
			ch_c := make([]Vec4, (CH_N + 1) * (CH_N + 1), context.temp_allocator)
			c_off := front_n * 0.00022
			for j in 0 ..= CH_N {
				vc := 0.65 + 0.16 * f32(j) / f32(CH_N)
				for i in 0 ..= CH_N {
					uc := -0.35 + 0.70 * f32(i) / f32(CH_N)
					idx := j * (CH_N + 1) + i
					ch_p[idx] = slip_pt(can_c, uc, vc) + c_off
					ch_r[idx] = front_n
					ch_c[idx] = scale_rgb(cinn_a, 0.93 + 0.055 * math.sin(41.0 * uc + 73.0 * vc))
				}
			}
			z3_add_conformal_grid(m, CH_N, CH_N, ch_p, ch_r, ch_c)
		}

		ink_s := Vec4{0.105, 0.085, 0.062, MAT_MATTE}
		emit_slip_stroke :: proc(m: ^Mesh_Data, can_c, front_n: Vec3, u0, v0, u1, v1, hw_mm, end_mul, lift: f32, col: Vec4, curved: bool) {
			x0, y0 := 10.0 * u0, 44.0 * v0
			x1, y1 := 10.0 * u1, 44.0 * v1
			dx, dy := x1 - x0, y1 - y0
			dl := math.sqrt(dx * dx + dy * dy)
			if dl < 1e-5 { return }
			px, py := -dy / dl, dx / dl
			lo := front_n * lift
			steps := curved ? 16 : 12
			for sub in 0 ..< steps {
				t0 := f32(sub) / f32(steps)
				t1 := f32(sub + 1) / f32(steps)
				b0 := curved ? (0.085 * math.sin(math.PI * t0)) : f32(0.0)
				b1 := curved ? (0.085 * math.sin(math.PI * t1)) : f32(0.0)
				xa := lerp_f32(x0, x1, t0) + px * b0
				ya := lerp_f32(y0, y1, t0) + py * b0
				xb := lerp_f32(x0, x1, t1) + px * b1
				yb := lerp_f32(y0, y1, t1) + py * b1
				hwa := curved ? (hw_mm * (1.0 - 0.72 * t0) * (1.0 + 0.19 * math.sin(math.PI * t0))) : lerp_f32(hw_mm, hw_mm * end_mul, t0)
				hwb := curved ? (hw_mm * (1.0 - 0.72 * t1) * (1.0 + 0.19 * math.sin(math.PI * t1))) : lerp_f32(hw_mm, hw_mm * end_mul, t1)
				a := slip_pt(can_c, (xa - px * hwa) / 10.0, (ya - py * hwa) / 44.0) + lo
				b := slip_pt(can_c, (xa + px * hwa) / 10.0, (ya + py * hwa) / 44.0) + lo
				c := slip_pt(can_c, (xb + px * hwb) / 10.0, (yb + py * hwb) / 44.0) + lo
				d := slip_pt(can_c, (xb - px * hwb) / 10.0, (yb - py * hwb) / 44.0) + lo
				sc := curved ? scale_rgb(col, 0.88 + 0.22 * t0 + 0.045 * math.sin(19.0 * t0)) : col
				emit_quad_oriented(m, a, b, c, d, front_n, sc)
			}
		}
		ink_strokes := [12][5]f32{
			{-0.46, 0.126,  0.40, 0.112, 0.48}, {-0.22, 0.090, -0.17, 0.172, 0.43},
			{ 0.22, 0.085,  0.17, 0.166, 0.39}, { 0.01, 0.174, -0.49, 0.266, 0.53},
			{ 0.02, 0.176,  0.49, 0.252, 0.49}, {-0.34, 0.283,  0.32, 0.271, 0.38},
			{ 0.00, 0.239,  0.02, 0.353, 0.52}, {-0.37, 0.403,  0.34, 0.388, 0.46},
			{ 0.02, 0.365, -0.03, 0.547, 0.56}, {-0.02, 0.442, -0.43, 0.542, 0.40},
			{ 0.04, 0.445,  0.43, 0.520, 0.42}, {-0.28, 0.573,  0.25, 0.561, 0.33},
		}
		for s_i, idx in ink_strokes {
			emit_slip_stroke(m, can_c, front_n, s_i[0], s_i[1], s_i[2], s_i[3], s_i[4], 0.58, 0.00022 + 0.000009 * f32(idx), ink_s, true)
		}
		chop_cuts := [4][5]f32{
			{-0.21, 0.680,  0.21, 0.680, 0.28}, {-0.21, 0.778,  0.21, 0.778, 0.28},
			{-0.13, 0.695, -0.13, 0.763, 0.30}, { 0.12, 0.695,  0.12, 0.763, 0.30},
		}
		chop_c := scale_rgb(paper, 0.94)
		for cc in chop_cuts {
			emit_slip_stroke(m, can_c, front_n, cc[0], cc[1], cc[2], cc[3], cc[4], 1.0, 0.00040, chop_c, false)
		}
	}

	// 5. Pass-5 Singularity: High-Precision 3D Chinese Crimson `panzhang` Knot (1224x16) + Flowing Weighted Silk Tassels!
	{
		pan_pt :: proc(can_c: Vec3, u, v, h: f32) -> Vec3 {
			return can_c + Vec3{5.0 * u, 109.0 + 5.0 * v, -73.4 - h} * 0.001
		}
		ppts: [dynamic]Vec3
		prad: [dynamic]f32
		pcol: [dynamic]Vec4
		defer delete(ppts)
		defer delete(prad)
		defer delete(pcol)
		reserve(&ppts, 1280)
		reserve(&prad, 1280)
		reserve(&pcol, 1280)

		push_pan :: proc(ppts: ^[dynamic]Vec3, prad: ^[dynamic]f32, pcol: ^[dynamic]Vec4, can_c: Vec3, u, v, h: f32, base_c: Vec4) {
			pt := pan_pt(can_c, u, v, h)
			if len(ppts) > 0 {
				d := pt - ppts[len(ppts) - 1]
				if mesh_dot(d, d) < 1e-10 { return }
			}
			append(ppts, pt)
			append(prad, f32(0.00086 + 0.00004 * (h * h / 1.3225)))
			sh := 0.81 + 0.27 * clamp((h + 1.15) / 2.30, f32(0.0), f32(1.0))
			append(pcol, scale_rgb(base_c, sh))
		}

		// A. Five alternating horizontal passes (96 samples each) joined by 4 outward side ear semicircles (24 each)!
		for k in -2 ..= 2 {
			fwd := ((k + 2) % 2 == 0)
			for s in 0 ..< 96 {
				t := f32(s) / 96.0
				u := fwd ? (-3.0 + 6.0 * t) : (3.0 - 6.0 * t)
				uc := clamp(u, f32(-2.0), f32(2.0))
				h := 1.15 * math.cos(math.PI * (uc + f32(k)))
				push_pan(&ppts, &prad, &pcol, can_c, u, f32(k), h, pan_red)
			}
			if k < 2 {
				side_x: f32 = fwd ? 3.0 : -3.0
				h0 := 1.15 * math.cos(math.PI * (2.0 + f32(k)))
				h1 := 1.15 * math.cos(math.PI * (2.0 + f32(k + 1)))
				for s in 0 ..< 24 {
					t := f32(s) / 24.0
					ang := -math.PI * 0.5 + math.PI * t
					u := side_x + (fwd ? f32(0.5) : f32(-0.5)) * math.cos(ang)
					v := f32(k) + 0.5 + 0.5 * math.sin(ang)
					h := lerp_f32(h0, h1, t * t * (3.0 - 2.0 * t))
					push_pan(&ppts, &prad, &pcol, can_c, u, v, h, pan_red)
				}
			}
		}
		// B. Upper-right C1 corner ear loop (36 samples)
		for s in 0 ..< 36 {
			t := f32(s) / 36.0
			ang := -math.PI * 0.5 + (1.5 * math.PI) * t
			u := 3.0 + math.cos(ang)
			v := 3.0 + math.sin(ang)
			h := lerp_f32(1.15, -1.15, t * t * (3.0 - 2.0 * t))
			push_pan(&ppts, &prad, &pcol, can_c, u, v, h, pan_red)
		}
		// C. Five alternating vertical passes (96 samples each) joined by 4 outward top/bottom ear semicircles (24 each)!
		for ki in 0 ..< 5 {
			k := 2 - ki
			down := (ki % 2 == 0)
			for s in 0 ..< 96 {
				t := f32(s) / 96.0
				v := down ? (3.0 - 6.0 * t) : (-3.0 + 6.0 * t)
				vc := clamp(v, f32(-2.0), f32(2.0))
				h := -1.15 * math.cos(math.PI * (vc + f32(k)))
				push_pan(&ppts, &prad, &pcol, can_c, f32(k), v, h, pan_red)
			}
			if ki < 4 {
				side_y: f32 = down ? -3.0 : 3.0
				h0 := -1.15 * math.cos(math.PI * (2.0 + f32(k)))
				h1 := -1.15 * math.cos(math.PI * (2.0 + f32(k - 1)))
				for s in 0 ..< 24 {
					t := f32(s) / 24.0
					ang := math.PI * t
					u := f32(k) - 0.5 + 0.5 * math.cos(ang)
					v := side_y + (down ? f32(-0.5) : f32(0.5)) * math.sin(ang)
					h := lerp_f32(h0, h1, t * t * (3.0 - 2.0 * t))
					push_pan(&ppts, &prad, &pcol, can_c, u, v, h, pan_red)
				}
			}
		}
		// D. Lower-left C1 corner ear loop (36 samples)
		for s in 0 ..< 36 {
			t := f32(s) / 36.0
			ang := -(1.5 * math.PI) * t
			u := -3.0 + math.cos(ang)
			v := -3.0 + math.sin(ang)
			h := lerp_f32(-1.15, 1.15, t * t * (3.0 - 2.0 * t))
			push_pan(&ppts, &prad, &pcol, can_c, u, v, h, pan_red)
		}
		z3_add_tube_colored(m, ppts[:], prad[:], pcol[:], 16, false, false, true)

		// Twin Flowing Cubic-Bezier Weighted Silk Tassels (48x12) w/ Turned 64-Seg Ribbed Brass Beads & 16-Strand Fringes!
		for s in ([2]f32{-1.0, 1.0}) {
			c0 := can_c + Vec3{ 5.0 * s, 94.0, -73.4} * 0.001
			c1 := can_c + Vec3{12.0 * s, 83.0, -76.0} * 0.001
			c2 := can_c + Vec3{ 5.0 * s, 71.0, -74.0} * 0.001
			c3 := can_c + Vec3{10.0 * s, 61.0, -73.0} * 0.001
			tpts: [49]Vec3
			trad: [49]f32
			for i in 0 ..= 48 {
				t := f32(i) / 48.0
				tpts[i] = cubic_bezier(c0, c1, c2, c3, t)
				trad[i] = (0.85 + 0.045 * math.sin(8.0 * math.PI * t)) * 0.001
			}
			add_tube_apex(m, tpts[:], trad[:], 12, pan_red, true, true, false)

			// Weighted 64-sector turned ribbed brass bead at tassel cord endpoint
			bead_p := [11][2]f32{
				{0.00100, -0.00600}, {0.00210, -0.00565}, {0.00270, -0.00500}, {0.00285, -0.00450},
				{0.00315, -0.00360}, {0.00320, -0.00300}, {0.00315, -0.00240}, {0.00285, -0.00150},
				{0.00270, -0.00100}, {0.00210, -0.00035}, {0.00100,  0.00000},
			}
			bv0 := len(m.verts)
			add_lathe_clean(m, c3, bead_p[:], 64, brass, true, true)
			for vi in bv0 ..< len(m.verts) {
				lp_y := m.verts[vi].pos.y - c3.y
				m.verts[vi].color = scale_rgb(brass, 0.86 + 0.23 * math.cos(1047.0 * (lp_y + 0.003)))
			}

			// 16-strand gracefully swaying crimson silk fringe (24 intervals x 8 sides each!)
			for j in 0 ..< 16 {
				b := math.TAU * f32(j) / 16.0
				cb, sb := math.cos(b), math.sin(b)
				spts: [25]Vec3
				srad: [25]f32
				for k in 0 ..= 24 {
					t := f32(k) / 24.0
					d := 0.76 + 3.34 * t
					s_pi := math.sin(math.PI * t)
					spts[k] = can_c + Vec3{
						s * (10.0 + 3.0 * s_pi) + d * cb,
						55.0 - (32.0 + 2.0 * math.cos(3.0 * b)) * t,
						-73.0 + d * sb - 1.5 * s_pi,
					} * 0.001
					srad[k] = (0.135 + 0.065 * s_pi - 0.035 * t) * 0.001
				}
				add_tube_apex(m, spts[:], srad[:], 8, (j % 2 == 0) ? cinn_a : cinn_b, true, true, false)
			}
		}
	}
}

// Pass-4 Zenith: Glazed 128-Seg Stoneware Plate, Double-Skin Peeled Pleated Off-White Cotton Wrapper (`mianzhi`),
// 108-Sector Stratified Rough-Fracture Pu'er Tea Cake w/ 96 Protruding Leaf Splinters, Grounded Shards & 30 Crumbs,
// Turned Bone & 12-Facet Forged Iron Pu'er Tea Pick (`chazhen`), Folded Indigo Cloth & Swallowtail Bamboo Scoop w/ 36 Jade Leaves!
@(private="file")
add_puer_cake_and_cloth_tools :: proc(m: ^Mesh_Data, cy: f32, ao_in, ao_out: Vec4) {
	paper_m   := Vec4{0.94, 0.91, 0.82, MAT_MATTE}
	plate_gl  := Vec4{0.48, 0.59, 0.54, MAT_GLAZED}
	plate_ft  := Vec4{0.48, 0.59, 0.54, MAT_MATTE}
	plate_cob := Vec4{0.19, 0.32, 0.34, MAT_GLAZED}
	puer_col  := Vec4{0.23, 0.14, 0.085, MAT_MATTE}
	puer_dk   := Vec4{0.16, 0.095, 0.06, MAT_MATTE}
	gold_tip  := Vec4{0.73, 0.49, 0.205, MAT_MATTE}
	wax_red   := Vec4{0.72, 0.14, 0.10, MAT_GLAZED}
	indigo_cl := Vec4{0.18, 0.29, 0.39, MAT_MATTE}
	bamboo    := Vec4{0.66, 0.50, 0.26, MAT_BAMBOO}
	bamboo_lt := Vec4{0.76, 0.61, 0.34, MAT_BAMBOO}
	bone      := Vec4{0.90, 0.86, 0.76, MAT_GLAZED}
	brass     := Vec4{0.80, 0.62, 0.26, MAT_GLAZED}
	iron_bl   := Vec4{0.20, 0.215, 0.22, MAT_GLAZED}
	leaf_grn  := Vec4{0.16, 0.34, 0.18, MAT_MATTE}
	leaf_lt   := Vec4{0.26, 0.46, 0.22, MAT_MATTE}

	// --- 1. Glazed Stoneware Plate, Peeled Cotton Wrapper (`mianzhi`), Pu'er Cake & Forged Pick at {-0.46, cy, 0.27} ---
	tea_c := Vec3{-0.46, cy, 0.27}
	tyaw: f32 = -0.10
	add_stall_contact_rim(m, tea_c + Vec3{0, 0.002, 0}, 0.112, 0.112, 0, 0.011, ao_in, ao_out, false)

	// 1A. 128-Sector Glazed Stoneware Plate w/ Matte Unglazed Foot & Raised Rim Bead + Incised Cobalt Band!
	{
		PS :: 128
		// Matte unglazed stoneware underside & foot (stations 0..=5)
		ft_p := [6][2]f32{
			{0.000, 0.0022}, {0.054, 0.0022}, {0.057, 0.0018},
			{0.058, 0.0000}, {0.062, 0.0000}, {0.063, 0.0018},
		}
		add_lathe_clean(m, tea_c, ft_p[:], PS, scale_rgb(plate_ft, 0.78), false, false)

		// Glazed body, rim bead (stations 11..15) & incised cobalt band (16..17) + inner well pole (stations 5..=20)
		gl_p := [16][2]f32{
			{0.0630, 0.0018}, {0.0650, 0.0024}, {0.0910, 0.0027}, {0.0990, 0.0038},
			{0.1040, 0.0060}, {0.1060, 0.0080}, {0.1060, 0.0095}, {0.1054, 0.0106},
			{0.1040, 0.0110}, {0.1026, 0.0106}, {0.1020, 0.0095}, {0.1010, 0.0080},
			{0.0980, 0.0060}, {0.0940, 0.0055}, {0.0890, 0.0055}, {0.0000, 0.0055},
		}
		gl_v0 := len(m.verts)
		add_lathe_clean(m, tea_c, gl_p[:], PS, plate_gl, false, false)
		rim_hi := scale_rgb(plate_gl, 1.14)
		// Rings 0..14 correspond to gl_p[0..14] (last knot r=0 is a single top pole vertex!)
		for ri in 6 ..= 12 {
			col_r := (ri <= 10) ? rim_hi : plate_cob
			for s in 0 ..< PS {
				vi := gl_v0 + ri * PS + s
				if vi < len(m.verts) {
					m.verts[vi].color = col_r
				}
			}
		}

		// Pass-5 Singularity: 24-Scallop Blue-and-White Porcelain Rim Loft + Cobalt Scroll Vine & 48 Lance Leaves!
		{
			RN :: 576
			RK :: 13
			rim_prof := [RK][2]f32{
				{105.8,  8.6}, {106.4,  9.3}, {106.8, 10.4}, {106.6, 11.5}, {106.0, 12.3},
				{105.3, 12.8}, {104.5, 13.0}, {103.7, 12.8}, {103.0, 12.3}, {102.5, 11.6},
				{102.2, 10.8}, {102.0, 10.0}, {101.8,  9.0},
			}
			porc_rim := Vec4{0.88, 0.925, 0.91, MAT_GLAZED}
			cob_rim  := Vec4{0.035, 0.135, 0.37, MAT_GLAZED}
			cob_edge := scale_rgb(cob_rim, 1.38)
			rim_pt :: proc(tea_c: Vec3, prof: [13][2]f32, a, kf: f32) -> Vec3 {
				k0 := clamp(int(math.floor(kf)), 0, 11)
				tk := clamp(kf - f32(k0), f32(0.0), f32(1.0))
				r_b := lerp_f32(prof[k0][0], prof[k0 + 1][0], tk)
				y_b := lerp_f32(prof[k0][1], prof[k0 + 1][1], tk)
				q := 0.5 - 0.5 * math.cos(24.0 * a)
				w := math.sin(math.PI * clamp(kf / 12.0, f32(0.0), f32(1.0)))
				r := r_b + 1.35 * q * w
				y := y_b + 1.65 * q * w
				return tea_c + Vec3{r * math.cos(a), y, r * math.sin(a)} * 0.001
			}
			rpos := make([]Vec3, RK * RN)
			rref := make([]Vec3, RK * RN)
			rcol := make([]Vec4, RK * RN)
			defer delete(rpos)
			defer delete(rref)
			defer delete(rcol)
			for k in 0 ..< RK {
				rc := (k == 2 || k == 10) ? cob_rim : porc_rim
				for j in 0 ..< RN {
					a := math.TAU * f32(j) / f32(RN)
					ca, sa := math.cos(a), math.sin(a)
					idx := k * RN + j
					rpos[idx] = rim_pt(tea_c, rim_prof, a, f32(k))
					if k <= 4 {
						rref[idx] = norm_safe({ca, 0.35, sa})
					} else if k <= 8 {
						rref[idx] = {0, 1, 0}
					} else {
						rref[idx] = norm_safe({-ca, 0.35, -sa})
					}
					rcol[idx] = rc
				}
			}
			z3_add_wrapped_grid(m, RN, RK - 1, rpos, rref, rcol, true, false)

			// Undulating cobalt scroll vine ribbon along rim crest (576 x 3 wrapped ribbon)
			vpos := make([]Vec3, 3 * RN, context.temp_allocator)
			vref := make([]Vec3, 3 * RN, context.temp_allocator)
			vcol := make([]Vec4, 3 * RN, context.temp_allocator)
			for l in 0 ..< 3 {
				vc := (l == 1) ? cob_rim : cob_edge
				for j in 0 ..< RN {
					a := math.TAU * f32(j) / f32(RN)
					kf := 6.0 + 1.45 * math.sin(24.0 * a) + 0.22 * f32(l - 1)
					idx := l * RN + j
					vpos[idx] = rim_pt(tea_c, rim_prof, a, kf) + Vec3{0, 0.00009, 0}
					vref[idx] = {0, 1, 0}
					vcol[idx] = vc
				}
			}
			z3_add_wrapped_grid(m, RN, 2, vpos, vref, vcol, true, false)

			// 48 Alternating cobalt lance leaves sprouting from vine crest!
			for i in 0 ..< 48 {
				a0 := math.TAU * f32(i) / 48.0
				d_lf: f32 = (i % 2 == 0) ? 1.0 : -1.0
				p_root := rim_pt(tea_c, rim_prof, a0, 6.0) + Vec3{0, 0.00014, 0}
				p_tip  := rim_pt(tea_c, rim_prof, a0 + 0.044, 6.0 + d_lf * 2.45) + Vec3{0, 0.00014, 0}
				lf_pts: [7][3]Vec3
				for j in 1 ..= 7 {
					t := f32(j) / 8.0
					aa := a0 + 0.044 * t
					s_t := math.sin(math.PI * t)
					for l in 0 ..< 3 {
						kf := 6.0 + d_lf * (2.45 * t + 0.66 * f32(l - 1) * s_t)
						lf_pts[j - 1][l] = rim_pt(tea_c, rim_prof, aa, kf) + Vec3{0, 0.00014, 0}
					}
				}
				emit_tri_oriented(m, p_root, lf_pts[0][0], lf_pts[0][1], {0, 1, 0}, cob_edge)
				emit_tri_oriented(m, p_root, lf_pts[0][1], lf_pts[0][2], {0, 1, 0}, cob_edge)
				for j in 0 ..< 6 {
					emit_quad_oriented(m, lf_pts[j][0], lf_pts[j][1], lf_pts[j + 1][1], lf_pts[j + 1][0], {0, 1, 0}, cob_rim)
					emit_quad_oriented(m, lf_pts[j][1], lf_pts[j][2], lf_pts[j + 1][2], lf_pts[j + 1][1], {0, 1, 0}, cob_edge)
				}
				emit_tri_oriented(m, lf_pts[6][0], lf_pts[6][1], p_tip, {0, 1, 0}, cob_rim)
				emit_tri_oriented(m, lf_pts[6][1], lf_pts[6][2], p_tip, {0, 1, 0}, cob_edge)
			}
		}
	}

	// Exact analytic wrapper elevation (mm -> meters) with Pass-5 high-frequency cotton crinkle harmonics!
	mianzhi_y_mm :: proc(r_mm, a: f32) -> f32 {
		R := 103.0 + 2.0 * math.sin(7.0 * a) + math.sin(19.0 * a)
		e := clamp((r_mm - 90.0) / max(R - 90.0, f32(1e-4)), f32(0.0), f32(1.0))
		F := abs(math.sin(8.0 * a + 0.32 * math.sin(3.0 * a)))
		B := 0.5 + 0.5 * math.cos(a - 3.8)
		y := 7.0 + e * e * (6.0 + 13.0 * B + 5.0 * F + 0.65 * math.sin(31.0 * a + 4.0 * e) +
			0.72 * math.sin(47.0 * a + 5.0 * e) + 0.38 * math.sin(73.0 * a - 8.0 * e) + 0.24 * math.sin(101.0 * a + 3.0 * e))
		return max(y, 7.0 + 0.75 * max(f32(0.0), r_mm - 94.0))
	}

	// 1B. 256-Sector x 21-Ring Double-Skin Peeled Crinkled Cotton Wrapper (`mianzhi`) w/ 16 Hard-Crease Panels!
	{
		MS :: 256
		MR :: 21
		PW :: 16
		top_rim: [MS]Vec3
		bot_rim: [MS]Vec3
		top_in:  [MS]Vec3
		bot_in:  [MS]Vec3
		fpos := make([]Vec3, (PW + 1) * MR, context.temp_allocator)
		fref := make([]Vec3, (PW + 1) * MR, context.temp_allocator)
		fcol := make([]Vec4, (PW + 1) * MR, context.temp_allocator)
		bpos := make([]Vec3, (PW + 1) * MR, context.temp_allocator)
		bref := make([]Vec3, (PW + 1) * MR, context.temp_allocator)
		bcol := make([]Vec4, (PW + 1) * MR, context.temp_allocator)
		for sec in 0 ..< 16 {
			for k in 0 ..< MR {
				for lj in 0 ..= PW {
					j := (sec * PW + lj) % MS
					a := math.TAU * f32(sec * PW + lj) / f32(MS)
					R := 103.0 + 2.0 * math.sin(7.0 * a) + math.sin(19.0 * a)
					r_mm := (k <= 8) ? (10.0 + 10.0 * f32(k)) : (90.0 + (R - 90.0) * f32(k - 8) / f32(MR - 9))
					y_mm := mianzhi_y_mm(r_mm, a)
					F := abs(math.sin(8.0 * a + 0.32 * math.sin(3.0 * a)))
					sh := 0.89 + 0.11 * F + 0.025 * hash_u32(u32(137 * j + k))
					pt_t := tea_c + Vec3{r_mm * math.cos(a), y_mm, r_mm * math.sin(a)} * 0.001
					pt_b := tea_c + Vec3{r_mm * math.cos(a), y_mm - 0.65, r_mm * math.sin(a)} * 0.001
					idx := k * (PW + 1) + lj
					fpos[idx] = pt_t
					fref[idx] = {0, 1, 0}
					fcol[idx] = scale_rgb(paper_m, sh)
					bpos[idx] = pt_b
					bref[idx] = {0, -1, 0}
					bcol[idx] = scale_rgb(paper_m, sh * 0.82)
					if lj < PW {
						if k == 0      { top_in[j] = pt_t;  bot_in[j] = pt_b }
						if k == MR - 1 { top_rim[j] = pt_t; bot_rim[j] = pt_b }
					}
				}
			}
			z3_add_conformal_grid(m, PW, MR - 1, fpos, fref, fcol)
			z3_add_conformal_grid(m, PW, MR - 1, bpos, bref, bcol)
		}
		// Center top (+Y) & bottom (-Y) fans + stitched outer wrapper perimeter!
		ct_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{tea_c + Vec3{0, 0.0070, 0}, {0, 1, 0}, paper_m, {0.5, 0.5}})
		t_ring := u32(len(m.verts))
		for j in 0 ..< MS { append(&m.verts, Vertex3D{top_in[j], {0, 1, 0}, paper_m, {0.5, 0.5}}) }
		cb_i := u32(len(m.verts))
		append(&m.verts, Vertex3D{tea_c + Vec3{0, 0.00635, 0}, {0, -1, 0}, scale_rgb(paper_m, 0.80), {0.5, 0.5}})
		b_ring := u32(len(m.verts))
		for j in 0 ..< MS { append(&m.verts, Vertex3D{bot_in[j], {0, -1, 0}, scale_rgb(paper_m, 0.80), {0.5, 0.5}}) }
		ed_c := scale_rgb(paper_m, 0.90)
		for j in 0 ..< MS {
			jn := (j + 1) % MS
			z3_append_tri_idx(m, ct_i, t_ring + u32(jn), t_ring + u32(j))
			z3_append_tri_idx(m, cb_i, b_ring + u32(j), b_ring + u32(jn))
			am := math.TAU * (f32(j) + 0.5) / f32(MS)
			emit_quad_oriented(m, bot_rim[j], bot_rim[jn], top_rim[jn], top_rim[j], {math.cos(am), 0, math.sin(am)}, ed_c)
		}
		// 32 Raised handmade cotton paper fibers along folded rim skirt
		fib_c := scale_rgb(paper_m, 1.05)
		for fi in 0 ..< 32 {
			j := 8 * fi + 2
			a := math.TAU * f32(j) / f32(MS)
			R := 103.0 + 2.0 * math.sin(7.0 * a) + math.sin(19.0 * a)
			U_r := Vec3{math.cos(a), 0, math.sin(a)}
			T_r := Vec3{-math.sin(a), 0, math.cos(a)}
			for k in 10 ..< MR - 1 {
				r0 := 90.0 + (R - 90.0) * f32(k - 8) / f32(MR - 9)
				r1 := 90.0 + (R - 90.0) * f32(k - 7) / f32(MR - 9)
				p0 := tea_c + (U_r * r0 + Vec3{0, mianzhi_y_mm(r0, a) + 0.10, 0}) * 0.001
				p1 := tea_c + (U_r * r1 + Vec3{0, mianzhi_y_mm(r1, a) + 0.10, 0}) * 0.001
				hw := T_r * 0.00012
				emit_quad_oriented(m, p0 - hw, p0 + hw, p1 + hw, p1 - hw, {0, 1, 0}, fib_c)
			}
		}

		// Pass-5 Singularity: Vermilion Tea-House Chop Seal Stamped onto Peeled Cotton Wrapper at (47, -10)mm!
		{
			chop_ink := Vec4{0.64, 0.055, 0.032, MAT_MATTE}
			emit_chop_bar :: proc(m: ^Mesh_Data, tea_c: Vec3, u0, v0, u1, v1, hw: f32, col: Vec4) {
				du, dv := u1 - u0, v1 - v0
				dl := math.sqrt(du * du + dv * dv)
				if dl < 1e-5 { return }
				pu, pv := -dv / dl * hw, du / dl * hw
				y_s :: f32(7.085)
				a := tea_c + Vec3{47.0 + u0 - pu, y_s, -10.0 + v0 - pv} * 0.001
				b := tea_c + Vec3{47.0 + u0 + pu, y_s, -10.0 + v0 + pv} * 0.001
				c := tea_c + Vec3{47.0 + u1 + pu, y_s, -10.0 + v1 + pv} * 0.001
				d := tea_c + Vec3{47.0 + u1 - pu, y_s, -10.0 + v1 - pv} * 0.001
				emit_quad_oriented(m, a, b, c, d, {0, 1, 0}, col)
			}
			// Double square frames (hw = 6.5mm & 5.55mm) + pitched tea-house pavilion emblem!
			for f_w in ([2]f32{6.50, 5.55}) {
				emit_chop_bar(m, tea_c, -f_w, -f_w,  f_w, -f_w, 0.24, chop_ink)
				emit_chop_bar(m, tea_c, -f_w,  f_w,  f_w,  f_w, 0.24, chop_ink)
				emit_chop_bar(m, tea_c, -f_w, -f_w + 0.24, -f_w, f_w - 0.24, 0.24, chop_ink)
				emit_chop_bar(m, tea_c,  f_w, -f_w + 0.24,  f_w, f_w - 0.24, 0.24, chop_ink)
			}
			emit_chop_bar(m, tea_c, -4.0, -1.0,  0.0, -4.0, 0.24, chop_ink)
			emit_chop_bar(m, tea_c,  0.0, -4.0,  4.0, -1.0, 0.24, chop_ink)
			emit_chop_bar(m, tea_c, -4.5, -0.6,  4.5, -0.6, 0.24, chop_ink)
			emit_chop_bar(m, tea_c, -2.8,  0.0, -2.8,  3.4, 0.24, chop_ink)
			emit_chop_bar(m, tea_c,  2.8,  0.0,  2.8,  3.4, 0.24, chop_ink)
			emit_chop_bar(m, tea_c, -3.8,  3.4,  3.8,  3.4, 0.24, chop_ink)
			emit_chop_bar(m, tea_c, -0.85, 1.0, -0.85, 3.2, 0.22, chop_ink)
			emit_chop_bar(m, tea_c,  0.85, 1.0,  0.85, 3.2, 0.22, chop_ink)
		}
	}
	add_stall_contact_rim(m, tea_c + Vec3{0, 0.0074, 0}, 0.088, 0.088, 0, 0.008, {0.32, 0.25, 0.18, MAT_MATTE}, {0.84, 0.79, 0.67, MAT_MATTE}, false)

	// 1C. Relocated Scaled Wax Medallion Chop at P(65, 0, -25)mm (open wedge interior, r=69.6mm -> y=7.0mm!)
	{
		seal_c := tea_c + Vec3{0.065, 0.0, -0.025}
		wax_p := [8][2]f32{
			{0.018 * 0.42, 0.007 + 0.0000 * 0.65}, {0.020 * 0.42, 0.007 + 0.0010 * 0.65},
			{0.020 * 0.42, 0.007 + 0.0030 * 0.65}, {0.019 * 0.42, 0.007 + 0.0050 * 0.65},
			{0.017 * 0.42, 0.007 + 0.0060 * 0.65}, {0.015 * 0.42, 0.007 + 0.0045 * 0.65},
			{0.013 * 0.42, 0.007 + 0.0040 * 0.65}, {0.0,          0.007 + 0.0040 * 0.65},
		}
		add_lathe_clean(m, seal_c, wax_p[:], 32, wax_red, true, false)
		add_box(m, seal_c + Vec3{0, 0.007 + 0.0046 * 0.65, 0}, {0.014 * 0.42, 0.0014 * 0.65, 0.0028 * 0.42}, tyaw, scale_rgb(wax_red, 0.80))
		add_box(m, seal_c + Vec3{0, 0.007 + 0.0046 * 0.65, 0}, {0.0028 * 0.42, 0.0014 * 0.65, 0.014 * 0.42}, tyaw, scale_rgb(wax_red, 0.80))
	}

	// 1D. 108-Sector Stratified Rough-Fracture Pu'er Tea Cake + 12-Strip Rough Wedge Cut Walls + 96 Protruding Leaf Splinters!
	{
		CAKE_S :: 108
		NR_C   :: 17 // 8 base stations + 9 intermediate rough side strata between stations 2 & 3!
		base_y := [NR_C]f32{
			0.007, 0.008, 0.011,
			0.0125, 0.0140, 0.0155, 0.0170, 0.0185, 0.0200, 0.0215, 0.0230, 0.0245,
			0.026, 0.033, 0.036, 0.040, 0.044,
		}
		base_r := [NR_C]f32{
			0.085, 0.087, 0.088,
			0.0879, 0.0878, 0.0877, 0.0876, 0.0875, 0.0874, 0.0873, 0.0872, 0.0871,
			0.087, 0.085, 0.082, 0.062, 0.030,
		}

		cpos := make([]Vec3, NR_C * (CAKE_S + 1), context.temp_allocator)
		for s in 0 ..= CAKE_S {
			a := 0.35 + math.TAU * f32(s) / 132.0
			ca, sa := math.cos(a), math.sin(a)
			for ri in 0 ..< NR_C {
				r := base_r[ri]
				if ri >= 3 && ri <= 11 {
					h := f32(ri - 2) / 10.0
					r = (88.0 - h + 0.48 * math.sin(5.0 * f32(ri - 2) + 13.0 * a) * math.sin(math.PI * h)) * 0.001
				}
				cpos[ri * (CAKE_S + 1) + s] = tea_c + Vec3{ca * r, base_y[ri], sa * r}
			}
		}

		// Indexed smooth crown & base rings (ri = 0..1 and 12..15), crisp flat rough-fracture quads on side strata (ri = 2..11)!
		st_c := CAKE_S + 1
		for s in 0 ..< CAKE_S {
			a0 := 0.35 + math.TAU * f32(s) / 132.0
			a1 := 0.35 + math.TAU * f32(s + 1) / 132.0
			am := (a0 + a1) * 0.5
			v_tone := 0.90 + 0.14 * hash_u32(u32(s * 29 + 7))
			for ri in 0 ..< NR_C - 1 {
				p00 := cpos[ri * st_c + s]
				p10 := cpos[ri * st_c + s + 1]
				p11 := cpos[(ri + 1) * st_c + s + 1]
				p01 := cpos[(ri + 1) * st_c + s]
				out_r := Vec3{math.cos(am) * (base_y[ri + 1] - base_y[ri]), base_r[ri] - base_r[ri + 1], math.sin(am) * (base_y[ri + 1] - base_y[ri])}
				fc: Vec4
				if ri >= 2 && ri <= 11 {
					fc = scale_rgb(((ri + s) % 2 == 0) ? puer_dk : puer_col, 0.87 + 0.20 * hash_u32(u32(331 * s + 17 * ri)))
				} else {
					fc = scale_rgb(((ri == 1) && s % 2 == 0) ? puer_dk : puer_col, v_tone)
				}
				emit_quad_oriented(m, p00, p01, p11, p10, out_r, fc)
			}
			// Crown & bottom cap fans
			emit_tri_oriented(m, tea_c + Vec3{0, 0.044, 0}, cpos[(NR_C - 1) * st_c + s + 1], cpos[(NR_C - 1) * st_c + s], {0, 1, 0}, scale_rgb(puer_col, v_tone * 1.06))
			emit_tri_oriented(m, tea_c + Vec3{0, 0.007, 0}, cpos[s], cpos[s + 1], {0, -1, 0}, puer_dk)
		}

		// 12-strip rough-fractured radial wedge cut walls at s=0 and s=CAKE_S (zero boundary displacement -> 100% watertight!)
		for wi in 0 ..< 2 {
			s_end := (wi == 0) ? 0 : CAKE_S
			a_end := 0.35 + math.TAU * f32(s_end) / 132.0
			cut_n := (wi == 0) ? Vec3{-math.sin(a_end), 0, math.cos(a_end)} : Vec3{math.sin(a_end), 0, -math.cos(a_end)}
			wpos := make([]Vec3, NR_C * 13, context.temp_allocator)
			wref := make([]Vec3, NR_C * 13, context.temp_allocator)
			wcol := make([]Vec4, NR_C * 13, context.temp_allocator)
			for ri in 0 ..< NR_C {
				axis_p := tea_c + Vec3{0, base_y[ri], 0}
				rim_p  := cpos[ri * st_c + s_end]
				for j in 0 ..= 12 {
					u := f32(j) / 12.0
					disp := (j == 0 || j == 12 || ri == 0 || ri == NR_C - 1) ? f32(0.0) : (0.00065 * math.sin(math.PI * u) * math.sin(19.0 * u + 710.0 * base_y[ri]))
					idx := ri * 13 + j
					wpos[idx] = axis_p * (1.0 - u) + rim_p * u + cut_n * disp
					wref[idx] = cut_n
					wcol[idx] = scale_rgb(((ri + j) % 2 == 0) ? puer_dk : puer_col, 0.86 + 0.18 * hash_u32(u32(wi * 503 + ri * 41 + j * 13)))
				}
			}
			z3_add_conformal_grid(m, 12, NR_C - 1, wpos, wref, wcol)
		}

		// 96 Pressed Protruding Leaf Splinters on Outer Cake Wall (5x6 elliptical, every 9th golden tip!)
		for i in 0 ..< 96 {
			a := 0.39 + 5.04 * f32(i) / 96.0
			y_s := 0.013 + 0.010 * hash_u32(u32(83 * i + 11))
			R_dir := Vec3{math.cos(a), 0, math.sin(a)}
			T_dir := Vec3{-math.sin(a), 0, math.cos(a)}
			Y_dir := Vec3{0, 1, 0}
			ctr_s := tea_c + R_dir * 0.0878 + Y_dir * y_s
			scol := (i % 9 == 2) ? gold_tip : ((i % 2 == 0) ? puer_dk : puer_col)
			spos: [5 * 6]Vec3
			sref: [5 * 6]Vec3
			scols: [5 * 6]Vec4
			for li in 0 ..< 5 {
				t := f32(li) / 4.0
				tap := 0.35 + 0.65 * math.sin(math.PI * t)
				lt := (2.0 * t - 1.0) * 0.0024
				for ej in 0 ..< 6 {
					b := math.TAU * f32(ej) / 6.0
					cb, sb := math.cos(b), math.sin(b)
					idx := li * 6 + ej
					spos[idx] = ctr_s + T_dir * lt + Y_dir * (0.00065 * tap * cb) + R_dir * (0.00045 * tap * sb)
					sref[idx] = norm_safe(Y_dir * cb + R_dir * sb)
					scols[idx] = scol
				}
			}
			z3_add_wrapped_grid(m, 6, 4, spos[:], sref[:], scols[:], true, false)
			// Cap both splinter tips cleanly
			c0 := ctr_s - T_dir * 0.0024
			c1 := ctr_s + T_dir * 0.0024
			for ej in 0 ..< 6 {
				en := (ej + 1) % 6
				emit_tri_oriented(m, c0, spos[en], spos[ej], -T_dir, scol)
				emit_tri_oriented(m, c1, spos[4 * 6 + ej], spos[4 * 6 + en], T_dir, scol)
			}
		}

		// Pass-5 Singularity: 10 Compressed Pu'er Leaf Strata Relief Bands + 48 Curled Golden Tea Buds!
		{
			h_lv := [4]f32{0.0, 0.23, 0.68, 1.0}
			BS_C :: 216 // 2x CAKE_S smooth indexed compressed strata bands!
			bpos := make([]Vec3, 4 * (BS_C + 1), context.temp_allocator)
			bref := make([]Vec3, 4 * (BS_C + 1), context.temp_allocator)
			bcol := make([]Vec4, 4 * (BS_C + 1), context.temp_allocator)
			for band in 0 ..< 10 {
				row0 := 2 + band
				row1 := row0 + 1
				for hi in 0 ..< 4 {
					h := h_lv[hi]
					sh_h := math.sin(math.PI * h)
					for j in 0 ..= BS_C {
						s0 := min(j / 2, CAKE_S - 1)
						s1 := min(s0 + 1, CAKE_S)
						tf := (j == BS_C) ? f32(1.0) : (0.5 * f32(j % 2))
						p0 := cpos[row0 * st_c + s0] * (1.0 - tf) + cpos[row0 * st_c + s1] * tf
						p1 := cpos[row1 * st_c + s0] * (1.0 - tf) + cpos[row1 * st_c + s1] * tf
						pb := p0 * (1.0 - h) + p1 * h
						a := 0.35 + math.TAU * f32(j) / 264.0
						H := hash_u32(u32(781 * band + 37 * j + 91))
						E := sh_h * math.sin(math.PI * f32(j) / f32(BS_C))
						ca, sa := math.cos(a), math.sin(a)
						off := Vec3{(0.25 + 0.91 * H) * ca, 0.32 * (2.0 * H - 1.0), (0.25 + 0.91 * H) * sa} * (0.001 * E)
						idx := hi * (BS_C + 1) + j
						bpos[idx] = pb + off
						bref[idx] = {ca, 0, sa}
						bcol[idx] = scale_rgb(((band + j) % 2 == 0) ? puer_dk : puer_col, 0.76 + 0.31 * H)
					}
				}
				z3_add_conformal_grid(m, BS_C, 3, bpos, bref, bcol)
			}

			// 48 Curled Tapered Golden Tea-Bud Spindles Sprouting Across Cake Rim!
			Y_g := Vec3{0, 1, 0}
			for i in 0 ..< 48 {
				band := i % 10
				j_b := 5 + (47 * i) % (BS_C - 10)
				s0 := min(j_b / 2, CAKE_S - 1)
				s1 := min(s0 + 1, CAKE_S)
				tf := 0.5 * f32(j_b % 2)
				p0 := cpos[(2 + band) * st_c + s0] * (1.0 - tf) + cpos[(2 + band) * st_c + s1] * tf
				p1 := cpos[(3 + band) * st_c + s0] * (1.0 - tf) + cpos[(3 + band) * st_c + s1] * tf
				root := p0 * 0.32 + p1 * 0.68
				a := 0.35 + math.TAU * f32(j_b) / 264.0
				N_b := Vec3{math.cos(a), 0, math.sin(a)}
				T_b := Vec3{-N_b.z, 0, N_b.x}
				b_col := scale_rgb(gold_tip, 0.78 + 0.37 * hash_u32(u32(991 + i * 29)))

				b_s := u32(len(m.verts))
				p_st := root - N_b * 0.00012
				p_en := root + (T_b * 4.2 + Y_g * 0.65 - N_b * 0.12) * 0.001
				append(&m.verts, Vertex3D{p_st, -T_b, b_col, {0, 0.5}})
				append(&m.verts, Vertex3D{p_en,  T_b, scale_rgb(b_col, 1.08), {1, 0.5}})
				ring_s := u32(len(m.verts))
				for k in 1 ..< 8 {
					t := f32(k) / 8.0
					s_t := math.sin(math.PI * t)
					ctr := root + (T_b * (4.2 * t) + Y_g * (0.65 * t + 0.48 * s_t) + N_b * (0.62 * s_t - 0.12)) * 0.001
					rad := 0.00046 * s_t
					for s in 0 ..< 8 {
						bb := math.TAU * f32(s) / 8.0
						cb, sb := math.cos(bb), math.sin(bb)
						sec := N_b * cb + Y_g * (0.54 * sb)
						append(&m.verts, Vertex3D{ctr + sec * rad, norm_safe(N_b * cb + Y_g * (sb / 0.54), N_b), b_col, {t, f32(s) / 8.0}})
					}
				}
				for s in 0 ..< 8 {
					sn := (s + 1) % 8
					z3_append_tri_idx(m, b_s, ring_s + u32(sn), ring_s + u32(s))
					z3_append_tri_idx(m, b_s + 1, ring_s + u32(6 * 8 + s), ring_s + u32(6 * 8 + sn))
				}
				for k in 0 ..< 6 {
					r0 := ring_s + u32(k * 8)
					r1 := r0 + 8
					for s in 0 ..< 8 {
						sn := (s + 1) % 8
						z3_append_tri_idx(m, r0 + u32(s), r0 + u32(sn), r1 + u32(sn))
						z3_append_tri_idx(m, r0 + u32(s), r1 + u32(sn), r1 + u32(s))
					}
				}
			}
		}
	}

	// 4 Faceted crumbled Pu'er tea shards grounded on the cotton wrapper beside the +X broken wedge
	{
		shard_cfgs := [4][7]f32{
			{+0.064, -0.004, 0.018, 0.008, 0.013, -0.55, 411},
			{+0.088, -0.036, 0.013, 0.007, 0.010, -1.25, 439},
			{+0.044, -0.028, 0.010, 0.006, 0.009,  0.40, 467},
			{+0.090, +0.016, 0.009, 0.005, 0.008,  1.10, 491},
		}
		for sc, si in shard_cfgs {
			r_mm := math.sqrt(sc[0] * sc[0] + sc[1] * sc[1]) * 1000.0
			wy := mianzhi_y_mm(r_mm, math.atan2(sc[1], sc[0])) * 0.001
			add_charcoal_lump(m, tea_c + Vec3{sc[0], wy + sc[3] * 0.72, sc[1]}, {sc[2], sc[3], sc[4]}, sc[5], u32(sc[6]), (si % 2 == 0) ? puer_col : puer_dk)
		}
	}

	// 14 Original + 16 Pass-4 Zenith Loose Dark Tea Leaves & Golden-Tip Crumbs Grounded on Cotton Wrapper (Clearing Wax Chop)!
	{
		crumb_xz := [14][2]f32{
			{0.024, -0.006}, {0.031,  0.005}, {0.036, -0.018}, {0.041,  0.009}, {0.044, -0.006},
			{0.047, -0.026}, {0.051,  0.011}, {0.055,  0.004}, {0.067,  0.014}, {0.079, -0.014},
			{0.076,  0.005}, {0.081, -0.012}, {0.084,  0.020}, {0.082, -0.034},
		}
		for i in 0 ..< 14 {
			h := hash_u32(u32(811 + i * 37))
			yaw := 5.83 * h
			is_gold := (i % 4 == 1)
			L := 0.0022 + 0.0013 * h
			W := is_gold ? f32(0.00072) : f32(0.00118)
			H := is_gold ? f32(0.00058) : f32(0.00086)
			cx_c, cz_c := crumb_xz[i][0], crumb_xz[i][1]
			wy := mianzhi_y_mm(math.sqrt(cx_c * cx_c + cz_c * cz_c) * 1000.0, math.atan2(cz_c, cx_c)) * 0.001
			C_cr := tea_c + Vec3{cx_c, wy + H, cz_c}
			base_c := is_gold ? gold_tip : ((i % 2 == 0) ? puer_dk : puer_col)
			lcol := scale_rgb(base_c, 0.88 + 0.12 * h)

			KR :: 7; SJ :: 8
			pos: [KR * SJ]Vec3
			ref_a: [KR * SJ]Vec3
			cols_a: [KR * SJ]Vec4
			ctrs: [KR]Vec3
			for k in 0 ..< KR {
				t := f32(k) / 6.0
				q := 0.46 + 0.54 * math.sin(math.PI * t)
				u_l := 2.0 * t - 1.0
				ctrs[k] = C_cr + rot_y({L * u_l, 0.00032 * u_l * u_l, 0.00038 * math.sin(math.TAU * t)}, yaw)
				for j in 0 ..< SJ {
					a := math.TAU * f32(j) / f32(SJ)
					loc := Vec3{L * u_l, H * q * math.cos(a) + 0.00032 * u_l * u_l, W * q * math.sin(a) + 0.00038 * math.sin(math.TAU * t)}
					idx := k * SJ + j
					pos[idx] = C_cr + rot_y(loc, yaw)
					ref_a[idx] = norm_safe(pos[idx] - ctrs[k])
					cols_a[idx] = lcol
				}
			}
			z3_add_wrapped_grid(m, SJ, KR - 1, pos[:], ref_a[:], cols_a[:], true, false)
			ax0 := norm_safe(ctrs[0] - ctrs[1])
			ax1 := norm_safe(ctrs[KR - 1] - ctrs[KR - 2])
			for j in 0 ..< SJ {
				jn := (j + 1) % SJ
				emit_tri_oriented(m, ctrs[0], pos[jn], pos[j], ax0, lcol)
				emit_tri_oriented(m, ctrs[KR - 1], pos[(KR - 1) * SJ + j], pos[(KR - 1) * SJ + jn], ax1, lcol)
			}
		}

		// Pass-4 Zenith: 16 Additional Closed 9x8 Curled Loose Crumbs & Golden Tips Grounded Inside Exposed Wedge!
		for i in 0 ..< 16 {
			h := hash_u32(u32(4871 + 97 * i))
			X_l := 0.036 + 0.011 * f32(i % 4) + 0.0009 * math.sin(17.0 * h)
			Z_l := -0.010 + 0.0095 * f32(i / 4) + 0.0009 * math.cos(23.0 * h)
			is_gold := (i % 4 == 1)
			yaw := 6.1 * h
			L := is_gold ? f32(0.00235) : (0.00125 + 0.00055 * h)
			W := is_gold ? f32(0.00058) : f32(0.00112)
			H := is_gold ? f32(0.00048) : f32(0.00083)
			lcol := is_gold ? gold_tip : ((i % 2 == 0) ? puer_dk : puer_col)

			KR :: 9; SJ :: 8
			loc_p: [KR * SJ]Vec3
			loc_c: [KR]Vec3
			max_dy: f32 = -1e9
			for k in 0 ..< KR {
				t := f32(k) / 8.0
				b := 2.0 * t - 1.0
				loc_c[k] = rot_y({L * b, 0.00031 * b * b, 0.00029 * math.sin(4.0 * t)}, yaw)
				for j in 0 ..< SJ {
					a := math.TAU * f32(j) / f32(SJ)
					q := (0.31 + 0.69 * math.sin(math.PI * t)) * (1.0 + 0.095 * math.sin(3.0 * a + 7.0 * h + 2.0 * t))
					D := rot_y({L * b, H * q * math.cos(a) + 0.00031 * b * b, W * q * math.sin(a) + 0.00029 * math.sin(4.0 * t)}, yaw)
					loc_p[k * SJ + j] = D
					wx, wz := X_l + D.x, Z_l + D.z
					wy := mianzhi_y_mm(math.sqrt(wx * wx + wz * wz) * 1000.0, math.atan2(wz, wx)) * 0.001
					max_dy = max(max_dy, wy - D.y)
				}
			}
			wpos: [KR * SJ]Vec3
			wref: [KR * SJ]Vec3
			wcol: [KR * SJ]Vec4
			wctr: [KR]Vec3
			for k in 0 ..< KR {
				wctr[k] = tea_c + Vec3{X_l + loc_c[k].x, max_dy + loc_c[k].y, Z_l + loc_c[k].z}
				for j in 0 ..< SJ {
					idx := k * SJ + j
					D := loc_p[idx]
					wpos[idx] = tea_c + Vec3{X_l + D.x, max_dy + D.y, Z_l + D.z}
					wref[idx] = norm_safe(wpos[idx] - wctr[k])
					wcol[idx] = lcol
				}
			}
			z3_add_wrapped_grid(m, SJ, KR - 1, wpos[:], wref[:], wcol[:], true, false)
			ax0 := norm_safe(wctr[0] - wctr[1])
			ax1 := norm_safe(wctr[KR - 1] - wctr[KR - 2])
			for j in 0 ..< SJ {
				jn := (j + 1) % SJ
				emit_tri_oriented(m, wctr[0], wpos[jn], wpos[j], ax0, lcol)
				emit_tri_oriented(m, wctr[KR - 1], wpos[(KR - 1) * SJ + j], wpos[(KR - 1) * SJ + jn], ax1, lcol)
			}
		}
	}

	// 1E. Pass-4 Zenith `chazhen` Pu'er Tea Pick (Exact pk0..pk3, 48-Seg Contoured Bone Grip, Carved Ferrule, 12-Facet Forged Iron Blade!)
	pk0 := tea_c + Vec3{+0.088, 0.052, -0.078}
	pk1 := tea_c + Vec3{-0.056, 0.052,  0.034}
	pk2 := tea_c + Vec3{-0.074, 0.052,  0.048}
	pk3 := tea_c + Vec3{-0.120, 0.052,  0.084}
	add_sphere_clean(m, pk0, 0.0082, 8, 18, brass)
	{
		D_p := norm_safe(pk1 - pk0)
		U_p := Vec3{0, 1, 0}
		V_p := norm_safe(vec3_cross(D_p, U_p))
		// 48-sector contoured turned bone handle pk0 -> pk1
		BS_P :: 48
		grip_k := [12][2]f32{
			{0.000, 0.0080}, {0.025, 0.0082}, {0.060, 0.0076}, {0.120, 0.0072},
			{0.320, 0.0078}, {0.480, 0.0080}, {0.620, 0.0080}, {0.780, 0.0076},
			{0.880, 0.0072}, {0.940, 0.0078}, {0.970, 0.0082}, {1.000, 0.0080},
		}
		gpos := make([]Vec3, 12 * BS_P, context.temp_allocator)
		gref := make([]Vec3, 12 * BS_P, context.temp_allocator)
		gcol := make([]Vec4, 12 * BS_P, context.temp_allocator)
		for ki in 0 ..< 12 {
			ctr := pk0 + (pk1 - pk0) * grip_k[ki][0]
			rr := grip_k[ki][1]
			for j in 0 ..< BS_P {
				a := math.TAU * f32(j) / f32(BS_P)
				rad := U_p * math.cos(a) + V_p * math.sin(a)
				idx := ki * BS_P + j
				gpos[idx] = ctr + rad * rr
				gref[idx] = rad
				gcol[idx] = scale_rgb(bone, 0.96 + 0.04 * math.sin(3.0 * a + 5.0 * grip_k[ki][0]))
			}
		}
		z3_add_wrapped_grid(m, BS_P, 11, gpos, gref, gcol, true, false)

		// Pass-5 Singularity: 4 Carved Ivory Inlay Collars Around `chazhen` Pick Handle (96 x 9 wrapped grids!)
		{
			ivory_c  := Vec4{0.955, 0.895, 0.745, MAT_GLAZED}
			groove_c := scale_rgb(bone, 0.60)
			col_fracs := [4]f32{0.105, 0.175, 0.815, 0.895}
			col_off   := [9]f32{-1.8, -1.5, -1.1, -0.45, 0.0, 0.45, 1.1, 1.5, 1.8}
			col_rel   := [9]f32{-0.08, 0.12, 0.32, 0.38, 0.16, 0.38, 0.32, 0.12, -0.08}
			handle_len := math.sqrt(mesh_dot(pk1 - pk0, pk1 - pk0))
			IC_S :: 96
			ipos := make([]Vec3, 9 * IC_S, context.temp_allocator)
			iref := make([]Vec3, 9 * IC_S, context.temp_allocator)
			icol := make([]Vec4, 9 * IC_S, context.temp_allocator)
			for cf in col_fracs {
				for st_k in 0 ..< 9 {
					f_s := clamp(cf + (col_off[st_k] * 0.001) / max(handle_len, 1e-4), f32(0.0), f32(1.0))
					// Piecewise-linear grip_k radius at displaced fraction f_s
					r_base := grip_k[0][1]
					for gi in 0 ..< 11 {
						if f_s >= grip_k[gi][0] && f_s <= grip_k[gi + 1][0] {
							tf := (f_s - grip_k[gi][0]) / max(grip_k[gi + 1][0] - grip_k[gi][0], f32(1e-5))
							r_base = lerp_f32(grip_k[gi][1], grip_k[gi + 1][1], tf)
							break
						}
					}
					ctr := pk0 + (pk1 - pk0) * cf + D_p * (col_off[st_k] * 0.001)
					cc := (st_k == 4) ? groove_c : ivory_c
					for j in 0 ..< IC_S {
						a := math.TAU * f32(j) / f32(IC_S)
						rad_d := U_p * math.cos(a) + V_p * math.sin(a)
						flute := (st_k == 4) ? (0.000055 * math.cos(16.0 * a)) : f32(0.0)
						rr := r_base + 0.001 * col_rel[st_k] + flute
						idx := st_k * IC_S + j
						ipos[idx] = ctr + rad_d * rr
						iref[idx] = rad_d
						icol[idx] = cc
					}
				}
				z3_add_wrapped_grid(m, IC_S, 8, ipos, iref, icol, true, false)
			}
		}

		// Brass ferrule + carved 10-flute bone sleeve (pk1 -> pk2)
		add_cylinder_between(m, pk1, pk2, 0.0092, 0.0084, 32, brass)
		FS :: 40
		fs_s  := [9]f32{0.12, 0.15, 0.20, 0.24, 0.50, 0.76, 0.80, 0.85, 0.88}
		fs_dr := [9]f32{0.00012, 0.00048, 0.00052, 0.00032, 0.00062, 0.00032, 0.00052, 0.00048, 0.00012}
		fpos: [9 * FS]Vec3
		for k in 0 ..< 9 {
			c_k := pk1 + (pk2 - pk1) * fs_s[k]
			for j in 0 ..< FS {
				a := math.TAU * f32(j) / f32(FS)
				R := 0.0092 - 0.0008 * fs_s[k] + fs_dr[k]
				if k == 4 { R += 0.00015 * math.cos(10.0 * a) }
				fpos[k * FS + j] = c_k + (U_p * math.cos(a) + V_p * math.sin(a)) * R
			}
		}
		for k in 0 ..< 8 {
			fcol := (k == 0 || k == 1 || k == 6 || k == 7) ? brass : bone
			for j in 0 ..< FS {
				jn := (j + 1) % FS
				am := math.TAU * (f32(j) + 0.5) / f32(FS)
				ref := U_p * math.cos(am) + V_p * math.sin(am)
				emit_quad_oriented(m, fpos[k * FS + j], fpos[k * FS + jn], fpos[(k + 1) * FS + jn], fpos[(k + 1) * FS + j], ref, fcol)
			}
		}
		for end_k in ([2]int{0, 8}) {
			s_e := fs_s[end_k]
			c_e := pk1 + (pk2 - pk1) * s_e
			r_in := (0.0092 - 0.0008 * s_e) - 0.00004
			ref_e := (end_k == 0) ? -D_p : D_p
			for j in 0 ..< FS {
				jn := (j + 1) % FS
				a0 := math.TAU * f32(j) / f32(FS)
				a1 := math.TAU * f32(jn) / f32(FS)
				in0 := c_e + (U_p * math.cos(a0) + V_p * math.sin(a0)) * r_in
				in1 := c_e + (U_p * math.cos(a1) + V_p * math.sin(a1)) * r_in
				emit_quad_oriented(m, fpos[end_k * FS + j], fpos[end_k * FS + jn], in1, in0, ref_e, brass)
			}
		}

		// 12-Facet Hammer-Forged Iron Needle Blade (pk2 -> pk3, crisp alternating facets + capped tip!)
		D_b := norm_safe(pk3 - pk2)
		V_b := norm_safe(vec3_cross(D_b, U_p))
		bl_k := [6][2]f32{{0.0, 0.0046}, {0.12, 0.0041}, {0.38, 0.0032}, {0.72, 0.0019}, {0.94, 0.00065}, {1.0, 0.00018}}
		BF :: 12
		bpts: [6][BF]Vec3
		for ki in 0 ..< 6 {
			ctr := pk2 + (pk3 - pk2) * bl_k[ki][0]
			rr := bl_k[ki][1]
			for j in 0 ..< BF {
				a := math.TAU * f32(j) / f32(BF)
				bpts[ki][j] = ctr + (U_p * math.cos(a) + V_b * math.sin(a)) * rr
			}
		}
		for ki in 0 ..< 5 {
			for j in 0 ..< BF {
				jn := (j + 1) % BF
				am := math.TAU * (f32(j) + 0.5) / f32(BF)
				ref := U_p * math.cos(am) + V_b * math.sin(am)
				fc := scale_rgb(iron_bl, (j % 2 == 0) ? 0.89 : 1.08)
				emit_quad_oriented(m, bpts[ki][j], bpts[ki][jn], bpts[ki + 1][jn], bpts[ki + 1][j], ref, fc)
			}
		}
		for j in 0 ..< BF {
			jn := (j + 1) % BF
			emit_tri_oriented(m, pk3, bpts[5][j], bpts[5][jn], D_b, scale_rgb(iron_bl, 1.08))
		}
	}

	// --- 2. Folded Indigo Linen Cloth, Swallowtail-Notched Bamboo Scoop w/ 36 Curled Jade Leaves & Tongs ---
	cl_c := Vec3{-0.40, cy, -0.24}
	cyaw: f32 = -0.08
	add_stall_contact_rim(m, cl_c + Vec3{0, 0.002, 0}, 0.112, 0.068, cyaw, 0.010, ao_in, ao_out, true)
	for fi in 0 ..< 3 {
		cc := scale_rgb(indigo_cl, 0.88 + 0.09 * f32(fi))
		add_beveled_box(m, cl_c + Vec3{f32(fi) * 0.0015, 0.004 + f32(fi) * 0.0068, 0}, {0.222 - f32(fi) * 0.004, 0.0068, 0.136 - f32(fi) * 0.004}, cyaw, 0.0022, cc)
	}

	// 16x16 Smooth Concentric Hollowed Bamboo Tea Scoop (Cha Ze) w/ Carved Swallowtail Notch & 36 Curled Jade Leaves!
	{
		sc_c := cl_c + Vec3{0.005, 0.034, -0.026}
		AX  :: 16
		ARC :: 16
		scoop_pos :: proc(sc_c: Vec3, cyaw, u, j_f, dr: f32) -> (pos: Vec3, out_n: Vec3) {
			x := lerp_f32(+0.072, -0.078, u)
			// Carved swallowtail notch at +X handle end (u near 0, central arc j_f near 0.5)
			g := max(f32(0.0), 1.0 - 16.0 * u)
			v_n := abs(j_f - 0.5)
			x -= 0.0036 * g * max(f32(0.0), 1.0 - 8.0 * v_n)
			r := 0.011 + 0.012 * math.sin(u * math.PI * 0.85) + dr
			a := -math.PI * 0.88 + j_f * (math.PI * 0.76)
			y := -0.013 + (0.011 + 0.012 * math.sin(u * math.PI * 0.85)) + r * math.sin(a)
			pos = sc_c + rot_y({x, y, r * math.cos(a)}, cyaw)
			out_n = rot_y({0, math.sin(a), math.cos(a)}, cyaw)
			return
		}

		out_start := u32(len(m.verts))
		for i in 0 ..= AX {
			u := f32(i) / f32(AX)
			for j in 0 ..= ARC {
				jf := f32(j) / f32(ARC)
				p, n := scoop_pos(sc_c, cyaw, u, jf, 0.0)
				append(&m.verts, Vertex3D{p, n, bamboo, {u, jf}})
			}
		}
		in_start := u32(len(m.verts))
		for i in 0 ..= AX {
			u := f32(i) / f32(AX)
			for j in 0 ..= ARC {
				jf := f32(j) / f32(ARC)
				p, n := scoop_pos(sc_c, cyaw, u, jf, -0.0022)
				append(&m.verts, Vertex3D{p, -n, bamboo_lt, {u, jf}})
			}
		}
		st := u32(ARC + 1)
		for i in 0 ..< AX {
			ro0 := out_start + u32(i) * st; ro1 := ro0 + st
			ri0 := in_start + u32(i) * st;  ri1 := ri0 + st
			for j in 0 ..< ARC {
				append(&m.indices, ro0 + u32(j), ro0 + u32(j + 1), ro1 + u32(j + 1), ro0 + u32(j), ro1 + u32(j + 1), ro1 + u32(j))
				append(&m.indices, ri0 + u32(j), ri1 + u32(j), ri1 + u32(j + 1), ri0 + u32(j), ri1 + u32(j + 1), ri0 + u32(j + 1))
			}
		}
		for i in 0 ..< AX {
			u0 := f32(i) / f32(AX); u1 := f32(i + 1) / f32(AX)
			for jf in ([2]f32{0.0, 1.0}) {
				o0, _ := scoop_pos(sc_c, cyaw, u0, jf, 0.0)
				o1, _ := scoop_pos(sc_c, cyaw, u1, jf, 0.0)
				n0, _ := scoop_pos(sc_c, cyaw, u0, jf, -0.0022)
				n1, _ := scoop_pos(sc_c, cyaw, u1, jf, -0.0022)
				emit_quad_oriented(m, o0, o1, n1, n0, {0, 1, 0}, bamboo_lt)
			}
		}
		notch_dk := scale_rgb(bamboo_lt, 0.79)
		for j in 0 ..< ARC {
			j0 := f32(j) / f32(ARC); j1 := f32(j + 1) / f32(ARC)
			for u_end in ([2]f32{0.0, 1.0}) {
				o0, _ := scoop_pos(sc_c, cyaw, u_end, j0, 0.0)
				o1, _ := scoop_pos(sc_c, cyaw, u_end, j1, 0.0)
				n0, _ := scoop_pos(sc_c, cyaw, u_end, j0, -0.0022)
				n1, _ := scoop_pos(sc_c, cyaw, u_end, j1, -0.0022)
				ex: f32 = (u_end == 0.0) ? 1.0 : -1.0
				ec := (u_end == 0.0 && j >= 6 && j <= 9) ? notch_dk : bamboo_lt
				emit_quad_oriented(m, o0, o1, n1, n0, rot_y({ex, 0, 0}, cyaw), ec)
			}
		}

		// Pass-5 Singularity: 48 Finely Curled Emerald-Silver Tea Leaves (LR=33, LS=20) w/ Silver-Tip Fuzz!
		{
			jade_pal := [4]Vec4{
				leaf_grn,
				leaf_lt,
				{0.105, 0.275, 0.145, MAT_MATTE},
				{0.335, 0.505, 0.235, MAT_MATTE},
			}
			silver_tip := Vec4{0.625, 0.700, 0.475, MAT_MATTE}
			LR :: 33
			LS :: 20
			for i in 0 ..< 48 {
				row := i / 12
				col := i % 12
				h := hash_u32(u32(1709 + i * 53))
				phase := math.TAU * h
				is_top := (row == 3)
				X_l := -0.055 + 0.0096 * f32(col) + 0.00038 * math.sin(phase)
				Z_l := is_top ? (0.00135 * math.cos(phase)) : (0.0056 * f32(row - 1))
				base_c := jade_pal[(3 * i + col / 2) % 4]

				loc_p: [LR * LS]Vec3
				loc_c: [LR]Vec3
				max_shift: f32 = 0.0
				for k in 0 ..< LR {
					t := f32(k) / 32.0
					s_pi := math.sin(math.PI * t)
					b := (5.35 + 0.85 * h) * t + phase
					x := X_l + (0.0080 + 0.00072 * h) * (t - 0.5)
					z := Z_l + 0.00104 * math.sin(b)
					u := clamp((0.072 - x) / 0.150, f32(0.0), f32(1.0))
					r := 0.0088 + 0.012 * math.sin(0.85 * math.PI * u)
					q := 0.20 + 0.80 * s_pi
					roll := 0.32 + 0.82 * math.sin(b) + 0.62 * (t - 0.5)
					fl := -0.0108 + r - math.sqrt(max(f32(1e-8), r * r - z * z))
					curl := 0.00122 * s_pi + 0.00058 * (1.0 - math.cos(5.6 * t))
					y := fl + 0.00085 + curl + (is_top ? f32(0.00255) : f32(0.0))
					loc_c[k] = {x, y, z}
					cr_r, sr_r := math.cos(roll), math.sin(roll)
					for j in 0 ..< LS {
						a := math.TAU * f32(j) / f32(LS)
						ca, sa := math.cos(a), math.sin(a)
						w_l := 0.00168 * q * ca
						d_l := q * (0.00058 * sa + 0.00032 * ca * ca)
						dz_l := w_l * cr_r - d_l * sr_r
						dy_l := w_l * sr_r + d_l * cr_r
						pz := z + dz_l
						py := y + dy_l
						loc_p[k * LS + j] = {x, py, pz}
						fl_p := -0.0108 + r - math.sqrt(max(f32(1e-8), r * r - pz * pz)) + (is_top ? f32(0.0022) : f32(0.00018))
						if fl_p - py > max_shift { max_shift = fl_p - py }
					}
				}

				lpos: [LR * LS]Vec3
				lref: [LR * LS]Vec3
				lcol: [LR * LS]Vec4
				lctr: [LR]Vec3
				for k in 0 ..< LR {
					t := f32(k) / 32.0
					lctr[k] = sc_c + rot_y({loc_c[k].x, loc_c[k].y + max_shift, loc_c[k].z}, cyaw)
					tip_w := 0.78 * max(f32(0.0), (t - 0.72) / 0.28)
					for j in 0 ..< LS {
						idx := k * LS + j
						lp := loc_p[idx]
						lpos[idx] = sc_c + rot_y({lp.x, lp.y + max_shift, lp.z}, cyaw)
						lref[idx] = norm_safe(lpos[idx] - lctr[k])
						jc := base_c
						if j == 5 {
							jc = scale_rgb(jc, 1.19)
						} else if j == 14 || j == 15 {
							jc = scale_rgb(jc, 0.78)
						}
						if tip_w > 0.001 {
							jc = tint_rgb(jc, silver_tip, tip_w)
						}
						lcol[idx] = jc
					}
				}
				z3_add_wrapped_grid(m, LS, LR - 1, lpos[:], lref[:], lcol[:], true, false)
				ax0 := norm_safe(lctr[0] - lctr[1])
				ax1 := norm_safe(lctr[LR - 1] - lctr[LR - 2])
				for j in 0 ..< LS {
					jn := (j + 1) % LS
					emit_tri_oriented(m, lctr[0], lpos[jn], lpos[j], ax0, base_c)
					emit_tri_oriented(m, lctr[LR - 1], lpos[(LR - 1) * LS + j], lpos[(LR - 1) * LS + jn], ax1, lcol[(LR - 1) * LS + j])
				}
			}
		}
	}

	// Refined spring-hinged bamboo tea tongs (Cha Jia) resting cleanly alongside scoop
	{
		tg_c := cl_c + Vec3{0.0, 0.026, 0.028}
		add_sphere_clean(m, tg_c + rot_y({+0.084, 0, 0}, cyaw), 0.0052, 6, 10, bamboo)
		for ts in ([2]f32{-1.0, 1.0}) {
			add_cylinder_between(
				m,
				tg_c + rot_y({+0.084, 0, ts * 0.002}, cyaw),
				tg_c + rot_y({-0.082, 0, ts * 0.012}, cyaw),
				0.0046, 0.0028, 10, bamboo_lt,
			)
		}
	}
}

// Pass-4 Zenith: Tier 2/3 Woven Bamboo Cake Steamer (64 Individual Beveled Bamboo Slats w/ Longitudinal Grain,
// Roasted Rattan Braids + 8 Vertical 3-Strand Rattan Bindings/Tier, 288-Seg Perforated Lace Liner w/ Turned Hem)
// Revealing 4 Scalloped 10-Petal Golden Osmanthus Cakes (7 Four-Petal Blossoms Each!) & Beveled Wooden Cake Lifter!
@(private="file")
add_bamboo_steamer_and_cakes :: proc(m: ^Mesh_Data, base: Vec3, bamboo: Vec4) {
	hoop_dk := Vec4{0.46, 0.33, 0.16, MAT_BAMBOO}
	rattan  := Vec4{0.285, 0.165, 0.073, MAT_BAMBOO}
	hoop_lt := Vec4{0.84, 0.68, 0.40, MAT_BAMBOO}
	liner   := Vec4{0.34, 0.22, 0.10, MAT_BAMBOO}
	cake_lo := Vec4{0.86, 0.52, 0.14, MAT_MATTE}
	cake_hi := Vec4{0.99, 0.80, 0.34, MAT_MATTE}
	stamp   := Vec4{1.00, 0.865, 0.445, MAT_MATTE}
	amber   := Vec4{0.925, 0.365, 0.038, MAT_MATTE}
	floret  := Vec4{0.98, 0.48, 0.06, MAT_MATTE}
	lift_w  := Vec4{0.67, 0.395, 0.175, MAT_WOOD}
	lift_bv := Vec4{0.83, 0.57, 0.285, MAT_WOOD}

	ajar_p :: proc(base, local_p: Vec3, is_upper: bool) -> Vec3 {
		if !is_upper {
			return base + local_p
		}
		pivot := Vec3{0, 0.072, 0.114}
		return base + pivot + rot_x(local_p - pivot, 0.15)
	}

	ST_SEGS :: 128
	profile := [10][2]f32{
		{0.114, 0.000}, {0.116, 0.002}, {0.116, 0.004}, {0.119, 0.006}, {0.119, 0.014},
		{0.116, 0.016}, {0.116, 0.057}, {0.119, 0.059}, {0.119, 0.067}, {0.114, 0.072},
	}
	slat_f   := [7]f32{0.0, 0.045, 0.105, 0.50, 0.895, 0.955, 1.0}
	slat_r   := [7]f32{0.116, 0.11685, 0.11725, 0.11738, 0.11725, 0.11685, 0.116}
	slat_mul := [6]f32{0.77, 0.91, 1.025, 1.015, 0.91, 0.77}

	for tier_i in 0 ..< 2 {
		upper := (tier_i == 1)
		y := f32(tier_i) * 0.072
		start := len(m.verts)
		for i in 0 ..< ST_SEGS {
			a := math.TAU * f32(i) / f32(ST_SEGS)
			b := math.TAU * f32(i + 1) / f32(ST_SEGS)
			u := Vec3{math.cos(a), 0, math.sin(a)}
			v := Vec3{math.cos(b), 0, math.sin(b)}
			out_m := norm_safe(u + v)
			slat_c := scale_rgb(bamboo, (i % 2 == 0) ? 1.04 : 0.94)
			for j in 0 ..< 9 {
				if j == 5 {
					// 128 individual 6-quad beveled vertical bamboo slats + 3 longitudinal grain ribbons each!
					y0_s, y1_s := y + 0.016, y + 0.057
					sp_lo: [7]Vec3
					sp_hi: [7]Vec3
					for sf in 0 ..< 7 {
						ang := lerp_f32(a, b, slat_f[sf])
						ud := Vec3{math.cos(ang), 0, math.sin(ang)}
						sp_lo[sf] = ud * slat_r[sf] + Vec3{0, y0_s, 0}
						sp_hi[sf] = ud * slat_r[sf] + Vec3{0, y1_s, 0}
					}
					for sf in 0 ..< 6 {
						emit_quad_oriented(m, sp_lo[sf], sp_hi[sf], sp_hi[sf + 1], sp_lo[sf + 1], out_m, scale_rgb(slat_c, slat_mul[sf]))
					}
					grain_f := [3]f32{0.235, 0.425, 0.745}
					grain_m := [3]f32{0.84, 1.075, 0.90}
					for gi in 0 ..< 3 {
						gf := grain_f[gi]
						ang0 := lerp_f32(a, b, gf - 0.010)
						ang1 := lerp_f32(a, b, gf + 0.010)
						d0 := Vec3{math.cos(ang0), 0, math.sin(ang0)}
						d1 := Vec3{math.cos(ang1), 0, math.sin(ang1)}
						rr_g :: f32(0.11738)
						g0_lo := d0 * rr_g + out_m * 0.000055 + Vec3{0, y + 0.0185, 0}
						g1_lo := d1 * rr_g + out_m * 0.000055 + Vec3{0, y + 0.0185, 0}
						g0_hi := d0 * rr_g + out_m * 0.000055 + Vec3{0, y + 0.0550, 0}
						g1_hi := d1 * rr_g + out_m * 0.000055 + Vec3{0, y + 0.0550, 0}
						emit_quad_oriented(m, g0_lo, g0_hi, g1_hi, g1_lo, out_m, scale_rgb(bamboo, grain_m[gi]))
					}
					continue
				}
				p0, q0 := profile[j], profile[j + 1]
				h, k := Vec3{0, y + p0[1], 0}, Vec3{0, y + q0[1], 0}
				col := (j == 3 || j == 7) ? hoop_dk : slat_c
				emit_quad_oriented(m, h + u * p0[0], k + u * q0[0], k + v * q0[0], h + v * p0[0], out_m, col)
			}
			h, k := Vec3{0, y, 0}, Vec3{0, y + 0.072, 0}
			f := upper ? h : Vec3{0, 0.053, 0}
			add_quad_normals(m, f + u * 0.106, f + v * 0.106, k + v * 0.106, k + u * 0.106, -u, -v, -v, -u, liner)
			emit_quad_oriented(m, k + u * 0.114, k + u * 0.106, k + v * 0.106, k + v * 0.114, {0, 1, 0}, hoop_lt)
			if upper {
				emit_quad_oriented(m, h + u * 0.114, h + v * 0.114, h + v * 0.106, h + u * 0.106, {0, -1, 0}, liner)
			} else {
				emit_tri_oriented(m, h, h + u * 0.114, h + v * 0.114, {0, -1, 0}, liner)
				emit_tri_oriented(m, f, f + v * 0.106, f + u * 0.106, {0,  1, 0}, hoop_lt)
			}
		}

		// Double-braided woven rattan hoops (256 x 8 closed tubes!) + 16 vertical 3-strand rattan binding stations!
		for hy in ([2]f32{0.010, 0.063}) {
			for st in 0 ..< 2 {
				pts: [256]Vec3
				rs: [256]f32
				for i in 0 ..< 256 {
					a := math.TAU * f32(i) / 256.0
					q := 32.0 * a + math.PI * f32(st)
					r := 0.1204 + 0.0014 * math.cos(q)
					pts[i] = {r * math.cos(a), y + hy + 0.0014 * math.sin(q), r * math.sin(a)}
					rs[i] = 0.0012
				}
				add_tube_apex(m, pts[:], rs[:], 8, (st == 0) ? hoop_lt : rattan, false, false, true)
			}
		}
		bind_prof := [6][2]f32{{0.1195, 0.007}, {0.1229, 0.010}, {0.1182, 0.017}, {0.1182, 0.056}, {0.1229, 0.063}, {0.1195, 0.066}}
		for bi in 0 ..< 16 {
			a := math.TAU * (f32(bi) + 0.5) / 16.0
			U_b := Vec3{math.cos(a), 0, math.sin(a)}
			T_b := Vec3{-math.sin(a), 0, math.cos(a)}
			for toff in ([3]f32{-0.0021, 0.0, 0.0021}) {
				wpts: [6]Vec3
				wrad: [6]f32
				for k in 0 ..< 6 {
					wpts[k] = U_b * bind_prof[k][0] + T_b * toff + Vec3{0, y + bind_prof[k][1], 0}
					wrad[k] = 0.00078
				}
				add_tube_apex(m, wpts[:], wrad[:], 6, rattan, true, true, false)
			}
		}

		// 576-Segment Perforated Lace Oiled-Paper Steaming Liner w/ 48 Genuine Apertures + Aperture Walls!
		if !upper {
			ivory := Vec4{0.985, 0.955, 0.855, MAT_MATTE}
			oil   := Vec4{0.930, 0.868, 0.695, MAT_MATTE}
			Y := Vec3{0, 1, 0}
			PN :: 576
			p0_arr := make([]Vec3, PN, context.temp_allocator)
			p1_arr := make([]Vec3, PN, context.temp_allocator)
			p2_arr := make([]Vec3, PN, context.temp_allocator)
			p3_arr := make([]Vec3, PN, context.temp_allocator)
			p4_arr := make([]Vec3, PN, context.temp_allocator)
			for i in 0 ..< PN {
				a := math.TAU * f32(i) / f32(PN)
				U := Vec3{math.cos(a), 0, math.sin(a)}
				w := math.cos(48.0 * a)
				s := math.sin(48.0 * a)
				p0_arr[i] = U * 0.0890 + Y * 0.05325
				p1_arr[i] = U * 0.0950 + Y * (0.05365 + 0.00020 * w)
				p2_arr[i] = U * 0.0990 + Y * (0.05435 + 0.00030 * w)
				p3_arr[i] = U * (0.1020 + 0.0021 * w) + Y * (0.0554 + 0.00065 * s)
				p4_arr[i] = p3_arr[i] - Y * 0.00032
			}
			ctr_p := Vec3{0, 0.05325, 0}
			ap_d := Y * 0.00024
			for i in 0 ..< PN {
				inext := (i + 1) % PN
				am := math.TAU * (f32(i) + 0.5) / f32(PN)
				Um := Vec3{math.cos(am), 0, math.sin(am)}
				Tm := Vec3{-Um.z, 0, Um.x}
				emit_tri_oriented(m, ctr_p, p0_arr[inext], p0_arr[i], Y, ivory)
				emit_quad_oriented(m, p0_arr[i], p0_arr[inext], p1_arr[inext], p1_arr[i], Y, ivory)
				mod12 := i % 12
				if mod12 < 4 || mod12 > 7 {
					emit_quad_oriented(m, p1_arr[i], p1_arr[inext], p2_arr[inext], p2_arr[i], Y, oil)
				} else {
					// Aperture walls along inner/outer missing-cell arcs + radial end walls!
					emit_quad_oriented(m, p1_arr[i], p1_arr[inext], p1_arr[inext] - ap_d, p1_arr[i] - ap_d, Um, oil)
					emit_quad_oriented(m, p2_arr[i], p2_arr[i] - ap_d, p2_arr[inext] - ap_d, p2_arr[inext], -Um, oil)
					if mod12 == 4 {
						emit_quad_oriented(m, p1_arr[i], p1_arr[i] - ap_d, p2_arr[i] - ap_d, p2_arr[i], Tm, oil)
					}
					if mod12 == 7 {
						emit_quad_oriented(m, p1_arr[inext], p2_arr[inext], p2_arr[inext] - ap_d, p1_arr[inext] - ap_d, -Tm, oil)
					}
				}
				emit_quad_oriented(m, p2_arr[i], p2_arr[inext], p3_arr[inext], p3_arr[i], Y, ivory)
				emit_quad_oriented(m, p4_arr[i], p4_arr[inext], p3_arr[inext], p3_arr[i], Um, oil)
			}
		}

		if upper {
			lid := [8][4]f32{
				{0, 0.144, 0, 0.114}, {0, 0.148, 0, 0.120}, {0, 0.155, 0, 0.116}, {0, 0.164, 0, 0.104},
				{0, 0.172, 0, 0.087}, {0, 0.179, 0, 0.064}, {0, 0.183, 0, 0.038}, {0, 0.185, 0, 0.012},
			}
			add_fluted_loft(m, {}, lid[:], 64, 24, 0.004, 0.065, bamboo, hoop_lt, true, true)
			{
				Y := Vec3{0, 1, 0}
				lid_h :: proc(r: f32) -> f32 {
					if r <= 0.087 {
						return 0.179 - (r - 0.064) * 0.007 / 0.023
					}
					return 0.172 - (r - 0.087) * 0.008 / 0.017
				}
				sp_pt :: proc(i: int, d: f32) -> Vec3 {
					t := f32(i) / 128.0
					a := math.TAU * t
					r := 0.0645 + 0.0038 * t
					q := math.cos(24.0 * a)
					R := r + d
					h := lid_h(R) + 0.00065 + 0.00023 * q + ((d == 0) ? f32(0.00042) : f32(0.0))
					return Vec3{R * math.cos(a), h, R * math.sin(a)}
				}
				outer_c := scale_rgb(bamboo, 1.12)
				for i in 0 ..< 1280 {
					sh := ((i / 8) % 2 == 0) ? f32(1.035) : f32(0.965)
					ci_in  := scale_rgb(hoop_lt, sh)
					ci_out := scale_rgb(outer_c, sh)
					a0, m0, b0 := sp_pt(i, -0.00142), sp_pt(i, 0.0), sp_pt(i, 0.00142)
					a1, m1, b1 := sp_pt(i + 1, -0.00142), sp_pt(i + 1, 0.0), sp_pt(i + 1, 0.00142)
					emit_tri_oriented(m, a0, m0, m1, Y, ci_in)
					emit_tri_oriented(m, a0, m1, a1, Y, ci_in)
					emit_tri_oriented(m, m0, b0, b1, Y, ci_out)
					emit_tri_oriented(m, m0, b1, m1, Y, ci_out)
				}
			}
			hp: [33]Vec3
			hr: [33]f32
			for i in 0 ..= 32 {
				t := math.PI * f32(i) / 32.0
				hp[i] = {-0.050 * math.cos(t), 0.181 + 0.032 * math.sin(t), 0}
				hr[i] = 0.007 + 0.003 * math.sin(t)
			}
			add_tube_path(m, hp[:], hr[:], 12, hoop_dk, true)
		}

		for j in start ..< len(m.verts) {
			v := &m.verts[j]
			v.pos = ajar_p(base, v.pos, upper)
			if upper {
				v.normal = rot_x(v.normal, 0.15)
			}
		}
	}

	// Pass-5 Singularity: 5 Scalloped 10-Petal Golden Steamed Osmanthus Cakes (160-seg, 9 blossoms + 18 dusted petals each!)
	{
		cake_pos := [5]Vec3{
			{-0.052, 0.05325, -0.032}, { 0.000, 0.05325, -0.052}, {+0.052, 0.05325, -0.032},
			{-0.028, 0.05325, +0.017}, {+0.028, 0.05325, +0.017},
		}
		cake_prof := [8][2]f32{
			{0.0000, 0.0200}, {0.0015, 0.0220}, {0.0040, 0.0235}, {0.0120, 0.0240},
			{0.0200, 0.0235}, {0.0250, 0.0220}, {0.0280, 0.0190}, {0.0290, 0.0160},
		}
		CN :: 160
		Y := Vec3{0, 1, 0}
		for cp, cake_i in cake_pos {
			cpos := make([]Vec3, 8 * CN, context.temp_allocator)
			cref := make([]Vec3, 8 * CN, context.temp_allocator)
			ccol := make([]Vec4, 8 * CN, context.temp_allocator)
			for ri in 0 ..< 8 {
				hh, rr := cake_prof[ri][0], cake_prof[ri][1]
				t_h := hh / 0.029
				cm := mix_vec4(cake_lo, cake_hi, t_h)
				cm.w = MAT_MATTE
				for i in 0 ..< CN {
					a := math.TAU * f32(i) / f32(CN)
					ca, sa := math.cos(a), math.sin(a)
					c10 := math.cos(10.0 * a)
					rad := rr * (1.0 + 0.072 * c10 + 0.012 * math.cos(20.0 * a) + 0.003 * math.cos(40.0 * a))
					idx := ri * CN + i
					cpos[idx] = base + cp + Vec3{rad * ca, hh, rad * sa}
					cref[idx] = {ca, (ri >= 6) ? f32(0.5) : f32(0.0), sa}
					ccol[idx] = scale_rgb(cm, (c10 < 0) ? (1.0 + 0.08 * c10) : f32(1.0))
				}
			}
			z3_add_wrapped_grid(m, CN, 7, cpos, cref, ccol, true, false)

			// Flat upward top center fan closing cake crown (y = 0.029)
			C_k := base + cp + Y * 0.029
			tc_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{C_k, Y, cake_hi, {0.5, 0.5}})
			trim := u32(len(m.verts))
			for i in 0 ..< CN {
				append(&m.verts, Vertex3D{cpos[7 * CN + i], Y, cake_hi, {0.5, 0.5}})
			}
			for i in 0 ..< CN {
				inext := (i + 1) % CN
				z3_append_tri_idx(m, tc_i, trim + u32(inext), trim + u32(i))
			}

			// 10-lobed embossed flower-mold crest + central 20-seg amber boss!
			q0: [CN]Vec3; q1: [CN]Vec3; q2: [CN]Vec3
			for i in 0 ..< CN {
				a := math.TAU * f32(i) / f32(CN)
				U := Vec3{math.cos(a), 0, math.sin(a)}
				r := 0.0054 + 0.00125 * math.cos(10.0 * a)
				q0[i] = C_k + U * (r - 0.00065)
				q1[i] = C_k + U * r + Y * 0.00085
				q2[i] = C_k + U * (r + 0.00065)
			}
			for i in 0 ..< CN {
				inext := (i + 1) % CN
				emit_tri_oriented(m, q0[i], q0[inext], q1[inext], Y, stamp)
				emit_tri_oriented(m, q0[i], q1[inext], q1[i],     Y, stamp)
				emit_tri_oriented(m, q1[i], q1[inext], q2[inext], Y, cake_lo)
				emit_tri_oriented(m, q1[i], q2[inext], q2[i],     Y, cake_lo)
			}
			for i in 0 ..< 20 {
				a0 := math.TAU * f32(i) / 20.0
				a1 := math.TAU * f32((i + 1) % 20) / 20.0
				emit_tri_oriented(m, C_k + Y * 0.0012, C_k + Vec3{0.0023 * math.cos(a1), 0, 0.0023 * math.sin(a1)}, C_k + Vec3{0.0023 * math.cos(a0), 0, 0.0023 * math.sin(a0)}, Y, amber)
			}

			// 9 Delicate four-petal osmanthus blossoms (16-seg petals!) + 18 dusted amber petals per cake!
			for j in 0 ..< 9 {
				b := math.TAU * f32(j) / 9.0 + 0.37 * f32(cake_i)
				U_b := Vec3{math.cos(b), 0, math.sin(b)}
				D_p := C_k + U_b * (0.0105 + 0.00055 * math.sin(3.0 * b))
				for k in 0 ..< 4 {
					d_a := b + math.TAU * f32(k) / 4.0
					Ud := Vec3{math.cos(d_a), 0, math.sin(d_a)}
					Td := Vec3{-math.sin(d_a), 0, math.cos(d_a)}
					E_p := D_p + Ud * 0.00105
					pcol := ((j + k) % 2 == 0) ? amber : floret
					rim_p: [16]Vec3
					for ri in 0 ..< 16 {
						t := math.TAU * f32(ri) / 16.0
						rim_p[ri] = E_p + Ud * (0.00098 * math.cos(t)) + Td * (0.00060 * math.sin(t))
					}
					for ri in 0 ..< 16 {
						rn := (ri + 1) % 16
						emit_tri_oriented(m, E_p + Y * 0.00062, rim_p[rn], rim_p[ri], Y, pcol)
					}
				}
				for ri in 0 ..< 8 {
					a0 := math.TAU * f32(ri) / 8.0
					a1 := math.TAU * f32((ri + 1) % 8) / 8.0
					emit_tri_oriented(m, D_p + Y * 0.00078, D_p + Vec3{0.00048 * math.cos(a1), 0, 0.00048 * math.sin(a1)}, D_p + Vec3{0.00048 * math.cos(a0), 0, 0.00048 * math.sin(a0)}, Y, stamp)
				}
			}
			for j in 0 ..< 18 {
				b := math.TAU * (f32(j) + 0.35) / 18.0 + 0.21 * f32(cake_i)
				E_d := C_k + Vec3{math.cos(b), 0, math.sin(b)} * (0.01365 + 0.00030 * math.sin(5.0 * b))
				Ud := Vec3{math.cos(3.0 * b), 0, math.sin(3.0 * b)}
				Td := Vec3{-Ud.z, 0, Ud.x}
				dc := (j % 3 == 0) ? floret : amber
				drim: [12]Vec3
				for ri in 0 ..< 12 {
					t := math.TAU * f32(ri) / 12.0
					drim[ri] = E_d + Ud * (0.00062 * math.cos(t)) + Td * (0.00029 * math.sin(t))
				}
				for ri in 0 ..< 12 {
					rn := (ri + 1) % 12
					emit_tri_oriented(m, E_d + Y * 0.00023, drim[rn], drim[ri], Y, dc)
				}
			}
		}

		// Subdivided Beveled Wooden Osmanthus Cake Server w/ Gently Dished Top Plateau (z = +0.058)!
		lifter_k := [7][3]f32{
			{-0.059, 0.0060, 0.0012}, {-0.054, 0.0140, 0.0020}, {-0.025, 0.0140, 0.0028},
			{-0.014, 0.0050, 0.0035}, {+0.049, 0.0045, 0.0040}, {+0.058, 0.0060, 0.0040}, {+0.062, 0.0040, 0.0030},
		}
		LSUB :: 8
		LTOT :: 6 * LSUB + 1 // 49 stations
		lrings: [LTOT][8]Vec3
		ltop:   [LTOT][9]Vec3
		for si in 0 ..< LTOT {
			seg := min(si / LSUB, 5)
			fr := f32(si - seg * LSUB) / f32(LSUB)
			lx := lerp_f32(lifter_k[seg][0], lifter_k[seg + 1][0], fr)
			hw := lerp_f32(lifter_k[seg][1], lifter_k[seg + 1][1], fr)
			th := lerp_f32(lifter_k[seg][2], lifter_k[seg + 1][2], fr)
			bv := min(f32(0.0004), min(hw * 0.3, th * 0.3))
			yb := f32(0.05325)
			yt := yb + th
			sec := [8][2]f32{
				{-hw + bv, yb}, { hw - bv, yb}, { hw, yb + bv}, { hw, yt - bv},
				{ hw - bv, yt}, {-hw + bv, yt}, {-hw, yt - bv}, {-hw, yb + bv},
			}
			for ci in 0 ..< 8 {
				lrings[si][ci] = base + Vec3{lx, sec[ci][1], 0.058 + sec[ci][0]}
			}
			t_x := clamp((lx + 0.059) / 0.121, f32(0.0), f32(1.0))
			sx_p := math.sin(math.PI * t_x)
			for ui in 0 ..= 8 {
				u := -1.0 + 2.0 * f32(ui) / 8.0
				omu2 := 1.0 - u * u
				dep := 0.00024 * sx_p * sx_p * omu2 * omu2
				ltop[si][ui] = base + Vec3{lx, yt - dep, 0.058 + (hw - bv) * u}
			}
		}
		l_nrm := [8]Vec3{{0, -1, 0}, {0, -0.7, 0.7}, {0, 0, 1}, {0, 0.7, 0.7}, {0, 1, 0}, {0, 0.7, -0.7}, {0, 0, -1}, {0, -0.7, -0.7}}
		for ki in 0 ..< LTOT - 1 {
			for si in 0 ..< 8 {
				if si == 4 { continue } // Replaced by 8-strip dished top plateau!
				sn := (si + 1) % 8
				lc := (si % 2 == 1) ? lift_bv : lift_w
				emit_quad_oriented(m, lrings[ki][si], lrings[ki][sn], lrings[ki + 1][sn], lrings[ki + 1][si], l_nrm[si], lc)
			}
			for ui in 0 ..< 8 {
				tc := (ui == 3 || ui == 4) ? scale_rgb(lift_w, 0.91) : lift_w
				emit_quad_oriented(m, ltop[ki][ui], ltop[ki + 1][ui], ltop[ki + 1][ui + 1], ltop[ki][ui + 1], Y, tc)
			}
		}
		c_l0 := base + Vec3{lifter_k[0][0], 0.05325 + lifter_k[0][2] * 0.5, 0.058}
		c_l6 := base + Vec3{lifter_k[6][0], 0.05325 + lifter_k[6][2] * 0.5, 0.058}
		for si in 0 ..< 8 {
			sn := (si + 1) % 8
			emit_tri_oriented(m, c_l0, lrings[0][sn], lrings[0][si], {-1, 0, 0}, lift_w)
			emit_tri_oriented(m, c_l6, lrings[LTOT - 1][si], lrings[LTOT - 1][sn], { 1, 0, 0}, lift_w)
		}
	}
}

// Carved Mid-Qing customer stool (exact seat top y = 0.46, z = 1.45, beveled top & flared trestle legs!).
@(private="file")
add_stall_stool :: proc(m: ^Mesh_Data, sx: f32, wood, dark_w: Vec4) {
	// Beveled cedar seat plank (top y = 0.460 exactly!)
	add_beveled_box(m, {sx, 0.422, 1.45}, {0.56, 0.076, 0.36}, 0, 0.010, wood)
	// Underside apron rails
	add_beveled_box(m, {sx, 0.365, 1.45}, {0.44, 0.042, 0.25}, 0, 0.005, dark_w)
	// Flared mortised trestle legs + lower stretcher rail
	for s in ([2]f32{-1.0, 1.0}) {
		add_beveled_beam(m, {sx + s * 0.22, -0.20, 1.45}, {sx + s * 0.18, 0.39, 1.45}, {0, 0, 1}, 0.27, 0.068, 0.008, dark_w)
		// Subtle carved side bolster foot
		add_beveled_box(m, {sx + s * 0.215, 0.035, 1.45}, {0.078, 0.048, 0.31}, 0, 0.007, dark_w)
	}
	add_beveled_beam(m, {sx - 0.20, 0.15, 1.45}, {sx + 0.20, 0.15, 1.45}, {0, 1, 0}, 0.048, 0.040, 0.006, wood)
}


// =========================================================================
// 4. HERO ROAD-SIDE TEA STALLS (ALL 3 TIERS + SHARED 1ST-PERSON MASTERPIECE)
// =========================================================================
build_stall_mesh :: proc(tier: Stall_Tier) -> Mesh_Data {
	m: Mesh_Data
	stall_caps := [3]int{880000, 960000, 1020000}
	cap_v := stall_caps[clamp(int(tier), 0, 2)]
	reserve(&m.verts, cap_v)
	reserve(&m.indices, cap_v * 6)
	wood      := Vec4{0.34, 0.22, 0.14, MAT_WOOD}
	dark_w    := Vec4{0.19, 0.11, 0.07, MAT_WOOD}
	ao_in     := Vec4{0.12, 0.08, 0.05, MAT_WOOD}
	ao_out    := Vec4{0.31, 0.20, 0.125, MAT_WOOD}
	reed_mat  := Vec4{0.72, 0.60, 0.38, MAT_BAMBOO}
	reed_lt   := Vec4{0.81, 0.69, 0.45, MAT_BAMBOO}
	celadon   := Vec4{0.50, 0.72, 0.64, MAT_GLAZED}
	cobalt    := Vec4{0.14, 0.28, 0.56, MAT_GLAZED}
	iron      := Vec4{0.15, 0.16, 0.17, MAT_GLAZED}
	lantern   := Vec4{1.00, 0.62, 0.20, MAT_EMISSIVE}
	cinnabar  := Vec4{0.68, 0.16, 0.11, MAT_MATTE}
	indigo_cl := Vec4{0.19, 0.30, 0.40, MAT_MATTE}
	gold_trim := Vec4{0.88, 0.68, 0.30, MAT_MATTE}
	brass     := Vec4{0.80, 0.62, 0.26, MAT_GLAZED}
	bamboo    := Vec4{0.64, 0.48, 0.25, MAT_BAMBOO}

	cy: f32 = 0.90
	if tier == .Biandan_Mat {
		// Woven straw ground mat with 8x4 indexed subdivided 3D corrugated reed strips & rounded-corner indigo cloth piping!
		add_beveled_box(&m, {0, -0.061, 0.20}, {2.20, 0.228, 2.20}, 0, 0.012, scale_rgb(reed_mat, 0.85))
		{
			RM_U :: 8; RM_V :: 4
			rpos := make([]Vec3, (RM_U + 1) * (RM_V + 1), context.temp_allocator)
			rref := make([]Vec3, (RM_U + 1) * (RM_V + 1), context.temp_allocator)
			rcol := make([]Vec4, (RM_U + 1) * (RM_V + 1), context.temp_allocator)
			for j in 0 ..< 24 {
				z := -0.81 + 0.0842 * f32(j)
				for i in 0 ..< 16 {
					x := -1.01 + 0.12625 * f32(i)
					s_dir: f32 = (i % 2 == 0) ? 1.0 : -1.0
					col := ((i + j) % 2 == 0) ? reed_lt : reed_mat
					for iv in 0 ..= RM_V {
						vf := f32(iv) / f32(RM_V)
						for iu in 0 ..= RM_U {
							uf := f32(iu) / f32(RM_U)
							idx := iv * (RM_U + 1) + iu
							rpos[idx] = {x + 0.12625 * uf, 0.053 + 0.0052 * math.sin(math.PI * uf), z + 0.0842 * vf}
							rref[idx] = {0, 1, 0}
							rib_sh := (0.94 + 0.06 * math.cos(8.0 * math.PI * uf)) * (1.0 + 0.035 * s_dir * (2.0 * uf - 1.0))
							rcol[idx] = scale_rgb(col, rib_sh)
						}
					}
					z3_add_conformal_grid(&m, RM_U, RM_V, rpos, rref, rcol)
				}
			}
		}
		// Rounded-square stitched indigo cloth perimeter piping + inner cinnabar welt
		{
			ppts: [49]Vec3
			prad: [49]f32
			wpts: [49]Vec3
			wrad: [49]f32
			half_s: f32 = 1.055
			cr: f32 = 0.045
			in_c := [4][2]f32{{half_s - cr, half_s - cr}, {-(half_s - cr), half_s - cr}, {-(half_s - cr), -(half_s - cr)}, {half_s - cr, -(half_s - cr)}}
			idx := 0
			for ci in 0 ..< 4 {
				a0 := f32(ci) * (math.PI * 0.5)
				for sub in 0 ..< 12 {
					ang := a0 + (f32(sub) / 12.0) * (math.PI * 0.5)
					px := in_c[ci][0] + cr * math.cos(ang)
					pz := in_c[ci][1] + cr * math.sin(ang)
					ppts[idx] = {px, 0.059, 0.20 + pz}
					prad[idx] = 0.022
					wpts[idx] = {px * 0.962, 0.062, 0.20 + pz * 0.962}
					wrad[idx] = 0.0045
					idx += 1
				}
			}
			ppts[48] = ppts[0]; prad[48] = prad[0]
			wpts[48] = wpts[0]; wrad[48] = wrad[0]
			add_tube_path(&m, ppts[:], prad[:], 10, indigo_cl, false)
			add_tube_path(&m, wpts[:], wrad[:], 8, cinnabar, false)
		}

		// Solid paneled folding wooden trestle cabinet + beveled cedar X-braces + mortised corner knees & brass pins
		add_beveled_box(&m, {0, 0.34, 0}, {1.62, 0.96, 0.70}, 0, 0.012, wood)
		for s in ([2]f32{-1.0, 1.0}) {
			add_beveled_beam(&m, {s * 0.76, 0.06, -0.34}, {s * 0.76, 0.80,  0.34}, {1, 0, 0}, 0.055, 0.062, 0.007, dark_w)
			add_beveled_beam(&m, {s * 0.76, 0.06,  0.34}, {s * 0.76, 0.80, -0.34}, {1, 0, 0}, 0.055, 0.062, 0.007, dark_w)
			add_cylinder_between(&m, {s * 0.72, 0.43, 0}, {s * 0.81, 0.43, 0}, 0.022, 0.022, 14, brass)
			for sz in ([2]f32{-1.0, 1.0}) {
				kx := s * 0.755
				kz := sz * 0.335
				add_beveled_beam(&m, {kx, cy - 0.088, kz}, {kx, cy - 0.195, kz - sz * 0.036}, {1, 0, 0}, 0.054, 0.048, 0.005, dark_w)
				add_cylinder_between(&m, {kx, cy - 0.143, kz}, {kx + s * 0.032, cy - 0.143, kz}, 0.010, 0.0095, 16, brass)
			}
		}
		add_planked_counter_top(&m, 1.85, 0.86, cy, wood, dark_w)

		// Curved segmented bamboo carrying pole (Biandan) leaning behind stall (Z < -0.43) with 7 node rings!
		pole_pts: [9]Vec3
		pole_rad: [9]f32
		for i in 0 ..< 9 {
			t := f32(i) / 8.0
			pole_pts[i] = {-1.12 + 2.04 * t, -0.16 + 0.98 * t + 0.08 * 4.0 * t * (1.0 - t), -0.45 - 0.05 * t}
			pole_rad[i] = 0.035 - 0.005 * t
		}
		add_tube_path(&m, pole_pts[:], pole_rad[:], 12, bamboo, true)
		for i in 1 ..< 8 {
			t := f32(i) / 8.0
			d := vec3_norm(pole_pts[i + 1] - pole_pts[i - 1])
			add_cylinder_between(&m, pole_pts[i] - d * 0.009, pole_pts[i] + d * 0.009, (0.035 - 0.005 * t) + 0.004, (0.035 - 0.005 * t) + 0.004, 12, scale_rgb(bamboo, 0.76))
		}

		// Twin woven bamboo porter baskets: Pass-4 Zenith artisan herringbone basket on foreground-left (sx < 0)!
		for sx in ([2]f32{-1.22, 1.22}) {
			if sx > 0 {
				add_cylinder(&m, {sx, -0.18, -0.10}, 0.24, 0.30, 0.54, 24, bamboo)
				for hy in ([3]f32{0.08, 0.20, 0.33}) {
					r_h := lerp_f32(0.24, 0.30, (hy + 0.18) / 0.54) + 0.008
					add_torus_y(&m, {sx, hy, -0.10}, r_h, 0.011, 24, 6, scale_rgb(bamboo, 0.78))
				}
				for sp in 0 ..< 12 {
					sa := math.TAU * f32(sp) / 12.0
					add_cylinder_between(
						&m,
						{sx + math.cos(sa) * 0.244, -0.14, -0.10 + math.sin(sa) * 0.244},
						{sx + math.cos(sa) * 0.304,  0.34, -0.10 + math.sin(sa) * 0.304},
						0.006, 0.006, 6, scale_rgb(bamboo, 0.72),
					)
				}
			}
			// Retain BOTH folded tea parcels unchanged!
			add_beveled_box(&m, {sx, 0.38, -0.10}, {0.25, 0.14, 0.25}, sx * 0.3, 0.018, {0.34, 0.22, 0.14, MAT_MATTE})

			// Pass-4 Zenith Foreground Left Carrying Basket (visible bottom-left in 03 & 18):
			// 96-seg double-wall shell + interior courses, 96x24 alternating herringbone split-bamboo weave,
			// 96 transverse split-rattan rim lashings, open-center woven annular domed lid & 3-strand braided pull ring!
			if sx < 0 {
				C_b := Vec3{sx, 0, -0.10}
				Y := Vec3{0, 1, 0}
				rad_y :: proc(y: f32) -> f32 {
					return 0.24 + (y + 0.18) / 9.0
				}
				// 1. 96-sector double-wall shell + separate underside & interior floor fans
				{
					SN :: 96
					out_c := scale_rgb(bamboo, 0.43)
					in_c  := scale_rgb(bamboo, 0.29)
					s_out := [2][2]f32{{0.240, -0.180}, {0.298, 0.342}}
					add_lathe_clean(&m, C_b, s_out[:], SN, out_c, true, false)
					s_in  := [2][2]f32{{0.286, 0.342}, {0.228, -0.168}}
					// Top rim bridge + inward-facing interior shell + upward interior floor fan
					in_pos := make([]Vec3, 2 * SN, context.temp_allocator)
					in_ref := make([]Vec3, 2 * SN, context.temp_allocator)
					in_col := make([]Vec4, 2 * SN, context.temp_allocator)
					for ri in 0 ..< 2 {
						rr, yy := s_in[ri][0], s_in[ri][1]
						for i in 0 ..< SN {
							a := math.TAU * f32(i) / f32(SN)
							E := Vec3{math.cos(a), 0, math.sin(a)}
							idx := ri * SN + i
							in_pos[idx] = C_b + E * rr + Y * yy
							in_ref[idx] = norm_safe(-E + Y * (1.0 / 9.0))
							in_col[idx] = in_c
						}
					}
					z3_add_wrapped_grid(&m, SN, 1, in_pos, in_ref, in_col, true, false)
					fc_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{C_b + Y * -0.168, Y, in_c, {0.5, 0.5}})
					frim := u32(len(m.verts))
					for i in 0 ..< SN {
						append(&m.verts, Vertex3D{in_pos[SN + i], Y, in_c, {0.5, 0.5}})
					}
					for i in 0 ..< SN {
						inext := (i + 1) % SN
						z3_append_tri_idx(&m, fc_i, frim + u32(inext), frim + u32(i))
					}
				}
				// 2. Pass-5 Singularity: Dense 144-Warp x 36-Pick Reversing 2/2 Herringbone Bamboo Weave (3 Crowned Width Samples!)
				{
					H_bm := Vec4{0.782, 0.557, 0.286, MAT_BAMBOO}
					A_bm := Vec4{0.582, 0.329, 0.137, MAT_BAMBOO}
					pitch :: f32(0.0135)
					herr_w :: proc(i, j: int) -> f32 {
						return (((abs((i % 24) - 12) + j) % 4) < 2) ? f32(1.0) : f32(-1.0)
					}
					// 144 vertical crowned warp splints (3 x 71 indexed each)
					wpos := make([]Vec3, 71 * 3, context.temp_allocator)
					wref := make([]Vec3, 71 * 3, context.temp_allocator)
					wcol := make([]Vec4, 71 * 3, context.temp_allocator)
					for i in 0 ..< 144 {
						wc_b := (i % 2 == 0) ? H_bm : A_bm
						for k in 0 ..= 70 {
							u := f32(k) * 0.5
							j := k / 2
							yk := -0.147 + pitch * u
							h := lerp_f32(herr_w(i, j), herr_w(i, min(j + 1, 35)), u - f32(j))
							for bi in 0 ..< 3 {
								b := f32(bi - 1)
								a := math.TAU * (f32(i) + 0.438 * b) / 144.0
								E := Vec3{math.cos(a), 0, math.sin(a)}
								rr := rad_y(yk) + 0.0057 + 0.00215 * h + 0.00072 * (1.0 - b * b)
								idx := k * 3 + bi
								wpos[idx] = C_b + Y * yk + E * rr
								wref[idx] = norm_safe(E - Y * (1.0 / 9.0))
								wcol[idx] = scale_rgb(wc_b, (bi == 1) ? 1.045 : 0.885)
							}
						}
						z3_add_conformal_grid(&m, 2, 70, wpos, wref, wcol)
					}
					// 36 horizontal crowned pick hoops (288 wrapped x 3 edges each, opposite relief at crossings!)
					ppos := make([]Vec3, 3 * 288, context.temp_allocator)
					pref := make([]Vec3, 3 * 288, context.temp_allocator)
					pcol := make([]Vec4, 3 * 288, context.temp_allocator)
					for j in 0 ..< 36 {
						pc_b := (j % 2 == 0) ? A_bm : H_bm
						for bi in 0 ..< 3 {
							b := f32(bi - 1)
							yb := -0.147 + pitch * (f32(j) + 0.438 * b)
							r_b := rad_y(yb) + 0.0057 + 0.00072 * (1.0 - b * b)
							pc := scale_rgb(pc_b, (bi == 1) ? 1.025 : 0.875)
							for k in 0 ..< 288 {
								i_w := k / 2
								a := math.TAU * f32(k) / 288.0
								E := Vec3{math.cos(a), 0, math.sin(a)}
								h := lerp_f32(herr_w(i_w, j), herr_w((i_w + 1) % 144, j), 0.5 * f32(k % 2))
								idx := bi * 288 + k
								ppos[idx] = C_b + Y * yb + E * (r_b - 0.00215 * h)
								pref[idx] = norm_safe(E - Y * (1.0 / 9.0))
								pcol[idx] = pc
							}
						}
						z3_add_wrapped_grid(&m, 288, 2, ppos, pref, pcol, true, false)
					}
				}
				// 3. Bottom Binding Torus, Rim Core Torus, 96 Lashings & Twin Counter-Phase Rattan Collar Strands!
				add_torus_y(&m, C_b - Y * 0.148, 0.249, 0.0060, 96, 6, scale_rgb(bamboo, 0.69))
				add_torus_y(&m, C_b + Y * 0.350, 0.302, 0.0080, 144, 8, scale_rgb(bamboo, 0.61))
				{
					H_r := Vec4{0.782, 0.557, 0.286, MAT_BAMBOO}
					A_r := Vec4{0.582, 0.329, 0.137, MAT_BAMBOO}
					for s_c in 0 ..< 2 {
						cpts := make([]Vec3, 384, context.temp_allocator)
						crad := make([]f32, 384, context.temp_allocator)
						for k in 0 ..< 384 {
							a := math.TAU * f32(k) / 384.0
							p_c := 32.0 * a + math.PI * f32(s_c)
							E := Vec3{math.cos(a), 0, math.sin(a)}
							cpts[k] = C_b + E * (0.302 + 0.0112 * math.cos(p_c)) + Y * (0.350 + 0.0112 * math.sin(p_c))
							crad[k] = 0.00235
						}
						add_tube_apex(&m, cpts, crad, 6, (s_c == 0) ? H_r : A_r, false, false, true)
					}
				}
				{
					lpos: [2 * 12]Vec3
					lref: [2 * 12]Vec3
					lcol: [2 * 12]Vec4
					lash_dk := scale_rgb(bamboo, 0.77)
					lash_lt := scale_rgb(reed_lt, 0.96)
					for i in 0 ..< 96 {
						a := math.TAU * f32(i) / 96.0
						E0 := Vec3{math.cos(a), 0, math.sin(a)}
						lc := (i % 4 == 0) ? lash_dk : lash_lt
						for bi in 0 ..< 2 {
							b: f32 = (bi == 0) ? -1.0 : 1.0
							for k in 0 ..< 12 {
								p_l := math.TAU * f32(k) / 12.0
								cp, sp := math.cos(p_l), math.sin(p_l)
								ab := a + 0.023 * b + 0.006 * sp
								Eb := Vec3{math.cos(ab), 0, math.sin(ab)}
								idx := bi * 12 + k
								lpos[idx] = C_b + Y * (0.350 + 0.0094 * sp) + Eb * (0.302 + 0.0094 * cp)
								lref[idx] = norm_safe(E0 * cp + Y * sp)
								lcol[idx] = lc
							}
						}
						z3_add_wrapped_grid(&m, 12, 1, lpos[:], lref[:], lcol[:], true, false)
					}
				}
				// 4. Open-Center Annular Woven Domed Lid + 12 Concentric Ribbons + 72 Radial Interlaced Splints!
				{
					dpos := make([]Vec3, 13 * 96, context.temp_allocator)
					dref := make([]Vec3, 13 * 96, context.temp_allocator)
					dcol := make([]Vec4, 13 * 96, context.temp_allocator)
					bk_c := scale_rgb(bamboo, 0.52)
					for j in 0 ..= 12 {
						t := f32(j) / 12.0
						r_t := 0.184 + 0.108 * t
						h_t := 0.357 + 0.030 * (1.0 - t * t)
						for i in 0 ..< 96 {
							a := math.TAU * f32(i) / 96.0
							E := Vec3{math.cos(a), 0, math.sin(a)}
							idx := j * 96 + i
							dpos[idx] = C_b + E * r_t + Y * h_t
							dref[idx] = norm_safe(Y + E * (0.060 * t / 0.108))
							dcol[idx] = bk_c
						}
					}
					z3_add_wrapped_grid(&m, 96, 12, dpos, dref, dcol, true, false)

					rpos := make([]Vec3, 2 * 144, context.temp_allocator)
					rref := make([]Vec3, 2 * 144, context.temp_allocator)
					rcol := make([]Vec4, 2 * 144, context.temp_allocator)
					for j in 0 ..< 12 {
						rc := (j % 2 == 0) ? reed_mat : reed_lt
						for bi in 0 ..< 2 {
							b: f32 = (bi == 0) ? -1.0 : 1.0
							t := (f32(j) + 0.5 + 0.43 * b) / 12.0
							r_t := 0.184 + 0.108 * t
							h_t := 0.357 + 0.030 * (1.0 - t * t)
							for k in 0 ..< 144 {
								a := math.TAU * f32(k) / 144.0
								E := Vec3{math.cos(a), 0, math.sin(a)}
								idx := bi * 144 + k
								rpos[idx] = C_b + E * r_t + Y * (h_t + 0.0021 + 0.0012 * math.cos(36.0 * a + math.PI * f32(j)))
								rref[idx] = norm_safe(Y + E * (0.060 * t / 0.108))
								rcol[idx] = rc
							}
						}
						z3_add_wrapped_grid(&m, 144, 1, rpos, rref, rcol, true, false)
					}
					// 72 Radial interlaced crowned bamboo lid splints (3 x 12 conformal grids)
					H_sp := Vec4{0.782, 0.557, 0.286, MAT_BAMBOO}
					A_sp := Vec4{0.582, 0.329, 0.137, MAT_BAMBOO}
					sp_p := make([]Vec3, 12 * 3, context.temp_allocator)
					sp_r := make([]Vec3, 12 * 3, context.temp_allocator)
					sp_c := make([]Vec4, 12 * 3, context.temp_allocator)
					for i in 0 ..< 72 {
						sc_b := (i % 3 == 0) ? A_sp : H_sp
						for j in 0 ..< 12 {
							t := (f32(j) + 0.5) / 12.0
							r_t := 0.184 + 0.108 * t
							for bi in 0 ..< 3 {
								b := f32(bi - 1)
								a := math.TAU * (f32(i) + 0.39 * b) / 72.0
								E := Vec3{math.cos(a), 0, math.sin(a)}
								h_sp := 0.357 + 0.030 * (1.0 - t * t) + 0.0021 - 0.00145 * math.cos(36.0 * a + math.PI * f32(j))
								idx := j * 3 + bi
								sp_p[idx] = C_b + E * r_t + Y * (h_sp + 0.00032 * (1.0 - b * b))
								sp_r[idx] = norm_safe(Y + E * (0.060 * t / 0.108))
								sp_c[idx] = scale_rgb(sc_b, (bi == 1) ? 1.04 : 0.91)
							}
						}
						z3_add_conformal_grid(&m, 2, 11, sp_p, sp_r, sp_c)
					}
					add_torus_y(&m, C_b + Y * 0.387, 0.184, 0.0040, 96, 6, scale_rgb(bamboo, 0.74))
				}
				// 5. Eight Interior Inward-Facing Woven Courses (96 steps each)
				{
					ipos := make([]Vec3, 2 * 96, context.temp_allocator)
					iref := make([]Vec3, 2 * 96, context.temp_allocator)
					icol := make([]Vec4, 2 * 96, context.temp_allocator)
					ic_c := scale_rgb(reed_mat, 0.36)
					for j in 0 ..< 8 {
						for bi in 0 ..< 2 {
							b: f32 = (bi == 0) ? -1.0 : 1.0
							y_i := -0.105 + 0.058 * f32(j) + 0.006 * b
							r_b := rad_y(y_i) - 0.015
							for k in 0 ..< 96 {
								a := math.TAU * f32(k) / 96.0
								E := Vec3{math.cos(a), 0, math.sin(a)}
								idx := bi * 96 + k
								ipos[idx] = C_b + Y * y_i + E * (r_b + 0.0014 * math.cos(24.0 * a + math.PI * f32(j)))
								iref[idx] = norm_safe(-E + Y * (1.0 / 9.0))
								icol[idx] = ic_c
							}
						}
						z3_add_wrapped_grid(&m, 96, 1, ipos, iref, icol, true, false)
					}
				}
				// 6. Three-Strand Braided Rattan Lid Pull Ring (288x7, 18 coils) + Woven Indigo Parcel Cloth Overlay!
				{
					ring_cols := [3]Vec4{reed_lt, reed_mat, bamboo}
					for s_st in 0 ..< 3 {
						bpts: [288]Vec3
						brad: [288]f32
						for k in 0 ..< 288 {
							t := math.TAU * f32(k) / 288.0
							p_b := 18.0 * t + math.TAU * f32(s_st) / 3.0
							A := C_b + Vec3{0.058 * math.cos(t), 0.411 + 0.033 * math.sin(t), 0.220}
							B := norm_safe({0.033 * math.cos(t), 0.058 * math.sin(t), 0.0})
							bpts[k] = A + (B * math.cos(p_b) + Vec3{0, 0, 1} * math.sin(p_b)) * 0.0040
							brad[k] = 0.0026
						}
						add_tube_apex(&m, bpts[:], brad[:], 7, ring_cols[s_st], false, false, true)
					}
					// Woven 25x25 indigo tea-parcel cloth draped cleanly across top of exposed parcel!
					cl_col := Vec4{0.105, 0.174, 0.324, MAT_MATTE}
					cpos := make([]Vec3, 25 * 25, context.temp_allocator)
					cref := make([]Vec3, 25 * 25, context.temp_allocator)
					ccol := make([]Vec4, 25 * 25, context.temp_allocator)
					for j in 0 ..= 24 {
						v := f32(j) / 12.0 - 1.0
						for i in 0 ..= 24 {
							u := f32(i) / 12.0 - 1.0
							d_cl := (1.0 - u * u) * (1.0 - v * v)
							y_cl := 0.451 + 0.008 * d_cl + 0.0016 * d_cl * math.sin(15.0 * u + 4.0 * v)
							idx := j * 25 + i
							cpos[idx] = C_b + rot_y({0.105 * u, 0, 0.105 * v}, sx * 0.3) + Y * y_cl
							cref[idx] = Y
							is_selv := (i == 5 || i == 6 || j == 19)
							ccol[idx] = is_selv ? scale_rgb(cl_col, 1.22) : cl_col
						}
					}
					z3_add_conformal_grid(&m, 24, 24, cpos, cref, ccol)
				}
			}
		}

	} else if tier == .Handcart {
		cy = 1.02
		cedar    := Vec4{0.435, 0.252, 0.137, MAT_WOOD}
		endgrain := scale_rgb(cedar, 1.19)
		recess_c := scale_rgb(dark_w, 0.62)

		// Paneled beveled wooden handcart body + recessed side trim + carved cedar mortised rails & 20-seg tenon pegs!
		add_beveled_box(&m, {0, 0.68, 0}, {2.10, 0.55, 0.95}, 0, 0.014, wood)
		for sz in ([2]f32{-0.478, 0.478}) {
			add_beveled_box(&m, {0, 0.68, sz}, {1.88, 0.38, 0.014}, 0, 0.005, dark_w)
			for sx in ([2]f32{-0.96, 0.96}) {
				add_box(&m, {sx, 0.68, sz}, {0.08, 0.48, 0.020}, 0, brass)
			}
		}
		// Pass-5 Singularity: Carved cedar structural rails w/ 32-seg turned tenon pegs + forged iron L-straps & brass rivets!
		for q in ([2]f32{-1.0, 1.0}) {
			for ry in ([2]f32{0.470, 0.899}) {
				add_beveled_box(&m, {0, ry, q * 0.494}, {1.490, 0.062, 0.032}, 0, 0.005, cedar)
				for rx in ([5]f32{-0.650, -0.325, 0.0, 0.325, 0.650}) {
					add_beveled_box(&m, {rx, ry, q * 0.511}, {0.046, 0.038, 0.005}, 0, 0.002, recess_c)
					po := Vec3{rx, ry, q * 0.512}
					t_prof := [4][2]f32{{0.0, 0.012}, {0.010, 0.012}, {0.014, 0.010}, {0.016, 0.009}}
					TP :: 32
					ppos: [4 * TP]Vec3
					pref: [4 * TP]Vec3
					pcol: [4 * TP]Vec4
					for bi in 0 ..< 4 {
						for pi in 0 ..< TP {
							a := math.TAU * f32(pi) / f32(TP)
							rd := Vec3{math.cos(a), math.sin(a), 0}
							idx := bi * TP + pi
							ppos[idx] = po + Vec3{0, 0, q * t_prof[bi][0]} + rd * t_prof[bi][1]
							pref[idx] = rd
							pcol[idx] = (bi >= 2) ? endgrain : cedar
						}
					}
					z3_add_wrapped_grid(&m, TP, 3, ppos[:], pref[:], pcol[:], true, false)
					ec_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{po + Vec3{0, 0, q * 0.016}, {0, 0, q}, endgrain, {0.5, 0.5}})
					erim := u32(len(m.verts))
					for pi in 0 ..< TP { append(&m.verts, Vertex3D{ppos[3 * TP + pi], {0, 0, q}, endgrain, {0.5, 0.5}}) }
					for pi in 0 ..< TP {
						pn := (pi + 1) % TP
						z3_append_tri_idx(&m, ec_i, erim + u32(pi), erim + u32(pn))
					}
				}
			}
			// Forged iron corner L-straps & 3 domed brass rivets per upper handcart corner
			for s in ([2]f32{-1.0, 1.0}) {
				anch := Vec3{s * 0.894, 0.916, q * 0.516}
				add_beveled_box(&m, anch + {-s * 0.052, 0, 0}, {0.126, 0.021, 0.008}, 0, 0.002, iron)
				add_beveled_box(&m, anch + {0, -0.052, 0}, {0.021, 0.126, 0.008}, 0, 0.002, iron)
				for rv_o in ([3]Vec3{{0, 0, q * 0.005}, {-s * 0.094, 0, q * 0.005}, {0, -0.094, q * 0.005}}) {
					add_sphere_clean(&m, anch + rv_o, 0.006, 6, 12, brass)
				}
			}
		}

		for s in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				kx := s * 0.920
				kz := sz * 0.420
				add_beveled_beam(&m, {kx, cy - 0.088, kz}, {kx, cy - 0.195, kz - sz * 0.036}, {1, 0, 0}, 0.056, 0.050, 0.005, dark_w)
				add_cylinder_between(&m, {kx, cy - 0.143, kz}, {kx + s * 0.034, cy - 0.143, kz}, 0.010, 0.0095, 16, brass)
				knee_uv := [5][2]f32{{0.0, 0.0}, {0.162, 0.0}, {0.162, 0.038}, {0.038, 0.162}, {0.0, 0.162}}
				knee_in := [5][2]f32{{0.004, 0.004}, {0.158, 0.004}, {0.158, 0.03634}, {0.03634, 0.158}, {0.004, 0.158}}
				d_rings := [4]f32{0.482, 0.489, 0.506, 0.512}
				k_pts: [4][5]Vec3
				for ri in 0 ..< 4 {
					poly := (ri == 0 || ri == 3) ? knee_in : knee_uv
					for pi in 0 ..< 5 {
						k_pts[ri][pi] = {s * (0.914 - poly[pi][0]), 0.936 - poly[pi][1], sz * d_rings[ri]}
					}
				}
				k_ctr := Vec3{s * (0.914 - 0.060), 0.936 - 0.060, sz * 0.497}
				bev_c := scale_rgb(wood, 1.08)
				for ri in 0 ..< 3 {
					rc := (ri == 1) ? dark_w : bev_c
					for pi in 0 ..< 5 {
						pn := (pi + 1) % 5
						mid := (k_pts[ri][pi] + k_pts[ri][pn] + k_pts[ri + 1][pi] + k_pts[ri + 1][pn]) * 0.25 - k_ctr
						emit_quad_oriented(&m, k_pts[ri][pi], k_pts[ri][pn], k_pts[ri + 1][pn], k_pts[ri + 1][pi], mid, rc)
					}
				}
				emit_tri_oriented(&m, k_pts[3][0], k_pts[3][1], k_pts[3][2], {0, 0, sz}, dark_w)
				emit_tri_oriented(&m, k_pts[3][0], k_pts[3][2], k_pts[3][3], {0, 0, sz}, dark_w)
				emit_tri_oriented(&m, k_pts[3][0], k_pts[3][3], k_pts[3][4], {0, 0, sz}, dark_w)
				cheek_c := scale_rgb(dark_w, 0.64)
				peg_end := scale_rgb(wood, 1.18)
				for mp in ([2][2]f32{{0.028, 0.113}, {0.113, 0.028}}) {
					add_beveled_box(&m, {s * (0.914 - mp[0]), 0.936 - mp[1], sz * 0.513}, {0.029, 0.029, 0.006}, 0, 0.002, cheek_c)
					po := Vec3{s * (0.914 - mp[0]), 0.936 - mp[1], sz * 0.514}
					p_prof := [3][2]f32{{0.0, 0.010}, {0.008, 0.010}, {0.011, 0.008}}
					for pi in 0 ..< 16 {
						pn := (pi + 1) % 16
						a0 := math.TAU * f32(pi) / 16.0
						a1 := math.TAU * f32(pn) / 16.0
						am := math.TAU * (f32(pi) + 0.5) / 16.0
						r0 := Vec3{math.cos(a0), math.sin(a0), 0}
						r1 := Vec3{math.cos(a1), math.sin(a1), 0}
						rm := Vec3{math.cos(am), math.sin(am), 0}
						for bi in 0 ..< 2 {
							emit_quad_oriented(&m, po + Vec3{0, 0, sz * p_prof[bi][0]} + r0 * p_prof[bi][1], po + Vec3{0, 0, sz * p_prof[bi][0]} + r1 * p_prof[bi][1], po + Vec3{0, 0, sz * p_prof[bi + 1][0]} + r1 * p_prof[bi + 1][1], po + Vec3{0, 0, sz * p_prof[bi + 1][0]} + r0 * p_prof[bi + 1][1], rm, wood)
						}
						emit_tri_oriented(&m, po + Vec3{0, 0, sz * 0.011}, po + Vec3{0, 0, sz * 0.011} + r0 * 0.008, po + Vec3{0, 0, sz * 0.011} + r1 * 0.008, {0, 0, sz}, peg_end)
					}
				}
			}
		}
		add_planked_counter_top(&m, 2.25, 1.05, cy, wood, dark_w)
		add_beveled_box(&m, {-0.85, 0.25, 0.35}, {0.12, 0.86, 0.12}, 0, 0.012, dark_w)
		add_beveled_box(&m, { 0.85, 0.25, 0.35}, {0.12, 0.86, 0.12}, 0, 0.012, dark_w)
		add_beveled_beam(&m, {-0.85, 0.20, 0.35}, {0.85, 0.20, 0.35}, {0, 1, 0}, 0.075, 0.065, 0.008, dark_w)

		// Iron axle + 192-Segment Indexed Beveled Handcart Wheels w/ 20 Tapered Spokes & Brass Grease Caps!
		add_cylinder_between(&m, {-1.29, 0.42, -0.30}, {1.29, 0.42, -0.30}, 0.055, 0.055, 24, iron)
		for wx in ([2]f32{-1.16, 1.16}) {
			wc := Vec3{wx, 0.42, -0.30}
			ws: f32 = (wx > 0) ? 1.0 : -1.0
			W_SEGS :: 192
			felloe := [8][2]f32{
				{-0.060, 0.351}, {-0.054, 0.345}, {0.054, 0.345}, {0.060, 0.351},
				{ 0.060, 0.397}, { 0.054, 0.403}, {-0.054, 0.403}, {-0.060, 0.397},
			}
			f_nrm := [8][2]f32{
				{-0.707, -0.707}, {0, -1}, {0.707, -0.707}, {1, 0},
				{ 0.707,  0.707}, {0,  1}, {-0.707, 0.707}, {-1, 0},
			}
			for f in 0 ..< 8 {
				if f == 5 { continue }
				fn := (f + 1) % 8
				fc := (f % 2 == 0) ? scale_rgb(wood, 1.07) : wood
				fstart := u32(len(m.verts))
				for i in 0 ..< W_SEGS {
					a := math.TAU * f32(i) / f32(W_SEGS)
					sa, ca := math.sin(a), math.cos(a)
					n := norm_safe({f_nrm[f][0], sa * f_nrm[f][1], ca * f_nrm[f][1]})
					append(&m.verts, Vertex3D{wc + {felloe[f][0], sa * felloe[f][1], ca * felloe[f][1]}, n, fc, {f32(i) / f32(W_SEGS), 0}})
					append(&m.verts, Vertex3D{wc + {felloe[fn][0], sa * felloe[fn][1], ca * felloe[fn][1]}, n, fc, {f32(i) / f32(W_SEGS), 1}})
				}
				for i in 0 ..< W_SEGS {
					inext := (i + 1) % W_SEGS
					r0 := fstart + u32(i * 2); r1 := fstart + u32(inext * 2)
					z3_append_tri_idx(&m, r0, r1, r1 + 1)
					z3_append_tri_idx(&m, r0, r1 + 1, r0 + 1)
				}
			}
			tire := [6][2]f32{{-0.060, 0.403}, {-0.060, 0.415}, {-0.055, 0.420}, {0.055, 0.420}, {0.060, 0.415}, {0.060, 0.403}}
			t_nrm := [5][2]f32{{-1, 0}, {-0.707, 0.707}, {0, 1}, {0.707, 0.707}, {1, 0}}
			for f in 0 ..< 5 {
				fc := (f == 1 || f == 3) ? scale_rgb(iron, 1.15) : iron
				tstart := u32(len(m.verts))
				for i in 0 ..< W_SEGS {
					a := math.TAU * f32(i) / f32(W_SEGS)
					sa, ca := math.sin(a), math.cos(a)
					n := norm_safe({t_nrm[f][0], sa * t_nrm[f][1], ca * t_nrm[f][1]})
					append(&m.verts, Vertex3D{wc + {tire[f][0], sa * tire[f][1], ca * tire[f][1]}, n, fc, {f32(i) / f32(W_SEGS), 0}})
					append(&m.verts, Vertex3D{wc + {tire[f + 1][0], sa * tire[f + 1][1], ca * tire[f + 1][1]}, n, fc, {f32(i) / f32(W_SEGS), 1}})
				}
				for i in 0 ..< W_SEGS {
					inext := (i + 1) % W_SEGS
					r0 := tstart + u32(i * 2); r1 := tstart + u32(inext * 2)
					z3_append_tri_idx(&m, r0, r1, r1 + 1)
					z3_append_tri_idx(&m, r0, r1 + 1, r0 + 1)
				}
			}
			// 20 Indexed Elliptical Tapered Spokes (16 stations x 20 perimeter samples, buried ends uncapped!)
			sp_prof := [6][3]f32{
				{0.080, 0.019, 0.016}, {0.096, 0.020, 0.017}, {0.117, 0.015, 0.013},
				{0.285, 0.012, 0.009}, {0.326, 0.015, 0.012}, {0.349, 0.017, 0.014},
			}
			SP_ST :: 16
			SP_SG :: 20
			sp_pos := make([]Vec3, SP_ST * SP_SG, context.temp_allocator)
			sp_ref := make([]Vec3, SP_ST * SP_SG, context.temp_allocator)
			sp_col := make([]Vec4, SP_ST * SP_SG, context.temp_allocator)
			for si in 0 ..< 20 {
				sa := math.TAU * f32(si) / 20.0
				D := Vec3{0, math.sin(sa), math.cos(sa)}
				T := Vec3{0, math.cos(sa), -math.sin(sa)}
				for ki in 0 ..< SP_ST {
					seg := min(ki / 3, 4)
					fr := f32(ki - seg * 3) / 3.0
					hh := lerp_f32(sp_prof[seg][0], sp_prof[seg + 1][0], fr)
					rx := lerp_f32(sp_prof[seg][1], sp_prof[seg + 1][1], fr)
					rt := lerp_f32(sp_prof[seg][2], sp_prof[seg + 1][2], fr)
					sc := (seg == 1 || seg == 3) ? cedar : dark_w
					for j in 0 ..< SP_SG {
						a := math.TAU * f32(j) / f32(SP_SG)
						ca, sb := math.cos(a), math.sin(a)
						idx := ki * SP_SG + j
						sp_pos[idx] = wc + D * hh + Vec3{1, 0, 0} * (rx * ca) + T * (rt * sb)
						sp_ref[idx] = norm_safe(Vec3{1, 0, 0} * (ca / rx) + T * (sb / rt))
						sp_col[idx] = sc
					}
				}
				z3_add_wrapped_grid(&m, SP_SG, SP_ST - 1, sp_pos, sp_ref, sp_col, true, false)
			}
			// Turned hub with iron shrink bands, vertical forged linchpin & forged iron linchpin eye!
			add_cylinder_between(&m, wc - Vec3{0.084, 0, 0}, wc + Vec3{0.084, 0, 0}, 0.083, 0.083, 36, dark_w)
			for hs in ([2]f32{-1.0, 1.0}) {
				add_cylinder_between(&m, wc + Vec3{hs * 0.057, 0, 0}, wc + Vec3{hs * 0.078, 0, 0}, 0.088, 0.088, 36, iron)
			}
			add_cylinder_between(&m, {ws * 1.263, 0.350, -0.30}, {ws * 1.263, 0.490, -0.30}, 0.008, 0.008, 24, iron)
			add_torus_yz(&m, {ws * 1.263, 0.499, -0.30}, 0.012, 0.0035, 48, 12, iron, scale_rgb(iron, 1.18))

			// 32 Forged Iron Tire Studs + Turned 64-Seg Brass Axle Grease Cap!
			A_w := Vec3{ws, 0, 0}
			stud_hi := scale_rgb(iron, 1.24)
			st_prof := [4][2]f32{{0.0, 0.0044}, {0.002, 0.0044}, {0.004, 0.0035}, {0.0052, 0.0018}}
			for j in 0 ..< 32 {
				a := math.TAU * (f32(j) + 0.5) / 32.0
				D := Vec3{0, math.sin(a), math.cos(a)}
				C_st := wc + A_w * 0.059 + D * 0.409
				for si in 0 ..< 12 {
					sn := (si + 1) % 12
					t0 := math.TAU * f32(si) / 12.0
					t1 := math.TAU * f32(sn) / 12.0
					tm := math.TAU * (f32(si) + 0.5) / 12.0
					r0 := Vec3{0, math.cos(t0), math.sin(t0)}
					r1 := Vec3{0, math.cos(t1), math.sin(t1)}
					rm := Vec3{0, math.cos(tm), math.sin(tm)}
					for bi in 0 ..< 3 {
						dh := st_prof[bi + 1][0] - st_prof[bi][0]
						dr := st_prof[bi + 1][1] - st_prof[bi][1]
						ref := norm_safe(rm * dh - A_w * dr, rm)
						emit_quad_oriented(&m, C_st + A_w * st_prof[bi][0] + r0 * st_prof[bi][1], C_st + A_w * st_prof[bi][0] + r1 * st_prof[bi][1], C_st + A_w * st_prof[bi + 1][0] + r1 * st_prof[bi + 1][1], C_st + A_w * st_prof[bi + 1][0] + r0 * st_prof[bi + 1][1], ref, (bi == 2) ? stud_hi : iron)
					}
					emit_tri_oriented(&m, C_st + A_w * 0.0052, C_st + A_w * 0.0052 + r0 * 0.0018, C_st + A_w * 0.0052 + r1 * 0.0018, A_w, stud_hi)
				}
			}
			C_gc := wc + A_w * 0.112
			gc_prof := [7][2]f32{{0.0, 0.054}, {0.0, 0.064}, {0.003, 0.067}, {0.011, 0.067}, {0.015, 0.063}, {0.017, 0.057}, {0.017, 0.054}}
			brass_gc_hi := scale_rgb(brass, 1.22)
			for bi in 0 ..< 7 {
				bn := (bi + 1) % 7
				h0, rr0 := gc_prof[bi][0], gc_prof[bi][1]
				h1, rr1 := gc_prof[bn][0], gc_prof[bn][1]
				dh, dr := h1 - h0, rr1 - rr0
				gc_col := (bi == 5) ? brass_gc_hi : ((bi >= 2 && bi <= 4) ? brass : iron)
				for si in 0 ..< 64 {
					sn := (si + 1) % 64
					t0 := math.TAU * f32(si) / 64.0
					t1 := math.TAU * f32(sn) / 64.0
					tm := math.TAU * (f32(si) + 0.5) / 64.0
					r0 := Vec3{0, math.cos(t0), math.sin(t0)}
					r1 := Vec3{0, math.cos(t1), math.sin(t1)}
					rm := Vec3{0, math.cos(tm), math.sin(tm)}
					ref := norm_safe(rm * dh - A_w * dr, rm)
					emit_quad_oriented(&m, C_gc + A_w * h0 + r0 * rr0, C_gc + A_w * h0 + r1 * rr0, C_gc + A_w * h1 + r1 * rr1, C_gc + A_w * h1 + r0 * rr1, ref, gc_col)
				}
			}
		}

		// Pass-5 Singularity: HERO Carved Rosewood Foreground Corner Pillars w/ Base Collars, Pierced Queti Brackets
		// + Embroidered Rolled Indigo Canvas Awning (128x64 + 10 Wave Cords, Leather Ties & Finials)!
		{
			for s in ([2]f32{-1.0, 1.0}) {
				// Carved mortise-and-tenon fluted rosewood pillar replacing bare round awning pole!
				s3_add_carved_pillar(&m, s * 0.995, 0.385, 1.008, 2.355, 0.034, 2.248, true)
				// Turned brass finial cap crowning the carved pillar top!
				fin_p := [4][2]f32{{0.034, 2.355}, {0.036, 2.365}, {0.026, 2.380}, {0.008, 2.395}}
				add_lathe_clean(&m, {s * 0.995, 0.0, 0.385}, fin_p[:], 32, brass, false, true)
			}
			add_cylinder_between(&m, {-1.048, 2.310, 0.385}, {1.048, 2.310, 0.385}, 0.021, 0.021, 24, dark_w, true)

			// 128x64 Rolled Indigo Canvas Grid + 10 Embroidered Gold/Indigo Wave Cords + Leather Toroids!
			CU :: 128; CA :: 64
			cpos := make([]Vec3, (CU + 1) * CA, context.temp_allocator)
			cref := make([]Vec3, (CU + 1) * CA, context.temp_allocator)
			ccol := make([]Vec4, (CU + 1) * CA, context.temp_allocator)
			for i in 0 ..= CU {
				u := f32(i) / f32(CU)
				x := 1.900 * u - 0.950
				for j in 0 ..< CA {
					a := math.TAU * f32(j) / f32(CA)
					R := 0.067 + 0.002 * math.cos(6.0 * a + 2.0 * u) + 0.0015 * math.cos(12.0 * math.PI * u)
					ca, sa := math.cos(a), math.sin(a)
					idx := i * CA + j
					cpos[idx] = {x, 2.310 + R * ca, 0.385 + R * sa}
					cref[idx] = {0, ca, sa}
					ccol[idx] = scale_rgb(indigo_cl, 0.94 + 0.08 * math.cos(6.0 * a + 2.0 * u))
				}
			}
			z3_add_wrapped_grid(&m, CA, CU, cpos, cref, ccol, true, false)

			// 10 Embroidered decorative wave cords running along the rolled indigo canopy!
			{
				cord_gold := Vec4{0.835, 0.718, 0.426, indigo_cl.w}
				cord_ind  := scale_rgb(indigo_cl, 1.65)
				EM_N :: 128
				epts: [EM_N + 1]Vec3
				erad: [EM_N + 1]f32
				for k in 0 ..< 10 {
					for i in 0 ..= EM_N {
						t := f32(i) / f32(EM_N)
						u := 0.048 + 0.904 * t
						a := math.TAU * f32(k) / 10.0 + 0.087 * math.sin(math.TAU * 28.0 * t + f32(k) * math.PI)
						R := 0.067 + 0.002 * math.cos(6.0 * a + 2.0 * u) + 0.0015 * math.cos(12.0 * math.PI * u) + 0.00085
						epts[i] = {1.900 * u - 0.950, 2.310 + R * math.cos(a), 0.385 + R * math.sin(a)}
						erad[i] = 0.00115
					}
					add_tube_apex(&m, epts[:], erad[:], 6, (k % 2 == 0) ? cord_gold : cord_ind, true, true, false)
				}
			}

			spiral_c := scale_rgb(indigo_cl, 1.35)
			leather_c := Vec4{0.286, 0.128, 0.064, dark_w.w}
			for s in ([2]f32{-1.0, 1.0}) {
				end_row := (s < 0) ? 0 : CU
				x_e: f32 = s * 0.950
				for j in 0 ..< CA {
					jn := (j + 1) % CA
					a0 := math.TAU * f32(j) / f32(CA)
					a1 := math.TAU * f32(jn) / f32(CA)
					in0 := Vec3{x_e, 2.310 + 0.020 * math.cos(a0), 0.385 + 0.020 * math.sin(a0)}
					in1 := Vec3{x_e, 2.310 + 0.020 * math.cos(a1), 0.385 + 0.020 * math.sin(a1)}
					emit_quad_oriented(&m, cpos[end_row * CA + j], cpos[end_row * CA + jn], in1, in0, {s, 0, 0}, scale_rgb(indigo_cl, 0.82))
				}
				spts: [161]Vec3
				srad: [161]f32
				for i in 0 ..= 160 {
					t := f32(i) / 160.0
					a := math.TAU * 2.5 * t
					r := 0.024 + 0.037 * t
					spts[i] = {s * 0.951, 2.310 + r * math.cos(a), 0.385 + r * math.sin(a)}
					srad[i] = 0.0023
				}
				add_tube_apex(&m, spts[:], srad[:], 10, spiral_c, true, true, false)
				add_torus_yz(&m, {s * 0.876, 2.310, 0.385}, 0.069, 0.004, 64, 12, leather_c, scale_rgb(leather_c, 1.25))
				add_torus_yz(&m, {s * 0.907, 2.310, 0.385}, 0.069, 0.004, 64, 12, leather_c, scale_rgb(leather_c, 1.25))
				knot_p := Vec3{s * 0.907, 2.249, 0.419}
				add_sphere_clean(&m, knot_p, 0.009, 6, 12, leather_c)
				tail_pts: [13]Vec3
				tail_rad: [13]f32
				for i in 0 ..= 12 {
					t := f32(i) / 12.0
					tail_pts[i] = quad_bezier(knot_p, {s * 0.963, 2.220, 0.430}, {s * 0.995, 2.227, 0.405}, t)
					tail_rad[i] = 0.0035
				}
				add_tube_apex(&m, tail_pts[:], tail_rad[:], 8, leather_c, true, true, false)
			}
		}

		// Pass-5 Singularity: Open-Top Woven Rattan Side Panniers Overflowing with Sculpted Fresh Tea Leaves!
		for s in ([2]f32{-1.0, 1.0}) {
			C_p := Vec3{s * 1.148, 0.677, 0.304}
			add_beveled_box(&m, C_p, {0.180, 0.264, 0.284}, 0, 0.012, dark_w)
			add_beveled_box(&m, C_p + Vec3{s * 0.097, 0.119, 0}, {0.012, 0.047, 0.032}, 0, 0.002, brass)
			// Rounded bamboo open-top rim collar around pannier mouth (y = +0.135)
			{
				rim_pts: [48]Vec3
				rim_rad: [48]f32
				for k in 0 ..< 48 {
					a := math.TAU * f32(k) / 48.0
					ca, sa := math.cos(a), math.sin(a)
					// Rounded rectangle approximation via superellipse
					sx_r: f32 = (ca >= 0) ? 1.0 : -1.0
					sz_r: f32 = (sa >= 0) ? 1.0 : -1.0
					rim_pts[k] = C_p + Vec3{sx_r * 0.092 * math.sqrt(abs(ca)), 0.135, sz_r * 0.144 * math.sqrt(abs(sa))}
					rim_rad[k] = 0.006
				}
				add_tube_apex(&m, rim_pts[:], rim_rad[:], 8, bamboo, false, false, true)
			}
			// 21 vertical warps & 21 horizontal wefts (33x6 reeds each!)
			bm_dk := scale_rgb(bamboo, 0.88)
			for j in 0 ..< 21 {
				zp := -0.128 + 0.0128 * f32(j)
				wpts: [33]Vec3; wrad: [33]f32
				for k in 0 ..= 32 {
					t := f32(k) / 32.0
					wpts[k] = C_p + Vec3{s * (0.094 + 0.00225 * math.cos(20.0 * math.PI * t + math.PI * f32(j))), -0.120 + 0.240 * t, zp}
					wrad[k] = 0.00195
				}
				add_tube_apex(&m, wpts[:], wrad[:], 6, (j % 2 == 0) ? reed_lt : bm_dk, true, true, false)
			}
			for j in 0 ..< 21 {
				yp := -0.120 + 0.0120 * f32(j)
				wpts: [33]Vec3; wrad: [33]f32
				for k in 0 ..= 32 {
					t := f32(k) / 32.0
					wpts[k] = C_p + Vec3{s * (0.094 - 0.00225 * math.cos(20.0 * math.PI * t + math.PI * f32(j))), yp, -0.128 + 0.256 * t}
					wrad[k] = 0.00195
				}
				add_tube_apex(&m, wpts[:], wrad[:], 6, (j % 2 == 0) ? bm_dk : reed_lt, true, true, false)
			}
			// 32 Double-Sided Sculpted Fresh Emerald Tea Leaves Overflowing Each Pannier Mouth!
			{
				tea_lf := Vec4{0.194, 0.356, 0.142, MAT_MATTE}
				Y_lf := Vec3{0, 1, 0}
				LN_L :: 10; LW_L :: 4
				st_l := LW_L + 1
				tpos := make([]Vec3, (LN_L + 1) * st_l, context.temp_allocator)
				tref := make([]Vec3, (LN_L + 1) * st_l, context.temp_allocator)
				tcol := make([]Vec4, (LN_L + 1) * st_l, context.temp_allocator)
				bpos := make([]Vec3, (LN_L + 1) * st_l, context.temp_allocator)
				bref := make([]Vec3, (LN_L + 1) * st_l, context.temp_allocator)
				bcol := make([]Vec4, (LN_L + 1) * st_l, context.temp_allocator)
				for j in 0 ..< 32 {
					a := 2.39996323 * f32(j)
					rho := math.sqrt((f32(j) + 0.5) / 32.0)
					O_lf := C_p + Vec3{s * 0.058 * rho * math.cos(a), 0.133, 0.100 * rho * math.sin(a)}
					D_lf := Vec3{s * math.cos(a), 0, math.sin(a)}
					B_lf := Vec3{-s * math.sin(a), 0, math.cos(a)}
					for i in 0 ..= LN_L {
						t := f32(i) / f32(LN_L)
						s_t := math.sin(math.PI * t)
						lc_t := scale_rgb(tea_lf, 0.82 + 0.30 * t)
						lc_b := scale_rgb(lc_t, 0.72)
						for k in 0 ..= LW_L {
							v := f32(k) / 2.0 - 1.0
							P_lf := O_lf + D_lf * (0.038 * t) + Y_lf * ((0.067 + 0.024 * math.cos(3.0 * a)) * t - 0.038 * t * t) + B_lf * (0.013 * v * s_t) + Y_lf * (0.003 * v * v * s_t)
							idx := i * st_l + k
							tpos[idx] = P_lf + Y_lf * 0.00025
							tref[idx] = Y_lf
							tcol[idx] = lc_t
							bpos[idx] = P_lf - Y_lf * 0.00025
							bref[idx] = -Y_lf
							bcol[idx] = lc_b
						}
					}
					z3_add_conformal_grid(&m, LW_L, LN_L, tpos, tref, tcol)
					z3_add_conformal_grid(&m, LW_L, LN_L, bpos, bref, bcol)
				}
			}
			// Twin leather hanging slings
			for q in ([2]f32{-1.0, 1.0}) {
				zs := 0.304 + q * 0.103
				sl_pts := [5]Vec3{{s * 1.034, 0.889, zs}, {s * 1.159, 0.844, zs}, {s * 1.250, 0.810, zs}, {s * 1.250, 0.535, zs}, {s * 1.054, 0.535, zs}}
				sl_rad := [5]f32{0.006, 0.006, 0.006, 0.006, 0.006}
				add_tube_apex(&m, sl_pts[:], sl_rad[:], 10, dark_w, true, true, false)
			}
		}

		// Smooth 32-interval cubic Bezier pulling shafts with iron collar bands, bamboo grips & 48-seg Starboard Cart-Bell!
		for sx in ([2]f32{-0.72, 0.72}) {
			S_N :: 32
			sh_pts: [S_N + 1]Vec3
			sh_rad: [S_N + 1]f32
			for i in 0 ..= S_N {
				t := f32(i) / f32(S_N)
				sh_pts[i] = cubic_bezier({sx, 0.68, -0.45}, {sx * 1.03, 0.73, -0.74}, {sx * 1.05, 0.82, -1.02}, {sx * 1.06, 0.88, -1.26}, t)
				sh_rad[i] = 0.042 - 0.009 * t
			}
			add_tube_path(&m, sh_pts[:22], sh_rad[:22], 14, dark_w, true)
			add_tube_path(&m, sh_pts[21:], sh_rad[21:], 14, bamboo, true)
			for fi in ([3]int{3, 20, 31}) {
				add_cylinder_between(&m, sh_pts[fi - 1], sh_pts[fi], sh_rad[fi] + 0.0025, sh_rad[fi] + 0.0025, 14, iron, true)
			}
			if sx > 0 {
				B_b := sh_pts[14]
				H_b := Vec3{0, -1, 0}
				add_cylinder_between(&m, B_b + H_b * 0.030, B_b + H_b * 0.087, 0.005, 0.005, 12, iron, true)
				C_b := B_b + H_b * 0.076
				bell_prof := [16][2]f32{
					{0.000, 0.004}, {0.000, 0.012}, {0.004, 0.019}, {0.012, 0.024},
					{0.025, 0.026}, {0.039, 0.032}, {0.047, 0.040}, {0.050, 0.042},
					{0.054, 0.041}, {0.054, 0.037}, {0.048, 0.036}, {0.038, 0.028},
					{0.024, 0.022}, {0.012, 0.020}, {0.005, 0.011}, {0.005, 0.004},
				}
				lip_c := scale_rgb(brass, 1.18)
				cav_c := scale_rgb(brass, 0.58)
				BS_B :: 96
				for bi in 0 ..< 16 {
					bn := (bi + 1) % 16
					h0, rr0 := bell_prof[bi][0], bell_prof[bi][1]
					h1, rr1 := bell_prof[bn][0], bell_prof[bn][1]
					dh, dr := h1 - h0, rr1 - rr0
					bcol := (bi == 7 || bi == 8) ? lip_c : ((bi >= 9) ? cav_c : brass)
					bstart := u32(len(m.verts))
					for si in 0 ..< BS_B {
						t0 := math.TAU * f32(si) / f32(BS_B)
						rm := Vec3{math.cos(t0), 0, math.sin(t0)}
						n := norm_safe(rm * dh - H_b * dr, rm)
						append(&m.verts, Vertex3D{C_b + H_b * h0 + rm * rr0, n, bcol, {f32(si) / f32(BS_B), 0}})
						append(&m.verts, Vertex3D{C_b + H_b * h1 + rm * rr1, n, bcol, {f32(si) / f32(BS_B), 1}})
					}
					for si in 0 ..< BS_B {
						sn := (si + 1) % BS_B
						r0 := bstart + u32(si * 2); r1 := bstart + u32(sn * 2)
						z3_append_tri_idx(&m, r0, r1, r1 + 1)
						z3_append_tri_idx(&m, r0, r1 + 1, r0 + 1)
					}
				}
				add_torus_y(&m, C_b + H_b * 0.039, 0.0322, 0.0016, 64, 12, lip_c)
				add_cylinder_between(&m, C_b + H_b * 0.003, C_b + H_b * 0.055, 0.003, 0.003, 12, iron, true)
				add_sphere_clean(&m, C_b + H_b * 0.058, 0.008, 12, 24, brass)
			}
		}
		// Ornate lantern post with scrolled S-curve bracket strut & hanging silk lantern
		add_cylinder(&m, {-0.95, 0.98, -0.35}, 0.050, 0.040, 1.62, 16, dark_w)
		add_sphere_clean(&m, {-0.95, 2.61, -0.35}, 0.048, 8, 14, brass)
		add_cylinder_between(&m, {-0.95, 2.52, -0.35}, {-0.62, 2.52, -0.35}, 0.035, 0.028, 12, dark_w)
		{
			sc_pts: [17]Vec3
			sc_rad: [17]f32
			for i in 0 ..= 16 {
				t := f32(i) / 16.0
				sc_pts[i] = cubic_bezier({-0.95, 2.22, -0.35}, {-0.81, 2.24, -0.35}, {-0.86, 2.48, -0.35}, {-0.72, 2.50, -0.35}, t)
				sc_rad[i] = 0.024 - 0.004 * t
			}
			add_tube_path(&m, sc_pts[:], sc_rad[:], 10, dark_w, true)
		}
		add_hanging_lantern_clean(&m, {-0.62, 2.52, -0.35}, 0.18, 0.20, 0, dark_w, brass, lantern, cinnabar)

	} else {
		cy = 1.12
		// Mobile Teahouse carriage cabinet + deep lacquer-red Qing teahouse signboard w/ carved gilt CHA calligraphy!
		add_beveled_box(&m, {0, 0.72, -0.1}, {2.80, 0.65, 1.35}, 0, 0.016, dark_w)
		add_beveled_box(&m, {0, 0.75, 0.59}, {1.16, 0.36, 0.052}, 0, 0.008, wood)
		add_box(&m, {0, 0.75, 0.618}, {1.06, 0.27, 0.012}, 0, Vec4{0.19, 0.035, 0.022, dark_w.w})
		for s in ([2]f32{-1.0, 1.0}) {
			add_box(&m, {0, 0.75 + s * 0.135, 0.626}, {1.06, 0.010, 0.006}, 0, brass)
			add_box(&m, {s * 0.53, 0.75, 0.626}, {0.010, 0.27, 0.006}, 0, brass)
		}
		for ang in ([3]f32{-0.78, 0.0, 0.78}) {
			add_box_rot(&m, {math.sin(ang) * 0.036, 0.75 + math.cos(ang) * 0.028, 0.627}, {0.032, 0.095, 0.008}, 0, 0, -ang, brass)
		}
		// Pass-4 Zenith: Carved Raised Gilt `CHA` Calligraphy Flanking Signboard Center (x = -0.27 & +0.245)!
		{
			cha_strokes := [9][4]f32{
				{-9,  7,  9,  7}, {-4, 10, -4,  4}, { 4, 10,  4,  4},
				{ 0,  4, -9, -1}, { 0,  4,  9, -1}, {-6, -2,  6, -2},
				{ 0,  0,  0, -10}, {-2, -4, -7, -9}, { 2, -4,  7, -9},
			}
			for cx_g in ([2]f32{-0.27, 0.245}) {
				for st_c in cha_strokes {
					p0 := Vec3{cx_g + st_c[0] * 0.010, 0.750 + st_c[1] * 0.010, 0.0}
					p2 := Vec3{cx_g + st_c[2] * 0.010, 0.750 + st_c[3] * 0.010, 0.0}
					pm := (p0 + p2) * 0.5 + Vec3{0, 0.003, 0.002}
					for layer in 0 ..< 2 {
						zb: f32 = (layer == 0) ? 0.625 : 0.629
						lc := (layer == 0) ? dark_w : brass
						gpts: [9]Vec3; grad: [9]f32
						for k in 0 ..= 8 {
							t := f32(k) / 8.0
							gpts[k] = quad_bezier(p0 + {0, 0, zb}, pm + {0, 0, zb}, p2 + {0, 0, zb}, t)
							grad[k] = (0.0035 + 0.0025 * math.sin(math.PI * t)) * ((layer == 0) ? f32(1.08) : f32(1.0))
						}
						add_tube_apex(&m, gpts[:], grad[:], 8, lc, true, true, false)
					}
				}
			}
		}
		// Embossed Cinnabar Merchant Seal Medallion on Mobile Teahouse Signboard!
		{
			C_sb := Vec3{0.432, 0.694, 0.624}
			add_cylinder_between(&m, C_sb - Vec3{0, 0, 0.001}, C_sb + Vec3{0, 0, 0.006}, 0.043, 0.040, 32, cinnabar, true)
			add_torus_xy(&m, C_sb + Vec3{0, 0, 0.006}, 0.036, 0.0028, 32, 6, brass, scale_rgb(brass, 1.14))
			seal_bars := [5][4]f32{
				{-0.020,  0.016,  0.020,  0.016},
				{ 0.000,  0.024,  0.000, -0.022},
				{-0.016,  0.002,  0.016,  0.002},
				{-0.016,  0.002, -0.016, -0.017},
				{ 0.016,  0.002,  0.016, -0.017},
			}
			for sb in seal_bars {
				add_cylinder_between(&m, C_sb + Vec3{sb[0], sb[1], 0.0075}, C_sb + Vec3{sb[2], sb[3], 0.0075}, 0.0023, 0.0023, 8, brass, true)
			}
		}

		add_planked_counter_top(&m, 3.0, 1.45, cy, wood, dark_w)
		add_cylinder_between(&m, {-1.60, 0.48, -0.35}, {1.60, 0.48, -0.35}, 0.065, 0.065, 16, iron)
		add_spoked_wheel(&m, {-1.48, 0.48, -0.35}, 0.48, 0.14, false, wood, dark_w, iron)
		add_spoked_wheel(&m, { 1.48, 0.48, -0.35}, 0.48, 0.14, false, wood, dark_w, iron)
		for sx in ([2]f32{-1.32, 1.32}) {
			for sz in ([2]f32{-0.65, 0.58}) {
				if sz > 0.0 {
					// Pass-5 Singularity: Carved Qing mortise-and-tenon rosewood foreground pillar w/ octagonal collar & queti!
					s3_add_carved_pillar(&m, sx, sz, 1.025, 2.675, 0.060, 2.583, true)
				} else {
					add_beveled_box(&m, {sx, 1.85, sz}, {0.12, 1.65, 0.12}, 0, 0.012, dark_w)
				}
				add_beveled_box(&m, {sx, 2.66, sz}, {0.17, 0.055, 0.17}, 0, 0.008, wood)
			}
		}

		// Curved 60x36 Smooth Silk Jiangnan Carriage Canopy w/ Analytic Smooth Normals, Closed Perimeter & Swept Walnut Ribs!
		nx_c :: 60
		nz_c :: 36
		canopy_pt :: proc(i, j: int) -> Vec3 {
			u := 2.0 * f32(i) / f32(nx_c) - 1.0
			v := 2.0 * f32(j) / f32(nz_c) - 1.0
			q := math.sin(2.0 * math.PI * (u + 1.0))
			y := 2.52 + 0.30 * (1.0 - v * v) + 0.14 * u * u * u * u * v * v - 0.022 * q * q * (1.0 - v * v)
			return {1.68 * u, y, 0.04 + 1.04 * v}
		}
		canopy_n :: proc(i, j: int) -> Vec3 {
			ip, im := min(i + 1, nx_c), max(i - 1, 0)
			jp, jm := min(j + 1, nz_c), max(j - 1, 0)
			n := vec3_norm(vec3_cross(canopy_pt(i, jp) - canopy_pt(i, jm), canopy_pt(ip, j) - canopy_pt(im, j)))
			if n.y < 0 { n = -n }
			return n
		}
		{
			st := u32(nz_c + 1)
			t_start := u32(len(m.verts))
			for i in 0 ..= nx_c {
				for j in 0 ..= nz_c {
					p := canopy_pt(i, j)
					n := canopy_n(i, j)
					col := (j < 3 || j > nz_c - 3) ? cinnabar : ((j < 6 || j > nz_c - 6) ? gold_trim : indigo_cl)
					append(&m.verts, Vertex3D{p, n, col, {f32(i) / f32(nx_c), f32(j) / f32(nz_c)}})
				}
			}
			b_start := u32(len(m.verts))
			for i in 0 ..= nx_c {
				for j in 0 ..= nz_c {
					p := canopy_pt(i, j) - Vec3{0, 0.010, 0}
					n := -canopy_n(i, j)
					col := (j < 3 || j > nz_c - 3) ? cinnabar : ((j < 6 || j > nz_c - 6) ? gold_trim : indigo_cl)
					append(&m.verts, Vertex3D{p, n, scale_rgb(col, 0.72), {f32(i) / f32(nx_c), f32(j) / f32(nz_c)}})
				}
			}
			for i in 0 ..< nx_c {
				for j in 0 ..< nz_c {
					a := t_start + u32(i) * st + u32(j)
					b := a + 1
					c := a + st + 1
					d := a + st
					append(&m.indices, a, b, c, a, c, d)
					ba := b_start + u32(i) * st + u32(j)
					bb := ba + 1
					bc := ba + st + 1
					bd := ba + st
					append(&m.indices, ba, bd, bc, ba, bc, bb)
				}
			}
			off := Vec3{0, -0.010, 0}
			for i in 0 ..< nx_c {
				p0, p1 := canopy_pt(i, 0), canopy_pt(i + 1, 0)
				emit_quad_oriented(&m, p0, p1, p1 + off, p0 + off, {0, 0, -1}, cinnabar)
				q0, q1 := canopy_pt(i, nz_c), canopy_pt(i + 1, nz_c)
				emit_quad_oriented(&m, q0, q0 + off, q1 + off, q1, {0, 0, 1}, cinnabar)
			}
			for j in 0 ..< nz_c {
				p0, p1 := canopy_pt(0, j), canopy_pt(0, j + 1)
				emit_quad_oriented(&m, p0, p0 + off, p1 + off, p1, {-1, 0, 0}, indigo_cl)
				q0, q1 := canopy_pt(nx_c, j), canopy_pt(nx_c, j + 1)
				emit_quad_oriented(&m, q0, q1, q1 + off, q0 + off, {1, 0, 0}, indigo_cl)
			}
		}
		// 5 Continuous swept walnut canopy ribs
		for ri in 0 ..= 4 {
			rpts: [nz_c + 1]Vec3
			rrad: [nz_c + 1]f32
			for j in 0 ..= nz_c {
				rpts[j] = canopy_pt(ri * 15, j) - Vec3{0, 0.030, 0}
				rrad[j] = 0.028
			}
			add_tube_path(&m, rpts[:], rrad[:], 10, dark_w, true)
		}

		// Pass-4 Zenith: Pierced Gilt `gualuo` Architrave Scrolls Across Open Front & Rear Eaves (8 bays x 2 mirrored scrolls)!
		{
			eave_y :: proc(x: f32) -> f32 {
				u := x / 1.68
				u2 := u * u
				return 2.52 + 0.14 * u2 * u2
			}
			brass_hi := scale_rgb(brass, 1.16)
			for d in ([2]f32{-1.0, 1.0}) {
				gz := 0.04 + 1.04 * d
				// Upper & lower dark architrave rails + gilt front accent beads (80 spans x 8 sides)
				for h_r in ([2]f32{0.035, 0.183}) {
					rpts: [81]Vec3; rrad: [81]f32
					bpts: [81]Vec3; brad: [81]f32
					for i in 0 ..= 80 {
						x := -1.215 + 2.430 * f32(i) / 80.0
						ey := eave_y(x) - h_r
						rpts[i] = {x, ey, gz}
						rrad[i] = 0.008
						bpts[i] = {x, ey, gz + 0.007 * d}
						brad[i] = 0.003
					}
					add_tube_apex(&m, rpts[:], rrad[:], 8, dark_w, true, true, false)
					add_tube_apex(&m, bpts[:], brad[:], 6, brass_hi, true, true, false)
				}
				// Pass-5 Singularity: 8 bays x 2 mirrored sculpted gilt dragon gualuo scrolls w/ heads, whiskers & scales!
				for k in 0 ..< 8 {
					xc := -1.05 + 0.30 * f32(k)
					for s in ([2]f32{-1.0, 1.0}) {
						DN :: 48
						spts: [DN + 1]Vec3; srad: [DN + 1]f32
						for i in 0 ..= DN {
							t := f32(i) / f32(DN)
							a := math.PI * (1.5 + 2.25 * t)
							r := 0.065 - 0.052 * t
							X := xc + s * (0.071 + r * math.cos(a))
							st_d := math.sin(math.PI * t)
							spts[i] = {X, eave_y(X) - 0.109 + r * math.sin(a), gz}
							srad[i] = 0.0042 + 0.0028 * st_d * st_d
						}
						add_tube_apex(&m, spts[:], srad[:], 10, brass, true, true, false)
						stem_x := spts[0].x
						add_cylinder_between(&m, spts[0], {stem_x, eave_y(stem_x) - 0.183, gz}, 0.0042, 0.0042, 8, brass, true)
						// Sculpted gilt dragon head + dark eye + twin flowing whiskers at scroll crest!
						hd_p := spts[45]
						add_ellipsoid_clean(&m, hd_p, {0.010, 0.0075, 0.0065}, 0, 6, 12, brass)
						add_sphere_clean(&m, hd_p + Vec3{0.003 * s, 0.002, 0.0055 * d}, 0.0018, 4, 8, dark_w)
						for wh_h in ([2]f32{-1.0, 1.0}) {
							wpts: [13]Vec3; wrad: [13]f32
							for i in 0 ..= 12 {
								t := f32(i) / 12.0
								wpts[i] = hd_p + cubic_bezier({0, 0, 0.005 * d}, {0.012 * s, 0.012 * wh_h, 0.009 * d}, {0.023 * s, 0.010 * wh_h, 0.009 * d}, {0.019 * s, 0.004 * wh_h, 0.006 * d}, t)
								wrad[i] = 0.0011 - 0.00065 * t
							}
							add_tube_apex(&m, wpts[:], wrad[:], 6, brass_hi, true, true, false)
						}
						// 6 Overlapping crescent dragon scales along body
						for sc_j in 0 ..< 6 {
							si_c := 5 + sc_j * 6
							F_d := norm_safe(spts[si_c + 1] - spts[si_c - 1], {1, 0, 0})
							W_d := Vec3{0, 0, d}
							L_d := norm_safe(vec3_cross(W_d, F_d), {0, 1, 0})
							cpts: [9]Vec3; crad: [9]f32
							for i in 0 ..= 8 {
								t := f32(i) / 8.0
								b_a := math.PI * (t - 0.5)
								cpts[i] = spts[si_c] + L_d * (0.0048 * math.sin(b_a)) + F_d * (0.0032 * math.cos(b_a)) + W_d * (0.0035 + 0.0030 * math.cos(b_a))
								crad[i] = 0.00072
							}
							add_tube_apex(&m, cpts[:], crad[:], 6, brass_hi, true, true, false)
						}
					}
				}
			}

			// Pass-5 Singularity: Upper Lacquered Front Cornice Signboard w/ Double Gilt Frames & Raised TEA Lettering!
			{
				add_beveled_box(&m, {0, 2.238, 1.119}, {0.984, 0.164, 0.036}, 0, 0.009, cinnabar)
				for px in ([2]f32{-0.422, 0.422}) {
					add_cylinder_between(&m, {px, 2.312, 1.119}, {px, eave_y(px) - 0.183, 1.080}, 0.005, 0.005, 12, brass, true)
				}
				// Twin gilt rounded-rectangle frames on signboard face (z = 1.139)
				fr_cfgs := [2][3]f32{{0.476, 0.069, 0.0028}, {0.466, 0.060, 0.0015}}
				for fc in fr_cfgs {
					hx_f, hy_f, rr_f := fc[0], fc[1], fc[2]
					cr_f :: f32(0.012)
					cx_f := [4]f32{hx_f - cr_f, -(hx_f - cr_f), -(hx_f - cr_f), hx_f - cr_f}
					cy_f := [4]f32{hy_f - cr_f,   hy_f - cr_f,  -(hy_f - cr_f), -(hy_f - cr_f)}
					fpts: [32]Vec3; frad: [32]f32
					idx := 0
					for ci in 0 ..< 4 {
						a0 := f32(ci) * (math.PI * 0.5)
						for sub in 0 ..< 8 {
							a := a0 + (f32(sub) / 7.0) * (math.PI * 0.5)
							fpts[idx] = {cx_f[ci] + cr_f * math.cos(a), 2.238 + cy_f[ci] + cr_f * math.sin(a), 1.139}
							frad[idx] = rr_f
							idx += 1
						}
					}
					add_tube_apex(&m, fpts[:], frad[:], 8, brass_hi, false, false, true)
				}
				// Raised gilt TEA signboard lettering (dark_w recessed bed + brass_hi overlay!)
				tea_bars := [9][5]f32{
					{-0.30, -1.0,  1.0,  1.0,  1.0}, {-0.30,  0.0,  1.0,  0.0, -1.0},
					{ 0.00, -1.0,  1.0, -1.0, -1.0}, { 0.00, -1.0,  1.0,  1.0,  1.0}, { 0.00, -1.0,  0.0,  0.65,  0.0}, { 0.00, -1.0, -1.0,  1.0, -1.0},
					{ 0.30, -1.0, -1.0,  0.0,  1.0}, { 0.30,  0.0,  1.0,  1.0, -1.0}, { 0.30, -0.54, -0.08, 0.54, -0.08},
				}
				for tb in tea_bars {
					p0 := Vec3{tb[0] + 0.092 * tb[1], 2.238 + 0.048 * tb[2], 1.138}
					p2 := Vec3{tb[0] + 0.092 * tb[3], 2.238 + 0.048 * tb[4], 1.138}
					pm := (p0 + p2) * 0.5 + Vec3{0, 0, 0.004}
					for lay in 0 ..< 2 {
						lpts: [17]Vec3; lrad: [17]f32
						for i in 0 ..= 16 {
							t := f32(i) / 16.0
							lpts[i] = quad_bezier(p0, pm, p2, t) + Vec3{0, 0, f32(lay) * 0.004}
							lrad[i] = (lay == 0) ? f32(0.0080) : f32(0.0055)
						}
						add_tube_apex(&m, lpts[:], lrad[:], 8, (lay == 0) ? dark_w : brass_hi, true, true, false)
					}
				}
			}
		}

		// Carved Scrolled Wooden Corner Valance / Fascia Boards w/ Gilded Diamond Fretwork & 16-Strand Corner Silk Tassels!
		for s in ([2]f32{-1.0, 1.0}) {
			for d in ([2]f32{-1.0, 1.0}) {
				fz := 0.04 + 1.04 * d
				for fi in 0 ..< 16 {
					t0 := f32(fi) / 16.0
					t1 := f32(fi + 1) / 16.0
					u0 := s * (1.0 - 0.28 * t0)
					u1 := s * (1.0 - 0.28 * t1)
					y_top0 := 2.52 + 0.14 * u0 * u0 * u0 * u0
					y_top1 := 2.52 + 0.14 * u1 * u1 * u1 * u1
					drop0 := 0.078 + 0.088 * (1.0 - t0) * (1.0 - t0) + 0.018 * math.sin(3.0 * math.PI * t0)
					drop1 := 0.078 + 0.088 * (1.0 - t1) * (1.0 - t1) + 0.018 * math.sin(3.0 * math.PI * t1)
					p00 := Vec3{1.68 * u0, y_top0 - drop0, fz}
					p10 := Vec3{1.68 * u1, y_top1 - drop1, fz}
					p11 := Vec3{1.68 * u1, y_top1, fz}
					p01 := Vec3{1.68 * u0, y_top0, fz}
					bk_off := Vec3{0, 0, -d * 0.025}
					emit_quad_oriented(&m, p00, p10, p11, p01, {0, 0, d}, wood)
					emit_quad_oriented(&m, p00 + bk_off, p01 + bk_off, p11 + bk_off, p10 + bk_off, {0, 0, -d}, dark_w)
					emit_quad_oriented(&m, p00, p00 + bk_off, p10 + bk_off, p10, {0, -1, 0}, dark_w)
					add_cylinder_between(&m, p00 + Vec3{0, 0.012, d * 0.005}, p10 + Vec3{0, 0.012, d * 0.005}, 0.007, 0.007, 6, brass, false)
				}
				for fk in 0 ..< 8 {
					tm := (f32(fk) + 0.5) / 8.0
					um := s * (1.0 - 0.28 * tm)
					ym_top := 2.52 + 0.14 * um * um * um * um
					dm := 0.078 + 0.088 * (1.0 - tm) * (1.0 - tm) + 0.018 * math.sin(3.0 * math.PI * tm)
					fc := Vec3{1.68 * um, ym_top - dm * 0.52, fz + d * 0.005}
					dv := [4]Vec3{fc + {0, 0.018, 0}, fc + {0.021, 0, 0}, fc + {0, -0.018, 0}, fc + {-0.021, 0, 0}}
					for ei in 0 ..< 4 {
						add_cylinder_between(&m, dv[ei], dv[(ei + 1) % 4], 0.0032, 0.0032, 6, brass, true)
					}
					cs_pts: [17]Vec3
					cs_rad: [17]f32
					for i in 0 ..= 16 {
						q := f32(i) / 16.0
						a := math.TAU * 1.125 * q
						r := 0.012 - 0.009 * q
						cs_pts[i] = fc + Vec3{s * r * math.cos(a), 0.82 * r * math.sin(a), d * 0.0045}
						cs_rad[i] = 0.00215 - 0.00075 * q
					}
					add_tube_apex(&m, cs_pts[:], cs_rad[:], 8, scale_rgb(brass, 1.14), true, true, false)
				}
				// Pass-5 Singularity: Corner hanging crimson-and-gold silk tassel w/ 24 individual flowing silk strands!
				ta := Vec3{1.63 * s, 2.51, fz}
				add_cylinder_between(&m, ta, ta - Vec3{0, 0.08, 0}, 0.005, 0.005, 8, cinnabar)
				add_sphere_clean(&m, ta - Vec3{0, 0.095, 0}, 0.022, 6, 12, cinnabar)
				add_cylinder(&m, ta - Vec3{0, 0.118, 0}, 0.018, 0.018, 0.014, 12, brass)
				for k in 0 ..< 24 {
					tpts: [21]Vec3; trad: [21]f32
					for i in 0 ..= 20 {
						t := f32(i) / 20.0
						a := math.TAU * f32(k) / 24.0 + 0.32 * t + 0.045 * math.sin(math.TAU * t)
						R_t := 0.011 + 0.014 * t
						tpts[i] = ta + Vec3{R_t * math.cos(a), -0.115 - 0.140 * t, R_t * math.sin(a)}
						trad[i] = 0.00132 - 0.00038 * t
					}
					sc_t := (k % 6 == 0) ? gold_trim : scale_rgb(cinnabar, 0.84 + 0.075 * f32(k % 5))
					add_tube_apex(&m, tpts[:], trad[:], 8, sc_t, true, true, false)
				}
			}
		}
		// 2 Center front/rear crimson silk tassels
		for d in ([2]f32{-1.0, 1.0}) {
			ta := Vec3{0.0, 2.51, 0.04 + 1.04 * d}
			add_cylinder_between(&m, ta, ta - Vec3{0, 0.08, 0}, 0.005, 0.005, 8, cinnabar)
			add_sphere_clean(&m, ta - Vec3{0, 0.095, 0}, 0.022, 6, 12, cinnabar)
			add_cylinder(&m, ta - Vec3{0, 0.118, 0}, 0.018, 0.018, 0.014, 12, brass)
			add_cylinder(&m, ta - Vec3{0, 0.255, 0}, 0.028, 0.014, 0.140, 12, cinnabar)
		}

		// Front lantern rail, suspension struts, hollow 20-seg tuned brass wind chimes & 3 hanging lanterns
		add_cylinder_between(&m, {-1.62, 2.48, 0.94}, {1.62, 2.48, 0.94}, 0.032, 0.032, 12, dark_w)
		for sx in ([2]f32{-0.84, 0.84}) {
			add_cylinder_between(&m, {sx, 2.48, 0.94}, {sx, 2.57, 0.94}, 0.016, 0.016, 8, dark_w)
		}
		for s in ([2]f32{-1.0, 1.0}) {
			for k in 0 ..< 3 {
				cx := s * (1.42 + 0.056 * f32(k))
				ch := 0.125 + 0.026 * f32(k)
				add_cylinder_between(&m, {cx, 2.48, 0.94}, {cx, 2.38, 0.94}, 0.004, 0.004, 6, dark_w)
				bell_p := [8][2]f32{{0.018, 0}, {0.018, 0.003}, {0.016, 0.008}, {0.013, ch}, {0.010, ch}, {0.010, ch - 0.004}, {0.014, 0.004}, {0.018, 0}}
				add_lathe_clean(&m, {cx, 2.38 - ch, 0.94}, bell_p[:], 20, brass, false, false)
				add_cylinder_between(&m, {cx, 2.38, 0.94}, {cx, 2.35 - ch, 0.94}, 0.0022, 0.0022, 6, dark_w)
				add_sphere_clean(&m, {cx, 2.345 - ch, 0.94}, 0.009, 5, 10, brass)
			}
		}
		add_hanging_lantern_clean(&m, {-1.25, 2.48, 0.94}, 0.14, 0.19, 0, dark_w, brass, lantern, cinnabar)
		add_hanging_lantern_clean(&m, { 0.0,  2.48, 0.94}, 0.12, 0.17, 0, dark_w, brass, lantern, cinnabar)
		add_hanging_lantern_clean(&m, { 1.25, 2.48, 0.94}, 0.14, 0.19, 0, dark_w, brass, lantern, cinnabar)

		// Pass-5 Singularity: 64-Segment Brass Samovar Urn w/ 24 3-Lobe Embossed Lotus Panels & Horned Dragon Spigot!
		sam_c := Vec3{1.05, 1.12, -0.25}
		brass_hi := scale_rgb(brass, 1.16)
		sam_prof := [13][2]f32{
			{0.150, 0.000}, {0.165, 0.014}, {0.155, 0.032}, {0.096, 0.105},
			{0.110, 0.135}, {0.178, 0.190}, {0.236, 0.305}, {0.230, 0.410},
			{0.205, 0.500}, {0.125, 0.578}, {0.146, 0.620}, {0.112, 0.654},
			{0.026, 0.700},
		}
		add_lathe_clean(&m, sam_c, sam_prof[:], 64, brass, true, true)
		add_torus_y(&m, sam_c + Vec3{0, 0.030, 0}, 0.156, 0.006, 64, 16, scale_rgb(brass, 1.10))
		add_torus_y(&m, sam_c + Vec3{0, 0.135, 0}, 0.110, 0.008, 64, 16, scale_rgb(brass, 1.10))
		add_torus_y(&m, sam_c + Vec3{0, 0.618, 0}, 0.146, 0.006, 64, 16, scale_rgb(brass, 1.10))
		add_sphere_clean(&m, sam_c + Vec3{0, 0.722, 0}, 0.030, 8, 16, dark_w)
		// 24 Embossed 3-Lobe Lotus Panels Around Samovar Belly (40x8 closed sweeps!)
		for k in 0 ..< 24 {
			for h_l in -1 ..= 1 {
				ppts: [40]Vec3; prad: [40]f32
				for i in 0 ..< 40 {
					t := f32(i) / 40.0
					a := math.TAU * (f32(k) + 0.19 * f32(h_l) + 0.105 * math.sin(math.TAU * t)) / 24.0
					s_pi := math.sin(math.PI * t)
					y_p := 0.312 + (0.090 - 0.018 * abs(f32(h_l))) * s_pi * s_pi
					R_p := 0.236 - 0.006 * (y_p - 0.305) / 0.105 + 0.0018
					ppts[i] = sam_c + Vec3{R_p * math.cos(a), y_p, R_p * math.sin(a)}
					prad[i] = 0.0014 + 0.0005 * s_pi * s_pi
				}
				add_tube_apex(&m, ppts[:], prad[:], 8, brass_hi, false, false, true)
			}
		}
		// Twin dark-walnut S-scroll side handles (24x14) w/ brass ferrules at samples 2 & 22!
		for s in ([2]f32{-1.0, 1.0}) {
			hp: [25]Vec3
			hr: [25]f32
			for i in 0 ..= 24 {
				t := f32(i) / 24.0
				hp[i] = sam_c + cubic_bezier({s * 0.218, 0.302, 0}, {s * 0.342, 0.278, 0}, {s * 0.342, 0.494, 0}, {s * 0.205, 0.478, 0}, t)
				hr[i] = 0.013 + 0.004 * math.sin(math.PI * t)
			}
			add_tube_apex(&m, hp[:], hr[:], 14, dark_w, true, true, false)
			for fi in ([2]int{2, 22}) {
				Tf := norm_safe(hp[fi + 1] - hp[fi - 1])
				Uf := Vec3{0, 0, 1}
				Vf := vec3_cross(Tf, Uf)
				Rf := hr[fi] + 0.001
				fstart := u32(len(m.verts))
				for i in 0 ..< 16 {
					a := math.TAU * f32(i) / 16.0
					Ar := Uf * math.cos(a) + Vf * math.sin(a)
					for j in 0 ..< 6 {
						b := math.TAU * f32(j) / 6.0
						Nr := Ar * math.cos(b) + Tf * math.sin(b)
						append(&m.verts, Vertex3D{hp[fi] + Ar * Rf + Nr * 0.002, norm_safe(Nr), brass_hi, {f32(i) / 16.0, f32(j) / 6.0}})
					}
				}
				for i in 0 ..< 16 {
					inext := (i + 1) % 16
					r0 := fstart + u32(i * 6); r1 := fstart + u32(inext * 6)
					for j in 0 ..< 6 {
						jn := (j + 1) % 6
						z3_append_tri_idx(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn))
						z3_append_tri_idx(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j))
					}
				}
			}
		}
		// 32-Span Curved Brass Samovar Spigot Tap (18 sides) + Dragon Cheeks & Eyes + Chased Collars!
		tap_pts: [33]Vec3
		tap_rad: [33]f32
		for ti in 0 ..= 32 {
			tt := f32(ti) / 32.0
			tap_pts[ti] = sam_c + cubic_bezier({0, 0.256, 0.205}, {0, 0.260, 0.348}, {0, 0.266, 0.405}, {0, 0.172, 0.405}, tt)
			tap_rad[ti] = 0.022 - 0.006 * tt
		}
		add_tube_apex(&m, tap_pts[:], tap_rad[:], 18, brass, true, true, false)
		for s in ([2]f32{-1.0, 1.0}) {
			add_ellipsoid_clean(&m, sam_c + Vec3{s * 0.016, 0.245, 0.383}, {0.010, 0.015, 0.022}, 0, 8, 16, brass)
			add_sphere_clean(&m, sam_c + Vec3{s * 0.024, 0.251, 0.389}, 0.004, 6, 12, dark_w)
			// Swept gilt dragon horns crowning the samovar spigot!
			hpts: [25]Vec3; hrad: [25]f32
			for i in 0 ..= 24 {
				t := f32(i) / 24.0
				hpts[i] = sam_c + cubic_bezier({0.016 * s, 0.254, 0.380}, {0.025 * s, 0.269, 0.372}, {0.028 * s, 0.281, 0.364}, {0.022 * s, 0.284, 0.355}, t)
				hrad[i] = 0.0035 - 0.0028 * t
			}
			add_tube_apex(&m, hpts[:], hrad[:], 8, brass_hi, true, true, false)
		}
		add_cylinder_between(&m, sam_c + Vec3{0, 0.248, 0.314}, sam_c + Vec3{0, 0.326, 0.314}, 0.011, 0.011, 12, brass)
		add_beveled_box(&m, sam_c + Vec3{0, 0.328, 0.314}, {0.092, 0.018, 0.021}, 0, 0.004, dark_w)
		{
			for k_idx, ci in ([4]int{6, 10, 22, 28}) {
				T_c := norm_safe(tap_pts[k_idx + 1] - tap_pts[k_idx - 1])
				U_c := Vec3{1, 0, 0}
				V_c := vec3_cross(T_c, U_c)
				R_m := tap_rad[k_idx] + 0.0006
				col_c := (ci % 2 == 0) ? brass : brass_hi
				cstart := u32(len(m.verts))
				for i in 0 ..< 16 {
					a := math.TAU * f32(i) / 16.0
					A_r := U_c * math.cos(a) + V_c * math.sin(a)
					for j in 0 ..< 7 {
						b := math.TAU * f32(j) / 7.0
						N_r := A_r * math.cos(b) + T_c * math.sin(b)
						append(&m.verts, Vertex3D{tap_pts[k_idx] + A_r * R_m + N_r * 0.0026, norm_safe(N_r), col_c, {f32(i) / 16.0, f32(j) / 7.0}})
					}
				}
				for i in 0 ..< 16 {
					inext := (i + 1) % 16
					r0 := cstart + u32(i * 7)
					r1 := cstart + u32(inext * 7)
					for j in 0 ..< 7 {
						jn := (j + 1) % 7
						z3_append_tri_idx(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn))
						z3_append_tri_idx(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j))
					}
				}
			}
			vg_prof := [7][2]f32{{0.0, 0.009}, {0.005, 0.012}, {0.009, 0.010}, {0.016, 0.014}, {0.025, 0.015}, {0.032, 0.011}, {0.036, 0.006}}
			for s in ([2]f32{-1.0, 1.0}) {
				O_v := sam_c + Vec3{s * 0.038, 0.328, 0.314}
				ax := Vec3{s, 0, 0}
				for bi in 0 ..< 6 {
					d0, r0 := vg_prof[bi][0], vg_prof[bi][1]
					d1, r1 := vg_prof[bi + 1][0], vg_prof[bi + 1][1]
					dd, dr := d1 - d0, r1 - r0
					vcol := (bi == 0 || bi == 5) ? brass : dark_w
					for si in 0 ..< 16 {
						sn := (si + 1) % 16
						a0 := math.TAU * f32(si) / 16.0
						a1 := math.TAU * f32(sn) / 16.0
						am := math.TAU * (f32(si) + 0.5) / 16.0
						u0 := Vec3{0, math.cos(a0), math.sin(a0)}
						u1 := Vec3{0, math.cos(a1), math.sin(a1)}
						um := Vec3{0, math.cos(am), math.sin(am)}
						ref := norm_safe(um * dd - ax * dr, um)
						emit_quad_oriented(&m, O_v + ax * d0 + u0 * r0, O_v + ax * d0 + u1 * r0, O_v + ax * d1 + u1 * r1, O_v + ax * d1 + u0 * r1, ref, vcol)
					}
				}
				for si in 0 ..< 16 {
					sn := (si + 1) % 16
					a0 := math.TAU * f32(si) / 16.0
					a1 := math.TAU * f32(sn) / 16.0
					emit_tri_oriented(&m, O_v + ax * 0.036, O_v + ax * 0.036 + Vec3{0, math.cos(a0) * 0.006, math.sin(a0) * 0.006}, O_v + ax * 0.036 + Vec3{0, math.cos(a1) * 0.006, math.sin(a1) * 0.006}, ax, brass)
				}
			}
		}

		// Upgraded 36-segment Celadon & Cobalt Rear Tea Caddies with Brass Lids & Foot Toruses
		cad_p := [8][2]f32{
			{0.092, 0.000}, {0.106, 0.012}, {0.130, 0.052}, {0.140, 0.100},
			{0.140, 0.196}, {0.126, 0.238}, {0.092, 0.276}, {0.090, 0.292},
		}
		cad_lid := [4][2]f32{{0.102, 0.290}, {0.106, 0.305}, {0.068, 0.322}, {0.000, 0.342}}
		for ci in 0 ..< 2 {
			cc := Vec3{(ci == 0) ? -1.05 : -0.72, 1.12, -0.35}
			gl := (ci == 0) ? celadon : cobalt
			add_lathe_clean(&m, cc, cad_p[:], 36, gl, true, false)
			add_lathe_clean(&m, cc, cad_lid[:], 36, brass, false, false)
			add_torus_y(&m, cc + Vec3{0, 0.020, 0}, 0.107, 0.004, 36, 6, brass)
		}

		// PRESERVED resting donkey tethered beside Mobile Teahouse (EXACT LOCKED neck stop at DONKEY_HEAD_STALL_LOCAL!)
		dk_c    := Vec3{-2.32, 0.0, -0.22}
		dk_yaw  := DONKEY_STALL_YAW
		dk_coat := Vec4{0.54, 0.40, 0.28, MAT_MATTE}
		dk_warm := Vec4{0.60, 0.45, 0.31, MAT_MATTE}
		dk_sand := Vec4{0.72, 0.59, 0.43, MAT_MATTE}
		dk_dk   := Vec4{0.20, 0.16, 0.13, MAT_MATTE}
		add_ellipsoid_clean(&m, dk_c + rot_y({0, 0.425,  0.000}, dk_yaw), {0.320, 0.265, 0.580}, dk_yaw, 16, 32, dk_coat)
		add_ellipsoid_clean(&m, dk_c + rot_y({0, 0.435, -0.305}, dk_yaw), {0.292, 0.244, 0.275}, dk_yaw, 12, 24, dk_warm)
		add_ellipsoid_clean(&m, dk_c + rot_y({0, 0.455,  0.305}, dk_yaw), {0.274, 0.233, 0.255}, dk_yaw, 12, 24, dk_coat)
		add_ellipsoid_clean(&m, dk_c + rot_y({0, 0.220,  0.020}, dk_yaw), {0.230, 0.110, 0.380}, dk_yaw, 8, 16, dk_sand)
		add_box(&m, dk_c + rot_y({0, 0.69, 0.00}, dk_yaw), {0.06, 0.04, 0.72}, dk_yaw, dk_dk)
		for lx in ([2]f32{-0.22, 0.22}) {
			for lz in ([2]f32{-0.32, 0.32}) {
				leg_p := dk_c + rot_y({lx, 0.09, lz}, dk_yaw)
				add_beveled_box(&m, leg_p, {0.12, 0.16, 0.32}, dk_yaw, 0.024, dk_coat)
				add_beveled_box(&m, leg_p + rot_y({0, -0.04, 0.16}, dk_yaw), {0.11, 0.10, 0.10}, dk_yaw, 0.018, dk_dk)
			}
		}
		// EXACT LOCKED faceted neck joining articulated head at DONKEY_HEAD_STALL_LOCAL!
		dk_n0 := dk_c + rot_y({0, 0.48, 0.42}, dk_yaw)
		dk_n1 := dk_c + rot_y({0, 0.72, 0.54}, dk_yaw)
		dk_n2 := dk_c + rot_y({0, 0.90, 0.62}, dk_yaw)
		add_faceted_cylinder_between(&m, dk_n0, dk_n1, 0.185, 0.145, 8, dk_coat, false)
		add_faceted_cylinder_between(&m, dk_n1, dk_n2, 0.145, 0.122, 8, dk_coat, true)
		add_box(&m, dk_c + rot_y({0, 0.80, 0.49}, dk_yaw), {0.06, 0.28, 0.10}, dk_yaw, dk_dk)
		dk_t0 := dk_c + rot_y({0.00, 0.44, -0.54}, dk_yaw)
		dk_t1 := dk_c + rot_y({0.04, 0.26, -0.66}, dk_yaw)
		dk_t2 := dk_c + rot_y({0.08, 0.12, -0.72}, dk_yaw)
		add_faceted_cylinder_between(&m, dk_t0, dk_t1, 0.036, 0.024, 6, dk_dk, false)
		add_faceted_cylinder_between(&m, dk_t1, dk_t2, 0.024, 0.044, 6, dk_dk, true)

		// Pass-5 Singularity: Curved 144x96 Quilted Diagonal-Gold Brocade Donkey Saddle Blanket + Brass Stirrups!
		{
			SU :: 144
			SV :: 96
			sad_pt :: proc(dk_c: Vec3, yaw, u, v: f32) -> Vec3 {
				su := math.sin(6.0 * math.PI * u)
				sv := math.sin(4.0 * math.PI * v)
				sd := math.sin(math.PI * (6.0 * u + 4.0 * v))
				return dk_c + rot_y({0.33 * u, 0.708 - 0.175 * u * u + su * su * sv * sv * (0.006 + 0.003 * sd * sd), 0.02 + 0.25 * v}, yaw)
			}
			spts := make([]Vec3, (SU + 1) * (SV + 1))
			defer delete(spts)
			st := SU + 1
			for iv in 0 ..= SV {
				v := -1.0 + 2.0 * f32(iv) / f32(SV)
				for iu in 0 ..= SU {
					u := -1.0 + 2.0 * f32(iu) / f32(SU)
					spts[iv * st + iu] = sad_pt(dk_c, dk_yaw, u, v)
				}
			}
			sstart := u32(len(m.verts))
			for iv in 0 ..= SV {
				v0, v1 := max(iv - 1, 0), min(iv + 1, SV)
				v := -1.0 + 2.0 * f32(iv) / f32(SV)
				sv_q := math.sin(4.0 * math.PI * v)
				for iu in 0 ..= SU {
					u0, u1 := max(iu - 1, 0), min(iu + 1, SU)
					u := -1.0 + 2.0 * f32(iu) / f32(SU)
					du := (spts[iv * st + u1] - spts[iv * st + u0]) * 1000.0
					dv := (spts[v1 * st + iu] - spts[v0 * st + iu]) * 1000.0
					n := norm_safe(vec3_cross(dv, du), {0, 1, 0})
					if n.y < 0 { n = -n }
					su_q := math.sin(6.0 * math.PI * u)
					is_border := (abs(u) >= 0.90 || abs(v) >= 0.86)
					is_stitch := !is_border && (abs(su_q) < 0.22 || abs(sv_q) < 0.22 || abs(math.sin(math.PI * (6.0 * u + 4.0 * v))) < 0.12)
					sc := is_border ? cinnabar : (is_stitch ? gold_trim : scale_rgb(indigo_cl, 0.93 + 0.12 * su_q * su_q * sv_q * sv_q))
					append(&m.verts, Vertex3D{spts[iv * st + iu], n, sc, {f32(iu) / f32(SU), f32(iv) / f32(SV)}})
				}
			}
			for iv in 0 ..< SV {
				for iu in 0 ..< SU {
					a := sstart + u32(iv * st + iu); b := a + 1
					c := sstart + u32((iv + 1) * st + iu + 1); d := c - 1
					append(&m.indices, a, d, c, a, c, b)
				}
			}
			// Twin forged brass stirrups w/ leather hangers & gilt foot treads!
			for s_st in ([2]f32{-1.0, 1.0}) {
				K_st := Vec3{0.341 * s_st, 0.412, 0.020}
				st_pts: [48]Vec3; st_rad: [48]f32
				for i in 0 ..< 48 {
					a := math.TAU * f32(i) / 48.0
					st_pts[i] = dk_c + rot_y(K_st + Vec3{0, 0.052 * math.cos(a), 0.040 * math.sin(a)}, dk_yaw)
					st_rad[i] = 0.005
				}
				add_tube_apex(&m, st_pts[:], st_rad[:], 12, brass, false, false, true)
				add_cylinder_between(&m, sad_pt(dk_c, dk_yaw, s_st, 0.0), dk_c + rot_y(K_st + Vec3{0, 0.052, 0}, dk_yaw), 0.007, 0.007, 12, dark_w, true)
				add_cylinder_between(&m, dk_c + rot_y(K_st + Vec3{0, -0.046, -0.024}, dk_yaw), dk_c + rot_y(K_st + Vec3{0, -0.046, 0.024}, dk_yaw), 0.0055, 0.0055, 12, brass_hi, true)
			}
			// Twin contoured leather saddle girth straps + twin dark harness welts (v = +/-0.64, 48x8)!
			for sv_f in ([2]f32{-0.60, 0.60}) {
				str_pts: [21]Vec3
				str_rad: [21]f32
				for iu in 0 ..= 20 {
					u := -1.0 + 2.0 * f32(iu) / 20.0
					str_pts[iu] = sad_pt(dk_c, dk_yaw, u, sv_f) + Vec3{0, 0.006, 0}
					str_rad[iu] = 0.009
				}
				add_tube_path(&m, str_pts[:], str_rad[:], 8, dark_w, true)
			}
			for vw in ([2]f32{-0.64, 0.64}) {
				wpts: [49]Vec3; wrad: [49]f32
				for iu in 0 ..= 48 {
					u := -0.94 + 1.88 * f32(iu) / 48.0
					wpts[iu] = sad_pt(dk_c, dk_yaw, u, vw) + Vec3{0, 0.003, 0}
					wrad[iu] = 0.003
				}
				add_tube_apex(&m, wpts[:], wrad[:], 8, dk_dk, true, true, false)
			}
			// Four forged brass harness buckles with tongues + 22 hanging saddle blanket fringe tassels!
			for s_bk in ([2]f32{-1.0, 1.0}) {
				U_bk := rot_y(norm_safe({s_bk * 0.33, -0.224, 0}), dk_yaw)
				V_bk := rot_y({0, 0, 1}, dk_yaw)
				for v_bk in ([2]f32{-0.60, 0.60}) {
					B_bk := sad_pt(dk_c, dk_yaw, s_bk * 0.64, v_bk) + Vec3{0, 0.016, 0}
					bpts: [16]Vec3
					brad: [16]f32
					for i in 0 ..< 16 {
						a := math.TAU * f32(i) / 16.0
						bpts[i] = B_bk + U_bk * (0.024 * math.cos(a)) + V_bk * (0.017 * math.sin(a))
						brad[i] = 0.0032
					}
					add_tube_apex(&m, bpts[:], brad[:], 8, brass, false, false, true)
					add_cylinder_between(&m, B_bk - U_bk * 0.021, B_bk + U_bk * 0.009, 0.0024, 0.0024, 8, scale_rgb(brass, 1.12), true)
				}
				for j in 0 ..= 10 {
					u_fr := -0.80 + 0.16 * f32(j)
					F_fr := sad_pt(dk_c, dk_yaw, u_fr, s_bk)
					fpts: [5]Vec3
					frad: [5]f32
					for i in 0 ..= 4 {
						q := f32(i) / 4.0
						fpts[i] = F_fr + rot_y({0.003 * math.sin(math.PI * q), 0.003 - 0.039 * q, s_bk * (0.003 + 0.009 * q)}, dk_yaw)
						frad[i] = 0.0022 + 0.0014 * q
					}
					add_tube_apex(&m, fpts[:], frad[:], 6, (j % 2 == 0) ? gold_trim : cinnabar, true, true, false)
				}
			}
		}
		// Leather saddle tree & brass pommels
		add_beveled_box(&m, dk_c + rot_y({0, 0.72, 0.02}, dk_yaw), {0.44, 0.07, 0.34}, dk_yaw, 0.014, dark_w)
		for sz in ([2]f32{-0.14, 0.18}) {
			add_beveled_box(&m, dk_c + rot_y({0, 0.77, sz}, dk_yaw), {0.32, 0.075, 0.055}, dk_yaw, 0.010, wood)
			add_sphere_clean(&m, dk_c + rot_y({0, 0.81, sz}, dk_yaw), 0.024, 6, 12, brass)
		}
		// Elliptical 24-side woven Qing tapestry tea panniers with jade bands, bamboo rims & wrapped tea bricks!
		pan_jade := Vec4{0.14, 0.38, 0.32, MAT_MATTE}
		for px_s in ([2]f32{-0.37, 0.37}) {
			pc := dk_c + rot_y({px_s, 0.48, 0.02}, dk_yaw)
			// 24-side elliptical pannier basket loft (bot -> belly -> top)
			PSEG :: 24
			p_rows := [5][3]f32{
				{-0.155, 0.095, 0.160}, {-0.080, 0.116, 0.186}, {0.000, 0.125, 0.200},
				{ 0.080, 0.122, 0.196}, { 0.155, 0.118, 0.190},
			}
			p_cols := [4]Vec4{cinnabar, pan_jade, cinnabar, bamboo}
			for ri in 0 ..< 4 {
				y0, rx0, rz0 := p_rows[ri][0], p_rows[ri][1], p_rows[ri][2]
				y1, rx1, rz1 := p_rows[ri + 1][0], p_rows[ri + 1][1], p_rows[ri + 1][2]
				for s in 0 ..< PSEG {
					a0 := math.TAU * f32(s) / f32(PSEG)
					a1 := math.TAU * f32(s + 1) / f32(PSEG)
					am := (a0 + a1) * 0.5
					p00 := pc + rot_y({math.cos(a0) * rx0, y0, math.sin(a0) * rz0}, dk_yaw)
					p10 := pc + rot_y({math.cos(a1) * rx0, y0, math.sin(a1) * rz0}, dk_yaw)
					p11 := pc + rot_y({math.cos(a1) * rx1, y1, math.sin(a1) * rz1}, dk_yaw)
					p01 := pc + rot_y({math.cos(a0) * rx1, y1, math.sin(a0) * rz1}, dk_yaw)
					emit_quad_oriented(&m, p00, p01, p11, p10, rot_y({math.cos(am), 0, math.sin(am)}, dk_yaw), p_cols[ri])
					if ri == 0 {
						emit_tri_oriented(&m, pc + Vec3{0, y0, 0}, p00, p10, {0, -1, 0}, scale_rgb(cinnabar, 0.72))
					}
					if ri == 3 {
						emit_tri_oriented(&m, pc + Vec3{0, y1, 0}, p11, p01, {0,  1, 0}, scale_rgb(bamboo, 0.75))
					}
				}
			}
			// Two beveled wrapped Pu'er tea bricks tucked inside each pannier!
			for bz_o in ([2]f32{-0.080, 0.080}) {
				add_beveled_box(&m, pc + rot_y({0, 0.165, bz_o}, dk_yaw), {0.155, 0.070, 0.145}, dk_yaw, 0.012, {0.38, 0.25, 0.16, MAT_MATTE})
			}
		}
		add_cylinder_between(&m, {-1.39, 0.56, 0.35}, dk_c + rot_y({0.26, 0.56, 0.46}, dk_yaw), 0.036, 0.030, 8, dark_w)
		add_cylinder_between(&m, {-1.39, 0.56, -0.55}, dk_c + rot_y({0.26, 0.56, -0.22}, dk_yaw), 0.036, 0.030, 8, dark_w)
	}

	// Pass-5 Singularity: Mounted Pillar Menu Plaque (CHA / DI ER PAO) & Draped Indigo Chajin Cloth (Tier 2 & Tier 3)!
	s3_add_pillar_menu_plaque_and_cloth(&m, tier, cy)

	// =========================================================================
	// SHARED HERO 1ST-PERSON COUNTER MASTERPIECE (ALL 3 STALL TIERS!)
	// =========================================================================
	// 1. 48-Seg Deep-Fluted Fenglu Brazier + Cloud-Band Waist Frieze + Bronze Lion-Mask Ring Handles
	//    + 36 Fissured Incandescent Charcoal Sticks + Forged Brass Tongs & Stitched Palm-Leaf Fan
	bz := Vec3{+0.58, cy, 0.05}
	add_fenglu_brazier_and_tools(&m, bz, ao_in, ao_out)

	// 2. 48-Seg Cast-Iron Tetsubin Kettle (144 Arare Hobnails, Dragon-Scale Shoulder, Dragon-Head Lugs w/ Whiskers!)
	//    Seated on trivet at {+0.58, cy + 0.245, 0.05} (steam aligns at {+0.58, cy + 0.45, 0.05}!)
	add_tetsubin_kettle(&m, bz + Vec3{0, 0.245, 0})

	// 3. Gongfu Bamboo Tray + 48-Seg Central Flared Porcelain Cup & 16-Petal Scalloped Saucer ({0, cy, 0.12})
	add_gongfu_tray_and_hero_cup(&m, cy, ao_in, ao_out)

	// 3B. Tier 2/3 Spare Tray Props: 3 Nested Celadon Tasting Cups & Ash-Glazed Jian Shui Waste Bowl on Rear Slats!
	if tier == .Handcart || tier == .Mobile_Teahouse {
		jade_c := Vec4{0.493, 0.735, 0.642, MAT_GLAZED}
		ash_c  := Vec4{0.245, 0.427, 0.395, MAT_GLAZED}
		cp := [18][2]f32{
			{0.0060, 0.0000}, {0.0070, 0.0000}, {0.0073, 0.0006}, {0.0073, 0.0018},
			{0.0080, 0.0030}, {0.0106, 0.0055}, {0.0134, 0.0090}, {0.0155, 0.0130},
			{0.0165, 0.0160}, {0.0167, 0.0170}, {0.0164, 0.0175}, {0.0158, 0.0176},
			{0.0153, 0.0172}, {0.0143, 0.0135}, {0.0122, 0.0096}, {0.0096, 0.0066},
			{0.0070, 0.0050}, {0.0050, 0.0050},
		}
		for i in 0 ..< 3 {
			add_lathe_clean(&m, {-0.120, cy + 0.012 + 0.005 * f32(i), 0.052}, cp[:], 36, scale_rgb(jade_c, 1.0 + 0.025 * f32(i)), true, true)
		}
		// Pass-3 Apex: Three tiny sculpted rolled tea leaves resting inside top nested celadon tasting cup!
		{
			O_lc := Vec3{-0.120, cy + 0.027, 0.052}
			leaf_c := Vec4{0.155, 0.242, 0.065, MAT_MATTE}
			mid_c  := Vec4{0.355, 0.410, 0.112, MAT_MATTE}
			for leaf_i in 0 ..< 3 {
				d_l := f32(leaf_i - 1)
				ctr_l := O_lc + Vec3{0, 0.00032, 0.00235 * d_l}
				yaw_l := 0.12 * d_l
				NI :: 11
				NJ :: 12
				lpos: [NI * NJ]Vec3
				lctr: [NI]Vec3
				lnrm: [NI * NJ]Vec3
				lcol: [NI * NJ]Vec4
				for i in 1 ..= NI {
					b := math.PI * f32(i) / 12.0
					x := 0.00335 * math.cos(b)
					y_c := 0.00048 * math.cos(b) * math.cos(b) + 0.00009 * math.sin(2.0 * b)
					lctr[i - 1] = ctr_l + rot_y({x, y_c, 0}, yaw_l)
					for j in 0 ..< NJ {
						a := math.TAU * f32(j) / f32(NJ)
						z := 0.00083 * math.sin(b) * math.cos(a)
						y := 0.00032 * math.sin(b) * math.sin(a) + y_c
						idx := (i - 1) * NJ + j
						lpos[idx] = ctr_l + rot_y({x, y, z}, yaw_l)
						c_v := (j == 3) ? mid_c : leaf_c
						if math.sin(a) < 0 { c_v = scale_rgb(c_v, 0.72) }
						lcol[idx] = c_v
					}
				}
				p_s := ctr_l + rot_y({ 0.00335, 0.00048, 0}, yaw_l)
				p_e := ctr_l + rot_y({-0.00335, 0.00048, 0}, yaw_l)
				for i in 0 ..< NI - 1 {
					for j in 0 ..< NJ {
						jn := (j + 1) % NJ
						i00 := i * NJ + j; i10 := i * NJ + jn
						i11 := (i + 1) * NJ + jn; i01 := (i + 1) * NJ + j
						ref := (lpos[i00] + lpos[i10] + lpos[i11] + lpos[i01]) * 0.25 - (lctr[i] + lctr[i + 1]) * 0.5
						c1 := vec3_cross((lpos[i10] - lpos[i00]) * 1000.0, (lpos[i11] - lpos[i00]) * 1000.0)
						if mesh_dot(c1, ref) < 0 { c1 = -c1 }
						c2 := vec3_cross((lpos[i11] - lpos[i00]) * 1000.0, (lpos[i01] - lpos[i00]) * 1000.0)
						if mesh_dot(c2, ref) < 0 { c2 = -c2 }
						lnrm[i00] += c1 + c2; lnrm[i10] += c1; lnrm[i11] += c1 + c2; lnrm[i01] += c2
					}
				}
				ps_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{p_s, rot_y({1, 0, 0}, yaw_l), leaf_c, {0, 0.5}})
				pe_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{p_e, rot_y({-1, 0, 0}, yaw_l), leaf_c, {1, 0.5}})
				l_start := u32(len(m.verts))
				for i in 0 ..< NI {
					for j in 0 ..< NJ {
						idx := i * NJ + j
						ref := norm_safe(lpos[idx] - lctr[i])
						append(&m.verts, Vertex3D{lpos[idx], norm_safe(lnrm[idx], ref), lcol[idx], {f32(i + 1) / 12.0, f32(j) / f32(NJ)}})
					}
				}
				for j in 0 ..< NJ {
					jn := (j + 1) % NJ
					append_tri_oriented_idx(&m, ps_i, l_start + u32(j), l_start + u32(jn))
				}
				for i in 0 ..< NI - 1 {
					r0 := l_start + u32(i * NJ)
					r1 := r0 + u32(NJ)
					for j in 0 ..< NJ {
						jn := (j + 1) % NJ
						append_tri_oriented_idx(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn))
						append_tri_oriented_idx(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j))
					}
				}
				last_r := l_start + u32((NI - 1) * NJ)
				for j in 0 ..< NJ {
					jn := (j + 1) % NJ
					append_tri_oriented_idx(&m, pe_i, last_r + u32(jn), last_r + u32(j))
				}
			}
		}
		jp := [18][2]f32{
			{0.0060, 0.0000}, {0.0075, 0.0000}, {0.0078, 0.0006}, {0.0078, 0.0020},
			{0.0140, 0.0030}, {0.0215, 0.0055}, {0.0270, 0.0095}, {0.0300, 0.0140},
			{0.0308, 0.0180}, {0.0302, 0.0215}, {0.0288, 0.0235}, {0.0278, 0.0238},
			{0.0270, 0.0230}, {0.0280, 0.0180}, {0.0270, 0.0130}, {0.0230, 0.0090},
			{0.0150, 0.0065}, {0.0070, 0.0060},
		}
		add_lathe_clean(&m, {+0.120, cy + 0.012, 0.052}, jp[:], 48, ash_c, true, true)
	}

	// 4. HERO STORY PROP #1 -- Xiao-He's Chipped Clay Cup on Creased Indigo Cloth ({+0.12, cy, +0.34})
	add_xiaohe_chipped_cup(&m, cy, ao_in, ao_out)

	// 5. HERO STORY PROP #2 -- Xiao-He's Pleated Folded Paper Crane ({-0.81, cy, -0.21})
	add_xiaohe_paper_crane(&m, cy, ao_in, ao_out)

	// 6. Open Thread-Bound Blue Silk *Analects* ({-0.68, cy, 0.02}) + NEW Lao Gu's Inkstone & Mountain Brush-Rest ({-0.70, cy, -0.22})
	add_open_analects(&m, cy, ao_in, ao_out)
	add_apex_yantai(&m, cy)

	// 7. 256-Seg 16-Lobe Celadon Canister, Rosewood Stopper & 25-Crossing Panzhang Knot ({+0.28, cy, 0.28})
	add_celadon_canister(&m, cy, ao_in, ao_out)

	// 7B. Pass-5 Singularity: "Six Gentlemen of Tea" (chadao liujunzi) Carved Rosewood & Celadon Tool Vase ({+0.356, cy, +0.172})!
	s3_add_chadao_liujunzi(&m, cy, ao_in, ao_out)

	// 8. Pu'er Tea Cake + Crinkled Parchment + Shards + Pick & Indigo Cloth + Scoop w/ 18 Curled Tea Leaves
	add_puer_cake_and_cloth_tools(&m, cy, ao_in, ao_out)

	// 9. Customer Stools (exact seat top y = 0.46, z = 1.45) & Tier 2/3 Ajar Bamboo Cake Steamer ({+0.66, cy, -0.34})
	add_stall_stool(&m, 0.0, wood, dark_w)
	if tier == .Handcart {
		add_stall_stool(&m, -0.95, wood, dark_w)
		add_stall_contact_rim(&m, {+0.66, cy + 0.002, -0.34}, 0.118, 0.118, 0, 0.015, ao_in, ao_out, false)
		add_bamboo_steamer_and_cakes(&m, {+0.66, cy, -0.34}, bamboo)
	} else if tier == .Mobile_Teahouse {
		add_stall_stool(&m, -0.95, wood, dark_w)
		add_stall_stool(&m,  0.95, wood, dark_w)
		add_stall_contact_rim(&m, {+0.66, cy + 0.002, -0.34}, 0.118, 0.118, 0, 0.015, ao_in, ao_out, false)
		add_bamboo_steamer_and_cakes(&m, {+0.66, cy, -0.34}, bamboo)
	}

	return m
}


// =========================================================================
// 5. HERO 48-SEGMENT POURING VESSELS (EXACT LOCKED SPOUT & HANDLE GRIP!)
// =========================================================================
// SPOUT terminates at EXACT {+0.192, 0.178, 0.0}
// HANDLE passes cleanly through EXACT {-0.168, 0.112, 0.0} for right-hand grip!
@(private="file")
add_vessel_spout_and_bore :: proc(
	m: ^Mesh_Data,
	body_col, lip_col, bore_col: Vec4,
	flare_lip: bool,
	bamboo_node: bool,
	node_hi, node_dk: Vec4,
	clay_taper := false,
) {
	SP_N  :: 48
	SIDES :: 28
	pts: [SP_N + 1]Vec3
	rads: [SP_N + 1]f32
	for i in 0 ..= SP_N {
		t := f32(i) / f32(SP_N)
		p := cubic_bezier({+0.094, 0.074, 0}, {+0.156, 0.072, 0}, {+0.144, 0.162, 0}, {+0.192, 0.178, 0}, t)
		if i == SP_N {
			p = {+0.192, 0.178, 0.0} // Exact locked spout tip!
		}
		r := 0.012 + 0.021 * (1.0 - t) * (1.0 - t)
		if flare_lip && t > 0.80 {
			h := (t - 0.80) / 0.20
			r += 0.0022 * h * h * (3.0 - 2.0 * h)
		}
		if bamboo_node {
			// Sculpted bamboo-node ridge at spout root (t = 1/3 -> i = 16!)
			d := abs(i - 16)
			if d <= 4 {
				muls := [5]f32{1.13, 1.09, 1.04, 0.97, 0.985}
				r *= muls[d]
			}
		}
		pts[i] = p
		rads[i] = r
	}

	start := u32(len(m.verts))
	for i in 0 ..= SP_N {
		tg: Vec3
		if i == 0 {
			tg = vec3_norm(pts[1] - pts[0])
		} else if i < SP_N {
			tg = vec3_norm(pts[i + 1] - pts[i - 1])
		} else {
			tg = vec3_norm({0.048, 0.016, 0.0})
		}
		U := Vec3{0, 0, 1}
		V := vec3_cross(tg, U)
		c := body_col
		if bamboo_node {
			d := abs(i - 16)
			if d <= 1 { c = node_hi }
			if d == 3 { c = node_dk }
		}
		for s in 0 ..< SIDES {
			a := math.TAU * f32(s) / f32(SIDES)
			rn := U * math.cos(a) + V * math.sin(a)
			append(&m.verts, Vertex3D{pts[i] + rn * rads[i], vec3_norm(rn), c, {f32(s) / f32(SIDES), f32(i) / f32(SP_N)}})
		}
	}
	st := u32(SIDES)
	for i in 0 ..< SP_N {
		r0 := start + u32(i) * st
		r1 := start + u32(i + 1) * st
		for s in 0 ..< SIDES {
			sn := (s + 1) % SIDES
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}

	// Crisp annular pouring lip & hollow recessed dark bore at exact {+0.192, 0.178, 0.0}
	tip := Vec3{+0.192, 0.178, 0.0}
	T := vec3_norm({0.048, 0.016, 0.0})
	U := Vec3{0, 0, 1}
	V := vec3_cross(T, U)
	r_out := rads[SP_N]
	r_in: f32 = 0.0088
	for s in 0 ..< SIDES {
		sn := (s + 1) % SIDES
		a0 := math.TAU * f32(s) / f32(SIDES)
		a1 := math.TAU * f32(sn) / f32(SIDES)
		d0 := U * math.cos(a0) + V * math.sin(a0)
		d1 := U * math.cos(a1) + V * math.sin(a1)
		o0 := tip + d0 * r_out
		o1 := tip + d1 * r_out
		i0 := tip + d0 * r_in - T * 0.0005
		i1 := tip + d1 * r_in - T * 0.0005
		emit_quad_oriented(m, o0, o1, i1, i0, T, lip_col)
		b0 := tip + d0 * (r_in * 0.92) - T * 0.012
		b1 := tip + d1 * (r_in * 0.92) - T * 0.012
		if clay_taper {
			// Pass-3 Apex: 5-ring tapered bronze-to-bore inner funnel for .Clay_Kettle!
			tp := [5][2]f32{{0.0088, 0.0005}, {0.00860, 0.0012}, {0.00830, 0.0028}, {0.00815, 0.0050}, {0.008096, 0.0120}}
			for bi in 0 ..< 4 {
				p0 := (bi == 0) ? i0 : (tip + d0 * tp[bi][0] - T * tp[bi][1])
				p1 := (bi == 0) ? i1 : (tip + d1 * tp[bi][0] - T * tp[bi][1])
				q0 := (bi == 3) ? b0 : (tip + d0 * tp[bi + 1][0] - T * tp[bi + 1][1])
				q1 := (bi == 3) ? b1 : (tip + d1 * tp[bi + 1][0] - T * tp[bi + 1][1])
				emit_quad_oriented(m, p0, p1, q1, q0, -(d0 + d1), (bi == 0) ? lip_col : bore_col)
			}
		} else {
			emit_quad_oriented(m, i0, i1, b1, b0, -(d0 + d1), bore_col)
		}
		emit_tri_oriented(m, tip - T * 0.012, b0, b1, T, bore_col)
	}
}

// Guaranteed right-hand grip handle passing through EXACT {-0.168, 0.112, 0.0} at i = 24!
@(private="file")
add_vessel_handle :: proc(
	m: ^Mesh_Data,
	body_col: Vec4,
	bamboo_nodes: bool,
	node_hi, node_dk: Vec4,
	gilt_collars: bool,
	gold_col: Vec4,
) {
	H_N   :: 48 // 24 upper + 24 lower joined at EXACT i=24 -> {-0.168, 0.112, 0.0}!
	SIDES :: 28
	pts: [H_N + 1]Vec3
	rads: [H_N + 1]f32
	for i in 0 ..= H_N {
		p: Vec3
		if i <= 24 {
			u := f32(i) / 24.0
			p = cubic_bezier({-0.092, 0.156, 0}, {-0.136, 0.172, 0}, {-0.168, 0.154, 0}, {-0.168, 0.112, 0}, u)
		} else {
			u := f32(i - 24) / 24.0
			p = cubic_bezier({-0.168, 0.112, 0}, {-0.168, 0.070, 0}, {-0.145, 0.043, 0}, {-0.090, 0.050, 0}, u)
		}
		if i == 24 {
			p = {-0.168, 0.112, 0.0} // Exact locked right-hand FP grip point!
		}
		t := f32(i) / f32(H_N)
		r := 0.0125 + 0.0038 * (2.0 * t - 1.0) * (2.0 * t - 1.0)
		if bamboo_nodes {
			d := min(abs(i - 10), abs(i - 38))
			if d <= 4 {
				muls := [5]f32{1.13, 1.09, 1.04, 0.97, 0.985}
				r *= muls[d]
			}
		}
		pts[i] = p
		rads[i] = r
	}

	start := u32(len(m.verts))
	for i in 0 ..= H_N {
		tg: Vec3
		if i == 0 {
			tg = vec3_norm(pts[1] - pts[0])
		} else if i < H_N {
			tg = vec3_norm(pts[i + 1] - pts[i - 1])
		} else {
			tg = vec3_norm(pts[H_N] - pts[H_N - 1])
		}
		U := Vec3{0, 0, 1}
		V := vec3_cross(tg, U)
		c := body_col
		if bamboo_nodes {
			d := min(abs(i - 10), abs(i - 38))
			if d <= 1 { c = node_hi }
			if d == 3 { c = node_dk }
		}
		for s in 0 ..< SIDES {
			a := math.TAU * f32(s) / f32(SIDES)
			ca, sa := math.cos(a), math.sin(a)
			pos := pts[i] + U * (rads[i] * 0.86 * ca) + V * (rads[i] * sa)
			nrm := vec3_norm(U * (ca / 0.86) + V * sa)
			append(&m.verts, Vertex3D{pos, nrm, c, {f32(s) / f32(SIDES), f32(i) / f32(H_N)}})
		}
	}
	st := u32(SIDES)
	for i in 0 ..< H_N {
		r0 := start + u32(i) * st
		r1 := start + u32(i + 1) * st
		for s in 0 ..< SIDES {
			sn := (s + 1) % SIDES
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}

	if gilt_collars {
		for idx in ([2]int{6, 42}) {
			tg := vec3_norm(pts[idx + 1] - pts[idx - 1])
			add_cylinder_between(m, pts[idx] - tg * 0.0025, pts[idx] + tg * 0.0025, rads[idx] * 1.07, rads[idx] * 1.07, 24, gold_col)
		}
	}
}

build_teapot_mesh :: proc(vessel: Vessel_Tier) -> Mesh_Data {
	m: Mesh_Data
	v_caps := [3]int{72000, 86000, 96000}
	cap_v := v_caps[clamp(int(vessel), 0, 2)]
	reserve(&m.verts, cap_v)
	reserve(&m.indices, cap_v * 6)
	gold := Vec4{0.82, 0.61, 0.25, MAT_GLAZED}
	bore := Vec4{0.07, 0.045, 0.038, MAT_MATTE}

	switch vessel {
	case .Clay_Kettle:
		// Pass-5 Singularity 96-segment hand-thrown stoneware kettle (~63k verts): 193-ring cubic Hermite potter's
		// spiral throwing rings, 192 elliptical iron inclusion specks, fire-blackened soot base gradient, pinched
		// bronze pouring lip, 32-turn oblique knotted rattan handle wrap + closed 192x10 trefoil rattan knot,
		// 3-strand braided hemp lid-retainer lanyard, burnished bronze collar & exact locked spout/handle!
		clay   := Vec4{0.285, 0.210, 0.165, MAT_MATTE}
		soot_c := Vec4{0.062, 0.045, 0.036, MAT_MATTE}
		foot_c := Vec4{0.078, 0.056, 0.043, MAT_MATTE}
		bronze := Vec4{0.365, 0.242, 0.132, MAT_GLAZED}
		SEGS  :: 96
		RINGS :: 193

		foot_p := [4][2]f32{{0.062, 0.000}, {0.067, 0.0015}, {0.070, 0.004}, {0.072, 0.005}}
		add_lathe_clean(&m, {0, 0, 0}, foot_p[:], SEGS, foot_c, true, false)

		knots := [8][2]f32{
			{0.072, 0.005}, {0.084, 0.016}, {0.114, 0.044}, {0.125, 0.082},
			{0.121, 0.122}, {0.104, 0.156}, {0.078, 0.178}, {0.064, 0.186},
		}
		bgrid := make([]Vec3, RINGS * SEGS)
		bnrm  := make([]Vec3, RINGS * SEGS)
		defer delete(bgrid)
		defer delete(bnrm)
		for ri in 0 ..< RINGS {
			u := f32(ri) / f32(RINGS - 1)
			ft := u * f32(len(knots) - 1)
			k0 := min(int(ft), len(knots) - 2)
			t := ft - f32(k0)
			a0, a1 := knots[max(k0 - 1, 0)], knots[k0]
			a2, a3 := knots[k0 + 1], knots[min(k0 + 2, 7)]
			h := 0.5 * t * (1.0 - t)
			r_base := lerp_f32(a1[0], a2[0], t * t * (3.0 - 2.0 * t)) + h * ((1.0 - t) * (a2[0] - a0[0]) - t * (a3[0] - a1[0]))
			y := lerp_f32(a1[1], a2[1], t * t * (3.0 - 2.0 * t)) + h * ((1.0 - t) * (a2[1] - a0[1]) - t * (a3[1] - a1[1]))
			w_sp := math.sin(math.PI * u)
			rib := 0.00038 * w_sp * w_sp * math.sin(16.0 * math.PI * u)
			for s in 0 ..< SEGS {
				a := math.TAU * f32(s) / f32(SEGS)
				ph := math.TAU * 22.0 * u - a + 0.19 * math.sin(3.0 * a + 7.0 * u)
				r := r_base + rib * (1.0 + 0.18 * math.sin(3.0 * a)) + w_sp * w_sp * (0.000155 * math.sin(ph) + 0.000038 * math.sin(2.0 * ph))
				bgrid[ri * SEGS + s] = {math.cos(a) * r, y, math.sin(a) * r}
			}
		}
		bstart := u32(len(m.verts))
		for ri in 0 ..< RINGS {
			r_lo, r_hi := max(ri - 1, 0), min(ri + 1, RINGS - 1)
			u := f32(ri) / f32(RINGS - 1)
			w_sp := math.sin(math.PI * u)
			sh := 0.96 + 0.045 * math.sin(16.0 * math.PI * u)
			for s in 0 ..< SEGS {
				sp, sn := (s + SEGS - 1) % SEGS, (s + 1) % SEGS
				pos := bgrid[ri * SEGS + s]
				dp_y := bgrid[r_hi * SEGS + s] - bgrid[r_lo * SEGS + s]
				dp_a := bgrid[ri * SEGS + sn] - bgrid[ri * SEGS + sp]
				n := norm_safe(vec3_cross(dp_y * 1000.0, dp_a * 1000.0))
				if mesh_dot(n, {pos.x, 0, pos.z}) < 0 { n = -n }
				bnrm[ri * SEGS + s] = n
				hf := u32(ri * SEGS + s + 1)
				hf = (hf ~ (hf >> 16)) * u32(0x7feb352d)
				hf = (hf ~ (hf >> 15)) * u32(0x846ca68b)
				hf = hf ~ (hf >> 16)
				qf := f32(hf & 255) / 255.0
				tone := 1.0 + 0.026 * (qf - 0.5)
				if (hf & 1023) < 24 {
					tone *= 0.93
				} else if (hf & 1023) > 1007 {
					tone *= 1.055
				}
				a_s := math.TAU * f32(s) / f32(SEGS)
				ph := math.TAU * 22.0 * u - a_s + 0.19 * math.sin(3.0 * a_s + 7.0 * u)
				col := scale_rgb(clay, sh * tone * (1.0 + 0.035 * w_sp * w_sp * math.cos(ph)))
				// Fire-blackened soot base gradient along lower clay kettle belly!
				h_soot := 0.031 + 0.004 * math.sin(5.0 * a_s) + 0.002 * math.sin(11.0 * a_s)
				w_s := clamp((h_soot - pos.y) / 0.022, f32(0.0), f32(1.0))
				w_s = w_s * w_s * (3.0 - 2.0 * w_s)
				col = tint_rgb(col, soot_c, 0.88 * w_s)
				append(&m.verts, Vertex3D{pos, n, col, {f32(s) / f32(SEGS), u}})
			}
		}
		st := u32(SEGS)
		for ri in 0 ..< RINGS - 1 {
			r0 := bstart + u32(ri) * st
			r1 := bstart + u32(ri + 1) * st
			for s in 0 ..< SEGS {
				sn := (s + 1) % SEGS
				append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
			}
		}
		// Pass-5 Singularity: 192 deterministic elliptical iron inclusion specks (31V/50T each)!
		{
			iron := Vec4{0.105, 0.058, 0.035, MAT_MATTE}
			for k in 0 ..< 192 {
				ri := 30 + (73 * k) % 137
				s  := (37 * k + 11 * (k / 96)) % SEGS
				P  := bgrid[ri * SEGS + s]
				N  := bnrm[ri * SEGS + s]
				U  := norm_safe(Vec3{-P.z, 0, P.x}, Vec3{1, 0, 0})
				V  := norm_safe(vec3_cross(N, U), Vec3{0, 1, 0})
				A  := f32(0.00034) + f32(0.000055) * f32(k % 7)
				B  := A * (f32(0.54) + f32(0.055) * f32(k % 5))
				c_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{P + N * f32(0.000145), N, iron, {0.5, 0.5}})
				for j in 1 ..= 3 {
					qf := f32(j) / 3.0
					for i in 0 ..< 10 {
						ba := math.TAU * f32(i) / 10.0
						cb, sb := math.cos(ba), math.sin(ba)
						Q := P + (U * (A * cb) + V * (B * sb)) * qf + N * (f32(0.000145) - f32(0.000225) * qf * qf)
						Qn := norm_safe(N + (U * (cb / A) + V * (sb / B)) * (f32(0.00045) * qf), N)
						if mesh_dot(Qn, N) < 0 { Qn = -Qn }
						append(&m.verts, Vertex3D{Q, Qn, iron, {0.5 + 0.5 * qf * cb, 0.5 + 0.5 * qf * sb}})
					}
				}
				r1 := c_idx + 1
				for i in 0 ..< 10 {
					inext := (i + 1) % 10
					append_tri_oriented_idx(&m, c_idx, r1 + u32(i), r1 + u32(inext))
				}
				for j in 0 ..< 2 {
					ra := c_idx + 1 + u32(j * 10)
					rb := ra + 10
					for i in 0 ..< 10 {
						inext := (i + 1) % 10
						append_tri_oriented_idx(&m, ra + u32(i), rb + u32(i), rb + u32(inext))
						append_tri_oriented_idx(&m, ra + u32(i), rb + u32(inext), ra + u32(inext))
					}
				}
			}
		}

		// Burnished bronze collar (96-seg), sunken bronze lid gallery, 96x12 gold neck bead!
		cp := [13][2]f32{
			{0.064, 0.186}, {0.0648, 0.187}, {0.066, 0.191}, {0.0698, 0.196},
			{0.071, 0.199}, {0.0705, 0.200}, {0.069, 0.2015}, {0.0687, 0.2021},
			{0.0682, 0.2030}, {0.0674, 0.2035}, {0.0658, 0.2035}, {0.0648, 0.2028}, {0.064, 0.2015},
		}
		add_lathe_clean(&m, {}, cp[:], SEGS, bronze, false, false)
		add_torus_y(&m, {0, 0.188, 0}, 0.0652, 0.0018, 96, 12, gold)
		gp := [5][2]f32{{0.064, 0.2015}, {0.062, 0.2005}, {0.0608, 0.198}, {0.0608, 0.193}, {0.058, 0.193}}
		add_lathe_clean(&m, {}, gp[:], SEGS, scale_rgb(bronze, 0.72), false, false)
		lp := [10][2]f32{{0.058, 0.193}, {0.0565, 0.195}, {0.054, 0.196}, {0.051, 0.1964}, {0.047, 0.198}, {0.042, 0.201}, {0.036, 0.2055}, {0.028, 0.2105}, {0.020, 0.2145}, {0.014, 0.216}}
		add_lathe_clean(&m, {}, lp[:], SEGS, clay, false, false)
		fp := [11][2]f32{{0.014, 0.216}, {0.011, 0.219}, {0.010, 0.223}, {0.012, 0.226}, {0.019, 0.231}, {0.023, 0.238}, {0.022, 0.245}, {0.016, 0.252}, {0.009, 0.256}, {0.0038, 0.258}, {0.0022, 0.258}}
		add_lathe_clean(&m, {}, fp[:], SEGS, gold, false, false)
		vp := [3][2]f32{{0.0022, 0.258}, {0.0016, 0.2574}, {0.0016, 0.241}}
		add_lathe_clean(&m, {}, vp[:], SEGS, bore, true, false)

		// Flared pouring lip spout (tapered bore!) + Pass-4 Zenith 192x16 Pinched Bronze Pouring Lip!
		add_vessel_spout_and_bore(&m, clay, bronze, bore, true, false, clay, clay, true)
		{
			LN :: 192; LS :: 16
			T_l := vec3_norm({0.048, 0.016, 0.0})
			U_l := Vec3{0, 0, 1}
			V_l := vec3_cross(T_l, U_l)
			O_l := Vec3{0.192, 0.178, 0.0}
			lpos := make([]Vec3, LN * LS)
			lref := make([]Vec3, LN * LS)
			lcol := make([]Vec4, LN * LS)
			defer delete(lpos)
			defer delete(lref)
			defer delete(lcol)
			for i in 0 ..< LN {
				a := math.TAU * f32(i) / f32(LN)
				sa := math.sin(a)
				D_l := U_l * math.cos(a) + V_l * sa
				p_p := math.pow(max(f32(0.0), -sa), f32(6.0))
				R_l := 0.00965 + 0.00042 * p_p - 0.00016 * math.cos(2.0 * a)
				for j in 0 ..< LS {
					b := math.TAU * f32(j) / f32(LS)
					cb, sb := math.cos(b), math.sin(b)
					idx := i * LS + j
					lpos[idx] = O_l + D_l * (R_l + 0.00043 * cb) + T_l * (-0.00012 + 0.00036 * sb + 0.00028 * p_p)
					lref[idx] = norm_safe(D_l * cb + T_l * sb)
					lcol[idx] = scale_rgb(bronze, 0.96 + 0.12 * p_p)
				}
			}
			z3_add_wrapped_grid(&m, LS, LN, lpos, lref, lcol, true, true)
		}

		// Locked right-hand handle, 32-turn knotted rattan wrap + trefoil knot, thumb-rest spur & braided hemp lanyard!
		add_vessel_handle(&m, bronze, false, bronze, bronze, false, gold)
		// Pass-5 Singularity: 32-Turn Oblique Rattan Handle Wrap (640x12) + Closed 192x10 Trefoil Rattan Knot!
		{
			ck_handle_eval :: proc(h: f32) -> (c, tg: Vec3, rad: f32) {
				p0, p1, p2, p3: Vec3
				u: f32
				if h <= 24.0 {
					u = h / 24.0
					p0 = {-0.092, 0.156, 0}; p1 = {-0.136, 0.172, 0}; p2 = {-0.168, 0.154, 0}; p3 = {-0.168, 0.112, 0}
				} else {
					u = (h - 24.0) / 24.0
					p0 = {-0.168, 0.112, 0}; p1 = {-0.168, 0.070, 0}; p2 = {-0.145, 0.043, 0}; p3 = {-0.090, 0.050, 0}
				}
				c = cubic_bezier(p0, p1, p2, p3, u)
				om := 1.0 - u
				dp := (p1 - p0) * (3.0 * om * om) + (p2 - p1) * (6.0 * om * u) + (p3 - p2) * (3.0 * u * u)
				tg = norm_safe(dp, {0, -1, 0})
				s_t := h / 24.0 - 1.0
				rad = 0.0125 + 0.0038 * s_t * s_t
				return
			}
			rattan := Vec4{0.475, 0.289, 0.135, MAT_MATTE}
			U_h := Vec3{0, 0, 1}
			WN :: 640; WS :: 12
			L_w := make([]Vec3, WN + 1)
			D_w := make([]Vec3, WN + 1)
			defer delete(L_w); defer delete(D_w)
			for i in 0 ..= WN {
				t := f32(i) / f32(WN)
				h := 15.0 + 18.0 * t
				C, T_h, R := ck_handle_eval(h)
				V_h := norm_safe(vec3_cross(T_h, U_h), {-1, 0, 0})
				ang := 32.0 * math.TAU * t
				ca, sa := math.cos(ang), math.sin(ang)
				bury := 0.0016 * (1.0 - clamp(f32(min(i, WN - i)) / 8.0, f32(0.0), f32(1.0)))
				off_u := R * 0.86 + 0.00022 - bury
				off_v := R + 0.00022 - bury
				L_w[i] = C + U_h * (off_u * ca) + V_h * (off_v * sa)
				D_w[i] = norm_safe(U_h * (ca / 0.86) + V_h * sa, U_h)
			}
			wpos := make([]Vec3, (WN + 1) * WS)
			wref := make([]Vec3, (WN + 1) * WS)
			wcol := make([]Vec4, (WN + 1) * WS)
			defer delete(wpos); defer delete(wref); defer delete(wcol)
			for i in 0 ..= WN {
				t := f32(i) / f32(WN)
				W := norm_safe((L_w[min(i + 1, WN)] - L_w[max(i - 1, 0)]) * 1000.0, {0, -1, 0})
				E := norm_safe(vec3_cross(W, D_w[i]), {0, 1, 0})
				F := norm_safe(vec3_cross(E, W), D_w[i])
				for j in 0 ..< WS {
					b := math.TAU * f32(j) / f32(WS)
					cb, sb := math.cos(b), math.sin(b)
					idx := i * WS + j
					wpos[idx] = L_w[i] + F * (0.00102 * cb) + E * (0.00129 * sb)
					wref[idx] = norm_safe(F * cb + E * sb, F)
					wcol[idx] = scale_rgb(rattan, 0.94 + 0.06 * math.cos(3.0 * b + math.TAU * t))
				}
			}
			z3_add_wrapped_grid(&m, WS, WN, wpos, wref, wcol, true, false)

			// Closed 192x10 trefoil rattan knot seated at h = 18.0
			KN :: 192; KS :: 10
			C_k, T_k, R_k := ck_handle_eval(18.0)
			V_k := norm_safe(vec3_cross(T_k, U_h), {-1, 0, 0})
			K_ctr := C_k + U_h * (R_k * 0.86 + 0.00185)
			L_k := make([]Vec3, KN)
			defer delete(L_k)
			for i in 0 ..< KN {
				pa := math.TAU * f32(i) / f32(KN)
				L_k[i] = K_ctr + (T_k * (math.sin(pa) + 2.0 * math.sin(2.0 * pa)) + V_k * (math.cos(pa) - 2.0 * math.cos(2.0 * pa))) * f32(0.00165) - U_h * (f32(0.00095) * math.sin(3.0 * pa))
			}
			kpos := make([]Vec3, KN * KS)
			kref := make([]Vec3, KN * KS)
			kcol := make([]Vec4, KN * KS)
			defer delete(kpos); defer delete(kref); defer delete(kcol)
			knot_c := scale_rgb(rattan, 0.82)
			for i in 0 ..< KN {
				W := norm_safe((L_k[(i + 1) % KN] - L_k[(i + KN - 1) % KN]) * 1000.0, T_k)
				E := norm_safe(vec3_cross(W, U_h), V_k)
				F := norm_safe(vec3_cross(E, W), U_h)
				for j in 0 ..< KS {
					b := math.TAU * f32(j) / f32(KS)
					cb, sb := math.cos(b), math.sin(b)
					rn := norm_safe(F * cb + E * sb, F)
					idx := i * KS + j
					kpos[idx] = L_k[i] + rn * f32(0.00072)
					kref[idx] = rn
					kcol[idx] = knot_c
				}
			}
			z3_add_wrapped_grid(&m, KS, KN, kpos, kref, kcol, true, true)
		}
		{
			TS :: 24
			sp_rings := [6][4]f32{
				{-0.1360, 0.1650, 0.0100, 0.0080},
				{-0.1370, 0.1690, 0.0120, 0.0090},
				{-0.1390, 0.1730, 0.0130, 0.0095},
				{-0.1410, 0.1760, 0.0125, 0.0090},
				{-0.1420, 0.1780, 0.0115, 0.0085},
				{-0.1420, 0.1790, 0.0100, 0.0075},
			}
			spos: [6 * TS]Vec3
			for i in 0 ..< 6 {
				cx, y, rx, rz := sp_rings[i][0], sp_rings[i][1], sp_rings[i][2], sp_rings[i][3]
				for s in 0 ..< TS {
					a := math.TAU * f32(s) / f32(TS)
					spos[i * TS + s] = {cx + rx * math.cos(a), y, rz * math.sin(a)}
				}
			}
			sstart := u32(len(m.verts))
			spur_c := scale_rgb(clay, 1.08)
			for i in 0 ..< 6 {
				i0, i1 := max(i - 1, 0), min(i + 1, 5)
				rx, rz := sp_rings[i][2], sp_rings[i][3]
				for s in 0 ..< TS {
					sp, sn := (s + TS - 1) % TS, (s + 1) % TS
					a := math.TAU * f32(s) / f32(TS)
					dp_r := (spos[i1 * TS + s] - spos[i0 * TS + s]) * 1000.0
					dp_a := (spos[i * TS + sn] - spos[i * TS + sp]) * 1000.0
					ref := Vec3{math.cos(a) / rx, 0, math.sin(a) / rz}
					n := norm_safe(vec3_cross(dp_r, dp_a), norm_safe(ref))
					if mesh_dot(n, ref) < 0 { n = -n }
					append(&m.verts, Vertex3D{spos[i * TS + s], n, spur_c, {f32(s) / f32(TS), f32(i) / 5.0}})
				}
			}
			for i in 0 ..< 5 {
				r0 := sstart + u32(i * TS)
				r1 := r0 + u32(TS)
				for s in 0 ..< TS {
					sn := (s + 1) % TS
					append_tri_oriented_idx(&m, r0 + u32(s), r1 + u32(s), r1 + u32(sn))
					append_tri_oriented_idx(&m, r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
				}
			}
			cap_c := scale_rgb(clay, 1.14)
			tc := u32(len(m.verts))
			append(&m.verts, Vertex3D{{-0.142, 0.179, 0}, {0, 1, 0}, cap_c, {0.5, 0.5}})
			trim := u32(len(m.verts))
			for s in 0 ..< TS {
				append(&m.verts, Vertex3D{spos[5 * TS + s], {0, 1, 0}, cap_c, {0.5, 0.5}})
			}
			for s in 0 ..< TS {
				sn := (s + 1) % TS
				append_tri_oriented_idx(&m, tc, trim + u32(sn), trim + u32(s))
			}
		}
		// Pass-4 Zenith: 3-Strand Braided Hemp Lid-Retainer Lanyard (320 spans x 10 sides x 3 strands)!
		{
			hemp := Vec4{0.490, 0.342, 0.175, MAT_MATTE}
			A_l := Vec3{-0.010, 0.223, 0.0}
			B_l := Vec3{-0.051, 0.239, 0.0}
			C_l := Vec3{-0.109, 0.194, 0.0}
			D_l := Vec3{-0.142, 0.176, 0.0}
			Z_v := Vec3{0, 0, 1}
			BN :: 320
			q_pts := make([]Vec3, BN + 1, context.temp_allocator)
			for i in 0 ..= BN {
				q_pts[i] = cubic_bezier(A_l, B_l, C_l, D_l, f32(i) / f32(BN))
			}
			spts := make([]Vec3, BN + 1, context.temp_allocator)
			srad := make([]f32,  BN + 1, context.temp_allocator)
			for k in 0 ..< 3 {
				for i in 0 ..= BN {
					t := f32(i) / f32(BN)
					i0, i1 := max(i - 1, 0), min(i + 1, BN)
					F := norm_safe((q_pts[i1] - q_pts[i0]) * 1000.0, {-1, 0, 0})
					W := vec3_cross(F, Z_v)
					ph := math.TAU * (17.0 * t + f32(k) / 3.0)
					spts[i] = q_pts[i] + (Z_v * math.cos(ph) + W * math.sin(ph)) * 0.00086
					srad[i] = 0.00076
				}
				add_tube_apex(&m, spts, srad, 10, scale_rgb(hemp, 1.0 - 0.075 * f32(k)), false, false, false)
			}
		}

	case .Yixing_Pot:
		// MUSEUM-HEIRLOOM PASS-5 SINGULARITY YIXING ZISHA TEAPOT (~78k verts, hero center-right of 03 & 18!):
		// 144-seg 6x monotone cubic Hermite chestnut-burnished belly, high-contrast deeply-carved 288x32 bamboo twigs
		// & twin 192x32 fluttering bamboo leaves (warm honey-chestnut relief against deep seasoned dark-umber grooves!),
		// 48x48 potter's chop, flush lid + recessed vent, 96x36 3-node `qiaoniu`, 96x40 bamboo handle & spout!
		zisha    := Vec4{0.375, 0.165, 0.125, MAT_MATTE}
		zisha_hi := Vec4{0.445, 0.205, 0.152, MAT_MATTE}
		zisha_dk := Vec4{0.225, 0.090, 0.072, MAT_MATTE}
		satin    := Vec4{0.315, 0.138, 0.105, MAT_GLAZED}
		SEGS :: 144

		yx_sculpt :: proc(m: ^Mesh_Data, p: [][2]f32, body: bool, clay, hi, dk: Vec4) {
			yx_g   :: proc(x: f32) -> f32 { return math.exp(-x * x) }
			yx_sat :: proc(x: f32) -> f32 { return clamp(x, f32(0.0), f32(1.0)) }
			q: [85][2]f32
			n := z3_monotone_hermite_profile(p, 6, q[:])
			if n <= 0 { return }
			base := len(m.verts)
			add_lathe_clean(m, {0, 0, 0}, q[:n + 1], SEGS, clay, body, false)
			rings := (q[n][0] <= 1e-5) ? n : (n + 1)

			if body {
				// Warm burnished chestnut-clay belly highlight gradient + subtle foot seasoning!
				for j in 0 ..< rings {
					for s in 0 ..< SEGS {
						v := &m.verts[base + j * SEGS + s]
						y := v.pos.y
						a := math.TAU * f32(s) / f32(SEGS)
						dy_b := (y - 0.112) / 0.046
						burn := clamp(0.34 * math.exp(-dy_b * dy_b) + 0.065 * (1.0 + math.cos(3.0 * a + 31.0 * y)), f32(0.0), f32(1.0))
						ft_sh := 0.88 + 0.12 * clamp(y / 0.026, f32(0.0), f32(1.0))
						v.color = scale_rgb(tint_rgb(clay, hi, burn), ft_sh)
					}
				}
			} else {
				// Recessed flush steam vent dimple on Zisha lid + dark seasoned patina shading!
				for j in 1 ..< rings - 1 {
					for s in 0 ..< SEGS {
						v := &m.verts[base + j * SEGS + s]
						x, z := v.pos.x, v.pos.z
						d := max(f32(0.0), 1.0 - (x * x + (z - 0.042) * (z - 0.042)) / 0.000028)
						if d > 0 {
							v.pos.y -= 0.0032 * d * d
							v.color = tint_rgb(clay, dk, d)
						}
					}
				}
			}
			for j in 1 ..< rings - 1 {
				i := base + j * SEGS
				for s in 0 ..< SEGS {
					v := &m.verts[i + s]
					nrm := norm_safe(vec3_cross((m.verts[i + s + SEGS].pos - m.verts[i + s - SEGS].pos) * 1000.0, (m.verts[i + (s + 1) % SEGS].pos - m.verts[i + (s + SEGS - 1) % SEGS].pos) * 1000.0), v.normal)
					if mesh_dot(nrm, v.normal) < 0 { nrm = -nrm }
					v.normal = nrm
				}
			}

			// Pass-5 Singularity High-Contrast 288x32 carved bamboo twigs, twin 192x32 fluttering bamboo leaves & 48x48 chop!
			if body {
				honey := Vec4{0.665, 0.345, 0.168, MAT_MATTE}
				chest := Vec4{0.505, 0.228, 0.120, MAT_MATTE}
				umber := Vec4{0.128, 0.046, 0.028, MAT_MATTE}
				sample_r :: proc(q: ^[85][2]f32, n: int, y: f32) -> f32 {
					for j in 0 ..< n {
						if y >= q[j][1] && y <= q[j + 1][1] {
							dy := q[j + 1][1] - q[j][1]
							t := (dy > 1e-6) ? clamp((y - q[j][1]) / dy, f32(0.0), f32(1.0)) : f32(0.0)
							return lerp_f32(q[j][0], q[j + 1][0], t)
						}
					}
					return (y < q[0][1]) ? q[0][0] : q[n][0]
				}

				for s_sh in ([2]f32{-1.0, 1.0}) {
					// 1. High-contrast deeply-carved bamboo twig (288 x 32 spans, honey-chestnut nodes over umber grooves!)
					{
						TU :: 288; TV :: 32
						cnt := (TU + 1) * (TV + 1)
						gpos := make([]Vec3, cnt)
						gref := make([]Vec3, cnt)
						gcol := make([]Vec4, cnt)
						defer delete(gpos)
						defer delete(gref)
						defer delete(gcol)
						for j in 0 ..= TV {
							w := 2.0 * f32(j) / f32(TV) - 1.0
							F := 1.0 - w * w
							K := yx_g((w - 0.16) / 0.32)
							S := yx_g((abs(w) - 0.72) / 0.115)
							tc_base := tint_rgb(umber, chest, yx_sat(1.22 * F))
							for i in 0 ..= TU {
								t := f32(i) / f32(TU)
								L := max(f32(0.0), math.sin(math.PI * t))
								u := -0.735 + 1.470 * t
								h := min(abs(t - 0.3125), abs(t - 0.6875))
								B := yx_g(h / 0.0155)
								R := yx_g((h - 0.024) / 0.007)
								E := yx_sat(24.0 * min(t, 1.0 - t))
								E = E * E * (3.0 - 2.0 * E)
								a := (s_sh > 0) ? u : (math.PI - u)
								y := 0.1315 + 0.016 * t + 0.0024 * L + 0.00285 * w * (1.0 + 0.24 * B)
								d := -0.00042 + E * F * (0.00312 + 0.00118 * B + 0.00026 * K - 0.00078 * R - 0.00038 * S)
								r := sample_r(&q, n, y) + d
								idx := j * (TU + 1) + i
								gpos[idx] = {r * math.sin(a), y, r * math.cos(a)}
								gref[idx] = {math.sin(a), 0, math.cos(a)}
								tc := tint_rgb(tc_base, honey, yx_sat(0.74 * B + 0.40 * K) * F)
								gcol[idx] = tint_rgb(tc, umber, yx_sat(0.88 * R + 0.67 * S + 0.22 * max(f32(0.0), -w)))
							}
						}
						z3_add_conformal_grid(m, TU, TV, gpos, gref, gcol)
					}
					// 2. Twin high-contrast fluttering lanceolate bamboo leaves per shoulder (192 x 32 spans each!)
					for lf in 0 ..< 2 {
						LU :: 192; LV :: 32
						cnt := (LU + 1) * (LV + 1)
						gpos := make([]Vec3, cnt)
						gref := make([]Vec3, cnt)
						gcol := make([]Vec4, cnt)
						defer delete(gpos)
						defer delete(gref)
						defer delete(gcol)
						for j in 0 ..= LV {
							w := 2.0 * f32(j) / f32(LV) - 1.0
							F := 1.0 - w * w
							vn := yx_g(w / 0.135)
							crease := yx_g((abs(w) - 0.225) / 0.085)
							lc_base := tint_rgb(umber, chest, yx_sat(1.16 * F))
							for i in 0 ..= LU {
								t := f32(i) / f32(LU)
								L := max(f32(0.0), math.sin(math.PI * t))
								u := (lf == 0) ? (-0.275 + 0.405 * t) : (0.275 - 0.335 * t)
								yc := (lf == 0) ? (0.1365 + 0.017 * t + 0.0085 * L) : (0.1430 + 0.0175 * t + 0.0060 * L)
								W := 0.00038 + 0.00415 * L * (1.18 - 0.36 * t)
								y := yc + w * W
								a := (s_sh > 0) ? u : (math.PI - u)
								flutter := math.sin(3.0 * math.PI * t)
								rib := yx_g(math.sin(math.PI * (7.0 * t - 0.72 * abs(w))) / 0.34) * (1.0 - vn)
								d := -0.00042 + L * F * (0.00348 + 0.00112 * vn - 0.00048 * crease + 0.00016 * rib + 0.00054 * w * flutter)
								r := sample_r(&q, n, y) + d
								idx := j * (LU + 1) + i
								gpos[idx] = {r * math.sin(a), y, r * math.cos(a)}
								gref[idx] = {math.sin(a), 0, math.cos(a)}
								lc := tint_rgb(lc_base, honey, yx_sat(0.85 * vn + 0.29 * F + 0.15 * rib) * L)
								gcol[idx] = tint_rgb(lc, umber, yx_sat(0.72 * crease + 0.32 * (1.0 - F) + 0.14 * max(f32(0.0), -w * flutter)))
							}
						}
						z3_add_conformal_grid(m, LU, LV, gpos, gref, gcol)
					}
				}
				// 3. Raised Potter's Square Chop Seal (`yinzhang`, 48 x 48 conformal grid)!
				{
					YU :: 48; YV :: 48
					cnt := (YU + 1) * (YV + 1)
					gpos := make([]Vec3, cnt)
					gref := make([]Vec3, cnt)
					gcol := make([]Vec4, cnt)
					defer delete(gpos)
					defer delete(gref)
					defer delete(gcol)
					glyph := [5][4]f32{{9, 9, 9, 23}, {9, 23, 22, 23}, {16, 9, 16, 23}, {9, 16, 22, 16}, {22, 9, 22, 16}}
					for j in 0 ..= YV {
						qv := (f32(j) - 24.0) * 0.00025
						y := 0.144 + qv
						r_base := sample_r(&q, n, y)
						gy := f32(j) * (2.0 / 3.0)
						for i in 0 ..= YU {
							pv := (f32(i) - 24.0) * 0.00025
							a := -1.235 + pv / 0.108
							e := max(abs(pv), abs(qv))
							H := clamp((0.006 - e) / 0.00075, f32(0.0), f32(1.0))
							frame := clamp((e - 0.004125) / 0.00075, f32(0.0), f32(1.0))
							gx := f32(i) * (2.0 / 3.0)
							min_gd: f32 = 100.0
							for sg in glyph {
								min_gd = min(min_gd, z3_seg_dist_2d(gx, gy, sg[0], sg[1], sg[2], sg[3]))
							}
							G := max(f32(0.0), 1.0 - min_gd / 1.5)
							fg := max(frame, G)
							d := -0.00042 + H * (0.00126 + 0.00068 * fg)
							r := r_base + d
							idx := j * (YU + 1) + i
							gpos[idx] = {r * math.sin(a), y, r * math.cos(a)}
							gref[idx] = {math.sin(a), 0, math.cos(a)}
							gcol[idx] = (H > 0.3 && fg > 0.5) ? hi : dk
						}
					}
					z3_add_conformal_grid(m, YU, YV, gpos, gref, gcol)
				}
			}
		}

		body_p := [15][2]f32{
			{0.060, 0.000}, {0.065, 0.002}, {0.066, 0.006}, {0.074, 0.010},
			{0.088, 0.019}, {0.106, 0.036}, {0.119, 0.058}, {0.124, 0.080},
			{0.124, 0.098}, {0.120, 0.118}, {0.112, 0.138}, {0.101, 0.155},
			{0.086, 0.170}, {0.070, 0.181}, {0.064, 0.187},
		}
		yx_sculpt(&m, body_p[:], true, zisha, zisha_hi, zisha_dk)

		col_p := [3][2]f32{{0.064, 0.187}, {0.0648, 0.1882}, {0.064, 0.1894}}
		add_lathe_clean(&m, {0, 0, 0}, col_p[:], SEGS, satin, false, false)
		seam_p := [3][2]f32{{0.064, 0.1894}, {0.0626, 0.1900}, {0.064, 0.1906}}
		add_lathe_clean(&m, {0, 0, 0}, seam_p[:], SEGS, zisha_dk, false, false)

		lid_p := [8][2]f32{
			{0.064, 0.1906}, {0.0644, 0.193}, {0.061, 0.1968}, {0.053, 0.204},
			{0.042, 0.210}, {0.028, 0.216}, {0.012, 0.2195}, {0.000, 0.2205},
		}
		yx_sculpt(&m, lid_p[:], false, zisha, zisha_hi, zisha_dk)

		// 96x36 Carved 3-Node Arched Bamboo-Bridge Finial (`qiaoniu`, nodes at i=24,48,72)!
		{
			QN :: 96; QS :: 36
			q_pts: [QN + 1]Vec3
			q_rad: [QN + 1]f32
			q_col: [QN + 1]Vec4
			q_muls := [4]f32{1.065, 1.045, 1.015, 0.970}
			for i in 0 ..= QN {
				a := math.PI * f32(i) / f32(QN)
				q_pts[i] = {-0.034 * math.cos(a), 0.209 + 0.038 * math.sin(a), 0.0}
				r := 0.0092 + 0.0024 * math.cos(a) * math.cos(a)
				d := min(abs(i - 24), min(abs(i - 48), abs(i - 72)))
				if d <= 3 { r *= q_muls[d] }
				q_rad[i] = r
				q_col[i] = (d <= 1) ? zisha_hi : ((d == 3) ? zisha_dk : zisha)
			}
			z3_add_tube_colored(&m, q_pts[:], q_rad[:], q_col[:], QS, true, true, false)
		}

		// Specialized 96x40 3-Node Segmented Bamboo-Joint Spout (EXACT locked tip {+0.192, 0.178, 0} + 5-ring dark bore)!
		{
			SP_N :: 96; SIDES :: 40
			pts: [SP_N + 1]Vec3
			rads: [SP_N + 1]f32
			cols: [SP_N + 1]Vec4
			n_muls := [5]f32{1.130, 1.090, 1.040, 0.970, 0.985}
			for i in 0 ..= SP_N {
				t := f32(i) / f32(SP_N)
				p := cubic_bezier({+0.094, 0.074, 0}, {+0.156, 0.072, 0}, {+0.144, 0.162, 0}, {+0.192, 0.178, 0}, t)
				if i == SP_N { p = {+0.192, 0.178, 0.0} }
				r := 0.012 + 0.021 * (1.0 - t) * (1.0 - t)
				d := min(abs(i - 32), min(abs(i - 58), abs(i - 80)))
				if d <= 4 { r *= n_muls[d] }
				pts[i] = p
				rads[i] = r
				cols[i] = (d <= 1) ? zisha_hi : ((d == 3) ? zisha_dk : zisha)
			}
			spos := make([]Vec3, (SP_N + 1) * SIDES)
			sref := make([]Vec3, (SP_N + 1) * SIDES)
			scol := make([]Vec4, (SP_N + 1) * SIDES)
			defer delete(spos); defer delete(sref); defer delete(scol)
			V_z := Vec3{0, 0, 1}
			for i in 0 ..= SP_N {
				T_s := (i == SP_N) ? vec3_norm({0.048, 0.016, 0.0}) : norm_safe(pts[min(i + 1, SP_N)] - pts[max(i - 1, 0)], {1, 0, 0})
				U_s := norm_safe(vec3_cross(V_z, T_s), {0, 1, 0})
				for s in 0 ..< SIDES {
					b := math.TAU * f32(s) / f32(SIDES)
					rn := U_s * math.cos(b) + V_z * math.sin(b)
					idx := i * SIDES + s
					spos[idx] = pts[i] + rn * rads[i]
					sref[idx] = rn
					scol[idx] = cols[i]
				}
			}
			z3_add_wrapped_grid(&m, SIDES, SP_N, spos, sref, scol, true, false)

			// 40-side satin pouring lip & 5-ring recessed dark bore at EXACT {+0.192, 0.178, 0}!
			tip := Vec3{+0.192, 0.178, 0.0}
			T_tip := vec3_norm({0.048, 0.016, 0.0})
			U_tip := norm_safe(vec3_cross(V_z, T_tip), {0, 1, 0})
			r_out := rads[SP_N]
			tp := [5][2]f32{{0.0088, 0.0005}, {0.00860, 0.0012}, {0.00830, 0.0028}, {0.00815, 0.0050}, {0.008096, 0.0120}}
			for s in 0 ..< SIDES {
				sn := (s + 1) % SIDES
				a0 := math.TAU * f32(s) / f32(SIDES)
				a1 := math.TAU * f32(sn) / f32(SIDES)
				d0 := U_tip * math.cos(a0) + V_z * math.sin(a0)
				d1 := U_tip * math.cos(a1) + V_z * math.sin(a1)
				o0 := tip + d0 * r_out; o1 := tip + d1 * r_out
				i0 := tip + d0 * tp[0][0] - T_tip * tp[0][1]
				i1 := tip + d1 * tp[0][0] - T_tip * tp[0][1]
				emit_quad_oriented(&m, o0, o1, i1, i0, T_tip, satin)
				for bi in 0 ..< 4 {
					p0 := tip + d0 * tp[bi][0] - T_tip * tp[bi][1]
					p1 := tip + d1 * tp[bi][0] - T_tip * tp[bi][1]
					q0 := tip + d0 * tp[bi + 1][0] - T_tip * tp[bi + 1][1]
					q1 := tip + d1 * tp[bi + 1][0] - T_tip * tp[bi + 1][1]
					emit_quad_oriented(&m, p0, p1, q1, q0, -(d0 + d1), (bi == 0) ? satin : bore)
				}
				b0 := tip + d0 * tp[4][0] - T_tip * tp[4][1]
				b1 := tip + d1 * tp[4][0] - T_tip * tp[4][1]
				emit_tri_oriented(&m, tip - T_tip * 0.012, b0, b1, T_tip, bore)
			}
		}

		// Specialized 96x40 4-Node Segmented Bamboo-Joint Arched Handle (EXACT locked grip pts[48] = {-0.168, 0.112, 0})!
		{
			H_N :: 96; SIDES :: 40
			pts: [H_N + 1]Vec3
			rads: [H_N + 1]f32
			cols: [H_N + 1]Vec4
			n_muls := [5]f32{1.130, 1.090, 1.040, 0.970, 0.985}
			for i in 0 ..= H_N {
				p: Vec3
				if i <= 48 {
					u := f32(i) / 48.0
					p = cubic_bezier({-0.092, 0.156, 0}, {-0.136, 0.172, 0}, {-0.168, 0.154, 0}, {-0.168, 0.112, 0}, u)
				} else {
					u := f32(i - 48) / 48.0
					p = cubic_bezier({-0.168, 0.112, 0}, {-0.168, 0.070, 0}, {-0.145, 0.043, 0}, {-0.090, 0.050, 0}, u)
				}
				if i == 48 { p = {-0.168, 0.112, 0.0} }
				t := f32(i) / f32(H_N)
				r := 0.0125 + 0.0038 * (2.0 * t - 1.0) * (2.0 * t - 1.0)
				d := min(min(abs(i - 18), abs(i - 36)), min(abs(i - 60), abs(i - 78)))
				if d <= 4 { r *= n_muls[d] }
				pts[i] = p
				rads[i] = r
				cols[i] = (d <= 1) ? zisha_hi : ((d == 3) ? zisha_dk : zisha)
			}
			hpos := make([]Vec3, (H_N + 1) * SIDES)
			href := make([]Vec3, (H_N + 1) * SIDES)
			hcol := make([]Vec4, (H_N + 1) * SIDES)
			defer delete(hpos); defer delete(href); defer delete(hcol)
			V_z := Vec3{0, 0, 1}
			for i in 0 ..= H_N {
				T_h := norm_safe(pts[min(i + 1, H_N)] - pts[max(i - 1, 0)], {0, -1, 0})
				U_h := norm_safe(vec3_cross(V_z, T_h), {0, 1, 0})
				for s in 0 ..< SIDES {
					b := math.TAU * f32(s) / f32(SIDES)
					cb, sb := math.cos(b), math.sin(b)
					idx := i * SIDES + s
					hpos[idx] = pts[i] + U_h * (rads[i] * 0.86 * cb) + V_z * (rads[i] * sb)
					href[idx] = norm_safe(U_h * (cb / 0.86) + V_z * sb)
					hcol[idx] = cols[i]
				}
			}
			z3_add_wrapped_grid(&m, SIDES, H_N, hpos, href, hcol, true, false)
		}

	case .Porcelain_Gaiwan:
		// Pass-5 Singularity 96-segment Porcelain Gaiwan (~80k verts): 864x64 embossed belt w/ 60 3D raised cobalt-and-gold
		// plum blossom petals & raised blossoming branches, 384x8 closed gilt rim fillet, 384x16 scalloped jade-tinted
		// lotus foot bead, 384x14 scalloped lotus saucer, 256x16 carved jade lid ring & gilt ruyi collar!
		celadon := Vec4{0.72, 0.87, 0.80, MAT_GLAZED}
		ivory   := Vec4{0.92, 0.95, 0.90, MAT_GLAZED}
		jade    := Vec4{0.36, 0.64, 0.54, MAT_GLAZED}
		cobalt  := Vec4{0.07, 0.19, 0.46, MAT_GLAZED}
		SEGS :: 96

		foot_p := [4][2]f32{{0.054, 0.000}, {0.058, 0.002}, {0.060, 0.006}, {0.059, 0.009}}
		add_lathe_clean(&m, {0, 0, 0}, foot_p[:], SEGS, jade, true, false)
		// Pass-5 Singularity: 384 x 16 scalloped jade-tinted lotus foot bead
		{
			FN :: 384; FS :: 16
			fpos := make([]Vec3, FN * FS)
			fref := make([]Vec3, FN * FS)
			fcol := make([]Vec4, FN * FS)
			defer delete(fpos); defer delete(fref); defer delete(fcol)
			for j in 0 ..< FN {
				a := math.TAU * f32(j) / f32(FN)
				c16 := math.cos(16.0 * a)
				yc := 0.00725 + 0.00049 * c16
				fc := tint_rgb(jade, celadon, clamp(0.42 + 0.32 * c16, f32(0.0), f32(1.0)))
				for h in 0 ..< FS {
					b := math.TAU * f32(h) / f32(FS)
					y := yc + 0.00064 * math.sin(b)
					r := 0.060 - (y - 0.006) / 3.0 - 0.00010 + (0.00053 + 0.00014 * c16) * math.cos(b)
					idx := j * FS + h
					fpos[idx] = {r * math.cos(a), y, r * math.sin(a)}
					fref[idx] = {math.cos(a) * math.cos(b), math.sin(b), math.sin(a) * math.cos(b)}
					fcol[idx] = fc
				}
			}
			z3_add_wrapped_grid(&m, FS, FN, fpos, fref, fcol, true, true)
		}

		// Pass-4 Zenith: 384 x 14 16-Petal Scalloped Lotus Porcelain Saucer Welded Cleanly at Gaiwan Foot!
		{
			SN :: 384; SP :: 14
			sc_prof := [SP][2]f32{
				{0.0578, 0.0026}, {0.0660, 0.0028}, {0.0790, 0.0036}, {0.0910, 0.0052},
				{0.1010, 0.0084}, {0.1080, 0.0120}, {0.1100, 0.0140}, {0.1104, 0.0152},
				{0.1098, 0.0162}, {0.1082, 0.0166}, {0.1020, 0.0132}, {0.0900, 0.0090},
				{0.0740, 0.0064}, {0.0580, 0.0056},
			}
			spos := make([]Vec3, SP * SN)
			sref := make([]Vec3, SP * SN)
			scol := make([]Vec4, SP * SN)
			defer delete(spos); defer delete(sref); defer delete(scol)
			for ri in 0 ..< SP {
				r0, y0 := sc_prof[ri][0], sc_prof[ri][1]
				rp := sc_prof[(ri + SP - 1) % SP]
				rn := sc_prof[(ri + 1) % SP]
				dr, dy := rn[0] - rp[0], rn[1] - rp[1]
				w := clamp((r0 - 0.074) / 0.036, f32(0.0), f32(1.0))
				sc_c := celadon
				if ri >= 6 && ri <= 9 {
					sc_c = gold
				} else if ri == 10 {
					sc_c = cobalt
				} else if ri >= 11 {
					sc_c = ivory
				}
				for i in 0 ..< SN {
					a := math.TAU * f32(i) / f32(SN)
					L := math.cos(16.0 * a)
					R := r0 + 0.0026 * w * w * L
					Y := y0 + 0.00092 * w * w * L
					ca, sa := math.cos(a), math.sin(a)
					idx := ri * SN + i
					spos[idx] = {R * ca, Y, R * sa}
					sref[idx] = norm_safe({dy * ca, -dr, dy * sa}, {ca, 0, sa})
					scol[idx] = sc_c
				}
			}
			z3_add_wrapped_grid(&m, SN, SP, spos, sref, scol, true, true)
		}

		// Lower 16-flute lotus-petal celadon belly (96 segs, y = 0.009..0.092)
		lo_rings := [7][4]f32{
			{0, 0.009, 0, 0.0590}, {0, 0.018, 0, 0.0720}, {0, 0.034, 0, 0.0900}, {0, 0.052, 0, 0.1040},
			{0, 0.070, 0, 0.1140}, {0, 0.084, 0, 0.1185}, {0, 0.092, 0, 0.1190},
		}
		add_fluted_loft_tapered(&m, {0, 0, 0}, lo_rings[:], SEGS, 16, 0.021, 0.0, celadon, ivory, false, false)

		// Pass-5 Singularity: 864 x 64 Embossed Equatorial Belt w/ 60 3D Raised Cobalt-and-Gold Plum Blossom Petals & Branches!
		{
			N :: 864
			H :: 64
			bpos := make([]Vec3, (H + 1) * N)
			bcol := make([]Vec4, (H + 1) * N)
			defer delete(bpos)
			defer delete(bcol)
			stamen_c: [5][2]f32
			for h_i in 0 ..< 5 {
				b_a := math.TAU * f32(h_i) / 5.0
				stamen_c[h_i] = {0.00105 * math.cos(b_a), 0.00105 * math.sin(b_a)}
			}
			half_pitch :: f32(0.119 * math.TAU / 24.0)
			for i in 0 ..= H {
				y := 0.092 + 0.00025 * f32(i)
				v := y - 0.100
				for j in 0 ..< N {
					k := j / 72
					t := f32(j % 72) - 36.0
					a0 := math.TAU * (f32(k) + 0.5) / 12.0
					at := abs(t)
					x_mag := (at <= 16.0) ? (at * 0.000375) : (0.006 + (at - 16.0) * (half_pitch - 0.006) / 20.0)
					x := (t < 0) ? -x_mag : x_mag
					a := a0 + x / 0.119
					d := math.sqrt(x * x + v * v)
					q := (d > 1e-8) ? math.atan2(v, x) : f32(0.0)
					pet := max(f32(0.0), 1.0 - d / (0.0042 + 0.0011 * math.cos(5.0 * q)))
					scroll := abs(abs(v) - 0.00645 - 0.00058 * math.sin(48.0 * a + 0.72 * math.sin(24.0 * a)))
					c := (d < 0.0014) ? gold : (pet > 0 ? cobalt : (scroll < 0.00052 ? cobalt : (abs(v) > 0.0074 ? gold : ivory)))
					r := 0.119 + 0.00165 * pet * pet * (3.0 - 2.0 * pet)
					// 60 inline 3D sculpted plum blossom petals (5 petals x 12 sectors)!
					relief: f32 = 0.0
					for l in 0 ..< 5 {
						pa := math.TAU * f32(l) / 5.0
						cp, sp := math.cos(pa), math.sin(pa)
						Xp := x * cp + v * sp
						Yp := v * cp - x * sp
						ex := (Xp - 0.00305) / 0.00235
						ey := Yp / 0.00134
						gp := max(f32(0.0), 1.0 - (ex * ex + ey * ey))
						rl := 0.00074 * gp * gp * (1.0 + 0.22 * math.cos(2300.0 * Yp))
						if rl > relief { relief = rl }
					}
					r += relief
					if relief > 0.000025 && d > 0.00145 {
						c = tint_rgb(cobalt, celadon, clamp(0.32 * relief / 0.000903, f32(0.0), f32(1.0)))
					}
					for h_i in 0 ..< 5 {
						dx := x - stamen_c[h_i][0]
						dy := v - stamen_c[h_i][1]
						s_st := max(f32(0.0), 1.0 - (dx * dx + dy * dy) / 0.0000003025)
						if s_st > 0 {
							r += 0.00042 * s_st * s_st
							c = gold
						}
					}
					p_st := max(f32(0.0), 1.0 - (d * d) / 0.0000002025)
					if p_st > 0 {
						r += 0.00024 * p_st * p_st
						c = gold
					}
					// Raised gold-and-cobalt sinuous plum branches & forked twigs bridging adjacent blossoms!
					ax := abs(x)
					z_b := x / half_pitch
					v0 := 0.00245 * math.sin(math.PI * z_b) + 0.00062 * math.sin(3.0 * math.PI * z_b)
					d0 := abs(v - v0)
					fork_on := (ax > 0.009 && ax < 0.017)
					d1 := abs(v - v0 - 0.38 * (ax - 0.009))
					eb := min(d0 / 0.00082, fork_on ? (d1 / 0.00057) : f32(2.0))
					gb := clamp(1.0 - eb * eb, f32(0.0), f32(1.0))
					fb := clamp((ax - 0.0038) / 0.002, f32(0.0), f32(1.0))
					r += 0.00058 * gb * gb * fb + 0.00024 * fb * gb * gb * gb
					if gb > 0 && fb > 0 && pet <= 0 && relief <= 0.000025 {
						c = (eb < 0.24) ? gold : cobalt
					}
					bpos[i * N + j] = {r * math.cos(a), y, r * math.sin(a)}
					bcol[i * N + j] = c
				}
			}
			start := u32(len(m.verts))
			for i in 0 ..= H {
				i0, i1 := max(i - 1, 0), min(i + 1, H)
				for j in 0 ..< N {
					jp, jn := (j + N - 1) % N, (j + 1) % N
					dp_y := (bpos[i1 * N + j] - bpos[i0 * N + j]) * 1000.0
					dp_a := (bpos[i * N + jn] - bpos[i * N + jp]) * 1000.0
					rad_ref := Vec3{bpos[i * N + j].x, 0, bpos[i * N + j].z}
					n := norm_safe(vec3_cross(dp_y, dp_a), norm_safe(rad_ref))
					if mesh_dot(n, rad_ref) < 0 { n = -n }
					append(&m.verts, Vertex3D{bpos[i * N + j], n, bcol[i * N + j], {f32(j) / f32(N), f32(i) / f32(H)}})
				}
			}
			for i in 0 ..< H {
				r0 := start + u32(i * N)
				r1 := r0 + u32(N)
				for j in 0 ..< N {
					jn := (j + 1) % N
					append(&m.indices, r0 + u32(j), r1 + u32(j), r1 + u32(jn), r0 + u32(j), r1 + u32(jn), r0 + u32(jn))
				}
			}
		}

		// Upper 16-flute lotus-petal shoulder (96 segs, y = 0.108..0.186) + scalloped gilt flare rim
		hi_rings := [6][4]f32{
			{0, 0.108, 0, 0.1190}, {0, 0.126, 0, 0.1165}, {0, 0.144, 0, 0.1110},
			{0, 0.162, 0, 0.0970}, {0, 0.176, 0, 0.0830}, {0, 0.186, 0, 0.0700},
		}
		add_fluted_loft_tapered(&m, {0, 0, 0}, hi_rings[:], SEGS, 16, 0.015, 0.0, ivory, celadon, false, false)

		rim_rings := [4][4]f32{
			{0, 0.186, 0, 0.0700}, {0, 0.191, 0, 0.0765}, {0, 0.195, 0, 0.0820}, {0, 0.198, 0, 0.0780},
		}
		add_fluted_loft_tapered(&m, {0, 0, 0}, rim_rings[:], SEGS, 12, 0.022, 0.0, gold, gold, false, false)

		for s in 0 ..< SEGS {
			sn := (s + 1) % SEGS
			a0 := math.TAU * f32(s) / f32(SEGS)
			a1 := math.TAU * f32(sn) / f32(SEGS)
			o0 := Vec3{math.cos(a0) * 0.0780, 0.198, math.sin(a0) * 0.0780}
			o1 := Vec3{math.cos(a1) * 0.0780, 0.198, math.sin(a1) * 0.0780}
			i1 := Vec3{math.cos(a1) * 0.0740, 0.198, math.sin(a1) * 0.0740}
			i0 := Vec3{math.cos(a0) * 0.0740, 0.198, math.sin(a0) * 0.0740}
			emit_quad_oriented(&m, o0, i0, i1, o1, {0, 1, 0}, gold)
		}
		// Pass-5 Singularity: Closed 384 x 8 gilt rim fillet torus!
		{
			GN :: 384; GS :: 8
			gpos := make([]Vec3, GN * GS)
			gref := make([]Vec3, GN * GS)
			gcol := make([]Vec4, GN * GS)
			defer delete(gpos); defer delete(gref); defer delete(gcol)
			for i in 0 ..< GN {
				a := math.TAU * f32(i) / f32(GN)
				ca, sa := math.cos(a), math.sin(a)
				for j in 0 ..< GS {
					b := math.TAU * f32(j) / f32(GS)
					cb, sb := math.cos(b), math.sin(b)
					r := 0.076 + 0.00056 * cb
					y := 0.19792 + 0.00048 * sb
					idx := i * GS + j
					gpos[idx] = {r * ca, y, r * sa}
					gref[idx] = {ca * cb, sb, sa * cb}
					gcol[idx] = gold
				}
			}
			z3_add_wrapped_grid(&m, GS, GN, gpos, gref, gcol, true, true)
		}

		// 96-seg ivory lid dome + cobalt neck + ornate 8-lobed golden lotus bud finial (crown y = 0.258!)
		lid_p := [6][2]f32{{0.074, 0.198}, {0.066, 0.207}, {0.052, 0.213}, {0.036, 0.216}, {0.018, 0.219}, {0.014, 0.220}}
		add_lathe_clean(&m, {0, 0, 0}, lid_p[:], SEGS, ivory, false, false)
		neck := [5][2]f32{{0.014, 0.220}, {0.015, 0.221}, {0.013, 0.223}, {0.011, 0.225}, {0.012, 0.227}}
		add_lathe_clean(&m, {0, 0, 0}, neck[:], SEGS, cobalt, false, false)
		bud := [7][4]f32{
			{0, 0.227, 0, 0.0120}, {0, 0.231, 0, 0.0170}, {0, 0.235, 0, 0.0210}, {0, 0.240, 0, 0.0220},
			{0, 0.244, 0, 0.0218}, {0, 0.249, 0, 0.0180}, {0, 0.253, 0, 0.0140},
		}
		add_fluted_loft_tapered(&m, {0, 0, 0}, bud[:], SEGS, 8, 0.044, 0.0, gold, gold, false, false)
		cap_p := [4][2]f32{{0.014, 0.253}, {0.010, 0.256}, {0.005, 0.2575}, {0.0, 0.258}}
		add_lathe_clean(&m, {0, 0, 0}, cap_p[:], SEGS, gold, false, false)

		// Pass-4 Zenith: 256 x 16 Carved Jade Lid Ring Seated Around Gaiwan Lid Dome + Gilt Ruyi Collar!
		{
			JN :: 256; JS :: 16
			jpos := make([]Vec3, JN * JS)
			jref := make([]Vec3, JN * JS)
			jcol := make([]Vec4, JN * JS)
			defer delete(jpos); defer delete(jref); defer delete(jcol)
			for i in 0 ..< JN {
				a := math.TAU * f32(i) / f32(JN)
				ca, sa := math.cos(a), math.sin(a)
				c24 := math.cos(24.0 * a)
				c24_2 := c24 * c24
				c24_4 := c24_2 * c24_2
				R_j := 0.041 + 0.00058 * math.cos(16.0 * a)
				q_j := 0.00128 - 0.00016 * (c24_4 * c24_4)
				jc := scale_rgb(jade, 0.92 + 0.08 * c24)
				for j in 0 ..< JS {
					b := math.TAU * f32(j) / f32(JS)
					cb, sb := math.cos(b), math.sin(b)
					r := R_j + q_j * cb
					y := 0.216 - (r - 0.036) * 0.1875 - 0.00012 + q_j * sb
					idx := i * JS + j
					jpos[idx] = {r * ca, y, r * sa}
					jref[idx] = norm_safe({ca * cb, sb, sa * cb})
					jcol[idx] = jc
				}
			}
			z3_add_wrapped_grid(&m, JS, JN, jpos, jref, jcol, true, true)
		}
		{
			CN :: 192; CS :: 8
			cpos := make([]Vec3, CN * CS, context.temp_allocator)
			cref := make([]Vec3, CN * CS, context.temp_allocator)
			ccol := make([]Vec4, CN * CS, context.temp_allocator)
			for j in 0 ..< CN {
				a := math.TAU * f32(j) / f32(CN)
				u := 8.0 * a
				rc := 0.025 + 0.0022 * math.cos(u) + 0.00065 * math.cos(3.0 * u)
				for h in 0 ..< CS {
					b := math.TAU * f32(h) / f32(CS)
					r := rc + 0.00052 * math.sin(b)
					y := 0.219 - (r - 0.018) / 6.0 - 0.000040 + 0.00034 * math.cos(b)
					idx := j * CS + h
					cpos[idx] = {r * math.cos(a), y, r * math.sin(a)}
					cref[idx] = {math.cos(a) * math.sin(b), math.cos(b), math.sin(a) * math.sin(b)}
					ccol[idx] = gold
				}
			}
			z3_add_wrapped_grid(&m, CS, CN, cpos, cref, ccol, true, true)
		}

		add_vessel_spout_and_bore(&m, celadon, gold, bore, false, false, celadon, celadon)
		add_vessel_handle(&m, celadon, false, celadon, celadon, true, gold)
	}

	return m
}


// =========================================================================
// 6. SILKY 48x20 TWISTING POURING TEA STREAM, 6x40 STEAM, UNIT CUBE & 48-SEG DISC
// =========================================================================

// Pass-5 Singularity: Silky 96x32 rippled twisting pouring tea stream + 96x8 toroidal splash crown!
// Spans exact {0, 1, 0} -> {0, 0, 0} and preserves color = {1, 1, 1, MAT_EMISSIVE} for exact color_override & tea_mask!
build_tea_stream_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 4000)
	reserve(&m.indices, 24000)
	SEGS  :: 96
	SIDES :: 32
	col := Vec4{1.0, 1.0, 1.0, MAT_EMISSIVE}

	grid := make([]Vec3, (SEGS + 1) * SIDES, context.temp_allocator)
	centers: [SEGS + 1]Vec3

	for i in 0 ..= SEGS {
		t := f32(i) / f32(SEGS)
		q := t * t * (3.0 - 2.0 * t)
		e := 4.0 * t * (1.0 - t)
		c := Vec3{
			0.34 * math.sin(t * math.PI) * (1.0 - 0.20 * t),
			1.0 - t * (0.38 + 0.62 * t),
			0.024 * e * math.sin(math.TAU * t),
		}
		if i == 0    { c = {0, 1, 0} }
		if i == SEGS { c = {0, 0, 0} }
		centers[i] = c

		neck := math.exp(-((t - 0.72) * (t - 0.72)) / 0.012)
		r := lerp_f32(0.46, 0.26, q) * (1.0 - 0.072 * e * neck + 0.018 * e * math.sin(5.0 * math.PI * t))
		phi := 1.86 * math.PI * q + 0.082 * math.sin(math.TAU * t)
		cp, sp := math.cos(phi), math.sin(phi)
		ax := r * (1.0 + 0.158 * e)
		bz := r * (1.0 - 0.218 * e)

		for s in 0 ..< SIDES {
			a := math.TAU * f32(s) / f32(SIDES)
			ridge := 1.0 + e * q * (0.024 * math.cos(4.0 * a - 9.0 * t) + 0.009 * math.sin(7.0 * a - 13.0 * t))
			lx := ax * math.cos(a) * ridge
			lz := bz * math.sin(a) * ridge
			grid[i * SIDES + s] = c + Vec3{lx * cp - lz * sp, 0, lx * sp + lz * cp}
		}
	}

	start := u32(len(m.verts))
	for i in 0 ..= SEGS {
		i0, i1 := max(i - 1, 0), min(i + 1, SEGS)
		tv := f32(i) / f32(SEGS)
		for s in 0 ..< SIDES {
			sp, sn := (s + SIDES - 1) % SIDES, (s + 1) % SIDES
			du := (grid[i * SIDES + sn] - grid[i * SIDES + sp]) * 1000.0
			dt := (grid[i1 * SIDES + s] - grid[i0 * SIDES + s]) * 1000.0
			n := norm_safe(vec3_cross(du, dt), norm_safe(grid[i * SIDES + s] - centers[i]))
			if mesh_dot(n, grid[i * SIDES + s] - centers[i]) < 0 { n = -n }
			append(&m.verts, Vertex3D{grid[i * SIDES + s], n, col, {f32(s) / f32(SIDES), tv}})
		}
	}

	stride := u32(SIDES)
	for i in 0 ..< SEGS {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for s in 0 ..< SIDES {
			sn := (s + 1) % SIDES
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}

	c_top := u32(len(m.verts))
	append(&m.verts, Vertex3D{centers[0], {0, 1, 0}, col, {0.5, 0.0}})
	top_rim := u32(len(m.verts))
	for s in 0 ..< SIDES {
		append(&m.verts, Vertex3D{grid[s], {0, 1, 0}, col, {0.5, 0.0}})
	}
	for s in 0 ..< SIDES {
		sn := (s + 1) % SIDES
		append(&m.indices, c_top, top_rim + u32(sn), top_rim + u32(s))
	}

	c_bot := u32(len(m.verts))
	append(&m.verts, Vertex3D{centers[SEGS], {0, -1, 0}, col, {0.5, 1.0}})
	bot_rim := u32(len(m.verts))
	for s in 0 ..< SIDES {
		append(&m.verts, Vertex3D{grid[SEGS * SIDES + s], {0, -1, 0}, col, {0.5, 1.0}})
	}
	for s in 0 ..< SIDES {
		sn := (s + 1) % SIDES
		append(&m.indices, c_bot, bot_rim + u32(s), bot_rim + u32(sn))
	}

	// Closed 96x8 periodic toroidal splash crown at stream impact origin {0, 0, 0}
	{
		CN :: 96; CS :: 8
		cpos := make([]Vec3, CN * CS, context.temp_allocator)
		cref := make([]Vec3, CN * CS, context.temp_allocator)
		ccol := make([]Vec4, CN * CS, context.temp_allocator)
		for i in 0 ..< CN {
			a := math.TAU * f32(i) / f32(CN)
			ca, sa := math.cos(a), math.sin(a)
			lobe := 0.5 + 0.5 * math.cos(9.0 * a + 0.32 * math.sin(3.0 * a))
			for j in 0 ..< CS {
				b := math.TAU * f32(j) / f32(CS)
				cb, sb := math.cos(b), math.sin(b)
				rho := 0.335 + 0.018 * math.sin(5.0 * a) + 0.048 * cb
				y   := 0.009 + 0.012 * lobe * lobe + 0.007 * sb
				idx := i * CS + j
				cpos[idx] = {rho * ca, y, rho * sa}
				cref[idx] = norm_safe({ca * cb, sb, sa * cb}, {0, 1, 0})
				ccol[idx] = col
			}
		}
		z3_add_wrapped_grid(&m, CS, CN, cpos, cref, ccol, true, true)
	}
	return m
}

// Pass-5 Singularity: Gossamer curling silk steam: 12 gracefully twisting multi-tier ribbons (120 spans each, 2904V/2880T!)
build_steam_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 2904)
	reserve(&m.indices, 8640)
	col := Vec4{0.96, 0.95, 0.91, MAT_MIST}
	ribbons :: 12
	segs    :: 120
	height: f32 = 0.95

	l_rail: [segs + 1]Vec3
	r_rail: [segs + 1]Vec3
	d_vec:  [segs + 1]Vec3
	f_nrm:  [segs + 1]Vec3

	for r in 0 ..< ribbons {
		base_a := f32(r) * (math.PI / f32(ribbons))
		tier := f32(r % 3)
		for j in 0 ..= segs {
			v := f32(j) / f32(segs)
			w := v * v * (3.0 - 2.0 * v)
			y := height * v * (1.0 - 0.085 * tier)
			p := 2.0 * base_a + v * (5.8 + 0.72 * tier) + 0.32 * w
			cx := 0.035 * v * math.sin(p) + 0.012 * w * math.sin(2.0 * p) + 0.004 * w * math.cos(3.0 * p)
			cz := 0.035 * v * math.cos(p) + 0.009 * w * math.cos(2.0 * p) + 0.004 * w * math.sin(3.0 * p)
			hw := (0.024 + 0.034 * v) * (1.0 + 0.13 * math.sin(p)) * (1.0 - 0.78 * w * w)
			ang := base_a + 1.48 * w + 0.19 * v * math.sin(p) + 0.055 * w * math.cos(2.0 * p)
			C := Vec3{cx, y, cz}
			D := Vec3{math.cos(ang) * hw, 0, math.sin(ang) * hw}
			l_rail[j] = C - D
			r_rail[j] = C + D
			d_vec[j]  = D * 2.0
			f_nrm[j]  = norm_safe({-math.sin(ang), 0.12 + 0.045 * math.sin(p), math.cos(ang)})
		}
		start := u32(len(m.verts))
		for j in 0 ..= segs {
			v := f32(j) / f32(segs)
			j0, j1 := max(j - 1, 0), min(j + 1, segs)
			nl := norm_safe(vec3_cross(d_vec[j] * 1000.0, (l_rail[j1] - l_rail[j0]) * 1000.0), f_nrm[j])
			nr := norm_safe(vec3_cross(d_vec[j] * 1000.0, (r_rail[j1] - r_rail[j0]) * 1000.0), f_nrm[j])
			append(&m.verts, Vertex3D{l_rail[j], nl, col, {0.0, v}})
			append(&m.verts, Vertex3D{r_rail[j], nr, col, {1.0, v}})
		}
		for j in 0 ..< segs {
			i0 := start + u32(j * 2)
			i1 := i0 + 1
			i2 := i0 + 2
			i3 := i0 + 3
			append(&m.indices, i0, i1, i3, i0, i3, i2)
		}
	}
	return m
}

build_unit_cube_mesh :: proc(col: Vec4) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 24)
	reserve(&m.indices, 36)
	add_box(&m, {0, 0, 0}, {1, 1, 1}, 0, col)
	return m
}

// Pass-4 Zenith: 64-segment circular liquid disc w/ 8-station concave meniscus rim profile & flat upward top fan
// matching the 64-segment central porcelain teacup while strictly preserving col.w for tea_mask!
build_unit_disc_mesh :: proc(col: Vec4) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 700)
	reserve(&m.indices, 3600)
	SEGS :: 64
	disc_prof := [8][2]f32{
		{0.440, 0.000}, {0.500, 0.985}, {0.499, 0.994}, {0.496, 1.000},
		{0.490, 0.998}, {0.480, 0.991}, {0.464, 0.987}, {0.440, 0.986},
	}
	add_lathe_clean(&m, {0, -0.5, 0}, disc_prof[:], SEGS, col, true, true)
	// Subtle tea meniscus rim highlight while preserving col.w verbatim!
	for i in 1 ..= 4 {
		for s in 0 ..< SEGS {
			vi := i * SEGS + s
			if vi < len(m.verts) {
				v := &m.verts[vi]
				v.color = {
					clamp(v.color.x * 0.94, f32(0.0), f32(1.0)),
					clamp(v.color.y * 1.00, f32(0.0), f32(1.0)),
					clamp(v.color.z * 0.87, f32(0.0), f32(1.0)),
					col.w,
				}
			}
		}
	}
	return m
}


// =========================================================================
// 7. THREE JEWEL-BOX PASS-4 ZENITH ACT I COUNTER KEEPSAKES (y = 0 at `cy`)
// =========================================================================

// 7A. Xu Wenyuan's Jade-Dragon Bi-Disc & Crimson Silk Tassel at {-0.76, 0, +0.22} (~51k verts!):
// 320x62 coiled dragon-cloud jade *bi*-disc w/ scales, whiskers & luminous dragon eye, 3D over-under woven gold
// *panchang* endless knot, 9-turn helical gold binding wire, and 64-strand (49x8) layered crimson silk tassel!
build_keepsake_tassel_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 56000)
	reserve(&m.indices, 336000)
	p := Vec3{-0.76, 0.0, 0.22}
	add_keepsake_ao(&m, p, 48, 0.0172, 0.0050, 0.0)
	jade := Vec4{0.255, 0.650, 0.545, MAT_GLAZED}
	gold := Vec4{0.925, 0.595, 0.155, MAT_GLAZED}
	silk := Vec4{0.695, 0.032, 0.058, MAT_MATTE}

	// 1. Pass-5 Singularity: 320-Segment Coiled Dragon-Cloud Jade *Bi*-Disc (62 periodic rows) w/ Translucent Rim Glow!
	{
		N_BI :: 320
		NR   :: 62
		rim_glow := Vec4{0.620, 0.955, 0.810, MAT_GLAZED}
		bore_rows := [4][2]f32{{0.0055, 0.0014}, {0.0055, 0.0058}, {0.0057, 0.0069}, {0.0062, 0.0076}}
		rim_rows  := [8][2]f32{
			{0.0178, 0.0075}, {0.0187, 0.00695}, {0.01945, 0.0060}, {0.01988, 0.00495},
			{0.0200, 0.0042}, {0.01982, 0.0030}, {0.0192, 0.0014},  {0.0172, 0.0000},
		}
		rim_w := [8]f32{0.12, 0.32, 0.62, 0.88, 1.0, 0.72, 0.34, 0.10}

		bgrid := make([]Vec3, NR * N_BI)
		bcol  := make([]Vec4, NR * N_BI)
		defer delete(bgrid)
		defer delete(bcol)
		for ri in 0 ..< NR {
			for s in 0 ..< N_BI {
				a := math.TAU * f32(s) / f32(N_BI)
				r, y: f32
				jc := jade
				if ri <= 3 {
					r, y = bore_rows[ri][0], bore_rows[ri][1]
					jc = scale_rgb(jade, (ri <= 1) ? 0.68 : 0.86)
				} else if ri <= 28 {
					u := f32(ri - 4) / 24.0
					r = 0.0070 + 0.0094 * u
					H := math.sin(math.PI * u)
					B := H * H
					A := a
					d := u - 0.51 - 0.245 * math.sin(3.0 * A + 0.72 * math.sin(6.0 * A))
					D := math.exp(-110.0 * d * d)
					S := 0.5 + 0.5 * math.cos(42.0 * A + 18.0 * d + 1.6 * math.sin(6.0 * A))
					W := 0.5 + 0.5 * math.cos(12.0 * A - 9.0 * u - 1.25 * math.sin(math.TAU * u))
					E := math.exp(-85.0 * (1.0 - math.cos(A - 1.35)) - 160.0 * (u - 0.36) * (u - 0.36))
					y = 0.00795 + B * (0.00007 + 0.00035 * D + 0.00012 * D * S + 0.00015 * W * W + 0.00009 * E)
					jc = tint_rgb(scale_rgb(jade, 0.82 + 0.12 * W + 0.16 * D + 0.055 * S * D), rim_glow, 0.35 * E)
				} else if ri <= 36 {
					k := ri - 29
					r, y = rim_rows[k][0], rim_rows[k][1]
					jc = tint_rgb(jade, rim_glow, rim_w[k])
				} else {
					u := f32(61 - ri) / 24.0
					r = 0.0070 + 0.0094 * u
					H := math.sin(math.PI * u)
					B := H * H
					A := -a
					d := u - 0.51 - 0.245 * math.sin(3.0 * A + 0.72 * math.sin(6.0 * A))
					D := math.exp(-110.0 * d * d)
					S := 0.5 + 0.5 * math.cos(42.0 * A + 18.0 * d + 1.6 * math.sin(6.0 * A))
					W := 0.5 + 0.5 * math.cos(12.0 * A - 9.0 * u - 1.25 * math.sin(math.TAU * u))
					E := math.exp(-85.0 * (1.0 - math.cos(A - 1.35)) - 160.0 * (u - 0.36) * (u - 0.36))
					y = 0.00120 - 0.00095 * u - B * (0.00011 * D + 0.000045 * W * W)
					jc = tint_rgb(scale_rgb(jade, 0.82 + 0.12 * W + 0.16 * D + 0.055 * S * D), rim_glow, 0.35 * E)
				}
				bgrid[ri * N_BI + s] = p + Vec3{r * math.cos(a), y, r * math.sin(a)}
				bcol[ri * N_BI + s]  = jc
			}
		}
		bstart := u32(len(m.verts))
		for ri in 0 ..< NR {
			r_lo := (ri + NR - 1) % NR
			r_hi := (ri + 1) % NR
			for s in 0 ..< N_BI {
				sp, sn := (s + N_BI - 1) % N_BI, (s + 1) % N_BI
				dp_a := (bgrid[ri * N_BI + sn] - bgrid[ri * N_BI + sp]) * 1000.0
				dp_r := (bgrid[r_hi * N_BI + s] - bgrid[r_lo * N_BI + s]) * 1000.0
				n := norm_safe(vec3_cross(dp_a, dp_r))
				append(&m.verts, Vertex3D{bgrid[ri * N_BI + s], n, bcol[ri * N_BI + s], {f32(s) / f32(N_BI), f32(ri) / f32(NR)}})
			}
		}
		st := u32(N_BI)
		for ri in 0 ..< NR {
			rn := (ri + 1) % NR
			r0 := bstart + u32(ri) * st
			r1 := bstart + u32(rn) * st
			for s in 0 ..< N_BI {
				sn := (s + 1) % N_BI
				z3_append_tri_idx(&m, r0 + u32(s), r0 + u32(sn), r1 + u32(sn))
				z3_append_tri_idx(&m, r0 + u32(s), r1 + u32(sn), r1 + u32(s))
			}
		}
	}

	// 2. 3D Over-Under Woven Gold *Panchang* Endless Knot + Gold Connector + 9-Turn Helical Binding Wire!
	{
		conn := [5]Vec3{
			p + {0.000, 0.0042, 0.0192},
			p + {0.000, 0.0034, 0.0225},
			p + {0.002, 0.0028, 0.0255},
			p + {0.003, 0.0026, 0.0280},
			p + {0.003, 0.0025, 0.0300},
		}
		crad := [5]f32{0.0014, 0.0014, 0.00135, 0.0013, 0.00125}
		add_tube_path(&m, conn[:], crad[:], 10, gold, true)
	}

	emit_panchang_loop :: proc(m: ^Mesh_Data, origin: Vec3, horizontal: bool, offset: f32, col: Vec4) {
		NP :: 64
		pts: [NP + 1]Vec3
		rad: [NP + 1]f32
		half_l: f32 = 0.0140
		half_w: f32 = 0.0030
		for i in 0 ..= NP {
			u := f32(i % NP) / f32(NP)
			lx, lz: f32
			if u < 0.25 {
				lx = half_w; lz = lerp_f32(-half_l, half_l, u * 4.0)
			} else if u < 0.50 {
				a := (u - 0.25) * 4.0 * math.PI
				lx = half_w * math.cos(a); lz = half_l + half_w * math.sin(a)
			} else if u < 0.75 {
				lx = -half_w; lz = lerp_f32(half_l, -half_l, (u - 0.50) * 4.0)
			} else {
				a := math.PI + (u - 0.75) * 4.0 * math.PI
				lx = half_w * math.cos(a); lz = -half_l + half_w * math.sin(a)
			}
			wx, wz := horizontal ? lz : (offset + lx), horizontal ? (offset + lx) : lz
			weave := 0.00125 * math.sin(math.PI * wx / 0.006) * math.sin(math.PI * wz / 0.006)
			if horizontal { weave = -weave }
			pts[i] = origin + Vec3{wx, 0.00255 + weave, 0.043 + wz}
			rad[i] = 0.00125
		}
		add_tube_path(m, pts[:], rad[:], 10, col, false)
	}
	emit_panchang_loop(&m, p, false, -0.006, gold)
	emit_panchang_loop(&m, p, false, +0.006, scale_rgb(gold, 0.94))
	emit_panchang_loop(&m, p, true,  -0.006, scale_rgb(gold, 1.04))
	emit_panchang_loop(&m, p, true,  +0.006, scale_rgb(gold, 0.92))

	{
		wire_c := Vec4{0.965, 0.685, 0.235, MAT_GLAZED}
		wpts: [361]Vec3
		wrad: [361]f32
		for j in 0 ..= 360 {
			t := f32(j) / 360.0
			a := 9.0 * math.TAU * t
			wpts[j] = p + Vec3{0.0102 * math.cos(a), 0.0034 + 0.0028 * math.sin(a), 0.0600 + 0.00775 * t}
			wrad[j] = 0.00037
		}
		add_tube_apex(&m, wpts[:], wrad[:], 6, wire_c, true, true, false)
	}

	// 3. Pass-5 Singularity: 64 Gracefully Layered Crimson Silk Tassel Strands (4 vertical tiers, 49x8 capped tubes!)
	for i in 0 ..< 64 {
		q := (f32(i) - 31.5) / 31.5
		L := f32(i % 4)
		phi := 2.4 * f32(i)
		scol := scale_rgb(silk, 0.84 + 0.12 * math.cos(phi) + 0.035 * L)
		spts: [49]Vec3
		srad: [49]f32
		for k in 0 ..= 48 {
			t := f32(k) / 48.0
			e := t * t * (3.0 - 2.0 * t)
			S := math.sin(math.PI * t)
			R_s := 0.000285 + 0.000105 * (1.0 - e)
			x := q * (0.00805 + 0.0255 * e) + 0.0028 * S + 0.00036 * S * S * math.sin(math.TAU * t + phi)
			z := 0.06205 + (0.0826 - 0.007 * q * q + 0.0011 * math.sin(phi) - 0.00032 * L) * t
			y := R_s + (0.00225 + 0.00038 * L) * (1.0 - e) + 0.00042 * S * S * (0.5 + 0.5 * math.cos(phi))
			spts[k] = p + Vec3{x, y, z}
			srad[k] = R_s
		}
		add_tube_apex(&m, spts[:], srad[:], 8, scol, true, true, false)
	}

	return m
}

// 7B. Lin Cheng's Retired Brass Scale Weight at {+0.26, 0, +0.08} (~50k verts!):
// Chamfered octagonal antique brass Qing weight w/ deepened engraved seal panels & high-relief strokes,
// beaded collar molding (32 beads!), 320x40 twisted 2-harmonic helical brass bail ring,
// and 3-strand 801x10 helically braided cinnabar silk cord w/ double-tasseled 64-seg fluted skirts!
build_keepsake_scale_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 56000)
	reserve(&m.indices, 336000)
	p := Vec3{0.26, 0.0, 0.08}
	add_keepsake_ao(&m, p, 8, 0.0240, 0.0055, math.PI / 8.0)
	brass    := Vec4{0.62, 0.39, 0.14, MAT_GLAZED}
	brass_hi := Vec4{0.84, 0.60, 0.26, MAT_GLAZED}
	bronze   := Vec4{0.31, 0.16, 0.065, MAT_GLAZED}
	bronze_d := Vec4{0.15, 0.085, 0.042, MAT_GLAZED}
	cinnabar := Vec4{0.70, 0.075, 0.04, MAT_MATTE}

	// 1. Chamfered 16-vertex octagonal antique brass weight body w/ 4-tier embossed seal-script strokes!
	{
		oct16: [16][2]f32
		for i in 0 ..< 8 {
			a0 := math.TAU * (f32(i) + 0.5) / 8.0
			ap := math.TAU * (f32((i + 7) % 8) + 0.5) / 8.0
			an := math.TAU * (f32((i + 1) % 8) + 0.5) / 8.0
			c0, s0 := math.cos(a0), math.sin(a0)
			cp, sp := math.cos(ap), math.sin(ap)
			cn, sn := math.cos(an), math.sin(an)
			oct16[i * 2 + 0] = {lerp_f32(c0, cp, 0.08), lerp_f32(s0, sp, 0.08)}
			oct16[i * 2 + 1] = {lerp_f32(c0, cn, 0.08), lerp_f32(s0, sn, 0.08)}
		}

		prof := [9][2]f32{
			{0.0000, 0.0240}, {0.0012, 0.0258}, {0.0040, 0.0260},
			{0.0054, 0.0252}, {0.0070, 0.0258}, {0.0270, 0.0236},
			{0.0305, 0.0218}, {0.0332, 0.0178}, {0.0342, 0.0148},
		}
		band_cols := [8]Vec4{brass_hi, brass, bronze_d, brass_hi, brass, brass_hi, brass, brass_hi}

		for ri in 0 ..< len(prof) - 1 {
			y0, r0 := prof[ri][0], prof[ri][1]
			y1, r1 := prof[ri + 1][0], prof[ri + 1][1]
			bc := band_cols[ri]
			for s in 0 ..< 16 {
				sn := (s + 1) % 16
				p00 := p + Vec3{oct16[s][0] * r0, y0, oct16[s][1] * r0}
				p10 := p + Vec3{oct16[sn][0] * r0, y0, oct16[sn][1] * r0}
				p11 := p + Vec3{oct16[sn][0] * r1, y1, oct16[sn][1] * r1}
				p01 := p + Vec3{oct16[s][0] * r1, y1, oct16[s][1] * r1}
				fc := (s % 2 == 0) ? scale_rgb(bc, 1.15) : bc
				ref_n := Vec3{oct16[s][0] + oct16[sn][0], (r0 - r1) * 8.0, oct16[s][1] + oct16[sn][1]}
				if ri == 4 && s % 2 == 1 {
					q := [4]Vec3{p00, p01, p11, p10}
					ctr := (p00 + p01 + p11 + p10) * 0.25
					n := vec3_norm({oct16[s][0] + oct16[sn][0], 0, oct16[s][1] + oct16[sn][1]})
					ks := [6]f32{0.82, 0.76, 0.68, 0.59, 0.49, 0.37}
					ds := [6]f32{0.0, 0.00038, 0.00038, 0.00084, 0.00084, 0.00052}
					cs := [6]Vec4{brass, brass_hi, bronze, bronze_d, bronze, brass_hi}
					base_q := q
					for b in 0 ..< 6 {
						h: [4]Vec3
						for j in 0 ..< 4 {
							h[j] = ctr + (base_q[j] - ctr) * ks[b] - n * ds[b]
						}
						for j in 0 ..< 4 {
							l := (j + 1) % 4
							emit_quad_oriented(&m, q[j], q[l], h[l], h[j], ref_n, cs[b])
						}
						q = h
					}
					emit_quad_oriented(&m, q[0], q[1], q[2], q[3], ref_n, bronze_d)
					// Pass-5 Singularity: Deepened 4-Tier Chamfered Embossed Seal-Script Strokes (bronze -> brass -> brass_hi)!
					{
						O_s := ctr - n * 0.00052
						U_s := norm_safe((q[3] - q[0]) * 1000.0)
						V_s := norm_safe((q[1] + q[2] - q[0] - q[3]) * 1000.0)
						N_s := norm_safe(vec3_cross(V_s, U_s), n)
						if mesh_dot(N_s, n) < 0 { N_s = -N_s }
						bars := [7][4]f32{
							{ 0.00,  2.48, 1.85, 0.19},
							{-1.66,  1.28, 0.19, 0.92},
							{ 1.66,  1.28, 0.19, 0.92},
							{ 0.00,  1.05, 0.91, 0.18},
							{ 0.00, -0.70, 0.19, 1.38},
							{-1.10, -2.48, 0.75, 0.19},
							{ 1.10, -2.48, 0.75, 0.19},
						}
						r_cfg := [4][2]f32{{-0.000035, 0.0}, {0.000105, 0.0}, {0.000245, 0.000035}, {0.000335, 0.000075}}
						r_col := [3]Vec4{bronze, brass, brass_hi}
						for b_i in 0 ..< 7 {
							cu, cv := bars[b_i][0] * 0.001, bars[b_i][1] * 0.001
							hw, hh := bars[b_i][2] * 0.001, bars[b_i][3] * 0.001
							rpts: [4][4]Vec3
							for rk in 0 ..< 4 {
								h_r, ins := r_cfg[rk][0], r_cfg[rk][1]
								wu, hv := max(hw - ins, f32(0.00004)), max(hh - ins, f32(0.00004))
								rpts[rk][0] = O_s + U_s * (cu - wu) + V_s * (cv - hv) + N_s * h_r
								rpts[rk][1] = O_s + U_s * (cu + wu) + V_s * (cv - hv) + N_s * h_r
								rpts[rk][2] = O_s + U_s * (cu + wu) + V_s * (cv + hv) + N_s * h_r
								rpts[rk][3] = O_s + U_s * (cu - wu) + V_s * (cv + hv) + N_s * h_r
							}
							b_ctr := O_s + U_s * cu + V_s * cv
							for rk in 0 ..< 3 {
								for ci in 0 ..< 4 {
									cn := (ci + 1) % 4
									mid_r := (rpts[rk][ci] + rpts[rk][cn]) * 0.5 - b_ctr
									emit_quad_oriented(&m, rpts[rk][ci], rpts[rk][cn], rpts[rk + 1][cn], rpts[rk + 1][ci], mid_r, r_col[rk])
								}
							}
							cr_c := scale_rgb(brass_hi, 0.91 + 0.025 * f32((s + b_i) % 4))
							emit_quad_oriented(&m, rpts[3][0], rpts[3][1], rpts[3][2], rpts[3][3], N_s, cr_c)
						}
					}
				} else if ri == 5 {
					sub_yr := [4][2]f32{{y0, r0}, {0.02738, 0.02350}, {0.03013, 0.02212}, {y1, r1}}
					sub_c  := [3]Vec4{brass_hi, brass, brass_hi}
					bx := oct16[s][0] + oct16[sn][0]
					bz := oct16[s][1] + oct16[sn][1]
					bl := math.sqrt(bx * bx + bz * bz)
					nx, nz := bx / max(bl, 1e-6), bz / max(bl, 1e-6)
					for st_i in 0 ..< 3 {
						sy0, sr0 := sub_yr[st_i][0], sub_yr[st_i][1]
						sy1, sr1 := sub_yr[st_i + 1][0], sub_yr[st_i + 1][1]
						dy := sy1 - sy0
						ref_s := norm_safe({dy * nx, sr0 - sr1, dy * nz})
						q00 := p + Vec3{oct16[s][0] * sr0, sy0, oct16[s][1] * sr0}
						q10 := p + Vec3{oct16[sn][0] * sr0, sy0, oct16[sn][1] * sr0}
						q11 := p + Vec3{oct16[sn][0] * sr1, sy1, oct16[sn][1] * sr1}
						q01 := p + Vec3{oct16[s][0] * sr1, sy1, oct16[s][1] * sr1}
						sh_c := scale_rgb(sub_c[st_i], 0.88 + 0.035 * f32((7 * s + 3 * st_i) % 6))
						emit_quad_oriented(&m, q00, q01, q11, q10, ref_s, sh_c)
					}
				} else {
					emit_quad_oriented(&m, p00, p01, p11, p10, ref_n, fc)
				}
			}
		}
		for s in 0 ..< 16 {
			sn := (s + 1) % 16
			emit_tri_oriented(&m, p, p + Vec3{oct16[s][0] * 0.0240, 0, oct16[s][1] * 0.0240}, p + Vec3{oct16[sn][0] * 0.0240, 0, oct16[sn][1] * 0.0240}, {0, -1, 0}, bronze)
			emit_tri_oriented(&m, p + Vec3{0, 0.0342, 0}, p + Vec3{oct16[sn][0] * 0.0148, 0.0342, oct16[sn][1] * 0.0148}, p + Vec3{oct16[s][0] * 0.0148, 0.0342, oct16[s][1] * 0.0148}, {0, 1, 0}, brass_hi)
		}
	}

	// 2. Turned Beaded Collar Molding + 32 Raised Gleaming Brass Beads!
	collar_lo := [3][2]f32{{0.0142, 0.0338}, {0.0152, 0.0348}, {0.0150, 0.0360}}
	add_lathe_clean(&m, p, collar_lo[:], 64, brass_hi, false, true)
	inlay_rings := [3][4]f32{{0, 0.0360, 0, 0.0144}, {0, 0.0385, 0, 0.0143}, {0, 0.0410, 0, 0.0144}}
	add_fluted_loft(&m, p, inlay_rings[:], 64, 16, 0.025, 0.0, bronze, bronze_d, false, false)
	for i in 0 ..< 32 {
		a := math.TAU * f32(i) / 32.0
		add_sphere_clean(&m, p + Vec3{0.01435 * math.cos(a), 0.0385, 0.01435 * math.sin(a)}, 0.00082, 6, 10, brass_hi)
	}
	collar_hi := [5][2]f32{{0.0152, 0.0410}, {0.0150, 0.0422}, {0.0102, 0.0434}, {0.0102, 0.0530}, {0.0092, 0.0544}}
	add_lathe_clean(&m, p, collar_hi[:], 64, brass, true, true)

	// 3. Pass-5 Singularity: Twisted 2-Harmonic 3-Lobe Helical Brass Bail Ring (320 x 40 periodic cable, 8 complete twists!)
	{
		BA :: 320; BB :: 40
		C_b := p + Vec3{0, 0.0655, 0}
		bail_pt :: proc(C_b: Vec3, a, b: f32) -> (pos, dir_d: Vec3, cph: f32) {
			R := Vec3{math.cos(a), math.sin(a), 0}
			D := R * math.cos(b) + Vec3{0, 0, math.sin(b)}
			phase := 3.0 * b - 24.0 * a
			cph = math.cos(phase)
			rho := 0.00237 + 0.00019 * cph + 0.00004 * math.cos(2.0 * phase)
			pos = C_b + R * 0.0138 + D * rho
			dir_d = D
			return
		}
		bstart := u32(len(m.verts))
		eps :: f32(0.002)
		for i in 0 ..< BA {
			a := math.TAU * f32(i) / f32(BA)
			for j in 0 ..< BB {
				b := math.TAU * f32(j) / f32(BB)
				pos, D, cph := bail_pt(C_b, a, b)
				pa1, _, _ := bail_pt(C_b, a + eps, b)
				pa0, _, _ := bail_pt(C_b, a - eps, b)
				pb1, _, _ := bail_pt(C_b, a, b + eps)
				pb0, _, _ := bail_pt(C_b, a, b - eps)
				n := norm_safe(vec3_cross((pa1 - pa0) * 1000.0, (pb1 - pb0) * 1000.0), D)
				if mesh_dot(n, D) < 0 { n = -n }
				bc := (cph > 0.50) ? brass_hi : ((cph < -0.65) ? bronze : brass)
				append(&m.verts, Vertex3D{pos, n, bc, {f32(i) / f32(BA), f32(j) / f32(BB)}})
			}
		}
		for i in 0 ..< BA {
			inext := (i + 1) % BA
			r0 := bstart + u32(i * BB)
			r1 := bstart + u32(inext * BB)
			for j in 0 ..< BB {
				jn := (j + 1) % BB
				z3_append_tri_idx(&m, r0 + u32(j), r1 + u32(j), r1 + u32(jn))
				z3_append_tri_idx(&m, r0 + u32(j), r1 + u32(jn), r0 + u32(jn))
			}
		}
	}

	// 4. Pass-5 Singularity: 3-Strand 801x10 Helically Braided Cinnabar Silk Cord + Twin 64-Seg Fluted Skirts!
	{
		spts := make([]Vec3, 801)
		srad := make([]f32,  801)
		defer delete(spts); defer delete(srad)
		for j in 0 ..< 3 {
			for k in 0 ..= 800 {
				t := 3.0 * f32(k) / 800.0
				a := math.TAU * t
				b := math.TAU * (8.0 * t + f32(j) / 3.0)
				U := Vec3{math.cos(a), 0, math.sin(a)}
				T := norm_safe({-0.071628 * math.sin(a), 0.0028, 0.071628 * math.cos(a)})
				V := vec3_cross(T, U)
				spts[k] = p + Vec3{0, 0.0475 + 0.0028 * (t - 1.5), 0} + U * 0.0114 + (U * math.cos(b) + V * math.sin(b)) * 0.00077
				srad[k] = 0.000595 + 0.000015 * math.cos(2.0 * b)
			}
			add_tube_apex(&m, spts, srad, 10, scale_rgb(cinnabar, 0.86 + 0.07 * f32(j)), true, true, false)
		}
	}
	for ts in ([2]f32{-1.0, 1.0}) {
		tpts := [4]Vec3{
			p + {ts * 0.004, 0.044, -0.011},
			p + {ts * 0.008, 0.037, -0.016},
			p + {ts * 0.011, 0.034, -0.022},
			p + {ts * 0.013, 0.029, -0.025},
		}
		trad := [4]f32{0.0013, 0.0012, 0.0011, 0.00085}
		add_tube_path(&m, tpts[:], trad[:], 12, cinnabar, true)
		add_sphere_clean(&m, tpts[3], 0.00135, 6, 10, scale_rgb(cinnabar, 0.84))

		T_sk := tpts[3]
		sk_rings := [7][2]f32{
			{0.00065, 0.00090}, {0.00140, 0.00112}, {0.00210, 0.00098},
			{0.00320, 0.00152}, {0.00550, 0.00190}, {0.00760, 0.00212}, {0.00920, 0.00230},
		}
		SS :: 64
		spos: [7 * SS]Vec3
		sref: [7 * SS]Vec3
		for ri in 0 ..< 7 {
			down, r0 := sk_rings[ri][0], sk_rings[ri][1]
			t_s := down / 0.0092
			for j in 0 ..< SS {
				a := math.TAU * f32(j) / f32(SS)
				w_a := a + ts * 0.38 * t_s
				rp := r0 * (1.0 + 0.095 * math.cos(8.0 * a))
				idx := ri * SS + j
				spos[idx] = T_sk + Vec3{
					ts * 0.0012 * t_s * t_s + rp * math.cos(w_a),
					-down - 0.00024 * t_s * t_s * math.cos(8.0 * a),
					-0.0010 * t_s + rp * math.sin(w_a),
				}
				sref[idx] = {math.cos(w_a), 0, math.sin(w_a)}
			}
		}
		// Part A: Brass collar binding (rings 0..1, MAT_GLAZED)
		{
			b_s := u32(len(m.verts))
			for ri in 0 ..< 2 {
				for j in 0 ..< SS {
					jp, jn := (j + SS - 1) % SS, (j + 1) % SS
					idx := ri * SS + j
					d_lo := (spos[SS + j] - spos[j]) * 1000.0
					d_ci := (spos[ri * SS + jn] - spos[ri * SS + jp]) * 1000.0
					n := norm_safe(vec3_cross(d_lo, d_ci), sref[idx])
					if mesh_dot(n, sref[idx]) < 0 { n = -n }
					append(&m.verts, Vertex3D{spos[idx], n, brass_hi, {f32(j) / f32(SS), f32(ri)}})
				}
			}
			for j in 0 ..< SS {
				jn := (j + 1) % SS
				z3_append_tri_idx(&m, b_s + u32(j), b_s + u32(jn), b_s + u32(SS + jn))
				z3_append_tri_idx(&m, b_s + u32(j), b_s + u32(SS + jn), b_s + u32(SS + j))
			}
		}
		// Part B: Fluted cinnabar silk skirt (rings 1..6, MAT_MATTE)
		{
			k_s := u32(len(m.verts))
			for ri in 1 ..< 7 {
				r_lo, r_hi := max(ri - 1, 1), min(ri + 1, 6)
				t_s := sk_rings[ri][0] / 0.0092
				for j in 0 ..< SS {
					jp, jn := (j + SS - 1) % SS, (j + 1) % SS
					a := math.TAU * f32(j) / f32(SS)
					idx := ri * SS + j
					d_lo := (spos[r_hi * SS + j] - spos[r_lo * SS + j]) * 1000.0
					d_ci := (spos[ri * SS + jn] - spos[ri * SS + jp]) * 1000.0
					n := norm_safe(vec3_cross(d_lo, d_ci), sref[idx])
					if mesh_dot(n, sref[idx]) < 0 { n = -n }
					sc := scale_rgb(cinnabar, 0.78 + 0.22 * math.cos(8.0 * a) + 0.10 * t_s)
					append(&m.verts, Vertex3D{spos[idx], n, sc, {f32(j) / f32(SS), t_s}})
				}
			}
			for rl in 0 ..< 5 {
				r0 := k_s + u32(rl * SS)
				r1 := r0 + u32(SS)
				for j in 0 ..< SS {
					jn := (j + 1) % SS
					z3_append_tri_idx(&m, r0 + u32(j), r0 + u32(jn), r1 + u32(jn))
					z3_append_tri_idx(&m, r0 + u32(j), r1 + u32(jn), r1 + u32(j))
				}
			}
			hem_c := T_sk + Vec3{ts * 0.0012, -0.0092, -0.0010}
			hc_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{hem_c, {0, -1, 0}, scale_rgb(cinnabar, 0.72), {0.5, 0.5}})
			hrim := u32(len(m.verts))
			for j in 0 ..< SS {
				append(&m.verts, Vertex3D{spos[6 * SS + j], {0, -1, 0}, scale_rgb(cinnabar, 0.72), {0.5, 0.5}})
			}
			for j in 0 ..< SS {
				jn := (j + 1) % SS
				z3_append_tri_idx(&m, hc_i, hrim + u32(j), hrim + u32(jn))
			}
		}
	}

	return m
}

// 7C. Old Iron-Back Gao's Hexagonal Bamboo Storm Lantern at {+0.48, 0, +0.34} (~52k verts, synced to point light!):
// Carved dark cedar pagoda cap & base, 112x84 sculpted organic tapering flame core + 96-seg brass wick sleeve,
// 192x10 modulated interlaced bamboo lattice hoops + 14-side ribs, 48 truly open chamfered pierced diamond pagoda windows,
// 192-sample scalloped sweeping upturned pagoda eaves, 3-tier vented brass louvers & 48-span hammered brass handle!
build_keepsake_lantern_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 56000)
	reserve(&m.indices, 336000)
	p := Vec3{0.48, 0.0, 0.34}
	add_keepsake_ao(&m, p, 6, 0.0680, 0.0080, math.PI / 6.0)
	cedar     := Vec4{0.21, 0.125, 0.072, MAT_WOOD}
	cedar_hi  := Vec4{0.31, 0.195, 0.112, MAT_WOOD}
	bamboo    := Vec4{0.68, 0.48, 0.23, MAT_BAMBOO}
	bamboo_lt := Vec4{0.80, 0.61, 0.32, MAT_BAMBOO}
	brass     := Vec4{0.76, 0.54, 0.21, MAT_GLAZED}
	brass_dk  := Vec4{0.42, 0.27, 0.11, MAT_GLAZED}

	add_hex_tier :: proc(m: ^Mesh_Data, base: Vec3, r_bot, r_top, h: f32, col: Vec4, cap_bot, cap_top: bool) {
		for i in 0 ..< 6 {
			a0 := math.TAU * f32(i) / 6.0 + math.PI / 6.0
			a1 := math.TAU * f32(i + 1) / 6.0 + math.PI / 6.0
			am := math.TAU * (f32(i) + 0.5) / 6.0 + math.PI / 6.0
			b0 := base + Vec3{math.cos(a0) * r_bot, 0, math.sin(a0) * r_bot}
			b1 := base + Vec3{math.cos(a1) * r_bot, 0, math.sin(a1) * r_bot}
			t0 := base + Vec3{math.cos(a0) * r_top, h, math.sin(a0) * r_top}
			t1 := base + Vec3{math.cos(a1) * r_top, h, math.sin(a1) * r_top}
			ref := Vec3{math.cos(am), (r_bot - r_top) / max(h, 0.001), math.sin(am)}
			emit_quad_oriented(m, b0, t0, t1, b1, ref, scale_rgb(col, (i % 2 == 0) ? 1.04 : 0.94))
			if cap_bot {
				emit_tri_oriented(m, base, b0, b1, {0, -1, 0}, scale_rgb(col, 0.78))
			}
			if cap_top {
				emit_tri_oriented(m, base + Vec3{0, h, 0}, t1, t0, {0, 1, 0}, scale_rgb(col, 1.06))
			}
		}
	}
	tier :: proc(m: ^Mesh_Data, p: Vec3, y, r, R, h: f32, c: Vec4, b := false, t := false) {
		add_hex_tier(m, p + Vec3{0, y, 0}, r, R, h, c, b, t)
	}
	hex_point :: proc(base: Vec3, t_hex, r_scale, y: f32) -> Vec3 {
		seg := int(math.floor(t_hex)) % 6
		f := t_hex - math.floor(t_hex)
		a0 := math.TAU * f32(seg) / 6.0 + math.PI / 6.0
		a1 := math.TAU * f32((seg + 1) % 6) / 6.0 + math.PI / 6.0
		x := lerp_f32(math.cos(a0), math.cos(a1), f) * r_scale
		z := lerp_f32(math.sin(a0), math.sin(a1), f) * r_scale
		return base + Vec3{x, y, z}
	}

	// 1. Stepped Carved Dark Cedar Hexagonal Base Plinth (y = 0.000..0.028)
	tier(&m, p, 0.000, 0.068, 0.073, 0.004, cedar, true, false)
	tier(&m, p, 0.004, 0.073, 0.075, 0.004, cedar_hi)
	tier(&m, p, 0.008, 0.075, 0.072, 0.003, cedar)
	tier(&m, p, 0.011, 0.072, 0.072, 0.009, cedar_hi)
	tier(&m, p, 0.020, 0.072, 0.075, 0.002, cedar)
	tier(&m, p, 0.022, 0.075, 0.068, 0.006, cedar_hi, false, true)

	// 2. Pass-5 Singularity: Inner Brass Candle Cup + 96-Seg Brass Wick Sleeve + 112x84 Sculpted Organic Flame Core!
	{
		cup_p := [6][2]f32{{0.028, 0.054}, {0.030, 0.058}, {0.034, 0.059}, {0.041, 0.058}, {0.043, 0.060}, {0.045, 0.060}}
		cup_c := [5]Vec4{brass_dk, brass, brass_dk, brass, brass}
		for i in 0 ..< 5 {
			tier(&m, p, cup_p[i][0], cup_p[i][1], cup_p[i + 1][1], cup_p[i + 1][0] - cup_p[i][0], cup_c[i])
		}
		tier(&m, p, 0.045, 0.060, 0.057, 0.001, brass, false, true)
		// 96-seg capped brass wick sleeve centered inside lantern base
		wick_p := [4][2]f32{{0.012, 0.045}, {0.014, 0.047}, {0.011, 0.050}, {0.010, 0.054}}
		add_lathe_clean(&m, p, wick_p[:], 96, brass, true, true)
		// 112 x 84 sculpted organic tapering teardrop glowing flame core (MAT_EMISSIVE)
		FN :: 112; FR :: 84
		fpos := make([]Vec3, (FR + 1) * FN)
		fref := make([]Vec3, (FR + 1) * FN)
		fcol := make([]Vec4, (FR + 1) * FN)
		defer delete(fpos); defer delete(fref); defer delete(fcol)
		for i in 0 ..= FR {
			t := f32(i) / f32(FR)
			y := 0.046 + 0.126 * t
			s_pi := math.sin(math.PI * t)
			r := (0.006 + 0.034 * s_pi) * (1.0 - 0.72 * t * t * t)
			g := math.exp(-12.0 * (t - 0.43) * (t - 0.43))
			fc := Vec4{0.94 + 0.06 * g, 0.39 + 0.43 * g, 0.095 + 0.28 * g, MAT_EMISSIVE}
			ox := 0.006 * t * t * math.sin(8.0 * t)
			oz := 0.003 * t * t * math.sin(11.0 * t)
			for s in 0 ..< FN {
				a := math.TAU * f32(s) / f32(FN)
				ca, sa := math.cos(a), math.sin(a)
				R := r * (1.0 + 0.065 * math.sin(3.0 * a + 7.0 * t) * s_pi)
				idx := i * FN + s
				fpos[idx] = p + Vec3{R * ca + ox, y, R * sa + oz}
				fref[idx] = {ca, 0, sa}
				fcol[idx] = fc
			}
		}
		z3_add_wrapped_grid(&m, FN, FR, fpos, fref, fcol, true, false)
	}

	// 3. Pass-5 Singularity: Interlaced Bamboo Lattice Weave (12 x 14-Side Ribs + 12 x 192x10 Modulated Hoops)!
	for k in 0 ..< 12 {
		t_h := f32(k) * 0.5
		is_corner := (k % 2 == 0)
		rb: f32 = is_corner ? 0.0026 : 0.00145
		rc := is_corner ? cedar_hi : bamboo
		add_cylinder_between(&m, hex_point(p, t_h, 0.064, 0.026), hex_point(p, t_h, 0.064, 0.174), rb, rb, 14, rc, true)
	}
	for h in 0 ..< 12 {
		q: [192]Vec3
		r: [192]f32
		for j in 0 ..< 192 {
			t := 6.0 * f32(j) / 192.0
			w := math.cos(math.TAU * t + math.PI * f32(h))
			q[j] = hex_point(p, t, 0.064 + 0.0036 * w, 0.034 + 0.012 * f32(h))
			r[j] = 0.001015 + 0.000035 * math.cos(8.0 * math.TAU * t)
		}
		add_tube_apex(&m, q[:], r[:], 10, (h % 2 == 0) ? bamboo_lt : bamboo, false, false, true)
	}

	// 4. Stepped Dark Cedar Pagoda Cap w/ TRULY OPEN 48 Chamfered Pierced Diamond Fretwork Windows & Sweeping Eaves!
	tier(&m, p, 0.172, 0.068, 0.077, 0.008, cedar, true, false)
	tier(&m, p, 0.180, 0.077, 0.074, 0.003, cedar_hi)
	// Thin lower/upper collar rails ONLY (solid backing deleted so all 48 diamond windows are genuinely open!)
	tier(&m, p, 0.1830, 0.074, 0.077, 0.0009, cedar)
	tier(&m, p, 0.1911, 0.077, 0.077, 0.0009, cedar)
	{
		Y := Vec3{0, 1, 0}
		d_f :: f32(0.06655)
		d_b :: f32(0.06655 - 0.00018)
		d_r :: f32(0.06595)
		out_xy := [8][2]f32{
			{ 0.000,  0.0036}, { 0.004,  0.0036}, { 0.004,  0.0000}, { 0.004, -0.0036},
			{ 0.000, -0.0036}, {-0.004, -0.0036}, {-0.004,  0.0000}, {-0.004,  0.0036},
		}
		in_xy := [8][2]f32{
			{ 0.00000,  0.00255}, { 0.001425,  0.001275}, { 0.00285,  0.00000}, { 0.001425, -0.001275},
			{ 0.00000, -0.00255}, {-0.001425, -0.001275}, {-0.00285,  0.00000}, {-0.001425,  0.001275},
		}
		for i in 0 ..< 6 {
			a := math.PI * f32(i + 1) / 3.0
			N := Vec3{math.cos(a), 0, math.sin(a)}
			T := Vec3{-math.sin(a), 0, math.cos(a)}
			for c in 0 ..< 8 {
				x0 := (f32(c) - 3.5) * 0.008
				yc :: f32(0.1875)
				ctr_f := p + N * d_f + T * x0 + Y * yc
				of, or_, inf, inb, inr: [8]Vec3
				for k in 0 ..< 8 {
					of[k]  = p + N * d_f + T * (x0 + out_xy[k][0]) + Y * (yc + out_xy[k][1])
					or_[k] = p + N * d_r + T * (x0 + out_xy[k][0]) + Y * (yc + out_xy[k][1])
					inf[k] = p + N * d_f + T * (x0 + in_xy[k][0])  + Y * (yc + in_xy[k][1])
					inb[k] = p + N * d_b + T * (x0 + 0.90 * in_xy[k][0]) + Y * (yc + 0.90 * in_xy[k][1])
					inr[k] = p + N * d_r + T * (x0 + 0.90 * in_xy[k][0]) + Y * (yc + 0.90 * in_xy[k][1])
				}
				for k in 0 ..< 8 {
					kn := (k + 1) % 8
					emit_tri_oriented(&m, of[k], of[kn], inf[kn], N, cedar_hi)
					emit_tri_oriented(&m, of[k], inf[kn], inf[k], N, cedar_hi)
					emit_tri_oriented(&m, or_[k], inr[kn], or_[kn], -N, cedar)
					emit_tri_oriented(&m, or_[k], inr[k], inr[kn], -N, cedar)
					in_ref := norm_safe(ctr_f - (inf[k] + inf[kn]) * 0.5)
					// Chamfered front bevel ring (d_f -> d_b) + straight aperture depth walls (d_b -> d_r)
					emit_quad_oriented(&m, inf[k], inf[kn], inb[kn], inb[k], norm_safe(N + in_ref), cedar_hi)
					emit_quad_oriented(&m, inb[k], inb[kn], inr[kn], inr[k], in_ref, cedar)
				}
				emit_quad_oriented(&m, of[7], of[1], or_[1], or_[7],  Y, cedar_hi)
				emit_quad_oriented(&m, of[3], of[5], or_[5], or_[3], -Y, cedar)
				if c == 0 {
					emit_quad_oriented(&m, of[5], of[7], or_[7], or_[5], -T, cedar)
				}
				if c == 7 {
					emit_quad_oriented(&m, of[1], of[3], or_[3], or_[1],  T, cedar)
				}
			}
		}
	}
	// Pass-5 Singularity: Sweeping Upturned Scalloped Dark Cedar Pagoda Eaves (192 samples = 6 faces x 32 spans!)
	{
		EN :: 192
		Y := Vec3{0, 1, 0}
		egrid: [6][EN]Vec3
		for j in 0 ..< EN {
			t := f32(j) / 32.0
			f := t - math.floor(t)
			s_e := abs(2.0 * f - 1.0)
			k := s_e * s_e * s_e * s_e
			sf := math.sin(math.PI * f)
			e_wave := 0.00032 * sf * sf * math.cos(16.0 * math.PI * f)
			egrid[0][j] = hex_point(p, t, 0.077, 0.192)
			egrid[1][j] = hex_point(p, t, 0.076, 0.194 + 0.005 * k)
			egrid[2][j] = hex_point(p, t, 0.073, 0.195 + 0.006 * k + e_wave)
			egrid[3][j] = hex_point(p, t, 0.065, 0.196 + 0.003 * k + e_wave)
			egrid[4][j] = hex_point(p, t, 0.056, 0.202 + 0.0008 * k)
			egrid[5][j] = hex_point(p, t, 0.050, 0.206)
		}
		ecols := [5]Vec4{cedar, cedar_hi, cedar, cedar, cedar_hi}
		for ri in 0 ..< 5 {
			for j in 0 ..< EN {
				jn := (j + 1) % EN
				a_r := math.TAU * (f32(j) + 0.5) / f32(EN) + math.PI / 6.0
				ref := (ri == 0) ? Vec3{math.cos(a_r), 0, math.sin(a_r)} : Y
				emit_tri_oriented(&m, egrid[ri][j], egrid[ri + 1][j], egrid[ri + 1][jn], ref, ecols[ri])
				emit_tri_oriented(&m, egrid[ri][j], egrid[ri + 1][jn], egrid[ri][jn], ref, ecols[ri])
			}
		}
		top_c := p + Vec3{0, 0.206, 0}
		top_col := scale_rgb(cedar_hi, 1.06)
		for j in 0 ..< EN {
			jn := (j + 1) % EN
			emit_tri_oriented(&m, top_c, egrid[5][jn], egrid[5][j], Y, top_col)
		}
	}
	for i in 0 ..< 3 {
		y := 0.206 + 0.006 * f32(i)
		tier(&m, p, y, 0.034, 0.044, 0.002, brass_dk, i == 0, false)
		tier(&m, p, y + 0.002, 0.044, 0.034, 0.004, brass, false, i == 2)
	}
	add_sphere_clean(&m, p + {0, 0.227, 0}, 0.008, 6, 12, brass)

	// 5. 48-Span Arched Hammered Brass Carrying Handle + Fitted Brass Ear Lugs
	for s in ([2]f32{-1.0, 1.0}) {
		add_sphere_clean(&m, p + {s * 0.064, 0.192, 0}, 0.0065, 8, 14, brass)
	}
	BAIL_N :: 48
	bpts: [BAIL_N + 1]Vec3
	brad: [BAIL_N + 1]f32
	for i in 0 ..= BAIL_N {
		a := math.PI * f32(i) / f32(BAIL_N)
		bpts[i] = p + {math.cos(a) * 0.064, 0.192 + math.sin(a) * 0.076, 0.0}
		brad[i] = 0.0036 + 0.0008 * math.sin(a)
	}
	add_tube_path(&m, bpts[:], brad[:], 14, brass, true)

	return m
}
