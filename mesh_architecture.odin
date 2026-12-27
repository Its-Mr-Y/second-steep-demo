package tea_merchant

import "core:math"

// =========================================================================
// MID-QING ARCHITECTURE, BRIDGES, INN, PAIFANG, OVERLOOK & SECRETS
// =========================================================================

// =========================================================================
// 0. GROUNDING (PR #3 & PR #11), WINDING & SCULPTURAL MICRO-HELPERS
// =========================================================================

// Samples terrain_height across a dense rotated footprint grid and guarantees
// the beveled foundation extends at least 0.58m below the lowest local terrain point!
@(private)
add_grounded_box :: proc(
	m: ^Mesh_Data,
	center_xz: Vec3,
	w, d, top_y, legacy_bot_y, yaw: f32,
	col: Vec4,
) {
	hx := w * 0.5
	hz := d * 0.5
	h_min := terrain_height(center_xz.x, center_xz.z)
	nx := clamp(int(math.ceil(w / 0.45)), 4, 10)
	nz := clamp(int(math.ceil(d / 0.45)), 4, 10)
	for iz in 0 ..= nz {
		fz := -hz + d * f32(iz) / f32(nz)
		for ix in 0 ..= nx {
			fx := -hx + w * f32(ix) / f32(nx)
			wp := Vec3{center_xz.x, 0, center_xz.z} + rot_y({fx, 0, fz}, yaw)
			h_min = min(h_min, terrain_height(wp.x, wp.z))
		}
	}
	bev := min(f32(0.014), min(w, d) * 0.035)
	bot := min(legacy_bot_y, min(h_min - 0.58 - bev, top_y - 0.08))
	h := max(top_y - bot, 0.06)
	add_box(m, {center_xz.x, top_y - h * 0.5, center_xz.z}, {w, h, d}, yaw, col)
}

// Degenerate-safe oriented quad guaranteeing outward normal alignment with `expected_n`.
@(private)
add_arch_quad :: proc(m: ^Mesh_Data, a, b, c, d, expected_n: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a) + vec3_cross(c - a, d - a)
	if mesh_dot(raw, raw) < 1e-14 {
		return
	}
	n := vec3_norm(raw)
	if mesh_dot(n, expected_n) < 0 {
		n = -n
		add_quad_normals(m, a, d, c, b, n, n, n, n, col)
	} else {
		add_quad_normals(m, a, b, c, d, n, n, n, n, col)
	}
}

// Degenerate-safe oriented triangle guaranteeing outward normal alignment with `expected_n`.
@(private="file")
add_arch_tri :: proc(m: ^Mesh_Data, a, b, c, expected_n: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a)
	if mesh_dot(raw, raw) < 1e-14 {
		return
	}
	n := vec3_norm(raw)
	if mesh_dot(n, expected_n) < 0 {
		n = -n
		add_tri_normals(m, a, c, b, n, n, n, col)
	} else {
		add_tri_normals(m, a, b, c, n, n, n, col)
	}
}

// Self-contained smooth oriented torus with verified outward winding (for Shishi brocade balls & door rings).
@(private="file")
add_arch_torus :: proc(
	m: ^Mesh_Data,
	center, axis_u, axis_v: Vec3,
	major_r, minor_r: f32,
	maj_segs, min_segs: int,
	col: Vec4,
) {
	if maj_segs < 4 || min_segs < 4 || major_r < 1e-5 || minor_r < 1e-5 {
		return
	}
	u := vec3_norm(axis_u)
	v_proj := axis_v - u * mesh_dot(axis_v, u)
	v := (mesh_dot(v_proj, v_proj) > 1e-8) ? vec3_norm(v_proj) : vec3_norm(vec3_cross(u, abs(u.y) < 0.9 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}))
	w := vec3_cross(u, v)

	start := u32(len(m.verts))
	for i in 0 ..< maj_segs {
		a := math.TAU * f32(i) / f32(maj_segs)
		rad := u * math.cos(a) + v * math.sin(a)
		rc := center + rad * major_r
		for j in 0 ..< min_segs {
			b := math.TAU * f32(j) / f32(min_segs)
			nrm := vec3_norm(rad * math.cos(b) + w * math.sin(b))
			append(&m.verts, Vertex3D{rc + nrm * minor_r, nrm, col, {f32(i) / f32(maj_segs), f32(j) / f32(min_segs)}})
		}
	}
	stride := u32(min_segs)
	for i in 0 ..< maj_segs {
		inext := (i + 1) % maj_segs
		r0 := start + u32(i) * stride
		r1 := start + u32(inext) * stride
		for j in 0 ..< min_segs {
			jn := (j + 1) % min_segs
			a0 := r0 + u32(j)
			a1 := r0 + u32(jn)
			b0 := r1 + u32(j)
			b1 := r1 + u32(jn)
			append(&m.indices, a0, b0, b1, a0, b1, a1)
		}
	}
}

// Shared indexed 24-sector smooth relief surface (used by 24-seg double-tier blooming lotus finials & bixi water spouts).
@(private="file")
add_arch_bloom :: proc(m: ^Mesh_Data, p: [16][24]Vec3, rows: int, c: [16]Vec4) {
	if rows < 2 {
		return
	}
	off := u32(len(m.verts))
	for j in 0 ..< rows {
		j0 := max(j - 1, 0)
		j1 := min(j + 1, rows - 1)
		for k in 0 ..< 24 {
			u := (k + 23) % 24
			v := (k + 1) % 24
			dj := p[j1][k] - p[j0][k]
			dk := p[j][v] - p[j][u]
			raw := vec3_cross(dj, dk)
			n := (mesh_dot(raw, raw) > 1e-14) ? vec3_norm(raw) : Vec3{0, 1, 0}
			append(&m.verts, Vertex3D{p[j][k], n, c[j], {f32(k) / 24.0, f32(j) / f32(rows - 1)}})
			if j > 0 {
				a := off + u32((j - 1) * 24 + k)
				b := off + u32((j - 1) * 24 + v)
				append(&m.indices, a, a + 24, b + 24, a, b + 24, b)
			}
		}
	}
}

// Wraps mesh.odin's add_rope_coil and rotates the generated vertices/normals around Z by 90 deg
// then around Y by `yaw` so the helical 3-strand rope coils cleanly around a horizontal X-axis drum!
@(private)
add_rope_coil_horiz_x :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	radius, tube_r: f32,
	turns: int,
	pitch_x, yaw: f32,
	col: Vec4,
) {
	v0 := len(m.verts)
	add_rope_coil(m, {0, 0, 0}, radius, tube_r, turns, pitch_x, col)
	for i in v0 ..< len(m.verts) {
		p := rot_z(m.verts[i].pos, math.PI * 0.5)
		n := rot_z(m.verts[i].normal, math.PI * 0.5)
		m.verts[i].pos = center + rot_y(p, yaw)
		m.verts[i].normal = vec3_norm(rot_y(n, yaw))
	}
}

// 24-segment double-tier blooming lotus-bud stone/bronze finial with phase-shifted overlapping
// cupped petals, sculpted stepped calyx collar & jewel bead tip (shared indexed surface, zero pole degens!).
@(private)
add_lotus_finial_sculpted :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	scale, yaw: f32,
	body_col, highlight_col: Vec4,
) {
	s := max(scale, 0.05)
	p: [16][24]Vec3
	c: [16]Vec4
	// (radius, height, cupped petal relief amplitude): two overlapping phase-shifted lotus tiers + jewel bead tip
	q := [13][3]f32{
		{0.145, 0.000, 0.000},
		{0.158, 0.018, 0.000},
		{0.112, 0.056, 0.000},
		{0.138, 0.105, 0.011},
		{0.151, 0.150, 0.019},
		{0.141, 0.190, 0.021},
		{0.122, 0.220, 0.012},
		{0.106, 0.246, 0.015},
		{0.078, 0.274, 0.013},
		{0.044, 0.298, 0.006},
		{0.018, 0.312, 0.000},
		{0.024, 0.330, 0.000},
		{0.009, 0.352, 0.000},
	}
	for j in 0 ..< 13 {
		c[j] = (j == 1 || j == 5 || j == 8 || j >= 11) ? highlight_col : body_col
		phase: f32 = (j >= 7) ? math.PI : 0.0
		for k in 0 ..< 24 {
			a := math.TAU * f32(k) / 24.0
			f := math.cos(8.0 * a + phase)
			r := q[j][0] + q[j][2] * f
			p[j][k] = base + Vec3{r * math.cos(a + yaw), q[j][1] + 0.48 * q[j][2] * f, r * math.sin(a + yaw)} * s
		}
	}
	top_ring := u32(len(m.verts)) + 12 * 24
	add_arch_bloom(m, p, 13, c)
	apex_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{base + Vec3{0, 0.356 * s, 0}, {0, 1, 0}, highlight_col, {0.5, 1.0}})
	for k in 0 ..< 24 {
		append(&m.indices, apex_idx, top_ring + u32((k + 1) % 24), top_ring + u32(k))
	}
}

// Sculpted circular lotus-boss wadang eave medallion + alternating stepped dishui drip-tile lip flange
// bridging between consecutive barrel-tile ribs along sweeping Qing eaves!
@(private="file")
add_arch_eave_medallion :: proc(
	m: ^Mesh_Data,
	c, dn, up: Vec3,
	r: f32,
	glaze, gold: Vec4,
	prev: ^Vec3,
	k: int,
) {
	z := vec3_norm(dn)
	x_raw := vec3_cross(up, z)
	x := (mesh_dot(x_raw, x_raw) > 1e-10) ? vec3_norm(x_raw) : Vec3{1, 0, 0}
	y := vec3_norm(vec3_cross(z, x))
	o := c + y * (0.34 * r)

	// Sculpted circular wadang drum + raised lotus-boss medallion face
	add_cylinder_between(m, o - z * 0.012, o + z * 0.028, r * 1.07, r * 1.04, 8, glaze, true)
	add_cylinder_between(m, o + z * 0.024, o + z * 0.044, r * 0.64, r * 0.38, 8, gold, true)

	// Stepped dishui (water-drop) triangular drip-tile lip flange in the trough between barrel ribs!
	if k > 0 {
		span := c - prev^
		span_len := math.sqrt(mesh_dot(span, span))
		if span_len > r * 2.25 {
			d := span / span_len
			a := prev^ + d * (1.06 * r)
			b := c - d * (1.06 * r)
			mid := (a + b) * 0.5
			lip_z := z * 0.036
			lip_back := -z * 0.008
			drop_h := y * (r * 0.78)
			step_h := y * (r * 0.30)

			tip_f := mid + lip_z - drop_h
			a_s := a + lip_z - step_h
			b_s := b + lip_z - step_h
			add_arch_quad(m, a + lip_back, b + lip_back, b + lip_z, a + lip_z, y, glaze)
			add_arch_quad(m, a + lip_z, b + lip_z, b_s, a_s, z, glaze)
			add_arch_tri(m, a_s, b_s, tip_f, z, gold)
			add_arch_tri(m, a + lip_back, tip_f, b + lip_back, -z, glaze)
		}
	}
	prev^ = c
}

// Radially fanned upturned flying corner rafters (feiyan) + scalloped cedar eave soffit purlins
// supporting every sweeping Qing gable & pavilion roof corner!
@(private="file")
add_feiyan_rafters :: proc(
	m: ^Mesh_Data,
	o: Vec3,
	yaw, hw, hd, rise, s: f32,
	wood: Vec4,
	pav: bool,
	inner_span := f32(0.0),
) {
	cedar := Vec4{min(wood.x * 1.15, 1.0), min(wood.y * 1.08, 1.0), min(wood.z * 0.96, 1.0), wood.w}
	for k in 0 ..< 9 {
		p: [5]Vec3
		r: [5]f32
		for j in 0 ..= 4 {
			t := f32(j) / 4.0
			v := 0.72 + 0.255 * t
			u := (0.64 + 0.095 * f32(k % 4)) * (0.86 + 0.14 * t)
			if k >= 4 { u = -u }
			if k == 8 {
				u = 1.88 * t - 0.94
				v = 0.89
			}
			q: Vec3
			if pav {
				u2 := u * u
				v2 := v * v
				if inner_span > 0.01 {
					d := lerp_f32(inner_span, hw, v) * (1.0 + 0.05 * u2 * v)
					q = o + rot_y({u * d, rise * (1.0 - 1.38 * v + 0.38 * v2 + 0.42 * u2 * u2 * v2), d}, yaw)
				} else {
					d := hw * v * (1.0 + 0.06 * u2 * v)
					q = o + rot_y({u * d, rise * (1.0 - 1.38 * v + 0.38 * v2 + 0.34 * u2 * u2 * v2), d}, yaw)
				}
			} else {
				q = qing_roof_pt(o, yaw, hw, hd, rise, 0.34, u, v, s)
			}
			depth: f32 = pav ? 0.095 : 0.105
			r[j] = clamp(min(hw, hd) * (0.016 + 0.004 * t), f32(0.018), f32(0.042))
			if k == 8 {
				r[j] = 0.031 + 0.006 * math.cos(8.0 * math.PI * t)
				depth += 0.036
			}
			p[j] = q - Vec3{0, depth, 0}
		}
		add_tube_path(m, p[:], r[:], 5, cedar, true)
	}
}

// Pierced 5-petal carved wooden lotus hanging pendant drop (chuilian) anchored cleanly upward
// into the eave/gable beam via continuous carved fascia strip, mortise tenon & openwork queti spandrels!
@(private="file")
add_lotus_fret_drop :: proc(m: ^Mesh_Data, o: Vec3, yaw, w, h: f32, lift := f32(0.052)) {
	wood   := Vec4{0.365, 0.118, 0.060, MAT_WOOD}
	edge   := Vec4{0.535, 0.220, 0.094, MAT_WOOD}
	recess := Vec4{0.255, 0.074, 0.039, MAT_WOOD}
	bead   := Vec4{0.602, 0.283, 0.121, MAT_WOOD}
	N :: 10
	// Crisp 5-petal pierced lotus ring (10 radial vertices = 5 outer lobes + 5 inner valleys; shared indexed rings!)
	f_in, f_out, b_in, b_out: [N]Vec3
	for i in 0 ..< N {
		a := math.TAU * f32(i) / f32(N)
		sx, sz := math.sin(a), math.cos(a)
		r_in := 0.46 + 0.10 * math.cos(5.0 * a)
		y_in  := h * (0.5 * sz * r_in - 0.5)
		y_out := h * (0.5 * sz - 0.5) - ((sz < 0) ? (h * 0.17 * sz * sz * sz * sz) : 0.0)
		f_in[i]  = o + rot_y({w * sx * r_in, y_in,   0.015}, yaw)
		f_out[i] = o + rot_y({w * sx,        y_out,  0.015}, yaw)
		b_in[i]  = o + rot_y({w * sx * r_in, y_in,  -0.015}, yaw)
		b_out[i] = o + rot_y({w * sx,        y_out, -0.015}, yaw)
	}
	fwd := rot_y({0, 0, 1}, yaw)
	// Shared front face (20 verts) & back face (20 verts)
	f_off := u32(len(m.verts))
	for i in 0 ..< N {
		append(&m.verts, Vertex3D{f_in[i], fwd, wood, {0, 0}}, Vertex3D{f_out[i], fwd, edge, {1, 0}})
	}
	b_off := u32(len(m.verts))
	for i in 0 ..< N {
		append(&m.verts, Vertex3D{b_in[i], -fwd, wood, {0, 0}}, Vertex3D{b_out[i], -fwd, edge, {1, 0}})
	}
	for i in 0 ..< N {
		j := (i + 1) % N
		fi0, fo0 := f_off + u32(i * 2), f_off + u32(i * 2 + 1)
		fi1, fo1 := f_off + u32(j * 2), f_off + u32(j * 2 + 1)
		append(&m.indices, fi0, fi1, fo1, fi0, fo1, fo0)
		bi0, bo0 := b_off + u32(i * 2), b_off + u32(i * 2 + 1)
		bi1, bo1 := b_off + u32(j * 2), b_off + u32(j * 2 + 1)
		append(&m.indices, bi0, bo0, bo1, bi0, bo1, bi1)
	}
	// Outer & inner pierced carved rim walls
	o_off := u32(len(m.verts))
	for i in 0 ..< N {
		a := math.TAU * f32(i) / f32(N)
		rn := rot_y({math.sin(a), math.cos(a), 0}, yaw)
		append(&m.verts, Vertex3D{f_out[i], rn, edge, {0, 0}}, Vertex3D{b_out[i], rn, edge, {0, 1}})
	}
	i_off := u32(len(m.verts))
	for i in 0 ..< N {
		a := math.TAU * f32(i) / f32(N)
		rn := rot_y({-math.sin(a), -math.cos(a), 0}, yaw)
		append(&m.verts, Vertex3D{f_in[i], rn, wood, {0, 0}}, Vertex3D{b_in[i], rn, wood, {0, 1}})
	}
	for i in 0 ..< N {
		j := (i + 1) % N
		of0, ob0 := o_off + u32(i * 2), o_off + u32(i * 2 + 1)
		of1, ob1 := o_off + u32(j * 2), o_off + u32(j * 2 + 1)
		append(&m.indices, of0, of1, ob1, of0, ob1, ob0)
		if0, ib0 := i_off + u32(i * 2), i_off + u32(i * 2 + 1)
		if1, ib1 := i_off + u32(j * 2), i_off + u32(j * 2 + 1)
		append(&m.indices, if0, ib0, ib1, if0, ib1, if1)
	}

	// Pass-3 Anchor: continuous wooden valance fascia, lower moulding, mortise tenon, crown collar & paired queti spandrels!
	P :: proc(o: Vec3, yaw, x, y, z: f32) -> Vec3 { return o + rot_y({x, y, z}, yaw) }
	T := max(lift, f32(0.034))
	B := T - 0.032

	add_beveled_box(m, P(o, yaw, 0, T - 0.016, 0), {1.88 * w, 0.032, 0.040}, yaw, 0.004, wood)
	add_box(m, P(o, yaw, 0, B + 0.002, 0), {1.82 * w, 0.009, 0.046}, yaw, edge)
	add_box(m, P(o, yaw, 0, (T + 0.008 - 0.105 * h) * 0.5, 0), {0.290 * w, T + 0.008 + 0.105 * h, 0.024}, yaw, recess)
	add_box(m, P(o, yaw, 0, -0.035 * h, 0), {0.39 * w, 0.074 * h, 0.035}, yaw, edge)
	for sz in ([2]f32{-0.021, 0.021}) {
		add_box(m, P(o, yaw, 0, T - 0.012, sz), {1.66 * w, 0.005, 0.004}, yaw, bead)
	}

	// Paired openwork queti cubic-Bezier curved scroll brackets tying the lotus crown cleanly up into the valance fascia!
	F := fwd
	for s in ([2]f32{-1.0, 1.0}) {
		c0 := P(o, yaw, s * 0.085 * w, -0.045 * h, 0)
		c1 := P(o, yaw, s * 0.390 * w, -0.055 * h, 0)
		c2 := P(o, yaw, s * 0.455 * w, B - 0.018,  0)
		c3 := P(o, yaw, s * 0.780 * w, B + 0.009,  0)

		Q_SEGS :: 6
		Q_RAD  :: 8
		q_off := u32(len(m.verts))
		q_pts: [Q_SEGS + 1][Q_RAD]Vec3
		q_nrm: [Q_SEGS + 1][Q_RAD]Vec3
		for k in 0 ..= Q_SEGS {
			t := f32(k) / f32(Q_SEGS)
			mt := 1.0 - t
			// De Casteljau point & exact cubic Bezier derivative
			pt := c0 * (mt * mt * mt) + c1 * (3.0 * mt * mt * t) + c2 * (3.0 * mt * t * t) + c3 * (t * t * t)
			dp := (c1 - c0) * (3.0 * mt * mt) + (c2 - c1) * (6.0 * mt * t) + (c3 - c2) * (3.0 * t * t)
			if mesh_dot(dp, dp) < 1e-12 {
				dp = c3 - c0
			}
			D := vec3_norm(dp)
			U_raw := vec3_cross(F, D)
			U := (mesh_dot(U_raw, U_raw) > 1e-12) ? vec3_norm(U_raw) : Vec3{0, 1, 0}
			r := 0.009 + 0.003 * (2.0 * t - 1.0) * (2.0 * t - 1.0)
			depth: f32 = 0.011
			for j in 0 ..< Q_RAD {
				a := math.TAU * f32(j) / f32(Q_RAD)
				ca, sa := math.cos(a), math.sin(a)
				vp := pt + U * (r * ca) + F * (depth * sa)
				vn := vec3_norm(U * (ca / r) + F * (sa / depth))
				vc := (j == 2 || j == 6) ? edge : wood
				q_pts[k][j] = vp
				q_nrm[k][j] = vn
				append(&m.verts, Vertex3D{vp, vn, vc, {f32(j) / f32(Q_RAD), t}})
			}
		}
		for k in 0 ..< Q_SEGS {
			r0 := q_off + u32(k * Q_RAD)
			r1 := q_off + u32((k + 1) * Q_RAD)
			for j in 0 ..< Q_RAD {
				jn := (j + 1) % Q_RAD
				ia, ib, ic, id := r0 + u32(j), r0 + u32(jn), r1 + u32(jn), r1 + u32(j)
				pa, pb, pc, pd := q_pts[k][j], q_pts[k][jn], q_pts[k + 1][jn], q_pts[k + 1][j]
				na, nb, nc, nd := q_nrm[k][j], q_nrm[k][jn], q_nrm[k + 1][jn], q_nrm[k + 1][j]
				c_tri1 := vec3_cross(pb - pa, pc - pa)
				if mesh_dot(c_tri1, c_tri1) > 1e-18 {
					if mesh_dot(c_tri1, na + nb + nc) >= 0 {
						append(&m.indices, ia, ib, ic)
					} else {
						append(&m.indices, ia, ic, ib)
					}
				}
				c_tri2 := vec3_cross(pc - pa, pd - pa)
				if mesh_dot(c_tri2, c_tri2) > 1e-18 {
					if mesh_dot(c_tri2, na + nc + nd) >= 0 {
						append(&m.indices, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic)
					}
				}
			}
		}
	}
}

// Compact cast-bronze Mid-Qing eave wind-bell (fengling) with verdigris patina bands, gilded lip,
// dangling hardwood clapper & angled elliptical brass leaf wind-vane!
@(private="file")
add_eave_wind_bell :: proc(m: ^Mesh_Data, a: Vec3, yaw, k: f32, vane_yaw_off := f32(0.0)) {
	if k <= 1e-4 {
		return
	}
	B := Vec4{0.49, 0.29, 0.105, MAT_GLAZED}
	G := Vec4{0.83, 0.59, 0.23, MAT_GLAZED}
	V := Vec4{0.125, 0.285, 0.235, MAT_GLAZED}
	W := Vec4{0.39, 0.145, 0.055, MAT_WOOD}
	C := Vec4{0.235, 0.085, 0.043, MAT_MATTE}
	L := Vec4{0.88, 0.705, 0.39, MAT_MATTE}

	emit_lathe_bands :: proc(m: ^Mesh_Data, a: Vec3, yaw, k: f32, prof: [][2]f32, closed: bool, segs: int, cols: []Vec4) {
		n_pts := len(prof)
		n_bands := closed ? n_pts : (n_pts - 1)
		for bi in 0 ..< n_bands {
			r0, d0 := prof[bi][0], prof[bi][1]
			r1, d1 := prof[(bi + 1) % n_pts][0], prof[(bi + 1) % n_pts][1]
			dr := r1 - r0
			dd := d1 - d0
			if dr * dr + dd * dd < 1e-12 {
				continue
			}
			col := cols[bi % len(cols)]
			base_v := u32(len(m.verts))
			for i in 0 ..< segs {
				th := math.TAU * f32(i) / f32(segs)
				ct, st := math.cos(th), math.sin(th)
				p0 := a + rot_y({r0 * ct * k, -d0 * k, r0 * st * k}, yaw)
				p1 := a + rot_y({r1 * ct * k, -d1 * k, r1 * st * k}, yaw)
				n_loc := vec3_norm({dd * ct, dr, dd * st})
				n := vec3_norm(rot_y(n_loc, yaw))
				append(&m.verts, Vertex3D{p0, n, col, {f32(i) / f32(segs), 0}}, Vertex3D{p1, n, col, {f32(i) / f32(segs), 1}})
			}
			for i in 0 ..< segs {
				jn := (i + 1) % segs
				a0 := base_v + u32(i * 2)
				d_0 := a0 + 1
				a1 := base_v + u32(jn * 2)
				d_1 := a1 + 1
				pa0, pa1, pd0, pd1 := m.verts[a0].pos, m.verts[a1].pos, m.verts[d_0].pos, m.verts[d_1].pos
				n_ref := m.verts[a0].normal + m.verts[a1].normal + m.verts[d_0].normal
				c0 := vec3_cross(pa1 - pa0, pd0 - pa0)
				if mesh_dot(c0, c0) > 1e-18 {
					if mesh_dot(c0, n_ref) >= 0 {
						append(&m.indices, a0, a1, d_0)
					} else {
						append(&m.indices, a0, d_0, a1)
					}
				}
				c1 := vec3_cross(pd1 - pa1, pd0 - pa1)
				if mesh_dot(c1, c1) > 1e-18 {
					if mesh_dot(c1, m.verts[a1].normal + m.verts[d_1].normal + m.verts[d_0].normal) >= 0 {
						append(&m.indices, a1, d_1, d_0)
					} else {
						append(&m.indices, a1, d_0, d_1)
					}
				}
			}
		}
	}

	// 1. Hollow 16-sector cast-bronze bell body with verdigris patina & gilded lip/crown bands
	bell_prof := [15][2]f32{
		{0.012, 0.084}, {0.029, 0.086}, {0.049, 0.096}, {0.064, 0.115}, {0.073, 0.141},
		{0.076, 0.174}, {0.082, 0.195}, {0.091, 0.202}, {0.091, 0.213}, {0.079, 0.213},
		{0.069, 0.190}, {0.063, 0.144}, {0.052, 0.120}, {0.028, 0.103}, {0.012, 0.102},
	}
	bell_cols: [15]Vec4
	for bi in 0 ..< 15 {
		bc := B
		if bi == 0 || bi == 6 || bi == 7 || bi == 8 {
			bc = G
		} else if bi == 4 || bi == 10 {
			bc = V
		}
		if bi >= 9 && bi <= 13 {
			bc = {bc.x * 0.64, bc.y * 0.64, bc.z * 0.64, bc.w}
		}
		bell_cols[bi] = bc
	}
	emit_lathe_bands(m, a, yaw, k, bell_prof[:], true, 16, bell_cols[:])

	// 2. Suspension cord (capped 8-gon), gilded crown ferrule & dangling wooden clapper
	add_cylinder_between(m, a + Vec3{0, 0.012 * k, 0}, a + Vec3{0, -0.325 * k, 0}, 0.006 * k, 0.006 * k, 8, C, true)
	ferr_prof := [4][2]f32{{0.006, 0.063}, {0.016, 0.063}, {0.016, 0.084}, {0.006, 0.084}}
	ferr_cols := [4]Vec4{G, G, G, G}
	emit_lathe_bands(m, a, yaw, k, ferr_prof[:], true, 8, ferr_cols[:])

	clap_prof := [6][2]f32{{0.006, 0.182}, {0.021, 0.189}, {0.029, 0.207}, {0.026, 0.225}, {0.014, 0.235}, {0.006, 0.235}}
	clap_cols := [6]Vec4{W, W, W, W, W, W}
	emit_lathe_bands(m, a, yaw, k, clap_prof[:], true, 10, clap_cols[:])

	// 3. Elliptical brass leaf wind-vane hanging below the clapper (rotated by vane_yaw_off!)
	vyaw := yaw + vane_yaw_off
	vane_rings := [5][4]f32{
		{0.320, 0.009, 0.004, 0.000},
		{0.345, 0.027, 0.005, 0.003},
		{0.389, 0.039, 0.006, 0.010},
		{0.435, 0.024, 0.005, 0.020},
		{0.473, 0.004, 0.003, 0.031},
	}
	vane_cols := [4]Vec4{G, L, L, G}
	VN :: 6
	vp: [5][VN]Vec3
	for ri in 0 ..< 5 {
		d_v, rx, rz, xo := vane_rings[ri][0], vane_rings[ri][1], vane_rings[ri][2], vane_rings[ri][3]
		for i in 0 ..< VN {
			th := math.TAU * f32(i) / f32(VN)
			vp[ri][i] = a + rot_y({(xo + rx * math.cos(th)) * k, -d_v * k, rz * math.sin(th) * k}, vyaw)
		}
	}
	for ri in 0 ..< 4 {
		vc := vane_cols[ri]
		c_mid := a + rot_y({0.5 * (vane_rings[ri][3] + vane_rings[ri + 1][3]) * k, -0.5 * (vane_rings[ri][0] + vane_rings[ri + 1][0]) * k, 0}, vyaw)
		for i in 0 ..< VN {
			jn := (i + 1) % VN
			p00, p01, p11, p10 := vp[ri][i], vp[ri][jn], vp[ri + 1][jn], vp[ri + 1][i]
			out_n := vec3_norm((p00 + p01 + p11 + p10) * 0.25 - c_mid)
			add_arch_quad(m, p00, p01, p11, p10, out_n, vc)
		}
	}
	top_c := a + rot_y({vane_rings[0][3] * k, -vane_rings[0][0] * k, 0}, vyaw)
	bot_c := a + rot_y({vane_rings[4][3] * k, -vane_rings[4][0] * k, 0}, vyaw)
	for i in 0 ..< VN {
		jn := (i + 1) % VN
		add_arch_tri(m, top_c, vp[0][jn], vp[0][i], {0, 1, 0}, G)
		add_arch_tri(m, bot_c, vp[4][i], vp[4][jn], {0, -1, 0}, G)
	}
}

// Low curved Mid-Qing tiled roof smoke-vent chimney (yancong) with stepped brick stack,
// recessed soot flue, 4 hood piers & miniature concave Qing tiled rain-hood with wadang disks!
@(private="file")
add_yancong :: proc(m: ^Mesh_Data, p: Vec3, yaw, k: f32) {
	if k <= 1e-4 {
		return
	}
	A    := Vec4{0.39, 0.365, 0.315, MAT_COBBLE}
	B    := Vec4{0.47, 0.435, 0.365, MAT_COBBLE}
	soot := Vec4{0.115, 0.105, 0.095, MAT_COBBLE}
	T    := Vec4{0.205, 0.255, 0.265, MAT_ROOF}
	rib  := Vec4{0.275, 0.335, 0.335, MAT_ROOF}
	lip  := Vec4{0.245, 0.335, 0.325, MAT_GLAZED}
	P :: proc(p: Vec3, yaw, k, x, y, z: f32) -> Vec3 { return p + rot_y(Vec3{x, y, z} * k, yaw) }

	// 1. 9-ring stepped masonry chimney stack with recessed soot flue
	rings := [9][2]f32{
		{-0.34, 0.305}, {0.12, 0.305}, {0.16, 0.285}, {0.20, 0.260},
		{0.49, 0.245},  {0.52, 0.273}, {0.57, 0.273}, {0.59, 0.235}, {0.64, 0.235},
	}
	band_cols := [8]Vec4{A, B, A, B, A, B, A, soot}
	dirs := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
	for bi in 0 ..< 8 {
		y0, hw0 := rings[bi][0], rings[bi][1]
		y1, hw1 := rings[bi + 1][0], rings[bi + 1][1]
		for si in 0 ..< 4 {
			sn := (si + 1) % 4
			a0 := P(p, yaw, k, dirs[si][0] * hw0, y0, dirs[si][1] * hw0)
			a1 := P(p, yaw, k, dirs[sn][0] * hw0, y0, dirs[sn][1] * hw0)
			b1 := P(p, yaw, k, dirs[sn][0] * hw1, y1, dirs[sn][1] * hw1)
			b0 := P(p, yaw, k, dirs[si][0] * hw1, y1, dirs[si][1] * hw1)
			en := rot_y(vec3_norm({dirs[si][0] + dirs[sn][0], 0.25, dirs[si][1] + dirs[sn][1]}), yaw)
			add_arch_quad(m, a0, a1, b1, b0, en, band_cols[bi])
		}
	}
	// Close bottom, top annulus (0.235 -> 0.155 at y=0.64) & recessed soot shaft (y=0.64 -> 0.49)
	add_arch_quad(m, P(p, yaw, k, -0.305, -0.34, -0.305), P(p, yaw, k, 0.305, -0.34, -0.305), P(p, yaw, k, 0.305, -0.34, 0.305), P(p, yaw, k, -0.305, -0.34, 0.305), {0, -1, 0}, A)
	for si in 0 ..< 4 {
		sn := (si + 1) % 4
		o0 := P(p, yaw, k, dirs[si][0] * 0.235, 0.64, dirs[si][1] * 0.235)
		o1 := P(p, yaw, k, dirs[sn][0] * 0.235, 0.64, dirs[sn][1] * 0.235)
		i0 := P(p, yaw, k, dirs[si][0] * 0.155, 0.64, dirs[si][1] * 0.155)
		i1 := P(p, yaw, k, dirs[sn][0] * 0.155, 0.64, dirs[sn][1] * 0.155)
		add_arch_quad(m, o0, o1, i1, i0, {0, 1, 0}, B)
		f0 := P(p, yaw, k, dirs[si][0] * 0.155, 0.49, dirs[si][1] * 0.155)
		f1 := P(p, yaw, k, dirs[sn][0] * 0.155, 0.49, dirs[sn][1] * 0.155)
		in_n := rot_y(vec3_norm({-(dirs[si][0] + dirs[sn][0]), 0, -(dirs[si][1] + dirs[sn][1])}), yaw)
		add_arch_quad(m, i0, i1, f1, f0, in_n, soot)
	}
	add_arch_quad(m, P(p, yaw, k, -0.155, 0.49, -0.155), P(p, yaw, k, 0.155, 0.49, -0.155), P(p, yaw, k, 0.155, 0.49, 0.155), P(p, yaw, k, -0.155, 0.49, 0.155), {0, 1, 0}, soot)

	// 2. Four square masonry hood piers
	for sx in ([2]f32{-0.198, 0.198}) {
		for sz in ([2]f32{-0.198, 0.198}) {
			add_box(m, P(p, yaw, k, sx, 0.738, sz), Vec3{0.066, 0.212, 0.066} * k, yaw, B)
		}
	}

	// 3. Concave 2-slope tiled Qing rain-hood + pan-tile rolls + ridge roll + 14 wadang eave disks
	hood_pt :: proc(p: Vec3, yaw, k, u, v, s: f32) -> Vec3 {
		u2 := u * u
		v2 := v * v
		y := 0.985 - 0.235 * v + 0.095 * v2 + 0.035 * u2 * u2 * v2
		return p + rot_y(Vec3{0.365 * u, y, s * 0.345 * v} * k, yaw)
	}
	hood_nrm :: proc(yaw, u, v, s: f32) -> Vec3 {
		hu := Vec3{0.365, 0.14 * u * u * u * v * v, 0}
		hv := Vec3{0, -0.235 + 0.19 * v + 0.07 * u * u * u * u * v, 0.345 * s}
		n := vec3_norm(vec3_cross(hv, hu) * s)
		if n.y < 0 { n = -n }
		return vec3_norm(rot_y(n, yaw))
	}

	HU :: 16
	HV :: 8
	thick := Vec3{0, 0.035 * k, 0}
	for s in ([2]f32{-1.0, 1.0}) {
		top_pts: [HV + 1][HU + 1]Vec3
		top_nrm: [HV + 1][HU + 1]Vec3
		top_v := u32(len(m.verts))
		for j in 0 ..= HV {
			v := f32(j) / f32(HV)
			for i in 0 ..= HU {
				u := f32(i) / f32(HU / 2) - 1.0
				pt := hood_pt(p, yaw, k, u, v, s)
				nm := hood_nrm(yaw, u, v, s)
				top_pts[j][i] = pt
				top_nrm[j][i] = nm
				append(&m.verts, Vertex3D{pt, nm, T, {f32(i) / f32(HU), v}})
			}
		}
		bot_v := u32(len(m.verts))
		for j in 0 ..= HV {
			for i in 0 ..= HU {
				append(&m.verts, Vertex3D{top_pts[j][i] - thick, -top_nrm[j][i], soot, {0, 0}})
			}
		}
		st := u32(HU + 1)
		for j in 0 ..< HV {
			for i in 0 ..< HU {
				a := u32(j) * st + u32(i)
				b := a + 1
				c := a + st + 1
				d := a + st
				if s > 0 {
					append(&m.indices, top_v + a, top_v + d, top_v + c, top_v + a, top_v + c, top_v + b)
					append(&m.indices, bot_v + a, bot_v + b, bot_v + c, bot_v + a, bot_v + c, bot_v + d)
				} else {
					append(&m.indices, top_v + a, top_v + b, top_v + c, top_v + a, top_v + c, top_v + d)
					append(&m.indices, bot_v + a, bot_v + d, bot_v + c, bot_v + a, bot_v + c, bot_v + b)
				}
			}
		}
		// Close eave fascia & both verges
		eave_n := rot_y({0, 0, s}, yaw)
		for i in 0 ..< HU {
			add_arch_quad(m, top_pts[HV][i], top_pts[HV][i + 1], top_pts[HV][i + 1] - thick, top_pts[HV][i] - thick, eave_n, lip)
		}
		for j in 0 ..< HV {
			add_arch_quad(m, top_pts[j][0], top_pts[j + 1][0], top_pts[j + 1][0] - thick, top_pts[j][0] - thick, rot_y({-1, 0, 0}, yaw), lip)
			add_arch_quad(m, top_pts[j][HU], top_pts[j + 1][HU], top_pts[j + 1][HU] - thick, top_pts[j][HU] - thick, rot_y({1, 0, 0}, yaw), lip)
		}
		// 7 pan-tile rolls + 7 wadang disks per slope
		w_ax := rot_y({0, 0, s}, yaw)
		for ri in 1 ..= 7 {
			u := -1.0 + 0.25 * f32(ri)
			r_pts: [HV + 1]Vec3
			r_rad: [HV + 1]f32
			for j in 0 ..= HV {
				r_pts[j] = hood_pt(p, yaw, k, u, f32(j) / f32(HV), s) + Vec3{0, 0.002 * k, 0}
				r_rad[j] = 0.017 * k
			}
			add_tube_path(m, r_pts[:], r_rad[:], 8, (ri % 2 == 1) ? rib : T, true)
			wc := hood_pt(p, yaw, k, u, 1.0, s) + rot_y({0, 0.002 * k, s * 0.006 * k}, yaw)
			add_cylinder_between(m, wc - w_ax * (0.006 * k), wc + w_ax * (0.006 * k), 0.023 * k, 0.023 * k, 10, lip, true)
		}
	}
	add_cylinder_between(m, P(p, yaw, k, -0.374, 0.985, 0), P(p, yaw, k, 0.374, 0.985, 0), 0.031 * k, 0.031 * k, 12, rib, true)
}

// Ornate carved octagonal stone or glazed emerald ceramic courtyard bonsai/camellia planter!
@(private="file")
add_qing_courtyard_planter :: proc(m: ^Mesh_Data, p_in: Vec3, yaw, side: f32, ceramic: bool) {
	p := p_in
	// Clearance audit: strictly clear of 3.2m flat road corridor & all solid obstacles!
	if abs(p.x - road_center_x(p.z)) <= 3.86 {
		return
	}
	res := resolve_solid_obstacles({p.x, 0, p.z}, 0.36)
	if (res.x - p.x) * (res.x - p.x) + (res.z - p.z) * (res.z - p.z) > 1e-6 {
		return
	}

	min_s := terrain_height(p.x, p.z)
	max_s := min_s
	for i in 0 ..< 16 {
		a := math.TAU * f32(i) / 16.0
		th := terrain_height(p.x + 0.32 * math.cos(a), p.z + 0.32 * math.sin(a))
		min_s = min(min_s, th)
		max_s = max(max_s, th)
	}
	p.y = max_s + 0.012
	H := min_s - p.y - 0.055

	P :: proc(base: Vec3, yaw, x, h, z: f32) -> Vec3 { return base + rot_y({x, h, z}, yaw) }
	S := Vec4{0.395, 0.425, 0.405, MAT_MATTE}
	G := Vec4{0.055, 0.285, 0.245, MAT_GLAZED}
	body := ceramic ? G : S
	trim := ceramic ? Vec4{0.72, 0.49, 0.205, MAT_GLAZED} : Vec4{0.56, 0.565, 0.505, MAT_MATTE}
	soil := Vec4{0.145, 0.095, 0.052, MAT_MATTE}
	bark := Vec4{0.235, 0.135, 0.070, MAT_MATTE}
	fol0 := Vec4{0.095, 0.245, 0.092, MAT_MATTE}
	fol1 := Vec4{0.155, 0.335, 0.125, MAT_MATTE}
	moss := Vec4{0.245, 0.335, 0.105, MAT_MATTE}
	pet  := Vec4{0.79, 0.195, 0.205, MAT_MATTE}

	prof := [15][2]f32{
		{0.216, H},     {0.216, 0.036}, {0.245, 0.052}, {0.245, 0.076}, {0.209, 0.092},
		{0.204, 0.122}, {0.252, 0.302}, {0.270, 0.320}, {0.270, 0.339}, {0.287, 0.352},
		{0.287, 0.381}, {0.273, 0.394}, {0.239, 0.394}, {0.227, 0.379}, {0.227, 0.350},
	}
	rings: [15][8]Vec3
	for k in 0 ..< 15 {
		for i in 0 ..< 8 {
			a := math.TAU * (f32(i) + 0.5) / 8.0
			rings[k][i] = P(p, yaw, prof[k][0] * math.cos(a), prof[k][1], prof[k][0] * math.sin(a))
		}
	}
	for k in 0 ..< 14 {
		col := (k == 1 || k == 3 || k == 7 || k == 10 || k == 11) ? trim : body
		dr := prof[k + 1][0] - prof[k][0]
		dh := prof[k + 1][1] - prof[k][1]
		for i in 0 ..< 8 {
			jn := (i + 1) % 8
			am := math.TAU * (f32(i) + 1.0) / 8.0
			en := vec3_norm(rot_y({dh * math.cos(am), -dr, dh * math.sin(am)}, yaw))
			add_arch_quad(m, rings[k][i], rings[k + 1][i], rings[k + 1][jn], rings[k][jn], en, col)
		}
	}
	bot_c := P(p, yaw, 0, H, 0)
	soil_c := P(p, yaw, 0, 0.369, 0)
	for i in 0 ..< 8 {
		jn := (i + 1) % 8
		add_arch_tri(m, bot_c, rings[0][i], rings[0][jn], {0, -1, 0}, body)
		add_arch_tri(m, soil_c, rings[14][jn], rings[14][i], {0, 1, 0}, soil)
	}

	// Eight raised Qing lozenge relief panels around octagonal belly
	Y_UP := Vec3{0, 1, 0}
	for i in 0 ..< 8 {
		b := math.TAU * f32(i) / 8.0
		N := Vec3{math.cos(b), 0, math.sin(b)}
		T := Vec3{-math.sin(b), 0, math.cos(b)}
		D := Y_UP + N * 0.24637
		C := N * 0.21065 + Y_UP * 0.212
		cs := [4]Vec3{
			P(p, yaw, (C + D * 0.060).x, (C + D * 0.060).y, (C + D * 0.060).z),
			P(p, yaw, (C + T * 0.063).x, (C + T * 0.063).y, (C + T * 0.063).z),
			P(p, yaw, (C - D * 0.060).x, (C - D * 0.060).y, (C - D * 0.060).z),
			P(p, yaw, (C - T * 0.063).x, (C - T * 0.063).y, (C - T * 0.063).z),
		}
		apex := P(p, yaw, (C + N * 0.014).x, (C + N * 0.014).y, (C + N * 0.014).z)
		out_ref := vec3_norm(rot_y(N - Y_UP * 0.24637, yaw))
		for k in 0 ..< 4 {
			add_arch_tri(m, apex, cs[k], cs[(k + 1) % 4], out_ref, trim)
		}
	}

	// Gnarled bonsai trunk & branches rotated consistently by side * 0.43
	bot_yaw := yaw + side * 0.43
	BP :: proc(base: Vec3, byaw: f32, q: Vec3) -> Vec3 { return base + rot_y(q, byaw) }
	trunk_k := [5]Vec3{{0, 0.350, 0}, {-0.045, 0.440, 0.012}, {0.025, 0.533, 0.022}, {0.006, 0.631, -0.012}, {0.054, 0.710, 0}}
	trunk_r := [5]f32{0.039, 0.032, 0.025, 0.017, 0.009}
	t_pts: [5]Vec3
	for i in 0 ..< 5 {
		t_pts[i] = BP(p, bot_yaw, trunk_k[i])
	}
	add_tube_path(m, t_pts[:], trunk_r[:], 6, bark, false)
	add_cylinder_between(m, BP(p, bot_yaw, trunk_k[2]), BP(p, bot_yaw, {-0.127, 0.605, 0.022}), 0.017, 0.008, 6, bark, false)
	add_cylinder_between(m, BP(p, bot_yaw, trunk_k[2]), BP(p, bot_yaw, { 0.123, 0.576, -0.046}), 0.017, 0.008, 6, bark, false)
	add_cylinder_between(m, BP(p, bot_yaw, trunk_k[3]), BP(p, bot_yaw, {-0.066, 0.692, -0.066}), 0.017, 0.008, 6, bark, false)

	// Clean single-pole indexed ellipsoid (2 nonpolar latitude rings: -PI/6, +PI/6)
	emit_bot_ellipsoid :: proc(m: ^Mesh_Data, base: Vec3, byaw: f32, ctr, rad: Vec3, n: int, col: Vec4) {
		wc := base + rot_y(ctr, byaw)
		lat := [2]f32{-math.PI / 6.0, math.PI / 6.0}
		sp_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{wc + Vec3{0, -rad.y, 0}, {0, -1, 0}, col, {0.5, 0}})
		np_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{wc + Vec3{0,  rad.y, 0}, {0,  1, 0}, col, {0.5, 1}})
		r0_idx := u32(len(m.verts))
		for li in 0 ..< 2 {
			cl, sl := math.cos(lat[li]), math.sin(lat[li])
			for i in 0 ..< n {
				a := math.TAU * f32(i) / f32(n)
				ca, sa := math.cos(a), math.sin(a)
				loc := Vec3{rad.x * cl * ca, rad.y * sl, rad.z * cl * sa}
				nrm := vec3_norm(rot_y({loc.x / (rad.x * rad.x), loc.y / (rad.y * rad.y), loc.z / (rad.z * rad.z)}, byaw))
				append(&m.verts, Vertex3D{wc + rot_y(loc, byaw), nrm, col, {f32(i) / f32(n), 0.33 + 0.34 * f32(li)}})
			}
		}
		r1_idx := r0_idx + u32(n)
		for i in 0 ..< n {
			jn := (i + 1) % n
			a0, a1 := r0_idx + u32(i), r0_idx + u32(jn)
			b0, b1 := r1_idx + u32(i), r1_idx + u32(jn)
			// Verify winding on bottom cap, middle strip & top cap
			if mesh_dot(vec3_cross(m.verts[a0].pos - m.verts[sp_idx].pos, m.verts[a1].pos - m.verts[sp_idx].pos), {0, -1, 0}) >= 0 {
				append(&m.indices, sp_idx, a0, a1)
			} else {
				append(&m.indices, sp_idx, a1, a0)
			}
			if mesh_dot(vec3_cross(m.verts[b0].pos - m.verts[a0].pos, m.verts[b1].pos - m.verts[a0].pos), m.verts[a0].normal + m.verts[b0].normal + m.verts[b1].normal) >= 0 {
				append(&m.indices, a0, b0, b1, a0, b1, a1)
			} else {
				append(&m.indices, a0, b1, b0, a0, a1, b1)
			}
			if mesh_dot(vec3_cross(m.verts[b1].pos - m.verts[np_idx].pos, m.verts[b0].pos - m.verts[np_idx].pos), {0, 1, 0}) >= 0 {
				append(&m.indices, np_idx, b1, b0)
			} else {
				append(&m.indices, np_idx, b0, b1)
			}
		}
	}

	// 5 sculpted bonsai foliage pads, 9 mossy soil tufts & 3 blooming 5-petal crimson camellias!
	pads := [5][6]f32{
		{-0.127, 0.605,  0.022, 0.132, 0.077, 0.116},
		{ 0.123, 0.576, -0.046, 0.129, 0.072, 0.113},
		{-0.066, 0.692, -0.066, 0.133, 0.083, 0.120},
		{ 0.054, 0.710,  0.000, 0.139, 0.091, 0.129},
		{ 0.018, 0.651,  0.095, 0.114, 0.068, 0.098},
	}
	for pd, pi in pads {
		emit_bot_ellipsoid(m, p, bot_yaw, {pd[0], pd[1], pd[2]}, {pd[3], pd[4], pd[5]}, 8, (pi % 2 == 0) ? fol0 : fol1)
	}
	for i in 0 ..< 9 {
		a := math.TAU * f32(i) / 9.0
		emit_bot_ellipsoid(m, p, bot_yaw, {0.146 * math.cos(a), 0.357 + 0.003 * f32(i % 3), 0.146 * math.sin(a)}, {0.052, 0.021, 0.043}, 5, moss)
	}
	blooms := [3]Vec3{{-0.155, 0.663, 0.065}, {0.153, 0.630, 0.012}, {0.082, 0.787, 0.025}}
	for bl in blooms {
		for i in 0 ..< 5 {
			a := math.TAU * f32(i) / 5.0
			emit_bot_ellipsoid(m, p, bot_yaw, bl + {0.023 * math.cos(a), 0.005, 0.023 * math.sin(a)}, {0.022, 0.013, 0.022}, 5, pet)
		}
		emit_bot_ellipsoid(m, p, bot_yaw, bl + {0, 0.017, 0}, {0.014, 0.012, 0.014}, 5, trim)
	}
}

// Hanging braided mountain-herb garland, red-sealed bamboo tea-brick bundles & leaning drying tray
// mounted beneath the +Z side eaves of the Tea Supplier and Cloud & Pine Inn!
@(private="file")
add_apex_eave_crafts :: proc(m: ^Mesh_Data, base: Vec3, yaw, w, d, h: f32) {
	_ = w
	D := d * 0.5
	H: f32 = (h > 4.5) ? 3.33 : 3.91
	Z := D + 0.29
	P :: proc(base: Vec3, yaw: f32, q: Vec3) -> Vec3 { return base + rot_y(q, yaw) }

	straw := Vec4{0.68, 0.49, 0.25, MAT_WOOD}
	split := Vec4{0.82, 0.65, 0.37, MAT_WOOD}
	hemp  := Vec4{0.54, 0.39, 0.22, MAT_MATTE}
	sage  := Vec4{0.36, 0.40, 0.19, MAT_MATTE}
	ochre := Vec4{0.59, 0.46, 0.20, MAT_MATTE}
	tea   := Vec4{0.29, 0.20, 0.12, MAT_MATTE}
	seal  := Vec4{0.72, 0.105, 0.065, MAT_MATTE}
	ink   := Vec4{0.23, 0.075, 0.035, MAT_MATTE}
	cedar := Vec4{0.31, 0.19, 0.11, MAT_WOOD}

	// 1. Timber hanging rail & twin wall cleats
	add_box(m, P(base, yaw, {0, H, Z}), {2.72, 0.064, 0.064}, yaw, cedar)
	for sx in ([2]f32{-1.28, 1.28}) {
		add_box(m, P(base, yaw, {sx, H, D + 0.15}), {0.065, 0.075, 0.34}, yaw, cedar)
	}

	// 2. Three-strand braided catenary herb garland
	garland_c :: proc(H, Z, t: f32) -> Vec3 {
		return {-1.24 + 2.48 * t, H - 0.025 - 0.205 * 4.0 * t * (1.0 - t), Z}
	}
	for k in 0 ..< 3 {
		sc := (k == 1) ? split : hemp
		prev: Vec3
		for i in 0 ..= 24 {
			t := f32(i) / 24.0
			a := math.TAU * (4.0 * t + f32(k) / 3.0)
			cur := P(base, yaw, garland_c(H, Z, t) + {0, 0.010 * math.cos(a), 0.010 * math.sin(a)})
			if i > 0 {
				add_cylinder_between(m, prev, cur, 0.0065, 0.0065, 5, sc, false)
			}
			prev = cur
		}
	}

	// 3. Six suspended dried mountain-herb bunches with double-sided folded lanceolate leaves
	for j in 0 ..< 6 {
		t := (0.5 + f32(j)) / 6.0
		A := garland_c(H, Z, t)
		L := 0.235 + 0.035 * f32(j % 3)
		add_cylinder_between(m, P(base, yaw, A), P(base, yaw, A + {0, -L, 0}), 0.009, 0.005, 5, hemp, true)
		add_cylinder(m, P(base, yaw, A + {0, -0.0595, 0}), 0.021, 0.018, 0.029, 7, hemp)
		for k in 0 ..< 7 {
			a := 2.399963 * f32(k) + 0.43 * f32(j)
			R := Vec3{math.cos(a), 0, math.sin(a)}
			T := Vec3{-math.sin(a), 0, math.cos(a)}
			U := A + {0, -0.052 - 0.012 * f32(k % 3), 0}
			V := U + R * 0.071 - Vec3{0, L * 0.84, 0}
			M := U * 0.46 + V * 0.54
			E := M + R * 0.012
			wU := P(base, yaw, U)
			wV := P(base, yaw, V)
			wL := P(base, yaw, M - T * 0.026)
			wR := P(base, yaw, M + T * 0.026)
			wE := P(base, yaw, E)
			wN := vec3_norm(rot_y(R, yaw))
			lc := ((j + k) % 2 == 0) ? sage : ochre
			add_arch_tri(m, wU, wL, wE, wN, lc)
			add_arch_tri(m, wU, wE, wR, wN, lc)
			add_arch_tri(m, wV, wE, wL, wN, lc)
			add_arch_tri(m, wV, wR, wE, wN, lc)
			// Double-sided leaf backfaces
			add_arch_tri(m, wU, wE, wL, -wN, lc)
			add_arch_tri(m, wU, wR, wE, -wN, lc)
			add_arch_tri(m, wV, wL, wE, -wN, lc)
			add_arch_tri(m, wV, wE, wR, -wN, lc)
		}
	}

	// 4. Two hanging red-sealed split-bamboo tea-brick bundles
	for sx in ([2]f32{-0.825, 0.825}) {
		Q := Vec3{sx, H - 0.715, Z + 0.015}
		add_cylinder_between(m, P(base, yaw, {sx, H, Z}), P(base, yaw, Q + {0, 0.151, 0}), 0.008, 0.008, 6, hemp, true)
		for i in -1 ..= 1 {
			add_box(m, P(base, yaw, Q + {0, 0.092 * f32(i), 0}), {0.218, 0.088, 0.126}, yaw, tea)
		}
		for i in -2 ..= 2 {
			add_box(m, P(base, yaw, Q + {0.043 * f32(i), 0, 0.067}), {0.039, 0.276, 0.009}, yaw, (i % 2 == 0) ? straw : split)
		}
		for lx in ([2]f32{-0.071, 0.071}) {
			add_box(m, P(base, yaw, Q + {lx, 0, 0.075}), {0.011, 0.292, 0.008}, yaw, hemp)
		}
		for ly in ([2]f32{-0.104, 0.104}) {
			add_box(m, P(base, yaw, Q + {0, ly, 0.081}), {0.231, 0.012, 0.006}, yaw, hemp)
		}
		add_box(m, P(base, yaw, Q + {0, 0, 0.087}), {0.061, 0.151, 0.004}, yaw, seal)
		for sy in ([3]f32{-0.031, 0.0, 0.031}) {
			add_box(m, P(base, yaw, Q + {0, sy, 0.090}), {0.034, 0.005, 0.002}, yaw, ink)
		}
	}

	// 5. Tilted circular woven-bamboo tea-drying tray resting on stone plinth cap
	tilt: f32 = 0.22
	tU := Vec3{1, 0, 0}
	tV := Vec3{0, math.cos(tilt), -math.sin(tilt)}
	tN := vec3_cross(tU, tV)
	R: f32 = 0.295
	rt: f32 = 0.014
	O := Vec3{0.47, 0.5375 + R * math.cos(tilt) + rt, D + 0.160}
	F :: proc(base: Vec3, yaw: f32, O, tU, tV, tN: Vec3, u, v, n: f32) -> Vec3 {
		return base + rot_y(O + tU * u + tV * v + tN * n, yaw)
	}
	wN := vec3_norm(rot_y(tN, yaw))
	// 32x5 rim torus
	TM :: 32
	TN :: 5
	t_off := u32(len(m.verts))
	for i in 0 ..< TM {
		a := math.TAU * f32(i) / f32(TM)
		rad := tU * math.cos(a) + tV * math.sin(a)
		for j in 0 ..< TN {
			b := math.TAU * f32(j) / f32(TN)
			pos_l := O + rad * (R + rt * math.cos(b)) + tN * (rt * math.sin(b))
			nrm_w := vec3_norm(rot_y(rad * math.cos(b) + tN * math.sin(b), yaw))
			append(&m.verts, Vertex3D{base + rot_y(pos_l, yaw), nrm_w, straw, {f32(i) / f32(TM), f32(j) / f32(TN)}})
		}
	}
	for i in 0 ..< TM {
		inext := (i + 1) % TM
		r0 := t_off + u32(i * TN)
		r1 := t_off + u32(inext * TN)
		for j in 0 ..< TN {
			jn := (j + 1) % TN
			ia, ib, ic, id := r0 + u32(j), r1 + u32(j), r1 + u32(jn), r0 + u32(jn)
			n_ref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
			if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), n_ref) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}
	// Woven split-bamboo warp & weft lattice strips (double-sided)
	for k in -8 ..= 8 {
		pk := 0.032 * f32(k)
		e2 := 0.291 * 0.291 - pk * pk
		if e2 <= 1e-5 { continue }
		e := math.sqrt(e2)
		wc := (k % 2 == 0) ? straw : split
		for i in 0 ..< 8 {
			s0 := -e + 2.0 * e * f32(i) / 8.0
			s1 := -e + 2.0 * e * f32(i + 1) / 8.0
			// Warp
			wa := F(base, yaw, O, tU, tV, tN, pk - 0.012, s0, 0.004)
			wb := F(base, yaw, O, tU, tV, tN, pk + 0.012, s0, 0.004)
			wc_p := F(base, yaw, O, tU, tV, tN, pk + 0.012, s1, 0.004)
			wd := F(base, yaw, O, tU, tV, tN, pk - 0.012, s1, 0.004)
			add_arch_quad(m, wa, wb, wc_p, wd, wN, wc)
			add_arch_quad(m, wa, wd, wc_p, wb, -wN, wc)
			// Weft
			fa := F(base, yaw, O, tU, tV, tN, s0, pk - 0.012, -0.004)
			fb := F(base, yaw, O, tU, tV, tN, s1, pk - 0.012, -0.004)
			fc := F(base, yaw, O, tU, tV, tN, s1, pk + 0.012, -0.004)
			fd := F(base, yaw, O, tU, tV, tN, s0, pk + 0.012, -0.004)
			add_arch_quad(m, fa, fb, fc, fd, wN, wc)
			add_arch_quad(m, fa, fd, fc, fb, -wN, wc)
		}
	}
}

// =========================================================================
// PASS-4 ZENITH PRIVATE SCULPTING BUILDERS (z2_*)
// =========================================================================

// Deeply framed lacquered horizontal calligraphy plaque (bian'e) with 8-ring molding, 8 gilded cloud curls,
// 3D tapered brush glyphs & flanking vertical bowed red-and-gold poetic couplet boards (yinglian).
@(private="file")
z2_add_biane_yinglian :: proc(
	m: ^Mesh_Data,
	O: Vec3,
	yaw: f32,
	F_in: Vec3,
	A, H, B: [4]f32,
	glyph_l, glyph_r: string,
	reuse_backing := false,
	shaft_anchor := false,
) {
	F := vec3_norm(F_in)
	Y := Vec3{0, 1, 0}
	R := Vec3{F.z, 0, -F.x}

	black := Vec4{0.102, 0.022, 0.017, MAT_GLAZED}
	red   := Vec4{0.515, 0.042, 0.025, MAT_GLAZED}
	gold  := Vec4{0.915, 0.606, 0.184, MAT_GLAZED}
	amber := Vec4{0.555, 0.275, 0.065, MAT_GLAZED}
	cedar := Vec4{0.195, 0.068, 0.031, MAT_WOOD}

	P_loc :: proc(O, R, Y, F: Vec3, yaw, u, v, d: f32) -> Vec3 {
		return O + rot_y(R * u + Y * v + F * d, yaw)
	}
	C_loc :: proc(O, R, Y, F: Vec3, yaw, s: f32, H, B: [4]f32, x, y, z: f32) -> Vec3 {
		q := 2.0 * x / max(B[0], 1e-4)
		return O + rot_y(R * (s * H[0] + x) + Y * (H[2] + y) + F * (H[1] + B[1] + B[2] * (1.0 - q * q) + z), yaw)
	}
	C_nrm :: proc(R, F: Vec3, yaw: f32, B: [4]f32, x: f32) -> Vec3 {
		w := max(B[0], 1e-4)
		return vec3_norm(rot_y(F + R * (8.0 * B[2] * x / (w * w)), yaw))
	}

	// Emit a 3D sculpted brush-calligraphy character from slash-separated digit-pair strokes.
	// When `on_board` is true, maps onto curved couplet board C_loc; otherwise maps onto flat plaque P_loc.
	emit_glyph :: proc(
		m: ^Mesh_Data,
		O, R, Y, F: Vec3,
		yaw, s: f32,
		H, B: [4]f32,
		cu, cv, depth_base, em: f32,
		spec: string,
		on_board: bool,
		amber, gold: Vec4,
	) {
		prof := [6][2]f32{
			{-1.0, -0.15}, {1.0, -0.15}, {1.0, 0.54},
			{0.62,  1.00}, {-0.62, 1.00}, {-1.0, 0.54},
		}
		stroke_idx := 0
		pos_i := 0
		n_str := len(spec)
		for pos_i < n_str {
			end_i := pos_i
			for end_i < n_str && spec[end_i] != '/' {
				end_i += 1
			}
			stroke := spec[pos_i:end_i]
			pos_i = end_i + 1

			relief := 0.009 + 0.0012 * f32(stroke_idx)
			stroke_idx += 1

			for k := 0; k + 3 < len(stroke); k += 2 {
				ax := (f32(int(stroke[k + 0]) - '0') - 5.0) * em * 0.1
				ay := (5.0 - f32(int(stroke[k + 1]) - '0')) * em * 0.1
				bx := (f32(int(stroke[k + 2]) - '0') - 5.0) * em * 0.1
				by := (5.0 - f32(int(stroke[k + 3]) - '0')) * em * 0.1
				dx := bx - ax
				dy := by - ay
				dl := math.sqrt(dx * dx + dy * dy)
				if dl < 1e-4 {
					continue
				}
				px := -dy / dl
				py :=  dx / dl

				SS :: 4
				rings: [SS + 1][6]Vec3
				ctrs:  [SS + 1]Vec3
				for si in 0 ..= SS {
					t := f32(si) * 0.25
					st := math.sin(math.PI * t)
					cx := ax + dx * t + px * (0.018 * em * st)
					cy := ay + dy * t + py * (0.018 * em * st)
					hw := em * (0.025 + 0.028 * st + 0.009 * (1.0 - t))
					if on_board {
						ctrs[si] = C_loc(O, R, Y, F, yaw, s, H, B, cu + cx, cv + cy, depth_base + relief * 0.4)
					} else {
						ctrs[si] = P_loc(O, R, Y, F, yaw, cu + cx, cv + cy, depth_base + relief * 0.4)
					}
					for pj in 0 ..< 6 {
						lx := cx + px * (prof[pj][0] * hw)
						ly := cy + py * (prof[pj][0] * hw)
						lz := depth_base + prof[pj][1] * relief
						if on_board {
							rings[si][pj] = C_loc(O, R, Y, F, yaw, s, H, B, cu + lx, cv + ly, lz)
						} else {
							rings[si][pj] = P_loc(O, R, Y, F, yaw, cu + lx, cv + ly, lz)
						}
					}
				}
				for si in 0 ..< SS {
					cm := (ctrs[si] + ctrs[si + 1]) * 0.5
					for pj in 0 ..< 6 {
						pn := (pj + 1) % 6
						qa, qb, qc, qd := rings[si][pj], rings[si][pn], rings[si + 1][pn], rings[si + 1][pj]
						fc := (pj == 2 || pj == 3 || pj == 4) ? gold : amber
						out_n := vec3_norm((qa + qb + qc + qd) * 0.25 - cm)
						z2_emit_quad_flat(m, qa, qb, qc, qd, out_n, fc)
					}
				}
				// 4-triangle end caps
				t_s := vec3_norm(ctrs[0] - ctrs[1])
				t_e := vec3_norm(ctrs[SS] - ctrs[SS - 1])
				for pj in 1 ..< 5 {
					z2_emit_tri_flat(m, rings[0][0], rings[0][pj + 1], rings[0][pj], t_s, amber)
					z2_emit_tri_flat(m, rings[SS][0], rings[SS][pj], rings[SS][pj + 1], t_e, amber)
				}
			}
		}
	}

	wf := rot_y(F, yaw)
	wr := rot_y(R, yaw)

	// 1. Horizontal Plaque (bian'e): backing, black lacquered field, 8-ring molding, 8 gilded cloud curls & 2 glyphs
	pw := A[2]
	ph := A[3]
	if !reuse_backing {
		d_back := A[1] - 0.145
		d_mid  := A[1] - 0.026
		z2_emit_oriented_prism(m, P_loc(O, R, Y, F, yaw, 0, A[0], (d_back + d_mid) * 0.5), wr, Y, wf, pw * 0.96, ph * 0.94, d_mid - d_back, cedar)
		z2_emit_oriented_prism(m, P_loc(O, R, Y, F, yaw, 0, A[0], (d_mid + A[1]) * 0.5), wr, Y, wf, pw, ph, A[1] - d_mid, black)
	}

	// 8 concentric rectangular molding rings (24/6/24/6 edge intervals = 60 samples/ring)
	f_m := 0.115 * ph
	m_ins := [8]f32{0.0, 0.12, 0.26, 0.39, 0.55, 0.70, 0.84, 1.0}
	m_dep := [8]f32{-0.012, 0.008, 0.022, 0.027, 0.020, 0.010, 0.014, 0.002}
	m_col := [7]Vec4{cedar, amber, gold, amber, red, gold, amber}
	M_PERIM :: 60
	m_rings: [8][M_PERIM]Vec3
	for ri in 0 ..< 8 {
		hw := pw * 0.5 - f_m * m_ins[ri]
		hh := ph * 0.5 - f_m * m_ins[ri]
		dd := A[1] + m_dep[ri]
		k := 0
		for i in 0 ..< 24 {
			u := -hw + 2.0 * hw * f32(i) / 24.0
			m_rings[ri][k] = P_loc(O, R, Y, F, yaw, u, A[0] - hh, dd)
			k += 1
		}
		for i in 0 ..< 6 {
			v := -hh + 2.0 * hh * f32(i) / 6.0
			m_rings[ri][k] = P_loc(O, R, Y, F, yaw, hw, A[0] + v, dd)
			k += 1
		}
		for i in 0 ..< 24 {
			u := hw - 2.0 * hw * f32(i) / 24.0
			m_rings[ri][k] = P_loc(O, R, Y, F, yaw, u, A[0] + hh, dd)
			k += 1
		}
		for i in 0 ..< 6 {
			v := hh - 2.0 * hh * f32(i) / 6.0
			m_rings[ri][k] = P_loc(O, R, Y, F, yaw, -hw, A[0] + v, dd)
			k += 1
		}
	}
	pl_ctr := P_loc(O, R, Y, F, yaw, 0, A[0], A[1] - 0.04)
	for ri in 0 ..< 7 {
		dz := m_dep[ri + 1] - m_dep[ri]
		for k in 0 ..< M_PERIM {
			kn := (k + 1) % M_PERIM
			qa, qb, qc, qd := m_rings[ri][k], m_rings[ri][kn], m_rings[ri + 1][kn], m_rings[ri + 1][k]
			mid := (qa + qb + qc + qd) * 0.25
			rad_dir := mid - pl_ctr
			rad_dir = rad_dir - wf * mesh_dot(rad_dir, wf)
			en := wf
			if abs(dz) > 0.002 && mesh_dot(rad_dir, rad_dir) > 1e-10 {
				en = vec3_norm(wf * 0.4 + vec3_norm(rad_dir) * (dz > 0 ? f32(1.0) : f32(-1.0)))
			}
			z2_emit_quad_flat(m, qa, qb, qc, qd, en, m_col[ri])
		}
	}

	// 8 mirrored gilded cloud curls framing the inscription field
	for s_u in ([2]f32{-1.0, 1.0}) {
		for s_v in ([2]f32{-1.0, 1.0}) {
			for k in 0 ..< 2 {
				cu := s_u * pw * (0.285 + 0.047 * f32(k))
				cv := A[0] + s_v * 0.238 * ph
				c_pts: [17]Vec3
				c_rad: [17]f32
				for j in 0 ..= 16 {
					fj := f32(j) / 16.0
					ang := 4.95 * fj
					rr := ph * (0.068 - 0.047 * fj)
					c_pts[j] = P_loc(O, R, Y, F, yaw, cu + s_u * rr * math.cos(ang), cv + s_v * rr * math.sin(ang), A[1] + 0.006)
					c_rad[j] = 0.0038
				}
				add_tube_path(m, c_pts[:], c_rad[:], 6, gold, true)
			}
		}
	}

	// Two horizontal 3D gilded calligraphy glyphs
	em_h := 0.66 * ph
	emit_glyph(m, O, R, Y, F, yaw, 1.0, H, B, -0.142 * pw, A[0], A[1], em_h, glyph_l, false, amber, gold)
	emit_glyph(m, O, R, Y, F, yaw, 1.0, H, B,  0.142 * pw, A[0], A[1], em_h, glyph_r, false, amber, gold)

	// 2. Flanking Vertical Bowed Red-and-Gold Couplet Boards (yinglian)
	SHAN  :: "5158/24282888/8488"
	ZHONG :: "2327777323/5159"
	YUE   :: "212818/21818878/2484/2787"
	SHUI  :: "515825/234338/836558/557888"
	SHANG :: "5158/5484/1888"
	YUN   :: "2282/1484/543878/6679"

	bw := B[0]
	bh := H[3]
	for s in ([2]f32{-1.0, 1.0}) {
		BU :: 12
		BV :: 24
		b_st := BU + 1
		f_grid := make([]Vec3, (BU + 1) * (BV + 1), context.temp_allocator)
		r_grid := make([]Vec3, (BU + 1) * (BV + 1), context.temp_allocator)
		n_grid := make([]Vec3, (BU + 1) * (BV + 1), context.temp_allocator)

		for j in 0 ..= BV {
			yy := -bh * 0.5 + bh * f32(j) / f32(BV)
			for i in 0 ..= BU {
				xx := -bw * 0.5 + bw * f32(i) / f32(BU)
				idx := j * b_st + i
				f_grid[idx] = C_loc(O, R, Y, F, yaw, s, H, B, xx, yy,  0.022)
				r_grid[idx] = C_loc(O, R, Y, F, yaw, s, H, B, xx, yy, -0.012)
				n_grid[idx] = C_nrm(R, F, yaw, B, xx)
			}
		}
		fb := u32(len(m.verts))
		for idx in 0 ..< len(f_grid) {
			append(&m.verts, Vertex3D{f_grid[idx], n_grid[idx], red, {0, 0}})
		}
		rb := u32(len(m.verts))
		for idx in 0 ..< len(r_grid) {
			append(&m.verts, Vertex3D{r_grid[idx], -n_grid[idx], cedar, {0, 0}})
		}
		for j in 0 ..< BV {
			for i in 0 ..< BU {
				o00 := u32(j * b_st + i)
				o10 := o00 + 1
				o11 := o00 + u32(b_st) + 1
				o01 := o00 + u32(b_st)
				pa := f_grid[o00]
				pb := f_grid[o10]
				pc := f_grid[o11]
				if mesh_dot(vec3_cross(pb - pa, pc - pa), n_grid[o00]) >= 0 {
					append(&m.indices, fb + o00, fb + o10, fb + o11, fb + o00, fb + o11, fb + o01)
					append(&m.indices, rb + o00, rb + o01, rb + o11, rb + o00, rb + o11, rb + o10)
				} else {
					append(&m.indices, fb + o00, fb + o01, fb + o11, fb + o00, fb + o11, fb + o10)
					append(&m.indices, rb + o00, rb + o10, rb + o11, rb + o00, rb + o11, rb + o01)
				}
			}
		}
		// Close perimeter edges cleanly
		for i in 0 ..< BU {
			z2_emit_quad_flat(m, f_grid[i], f_grid[i + 1], r_grid[i + 1], r_grid[i], {0, -1, 0}, cedar)
			b0 := BV * b_st + i
			z2_emit_quad_flat(m, f_grid[b0], f_grid[b0 + 1], r_grid[b0 + 1], r_grid[b0], {0, 1, 0}, cedar)
		}
		for j in 0 ..< BV {
			l0 := j * b_st
			l1 := (j + 1) * b_st
			z2_emit_quad_flat(m, f_grid[l0], f_grid[l1], r_grid[l1], r_grid[l0], -wr, cedar)
			r0 := j * b_st + BU
			r1 := (j + 1) * b_st + BU
			z2_emit_quad_flat(m, f_grid[r0], f_grid[r1], r_grid[r1], r_grid[r0], wr, cedar)
		}

		// Two cedar mounting tenons tying the couplet board solidly into the column/pier
		d0 := shaft_anchor ? H[1] : (H[1] - 0.018)
		d1 := H[1] + B[1] + B[2] + 0.006
		for ty_s in ([2]f32{-0.34 * bh, 0.34 * bh}) {
			z2_emit_oriented_prism(m, P_loc(O, R, Y, F, yaw, s * H[0], H[2] + ty_s, (d0 + d1) * 0.5), wr, Y, wf, 0.38 * bw, 0.085, max(d1 - d0, 0.02), cedar)
		}

		// 5-ring stepped gold/amber molding following curved board surface
		bm_ins := [5]f32{0.0, 0.22, 0.42, 0.68, 1.0}
		bm_z   := [5]f32{0.023, 0.031, 0.036, 0.032, 0.023}
		bm_col := [4]Vec4{amber, gold, amber, gold}
		BM_PERIM :: 72
		bm_rings: [5][BM_PERIM]Vec3
		for ri in 0 ..< 5 {
			hw := bw * 0.5 - B[3] * bm_ins[ri]
			hh := bh * 0.5 - B[3] * bm_ins[ri]
			zz := bm_z[ri]
			k := 0
			for i in 0 ..< 12 {
				xx := -hw + 2.0 * hw * f32(i) / 12.0
				bm_rings[ri][k] = C_loc(O, R, Y, F, yaw, s, H, B, xx, -hh, zz)
				k += 1
			}
			for i in 0 ..< 24 {
				yy := -hh + 2.0 * hh * f32(i) / 24.0
				bm_rings[ri][k] = C_loc(O, R, Y, F, yaw, s, H, B, hw, yy, zz)
				k += 1
			}
			for i in 0 ..< 12 {
				xx := hw - 2.0 * hw * f32(i) / 12.0
				bm_rings[ri][k] = C_loc(O, R, Y, F, yaw, s, H, B, xx, hh, zz)
				k += 1
			}
			for i in 0 ..< 24 {
				yy := hh - 2.0 * hh * f32(i) / 24.0
				bm_rings[ri][k] = C_loc(O, R, Y, F, yaw, s, H, B, -hw, yy, zz)
				k += 1
			}
		}
		for ri in 0 ..< 4 {
			for k in 0 ..< BM_PERIM {
				kn := (k + 1) % BM_PERIM
				z2_emit_quad_flat(m, bm_rings[ri][k], bm_rings[ri][kn], bm_rings[ri + 1][kn], bm_rings[ri + 1][k], wf, bm_col[ri])
			}
		}

		// 3 vertical brush-calligraphy characters per couplet board ("moon among mountains / clouds above water")
		em_v := 0.77 * (bw - 2.0 * B[3])
		vs := (s > 0) ? [3]string{SHAN, ZHONG, YUE} : [3]string{SHUI, SHANG, YUN}
		ys := [3]f32{0.290 * bh, 0.0, -0.290 * bh}
		for vi in 0 ..< 3 {
			emit_glyph(m, O, R, Y, F, yaw, s, H, B, 0.0, ys[vi], 0.022, em_v, vs[vi], true, amber, gold)
		}
	}
}

// Carved Qing stone doorway drum pier (baogushi) seated atop porch deck (y = 0.480):
// 16-petal lotus plinth + turned drum barrel + deeply carved spiral cloud-and-boss relief faces!
@(private="file")
z2_add_baogushi :: proc(m: ^Mesh_Data, base: Vec3, yaw, lx, lz, s: f32) {
	O := base + rot_y({lx, 0.480, lz}, yaw)
	P :: proc(O: Vec3, yaw: f32, q: Vec3) -> Vec3 { return O + rot_y(q, yaw) }

	ash       := Vec4{0.395, 0.414, 0.400, MAT_MATTE}
	jade      := Vec4{0.485, 0.505, 0.478, MAT_MATTE}
	highlight := Vec4{0.570, 0.584, 0.543, MAT_MATTE}
	recess    := Vec4{0.290, 0.312, 0.305, MAT_MATTE}

	// 1. Carved 16-petal lotus plinth (64 angular samples x 11 elliptical rings)
	PN :: 64
	p_rings := [11][3]f32{
		{-0.004, 0.188, 0.129}, {0.012, 0.195, 0.135}, {0.035, 0.195, 0.135}, {0.046, 0.181, 0.123},
		{ 0.057, 0.166, 0.112}, {0.078, 0.151, 0.103}, {0.102, 0.162, 0.110}, {0.127, 0.182, 0.122},
		{ 0.144, 0.188, 0.128}, {0.158, 0.188, 0.128}, {0.171, 0.173, 0.117},
	}
	lotus_a := [4]f32{0.012, 0.065, 0.052, 0.010}
	p_pos := make([]Vec3, 11 * PN, context.temp_allocator)
	for r in 0 ..< 11 {
		for i in 0 ..< PN {
			a := math.TAU * f32(i) / f32(PN)
			mul: f32 = 1.0
			if r >= 4 && r <= 7 {
				w := 0.5 + 0.5 * math.cos(16.0 * a)
				mul = 1.0 + lotus_a[r - 4] * w * w
			}
			p_pos[r * PN + i] = P(O, yaw, {p_rings[r][1] * mul * math.cos(a), p_rings[r][0], p_rings[r][2] * mul * math.sin(a)})
		}
	}
	p_off := u32(len(m.verts))
	for r in 0 ..< 11 {
		r0, r1 := max(r - 1, 0), min(r + 1, 10)
		col := ash
		if r == 0 || r == 2 || r == 8 { col = highlight } else if r == 3 || r == 4 { col = recess } else if r >= 5 && r <= 7 { col = jade }
		for i in 0 ..< PN {
			ip, in_i := (i + PN - 1) % PN, (i + 1) % PN
			dy := p_pos[r1 * PN + i] - p_pos[r0 * PN + i]
			da := p_pos[r * PN + in_i] - p_pos[r * PN + ip]
			nr := vec3_cross(dy, da)
			out_ref := p_pos[r * PN + i] - P(O, yaw, {0, p_rings[r][0], 0})
			if mesh_dot(nr, out_ref) < 0 { nr = -nr }
			n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_ref)
			append(&m.verts, Vertex3D{p_pos[r * PN + i], n, col, {0, 0}})
		}
	}
	for r in 0 ..< 10 {
		row0 := p_off + u32(r * PN)
		row1 := p_off + u32((r + 1) * PN)
		for i in 0 ..< PN {
			in_i := (i + 1) % PN
			ia, ib, ic, id := row0 + u32(i), row0 + u32(in_i), row1 + u32(in_i), row1 + u32(i)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}
	// Plinth bottom and top single-center cap fans
	p_bot := P(O, yaw, {0, p_rings[0][0], 0})
	p_top := P(O, yaw, {0, p_rings[10][0], 0})
	for i in 0 ..< PN {
		in_i := (i + 1) % PN
		z2_emit_tri_flat(m, p_bot, p_pos[i], p_pos[in_i], {0, -1, 0}, highlight)
		z2_emit_tri_flat(m, p_top, p_pos[10 * PN + in_i], p_pos[10 * PN + i], {0, 1, 0}, ash)
	}

	// 2. Upright turned stone drum barrel (96 angular samples x 13 rings, axis local Z)
	BN :: 96
	b_rings := [13][2]f32{
		{-0.100, 0.181}, {-0.104, 0.191}, {-0.099, 0.201}, {-0.088, 0.207},
		{-0.076, 0.207}, {-0.067, 0.201}, { 0.000, 0.204}, { 0.067, 0.201},
		{ 0.076, 0.207}, { 0.088, 0.207}, { 0.099, 0.201}, { 0.104, 0.191},
		{ 0.100, 0.181},
	}
	b_pos := make([]Vec3, 13 * BN, context.temp_allocator)
	for r in 0 ..< 13 {
		for i in 0 ..< BN {
			a := math.TAU * f32(i) / f32(BN)
			b_pos[r * BN + i] = P(O, yaw, {b_rings[r][1] * math.cos(a), 0.363 + b_rings[r][1] * math.sin(a), b_rings[r][0]})
		}
	}
	b_off := u32(len(m.verts))
	for r in 0 ..< 13 {
		r0, r1 := max(r - 1, 0), min(r + 1, 12)
		col := ash
		if r == 1 || r == 2 || r == 9 || r == 10 { col = highlight } else if r == 4 || r == 7 { col = recess }
		for i in 0 ..< BN {
			ip, in_i := (i + BN - 1) % BN, (i + 1) % BN
			da := b_pos[r * BN + in_i] - b_pos[r * BN + ip]
			dz := b_pos[r1 * BN + i] - b_pos[r0 * BN + i]
			nr := vec3_cross(da, dz)
			out_ref := b_pos[r * BN + i] - P(O, yaw, {0, 0.363, b_rings[r][0]})
			if mesh_dot(nr, out_ref) < 0 { nr = -nr }
			n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_ref)
			append(&m.verts, Vertex3D{b_pos[r * BN + i], n, col, {0, 0}})
		}
	}
	for r in 0 ..< 12 {
		row0 := b_off + u32(r * BN)
		row1 := b_off + u32((r + 1) * BN)
		for i in 0 ..< BN {
			in_i := (i + 1) % BN
			ia, ib, ic, id := row0 + u32(i), row0 + u32(in_i), row1 + u32(in_i), row1 + u32(i)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}

	// 3. Both carved spiral cloud-and-boss relief drum faces (36 radial rings x 96 angular samples + 1 center)
	bs_s :: proc(t: f32) -> f32 {
		v := clamp(t, f32(0.0), f32(1.0))
		return v * v * (3.0 - 2.0 * v)
	}
	bs_g :: proc(t: f32) -> f32 { return math.exp(-t * t) }

	FR :: 36
	f_pos := make([]Vec3, FR * BN, context.temp_allocator)
	f_col := make([]Vec4, FR * BN, context.temp_allocator)
	for q in ([2]f32{-1.0, 1.0}) {
		for j in 0 ..< FR {
			u := f32(j + 1) / f32(FR)
			rr := 0.181 * u
			env := bs_s(u / 0.18) * bs_s((0.82 - u) / 0.13)
			fade := bs_s((1.0 - u) / 0.045)
			h_base := 0.008 * bs_g(u / 0.145) + 0.006 * bs_g((u - 0.885) / 0.032) - 0.002 * bs_g((u - 0.805) / 0.025)
			for i in 0 ..< BN {
				a := math.TAU * f32(i) / f32(BN)
				b_ang := 3.0 * a - 12.5663706 * u * s
				l0 := 0.5 + 0.5 * math.cos(b_ang)
				lobes := l0 * l0 * l0 * l0
				c0 := 0.5 + 0.5 * math.cos(2.0 * b_ang + 0.65)
				curls := c0 * c0 * c0
				H_rel := h_base + env * (0.010 * lobes + 0.002 * curls)
				f_pos[j * BN + i] = P(O, yaw, {rr * math.cos(a), 0.363 + rr * math.sin(a), q * (0.100 + H_rel * fade)})
				vc := ash
				if u < 0.145 || (u > 0.850 && u < 0.925) {
					vc = highlight
				} else if u > 0.775 && u < 0.835 {
					vc = recess
				} else {
					t_mix := clamp(lobes * env, f32(0.0), f32(1.0))
					vc = {lerp_f32(ash.x, jade.x, t_mix), lerp_f32(ash.y, jade.y, t_mix), lerp_f32(ash.z, jade.z, t_mix), MAT_MATTE}
				}
				f_col[j * BN + i] = vc
			}
		}

		exp_n := rot_y({0, 0, q}, yaw)
		ctr_idx := u32(len(m.verts))
		ctr_pos := P(O, yaw, {0, 0.363, q * 0.108})
		append(&m.verts, Vertex3D{ctr_pos, exp_n, highlight, {0.5, 0.5}})
		f_off := u32(len(m.verts))
		for j in 0 ..< FR {
			j0, j1 := max(j - 1, 0), min(j + 1, FR - 1)
			for i in 0 ..< BN {
				ip, in_i := (i + BN - 1) % BN, (i + 1) % BN
				dr := (j == 0) ? (f_pos[1 * BN + i] - ctr_pos) : (f_pos[j1 * BN + i] - f_pos[j0 * BN + i])
				da := f_pos[j * BN + in_i] - f_pos[j * BN + ip]
				nr := vec3_cross(dr, da) * q
				if mesh_dot(nr, exp_n) < 0 { nr = -nr }
				n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : exp_n
				append(&m.verts, Vertex3D{f_pos[j * BN + i], n, f_col[j * BN + i], {0, 0}})
			}
		}
		// Center fan
		for i in 0 ..< BN {
			in_i := (i + 1) % BN
			a0 := f_off + u32(i)
			a1 := f_off + u32(in_i)
			if mesh_dot(vec3_cross(m.verts[a0].pos - ctr_pos, m.verts[a1].pos - ctr_pos), exp_n) >= 0 {
				append(&m.indices, ctr_idx, a0, a1)
			} else {
				append(&m.indices, ctr_idx, a1, a0)
			}
		}
		// Radial strips
		for j in 0 ..< FR - 1 {
			r0 := f_off + u32(j * BN)
			r1 := f_off + u32((j + 1) * BN)
			for i in 0 ..< BN {
				in_i := (i + 1) % BN
				ia, ib, ic, id := r0 + u32(i), r0 + u32(in_i), r1 + u32(in_i), r1 + u32(i)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), exp_n) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}
}

// Round split-bamboo Sichuan songbird cage hanging beneath eave with domed bamboo-rib lattice,
// brass hook, porcelain seed cup, perch & sculpted laughing thrush silhouette!
@(private="file")
z2_add_birdcage :: proc(m: ^Mesh_Data, base: Vec3, yaw, x, H, D, k, turn: f32) {
	A := base + rot_y({x, H, D + 0.365}, yaw)
	cyaw := yaw + turn
	P :: proc(A: Vec3, cyaw, k: f32, q: Vec3) -> Vec3 { return A + rot_y(q * k, cyaw) }

	B := Vec4{0.790, 0.560, 0.265, MAT_BAMBOO}
	J := Vec4{0.610, 0.365, 0.135, MAT_BAMBOO}
	W := Vec4{0.310, 0.155, 0.065, MAT_WOOD}
	G := Vec4{0.820, 0.535, 0.195, MAT_GLAZED}
	C := Vec4{0.860, 0.910, 0.855, MAT_GLAZED}
	L := Vec4{0.085, 0.235, 0.470, MAT_GLAZED}
	F := Vec4{0.235, 0.139, 0.077, MAT_MATTE}
	T_col := Vec4{0.115, 0.078, 0.054, MAT_MATTE}
	U_col := Vec4{0.715, 0.473, 0.225, MAT_MATTE}

	// 1. Cedar wall cleat & diagonal support brace
	add_box(m, base + rot_y({x, H, D + 0.198}, yaw), {0.058, 0.062, 0.436}, yaw, W)
	add_cylinder_between(m, base + rot_y({x, H - 0.185, D}, yaw), base + rot_y({x, H - 0.026, D + 0.276}, yaw), 0.016, 0.016, 8, W, true)

	// 2. Brass eye, curved S-hook, turned crown spindle & brass collar
	add_arch_torus(m, P(A, cyaw, k, {0, -0.046, 0}), rot_y({1, 0, 0}, cyaw), {0, 1, 0}, 0.027 * k, 0.005 * k, 24, 7, G)
	{
		hk_pts: [22]Vec3
		hk_rad: [22]f32
		for i in 0 ..= 18 {
			ang := -0.22 + (math.PI + 0.22) * f32(i) / 18.0
			hk_pts[i] = P(A, cyaw, k, {0.031 * math.cos(ang), -0.085 + 0.031 * math.sin(ang), 0})
			hk_rad[i] = 0.0055 * k
		}
		hk_pts[19] = P(A, cyaw, k, {-0.026, -0.111, 0})
		hk_pts[20] = P(A, cyaw, k, { 0.000, -0.135, 0})
		hk_pts[21] = P(A, cyaw, k, { 0.000, -0.165, 0})
		hk_rad[19], hk_rad[20], hk_rad[21] = 0.0055 * k, 0.0055 * k, 0.0055 * k
		add_tube_path(m, hk_pts[:], hk_rad[:], 8, G, true)
	}
	crown_p := [5][2]f32{
		{0.025 * k, -0.202 * k}, {0.039 * k, -0.194 * k}, {0.042 * k, -0.179 * k},
		{0.023 * k, -0.164 * k}, {0.012 * k, -0.148 * k},
	}
	add_lathe(m, A, crown_p[:], 24, J, true, true)
	add_arch_torus(m, P(A, cyaw, k, {0, -0.166, 0}), rot_y({1, 0, 0}, cyaw), rot_y({0, 0, 1}, cyaw), 0.024 * k, 0.004 * k, 24, 6, G)

	// 3. 36 split-bamboo curved dome & vertical cage ribs (every 6th rib thicker honey bamboo)
	for i in 0 ..< 36 {
		a := math.TAU * f32(i) / 36.0
		R_ax := Vec3{math.cos(a), 0, math.sin(a)}
		E_ax := Vec3{-math.sin(a), 0, math.cos(a)}
		is_major := (i % 6 == 0)
		rc := is_major ? J : B
		hw_t: f32 = (is_major ? 1.28 : 1.0) * 0.0031 * k
		hw_r: f32 = (is_major ? 1.28 : 1.0) * 0.0022 * k

		RIB_N :: 16
		r_ctr: [RIB_N]Vec3
		for j in 0 ..= 12 {
			t := 0.18 + (math.PI * 0.5 - 0.18) * f32(j) / 12.0
			r_ctr[j] = P(A, cyaw, k, R_ax * (0.192 * math.sin(t)) + Vec3{0, -0.187 - 0.161 * (1.0 - math.cos(t)), 0})
		}
		r_ctr[13] = P(A, cyaw, k, R_ax * 0.192 + Vec3{0, -0.425, 0})
		r_ctr[14] = P(A, cyaw, k, R_ax * 0.192 + Vec3{0, -0.515, 0})
		r_ctr[15] = P(A, cyaw, k, R_ax * 0.192 + Vec3{0, -0.614, 0})

		wE := rot_y(E_ax, cyaw)
		rib_off := u32(len(m.verts))
		RS :: 6
		for j in 0 ..< RIB_N {
			dp := r_ctr[min(j + 1, RIB_N - 1)] - r_ctr[max(j - 1, 0)]
			T_d := vec3_norm(dp)
			V_d := vec3_norm(vec3_cross(T_d, wE))
			for s in 0 ..< RS {
				b := math.TAU * f32(s) / f32(RS)
				cb, sb := math.cos(b), math.sin(b)
				vp := r_ctr[j] + wE * (hw_t * cb) + V_d * (hw_r * sb)
				vn := vec3_norm(wE * (cb / hw_t) + V_d * (sb / hw_r))
				append(&m.verts, Vertex3D{vp, vn, rc, {0, 0}})
			}
		}
		for j in 0 ..< RIB_N - 1 {
			r0 := rib_off + u32(j * RS)
			r1 := rib_off + u32((j + 1) * RS)
			for s in 0 ..< RS {
				sn := (s + 1) % RS
				ia, ib, ic, id := r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r1 + u32(s)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}

	// 4. Horizontal bamboo hoops, dome binding hoop, dark-cedar base tray & brass rim
	ax_x := rot_y({1, 0, 0}, cyaw)
	ax_z := rot_y({0, 0, 1}, cyaw)
	for hp in ([4][3]f32{
		{-0.348, 0.194, 0.0055}, {-0.402, 0.194, 0.0038},
		{-0.535, 0.194, 0.0042}, {-0.606, 0.194, 0.0060},
	}) {
		add_arch_torus(m, P(A, cyaw, k, {0, hp[0], 0}), ax_x, ax_z, hp[1] * k, hp[2] * k, 48, 6, J)
	}
	{
		td: f32 = 0.91
		rd := 0.192 * math.sin(td) + 0.002
		yd := -0.187 - 0.161 * (1.0 - math.cos(td))
		add_arch_torus(m, P(A, cyaw, k, {0, yd, 0}), ax_x, ax_z, rd * k, 0.004 * k, 40, 6, B)
	}
	tray_p := [4][2]f32{
		{0.186 * k, -0.646 * k}, {0.202 * k, -0.635 * k},
		{0.202 * k, -0.613 * k}, {0.196 * k, -0.603 * k},
	}
	add_lathe(m, A, tray_p[:], 48, W, true, true)
	add_arch_torus(m, P(A, cyaw, k, {0, -0.619, 0}), ax_x, ax_z, 0.202 * k, 0.0035 * k, 48, 6, G)

	// 5. Wooden perch with brass sockets + hollow porcelain seed cup with cobalt rim & 9 seeds
	add_cylinder_between(m, P(A, cyaw, k, {0, -0.514, -0.193}), P(A, cyaw, k, {0, -0.514, 0.193}), 0.009 * k, 0.009 * k, 12, W, true)
	for zs in ([2]f32{-0.185, 0.185}) {
		add_cylinder_between(m, P(A, cyaw, k, {0, -0.514, zs - 0.008}), P(A, cyaw, k, {0, -0.514, zs + 0.008}), 0.012 * k, 0.012 * k, 10, G, true)
	}
	Q := Vec3{0.127, -0.566, 0.060}
	Qw := P(A, cyaw, k, Q)
	cup_p := [6][2]f32{
		{0.022 * k, 0.000 * k}, {0.028 * k, 0.007 * k}, {0.039 * k, 0.049 * k},
		{0.039 * k, 0.055 * k}, {0.033 * k, 0.055 * k}, {0.024 * k, 0.012 * k},
	}
	add_lathe(m, Qw, cup_p[:], 24, C, true, false)
	// Inner floor cap at dy = 0.012*k
	for s in 0 ..< 24 {
		a0 := math.TAU * f32(s) / 24.0
		a1 := math.TAU * f32((s + 1) % 24) / 24.0
		z2_emit_tri_flat(m, Qw + Vec3{0, 0.012 * k, 0}, Qw + Vec3{0.024 * k * math.cos(a1), 0.012 * k, 0.024 * k * math.sin(a1)}, Qw + Vec3{0.024 * k * math.cos(a0), 0.012 * k, 0.024 * k * math.sin(a0)}, {0, 1, 0}, C)
	}
	add_arch_torus(m, Qw + Vec3{0, 0.053 * k, 0}, ax_x, ax_z, 0.036 * k, 0.0035 * k, 24, 6, L)
	add_arch_torus(m, Qw + Vec3{0, 0.034 * k, 0}, ax_x, ax_z, 0.0355 * k, 0.0018 * k, 24, 5, L)
	add_box(m, P(A, cyaw, k, Q + {0.031, 0.009, 0}), Vec3{0.049, 0.012, 0.021} * k, cyaw, W)
	seed_col := Vec4{0.580, 0.395, 0.160, MAT_MATTE}
	add_cylinder(m, Qw + Vec3{0, 0.034 * k, 0}, 0.030 * k, 0.030 * k, 0.004 * k, 20, seed_col)
	for si in 0 ..< 9 {
		sa := math.TAU * f32(si) / 9.0
		z2_emit_ellipsoid(m, P(A, cyaw, k, Q + {0.019 * math.cos(sa), 0.041, 0.019 * math.sin(sa)}), Vec3{0.004, 0.0025, 0.003} * k, cyaw + sa, 4, 6, seed_col)
	}

	// 6. Sculpted Sichuan Laughing Thrush (Hua-mei) perched inside facing +X!
	z2_emit_ellipsoid(m, P(A, cyaw, k, {-0.012, -0.444, 0}), Vec3{0.066, 0.047, 0.039} * k, cyaw, 10, 16, F)
	z2_emit_ellipsoid(m, P(A, cyaw, k, { 0.037, -0.405, 0}), Vec3{0.035, 0.034, 0.032} * k, cyaw, 9, 14, F)
	z2_emit_ellipsoid(m, P(A, cyaw, k, { 0.026, -0.446, 0}), Vec3{0.032, 0.036, 0.034} * k, cyaw, 8, 12, U_col)
	for zs in ([2]f32{-1.0, 1.0}) {
		z2_emit_ellipsoid(m, P(A, cyaw, k, {-0.023, -0.438, zs * 0.031}), Vec3{0.052, 0.026, 0.010} * k, cyaw, 7, 12, T_col)
		z2_emit_ellipsoid(m, P(A, cyaw, k, { 0.050, -0.399, zs * 0.029}), Vec3{0.004, 0.004, 0.004} * k, cyaw, 5, 8, {0.035, 0.024, 0.017, MAT_GLAZED})
		eb_pts: [7]Vec3
		eb_rad: [7]f32
		for ei in 0 ..= 6 {
			et := f32(ei) / 6.0
			eb_pts[ei] = P(A, cyaw, k, {0.028 + 0.031 * et, -0.390 + 0.003 * math.sin(math.PI * et), zs * 0.029})
			eb_rad[ei] = 0.002 * k
		}
		add_tube_path(m, eb_pts[:], eb_rad[:], 5, U_col, true)
		add_cylinder_between(m, P(A, cyaw, k, {0.0, -0.477, zs * 0.011}), P(A, cyaw, k, {0.0, -0.505, zs * 0.011}), 0.003 * k, 0.003 * k, 6, U_col, true)
		add_cylinder_between(m, P(A, cyaw, k, {-0.012, -0.505, zs * 0.011}), P(A, cyaw, k, {0.012, -0.505, zs * 0.011}), 0.0025 * k, 0.0025 * k, 6, U_col, true)
	}
	add_cylinder_between(m, P(A, cyaw, k, {-0.054, -0.445, 0}), P(A, cyaw, k, {-0.135, -0.478, 0}), 0.016 * k, 0.005 * k, 8, T_col, true)
	add_cylinder_between(m, P(A, cyaw, k, { 0.066, -0.404, 0}), P(A, cyaw, k, { 0.094, -0.409, 0}), 0.008 * k, 0.0015 * k, 8, U_col, true)
}

// High-resolution Paifang cast-bronze wind-bell (32-sector bell body + 24-sector engraved brass leaf wind-vane).
@(private="file")
z2_add_paifang_wind_bell :: proc(m: ^Mesh_Data, a: Vec3, yaw, k: f32, vane_yaw_off := f32(0.0)) {
	if k <= 1e-4 {
		return
	}
	B := Vec4{0.49, 0.29, 0.105, MAT_GLAZED}
	G := Vec4{0.83, 0.59, 0.23, MAT_GLAZED}
	V := Vec4{0.125, 0.285, 0.235, MAT_GLAZED}
	W := Vec4{0.39, 0.145, 0.055, MAT_WOOD}
	C := Vec4{0.235, 0.085, 0.043, MAT_MATTE}
	L := Vec4{0.88, 0.705, 0.39, MAT_MATTE}

	emit_lathe_hr :: proc(m: ^Mesh_Data, a: Vec3, yaw, k: f32, prof: [][2]f32, segs: int, cols: []Vec4) {
		n_pts := len(prof)
		for bi in 0 ..< n_pts {
			r0, d0 := prof[bi][0], prof[bi][1]
			r1, d1 := prof[(bi + 1) % n_pts][0], prof[(bi + 1) % n_pts][1]
			dr, dd := r1 - r0, d1 - d0
			if dr * dr + dd * dd < 1e-12 { continue }
			col := cols[bi % len(cols)]
			base_v := u32(len(m.verts))
			for i in 0 ..< segs {
				th := math.TAU * f32(i) / f32(segs)
				ct, st := math.cos(th), math.sin(th)
				p0 := a + rot_y({r0 * ct * k, -d0 * k, r0 * st * k}, yaw)
				p1 := a + rot_y({r1 * ct * k, -d1 * k, r1 * st * k}, yaw)
				n := vec3_norm(rot_y({dd * ct, dr, dd * st}, yaw))
				append(&m.verts, Vertex3D{p0, n, col, {0, 0}}, Vertex3D{p1, n, col, {0, 1}})
			}
			for i in 0 ..< segs {
				jn := (i + 1) % segs
				a0 := base_v + u32(i * 2)
				d_0 := a0 + 1
				a1 := base_v + u32(jn * 2)
				d_1 := a1 + 1
				pa0, pa1, pd0, pd1 := m.verts[a0].pos, m.verts[a1].pos, m.verts[d_0].pos, m.verts[d_1].pos
				c0 := vec3_cross(pa1 - pa0, pd0 - pa0)
				if mesh_dot(c0, c0) > 1e-18 {
					if mesh_dot(c0, m.verts[a0].normal + m.verts[a1].normal + m.verts[d_0].normal) >= 0 {
						append(&m.indices, a0, a1, d_0)
					} else {
						append(&m.indices, a0, d_0, a1)
					}
				}
				c1 := vec3_cross(pd1 - pa1, pd0 - pa1)
				if mesh_dot(c1, c1) > 1e-18 {
					if mesh_dot(c1, m.verts[a1].normal + m.verts[d_1].normal + m.verts[d_0].normal) >= 0 {
						append(&m.indices, a1, d_1, d_0)
					} else {
						append(&m.indices, a1, d_0, d_1)
					}
				}
			}
		}
	}

	bell_prof := [15][2]f32{
		{0.012, 0.084}, {0.029, 0.086}, {0.049, 0.096}, {0.064, 0.115}, {0.073, 0.141},
		{0.076, 0.174}, {0.082, 0.195}, {0.091, 0.202}, {0.091, 0.213}, {0.079, 0.213},
		{0.069, 0.190}, {0.063, 0.144}, {0.052, 0.120}, {0.028, 0.103}, {0.012, 0.102},
	}
	bell_cols: [15]Vec4
	for bi in 0 ..< 15 {
		bc := B
		if bi == 0 || bi == 6 || bi == 7 || bi == 8 { bc = G } else if bi == 4 || bi == 10 { bc = V }
		if bi >= 9 && bi <= 13 { bc = {bc.x * 0.64, bc.y * 0.64, bc.z * 0.64, bc.w} }
		bell_cols[bi] = bc
	}
	emit_lathe_hr(m, a, yaw, k, bell_prof[:], 32, bell_cols[:])

	add_cylinder_between(m, a + Vec3{0, 0.012 * k, 0}, a + Vec3{0, -0.325 * k, 0}, 0.006 * k, 0.006 * k, 10, C, true)
	ferr_prof := [4][2]f32{{0.006, 0.063}, {0.016, 0.063}, {0.016, 0.084}, {0.006, 0.084}}
	ferr_cols := [4]Vec4{G, G, G, G}
	emit_lathe_hr(m, a, yaw, k, ferr_prof[:], 12, ferr_cols[:])

	clap_prof := [6][2]f32{{0.006, 0.182}, {0.021, 0.189}, {0.029, 0.207}, {0.026, 0.225}, {0.014, 0.235}, {0.006, 0.235}}
	clap_cols := [6]Vec4{W, W, W, W, W, W}
	emit_lathe_hr(m, a, yaw, k, clap_prof[:], 16, clap_cols[:])

	// Engraved 24-sector brass leaf wind-vane (4 intervals x 6 sub-steps = 24 vertical bands)
	vyaw := yaw + vane_yaw_off
	vr := [5][4]f32{
		{0.320, 0.009, 0.004, 0.000}, {0.345, 0.027, 0.005, 0.003},
		{0.389, 0.039, 0.006, 0.010}, {0.435, 0.024, 0.005, 0.020}, {0.473, 0.004, 0.003, 0.031},
	}
	vcols := [4]Vec4{G, L, L, G}
	VN :: 24
	ROWS :: 25
	vp := make([]Vec3, ROWS * VN, context.temp_allocator)
	vd: [ROWS]f32
	vrx: [ROWS]f32
	vrz: [ROWS]f32
	vxo: [ROWS]f32
	for s_i in 0 ..< ROWS {
		seg := min(s_i / 6, 3)
		ft := f32(s_i - seg * 6) / 6.0
		dd := lerp_f32(vr[seg][0], vr[seg + 1][0], ft)
		rx := lerp_f32(vr[seg][1], vr[seg + 1][1], ft)
		rz := lerp_f32(vr[seg][2], vr[seg + 1][2], ft)
		xo := lerp_f32(vr[seg][3], vr[seg + 1][3], ft)
		vd[s_i], vrx[s_i], vrz[s_i], vxo[s_i] = dd, rx, rz, xo
		for i in 0 ..< VN {
			th := math.TAU * f32(i) / f32(VN)
			groove := abs(math.cos(th)) < 0.14 && dd > 0.345 && dd < 0.435
			rz_eff := groove ? (rz * 0.72) : rz
			vp[s_i * VN + i] = a + rot_y(Vec3{xo + rx * math.cos(th), -dd, rz_eff * math.sin(th)} * k, vyaw)
		}
	}
	for s_i in 0 ..< ROWS - 1 {
		base_c := vcols[min(s_i / 6, 3)]
		dm := 0.5 * (vd[s_i] + vd[s_i + 1])
		rxm := max(0.5 * (vrx[s_i] + vrx[s_i + 1]), 1e-4)
		rzm := max(0.5 * (vrz[s_i] + vrz[s_i + 1]), 1e-4)
		for i in 0 ..< VN {
			jn := (i + 1) % VN
			thm := math.TAU * (f32(i) + 0.5) / f32(VN)
			groove := abs(math.cos(thm)) < 0.14 && dm > 0.345 && dm < 0.435
			en := vec3_norm(rot_y({math.cos(thm) / rxm, 0, math.sin(thm) / rzm}, vyaw))
			z2_emit_quad_flat(m, vp[s_i * VN + i], vp[s_i * VN + jn], vp[(s_i + 1) * VN + jn], vp[(s_i + 1) * VN + i], en, groove ? B : base_c)
		}
	}
	top_c := a + rot_y({vxo[0] * k, -vd[0] * k, 0}, vyaw)
	bot_c := a + rot_y({vxo[ROWS - 1] * k, -vd[ROWS - 1] * k, 0}, vyaw)
	for i in 0 ..< VN {
		jn := (i + 1) % VN
		z2_emit_tri_flat(m, top_c, vp[jn], vp[i], {0, 1, 0}, G)
		z2_emit_tri_flat(m, bot_c, vp[(ROWS - 1) * VN + i], vp[(ROWS - 1) * VN + jn], {0, -1, 0}, G)
	}
}

// 24-sector multi-parasol bronze pagoda spire crowning distant skyline pavilions & pagodas.
@(private="file")
z2_add_skyline_parasol_spire :: proc(m: ^Mesh_Data, O: Vec3, S: f32) {
	ink    := Vec4{0.105, 0.155, 0.175, MAT_ROOF}
	jade   := Vec4{0.240, 0.360, 0.360, MAT_ROOF}
	bronze := Vec4{0.780, 0.560, 0.240, MAT_GLAZED}
	SN :: 24
	shaft := [3][2]f32{{0.095 * S, 0}, {0.062 * S, 1.48 * S}, {0.018 * S, 2.18 * S}}
	add_lathe(m, O, shaft[:], SN, bronze, true, false)
	tip := O + Vec3{0, 2.31 * S, 0}
	for i in 0 ..< SN {
		a0 := math.TAU * f32(i) / f32(SN)
		a1 := math.TAU * f32((i + 1) % SN) / f32(SN)
		p0 := O + Vec3{0.018 * S * math.cos(a0), 2.18 * S, 0.018 * S * math.sin(a0)}
		p1 := O + Vec3{0.018 * S * math.cos(a1), 2.18 * S, 0.018 * S * math.sin(a1)}
		am := 0.5 * (a0 + a1)
		z2_emit_tri_flat(m, p0, tip, p1, {math.cos(am), 0.3, math.sin(am)}, bronze)
	}
	p_cols := [4]Vec4{ink, jade, bronze, bronze}
	for k in 0 ..< 5 {
		fk := f32(k)
		H := (0.58 + 0.255 * fk) * S
		R := (0.39 - 0.058 * fk) * S
		prof := [5][2]f32{
			{0.045 * S, H - 0.055 * S},
			{R,         H - 0.085 * S},
			{R + 0.018 * S, H},
			{0.62 * R,  H + 0.035 * S},
			{0.045 * S, H + 0.105 * S},
		}
		for b in 0 ..< 4 {
			r0, y0 := prof[b][0], prof[b][1]
			r1, y1 := prof[b + 1][0], prof[b + 1][1]
			dr, dy := r1 - r0, y1 - y0
			for i in 0 ..< SN {
				a0 := math.TAU * f32(i) / f32(SN)
				a1 := math.TAU * f32((i + 1) % SN) / f32(SN)
				am := 0.5 * (a0 + a1)
				q00 := O + Vec3{r0 * math.cos(a0), y0, r0 * math.sin(a0)}
				q01 := O + Vec3{r0 * math.cos(a1), y0, r0 * math.sin(a1)}
				q11 := O + Vec3{r1 * math.cos(a1), y1, r1 * math.sin(a1)}
				q10 := O + Vec3{r1 * math.cos(a0), y1, r1 * math.sin(a0)}
				en := vec3_norm({dy * math.cos(am), -dr, dy * math.sin(am)})
				z2_emit_quad_flat(m, q00, q10, q11, q01, en, p_cols[b])
			}
		}
	}
}

// 72-step beveled stone mountain stair ribbon raycast-grounded into a karst buttress mesh slice.
@(private="file")
z2_add_skyline_stair_ribbon :: proc(
	m: ^Mesh_Data,
	cx, cz: f32,
	tri_start, tri_end: int,
	is_nw: bool,
) {
	slab := Vec4{0.48, 0.51, 0.46, MAT_COBBLE}
	bed  := Vec4{0.34, 0.39, 0.38, MAT_ROCK}

	ray_buttress :: proc(m: ^Mesh_Data, tri_start, tri_end: int, orig, dir: Vec3) -> (hit: Vec3, ok: bool) {
		best_t: f32 = 1e9
		found := false
		for ti := tri_start; ti + 2 < tri_end; ti += 3 {
			v0 := m.verts[m.indices[ti + 0]].pos
			v1 := m.verts[m.indices[ti + 1]].pos
			v2 := m.verts[m.indices[ti + 2]].pos
			e1 := v1 - v0
			e2 := v2 - v0
			h := vec3_cross(dir, e2)
			a := mesh_dot(e1, h)
			if abs(a) < 1e-7 { continue }
			f := 1.0 / a
			s := orig - v0
			u := f * mesh_dot(s, h)
			if u < 0.0 || u > 1.0 { continue }
			q := vec3_cross(s, e1)
			v := f * mesh_dot(dir, q)
			if v < 0.0 || u + v > 1.0 { continue }
			t := f * mesh_dot(e2, q)
			if t > 0.05 && t < best_t {
				best_t = t
				found = true
			}
		}
		if found {
			return orig + dir * best_t, true
		}
		return {}, false
	}

	N_STEPS :: 72
	hits:  [N_STEPS]Vec3
	dirs:  [N_STEPS]Vec3
	valid: [N_STEPS]bool
	for i in 0 ..< N_STEPS {
		t := f32(i) / 71.0
		ang := is_nw ? (0.81 + 0.88 * math.sin(4.6 * t)) : (-2.11 + 0.82 * math.sin(4.6 * t))
		yy  := is_nw ? (23.95 - 0.175 * f32(i)) : (20.15 - 0.155 * f32(i))
		D := Vec3{math.cos(ang), 0, math.sin(ang)}
		dirs[i] = D
		orig := Vec3{cx, yy - 0.12, cz} + D * 22.0
		hp, ok := ray_buttress(m, tri_start, tri_end, orig, -D)
		hits[i] = hp
		valid[i] = ok
	}

	for i in 0 ..< N_STEPS {
		if !valid[i] { continue }
		B := hits[i]
		D := dirs[i]
		F := Vec3{-D.z, 0, D.x}
		step_span: f32 = 0.24
		if i + 1 < N_STEPS && valid[i + 1] {
			step_span = abs(mesh_dot(hits[i + 1] - B, F))
		} else if i > 0 && valid[i - 1] {
			step_span = abs(mesh_dot(B - hits[i - 1], F))
		}
		half_run := max(f32(0.20), 0.55 * step_span)
		hw_d: f32 = 0.64
		ctr := B + D * 0.16 + Vec3{0, 0.12, 0}

		// 3-ring solid beveled stone stair slab (embedded >= 0.48m inward into cliff rock!)
		r_spec := [3][3]f32{
			{-0.115, hw_d,        half_run},
			{ 0.080, hw_d,        half_run},
			{ 0.115, hw_d - 0.035, half_run - 0.035},
		}
		rings: [3][4]Vec3
		for ri in 0 ..< 3 {
			dy, hd, hf := r_spec[ri][0], r_spec[ri][1], r_spec[ri][2]
			rings[ri][0] = ctr - D * hd - F * hf + Vec3{0, dy, 0}
			rings[ri][1] = ctr + D * hd - F * hf + Vec3{0, dy, 0}
			rings[ri][2] = ctr + D * hd + F * hf + Vec3{0, dy, 0}
			rings[ri][3] = ctr - D * hd + F * hf + Vec3{0, dy, 0}
		}
		for ri in 0 ..< 2 {
			col := (ri == 1) ? slab : bed
			for e in 0 ..< 4 {
				en := (e + 1) % 4
				qa, qb, qc, qd := rings[ri][e], rings[ri][en], rings[ri + 1][en], rings[ri + 1][e]
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - ctr), col)
			}
		}
		z2_emit_quad_flat(m, rings[2][0], rings[2][1], rings[2][2], rings[2][3], {0, 1, 0}, slab)
		z2_emit_quad_flat(m, rings[0][0], rings[0][3], rings[0][2], rings[0][1], {0, -1, 0}, bed)
	}

	// Pass-5 Singularity: 3 arched stone mountain gateways (shanmen) spanning each skyline stair ribbon
	for gi in ([3]int{10, 37, 60}) {
		if gi > 0 && gi + 1 < N_STEPS && valid[gi - 1] && valid[gi] && valid[gi + 1] {
			s2_add_shanmen_gate(m, hits[gi], dirs[gi])
		}
	}
}

// Concave foot-worn stone step tread with chiseled front bevels, paired carved chuitou cheek reliefs,
// outer scroll coils & optional corner moss (also supports scaled Paifang caps & Overlook ashlar sills!).
@(private="file")
add_worn_tread_ex :: proc(
	m: ^Mesh_Data,
	c: Vec3,
	yaw, sign: f32,
	col, cheek_col: Vec4,
	su, sh, sv: f32,
	wear_amp: f32,
	add_cheeks: bool,
	add_step_moss: bool,
	paifang_moss := false,
	west_moss_col := Vec4{},
) {
	P :: proc(c: Vec3, yaw, sign, su, sh, sv, u, h, v: f32) -> Vec3 {
		return c + rot_y({sign * v * sv, h * sh, u * su}, yaw)
	}
	NU :: 24
	NV :: 8
	eval_h :: proc(a, b, wear_amp, sh: f32) -> f32 {
		F := max(f32(0.0), 1.0 - a * a)
		G := max(f32(0.0), 1.0 - b * b)
		return 0.0275 - (wear_amp / max(sh, 1e-4)) * F * F * G * G * (1.0 + 0.12 * math.sin(9.0 * a + 2.0 * b))
	}

	// 1. Indexed 24x8 concave foot-worn top stone grid
	grid_pts: [NV + 1][NU + 1]Vec3
	grid_off := u32(len(m.verts))
	du_step := (2.0 * 0.933 / f32(NU)) * su
	dv_step := (2.0 * 0.158 / f32(NV)) * sv
	for j in 0 ..= NV {
		b := 2.0 * f32(j) / f32(NV) - 1.0
		v := 0.158 * b
		for i in 0 ..= NU {
			a := 2.0 * f32(i) / f32(NU) - 1.0
			u := 0.933 * a
			h := eval_h(a, b, wear_amp, sh)
			grid_pts[j][i] = P(c, yaw, sign, su, sh, sv, u, h, v)
		}
	}
	for j in 0 ..= NV {
		b := 2.0 * f32(j) / f32(NV) - 1.0
		G := max(f32(0.0), 1.0 - b * b)
		for i in 0 ..= NU {
			a := 2.0 * f32(i) / f32(NU) - 1.0
			F := max(f32(0.0), 1.0 - a * a)
			dh_du: f32 = 0.0
			dh_dv: f32 = 0.0
			if i > 0 && i < NU {
				h_m := eval_h(2.0 * f32(i - 1) / f32(NU) - 1.0, b, wear_amp, sh) * sh
				h_p := eval_h(2.0 * f32(i + 1) / f32(NU) - 1.0, b, wear_amp, sh) * sh
				dh_du = (h_p - h_m) / (2.0 * du_step)
			}
			if j > 0 && j < NV {
				h_m := eval_h(a, 2.0 * f32(j - 1) / f32(NV) - 1.0, wear_amp, sh) * sh
				h_p := eval_h(a, 2.0 * f32(j + 1) / f32(NV) - 1.0, wear_amp, sh) * sh
				dh_dv = (h_p - h_m) / (2.0 * dv_step)
			}
			n := vec3_norm(rot_y({-sign * dh_dv, 1.0, -dh_du}, yaw))
			sc := 0.965 + 0.045 * F * G + 0.009 * math.sin(31.0 * a + 13.0 * b)
			rgb := Vec3{clamp(col.x * sc, 0, 1), clamp(col.y * sc, 0, 1), clamp(col.z * sc, 0, 1)}
			if west_moss_col.w > 0.01 && a < -0.65 {
				mt := 0.18 * smoothstep(-0.65, -1.0, a)
				rgb = lerp_vec3(rgb, {west_moss_col.x, west_moss_col.y, west_moss_col.z}, mt)
			}
			append(&m.verts, Vertex3D{grid_pts[j][i], n, {rgb.x, rgb.y, rgb.z, col.w}, {f32(i) / f32(NU), f32(j) / f32(NV)}})
		}
	}
	st_u := u32(NU + 1)
	for j in 0 ..< NV {
		for i in 0 ..< NU {
			ia := grid_off + u32(j) * st_u + u32(i)
			ib := ia + 1
			ic := ia + st_u + 1
			id := ia + st_u
			if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), {0, 1, 0}) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}

	// 2. 64-sample shared perimeter bevel rings with chiseled front vertical band + closed bottom
	PERIM :: 64
	ring_specs := [7][3]f32{
		{0.933,  0.0275, 0.158},
		{0.941,  0.0245, 0.166},
		{0.945,  0.0155, 0.170},
		{0.945,  0.0000, 0.170},
		{0.945, -0.0155, 0.170},
		{0.941, -0.0245, 0.166},
		{0.933, -0.0275, 0.158},
	}
	ring_muls := [6]f32{1.035, 1.010, 0.910, 0.865, 0.805, 0.775}
	p_rings: [7][PERIM]Vec3
	p_u: [PERIM]f32
	p_v: [PERIM]f32
	for k in 0 ..< 24 {
		p_u[k] = -1.0 + 2.0 * f32(k) / 24.0
		p_v[k] =  1.0
	}
	for k in 0 ..< 8 {
		p_u[24 + k] =  1.0
		p_v[24 + k] =  1.0 - 2.0 * f32(k) / 8.0
	}
	for k in 0 ..< 24 {
		p_u[32 + k] =  1.0 - 2.0 * f32(k) / 24.0
		p_v[32 + k] = -1.0
	}
	for k in 0 ..< 8 {
		p_u[56 + k] = -1.0
		p_v[56 + k] = -1.0 + 2.0 * f32(k) / 8.0
	}
	for ri in 0 ..< 7 {
		hu, rh, hv := ring_specs[ri][0], ring_specs[ri][1], ring_specs[ri][2]
		for k in 0 ..< PERIM {
			uu := p_u[k] * hu
			vv := p_v[k] * hv
			if ri == 3 && p_v[k] > 0.99 {
				a := p_u[k]
				F := max(f32(0.0), 1.0 - a * a)
				vv -= 0.0018 * F * F * (0.5 + 0.5 * math.sin(73.0 * a + 0.7))
			}
			p_rings[ri][k] = P(c, yaw, sign, su, sh, sv, uu, rh, vv)
		}
	}
	for ri in 0 ..< 6 {
		bm := ring_muls[ri]
		bc := Vec4{clamp(col.x * bm, 0, 1), clamp(col.y * bm, 0, 1), clamp(col.z * bm, 0, 1), col.w}
		for k in 0 ..< PERIM {
			kn := (k + 1) % PERIM
			qa, qb, qc, qd := p_rings[ri][k], p_rings[ri][kn], p_rings[ri + 1][kn], p_rings[ri + 1][k]
			mid := (qa + qb + qc + qd) * 0.25
			out_n := vec3_norm(mid - c)
			sc := bc
			if west_moss_col.w > 0.01 && ri >= 3 && p_u[k] < -0.65 {
				mt := 0.18 * smoothstep(-0.65, -1.0, p_u[k])
				sc = {lerp_f32(bc.x, west_moss_col.x, mt), lerp_f32(bc.y, west_moss_col.y, mt), lerp_f32(bc.z, west_moss_col.z, mt), col.w}
			}
			add_arch_quad(m, qa, qb, qc, qd, out_n, sc)
		}
	}
	bot_col := Vec4{col.x * 0.75, col.y * 0.75, col.z * 0.75, col.w}
	bot_ctr_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{P(c, yaw, sign, su, sh, sv, 0, -0.0275, 0), {0, -1, 0}, bot_col, {0.5, 0.5}})
	bot_rim_off := u32(len(m.verts))
	for k in 0 ..< PERIM {
		append(&m.verts, Vertex3D{p_rings[6][k], {0, -1, 0}, bot_col, {0, 0}})
	}
	for k in 0 ..< PERIM {
		kn := (k + 1) % PERIM
		ia, ib := bot_rim_off + u32(k), bot_rim_off + u32(kn)
		if mesh_dot(vec3_cross(m.verts[ia].pos - m.verts[bot_ctr_idx].pos, m.verts[ib].pos - m.verts[bot_ctr_idx].pos), {0, -1, 0}) >= 0 {
			append(&m.indices, bot_ctr_idx, ia, ib)
		} else {
			append(&m.indices, bot_ctr_idx, ib, ia)
		}
	}

	// 3. Paired carved chuitou cheek reliefs + outer scroll coils on house entry steps
	if add_cheeks {
		for side_k in ([2]f32{-1.0, 1.0}) {
			u0 := side_k * 0.896
			CS :: 16
			sec: [CS + 1][4]Vec3
			for j in 0 ..= CS {
				t := f32(j) / f32(CS)
				vv := -0.145 + 0.290 * t
				crown := 0.043 + 0.038 * (1.0 - t) + 0.009 * math.sin(math.PI * t)
				foot: f32 = 0.021
				sec[j][0] = P(c, yaw, sign, su, sh, sv, u0 - 0.035, foot,  vv)
				sec[j][1] = P(c, yaw, sign, su, sh, sv, u0 - 0.029, crown, vv)
				sec[j][2] = P(c, yaw, sign, su, sh, sv, u0 + 0.029, crown, vv)
				sec[j][3] = P(c, yaw, sign, su, sh, sv, u0 + 0.035, foot,  vv)
			}
			for j in 0 ..< CS {
				t := (f32(j) + 0.5) / f32(CS)
				vv := -0.145 + 0.290 * t
				c_mid := P(c, yaw, sign, su, sh, sv, u0, 0.036, vv)
				for e in 0 ..< 4 {
					en := (e + 1) % 4
					qa, qb, qc, qd := sec[j][e], sec[j + 1][e], sec[j + 1][en], sec[j][en]
					add_arch_quad(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - c_mid), (e == 1) ? col : cheek_col)
				}
			}
			add_arch_quad(m, sec[0][0], sec[0][1], sec[0][2], sec[0][3], rot_y({-sign, 0, 0}, yaw), cheek_col)
			add_arch_quad(m, sec[CS][0], sec[CS][1], sec[CS][2], sec[CS][3], rot_y({sign, 0, 0}, yaw), cheek_col)

			// Outer carved cheek spiral scroll (32x6 tube)
			s_pts: [33]Vec3
			s_rad: [33]f32
			for j in 0 ..= 32 {
				t := f32(j) / 32.0
				th := 3.5 * math.PI * t
				r := 0.014 - 0.010 * t
				s_pts[j] = P(c, yaw, sign, su, sh, sv, side_k * 0.929, 0.047 + r * math.sin(th), -0.080 + r * math.cos(th))
				s_rad[j] = 0.0024
			}
			add_tube_path(m, s_pts[:], s_rad[:], 6, cheek_col, true)
		}
	}

	// 4. Subtle embedded moss cushions at lowest step corners or Paifang cap corners
	moss_c := Vec4{0.285, 0.335, 0.205, MAT_COBBLE}
	if add_step_moss {
		for side_k in ([2]f32{-1.0, 1.0}) {
			for j in 0 ..< 3 {
				mp := P(c, yaw, sign, su, sh, sv, side_k * (0.855 + 0.021 * f32(j)), -0.037, 0.156)
				add_ellipsoid(m, mp, {0.009, 0.011, 0.018}, yaw, 4, 8, moss_c)
			}
		}
	}
	if paifang_moss {
		for sx in ([2]f32{-0.54, 0.54}) {
			for sz in ([2]f32{-0.675, 0.675}) {
				add_ellipsoid(m, c + rot_y({sx, -0.096, sz}, yaw), {0.024, 0.014, 0.022}, yaw, 4, 8, moss_c)
			}
		}
	}
}

@(private="file")
add_worn_tread :: proc(m: ^Mesh_Data, c: Vec3, yaw, sign: f32, col, cheek_col: Vec4, add_moss: bool) {
	add_worn_tread_ex(m, c, yaw, sign, col, cheek_col, 1.0, 1.0, 1.0, 0.0085, true, add_moss)
}

// Upgraded Mid-Qing interlocking multi-tier eave corbel bracket set (dougong):
// stepped zuodou/sandou bearing blocks, smoothly bowed curved wooden gong arms,
// descending tapered cantilever ang lever with cinnabar-and-gilt beveled beak (lean shared-index mesh!).
@(private="file")
add_arch_dougong :: proc(m: ^Mesh_Data, pos: Vec3, yaw, scale: f32, wood_col, accent_col: Vec4) {
	if scale <= 1e-4 {
		return
	}
	red  := Vec4{0.52, 0.085, 0.045, MAT_GLAZED}
	gilt := Vec4{0.88, 0.58, 0.18, MAT_GLAZED}
	dark := Vec4{wood_col.x * 0.72, wood_col.y * 0.72, wood_col.z * 0.72, wood_col.w}
	P :: proc(o, q: Vec3, yaw, s: f32) -> Vec3 { return o + rot_y(q * s, yaw) }
	bev := 0.008 * scale

	// Stepped lower neck + flared zuodou bearing block
	add_beveled_box(m, P(pos, {0, -0.016, 0}, yaw, scale), {0.22 * scale, 0.036 * scale, 0.22 * scale}, yaw, bev * 0.7, dark)
	add_beveled_box(m, P(pos, {0,  0.045, 0}, yaw, scale), {0.30 * scale, 0.088 * scale, 0.31 * scale}, yaw, bev, wood_col)

	// Helper emitting a smoothly curved 6-station swept gong bow (shared indexed vertices!)
	emit_curved_gong :: proc(m: ^Mesh_Data, pos: Vec3, yaw, scale, y0, z0, half_x, hh, hd: f32, col: Vec4) {
		S :: 6
		CS :: 6
		pts: [S + 1][CS]Vec3
		ctrs: [S + 1]Vec3
		prof := [CS][2]f32{{-1.0, -0.7}, {1.0, -0.7}, {1.0, 0.7}, {0.6, 1.0}, {-0.6, 1.0}, {-1.0, 0.7}}
		for i in 0 ..= S {
			t := f32(i) / f32(S)
			r := 2.0 * t - 1.0
			w := max(abs(r) - 0.55, f32(0.0)) / 0.45
			lift := 0.026 * w * w
			cx := r * half_x
			cy := y0 + lift
			ctrs[i] = pos + rot_y({cx, cy, z0} * scale, yaw)
			for j in 0 ..< CS {
				ly := prof[j][1] * hh * (1.0 - 0.18 * w * w)
				lz := prof[j][0] * hd
				pts[i][j] = pos + rot_y({cx, cy + ly, z0 + lz} * scale, yaw)
			}
		}
		off := u32(len(m.verts))
		for i in 0 ..= S {
			for j in 0 ..< CS {
				n := vec3_norm(pts[i][j] - ctrs[i])
				append(&m.verts, Vertex3D{pts[i][j], n, col, {0, 0}})
			}
		}
		for i in 0 ..< S {
			r0 := off + u32(i * CS)
			r1 := off + u32((i + 1) * CS)
			for j in 0 ..< CS {
				jn := (j + 1) % CS
				// Verify outward winding: (i->i+1) is +X, (j->jn) goes (+Z -> +Y -> -Z -> -Y): at j=0 (-Y), jn is +Z -> (+X) x (+Z) = -Y (OUTWARD!)
				append(&m.indices, r0 + u32(j), r1 + u32(j), r1 + u32(jn), r0 + u32(j), r1 + u32(jn), r0 + u32(jn))
			}
		}
		// Crisp end caps
		for end in 0 ..= 1 {
			idx := end * S
			tan := rot_y({end == 0 ? f32(-1.0) : f32(1.0), 0, 0}, yaw)
			for j in 0 ..< CS {
				jn := (j + 1) % CS
				add_arch_tri(m, ctrs[idx], pts[idx][j], pts[idx][jn], tan, col)
			}
		}
	}

	// Tier 1 smoothly bowed gong arm + twin sandou bearing blocks
	emit_curved_gong(m, pos, yaw, scale, 0.122, 0.025, 0.245, 0.036, 0.065, wood_col)
	for sx in ([2]f32{-0.185, 0.185}) {
		add_beveled_box(m, P(pos, {sx, 0.176, 0.038}, yaw, scale), {0.104 * scale, 0.048 * scale, 0.098 * scale}, yaw, bev * 0.8, accent_col)
	}

	// Descending tapered cantilever ang lever + gilded & cinnabar carved beak tip!
	ang_pts := [4]Vec3{
		P(pos, {0, 0.184, -0.040}, yaw, scale),
		P(pos, {0, 0.178,  0.115}, yaw, scale),
		P(pos, {0, 0.160,  0.255}, yaw, scale),
		P(pos, {0, 0.130,  0.365}, yaw, scale),
	}
	ang_r := [4]f32{0.052 * scale, 0.048 * scale, 0.042 * scale, 0.032 * scale}
	add_tube_path(m, ang_pts[:], ang_r[:], 6, dark, true)
	add_cylinder_between(m, P(pos, {0, 0.133, 0.352}, yaw, scale), P(pos, {0, 0.124, 0.382}, yaw, scale), 0.034 * scale, 0.024 * scale, 6, gilt, true)
	add_cylinder_between(m, P(pos, {0, 0.124, 0.380}, yaw, scale), P(pos, {0, 0.118, 0.398}, yaw, scale), 0.024 * scale, 0.012 * scale, 6, red, true)

	// Tier 2 wide bowed guazi gong arm + outer sandou & purlin bearing blocks!
	emit_curved_gong(m, pos, yaw, scale, 0.236, 0.108, 0.335, 0.037, 0.064, wood_col)
	for sx in ([2]f32{-0.270, 0.270}) {
		add_beveled_box(m, P(pos, {sx, 0.292, 0.108}, yaw, scale), {0.110 * scale, 0.046 * scale, 0.096 * scale}, yaw, bev * 0.8, accent_col)
	}
	add_beveled_box(m, P(pos, {0, 0.292, 0.205}, yaw, scale), {0.112 * scale, 0.048 * scale, 0.290 * scale}, yaw, bev * 0.8, wood_col)

	// Pass-4 Zenith: paired 32x6 carved wooden cheek bosses seated flush on the solid zuodou side faces!
	boss_r := min(0.032 * scale, 0.35 * min(0.28 * scale, 0.088 * scale))
	if boss_r > 0.004 {
		b_col := Vec4{accent_col.x * 0.96, accent_col.y * 0.96, accent_col.z * 0.96, accent_col.w}
		for fs in ([2]f32{-1.0, 1.0}) {
			C_b := P(pos, {fs * 0.150, 0.045, 0.0}, yaw, scale)
			F_b := rot_y({fs, 0, 0}, yaw)
			U_b := rot_y({0, 0, -fs}, yaw)
			V_b := Vec3{0, 1, 0}
			BS :: 32
			BR :: 6
			b_off := u32(len(m.verts))
			for j in 0 ..< BR {
				t := f32(j) / 5.0
				rr := boss_r * (1.0 - 0.78 * t)
				dd := scale * (-0.003 + 0.012 * t)
				for i in 0 ..< BS {
					a := math.TAU * f32(i) / f32(BS)
					ra := U_b * math.cos(a) + V_b * math.sin(a)
					n := vec3_norm(ra * (0.012 * scale) + F_b * (0.78 * boss_r))
					append(&m.verts, Vertex3D{C_b + ra * rr + F_b * dd, n, b_col, {0, 0}})
				}
			}
			for j in 0 ..< BR - 1 {
				r0 := b_off + u32(j * BS)
				r1 := b_off + u32((j + 1) * BS)
				for i in 0 ..< BS {
					in_i := (i + 1) % BS
					ia, ib, ic, id := r0 + u32(i), r0 + u32(in_i), r1 + u32(in_i), r1 + u32(i)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			// Hard-normal flat crown cap (duplicate crown rim for crisp bevel edge)
			c_top := C_b + F_b * (0.009 * scale)
			cr_r := boss_r * 0.22
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{c_top, F_b, b_col, {0.5, 0.5}})
			rim_b := u32(len(m.verts))
			for i in 0 ..< BS {
				a := math.TAU * f32(i) / f32(BS)
				ra := U_b * math.cos(a) + V_b * math.sin(a)
				append(&m.verts, Vertex3D{c_top + ra * cr_r, F_b, b_col, {0, 0}})
			}
			for i in 0 ..< BS {
				in_i := (i + 1) % BS
				a0 := rim_b + u32(i)
				a1 := rim_b + u32(in_i)
				if mesh_dot(vec3_cross(m.verts[a0].pos - c_top, m.verts[a1].pos - c_top), F_b) >= 0 {
					append(&m.indices, c_idx, a0, a1)
				} else {
					append(&m.indices, c_idx, a1, a0)
				}
			}
		}
	}
}

// Upgraded curved catenary Mid-Qing tiled roof panel with 7-point smooth barrel-tile ribs (tongwa),
// sculpted lotus-boss wadang medallions & alternating stepped dishui drip-tile lip flanges!
@(private="file")
add_arch_tiled_roof_panel :: proc(
	m: ^Mesh_Data,
	p00, p10, p11, p01: Vec3,
	sag: f32,
	tile_cols: int,
	tile_col, ridge_col, eave_cap_col: Vec4,
) {
	e0, e1, r0, r1 := p00, p10, p01, p11
	if (p00.y + p10.y) > (p01.y + p11.y) {
		e0, e1, r0, r1 = p01, p11, p00, p10
	}
	eval_roof :: proc(e0, e1, r0, r1: Vec3, sag, u, v: f32) -> Vec3 {
		p := (e0 * (1.0 - u) + e1 * u) * (1.0 - v) + (r0 * (1.0 - u) + r1 * u) * v
		p.y -= sag * 4.0 * v * (1.0 - v)
		return p
	}
	cols := clamp(tile_cols, 2, 24)
	nu := clamp(cols * 3, 6, 72)
	nv :: 10
	stride := nu + 1

	du_mid := eval_roof(e0, e1, r0, r1, sag, 0.55, 0.5) - eval_roof(e0, e1, r0, r1, sag, 0.45, 0.5)
	dv_mid := eval_roof(e0, e1, r0, r1, sag, 0.5, 0.55) - eval_roof(e0, e1, r0, r1, sag, 0.5, 0.45)
	ref_n := vec3_cross(du_mid, dv_mid)
	if mesh_dot(ref_n, ref_n) < 1e-12 {
		return
	}
	flip := ref_n.y < 0

	pts  := make([]Vec3, (nu + 1) * (nv + 1), context.temp_allocator)
	nrms := make([]Vec3, (nu + 1) * (nv + 1), context.temp_allocator)
	for j in 0 ..= nv {
		v := f32(j) / f32(nv)
		for i in 0 ..= nu {
			pts[j * stride + i] = eval_roof(e0, e1, r0, r1, sag, f32(i) / f32(nu), v)
		}
	}

	top_start := u32(len(m.verts))
	for j in 0 ..= nv {
		j0 := max(j - 1, 0)
		j1 := min(j + 1, nv)
		for i in 0 ..= nu {
			i0 := max(i - 1, 0)
			i1 := min(i + 1, nu)
			du := pts[j * stride + i1] - pts[j * stride + i0]
			dv := pts[j1 * stride + i] - pts[j0 * stride + i]
			n := vec3_norm(flip ? vec3_cross(dv, du) : vec3_cross(du, dv))
			nrms[j * stride + i] = n
			k := 0.94 + 0.025 * f32((i * 5 + j * 3) % 4)
			vcol := Vec4{clamp(tile_col.x * k, 0, 1), clamp(tile_col.y * k, 0, 1), clamp(tile_col.z * k, 0, 1), tile_col.w}
			append(&m.verts, Vertex3D{pts[j * stride + i], n, vcol, {f32(i) / f32(nu), f32(j) / f32(nv)}})
		}
	}
	soffit_col := Vec4{tile_col.x * 0.42, tile_col.y * 0.42, tile_col.z * 0.42, MAT_WOOD}
	bot_start := u32(len(m.verts))
	for j in 0 ..= nv {
		for i in 0 ..= nu {
			idx := j * stride + i
			n := nrms[idx]
			append(&m.verts, Vertex3D{pts[idx] - n * 0.065, -n, soffit_col, {0, 0}})
		}
	}
	for j in 0 ..< nv {
		for i in 0 ..< nu {
			a := u32(j * stride + i)
			b := a + 1
			c := u32((j + 1) * stride + i + 1)
			d := u32((j + 1) * stride + i)
			if !flip {
				append(&m.indices, top_start + a, top_start + b, top_start + c, top_start + a, top_start + c, top_start + d)
				append(&m.indices, bot_start + a, bot_start + d, bot_start + c, bot_start + a, bot_start + c, bot_start + b)
			} else {
				append(&m.indices, top_start + a, top_start + d, top_start + c, top_start + a, top_start + c, top_start + b)
				append(&m.indices, bot_start + a, bot_start + b, bot_start + c, bot_start + a, bot_start + c, bot_start + d)
			}
		}
	}
	for i in 0 ..< nu {
		e_t0, e_t1 := pts[i], pts[i + 1]
		e_b0, e_b1 := e_t0 - nrms[i] * 0.065, e_t1 - nrms[i + 1] * 0.065
		if !flip {
			add_quad(m, e_t0, e_b0, e_b1, e_t1, soffit_col)
		} else {
			add_quad(m, e_t0, e_t1, e_b1, e_b0, soffit_col)
		}
		ri0 := nv * stride + i
		r_t0, r_t1 := pts[ri0], pts[ri0 + 1]
		r_b0, r_b1 := r_t0 - nrms[ri0] * 0.065, r_t1 - nrms[ri0 + 1] * 0.065
		if !flip {
			add_quad(m, r_t0, r_t1, r_b1, r_b0, soffit_col)
		} else {
			add_quad(m, r_t0, r_b0, r_b1, r_t1, soffit_col)
		}
	}
	for j in 0 ..< nv {
		li0, li1 := j * stride, (j + 1) * stride
		l_t0, l_t1 := pts[li0], pts[li1]
		l_b0, l_b1 := l_t0 - nrms[li0] * 0.065, l_t1 - nrms[li1] * 0.065
		if !flip {
			add_quad(m, l_t0, l_t1, l_b1, l_b0, soffit_col)
		} else {
			add_quad(m, l_t0, l_b0, l_b1, l_t1, soffit_col)
		}
		gi0, gi1 := j * stride + nu, (j + 1) * stride + nu
		g_t0, g_t1 := pts[gi0], pts[gi1]
		g_b0, g_b1 := g_t0 - nrms[gi0] * 0.065, g_t1 - nrms[gi1] * 0.065
		if !flip {
			add_quad(m, g_t0, g_b0, g_b1, g_t1, soffit_col)
		} else {
			add_quad(m, g_t0, g_t1, g_b1, g_b0, soffit_col)
		}
	}

	eave_vec := e1 - e0
	eave_len := math.sqrt(mesh_dot(eave_vec, eave_vec))
	rib_r := clamp(eave_len / f32(cols) * 0.24, f32(0.022), f32(0.066))
	arch_pts :: 9
	boss_col := Vec4{min(eave_cap_col.x * 1.14, 1.0), min(eave_cap_col.y * 1.14, 1.0), min(eave_cap_col.z * 1.10, 1.0), MAT_GLAZED}
	prev_c: Vec3

	for k in 0 ..< cols {
		uk := (f32(k) + 0.5) / f32(cols)
		tone := 0.94 + 0.11 * hash_u32(u32(k * 97 + 13))
		rcol := Vec4{clamp(ridge_col.x * tone, 0, 1), clamp(ridge_col.y * tone, 0, 1), clamp(ridge_col.z * tone, 0, 1), ridge_col.w}
		rib_start := u32(len(m.verts))
		eave_c, eave_dn, eave_n: Vec3
		for j in 0 ..= nv {
			v := f32(j) / f32(nv)
			c := eval_roof(e0, e1, r0, r1, sag, uk, v)
			v0 := max(v - 0.03, f32(0.0))
			v1 := min(v + 0.03, f32(1.0))
			u0 := max(uk - 0.02, f32(0.0))
			u1 := min(uk + 0.02, f32(1.0))
			t_up := vec3_norm(eval_roof(e0, e1, r0, r1, sag, uk, v1) - eval_roof(e0, e1, r0, r1, sag, uk, v0))
			du_loc := eval_roof(e0, e1, r0, r1, sag, u1, v) - eval_roof(e0, e1, r0, r1, sag, u0, v)
			n_up := vec3_norm(flip ? vec3_cross(t_up, du_loc) : vec3_cross(du_loc, t_up))
			b_ax := vec3_norm(vec3_cross(t_up, n_up))
			if j == 0 {
				eave_c = c
				eave_dn = -t_up
				eave_n = n_up
			}
			for q in 0 ..< arch_pts {
				ang := math.PI * f32(q) / f32(arch_pts - 1)
				ca, sa := math.cos(ang), math.sin(ang)
				pos := c + b_ax * (rib_r * ca) + n_up * (rib_r * 0.90 * sa - 0.006)
				nrm := vec3_norm(b_ax * (0.90 * ca) + n_up * sa)
				append(&m.verts, Vertex3D{pos, nrm, rcol, {f32(q) / f32(arch_pts - 1), v}})
			}
		}
		for j in 0 ..< nv {
			row0 := rib_start + u32(j * arch_pts)
			row1 := rib_start + u32((j + 1) * arch_pts)
			for q in 0 ..< arch_pts - 1 {
				p0 := row0 + u32(q)
				p1 := row1 + u32(q)
				p2 := row1 + u32(q + 1)
				p3 := row0 + u32(q + 1)
				append(&m.indices, p0, p1, p2, p0, p2, p3)
			}
		}
		add_arch_eave_medallion(m, eave_c, eave_dn, eave_n, rib_r, eave_cap_col, boss_col, &prev_c, k)
	}
	up_avg := vec3_norm(nrms[nv * stride + nu / 2])
	add_cylinder_between(m, r0 + up_avg * (rib_r * 0.55), r1 + up_avg * (rib_r * 0.55), rib_r * 1.15, rib_r * 1.15, 10, ridge_col, true)
}

// Upgraded Mid-Qing recessed geometric window lattice with 8-facet molded ogee mullions,
// 4 carved corner floral spandrel rosettes, beveled casings & backlit warm oiled-paper pane!
@(private="file")
add_arch_window_lattice :: proc(m: ^Mesh_Data, center: Vec3, w, h, yaw: f32, frame_col, glow_col: Vec4, pattern := 0) {
	if w < 0.08 || h < 0.08 {
		return
	}
	wp :: proc(c, local: Vec3, yaw: f32) -> Vec3 {
		return c + rot_y(local, yaw)
	}
	recess_col  := Vec4{frame_col.x * 0.56, frame_col.y * 0.56, frame_col.z * 0.56, frame_col.w}
	mullion_col := Vec4{frame_col.x * 0.88, frame_col.y * 0.88, frame_col.z * 0.88, frame_col.w}
	spandrel_hi := Vec4{min(frame_col.x * 1.16, 1.0), min(frame_col.y * 1.16, 1.0), min(frame_col.z * 1.12, 1.0), frame_col.w}
	fw := clamp(min(w, h) * 0.075, f32(0.036), f32(0.076))
	iw := max(w - fw * 1.2, f32(0.04))
	ih := max(h - fw * 1.2, f32(0.04))

	// Deep recessed backing + warm candlelit gradient oiled-paper pane
	add_box(m, wp(center, {0, 0, 0.012}, yaw), {w, h, 0.020}, yaw, recess_col)
	{
		nx :: 4
		ny :: 3
		p_start := u32(len(m.verts))
		wn := rot_y({0, 0, 1}, yaw)
		for j in 0 ..= ny {
			v := f32(j) / f32(ny)
			for i in 0 ..= nx {
				u := f32(i) / f32(nx)
				lx := (u - 0.5) * iw
				ly := (v - 0.5) * ih
				dx := (u - 0.48) * 2.0
				dy := (v - 0.42) * 2.0
				warmth := 1.0 / (1.0 + 0.55 * dx * dx + 0.78 * dy * dy)
				edge := min(min(u, 1.0 - u), min(v, 1.0 - v))
				vignette := 0.66 + 0.34 * clamp(edge * 6.0, f32(0.0), f32(1.0))
				sc := (0.68 + 0.36 * warmth) * vignette
				vc := Vec4{clamp(glow_col.x * sc, 0, 1), clamp(glow_col.y * sc, 0, 1), clamp(glow_col.z * sc, 0, 1), glow_col.w}
				append(&m.verts, Vertex3D{wp(center, {lx, ly, 0.038}, yaw), wn, vc, {u, v}})
			}
		}
		for j in 0 ..< ny {
			for i in 0 ..< nx {
				a := p_start + u32(j * (nx + 1) + i)
				d := a + u32(nx + 1)
				append(&m.indices, a, a + 1, d + 1, a, d + 1, d)
			}
		}
	}

	// Projecting outer casing & beveled rain sill
	bev := fw * 0.18
	add_box(m, wp(center, {0,  h * 0.5 + fw * 0.12, 0.072}, yaw), {w + fw * 1.9, fw, 0.088}, yaw, frame_col)
	add_beveled_box(m, wp(center, {0, -h * 0.5 - fw * 0.14, 0.088}, yaw), {w + fw * 2.4, fw * 1.22, 0.124}, yaw, bev, frame_col)
	add_box(m, wp(center, {-w * 0.5, 0, 0.072}, yaw), {fw, h, 0.082}, yaw, frame_col)
	add_box(m, wp(center, { w * 0.5, 0, 0.072}, yaw), {fw, h, 0.082}, yaw, frame_col)

	// 4 Carved corner floral spandrel rosettes seated flush on casing corners
	fwd := rot_y({0, 0, 1}, yaw)
	sp_r := fw * 0.38
	for sx in ([2]f32{-1.0, 1.0}) {
		for sy in ([2]f32{-1.0, 1.0}) {
			cz := (sy > 0) ? f32(0.116) : f32(0.150)
			cy := (sy > 0) ? (h * 0.5 + fw * 0.12) : (-h * 0.5 - fw * 0.14)
			sc := wp(center, {sx * w * 0.5, cy, cz}, yaw)
			c_top := sc + fwd * 0.011
			rim: [8]Vec3
			for i in 0 ..< 8 {
				a := math.TAU * f32(i) / 8.0
				rr := sp_r * (0.82 + 0.18 * math.cos(4.0 * a))
				rim[i] = wp(center, {sx * w * 0.5 + rr * math.cos(a), cy + rr * math.sin(a), cz}, yaw)
			}
			for i in 0 ..< 8 {
				j := (i + 1) % 8
				add_arch_tri(m, c_top, rim[i], rim[j], fwd, (i % 2 == 0) ? spandrel_hi : frame_col)
			}
		}
	}

	// Molded 6-facet chamfered ogee mullion bars
	mz: f32 = 0.064
	mt: f32 = clamp(min(w, h) * 0.025, f32(0.015), f32(0.027))
	md: f32 = 0.028

	emit_ogee_bar :: proc(m: ^Mesh_Data, center: Vec3, p0, p1: Vec2, mz, mt, md, yaw: f32, col: Vec4) {
		dx := p1.x - p0.x
		dy := p1.y - p0.y
		l := math.sqrt(dx * dx + dy * dy)
		if l < 1e-4 { return }
		t := Vec3{dx / l, dy / l, 0}
		n := Vec3{-t.y, t.x, 0}
		// 6-point molded ogee profile (back flat -> side -> chamfered front bead)
		q := [6]Vec2{{-0.50, -0.50}, {0.50, -0.50}, {0.50, 0.14}, {0.28, 0.50}, {-0.28, 0.50}, {-0.50, 0.14}}
		a, b: [6]Vec3
		ext := mt * 0.20
		q0 := Vec3{p0.x, p0.y, 0} - t * ext
		q1 := Vec3{p1.x, p1.y, 0} + t * ext
		mid_c := center + rot_y({(p0.x + p1.x) * 0.5, (p0.y + p1.y) * 0.5, mz}, yaw)
		for v, i in q {
			off := n * (v.x * mt) + Vec3{0, 0, mz + md * v.y}
			a[i] = center + rot_y(q0 + off, yaw)
			b[i] = center + rot_y(q1 + off, yaw)
		}
		for i in 0 ..< 6 {
			j := (i + 1) % 6
			out_n := vec3_norm((a[i] + a[j] + b[j] + b[i]) * 0.25 - mid_c)
			add_arch_quad(m, a[i], a[j], b[j], b[i], out_n, col)
		}
	}

	hx := max(w * 0.5 - fw * 0.5, f32(0.02))
	hy := max(h * 0.5 - fw * 0.38, f32(0.02))
	if pattern == 1 {
		nodes := [10]Vec2{
			{-hx,  0.18 * hy}, {-0.34 * hx,  0.34 * hy}, { 0.28 * hx,  0.42 * hy}, { hx,  0.22 * hy},
			{-hx, -0.32 * hy}, {-0.26 * hx, -0.18 * hy}, { 0.36 * hx, -0.26 * hy}, { hx, -0.38 * hy},
			{-0.08 * hx,  hy}, { 0.10 * hx, -hy},
		}
		edges := [15][2]int{
			{0, 1}, {1, 2}, {2, 3}, {4, 5}, {5, 6}, {6, 7},
			{1, 8}, {2, 8}, {5, 9}, {6, 9}, {1, 5}, {2, 6}, {1, 6}, {0, 5}, {3, 6},
		}
		for e in edges {
			emit_ogee_bar(m, center, nodes[e[0]], nodes[e[1]], mz, mt * 0.92, md, yaw, mullion_col)
		}
	} else if pattern == 2 {
		for sx in ([2]f32{-1.0, 1.0}) {
			emit_ogee_bar(m, center, {sx * hx * 0.72, -hy}, {sx * hx * 0.72, hy}, mz, mt, md, yaw, mullion_col)
		}
		for sy in ([2]f32{-1.0, 1.0}) {
			emit_ogee_bar(m, center, {-hx, sy * hy * 0.68}, {hx, sy * hy * 0.68}, mz, mt, md, yaw, mullion_col)
		}
		rx := hx * 0.58
		ry := hy * 0.58
		oct_pts: [8]Vec2
		for i in 0 ..< 8 {
			a := math.TAU * f32(i) / 8.0 + math.PI / 8.0
			oct_pts[i] = {math.cos(a) * rx, math.sin(a) * ry}
		}
		for i in 0 ..< 8 {
			emit_ogee_bar(m, center, oct_pts[i], oct_pts[(i + 1) % 8], mz, mt, md, yaw, mullion_col)
		}
		emit_ogee_bar(m, center, {-hx, 0}, {-rx * 0.92, 0}, mz, mt, md, yaw, mullion_col)
		emit_ogee_bar(m, center, { rx * 0.92, 0}, { hx, 0}, mz, mt, md, yaw, mullion_col)
		emit_ogee_bar(m, center, {0, -hy}, {0, -ry * 0.92}, mz, mt, md, yaw, mullion_col)
		emit_ogee_bar(m, center, {0,  ry * 0.92}, {0,  hy}, mz, mt, md, yaw, mullion_col)
	} else {
		for vi in ([2]f32{-0.34, 0.34}) {
			emit_ogee_bar(m, center, {vi * hx, -hy}, {vi * hx, hy}, mz, mt, md, yaw, mullion_col)
		}
		for hi in ([2]f32{-0.34, 0.34}) {
			emit_ogee_bar(m, center, {-hx, hi * hy}, {hx, hi * hy}, mz, mt, md, yaw, mullion_col)
		}
		for sx in ([2]f32{-1.0, 1.0}) {
			for sy in ([2]f32{-1.0, 1.0}) {
				emit_ogee_bar(m, center, {sx * 0.68 * hx, sy * 0.34 * hy}, {sx * 0.68 * hx, sy * 0.68 * hy}, mz, mt * 0.88, md, yaw, mullion_col)
				emit_ogee_bar(m, center, {sx * 0.34 * hx, sy * 0.68 * hy}, {sx * 0.68 * hx, sy * 0.68 * hy}, mz, mt * 0.88, md, yaw, mullion_col)
			}
		}
		emit_ogee_bar(m, center, {0, 0.30 * hy}, {0.30 * hx, 0}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_ogee_bar(m, center, {0.30 * hx, 0}, {0, -0.30 * hy}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_ogee_bar(m, center, {0, -0.30 * hy}, {-0.30 * hx, 0}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_ogee_bar(m, center, {-0.30 * hx, 0}, {0, 0.30 * hy}, mz, mt * 0.85, md, yaw, mullion_col)
	}
}

// Upgraded 32-sector 16-rib crimson-amber silk hanging lantern with scalloped brass crown/base caps,
// glowing equatorial flame gradient & curved silk tassel!
@(private="file")
add_arch_hanging_lantern :: proc(
	m: ^Mesh_Data,
	hook_top: Vec3,
	cord_len, r, yaw: f32,
	dark_wood, brass, lantern_em, cinnabar: Vec4,
	tabletop := false,
) {
	_ = lantern_em
	cedar := Vec4{min(dark_wood.x * 0.68, 0.16), min(dark_wood.y * 0.62, 0.09), min(dark_wood.z * 0.58, 0.06), MAT_WOOD}
	silk_tassel := Vec4{0.64, 0.10, 0.06, MAT_MATTE}

	if cord_len > 0.01 {
		add_cylinder(m, hook_top + Vec3{0, -cord_len - 0.008, 0}, r * 0.075, r * 0.075, cord_len + 0.018, 8, brass)
	}
	cap_top_y := hook_top.y - cord_len
	h := r * 1.12
	body_cy := cap_top_y - h - r * 0.10

	// Crown eye, scalloped stepped brass crown cap & dark cedar collar
	add_sphere(m, {hook_top.x, cap_top_y + r * 0.04, hook_top.z}, r * 0.12, 4, 8, brass)
	crown_prof := [5][2]f32{{r * 0.56, -r * 0.21}, {r * 0.59, -r * 0.16}, {r * 0.52, -r * 0.11}, {r * 0.44, -r * 0.07}, {r * 0.14, 0.0}}
	add_lathe(m, {hook_top.x, cap_top_y, hook_top.z}, crown_prof[:], 12, brass, true, true)
	add_cylinder(m, {hook_top.x, cap_top_y - r * 0.20, hook_top.z}, r * 0.56, r * 0.50, r * 0.12, 12, cedar)

	// 24-sector 12-rib pillowed silk body with incandescent amber belly -> rich vermilion poles
	N_ANG  :: 24
	N_RING :: 8
	base_v := u32(len(m.verts))
	pole_col  := Vec3{0.82, 0.18, 0.08}
	belly_col := Vec3{1.00, 0.72, 0.24}

	for j in 0 ..= N_RING {
		t := f32(j) / f32(N_RING)
		yn := -1.0 + 2.0 * t
		q := math.sqrt(max(1.0 - 0.78 * yn * yn, 0.06))
		belly := math.exp(-3.4 * yn * yn)
		grad_rgb := lerp_vec3(pole_col, belly_col, belly)
		for i in 0 ..< N_ANG {
			a := yaw + f32(i) * (math.TAU / f32(N_ANG))
			ca, sa := math.cos(a), math.sin(a)
			is_rib := (i % 2 == 0)
			flute: f32 = is_rib ? 0.925 : 1.032
			rib_shade: f32 = is_rib ? 0.58 : 1.00
			rho := r * q * flute
			p := Vec3{hook_top.x + rho * ca, body_cy + h * yn, hook_top.z + rho * sa}
			n := vec3_norm({ca, 0.78 * yn * r / max(q * h, 0.02), sa})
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
			a := r0 + u32(i)
			b := r0 + inext
			c := r1 + inext
			d := r1 + u32(i)
			append(&m.indices, a, d, c, a, c, b)
		}
	}

	bot_y := body_cy - h
	add_cylinder(m, {hook_top.x, bot_y - r * 0.03, hook_top.z}, r * 0.59, r * 0.59, r * 0.04, 12, brass)
	add_cylinder(m, {hook_top.x, bot_y - r * 0.14, hook_top.z}, r * 0.48, r * 0.56, r * 0.12, 12, cedar)
	if !tabletop {
		add_cylinder(m, {hook_top.x, bot_y - r * 0.28, hook_top.z}, r * 0.12, r * 0.22, r * 0.15, 10, brass)
		add_sphere(m, {hook_top.x, bot_y - r * 0.33, hook_top.z}, r * 0.11, 4, 6, cinnabar)
		tassel_prof := [5][2]f32{{r * 0.05, -r * 1.12}, {r * 0.15, -r * 0.94}, {r * 0.13, -r * 0.64}, {r * 0.08, -r * 0.38}, {r * 0.05, -r * 0.33}}
		add_lathe(m, {hook_top.x, bot_y, hook_top.z}, tassel_prof[:], 10, silk_tassel, true, false)
	}
}

// Pass-4 Zenith spoked wooden pushcart wheel: 12 chamfered 30-deg wooden felloe sectors,
// 96-sector forged iron tire, 12 tapered octagonal chamfered spokes with mortise cheeks & 48 iron rim bolts!
@(private="file")
add_arch_spoked_wheel :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	radius, rim_w: f32,
	wood, dark_w, iron: Vec4,
) {
	R := radius
	H := rim_w * 0.5
	W :: proc(c: Vec3, x, r, a: f32) -> Vec3 {
		return c + Vec3{x, math.sin(a) * r, math.cos(a) * r}
	}

	// Retain both existing hub cylinders
	add_cylinder_between(m, center - Vec3{H * 1.30, 0, 0}, center + Vec3{H * 1.30, 0, 0}, R * 0.18, R * 0.18, 12, dark_w)
	add_cylinder_between(m, center - Vec3{H * 1.50, 0, 0}, center + Vec3{H * 1.50, 0, 0}, R * 0.088, R * 0.088, 10, iron)

	// 1. 12 separate 30-degree chamfered wooden felloe sectors (8 angular cells each, split profile corners)
	f_prof := [8][2]f32{
		{-0.82, 0.818}, { 0.82, 0.818}, { 1.00, 0.836}, { 1.00, 0.948},
		{ 0.82, 0.966}, {-0.82, 0.966}, {-1.00, 0.948}, {-1.00, 0.836},
	}
	wood_alt := Vec4{wood.x * 0.94, wood.y * 0.94, wood.z * 0.94, wood.w}
	for k in 0 ..< 12 {
		fc := (k % 2 == 0) ? wood : wood_alt
		FS :: 8
		pts: [FS + 1][8]Vec3
		ctrs: [FS + 1]Vec3
		for j in 0 ..= FS {
			t := 0.004 + 0.992 * f32(j) / f32(FS)
			a := (f32(k) - 0.5 + t) * math.TAU / 12.0
			ctrs[j] = W(center, 0, 0.892 * R, a)
			for p_i in 0 ..< 8 {
				pts[j][p_i] = W(center, f_prof[p_i][0] * H, f_prof[p_i][1] * R, a)
			}
		}
		for p_i in 0 ..< 8 {
			pn := (p_i + 1) % 8
			for j in 0 ..< FS {
				qa, qb, qc, qd := pts[j][p_i], pts[j + 1][p_i], pts[j + 1][pn], pts[j][pn]
				cm := (ctrs[j] + ctrs[j + 1]) * 0.5
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), fc)
			}
		}
		// End grain caps (dark_w)
		a_s := (f32(k) - 0.5 + 0.004) * math.TAU / 12.0
		a_e := (f32(k) - 0.5 + 0.996) * math.TAU / 12.0
		t_s := Vec3{0, -math.cos(a_s),  math.sin(a_s)}
		t_e := Vec3{0,  math.cos(a_e), -math.sin(a_e)}
		for p_i in 0 ..< 8 {
			pn := (p_i + 1) % 8
			z2_emit_tri_flat(m, ctrs[0], pts[0][pn], pts[0][p_i], t_s, dark_w)
			z2_emit_tri_flat(m, ctrs[FS], pts[FS][p_i], pts[FS][pn], t_e, dark_w)
		}
	}

	// 2. 96-sector forged iron outer tire with chamfered profile
	t_prof := [8][2]f32{
		{-1.04, 0.957}, { 1.04, 0.957}, { 1.10, 0.966}, { 1.10, 0.989},
		{ 0.96, 1.000}, {-0.96, 1.000}, {-1.10, 0.989}, {-1.10, 0.966},
	}
	TN :: 96
	for p_i in 0 ..< 8 {
		pn := (p_i + 1) % 8
		x0, r0 := t_prof[p_i][0] * H, t_prof[p_i][1] * R
		x1, r1 := t_prof[pn][0] * H, t_prof[pn][1] * R
		dx := x1 - x0
		dr := r1 - r0
		t_off := u32(len(m.verts))
		for i in 0 ..< TN {
			a := math.TAU * f32(i) / f32(TN)
			sa, ca := math.sin(a), math.cos(a)
			n := vec3_norm({dr, -dx * sa, -dx * ca})
			p_a := W(center, x0, r0, a)
			p_b := W(center, x1, r1, a)
			mid := (p_a + p_b) * 0.5 - W(center, 0, 0.978 * R, a)
			if mesh_dot(n, mid) < 0 { n = -n }
			append(&m.verts, Vertex3D{p_a, n, iron, {0, 0}}, Vertex3D{p_b, n, iron, {0, 1}})
		}
		for i in 0 ..< TN {
			in_i := (i + 1) % TN
			ia := t_off + u32(i * 2)
			ib := ia + 1
			ic := t_off + u32(in_i * 2 + 1)
			id := t_off + u32(in_i * 2)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}

	// 3. 12 tapered octagonal chamfered spokes + mortise tenon cheeks
	sp_st := [5][3]f32{
		{0.145, 0.043, 0.039}, {0.235, 0.038, 0.034}, {0.775, 0.029, 0.026},
		{0.825, 0.036, 0.033}, {0.875, 0.023, 0.020},
	}
	oct := [8][2]f32{
		{-0.7, -1.0}, { 0.7, -1.0}, { 1.0, -0.7}, { 1.0,  0.7},
		{ 0.7,  1.0}, {-0.7,  1.0}, {-1.0,  0.7}, {-1.0, -0.7},
	}
	for k in 0 ..< 12 {
		a := f32(k) * math.TAU / 12.0
		D := Vec3{0, math.sin(a), math.cos(a)}
		T := Vec3{0, math.cos(a), -math.sin(a)}
		s_pts: [5][8]Vec3
		for si in 0 ..< 5 {
			c_s := center + D * (sp_st[si][0] * R)
			hx := sp_st[si][1] * R
			ht := sp_st[si][2] * R
			for oi in 0 ..< 8 {
				s_pts[si][oi] = c_s + Vec3{oct[oi][0] * hx, 0, 0} + T * (oct[oi][1] * ht)
			}
		}
		for si in 0 ..< 4 {
			cm := center + D * (0.5 * (sp_st[si][0] + sp_st[si + 1][0]) * R)
			for oi in 0 ..< 8 {
				on := (oi + 1) % 8
				qa, qb, qc, qd := s_pts[si][oi], s_pts[si][on], s_pts[si + 1][on], s_pts[si + 1][oi]
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), dark_w)
			}
		}
		// Octagonal mortise cheeks projecting cleanly through felloe faces
		for d_s in ([2]f32{-1.0, 1.0}) {
			c0 := W(center, d_s * 0.970 * H, 0.875 * R, a)
			c1 := W(center, d_s * 1.065 * H, 0.875 * R, a)
			m0, m1: [8]Vec3
			for oi in 0 ..< 8 {
				off := D * (oct[oi][0] * 0.031 * R) + T * (oct[oi][1] * 0.024 * R)
				m0[oi] = c0 + off
				m1[oi] = c1 + off
			}
			cm := (c0 + c1) * 0.5
			for oi in 0 ..< 8 {
				on := (oi + 1) % 8
				z2_emit_quad_flat(m, m0[oi], m0[on], m1[on], m1[oi], vec3_norm((m0[oi] + m0[on] + m1[on] + m1[oi]) * 0.25 - cm), wood)
				z2_emit_tri_flat(m, c1, m1[oi], m1[on], {d_s, 0, 0}, wood)
			}
		}
	}

	// 4. 24 pairs of forged iron rim bolts around tire cheeks
	for k in 0 ..< 24 {
		a := (f32(k) + 0.5) * math.TAU / 24.0
		for d_s in ([2]f32{-1.0, 1.0}) {
			add_cylinder_between(m, W(center, d_s * 1.075 * H, 0.976 * R, a), W(center, d_s * 1.220 * H, 0.976 * R, a), 0.014 * R, 0.011 * R, 8, iron, true)
		}
	}
}


// =========================================================================
// 1. 3D CORRUGATED QING TILE ROOFS, FEIYAN, DISHUI, CHUILIAN, CHIWEN & ZOUSHOU
// =========================================================================

// Parametric Mid-Qing sweeping concave tiled roof with upturned fei yan corners.
@(private)
qing_roof_pt :: proc(origin: Vec3, yaw, hw, hd, rise, lift_k, u, v, s: f32) -> Vec3 {
	u2 := u * u
	v2 := v * v
	lift := rise * lift_k * u2 * u2 * v2
	drop := rise * (1.46 * v - 0.46 * v2)
	x := hw * u * (0.91 + 0.09 * v)
	y := rise - drop + lift
	z := s * hd * v * (1.0 + 0.06 * u2 * v)
	return origin + rot_y({x, y, z}, yaw)
}

// Sculpted miniature tiered imperial ridge guardian beast (zoushou) perched along sloped hip/verge eaves.
// `kind` 0..4 gives 5 distinct silhouettes: 0=Crowned Immortal, 1=Swept-Horn Dragon, 2=Crested Phoenix, 3=Lion, 4=Qilin!
@(private)
add_zoushou_beast :: proc(
	m: ^Mesh_Data,
	pos, fwd, up: Vec3,
	scale: f32,
	body_col, accent_col: Vec4,
	kind := 0,
) {
	f_len2 := mesh_dot(fwd, fwd)
	u_len2 := mesh_dot(up, up)
	if f_len2 < 1e-10 || u_len2 < 1e-10 || scale < 0.05 {
		return
	}
	F := vec3_norm(fwd)
	R := vec3_norm(vec3_cross(up, F))
	U := vec3_cross(F, R)
	s := scale
	P :: proc(o, F, U, R: Vec3, a, b, c, s: f32) -> Vec3 {
		return o + F * (a * s) + U * (b * s) + R * (c * s)
	}

	// Sculpted plinth base + upright muscular torso + proud head + snout + curled tail (6-sided smooth forms)
	add_cylinder_between(m, P(pos, F, U, R, -0.095, 0.028, 0, s), P(pos, F, U, R, 0.075, 0.028, 0, s), 0.044 * s, 0.040 * s, 6, body_col, true)
	add_cylinder_between(m, P(pos, F, U, R, -0.02, 0.030, 0, s), P(pos, F, U, R, 0.03, 0.155, 0, s), 0.048 * s, 0.036 * s, 6, accent_col, true)
	add_cylinder_between(m, P(pos, F, U, R, 0.02, 0.145, 0, s), P(pos, F, U, R, 0.06, 0.215, 0, s), 0.044 * s, 0.026 * s, 6, body_col, true)
	add_cylinder_between(m, P(pos, F, U, R, 0.05, 0.168, 0, s), P(pos, F, U, R, 0.112, 0.156, 0, s), 0.027 * s, 0.017 * s, 5, accent_col, true)
	add_cylinder_between(m, P(pos, F, U, R, -0.07, 0.050, 0, s), P(pos, F, U, R, -0.112, 0.155, 0, s), 0.023 * s, 0.009 * s, 5, accent_col, true)

	// Distinct crown / horn / crest ornament differentiating all 5 tiered zoushou beasts!
	bk := clamp(kind, 0, 4)
	H := P(pos, F, U, R, 0.058, 0.205, 0, s)
	u_exts := [5]f32{0.095, 0.072, 0.048, 0.064, 0.042}
	f_exts := [5]f32{0.000, -0.058, 0.056, -0.030, 0.068}
	u_ext := u_exts[bk]
	f_ext := f_exts[bk]
	for e in ([2]f32{-1.0, 1.0}) {
		tip := H + (U * u_ext + F * f_ext + R * (e * 0.024)) * s
		add_cylinder_between(m, H, tip, 0.018 * s, 0.004 * s, 5, accent_col, true)
	}
}

// Ultra-Detail Mid-Qing sweeping concave tiled roof:
// 3D raised barrel-tile ribs (tongwa), lotus-boss wadang medallions + alternating stepped dishui drip-tiles,
// radially fanned upturned flying corner rafters (feiyan) + scalloped soffit purlin,
// optional pierced carved gable bargeboards & hanging lotus pendant drops (chuilian),
// sculpted open-jaw dragon-tail chiwen finials & 5 distinct tiered zoushou guardian beasts!
@(private)
add_qing_curved_roof :: proc(
	m: ^Mesh_Data,
	eave_origin: Vec3,
	yaw, hw, hd, rise: f32,
	tile, ridge_trim, dark_wood: Vec4,
	hero: bool,
	add_finials := true,
	add_fret := false,
) {
	nx := hero ? 14 : 8
	nz := hero ? 5 : 3
	lift_k: f32 = 0.34
	down := Vec3{0, -0.105, 0}

	tile_deep := Vec4{tile.x * 0.86, tile.y * 0.88, tile.z * 0.90, MAT_ROOF}
	rib_base  := Vec4{min(tile.x * 1.18, 1.0), min(tile.y * 1.18, 1.0), min(tile.z * 1.14, 1.0), MAT_ROOF}
	wadang_gl := Vec4{min(ridge_trim.x * 1.12, 1.0), min(ridge_trim.y * 1.14, 1.0), min(ridge_trim.z * 1.08, 1.0), MAT_GLAZED}
	gilt_acc  := Vec4{0.82, 0.58, 0.22, MAT_GLAZED}
	cedar_b   := Vec4{0.44, 0.18, 0.09, MAT_WOOD}

	pts_grid := make([]Vec3, (nx + 1) * (nz + 1), context.temp_allocator)
	nrm_grid := make([]Vec3, (nx + 1) * (nz + 1), context.temp_allocator)
	eave_pts := make([]Vec3, nx + 1, context.temp_allocator)
	eave_rad := make([]f32,  nx + 1, context.temp_allocator)
	eave_dn  := make([]Vec3, nx + 1, context.temp_allocator)
	eave_dnr := make([]f32,  nx + 1, context.temp_allocator)
	verge_l  := make([]Vec3, nz + 1, context.temp_allocator)
	verge_r  := make([]Vec3, nz + 1, context.temp_allocator)
	verge_rd := make([]f32,  nz + 1, context.temp_allocator)
	stride := nx + 1

	tile_cols := clamp(int(math.round(2.0 * hw / (hero ? f32(0.50) : f32(0.66)))), 5, hero ? 14 : 9)
	rib_r := clamp((2.0 * hw) / f32(tile_cols) * 0.21, f32(0.032), f32(0.058))
	arch_n := hero ? 5 : 4

	for side in 0 ..< 2 {
		s := f32(side * 2 - 1)
		for j in 0 ..= nz {
			v := f32(j) / f32(nz)
			for i in 0 ..= nx {
				u := 2.0 * f32(i) / f32(nx) - 1.0
				pts_grid[j * stride + i] = qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, u, v, s)
			}
		}

		top_start := u32(len(m.verts))
		for j in 0 ..= nz {
			j0 := max(j - 1, 0)
			j1 := min(j + 1, nz)
			for i in 0 ..= nx {
				i0 := max(i - 1, 0)
				i1 := min(i + 1, nx)
				du := pts_grid[j * stride + i1] - pts_grid[j * stride + i0]
				dv := pts_grid[j1 * stride + i] - pts_grid[j0 * stride + i]
				n := vec3_norm(vec3_cross(du, dv))
				if n.y < 0 { n = -n }
				nrm_grid[j * stride + i] = n
				k := 0.94 + 0.024 * f32((i * 7 + j * 3) % 5)
				col := Vec4{tile_deep.x * k, tile_deep.y * k, tile_deep.z * k, MAT_ROOF}
				append(&m.verts, Vertex3D{pts_grid[j * stride + i], n, col, {f32(i) / f32(nx), f32(j) / f32(nz)}})
			}
		}
		bot_start := u32(len(m.verts))
		for j in 0 ..= nz {
			for i in 0 ..= nx {
				p := pts_grid[j * stride + i] + down
				n := -nrm_grid[j * stride + i]
				append(&m.verts, Vertex3D{p, n, dark_wood, {0, 0}})
			}
		}

		for j in 0 ..< nz {
			for i in 0 ..< nx {
				a := u32(j * stride + i)
				b := a + 1
				c := u32((j + 1) * stride + i + 1)
				d := u32((j + 1) * stride + i)
				if side == 1 {
					append(&m.indices, top_start + a, top_start + d, top_start + c, top_start + a, top_start + c, top_start + b)
					append(&m.indices, bot_start + a, bot_start + b, bot_start + c, bot_start + a, bot_start + c, bot_start + d)
				} else {
					append(&m.indices, top_start + a, top_start + b, top_start + c, top_start + a, top_start + c, top_start + d)
					append(&m.indices, bot_start + a, bot_start + d, bot_start + c, bot_start + a, bot_start + c, bot_start + b)
				}
			}
		}

		// 3D raised curved barrel-tile ridges (tongwa) + lotus wadang medallions + stepped dishui drip-tiles!
		prev_c: Vec3
		for k in 0 ..< tile_cols {
			uk := -0.95 + 1.90 * (f32(k) + 0.5) / f32(tile_cols)
			tone := 0.93 + 0.11 * hash_u32(u32(k * 71 + side * 29 + 7))
			rcol := Vec4{
				clamp(rib_base.x * tone, 0.0, 1.0),
				clamp(rib_base.y * tone, 0.0, 1.0),
				clamp(rib_base.z * tone, 0.0, 1.0),
				MAT_ROOF,
			}

			rib_start := u32(len(m.verts))
			eave_c, eave_dn_dir, eave_up_n: Vec3
			for j in 0 ..= nz {
				v := f32(j) / f32(nz)
				p := qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, uk, v, s)
				v0 := max(v - 0.04, f32(0.0))
				v1 := min(v + 0.04, f32(1.0))
				u0 := max(uk - 0.03, f32(-1.0))
				u1 := min(uk + 0.03, f32(1.0))
				t_down := vec3_norm(qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, uk, v1, s) - qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, uk, v0, s))
				pu_vec := qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, u1, v, s) - qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, u0, v, s)
				n_up := vec3_norm(vec3_cross(pu_vec, t_down))
				if n_up.y < 0 { n_up = -n_up }
				b_lat := vec3_norm(vec3_cross(n_up, t_down))

				if j == nz {
					eave_c = p
					eave_dn_dir = t_down
					eave_up_n = n_up
				}
				for q in 0 ..< arch_n {
					ang := math.PI * f32(q) / f32(arch_n - 1)
					ca, sa := math.cos(ang), math.sin(ang)
					qpos := p + b_lat * (rib_r * ca) + n_up * (rib_r * 0.94 * sa - 0.008)
					qnrm := vec3_norm(b_lat * ca + n_up * sa)
					append(&m.verts, Vertex3D{qpos, qnrm, rcol, {f32(q) / f32(arch_n - 1), v}})
				}
			}
			for j in 0 ..< nz {
				r0 := rib_start + u32(j * arch_n)
				r1 := rib_start + u32((j + 1) * arch_n)
				for q in 0 ..< arch_n - 1 {
					a := r0 + u32(q)
					b := r0 + u32(q + 1)
					c := r1 + u32(q + 1)
					d := r1 + u32(q)
					append(&m.indices, a, b, c, a, c, d)
				}
			}

			add_arch_eave_medallion(m, eave_c, eave_dn_dir, eave_up_n, rib_r, ridge_trim, wadang_gl, &prev_c, k)
		}

		// Sweeping eave lip trim, cedar fascia purlin, interior rafters & radially fanned flying corner rafters (feiyan)!
		for i in 0 ..= nx {
			ep := pts_grid[nz * stride + i]
			eave_pts[i] = ep
			eave_rad[i] = 0.054
			eave_dn[i]  = ep + down
			eave_dnr[i] = 0.058
			rafter_step := hero ? 2 : 3
			if i % rafter_step == 0 && i > 1 && i < nx - 1 {
				raf_pts := [3]Vec3{
					pts_grid[(nz - 2) * stride + i] + down,
					pts_grid[(nz - 1) * stride + i] + down,
					ep + down,
				}
				raf_rad := [3]f32{0.044, 0.040, 0.036}
				add_tube_path(m, raf_pts[:], raf_rad[:], 6, dark_wood, false)
			}
		}
		// Radially fanned upturned flying corner rafters (feiyan) + scalloped eave soffit purlin!
		add_feiyan_rafters(m, eave_origin, yaw, hw, hd, rise, s, dark_wood, false)

		// Pierced hanging 5-petal lotus pendant drops (chuilian) anchored upward into hero eaves!
		if add_fret {
			fret_step := (nx >= 14) ? 2 : 2
			for i := 1; i < nx - 1; i += fret_step {
				mid_e := (eave_dn[i] + eave_dn[i + 1]) * 0.5 - Vec3{0, 0.052, 0}
				add_lotus_fret_drop(m, mid_e, yaw, 0.115, 0.175, 0.052)
			}
		}

		add_tube_path(m, eave_pts, eave_rad, 6, ridge_trim, true)
		add_tube_path(m, eave_dn, eave_dnr, 6, dark_wood, true)
		for j in 0 ..= nz {
			verge_l[j] = pts_grid[j * stride + 0]
			verge_r[j] = pts_grid[j * stride + nx]
			verge_rd[j] = 0.060
		}
		add_tube_path(m, verge_l, verge_rd, 6, ridge_trim, true)
		add_tube_path(m, verge_r, verge_rd, 6, ridge_trim, true)

		// 5 distinct miniature tiered imperial guardian beasts (zoushou) marching down hero upturned hip/verges!
		if add_finials && hw >= 1.4 {
			beast_n := hero ? 5 : 2
			beast_scale := clamp(min(hw * 0.24, hd * 0.34), f32(0.42), f32(0.78))
			for corner_u in ([2]f32{-1.0, 1.0}) {
				edge := (corner_u < 0) ? verge_l : verge_r
				for bi in 0 ..< beast_n {
					bv := hero ? (0.34 + f32(bi) * 0.145) : (0.64 + f32(bi) * 0.20)
					vf := bv * f32(nz)
					j := clamp(int(vf), 0, nz - 1)
					frac := vf - f32(j)
					F := vec3_norm(edge[j + 1] - edge[j])
					p_base := edge[j] + (edge[j + 1] - edge[j]) * frac
					p_in := qing_roof_pt(eave_origin, yaw, hw, hd, rise, lift_k, corner_u * 0.88, bv, s)
					up_raw := vec3_cross(p_in - p_base, F)
					up_n := vec3_norm(up_raw.y < 0 ? -up_raw : up_raw)
					U := vec3_norm(up_n - F * mesh_dot(up_n, F))
					k_b := min(beast_scale, hd * 0.48) * (1.06 - 0.065 * f32(bi))
					add_zoushou_beast(m, p_base + U * 0.046, F, U, k_b, ridge_trim, wadang_gl, bi)
				}
			}
		}
	}

	// Solid triangular gable infill walls + carved bargeboards (bofengban) & hanging lotus pendant drops (chuilian)!
	for sx in ([2]f32{-1.0, 1.0}) {
		u := sx * 0.90
		g_top := qing_roof_pt(eave_origin, yaw, hw * 0.93, hd * 0.88, rise - 0.08, 0.0, u, 0.0, 1.0)
		g_l := eave_origin + rot_y({sx * hw * 0.86, 0.0, -hd * 0.80}, yaw)
		g_r := eave_origin + rot_y({sx * hw * 0.86, 0.0,  hd * 0.80}, yaw)
		if sx > 0 {
			add_tri(m, g_l, g_top, g_r, dark_wood)
		} else {
			add_tri(m, g_r, g_top, g_l, dark_wood)
		}
		g_mid := (g_l + g_r) * 0.5
		add_cylinder_between(m, g_mid, g_top, 0.055, 0.045, 6, dark_wood, false)

		if add_fret {
			// Carved pierced wooden gable bargeboard rafters + hanging gable lotus pendant drops!
			g_out := rot_y({sx * 0.08, 0, 0}, yaw)
			add_cylinder_between(m, g_l + g_out, g_top + g_out, 0.044, 0.038, 6, cedar_b, true)
			add_cylinder_between(m, g_r + g_out, g_top + g_out, 0.044, 0.038, 6, cedar_b, true)
			add_cylinder_between(m, g_l + g_out, g_r + g_out, 0.036, 0.036, 6, dark_wood, true)
			// Pierced diamond fretwork inside the gable triangle
			g_c := g_mid + Vec3{0, rise * 0.34, 0} + g_out
			g_t := g_top - Vec3{0, 0.14, 0} + g_out
			g_fl := lerp_vec3(g_l, g_top, 0.38) + g_out
			g_fr := lerp_vec3(g_r, g_top, 0.38) + g_out
			add_cylinder_between(m, g_t, g_fr, 0.022, 0.022, 5, cedar_b, false)
			add_cylinder_between(m, g_fr, g_mid + g_out, 0.022, 0.022, 5, cedar_b, false)
			add_cylinder_between(m, g_mid + g_out, g_fl, 0.022, 0.022, 5, cedar_b, false)
			add_cylinder_between(m, g_fl, g_t, 0.022, 0.022, 5, cedar_b, false)
			// Central hanging gable lotus pendant drop (xuanyu / chuilian) anchored to bargeboard!
			gyaw := yaw + (sx > 0 ? math.PI * 0.5 : -math.PI * 0.5)
			add_lotus_fret_drop(m, g_top + g_out - Vec3{0, 0.04, 0}, gyaw, 0.145, 0.24, 0.040)
			for side_t in ([2]f32{0.35, 0.70}) {
				add_lotus_fret_drop(m, lerp_vec3(g_l, g_top, side_t) + g_out, gyaw, 0.105, 0.165, 0.000)
				add_lotus_fret_drop(m, lerp_vec3(g_r, g_top, side_t) + g_out, gyaw, 0.105, 0.165, 0.000)
			}
			_ = g_c
		}
	}

	// Raised glazed main ridge beam (zhengji) with sculpted collar bands
	ridge := eave_origin + Vec3{0, rise + 0.055, 0}
	axis := rot_y({1, 0, 0}, yaw)
	ridge_half := hw * 0.93
	add_cylinder_between(m, ridge - axis * ridge_half, ridge + axis * ridge_half, 0.122, 0.122, 10, ridge_trim)
	add_cylinder_between(m, ridge + Vec3{0, 0.105, 0} - axis * (ridge_half * 0.96), ridge + Vec3{0, 0.105, 0} + axis * (ridge_half * 0.96), 0.044, 0.044, 8, wadang_gl)
	collar_n := clamp(int(ridge_half * 2.0 / 0.78), 3, 11)
	for ci in 0 ..< collar_n {
		t := -0.82 + 1.64 * f32(ci) / f32(max(collar_n - 1, 1))
		cp := ridge + axis * (ridge_half * t)
		add_cylinder_between(m, cp - axis * 0.025, cp + axis * 0.025, 0.138, 0.138, 10, (ci == collar_n / 2) ? gilt_acc : wadang_gl)
	}

	// Sculpted curled dragon-tail chiwen finials: smooth Catmull-Rom dragon spine, 7 dorsal crest fins,
	// open upper & lower sculpted dragon jaws gripping the ridge beam & twin sweeping gilded whiskers!
	if add_finials {
		k_fin := clamp(min(hw / 2.2, rise / 1.05), f32(0.55), f32(1.12))
		for i in 0 ..< 2 {
			dir := axis * f32(i * 2 - 1)
			p := ridge + dir * (hw * 0.89)
			tail_pts := [7]Vec3{
				p - dir * (0.12 * k_fin) + Vec3{0, 0.04 * k_fin, 0},
				p + dir * (0.04 * k_fin) + Vec3{0, 0.12 * k_fin, 0},
				p + dir * (0.20 * k_fin) + Vec3{0, 0.28 * k_fin, 0},
				p + dir * (0.24 * k_fin) + Vec3{0, 0.48 * k_fin, 0},
				p + dir * (0.14 * k_fin) + Vec3{0, 0.62 * k_fin, 0},
				p + dir * (0.01 * k_fin) + Vec3{0, 0.56 * k_fin, 0},
				p + dir * (0.06 * k_fin) + Vec3{0, 0.46 * k_fin, 0},
			}
			tail_rads := [7]f32{0.125 * k_fin, 0.140 * k_fin, 0.105 * k_fin, 0.072 * k_fin, 0.046 * k_fin, 0.028 * k_fin, 0.014 * k_fin}

			// 13-station Catmull-Rom smooth sculpted dragon spine (upgraded to 49x16 + scale filigree + barbels on Hero Inn!)
			is_hero_inn_roof := hero && hw > 4.60 && hw < 4.70 && rise > 2.0
			Q: [13]Vec3
			D: [13]f32
			for j in 0 ..= 12 {
				seg := min(j / 2, 5)
				ft := f32(j - seg * 2) / 2.0
				a := tail_pts[max(seg - 1, 0)]
				b := tail_pts[seg]
				c := tail_pts[seg + 1]
				d := tail_pts[min(seg + 2, 6)]
				Q[j] = mesh_catmull_rom(a, b, c, d, ft)
				D[j] = lerp_f32(tail_rads[seg], tail_rads[seg + 1], ft)
			}
			if is_hero_inn_roof {
				s2_add_hero_inn_chiwen_body(m, p, dir, tail_pts[:], tail_rads[:], k_fin)
			} else {
				add_tube_path(m, Q[:], D[:], 8, ridge_trim, true)
			}

			// 5 sculpted gilded dorsal crest fins riding the outer curve of the dragon spine
			Y := Vec3{0, 1, 0}
			R := vec3_norm(vec3_cross(Y, dir))
			for j := 2; j <= 10; j += 2 {
				T := vec3_norm(Q[min(j + 1, 12)] - Q[max(j - 1, 0)])
				N := vec3_norm(vec3_cross(R, T))
				fin_base := Q[j] + N * (D[j] * 0.78)
				fin_tip  := Q[j] + N * (D[j] + 0.068 * k_fin) + T * (0.028 * k_fin)
				add_cylinder_between(m, fin_base, fin_tip, 0.024 * k_fin, 0.004 * k_fin, 5, gilt_acc, true)
			}

			// Sculpted open dragon jaws gripping the main ridge + twin curved gilded whiskers!
			for e in ([2]f32{-1.0, 1.0}) {
				A := p - dir * (0.075 * k_fin) + R * (0.072 * k_fin * e) + Y * (0.105 * k_fin)
				// Upper dragon snout/jaw & fierce brow crest
				add_cylinder_between(m, A + dir * (0.095 * k_fin), A - dir * (0.118 * k_fin) + Y * (0.064 * k_fin), 0.080 * k_fin, 0.044 * k_fin, 6, wadang_gl, true)
				// Lower hinged jaw biting the ridge beam
				add_cylinder_between(m, A, A - dir * (0.108 * k_fin) - Y * (0.054 * k_fin), 0.054 * k_fin, 0.028 * k_fin, 6, wadang_gl, true)
				// Gilded dragon eye bead
				add_sphere(m, A - dir * (0.055 * k_fin) + R * (0.032 * k_fin * e) + Y * (0.070 * k_fin), 0.024 * k_fin, 3, 5, gilt_acc)
				// Sweeping curved gilded dragon whisker
				W := [4]Vec3{
					A,
					A + R * (e * 0.082 * k_fin),
					A + (R * (e * 0.136) - dir * 0.086 + Y * 0.056) * k_fin,
					A + (R * (e * 0.158) - dir * 0.148 + Y * 0.110) * k_fin,
				}
				wr := [4]f32{0.014 * k_fin, 0.011 * k_fin, 0.007 * k_fin, 0.003 * k_fin}
				add_tube_path(m, W[:], wr[:], 5, gilt_acc, true)
			}
		}
	}
}

// Upgraded sweeping 4-sided upturned square pavilion (Liangting) roof with radially fanned corner rafters (feiyan),
// 3D barrel-tile ridges, lotus wadang + stepped dishui drip-tiles, pierced hanging lotus fretwork (chuilian),
// 5 distinct tiered zoushou guardian beasts & sculpted bronze lotus-gourd spire (baoding)!
@(private)
add_pavilion_curved_roof :: proc(
	m: ^Mesh_Data,
	eave_origin: Vec3,
	yaw, half_span, rise: f32,
	tile, ridge_trim, dark_wood, brass: Vec4,
	gourd_spire := false,
) {
	segs :: 8
	rings :: 5
	down := Vec3{0, -0.095, 0}

	tile_deep := Vec4{tile.x * 0.88, tile.y * 0.89, tile.z * 0.91, MAT_ROOF}
	rib_col   := Vec4{min(tile.x * 1.16, 1.0), min(tile.y * 1.16, 1.0), min(tile.z * 1.12, 1.0), MAT_ROOF}
	wadang_gl := Vec4{min(ridge_trim.x * 1.12, 1.0), min(ridge_trim.y * 1.14, 1.0), min(ridge_trim.z * 1.08, 1.0), MAT_GLAZED}

	pav_pt :: proc(o: Vec3, yaw, hs, rise, u, v: f32) -> Vec3 {
		u2 := u * u
		v2 := v * v
		lift := rise * 0.34 * u2 * u2 * v2
		y := rise * (1.0 - 1.38 * v + 0.38 * v2) + lift
		r := hs * v * (1.0 + 0.06 * u2 * v)
		return o + rot_y({u * r, y, r}, yaw)
	}

	hip_pts: [rings + 1]Vec3
	hip_rad: [rings + 1]f32
	eave_pts: [segs + 1]Vec3
	eave_rad: [segs + 1]f32

	rib_cols :: 7
	rib_r := clamp((2.0 * half_span) / f32(rib_cols) * 0.13, f32(0.026), f32(0.044))

	for face in 0 ..< 4 {
		fyaw := yaw + f32(face) * (math.PI * 0.5)
		// Shared indexed concave roof panel + soffit grid
		g_pts: [rings + 1][segs + 1]Vec3
		g_nrm: [rings + 1][segs + 1]Vec3
		for j in 0 ..= rings {
			v := f32(j) / f32(rings)
			for i in 0 ..= segs {
				u := -1.0 + 2.0 * f32(i) / f32(segs)
				g_pts[j][i] = pav_pt(eave_origin, fyaw, half_span, rise, u, v)
			}
		}
		top_v := u32(len(m.verts))
		for j in 0 ..= rings {
			j0 := max(j - 1, 0)
			j1 := min(j + 1, rings)
			for i in 0 ..= segs {
				i0 := max(i - 1, 0)
				i1 := min(i + 1, segs)
				du := (j == 0) ? (g_pts[1][i1] - g_pts[1][i0]) : (g_pts[j][i1] - g_pts[j][i0])
				dv := g_pts[j1][i] - g_pts[j0][i]
				n := vec3_norm(vec3_cross(dv, du))
				if n.y < 0 { n = -n }
				g_nrm[j][i] = n
				append(&m.verts, Vertex3D{g_pts[j][i], n, tile_deep, {f32(i) / f32(segs), f32(j) / f32(rings)}})
			}
		}
		bot_v := u32(len(m.verts))
		for j in 0 ..= rings {
			for i in 0 ..= segs {
				append(&m.verts, Vertex3D{g_pts[j][i] + down, -g_nrm[j][i], dark_wood, {0, 0}})
			}
		}
		st := u32(segs + 1)
		for j in 0 ..< rings {
			for i in 0 ..< segs {
				a := u32(j) * st + u32(i)
				b := a + 1
				c := a + st + 1
				d := a + st
				if j == 0 {
					append(&m.indices, top_v + a, top_v + d, top_v + c)
					append(&m.indices, bot_v + a, bot_v + c, bot_v + d)
				} else {
					append(&m.indices, top_v + a, top_v + d, top_v + c, top_v + a, top_v + c, top_v + b)
					append(&m.indices, bot_v + a, bot_v + b, bot_v + c, bot_v + a, bot_v + c, bot_v + d)
				}
			}
		}

		// Radially fanned upturned flying corner rafters (feiyan) + scalloped eave soffit purlin!
		add_feiyan_rafters(m, eave_origin, fyaw, half_span, half_span, rise, 1.0, dark_wood, true)

		// Swept eave lip trim, pierced lotus fretwork drops (chuilian) & curved corner hip ridge beam
		for i in 0 ..= segs {
			eave_pts[i] = g_pts[rings][i]
			eave_rad[i] = 0.056
		}
		add_tube_path(m, eave_pts[:], eave_rad[:], 6, ridge_trim, true)
		for i := 1; i < segs - 1; i += 2 {
			mid_e := (eave_pts[i] + eave_pts[i + 1]) * 0.5 - Vec3{0, 0.088, 0}
			add_lotus_fret_drop(m, mid_e, fyaw, 0.112, 0.168, 0.088)
		}

		for j in 0 ..= rings {
			v := f32(j) / f32(rings)
			hip_pts[j] = g_pts[j][0] + Vec3{0, 0.032, 0}
			hip_rad[j] = 0.062 - 0.012 * v
		}
		add_tube_path(m, hip_pts[:], hip_rad[:], 6, ridge_trim, true)

		// 3D curved tongwa barrel-tile ribs + lotus wadang medallions + stepped dishui drip-tiles!
		prev_c: Vec3
		for k in 0 ..< rib_cols {
			uk := -0.84 + 1.68 * f32(k) / f32(rib_cols - 1)
			r_pts: [rings]Vec3
			r_rads: [rings]f32
			for j in 1 ..= rings {
				v := f32(j) / f32(rings)
				p := pav_pt(eave_origin, fyaw, half_span, rise, uk, v)
				r_pts[j - 1] = p + Vec3{0, rib_r * (0.45 + 0.35 * v), 0}
				r_rads[j - 1] = rib_r * (0.48 + 0.52 * v)
			}
			add_tube_path(m, r_pts[:], r_rads[:], 6, rib_col, true)
			ep := pav_pt(eave_origin, fyaw, half_span, rise, uk, 1.0)
			ep_prev := pav_pt(eave_origin, fyaw, half_span, rise, uk, 0.88)
			ed := vec3_norm(ep - ep_prev)
			add_arch_eave_medallion(m, ep + Vec3{0, 0.010, 0}, ed, {0, 1, 0}, rib_r, ridge_trim, wadang_gl, &prev_c, k)
		}

		// 5 distinct tiered guardian beasts (zoushou) marching down every curved pavilion hip ridge!
		beast_sc := clamp(half_span * 0.28, f32(0.40), f32(0.68))
		for bi in 0 ..< 5 {
			bv := 0.34 + f32(bi) * 0.145
			p0 := pav_pt(eave_origin, fyaw, half_span, rise, -1.0, bv)
			p1 := pav_pt(eave_origin, fyaw, half_span, rise, -1.0, min(bv + 0.08, 1.0))
			fwd := vec3_norm(p1 - p0)
			add_zoushou_beast(m, p0 + Vec3{0, 0.068, 0}, fwd, {0, 1, 0}, beast_sc * (1.06 - 0.06 * f32(bi)), ridge_trim, wadang_gl, bi)
		}
	}

	// Sculpted bronze/brass lotus-gourd apex spire (baoding) crowning the pavilion!
	apex := eave_origin + Vec3{0, rise - 0.08, 0}
	brass_hi := Vec4{min(brass.x * 1.14, 1.0), min(brass.y * 1.14, 1.0), min(brass.z * 1.12, 1.0), MAT_GLAZED}
	if gourd_spire {
		bronze_col := Vec4{0.64, 0.42, 0.16, MAT_GLAZED}
		// Sculpted double-tier lotus calyx base + tall bronze double-bulb lotus-gourd spire!
		add_lotus_finial_sculpted(m, apex, clamp(half_span * 0.62, f32(1.0), f32(1.4)), yaw, bronze_col, brass_hi)
		gourd := [13][2]f32{
			{0.118, 0.000}, {0.118, 0.022}, {0.086, 0.044}, {0.115, 0.082},
			{0.122, 0.125}, {0.095, 0.172}, {0.048, 0.215}, {0.044, 0.240},
			{0.078, 0.278}, {0.082, 0.316}, {0.056, 0.358}, {0.020, 0.392}, {0.005, 0.445},
		}
		add_lathe(m, apex + Vec3{0, 0.28, 0}, gourd[:], 24, brass_hi, false, true)
	} else {
		add_lotus_finial_sculpted(m, apex, clamp(half_span * 0.65, f32(1.05), f32(1.65)), yaw, brass, brass_hi)
	}
}

// Carved octagonal drum-stone pillar plinth (zhuchu) with 8 raised lotus relief diamonds,
// tapered entasis timber column with neck collars & interlocking sculpted add_arch_dougong capital!
@(private)
add_qing_column_dougong :: proc(
	m: ^Mesh_Data,
	base_pos: Vec3,
	col_h, yaw: f32,
	out_dir: Vec3,
	stone, col_wood, bracket_wood, mineral_accent: Vec4,
) {
	stone_dark := Vec4{stone.x * 0.78, stone.y * 0.78, stone.z * 0.78, stone.w}
	stone_hi   := Vec4{min(stone.x * 1.08, 1.0), min(stone.y * 1.08, 1.0), min(stone.z * 1.08, 1.0), stone.w}
	brass_ring := Vec4{0.80, 0.60, 0.24, MAT_GLAZED}

	// 1. Carved octagonal drum-stone plinth (zhuchu) grounded cleanly into plinth cap
	drum_prof := [8][2]f32{
		{0.225, -0.06}, {0.230,  0.03}, {0.205,  0.06}, {0.184,  0.095},
		{0.212,  0.165}, {0.194,  0.225}, {0.172,  0.258}, {0.150,  0.285},
	}
	add_lathe(m, base_pos, drum_prof[:], 16, stone, true, true)
	for k in 0 ..< 8 {
		a := yaw + math.TAU * f32(k) / 8.0 + math.PI / 8.0
		D := Vec3{math.cos(a), 0, math.sin(a)}
		T := Vec3{-D.z, 0, D.x}
		p_top := base_pos + D * 0.196 + Vec3{0, 0.215, 0}
		p_bot := base_pos + D * 0.196 + Vec3{0, 0.115, 0}
		p_l   := base_pos + D * 0.206 - T * 0.044 + Vec3{0, 0.165, 0}
		p_r   := base_pos + D * 0.206 + T * 0.044 + Vec3{0, 0.165, 0}
		p_mid := base_pos + D * 0.220 + Vec3{0, 0.165, 0}
		add_chiseled_tri(m, p_top, p_mid, p_l, stone_hi)
		add_chiseled_tri(m, p_top, p_r, p_mid, stone_hi)
		add_chiseled_tri(m, p_bot, p_l, p_mid, stone_dark)
		add_chiseled_tri(m, p_bot, p_mid, p_r, stone_dark)
	}

	// 2. Tapered timber column shaft with subtle entasis + base/neck collars
	shaft_h := max(col_h - 0.34, 0.6)
	shaft_rings := [5][4]f32{
		{0, 0.26, 0, 0.136},
		{0, 0.26 + shaft_h * 0.18, 0, 0.134},
		{0, 0.26 + shaft_h * 0.55, 0, 0.128},
		{0, 0.26 + shaft_h * 0.88, 0, 0.121},
		{0, 0.26 + shaft_h, 0, 0.116},
	}
	col_lo := Vec4{col_wood.x * 0.84, col_wood.y * 0.84, col_wood.z * 0.84, col_wood.w}
	add_fluted_loft(m, base_pos, shaft_rings[:], 16, 0, 0.0, 0.0, col_lo, col_wood, false, true)

	cap_y := base_pos.y + 0.26 + shaft_h
	add_cylinder(m, {base_pos.x, cap_y - 0.12, base_pos.z}, 0.134, 0.138, 0.045, 16, brass_ring)
	add_cylinder(m, {base_pos.x, cap_y - 0.06, base_pos.z}, 0.146, 0.136, 0.055, 16, bracket_wood)

	// 3. Interlocking multi-tier Mid-Qing sculpted dougong wooden corbel set facing outward along out_dir!
	cap := Vec3{base_pos.x, cap_y, base_pos.z}
	dyaw := yaw
	if out_dir.x * out_dir.x + out_dir.z * out_dir.z > 1e-6 {
		dyaw = math.atan2(out_dir.x, out_dir.z)
	}
	add_arch_dougong(m, cap, dyaw, 1.0, bracket_wood, mineral_accent)
}


// Distant Cloud-Listening Two-Tier Octagonal Cliff Pavilion (Tingyun Ting) with sweeping upturned eaves,
// curved corner rafters, raised hip ridges, pierced gallery ring & gilded lotus-gourd spire!
@(private)
add_cloud_pavilion :: proc(m: ^Mesh_Data, p: Vec3, s: f32) {
	stone := Vec4{0.34, 0.39, 0.38, MAT_ROCK}
	red   := Vec4{0.56, 0.17, 0.11, MAT_WOOD}
	dark  := Vec4{0.23, 0.14, 0.09, MAT_WOOD}
	tile  := Vec4{0.12, 0.21, 0.24, MAT_ROOF}
	ridge := Vec4{0.24, 0.36, 0.36, MAT_ROOF}
	gold  := Vec4{0.78, 0.56, 0.24, MAT_GLAZED}
	glow  := Vec4{1.00, 0.68, 0.24, MAT_EMISSIVE}

	add_cylinder(m, p - Vec3{0, 1.8 * s, 0}, 3.85 * s, 2.95 * s, 2.1 * s, 16, stone)
	add_cylinder(m, p + Vec3{0, 0.22 * s, 0}, 3.05 * s, 2.95 * s, 0.18 * s, 16, Vec4{0.48, 0.51, 0.46, MAT_COBBLE})

	for tier in 0 ..< 2 {
		sc := (tier == 0) ? f32(1.00) : f32(0.76)
		by := f32(tier) * 2.95 * s
		col_h := (tier == 0) ? (3.05 * s) : (2.25 * s)
		for i in 0 ..< 8 {
			a := math.TAU * f32(i) / 8.0
			q := p + Vec3{math.cos(a) * 1.90 * sc * s, by + 0.28 * s, math.sin(a) * 1.90 * sc * s}
			add_cylinder(m, q, 0.14 * sc * s, 0.115 * sc * s, col_h, 8, red)
			add_beveled_box(m, q + Vec3{0, col_h, 0}, {0.36 * sc * s, 0.22 * sc * s, 0.36 * sc * s}, a, 0.025 * sc * s, gold)
			// Pierced balustrade rail linking adjacent columns
			an := math.TAU * f32((i + 1) % 8) / 8.0
			qn := p + Vec3{math.cos(an) * 1.90 * sc * s, by + 0.28 * s, math.sin(an) * 1.90 * sc * s}
			add_cylinder_between(m, q + Vec3{0, 0.55 * sc * s, 0}, qn + Vec3{0, 0.55 * sc * s, 0}, 0.055 * sc * s, 0.055 * sc * s, 6, red)
		}
		add_cylinder(m, p + Vec3{0, by + col_h + 0.18 * s, 0}, 2.25 * sc * s, 2.45 * sc * s, 0.24 * s, 8, red)
		if tier == 0 {
			add_sphere(m, p + Vec3{0, 2.15 * s, 0}, 0.34 * s, 6, 10, glow)
		}
		rim: [16]Vec3
		mid: [16]Vec3
		eave_base := by + col_h + 0.34 * s
		for i in 0 ..< 16 {
			a := math.TAU * f32(i) / 16.0
			corner := (i % 2 == 0)
			r := (corner ? 3.92 : 3.08) * sc * s
			y := eave_base + (corner ? 0.78 : 0.04) * sc * s
			rim[i] = p + Vec3{math.cos(a) * r, y, math.sin(a) * r}
			r_m := (corner ? 2.10 : 1.78) * sc * s
			y_m := eave_base + (corner ? 1.18 : 0.96) * sc * s
			mid[i] = p + Vec3{math.cos(a) * r_m, y_m, math.sin(a) * r_m}
		}
		top := p + Vec3{0, eave_base + (tier == 0 ? 1.92 : 2.36) * sc * s, 0}
		soff := Vec3{0, -0.14 * sc * s, 0}
		for i in 0 ..< 16 {
			j := (i + 1) % 16
			add_quad(m, mid[i], mid[j], rim[j], rim[i], tile)
			add_quad(m, mid[i] + soff, rim[i] + soff, rim[j] + soff, mid[j] + soff, dark)
			add_tri(m, top, mid[j], mid[i], tile)
			add_cylinder_between(m, rim[i], rim[j], 0.08 * sc * s, 0.08 * sc * s, 6, ridge)
			if i % 2 == 0 {
				h_pts := [3]Vec3{top, mid[i] + Vec3{0, 0.06 * sc * s, 0}, rim[i] + Vec3{0, 0.08 * sc * s, 0}}
				h_rads := [3]f32{0.055 * sc * s, 0.072 * sc * s, 0.088 * sc * s}
				add_tube_path(m, h_pts[:], h_rads[:], 6, ridge, true)
				// Swept upturned corner flying rafter strut underneath each corner hip!
				a_c := math.TAU * f32(i) / 16.0
				q_col := p + Vec3{math.cos(a_c) * 1.90 * sc * s, by + col_h + 0.12 * s, math.sin(a_c) * 1.90 * sc * s}
				add_cylinder_between(m, q_col, rim[i] + soff, 0.068 * sc * s, 0.042 * sc * s, 6, dark)
			}
		}
		if tier == 1 {
			add_lotus_finial_sculpted(m, top, 3.2 * s, 0.0, gold, Vec4{0.92, 0.72, 0.34, MAT_GLAZED})
		}

		// Pass-4 Zenith NW Tingyun Ting: 128-seg upturned Qing eave lip profiles & 8 flying jade hip ribs!
		ink_sky  := Vec4{0.105, 0.155, 0.175, MAT_ROOF}
		jade_sky := Vec4{0.240, 0.360, 0.360, MAT_ROOF}
		K := sc * s
		SUB_N :: 128
		lip_prof := [5][2]f32{
			{-0.035, -0.105}, { 0.105, -0.090}, { 0.205,  0.015},
			{ 0.165,  0.070}, {-0.035,  0.035},
		}
		lip_cols := [5]Vec4{ink_sky, ink_sky, jade_sky, jade_sky, ink_sky}
		lip_pts := make([]Vec3, 5 * SUB_N, context.temp_allocator)
		lip_ctr := make([]Vec3, SUB_N, context.temp_allocator)
		for i in 0 ..< 16 {
			inext := (i + 1) % 16
			for j in 0 ..< 8 {
				u := f32(j) / 8.0
				Q := rim[i] * (1.0 - u) + rim[inext] * u
				D := vec3_norm({Q.x - p.x, 0, Q.z - p.z})
				v := (i % 2 == 0) ? (1.0 - u) : u
				v2 := v * v
				L := v2 * v2
				idx := i * 8 + j
				lip_ctr[idx] = Q + K * (D * 0.08 + Vec3{0, -0.02 + 0.09 * L, 0})
				for k in 0 ..< 5 {
					rr := lip_prof[k][0] + ((k == 2 || k == 3) ? (0.10 * L) : f32(0.0))
					hh := lip_prof[k][1] + ((k == 2 || k == 3) ? (0.18 * L) : f32(0.0))
					lip_pts[k * SUB_N + idx] = Q + K * (D * rr + Vec3{0, hh, 0})
				}
			}
		}
		for k in 0 ..< 5 {
			kn := (k + 1) % 5
			for idx in 0 ..< SUB_N {
				in_i := (idx + 1) % SUB_N
				qa := lip_pts[k * SUB_N + idx]
				qb := lip_pts[k * SUB_N + in_i]
				qc := lip_pts[kn * SUB_N + in_i]
				qd := lip_pts[kn * SUB_N + idx]
				cm := (lip_ctr[idx] + lip_ctr[in_i]) * 0.5
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), lip_cols[k])
			}
		}
		for i in 0 ..< 8 {
			A_h := mid[2 * i]
			B_h := rim[2 * i]
			D_h := vec3_norm({B_h.x - p.x, 0, B_h.z - p.z})
			fh_pts: [13]Vec3
			fh_rad: [13]f32
			for j in 0 ..= 12 {
				t := f32(j) / 12.0
				t2 := t * t
				fh_pts[j] = A_h * (1.0 - t) + B_h * t + K * (D_h * (0.34 * t2 * t) + Vec3{0, 0.085 + 0.34 * t2 * t2, 0})
				fh_rad[j] = K * (0.082 - 0.044 * t)
			}
			add_tube_path(m, fh_pts[:], fh_rad[:], 10, jade_sky, true)
			add_sphere(m, fh_pts[12], K * 0.052, 6, 10, gold)
		}
	}
	// 5-parasol bronze crown spire rising above NW Tingyun Ting lotus finial
	z2_add_skyline_parasol_spire(m, p + Vec3{0, (5.54 + 2.36 * 0.76) * s, 0}, s)
}


// Legacy helper kept for compatibility if referenced internally.
@(private)
add_upturned_eaves :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	w, h, d, yaw: f32,
	tile_roof, dark_wood: Vec4,
	add_ridge_finials: bool,
) {
	eave_y := 0.5 + h + 0.25
	hw := w * 0.5 + 0.72
	hd := d * 0.5 + 0.72

	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			root   := Vec3{sx * (hw - 0.18), eave_y - 0.04, sz * (hd - 0.18)}
			tip    := Vec3{sx * (hw + 0.42), eave_y + 0.34, sz * (hd + 0.42)}
			wing_x := Vec3{sx * (hw + 0.12), eave_y + 0.06, sz * (hd - 0.36)}
			wing_z := Vec3{sx * (hw - 0.36), eave_y + 0.06, sz * (hd + 0.12)}

			add_cylinder_between(
				m,
				base + rot_y(Vec3{sx * (w * 0.5 - 0.08), eave_y - 0.28, sz * (d * 0.5 - 0.08)}, yaw),
				base + rot_y(tip + Vec3{0, -0.05, 0}, yaw),
				0.075, 0.045, 5, dark_wood,
			)
			r_w  := base + rot_y(root, yaw)
			t_w  := base + rot_y(tip, yaw)
			wx_w := base + rot_y(wing_x, yaw)
			wz_w := base + rot_y(wing_z, yaw)
			add_tri(m, r_w, wx_w, t_w, tile_roof)
			add_tri(m, r_w, t_w, wz_w, tile_roof)
			add_box_rot(m, base + rot_y(tip + Vec3{0, 0.07, 0}, yaw), {0.11, 0.16, 0.11}, sz * 0.28, yaw, -sx * 0.28, dark_wood)
		}
	}

	if add_ridge_finials {
		ridge_y := 0.5 + h + 1.24
		rx := w * 0.34
		for sx in ([2]f32{-1.0, 1.0}) {
			off := rot_y({sx * rx, ridge_y + 0.12, 0}, yaw)
			add_box_rot(m, base + off, {0.16, 0.32, 0.20}, 0, yaw, sx * 0.22, tile_roof)
			tip_off := rot_y({sx * (rx + 0.08), ridge_y + 0.29, 0}, yaw)
			add_box_rot(m, base + tip_off, {0.10, 0.12, 0.14}, 0, yaw, sx * 0.35, dark_wood)
		}
	}
}


// =========================================================================
// 2. CARVED QING FACADES, 3D LATTICE WINDOWS, DOORS, SIGNBOARDS & LIONS
// =========================================================================

// Upgraded Mid-Qing recessed geometric lattice window (chuangge) powered by add_arch_window_lattice
// (molded ogee bars, corner floral spandrel rosettes) + beveled slatted wooden shutters with brass straps & latch!
@(private)
add_chuangge_window :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	wall_pt: Vec3,
	win_w, win_h: f32,
	house_yaw, face_yaw: f32,
	dark_wood, win_col: Vec4,
	add_shutters := false,
) {
	wyaw := house_yaw + face_yaw
	center := base + rot_y(wall_pt, house_yaw)

	pat_seed := u32(abs(i32(wall_pt.x * 13.0)) * 7 + abs(i32(wall_pt.y * 11.0)) * 3 + abs(i32(house_yaw * 17.0)))
	pattern := int(pat_seed % 3)
	add_arch_window_lattice(m, center, win_w, win_h, wyaw, dark_wood, win_col, pattern)

	if add_shutters {
		red   := Vec4{0.46, 0.16, 0.09, MAT_WOOD}
		honey := Vec4{0.56, 0.25, 0.115, MAT_WOOD}
		iron  := Vec4{0.105, 0.095, 0.085, MAT_MATTE}
		brass := Vec4{0.82, 0.62, 0.24, MAT_GLAZED}
		W := win_w * 0.30
		H := win_h * 0.96
		t_slat := f32(24.0 * math.PI / 180.0)
		ct_s, st_s := math.cos(t_slat), math.sin(t_slat)

		for sx in ([2]f32{-1.0, 1.0}) {
			deg := 17.0 + f32((pat_seed + (sx > 0 ? u32(7) : u32(0))) % 15)
			a := wyaw - sx * deg * math.PI / 180.0
			hinge := center + rot_y({sx * (win_w * 0.5 + 0.012), 0, 0.088}, wyaw)
			SP :: proc(hinge: Vec3, sx, a, u, v, z: f32) -> Vec3 { return hinge + rot_y({sx * u, v, z}, a) }

			// Shadow backing, twin carved stiles, crown/foot rails & carved stile reeds
			add_box(m, SP(hinge, sx, a, 0.5 * W, 0, -0.009), {0.96 * W, 0.97 * H, 0.018}, a, dark_wood)
			for uu in ([2]f32{0.075 * W, 0.925 * W}) {
				add_beveled_box(m, SP(hinge, sx, a, uu, 0, 0.010), {0.15 * W, H, 0.040}, a, 0.004, red)
			}
			for vv in ([2]f32{-0.455 * H, 0.455 * H}) {
				add_beveled_box(m, SP(hinge, sx, a, 0.5 * W, vv, 0.010), {0.70 * W, 0.09 * H, 0.040}, a, 0.004, red)
			}
			for uu in ([2]f32{0.055 * W, 0.945 * W}) {
				add_box(m, SP(hinge, sx, a, uu, 0, 0.032), {0.012, 0.79 * H, 0.006}, a, honey)
			}

			// 11 pitched horizontal louver slats (24 deg pitch) with honey lower lip & outward winding check!
			sl_hx := 0.353 * W
			sl_hy := 0.032 * H
			sl_hz := f32(0.006)
			for i in 0 ..< 11 {
				v0 := (f32(i) - 5.0) * 0.072 * H
				rm: f32 = (i % 2 == 0) ? 0.94 : 1.00
				sl_red := Vec4{red.x * rm, red.y * rm, red.z * rm, MAT_WOOD}
				sc := SP(hinge, sx, a, 0.5 * W, v0, 0.019)
				loc_c := [8]Vec3{
					{-sl_hx, -sl_hy, -sl_hz}, {sl_hx, -sl_hy, -sl_hz}, {sl_hx, sl_hy, -sl_hz}, {-sl_hx, sl_hy, -sl_hz},
					{-sl_hx, -sl_hy,  sl_hz}, {sl_hx, -sl_hy,  sl_hz}, {sl_hx, sl_hy,  sl_hz}, {-sl_hx, sl_hy,  sl_hz},
				}
				wc: [8]Vec3
				for ci in 0 ..< 8 {
					lc := loc_c[ci]
					wc[ci] = SP(hinge, sx, a, 0.5 * W + lc.x, v0 + lc.y * ct_s + lc.z * st_s, 0.019 - lc.y * st_s + lc.z * ct_s)
				}
				faces := [6][4]int{
					{4, 5, 6, 7}, // +Z forward face
					{1, 0, 3, 2}, // -Z back face
					{5, 1, 2, 6}, // +X
					{0, 4, 7, 3}, // -X
					{7, 6, 2, 3}, // +Y top
					{0, 1, 5, 4}, // -Y lower projecting lip
				}
				for f, fi in faces {
					qa, qb, qc, qd := wc[f[0]], wc[f[1]], wc[f[2]], wc[f[3]]
					out_n := vec3_norm((qa + qb + qc + qd) * 0.25 - sc)
					fc := (fi == 0) ? sl_red : ((fi == 5) ? honey : dark_wood)
					add_arch_quad(m, qa, qb, qc, qd, out_n, fc)
				}
			}

			// Forged iron strap hinges, 45-deg spearhead diamonds, hinge knuckles & 3 brass rivets each
			for vv in ([2]f32{-0.365 * H, 0.365 * H}) {
				add_box(m, SP(hinge, sx, a, 0.195 * W, vv, 0.042), {0.39 * W, 0.034, 0.010}, a, iron)
				add_box_rot(m, SP(hinge, sx, a, 0.395 * W, vv, 0.042), {0.038, 0.046, 0.011}, 0, a, math.PI * 0.25, iron)
				add_cylinder_between(m, SP(hinge, sx, a, 0, vv - 0.049, 0.018), SP(hinge, sx, a, 0, vv + 0.049, 0.018), 0.017, 0.017, 10, iron, true)
				for ru in ([3]f32{0.065 * W, 0.185 * W, 0.315 * W}) {
					add_cylinder_between(m, SP(hinge, sx, a, ru, vv, 0.046), SP(hinge, sx, a, ru, vv, 0.053), 0.006, 0.006, 8, brass, true)
				}
			}

			// Brass latch escutcheon, latch pin & swept 8-sided brass J-hook!
			add_box(m, SP(hinge, sx, a, 0.925 * W, 0, 0.037), {0.044, 0.084, 0.010}, a, brass)
			add_cylinder_between(m, SP(hinge, sx, a, 0.925 * W, 0, 0.041), SP(hinge, sx, a, 0.925 * W, 0, 0.065), 0.006, 0.006, 8, brass, true)
			hk_pts: [12]Vec3
			hk_rad: [12]f32
			hk_pts[0] = SP(hinge, sx, a, 0.925 * W, 0, 0.062)
			hk_rad[0] = 0.0035
			for j in 0 ..= 10 {
				th := -f32(j) * math.PI / 8.0
				hk_pts[j + 1] = SP(hinge, sx, a, 0.925 * W - 0.016 + 0.016 * math.cos(th), -0.035 + 0.016 * math.sin(th), 0.062)
				hk_rad[j + 1] = 0.0035
			}
			add_tube_path(m, hk_pts[:], hk_rad[:], 8, brass, true)
		}
	}
}

// Recessed paneled twin-leaf Mid-Qing wooden doorway with stepped granite entry threshold,
// carved lintel, backlit lattice transom, beveled kick panels & carved lion-mask brass knockers (pushou)!
@(private)
add_qing_carved_door :: proc(
	m: ^Mesh_Data,
	base, wall_pt: Vec3,
	door_w, door_h: f32,
	house_yaw, face_yaw: f32,
	hero: bool,
	dark_wood, panel_wood, stone_sill, win_col: Vec4,
) {
	wyaw := house_yaw + face_yaw
	origin := base + rot_y(wall_pt, house_yaw)
	P :: proc(o, loc: Vec3, yaw: f32) -> Vec3 {
		return o + rot_y(loc, yaw)
	}

	recess_ink := Vec4{0.10, 0.06, 0.04, MAT_WOOD}
	honey_trim := Vec4{0.46, 0.26, 0.13, MAT_WOOD}
	brass      := Vec4{0.84, 0.62, 0.22, MAT_GLAZED}
	antique_br := Vec4{0.52, 0.34, 0.11, MAT_GLAZED}
	sill_dark  := Vec4{stone_sill.x * 0.84, stone_sill.y * 0.84, stone_sill.z * 0.84, stone_sill.w}

	hw := door_w * 0.5
	hh := door_h * 0.5

	// Deep shadowed reveal backing
	add_box(m, P(origin, {0, 0, 0.012}, wyaw), {door_w, door_h, 0.022}, wyaw, recess_ink)

	// Stepped granite entry threshold sill (lower dressed granite apron + upper beveled nosing lip!)
	add_beveled_box(m, P(origin, {0, -hh - 0.070, 0.088}, wyaw), {door_w + 0.36, 0.056, 0.255}, wyaw, 0.010, sill_dark)
	add_beveled_box(m, P(origin, {0, -hh - 0.016, 0.068}, wyaw), {door_w + 0.32, 0.056, 0.205}, wyaw, 0.010, stone_sill)

	for sx in ([2]f32{-1.0, 1.0}) {
		add_beveled_box(m, P(origin, {sx * (hw + 0.055), 0, 0.075}, wyaw), {0.115, door_h + 0.04, 0.155}, wyaw, 0.012, dark_wood)
		add_box(m, P(origin, {sx * (hw + 0.015), 0, 0.152}, wyaw), {0.022, door_h, 0.020}, wyaw, honey_trim)
	}
	// Stepped carved doorway lintel & overhanging crown molding with 4 ornamental door-pin bosses (mendang)
	add_beveled_box(m, P(origin, {0, hh + 0.095, 0.092}, wyaw), {door_w + 0.38, 0.19, 0.20}, wyaw, 0.016, panel_wood)
	add_beveled_box(m, P(origin, {0, hh + 0.205, 0.118}, wyaw), {door_w + 0.48, 0.065, 0.26}, wyaw, 0.012, dark_wood)
	for mi in 0 ..< 4 {
		mx := -hw * 0.72 + door_w * 0.72 * f32(mi) / 3.0
		add_beveled_box(m, P(origin, {mx, hh + 0.095, 0.205}, wyaw), {0.085, 0.085, 0.075}, wyaw, 0.010, hero ? brass : honey_trim)
	}

	leaf_w := hw - 0.014
	fwd := rot_y({0, 0, 1}, wyaw)
	rgt := rot_y({1, 0, 0}, wyaw)

	for sx in ([2]f32{-1.0, 1.0}) {
		cx := sx * (hw * 0.5 + 0.004)
		add_box(m, P(origin, {cx, 0, 0.042}, wyaw), {leaf_w, door_h - 0.02, 0.056}, wyaw, panel_wood)
		add_box(m, P(origin, {0, 0, 0.064}, wyaw), {0.022, door_h - 0.02, 0.024}, wyaw, recess_ink)

		kick_y := -hh * 0.48
		kick_h := door_h * 0.38
		add_beveled_box(m, P(origin, {cx, kick_y, 0.070}, wyaw), {leaf_w * 0.76, kick_h, 0.018}, wyaw, 0.005, dark_wood)
		add_beveled_box(m, P(origin, {cx, kick_y, 0.080}, wyaw), {leaf_w * 0.58, kick_h * 0.74, 0.024}, wyaw, 0.006, panel_wood)

		up_y := hh * 0.34
		up_h := door_h * 0.42
		up_w := leaf_w * 0.74
		add_box(m, P(origin, {cx, up_y, 0.070}, wyaw), {up_w, up_h, 0.014}, wyaw, win_col)
		for hi in -1 ..= 1 {
			add_box(m, P(origin, {cx, up_y + f32(hi) * up_h * 0.28, 0.082}, wyaw), {up_w + 0.01, 0.020, 0.018}, wyaw, dark_wood)
		}
		add_box(m, P(origin, {cx, up_y, 0.082}, wyaw), {0.020, up_h + 0.01, 0.018}, wyaw, dark_wood)

		// Carved Lion-Mask Brass Door Knocker (Pushou):
		// Scalloped bronze rosette backplate with sculpted lion brow/snout/ears + brass pull ring!
		kx := cx - sx * (leaf_w * 0.24)
		ky := -hh * 0.04
		kc := P(origin, {kx, ky, 0.088}, wyaw)
		N_PL :: 12
		pl_b, pl_f: [N_PL]Vec3
		for pi in 0 ..< N_PL {
			a := math.TAU * f32(pi) / f32(N_PL)
			pr := 0.056 + 0.005 * math.cos(6.0 * a)
			pl_b[pi] = P(origin, {kx + pr * math.cos(a), ky + pr * math.sin(a), 0.070}, wyaw)
			pl_f[pi] = P(origin, {kx + pr * 0.94 * math.cos(a), ky + pr * 0.94 * math.sin(a), 0.094}, wyaw)
		}
		for pi in 0 ..< N_PL {
			pn := (pi + 1) % N_PL
			am := math.TAU * (f32(pi) + 0.5) / f32(N_PL)
			rad_n := rot_y({math.cos(am), math.sin(am), 0}, wyaw)
			add_arch_quad(m, pl_b[pi], pl_b[pn], pl_f[pn], pl_f[pi], rad_n, antique_br)
			add_arch_tri(m, kc + fwd * 0.012, pl_f[pi], pl_f[pn], fwd, (pi % 2 == 0) ? antique_br : brass)
		}
		add_ellipsoid(m, P(origin, {kx, ky + 0.004, 0.098}, wyaw), {0.032, 0.030, 0.022}, wyaw, 4, 8, brass)
		add_ellipsoid(m, P(origin, {kx, ky - 0.008, 0.106}, wyaw), {0.022, 0.016, 0.016}, wyaw, 3, 6, antique_br)
		for es in ([2]f32{-1.0, 1.0}) {
			add_ellipsoid(m, P(origin, {kx + es * 0.022, ky + 0.020, 0.102}, wyaw), {0.015, 0.010, 0.012}, wyaw, 3, 6, brass)
			add_sphere(m, P(origin, {kx + es * 0.015, ky + 0.010, 0.111}, wyaw), 0.006, 3, 5, recess_ink)
		}
		add_arch_torus(m, P(origin, {kx, ky - 0.056, 0.112}, wyaw), rgt, {0, 1, 0}, 0.054, 0.0095, 18, 6, brass)

		for hy in ([2]f32{-0.68, 0.68}) {
			add_beveled_box(m, P(origin, {cx + sx * leaf_w * 0.30, hy * hh, 0.078}, wyaw), {leaf_w * 0.38, 0.040, 0.016}, wyaw, 0.003, hero ? brass : dark_wood)
		}
	}
}

// 2-band damp-base limewash plaster walls with organic rising-moisture wave gradient,
// baked warm under-eave & waist-eave ambient occlusion, and vertical exposed timber bay pilasters!
@(private)
add_damp_limewash_walls :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	w, h, d, yaw: f32,
	plaster, dark_wood, cedar_trim: Vec4,
) {
	hx := w * 0.5
	hz := d * 0.5
	damp_rgb := Vec3{plaster.x * 0.54, plaster.y * 0.59, plaster.z * 0.49}
	dry_rgb  := Vec3{plaster.x, plaster.y, plaster.z}

	rows_t := [8]f32{0.0, 0.12, 0.28, 0.48, 0.95, max(h - 0.78, 1.05), max(h - 0.30, 1.10), h}
	corners := [4]Vec2{{-hx, hz}, {hx, hz}, {hx, -hz}, {-hx, -hz}}
	segs_h :: 12

	for fi in 0 ..< 4 {
		c0 := corners[fi]
		c1 := corners[(fi + 1) % 4]
		edge := Vec3{c1.x - c0.x, 0, c1.y - c0.y}
		loc_n := vec3_norm(vec3_cross(edge, {0, 1, 0}))
		wn := rot_y(loc_n, yaw)

		f_start := u32(len(m.verts))
		for r in 0 ..< len(rows_t) {
			ry := rows_t[r]
			for i in 0 ..= segs_h {
				u := f32(i) / f32(segs_h)
				px := lerp_f32(c0.x, c1.x, u)
				pz := lerp_f32(c0.y, c1.y, u)
				wave := 0.08 * math.sin(3.4 * px + 2.7 * pz) + 0.035 * math.cos(7.8 * px - 6.1 * pz)
				dry_t := smoothstep(0.06, 0.92 + wave, ry)
				rgb := lerp_vec3(damp_rgb, dry_rgb, dry_t)

				eave_ao := 0.22 * smoothstep(max(h - 0.82, 0.5), h, ry)
				if h > 4.5 {
					waist_ao := 0.16 * smoothstep(2.35, 2.95, ry) * (1.0 - smoothstep(3.05, 3.35, ry))
					eave_ao = clamp(eave_ao + waist_ao, f32(0.0), f32(0.28))
				}
				foot_ao := 0.10 * (1.0 - smoothstep(0.0, 0.24, ry))
				ao_mul := 1.0 - clamp(eave_ao + foot_ao, f32(0.0), f32(0.30))

				col := Vec4{
					clamp(rgb.x * ao_mul, 0.02, 1.0),
					clamp(rgb.y * ao_mul, 0.02, 1.0),
					clamp(rgb.z * ao_mul, 0.02, 1.0),
					plaster.w,
				}
				wp := base + rot_y({px, 0.50 + ry, pz}, yaw)
				append(&m.verts, Vertex3D{wp, wn, col, {u, ry / max(h, 0.1)}})
			}
		}

		stride := u32(segs_h + 1)
		for r in 0 ..< len(rows_t) - 1 {
			row0 := f_start + u32(r) * stride
			row1 := f_start + u32(r + 1) * stride
			for i in 0 ..< segs_h {
				a := row0 + u32(i)
				b := a + 1
				c := row1 + u32(i + 1)
				d := row1 + u32(i)
				append(&m.indices, a, b, c, a, c, d)
			}
		}
	}
	t0 := base + rot_y({-hx, 0.50 + h,  hz}, yaw)
	t1 := base + rot_y({ hx, 0.50 + h,  hz}, yaw)
	t2 := base + rot_y({ hx, 0.50 + h, -hz}, yaw)
	t3 := base + rot_y({-hx, 0.50 + h, -hz}, yaw)
	add_quad(m, t0, t1, t2, t3, plaster)

	add_beveled_box(m, base + Vec3{0, 0.96, 0}, {w + 0.11, 0.11, d + 0.11}, yaw, 0.010, cedar_trim)
	add_beveled_box(m, base + Vec3{0, 0.5 + h - 0.14, 0}, {w + 0.16, 0.17, d + 0.16}, yaw, 0.014, dark_wood)

	for sz in ([2]f32{-1.0, 1.0}) {
		add_box(m, base + rot_y({0, 0.5 + h * 0.5, sz * (hz + 0.036)}, yaw), {0.13, h - 0.12, 0.09}, yaw, dark_wood)
	}
	for sx in ([2]f32{-1.0, 1.0}) {
		for pz in ([2]f32{-d * 0.34, d * 0.34}) {
			add_box(m, base + rot_y({sx * (hx + 0.036), 0.5 + h * 0.5, pz}, yaw), {0.09, h - 0.12, 0.13}, yaw, dark_wood)
		}
	}
}

// Ornate hanging lacquered shop signboard (zhaopai) with beveled gold frame molding,
// raised 3D gilded calligraphy strokes, 25-station smooth cloud-scroll brackets & tiled rain-hood!
@(private)
add_zhaopai_signboard :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	yaw, facing, scale: f32,
	add_rain_hood := true,
) {
	s := max(scale, 0.25)
	P :: proc(c: Vec3, u, v, d, yaw, facing, s: f32) -> Vec3 {
		return c + rot_y({facing * d * s, v * s, -facing * u * s}, yaw)
	}
	lacq := Vec4{0.14, 0.036, 0.024, MAT_GLAZED}
	cinn := Vec4{0.58, 0.12, 0.068, MAT_GLAZED}
	edge := Vec4{0.24, 0.11, 0.055, MAT_WOOD}
	gilt := Vec4{0.86, 0.58, 0.16, MAT_GLAZED}
	brass := Vec4{0.62, 0.40, 0.12, MAT_GLAZED}
	tile := Vec4{0.19, 0.26, 0.29, MAT_ROOF}
	ridge := Vec4{0.27, 0.38, 0.39, MAT_ROOF}

	add_beveled_box(m, center, {0.13 * s, 0.68 * s, 2.34 * s}, yaw, 0.018 * s, cinn)
	add_box(m, P(center, 0, 0, 0.064, yaw, facing, s), {0.020 * s, 0.48 * s, 2.04 * s}, yaw, lacq)

	for sv in ([2]f32{-1.0, 1.0}) {
		add_beveled_box(m, P(center, 0, sv * 0.265, 0.072, yaw, facing, s), {0.036 * s, 0.052 * s, 2.16 * s}, yaw, 0.006 * s, gilt)
	}
	for su in ([2]f32{-1.0, 1.0}) {
		add_beveled_box(m, P(center, su * 1.055, 0, 0.072, yaw, facing, s), {0.036 * s, 0.58 * s, 0.052 * s}, yaw, 0.006 * s, gilt)
	}

	glyph_u := [4]f32{-0.70, -0.23, 0.23, 0.70}
	s2_add_zhaopai_craft(m, center, yaw, facing, s, glyph_u)

	// 25-station smooth sculpted cloud-scroll side bracket ears (yunwen) + 12-sided gilt eye medallions!
	for su in ([2]f32{-1.0, 1.0}) {
		scroll_pts: [25]Vec3
		scroll_rad: [25]f32
		for k in 0 ..< 25 {
			t := f32(k) / 24.0
			a := -1.35 + 6.40 * t
			r := 0.140 - 0.108 * t
			u_pos := su * (1.20 + r * math.cos(a))
			v_pos := 0.16 + r * math.sin(a)
			scroll_pts[k] = P(center, u_pos, v_pos, 0.03, yaw, facing, s)
			scroll_rad[k] = (0.032 - 0.017 * t) * s
		}
		add_tube_path(m, scroll_pts[:], scroll_rad[:], 10, edge, true)
		// Lower trailing S-scroll filigree under each ear
		lo_pts: [13]Vec3
		lo_rad: [13]f32
		for k in 0 ..< 13 {
			t := f32(k) / 12.0
			a := 1.2 - 4.4 * t
			r := 0.092 - 0.062 * t
			lo_pts[k] = P(center, su * (1.18 + r * math.cos(a)), -0.18 + r * math.sin(a), 0.03, yaw, facing, s)
			lo_rad[k] = (0.024 - 0.012 * t) * s
		}
		add_tube_path(m, lo_pts[:], lo_rad[:], 8, gilt, true)
		// Sculpted 12-sided gilt eye-boss medallion inside each cloud scroll + gilt mounting foot
		add_cylinder_between(m, P(center, su * 1.20, 0.16, 0.012, yaw, facing, s), P(center, su * 1.20, 0.16, 0.068, yaw, facing, s), 0.032 * s, 0.024 * s, 12, gilt, true)
		add_beveled_box(m, P(center, su * 0.78, 0.35, 0.0, yaw, facing, s), {0.055 * s, 0.055 * s, 0.055 * s}, yaw, 0.008 * s, gilt)
	}
	_ = brass

	if add_rain_hood {
		e0 := P(center, -1.32, 0.38, 0.30, yaw, facing, s)
		e1 := P(center,  1.32, 0.38, 0.30, yaw, facing, s)
		r0 := P(center, -1.26, 0.56, -0.06, yaw, facing, s)
		r1 := P(center,  1.26, 0.56, -0.06, yaw, facing, s)
		add_arch_tiled_roof_panel(m, e0, e1, r1, r0, 0.035 * s, 11, tile, ridge, gilt)
	}
}

// Museum Temple Guardian Stone Lion (Shishi) atop a multi-tier carved lotus Sumeru pedestal!
// Exact safe footprint (0.74*s x 0.66*s), exact base/yaw/hand/scale, and -0.58m grounding preserved!
// Features muscular rounded chests & haunches, 20 layered spiral carved mane curls, furrowed brows/open jaws,
// sculpted curled flame tail & muscular foreleg gripping a pierced brocade ribbon ball!
@(private)
add_stone_guardian_lion :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	yaw, hand: f32,
	scale := f32(1.0),
) {
	s := max(scale, 0.25)
	P :: proc(b, q: Vec3, yaw, s: f32) -> Vec3 {
		return b + rot_y(q * s, yaw)
	}
	E :: proc(m: ^Mesh_Data, b: Vec3, y, s: f32, q, r: Vec3, c: Vec4, rings: int = 8, segs: int = 16) {
		add_ellipsoid(m, b + rot_y(q * s, y), r * s, y, rings, segs, c)
	}

	stone_s := Vec4{0.47, 0.48, 0.44, MAT_COBBLE}
	stone_h := Vec4{0.62, 0.60, 0.53, MAT_COBBLE}
	stone_d := Vec4{0.31, 0.33, 0.31, MAT_COBBLE}
	stone_k := Vec4{0.17, 0.19, 0.18, MAT_COBBLE}

	// 1. Multi-tier ornate lotus Sumeru pedestal (-0.58m grounded base, exact 0.74*s x 0.66*s footprint!)
	add_grounded_box(m, base, 0.74 * s, 0.66 * s, base.y + 0.12 * s, base.y - 0.58, yaw, stone_d)
	for a in ([5][4]f32{
		{0.150, 0.74, 0.06, 0.66},
		{0.205, 0.68, 0.05, 0.60},
		{0.315, 0.62, 0.17, 0.54},
		{0.425, 0.70, 0.05, 0.62},
		{0.510, 0.76, 0.12, 0.68},
	}) {
		c := (a[0] > 0.45 || a[0] < 0.22) ? stone_h : stone_s
		add_beveled_box(m, P(base, {0, a[0], 0}, yaw, s), Vec3{a[1], a[2], a[3]} * s, yaw, 0.014 * s, c)
	}
	// Carved lotus petal relief band wrapping front, back & side faces of Sumeru pedestal waist
	for d in ([2]f32{-1.0, 1.0}) {
		for i in -3 ..= 3 {
			E(m, base, yaw, s, {0.308 * d, 0.315, f32(i) * 0.072}, {0.022, 0.076, 0.036}, stone_h, 4, 7)
		}
		for i in -2 ..= 2 {
			E(m, base, yaw, s, {f32(i) * 0.095, 0.315, 0.268 * d}, {0.040, 0.076, 0.022}, stone_h, 4, 7)
		}
	}

	// 2. Sculpted rounded muscular torso, proud puffed chest, collar bells & seated haunches
	E(m, base, yaw, s, {0.02, 0.86, 0}, {0.212, 0.292, 0.202}, stone_s, 8, 16)
	E(m, base, yaw, s, {-0.115, 0.955, 0}, {0.150, 0.206, 0.165}, stone_h, 8, 14)
	// Carved chest collar strap & 3 rounded guardian bells
	for bi in -1 ..= 1 {
		E(m, base, yaw, s, {-0.235 + f32(abs(bi)) * 0.016, 0.875 - f32(abs(bi)) * 0.018, f32(bi) * 0.088}, {0.032, 0.034, 0.032}, stone_h, 4, 8)
	}
	// Sculpted rounded lion skull base
	E(m, base, yaw, s, {-0.11, 1.24, 0}, {0.186, 0.178, 0.196}, stone_s, 8, 16)

	// Muscular haunches, hind paws, sturdy forelegs, clawed paws & fierce facial features!
	for d in ([2]f32{-1.0, 1.0}) {
		// Muscular seated hind thigh & clawed hind paw
		E(m, base, yaw, s, {0.12, 0.748, 0.15 * d}, {0.162, 0.178, 0.106}, stone_s, 6, 12)
		E(m, base, yaw, s, {0.03, 0.614, 0.18 * d}, {0.115, 0.045, 0.065}, stone_h, 5, 10)
		// Muscular foreleg & paw (one paw raised gripping pierced brocade ball!)
		py: f32 = (d * hand > 0) ? 0.822 : 0.608
		E(m, base, yaw, s, {-0.176, (1.015 + py) * 0.5, 0.14 * d}, {0.078, (1.095 - py) * 0.5, 0.070}, stone_s, 6, 12)
		E(m, base, yaw, s, {-0.240, py, 0.14 * d}, {0.088, 0.040, 0.064}, stone_h, 5, 10)
		for j in -1 ..= 1 {
			E(m, base, yaw, s, {-0.307, py - 0.012, 0.14 * d + 0.036 * f32(j)}, {0.030, 0.027, 0.020}, stone_h, 3, 6)
		}
		// Furrowed sculptural brow ridges, deep recessed eyeballs, puffed cheeks & upright ears
		E(m, base, yaw, s, {-0.258, 1.316, 0.087 * d}, {0.054, 0.033, 0.078}, stone_h, 5, 10)
		E(m, base, yaw, s, {-0.276, 1.275, 0.079 * d}, {0.025, 0.023, 0.029}, stone_k, 4, 8)
		E(m, base, yaw, s, {-0.281, 1.209, 0.052 * d}, {0.068, 0.040, 0.064}, stone_h, 5, 10)
		E(m, base, yaw, s, {-0.055, 1.368, 0.137 * d}, {0.054, 0.058, 0.045}, stone_s, 5, 10)
		// Carved upper & lower canine fangs inside open lion jaws
		add_cylinder_between(m, P(base, {-0.302, 1.192, 0.052 * d}, yaw, s), P(base, {-0.305, 1.158, 0.048 * d}, yaw, s), 0.012 * s, 0.004 * s, 5, stone_h, true)
	}
	// Broad flared snout, lower jaw, recessed dark roaring mouth cavity & curled tongue
	E(m, base, yaw, s, {-0.329, 1.239, 0}, {0.036, 0.026, 0.055}, stone_d, 5, 10)
	E(m, base, yaw, s, {-0.273, 1.121, 0}, {0.072, 0.029, 0.098}, stone_h, 5, 10)
	E(m, base, yaw, s, {-0.278, 1.160, 0}, {0.032, 0.028, 0.088}, stone_k, 5, 10)

	// 3. 20 Layered Spiral Carved Mane Curls (luofa) framing the lion's head & neck!
	for i in 0 ..< 20 {
		a := math.TAU * f32(i) / 20.0
		u := Vec3{0, math.cos(a), math.sin(a)}
		v := Vec3{0, -u.z, u.y}
		c := Vec3{-0.092 + 0.045 * f32(i % 2), 1.24, 0} + u * 0.176
		E(m, base, yaw, s, c, {0.049, 0.043, 0.043}, stone_d, 3, 6)
		curl_pts: [9]Vec4
		for j in 0 ..= 8 {
			t := f32(j) / 8.0
			h := t * 8.0
			q := P(base, c + u * 0.039 + (Vec3{math.cos(h), 0, 0} + v * math.sin(h)) * (0.037 - 0.030 * t), yaw, s)
			curl_pts[j] = {q.x, q.y, q.z, (0.0105 - 0.0050 * t) * s}
		}
		add_smooth_sweep(m, curl_pts[:], 1.0, 0.0, 5, stone_h, true, true)
	}

	// 4. Sweeping S-curved sculpted flame tail ascending the spine!
	tail_pts: [13]Vec4
	for i in 0 ..= 12 {
		t := f32(i) / 12.0
		a := t * math.TAU
		q := P(base, {0.209 + 0.076 * math.sin(a * 0.5) + 0.026 * math.sin(a * 1.5), 0.68 + 0.452 * t, 0.048 * hand * math.sin(a)}, yaw, s)
		tail_pts[i] = {q.x, q.y, q.z, (0.048 - 0.038 * t * t) * s}
	}
	add_smooth_sweep(m, tail_pts[:], 0.88, 0.06, 8, stone_h, true, true)

	// 5. Pierced Carved Brocade Ribbon Ball (xiuqiu) gripped beneath the raised forepaw!
	bc := P(base, {-0.23, 0.6765, 0.14 * hand}, yaw, s)
	E(m, base, yaw, s, {-0.23, 0.6765, 0.14 * hand}, {0.072, 0.072, 0.072}, stone_k, 4, 8)
	for i in 0 ..< 5 {
		a := math.PI * f32(i) / 5.0
		add_arch_torus(m, bc, rot_y({math.cos(a), 0, math.sin(a)}, yaw), {0, 1, 0}, 0.095 * s, 0.0115 * s, 16, 5, stone_s)
	}
	add_arch_torus(m, bc, rot_y({1, 0, 0}, yaw), rot_y({0, 0, 1}, yaw), 0.095 * s, 0.0115 * s, 16, 5, stone_h)
}


// Ultra-Detail Mid-Qing Architecture: PR #11 grounded beveled ashlar plinth, 2-band damp limewash walls,
// carved octagonal zhuchu column bases, sculpted add_arch_dougong brackets, 3D ogee lattice windows,
// carved lion-mask pushou doors, sweeping fei yan curved roofs with fanned corner rafters, dishui,
// pierced gable lotus fretwork (chuilian), chiwen, 5 zoushou beasts & turned-baluster Inn veranda!
@(private)
add_qing_house :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	w, h, d, yaw, porch_x_sign: f32,
	has_lanterns: bool,
	plaster, dark_wood, tile_roof, lantern_em, cinnabar: Vec4,
) {
	stone_plinth := Vec4{0.48, 0.47, 0.43, MAT_COBBLE}
	plinth_cap   := Vec4{0.62, 0.59, 0.50, MAT_COBBLE}
	deck_wood    := Vec4{0.37, 0.24, 0.15, MAT_WOOD}
	cedar_trim   := Vec4{0.30, 0.18, 0.11, MAT_WOOD}
	ridge_trim   := Vec4{0.27, 0.38, 0.39, MAT_ROOF}
	mineral_acc  := Vec4{0.15, 0.34, 0.31, MAT_MATTE}
	vermilion_r  := Vec4{0.56, 0.17, 0.11, MAT_WOOD}
	win_col      := Vec4{0.96, 0.67, 0.27, MAT_EMISSIVE}
	brass        := Vec4{0.82, 0.64, 0.26, MAT_GLAZED}
	celadon      := Vec4{0.46, 0.70, 0.62, MAT_GLAZED}

	// 1. PR #3 & PR #11 deepened foundation stone plinth (top strictly at base.y + 0.50, grounded >= 0.58m below terrain)
	add_grounded_box(m, base, w + 0.62, d + 0.62, base.y + 0.50, base.y - 2.40, yaw, stone_plinth)
	add_beveled_box(m, base + Vec3{0, 0.49, 0}, {w + 0.74, 0.095, d + 0.74}, yaw, 0.016, plinth_cap)
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			qc := base + rot_y({sx * (w * 0.5 + 0.22), 0.24, sz * (d * 0.5 + 0.22)}, yaw)
			add_chiseled_stone_block(m, qc, {0.32, 0.46, 0.32}, yaw, has_lanterns ? stone_plinth : plinth_cap, false)
		}
	}
	// Dressed limestone string courses on village cottages inside existing plinth footprint
	if !has_lanterns {
		for i in 0 ..< 2 {
			y := 0.165 + f32(i) * 0.185
			ash := Vec4{0.49 + 0.035 * f32(i), 0.475 + 0.03 * f32(i), 0.425 + 0.025 * f32(i), MAT_COBBLE}
			add_beveled_box(m, base + Vec3{0, y, 0}, {w + 0.68, 0.178, d + 0.68}, yaw, 0.012, ash)
		}
	}

	// 2. 2-band damp-base limewash walls with baked under-eave AO + exposed timber framing
	add_damp_limewash_walls(m, base, w, h, d, yaw, plaster, dark_wood, cedar_trim)

	// 3. Corner octagonal drum-stone pillar plinths (zhuchu) + tapered columns + sculpted dougong!
	col_col := has_lanterns ? vermilion_r : dark_wood
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			col_p := base + rot_y({sx * (w * 0.5 - 0.06), 0.52, sz * (d * 0.5 - 0.06)}, yaw)
			out_d := vec3_norm(rot_y({sx, 0, sz}, yaw))
			if has_lanterns {
				add_qing_column_dougong(m, col_p, h - 0.04, yaw, out_d, plinth_cap, col_col, cedar_trim, mineral_acc)
			} else {
				drum_p := [8][2]f32{
					{0.205, -0.06}, {0.22, 0.035}, {0.18, 0.10}, {0.20, 0.175},
					{0.17, 0.225}, {0.15, 0.26}, {0.15, 0.28}, {0.135, 0.28},
				}
				add_lathe(m, col_p, drum_p[:], 12, plinth_cap, true, true)
				sh := max((h - 0.04) - 0.34, 0.6)
				add_cylinder(m, col_p + Vec3{0, 0.26, 0}, 0.135, 0.116, sh, 12, col_col)
				cap := Vec3{col_p.x, col_p.y + 0.26 + sh, col_p.z}
				add_box(m, cap + Vec3{0, 0.04, 0}, {0.32, 0.10, 0.32}, yaw, cedar_trim)
				for tier in 0 ..< 2 {
					ft := f32(tier)
					c := cap + Vec3{0, 0.12 + ft * 0.12, 0} + out_d * (0.08 + ft * 0.10)
					add_box(m, c, {0.46 + ft * 0.20, 0.124, 0.14}, yaw, cedar_trim)
					add_box(m, c + out_d * 0.08, {0.11, 0.124, 0.36 + ft * 0.10}, yaw, mineral_acc)
				}
			}
		}
	}

	if has_lanterns {
		for bi in ([2]f32{-0.22, 0.22}) {
			bp_f := base + rot_y({bi * w, 0.5 + h - 0.28, d * 0.5 + 0.02}, yaw)
			add_arch_dougong(m, bp_f, yaw, 0.92, cedar_trim, mineral_acc)
			bp_b := base + rot_y({bi * w, 0.5 + h - 0.02, -(d * 0.5 + 0.14)}, yaw)
			add_box(m, bp_b, {0.26, 0.18, 0.46}, yaw, cedar_trim)
			add_box(m, bp_b + Vec3{0, 0.09, 0}, {0.40, 0.09, 0.54}, yaw, mineral_acc)
		}
	} else {
		for bi in -1 ..= 1 {
			for sz in ([2]f32{-1.0, 1.0}) {
				bp := base + rot_y({f32(bi) * (w * 0.26), 0.5 + h - 0.02, sz * (d * 0.5 + 0.14)}, yaw)
				add_box(m, bp, {0.22, 0.18, 0.44}, yaw, dark_wood)
				add_box(m, bp + Vec3{0, 0.09, 0}, {0.36, 0.09, 0.52}, yaw, mineral_acc)
			}
		}
	}

	// 4. Two-story Inn sweeping 3D-tiled waist eave skirt & ornate upper veranda gallery!
	if h > 4.5 {
		add_beveled_box(m, base + Vec3{0, 3.33, 0}, {w + 0.42, 0.18, d + 0.42}, yaw, 0.012, dark_wood)

		for sz in ([2]f32{-1.0, 1.0}) {
			e0 := base + rot_y({-(w * 0.5 + 0.56), 3.36, sz * (d * 0.5 + 0.62)}, yaw)
			e1 := base + rot_y({ (w * 0.5 + 0.56), 3.36, sz * (d * 0.5 + 0.62)}, yaw)
			r0 := base + rot_y({-(w * 0.5 + 0.06), 3.74, sz * (d * 0.5 + 0.04)}, yaw)
			r1 := base + rot_y({ (w * 0.5 + 0.06), 3.74, sz * (d * 0.5 + 0.04)}, yaw)
			add_arch_tiled_roof_panel(m, e0, e1, r1, r0, 0.045, 10, tile_roof, ridge_trim, ridge_trim)
		}
		back_x := -porch_x_sign
		{
			e0 := base + rot_y({back_x * (w * 0.5 + 0.58), 3.36, -(d * 0.5 + 0.56)}, yaw)
			e1 := base + rot_y({back_x * (w * 0.5 + 0.58), 3.36,  (d * 0.5 + 0.56)}, yaw)
			r0 := base + rot_y({back_x * (w * 0.5 + 0.04), 3.74, -(d * 0.5 + 0.06)}, yaw)
			r1 := base + rot_y({back_x * (w * 0.5 + 0.04), 3.74,  (d * 0.5 + 0.06)}, yaw)
			add_arch_tiled_roof_panel(m, e0, e1, r1, r0, 0.045, 8, tile_roof, ridge_trim, ridge_trim)
		}

		// Upper wooden veranda gallery deck + turned gourd-shaped balusters + pierced lattice railings!
		bal_x := porch_x_sign * (w * 0.5 + 0.58)
		bal_d := min(d * 0.68, 3.85)
		add_beveled_box(m, base + rot_y({bal_x, 3.36, 0}, yaw), {1.16, 0.14, bal_d}, yaw, 0.010, deck_wood)
		rail_x := porch_x_sign * (w * 0.5 + 1.08)
		add_beveled_box(m, base + rot_y({rail_x, 3.505, 0}, yaw), {0.11, 0.15, bal_d}, yaw, 0.009, dark_wood)
		add_beveled_box(m, base + rot_y({rail_x, 4.18, 0}, yaw), {0.13, 0.095, bal_d + 0.10}, yaw, 0.014, vermilion_r)

		// 11-point turned gourd-shaped Qing veranda baluster profile + pierced vermilion diamond-lattice panels!
		spindle_prof := [11][2]f32{
			{0.044, 0.000}, {0.044, 0.028}, {0.026, 0.080}, {0.049, 0.157},
			{0.052, 0.182}, {0.031, 0.247}, {0.021, 0.295}, {0.039, 0.375},
			{0.036, 0.425}, {0.026, 0.510}, {0.041, 0.5525},
		}
		is_hero_inn := (w == 7.6 && h == 5.8 && d == 6.2 && porch_x_sign < 0)
		for bi in 0 ..< 11 {
			bz := bal_d * (0.09 * f32(bi) - 0.45)
			sp_base := base + rot_y({rail_x, 3.58, bz}, yaw)
			add_lathe(m, sp_base, spindle_prof[:], 12, cedar_trim, false, false)
			if bi < 10 && !is_hero_inn {
				dz := bal_d * 0.045
				q := sp_base + rot_y({0, 0, dz}, yaw)
				for side in ([2]f32{-1.0, 1.0}) {
					a := q + rot_y({0, 0.27625, side * (dz - 0.024)}, yaw)
					for dy in ([2]f32{0.008, 0.5445}) {
						add_cylinder_between(m, a, q + Vec3{0, dy, 0}, 0.009, 0.009, 5, vermilion_r, true)
					}
				}
			}
		}
		for sz in ([2]f32{-1.0, 1.0}) {
			ez := sz * (bal_d * 0.5 - 0.04)
			add_beveled_box(m, base + rot_y({bal_x, 4.18, ez}, yaw), {1.10, 0.095, 0.11}, yaw, 0.010, vermilion_r)
			add_beveled_box(m, base + rot_y({bal_x, 3.54, ez}, yaw), {1.06, 0.08, 0.10}, yaw, 0.008, dark_wood)
			add_beveled_box(m, base + rot_y({rail_x, 3.88, ez}, yaw), {0.15, 0.78, 0.15}, yaw, 0.012, dark_wood)
			add_lotus_finial_sculpted(m, base + rot_y({rail_x, 4.27, ez}, yaw), 0.36, yaw, brass, brass)
			for ri in 0 ..< 3 {
				rx := porch_x_sign * (w * 0.5 + 0.30 + f32(ri) * 0.25)
				add_lathe(m, base + rot_y({rx, 3.58, ez}, yaw), spindle_prof[:], 12, cedar_trim, false, false)
			}

			add_box(m, base + rot_y({bal_x, 6.22, sz * (bal_d * 0.46)}, yaw), {1.18, 0.12, 0.13}, yaw, dark_wood)
			sc_z := sz * (bal_d * 0.33)
			add_beveled_box(m, base + rot_y({rail_x, 5.52, sc_z}, yaw), {0.075, 0.06, 1.02}, yaw, 0.006, vermilion_r)
			add_beveled_box(m, base + rot_y({rail_x, 6.10, sc_z}, yaw), {0.075, 0.06, 1.02}, yaw, 0.006, vermilion_r)
			for su in ([3]f32{-0.48, 0.0, 0.48}) {
				add_box(m, base + rot_y({rail_x, 5.81, sc_z + su}, yaw), {0.070, 0.62, 0.05}, yaw, dark_wood)
			}
			for di in 0 ..< 4 {
				cz := sc_z - 0.36 + f32(di) * 0.24
				cy: f32 = 5.81
				p_t := base + rot_y({rail_x, cy + 0.24, cz}, yaw)
				p_b := base + rot_y({rail_x, cy - 0.24, cz}, yaw)
				p_l := base + rot_y({rail_x, cy, cz - 0.11}, yaw)
				p_r := base + rot_y({rail_x, cy, cz + 0.11}, yaw)
				add_cylinder_between(m, p_t, p_r, 0.012, 0.012, 6, cedar_trim, false)
				add_cylinder_between(m, p_r, p_b, 0.012, 0.012, 6, cedar_trim, false)
				add_cylinder_between(m, p_b, p_l, 0.012, 0.012, 6, cedar_trim, false)
				add_cylinder_between(m, p_l, p_t, 0.012, 0.012, 6, cedar_trim, false)
			}
			add_arch_hanging_lantern(m, base + rot_y({rail_x, 6.08, sz * 0.60}, yaw), 0.26, 0.19, yaw, dark_wood, brass, lantern_em, cinnabar)
		}
		add_box(m, base + rot_y({rail_x, 6.16, 0}, yaw), {0.14, 0.14, bal_d}, yaw, dark_wood)

		// Smooth 24-sided cedar balcony tea table + celadon teapot overlooking the Village Square!
		bt := base + rot_y({porch_x_sign * (w * 0.5 + 0.64), 3.43, 0.16}, yaw)
		tb_prof := [6][2]f32{{0.17, 0.0}, {0.16, 0.04}, {0.055, 0.12}, {0.050, 0.64}, {0.22, 0.74}, {0.23, 0.78}}
		add_lathe(m, bt, tb_prof[:], 24, cedar_trim, true, true)
		pot_prof := [6][2]f32{{0.055, 0.0}, {0.095, 0.045}, {0.105, 0.095}, {0.068, 0.15}, {0.072, 0.168}, {0.016, 0.195}}
		add_lathe(m, bt + Vec3{0, 0.78, 0}, pot_prof[:], 24, celadon, true, true)

		// Pass-3 Cloud & Pine Inn Upper Veranda Life: rolled bamboo blinds, fanned silk tassels,
		// carved 8-petal lotus post collars & glazed celadon rice-wine jar!
		if w == 7.6 && h == 5.8 && d == 6.2 && porch_x_sign < 0 {
			bamboo := Vec4{0.68, 0.48, 0.24, MAT_WOOD}
			honey  := Vec4{0.79, 0.60, 0.32, MAT_WOOD}
			silk   := Vec4{0.68, 0.035, 0.045, MAT_MATTE}
			knot   := Vec4{0.87, 0.17, 0.085, MAT_MATTE}
			BP :: proc(base: Vec3, yaw, x, y, z: f32) -> Vec3 { return base + rot_y({x, y, z}, yaw) }

			// Rolled bamboo veranda blinds behind existing diamond lattice
			for sz in ([2]f32{-1.0, 1.0}) {
				zc := sz * 1.2705
				for i in 0 ..< 7 {
					x := -4.790 + 0.007 * f32(i % 2)
					y := 6.077 - 0.026 * f32(i)
					add_cylinder_between(m, BP(base, yaw, x, y, zc - 0.473), BP(base, yaw, x, y, zc + 0.473), 0.0135, 0.0135, 8, (i % 2 == 0) ? bamboo : honey, true)
				}
				add_cylinder_between(m, BP(base, yaw, -4.765, 5.865, zc - 0.487), BP(base, yaw, -4.765, 5.865, zc + 0.487), 0.053, 0.053, 24, bamboo, true)
				for kk in ([2]f32{-0.306, 0.306}) {
					add_cylinder_between(m, BP(base, yaw, -4.765, 5.865, zc + kk - 0.012), BP(base, yaw, -4.765, 5.865, zc + kk + 0.012), 0.056, 0.056, 24, cedar_trim, true)
				}

				// 12 individual fanned crimson silk tassel strands on balcony lanterns
				for j in 0 ..< 12 {
					a := math.TAU * f32(j) / 12.0
					ca, sa := math.cos(a), math.sin(a)
					tA := BP(base, yaw, -4.88 + 0.014 * ca, 5.291, sz * 0.60 + 0.014 * sa)
					tB := BP(base, yaw, -4.88 + 0.038 * ca, 5.139 - 0.006 * f32(j % 3), sz * 0.60 + 0.038 * sa)
					add_cylinder_between(m, tA, tB, 0.0042, 0.0024, 6, (j % 4 == 0) ? knot : silk, true)
				}

				// Carved 8-petal lotus cedar collar wrapping both veranda corner newel posts
				O := BP(base, yaw, -4.88, 3.875, sz * 1.885)
				LN :: 32
				l_prof := [7][3]f32{
					{0.073, 0.000, 0.000}, {0.088, 0.014, 0.002}, {0.092, 0.032, 0.005},
					{0.086, 0.062, 0.009}, {0.083, 0.091, 0.012}, {0.080, 0.113, 0.006}, {0.073, 0.125, 0.000},
				}
				lq: [7][LN]Vec3
				for ri in 0 ..< 7 {
					for j in 0 ..< LN {
						a := math.TAU * f32(j) / f32(LN)
						R := l_prof[ri][0] + l_prof[ri][2] * (0.5 + 0.5 * math.cos(8.0 * a))
						lq[ri][j] = O + rot_y({R * math.cos(a), l_prof[ri][1], R * math.sin(a)}, yaw)
					}
				}
				l_off := u32(len(m.verts))
				for ri in 0 ..< 7 {
					lc := (ri >= 2 && ri <= 4) ? vermilion_r : cedar_trim
					r0, r1 := max(ri - 1, 0), min(ri + 1, 6)
					for j in 0 ..< LN {
						jp, jn := (j + LN - 1) % LN, (j + 1) % LN
						n_raw := vec3_cross(lq[r1][j] - lq[r0][j], lq[ri][jn] - lq[ri][jp])
						out_ref := lq[ri][j] - (O + Vec3{0, l_prof[ri][1], 0})
						if mesh_dot(n_raw, out_ref) < 0 { n_raw = -n_raw }
						n := vec3_norm(n_raw)
						append(&m.verts, Vertex3D{lq[ri][j], n, lc, {f32(j) / f32(LN), f32(ri) / 6.0}})
					}
				}
				for ri in 0 ..< 6 {
					row0 := l_off + u32(ri * LN)
					row1 := l_off + u32((ri + 1) * LN)
					for j in 0 ..< LN {
						jn := (j + 1) % LN
						ia, ib, ic, id := row0 + u32(j), row0 + u32(jn), row1 + u32(jn), row1 + u32(j)
						if mesh_dot(vec3_cross(m.verts[id].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), m.verts[ia].normal + m.verts[id].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						} else {
							append(&m.indices, ia, ic, id, ia, ib, ic)
						}
					}
				}
			}

			// Tall 32-sided glazed celadon wine jar + cedar stopper resting beside the balcony tea table!
			J := BP(base, yaw, -4.435, 3.43, -0.375)
			jar_prof := [14][2]f32{
				{0.083, 0.000}, {0.091, 0.012}, {0.089, 0.026}, {0.112, 0.055}, {0.137, 0.112},
				{0.149, 0.185}, {0.145, 0.239}, {0.126, 0.281}, {0.089, 0.315}, {0.061, 0.329},
				{0.058, 0.351}, {0.069, 0.358}, {0.070, 0.373}, {0.064, 0.380},
			}
			add_lathe(m, J, jar_prof[:], 32, celadon, true, true)
			seal_prof := [4][2]f32{{0.049, 0.378}, {0.052, 0.385}, {0.048, 0.397}, {0.039, 0.401}}
			add_lathe(m, J, seal_prof[:], 16, cedar_trim, false, true)

			// Pass-4 Zenith Inn Upper Veranda: curved meirenkao ice-ray (binglie) balustrades,
			// 24-reed rolled bamboo blinds with red silk cord knots & 10 glowing miniature bay lanterns!
			{
				paper_l := Vec4{1.00, 0.58, 0.23, MAT_EMISSIVE}
				rim_l   := Vec4{0.43, 0.105, 0.045, MAT_WOOD}
				F_mk :: proc(base: Vec3, yaw, zc, u, t: f32) -> Vec3 {
					return base + rot_y({-4.88 - 0.118 * math.sin(math.PI * t), 3.58 + 0.5525 * t, zc + 0.142 * u}, yaw)
				}

				// 1. Curved outward-bowed meirenkao balustrades & pierced asymmetrical binglie ice-ray lattice
				for bi in 0 ..< 10 {
					zc := -1.55925 + 0.3465 * f32(bi)
					par := f32(1 - 2 * (bi % 2))

					// Bowed side stiles
					for u_s in ([2]f32{-1.0, 1.0}) {
						st_p: [17]Vec3
						st_r: [17]f32
						for j in 0 ..= 16 {
							tt := f32(j) / 16.0
							st_p[j] = F_mk(base, yaw, zc, u_s, tt)
							st_r[j] = 0.012 + 0.004 * math.sin(math.PI * tt)
						}
						add_tube_path(m, st_p[:], st_r[:], 8, cedar_trim, true)
					}
					// Bowed horizontal lumbar rails
					for t_r in ([2]f32{0.28, 0.72}) {
						add_cylinder_between(m, F_mk(base, yaw, zc, -1.0, t_r), F_mk(base, yaw, zc, 1.0, t_r), 0.010, 0.010, 8, vermilion_r, true)
					}
					// Pierced binglie (cracked-ice) asymmetrical lattice network
					kA := Vec2{-0.31 * par, 0.28}
					kB := Vec2{ 0.22 * par, 0.51}
					kC := Vec2{-0.14 * par, 0.72}
					edges := [8][2]Vec2{
						{kA, kB}, {kB, kC},
						{kA, {-0.76 * par, 0.0}}, {kA, { 0.57 * par, 0.0}},
						{kB, { 1.00 * par, 0.39}}, {kB, {-1.00 * par, 0.61}},
						{kC, { 0.69 * par, 1.0}}, {kC, {-0.58 * par, 1.0}},
					}
					for ed, ei in edges {
						ep: [7]Vec3
						er: [7]f32
						for j in 0 ..= 6 {
							ft := f32(j) / 6.0
							ep[j] = F_mk(base, yaw, zc, lerp_f32(ed[0].x, ed[1].x, ft), lerp_f32(ed[0].y, ed[1].y, ft))
							er[j] = 0.0068
						}
						add_tube_path(m, ep[:], er[:], 6, (ei % 2 == 0) ? cedar_trim : vermilion_r, true)
					}
					for kn in ([3]Vec2{kA, kB, kC}) {
						add_sphere(m, F_mk(base, yaw, zc, kn.x, kn.y), 0.011, 4, 8, brass)
					}
				}
				// Continuous curved crest rail inset into corner newels
				add_cylinder_between(m, BP(base, yaw, -4.944, 4.202, -1.79), BP(base, yaw, -4.944, 4.202, 1.79), 0.023, 0.023, 16, cedar_trim, true)

				// 2. 24-reed rolled bamboo veranda blinds with red silk bindings, knots & twin hanging tails
				for sz in ([2]f32{-1.0, 1.0}) {
					zc := sz * 1.2705
					for j in 0 ..< 24 {
						a := math.TAU * f32(j) / 24.0
						rx := -4.765 + 0.052 * math.cos(a)
						ry :=  5.865 + 0.052 * math.sin(a)
						add_cylinder_between(m, BP(base, yaw, rx, ry, zc - 0.484), BP(base, yaw, rx, ry, zc + 0.484), 0.0048, 0.0048, 6, (j % 3 == 0) ? honey : bamboo, true)
					}
					for kk in ([2]f32{-0.306, 0.306}) {
						zk := zc + kk
						add_cylinder_between(m, BP(base, yaw, -4.765, 5.865, zk - 0.0095), BP(base, yaw, -4.765, 5.865, zk + 0.0095), 0.059, 0.059, 24, silk, true)
						add_sphere(m, BP(base, yaw, -4.825, 5.865, zk), 0.014, 5, 10, knot)
						for q in ([2]f32{-1.0, 1.0}) {
							tp: [9]Vec3
							tr: [9]f32
							for ti in 0 ..= 8 {
								ft := f32(ti) / 8.0
								tp[ti] = BP(base, yaw, -4.825 - 0.009 * math.sin(math.PI * ft), 5.865 - 0.113 * ft, zk + q * 0.023 * ft)
								tr[ti] = 0.004
							}
							add_tube_path(m, tp[:], tr[:], 6, silk, true)
						}
					}
				}

				// 3. Continuous lantern header beam + 10 miniature glowing bay lanterns (routing cleanly around large lanterns!)
				add_box(m, BP(base, yaw, -4.88, 5.505, 0), {0.055, 0.045, 3.52}, yaw, dark_wood)
				mini_prof := [7][2]f32{
					{0.039, 0.000}, {0.058, 0.018}, {0.076, 0.050}, {0.080, 0.090},
					{0.076, 0.130}, {0.058, 0.162}, {0.039, 0.180},
				}
				for bi in 0 ..< 10 {
					zc := -1.55925 + 0.3465 * f32(bi)
					cord_x: f32 = (abs(abs(zc) - 0.60) < 0.22) ? -5.105 : -4.986
					hook_p := BP(base, yaw, cord_x, 5.505, zc)
					add_cylinder_between(m, BP(base, yaw, -4.88, 5.505, zc), hook_p, 0.012, 0.012, 8, cedar_trim, true)
					add_cylinder_between(m, hook_p, BP(base, yaw, cord_x, 5.025, zc), 0.0038, 0.0038, 6, silk, true)
					add_lathe(m, BP(base, yaw, cord_x, 4.825, zc), mini_prof[:], 16, paper_l, true, true)
					add_cylinder(m, BP(base, yaw, cord_x, 4.801, zc), 0.044, 0.044, 0.024, 12, rim_l)
					add_cylinder(m, BP(base, yaw, cord_x, 5.001, zc), 0.044, 0.044, 0.024, 12, rim_l)
					add_cylinder_between(m, BP(base, yaw, cord_x, 4.813, zc), BP(base, yaw, cord_x, 4.734, zc), 0.004, 0.004, 6, silk, true)
				}
			}
		}
	}

	// 5. Recessed glowing amber 3D ogee-lattice windows with floral spandrels & beveled shutters
	is_hero_inn_win := (w == 7.6 && h == 5.8 && d == 6.2 && porch_x_sign < 0)
	for wx in ([2]f32{-w * 0.25, w * 0.25}) {
		add_chuangge_window(m, base, {wx, 1.92,  d * 0.5}, 1.24, 1.14, yaw, 0.0,     dark_wood, win_col, true)
		add_chuangge_window(m, base, {wx, 1.92, -d * 0.5}, 1.24, 1.14, yaw, math.PI, dark_wood, win_col, has_lanterns)
		if is_hero_inn_win {
			s2_add_inn_window_trim(m, base + rot_y({wx, 1.92,  d * 0.5}, yaw), yaw,           1.24, 1.14)
			s2_add_inn_window_trim(m, base + rot_y({wx, 1.92, -d * 0.5}, yaw), yaw + math.PI, 1.24, 1.14)
		}
		if h > 4.5 {
			add_chuangge_window(m, base, {wx, 4.70,  d * 0.5}, 1.15, 1.00, yaw, 0.0,     dark_wood, win_col, false)
			add_chuangge_window(m, base, {wx, 4.70, -d * 0.5}, 1.15, 1.00, yaw, math.PI, dark_wood, win_col, false)
			if is_hero_inn_win {
				s2_add_inn_window_trim(m, base + rot_y({wx, 4.70,  d * 0.5}, yaw), yaw,           1.15, 1.00)
				s2_add_inn_window_trim(m, base + rot_y({wx, 4.70, -d * 0.5}, yaw), yaw + math.PI, 1.15, 1.00)
			}
		}
	}
	if h > 4.5 {
		front_yaw: f32 = (porch_x_sign > 0) ? math.PI * 0.5 : -math.PI * 0.5
		add_chuangge_window(m, base, {porch_x_sign * (w * 0.5), 4.72, 0}, 1.28, 1.12, yaw, front_yaw, dark_wood, win_col, false)
		if is_hero_inn_win {
			s2_add_inn_window_trim(m, base + rot_y({porch_x_sign * (w * 0.5), 4.72, 0}, yaw), yaw + front_yaw, 1.28, 1.12)
		}
	}

	// 6. PR #3 & PR #11 grounded front porch deck, stone sub-skirt, beveled granite entry steps & carved pushou door!
	px_edge := porch_x_sign * (w * 0.5 + 0.55)
	porch_d := min(d * 0.62, 3.4)
	add_beveled_box(m, base + rot_y({px_edge, 0.26, 0}, yaw), {1.15, 0.44, porch_d}, yaw, 0.010, deck_wood)
	porch_world_c := base + rot_y({px_edge, 0, 0}, yaw)
	add_grounded_box(m, porch_world_c, 1.12, porch_d - 0.04, base.y + 0.04, base.y - 2.16, yaw, stone_plinth)

	door_yaw: f32 = (porch_x_sign > 0) ? math.PI * 0.5 : -math.PI * 0.5
	add_qing_carved_door(m, base, {porch_x_sign * (w * 0.5), 1.48, 0}, 1.14, 1.90, yaw, door_yaw, has_lanterns, dark_wood, has_lanterns ? vermilion_r : cedar_trim, plinth_cap, win_col)

	use_worn_steps := (w == 7.6) || !has_lanterns
	for s in 0 ..< 3 {
		step_x := porch_x_sign * (w * 0.5 + 1.24 + f32(s) * 0.30)
		step_y := 0.38 - f32(s) * 0.13
		step_c := base + rot_y({step_x, 0, 0}, yaw)
		if use_worn_steps {
			add_grounded_box(m, step_c, 0.32, 1.85, base.y + step_y - 0.035, base.y - 1.40, yaw, stone_plinth)
			add_worn_tread(m, base + rot_y({step_x, step_y - 0.022, 0}, yaw), yaw, porch_x_sign, plinth_cap, stone_plinth, s == 2)
		} else {
			add_grounded_box(m, step_c, 0.32, 1.85, base.y + step_y - 0.035, base.y - 1.40, yaw, has_lanterns ? stone_plinth : deck_wood)
			add_beveled_box(m, base + rot_y({step_x, step_y - 0.022, 0}, yaw), {0.34, 0.055, 1.89}, yaw, 0.014, has_lanterns ? plinth_cap : deck_wood)
		}
	}
	for sz in ([2]f32{-1.0, 1.0}) {
		pz := sz * (porch_d * 0.5 - 0.14)
		pcol := base + rot_y({porch_x_sign * (w * 0.5 + 1.00), 0.46, pz}, yaw)
		add_cylinder(m, pcol, 0.16, 0.125, 0.18, 12, plinth_cap)
		add_cylinder(m, pcol + Vec3{0, 0.16, 0}, 0.098, 0.086, 2.34, 14, has_lanterns ? vermilion_r : dark_wood)
		add_beveled_box(m, base + rot_y({porch_x_sign * (w * 0.5 + 0.55), 0.92, pz}, yaw), {0.95, 0.09, 0.10}, yaw, 0.008, dark_wood)
	}
	{
		pe0 := base + rot_y({porch_x_sign * (w * 0.5 + 1.44), 2.86, -(porch_d * 0.5 + 0.28)}, yaw)
		pe1 := base + rot_y({porch_x_sign * (w * 0.5 + 1.44), 2.86,  (porch_d * 0.5 + 0.28)}, yaw)
		pr0 := base + rot_y({porch_x_sign * (w * 0.5 + 0.02), 3.16, -(porch_d * 0.5 + 0.22)}, yaw)
		pr1 := base + rot_y({porch_x_sign * (w * 0.5 + 0.02), 3.16,  (porch_d * 0.5 + 0.22)}, yaw)
		add_arch_tiled_roof_panel(m, pe0, pe1, pr1, pr0, 0.04, has_lanterns ? 8 : 5, tile_roof, ridge_trim, ridge_trim)
	}

	// Pass-4 Zenith Shared Architecture Craft: pierced wooden gualuo arch under porch eave
	// & Sichuan chuan-dou dark-cedar timber wall framing on blank rear/side facades!
	z2_add_carved_gualuo_fretwork(m, base + rot_y({porch_x_sign * (w * 0.5 + 1.00), 2.82, 0}, yaw), door_yaw, porch_d - 0.46)
	{
		back_x := -porch_x_sign
		yaw_back := yaw + (back_x > 0 ? math.PI * 0.5 : -math.PI * 0.5)
		if h > 4.5 {
			z2_add_chuan_dou_frame(m, base + rot_y({back_x * (w * 0.5 + 0.02), 0.50, 0}, yaw), yaw_back, d - 0.32, 2.74, 3)
			z2_add_chuan_dou_frame(m, base + rot_y({back_x * (w * 0.5 + 0.02), 3.42, 0}, yaw), yaw_back, d - 0.32, h - 3.06, 3)
		} else {
			z2_add_chuan_dou_frame(m, base + rot_y({back_x * (w * 0.5 + 0.02), 0.50, 0}, yaw), yaw_back, d - 0.32, h - 0.14, 3)
		}
		if !has_lanterns && h < 3.5 {
			z2_add_chuan_dou_frame(m, base + rot_y({0, 0.50,  d * 0.5 + 0.02}, yaw), yaw,           w - 0.32, h - 0.14, 2)
			z2_add_chuan_dou_frame(m, base + rot_y({0, 0.50, -d * 0.5 - 0.02}, yaw), yaw + math.PI, w - 0.32, h - 0.14, 2)
		}
	}

	// Pass-4 Zenith Village Cottages Lived-In Craft (Agent 042):
	// granite door threshold (menkan), hollow ceramic rain spouts, firewood stack, pickle crocks & drying rack!
	if !has_lanterns && h < 3.5 {
		s_c := porch_x_sign
		a_c := w * 0.5
		b_c := d * 0.5
		p_c := porch_d * 0.5
		PC :: proc(base: Vec3, yaw, s, a, u, y, z: f32) -> Vec3 { return base + rot_y({s * (a + u), y, z}, yaw) }
		SC :: proc(base: Vec3, yaw, b, x, y, v: f32) -> Vec3 { return base + rot_y({x, y, -(b + v)}, yaw) }

		// 1. Beveled granite doorway threshold (menkan) + raised end cheeks
		men_col := Vec4{0.52, 0.50, 0.445, MAT_COBBLE}
		add_beveled_box(m, PC(base, yaw, s_c, a_c, 0.235, 0.555, 0), {0.225, 0.052, 1.30}, yaw, 0.009, men_col)
		for zc in ([2]f32{-0.607, 0.607}) {
			add_beveled_box(m, PC(base, yaw, s_c, a_c, 0.235, 0.558, zc), {0.228, 0.058, 0.068}, yaw, 0.009, men_col)
		}

		// 2. Twin hollow ceramic rainwater elbow spouts projecting from porch eaves (24 sectors x 16 spans)
		sp_out := Vec4{0.190, 0.300, 0.285, MAT_ROOF}
		sp_in  := Vec4{0.095, 0.120, 0.115, MAT_ROOF}
		for q in ([2]f32{-1.0, 1.0}) {
			SP_N :: 16
			SP_S :: 24
			o_pts: [SP_N + 1][SP_S]Vec3
			i_pts: [SP_N + 1][SP_S]Vec3
			c_pts: [SP_N + 1]Vec3
			t_arr: [SP_N + 1]Vec3
			for ii in 0 ..= SP_N {
				t := f32(ii) / f32(SP_N)
				c_pts[ii] = PC(base, yaw, s_c, a_c, 1.395 + 0.045 * t, 2.857 - 0.145 * t * t, q * (p_c + 0.245 + 0.185 * t))
			}
			for ii in 0 ..= SP_N {
				t := f32(ii) / f32(SP_N)
				dp := c_pts[min(ii + 1, SP_N)] - c_pts[max(ii - 1, 0)]
				T := vec3_norm(dp)
				t_arr[ii] = T
				U := vec3_norm(vec3_cross(T, {0, 1, 0}))
				V := vec3_cross(T, U)
				ro := 0.047 + 0.006 * t * t
				ri := ro - 0.011
				for jj in 0 ..< SP_S {
					th := math.TAU * f32(jj) / f32(SP_S)
					rn := U * math.cos(th) + V * math.sin(th)
					o_pts[ii][jj] = c_pts[ii] + rn * ro
					i_pts[ii][jj] = c_pts[ii] + rn * ri
				}
			}
			for ii in 0 ..< SP_N {
				cm := (c_pts[ii] + c_pts[ii + 1]) * 0.5
				for jj in 0 ..< SP_S {
					jn := (jj + 1) % SP_S
					oa, ob, oc, od := o_pts[ii][jj], o_pts[ii][jn], o_pts[ii + 1][jn], o_pts[ii + 1][jj]
					out_n := vec3_norm((oa + ob + oc + od) * 0.25 - cm)
					z2_emit_quad_flat(m, oa, ob, oc, od, out_n, sp_out)
					ia, ib, ic, id := i_pts[ii][jj], i_pts[ii + 1][jj], i_pts[ii + 1][jn], i_pts[ii][jn]
					z2_emit_quad_flat(m, ia, ib, ic, id, -out_n, sp_in)
				}
			}
			for jj in 0 ..< SP_S {
				jn := (jj + 1) % SP_S
				z2_emit_quad_flat(m, i_pts[0][jj], o_pts[0][jj], o_pts[0][jn], i_pts[0][jn], -t_arr[0], sp_out)
				z2_emit_quad_flat(m, o_pts[SP_N][jj], i_pts[SP_N][jj], i_pts[SP_N][jn], o_pts[SP_N][jn], t_arr[SP_N], sp_out)
			}
		}

		// 3. 3-course stacked hexagonal firewood pile under the dry -Z side eave (33 billets on plinth cap!)
		bark_fw := Vec4{0.265, 0.155, 0.085, MAT_WOOD}
		end_fw  := Vec4{0.640, 0.435, 0.245, MAT_WOOD}
		n_side_out := rot_y({0, 0, -1}, yaw)
		for k in 0 ..< 3 {
			cnt := 12 - k
			for j in 0 ..< cnt {
				bx := 0.105 * (f32(j) - 0.5 * f32(cnt - 1))
				by := 0.5825 + 0.090 * f32(k)
				gain: f32 = ((j + k) % 2 == 0) ? 0.93 : 1.0
				bc := Vec4{bark_fw.x * gain, bark_fw.y * gain, bark_fw.z * gain, MAT_WOOD}
				ec := Vec4{end_fw.x * gain, end_fw.y * gain, end_fw.z * gain, MAT_WOOD}
				c_lo := SC(base, yaw, b_c, bx, by, 0.063)
				c_hi := SC(base, yaw, b_c, bx, by, 0.329)
				r_lo, r_hi: [6]Vec3
				for s_i in 0 ..< 6 {
					th := math.TAU * f32(s_i) / 6.0
					dx := 0.052 * math.cos(th)
					dy := 0.052 * math.sin(th)
					r_lo[s_i] = SC(base, yaw, b_c, bx + dx, by + dy, 0.063)
					r_hi[s_i] = SC(base, yaw, b_c, bx + dx, by + dy, 0.329)
				}
				cm := (c_lo + c_hi) * 0.5
				for s_i in 0 ..< 6 {
					sn := (s_i + 1) % 6
					qa, qb, qc, qd := r_lo[s_i], r_lo[sn], r_hi[sn], r_hi[s_i]
					z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), bc)
					z2_emit_tri_flat(m, c_lo, r_lo[sn], r_lo[s_i], -n_side_out, ec)
					z2_emit_tri_flat(m, c_hi, r_hi[s_i], r_hi[sn],  n_side_out, ec)
				}
			}
		}

		// 4. Twin glazed terracotta pickle crocks with woven-straw lids resting beside firewood
		crock_col := Vec4{0.520, 0.225, 0.125, MAT_MATTE}
		lip_col   := Vec4{0.330, 0.135, 0.075, MAT_GLAZED}
		straw_lid := Vec4{0.720, 0.565, 0.290, MAT_BAMBOO}
		cr_base := [8][2]f32{
			{0.081, 0.000}, {0.095, 0.014}, {0.121, 0.110}, {0.124, 0.190},
			{0.102, 0.245}, {0.078, 0.260}, {0.087, 0.275}, {0.087, 0.289},
		}
		ld_base := [4][2]f32{{0.097, 0.286}, {0.101, 0.298}, {0.081, 0.315}, {0.021, 0.335}}
		for ci in 0 ..< 2 {
			sc_k: f32 = (ci == 0) ? 1.0 : 0.84
			cp := SC(base, yaw, b_c, 0.94 + 0.285 * f32(ci), 0.537, 0.19)
			cr_b: [6][2]f32
			cr_l: [3][2]f32
			ld_s: [4][2]f32
			for k in 0 ..< 6 { cr_b[k] = {cr_base[k][0] * sc_k, cr_base[k][1] * sc_k} }
			for k in 0 ..< 3 { cr_l[k] = {cr_base[k + 5][0] * sc_k, cr_base[k + 5][1] * sc_k} }
			for k in 0 ..< 4 { ld_s[k] = {ld_base[k][0] * sc_k, ld_base[k][1] * sc_k} }
			add_lathe(m, cp, cr_b[:], 24, crock_col, true, false)
			add_lathe(m, cp, cr_l[:], 24, lip_col, false, false)
			add_lathe(m, cp, ld_s[:], 24, straw_lid, true, true)
		}

		// 5. Hanging side-eave bamboo drying rack (cleanly above -Z windows beneath the eave!)
		rk_y := max(h - 0.52, f32(2.62))
		bam_rk := Vec4{0.59, 0.46, 0.225, MAT_BAMBOO}
		for hx in ([2]f32{-1.79, -0.86}) {
			add_cylinder_between(m, SC(base, yaw, b_c, hx, h + 0.45, -0.025), SC(base, yaw, b_c, hx, h + 0.45, 0.270), 0.032, 0.032, 10, cedar_trim, true)
			add_cylinder_between(m, SC(base, yaw, b_c, hx, rk_y - 0.01, 0.245), SC(base, yaw, b_c, hx, h + 0.48, 0.245), 0.019, 0.019, 10, cedar_trim, true)
			add_cylinder_between(m, SC(base, yaw, b_c, hx, rk_y - 0.024, 0.062), SC(base, yaw, b_c, hx, rk_y - 0.024, 0.268), 0.015, 0.015, 10, cedar_trim, true)
		}
		for rj in 0 ..< 5 {
			rv := 0.085 + 0.040 * f32(rj)
			add_cylinder_between(m, SC(base, yaw, b_c, -1.84, rk_y, rv), SC(base, yaw, b_c, -0.81, rk_y, rv), 0.014, 0.014, 12, bam_rk, true)
		}

		// 6. Pass-5 Singularity: Cottage suspended carved zhaopai signboard, tiled-eave lean-to firewood shed,
		//    earthenware rain-catch jar w/ bamboo dipper & hanging shingled straw rain-cape (suoyi)!
		add_zhaopai_signboard(m, PC(base, yaw, s_c, a_c, 1.24, 2.610, 0), yaw, s_c, 0.46, false)
		s2_add_firewood_shed_and_suoyi(
			m,
			SC(base, yaw, b_c, 0, 0.5375, 0),
			rot_y({1, 0, 0}, yaw),
			rot_y({0, 0, -1}, yaw),
			1.0,
			PC(base, yaw, s_c, a_c, 0.035, 2.215, -1.66),
			rot_y({s_c, 0, 0}, yaw),
			rot_y({0, 0, 1}, yaw),
			false,
		)
	}

	// 7. Sweeping curved concave 3D-tiled Mid-Qing main roof with feiyan, dishui, chuilian fretwork, chiwen & 5 zoushou!
	roof_rise := clamp(d * 0.34, f32(1.45), f32(2.15))
	add_qing_curved_roof(
		m,
		base + Vec3{0, 0.5 + h + 0.04, 0},
		yaw,
		w * 0.5 + 0.88,
		d * 0.5 + 0.88,
		roof_rise,
		tile_roof,
		ridge_trim,
		dark_wood,
		has_lanterns,
		true,
		has_lanterns,
	)

	// Low curved Qing tiled smoke-vent chimneys (yancong) atop the 3 neighboring village cottages
	if !has_lanterns {
		yc_o := base + Vec3{0, h + 0.54, 0}
		yc_hw := w * 0.5 + 0.88
		yc_hd := d * 0.5 + 0.88
		if abs(base.x - 12.0) < 0.5 {
			add_yancong(m, qing_roof_pt(yc_o, yaw, yc_hw, yc_hd, roof_rise, 0.34, 0.46, 0.34, -1.0), yaw, 0.86)
		} else if abs(base.x + 11.0) < 0.5 {
			add_yancong(m, qing_roof_pt(yc_o, yaw, yc_hw, yc_hd, roof_rise, 0.34, -0.48, 0.38, 1.0), yaw, 0.80)
		} else if abs(base.x - 16.5) < 0.5 {
			add_yancong(m, qing_roof_pt(yc_o, yaw, yc_hw, yc_hd, roof_rise, 0.34, 0.44, 0.36, -1.0), yaw, 0.76)
		}
	}

	if has_lanterns {
		for lx in ([2]f32{-w * 0.35, w * 0.35}) {
			add_arch_hanging_lantern(m, base + rot_y({lx, 0.5 + h + 0.06,  d * 0.5 + 0.64}, yaw), 0.24, 0.22, yaw, dark_wood, brass, lantern_em, cinnabar)
			if h <= 4.5 {
				add_arch_hanging_lantern(m, base + rot_y({lx, 0.5 + h + 0.06, -d * 0.5 - 0.64}, yaw), 0.24, 0.22, yaw, dark_wood, brass, lantern_em, cinnabar)
			}
		}
		for sz in ([2]f32{-1.0, 1.0}) {
			add_arch_hanging_lantern(m, base + rot_y({porch_x_sign * (w * 0.5 + 1.12), 2.86, sz * 1.14}, yaw), 0.20, 0.19, yaw, dark_wood, brass, lantern_em, cinnabar)
		}
		banner := rot_y({porch_x_sign * (w * 0.5 + 1.38), 2.22, -porch_d * 0.42}, yaw)
		bc := base + banner
		add_cylinder_between(m, bc + rot_y({0, 0.68, -0.34}, yaw), bc + rot_y({0, 0.68, 0.34}, yaw), 0.024, 0.024, 8, dark_wood, true)
		for sz in ([2]f32{-0.35, 0.35}) {
			add_sphere(m, bc + rot_y({0, 0.68, sz}, yaw), 0.032, 5, 8, brass)
		}
		add_box(m, bc, {0.045, 1.32, 0.54}, yaw, cinnabar)
		add_box(m, bc + Vec3{0, -0.66, 0}, {0.06, 0.045, 0.58}, yaw, brass)
	}
}


// Lower sweeping 4-sided upturned 3D-tiled roof skirt for double-tier pavilions with fanned corner rafters (feiyan),
// stepped dishui drip-tiles, pierced hanging lotus fretwork (chuilian) & 3 tiered zoushou beasts!
@(private)
add_pavilion_skirt_roof :: proc(
	m: ^Mesh_Data,
	eave_origin: Vec3,
	yaw, inner_span, outer_span, rise: f32,
	tile, ridge_trim, dark_wood: Vec4,
) {
	segs :: 8
	rings :: 5
	down := Vec3{0, -0.095, 0}
	tile_deep := Vec4{tile.x * 0.88, tile.y * 0.89, tile.z * 0.91, MAT_ROOF}
	rib_col   := Vec4{min(tile.x * 1.16, 1.0), min(tile.y * 1.16, 1.0), min(tile.z * 1.12, 1.0), MAT_ROOF}
	wadang_gl := Vec4{min(ridge_trim.x * 1.12, 1.0), min(ridge_trim.y * 1.14, 1.0), min(ridge_trim.z * 1.08, 1.0), MAT_GLAZED}

	skirt_pt :: proc(o: Vec3, yaw, r_in, r_out, rise, u, v: f32) -> Vec3 {
		u2 := u * u
		v2 := v * v
		lift := rise * 0.42 * u2 * u2 * v2
		y := rise * (1.0 - 1.38 * v + 0.38 * v2) + lift
		r := lerp_f32(r_in, r_out, v) * (1.0 + 0.05 * u2 * v)
		return o + rot_y({u * r, y, r}, yaw)
	}

	hip_pts: [rings + 1]Vec3
	hip_rad: [rings + 1]f32
	eave_pts: [segs + 1]Vec3
	eave_rad: [segs + 1]f32
	rib_cols :: 7
	rib_r: f32 = 0.036

	for face in 0 ..< 4 {
		fyaw := yaw + f32(face) * (math.PI * 0.5)
		// Shared indexed concave skirt roof panel + soffit grid
		g_pts: [rings + 1][segs + 1]Vec3
		g_nrm: [rings + 1][segs + 1]Vec3
		for j in 0 ..= rings {
			v := f32(j) / f32(rings)
			for i in 0 ..= segs {
				u := -1.0 + 2.0 * f32(i) / f32(segs)
				g_pts[j][i] = skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, u, v)
			}
		}
		top_v := u32(len(m.verts))
		for j in 0 ..= rings {
			j0 := max(j - 1, 0)
			j1 := min(j + 1, rings)
			for i in 0 ..= segs {
				i0 := max(i - 1, 0)
				i1 := min(i + 1, segs)
				du := g_pts[j][i1] - g_pts[j][i0]
				dv := g_pts[j1][i] - g_pts[j0][i]
				n := vec3_norm(vec3_cross(dv, du))
				if n.y < 0 { n = -n }
				g_nrm[j][i] = n
				append(&m.verts, Vertex3D{g_pts[j][i], n, tile_deep, {f32(i) / f32(segs), f32(j) / f32(rings)}})
			}
		}
		bot_v := u32(len(m.verts))
		for j in 0 ..= rings {
			for i in 0 ..= segs {
				append(&m.verts, Vertex3D{g_pts[j][i] + down, -g_nrm[j][i], dark_wood, {0, 0}})
			}
		}
		st := u32(segs + 1)
		for j in 0 ..< rings {
			for i in 0 ..< segs {
				a := u32(j) * st + u32(i)
				b := a + 1
				c := a + st + 1
				d := a + st
				append(&m.indices, top_v + a, top_v + d, top_v + c, top_v + a, top_v + c, top_v + b)
				append(&m.indices, bot_v + a, bot_v + b, bot_v + c, bot_v + a, bot_v + c, bot_v + d)
			}
		}

		// Radially fanned upturned flying corner rafters (feiyan) + scalloped eave purlin!
		add_feiyan_rafters(m, eave_origin, fyaw, outer_span, outer_span, rise, 1.0, dark_wood, true, inner_span)

		for i in 0 ..= segs {
			eave_pts[i] = g_pts[rings][i]
			eave_rad[i] = 0.056
		}
		add_tube_path(m, eave_pts[:], eave_rad[:], 6, ridge_trim, true)
		for i := 1; i < segs - 1; i += 2 {
			mid_e := (eave_pts[i] + eave_pts[i + 1]) * 0.5 - Vec3{0, 0.088, 0}
			add_lotus_fret_drop(m, mid_e, fyaw, 0.118, 0.178, 0.088)
		}

		for j in 0 ..= rings {
			v := f32(j) / f32(rings)
			hip_pts[j] = g_pts[j][0] + Vec3{0, 0.032, 0}
			hip_rad[j] = 0.060 - 0.010 * v
		}
		add_tube_path(m, hip_pts[:], hip_rad[:], 6, ridge_trim, true)

		prev_c: Vec3
		for k in 0 ..< rib_cols {
			uk := -0.86 + 1.72 * f32(k) / f32(rib_cols - 1)
			r_pts: [rings + 1]Vec3
			r_rads: [rings + 1]f32
			for j in 0 ..= rings {
				v := f32(j) / f32(rings)
				r_pts[j] = skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, uk, v) + Vec3{0, rib_r * 0.72, 0}
				r_rads[j] = rib_r * (0.68 + 0.32 * v)
			}
			add_tube_path(m, r_pts[:], r_rads[:], 6, rib_col, true)
			ep := skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, uk, 1.0)
			ep_prev := skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, uk, 0.85)
			ed := vec3_norm(ep - ep_prev)
			add_arch_eave_medallion(m, ep + Vec3{0, 0.010, 0}, ed, {0, 1, 0}, rib_r, ridge_trim, wadang_gl, &prev_c, k)
		}
		for bi in 0 ..< 3 {
			bv := 0.42 + f32(bi) * 0.22
			p0 := skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, -1.0, bv)
			p1 := skirt_pt(eave_origin, fyaw, inner_span, outer_span, rise, -1.0, min(bv + 0.10, 1.0))
			add_zoushou_beast(m, p0 + Vec3{0, 0.065, 0}, vec3_norm(p1 - p0), {0, 1, 0}, 0.58 * (1.04 - 0.07 * f32(bi)), ridge_trim, wadang_gl, bi)
		}
	}
}


// =========================================================================
// 3. STATIC LANDMARKS: ARCHED BRIDGE, VILLAGE, KARST RANGES, PINES & MAPLES
// =========================================================================
build_world_static_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 2650000)
	reserve(&m.indices, 13800000)

	stone_col   := Vec4{0.56, 0.55, 0.49, MAT_COBBLE}
	stone_dark  := Vec4{0.42, 0.42, 0.38, MAT_COBBLE}
	stone_trim  := Vec4{0.64, 0.62, 0.55, MAT_COBBLE}
	stone_hi    := Vec4{0.71, 0.69, 0.60, MAT_COBBLE}
	stone_moss  := Vec4{0.37, 0.44, 0.36, MAT_COBBLE}
	dark_wood   := Vec4{0.23, 0.14, 0.09, MAT_WOOD}
	wood_col    := Vec4{0.42, 0.27, 0.16, MAT_WOOD}
	plaster     := Vec4{0.84, 0.80, 0.70, MAT_MATTE}
	tile_roof   := Vec4{0.19, 0.26, 0.29, MAT_ROOF}
	ridge_trim  := Vec4{0.27, 0.38, 0.39, MAT_ROOF}
	lantern_em  := Vec4{1.00, 0.60, 0.19, MAT_EMISSIVE}
	cinnabar    := Vec4{0.68, 0.17, 0.12, MAT_MATTE}
	cinn_lacq   := Vec4{0.62, 0.16, 0.11, MAT_GLAZED}
	brass_col   := Vec4{0.82, 0.64, 0.26, MAT_GLAZED}
	iron_col    := Vec4{0.16, 0.18, 0.19, MAT_GLAZED}
	bamboo_col  := Vec4{0.74, 0.59, 0.33, MAT_BAMBOO}
	porcelain   := Vec4{0.92, 0.94, 0.91, MAT_GLAZED}
	celadon     := Vec4{0.46, 0.70, 0.62, MAT_GLAZED}
	cobalt      := Vec4{0.16, 0.30, 0.58, MAT_GLAZED}
	moss_col    := Vec4{0.23, 0.41, 0.24, MAT_MATTE}
	tea_green   := Vec4{0.20, 0.46, 0.23, MAT_MATTE}
	puer_col    := Vec4{0.26, 0.16, 0.10, MAT_MATTE}
	parchment   := Vec4{0.87, 0.80, 0.62, MAT_MATTE}
	mineral_acc := Vec4{0.15, 0.34, 0.31, MAT_MATTE}

	// =========================================================================
	// HERO ARCHED STONE BRIDGE ("Jade Moon Crossing") — EXACT DECK MATH LOCKED!
	// =========================================================================
	b_cx, b_rz, b_yaw := bridge_frame()
	b_origin := Vec3{b_cx, 0, b_rz}
	b_pt :: proc(origin: Vec3, yaw, lx, ly, lz: f32) -> Vec3 {
		return origin + rot_y({lx, ly, lz}, yaw)
	}
	half_span: f32 = 5.4
	arch_spring_y: f32 = 0.42
	arch_rise: f32 = 2.18
	arch_y_at :: proc(dz, hs, spring_y, rise: f32) -> f32 {
		t := clamp(dz / hs, -1.0, 1.0)
		return spring_y + (1.0 - t * t) * rise
	}
	// LOCKED EXACT WALKABLE DECK FORMULA (crown = 3.1500m, edge = 2.58046875m):
	deck_y_at :: proc(dz: f32) -> f32 {
		t := clamp(dz / 6.4, -1.0, 1.0)
		return 2.35 + (1.0 - t * t) * 0.80
	}

	// 1. Baked-AO smooth vaulted stone underside (12x22 shared grid) + ashlar spandrel backing + paved roadway deck
	{
		vx_n :: 12
		vz_n :: 22
		v_start := u32(len(m.verts))
		for j in 0 ..= vz_n {
			t := -1.0 + 2.0 * f32(j) / f32(vz_n)
			dz := t * half_span
			ay := arch_y_at(dz, half_span, arch_spring_y, arch_rise)
			loc_n := vec3_norm({0, -1.0, -4.36 * t / half_span})
			wn := rot_y(loc_n, b_yaw)
			for i in 0 ..= vx_n {
				sx_u := -1.0 + 2.0 * f32(i) / f32(vx_n)
				lx := 2.52 * sx_u
				// Deeper vaulted under-arch shadow at center & haunches
				ao := 0.94 - 0.18 * (1.0 - smoothstep(0.0, 1.0, abs(sx_u))) - 0.10 * smoothstep(0.55, 1.0, abs(t))
				vc := Vec4{stone_dark.x * ao, stone_dark.y * ao, stone_dark.z * ao, MAT_COBBLE}
				append(&m.verts, Vertex3D{b_pt(b_origin, b_yaw, lx, ay, dz), wn, vc, {f32(i) / f32(vx_n), f32(j) / f32(vz_n)}})
			}
		}
		stride := u32(vx_n + 1)
		for j in 0 ..< vz_n {
			r0 := v_start + u32(j) * stride
			r1 := v_start + u32(j + 1) * stride
			for i in 0 ..< vx_n {
				a := r0 + u32(i)
				b := a + 1
				c := r1 + u32(i + 1)
				d := r1 + u32(i)
				append(&m.indices, a, b, c, a, c, d)
			}
		}
	}

	vault_segs :: 22
	for i in 0 ..< vault_segs {
		t0 := -1.0 + 2.0 * f32(i) / f32(vault_segs)
		t1 := -1.0 + 2.0 * f32(i + 1) / f32(vault_segs)
		dz0 := t0 * half_span
		dz1 := t1 * half_span
		ay0 := arch_y_at(dz0, half_span, arch_spring_y, arch_rise)
		ay1 := arch_y_at(dz1, half_span, arch_spring_y, arch_rise)
		dy0 := deck_y_at(dz0)
		dy1 := deck_y_at(dz1)

		dk_col := (i % 2 == 0) ? stone_trim : stone_col
		add_quad(
			&m,
			b_pt(b_origin, b_yaw, -2.52, dy0, dz0),
			b_pt(b_origin, b_yaw, -2.52, dy1, dz1),
			b_pt(b_origin, b_yaw,  2.52, dy1, dz1),
			b_pt(b_origin, b_yaw,  2.52, dy0, dz0),
			dk_col,
		)
		// Dark mortar backing spandrel behind dressed ashlar blocks & proud voussoirs
		sp_col := (i % 2 == 0) ? Vec4{0.40, 0.41, 0.37, MAT_COBBLE} : Vec4{0.37, 0.38, 0.35, MAT_COBBLE}
		add_quad(
			&m,
			b_pt(b_origin, b_yaw, 2.52, ay0, dz0),
			b_pt(b_origin, b_yaw, 2.52, dy0, dz0),
			b_pt(b_origin, b_yaw, 2.52, dy1, dz1),
			b_pt(b_origin, b_yaw, 2.52, ay1, dz1),
			sp_col,
		)
		add_quad(
			&m,
			b_pt(b_origin, b_yaw, -2.52, ay1, dz1),
			b_pt(b_origin, b_yaw, -2.52, dy1, dz1),
			b_pt(b_origin, b_yaw, -2.52, dy0, dz0),
			b_pt(b_origin, b_yaw, -2.52, ay0, dz0),
			sp_col,
		)
	}

	// Sloped abutment apron wedges spanning abs(local_z) = 5.4..6.6 smoothly into roadbed (exact collision parity!)
	apron_strips :: 8
	for sz in ([2]f32{-1.0, 1.0}) {
		dz_in := sz * 5.4
		dz_out := sz * 6.6
		y_in := deck_y_at(dz_in)
		z0 := (sz < 0.0) ? dz_out : dz_in
		z1 := (sz < 0.0) ? dz_in : dz_out

		prev_top0, prev_top1, prev_bot0, prev_bot1: Vec3
		for s in 0 ..= apron_strips {
			lx := -2.52 + 5.04 * f32(s) / f32(apron_strips)
			pt_out := b_pt(b_origin, b_yaw, lx, 0.0, dz_out)
			y_out := raw_terrain_height(pt_out.x, pt_out.z)
			y0 := (sz < 0.0) ? y_out : y_in
			y1 := (sz < 0.0) ? y_in : y_out
			top0 := b_pt(b_origin, b_yaw, lx, y0, z0)
			top1 := b_pt(b_origin, b_yaw, lx, y1, z1)
			bot0 := Vec3{top0.x, min(y0 - 1.20, -1.20), top0.z}
			bot1 := Vec3{top1.x, min(y1 - 1.20, -1.20), top1.z}
			if s > 0 {
				dk_col := (s % 2 == 0) ? stone_trim : stone_col
				add_quad(&m, prev_top0, prev_top1, top1, top0, dk_col)
				if sz < 0.0 {
					add_quad(&m, bot0, prev_bot0, prev_top0, top0, stone_dark)
				} else {
					add_quad(&m, prev_bot1, bot1, top1, prev_top1, stone_dark)
				}
			}
			if s == 0 {
				add_quad(&m, bot1, top1, top0, bot0, stone_dark)
			} else if s == apron_strips {
				add_quad(&m, bot0, top0, top1, bot1, stone_dark)
			}
			prev_top0 = top0
			prev_top1 = top1
			prev_bot0 = bot0
			prev_bot1 = bot1
		}
	}

	// 2. 21 Radial Carved Beveled Trapezoidal Voussoir Arch Stones on BOTH faces + Proud Carved Central Keystone
	//    + Stepped Dressed Spandrel Ashlar Courses!
	voussoir_n :: 21
	for i in 0 ..< voussoir_n {
		is_key := (i == voussoir_n / 2)
		u0 := -1.0 + 2.0 * (f32(i) + 0.045) / f32(voussoir_n)
		u1 := -1.0 + 2.0 * (f32(i + 1) - 0.045) / f32(voussoir_n)
		dz0 := u0 * (half_span - 0.06)
		dz1 := u1 * (half_span - 0.06)
		ay0 := arch_y_at(dz0, half_span, arch_spring_y, arch_rise)
		ay1 := arch_y_at(dz1, half_span, arch_spring_y, arch_rise)
		sl0 := -2.0 * dz0 * arch_rise / (half_span * half_span)
		sl1 := -2.0 * dz1 * arch_rise / (half_span * half_span)
		rn0 := vec3_norm({0, 1.0, -sl0})
		rn1 := vec3_norm({0, 1.0, -sl1})

		// Alternating proud chiseled relief + monumental central keystone!
		alt_step: f32 = (i % 2 == 0) ? 0.032 : 0.0
		thick: f32  = is_key ? 0.51 : (0.35 + alt_step * 0.5)
		drop: f32   = is_key ? 0.065 : (0.015 + alt_step * 0.35)
		relief: f32 = is_key ? 0.27 : (0.145 + alt_step)
		bev: f32    = is_key ? 0.032 : 0.024

		k_var := 0.022 * math.sin(f32(i) * 17.3)
		v_col := is_key ? Vec4{0.72, 0.67, 0.56, MAT_COBBLE} : Vec4{0.55 + k_var, 0.55 + k_var, 0.50 + k_var, MAT_COBBLE}
		v_hi  := Vec4{min(v_col.x * 1.08, 1.0), min(v_col.y * 1.08, 1.0), min(v_col.z * 1.08, 1.0), MAT_COBBLE}

		for sx in ([2]f32{-1.0, 1.0}) {
			x_in  := sx * 2.49
			x_sh  := sx * (2.52 + relief - bev)
			x_out := sx * (2.52 + relief)

			// 3 radial rectangular rings: root (x_in), shoulder (x_sh), chamfered outer face (x_out, inset by bev)
			ring_pt :: proc(bo: Vec3, yaw, x, dz0, dz1, ay0, ay1, drop, thick, ins_z, ins_r: f32, rn0, rn1: Vec3) -> [4]Vec3 {
				za := lerp_f32(dz0, dz1, ins_z)
				zb := lerp_f32(dz1, dz0, ins_z)
				ya := lerp_f32(ay0, ay1, ins_z)
				yb := lerp_f32(ay1, ay0, ins_z)
				r_lo := -drop + ins_r
				r_hi := thick - ins_r
				return [4]Vec3{
					b_pt(bo, yaw, x, ya + rn0.y * r_lo, za + rn0.z * r_lo),
					b_pt(bo, yaw, x, ya + rn0.y * r_hi, za + rn0.z * r_hi),
					b_pt(bo, yaw, x, yb + rn1.y * r_hi, zb + rn1.z * r_hi),
					b_pt(bo, yaw, x, yb + rn1.y * r_lo, zb + rn1.z * r_lo),
				}
			}

			r0 := ring_pt(b_origin, b_yaw, x_in,  dz0, dz1, ay0, ay1, drop, thick, 0.0,  0.0, rn0, rn1)
			r1 := ring_pt(b_origin, b_yaw, x_sh,  dz0, dz1, ay0, ay1, drop, thick, 0.0,  0.0, rn0, rn1)
			r2 := ring_pt(b_origin, b_yaw, x_out, dz0, dz1, ay0, ay1, drop, thick, 0.10, bev, rn0, rn1)

			out_nx := rot_y({sx, 0, 0}, b_yaw)
			// Outer face cap
			add_arch_quad(&m, r2[0], r2[1], r2[2], r2[3], out_nx, v_col)
			// Side walls + chamfered face bevels
			for e in 0 ..< 4 {
				en := (e + 1) % 4
				e_mid := (r0[e] + r0[en] + r1[e] + r1[en]) * 0.25
				w_cen := (r0[0] + r0[1] + r0[2] + r0[3] + r1[0] + r1[1] + r1[2] + r1[3]) * 0.125
				side_n := vec3_norm(e_mid - w_cen)
				sc := (e == 1) ? v_hi : stone_dark
				add_arch_quad(&m, r0[e], r0[en], r1[en], r1[e], side_n, sc)
				add_arch_quad(&m, r1[e], r1[en], r2[en], r2[e], vec3_norm(side_n + out_nx), v_hi)
			}

			// Pass-3 Iconic Qing Carved Dragon-Cloud Water-Guardian Keystone Relief Plaque (72x88 heightfield)!
			if is_key {
				km_y := arch_y_at(0, half_span, arch_spring_y, arch_rise) + (thick - drop) * 0.5
				k_o := b_pt(b_origin, b_yaw, x_out, km_y, 0.0)
				k_U := rot_y({0, 0, sx}, b_yaw)
				k_V := Vec3{0, 1, 0}

				ks_s :: proc(t: f32) -> f32 {
					q := clamp(t, f32(0.0), f32(1.0))
					return q * q * (3.0 - 2.0 * q)
				}
				ks_e :: proc(x, y, rx, ry: f32) -> f32 {
					return ks_s(1.0 - (x / rx) * (x / rx) - (y / ry) * (y / ry))
				}
				ks_l :: proc(x, y: f32, A, B: Vec2, w: f32) -> f32 {
					ab := B - A
					ab2 := ab.x * ab.x + ab.y * ab.y
					t := (ab2 > 1e-12) ? clamp(((x - A.x) * ab.x + (y - A.y) * ab.y) / ab2, f32(0.0), f32(1.0)) : f32(0.0)
					dx := x - (A.x + ab.x * t)
					dy := y - (A.y + ab.y * t)
					return ks_s(1.0 - (dx * dx + dy * dy) / (w * w))
				}
				ks_q :: proc(x, y: f32, A, B, C: Vec2, w: f32, n: int) -> f32 {
					best: f32 = 0.0
					prev := A
					for k in 1 ..= n {
						t := f32(k) / f32(n)
						mt := 1.0 - t
						cur := Vec2{
							mt * mt * A.x + 2.0 * mt * t * B.x + t * t * C.x,
							mt * mt * A.y + 2.0 * mt * t * B.y + t * t * C.y,
						}
						best = max(best, ks_l(x, y, prev, cur, w))
						prev = cur
					}
					return best
				}

				// Precompute water-curl spiral chords once per keystone face
				curl_pts: [33]Vec2
				for k in 0 ..= 32 {
					t := f32(k) / 32.0
					th := 7.2 * t
					r := 0.040 - 0.031 * t
					curl_pts[k] = {0.084 + r * math.cos(th), -0.135 + r * math.sin(th)}
				}

				KNX :: 72
				KNY :: 88
				stride_k := KNX + 1
				H_grid := make([]f32, (KNX + 1) * (KNY + 1), context.temp_allocator)
				D_mask := make([]bool, (KNX + 1) * (KNY + 1), context.temp_allocator)
				B_dist := make([]f32, (KNX + 1) * (KNY + 1), context.temp_allocator)

				for j in 0 ..= KNY {
					v := -0.222 + 0.444 * f32(j) / f32(KNY)
					for i in 0 ..= KNX {
						u := -0.168 + 0.336 * f32(i) / f32(KNX)
						a := abs(u)
						d := min(0.168 - a, 0.222 - abs(v))
						h := -0.003 + 0.012 * ks_s(d / 0.012) + 0.006 * ks_s((d - 0.014) / 0.006) - 0.006 * ks_s((d - 0.023) / 0.006)
						h -= 0.003 * ks_s((d - 0.030) / 0.009)
						// Bixi dragon-guardian skull & cheek scales
						h += 0.031 * ks_e(u, v - 0.022, 0.116, 0.133) + 0.015 * ks_e(u, v + 0.036, 0.092, 0.085)
						for kk in 0 ..= 2 {
							h += 0.009 * ks_e(a - 0.077 + 0.005 * f32(kk), v + 0.014 + 0.026 * f32(kk), 0.029, 0.022)
						}
						// Horns, antler forks, crown pearl & fierce brows
						h += 0.018 * ks_q(a, v, {0.032, 0.083}, {0.099, 0.113}, {0.081, 0.180}, 0.017, 16)
						h += 0.012 * ks_q(a, v, {0.076, 0.132}, {0.111, 0.144}, {0.119, 0.166}, 0.010, 10)
						h += 0.021 * ks_e(u, v - 0.157, 0.026, 0.027) - 0.004 * ks_e(u, v - 0.157, 0.011, 0.012)
						h += 0.020 * ks_q(a, v, {0.009, 0.045}, {0.051, 0.091}, {0.103, 0.066}, 0.017, 16)
						// Orbital recess, eyeballs & obsidian pupils
						h -= 0.012 * ks_e(a - 0.052, v - 0.032, 0.035, 0.024)
						h += 0.016 * ks_e(a - 0.052, v - 0.032, 0.020, 0.016)
						pupil_e := ks_e(a - 0.048, v - 0.032, 0.008, 0.011)
						h += 0.005 * pupil_e
						// Nasal ridge, nostrils, chin, jaw incision, whiskers, water curls & beard
						h += 0.019 * ks_e(u, v - 0.005, 0.025, 0.069) + 0.022 * ks_e(u, v + 0.044, 0.065, 0.034)
						nostril_e := ks_e(a - 0.031, v + 0.044, 0.013, 0.010)
						h -= 0.015 * nostril_e
						h += 0.014 * ks_e(u, v + 0.102, 0.058, 0.031)
						h -= 0.008 * ks_q(a, v, {0.0, -0.081}, {0.041, -0.095}, {0.075, -0.067}, 0.007, 16)
						h += 0.011 * ks_q(a, v, {0.044, -0.055}, {0.139, -0.011}, {0.124, -0.098}, 0.009, 20)
						wc_best: f32 = 0.0
						for kk in 0 ..< 32 {
							wc_best = max(wc_best, ks_l(a, v, curl_pts[kk], curl_pts[kk + 1], 0.008))
						}
						h += 0.009 * wc_best
						h += 0.013 * ks_q(a, v, {0.009, -0.112}, {0.041, -0.143}, {0.013, -0.184}, 0.010, 16)

						idx_k := j * stride_k + i
						H_grid[idx_k] = h
						B_dist[idx_k] = d
						D_mask[idx_k] = (pupil_e > 0.12) || (nostril_e > 0.20)
					}
				}

				du_k := f32(0.336) / f32(KNX)
				dv_k := f32(0.444) / f32(KNY)
				obs_col := Vec4{0.20, 0.25, 0.23, MAT_COBBLE}
				jade_fld := Vec4{0.39, 0.48, 0.43, MAT_COBBLE}
				k_base := u32(len(m.verts))
				for j in 0 ..= KNY {
					v := -0.222 + 0.444 * f32(j) / f32(KNY)
					j0 := max(j - 1, 0)
					j1 := min(j + 1, KNY)
					span_v := f32(j1 - j0) * dv_k
					for i in 0 ..= KNX {
						u := -0.168 + 0.336 * f32(i) / f32(KNX)
						i0 := max(i - 1, 0)
						i1 := min(i + 1, KNX)
						span_u := f32(i1 - i0) * du_k
						idx_k := j * stride_k + i
						h := H_grid[idx_k]
						hu := (H_grid[j * stride_k + i1] - H_grid[j * stride_k + i0]) / span_u
						hv := (H_grid[j1 * stride_k + i] - H_grid[j0 * stride_k + i]) / span_v
						n := vec3_norm(out_nx - k_U * hu - k_V * hv)
						col: Vec4
						if D_mask[idx_k] {
							col = obs_col
						} else if B_dist[idx_k] < 0.027 {
							col = v_hi
						} else if h < 0.012 {
							col = jade_fld
						} else if h > 0.046 {
							col = v_hi
						} else {
							col = v_col
						}
						append(&m.verts, Vertex3D{k_o + k_U * u + k_V * v + out_nx * h, n, col, {f32(i) / f32(KNX), f32(j) / f32(KNY)}})
					}
				}
				for j in 0 ..< KNY {
					for i in 0 ..< KNX {
						b := k_base + u32(j * stride_k + i)
						append(&m.indices, b, b + u32(stride_k), b + 1, b + 1, b + u32(stride_k), b + u32(stride_k) + 1)
					}
				}
			}
		}
	}

	// Dressed stepped spandrel ashlar courses filling the triangle between arch extrados & roadway deck
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			for bay in 0 ..< 9 {
				z_lo := sz * (0.55 + f32(bay) * 0.52)
				z_hi := sz * (0.55 + f32(bay + 1) * 0.52 - 0.03)
				zm := (z_lo + z_hi) * 0.5
				y_arch_top := arch_y_at(zm, half_span, arch_spring_y, arch_rise) + 0.42
				y_deck_bot := deck_y_at(zm) - 0.05
				span_h := y_deck_bot - y_arch_top
				if span_h < 0.14 {
					continue
				}
				courses := (span_h > 0.72) ? 3 : ((span_h > 0.36) ? 2 : 1)
				ch := span_h / f32(courses)
				for c in 0 ..< courses {
					cy := y_arch_top + (f32(c) + 0.5) * ch
					kv := 0.022 * math.sin(f32(bay * 7 + c * 13))
					ac := Vec4{0.51 + kv, 0.51 + kv, 0.46 + kv, MAT_COBBLE}
					add_box(&m, b_pt(b_origin, b_yaw, sx * 2.535, cy, zm), {0.065, ch - 0.022, 0.48}, b_yaw, ac)

					// Pass-4 Zenith: chiseled 4-ring chamfered ashlar face shell per spandrel block!
					hh_s := (ch - 0.022) * 0.5
					if hh_s > 0.025 {
						hw_s: f32 = 0.240
						d_var := 0.020 + 0.003 * math.sin(f32(17 * bay + 11 * c))
						r_spec := [4][2]f32{{0.002, -0.004}, {0.005, 0.008}, {0.014, 0.017}, {0.021, d_var}}
						c_rec := Vec4{ac.x * 0.71, ac.y * 0.71, ac.z * 0.71, MAT_COBBLE}
						c_bev := Vec4{min(ac.x * 1.065, 1.0), min(ac.y * 1.065, 1.0), min(ac.z * 1.065, 1.0), MAT_COBBLE}
						b_cols := [3]Vec4{c_rec, c_bev, c_bev}
						sh_r: [4][8]Vec3
						for ri in 0 ..< 4 {
							ins, dep := r_spec[ri][0], r_spec[ri][1]
							rw := max(hw_s - ins, f32(0.01))
							rh := max(hh_s - ins, f32(0.008))
							ch_c := min(f32(0.012), min(rw, rh) * 0.45)
							ox := sx * (2.5675 + dep)
							o8 := [8][2]f32{
								{-rw + ch_c, -rh}, { rw - ch_c, -rh}, { rw, -rh + ch_c}, { rw,  rh - ch_c},
								{ rw - ch_c,  rh}, {-rw + ch_c,  rh}, {-rw,  rh - ch_c}, {-rw, -rh + ch_c},
							}
							for k in 0 ..< 8 {
								sh_r[ri][k] = b_pt(b_origin, b_yaw, ox, cy + o8[k][1], zm + o8[k][0])
							}
						}
						out_nx := rot_y({sx, 0, 0}, b_yaw)
						ctr_sh := b_pt(b_origin, b_yaw, sx * (2.5675 + d_var), cy, zm)
						for ri in 0 ..< 3 {
							for k in 0 ..< 8 {
								kn := (k + 1) % 8
								qa, qb, qc, qd := sh_r[ri][k], sh_r[ri][kn], sh_r[ri + 1][kn], sh_r[ri + 1][k]
								en := vec3_norm(((qa + qb + qc + qd) * 0.25 - b_pt(b_origin, b_yaw, sx * 2.55, cy, zm)) + out_nx * 0.5)
								z2_emit_quad_flat(&m, qa, qb, qc, qd, en, b_cols[ri])
							}
						}
						for k in 0 ..< 8 {
							kn := (k + 1) % 8
							z2_emit_tri_flat(&m, ctr_sh, sh_r[3][k], sh_r[3][kn], out_nx, ac)
						}
					}
				}
			}
		}
	}

	// Pass-4 Zenith Bridge Spandrel Carvings (Agent 037): 4 deeply carved circular cloud-and-lotus medallions!
	{
		sp_rec := Vec4{0.305, 0.316, 0.293, MAT_COBBLE}
		sp_ivo := Vec4{0.653, 0.638, 0.552, MAT_COBBLE}
		bz_B :: proc(t: f32) -> f32 {
			v := max(f32(0.0), 1.0 - t * t)
			return v * v
		}
		bez_prof := [10][2]f32{
			{0.344, -0.012}, {0.352, 0.006}, {0.349, 0.028}, {0.338, 0.041}, {0.324, 0.041},
			{0.313,  0.025}, {0.305, 0.025}, {0.298, 0.034}, {0.289, 0.034}, {0.281, 0.009},
		}
		MN :: 96
		MR :: 32
		f_pts := make([]Vec3, MR * MN, context.temp_allocator)
		f_col := make([]Vec4, MR * MN, context.temp_allocator)
		for sx in ([2]f32{-1.0, 1.0}) {
			N_m := rot_y({sx, 0, 0}, b_yaw)
			U_m := rot_y({0, 0, -sx}, b_yaw)
			V_m := Vec3{0, 1, 0}
			for sz in ([2]f32{-1.0, 1.0}) {
				C_m := b_pt(b_origin, b_yaw, sx * 2.568, 2.125, sz * 4.155)
				// Turned 96-sector recessed stone bezel
				for bi in 0 ..< 9 {
					r0, d0 := bez_prof[bi][0], bez_prof[bi][1]
					r1, d1 := bez_prof[bi + 1][0], bez_prof[bi + 1][1]
					dr, dd := r1 - r0, d1 - d0
					bc := (bi == 2 || bi == 3 || bi == 7) ? sp_ivo : ((bi == 5 || bi == 8) ? sp_rec : stone_trim)
					b_off := u32(len(m.verts))
					for i in 0 ..< MN {
						a := math.TAU * f32(i) / f32(MN)
						rad := U_m * math.cos(a) + V_m * math.sin(a)
						n := vec3_norm(rad * dd - N_m * dr)
						append(&m.verts, Vertex3D{C_m + N_m * d0 + rad * r0, n, bc, {0, 0}}, Vertex3D{C_m + N_m * d1 + rad * r1, n, bc, {0, 1}})
					}
					for i in 0 ..< MN {
						in_i := (i + 1) % MN
						ia := b_off + u32(i * 2)
						ib := ia + 1
						ic := b_off + u32(in_i * 2 + 1)
						id := b_off + u32(in_i * 2)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				// 32x96 carved lotus + outer petals + seed boss relief field
				for j in 0 ..< MR {
					rr := 0.281 * f32(j + 1) / f32(MR)
					for i in 0 ..< MN {
						a := math.TAU * f32(i) / f32(MN)
						w_in := 0.5 + 0.5 * math.cos(8.0 * a)
						w_ou := 0.5 - 0.5 * math.cos(8.0 * a)
						dep := 0.009 +
							0.031 * bz_B((rr - 0.107) / 0.084) * bz_B((1.0 - w_in) / 0.82) +
							0.019 * bz_B((rr - 0.161) / 0.054) * bz_B((1.0 - w_ou) / 0.76) +
							0.038 * bz_B(rr / 0.048) + 0.012 * bz_B((rr - 0.055) / 0.009)
						rad := U_m * math.cos(a) + V_m * math.sin(a)
						f_pts[j * MN + i] = C_m + N_m * dep + rad * rr
						t_c := clamp((dep - 0.009) / 0.042, f32(0.0), f32(1.0))
						f_col[j * MN + i] = {lerp_f32(sp_rec.x, sp_ivo.x, t_c), lerp_f32(sp_rec.y, sp_ivo.y, t_c), lerp_f32(sp_rec.z, sp_ivo.z, t_c), MAT_COBBLE}
					}
				}
				ctr_p := C_m + N_m * 0.047
				ctr_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{ctr_p, N_m, sp_ivo, {0.5, 0.5}})
				f_off := u32(len(m.verts))
				for j in 0 ..< MR {
					j0, j1 := max(j - 1, 0), min(j + 1, MR - 1)
					for i in 0 ..< MN {
						ip, in_i := (i + MN - 1) % MN, (i + 1) % MN
						dr := (j == 0) ? (f_pts[MN + i] - ctr_p) : (f_pts[j1 * MN + i] - f_pts[j0 * MN + i])
						da := f_pts[j * MN + in_i] - f_pts[j * MN + ip]
						nr := vec3_cross(dr, da)
						if mesh_dot(nr, N_m) < 0 { nr = -nr }
						n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : N_m
						append(&m.verts, Vertex3D{f_pts[j * MN + i], n, f_col[j * MN + i], {0, 0}})
					}
				}
				for i in 0 ..< MN {
					in_i := (i + 1) % MN
					a0, a1 := f_off + u32(i), f_off + u32(in_i)
					if mesh_dot(vec3_cross(m.verts[a0].pos - ctr_p, m.verts[a1].pos - ctr_p), N_m) >= 0 {
						append(&m.indices, ctr_i, a0, a1)
					} else {
						append(&m.indices, ctr_i, a1, a0)
					}
				}
				for j in 0 ..< MR - 1 {
					r0 := f_off + u32(j * MN)
					r1 := f_off + u32((j + 1) * MN)
					for i in 0 ..< MN {
						in_i := (i + 1) % MN
						ia, ib, ic, id := r0 + u32(i), r0 + u32(in_i), r1 + u32(in_i), r1 + u32(i)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), N_m) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				// 6 swept 28-span sculpted cloud curls ringing the lotus field
				for k in 0 ..< 6 {
					ba := math.TAU * f32(k) / 6.0
					A_c := U_m * math.cos(ba) + V_m * math.sin(ba)
					T_c := -U_m * math.sin(ba) + V_m * math.cos(ba)
					cl_p: [29]Vec3
					cl_r: [29]f32
					for i in 0 ..= 28 {
						t := f32(i) / 28.0
						pp := 2.65 * math.PI * t
						hh := 0.037 - 0.029 * t
						cl_p[i] = C_m + N_m * 0.017 + A_c * (0.242 + hh * math.cos(pp)) + T_c * (hh * math.sin(pp))
						cl_r[i] = 0.009 - 0.005 * t
					}
					add_tube_path(&m, cl_p[:], cl_r[:], 6, (k % 2 == 0) ? sp_ivo : stone_trim, true)
				}
			}
		}
	}

	// 3. Four PR #11 grounded battered abutment piers + cutwater prows + 8 CARVED DRAGON-HEAD (BIXI) WATER SPOUTS
	//    + 4 splayed mossy stone abutment wing walls + 4 smooth turned granite approach bollards!
	for sz in ([2]f32{-1.0, 1.0}) {
		pz := sz * 5.75
		for sx in ([2]f32{-1.0, 1.0}) {
			px := sx * 2.48
			pier_c := b_pt(b_origin, b_yaw, px, 0, pz)
			add_grounded_box(&m, pier_c, 0.94, 1.28, 2.19, -1.15, b_yaw, stone_dark)
			add_beveled_box(&m, b_pt(b_origin, b_yaw, px, 2.20, pz), {1.08, 0.22, 1.42}, b_yaw, 0.022, stone_trim)
			prow_x := px + sx * 0.44
			add_cone(&m, b_pt(b_origin, b_yaw, prow_x + sx * 0.16, -0.95, pz), 0.56, 3.05, 4, stone_col)
			moss_cap := [4][2]f32{{0.26, 0.0}, {0.24, 0.022}, {0.15, 0.042}, {0.025, 0.052}}
			add_lathe(&m, b_pt(b_origin, b_yaw, px + sx * 0.20, 2.30, pz), moss_cap[:], 10, stone_moss, false, true)

			// 2 Sculpted Carved Stone Dragon-Head (Bixi) Rainwater Spouts per quadrant (8 total)!
			for q in ([2]f32{2.925, 4.875}) {
				qz := sz * q
				qy := deck_y_at(qz) - 0.18
				bp: [16][24]Vec3
				bc: [16]Vec4
				// (outward_dist, vert_r, cheek_r, jaw_center_y); return rings carve recessed dark throat!
				bq := [10][4]f32{
					{0.000, 0.088, 0.122, 0.042},
					{0.040, 0.102, 0.138, 0.042},
					{0.095, 0.096, 0.128, 0.044},
					{0.155, 0.112, 0.146, 0.048},
					{0.215, 0.100, 0.130, 0.036},
					{0.275, 0.072, 0.096, 0.018},
					{0.315, 0.066, 0.090, 0.012},
					{0.326, 0.048, 0.072, 0.008},
					{0.305, 0.038, 0.060, 0.006},
					{0.165, 0.030, 0.046, 0.014},
				}
				for j in 0 ..< 10 {
					bc[j] = (j >= 8) ? stone_dark : ((j == 1 || j == 6 || j == 7) ? stone_hi : stone_trim)
					for k in 0 ..< 24 {
						a := math.TAU * f32(k) / 24.0
						ca, sa := math.cos(a), math.sin(a)
						brow: f32 = (j == 3 || j == 4) ? 0.026 * max(f32(0.0), -math.cos(4.0 * a)) * max(f32(0.0), ca) : 0.0
						bp[j][k] = b_pt(b_origin, b_yaw, sx * (2.52 + bq[j][0]), qy + bq[j][3] + bq[j][1] * ca + brow, qz - sx * bq[j][2] * sa)
					}
				}
				throat_ring := u32(len(m.verts)) + 9 * 24
				add_arch_bloom(&m, bp, 10, bc)
				throat_c := b_pt(b_origin, b_yaw, sx * (2.52 + 0.165), qy + 0.014, qz)
				out_nx := rot_y({sx, 0, 0}, b_yaw)
				tc_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{throat_c, out_nx, stone_dark, {0.5, 0.5}})
				for k in 0 ..< 24 {
					p0 := bp[9][(k + 1) % 24]
					p1 := bp[9][k]
					if mesh_dot(vec3_cross(p0 - throat_c, p1 - throat_c), out_nx) >= 0 {
						append(&m.indices, tc_idx, throat_ring + u32((k + 1) % 24), throat_ring + u32(k))
					} else {
						append(&m.indices, tc_idx, throat_ring + u32(k), throat_ring + u32((k + 1) % 24))
					}
				}
				// Sculpted dragon-spout corner horns & cheek eyes
				for hs in ([2]f32{-1.0, 1.0}) {
					add_cylinder_between(
						&m,
						b_pt(b_origin, b_yaw, sx * 2.66, qy + 0.125, qz + hs * 0.082),
						b_pt(b_origin, b_yaw, sx * 2.57, qy + 0.178, qz + hs * 0.118),
						0.020, 0.008, 6, stone_hi, true,
					)
				}
			}

			// Splayed mossy stone abutment wing wall hugging the riverbank smoothly (clear of road corridor!)
			wing_steps :: 4
			for wi in 0 ..< wing_steps {
				t0 := f32(wi) / f32(wing_steps)
				t1 := f32(wi + 1) / f32(wing_steps)
				tm := (t0 + t1) * 0.5
				wx := sx * (2.68 + 0.68 * tm)
				wz := sz * (6.22 + 1.38 * tm)
				wp := b_pt(b_origin, b_yaw, wx, 0, wz)
				h_g := raw_terrain_height(wp.x, wp.z)
				cap_y := lerp_f32(2.30, h_g + 0.18, tm)
				wyaw := b_yaw + sx * sz * 0.38
				add_grounded_box(&m, wp, 0.44, 0.48, cap_y - 0.075, h_g - 0.65, wyaw, (wi % 2 == 0) ? stone_dark : stone_col)
				add_beveled_box(&m, {wp.x, cap_y, wp.z}, {0.50, 0.15, 0.50}, wyaw, 0.024, stone_trim)
			}

			// Smooth turned 24-sided granite approach bollard at bridge entry (strictly clear of 3.2m road!)
			bol_p := b_pt(b_origin, b_yaw, sx * 2.40, 0, sz * 6.88)
			bol_gy := raw_terrain_height(bol_p.x, bol_p.z)
			bol_prof := [15][2]f32{
				{0.184, -0.58}, {0.190, 0.025}, {0.193, 0.075}, {0.193, 0.095},
				{0.182, 0.118}, {0.151, 0.175}, {0.145, 0.199}, {0.138, 0.445},
				{0.139, 0.475}, {0.157, 0.509}, {0.165, 0.540}, {0.159, 0.560},
				{0.129, 0.615}, {0.096, 0.637}, {0.055, 0.660},
			}
			add_lathe(&m, {bol_p.x, bol_gy, bol_p.z}, bol_prof[:], 24, stone_col, false, true)
			add_lotus_finial_sculpted(&m, {bol_p.x, bol_gy + 0.648, bol_p.z}, 0.56, b_yaw, stone_trim, stone_hi)
		}
	}

	// 4. Upgraded Carved Stone Parapets: Beveled Granite Curbs & Drainage Channels feeding 8 Bixi Scuppers,
	//    Continuous Molded Handrail Coping, 3D Relief Cloud-Scroll & 8-Petal Domed Lotus Medallions on BOTH
	//    inner & outer panel faces, and 24-Segment Double-Tier Blooming Lotus Finials!
	bridge_scroll :: proc(m: ^Mesh_Data, o, U, V, N: Vec3, radius: f32, s_dark, s_trim, s_hi: Vec4) {
		S_STEPS :: 22
		C_SEGS  :: 4
		stride_s := C_SEGS + 1
		pts:  [(S_STEPS + 1) * (C_SEGS + 1)]Vec3
		nacc: [(S_STEPS + 1) * (C_SEGS + 1)]Vec3
		cols := [5]Vec4{s_dark, s_trim, s_hi, s_trim, s_dark}
		for i in 0 ..= S_STEPS {
			t := f32(i) / f32(S_STEPS)
			a := 3.0 * math.PI * t
			R := U * math.cos(a) + V * math.sin(a)
			r := radius * (0.93 - 0.78 * t)
			w := radius * (0.058 + 0.028 * math.sin(math.PI * t))
			env := 0.18 + 0.82 * math.sin(math.PI * t)
			for j in 0 ..= C_SEGS {
				b := math.PI * f32(j) / f32(C_SEGS)
				q := r + w * math.cos(b)
				h := -0.001 + 0.030 * math.sin(b) * env
				pts[i * stride_s + j] = o + R * q + N * h
			}
		}
		base_v := u32(len(m.verts))
		for i in 0 ..= S_STEPS {
			for j in 0 ..= C_SEGS {
				append(&m.verts, Vertex3D{pts[i * stride_s + j], N, cols[j], {f32(i) / f32(S_STEPS), f32(j) / f32(C_SEGS)}})
			}
		}
		for i in 0 ..< S_STEPS {
			for j in 0 ..< C_SEGS {
				ia := i * stride_s + j
				ib := (i + 1) * stride_s + j
				ic := (i + 1) * stride_s + j + 1
				id := i * stride_s + j + 1
				// Orient each triangle independently toward N & accumulate area-weighted vertex normals
				c0 := vec3_cross(pts[ib] - pts[ia], pts[ic] - pts[ia])
				if mesh_dot(c0, c0) > 1e-16 {
					if mesh_dot(c0, N) >= 0 {
						append(&m.indices, base_v + u32(ia), base_v + u32(ib), base_v + u32(ic))
						nacc[ia] += c0; nacc[ib] += c0; nacc[ic] += c0
					} else {
						append(&m.indices, base_v + u32(ia), base_v + u32(ic), base_v + u32(ib))
						nacc[ia] -= c0; nacc[ib] -= c0; nacc[ic] -= c0
					}
				}
				c1 := vec3_cross(pts[ic] - pts[ia], pts[id] - pts[ia])
				if mesh_dot(c1, c1) > 1e-16 {
					if mesh_dot(c1, N) >= 0 {
						append(&m.indices, base_v + u32(ia), base_v + u32(ic), base_v + u32(id))
						nacc[ia] += c1; nacc[ic] += c1; nacc[id] += c1
					} else {
						append(&m.indices, base_v + u32(ia), base_v + u32(id), base_v + u32(ic))
						nacc[ia] -= c1; nacc[ic] -= c1; nacc[id] -= c1
					}
				}
			}
		}
		for idx in 0 ..< len(nacc) {
			if mesh_dot(nacc[idx], nacc[idx]) > 1e-16 {
				m.verts[base_v + u32(idx)].normal = vec3_norm(nacc[idx])
			}
		}
	}

	post_n :: 6
	for i in 0 ..< post_n {
		dz0 := -5.85 + f32(i) * (11.70 / f32(post_n))
		dz1 := -5.85 + f32(i + 1) * (11.70 / f32(post_n))
		zm := (dz0 + dz1) * 0.5
		y0 := deck_y_at(dz0)
		y1 := deck_y_at(dz1)
		ym := (y0 + y1) * 0.5
		seg_dz := dz1 - dz0
		seg_dy := y1 - y0
		seg_len := math.sqrt(seg_dz * seg_dz + seg_dy * seg_dy) - 0.36
		pitch := -math.atan2(seg_dy, seg_dz)

		for sx in ([2]f32{-1.0, 1.0}) {
			rx := sx * 2.36
			skirt_drop: f32 = (i == 0 || i == post_n - 1) ? 0.58 : 0.10
			skirt_h: f32 = 0.26 + skirt_drop
			add_box_rot(&m, b_pt(b_origin, b_yaw, rx, ym + 0.29 - skirt_h * 0.5, zm), {0.31, skirt_h, seg_len}, pitch, b_yaw, 0, stone_dark)

			// Recessed carved parapet slab + stepped lower & upper frame moldings
			add_box_rot(&m, b_pt(b_origin, b_yaw, rx, ym + 0.50, zm), {0.17, 0.42, seg_len}, pitch, b_yaw, 0, stone_dark)
			add_box_rot(&m, b_pt(b_origin, b_yaw, rx, ym + 0.31, zm), {0.28, 0.075, seg_len + 0.02}, pitch, b_yaw, 0, stone_col)
			add_box_rot(&m, b_pt(b_origin, b_yaw, rx, ym + 0.69, zm), {0.28, 0.075, seg_len + 0.02}, pitch, b_yaw, 0, stone_col)

			// Pass-3 Beveled Granite Curb Moldings & Recessed Drainage Channels feeding the 8 Bixi Dragon Scuppers!
			{
				curb_prof := [11][2]f32{
					{2.170, -0.008}, {2.170, 0.012}, {2.176, 0.020}, {2.182, 0.021}, {2.185, 0.008},
					{2.194,  0.008}, {2.198, 0.023}, {2.202, 0.029}, {2.202, 0.052}, {2.209, 0.061}, {2.226, 0.064},
				}
				curb_cols := [10]Vec4{stone_dark, stone_trim, stone_hi, stone_col, stone_dark, stone_col, stone_trim, stone_col, stone_hi, stone_trim}
				has_scupper := (i == 0 || i == 1 || i == 4 || i == 5)
				qz := zm
				z_buf: [24]f32
				zn := 0
				for j in 0 ..= 16 {
					z_buf[zn] = dz0 + seg_dz * f32(j) / 16.0
					zn += 1
				}
				if has_scupper {
					for dz_s in ([4]f32{-0.060, -0.042, 0.042, 0.060}) {
						z_buf[zn] = qz + dz_s
						zn += 1
					}
					// Insertion sort ascending
					for a_i in 1 ..< zn {
						key := z_buf[a_i]
						b_i := a_i - 1
						for b_i >= 0 && z_buf[b_i] > key {
							z_buf[b_i + 1] = z_buf[b_i]
							b_i -= 1
						}
						z_buf[b_i + 1] = key
					}
				}
				// Sweep 10 independent indexed strips (Pass-5 dished 5-point wet mossy granite floor on k == 4!)
				for k in 0 ..< 10 {
					if k == 4 {
						dish_prof := [5][2]f32{
							{2.1850, 0.008}, {2.1870, 0.006}, {2.1895, 0.005}, {2.1920, 0.006}, {2.1940, 0.008},
						}
						dish_cols := [4]Vec4{stone_trim, stone_dark, stone_dark, stone_trim}
						for ds in 0 ..< 4 {
							d_base := u32(len(m.verts))
							dn_acc: [48]Vec3
							for j in 0 ..< zn {
								z := z_buf[j]
								Y := deck_y_at(z)
								F: f32 = has_scupper ? (1.0 - smoothstep(0.042, 0.060, abs(z - qz))) : 0.0
								wet_m := 0.82 - 0.14 * F
								moss_w := 0.18 * (1.0 + math.sin(23.0 * z))
								dc := dish_cols[ds]
								mr := lerp_f32(dc.x * wet_m, stone_moss.x, moss_w)
								mg := lerp_f32(dc.y * wet_m, stone_moss.y, moss_w)
								mb := lerp_f32(dc.z * wet_m, stone_moss.z, moss_w)
								cc := Vec4{mr, mg, mb, MAT_COBBLE}
								for kk in 0 ..= 1 {
									dp := dish_prof[ds + kk]
									append(&m.verts, Vertex3D{b_pt(b_origin, b_yaw, sx * dp[0], Y + dp[1] - 0.004 * F, z), {0, 1, 0}, cc, {f32(j) / f32(max(zn - 1, 1)), f32(kk)}})
								}
							}
							dx_d := dish_prof[ds + 1][0] - dish_prof[ds][0]
							dh_d := dish_prof[ds + 1][1] - dish_prof[ds][1]
							for j in 0 ..< zn - 1 {
								z_mid := 0.5 * (z_buf[j] + z_buf[j + 1])
								slope := -z_mid / 25.6
								en := rot_y({-sx * dh_d, dx_d, -dx_d * slope}, b_yaw)
								ia := j * 2
								ib := (j + 1) * 2
								ic := (j + 1) * 2 + 1
								id := j * 2 + 1
								pa, pb, pc, pd := m.verts[d_base + u32(ia)].pos, m.verts[d_base + u32(ib)].pos, m.verts[d_base + u32(ic)].pos, m.verts[d_base + u32(id)].pos
								c0 := vec3_cross(pb - pa, pc - pa)
								if mesh_dot(c0, c0) > 1e-16 {
									if mesh_dot(c0, en) >= 0 {
										append(&m.indices, d_base + u32(ia), d_base + u32(ib), d_base + u32(ic))
										dn_acc[ia] += c0; dn_acc[ib] += c0; dn_acc[ic] += c0
									} else {
										append(&m.indices, d_base + u32(ia), d_base + u32(ic), d_base + u32(ib))
										dn_acc[ia] -= c0; dn_acc[ib] -= c0; dn_acc[ic] -= c0
									}
								}
								c1 := vec3_cross(pc - pa, pd - pa)
								if mesh_dot(c1, c1) > 1e-16 {
									if mesh_dot(c1, en) >= 0 {
										append(&m.indices, d_base + u32(ia), d_base + u32(ic), d_base + u32(id))
										dn_acc[ia] += c1; dn_acc[ic] += c1; dn_acc[id] += c1
									} else {
										append(&m.indices, d_base + u32(ia), d_base + u32(id), d_base + u32(ic))
										dn_acc[ia] -= c1; dn_acc[ic] -= c1; dn_acc[id] -= c1
									}
								}
							}
							for vi in 0 ..< zn * 2 {
								if mesh_dot(dn_acc[vi], dn_acc[vi]) > 1e-16 {
									m.verts[d_base + u32(vi)].normal = vec3_norm(dn_acc[vi])
								}
							}
						}
						continue
					}
					c_base := u32(len(m.verts))
					n_acc: [48]Vec3
					for j in 0 ..< zn {
						z := z_buf[j]
						Y := deck_y_at(z)
						F: f32 = has_scupper ? (1.0 - smoothstep(0.042, 0.060, abs(z - qz))) : 0.0
						wet_mul: f32 = (has_scupper && abs(z - qz) <= 0.042 && k >= 4) ? 0.68 : 1.0
						cc := Vec4{curb_cols[k].x * wet_mul, curb_cols[k].y * wet_mul, curb_cols[k].z * wet_mul, MAT_COBBLE}
						for kk in 0 ..= 1 {
							pk := k + kk
							x := curb_prof[pk][0]
							h := curb_prof[pk][1]
							if pk == 4 || pk == 5 {
								h = 0.008 - 0.004 * F
							} else if pk >= 6 {
								h = h * (1.0 - F) + F * (0.005 + 0.001 * f32(pk - 6))
							}
							append(&m.verts, Vertex3D{b_pt(b_origin, b_yaw, sx * x, Y + h, z), {0, 1, 0}, cc, {f32(j) / f32(max(zn - 1, 1)), f32(kk)}})
						}
					}
					for j in 0 ..< zn - 1 {
						z_mid := 0.5 * (z_buf[j] + z_buf[j + 1])
						F_mid: f32 = has_scupper ? (1.0 - smoothstep(0.042, 0.060, abs(z_mid - qz))) : 0.0
						h0 := curb_prof[k][1]
						h1 := curb_prof[k + 1][1]
						if k == 4 || k == 5 { h0 = 0.008 - 0.004 * F_mid } else if k >= 6 { h0 = h0 * (1.0 - F_mid) + F_mid * (0.005 + 0.001 * f32(k - 6)) }
						if k + 1 == 4 || k + 1 == 5 { h1 = 0.008 - 0.004 * F_mid } else if k + 1 >= 6 { h1 = h1 * (1.0 - F_mid) + F_mid * (0.005 + 0.001 * f32(k - 5)) }
						dx := curb_prof[k + 1][0] - curb_prof[k][0]
						dh := h1 - h0
						slope := -z_mid / 25.6
						en := rot_y({-sx * dh, dx, -dx * slope}, b_yaw)

						ia := j * 2
						ib := (j + 1) * 2
						ic := (j + 1) * 2 + 1
						id := j * 2 + 1
						pa, pb, pc, pd := m.verts[c_base + u32(ia)].pos, m.verts[c_base + u32(ib)].pos, m.verts[c_base + u32(ic)].pos, m.verts[c_base + u32(id)].pos
						c0 := vec3_cross(pb - pa, pc - pa)
						if mesh_dot(c0, c0) > 1e-16 {
							if mesh_dot(c0, en) >= 0 {
								append(&m.indices, c_base + u32(ia), c_base + u32(ib), c_base + u32(ic))
								n_acc[ia] += c0; n_acc[ib] += c0; n_acc[ic] += c0
							} else {
								append(&m.indices, c_base + u32(ia), c_base + u32(ic), c_base + u32(ib))
								n_acc[ia] -= c0; n_acc[ib] -= c0; n_acc[ic] -= c0
							}
						}
						c1 := vec3_cross(pc - pa, pd - pa)
						if mesh_dot(c1, c1) > 1e-16 {
							if mesh_dot(c1, en) >= 0 {
								append(&m.indices, c_base + u32(ia), c_base + u32(ic), c_base + u32(id))
								n_acc[ia] += c1; n_acc[ic] += c1; n_acc[id] += c1
							} else {
								append(&m.indices, c_base + u32(ia), c_base + u32(id), c_base + u32(ic))
								n_acc[ia] -= c1; n_acc[ic] -= c1; n_acc[id] -= c1
							}
						}
					}
					for vi in 0 ..< zn * 2 {
						if mesh_dot(n_acc[vi], n_acc[vi]) > 1e-16 {
							m.verts[c_base + u32(vi)].normal = vec3_norm(n_acc[vi])
						}
					}
				}
			}

			// Continuous multi-stepped molded stone coping rail sweeping smoothly from post to post!
			coping_prof := [9][2]f32{
				{0.125, 0.7275}, {0.130, 0.737}, {0.130, 0.750}, {0.174, 0.757},
				{0.190, 0.773},  {0.190, 0.820}, {0.174, 0.836}, {0.155, 0.844}, {0.139, 0.860},
			}
			za := dz0 + 0.185
			zb := dz1 - 0.185
			ya := y0 + seg_dy * ((za - dz0) / seg_dz)
			yb := y0 + seg_dy * ((zb - dz0) / seg_dz)
			for side_c in ([2]f32{-1.0, 1.0}) {
				for pi in 0 ..< 8 {
					w0, h0 := coping_prof[pi][0], coping_prof[pi][1]
					w1, h1 := coping_prof[pi + 1][0], coping_prof[pi + 1][1]
					p00 := b_pt(b_origin, b_yaw, rx + side_c * w0, ya + h0, za)
					p01 := b_pt(b_origin, b_yaw, rx + side_c * w0, yb + h0, zb)
					p11 := b_pt(b_origin, b_yaw, rx + side_c * w1, yb + h1, zb)
					p10 := b_pt(b_origin, b_yaw, rx + side_c * w1, ya + h1, za)
					en := rot_y({side_c * (h1 - h0), w0 - w1, 0}, b_yaw)
					cc := (pi >= 5) ? stone_hi : ((pi >= 2) ? stone_trim : stone_dark)
					add_arch_quad(&m, p00, p01, p11, p10, en, cc)
				}
			}
			// Top flat coping crown cap
			add_arch_quad(
				&m,
				b_pt(b_origin, b_yaw, rx - 0.139, ya + 0.860, za),
				b_pt(b_origin, b_yaw, rx - 0.139, yb + 0.860, zb),
				b_pt(b_origin, b_yaw, rx + 0.139, yb + 0.860, zb),
				b_pt(b_origin, b_yaw, rx + 0.139, ya + 0.860, za),
				{0, 1, 0}, stone_hi,
			)

			// 3D Carved Cloud-Scroll & 8-Petal Domed Lotus Medallion Reliefs:
			// Pass-5 Singularity replaces ALL 12 inner bay faces (face_s == -sx) with deeply carved
			// sunken circular lotus-and-cloud relief medallions (36 total) + mossy vertical ashlar joints!
			U_pan := rot_y({0, -math.sin(pitch), math.cos(pitch)}, b_yaw)
			V_pan := rot_y({0,  math.cos(pitch), math.sin(pitch)}, b_yaw)
			for face_s in ([2]f32{-1.0, 1.0}) {
				N_pan := rot_y({face_s, 0, 0}, b_yaw)
				O_pan := b_pt(b_origin, b_yaw, rx + face_s * 0.085, ym + 0.50, zm)
				if face_s * sx < 0.0 {
					s2_add_bridge_inner_bay_reliefs(&m, O_pan, U_pan, V_pan, N_pan, i, stone_col, stone_dark, stone_trim, stone_hi, stone_moss)
					continue
				}
				// Twin flanking 22x4 sculpted 3D helical cloud-scroll (yunwen) reliefs
				for ks in ([2]f32{-1.0, 1.0}) {
					bridge_scroll(&m, O_pan + U_pan * (ks * 0.365), U_pan * ks, V_pan, N_pan, 0.122, stone_dark, stone_trim, stone_hi)
				}
				// Central carved 8-petal blooming lotus medallion (2x12 domed rings + apex, area-weighted smooth normals!)
				for pet in 0 ..< 8 {
					ba := math.PI * f32(pet) / 4.0
					D := U_pan * math.cos(ba) + V_pan * math.sin(ba)
					E := V_pan * math.cos(ba) - U_pan * math.sin(ba)
					C_p := O_pan + D * 0.074
					sh_col := (pet % 2 == 0) ? stone_trim : stone_col
					p_base := u32(len(m.verts))
					p_pos: [25]Vec3
					p_nacc: [25]Vec3
					for ri in 0 ..< 12 {
						ra := math.TAU * f32(ri) / 12.0
						L := D * (0.052 * math.cos(ra)) + E * (0.022 * math.sin(ra))
						p_pos[ri]      = C_p + L - N_pan * 0.001
						p_pos[12 + ri] = C_p + L * 0.62 + N_pan * (0.018 + 0.003 * math.cos(ra))
					}
					p_pos[24] = C_p + N_pan * 0.034
					for ri in 0 ..< 12 { append(&m.verts, Vertex3D{p_pos[ri], N_pan, stone_dark, {0, 0}}) }
					for ri in 0 ..< 12 { append(&m.verts, Vertex3D{p_pos[12 + ri], N_pan, sh_col, {0.5, 0.5}}) }
					append(&m.verts, Vertex3D{p_pos[24], N_pan, stone_hi, {1, 1}})
					for ri in 0 ..< 12 {
						rn := (ri + 1) % 12
						// Outer -> shoulder quad (2 tris)
						tris := [3][3]int{{ri, rn, 12 + rn}, {ri, 12 + rn, 12 + ri}, {24, 12 + ri, 12 + rn}}
						for tr in tris {
							ia, ib, ic := tr[0], tr[1], tr[2]
							cr := vec3_cross(p_pos[ib] - p_pos[ia], p_pos[ic] - p_pos[ia])
							if mesh_dot(cr, cr) > 1e-16 {
								if mesh_dot(cr, N_pan) >= 0 {
									append(&m.indices, p_base + u32(ia), p_base + u32(ib), p_base + u32(ic))
									p_nacc[ia] += cr; p_nacc[ib] += cr; p_nacc[ic] += cr
								} else {
									append(&m.indices, p_base + u32(ia), p_base + u32(ic), p_base + u32(ib))
									p_nacc[ia] -= cr; p_nacc[ib] -= cr; p_nacc[ic] -= cr
								}
							}
						}
					}
					for vi in 0 ..< 25 {
						if mesh_dot(p_nacc[vi], p_nacc[vi]) > 1e-16 {
							m.verts[p_base + u32(vi)].normal = vec3_norm(p_nacc[vi])
						}
					}
				}
				add_cylinder_between(&m, O_pan, O_pan + N_pan * 0.028, 0.036, 0.024, 10, stone_hi, true)
			}

			if (i + int(sx > 0 ? 1 : 0)) % 3 == 0 {
				add_ellipsoid(&m, b_pt(b_origin, b_yaw, rx + sx * 0.12, ym + 0.87, zm), {0.10, 0.022, 0.26}, b_yaw, 2, 6, stone_moss)
			}
		}
	}

	// Parapet posts crowned with 24-segment blooming lotus finials OR carved octagonal lantern sockets!
	for i in 0 ..= post_n {
		dz := -5.85 + f32(i) * (11.70 / f32(post_n))
		y := deck_y_at(dz)
		is_end := (i == 0 || i == post_n)
		is_lamp := (i == 1 || i == post_n / 2 || i == 5)
		post_h: f32 = is_end ? 1.24 : 1.06
		post_drop: f32 = is_end ? 0.62 : 0.10
		post_draw_h := post_h + post_drop
		for sx in ([2]f32{-1.0, 1.0}) {
			rx := sx * 2.36
			add_beveled_box(&m, b_pt(b_origin, b_yaw, rx, y + post_h - post_draw_h * 0.5, dz), {0.38, post_draw_h, 0.38}, b_yaw, 0.014, stone_col)
			add_beveled_box(&m, b_pt(b_origin, b_yaw, rx, y + post_h + 0.05, dz), {0.46, 0.10, 0.46}, b_yaw, 0.016, stone_trim)
			if !is_lamp {
				add_lotus_finial_sculpted(&m, b_pt(b_origin, b_yaw, rx, y + post_h + 0.10, dz), 1.0, b_yaw, stone_trim, stone_hi)
			} else {
				// Carved octagonal stepped lotus socket cradling the bridge lantern mast!
				sock := [9][2]f32{
					{0.158, 0.000}, {0.176, 0.016}, {0.176, 0.036}, {0.142, 0.064},
					{0.130, 0.092}, {0.156, 0.138}, {0.156, 0.154}, {0.126, 0.180}, {0.110, 0.192},
				}
				add_lathe(&m, b_pt(b_origin, b_yaw, rx, y + post_h + 0.10, dz), sock[:], 8, stone_trim, true, true)
			}
		}
	}

	// Pass-5 Singularity: 4 grand carved granite bridge approach bollards (wangzhu) with cloud-bud finials
	// flanking both bridge entrances strictly outside the 3.25m road corridor!
	s2_add_bridge_wangzhu(&m, b_origin, b_yaw, stone_col, stone_dark, stone_trim, stone_hi)

	// 5. Symmetrical Bridge Lantern Standards (Center Crown Pair at dz=0 matching renderer.odin lights [7,8]
	//    + Flanking Approach Pairs at i=1,5) with S-Scroll Wrought-Iron Bracket Arms & Forged Leaf Curls!
	for pi in ([3]int{1, 3, 5}) {
		dz := -5.85 + f32(pi) * (11.70 / f32(post_n))
		y := deck_y_at(dz)
		is_crown := (pi == 3)
		h_shift: f32 = is_crown ? 0.0 : -0.34
		reach_k: f32 = is_crown ? 1.0 : 0.88
		for sx in ([2]f32{-1.0, 1.0}) {
			lx := sx * 2.36
			inward := -sx
			// Turned tapered timber lantern mast + forged iron reinforcement ferrules + turned brass finial cap!
			mast := [6][2]f32{
				{0.085, 0.00}, {0.085, 0.03}, {0.078, 0.55},
				{0.071, 1.35 + h_shift * 0.5}, {0.063, 2.02 + h_shift}, {0.062, 2.06 + h_shift},
			}
			add_lathe(&m, b_pt(b_origin, b_yaw, lx, y + 1.24, dz), mast[:], 16, dark_wood, true, true)
			for fy in ([3]f32{1.55, 2.25 + h_shift * 0.5, 3.05 + h_shift}) {
				ferr := [4][2]f32{{0.080, 0}, {0.089, 0.012}, {0.089, 0.052}, {0.080, 0.065}}
				add_lathe(&m, b_pt(b_origin, b_yaw, lx, y + fy, dz), ferr[:], 16, iron_col, true, true)
			}
			add_cylinder(&m, b_pt(b_origin, b_yaw, lx, y + 3.30 + h_shift, dz), 0.090, 0.040, 0.16, 16, brass_col)

			// Smooth Catmull-Rom swan-neck wrought-iron bracket arm (19 stations)
			arm_ctrl := [7]Vec3{
				b_pt(b_origin, b_yaw, lx, y + 2.55 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 0.12 * reach_k, y + 3.00 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 0.38 * reach_k, y + 3.28 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 0.68 * reach_k, y + 3.34 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 0.96 * reach_k, y + 3.18 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 1.08 * reach_k, y + 2.98 + h_shift, dz),
				b_pt(b_origin, b_yaw, lx + inward * 1.02 * reach_k, y + 2.88 + h_shift, dz),
			}
			arm_crad := [7]f32{0.054, 0.046, 0.042, 0.038, 0.034, 0.026, 0.020}
			arm_pts: [19]Vec3
			arm_rad: [19]f32
			for j in 0 ..= 18 {
				seg := min(j / 3, 5)
				ft := f32(j - seg * 3) / 3.0
				arm_pts[j] = mesh_catmull_rom(arm_ctrl[max(seg - 1, 0)], arm_ctrl[seg], arm_ctrl[seg + 1], arm_ctrl[min(seg + 2, 6)], ft)
				arm_rad[j] = lerp_f32(arm_crad[seg], arm_crad[seg + 1], ft)
			}
			add_tube_path(&m, arm_pts[:], arm_rad[:], 8, iron_col, true)

			// Sculpted wrought-iron S-scroll brace beneath swan-neck bracket arm!
			sb_ctrl := [7][2]f32{
				{0.055, 2.28}, {0.15, 2.50}, {0.37, 2.61}, {0.49, 2.79},
				{0.38, 2.94},  {0.19, 2.98}, {0.135, 3.015},
			}
			sb_pts: [19]Vec3
			sb_rad: [19]f32
			for j in 0 ..= 18 {
				seg := min(j / 3, 5)
				ft := f32(j - seg * 3) / 3.0
				p0 := b_pt(b_origin, b_yaw, lx + inward * sb_ctrl[max(seg - 1, 0)][0] * reach_k, y + sb_ctrl[max(seg - 1, 0)][1] + h_shift, dz)
				p1 := b_pt(b_origin, b_yaw, lx + inward * sb_ctrl[seg][0] * reach_k,             y + sb_ctrl[seg][1] + h_shift, dz)
				p2 := b_pt(b_origin, b_yaw, lx + inward * sb_ctrl[seg + 1][0] * reach_k,         y + sb_ctrl[seg + 1][1] + h_shift, dz)
				p3 := b_pt(b_origin, b_yaw, lx + inward * sb_ctrl[min(seg + 2, 6)][0] * reach_k, y + sb_ctrl[min(seg + 2, 6)][1] + h_shift, dz)
				sb_pts[j] = mesh_catmull_rom(p0, p1, p2, p3, ft)
				sb_rad[j] = 0.025 - 0.009 * (f32(j) / 18.0)
			}
			add_tube_path(&m, sb_pts[:], sb_rad[:], 8, iron_col, true)

			// Forged wrought-iron decorative leaf curls branching smoothly off the S-scroll belly & upper apex!
			lf_pts: [10]Vec3
			lf_rad: [10]f32
			for j in 0 ..= 9 {
				t := f32(j) / 9.0
				lf_pts[j] = b_pt(b_origin, b_yaw, lx + inward * (0.37 + 0.135 * t + 0.032 * math.sin(math.PI * t)) * reach_k, y + 2.61 + 0.21 * t - 0.035 * math.sin(math.PI * t) + h_shift, dz)
				lf_rad[j] = 0.014 - 0.008 * t
			}
			add_tube_path(&m, lf_pts[:], lf_rad[:], 6, iron_col, true)
			// Secondary upward tendril leaf curl near the upper bracket apex (curvature safely above tube radius)
			lf2_pts: [9]Vec3
			lf2_rad: [9]f32
			for j in 0 ..= 8 {
				t := f32(j) / 8.0
				a := -0.3 + t * 3.4
				r := 0.088 - 0.048 * t
				lf2_pts[j] = b_pt(b_origin, b_yaw, lx + inward * (0.62 + r * math.cos(a)) * reach_k, y + 3.24 + r * math.sin(a) + h_shift, dz)
				lf2_rad[j] = 0.012 - 0.006 * t
			}
			add_tube_path(&m, lf2_pts[:], lf2_rad[:], 6, iron_col, true)

			hook_pos := b_pt(b_origin, b_yaw, lx + inward * 1.06 * reach_k, y + 2.96 + h_shift, dz)
			add_arch_hanging_lantern(&m, hook_pos, 0.18, is_crown ? 0.22 : 0.19, b_yaw, dark_wood, brass_col, lantern_em, cinnabar)

			// Pass-4 Zenith Bridge Wrought-Iron Volutes & Outboard Crimson Silk Tassels (Agent 037)
			{
				F_b :: proc(bo: Vec3, yaw, lx, inward, reach_k, y, h_shift, dz, u, v, w: f32) -> Vec3 {
					return bo + rot_y({lx + inward * u * reach_k, y + v + h_shift, dz + w}, yaw)
				}
				pin_c := F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz, 0.380, 2.800, 0)
				for vs in ([2]f32{-1.0, 1.0}) {
					v_pts: [37]Vec3
					v_rad: [37]f32
					for vi in 0 ..= 36 {
						t := f32(vi) / 36.0
						ang := 2.8 * math.PI * t
						rr := 0.126 - 0.105 * t
						v_pts[vi] = F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz, 0.255 + rr * math.cos(ang), 2.800 + rr * math.sin(ang), vs * 0.065)
						v_rad[vi] = 0.014 - 0.007 * t
					}
					add_tube_path(&m, v_pts[:], v_rad[:], 8, iron_col, true)
					add_cylinder_between(&m, pin_c, v_pts[0], 0.012, 0.012, 8, iron_col, true)
					add_sphere(&m, v_pts[36], 0.013, 4, 8, brass_col)
				}
				// Outboard wrought-iron tassel hook & 12-strand crimson silk tassel
				hk0 := F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz,  0.000, 3.080, 0)
				hk1 := F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz, -0.155, 3.170, 0)
				hk2 := F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz, -0.235, 3.040, 0)
				hk3 := F_b(b_origin, b_yaw, lx, inward, reach_k, y, h_shift, dz, -0.195, 2.965, 0)
				th_pts: [17]Vec3
				th_rad: [17]f32
				for ti in 0 ..= 16 {
					th_pts[ti] = cubic_bezier(hk0, hk1, hk2, hk3, f32(ti) / 16.0)
					th_rad[ti] = 0.012
				}
				add_tube_path(&m, th_pts[:], th_rad[:], 8, iron_col, true)
				H_t := hk3
				crim0 := Vec4{0.615, 0.041, 0.052, MAT_MATTE}
				crim1 := Vec4{0.615 * 0.84, 0.041 * 0.84, 0.052 * 0.84, MAT_MATTE}
				knot_p := [4][2]f32{{0.010, -0.068}, {0.028, -0.048}, {0.032, -0.027}, {0.014, 0.004}}
				add_lathe(&m, H_t, knot_p[:], 16, crim0, true, true)
				for k in 0 ..< 12 {
					ang := math.TAU * f32(k) / 12.0
					st_p: [7]Vec3
					st_r: [7]f32
					for si in 0 ..= 6 {
						t := f32(si) / 6.0
						rr := 0.012 + 0.020 * t
						loc := Vec3{rr * math.cos(ang), -0.055 - (0.182 + 0.012 * math.cos(3.0 * ang)) * t, rr * math.sin(ang) + 0.017 * t * t}
						st_p[si] = H_t + rot_y(loc, b_yaw)
						st_r[si] = 0.0045 - 0.0015 * t
					}
					add_tube_path(&m, st_p[:], st_r[:], 5, (k % 2 == 0) ? crim0 : crim1, true)
				}
			}
		}
	}

	// --- Organic Rounded Limestone Waterfall Cliff Ledges & River Shoals ---
	shoal_boulders := make([dynamic]River_Boulder, 0, 64, context.temp_allocator)
	collect_river_boulders(&shoal_boulders)
	for sb, idx in shoal_boulders {
		by := max(terrain_height(sb.x, sb.z), -0.45)
		if idx == 5 {
			by -= 0.25
		}
		add_sculpted_rock_ledge(&m, {sb.x, by + sb.h * 0.14, sb.z}, {sb.r, sb.h * 0.70, sb.r * 0.86}, sb.yaw, sb.seed, true, 4, 8)
	}
	add_waterfall_stepped_cliff(&m)
	add_sculpted_rock_ledge(&m, {-26.2, 7.6, 3.8}, {3.2, 2.2, 1.9}, 0.25, 4101, true, 5, 10)
	add_sculpted_rock_ledge(&m, {-26.0, 7.4, 8.9}, {3.1, 2.1, 2.0}, -0.35, 4129, true, 5, 10)
	add_sculpted_rock_ledge(&m, {-21.2, 4.7, 3.6}, {2.6, 1.6, 1.8}, 0.42, 4153, true, 5, 10)
	add_sculpted_rock_ledge(&m, {-21.0, 4.6, 9.0}, {2.5, 1.5, 1.7}, -0.22, 4177, true, 5, 10)

	// =========================================================================
	// SCHOLAR'S OVERLOOK ("The Unfinished Game"):
	// Carved Lotus-Cap Cliffside Stone Balustrades + Engraved 19x19 Stone Weiqi Table!
	// (Zero stray props intruding on the Overlook terrace!)
	// =========================================================================
	ov_y := terrain_height(OVERLOOK_POS.x, OVERLOOK_POS.z)
	add_overlook_rail_seg :: proc(
		m: ^Mesh_Data,
		p0, p1: Vec3,
		posts: int,
		skip_start_post, skip_end_post: bool,
		s_col, s_dark, s_trim, s_hi, s_moss: Vec4,
		worn_sill := false,
	) {
		diff := p1 - p0
		seg_len := math.sqrt(diff.x * diff.x + diff.z * diff.z)
		if seg_len < 0.2 { return }
		yaw := math.atan2(diff.x, diff.z)
		mid := (p0 + p1) * 0.5

		// PR #11 multi-sample terrain grounding (-0.58m below lowest terrain point along the rail!)
		min_ground := p0.y
		for si in 0 ..= 8 {
			sp := lerp_vec3(p0, p1, f32(si) / 8.0)
			min_ground = min(min_ground, terrain_height(sp.x, sp.z))
		}
		skirt_bot := min(min_ground - 0.58, p0.y - 0.58)
		skirt_top := p0.y + 0.24
		skirt_h := max(skirt_top - skirt_bot, 0.24)
		add_box(m, {mid.x, (skirt_bot + skirt_top) * 0.5, mid.z}, {0.26, skirt_h, seg_len - 0.14}, yaw, s_dark)

		// Beveled coping handrail & foot-worn ashlar sill
		if worn_sill {
			add_worn_tread_ex(
				m,
				mid + Vec3{0, 0.25, 0},
				yaw,
				1.0,
				s_col,
				s_dark,
				(seg_len - 0.16) / 1.89,
				0.0375 / 0.0275,
				0.15 / 0.170,
				0.0035,
				false,
				false,
				false,
				s_moss,
			)
		} else {
			add_box(m, mid + Vec3{0, 0.25, 0}, {0.30, 0.075, seg_len - 0.16}, yaw, s_col)
		}
		add_beveled_box(m, mid + Vec3{0, 0.77, 0}, {0.34, 0.115, seg_len - 0.14}, yaw, 0.016, s_trim)

		// Pierced carved stone lotus-medallion balustrade bays between posts
		rail_dir := diff / seg_len
		rail_nrm := Vec3{-rail_dir.z, 0, rail_dir.x}
		for bi in 0 ..< posts {
			ba := lerp_vec3(p0, p1, f32(bi) / f32(posts))
			bb := lerp_vec3(p0, p1, f32(bi + 1) / f32(posts))
			bm := (ba + bb) * 0.5
			bay_l := seg_len / f32(posts) - 0.34
			add_box(m, bm + Vec3{0, 0.32, 0}, {0.20, 0.055, bay_l}, yaw, s_dark)
			// Pass-5 Singularity: replace longitudinal faces of upper 0.68 rail with 256x10 carved cloud-scroll reliefs
			s2_add_overlook_rail_carving(m, bm, rail_dir, rail_nrm, bay_l, yaw, s_dark, s_trim)
			bal_prof := [6][2]f32{{0.068, 0.0}, {0.044, 0.06}, {0.066, 0.16}, {0.068, 0.22}, {0.044, 0.30}, {0.066, 0.36}}
			for k in 1 ..= 3 {
				kt := f32(k) / 4.0
				bp := lerp_vec3(ba, bb, kt)
				add_lathe(m, bp + Vec3{0, 0.33, 0}, bal_prof[:], 12, (k == 2) ? s_trim : s_col, false, false)
			}
			add_beveled_box(m, bm + Vec3{0, 0.50, 0}, {0.14, 0.20, 0.20}, yaw, 0.012, s_trim)
			add_box(m, bm + Vec3{0, 0.50, 0}, {0.16, 0.09, 0.09}, yaw, s_dark)
		}

		// Grounded corner/intermediate posts crowned with 24-segment blooming lotus finials + 12 sculpted radial lotus petals!
		for pi in 0 ..= posts {
			if pi == 0 && skip_start_post { continue }
			if pi == posts && skip_end_post { continue }
			t := f32(pi) / f32(posts)
			pp := lerp_vec3(p0, p1, t)
			add_grounded_box(m, pp, 0.34, 0.34, pp.y + 0.88, pp.y - 0.58, yaw, s_col)
			add_beveled_box(m, pp + Vec3{0, 0.90, 0}, {0.42, 0.09, 0.42}, yaw, 0.015, s_trim)
			add_lotus_finial_sculpted(m, pp + Vec3{0, 0.945, 0}, 0.98, yaw, s_trim, s_hi)
			s2_add_overlook_finial_lotus(m, pp + Vec3{0, 0.945, 0}, yaw, s_trim, s_hi)
			if pi % 2 == 0 {
				add_ellipsoid(m, pp + Vec3{0.08, 0.14, 0.08}, {0.14, 0.03, 0.12}, yaw, 2, 6, s_moss)
			}
		}
	}
	ov_ne := Vec3{OVERLOOK_POS.x + 3.4, ov_y, OVERLOOK_POS.z - 3.1}
	ov_se := Vec3{OVERLOOK_POS.x + 3.4, ov_y, OVERLOOK_POS.z + 3.1}
	ov_nw := Vec3{OVERLOOK_POS.x - 2.6, ov_y, OVERLOOK_POS.z - 3.1}
	ov_sw := Vec3{OVERLOOK_POS.x - 2.6, ov_y, OVERLOOK_POS.z + 3.1}
	add_overlook_rail_seg(&m, ov_ne, ov_se, 2, false, false, stone_col, stone_dark, stone_trim, stone_hi, moss_col, false)
	add_overlook_rail_seg(&m, ov_nw, ov_ne, 2, false, true,  stone_col, stone_dark, stone_trim, stone_hi, moss_col, true)
	add_overlook_rail_seg(&m, ov_sw, ov_se, 2, false, true,  stone_col, stone_dark, stone_trim, stone_hi, moss_col, true)
	// Pass-5 Singularity: Twin bronze & amber coping lanterns crowning the East cliff balustrade
	s2_add_overlook_coping_lanterns(&m, ov_y)

	// Carved Engraved 19x19 Granite Weiqi (Go) Table + 28 Polished Lens Stones + Open Bowls + Fluted Drum Stools!
	{
		wt_y := terrain_height(6.6, -16.2)
		wt_c := Vec3{6.6, wt_y, -16.2}
		wt_yaw: f32 = 0.18
		wt_prof := [15][2]f32{
			{0.360, -0.58}, {0.390, 0.04}, {0.330, 0.08}, {0.200, 0.16},
			{0.168, 0.22}, {0.178, 0.24}, {0.164, 0.26}, {0.158, 0.45},
			{0.174, 0.47}, {0.162, 0.49}, {0.220, 0.59}, {0.420, 0.65},
			{0.602, 0.688}, {0.602, 0.756}, {0.568, 0.770},
		}
		add_lathe(&m, wt_c, wt_prof[:], 32, stone_col, false, true)
		add_cylinder(&m, wt_c + Vec3{0, 0.746, 0}, 0.605, 0.588, 0.024, 32, stone_hi)

		board_stone := Vec4{0.67, 0.63, 0.52, MAT_COBBLE}
		go_ink      := Vec4{0.06, 0.07, 0.08, MAT_GLAZED}
		go_groove   := Vec4{0.16, 0.18, 0.17, MAT_COBBLE}
		lacq_bowl   := Vec4{0.34, 0.11, 0.05, MAT_GLAZED}
		lacq_lip    := Vec4{0.58, 0.25, 0.09, MAT_GLAZED}

		add_beveled_box(&m, wt_c + Vec3{0, 0.786, 0}, {0.464, 0.032, 0.464}, wt_yaw, 0.008, board_stone)
		// Pass-3 Incised Seal-Script Corner Meander Borders framing the 19x19 Weiqi board (4 mirrored corners!)
		{
			meander := [7]Vec2{
				{0.173, 0.218}, {0.218, 0.218}, {0.218, 0.173},
				{0.212, 0.173}, {0.212, 0.212}, {0.204, 0.212}, {0.204, 0.204},
			}
			for sx in ([2]f32{-1.0, 1.0}) {
				for sz in ([2]f32{-1.0, 1.0}) {
					for k in 0 ..< 6 {
						a2 := Vec2{sx * meander[k].x, sz * meander[k].y}
						b2 := Vec2{sx * meander[k + 1].x, sz * meander[k + 1].y}
						dx := b2.x - a2.x
						dz := b2.y - a2.y
						l := math.sqrt(dx * dx + dz * dz)
						if l < 1e-5 { continue }
						mc := Vec3{0.5 * (a2.x + b2.x), 0.8024, 0.5 * (a2.y + b2.y)}
						sz_x := (abs(dx) >= abs(dz)) ? (l + 0.0024) : f32(0.0027)
						sz_z := (abs(dz) >  abs(dx)) ? (l + 0.0024) : f32(0.0027)
						add_box(&m, wt_c + rot_y(mc, wt_yaw), {sz_x, 0.0018, sz_z}, wt_yaw, go_groove)
					}
				}
			}
		}
		// Engraved 19x19 granite Weiqi grid (indices -9..+9, pitch = 0.022m) + 9 Hoshi star points
		pitch_go: f32 = 0.022
		for gi in -9 ..= 9 {
			goff := f32(gi) * pitch_go
			gw: f32 = (gi == -9 || gi == 9) ? 0.0038 : 0.0024
			add_box(&m, wt_c + rot_y({goff, 0.802, 0}, wt_yaw), {gw, 0.0024, 0.398}, wt_yaw, go_groove)
			add_box(&m, wt_c + rot_y({0, 0.802, goff}, wt_yaw), {0.398, 0.0024, gw}, wt_yaw, go_groove)
		}
		for hx in ([3]int{-6, 0, 6}) {
			for hz in ([3]int{-6, 0, 6}) {
				hp := wt_c + rot_y({f32(hx) * pitch_go, 0.8034, f32(hz) * pitch_go}, wt_yaw)
				add_cylinder(&m, hp, 0.0042, 0.0042, 0.0018, 12, go_groove)
			}
		}

		// 36 High-Res Double-Convex Polished Biconvex Lens Go Stones (28 + 8 Joseki continuations!)
		lens_prof := [6][2]f32{
			{0.0038, 0.0000}, {0.0078, 0.0009}, {0.0098, 0.0026},
			{0.0092, 0.0042}, {0.0062, 0.0055}, {0.0012, 0.0062},
		}
		go_moves := [36][2]int{
			{-6, -6}, {6, 6}, {6, -6}, {-6, 6},
			{-5, -4}, {-4, -5}, {-5, -5}, {-4, -4},
			{-3, -5}, {-5, -3}, {5, 5}, {5, 6},
			{4, 6}, {6, 5}, {4, 5}, {5, 4},
			{0, 0}, {1, -1}, {-1, 1}, {0, 1},
			{2, -2}, {2, -1}, {3, -3}, {3, -2},
			{-3, 3}, {-2, 3}, {7, 4}, {-7, -4},
			{4, -7}, {3, -6}, {5, -7}, {6, -7},
			{7, -7}, {7, -6}, {7, -5}, {5, -5},
		}
		s2_add_overlook_weiqi_stones(&m, wt_c, wt_yaw, pitch_go, go_moves[:], go_ink, porcelain)

		// Twin open carved lacquered Go stone bowls filled with 10 sculpted biconvex lens stones each!
		bowl_p := [10][2]f32{
			{0.042, 0.000}, {0.048, 0.008}, {0.068, 0.025}, {0.075, 0.052},
			{0.073, 0.072}, {0.069, 0.079}, {0.062, 0.079}, {0.062, 0.072},
			{0.060, 0.055}, {0.044, 0.022},
		}
		for bs in ([2]f32{-1.0, 1.0}) {
			bp := wt_c + rot_y({bs * 0.36, 0.770, -bs * 0.14}, wt_yaw)
			add_lathe(&m, bp, bowl_p[:], 24, lacq_bowl, true, false)
			add_cylinder(&m, bp + Vec3{0, 0.071, 0}, 0.074, 0.070, 0.008, 24, lacq_lip)
			s_col := (bs < 0) ? go_ink : porcelain
			add_cylinder(&m, bp + Vec3{0, 0.044, 0}, 0.056, 0.056, 0.012, 18, s_col)
			for si in 0 ..< 10 {
				ang := f32(si) * 2.399963
				rad := 0.040 * math.sqrt((f32(si) + 0.5) / 10.0)
				sy_h := 0.056 + 0.008 * (1.0 - rad / 0.046)
				add_lathe(&m, bp + Vec3{math.cos(ang) * rad, sy_h, math.sin(ang) * rad}, lens_prof[:], 10, s_col, true, true)
			}

			// Pass-3 Delicate 28-sector porcelain teacup with celadon glaze bands & amber tea beside each Go bowl!
			cp := wt_c + rot_y({bs * 0.367, 0.770, bs * 0.044}, wt_yaw)
			cprof := [13][2]f32{
				{0.019, 0.000}, {0.023, 0.000}, {0.024, 0.004}, {0.022, 0.007},
				{0.030, 0.014}, {0.039, 0.035}, {0.042, 0.049}, {0.042, 0.052},
				{0.039, 0.053}, {0.037, 0.049}, {0.034, 0.035}, {0.026, 0.016}, {0.017, 0.011},
			}
			CN :: 28
			tea_col := Vec4{0.43, 0.205, 0.058, MAT_GLAZED}
			for k in 0 ..< 12 {
				r0, y0 := cprof[k][0], cprof[k][1]
				r1, y1 := cprof[k + 1][0], cprof[k + 1][1]
				dr, dy := r1 - r0, y1 - y0
				band_c := (k == 2 || k == 7) ? celadon : porcelain
				c_off := u32(len(m.verts))
				for ci in 0 ..< CN {
					a := math.TAU * f32(ci) / f32(CN)
					ca, sa := math.cos(a), math.sin(a)
					n := vec3_norm({dy * ca, -dr, dy * sa})
					append(&m.verts, Vertex3D{cp + Vec3{r0 * ca, y0, r0 * sa}, n, band_c, {0, 0}}, Vertex3D{cp + Vec3{r1 * ca, y1, r1 * sa}, n, band_c, {0, 1}})
				}
				for ci in 0 ..< CN {
					cn := (ci + 1) % CN
					a0, b0 := c_off + u32(ci * 2), c_off + u32(ci * 2 + 1)
					a1, b1 := c_off + u32(cn * 2), c_off + u32(cn * 2 + 1)
					n_ref := m.verts[a0].normal + m.verts[b0].normal + m.verts[b1].normal
					if mesh_dot(vec3_cross(m.verts[b0].pos - m.verts[a0].pos, m.verts[b1].pos - m.verts[a0].pos), n_ref) >= 0 {
						append(&m.indices, a0, b0, b1, a0, b1, a1)
					} else {
						append(&m.indices, a0, b1, b0, a0, a1, b1)
					}
				}
			}
			// Bottom base cap, inner floor cap & steeped amber tea surface disk
			for ci in 0 ..< CN {
				a0 := math.TAU * f32(ci) / f32(CN)
				a1 := math.TAU * f32((ci + 1) % CN) / f32(CN)
				add_arch_tri(&m, cp, cp + {0.019 * math.cos(a0), 0, 0.019 * math.sin(a0)}, cp + {0.019 * math.cos(a1), 0, 0.019 * math.sin(a1)}, {0, -1, 0}, porcelain)
				add_arch_tri(&m, cp + {0, 0.011, 0}, cp + {0.017 * math.cos(a1), 0.011, 0.017 * math.sin(a1)}, cp + {0.017 * math.cos(a0), 0.011, 0.017 * math.sin(a0)}, {0, 1, 0}, porcelain)
				add_arch_tri(&m, cp + {0, 0.041, 0}, cp + {0.0352 * math.cos(a1), 0.041, 0.0352 * math.sin(a1)}, cp + {0.0352 * math.cos(a0), 0.041, 0.0352 * math.sin(a0)}, {0, 1, 0}, tea_col)
			}
		}

		// Twin 48-sector 12-flute carved granite drum stools (exact centers preserved, grounded -0.58m!)
		stool_rings := [9][4]f32{
			{0, -0.58, 0, 0.185},
			{0,  0.04, 0, 0.200},
			{0,  0.09, 0, 0.204},
			{0,  0.11, 0, 0.190},
			{0,  0.23, 0, 0.240},
			{0,  0.36, 0, 0.215},
			{0,  0.40, 0, 0.204},
			{0,  0.42, 0, 0.186},
			{0,  0.47, 0, 0.195},
		}
		for ss in ([2]f32{-1.0, 1.0}) {
			st_p := wt_c + Vec3{ss * 0.88, 0, -ss * 0.16}
			add_fluted_loft(&m, st_p, stool_rings[:], 48, 12, 0.028, 0.0, stone_moss, stone_col, false, true)
			// Pass-4 Zenith: 64-sector closed carved molding rings on Weiqi drum stools (Agent 040)
			st_prof := [10][2]f32{
				{0.198, -0.011}, {0.207, -0.011}, {0.211, -0.008}, {0.211, -0.004}, {0.206, -0.002},
				{0.206,  0.002}, {0.211,  0.004}, {0.211,  0.008}, {0.207,  0.011}, {0.198,  0.011},
			}
			for ry in ([2]f32{0.09, 0.40}) {
				SN_st :: 64
				for bi in 0 ..< 10 {
					bn := (bi + 1) % 10
					r0, y0 := st_prof[bi][0], ry + st_prof[bi][1]
					r1, y1 := st_prof[bn][0], ry + st_prof[bn][1]
					dr, dy := r1 - r0, y1 - y0
					bc := stone_trim
					if bi == 4 { bc = stone_dark } else if bi == 2 || bi == 6 { bc = stone_hi }
					s_off := u32(len(m.verts))
					for i in 0 ..< SN_st {
						a := math.TAU * f32(i) / f32(SN_st)
						ca, sa := math.cos(a), math.sin(a)
						n := vec3_norm({dy * ca, -dr, dy * sa})
						append(&m.verts, Vertex3D{st_p + {r0 * ca, y0, r0 * sa}, n, bc, {0, 0}}, Vertex3D{st_p + {r1 * ca, y1, r1 * sa}, n, bc, {0, 1}})
					}
					for i in 0 ..< SN_st {
						in_i := (i + 1) % SN_st
						ia := s_off + u32(i * 2)
						ib := ia + 1
						ic := s_off + u32(in_i * 2 + 1)
						id := s_off + u32(in_i * 2)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}
		}

		// Pass-4 Zenith: 48-sector hollow cast-bronze incense censer beside the Weiqi board (Agent 040)
		{
			C_cen := wt_c + rot_y({0, 0.770, 0.414}, wt_yaw)
			bronze_c := Vec4{0.440, 0.310, 0.160, MAT_GLAZED}
			gilt_c   := Vec4{0.625, 0.365, 0.135, MAT_GLAZED}
			ash_c    := Vec4{0.235, 0.220, 0.185, MAT_COBBLE}
			cen_prof := [15][2]f32{
				{0.041, 0.000}, {0.047, 0.005}, {0.044, 0.012}, {0.035, 0.018}, {0.058, 0.029},
				{0.071, 0.048}, {0.069, 0.064}, {0.057, 0.077}, {0.061, 0.083}, {0.062, 0.089},
				{0.052, 0.089}, {0.050, 0.080}, {0.059, 0.061}, {0.055, 0.044}, {0.031, 0.029},
			}
			add_lathe(&m, C_cen, cen_prof[:], 48, bronze_c, true, false)
			for i in 0 ..< 48 {
				a0 := math.TAU * f32(i) / 48.0
				a1 := math.TAU * f32((i + 1) % 48) / 48.0
				z2_emit_tri_flat(&m, C_cen + {0, 0.029, 0}, C_cen + {0.031 * math.cos(a1), 0.029, 0.031 * math.sin(a1)}, C_cen + {0.031 * math.cos(a0), 0.029, 0.031 * math.sin(a0)}, {0, 1, 0}, bronze_c)
				z2_emit_tri_flat(&m, C_cen + {0, 0.048, 0}, C_cen + {0.053 * math.cos(a1), 0.048, 0.053 * math.sin(a1)}, C_cen + {0.053 * math.cos(a0), 0.048, 0.053 * math.sin(a0)}, {0, 1, 0}, ash_c)
			}
			ax_u := rot_y({1, 0, 0}, wt_yaw)
			for ss in ([2]f32{-1.0, 1.0}) {
				add_arch_torus(&m, C_cen + rot_y({ss * 0.067, 0.067, 0}, wt_yaw), ax_u, {0, 1, 0}, 0.023, 0.004, 24, 8, gilt_c)
			}
		}
	}

	// =========================================================================
	// UPPER PASS / OVERLOOK REST PAVILION (Liangting at {0.0, lt_y, -20.5}):
	// Double-Tier Upturned 3D-Tiled Roof + Bronze Lotus-Gourd Spire + Spindle-Back Meirenkao Benches!
	// =========================================================================
	{
		lt_x: f32 = 0.0
		lt_z: f32 = -20.5
		lt_y := terrain_height(lt_x, lt_z)
		lt_base := Vec3{lt_x, lt_y, lt_z}
		lt_yaw: f32 = 0.28

		add_grounded_box(&m, lt_base, 3.92, 3.92, lt_y + 0.28, lt_y - 0.85, lt_yaw, stone_dark)
		add_beveled_box(&m, lt_base + Vec3{0, 0.30, 0}, {3.76, 0.12, 3.76}, lt_yaw, 0.018, stone_trim)

		for sx in ([2]f32{-1.38, 1.38}) {
			for sz in ([2]f32{-1.38, 1.38}) {
				col_p := lt_base + rot_y({sx, 0.36, sz}, lt_yaw)
				out_d := vec3_norm(rot_y({sx, 0, sz}, lt_yaw))
				add_qing_column_dougong(&m, col_p, 2.87, lt_yaw, out_d, stone_col, cinn_lacq, dark_wood, mineral_acc)
			}
		}
		for side in ([2]f32{-1.38, 1.38}) {
			add_beveled_box(&m, lt_base + rot_y({0, 2.86, side}, lt_yaw), {3.05, 0.16, 0.16}, lt_yaw, 0.012, dark_wood)
			add_beveled_box(&m, lt_base + rot_y({side, 2.86, 0}, lt_yaw), {0.16, 0.16, 3.05}, lt_yaw, 0.012, dark_wood)
		}

		// Curved 11-Spindle Meirenkao ("Beauty-Rest") perimeter benches along north & south bays!
		for bs_s in ([2]f32{-1.0, 1.0}) {
			bz := bs_s * 1.18
			// Swept gently bowed wooden seat plank (16 curved segments)
			SEAT_N :: 16
			for si in 0 ..< SEAT_N {
				u0 := -1.0 + 2.0 * f32(si) / f32(SEAT_N)
				u1 := -1.0 + 2.0 * f32(si + 1) / f32(SEAT_N)
				x0, x1 := 1.16 * u0, 1.16 * u1
				z0 := bs_s * (1.18 + 0.036 * (1.0 - u0 * u0))
				z1 := bs_s * (1.18 + 0.036 * (1.0 - u1 * u1))
				p0 := lt_base + rot_y({x0, 0.64, z0}, lt_yaw)
				p1 := lt_base + rot_y({x1, 0.64, z1}, lt_yaw)
				seg_v := p1 - p0
				seg_l := math.sqrt(mesh_dot(seg_v, seg_v)) + 0.012
				seg_yaw := math.atan2(seg_v.x, seg_v.z) - math.PI * 0.5
				add_beveled_box(&m, (p0 + p1) * 0.5, {seg_l, 0.09, 0.46}, seg_yaw, 0.010, wood_col)
			}
			// Three carved elliptical stone bench feet matching seat bow
			for lx in ([3]f32{-0.86, 0.0, 0.86}) {
				u_f := lx / 1.16
				zf := bs_s * (1.18 + 0.036 * (1.0 - u_f * u_f))
				add_ellipsoid(&m, lt_base + rot_y({lx, 0.478, zf}, lt_yaw), {0.075, 0.125, 0.19}, lt_yaw, 6, 14, stone_col)
				add_beveled_box(&m, lt_base + rot_y({lx, 0.38, zf}, lt_yaw), {0.16, 0.06, 0.38}, lt_yaw, 0.010, stone_dark)
			}
			// Scalloped apron panels beneath seat + Pass-3 carved 8-petal lotus apron bosses!
			for ai in -3 ..= 3 {
				ax := f32(ai) * 0.30
				add_beveled_box(&m, lt_base + rot_y({ax, 0.56, bz + bs_s * 0.19}, lt_yaw), {0.26, 0.08 + 0.025 * f32(abs(ai) % 2), 0.04}, lt_yaw, 0.005, dark_wood)
				for kk in -1 ..= 1 {
					C := lt_base + rot_y({ax + 0.078 * f32(kk), 0.56, bz + bs_s * 0.210}, lt_yaw)
					U_b := rot_y({1, 0, 0}, lt_yaw)
					V_b := Vec3{0, 1, 0}
					N_b := rot_y({0, 0, bs_s}, lt_yaw)
					BR :: 4
					BS :: 24
					bp: [BR + 1][BS]Vec3
					for j in 0 ..= BR {
						t := f32(j) / f32(BR)
						for bi in 0 ..< BS {
							a := math.TAU * f32(bi) / f32(BS)
							r := (0.006 + 0.025 * t) * (1.0 + 0.095 * t * math.cos(8.0 * a))
							d := -0.003 + 0.012 * (1.0 - t * t) + 0.002 * math.sin(math.PI * t) * math.cos(8.0 * a)
							bp[j][bi] = C + U_b * (r * math.cos(a)) + V_b * (r * math.sin(a)) + N_b * d
						}
					}
					b_off := u32(len(m.verts))
					for j in 0 ..= BR {
						bc := (j >= 3) ? Vec4{0.335, 0.175, 0.085, MAT_WOOD} : Vec4{0.49, 0.285, 0.135, MAT_WOOD}
						for bi in 0 ..< BS {
							append(&m.verts, Vertex3D{bp[j][bi], N_b, bc, {0, 0}})
						}
					}
					ctr_idx := u32(len(m.verts))
					append(&m.verts, Vertex3D{C + N_b * 0.010, N_b, Vec4{0.63, 0.39, 0.17, MAT_WOOD}, {0.5, 0.5}})
					for j in 0 ..< BR {
						r0 := b_off + u32(j * BS)
						r1 := b_off + u32((j + 1) * BS)
						for bi in 0 ..< BS {
							bn := (bi + 1) % BS
							ia, ib, ic, id := r0 + u32(bi), r1 + u32(bi), r1 + u32(bn), r0 + u32(bn)
							if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), N_b) >= 0 {
								append(&m.indices, ia, ib, ic, ia, ic, id)
							} else {
								append(&m.indices, ia, id, ic, ia, ic, ib)
							}
						}
					}
					for bi in 0 ..< BS {
						bn := (bi + 1) % BS
						ia, ib := b_off + u32(bi), b_off + u32(bn)
						if mesh_dot(vec3_cross(m.verts[ia].pos - m.verts[ctr_idx].pos, m.verts[ib].pos - m.verts[ctr_idx].pos), N_b) >= 0 {
							append(&m.indices, ctr_idx, ia, ib)
						} else {
							append(&m.indices, ctr_idx, ib, ia)
						}
					}
				}
			}
			// 11 turned curved outward-leaning Meirenkao backrest spindles sweeping into curved vermilion crest rail!
			crest_pts: [11]Vec3
			crest_rad: [11]f32
			for si in 0 ..< 11 {
				u := -1.0 + 2.0 * f32(si) / 10.0
				sx_b := u * 1.06
				bow := 0.042 * (1.0 - u * u)
				sp_pts: [7]Vec3
				sp_rad: [7]f32
				for j in 0 ..= 6 {
					t := f32(j) / 6.0
					sp_pts[j] = lt_base + rot_y({sx_b, 0.685 + 0.455 * t, bs_s * (1.35 + bow + 0.18 * t * t)}, lt_yaw)
					sp_rad[j] = 0.019 + 0.006 * math.cos(4.0 * math.PI * t)
				}
				add_tube_path(&m, sp_pts[:], sp_rad[:], 8, dark_wood, true)
				crest_pts[si] = sp_pts[6] + Vec3{0, 0.022, 0}
				crest_rad[si] = 0.042
			}
			add_tube_path(&m, crest_pts[:], crest_rad[:], 10, cinn_lacq, true)

			// Pass-3 Carved Ruyi Cloud-Scroll Inset Backrest Panels spanning the 10 spindle bays!
			{
				meiren_pt :: proc(lt_base: Vec3, lt_yaw, bs_s, x, t, d: f32) -> Vec3 {
					return lt_base + rot_y({x, 0.685 + 0.455 * t, bs_s * (1.35 + 0.042 * (1.0 - (x / 1.06) * (x / 1.06)) + 0.18 * t * t - d)}, lt_yaw)
				}
				// Precompute paired ruyi spiral segments in panel-local (qx, qy)
				ruyi_l, ruyi_r: [41]Vec2
				for j in 0 ..= 40 {
					a := f32(j) / 40.0
					th := 1.25 + 8.8 * a
					r := 0.044 - 0.037 * a
					cx := 0.034 + r * math.cos(th)
					cy := 0.012 + r * math.sin(th)
					ruyi_r[j] = { cx, cy}
					ruyi_l[j] = {-cx, cy}
				}
				seg_dist2 :: proc(q, a, b: Vec2) -> f32 {
					ab := b - a
					ab2 := ab.x * ab.x + ab.y * ab.y
					t := (ab2 > 1e-12) ? clamp(((q.x - a.x) * ab.x + (q.y - a.y) * ab.y) / ab2, f32(0.0), f32(1.0)) : f32(0.0)
					dx := q.x - (a.x + ab.x * t)
					dy := q.y - (a.y + ab.y * t)
					return dx * dx + dy * dy
				}

				PN :: 16
				st_p := PN + 1
				front_exp := rot_y({0, 0, -bs_s}, lt_yaw)
				// Precompute relief depth offset grid once (identical across all 10 panels!)
				rel_d: [(PN + 1) * (PN + 1)]f32
				for iv in 0 ..= PN {
					v := f32(iv) / f32(PN)
					for iu in 0 ..= PN {
						u := f32(iu) / f32(PN)
						q := Vec2{0.192 * (u - 0.5), 0.229775 * (v - 0.5)}
						d2_min: f32 = 1e9
						for j in 0 ..< 40 {
							d2_min = min(d2_min, seg_dist2(q, ruyi_l[j], ruyi_l[j + 1]))
							d2_min = min(d2_min, seg_dist2(q, ruyi_r[j], ruyi_r[j + 1]))
						}
						w_g := max(f32(0.0), 1.0 - d2_min / (0.008 * 0.008))
						rel_d[iv * st_p + iu] = w_g * w_g
					}
				}
				for pi in 0 ..< 10 {
					x0 := -1.06 + 0.212 * f32(pi)
					f_pts: [(PN + 1) * (PN + 1)]Vec3
					r_pts: [(PN + 1) * (PN + 1)]Vec3
					for iv in 0 ..= PN {
						v := f32(iv) / f32(PN)
						t := 0.245 + 0.505 * v
						for iu in 0 ..= PN {
							u := f32(iu) / f32(PN)
							x := x0 + 0.010 + 0.192 * u
							g := rel_d[iv * st_p + iu]
							f_pts[iv * st_p + iu] = meiren_pt(lt_base, lt_yaw, bs_s, x, t, 0.009 - 0.0045 * g)
							r_pts[iv * st_p + iu] = meiren_pt(lt_base, lt_yaw, bs_s, x, t, -0.009)
						}
					}
					f_off := u32(len(m.verts))
					for iv in 0 ..= PN {
						v0, v1 := max(iv - 1, 0), min(iv + 1, PN)
						for iu in 0 ..= PN {
							u0, u1 := max(iu - 1, 0), min(iu + 1, PN)
							du := f_pts[iv * st_p + u1] - f_pts[iv * st_p + u0]
							dv := f_pts[v1 * st_p + iu] - f_pts[v0 * st_p + iu]
							n_raw := vec3_cross(du, dv)
							if mesh_dot(n_raw, front_exp) < 0 { n_raw = -n_raw }
							n := (mesh_dot(n_raw, n_raw) > 1e-18) ? vec3_norm(n_raw) : front_exp
							g := rel_d[iv * st_p + iu]
							mul := 1.0 - 0.32 * g
							fc := Vec4{cinn_lacq.x * mul, cinn_lacq.y * mul, cinn_lacq.z * mul, cinn_lacq.w}
							append(&m.verts, Vertex3D{f_pts[iv * st_p + iu], n, fc, {f32(iu) / f32(PN), f32(iv) / f32(PN)}})
						}
					}
					r_off := u32(len(m.verts))
					for iv in 0 ..= PN {
						for iu in 0 ..= PN {
							append(&m.verts, Vertex3D{r_pts[iv * st_p + iu], -front_exp, dark_wood, {0, 0}})
						}
					}
					for iv in 0 ..< PN {
						for iu in 0 ..< PN {
							a := u32(iv * st_p + iu)
							b := a + 1
							c := a + u32(st_p) + 1
							d := a + u32(st_p)
							if mesh_dot(vec3_cross(m.verts[f_off + b].pos - m.verts[f_off + a].pos, m.verts[f_off + c].pos - m.verts[f_off + a].pos), front_exp) >= 0 {
								append(&m.indices, f_off + a, f_off + b, f_off + c, f_off + a, f_off + c, f_off + d)
								append(&m.indices, r_off + a, r_off + d, r_off + c, r_off + a, r_off + c, r_off + b)
							} else {
								append(&m.indices, f_off + a, f_off + d, f_off + c, f_off + a, f_off + c, f_off + b)
								append(&m.indices, r_off + a, r_off + b, r_off + c, r_off + a, r_off + c, r_off + d)
							}
						}
					}
					// Stitch all 4 perimeter edges cleanly between front & rear panel shells
					for k in 0 ..< PN {
						add_arch_quad(&m, f_pts[k], f_pts[k + 1], r_pts[k + 1], r_pts[k], {0, -1, 0}, dark_wood)
						add_arch_quad(&m, f_pts[PN * st_p + k], f_pts[PN * st_p + k + 1], r_pts[PN * st_p + k + 1], r_pts[PN * st_p + k], {0, 1, 0}, dark_wood)
						add_arch_quad(&m, f_pts[k * st_p], f_pts[(k + 1) * st_p], r_pts[(k + 1) * st_p], r_pts[k * st_p], rot_y({-1, 0, 0}, lt_yaw), dark_wood)
						add_arch_quad(&m, f_pts[k * st_p + PN], f_pts[(k + 1) * st_p + PN], r_pts[(k + 1) * st_p + PN], r_pts[k * st_p + PN], rot_y({1, 0, 0}, lt_yaw), dark_wood)
					}
				}
			}
		}

		// DOUBLE-TIER upturned 3D-tiled pavilion roof + bronze lotus-gourd spire + 8 bronze eave wind-bells!
		add_pavilion_skirt_roof(&m, lt_base + Vec3{0, 2.98, 0}, lt_yaw, 1.02, 2.52, 0.92, tile_roof, ridge_trim, dark_wood)
		for sx in ([2]f32{-0.88, 0.88}) {
			for sz in ([2]f32{-0.88, 0.88}) {
				add_cylinder(&m, lt_base + rot_y({sx, 3.74, sz}, lt_yaw), 0.085, 0.078, 1.21, 12, cinn_lacq)
			}
		}
		add_beveled_box(&m, lt_base + Vec3{0, 4.02, 0}, {2.08, 0.44, 2.08}, lt_yaw, 0.016, dark_wood)
		add_beveled_box(&m, lt_base + Vec3{0, 4.38, 0}, {2.04, 0.14, 2.04}, lt_yaw, 0.014, cinn_lacq)
		add_pavilion_curved_roof(&m, lt_base + Vec3{0, 4.44, 0}, lt_yaw, 1.72, 1.18, tile_roof, ridge_trim, dark_wood, brass_col, true)
		for sx in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				add_eave_wind_bell(&m, lt_base + rot_y({sx * 2.646, 3.2714, sz * 2.646}, lt_yaw), lt_yaw, 0.96, sx * sz * 0.31)
				add_eave_wind_bell(&m, lt_base + rot_y({sx * 1.8232, 4.7462, sz * 1.8232}, lt_yaw), lt_yaw, 0.84, sx * sz * 0.31)
			}
		}
		add_arch_hanging_lantern(&m, lt_base + Vec3{0, 2.82, 0}, 0.28, 0.20, lt_yaw, dark_wood, brass_col, lantern_em, cinnabar)

		// Pass-4 Zenith Liangting Pavilion Masterwork (Agent 040 + Agent 032):
		// 36 pierced lotus gualuo eave pendants, hexagonal carved zaojing ceiling coffer dome & SHAN YUE plaque/couplets!
		{
			cedar_lt := Vec4{0.385, 0.185, 0.082, MAT_WOOD}
			gilt_lt  := Vec4{0.625, 0.365, 0.135, MAT_GLAZED}
			PL :: proc(b: Vec3, yaw: f32, q: Vec3) -> Vec3 { return b + rot_y(q, yaw) }

			// 1. Pierced lotus gualuo eave fascia (4 bays x 9 pendants = 36 pendants, empty apertures)
			sec_g := [8][2]f32{
				{1.00, -0.012}, {1.00,  0.012}, {0.93,  0.020}, {0.68,  0.020},
				{0.61,  0.012}, {0.61, -0.012}, {0.68, -0.020}, {0.93, -0.020},
			}
			GP_N :: 32
			for bk in 0 ..< 4 {
				byaw := lt_yaw + f32(bk) * math.PI * 0.5
				for j in -4 ..= 4 {
					cx := 0.260 * f32(j)
					p_ring: [8][GP_N]Vec3
					p_ctr:  [GP_N]Vec3
					for i in 0 ..< GP_N {
						a := math.TAU * f32(i) / f32(GP_N)
						ca, sa := math.cos(a), math.sin(a)
						qx := 0.115 * ca * (1.0 + 0.24 * sa)
						qy := 0.128 * sa
						p_ctr[i] = PL(lt_base, byaw, {cx + 0.805 * qx, 2.666 + 0.805 * qy, 1.380})
						for si in 0 ..< 8 {
							hh, zz := sec_g[si][0], sec_g[si][1]
							p_ring[si][i] = PL(lt_base, byaw, {cx + hh * qx, 2.666 + hh * qy, 1.380 + zz})
						}
					}
					for si in 0 ..< 8 {
						sn := (si + 1) % 8
						fc := (si == 3 || si == 4 || si == 5) ? gilt_lt : cedar_lt
						for i in 0 ..< GP_N {
							in_i := (i + 1) % GP_N
							qa, qb, qc, qd := p_ring[si][i], p_ring[si][in_i], p_ring[sn][in_i], p_ring[sn][i]
							cm := (p_ctr[i] + p_ctr[in_i]) * 0.5
							z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), fc)
						}
					}
				}
			}

			// 2. Hexagonal carved ceiling coffer dome (zaojing) inside the 4-column ceiling
			emit_chamfer_beam :: proc(m: ^Mesh_Data, p0, p1: Vec3, bw, bh, ch: f32, col: Vec4) {
				dv := p1 - p0
				dl2 := mesh_dot(dv, dv)
				if dl2 < 1e-8 { return }
				T := dv / math.sqrt(dl2)
				ref := (abs(T.y) < 0.92) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				U := vec3_norm(vec3_cross(T, ref))
				V := vec3_cross(U, T)
				hw, hh := bw * 0.5, bh * 0.5
				cc := min(ch, min(hw, hh) * 0.45)
				oct := [8][2]f32{
					{-hw + cc, -hh}, { hw - cc, -hh}, { hw, -hh + cc}, { hw,  hh - cc},
					{ hw - cc,  hh}, {-hw + cc,  hh}, {-hw,  hh - cc}, {-hw, -hh + cc},
				}
				r0, r1: [8]Vec3
				for k in 0 ..< 8 {
					off := U * oct[k][0] + V * oct[k][1]
					r0[k] = p0 + off
					r1[k] = p1 + off
				}
				cm := (p0 + p1) * 0.5
				for k in 0 ..< 8 {
					kn := (k + 1) % 8
					qa, qb, qc, qd := r0[k], r0[kn], r1[kn], r1[k]
					z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), col)
					z2_emit_tri_flat(m, p0, r0[kn], r0[k], -T, col)
					z2_emit_tri_flat(m, p1, r1[k], r1[kn],  T, col)
				}
			}

			hex_r := [5]f32{0.235, 0.455, 0.705, 0.965, 1.175}
			hex_y := [5]f32{3.215, 3.155, 3.095, 3.035, 2.975}
			hex_p: [5][6]Vec3
			for ri in 0 ..< 5 {
				for hi in 0 ..< 6 {
					a := f32(hi) * math.TAU / 6.0
					hex_p[ri][hi] = PL(lt_base, lt_yaw, {hex_r[ri] * math.cos(a), hex_y[ri], hex_r[ri] * math.sin(a)})
				}
			}
			for ri in 0 ..< 5 {
				for hi in 0 ..< 6 {
					hn := (hi + 1) % 6
					d_ext := vec3_norm(hex_p[ri][hn] - hex_p[ri][hi]) * 0.012
					emit_chamfer_beam(&m, hex_p[ri][hi] - d_ext, hex_p[ri][hn] + d_ext, 0.054, 0.068, 0.009, cedar_lt)
				}
			}
			for ri in 0 ..< 4 {
				for hi in 0 ..< 6 {
					emit_chamfer_beam(&m, hex_p[ri][hi], hex_p[ri + 1][hi], 0.046, 0.058, 0.007, cedar_lt)
				}
			}
			for bk in 0 ..< 4 {
				byaw := lt_yaw + f32(bk) * math.PI * 0.5
				emit_chamfer_beam(&m, PL(lt_base, byaw, {0, 2.942, 0.980}), PL(lt_base, byaw, {0, 2.895, 1.390}), 0.060, 0.072, 0.008, cedar_lt)
			}
			// Central cedar ceiling eye + gilt underside concentric hex rib
			add_cylinder(&m, lt_base + Vec3{0, 3.221, 0}, 0.242, 0.242, 0.032, 6, cedar_lt)
			for hi in 0 ..< 6 {
				a0 := f32(hi) * math.TAU / 6.0
				a1 := f32((hi + 1) % 6) * math.TAU / 6.0
				emit_chamfer_beam(&m, PL(lt_base, lt_yaw, {0.165 * math.cos(a0), 3.202, 0.165 * math.sin(a0)}), PL(lt_base, lt_yaw, {0.165 * math.cos(a1), 3.202, 0.165 * math.sin(a1)}), 0.022, 0.024, 0.004, gilt_lt)
			}

			// 3. Road-facing SHAN YUE horizontal plaque & vertical couplet boards
			z2_add_biane_yinglian(
				&m,
				lt_base,
				lt_yaw,
				{-1, 0, 0},
				{2.880, 1.530, 1.580, 0.360},
				{1.380, 1.380, 1.675, 1.650},
				{0.214, 0.137, 0.016, 0.018},
				"5158/24282888/8488",
				"212818/21818878/2484/2787",
				false,
				true,
			)
		}
	}

	// =========================================================================
	// VILLAGE SQUARE STONE WELL ({-0.5, wl_y, 34.5}):
	// 36 Weathered Mossy Curved Annular Ashlar Courses with Rope-Worn Stone Lip,
	// S-Scroll Wooden Knee Braces, Pierced Gable Fretwork, Iron-Strapped Windlass,
	// Taut Descending Hemp Rope & 16-Stave Beveled Oak Bucket!
	// =========================================================================
	{
		wl_x: f32 = -0.5
		wl_z: f32 = 34.5
		wl_y := terrain_height(wl_x, wl_z)
		wl_b := Vec3{wl_x, wl_y, wl_z}
		wl_yaw: f32 = 0.15

		// Grounded stone paving apron (-0.58m) + smooth hollow inner well liner (r = 0.62..0.65)
		add_cylinder(&m, wl_b + Vec3{0, -0.58, 0}, 1.44, 1.34, 0.65, 32, stone_dark)
		inner_liner := [4][2]f32{{0.65, 0.05}, {0.65, 0.81}, {0.62, 0.81}, {0.62, 0.05}}
		add_lathe(&m, wl_b, inner_liner[:], 32, Vec4{0.26, 0.30, 0.29, MAT_COBBLE}, false, false)

		// 3 staggered courses x 12 organic warm weathered limestone/granite ashlar blocks (36 blocks)
		// with recessed dark mortar bevel joints, subtle base/crevice moss & smooth rope-worn stone lip!
		well_courses := [3][4]f32{
			{0.070, 0.314, 0.650, 0.935},
			{0.314, 0.558, 0.650, 0.905},
			{0.558, 0.812, 0.650, 0.935},
		}
		w_pal := [6]Vec3{
			{0.493, 0.457, 0.396}, {0.535, 0.493, 0.423}, {0.466, 0.447, 0.405},
			{0.558, 0.518, 0.451}, {0.482, 0.452, 0.416}, {0.518, 0.477, 0.408},
		}
		w_idx := [3][12]int{
			{2, 0, 0, 4, 1, 5, 2, 2, 5, 0, 4, 1},
			{1, 4, 5, 3, 3, 0, 2, 5, 1, 1, 4, 0},
			{3, 5, 1, 1, 4, 3, 0, 5, 5, 2, 1, 3},
		}
		w_mortar := Vec3{0.218, 0.199, 0.171}
		w_moss   := Vec3{0.245, 0.292, 0.183}
		ws_step :: proc(x: f32) -> f32 {
			c := clamp(x, f32(0.0), f32(1.0))
			return c * c * (3.0 - 2.0 * c)
		}
		u_fracs := [13]f32{0.0, 0.009, 0.029, 0.15, 0.32, 0.425, 0.5, 0.575, 0.68, 0.85, 0.971, 0.991, 1.0}
		da: f32 = math.TAU / 12.0

		for ci in 0 ..< 3 {
			h0, h1, ri, ro := well_courses[ci][0], well_courses[ci][1], well_courses[ci][2], well_courses[ci][3]
			e: f32 = 0.012
			for bi in 0 ..< 12 {
				a0 := wl_yaw + (f32(bi) + 0.5 * f32(ci % 2)) * da + 0.021 * math.sin(2.617993878 * f32(bi % 12) + 1.71 * f32(ci))
				a1 := wl_yaw + (f32(bi + 1) + 0.5 * f32(ci % 2)) * da + 0.021 * math.sin(2.617993878 * f32((bi + 1) % 12) + 1.71 * f32(ci))
				has_groove := (ci == 2 && (bi == 0 || bi == 6))
				c_base := w_pal[w_idx[ci][bi]] * (1.0 + 0.019 * math.sin(7.13 * f32(bi) + 3.81 * f32(ci)) + 0.025 * f32(ci))

				AS :: 12
				P_blk:   [AS + 1][12]Vec3
				C_blk:   [AS + 1][12]Vec3
				R_prof:  [AS + 1][12]f32
				Y_prof:  [AS + 1][12]f32
				ang_arr: [AS + 1]f32

				for j in 0 ..= AS {
					u := u_fracs[j]
					ang := a0 + (a1 - a0) * u
					ang_arr[j] = ang
					d := min(u, 1.0 - u)
					J := 1.0 - ws_step((d - 0.009) / 0.020)
					q := 0.0022 * (0.5 + 0.5 * math.sin(17.0 * ang + 2.31 * f32(ci)))
					R := ro - 0.009 * J - q * (1.0 - J)
					H := h1 - 0.005 * J
					G: f32 = has_groove ? (0.018 * (1.0 - ws_step(abs(u - 0.5) / 0.18))) : 0.0

					prof := [12][2]f32{
						{ri, h0 + e}, {ri + e, h0}, {R - e, h0}, {R, h0 + e},
						{R, h0 + 0.041}, {R, h0 + 0.103}, {R, H - 0.043}, {R, H - e},
						{R - e, H}, {ri + 0.092, H - 0.18 * G}, {ri + e, H - G}, {ri, H - e - G},
					}
					sa, ca := math.sin(ang), math.cos(ang)
					for k in 0 ..< 12 {
						rr, yy := prof[k][0], prof[k][1]
						R_prof[j][k] = rr
						Y_prof[j][k] = yy
						P_blk[j][k] = wl_b + Vec3{rr * sa, yy, rr * ca}

						T_m := 1.0 - ws_step((yy - 0.082) / 0.145)
						D_m := ws_step((0.067 - d) / 0.058)
						A_m := math.sin(13.0 * ang + 19.0 * yy) + 0.47 * math.sin(31.0 * ang - 27.0 * yy)
						W_m: f32 = (k >= 2 && k <= 7) ? clamp((0.54 * T_m + 0.24 * D_m * (1.0 - ws_step((yy - 0.12) / 0.50))) * ws_step((A_m + 0.48) / 1.06), f32(0.0), f32(0.61)) : 0.0
						face := lerp_vec3(c_base * (1.0 + 0.012 * math.sin(23.0 * ang + 11.0 * yy)), w_moss, W_m)
						rgb := face
						if k >= 2 && k <= 10 {
							rgb = lerp_vec3(rgb, w_mortar, 0.84 * J)
						}
						if k == 2 || k == 3 {
							rgb = lerp_vec3(rgb, w_mortar, 0.24)
						}
						if k == 9 || k == 10 {
							rgb *= (1.0 + 0.055 * G / 0.018)
						}
						C_blk[j][k] = {clamp(rgb.x, 0.02, 1.0), clamp(rgb.y, 0.02, 1.0), clamp(rgb.z, 0.02, 1.0)}
					}
				}

				// Compute oriented area-weighted quad normals for smooth stone faces (j=3..9) & rope groove (k=8,9)
				quad_n: [AS][12]Vec3
				quad_w: [AS][12]Vec3
				for j in 0 ..< AS {
					am := 0.5 * (ang_arr[j] + ang_arr[j + 1])
					sam, cam := math.sin(am), math.cos(am)
					for k in 0 ..< 12 {
						kn := (k + 1) % 12
						dr := 0.5 * ((R_prof[j][kn] - R_prof[j][k]) + (R_prof[j + 1][kn] - R_prof[j + 1][k]))
						dy := 0.5 * ((Y_prof[j][kn] - Y_prof[j][k]) + (Y_prof[j + 1][kn] - Y_prof[j + 1][k]))
						exp_n := vec3_norm({dy * sam, -dr, dy * cam})
						qa, qb, qc, qd := P_blk[j][k], P_blk[j + 1][k], P_blk[j + 1][kn], P_blk[j][kn]
						raw := vec3_cross(qb - qa, qc - qa) + vec3_cross(qc - qa, qd - qa)
						if mesh_dot(raw, exp_n) < 0 { raw = -raw }
						quad_w[j][k] = raw
						quad_n[j][k] = (mesh_dot(raw, raw) > 1e-14) ? vec3_norm(raw) : exp_n
					}
				}

				for j in 0 ..< AS {
					for k in 0 ..< 12 {
						kn := (k + 1) % 12
						qa, qb, qc, qd := P_blk[j][k], P_blk[j + 1][k], P_blk[j + 1][kn], P_blk[j][kn]
						ca, cb, cc, cd := C_blk[j][k], C_blk[j + 1][k], C_blk[j + 1][kn], C_blk[j][kn]
						fn := quad_n[j][k]
						na, nb, nc, nd := fn, fn, fn, fn
						if j >= 3 && j <= 9 {
							// Smooth longitudinally across j=3..9 while keeping hard splits at mortar shoulders & profile chamfers
							wl := (j > 3) ? (quad_w[j - 1][k] + quad_w[j][k]) : quad_w[j][k]
							wr := (j < 9) ? (quad_w[j][k] + quad_w[j + 1][k]) : quad_w[j][k]
							nl := (mesh_dot(wl, wl) > 1e-14 && mesh_dot(wl, fn) > 0) ? vec3_norm(wl) : fn
							nr := (mesh_dot(wr, wr) > 1e-14 && mesh_dot(wr, fn) > 0) ? vec3_norm(wr) : fn
							na = nl; nd = nl
							nb = nr; nc = nr
							// Share smooth area-weighted normals across the inner-top rope-wear lip ridge k=9!
							if k == 8 {
								wgl := quad_w[j][8] + quad_w[j][9] + ((j > 3) ? (quad_w[j - 1][8] + quad_w[j - 1][9]) : Vec3{})
								wgr := quad_w[j][8] + quad_w[j][9] + ((j < 9) ? (quad_w[j + 1][8] + quad_w[j + 1][9]) : Vec3{})
								if mesh_dot(wgl, wgl) > 1e-14 && mesh_dot(wgl, fn) > 0 { nd = vec3_norm(wgl) }
								if mesh_dot(wgr, wgr) > 1e-14 && mesh_dot(wgr, fn) > 0 { nc = vec3_norm(wgr) }
							} else if k == 9 {
								wgl := quad_w[j][8] + quad_w[j][9] + ((j > 3) ? (quad_w[j - 1][8] + quad_w[j - 1][9]) : Vec3{})
								wgr := quad_w[j][8] + quad_w[j][9] + ((j < 9) ? (quad_w[j + 1][8] + quad_w[j + 1][9]) : Vec3{})
								if mesh_dot(wgl, wgl) > 1e-14 && mesh_dot(wgl, fn) > 0 { na = vec3_norm(wgl) }
								if mesh_dot(wgr, wgr) > 1e-14 && mesh_dot(wgr, fn) > 0 { nb = vec3_norm(wgr) }
							}
						}
						raw1 := vec3_cross(qb - qa, qc - qa)
						if mesh_dot(raw1, raw1) < 1e-14 { continue }
						q_base := u32(len(m.verts))
						append(
							&m.verts,
							Vertex3D{qa, na, {ca.x, ca.y, ca.z, MAT_COBBLE}, {0, 0}},
							Vertex3D{qb, nb, {cb.x, cb.y, cb.z, MAT_COBBLE}, {0, 0}},
							Vertex3D{qc, nc, {cc.x, cc.y, cc.z, MAT_COBBLE}, {0, 0}},
							Vertex3D{qd, nd, {cd.x, cd.y, cd.z, MAT_COBBLE}, {0, 0}},
						)
						if mesh_dot(raw1, fn) >= 0 {
							append(&m.indices, q_base + 0, q_base + 1, q_base + 2, q_base + 0, q_base + 2, q_base + 3)
						} else {
							append(&m.indices, q_base + 0, q_base + 2, q_base + 1, q_base + 0, q_base + 3, q_base + 2)
						}
					}
				}
			}
		}

		// Grounded chamfered timber well-frame posts + 21-station cubic-Bezier S-scroll knee braces + dougong + pierced gable fret!
		for sx in ([2]f32{-1.08, 1.08}) {
			pp := wl_b + rot_y({sx, 0, 0}, wl_yaw)
			add_grounded_box(&m, pp, 0.26, 0.26, wl_y + 0.14, wl_y - 0.58, wl_yaw, stone_dark)
			add_beveled_box(&m, wl_b + rot_y({sx, 1.25, 0}, wl_yaw), {0.17, 2.38, 0.17}, wl_yaw, 0.016, dark_wood)

			// Smooth 21-station cubic-Bezier carved S-scroll wooden knee brace!
			s_dir: f32 = (sx > 0) ? 1.0 : -1.0
			bA := Vec3{s_dir * 0.995, 1.885, 0}
			bB := Vec3{s_dir * 0.800, 1.955, 0}
			bC := Vec3{s_dir * 0.945, 2.285, 0}
			bD := Vec3{s_dir * 0.540, 2.365, 0}
			br_pts: [21]Vec3
			br_r:   [21]f32
			for j in 0 ..= 20 {
				t := f32(j) / 20.0
				br_pts[j] = wl_b + rot_y(cubic_bezier(bA, bB, bC, bD, t), wl_yaw)
				br_r[j] = 0.036 + 0.012 * math.cos(math.TAU * t)
			}
			add_tube_path(&m, br_pts[:], br_r[:], 10, wood_col, true)

			// Sculpted interlocking dougong corbel cap atop each well post
			add_arch_dougong(&m, wl_b + rot_y({sx, 2.22, 0}, wl_yaw), wl_yaw + ((sx > 0) ? math.PI * 0.5 : -math.PI * 0.5), 0.65, dark_wood, mineral_acc)

			// Pierced carved wooden diamond-lattice gable screen above each well post
			gt := wl_b + rot_y({sx, 2.76,  0.00}, wl_yaw)
			gb := wl_b + rot_y({sx, 2.50,  0.00}, wl_yaw)
			gl := wl_b + rot_y({sx, 2.63, -0.22}, wl_yaw)
			gr := wl_b + rot_y({sx, 2.63,  0.22}, wl_yaw)
			add_cylinder_between(&m, gt, gr, 0.016, 0.016, 8, dark_wood, true)
			add_cylinder_between(&m, gr, gb, 0.016, 0.016, 8, dark_wood, true)
			add_cylinder_between(&m, gb, gl, 0.016, 0.016, 8, dark_wood, true)
			add_cylinder_between(&m, gl, gt, 0.016, 0.016, 8, dark_wood, true)
		}
		add_beveled_box(&m, wl_b + Vec3{0, 2.43, 0}, {2.60, 0.15, 0.18}, wl_yaw, 0.014, dark_wood)
		// Sweeping curved well canopy roof with fanned rafters, dishui, pierced gable/eave lotus fretwork & chiwen!
		add_qing_curved_roof(&m, wl_b + Vec3{0, 2.46, 0}, wl_yaw, 1.58, 1.08, 0.64, tile_roof, ridge_trim, dark_wood, true, true, true)

		// Pass-4 Zenith HERO Village Well Windlass Masterwork (Agent 028):
		// 64-sector turned hardwood lulu drum, 24-turn 1,153-station fluted hemp rope coil + drop,
		// forged iron S-crank + turned wooden grip + 20-tooth ratchet & pawl, 20-stave hollow oak bucket
		// with 3x64-sector forged-iron hoops, arched iron bail & 3 glistening falling water droplets!
		{
			PW :: proc(b: Vec3, yaw: f32, q: Vec3) -> Vec3 { return b + rot_y(q, yaw) }
			oak_w    := wood_col
			walnut_w := Vec4{0.255, 0.132, 0.064, MAT_WOOD}
			steel_w  := Vec4{0.315, 0.335, 0.340, MAT_GLAZED}
			wet_w    := Vec4{0.165, 0.405, 0.420, MAT_GLAZED}

			// 1. 64-sector X-lathe turned lulu roller drum (symmetric profile, center ring emitted once)
			half_p := [16][2]f32{
				{0.000, 0.118}, {0.292, 0.118}, {0.300, 0.121}, {0.308, 0.137},
				{0.316, 0.145}, {0.328, 0.145}, {0.336, 0.140}, {0.344, 0.123},
				{0.352, 0.115}, {0.366, 0.115}, {0.374, 0.125}, {0.386, 0.125},
				{0.394, 0.110}, {0.416, 0.096}, {0.440, 0.084}, {0.995, 0.084},
			}
			full_p: [31][2]f32
			for i in 0 ..< 15 {
				full_p[i] = {-half_p[15 - i][0], half_p[15 - i][1]}
			}
			full_p[15] = half_p[0]
			for i in 1 ..< 16 {
				full_p[15 + i] = half_p[i]
			}
			LN_w :: 64
			for bi in 0 ..< 30 {
				x0, r0 := full_p[bi][0], full_p[bi][1]
				x1, r1 := full_p[bi + 1][0], full_p[bi + 1][1]
				dx, dr := x1 - x0, r1 - r0
				axm := abs(0.5 * (x0 + x1))
				bc := (axm >= 0.344 && axm <= 0.366) ? walnut_w : oak_w
				d_off := u32(len(m.verts))
				for i in 0 ..< LN_w {
					a := math.TAU * f32(i) / f32(LN_w)
					ca, sa := math.cos(a), math.sin(a)
					n := vec3_norm(rot_y({-dr, dx * ca, dx * sa}, wl_yaw))
					append(&m.verts,
						Vertex3D{PW(wl_b, wl_yaw, {x0, 1.56 + r0 * ca, r0 * sa}), n, bc, {0, 0}},
						Vertex3D{PW(wl_b, wl_yaw, {x1, 1.56 + r1 * ca, r1 * sa}), n, bc, {0, 1}},
					)
				}
				for i in 0 ..< LN_w {
					in_i := (i + 1) % LN_w
					ia := d_off + u32(i * 2)
					ib := ia + 1
					ic := d_off + u32(in_i * 2 + 1)
					id := d_off + u32(in_i * 2)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			// 48-sector iron reinforcement sleeves on drum shoulders and journal ends
			for sgn in ([2]f32{-1.0, 1.0}) {
				add_cylinder_between(&m, PW(wl_b, wl_yaw, {sgn * 0.371, 1.56, 0}), PW(wl_b, wl_yaw, {sgn * 0.389, 1.56, 0}), 0.129, 0.129, 48, iron_col, true)
				add_cylinder_between(&m, PW(wl_b, wl_yaw, {sgn * 0.925, 1.56, 0}), PW(wl_b, wl_yaw, {sgn * 0.993, 1.56, 0}), 0.099, 0.099, 48, iron_col, true)
			}

			// 2. Continuous 24-turn fluted 3-strand coiled hemp rope helix (1,153 + 36 lead-out + 20 drop = 1,209 stations!)
			{
				TOT_R :: 1153 + 36 + 20
				r_ctr := make([]Vec3, TOT_R, context.temp_allocator)
				r_ang := make([]f32, TOT_R, context.temp_allocator)
				idx_r := 0
				for i in 0 ..< 1153 {
					t := f32(i) / 48.0
					a := math.TAU * t
					r_ctr[idx_r] = PW(wl_b, wl_yaw, {-0.288 + 0.024 * t, 1.56 - 0.129 * math.cos(a), 0.129 * math.sin(a)})
					r_ang[idx_r] = a
					idx_r += 1
				}
				for i in 1 ..= 36 {
					t := 24.0 + 0.75 * f32(i) / 36.0
					a := math.TAU * t
					r_ctr[idx_r] = PW(wl_b, wl_yaw, {0.288 + 0.024 * (t - 24.0), 1.56 - 0.129 * math.cos(a), 0.129 * math.sin(a)})
					r_ang[idx_r] = a
					idx_r += 1
				}
				d0 := PW(wl_b, wl_yaw, {0.306, 1.560, -0.129})
				d1 := PW(wl_b, wl_yaw, {0.306, 1.445, -0.129})
				d2 := PW(wl_b, wl_yaw, {0.165, 1.338, -0.129})
				d3 := PW(wl_b, wl_yaw, {0.165, 1.235, -0.129})
				for i in 1 ..= 20 {
					u := f32(i) / 20.0
					r_ctr[idx_r] = cubic_bezier(d0, d1, d2, d3, u)
					r_ang[idx_r] = math.TAU * (24.75 + 0.45 * u)
					idx_r += 1
				}

				RS_r :: 10
				str_muls := [3]f32{0.87, 1.00, 1.08}
				t_prev := vec3_norm(r_ctr[1] - r_ctr[0])
				u_fr := vec3_norm(vec3_cross(t_prev, abs(t_prev.y) < 0.85 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}))
				v_fr := vec3_cross(t_prev, u_fr)
				r_off := u32(len(m.verts))
				for i in 0 ..< TOT_R {
					dp := r_ctr[min(i + 1, TOT_R - 1)] - r_ctr[max(i - 1, 0)]
					T := (mesh_dot(dp, dp) > 1e-12) ? vec3_norm(dp) : t_prev
					if i > 0 {
						up_p := u_fr - T * mesh_dot(u_fr, T)
						if mesh_dot(up_p, up_p) > 1e-10 {
							u_fr = vec3_norm(up_p)
						} else {
							u_fr = vec3_norm(vec3_cross(T, abs(T.y) < 0.85 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}))
						}
						v_fr = vec3_cross(T, u_fr)
					}
					a_h := r_ang[i]
					for j in 0 ..< RS_r {
						b := math.TAU * f32(j) / f32(RS_r)
						rr := 0.0114 + 0.0005 * math.cos(3.0 * b - 12.0 * a_h)
						rn := u_fr * math.cos(b) + v_fr * math.sin(b)
						mul := str_muls[j % 3]
						rc := Vec4{clamp(bamboo_col.x * mul, 0, 1), clamp(bamboo_col.y * mul, 0, 1), clamp(bamboo_col.z * mul, 0, 1), MAT_BAMBOO}
						append(&m.verts, Vertex3D{r_ctr[i] + rn * rr, vec3_norm(rn), rc, {0, 0}})
					}
					t_prev = T
				}
				for i in 0 ..< TOT_R - 1 {
					r0 := r_off + u32(i * RS_r)
					r1 := r_off + u32((i + 1) * RS_r)
					for j in 0 ..< RS_r {
						jn := (j + 1) % RS_r
						ia, ib, ic, id := r0 + u32(j), r0 + u32(jn), r1 + u32(jn), r1 + u32(j)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}

			// 3. Forged iron S-crank handle (32-step cubic sweep, 14-sided), hub, turned wooden grip, 20-tooth ratchet & pawl
			add_cylinder_between(&m, PW(wl_b, wl_yaw, {0.623, 1.56, 0}), PW(wl_b, wl_yaw, {0.687, 1.56, 0}), 0.103, 0.103, 32, iron_col, true)
			{
				c0 := PW(wl_b, wl_yaw, {0.655, 1.560,  0.000})
				c1 := PW(wl_b, wl_yaw, {0.655, 1.625, -0.145})
				c2 := PW(wl_b, wl_yaw, {0.655, 1.755,  0.145})
				c3 := PW(wl_b, wl_yaw, {0.655, 1.840,  0.000})
				cr_p: [33]Vec3
				cr_r: [33]f32
				for i in 0 ..= 32 {
					cr_p[i] = cubic_bezier(c0, c1, c2, c3, f32(i) / 32.0)
					cr_r[i] = 0.023
				}
				add_tube_path(&m, cr_p[:], cr_r[:], 14, iron_col, true)
			}
			add_cylinder_between(&m, PW(wl_b, wl_yaw, {0.648, 1.840, 0}), PW(wl_b, wl_yaw, {0.897, 1.840, 0}), 0.014, 0.014, 14, iron_col, true)
			// Turned 32-sector X-lathe hardwood crank grip
			grip_p := [8][2]f32{
				{0.677, 0.026}, {0.685, 0.038}, {0.699, 0.040}, {0.711, 0.033},
				{0.840, 0.030}, {0.853, 0.039}, {0.869, 0.039}, {0.883, 0.025},
			}
			for bi in 0 ..< 7 {
				x0, r0 := grip_p[bi][0], grip_p[bi][1]
				x1, r1 := grip_p[bi + 1][0], grip_p[bi + 1][1]
				dx, dr := x1 - x0, r1 - r0
				g_off := u32(len(m.verts))
				for i in 0 ..< 32 {
					a := math.TAU * f32(i) / 32.0
					ca, sa := math.cos(a), math.sin(a)
					n := vec3_norm(rot_y({-dr, dx * ca, dx * sa}, wl_yaw))
					append(&m.verts,
						Vertex3D{PW(wl_b, wl_yaw, {x0, 1.840 + r0 * ca, r0 * sa}), n, oak_w, {0, 0}},
						Vertex3D{PW(wl_b, wl_yaw, {x1, 1.840 + r1 * ca, r1 * sa}), n, oak_w, {0, 1}},
					)
				}
				for i in 0 ..< 32 {
					in_i := (i + 1) % 32
					ia := g_off + u32(i * 2)
					ib := ia + 1
					ic := g_off + u32(in_i * 2 + 1)
					id := g_off + u32(in_i * 2)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			// 20-tooth extruded ratchet wheel (x = 0.865..0.899, bore r = 0.082) + 12 steel rivets + pawl
			{
				RT_N :: 80
				fracs := [4]f32{0.0, 0.16, 0.82, 0.94}
				rads  := [4]f32{0.112, 0.136, 0.136, 0.112}
				p_lo, p_hi, b_lo, b_hi: [RT_N]Vec3
				pitch := f32(math.TAU / 20.0)
				for t_i in 0 ..< 20 {
					for f_i in 0 ..< 4 {
						idx := t_i * 4 + f_i
						a := (f32(t_i) + fracs[f_i]) * pitch
						ca, sa := math.cos(a), math.sin(a)
						rr := rads[f_i]
						p_lo[idx] = PW(wl_b, wl_yaw, {0.865, 1.56 + rr * ca, rr * sa})
						p_hi[idx] = PW(wl_b, wl_yaw, {0.899, 1.56 + rr * ca, rr * sa})
						b_lo[idx] = PW(wl_b, wl_yaw, {0.865, 1.56 + 0.082 * ca, 0.082 * sa})
						b_hi[idx] = PW(wl_b, wl_yaw, {0.899, 1.56 + 0.082 * ca, 0.082 * sa})
					}
				}
				nx_p := rot_y({1, 0, 0}, wl_yaw)
				c_r := PW(wl_b, wl_yaw, {0.882, 1.56, 0})
				for i in 0 ..< RT_N {
					in_i := (i + 1) % RT_N
					fc := (i % 4 == 1) ? steel_w : iron_col
					qa, qb, qc, qd := p_lo[i], p_lo[in_i], p_hi[in_i], p_hi[i]
					z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - c_r), fc)
					z2_emit_quad_flat(&m, b_lo[i], b_lo[in_i], p_lo[in_i], p_lo[i], -nx_p, iron_col)
					z2_emit_quad_flat(&m, p_hi[i], p_hi[in_i], b_hi[in_i], b_hi[i],  nx_p, iron_col)
				}
				for ri in 0 ..< 12 {
					a := math.TAU * f32(ri) / 12.0
					add_sphere(&m, PW(wl_b, wl_yaw, {0.901, 1.56 + 0.097 * math.cos(a), 0.097 * math.sin(a)}), 0.006, 4, 8, steel_w)
				}
				// Pawl X-pin & forged iron pawl blade
				add_cylinder_between(&m, PW(wl_b, wl_yaw, {0.873, 1.733, -0.075}), PW(wl_b, wl_yaw, {0.998, 1.733, -0.075}), 0.014, 0.014, 12, iron_col, true)
				pw_poly := [4][2]f32{{1.745, -0.082}, {1.721, -0.091}, {1.670, -0.008}, {1.698, 0.012}}
				pl_a, pl_b: [4]Vec3
				for i in 0 ..< 4 {
					pl_a[i] = PW(wl_b, wl_yaw, {0.876, pw_poly[i][0], pw_poly[i][1]})
					pl_b[i] = PW(wl_b, wl_yaw, {0.891, pw_poly[i][0], pw_poly[i][1]})
				}
				z2_emit_quad_flat(&m, pl_a[0], pl_a[1], pl_a[2], pl_a[3], -nx_p, iron_col)
				z2_emit_quad_flat(&m, pl_b[0], pl_b[3], pl_b[2], pl_b[1],  nx_p, iron_col)
				cm_p := PW(wl_b, wl_yaw, {0.8835, 1.708, -0.042})
				for i in 0 ..< 4 {
					in_i := (i + 1) % 4
					qa, qb, qc, qd := pl_a[i], pl_a[in_i], pl_b[in_i], pl_b[i]
					z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm_p), steel_w)
				}
			}

			// 4. Suspended 20-stave hollow oak well bucket with 3x64-sector iron hoops, 40-step bail & 3 falling water drops!
			B_loc := Vec3{0.165, 0.0, -0.129}
			B_w := PW(wl_b, wl_yaw, B_loc)
			st_loop := [8][2]f32{
				{0.144, 0.780}, {0.151, 0.788}, {0.193, 1.069}, {0.189, 1.080},
				{0.172, 1.080}, {0.169, 1.069}, {0.129, 0.788}, {0.132, 0.780},
			}
			for k in 0 ..< 20 {
				th0 := math.TAU * f32(k) / 20.0 + 0.003
				th1 := math.TAU * f32(k + 1) / 20.0 - 0.003
				rfac := 0.88 + 0.04 * f32((7 * k) % 5)
				sc := Vec4{clamp(oak_w.x * rfac, 0, 1), clamp(oak_w.y * rfac, 0, 1), clamp(oak_w.z * rfac, 0, 1), MAT_WOOD}
				st_pts: [5][8]Vec3
				for s_i in 0 ..= 4 {
					a := lerp_f32(th0, th1, f32(s_i) / 4.0)
					ca, sa := math.cos(a), math.sin(a)
					for p_i in 0 ..< 8 {
						st_pts[s_i][p_i] = PW(wl_b, wl_yaw, B_loc + {st_loop[p_i][0] * ca, st_loop[p_i][1], st_loop[p_i][0] * sa})
					}
				}
				for s_i in 0 ..< 4 {
					am := lerp_f32(th0, th1, (f32(s_i) + 0.5) / 4.0)
					c_st := PW(wl_b, wl_yaw, B_loc + {0.160 * math.cos(am), 0.930, 0.160 * math.sin(am)})
					for p_i in 0 ..< 8 {
						pn := (p_i + 1) % 8
						qa, qb, qc, qd := st_pts[s_i][p_i], st_pts[s_i + 1][p_i], st_pts[s_i + 1][pn], st_pts[s_i][pn]
						z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - c_st), sc)
					}
				}
				// Close both radial stave cheeks
				t0 := rot_y({math.sin(th0), 0, -math.cos(th0)}, wl_yaw)
				t1 := rot_y({-math.sin(th1), 0, math.cos(th1)}, wl_yaw)
				c0_k := PW(wl_b, wl_yaw, B_loc + {0.160 * math.cos(th0), 0.930, 0.160 * math.sin(th0)})
				c1_k := PW(wl_b, wl_yaw, B_loc + {0.160 * math.cos(th1), 0.930, 0.160 * math.sin(th1)})
				for p_i in 0 ..< 8 {
					pn := (p_i + 1) % 8
					z2_emit_tri_flat(&m, c0_k, st_pts[0][pn], st_pts[0][p_i], t0, sc)
					z2_emit_tri_flat(&m, c1_k, st_pts[4][p_i], st_pts[4][pn], t1, sc)
				}
			}
			// Recessed 48-sector walnut floor (bucket mouth stays open!)
			add_cylinder(&m, B_w + Vec3{0, 0.790, 0}, 0.136, 0.136, 0.022, 48, walnut_w)
			// 3 x 64-sector closed annular forged-iron hoops
			hoop_off := [6][2]f32{{-0.002, 0.0}, {0.005, 0.0}, {0.008, 0.003}, {0.008, 0.021}, {0.005, 0.024}, {-0.002, 0.024}}
			for y0 in ([3]f32{0.827, 0.946, 1.035}) {
				HN_w :: 64
				for bi in 0 ..< 6 {
					bn := (bi + 1) % 6
					ya := y0 + hoop_off[bi][1]
					yb := y0 + hoop_off[bn][1]
					ra := 0.151 + 0.042 * (ya - 0.788) / 0.281 + hoop_off[bi][0]
					rb := 0.151 + 0.042 * (yb - 0.788) / 0.281 + hoop_off[bn][0]
					dr, dy := rb - ra, yb - ya
					h_off := u32(len(m.verts))
					for i in 0 ..< HN_w {
						a := math.TAU * f32(i) / f32(HN_w)
						ca, sa := math.cos(a), math.sin(a)
						n := vec3_norm({dy * ca, -dr, dy * sa})
						append(&m.verts,
							Vertex3D{B_w + {ra * ca, ya, ra * sa}, n, iron_col, {0, 0}},
							Vertex3D{B_w + {rb * ca, yb, rb * sa}, n, iron_col, {0, 1}},
						)
					}
					for i in 0 ..< HN_w {
						in_i := (i + 1) % HN_w
						ia := h_off + u32(i * 2)
						ib := ia + 1
						ic := h_off + u32(in_i * 2 + 1)
						id := h_off + u32(in_i * 2)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}
			// 40-step 12-sided forged iron bail handle + twin X-pin bosses
			bail_p: [41]Vec3
			bail_r: [41]f32
			for bi in 0 ..= 40 {
				a := math.PI * f32(bi) / 40.0
				bail_p[bi] = PW(wl_b, wl_yaw, B_loc + {0.195 * math.cos(a), 1.052 + 0.183 * math.sin(a), 0})
				bail_r[bi] = 0.010
			}
			add_tube_path(&m, bail_p[:], bail_r[:], 12, iron_col, true)
			for xs in ([2]f32{-0.193, 0.193}) {
				add_cylinder_between(&m, PW(wl_b, wl_yaw, B_loc + {xs - 0.014, 1.052, 0}), PW(wl_b, wl_yaw, B_loc + {xs + 0.014, 1.052, 0}), 0.021, 0.021, 12, iron_col, true)
			}
			// 3 glistening wet water droplets falling toward the well water (y = 0.440 untouched!)
			drops := [3][4]f32{{0.112, 0.764, 0.091, 1.00}, {0.112, 0.684, 0.091, 0.72}, {-0.103, 0.607, -0.096, 0.55}}
			dp_base := [4][2]f32{{0.008, -0.012}, {0.010, -0.004}, {0.007, 0.006}, {0.003, 0.015}}
			for drp in drops {
				dc := PW(wl_b, wl_yaw, B_loc + {drp[0], drp[1], drp[2]})
				ds := drp[3]
				dp_s: [4][2]f32
				for k in 0 ..< 4 { dp_s[k] = {dp_base[k][0] * ds, dp_base[k][1] * ds} }
				add_lathe(&m, dc, dp_s[:], 12, wet_w, false, false)
				p_bot := dc + Vec3{0, -0.016 * ds, 0}
				p_top := dc + Vec3{0,  0.023 * ds, 0}
				for i in 0 ..< 12 {
					a0 := math.TAU * f32(i) / 12.0
					a1 := math.TAU * f32((i + 1) % 12) / 12.0
					z2_emit_tri_flat(&m, p_bot, dc + {dp_s[0][0] * math.cos(a0), dp_s[0][1], dp_s[0][0] * math.sin(a0)}, dc + {dp_s[0][0] * math.cos(a1), dp_s[0][1], dp_s[0][0] * math.sin(a1)}, {0, -1, 0}, wet_w)
					z2_emit_tri_flat(&m, p_top, dc + {dp_s[3][0] * math.cos(a1), dp_s[3][1], dp_s[3][0] * math.sin(a1)}, dc + {dp_s[3][0] * math.cos(a0), dp_s[3][1], dp_s[3][0] * math.sin(a0)}, {0,  1, 0}, wet_w)
				}
			}
		}

		// Pass-4 Zenith HERO Village Well Wet Stone Apron, Carved Runoff Gutter, Crevice Moss,
		// Resting Oak Carrying Yoke & Hammered Copper Dipper (Agent 029)!
		{
			PA :: proc(b: Vec3, yaw: f32, q: Vec3) -> Vec3 { return b + rot_y(q, yaw) }
			RA :: proc(b: Vec3, yaw, r, h, a: f32) -> Vec3 { return b + rot_y({r * math.cos(a), h, r * math.sin(a)}, yaw) }

			da_a: f32 = math.TAU / 32.0
			u_samps := [13]f32{-1.0, -0.96, -0.89, -0.70, -0.45, -0.22, 0.0, 0.22, 0.45, 0.70, 0.89, 0.96, 1.0}
			r_prof  := [11][2]f32{
				{0.948, 0.071}, {0.948, 0.098}, {0.956, 0.109}, {0.969, 0.114}, {1.045, 0.111},
				{1.130, 0.107}, {1.210, 0.103}, {1.278, 0.099}, {1.305, 0.096}, {1.318, 0.088}, {1.322, 0.071},
			}
			ch_wts := [13]f32{0, 0, 0, 0, 0.16, 0.78, 1.0, 0.78, 0.16, 0, 0, 0, 0}

			// 1. 32 radial wet beveled stone apron slabs + sunken carved drainage gutter on slab i = 23 (-Z)
			slab11_p: [13][11]Vec3
			for i in 0 ..< 32 {
				ac := (f32(i) + 0.5) * da_a
				half := 0.5 * da_a - 0.0035
				is_gutter := (i == 23)
				base_rgb := w_pal[(5 * i + 2) % 6] * (0.76 + 0.035 * math.sin(3.71 * f32(i)))

				sl_p: [13][11]Vec3
				for j in 0 ..< 13 {
					u := u_samps[j]
					a := ac + half * u
					au := abs(u)
					edge_drop := 0.010 * ws_step((au - 0.89) / 0.11)
					for k in 0 ..< 11 {
						rr := r_prof[k][0]
						hh := r_prof[k][1]
						if k >= 1 && k <= 9 {
							hh -= edge_drop
						}
						if k >= 3 && k <= 8 {
							hh += 0.0012 * math.sin(17.0 * a + 29.0 * rr) * math.sin(math.PI * (rr - 0.969) / 0.336)
						}
						if is_gutter && k >= 2 && k <= 9 {
							cut := min(0.024 + 0.011 * (rr - 0.956) / 0.362, hh - 0.075)
							hh -= ch_wts[j] * max(cut, f32(0.0))
						}
						sl_p[j][k] = RA(wl_b, wl_yaw, rr, hh, a)
					}
				}
				if i == 11 {
					slab11_p = sl_p
				}
				if is_gutter {
					s2_add_well_gutter_weathering(&m, sl_p)
				}
				for j in 0 ..< 12 {
					for k in 0 ..< 10 {
						qa, qb, qc, qd := sl_p[j][k], sl_p[j + 1][k], sl_p[j + 1][k + 1], sl_p[j][k + 1]
						rgb := base_rgb
						if k >= 7 { rgb *= 0.79 }
						if is_gutter && k >= 2 && k <= 8 {
							if j >= 4 && j <= 7 {
								rgb = {0.204, 0.235, 0.218}
							} else if j == 3 || j == 8 {
								rgb = {0.307, 0.322, 0.291}
							}
						}
						en := Vec3{0, 1, 0}
						if k == 0 {
							en = rot_y({-math.cos(ac), 0, -math.sin(ac)}, wl_yaw)
						} else if k == 9 {
							en = rot_y({math.cos(ac), 0, math.sin(ac)}, wl_yaw)
						}
						z2_emit_quad_flat(&m, qa, qb, qc, qd, en, {rgb.x, rgb.y, rgb.z, MAT_COBBLE})
					}
				}
				// Close both angular slab ends with 9-triangle profile fans rooted at k = 0
				a_lo := ac - half
				a_hi := ac + half
				n_lo := rot_y({ math.sin(a_lo), 0, -math.cos(a_lo)}, wl_yaw)
				n_hi := rot_y({-math.sin(a_hi), 0,  math.cos(a_hi)}, wl_yaw)
				ec := Vec4{base_rgb.x * 0.84, base_rgb.y * 0.84, base_rgb.z * 0.84, MAT_COBBLE}
				for k in 1 ..< 10 {
					z2_emit_tri_flat(&m, sl_p[0][0], sl_p[0][k + 1], sl_p[0][k], n_lo, ec)
					z2_emit_tri_flat(&m, sl_p[12][0], sl_p[12][k], sl_p[12][k + 1], n_hi, ec)
				}
			}

			// 2. 30 sculpted moss cushions tucked into 10 radial apron mortar seams
			for si in ([10]int{2, 5, 9, 13, 17, 20, 23, 24, 28, 31}) {
				a := f32(si) * da_a
				for q in 0 ..< 3 {
					rc := 0.997 + 0.104 * f32(q)
					mc_rgb := w_moss * (0.72 + 0.08 * f32(q))
					mc := Vec4{mc_rgb.x, mc_rgb.y, mc_rgb.z, MAT_MATTE}
					vs := [5]f32{-1.0, -0.55, 0.0, 0.55, 1.0}
					mp: [9][5]Vec3
					for jj in 0 ..= 8 {
						ss := -1.0 + f32(jj) * 0.25
						rr := rc + 0.038 * ss
						for kk in 0 ..< 5 {
							vv := vs[kk]
							hh := 0.0715 + 0.006 * (1.0 - ss * ss) * (1.0 - vv * vv)
							mp[jj][kk] = RA(wl_b, wl_yaw, rr, hh, a + 0.0027 * vv)
						}
					}
					for jj in 0 ..< 8 {
						for kk in 0 ..< 4 {
							z2_emit_quad_flat(&m, mp[jj][kk], mp[jj + 1][kk], mp[jj + 1][kk + 1], mp[jj][kk + 1], {0, 1, 0}, mc)
						}
					}
				}
			}

			// 3. Resting 48-span oak water-carrying yoke leaning cleanly against +X well pillar's +Z face
			{
				apron_h_yoke: f32 = 0.109
				y_off_g := apron_h_yoke - 0.105 - 0.001
				YN_w :: 48
				YS_w :: 16
				yc: [YN_w + 1]Vec3
				for j in 0 ..= YN_w {
					t := f32(j) / f32(YN_w)
					yc[j] = PA(wl_b, wl_yaw, {1.035 + 0.020 * t, 0.105 + y_off_g + 1.115 * t, 0.345 - 0.239 * t + 0.045 * math.sin(math.PI * t)})
				}
				wz_ref := rot_y({0, 0, 1}, wl_yaw)
				y_pts := make([]Vec3, (YN_w + 1) * YS_w, context.temp_allocator)
				y_off := u32(len(m.verts))
				for j in 0 ..= YN_w {
					t := f32(j) / f32(YN_w)
					T := vec3_norm(yc[min(j + 1, YN_w)] - yc[max(j - 1, 0)])
					U := vec3_norm(vec3_cross(T, wz_ref))
					V := vec3_cross(T, U)
					ru := 0.029 + 0.009 * math.sin(math.PI * t)
					rv: f32 = 0.022
					end_mul: f32 = (j < 3 || j > YN_w - 3) ? 0.78 : 1.0
					for k in 0 ..< YS_w {
						phi := math.TAU * f32(k) / f32(YS_w)
						cp, sp := math.cos(phi), math.sin(phi)
						vp := yc[j] + U * (ru * cp) + V * (rv * sp)
						vn := vec3_norm(U * (cp / ru) + V * (sp / rv))
						y_pts[j * YS_w + k] = vp
						gm := (0.94 + 0.06 * math.cos(4.0 * phi)) * end_mul
						col := Vec4{0.405 * gm, 0.245 * gm, 0.124 * gm, MAT_WOOD}
						append(&m.verts, Vertex3D{vp, vn, col, {0, 0}})
					}
				}
				for j in 0 ..< YN_w {
					r0 := y_off + u32(j * YS_w)
					r1 := y_off + u32((j + 1) * YS_w)
					for k in 0 ..< YS_w {
						kn := (k + 1) % YS_w
						ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				y_ec := Vec4{0.405 * 0.78, 0.245 * 0.78, 0.124 * 0.78, MAT_WOOD}
				t_s := vec3_norm(yc[0] - yc[1])
				t_e := vec3_norm(yc[YN_w] - yc[YN_w - 1])
				for k in 0 ..< YS_w {
					kn := (k + 1) % YS_w
					z2_emit_tri_flat(&m, yc[0], y_pts[kn], y_pts[k], t_s, y_ec)
					z2_emit_tri_flat(&m, yc[YN_w], y_pts[YN_w * YS_w + k], y_pts[YN_w * YS_w + kn], t_e, y_ec)
				}
			}

			// 4. Hollow 32-sector hammered copper water dipper with ferrule & wooden handle leaning against pillar
			{
				apron_h_dip: f32 = 0.104
				d_off_g := apron_h_dip - 0.105 - 0.001
				D_w := PA(wl_b, wl_yaw, {1.158, 0.105 + d_off_g, 0.315})
				cop_out := Vec4{0.559, 0.293, 0.154, MAT_GLAZED}
				cop_lip := Vec4{0.716, 0.426, 0.223, MAT_GLAZED}
				cop_in  := Vec4{0.361, 0.195, 0.116, MAT_GLAZED}
				dip_p := [13][2]f32{
					{0.018, 0.000}, {0.035, 0.004}, {0.055, 0.017}, {0.068, 0.039}, {0.071, 0.060},
					{0.073, 0.067}, {0.069, 0.071}, {0.065, 0.067}, {0.063, 0.059}, {0.060, 0.041},
					{0.048, 0.024}, {0.031, 0.012}, {0.018, 0.009},
				}
				DN_w :: 32
				for bi in 0 ..< 12 {
					r0, y0 := dip_p[bi][0], dip_p[bi][1]
					r1, y1 := dip_p[bi + 1][0], dip_p[bi + 1][1]
					dr, dy := r1 - r0, y1 - y0
					bc := cop_out
					if bi == 5 || bi == 6 { bc = cop_lip } else if bi >= 7 { bc = cop_in }
					dp_off := u32(len(m.verts))
					for i in 0 ..< DN_w {
						a := math.TAU * f32(i) / f32(DN_w)
						ca, sa := math.cos(a), math.sin(a)
						n := vec3_norm({dy * ca, -dr, dy * sa})
						append(&m.verts,
							Vertex3D{D_w + {r0 * ca, y0, r0 * sa}, n, bc, {0, 0}},
							Vertex3D{D_w + {r1 * ca, y1, r1 * sa}, n, bc, {0, 1}},
						)
					}
					for i in 0 ..< DN_w {
						in_i := (i + 1) % DN_w
						ia := dp_off + u32(i * 2)
						ib := ia + 1
						ic := dp_off + u32(in_i * 2 + 1)
						id := dp_off + u32(in_i * 2)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				for i in 0 ..< DN_w {
					a0 := math.TAU * f32(i) / f32(DN_w)
					a1 := math.TAU * f32((i + 1) % DN_w) / f32(DN_w)
					z2_emit_tri_flat(&m, D_w, D_w + {0.018 * math.cos(a0), 0, 0.018 * math.sin(a0)}, D_w + {0.018 * math.cos(a1), 0, 0.018 * math.sin(a1)}, {0, -1, 0}, cop_out)
					z2_emit_tri_flat(&m, D_w + {0, 0.009, 0}, D_w + {0.018 * math.cos(a1), 0.009, 0.018 * math.sin(a1)}, D_w + {0.018 * math.cos(a0), 0.009, 0.018 * math.sin(a0)}, {0, 1, 0}, cop_in)
				}
				h0 := PA(wl_b, wl_yaw, {1.158, 0.161 + d_off_g, 0.253})
				h1 := PA(wl_b, wl_yaw, {1.139, 0.826 + d_off_g, 0.098})
				add_cylinder_between(&m, h0, h1, 0.012, 0.015, 16, wood_col, true)
				add_cylinder_between(&m, lerp_vec3(h0, h1, 0.015), lerp_vec3(h0, h1, 0.083), 0.0155, 0.0155, 16, cop_lip, true)
			}

			// 5. Pass-5 Singularity Well Micro-Craft: carved dragon tie-beam ends (batou),
			//    480-span spare coiled hemp rope on slab 11 & twin hanging brass-and-amber gable lanterns!
			s2_add_well_micro_craft(&m, wl_b, wl_yaw, slab11_p)
		}
	}

	// =========================================================================
	// VILLAGE ENTRANCE ARCHWAY (PAIFANG at z = +21.5):
	// Sculpted Coiled-Cloud Baogushi Drum Plinths, Pierced Lattice Transom Panels,
	// Multi-Tier 3D Tiled Roofs with Feiyan/Dishui/Chuilian/Chiwen/5 Zoushou,
	// Rich Dougong, Gilded Framed "茶村" Plaque & Flowing 3D Silk Banners!
	// =========================================================================
	{
		px := road_center_x(21.5)
		py_l := terrain_height(px - 3.2, 21.5)
		py_r := terrain_height(px + 3.2, 21.5)
		py := min(py_l, py_r)

		for sx in ([2]f32{-3.2, 3.2}) {
			p_gy := (sx < 0) ? py_l : py_r
			// PR #11 deeply grounded stepped stone pier base (strictly inside world.odin AABB {0.71, 0.83})
			add_grounded_box(&m, {px + sx, p_gy, 21.5}, 1.42, 1.66, p_gy + 0.24, p_gy - 0.65, 0, stone_dark)
			add_worn_tread_ex(&m, {px + sx, p_gy + 0.30, 21.5}, 0, 1.0, stone_trim, stone_dark, 0.69 / 0.945, 0.12 / 0.0275, 0.59 / 0.170, 0.005, false, false, true)
			// Sculpted coiled-cloud baogushi drum plinths front & rear (inside collision footprint sz = +/-0.51)
			for sz in ([2]f32{-0.51, 0.51}) {
				dc := Vec3{px + sx, p_gy + 0.72, 21.5 + sz}
				add_beveled_box(&m, dc - Vec3{0, 0.29, 0}, {0.54, 0.20, 0.60}, 0, 0.028, stone_dark)
				add_cylinder_between(&m, dc - Vec3{0.21, 0, 0}, dc + Vec3{0.21, 0, 0}, 0.31, 0.31, 24, stone_col)
				for side_d in ([2]f32{-1.0, 1.0}) {
					add_cylinder_between(&m, dc + Vec3{side_d * 0.21, 0, 0}, dc + Vec3{side_d * 0.235, 0, 0}, 0.286, 0.264, 24, stone_trim)
					// 3D Helical Coiled-Cloud Stone Relief carved onto outer face of each baogushi drum!
					coil: [25]Vec4
					for j in 0 ..= 24 {
						t := f32(j) / 24.0
						a := t * 8.8
						r := 0.035 + 0.182 * t
						coil[j] = {dc.x + side_d * 0.241, dc.y + r * math.cos(a), dc.z + r * math.sin(a), 0.012 + 0.009 * t}
					}
					add_smooth_sweep(&m, coil[:], 1.0, 0.0, 6, stone_hi, true, true)
					// Pass-4 Zenith: paired concentric carved stone relief rings on outer road-safe drum face only!
					if side_d * sx > 0 {
						add_arch_torus(&m, dc + Vec3{side_d * 0.237, 0, 0}, {0, 1, 0}, {0, 0, 1}, 0.238, 0.006, 64, 10, stone_trim)
						add_arch_torus(&m, dc + Vec3{side_d * 0.237, 0, 0}, {0, 1, 0}, {0, 0, 1}, 0.211, 0.004, 64, 10, stone_hi)
					}
				}
			}
			// Chamfered monolithic stone arch pillar with recessed dark panel grooves & knee brace
			add_beveled_box(&m, {px + sx, py + 2.25, 21.5}, {0.62, 4.50, 0.62}, 0, 0.036, stone_col)
			add_box(&m, {px + sx, py + 2.25, 21.5}, {0.64, 2.20, 0.24}, 0, stone_dark)
			add_beveled_box(&m, {px + sx, py + 3.68, 21.5}, {0.72, 0.16, 0.72}, 0, 0.018, stone_trim)
			add_cylinder_between(&m, {px + sx, py + 3.10, 21.5}, {px + sx * 0.72, py + 3.92, 21.5}, 0.098, 0.088, 12, dark_wood)
		}

		// Ornate crossbeams + PIERCED LATTICE TRANSOM PANELS flanking the central plaque backing!
		add_beveled_box(&m, {px, py + 3.95, 21.5}, {7.90, 0.44, 0.74}, 0, 0.020, stone_dark)
		add_beveled_box(&m, {px, py + 4.37, 21.5}, {2.84, 0.372, 0.70}, 0, 0.016, cinn_lacq)
		for side_t in ([2]f32{-1.0, 1.0}) {
			add_beveled_box(&m, {px + side_t * 3.67, py + 4.37, 21.5}, {0.18, 0.372, 0.70}, 0, 0.012, cinn_lacq)
			// Open carved wooden spindle lattice transom bay!
			for ti in 0 ..< 13 {
				tx := px + side_t * (1.50 + f32(ti) * 0.166)
				add_cylinder_between(&m, {tx, py + 4.184, 21.5}, {tx, py + 4.556, 21.5}, 0.025, 0.025, 8, dark_wood)
			}
			add_box(&m, {px + side_t * 2.50, py + 4.37, 21.5}, {2.12, 0.036, 0.048}, 0, cinn_lacq)
		}
		add_box(&m, {px, py + 4.16, 21.5}, {7.62, 0.048, 0.76}, 0, brass_col)
		add_box(&m, {px, py + 4.58, 21.5}, {7.56, 0.048, 0.76}, 0, brass_col)

		// Lower Tier: Rich row of 5 sculpted add_arch_dougong corbel sets + sweeping 3D-tiled roof with feiyan, chuilian & 5 zoushou!
		for bi in -2 ..= 2 {
			dx := f32(bi) * 1.48
			add_arch_dougong(&m, {px + dx, py + 4.52, 21.5}, 0.0, 0.94, dark_wood, mineral_acc)
		}
		add_qing_curved_roof(&m, {px, py + 4.78, 21.5}, 0, 4.72, 1.24, 0.94, tile_roof, ridge_trim, dark_wood, true, true, true)

		// Upper Staggered Central Pavilion Tier ("Chongyan" multi-tier crown!) with 3 dougong, feiyan, chuilian & chiwen!
		add_beveled_box(&m, {px, py + 5.76, 21.5}, {4.55, 0.64, 0.86}, 0, 0.016, cinn_lacq)
		add_beveled_box(&m, {px, py + 5.76, 21.5}, {3.85, 0.44, 0.90}, 0, 0.012, dark_wood)
		for bi in -1 ..= 1 {
			add_arch_dougong(&m, {px + f32(bi) * 1.38, py + 5.92, 21.5}, 0.0, 0.86, dark_wood, mineral_acc)
		}
		add_qing_curved_roof(&m, {px, py + 6.14, 21.5}, 0, 2.86, 1.06, 0.82, tile_roof, ridge_trim, dark_wood, false, true, true)

		// Inscribed red-and-gold central Paifang plaque backing on BOTH faces (glyphs upgraded to 3D brush calligraphy below!)
		for fz in ([2]f32{-1.0, 1.0}) {
			pz_face := 21.5 + fz * 0.44
			add_beveled_box(&m, {px, py + 4.22, pz_face}, {2.72, 0.72, 0.14}, 0, 0.018, cinn_lacq)
			add_beveled_box(&m, {px, py + 4.22, pz_face + fz * 0.072}, {2.44, 0.54, 0.032}, 0, 0.008, brass_col)
			add_beveled_box(&m, {px, py + 4.22, pz_face + fz * 0.085}, {2.24, 0.40, 0.020}, 0, 0.005, Vec4{0.26, 0.05, 0.03, MAT_GLAZED})
		}

		// Pass-3 Paifang Carved Queti Cloud-Scroll Brackets, Pierced Spandrels, Gilded Plaque Frame & Eave Wind-Bells!
		{
			O_pf := Vec3{px, py, 21.5}
			W_pf := Vec4{0.42, 0.155, 0.065, MAT_WOOD}
			G_pf := brass_col
			D_pf := dark_wood

			for s in ([2]f32{-1.0, 1.0}) {
				for f in ([2]f32{-1.0, 1.0}) {
					PP :: proc(O: Vec3, s, f, u, y, d: f32) -> Vec3 { return O + Vec3{s * (3.2 - u), y, f * d} }
					// 1. Queti carved cloud-scroll knee bracket spine (cubic Bezier elliptical sweep, 16 spans x 8 sectors)
					c0 := Vec2{0.29, 3.16}
					c1 := Vec2{0.54, 3.20}
					c2 := Vec2{0.63, 3.68}
					c3 := Vec2{1.24, 3.755}
					QS :: 16
					QR :: 8
					q_pts: [QS + 1][QR]Vec3
					q_ctr: [QS + 1]Vec3
					for i in 0 ..= QS {
						t := f32(i) / f32(QS)
						mt := 1.0 - t
						uv := c0 * (mt * mt * mt) + c1 * (3.0 * mt * mt * t) + c2 * (3.0 * mt * t * t) + c3 * (t * t * t)
						duv := (c1 - c0) * (3.0 * mt * mt) + (c2 - c1) * (6.0 * mt * t) + (c3 - c2) * (3.0 * t * t)
						tl := math.sqrt(duv.x * duv.x + duv.y * duv.y)
						tu := (tl > 1e-6) ? (duv / tl) : Vec2{1, 0}
						nu := Vec2{-tu.y, tu.x}
						q_ctr[i] = PP(O_pf, s, f, uv.x, uv.y, 0.145)
						rn := 0.082 - 0.032 * t
						for j in 0 ..< QR {
							a := math.TAU * f32(j) / f32(QR)
							off_n := nu * (rn * math.cos(a))
							q_pts[i][j] = PP(O_pf, s, f, uv.x + off_n.x, uv.y + off_n.y, 0.145 + 0.038 * math.sin(a))
						}
					}
					for i in 0 ..< QS {
						c_mid := 0.5 * (q_ctr[i] + q_ctr[i + 1])
						for j in 0 ..< QR {
							jn := (j + 1) % QR
							qa, qb, qc, qd := q_pts[i][j], q_pts[i + 1][j], q_pts[i + 1][jn], q_pts[i][jn]
							fc := (j == 1 || j == 2) ? D_pf : W_pf
							add_arch_quad(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - c_mid), fc)
						}
					}
					// Cloud volute spiral (24 spans, rectangular section, capped) + cheek anchor
					VS :: 24
					v_pts: [VS + 1][4]Vec3
					v_ctr: [VS + 1]Vec3
					for i in 0 ..= VS {
						t := f32(i) / f32(VS)
						a := 7.854 * t
						r := 0.155 - 0.119 * t
						ca, sa := math.cos(a), math.sin(a)
						cu := 0.635 + r * ca
						cy := 3.565 + r * sa
						tu := Vec2{-0.119 * ca - 7.854 * r * sa, -0.119 * sa + 7.854 * r * ca}
						tl := math.sqrt(tu.x * tu.x + tu.y * tu.y)
						nu := (tl > 1e-6) ? Vec2{-tu.y / tl, tu.x / tl} : Vec2{0, 1}
						hw_v := 0.023 - 0.011 * t
						hd_v: f32 = 0.014
						v_ctr[i] = PP(O_pf, s, f, cu, cy, 0.181)
						v_pts[i][0] = PP(O_pf, s, f, cu - nu.x * hw_v, cy - nu.y * hw_v, 0.181 - hd_v)
						v_pts[i][1] = PP(O_pf, s, f, cu + nu.x * hw_v, cy + nu.y * hw_v, 0.181 - hd_v)
						v_pts[i][2] = PP(O_pf, s, f, cu + nu.x * hw_v, cy + nu.y * hw_v, 0.181 + hd_v)
						v_pts[i][3] = PP(O_pf, s, f, cu - nu.x * hw_v, cy - nu.y * hw_v, 0.181 + hd_v)
					}
					for i in 0 ..< VS {
						cm := 0.5 * (v_ctr[i] + v_ctr[i + 1])
						for e in 0 ..< 4 {
							en := (e + 1) % 4
							qa, qb, qc, qd := v_pts[i][e], v_pts[i + 1][e], v_pts[i + 1][en], v_pts[i][en]
							add_arch_quad(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), W_pf)
						}
					}
					add_arch_quad(&m, v_pts[0][0], v_pts[0][1], v_pts[0][2], v_pts[0][3], vec3_norm(v_ctr[0] - v_ctr[1]), W_pf)
					add_arch_quad(&m, v_pts[VS][0], v_pts[VS][1], v_pts[VS][2], v_pts[VS][3], vec3_norm(v_ctr[VS] - v_ctr[VS - 1]), W_pf)
					add_box(&m, PP(O_pf, s, f, 0.715, 3.637, 0.175), {0.075, 0.215, 0.054}, 0, W_pf)

					// 2. Pierced diagonal wooden lattice spandrels across transom spindle bays
					for k in 0 ..< 12 {
						x0 := 1.50 + 0.166 * f32(k)
						x1 := x0 + 0.166
						q_sgn := f * ((k % 2 == 0) ? f32(1.0) : f32(-1.0))
						pA := O_pf + Vec3{s * x0, 4.37 + q_sgn * 0.159, f * 0.046}
						pB := O_pf + Vec3{s * x1, 4.37 - q_sgn * 0.159, f * 0.046}
						dir := pB - pA
						dl := math.sqrt(mesh_dot(dir, dir))
						if dl < 1e-5 { continue }
						T := dir / dl
						U := vec3_norm(vec3_cross(T, {0, 0, 1}))
						V := Vec3{0, 0, 1}
						hw_s: f32 = 0.0115
						hd_s: f32 = 0.026
						cs_a := [4]Vec3{pA - U * hw_s - V * hd_s, pA + U * hw_s - V * hd_s, pA + U * hw_s + V * hd_s, pA - U * hw_s + V * hd_s}
						cs_b := [4]Vec3{pB - U * hw_s - V * hd_s, pB + U * hw_s - V * hd_s, pB + U * hw_s + V * hd_s, pB - U * hw_s + V * hd_s}
						cm := 0.5 * (pA + pB)
						sc_col := (f > 0) ? W_pf : D_pf
						for e in 0 ..< 4 {
							en := (e + 1) % 4
							qa, qb, qc, qd := cs_a[e], cs_b[e], cs_b[en], cs_a[en]
							add_arch_quad(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), sc_col)
						}
						add_arch_quad(&m, cs_a[0], cs_a[1], cs_a[2], cs_a[3], -T, sc_col)
						add_arch_quad(&m, cs_b[0], cs_b[1], cs_b[2], cs_b[3],  T, sc_col)
					}

					// 3. Pass-4 High-Resolution Cast-Bronze Eave Wind-Bells under lower & upper Paifang roof corners!
					bell_a := qing_roof_pt(O_pf + {0, 4.78, 0}, 0, 4.72, 1.24, 0.94, 0.34, s, 1.0, f) - Vec3{0, 0.143, 0}
					z2_add_paifang_wind_bell(&m, bell_a, 0, 1.10, s * f * 0.31)
					bell_u := qing_roof_pt(O_pf + {0, 6.14, 0}, 0, 2.86, 1.06, 0.82, 0.34, s, 1.0, f) - Vec3{0, 0.143, 0}
					z2_add_paifang_wind_bell(&m, bell_u, 0, 0.88, s * f * 0.31)

					// 3B. Pass-4 Sculpted Stone Lion Masks (zhuchu) mounted above existing Paifang drum plinths (inside AABB!)
					p_gy := (s < 0) ? py_l : py_r
					lm_a := Vec3{px + s * 3.2, p_gy + 1.118, 21.5 + f * 0.455}
					z2_emit_ellipsoid(&m, lm_a, {0.226, 0.170, 0.176}, 0, 10, 20, stone_col)
					z2_emit_ellipsoid(&m, lm_a + {0, -0.049, f * 0.133}, {0.143, 0.081, 0.081}, 0, 8, 16, stone_trim)
					for q in ([2]f32{-1.0, 1.0}) {
						z2_emit_ellipsoid(&m, lm_a + {q * 0.164, 0.111, 0}, {0.071, 0.079, 0.061}, 0, 6, 10, stone_trim)
						z2_emit_ellipsoid(&m, lm_a + {q * 0.078, 0.038, f * 0.151}, {0.034, 0.024, 0.022}, 0, 6, 10, stone_dark)
					}
					z2_emit_ellipsoid(&m, lm_a + {0, -0.015, f * 0.203}, {0.054, 0.033, 0.024}, 0, 6, 12, stone_dark)
					for mj in 0 ..< 9 {
						ma := math.TAU * f32(mj) / 9.0
						z2_emit_ellipsoid(&m, lm_a + {0.192 * math.cos(ma), 0.145 * math.sin(ma), f * 0.045}, {0.052, 0.052, 0.049}, 0, 6, 10, stone_hi)
					}

					// 3C. Pass-4 Pierced Huaban Cloud-Scroll Frieze across all 6 transom bays!
					for b_i in 0 ..= 5 {
						bx := 1.666 + 0.332 * f32(b_i)
						by: f32 = 4.370
						bz := f * 0.052
						for q in ([2]f32{-1.0, 1.0}) {
							CN :: 20
							c_pts: [CN + 1]Vec3
							c_rad: [CN + 1]f32
							for ci in 0 ..= CN {
								t := f32(ci) / f32(CN)
								ang := math.TAU * 1.12 * t
								rr := 0.111 - 0.086 * t
								c_pts[ci] = O_pf + Vec3{s * (bx + q * (0.037 + rr * math.cos(ang))), by + q * 0.84 * rr * math.sin(ang), bz}
								c_rad[ci] = 0.013 - 0.005 * t
							}
							add_tube_path(&m, c_pts[:], c_rad[:], 8, W_pf, true)
						}
						add_beveled_box(&m, O_pf + Vec3{s * bx, by, f * 0.035}, {0.310, 0.022, 0.058}, 0, 0.004, dark_wood)
					}
				}
			}

			// 3D. Pass-4 Multi-Tier Stepped Imperial Paifang Dougong Bracket Clusters (lower 5x2 + upper 3x2)!
			{
				emit_pf_dougong :: proc(m: ^Mesh_Data, O_pf: Vec3, x, y0, d0, k, f: f32, dark_wood, W_pf, mineral_acc, brass_col, cinn_lacq: Vec4) {
					for j in 0 ..= 2 {
						h := f32(j)
						add_beveled_box(m, O_pf + Vec3{x, y0 + k * 0.046 * h, f * (d0 + k * (0.035 + 0.079 * h))}, Vec3{0.152, 0.052, 0.176} * k, 0, 0.009 * k, dark_wood)
						L := k * (0.205 + 0.065 * h)
						D := d0 + k * (0.063 + 0.079 * h)
						GS :: 12
						g_rings: [GS + 1][4]Vec3
						g_ctrs:  [GS + 1]Vec3
						for gi in 0 ..= GS {
							t := f32(gi) / f32(GS)
							u := 2.0 * t - 1.0
							cy := y0 + k * (0.046 * h + 0.029 * u * u)
							hy := k * (0.022 - 0.005 * u * u)
							hz := k * 0.047
							ctr := O_pf + Vec3{x + L * u, cy, f * D}
							g_ctrs[gi] = ctr
							g_rings[gi][0] = ctr + Vec3{0, -hy, -hz}
							g_rings[gi][1] = ctr + Vec3{0, -hy,  hz}
							g_rings[gi][2] = ctr + Vec3{0,  hy,  hz}
							g_rings[gi][3] = ctr + Vec3{0,  hy, -hz}
						}
						for gi in 0 ..< GS {
							cm := (g_ctrs[gi] + g_ctrs[gi + 1]) * 0.5
							for e in 0 ..< 4 {
								en := (e + 1) % 4
								qa, qb, qc, qd := g_rings[gi][e], g_rings[gi][en], g_rings[gi + 1][en], g_rings[gi + 1][e]
								fc := (e == 0) ? mineral_acc : W_pf
								z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), fc)
							}
						}
						z2_emit_quad_flat(m, g_rings[0][0], g_rings[0][3], g_rings[0][2], g_rings[0][1], {-1, 0, 0}, brass_col)
						z2_emit_quad_flat(m, g_rings[GS][0], g_rings[GS][1], g_rings[GS][2], g_rings[GS][3], {1, 0, 0}, brass_col)
						for su in ([2]f32{-0.81, 0.81}) {
							cy := y0 + k * (0.046 * h + 0.029 * su * su + 0.026)
							add_beveled_box(m, O_pf + Vec3{x + L * su, cy, f * D}, Vec3{0.074, 0.034, 0.084} * k, 0, 0.006 * k, cinn_lacq)
						}
						// Pass-5 Singularity: rolled crimson fascia, gilt lower fillet & stepped shoes on every dougong arm!
						{
							fas_p: [25]Vec3
							fas_r: [25]f32
							fil_p: [25]Vec3
							fil_r: [25]f32
							for fi in 0 ..= 24 {
								uu := 2.0 * f32(fi) / 24.0 - 1.0
								ac := O_pf + Vec3{x + L * uu, y0 + k * (0.046 * h + 0.029 * uu * uu), f * (D + 0.048 * k)}
								fas_p[fi] = ac
								fas_r[fi] = k * (0.014 - 0.003 * uu * uu)
								fil_p[fi] = ac + Vec3{0, -0.013 * k, f * 0.005 * k}
								fil_r[fi] = 0.004 * k
							}
							add_tube_path(m, fas_p[:], fas_r[:], 8, cinn_lacq, true)
							add_tube_path(m, fil_p[:], fil_r[:], 6, brass_col, true)
							for su in ([2]f32{-0.81, 0.81}) {
								ac := O_pf + Vec3{x + L * su, y0 + k * (0.046 * h + 0.029 * su * su), f * (D + 0.048 * k)}
								for n_sh in 0 ..< 2 {
									sh_c := (n_sh == 0) ? brass_col : cinn_lacq
									add_beveled_box(m, ac + Vec3{0, k * (0.020 + 0.010 * f32(n_sh)), f * 0.004 * k}, Vec3{0.071 - 0.016 * f32(n_sh), 0.010, 0.034} * k, 0, 0.002 * k, sh_c)
								}
							}
						}
					}
				}
				for f in ([2]f32{-1.0, 1.0}) {
					for bi in -2 ..= 2 {
						emit_pf_dougong(&m, O_pf, 1.48 * f32(bi), 4.605, 0.395, 1.0, f, dark_wood, W_pf, mineral_acc, brass_col, cinn_lacq)
					}
					for bi in -1 ..= 1 {
						emit_pf_dougong(&m, O_pf, 1.38 * f32(bi), 6.085, 0.455, 0.84, f, dark_wood, W_pf, mineral_acc, brass_col, cinn_lacq)
					}
					// Pass-4 Deeply framed gilded "CHA CUN" plaque molding + 3D brush calligraphy & flanking couplets on BOTH faces!
					z2_add_biane_yinglian(
						&m, O_pf, 0.0, {0, 0, f},
						{4.22, 0.535, 2.24, 0.40},
						{3.20, 0.310, 2.15, 1.94},
						{0.350, 0.006, 0.023, 0.026},
						"1383/3134/7174/553628/556788/3767/5659/4739/6789",
						"1444/3139/342618/3446/5484/717928/5667",
						true, false,
					)
				}
			}

			// 4. Mitered 7-band carved & gilded relief frame border around the central "CHA CUN" plaque (BOTH faces!)
			pl_rings := [8][3]f32{
				{1.337, 0.337, 0.504}, {1.325, 0.325, 0.529}, {1.307, 0.307, 0.536}, {1.291, 0.291, 0.536},
				{1.278, 0.278, 0.524}, {1.252, 0.252, 0.524}, {1.236, 0.236, 0.514}, {1.230, 0.230, 0.505},
			}
			pl_cols := [7]Vec4{D_pf, W_pf, G_pf, W_pf, D_pf, G_pf, W_pf}
			pl_sgn := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
			for f in ([2]f32{-1.0, 1.0}) {
				ctr_f := O_pf + Vec3{0, 4.22, f * 0.50}
				for ri in 0 ..< 7 {
					hx0, hy0, z0 := pl_rings[ri][0], pl_rings[ri][1], pl_rings[ri][2]
					hx1, hy1, z1 := pl_rings[ri + 1][0], pl_rings[ri + 1][1], pl_rings[ri + 1][2]
					dz := z1 - z0
					dh := hx0 - hx1
					for e in 0 ..< 4 {
						en := (e + 1) % 4
						p0 := O_pf + Vec3{pl_sgn[e][0] * hx0,  4.22 + pl_sgn[e][1] * hy0,  f * z0}
						p1 := O_pf + Vec3{pl_sgn[en][0] * hx0, 4.22 + pl_sgn[en][1] * hy0, f * z0}
						q1 := O_pf + Vec3{pl_sgn[en][0] * hx1, 4.22 + pl_sgn[en][1] * hy1, f * z1}
						q0 := O_pf + Vec3{pl_sgn[e][0] * hx1,  4.22 + pl_sgn[e][1] * hy1,  f * z1}
						edge_out := vec3_norm({pl_sgn[e][0] + pl_sgn[en][0], pl_sgn[e][1] + pl_sgn[en][1], 0})
						en_n := vec3_norm(edge_out * dz + Vec3{0, 0, f * max(abs(dh), 0.004)})
						_ = ctr_f
						add_arch_quad(&m, p0, p1, q1, q0, en_n, pl_cols[ri])
					}
				}
			}

			// 5. Pass-5 Singularity Paifang Imperial Carving: 4 mirrored upper lintel phoenix-and-cloud relief panels,
			//    iron cross-beam tie-rods w/ 8-petal blossom washers & hex nuts, 24-scallop stone drums & spiral mane curls!
			s2_add_paifang_imperial_carving(&m, O_pf, px, py_l, py_r, cinn_lacq, brass_col, iron_col, stone_hi, stone_trim, stone_dark, mineral_acc)
		}

		for lx in ([2]f32{-2.35, 2.35}) {
			add_arch_hanging_lantern(&m, {px + lx, py + 3.74, 21.16}, 0.24, 0.24, 0, dark_wood, brass_col, lantern_em, cinnabar)
		}
		// Smooth double-sided 6x14 wavy silk ceremonial banners flanking the Paifang!
		for bx_s in ([2]f32{-3.82, 3.82}) {
			add_beveled_box(&m, {px + bx_s, py + 3.92, 21.5}, {0.72, 0.06, 0.08}, 0, 0.008, dark_wood)
			SN_U :: 6
			SN_V :: 14
			bpts: [SN_V + 1][SN_U + 1]Vec3
			for j in 0 ..= SN_V {
				t := f32(j) / f32(SN_V)
				for i in 0 ..= SN_U {
					u := f32(i) / f32(SN_U)
					z_w := 21.5 + t * (0.082 * math.sin(2.8 * t) + 0.022 * math.sin(4.0 * math.PI * u + 3.0 * t) * math.sin(math.PI * t))
					bpts[j][i] = {px + bx_s + 0.36 * (u - 0.5), py + 3.89 - 1.65 * t, z_w}
				}
			}
			for j in 0 ..< SN_V {
				for i in 0 ..< SN_U {
					a, b, c, d := bpts[j][i], bpts[j][i + 1], bpts[j + 1][i + 1], bpts[j + 1][i]
					add_arch_quad(&m, a, b, c, d, {0, 0, 1}, cinnabar)
					add_arch_quad(&m, a, d, c, b, {0, 0, -1}, cinnabar)
				}
			}
			add_beveled_box(&m, {px + bx_s, py + 2.22, 21.5 + 0.082 * math.sin(f32(2.8))}, {0.42, 0.05, 0.05}, 0, 0.008, brass_col)
		}

		// Flanking Museum Temple Guardian Stone Lions guarding the north approach of the Paifang
		// (z = 19.95, strictly outside the >= 3.2m flat road corridor and clear of all props!)
		for s_side in ([2]f32{-1.0, 1.0}) {
			lx := road_center_x(19.95) + s_side * 3.60
			lz: f32 = 19.95
			ly := terrain_height(lx, lz)
			add_stone_guardian_lion(&m, {lx, ly, lz}, -math.PI * 0.5, -s_side, 1.04)
		}
	}

	// =========================================================================
	// CLOUD & PINE INN (Two-Story Hero Landmark with Sweeping 3D Tiled Roofs,
	// Turned-Baluster Veranda, Cloud-Scrolled Zhaopai & Museum Guardian Stone Lions!)
	// =========================================================================
	inn_base := Vec3{VILLAGE_INN_POS.x + 3.6, terrain_height(VILLAGE_INN_POS.x + 3.6, VILLAGE_INN_POS.z), VILLAGE_INN_POS.z}
	inn_yaw: f32 = -0.18
	add_qing_house(&m, inn_base, 7.6, 5.8, 6.2, inn_yaw, -1.0, true, plaster, dark_wood, tile_roof, lantern_em, cinnabar)
	add_apex_eave_crafts(&m, inn_base, inn_yaw, 7.6, 6.2, 5.8)
	// Pass-5 Singularity Cloud & Pine Inn Hero Craft: 10 pierced quatrefoil veranda huaban frieze panels,
	// gilded main wind-bell scallop lips & 4 compact bronze waist-eave wind-bells!
	s2_add_inn_hero_craft(&m, inn_base, inn_yaw)
	// Pass-4 Zenith Inn Facade Life: indigo tea pennant, 2 hanging Sichuan songbird cages,
	// carved stone doorway baogushi drum piers & gilded "YUN YUE" plaque + vertical couplet boards!
	z2_add_cloth_pennant(&m, inn_base, inn_yaw, -1.0, 7.6, -2.46, 0.35, {0.082, 0.153, 0.265, MAT_MATTE})
	z2_add_birdcage(&m, inn_base, inn_yaw, -1.88, 3.33, 3.10, 1.00, -0.32)
	z2_add_birdcage(&m, inn_base, inn_yaw,  1.88, 3.33, 3.10, 0.91,  0.48)
	for s in ([2]f32{-1.0, 1.0}) {
		z2_add_baogushi(&m, inn_base, inn_yaw, -4.24, 1.197 * s, s)
	}
	z2_add_biane_yinglian(
		&m, inn_base, inn_yaw, {-1, 0, 0},
		{2.860, 4.020, 1.560, 0.340},
		{1.560, 4.800, 1.655, 1.630},
		{0.172, 0.099, 0.012, 0.015},
		"2282/1484/543878/6679",
		"212818/21818878/2484/2787",
		false, true,
	)

	sign_p := inn_base + rot_y({-5.44, 3.16, 0.0}, inn_yaw)
	add_zhaopai_signboard(&m, sign_p, inn_yaw, -1.0, 1.0, true)
	for bz in ([2]f32{-0.78, 0.78}) {
		add_beveled_box(&m, inn_base + rot_y({-5.1675, 3.36, bz}, inn_yaw), {0.415, 0.075, 0.075}, inn_yaw, 0.008, dark_wood)
	}

	// Flanking Museum Guardian Stone Lions beside Inn porch steps (exact safe positions preserved!)
	for sz in ([2]f32{-1.40, 1.40}) {
		lp := inn_base + rot_y({-5.38, 0, sz}, inn_yaw)
		lp.y = terrain_height(lp.x, lp.z)
		add_stone_guardian_lion(&m, lp, inn_yaw, (sz > 0) ? -1.0 : 1.0, 0.98)
	}
	// Pass-3 Carved Stone Courtyard Bonsai/Camellia Planters flanking the Inn porch (clear of road & all props!)
	for s in ([2]f32{-1.0, 1.0}) {
		q := inn_base + rot_y({-4.55, 0, 2.95 * s}, inn_yaw)
		add_qing_courtyard_planter(&m, q, inn_yaw, s, false)
	}
	// Pass-5 Singularity: 2 carved granite horse-hitching posts (shuanmazhuang) w/ miniature stone lion & monkey
	// outside the Inn courtyard + 2 recessed granite courtyard storm-drain channels w/ cast-iron coin grates!
	s2_add_shuanmazhuang(&m, inn_base + rot_y({-5.60, 0, 2.68}, inn_yaw), inn_yaw, false)
	s2_add_shuanmazhuang(&m, inn_base + rot_y({-2.80, 0, 4.95}, inn_yaw), inn_yaw, true)
	for s in ([2]f32{-1.0, 1.0}) {
		s2_add_courtyard_drain(&m, inn_base + rot_y({-4.45, 0, 2.18 * s}, inn_yaw), inn_yaw)
	}
	// Pass-3 Cast-bronze eave wind-bells under all 4 upturned Inn main roof corners + auxiliary kitchen yancong!
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			ba := qing_roof_pt(inn_base + {0, 6.34, 0}, inn_yaw, 4.68, 3.98, 2.108, 0.34, sx, 1.0, sz) - Vec3{0, 0.143, 0}
			add_eave_wind_bell(&m, ba, inn_yaw, 1.00, sx * sz * 0.31)
		}
	}
	add_yancong(&m, qing_roof_pt(inn_base + {0, 6.34, 0}, inn_yaw, 4.68, 3.98, 2.108, 0.34, 0.46, 0.42, 1.0), inn_yaw, 1.08)

	// Rear stepped stone hearth chimney rising above Inn roof (exact top preserved for chimney smoke!)
	ch_x := VILLAGE_INN_POS.x + 5.6
	ch_z := VILLAGE_INN_POS.z - 1.6
	ch_base_y := inn_base.y
	add_grounded_box(&m, {ch_x, ch_base_y, ch_z}, 1.08, 1.08, ch_base_y + 5.0, ch_base_y - 1.20, inn_yaw, stone_dark)
	add_beveled_box(&m, {ch_x, ch_base_y + 5.6, ch_z}, {0.84, 2.0, 0.84}, inn_yaw, 0.025, stone_col)
	add_beveled_box(&m, {ch_x, ch_base_y + 7.0, ch_z}, {0.68, 1.12, 0.68}, inn_yaw, 0.020, stone_trim)
	add_beveled_box(&m, {ch_x, ch_base_y + 7.62, ch_z}, {0.96, 0.14, 0.96}, inn_yaw, 0.018, tile_roof)

	// =========================================================================
	// RIVERSIDE MILLHOUSE + OVERHEAD WOODEN SLUICE WATER-TROUGH
	// (LOCKED: wheel {-3.6, 1.15, 5.30}, bearing top y=0.99, sl_b.y=3.06, cellar -1.55, pillar -1.25!)
	// =========================================================================
	{
		mh_base := Vec3{-3.6, 0.0, 2.3}
		add_grounded_box(&m, mh_base, 4.12, 3.12, 1.525, -1.55, 0, stone_dark)
		// 4 staggered alternating dressed river-stone corner quoin courses!
		for sx in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				for ci in 0 ..< 4 {
					cy := 0.245 + f32(ci) * 0.36
					dx := (ci % 2 == 0) ? f32(0.46) : f32(0.36)
					add_chiseled_stone_block(&m, {mh_base.x + sx * (2.17 - dx * 0.5), cy, mh_base.z + sz * (1.67 - (0.82 - dx) * 0.5)}, {dx, 0.344, 0.82 - dx}, 0, (ci < 2) ? stone_moss : stone_col, ci % 2 == 1)
				}
			}
		}
		add_damp_limewash_walls(&m, {mh_base.x, 0.90, mh_base.z}, 3.60, 2.50, 2.60, 0, plaster, dark_wood, wood_col)
		for sx in ([2]f32{-1.75, 1.75}) {
			for sz in ([2]f32{-1.25, 1.25}) {
				add_beveled_box(&m, {mh_base.x + sx, 2.65, mh_base.z + sz}, {0.22, 2.50, 0.22}, 0, 0.018, dark_wood)
				for hc in ([2]f32{-0.92, 0.92}) {
					add_beveled_box(&m, {mh_base.x + sx, 2.65 + hc, mh_base.z + sz}, {0.238, 0.038, 0.238}, 0, 0.006, dark_wood)
				}
				if sz > 0 {
					out_d := vec3_norm({sx, 0, sz})
					add_arch_dougong(&m, {mh_base.x + sx, 3.66, mh_base.z + sz}, math.atan2(out_d.x, out_d.z), 0.85, dark_wood, mineral_acc)
				}
			}
		}

		// Pass-4 Zenith Millhouse Wall Fix: Authentic Sichuan chuan-dou dark-cedar timber framing,
		// diagonal knee-braces, 64 exposed dark-gray brick corner quoins & weathered plaster runoff stains!
		{
			C_mh := Vec3{-3.60, 0, 2.30}
			Y_mh := Vec3{0, 1, 0}
			cedar_mh  := Vec4{0.215, 0.119, 0.072, MAT_WOOD}
			tie_mh    := Vec4{0.278, 0.157, 0.089, MAT_WOOD}
			brick_mh  := Vec4{0.246, 0.253, 0.258, MAT_COBBLE}
			mortar_mh := Vec4{0.437, 0.421, 0.372, plaster.w}
			faces_mh := [4]Vec3{{0, 0, 1}, {1, 0, 0}, {0, 0, -1}, {-1, 0, 0}}
			for N_mh, fi in faces_mh {
				U_mh := vec3_cross(Y_mh, N_mh)
				W_mh := (N_mh.z != 0) ? f32(1.80) : f32(1.30)
				D_mh := 3.10 - W_mh
				A_mh := (N_mh.z != 0) ? f32(0.735) : f32(0.465)
				E_mh := W_mh - 0.175
				PMH :: proc(C, U, Y, N: Vec3, D, u, y, d: f32) -> Vec3 { return C + U * u + Y * y + N * (D + d) }

				// 2 penetrating horizontal tie-beams per face
				z2_emit_oriented_prism(&m, PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, 0, 2.105, 0.026), U_mh, Y_mh, N_mh, 2.0 * E_mh, 0.102, 0.070, tie_mh)
				z2_emit_oriented_prism(&m, PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, 0, 3.365, 0.030), U_mh, Y_mh, N_mh, 2.0 * E_mh, 0.124, 0.078, tie_mh)

				for s in ([2]f32{-1.0, 1.0}) {
					// Intermediate vertical timber post
					z2_emit_oriented_prism(&m, PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, s * A_mh, 2.6475, 0.041), U_mh, Y_mh, N_mh, 0.105, 2.245, 0.098, cedar_mh)

					// Diagonal upper knee-brace tying intermediate post into upper tie-beam
					L_kb := PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, s * (A_mh + 0.038), 2.912, 0.035)
					R_kb := PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, s * (A_mh + 0.370), 3.324, 0.035)
					dv_kb := R_kb - L_kb
					dl_kb := math.sqrt(mesh_dot(dv_kb, dv_kb))
					if dl_kb > 1e-5 {
						T_kb := dv_kb / dl_kb
						V_kb := vec3_norm(vec3_cross(N_mh, T_kb))
						z2_emit_oriented_prism(&m, (L_kb + R_kb) * 0.5, T_kb, V_kb, N_mh, dl_kb, 0.082, 0.068, cedar_mh)
					}

					// Recessed mortar bed + 8 alternating header/stretcher exposed dark-gray brick corner quoins
					z2_emit_oriented_prism(&m, PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, s * (E_mh - 0.147), 2.635, 0.003), U_mh, Y_mh, N_mh, 0.294, 1.008, 0.010, mortar_mh)
					for j in 0 ..< 8 {
						by := 2.194 + 0.126 * f32(j)
						is_long := ((j % 2 == 0) == (N_mh.z != 0))
						bw := is_long ? f32(0.294) : f32(0.192)
						gm := 0.91 + 0.035 * f32((3 * j + fi) % 5)
						bc := Vec4{clamp(brick_mh.x * gm, 0, 1), clamp(brick_mh.y * gm, 0, 1), clamp(brick_mh.z * gm, 0, 1), brick_mh.w}
						z2_emit_oriented_prism(&m, PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, s * (E_mh - bw * 0.5), by, 0.012), U_mh, Y_mh, N_mh, bw, 0.113, 0.032, bc)
					}

					// Weathered vertical plaster runoff staining ribbon (16x3 indexed mesh)
					r_off := u32(len(m.verts))
					for i in 0 ..= 16 {
						q := f32(i) / 16.0
						yy := 2.166 + 1.128 * q
						ww := 0.055 + 0.028 * math.sin(13.0 * q + f32(fi)) + 0.022 * q
						for k in 0 ..= 3 {
							r := f32(k) / 3.0
							uu := s * (A_mh + 0.054 + r * ww)
							a_st := clamp((1.0 - r) * (0.18 + 0.23 * q + 0.06 * math.sin(21.0 * q)), f32(0.0), f32(1.0))
							rgb := lerp_vec3({plaster.x, plaster.y, plaster.z}, {0.335, 0.283, 0.197}, a_st)
							append(&m.verts, Vertex3D{PMH(C_mh, U_mh, Y_mh, N_mh, D_mh, uu, yy, 0.0025), N_mh, {rgb.x, rgb.y, rgb.z, plaster.w}, {r, q}})
						}
					}
					for i in 0 ..< 16 {
						row0 := r_off + u32(i * 4)
						row1 := r_off + u32((i + 1) * 4)
						for k in 0 ..< 3 {
							ia, ib, ic, id := row0 + u32(k), row0 + u32(k + 1), row1 + u32(k + 1), row1 + u32(k)
							if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), N_mh) >= 0 {
								append(&m.indices, ia, ib, ic, ia, ic, id)
							} else {
								append(&m.indices, ia, id, ic, ia, ic, ib)
							}
						}
					}
				}
			}
		}

		add_arch_window_lattice(&m, {mh_base.x, 2.70, mh_base.z + 1.30}, 1.04, 0.88, 0, dark_wood, {0.96, 0.68, 0.28, MAT_EMISSIVE}, 0)

		// Pass-3 Millhouse Craft: Tide-Stained Cellar Waterline, Propped-Open Carved Shutter,
		// Stacked Cellar Grain Sacks & Static Bolted Cedar-and-Iron Gear-Shaft Bearing Collar!
		{
			// 1. Undulating algae & river-tide stained granite waterline band wrapping front & side cellar faces
			tide_cols := [4]Vec4{
				{0.155, 0.185, 0.161, MAT_COBBLE}, {0.197, 0.245, 0.194, MAT_COBBLE},
				{0.245, 0.314, 0.174, MAT_COBBLE}, {0.316, 0.375, 0.245, MAT_COBBLE},
			}
			emit_tide_band :: proc(m: ^Mesh_Data, F, U, N: Vec3, lo, hi: f32, cnt: int, cols: [4]Vec4) {
				pts := make([]Vec3, 5 * (cnt + 1), context.temp_allocator)
				st := cnt + 1
				for i in 0 ..= cnt {
					u := lo + (hi - lo) * f32(i) / f32(cnt)
					q := u + F.x + F.z
					h := -0.205 + 0.032 * math.sin(5.1 * q) + 0.017 * math.cos(13.7 * q) + 0.009 * math.sin(27.0 * q)
					rows := [5][2]f32{{-0.445, 0.003}, {-0.345, 0.008}, {h - 0.054, 0.012}, {h, 0.009}, {h + 0.021, 0.003}}
					for r in 0 ..< 5 {
						pts[r * st + i] = F + U * u + Vec3{0, rows[r][0], 0} + N * rows[r][1]
					}
				}
				for r in 0 ..< 4 {
					for i in 0 ..< cnt {
						add_arch_quad(m, pts[r * st + i], pts[r * st + i + 1], pts[(r + 1) * st + i + 1], pts[(r + 1) * st + i], N, cols[r])
					}
				}
			}
			emit_tide_band(&m, {-3.60, 0, 3.86}, {1, 0, 0}, {0, 0, 1}, -1.68, 1.68, 48, tide_cols)
			for s in ([2]f32{-1.0, 1.0}) {
				emit_tide_band(&m, {-3.60 + 2.06 * s, 0, 2.30}, {0, 0, 1}, {s, 0, 0}, -1.18, 1.18, 32, tide_cols)
			}

			// 2. Top-hinged propped-open 6-plank carved wooden window shutter + bamboo prop pole!
			H_sh := Vec3{-3.60, 3.165, 3.685}
			X_sh := Vec3{1, 0, 0}
			D_sh := Vec3{0, -0.600, 0.800}
			A_sh := Vec3{0,  0.800, 0.600}
			SP_sh :: proc(H, X, D, A: Vec3, x, d, a: f32) -> Vec3 { return H + X * x + D * d + A * a }
			emit_shutter_box :: proc(m: ^Mesh_Data, H, X, D, A: Vec3, cx, cd, ca, sx, sd, sa: f32, col: Vec4) {
				hx, hd, ha := sx * 0.5, sd * 0.5, sa * 0.5
				wc := [8]Vec3{
					SP_sh(H, X, D, A, cx - hx, cd - hd, ca - ha), SP_sh(H, X, D, A, cx + hx, cd - hd, ca - ha),
					SP_sh(H, X, D, A, cx + hx, cd + hd, ca - ha), SP_sh(H, X, D, A, cx - hx, cd + hd, ca - ha),
					SP_sh(H, X, D, A, cx - hx, cd - hd, ca + ha), SP_sh(H, X, D, A, cx + hx, cd - hd, ca + ha),
					SP_sh(H, X, D, A, cx + hx, cd + hd, ca + ha), SP_sh(H, X, D, A, cx - hx, cd + hd, ca + ha),
				}
				ctr := SP_sh(H, X, D, A, cx, cd, ca)
				faces := [6][4]int{{4, 5, 6, 7}, {1, 0, 3, 2}, {5, 1, 2, 6}, {0, 4, 7, 3}, {7, 6, 2, 3}, {0, 1, 5, 4}}
				for f in faces {
					qa, qb, qc, qd := wc[f[0]], wc[f[1]], wc[f[2]], wc[f[3]]
					add_arch_quad(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - ctr), col)
				}
			}
			sh_plank_col := Vec4{0.394, 0.244, 0.132, MAT_WOOD}
			sh_carve_col := Vec4{0.535, 0.352, 0.180, MAT_WOOD}
			for i in 0 ..< 6 {
				px_s := -0.425 + 0.170 * f32(i)
				emit_shutter_box(&m, H_sh, X_sh, D_sh, A_sh, px_s, 0.377, 0, 0.166, 0.754, 0.038, sh_plank_col)
				// Paired carved leaf-curve relief ribs on each shutter plank
				for ls in ([2]f32{-1.0, 1.0}) {
					prev_c: Vec3
					for j in 0 ..= 8 {
						t := f32(j) / 8.0
						cur_c := SP_sh(H_sh, X_sh, D_sh, A_sh, px_s + ls * 0.047 * math.sin(math.PI * t), 0.204 + 0.334 * t, 0.020)
						if j > 0 {
							add_cylinder_between(&m, prev_c, cur_c, 0.004, 0.004, 6, sh_carve_col, false)
						}
						prev_c = cur_c
					}
				}
			}
			for db in ([2]f32{0.104, 0.648}) {
				emit_shutter_box(&m, H_sh, X_sh, D_sh, A_sh, 0, db, -0.034, 1.014, 0.058, 0.034, dark_wood)
			}
			prop_B := Vec3{-3.175, 2.285, 3.665}
			prop_E := SP_sh(H_sh, X_sh, D_sh, A_sh, 0.425, 0.648, -0.048)
			prop_col := Vec4{0.485, 0.456, 0.215, MAT_BAMBOO}
			add_cylinder_between(&m, prop_B, prop_E, 0.018, 0.014, 12, prop_col, true)
			for nt in ([3]f32{0.23, 0.51, 0.79}) {
				add_cylinder_between(&m, lerp_vec3(prop_B, prop_E, nt - 0.012), lerp_vec3(prop_B, prop_E, nt + 0.012), 0.020, 0.020, 10, prop_col, true)
			}

			// 3. Three stacked burlap grain sacks resting on the stone cellar ledge (y = 1.525)
			sack_ctrs := [3]Vec3{{-4.93, 1.525, 3.707}, {-4.55, 1.525, 3.707}, {-4.74, 1.765, 3.707}}
			sack_rx   := [3]f32{0.185, 0.185, 0.174}
			sack_cols := [3]Vec4{{0.693, 0.568, 0.383, MAT_MATTE}, {0.534, 0.478, 0.294, MAT_MATTE}, {0.756, 0.651, 0.465, MAT_MATTE}}
			sack_prof := [5][2]f32{{0.000, 0.71}, {0.035, 0.93}, {0.115, 1.00}, {0.205, 0.94}, {0.240, 0.79}}
			for si in 0 ..< 3 {
				sc := sack_ctrs[si]
				rx := sack_rx[si]
				rz: f32 = 0.128
				col := sack_cols[si]
				lo_col := Vec4{col.x * 0.88, col.y * 0.88, col.z * 0.88, MAT_MATTE}
				sr: [5][16]Vec3
				for r in 0 ..< 5 {
					h, sk := sack_prof[r][0], sack_prof[r][1]
					for i in 0 ..< 16 {
						a := math.TAU * f32(i) / 16.0
						kk := sk * (1.0 + 0.024 * math.sin(5.0 * a + f32(si)))
						sr[r][i] = sc + Vec3{rx * kk * math.cos(a), h, rz * kk * math.sin(a)}
					}
				}
				for r in 0 ..< 4 {
					rc := (r == 0) ? lo_col : col
					for i in 0 ..< 16 {
						inext := (i + 1) % 16
						am := math.TAU * (f32(i) + 0.5) / 16.0
						ref_n := vec3_norm({math.cos(am) / rx, 0, math.sin(am) / rz})
						add_arch_quad(&m, sr[r][i], sr[r + 1][i], sr[r + 1][inext], sr[r][inext], ref_n, rc)
					}
				}
				for i in 0 ..< 16 {
					inext := (i + 1) % 16
					add_arch_tri(&m, sc, sr[0][i], sr[0][inext], {0, -1, 0}, lo_col)
					add_arch_tri(&m, sc + Vec3{0, 0.240, 0}, sr[4][inext], sr[4][i], {0, 1, 0}, col)
				}
			}

			// 4. Static Bolted Cedar-and-Iron Gear-Shaft Bearing Collar & Wall-Flange Coupling
			//    (Clear of rotating waterwheel axle r=0.160 at {-3.6, 1.15, 4.52..6.08}!)
			iron_hi := Vec4{0.28, 0.30, 0.30, MAT_GLAZED}
			emit_ring_z :: proc(m: ^Mesh_Data, ctr: Vec3, r_in, r_out, z0, z1: f32, segs: int, col: Vec4) {
				for i in 0 ..< segs {
					a0 := math.TAU * f32(i) / f32(segs)
					a1 := math.TAU * f32((i + 1) % segs) / f32(segs)
					am := 0.5 * (a0 + a1)
					c0, s0 := math.cos(a0), math.sin(a0)
					c1, s1 := math.cos(a1), math.sin(a1)
					out_r := Vec3{math.cos(am), math.sin(am), 0}
					i00 := ctr + {r_in * c0, r_in * s0, z0}
					i01 := ctr + {r_in * c1, r_in * s1, z0}
					i10 := ctr + {r_in * c0, r_in * s0, z1}
					i11 := ctr + {r_in * c1, r_in * s1, z1}
					o00 := ctr + {r_out * c0, r_out * s0, z0}
					o01 := ctr + {r_out * c1, r_out * s1, z0}
					o10 := ctr + {r_out * c0, r_out * s0, z1}
					o11 := ctr + {r_out * c1, r_out * s1, z1}
					add_arch_quad(m, o00, o01, o11, o10, out_r, col)
					add_arch_quad(m, i00, i10, i11, i01, -out_r, col)
					add_arch_quad(m, i10, o10, o11, i11, {0, 0, 1}, col)
					add_arch_quad(m, i00, i01, o01, o00, {0, 0, -1}, col)
				}
			}
			// Mill-wall static timber drive-shaft coupling (z = 3.84..4.54) + bolted wall flange collar (z = 3.86..4.02)
			add_cylinder_between(&m, {mh_base.x, 1.15, 3.84}, {mh_base.x, 1.15, 4.54}, 0.145, 0.145, 24, dark_wood, true)
			emit_ring_z(&m, {mh_base.x, 1.15, 0}, 0.144, 0.228, 3.86, 3.96, 24, wood_col)
			emit_ring_z(&m, {mh_base.x, 1.15, 0}, 0.224, 0.242, 3.86, 3.96, 24, iron_col)
			for bi in 0 ..< 8 {
				ba := math.TAU * f32(bi) / 8.0 + math.PI / 8.0
				bx, by := mh_base.x + 0.192 * math.cos(ba), 1.15 + 0.192 * math.sin(ba)
				add_cylinder_between(&m, {bx, by, 3.960}, {bx, by, 3.968}, 0.015, 0.015, 10, iron_col, true)
				add_cylinder_between(&m, {bx, by, 3.968}, {bx, by, 3.980}, 0.011, 0.009, 6, iron_hi, true)
			}
			// Pillow-block bolted iron bearing collar atop the bearing beam (z = 4.58..4.70, r_in = 0.166 clearing rotating axle!)
			emit_ring_z(&m, {mh_base.x, 1.15, 0}, 0.166, 0.214, 4.58, 4.70, 24, iron_col)
			for fx in ([2]f32{-0.225, 0.225}) {
				add_beveled_box(&m, {mh_base.x + fx, 1.025, 4.64}, {0.11, 0.070, 0.14}, 0, 0.006, iron_col)
				add_cylinder_between(&m, {mh_base.x + fx, 1.060, 4.64}, {mh_base.x + fx, 1.078, 4.64}, 0.018, 0.014, 6, iron_hi, true)
			}
		}

		// Pass-4 Zenith Millhouse Plinth & Porch Craft: Multi-Course Chiseled Mossy Granite Leijiao Plinth,
		// Wooden Mill Porch with Stacked Plump Burlap Sacks, Iron-Hooped Water Buckets & Drying Herb/Chili Rack!
		{
			// 1. Multi-course chiseled mossy granite foundation plinth (leijiao) with wet tide-line darkening
			emit_leijiao_span :: proc(m: ^Mesh_Data, F, U, N: Vec3, u_lo, u_hi: f32, n_blk: int) {
				wet_rgb := Vec3{0.155, 0.185, 0.161}
				dry_rgb := Vec3{0.402, 0.418, 0.367}
				moss_c  := Vec4{0.268, 0.335, 0.174, MAT_COBBLE}
				for c in 0 ..< 6 {
					y0 := -0.555 + 0.196 * f32(c)
					y1 := y0 + 0.184
					stag := 0.074 * f32(c % 2)
					step_u := (u_hi - u_lo) / f32(n_blk)
					for i in 0 ..< n_blk {
						b0 := u_lo + f32(i) * step_u + ((i > 0) ? stag : 0.0)
						b1 := u_lo + f32(i + 1) * step_u + ((i + 1 < n_blk) ? stag : 0.0)
						bu0 := b0 + 0.006
						bu1 := b1 - 0.006
						if bu1 - bu0 < 0.06 { continue }
						dep := 0.042 + 0.006 * math.sin(f32(17 * i + 7 * c))
						r_cfg := [3][2]f32{{0.0, -0.008}, {0.0, dep - 0.012}, {0.011, dep}}
						rings: [3][8]Vec3
						cols:  [3][8]Vec4
						for ri in 0 ..< 3 {
							ins, dd := r_cfg[ri][0], r_cfg[ri][1]
							lu0, lu1 := bu0 + ins, bu1 - ins
							ly0, ly1 := y0 + ins, y1 - ins
							cl := min(f32(0.019), min((lu1 - lu0) * 0.25, (ly1 - ly0) * 0.25))
							oct := [8][2]f32{
								{lu0 + cl, ly0}, {lu1 - cl, ly0}, {lu1, ly0 + cl}, {lu1, ly1 - cl},
								{lu1 - cl, ly1}, {lu0 + cl, ly1}, {lu0, ly1 - cl}, {lu0, ly0 + cl},
							}
							for k in 0 ..< 8 {
								uu, yy := oct[k][0], oct[k][1]
								rings[ri][k] = F + U * uu + Vec3{0, yy, 0} + N * dd
								q := uu + F.x + F.z
								ht := -0.205 + 0.032 * math.sin(5.1 * q) + 0.017 * math.cos(13.7 * q) + 0.009 * math.sin(27.0 * q)
								wt := clamp((yy - ht + 0.055) / 0.115, f32(0.0), f32(1.0))
								rgb := lerp_vec3(wet_rgb, dry_rgb, wt)
								cols[ri][k] = {rgb.x, rgb.y, rgb.z, MAT_COBBLE}
							}
						}
						ctr_u := 0.5 * (bu0 + bu1)
						ctr_y := 0.5 * (y0 + y1)
						ctr_p := F + U * ctr_u + Vec3{0, ctr_y, 0} + N * (dep + 0.004)
						q_c := ctr_u + F.x + F.z
						ht_c := -0.205 + 0.032 * math.sin(5.1 * q_c) + 0.017 * math.cos(13.7 * q_c) + 0.009 * math.sin(27.0 * q_c)
						rgb_c := lerp_vec3(wet_rgb, dry_rgb, clamp((ctr_y - ht_c + 0.055) / 0.115, f32(0.0), f32(1.0)))
						col_c := Vec4{rgb_c.x, rgb_c.y, rgb_c.z, MAT_COBBLE}
						mossy_top := ((i + 3 * c) % 3 == 0)

						for ri in 0 ..< 2 {
							for k in 0 ..< 8 {
								kn := (k + 1) % 8
								qa, qb, qc, qd := rings[ri][k], rings[ri][kn], rings[ri + 1][kn], rings[ri + 1][k]
								mid := (qa + qb + qc + qd) * 0.25
								exp_n := vec3_norm((mid - (F + U * ctr_u + Vec3{0, ctr_y, 0} + N * (dep * 0.3))) + N * (ri == 1 ? f32(0.35) : f32(0.0)))
								fc := (ri == 1 && mossy_top && (k == 4 || k == 5 || k == 6)) ? moss_c : cols[ri + 1][k]
								z2_emit_quad_flat(m, qa, qb, qc, qd, exp_n, fc)
							}
						}
						for k in 0 ..< 8 {
							kn := (k + 1) % 8
							z2_emit_tri_flat(m, ctr_p, rings[2][k], rings[2][kn], N, col_c)
						}
					}
				}
			}
			emit_leijiao_span(&m, {-3.60, 0, 3.86}, {1, 0, 0}, {0, 0, 1}, -1.67, -0.31, 4)
			emit_leijiao_span(&m, {-3.60, 0, 3.86}, {1, 0, 0}, {0, 0, 1},  0.31,  1.67, 4)
			for s in ([2]f32{-1.0, 1.0}) {
				emit_leijiao_span(&m, {-3.60 + 2.06 * s, 0, 2.30}, {0, 0, 1}, {s, 0, 0}, -1.17, 1.17, 7)
			}

			// 2. Wooden mill porch on east front (x = -2.975..-1.955, top = 1.597) + ledger, joists & braces
			for i in 0 ..< 7 {
				pc := Vec4{0.365 + 0.012 * f32(i % 3), 0.226, 0.118, MAT_WOOD}
				add_beveled_box(&m, {-2.465, 1.561, 3.902 + 0.061 * f32(i)}, {1.02, 0.072, 0.056}, 0, 0.005, pc)
			}
			add_beveled_box(&m, {-2.465, 1.475, 3.885}, {1.02, 0.10, 0.11}, 0, 0.006, dark_wood)
			for jx in ([3]f32{-2.88, -2.46, -2.05}) {
				add_beveled_box(&m, {jx, 1.465, 4.085}, {0.068, 0.120, 0.50}, 0, 0.006, dark_wood)
				add_cylinder_between(&m, {jx, 1.015, 3.85}, {jx, 1.425, 4.265}, 0.036, 0.036, 8, dark_wood, true)
			}

			// 3. Three stacked plump 24-sector burlap flour/tea sacks resting on the mill porch (y = 1.597)
			ps_ctrs := [3]Vec3{{-2.825, 1.597, 4.087}, {-2.535, 1.597, 4.087}, {-2.680, 1.807, 4.087}}
			ps_cols := [3]Vec4{{0.693, 0.568, 0.383, MAT_MATTE}, {0.534, 0.478, 0.294, MAT_MATTE}, {0.756, 0.651, 0.465, MAT_MATTE}}
			ps_prof := [6][2]f32{{0.000, 0.76}, {0.025, 0.94}, {0.078, 1.00}, {0.140, 0.985}, {0.187, 0.91}, {0.210, 0.79}}
			for si in 0 ..< 3 {
				sc := ps_ctrs[si]
				col := ps_cols[si]
				lo_c := Vec4{col.x * 0.82, col.y * 0.82, col.z * 0.82, MAT_MATTE}
				SN_S :: 24
				sr: [6][SN_S]Vec3
				for r in 0 ..< 6 {
					hh, sk := ps_prof[r][0], ps_prof[r][1]
					for j in 0 ..< SN_S {
						a := math.TAU * f32(j) / f32(SN_S)
						kk := sk * (1.0 + 0.021 * math.sin(5.0 * a + f32(si)) + 0.012 * math.cos(9.0 * a))
						sr[r][j] = sc + Vec3{0.141 * kk * math.cos(a), hh, 0.157 * kk * math.sin(a)}
					}
				}
				for r in 0 ..< 5 {
					rc := (r == 0) ? lo_c : col
					for j in 0 ..< SN_S {
						jn := (j + 1) % SN_S
						am := math.TAU * (f32(j) + 0.5) / f32(SN_S)
						z2_emit_quad_flat(&m, sr[r][j], sr[r + 1][j], sr[r + 1][jn], sr[r][jn], vec3_norm({math.cos(am) / 0.141, 0, math.sin(am) / 0.157}), rc)
					}
				}
				for j in 0 ..< SN_S {
					jn := (j + 1) % SN_S
					z2_emit_tri_flat(&m, sc, sr[0][j], sr[0][jn], {0, -1, 0}, lo_c)
					z2_emit_tri_flat(&m, sc + Vec3{0, 0.210, 0}, sr[5][jn], sr[5][j], {0, 1, 0}, col)
				}
				if si == 2 {
					add_cylinder_between(&m, {-2.680, 2.017, 4.087}, {-2.680, 2.051, 4.087}, 0.048, 0.022, 16, col, true)
					add_cylinder_between(&m, {-2.680, 2.051, 4.087}, {-2.680, 2.070, 4.087}, 0.022, 0.034, 16, col, true)
					add_cylinder_between(&m, {-2.680, 2.043, 4.087}, {-2.680, 2.054, 4.087}, 0.025, 0.025, 16, Vec4{0.578, 0.439, 0.242, MAT_MATTE}, true)
				}
			}

			// 4. Two hollow 20-sector stave-bound iron-hooped wooden water buckets with forged iron bails
			for bx in ([2]f32{-2.290, -2.075}) {
				bc := Vec3{bx, 1.597, 4.095}
				BN_B :: 20
				bp := [4][2]f32{{0.000, 0.077}, {0.174, 0.096}, {0.174, 0.084}, {0.015, 0.066}}
				for i in 0 ..< BN_B {
					a0 := math.TAU * f32(i) / f32(BN_B)
					a1 := math.TAU * f32((i + 1) % BN_B) / f32(BN_B)
					am := 0.5 * (a0 + a1)
					st_mul := (i % 2 == 0) ? f32(1.0) : f32(0.88)
					sc := Vec4{0.411 * st_mul, 0.266 * st_mul, 0.143 * st_mul, MAT_WOOD}
					rad_n := Vec3{math.cos(am), 0, math.sin(am)}
					p_out0 := bc + Vec3{bp[0][1] * math.cos(a0), bp[0][0], bp[0][1] * math.sin(a0)}
					p_out1 := bc + Vec3{bp[0][1] * math.cos(a1), bp[0][0], bp[0][1] * math.sin(a1)}
					p_rim0 := bc + Vec3{bp[1][1] * math.cos(a0), bp[1][0], bp[1][1] * math.sin(a0)}
					p_rim1 := bc + Vec3{bp[1][1] * math.cos(a1), bp[1][0], bp[1][1] * math.sin(a1)}
					p_ir0  := bc + Vec3{bp[2][1] * math.cos(a0), bp[2][0], bp[2][1] * math.sin(a0)}
					p_ir1  := bc + Vec3{bp[2][1] * math.cos(a1), bp[2][0], bp[2][1] * math.sin(a1)}
					p_in0  := bc + Vec3{bp[3][1] * math.cos(a0), bp[3][0], bp[3][1] * math.sin(a0)}
					p_in1  := bc + Vec3{bp[3][1] * math.cos(a1), bp[3][0], bp[3][1] * math.sin(a1)}
					z2_emit_quad_flat(&m, p_out0, p_rim0, p_rim1, p_out1, rad_n, sc)
					z2_emit_quad_flat(&m, p_rim0, p_ir0, p_ir1, p_rim1, {0, 1, 0}, sc)
					z2_emit_quad_flat(&m, p_ir0, p_in0, p_in1, p_ir1, -rad_n, sc)
					z2_emit_tri_flat(&m, bc, p_out0, p_out1, {0, -1, 0}, sc)
					z2_emit_tri_flat(&m, bc + Vec3{0, 0.015, 0}, p_in1, p_in0, {0, 1, 0}, sc)
				}
				for hh in ([2]f32{0.031, 0.143}) {
					r_out := 0.077 + 0.019 * (hh / 0.174) + 0.004
					r_in  := r_out - 0.005
					y0_h, y1_h := hh - 0.008, hh + 0.008
					for i in 0 ..< BN_B {
						a0 := math.TAU * f32(i) / f32(BN_B)
						a1 := math.TAU * f32((i + 1) % BN_B) / f32(BN_B)
						am := 0.5 * (a0 + a1)
						rn := Vec3{math.cos(am), 0, math.sin(am)}
						o00 := bc + Vec3{r_out * math.cos(a0), y0_h, r_out * math.sin(a0)}
						o01 := bc + Vec3{r_out * math.cos(a1), y0_h, r_out * math.sin(a1)}
						o10 := bc + Vec3{r_out * math.cos(a0), y1_h, r_out * math.sin(a0)}
						o11 := bc + Vec3{r_out * math.cos(a1), y1_h, r_out * math.sin(a1)}
						i00 := bc + Vec3{r_in * math.cos(a0), y0_h, r_in * math.sin(a0)}
						i01 := bc + Vec3{r_in * math.cos(a1), y0_h, r_in * math.sin(a1)}
						i10 := bc + Vec3{r_in * math.cos(a0), y1_h, r_in * math.sin(a0)}
						i11 := bc + Vec3{r_in * math.cos(a1), y1_h, r_in * math.sin(a1)}
						z2_emit_quad_flat(&m, o00, o10, o11, o01, rn, iron_col)
						z2_emit_quad_flat(&m, i00, i01, i11, i10, -rn, iron_col)
						z2_emit_quad_flat(&m, o10, i10, i11, o11, {0, 1, 0}, iron_col)
						z2_emit_quad_flat(&m, o00, o01, i01, i00, {0, -1, 0}, iron_col)
					}
				}
				for j in 0 ..< 12 {
					a0 := math.PI * f32(j) / 12.0
					a1 := math.PI * f32(j + 1) / 12.0
					p0 := bc + Vec3{0.098 * math.cos(a0), 0.145 + 0.128 * math.sin(a0), 0}
					p1 := bc + Vec3{0.098 * math.cos(a1), 0.145 + 0.128 * math.sin(a1), 0}
					add_cylinder_between(&m, p0, p1, 0.0035, 0.0035, 6, iron_col, true)
				}
			}

			// 5. West-eave hanging wooden drying rack with 7 alternating bunches of mountain herbs & crimson chilies!
			twine_c := Vec4{0.578, 0.439, 0.242, MAT_MATTE}
			chili_c := Vec4{0.693, 0.078, 0.039, MAT_MATTE}
			add_cylinder_between(&m, {-5.125, 3.355, 3.915}, {-4.285, 3.355, 3.915}, 0.023, 0.023, 12, dark_wood, true)
			for hx in ([2]f32{-5.075, -4.335}) {
				add_cylinder_between(&m, {hx, 3.355, 3.915}, {hx, 3.920, 3.915}, 0.010, 0.010, 8, twine_c, true)
			}
			for bi in 0 ..< 7 {
				B_d := Vec3{-5.025 + 0.116 * f32(bi), 3.335, 3.915}
				add_cylinder_between(&m, B_d, B_d - Vec3{0, 0.075, 0}, 0.006, 0.006, 8, twine_c, true)
				R_d := B_d - Vec3{0, 0.065, 0}
				if bi % 2 == 0 {
					// 7 double-sided curved drying mountain herb leaves
					for lj in 0 ..< 7 {
						la := math.TAU * f32(lj) / 7.0
						D_l := Vec3{math.cos(la), 0, math.sin(la)}
						T_l := Vec3{-math.sin(la), 0, math.cos(la)}
						drop := 0.205 + 0.014 * f32(lj % 3)
						hc := Vec4{0.236, 0.354 + 0.018 * f32(lj % 3), 0.132, MAT_MATTE}
						ts := [5]f32{0.0, 0.25, 0.50, 0.75, 1.0}
						c_s: [5]Vec3
						l_s: [5]Vec3
						r_s: [5]Vec3
						for ti in 0 ..< 5 {
							t := ts[ti]
							c_s[ti] = R_d + D_l * (0.052 * t) - Vec3{0, drop * t, 0}
							hw := 0.014 * math.sin(math.PI * t)
							l_s[ti] = c_s[ti] - T_l * hw
							r_s[ti] = c_s[ti] + T_l * hw
						}
						z2_emit_tri_flat(&m, c_s[0], l_s[1], r_s[1],  D_l, hc)
						z2_emit_tri_flat(&m, c_s[0], r_s[1], l_s[1], -D_l, hc)
						z2_emit_quad_flat(&m, l_s[1], l_s[2], r_s[2], r_s[1],  D_l, hc)
						z2_emit_quad_flat(&m, l_s[1], r_s[1], r_s[2], l_s[2], -D_l, hc)
						z2_emit_quad_flat(&m, l_s[2], l_s[3], r_s[3], r_s[2],  D_l, hc)
						z2_emit_quad_flat(&m, l_s[2], r_s[2], r_s[3], l_s[3], -D_l, hc)
						z2_emit_tri_flat(&m, l_s[3], c_s[4], r_s[3],  D_l, hc)
						z2_emit_tri_flat(&m, l_s[3], r_s[3], c_s[4], -D_l, hc)
					}
				} else {
					// 5 plump hanging crimson Sichuan chilies (10-sector horizontal rings + single tip)
					ch_prof := [4][2]f32{{0.0, 0.006}, {0.16, 0.015}, {0.52, 0.012}, {0.83, 0.006}}
					for cj in 0 ..< 5 {
						ca := math.TAU * f32(cj) / 5.0
						D_c := Vec3{math.cos(ca), 0, math.sin(ca)}
						CN_C :: 10
						cr: [4][CN_C]Vec3
						for ri in 0 ..< 4 {
							t, rad := ch_prof[ri][0], ch_prof[ri][1]
							ctr := R_d + D_c * (0.038 * t) - Vec3{0, 0.173 * t, 0}
							for k in 0 ..< CN_C {
								ang := math.TAU * f32(k) / f32(CN_C)
								cr[ri][k] = ctr + Vec3{rad * math.cos(ang), 0, rad * math.sin(ang)}
							}
						}
						tip_c := R_d + D_c * 0.038 - Vec3{0, 0.173, 0}
						for ri in 0 ..< 3 {
							for k in 0 ..< CN_C {
								kn := (k + 1) % CN_C
								am := math.TAU * (f32(k) + 0.5) / f32(CN_C)
								z2_emit_quad_flat(&m, cr[ri][k], cr[ri + 1][k], cr[ri + 1][kn], cr[ri][kn], {math.cos(am), 0, math.sin(am)}, chili_c)
							}
						}
						for k in 0 ..< CN_C {
							kn := (k + 1) % CN_C
							am := math.TAU * (f32(k) + 0.5) / f32(CN_C)
							z2_emit_tri_flat(&m, R_d, cr[0][kn], cr[0][k], {0, 1, 0}, chili_c)
							z2_emit_tri_flat(&m, cr[3][k], tip_c, cr[3][kn], {math.cos(am), -0.3, math.sin(am)}, chili_c)
						}
					}
				}
			}

			// 6. Pierced carved gualuo eave fretwork beneath Millhouse front eave (clear of shutter & lantern!)
			z2_add_carved_gualuo_fretwork(&m, {mh_base.x, 3.86, mh_base.z + 1.38}, 0.0, 2.60)

			// 7. Pass-5 Singularity Millhouse west cellar ledge firewood shed, earthenware rain-catch jar & suoyi cape!
			s2_add_firewood_shed_and_suoyi(
				&m,
				{-5.40, 1.525, 2.30},
				{0, 0, 1},
				{-1, 0, 0},
				0.70,
				{-5.40 - 0.035 * 0.70, 1.525 + 1.235, 2.30 + 0.956},
				{-1, 0, 0},
				{0, 0, 1},
				true,
			)
		}

		add_qing_curved_roof(&m, {mh_base.x, 3.92, mh_base.z}, 0, 2.55, 1.95, 1.10, tile_roof, ridge_trim, dark_wood, true, true, false)

		// PRESERVED horizontal timber axle bearing beam (top y=0.99) & grounded stone pillar (-1.25)
		add_beveled_box(&m, {mh_base.x, 0.82, 4.325}, {0.32, 0.34, 1.05}, 0, 0.016, dark_wood)
		add_grounded_box(&m, {mh_base.x, 0, 4.63}, 0.44, 0.44, 0.65, -1.25, 0, stone_col)
		add_arch_hanging_lantern(&m, {mh_base.x + 1.45, 3.82, mh_base.z + 1.42}, 0.22, 0.18, 0, dark_wood, brass_col, lantern_em, cinnabar)

		// Pass-5 Singularity Millhouse Wooden Sluice Flume, Riveted Tie-Straps, Split-Bamboo Trestle Braces
		// w/ Helical Hemp Lashings & Carved Wheat-Fan Grain Hopper (LOCKED sl_a, sl_b.y = 3.06, wheel & bearing!)
		sl_a := Vec3{-6.95, 3.22, 5.30}
		sl_b := Vec3{-4.15, 3.06, 5.30}
		sl_dir := sl_b - sl_a
		sl_roll := math.atan2(sl_dir.y, sl_dir.x)
		s2_add_millhouse_sluice_craft(&m, sl_a, sl_b, sl_roll, dark_wood, iron_col)
	}

	// =========================================================================
	// VILLAGE TEA SUPPLIER & CARTWRIGHT SHOP (porch facing +X village square):
	// 6 Open Woven-Bamboo Display Baskets brimming with Sculpted Mounds of Green,
	// Oolong, Jasmine & Dark Pu'er Tea Leaves, Glazed Tribute Jars with Red Seals,
	// Refined Brass Balance Scale, Hanging Tea-Brick Braids & Curved 3D-Tiled Stall!
	// =========================================================================
	shop_base := Vec3{VILLAGE_SHOP_POS.x - 3.4, terrain_height(VILLAGE_SHOP_POS.x - 3.4, VILLAGE_SHOP_POS.z), VILLAGE_SHOP_POS.z}
	shop_yaw: f32 = 0.22
	add_qing_house(&m, shop_base, 6.6, 3.6, 5.4, shop_yaw, 1.0, true, plaster, dark_wood, tile_roof, lantern_em, cinnabar)
	add_apex_eave_crafts(&m, shop_base, shop_yaw, 6.6, 5.4, 3.6)
	// Pass-4 Zenith Village Tea Supplier Facade Life: crimson tea pennant, hanging songbird cage,
	// carved stone doorway baogushi drum piers & gilded "YUN CHA" plaque + vertical couplet boards!
	z2_add_cloth_pennant(&m, shop_base, shop_yaw, 1.0, 6.6, 2.26, 1.72, {0.685, 0.112, 0.056, MAT_MATTE})
	z2_add_birdcage(&m, shop_base, shop_yaw, -1.86, 3.91, 2.70, 1.06, 0.24)
	for s in ([2]f32{-1.0, 1.0}) {
		z2_add_baogushi(&m, shop_base, shop_yaw, 3.74, 1.165 * s, s)
	}
	z2_add_biane_yinglian(
		&m, shop_base, shop_yaw, {1, 0, 0},
		{2.860, 3.520, 1.480, 0.340},
		{1.534, 4.300, 1.655, 1.630},
		{0.172, 0.099, 0.012, 0.015},
		"2282/1484/543878/6679",
		"1383/3134/7174/553628/556788/3767/5659/4739/6789",
		false, true,
	)

	cnt_w := shop_base + rot_y({6.15, 0, 0}, shop_yaw)
	cnt_w.y = terrain_height(cnt_w.x, cnt_w.z)
	add_grounded_box(&m, cnt_w, 0.92, 3.25, cnt_w.y + 0.84, cnt_w.y - 0.82, shop_yaw, dark_wood)
	for i in 0 ..< 3 {
		ox := -0.32 + f32(i) * 0.32
		add_beveled_box(&m, cnt_w + rot_y({ox, 0.86, 0}, shop_yaw), {0.30, 0.08, 3.42}, shop_yaw, 0.010, wood_col)
	}
	for pi in -3 ..= 3 {
		add_beveled_box(&m, cnt_w + rot_y({0.468, 0.45, f32(pi) * 0.42}, shop_yaw), {0.026, 0.56, 0.34}, shop_yaw, 0.004, wood_col)
		add_box(&m, cnt_w + rot_y({0.486, 0.72, f32(pi) * 0.42}, shop_yaw), {0.024, 0.024, 0.024}, shop_yaw, brass_col)
	}

	// 6 OPEN WOVEN-BAMBOO DISPLAY BASKETS brimming with sculpted mounds of green, oolong, jasmine & Pu'er tea
	// + Glazed Tribute Jars with Cinnabar Lacquer Seals & Brass Finials across 2 beveled display tiers!
	{
		SW :: proc(c: Vec3, y, lx, lh, lz: f32) -> Vec3 { return c + rot_y({lx, lh, lz}, y) }
		basket_prof := [8][2]f32{
			{0.112, 0.000}, {0.126, 0.009}, {0.145, 0.065}, {0.158, 0.119},
			{0.162, 0.128}, {0.157, 0.136}, {0.146, 0.136}, {0.142, 0.119},
		}
		heap_prof := [6][2]f32{
			{0.142, 0.119}, {0.137, 0.138}, {0.114, 0.158},
			{0.078, 0.176}, {0.038, 0.186}, {0.009, 0.190},
		}
		trib_jar := [10][2]f32{
			{0.098, 0.000}, {0.114, 0.012}, {0.129, 0.052}, {0.143, 0.158}, {0.138, 0.226},
			{0.115, 0.278}, {0.088, 0.301}, {0.088, 0.323}, {0.099, 0.329}, {0.099, 0.342},
		}
		// 4 Authentic Mid-Qing Tea Cultivars: Jade Green, Roasted Amber Oolong, Pale Jasmine Tip, Dark Pu'er!
		tea_cols := [4]Vec4{
			tea_green,
			{0.44, 0.28, 0.11, MAT_MATTE},
			{0.68, 0.72, 0.36, MAT_MATTE},
			puer_col,
		}
		for t in 0 ..< 2 {
			sx_t := 0.215 - 0.435 * f32(t)
			sh_t := 0.94 + 0.215 * f32(t)
			for sz in ([4]f32{-1.43, -0.51, 0.51, 1.43}) {
				add_beveled_box(&m, SW(cnt_w, shop_yaw, sx_t, (0.90 + sh_t - 0.025) * 0.5, sz), {0.31, sh_t - 0.925, 0.065}, shop_yaw, 0.004, dark_wood)
			}
			add_beveled_box(&m, SW(cnt_w, shop_yaw, sx_t, sh_t, 0), {0.395, 0.05, 3.06}, shop_yaw, 0.009, wood_col)
			// 3 open woven-bamboo tea baskets per shelf = 6 display baskets total!
			for bz, bi in ([3]f32{-1.24, -0.79, 0.79}) {
				bp := SW(cnt_w, shop_yaw, sx_t, sh_t + 0.025, bz)
				tcol := tea_cols[(bi + 2 * t) % 4]
				add_lathe(&m, bp, basket_prof[:], 18, bamboo_col, true, false)
				add_lathe(&m, bp, heap_prof[:], 18, tcol, false, true)
				// Scattered sculpted curled loose tea leaves & silver buds resting atop each mound!
				for lk in 0 ..< 5 {
					la := f32(lk) * 1.2566 + f32(bi) * 0.42
					lr := 0.036 + 0.044 * f32(lk % 2)
					ly := 0.184 - lr * 0.22
					add_ellipsoid(&m, bp + Vec3{lr * math.cos(la), ly, lr * math.sin(la)}, {0.026, 0.006, 0.010}, -la, 3, 6, tcol)
				}
				// Pass-3 Wooden tea-tasting scoop resting across each brimming tea leaf basket!
				{
					syaw := shop_yaw + 0.12 * f32((bi + t) % 3 - 1)
					honey_sc  := Vec4{0.72, 0.45, 0.19, MAT_MATTE}
					walnut_sc := Vec4{0.29, 0.135, 0.062, MAT_MATTE}
					bc := bp + rot_y({-0.065, 0.181, 0}, syaw)
					sc_prof := [8][2]f32{
						{0.008, 0.000}, {0.026, 0.003}, {0.038, 0.013}, {0.039, 0.019},
						{0.035, 0.020}, {0.032, 0.015}, {0.022, 0.008}, {0.007, 0.006},
					}
					SN :: 16
					for k in 0 ..< 7 {
						r0, y0 := sc_prof[k][0], sc_prof[k][1]
						r1, y1 := sc_prof[k + 1][0], sc_prof[k + 1][1]
						dr, dy := r1 - r0, y1 - y0
						sc_c := (k >= 4) ? walnut_sc : honey_sc
						for i in 0 ..< SN {
							a0 := math.TAU * f32(i) / f32(SN)
							a1 := math.TAU * f32((i + 1) % SN) / f32(SN)
							am := 0.5 * (a0 + a1)
							p00 := bc + rot_y({r0 * 1.42 * math.cos(a0), y0, r0 * 0.82 * math.sin(a0)}, syaw)
							p01 := bc + rot_y({r0 * 1.42 * math.cos(a1), y0, r0 * 0.82 * math.sin(a1)}, syaw)
							p11 := bc + rot_y({r1 * 1.42 * math.cos(a1), y1, r1 * 0.82 * math.sin(a1)}, syaw)
							p10 := bc + rot_y({r1 * 1.42 * math.cos(a0), y1, r1 * 0.82 * math.sin(a0)}, syaw)
							en := vec3_norm(rot_y({dy * math.cos(am) / 1.42, -dr, dy * math.sin(am) / 0.82}, syaw))
							add_arch_quad(&m, p00, p10, p11, p01, en, sc_c)
						}
					}
					for i in 0 ..< SN {
						a0 := math.TAU * f32(i) / f32(SN)
						a1 := math.TAU * f32((i + 1) % SN) / f32(SN)
						add_arch_tri(&m, bc, bc + rot_y({0.008 * 1.42 * math.cos(a0), 0, 0.008 * 0.82 * math.sin(a0)}, syaw), bc + rot_y({0.008 * 1.42 * math.cos(a1), 0, 0.008 * 0.82 * math.sin(a1)}, syaw), {0, -1, 0}, honey_sc)
						add_arch_tri(&m, bc + Vec3{0, 0.006, 0}, bc + rot_y({0.007 * 1.42 * math.cos(a1), 0.006, 0.007 * 0.82 * math.sin(a1)}, syaw), bc + rot_y({0.007 * 1.42 * math.cos(a0), 0.006, 0.007 * 0.82 * math.sin(a0)}, syaw), {0, 1, 0}, walnut_sc)
					}
					add_cylinder_between(&m, bp + rot_y({-0.020, 0.195, 0}, syaw), bp + rot_y({0.159, 0.172, 0}, syaw), 0.007, 0.010, 10, honey_sc, true)
					add_cylinder_between(&m, bp + rot_y({ 0.120, 0.177, 0}, syaw), bp + rot_y({0.132, 0.1755, 0}, syaw), 0.0105, 0.0105, 10, brass_col, true)
				}
			}
			// Glazed imperial tribute jar with cinnabar lacquer seal cap & brass finial knob!
			jp := SW(cnt_w, shop_yaw, sx_t, sh_t + 0.025, 1.24)
			add_lathe(&m, jp, trib_jar[:], 18, (t == 0) ? celadon : cobalt, true, true)
			add_cylinder(&m, jp + Vec3{0, 0.342, 0}, 0.099, 0.083, 0.024, 16, cinn_lacq)
			add_cylinder(&m, jp + Vec3{0, 0.366, 0}, 0.029, 0.023, 0.018, 12, brass_col)
			// Cinnabar imperial tribute paper seal strip on jar belly
			add_box(&m, jp + rot_y({0.140, 0.17, 0}, shop_yaw), {0.012, 0.11, 0.055}, shop_yaw, cinn_lacq)
		}
		// Stacked parchment-wrapped Pu'er tea cakes with cinnabar county seals on center-front counter!
		sp_cake := SW(cnt_w, shop_yaw, 0.215, 0.965, -0.34)
		for st in 0 ..< 4 {
			add_cylinder(&m, sp_cake + Vec3{0, f32(st) * 0.050, 0}, 0.125, 0.122, 0.046, 16, parchment)
		}
		add_cylinder(&m, sp_cake + Vec3{0, 0.200, 0}, 0.042, 0.042, 0.008, 12, cinn_lacq)
		// Sculpted brass tea scoop resting beside the tasting baskets
		sc_jar := SW(cnt_w, shop_yaw, 0.215, 0.965, 0.36)
		scoop_p := [4][2]f32{{0.010, 0}, {0.040, 0.014}, {0.048, 0.032}, {0.038, 0.034}}
		add_lathe(&m, sc_jar, scoop_p[:], 12, brass_col, true, false)
		add_cylinder_between(&m, sc_jar + rot_y({0.032, 0.022, 0}, shop_yaw), sc_jar + rot_y({0.145, 0.145, 0.02}, shop_yaw), 0.009, 0.012, 8, brass_col)
	}

	// Refined 16-sided Brass Balance Scale centered on front tasting counter!
	sc_p := cnt_w + rot_y({0.215, 0.965, 0.0}, shop_yaw)
	add_cylinder(&m, sc_p, 0.075, 0.055, 0.024, 16, dark_wood)
	add_cylinder(&m, sc_p + Vec3{0, 0.024, 0}, 0.012, 0.010, 0.36, 12, brass_col)
	add_cylinder_between(&m, sc_p + rot_y({0, 0.37, -0.20}, shop_yaw), sc_p + rot_y({0, 0.37, 0.20}, shop_yaw), 0.008, 0.008, 10, brass_col)
	pan_prof := [6][2]f32{{0.024, 0.000}, {0.056, 0.005}, {0.070, 0.014}, {0.068, 0.017}, {0.048, 0.009}, {0.016, 0.007}}
	for ps in ([2]f32{-0.20, 0.20}) {
		pan_c := sc_p + rot_y({0, 0.20, ps}, shop_yaw)
		add_cylinder_between(&m, sc_p + rot_y({0, 0.37, ps}, shop_yaw), pan_c + Vec3{0, 0.008, 0}, 0.004, 0.004, 6, brass_col)
		add_lathe(&m, pan_c, pan_prof[:], 16, brass_col, true, true)
	}

	// Grounded timber stall posts + sculpted add_arch_dougong capitals + curved 3D-tiled canopy!
	for az in ([2]f32{-1.66, 1.66}) {
		ap := cnt_w + rot_y({0.72, 0, az}, shop_yaw)
		ap.y = terrain_height(ap.x, ap.z)
		post_bot := ap.y - 0.58
		post_top := cnt_w.y + 2.34
		add_cylinder(&m, {ap.x, post_bot, ap.z}, 0.070, 0.058, max(post_top - post_bot, 0.5), 14, dark_wood)
		add_arch_dougong(&m, cnt_w + rot_y({0.72, 2.08, az}, shop_yaw), shop_yaw + math.PI * 0.5, 0.68, dark_wood, mineral_acc)
	}
	add_beveled_box(&m, cnt_w + rot_y({0.72, 2.34, 0}, shop_yaw), {0.14, 0.12, 3.68}, shop_yaw, 0.012, dark_wood)
	add_zhaopai_signboard(&m, cnt_w + rot_y({0.76, 1.98, 0}, shop_yaw), shop_yaw, 1.0, 0.62, false)

	// 4 Hanging Braided Tea-Brick Strings (beveled pressed tea bricks + bamboo straps + 12-sided red county seals!)
	for bz in ([4]f32{-1.12, -0.92, 0.92, 1.12}) {
		anc := cnt_w + rot_y({0.72, 2.28, bz}, shop_yaw)
		add_cylinder_between(&m, anc, anc - Vec3{0, 0.64, 0}, 0.012, 0.010, 8, bamboo_col)
		for bi in 0 ..< 3 {
			bc := anc - Vec3{0, 0.17 + f32(bi) * 0.18, 0}
			add_beveled_box(&m, bc, {0.095, 0.125, 0.155}, shop_yaw, 0.008, puer_col)
			for dz in ([2]f32{-0.045, 0.045}) {
				add_beveled_box(&m, bc + rot_y({0, 0, dz}, shop_yaw), {0.105, 0.132, 0.014}, shop_yaw, 0.003, bamboo_col)
			}
			add_cylinder_between(&m, bc + rot_y({0.048, 0, 0}, shop_yaw), bc + rot_y({0.056, 0, 0}, shop_yaw), 0.022, 0.022, 12, cinn_lacq)
		}
	}

	// Curved 3D-tiled stall canopy via add_arch_tiled_roof_panel (14 cols + dishui!) + 9 arched cedar rafters!
	{
		se0 := cnt_w + rot_y({ 0.96, 2.36, -1.90}, shop_yaw)
		se1 := cnt_w + rot_y({ 0.96, 2.36,  1.90}, shop_yaw)
		sr0 := cnt_w + rot_y({-1.02, 2.94, -1.88}, shop_yaw)
		sr1 := cnt_w + rot_y({-1.02, 2.94,  1.88}, shop_yaw)
		add_arch_tiled_roof_panel(&m, se0, se1, sr1, sr0, 0.09, 14, tile_roof, ridge_trim, ridge_trim)
		for ri in -4 ..= 4 {
			r_pts: [7]Vec3
			r_rad: [7]f32
			for j in 0 ..= 6 {
				v := f32(j) / 6.0
				r_pts[j] = cnt_w + rot_y({0.96 - 1.98 * v, 2.328 + 0.58 * v - 0.36 * v * (1.0 - v), f32(ri) * (0.445 - 0.055 * v)}, shop_yaw)
				r_rad[j] = 0.032
			}
			add_tube_path(&m, r_pts[:], r_rad[:], 8, dark_wood, true)
		}
	}
	for sz in ([2]f32{-1.25, 1.25}) {
		add_arch_hanging_lantern(&m, cnt_w + rot_y({0.40, 2.44, sz}, shop_yaw), 0.18, 0.19, shop_yaw, dark_wood, brass_col, lantern_em, cinnabar)
	}

	// Pass-3 Village Tea Supplier Craft: Hanging Carved Abacus, Calligraphy Price Board,
	// 3 Leaning Terrain-Grounded Burlap Tea Sacks, 2 Hammered Copper Measures & 2 Ceramic Planters!
	{
		SWC :: proc(c: Vec3, y, lx, lh, lz: f32) -> Vec3 { return c + rot_y({lx, lh, lz}, y) }
		walnut := Vec4{0.29, 0.135, 0.062, MAT_MATTE}
		honey  := Vec4{0.72, 0.45, 0.19, MAT_MATTE}
		ink    := Vec4{0.095, 0.060, 0.038, MAT_MATTE}
		copper := Vec4{0.76, 0.365, 0.165, MAT_GLAZED}
		patina := Vec4{0.31, 0.46, 0.35, MAT_MATTE}
		flax0  := Vec4{0.69, 0.545, 0.335, MAT_MATTE}
		flax1  := Vec4{0.615, 0.475, 0.285, MAT_MATTE}
		fwd_x  := rot_y({1, 0, 0}, shop_yaw)

		// 1. Hanging Carved Walnut Abacus at C(0.685, 1.875, -1.395)
		A_ab := SWC(cnt_w, shop_yaw, 0.685, 1.875, -1.395)
		for ry in ([2]f32{-0.161, 0.161}) {
			add_beveled_box(&m, SWC(A_ab, shop_yaw, 0, ry, 0), {0.038, 0.028, 0.314}, shop_yaw, 0.005, walnut)
			for di in 0 ..< 9 {
				dz := 0.030 * f32(di - 4)
				dc := SWC(A_ab, shop_yaw, 0.020, ry, dz)
				d_t := SWC(A_ab, shop_yaw, 0.020, ry + 0.007, dz)
				d_b := SWC(A_ab, shop_yaw, 0.020, ry - 0.007, dz)
				d_l := SWC(A_ab, shop_yaw, 0.020, ry, dz - 0.010)
				d_r := SWC(A_ab, shop_yaw, 0.020, ry, dz + 0.010)
				d_p := dc + fwd_x * 0.004
				add_arch_tri(&m, d_p, d_t, d_r, fwd_x, honey)
				add_arch_tri(&m, d_p, d_r, d_b, fwd_x, honey)
				add_arch_tri(&m, d_p, d_b, d_l, fwd_x, honey)
				add_arch_tri(&m, d_p, d_l, d_t, fwd_x, honey)
			}
		}
		for sz in ([2]f32{-0.144, 0.144}) {
			add_beveled_box(&m, SWC(A_ab, shop_yaw, 0, 0, sz), {0.038, 0.294, 0.026}, shop_yaw, 0.004, walnut)
		}
		add_beveled_box(&m, SWC(A_ab, shop_yaw, 0, 0.043, 0), {0.034, 0.014, 0.262}, shop_yaw, 0.003, walnut)
		bead_prof := [5][2]f32{{0.004, -0.011}, {0.014, -0.006}, {0.016, 0.0}, {0.014, 0.006}, {0.004, 0.011}}
		for i in 0 ..< 7 {
			rz := 0.037 * f32(i - 3)
			add_cylinder_between(&m, SWC(A_ab, shop_yaw, 0, -0.149, rz), SWC(A_ab, shop_yaw, 0, 0.149, rz), 0.0035, 0.0035, 8, bamboo_col, false)
			for j in 0 ..< 5 {
				by := -0.131 + 0.026 * f32(j) + ((j >= 5 - i % 4) ? f32(0.030) : f32(0.0))
				add_lathe(&m, SWC(A_ab, shop_yaw, 0, by, rz), bead_prof[:], 10, ((i + j) % 2 == 0) ? honey : cinn_lacq, true, true)
			}
			for uy in ([2]f32{0.073, 0.121}) {
				add_lathe(&m, SWC(A_ab, shop_yaw, 0, uy, rz), bead_prof[:], 10, (i % 2 == 0) ? cinn_lacq : honey, true, true)
			}
		}
		for cz in ([2]f32{-0.105, 0.105}) {
			add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.685, 2.036, -1.395 + cz), SWC(cnt_w, shop_yaw, 0.685, 2.290, -1.395 + cz), 0.004, 0.004, 8, bamboo_col, true)
			add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.685, 2.036,  1.395 + cz), SWC(cnt_w, shop_yaw, 0.685, 2.290,  1.395 + cz), 0.004, 0.004, 8, bamboo_col, true)
		}

		// 2. Hanging Carved Walnut & Parchment Price Board at C(0.685, 1.875, 1.395)
		P_pb := SWC(cnt_w, shop_yaw, 0.685, 1.875, 1.395)
		add_beveled_box(&m, P_pb, {0.040, 0.350, 0.312}, shop_yaw, 0.008, walnut)
		add_box(&m, SWC(P_pb, shop_yaw, 0.022, 0, 0), {0.006, 0.310, 0.272}, shop_yaw, parchment)
		tea_strokes := [10][4]f32{
			{-1.0, 0.7, 1.0, 0.7}, {-0.5, 1.0, -0.5, 0.4}, {0.5, 1.0, 0.5, 0.4},
			{0.0, 0.5, -1.0, -0.1}, {0.0, 0.5, 1.0, -0.1}, {-0.7, -0.25, 0.7, -0.25},
			{0.0, 0.0, 0.0, -1.0}, {0.0, -0.35, -0.8, -0.9}, {0.0, -0.35, 0.8, -0.9},
			{-0.2, 0.5, 0.2, 0.5},
		}
		col_zs := [3]f32{-0.084, 0.0, 0.084}
		for col_z, ci in col_zs {
			// "茶" calligraphy glyph strokes
			for st in tea_strokes {
				p0 := SWC(P_pb, shop_yaw, 0.0258, 0.085 + 0.035 * st[1], col_z + 0.027 * st[0])
				p1 := SWC(P_pb, shop_yaw, 0.0258, 0.085 + 0.035 * st[3], col_z + 0.027 * st[2])
				dv := p1 - p0
				dl := math.sqrt(mesh_dot(dv, dv))
				if dl < 1e-5 { continue }
				perp := vec3_norm(vec3_cross(fwd_x, dv / dl))
				add_arch_quad(&m, p0 - perp * 0.0025, p0 + perp * 0.0025, p1 + perp * 0.0014, p1 - perp * 0.0014, fwd_x, ink)
			}
			// Price horizontal strokes (1, 2, 3 bars per column)
			k_bars := ci + 1
			for bi in 0 ..< k_bars {
				py_b := -0.030 + (f32(bi) - 0.5 * f32(k_bars - 1)) * 0.014
				add_box(&m, SWC(P_pb, shop_yaw, 0.0258, py_b, col_z), {0.003, 0.005, 0.044}, shop_yaw, ink)
			}
			add_box(&m, SWC(P_pb, shop_yaw, 0.0262, -0.112, col_z), {0.004, 0.026, 0.026}, shop_yaw, cinn_lacq)
		}

		// 3. Three Leaning Terrain-Grounded 24-Sided Woven Burlap Tea Sacks along +Z Shop Plinth Flank
		sack_xs := [3]f32{-0.72, -0.23, 0.26}
		sack_hs := [3]f32{0.59, 0.72, 0.55}
		sack_rs := [3]f32{0.228, 0.235, 0.218}
		sack_rings := [8][2]f32{{0.76, 0.0}, {0.96, 0.09}, {1.00, 0.32}, {0.95, 0.62}, {0.76, 0.80}, {0.31, 0.91}, {0.23, 0.95}, {0.36, 1.00}}
		for si in 0 ..< 3 {
			s_base := SWC(shop_base, shop_yaw, sack_xs[si], 0, 3.225)
			R_s := sack_rs[si]
			H_s := sack_hs[si]
			min_t := terrain_height(s_base.x, s_base.z)
			max_t := min_t
			for k in 0 ..< 20 {
				a := math.TAU * f32(k) / 20.0
				th := terrain_height(s_base.x + R_s * math.cos(a), s_base.z + R_s * math.sin(a))
				min_t = min(min_t, th)
				max_t = max(max_t, th)
			}
			s_base.y = max_t
			skirt_dy := min_t - 0.08 - s_base.y
			SN :: 24
			sp_r: [9][SN]Vec3 // row 0 = buried skirt, rows 1..8 = sack_rings
			for j in 0 ..< SN {
				a := math.TAU * f32(j) / f32(SN)
				ca, sa := math.cos(a), math.sin(a)
				r0 := R_s * 0.76 * (1.0 + 0.037 * math.cos(8.0 * a))
				sp_r[0][j] = s_base + rot_y({r0 * ca, skirt_dy, r0 * sa}, shop_yaw)
				for k in 0 ..< 8 {
					hn := sack_rings[k][1]
					rr := R_s * sack_rings[k][0] * (1.0 + 0.037 * math.cos(8.0 * a + 2.0 * hn))
					sp_r[k + 1][j] = s_base + rot_y({rr * ca, hn * H_s, rr * sa - 0.095 * hn}, shop_yaw)
				}
			}
			for k in 0 ..< 8 {
				for j in 0 ..< SN {
					jn := (j + 1) % SN
					am := math.TAU * (f32(j) + 0.5) / f32(SN)
					ref_n := vec3_norm(rot_y({math.cos(am), 0.15, math.sin(am)}, shop_yaw))
					fc := ((k + j) % 2 == 0) ? flax0 : flax1
					add_arch_quad(&m, sp_r[k][j], sp_r[k + 1][j], sp_r[k + 1][jn], sp_r[k][jn], ref_n, fc)
				}
			}
			for j in 0 ..< SN {
				jn := (j + 1) % SN
				add_arch_tri(&m, s_base + Vec3{0, skirt_dy, 0}, sp_r[0][j], sp_r[0][jn], {0, -1, 0}, flax1)
				add_arch_tri(&m, s_base + rot_y({0, H_s, -0.095}, shop_yaw), sp_r[8][jn], sp_r[8][j], {0, 1, 0}, flax1)
			}
			// Twin braided neck binding cords around displaced sack neck
			for nh in ([2]f32{0.935, 0.958}) {
				nc := s_base + rot_y({0, nh * H_s, -0.095 * nh}, shop_yaw)
				add_arch_torus(&m, nc, rot_y({1, 0, 0}, shop_yaw), rot_y({0, 0, 1}, shop_yaw), R_s * 0.255, 0.005, 24, 5, bamboo_col)
			}
		}

		// 4. Two Hammered Copper Tea Measures on the rear counter shelf
		cm_zs  := [2]f32{-0.36, 0.34}
		cm_scs := [2]f32{1.65, 1.35}
		cm_base := [8][2]f32{
			{0.008, 0.000}, {0.026, 0.003}, {0.038, 0.013}, {0.039, 0.019},
			{0.035, 0.020}, {0.032, 0.015}, {0.022, 0.008}, {0.007, 0.006},
		}
		for ci in 0 ..< 2 {
			mc := SWC(cnt_w, shop_yaw, -0.220, 1.180, cm_zs[ci])
			sc_m := cm_scs[ci]
			cm_p: [8][2]f32
			for k in 0 ..< 8 {
				cm_p[k] = {cm_base[k][0] * sc_m, cm_base[k][1] * sc_m}
			}
			add_lathe(&m, mc, cm_p[:], 18, copper, true, true)
			add_cylinder_between(&m, mc + rot_y({0.045 * sc_m, 0.024 * sc_m, 0}, shop_yaw), mc + rot_y({0.130 * sc_m, 0.062 * sc_m, 0}, shop_yaw), 0.006, 0.0085, 10, copper, true)
			add_cylinder_between(&m, mc + rot_y({0.130 * sc_m, 0.062 * sc_m, 0}, shop_yaw), mc + rot_y({0.148 * sc_m, 0.071 * sc_m, 0}, shop_yaw), 0.009, 0.0095, 10, patina, true)
		}

		// 5. Two Glazed Emerald Ceramic Courtyard Bonsai/Camellia Planters flanking the Tea Stall!
		for s in ([2]f32{-1.0, 1.0}) {
			q := shop_base + rot_y({7.10, 0, 2.25 * s}, shop_yaw)
			add_qing_courtyard_planter(&m, q, shop_yaw, s, true)
		}

		// 6. Pass-4 Zenith Tea Supplier Counter Abundance: Upper Display Shelf, Stacked Cylindrical Yunnan
		//    Bamboo Tea-Tongs, Hanging Brass Steelyard Scale (Gancheng), Price Tallies, Jade Water Vats & Winnowing Trays!
		{
			cane_c  := Vec4{0.735, 0.493, 0.218, MAT_MATTE}
			reed_c  := Vec4{0.493, 0.285, 0.105, MAT_MATTE}
			jade_c  := Vec4{0.103, 0.329, 0.285, MAT_GLAZED}
			water_c := Vec4{0.115, 0.255, 0.237, MAT_GLAZED}
			ax_sx := rot_y({1, 0, 0}, shop_yaw)
			ax_sz := rot_y({0, 0, 1}, shop_yaw)

			// Upper rear walnut display shelf & twin uprights seated on existing rear counter shelf
			add_beveled_box(&m, SWC(cnt_w, shop_yaw, -0.220, 1.585, 0), {0.380, 0.044, 3.040}, shop_yaw, 0.006, walnut)
			for uz in ([2]f32{-1.485, 1.485}) {
				add_beveled_box(&m, SWC(cnt_w, shop_yaw, -0.382, 1.372, uz), {0.042, 0.390, 0.042}, shop_yaw, 0.004, walnut)
			}

			// 6 stacked cylindrical woven-bamboo Yunnan tea-tongs (4 columns, heights 2/1/2/1)
			tong_zs := [4]f32{-1.350, -1.105, -0.860, -0.615}
			tong_hs := [4]int{2, 1, 2, 1}
			tong_prof := [6][2]f32{{0.096, 0.0}, {0.108, 0.009}, {0.110, 0.031}, {0.110, 0.157}, {0.106, 0.180}, {0.096, 0.188}}
			for ci in 0 ..< 4 {
				for k in 0 ..< tong_hs[ci] {
					tp := SWC(cnt_w, shop_yaw, -0.220, 1.607 + 0.188 * f32(k), tong_zs[ci])
					add_lathe(&m, tp, tong_prof[:], 32, cane_c, true, true)
					// 8 woven bamboo courses (shared 2x32 rings)
					for cj in 0 ..< 8 {
						cy := 0.024 + 0.020 * f32(cj)
						wc := (cj % 2 == 0) ? cane_c : reed_c
						w_off := u32(len(m.verts))
						for wi in 0 ..< 32 {
							a := math.TAU * f32(wi) / 32.0
							rr := 0.111 + 0.0015 * math.cos(16.0 * a + math.PI * f32(cj))
							rn := rot_y({math.cos(a), 0, math.sin(a)}, shop_yaw)
							append(&m.verts,
								Vertex3D{tp + rn * rr + Vec3{0, cy - 0.007, 0}, rn, wc, {0, 0}},
								Vertex3D{tp + rn * rr + Vec3{0, cy + 0.007, 0}, rn, wc, {0, 1}},
							)
						}
						for wi in 0 ..< 32 {
							wn := (wi + 1) % 32
							a0 := w_off + u32(wi * 2)
							a1 := a0 + 1
							b0 := w_off + u32(wn * 2)
							b1 := b0 + 1
							if mesh_dot(vec3_cross(m.verts[b0].pos - m.verts[a0].pos, m.verts[a1].pos - m.verts[a0].pos), m.verts[a0].normal) >= 0 {
								append(&m.indices, a0, b0, b1, a0, b1, a1)
							} else {
								append(&m.indices, a0, a1, b1, a0, b1, b0)
							}
						}
					}
					// 3 reed binding hoops + cinnabar wax seal disk on customer-facing +X face
					for bh in ([3][2]f32{{0.014, 0.108}, {0.094, 0.111}, {0.174, 0.108}}) {
						add_arch_torus(&m, tp + Vec3{0, bh[0], 0}, ax_sx, ax_sz, bh[1], 0.0035, 32, 5, reed_c)
					}
					add_cylinder_between(&m, tp + ax_sx * 0.110 + Vec3{0, 0.094, 0}, tp + ax_sx * 0.115 + Vec3{0, 0.094, 0}, 0.020, 0.020, 16, cinn_lacq, true)
				}
			}

			// Hanging Brass Steelyard Scale (Gancheng) + support rail extending cleanly to price tallies!
			add_beveled_box(&m, SWC(cnt_w, shop_yaw, 0.540, 2.295, -0.135), {0.404, 0.032, 0.032}, shop_yaw, 0.004, walnut)
			add_beveled_box(&m, SWC(cnt_w, shop_yaw, 0.360, 2.295,  0.342), {0.032, 0.032, 0.985}, shop_yaw, 0.004, walnut)
			add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.360, 2.295, -0.135), SWC(cnt_w, shop_yaw, 0.360, 1.920, -0.135), 0.005, 0.005, 8, reed_c, true)
			add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.360, 1.920, -0.455), SWC(cnt_w, shop_yaw, 0.360, 1.920, 0.455), 0.012, 0.012, 16, brass_col, true)
			gpan_p := SWC(cnt_w, shop_yaw, 0.360, 1.640, -0.385)
			gpan_prof := [6][2]f32{{0.022, 0}, {0.078, 0.010}, {0.119, 0.034}, {0.116, 0.041}, {0.076, 0.018}, {0.022, 0.009}}
			add_lathe(&m, gpan_p, gpan_prof[:], 28, brass_col, true, true)
			for ci in 0 ..< 3 {
				ca := math.TAU * f32(ci) / 3.0
				rim_pt := gpan_p + rot_y({0.112 * math.cos(ca), 0.037, 0.112 * math.sin(ca)}, shop_yaw)
				add_cylinder_between(&m, rim_pt, SWC(cnt_w, shop_yaw, 0.360, 1.920, -0.385), 0.0025, 0.0025, 8, reed_c, true)
			}
			wt_prof := [4][2]f32{{0.028, 0}, {0.040, 0.010}, {0.031, 0.062}, {0.015, 0.078}}
			for wt in ([2][2]f32{{0.210, 1.742}, {0.345, 1.776}}) {
				wp := SWC(cnt_w, shop_yaw, 0.360, wt[1], wt[0])
				add_lathe(&m, wp, wt_prof[:], 16, brass_col, true, true)
				add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.360, wt[1] + 0.076, wt[0]), SWC(cnt_w, shop_yaw, 0.360, 1.920, wt[0]), 0.004, 0.004, 8, reed_c, true)
			}
			for ti in 0 ..< 24 {
				tz := -0.090 + 0.020 * f32(ti)
				add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.371, 1.914, tz), SWC(cnt_w, shop_yaw, 0.371, 1.926, tz), 0.0018, 0.0018, 6, ink, true)
			}

			// 4 hanging wooden tea-grade price tallies with ink marks & cinnabar diamond seals
			for ti in 0 ..< 4 {
				tz := 0.550 + 0.082 * f32(ti)
				add_beveled_box(&m, SWC(cnt_w, shop_yaw, 0.360, 1.968, tz), {0.020, 0.220, 0.069}, shop_yaw, 0.004, honey)
				add_cylinder_between(&m, SWC(cnt_w, shop_yaw, 0.360, 2.078, tz), SWC(cnt_w, shop_yaw, 0.360, 2.295, tz), 0.003, 0.003, 6, reed_c, true)
				for gj in 0 ..= ti {
					add_beveled_box(&m, SWC(cnt_w, shop_yaw, 0.371, 1.925 + 0.018 * f32(gj), tz), {0.003, 0.006, 0.044}, shop_yaw, 0.001, ink)
				}
				dt := SWC(cnt_w, shop_yaw, 0.3715, 2.035 + 0.018, tz)
				db := SWC(cnt_w, shop_yaw, 0.3715, 2.035 - 0.018, tz)
				dl := SWC(cnt_w, shop_yaw, 0.3715, 2.035, tz - 0.013)
				dr := SWC(cnt_w, shop_yaw, 0.3715, 2.035, tz + 0.013)
				z2_emit_quad_flat(&m, dt, dr, db, dl, ax_sx, cinn_lacq)
			}

			// 2 glazed emerald-jade ceramic water vats with shimmering water disks & wooden dipper ladles
			vat_p := [10][2]f32{
				{0.095, 0.0}, {0.125, 0.015}, {0.149, 0.115}, {0.142, 0.219}, {0.123, 0.253},
				{0.132, 0.265}, {0.132, 0.280}, {0.113, 0.280}, {0.111, 0.252}, {0.110, 0.226},
			}
			lad_p := [5][2]f32{{0.012, 0}, {0.035, 0.013}, {0.041, 0.031}, {0.036, 0.033}, {0.013, 0.009}}
			for vz in ([2]f32{0.990, 1.335}) {
				vp := SWC(cnt_w, shop_yaw, -0.220, 1.607, vz)
				add_lathe(&m, vp, vat_p[:], 36, jade_c, true, false)
				for wi in 0 ..< 36 {
					a0 := math.TAU * f32(wi) / 36.0
					a1 := math.TAU * f32((wi + 1) % 36) / 36.0
					z2_emit_tri_flat(&m, vp + Vec3{0, 0.235, 0}, vp + Vec3{0.1105 * math.cos(a1), 0.235, 0.1105 * math.sin(a1)}, vp + Vec3{0.1105 * math.cos(a0), 0.235, 0.1105 * math.sin(a0)}, {0, 1, 0}, water_c)
				}
				lp := vp + rot_y({0.020, 0.230, -0.025}, shop_yaw)
				add_lathe(&m, lp, lad_p[:], 16, honey, true, true)
				add_cylinder_between(&m, vp + rot_y({0.042, 0.255, -0.025}, shop_yaw), vp + rot_y({0.177, 0.334, 0.032}, shop_yaw), 0.008, 0.008, 10, walnut, true)
			}

			// 4 woven winnowing trays brimming with sculpted tea mounds & 32 3D ridged tea leaves each!
			w_zs := [4]f32{-0.330, 0.015, 0.360, 0.705}
			w_cols := [4]Vec4{tea_green, {0.44, 0.28, 0.11, MAT_MATTE}, {0.68, 0.72, 0.36, MAT_MATTE}, puer_col}
			tray_p := [6][2]f32{{0.108, 0}, {0.124, 0.008}, {0.151, 0.044}, {0.157, 0.055}, {0.151, 0.061}, {0.141, 0.052}}
			hp_p   := [4][2]f32{{0.141, 0.047}, {0.118, 0.072}, {0.075, 0.092}, {0.012, 0.105}}
			for wi in 0 ..< 4 {
				wp := SWC(cnt_w, shop_yaw, -0.220, 1.607, w_zs[wi])
				tc := w_cols[wi]
				add_lathe(&m, wp, tray_p[:], 32, cane_c, true, false)
				add_arch_torus(&m, wp + Vec3{0, 0.056, 0}, ax_sx, ax_sz, 0.153, 0.005, 32, 6, reed_c)
				add_lathe(&m, wp, hp_p[:], 24, tc, false, true)
				for lk in 0 ..< 32 {
					la := 2.399963 * f32(lk)
					lr := 0.125 * math.sqrt((f32(lk) + 0.5) / 32.0)
					lh := 0.105 - 0.058 * (lr / 0.141) * (lr / 0.141)
					D_r := rot_y({math.cos(la), 0, math.sin(la)}, shop_yaw)
					T_r := rot_y({-math.sin(la), 0, math.cos(la)}, shop_yaw)
					lc := wp + D_r * lr + Vec3{0, lh, 0}
					p_a := lc - T_r * 0.016
					p_b := lc + T_r * 0.016
					p_l := lc - D_r * 0.005 + Vec3{0, 0.002, 0}
					p_r := lc + D_r * 0.005 + Vec3{0, 0.002, 0}
					p_m := lc + Vec3{0, 0.004, 0}
					z2_emit_tri_flat(&m, p_a, p_l, p_m, {0, 1, 0}, tc)
					z2_emit_tri_flat(&m, p_a, p_m, p_r, {0, 1, 0}, tc)
					z2_emit_tri_flat(&m, p_m, p_l, p_b, {0, 1, 0}, tc)
					z2_emit_tri_flat(&m, p_m, p_b, p_r, {0, 1, 0}, tc)
				}
			}

			// 7. Pass-5 Singularity: Tiered Rosewood Porcelain & Teaware Display Shelf under Tea Supplier porch!
			s2_add_supplier_porcelain_shelf(&m, cnt_w, shop_yaw)
		}

		// Pass-5 Singularity: 2 recessed granite courtyard storm-drain channels w/ cast-iron coin grates along Tea Shop eave!
		for s in ([2]f32{-1.0, 1.0}) {
			s2_add_courtyard_drain(&m, shop_base + rot_y({4.48, 0, 2.18 * s}, shop_yaw), shop_yaw)
		}
	}

	// --- Neighboring Mid-Qing Village Cottages (all upgraded with 3D-tiled curved roofs, damp walls & carved doors!) ---
	add_qing_house(&m, {12.0, terrain_height(12.0, 42.0), 42.0}, 5.8, 3.4, 4.8, -0.45, -1.0, false, plaster, dark_wood, tile_roof, lantern_em, cinnabar)
	add_qing_house(&m, {-11.0, terrain_height(-11.0, 40.5), 40.5}, 5.4, 3.2, 4.6, 0.35, 1.0, false, plaster, dark_wood, tile_roof, lantern_em, cinnabar)
	add_qing_house(&m, {16.5, terrain_height(16.5, 22.0), 22.0}, 5.2, 3.1, 4.4, -0.65, -1.0, false, plaster, dark_wood, tile_roof, lantern_em, cinnabar)

	// --- Natural Sculpted Riverbank Shoreline Boulders & Alluvial Pebble Shoals ---
	{
		water_y: f32 = -0.35
		shingle := Vec4{0.46, 0.45, 0.38, MAT_ROCK}
		granite_sh := Vec4{0.35, 0.40, 0.39, MAT_ROCK}

		banks := [?][4]f32{
			{-15.8, -9.8, -1, 0.78},
			{-15.2, -9.0,  1, 0.72},
			{ -8.4, -2.0, -1, 0.50},
			{ -8.0, -2.4,  1, 0.44},
			{  2.8,  9.8, -1, 0.46},
			{  2.8, 14.2,  1, 0.52},
			{ 14.0, 23.0, -1, 0.58},
		}

		for bank, bi in banks {
			for i in 0 ..< 8 {
				seed := u32(38100 + bi * 1000 + i * 37)
				t := (f32(i) + hash_u32(seed)) / 8.0
				x := lerp_f32(bank[0], bank[1], t)
				rz := river_center_z(x)

				lo: f32 = 0.0
				hi: f32 = 8.5
				if raw_terrain_height(x, rz) >= water_y || raw_terrain_height(x, rz + bank[2] * hi) <= water_y {
					continue
				}
				for _ in 0 ..< 10 {
					mid := (lo + hi) * 0.5
					if raw_terrain_height(x, rz + bank[2] * mid) < water_y {
						lo = mid
					} else {
						hi = mid
					}
				}
				z := rz + bank[2] * hi
				lp := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
				if abs(lp.x) < 3.45 && abs(lp.z) < 8.2 {
					continue
				}
				if abs(x + 3.6) < 2.15 && abs(z - 5.30) < 2.15 {
					continue
				}
				if abs(x - 11.4) < 2.4 && abs(z - 10.6) < 2.6 {
					continue
				}

				r := bank[3] * (0.58 + hash_u32(seed + 1) * 0.58)
				yaw := hash_u32(seed + 2) * math.TAU
				p := Vec3{x, water_y - 0.08 * r, z}
				add_sculpted_rock_ledge(&m, p, {r, r * 0.62, r * 0.82}, yaw, seed + 11, true, 4, 8)

				for j in 0 ..< 3 {
					s := seed + 21 + u32(j) * 5
					px := x + (hash_u32(s) - 0.5) * 1.55
					pz := z + bank[2] * (hash_u32(s + 1) - 0.54) * 1.35
					gy := raw_terrain_height(px, pz)
					if gy < water_y - 0.16 || gy > water_y + 0.25 {
						continue
					}
					pr := 0.075 + hash_u32(s + 2) * 0.14
					pc := (j % 2 == 0) ? shingle : granite_sh
					add_ellipsoid(&m, {px, gy + pr * 0.06, pz}, {pr, pr * 0.36, pr * 0.74}, hash_u32(s + 3) * math.TAU, 2, 6, pc)
				}
			}
		}
	}

	// --- Sculpted Mountain Spring Grotto, Chiseled Natural Stone Basin & Split-Bamboo Aqueduct ---
	{
		spy := max(terrain_height(SPRING_POS.x, SPRING_POS.z), -0.35)
		sp := Vec3{SPRING_POS.x, spy, SPRING_POS.z}
		granite_b := Vec4{0.42, 0.44, 0.42, MAT_ROCK}
		wet_b     := Vec4{0.22, 0.29, 0.29, MAT_ROCK}
		rim_b     := Vec4{0.53, 0.54, 0.49, MAT_ROCK}
		bam_dark  := Vec4{0.44, 0.33, 0.18, MAT_BAMBOO}
		hemp_tie  := Vec4{0.46, 0.33, 0.19, MAT_WOOD}

		basin_prof := [7][2]f32{
			{0.96, -0.58}, {1.03, 0.16}, {1.12, 0.49},
			{1.15, 0.64},  {1.09, 0.705},
			{0.885, 0.685}, {0.86, 0.34},
		}
		basin_n :: 32
		rings: [7][basin_n]Vec3
		for i in 0 ..< basin_n {
			a := math.TAU * f32(i) / f32(basin_n)
			chip := hash_u32(u32(32100 + i)) - 0.5
			wobble := 0.024 * math.sin(3.0 * a) + 0.016 * chip
			notch := abs(i - 8) <= 1

			for pr, j in basin_prof {
				r := pr[0] + wobble * (j < 5 ? f32(1.0) : f32(0.25))
				h := pr[1] + chip * 0.018
				if notch && j >= 3 && j <= 5 {
					h = 0.602
					if j == 3 { r += 0.14 }
				}
				rings[j][i] = sp + Vec3{math.cos(a) * r, h, math.sin(a) * r}
			}
		}
		for j in 0 ..< 6 {
			col := (j >= 5) ? wet_b : ((j >= 3) ? rim_b : granite_b)
			for i in 0 ..< basin_n {
				k := (i + 1) % basin_n
				add_quad(&m, rings[j][i], rings[j + 1][i], rings[j + 1][k], rings[j][k], col)
			}
		}
		add_cylinder(&m, sp + Vec3{0, 0.28, 0}, 0.88, 0.88, 0.08, 24, wet_b)

		for a, i in ([7]f32{0.82, 1.98, 2.58, 3.20, 3.88, 4.62, 5.42}) {
			q := sp + Vec3{math.cos(a) * 1.24, 0, math.sin(a) * 1.24}
			r := 0.30 + hash_u32(u32(32200 + i)) * 0.24
			q.y = terrain_height(q.x, q.z) + r * 0.08
			add_sculpted_rock_ledge(&m, q, {r, r * 0.56, r * 0.80}, a, u32(32300 + i), true, 5, 10)
		}
		for pi in 0 ..< 5 {
			pa := f32(pi - 2) * 0.22
			px := sp.x + pa * 0.68
			pz := sp.z + 1.36 + (hash_u32(u32(32410 + pi)) - 0.5) * 0.22
			py := terrain_height(px, pz)
			add_ellipsoid(&m, {px, py + 0.02, pz}, {0.13, 0.042, 0.10}, pa, 3, 7, wet_b)
		}
		step_x := SPRING_POS.x + 1.68
		step_z := SPRING_POS.z
		step_y := terrain_height(step_x, step_z)
		add_ellipsoid(&m, {step_x, step_y - 0.045, step_z}, {0.54, 0.090, 0.68}, -0.12, 5, 14, stone_moss)

		aq_hi := Vec3{SPRING_POS.x - 3.35, spy + 1.56, SPRING_POS.z - 0.55}
		aq_lo := Vec3{SPRING_POS.x - 0.62, spy + 0.96, SPRING_POS.z - 0.12}
		add_springhead_grotto(&m, aq_hi)

		{
			ch_dir := vec3_norm(aq_lo - aq_hi)
			ch_side := vec3_norm(vec3_cross({0, 1, 0}, ch_dir))
			ch_up := vec3_cross(ch_dir, ch_side)
			r_out: f32 = 0.092
			r_in:  f32 = 0.068
			arc_n :: 8
			len_n :: 8
			start_p := aq_hi - ch_dir * 0.18
			for li in 0 ..< len_n {
				p0 := lerp_vec3(start_p, aq_lo, f32(li) / f32(len_n))
				p1 := lerp_vec3(start_p, aq_lo, f32(li + 1) / f32(len_n))
				for ai in 0 ..< arc_n {
					a0 := -math.PI * 0.92 + math.PI * 0.84 * f32(ai) / f32(arc_n)
					a1 := -math.PI * 0.92 + math.PI * 0.84 * f32(ai + 1) / f32(arc_n)
					d0 := ch_side * math.cos(a0) + ch_up * math.sin(a0)
					d1 := ch_side * math.cos(a1) + ch_up * math.sin(a1)
					add_quad(&m, p0 + d0 * r_out, p1 + d0 * r_out, p1 + d1 * r_out, p0 + d1 * r_out, bamboo_col)
					add_quad(&m, p0 + d1 * r_in, p1 + d1 * r_in, p1 + d0 * r_in, p0 + d0 * r_in, bam_dark)
					if ai == 0 {
						add_quad(&m, p0 + d0 * r_in, p1 + d0 * r_in, p1 + d0 * r_out, p0 + d0 * r_out, bamboo_col)
					}
					if ai == arc_n - 1 {
						add_quad(&m, p0 + d1 * r_out, p1 + d1 * r_out, p1 + d1 * r_in, p0 + d1 * r_in, bamboo_col)
					}
				}
			}
			for ni in 1 ..= 4 {
				nt := f32(ni) / 5.0
				np := lerp_vec3(aq_hi, aq_lo, nt)
				for ai in 0 ..< arc_n {
					a0 := -math.PI * 0.92 + math.PI * 0.84 * f32(ai) / f32(arc_n)
					a1 := -math.PI * 0.92 + math.PI * 0.84 * f32(ai + 1) / f32(arc_n)
					d0 := ch_side * math.cos(a0) + ch_up * math.sin(a0)
					d1 := ch_side * math.cos(a1) + ch_up * math.sin(a1)
					add_quad(&m, np - ch_dir * 0.025 + d0 * 0.104, np + ch_dir * 0.025 + d0 * 0.104, np + ch_dir * 0.025 + d1 * 0.104, np - ch_dir * 0.025 + d1 * 0.104, bam_dark)
				}
			}
		}

		for si in 0 ..< 2 {
			p := lerp_vec3(aq_hi, aq_lo, 0.40 + f32(si) * 0.36)
			joint := p - Vec3{0, 0.095, 0}
			for side in ([2]f32{-1.0, 1.0}) {
				foot := p + Vec3{0, 0, side * 0.34}
				foot.y = terrain_height(foot.x, foot.z)
				add_ellipsoid(&m, foot + Vec3{0, -0.02, 0}, {0.20, 0.095, 0.17}, 0.25, 4, 8, granite_b)
				foot.y += 0.04
				tip := joint + (joint - foot) * 0.24
				add_cylinder_between(&m, foot, tip, 0.044, 0.036, 8, bamboo_col)
			}
			add_rope_coil(&m, joint, 0.062, 0.011, 3, 0.022, hemp_tie)
		}
	}

	// --- Connected Broad-Shouldered Song-Dynasty Qianli Jiangshan Tu Karst Mountain Massifs ---
	Massif_Spec :: struct { r_mid, r_depth, a0, a1, max_h: f32, cols, rows, tier: int, seed: u32, pines: bool }
	massifs := [?]Massif_Spec{
		{72.0, 20.0, -2.62, -1.24, 37.0, 62, 10, 0, 5101, true},
		{80.0, 24.0, -1.72, -0.10, 33.5, 62, 10, 0, 5102, true},
		{76.0, 23.0, -0.64,  0.76, 34.0, 56, 10, 0, 5103, true},
		{80.0, 24.0,  0.38,  1.82, 31.0, 56, 10, 0, 5104, true},
		{76.0, 23.0,  1.42,  2.88, 30.5, 56, 10, 0, 5105, true},
		{72.0, 20.0,  2.48,  3.94, 38.0, 60, 10, 0, 5106, true},

		{108.0, 28.0, -2.95, -1.60, 54.0, 54, 9, 1, 5201, false},
		{115.0, 33.0, -2.06, -0.62, 55.0, 54, 9, 1, 5202, false},
		{112.0, 31.0, -1.10,  0.32, 51.0, 54, 9, 1, 5203, false},
		{116.0, 30.0, -0.12,  1.24, 49.0, 52, 9, 1, 5204, false},
		{112.0, 29.0,  0.84,  2.18, 48.0, 52, 9, 1, 5205, false},
		{118.0, 30.0,  1.80,  3.12, 50.0, 52, 9, 1, 5206, false},
		{108.0, 28.0,  2.72,  3.72, 55.0, 50, 9, 1, 5207, false},

		{154.0, 34.0, -3.22, -1.75, 68.0, 46, 8, 2, 5301, false},
		{160.0, 36.0, -2.22, -0.70, 69.0, 46, 8, 2, 5302, false},
		{156.0, 34.0, -1.16,  0.34, 65.0, 46, 8, 2, 5303, false},
		{162.0, 34.0, -0.10,  1.38, 62.0, 44, 8, 2, 5304, false},
		{158.0, 34.0,  0.94,  2.42, 63.0, 44, 8, 2, 5305, false},
		{154.0, 34.0,  1.98,  3.46, 68.0, 46, 8, 2, 5306, false},
	}
	for ms in massifs {
		add_karst_massif_ridge(&m, ms.r_mid, ms.r_depth, ms.a0, ms.a1, -8.5, ms.max_h, ms.cols, ms.rows, ms.tier, ms.seed, ms.pines)
	}

	// --- Distant Poetic Cliffside Cloud-Listening Pavilion (Tingyun Ting) & Ridge Pines (NW Backdrop {-42, -44}) ---
	cp_x: f32 = -42.0
	cp_z: f32 = -44.0
	nw_t0 := len(m.indices)
	add_karst_buttress(&m, {cp_x, -4.0, cp_z}, 14.5, 11.8, 28.6, 0.42, 913)
	nw_t1 := len(m.indices)
	z2_add_skyline_stair_ribbon(&m, cp_x, cp_z, nw_t0, nw_t1, true)
	s2_add_ridge_watchtower(&m, {-49.0, 40.0, -43.0}, nw_t0, nw_t1)
	add_cloud_pavilion(&m, {cp_x, 24.4, cp_z}, 1.38)
	for pi in 0 ..< 7 {
		pa := f32(pi) * 0.92 + 0.35
		pr := 5.2 + hash_u32(u32(pi * 37 + 19)) * 3.8
		px_p := cp_x + math.cos(pa) * pr
		pz_p := cp_z + math.sin(pa) * pr
		py_p := 23.0 - pr * 0.26
		add_distant_crest_pine(&m, {px_p, py_p, pz_p}, 3.6 + hash_u32(u32(pi * 53)) * 2.4, pa + 0.8, u32(600 + pi * 17))
	}

	// --- High Southeastern Cliffside Buttress + Swept 5-Tier Upturned-Eave Shan-Shui Pagoda at {30.0, 50.0} ---
	pg_x: f32 = 30.0
	pg_z: f32 = 50.0
	se_t0 := len(m.indices)
	add_karst_buttress(&m, {pg_x, -4.0, pg_z}, 12.6, 10.4, 24.8, -0.58, 777)
	se_t1 := len(m.indices)
	z2_add_skyline_stair_ribbon(&m, pg_x, pg_z, se_t0, se_t1, false)
	s2_add_ridge_watchtower(&m, {36.0, 40.0, 49.0}, se_t0, se_t1)
	{
		pg_base := Vec3{pg_x, 20.6, pg_z}
		pg_ink   := Vec4{0.105, 0.155, 0.175, MAT_ROOF}
		pg_slate := Vec4{0.185, 0.265, 0.285, MAT_ROOF}
		PG_SUB :: 8
		PG_N   :: 8 * PG_SUB
		pg_ring :: proc(p: Vec3, r, h, l: f32, i: int) -> Vec3 {
			k := (i % PG_N + PG_N) % PG_N
			u := f32(k % PG_SUB) / f32(PG_SUB)
			a := f32(k / PG_SUB) * math.TAU / 8.0
			b := a + math.TAU / 8.0
			q := 2.0 * u - 1.0
			v := q * q
			lift := v * v * (0.48 + 0.52 * v)
			return p + Vec3{r * ((1.0 - u) * math.cos(a) + u * math.cos(b)), h + l * lift, r * ((1.0 - u) * math.sin(a) + u * math.sin(b))}
		}
		pg_band :: proc(m: ^Mesh_Data, p, A, B: Vec3, c: Vec4, hard_flat := false) {
			for i in 0 ..< PG_N {
				a := pg_ring(p, A.x, A.y, A.z, i)
				b := pg_ring(p, B.x, B.y, B.z, i)
				d := pg_ring(p, A.x, A.y, A.z, i + 1)
				e := pg_ring(p, B.x, B.y, B.z, i + 1)
				N0 := vec3_cross(b - a, e - a)
				N1 := vec3_cross(e - a, d - a)
				if hard_flat || mesh_dot(N0, N1) <= 0 {
					fn := vec3_norm(N0 + N1)
					add_quad_normals(m, a, b, e, d, fn, fn, fn, fn, c)
				} else {
					t0 := d - pg_ring(p, A.x, A.y, A.z, i - int(i % PG_SUB != 0))
					t1 := pg_ring(p, B.x, B.y, B.z, i + 1 + int(i % PG_SUB != PG_SUB - 1)) - b
					n0 := vec3_norm(vec3_cross(b - a, t0))
					n1 := vec3_norm(vec3_cross(e - d, t1))
					if mesh_dot(n0, N0) <= 0 || mesh_dot(n1, N1) <= 0 {
						fn := vec3_norm(N0 + N1)
						add_quad_normals(m, a, b, e, d, fn, fn, fn, fn, c)
					} else {
						add_quad_normals(m, a, b, e, d, n0, n0, n1, n1, c)
					}
				}
			}
		}
		pg_band(&m, pg_base, {3.10, -0.50, 0}, {2.52, 0.74, 0}, stone_dark)
		pg_band(&m, pg_base, {2.52,  0.74, 0}, {2.41, 0.85, 0}, stone_trim)
		pg_band(&m, pg_base, {2.41,  0.85, 0}, {1.95, 0.85, 0}, stone_col)
		py_pg: f32 = 0.85
		sp_rings := [5][2]f32{{0.056, 0.0}, {0.064, 0.036}, {0.039, 0.071}, {0.046, 0.103}, {0.017, 0.158}}
		for tier in 0 ..< 5 {
			ft := f32(tier)
			w := 1.95 - 0.27 * ft
			h := 1.85 - 0.16 * ft
			y := py_pg + h
			nr := (tier == 4) ? f32(0.46) : (w - 0.27)
			P_pg := [11]Vec3{
				{w, py_pg, 0}, {0.90 * w, y - 0.24, 0}, {1.03 * w, y - 0.18, 0}, {1.40 * w, y - 0.16, 0.21},
				{1.58 * w, y - 0.12, 0.43}, {1.62 * w, y - 0.06, 0.46}, {1.56 * w, y - 0.02, 0.44},
				{1.38 * w, y, 0.205}, {1.16 * w, y + 0.045, 0.052}, {w, y + 0.12, 0}, {nr, y + 0.20, 0},
			}
			C_pg := [10]Vec4{
				(tier % 2 == 0) ? plaster : stone_trim, dark_wood, wood_col, dark_wood,
				pg_ink, pg_slate, pg_ink, tile_roof, pg_slate, pg_ink,
			}
			for j in 0 ..< 10 {
				pg_band(&m, pg_base, P_pg[j], P_pg[j + 1], C_pg[j], j == 4 || j == 5)
			}
			// Pass-4 Zenith auxiliary secondary pagoda eave skirts on tiers 1 & 3!
			if tier == 1 || tier == 3 {
				pg_jade := Vec4{0.24, 0.36, 0.36, MAT_ROOF}
				S_pg := [7]Vec3{
					{0.91 * w, y - 0.63, 0}, {1.19 * w, y - 0.68, 0.095}, {1.39 * w, y - 0.70, 0.265},
					{1.43 * w, y - 0.65, 0.30}, {1.35 * w, y - 0.60, 0.265}, {1.08 * w, y - 0.53, 0.035}, {0.91 * w, y - 0.47, 0},
				}
				SC_pg := [6]Vec4{dark_wood, pg_ink, pg_jade, pg_jade, pg_ink, pg_ink}
				for sj in 0 ..< 6 {
					pg_band(&m, pg_base, S_pg[sj], S_pg[sj + 1], SC_pg[sj], sj == 2 || sj == 3)
				}
			}
			// 8 upturned octagonal corner pagoda spires per tier (40 total!)
			sc_sp := 1.0 - 0.085 * ft
			for k in 0 ..< 8 {
				th := f32(k) * math.TAU / 8.0
				O_sp := pg_base + Vec3{1.56 * w * math.cos(th), y + 0.395, 1.56 * w * math.sin(th)}
				sq: [5][8]Vec3
				for r in 0 ..< 5 {
					for i in 0 ..< 8 {
						a := math.TAU * f32(i) / 8.0
						sq[r][i] = O_sp + Vec3{sp_rings[r][0] * math.cos(a), sp_rings[r][1], sp_rings[r][0] * math.sin(a)} * sc_sp
					}
				}
				for r in 0 ..< 4 {
					sc_c := (r % 2 == 0) ? pg_ink : pg_slate
					for i in 0 ..< 8 {
						inext := (i + 1) % 8
						am := math.TAU * (f32(i) + 0.5) / 8.0
						add_arch_quad(&m, sq[r][i], sq[r + 1][i], sq[r + 1][inext], sq[r][inext], {math.cos(am), 0.1, math.sin(am)}, sc_c)
					}
				}
				tip_sp := O_sp + Vec3{0, 0.225 * sc_sp, 0}
				for i in 0 ..< 8 {
					inext := (i + 1) % 8
					am := math.TAU * (f32(i) + 0.5) / 8.0
					add_arch_tri(&m, sq[4][i], tip_sp, sq[4][inext], {math.cos(am), 0.4, math.sin(am)}, pg_ink)
				}
				// Pass-5 Singularity: Hanging cast-bronze pagoda corner wind-bell (40 total across 5 tiers!)
				s2_add_pagoda_wind_bell(&m, pg_base + Vec3{1.565 * w * math.cos(th), y + 0.305, 1.565 * w * math.sin(th)}, sc_sp)
			}
			// Pass-5 Singularity: Wrap-around 8-sided pagoda wooden balcony & balusters per tier!
			{
				b_pg := py_pg + 0.045
				cedar_pg := Vec4{0.36, 0.145, 0.085, MAT_WOOD}
				pg_band(&m, pg_base, {0.97 * w, b_pg - 0.10, 0}, {1.24 * w, b_pg - 0.075, 0}, dark_wood, false)
				pg_band(&m, pg_base, {1.24 * w, b_pg - 0.075, 0}, {1.27 * w, b_pg, 0}, cedar_pg, true)
				pg_band(&m, pg_base, {1.27 * w, b_pg, 0}, {0.98 * w, b_pg, 0}, wood_col, false)
				s2_add_pagoda_balcony_rails(&m, pg_base, w, b_pg, sc_sp, cedar_pg, brass_col)
			}
			py_pg = y + 0.20
		}
		F_pg := [9]Vec3{
			{0.46, py_pg, 0}, {0.39, py_pg + 0.12, 0}, {0.25, py_pg + 0.18, 0}, {0.32, py_pg + 0.36, 0},
			{0.22, py_pg + 0.55, 0}, {0.12, py_pg + 0.61, 0}, {0.19, py_pg + 0.69, 0},
			{0.09, py_pg + 0.77, 0}, {0.025, py_pg + 1.94, 0},
		}
		for j in 0 ..< 8 {
			pg_band(&m, pg_base, F_pg[j], F_pg[j + 1], (j == 2 || j == 3) ? lantern_em : brass_col)
		}
		for i in 0 ..< PG_N {
			add_tri(&m, pg_ring(pg_base, 0.025, py_pg + 1.94, 0, i), pg_base + Vec3{0, py_pg + 2.06, 0}, pg_ring(pg_base, 0.025, py_pg + 1.94, 0, i + 1), brass_col)
		}
		// Pass-4 Zenith 5-parasol bronze pagoda spire!
		z2_add_skyline_parasol_spire(&m, pg_base + Vec3{0, py_pg + 1.94, 0}, 0.86)
	}
	for pi in 0 ..< 4 {
		pa := f32(pi) * 1.55 + 0.7
		add_distant_crest_pine(&m, {pg_x + math.cos(pa) * 5.2, 19.6, pg_z + math.sin(pa) * 5.2}, 3.8 + f32(pi % 2) * 1.4, pa, u32(720 + pi * 13))
	}

	// --- Gnarled Huangshan Pine Trunks (iconic base set) & Autumn Maple Accent Trunks ---
	for tr, idx in PINE_POSITIONS {
		ty := terrain_height(tr.x, tr.z)
		yaw := tr.lean > 0 ? (0.15 + hash_u32(u32(idx * 19 + 5)) * 0.95) : (math.PI - 0.15 - hash_u32(u32(idx * 23 + 3)) * 0.95)
		add_pine_trunk(&m, {tr.x, ty, tr.z}, tr.z_scale, yaw, u32(idx + 101))
	}
	for mp, idx in MAPLE_POSITIONS {
		ty := terrain_height(mp.x, mp.z)
		add_maple_trunk(&m, {mp.x, ty, mp.z}, mp.scale, mp.yaw, u32(801 + idx * 37))
	}

	// Pass-5 Singularity: 12 graceful swimming 3D Sichuan Koi fish (jinli) in the calm bridge/pier river eddy!
	s2_emit_river_jinli(&m)

	return m
}


// =========================================================================
// 4. WORLD-DRESSING BUILDERS (from data/world_props.json)
// =========================================================================

// Upgraded Mid-Qing wooden proclamation noticeboard with grounded stone drum footings,
// chamfered posts, knee braces, curved 3D-tiled rooflet & pasted slips with red official seals!
@(private)
add_decree_post :: proc(m: ^Mesh_Data, base: Vec3, s, yaw: f32) {
	dark_wood  := Vec4{0.23, 0.14, 0.09, MAT_WOOD}
	wood_col   := Vec4{0.42, 0.27, 0.16, MAT_WOOD}
	stone_dark := Vec4{0.40, 0.41, 0.38, MAT_COBBLE}
	tile_roof  := Vec4{0.19, 0.26, 0.29, MAT_ROOF}
	ridge_trim := Vec4{0.27, 0.38, 0.39, MAT_ROOF}
	edict_yel  := Vec4{0.90, 0.78, 0.44, MAT_MATTE}
	ink_dark   := Vec4{0.14, 0.13, 0.14, MAT_MATTE}
	cinnabar   := Vec4{0.72, 0.17, 0.12, MAT_GLAZED}
	P :: proc(b, q: Vec3, yaw, s: f32) -> Vec3 { return b + rot_y(q * s, yaw) }

	for sx in ([2]f32{-0.64, 0.64}) {
		fp := P(base, {sx, 0, 0}, yaw, s)
		add_grounded_box(m, fp, 0.24 * s, 0.24 * s, base.y + 0.16 * s, base.y - 0.58, yaw, stone_dark)
		add_beveled_box(m, P(base, {sx, 0.96, 0}, yaw, s), {0.14 * s, 1.94 * s, 0.14 * s}, yaw, 0.012 * s, dark_wood)
		add_cylinder_between(m, P(base, {sx, 1.56, 0}, yaw, s), P(base, {sx * 0.56, 1.84, 0}, yaw, s), 0.036 * s, 0.032 * s, 8, wood_col)
		// Pass-4 Carved 16-sector lotus timber bosses at post heads (sx, 1.745, 0)
		boss_prof := [6][2]f32{{0.061, 0.047}, {0.074, 0.055}, {0.083, 0.042}, {0.094, 0.046}, {0.106, 0.025}, {0.111, 0.009}}
		BN_D :: 16
		br: [6][BN_D]Vec3
		for ri in 0 ..< 6 {
			zz, r0 := boss_prof[ri][0], boss_prof[ri][1]
			for ci in 0 ..< BN_D {
				th := math.TAU * f32(ci) / f32(BN_D)
				rr := (ri >= 1 && ri <= 4) ? (r0 * (1.0 + 0.075 * math.cos(8.0 * th))) : r0
				br[ri][ci] = P(base, {sx + rr * math.cos(th), 1.745 + rr * math.sin(th), zz}, yaw, s)
			}
		}
		fwd_b := rot_y({0, 0, 1}, yaw)
		for ri in 0 ..< 5 {
			bc := (ri % 2 == 0) ? wood_col : dark_wood
			for ci in 0 ..< BN_D {
				cn := (ci + 1) % BN_D
				am := math.TAU * (f32(ci) + 0.5) / f32(BN_D)
				z2_emit_quad_flat(m, br[ri][ci], br[ri + 1][ci], br[ri + 1][cn], br[ri][cn], rot_y({math.cos(am), math.sin(am), 0.35}, yaw), bc)
			}
		}
		b0_c := P(base, {sx, 1.745, boss_prof[0][0]}, yaw, s)
		b5_c := P(base, {sx, 1.745, boss_prof[5][0]}, yaw, s)
		for ci in 0 ..< BN_D {
			cn := (ci + 1) % BN_D
			z2_emit_tri_flat(m, b0_c, br[0][cn], br[0][ci], -fwd_b, dark_wood)
			z2_emit_tri_flat(m, b5_c, br[5][ci], br[5][cn],  fwd_b, wood_col)
		}
	}
	add_beveled_box(m, P(base, {0, 1.24, 0}, yaw, s), {1.36 * s, 0.92 * s, 0.095 * s}, yaw, 0.012 * s, dark_wood)
	add_beveled_box(m, P(base, {0, 1.24, 0.025}, yaw, s), {1.16 * s, 0.74 * s, 0.066 * s}, yaw, 0.006 * s, wood_col)
	add_beveled_box(m, P(base, {0, 1.84, 0}, yaw, s), {1.72 * s, 0.11 * s, 0.22 * s}, yaw, 0.010 * s, dark_wood)

	for side in ([2]f32{-1.0, 1.0}) {
		e0 := P(base, {-0.92, 1.84, side * 0.38}, yaw, s)
		e1 := P(base, { 0.92, 1.84, side * 0.38}, yaw, s)
		r0 := P(base, {-0.88, 2.08, 0.0}, yaw, s)
		r1 := P(base, { 0.88, 2.08, 0.0}, yaw, s)
		add_arch_tiled_roof_panel(m, e0, e1, r1, r0, 0.035 * s, 14, tile_roof, ridge_trim, ridge_trim)

		// Pass-4: 14x5 overlapping curved ceramic rain-hood tile lips per slope!
		R_hood :: proc(d, u, v: f32) -> Vec3 {
			return {(2.0 * u - 1.0) * (0.92 - 0.04 * v), 1.84 + 0.24 * v - 0.14 * v * (1.0 - v), d * 0.38 * (1.0 - v)}
		}
		out_z := rot_y({0, 0, side}, yaw)
		for ti in 0 ..< 14 {
			for tj in 0 ..< 5 {
				vv := (f32(tj) + 0.025) / 5.0
				qf: [7]Vec3
				qr: [7]Vec3
				qd: [7]Vec3
				for tk in 0 ..= 6 {
					t := f32(tk) / 6.0
					uu := (f32(ti) + 0.08 + 0.84 * t) / 14.0
					lq := R_hood(side, uu, vv) + Vec3{0, 0.006 + 0.009 * 4.0 * t * (1.0 - t), 0}
					lqr := R_hood(side, uu, vv + 0.032) + Vec3{0, 0.005, 0}
					qf[tk] = P(base, lq, yaw, s)
					qr[tk] = P(base, lqr, yaw, s)
					qd[tk] = P(base, {lq.x, lq.y - 0.008, lq.z}, yaw, s)
				}
				for tk in 0 ..< 6 {
					z2_emit_quad_flat(m, qf[tk], qf[tk + 1], qr[tk + 1], qr[tk], {0, 1, 0}, ridge_trim)
					z2_emit_quad_flat(m, qf[tk], qd[tk], qd[tk + 1], qf[tk + 1], out_z, tile_roof)
				}
			}
		}

		// Pass-4: Paired crouching glazed ceramic ridge lions facing outward at d * 0.690!
		z2_emit_ellipsoid(m, P(base, {side * 0.674, 2.119, 0}, yaw, s), Vec3{0.066, 0.039, 0.035} * s, yaw, 6, 10, ridge_trim)
		z2_emit_ellipsoid(m, P(base, {side * 0.724, 2.151, 0}, yaw, s), Vec3{0.034, 0.032, 0.031} * s, yaw, 6, 10, ridge_trim)
		z2_emit_ellipsoid(m, P(base, {side * 0.751, 2.144, 0}, yaw, s), Vec3{0.018, 0.012, 0.021} * s, yaw, 6, 10, ridge_trim)
		for ez in ([2]f32{-1.0, 1.0}) {
			z2_emit_ellipsoid(m, P(base, {side * 0.711, 2.176, ez * 0.018}, yaw, s), Vec3{0.011, 0.017, 0.009} * s, yaw, 4, 8, tile_roof)
			z2_emit_ellipsoid(m, P(base, {side * 0.746, 2.159, ez * 0.021}, yaw, s), Vec3{0.005, 0.005, 0.004} * s, yaw, 3, 6, ink_dark)
		}
	}

	// Pass-4 Curled-corner 21x11 layered yellowed imperial edicts, raised guanyin cinnabar wax seals,
	// broken calligraphic brush strokes, caravan route map & lower mortised post braces!
	emit_curled_sheet :: proc(m: ^Mesh_Data, base: Vec3, yaw, s, cx, cy, w, h, roll, thick, lift_l, front_z: f32, col: Vec4) {
		SU :: 21
		SV :: 11
		st := SU + 1
		cr, sr := math.cos(roll), math.sin(roll)
		f_pts: [(SU + 1) * (SV + 1)]Vec3
		b_pts: [(SU + 1) * (SV + 1)]Vec3
		for j in 0 ..= SV {
			v := f32(j) / f32(SV)
			b_c := max(f32(0.0), 1.0 - v / 0.21)
			for i in 0 ..= SU {
				u := f32(i) / f32(SU)
				a_c := max(f32(0.0), 1.0 - min(u, 1.0 - u) / 0.23)
				k := a_c * a_c * b_c * b_c
				x := (u - 0.5) * w
				y := (v - 0.5) * h + 0.28 * lift_l * k
				z := front_z + lift_l * k
				qf := Vec3{cx + x * cr - y * sr, cy + x * sr + y * cr, z}
				qb := Vec3{qf.x, qf.y, qf.z - thick}
				f_pts[j * st + i] = base + rot_y(qf * s, yaw)
				b_pts[j * st + i] = base + rot_y(qb * s, yaw)
			}
		}
		fwd_w := rot_y({0, 0, 1}, yaw)
		f_nrm: [(SU + 1) * (SV + 1)]Vec3
		for j in 0 ..= SV {
			j0, j1 := max(j - 1, 0), min(j + 1, SV)
			for i in 0 ..= SU {
				i0, i1 := max(i - 1, 0), min(i + 1, SU)
				du := f_pts[j * st + i1] - f_pts[j * st + i0]
				dv := f_pts[j1 * st + i] - f_pts[j0 * st + i]
				nr := vec3_cross(du, dv)
				if mesh_dot(nr, fwd_w) < 0 { nr = -nr }
				f_nrm[j * st + i] = (mesh_dot(nr, nr) > 1e-14) ? vec3_norm(nr) : fwd_w
			}
		}
		for j in 0 ..< SV {
			for i in 0 ..< SU {
				i00 := j * st + i
				i10 := i00 + 1
				i11 := i00 + st + 1
				i01 := i00 + st
				add_quad_normals(m, f_pts[i00], f_pts[i10], f_pts[i11], f_pts[i01], f_nrm[i00], f_nrm[i10], f_nrm[i11], f_nrm[i01], col)
				add_quad_normals(m, b_pts[i00], b_pts[i01], b_pts[i11], b_pts[i10], -f_nrm[i00], -f_nrm[i01], -f_nrm[i11], -f_nrm[i10], col)
			}
		}
		for i in 0 ..< SU {
			add_arch_quad(m, f_pts[i], f_pts[i + 1], b_pts[i + 1], b_pts[i], rot_y({sr, -cr, 0}, yaw), col)
			add_arch_quad(m, f_pts[SV * st + i], f_pts[SV * st + i + 1], b_pts[SV * st + i + 1], b_pts[SV * st + i], rot_y({-sr, cr, 0}, yaw), col)
		}
		for j in 0 ..< SV {
			add_arch_quad(m, f_pts[j * st], f_pts[(j + 1) * st], b_pts[(j + 1) * st], b_pts[j * st], rot_y({-cr, -sr, 0}, yaw), col)
			add_arch_quad(m, f_pts[j * st + SU], f_pts[(j + 1) * st + SU], b_pts[(j + 1) * st + SU], b_pts[j * st + SU], rot_y({cr, sr, 0}, yaw), col)
		}
	}
	emit_chop :: proc(m: ^Mesh_Data, base: Vec3, yaw, s, cx, cy, W, roll, front_z: f32, hi_c: Vec4) {
		slab_c := Vec4{0.54, 0.09, 0.065, MAT_GLAZED}
		cr, sr := math.cos(roll), math.sin(roll)
		// Raised 24-sector scalloped cinnabar wax skirt (guanyin seal drop)
		WS :: 24
		w_cfg := [3][2]f32{{0.0005, 1.0}, {0.004, 1.025}, {0.008, 0.94}}
		wr: [3][WS]Vec3
		for ri in 0 ..< 3 {
			dz, rs := w_cfg[ri][0], w_cfg[ri][1]
			for ci in 0 ..< WS {
				th := math.TAU * f32(ci) / f32(WS)
				rr := W * (0.59 + 0.018 * math.sin(5.0 * th) + 0.012 * math.cos(7.0 * th)) * rs
				lx, ly := rr * math.cos(th), rr * math.sin(th)
				wr[ri][ci] = base + rot_y(Vec3{cx + lx * cr - ly * sr, cy + lx * sr + ly * cr, front_z + dz} * s, yaw)
			}
		}
		fwd_w := rot_y({0, 0, 1}, yaw)
		for ri in 0 ..< 2 {
			for ci in 0 ..< WS {
				cn := (ci + 1) % WS
				am := math.TAU * (f32(ci) + 0.5) / f32(WS)
				z2_emit_quad_flat(m, wr[ri][ci], wr[ri + 1][ci], wr[ri + 1][cn], wr[ri][cn], rot_y({math.cos(am), math.sin(am), 0.2}, yaw), slab_c)
			}
		}
		w_bot := base + rot_y(Vec3{cx, cy, front_z + w_cfg[0][0]} * s, yaw)
		w_top := base + rot_y(Vec3{cx, cy, front_z + w_cfg[2][0]} * s, yaw)
		for ci in 0 ..< WS {
			cn := (ci + 1) % WS
			z2_emit_tri_flat(m, w_bot, wr[0][cn], wr[0][ci], -fwd_w, slab_c)
			z2_emit_tri_flat(m, w_top, wr[2][ci], wr[2][cn],  fwd_w, hi_c)
		}
		add_box_rot(m, base + rot_y(Vec3{cx, cy, front_z + 0.005} * s, yaw), {W * s, W * s, 0.012 * s}, 0, yaw, roll, slab_c)
		rects := [7][4]f32{
			{0,  0.425, 1.0, 0.15}, {0, -0.425, 1.0, 0.15}, {-0.425, 0, 0.15, 0.70}, {0.425, 0, 0.15, 0.70},
			{-0.16, 0, 0.09, 0.52}, {0.13, 0, 0.09, 0.52}, {0, 0.08, 0.20, 0.075},
		}
		for rc in rects {
			dx, dy := rc[0] * W, rc[1] * W
			rx := cx + dx * cr - dy * sr
			ry := cy + dx * sr + dy * cr
			add_box_rot(m, base + rot_y(Vec3{rx, ry, front_z + 0.013} * s, yaw), {rc[2] * W * s, rc[3] * W * s, 0.006 * s}, 0, yaw, roll, hi_c)
		}
	}

	// Main imperial edict + 4x11 broken brush calligraphy strokes + large guanyin seal
	emit_curled_sheet(m, base, yaw, s, -0.08, 1.26, 0.62, 0.66, 0.0, 0.018, 0.036, 0.071, edict_yel)
	for col_i in 0 ..< 4 {
		for row_j in 0 ..< 11 {
			cx := -0.310 + 0.072 * f32(col_i)
			cy :=  1.525 - 0.034 * f32(row_j)
			sw := 0.018 + 0.003 * f32((col_i + row_j) % 3)
			add_box(m, P(base, {cx, cy, 0.073}, yaw, s), {sw * s, 0.014 * s, 0.005 * s}, yaw, ink_dark)
		}
	}
	emit_chop(m, base, yaw, s, 0.100, 1.040, 0.102, 0.0, 0.071, cinnabar)

	// Overlapping right caravan-route edict + cubic-Bezier caravan map + 8 crimson station discs + wax seal
	emit_curled_sheet(m, base, yaw, s, 0.357, 1.245, 0.290, 0.445, 0.060, 0.010, 0.024, 0.106, Vec4{0.88, 0.785, 0.530, MAT_MATTE})
	{
		knots := [8]Vec2{
			{-0.105, 0.130}, {-0.067, 0.080}, {-0.014, 0.105}, {0.033, 0.042},
			{ 0.094, 0.063}, { 0.072, -0.015}, {-0.021, -0.053}, {-0.073, -0.104},
		}
		cr_m, sr_m := math.cos(f32(0.060)), math.sin(f32(0.060))
		map_pt :: proc(base: Vec3, yaw, s, cr, sr, lx, ly, z: f32) -> Vec3 {
			return base + rot_y(Vec3{0.357 + lx * cr - ly * sr, 1.245 + lx * sr + ly * cr, z} * s, yaw)
		}
		route: [36]Vec2
		route[0] = knots[0]
		for si in 0 ..< 7 {
			ka, kb := knots[si], knots[si + 1]
			dv := kb - ka
			dl := math.sqrt(dv.x * dv.x + dv.y * dv.y)
			nv := (dl > 1e-5) ? Vec2{-dv.y / dl, dv.x / dl} : Vec2{0, 1}
			c1 := ka + dv * 0.33 + nv * 0.009
			c2 := kb - dv * 0.33 - nv * 0.006
			for st in 1 ..= 5 {
				t := f32(st) / 5.0
				mt := 1.0 - t
				route[si * 5 + st] = ka * (mt * mt * mt) + c1 * (3.0 * mt * mt * t) + c2 * (3.0 * mt * t * t) + kb * (t * t * t)
			}
		}
		fwd_m := rot_y({0, 0, 1}, yaw)
		rl: [36]Vec3
		rr: [36]Vec3
		for i in 0 ..< 36 {
			tg := f32(i) / 35.0
			dp := route[min(i + 1, 35)] - route[max(i - 1, 0)]
			dl := math.sqrt(dp.x * dp.x + dp.y * dp.y)
			nv := (dl > 1e-5) ? Vec2{-dp.y / dl, dp.x / dl} : Vec2{0, 1}
			hw := 0.0028 + 0.0006 * math.sin(17.0 * tg)
			pl := route[i] - nv * hw
			pr := route[i] + nv * hw
			rl[i] = map_pt(base, yaw, s, cr_m, sr_m, pl.x, pl.y, 0.1075)
			rr[i] = map_pt(base, yaw, s, cr_m, sr_m, pr.x, pr.y, 0.1075)
		}
		for i in 0 ..< 35 {
			z2_emit_quad_flat(m, rl[i], rr[i], rr[i + 1], rl[i + 1], fwd_m, ink_dark)
		}
		sta_c := Vec4{0.62, 0.22, 0.105, MAT_MATTE}
		for kn in knots {
			ctr := map_pt(base, yaw, s, cr_m, sr_m, kn.x, kn.y, 0.109)
			for ci in 0 ..< 10 {
				a0 := math.TAU * f32(ci) / 10.0
				a1 := math.TAU * f32((ci + 1) % 10) / 10.0
				p0 := map_pt(base, yaw, s, cr_m, sr_m, kn.x + 0.0075 * math.cos(a0), kn.y + 0.0075 * math.sin(a0), 0.109)
				p1 := map_pt(base, yaw, s, cr_m, sr_m, kn.x + 0.0075 * math.cos(a1), kn.y + 0.0075 * math.sin(a1), 0.109)
				z2_emit_tri_flat(m, ctr, p0, p1, fwd_m, sta_c)
			}
		}
	}
	emit_chop(m, base, yaw, s, 0.409, 1.106, 0.062, 0.060, 0.106, cinnabar)

	// Left overlapping yellowed merchant slip + wax seal
	emit_curled_sheet(m, base, yaw, s, -0.441, 1.290, 0.170, 0.390, -0.055, 0.010, 0.020, 0.094, Vec4{0.84, 0.710, 0.425, MAT_MATTE})
	for li in 0 ..< 2 {
		add_box_rot(m, P(base, {-0.468 + 0.054 * f32(li), 1.320, 0.096}, yaw, s), {0.016 * s, 0.22 * s, 0.005 * s}, 0, yaw, -0.055, ink_dark)
	}
	emit_chop(m, base, yaw, s, -0.441, 1.164, 0.055, -0.055, 0.094, cinnabar)

	// Twin 16-sector carved glazed roof ridge finials at X = +/-0.835
	fin_rings := [8][2]f32{
		{2.055, 0.040}, {2.087, 0.045}, {2.098, 0.035}, {2.110, 0.043},
		{2.122, 0.030}, {2.140, 0.037}, {2.160, 0.021}, {2.172, 0.008},
	}
	for fx in ([2]f32{-0.835, 0.835}) {
		fq: [8][16]Vec3
		for r in 0 ..< 8 {
			for i in 0 ..< 16 {
				th := math.TAU * f32(i) / 16.0
				fq[r][i] = P(base, {fx + fin_rings[r][1] * math.cos(th), fin_rings[r][0], fin_rings[r][1] * math.sin(th)}, yaw, s)
			}
		}
		for r in 0 ..< 7 {
			fc := (r == 1 || r == 3 || r == 5) ? ridge_trim : tile_roof
			for i in 0 ..< 16 {
				inext := (i + 1) % 16
				am := math.TAU * (f32(i) + 0.5) / 16.0
				add_arch_quad(m, fq[r][i], fq[r + 1][i], fq[r + 1][inext], fq[r][inext], rot_y({math.cos(am), 0, math.sin(am)}, yaw), fc)
			}
		}
		b_ctr := P(base, {fx, 2.055, 0}, yaw, s)
		t_ctr := P(base, {fx, 2.172, 0}, yaw, s)
		for i in 0 ..< 16 {
			inext := (i + 1) % 16
			add_arch_tri(m, b_ctr, fq[0][i], fq[0][inext], {0, -1, 0}, tile_roof)
			add_arch_tri(m, t_ctr, fq[7][inext], fq[7][i], {0, 1, 0}, tile_roof)
		}
	}

	// Lower mortised diagonal wooden post braces + dark-wood mortise cheeks
	for d in ([2]f32{-1.0, 1.0}) {
		A_br := Vec3{d * 0.608, 0.355, 0}
		B_br := Vec3{d * 0.350, 0.812, 0}
		T_br := vec3_norm(B_br - A_br)
		U_br := Vec3{-T_br.y, T_br.x, 0}
		V_br := Vec3{0, 0, 1}
		emit_oriented_brace :: proc(m: ^Mesh_Data, base: Vec3, yaw, s: f32, p0, p1, U, V, T: Vec3, hu, hv: f32, col: Vec4) {
			a := [4]Vec3{
				base + rot_y((p0 - U * hu - V * hv) * s, yaw), base + rot_y((p0 + U * hu - V * hv) * s, yaw),
				base + rot_y((p0 + U * hu + V * hv) * s, yaw), base + rot_y((p0 - U * hu + V * hv) * s, yaw),
			}
			b := [4]Vec3{
				base + rot_y((p1 - U * hu - V * hv) * s, yaw), base + rot_y((p1 + U * hu - V * hv) * s, yaw),
				base + rot_y((p1 + U * hu + V * hv) * s, yaw), base + rot_y((p1 - U * hu + V * hv) * s, yaw),
			}
			cm := base + rot_y((p0 + p1) * (0.5 * s), yaw)
			for e in 0 ..< 4 {
				en := (e + 1) % 4
				qa, qb, qc, qd := a[e], b[e], b[en], a[en]
				add_arch_quad(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), col)
			}
			wT := rot_y(T, yaw)
			add_arch_quad(m, a[0], a[1], a[2], a[3], -wT, col)
			add_arch_quad(m, b[0], b[1], b[2], b[3],  wT, col)
		}
		emit_oriented_brace(m, base, yaw, s, A_br, B_br, U_br, V_br, T_br, 0.034, 0.029, wood_col)
		C_ch := A_br + (B_br - A_br) * 0.14
		D_ch := B_br - (B_br - A_br) * 0.13
		emit_oriented_brace(m, base, yaw, s, C_ch - T_br * 0.013, C_ch + T_br * 0.013, U_br, V_br, T_br, 0.039, 0.034, dark_wood)
		emit_oriented_brace(m, base, yaw, s, D_ch - T_br * 0.013, D_ch + T_br * 0.013, U_br, V_br, T_br, 0.039, 0.034, dark_wood)
	}
}

// Upgraded Mid-Qing Single-Wheel Wooden Pushcart (Dulongche) with 12-spoke iron-rimmed wheel,
// slatted timber wheel-guard box (clear of wheel!), 12-sided curved shafts, iron-strapped tea chest & roped tea bales!
@(private)
add_qing_pushcart :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	s, yaw: f32,
	wood_col, dark_wood, iron_col, bamboo_col, cinnabar: Vec4,
) {
	P :: proc(b, q: Vec3, yaw, s: f32) -> Vec3 { return b + rot_y(q * s, yaw) }

	// Central upright 24-seg 12-spoke wooden wheel with iron rim & hub (rotated by yaw)
	v0 := len(m.verts)
	add_arch_spoked_wheel(m, {0, 0.36 * s, 0.08 * s}, 0.36 * s, 0.075 * s, wood_col, dark_wood, iron_col)
	for i in v0 ..< len(m.verts) {
		m.verts[i].pos = base + rot_y(m.verts[i].pos, yaw)
		m.verts[i].normal = vec3_norm(rot_y(m.verts[i].normal, yaw))
	}

	// Twin smooth 12-sided chassis shafts sweeping back into twin curved push handles + resting legs
	for sx in ([2]f32{-1.0, 1.0}) {
		sh_pts := [4]Vec3{
			P(base, {sx * 0.25, 0.36,  0.54}, yaw, s),
			P(base, {sx * 0.27, 0.40,  0.04}, yaw, s),
			P(base, {sx * 0.30, 0.52, -0.44}, yaw, s),
			P(base, {sx * 0.34, 0.68, -0.78}, yaw, s),
		}
		sh_r := [4]f32{0.032 * s, 0.036 * s, 0.032 * s, 0.026 * s}
		add_tube_path(m, sh_pts[:], sh_r[:], 12, dark_wood, true)

		leg_foot := P(base, {sx * 0.27, 0.0, -0.42}, yaw, s)
		leg_foot.y = terrain_height(leg_foot.x, leg_foot.z) - 0.04
		add_cylinder_between(m, leg_foot, P(base, {sx * 0.29, 0.48, -0.36}, yaw, s), 0.026 * s, 0.030 * s, 12, dark_wood)

		// Slatted flanking wooden cargo decks (3 individual beveled planks per side)
		for pl in 0 ..< 3 {
			px_o := sx * (0.165 + f32(pl) * 0.090)
			add_beveled_box(m, P(base, {px_o, 0.42, 0.06}, yaw, s), {0.078 * s, 0.038 * s, 0.78 * s}, yaw, 0.006 * s, wood_col)
		}
		// Slatted side wheel-guard rails strictly outside the wheel rim width (x = +/-0.115 > 0.065!)
		for gy in ([2]f32{0.55, 0.68}) {
			add_beveled_box(m, P(base, {sx * 0.112, gy, 0.08}, yaw, s), {0.024 * s, 0.042 * s, 0.66 * s}, yaw, 0.004 * s, dark_wood)
		}
		for gz in ([4]f32{-0.20, -0.02, 0.18, 0.36}) {
			add_beveled_box(m, P(base, {sx * 0.112, 0.58, gz}, yaw, s), {0.022 * s, 0.34 * s, 0.036 * s}, yaw, 0.004 * s, wood_col)
		}
	}
	// Slatted arched top wheel-guard box cap (y = 0.76, strictly above wheel crown y = 0.72!)
	for tx in ([3]f32{-0.075, 0.0, 0.075}) {
		add_beveled_box(m, P(base, {tx, 0.765, 0.08}, yaw, s), {0.062 * s, 0.032 * s, 0.68 * s}, yaw, 0.005 * s, wood_col)
	}
	for sz in ([2]f32{-0.24, 0.40}) {
		add_beveled_box(m, P(base, {0, 0.59, sz}, yaw, s), {0.25 * s, 0.36 * s, 0.038 * s}, yaw, 0.006 * s, dark_wood)
	}
	add_beveled_box(m, P(base, {0, 0.38,  0.48}, yaw, s), {0.54 * s, 0.05 * s, 0.06 * s}, yaw, 0.006 * s, dark_wood)
	add_beveled_box(m, P(base, {0, 0.44, -0.34}, yaw, s), {0.60 * s, 0.05 * s, 0.06 * s}, yaw, 0.006 * s, dark_wood)

	// Loaded iron-strapped tea chest on left cargo deck (clear of guard box at x = -0.265)
	chest_c := P(base, {-0.265, 0.59, 0.08}, yaw, s)
	add_beveled_box(m, chest_c, {0.24 * s, 0.28 * s, 0.46 * s}, yaw, 0.012 * s, wood_col)
	for dz in ([2]f32{-0.15, 0.15}) {
		add_beveled_box(m, P(base, {-0.265, 0.59, 0.08 + dz}, yaw, s), {0.255 * s, 0.295 * s, 0.026 * s}, yaw, 0.003 * s, iron_col)
	}
	add_box(m, P(base, {-0.390, 0.59, 0.08}, yaw, s), {0.014 * s, 0.11 * s, 0.14 * s}, yaw, cinnabar)

	// Pass-4 Zenith Draped Weathered Canvas Rain Tarp over Left Tea Chest (24x40 top + 4 pleated skirts + corner fans + stitched hem!)
	{
		canvas_c := Vec4{0.84, 0.78, 0.64, MAT_MATTE}
		hem_c    := Vec4{0.56, 0.48, 0.33, MAT_MATTE}
		TU :: 24
		TV :: 40
		TK :: 10
		t_top_pt :: proc(u, v: f32) -> Vec3 {
			omu2 := 1.0 - u * u
			return {-0.265 + 0.132 * u, 0.746 + 0.009 * omu2 + 0.003 * math.sin(3.0 * math.PI * v) * omu2, 0.08 + 0.238 * v}
		}
		t_skirt_pt :: proc(B, E: Vec3, w, t: f32) -> Vec3 {
			aw := abs(w)
			aw2 := aw * aw
			aw6 := aw2 * aw2 * aw2
			F := 0.003 * math.sin(5.0 * math.PI * w) + 0.004 * math.sin(11.0 * math.PI * w) * aw6
			return B + E * (t * (0.003 + 0.004 * math.sin(math.PI * t) + F)) - Vec3{0, t * (0.074 + 0.018 * aw2 + 0.004 * math.sin(4.0 * math.PI * w)), 0}
		}

		// 1. 24x40 top canvas grid
		st_t := TU + 1
		tg_pos := make([]Vec3, (TU + 1) * (TV + 1), context.temp_allocator)
		for j in 0 ..= TV {
			v := 2.0 * f32(j) / f32(TV) - 1.0
			for i in 0 ..= TU {
				u := 2.0 * f32(i) / f32(TU) - 1.0
				tg_pos[j * st_t + i] = P(base, t_top_pt(u, v), yaw, s)
			}
		}
		t_off := u32(len(m.verts))
		for j in 0 ..= TV {
			j0, j1 := max(j - 1, 0), min(j + 1, TV)
			for i in 0 ..= TU {
				i0, i1 := max(i - 1, 0), min(i + 1, TU)
				du := tg_pos[j * st_t + i1] - tg_pos[j * st_t + i0]
				dv := tg_pos[j1 * st_t + i] - tg_pos[j0 * st_t + i]
				nr := vec3_cross(du, dv)
				if nr.y < 0 { nr = -nr }
				n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : Vec3{0, 1, 0}
				append(&m.verts, Vertex3D{tg_pos[j * st_t + i], n, canvas_c, {f32(i) / f32(TU), f32(j) / f32(TV)}})
			}
		}
		for j in 0 ..< TV {
			for i in 0 ..< TU {
				ia := t_off + u32(j * st_t + i)
				ib := ia + 1
				ic := ia + u32(st_t) + 1
				id := ia + u32(st_t)
				if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), {0, 1, 0}) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}

		// 2. Four pleated drop skirts + 4 quarter-turn corner fans + lower hem cord + diagonal crease cords
		// Side order CCW around top: 0=(-X, w=-1..1 along Z), 1=(+Z, w=-1..1 along X), 2=(+X, w=1..-1 along Z), 3=(-Z, w=1..-1 along X)
		emit_skirt :: proc(m: ^Mesh_Data, base: Vec3, yaw, s: f32, n_seg: int, is_x_edge: bool, side_sgn: f32, canvas_c: Vec4) -> (col0: [TK + 1]Vec3, col1: [TK + 1]Vec3, bot_row: []Vec3) {
			E := is_x_edge ? Vec3{side_sgn, 0, 0} : Vec3{0, 0, side_sgn}
			wE := rot_y(E, yaw)
			grid := make([]Vec3, (TK + 1) * (n_seg + 1), context.temp_allocator)
			st_s := n_seg + 1
			for j in 0 ..= TK {
				t := f32(j) / f32(TK)
				for i in 0 ..= n_seg {
					w := 2.0 * f32(i) / f32(n_seg) - 1.0
					u := is_x_edge ? side_sgn : w
					v := is_x_edge ? w : side_sgn
					B := t_top_pt(u, v)
					grid[j * st_s + i] = P(base, t_skirt_pt(B, E, w, t), yaw, s)
				}
				col0[j] = grid[j * st_s + 0]
				col1[j] = grid[j * st_s + n_seg]
			}
			s_off := u32(len(m.verts))
			for j in 0 ..= TK {
				j0, j1 := max(j - 1, 0), min(j + 1, TK)
				for i in 0 ..= n_seg {
					i0, i1 := max(i - 1, 0), min(i + 1, n_seg)
					du := grid[j * st_s + i1] - grid[j * st_s + i0]
					dv := grid[j1 * st_s + i] - grid[j0 * st_s + i]
					nr := vec3_cross(du, dv)
					if mesh_dot(nr, wE) < 0 { nr = -nr }
					n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : wE
					append(&m.verts, Vertex3D{grid[j * st_s + i], n, canvas_c, {0, 0}})
				}
			}
			for j in 0 ..< TK {
				for i in 0 ..< n_seg {
					ia := s_off + u32(j * st_s + i)
					ib := ia + 1
					ic := ia + u32(st_s) + 1
					id := ia + u32(st_s)
					if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), wE) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			bot_row = make([]Vec3, n_seg + 1, context.temp_allocator)
			for i in 0 ..= n_seg {
				bot_row[i] = grid[TK * st_s + i]
			}
			return
		}

		xm0, xm1, xm_bot := emit_skirt(m, base, yaw, s, TV, true, -1.0, canvas_c)
		xp0, xp1, xp_bot := emit_skirt(m, base, yaw, s, TV, true,  1.0, canvas_c)
		zm0, zm1, zm_bot := emit_skirt(m, base, yaw, s, TU, false, -1.0, canvas_c)
		zp0, zp1, zp_bot := emit_skirt(m, base, yaw, s, TU, false,  1.0, canvas_c)

		// Four 4-cell quarter-turn corner fans (single apex at j=0, triangles row 0->1, quads rows 1..9->10)
		Corner_Spec :: struct { a, b: [TK + 1]Vec3, out_d: Vec3 }
		corners := [4]Corner_Spec{
			{xm0, zm0, rot_y(vec3_norm({-1, 0, -1}), yaw)},
			{zm1, xp0, rot_y(vec3_norm({ 1, 0, -1}), yaw)},
			{xp1, zp1, rot_y(vec3_norm({ 1, 0,  1}), yaw)},
			{zp0, xm1, rot_y(vec3_norm({-1, 0,  1}), yaw)},
		}
		for crn in corners {
			apex := crn.a[0]
			c_rows: [TK + 1][5]Vec3
			for k in 0 ..= 4 { c_rows[0][k] = apex }
			for j in 1 ..= TK {
				for k in 0 ..= 4 {
					fk := f32(k) / 4.0
					p_lin := lerp_vec3(crn.a[j], crn.b[j], fk)
					bulge := 0.0025 * f32(j) / f32(TK) * math.sin(math.PI * fk) * s
					c_rows[j][k] = p_lin + crn.out_d * bulge
				}
			}
			for k in 0 ..< 4 {
				z2_emit_tri_flat(m, apex, c_rows[1][k], c_rows[1][k + 1], crn.out_d, canvas_c)
			}
			for j in 1 ..< TK {
				for k in 0 ..< 4 {
					z2_emit_quad_flat(m, c_rows[j][k], c_rows[j][k + 1], c_rows[j + 1][k + 1], c_rows[j + 1][k], crn.out_d, canvas_c)
				}
			}
			// Two diagonal corner crease cords per corner (t = 0.16..0.95, 10 spans)
			for side_c in ([2]f32{0.25, 0.75}) {
				cc_pts: [11]Vec3
				cc_rad: [11]f32
				for jj in 0 ..= 10 {
					ft := 0.16 + 0.79 * f32(jj) / 10.0
					row_f := ft * f32(TK)
					r0 := clamp(int(row_f), 0, TK - 1)
					rf := row_f - f32(r0)
					pa := lerp_vec3(crn.a[r0], crn.a[r0 + 1], rf)
					pb := lerp_vec3(crn.b[r0], crn.b[r0 + 1], rf)
					cc_pts[jj] = lerp_vec3(pa, pb, side_c) + crn.out_d * (0.0020 * s)
					cc_rad[jj] = 0.0016 * s
				}
				add_tube_path(m, cc_pts[:], cc_rad[:], 5, hem_c, true)
			}
		}
		// Assemble closed hem cord loop in CCW order: xm_bot -> zp_bot -> xp_bot -> zm_bot -> xm_bot[0]
		hem_r := make([dynamic]Vec3, 0, 140, context.temp_allocator)
		for i in 0 ..= TV { append(&hem_r, xm_bot[i]) }
		for i in 1 ..= TU { append(&hem_r, zp_bot[i]) }
		for i := TV - 1; i >= 0; i -= 1 { append(&hem_r, xp_bot[i]) }
		for i := TU - 1; i >= 0; i -= 1 { append(&hem_r, zm_bot[i]) }
		append(&hem_r, xm_bot[0])
		hem_rad := make([]f32, len(hem_r), context.temp_allocator)
		for i in 0 ..< len(hem_rad) { hem_rad[i] = 0.0028 * s }
		add_tube_path(m, hem_r[:], hem_rad, 6, hem_c, false)
	}

	// Roped woven-bamboo tea bales lashed tightly onto right cargo deck (2 stacked bales + 3D hemp ropes + red wax seals!)
	for bi in 0 ..< 2 {
		by := 0.545 + f32(bi) * 0.215
		bz := 0.06 + f32(bi) * 0.02
		bale_c := P(base, {0.265, by, bz}, yaw, s)
		add_beveled_box(m, bale_c, {0.22 * s, 0.20 * s, 0.44 * s}, yaw, 0.018 * s, bamboo_col)
		for dz in ([2]f32{-0.12, 0.12}) {
			add_beveled_box(m, P(base, {0.265, by, bz + dz}, yaw, s), {0.236 * s, 0.214 * s, 0.024 * s}, yaw, 0.005 * s, dark_wood)
		}
		add_beveled_box(m, bale_c, {0.024 * s, 0.216 * s, 0.456 * s}, yaw, 0.005 * s, dark_wood)
		add_cylinder_between(m, P(base, {0.376, by, bz}, yaw, s), P(base, {0.386, by, bz}, yaw, s), 0.030 * s, 0.030 * s, 10, cinnabar)
	}

	// Pass-3 Pushcart Craft: 3-Strand Braided Hemp Bale Cross-Lashing, Top Returns, Tuck Knots & Iron Hub Linchpins!
	hemp    := Vec4{0.62, 0.46, 0.26, MAT_BAMBOO}
	hemp_hi := Vec4{0.78, 0.63, 0.39, MAT_BAMBOO}
	for d in ([2]f32{-1.0, 1.0}) {
		q_diag: [41]Vec3
		for i in 0 ..= 40 {
			t := f32(i) / 40.0
			a := math.TAU * t
			q_diag[i] = {0.389 + 0.008 * d * math.sin(a * 0.5), 0.466 + 0.374 * t, 0.060 + 0.020 * t + d * 0.165 * (2.0 * t - 1.0)}
		}
		for k in 0 ..< 3 {
			br_pts: [41]Vec3
			br_rad: [41]f32
			for i in 0 ..= 40 {
				t := f32(i) / 40.0
				T := vec3_norm(q_diag[min(i + 1, 40)] - q_diag[max(i - 1, 0)])
				U := vec3_norm(vec3_cross(T, {1, 0, 0}))
				W := vec3_cross(T, U)
				th := math.TAU * (5.0 * t + f32(k) / 3.0)
				br_pts[i] = P(base, q_diag[i] + (U * math.cos(th) + W * math.sin(th)) * 0.0034, yaw, s)
				br_rad[i] = 0.0031 * s
			}
			add_tube_path(m, br_pts[:], br_rad[:], 6, (k == 1) ? hemp_hi : hemp, true)
		}
		// Top bale return cord + smooth rounded elbows + inner vertical drop (zero hairpin folds!)
		ret_pts: [21]Vec3
		ret_rad: [21]f32
		e0 := Vec3{0.389, 0.840, 0.080 + d * 0.165}
		e1 := Vec3{0.389, 0.872, 0.080 + d * 0.165}
		e2 := Vec3{0.365, 0.872, 0.080 + d * 0.165}
		for i in 0 ..< 4 {
			t := f32(i) / 4.0
			ret_pts[i] = P(base, quad_bezier(e0, e1, e2, t), yaw, s)
			ret_rad[i] = 0.0065 * s
		}
		for i in 0 ..= 12 {
			t := 0.10 + 0.82 * f32(i) / 12.0
			ret_pts[4 + i] = P(base, {0.389 - 0.242 * t, 0.872 + 0.004 * math.sin(math.PI * t), 0.080 + d * 0.165}, yaw, s)
			ret_rad[4 + i] = 0.0065 * s
		}
		f0 := Vec3{0.166, 0.872, 0.080 + d * 0.165}
		f1 := Vec3{0.147, 0.872, 0.080 + d * 0.165}
		f2 := Vec3{0.147, 0.845, 0.080 + d * 0.165}
		for i in 1 ..= 3 {
			t := f32(i) / 3.0
			ret_pts[16 + i] = P(base, quad_bezier(f0, f1, f2, t), yaw, s)
			ret_rad[16 + i] = 0.0065 * s
		}
		ret_pts[20] = P(base, {0.147, 0.671, 0.080 + d * 0.165}, yaw, s)
		ret_rad[20] = 0.0065 * s
		add_tube_path(m, ret_pts[:], ret_rad[:], 8, hemp, true)

		// Terminal tuck hitch knot along lower rail (smooth helix + separate tucked tail -> zero sharp bend!)
		K := Vec3{0.389, 0.466, 0.060 - d * 0.165}
		kn_pts: [25]Vec3
		kn_rad: [25]f32
		for j in 0 ..= 24 {
			u := f32(j) / 24.0
			b := 3.5 * math.PI * u
			kn_pts[j] = P(base, K + {0.011 * math.cos(b), 0.014 * math.sin(b), 0.032 * (u - 0.5)}, yaw, s)
			kn_rad[j] = 0.0038 * s
		}
		add_tube_path(m, kn_pts[:], kn_rad[:], 7, hemp_hi, true)
		add_cylinder_between(m, kn_pts[24], P(base, K + {-0.015, 0.004, 0.018}, yaw, s), 0.0038 * s, 0.0034 * s, 7, hemp_hi, true)
	}
	// Forged iron axle hub caps, vertical linchpins & beveled dark-wood axle wedges!
	for sx in ([2]f32{-1.0, 1.0}) {
		add_cylinder_between(m, P(base, {sx * 0.052, 0.36, 0.08}, yaw, s), P(base, {sx * 0.087, 0.36, 0.08}, yaw, s), 0.026 * s, 0.022 * s, 12, iron_col, true)
		add_cylinder_between(m, P(base, {sx * 0.074, 0.325, 0.080}, yaw, s), P(base, {sx * 0.074, 0.395, 0.080}, yaw, s), 0.0045 * s, 0.006 * s, 8, iron_col, true)
		add_cylinder_between(m, P(base, {sx * 0.074, 0.393, 0.080}, yaw, s), P(base, {sx * 0.074, 0.401, 0.080}, yaw, s), 0.010 * s, 0.008 * s, 10, iron_col, true)
		add_beveled_box(m, P(base, {sx * 0.083, 0.356, 0.080}, yaw, s), {0.012 * s, 0.018 * s, 0.056 * s}, yaw, 0.002 * s, dark_wood)
	}
}

build_dressed_static_mesh :: proc(props: []World_Prop) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 1350000)
	reserve(&m.indices, 6500000)

	bark       := Vec4{0.26, 0.17, 0.12, MAT_WOOD}
	dark_wood  := Vec4{0.23, 0.14, 0.09, MAT_WOOD}
	wood_col   := Vec4{0.42, 0.27, 0.16, MAT_WOOD}
	wood_hi    := Vec4{0.52, 0.34, 0.19, MAT_WOOD}
	firewood   := Vec4{0.50, 0.34, 0.20, MAT_WOOD}
	stone_col  := Vec4{0.54, 0.52, 0.46, MAT_COBBLE}
	stone_dark := Vec4{0.36, 0.38, 0.35, MAT_COBBLE}
	stone_trim := Vec4{0.62, 0.60, 0.52, MAT_COBBLE}
	stone_hi   := Vec4{0.68, 0.65, 0.56, MAT_COBBLE}
	stone_moss := Vec4{0.38, 0.44, 0.36, MAT_COBBLE}
	bamboo_col := Vec4{0.74, 0.59, 0.33, MAT_BAMBOO}
	iron_col   := Vec4{0.16, 0.18, 0.19, MAT_GLAZED}
	lantern_em := Vec4{1.00, 0.60, 0.19, MAT_EMISSIVE}
	flame_hi   := Vec4{1.00, 0.86, 0.44, MAT_EMISSIVE}
	cinnabar   := Vec4{0.72, 0.18, 0.12, MAT_MATTE}
	cinn_glz   := Vec4{0.64, 0.15, 0.10, MAT_GLAZED}
	brass      := Vec4{0.82, 0.64, 0.26, MAT_GLAZED}
	vat_lip    := Vec4{0.46, 0.29, 0.16, MAT_GLAZED}
	linen_col  := Vec4{0.84, 0.78, 0.64, MAT_MATTE}

	for p, idx in props {
		s := (p.scale > 0.05) ? p.scale : 1.0
		ty := terrain_height(p.x, p.z)
		base := Vec3{p.x, ty, p.z}
		seed := u32(idx * 37 + 19)

		switch p.kind {
		case "pine":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			add_pine_trunk(&m, base, s, p.yaw, seed)

		case "boulder":
			add_karst_shelf(&m, base + Vec3{0, 0.22 * s, 0}, {0.95 * s, 0.58 * s, 0.80 * s}, p.yaw, seed, true)
			off1 := rot_y({0.78 * s, 0.10 * s, 0.35 * s}, p.yaw)
			add_karst_shelf(&m, base + off1, {0.48 * s, 0.34 * s, 0.44 * s}, p.yaw + 1.1, seed + 29, false)
			if hash_u32(seed) > 0.38 {
				off2 := rot_y({-0.66 * s, 0.08 * s, -0.40 * s}, p.yaw)
				add_karst_shelf(&m, base + off2, {0.38 * s, 0.26 * s, 0.34 * s}, p.yaw - 0.8, seed + 61, true)
			}

		// Ultra-Detail Standing Stone Garden Lantern:
		// Stepped hexagonal mossy base (-0.58m), fluted shaft, carved 6-petal lotus pedestal tray,
		// 6 PIERCED CARVED LATTICE FIREBOX WINDOWS framing glowing candle & sculpted teardrop flame,
		// SWEPT CURVED UPTURNED HEXAGONAL STONE PAGODA CAP with 6 raised hip ribs & 24-seg lotus finial!
		case "stone_lantern":
			// 1. Grounded stepped hexagonal mossy stone plinth (-0.58m deep!) + 18 Pass-4 carved plinth lotus petals!
			add_cylinder(&m, base + Vec3{0, -0.58, 0}, 0.45 * s, 0.43 * s, 0.58 + 0.07 * s, 6, stone_moss)
			add_cylinder(&m, base + Vec3{0, 0.07 * s, 0}, 0.38 * s, 0.34 * s, 0.09 * s, 6, stone_col)
			add_cylinder(&m, base + Vec3{0, 0.16 * s, 0}, 0.26 * s, 0.22 * s, 0.06 * s, 6, stone_hi)
			for fk in 0 ..< 6 {
				fa := (f32(fk) + 0.5) * (math.TAU / 6.0)
				Uf := Vec3{math.cos(fa), 0, math.sin(fa)}
				Vf := Vec3{-math.sin(fa), 0, math.cos(fa)}
				for x0 in ([3]f32{-0.108, 0.0, 0.108}) {
					PP_I :: 12
					PP_J :: 8
					st_pj := PP_J + 1
					pp_pos: [(PP_I + 1) * (PP_J + 1)]Vec3
					for ii in 0 ..= PP_I {
						t := f32(ii) / f32(PP_I)
						b := math.sin(math.PI * t)
						yy := 0.074 + 0.082 * t
						for jj in 0 ..= PP_J {
							q := f32(jj) / 4.0 - 1.0
							xx := x0 + q * (0.006 + 0.044 * b)
							rr := 0.8660254 * (0.38 - 0.04 * (yy - 0.07) / 0.09) - 0.002 + b * (1.0 - q * q) * (0.023 + 0.006 * math.cos(math.TAU * q))
							pp_pos[ii * st_pj + jj] = base + (Uf * rr + Vf * xx + Vec3{0, yy, 0}) * s
						}
					}
					pp_off := u32(len(m.verts))
					for ii in 0 ..= PP_I {
						i0, i1 := max(ii - 1, 0), min(ii + 1, PP_I)
						for jj in 0 ..= PP_J {
							j0, j1 := max(jj - 1, 0), min(jj + 1, PP_J)
							q := f32(jj) / 4.0 - 1.0
							dt := pp_pos[i1 * st_pj + jj] - pp_pos[i0 * st_pj + jj]
							dq := pp_pos[ii * st_pj + j1] - pp_pos[ii * st_pj + j0]
							nr := vec3_cross(dt, dq)
							if mesh_dot(nr, Uf) < 0 { nr = -nr }
							n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : Uf
							pc := stone_trim
							if jj == 4 { pc = stone_hi } else if abs(q) >= 0.75 || ii <= 1 { pc = stone_moss }
							append(&m.verts, Vertex3D{pp_pos[ii * st_pj + jj], n, pc, {0, 0}})
						}
					}
					for ii in 0 ..< PP_I {
						for jj in 0 ..< PP_J {
							ia := pp_off + u32(ii * st_pj + jj)
							ib := ia + 1
							ic := ia + u32(st_pj) + 1
							id := ia + u32(st_pj)
							if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), Uf) >= 0 {
								append(&m.indices, ia, ib, ic, ia, ic, id)
							} else {
								append(&m.indices, ia, id, ic, ia, ic, ib)
							}
						}
					}
				}
			}

			// 2. Fluted carved stone column shaft + 32 Pass-4 counter-curling spiral shaft reliefs!
			sh_rings := [5][4]f32{
				{0, 0.20 * s, 0, 0.185 * s},
				{0, 0.34 * s, 0, 0.168 * s},
				{0, 0.52 * s, 0, 0.155 * s},
				{0, 0.68 * s, 0, 0.162 * s},
				{0, 0.77 * s, 0, 0.205 * s},
			}
			add_fluted_loft(&m, base, sh_rings[:], 16, 8, 0.065, 0.0, stone_dark, stone_col, false, true)
			for fk in 0 ..< 16 {
				th0 := f32(fk) * math.TAU / 16.0
				th1 := th0 + math.TAU / 16.0
				A_f := Vec3{math.cos(th0), 0, math.sin(th0)} * (1.0 + 0.065 * math.cos(8.0 * th0))
				B_f := Vec3{math.cos(th1), 0, math.sin(th1)} * (1.0 + 0.065 * math.cos(8.0 * th1))
				ab_f := B_f - A_f
				ab_len := max(math.sqrt(mesh_dot(ab_f, ab_f)), f32(1e-4))
				F_f := vec3_norm(vec3_cross({0, 1, 0}, ab_f))
				if mesh_dot(F_f, A_f + B_f) < 0 { F_f = -F_f }
				for ci in 0 ..< 2 {
					hh := (ci == 0) ? f32(0.421) : f32(0.598)
					sgn := (ci == 0) ? f32(1.0) : f32(-1.0)
					sp_pts: [17]Vec3
					sp_rad: [17]f32
					for si in 0 ..= 16 {
						t := f32(si) / 16.0
						zz := 1.18 * math.TAU * t
						dd := 0.023 - 0.016 * t
						yy := hh + sgn * 1.42 * dd * math.sin(zz)
						RR := (yy < 0.52) ? (0.168 - 0.013 * (yy - 0.34) / 0.18) : (0.155 + 0.007 * (yy - 0.52) / 0.16)
						uu := 0.5 + dd * math.cos(zz) / max(RR * ab_len, f32(1e-4))
						sp_pts[si] = base + (Vec3{0, yy, 0} + lerp_vec3(A_f, B_f, uu) * RR + F_f * 0.002) * s
						sp_rad[si] = (0.0052 - 0.0022 * t) * s
					}
					add_tube_path(&m, sp_pts[:], sp_rad[:], 6, (ci == 0) ? stone_trim : stone_hi, true)
				}
			}

			// 3. Carved 6-petal lotus pedestal firebox tray
			tray_prof := [7][2]f32{
				{0.190 * s, 0.770 * s}, {0.235 * s, 0.800 * s}, {0.305 * s, 0.848 * s},
				{0.326 * s, 0.880 * s}, {0.324 * s, 0.902 * s}, {0.300 * s, 0.920 * s}, {0.260 * s, 0.920 * s},
			}
			add_lathe(&m, base, tray_prof[:], 16, stone_hi, true, true)
			// 6 sculpted 10x8 cupped lotus relief petals with central veins & mossy rims encircling the pedestal tray!
			for pi in 0 ..< 6 {
				pa := p.yaw + (f32(pi) + 0.5) * (math.TAU / 6.0)
				U_p := Vec3{math.cos(pa), 0, math.sin(pa)}
				V_p := Vec3{-math.sin(pa), 0, math.cos(pa)}
				LP_I :: 10
				LP_J :: 8
				st_j := LP_J + 1
				lp_pos: [(LP_I + 1) * (LP_J + 1)]Vec3
				for ii in 0 ..= LP_I {
					t := f32(ii) / f32(LP_I)
					b := math.sin(math.PI * t)
					w_p := 0.013 + 0.082 * b
					for jj in 0 ..= LP_J {
						q := f32(jj) / 4.0 - 1.0
						vein := math.exp(-32.0 * q * q)
						yy := 0.799 + 0.115 * t + 0.005 * b * q * q
						rr := 0.224 + 0.071 * t + 0.090 * b + 0.009 * b * vein - 0.047 * b * q * q
						lp_pos[ii * st_j + jj] = base + (U_p * rr + V_p * (w_p * q) + Vec3{0, yy, 0}) * s
					}
				}
				lp_off := u32(len(m.verts))
				for ii in 0 ..= LP_I {
					i0, i1 := max(ii - 1, 0), min(ii + 1, LP_I)
					for jj in 0 ..= LP_J {
						j0, j1 := max(jj - 1, 0), min(jj + 1, LP_J)
						q := f32(jj) / 4.0 - 1.0
						dt := lp_pos[i1 * st_j + jj] - lp_pos[i0 * st_j + jj]
						dq := lp_pos[ii * st_j + j1] - lp_pos[ii * st_j + j0]
						nr := vec3_cross(dt, dq)
						if mesh_dot(nr, U_p) < 0 { nr = -nr }
						n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : U_p
						pc := stone_col
						if jj == 4 {
							pc = stone_hi
						} else if abs(q) >= 0.75 || ii <= 2 {
							pc = stone_moss
						}
						append(&m.verts, Vertex3D{lp_pos[ii * st_j + jj], n, pc, {f32(jj) / f32(LP_J), f32(ii) / f32(LP_I)}})
					}
				}
				for ii in 0 ..< LP_I {
					for jj in 0 ..< LP_J {
						a := lp_off + u32(ii * st_j + jj)
						b := a + 1
						c := a + u32(st_j) + 1
						d := a + u32(st_j)
						if mesh_dot(vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos), U_p) >= 0 {
							append(&m.indices, a, b, c, a, c, d)
						} else {
							append(&m.indices, a, d, c, a, c, b)
						}
					}
				}
			}

			// 4. 6 PIERCED CARVED LATTICE FIREBOX WINDOWS (6 corner pillars + 6 pierced carved stone window grids!)
			for ci in 0 ..< 6 {
				a0 := p.yaw + f32(ci) * (math.TAU / 6.0)
				a1 := p.yaw + f32(ci + 1) * (math.TAU / 6.0)
				c0 := base + Vec3{math.cos(a0) * 0.26 * s, 0, math.sin(a0) * 0.26 * s}
				c1 := base + Vec3{math.cos(a1) * 0.26 * s, 0, math.sin(a1) * 0.26 * s}
				// Corner hexagonal firebox pillar
				add_cylinder(&m, c0 + Vec3{0, 0.91 * s, 0}, 0.042 * s, 0.036 * s, 0.37 * s, 6, stone_col)
				// Pierced carved stone lattice window mullions spanning between pillars c0 and c1!
				mid_w := (c0 + c1) * 0.5
				p_bot0 := c0 + Vec3{0, 0.96 * s, 0}
				p_bot1 := c1 + Vec3{0, 0.96 * s, 0}
				p_top0 := c0 + Vec3{0, 1.23 * s, 0}
				p_top1 := c1 + Vec3{0, 1.23 * s, 0}
				p_mb   := mid_w + Vec3{0, 0.96 * s, 0}
				p_mt   := mid_w + Vec3{0, 1.23 * s, 0}
				p_ml   := lerp_vec3(p_bot0, p_top0, 0.5)
				p_mr   := lerp_vec3(p_bot1, p_top1, 0.5)
				// Sill rail, lintel rail, central diamond fretwork & twin corner bars (genuinely pierced!)
				add_cylinder_between(&m, p_bot0, p_bot1, 0.015 * s, 0.015 * s, 4, stone_trim, false)
				add_cylinder_between(&m, p_top0, p_top1, 0.015 * s, 0.015 * s, 4, stone_trim, false)
				add_cylinder_between(&m, p_mt, p_mr, 0.011 * s, 0.011 * s, 4, stone_hi, false)
				add_cylinder_between(&m, p_mr, p_mb, 0.011 * s, 0.011 * s, 4, stone_hi, false)
				add_cylinder_between(&m, p_mb, p_ml, 0.011 * s, 0.011 * s, 4, stone_hi, false)
				add_cylinder_between(&m, p_ml, p_mt, 0.011 * s, 0.011 * s, 4, stone_hi, false)
				// Pass-4 Firebox: twin vertical mullions, inner pierced diamond, tie pins & backlit oiled-paper corner strips!
				fa_w := p.yaw + (f32(ci) + 0.5) * (math.TAU / 6.0)
				Uw := Vec3{math.cos(fa_w), 0, math.sin(fa_w)}
				Vw := Vec3{-math.sin(fa_w), 0, math.cos(fa_w)}
				W_fb :: proc(b, U, V: Vec3, s, r, x, y: f32) -> Vec3 { return b + (U * r + V * x + Vec3{0, y, 0}) * s }
				r_fb: f32 = 0.2251666
				for mx in ([2]f32{-0.073, 0.073}) {
					add_cylinder_between(&m, W_fb(base, Uw, Vw, s, r_fb, mx, 0.960), W_fb(base, Uw, Vw, s, r_fb, mx, 1.230), 0.0055 * s, 0.0055 * s, 8, stone_trim, false)
				}
				d_t := W_fb(base, Uw, Vw, s, r_fb,  0.000, 1.186)
				d_r := W_fb(base, Uw, Vw, s, r_fb,  0.070, 1.095)
				d_b := W_fb(base, Uw, Vw, s, r_fb,  0.000, 1.004)
				d_l := W_fb(base, Uw, Vw, s, r_fb, -0.070, 1.095)
				add_cylinder_between(&m, d_t, d_r, 0.005 * s, 0.005 * s, 8, stone_hi, false)
				add_cylinder_between(&m, d_r, d_b, 0.005 * s, 0.005 * s, 8, stone_hi, false)
				add_cylinder_between(&m, d_b, d_l, 0.005 * s, 0.005 * s, 8, stone_hi, false)
				add_cylinder_between(&m, d_l, d_t, 0.005 * s, 0.005 * s, 8, stone_hi, false)
				add_cylinder_between(&m, W_fb(base, Uw, Vw, s, r_fb, 0, 0.960), d_b, 0.0045 * s, 0.0045 * s, 8, stone_trim, false)
				add_cylinder_between(&m, d_t, W_fb(base, Uw, Vw, s, r_fb, 0, 1.230), 0.0045 * s, 0.0045 * s, 8, stone_trim, false)
				oil_p := Vec4{0.92, 0.49, 0.15, MAT_EMISSIVE}
				for px_rng in ([2][2]f32{{-0.092, -0.076}, {0.076, 0.092}}) {
					q0 := W_fb(base, Uw, Vw, s, 0.211, px_rng[0], 0.972)
					q1 := W_fb(base, Uw, Vw, s, 0.211, px_rng[1], 0.972)
					q2 := W_fb(base, Uw, Vw, s, 0.211, px_rng[1], 1.218)
					q3 := W_fb(base, Uw, Vw, s, 0.211, px_rng[0], 1.218)
					z2_emit_quad_flat(&m, q0, q1, q2, q3, Uw, oil_p)
				}
			}
			// Glowing pillar candle, dark sculpted wick, warm flame collar & smooth lathed teardrop flame!
			add_cylinder(&m, base + Vec3{0, 0.92 * s, 0}, 0.088 * s, 0.072 * s, 0.17 * s, 10, lantern_em)
			add_cylinder(&m, base + Vec3{0, 1.086 * s, 0}, 0.0045 * s, 0.0035 * s, 0.025 * s, 8, Vec4{0.19, 0.105, 0.055, MAT_MATTE})
			{
				fc_prof := [4][2]f32{{0.006, 1.089}, {0.013, 1.095}, {0.010, 1.102}, {0.006, 1.108}}
				fc_cols := [4]Vec4{
					{1.00, 0.38, 0.08, MAT_EMISSIVE}, {1.00, 0.63, 0.16, MAT_EMISSIVE},
					{1.00, 0.78, 0.30, MAT_EMISSIVE}, {1.00, 0.86, 0.44, MAT_EMISSIVE},
				}
				fc_off := u32(len(m.verts))
				for ri in 0 ..< 4 {
					r0 := fc_prof[max(ri - 1, 0)]
					r1 := fc_prof[min(ri + 1, 3)]
					dr, dy := r1[0] - r0[0], r1[1] - r0[1]
					for ci in 0 ..< 12 {
						a := math.TAU * f32(ci) / 12.0
						ca, sa := math.cos(a), math.sin(a)
						n := vec3_norm({dy * ca, -dr, dy * sa})
						append(&m.verts, Vertex3D{base + Vec3{fc_prof[ri][0] * ca, fc_prof[ri][1], fc_prof[ri][0] * sa} * s, n, fc_cols[ri], {0, 0}})
					}
				}
				for ri in 0 ..< 3 {
					row0 := fc_off + u32(ri * 12)
					row1 := fc_off + u32((ri + 1) * 12)
					for ci in 0 ..< 12 {
						cn := (ci + 1) % 12
						append(&m.indices, row0 + u32(ci), row1 + u32(ci), row1 + u32(cn), row0 + u32(ci), row1 + u32(cn), row0 + u32(cn))
					}
				}
			}
			flame_prof := [5][2]f32{
				{0.009 * s, 1.105 * s}, {0.054 * s, 1.135 * s},
				{0.044 * s, 1.17 * s}, {0.024 * s, 1.195 * s}, {0.003 * s, 1.225 * s},
			}
			add_lathe(&m, base, flame_prof[:], 10, flame_hi, false, true)

			// 5. SWEPT CURVED UPTURNED HEXAGONAL STONE PAGODA CAP (shared indexed smooth faces + 6 upturned hip ribs!)
			add_cylinder(&m, base + Vec3{0, 1.27 * s, 0}, 0.32 * s, 0.36 * s, 0.045 * s, 6, stone_dark)
			{
				cap_pt :: proc(b: Vec3, sc, yaw, u, v: f32, face: int) -> Vec3 {
					a0 := yaw + f32(face) * (math.TAU / 6.0)
					a1 := yaw + f32(face + 1) * (math.TAU / 6.0)
					r := lerp_f32(0.088, 0.59, v)
					q := 2.0 * u - 1.0
					lift := 0.058 * q * q * q * q * v * v
					y := 1.585 - 0.275 * (1.38 * v - 0.38 * v * v) + lift
					cx := r * ((1.0 - u) * math.cos(a0) + u * math.cos(a1))
					cz := r * ((1.0 - u) * math.sin(a0) + u * math.sin(a1))
					return b + Vec3{cx, y, cz} * sc
				}
				soff_d := Vec3{0, -0.042 * s, 0}
				SU :: 10
				SV :: 12
				for face in 0 ..< 6 {
					g: [SV + 1][SU + 1]Vec3
					gn: [SV + 1][SU + 1]Vec3
					for j in 0 ..= SV {
						for i in 0 ..= SU {
							g[j][i] = cap_pt(base, s, p.yaw, f32(i) / f32(SU), f32(j) / f32(SV), face)
						}
					}
					top_v := u32(len(m.verts))
					for j in 0 ..= SV {
						j0, j1 := max(j - 1, 0), min(j + 1, SV)
						for i in 0 ..= SU {
							i0, i1 := max(i - 1, 0), min(i + 1, SU)
							du := g[j][i1] - g[j][i0]
							dv := g[j1][i] - g[j0][i]
							n := vec3_norm(vec3_cross(du, dv))
							if n.y < 0 { n = -n }
							gn[j][i] = n
							append(&m.verts, Vertex3D{g[j][i], n, stone_moss, {f32(i) / f32(SU), f32(j) / f32(SV)}})
						}
					}
					bot_v := u32(len(m.verts))
					for j in 0 ..= SV {
						for i in 0 ..= SU {
							append(&m.verts, Vertex3D{g[j][i] + soff_d, -gn[j][i], stone_dark, {0, 0}})
						}
					}
					st := u32(SU + 1)
					for j in 0 ..< SV {
						for i in 0 ..< SU {
							a := u32(j) * st + u32(i)
							b := a + 1
							c := a + st + 1
							d := a + st
							append(&m.indices, top_v + a, top_v + b, top_v + c, top_v + a, top_v + c, top_v + d)
							append(&m.indices, bot_v + a, bot_v + d, bot_v + c, bot_v + a, bot_v + c, bot_v + b)
						}
					}
					// Eave fascia rim & curved raised hexagonal hip rib sweeping out to upturned corner tip!
					for i in 0 ..< SU {
						ea, eb := g[SV][i], g[SV][i + 1]
						add_arch_quad(&m, ea, eb, eb + soff_d, ea + soff_d, vec3_norm((ea + eb) * 0.5 - (base + Vec3{0, 1.32 * s, 0})), stone_col)
					}
					h_pts: [SV + 1]Vec3
					h_rad: [SV + 1]f32
					for j in 0 ..= SV {
						h_pts[j] = g[j][0] + Vec3{0, 0.012 * s, 0}
						h_rad[j] = (0.017 + 0.011 * (f32(j) / f32(SV))) * s
					}
					add_tube_path(&m, h_pts[:], h_rad[:], 10, stone_hi, true)

					// Pass-4 High-Resolution Carved Spiral Stone Cloud-Scroll Hip Finial (33 stations x 10 sides)!
					ha := p.yaw + f32(face) * (math.TAU / 6.0)
					Uh := Vec3{math.cos(ha), 0, math.sin(ha)}
					Bh := lerp_vec3(h_pts[10], h_pts[11], 0.16)
					cl_pts: [33]Vec3
					cl_rad: [33]f32
					for si in 0 ..= 32 {
						t := f32(si) / 32.0
						z := math.TAU * 1.15 * t
						dd := 0.039 - 0.029 * t
						cl_pts[si] = Bh + (Uh * (dd * math.sin(z)) + Vec3{0, 0.047 - dd * math.cos(z), 0}) * s
						cl_rad[si] = (0.0075 - 0.0035 * t) * s
					}
					add_tube_path(&m, cl_pts[:], cl_rad[:], 10, stone_trim, true)
				}
			}
			// Pass-4 64-sector double-tier blooming lotus-bud baozhu finial crowning the upturned stone pagoda cap!
			{
				fs := max(0.56 * s, f32(0.05))
				fb := base + Vec3{0, 1.57 * s, 0}
				bq := [13][3]f32{
					{0.145, 0.000, 0.000}, {0.158, 0.018, 0.000}, {0.112, 0.056, 0.000},
					{0.138, 0.105, 0.011}, {0.151, 0.150, 0.019}, {0.141, 0.190, 0.021},
					{0.122, 0.220, 0.012}, {0.106, 0.246, 0.015}, {0.078, 0.274, 0.013},
					{0.044, 0.298, 0.006}, {0.018, 0.312, 0.000}, {0.024, 0.330, 0.000},
					{0.009, 0.352, 0.000},
				}
				BN_L :: 64
				bp_grid := make([]Vec3, 13 * BN_L, context.temp_allocator)
				bc_grid := make([]Vec4, 13 * BN_L, context.temp_allocator)
				for j in 0 ..< 13 {
					rc := (j == 1 || j == 5 || j == 8 || j >= 11) ? stone_hi : stone_col
					ph: f32 = (j >= 7) ? math.PI : 0.0
					for k in 0 ..< BN_L {
						a := math.TAU * f32(k) / f32(BN_L)
						ff := math.cos(8.0 * a + ph)
						rr := bq[j][0] + bq[j][2] * (0.88 * ff + 0.12 * math.cos(16.0 * a + 2.0 * ph))
						yy := bq[j][1] + 0.48 * bq[j][2] * ff
						bp_grid[j * BN_L + k] = fb + Vec3{rr * math.cos(a + p.yaw), yy, rr * math.sin(a + p.yaw)} * fs
						bc_grid[j * BN_L + k] = (bq[j][2] > 0.001 && ff > 0.94) ? stone_hi : rc
					}
				}
				b_off := u32(len(m.verts))
				for j in 0 ..< 13 {
					j0, j1 := max(j - 1, 0), min(j + 1, 12)
					for k in 0 ..< BN_L {
						kp, kn := (k + BN_L - 1) % BN_L, (k + 1) % BN_L
						dr := bp_grid[j1 * BN_L + k] - bp_grid[j0 * BN_L + k]
						da := bp_grid[j * BN_L + kn] - bp_grid[j * BN_L + kp]
						nr := vec3_cross(dr, da)
						out_ref := bp_grid[j * BN_L + k] - (fb + Vec3{0, bq[j][1] * fs, 0})
						if mesh_dot(nr, out_ref) < 0 { nr = -nr }
						n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_ref)
						append(&m.verts, Vertex3D{bp_grid[j * BN_L + k], n, bc_grid[j * BN_L + k], {0, 0}})
					}
				}
				for j in 0 ..< 12 {
					r0 := b_off + u32(j * BN_L)
					r1 := b_off + u32((j + 1) * BN_L)
					for k in 0 ..< BN_L {
						kn := (k + 1) % BN_L
						ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				apex_idx := u32(len(m.verts))
				apex_p := fb + Vec3{0, 0.356 * fs, 0}
				append(&m.verts, Vertex3D{apex_p, {0, 1, 0}, stone_hi, {0.5, 1.0}})
				top_r := b_off + u32(12 * BN_L)
				for k in 0 ..< BN_L {
					kn := (k + 1) % BN_L
					a0, a1 := top_r + u32(k), top_r + u32(kn)
					if mesh_dot(vec3_cross(m.verts[a1].pos - apex_p, m.verts[a0].pos - apex_p), {0, 1, 0}) >= 0 {
						append(&m.indices, apex_idx, a1, a0)
					} else {
						append(&m.indices, apex_idx, a0, a1)
					}
				}
			}

		// Pass-5 Singularity Hero Village Tea Drying Rack: mortised pegged chamfered timber frames,
		// 8 open-weave split-bamboo drying sieves (shai) w/ braided rims, brimming heaps of 4 tea species
		// (roasted amber oolong, emerald green, silver-needle white, golden chrysanthemum blossoms) & 2 hanging fans!
		case "tea_rack":
			s2_add_hero_tea_rack(&m, base, s, p.yaw)

		// Upgraded Courtyard Fence: grounded 12-sided posts, beveled rails, 10-sided split-bamboo pickets & rope lashings!
		case "fence":
			for px_i in -1 ..= 1 {
				ox := f32(px_i) * 1.15 * s
				pp := base + rot_y({ox, 0, 0}, p.yaw)
				py := terrain_height(pp.x, pp.z)
				add_cylinder(&m, {pp.x, py - 0.55, pp.z}, 0.072 * s, 0.062 * s, 0.55 + 0.98 * s, 12, dark_wood)
				add_beveled_box(&m, {pp.x, py + 0.99 * s, pp.z}, {0.14 * s, 0.045 * s, 0.14 * s}, p.yaw, 0.008 * s, wood_hi)
				add_rope_coil(&m, {pp.x, base.y + 0.78 * s, pp.z}, 0.074 * s, 0.009 * s, 1, 0.018 * s, bamboo_col)
			}
			for ry in ([2]f32{0.38, 0.78}) {
				add_beveled_box(&m, base + rot_y({0, ry * s, 0}, p.yaw), {2.58 * s, 0.08 * s, 0.06 * s}, p.yaw, 0.006 * s, wood_col)
			}
			for bi in 0 ..< 8 {
				bx := (-1.00 + f32(bi) * (2.00 / 7.0)) * s
				bp := base + rot_y({bx, 0, -0.036 * s}, p.yaw)
				add_cylinder(&m, {bp.x, base.y + 0.20 * s, bp.z}, 0.024 * s, 0.021 * s, 0.72 * s, 10, bamboo_col)
			}
			add_cylinder_between(
				&m,
				base + rot_y({-1.15 * s, 0.16 * s, 0.03 * s}, p.yaw),
				base + rot_y({0.0, 0.76 * s, 0.03 * s}, p.yaw),
				0.035 * s, 0.035 * s, 8, bark,
			)

		// Upgraded Merchant Cargo Depot ("barrel_stack"):
		// 24-sided Ribbed Glazed Ceramic Fermentation Vats + Rolled Lip + Wooden Lid + Rope Braid,
		// Upgraded Qing Single-Wheel Pushcarts on the 2 village square spots, or Iron-Strapped Tea Chests!
		case "barrel_stack":
			is_pushcart_spot := (abs(p.x - 10.6) < 0.6 && abs(p.z - 27.6) < 0.6) || (abs(p.x + 9.1) < 0.6 && abs(p.z - 36.0) < 0.6)

			v1 := base + rot_y({-0.34 * s, 0, -0.14 * s}, p.yaw)
			// Pass-4 Zenith 24-Stave Chamfered Oak Barrel + 4 Three-Strand Braided Bamboo Hoops!
			{
				barrel_r :: proc(t: f32) -> f32 {
					return 0.21 + 0.105 * math.sin(math.PI * t) + 0.022 * t + 0.005 * math.sin(10.0 * math.PI * t) * math.sin(math.PI * t)
				}
				oak_base := Vec4{0.49, 0.285, 0.145, MAT_WOOD}
				stave_u  := [7]f32{0.0, 0.055, 0.25, 0.50, 0.75, 0.945, 1.0}
				stave_dr := [7]f32{-0.004, 0, 0, 0, 0, 0, -0.004}
				bot_ctr := Vec3{v1.x, v1.y - 0.06, v1.z}
				for k in 0 ..< 24 {
					km := 0.92 + 0.04 * f32((7 * k) % 5)
					ok_c := Vec4{clamp(oak_base.x * km, 0, 1), clamp(oak_base.y * km, 0, 1), clamp(oak_base.z * km, 0, 1), MAT_WOOD}
					sm_c := Vec4{ok_c.x * 0.68, ok_c.y * 0.68, ok_c.z * 0.68, MAT_WOOD}
					sg: [21][7]Vec3
					for j in 0 ..= 20 {
						t := f32(j) / 20.0
						rr := barrel_r(t)
						yy := (j == 0) ? (v1.y - 0.06) : (v1.y + 0.76 * t * s)
						for ui in 0 ..< 7 {
							a := (f32(k) + stave_u[ui]) * (math.TAU / 24.0)
							d_r := rot_y({math.cos(a), 0, math.sin(a)}, p.yaw)
							pt := v1 + d_r * ((rr + stave_dr[ui]) * s)
							sg[j][ui] = {pt.x, yy, pt.z}
						}
					}
					for ui in 0 ..< 6 {
						is_seam := (ui == 0 || ui == 5)
						fc := is_seam ? sm_c : ok_c
						a_mid := (f32(k) + 0.5 * (stave_u[ui] + stave_u[ui + 1])) * (math.TAU / 24.0)
						out_r := rot_y({math.cos(a_mid), 0, math.sin(a_mid)}, p.yaw)
						if is_seam {
							for j in 0 ..< 20 {
								z2_emit_quad_flat(&m, sg[j][ui], sg[j + 1][ui], sg[j + 1][ui + 1], sg[j][ui + 1], out_r, fc)
							}
						} else {
							off_s := u32(len(m.verts))
							for j in 0 ..= 20 {
								j0, j1 := max(j - 1, 0), min(j + 1, 20)
								for s_ui in ([2]int{ui, ui + 1}) {
									dv := sg[j1][s_ui] - sg[j0][s_ui]
									du := sg[j][ui + 1] - sg[j][ui]
									nr := vec3_cross(dv, du)
									if mesh_dot(nr, out_r) < 0 { nr = -nr }
									n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : out_r
									append(&m.verts, Vertex3D{sg[j][s_ui], n, fc, {0, 0}})
								}
							}
							for j in 0 ..< 20 {
								a0 := off_s + u32(j * 2)
								b0 := a0 + 1
								a1 := off_s + u32((j + 1) * 2)
								b1 := a1 + 1
								if mesh_dot(vec3_cross(m.verts[a1].pos - m.verts[a0].pos, m.verts[b1].pos - m.verts[a0].pos), out_r) >= 0 {
									append(&m.indices, a0, a1, b1, a0, b1, b0)
								} else {
									append(&m.indices, a0, b0, b1, a0, b1, a1)
								}
							}
						}
						// Bottom 144-triangle cap fan (24 staves x 6 spans)
						z2_emit_tri_flat(&m, bot_ctr, sg[0][ui], sg[0][ui + 1], {0, -1, 0}, sm_c)
					}
				}
				// 4 x 3-strand braided bamboo barrel hoops (96x6 swept closed tubes)
				hb0 := Vec4{0.62, 0.46, 0.26, MAT_BAMBOO}
				hb1 := Vec4{0.78, 0.63, 0.39, MAT_BAMBOO}
				for t0 in ([4]f32{0.18, 0.46, 0.72, 0.90}) {
					r0 := barrel_r(t0)
					for st in 0 ..< 3 {
						HN :: 96
						h_pts: [HN + 1]Vec3
						h_rad: [HN + 1]f32
						for hi in 0 ..= HN {
							a := math.TAU * f32(hi % HN) / f32(HN)
							b := 12.0 * a + math.TAU * f32(st) / 3.0
							D_h := rot_y({math.cos(a), 0, math.sin(a)}, p.yaw)
							h_pts[hi] = v1 + D_h * ((r0 + 0.007 + 0.0035 * math.cos(b)) * s) + Vec3{0, (0.76 * t0 + 0.0035 * math.sin(b)) * s, 0}
							h_rad[hi] = 0.0032 * s
						}
						add_tube_path(&m, h_pts[:], h_rad[:], 6, (st == 1) ? hb1 : hb0, false)
					}
				}
			}
			lip_p := [4][2]f32{{0.232 * s, 0.76 * s}, {0.246 * s, 0.770 * s}, {0.242 * s, 0.780 * s}, {0.218 * s, 0.780 * s}}
			add_lathe(&m, v1, lip_p[:], 16, vat_lip, false, false)
			lid_p := [3][2]f32{{0.238 * s, 0.780 * s}, {0.244 * s, 0.796 * s}, {0.234 * s, 0.806 * s}}
			add_lathe(&m, v1, lid_p[:], 16, linen_col, true, true)
			add_rope_coil(&m, v1 + Vec3{0, 0.768 * s, 0}, 0.248 * s, 0.011 * s, 1, 0.018 * s, bamboo_col)

			// Pass-3/4 Vat Craft: Carved Wooden Tap Spigot (20-sided nozzle + 2 dark-wood collars), Cork Bung & Yoke!
			{
				hemp_v  := Vec4{0.62, 0.46, 0.26, MAT_BAMBOO}
				hemph_v := Vec4{0.78, 0.63, 0.39, MAT_BAMBOO}
				cork_v  := Vec4{0.61, 0.40, 0.22, MAT_WOOD}
				VP :: proc(v1: Vec3, yaw, s: f32, q: Vec3) -> Vec3 { return v1 + rot_y(q * s, yaw) }
				// Wooden tap spigot + iron ferrule + 20-sided nozzle + 2 carved collars + downspout + crossbar handle
				add_cylinder_between(&m, VP(v1, p.yaw, s, {0, 0.254, 0.283}), VP(v1, p.yaw, s, {0, 0.254, 0.340}), 0.039 * s, 0.032 * s, 14, dark_wood, true)
				add_cylinder_between(&m, VP(v1, p.yaw, s, {0, 0.254, 0.322}), VP(v1, p.yaw, s, {0, 0.254, 0.344}), 0.041 * s, 0.039 * s, 14, iron_col, true)
				noz_a := VP(v1, p.yaw, s, {0, 0.254, 0.337})
				noz_b := VP(v1, p.yaw, s, {0, 0.246, 0.408})
				add_cylinder_between(&m, noz_a, noz_b, 0.024 * s, 0.018 * s, 20, wood_hi, true)
				noz_dir := vec3_norm(noz_b - noz_a)
				for ft in ([2]f32{0.22, 0.70}) {
					nc := lerp_vec3(noz_a, noz_b, ft)
					cr := (0.024 - 0.006 * ft + 0.0025) * s
					add_cylinder_between(&m, nc - noz_dir * (0.003 * s), nc + noz_dir * (0.003 * s), cr, cr, 16, dark_wood, true)
				}
				add_cylinder_between(&m, VP(v1, p.yaw, s, {0, 0.249, 0.397}), VP(v1, p.yaw, s, {0, 0.202, 0.405}), 0.017 * s, 0.015 * s, 10, wood_col, true)
				add_cylinder_between(&m, VP(v1, p.yaw, s, {0, 0.203, 0.405}), VP(v1, p.yaw, s, {0, 0.200, 0.405}), 0.010 * s, 0.010 * s, 10, dark_wood, true)
				add_cylinder_between(&m, VP(v1, p.yaw, s, {0, 0.261, 0.365}), VP(v1, p.yaw, s, {0, 0.310, 0.365}), 0.010 * s, 0.008 * s, 8, dark_wood, true)
				add_cylinder_between(&m, VP(v1, p.yaw, s, {-0.042, 0.308, 0.365}), VP(v1, p.yaw, s, {0.042, 0.308, 0.365}), 0.009 * s, 0.009 * s, 10, wood_hi, true)
				// Top cork bung
				add_cylinder_between(&m, VP(v1, p.yaw, s, {-0.094, 0.801, 0.045}), VP(v1, p.yaw, s, {-0.094, 0.814, 0.045}), 0.037 * s, 0.034 * s, 14, dark_wood, true)
				add_cylinder_between(&m, VP(v1, p.yaw, s, {-0.094, 0.810, 0.045}), VP(v1, p.yaw, s, {-0.094, 0.838, 0.045}), 0.025 * s, 0.029 * s, 14, cork_v, true)
				// Leaning curved bamboo shoulder yoke grounded to terrain_height
				foot_y := VP(v1, p.yaw, s, {-0.105, 0.015, 0.395})
				dy_y := terrain_height(foot_y.x, foot_y.z) - 0.018 - foot_y.y
				y_pts: [25]Vec3
				y_rad: [25]f32
				for yi in 0 ..= 24 {
					t := f32(yi) / 24.0
					q := Vec3{-0.105 + 0.035 * t, 0.015 + 0.925 * t, 0.395 - 0.146 * t + 0.028 * math.sin(math.PI * t)}
					y_pts[yi] = VP(v1, p.yaw, s, q) + Vec3{0, dy_y * (1.0 - t), 0}
					y_rad[yi] = (0.016 + 0.006 * math.sin(math.PI * t)) * s
				}
				add_tube_path(&m, y_pts[:], y_rad[:], 10, bamboo_col, true)
				yoke_at :: proc(v1: Vec3, yaw, s, dy_y, t: f32) -> (Vec3, f32) {
					q := Vec3{-0.105 + 0.035 * t, 0.015 + 0.925 * t, 0.395 - 0.146 * t + 0.028 * math.sin(math.PI * t)}
					return v1 + rot_y(q * s, yaw) + Vec3{0, dy_y * (1.0 - t), 0}, (0.016 + 0.006 * math.sin(math.PI * t)) * s
				}
				for nt in ([4]f32{0.12, 0.34, 0.58, 0.82}) {
					p0, r0 := yoke_at(v1, p.yaw, s, dy_y, nt - 0.007)
					p1, _  := yoke_at(v1, p.yaw, s, dy_y, nt + 0.007)
					add_cylinder_between(&m, p0, p1, r0 + 0.003 * s, r0 + 0.003 * s, 10, hemph_v, true)
				}
				for bt in ([2]f32{0.065, 0.925}) {
					p_c, r_c := yoke_at(v1, p.yaw, s, dy_y, bt)
					p_n, _   := yoke_at(v1, p.yaw, s, dy_y, min(bt + 0.02, 1.0))
					T := vec3_norm(p_n - p_c)
					U := vec3_norm(vec3_cross(T, {1, 0, 0}))
					W := vec3_cross(T, U)
					h_pts: [21]Vec3
					h_rad: [21]f32
					for hi in 0 ..= 20 {
						u := f32(hi) / 20.0
						a := math.TAU * 2.0 * u
						h_pts[hi] = p_c + T * ((u - 0.5) * 0.024 * s) + (U * math.cos(a) + W * math.sin(a)) * (r_c + 0.0015 * s)
						h_rad[hi] = 0.0028 * s
					}
					add_tube_path(&m, h_pts[:], h_rad[:], 6, hemp_v, true)
				}
			}

			if is_pushcart_spot {
				add_qing_pushcart(&m, base + rot_y({0.36 * s, 0, 0.14 * s}, p.yaw), s * 0.92, p.yaw + 0.45, wood_col, dark_wood, iron_col, bamboo_col, cinn_glz)
			} else {
				c1 := base + rot_y({0.30 * s, 0.21 * s, -0.18 * s}, p.yaw)
				add_beveled_box(&m, c1, {0.48 * s, 0.42 * s, 0.42 * s}, p.yaw + 0.08, 0.014 * s, wood_col)
				add_beveled_box(&m, c1 + Vec3{0, 0.22 * s, 0}, {0.50 * s, 0.04 * s, 0.44 * s}, p.yaw + 0.08, 0.006 * s, dark_wood)
				for so in ([2]f32{-0.17, 0.17}) {
					add_box(&m, c1 + rot_y({so * s, 0, 0}, p.yaw + 0.08), {0.032 * s, 0.44 * s, 0.44 * s}, p.yaw + 0.08, iron_col)
				}
				add_box(&m, c1 + rot_y({0, 0.02 * s, 0.215 * s}, p.yaw + 0.08), {0.14 * s, 0.14 * s, 0.014 * s}, p.yaw + 0.08, cinn_glz)
				add_box(&m, c1 + rot_y({0, 0.17 * s, 0.218 * s}, p.yaw + 0.08), {0.055 * s, 0.065 * s, 0.016 * s}, p.yaw + 0.08, brass)

				c2 := base + rot_y({0.28 * s, 0.56 * s, -0.16 * s}, p.yaw)
				add_beveled_box(&m, c2, {0.36 * s, 0.28 * s, 0.32 * s}, p.yaw - 0.18, 0.010 * s, wood_hi)
				for so in ([2]f32{-0.12, 0.12}) {
					add_box(&m, c2 + rot_y({so * s, 0, 0}, p.yaw - 0.18), {0.026 * s, 0.295 * s, 0.335 * s}, p.yaw - 0.18, iron_col)
				}
				add_box(&m, c2 + rot_y({0, 0.0, 0.165 * s}, p.yaw - 0.18), {0.10 * s, 0.10 * s, 0.012 * s}, p.yaw - 0.18, cinn_glz)

				log_base := base + rot_y({0.02 * s, 0.07 * s, 0.40 * s}, p.yaw)
				for row in 0 ..< 3 {
					cnt := 3 - row
					for col_i in 0 ..< cnt {
						ox := (f32(col_i) - f32(cnt - 1) * 0.5) * 0.14 * s
						oy := f32(row) * 0.095 * s
						lp := log_base + rot_y({ox, oy, 0}, p.yaw)
						dir := rot_y({0, 0, 0.50 * s}, p.yaw)
						add_cylinder_between(&m, lp - dir * 0.5, lp + dir * 0.5, 0.064 * s, 0.058 * s, 8, firewood)
					}
				}
			}

		// Upgraded Roadside Lantern Posts & Pass Lanterns: 16-sided mast, sculpted iron/brass ferrules,
		// Catmull-Rom swan-neck arm + S-scroll brace & forged leaf curl + 32-sector fluted silk lantern!
		case "lantern_post", "pass_lantern":
			is_pass := (p.kind == "pass_lantern")
			pole_h: f32 = is_pass ? 3.40 : 3.65
			arm_x: f32  = is_pass ? 1.08 : 1.15
			arm_y: f32  = is_pass ? 3.24 : 3.45
			add_cylinder(&m, base + Vec3{0, -0.58, 0}, 0.25 * s, 0.22 * s, 0.58 + 0.16 * s, 12, stone_moss)
			add_cylinder(&m, base + Vec3{0, 0.16 * s, 0}, 0.21 * s, 0.16 * s, 0.18 * s, 12, stone_col)
			add_cylinder(&m, base + Vec3{0, 0.28 * s, 0}, 0.095 * s, 0.068 * s, pole_h * s, 16, dark_wood)
			for fy in ([3]f32{0.34, arm_y - 0.55, arm_y - 0.18}) {
				add_cylinder(&m, base + Vec3{0, fy * s, 0}, 0.092 * s, 0.092 * s, 0.055 * s, 14, iron_col)
				add_cylinder(&m, base + Vec3{0, (fy + 0.015) * s, 0}, 0.096 * s, 0.096 * s, 0.020 * s, 14, brass)
			}
			add_cylinder(&m, base + Vec3{0, (pole_h + 0.26) * s, 0}, 0.088 * s, 0.042 * s, 0.14 * s, 12, brass)
			arm_tip := base + rot_y({arm_x * s, arm_y * s, 0.0}, p.yaw)
			arm_ctrl := [5]Vec3{
				base + Vec3{0, (arm_y - 0.30) * s, 0},
				base + rot_y({0.32 * arm_x * s, (arm_y + 0.22) * s, 0.0}, p.yaw),
				base + rot_y({0.68 * arm_x * s, (arm_y + 0.28) * s, 0.0}, p.yaw),
				base + rot_y({0.94 * arm_x * s, (arm_y + 0.14) * s, 0.0}, p.yaw),
				arm_tip,
			}
			arm_pts: [13]Vec3
			arm_rad: [13]f32
			for j in 0 ..= 12 {
				seg := min(j / 3, 3)
				ft := f32(j - seg * 3) / 3.0
				arm_pts[j] = mesh_catmull_rom(arm_ctrl[max(seg - 1, 0)], arm_ctrl[seg], arm_ctrl[seg + 1], arm_ctrl[min(seg + 2, 4)], ft)
				arm_rad[j] = lerp_f32(0.058 * s, 0.030 * s, f32(j) / 12.0)
			}
			add_tube_path(&m, arm_pts[:], arm_rad[:], 8, iron_col, true)
			// Scrolled wrought-iron S-brace + forged leaf curl beneath arm!
			add_cylinder_between(&m, base + Vec3{0, (arm_y - 0.62) * s, 0}, base + rot_y({0.36 * arm_x * s, (arm_y + 0.16) * s, 0}, p.yaw), 0.028 * s, 0.022 * s, 8, iron_col)
			sc_pts: [13]Vec3
			sc_rad: [13]f32
			for si in 0 ..= 12 {
				t := f32(si) / 12.0
				a := math.PI * 1.4 + t * math.TAU * 1.15
				r := (0.145 - 0.105 * t) * s
				sc_pts[si] = base + rot_y({0.26 * arm_x * s + r * math.cos(a), (arm_y - 0.18) * s + r * math.sin(a), 0}, p.yaw)
				sc_rad[si] = (0.019 - 0.008 * t) * s
			}
			add_tube_path(&m, sc_pts[:], sc_rad[:], 6, iron_col, true)
			lf_pts: [9]Vec3
			lf_rad: [9]f32
			for li in 0 ..= 8 {
				t := f32(li) / 8.0
				lf_pts[li] = base + rot_y({(0.32 * arm_x + 0.11 * math.sin(math.PI * t)) * s, (arm_y - 0.14 + 0.13 * t) * s, 0}, p.yaw)
				lf_rad[li] = (0.004 + 0.015 * math.sin(math.PI * t)) * s
			}
			add_tube_path(&m, lf_pts[:], lf_rad[:], 6, iron_col, true)
			add_arch_hanging_lantern(&m, arm_tip, 0.18 * s, 0.24 * s, p.yaw, dark_wood, brass, lantern_em, cinnabar)

		case "decree_post":
			add_decree_post(&m, base, s, p.yaw)

		// Pass-4 Zenith Riverside Wooden Mooring Pier ("sampan"):
		// 24-sector Fluted Tide-Stained Pilings with Moss Patches, Barnacle Clusters & Turned Bollard Crowns,
		// 240-Station Twisted Mooring Hawsers, 7 Sculpted Cedar Planks with Wood Grain & Genuine Countersunk
		// Iron Nail Sockets, plus 3 Stacked Slatted Cedar Tea Crates!
		case "sampan":
			wy: f32 = -0.32
			pier_origin := Vec3{p.x, wy + 0.34 * s, p.z} + rot_y({-1.50 * s, 0, -0.35 * s}, p.yaw)
			wet_wood := Vec4{0.15, 0.11, 0.08, MAT_WOOD}
			SP :: proc(o: Vec3, yaw, s: f32, q: Vec3) -> Vec3 { return o + rot_y(q * s, yaw) }

			// 1. Six fluted 24-sector tide-stained pilings with turned bollard crowns, waterline moss & barnacles!
			wet_rgb   := Vec3{0.105, 0.083, 0.058}
			dry_rgb   := Vec3{0.315, 0.182, 0.094}
			crown_col := Vec4{0.355, 0.205, 0.105, MAT_WOOD}
			neck_col  := Vec4{0.185, 0.105, 0.055, MAT_WOOD}
			moss_p    := Vec4{0.175, 0.235, 0.095, MAT_MATTE}
			barn_col  := Vec4{0.550, 0.480, 0.350, MAT_ROCK}
			barn_in   := Vec4{0.180, 0.150, 0.115, MAT_ROCK}

			for pi in 0 ..< 3 {
				lz := f32(pi - 1) * 1.12
				for lx in ([2]f32{-0.52, 0.52}) {
					post := pier_origin + rot_y({lx * s, 0, lz * s}, p.yaw)
					bed_y := min(terrain_height(post.x, post.z) - 0.58, -1.25)

					// Full 16-ring piling + carved bollard crown profile (world Y, radius)
					prof_p := [16][2]f32{
						{bed_y, 0.088 * s}, {wy - 0.06, 0.084 * s}, {wy, 0.083 * s}, {wy + 0.055, 0.082 * s},
						{pier_origin.y, 0.080 * s},
						{pier_origin.y + 0.090 * s, 0.079 * s}, {pier_origin.y + 0.112 * s, 0.084 * s},
						{pier_origin.y + 0.130 * s, 0.078 * s}, {pier_origin.y + 0.325 * s, 0.078 * s},
						{pier_origin.y + 0.343 * s, 0.073 * s}, {pier_origin.y + 0.355 * s, 0.080 * s},
						{pier_origin.y + 0.368 * s, 0.088 * s}, {pier_origin.y + 0.405 * s, 0.088 * s},
						{pier_origin.y + 0.420 * s, 0.081 * s}, {pier_origin.y + 0.450 * s, 0.078 * s},
						{pier_origin.y + 0.460 * s, 0.070 * s},
					}
					PN_P :: 24
					pp_g: [16][PN_P]Vec3
					pc_g: [16]Vec4
					for ri in 0 ..< 16 {
						yy, rr := prof_p[ri][0], prof_p[ri][1]
						wt := clamp((yy - (wy - 0.04)) / max((pier_origin.y - (wy - 0.04)), 0.05), f32(0.0), f32(1.0))
						rgb := lerp_vec3(wet_rgb, dry_rgb, wt)
						col := Vec4{rgb.x, rgb.y, rgb.z, MAT_WOOD}
						if ri == 9 { col = neck_col } else if ri >= 10 { col = crown_col }
						pc_g[ri] = col
						flute_amp: f32 = (ri < 5) ? 0.018 : 0.008
						for ci in 0 ..< PN_P {
							a := math.TAU * f32(ci) / f32(PN_P)
							rf := rr * (1.0 + flute_amp * math.cos(6.0 * a))
							pp_g[ri][ci] = {post.x + rf * math.cos(a), yy, post.z + rf * math.sin(a)}
						}
					}
					p_off := u32(len(m.verts))
					for ri in 0 ..< 16 {
						r0, r1 := max(ri - 1, 0), min(ri + 1, 15)
						for ci in 0 ..< PN_P {
							cp, cn := (ci + PN_P - 1) % PN_P, (ci + 1) % PN_P
							dy := pp_g[r1][ci] - pp_g[r0][ci]
							da := pp_g[ri][cn] - pp_g[ri][cp]
							nr := vec3_cross(dy, da)
							out_r := pp_g[ri][ci] - Vec3{post.x, prof_p[ri][0], post.z}
							if mesh_dot(nr, out_r) < 0 { nr = -nr }
							n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_r)
							append(&m.verts, Vertex3D{pp_g[ri][ci], n, pc_g[ri], {0, 0}})
						}
					}
					for ri in 0 ..< 15 {
						row0 := p_off + u32(ri * PN_P)
						row1 := p_off + u32((ri + 1) * PN_P)
						for ci in 0 ..< PN_P {
							cn := (ci + 1) % PN_P
							ia, ib, ic, id := row0 + u32(ci), row0 + u32(cn), row1 + u32(cn), row1 + u32(ci)
							pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
							if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
								append(&m.indices, ia, ib, ic, ia, ic, id)
							} else {
								append(&m.indices, ia, id, ic, ia, ic, ib)
							}
						}
					}
					// Top bollard crown cap
					top_c := Vec3{post.x, prof_p[15][0], post.z}
					for ci in 0 ..< PN_P {
						cn := (ci + 1) % PN_P
						z2_emit_tri_flat(&m, top_c, pp_g[15][cn], pp_g[15][ci], {0, 1, 0}, crown_col)
					}

					// 7 curved waterline moss patches per piling (6x3 quads conforming to fluted shaft)
					for mj in 0 ..< 7 {
						a_c := math.TAU * f32(mj) / 7.0 + 0.31 * f32(pi)
						mg: [4][7]Vec3
						for rv in 0 ..= 3 {
							fv := f32(rv) / 3.0
							yy := wy + (0.004 + 0.039 * fv) * s
							rr_b := (0.083 - 0.001 * fv) * s
							for cu in 0 ..= 6 {
								fu := f32(cu) / 6.0 - 0.5
								a := a_c + 0.35 * fu
								rf := rr_b * (1.0 + 0.018 * math.cos(6.0 * a)) + 0.0008 * s
								mg[rv][cu] = {post.x + rf * math.cos(a), yy, post.z + rf * math.sin(a)}
							}
						}
						for rv in 0 ..< 3 {
							for cu in 0 ..< 6 {
								mid := (mg[rv][cu] + mg[rv + 1][cu + 1]) * 0.5
								out_r := vec3_norm({mid.x - post.x, 0, mid.z - post.z})
								z2_emit_quad_flat(&m, mg[rv][cu], mg[rv + 1][cu], mg[rv + 1][cu + 1], mg[rv][cu + 1], out_r, moss_p)
							}
						}
					}

					// 9 sculpted radial 8-sector barnacle shells per piling along waterline!
					b_prof := [4][2]f32{{-0.002, 0.010}, {0.005, 0.009}, {0.009, 0.005}, {0.006, 0.003}}
					for bj in 0 ..< 9 {
						a := 2.399963 * f32(bj) + 0.43 * f32(pi)
						yy := wy + (-0.032 + 0.019 * f32(bj % 5)) * s
						r_surf := 0.083 * s * (1.0 + 0.018 * math.cos(6.0 * a))
						N_b := Vec3{math.cos(a), 0, math.sin(a)}
						U_b := Vec3{-math.sin(a), 0, math.cos(a)}
						V_b := Vec3{0, 1, 0}
						anc := Vec3{post.x, yy, post.z} + N_b * r_surf
						br_g: [4][8]Vec3
						for ri in 0 ..< 4 {
							for ci in 0 ..< 8 {
								th := math.TAU * f32(ci) / 8.0
								br_g[ri][ci] = anc + N_b * (b_prof[ri][0] * s) + (U_b * math.cos(th) + V_b * math.sin(th)) * (b_prof[ri][1] * s)
							}
						}
						for ri in 0 ..< 3 {
							bc := (ri == 2) ? barn_in : barn_col
							for ci in 0 ..< 8 {
								cn := (ci + 1) % 8
								am := math.TAU * (f32(ci) + 0.5) / 8.0
								en := (ri == 2) ? -(U_b * math.cos(am) + V_b * math.sin(am)) : (U_b * math.cos(am) + V_b * math.sin(am))
								z2_emit_quad_flat(&m, br_g[ri][ci], br_g[ri + 1][ci], br_g[ri + 1][cn], br_g[ri][cn], en, bc)
							}
						}
						tc_b := anc + N_b * (b_prof[3][0] * s)
						for ci in 0 ..< 8 {
							cn := (ci + 1) % 8
							z2_emit_tri_flat(&m, tc_b, br_g[3][ci], br_g[3][cn], N_b, barn_in)
						}
					}

					if pi == 1 {
						// Pass-4 240-station 10-sector twisted mooring hawser coil (replacing simple rope coil)
						{
							HN_M :: 240
							HS_M :: 10
							h_ctrs: [HN_M + 1]Vec3
							for hi in 0 ..= HN_M {
								t := f32(hi) / f32(HN_M)
								a := 6.0 * math.PI * t
								h_ctrs[hi] = SP(pier_origin, p.yaw, s, {lx + 0.094 * math.cos(a), 0.198 + 0.108 * t, 0.094 * math.sin(a)})
							}
							h_off := u32(len(m.verts))
							for hi in 0 ..= HN_M {
								t := f32(hi) / f32(HN_M)
								a := 6.0 * math.PI * t
								T := vec3_norm(h_ctrs[min(hi + 1, HN_M)] - h_ctrs[max(hi - 1, 0)])
								U := rot_y({math.cos(a), 0, math.sin(a)}, p.yaw)
								U = vec3_norm(U - T * mesh_dot(U, T))
								V := vec3_cross(T, U)
								for k in 0 ..< HS_M {
									b := math.TAU * f32(k) / f32(HS_M)
									tw := 1.0 + 0.055 * math.cos(3.0 * b - 18.0 * a)
									rad := 0.016 * s * tw
									nrm := vec3_norm(U * math.cos(b) + V * math.sin(b))
									gm := 0.98 + 0.10 * math.cos(3.0 * b - 18.0 * a)
									hc := Vec4{clamp(0.69 * gm, 0, 1), clamp(0.49 * gm, 0, 1), clamp(0.28 * gm, 0, 1), MAT_BAMBOO}
									append(&m.verts, Vertex3D{h_ctrs[hi] + nrm * rad, nrm, hc, {0, 0}})
								}
							}
							for hi in 0 ..< HN_M {
								r0 := h_off + u32(hi * HS_M)
								r1 := h_off + u32((hi + 1) * HS_M)
								for k in 0 ..< HS_M {
									kn := (k + 1) % HS_M
									ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
									pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
									if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
										append(&m.indices, ia, ib, ic, ia, ic, id)
									} else {
										append(&m.indices, ia, id, ic, ia, ic, ib)
									}
								}
							}
							t0_h := vec3_norm(h_ctrs[1] - h_ctrs[0])
							t1_h := vec3_norm(h_ctrs[HN_M] - h_ctrs[HN_M - 1])
							for k in 0 ..< HS_M {
								kn := (k + 1) % HS_M
								z2_emit_tri_flat(&m, h_ctrs[0], m.verts[h_off + u32(kn)].pos, m.verts[h_off + u32(k)].pos, -t0_h, {0.69, 0.49, 0.28, MAT_BAMBOO})
								e0 := h_off + u32(HN_M * HS_M)
								z2_emit_tri_flat(&m, h_ctrs[HN_M], m.verts[e0 + u32(k)].pos, m.verts[e0 + u32(kn)].pos, t1_h, {0.69, 0.49, 0.28, MAT_BAMBOO})
							}
						}
						// Pass-3 Closed 3-strand braided mooring rope collar wrapping both middle pilings!
						br_cols := [3]Vec4{
							{0.69, 0.49, 0.28, MAT_BAMBOO},
							{0.56, 0.37, 0.19, MAT_BAMBOO},
							{0.78, 0.59, 0.35, MAT_BAMBOO},
						}
						for k in 0 ..< 3 {
							BN :: 96
							b_pts: [BN + 1]Vec3
							b_rad: [BN + 1]f32
							for bi in 0 ..= BN {
								a := math.TAU * f32(bi % BN) / f32(BN)
								b := 8.0 * a + math.TAU * f32(k) / 3.0
								R := 0.091 + 0.006 * math.cos(b)
								b_pts[bi] = pier_origin + rot_y({(lx + R * math.cos(a)) * s, (0.157 + 0.006 * math.sin(b)) * s, (R * math.sin(a)) * s}, p.yaw)
								b_rad[bi] = 0.0053 * s
							}
							add_tube_path(&m, b_pts[:], b_rad[:], 6, br_cols[k], false)
						}
						// Pass-3 Four Wooden Pier Ladder Cleats on outboard middle piling (lx < 0) with treads & pegs!
						if lx < 0 {
							dry_cl := Vec4{0.43, 0.285, 0.165, MAT_WOOD}
							sub_cl := Vec4{0.19, 0.135, 0.095, MAT_WOOD}
							for j in 0 ..< 4 {
								yc := -0.090 - 0.145 * f32(j)
								cc := (j >= 2) ? sub_cl : dry_cl
								add_beveled_box(&m, pier_origin + rot_y({-0.610 * s, yc * s, 0}, p.yaw), {0.085 * s, 0.045 * s, 0.370 * s}, p.yaw, 0.008 * s, cc)
								for tx, ti in ([2]f32{-0.620, -0.599}) {
									add_cylinder_between(&m, pier_origin + rot_y({tx * s, (yc + 0.022) * s, -0.145 * s}, p.yaw), pier_origin + rot_y({tx * s, (yc + 0.022) * s, 0.145 * s}, p.yaw), 0.0025 * s, 0.0015 * s, 6, (ti == 0) ? wood_hi : dark_wood, true)
								}
								for pz in ([2]f32{-0.042, 0.042}) {
									add_cylinder_between(&m, pier_origin + rot_y({-0.649 * s, yc * s, pz * s}, p.yaw), pier_origin + rot_y({-0.658 * s, yc * s, pz * s}, p.yaw), 0.008 * s, 0.006 * s, 8, iron_col, true)
								}
							}
						}
					}
				}
			}
			for sx in ([2]f32{-0.46, 0.46}) {
				add_box(&m, pier_origin + rot_y({sx * s, -0.065 * s, 0}, p.yaw), {0.11 * s, 0.13 * s, 2.86 * s}, p.yaw, dark_wood)
				for zi in ([2]f32{-1.12, 0.0}) {
					p0 := pier_origin + rot_y({sx * s, -0.42 * s, zi * s}, p.yaw)
					p1 := pier_origin + rot_y({sx * s, -0.08 * s, (zi + 1.12) * s}, p.yaw)
					add_cylinder_between(&m, p0, p1, 0.034 * s, 0.034 * s, 6, wet_wood)
				}
			}

			// 2. Seven sculpted 24-interval rounded-corner cedar deck planks with grain streaks & 14 genuine countersunk iron nail sockets!
			{
				// Cross-section YZ perimeter from top-right (+0.168, 0.075) around right, bottom, left to top-left (-0.168, 0.075): 20 segments = 21 pts
				// Top flat segment (-0.168..+0.168, y=0.075) emitted separately with pierced 16-sector socket surrounds!
				SEC_N :: 20
				sec_y: [SEC_N + 1]f32
				sec_z: [SEC_N + 1]f32
				rc_p: f32 = 0.012
				k_s := 0
				for i in 0 ..= 4 { // top-right corner
					a := math.PI * 0.5 * (1.0 - f32(i) / 4.0)
					sec_z[k_s] =  0.168 + rc_p * math.cos(a)
					sec_y[k_s] =  0.063 + rc_p * math.sin(a)
					k_s += 1
				}
				for i in 0 ..= 4 { // bottom-right corner
					a := -math.PI * 0.5 * f32(i) / 4.0
					sec_z[k_s] =  0.168 + rc_p * math.cos(a)
					sec_y[k_s] =  0.012 + rc_p * math.sin(a)
					k_s += 1
				}
				for i in 0 ..= 4 { // bottom-left corner
					a := -math.PI * 0.5 - math.PI * 0.5 * f32(i) / 4.0
					sec_z[k_s] = -0.168 + rc_p * math.cos(a)
					sec_y[k_s] =  0.012 + rc_p * math.sin(a)
					k_s += 1
				}
				for i in 0 ..= 4 { // top-left corner
					a := math.PI - math.PI * 0.5 * f32(i) / 4.0
					sec_z[k_s] = -0.168 + rc_p * math.cos(a)
					sec_y[k_s] =  0.063 + rc_p * math.sin(a)
					k_s += 1
				}
				// Wait: k_s == 20 (indices 0..19 -> 19 segments; close top-left corner at index 19 = (-0.168, 0.075)). Let's use 20 points (0..19)!
				// X-stations (25 stations = 24 intervals, matching socket boxes [-0.51..-0.41] & [+0.41..+0.51]!)
				xs_p := [25]f32{
					-0.680, -0.677, -0.671, -0.590, -0.510, -0.485, -0.460, -0.435, -0.410,
					-0.310, -0.210, -0.105,  0.000,  0.105,  0.210,  0.310,
					 0.410,  0.435,  0.460,  0.485,  0.510,  0.590,  0.671,  0.677,  0.680,
				}
				ins_p := [25]f32{
					0.009, 0.003, 0, 0, 0, 0, 0, 0, 0,
					0, 0, 0, 0, 0, 0, 0,
					0, 0, 0, 0, 0, 0, 0, 0.003, 0.009,
				}
				cedar_p := Vec4{0.435, 0.265, 0.145, MAT_WOOD}
				wx_axis := rot_y({1, 0, 0}, p.yaw)

				for pl in 0 ..< 7 {
					zc := 0.42 * f32(pl) - 1.26
					hh := hash_u32(u32(19 * pl + 7 * idx + 5))
					gm := 0.88 + 0.19 * hh
					pc := Vec4{clamp(cedar_p.x * gm, 0, 1), clamp(cedar_p.y * gm, 0, 1), clamp(cedar_p.z * gm, 0, 1), MAT_WOOD}
					pc_in := Vec4{pc.x * 0.72, pc.y * 0.72, pc.z * 0.72, MAT_WOOD}

					// Swept rounded side/bottom/bevel hull (25 X-stations x 20 YZ perimeter pts)
					hull: [25][20]Vec3
					for xi in 0 ..< 25 {
						xx := xs_p[xi]
						ins := ins_p[xi]
						sy_k := (0.075 - 2.0 * ins) / 0.075
						sz_k := (0.360 - 2.0 * ins) / 0.360
						for pi_s in 0 ..< 20 {
							yy := 0.0375 + (sec_y[pi_s] - 0.0375) * sy_k
							zz := zc + sec_z[pi_s] * sz_k
							hull[xi][pi_s] = SP(pier_origin, p.yaw, s, {xx, yy, zz})
						}
					}
					for xi in 0 ..< 24 {
						cm := SP(pier_origin, p.yaw, s, {0.5 * (xs_p[xi] + xs_p[xi + 1]), 0.0375, zc})
						for pi_s in 0 ..< 19 {
							qa, qb, qc, qd := hull[xi][pi_s], hull[xi + 1][pi_s], hull[xi + 1][pi_s + 1], hull[xi][pi_s + 1]
							z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), pc)
						}
						// Close top bevel strips on the outer 2 beveled end intervals (xi=0,1 and xi=22,23)
						if xi < 2 || xi >= 22 {
							z2_emit_quad_flat(&m, hull[xi][19], hull[xi + 1][19], hull[xi + 1][0], hull[xi][0], {0, 1, 0}, pc)
						}
					}
					// X-end caps (at xi=0 and xi=24)
					c_l := SP(pier_origin, p.yaw, s, {-0.680, 0.0375, zc})
					c_r := SP(pier_origin, p.yaw, s, { 0.680, 0.0375, zc})
					for pi_s in 0 ..< 20 {
						pn := (pi_s + 1) % 20
						z2_emit_tri_flat(&m, c_l, hull[0][pn], hull[0][pi_s], -wx_axis, pc_in)
						z2_emit_tri_flat(&m, c_r, hull[24][pi_s], hull[24][pn], wx_axis, pc_in)
					}

					// Top flat surface (y = 0.075): 3 solid bands + 2 pierced 16-sector nail-socket surround bands!
					for bnd in ([3][2]f32{{-0.671, -0.510}, {-0.410, 0.410}, {0.510, 0.671}}) {
						qa := SP(pier_origin, p.yaw, s, {bnd[0], 0.075, zc - 0.168})
						qb := SP(pier_origin, p.yaw, s, {bnd[1], 0.075, zc - 0.168})
						qc := SP(pier_origin, p.yaw, s, {bnd[1], 0.075, zc + 0.168})
						qd := SP(pier_origin, p.yaw, s, {bnd[0], 0.075, zc + 0.168})
						z2_emit_quad_flat(&m, qa, qb, qc, qd, {0, 1, 0}, pc)
					}
					// Two genuine 16-sector countersunk nail sockets + domed iron nail heads per plank!
					box_ring := [16][2]f32{
						{ 0.050,  0.000}, { 0.050,  0.084}, { 0.050,  0.168}, { 0.025,  0.168},
						{ 0.000,  0.168}, {-0.025,  0.168}, {-0.050,  0.168}, {-0.050,  0.084},
						{-0.050,  0.000}, {-0.050, -0.084}, {-0.050, -0.168}, {-0.025, -0.168},
						{ 0.000, -0.168}, { 0.025, -0.168}, { 0.050, -0.168}, { 0.050, -0.084},
					}
					sock_p := [3][2]f32{{0.020, 0.075}, {0.016, 0.071}, {0.014, 0.068}}
					nail_p := [4][2]f32{{0.014, 0.068}, {0.0135, 0.071}, {0.010, 0.073}, {0.004, 0.074}}
					for nx in ([2]f32{-0.46, 0.46}) {
						s_rings: [3][16]Vec3
						n_rings: [4][16]Vec3
						o_ring:  [16]Vec3
						for ci in 0 ..< 16 {
							a := math.TAU * f32(ci) / 16.0
							o_ring[ci] = SP(pier_origin, p.yaw, s, {nx + box_ring[ci][0], 0.075, zc + box_ring[ci][1]})
							for ri in 0 ..< 3 {
								s_rings[ri][ci] = SP(pier_origin, p.yaw, s, {nx + sock_p[ri][0] * math.cos(a), sock_p[ri][1], zc + sock_p[ri][0] * math.sin(a)})
							}
							for ri in 0 ..< 4 {
								n_rings[ri][ci] = SP(pier_origin, p.yaw, s, {nx + nail_p[ri][0] * math.cos(a), nail_p[ri][1], zc + nail_p[ri][0] * math.sin(a)})
							}
						}
						for ci in 0 ..< 16 {
							cn := (ci + 1) % 16
							am := math.TAU * (f32(ci) + 0.5) / 16.0
							rad_w := rot_y({math.cos(am), 0, math.sin(am)}, p.yaw)
							// Pierced top annular surround (ZERO overlapping polygons inside hole!)
							z2_emit_quad_flat(&m, o_ring[ci], o_ring[cn], s_rings[0][cn], s_rings[0][ci], {0, 1, 0}, pc)
							// Inward-facing countersunk cedar socket walls
							z2_emit_quad_flat(&m, s_rings[0][ci], s_rings[0][cn], s_rings[1][cn], s_rings[1][ci], -rad_w, pc_in)
							z2_emit_quad_flat(&m, s_rings[1][ci], s_rings[1][cn], s_rings[2][cn], s_rings[2][ci], -rad_w, pc_in)
							// Domed 16-sector iron nail head seated cleanly inside socket
							for ri in 0 ..< 3 {
								z2_emit_quad_flat(&m, n_rings[ri][ci], n_rings[ri + 1][ci], n_rings[ri + 1][cn], n_rings[ri][cn], vec3_norm(rad_w + Vec3{0, 0.45, 0}), iron_col)
							}
							z2_emit_tri_flat(&m, SP(pier_origin, p.yaw, s, {nx, 0.0745, zc}), n_rings[3][cn], n_rings[3][ci], {0, 1, 0}, iron_col)
						}
					}

					// 6 tapered wood-grain streaks per plank (strictly outside r=0.020 nail sockets!)
					for gj in 0 ..< 6 {
						gmul := (gj % 2 == 0) ? f32(0.72) : f32(1.12)
						gc := Vec4{clamp(pc.x * gmul, 0, 1), clamp(pc.y * gmul, 0, 1), clamp(pc.z * gmul, 0, 1), MAT_WOOD}
						gl: [21]Vec3
						gr: [21]Vec3
						for gi in 0 ..= 20 {
							t := f32(gi) / 20.0
							xx := -0.61 + 1.22 * t
							dz := -0.125 + 0.050 * f32(gj) + 0.003 * math.sin(13.0 * t + 2.0 * f32(gj))
							hw := 0.0007 + 0.0011 * math.sin(math.PI * t)
							gl[gi] = SP(pier_origin, p.yaw, s, {xx, 0.07545, zc + dz - hw})
							gr[gi] = SP(pier_origin, p.yaw, s, {xx, 0.07545, zc + dz + hw})
						}
						for gi in 0 ..< 20 {
							z2_emit_quad_flat(&m, gl[gi], gl[gi + 1], gr[gi + 1], gr[gi], {0, 1, 0}, gc)
						}
					}
				}
			}

			// 3. Three stacked waiting slatted cedar tea crates recentered cleanly onto plank 4 (z = 0.420)!
			{
				cr_cedar := Vec4{0.51, 0.315, 0.155, MAT_WOOD}
				crates := [3]Vec3{{-0.175, 0.215, 0.420}, {0.175, 0.215, 0.420}, {0.0, 0.495, 0.420}}
				for cc in crates {
					add_beveled_box(&m, SP(pier_origin, p.yaw, s, cc), Vec3{0.320, 0.280, 0.300} * s, p.yaw, 0.009 * s, cr_cedar)
					for fz in ([2]f32{-1.0, 1.0}) {
						for sj in 0 ..< 4 {
							dy := -0.099 + 0.066 * f32(sj)
							add_beveled_box(&m, SP(pier_origin, p.yaw, s, cc + {0, dy, fz * 0.152}), Vec3{0.290, 0.061, 0.006} * s, p.yaw, 0.002 * s, wood_hi)
						}
						for dx in ([2]f32{-0.112, 0.112}) {
							add_beveled_box(&m, SP(pier_origin, p.yaw, s, cc + {dx, 0, fz * 0.158}), Vec3{0.022, 0.264, 0.008} * s, p.yaw, 0.002 * s, bamboo_col)
						}
						add_box(&m, SP(pier_origin, p.yaw, s, cc + {0, 0, fz * 0.157}), Vec3{0.068, 0.068, 0.004} * s, p.yaw, cinnabar)
					}
				}
			}

			lp_base := pier_origin + rot_y({-0.52 * s, 0.42 * s, -1.12 * s}, p.yaw)
			add_cylinder(&m, lp_base, 0.048 * s, 0.038 * s, 1.25 * s, 12, dark_wood)
			arm_e := lp_base + rot_y({0, 1.20 * s, 0.44 * s}, p.yaw)
			add_cylinder_between(&m, lp_base + Vec3{0, 1.20 * s, 0}, arm_e, 0.032 * s, 0.026 * s, 8, dark_wood)
			add_arch_hanging_lantern(&m, arm_e, 0.14 * s, 0.14 * s, p.yaw, dark_wood, brass, lantern_em, cinnabar)
			// Pass-5 Singularity River Pier Dock Life: carved lantern post sleeve & bamboo shade cage,
			// 2 split-bamboo tea-oil jar crates, coiled fishing net & carved wooden bailer scoop!
			s2_add_pier_dock_life(&m, pier_origin, p.yaw, s)

		// Upgraded Smooth Turned Carved Granite Mooring Bollard with Iron Collar & Coiled Hemp Rope!
		case "bollard":
			bol_prof := [11][2]f32{
				{0.26 * s, -0.58}, {0.26 * s, 0.08 * s}, {0.21 * s, 0.14 * s},
				{0.18 * s, 0.20 * s}, {0.17 * s, 0.48 * s}, {0.20 * s, 0.54 * s},
				{0.195 * s, 0.62 * s}, {0.175 * s, 0.68 * s}, {0.145 * s, 0.73 * s},
				{0.095 * s, 0.76 * s}, {0.045 * s, 0.785 * s},
			}
			add_lathe(&m, base, bol_prof[:], 20, stone_col, false, true)
			add_cylinder(&m, base + Vec3{0, 0.53 * s, 0}, 0.205 * s, 0.205 * s, 0.048 * s, 20, iron_col)
			add_rope_coil(&m, base + Vec3{0, 0.34 * s, 0}, 0.184 * s, 0.015 * s, 2, 0.030 * s, bamboo_col)

		// Pass-4 Zenith Qing Mortise-and-Tenon Carved Waist-Apron (Shuyao) Rosewood Patio Table
		// with Curved Horse-Hoof Legs (Matitui), Glazed Celadon Teapot, Nested Porcelain Cups,
		// Woven Melon-Seed Tray & Glowing Brass Oil Lamp (retaining both benches untouched!)
		case "patio_table":
			porc       := Vec4{0.93, 0.94, 0.91, MAT_GLAZED}
			tea_amber  := Vec4{0.52, 0.24, 0.06, MAT_GLAZED}
			cobalt_rim := Vec4{0.16, 0.30, 0.58, MAT_GLAZED}
			rose_w     := Vec4{0.354, 0.113, 0.071, MAT_WOOD}
			heart_w    := Vec4{0.213, 0.058, 0.038, MAT_WOOD}
			polish_w   := Vec4{0.535, 0.211, 0.104, MAT_WOOD}
			cel_pt     := Vec4{0.48, 0.73, 0.64, MAT_GLAZED}
			jad_pt     := Vec4{0.20, 0.46, 0.39, MAT_GLAZED}
			hon_bm     := Vec4{0.76, 0.51, 0.25, MAT_BAMBOO}
			red_bm     := Vec4{0.54, 0.32, 0.14, MAT_BAMBOO}
			TP :: proc(b: Vec3, yaw, s: f32, q: Vec3) -> Vec3 { return b + rot_y(q * s, yaw) }

			// 1. Beveled Rosewood Tabletop (preserving exact 0.720*s service plane!)
			add_beveled_box(&m, TP(base, p.yaw, s, {0, 0.680, 0}), Vec3{1.260, 0.080, 0.860} * s, p.yaw, 0.016 * s, rose_w)

			// 2. Shuyao Carved Waist-Apron Loft (7 rings x 36 rounded-rectangle vertices, bottom capped)
			{
				sy_spec := [7][4]f32{
					{0.552, 0.576, 0.376, 0.018}, {0.563, 0.588, 0.388, 0.020},
					{0.576, 0.588, 0.388, 0.020}, {0.587, 0.566, 0.366, 0.014},
					{0.622, 0.566, 0.366, 0.014}, {0.632, 0.600, 0.400, 0.020},
					{0.644, 0.606, 0.406, 0.022},
				}
				sy_cols := [6]Vec4{heart_w, polish_w, rose_w, heart_w, rose_w, polish_w}
				SN_W :: 36
				sy_r: [7][SN_W]Vec3
				c_sgn := [4][2]f32{{1, 1}, {-1, 1}, {-1, -1}, {1, -1}}
				for ri in 0 ..< 7 {
					yy, hx, hz, cr := sy_spec[ri][0], sy_spec[ri][1], sy_spec[ri][2], sy_spec[ri][3]
					k := 0
					for cn in 0 ..< 4 {
						cx := c_sgn[cn][0] * (hx - cr)
						cz := c_sgn[cn][1] * (hz - cr)
						a0 := f32(cn) * math.PI * 0.5
						for st in 0 ..= 8 {
							a := a0 + math.PI * 0.5 * f32(st) / 8.0
							sy_r[ri][k] = TP(base, p.yaw, s, {cx + cr * math.cos(a), yy, cz + cr * math.sin(a)})
							k += 1
						}
					}
				}
				for ri in 0 ..< 6 {
					ym := 0.5 * (sy_spec[ri][0] + sy_spec[ri + 1][0])
					cm := TP(base, p.yaw, s, {0, ym, 0})
					for k in 0 ..< SN_W {
						kn := (k + 1) % SN_W
						qa, qb, qc, qd := sy_r[ri][k], sy_r[ri + 1][k], sy_r[ri + 1][kn], sy_r[ri][kn]
						z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), sy_cols[ri])
					}
				}
				bc_sy := TP(base, p.yaw, s, {0, sy_spec[0][0], 0})
				for k in 0 ..< SN_W {
					kn := (k + 1) % SN_W
					z2_emit_tri_flat(&m, bc_sy, sy_r[0][k], sy_r[0][kn], {0, -1, 0}, heart_w)
				}
			}

			// 3. Four Scalloped Rosewood Aprons with Raised Bead Trim + 8 Mirrored Ruyi Scroll Carvings!
			{
				emit_apron_side :: proc(m: ^Mesh_Data, base: Vec3, yaw, s: f32, is_long: bool, side_sgn: f32, rose_w, polish_w: Vec4) {
					L: f32 = is_long ? 0.482 : 0.282
					F_ap :: proc(b: Vec3, yaw, s: f32, is_long: bool, sgn, u, y, d: f32) -> Vec3 {
						if is_long {
							return b + rot_y(Vec3{u, y, sgn * (0.320 + d)} * s, yaw)
						}
						return b + rot_y(Vec3{sgn * (0.520 + d), y, u} * s, yaw)
					}
					AN :: 64
					ap_r: [AN + 1][7]Vec3
					ap_c: [AN + 1]Vec3
					for i in 0 ..= AN {
						t := f32(i) / f32(AN)
						u := L * (2.0 * t - 1.0)
						st := math.sin(math.PI * t)
						h := 0.466 + 0.052 * st * st - 0.009 * math.cos(8.0 * math.PI * t)
						prof := [7][2]f32{
							{h, -0.024}, {h, 0.019}, {h + 0.005, 0.025}, {h + 0.014, 0.025},
							{h + 0.020, 0.020}, {0.558, 0.020}, {0.558, -0.024},
						}
						ap_c[i] = F_ap(base, yaw, s, is_long, side_sgn, u, 0.5 * (h + 0.558), 0)
						for pi_a in 0 ..< 7 {
							ap_r[i][pi_a] = F_ap(base, yaw, s, is_long, side_sgn, u, prof[pi_a][0], prof[pi_a][1])
						}
					}
					for i in 0 ..< AN {
						cm := (ap_c[i] + ap_c[i + 1]) * 0.5
						for pi_a in 0 ..< 7 {
							pn := (pi_a + 1) % 7
							fc := (pi_a == 1 || pi_a == 2 || pi_a == 3) ? polish_w : rose_w
							qa, qb, qc, qd := ap_r[i][pi_a], ap_r[i + 1][pi_a], ap_r[i + 1][pn], ap_r[i][pn]
							z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), fc)
						}
					}
					// Paired mirrored 40-interval ruyi cloud scroll reliefs on outward apron face
					for ms in ([2]f32{-1.0, 1.0}) {
						rc_pts: [41]Vec3
						rc_rad: [41]f32
						for qi in 0 ..= 40 {
							q := f32(qi) / 40.0
							a := 1.65 * math.TAU * q
							rr := 0.017 * (1.0 - 0.80 * q)
							rc_pts[qi] = F_ap(base, yaw, s, is_long, side_sgn, ms * (0.69 * L + rr * math.cos(a)), 0.526 + rr * math.sin(a), 0.024)
							rc_rad[qi] = 0.0024 * s
						}
						add_tube_path(m, rc_pts[:], rc_rad[:], 8, polish_w, true)
					}
				}
				for sgn in ([2]f32{-1.0, 1.0}) {
					emit_apron_side(&m, base, p.yaw, s, true,  sgn, rose_w, polish_w)
					emit_apron_side(&m, base, p.yaw, s, false, sgn, rose_w, polish_w)
				}
			}

			// 4. Four Curved Horse-Hoof Legs (Matitui) overlapping retained grounded bases + Mortise-and-Tenon Stretchers!
			{
				mt_k := [9][3]f32{
					{0.008, 0.000, 0.0475}, {0.030, 0.000, 0.0475}, {0.052, 0.005, 0.042},
					{0.084, 0.012, 0.035},  {0.135, 0.009, 0.033},  {0.235, 0.003, 0.035},
					{0.435, 0.000, 0.039},  {0.532, 0.000, 0.047},  {0.650, 0.000, 0.0475},
				}
				MR :: 33 // 8 intervals x 4 subdivisions + 1
				MN :: 24 // 4 corners x 6 points = 24
				c_sgn := [4][2]f32{{1, 1}, {-1, 1}, {-1, -1}, {1, -1}}
				for sx in ([2]f32{-1.0, 1.0}) {
					for sz in ([2]f32{-1.0, 1.0}) {
						lp := TP(base, p.yaw, s, {sx * 0.520, 0, sz * 0.320})
						add_grounded_box(&m, lp, 0.095 * s, 0.095 * s, base.y + 0.018 * s, base.y - 0.18, p.yaw, heart_w)

						lg_pts: [MR][MN]Vec3
						lg_ctr: [MR]Vec3
						for si in 0 ..< MR {
							seg := min(si / 4, 7)
							ft := f32(si - seg * 4) / 4.0
							sm := ft * ft * (3.0 - 2.0 * ft)
							yy := lerp_f32(mt_k[seg][0], mt_k[seg + 1][0], ft)
							kk := lerp_f32(mt_k[seg][1], mt_k[seg + 1][1], sm)
							hw := lerp_f32(mt_k[seg][2], mt_k[seg + 1][2], sm)
							cr := 0.28 * hw
							cx := sx * (0.520 - kk)
							cz := sz * (0.320 - kk)
							lg_ctr[si] = TP(base, p.yaw, s, {cx, yy, cz})
							pt_i := 0
							for cn in 0 ..< 4 {
								ox := c_sgn[cn][0] * (hw - cr)
								oz := c_sgn[cn][1] * (hw - cr)
								a0 := f32(cn) * math.PI * 0.5
								for cj in 0 ..= 5 {
									a := a0 + math.PI * 0.5 * f32(cj) / 5.0
									lg_pts[si][pt_i] = TP(base, p.yaw, s, {cx + ox + cr * math.cos(a), yy, cz + oz + cr * math.sin(a)})
									pt_i += 1
								}
							}
						}
						l_off := u32(len(m.verts))
						for si in 0 ..< MR {
							s0, s1 := max(si - 1, 0), min(si + 1, MR - 1)
							lc := (si >= 2 && si <= 6) ? polish_w : rose_w
							for ci in 0 ..< MN {
								cp, cn := (ci + MN - 1) % MN, (ci + 1) % MN
								dy := lg_pts[s1][ci] - lg_pts[s0][ci]
								da := lg_pts[si][cn] - lg_pts[si][cp]
								nr := vec3_cross(dy, da)
								out_r := lg_pts[si][ci] - lg_ctr[si]
								if mesh_dot(nr, out_r) < 0 { nr = -nr }
								n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_r)
								append(&m.verts, Vertex3D{lg_pts[si][ci], n, lc, {0, 0}})
							}
						}
						for si in 0 ..< MR - 1 {
							r0 := l_off + u32(si * MN)
							r1 := l_off + u32((si + 1) * MN)
							for ci in 0 ..< MN {
								cn := (ci + 1) % MN
								ia, ib, ic, id := r0 + u32(ci), r0 + u32(cn), r1 + u32(cn), r1 + u32(ci)
								pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
								if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
									append(&m.indices, ia, ib, ic, ia, ic, id)
								} else {
									append(&m.indices, ia, id, ic, ia, ic, ib)
								}
							}
						}
						// Exposed polished mortise-and-tenon wooden peg on outer leg face
						add_cylinder_between(&m, TP(base, p.yaw, s, {sx * 0.520, 0.210, sz * 0.358}), TP(base, p.yaw, s, {sx * 0.520, 0.210, sz * 0.361}), 0.006 * s, 0.006 * s, 12, polish_w, true)
					}
				}
				// Beveled stretchers + protruding heartwood mortise tenon tongues!
				for sz in ([2]f32{-1.0, 1.0}) {
					add_beveled_box(&m, TP(base, p.yaw, s, {0, 0.210, sz * 0.316}), Vec3{0.984, 0.052, 0.040} * s, p.yaw, 0.006 * s, rose_w)
					for sx in ([2]f32{-1.0, 1.0}) {
						add_box(&m, TP(base, p.yaw, s, {sx * 0.504, 0.210, sz * 0.316}), Vec3{0.024, 0.026, 0.020} * s, p.yaw, heart_w)
					}
				}
				for sx in ([2]f32{-1.0, 1.0}) {
					add_beveled_box(&m, TP(base, p.yaw, s, {sx * 0.517, 0.260, 0}), Vec3{0.040, 0.052, 0.584} * s, p.yaw, 0.006 * s, rose_w)
					for sz in ([2]f32{-1.0, 1.0}) {
						add_box(&m, TP(base, p.yaw, s, {sx * 0.517, 0.260, sz * 0.304}), Vec3{0.020, 0.026, 0.024} * s, p.yaw, heart_w)
					}
				}
			}

			// 5. Retained Both Flanking Courtyard Benches (100% preserved!)
			for bz in ([2]f32{-0.68, 0.68}) {
				add_beveled_box(&m, base + rot_y({0, 0.42 * s, bz * s}, p.yaw), {1.12 * s, 0.062 * s, 0.30 * s}, p.yaw, 0.010 * s, wood_col)
				for lx in ([2]f32{-0.42, 0.42}) {
					bl := base + rot_y({lx * s, 0, bz * s}, p.yaw)
					add_grounded_box(&m, bl, 0.075 * s, 0.24 * s, base.y + 0.40 * s, base.y - 0.18, p.yaw, dark_wood)
				}
				add_box(&m, base + rot_y({0, 0.17 * s, bz * s}, p.yaw), {0.82 * s, 0.052 * s, 0.046 * s}, p.yaw, dark_wood)
			}

			// 6. 48-Sided Glazed Celadon Teapot with 25-Step Spout/Handle & Terminal Spout Lip Torus!
			pot_p := TP(base, p.yaw, s, {-0.180, 0.720, 0.040})
			tpot_prof := [8][2]f32{
				{0.045 * s, 0.00}, {0.088 * s, 0.04 * s}, {0.098 * s, 0.095 * s},
				{0.074 * s, 0.145 * s}, {0.052 * s, 0.165 * s}, {0.058 * s, 0.175 * s},
				{0.032 * s, 0.195 * s}, {0.016 * s, 0.212 * s},
			}
			add_lathe(&m, pot_p, tpot_prof[:], 48, cel_pt, true, true)
			add_arch_torus(&m, pot_p + Vec3{0, 0.095 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.098 * s, 0.003 * s, 48, 10, jad_pt)
			add_arch_torus(&m, pot_p + Vec3{0, 0.174 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.056 * s, 0.003 * s, 48, 10, jad_pt)
			fin_pt := [4][2]f32{{0.013 * s, 0.210 * s}, {0.010 * s, 0.218 * s}, {0.016 * s, 0.227 * s}, {0.010 * s, 0.235 * s}}
			add_lathe(&m, pot_p, fin_pt[:], 24, jad_pt, true, true)

			sp_ctrl := [5]Vec3{
				pot_p + rot_y({0.075 * s, 0.070 * s, 0}, p.yaw),
				pot_p + rot_y({0.105 * s, 0.082 * s, 0}, p.yaw),
				pot_p + rot_y({0.132 * s, 0.102 * s, 0}, p.yaw),
				pot_p + rot_y({0.150 * s, 0.128 * s, 0}, p.yaw),
				pot_p + rot_y({0.165 * s, 0.155 * s, 0}, p.yaw),
			}
			sp_cr := [5]f32{0.022 * s, 0.019 * s, 0.016 * s, 0.013 * s, 0.010 * s}
			sp_sub: [25]Vec3
			sp_sr:  [25]f32
			for j in 0 ..= 24 {
				seg := min(j / 6, 3)
				ft := f32(j - seg * 6) / 6.0
				sp_sub[j] = mesh_catmull_rom(sp_ctrl[max(seg - 1, 0)], sp_ctrl[seg], sp_ctrl[seg + 1], sp_ctrl[min(seg + 2, 4)], ft)
				sp_sr[j]  = lerp_f32(sp_cr[seg], sp_cr[seg + 1], ft)
			}
			add_tube_path(&m, sp_sub[:], sp_sr[:], 16, cel_pt, true)
			{
				sp_t := vec3_norm(sp_sub[24] - sp_sub[23])
				sp_u := vec3_norm(vec3_cross(sp_t, {0, 0, 1}))
				sp_v := vec3_cross(sp_t, sp_u)
				add_arch_torus(&m, sp_sub[24], sp_u, sp_v, 0.009 * s, 0.0015 * s, 24, 8, jad_pt)
			}

			hd_ctrl := [5]Vec3{
				pot_p + rot_y({-0.068 * s, 0.145 * s, 0}, p.yaw),
				pot_p + rot_y({-0.128 * s, 0.145 * s, 0}, p.yaw),
				pot_p + rot_y({-0.150 * s, 0.105 * s, 0}, p.yaw),
				pot_p + rot_y({-0.138 * s, 0.062 * s, 0}, p.yaw),
				pot_p + rot_y({-0.078 * s, 0.045 * s, 0}, p.yaw),
			}
			hd_cr := [5]f32{0.012 * s, 0.011 * s, 0.011 * s, 0.011 * s, 0.012 * s}
			hd_sub: [25]Vec3
			hd_sr:  [25]f32
			for j in 0 ..= 24 {
				seg := min(j / 6, 3)
				ft := f32(j - seg * 6) / 6.0
				hd_sub[j] = mesh_catmull_rom(hd_ctrl[max(seg - 1, 0)], hd_ctrl[seg], hd_ctrl[seg + 1], hd_ctrl[min(seg + 2, 4)], ft)
				hd_sr[j]  = lerp_f32(hd_cr[seg], hd_cr[seg + 1], ft)
			}
			add_tube_path(&m, hd_sub[:], hd_sr[:], 16, cel_pt, true)

			// 7. 32-Sided Blue-and-White Porcelain Teacups (steeping tea + nested pair!)
			cup_prof := [6][2]f32{
				{0.024 * s, 0.00}, {0.048 * s, 0.056 * s},
				{0.049 * s, 0.064 * s}, {0.043 * s, 0.064 * s}, {0.034 * s, 0.030 * s}, {0.020 * s, 0.016 * s},
			}
			// Cup 1 at (0.140, -0.140) filled with amber tea
			{
				cp := TP(base, p.yaw, s, {0.140, 0.720, -0.140})
				add_lathe(&m, cp, cup_prof[:], 32, porc, true, true)
				add_arch_torus(&m, cp + Vec3{0, 0.064 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.046 * s, 0.0032 * s, 32, 8, cobalt_rim)
				for ti in 0 ..< 32 {
					a0 := math.TAU * f32(ti) / 32.0
					a1 := math.TAU * f32((ti + 1) % 32) / 32.0
					z2_emit_tri_flat(&m, cp + Vec3{0, 0.050 * s, 0}, cp + Vec3{0.0391 * s * math.cos(a1), 0.050 * s, 0.0391 * s * math.sin(a1)}, cp + Vec3{0.0391 * s * math.cos(a0), 0.050 * s, 0.0391 * s * math.sin(a0)}, {0, 1, 0}, tea_amber)
				}
			}
			// Cup 2 at (0.060, 0.140) with nested 0.80x porcelain cup seated cleanly inside!
			{
				cp := TP(base, p.yaw, s, {0.060, 0.720, 0.140})
				add_lathe(&m, cp, cup_prof[:], 32, porc, true, true)
				add_arch_torus(&m, cp + Vec3{0, 0.064 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.046 * s, 0.0032 * s, 32, 8, cobalt_rim)
				cp2 := TP(base, p.yaw, s, {0.060, 0.748, 0.140})
				cup_n: [6][2]f32
				for k in 0 ..< 6 { cup_n[k] = {cup_prof[k][0] * 0.80, cup_prof[k][1] * 0.80} }
				add_lathe(&m, cp2, cup_n[:], 32, porc, true, true)
				add_arch_torus(&m, cp2 + Vec3{0, 0.0512 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.0368 * s, 0.0024 * s, 32, 8, cobalt_rim)
			}

			// 8. Woven Wicker Melon-Seed Tray with 30 Orthogonal Basketweave Strands & 27 Phyllotaxis Seeds!
			{
				B_tr := TP(base, p.yaw, s, {-0.425, 0.720, -0.218})
				tr_prof := [6][2]f32{
					{0.088 * s, 0.0}, {0.103 * s, 0.005 * s}, {0.114 * s, 0.023 * s},
					{0.110 * s, 0.028 * s}, {0.104 * s, 0.025 * s}, {0.096 * s, 0.009 * s},
				}
				add_lathe(&m, B_tr, tr_prof[:], 48, hon_bm, true, true)
				add_arch_torus(&m, B_tr + Vec3{0, 0.026 * s, 0}, {1, 0, 0}, {0, 0, 1}, 0.109 * s, 0.003 * s, 48, 8, red_bm)
				for fam in 0 ..< 2 {
					sgn_f := (fam == 0) ? f32(1.0) : f32(-1.0)
					for wi in -7 ..= 7 {
						dd := 0.012 * f32(wi)
						L2 := 0.094 * 0.094 - dd * dd
						if L2 <= 1e-6 { continue }
						LL := math.sqrt(L2)
						w_pts: [25]Vec3
						w_rad: [25]f32
						for j in 0 ..= 24 {
							uu := LL * (f32(j) / 12.0 - 1.0)
							yy := 0.011 + sgn_f * 0.0013 * math.cos(math.PI * (uu / 0.012 + f32(wi)))
							loc := (fam == 0) ? Vec3{uu, yy, dd} : Vec3{dd, yy, uu}
							w_pts[j] = B_tr + rot_y(loc * s, p.yaw)
							w_rad[j] = 0.0011 * s
						}
						add_tube_path(&m, w_pts[:], w_rad[:], 5, ((wi + fam) % 2 == 0) ? hon_bm : red_bm, true)
					}
				}
				seed_dk := Vec4{0.118, 0.086, 0.062, MAT_WOOD}
				seed_lt := Vec4{0.725, 0.562, 0.333, MAT_BAMBOO}
				for si in 0 ..< 27 {
					a := 2.399963 * f32(si)
					rr := 0.077 * math.sqrt((f32(si) + 0.5) / 27.0)
					sc := B_tr + rot_y(Vec3{rr * math.cos(a), 0.016, rr * math.sin(a)} * s, p.yaw)
					z2_emit_ellipsoid(&m, sc, Vec3{0.0042, 0.0026, 0.0090} * s, p.yaw + a, 6, 10, (si % 2 == 0) ? seed_dk : seed_lt)
				}
			}

			// 9. Turned Brass Tabletop Oil Lamp with Amber Oil Pool, Wick & Glowing Emissive Flame!
			{
				L_p := TP(base, p.yaw, s, {0.380, 0.720, 0.0})
				lamp_p := [9][2]f32{
					{0.054 * s, 0.0}, {0.060 * s, 0.009 * s}, {0.038 * s, 0.021 * s},
					{0.026 * s, 0.043 * s}, {0.048 * s, 0.056 * s}, {0.063 * s, 0.076 * s},
					{0.059 * s, 0.082 * s}, {0.052 * s, 0.075 * s}, {0.034 * s, 0.060 * s},
				}
				add_lathe(&m, L_p, lamp_p[:], 32, brass, true, true)
				for oi in 0 ..< 32 {
					a0 := math.TAU * f32(oi) / 32.0
					a1 := math.TAU * f32((oi + 1) % 32) / 32.0
					z2_emit_tri_flat(&m, L_p + Vec3{0, 0.071 * s, 0}, L_p + Vec3{0.046 * s * math.cos(a1), 0.071 * s, 0.046 * s * math.sin(a1)}, L_p + Vec3{0.046 * s * math.cos(a0), 0.071 * s, 0.046 * s * math.sin(a0)}, {0, 1, 0}, tea_amber)
				}
				add_cylinder(&m, L_p + Vec3{0, 0.061 * s, 0}, 0.0038 * s, 0.0038 * s, 0.034 * s, 10, heart_w)
				fl_col := Vec4{1.00, 0.61, 0.16, MAT_EMISSIVE}
				fl_prof := [5][3]f32{
					{0.090, 0.0030, 0.000}, {0.100, 0.0110, 0.000},
					{0.112, 0.0090, 0.002}, {0.125, 0.0050, 0.005}, {0.136, 0.0012, 0.007},
				}
				FN_L :: 16
				fr: [5][FN_L]Vec3
				for ri in 0 ..< 5 {
					yy, rr, xs := fl_prof[ri][0], fl_prof[ri][1], fl_prof[ri][2]
					for ci in 0 ..< FN_L {
						a := math.TAU * f32(ci) / f32(FN_L)
						fr[ri][ci] = L_p + rot_y(Vec3{xs + rr * math.cos(a), yy, rr * math.sin(a)} * s, p.yaw)
					}
				}
				for ri in 0 ..< 4 {
					for ci in 0 ..< FN_L {
						cn := (ci + 1) % FN_L
						am := math.TAU * (f32(ci) + 0.5) / f32(FN_L)
						z2_emit_quad_flat(&m, fr[ri][ci], fr[ri + 1][ci], fr[ri + 1][cn], fr[ri][cn], rot_y({math.cos(am), 0.15, math.sin(am)}, p.yaw), fl_col)
					}
				}
				fl_tip := L_p + rot_y(Vec3{0.008, 0.141, 0} * s, p.yaw)
				for ci in 0 ..< FN_L {
					cn := (ci + 1) % FN_L
					am := math.TAU * (f32(ci) + 0.5) / f32(FN_L)
					z2_emit_tri_flat(&m, fr[4][ci], fl_tip, fr[4][cn], rot_y({math.cos(am), 0.35, math.sin(am)}, p.yaw), fl_col)
				}
			}

			// 10. Pass-5 Singularity Patio Table Micro-Craft: pierced rosewood ruyi spandrels,
			//     folded crimson-and-gold silk runner, vented bamboo dim-sum basket & 3 nested saucers!
			s2_add_patio_table_micro(&m, base, p.yaw, s, rose_w, heart_w, polish_w, hon_bm, red_bm, porc, cobalt_rim)

		case "shop_banner":
			add_cylinder(&m, base + Vec3{0, -0.58, 0}, 0.18 * s, 0.15 * s, 0.58 + 0.24 * s, 12, stone_col)
			add_cylinder(&m, base + Vec3{0, 0.16 * s, 0}, 0.058 * s, 0.042 * s, 3.22 * s, 12, dark_wood)
			add_cylinder(&m, base + Vec3{0, 3.00 * s, 0}, 0.058 * s, 0.058 * s, 0.04 * s, 12, brass)
			add_sphere(&m, base + Vec3{0, 3.40 * s, 0}, 0.068 * s, 6, 10, brass)
			add_cylinder_between(
				&m,
				base + Vec3{0, 3.05 * s, 0},
				base + rot_y({0.88 * s, 3.05 * s, 0}, p.yaw),
				0.030 * s, 0.024 * s, 10, bamboo_col,
			)
			add_sphere(&m, base + rot_y({0.90 * s, 3.05 * s, 0}, p.yaw), 0.034 * s, 5, 8, brass)
			add_cylinder_between(&m, base + Vec3{0, 3.32 * s, 0}, base + rot_y({0.78 * s, 3.07 * s, 0}, p.yaw), 0.009 * s, 0.009 * s, 6, bamboo_col)

		case "fishing_net":
			net_hemp := Vec4{0.62, 0.54, 0.36, MAT_MATTE}
			for sx in ([2]f32{-1.05, 1.05}) {
				fb := base + rot_y({sx * s, 0.0, -0.52 * s}, p.yaw)
				rb := base + rot_y({sx * s, 0.0,  0.52 * s}, p.yaw)
				fb.y = terrain_height(fb.x, fb.z) - 0.45
				rb.y = terrain_height(rb.x, rb.z) - 0.45
				top := base + rot_y({sx * s, 1.78 * s, 0.0}, p.yaw)
				add_cylinder_between(&m, fb, top, 0.044 * s, 0.034 * s, 10, bamboo_col)
				add_cylinder_between(&m, rb, top, 0.044 * s, 0.034 * s, 10, bamboo_col)
			}
			t_l := base + rot_y({-1.15 * s, 1.74 * s, 0.0}, p.yaw)
			t_r := base + rot_y({ 1.15 * s, 1.74 * s, 0.0}, p.yaw)
			add_cylinder_between(&m, t_l, t_r, 0.038 * s, 0.038 * s, 10, bamboo_col)
			// Woven undulating crisscross hemp fishing net (11 vertical x 7 horizontal strands!)
			for i in 0 ..< 11 {
				q: [7]Vec3
				r: [7]f32
				for j in 0 ..< 7 {
					v := f32(j) / 6.0
					d := ((i + j) % 2 == 0) ? f32(0.007) : f32(-0.007)
					q[j] = base + rot_y({(-0.94 + 1.88 * f32(i) / 10.0) * s, (1.702 - 1.422 * v) * s, (-0.44 * v + d) * s}, p.yaw)
					r[j] = 0.007 * s
				}
				add_tube_path(&m, q[:], r[:], 5, net_hemp, true)
			}
			for j in 1 ..< 7 {
				q: [11]Vec3
				r: [11]f32
				for i in 0 ..< 11 {
					v := f32(j) / 6.0
					d := ((i + j) % 2 == 0) ? f32(-0.007) : f32(0.007)
					q[i] = base + rot_y({(-0.94 + 1.88 * f32(i) / 10.0) * s, (1.702 - 1.422 * v) * s, (-0.44 * v + d) * s}, p.yaw)
					r[i] = 0.007 * s
				}
				add_tube_path(&m, q[:], r[:], 5, net_hemp, true)
			}
			for fi in 0 ..< 6 {
				fu := -0.82 + f32(fi) * (1.64 / 5.0)
				add_ellipsoid(&m, base + rot_y({fu * s, 0.28 * s, -0.44 * s}, p.yaw), {0.052 * s, 0.036 * s, 0.036 * s}, p.yaw, 5, 8, wood_col)
			}
		}
	}

	return m
}


// =========================================================================
// 5. WORLD SECRETS LANDMARKS: NORTHERN PASS TOLL GATE, BIXI STELE & SHRINE
// =========================================================================
build_secrets_props_mesh :: proc(secrets: []Secret_Spot) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 320000)
	reserve(&m.indices, 1600000)

	stone_col  := Vec4{0.56, 0.54, 0.48, MAT_COBBLE}
	stone_dark := Vec4{0.40, 0.41, 0.39, MAT_COBBLE}
	stone_trim := Vec4{0.64, 0.62, 0.55, MAT_COBBLE}
	stone_hi   := Vec4{0.71, 0.68, 0.59, MAT_COBBLE}
	moss_col   := Vec4{0.24, 0.42, 0.24, MAT_MATTE}
	wood_col   := Vec4{0.42, 0.28, 0.17, MAT_WOOD}
	dark_wood  := Vec4{0.23, 0.14, 0.09, MAT_WOOD}
	tile_roof  := Vec4{0.19, 0.26, 0.29, MAT_ROOF}
	ridge_trim := Vec4{0.27, 0.38, 0.39, MAT_ROOF}
	paper_col  := Vec4{0.92, 0.87, 0.74, MAT_MATTE}
	edict_yel  := Vec4{0.88, 0.75, 0.38, MAT_MATTE}
	cinnabar   := Vec4{0.68, 0.15, 0.11, MAT_GLAZED}
	cinn_matte := Vec4{0.70, 0.17, 0.12, MAT_MATTE}
	ember_glow := Vec4{1.00, 0.30, 0.14, MAT_EMISSIVE}
	lantern_em := Vec4{1.00, 0.60, 0.19, MAT_EMISSIVE}
	ink_dark   := Vec4{0.14, 0.13, 0.14, MAT_MATTE}
	slate_glz  := Vec4{0.16, 0.17, 0.20, MAT_GLAZED}
	bronze_col := Vec4{0.44, 0.31, 0.16, MAT_GLAZED}
	brass      := Vec4{0.82, 0.64, 0.26, MAT_GLAZED}
	steel_col  := Vec4{0.74, 0.77, 0.82, MAT_GLAZED}
	bamboo_col := Vec4{0.72, 0.58, 0.34, MAT_BAMBOO}
	mineral    := Vec4{0.15, 0.34, 0.31, MAT_MATTE}

	for s in secrets {
		y := terrain_height(s.pos_x, s.pos_z)
		pos := Vec3{s.pos_x, y, s.pos_z}

		switch s.id {
		case "imperial_edict":
			add_decree_post(&m, pos, 1.0, 0.10)

		// Scholar's Overlook Stele: Genuine Sculpted Bixi Tortoise Pedestal (Hexagonal Domed Carapace,
		// 4 Clawed Feet, Fierce Dragon-Turtle Head), Recessed Engraved Tablet & Intertwined Dragon Crown!
		case "overlook_stele":
			yaw: f32 = -0.35
			P :: proc(o, q: Vec3, yaw: f32) -> Vec3 { return o + rot_y(q, yaw) }

			// 1. PR #11 deeply grounded stepped pedestal beneath the Bixi tortoise (-0.58m preserved!)
			add_grounded_box(&m, pos, 1.06, 0.72, pos.y + 0.11, pos.y - 0.58, yaw, stone_dark)
			add_beveled_box(&m, P(pos, {0, 0.13, 0}, yaw), {0.98, 0.05, 0.64}, yaw, 0.012, stone_trim)

			// 2. Genuine Sculpted Bixi (Mythical Stone Tortoise) Pedestal!
			// Smooth domed carapace shell
			add_ellipsoid(&m, P(pos, {0, 0.25, -0.02}, yaw), {0.42, 0.16, 0.28}, yaw, 14, 28, stone_col)
			// 4 sturdy tortoise legs with 3 sculpted fluted claws & knuckle reliefs each (12 claws total!)
			for sx in ([2]f32{-1.0, 1.0}) {
				for sz in ([2]f32{-1.0, 1.0}) {
					add_ellipsoid(&m, P(pos, {sx * 0.315, 0.207, sz * 0.165}, yaw), {0.115, 0.052, 0.098}, yaw, 8, 16, stone_col)
					for ck in -1 ..= 1 {
						k_c := f32(ck)
						xc := sx * 0.315 + k_c * 0.042
						add_ellipsoid(&m, P(pos, {xc, 0.174, sz * 0.245}, yaw), {0.021, 0.019, 0.042}, yaw, 5, 10, stone_trim)
						// Pass-4 Zenith fluted tapered stone claw (24x16 rings) + knuckle relief!
						CL_N :: 24
						CL_S :: 16
						cl_g: [CL_N + 1][CL_S]Vec3
						cl_c: [CL_N + 1]Vec3
						for ci in 0 ..= CL_N {
							t := f32(ci) / f32(CL_N)
							cc := Vec3{xc + 0.009 * k_c * t, 0.181 + 0.010 * math.sin(math.PI * t) - 0.016 * t, sz * (0.237 + 0.069 * t)}
							cl_c[ci] = P(pos, cc, yaw)
							rx := 0.017 * (1.0 - 0.82 * t)
							ry := 0.012 * (1.0 - 0.78 * t)
							for sj in 0 ..< CL_S {
								a := math.TAU * f32(sj) / f32(CL_S)
								fl := 1.0 + 0.065 * math.cos(4.0 * a)
								cl_g[ci][sj] = P(pos, cc + {rx * fl * math.cos(a), ry * fl * math.sin(a), 0}, yaw)
							}
						}
						cl_off := u32(len(m.verts))
						for ci in 0 ..= CL_N {
							c0, c1 := max(ci - 1, 0), min(ci + 1, CL_N)
							vc := (ci >= 18) ? stone_hi : stone_trim
							for sj in 0 ..< CL_S {
								sp, sn := (sj + CL_S - 1) % CL_S, (sj + 1) % CL_S
								dt := cl_g[c1][sj] - cl_g[c0][sj]
								da := cl_g[ci][sn] - cl_g[ci][sp]
								nr := vec3_cross(dt, da)
								out_r := cl_g[ci][sj] - cl_c[ci]
								if mesh_dot(nr, out_r) < 0 { nr = -nr }
								n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : vec3_norm(out_r)
								append(&m.verts, Vertex3D{cl_g[ci][sj], n, vc, {0, 0}})
							}
						}
						for ci in 0 ..< CL_N {
							r0 := cl_off + u32(ci * CL_S)
							r1 := cl_off + u32((ci + 1) * CL_S)
							for sj in 0 ..< CL_S {
								sn := (sj + 1) % CL_S
								ia, ib, ic, id := r0 + u32(sj), r0 + u32(sn), r1 + u32(sn), r1 + u32(sj)
								pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
								if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
									append(&m.indices, ia, ib, ic, ia, ic, id)
								} else {
									append(&m.indices, ia, id, ic, ia, ic, ib)
								}
							}
						}
						cap_n := rot_y({0, 0, sz}, yaw)
						for sj in 0 ..< CL_S {
							sn := (sj + 1) % CL_S
							z2_emit_tri_flat(&m, cl_c[0], cl_g[0][sn], cl_g[0][sj], -cap_n, stone_trim)
							z2_emit_tri_flat(&m, cl_c[CL_N], cl_g[CL_N][sj], cl_g[CL_N][sn], cap_n, stone_hi)
						}
						z2_emit_ellipsoid(&m, P(pos, {xc, 0.199, sz * 0.224}, yaw), {0.020, 0.015, 0.025}, yaw, 10, 16, stone_hi)
					}
				}
			}
			// Pass-3: 12 Individual Beveled 8-Ring Hexagonal Carapace Scutes wrapping the domed shell!
			scute_rings := [8][2]f32{
				{1.00, 0.001}, {0.96, 0.002}, {0.91, 0.006}, {0.85, 0.009},
				{0.78, 0.008}, {0.65, 0.006}, {0.43, 0.008}, {0.21, 0.010},
			}
			scute_cols := [8]Vec4{stone_dark, stone_dark, stone_trim, stone_hi, stone_trim, stone_col, stone_col, stone_trim}
			for j in 0 ..< 12 {
				u0 := math.TAU * f32(j) / 12.0
				v0: f32 = 0.432
				HK :: 36
				s_pos:  [8 * HK + 1]Vec3
				s_ref:  [8 * HK + 1]Vec3
				s_nacc: [8 * HK + 1]Vec3
				s_off := u32(len(m.verts))
				for ri in 0 ..< 8 {
					sc_r, sc_h := scute_rings[ri][0], scute_rings[ri][1]
					for k in 0 ..< HK {
						a := math.TAU * f32(k / 6) / 6.0
						b := a + math.TAU / 6.0
						w := f32(k % 6) / 6.0
						hx := (1.0 - w) * math.cos(a) + w * math.cos(b)
						hy := (1.0 - w) * math.sin(a) + w * math.sin(b)
						u := u0 + 0.249 * sc_r * hx
						v := v0 + 0.307 * sc_r * hy
						d := Vec3{math.cos(v) * math.cos(u), math.sin(v), math.cos(v) * math.sin(u)}
						N := vec3_norm({d.x / 0.42, d.y / 0.16, d.z / 0.28})
						q := Vec3{0.42 * d.x, 0.25 + 0.16 * d.y, -0.02 + 0.28 * d.z} + N * sc_h
						idx_s := ri * HK + k
						s_pos[idx_s] = P(pos, q, yaw)
						s_ref[idx_s] = vec3_norm(rot_y(N, yaw))
						append(&m.verts, Vertex3D{s_pos[idx_s], s_ref[idx_s], scute_cols[ri], {0, 0}})
					}
				}
				// Single domed scute center vertex
				dc := Vec3{math.cos(v0) * math.cos(u0), math.sin(v0), math.cos(v0) * math.sin(u0)}
				Nc := vec3_norm({dc.x / 0.42, dc.y / 0.16, dc.z / 0.28})
				qc := Vec3{0.42 * dc.x, 0.25 + 0.16 * dc.y, -0.02 + 0.28 * dc.z} + Nc * 0.011
				ctr_s := 8 * HK
				s_pos[ctr_s] = P(pos, qc, yaw)
				s_ref[ctr_s] = vec3_norm(rot_y(Nc, yaw))
				append(&m.verts, Vertex3D{s_pos[ctr_s], s_ref[ctr_s], stone_col, {0.5, 0.5}})

				for ri in 0 ..< 7 {
					for k in 0 ..< HK {
						kn := (k + 1) % HK
						ia := ri * HK + k
						ib := ri * HK + kn
						ic := (ri + 1) * HK + kn
						id := (ri + 1) * HK + k
						rn := s_ref[ia] + s_ref[ib] + s_ref[ic]
						c0 := vec3_cross(s_pos[ib] - s_pos[ia], s_pos[ic] - s_pos[ia])
						if mesh_dot(c0, c0) > 1e-18 {
							if mesh_dot(c0, rn) >= 0 {
								append(&m.indices, s_off + u32(ia), s_off + u32(ib), s_off + u32(ic))
								s_nacc[ia] += c0; s_nacc[ib] += c0; s_nacc[ic] += c0
							} else {
								append(&m.indices, s_off + u32(ia), s_off + u32(ic), s_off + u32(ib))
								s_nacc[ia] -= c0; s_nacc[ib] -= c0; s_nacc[ic] -= c0
							}
						}
						c1 := vec3_cross(s_pos[ic] - s_pos[ia], s_pos[id] - s_pos[ia])
						if mesh_dot(c1, c1) > 1e-18 {
							if mesh_dot(c1, s_ref[ia] + s_ref[ic] + s_ref[id]) >= 0 {
								append(&m.indices, s_off + u32(ia), s_off + u32(ic), s_off + u32(id))
								s_nacc[ia] += c1; s_nacc[ic] += c1; s_nacc[id] += c1
							} else {
								append(&m.indices, s_off + u32(ia), s_off + u32(id), s_off + u32(ic))
								s_nacc[ia] -= c1; s_nacc[ic] -= c1; s_nacc[id] -= c1
							}
						}
					}
				}
				for k in 0 ..< HK {
					kn := (k + 1) % HK
					ia := 7 * HK + k
					ib := 7 * HK + kn
					c0 := vec3_cross(s_pos[ia] - s_pos[ctr_s], s_pos[ib] - s_pos[ctr_s])
					if mesh_dot(c0, c0) > 1e-18 {
						if mesh_dot(c0, s_ref[ctr_s]) >= 0 {
							append(&m.indices, s_off + u32(ctr_s), s_off + u32(ia), s_off + u32(ib))
							s_nacc[ctr_s] += c0; s_nacc[ia] += c0; s_nacc[ib] += c0
						} else {
							append(&m.indices, s_off + u32(ctr_s), s_off + u32(ib), s_off + u32(ia))
							s_nacc[ctr_s] -= c0; s_nacc[ia] -= c0; s_nacc[ib] -= c0
						}
					}
				}
				for vi in 0 ..= ctr_s {
					if mesh_dot(s_nacc[vi], s_nacc[vi]) > 1e-18 {
						m.verts[s_off + u32(vi)].normal = vec3_norm(s_nacc[vi])
					}
				}
			}
			// Carapace lower rim lip skirt
			rim_pts: [25]Vec3
			rim_rad: [25]f32
			for ri in 0 ..= 24 {
				a := math.TAU * f32(ri) / 24.0
				rim_pts[ri] = P(pos, {math.cos(a) * 0.42, 0.22, -0.02 + math.sin(a) * 0.28}, yaw)
				rim_rad[ri] = 0.022
			}
			add_tube_path(&m, rim_pts[:], rim_rad[:], 6, stone_trim, false)
			// Sculpted Bixi dragon-turtle neck, head, flared snout, brow crests & dark sunken eyes!
			add_ellipsoid(&m, P(pos, {0, 0.253, 0.215}, yaw), {0.105, 0.085, 0.110}, yaw, 10, 20, stone_col)
			add_ellipsoid(&m, P(pos, {0, 0.300, 0.290}, yaw), {0.115, 0.092, 0.085}, yaw, 12, 24, stone_trim)
			add_ellipsoid(&m, P(pos, {0, 0.278, 0.342}, yaw), {0.084, 0.038, 0.035}, yaw, 8, 16, stone_col)
			for sx in ([2]f32{-1.0, 1.0}) {
				add_ellipsoid(&m, P(pos, {sx * 0.068, 0.325, 0.340}, yaw), {0.020, 0.016, 0.017}, yaw, 6, 12, stone_dark)
				add_ellipsoid(&m, P(pos, {sx * 0.061, 0.345, 0.325}, yaw), {0.041, 0.014, 0.024}, yaw, 6, 12, stone_hi)
				// Pass-3 Primary & secondary curling Bixi dragon-turtle whiskers
				w1_pts: [25]Vec3
				w1_rad: [25]f32
				for wi in 0 ..= 24 {
					t := f32(wi) / 24.0
					w1_pts[wi] = P(pos, cubic_bezier({sx * 0.064, 0.286, 0.354}, {sx * 0.112, 0.267, 0.381}, {sx * 0.177, 0.286, 0.327}, {sx * 0.156, 0.326, 0.291}, t), yaw)
					w1_rad[wi] = 0.0068 - 0.0048 * t
				}
				add_tube_path(&m, w1_pts[:], w1_rad[:], 10, stone_trim, true)
				w2_pts: [17]Vec3
				w2_rad: [17]f32
				for wi in 0 ..= 16 {
					t := f32(wi) / 16.0
					w2_pts[wi] = P(pos, cubic_bezier({sx * 0.075, 0.275, 0.344}, {sx * 0.112, 0.245, 0.352}, {sx * 0.152, 0.246, 0.313}, {sx * 0.164, 0.273, 0.285}, t), yaw)
					w2_rad[wi] = 0.0048 - 0.0030 * t
				}
				add_tube_path(&m, w2_pts[:], w2_rad[:], 8, stone_col, true)
			}
			// 5-frond sculpted dorsal dragon-turtle head crest + Pass-4 paired longitudinal dorsal ridges!
			for ck in -2 ..= 2 {
				cx := 0.023 * f32(ck)
				ff := 1.0 - 0.18 * abs(f32(ck))
				cp0 := Vec3{cx, 0.365, 0.319}
				cp1 := Vec3{cx, 0.392, 0.299}
				cp2 := Vec3{1.2 * cx, 0.388 + 0.036 * ff, 0.257}
				cp3 := Vec3{1.35 * cx, 0.376 + 0.031 * ff, 0.224}
				cr_pts: [17]Vec3
				cr_rad: [17]f32
				for ci in 0 ..= 16 {
					t := f32(ci) / 16.0
					cr_pts[ci] = P(pos, cubic_bezier(cp0, cp1, cp2, cp3, t), yaw)
					cr_rad[ci] = 0.010 * ff * (1.0 - 0.75 * t)
				}
				add_tube_path(&m, cr_pts[:], cr_rad[:], 8, (abs(ck) % 2 == 0) ? stone_hi : stone_trim, true)
				for sr in ([2]f32{-1.0, 1.0}) {
					rg_pts: [33]Vec3
					rg_rad: [33]f32
					for ri in 0 ..= 32 {
						t := f32(ri) / 32.0
						R_f := 0.010 * ff * (1.0 - 0.75 * t)
						rg_pts[ri] = P(pos, cubic_bezier(cp0, cp1, cp2, cp3, t) + {sr * 0.58 * R_f, 0.72 * R_f, 0.28 * R_f}, yaw)
						rg_rad[ri] = 0.0031 * ff * (1.0 - 0.72 * t)
					}
					add_tube_path(&m, rg_pts[:], rg_rad[:], 10, stone_hi, true)
				}
			}

			// 3. Carved saddle base + beveled upright stone tablet + recessed engraved inscription panel + Pass-4 gilded rails & rosettes!
			add_beveled_box(&m, P(pos, {0, 0.42, -0.02}, yaw), {0.80, 0.10, 0.34}, yaw, 0.016, stone_dark)
			add_beveled_box(&m, P(pos, {0, 1.18, -0.02}, yaw), {0.72, 1.48, 0.23}, yaw, 0.020, stone_col)
			add_box(&m, P(pos, {0, 1.20, 0.095}, yaw), {0.52, 1.18, 0.018}, yaw, stone_dark)
			for sv in ([2]f32{-0.60, 0.60}) {
				add_beveled_box(&m, P(pos, {0, 1.20 + sv, 0.106}, yaw), {0.62, 0.065, 0.042}, yaw, 0.010, stone_trim)
			}
			for su in ([2]f32{-0.28, 0.28}) {
				add_beveled_box(&m, P(pos, {su, 1.20, 0.106}, yaw), {0.065, 1.26, 0.042}, yaw, 0.010, stone_trim)
			}
			{
				gilt_st  := Vec4{0.96, 0.705, 0.235, MAT_GLAZED}
				amber_st := Vec4{0.78, 0.445, 0.115, MAT_GLAZED}
				for sx in ([2]f32{-0.267, 0.267}) {
					add_box(&m, P(pos, {sx, 1.20, 0.128}, yaw), {0.004, 1.158, 0.003}, yaw, gilt_st)
				}
				for sy in ([2]f32{-0.581, 0.581}) {
					add_box(&m, P(pos, {0, 1.20 + sy, 0.128}, yaw), {0.538, 0.004, 0.003}, yaw, gilt_st)
				}
				for sx in ([2]f32{-1.0, 1.0}) {
					for sy in ([2]f32{-1.0, 1.0}) {
						Or := Vec3{sx * 0.280, 1.20 + sy * 0.600, 0.128}
						for pj in 0 ..< 8 {
							pa := math.TAU * f32(pj) / 8.0
							z2_emit_ellipsoid(&m, P(pos, Or + {0.011 * math.cos(pa), 0.011 * math.sin(pa), 0.001}, yaw), {0.0045, 0.0045, 0.0025}, yaw, 6, 10, amber_st)
						}
						z2_emit_ellipsoid(&m, P(pos, Or + {0, 0, 0.002}, yaw), {0.007, 0.007, 0.003}, yaw, 8, 12, gilt_st)
					}
				}
			}
			for ci in -2 ..= 2 {
				cx := f32(ci) * 0.095
				for ri in 0 ..< 5 {
					ry := 1.64 - f32(ri) * 0.195
					add_box(&m, P(pos, {cx, ry, 0.108}, yaw), {0.052, 0.016, 0.012}, yaw, stone_hi)
					add_box(&m, P(pos, {cx, ry - 0.025, 0.108}, yaw), {0.016, 0.062, 0.012}, yaw, stone_hi)
				}
			}
			add_box(&m, P(pos, {0.16, 0.72, 0.109}, yaw), {0.065, 0.065, 0.012}, yaw, cinn_matte)

			// 4. Pass-3 Twin Entwined Sculpted Arch Dragons Crown (Chishou) + Twin Stone Offering Cups!
			add_beveled_box(&m, P(pos, {0, 1.93, -0.02}, yaw), {0.78, 0.08, 0.28}, yaw, 0.016, stone_trim)
			add_ellipsoid(&m, P(pos, {0, 1.98, -0.02}, yaw), {0.36, 0.18, 0.135}, yaw, 12, 24, stone_col)
			for sx in ([2]f32{-1.0, 1.0}) {
				dr_pts: [65]Vec3
				dr_rad: [65]f32
				for di in 0 ..= 64 {
					t := f32(di) / 64.0
					a := math.PI * t
					x := sx * (0.303 - 0.606 * t)
					yy := 1.968 + 0.143 * math.sin(a) + sx * 0.024 * math.sin(3.0 * a)
					zz := 0.084 + 0.024 * math.sin(a) + sx * 0.023 * math.cos(4.0 * a)
					dr_pts[di] = P(pos, {x, yy, zz}, yaw)
					dr_rad[di] = 0.010 + 0.008 * math.sin(a) + 0.004 * t
				}
				add_tube_path(&m, dr_pts[:], dr_rad[:], 12, (sx < 0) ? stone_trim : stone_hi, true)
				e_hd := Vec3{-sx * 0.303, 1.968, 0.084 + sx * 0.023}
				add_ellipsoid(&m, P(pos, e_hd, yaw), {0.036, 0.025, 0.025}, yaw, 8, 16, stone_trim)
				add_ellipsoid(&m, P(pos, e_hd + {-sx * 0.024, -0.007, 0.009}, yaw), {0.022, 0.013, 0.016}, yaw, 6, 12, stone_col)
				add_ellipsoid(&m, P(pos, e_hd + {-sx * 0.009, 0.006, 0.022}, yaw), {0.006, 0.005, 0.004}, yaw, 5, 10, stone_dark)
				hn_pts: [13]Vec3
				hn_rad: [13]f32
				for hi in 0 ..= 12 {
					t := f32(hi) / 12.0
					hn_pts[hi] = P(pos, cubic_bezier(e_hd + {sx * 0.009, 0.014, 0}, e_hd + {sx * 0.015, 0.037, 0}, e_hd + {sx * 0.035, 0.043, -0.006}, e_hd + {sx * 0.046, 0.047, -0.010}, t), yaw)
					hn_rad[hi] = 0.006 - 0.004 * t
				}
				add_tube_path(&m, hn_pts[:], hn_rad[:], 8, stone_hi, true)

				// Twin carved stone incense offering cups on front corners of pedestal
				cup_o := Vec3{sx * 0.166, 0, 0.264}
				cup_r := [9][2]f32{
					{0.022, 0.151}, {0.025, 0.156}, {0.020, 0.161}, {0.024, 0.169},
					{0.032, 0.184}, {0.033, 0.189}, {0.028, 0.192}, {0.025, 0.187}, {0.018, 0.174},
				}
				cup_c := [9]Vec4{stone_dark, stone_trim, stone_col, stone_col, stone_trim, stone_hi, stone_hi, stone_dark, stone_dark}
				CN :: 20
				for k in 0 ..< 8 {
					r0, y0 := cup_r[k][0], cup_r[k][1]
					r1, y1 := cup_r[k + 1][0], cup_r[k + 1][1]
					dr, dy := r1 - r0, y1 - y0
					for ci in 0 ..< CN {
						a0 := math.TAU * f32(ci) / f32(CN)
						a1 := math.TAU * f32((ci + 1) % CN) / f32(CN)
						am := 0.5 * (a0 + a1)
						p00 := P(pos, cup_o + {r0 * math.cos(a0), y0, r0 * math.sin(a0)}, yaw)
						p01 := P(pos, cup_o + {r0 * math.cos(a1), y0, r0 * math.sin(a1)}, yaw)
						p11 := P(pos, cup_o + {r1 * math.cos(a1), y1, r1 * math.sin(a1)}, yaw)
						p10 := P(pos, cup_o + {r1 * math.cos(a0), y1, r1 * math.sin(a0)}, yaw)
						add_arch_quad(&m, p00, p10, p11, p01, vec3_norm(rot_y({dy * math.cos(am), -dr, dy * math.sin(am)}, yaw)), cup_c[k])
					}
				}
				bc_p := P(pos, cup_o + {0, 0.151, 0}, yaw)
				ac_p := P(pos, cup_o + {0, 0.174, 0}, yaw)
				for ci in 0 ..< CN {
					a0 := math.TAU * f32(ci) / f32(CN)
					a1 := math.TAU * f32((ci + 1) % CN) / f32(CN)
					add_arch_tri(&m, bc_p, P(pos, cup_o + {0.022 * math.cos(a0), 0.151, 0.022 * math.sin(a0)}, yaw), P(pos, cup_o + {0.022 * math.cos(a1), 0.151, 0.022 * math.sin(a1)}, yaw), {0, -1, 0}, stone_dark)
					add_arch_tri(&m, ac_p, P(pos, cup_o + {0.018 * math.cos(a1), 0.174, 0.018 * math.sin(a1)}, yaw), P(pos, cup_o + {0.018 * math.cos(a0), 0.174, 0.018 * math.sin(a0)}, yaw), {0, 1, 0}, stone_dark)
				}
			}
			add_ellipsoid(&m, P(pos, {-0.28, 0.44, 0.18}, yaw), {0.16, 0.048, 0.12}, yaw, 4, 8, moss_col)
			add_ellipsoid(&m, P(pos, { 0.26, 0.42, -0.18}, yaw), {0.15, 0.044, 0.11}, yaw, 4, 8, moss_col)

		// Abandoned Scholar's Inkstone (exact -0.86m grounded stone column preserved!)
		case "spring_inkstone":
			add_cylinder(&m, pos + Vec3{0, -0.86, 0}, 0.56, 0.44, 1.24, 18, stone_col)
			add_cylinder(&m, pos + Vec3{0, 0.34, 0}, 0.47, 0.45, 0.05, 18, stone_trim)
			add_beveled_box(&m, pos + Vec3{0, 0.41, 0}, {0.42, 0.068, 0.56}, 0.22, 0.010, slate_glz)
			add_beveled_box(&m, pos + rot_y({-0.17, 0.455, 0}, 0.22), {0.06, 0.036, 0.52}, 0.22, 0.008, slate_glz)
			add_beveled_box(&m, pos + rot_y({ 0.17, 0.455, 0}, 0.22), {0.06, 0.036, 0.52}, 0.22, 0.008, slate_glz)
			add_beveled_box(&m, pos + rot_y({0, 0.455, -0.23}, 0.22), {0.38, 0.036, 0.06}, 0.22, 0.008, slate_glz)
			add_box(&m, pos + rot_y({0, 0.448, 0.10}, 0.22), {0.24, 0.016, 0.22}, 0.22, {0.04, 0.05, 0.07, MAT_GLAZED})
			add_cylinder_between(&m, pos + Vec3{-0.14, 0.48, -0.24}, pos + Vec3{0.26, 0.485, 0.10}, 0.018, 0.015, 10, bamboo_col)
			add_cylinder_between(&m, pos + Vec3{-0.14, 0.48, -0.24}, pos + Vec3{-0.22, 0.478, -0.31}, 0.022, 0.004, 10, ink_dark)

		// Smuggler's Hidden Tea Cache: deeply grounded stepped mossy riverbank masonry pad
		// + level iron-strapped cedar chest, bamboo-wrapped Pu'er cakes & brass hasp!
		case "bridge_cache":
			s2_add_grounded_bridge_cache(&m, pos, stone_dark, stone_col, stone_trim, wood_col, dark_wood, slate_glz, bamboo_col, paper_col, brass, cinnabar)

		// Mossy Wayside Tudigong Shrine: Chiseled Ashlar Pedestal, Sculpted Seated Earth Deity (Tudigong),
		// Curved Miniature 3D-Tiled Roof & Museum Bronze Tripod Incense Cauldron (Ding) with Glowing Sticks!
		case "wayfarer_shrine":
			yaw: f32 = 0.65
			P :: proc(o, q: Vec3, yaw: f32) -> Vec3 { return o + rot_y(q, yaw) }

			// 1. PR #11 deeply grounded chiseled stone altar pedestal (-0.58m preserved!)
			add_grounded_box(&m, pos, 1.00, 0.80, pos.y + 0.52, pos.y - 0.58, yaw, stone_dark)
			add_chiseled_stone_block(&m, P(pos, {0, 0.58, 0}, yaw), {1.02, 0.12, 0.82}, yaw, stone_trim, true)

			// 2. Recessed carved stone shrine sanctuary housing a sculpted seated bearded Earth Deity (Tudigong)!
			add_beveled_box(&m, P(pos, {0, 0.94, -0.18}, yaw), {0.74, 0.62, 0.18}, yaw, 0.014, stone_col)
			for sx in ([2]f32{-0.30, 0.30}) {
				add_beveled_box(&m, P(pos, {sx, 0.94, 0.03}, yaw), {0.15, 0.62, 0.50}, yaw, 0.014, stone_col)
			}
			add_beveled_box(&m, P(pos, {0, 1.24, 0.0}, yaw), {0.84, 0.09, 0.62}, yaw, 0.014, stone_trim)
			// Sculpted seated Earth Deity (Tudigong): draped scholar robe, twin seated knees, hands, head, flowing beard & official winged cap!
			robe_prof := [6][2]f32{{0.145, 0.64}, {0.155, 0.70}, {0.132, 0.78}, {0.108, 0.86}, {0.078, 0.92}, {0.042, 0.955}}
			add_lathe(&m, P(pos, {0, 0, -0.02}, yaw), robe_prof[:], 24, stone_trim, true, true)
			for sx in ([2]f32{-1.0, 1.0}) {
				add_ellipsoid(&m, P(pos, {sx * 0.081, 0.711, 0.056}, yaw), {0.069, 0.061, 0.062}, yaw, 8, 16, stone_trim)
				add_ellipsoid(&m, P(pos, {sx * 0.095, 0.835, 0.042}, yaw), {0.042, 0.048, 0.045}, yaw, 6, 12, stone_col)
			}
			add_ellipsoid(&m, P(pos, {0, 0.99, -0.01}, yaw), {0.082, 0.090, 0.078}, yaw, 10, 20, stone_hi)
			add_ellipsoid(&m, P(pos, {0, 0.91, 0.06}, yaw), {0.056, 0.078, 0.034}, yaw, 8, 16, stone_hi)
			add_beveled_box(&m, P(pos, {0, 1.07, -0.01}, yaw), {0.20, 0.048, 0.14}, yaw, 0.010, stone_dark)
			// Winged scholar-official hat fins
			for sx in ([2]f32{-1.0, 1.0}) {
				add_beveled_box(&m, P(pos, {sx * 0.125, 1.065, -0.02}, yaw), {0.085, 0.024, 0.042}, yaw, 0.004, stone_dark)
			}

			// 3. Curved miniature 3D-tiled shrine roof via add_arch_tiled_roof_panel (8 cols + dishui!)
			for side in ([2]f32{-1.0, 1.0}) {
				e0 := P(pos, {-0.58, 1.24, side * 0.48}, yaw)
				e1 := P(pos, { 0.58, 1.24, side * 0.48}, yaw)
				r0 := P(pos, {-0.54, 1.62, 0.0}, yaw)
				r1 := P(pos, { 0.54, 1.62, 0.0}, yaw)
				add_arch_tiled_roof_panel(&m, e0, e1, r1, r0, 0.055, 8, tile_roof, ridge_trim, ridge_trim)
			}
			for sx in ([2]f32{-0.52, 0.52}) {
				add_sphere(&m, P(pos, {sx, 1.67, 0}, yaw), 0.044, 6, 12, ridge_trim)
			}

			// 4. Museum Bronze Tripod Incense Cauldron (Ding) with 3 curved feet, open profiled bronze lip,
			//    twin 17-station looped upright handles, ash bed & 3 glowing incense sticks!
			censer := P(pos, {0, 0.64, 0.22}, yaw)
			for fi in 0 ..< 3 {
				fa := yaw + f32(fi) * (math.TAU / 3.0) + 0.52
				foot := censer + Vec3{math.cos(fa) * 0.088, 0.0, math.sin(fa) * 0.088}
				hip  := censer + Vec3{math.cos(fa) * 0.068, 0.062, math.sin(fa) * 0.068}
				add_cylinder_between(&m, foot, hip, 0.022, 0.017, 12, bronze_col, true)
			}
			ding_prof := [9][2]f32{
				{0.052, 0.035}, {0.102, 0.055}, {0.132, 0.098}, {0.134, 0.135},
				{0.120, 0.152}, {0.144, 0.168}, {0.138, 0.180}, {0.114, 0.178}, {0.108, 0.135},
			}
			add_lathe(&m, censer, ding_prof[:], 28, bronze_col, true, false)
			// Open profiled brass lip collar around hollow cauldron mouth (no solid plug!)
			lip_ding := [4][2]f32{{0.144, 0.166}, {0.146, 0.178}, {0.115, 0.178}, {0.114, 0.166}}
			add_lathe(&m, censer, lip_ding[:], 28, brass, false, false)
			for hs in ([2]f32{-1.0, 1.0}) {
				h_pts: [17]Vec3
				h_r: [17]f32
				for hi in 0 ..< 17 {
					a := math.TAU * f32(hi) / 16.0
					h_pts[hi] = censer + rot_y({hs * (0.148 + 0.032 * math.cos(a)), 0.168 + 0.036 * math.sin(a), 0}, yaw)
					h_r[hi] = 0.0095
				}
				add_tube_path(&m, h_pts[:], h_r[:], 8, brass, false)
			}
			add_cylinder(&m, censer + Vec3{0, 0.142, 0}, 0.106, 0.108, 0.022, 24, {0.36, 0.34, 0.32, MAT_MATTE})
			// Pass-4 Zenith: Sculpted ash mound ellipsoid in Ding cauldron + front miniature stone offering altar
			// with twin carved bowls brimming with crimson persimmons & golden tangerines!
			z2_emit_ellipsoid(&m, censer + Vec3{0, 0.150, 0}, {0.103, 0.026, 0.103}, yaw, 20, 40, {0.43, 0.405, 0.365, MAT_MATTE})
			{
				add_beveled_box(&m, P(pos, {0, 0.680, 0.375}, yaw), {0.304, 0.024, 0.066}, yaw, 0.004, stone_trim)
				for sx in ([2]f32{-1.0, 1.0}) {
					add_beveled_box(&m, P(pos, {sx * 0.121, 0.654, 0.375}, yaw), {0.030, 0.032, 0.044}, yaw, 0.004, stone_dark)
				}
				add_beveled_box(&m, P(pos, {0, 0.661, 0.396}, yaw), {0.228, 0.018, 0.012}, yaw, 0.002, stone_col)
				for bi in -5 ..= 5 {
					z2_emit_ellipsoid(&m, P(pos, {0.019 * f32(bi), 0.661, 0.402}, yaw), {0.006, 0.006, 0.0025}, yaw, 6, 10, stone_hi)
				}
				bowl_p := [8][2]f32{
					{0.012, 0.000}, {0.015, 0.003}, {0.014, 0.006}, {0.024, 0.013},
					{0.027, 0.020}, {0.025, 0.022}, {0.022, 0.019}, {0.010, 0.010},
				}
				for sx in ([2]f32{-1.0, 1.0}) {
					Ob := Vec3{sx * 0.097, 0.691, 0.375}
					add_lathe(&m, P(pos, Ob, yaw), bowl_p[:], 32, stone_hi, true, true)
					fcol := (sx < 0) ? Vec4{0.82, 0.185, 0.075, MAT_MATTE} : Vec4{0.94, 0.535, 0.095, MAT_MATTE}
					for fj in 0 ..< 3 {
						fa := math.TAU * f32(fj) / 3.0
						z2_emit_ellipsoid(&m, P(pos, Ob + {0.010 * math.cos(fa), 0.022, 0.010 * math.sin(fa)}, yaw), {0.0095, 0.010, 0.0095}, yaw + fa, 10, 16, fcol)
					}
				}
			}
			for i in -1 ..= 1 {
				st_orig := censer + Vec3{0, 0.155, 0} + rot_y({f32(i) * 0.018, 0, 0}, yaw)
				tilt := Vec3{f32(i) * 0.045, 0.28, 0.02 * f32(abs(i))}
				stick_top := censer + Vec3{0, 0.155, 0} + rot_y(tilt, yaw)
				add_cylinder_between(&m, st_orig, stick_top, 0.007, 0.006, 8, {0.52, 0.22, 0.11, MAT_WOOD})
				d_st := vec3_norm(stick_top - st_orig)
				add_cylinder_between(&m, stick_top - d_st * 0.014, stick_top + d_st * 0.003, 0.0065, 0.0055, 10, {1.0, 0.19, 0.045, MAT_EMISSIVE}, true)
				add_sphere(&m, stick_top + d_st * 0.004, 0.006, 5, 10, ember_glow)
			}

			// 5. Pass-3 Wayside Tudigong Shrine Craft: Fluted Couplet Pillars with 3D Gold Brushwork ("山高"/"水長"),
			//    Sculpted Tudigong Face/Beard/Gold Sycee/Dragon Staff, Glowing Red Candle Stubs & Upturned Eave Rails!
			{
				wax_red  := Vec4{0.76, 0.075, 0.045, MAT_MATTE}
				flm_em   := Vec4{1.00, 0.19, 0.045, MAT_EMISSIVE}
				gold_sh  := Vec4{0.96, 0.73, 0.22, MAT_GLAZED}
				sh_ink   := Vec4{0.105, 0.155, 0.175, MAT_ROOF}
				sh_slate := Vec4{0.185, 0.265, 0.285, MAT_ROOF}

				pil_prof := [10][2]f32{
					{0.074, 0.638}, {0.074, 0.661}, {0.064, 0.671}, {0.069, 0.683}, {0.056, 0.697},
					{0.053, 0.715}, {0.053, 1.120}, {0.061, 1.139}, {0.074, 1.150}, {0.074, 1.198},
				}
				emit_glyph_poly :: proc(m: ^Mesh_Data, pos: Vec3, yaw: f32, orig: Vec3, coords: [][2]f32, col: Vec4) {
					n := len(coords)
					if n < 2 { return }
					for i in 0 ..< n - 1 {
						p0 := pos + rot_y(orig + {0.009 * coords[i][0], 0.014 * coords[i][1], 0}, yaw)
						p1 := pos + rot_y(orig + {0.009 * coords[i + 1][0], 0.014 * coords[i + 1][1], 0}, yaw)
						r1 := (i == n - 2) ? f32(0.0015) : f32(0.0024)
						add_cylinder_between(m, p0, p1, 0.0024, r1, 6, col, true)
					}
				}

				for sx in ([2]f32{-1.0, 1.0}) {
					px_s := 0.300 * sx
					// Half-engaged carved sanctuary pillar + 4 collar beads + 8 front flutes
					add_lathe(&m, P(pos, {px_s, 0, 0.277}, yaw), pil_prof[:], 24, stone_trim, true, true)
					for cy in ([4]f32{0.690, 0.710, 1.123, 1.145}) {
						cb := [3][2]f32{{0.054, cy - 0.005}, {0.063, cy}, {0.054, cy + 0.005}}
						add_lathe(&m, P(pos, {px_s, 0, 0.277}, yaw), cb[:], 24, stone_hi, true, true)
					}
					for j in 0 ..< 8 {
						a := -1.19 + 0.34 * f32(j)
						fx := px_s + 0.052 * math.sin(a)
						fz := 0.277 + 0.052 * math.cos(a)
						add_cylinder_between(&m, P(pos, {fx, 0.718, fz}, yaw), P(pos, {fx, 1.117, fz}, yaw), 0.0038, 0.0038, 6, stone_dark, true)
					}
					// Vermilion couplet board + gold rails + 3D gold calligraphy ("山高" / "水長")
					add_beveled_box(&m, P(pos, {px_s, 0.918, 0.336}, yaw), {0.092, 0.398, 0.018}, yaw, 0.004, cinnabar)
					for rx in ([2]f32{-0.040, 0.040}) {
						add_box(&m, P(pos, {px_s + rx, 0.918, 0.346}, yaw), {0.003, 0.382, 0.003}, yaw, gold_sh)
					}
					g_top := Vec3{px_s, 1.006, 0.348}
					g_bot := Vec3{px_s, 0.832, 0.348}
					if sx < 0 {
						// 山 (Shan)
						s1 := [2][2]f32{{0, 4}, {0, -3}}
						s2 := [4][2]f32{{-3, 2}, {-3, -3}, {3, -3}, {3, 2}}
						emit_glyph_poly(&m, pos, yaw, g_top, s1[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_top, s2[:], gold_sh)
						// 高 (Gao)
						g1 := [2][2]f32{{0, 4}, {0, 3}}
						g2 := [2][2]f32{{-3, 3}, {3, 3}}
						g3 := [5][2]f32{{-2, 2}, {2, 2}, {2, 0}, {-2, 0}, {-2, 2}}
						g4 := [4][2]f32{{-3, -4}, {-3, -1}, {3, -1}, {3, -4}}
						g5 := [5][2]f32{{-1, -2}, {1, -2}, {1, -3}, {-1, -3}, {-1, -2}}
						emit_glyph_poly(&m, pos, yaw, g_bot, g1[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, g2[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, g3[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, g4[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, g5[:], gold_sh)
					} else {
						// 水 (Shui)
						w1 := [3][2]f32{{0, 4}, {0, -4}, {-1, -3}}
						w2 := [3][2]f32{{-3, 1}, {-1, 1}, {-3, -2}}
						w3 := [3][2]f32{{3, 3}, {1, 1}, {3, -2}}
						emit_glyph_poly(&m, pos, yaw, g_top, w1[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_top, w2[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_top, w3[:], gold_sh)
						// 長 (Chang)
						c1 := [3][2]f32{{-2, 4}, {-2, -4}, {1, -3}}
						c2 := [2][2]f32{{-2, 4}, {2, 4}}
						c3 := [2][2]f32{{-2, 2}, {2, 2}}
						c4 := [2][2]f32{{-2, 1}, {2, 1}}
						c5 := [2][2]f32{{-3, 0}, {3, 0}}
						c6 := [3][2]f32{{0, 0}, {1, -2}, {3, -4}}
						c7 := [2][2]f32{{3, -1}, {1, -2}}
						emit_glyph_poly(&m, pos, yaw, g_bot, c1[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c2[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c3[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c4[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c5[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c6[:], gold_sh)
						emit_glyph_poly(&m, pos, yaw, g_bot, c7[:], gold_sh)
					}

					// Glowing Red Wax Candle Stubs in Bronze Holders flanking the Ding Censer!
					cx_c := 0.202 * sx
					cz_c: f32 = 0.323
					ch_c := 0.754 + 0.009 * sx
					h_prof := [5][2]f32{{0.035, 0.639}, {0.039, 0.646}, {0.036, 0.653}, {0.028, 0.658}, {0.030, 0.666}}
					add_lathe(&m, P(pos, {cx_c, 0, cz_c}, yaw), h_prof[:], 20, bronze_col, true, true)
					w_prof := [6][2]f32{{0.023, 0.663}, {0.026, 0.673}, {0.025, ch_c - 0.009}, {0.024, ch_c}, {0.016, ch_c + 0.002}, {0.010, ch_c - 0.004}}
					add_lathe(&m, P(pos, {cx_c, 0, cz_c}, yaw), w_prof[:], 24, wax_red, true, true)
					for j in 0 ..< 3 {
						a := -0.85 + 0.85 * f32(j)
						add_ellipsoid(&m, P(pos, {cx_c + 0.024 * math.sin(a), ch_c - 0.014, cz_c + 0.024 * math.cos(a)}, yaw), {0.004, 0.014 + 0.003 * f32(j), 0.004}, yaw, 5, 8, wax_red)
					}
					add_cylinder_between(&m, P(pos, {cx_c, ch_c - 0.005, cz_c}, yaw), P(pos, {cx_c + 0.001, ch_c + 0.014, cz_c}, yaw), 0.002, 0.0015, 6, ink_dark, true)
					add_ellipsoid(&m, P(pos, {cx_c, ch_c + 0.024, cz_c}, yaw), {0.009, 0.019, 0.008}, yaw, 7, 12, flm_em)
					add_ellipsoid(&m, P(pos, {cx_c, ch_c + 0.019, cz_c + 0.005}, yaw), {0.005, 0.011, 0.004}, yaw, 5, 10, lantern_em)

					// Tudigong eye, arched eyebrow & gold sycee horn
					add_ellipsoid(&m, P(pos, {sx * 0.031, 1.003, 0.061}, yaw), {0.010, 0.0035, 0.005}, yaw, 5, 10, stone_dark)
					eb_p := [3]Vec3{P(pos, {sx * 0.009, 1.015, 0.068}, yaw), P(pos, {sx * 0.031, 1.022, 0.062}, yaw), P(pos, {sx * 0.057, 1.016, 0.046}, yaw)}
					eb_r := [3]f32{0.004, 0.006, 0.002}
					add_tube_path(&m, eb_p[:], eb_r[:], 8, stone_hi, true)
					add_cylinder_between(&m, P(pos, {-0.095 + sx * 0.021, 0.870, 0.068}, yaw), P(pos, {-0.095 + sx * 0.038, 0.878, 0.068}, yaw), 0.014, 0.011, 10, gold_sh, true)
					add_cylinder_between(&m, P(pos, {-0.095 + sx * 0.038, 0.878, 0.068}, yaw), P(pos, {-0.095 + sx * 0.045, 0.893, 0.068}, yaw), 0.011, 0.004, 10, gold_sh, true)
				}
				// Tudigong sculpted nose, 9 flowing beard locks, yuanbao gold sycee & dragon-head wooden staff!
				add_ellipsoid(&m, P(pos, {0, 0.989, 0.064}, yaw), {0.013, 0.018, 0.012}, yaw, 6, 12, stone_hi)
				for bj in -4 ..= 4 {
					u := f32(bj) * 0.009
					bd_p := [4]Vec3{
						P(pos, {u, 0.961, 0.081}, yaw),
						P(pos, {u * 1.12, 0.924, 0.092}, yaw),
						P(pos, {u * 0.85, 0.887, 0.096}, yaw),
						P(pos, {u * 0.43, 0.848 + abs(u) * 0.55, 0.084}, yaw),
					}
					bd_r := [4]f32{0.005, 0.006, 0.004, 0.0018}
					add_tube_path(&m, bd_p[:], bd_r[:], 8, stone_hi, true)
				}
				add_ellipsoid(&m, P(pos, {-0.095, 0.871, 0.068}, yaw), {0.046, 0.016, 0.029}, yaw, 8, 20, gold_sh)
				add_ellipsoid(&m, P(pos, {-0.095, 0.885, 0.068}, yaw), {0.021, 0.014, 0.019}, yaw, 6, 16, gold_sh)
				stf_p := [5]Vec3{
					P(pos, {0.147, 0.639, 0.068}, yaw), P(pos, {0.131, 0.835, 0.065}, yaw),
					P(pos, {0.151, 1.008, 0.045}, yaw), P(pos, {0.164, 1.028, 0.044}, yaw), P(pos, {0.179, 1.019, 0.044}, yaw),
				}
				stf_r := [5]f32{0.008, 0.007, 0.007, 0.009, 0.004}
				add_tube_path(&m, stf_p[:], stf_r[:], 12, wood_col, true)
				add_ellipsoid(&m, P(pos, {0.164, 1.028, 0.044}, yaw), {0.012, 0.012, 0.012}, yaw, 6, 12, brass)

				// Swept upturned ink-dark shrine roof eave rails & 4 miniature corner spires (048)!
				sp_sr := [5][2]f32{{0.056, 0.0}, {0.064, 0.036}, {0.039, 0.071}, {0.046, 0.103}, {0.017, 0.158}}
				for side in ([2]f32{-1.0, 1.0}) {
					rl_pts: [17]Vec3
					rl_rad: [17]f32
					for j in 0 ..= 16 {
						t := f32(j) / 8.0 - 1.0
						v := t * t
						rl_pts[j] = P(pos, {0.58 * t, 1.257 + 0.098 * v * v, side * (0.479 - 0.025 * v * v)}, yaw)
						rl_rad[j] = 0.017 + 0.005 * v
					}
					add_tube_path(&m, rl_pts[:], rl_rad[:], 8, sh_ink, true)
					for sx in ([2]f32{-1.0, 1.0}) {
						O_sr := P(pos, {sx * 0.58, 1.338, side * 0.454}, yaw)
						sq: [5][8]Vec3
						for r in 0 ..< 5 {
							for i in 0 ..< 8 {
								a := math.TAU * f32(i) / 8.0
								sq[r][i] = O_sr + Vec3{sp_sr[r][0] * math.cos(a), sp_sr[r][1], sp_sr[r][0] * math.sin(a)} * 0.43
							}
						}
						for r in 0 ..< 4 {
							sc_c := (r % 2 == 0) ? sh_ink : sh_slate
							for i in 0 ..< 8 {
								inext := (i + 1) % 8
								am := math.TAU * (f32(i) + 0.5) / 8.0
								add_arch_quad(&m, sq[r][i], sq[r + 1][i], sq[r + 1][inext], sq[r][inext], {math.cos(am), 0.1, math.sin(am)}, sc_c)
							}
						}
						tip_sr := O_sr + Vec3{0, 0.225 * 0.43, 0}
						for i in 0 ..< 8 {
							inext := (i + 1) % 8
							am := math.TAU * (f32(i) + 0.5) / 8.0
							add_arch_tri(&m, sq[4][i], tip_sr, sq[4][inext], {math.cos(am), 0.4, math.sin(am)}, sh_ink)
						}
					}
				}
			}

		// Chipped Tea-Horse Milestone: beveled granite monolith with recessed vermilion distance tablet!
		case "road_milestone":
			yaw: f32 = -0.25
			add_grounded_box(&m, pos, 0.48, 0.36, pos.y + 0.12, pos.y - 0.58, yaw, stone_dark)
			add_beveled_box(&m, pos + Vec3{0, 0.57, 0}, {0.44, 0.90, 0.32}, yaw, 0.035, stone_col)
			add_beveled_box(&m, pos + rot_y({-0.025, 1.095, 0}, yaw), {0.34, 0.15, 0.28}, yaw, 0.032, stone_trim)
			add_beveled_box(&m, pos + rot_y({0, 0.62, 0.163}, yaw), {0.22, 0.50, 0.008}, yaw, 0.0015, stone_dark)
			for gi in -1 ..= 1 {
				add_beveled_box(&m, pos + rot_y({0, 0.62 + f32(gi) * 0.12, 0.171}, yaw), {0.14, 0.028, 0.009}, yaw, 0.002, cinnabar)
			}

		// Cloud & Pine Gossip Noticeboard: grounded posts, beveled backing, curved 3D-tiled rooflet & 5 sealed slips!
		case "inn_notice":
			yaw: f32 = -0.18
			P :: proc(o, q: Vec3, yaw: f32) -> Vec3 { return o + rot_y(q, yaw) }
			for sx in ([2]f32{-0.68, 0.68}) {
				add_grounded_box(&m, P(pos, {sx, 0, 0}, yaw), 0.22, 0.22, pos.y + 0.14, pos.y - 0.58, yaw, stone_dark)
				add_beveled_box(&m, P(pos, {sx, 0.92, 0}, yaw), {0.13, 1.92, 0.13}, yaw, 0.012, dark_wood)
			}
			add_beveled_box(&m, pos + Vec3{0, 1.24, 0}, {1.34, 0.96, 0.095}, yaw, 0.012, dark_wood)
			add_beveled_box(&m, P(pos, {0, 1.24, -0.026}, yaw), {1.16, 0.78, 0.055}, yaw, 0.006, wood_col)
			for side in ([2]f32{-1.0, 1.0}) {
				e0 := P(pos, {-0.88, 1.80, side * 0.36}, yaw)
				e1 := P(pos, { 0.88, 1.80, side * 0.36}, yaw)
				r0 := P(pos, {-0.84, 2.02, 0.0}, yaw)
				r1 := P(pos, { 0.84, 2.02, 0.0}, yaw)
				add_arch_tiled_roof_panel(&m, e0, e1, r1, r0, 0.032, 7, tile_roof, ridge_trim, ridge_trim)
			}
			slips := [5][3]f32{
				{-0.40, 1.38,  0.07},
				{-0.10, 1.44, -0.05},
				{ 0.28, 1.34,  0.09},
				{-0.24, 1.06, -0.08},
				{ 0.18, 1.04,  0.04},
			}
			for sl, si in slips {
				sc := (si == 1) ? edict_yel : paper_col
				// Pass-3 gently curled bottom corners + raised 3D cinnabar chop on each notice slip (facing -Z!)
				SU_n :: 8
				SV_n :: 6
				st_n := SU_n + 1
				cr_n, sr_n := math.cos(sl[2]), math.sin(sl[2])
				nf_pts: [(SU_n + 1) * (SV_n + 1)]Vec3
				nb_pts: [(SU_n + 1) * (SV_n + 1)]Vec3
				for j in 0 ..= SV_n {
					v := f32(j) / f32(SV_n)
					bc := max(f32(0.0), 1.0 - v / 0.24)
					for i in 0 ..= SU_n {
						u := f32(i) / f32(SU_n)
						ac := max(f32(0.0), 1.0 - (0.5 - abs(u - 0.5)) / 0.25)
						kk := ac * ac * bc * bc
						xx := (u - 0.5) * 0.24
						yy := (v - 0.5) * 0.30 + 0.007 * kk
						zz := -0.062 - 0.020 * kk
						qf := Vec3{sl[0] + xx * cr_n - yy * sr_n, sl[1] + xx * sr_n + yy * cr_n, zz}
						nf_pts[j * st_n + i] = P(pos, qf, yaw)
						nb_pts[j * st_n + i] = P(pos, {qf.x, qf.y, qf.z + 0.012}, yaw)
					}
				}
				back_w := rot_y({0, 0, -1}, yaw)
				for j in 0 ..< SV_n {
					for i in 0 ..< SU_n {
						i00 := j * st_n + i
						add_arch_quad(&m, nf_pts[i00], nf_pts[i00 + 1], nf_pts[i00 + st_n + 1], nf_pts[i00 + st_n], back_w, sc)
						add_arch_quad(&m, nb_pts[i00], nb_pts[i00 + st_n], nb_pts[i00 + st_n + 1], nb_pts[i00 + 1], -back_w, sc)
					}
				}
				add_box_rot(&m, P(pos, {sl[0] - 0.04, sl[1] - 0.01, -0.066}, yaw), {0.018, 0.18, 0.006}, 0, yaw, sl[2], ink_dark)
				add_box_rot(&m, P(pos, {sl[0] + 0.04, sl[1] + 0.01, -0.066}, yaw), {0.018, 0.16, 0.006}, 0, yaw, sl[2], ink_dark)
				add_box_rot(&m, P(pos, {sl[0] + 0.06, sl[1] - 0.09, -0.067}, yaw), {0.046, 0.046, 0.008}, 0, yaw, sl[2], Vec4{0.54, 0.09, 0.065, MAT_GLAZED})
				add_box_rot(&m, P(pos, {sl[0] + 0.06, sl[1] - 0.09, -0.072}, yaw), {0.036, 0.036, 0.005}, 0, yaw, sl[2], cinnabar)
				add_sphere(&m, P(pos, {sl[0], sl[1] + 0.11, -0.070}, yaw), 0.018, 4, 6, cinnabar)
			}

		// =====================================================================
		// NORTHERN PASS IMPERIAL TOLL GATE:
		// Iron-Bound Granite Pier Quoins, Watchtower Fanned Rafters (Feiyan),
		// Dishui, Sculpted Chiwen & 5 Zoushou Beasts, Pierced Booth Lattice,
		// Upgraded Brazier & Halberd Rack, LOCKED Striped Toll Bar (bar_z = 0.36)!
		// =====================================================================
		case "northern_pass_gate":
			rcx := road_center_x(s.pos_z)
			rcx_n := road_center_x(s.pos_z - 0.5)
			rcx_p := road_center_x(s.pos_z + 0.5)
			gate_yaw := math.atan2(rcx_p - rcx_n, 1.0)
			gy := min(terrain_height(rcx - 3.1, s.pos_z), min(terrain_height(rcx, s.pos_z), terrain_height(rcx + 3.1, s.pos_z)))
			g_base := Vec3{rcx, gy, s.pos_z}
			GP :: proc(b, q: Vec3, yaw: f32) -> Vec3 { return b + rot_y(q, yaw) }

			// 1. Fortified battered granite piers with IRON-BOUND GRANITE CORNER QUOINS!
			for sx in ([2]f32{-3.1, 3.1}) {
				pier_c := GP(g_base, {sx, 0, 0}, gate_yaw)
				add_grounded_box(&m, pier_c, 1.32, 1.32, gy + 0.16, gy - 0.65, gate_yaw, stone_dark)
				for ci in 0 ..< 3 {
					cw := 1.22 - f32(ci) * 0.06
					cy := 0.30 + f32(ci) * 0.28
					add_beveled_box(&m, GP(g_base, {sx, cy, 0}, gate_yaw), {cw, 0.28, cw}, gate_yaw, 0.026, (ci % 2 == 0) ? stone_col : stone_dark)
					// Iron-bound projecting dressed granite corner quoins on all 4 pier corners!
					for dx in ([2]f32{-1.0, 1.0}) {
						for dz in ([2]f32{-1.0, 1.0}) {
							q_pos := GP(g_base, {sx + dx * (cw * 0.5 - 0.092), cy, dz * (cw * 0.5 - 0.092)}, gate_yaw)
							add_beveled_box(&m, q_pos, {0.194, 0.224, 0.194}, gate_yaw, 0.014, stone_trim)
							add_box(&m, q_pos, {0.204, 0.044, 0.204}, gate_yaw, slate_glz)
						}
					}
				}
				add_beveled_box(&m, GP(g_base, {sx, 1.02, 0}, gate_yaw), {1.20, 0.12, 1.20}, gate_yaw, 0.020, stone_trim)
				add_beveled_box(&m, GP(g_base, {sx, 2.75, 0}, gate_yaw), {0.50, 3.85, 0.50}, gate_yaw, 0.032, dark_wood)
				for iy in ([4]f32{1.56, 2.28, 3.04, 3.76}) {
					add_box(&m, GP(g_base, {sx, iy, 0}, gate_yaw), {0.54, 0.115, 0.54}, gate_yaw, slate_glz)
					for fz in ([2]f32{-0.275, 0.275}) {
						for bx_b in ([2]f32{-0.15, 0.15}) {
							add_box(&m, GP(g_base, {sx + bx_b, iy, fz}, gate_yaw), {0.044, 0.044, 0.030}, gate_yaw, steel_col)
						}
					}
				}
				add_cylinder_between(&m, GP(g_base, {sx, 3.15, 0}, gate_yaw), GP(g_base, {sx * 0.72, 4.25, 0}, gate_yaw), 0.11, 0.10, 12, dark_wood)
			}

			// 2. PRESERVED grounded guard watch-booth + pierced rear wooden lattice + curved 3D-tiled rooflet!
			booth_y := gy
			for bx_p in ([2]f32{-4.65, -3.15}) {
				for bz_p in ([2]f32{-0.65, 0.65}) {
					pp := GP(g_base, {bx_p, 0, bz_p}, gate_yaw)
					py := terrain_height(pp.x, pp.z)
					if bx_p == -4.65 && bz_p == -0.65 {
						booth_y = py
					} else {
						booth_y = max(booth_y, py)
					}
				}
			}
			for bx_p in ([2]f32{-4.65, -3.15}) {
				for bz_p in ([2]f32{-0.65, 0.65}) {
					pp := GP(g_base, {bx_p, 0, bz_p}, gate_yaw)
					p_bot := terrain_height(pp.x, pp.z) - 0.58
					p_top := booth_y + 2.95
					p_h := max(p_top - p_bot, 0.4)
					add_beveled_box(&m, {pp.x, p_bot + p_h * 0.5, pp.z}, {0.18, p_h, 0.18}, gate_yaw, 0.012, dark_wood)
				}
			}
			b_base := Vec3{g_base.x, booth_y, g_base.z}
			// Pierced rear wooden lattice window seated cleanly atop the rear guard booth wall
			for i in 0 ..= 8 {
				add_box(&m, GP(b_base, {-4.56 + f32(i) * 0.165, 2.0475, -0.62}, gate_yaw), {0.032, 1.305, 0.042}, gate_yaw, dark_wood)
			}
			for i in 0 ..= 4 {
				add_box(&m, GP(b_base, {-3.90, 1.415 + f32(i) * 0.315, -0.585}, gate_yaw), {1.352, 0.040, 0.028}, gate_yaw, wood_col)
			}
			{
				be0 := GP(b_base, {-5.05, 2.82,  0.96}, gate_yaw)
				be1 := GP(b_base, {-2.85, 2.82,  0.96}, gate_yaw)
				br0 := GP(b_base, {-5.00, 3.22, -0.88}, gate_yaw)
				br1 := GP(b_base, {-2.90, 3.22, -0.88}, gate_yaw)
				add_arch_tiled_roof_panel(&m, be0, be1, br1, br0, 0.06, 8, tile_roof, ridge_trim, ridge_trim)
			}
			add_beveled_box(&m, GP(b_base, {-3.90, 0.52, -0.62}, gate_yaw), {1.65, 1.75, 0.16}, gate_yaw, 0.012, wood_col)
			add_beveled_box(&m, GP(b_base, {-3.90, 0.56, 0.18}, gate_yaw), {1.35, 0.10, 0.42}, gate_yaw, 0.012, wood_col)

			// Upgraded Tripod Iron Guard Brazier (24-sided profiled iron bowl + 12-sided legs + glowing ember bed!)
			brz_p := GP(g_base, {-3.25, 0.0, 1.15}, gate_yaw)
			brz_p.y = terrain_height(brz_p.x, brz_p.z)
			for li in 0 ..< 3 {
				la := gate_yaw + f32(li) * (math.TAU / 3.0)
				foot := Vec3{brz_p.x + math.cos(la) * 0.28, 0.0, brz_p.z + math.sin(la) * 0.28}
				foot.y = terrain_height(foot.x, foot.z) - 0.10
				rim  := brz_p + Vec3{math.cos(la) * 0.22, 0.58, math.sin(la) * 0.22}
				add_cylinder_between(&m, foot, rim, 0.032, 0.028, 12, slate_glz)
			}
			brz_prof := [5][2]f32{{0.24, 0.48}, {0.278, 0.52}, {0.322, 0.60}, {0.34, 0.68}, {0.30, 0.68}}
			add_lathe(&m, brz_p, brz_prof[:], 24, slate_glz, true, false)
			add_cylinder(&m, brz_p + Vec3{0, 0.65, 0}, 0.26, 0.24, 0.07, 24, ink_dark)
			// Pass-3 Guard Brazier Life: 18 Sculpted Glowing-Crown Charcoal Lumps + 24-Sided Cast-Iron Tea Kettle!
			{
				coal_prof := [3][2]f32{{0.027, -0.014}, {0.034, 0.006}, {0.020, 0.026}}
				for ci in 0 ..< 18 {
					a := math.TAU * f32(ci) / 18.0
					rc := 0.196 + 0.009 * math.sin(5.0 * a)
					cc := GP(brz_p, {rc * math.cos(a), 0.724, rc * math.sin(a)}, gate_yaw)
					add_lathe(&m, cc, coal_prof[:], 7, ink_dark, true, true)
					add_cylinder(&m, cc + Vec3{0, 0.024, 0}, 0.016, 0.011, 0.005, 7, ember_glow)
				}
				ket_prof := [5][2]f32{{0.092, 0.716}, {0.137, 0.756}, {0.145, 0.818}, {0.110, 0.877}, {0.092, 0.889}}
				add_lathe(&m, brz_p, ket_prof[:], 24, slate_glz, true, true)
				lid_prof := [4][2]f32{{0.107, 0.887}, {0.108, 0.898}, {0.062, 0.925}, {0.018, 0.932}}
				add_lathe(&m, brz_p, lid_prof[:], 20, steel_col, true, true)
				add_cylinder(&m, brz_p + Vec3{0, 0.930, 0}, 0.022, 0.018, 0.026, 12, brass)
				kb_pts: [17]Vec3
				kb_rad: [17]f32
				for bi in 0 ..= 16 {
					t := math.PI * f32(bi) / 16.0
					kb_pts[bi] = GP(brz_p, {0.132 * math.cos(t), 0.828 + 0.194 * math.sin(t), 0}, gate_yaw)
					kb_rad[bi] = 0.009
				}
				add_tube_path(&m, kb_pts[:], kb_rad[:], 8, slate_glz, true)
				add_cylinder_between(&m, GP(brz_p, {0, 0.801, 0.116}, gate_yaw), GP(brz_p, {0, 0.899, 0.213}, gate_yaw), 0.041, 0.022, 12, steel_col, true)
			}

			// Pass-4 Zenith Guard Halberd & Red-Tasseled Imperial Spear Rack (rails, check scars, ferrules & diamond halberd blades!)
			pk_b := GP(g_base, {-4.92, 0, 0.62}, gate_yaw)
			pk_b.y = terrain_height(pk_b.x, pk_b.z)
			add_grounded_box(&m, pk_b, 0.72, 0.22, pk_b.y + 0.90, pk_b.y - 0.55, gate_yaw, dark_wood)
			for uy in ([2]f32{0.82, 1.47}) {
				add_beveled_box(&m, GP(pk_b, {0, uy, 0.097}, gate_yaw), {0.704, 0.092, 0.076}, gate_yaw, 0.012, wood_col)
				fwd_r := rot_y({0, 0, 1}, gate_yaw)
				for ci in 0 ..< 5 {
					rx := -0.265 + 0.122 * f32(ci)
					z2_emit_tri_flat(&m, GP(pk_b, {rx, uy - 0.013, 0.136}, gate_yaw), GP(pk_b, {rx + 0.083, uy - 0.006, 0.136}, gate_yaw), GP(pk_b, {rx + 0.012, uy - 0.004, 0.136}, gate_yaw), fwd_r, dark_wood)
				}
			}
			for ux in ([2]f32{-0.312, 0.312}) {
				add_beveled_box(&m, GP(pk_b, {ux, 1.145, 0.052}, gate_yaw), {0.072, 0.73, 0.094}, gate_yaw, 0.011, dark_wood)
			}
			for pi in -1 ..= 1 {
				px_o := rot_y({f32(pi) * 0.20, 0, 0.04}, gate_yaw)
				sp_bot := pk_b + px_o
				add_cylinder_between(&m, sp_bot, sp_bot + Vec3{0, 2.55, 0}, 0.025, 0.022, 12, wood_col)
				for fy in ([3]f32{0.94, 1.52, 2.345}) {
					add_cylinder(&m, sp_bot + Vec3{0, fy, 0}, 0.031, 0.030, 0.036, 12, brass)
				}
				add_cylinder(&m, sp_bot + Vec3{0, 2.46, 0}, 0.034, 0.030, 0.12, 14, brass)
				add_cylinder(&m, sp_bot + Vec3{0, 2.22, 0}, 0.078, 0.032, 0.26, 16, cinn_matte)
				if pi == 0 {
					add_cone(&m, sp_bot + Vec3{0, 2.56, 0}, 0.050, 0.36, 8, steel_col)
				} else {
					// Sculpted diamond-section steel halberd blade!
					b_sec := [3][3]f32{{2.54, 0.021, 0.012}, {2.61, 0.065, 0.017}, {2.77, 0.039, 0.010}}
					br: [3][4]Vec3
					for ri in 0 ..< 3 {
						yy, hw, hd := b_sec[ri][0], b_sec[ri][1], b_sec[ri][2]
						br[ri][0] = sp_bot + rot_y({ hw, yy, 0}, gate_yaw)
						br[ri][1] = sp_bot + rot_y({ 0,  yy,  hd}, gate_yaw)
						br[ri][2] = sp_bot + rot_y({-hw, yy, 0}, gate_yaw)
						br[ri][3] = sp_bot + rot_y({ 0,  yy, -hd}, gate_yaw)
					}
					for ri in 0 ..< 2 {
						cm := sp_bot + Vec3{0, 0.5 * (b_sec[ri][0] + b_sec[ri + 1][0]), 0}
						for e in 0 ..< 4 {
							en := (e + 1) % 4
							qa, qb, qc, qd := br[ri][e], br[ri][en], br[ri + 1][en], br[ri + 1][e]
							z2_emit_quad_flat(&m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), steel_col)
						}
					}
					tip_h := sp_bot + Vec3{0, 2.92, 0}
					cm_t := sp_bot + Vec3{0, 2.77, 0}
					for e in 0 ..< 4 {
						en := (e + 1) % 4
						z2_emit_tri_flat(&m, br[2][e], tip_h, br[2][en], vec3_norm((br[2][e] + br[2][en]) * 0.5 - cm_t), steel_col)
					}
					z2_emit_tri_flat(&m, br[0][0], br[0][2], br[0][1], {0, -1, 0}, steel_col)
					z2_emit_tri_flat(&m, br[0][0], br[0][3], br[0][2], {0, -1, 0}, steel_col)
				}
			}

			// 3. Double-Tier Watchtower Roof: Beveled Portal Beams with Bronze Cross-Pin Bosses,
			//    Sculpted Dougong, Fanned Corner Rafters (Feiyan), Dishui, Dragon Chiwen & 5 Zoushou Beasts!
			add_beveled_box(&m, GP(g_base, {0, 4.20, 0}, gate_yaw), {7.96, 0.46, 0.72}, gate_yaw, 0.032, dark_wood)
			add_beveled_box(&m, GP(g_base, {0, 4.66, 0}, gate_yaw), {7.32, 0.42, 0.62}, gate_yaw, 0.024, cinnabar)
			for x_pin in ([4]f32{-3.24, -2.96, 2.96, 3.24}) {
				for d_pin in ([2]f32{-1.0, 1.0}) {
					add_cylinder_between(&m, GP(g_base, {x_pin, 4.20, d_pin * 0.36}, gate_yaw), GP(g_base, {x_pin, 4.20, d_pin * 0.395}, gate_yaw), 0.065, 0.049, 12, bronze_col)
				}
			}
			for bi in -1 ..= 1 {
				add_arch_dougong(&m, GP(g_base, {f32(bi) * 2.38, 4.74, 0}, gate_yaw), gate_yaw, 0.94, dark_wood, mineral)
			}
			add_beveled_box(&m, GP(g_base, {0, 4.38, 0.40}, gate_yaw), {2.76, 0.72, 0.14}, gate_yaw, 0.018, cinnabar)
			add_beveled_box(&m, GP(g_base, {0, 4.38, 0.475}, gate_yaw), {2.42, 0.52, 0.030}, gate_yaw, 0.008, brass)
			add_box(&m, GP(g_base, {0, 4.38, 0.492}, gate_yaw), {2.18, 0.36, 0.020}, gate_yaw, Vec4{0.24, 0.04, 0.03, MAT_GLAZED})
			// Pass-5 Singularity: Grand Lacquered & Gilded Imperial Pass Tablet ("Tian Men Guan")
			// framed by twin sculpted coiled gilded relief dragons & jade pearl ornament!
			s2_add_pass_dragon_tablet(&m, g_base, gate_yaw, brass, bronze_col)
			// Pass-4 Zenith Rear Stone Battlement Merlons (Duokou) & Reverse "TIAN MEN" Plaque + Couplets!
			{
				add_beveled_box(&m, GP(g_base, {0, 4.165, -0.465}, gate_yaw), {7.68, 0.31, 0.34}, gate_yaw, 0.024, stone_dark)
				for mi in -6 ..= 6 {
					mx := 0.575 * f32(mi)
					add_beveled_box(&m, GP(g_base, {mx, 4.495, -0.475}, gate_yaw), {0.374, 0.382, 0.32}, gate_yaw, 0.032, stone_col)
					add_beveled_box(&m, GP(g_base, {mx, 4.695, -0.475}, gate_yaw), {0.412, 0.068, 0.356}, gate_yaw, 0.012, stone_trim)
					fc := (mi % 2 == 0) ? stone_dark : Vec4{stone_col.x * 0.88, stone_col.y * 0.88, stone_col.z * 0.88, stone_col.w}
					add_beveled_box(&m, GP(g_base, {mx, 4.490, -0.641}, gate_yaw), {0.286, 0.232, 0.024}, gate_yaw, 0.005, fc)
				}
				z2_add_biane_yinglian(
					&m, g_base, gate_yaw, {0, 0, -1},
					{4.130, 0.685, 2.320, 0.360},
					{3.100, 0.250, 2.385, 2.280},
					{0.340, 0.045, 0.022, 0.025},
					"2181/1484/51463719/567989",
					"2132/2429/41818979",
					false, false,
				)
			}

			// Lower (hero=true: 5 zoushou, feiyan, dishui, chiwen!) & Upper Watchtower 3D-tiled roofs + 4 Bronze Wind-Bells!
			add_qing_curved_roof(&m, g_base + Vec3{0, 4.98, 0}, gate_yaw, 4.88, 1.40, 1.04, tile_roof, ridge_trim, dark_wood, true, true, false)
			for sx in ([2]f32{-1.0, 1.0}) {
				for sz in ([2]f32{-1.0, 1.0}) {
					ba := qing_roof_pt(g_base + {0, 4.98, 0}, gate_yaw, 4.88, 1.40, 1.04, 0.34, sx, 1.0, sz) - Vec3{0, 0.143, 0}
					add_eave_wind_bell(&m, ba, gate_yaw, 1.14, sx * sz * 0.31)
				}
			}

			// Pass-3 Iron-Studded Heavy Wooden Half-Open Fortress Gate Leaves folded back behind both stone piers
			// (Strictly clear of road corridor & bar_z = 0.36!)
			{
				plank_alt := Vec4{0.31, 0.155, 0.075, MAT_WOOD}
				ang_g := f32(80.0 * math.PI / 180.0)
				ca_g, sa_g := math.cos(ang_g), math.sin(ang_g)
				for sg in ([2]f32{-1.0, 1.0}) {
					H_g := Vec3{sg * 2.79, 0, -0.29}
					U_g := Vec3{-sg * ca_g, 0, -sa_g}
					N_g := Vec3{-sg * sa_g, 0,  ca_g}
					LP :: proc(gb: Vec3, gy: f32, H, U, N: Vec3, u, yy, d: f32) -> Vec3 {
						return gb + rot_y(H + U * u + Vec3{0, yy, 0} + N * d, gy)
					}
					emit_leaf_box :: proc(m: ^Mesh_Data, gb: Vec3, gy: f32, H, U, N: Vec3, cu, cy, cd, su, sy, sd: f32, col: Vec4) {
						hu, hy, hd := su * 0.5, sy * 0.5, sd * 0.5
						wc := [8]Vec3{
							LP(gb, gy, H, U, N, cu - hu, cy - hy, cd - hd), LP(gb, gy, H, U, N, cu + hu, cy - hy, cd - hd),
							LP(gb, gy, H, U, N, cu + hu, cy + hy, cd - hd), LP(gb, gy, H, U, N, cu - hu, cy + hy, cd - hd),
							LP(gb, gy, H, U, N, cu - hu, cy - hy, cd + hd), LP(gb, gy, H, U, N, cu + hu, cy - hy, cd + hd),
							LP(gb, gy, H, U, N, cu + hu, cy + hy, cd + hd), LP(gb, gy, H, U, N, cu - hu, cy + hy, cd + hd),
						}
						ctr := LP(gb, gy, H, U, N, cu, cy, cd)
						faces := [6][4]int{{4, 5, 6, 7}, {1, 0, 3, 2}, {5, 1, 2, 6}, {0, 4, 7, 3}, {7, 6, 2, 3}, {0, 1, 5, 4}}
						for f in faces {
							qa, qb, qc, qd := wc[f[0]], wc[f[1]], wc[f[2]], wc[f[3]]
							add_arch_quad(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - ctr), col)
						}
					}
					for pi in 0 ..< 8 {
						uu := 0.105 + 0.210 * f32(pi)
						emit_leaf_box(&m, g_base, gate_yaw, H_g, U_g, N_g, uu, 2.195, 0, 0.206, 2.190, 0.116, (pi % 2 == 0) ? plank_alt : dark_wood)
					}
					// Pass-4 Zenith rear gate stiles
					for su_st in ([2]f32{0.048, 1.632}) {
						emit_leaf_box(&m, g_base, gate_yaw, H_g, U_g, N_g, su_st, 2.195, -0.073, 0.088, 2.16, 0.036, dark_wood)
					}
					wU_g := rot_y(U_g, gate_yaw)
					wN_g := rot_y(N_g, gate_yaw)
					for sy in ([4]f32{1.27, 1.88, 2.49, 3.10}) {
						emit_leaf_box(&m, g_base, gate_yaw, H_g, U_g, N_g, 0.84, sy, 0.067, 1.66, 0.086, 0.024, slate_glz)
						for pi in 0 ..< 8 {
							uu := 0.105 + 0.210 * f32(pi)
							add_cylinder_between(&m, LP(g_base, gate_yaw, H_g, U_g, N_g, uu, sy, 0.077), LP(g_base, gate_yaw, H_g, U_g, N_g, uu, sy, 0.106), 0.030, 0.017, 10, steel_col, true)
							// Pass-4 domed forged-iron stud crown (12 sectors x 3 rings + single apex fan)
							cr_p: [3][12]Vec3
							for ri in 0 ..< 3 {
								fr := f32(ri) / 3.0
								ang := fr * math.PI * 0.45
								rr := 0.018 * math.cos(ang)
								dd := 0.103 + 0.012 * math.sin(ang)
								for ci in 0 ..< 12 {
									a := math.TAU * f32(ci) / 12.0
									cr_p[ri][ci] = LP(g_base, gate_yaw, H_g, U_g, N_g, uu + rr * math.cos(a), sy + rr * math.sin(a), dd)
								}
							}
							apex_s := LP(g_base, gate_yaw, H_g, U_g, N_g, uu, sy, 0.115)
							for ci in 0 ..< 12 {
								cn := (ci + 1) % 12
								am := math.TAU * (f32(ci) + 0.5) / 12.0
								out_d := vec3_norm(wU_g * math.cos(am) + Vec3{0, math.sin(am), 0} + wN_g * 0.9)
								z2_emit_quad_flat(&m, cr_p[0][ci], cr_p[0][cn], cr_p[1][cn], cr_p[1][ci], out_d, steel_col)
								z2_emit_quad_flat(&m, cr_p[1][ci], cr_p[1][cn], cr_p[2][cn], cr_p[2][ci], out_d, steel_col)
								z2_emit_tri_flat(&m, apex_s, cr_p[2][ci], cr_p[2][cn], wN_g, steel_col)
							}
						}
						add_cylinder_between(&m, LP(g_base, gate_yaw, H_g, U_g, N_g, 0, sy - 0.075, 0), LP(g_base, gate_yaw, H_g, U_g, N_g, 0, sy + 0.075, 0), 0.054, 0.054, 12, slate_glz, true)
						add_cylinder_between(&m, LP(g_base, gate_yaw, H_g, U_g, N_g, 0, sy, 0), GP(g_base, {sg * 3.10, sy, -0.21}, gate_yaw), 0.035, 0.035, 8, slate_glz, true)
					}

					// Pass-4 Zenith Sculpted Bronze Beast-Head Door Knocker (Pushou) & Forged Iron Pull Ring!
					{
						emit_leaf_ellip :: proc(m: ^Mesh_Data, gb: Vec3, gy: f32, H, U, N, wU, wN: Vec3, cu, cy, cd, ru, ry, rd: f32, lat, lon: int, col: Vec4) {
							rings := lat - 1
							if rings < 1 || lon < 3 { return }
							sp := LP(gb, gy, H, U, N, cu, cy - ry, cd)
							np := LP(gb, gy, H, U, N, cu, cy + ry, cd)
							sp_i := u32(len(m.verts))
							append(&m.verts, Vertex3D{sp, {0, -1, 0}, col, {0.5, 0}})
							np_i := u32(len(m.verts))
							append(&m.verts, Vertex3D{np, {0,  1, 0}, col, {0.5, 1}})
							rb := u32(len(m.verts))
							for r in 0 ..< rings {
								phi := -math.PI * 0.5 + math.PI * f32(r + 1) / f32(lat)
								sy_p, cy_p := math.sin(phi), math.cos(phi)
								for s_i in 0 ..< lon {
									a := math.TAU * f32(s_i) / f32(lon)
									lu := math.cos(a) * cy_p * ru
									ly := sy_p * ry
									ld := math.sin(a) * cy_p * rd
									pos_v := LP(gb, gy, H, U, N, cu + lu, cy + ly, cd + ld)
									nrm_v := vec3_norm(wU * (lu / (ru * ru)) + Vec3{0, ly / (ry * ry), 0} + wN * (ld / (rd * rd)))
									append(&m.verts, Vertex3D{pos_v, nrm_v, col, {0, 0}})
								}
							}
							st := u32(lon)
							for s_i in 0 ..< lon {
								sn := (s_i + 1) % lon
								a0, a1 := rb + u32(s_i), rb + u32(sn)
								if mesh_dot(vec3_cross(m.verts[a0].pos - sp, m.verts[a1].pos - sp), {0, -1, 0}) >= 0 {
									append(&m.indices, sp_i, a0, a1)
								} else {
									append(&m.indices, sp_i, a1, a0)
								}
							}
							for r in 0 ..< rings - 1 {
								r0 := rb + u32(r) * st
								r1 := rb + u32(r + 1) * st
								for s_i in 0 ..< lon {
									sn := (s_i + 1) % lon
									ia, ib, ic, id := r0 + u32(s_i), r0 + u32(sn), r1 + u32(sn), r1 + u32(s_i)
									pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
									if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
										append(&m.indices, ia, ib, ic, ia, ic, id)
									} else {
										append(&m.indices, ia, id, ic, ia, ic, ib)
									}
								}
							}
							tr := rb + u32(rings - 1) * st
							for s_i in 0 ..< lon {
								sn := (s_i + 1) % lon
								b0, b1 := tr + u32(s_i), tr + u32(sn)
								if mesh_dot(vec3_cross(m.verts[b1].pos - np, m.verts[b0].pos - np), {0, 1, 0}) >= 0 {
									append(&m.indices, np_i, b1, b0)
								} else {
									append(&m.indices, np_i, b0, b1)
								}
							}
						}

						// 32-sector turned bronze escutcheon plate
						esc_p := [4][2]f32{{0.146, 0.056}, {0.156, 0.069}, {0.143, 0.083}, {0.119, 0.089}}
						er: [4][32]Vec3
						for ri in 0 ..< 4 {
							for ci in 0 ..< 32 {
								a := math.TAU * f32(ci) / 32.0
								er[ri][ci] = LP(g_base, gate_yaw, H_g, U_g, N_g, 0.945 + esc_p[ri][0] * math.cos(a), 2.215 + esc_p[ri][0] * math.sin(a), esc_p[ri][1])
							}
						}
						for ri in 0 ..< 3 {
							for ci in 0 ..< 32 {
								cn := (ci + 1) % 32
								am := math.TAU * (f32(ci) + 0.5) / 32.0
								en := vec3_norm(wU_g * math.cos(am) + Vec3{0, math.sin(am), 0} + wN_g * 0.4)
								z2_emit_quad_flat(&m, er[ri][ci], er[ri + 1][ci], er[ri + 1][cn], er[ri][cn], en, bronze_col)
							}
						}
						ec_ctr := LP(g_base, gate_yaw, H_g, U_g, N_g, 0.945, 2.215, 0.089)
						for ci in 0 ..< 32 {
							cn := (ci + 1) % 32
							z2_emit_tri_flat(&m, ec_ctr, er[3][ci], er[3][cn], wN_g, bronze_col)
						}

						// Sculpted guardian beast head (muzzle, forehead, paired brows, brass eyes, mouth boss, nostrils)
						emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945, 2.190, 0.104, 0.082, 0.059, 0.045, 8, 16, bronze_col)
						emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945, 2.252, 0.095, 0.116, 0.086, 0.041, 8, 16, bronze_col)
						emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945, 2.151, 0.146, 0.046, 0.022, 0.026, 8, 16, bronze_col)
						for h_s in ([2]f32{-1.0, 1.0}) {
							emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945 + h_s * 0.058, 2.264, 0.132, 0.052, 0.019, 0.018, 6, 12, bronze_col)
							emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945 + h_s * 0.053, 2.242, 0.137, 0.014, 0.012, 0.009, 6, 12, brass)
							emit_leaf_ellip(&m, g_base, gate_yaw, H_g, U_g, N_g, wU_g, wN_g, 0.945 + h_s * 0.027, 2.193, 0.147, 0.009, 0.006, 0.004, 4, 8, ink_dark)
						}

						// Forged iron pull ring torus (32x8) held in beast jaws
						tr_off := u32(len(m.verts))
						for ti in 0 ..< 32 {
							a := math.TAU * f32(ti) / 32.0
							ca, sa := math.cos(a), math.sin(a)
							for tj in 0 ..< 8 {
								b := math.TAU * f32(tj) / 8.0
								cb, sb := math.cos(b), math.sin(b)
								RR := 0.091 + 0.012 * cb
								pt := LP(g_base, gate_yaw, H_g, U_g, N_g, 0.945 + RR * ca, 2.060 + RR * sa, 0.155 + 0.012 * sb)
								nr := vec3_norm(wU_g * (ca * cb) + Vec3{0, sa * cb, 0} + wN_g * sb)
								append(&m.verts, Vertex3D{pt, nr, slate_glz, {0, 0}})
							}
						}
						for ti in 0 ..< 32 {
							tin := (ti + 1) % 32
							r0 := tr_off + u32(ti * 8)
							r1 := tr_off + u32(tin * 8)
							for tj in 0 ..< 8 {
								tjn := (tj + 1) % 8
								ia, ib, ic, id := r0 + u32(tj), r1 + u32(tj), r1 + u32(tjn), r0 + u32(tjn)
								pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
								if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
									append(&m.indices, ia, ib, ic, ia, ic, id)
								} else {
									append(&m.indices, ia, id, ic, ia, ic, ib)
								}
							}
						}
					}
				}
			}

			add_beveled_box(&m, GP(g_base, {0, 5.96, 0}, gate_yaw), {5.40, 0.62, 1.18}, gate_yaw, 0.018, dark_wood)
			add_beveled_box(&m, GP(g_base, {0, 5.96, 0}, gate_yaw), {4.68, 0.42, 1.24}, gate_yaw, 0.014, cinnabar)
			for bi in -1 ..= 1 {
				add_arch_dougong(&m, GP(g_base, {f32(bi) * 1.65, 6.12, 0}, gate_yaw), gate_yaw, 0.86, dark_wood, mineral)
			}
			add_qing_curved_roof(&m, g_base + Vec3{0, 6.32, 0}, gate_yaw, 3.55, 1.08, 0.92, tile_roof, ridge_trim, dark_wood, false, true, false)

			// 4. LOCKED STRIPED RED-AND-GOLD COUNTERWEIGHTED HORIZONTAL IMPERIAL TOLL BAR (bar_z = 0.36!)
			bar_y: f32 = 1.25
			bar_z: f32 = 0.36
			piv_p := GP(g_base, {-2.42, 0, bar_z}, gate_yaw)
			piv_gy := terrain_height(piv_p.x, piv_p.z)
			add_grounded_box(&m, piv_p, 0.60, 0.74, piv_gy + 0.20, piv_gy - 0.58, gate_yaw, stone_dark)
			for sz in ([2]f32{-0.17, 0.17}) {
				cp := GP(g_base, {-2.42, 0, bar_z + sz}, gate_yaw)
				c_bot := terrain_height(cp.x, cp.z) - 0.58
				c_top := g_base.y + bar_y + 0.26
				c_h := max(c_top - c_bot, 0.5)
				add_beveled_box(&m, {cp.x, c_bot + c_h * 0.5, cp.z}, {0.16, c_h, 0.12}, gate_yaw, 0.010, dark_wood)
			}
			add_cylinder_between(&m, GP(g_base, {-2.42, bar_y, bar_z - 0.28}, gate_yaw), GP(g_base, {-2.42, bar_y, bar_z + 0.28}, gate_yaw), 0.048, 0.048, 16, brass)

			rec_p := GP(g_base, {2.42, 0, bar_z}, gate_yaw)
			rec_gy := terrain_height(rec_p.x, rec_p.z)
			add_grounded_box(&m, rec_p, 0.56, 0.60, rec_gy + 0.18, rec_gy - 0.58, gate_yaw, stone_dark)
			rec_bot := rec_gy - 0.58
			rec_top := g_base.y + bar_y - 0.08
			rec_h := max(rec_top - rec_bot, 0.4)
			add_beveled_box(&m, {rec_p.x, rec_bot + rec_h * 0.5, rec_p.z}, {0.20, rec_h, 0.20}, gate_yaw, 0.012, dark_wood)
			for sz in ([2]f32{-0.13, 0.13}) {
				add_beveled_box(&m, GP(g_base, {2.42, bar_y + 0.04, bar_z + sz}, gate_yaw), {0.18, 0.30, 0.08}, gate_yaw, 0.010, slate_glz)
			}

			// 14 Alternating Cinnabar-Red & Imperial-Gold Stripes (24-sided smooth toll bar!)
			stripes :: 14
			for si in 0 ..< stripes {
				x0 := lerp_f32(-3.59, 2.75, f32(si) / f32(stripes))
				x1 := lerp_f32(-3.59, 2.75, f32(si + 1) / f32(stripes))
				r0 := lerp_f32(0.088, 0.078, f32(si) / f32(stripes))
				r1 := lerp_f32(0.088, 0.078, f32(si + 1) / f32(stripes))
				sc := (si % 2 == 0) ? cinnabar : brass
				add_cylinder_between(&m, GP(g_base, {x0, bar_y, bar_z}, gate_yaw), GP(g_base, {x1, bar_y, bar_z}, gate_yaw), r0, r1, 24, sc, si == 0 || si == stripes - 1)
			}
			for bx in ([5]f32{-3.05, -2.02, -0.58, 0.88, 2.28}) {
				add_cylinder_between(&m, GP(g_base, {bx - 0.055, bar_y, bar_z}, gate_yaw), GP(g_base, {bx + 0.055, bar_y, bar_z}, gate_yaw), 0.098, 0.098, 24, brass)
			}
			add_sphere(&m, GP(g_base, {2.75, bar_y, bar_z}, gate_yaw), 0.094, 8, 16, brass)

			// Iron-strapped chiseled stone counterweight (strap Z <= 0.37 -> strictly inside collider v <= 0.55!)
			cw_c := GP(g_base, {-3.59, bar_y, bar_z}, gate_yaw)
			add_chiseled_stone_block(&m, cw_c, {0.40, 0.36, 0.35}, gate_yaw, stone_dark, false)
			add_beveled_box(&m, cw_c, {0.43, 0.095, 0.37}, gate_yaw, 0.008, slate_glz)
			add_beveled_box(&m, cw_c, {0.095, 0.39, 0.37}, gate_yaw, 0.008, slate_glz)

			for lx in ([2]f32{-2.25, 2.25}) {
				for lz in ([2]f32{0.52, -0.52}) {
					add_cylinder_between(&m, GP(g_base, {lx, 4.18, 0.0}, gate_yaw), GP(g_base, {lx, 4.18, lz}, gate_yaw), 0.036, 0.032, 8, dark_wood)
					add_arch_hanging_lantern(&m, GP(g_base, {lx, 4.18, lz}, gate_yaw), 0.22, 0.24, gate_yaw, dark_wood, brass, lantern_em, cinn_matte)
				}
			}

			// Pass-4 Zenith Tall Imperial Pass Banner Mast & Billowing 24x40 Wind-Rippled Silk Standard + Subdivided Swallowtails!
			mast_x: f32 = 5.15
			mast_b := GP(g_base, {mast_x, 0, 0.2}, gate_yaw)
			mast_b.y = terrain_height(mast_b.x, mast_b.z) - 0.58
			add_cylinder_between(&m, mast_b, GP(g_base, {mast_x, 6.2, 0.2}, gate_yaw), 0.105, 0.060, 10, dark_wood)
			add_cone(&m, GP(g_base, {mast_x, 6.2, 0.2}, gate_yaw), 0.12, 0.34, 8, brass)
			add_box(&m, GP(g_base, {mast_x + 0.45, 5.72, 0.2}, gate_yaw), {0.96, 0.06, 0.06}, gate_yaw, dark_wood)
			{
				BU :: 24
				BT :: 40
				st_b := BU + 1
				bg_pos := make([]Vec3, (BU + 1) * (BT + 1), context.temp_allocator)
				bg_nrm := make([]Vec3, (BU + 1) * (BT + 1), context.temp_allocator)
				fwd_st := rot_y({0, 0, 1}, gate_yaw)
				for j in 0 ..= BT {
					t := f32(j) / f32(BT)
					s_pi := math.sin(math.PI * t)
					for i in 0 ..= BU {
						u := f32(i) / f32(BU)
						xx := mast_x + 0.12 + 0.02 * t + (0.68 - 0.04 * t) * u
						yy := 5.70 - 2.10 * t
						zz := 0.20 + 0.02 * t + 0.22 * t * math.sin(2.8 * t) + s_pi * (0.098 * math.sin(6.2 * t + 4.8 * u) + 0.027 * math.sin(13.0 * u - 8.0 * t))
						bg_pos[j * st_b + i] = GP(g_base, {xx, yy, zz}, gate_yaw)
					}
				}
				for j in 0 ..= BT {
					j0, j1 := max(j - 1, 0), min(j + 1, BT)
					for i in 0 ..= BU {
						i0, i1 := max(i - 1, 0), min(i + 1, BU)
						dt := bg_pos[j1 * st_b + i] - bg_pos[j0 * st_b + i]
						du := bg_pos[j * st_b + i1] - bg_pos[j * st_b + i0]
						nr := vec3_cross(dt, du)
						if mesh_dot(nr, fwd_st) < 0 { nr = -nr }
						bg_nrm[j * st_b + i] = (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : fwd_st
					}
				}
				// Emit crisp double-sided cells with gold border & central gold imperial diamond!
				for j in 0 ..< BT {
					tc := (f32(j) + 0.5) / f32(BT)
					for i in 0 ..< BU {
						uc := (f32(i) + 0.5) / f32(BU)
						is_gold := (i == 0 || i == BU - 1 || j == 0 || j == BT - 1) || (abs(uc - 0.5) + 1.8 * abs(tc - 0.43) < 0.22)
						col := is_gold ? brass : cinn_matte
						k00 := j * st_b + i
						k10 := k00 + 1
						k11 := k00 + st_b + 1
						k01 := k00 + st_b
						p00, p10, p11, p01 := bg_pos[k00], bg_pos[k10], bg_pos[k11], bg_pos[k01]
						n00, n10, n11, n01 := bg_nrm[k00], bg_nrm[k10], bg_nrm[k11], bg_nrm[k01]
						if mesh_dot(vec3_cross(p10 - p00, p11 - p00), n00 + n10 + n11) >= 0 {
							add_quad_normals(&m, p00 + n00 * 0.001, p10 + n10 * 0.001, p11 + n11 * 0.001, p01 + n01 * 0.001, n00, n10, n11, n01, col)
							add_quad_normals(&m, p00 - n00 * 0.001, p01 - n01 * 0.001, p11 - n11 * 0.001, p10 - n10 * 0.001, -n00, -n01, -n11, -n10, col)
						} else {
							add_quad_normals(&m, p00 + n00 * 0.001, p01 + n01 * 0.001, p11 + n11 * 0.001, p10 + n10 * 0.001, n00, n01, n11, n10, col)
							add_quad_normals(&m, p00 - n00 * 0.001, p10 - n10 * 0.001, p11 - n11 * 0.001, p01 - n01 * 0.001, -n00, -n10, -n11, -n01, col)
						}
					}
				}
			}
			tail_w := math.sin(f32(2.8)) * 0.22
			t_a := GP(g_base, {mast_x + 0.14, 3.60, 0.22 + tail_w}, gate_yaw)
			t_b := GP(g_base, {mast_x + 0.40, 3.60, 0.22 + tail_w}, gate_yaw)
			t_c := GP(g_base, {mast_x + 0.18, 3.16, 0.24 + tail_w}, gate_yaw)
			t_d := GP(g_base, {mast_x + 0.52, 3.60, 0.22 + tail_w}, gate_yaw)
			t_e := GP(g_base, {mast_x + 0.78, 3.60, 0.22 + tail_w}, gate_yaw)
			t_f := GP(g_base, {mast_x + 0.74, 3.16, 0.24 + tail_w}, gate_yaw)
			// 12x12 barycentrically subdivided billowing double-sided crimson swallowtails (retaining exact t_c & t_f tassel anchors!)
			{
				emit_sub_tail :: proc(m: ^Mesh_Data, vA, vB, vC, fwd: Vec3, col: Vec4) {
					TN :: 12
					row_off: [TN + 1]int
					pts: [(TN + 1) * (TN + 2) / 2]Vec3
					cnt := 0
					for i in 0 ..= TN {
						row_off[i] = cnt
						for j in 0 ..= TN - i {
							a := f32(i) / f32(TN)
							b := f32(j) / f32(TN)
							c := 1.0 - a - b
							disp := 0.81 * a * b * c * math.sin(7.0 * b)
							pts[cnt] = vA * a + vB * b + vC * c + fwd * disp
							cnt += 1
						}
					}
					for i in 0 ..< TN {
						r0 := row_off[i]
						r1 := row_off[i + 1]
						cols := TN - i
						for j in 0 ..< cols {
							p0 := pts[r0 + j]
							p1 := pts[r0 + j + 1]
							p2 := pts[r1 + j]
							z2_emit_tri_flat(m, p0 + fwd * 0.0008, p1 + fwd * 0.0008, p2 + fwd * 0.0008,  fwd, col)
							z2_emit_tri_flat(m, p0 - fwd * 0.0008, p2 - fwd * 0.0008, p1 - fwd * 0.0008, -fwd, col)
							if j + 1 < cols {
								p3 := pts[r1 + j + 1]
								z2_emit_tri_flat(m, p1 + fwd * 0.0008, p3 + fwd * 0.0008, p2 + fwd * 0.0008,  fwd, col)
								z2_emit_tri_flat(m, p1 - fwd * 0.0008, p2 - fwd * 0.0008, p3 - fwd * 0.0008, -fwd, col)
							}
						}
					}
				}
				fwd_t := rot_y({0, 0, 1}, gate_yaw)
				emit_sub_tail(&m, t_a, t_b, t_c, fwd_t, cinn_matte)
				emit_sub_tail(&m, t_d, t_e, t_f, fwd_t, cinn_matte)
			}
			add_box(&m, GP(g_base, {mast_x + 0.46, 3.60, 0.22 + tail_w}, gate_yaw), {0.72, 0.05, 0.05}, gate_yaw, brass)
			// Pass-3 Twin 3-Strand Braided Crimson Silk Pennant Tassels hanging from swallowtail tips t_c & t_f!
			{
				cinn_deep := Vec4{0.48, 0.055, 0.035, MAT_MATTE}
				for anc in ([2]Vec3{t_c, t_f}) {
					add_cylinder(&m, anc - Vec3{0, 0.014, 0}, 0.022, 0.022, 0.028, 12, brass)
					for k in 0 ..< 3 {
						tp: [25]Vec3
						tr: [25]f32
						for ti in 0 ..= 24 {
							t := f32(ti) / 24.0
							a := 4.0 * math.TAU * t + f32(k) * math.TAU / 3.0
							tp[ti] = anc + rot_y({0.012 * math.cos(a) + 0.018 * t * t, -0.192 * t, 0.012 * math.sin(a)}, gate_yaw)
							tr[ti] = 0.0065
						}
						add_tube_path(&m, tp[:], tr[:], 6, (k == 1) ? cinn_deep : cinn_matte, true)
					}
					fr_root := anc + rot_y({0.018, -0.188, 0}, gate_yaw)
					for fi in 0 ..< 10 {
						a := f32(fi) * math.TAU / 10.0
						add_cylinder_between(&m, fr_root, fr_root + rot_y({0.032 * math.cos(a), -0.096, 0.032 * math.sin(a)}, gate_yaw), 0.006, 0.003, 6, cinn_matte, true)
					}
				}
			}

			// Grounded inscribed Toll Gate stele marker beneath the arch
			add_grounded_box(&m, pos, 0.84, 0.54, pos.y + 0.31, pos.y - 0.58, gate_yaw, stone_dark)
			add_beveled_box(&m, pos + Vec3{0, 0.96, 0}, {0.58, 1.32, 0.22}, gate_yaw, 0.018, stone_col)
			add_beveled_box(&m, pos + Vec3{0, 1.66, 0}, {0.50, 0.20, 0.22}, gate_yaw, 0.016, stone_trim)

			// Pass-5 Singularity: Twin flanking Qing stone Guardian Lions (shishi) on lotus pedestals
			// strictly outside the 3.25m road + open-shutter customs guard booth craft!
			s2_add_pass_guardian_lions(&m, g_base, gate_yaw)
			s2_add_pass_guard_booth_craft(&m, b_base, pk_b, gate_yaw)

		case:
			add_cylinder(&m, pos + Vec3{0, -0.58, 0}, 0.36, 0.28, 0.94, 8, stone_col)
			add_cylinder(&m, pos + Vec3{0, 0.36, 0}, 0.24, 0.16, 0.28, 8, stone_dark)
			add_sphere(&m, pos + Vec3{0, 0.72, 0}, 0.11, 5, 6, ember_glow)
		}
	}

	return m
}


// =========================================================================
// TEAM S2 PASS-5 SINGULARITY ARCHITECTURE & LANDMARK SCULPTORS (APPEND-ONLY)
// =========================================================================

// Safe oriented closed-loop elliptical/circular tube sweep with periodic modulo seam & outward normals.
@(private="file")
s2_emit_closed_tube :: proc(m: ^Mesh_Data, pts: []Vec3, r: f32, sides: int, col: Vec4) {
	n := len(pts)
	if n < 3 || sides < 3 || r < 1e-5 {
		return
	}
	rads := make([]f32, n + 1, context.temp_allocator)
	loop := make([]Vec3, n + 1, context.temp_allocator)
	for i in 0 ..< n {
		loop[i] = pts[i]
		rads[i] = r
	}
	loop[n] = pts[0]
	rads[n] = r
	add_tube_path(m, loop[:], rads[:], sides, col, false)
}

// Safe single-pole ellipsoid aligned to an arbitrary orthonormal basis (ax_x, ax_y, ax_z).
@(private="file")
s2_emit_ellip_basis :: proc(
	m: ^Mesh_Data,
	center, radii, ax_x, ax_y, ax_z: Vec3,
	lon_segs, lat_bands: int,
	col: Vec4,
) {
	if lon_segs < 3 || lat_bands < 2 {
		return
	}
	if radii.x < 1e-5 || radii.y < 1e-5 || radii.z < 1e-5 {
		return
	}
	sp_pos := center - ax_y * radii.y
	np_pos := center + ax_y * radii.y
	sp_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{sp_pos, -ax_y, col, {0.5, 0.0}})
	np_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{np_pos,  ax_y, col, {0.5, 1.0}})
	rings := lat_bands - 1
	rb := u32(len(m.verts))
	for ri in 0 ..< rings {
		phi := -math.PI * 0.5 + math.PI * f32(ri + 1) / f32(lat_bands)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< lon_segs {
			a := math.TAU * f32(s) / f32(lon_segs)
			ca, sa := math.cos(a), math.sin(a)
			lx, ly, lz := ca * cy * radii.x, sy * radii.y, sa * cy * radii.z
			pos := center + ax_x * lx + ax_y * ly + ax_z * lz
			nrm := vec3_norm(ax_x * (lx / (radii.x * radii.x)) + ax_y * (ly / (radii.y * radii.y)) + ax_z * (lz / (radii.z * radii.z)))
			append(&m.verts, Vertex3D{pos, nrm, col, {f32(s) / f32(lon_segs), f32(ri + 1) / f32(lat_bands)}})
		}
	}
	st := u32(lon_segs)
	for s in 0 ..< lon_segs {
		sn := (s + 1) % lon_segs
		a0, a1 := rb + u32(s), rb + u32(sn)
		if mesh_dot(vec3_cross(m.verts[a0].pos - sp_pos, m.verts[a1].pos - sp_pos), -ax_y) >= 0 {
			append(&m.indices, sp_idx, a0, a1)
		} else {
			append(&m.indices, sp_idx, a1, a0)
		}
	}
	for ri in 0 ..< rings - 1 {
		r0 := rb + u32(ri) * st
		r1 := rb + u32(ri + 1) * st
		for s in 0 ..< lon_segs {
			sn := (s + 1) % lon_segs
			ia, ib, ic, id := r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r1 + u32(s)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}
	top_r := rb + u32(rings - 1) * st
	for s in 0 ..< lon_segs {
		sn := (s + 1) % lon_segs
		b0, b1 := top_r + u32(s), top_r + u32(sn)
		if mesh_dot(vec3_cross(m.verts[b1].pos - np_pos, m.verts[b0].pos - np_pos), ax_y) >= 0 {
			append(&m.indices, np_idx, b1, b0)
		} else {
			append(&m.indices, np_idx, b0, b1)
		}
	}
}

// Safe oriented multi-band lathe around +Y with yaw rotation and smooth analytic normals.
@(private="file")
s2_emit_lathe_banded :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	yaw: f32,
	prof: [][2]f32,
	cols: []Vec4,
	segs: int,
	cap_bot, cap_top: bool,
) {
	n_pts := len(prof)
	if n_pts < 2 || segs < 3 || len(cols) == 0 {
		return
	}
	for bi in 0 ..< n_pts - 1 {
		r0, y0 := prof[bi][0], prof[bi][1]
		r1, y1 := prof[bi + 1][0], prof[bi + 1][1]
		dr := r1 - r0
		dy := y1 - y0
		if dr * dr + dy * dy < 1e-12 {
			continue
		}
		col := cols[bi % len(cols)]
		off := u32(len(m.verts))
		for s in 0 ..< segs {
			a := math.TAU * f32(s) / f32(segs)
			ca, sa := math.cos(a), math.sin(a)
			p0 := base + rot_y({r0 * ca, y0, r0 * sa}, yaw)
			p1 := base + rot_y({r1 * ca, y1, r1 * sa}, yaw)
			n := vec3_norm(rot_y({dy * ca, -dr, dy * sa}, yaw))
			append(&m.verts,
				Vertex3D{p0, n, col, {f32(s) / f32(segs), 0}},
				Vertex3D{p1, n, col, {f32(s) / f32(segs), 1}},
			)
		}
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			ia := off + u32(s * 2)
			ib := ia + 1
			ic := off + u32(sn * 2 + 1)
			id := off + u32(sn * 2)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}
	if cap_bot && prof[0][0] > 0.001 {
		r, y := prof[0][0], prof[0][1]
		c_col := cols[0]
		ctr := base + Vec3{0, y, 0}
		for s in 0 ..< segs {
			a0 := math.TAU * f32(s) / f32(segs)
			a1 := math.TAU * f32((s + 1) % segs) / f32(segs)
			p0 := base + rot_y({r * math.cos(a0), y, r * math.sin(a0)}, yaw)
			p1 := base + rot_y({r * math.cos(a1), y, r * math.sin(a1)}, yaw)
			z2_emit_tri_flat(m, ctr, p0, p1, {0, -1, 0}, c_col)
		}
	}
	if cap_top && prof[n_pts - 1][0] > 0.001 {
		r, y := prof[n_pts - 1][0], prof[n_pts - 1][1]
		c_col := cols[(n_pts - 2) % len(cols)]
		ctr := base + Vec3{0, y, 0}
		for s in 0 ..< segs {
			a0 := math.TAU * f32(s) / f32(segs)
			a1 := math.TAU * f32((s + 1) % segs) / f32(segs)
			p0 := base + rot_y({r * math.cos(a0), y, r * math.sin(a0)}, yaw)
			p1 := base + rot_y({r * math.cos(a1), y, r * math.sin(a1)}, yaw)
			z2_emit_tri_flat(m, ctr, p1, p0, {0, 1, 0}, c_col)
		}
	}
}

// =========================================================================
// 1. 12 SWIMMING 3D SICHUAN KOI FISH (JINLI) IN CALM BRIDGE/PIER RIVER EDDY
// =========================================================================
@(private="file")
s2_emit_river_jinli :: proc(m: ^Mesh_Data) {
	b_cx, b_rz, b_yaw := bridge_frame()
	placements := [12][5]f32{
		{ 7.48, 7.12, 0.34, 0.76, 0.195},
		{ 8.40, 7.55, 0.62, 0.68, 0.215},
		{ 9.28, 8.04, 0.87, 0.82, 0.205},
		{ 9.65, 9.01, 1.72, 0.71, 0.185},
		{ 9.13, 9.88, 2.41, 0.74, 0.230},
		{ 8.12, 9.66, 3.02, 0.83, 0.210},
		{ 7.22, 9.02, 3.78, 0.65, 0.190},
		{ 7.60, 8.15, 5.14, 0.72, 0.205},
		{10.38, 8.20, 1.13, 0.69, 0.195},
		{10.72, 9.35, 2.02, 0.79, 0.220},
		{ 6.78, 6.38, 0.28, 0.67, 0.200},
		{ 7.85, 6.12, 0.49, 0.75, 0.215},
	}

	pal_V := Vec3{1.000, 0.165, 0.032} // bright vermilion-orange
	pal_W := Vec3{0.985, 0.942, 0.810} // warm porcelain white
	pal_G := Vec3{1.000, 0.655, 0.125} // golden-yamabuki
	pal_K := Vec3{0.038, 0.045, 0.062} // ink-black sumi

	koi_spine :: proc(O, F, S, U: Vec3, L, p, t: f32) -> Vec3 {
		return O + (F * (0.5 - t) + S * (0.102 * math.sin(4.65 * t + p) * t) + U * (0.018 * math.sin(3.8 * t + p))) * L
	}

	koi_frame :: proc(O, F, S, U: Vec3, L, p, t: f32) -> (C, T, B, H: Vec3) {
		C = koi_spine(O, F, S, U, L, p, t)
		c0 := koi_spine(O, F, S, U, L, p, max(t - 0.002, f32(0.0)))
		c1 := koi_spine(O, F, S, U, L, p, min(t + 0.002, f32(1.0)))
		T = vec3_norm(c0 - c1)
		B = vec3_norm(vec3_cross(T, U))
		H = vec3_norm(vec3_cross(B, T))
		return
	}

	emit_fin_grid :: proc(
		m: ^Mesh_Data,
		grid: [][13]Vec3,
		pal_G, pal_W: Vec3,
	) {
		NU :: 16
		NV :: 12
		st := NV + 1
		n_pts := (NU + 1) * st
		nrms := make([]Vec3, n_pts, context.temp_allocator)
		for i in 0 ..= NU {
			i0, i1 := max(i - 1, 0), min(i + 1, NU)
			for j in 0 ..= NV {
				j0, j1 := max(j - 1, 0), min(j + 1, NV)
				du := grid[i1][j] - grid[i0][j]
				dv := grid[i][j1] - grid[i][j0]
				cr := vec3_cross(du, dv)
				l2 := mesh_dot(cr, cr)
				nrms[i * st + j] = (l2 > 1e-14) ? (cr / math.sqrt(l2)) : Vec3{0, 1, 0}
			}
		}
		f_base := u32(len(m.verts))
		for i in 0 ..= NU {
			u := f32(i) / f32(NU)
			for j in 0 ..= NV {
				v := 2.0 * f32(j) / f32(NV) - 1.0
				rgb := lerp_vec3(pal_G, pal_W, 0.25 + 0.68 * u) * (0.86 + 0.14 * math.cos(6.0 * math.PI * v))
				vc := Vec4{clamp(rgb.x, 0, 1), clamp(rgb.y, 0, 1), clamp(rgb.z, 0, 1), MAT_GLAZED}
				append(&m.verts, Vertex3D{grid[i][j], nrms[i * st + j], vc, {u, 0.5 * (v + 1.0)}})
			}
		}
		b_base := u32(len(m.verts))
		for i in 0 ..= NU {
			u := f32(i) / f32(NU)
			for j in 0 ..= NV {
				v := 2.0 * f32(j) / f32(NV) - 1.0
				rgb := lerp_vec3(pal_G, pal_W, 0.25 + 0.68 * u) * (0.86 + 0.14 * math.cos(6.0 * math.PI * v))
				vc := Vec4{clamp(rgb.x, 0, 1), clamp(rgb.y, 0, 1), clamp(rgb.z, 0, 1), MAT_GLAZED}
				append(&m.verts, Vertex3D{grid[i][j], -nrms[i * st + j], vc, {u, 0.5 * (v + 1.0)}})
			}
		}
		for i in 0 ..< NU {
			for j in 0 ..< NV {
				o00 := u32(i * st + j)
				o10 := o00 + u32(st)
				o11 := o10 + 1
				o01 := o00 + 1
				pa, pb, pc := grid[i][j], grid[i + 1][j], grid[i + 1][j + 1]
				nref := nrms[o00] + nrms[o10] + nrms[o11]
				if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
					append(&m.indices, f_base + o00, f_base + o10, f_base + o11, f_base + o00, f_base + o11, f_base + o01)
					append(&m.indices, b_base + o00, b_base + o01, b_base + o11, b_base + o00, b_base + o11, b_base + o10)
				} else {
					append(&m.indices, f_base + o00, f_base + o01, f_base + o11, f_base + o00, f_base + o11, f_base + o10)
					append(&m.indices, b_base + o00, b_base + o10, b_base + o11, b_base + o00, b_base + o11, b_base + o01)
				}
			}
		}
	}

	for pl, fi in placements {
		x, z, yaw, L, depth := pl[0], pl[1], pl[2], pl[3], pl[4]
		F := Vec3{math.cos(yaw), 0, math.sin(yaw)}
		S := Vec3{-F.z, 0, F.x}
		U := Vec3{0, 1, 0}

		// Verify depth cleanly submerged (< -0.375) and clear above riverbed (+0.12m clearance for full body + fins)
		bed_max := rendered_terrain_height(x, z, b_cx, b_rz, b_yaw)
		for check_t in ([3]f32{0.0, 0.5, 1.0}) {
			cp := Vec3{x, 0, z} + F * (L * (0.5 - check_t))
			bed_max = max(bed_max, rendered_terrain_height(cp.x, cp.z, b_cx, b_rz, b_yaw))
		}
		max_body_r := L * 0.168
		oy := -0.35 - depth
		if oy + max_body_r > -0.375 {
			oy = -0.375 - max_body_r
		}
		if oy - max_body_r < bed_max + 0.045 {
			continue
		}
		O := Vec3{x, oy, z}
		p := 2.399963 * f32(fi)

		// 1. Sculpted 48-ring x 32-azimuth Koi Body with scale glint & Kohaku/Yamabuki/Showa markings
		RINGS :: 48
		AZ    :: 32
		body_p := make([][AZ]Vec3, RINGS, context.temp_allocator)
		body_c := make([]Vec3, RINGS, context.temp_allocator)
		body_v := make([][AZ]Vec4, RINGS, context.temp_allocator)

		for j in 0 ..< RINGS {
			t := f32(j + 1) / f32(RINGS + 1)
			C, _, B, H := koi_frame(O, F, S, U, L, p, t)
			body_c[j] = C
			r := L * math.sqrt(max(f32(0.0), 4.0 * t * (1.0 - t))) * (0.150 - 0.096 * t + 0.016 * math.cos(5.7 * t - 1.4))
			for k in 0 ..< AZ {
				a := math.TAU * f32(k) / f32(AZ)
				ca, sa := math.cos(a), math.sin(a)
				body_p[j][k] = C + B * (r * ca) + H * (r * 1.12 * sa)

				q := math.sin(19.0 * t + 2.2 * ca + p) + 0.58 * math.cos(31.0 * t - 3.0 * sa + p) + 0.24 * math.sin(47.0 * t + 4.0 * a)
				rgb := pal_W
				switch fi % 3 {
				case 0:
					rgb = (q > 1.04) ? pal_W : pal_V
				case 1:
					rgb = (q > 0.25) ? pal_G : pal_W
				case 2:
					if q > 0.32 {
						rgb = pal_V
					} else if q < -0.83 {
						rgb = pal_K
					} else {
						rgb = pal_W
					}
				}
				if t < 0.235 && sa > 0.44 {
					rgb = pal_V
				}
				if sa < -0.48 {
					rgb = lerp_vec3(rgb, pal_W, 0.65)
				}
				glint := 0.94 + 0.06 * math.cos(14.0 * a + 2.4 * math.sin(83.0 * t))
				body_v[j][k] = {clamp(rgb.x * glint, 0, 1), clamp(rgb.y * glint, 0, 1), clamp(rgb.z * glint, 0, 1), MAT_GLAZED}
			}
		}

		c_snout, t_snout, _, _ := koi_frame(O, F, S, U, L, p, 0.0)
		c_tail, t_tail, _, _ := koi_frame(O, F, S, U, L, p, 1.0)
		snout_col := Vec4{pal_V.x, pal_V.y, pal_V.z, MAT_GLAZED}
		tail_col  := Vec4{pal_W.x, pal_W.y, pal_W.z, MAT_GLAZED}

		snout_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_snout, t_snout, snout_col, {0.5, 0.0}})
		tail_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_tail, -t_tail, tail_col, {0.5, 1.0}})
		rb := u32(len(m.verts))
		for j in 0 ..< RINGS {
			j0, j1 := max(j - 1, 0), min(j + 1, RINGS - 1)
			for k in 0 ..< AZ {
				kp, kn := (k + AZ - 1) % AZ, (k + 1) % AZ
				da := body_p[j][kn] - body_p[j][kp]
				dt := body_p[j1][k] - body_p[j0][k]
				cr := vec3_cross(da, dt)
				out_r := body_p[j][k] - body_c[j]
				if mesh_dot(cr, out_r) < 0 {
					cr = -cr
				}
				n := (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : vec3_norm(out_r)
				append(&m.verts, Vertex3D{body_p[j][k], n, body_v[j][k], {f32(k) / f32(AZ), f32(j + 1) / f32(RINGS + 1)}})
			}
		}
		// Snout fan
		for k in 0 ..< AZ {
			kn := (k + 1) % AZ
			a0, a1 := rb + u32(k), rb + u32(kn)
			if mesh_dot(vec3_cross(m.verts[a0].pos - c_snout, m.verts[a1].pos - c_snout), t_snout) >= 0 {
				append(&m.indices, snout_idx, a0, a1)
			} else {
				append(&m.indices, snout_idx, a1, a0)
			}
		}
		// Body rings
		for j in 0 ..< RINGS - 1 {
			r0 := rb + u32(j * AZ)
			r1 := rb + u32((j + 1) * AZ)
			for k in 0 ..< AZ {
				kn := (k + 1) % AZ
				ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		// Peduncle fan
		last_r := rb + u32((RINGS - 1) * AZ)
		for k in 0 ..< AZ {
			kn := (k + 1) % AZ
			b0, b1 := last_r + u32(k), last_r + u32(kn)
			if mesh_dot(vec3_cross(m.verts[b1].pos - c_tail, m.verts[b0].pos - c_tail), -t_tail) >= 0 {
				append(&m.indices, tail_idx, b1, b0)
			} else {
				append(&m.indices, tail_idx, b0, b1)
			}
		}

		// 2. Paired Flowing Pectoral Fins & Deeply Forked Swallowtail Caudal Fin (double-sided 16x12)
		fin_g: [17][13]Vec3
		ca_p, t_p, b_p, h_p := koi_frame(O, F, S, U, L, p, 0.36)
		for s_f in ([2]f32{-1.0, 1.0}) {
			for i in 0 ..= 16 {
				u := f32(i) / 16.0
				for j in 0 ..= 12 {
					v := 2.0 * f32(j) / 12.0 - 1.0
					d := 0.25 - 0.085 * math.exp(-19.0 * v * v)
					off := b_p * (s_f * (0.090 + u * d)) -
						t_p * (0.035 + 0.135 * u + 0.067 * v * (0.38 + u)) +
						h_p * (-0.018 + 0.032 * u * math.sin(4.0 * u + p) + 0.009 * v)
					fin_g[i][j] = ca_p + off * L
				}
			}
			emit_fin_grid(m, fin_g[:], pal_G, pal_W)
		}
		ca_c, t_c, b_c, h_c := koi_frame(O, F, S, U, L, p, 0.925)
		for i in 0 ..= 16 {
			u := f32(i) / 16.0
			for j in 0 ..= 12 {
				v := 2.0 * f32(j) / 12.0 - 1.0
				d := 0.32 - 0.135 * math.exp(-13.0 * v * v)
				off := -t_c * (u * d) +
					b_c * (0.105 * u * u * math.sin(p + 1.7 * u) + 0.055 * v * u) +
					h_c * (v * (0.024 + 0.154 * u) + 0.014 * math.sin(4.0 * u + p) * u)
				fin_g[i][j] = ca_c + off * L
			}
		}
		emit_fin_grid(m, fin_g[:], pal_G, pal_W)

		// 3. Paired Sculpted Glossy Koi Eyes (12x8 ellipsoids w/ gold iris, dark pupil & top glint)
		ce_o, te_o, be_o, he_o := koi_frame(O, F, S, U, L, p, 0.145)
		for s_e in ([2]f32{-1.0, 1.0}) {
			ec := ce_o + be_o * (s_e * 0.091 * L) + he_o * (0.033 * L)
			er := Vec3{0.021, 0.017, 0.018} * L
			s2_emit_ellip_basis(m, ec, er, te_o, be_o * s_e, he_o, 12, 8, {pal_G.x, pal_G.y, pal_G.z, MAT_GLAZED})
			s2_emit_ellip_basis(m, ec + be_o * (s_e * 0.012 * L), er * 0.56, te_o, be_o * s_e, he_o, 10, 6, {pal_K.x, pal_K.y, pal_K.z, MAT_GLAZED})
		}
	}
}

// =========================================================================
// 2. NORTHERN PASS IMPERIAL DRAGON & GILDED CALLIGRAPHY TABLET ("TIAN MEN GUAN")
// =========================================================================
@(private="file")
s2_add_pass_dragon_tablet :: proc(m: ^Mesh_Data, g_base: Vec3, gate_yaw: f32, brass, bronze_col: Vec4) {
	P :: proc(b, q: Vec3, yaw: f32) -> Vec3 { return b + rot_y(q, yaw) }
	L_lacq := Vec4{0.105, 0.012, 0.018, MAT_GLAZED}
	J_jade := Vec4{0.860, 0.940, 0.800, MAT_GLAZED}
	G := brass
	B := bronze_col

	// 1. Deep crimson-black lacquered Imperial tablet panel
	add_beveled_box(m, P(g_base, {0, 4.38, 0.527}, gate_yaw), {2.116, 0.342, 0.060}, gate_yaw, 0.012, L_lacq)

	// 2. Swept 96-station molded rounded-rectangle gilt & bronze outer frame
	{
		ST_N :: 96
		hx_r: f32 = 1.046
		hy_r: f32 = 0.161
		cr_r: f32 = 0.038
		fx_pt: [ST_N]f32
		fy_pt: [ST_N]f32
		nx_in: [ST_N]f32
		ny_in: [ST_N]f32
		idx := 0
		// 4 corners x 16 samples + 4 straights x 8 samples = 96 stations
		corners := [4][3]f32{
			{ hx_r - cr_r,  hy_r - cr_r, 0.0},
			{-hx_r + cr_r,  hy_r - cr_r, math.PI * 0.5},
			{-hx_r + cr_r, -hy_r + cr_r, math.PI},
			{ hx_r - cr_r, -hy_r + cr_r, math.PI * 1.5},
		}
		for c_i in 0 ..< 4 {
			cx, cy, a0 := corners[c_i][0], corners[c_i][1], corners[c_i][2]
			for s in 0 ..< 16 {
				a := a0 + math.PI * 0.5 * f32(s) / 16.0
				ca, sa := math.cos(a), math.sin(a)
				fx_pt[idx] = cx + cr_r * ca
				fy_pt[idx] = cy + cr_r * sa
				nx_in[idx] = -ca
				ny_in[idx] = -sa
				idx += 1
			}
			cn := (c_i + 1) % 4
			ae := a0 + math.PI * 0.5
			cae, sae := math.cos(ae), math.sin(ae)
			x_start := cx + cr_r * cae
			y_start := cy + cr_r * sae
			x_end := corners[cn][0] + cr_r * cae
			y_end := corners[cn][1] + cr_r * sae
			for s in 0 ..< 8 {
				t := f32(s) / 8.0
				fx_pt[idx] = lerp_f32(x_start, x_end, t)
				fy_pt[idx] = lerp_f32(y_start, y_end, t)
				nx_in[idx] = -cae
				ny_in[idx] = -sae
				idx += 1
			}
		}
		fprof := [8][2]f32{
			{0.000, 0.547}, {0.004, 0.562}, {0.009, 0.570}, {0.015, 0.572},
			{0.021, 0.567}, {0.025, 0.561}, {0.029, 0.565}, {0.033, 0.555},
		}
		for pi in 0 ..< 7 {
			in0, z0 := fprof[pi][0], fprof[pi][1]
			in1, z1 := fprof[pi + 1][0], fprof[pi + 1][1]
			col := (pi % 2 == 0) ? G : B
			din := in1 - in0
			dz := z1 - z0
			for s in 0 ..< ST_N {
				sn := (s + 1) % ST_N
				p00 := P(g_base, {fx_pt[s]  + nx_in[s]  * in0, 4.38 + fy_pt[s]  + ny_in[s]  * in0, z0}, gate_yaw)
				p01 := P(g_base, {fx_pt[sn] + nx_in[sn] * in0, 4.38 + fy_pt[sn] + ny_in[sn] * in0, z0}, gate_yaw)
				p11 := P(g_base, {fx_pt[sn] + nx_in[sn] * in1, 4.38 + fy_pt[sn] + ny_in[sn] * in1, z1}, gate_yaw)
				p10 := P(g_base, {fx_pt[s]  + nx_in[s]  * in1, 4.38 + fy_pt[s]  + ny_in[s]  * in1, z1}, gate_yaw)
				nm_in := vec3_norm({nx_in[s] + nx_in[sn], ny_in[s] + ny_in[sn], 0})
				en := vec3_norm(rot_y({-nm_in.x * dz, -nm_in.y * dz, max(din, f32(0.002))}, gate_yaw))
				z2_emit_quad_flat(m, p00, p01, p11, p10, en, col)
			}
		}
	}

	// 3. Raised 3D Gilded Imperial Brush Calligraphy ("Tian Men Guan", traditional right-to-left)
	emit_tablet_stroke :: proc(m: ^Mesh_Data, g_base: Vec3, yaw, cx, base_r: f32, coords: [][2]f32, col: Vec4) {
		n_seg := len(coords) - 1
		if n_seg < 1 {
			return
		}
		SUB :: 6
		total := n_seg * SUB + 1
		pts := make([]Vec3, total, context.temp_allocator)
		rads := make([]f32, total, context.temp_allocator)
		k := 0
		for si in 0 ..< n_seg {
			a := coords[si]
			b := coords[si + 1]
			steps := (si == n_seg - 1) ? (SUB + 1) : SUB
			for j in 0 ..< steps {
				u := f32(j) / f32(SUB)
				gx := lerp_f32(a[0], b[0], u)
				gy := lerp_f32(a[1], b[1], u)
				t_all := f32(k) / f32(max(total - 1, 1))
				pts[k] = g_base + rot_y({cx + 0.011 * (gx - 10.0), 4.38 + 0.011 * (10.0 - gy), 0.562}, yaw)
				rads[k] = base_r * (0.66 + 0.34 * math.sin(math.PI * t_all))
				k += 1
			}
		}
		add_tube_path(m, pts[:k], rads[:k], 10, col, true)
	}

	// Glyph 1 (right, x=+0.292): Tian
	t1 := [2][2]f32{{3, 3}, {17, 3}}
	t2 := [2][2]f32{{1, 9}, {19, 9}}
	t3 := [5][2]f32{{10, 3}, {10, 8}, {9, 12}, {6, 16}, {1, 19}}
	t4 := [4][2]f32{{10, 9}, {13, 14}, {16, 17}, {19, 18}}
	emit_tablet_stroke(m, g_base, gate_yaw, 0.292, 0.0062, t1[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, 0.292, 0.0062, t2[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, 0.292, 0.0062, t3[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, 0.292, 0.0062, t4[:], G)

	// Shared outer gate radical for Men (x=0.0) & Guan (x=-0.292)
	m1 := [5][2]f32{{2, 19}, {2, 1}, {9, 1}, {9, 8}, {2, 8}}
	m2 := [2][2]f32{{2, 4}, {9, 4}}
	m3 := [5][2]f32{{11, 8}, {11, 1}, {18, 1}, {18, 19}, {15, 18}}
	m4 := [2][2]f32{{11, 4}, {18, 4}}
	m5 := [2][2]f32{{11, 8}, {18, 8}}
	for cx in ([2]f32{0.0, -0.292}) {
		emit_tablet_stroke(m, g_base, gate_yaw, cx, 0.0058, m1[:], G)
		emit_tablet_stroke(m, g_base, gate_yaw, cx, 0.0054, m2[:], G)
		emit_tablet_stroke(m, g_base, gate_yaw, cx, 0.0058, m3[:], G)
		emit_tablet_stroke(m, g_base, gate_yaw, cx, 0.0054, m4[:], G)
		emit_tablet_stroke(m, g_base, gate_yaw, cx, 0.0054, m5[:], G)
	}
	// Inner strokes for Guan (left, x=-0.292)
	g1 := [5][2]f32{{7, 9}, {5, 11}, {8, 11}, {5, 14}, {9, 13}}
	g2 := [5][2]f32{{14, 9}, {12, 11}, {15, 11}, {12, 14}, {16, 13}}
	g3 := [3][2]f32{{5, 15}, {5, 17}, {8, 17}}
	g4 := [3][2]f32{{8, 15}, {8, 18}, {6, 19}}
	g5 := [2][2]f32{{12, 15}, {12, 19}}
	g6 := [3][2]f32{{12, 17}, {15, 17}, {15, 15}}
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g1[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g2[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g3[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g4[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g5[:], G)
	emit_tablet_stroke(m, g_base, gate_yaw, -0.292, 0.0042, g6[:], G)

	// 4. Twin Mirrored Sculpted Coiled Gilded Relief Dragons (160x16 bodies + 48 scale arches + heads/horns/whiskers!)
	dragon_pt :: proc(s, t: f32) -> Vec3 {
		a := 2.35 * math.TAU * t + 0.35
		return {
			s * (0.748 + (0.207 - 0.096 * t) * math.cos(a)),
			4.38 + (0.087 - 0.034 * t) * math.sin(a),
			0.573 + 0.012 * math.sin(2.0 * a),
		}
	}
	for s in ([2]f32{-1.0, 1.0}) {
		DN :: 160
		d_pts := make([]Vec3, DN + 1, context.temp_allocator)
		d_rad := make([]f32, DN + 1, context.temp_allocator)
		for i in 0 ..= DN {
			t := f32(i) / f32(DN)
			d_pts[i] = P(g_base, dragon_pt(s, t), gate_yaw)
			d_rad[i] = 0.009 + 0.022 * math.sqrt(t)
		}
		add_tube_path(m, d_pts[:], d_rad[:], 16, G, true)

		// Two bronze mounting bosses anchoring dragon coils cleanly into lacquer panel
		for bt in ([2]f32{0.30, 0.72}) {
			c_loc := dragon_pt(s, bt)
			add_cylinder_between(m, P(g_base, {c_loc.x, c_loc.y, 0.554}, gate_yaw), P(g_base, c_loc, gate_yaw), 0.022, 0.016, 16, B, true)
		}

		// 48 bronze dorsal scale arches wrapping each dragon coil
		F_loc := Vec3{0, 0, 1}
		for k in 0 ..< 48 {
			t := 0.12 + 0.84 * f32(k) / 47.0
			C := dragon_pt(s, t)
			C_m := dragon_pt(s, max(t - 0.003, f32(0.0)))
			C_p := dragon_pt(s, min(t + 0.003, f32(1.0)))
			T := vec3_norm(C_p - C_m)
			U_s := vec3_norm(vec3_cross(F_loc, T))
			V_s := vec3_cross(T, U_s)
			rr := 0.009 + 0.022 * math.sqrt(t)
			sc_pts: [9]Vec3
			sc_rad: [9]f32
			for j in 0 ..= 8 {
				q := 2.0 * f32(j) / 8.0 - 1.0
				loc := C + T * (0.012 * (1.0 - q * q)) + U_s * (0.79 * rr * q) + V_s * (rr * (0.97 - 0.32 * q * q))
				sc_pts[j] = P(g_base, loc, gate_yaw)
				sc_rad[j] = 0.0023
			}
			add_tube_path(m, sc_pts[:], sc_rad[:], 6, B, true)
		}

		// Neck sweep connecting coil tip to sculpted dragon head
		H_loc := Vec3{s * 0.545, 4.397, 0.591}
		c_end := dragon_pt(s, 1.0)
		c_ctrl := Vec3{s * 0.615, 4.475, 0.589}
		nk_pts: [25]Vec3
		nk_rad: [25]f32
		for i in 0 ..= 24 {
			t := f32(i) / 24.0
			nk_pts[i] = P(g_base, quad_bezier(c_end, c_ctrl, H_loc, t), gate_yaw)
			nk_rad[i] = lerp_f32(0.030, 0.038, t)
		}
		add_tube_path(m, nk_pts[:], nk_rad[:], 16, G, true)

		// Sculpted gilded dragon skull, snout muzzle, jade eye & dark lacquer pupil
		z2_emit_ellipsoid(m, P(g_base, H_loc, gate_yaw), {0.058, 0.044, 0.034}, gate_yaw, 12, 24, G)
		z2_emit_ellipsoid(m, P(g_base, H_loc + {-s * 0.047, -0.012, 0.009}, gate_yaw), {0.035, 0.021, 0.024}, gate_yaw, 12, 24, G)
		z2_emit_ellipsoid(m, P(g_base, H_loc + {-s * 0.021,  0.012, 0.031}, gate_yaw), {0.010, 0.009, 0.006}, gate_yaw, 8, 16, J_jade)
		z2_emit_ellipsoid(m, P(g_base, H_loc + {-s * 0.024,  0.012, 0.036}, gate_yaw), {0.004, 0.004, 0.004}, gate_yaw, 6, 12, L_lacq)

		// Swept gilded dragon horns & flowing whiskers
		for h in 0 ..< 2 {
			fh := f32(h)
			hn_pts: [25]Vec3
			hn_rad: [25]f32
			for i in 0 ..= 24 {
				t := f32(i) / 24.0
				loc := H_loc + {s * (0.008 + 0.077 * t), 0.024 + 0.050 * t - 0.012 * fh + 0.012 * math.sin(math.PI * t), 0.012 + 0.011 * fh}
				hn_pts[i] = P(g_base, loc, gate_yaw)
				hn_rad[i] = 0.009 - 0.007 * t
			}
			add_tube_path(m, hn_pts[:], hn_rad[:], 8, G, true)
		}
		for hw in ([2]f32{-1.0, 1.0}) {
			wk_pts: [33]Vec3
			wk_rad: [33]f32
			for i in 0 ..= 32 {
				t := f32(i) / 32.0
				loc := H_loc + {-s * (0.045 + 0.052 * t), -0.011 + hw * 0.026 * math.sin(1.6 * math.PI * t), 0.025 + 0.009 * t}
				wk_pts[i] = P(g_base, loc, gate_yaw)
				wk_rad[i] = 0.004 - 0.0025 * t
			}
			add_tube_path(m, wk_pts[:], wk_rad[:], 6, G, true)
		}
	}

	// 5. Luminous Central Jade Pearl Ornament w/ Gilded Halo Ring & Bronze Seat
	pearl_c := P(g_base, {0, 4.642, 0.530}, gate_yaw)
	z2_emit_ellipsoid(m, pearl_c, {0.055, 0.055, 0.048}, gate_yaw, 16, 32, J_jade)
	add_arch_torus(m, pearl_c, rot_y({1, 0, 0}, gate_yaw), {0, 1, 0}, 0.064, 0.007, 48, 10, G)
	add_cylinder_between(m, P(g_base, {0, 4.642, 0.465}, gate_yaw), pearl_c, 0.076, 0.060, 32, B, true)
}

// =========================================================================
// 3. TWIN SCULPTED QING STONE GUARDIAN LIONS (SHISHI) AT NORTHERN PASS GATE
// =========================================================================
@(private="file")
s2_add_pass_guardian_lions :: proc(m: ^Mesh_Data, g_base: Vec3, gate_yaw: f32) {
	jade  := Vec4{0.460, 0.510, 0.480, MAT_COBBLE}
	ash   := Vec4{0.310, 0.360, 0.340, MAT_COBBLE}
	ivory := Vec4{0.660, 0.670, 0.590, MAT_COBBLE}
	GP :: proc(b, q: Vec3, yaw: f32) -> Vec3 { return b + rot_y(q, yaw) }

	for s in ([2]f32{-1.0, 1.0}) {
		A := GP(g_base, {s * 4.18, 0, 2.45}, gate_yaw)
		// Guarantee strict >= 3.25m road corridor clearance even with full 0.56m pedestal half-width
		if abs(A.x - road_center_x(A.z)) < 3.85 {
			A.x = road_center_x(A.z) + s * 3.92
		}
		yaw := gate_yaw - s * 0.16

		// Sample 9x9 rotated pedestal footprint for deep zero-float grounding
		h_min := terrain_height(A.x, A.z)
		h_max := h_min
		for iz in -4 ..= 4 {
			for ix in -4 ..= 4 {
				wp := Vec3{A.x, 0, A.z} + rot_y({f32(ix) * 0.1475, 0, f32(iz) * 0.1475}, yaw)
				gh := terrain_height(wp.x, wp.z)
				h_min = min(h_min, gh)
				h_max = max(h_max, gh)
			}
		}
		L_base := Vec3{A.x, h_max, A.z}
		L :: proc(b, q: Vec3, yaw: f32) -> Vec3 { return b + rot_y(q, yaw) }

		// 1. Stepped Ash-Granite Sumeru Pedestal extending deeply below h_min
		add_grounded_box(m, L_base, 1.12, 1.12, h_max + 0.18, h_min - 0.58, yaw, ash)
		add_beveled_box(m, L(L_base, {0, 0.09, 0}, yaw), {1.12, 0.18, 1.12}, yaw, 0.035, ash)
		add_beveled_box(m, L(L_base, {0, 0.29, 0}, yaw), {0.94, 0.22, 0.94}, yaw, 0.021, ash)
		add_beveled_box(m, L(L_base, {0, 0.49, 0}, yaw), {1.08, 0.12, 1.08}, yaw, 0.024, jade)

		// 2. Two Staggered Rings x 20 Sculpted Curved Lotus Petals (40 petals!)
		for j in 0 ..< 2 {
			fj := f32(j)
			for i in 0 ..< 20 {
				a := math.TAU * (f32(i) + 0.5 * fj) / 20.0
				ca, sa := math.cos(a), math.sin(a)
				PK :: 10
				PL :: 8
				pg: [PK + 1][PL + 1]Vec3
				for k in 0 ..= PK {
					t := f32(k) / f32(PK)
					st := math.sin(math.PI * t)
					for l in 0 ..= PL {
						u := 2.0 * f32(l) / f32(PL) - 1.0
						R := 0.451 + 0.073 * st - 0.018 * u * u
						w := 0.071 * u * (0.12 + 0.88 * st)
						pg[k][l] = L(L_base, {R * ca - w * sa, 0.18 + 0.105 * fj + 0.19 * t, R * sa + w * ca}, yaw)
					}
				}
				out_r := rot_y({ca, 0.18, sa}, yaw)
				p_off := u32(len(m.verts))
				for k in 0 ..= PK {
					k0, k1 := max(k - 1, 0), min(k + 1, PK)
					for l in 0 ..= PL {
						l0, l1 := max(l - 1, 0), min(l + 1, PL)
						u_abs := abs(2.0 * f32(l) / f32(PL) - 1.0)
						col_p := mix_vec4(ivory, jade, smoothstep(0.15, 0.85, u_abs))
						col_p.w = MAT_COBBLE
						cr := vec3_cross(pg[k1][l] - pg[k0][l], pg[k][l1] - pg[k][l0])
						if mesh_dot(cr, out_r) < 0 { cr = -cr }
						n := (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : vec3_norm(out_r)
						append(&m.verts, Vertex3D{pg[k][l], n, col_p, {f32(l) / f32(PL), f32(k) / f32(PK)}})
					}
				}
				st_p := u32(PL + 1)
				for k in 0 ..< PK {
					for l in 0 ..< PL {
						ia := p_off + u32(k) * st_p + u32(l)
						ib := ia + 1
						ic := ia + st_p + 1
						id := ia + st_p
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), out_r) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}
		}

		// 3. Muscular Seated Qing Guardian Lion Body, Haunches, Forelegs & Head
		z2_emit_ellipsoid(m, L(L_base, {0, 0.94, -0.075}, yaw), {0.316, 0.425, 0.295}, yaw, 24, 40, jade)
		z2_emit_ellipsoid(m, L(L_base, {0, 1.368, 0.075}, yaw), {0.366, 0.329, 0.308}, yaw, 28, 48, jade)
		z2_emit_ellipsoid(m, L(L_base, {0, 1.345, 0.429}, yaw), {0.086, 0.047, 0.037}, yaw, 12, 20, ash)
		z2_emit_ellipsoid(m, L(L_base, {0, 1.184, 0.312}, yaw), {0.176, 0.083, 0.102}, yaw, 12, 24, jade)

		for ds in ([2]f32{-1.0, 1.0}) {
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.226, 0.784, -0.122}, yaw), {0.181, 0.237, 0.258}, yaw, 16, 28, jade)
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.188, 0.862,  0.141}, yaw), {0.103, 0.302, 0.111}, yaw, 16, 24, jade)
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.315, 1.522,  0.014}, yaw), {0.104, 0.123, 0.071}, yaw, 12, 20, jade)
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.143, 1.425,  0.349}, yaw), {0.078, 0.069, 0.043}, yaw, 12, 20, ivory)
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.132, 1.426,  0.387}, yaw), {0.031, 0.036, 0.017}, yaw, 10, 16, ash)
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.088, 1.279,  0.362}, yaw), {0.127, 0.091, 0.084}, yaw, 14, 24, jade)

			// Forepaws (inward paw raised atop brocade ball or playful cub!) + 3 toe lobes each
			paw_lift: f32 = (ds * s < 0) ? 0.143 : 0.0
			py := 0.631 + paw_lift
			z2_emit_ellipsoid(m, L(L_base, {ds * 0.188, py, 0.227}, yaw), {0.129, 0.083, 0.155}, yaw, 12, 24, jade)
			for td in ([3]f32{-0.065, 0.0, 0.065}) {
				z2_emit_ellipsoid(m, L(L_base, {ds * 0.188 + td, py - 0.016, 0.333}, yaw), {0.042, 0.046, 0.061}, yaw, 8, 12, ivory)
			}
		}

		// Four tapered ivory canine fangs inside open lion mouth
		for fx in ([4]f32{-0.105, -0.052, 0.052, 0.105}) {
			add_cylinder_between(m, L(L_base, {fx, 1.238, 0.409}, yaw), L(L_base, {fx, 1.191, 0.409}, yaw), 0.016, 0.004, 10, ivory, true)
		}

		// 42 Layered Spiral Mane Curls (3 tiers x 14 curls, 18x6 swept helical tubes!)
		for j in 0 ..< 3 {
			fj := f32(j)
			for i in 0 ..< 14 {
				a := math.TAU * (f32(i) + 0.5 * fj) / 14.0
				C_m := Vec3{0.354 * math.cos(a), 1.367 + 0.321 * math.sin(a), -0.105 + 0.119 * fj}
				c_pts: [19]Vec3
				c_rad: [19]f32
				for k in 0 ..= 18 {
					t := f32(k) / 18.0
					q := math.TAU * 1.42 * t
					rr := 0.059 - 0.047 * t
					c_pts[k] = L(L_base, C_m + {rr * math.cos(q), rr * math.sin(q), 0.022 * t}, yaw)
					c_rad[k] = 0.019 - 0.005 * t
				}
				add_tube_path(m, c_pts[:], c_rad[:], 6, ((i + j) % 2 == 0) ? ivory : ash, true)
			}
		}

		// West Lion (s < 0): Pierced Brocade Ball w/ 3 Orthogonal Ivory Ribbon Hoops
		// East Lion (s > 0): Playful Seated Stone Lion Cub beneath Raised Paw!
		if s < 0 {
			bc := L(L_base, {0.188, 0.656, 0.283}, yaw)
			z2_emit_ellipsoid(m, bc, {0.111, 0.111, 0.111}, yaw, 16, 28, jade)
			ax_x := rot_y({1, 0, 0}, yaw)
			ax_y := Vec3{0, 1, 0}
			ax_z := rot_y({0, 0, 1}, yaw)
			add_arch_torus(m, bc, ax_x, ax_y, 0.112, 0.007, 32, 6, ivory)
			add_arch_torus(m, bc, ax_y, ax_z, 0.112, 0.007, 32, 6, ivory)
			add_arch_torus(m, bc, ax_z, ax_x, 0.112, 0.007, 32, 6, ivory)
		} else {
			z2_emit_ellipsoid(m, L(L_base, {-0.188, 0.639, 0.272}, yaw), {0.121, 0.087, 0.137}, yaw, 12, 20, jade)
			z2_emit_ellipsoid(m, L(L_base, {-0.203, 0.687, 0.366}, yaw), {0.085, 0.079, 0.073}, yaw, 12, 20, ivory)
			for es in ([2]f32{-1.0, 1.0}) {
				z2_emit_ellipsoid(m, L(L_base, {-0.203 + es * 0.068, 0.752, 0.348}, yaw), {0.028, 0.032, 0.022}, yaw, 8, 12, jade)
			}
		}
	}
}

// =========================================================================
// 4. OPEN-SHUTTER CUSTOMS GUARD BOOTH CRAFT AT NORTHERN PASS TOLL GATE
// =========================================================================
@(private="file")
s2_add_pass_guard_booth_craft :: proc(m: ^Mesh_Data, b_base, pk_b: Vec3, gate_yaw: f32) {
	B :: proc(b, q: Vec3, yaw: f32) -> Vec3 { return b + rot_y(q, yaw) }
	cedar  := Vec4{0.320, 0.135, 0.063, MAT_WOOD}
	tile_c := Vec4{0.105, 0.165, 0.180, MAT_ROOF}
	bronze := Vec4{0.590, 0.350, 0.120, MAT_GLAZED}
	parch  := Vec4{0.890, 0.815, 0.640, MAT_MATTE}
	ivory  := Vec4{0.930, 0.890, 0.780, MAT_MATTE}
	wax    := Vec4{0.610, 0.060, 0.035, MAT_GLAZED}
	iron   := Vec4{0.155, 0.165, 0.175, MAT_GLAZED}
	coal_e := Vec4{1.000, 0.285, 0.055, MAT_EMISSIVE}
	lamp_e := Vec4{1.000, 0.620, 0.220, MAT_EMISSIVE}

	// 1. Cedar customs counter sill & twin open hinged 5-board wooden shutters w/ bronze hinge pins
	add_beveled_box(m, B(b_base, {-3.90, 1.02, 0.65}, gate_yaw), {1.34, 0.095, 0.20}, gate_yaw, 0.012, cedar)
	for s in ([2]f32{-1.0, 1.0}) {
		hinge := B(b_base, {-3.90 + s * 0.658, 1.718, 0.755}, gate_yaw)
		out_d := vec3_norm(rot_y({-s * math.cos(f32(1.39)), 0, math.sin(f32(1.39))}, gate_yaw))
		sh_yaw := math.atan2(out_d.x, out_d.z) - math.PI * 0.5
		for i in 0 ..< 5 {
			dist := 0.063 + 0.117 * f32(i)
			add_beveled_box(m, hinge + out_d * dist, {0.114, 1.19, 0.035}, sh_yaw, 0.005, cedar)
		}
		for dy in ([2]f32{-0.433, 0.433}) {
			add_beveled_box(m, hinge + out_d * 0.295 + Vec3{0, dy, 0}, {0.59, 0.055, 0.052}, sh_yaw, 0.006, cedar)
		}
		for dy in ([3]f32{-0.46, 0.0, 0.46}) {
			add_cylinder_between(m, hinge + Vec3{0, dy - 0.05, 0}, hinge + Vec3{0, dy + 0.05, 0}, 0.016, 0.016, 12, bronze, true)
		}
	}

	// 2. Sculpted 18-Run Half-Round Curved Clay Tile Roof Overlay atop Guard Booth
	{
		for i in 0 ..< 18 {
			x0 := -5.00 + 0.12 * f32(i)
			for c in 0 ..< 7 {
				t0 := f32(c) / 7.0
				t1 := f32(c + 1) / 7.0
				// 2 longitudinal stations x 9 arc samples per course
				r0_p, r1_p: [9]Vec3
				for k in 0 ..= 8 {
					a := math.PI * f32(k) / 8.0
					dx := 0.054 * math.cos(a)
					dy := 0.048 * math.sin(a)
					z0 := 0.96 - 1.84 * t0
					y0 := 2.82 + 0.40 * t0 + 0.035 + dy - 0.06 * 4.0 * t0 * (1.0 - t0)
					z1 := 0.96 - 1.84 * t1
					y1 := 2.82 + 0.40 * t1 + 0.035 + dy - 0.06 * 4.0 * t1 * (1.0 - t1)
					r0_p[k] = B(b_base, {x0 + dx, y0, z0}, gate_yaw)
					r1_p[k] = B(b_base, {x0 + dx, y1, z1}, gate_yaw)
				}
				tc := ((i + c) % 2 == 0) ? tile_c : Vec4{tile_c.x * 1.15, tile_c.y * 1.15, tile_c.z * 1.12, MAT_ROOF}
				for k in 0 ..< 8 {
					am := math.PI * (f32(k) + 0.5) / 8.0
					en := vec3_norm(rot_y({math.cos(am), math.sin(am), 0.2}, gate_yaw))
					z2_emit_quad_flat(m, r0_p[k], r0_p[k + 1], r1_p[k + 1], r1_p[k], en, tc)
				}
			}
		}
	}

	// 3. Three Stacks x 4 Waxed Stitched Customs Tax Ledgers on Booth Sill
	for i in 0 ..< 3 {
		for j in 0 ..< 4 {
			lyaw := gate_yaw + 0.034 * math.sin(f32(5 * i + 3 * j))
			lc := B(b_base, {-4.30 + 0.31 * f32(i), 1.083 + 0.032 * f32(j), 0.65}, gate_yaw)
			add_beveled_box(m, lc, {0.248, 0.024, 0.151}, lyaw, 0.002, parch)
			add_box(m, lc + Vec3{0, -0.013, 0}, {0.254, 0.004, 0.156}, lyaw, cedar)
			add_box(m, lc + Vec3{0,  0.013, 0}, {0.254, 0.004, 0.156}, lyaw, cedar)
			for k in 0 ..< 4 {
				sp := lc + rot_y({-0.105, 0.016, -0.048 + 0.032 * f32(k)}, lyaw)
				add_cylinder_between(m, sp - rot_y({0.012, 0, 0}, lyaw), sp + rot_y({0.012, 0, 0}, lyaw), 0.0025, 0.0025, 8, ivory, true)
			}
			if j == 3 {
				add_cylinder(m, lc + rot_y({0.055, 0.015, 0.015}, lyaw), 0.019, 0.019, 0.006, 16, wax)
			}
		}
	}

	// 4. Glowing Cast-Iron Charcoal Foot-Warmer Brazier inside Guard Booth
	fw_c := B(b_base, {-4.17, 0.615, 0.17}, gate_yaw)
	fw_prof := [4][2]f32{{0.118, 0.0}, {0.147, 0.035}, {0.152, 0.116}, {0.135, 0.133}}
	add_lathe(m, fw_c, fw_prof[:], 24, iron, true, false)
	for gi in 0 ..< 8 {
		z_off := -0.105 + 0.030 * f32(gi)
		hl2 := max(0.128 * 0.128 - z_off * z_off, f32(0.0004))
		hl := math.sqrt(hl2)
		add_cylinder_between(m, fw_c + rot_y({-hl, 0.132, z_off}, gate_yaw), fw_c + rot_y({hl, 0.132, z_off}, gate_yaw), 0.005, 0.005, 8, iron, true)
	}
	for ci in 0 ..< 13 {
		a := 2.399963 * f32(ci)
		rr := 0.028 * math.sqrt(f32(ci))
		z2_emit_ellipsoid(m, fw_c + rot_y({rr * math.cos(a), 0.119, rr * math.sin(a)}, gate_yaw), {0.027, 0.016, 0.023}, gate_yaw + a, 8, 12, coal_e)
	}

	// 5. Bronze Ferrules on Halberd Shafts in Existing Halberd Rack (pk_b)
	for pi in -1 ..= 1 {
		px_o := rot_y({0.20 * f32(pi), 0, 0.04}, gate_yaw)
		for hy in ([3]f32{0.94, 1.43, 2.36}) {
			add_cylinder(m, pk_b + px_o + Vec3{0, hy, 0}, 0.024, 0.024, 0.025, 16, bronze)
		}
	}

	// 6. Twin Hanging Bronze-Ribbed Amber Storm Lanterns under Booth Front Eave
	for s in ([2]f32{-1.0, 1.0}) {
		lc := B(b_base, {-3.90 + s * 0.47, 2.394, 0.905}, gate_yaw)
		add_cylinder_between(m, lc + Vec3{0, 0.14, 0}, B(b_base, {-3.90 + s * 0.47, 2.80, 0.905}, gate_yaw), 0.008, 0.008, 10, bronze, true)
		add_cylinder(m, lc - Vec3{0, 0.116, 0}, 0.103, 0.103, 0.232, 16, lamp_e)
		add_cylinder(m, lc + Vec3{0, 0.114, 0}, 0.129, 0.095, 0.036, 24, bronze)
		add_cylinder(m, lc - Vec3{0, 0.152, 0}, 0.095, 0.129, 0.036, 24, bronze)
		for ri in 0 ..< 8 {
			a := math.TAU * f32(ri) / 8.0
			rx := 0.108 * math.cos(a)
			rz := 0.108 * math.sin(a)
			add_cylinder_between(m, lc + rot_y({rx, -0.122, rz}, gate_yaw), lc + rot_y({rx, 0.122, rz}, gate_yaw), 0.006, 0.006, 6, bronze, true)
		}
	}
}


// =========================================================================
// 5. HERO VILLAGE TEA DRYING RACKS (MORTISED FRAMES, OPEN SHAI & 4 TEA VARIETIES)
// =========================================================================
@(private="file")
s2_add_hero_tea_rack :: proc(m: ^Mesh_Data, base: Vec3, s, yaw: f32) {
	P :: proc(b: Vec3, yaw, s, x, y, z: f32) -> Vec3 { return b + rot_y(Vec3{x, y, z} * s, yaw) }
	dark_tm  := Vec4{0.285, 0.145, 0.073, MAT_WOOD}
	rail_tm  := Vec4{0.435, 0.246, 0.119, MAT_WOOD}
	cheek_tm := Vec4{0.175, 0.088, 0.044, MAT_WOOD}
	honey_pg := Vec4{0.680, 0.445, 0.195, MAT_WOOD}
	bam_top  := Vec4{0.735, 0.519, 0.251, MAT_BAMBOO}
	bam_bot  := Vec4{0.472, 0.294, 0.126, MAT_BAMBOO}
	braid_a  := Vec4{0.825, 0.623, 0.335, MAT_BAMBOO}
	braid_b  := Vec4{0.616, 0.385, 0.169, MAT_BAMBOO}

	// Chamfered 8-corner tapered timber sweep along a leg segment
	emit_chamfer_leg :: proc(m: ^Mesh_Data, a, b: Vec3, hw0, hw1, bev: f32, col: Vec4) {
		dv := b - a
		dl := math.sqrt(mesh_dot(dv, dv))
		if dl < 1e-5 { return }
		T := dv / dl
		ref := (abs(T.y) < 0.90) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		U := vec3_norm(vec3_cross(T, ref))
		V := vec3_cross(T, U)
		ST :: 7
		rings: [ST][8]Vec3
		ctrs:  [ST]Vec3
		for i in 0 ..< ST {
			t := f32(i) / f32(ST - 1)
			ctrs[i] = lerp_vec3(a, b, t)
			hw := lerp_f32(hw0, hw1, t)
			bv := min(bev, hw * 0.40)
			oct := [8][2]f32{
				{-hw + bv, -hw}, { hw - bv, -hw}, { hw, -hw + bv}, { hw,  hw - bv},
				{ hw - bv,  hw}, {-hw + bv,  hw}, {-hw,  hw - bv}, {-hw, -hw + bv},
			}
			for k in 0 ..< 8 {
				rings[i][k] = ctrs[i] + U * oct[k][0] + V * oct[k][1]
			}
		}
		for i in 0 ..< ST - 1 {
			cm := (ctrs[i] + ctrs[i + 1]) * 0.5
			for k in 0 ..< 8 {
				kn := (k + 1) % 8
				qa, qb, qc, qd := rings[i][k], rings[i][kn], rings[i + 1][kn], rings[i + 1][k]
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - cm), col)
			}
		}
		for k in 0 ..< 8 {
			kn := (k + 1) % 8
			z2_emit_tri_flat(m, ctrs[0], rings[0][kn], rings[0][k], -T, col)
			z2_emit_tri_flat(m, ctrs[ST - 1], rings[ST - 1][k], rings[ST - 1][kn], T, col)
		}
	}

	// 1. Grounded Chamfered A-Frame Legs, Beveled Crossbars & Ridge Beam
	leg_ls: [2]Vec3
	leg_rs: [2]Vec3
	apices: [2]Vec3
	for sx, sxi in ([2]f32{-0.88, 0.88}) {
		leg_l := base + rot_y({sx * s, 0.0, -0.62 * s}, yaw)
		leg_r := base + rot_y({sx * s, 0.0,  0.62 * s}, yaw)
		leg_l.y = terrain_height(leg_l.x, leg_l.z) - 0.45
		leg_r.y = terrain_height(leg_r.x, leg_r.z) - 0.45
		apex  := base + rot_y({sx * s, 1.48 * s, 0.0}, yaw)
		leg_ls[sxi] = leg_l
		leg_rs[sxi] = leg_r
		apices[sxi] = apex
		emit_chamfer_leg(m, leg_l, apex, 0.048 * s, 0.038 * s, 0.009 * s, dark_tm)
		emit_chamfer_leg(m, leg_r, apex, 0.048 * s, 0.038 * s, 0.009 * s, dark_tm)
		add_beveled_box(m, P(base, yaw, s, sx, 0.62, 0.0), Vec3{0.065, 0.065, 0.74} * s, yaw, 0.006 * s, rail_tm)
	}
	add_beveled_box(m, P(base, yaw, s, 0.0, 1.44, 0.0), Vec3{2.08, 0.075, 0.075} * s, yaw, 0.006 * s, dark_tm)

	// 2. Mortise Cheeks, Timber Saddles, Projecting Through-Pegs & 8 Open-Weave Split-Bamboo Drying Sieves (Shai)
	species_cols := [4]Vec4{
		{0.535, 0.246, 0.064, MAT_MATTE}, // 0: roasted amber oolong
		{0.143, 0.393, 0.115, MAT_MATTE}, // 1: emerald green tea
		{0.718, 0.737, 0.547, MAT_MATTE}, // 2: silver-needle white tea
		{0.952, 0.583, 0.073, MAT_MATTE}, // 3: golden chrysanthemum blossoms
	}
	chrys_tip := Vec4{1.000, 0.815, 0.212, MAT_MATTE}
	chrys_ctr := Vec4{0.754, 0.337, 0.035, MAT_MATTE}

	heap_h :: proc(r, a: f32, k: int) -> f32 {
		tap := min(f32(1.0), r / 0.055)
		rr := r / 0.235
		return 0.018 + (0.086 + tap * (0.008 * math.sin(3.0 * a + f32(k)) + 0.004 * math.cos(7.0 * a))) * max(f32(0.0), 1.0 - rr * rr)
	}

	for side in ([2]f32{-1.0, 1.0}) {
		for tier in 0 ..< 2 {
			ft := f32(tier)
			ty_l := 0.58 + 0.48 * ft
			tz_l := side * (0.42 - 0.19 * ft)
			add_beveled_box(m, P(base, yaw, s, 0.0, ty_l, tz_l), Vec3{2.02, 0.050, 0.060} * s, yaw, 0.006 * s, rail_tm)

			// Mortise cheek, saddle & honey wooden through-peg at both A-frame end joints
			for sx, sxi in ([2]f32{-0.88, 0.88}) {
				sgn_x: f32 = (sx < 0) ? -1.0 : 1.0
				J := P(base, yaw, s, sx, ty_l, tz_l)
				leg_bot := (side < 0) ? leg_ls[sxi] : leg_rs[sxi]
				leg_top := apices[sxi]
				lt := clamp((J.y - leg_bot.y) / max(leg_top.y - leg_bot.y, 0.05), f32(0.0), f32(1.0))
				leg_pt := lerp_vec3(leg_bot, leg_top, lt)
				add_beveled_box(m, (J + leg_pt) * 0.5, Vec3{0.074, 0.068, max(abs(J.z - leg_pt.z) + 0.055 * s, 0.075 * s)}, yaw, 0.005 * s, dark_tm)
				add_box(m, J + rot_y({sgn_x * 0.039 * s, 0, 0}, yaw), Vec3{0.006, 0.054, 0.050} * s, yaw, cheek_tm)
				add_cylinder_between(m, J + rot_y({sgn_x * 0.029 * s, 0, 0}, yaw), J + rot_y({sgn_x * 0.082 * s, 0, 0}, yaw), 0.013 * s, 0.011 * s, 10, honey_pg, true)
			}

			for tx in ([2]f32{-0.48, 0.48}) {
				tc := P(base, yaw, s, tx, ty_l + 0.025, tz_l + side * 0.05)
				Q :: proc(c: Vec3, yaw, s, x, y, z: f32) -> Vec3 { return c + rot_y(Vec3{x, y, z} * s, yaw) }

				// A. 48-sector closed annular foot ring (no solid bottom disk!)
				foot_prof := [5][2]f32{
					{0.239 * s, 0.000 * s}, {0.255 * s, 0.000 * s},
					{0.258 * s, 0.012 * s}, {0.242 * s, 0.012 * s}, {0.239 * s, 0.000 * s},
				}
				foot_cols := [4]Vec4{bam_bot, bam_top, bam_top, bam_bot}
				s2_emit_lathe_banded(m, tc, yaw, foot_prof[:], foot_cols[:], 48, false, false)

				// B. Genuine open-weave crisscross split-bamboo lattice bottom (13x13 strips, open gaps!)
				for fam in 0 ..< 2 {
					sgn_f: f32 = (fam == 0) ? 1.0 : -1.0
					for li in -6 ..= 6 {
						d := 0.037 * f32(li)
						L2 := 0.249 * 0.249 - d * d
						if L2 <= 1e-5 { continue }
						LL := math.sqrt(L2)
						mul: f32 = ((li + fam) % 2 == 0) ? 0.90 : 1.04
						ct_s := Vec4{clamp(bam_top.x * mul, 0, 1), clamp(bam_top.y * mul, 0, 1), clamp(bam_top.z * mul, 0, 1), MAT_BAMBOO}
						cb_s := Vec4{clamp(bam_bot.x * mul, 0, 1), clamp(bam_bot.y * mul, 0, 1), clamp(bam_bot.z * mul, 0, 1), MAT_BAMBOO}
						hw: f32 = 0.008
						s_a, s_b: [17]Vec3
						for j in 0 ..= 16 {
							u := LL * (2.0 * f32(j) / 16.0 - 1.0)
							yy := 0.009 + sgn_f * 0.002 * math.cos(math.PI * (u / 0.037 + f32(li)))
							if fam == 0 {
								s_a[j] = Q(tc, yaw, s, d - hw, yy, u)
								s_b[j] = Q(tc, yaw, s, d + hw, yy, u)
							} else {
								s_a[j] = Q(tc, yaw, s, u, yy, d - hw)
								s_b[j] = Q(tc, yaw, s, u, yy, d + hw)
							}
						}
						for j in 0 ..< 16 {
							z2_emit_quad_flat(m, s_a[j], s_a[j + 1], s_b[j + 1], s_b[j], {0,  1, 0}, ct_s)
							z2_emit_quad_flat(m, s_a[j], s_b[j], s_b[j + 1], s_a[j + 1], {0, -1, 0}, cb_s)
						}
					}
				}

				// C. 48 upright tapered bamboo sidewall slats (two-sided)
				for sk in 0 ..< 48 {
					a := math.TAU * f32(sk) / 48.0
					ha: f32 = 0.038
					out_r := rot_y({math.cos(a), 0, math.sin(a)}, yaw)
					sc_c := (sk % 2 == 0) ? bam_top : braid_a
					sl_l, sl_r: [3]Vec3
					for ti in 0 ..< 3 {
						t := f32(ti) * 0.5
						rr := 0.253 + 0.018 * t
						yy := 0.009 + 0.048 * t
						sl_l[ti] = Q(tc, yaw, s, rr * math.cos(a - ha), yy, rr * math.sin(a - ha))
						sl_r[ti] = Q(tc, yaw, s, rr * math.cos(a + ha), yy, rr * math.sin(a + ha))
					}
					for ti in 0 ..< 2 {
						z2_emit_quad_flat(m, sl_l[ti], sl_r[ti], sl_r[ti + 1], sl_l[ti + 1],  out_r, sc_c)
						z2_emit_quad_flat(m, sl_l[ti], sl_l[ti + 1], sl_r[ti + 1], sl_r[ti], -out_r, bam_bot)
					}
				}

				// D. Double-strand 120-station braided bamboo rim lip
				for strand in 0 ..< 2 {
					BR_N :: 120
					b_pts: [BR_N + 1]Vec3
					b_rad: [BR_N + 1]f32
					for j in 0 ..= BR_N {
						a := math.TAU * f32(j % BR_N) / f32(BR_N)
						b := 20.0 * a + math.PI * f32(strand)
						R := 0.268 + 0.004 * math.cos(b)
						Y := 0.059 + 0.004 * math.sin(b)
						b_pts[j] = Q(tc, yaw, s, R * math.cos(a), Y, R * math.sin(a))
						b_rad[j] = 0.0042 * s
					}
					add_tube_path(m, b_pts[:], b_rad[:], 5, (strand == 0) ? braid_a : braid_b, false)
				}

				// E. Brimming Sculpted Tea Heap (32 sectors x 7 rings + unique apex + skirt) in 4 Varieties!
				spec_k := 2 * tier + ((tx > 0) ? 1 : 0)
				if side < 0 {
					spec_k = 3 - spec_k
				}
				base_col := species_cols[spec_k]
				sk_col := Vec4{base_col.x * 0.72, base_col.y * 0.72, base_col.z * 0.72, MAT_MATTE}

				HN_S :: 32
				HN_R :: 7
				apex_idx := u32(len(m.verts))
				apex_p := Q(tc, yaw, s, 0, 0.104, 0)
				append(&m.verts, Vertex3D{apex_p, {0, 1, 0}, base_col, {0.5, 0.5}})
				h_pts: [HN_R + 1][HN_S]Vec3
				for rj in 1 ..= HN_R {
					rr := 0.235 * f32(rj) / f32(HN_R)
					for si in 0 ..< HN_S {
						a := math.TAU * f32(si) / f32(HN_S)
						yy := heap_h(rr, a, spec_k)
						h_pts[rj - 1][si] = Q(tc, yaw, s, rr * math.cos(a), yy, rr * math.sin(a))
					}
				}
				for si in 0 ..< HN_S {
					a := math.TAU * f32(si) / f32(HN_S)
					h_pts[HN_R][si] = Q(tc, yaw, s, 0.235 * math.cos(a), 0.012, 0.235 * math.sin(a))
				}
				h_off := u32(len(m.verts))
				for rj in 0 ..= HN_R {
					r0, r1 := max(rj - 1, 0), min(rj + 1, HN_R)
					vc := (rj == HN_R) ? sk_col : base_col
					for si in 0 ..< HN_S {
						sp, sn := (si + HN_S - 1) % HN_S, (si + 1) % HN_S
						cr := vec3_cross(h_pts[r1][si] - h_pts[r0][si], h_pts[rj][sn] - h_pts[rj][sp])
						if cr.y < 0 { cr = -cr }
						n := (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : Vec3{0, 1, 0}
						append(&m.verts, Vertex3D{h_pts[rj][si], n, vc, {0, 0}})
					}
				}
				for si in 0 ..< HN_S {
					sn := (si + 1) % HN_S
					a0, a1 := h_off + u32(si), h_off + u32(sn)
					if mesh_dot(vec3_cross(m.verts[a1].pos - apex_p, m.verts[a0].pos - apex_p), {0, 1, 0}) >= 0 {
						append(&m.indices, apex_idx, a1, a0)
					} else {
						append(&m.indices, apex_idx, a0, a1)
					}
				}
				for rj in 0 ..< HN_R {
					row0 := h_off + u32(rj * HN_S)
					row1 := h_off + u32((rj + 1) * HN_S)
					for si in 0 ..< HN_S {
						sn := (si + 1) % HN_S
						ia, ib, ic, id := row0 + u32(si), row0 + u32(sn), row1 + u32(sn), row1 + u32(si)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}

				// F. Individual 3D Sculpted Curled Tea Leaves (112/sieve) OR Golden Chrysanthemum Blossoms (16/sieve)!
				if spec_k < 3 {
					len_arr := [3]f32{0.027, 0.038, 0.044}
					wid_arr := [3]f32{0.0065, 0.0075, 0.0024}
					L_lf := len_arr[spec_k]
					W_lf := wid_arr[spec_k]
					mid_gain: f32 = (spec_k == 2) ? 1.18 : 1.09
					for li in 0 ..< 112 {
						a := 2.39996323 * f32(li) + 0.71 * f32(spec_k) + side
						rr := 0.214 * math.sqrt((f32(li) + 0.5) / 112.0)
						B_lf := Q(tc, yaw, s, rr * math.cos(a), heap_h(rr, a, spec_k) + 0.002, rr * math.sin(a))
						hdg := 3.883222 * f32(li) + 0.43 * f32(spec_k)
						D_l := rot_y({math.cos(hdg), 0, math.sin(hdg)}, yaw)
						W_l := rot_y({-math.sin(hdg), 0, math.cos(hdg)}, yaw)
						U_l := Vec3{0, 1, 0}
						mul_l := 0.84 + 0.035 * f32((17 * li) % 9)
						ce := Vec4{clamp(base_col.x * mul_l, 0, 1), clamp(base_col.y * mul_l, 0, 1), clamp(base_col.z * mul_l, 0, 1), MAT_MATTE}
						cm := Vec4{clamp(ce.x * mid_gain, 0, 1), clamp(ce.y * mid_gain, 0, 1), clamp(ce.z * mid_gain, 0, 1), MAT_MATTE}

						lp: [6][3]Vec3
						for j in 0 ..= 5 {
							t := f32(j) / 5.0
							ff := math.sin(math.PI * t)
							amber_curl: f32 = (spec_k == 0) ? (0.005 * math.sin(3.0 * math.PI * t)) : 0.0
							for qi in 0 ..< 3 {
								qv := f32(qi - 1)
								off := D_l * (L_lf * (t - 0.5)) +
									W_l * (0.005 * math.sin(math.TAU * t) + qv * W_lf * (0.12 + 0.88 * ff)) +
									U_l * (0.008 * ff + 0.003 * qv * qv + 0.003 * qv * math.sin(math.TAU * t) + amber_curl)
								lp[j][qi] = B_lf + off * s
							}
						}
						lo := u32(len(m.verts))
						for j in 0 ..= 5 {
							j0, j1 := max(j - 1, 0), min(j + 1, 5)
							for qi in 0 ..< 3 {
								q0, q1 := max(qi - 1, 0), min(qi + 1, 2)
								cr := vec3_cross(lp[j1][qi] - lp[j0][qi], lp[j][q1] - lp[j][q0])
								if cr.y < 0 { cr = -cr }
								n := (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : U_l
								append(&m.verts, Vertex3D{lp[j][qi], n, (qi == 1) ? cm : ce, {0, 0}})
							}
						}
						for j in 0 ..< 5 {
							r0 := lo + u32(j * 3)
							r1 := lo + u32((j + 1) * 3)
							for qi in 0 ..< 2 {
								ia, ib, ic, id := r0 + u32(qi), r0 + u32(qi + 1), r1 + u32(qi + 1), r1 + u32(qi)
								pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
								if mesh_dot(vec3_cross(pb - pa, pc - pa), U_l) >= 0 {
									append(&m.indices, ia, ib, ic, ia, ic, id)
								} else {
									append(&m.indices, ia, id, ic, ia, ic, ib)
								}
							}
						}
					}
				} else {
					// 16 Multi-Petal Golden Chrysanthemum Blossoms (13 curved petals + domed amber center each!)
					for fi in 0 ..< 16 {
						a := 2.39996323 * f32(fi) + 0.71 * 3.0 + side
						rr := 0.194 * math.sqrt((f32(fi) + 0.5) / 16.0)
						fc := Q(tc, yaw, s, rr * math.cos(a), heap_h(rr, a, 3) + 0.002, rr * math.sin(a))
						// 10-sector domed flower disc center
						c_prof := [4][2]f32{{0.011 * s, 0.003 * s}, {0.009 * s, 0.009 * s}, {0.004 * s, 0.012 * s}, {0.001 * s, 0.013 * s}}
						add_lathe(m, fc, c_prof[:], 10, chrys_ctr, false, true)
						// 13 radially arrayed cupped chrysanthemum petals
						for pj in 0 ..< 13 {
							hdg := math.TAU * f32(pj) / 13.0 + 0.37 * f32(fi)
							D_p := rot_y({math.cos(hdg), 0, math.sin(hdg)}, yaw)
							W_p := rot_y({-math.sin(hdg), 0, math.cos(hdg)}, yaw)
							U_p := Vec3{0, 1, 0}
							pp: [4][3]Vec3
							for ti in 0 ..< 4 {
								t := f32(ti) / 3.0
								st := math.sin(math.PI * t)
								for qi in 0 ..< 3 {
									qv := f32(qi - 1)
									off := D_p * (0.004 + 0.033 * t) + W_p * (qv * (0.001 + 0.005 * st)) + U_p * (0.013 * st + 0.005 * t + 0.002 * qv * qv)
									pp[ti][qi] = fc + off * s
								}
							}
							po := u32(len(m.verts))
							for ti in 0 ..< 4 {
								pcol := (ti >= 2) ? chrys_tip : base_col
								for qi in 0 ..< 3 {
									append(&m.verts, Vertex3D{pp[ti][qi], U_p, pcol, {0, 0}})
								}
							}
							for ti in 0 ..< 3 {
								r0 := po + u32(ti * 3)
								r1 := po + u32((ti + 1) * 3)
								for qi in 0 ..< 2 {
									ia, ib, ic, id := r0 + u32(qi), r0 + u32(qi + 1), r1 + u32(qi + 1), r1 + u32(qi)
									pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
									if mesh_dot(vec3_cross(pb - pa, pc - pa), U_p) >= 0 {
										append(&m.indices, ia, ib, ic, ia, ic, id)
									} else {
										append(&m.indices, ia, id, ic, ia, ic, ib)
									}
								}
							}
						}
					}
				}
			}
		}
	}

	// 3. Two Hanging Woven Split-Bamboo Oval Winnowing Fans mounted on rack ends!
	for sx in ([2]f32{-1.0, 1.0}) {
		F_c := P(base, yaw, s, sx * 0.987, 1.075, 0.0)
		ax_n := rot_y({sx, 0, 0}, yaw)
		ry_f: f32 = 0.177
		rz_f: f32 = 0.146
		// 15 vertical + 17 horizontal clipped basketweave strips
		for vi in -7 ..= 7 {
			z_off := f32(vi) * (rz_f / 7.5)
			h2 := 1.0 - (z_off / rz_f) * (z_off / rz_f)
			if h2 <= 0.02 { continue }
			yl := ry_f * math.sqrt(h2)
			s0, s1: [13]Vec3
			for j in 0 ..= 12 {
				yy := yl * (2.0 * f32(j) / 12.0 - 1.0)
				wv := (((vi + j) % 2 == 0) ? f32(0.0015) : f32(-0.0015)) * s
				s0[j] = F_c + rot_y({wv, yy * s, (z_off - 0.0065) * s}, yaw)
				s1[j] = F_c + rot_y({wv, yy * s, (z_off + 0.0065) * s}, yaw)
			}
			fc := (vi % 2 == 0) ? bam_top : braid_a
			for j in 0 ..< 12 {
				z2_emit_quad_flat(m, s0[j], s0[j + 1], s1[j + 1], s1[j],  ax_n, fc)
				z2_emit_quad_flat(m, s0[j], s1[j], s1[j + 1], s0[j + 1], -ax_n, bam_bot)
			}
		}
		for hi in -8 ..= 8 {
			y_off := f32(hi) * (ry_f / 8.5)
			w2 := 1.0 - (y_off / ry_f) * (y_off / ry_f)
			if w2 <= 0.02 { continue }
			zl := rz_f * math.sqrt(w2)
			s0, s1: [13]Vec3
			for j in 0 ..= 12 {
				zz := zl * (2.0 * f32(j) / 12.0 - 1.0)
				wv := (((hi + j) % 2 == 0) ? f32(-0.0015) : f32(0.0015)) * s
				s0[j] = F_c + rot_y({wv, (y_off - 0.0065) * s, zz * s}, yaw)
				s1[j] = F_c + rot_y({wv, (y_off + 0.0065) * s, zz * s}, yaw)
			}
			fc := (hi % 2 == 0) ? braid_a : bam_top
			for j in 0 ..< 12 {
				z2_emit_quad_flat(m, s0[j], s0[j + 1], s1[j + 1], s1[j],  ax_n, fc)
				z2_emit_quad_flat(m, s0[j], s1[j], s1[j + 1], s0[j + 1], -ax_n, bam_bot)
			}
		}
		// Oval tubular bamboo rim (48x6) & vertical bamboo handle up to ridge beam
		rim_pts: [48]Vec3
		for j in 0 ..< 48 {
			a := math.TAU * f32(j) / 48.0
			rim_pts[j] = F_c + rot_y({0, ry_f * math.sin(a) * s, rz_f * math.cos(a) * s}, yaw)
		}
		s2_emit_closed_tube(m, rim_pts[:], 0.007 * s, 6, braid_b)
		add_cylinder_between(m, F_c + Vec3{0, 0.155 * s, 0}, F_c + Vec3{0, 0.365 * s, 0}, 0.012 * s, 0.012 * s, 10, bam_top, true)
	}
}

// =========================================================================
// 6. STONE ARCH BRIDGE INNER PARAPET SUNKEN LOTUS-AND-CLOUD RELIEF MEDALLIONS
// =========================================================================
@(private="file")
s2_add_bridge_inner_bay_reliefs :: proc(
	m: ^Mesh_Data,
	O_pan, U_pan, V_pan, N_pan: Vec3,
	bay_idx: int,
	stone_col, stone_dark, stone_trim, stone_hi, stone_moss: Vec4,
) {
	P :: proc(O, U, V, N: Vec3, u, v, d: f32) -> Vec3 {
		return O + U * u + V * v + N * d
	}

	// Three recessed circular lotus-and-cloud relief medallions across each inner parapet bay (36 total!)
	ring_rd := [9][2]f32{
		{0.137, 0.003}, {0.134, 0.027}, {0.130, 0.034}, {0.124, 0.036},
		{0.119, 0.031}, {0.114, 0.014}, {0.108, 0.006}, {0.092, 0.004}, {0.024, 0.003},
	}
	ring_cols := [9]Vec4{
		stone_dark, stone_col, stone_hi, stone_trim, stone_col,
		stone_dark, stone_dark, stone_trim, stone_dark,
	}

	for j in -1 ..= 1 {
		c_u := f32(j) * 0.505
		O_m := P(O_pan, U_pan, V_pan, N_pan, c_u, 0, 0)

		// A. 9-ring x 48-sector deeply recessed circular ashlar bowl frame
		RN :: 48
		b_pts: [9][RN]Vec3
		for ri in 0 ..< 9 {
			rr, dd := ring_rd[ri][0], ring_rd[ri][1]
			for k in 0 ..< RN {
				a := math.TAU * f32(k) / f32(RN)
				R := U_pan * math.cos(a) + V_pan * math.sin(a)
				b_pts[ri][k] = O_m + R * rr + N_pan * dd
			}
		}
		b_off := u32(len(m.verts))
		for ri in 0 ..< 9 {
			r_prev := max(ri - 1, 0)
			r_next := min(ri + 1, 8)
			dr := ring_rd[r_prev][0] - ring_rd[r_next][0]
			dd := ring_rd[r_next][1] - ring_rd[r_prev][1]
			for k in 0 ..< RN {
				a := math.TAU * f32(k) / f32(RN)
				R := U_pan * math.cos(a) + V_pan * math.sin(a)
				n_raw := R * dd + N_pan * max(abs(dr), f32(0.002))
				if mesh_dot(n_raw, N_pan) < 0 { n_raw = N_pan }
				append(&m.verts, Vertex3D{b_pts[ri][k], vec3_norm(n_raw), ring_cols[ri], {f32(k) / f32(RN), f32(ri) / 8.0}})
			}
		}
		ctr_idx := u32(len(m.verts))
		ctr_pos := O_m + N_pan * 0.003
		append(&m.verts, Vertex3D{ctr_pos, N_pan, stone_dark, {0.5, 0.5}})

		for ri in 0 ..< 8 {
			row0 := b_off + u32(ri * RN)
			row1 := b_off + u32((ri + 1) * RN)
			for k in 0 ..< RN {
				kn := (k + 1) % RN
				ia, ib, ic, id := row0 + u32(k), row0 + u32(kn), row1 + u32(kn), row1 + u32(k)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), N_pan) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		in_row := b_off + u32(8 * RN)
		for k in 0 ..< RN {
			kn := (k + 1) % RN
			ia, ib := in_row + u32(k), in_row + u32(kn)
			if mesh_dot(vec3_cross(m.verts[ia].pos - ctr_pos, m.verts[ib].pos - ctr_pos), N_pan) >= 0 {
				append(&m.indices, ctr_idx, ia, ib)
			} else {
				append(&m.indices, ctr_idx, ib, ia)
			}
		}

		// B. Eight Sculpted Lanceolate Lotus Petals (9x5 grid each, smooth accumulated normals!)
		for p in 0 ..< 8 {
			b_ang := math.TAU * f32(p) / 8.0 + 0.19634954 * f32((bay_idx + j + 2) % 2)
			D := U_pan * math.cos(b_ang) + V_pan * math.sin(b_ang)
			E := V_pan * math.cos(b_ang) - U_pan * math.sin(b_ang)
			sh_col := (p % 2 == 0) ? stone_col : stone_trim

			p_pos: [45]Vec3
			p_nacc: [45]Vec3
			p_base := u32(len(m.verts))
			for q in 0 ..= 8 {
				t := f32(q) / 8.0
				S := math.sin(math.PI * t)
				for l in 0 ..= 4 {
					w := f32(l) * 0.5 - 1.0
					d := 0.006 + 0.005 * S + 0.013 * S * (1.0 - w * w)
					pt := O_m + D * (0.018 + 0.079 * t) + E * (w * (0.0015 + 0.019 * S)) + N_pan * d
					p_pos[q * 5 + l] = pt
					pc := stone_hi
					if l == 0 || l == 4 { pc = stone_dark } else if l == 1 || l == 3 { pc = sh_col }
					append(&m.verts, Vertex3D{pt, N_pan, pc, {f32(l) / 4.0, t}})
				}
			}
			for q in 0 ..< 8 {
				for l in 0 ..< 4 {
					ia := q * 5 + l
					ib := ia + 1
					ic := ia + 6
					id := ia + 5
					c0 := vec3_cross(p_pos[ib] - p_pos[ia], p_pos[ic] - p_pos[ia])
					if mesh_dot(c0, c0) > 1e-16 {
						if mesh_dot(c0, N_pan) >= 0 {
							append(&m.indices, p_base + u32(ia), p_base + u32(ib), p_base + u32(ic))
							p_nacc[ia] += c0; p_nacc[ib] += c0; p_nacc[ic] += c0
						} else {
							append(&m.indices, p_base + u32(ia), p_base + u32(ic), p_base + u32(ib))
							p_nacc[ia] -= c0; p_nacc[ib] -= c0; p_nacc[ic] -= c0
						}
					}
					c1 := vec3_cross(p_pos[ic] - p_pos[ia], p_pos[id] - p_pos[ia])
					if mesh_dot(c1, c1) > 1e-16 {
						if mesh_dot(c1, N_pan) >= 0 {
							append(&m.indices, p_base + u32(ia), p_base + u32(ic), p_base + u32(id))
							p_nacc[ia] += c1; p_nacc[ic] += c1; p_nacc[id] += c1
						} else {
							append(&m.indices, p_base + u32(ia), p_base + u32(id), p_base + u32(ic))
							p_nacc[ia] -= c1; p_nacc[ic] -= c1; p_nacc[id] -= c1
						}
					}
				}
			}
			for vi in 0 ..< 45 {
				if mesh_dot(p_nacc[vi], p_nacc[vi]) > 1e-16 {
					m.verts[p_base + u32(vi)].normal = vec3_norm(p_nacc[vi])
				}
			}
		}

		// C. Domed 24-Sector Central Lotus Seed Boss
		{
			SN_B :: 24
			sb_rd := [3][2]f32{{0.023, 0.006}, {0.020, 0.019}, {0.013, 0.024}}
			sb_col := [3]Vec4{stone_trim, stone_hi, stone_col}
			sb_pos: [3 * SN_B + 1]Vec3
			sb_nacc: [3 * SN_B + 1]Vec3
			sb_base := u32(len(m.verts))
			for ri in 0 ..< 3 {
				for k in 0 ..< SN_B {
					a := math.TAU * f32(k) / f32(SN_B)
					R := U_pan * math.cos(a) + V_pan * math.sin(a)
					pt := O_m + R * sb_rd[ri][0] + N_pan * sb_rd[ri][1]
					sb_pos[ri * SN_B + k] = pt
					append(&m.verts, Vertex3D{pt, N_pan, sb_col[ri], {0, 0}})
				}
			}
			ap_i := 3 * SN_B
			sb_pos[ap_i] = O_m + N_pan * 0.027
			append(&m.verts, Vertex3D{sb_pos[ap_i], N_pan, stone_hi, {0.5, 0.5}})
			for ri in 0 ..< 2 {
				for k in 0 ..< SN_B {
					kn := (k + 1) % SN_B
					ia, ib, ic, id := ri * SN_B + k, ri * SN_B + kn, (ri + 1) * SN_B + kn, (ri + 1) * SN_B + k
					c0 := vec3_cross(sb_pos[ib] - sb_pos[ia], sb_pos[ic] - sb_pos[ia])
					if mesh_dot(c0, c0) > 1e-16 {
						if mesh_dot(c0, N_pan) >= 0 {
							append(&m.indices, sb_base + u32(ia), sb_base + u32(ib), sb_base + u32(ic))
							sb_nacc[ia] += c0; sb_nacc[ib] += c0; sb_nacc[ic] += c0
						} else {
							append(&m.indices, sb_base + u32(ia), sb_base + u32(ic), sb_base + u32(ib))
							sb_nacc[ia] -= c0; sb_nacc[ib] -= c0; sb_nacc[ic] -= c0
						}
					}
					c1 := vec3_cross(sb_pos[ic] - sb_pos[ia], sb_pos[id] - sb_pos[ia])
					if mesh_dot(c1, c1) > 1e-16 {
						if mesh_dot(c1, N_pan) >= 0 {
							append(&m.indices, sb_base + u32(ia), sb_base + u32(ic), sb_base + u32(id))
							sb_nacc[ia] += c1; sb_nacc[ic] += c1; sb_nacc[id] += c1
						} else {
							append(&m.indices, sb_base + u32(ia), sb_base + u32(id), sb_base + u32(ic))
							sb_nacc[ia] -= c1; sb_nacc[ic] -= c1; sb_nacc[id] -= c1
						}
					}
				}
			}
			for k in 0 ..< SN_B {
				kn := (k + 1) % SN_B
				ia, ib := 2 * SN_B + k, 2 * SN_B + kn
				c0 := vec3_cross(sb_pos[ia] - sb_pos[ap_i], sb_pos[ib] - sb_pos[ap_i])
				if mesh_dot(c0, c0) > 1e-16 {
					if mesh_dot(c0, N_pan) >= 0 {
						append(&m.indices, sb_base + u32(ap_i), sb_base + u32(ia), sb_base + u32(ib))
						sb_nacc[ap_i] += c0; sb_nacc[ia] += c0; sb_nacc[ib] += c0
					} else {
						append(&m.indices, sb_base + u32(ap_i), sb_base + u32(ib), sb_base + u32(ia))
						sb_nacc[ap_i] -= c0; sb_nacc[ia] -= c0; sb_nacc[ib] -= c0
					}
				}
			}
			for vi in 0 ..= ap_i {
				if mesh_dot(sb_nacc[vi], sb_nacc[vi]) > 1e-16 {
					m.verts[sb_base + u32(vi)].normal = vec3_norm(sb_nacc[vi])
				}
			}
		}

		// D. Twin Carved Yunwen Cloud Curls Flanking Medallion Core
		for h in ([2]f32{-1.0, 1.0}) {
			cc_o := P(O_pan, U_pan, V_pan, N_pan, c_u + h * 0.066, 0, 0.007)
			c_pos: [125]Vec3
			c_nacc: [125]Vec3
			c_base := u32(len(m.verts))
			for q in 0 ..= 24 {
				t := f32(q) / 24.0
				a := math.PI * (0.5 + 2.5 * t)
				rr := 0.026 - 0.021 * t
				W := U_pan * (h * math.cos(a)) + V_pan * math.sin(a)
				for l in 0 ..= 4 {
					w := f32(l) * 0.5 - 1.0
					pt := cc_o + W * (rr + 0.003 * w) + N_pan * (0.004 + 0.004 * (1.0 - w * w))
					c_pos[q * 5 + l] = pt
					vc := (l == 0 || l == 4) ? stone_dark : ((l == 2) ? stone_hi : stone_trim)
					append(&m.verts, Vertex3D{pt, N_pan, vc, {0, 0}})
				}
			}
			for q in 0 ..< 24 {
				for l in 0 ..< 4 {
					ia := q * 5 + l
					ib := ia + 1
					ic := ia + 6
					id := ia + 5
					c0 := vec3_cross(c_pos[ib] - c_pos[ia], c_pos[ic] - c_pos[ia])
					if mesh_dot(c0, c0) > 1e-16 {
						if mesh_dot(c0, N_pan) >= 0 {
							append(&m.indices, c_base + u32(ia), c_base + u32(ib), c_base + u32(ic))
							c_nacc[ia] += c0; c_nacc[ib] += c0; c_nacc[ic] += c0
						} else {
							append(&m.indices, c_base + u32(ia), c_base + u32(ic), c_base + u32(ib))
							c_nacc[ia] -= c0; c_nacc[ib] -= c0; c_nacc[ic] -= c0
						}
					}
					c1 := vec3_cross(c_pos[ic] - c_pos[ia], c_pos[id] - c_pos[ia])
					if mesh_dot(c1, c1) > 1e-16 {
						if mesh_dot(c1, N_pan) >= 0 {
							append(&m.indices, c_base + u32(ia), c_base + u32(ic), c_base + u32(id))
							c_nacc[ia] += c1; c_nacc[ic] += c1; c_nacc[id] += c1
						} else {
							append(&m.indices, c_base + u32(ia), c_base + u32(id), c_base + u32(ic))
							c_nacc[ia] -= c1; c_nacc[ic] -= c1; c_nacc[id] -= c1
						}
					}
				}
			}
			for vi in 0 ..< 125 {
				if mesh_dot(c_nacc[vi], c_nacc[vi]) > 1e-16 {
					m.verts[c_base + u32(vi)].normal = vec3_norm(c_nacc[vi])
				}
			}
		}
	}

	// E. Four Mossy Vertical Ashlar Mortar Joints Framing the 3 Medallions
	j_prof := [5][2]f32{{-0.010, 0.002}, {-0.006, 0.006}, {0.0, 0.003}, {0.006, 0.006}, {0.010, 0.002}}
	for u_j in ([4]f32{-0.7575, -0.2525, 0.2525, 0.7575}) {
		j_base := u32(len(m.verts))
		for q in 0 ..= 12 {
			v := -0.141 + 0.282 * f32(q) / 12.0
			mf := clamp(0.72 - 2.2 * v + 0.14 * math.sin(37.0 * u_j + 51.0 * v), f32(0.0), f32(1.0))
			mc := Vec4{
				lerp_f32(stone_dark.x, stone_moss.x, mf),
				lerp_f32(stone_dark.y, stone_moss.y, mf),
				lerp_f32(stone_dark.z, stone_moss.z, mf),
				MAT_COBBLE,
			}
			for l in 0 ..< 5 {
				pt := P(O_pan, U_pan, V_pan, N_pan, u_j + j_prof[l][0], v, j_prof[l][1])
				jc := (l == 2) ? mc : stone_trim
				append(&m.verts, Vertex3D{pt, N_pan, jc, {0, 0}})
			}
		}
		for q in 0 ..< 12 {
			r0 := j_base + u32(q * 5)
			r1 := j_base + u32((q + 1) * 5)
			for l in 0 ..< 4 {
				ia, ib, ic, id := r0 + u32(l), r0 + u32(l + 1), r1 + u32(l + 1), r1 + u32(l)
				if mesh_dot(vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos), N_pan) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}
}

// =========================================================================
// 7. FOUR CARVED GRANITE BRIDGE APPROACH BOLLARDS (WANGZHU) W/ CLOUD-BUD FINIALS
// =========================================================================
@(private="file")
s2_add_bridge_wangzhu :: proc(
	m: ^Mesh_Data,
	b_origin: Vec3,
	b_yaw: f32,
	stone_col, stone_dark, stone_trim, stone_hi: Vec4,
) {
	b_cx, b_rz, byaw := bridge_frame()
	granite := Vec4{0.565, 0.557, 0.510, MAT_COBBLE}

	super_xz :: proc(a, r, exp: f32) -> (f32, f32) {
		ca, sa := math.cos(a), math.sin(a)
		sx: f32 = (ca < 0) ? -1.0 : 1.0
		sz: f32 = (sa < 0) ? -1.0 : 1.0
		return r * sx * math.pow(max(abs(ca), f32(1e-6)), exp), r * sz * math.pow(max(abs(sa), f32(1e-6)), exp)
	}

	bud_pt :: proc(a, t: f32) -> Vec3 {
		y := 1.378 + 0.462 * t
		st := math.sin(math.PI * t)
		r := 0.142 * (1.0 - t) + 0.176 * st * (0.76 + 0.24 * (1.0 - t))
		r *= 1.0 + 0.105 * st * math.cos(8.0 * a - 2.4 * t)
		return {r * math.cos(a) + 0.055 * t * t, y, r * math.sin(a) + 0.028 * t * t}
	}

	for sz in ([2]f32{-1.0, 1.0}) {
		A := b_origin + rot_y({0, 0, sz * 7.18}, b_yaw)
		for sx in ([2]f32{-1.0, 1.0}) {
			C := Vec3{road_center_x(A.z) + sx * 3.94, 0, A.z}
			// Sample rotated 9x9 footprint over rendered_terrain_height so foundation NEVER floats
			ymin := rendered_terrain_height(C.x, C.z, b_cx, b_rz, byaw)
			ymax := ymin
			for iz in -4 ..= 4 {
				for ix in -4 ..= 4 {
					wp := C + rot_y({f32(ix) * 0.085, 0, f32(iz) * 0.085}, b_yaw)
					gh := rendered_terrain_height(wp.x, wp.z, b_cx, b_rz, byaw)
					ymin = min(ymin, gh)
					ymax = max(ymax, gh)
				}
			}
			// Skip if deeply submerged in river gorge
			if ymax < 0.05 {
				continue
			}
			C.y = ymax
			P :: proc(c, q: Vec3, yaw: f32) -> Vec3 { return c + rot_y(q, yaw) }

			// 1. Molded Superellipse Granite Plinth (128 sectors x 48 intervals, split molding creases)
			pl_knots := [9][2]f32{
				{0.326, ymin - C.y - 0.58}, {0.340, 0.012}, {0.340, 0.076},
				{0.316, 0.098}, {0.294, 0.112}, {0.286, 0.155},
				{0.310, 0.178}, {0.310, 0.204}, {0.264, 0.232},
			}
			PL_S :: 128
			for ki in 0 ..< 8 {
				r0, y0 := pl_knots[ki][0], pl_knots[ki][1]
				r1, y1 := pl_knots[ki + 1][0], pl_knots[ki + 1][1]
				col := (ki % 2 == 0) ? granite : stone_trim
				off := u32(len(m.verts))
				for si in 0 ..= 6 {
					ft := f32(si) / 6.0
					rr := lerp_f32(r0, r1, ft)
					yy := lerp_f32(y0, y1, ft)
					for j in 0 ..< PL_S {
						a := math.TAU * f32(j) / f32(PL_S)
						lx, lz := super_xz(a, rr, 0.25)
						append(&m.verts, Vertex3D{P(C, {lx, yy, lz}, b_yaw), {0, 1, 0}, col, {0, 0}})
					}
				}
				// Compute analytic smooth normals per ring within this crease band
				for si in 0 ..= 6 {
					s0, s1 := max(si - 1, 0), min(si + 1, 6)
					for j in 0 ..< PL_S {
						jp, jn := (j + PL_S - 1) % PL_S, (j + 1) % PL_S
						vi := off + u32(si * PL_S + j)
						dp_s := m.verts[off + u32(s1 * PL_S + j)].pos - m.verts[off + u32(s0 * PL_S + j)].pos
						dp_a := m.verts[off + u32(si * PL_S + jn)].pos - m.verts[off + u32(si * PL_S + jp)].pos
						cr := vec3_cross(dp_s, dp_a)
						out_r := m.verts[vi].pos - Vec3{C.x, m.verts[vi].pos.y, C.z}
						if mesh_dot(cr, out_r) < 0 { cr = -cr }
						m.verts[vi].normal = (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : vec3_norm(out_r)
					}
				}
				for si in 0 ..< 6 {
					row0 := off + u32(si * PL_S)
					row1 := off + u32((si + 1) * PL_S)
					for j in 0 ..< PL_S {
						jn := (j + 1) % PL_S
						ia, ib, ic, id := row0 + u32(j), row0 + u32(jn), row1 + u32(jn), row1 + u32(j)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}

			// 2. Incised 4-Panel Superellipse Granite Shaft (128 sectors x 64 intervals)
			{
				SH_S :: 128
				SH_V :: 64
				off := u32(len(m.verts))
				for si in 0 ..= SH_V {
					t := f32(si) / f32(SH_V)
					yy := 0.226 + 1.048 * t
					r_base := 0.221 - 0.027 * t + 0.006 * math.cos(math.TAU * t)
					fy := 1.0 - smoothstep(0.378, 0.400, abs(yy - 0.750))
					for j in 0 ..< SH_S {
						a := math.TAU * f32(j) / f32(SH_S)
						lx, lz := super_xz(a, r_base, 0.32)
						u_face := min(abs(lx), abs(lz))
						rec := (1.0 - smoothstep(0.126, 0.142, u_face)) * fy
						rad_m := 1.0 - (0.011 / max(r_base, 0.05)) * rec
						gain := 1.0 - 0.18 * rec
						vc := Vec4{granite.x * gain, granite.y * gain, granite.z * gain, MAT_COBBLE}
						append(&m.verts, Vertex3D{P(C, {lx * rad_m, yy, lz * rad_m}, b_yaw), {0, 1, 0}, vc, {0, 0}})
					}
				}
				for si in 0 ..= SH_V {
					s0, s1 := max(si - 1, 0), min(si + 1, SH_V)
					for j in 0 ..< SH_S {
						jp, jn := (j + SH_S - 1) % SH_S, (j + 1) % SH_S
						vi := off + u32(si * SH_S + j)
						dp_s := m.verts[off + u32(s1 * SH_S + j)].pos - m.verts[off + u32(s0 * SH_S + j)].pos
						dp_a := m.verts[off + u32(si * SH_S + jn)].pos - m.verts[off + u32(si * SH_S + jp)].pos
						cr := vec3_cross(dp_s, dp_a)
						out_r := m.verts[vi].pos - Vec3{C.x, m.verts[vi].pos.y, C.z}
						if mesh_dot(cr, out_r) < 0 { cr = -cr }
						m.verts[vi].normal = (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : vec3_norm(out_r)
					}
				}
				for si in 0 ..< SH_V {
					row0 := off + u32(si * SH_S)
					row1 := off + u32((si + 1) * SH_S)
					for j in 0 ..< SH_S {
						jn := (j + 1) % SH_S
						ia, ib, ic, id := row0 + u32(j), row0 + u32(jn), row1 + u32(jn), row1 + u32(j)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
			}

			// 3. Turned Circular Lotus Collar (96 sectors x 32 intervals)
			col_knots := [5][2]f32{{0.203, 1.258}, {0.258, 1.282}, {0.264, 1.326}, {0.230, 1.350}, {0.172, 1.390}}
			col_prof: [33][2]f32
			for ki in 0 ..< 4 {
				for si in 0 ..< 8 {
					ft := f32(si) / 8.0
					col_prof[ki * 8 + si] = {lerp_f32(col_knots[ki][0], col_knots[ki + 1][0], ft), lerp_f32(col_knots[ki][1], col_knots[ki + 1][1], ft)}
				}
			}
			col_prof[32] = col_knots[4]
			add_lathe(m, C, col_prof[:], 96, stone_trim, false, true)

			// 4. Sculpted Swirled Cloud-Bud Finial (160 sectors x 96 intervals + unique apex)
			{
				BS_S :: 160
				BS_V :: 96
				off := u32(len(m.verts))
				for j in 0 ..< BS_V {
					t := f32(j) / f32(BS_V)
					vc := mix_vec4(stone_trim, stone_hi, smoothstep(0.25, 0.85, t))
					vc.w = MAT_COBBLE
					for i in 0 ..< BS_S {
						a := math.TAU * f32(i) / f32(BS_S)
						append(&m.verts, Vertex3D{P(C, bud_pt(a, t), b_yaw), {0, 1, 0}, vc, {0, 0}})
					}
				}
				apex_idx := u32(len(m.verts))
				apex_p := P(C, {0.055, 1.840, 0.028}, b_yaw)
				append(&m.verts, Vertex3D{apex_p, {0, 1, 0}, stone_hi, {0.5, 1.0}})

				for j in 0 ..< BS_V {
					j0, j1 := max(j - 1, 0), min(j + 1, BS_V - 1)
					for i in 0 ..< BS_S {
						ip, in_i := (i + BS_S - 1) % BS_S, (i + 1) % BS_S
						vi := off + u32(j * BS_S + i)
						dp_t := m.verts[off + u32(j1 * BS_S + i)].pos - m.verts[off + u32(j0 * BS_S + i)].pos
						dp_a := m.verts[off + u32(j * BS_S + in_i)].pos - m.verts[off + u32(j * BS_S + ip)].pos
						cr := vec3_cross(dp_t, dp_a)
						out_r := m.verts[vi].pos - Vec3{C.x, m.verts[vi].pos.y, C.z}
						if mesh_dot(cr, out_r) < 0 { cr = -cr }
						m.verts[vi].normal = (mesh_dot(cr, cr) > 1e-14) ? vec3_norm(cr) : vec3_norm(out_r)
					}
				}
				for j in 0 ..< BS_V - 1 {
					r0 := off + u32(j * BS_S)
					r1 := off + u32((j + 1) * BS_S)
					for i in 0 ..< BS_S {
						in_i := (i + 1) % BS_S
						ia, ib, ic, id := r0 + u32(i), r0 + u32(in_i), r1 + u32(in_i), r1 + u32(i)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				top_r := off + u32((BS_V - 1) * BS_S)
				for i in 0 ..< BS_S {
					in_i := (i + 1) % BS_S
					b0, b1 := top_r + u32(i), top_r + u32(in_i)
					if mesh_dot(vec3_cross(m.verts[b1].pos - apex_p, m.verts[b0].pos - apex_p), {0, 1, 0}) >= 0 {
						append(&m.indices, apex_idx, b1, b0)
					} else {
						append(&m.indices, apex_idx, b0, b1)
					}
				}
			}

			// 5. Eight Curled Relief Petals Embracing Cloud-Bud (64x12 sweeps)
			for k in 0 ..< 8 {
				p_pts: [65]Vec3
				p_rad: [65]f32
				for i in 0 ..= 64 {
					t := f32(i) / 64.0
					a := f32(k) * (math.PI * 0.25) + 0.30 * t + 0.16 * math.sin(math.PI * t)
					bp := bud_pt(a, 0.08 + 0.76 * t)
					out_r := vec3_norm({bp.x, 0, bp.z})
					p_pts[i] = P(C, bp + out_r * 0.003, b_yaw)
					p_rad[i] = 0.003 + 0.014 * math.sin(math.PI * t)
				}
				add_tube_path(m, p_pts[:], p_rad[:], 12, (k % 2 == 0) ? stone_hi : stone_trim, true)
			}

			// 6. Four Carved Plinth Face Scroll Reliefs (48x8 sweeps)
			for fi in 0 ..< 4 {
				fyaw := b_yaw + f32(fi) * math.PI * 0.5
				s_pts: [49]Vec3
				s_rad: [49]f32
				for i in 0 ..= 48 {
					t := f32(i) / 48.0
					u := 0.168 * math.cos(math.TAU * t) * (0.95 - 0.75 * t)
					y := 0.145 + 0.025 * math.sin(math.TAU * t) * (1.0 - t)
					s_pts[i] = C + rot_y({u, y, 0.295}, fyaw)
					s_rad[i] = 0.005
				}
				add_tube_path(m, s_pts[:], s_rad[:], 8, stone_hi, true)
			}
		}
	}
	_ = stone_col
	_ = stone_dark
}

// =========================================================================
// 8. GROUNDED RIVERBANK RETAINING LEDGE & SMUGGLER'S TEA CACHE (SHOT 02 FIX)
// =========================================================================
@(private="file")
s2_add_grounded_bridge_cache :: proc(
	m: ^Mesh_Data,
	pos: Vec3,
	stone_dark, stone_col, stone_trim, wood_col, dark_wood, slate_glz, bamboo_col, paper_col, brass, cinnabar: Vec4,
) {
	yaw: f32 = 0.42
	b_cx, b_rz, b_yaw := bridge_frame()
	// Sample 9x9 rotated masonry ledge footprint so zero corner ever floats or tilts on the riverbank slope!
	h_min := rendered_terrain_height(pos.x, pos.z, b_cx, b_rz, b_yaw)
	h_max := h_min
	for iz in -4 ..= 4 {
		for ix in -4 ..= 4 {
			wp := Vec3{pos.x, 0, pos.z} + rot_y({f32(ix) * 0.135, 0, f32(iz) * 0.115}, yaw)
			gh := rendered_terrain_height(wp.x, wp.z, b_cx, b_rz, b_yaw)
			h_min = min(h_min, gh)
			h_max = max(h_max, gh)
		}
	}
	pad_top := h_max + 0.04
	pad_bot := h_min - 0.85
	pad_h := max(pad_top - pad_bot, 0.35)
	moss_c := Vec4{0.28, 0.39, 0.26, MAT_COBBLE}

	// Deep stepped mossy ashlar riverbank retaining platform anchoring the smuggler's chest level!
	add_box(m, {pos.x, pad_bot + pad_h * 0.5, pos.z}, {1.12, pad_h, 0.92}, yaw, stone_dark)
	add_beveled_box(m, {pos.x, pad_top - 0.04, pos.z}, {1.06, 0.10, 0.86}, yaw, 0.018, stone_col)
	add_beveled_box(m, {pos.x, pad_top + 0.02, pos.z}, {0.98, 0.05, 0.78}, yaw, 0.012, stone_trim)
	for ms in ([2]f32{-1.0, 1.0}) {
		add_ellipsoid(m, {pos.x, pad_top + 0.03, pos.z} + rot_y({ms * 0.42, 0, -ms * 0.31}, yaw), {0.13, 0.028, 0.10}, yaw, 4, 8, moss_c)
	}

	// Level iron-strapped beveled cedar smuggler's tea chest squarely seated on pad_top + 0.045!
	c_base := Vec3{pos.x, pad_top + 0.045, pos.z}
	add_beveled_box(m, c_base + Vec3{0, 0.26, 0}, {0.74, 0.52, 0.56}, yaw, 0.016, wood_col)
	add_beveled_box(m, c_base + Vec3{0, 0.54, 0}, {0.78, 0.06, 0.60}, yaw, 0.010, dark_wood)
	add_box(m, c_base + Vec3{0, 0.22, 0}, {0.77, 0.052, 0.59}, yaw, slate_glz)
	add_box(m, c_base + Vec3{0, 0.46, 0}, {0.77, 0.052, 0.59}, yaw, slate_glz)
	for sx in ([2]f32{-0.22, 0.22}) {
		add_box(m, c_base + rot_y({sx, 0.28, 0}, yaw), {0.038, 0.56, 0.61}, yaw, bamboo_col)
	}
	// Brass padlock hasp & cinnabar contraband stamp on chest front face
	add_beveled_box(m, c_base + rot_y({0, 0.47, 0.295}, yaw), {0.075, 0.095, 0.024}, yaw, 0.005, brass)
	add_box(m, c_base + rot_y({-0.16, 0.34, 0.285}, yaw), {0.072, 0.072, 0.008}, yaw, cinnabar)
	// Bamboo-wrapped & oiled-paper Yunnan Pu'er tea parcels resting level atop closed chest lid!
	add_beveled_box(m, c_base + rot_y({-0.15, 0.635, 0.03}, yaw), {0.28, 0.13, 0.28}, yaw + 0.14, 0.014, paper_col)
	add_beveled_box(m, c_base + rot_y({ 0.17, 0.625, -0.05}, yaw), {0.26, 0.11, 0.26}, yaw - 0.11, 0.014, bamboo_col)
	add_cylinder(m, c_base + rot_y({-0.15, 0.700, 0.03}, yaw), 0.032, 0.032, 0.008, 12, cinnabar)
}

// =========================================================================
// 9. CARVED GRANITE HORSE-HITCHING POSTS (SHUANMAZHUANG - LION & MONKEY)
// =========================================================================
@(private="file")
s2_add_shuanmazhuang :: proc(m: ^Mesh_Data, p_in: Vec3, yaw: f32, is_monkey: bool) {
	if abs(p_in.x - road_center_x(p_in.z)) < 3.55 {
		return
	}
	base := Vec3{p_in.x, terrain_height(p_in.x, p_in.z), p_in.z}
	P :: proc(b: Vec3, y: f32, q: Vec3) -> Vec3 { return b + rot_y(q, y) }

	gr_hi   := Vec4{0.585, 0.562, 0.515, MAT_COBBLE}
	gr_mid  := Vec4{0.488, 0.466, 0.424, MAT_COBBLE}
	gr_dark := Vec4{0.342, 0.326, 0.298, MAT_COBBLE}
	gr_moss := Vec4{0.312, 0.365, 0.268, MAT_COBBLE}
	iron_c  := Vec4{0.185, 0.192, 0.204, MAT_GLAZED}
	peach_c := Vec4{0.565, 0.478, 0.428, MAT_COBBLE}

	// 1. 19-knot octagonal molded granite shaft (buried -0.58m to capital y = 1.322m)
	shaft_prof := [19][2]f32{
		{0.196, -0.580}, {0.196,  0.020}, {0.188,  0.068}, {0.168,  0.115}, {0.156,  0.145},
		{0.142,  0.175}, {0.128,  0.220}, {0.124,  0.540}, {0.126,  0.920}, {0.138,  0.985},
		{0.146,  1.018}, {0.132,  1.045}, {0.134,  1.088}, {0.162,  1.135}, {0.184,  1.178},
		{0.184,  1.224}, {0.158,  1.258}, {0.168,  1.292}, {0.154,  1.322},
	}
	gr_trim_hi :: proc(c: Vec4) -> Vec4 {
		return {min(c.x * 1.06, 1.0), min(c.y * 1.06, 1.0), min(c.z * 1.04, 1.0), c.w}
	}
	shaft_cols := [18]Vec4{
		gr_dark, gr_moss, gr_dark, gr_mid, gr_mid,
		gr_hi, gr_mid, gr_mid, gr_mid, gr_hi,
		gr_hi, gr_dark, gr_mid, gr_hi, gr_hi,
		gr_trim_hi(gr_hi), gr_dark, gr_hi,
	}
	s2_emit_lathe_banded(m, base, yaw, shaft_prof[:], shaft_cols[:], 8, false, true)

	// 2. 8 high-resolution carved cloud-scroll relief panels wrapping all 8 octagonal shaft faces (16x64 grid!)
	{
		NU :: 16
		NV :: 64
		st := NU + 1
		pts := make([]Vec3, (NV + 1) * st, context.temp_allocator)
		cls := make([]Vec4, (NV + 1) * st, context.temp_allocator)
		y_bot: f32 = 0.245
		y_top: f32 = 0.900
		for fi in 0 ..< 8 {
			a0 := (f32(fi) + 0.5) * math.TAU / 8.0
			n_loc := Vec3{math.cos(a0), 0, math.sin(a0)}
			t_loc := Vec3{-math.sin(a0), 0, math.cos(a0)}
			n_w := rot_y(n_loc, yaw)
			face_r: f32 = 0.1165
			half_w: f32 = 0.044
			for iv in 0 ..= NV {
				v := f32(iv) / f32(NV)
				yy := y_bot + (y_top - y_bot) * v
				for iu in 0 ..= NU {
					u := f32(iu) / f32(NU)
					su := 2.0 * u - 1.0
					// Frame recess border + carved cloud-scroll S-wave relief
					in_u := clamp(1.0 - abs(su), f32(0.0), f32(1.0))
					in_v := min(v, 1.0 - v)
					border := clamp(min(in_u * 8.0, in_v * 18.0), f32(0.0), f32(1.0))
					wave := math.sin(su * math.PI * 1.65 + math.sin(v * math.TAU * 3.0) * 1.35)
					scroll := 0.5 + 0.5 * math.cos(v * math.TAU * 6.0 - su * 2.2)
					rel := border * (0.0042 + 0.0038 * wave * wave + 0.0026 * scroll)
					// Slight recessed channel along border
					if border < 0.85 {
						rel -= 0.0020 * (1.0 - border)
					}
					loc := n_loc * (face_r + rel) + t_loc * (su * half_w) + Vec3{0, yy, 0}
					pts[iv * st + iu] = P(base, yaw, loc)
					shade := 0.84 + 0.20 * clamp(rel / 0.010, f32(0.0), f32(1.0))
					if v < 0.14 {
						m_mix := (0.14 - v) / 0.14 * 0.45
						cls[iv * st + iu] = {
							lerp_f32(gr_mid.x * shade, gr_moss.x, m_mix),
							lerp_f32(gr_mid.y * shade, gr_moss.y, m_mix),
							lerp_f32(gr_mid.z * shade, gr_moss.z, m_mix),
							MAT_COBBLE,
						}
					} else {
						cls[iv * st + iu] = {
							clamp(gr_mid.x * shade, 0.04, 1.0),
							clamp(gr_mid.y * shade, 0.04, 1.0),
							clamp(gr_mid.z * shade, 0.04, 1.0),
							MAT_COBBLE,
						}
					}
				}
			}
			v_off := u32(len(m.verts))
			for iv in 0 ..= NV {
				v0, v1 := max(iv - 1, 0), min(iv + 1, NV)
				for iu in 0 ..= NU {
					u0, u1 := max(iu - 1, 0), min(iu + 1, NU)
					du := pts[iv * st + u1] - pts[iv * st + u0]
					dv := pts[v1 * st + iu] - pts[v0 * st + iu]
					nr := vec3_cross(du, dv)
					if mesh_dot(nr, n_w) < 0 { nr = -nr }
					n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : n_w
					append(&m.verts, Vertex3D{pts[iv * st + iu], n, cls[iv * st + iu], {f32(iu) / f32(NU), f32(iv) / f32(NV)}})
				}
			}
			for iv in 0 ..< NV {
				for iu in 0 ..< NU {
					ia := v_off + u32(iv * st + iu)
					ib := ia + 1
					ic := ia + u32(st) + 1
					id := ia + u32(st)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), n_w) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
		}
	}

	// 3. Carved granite hitch-eye torus at (-0.151, 0.974, 0) + hanging wrought-iron tie-ring!
	ax_x := rot_y({1, 0, 0}, yaw)
	ax_y := Vec3{0, 1, 0}
	ax_z := rot_y({0, 0, 1}, yaw)
	add_arch_torus(m, P(base, yaw, {-0.151, 0.974, 0}), ax_x, ax_y, 0.063, 0.017, 48, 12, gr_hi)
	add_arch_torus(m, P(base, yaw, {-0.205, 0.918, 0}), ax_z, ax_y, 0.048, 0.009, 32, 10, iron_c)

	// 4. Sculpted lotus capital collar & seated miniature guardian figure atop capital (y >= 1.322m)
	lotus_prof := [6][2]f32{
		{0.156, 1.318}, {0.172, 1.334}, {0.162, 1.356}, {0.144, 1.372}, {0.132, 1.380}, {0.095, 1.384},
	}
	lotus_cols := [5]Vec4{gr_dark, gr_hi, gr_hi, gr_mid, gr_hi}
	s2_emit_lathe_banded(m, base, yaw, lotus_prof[:], lotus_cols[:], 24, false, true)

	// 12 sculpted stone lotus petals ringing the capital rim
	for pi in 0 ..< 12 {
		pa := f32(pi) * math.TAU / 12.0
		dir_p := rot_y({math.cos(pa), 0, math.sin(pa)}, yaw)
		tan_p := rot_y({-math.sin(pa), 0, math.cos(pa)}, yaw)
		up_p := vec3_norm(Vec3{0, 1, 0} + dir_p * 0.35)
		s2_emit_ellip_basis(m, base + Vec3{0, 1.344, 0} + dir_p * 0.148, {0.030, 0.044, 0.016}, tan_p, up_p, dir_p, 12, 8, gr_hi)
	}

	// Guardian faces -X (toward the Tea Horse Road / courtyard approach)
	fx := -ax_x
	fz := -ax_z
	if !is_monkey {
		// Seated Miniature Qing Stone Guardian Lion (Shishi)
		s2_emit_ellip_basis(m, P(base, yaw, { 0.032, 1.448,  0.000}), {0.088, 0.072, 0.082}, fx, ax_y, fz, 24, 14, gr_mid)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.022, 1.525,  0.000}), {0.086, 0.094, 0.084}, fx, ax_y, fz, 24, 16, gr_hi)
		// Head, broad muzzle, snout & cheeks
		s2_emit_ellip_basis(m, P(base, yaw, {-0.044, 1.652,  0.000}), {0.074, 0.070, 0.076}, fx, ax_y, fz, 24, 16, gr_hi)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.104, 1.635,  0.000}), {0.036, 0.030, 0.046}, fx, ax_y, fz, 18, 10, gr_mid)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.126, 1.646,  0.000}), {0.018, 0.016, 0.024}, fx, ax_y, fz, 12, 8, gr_dark)
		for ss in ([2]f32{-1.0, 1.0}) {
			// Ears, bulging eyes & brow ridges
			s2_emit_ellip_basis(m, P(base, yaw, {-0.032, 1.716, ss * 0.056}), {0.020, 0.024, 0.016}, fx, ax_y, fz, 12, 8, gr_mid)
			s2_emit_ellip_basis(m, P(base, yaw, {-0.102, 1.674, ss * 0.034}), {0.015, 0.014, 0.016}, fx, ax_y, fz, 12, 8, gr_dark)
			s2_emit_ellip_basis(m, P(base, yaw, {-0.098, 1.688, ss * 0.036}), {0.020, 0.010, 0.022}, fx, ax_y, fz, 10, 6, gr_hi)
			// Muscular haunches, straight forelegs & clawed paws
			s2_emit_ellip_basis(m, P(base, yaw, { 0.036, 1.432, ss * 0.068}), {0.058, 0.052, 0.036}, fx, ax_y, fz, 16, 10, gr_mid)
			add_cylinder_between(m, P(base, yaw, {-0.066, 1.525, ss * 0.052}), P(base, yaw, {-0.072, 1.402, ss * 0.054}), 0.026, 0.022, 14, gr_hi, true)
			s2_emit_ellip_basis(m, P(base, yaw, {-0.088, 1.396, ss * 0.054}), {0.032, 0.018, 0.024}, fx, ax_y, fz, 14, 8, gr_mid)
		}
		// 14 spiral stone mane curls framing neck & crown
		for mi in 0 ..< 14 {
			ang := -1.85 + 3.70 * f32(mi) / 13.0
			row := f32(mi % 2)
			mc := P(base, yaw, {-0.014 + 0.058 * math.cos(ang), 1.622 + 0.052 * row - 0.014 * abs(ang), 0.074 * math.sin(ang)})
			s2_emit_ellip_basis(m, mc, {0.022, 0.022, 0.022}, fx, ax_y, fz, 12, 8, (mi % 2 == 0) ? gr_hi : gr_mid)
		}
		// Swept stone lion tail curling up the rear back
		tail_l := [7]Vec3{
			P(base, yaw, {0.088, 1.408, 0}),
			P(base, yaw, {0.118, 1.445, 0.012}),
			P(base, yaw, {0.122, 1.502, 0.018}),
			P(base, yaw, {0.104, 1.554, 0.008}),
			P(base, yaw, {0.086, 1.584, -0.004}),
			P(base, yaw, {0.072, 1.572, 0.000}),
			P(base, yaw, {0.084, 1.552, 0.004}),
		}
		tail_lr := [7]f32{0.022, 0.018, 0.016, 0.018, 0.026, 0.020, 0.012}
		add_tube_path(m, tail_l[:], tail_lr[:], 12, gr_hi, true)
	} else {
		// Seated Qing Stone Monkey ("Mashang Fenghou") cradling a longevity peach!
		s2_emit_ellip_basis(m, P(base, yaw, { 0.026, 1.446,  0.000}), {0.078, 0.068, 0.074}, fx, ax_y, fz, 24, 14, gr_mid)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.006, 1.534,  0.000}), {0.072, 0.088, 0.072}, fx, ax_y, fz, 24, 16, gr_hi)
		// Rounded monkey head, prominent brow, tapered muzzle & wide cupped ears
		s2_emit_ellip_basis(m, P(base, yaw, {-0.038, 1.658,  0.000}), {0.062, 0.060, 0.060}, fx, ax_y, fz, 24, 16, gr_hi)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.088, 1.644,  0.000}), {0.032, 0.026, 0.034}, fx, ax_y, fz, 18, 10, gr_mid)
		s2_emit_ellip_basis(m, P(base, yaw, {-0.084, 1.678,  0.000}), {0.026, 0.012, 0.044}, fx, ax_y, fz, 14, 8, gr_hi)
		for ss in ([2]f32{-1.0, 1.0}) {
			s2_emit_ellip_basis(m, P(base, yaw, {-0.034, 1.662, ss * 0.064}), {0.018, 0.026, 0.012}, fx, ax_y, fz, 14, 8, gr_mid)
			s2_emit_ellip_basis(m, P(base, yaw, {-0.094, 1.664, ss * 0.022}), {0.011, 0.011, 0.011}, fx, ax_y, fz, 10, 6, gr_dark)
			// Crouched hind knees & tucked feet
			s2_emit_ellip_basis(m, P(base, yaw, {-0.012, 1.432, ss * 0.066}), {0.056, 0.044, 0.032}, fx, ax_y, fz, 16, 10, gr_mid)
			s2_emit_ellip_basis(m, P(base, yaw, {-0.058, 1.396, ss * 0.058}), {0.034, 0.016, 0.022}, fx, ax_y, fz, 12, 8, gr_dark)
			// Bent forelimbs cradling the longevity peach in front of chest!
			arm_m := [4]Vec3{
				P(base, yaw, {-0.018, 1.576, ss * 0.062}),
				P(base, yaw, {-0.046, 1.520, ss * 0.078}),
				P(base, yaw, {-0.084, 1.512, ss * 0.052}),
				P(base, yaw, {-0.098, 1.530, ss * 0.026}),
			}
			arm_r := [4]f32{0.022, 0.019, 0.017, 0.016}
			add_tube_path(m, arm_m[:], arm_r[:], 12, gr_hi, true)
		}
		// Sculpted longevity peach (shoutao) held in both hands + stone stem & leaf!
		peach_prof := [7][2]f32{
			{0.008, 0.000}, {0.034, 0.012}, {0.046, 0.034}, {0.044, 0.058}, {0.032, 0.078}, {0.015, 0.092}, {0.003, 0.098},
		}
		peach_cols := [6]Vec4{peach_c, peach_c, gr_hi, peach_c, peach_c, gr_hi}
		s2_emit_lathe_banded(m, P(base, yaw, {-0.104, 1.498, 0}), yaw, peach_prof[:], peach_cols[:], 20, true, true)
		// Long curled monkey tail sweeping cleanly up the spine
		tail_m := [9]Vec3{
			P(base, yaw, {0.076, 1.404, 0.000}),
			P(base, yaw, {0.114, 1.425, 0.022}),
			P(base, yaw, {0.122, 1.478, 0.034}),
			P(base, yaw, {0.104, 1.538, 0.024}),
			P(base, yaw, {0.078, 1.584, 0.008}),
			P(base, yaw, {0.062, 1.616, -0.012}),
			P(base, yaw, {0.072, 1.632, -0.028}),
			P(base, yaw, {0.088, 1.622, -0.022}),
			P(base, yaw, {0.084, 1.606, -0.010}),
		}
		tail_mr := [9]f32{0.018, 0.016, 0.015, 0.014, 0.013, 0.012, 0.011, 0.010, 0.008}
		add_tube_path(m, tail_m[:], tail_mr[:], 12, gr_mid, true)
	}
}

// =========================================================================
// 10. SUSPENDED CARVED ZHAOPAI SIGNBOARD CRAFT (YUNWEN, GILT CALLIGRAPHY, CHAINS & TASSELS)
// =========================================================================
@(private="file")
s2_add_zhaopai_craft :: proc(m: ^Mesh_Data, center: Vec3, yaw, facing, s: f32, glyph_u: [4]f32) {
	Q :: proc(c: Vec3, u, v, d, yaw, facing, s: f32) -> Vec3 {
		return c + rot_y({facing * d * s, v * s, -facing * u * s}, yaw)
	}
	wood_c := Vec4{0.26, 0.115, 0.056, MAT_WOOD}
	gilt   := Vec4{0.88, 0.61, 0.17, MAT_GLAZED}
	brass  := Vec4{0.66, 0.43, 0.13, MAT_GLAZED}
	silk_r := Vec4{0.62, 0.105, 0.068, MAT_MATTE}
	silk_d := Vec4{0.44, 0.072, 0.048, MAT_MATTE}

	// 1. Pierced yunwen openwork side ear loops (4 corners x 3 concentric openwork cloud loops + gilt highlights!)
	loop_spec := [3][4]f32{
		{1.155, 0.215, 0.052, 0.034},
		{1.235, 0.155, 0.042, 0.028},
		{1.175, 0.115, 0.032, 0.022},
	}
	for su in ([2]f32{-1.0, 1.0}) {
		for sv in ([2]f32{-1.0, 1.0}) {
			// Tapered openwork rail connectors bridging signboard frame to ear loops
			add_cylinder_between(m, Q(center, su * 1.070, sv * 0.220, 0.047, yaw, facing, s), Q(center, su * 1.132, sv * 0.215, 0.047, yaw, facing, s), 0.011 * s, 0.008 * s, 8, wood_c, true)
			add_cylinder_between(m, Q(center, su * 1.070, sv * 0.118, 0.047, yaw, facing, s), Q(center, su * 1.145, sv * 0.115, 0.047, yaw, facing, s), 0.010 * s, 0.007 * s, 8, wood_c, true)
			for j in 0 ..< 3 {
				cu, cv, ru, rv := loop_spec[j][0], loop_spec[j][1], loop_spec[j][2], loop_spec[j][3]
				pts_w: [24]Vec3
				pts_g: [24]Vec3
				for k in 0 ..< 24 {
					a := math.TAU * f32(k) / 24.0
					ca, sa := math.cos(a), math.sin(a)
					pu := su * (cu + ru * ca * (1.0 + 0.14 * sa))
					pv := sv * (cv + rv * sa)
					pts_w[k] = Q(center, pu, pv, 0.047, yaw, facing, s)
					pts_g[k] = Q(center, pu, pv, 0.056, yaw, facing, s)
				}
				s2_emit_closed_tube(m, pts_w[:], 0.0095 * s, 8, wood_c)
				s2_emit_closed_tube(m, pts_g[:], 0.0032 * s, 6, gilt)
			}
		}
	}

	// 2. Sculpted 3D quadratic-Bezier gilt brush calligraphy strokes on all 4 glyph positions!
	// Each stroke is [3][2]f32 = {P0, P1, P2} in glyph-local [-0.15..0.15] x [-0.18..0.18]
	strokes_9 := [9][3][2]f32{
		{{-0.135,  0.145}, { 0.000,  0.160}, { 0.135,  0.140}}, // top horizontal
		{{-0.055,  0.175}, {-0.058,  0.125}, {-0.050,  0.088}}, // grass radical left
		{{ 0.055,  0.175}, { 0.052,  0.125}, { 0.048,  0.088}}, // grass radical right
		{{ 0.000,  0.095}, {-0.068,  0.038}, {-0.145, -0.025}}, // sweeping left pie
		{{ 0.000,  0.095}, { 0.072,  0.036}, { 0.148, -0.030}}, // sweeping right na
		{{-0.095, -0.032}, { 0.000, -0.022}, { 0.095, -0.036}}, // mid horizontal
		{{ 0.000,  0.022}, { 0.002, -0.070}, {-0.004, -0.172}}, // central vertical hook
		{{-0.058, -0.078}, {-0.088, -0.118}, {-0.128, -0.156}}, // left flare
		{{ 0.058, -0.078}, { 0.092, -0.118}, { 0.132, -0.154}}, // right flare
	}
	strokes_7 := [7][3][2]f32{
		{{-0.118,  0.152}, { 0.000,  0.166}, { 0.122,  0.146}},
		{{-0.125,  0.062}, { 0.000,  0.076}, { 0.132,  0.054}},
		{{ 0.004,  0.168}, { 0.000,  0.000}, {-0.008, -0.168}},
		{{-0.088,  0.012}, {-0.095, -0.068}, {-0.082, -0.138}},
		{{ 0.088,  0.012}, { 0.096, -0.068}, { 0.084, -0.138}},
		{{-0.084, -0.042}, { 0.000, -0.036}, { 0.086, -0.046}},
		{{-0.096, -0.144}, { 0.002, -0.136}, { 0.104, -0.148}},
	}
	for gi in 0 ..< 4 {
		gu := glyph_u[gi]
		use_9 := (gi == 1 || gi == 2)
		n_st := use_9 ? 9 : 7
		sc_u: f32 = (gi == 0) ? 0.94 : ((gi == 3) ? 0.92 : 1.00)
		for si in 0 ..< n_st {
			st: [3][2]f32
			if use_9 {
				st = strokes_9[si]
			} else {
				st = strokes_7[si]
			}
			p0, p1, p2 := st[0], st[1], st[2]
			q_pts: [13]Vec3
			q_rad: [13]f32
			for k in 0 ..< 13 {
				t := f32(k) / 12.0
				om := 1.0 - t
				bu := om * om * p0[0] + 2.0 * om * t * p1[0] + t * t * p2[0]
				bv := om * om * p0[1] + 2.0 * om * t * p1[1] + t * t * p2[1]
				if gi == 2 { bu = -bu * 0.95 }
				q_pts[k] = Q(center, gu + bu * sc_u, bv, 0.077 + 0.004 * math.sin(math.PI * t), yaw, facing, s)
				q_rad[k] = s * (0.0045 + 0.0105 * math.sin(math.PI * t) + 0.0030 * (1.0 - t))
			}
			add_tube_path(m, q_pts[:], q_rad[:], 8, gilt, true)
		}
	}

	// 3. Interlocking 5-link toroidal brass suspension chains on both sides (su = +/-1)
	for su in ([2]f32{-1.0, 1.0}) {
		u_ch := su * 0.78
		// Top board eye bracket
		add_cylinder(m, Q(center, u_ch, 0.338, 0, yaw, facing, s), 0.022 * s, 0.018 * s, 0.034 * s, 12, brass)
		for li in 0 ..< 5 {
			vc := 0.362 + 0.044 * f32(li)
			lpts: [16]Vec3
			for k in 0 ..< 16 {
				a := math.TAU * f32(k) / 16.0
				ca, sa := math.cos(a), math.sin(a)
				if li % 2 == 0 {
					lpts[k] = Q(center, u_ch + 0.015 * ca, vc + 0.027 * sa, 0, yaw, facing, s)
				} else {
					lpts[k] = Q(center, u_ch, vc + 0.027 * sa, 0.015 * ca, yaw, facing, s)
				}
			}
			s2_emit_closed_tube(m, lpts[:], 0.0052 * s, 8, brass)
		}
	}

	// 4. Paired hanging crimson silk tassels suspended beneath signboard bottom corners!
	for su in ([2]f32{-1.0, 1.0}) {
		u_ts := su * 0.96
		// Brass hanging ring & turned bell ferrule
		ferr_p := [6][2]f32{
			{0.009 * s, 0.000 * s}, {0.015 * s, -0.014 * s}, {0.022 * s, -0.036 * s},
			{0.028 * s, -0.054 * s}, {0.025 * s, -0.062 * s}, {0.018 * s, -0.062 * s},
		}
		ferr_c := [5]Vec4{brass, gilt, brass, gilt, brass}
		s2_emit_lathe_banded(m, Q(center, u_ts, -0.322, 0, yaw, facing, s), yaw, ferr_p[:], ferr_c[:], 16, true, true)
		// 12 gently flared crimson silk tassel strands descending to v = -0.56
		for ti in 0 ..< 12 {
			ta := math.TAU * f32(ti) / 12.0
			ct, st_a := math.cos(ta), math.sin(ta)
			sp: [9]Vec3
			sr: [9]f32
			for k in 0 ..< 9 {
				t := f32(k) / 8.0
				rad_s := 0.016 + 0.018 * t * t
				sway := 0.012 * t * t * math.sin(ta + su * 0.9)
				sp[k] = Q(center, u_ts + rad_s * ct + sway, -0.382 - 0.178 * t, rad_s * st_a, yaw, facing, s)
				sr[k] = s * (0.0052 - 0.0018 * t)
			}
			add_tube_path(m, sp[:], sr[:], 6, (ti % 2 == 0) ? silk_r : silk_d, true)
		}
	}
}

// =========================================================================
// 11. TIERED ROSEWOOD PORCELAIN & TEAWARE DISPLAY SHELF (TEA SUPPLIER PORCH)
// =========================================================================
@(private="file")
s2_add_supplier_porcelain_shelf :: proc(m: ^Mesh_Data, cnt_w: Vec3, shop_yaw: f32) {
	P :: proc(c: Vec3, y: f32, q: Vec3) -> Vec3 { return c + rot_y(q, y) }

	rose_w   := Vec4{0.255, 0.096, 0.058, MAT_WOOD}
	rose_dk  := Vec4{0.168, 0.062, 0.038, MAT_WOOD}
	brass_c  := Vec4{0.765, 0.545, 0.195, MAT_GLAZED}
	brass_dk := Vec4{0.545, 0.372, 0.132, MAT_GLAZED}
	paper_c  := Vec4{0.835, 0.775, 0.655, MAT_MATTE}
	paper_sh := Vec4{0.725, 0.662, 0.548, MAT_MATTE}
	cinn_c   := Vec4{0.685, 0.125, 0.072, MAT_MATTE}
	porc_c   := Vec4{0.915, 0.922, 0.895, MAT_GLAZED}
	cobalt_c := Vec4{0.145, 0.255, 0.545, MAT_GLAZED}
	yixing_c := Vec4{0.348, 0.158, 0.095, MAT_GLAZED}
	yixing_d := Vec4{0.255, 0.112, 0.068, MAT_GLAZED}
	celad_c  := Vec4{0.635, 0.742, 0.658, MAT_GLAZED}
	celad_hi := Vec4{0.725, 0.818, 0.735, MAT_GLAZED}

	// 1. 4 chamfered rosewood uprights + top scrolled crest rail + rear slatted gallery
	for px in ([2]f32{-0.393, -0.047}) {
		for pz in ([2]f32{-0.488, 0.865}) {
			add_beveled_box(m, P(cnt_w, shop_yaw, {px, 1.930, pz}), {0.022, 0.646, 0.022}, shop_yaw, 0.004, rose_w)
			add_cylinder(m, P(cnt_w, shop_yaw, {px, 2.250, pz}), 0.015, 0.008, 0.028, 12, brass_c)
		}
	}
	// Rear rosewood cornice & 7 thin gallery slats along x = -0.393
	add_beveled_box(m, P(cnt_w, shop_yaw, {-0.393, 2.248, 0.1885}), {0.020, 0.026, 1.375}, shop_yaw, 0.004, rose_dk)
	for si in 0 ..< 7 {
		sz := -0.395 + 0.1945 * f32(si)
		add_beveled_box(m, P(cnt_w, shop_yaw, {-0.395, 1.998, sz}), {0.010, 0.440, 0.014}, shop_yaw, 0.002, rose_dk)
	}

	// 2. 3 rosewood display shelves with ogee fascias, brass inlay strips & 22 raised brass lozenges each!
	for k in 0 ..< 3 {
		hk := 1.801 + 0.198 * f32(k)
		add_beveled_box(m, P(cnt_w, shop_yaw, {-0.220, hk - 0.011, 0.1885}), {0.362, 0.022, 1.368}, shop_yaw, 0.004, rose_w)
		add_beveled_box(m, P(cnt_w, shop_yaw, {-0.040, hk - 0.024, 0.1885}), {0.014, 0.024, 1.356}, shop_yaw, 0.003, rose_dk)
		add_box(m, P(cnt_w, shop_yaw, {-0.032, hk - 0.022, 0.1885}), {0.004, 0.006, 1.340}, shop_yaw, brass_c)
		for li in 0 ..< 22 {
			lz := -0.450 + 1.276 * f32(li) / 21.0
			add_beveled_box(m, P(cnt_w, shop_yaw, {-0.031, hk - 0.022, lz}), {0.006, 0.013, 0.016}, shop_yaw, 0.002, brass_c)
		}
	}

	// 3. Curated Tea Supplier Showcase Vessels across all 3 shelves (24 hero items!)
	// Bottom Shelf k=0: i=0..<4 stacked pleated paper Pu'er tea cakes; i=4..<8 brass scoop tins w/ scoops
	cake_prof := [6][2]f32{
		{0.056, 0.000}, {0.062, 0.005}, {0.063, 0.014}, {0.061, 0.022}, {0.053, 0.026}, {0.008, 0.027},
	}
	cake_cols := [5]Vec4{paper_sh, paper_c, paper_c, paper_sh, paper_c}
	tin_prof := [10][2]f32{
		{0.042, 0.000}, {0.047, 0.006}, {0.048, 0.022}, {0.048, 0.104}, {0.051, 0.110},
		{0.046, 0.115}, {0.048, 0.122}, {0.046, 0.132}, {0.036, 0.136}, {0.006, 0.138},
	}
	tin_cols := [9]Vec4{brass_dk, brass_c, brass_c, brass_c, brass_dk, brass_c, brass_dk, brass_c, brass_c}

	for i in 0 ..< 4 {
		q0 := P(cnt_w, shop_yaw, {-0.213, 1.801, -0.380 + 0.162 * f32(i)})
		for st in 0 ..< 3 {
			cp := q0 + Vec3{0, 0.027 * f32(st), 0}
			s2_emit_lathe_banded(m, cp, shop_yaw + f32(st) * 0.25, cake_prof[:], cake_cols[:], 48, true, true)
			// 24 subtle radial paper wrapper pleats on top face
			if st == 2 {
				for pl in 0 ..< 24 {
					pa := math.TAU * f32(pl) / 24.0
					p_in := cp + rot_y({0.014 * math.cos(pa), 0.0275, 0.014 * math.sin(pa)}, shop_yaw)
					p_ou := cp + rot_y({0.054 * math.cos(pa), 0.0255, 0.054 * math.sin(pa)}, shop_yaw)
					add_cylinder_between(m, p_in, p_ou, 0.0016, 0.0022, 4, paper_sh, false)
				}
				add_cylinder(m, cp + Vec3{0, 0.027, 0}, 0.016, 0.016, 0.003, 16, cinn_c)
				add_arch_torus(m, cp + Vec3{0, 0.0285, 0}, rot_y({1, 0, 0}, shop_yaw), rot_y({0, 0, 1}, shop_yaw), 0.020, 0.0020, 20, 6, brass_c)
			}
		}
	}
	for i in 4 ..< 8 {
		q0 := P(cnt_w, shop_yaw, {-0.213, 1.801, -0.380 + 0.162 * f32(i)})
		s2_emit_lathe_banded(m, q0, shop_yaw, tin_prof[:], tin_cols[:], 40, true, true)
		add_sphere(m, q0 + Vec3{0, 0.145, 0}, 0.010, 8, 12, brass_c)
		// Angled brass tea scoop leaning against the tin
		sc_a := q0 + rot_y({0.056, 0.006, -0.028}, shop_yaw)
		sc_b := q0 + rot_y({0.052, 0.098,  0.032}, shop_yaw)
		add_cylinder_between(m, sc_a, sc_b, 0.0038, 0.0046, 8, brass_c, true)
		z2_emit_ellipsoid(m, sc_a + Vec3{0, 0.010, 0}, {0.016, 0.009, 0.022}, shop_yaw + 0.4, 8, 14, brass_c)
	}

	// Middle Shelf k=1: i=0..<4 nested Jingdezhen porcelain bowls; i=4..<8 Yixing teapots!
	bowl_p := [10][2]f32{
		{0.024, 0.000}, {0.027, 0.006}, {0.044, 0.018}, {0.058, 0.036}, {0.062, 0.052},
		{0.060, 0.055}, {0.056, 0.052}, {0.052, 0.036}, {0.038, 0.018}, {0.020, 0.010},
	}
	bowl_c := [9]Vec4{porc_c, cobalt_c, porc_c, porc_c, cobalt_c, cobalt_c, porc_c, porc_c, porc_c}
	pot_p := [12][2]f32{
		{0.030, 0.000}, {0.036, 0.006}, {0.054, 0.024}, {0.060, 0.048}, {0.054, 0.072}, {0.038, 0.086},
		{0.034, 0.091}, {0.038, 0.094}, {0.032, 0.104}, {0.016, 0.112}, {0.007, 0.114}, {0.012, 0.123},
	}
	pot_c := [11]Vec4{yixing_d, yixing_c, yixing_c, yixing_c, yixing_c, yixing_d, yixing_d, yixing_c, yixing_c, yixing_d, yixing_c}

	for i in 0 ..< 4 {
		q1 := P(cnt_w, shop_yaw, {-0.213, 1.999, -0.380 + 0.162 * f32(i)})
		for nb in 0 ..< 3 {
			bp := q1 + Vec3{0, 0.022 * f32(nb), 0}
			s2_emit_lathe_banded(m, bp, shop_yaw, bowl_p[:], bowl_c[:], 56, true, false)
			// 14 cobalt blue lotus-petal accents around outer lip
			if nb == 2 {
				for pi in 0 ..< 14 {
					pa := math.TAU * f32(pi) / 14.0
					lp := bp + rot_y({0.061 * math.cos(pa), 0.044, 0.061 * math.sin(pa)}, shop_yaw)
					z2_emit_ellipsoid(m, lp, {0.006, 0.008, 0.006}, shop_yaw, 6, 8, cobalt_c)
				}
			}
		}
	}
	for i in 4 ..< 8 {
		q1 := P(cnt_w, shop_yaw, {-0.213, 1.999, -0.380 + 0.162 * f32(i)})
		pyaw := shop_yaw + 0.25 * f32(i - 5)
		s2_emit_lathe_banded(m, q1, pyaw, pot_p[:], pot_c[:], 48, true, true)
		// S-curved cubic-Bezier Yixing spout (18x12)
		sp_pts: [18]Vec3
		sp_rad: [18]f32
		s0 := Vec3{0.054, 0.036, 0}
		s1 := Vec3{0.076, 0.042, 0}
		s2 := Vec3{0.082, 0.076, 0}
		s3 := Vec3{0.102, 0.092, 0}
		for k in 0 ..< 18 {
			t := f32(k) / 17.0
			om := 1.0 - t
			lp := s0 * (om * om * om) + s1 * (3.0 * om * om * t) + s2 * (3.0 * om * t * t) + s3 * (t * t * t)
			sp_pts[k] = q1 + rot_y(lp, pyaw)
			sp_rad[k] = 0.0135 - 0.0072 * t
		}
		add_tube_path(m, sp_pts[:], sp_rad[:], 12, yixing_c, true)
		// Ear handle (24x10)
		hd_pts: [24]Vec3
		hd_rad: [24]f32
		h0 := Vec3{-0.044, 0.078, 0}
		h1 := Vec3{-0.102, 0.088, 0}
		h2 := Vec3{-0.106, 0.026, 0}
		h3 := Vec3{-0.048, 0.022, 0}
		for k in 0 ..< 24 {
			t := f32(k) / 23.0
			om := 1.0 - t
			lp := h0 * (om * om * om) + h1 * (3.0 * om * om * t) + h2 * (3.0 * om * t * t) + h3 * (t * t * t)
			hd_pts[k] = q1 + rot_y(lp, pyaw)
			hd_rad[k] = 0.0072
		}
		add_tube_path(m, hd_pts[:], hd_rad[:], 10, yixing_d, true)
	}

	// Top Shelf k=2: i=0..<8 56-sector celadon tea caddies with 16 vertical fluted ribs & brass lid knobs!
	cad_p := [11][2]f32{
		{0.036, 0.000}, {0.042, 0.008}, {0.056, 0.032}, {0.060, 0.072}, {0.054, 0.112},
		{0.036, 0.132}, {0.038, 0.138}, {0.040, 0.146}, {0.034, 0.156}, {0.016, 0.162}, {0.006, 0.164},
	}
	cad_c := [10]Vec4{celad_c, celad_c, celad_hi, celad_hi, celad_c, brass_c, brass_c, celad_hi, celad_c, celad_hi}
	for i in 0 ..< 8 {
		q2 := P(cnt_w, shop_yaw, {-0.213, 2.197, -0.380 + 0.162 * f32(i)})
		s2_emit_lathe_banded(m, q2, shop_yaw, cad_p[:], cad_c[:], 56, true, true)
		add_sphere(m, q2 + Vec3{0, 0.172, 0}, 0.011, 8, 12, brass_c)
		// 16 sculpted vertical celadon melon ribs hugging the caddy belly
		for ri in 0 ..< 16 {
			ra := math.TAU * f32(ri) / 16.0
			ca, sa := math.cos(ra), math.sin(ra)
			rp := [5]Vec3{
				q2 + rot_y({0.045 * ca, 0.014, 0.045 * sa}, shop_yaw),
				q2 + rot_y({0.058 * ca, 0.040, 0.058 * sa}, shop_yaw),
				q2 + rot_y({0.062 * ca, 0.074, 0.062 * sa}, shop_yaw),
				q2 + rot_y({0.056 * ca, 0.106, 0.056 * sa}, shop_yaw),
				q2 + rot_y({0.042 * ca, 0.126, 0.042 * sa}, shop_yaw),
			}
			rr := [5]f32{0.0028, 0.0040, 0.0045, 0.0038, 0.0026}
			add_tube_path(m, rp[:], rr[:], 6, celad_hi, true)
		}
	}
}

// =========================================================================
// 12. RECESSED GRANITE COURTYARD STORM-DRAIN CHANNEL W/ CAST-IRON COIN GRATES
// =========================================================================
@(private="file")
s2_add_courtyard_drain :: proc(m: ^Mesh_Data, center: Vec3, yaw: f32) {
	if abs(center.x - road_center_x(center.z)) < 3.45 {
		return
	}
	b_cx, b_rz, b_yaw := bridge_frame()
	GP :: proc(c: Vec3, yaw, u, v, dy, b_cx, b_rz, b_yaw: f32) -> Vec3 {
		wp := c + rot_y({u, 0, v}, yaw)
		return {wp.x, rendered_terrain_height(wp.x, wp.z, b_cx, b_rz, b_yaw) + dy, wp.z}
	}

	gr_hi   := Vec4{0.535, 0.515, 0.472, MAT_COBBLE}
	gr_mid  := Vec4{0.445, 0.428, 0.392, MAT_COBBLE}
	gr_wet  := Vec4{0.265, 0.272, 0.258, MAT_COBBLE}
	bed_wet := Vec4{0.115, 0.128, 0.132, MAT_GLAZED}
	iron_c  := Vec4{0.185, 0.192, 0.205, MAT_GLAZED}
	iron_hi := Vec4{0.265, 0.272, 0.282, MAT_GLAZED}

	// 1. Flush beveled granite perimeter catch-channel frame conforming per-vertex to terrain!
	// Cross-section from outer buried skirt (-0.024) up over beveled coping (+0.032) down to inner ledge (+0.018) and catch bed (+0.002)
	prof := [8][2]f32{
		{0.068, -0.024}, {0.062,  0.014}, {0.048,  0.030}, {0.014,  0.032},
		{0.002,  0.028}, {0.000,  0.018}, {-0.010, 0.018}, {-0.012, 0.002},
	}
	p_cols := [7]Vec4{gr_wet, gr_mid, gr_hi, gr_hi, gr_mid, gr_wet, gr_wet}
	hu: f32 = 0.112
	hv: f32 = 0.422
	N_PERIM :: 84
	// 4 perimeter sides (12+30+12+30 = 84 stations) around inner rectangle [-hu..hu] x [-hv..hv]
	per_pts := make([]Vec3, N_PERIM * 8, context.temp_allocator)
	per_u: [N_PERIM]f32
	per_v: [N_PERIM]f32
	per_ou: [N_PERIM]f32
	per_ov: [N_PERIM]f32
	idx := 0
	for k in 0 ..< 12 {
		t := f32(k) / 12.0
		per_u[idx] = -hu + 2.0 * hu * t; per_v[idx] = -hv; per_ou[idx] = (k == 0) ? -1.0 : 0.0; per_ov[idx] = -1.0; idx += 1
	}
	for k in 0 ..< 30 {
		t := f32(k) / 30.0
		per_u[idx] = hu; per_v[idx] = -hv + 2.0 * hv * t; per_ou[idx] = 1.0; per_ov[idx] = (k == 0) ? -1.0 : 0.0; idx += 1
	}
	for k in 0 ..< 12 {
		t := f32(k) / 12.0
		per_u[idx] = hu - 2.0 * hu * t; per_v[idx] = hv; per_ou[idx] = (k == 0) ? 1.0 : 0.0; per_ov[idx] = 1.0; idx += 1
	}
	for k in 0 ..< 30 {
		t := f32(k) / 30.0
		per_u[idx] = -hu; per_v[idx] = hv - 2.0 * hv * t; per_ou[idx] = -1.0; per_ov[idx] = (k == 0) ? 1.0 : 0.0; idx += 1
	}
	for s in 0 ..< N_PERIM {
		for k in 0 ..< 8 {
			off := prof[k][0]
			dy  := prof[k][1]
			per_pts[s * 8 + k] = GP(center, yaw, per_u[s] + per_ou[s] * off, per_v[s] + per_ov[s] * off, dy, b_cx, b_rz, b_yaw)
		}
	}
	for s in 0 ..< N_PERIM {
		sn := (s + 1) % N_PERIM
		ou_m := 0.5 * (per_ou[s] + per_ou[sn])
		ov_m := 0.5 * (per_ov[s] + per_ov[sn])
		out_w := rot_y({ou_m, 0, ov_m}, yaw)
		for k in 0 ..< 7 {
			qa := per_pts[s * 8 + k]
			qb := per_pts[sn * 8 + k]
			qc := per_pts[sn * 8 + k + 1]
			qd := per_pts[s * 8 + k + 1]
			en := Vec3{0, 1, 0}
			if k == 0 || k == 1 {
				en = vec3_norm(out_w + Vec3{0, 0.35, 0})
			} else if k == 4 || k == 6 {
				en = vec3_norm(-out_w + Vec3{0, 0.25, 0})
			}
			z2_emit_quad_flat(m, qa, qb, qc, qd, en, p_cols[k])
		}
	}

	// 2. Dark wet recessed slate catch bed (20x72 indexed grid conforming smoothly to terrain +0.002m!)
	{
		BU :: 20
		BV :: 72
		bst := BU + 1
		b_off := u32(len(m.verts))
		for iv in 0 ..= BV {
			tv := f32(iv) / f32(BV)
			vv := -hv + 2.0 * hv * tv
			for iu in 0 ..= BU {
				tu := f32(iu) / f32(BU)
				uu := -hu + 2.0 * hu * tu
				rip := 0.0012 * math.sin(tu * math.TAU * 3.0) * math.cos(tv * math.TAU * 5.0)
				bp := GP(center, yaw, uu, vv, 0.0025 + rip, b_cx, b_rz, b_yaw)
				append(&m.verts, Vertex3D{bp, {0, 1, 0}, bed_wet, {tu, tv}})
			}
		}
		for iv in 0 ..< BV {
			for iu in 0 ..< BU {
				ia := b_off + u32(iv * bst + iu)
				ib := ia + 1
				ic := ia + u32(bst) + 1
				id := ia + u32(bst)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), {0, 1, 0}) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}

	// 3. Twin cast-iron side bearing rails (u = +/-0.091) + 6 pierced antique copper-coin grates!
	for su in ([2]f32{-1.0, 1.0}) {
		add_cylinder_between(
			m,
			GP(center, yaw, su * 0.091, -0.410, 0.022, b_cx, b_rz, b_yaw),
			GP(center, yaw, su * 0.091,  0.410, 0.022, b_cx, b_rz, b_yaw),
			0.0075, 0.0075, 10, iron_c, true,
		)
	}
	// 6 pierced square-hole coin grates (64 angular sectors x 8 profile bands = crisp outer rim + open square eye!)
	coin_s := [8][2]f32{
		{1.00, 0.017}, {1.00, 0.025}, {0.91, 0.028}, {0.72, 0.028},
		{0.64, 0.025}, {0.64, 0.017}, {0.72, 0.015}, {0.91, 0.015},
	}
	CN_G :: 64
	for j in 0 ..< 6 {
		vj := -0.340 + 0.136 * f32(j)
		ring_p: [8][CN_G]Vec3
		for i in 0 ..< CN_G {
			a := math.TAU * f32(i) / f32(CN_G)
			ca, sa := math.cos(a), math.sin(a)
			r_out: f32 = 0.056
			r_sq  := 0.020 / max(abs(ca), abs(sa))
			for k in 0 ..< 8 {
				t_r := (coin_s[k][0] - 0.64) / 0.36
				rr := r_sq + (r_out - r_sq) * t_r
				ring_p[k][i] = GP(center, yaw, rr * ca, vj + rr * sa, coin_s[k][1], b_cx, b_rz, b_yaw)
			}
		}
		for k in 0 ..< 8 {
			kn := (k + 1) % 8
			fc := (k == 2 || k == 3) ? iron_hi : iron_c
			for i in 0 ..< CN_G {
				in_i := (i + 1) % CN_G
				qa, qb, qc, qd := ring_p[k][i], ring_p[k][in_i], ring_p[kn][in_i], ring_p[kn][i]
				en := Vec3{0, 1, 0}
				if k == 0 {
					am := math.TAU * (f32(i) + 0.5) / f32(CN_G)
					en = rot_y({math.cos(am), 0, math.sin(am)}, yaw)
				} else if k == 4 {
					am := math.TAU * (f32(i) + 0.5) / f32(CN_G)
					en = rot_y({-math.cos(am), 0, -math.sin(am)}, yaw)
				} else if k == 6 || k == 7 {
					en = {0, -1, 0}
				}
				z2_emit_quad_flat(m, qa, qb, qc, qd, en, fc)
			}
		}
		// 4 cardinal forged tie-bars linking coin ring to side rails & neighboring rings
		for su in ([2]f32{-1.0, 1.0}) {
			add_cylinder_between(m, GP(center, yaw, su * 0.053, vj, 0.022, b_cx, b_rz, b_yaw), GP(center, yaw, su * 0.091, vj, 0.022, b_cx, b_rz, b_yaw), 0.0055, 0.0055, 8, iron_c, false)
		}
		if j < 5 {
			add_cylinder_between(m, GP(center, yaw, 0, vj + 0.053, 0.022, b_cx, b_rz, b_yaw), GP(center, yaw, 0, vj + 0.083, 0.022, b_cx, b_rz, b_yaw), 0.0055, 0.0055, 8, iron_c, false)
		}
	}
}

// =========================================================================
// 13. TILED-EAVE LEAN-TO CEDAR FIREWOOD SHED, RAIN-CATCH JAR & SUOYI CAPE
// =========================================================================
@(private="file")
s2_add_firewood_shed_and_suoyi :: proc(
	m: ^Mesh_Data,
	origin, ax_u, ax_n: Vec3,
	depth_q: f32,
	suoyi_peg, suoyi_d, suoyi_l: Vec3,
	add_lower_logs: bool,
) {
	P :: proc(o, u, n: Vec3, dq, uu, yy, vv: f32) -> Vec3 {
		return o + u * uu + Vec3{0, yy, 0} + n * (vv * dq)
	}
	emit_basis_box :: proc(m: ^Mesh_Data, c, u, y, n: Vec3, su, sy, sn: f32, col: Vec4) {
		hu, hy, hn := su * 0.5, sy * 0.5, sn * 0.5
		p000 := c - u * hu - y * hy - n * hn
		p100 := c + u * hu - y * hy - n * hn
		p110 := c + u * hu + y * hy - n * hn
		p010 := c - u * hu + y * hy - n * hn
		p001 := c - u * hu - y * hy + n * hn
		p101 := c + u * hu - y * hy + n * hn
		p111 := c + u * hu + y * hy + n * hn
		p011 := c - u * hu + y * hy + n * hn
		z2_emit_quad_flat(m, p001, p101, p111, p011,  n, col)
		z2_emit_quad_flat(m, p100, p000, p010, p110, -n, col)
		z2_emit_quad_flat(m, p101, p100, p110, p111,  u, col)
		z2_emit_quad_flat(m, p000, p001, p011, p010, -u, col)
		z2_emit_quad_flat(m, p011, p111, p110, p010,  y, col)
		z2_emit_quad_flat(m, p000, p100, p101, p001, -y, col)
	}

	ax_y := Vec3{0, 1, 0}
	cedar_dk := Vec4{0.265, 0.142, 0.072, MAT_WOOD}
	cedar_md := Vec4{0.395, 0.228, 0.112, MAT_WOOD}
	bark_c   := Vec4{0.252, 0.168, 0.102, MAT_WOOD}
	heart_c  := Vec4{0.685, 0.515, 0.305, MAT_WOOD}
	heart_rg := Vec4{0.535, 0.365, 0.195, MAT_WOOD}
	tile_c   := Vec4{0.225, 0.278, 0.305, MAT_ROOF}
	tile_rib := Vec4{0.275, 0.342, 0.365, MAT_ROOF}
	jar_glz  := Vec4{0.285, 0.155, 0.088, MAT_GLAZED}
	jar_ter  := Vec4{0.445, 0.245, 0.145, MAT_MATTE}
	jar_wat  := Vec4{0.145, 0.235, 0.225, MAT_GLAZED}
	bam_c    := Vec4{0.645, 0.515, 0.245, MAT_BAMBOO}
	straw_hi := Vec4{0.625, 0.505, 0.275, MAT_MATTE}
	straw_md := Vec4{0.485, 0.375, 0.195, MAT_MATTE}
	coir_dk  := Vec4{0.255, 0.185, 0.105, MAT_MATTE}

	// 1. 4 cedar posts, crossrails & diagonal braces framing the lean-to firewood shed!
	for su in ([2]f32{-0.60, 0.60}) {
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, su, -0.02, 0.06), P(origin, ax_u, ax_n, depth_q, su, 1.30, 0.06), 0.036, 0.034, 10, cedar_dk, true)
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, su, -0.02, 0.44), P(origin, ax_u, ax_n, depth_q, su, 1.08, 0.44), 0.034, 0.032, 10, cedar_dk, true)
		// Side horizontal rails & angled eave tie
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, su, 0.18, 0.06), P(origin, ax_u, ax_n, depth_q, su, 0.18, 0.44), 0.024, 0.024, 8, cedar_md, true)
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, su, 0.62, 0.06), P(origin, ax_u, ax_n, depth_q, su, 0.62, 0.44), 0.024, 0.024, 8, cedar_md, true)
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, su, 1.28, 0.06), P(origin, ax_u, ax_n, depth_q, su, 1.06, 0.44), 0.028, 0.026, 8, cedar_dk, true)
	}
	// Rear & front purlins + X-diagonal rear braces
	add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, -0.72, 1.29, 0.06), P(origin, ax_u, ax_n, depth_q, 0.72, 1.29, 0.06), 0.030, 0.030, 10, cedar_dk, true)
	add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, -0.72, 1.07, 0.44), P(origin, ax_u, ax_n, depth_q, 0.72, 1.07, 0.44), 0.030, 0.030, 10, cedar_dk, true)
	add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, -0.58, 0.18, 0.06), P(origin, ax_u, ax_n, depth_q, 0.58, 1.24, 0.06), 0.018, 0.018, 8, cedar_md, true)
	add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q,  0.58, 0.18, 0.06), P(origin, ax_u, ax_n, depth_q, -0.58, 1.24, 0.06), 0.018, 0.018, 8, cedar_md, true)

	// 2. Sloped roof sheathing, 12 cedar rafters, 14 Qing curved clay pan-tile channels (3 courses) & 13 cover ribs!
	roof_v0: f32 = 0.00
	roof_v1: f32 = 0.56
	roof_y0: f32 = 1.355
	roof_y1: f32 = 1.035
	slope_dir := vec3_norm(P(origin, ax_u, ax_n, depth_q, 0, roof_y1, roof_v1) - P(origin, ax_u, ax_n, depth_q, 0, roof_y0, roof_v0))
	roof_nrm  := vec3_norm(vec3_cross(ax_u, slope_dir))
	if roof_nrm.y < 0 { roof_nrm = -roof_nrm }
	for ri in 0 ..< 12 {
		ru := -0.68 + 1.36 * f32(ri) / 11.0
		add_cylinder_between(m, P(origin, ax_u, ax_n, depth_q, ru, roof_y0 - 0.030, roof_v0), P(origin, ax_u, ax_n, depth_q, ru, roof_y1 - 0.030, roof_v1), 0.016, 0.015, 6, cedar_md, true)
	}
	emit_basis_box(
		m,
		P(origin, ax_u, ax_n, depth_q, 0, 0.5 * (roof_y0 + roof_y1) - 0.012, 0.5 * (roof_v0 + roof_v1)),
		ax_u, roof_nrm, slope_dir,
		1.42, 0.018, math.sqrt((roof_y0 - roof_y1) * (roof_y0 - roof_y1) + (roof_v1 - roof_v0) * (roof_v1 - roof_v0) * depth_q * depth_q),
		cedar_dk,
	)
	// 14 curved pan-tile channels (3 overlapping courses) + 13 convex barrel cover ribs
	for ti in 0 ..< 14 {
		u_c := -0.65 + 1.30 * (f32(ti) + 0.5) / 14.0
		du_t: f32 = 1.30 / 28.0
		for cs in 0 ..< 3 {
			tv0 := f32(cs) / 3.0
			tv1 := min(tv0 + 0.37, f32(1.0))
			va := roof_v0 + (roof_v1 - roof_v0) * tv0
			vb := roof_v0 + (roof_v1 - roof_v0) * tv1
			ya := roof_y0 + (roof_y1 - roof_y0) * tv0 + 0.012 * f32(cs)
			yb := roof_y0 + (roof_y1 - roof_y0) * tv1 + 0.002 + 0.012 * f32(cs)
			for sub in 0 ..< 4 {
				s0 := -1.0 + 0.5 * f32(sub)
				s1 := s0 + 0.5
				dip0 := -0.014 * (1.0 - s0 * s0)
				dip1 := -0.014 * (1.0 - s1 * s1)
				qa := P(origin, ax_u, ax_n, depth_q, u_c + du_t * s0, ya, va) + roof_nrm * (0.018 + dip0)
				qb := P(origin, ax_u, ax_n, depth_q, u_c + du_t * s1, ya, va) + roof_nrm * (0.018 + dip1)
				qc := P(origin, ax_u, ax_n, depth_q, u_c + du_t * s1, yb, vb) + roof_nrm * (0.016 + dip1)
				qd := P(origin, ax_u, ax_n, depth_q, u_c + du_t * s0, yb, vb) + roof_nrm * (0.016 + dip0)
				z2_emit_quad_flat(m, qa, qb, qc, qd, roof_nrm, tile_c)
			}
		}
		if ti < 13 {
			u_rib := -0.65 + 1.30 * f32(ti + 1) / 14.0
			ra := P(origin, ax_u, ax_n, depth_q, u_rib, roof_y0, roof_v0) + roof_nrm * 0.024
			rb := P(origin, ax_u, ax_n, depth_q, u_rib, roof_y1, roof_v1) + roof_nrm * 0.024
			add_cylinder_between(m, ra, rb, 0.019, 0.019, 8, tile_rib, true)
		}
	}

	// 3. Split cedar firewood billets with wedge cross-sections, pale heartwood & growth-ring arcs!
	k_start := add_lower_logs ? 0 : 3
	for k in k_start ..= 4 {
		n_logs := 8 - (k % 2)
		row_y := 0.10 + 0.145 * f32(k)
		for li in 0 ..< n_logs {
			u_l := -0.49 + 0.98 * (f32(li) + 0.5) / f32(n_logs)
			seed_l := f32(k * 13 + li * 7)
			roll_l := 0.42 * math.sin(seed_l * 1.7)
			r_log := 0.068 + 0.010 * math.cos(seed_l * 2.3)
			v_front := 0.415 + 0.022 * math.sin(seed_l * 1.1)
			v_back: f32 = 0.075
			// 7-point split-log cross section (flat split underside + rounded bark back)
			sec := [7][2]f32{
				{-0.88, -0.35}, {0.88, -0.35}, {0.96, 0.12}, {0.68, 0.68},
				{0.00, 0.94}, {-0.68, 0.68}, {-0.96, 0.12},
			}
			cr, sr := math.cos(roll_l), math.sin(roll_l)
			f_ring, b_ring: [7]Vec3
			for si in 0 ..< 7 {
				rx := (sec[si][0] * cr - sec[si][1] * sr) * r_log
				ry := (sec[si][0] * sr + sec[si][1] * cr) * r_log
				f_ring[si] = P(origin, ax_u, ax_n, depth_q, u_l + rx, row_y + ry, v_front)
				b_ring[si] = P(origin, ax_u, ax_n, depth_q, u_l + rx, row_y + ry, v_back)
			}
			fc := P(origin, ax_u, ax_n, depth_q, u_l, row_y, v_front)
			bc := P(origin, ax_u, ax_n, depth_q, u_l, row_y, v_back)
			for si in 0 ..< 7 {
				sn := (si + 1) % 7
				sc_col := (si == 0) ? heart_rg : bark_c
				qa, qb, qc, qd := b_ring[si], b_ring[sn], f_ring[sn], f_ring[si]
				z2_emit_quad_flat(m, qa, qb, qc, qd, vec3_norm((qa + qb + qc + qd) * 0.25 - 0.5 * (fc + bc)), sc_col)
				z2_emit_tri_flat(m, fc, f_ring[si], f_ring[sn],  ax_n, heart_c)
				z2_emit_tri_flat(m, bc, b_ring[sn], b_ring[si], -ax_n, heart_rg)
			}
			// 2 raised growth-ring arcs on front endgrain + radial split crack
			for gr in 1 ..= 2 {
				gr_r := r_log * (0.28 * f32(gr))
				g_pts: [9]Vec3
				g_rad: [9]f32
				for gi in 0 ..< 9 {
					a := -0.15 + (math.PI + 0.30) * f32(gi) / 8.0
					gx := (gr_r * math.cos(a) * cr - gr_r * math.sin(a) * sr)
					gy := (gr_r * math.cos(a) * sr + gr_r * math.sin(a) * cr)
					g_pts[gi] = P(origin, ax_u, ax_n, depth_q, u_l + gx, row_y + gy, v_front + 0.004)
					g_rad[gi] = 0.0030
				}
				add_tube_path(m, g_pts[:], g_rad[:], 4, heart_rg, false)
			}
		}
	}

	// 4. Glazed earthenware rain-catch jar + shimmering rainwater + hollow bamboo dipper!
	jar_c := P(origin, ax_u, ax_n, depth_q, -0.986, 0.0, 0.193)
	jar_prof := [13][2]f32{
		{0.155, 0.000}, {0.185, 0.045}, {0.238, 0.165}, {0.262, 0.315}, {0.246, 0.445},
		{0.205, 0.535}, {0.182, 0.578}, {0.202, 0.605}, {0.194, 0.625}, {0.174, 0.620},
		{0.168, 0.572}, {0.215, 0.465}, {0.210, 0.440},
	}
	jar_cols := [12]Vec4{jar_ter, jar_ter, jar_ter, jar_glz, jar_glz, jar_glz, jar_glz, jar_glz, jar_glz, jar_glz, jar_ter, jar_ter}
	s2_emit_lathe_banded(m, jar_c, 0.0, jar_prof[:], jar_cols[:], 36, true, false)
	// Shimmering rainwater surface disk inside the jar
	for i in 0 ..< 36 {
		a0 := math.TAU * f32(i) / 36.0
		a1 := math.TAU * f32((i + 1) % 36) / 36.0
		z2_emit_tri_flat(m, jar_c + {0, 0.485, 0}, jar_c + {0.206 * math.cos(a1), 0.485, 0.206 * math.sin(a1)}, jar_c + {0.206 * math.cos(a0), 0.485, 0.206 * math.sin(a0)}, ax_y, jar_wat)
	}
	// Hollow bamboo dipper resting across the jar rim
	dip_c := jar_c + ax_u * 0.075 + Vec3{0, 0.568, 0} + ax_n * 0.035
	dip_prof := [6][2]f32{
		{0.042, 0.000}, {0.048, 0.020}, {0.052, 0.078}, {0.046, 0.080}, {0.044, 0.022}, {0.036, 0.014},
	}
	dip_cols := [5]Vec4{bam_c, bam_c, bam_c, cedar_md, cedar_md}
	s2_emit_lathe_banded(m, dip_c, 0.0, dip_prof[:], dip_cols[:], 20, true, false)
	dh0 := dip_c + Vec3{0, 0.055, 0} - ax_u * 0.048
	dh1 := dip_c + Vec3{0, 0.088, 0} - ax_u * 0.460 - ax_n * 0.065
	add_cylinder_between(m, dh0, dh1, 0.011, 0.009, 10, bam_c, true)
	for ni in 1 ..= 3 {
		nt := f32(ni) * 0.24
		add_cylinder_between(m, lerp_vec3(dh0, dh1, nt - 0.015), lerp_vec3(dh0, dh1, nt + 0.015), 0.0135, 0.0135, 10, cedar_md, true)
	}

	// 5. Hanging Shingled Straw Rain-Cape (Suoyi) on turned wooden wall peg!
	sd := vec3_norm(suoyi_d)
	sl := vec3_norm(suoyi_l)
	// Turned mushroom peg protruding along suoyi_d + hanging loop torus
	add_cylinder_between(m, suoyi_peg - sd * 0.045, suoyi_peg + sd * 0.085, 0.016, 0.014, 12, cedar_dk, true)
	s2_emit_ellip_basis(m, suoyi_peg + sd * 0.088, {0.024, 0.024, 0.014}, sl, ax_y, sd, 14, 8, cedar_md)
	add_arch_torus(m, suoyi_peg + sd * 0.052 - Vec3{0, 0.036, 0}, sl, ax_y, 0.034, 0.007, 20, 8, coir_dk)

	// Draped straw cape under-shell (32x12 indexed smooth flared dome surface)
	SU :: 32
	SV :: 12
	s_st := SU + 1
	s_pts := make([]Vec3, (SV + 1) * s_st, context.temp_allocator)
	for iv in 0 ..= SV {
		tv := f32(iv) / f32(SV)
		w_half := 0.085 + 0.235 * math.pow(tv, 0.68)
		bulge  := 0.055 + 0.068 * math.sin(math.PI * tv * 0.85)
		yy := -0.055 - 0.860 * tv
		for iu in 0 ..= SU {
			tu := f32(iu) / f32(SU)
			su := 2.0 * tu - 1.0
			arch_d := bulge * (0.28 + 0.72 * (1.0 - su * su)) + 0.010 * math.sin(su * math.PI * 5.0) * tv
			s_pts[iv * s_st + iu] = suoyi_peg + sd * (0.042 + arch_d) + sl * (su * w_half) + Vec3{0, yy, 0}
		}
	}
	s_off := u32(len(m.verts))
	for iv in 0 ..= SV {
		v0, v1 := max(iv - 1, 0), min(iv + 1, SV)
		tv := f32(iv) / f32(SV)
		col := (iv % 2 == 0) ? straw_hi : straw_md
		for iu in 0 ..= SU {
			u0, u1 := max(iu - 1, 0), min(iu + 1, SU)
			du := s_pts[iv * s_st + u1] - s_pts[iv * s_st + u0]
			dv := s_pts[v1 * s_st + iu] - s_pts[v0 * s_st + iu]
			nr := vec3_cross(du, dv)
			if mesh_dot(nr, sd) < 0 { nr = -nr }
			n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : sd
			append(&m.verts, Vertex3D{s_pts[iv * s_st + iu], n, col, {f32(iu) / f32(SU), tv}})
		}
	}
	for iv in 0 ..< SV {
		for iu in 0 ..< SU {
			ia := s_off + u32(iv * s_st + iu)
			ib := ia + 1
			ic := ia + u32(s_st) + 1
			id := ia + u32(s_st)
			pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
			if mesh_dot(vec3_cross(pb - pa, pc - pa), sd) >= 0 {
				append(&m.indices, ia, ib, ic, ia, ic, id)
			} else {
				append(&m.indices, ia, id, ic, ia, ic, ib)
			}
		}
	}

	// 3 overlapping shingled tiers x 28 tapered straw-coir fiber strands + 7 woven horizontal weft cords!
	for tier in 0 ..< 3 {
		t0 := 0.06 + 0.28 * f32(tier)
		t1 := min(t0 + 0.36, f32(0.99))
		for fi in 0 ..< 28 {
			su := -0.96 + 1.92 * f32(fi) / 27.0
			f_pts: [5]Vec3
			f_rad: [5]f32
			for k in 0 ..< 5 {
				fk := f32(k) / 4.0
				tv := t0 + (t1 - t0) * fk
				w_half := 0.085 + 0.242 * math.pow(tv, 0.68)
				bulge  := 0.068 + 0.072 * math.sin(math.PI * tv * 0.85) + 0.014 * fk
				yy := -0.055 - 0.860 * tv
				f_pts[k] = suoyi_peg + sd * (0.046 + bulge * (0.30 + 0.70 * (1.0 - su * su))) + sl * (su * w_half) + Vec3{0, yy, 0}
				f_rad[k] = 0.0082 - 0.0048 * fk
			}
			add_tube_path(m, f_pts[:], f_rad[:], 5, ((fi + tier) % 2 == 0) ? straw_hi : straw_md, true)
		}
	}
	for wi in 0 ..< 7 {
		tv := 0.09 + 0.125 * f32(wi)
		w_half := 0.088 + 0.240 * math.pow(tv, 0.68)
		bulge  := 0.074 + 0.070 * math.sin(math.PI * tv * 0.85)
		yy := -0.055 - 0.860 * tv
		c_pts: [13]Vec3
		c_rad: [13]f32
		for k in 0 ..< 13 {
			su := -0.96 + 1.92 * f32(k) / 12.0
			c_pts[k] = suoyi_peg + sd * (0.048 + bulge * (0.30 + 0.70 * (1.0 - su * su))) + sl * (su * w_half) + Vec3{0, yy, 0}
			c_rad[k] = 0.0052
		}
		add_tube_path(m, c_pts[:], c_rad[:], 6, coir_dk, true)
	}
}

// =========================================================================
// 14. CLOUD & PINE INN HERO CRAFT (VERANDA HUABAN, SCALLOP LIPS & WAIST BELLS)
// =========================================================================
@(private="file")
s2_add_inn_hero_craft :: proc(m: ^Mesh_Data, inn_base: Vec3, inn_yaw: f32) {
	P :: proc(b: Vec3, y: f32, q: Vec3) -> Vec3 { return b + rot_y(q, y) }
	walnut := Vec4{0.245, 0.112, 0.056, MAT_WOOD}
	cinn   := Vec4{0.565, 0.135, 0.075, MAT_WOOD}
	gilt   := Vec4{0.855, 0.605, 0.215, MAT_GLAZED}
	bronze := Vec4{0.485, 0.295, 0.112, MAT_GLAZED}
	verdig := Vec4{0.145, 0.305, 0.245, MAT_GLAZED}

	// 1. 10 pierced quatrefoil veranda huaban frieze panels (x = -4.88, y = 5.710)
	add_beveled_box(m, P(inn_base, inn_yaw, {-4.88, 5.862, 0}), {0.068, 0.036, 3.52}, inn_yaw, 0.005, cinn)
	add_beveled_box(m, P(inn_base, inn_yaw, {-4.88, 5.558, 0}), {0.068, 0.036, 3.52}, inn_yaw, 0.005, cinn)
	for di in 0 ..= 10 {
		zd := -1.7325 + 0.3465 * f32(di)
		add_beveled_box(m, P(inn_base, inn_yaw, {-4.88, 5.710, zd}), {0.058, 0.312, 0.032}, inn_yaw, 0.004, walnut)
	}
	for bi in 0 ..< 10 {
		zc := -1.55925 + 0.3465 * f32(bi)
		// 48-station annular quatrefoil openwork frame
		QF_N :: 48
		qf_in, qf_ou: [QF_N]Vec3
		for k in 0 ..< QF_N {
			a := math.TAU * f32(k) / f32(QF_N)
			r_q := 0.106 + 0.024 * math.cos(4.0 * a)
			qf_in[k] = P(inn_base, inn_yaw, {-4.88, 5.710 + r_q * math.sin(a), zc + r_q * math.cos(a)})
			qf_ou[k] = P(inn_base, inn_yaw, {-4.88, 5.710 + (r_q + 0.016) * math.sin(a), zc + (r_q + 0.016) * math.cos(a)})
		}
		s2_emit_closed_tube(m, qf_in[:], 0.010, 8, walnut)
		s2_emit_closed_tube(m, qf_ou[:], 0.005, 6, gilt)
		// 4 mirrored spiral cloud curls filling each bay's spandrel corners
		for sy in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				cp: [18]Vec3
				cr: [18]f32
				for k in 0 ..< 18 {
					t := f32(k) / 17.0
					ang := 4.8 * t
					rad := 0.034 * (1.0 - 0.72 * t)
					cy := 5.710 + sy * (0.118 - 0.012 * t) + rad * math.sin(ang) * sy
					cz := zc + sz * (0.128 - 0.014 * t) + rad * math.cos(ang) * sz
					cp[k] = P(inn_base, inn_yaw, {-4.88, cy, cz})
					cr[k] = 0.0075 - 0.0032 * t
				}
				add_tube_path(m, cp[:], cr[:], 6, cinn, true)
			}
		}
	}

	// 2. Gilded 48-sample scalloped lip rings crowning the 4 main roof eave wind-bells!
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			ba := qing_roof_pt(inn_base + {0, 6.34, 0}, inn_yaw, 4.68, 3.98, 2.108, 0.34, sx, 1.0, sz) - Vec3{0, 0.143, 0}
			lip_pts: [48]Vec3
			for i in 0 ..< 48 {
				a := math.TAU * f32(i) / 48.0
				sc := abs(math.sin(4.0 * a))
				r_l := 0.092 + 0.004 * sc
				y_l := ba.y - 0.212 - 0.010 * sc
				lip_pts[i] = Vec3{ba.x, y_l, ba.z} + rot_y({r_l * math.cos(a), 0, r_l * math.sin(a)}, inn_yaw)
			}
			s2_emit_closed_tube(m, lip_pts[:], 0.0055, 8, gilt)
		}
	}

	// 3. 4 compact cast-bronze waist-eave wind-bells at P(4.36*sx, 3.58, 3.72*sz) (min local y >= 3.30)
	wb_prof := [10][2]f32{
		{0.010, 0.000}, {0.026, -0.014}, {0.044, -0.042}, {0.052, -0.088}, {0.062, -0.125},
		{0.064, -0.136}, {0.054, -0.136}, {0.044, -0.095}, {0.036, -0.048}, {0.014, -0.018},
	}
	wb_cols := [9]Vec4{gilt, bronze, verdig, bronze, gilt, gilt, bronze, verdig, bronze}
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			anc := P(inn_base, inn_yaw, {4.36 * sx, 3.58, 3.72 * sz})
			// Curved upward-hook quadratic-Bezier bracket
			hk: [9]Vec3
			hr: [9]f32
			for k in 0 ..< 9 {
				t := f32(k) / 8.0
				om := 1.0 - t
				h0 := Vec3{-0.08 * sx,  0.04, -0.08 * sz}
				h1 := Vec3{ 0.02 * sx,  0.05,  0.02 * sz}
				h2 := Vec3{ 0.00,      -0.02,  0.00}
				hk[k] = anc + rot_y(h0 * (om * om) + h1 * (2.0 * om * t) + h2 * (t * t), inn_yaw)
				hr[k] = 0.009 - 0.003 * t
			}
			add_tube_path(m, hk[:], hr[:], 8, bronze, true)
			bell_top := anc - Vec3{0, 0.022, 0}
			s2_emit_lathe_banded(m, bell_top, inn_yaw, wb_prof[:], wb_cols[:], 24, false, false)
			// Clapper & diamond gilt wind-vane (lowest point at local y = 3.315 >= 3.30)
			add_cylinder_between(m, bell_top - Vec3{0, 0.03, 0}, bell_top - Vec3{0, 0.205, 0}, 0.003, 0.003, 6, gilt, true)
			add_sphere(m, bell_top - Vec3{0, 0.145, 0}, 0.014, 8, 12, gilt)
			vc := bell_top - Vec3{0, 0.228, 0}
			vu := rot_y({math.cos(0.4 * sx * sz), 0, math.sin(0.4 * sx * sz)}, inn_yaw)
			vn := rot_y({-math.sin(0.4 * sx * sz), 0, math.cos(0.4 * sx * sz)}, inn_yaw)
			z2_emit_quad_flat(m, vc + Vec3{0, 0.032, 0}, vc + vu * 0.024, vc - Vec3{0, 0.036, 0}, vc - vu * 0.024,  vn, gilt)
			z2_emit_quad_flat(m, vc + Vec3{0, 0.032, 0}, vc - vu * 0.024, vc - Vec3{0, 0.036, 0}, vc + vu * 0.024, -vn, gilt)
		}
	}
}

// =========================================================================
// 15. HERO INN CHIWEN RIDGE DRAGON (49x16 SPINE, SCALE FILIGREE & BARBELS)
// =========================================================================
@(private="file")
s2_add_hero_inn_chiwen_body :: proc(m: ^Mesh_Data, p, dir: Vec3, tail_pts: []Vec3, tail_rads: []f32, k_fin: f32) {
	if len(tail_pts) < 7 || len(tail_rads) < 7 {
		return
	}
	celad_gl := Vec4{0.235, 0.365, 0.348, MAT_GLAZED}
	gilt_acc := Vec4{0.845, 0.595, 0.215, MAT_GLAZED}
	bronze_c := Vec4{0.515, 0.335, 0.135, MAT_GLAZED}

	// 1. 49-station smooth Catmull-Rom dragon spine (8 intervals per segment) x 16 radial sectors!
	N_ST :: 49
	Q: [N_ST]Vec3
	D: [N_ST]f32
	for j in 0 ..< N_ST {
		seg := min(j / 8, 5)
		ft := f32(j - seg * 8) / 8.0
		a := tail_pts[max(seg - 1, 0)]
		b := tail_pts[seg]
		c := tail_pts[seg + 1]
		d := tail_pts[min(seg + 2, 6)]
		Q[j] = mesh_catmull_rom(a, b, c, d, ft)
		D[j] = lerp_f32(tail_rads[seg], tail_rads[seg + 1], ft)
	}
	add_tube_path(m, Q[:], D[:], 16, celad_gl, true)

	// 2. Dorsal & flank gilt dragon scale filigree arcs (j = 5..35 step 3, both flanks!)
	Y := Vec3{0, 1, 0}
	R := vec3_norm(vec3_cross(Y, dir))
	for j := 5; j <= 35; j += 3 {
		T := vec3_norm(Q[min(j + 1, N_ST - 1)] - Q[max(j - 1, 0)])
		N := vec3_norm(vec3_cross(R, T))
		rj := D[j]
		for side in ([2]f32{-1.0, 1.0}) {
			arc_p: [12]Vec3
			arc_r: [12]f32
			for k in 0 ..< 12 {
				fk := f32(k) / 11.0
				phi := -0.45 + 1.85 * fk
				dir_s := vec3_norm(R * (side * math.cos(phi)) + N * math.sin(phi))
				arc_p[k] = Q[j] + dir_s * (rj * 1.03) - T * (0.022 * k_fin * math.sin(math.PI * fk))
				arc_r[k] = (0.0085 + 0.0045 * math.sin(math.PI * fk)) * k_fin
			}
			add_tube_path(m, arc_p[:], arc_r[:], 6, gilt_acc, true)
		}
	}

	// 3. Sweeping curled bronze-and-gilt dragon barbels (32x10 per flank)
	for side in ([2]f32{-1.0, 1.0}) {
		bp: [32]Vec3
		br: [32]f32
		for k in 0 ..< 32 {
			t := f32(k) / 31.0
			curl := 1.65 * math.TAU * t * t
			bp[k] = p +
				dir * ((-0.10 - 0.24 * t + 0.055 * t * math.cos(curl)) * k_fin) +
				R   * (side * (0.115 + 0.165 * t + 0.032 * math.sin(curl)) * k_fin) +
				Y   * ((0.065 + 0.145 * t + 0.048 * t * math.sin(curl)) * k_fin)
			br[k] = (0.0155 * (1.0 - 0.72 * t)) * k_fin
		}
		add_tube_path(m, bp[:], br[:], 10, (side > 0) ? gilt_acc : bronze_c, true)
	}
}

// =========================================================================
// 16. CLOUD & PINE INN WINDOW MULLION TRIM, GILT STUDS & CARVED STILE REEDS
// =========================================================================
@(private="file")
s2_add_inn_window_trim :: proc(m: ^Mesh_Data, center: Vec3, wyaw, win_w, win_h: f32) {
	P :: proc(c: Vec3, y: f32, q: Vec3) -> Vec3 { return c + rot_y(q, y) }
	walnut := Vec4{0.235, 0.108, 0.054, MAT_WOOD}
	cedar  := Vec4{0.425, 0.218, 0.102, MAT_WOOD}
	gilt   := Vec4{0.845, 0.595, 0.205, MAT_GLAZED}
	ax_u := rot_y({1, 0, 0}, wyaw)
	ax_v := Vec3{0, 1, 0}
	ax_n := rot_y({0, 0, 1}, wyaw)

	// Paired vertical walnut stiles & carved flute reeds
	for su in ([2]f32{-1.0, 1.0}) {
		ux := su * 0.245 * win_w
		add_beveled_box(m, P(center, wyaw, {ux, 0, 0.056}), {0.034, win_h * 0.94, 0.026}, wyaw, 0.004, walnut)
		for rd in ([2]f32{-0.009, 0.009}) {
			add_cylinder_between(m, P(center, wyaw, {ux + rd, -win_h * 0.45, 0.070}), P(center, wyaw, {ux + rd, win_h * 0.45, 0.070}), 0.0042, 0.0042, 6, cedar, true)
		}
	}
	// Twin horizontal cedar rails & 4 gilt lotus intersection studs
	for sv in ([2]f32{-1.0, 1.0}) {
		vy := sv * 0.285 * win_h
		add_beveled_box(m, P(center, wyaw, {0, vy, 0.058}), {win_w * 0.94, 0.032, 0.024}, wyaw, 0.004, cedar)
		for su in ([2]f32{-1.0, 1.0}) {
			s2_emit_ellip_basis(m, P(center, wyaw, {su * 0.245 * win_w, vy, 0.073}), {0.016, 0.016, 0.009}, ax_u, ax_v, ax_n, 12, 8, gilt)
		}
	}
}

// =========================================================================
// 17. PAIFANG IMPERIAL CARVING (PHOENIX RELIEFS, TIE-RODS & SCALLOPED DRUMS)
// =========================================================================
@(private="file")
s2_add_paifang_imperial_carving :: proc(
	m: ^Mesh_Data,
	O_pf: Vec3,
	px, py_l, py_r: f32,
	cinn_lacq, brass_col, iron_col, stone_hi, stone_trim, stone_dark, mineral_acc: Vec4,
) {
	gilt_c := Vec4{0.885, 0.635, 0.195, MAT_GLAZED}
	cinn_d := Vec4{cinn_lacq.x * 0.72, cinn_lacq.y * 0.72, cinn_lacq.z * 0.72, cinn_lacq.w}

	// 1. 4 mirrored upper lintel phoenix-and-cloud relief panels (both faces x left/right bays)
	{
		NU :: 128
		NV :: 32
		st := NU + 1
		pts := make([]Vec3, (NV + 1) * st, context.temp_allocator)
		cls := make([]Vec4, (NV + 1) * st, context.temp_allocator)
		for fz in ([2]f32{-1.0, 1.0}) {
			n_exp := Vec3{0, 0, fz}
			for sx in ([2]f32{-1.0, 1.0}) {
				pan_c := O_pf + Vec3{sx * 0.975, 5.76, fz * 0.456}
				// Beveled crimson relief backing board
				add_beveled_box(m, pan_c - Vec3{0, 0, fz * 0.012}, {1.62, 0.42, 0.028}, 0, 0.006, cinn_d)
				// 128x32 sculpted phoenix-and-cloud relief heightfield!
				for iv in 0 ..= NV {
					v := f32(iv) / f32(NV)
					ly := (v - 0.5) * 0.36
					for iu in 0 ..= NU {
						u := f32(iu) / f32(NU)
						lx := (u - 0.5) * 1.54
						// Mirror horizontal coordinate so both phoenixes face inward toward center plaque!
						mx := -sx * lx
						// Phoenix body oval centered at (-0.18, -0.02)
						db := ((mx + 0.18) / 0.24) * ((mx + 0.18) / 0.24) + ((ly + 0.02) / 0.075) * ((ly + 0.02) / 0.075)
						body := max(f32(0.0), 1.0 - db)
						// Arched neck & head facing center (+mx)
						dn := ((mx - 0.09) / 0.08) * ((mx - 0.09) / 0.08) + ((ly - 0.065) / 0.055) * ((ly - 0.065) / 0.055)
						neck := max(f32(0.0), 1.0 - dn)
						// Swept uplifted wing feathers
						dw := ((mx + 0.04) / 0.28) * ((mx + 0.04) / 0.28) + ((ly - 0.075) / 0.088) * ((ly - 0.075) / 0.088)
						wing := max(f32(0.0), 1.0 - dw) * (0.72 + 0.28 * math.sin(mx * 34.0 + ly * 18.0))
						// Cloud border scrolls
						cw := max(f32(0.0), math.sin(mx * 10.5) * math.cos(ly * 14.0) - 0.35) * 0.55
						h_rel := max(max(body, neck * 0.95), max(wing * 0.92, cw))
						depth := 0.002 + 0.024 * math.pow(clamp(h_rel, f32(0.0), f32(1.0)), 0.72)
						pts[iv * st + iu] = pan_c + Vec3{lx, ly, fz * depth}
						cls[iv * st + iu] = (h_rel > 0.20) ? gilt_c : cinn_lacq
					}
				}
				v_off := u32(len(m.verts))
				for iv in 0 ..= NV {
					v0, v1 := max(iv - 1, 0), min(iv + 1, NV)
					for iu in 0 ..= NU {
						u0, u1 := max(iu - 1, 0), min(iu + 1, NU)
						du := pts[iv * st + u1] - pts[iv * st + u0]
						dv := pts[v1 * st + iu] - pts[v0 * st + iu]
						nr := vec3_cross(du, dv)
						if mesh_dot(nr, n_exp) < 0 { nr = -nr }
						n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : n_exp
						append(&m.verts, Vertex3D{pts[iv * st + iu], n, cls[iv * st + iu], {f32(iu) / f32(NU), f32(iv) / f32(NV)}})
					}
				}
				for iv in 0 ..< NV {
					for iu in 0 ..< NU {
						ia := v_off + u32(iv * st + iu)
						ib := ia + 1
						ic := ia + u32(st) + 1
						id := ia + u32(st)
						pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
						if mesh_dot(vec3_cross(pb - pa, pc - pa), n_exp) >= 0 {
							append(&m.indices, ia, ib, ic, ia, ic, id)
						} else {
							append(&m.indices, ia, id, ic, ia, ic, ib)
						}
					}
				}
				// 5 sculpted flowing phoenix tail plumes (48x8 alternating gilt & mineral jade!)
				for pi in 0 ..< 5 {
					fp := f32(pi) - 2.0
					tp: [48]Vec3
					tr: [48]f32
					for k in 0 ..< 48 {
						t := f32(k) / 47.0
						tx := sx * (0.20 + 0.54 * t)
						ty := -0.02 + fp * 0.044 * t + 0.036 * math.sin(t * math.TAU * 1.15 + fp * 0.65)
						tp[k] = pan_c + Vec3{tx, ty, fz * (0.018 + 0.010 * math.sin(math.PI * t))}
						tr[k] = 0.0115 * (1.0 - 0.55 * t) + 0.004 * math.sin(math.PI * t)
					}
					add_tube_path(m, tp[:], tr[:], 8, (pi % 2 == 0) ? gilt_c : mineral_acc, true)
				}
				// 3 gilt cloud curls + eye & beak relief
				for ci in 0 ..< 3 {
					cx := sx * (-0.52 + 0.46 * f32(ci))
					cy := (ci == 1) ? f32(-0.115) : f32(0.115)
					cp: [32]Vec3
					cr: [32]f32
					for k in 0 ..< 32 {
						t := f32(k) / 31.0
						ang := 7.2 * t
						rad := 0.056 * (1.0 - 0.72 * t)
						cp[k] = pan_c + Vec3{cx + rad * math.cos(ang), cy + rad * math.sin(ang) * 0.78, fz * 0.024}
						cr[k] = 0.0085 * (1.0 - 0.45 * t)
					}
					add_tube_path(m, cp[:], cr[:], 7, gilt_c, true)
				}
				// Phoenix eye & gilt beak
				s2_emit_ellip_basis(m, pan_c + Vec3{-sx * 0.135, 0.095, fz * 0.030}, {0.014, 0.014, 0.010}, {1, 0, 0}, {0, 1, 0}, n_exp, 10, 6, mineral_acc)
				add_cylinder_between(m, pan_c + Vec3{-sx * 0.165, 0.088, fz * 0.028}, pan_c + Vec3{-sx * 0.235, 0.072, fz * 0.026}, 0.012, 0.002, 8, gilt_c, true)
			}
		}
	}

	// 2. Twin wrought-iron cross-beam tie-rods with 8-petal blossom washers, gilt torus & hex nuts!
	for sx in ([2]f32{-1.0, 1.0}) {
		tx := px + sx * 3.20
		ty := O_pf.y + 3.951
		add_cylinder_between(m, {tx, ty, 21.5 - 0.455}, {tx, ty, 21.5 + 0.455}, 0.022, 0.022, 12, iron_col, true)
		for fz in ([2]f32{-1.0, 1.0}) {
			wc := Vec3{tx, ty, 21.5 + fz * 0.424}
			n_f := Vec3{0, 0, fz}
			// 64-sector 8-petal blossom washer plate
			WN :: 64
			ring_f, ring_b: [WN]Vec3
			for i in 0 ..< WN {
				a := math.TAU * f32(i) / f32(WN)
				rr := 0.092 + 0.022 * math.cos(8.0 * a)
				ring_f[i] = wc + Vec3{rr * math.cos(a), rr * math.sin(a), fz * 0.018}
				ring_b[i] = wc + Vec3{rr * math.cos(a), rr * math.sin(a), 0}
			}
			for i in 0 ..< WN {
				in_i := (i + 1) % WN
				z2_emit_tri_flat(m, wc + Vec3{0, 0, fz * 0.018}, ring_f[i], ring_f[in_i], n_f, iron_col)
				am := math.TAU * (f32(i) + 0.5) / f32(WN)
				z2_emit_quad_flat(m, ring_b[i], ring_b[in_i], ring_f[in_i], ring_f[i], {math.cos(am), math.sin(am), 0}, iron_col)
			}
			add_arch_torus(m, wc + Vec3{0, 0, fz * 0.022}, {1, 0, 0}, {0, 1, 0}, 0.058, 0.008, 32, 8, brass_col)
			// Hex nut & tapered iron end cap
			add_cylinder_between(m, wc + Vec3{0, 0, fz * 0.018}, wc + Vec3{0, 0, fz * 0.056}, 0.044, 0.042, 6, iron_col, true)
			add_cylinder_between(m, wc + Vec3{0, 0, fz * 0.056}, wc + Vec3{0, 0, fz * 0.088}, 0.024, 0.008, 10, brass_col, true)
		}
	}

	// 3. 24-scallop weathered granite outer drum annuli (192x8) + spiral mane curls on Paifang drum piers!
	for side_i in 0 ..< 2 {
		sx: f32 = (side_i == 0) ? -1.0 : 1.0
		py_side := (side_i == 0) ? py_l : py_r
		drum_cx := px + sx * 3.20
		drum_cy := py_side + 0.92
		for fz in ([2]f32{-1.0, 1.0}) {
			// 24-scallop stone outer ring around drum cheek
			SN_D :: 192
			dc_p := Vec3{drum_cx, drum_cy, 21.5 + fz * 0.56}
			ann_pts := make([]Vec3, SN_D, context.temp_allocator)
			for i in 0 ..< SN_D {
				a := math.TAU * f32(i) / f32(SN_D)
				rr := 0.442 + 0.026 * abs(math.sin(12.0 * a))
				ann_pts[i] = dc_p + Vec3{rr * math.cos(a), rr * math.sin(a), fz * (0.012 + 0.008 * abs(math.sin(12.0 * a)))}
			}
			s2_emit_closed_tube(m, ann_pts[:], 0.018, 8, (fz > 0) ? stone_hi : stone_trim)
			// 9 carved spiral mane bosses orbiting drum center face
			for mi in 0 ..< 9 {
				ma := math.TAU * f32(mi) / 9.0 + 0.25
				mc := dc_p + Vec3{0.255 * math.cos(ma), 0.255 * math.sin(ma), fz * 0.024}
				sp: [16]Vec3
				sr: [16]f32
				for k in 0 ..< 16 {
					t := f32(k) / 15.0
					ang := 7.5 * t + ma
					rad := 0.052 * (1.0 - 0.78 * t)
					sp[k] = mc + Vec3{rad * math.cos(ang), rad * math.sin(ang), fz * (0.016 * t)}
					sr[k] = 0.012 - 0.005 * t
				}
				add_tube_path(m, sp[:], sr[:], 6, (mi % 2 == 0) ? stone_hi : stone_dark, true)
			}
		}
	}
}

// =========================================================================
// 18. VILLAGE WELL GUTTER MOSS CUSHIONS & WET RUNOFF RIVULETS
// =========================================================================
@(private="file")
s2_add_well_gutter_weathering :: proc(m: ^Mesh_Data, sl_p: [13][11]Vec3) {
	moss_hi := Vec4{0.268, 0.345, 0.205, MAT_MATTE}
	moss_dk := Vec4{0.195, 0.265, 0.155, MAT_MATTE}
	wet_c   := Vec4{0.155, 0.205, 0.208, MAT_GLAZED}
	bead_c  := Vec4{0.245, 0.315, 0.325, MAT_GLAZED}

	// 1. 40 sculpted moss cushions (16x8 domes) tucked along both gutter banks (j in {3,8}, k in 3..=7, q in 0..<4)
	for j in ([2]int{3, 8}) {
		for k in 3 ..= 7 {
			p00 := sl_p[j][k]
			p10 := sl_p[j + 1][k]
			p01 := sl_p[j][k + 1]
			p11 := sl_p[j + 1][k + 1]
			for q in 0 ..< 4 {
				fq := (f32(q) + 0.5) / 4.0
				fu := (j == 3) ? (0.32 + 0.36 * f32(q % 2)) : (0.68 - 0.36 * f32(q % 2))
				c := lerp_vec3(lerp_vec3(p00, p10, fu), lerp_vec3(p01, p11, fu), fq)
				ax_u := vec3_norm(p10 - p00)
				ax_v := vec3_norm(p01 - p00)
				rx := 0.015 + 0.005 * f32(q % 2)
				rz := 0.013 + 0.004 * f32((q + k) % 2)
				s2_emit_ellip_basis(m, c + Vec3{0, 0.002, 0}, {rx, 0.0075, rz}, ax_u, {0, 1, 0}, ax_v, 16, 8, ((q + k) % 2 == 0) ? moss_hi : moss_dk)
			}
		}
	}

	// 2. 10 glossy wet runoff rivulet grids (16x4) + 10 water beads (12x6) inside gutter channels (j in {4,7}, k in 3..=7)
	for j in ([2]int{4, 7}) {
		for k in 3 ..= 7 {
			p00 := sl_p[j][k]
			p10 := sl_p[j + 1][k]
			p01 := sl_p[j][k + 1]
			p11 := sl_p[j + 1][k + 1]
			NU :: 16
			NV :: 4
			st := NU + 1
			v_off := u32(len(m.verts))
			for iv in 0 ..= NV {
				tv := f32(iv) / f32(NV)
				for iu in 0 ..= NU {
					tu := f32(iu) / f32(NU)
					meander := 0.14 * math.sin(tu * math.TAU + f32(k) * 1.1)
					uu := clamp(0.25 + 0.50 * tv + meander, f32(0.06), f32(0.94))
					gp := lerp_vec3(lerp_vec3(p00, p10, uu), lerp_vec3(p01, p11, uu), tu)
					arch := 0.0022 * math.sin(math.PI * tv)
					append(&m.verts, Vertex3D{gp + Vec3{0, 0.0012 + arch, 0}, {0, 1, 0}, wet_c, {tu, tv}})
				}
			}
			for iv in 0 ..< NV {
				for iu in 0 ..< NU {
					ia := v_off + u32(iv * st + iu)
					ib := ia + 1
					ic := ia + u32(st) + 1
					id := ia + u32(st)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), {0, 1, 0}) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			// Glistening water bead along runoff edge
			bc := lerp_vec3(lerp_vec3(p00, p10, 0.52), lerp_vec3(p01, p11, 0.52), 0.62)
			z2_emit_ellipsoid(m, bc + Vec3{0, 0.0032, 0}, {0.009, 0.0042, 0.008}, 0, 6, 12, bead_c)
		}
	}
}

// =========================================================================
// 19. VILLAGE WELL MICRO-CRAFT (DRAGON BATOU, 480-SPAN ROPE & GABLE LANTERNS)
// =========================================================================
@(private="file")
s2_add_well_micro_craft :: proc(m: ^Mesh_Data, wl_b: Vec3, wl_yaw: f32, slab11_p: [13][11]Vec3) {
	P :: proc(b: Vec3, y: f32, q: Vec3) -> Vec3 { return b + rot_y(q, y) }
	wood_hi := Vec4{0.445, 0.245, 0.115, MAT_WOOD}
	wood_dk := Vec4{0.275, 0.145, 0.068, MAT_WOOD}
	amber_e := Vec4{0.965, 0.675, 0.245, MAT_EMISSIVE}
	eye_dk  := Vec4{0.055, 0.052, 0.048, MAT_GLAZED}
	brass_c := Vec4{0.715, 0.495, 0.175, MAT_GLAZED}
	hemp_hi := Vec4{0.645, 0.542, 0.355, MAT_MATTE}
	hemp_dk := Vec4{0.485, 0.398, 0.252, MAT_MATTE}

	ax_x := rot_y({1, 0, 0}, wl_yaw)
	ax_y := Vec3{0, 1, 0}
	ax_z := rot_y({0, 0, 1}, wl_yaw)

	// 1. Twin outward-facing sculpted wooden dragon tie-beam ends (batou) at x = s*(1.275+...), y = 2.415
	for s in ([2]f32{-1.0, 1.0}) {
		fx := ax_x * s
		fz := ax_z * s
		hc := P(wl_b, wl_yaw, {s * 1.325, 2.415, 0})
		// 48x32 sculpted dragon cranium & snout
		s2_emit_ellip_basis(m, hc, {0.115, 0.078, 0.072}, fx, ax_y, fz, 48, 32, wood_hi)
		// 24x16 lower open jaw
		s2_emit_ellip_basis(m, hc + fx * 0.052 - ax_y * 0.048, {0.088, 0.036, 0.054}, fx, ax_y, fz, 24, 16, wood_dk)
		// Paired glazed amber eyes with dark pupils + twin swept cubic-Bezier horns (24x12)!
		for es in ([2]f32{-1.0, 1.0}) {
			ep := hc + fx * 0.042 + ax_y * 0.026 + fz * (es * 0.058)
			s2_emit_ellip_basis(m, ep, {0.017, 0.017, 0.014}, fx, ax_y, fz, 12, 8, amber_e)
			s2_emit_ellip_basis(m, ep + fz * (es * 0.008) + fx * 0.006, {0.009, 0.009, 0.008}, fx, ax_y, fz, 8, 6, eye_dk)
			hp: [24]Vec3
			hr: [24]f32
			h0 := Vec3{-0.015, 0.058, es * 0.036}
			h1 := Vec3{-0.085, 0.118, es * 0.078}
			h2 := Vec3{-0.155, 0.145, es * 0.095}
			h3 := Vec3{-0.195, 0.195, es * 0.088}
			for k in 0 ..< 24 {
				t := f32(k) / 23.0
				om := 1.0 - t
				lp := h0 * (om * om * om) + h1 * (3.0 * om * om * t) + h2 * (3.0 * om * t * t) + h3 * (t * t * t)
				hp[k] = hc + fx * lp.x + ax_y * lp.y + fz * lp.z
				hr[k] = 0.017 * (1.0 - 0.72 * t)
			}
			add_tube_path(m, hp[:], hr[:], 12, wood_dk, true)
		}
	}

	// 2. 480-span x 24-sector fluted 3-strand spare coiled hemp rope resting cleanly on apron slab 11!
	{
		// Compute center & exact surface height from slab11_p[6][5]
		sc_p := (slab11_p[5][4] + slab11_p[7][4] + slab11_p[5][6] + slab11_p[7][6]) * 0.25
		rope_y := sc_p.y + 0.0108
		RN :: 480
		RS :: 24
		c_pts := make([]Vec3, RN + 1, context.temp_allocator)
		for j in 0 ..= RN {
			t := f32(j) / f32(RN)
			turns: f32 = 4.5
			th := turns * math.TAU * t
			rr := 0.058 + 0.068 * t
			layer_y := 0.0125 * clamp((t - 0.58) / 0.42, f32(0.0), f32(1.0)) * math.sin(math.PI * clamp((t - 0.58) / 0.42, f32(0.0), f32(1.0)))
			c_pts[j] = {sc_p.x + rr * math.cos(th), rope_y + layer_y, sc_p.z + rr * math.sin(th)}
		}
		v_off := u32(len(m.verts))
		for j in 0 ..= RN {
			T := vec3_norm(c_pts[min(j + 1, RN)] - c_pts[max(j - 1, 0)])
			U := vec3_norm(vec3_cross(T, ax_y))
			V := vec3_cross(U, T)
			twist := f32(j) * 0.34
			for k in 0 ..< RS {
				phi := math.TAU * f32(k) / f32(RS)
				flute := 1.0 + 0.14 * math.cos(3.0 * phi + twist)
				rr := 0.0102 * flute
				cp, sp := math.cos(phi), math.sin(phi)
				vp := c_pts[j] + (U * cp + V * sp) * rr
				vn := vec3_norm(U * cp + V * sp)
				rc := (math.cos(3.0 * phi + twist) > 0) ? hemp_hi : hemp_dk
				append(&m.verts, Vertex3D{vp, vn, rc, {f32(j) / f32(RN), f32(k) / f32(RS)}})
			}
		}
		for j in 0 ..< RN {
			r0 := v_off + u32(j * RS)
			r1 := v_off + u32((j + 1) * RS)
			for k in 0 ..< RS {
				kn := (k + 1) % RS
				ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}

	// 3. Twin hanging brass-and-amber gable lanterns at P({s*1.270, 2.355, 0})
	crown_p := [5][2]f32{
		{0.016, 0.000}, {0.044, -0.008}, {0.064, -0.022}, {0.056, -0.028}, {0.048, -0.028},
	}
	crown_c := [4]Vec4{brass_c, brass_c, brass_c, brass_c}
	for s in ([2]f32{-1.0, 1.0}) {
		top_a := P(wl_b, wl_yaw, {s * 1.270, 2.355, 0})
		// 7-link alternating brass chain descending 0.18m
		for li in 0 ..< 7 {
			yc := top_a.y - 0.016 - 0.024 * f32(li)
			lpts: [12]Vec3
			for k in 0 ..< 12 {
				a := math.TAU * f32(k) / 12.0
				ca, sa := math.cos(a), math.sin(a)
				if li % 2 == 0 {
					lpts[k] = Vec3{top_a.x, yc + 0.015 * sa, top_a.z} + ax_x * (0.009 * ca)
				} else {
					lpts[k] = Vec3{top_a.x, yc + 0.015 * sa, top_a.z} + ax_z * (0.009 * ca)
				}
			}
			s2_emit_closed_tube(m, lpts[:], 0.0032, 6, brass_c)
		}
		lan_c := Vec3{top_a.x, top_a.y - 0.275, top_a.z}
		// 24x40 glowing amber oiled-silk lantern shell
		s2_emit_ellip_basis(m, lan_c, {0.088, 0.105, 0.088}, ax_x, ax_y, ax_z, 40, 24, amber_e)
		// Top & bottom mirrored 40-sector brass crowns
		s2_emit_lathe_banded(m, lan_c + Vec3{0, 0.118, 0}, wl_yaw, crown_p[:], crown_c[:], 40, true, false)
		bot_p := [5][2]f32{
			{0.048, 0.028}, {0.056, 0.028}, {0.064, 0.022}, {0.044, 0.008}, {0.016, 0.000},
		}
		s2_emit_lathe_banded(m, lan_c - Vec3{0, 0.118, 0}, wl_yaw, bot_p[:], crown_c[:], 40, false, true)
		// 8 meridian cast-brass ribs hugging the lantern globe
		for ri in 0 ..< 8 {
			ra := math.TAU * f32(ri) / 8.0
			dir_r := ax_x * math.cos(ra) + ax_z * math.sin(ra)
			rp: [13]Vec3
			rr: [13]f32
			for k in 0 ..< 13 {
				phi := -0.42 * math.PI + 0.84 * math.PI * f32(k) / 12.0
				rp[k] = lan_c + dir_r * (0.092 * math.cos(phi)) + ax_y * (0.108 * math.sin(phi))
				rr[k] = 0.0042
			}
			add_tube_path(m, rp[:], rr[:], 6, brass_c, true)
		}
	}
}

// =========================================================================
// 20. OVERLOOK BALUSTRADE UPPER RAIL CARVED CLOUD-SCROLL RELIEF (256x10)
// =========================================================================
@(private="file")
s2_add_overlook_rail_carving :: proc(m: ^Mesh_Data, bm, D, N: Vec3, bay_l, yaw: f32, s_dark, s_trim: Vec4) {
	_ = yaw
	if bay_l < 0.05 {
		return
	}
	rc := bm + Vec3{0, 0.68, 0}
	hw: f32 = 0.100
	hh: f32 = 0.0275
	hl := bay_l * 0.5
	U_ax := Vec3{0, 1, 0}

	// Top, bottom & end cap faces of the upper stone rail
	p_tl0 := rc - D * hl - N * hw + U_ax * hh
	p_tl1 := rc + D * hl - N * hw + U_ax * hh
	p_tr1 := rc + D * hl + N * hw + U_ax * hh
	p_tr0 := rc - D * hl + N * hw + U_ax * hh
	p_bl0 := rc - D * hl - N * hw - U_ax * hh
	p_bl1 := rc + D * hl - N * hw - U_ax * hh
	p_br1 := rc + D * hl + N * hw - U_ax * hh
	p_br0 := rc - D * hl + N * hw - U_ax * hh
	z2_emit_quad_flat(m, p_tl0, p_tl1, p_tr1, p_tr0,  U_ax, s_trim)
	z2_emit_quad_flat(m, p_bl0, p_br0, p_br1, p_bl1, -U_ax, s_dark)
	z2_emit_quad_flat(m, p_bl0, p_tl0, p_tr0, p_br0, -D,    s_dark)
	z2_emit_quad_flat(m, p_bl1, p_br1, p_tr1, p_tl1,  D,    s_dark)

	// Both longitudinal faces replaced by 256x10 indexed carved cloud-scroll stone reliefs!
	NU :: 256
	NV :: 10
	st := NU + 1
	pts := make([]Vec3, (NV + 1) * st, context.temp_allocator)
	cls := make([]Vec4, (NV + 1) * st, context.temp_allocator)
	for side in ([2]f32{-1.0, 1.0}) {
		n_exp := N * side
		for iv in 0 ..= NV {
			tv := f32(iv) / f32(NV)
			sv := 2.0 * tv - 1.0
			edge_v := clamp(1.0 - abs(sv), f32(0.0), f32(1.0))
			for iu in 0 ..= NU {
				tu := f32(iu) / f32(NU)
				su := 2.0 * tu - 1.0
				edge_u := clamp((1.0 - abs(su)) * 12.0, f32(0.0), f32(1.0))
				// Sunken channel border + rolling Song cloud-scroll sinusoidal wave
				in_band := clamp(edge_v * 3.8, f32(0.0), f32(1.0)) * edge_u
				groove  := -0.0062 * in_band
				w_phase := tu * math.TAU * 6.0
				ribbon  := math.exp(-((sv - 0.52 * math.sin(w_phase)) * (sv - 0.52 * math.sin(w_phase))) * 8.5)
				curl    := 0.5 + 0.5 * math.cos(w_phase * 2.0 - sv * 3.4)
				rel     := groove + in_band * (0.0056 * ribbon + 0.0024 * curl)
				pts[iv * st + iu] = rc + D * (su * hl) + U_ax * (sv * hh) + n_exp * (hw + rel)
				t_col := clamp((rel + 0.0062) / 0.0085, f32(0.0), f32(1.0))
				cls[iv * st + iu] = {
					lerp_f32(s_dark.x, s_trim.x, t_col),
					lerp_f32(s_dark.y, s_trim.y, t_col),
					lerp_f32(s_dark.z, s_trim.z, t_col),
					MAT_COBBLE,
				}
			}
		}
		v_off := u32(len(m.verts))
		for iv in 0 ..= NV {
			v0, v1 := max(iv - 1, 0), min(iv + 1, NV)
			for iu in 0 ..= NU {
				u0, u1 := max(iu - 1, 0), min(iu + 1, NU)
				du := pts[iv * st + u1] - pts[iv * st + u0]
				dv := pts[v1 * st + iu] - pts[v0 * st + iu]
				nr := vec3_cross(du, dv)
				if mesh_dot(nr, n_exp) < 0 { nr = -nr }
				n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : n_exp
				append(&m.verts, Vertex3D{pts[iv * st + iu], n, cls[iv * st + iu], {f32(iu) / f32(NU), f32(iv) / f32(NV)}})
			}
		}
		for iv in 0 ..< NV {
			for iu in 0 ..< NU {
				ia := v_off + u32(iv * st + iu)
				ib := ia + 1
				ic := ia + u32(st) + 1
				id := ia + u32(st)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), n_exp) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}
}

// =========================================================================
// 21. OVERLOOK POST FINIAL BLOOMING RADIAL STONE LOTUS PETALS (12 PETALS)
// =========================================================================
@(private="file")
s2_add_overlook_finial_lotus :: proc(m: ^Mesh_Data, C: Vec3, yaw: f32, s_trim, s_hi: Vec4) {
	NU :: 6
	NV :: 10
	st := NU + 1
	p_top: [NV + 1][NU + 1]Vec3
	p_bot: [NV + 1][NU + 1]Vec3
	for pi in 0 ..< 12 {
		ang := yaw + f32(pi) * math.TAU / 12.0
		R_dir := Vec3{math.cos(ang), 0, math.sin(ang)}
		T_dir := Vec3{-math.sin(ang), 0, math.cos(ang)}
		col_p := (pi % 2 == 0) ? s_hi : s_trim
		for iv in 0 ..= NV {
			tv := f32(iv) / f32(NV)
			// Petal radial profile curling gently upward then tipping outward
			rad := 0.056 + 0.098 * tv - 0.014 * tv * tv
			yy  := 0.010 + 0.088 * math.sin(tv * math.PI * 0.68) - 0.012 * tv * tv
			half_w := 0.036 * math.sin(math.PI * math.pow(tv, 0.72))
			thick  := 0.011 * (1.0 - 0.58 * tv)
			for iu in 0 ..= NU {
				tu := f32(iu) / f32(NU)
				su := 2.0 * tu - 1.0
				cup := 0.010 * (1.0 - su * su) * math.sin(math.PI * tv)
				base_pt := C + R_dir * (rad + cup) + T_dir * (su * half_w) + Vec3{0, yy, 0}
				out_n   := vec3_norm(R_dir * 0.82 + Vec3{0, 0.57, 0})
				p_top[iv][iu] = base_pt + out_n * (thick * 0.5)
				p_bot[iv][iu] = base_pt - out_n * (thick * 0.5)
			}
		}
		n_out := vec3_norm(R_dir * 0.78 + Vec3{0, 0.62, 0})
		for iv in 0 ..< NV {
			for iu in 0 ..< NU {
				z2_emit_quad_flat(m, p_top[iv][iu], p_top[iv][iu + 1], p_top[iv + 1][iu + 1], p_top[iv + 1][iu],  n_out, col_p)
				z2_emit_quad_flat(m, p_bot[iv][iu], p_bot[iv + 1][iu], p_bot[iv + 1][iu + 1], p_bot[iv][iu + 1], -n_out, s_trim)
			}
			// Left & right thickness edge skirts
			z2_emit_quad_flat(m, p_bot[iv][0], p_top[iv][0], p_top[iv + 1][0], p_bot[iv + 1][0], -T_dir, s_trim)
			z2_emit_quad_flat(m, p_top[iv][NU], p_bot[iv][NU], p_bot[iv + 1][NU], p_top[iv + 1][NU], T_dir, s_trim)
		}
	}
	_ = st
}

// =========================================================================
// 22. OVERLOOK WEIQI BOARD 36 HIGH-RES BICONVEX LENTICULAR GO STONES
// =========================================================================
@(private="file")
s2_add_overlook_weiqi_stones :: proc(
	m: ^Mesh_Data,
	wt_c: Vec3,
	wt_yaw, pitch_go: f32,
	go_moves: [][2]int,
	go_ink, porcelain: Vec4,
) {
	SEGS  :: 24
	RINGS :: 11
	rad_x: f32 = 0.01025
	rad_y: f32 = 0.00345

	for mv, mi in go_moves {
		gx, gz := mv[0], mv[1]
		on_hoshi := (gx == -6 || gx == 0 || gx == 6) && (gz == -6 || gz == 0 || gz == 6)
		base_y: f32 = on_hoshi ? 0.8042 : 0.8031
		sc := wt_c + rot_y({f32(gx) * pitch_go, base_y + rad_y, f32(gz) * pitch_go}, wt_yaw)
		col := (mi % 2 == 0) ? go_ink : porcelain

		sp_pos := sc - Vec3{0, rad_y, 0}
		np_pos := sc + Vec3{0, rad_y, 0}
		sp_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{sp_pos, {0, -1, 0}, col, {0.5, 0.0}})
		np_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{np_pos, {0,  1, 0}, col, {0.5, 1.0}})

		rb := u32(len(m.verts))
		for ri in 0 ..< RINGS {
			// Double-convex lenticular lens latitude profile
			phi := -math.PI * 0.46 + math.PI * 0.92 * f32(ri) / f32(RINGS - 1)
			sy := math.sin(phi)
			cy := math.cos(phi)
			// Slightly sharpened lenticular rim profile at equator
			rr := rad_x * math.pow(max(cy, f32(1e-4)), f32(0.86))
			yy := rad_y * sy
			for s in 0 ..< SEGS {
				a := math.TAU * f32(s) / f32(SEGS)
				ca, sa := math.cos(a), math.sin(a)
				vp := sc + Vec3{rr * ca, yy, rr * sa}
				vn := vec3_norm({ca * cy / rad_x, sy / rad_y, sa * cy / rad_x})
				append(&m.verts, Vertex3D{vp, vn, col, {f32(s) / f32(SEGS), f32(ri + 1) / f32(RINGS + 1)}})
			}
		}
		st := u32(SEGS)
		for s in 0 ..< SEGS {
			sn := (s + 1) % SEGS
			a0, a1 := rb + u32(s), rb + u32(sn)
			if mesh_dot(vec3_cross(m.verts[a0].pos - sp_pos, m.verts[a1].pos - sp_pos), {0, -1, 0}) >= 0 {
				append(&m.indices, sp_idx, a0, a1)
			} else {
				append(&m.indices, sp_idx, a1, a0)
			}
		}
		for ri in 0 ..< RINGS - 1 {
			r0 := rb + u32(ri) * st
			r1 := rb + u32(ri + 1) * st
			for s in 0 ..< SEGS {
				sn := (s + 1) % SEGS
				ia, ib, ic, id := r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r1 + u32(s)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		top_r := rb + u32(RINGS - 1) * st
		for s in 0 ..< SEGS {
			sn := (s + 1) % SEGS
			b0, b1 := top_r + u32(s), top_r + u32(sn)
			if mesh_dot(vec3_cross(m.verts[b1].pos - np_pos, m.verts[b0].pos - np_pos), {0, 1, 0}) >= 0 {
				append(&m.indices, np_idx, b1, b0)
			} else {
				append(&m.indices, np_idx, b0, b1)
			}
		}
	}
}

// =========================================================================
// 23. OVERLOOK EAST BALUSTRADE TWIN BRONZE & AMBER COPING LANTERNS
// =========================================================================
@(private="file")
s2_add_overlook_coping_lanterns :: proc(m: ^Mesh_Data, ov_y: f32) {
	bronze_d := Vec4{0.315, 0.215, 0.112, MAT_GLAZED}
	bronze_b := Vec4{0.525, 0.355, 0.165, MAT_GLAZED}
	gilt_c   := Vec4{0.815, 0.585, 0.215, MAT_GLAZED}
	amber_e  := Vec4{0.975, 0.695, 0.255, MAT_EMISSIVE}

	base_prof := [9][2]f32{
		{0.128, 0.000}, {0.132, 0.018}, {0.105, 0.042}, {0.078, 0.064},
		{0.088, 0.082}, {0.118, 0.104}, {0.124, 0.118}, {0.106, 0.126}, {0.094, 0.130},
	}
	base_cols := [8]Vec4{bronze_d, bronze_b, bronze_d, gilt_c, bronze_b, bronze_d, gilt_c, bronze_b}
	cap_prof := [10][2]f32{
		{0.110, 0.315}, {0.168, 0.322}, {0.174, 0.336}, {0.138, 0.365}, {0.086, 0.405},
		{0.046, 0.445}, {0.028, 0.468}, {0.036, 0.486}, {0.022, 0.506}, {0.005, 0.532},
	}
	cap_cols := [9]Vec4{bronze_d, gilt_c, bronze_b, bronze_d, bronze_b, gilt_c, bronze_b, gilt_c, gilt_c}
	core_prof := [5][2]f32{
		{0.084, 0.128}, {0.094, 0.175}, {0.096, 0.222}, {0.094, 0.270}, {0.084, 0.318},
	}
	core_cols := [4]Vec4{amber_e, amber_e, amber_e, amber_e}

	for sz in ([2]f32{-1.55, 1.55}) {
		lc := Vec3{OVERLOOK_POS.x + 3.4, ov_y + 0.8275, OVERLOOK_POS.z + sz}
		s2_emit_lathe_banded(m, lc, 0.0, base_prof[:], base_cols[:], 32, true, true)
		s2_emit_lathe_banded(m, lc, 0.0, core_prof[:], core_cols[:], 16, false, false)
		s2_emit_lathe_banded(m, lc, 0.0, cap_prof[:],  cap_cols[:],  32, false, true)
		// 8 vertical cast-bronze cage ribs framing the glowing amber chamber
		for ri in 0 ..< 8 {
			a := math.TAU * f32(ri) / 8.0
			ca, sa := math.cos(a), math.sin(a)
			p0 := lc + Vec3{0.104 * ca, 0.122, 0.104 * sa}
			p1 := lc + Vec3{0.108 * ca, 0.222, 0.108 * sa}
			p2 := lc + Vec3{0.104 * ca, 0.320, 0.104 * sa}
			rp := [3]Vec3{p0, p1, p2}
			rr := [3]f32{0.0068, 0.0062, 0.0068}
			add_tube_path(m, rp[:], rr[:], 8, bronze_d, true)
		}
	}
}

// =========================================================================
// 24. MILLHOUSE WOODEN SLUICE FLUME, RIVETED STRAPS, BAMBOO TRESTLES & HOPPER
// =========================================================================
@(private="file")
s2_add_millhouse_sluice_craft :: proc(m: ^Mesh_Data, sl_a, sl_b: Vec3, sl_roll: f32, dark_wood, iron_col: Vec4) {
	_ = sl_roll
	dv := sl_b - sl_a
	sl_len := math.sqrt(mesh_dot(dv, dv))
	if sl_len < 0.1 {
		return
	}
	T := dv / sl_len
	Z_ax := Vec3{0, 0, 1}
	U := vec3_norm(vec3_cross(Z_ax, T))
	if U.y < 0 { U = -U }

	plank_dk := Vec4{dark_wood.x * 0.88, dark_wood.y * 0.88, dark_wood.z * 0.88, MAT_WOOD}
	plank_md := Vec4{0.365, 0.225, 0.118, MAT_WOOD}
	plank_wt := Vec4{0.215, 0.165, 0.105, MAT_WOOD}
	moss_c   := Vec4{0.235, 0.345, 0.195, MAT_MATTE}
	bam_c    := Vec4{0.585, 0.465, 0.225, MAT_BAMBOO}
	bam_nd   := Vec4{0.435, 0.335, 0.155, MAT_BAMBOO}
	hemp_c   := Vec4{0.615, 0.515, 0.325, MAT_MATTE}
	iron_hi  := Vec4{0.295, 0.305, 0.315, MAT_GLAZED}
	wheat_c  := Vec4{0.685, 0.525, 0.245, MAT_WOOD}

	emit_frame_box :: proc(m: ^Mesh_Data, c, ax_t, ax_u, ax_z: Vec3, lt, lu, lz: f32, col: Vec4) {
		ht, hu, hz := lt * 0.5, lu * 0.5, lz * 0.5
		p000 := c - ax_t * ht - ax_u * hu - ax_z * hz
		p100 := c + ax_t * ht - ax_u * hu - ax_z * hz
		p110 := c + ax_t * ht + ax_u * hu - ax_z * hz
		p010 := c - ax_t * ht + ax_u * hu - ax_z * hz
		p001 := c - ax_t * ht - ax_u * hu + ax_z * hz
		p101 := c + ax_t * ht - ax_u * hu + ax_z * hz
		p111 := c + ax_t * ht + ax_u * hu + ax_z * hz
		p011 := c - ax_t * ht + ax_u * hu + ax_z * hz
		z2_emit_quad_flat(m, p001, p101, p111, p011,  ax_z, col)
		z2_emit_quad_flat(m, p100, p000, p010, p110, -ax_z, col)
		z2_emit_quad_flat(m, p101, p100, p110, p111,  ax_t, col)
		z2_emit_quad_flat(m, p000, p001, p011, p010, -ax_t, col)
		z2_emit_quad_flat(m, p011, p111, p110, p010,  ax_u, col)
		z2_emit_quad_flat(m, p000, p100, p101, p001, -ax_u, col)
	}

	// 1. Multi-plank beveled sluice floor (7 longitudinal sections x 5 floor planks = 35 wet beveled boards!)
	for si in 0 ..< 7 {
		t0 := f32(si) / 7.0
		t1 := f32(si + 1) / 7.0
		tm := 0.5 * (t0 + t1)
		seg_l := sl_len / 7.0 - 0.008
		cm := lerp_vec3(sl_a, sl_b, tm)
		for pk in 0 ..< 5 {
			zp := -0.172 + 0.086 * f32(pk)
			col := ((si + pk) % 2 == 0) ? plank_wt : plank_dk
			emit_frame_box(m, cm + U * (-0.032) + Z_ax * zp, T, U, Z_ax, seg_l, 0.048, 0.079, col)
		}
		// Twin 2-course mossy cheek sideboards (2 sides x 7 sections x 2 courses = 28 boards)
		for side in ([2]f32{-1.0, 1.0}) {
			for cs in 0 ..< 2 {
				cy := 0.026 + 0.108 * f32(cs)
				col := (cs == 0) ? plank_wt : plank_md
				emit_frame_box(m, cm + U * cy + Z_ax * (side * 0.215), T, U, Z_ax, seg_l, 0.102, 0.046, col)
			}
		}
	}

	// 2. Raised wood-grain ridge tubes (4 per side) & wet moss runners (3 per upper sideboard)
	for side in ([2]f32{-1.0, 1.0}) {
		for gi in 0 ..< 4 {
			gy := -0.008 + 0.056 * f32(gi)
			gp: [24]Vec3
			gr: [24]f32
			for k in 0 ..< 24 {
				tk := f32(k) / 23.0
				gp[k] = lerp_vec3(sl_a, sl_b, tk) + U * (gy + 0.006 * math.sin(tk * 11.0 + f32(gi))) + Z_ax * (side * 0.240)
				gr[k] = 0.0042 + 0.0018 * math.sin(tk * math.TAU * 2.0 + f32(gi))
			}
			add_tube_path(m, gp[:], gr[:], 6, plank_dk, true)
		}
		for mi in 0 ..< 3 {
			t_st := 0.08 + 0.30 * f32(mi)
			mp: [20]Vec3
			mr: [20]f32
			for k in 0 ..< 20 {
				fk := f32(k) / 19.0
				tk := t_st + 0.24 * fk
				mp[k] = lerp_vec3(sl_a, sl_b, tk) + U * (0.132 + 0.014 * math.sin(fk * math.PI)) + Z_ax * (side * 0.218)
				mr[k] = 0.015 * math.sin(fk * math.PI) + 0.004
			}
			add_tube_path(m, mp[:], mr[:], 7, moss_c, true)
		}
	}

	// 3. 4 forged iron U-straps cradling the sluice (t = 0.10 + 0.28*i) with 3 hammered dome rivets per cheek!
	for i in 0 ..< 4 {
		ti := 0.10 + 0.28 * f32(i)
		cs := lerp_vec3(sl_a, sl_b, ti)
		// Under-strap bar & two vertical cheek straps
		emit_frame_box(m, cs + U * (-0.066), T, U, Z_ax, 0.052, 0.016, 0.505, iron_col)
		for side in ([2]f32{-1.0, 1.0}) {
			emit_frame_box(m, cs + U * 0.058 + Z_ax * (side * 0.248), T, U, Z_ax, 0.052, 0.245, 0.016, iron_col)
			for rv in 0 ..< 3 {
				ry := -0.012 + 0.072 * f32(rv)
				s2_emit_ellip_basis(m, cs + U * ry + Z_ax * (side * 0.260), {0.011, 0.011, 0.007}, T, U, Z_ax * side, 12, 6, iron_hi)
			}
		}
	}

	// 4. Grounded 12-sided timber trestle A-frames at tx = -6.35 & -5.55 w/ split-bamboo X-braces & helical lashings!
	for tx in ([2]f32{-6.35, -5.55}) {
		tt := clamp((tx - sl_a.x) / (sl_b.x - sl_a.x), f32(0.0), f32(1.0))
		top_c := lerp_vec3(sl_a, sl_b, tt) + Vec3{0, -0.078, 0}
		// Horizontal cap beam cradling sluice underside
		add_cylinder_between(m, top_c - Z_ax * 0.38, top_c + Z_ax * 0.38, 0.048, 0.048, 12, dark_wood, true)
		// Splayed grounded A-frame legs (buried -0.45m into terrain)
		leg_top_l := top_c + Z_ax * (-0.28)
		leg_top_r := top_c + Z_ax * ( 0.28)
		gy_l := terrain_height(tx, 5.30 - 0.62) - 0.45
		gy_r := terrain_height(tx, 5.30 + 0.62) - 0.45
		leg_bot_l := Vec3{tx, gy_l, 5.30 - 0.62}
		leg_bot_r := Vec3{tx, gy_r, 5.30 + 0.62}
		add_cylinder_between(m, leg_bot_l, leg_top_l, 0.056, 0.048, 12, dark_wood, true)
		add_cylinder_between(m, leg_bot_r, leg_top_r, 0.056, 0.048, 12, dark_wood, true)
		// Paired 14-sided split-bamboo diagonal X-braces with 6 bamboo node collars each!
		bl0 := lerp_vec3(leg_bot_l, leg_top_l, 0.34)
		bl1 := lerp_vec3(leg_bot_l, leg_top_l, 0.86)
		br0 := lerp_vec3(leg_bot_r, leg_top_r, 0.34)
		br1 := lerp_vec3(leg_bot_r, leg_top_r, 0.86)
		for pair in 0 ..< 2 {
			pa := (pair == 0) ? bl0 : br0
			pb := (pair == 0) ? br1 : bl1
			off_x := Vec3{(pair == 0) ? -0.054 : 0.054, 0, 0}
			add_cylinder_between(m, pa + off_x, pb + off_x, 0.022, 0.022, 14, bam_c, true)
			for ni in 1 ..= 6 {
				nt := f32(ni) / 7.0
				add_cylinder_between(m, lerp_vec3(pa, pb, nt - 0.012) + off_x, lerp_vec3(pa, pb, nt + 0.012) + off_x, 0.026, 0.026, 14, bam_nd, true)
			}
		}
		// Opposing 5-turn helical hemp lashings (120x8) binding the central X-brace crossing + wooden wedge!
		xc := (bl0 + bl1 + br0 + br1) * 0.25
		for lash in 0 ..< 2 {
			sign_l: f32 = (lash == 0) ? 1.0 : -1.0
			lp := make([]Vec3, 120, context.temp_allocator)
			lr := make([]f32, 120, context.temp_allocator)
			for k in 0 ..< 120 {
				tk := f32(k) / 119.0
				th := 5.0 * math.TAU * tk
				ax_l := vec3_norm({0, 1.0, sign_l * 0.72})
				u_l  := Vec3{1, 0, 0}
				v_l  := vec3_norm(vec3_cross(ax_l, u_l))
				lp[k] = xc + ax_l * (-0.045 + 0.090 * tk) + (u_l * (0.076 * math.cos(th)) + v_l * (0.046 * math.sin(th)))
				lr[k] = 0.0062
			}
			add_tube_path(m, lp[:], lr[:], 8, hemp_c, true)
		}
		add_beveled_box(m, xc + Vec3{0, 0.055, 0}, {0.115, 0.028, 0.036}, 0.0, 0.004, plank_md)
	}

	// 5. Stationary hollow carved wooden grain hopper beneath Millhouse propped window shutter (x=-3.675, z=3.786..3.822)!
	{
		hc := Vec3{-3.675, 2.495, 3.804}
		// Beveled pyramidal hollow hopper walls (open top, tapered chute base)
		top_h: f32 = 0.140
		bot_h: f32 = -0.140
		tw: f32 = 0.255; td: f32 = 0.115
		bw: f32 = 0.125; bd: f32 = 0.068
		thk: f32 = 0.020
		t_out := [4]Vec3{hc + {-tw, top_h, -td}, hc + { tw, top_h, -td}, hc + { tw, top_h,  td}, hc + {-tw, top_h,  td}}
		b_out := [4]Vec3{hc + {-bw, bot_h, -bd}, hc + { bw, bot_h, -bd}, hc + { bw, bot_h,  bd}, hc + {-bw, bot_h,  bd}}
		t_in  := [4]Vec3{hc + {-tw + thk, top_h, -td + thk}, hc + { tw - thk, top_h, -td + thk}, hc + { tw - thk, top_h,  td - thk}, hc + {-tw + thk, top_h,  td - thk}}
		b_in  := [4]Vec3{hc + {-bw + thk, bot_h + 0.02, -bd + thk}, hc + { bw - thk, bot_h + 0.02, -bd + thk}, hc + { bw - thk, bot_h + 0.02,  bd - thk}, hc + {-bw + thk, bot_h + 0.02,  bd - thk}}
		out_n := [4]Vec3{{0, -0.35, -0.94}, {0.94, -0.35, 0}, {0, -0.35, 0.94}, {-0.94, -0.35, 0}}
		for e in 0 ..< 4 {
			en := (e + 1) % 4
			z2_emit_quad_flat(m, b_out[e], b_out[en], t_out[en], t_out[e], out_n[e], plank_md)
			z2_emit_quad_flat(m, b_in[en], b_in[e], t_in[e], t_in[en], -out_n[e], dark_wood)
			z2_emit_quad_flat(m, t_out[e], t_out[en], t_in[en], t_in[e], {0, 1, 0}, plank_dk)
		}
		z2_emit_quad_flat(m, b_in[0], b_in[1], b_in[2], b_in[3], {0, 1, 0}, dark_wood)
		z2_emit_quad_flat(m, b_out[0], b_out[3], b_out[2], b_out[1], {0, -1, 0}, dark_wood)
		// 9-rib carved golden wheat-fan relief crowning the hopper's front (+Z) sloped face!
		fan_o := hc + Vec3{0, -0.095, 0.088}
		for fi in 0 ..< 9 {
			fa := -0.78 + 1.56 * f32(fi) / 8.0
			fp: [7]Vec3
			fr: [7]f32
			for k in 0 ..< 7 {
				tk := f32(k) / 6.0
				rr := 0.025 + 0.155 * tk
				fp[k] = fan_o + Vec3{rr * math.sin(fa), rr * math.cos(fa) * 0.96, 0.008 + 0.032 * tk}
				fr[k] = 0.0042 + 0.0045 * math.sin(math.PI * tk)
			}
			add_tube_path(m, fp[:], fr[:], 6, wheat_c, true)
		}
	}
}

// =========================================================================
// 25. RIVER PIER DOCK LIFE (CARVED POST, BAMBOO SHADE, OIL CRATES, NET & BAILER)
// =========================================================================
@(private="file")
s2_add_pier_dock_life :: proc(m: ^Mesh_Data, pier_origin: Vec3, yaw, s: f32) {
	SP :: proc(o: Vec3, y, sc: f32, q: Vec3) -> Vec3 { return o + rot_y(q * sc, y) }

	dark_w := Vec4{0.255, 0.135, 0.068, MAT_WOOD}
	cedar  := Vec4{0.445, 0.255, 0.125, MAT_WOOD}
	bam_hi := Vec4{0.665, 0.535, 0.255, MAT_BAMBOO}
	bam_dk := Vec4{0.485, 0.375, 0.175, MAT_BAMBOO}
	jar_gl := Vec4{0.245, 0.142, 0.082, MAT_GLAZED}
	jar_hi := Vec4{0.345, 0.205, 0.115, MAT_GLAZED}
	cork_c := Vec4{0.585, 0.445, 0.265, MAT_MATTE}
	cinn_c := Vec4{0.685, 0.135, 0.075, MAT_MATTE}
	hemp_c := Vec4{0.565, 0.485, 0.345, MAT_MATTE}
	hemp_d := Vec4{0.425, 0.355, 0.245, MAT_MATTE}

	// 1. Fluted carved lantern post sleeve (48x32) + cubic-Bezier knee brace around (-0.52, -1.12)!
	{
		post_b := SP(pier_origin, yaw, s, {-0.52, 0.42, -1.12})
		PN_U :: 48
		PN_V :: 32
		st := PN_U
		v_off := u32(len(m.verts))
		for iv in 0 ..= PN_V {
			tv := f32(iv) / f32(PN_V)
			yy := 0.06 + 1.06 * tv
			base_r := (0.054 - 0.008 * tv) * (1.0 + 0.08 * math.sin(tv * math.TAU * 3.0))
			for iu in 0 ..< PN_U {
				a := math.TAU * f32(iu) / f32(PN_U)
				flute := 1.0 + 0.065 * math.cos(12.0 * a) * math.sin(math.PI * tv)
				rr := base_r * flute * s
				ca, sa := math.cos(a), math.sin(a)
				vp := post_b + rot_y({rr * ca, yy * s, rr * sa}, yaw)
				vn := rot_y({ca, 0, sa}, yaw)
				col := (math.cos(12.0 * a) > 0) ? cedar : dark_w
				append(&m.verts, Vertex3D{vp, vn, col, {f32(iu) / f32(PN_U), tv}})
			}
		}
		for iv in 0 ..< PN_V {
			r0 := v_off + u32(iv * st)
			r1 := v_off + u32((iv + 1) * st)
			for iu in 0 ..< PN_U {
				in_u := (iu + 1) % PN_U
				ia, ib, ic, id := r0 + u32(iu), r0 + u32(in_u), r1 + u32(in_u), r1 + u32(iu)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		// S-curved cubic-Bezier timber knee brace supporting the lantern arm
		kb: [32]Vec3
		kr: [32]f32
		b0 := Vec3{-0.52, 1.24, -1.08}
		b1 := Vec3{-0.52, 1.38, -0.96}
		b2 := Vec3{-0.52, 1.54, -0.92}
		b3 := Vec3{-0.52, 1.60, -0.78}
		for k in 0 ..< 32 {
			t := f32(k) / 31.0
			om := 1.0 - t
			lp := b0 * (om * om * om) + b1 * (3.0 * om * om * t) + b2 * (3.0 * om * t * t) + b3 * (t * t * t)
			kb[k] = SP(pier_origin, yaw, s, lp)
			kr[k] = (0.017 - 0.004 * math.sin(math.PI * t)) * s
		}
		add_tube_path(m, kb[:], kr[:], 10, dark_w, true)
	}

	// 2. Open-lattice woven bamboo lantern shade cage centered at (-0.52, 1.3092, -0.68)!
	{
		sc_c := SP(pier_origin, yaw, s, {-0.52, 1.3092, -0.68})
		// 2 opposing handed families x 12 helical bamboo lattice splines
		for hand in ([2]f32{-1.0, 1.0}) {
			for si in 0 ..< 12 {
				a0 := math.TAU * f32(si) / 12.0
				hp: [18]Vec3
				hr: [18]f32
				for k in 0 ..< 18 {
					t := f32(k) / 17.0
					ang := a0 + hand * 1.45 * t
					yy := (-0.145 + 0.290 * t) * s
					rr := (0.072 + 0.088 * math.sin(math.PI * t)) * s
					hp[k] = sc_c + rot_y({rr * math.cos(ang), yy, rr * math.sin(ang)}, yaw)
					hr[k] = 0.0042 * s
				}
				add_tube_path(m, hp[:], hr[:], 6, (hand > 0) ? bam_hi : bam_dk, true)
			}
		}
		// 5 horizontal 48x8 toroidal bamboo shade hoops
		for hi in 0 ..< 5 {
			th := f32(hi) / 4.0
			hy := (-0.132 + 0.264 * th) * s
			hr := (0.078 + 0.084 * math.sin(math.PI * th)) * s
			add_arch_torus(m, sc_c + Vec3{0, hy, 0}, rot_y({1, 0, 0}, yaw), rot_y({0, 0, 1}, yaw), hr, 0.0052 * s, 48, 8, bam_hi)
		}
	}

	// 3. 2 stacked split-bamboo tea-oil jar crates at (0.185, -0.84) holding 4 corked glazed oil jars!
	oil_prof := [10][2]f32{
		{0.042 * s, 0.000 * s}, {0.056 * s, 0.028 * s}, {0.068 * s, 0.088 * s}, {0.064 * s, 0.145 * s},
		{0.042 * s, 0.182 * s}, {0.028 * s, 0.205 * s}, {0.034 * s, 0.218 * s}, {0.025 * s, 0.222 * s},
		{0.023 * s, 0.236 * s}, {0.016 * s, 0.240 * s},
	}
	oil_cols := [9]Vec4{jar_gl, jar_hi, jar_hi, jar_gl, jar_gl, cinn_c, jar_hi, cork_c, cork_c}
	for ci in 0 ..< 2 {
		cy_b := 0.42 + 0.285 * f32(ci)
		cw: f32 = 0.34
		cd: f32 = 0.34
		ch: f32 = 0.275
		cc_o := Vec3{0.185, cy_b, -0.84}
		// 6 bamboo floor slats
		for sl in 0 ..< 6 {
			sz := -0.145 + 0.290 * f32(sl) / 5.0
			add_beveled_box(m, SP(pier_origin, yaw, s, cc_o + {0, 0.012, sz}), Vec3{cw, 0.016, 0.038} * s, yaw, 0.002 * s, bam_dk)
		}
		// 4 corner uprights & 12 perimeter bamboo rails + corner lashings
		for sx in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				p0 := SP(pier_origin, yaw, s, cc_o + {sx * 0.16, 0.008, sz * 0.16})
				p1 := SP(pier_origin, yaw, s, cc_o + {sx * 0.16, ch, sz * 0.16})
				add_cylinder_between(m, p0, p1, 0.013 * s, 0.013 * s, 8, bam_hi, true)
				add_arch_torus(m, lerp_vec3(p0, p1, 0.86), rot_y({1, 0, 0}, yaw), rot_y({0, 0, 1}, yaw), 0.017 * s, 0.004 * s, 14, 6, hemp_c)
			}
		}
		for rh in ([3]f32{0.055, 0.145, 0.240}) {
			for ss in ([2]f32{-1.0, 1.0}) {
				add_beveled_box(m, SP(pier_origin, yaw, s, cc_o + {0, rh, ss * 0.165}), Vec3{cw + 0.01, 0.026, 0.012} * s, yaw, 0.002 * s, bam_hi)
				add_beveled_box(m, SP(pier_origin, yaw, s, cc_o + {ss * 0.165, rh, 0}), Vec3{0.012, 0.026, cd + 0.01} * s, yaw, 0.002 * s, bam_hi)
			}
		}
		// 4 glazed corked Sichuan tea-oil jars nested inside the top crate (ci == 1)
		if ci == 1 {
			for jx in ([2]f32{-0.078, 0.078}) {
				for jz in ([2]f32{-0.078, 0.078}) {
					jc := SP(pier_origin, yaw, s, cc_o + {jx, 0.020, jz})
					s2_emit_lathe_banded(m, jc, yaw, oil_prof[:], oil_cols[:], 36, true, true)
				}
			}
		}
	}

	// 4. Coiled elliptical woven hemp fishing net at (-0.115, 0.442, -0.42) (2x12 helical 128x6 cords + 8 bamboo bindings)!
	{
		nc := SP(pier_origin, yaw, s, {-0.115, 0.448, -0.42})
		for hand in ([2]f32{-1.0, 1.0}) {
			for ci in 0 ..< 12 {
				ph0 := math.TAU * f32(ci) / 12.0
				np_pts := make([]Vec3, 96, context.temp_allocator)
				np_rad := make([]f32, 96, context.temp_allocator)
				for k in 0 ..< 96 {
					t := f32(k) / 95.0
					th := math.TAU * t
					tor_a := ph0 + hand * 6.0 * th
					maj_x: f32 = 0.215
					maj_z: f32 = 0.155
					min_r: f32 = 0.056
					lx := (maj_x + min_r * math.cos(tor_a)) * math.cos(th)
					lz := (maj_z + min_r * math.cos(tor_a)) * math.sin(th)
					ly := min_r * 0.68 * (1.0 + math.sin(tor_a))
					np_pts[k] = nc + rot_y(Vec3{lx, ly, lz} * s, yaw)
					np_rad[k] = 0.0045 * s
				}
				add_tube_path(m, np_pts[:], np_rad[:], 6, (hand > 0) ? hemp_c : hemp_d, false)
			}
		}
		for bi in 0 ..< 8 {
			a := math.TAU * f32(bi) / 8.0
			bc := nc + rot_y(Vec3{0.215 * math.cos(a), 0.038, 0.155 * math.sin(a)} * s, yaw)
			ax_r := rot_y({math.cos(a), 0, math.sin(a)}, yaw)
			add_arch_torus(m, bc, ax_r, {0, 1, 0}, 0.058 * s, 0.007 * s, 16, 6, bam_dk)
		}
	}

	// 5. Carved elliptical wooden bailer scoop at (0.245, 0.422, 0.400) (32-sector hollow bowl + bamboo-wrapped handle)!
	{
		bc := SP(pier_origin, yaw, s, {0.245, 0.424, 0.400})
		byaw := yaw + 0.52
		BN :: 32
		rings := [5][3]f32{
			{0.052, 0.085, 0.004},
			{0.072, 0.118, 0.022},
			{0.084, 0.138, 0.058},
			{0.076, 0.128, 0.060},
			{0.048, 0.080, 0.014},
		}
		rp: [5][BN]Vec3
		for ri in 0 ..< 5 {
			rx, rz, ry := rings[ri][0], rings[ri][1], rings[ri][2]
			for i in 0 ..< BN {
				a := math.TAU * f32(i) / f32(BN)
				// Gently tapered scoop prow toward +Z
				tip_drop: f32 = (ri == 2 || ri == 3) ? (max(f32(0.0), math.sin(a)) * 0.014) : 0.0
				rp[ri][i] = bc + rot_y(Vec3{rx * math.cos(a), ry - tip_drop, rz * math.sin(a)} * s, byaw)
			}
		}
		for ri in 0 ..< 4 {
			col := (ri < 2) ? cedar : dark_w
			for i in 0 ..< BN {
				in_i := (i + 1) % BN
				am := math.TAU * (f32(i) + 0.5) / f32(BN)
				en := (ri < 2) ? rot_y({math.cos(am), -0.25, math.sin(am)}, byaw) : ((ri == 2) ? Vec3{0, 1, 0} : rot_y({-math.cos(am), 0.35, -math.sin(am)}, byaw))
				z2_emit_quad_flat(m, rp[ri][i], rp[ri][in_i], rp[ri + 1][in_i], rp[ri + 1][i], en, col)
			}
		}
		for i in 0 ..< BN {
			in_i := (i + 1) % BN
			z2_emit_tri_flat(m, bc + Vec3{0, 0.004 * s, 0}, rp[0][in_i], rp[0][i], {0, -1, 0}, dark_w)
			z2_emit_tri_flat(m, bc + Vec3{0, 0.014 * s, 0}, rp[4][i], rp[4][in_i], {0,  1, 0}, cedar)
		}
		// Curved carved bailer handle extending -Z with 5-turn helical bamboo grip!
		hp0 := bc + rot_y(Vec3{0, 0.056, -0.125} * s, byaw)
		hp1 := bc + rot_y(Vec3{0, 0.072, -0.285} * s, byaw)
		add_cylinder_between(m, hp0, hp1, 0.015 * s, 0.013 * s, 12, cedar, true)
		gp: [48]Vec3
		gr: [48]f32
		ax_hx := rot_y({1, 0, 0}, byaw)
		for k in 0 ..< 48 {
			tk := f32(k) / 47.0
			th := 5.0 * math.TAU * tk
			gp[k] = lerp_vec3(hp0, hp1, 0.25 + 0.62 * tk) + (ax_hx * math.cos(th) + Vec3{0, math.sin(th), 0}) * (0.0165 * s)
			gr[k] = 0.0036 * s
		}
		add_tube_path(m, gp[:], gr[:], 6, bam_hi, true)
	}
}

// =========================================================================
// 26. DISTANT SE PAGODA HANGING CAST-BRONZE CORNER WIND-BELL (40 TOTAL)
// =========================================================================
@(private="file")
s2_add_pagoda_wind_bell :: proc(m: ^Mesh_Data, Q: Vec3, s: f32) {
	bronze := Vec4{0.465, 0.305, 0.132, MAT_GLAZED}
	verdig := Vec4{0.155, 0.315, 0.255, MAT_GLAZED}
	gilt   := Vec4{0.815, 0.595, 0.225, MAT_GLAZED}

	// Suspension cord from corner spire tip downward
	add_cylinder_between(m, Q + Vec3{0, 0.090 * s, 0}, Q - Vec3{0, 0.025 * s, 0}, 0.008 * s, 0.008 * s, 6, bronze, true)
	// 16-sector x 10-span cast-bronze wind-bell body
	b_prof := [11][2]f32{
		{0.018 * s,  0.000 * s}, {0.042 * s, -0.022 * s}, {0.068 * s, -0.068 * s}, {0.082 * s, -0.132 * s},
		{0.095 * s, -0.195 * s}, {0.112 * s, -0.242 * s}, {0.114 * s, -0.262 * s}, {0.096 * s, -0.262 * s},
		{0.082 * s, -0.195 * s}, {0.064 * s, -0.095 * s}, {0.022 * s, -0.032 * s},
	}
	b_cols := [10]Vec4{gilt, bronze, verdig, bronze, bronze, gilt, gilt, bronze, verdig, bronze}
	s2_emit_lathe_banded(m, Q - Vec3{0, 0.022 * s, 0}, 0.0, b_prof[:], b_cols[:], 16, false, false)

	// Clapper & diamond gilt wind-vane catching the mountain breeze
	add_cylinder_between(m, Q - Vec3{0, 0.08 * s, 0}, Q - Vec3{0, 0.42 * s, 0}, 0.006 * s, 0.006 * s, 6, gilt, true)
	add_sphere(m, Q - Vec3{0, 0.285 * s, 0}, 0.024 * s, 6, 10, gilt)
	vc := Q - Vec3{0, 0.48 * s, 0}
	z2_emit_quad_flat(m, vc + Vec3{0, 0.075 * s, 0}, vc + Vec3{0.052 * s, 0, 0}, vc - Vec3{0, 0.085 * s, 0}, vc - Vec3{0.052 * s, 0, 0}, {0, 0,  1}, gilt)
	z2_emit_quad_flat(m, vc + Vec3{0, 0.075 * s, 0}, vc - Vec3{0.052 * s, 0, 0}, vc - Vec3{0, 0.085 * s, 0}, vc + Vec3{0.052 * s, 0, 0}, {0, 0, -1}, gilt)
}

// =========================================================================
// 27. DISTANT SE PAGODA WRAP-AROUND 8-SIDED BALCONY RAILS & BALUSTERS
// =========================================================================
@(private="file")
s2_add_pagoda_balcony_rails :: proc(m: ^Mesh_Data, pg_base: Vec3, w, b_pg, sc_sp: f32, cedar_pg, brass_col: Vec4) {
	r_bal := 1.21 * w
	rail_h := 0.56 * sc_sp
	for k in 0 ..< 8 {
		a0 := f32(k) * math.TAU / 8.0
		a1 := f32((k + 1) % 8) * math.TAU / 8.0
		p0 := pg_base + Vec3{r_bal * math.cos(a0), b_pg, r_bal * math.sin(a0)}
		p1 := pg_base + Vec3{r_bal * math.cos(a1), b_pg, r_bal * math.sin(a1)}
		// Top & mid horizontal wooden balcony rails
		add_cylinder_between(m, p0 + Vec3{0, rail_h, 0}, p1 + Vec3{0, rail_h, 0}, 0.036 * sc_sp, 0.036 * sc_sp, 8, cedar_pg, true)
		add_cylinder_between(m, p0 + Vec3{0, rail_h * 0.48, 0}, p1 + Vec3{0, rail_h * 0.48, 0}, 0.024 * sc_sp, 0.024 * sc_sp, 8, cedar_pg, true)
		// Corner newel post crowned with brass ball finial
		add_cylinder_between(m, p0 - Vec3{0, 0.02, 0}, p0 + Vec3{0, rail_h + 0.08 * sc_sp, 0}, 0.044 * sc_sp, 0.040 * sc_sp, 8, cedar_pg, true)
		add_sphere(m, p0 + Vec3{0, rail_h + 0.11 * sc_sp, 0}, 0.048 * sc_sp, 6, 10, brass_col)
		// 4 intermediate vertical balusters per bay (5 posts incl. corner)
		for bi in 1 ..= 4 {
			bt := f32(bi) / 5.0
			bp := lerp_vec3(p0, p1, bt)
			add_cylinder_between(m, bp, bp + Vec3{0, rail_h, 0}, 0.020 * sc_sp, 0.020 * sc_sp, 6, cedar_pg, true)
		}
	}
}

// =========================================================================
// 28. SKYLINE STAIR ARCHED STONE MOUNTAIN GATEWAYS (SHANMEN)
// =========================================================================
@(private="file")
s2_add_shanmen_gate :: proc(m: ^Mesh_Data, hit, D: Vec3) {
	F := vec3_norm({D.x, 0, D.z})
	if mesh_dot(F, F) < 1e-6 {
		F = {1, 0, 0}
	}
	U := Vec3{0, 1, 0}
	R := vec3_norm(vec3_cross(U, F))

	gr_dk := Vec4{0.345, 0.348, 0.342, MAT_COBBLE}
	gr_md := Vec4{0.465, 0.468, 0.452, MAT_COBBLE}
	gr_hi := Vec4{0.585, 0.582, 0.555, MAT_COBBLE}

	emit_gbox :: proc(m: ^Mesh_Data, c, r_ax, u_ax, f_ax: Vec3, sr, su, sf: f32, col: Vec4) {
		hr, hu, hf := sr * 0.5, su * 0.5, sf * 0.5
		p000 := c - r_ax * hr - u_ax * hu - f_ax * hf
		p100 := c + r_ax * hr - u_ax * hu - f_ax * hf
		p110 := c + r_ax * hr + u_ax * hu - f_ax * hf
		p010 := c - r_ax * hr + u_ax * hu - f_ax * hf
		p001 := c - r_ax * hr - u_ax * hu + f_ax * hf
		p101 := c + r_ax * hr - u_ax * hu + f_ax * hf
		p111 := c + r_ax * hr + u_ax * hu + f_ax * hf
		p011 := c - r_ax * hr + u_ax * hu + f_ax * hf
		z2_emit_quad_flat(m, p001, p101, p111, p011,  f_ax, col)
		z2_emit_quad_flat(m, p100, p000, p010, p110, -f_ax, col)
		z2_emit_quad_flat(m, p101, p100, p110, p111,  r_ax, col)
		z2_emit_quad_flat(m, p000, p001, p011, p010, -r_ax, col)
		z2_emit_quad_flat(m, p011, p111, p110, p010,  u_ax, col)
		z2_emit_quad_flat(m, p000, p100, p101, p001, -u_ax, col)
	}

	// Twin grounded granite piers buried -1.25m into cliff buttress + molded stone capitals
	span_r: f32 = 1.48
	pier_h: f32 = 2.55
	for s in ([2]f32{-1.0, 1.0}) {
		pc := hit + R * (s * span_r)
		emit_gbox(m, pc + U * (0.5 * pier_h - 0.625), R, U, F, 0.72, pier_h + 1.25, 0.84, gr_dk)
		emit_gbox(m, pc + U * (pier_h + 0.08), R, U, F, 0.88, 0.18, 0.98, gr_hi)
	}

	// 17 closed beveled granite arch voussoirs spanning across the stair with projecting lighter keystone (j == 8)!
	arch_c := hit + U * (pier_h + 0.16)
	r_in: f32 = span_r - 0.34
	r_ou: f32 = span_r + 0.34
	depth_a: f32 = 0.78
	NV :: 17
	for j in 0 ..< NV {
		a0 := math.PI * f32(j) / f32(NV)
		a1 := math.PI * f32(j + 1) / f32(NV)
		is_key := (j == 8)
		ro := is_key ? (r_ou + 0.16) : r_ou
		ri := is_key ? (r_in - 0.06) : r_in
		hd := (is_key ? (depth_a + 0.12) : depth_a) * 0.5
		col := is_key ? gr_hi : ((j % 2 == 0) ? gr_md : gr_dk)

		c0, s0 := math.cos(a0), math.sin(a0)
		c1, s1 := math.cos(a1), math.sin(a1)
		p0i_f := arch_c + R * (ri * c0) + U * (ri * s0) + F * hd
		p0o_f := arch_c + R * (ro * c0) + U * (ro * s0) + F * hd
		p1o_f := arch_c + R * (ro * c1) + U * (ro * s1) + F * hd
		p1i_f := arch_c + R * (ri * c1) + U * (ri * s1) + F * hd

		p0i_b := arch_c + R * (ri * c0) + U * (ri * s0) - F * hd
		p0o_b := arch_c + R * (ro * c0) + U * (ro * s0) - F * hd
		p1o_b := arch_c + R * (ro * c1) + U * (ro * s1) - F * hd
		p1i_b := arch_c + R * (ri * c1) + U * (ri * s1) - F * hd

		am := 0.5 * (a0 + a1)
		out_r := R * math.cos(am) + U * math.sin(am)
		z2_emit_quad_flat(m, p0i_f, p0o_f, p1o_f, p1i_f,  F, col)
		z2_emit_quad_flat(m, p0i_b, p1i_b, p1o_b, p0o_b, -F, col)
		z2_emit_quad_flat(m, p0o_f, p0o_b, p1o_b, p1o_f,  out_r, gr_hi)
		z2_emit_quad_flat(m, p0i_b, p0i_f, p1i_f, p1i_b, -out_r, gr_dk)
		t0 := -R * s0 + U * c0
		t1 := -R * s1 + U * c1
		z2_emit_quad_flat(m, p0i_b, p0o_b, p0o_f, p0i_f, -t0, gr_dk)
		z2_emit_quad_flat(m, p1i_f, p1o_f, p1o_b, p1i_b,  t1, gr_dk)
	}
}

// =========================================================================
// 29. DISTANT CLIFFSIDE OCTAGONAL RIDGE WATCHTOWER (RAYCAST GROUNDED)
// =========================================================================
@(private="file")
s2_add_ridge_watchtower :: proc(m: ^Mesh_Data, ray_orig: Vec3, tri_start, tri_end: int) {
	if tri_start < 0 || tri_end > len(m.indices) || tri_end <= tri_start {
		return
	}
	// Raycast straight downward (0, -1, 0) against the karst buttress triangle range
	best_y: f32 = -1e9
	found := false
	rx, rz := ray_orig.x, ray_orig.z
	for idx := tri_start; idx + 2 < tri_end; idx += 3 {
		a := m.verts[m.indices[idx + 0]].pos
		b := m.verts[m.indices[idx + 1]].pos
		c := m.verts[m.indices[idx + 2]].pos
		// 2D barycentric test in XZ plane
		v0x, v0z := b.x - a.x, b.z - a.z
		v1x, v1z := c.x - a.x, c.z - a.z
		v2x, v2z := rx  - a.x, rz  - a.z
		det := v0x * v1z - v1x * v0z
		if abs(det) < 1e-8 { continue }
		inv_d := 1.0 / det
		u := (v2x * v1z - v1x * v2z) * inv_d
		v := (v0x * v2z - v2x * v0z) * inv_d
		if u >= -1e-4 && v >= -1e-4 && (u + v) <= 1.0001 {
			hy := a.y + u * (b.y - a.y) + v * (c.y - a.y)
			if hy <= ray_orig.y && hy > best_y {
				best_y = hy
				found = true
			}
		}
	}
	if !found {
		return
	}

	O := Vec3{rx, best_y - 0.40, rz}
	st_dk  := Vec4{0.315, 0.322, 0.312, MAT_COBBLE}
	st_md  := Vec4{0.445, 0.452, 0.435, MAT_COBBLE}
	st_hi  := Vec4{0.555, 0.552, 0.525, MAT_COBBLE}
	cedar  := Vec4{0.345, 0.165, 0.088, MAT_WOOD}
	jade_r := Vec4{0.185, 0.315, 0.318, MAT_ROOF}
	ink_r  := Vec4{0.115, 0.165, 0.182, MAT_ROOF}
	amber  := Vec4{0.945, 0.685, 0.275, MAT_EMISSIVE}

	// 1. 64-sector tapered octagonal-fluted stone watchtower plinth & parapet (buried -1.6m into cliff!)
	base_prof := [8][2]f32{
		{2.25, -1.60}, {1.88,  0.40}, {1.58,  2.20}, {1.68,  2.36},
		{1.62,  2.54}, {1.44,  2.56}, {1.42,  2.92}, {1.32,  2.94},
	}
	base_cols := [7]Vec4{st_dk, st_md, st_hi, st_hi, st_md, st_dk, st_hi}
	s2_emit_lathe_banded(m, O, 0.0, base_prof[:], base_cols[:], 64, false, true)

	// 2. 8 open-bay red-cedar watchtower columns, perimeter lintels & glowing signal brazier core
	for k in 0 ..< 8 {
		a0 := f32(k) * math.TAU / 8.0
		a1 := f32((k + 1) % 8) * math.TAU / 8.0
		p0 := O + Vec3{1.18 * math.cos(a0), 2.90, 1.18 * math.sin(a0)}
		p1 := O + Vec3{1.18 * math.cos(a1), 2.90, 1.18 * math.sin(a1)}
		add_cylinder_between(m, p0, p0 + Vec3{0, 1.72, 0}, 0.095, 0.085, 10, cedar, true)
		add_cylinder_between(m, p0 + Vec3{0, 1.62, 0}, p1 + Vec3{0, 1.62, 0}, 0.075, 0.075, 8, cedar, true)
		add_cylinder_between(m, p0 + Vec3{0, 0.42, 0}, p1 + Vec3{0, 0.42, 0}, 0.052, 0.052, 8, cedar, true)
	}
	add_sphere(m, O + Vec3{0, 3.68, 0}, 0.24, 8, 14, amber)

	// 3. Swept curved jade-and-ink octagonal watchtower roof (64-sector upturned eave flare) + parasol spire!
	roof_prof := [9][2]f32{
		{1.12, 4.54}, {1.98, 4.44}, {2.12, 4.58}, {1.78, 4.78},
		{1.32, 5.06}, {0.86, 5.42}, {0.46, 5.76}, {0.18, 5.96}, {0.06, 6.02},
	}
	roof_cols := [8]Vec4{cedar, ink_r, jade_r, ink_r, jade_r, ink_r, jade_r, ink_r}
	s2_emit_lathe_banded(m, O, 0.0, roof_prof[:], roof_cols[:], 64, false, true)
	z2_add_skyline_parasol_spire(m, O + Vec3{0, 6.00, 0}, 0.32)
}

// =========================================================================
// 30. PATIO TABLE MICRO-CRAFT (RUYI SPANDRELS, SILK RUNNER, STEAMER & SAUCERS)
// =========================================================================
@(private="file")
s2_add_patio_table_micro :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	yaw, s: f32,
	rose_w, heart_w, polish_w, hon_bm, red_bm, porc, cobalt_rim: Vec4,
) {
	P :: proc(b: Vec3, y, sc: f32, q: Vec3) -> Vec3 { return b + rot_y(q * sc, y) }
	_ = heart_w

	silk_c := Vec4{0.625, 0.115, 0.072, MAT_MATTE}
	silk_g := Vec4{0.835, 0.615, 0.215, MAT_GLAZED}
	wine_h := Vec4{0.315, 0.055, 0.042, MAT_MATTE}
	celad  := Vec4{0.735, 0.825, 0.765, MAT_GLAZED}

	// 1. 8 pierced rosewood ruyi openwork corner spandrels beneath tabletop (y = 0.56..0.675)!
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			// Two spandrel planes per leg (one along X apron, one along Z apron)
			for dir_i in 0 ..< 2 {
				lp_out: [40]Vec3
				for k in 0 ..< 40 {
					a := math.TAU * f32(k) / 40.0
					ca, sa := math.cos(a), math.sin(a)
					ru := 0.072 * ca * (1.0 + 0.14 * sa)
					rv := 0.052 * sa
					if dir_i == 0 {
						lp_out[k] = P(base, yaw, s, {sx * (0.425 - ru), 0.612 + rv, sz * 0.315})
					} else {
						lp_out[k] = P(base, yaw, s, {sx * 0.515, 0.612 + rv, sz * (0.225 - ru)})
					}
				}
				s2_emit_closed_tube(m, lp_out[:], 0.0085 * s, 10, rose_w)
				// Inner curled cloud tendril (32x8)
				td: [32]Vec3
				tr: [32]f32
				for k in 0 ..< 32 {
					t := f32(k) / 31.0
					ang := 6.8 * t
					rad := 0.042 * (1.0 - 0.72 * t)
					if dir_i == 0 {
						td[k] = P(base, yaw, s, {sx * (0.425 - rad * math.cos(ang)), 0.612 + rad * math.sin(ang) * 0.8, sz * 0.315})
					} else {
						td[k] = P(base, yaw, s, {sx * 0.515, 0.612 + rad * math.sin(ang) * 0.8, sz * (0.225 - rad * math.cos(ang))})
					}
					tr[k] = (0.0068 - 0.0028 * t) * s
				}
				add_tube_path(m, td[:], tr[:], 8, polish_w, true)
			}
		}
	}

	// 2. Folded crimson-and-gold silk table runner (80x20 surface w/ accordion folds & stitched wine hem)!
	{
		NU :: 80
		NV :: 20
		st := NU + 1
		pts := make([]Vec3, (NV + 1) * st, context.temp_allocator)
		cls := make([]Vec4, (NV + 1) * st, context.temp_allocator)
		for iv in 0 ..= NV {
			tv := f32(iv) / f32(NV)
			sv := 2.0 * tv - 1.0
			for iu in 0 ..= NU {
				tu := f32(iu) / f32(NU)
				su := 2.0 * tu - 1.0
				// Runner drapes across tabletop Z = -0.39..+0.39 and cascades gently down both long sides!
				u_len := su * 0.505
				lx := sv * 0.145
				lz: f32
				ly: f32
				if abs(u_len) <= 0.382 {
					lz = u_len
					ly = 0.7232 + 0.0014 * math.sin(sv * math.PI * 3.0) * math.cos(su * math.PI * 5.0)
				} else {
					over := abs(u_len) - 0.382
					sgn_z: f32 = (u_len >= 0) ? 1.0 : -1.0
					// Accordion drape ripple descending off table edge
					lz = sgn_z * (0.386 + 0.008 * math.sin(sv * math.PI * 4.0) * (over / 0.123))
					ly = 0.722 - over * 1.12
				}
				pts[iv * st + iu] = P(base, yaw, s, {lx, ly, lz})
				// Gold embroidered border stripe near runner edges & end tassels
				is_border := (abs(sv) > 0.78 && abs(sv) < 0.88) || (abs(su) > 0.88 && abs(su) < 0.94)
				is_hem    := (abs(sv) >= 0.92 || abs(su) >= 0.95)
				cls[iv * st + iu] = is_hem ? wine_h : (is_border ? silk_g : silk_c)
			}
		}
		v_off := u32(len(m.verts))
		for iv in 0 ..= NV {
			v0, v1 := max(iv - 1, 0), min(iv + 1, NV)
			for iu in 0 ..= NU {
				u0, u1 := max(iu - 1, 0), min(iu + 1, NU)
				du := pts[iv * st + u1] - pts[iv * st + u0]
				dv := pts[v1 * st + iu] - pts[v0 * st + iu]
				nr := vec3_cross(du, dv)
				exp_n := Vec3{0, 1, 0}
				if iu < 10 {
					exp_n = rot_y({0, 0, -1}, yaw)
				} else if iu > NU - 10 {
					exp_n = rot_y({0, 0, 1}, yaw)
				}
				if mesh_dot(nr, exp_n) < 0 { nr = -nr }
				n := (mesh_dot(nr, nr) > 1e-16) ? vec3_norm(nr) : exp_n
				append(&m.verts, Vertex3D{pts[iv * st + iu], n, cls[iv * st + iu], {f32(iu) / f32(NU), f32(iv) / f32(NV)}})
			}
		}
		for iv in 0 ..< NV {
			for iu in 0 ..< NU {
				ia := v_off + u32(iv * st + iu)
				ib := ia + 1
				ic := ia + u32(st) + 1
				id := ia + u32(st)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				n_ref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
				if mesh_dot(vec3_cross(pb - pa, pc - pa), n_ref) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
	}

	// 3. Vented split-bamboo dim-sum steamer basket at (0.422, 0.720, -0.222) (64-sector body, 15 vented lid slats & grip)!
	{
		sc := P(base, yaw, s, {0.422, 0.720, -0.222})
		stm_p := [9][2]f32{
			{0.088 * s, 0.000 * s}, {0.092 * s, 0.006 * s}, {0.092 * s, 0.056 * s}, {0.096 * s, 0.060 * s},
			{0.096 * s, 0.072 * s}, {0.092 * s, 0.076 * s}, {0.095 * s, 0.080 * s}, {0.095 * s, 0.104 * s}, {0.088 * s, 0.108 * s},
		}
		stm_c := [8]Vec4{red_bm, hon_bm, red_bm, hon_bm, red_bm, hon_bm, red_bm, hon_bm}
		s2_emit_lathe_banded(m, sc, yaw, stm_p[:], stm_c[:], 64, true, false)
		// Braided bamboo lid rim torus (64x8)
		add_arch_torus(m, sc + Vec3{0, 0.106 * s, 0}, rot_y({1, 0, 0}, yaw), rot_y({0, 0, 1}, yaw), 0.091 * s, 0.0075 * s, 64, 8, red_bm)
		// 15 parallel convex split-bamboo lid slats with real dark steam gaps!
		for si in 0 ..< 15 {
			u_s := -0.078 + 0.156 * f32(si) / 14.0
			half_c := math.sqrt(max(0.086 * 0.086 - u_s * u_s, f32(0.0001)))
			add_beveled_box(
				m,
				sc + rot_y(Vec3{u_s, 0.108 + 0.004 * (1.0 - (u_s / 0.088) * (u_s / 0.088)), 0} * s, yaw),
				Vec3{0.0085, 0.0055, half_c * 1.94} * s,
				yaw, 0.0015 * s, (si % 2 == 0) ? hon_bm : red_bm,
			)
		}
		// Semicircular woven bamboo lid handle grip
		gh: [17]Vec3
		gr: [17]f32
		for k in 0 ..< 17 {
			a := math.PI * f32(k) / 16.0
			gh[k] = sc + rot_y(Vec3{0.036 * math.cos(a), 0.108 + 0.026 * math.sin(a), 0} * s, yaw)
			gr[k] = 0.0055 * s
		}
		add_tube_path(m, gh[:], gr[:], 8, red_bm, true)
	}

	// 4. 3 nested celadon-and-cobalt 64-sector porcelain saucers at (-0.426, 0.720 + 0.014*k, 0.112)!
	sau_p := [8][2]f32{
		{0.028 * s, 0.000 * s}, {0.032 * s, 0.004 * s}, {0.056 * s, 0.009 * s}, {0.074 * s, 0.018 * s},
		{0.073 * s, 0.021 * s}, {0.054 * s, 0.012 * s}, {0.030 * s, 0.007 * s}, {0.006 * s, 0.006 * s},
	}
	sau_c := [7]Vec4{porc, celad, celad, cobalt_rim, cobalt_rim, celad, porc}
	for k in 0 ..< 3 {
		sp := P(base, yaw, s, {-0.426, 0.720 + 0.014 * f32(k), 0.112})
		s2_emit_lathe_banded(m, sp, yaw, sau_p[:], sau_c[:], 64, true, true)
	}
}
