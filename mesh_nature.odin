package tea_merchant

import "core:math"

// =========================================================================
// NATURE: KARST MASSIFS, HERO SPRING GROTTO, GNARLED TREES, CULM BAMBOO,
//         VOLUMETRIC FOLIAGE, WILD TEA GROVE, WATERFALL, FERNS & LOTUS
// =========================================================================

// =========================================================================
// 0. SHARED BOTANICAL & GEOLOGICAL SAFETY, WINDING & CLEARANCE HELPERS
// =========================================================================

@(private="file")
nature_finite3 :: proc(v: Vec3) -> bool {
	return !math.is_nan(v.x) && !math.is_inf(v.x) &&
	       !math.is_nan(v.y) && !math.is_inf(v.y) &&
	       !math.is_nan(v.z) && !math.is_inf(v.z)
}

@(private="file")
nature_safe_norm :: proc(v, fallback: Vec3) -> Vec3 {
	if !nature_finite3(v) {
		return fallback
	}
	d2 := mesh_dot(v, v)
	if d2 < 1e-12 || math.is_nan(d2) || math.is_inf(d2) {
		return fallback
	}
	return v / math.sqrt(d2)
}

// Indexed oriented triangle helper: validates finite positions & non-degenerate cross,
// swaps b/c if opposing expected_n, and optionally accumulates oriented area normal into verts.
@(private="file")
nature_push_indexed_tri :: proc(m: ^Mesh_Data, ia, ib, ic: u32, expected_n: Vec3, accum_normals := false) -> bool {
	if ia == ib || ib == ic || ia == ic {
		return false
	}
	nv := u32(len(m.verts))
	if ia >= nv || ib >= nv || ic >= nv {
		return false
	}
	pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
	if !nature_finite3(pa) || !nature_finite3(pb) || !nature_finite3(pc) {
		return false
	}
	cr := vec3_cross(pb - pa, pc - pa)
	d2 := mesh_dot(cr, cr)
	if d2 <= 1e-16 || math.is_nan(d2) || math.is_inf(d2) {
		return false
	}
	if mesh_dot(cr, expected_n) >= 0 {
		append(&m.indices, ia, ib, ic)
		if accum_normals {
			m.verts[ia].normal += cr
			m.verts[ib].normal += cr
			m.verts[ic].normal += cr
		}
	} else {
		append(&m.indices, ia, ic, ib)
		if accum_normals {
			m.verts[ia].normal -= cr
			m.verts[ib].normal -= cr
			m.verts[ic].normal -= cr
		}
	}
	return true
}

// Degenerate-safe oriented triangle emitter: rejects collapsed faces and guarantees outward winding.
@(private="file")
nature_emit_tri :: proc(m: ^Mesh_Data, a, b, c, expected_n: Vec3, col: Vec4, uv_a := Vec2{0, 0}, uv_b := Vec2{0, 0}, uv_c := Vec2{0, 0}) {
	cr := vec3_cross(b - a, c - a)
	d2 := mesh_dot(cr, cr)
	if d2 < 1e-14 || math.is_nan(d2) {
		return
	}
	n := cr / math.sqrt(d2)
	base := u32(len(m.verts))
	if mesh_dot(n, expected_n) >= 0 {
		append(&m.verts, Vertex3D{a, n, col, uv_a}, Vertex3D{b, n, col, uv_b}, Vertex3D{c, n, col, uv_c})
	} else {
		n = -n
		append(&m.verts, Vertex3D{a, n, col, uv_a}, Vertex3D{c, n, col, uv_c}, Vertex3D{b, n, col, uv_b})
	}
	append(&m.indices, base, base + 1, base + 2)
}

// Degenerate-safe smooth-normal triangle emitter with outward winding guarantee.
@(private="file")
nature_emit_tri_smooth :: proc(
	m: ^Mesh_Data,
	a, b, c, na, nb, nc: Vec3,
	ca, cb, cc: Vec4,
	uv_a := Vec2{0, 0}, uv_b := Vec2{0, 0}, uv_c := Vec2{0, 0},
) {
	cr := vec3_cross(b - a, c - a)
	d2 := mesh_dot(cr, cr)
	if d2 < 1e-14 || math.is_nan(d2) {
		return
	}
	avg_n := na + nb + nc
	base := u32(len(m.verts))
	if mesh_dot(cr, avg_n) >= 0 {
		append(&m.verts, Vertex3D{a, na, ca, uv_a}, Vertex3D{b, nb, cb, uv_b}, Vertex3D{c, nc, cc, uv_c})
	} else {
		append(&m.verts, Vertex3D{a, na, ca, uv_a}, Vertex3D{c, nc, cc, uv_c}, Vertex3D{b, nb, cb, uv_b})
	}
	append(&m.indices, base, base + 1, base + 2)
}

// Pass-5 Singularity (Recipe 077): bounded vector step preventing runaway twig/needle/vine/grass extensions.
@(private="file")
s4_bounded_delta :: proc(d: Vec3, max_len: f32) -> (res: Vec3, ok: bool) {
	if !nature_finite3(d) || math.is_nan(max_len) || math.is_inf(max_len) || max_len <= 0.0 {
		return {0, 0, 0}, false
	}
	d2 := mesh_dot(d, d)
	if math.is_nan(d2) || math.is_inf(d2) || d2 < 1e-12 {
		return {0, 0, 0}, false
	}
	l := math.sqrt(d2)
	scale := min(f32(1.0), max_len / l)
	return d * scale, true
}

// Pass-5 Singularity (Recipe 077): reject ultra-sliver / near-collinear triangles (aspect ratio guard).
@(private="file")
s4_tri_aspect_ok :: proc(a, b, c: Vec3) -> bool {
	if !nature_finite3(a) || !nature_finite3(b) || !nature_finite3(c) {
		return false
	}
	e0 := b - a
	e1 := c - a
	e2 := c - b
	cr := vec3_cross(e0, e1)
	a2 := mesh_dot(cr, cr)
	if math.is_nan(a2) || math.is_inf(a2) || a2 <= 1e-18 {
		return false
	}
	l2 := max(mesh_dot(e0, e0), max(mesh_dot(e1, e1), mesh_dot(e2, e2)))
	if math.is_nan(l2) || math.is_inf(l2) || a2 * 4096.0 < l2 * l2 {
		return false
	}
	return true
}

// Pass-5 Singularity (Recipe 096): shared world-space Sichuan mineral rock harmony pigment (RGB only, MAT_ROCK).
// kind: 0 = limestone, 1 = granite, 2 = wet gorge slate.
@(private="file")
s4_mineral_pigment :: proc(p, normal: Vec3, cavity, wet, scale: f32, kind: int) -> Vec4 {
	n := nature_safe_norm(normal, {0, 1, 0})
	q := p * scale
	a := karst_noise_1d(0.73 * q.x + 0.41 * q.z + 0.19 * q.y, 96031)
	b := karst_noise_1d(1.37 * q.z - 0.82 * q.x + 0.57 * q.y, 96053)
	c := karst_noise_1d(4.71 * q.y + 1.21 * q.x - 0.87 * q.z + 1.8 * a, 96079)
	d := karst_noise_1d(13.7 * q.x + 9.3 * q.z - 6.1 * q.y, 96101)
	sun := karst_smooth(-0.35, 0.92, mesh_dot(n, Vec3{-0.48, 0.80, 0.36}))
	up := karst_smooth(0.12, 0.91, n.y)
	occ := clamp(cavity + 0.18 * (1.0 - c), f32(0.0), f32(1.0))
	base := Vec3{0.485, 0.478, 0.431}
	if kind == 1 {
		base = {0.413, 0.421, 0.410}
	} else if kind == 2 {
		base = {0.337, 0.367, 0.389}
	}
	rgb := base * (0.91 + 0.10 * a + 0.055 * c + 0.035 * d)
	rgb = lerp_vec3(rgb, {0.619, 0.560, 0.451}, sun * (0.24 + 0.19 * up) * (1.0 - occ))
	rgb = lerp_vec3(rgb, {0.213, 0.264, 0.308}, 0.74 * occ)
	patch := karst_smooth(0.62, 0.86, 0.43 * a + 0.37 * b + 0.20 * d)
	rgb = lerp_vec3(rgb, {0.365, 0.405, 0.306}, 0.29 * patch * up * (1.0 - occ))
	rgb = lerp_vec3(rgb, {0.218, 0.273, 0.292}, 0.34 * clamp(wet, f32(0.0), f32(1.0)))
	return {clamp(rgb.x, f32(0.04), f32(0.96)), clamp(rgb.y, f32(0.04), f32(0.96)), clamp(rgb.z, f32(0.04), f32(0.96)), MAT_ROCK}
}

// Pass-5 Singularity (Recipe 097): unified exclusion check for newly placed hillside nature footprints
// (tea terraces, rhododendrons/azaleas, fallen logs, stone walls, talus stones).
@(private="file")
s4_new_nature_aabb_blocked :: proc(
	mx, mz, hx, hz, b_cx, b_rz, b_yaw: f32,
	min_road_clear := f32(3.252),
	min_spring_r := f32(4.20),
	min_overlook_r := f32(5.65),
	min_river_clear := f32(6.60),
) -> bool {
	if math.is_nan(mx) || math.is_inf(mx) || math.is_nan(mz) || math.is_inf(mz) {
		return true
	}
	// Terrain outer margin
	if mx - hx < TERRAIN_MIN_X + 1.2 || mx + hx > TERRAIN_MAX_X - 1.2 ||
	   mz - hz < TERRAIN_MIN_Z + 1.2 || mz + hz > TERRAIN_MAX_Z - 1.2 {
		return true
	}
	// 1. Widened 3.25m Tea Horse Road corridor (full AABB derivative bound 0.3984)
	if abs(mx - road_center_x(mz)) <= min_road_clear + hx + 0.3984 * hz {
		return true
	}
	// 2. River channel corridor (derivative bound 1.6 * 0.09 = 0.144)
	if min_river_clear > 0.0 && abs(mz - river_center_z(mx)) <= min_river_clear + hz + 0.144 * hx {
		return true
	}
	// 3. Overlook plateau rectangle [2.15..10.25] x [-20.65..-13.35] & disk
	r_diag := math.sqrt(hx * hx + hz * hz)
	if mx + hx >= 2.15 && mx - hx <= 10.25 && mz + hz >= -20.65 && mz - hz <= -13.35 {
		return true
	}
	if dist_xz({mx, 0, mz}, OVERLOOK_POS) <= min_overlook_r + r_diag {
		return true
	}
	// 4. Mountain Spring basin, refill lane & spring_inkstone (-10.8, 14.8)
	if dist_xz({mx, 0, mz}, SPRING_POS) <= min_spring_r + r_diag {
		return true
	}
	if dist_xz({mx, 0, mz}, {-10.8, 0, 14.8}) <= 1.60 + r_diag {
		return true
	}
	// 5. Bridge footprint & approaches
	bl := rot_y({mx - b_cx, 0, mz - b_rz}, -b_yaw)
	pad_r := hx + hz
	if abs(bl.x) <= 5.2 + pad_r && abs(bl.z) <= 9.5 + pad_r {
		return true
	}
	// 6. Village square cobbles & buildings + Wild Tea Grove sanctuary + Overlook Pavilion + Northern Pass Gate
	if mz + hz >= 21.8 && mz - hz <= 40.2 && abs(mx) <= 13.8 + hx {
		return true
	}
	if in_rot_rect_xz(mx, mz, 14.1, 32.5, 4.10, 3.40, -0.18, 2.2 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, -13.9, 29.5, 3.60, 3.00, 0.22, 2.2 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, 12.0, 42.0, 3.20, 2.70, -0.45, 2.0 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, -11.0, 40.5, 3.00, 2.60, 0.35, 2.0 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, 16.5, 22.0, 2.90, 2.50, -0.65, 2.1 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, -3.6, 2.3, 2.25, 1.75, 0.0, 1.8 + pad_r) { return true }
	if in_rot_rect_xz(mx, mz, 0.0, -20.5, 2.20, 2.20, 0.28, 1.2 + pad_r) { return true }
	gz := NORTHERN_PASS_POS.z
	gx := road_center_x(gz)
	gyaw := math.atan2(road_center_x(gz + 0.5) - road_center_x(gz - 0.5), 1.0)
	if in_rot_rect_xz(mx, mz, gx, gz, 5.80, 2.00, gyaw, 1.0 + pad_r) { return true }
	if dist_xz({mx, 0, mz}, WILD_GROVE_MESH_POS) <= 4.10 + r_diag { return true }
	if dist_xz({mx, 0, mz}, {12.2, 0, -22.6}) <= 1.60 + r_diag { return true }
	return false
}

// Degeneracy-free indexed ellipsoid with single unique south/north poles & analytic outward normals.
@(private="file")
add_clean_ellipsoid :: proc(m: ^Mesh_Data, center, radii: Vec3, yaw: f32, rings, segs: int, col: Vec4) {
	if rings < 2 || segs < 3 {
		return
	}
	rx := max(radii.x, f32(0.002))
	ry := max(radii.y, f32(0.002))
	rz := max(radii.z, f32(0.002))

	bot_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + rot_y({0, -ry, 0}, yaw), {0, -1, 0}, col, {0.5, 0.0}})

	inner_start := u32(len(m.verts))
	n_inner := rings - 1
	for r in 1 ..< rings {
		phi := -math.PI * 0.5 + math.PI * f32(r) / f32(rings)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< segs {
			t := math.TAU * f32(s) / f32(segs)
			l := Vec3{math.cos(t) * cy, sy, math.sin(t) * cy}
			p := center + rot_y({l.x * rx, l.y * ry, l.z * rz}, yaw)
			n := nature_safe_norm(rot_y({l.x / rx, l.y / ry, l.z / rz}, yaw), {0, 1, 0})
			append(&m.verts, Vertex3D{p, n, col, {f32(s) / f32(segs), f32(r) / f32(rings)}})
		}
	}

	top_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + rot_y({0, ry, 0}, yaw), {0, 1, 0}, col, {0.5, 1.0}})

	st := u32(segs)
	// South pole fan (outward = -Y)
	for s in 0 ..< segs {
		sn := u32((s + 1) % segs)
		append(&m.indices, bot_idx, inner_start + u32(s), inner_start + sn)
	}
	// Interior latitude bands
	for r in 0 ..< n_inner - 1 {
		r0 := inner_start + u32(r) * st
		r1 := inner_start + u32(r + 1) * st
		for s in 0 ..< segs {
			sn := u32((s + 1) % segs)
			append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + sn, r0 + u32(s), r1 + sn, r0 + sn)
		}
	}
	// North pole fan (outward = +Y)
	last_r := inner_start + u32(n_inner - 1) * st
	for s in 0 ..< segs {
		sn := u32((s + 1) % segs)
		append(&m.indices, top_idx, last_r + sn, last_r + u32(s))
	}
}

// PR #11 protection: compute max safe horizontal reach for a buttress root radiating from `base` along `dir`
// so NO root ever intrudes onto the widened 3.25m flat Tea Horse Road, Overlook flagstones, or Weiqi table!
@(private="file")
nature_root_safe_reach :: proc(base, dir: Vec3, desired_len: f32) -> f32 {
	if !nature_finite3(base) || !nature_finite3(dir) || math.is_nan(desired_len) || math.is_inf(desired_len) || desired_len <= 0.0 {
		return 0.0
	}
	hd2 := dir.x * dir.x + dir.z * dir.z
	if hd2 < 1e-12 || math.is_nan(hd2) || math.is_inf(hd2) {
		return 0.0
	}
	inv_hd := 1.0 / math.sqrt(hd2)
	dx_n := dir.x * inv_hd
	dz_n := dir.z * inv_hd
	in_ov_base := base.x >= 2.2 && base.x <= 10.2 && base.z >= -20.6 && base.z <= -13.4
	d_road_base := abs(base.x - road_center_x(base.z))
	// If this pre-existing tree already sits close to the Tea Horse Road, never extend roots toward the road!
	if d_road_base < 3.40 {
		px1 := base.x + dx_n * 0.40
		pz1 := base.z + dz_n * 0.40
		if abs(px1 - road_center_x(pz1)) <= d_road_base + 0.12 {
			return 0.0
		}
	}
	max_r := desired_len
	STEPS :: 64
	ds := desired_len / f32(STEPS)
	road_pad := 0.5 * ds * (abs(dx_n) + 0.3984 * abs(dz_n)) + 0.002
	half_step := 0.5 * ds
	for i in 0 ..< STEPS {
		d := (f32(i) + 0.5) * ds
		px := base.x + dx_n * d
		pz := base.z + dz_n * d
		// 1. Keep widened 3.25m Tea Horse Road completely unobstructed (interval derivative bound)
		if abs(px - road_center_x(pz)) <= 3.25 + road_pad {
			max_r = min(max_r, max(f32(i) * ds - 0.18, f32(0.0)))
			break
		}
		// 2. Keep Overlook terrace flagstones, perimeter balustrade rails & Weiqi table clear
		if in_ov_base {
			if pz <= -19.70 + half_step || pz >= -14.30 - half_step || px >= 8.80 - half_step {
				max_r = min(max_r, max(f32(i) * ds - 0.30, f32(0.0)))
				break
			}
			if px < 7.65 + half_step && pz > -18.95 - half_step {
				max_r = min(max_r, max(f32(i) * ds - 0.14, f32(0.0)))
				break
			}
			if dist_xz({px, 0, pz}, OVERLOOK_POS) < 3.05 + half_step {
				max_r = min(max_r, max(f32(i) * ds - 0.14, f32(0.0)))
				break
			}
		} else {
			if (px >= 2.15 - half_step && px <= 10.25 + half_step && pz >= -20.65 - half_step && pz <= -13.35 + half_step) || dist_xz({px, 0, pz}, OVERLOOK_POS) < 4.55 + half_step {
				max_r = min(max_r, max(f32(i) * ds - 0.16, f32(0.0)))
				break
			}
		}
		// 3. Keep Mountain Spring refill flagstone & full 2.45m refill disk clear
		if dist_xz({px, 0, pz}, SPRING_POS) < 2.45 + half_step {
			max_r = min(max_r, max(f32(i) * ds - 0.16, f32(0.0)))
			break
		}
	}
	return max_r
}

// PR #11 full-triangle XZ clearance audit for buttress roots (Recipe 097 + 098):
// unconditional full-triangle Tea Horse Road clearance (derivative bound 0.3984),
// Overlook terrace / Weiqi table / stools / stele, and full 2.45m Mountain Spring refill disk.
@(private="file")
nature_root_tri_blocked :: proc(pa, pb, pc, base: Vec3, d_road_base: f32, in_ov_base: bool) -> bool {
	_ = base
	_ = d_road_base
	if !nature_finite3(pa) || !nature_finite3(pb) || !nature_finite3(pc) {
		return true
	}
	min_x := min(pa.x, min(pb.x, pc.x))
	max_x := max(pa.x, max(pb.x, pc.x))
	min_z := min(pa.z, min(pb.z, pc.z))
	max_z := max(pa.z, max(pb.z, pc.z))
	mx := 0.5 * (min_x + max_x)
	mz := 0.5 * (min_z + max_z)
	hx := 0.5 * (max_x - min_x)
	hz := 0.5 * (max_z - min_z)

	// 1. Unconditional full-triangle Tea Horse Road clearance (road derivative bound = 5.2*0.068 + 1.4*0.032 = 0.3984)
	road_dist := abs(mx - road_center_x(mz))
	if road_dist <= 3.252 + hx + 0.3984 * hz {
		return true
	}

	// 2. Overlook terrace, balustrade rails, Weiqi table, stools & stele
	if in_ov_base {
		if min_z <= -19.70 || max_z >= -14.30 || max_x >= 8.80 {
			return true
		}
		if min_x < 7.65 && max_z > -18.95 {
			return true
		}
		// Weiqi table & stools AABB clearance
		if abs(mx - 6.60) <= 0.62 + hx && abs(mz - (-16.20)) <= 0.62 + hz {
			return true
		}
		for st_c in ([2][2]f32{{5.72, -16.04}, {7.48, -16.36}}) {
			if abs(mx - st_c[0]) <= 0.24 + hx && abs(mz - st_c[1]) <= 0.24 + hz {
				return true
			}
		}
		// Overlook stele at (8.0, -17.5), yaw -0.35
		st_p := rot_y({mx - 8.0, 0, mz + 17.5}, 0.35)
		st_r := hx + hz
		if abs(st_p.x) <= 0.50 + st_r && abs(st_p.z) <= 0.33 + st_r {
			return true
		}
	} else {
		if max_x >= 2.15 && min_x <= 10.25 && max_z >= -20.65 && min_z <= -13.35 {
			return true
		}
		if dist_xz({mx, 0, mz}, OVERLOOK_POS) <= 4.55 + math.sqrt(hx * hx + hz * hz) {
			return true
		}
	}

	// 3. Full Mountain Spring basin + 2.45m refill disk (2.45^2 = 6.0025)
	sdx := max(abs(mx - SPRING_POS.x) - hx, f32(0.0))
	sdz := max(abs(mz - SPRING_POS.z) - hz, f32(0.0))
	if sdx * sdx + sdz * sdz <= 6.0025 {
		return true
	}
	return false
}

// Sculpted multi-bed stratified Sichuan limestone slab (flat-faceted geological planes with optional moss cap).
@(private="file")
add_stratified_slab :: proc(
	m: ^Mesh_Data,
	bot_center: Vec3,
	rx, rz, height, yaw: f32,
	seed: u32,
	segs: int,
	col_body, col_bevel: Vec4,
) {
	if height < 0.02 || rx < 0.03 || rz < 0.03 || segs < 5 {
		return
	}
	prof := [5][2]f32{
		{0.00, 0.84},
		{0.14, 0.99},
		{0.76, 1.00},
		{0.93, 0.93},
		{1.00, 0.78},
	}
	n_s := clamp(segs, 5, 16)
	rings: [5][16]Vec3
	for j in 0 ..< n_s {
		a := math.TAU * f32(j) / f32(n_s)
		q := 0.89 + 0.14 * hash_u32(seed + u32(j) * 31)
		ca, sa := math.cos(a), math.sin(a)
		for k in 0 ..< 5 {
			d_loc := rot_y({rx * q * prof[k][1] * ca, 0, rz * q * prof[k][1] * sa}, yaw)
			bed_tilt := 0.032 * d_loc.x - 0.018 * d_loc.z
			rings[k][j] = bot_center + d_loc + Vec3{0, height * prof[k][0] + bed_tilt, 0}
		}
	}
	mid_c := bot_center + Vec3{0, height * 0.5, 0}
	for k in 0 ..< 4 {
		c_col := (k == 0) ? col_bevel : ((k == 3) ? Vec4{min(col_body.x * 1.07, 0.98), min(col_body.y * 1.07, 0.98), min(col_body.z * 1.07, 0.98), col_body.w} : col_body)
		for j in 0 ..< n_s {
			jn := (j + 1) % n_s
			a := rings[k][j]
			b := rings[k + 1][j]
			c := rings[k + 1][jn]
			d := rings[k][jn]
			out_ref := ((a + b + c + d) * 0.25) - mid_c
			nature_emit_tri(m, a, b, c, out_ref, c_col)
			nature_emit_tri(m, a, c, d, out_ref, c_col)
		}
	}
	// Flat weathered top cap (+Y)
	top_c := bot_center + Vec3{0, height + 0.008, 0}
	top_col := Vec4{min(col_body.x * 1.09, 0.98), min(col_body.y * 1.09, 0.98), min(col_body.z * 1.09, 0.98), col_body.w}
	for j in 0 ..< n_s {
		jn := (j + 1) % n_s
		nature_emit_tri(m, top_c, rings[4][jn], rings[4][j], {0, 1, 0}, top_col)
	}
	// Bottom cap (-Y)
	bot_c := bot_center + Vec3{0, -0.004, 0}
	for j in 0 ..< n_s {
		jn := (j + 1) % n_s
		nature_emit_tri(m, bot_c, rings[0][j], rings[0][jn], {0, -1, 0}, col_bevel)
	}
}

// Shared sculpted arched botanical blade (smooth analytic arch normals, optional serrated silhouette notches).
// Uses a shared indexed strip (2*(steps+1) verts) and auto-verifies upward winding matching `n`.
@(private="file")
add_botanic_blade :: proc(m: ^Mesh_Data, p, d, w, n: Vec3, l, h, b: f32, c: Vec4, steps: int, notch: bool) {
	st := max(steps, 2)
	base := u32(len(m.verts))
	flip := mesh_dot(vec3_cross(d, w), n) < 0
	for i in 0 ..= st {
		t := f32(i) / f32(st)
		k := math.sin(math.PI * t)
		e := h * (0.025 + 0.975 * k) * (notch && (i % 3 == 2) ? f32(0.68) : f32(1.0))
		q := p + d * (l * t) + n * (b * t * (1.65 - 1.50 * t))
		u := nature_safe_norm(n * l - d * (b * (1.65 - 3.0 * t)), n)
		append(&m.verts, Vertex3D{q - w * e, u, c, {0, t}}, Vertex3D{q + w * e, u, c, {1, t}})
	}
	for i in 0 ..< st {
		a := base + u32(i * 2)
		if !flip {
			append(&m.indices, a, a + 2, a + 3, a, a + 3, a + 1)
		} else {
			append(&m.indices, a, a + 3, a + 2, a, a + 1, a + 3)
		}
	}
}

// Sculpted arched mossy woodland fern rosette (9-11 tapering serrated-pinna fronds radiating from damp ground/rock)
// with optional curled young fiddlehead crozier shoots rising organically from the center!
// Pass-4 Zenith (Recipe 087): spring_detail=true upgrades croziers to tightly spiraled 80x10 sweeps (~1.625 turns)!
@(private="file")
add_fern_rosette :: proc(
	m: ^Mesh_Data,
	root: Vec3,
	scale, yaw: f32,
	seed: u32,
	pinnae_pairs := 7,
	croziers := false,
	spring_detail := false,
) {
	s := clamp(scale, f32(0.30), f32(1.80))
	up := Vec3{0, 1, 0}
	frond_n := 9 + int(seed % 3) // 9, 10, or 11 lush arching fronds
	pairs := clamp(pinnae_pairs, 5, 7)

	crown_dk := Vec4{0.105, 0.168, 0.072, MAT_MATTE}
	rach_lo  := Vec4{0.220, 0.355, 0.120, MAT_MATTE}
	rach_hi  := Vec4{0.425, 0.560, 0.195, MAT_MATTE}
	leaf_dk  := Vec4{0.098, 0.255, 0.105, MAT_MATTE}
	leaf_md  := Vec4{0.185, 0.390, 0.145, MAT_MATTE}
	leaf_lt  := Vec4{0.335, 0.525, 0.185, MAT_MATTE}

	// Grounded mossy rhizome crown tuft (smooth 6x12 ellipsoid)
	add_clean_ellipsoid(m, root + Vec3{0, 0.025 * s, 0}, {0.078 * s, 0.052 * s, 0.078 * s}, yaw, 6, 12, crown_dk)

	// Double curled tapered fern fiddlehead crozier shoots rising from the crown heart (Recipe 090 + Zenith 087)
	if croziers {
		for j in 0 ..< 2 {
			f := f32(j)
			a := yaw + 0.42 + 2.68 * f + 0.31 * hash_u32(seed + u32(901 + j))
			D := Vec3{math.cos(a), 0, math.sin(a)}
			B := vec3_cross(up, D)
			H := 0.354 - 0.082 * f + 0.018 * hash_u32(seed + u32(917 + j))
			P := root + (D * 0.014 + up * 0.038) * s

			n_seg := spring_detail ? 96 : 48
			n_rad := spring_detail ? 12 : 8
			base_v := u32(len(m.verts))
			c0, c_end, t0, t_end: Vec3
			col0, col_end: Vec4
			for i in 0 ..= n_seg {
				u: f32
				v: f32
				q: f32
				rho: f32
				slope_r: f32
				r_init: f32
				radius: f32
				tip_col: Vec4
				if spring_detail {
					u = f32(min(i, 12)) / 12.0
					v = f32(max(i - 12, 0)) / 84.0
					q = 11.780972 * v
					r_init = 0.050
					slope_r = 0.00325
					rho = r_init - slope_r * q
					radius = s * (0.0075 - 0.0017 * u - 0.0029 * v)
					tip_col = Vec4{0.646, 0.769, 0.293, MAT_MATTE}
				} else {
					u = f32(min(i, 8)) / 8.0
					v = f32(max(i - 8, 0)) / 40.0
					q = 8.6393798 * v
					r_init = 0.047
					slope_r = 0.0036
					rho = r_init - slope_r * q
					radius = s * (0.0072 - 0.0016 * u - 0.0022 * v)
					tip_col = Vec4{0.535, 0.650, 0.245, MAT_MATTE}
				}
				C := math.cos(q)
				S := math.sin(q)
				X := r_init - rho * C - slope_r * S
				Y := rho * S + slope_r * (1.0 - C)
				center := P + (D * X + up * (H * u + Y)) * s
				T := nature_safe_norm(D * S + up * C, up)
				E := D * C - up * S
				col := mix_vec4(rach_lo, rach_hi, 0.24 + 0.54 * u + 0.22 * v)
				col = mix_vec4(col, tip_col, v * v)
				col.w = MAT_MATTE
				if i == 0 {
					c0, t0, col0 = center, T, col
				} else if i == n_seg {
					c_end, t_end, col_end = center, T, col
				}
				for k in 0 ..< n_rad {
					b_ang := math.TAU * f32(k) / f32(n_rad)
					N := E * math.cos(b_ang) + B * math.sin(b_ang)
					pos := center + N * radius
					nrm := nature_safe_norm(N, E)
					append(&m.verts, Vertex3D{pos, nrm, col, {f32(k) / f32(n_rad), (u + v) * 0.5}})
				}
			}
			st := u32(n_rad)
			for i in 0 ..< n_seg {
				for k in 0 ..< n_rad {
					kn := (k + 1) % n_rad
					A := base_v + u32(i) * st + u32(k)
					L := base_v + u32(i) * st + u32(kn)
					J := A + st
					K := L + st
					exp_n := m.verts[A].normal + m.verts[L].normal + m.verts[J].normal + m.verts[K].normal
					nature_push_indexed_tri(m, A, L, K, exp_n)
					nature_push_indexed_tri(m, A, K, J, exp_n)
				}
			}
			// Hard bottom cap (-T0) & distal spiral tip cap (+T_end)
			bot_c := u32(len(m.verts))
			append(&m.verts, Vertex3D{c0, -t0, col0, {0.5, 0.0}})
			bot_rim := u32(len(m.verts))
			for k in 0 ..< n_rad {
				append(&m.verts, Vertex3D{m.verts[base_v + u32(k)].pos, -t0, col0, {f32(k) / f32(n_rad), 0.0}})
			}
			for k in 0 ..< n_rad {
				kn := u32((k + 1) % n_rad)
				nature_push_indexed_tri(m, bot_c, bot_rim + kn, bot_rim + u32(k), -t0)
			}
			top_c := u32(len(m.verts))
			append(&m.verts, Vertex3D{c_end, t_end, col_end, {0.5, 1.0}})
			top_rim := u32(len(m.verts))
			last_r := base_v + u32(n_seg) * st
			for k in 0 ..< n_rad {
				append(&m.verts, Vertex3D{m.verts[last_r + u32(k)].pos, t_end, col_end, {f32(k) / f32(n_rad), 1.0}})
			}
			for k in 0 ..< n_rad {
				kn := u32((k + 1) % n_rad)
				nature_push_indexed_tri(m, top_c, top_rim + u32(k), top_rim + kn, t_end)
			}
		}
	}

	for fi in 0 ..< frond_n {
		fk := seed + u32(fi * 83 + 17)
		a := yaw + math.TAU * f32(fi) / f32(frond_n) + (hash_u32(fk) - 0.5) * 0.26
		d := Vec3{math.cos(a), 0, math.sin(a)}
		b_lat := Vec3{-d.z, 0, d.x}
		flen := (0.36 + 0.18 * hash_u32(fk + 1)) * s
		fht  := (0.24 + 0.11 * hash_u32(fk + 2)) * s
		sway := (hash_u32(fk + 3) - 0.5) * 0.07 * s

		eval_spine :: proc(root, d, b_lat: Vec3, flen, fht, sway, s, t: f32) -> Vec3 {
			return root + d * (0.022 * s + flen * t) + Vec3{0, 0.040 * s + fht * (3.25 * t - 2.70 * t * t), 0} + b_lat * (sway * t * t)
		}
		eval_tang :: proc(d, b_lat: Vec3, flen, fht, sway, t: f32) -> Vec3 {
			return nature_safe_norm(d * flen + Vec3{0, fht * (3.25 - 5.40 * t), 0} + b_lat * (2.0 * sway * t), d)
		}

		// Slender arching central rachis ribbon (16 smooth segments)
		R_SEGS :: 16
		prev_l, prev_r: Vec3
		for ri in 0 ..= R_SEGS {
			t := f32(ri) / f32(R_SEGS)
			pt := eval_spine(root, d, b_lat, flen, fht, sway, s, t)
			tang := eval_tang(d, b_lat, flen, fht, sway, t)
			side := nature_safe_norm(vec3_cross(up, tang), b_lat)
			hw := (0.011 - 0.0085 * t) * s
			pl := pt - side * hw
			pr := pt + side * hw
			if ri > 0 {
				c_mid := mix_vec4(rach_lo, rach_hi, t)
				c_mid.w = MAT_MATTE
				n_up := nature_safe_norm(vec3_cross(tang, side), up)
				nature_emit_tri(m, prev_l, pl, pr, n_up, c_mid)
				nature_emit_tri(m, prev_l, pr, prev_r, n_up, c_mid)
			}
			prev_l, prev_r = pl, pr
		}

		// Bilateral serrated arching pinnae blades along the rachis
		for pi in 0 ..< pairs {
			q := f32(pi) / f32(max(pairs - 1, 1))
			t_base := clamp(f32(3 + 2 * pi) / 18.0, f32(0.14), f32(0.90))
			env := math.sin(math.PI * clamp(0.14 + 0.78 * q, 0.05, 0.96)) * (1.0 - 0.42 * q)
			plen := flen * (0.075 + 0.135 * env)
			phw  := flen * 0.025 * (1.0 - 0.46 * q)

			for side_sgn in ([2]f32{-1.0, 1.0}) {
				t_p := clamp(t_base + side_sgn * 0.012, f32(0.10), f32(0.94))
				anchor := eval_spine(root, d, b_lat, flen, fht, sway, s, t_p)
				tang := eval_tang(d, b_lat, flen, fht, sway, t_p)
				u_up := nature_safe_norm(vec3_cross(b_lat, tang), up)
				w_ax := nature_safe_norm(vec3_cross(tang, u_up), b_lat)

				leaf_dir := nature_safe_norm(w_ax * side_sgn + tang * 0.40 + u_up * 0.16, w_ax * side_sgn)
				leaf_wid := nature_safe_norm(vec3_cross(u_up, leaf_dir), tang)
				leaf_up  := nature_safe_norm(vec3_cross(leaf_dir, leaf_wid), u_up)

				p_col := mix_vec4(leaf_dk, leaf_lt, 0.25 + 0.60 * q)
				p_col.w = MAT_MATTE
				add_botanic_blade(m, anchor, leaf_dir, leaf_wid, leaf_up, plen, phw, plen * 0.24, p_col, 7, true)
			}
		}

		// Graceful terminal apex pinna leaflet
		t_end := f32(0.92)
		a_end := eval_spine(root, d, b_lat, flen, fht, sway, s, t_end)
		tang_e := eval_tang(d, b_lat, flen, fht, sway, t_end)
		u_e := nature_safe_norm(vec3_cross(b_lat, tang_e), up)
		w_e := nature_safe_norm(vec3_cross(tang_e, u_e), b_lat)
		add_botanic_blade(m, a_end, tang_e, w_e, u_e, 0.105 * s, 0.016 * s, 0.024 * s, mix_vec4(leaf_md, leaf_lt, 0.65), 5, true)
	}
}

// Wild Sichuan mountain orchid (Chunlan - Pass-4 Zenith Recipe 087):
// 9 sculpted 32x6 curved sword-shaped jade leaves with brightened central keels,
// graceful 24-segment arched flower scape, 4 slender pedicels & 4 jewel-like 5-petal
// ivory-cream blossoms (20x6 petals each) with crimson-velvet lips, gold pollen & 5 gold throat freckles!
@(private="file")
add_wild_orchid :: proc(m: ^Mesh_Data, p: Vec3, scale, yaw: f32) {
	s := clamp(scale, f32(0.40), f32(1.50))
	U := Vec3{0, 1, 0}
	F := nature_safe_norm(Vec3{2.8, 1.25, 2.6}, {1, 0, 0})
	R := nature_safe_norm(vec3_cross(U, F), {0, 0, 1})
	V := vec3_cross(F, R)
	green_scape := Vec4{0.185, 0.375, 0.150, MAT_MATTE}

	// Grounded dark root tuft
	add_clean_ellipsoid(m, p + Vec3{0, 0.014 * s, 0}, {0.036 * s, 0.022 * s, 0.036 * s}, yaw, 4, 8, {0.11, 0.20, 0.09, MAT_MATTE})

	// 9 indexed curved glossy-jade sword blades (32 longitudinal x 6 transverse cells each)
	for i in 0 ..< 9 {
		a := yaw + math.TAU * f32(i) / 9.0 + 0.18 * math.sin(2.1 * f32(i))
		D := Vec3{math.cos(a), 0, math.sin(a)}
		W := vec3_cross(U, D)
		L := 0.190 + 0.013 * f32(i)
		H := 0.365 + 0.032 * math.cos(2.3 * f32(i))

		b_base := u32(len(m.verts))
		ref_ns: [33]Vec3
		for k in 0 ..= 32 {
			t := f32(k) / 32.0
			B := 0.019 * (0.065 + 0.935 * math.sin(math.PI * t))
			C := D * (L * t) + U * (0.012 + H * t * (1.78 - 1.56 * t))
			N := nature_safe_norm(U * L - D * (H * (1.78 - 3.12 * t)), U)
			ref_ns[k] = N
			rgb_base := lerp_vec3({0.052, 0.201, 0.103}, {0.226, 0.557, 0.294}, t)
			for h in 0 ..= 6 {
				q := f32(h - 3) / 3.0
				pos := p + s * (C + W * (q * B) + N * (B * (0.24 * (1.0 - q * q) + 0.075 * (1.0 - abs(q)))))
				rgb := rgb_base
				if h == 3 {
					rgb += Vec3{0.067, 0.092, 0.035}
				}
				col := Vec4{min(rgb.x, 0.98), min(rgb.y, 0.98), min(rgb.z, 0.98), MAT_MATTE}
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, col, {(q + 1.0) * 0.5, t}})
			}
		}
		for k in 0 ..< 32 {
			ref_n := nature_safe_norm(ref_ns[k] + ref_ns[k + 1], U)
			for h in 0 ..< 6 {
				ia := b_base + u32(k * 7 + h)
				nature_push_indexed_tri(m, ia, ia + 7, ia + 8, ref_n, true)
				nature_push_indexed_tri(m, ia, ia + 8, ia + 1, ref_n, true)
			}
		}
		for k in 0 ..= 32 {
			for h in 0 ..= 6 {
				vi := int(b_base) + k * 7 + h
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, ref_ns[k])
			}
		}
	}

	// Graceful arching 32-segment 10-sided flower scape (height 0.642, Recipe 086)
	pts: [33]Vec3
	rr:  [33]f32
	lean_d := rot_y({1, 0, 0}, yaw + 0.35)
	for i in 0 ..= 32 {
		t := f32(i) / 32.0
		pts[i] = p + s * (lean_d * (0.109 * t * t) + R * (0.042 * t * t * t) + U * (0.642 * t - 0.087 * t * t))
		rr[i] = s * (0.0055 - 0.0029 * t)
	}
	add_tube_path(m, pts[:], rr[:], 10, green_scape)

	// 5 prominent jewel-like 5-petal ivory-cream mountain orchid blossoms with crimson lips, gold pollen & 7 freckles (Recipe 086)
	lat_offs := [5]f32{-0.062, 0.064, -0.058, 0.053, -0.039}
	pet_lens := [5]f32{0.057, 0.051, 0.047, 0.047, 0.051}
	ped_col  := Vec4{0.207, 0.409, 0.179, MAT_MATTE}

	for j in 0 ..< 5 {
		A := pts[12 + 5 * j]
		B := A + s * (R * lat_offs[j] + F * (0.029 + 0.003 * f32(j)) + U * (0.012 + 0.002 * f32(j)))

		// Slender 2-ring x 8-side pedicel tube connecting scape A -> blossom heart B
		d_ab := B - A
		len_ab := max(math.sqrt(mesh_dot(d_ab, d_ab)), f32(1e-4))
		T := d_ab / len_ab
		X := nature_safe_norm(vec3_cross(U, T), R)
		Y := vec3_cross(T, X)
		ped_base := u32(len(m.verts))
		ped_r := [2]f32{s * 0.0035, s * 0.0027}
		ped_c := [2]Vec3{A, B}
		for ri in 0 ..< 2 {
			for k in 0 ..< 8 {
				ang := math.TAU * f32(k) / 8.0
				rad_v := X * math.cos(ang) + Y * math.sin(ang)
				nrm := nature_safe_norm(rad_v + T * (0.0008 * s / len_ab), rad_v)
				append(&m.verts, Vertex3D{ped_c[ri] + rad_v * ped_r[ri], nrm, ped_col, {f32(k) / 8.0, f32(ri)}})
			}
		}
		for k in 0 ..< 8 {
			kn := u32((k + 1) % 8)
			ia := ped_base + u32(k)
			ib := ped_base + kn
			ic := ped_base + 8 + kn
			id := ped_base + 8 + u32(k)
			exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
			nature_push_indexed_tri(m, ia, ib, ic, exp_n)
			nature_push_indexed_tri(m, ia, ic, id, exp_n)
		}

		// 5 sculpted curved ivory-cream petals (28 x 8 indexed cells each, stride 9) facing camera F
		for i in 0 ..< 5 {
			a := math.TAU * f32(i) / 5.0 + 0.14 * math.sin(yaw + 1.7 * f32(j))
			D := V * math.cos(a) + R * math.sin(a)
			W := vec3_cross(F, D)
			L := pet_lens[i] * (1.0 - 0.035 * f32(j))

			p_base := u32(len(m.verts))
			for k in 0 ..= 28 {
				t := f32(k) / 28.0
				Z_s := math.sin(math.PI * t)
				E := 0.020 * (0.09 + 0.91 * Z_s) * (0.78 + 0.40 * t)
				rgb_row := lerp_vec3({0.958, 0.753, 0.387}, {0.998, 0.981, 0.896}, min(f32(1.0), 2.6 * t))
				for h in 0 ..= 8 {
					q := f32(h - 4) / 4.0
					pos := B + s * (D * (L * t) + W * (E * q) + F * (0.006 + 0.014 * t * t + 0.005 * q * q * Z_s - 0.0035 * Z_s + 0.0007 * Z_s * math.cos(3.0 * math.PI * q)))
					rgb := (h == 0 || h == 8) ? (rgb_row * 0.963) : rgb_row
					col := Vec4{min(rgb.x, 1.0), min(rgb.y, 1.0), min(rgb.z, 1.0), MAT_MATTE}
					append(&m.verts, Vertex3D{pos, {0, 0, 0}, col, {(q + 1.0) * 0.5, t}})
				}
			}
			for k in 0 ..< 28 {
				for h in 0 ..< 8 {
					ia := p_base + u32(k * 9 + h)
					nature_push_indexed_tri(m, ia, ia + 9, ia + 10, F, true)
					nature_push_indexed_tri(m, ia, ia + 10, ia + 1, F, true)
				}
			}
			for k in 0 ..= 28 {
				for h in 0 ..= 8 {
					vi := int(p_base) + k * 9 + h
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, F)
				}
			}
		}

		// Vivid crimson-velvet orchid lip, warm golden pollen column & 7 inset crimson-gold throat freckles!
		add_clean_ellipsoid(m, B + s * (0.014 * F - 0.009 * V), Vec3{0.012, 0.009, 0.010} * s, yaw, 6, 8, {0.735, 0.075, 0.113, MAT_MATTE})
		add_clean_ellipsoid(m, B + s * (0.022 * F - 0.003 * V), Vec3{0.0065, 0.0055, 0.0065} * s, yaw, 6, 8, {1.0, 0.696, 0.142, MAT_MATTE})
		for ni in -3 ..= 3 {
			nf := f32(ni)
			f_cen := B + s * (R * (0.0026 * nf) - V * (0.013 - 0.00034 * nf * nf) + F * (0.0225 - 0.00029 * nf * nf))
			f_col := ((ni & 1) == 0) ? Vec4{1.000, 0.741, 0.184, MAT_MATTE} : Vec4{0.941, 0.362, 0.076, MAT_MATTE}
			add_clean_ellipsoid(m, f_cen, Vec3{0.00115, 0.00110, 0.00125} * s, yaw, 4, 8, f_col)
		}
	}
}

// 4 organically varied, irregular hand-laid ancient polygonal limestone flagstones (Recipe 076)
// with chipped beveled edges, recessed dark mossy earth joints, 18 scattered wet river-gravel pebbles
// & 3 arched woodland fern rosettes with young fiddlehead croziers!
// (Replaces the legacy smooth turtle-shell dome ellipsoid at SPRING_POS.x + 1.68, SPRING_POS.z!)
add_spring_flagstones :: proc(m: ^Mesh_Data, p: Vec3) {
	Slab_Spec :: struct { dx, dz, sx, sz, yaw: f32, col: Vec4 }
	slabs := [3]Slab_Spec{
		{-0.03, -0.44, 0.76, 0.36, -0.14, {0.485, 0.505, 0.455, MAT_ROCK}},
		{ 0.03,  0.00, 0.88, 0.40,  0.06, {0.540, 0.548, 0.488, MAT_ROCK}},
		{-0.02,  0.44, 0.78, 0.36, -0.09, {0.505, 0.520, 0.468, MAT_ROCK}},
	}
	moss_pad_a := Vec4{0.155, 0.300, 0.135, MAT_MATTE}
	moss_pad_b := Vec4{0.220, 0.385, 0.165, MAT_MATTE}

	// Preserve exact 5-point parent grounding & top_y math
	parent_top: [3]f32
	parent_x:   [3]f32
	parent_z:   [3]f32
	for sb, k in slabs {
		x := p.x + sb.dx
		z := p.z + sb.dz
		hc := terrain_height(x, z)
		hx := sb.sx * 0.42
		hz := sb.sz * 0.42
		h_sum := hc
		for cx_s in ([2]f32{-1.0, 1.0}) {
			for cz_s in ([2]f32{-1.0, 1.0}) {
				off := rot_y({cx_s * hx, 0, cz_s * hz}, sb.yaw)
				h_sum += terrain_height(x + off.x, z + off.z)
			}
		}
		parent_x[k] = x
		parent_z[k] = z
		parent_top[k] = max(hc, h_sum / 5.0) + 0.046
	}

	// Four custom 16-sided irregular ancient limestone flagstones (parent 1 split diagonally into B & C)
	Child_Spec :: struct { parent: int, dx, dz, hx, hz: f32, col: Vec4 }
	children := [4]Child_Spec{
		{0,  0.000, 0.0, 0.380, 0.180, {0.485, 0.505, 0.455, MAT_ROCK}},
		{1, -0.181, 0.0, 0.259, 0.200, {0.540, 0.548, 0.488, MAT_ROCK}},
		{1,  0.270, 0.0, 0.170, 0.200, {0.507, 0.526, 0.470, MAT_ROCK}},
		{2,  0.000, 0.0, 0.390, 0.180, {0.505, 0.520, 0.468, MAT_ROCK}},
	}
	perim := [16][2]f32{
		{-0.76, -0.96}, {-0.28, -1.00}, { 0.29, -0.94}, { 0.78, -0.99},
		{ 0.96, -0.68}, { 1.00, -0.22}, { 0.94,  0.38}, { 0.83,  0.82},
		{ 0.53,  0.98}, { 0.12,  0.94}, {-0.39,  1.00}, {-0.79,  0.89},
		{-0.97,  0.61}, {-0.94,  0.14}, {-1.00, -0.36}, {-0.91, -0.73},
	}
	ring_def := [6][3]f32{
		{-0.240, 0.941, 0.720},
		{-0.218, 1.000, 0.810},
		{-0.027, 1.000, 0.910},
		{-0.013, 0.988, 0.975},
		{-0.004, 0.963, 1.035},
		{ 0.000, 0.935, 1.000},
	}

	for ch, ck in children {
		sb := slabs[ch.parent]
		px := parent_x[ch.parent]
		pz := parent_z[ch.parent]
		top_y := parent_top[ch.parent]
		stone_c := Vec3{px, top_y, pz} + rot_y({ch.dx, 0, ch.dz}, sb.yaw)

		rings: [6][16]Vec3
		for i in 0 ..< 16 {
			h := hash_u32(u32(76031 + 97 * ck + 13 * i))
			f := 0.965 + 0.035 * h
			u := ch.hx * perim[i][0] * f
			v := ch.hz * perim[i][1] * f
			if ck == 1 && u > 0 {
				u = min(u + 0.115 * v, ch.hx + 0.115 * v)
			} else if ck == 2 && u < 0 {
				u = max(u + 0.115 * v, -ch.hx + 0.115 * v)
			}
			for r in 0 ..< 6 {
				dy := ring_def[r][0]
				sc := ring_def[r][1]
				if r >= 3 && ((i + 3 * ck) % 7 == 2) {
					sc -= 0.024
				}
				rings[r][i] = Vec3{px, top_y, pz} + rot_y({ch.dx + u * sc, dy, ch.dz + v * sc}, sb.yaw)
			}
		}

		// Emit 5 vertical/bevel side rings with guaranteed outward winding & mineral limestone harmony (Recipe 096)
		for r in 0 ..< 5 {
			cav := 0.52 - 0.096 * f32(r)
			for i in 0 ..< 16 {
				q := (i + 1) % 16
				li := rings[r][i]
				ui := rings[r + 1][i]
				uq := rings[r + 1][q]
				lq := rings[r][q]
				cent := (li + ui + uq + lq) * 0.25
				rad_ref := nature_safe_norm({cent.x - stone_c.x, (r >= 3 ? f32(0.18) : f32(0.0)), cent.z - stone_c.z}, {0, 1, 0})
				col := s4_mineral_pigment(cent, rad_ref, cav, 0.28, 5.0, 0)
				nature_emit_tri(m, li, ui, uq, rad_ref, col)
				nature_emit_tri(m, li, uq, lq, rad_ref, col)
			}
		}

		// Bottom cap (-Y) & flat weathered tread cap (+Y)
		bot_col := Vec4{ch.col.x * 0.72, ch.col.y * 0.72, ch.col.z * 0.72, ch.col.w}
		bot_p := stone_c + Vec3{0, ring_def[0][0], 0}
		top_p := stone_c
		for i in 0 ..< 16 {
			q := (i + 1) % 16
			t_mid := (top_p + rings[5][q] + rings[5][i]) / 3.0
			top_col := s4_mineral_pigment(t_mid, {0, 1, 0}, 0.04, 0.28, 5.0, 0)
			nature_emit_tri(m, bot_p, rings[0][i], rings[0][q], {0, -1, 0}, bot_col)
			nature_emit_tri(m, top_p, rings[5][q], rings[5][i], {0,  1, 0}, top_col)
		}
	}

	// 16 recessed velvety dark mossy earth pads tucked cleanly into joints (12 transverse + 4 diagonal split)
	trans_dx := [6]f32{-0.330, -0.218, -0.107, 0.074, 0.194, 0.311}
	for dz, ji in ([2]f32{-0.220, 0.220}) {
		adj_top := (ji == 0) ? min(parent_top[0], parent_top[1]) : min(parent_top[1], parent_top[2])
		for dx, di in trans_dx {
			mx, mz := p.x + dx, p.z + dz
			ry: f32 = 0.016
			cy := min(terrain_height(mx, mz) + 0.006, adj_top - ry - 0.004)
			mc := ((ji + di) % 2 == 0) ? moss_pad_a : moss_pad_b
			add_clean_ellipsoid(m, {mx, cy, mz}, {0.061, ry, 0.027}, 0.06, 4, 8, mc)
		}
	}
	split_t := [4]f32{-0.145, -0.055, 0.041, 0.132}
	for t, si in split_t {
		off := rot_y({0.089 + 0.115 * t, 0, t}, slabs[1].yaw)
		mx := parent_x[1] + off.x
		mz := parent_z[1] + off.z
		ry: f32 = 0.014
		cy := min(terrain_height(mx, mz) + 0.006, parent_top[1] - ry - 0.004)
		mc := (si % 2 == 0) ? moss_pad_b : moss_pad_a
		add_clean_ellipsoid(m, {mx, cy, mz}, {0.015, ry, 0.049}, slabs[1].yaw, 4, 8, mc)
	}

	// 18 scattered wet river-gravel pebbles bordering the ancient flagstones
	for j in 0 ..< 18 {
		a := hash_u32(u32(76111 + j * 19))
		b := hash_u32(u32(76213 + j * 31))
		dx := ((j % 2 == 0) ? f32(-1.0) : f32(1.0)) * (0.421 + 0.048 * a)
		dz := -0.565 + 0.137 * f32(j / 2) + 0.029 * b
		r := 0.009 + 0.012 * a
		gx, gz := p.x + dx, p.z + dz
		gc := Vec4{0.347 + 0.119 * b, 0.365 + 0.111 * b, 0.323 + 0.094 * b, MAT_ROCK}
		add_clean_ellipsoid(m, {gx, terrain_height(gx, gz) + 0.19 * r, gz}, {r, 0.57 * r, 0.76 * r}, 6.283185 * b, 4, 8, gc)
	}

	// 3 delicate low arched woodland fern rosettes with tightly spiraled young fiddlehead croziers
	fern_offs := [3][4]f32{
		{-0.34, -0.60, 0.36, 0.92},
		{ 0.49, -0.38, 0.34, 2.35},
		{ 0.48,  0.46, 0.38, 4.18},
	}
	for fo, i in fern_offs {
		fx, fz := p.x + fo[0], p.z + fo[1]
		add_fern_rosette(m, {fx, terrain_height(fx, fz) - 0.006, fz}, fo[2], fo[3], u32(31860 + i * 37), 5, true, true)
	}
}

// =========================================================================
// PASS-4 ZENITH SPRING RUNOFF STREAMLETS (Recipe 086):
// Shared exact flagstone outlines & Catmull-Rom + flagstone-seam runoff generator
// powering BOTH opaque carved mossy stone channel + 216 wet gravel pebbles (in add_springhead_grotto)
// AND translucent gleaming MAT_WATER streamlet ribbon (in build_waterfall_mesh)!
// =========================================================================
@(private="file")
Z4_Runoff_Station :: struct {
	p: Vec2,
	n: Vec2,
	w: f32,
	t: f32,
}

@(private="file")
Z4_Runoff_Strip :: struct {
	start: int,
	count: int,
}

@(private="file")
z4_spring_flagstone_outlines :: proc(sp, step_p: Vec3) -> (polys: [4][16]Vec2) {
	Slab_Geo :: struct { dx, dz, yaw: f32 }
	slabs := [3]Slab_Geo{
		{-0.03, -0.44, -0.14},
		{ 0.03,  0.00,  0.06},
		{-0.02,  0.44, -0.09},
	}
	Child_Geo :: struct { parent: int, dx, dz, hx, hz: f32 }
	children := [4]Child_Geo{
		{0,  0.000, 0.0, 0.380, 0.180},
		{1, -0.181, 0.0, 0.259, 0.200},
		{1,  0.270, 0.0, 0.170, 0.200},
		{2,  0.000, 0.0, 0.390, 0.180},
	}
	perim := [16][2]f32{
		{-0.76, -0.96}, {-0.28, -1.00}, { 0.29, -0.94}, { 0.78, -0.99},
		{ 0.96, -0.68}, { 1.00, -0.22}, { 0.94,  0.38}, { 0.83,  0.82},
		{ 0.53,  0.98}, { 0.12,  0.94}, {-0.39,  1.00}, {-0.79,  0.89},
		{-0.97,  0.61}, {-0.94,  0.14}, {-1.00, -0.36}, {-0.91, -0.73},
	}
	for ch, ck in children {
		sb := slabs[ch.parent]
		px := step_p.x + sb.dx
		pz := step_p.z + sb.dz
		for i in 0 ..< 16 {
			h := hash_u32(u32(76031 + 97 * ck + 13 * i))
			f := 0.965 + 0.035 * h
			u := ch.hx * perim[i][0] * f
			v := ch.hz * perim[i][1] * f
			if ck == 1 && u > 0 {
				u = min(u + 0.115 * v, ch.hx + 0.115 * v)
			} else if ck == 2 && u < 0 {
				u = max(u + 0.115 * v, -ch.hx + 0.115 * v)
			}
			// Exact ring_def[2] scale = 1.000 outline in sp-local XZ
			w_off := rot_y({ch.dx + u, 0, ch.dz + v}, sb.yaw)
			polys[ck][i] = {(px + w_off.x) - sp.x, (pz + w_off.z) - sp.z}
		}
	}
	return
}

@(private="file")
z4_poly_vert_hits :: proc(poly: [16]Vec2, x: f32) -> (found: bool, z_min, z_max: f32) {
	z_min = 1e9
	z_max = -1e9
	for i in 0 ..< 16 {
		a := poly[i]
		b := poly[(i + 1) % 16]
		if (a.x <= x && b.x > x) || (b.x <= x && a.x > x) {
			t := (x - a.x) / (b.x - a.x)
			z := a.y + (b.y - a.y) * t
			z_min = min(z_min, z)
			z_max = max(z_max, z)
			found = true
		}
	}
	return
}

@(private="file")
z4_poly_horiz_hits :: proc(poly: [16]Vec2, z: f32) -> (found: bool, x_min, x_max: f32) {
	x_min = 1e9
	x_max = -1e9
	for i in 0 ..< 16 {
		a := poly[i]
		b := poly[(i + 1) % 16]
		if (a.y <= z && b.y > z) || (b.y <= z && a.y > z) {
			t := (z - a.y) / (b.y - a.y)
			x := a.x + (b.x - a.x) * t
			x_min = min(x_min, x)
			x_max = max(x_max, x)
			found = true
		}
	}
	return
}

@(private="file")
z4_point_near_poly :: proc(poly: [16]Vec2, pt: Vec2, pad: f32) -> bool {
	// Inside winding/crossing test
	inside := false
	pad2 := pad * pad
	for i in 0 ..< 16 {
		a := poly[i]
		b := poly[(i + 1) % 16]
		if ((a.y > pt.y) != (b.y > pt.y)) && (pt.x < (b.x - a.x) * (pt.y - a.y) / (b.y - a.y) + a.x) {
			inside = !inside
		}
		ab := b - a
		ap := pt - a
		l2 := ab.x * ab.x + ab.y * ab.y
		t := (l2 > 1e-10) ? clamp((ap.x * ab.x + ap.y * ab.y) / l2, f32(0.0), f32(1.0)) : f32(0.0)
		d := ap - ab * t
		if d.x * d.x + d.y * d.y <= pad2 {
			return true
		}
	}
	return inside
}

@(private="file")
z4_build_spring_runoff_stations :: proc(
	sp, step_p: Vec3,
	out_stations: ^[dynamic]Z4_Runoff_Station,
	out_strips: ^[dynamic]Z4_Runoff_Strip,
) -> [4][16]Vec2 {
	polys := z4_spring_flagstone_outlines(sp, step_p)

	// 1. Main channel Catmull-Rom curve: 12 knots -> 11 spans x 24 intervals = 264 intervals (265 stations)
	knots := [12]Vec2{
		{0.000, 1.410}, {0.115, 1.438}, {0.295, 1.402}, {0.493, 1.315},
		{0.708, 1.247}, {0.903, 1.099}, {1.062, 0.918}, {1.180, 0.755},
		{1.216, 0.540}, {1.201, 0.356}, {1.225, 0.244}, {1.283, 0.221},
	}
	eval_cr2 :: proc(p0, p1, p2, p3: Vec2, u: f32) -> Vec2 {
		u2 := u * u
		u3 := u2 * u
		return 0.5 * (
			(2.0 * p1) +
			(-p0 + p2) * u +
			(2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2 +
			(-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3
		)
	}
	main_start := len(out_stations)
	main_pts: [265]Vec2
	idx := 0
	for span in 0 ..< 11 {
		p1 := knots[span]
		p2 := knots[span + 1]
		p0 := (span > 0) ? knots[span - 1] : (p1 * 2.0 - p2)
		p3 := (span + 2 < 12) ? knots[span + 2] : (p2 * 2.0 - p1)
		k_end := (span == 10) ? 24 : 23
		for k in 0 ..= k_end {
			u := f32(k) / 24.0
			main_pts[idx] = eval_cr2(p0, p1, p2, p3, u)
			idx += 1
		}
	}
	for i in 0 ..= 264 {
		t := f32(i) / 264.0
		d := main_pts[min(i + 1, 264)] - main_pts[max(i - 1, 0)]
		dl := max(math.sqrt(d.x * d.x + d.y * d.y), f32(1e-5))
		T := d / dl
		N := Vec2{-T.y, T.x}
		w := lerp_f32(0.071, 0.017, t) * (1.0 + 0.085 * math.sin(19.0 * t) + 0.041 * math.sin(47.0 * t))
		append(out_stations, Z4_Runoff_Station{main_pts[i], N, w, t})
	}
	append(out_strips, Z4_Runoff_Strip{main_start, 265})

	// Helper committing contiguous seam sub-strips without bridging skipped samples
	push_seam_run :: proc(
		pts: []Vec2,
		ws: []f32,
		ts: []f32,
		out_stations: ^[dynamic]Z4_Runoff_Station,
		out_strips: ^[dynamic]Z4_Runoff_Strip,
	) {
		n := len(pts)
		if n < 2 { return }
		st_start := len(out_stations)
		for i in 0 ..< n {
			d := pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]
			dl := max(math.sqrt(d.x * d.x + d.y * d.y), f32(1e-5))
			T := d / dl
			N := Vec2{-T.y, T.x}
			append(out_stations, Z4_Runoff_Station{pts[i], N, ws[i], ts[i]})
		}
		append(out_strips, Z4_Runoff_Strip{st_start, n})
	}

	// 2. Seam D/BC (poly 3 min-Z vs max of poly 1,2 max-Z), x in 1.283..2.030, 96 intervals
	{
		pts := make([dynamic]Vec2, 0, 98, context.temp_allocator)
		ws  := make([dynamic]f32,  0, 98, context.temp_allocator)
		ts  := make([dynamic]f32,  0, 98, context.temp_allocator)
		for i in 0 ..= 96 {
			u := f32(i) / 96.0
			x := lerp_f32(1.283, 2.030, u)
			ok_d, d_zmin, _ := z4_poly_vert_hits(polys[3], x)
			ok_b, _, b_zmax := z4_poly_vert_hits(polys[1], x)
			ok_c, _, c_zmax := z4_poly_vert_hits(polys[2], x)
			ok_bc := ok_b || ok_c
			bc_max := f32(-1e9)
			if ok_b { bc_max = max(bc_max, b_zmax) }
			if ok_c { bc_max = max(bc_max, c_zmax) }
			gap := d_zmin - bc_max
			if ok_d && ok_bc && gap >= 0.009 {
				append(&pts, Vec2{x, 0.5 * (d_zmin + bc_max)})
				append(&ws, min(f32(0.014), 0.37 * gap))
				append(&ts, 1.0 + 0.35 * u)
			} else {
				push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
				clear(&pts); clear(&ws); clear(&ts)
			}
		}
		push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
	}

	// 3. Seam BC/A (poly 0 max-Z vs min of poly 1,2 min-Z), x in 1.300..2.015, 96 intervals
	{
		pts := make([dynamic]Vec2, 0, 98, context.temp_allocator)
		ws  := make([dynamic]f32,  0, 98, context.temp_allocator)
		ts  := make([dynamic]f32,  0, 98, context.temp_allocator)
		for i in 0 ..= 96 {
			u := f32(i) / 96.0
			x := lerp_f32(1.300, 2.015, u)
			ok_a, _, a_zmax := z4_poly_vert_hits(polys[0], x)
			ok_b, b_zmin, _ := z4_poly_vert_hits(polys[1], x)
			ok_c, c_zmin, _ := z4_poly_vert_hits(polys[2], x)
			ok_bc := ok_b || ok_c
			bc_min := f32(1e9)
			if ok_b { bc_min = min(bc_min, b_zmin) }
			if ok_c { bc_min = min(bc_min, c_zmin) }
			gap := bc_min - a_zmax
			if ok_a && ok_bc && gap >= 0.009 {
				append(&pts, Vec2{x, 0.5 * (a_zmax + bc_min)})
				append(&ws, min(f32(0.014), 0.37 * gap))
				append(&ts, 1.35 + 0.35 * u)
			} else {
				push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
				clear(&pts); clear(&ws); clear(&ts)
			}
		}
		push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
	}

	// 4. Seam B/C (poly 1 max-X vs poly 2 min-X), z in 0.220..-0.220, 80 intervals (trimmed at junctions)
	{
		pts := make([dynamic]Vec2, 0, 82, context.temp_allocator)
		ws  := make([dynamic]f32,  0, 82, context.temp_allocator)
		ts  := make([dynamic]f32,  0, 82, context.temp_allocator)
		for i in 2 ..= 78 {
			u := f32(i) / 80.0
			z := lerp_f32(0.220, -0.220, u)
			ok_b, _, b_xmax := z4_poly_horiz_hits(polys[1], z)
			ok_c, c_xmin, _ := z4_poly_horiz_hits(polys[2], z)
			gap := c_xmin - b_xmax
			if ok_b && ok_c && gap >= 0.009 {
				append(&pts, Vec2{0.5 * (b_xmax + c_xmin), z})
				append(&ws, min(f32(0.014), 0.37 * gap))
				append(&ts, 1.18 + 0.22 * u)
			} else {
				push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
				clear(&pts); clear(&ws); clear(&ts)
			}
		}
		push_seam_run(pts[:], ws[:], ts[:], out_stations, out_strips)
	}

	return polys
}

// Carved mossy wet stone runoff channel + 216 wet gravel pebbles (Pass-5 Singularity Recipe 086: 33 columns, rendered_terrain_height)
@(private="file")
z4_add_spring_runoff :: proc(m: ^Mesh_Data, sp, step_p: Vec3) {
	b_cx, b_rz, b_yaw := bridge_frame()
	stations := make([dynamic]Z4_Runoff_Station, 0, 560, context.temp_allocator)
	strips   := make([dynamic]Z4_Runoff_Strip,   0, 16,  context.temp_allocator)
	polys := z4_build_spring_runoff_stations(sp, step_p, &stations, &strips)

	bed_rgb      := Vec3{0.059, 0.116, 0.127}
	shoulder_rgb := Vec3{0.233, 0.291, 0.262}
	moss_rgb     := Vec3{0.137, 0.264, 0.112}
	U := Vec3{0, 1, 0}
	RUN_COLS :: 33

	// 1. Emit carved 33-vertex-wide U-profile stone channels for main runnel & flagstone seams
	for st in strips {
		if st.count < 2 { continue }
		n_st := st.count
		pos_g := make([]Vec3, n_st * RUN_COLS, context.temp_allocator)
		col_g := make([]Vec4, n_st * RUN_COLS, context.temp_allocator)
		for i in 0 ..< n_st {
			s_rec := stations[st.start + i]
			sc := clamp(s_rec.w / 0.055, f32(0.25), f32(1.0))
			for j in 0 ..< RUN_COLS {
				q := f32(j - 16) / 16.0
				a := abs(q)
				xz := s_rec.p + s_rec.n * (s_rec.w * q)
				wx := sp.x + xz.x
				wz := sp.z + xz.y
				g := rendered_terrain_height(wx, wz, b_cx, b_rz, b_yaw)
				y := g + sc * (0.0012 + 0.005 * a * a + 0.021 * smoothstep(0.48, 0.86, a) - 0.029 * smoothstep(0.86, 1.0, a))
				y += sc * 0.0012 * math.sin(83.0 * s_rec.t + 5.0 * q) * smoothstep(0.55, 0.85, a)

				is_moss := a >= 0.75 && (math.sin(39.0 * s_rec.t + 3.0 * q) + 0.6 * math.sin(97.0 * s_rec.t) > 0.32)
				if is_moss {
					y += 0.0028 * sc * math.sin(f32(math.PI) * clamp((a - 0.75) / 0.25, f32(0.0), f32(1.0)))
					col_g[i * RUN_COLS + j] = {moss_rgb.x, moss_rgb.y, moss_rgb.z, MAT_MATTE}
				} else {
					rgb := lerp_vec3(bed_rgb, shoulder_rgb, smoothstep(0.40, 0.90, a))
					col_g[i * RUN_COLS + j] = {rgb.x, rgb.y, rgb.z, MAT_ROCK}
				}
				pos_g[i * RUN_COLS + j] = {wx, y, wz}
			}
		}

		// Compute smooth centered upward normals and emit separate MAT_ROCK vs MAT_MATTE quads (zero tag blending!)
		nrm_g := make([]Vec3, n_st * RUN_COLS, context.temp_allocator)
		for i in 0 ..< n_st {
			i0 := max(i - 1, 0)
			i1 := min(i + 1, n_st - 1)
			for j in 0 ..< RUN_COLS {
				j0 := max(j - 1, 0)
				j1 := min(j + 1, RUN_COLS - 1)
				dQ := pos_g[i * RUN_COLS + j1] - pos_g[i * RUN_COLS + j0]
				dT := pos_g[i1 * RUN_COLS + j] - pos_g[i0 * RUN_COLS + j]
				n := nature_safe_norm(vec3_cross(dQ, dT), U)
				if n.y < 0 { n = -n }
				nrm_g[i * RUN_COLS + j] = n
			}
		}

		base_v := u32(len(m.verts))
		for i in 0 ..< n_st {
			for j in 0 ..< RUN_COLS {
				idx := i * RUN_COLS + j
				append(&m.verts, Vertex3D{pos_g[idx], nrm_g[idx], col_g[idx], {f32(j) / f32(RUN_COLS - 1), stations[st.start + i].t}})
			}
		}
		for i in 0 ..< n_st - 1 {
			for j in 0 ..< RUN_COLS - 1 {
				ia := base_v + u32(i * RUN_COLS + j)
				ib := ia + 1
				ic := ia + u32(RUN_COLS + 1)
				id := ia + u32(RUN_COLS)
				// Guard against folded cells
				c0 := vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos)
				c1 := vec3_cross(m.verts[ic].pos - m.verts[ia].pos, m.verts[id].pos - m.verts[ia].pos)
				if mesh_dot(c0, c0) <= 1e-16 || mesh_dot(c1, c1) <= 1e-16 { continue }
				if mesh_dot(c0, c1) < 0 { continue }
				// Never interpolate MAT_ROCK and MAT_MATTE across one triangle
				ta, tb, tc, td := m.verts[ia].color.w, m.verts[ib].color.w, m.verts[ic].color.w, m.verts[id].color.w
				if ta == tb && tb == tc && tc == td {
					exp0 := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
					exp1 := m.verts[ia].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp0)
					nature_push_indexed_tri(m, ia, ic, id, exp1)
				} else {
					// Split cleanly with uniform cell tag (moss if >=2 moss corners)
					mc := (ta == MAT_MATTE ? 1 : 0) + (tb == MAT_MATTE ? 1 : 0) + (tc == MAT_MATTE ? 1 : 0) + (td == MAT_MATTE ? 1 : 0)
					cell_col := (mc >= 2) ? Vec4{moss_rgb.x, moss_rgb.y, moss_rgb.z, MAT_MATTE} : Vec4{shoulder_rgb.x, shoulder_rgb.y, shoulder_rgb.z, MAT_ROCK}
					pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
					na, nb, nc, nd := m.verts[ia].normal, m.verts[ib].normal, m.verts[ic].normal, m.verts[id].normal
					nature_emit_tri_smooth(m, pa, pb, pc, na, nb, nc, cell_col, cell_col, cell_col)
					nature_emit_tri_smooth(m, pa, pc, pd, na, nc, nd, cell_col, cell_col, cell_col)
				}
			}
		}
	}

	// 2. 216 deterministic tiny wet gravel pebbles bordering the main runoff channel (12x6 smooth ellipsoids)
	if len(strips) > 0 && strips[0].count >= 265 {
		Peb_Rec :: struct { xz: Vec2, r: f32 }
		accepted := make([dynamic]Peb_Rec, 0, 216, context.temp_allocator)
		for k in 0 ..< 216 {
			si := 2 + (k * 73) % 261
			s_rec := stations[strips[0].start + si]
			side := f32(1 - 2 * (k % 2))
			h := hash_u32(u32(86031 + 97 * k))
			xz := s_rec.p + s_rec.n * (side * s_rec.w * (0.77 + 0.17 * h))
			rads := Vec3{0.004 + 0.008 * h, 0.003 + 0.005 * h, 0.005 + 0.010 * h}
			rmax := max(rads.x, rads.z)

			blocked := false
			for ck in 0 ..< 4 {
				if z4_point_near_poly(polys[ck], xz, rmax + 0.018) {
					blocked = true
					break
				}
			}
			if blocked { continue }
			for prev in accepted {
				dv := xz - prev.xz
				rr := rmax + prev.r + 0.002
				if dv.x * dv.x + dv.y * dv.y < rr * rr {
					blocked = true
					break
				}
			}
			if blocked { continue }
			append(&accepted, Peb_Rec{xz, rmax})

			sc := clamp(s_rec.w / 0.055, f32(0.25), f32(1.0))
			wx := sp.x + xz.x
			wz := sp.z + xz.y
			cy := rendered_terrain_height(wx, wz, b_cx, b_rz, b_yaw) + 0.009 * sc
			yaw := math.TAU * h
			p_col: Vec4
			if k % 7 == 0 {
				p_col = {moss_rgb.x, moss_rgb.y, moss_rgb.z, MAT_MATTE}
			} else {
				rgb := lerp_vec3({0.103, 0.146, 0.143}, {0.322, 0.351, 0.302}, h)
				p_col = {rgb.x, rgb.y, rgb.z, MAT_ROCK}
			}
			add_clean_ellipsoid(m, {wx, cy, wz}, rads, yaw, 6, 12, p_col)
		}
	}
}

// Translucent gleaming MAT_WATER runoff ribbon emitted inside build_waterfall_mesh()
// using exact {0, 1, 0} normals so sway_mode==4 preserves exact vertical grounding!
@(private="file")
z4_emit_spring_runoff_water :: proc(m: ^Mesh_Data, sp, step_p: Vec3) {
	b_cx, b_rz, b_yaw := bridge_frame()
	stations := make([dynamic]Z4_Runoff_Station, 0, 560, context.temp_allocator)
	strips   := make([dynamic]Z4_Runoff_Strip,   0, 16,  context.temp_allocator)
	_ = z4_build_spring_runoff_stations(sp, step_p, &stations, &strips)

	water_col := Vec4{0.16, 0.44, 0.46, MAT_WATER}
	up_n := Vec3{0, 1, 0}

	for st in strips {
		if st.count < 2 { continue }
		n_st := st.count
		base_v := u32(len(m.verts))
		for i in 0 ..< n_st {
			s_rec := stations[st.start + i]
			sc := clamp(s_rec.w / 0.055, f32(0.25), f32(1.0))
			foam_surge := 0.24 * math.exp(-85.0 * s_rec.t)
			for j in 0 ..< 7 {
				b := f32(j - 3) / 3.0
				xz := s_rec.p + s_rec.n * (s_rec.w * 0.51 * b)
				wx := sp.x + xz.x
				wz := sp.z + xz.y
				y := rendered_terrain_height(wx, wz, b_cx, b_rz, b_yaw) + sc * (0.0082 + 0.0006 * (1.0 - b * b))
				uv := Vec2{0.105, clamp(0.20 + 0.15 * (1.0 - abs(b)) + foam_surge, f32(0.12), f32(0.95))}
				append(&m.verts, Vertex3D{{wx, y, wz}, up_n, water_col, uv})
			}
		}
		for i in 0 ..< n_st - 1 {
			for j in 0 ..< 6 {
				ia := base_v + u32(i * 7 + j)
				ib := ia + 1
				ic := ia + 8
				id := ia + 7
				nature_push_indexed_tri(m, ia, ib, ic, up_n)
				nature_push_indexed_tri(m, ia, ic, id, up_n)
			}
		}
	}
}


// =========================================================================
// 1. KARST MASSIFS, STRATIFIED WATERFALL CLIFFS & HERO MOUNTAIN SPRING GROTTO
// =========================================================================

// Pass-5 Singularity Craggy Asymmetric Sichuan Mountain Limestone Monolith (Recipe 076 + Recipe 096):
// Completely replaces EVERY horizontal zebra-striped drum rock & flat green pancake cap worldwide!
// Features tilted Song-Dynasty fupicun diagonal bedding fractures (ZERO horizontal zebra rings!),
// asymmetric chiseled cliff facets, natural warm slate/limestone/ochre mineral shading,
// ragged organic clinging moss patches (ZERO round pancake lids!), base talus scree stones & rock ferns!
@(private="file")
s4_add_singularity_crag :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	seed: u32,
	moss: bool,
) {
	if !nature_finite3(center) || !nature_finite3(radii) {
		return
	}
	rx := max(radii.x, f32(0.05))
	ry := max(radii.y, f32(0.05))
	rz := max(radii.z, f32(0.05))

	// Adaptive tessellation: hero monoliths 48x18, mid/small boulders 36x14 (both crisp chiseled fupicun!)
	is_large := max(rx, rz) >= 1.10
	N := is_large ? 48 : 36
	L := is_large ? 18 : 14
	sub_n := N / 12

	h_crag :: #force_inline proc(seed: u32, k: int) -> f32 {
		return hash_u32(seed + u32(k) * 7919)
	}

	// Normalized 12-point asymmetric Taihu / Song-Dynasty Sichuan limestone control polygon
	P := [12]Vec2{
		{ 0.94,  0.04}, { 0.82,  0.39}, { 0.47,  0.71}, { 0.24,  0.49},
		{ 0.06,  0.92}, {-0.56,  0.78}, {-0.93,  0.36}, {-0.79, -0.11},
		{-0.96, -0.49}, {-0.38, -0.87}, { 0.23, -0.91}, { 0.79, -0.54},
	}

	G: [18][48]Vec3
	W_cleft: [18][48]f32
	B_cleft: [18][48]f32
	p_xz: [48]Vec2
	edge_out: [48]Vec3
	s_lean := 2.0 * h_crag(seed, 17) - 1.0
	phase := f32(math.TAU) * h_crag(seed, 29)
	cyc := int(seed % 12)

	for i in 0 ..< N {
		k := (i / sub_n + cyc) % 12
		kn := (k + 1) % 12
		u := f32(i % sub_n) / f32(sub_n)
		p_xz[i] = P[k] * (1.0 - u) + P[kn] * u
	}
	for i in 0 ..< N {
		kn := (i + 1) % N
		raw_out := Vec3{rz * (p_xz[kn].y - p_xz[i].y), 0, -rx * (p_xz[kn].x - p_xz[i].x)}
		edge_out[i] = nature_safe_norm(rot_y(raw_out, yaw), rot_y({p_xz[i].x, 0, p_xz[i].y}, yaw))
	}

	for j in 0 ..< L {
		t := f32(j) / f32(L - 1)
		e := 4.0 * t * (1.0 - t)
		for i in 0 ..< N {
			p := p_xz[i]
			a := f32(math.TAU) * f32(i) / f32(N)
			y := -1.0 + 1.76 * t + e * (0.31 * p.x - 0.17 * p.y + 0.047 * math.sin(3.0 * a + phase)) + t * t * (0.13 * p.x + 0.08 * p.y)
			r := 0.73 + 0.23 * math.sin(f32(math.PI) * t) - 0.29 * t * t + 0.041 * (2.0 * h_crag(seed, 100 + i) - 1.0) + 0.022 * e * math.sin(5.0 * a + 7.0 * t + phase)
			// Tilted diagonal Song-Dynasty fupicun bedding clefts A & B (ZERO horizontal rings!)
			d_a := abs(y - 0.51 * p.x + 0.23 * p.y + 0.12)
			w := max(f32(0.0), 1.0 - d_a / 0.115) * max(f32(0.0), 0.8 + 0.7 * p.x)
			b := max(f32(0.0), 1.0 - abs(y + 0.34 * p.x - 0.29 * p.y - 0.31) / 0.095) * max(f32(0.0), -p.y)
			r -= e * (0.115 * w + 0.085 * b)
			W_cleft[j][i] = w
			B_cleft[j][i] = b
			x := r * p.x + 0.145 * t * t * s_lean
			z := r * p.y - 0.105 * t * t
			G[j][i] = center + rot_y({rx * x, ry * y, rz * z}, yaw)
		}
	}

	crown_pole := center + rot_y({rx * (0.145 * s_lean - 0.11), ry, rz * (-0.17)}, yaw)
	bot_pole := center + Vec3{0, -ry, 0}

	slate := Vec3{0.274, 0.302, 0.307}
	limestone := Vec3{0.467, 0.445, 0.385}
	ochre := Vec3{0.498, 0.357, 0.218}
	moss_lo := Vec3{0.084, 0.156, 0.071}
	moss_hi := Vec3{0.217, 0.296, 0.118}
	wf_zc := 6.30 + math.sin(center.x * 0.24) * 0.38
	in_gorge := center.x < -11.5 && center.z > 1.5 && center.z < 11.5
	rock_kind := in_gorge ? 1 : 0

	emit_crag_tri :: #force_inline proc(
		m: ^Mesh_Data,
		a, b, c, ref_n: Vec3,
		t_v, a_ang, w_v, b_v, facet_h, chip_h, moss_h, wf_zc: f32,
		moss, allow_moss: bool,
		slate, limestone, ochre, moss_lo, moss_hi: Vec3,
		phase: f32,
		rock_kind: int,
	) {
		if !nature_finite3(a) || !nature_finite3(b) || !nature_finite3(c) { return }
		cr := vec3_cross(b - a, c - a)
		d2 := mesh_dot(cr, cr)
		if d2 < 1e-16 || math.is_nan(d2) || math.is_inf(d2) { return }
		n := cr / math.sqrt(d2)
		va, vb, vc := a, b, c
		if mesh_dot(n, ref_n) < 0 {
			n = -n
			vb, vc = c, b
		}
		cent := (va + vb + vc) / 3.0
		// Ragged organic clinging moss mask (strictly patchy, NEVER round pancake caps or whole rows!)
		m_mask := 0.53 * math.sin(3.0 * a_ang + phase + 4.0 * t_v) + 0.31 * math.sin(7.0 * a_ang - 9.0 * t_v) + 0.16 * (2.0 * moss_h - 1.0)
		col: Vec4
		if allow_moss && moss && m_mask > 0.47 && n.y > 0.08 && t_v > 0.32 {
			mc := lerp_vec3(moss_lo, moss_hi, clamp(m_mask, f32(0.0), f32(1.0)))
			col = {clamp(mc.x, f32(0.04), f32(0.92)), clamp(mc.y, f32(0.05), f32(0.92)), clamp(mc.z, f32(0.04), f32(0.90)), MAT_MATTE}
		} else {
			rgb := lerp_vec3(slate, limestone, clamp(0.35 + 0.36 * n.y + 0.23 * facet_h, f32(0.0), f32(1.0)))
			rgb = lerp_vec3(rgb, ochre, clamp(0.24 * b_v, f32(0.0), f32(0.45)))
			rgb *= (0.94 + 0.10 * chip_h) * (1.0 - 0.29 * min(f32(1.0), w_v + b_v))
			// Harmonize subtly with Recipe 096 world-space mineral variation
			in_wf_x := smoothstep(-28.0, -25.0, cent.x) * (1.0 - smoothstep(-13.2, -10.5, cent.x))
			wf_spray := in_wf_x * (1.0 - smoothstep(1.10, 3.05, abs(cent.z - wf_zc)))
			riv_wet := 1.0 - smoothstep(-0.37, 0.22, cent.y)
			wet := clamp(max(0.85 * wf_spray, 0.72 * riv_wet), f32(0.0), f32(0.88))
			mp := s4_mineral_pigment(cent, n, clamp(0.65 * (w_v + b_v), f32(0.0), f32(1.0)), wet, (rock_kind == 1) ? f32(1.4) : f32(0.65), rock_kind)
			rgb = lerp_vec3(rgb, {mp.x, mp.y, mp.z}, 0.42)
			rgb = lerp_vec3(rgb, {0.068, 0.118, 0.128}, 0.62 * wet)
			col = {clamp(rgb.x, f32(0.04), f32(0.94)), clamp(rgb.y, f32(0.05), f32(0.94)), clamp(rgb.z, f32(0.05), f32(0.94)), MAT_ROCK}
		}
		q := u32(len(m.verts))
		append(&m.verts, Vertex3D{va, n, col, {0, 0}}, Vertex3D{vb, n, col, {0, 0}}, Vertex3D{vc, n, col, {0, 0}})
		append(&m.indices, q, q + 1, q + 2)
	}

	// Emit side cliff quads as independent flat-faceted chiseled triangles with alternating diagonals
	for j in 0 ..< L - 1 {
		t_mid := (f32(j) + 0.5) / f32(L - 1)
		for i in 0 ..< N {
			k := (i + 1) % N
			a, b, c, d := G[j][i], G[j + 1][i], G[j + 1][k], G[j][k]
			w_v := 0.25 * (W_cleft[j][i] + W_cleft[j + 1][i] + W_cleft[j + 1][k] + W_cleft[j][k])
			b_v := 0.25 * (B_cleft[j][i] + B_cleft[j + 1][i] + B_cleft[j + 1][k] + B_cleft[j][k])
			a_ang := f32(math.TAU) * (f32(i) + 0.5) / f32(N)
			fh := h_crag(seed, 210 + k)
			ch := h_crag(seed, 500 + i / sub_n)
			mh := h_crag(seed, 3000 + j * 48 + i)
			ref := edge_out[i]
			if h_crag(seed, 900 + j * 48 + i) > 0.5 {
				emit_crag_tri(m, a, b, c, ref, t_mid, a_ang, w_v, b_v, fh, ch, mh, wf_zc, moss, true, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
				emit_crag_tri(m, a, c, d, ref, t_mid, a_ang, w_v, b_v, fh, ch, mh, wf_zc, moss, true, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
			} else {
				emit_crag_tri(m, a, b, d, ref, t_mid, a_ang, w_v, b_v, fh, ch, mh, wf_zc, moss, true, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
				emit_crag_tri(m, b, c, d, ref, t_mid, a_ang, w_v, b_v, fh, ch, mh, wf_zc, moss, true, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
			}
		}
	}

	// Close bottom pole (-Y) and craggy crown pole (+Y, strictly bare rock or isolated qualifying wedges, NEVER pancake cap!)
	for i in 0 ..< N {
		k := (i + 1) % N
		a_ang := f32(math.TAU) * (f32(i) + 0.5) / f32(N)
		fh := h_crag(seed, 210 + k)
		ch := h_crag(seed, 500 + i / sub_n)
		emit_crag_tri(m, bot_pole, G[0][i], G[0][k], {0, -1, 0}, 0.0, a_ang, 0.0, 0.0, fh, ch, 0.0, wf_zc, false, false, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
		emit_crag_tri(m, crown_pole, G[L - 1][k], G[L - 1][i], {0, 1, 0}, 1.0, a_ang, 0.0, 0.0, fh, ch, 0.0, wf_zc, false, false, slate, limestone, ochre, moss_lo, moss_hi, phase, rock_kind)
	}

	// Scattered base talus scree stones (up to 7 candidates, strictly grounded & clear of road/Spring/Overlook/bridge!)
	b_cx, b_rz, b_yaw := bridge_frame()
	g_cen := rendered_terrain_height(center.x, center.z, b_cx, b_rz, b_yaw)
	if abs(g_cen - (center.y - ry)) <= 1.25 {
		n_talus := is_large ? 8 : 5
		for l in 0 ..< n_talus {
			A := phase + 2.3999632 * f32(l)
			D := 0.79 + 0.12 * h_crag(seed, 4100 + l)
			R := min(rx, rz) * (0.043 + 0.061 * h_crag(seed, 4200 + l))
			if R < 0.032 || R > 0.24 { continue }
			C := center + rot_y({rx * D * math.cos(A), 0, rz * D * math.sin(A)}, yaw)
			gy := rendered_terrain_height(C.x, C.z, b_cx, b_rz, b_yaw)
			if abs(gy - g_cen) > 0.85 { continue }
			// Strict clearance guards (3.25m road, 2.45m Spring refill disk, Overlook, bridge footprint)
			if abs(C.x - road_center_x(C.z)) < 3.252 + 1.4 * R { continue }
			if dist_xz(C, SPRING_POS) < 2.45 + 1.4 * R { continue }
			if (C.x >= 2.15 - 1.4 * R && C.x <= 10.25 + 1.4 * R && C.z >= -20.65 - 1.4 * R && C.z <= -13.35 + 1.4 * R) { continue }
			bl := rot_y({C.x - b_cx, 0, C.z - b_rz}, -b_yaw)
			if abs(bl.x) < 4.2 + 1.4 * R && abs(bl.z) < 8.4 + 1.4 * R { continue }

			C.y = gy - 0.21 * R
			rim: [7]Vec3
			for k in 0 ..< 7 {
				ka := A + f32(math.TAU) * f32(k) / 7.0
				rk := R * (0.72 + 0.28 * h_crag(seed, 4500 + 7 * l + k))
				rim[k] = C + Vec3{rk * math.cos(ka), 0, rk * 0.71 * math.sin(ka)}
			}
			p_top := C + Vec3{0.19 * R, 0.68 * R, -0.13 * R}
			p_bot := C - Vec3{0, 0.42 * R, 0}
			t_mix := 0.28 + 0.48 * h_crag(seed, 4700 + l)
			sc_base := lerp_vec3(slate, limestone, t_mix)
			for k in 0 ..< 7 {
				kn := (k + 1) % 7
				// Upper faceted face
				cr_u := vec3_cross(rim[kn] - p_top, rim[k] - p_top)
				nu := nature_safe_norm(cr_u, {0, 1, 0})
				if nu.y < 0 { nu = -nu }
				mp_u := s4_mineral_pigment((p_top + rim[k] + rim[kn]) / 3.0, nu, 0.12 + 0.38 * max(-nu.y, f32(0.0)), 0.18, 7.5, 1)
				c_u := lerp_vec3(sc_base, {mp_u.x, mp_u.y, mp_u.z}, 0.5)
				nature_emit_tri(m, p_top, rim[kn], rim[k], nu, {c_u.x, c_u.y, c_u.z, MAT_ROCK})
				// Lower faceted face
				nature_emit_tri(m, p_bot, rim[k], rim[kn], {0, -1, 0}, {sc_base.x * 0.72, sc_base.y * 0.72, sc_base.z * 0.72, MAT_ROCK})
			}
		}
	}

	// Clinging wild rock-fern tuft sprouting out of a dry moss crag crevice (zero road/Overlook/Spring intrusion)
	if moss && is_large && center.y > 0.15 && !in_gorge {
		f_ang := phase + 1.15
		f_out := rot_y({math.cos(f_ang), 0, math.sin(f_ang)}, yaw)
		f_root := center + rot_y({rx * 0.62 * math.cos(f_ang), ry * 0.34, rz * 0.62 * math.sin(f_ang)}, yaw)
		if abs(f_root.x - road_center_x(f_root.z)) > 3.65 &&
		   dist_xz(f_root, SPRING_POS) > 2.85 &&
		   dist_xz(f_root, OVERLOOK_POS) > 5.00 {
			U := Vec3{0, 1, 0}
			for fi in 0 ..< 4 {
				fa := f_ang + (f32(fi) - 1.5) * 0.52
				fd := nature_safe_norm(rot_y({math.cos(fa), 0, math.sin(fa)}, yaw) + f_out * 0.45, f_out)
				fw := nature_safe_norm(vec3_cross(U, fd), {1, 0, 0})
				fl := min(f32(0.28), 0.24 * min(rx, rz))
				add_botanic_blade(m, f_root, fd, fw, U, fl, fl * 0.13, fl * 0.28, {0.145, 0.345, 0.125, MAT_MATTE}, 5, true)
			}
		}
	}
}

@(private="file")
add_angular_karst_strata :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	seed: u32,
	moss: bool,
) {
	s4_add_singularity_crag(m, center, radii, yaw, seed, moss)
}

@(private="file")
z4_add_fupicun_granite :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	seed: u32,
	moss: bool,
) {
	s4_add_singularity_crag(m, center, radii, yaw, seed, moss)
}

// Stratified axe-cut limestone outcrop (fupicun karst shelf) dispatched to Singularity crag monolith.
@(private)
add_karst_shelf :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	seed: u32,
	moss: bool,
) {
	s4_add_singularity_crag(m, center, radii, yaw, seed, moss)
}

// Hanging cliffside ivy & twin-stem vine garlands studded with 3-star white wild mountain-jasmine sprays
// (Pass-5 Singularity Recipe 091 + Recipe 077 strict length/step guard):
// 3 staggered twin intertwined 64x8 fluted helical woody stems (MAT_WOOD), 13 3-ring 20-spoke glossy cupped
// heart ivy leaves w/ midrib veins & 2 three-star white wild mountain-jasmine blossom sprays w/ 5-sided pedicels!
@(private)
add_hanging_vine_garland :: proc(m: ^Mesh_Data, root, out: Vec3, length, scale, phase: f32) {
	if !nature_finite3(root) || !nature_finite3(out) ||
	   math.is_nan(length) || math.is_inf(length) ||
	   math.is_nan(scale) || math.is_inf(scale) ||
	   math.is_nan(phase) || math.is_inf(phase) ||
	   length < 0.20 || scale <= 0.05 {
		return
	}
	U := Vec3{0, 1, 0}
	N := nature_safe_norm({out.x, 0, out.z}, {1, 0, 0})
	B := nature_safe_norm(vec3_cross(U, N), {0, 0, 1})
	wood_dk  := Vec4{0.172, 0.137, 0.066, MAT_WOOD}
	wood_lt  := Vec4{0.254, 0.205, 0.103, MAT_WOOD}
	jade_a   := Vec4{0.031, 0.193, 0.105, MAT_MATTE}
	jade_b   := Vec4{0.052, 0.258, 0.135, MAT_MATTE}
	jade_mid := Vec4{0.063, 0.295, 0.151, MAT_MATTE}
	jade_rim := Vec4{0.105, 0.354, 0.192, MAT_MATTE}
	jade_vn  := Vec4{0.145, 0.405, 0.207, MAT_MATTE}
	ped_col  := Vec4{0.102, 0.264, 0.112, MAT_MATTE}
	jas_cen  := Vec4{1.000, 0.802, 0.352, MAT_MATTE}
	jas_in   := Vec4{1.000, 0.922, 0.683, MAT_MATTE}
	jas_pet  := Vec4{0.984, 0.977, 0.925, MAT_MATTE}

	heart_rim := [10][2]f32{
		{ 0.00,  0.00}, {-0.53, -0.24}, {-0.94,  0.03}, {-1.00,  0.52}, {-0.66,  1.13},
		{ 0.00,  1.86}, { 0.66,  1.13}, { 1.00,  0.52}, { 0.94,  0.03}, { 0.53, -0.24},
	}
	// Precompute 20-spoke subdivided scalloped heart contour (Recipe 091)
	heart20: [20][2]f32
	for k in 0 ..< 20 {
		d := k / 2
		e := (d + 1) % 10
		u := 0.5 * f32(k % 2)
		hx := lerp_f32(heart_rim[d][0], heart_rim[e][0], u)
		hy := lerp_f32(heart_rim[d][1], heart_rim[e][1], u)
		if k % 2 == 1 {
			hx *= 1.035
			hy -= 0.026 * math.cos(f32(math.TAU) * f32(k) / 20.0)
		}
		heart20[k] = {hx, hy}
	}

	eval_vine :: proc(root, N, B, U: Vec3, scale, q, p, L, t: f32) -> Vec3 {
		om := 1.0 - t
		E := 1.0 - om * om * om
		return root +
			B * (scale * (0.102 * q + 0.043 * (math.sin(6.4 * t + p) - math.sin(p)) + 0.018 * math.sin(13.0 * t))) +
			N * (scale * (0.155 * E + 0.025 * math.sin(5.0 * t + p) * t)) -
			U * (L * t)
	}

	S_SEG :: 64
	K_RAD :: 8
	clamped_base_len := min(length, 1.80 * scale)
	for j in 0 ..< 3 {
		q := f32(j) - 1.0
		p := phase + 2.17 * f32(j)
		L := clamped_base_len * (1.0 - 0.19 * abs(q))
		if L < 0.14 { continue }

		// Twin intertwined 64x8 fluted helical woody stems (Recipe 091 + Recipe 077 step guard)
		P_strands: [2][S_SEG + 1]Vec3
		max_step := L / f32(S_SEG) + 0.026 * scale
		strands_ok := true
		for i in 0 ..= S_SEG {
			t := f32(i) / f32(S_SEG)
			C := eval_vine(root, N, B, U, scale, q, p, L, t)
			theta := p + f32(math.TAU) * (2.50 * t + 0.035 * math.sin(9.0 * t))
			H := N * math.cos(theta) + B * math.sin(theta)
			off := scale * (0.0061 - 0.0028 * t)
			P_strands[0][i] = C - H * off
			P_strands[1][i] = C + H * off
			if !nature_finite3(P_strands[0][i]) || !nature_finite3(P_strands[1][i]) {
				strands_ok = false
				break
			}
			if i > 0 {
				for si in 0 ..< 2 {
					dv := P_strands[si][i] - P_strands[si][i - 1]
					if mesh_dot(dv, dv) > max_step * max_step {
						bd, ok_bd := s4_bounded_delta(dv, max_step)
						if !ok_bd { strands_ok = false; break }
						P_strands[si][i] = P_strands[si][i - 1] + bd
					}
				}
			}
			if !strands_ok { break }
		}
		if !strands_ok { continue }

		for si in 0 ..< 2 {
			stem_col := (si == 0) ? wood_dk : wood_lt
			base_v := u32(len(m.verts))
			for i in 0 ..= S_SEG {
				t := f32(i) / f32(S_SEG)
				P := P_strands[si][i]
				theta := p + f32(math.TAU) * (2.50 * t + 0.035 * math.sin(9.0 * t))
				T := nature_safe_norm(P_strands[si][min(i + 1, S_SEG)] - P_strands[si][max(i - 1, 0)], -U)
				V := nature_safe_norm(vec3_cross(T, N), B)
				W := nature_safe_norm(vec3_cross(V, T), N)
				base_rad := scale * (0.0064 - 0.0024 * t)
				for k in 0 ..< K_RAD {
					a := f32(math.TAU) * f32(k) / f32(K_RAD)
					R := W * math.cos(a) + V * math.sin(a)
					rad := base_rad * (1.0 + 0.045 * math.cos(3.0 * a + theta))
					append(&m.verts, Vertex3D{P + R * rad, R, stem_col, {f32(k) / f32(K_RAD), t}})
				}
			}
			st := u32(K_RAD)
			for i in 0 ..< S_SEG {
				r0 := base_v + u32(i) * st
				r1 := r0 + st
				for k in 0 ..< K_RAD {
					kn := u32((k + 1) % K_RAD)
					ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
					exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(m, ia, ic, id, exp_n)
				}
			}
			t_root := nature_safe_norm(P_strands[si][1] - P_strands[si][0], -U)
			t_tip  := nature_safe_norm(P_strands[si][S_SEG] - P_strands[si][S_SEG - 1], -U)
			root_c := u32(len(m.verts))
			append(&m.verts, Vertex3D{P_strands[si][0], -t_root, stem_col, {0.5, 0.0}})
			root_rim := u32(len(m.verts))
			for k in 0 ..< K_RAD { append(&m.verts, Vertex3D{m.verts[base_v + u32(k)].pos, -t_root, stem_col, {f32(k) / f32(K_RAD), 0.0}}) }
			for k in 0 ..< K_RAD {
				kn := u32((k + 1) % K_RAD)
				nature_push_indexed_tri(m, root_c, root_rim + kn, root_rim + u32(k), -t_root)
			}
			tip_c := u32(len(m.verts))
			append(&m.verts, Vertex3D{P_strands[si][S_SEG], t_tip, stem_col, {0.5, 1.0}})
			tip_rim := u32(len(m.verts))
			last_r := base_v + u32(S_SEG) * st
			for k in 0 ..< K_RAD { append(&m.verts, Vertex3D{m.verts[last_r + u32(k)].pos, t_tip, stem_col, {f32(k) / f32(K_RAD), 1.0}}) }
			for k in 0 ..< K_RAD {
				kn := u32((k + 1) % K_RAD)
				nature_push_indexed_tri(m, tip_c, tip_rim + u32(k), tip_rim + kn, t_tip)
			}
		}

		// 13 glossy 3-ring 20-spoke cupped heart ivy leaves + 2 three-star white mountain-jasmine sprays!
		ivy_rs := [3]f32{0.34, 0.69, 1.00}
		for l in 0 ..< 13 {
			i := min(7 + 4 * l + j, S_SEG)
			t := f32(i) / f32(S_SEG)
			h_sgn: f32 = ((l + j) % 2 == 0) ? 1.0 : -1.0
			A := P_strands[(h_sgn < 0) ? 0 : 1][i]
			w := scale * (0.049 - 0.016 * t) * (0.94 + 0.06 * math.cos(p + f32(l) * 2.4))
			F := nature_safe_norm(N + B * (0.31 * h_sgn) + U * 0.19, N)
			Y := nature_safe_norm(-U + B * (0.56 * h_sgn) + N * 0.21, -U)
			X := nature_safe_norm(vec3_cross(Y, F), B)
			F = nature_safe_norm(vec3_cross(X, Y), F)
			lcol := ((l + j) % 2 == 0) ? jade_a : jade_b

			lc_idx := u32(len(m.verts))
			c_pos := A + (Y * 0.64 + F * 0.235) * w
			append(&m.verts, Vertex3D{c_pos, {0, 0, 0}, lcol, {0.5, 0.42}})
			for ri in 0 ..< 3 {
				rv := ivy_rs[ri]
				sr := math.sin(f32(math.PI) * rv)
				for k in 0 ..< 20 {
					hx := heart20[k][0]
					hy := heart20[k][1]
					x := rv * hx
					y := 0.64 + rv * (hy - 0.64)
					z := 0.235 * (1.0 - rv) + rv * (0.095 * hy * hy + 0.035 * abs(hx)) + 0.075 * sr
					z += 0.038 * (1.0 - min(abs(x) * 5.0, f32(1.0))) * sr
					pos := A + (X * x + Y * y + F * z) * w
					vc: Vec4
					if ri == 0 {
						vc = (k == 0 || k == 10) ? jade_vn : lcol
					} else if ri == 1 {
						vc = (k == 0 || k == 10) ? jade_vn : jade_mid
					} else {
						vc = jade_rim
					}
					append(&m.verts, Vertex3D{pos, {0, 0, 0}, vc, {0.5 + 0.5 * x, (y + 0.27) / 2.16}})
				}
			}
			// Center fan (20 tris) + two 20-quad annuli (80 tris)
			r_in := lc_idx + 1
			for k in 0 ..< 20 {
				kn := u32((k + 1) % 20)
				nature_push_indexed_tri(m, lc_idx, r_in + u32(k), r_in + kn, F, true)
			}
			for ri in 0 ..< 2 {
				r0 := lc_idx + 1 + u32(ri * 20)
				r1 := r0 + 20
				for k in 0 ..< 20 {
					kn := u32((k + 1) % 20)
					nature_push_indexed_tri(m, r0 + u32(k), r1 + u32(k), r1 + kn, F, true)
					nature_push_indexed_tri(m, r0 + u32(k), r1 + kn, r0 + kn, F, true)
				}
			}
			for vi in int(lc_idx) ..< int(lc_idx) + 61 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, F)
			}

			// 3-star wild mountain-jasmine blossom spray with slender 5-sided pedicels (Recipe 091)
			if l == 2 + j || l == 9 + j {
				G := nature_safe_norm(F + U * 0.32, N)
				E := nature_safe_norm(vec3_cross(U, G), B)
				D := nature_safe_norm(vec3_cross(G, E), U)
				for b_i in 0 ..< 3 {
					bs := f32(b_i) - 1.0
					Rf := scale * (0.016 - 0.003 * t) * (1.0 - 0.16 * abs(bs))
					beta := p + 0.37 * f32(l) + 0.41 * bs
					O := A + scale * (N * 0.018 + E * (0.024 * bs) + D * (0.012 - 0.019 * abs(bs)) + G * (0.006 + 0.004 * bs))

					// Slender 5-sided open pedicel tube A -> O
					T_p := nature_safe_norm(O - A, N)
					V_p := nature_safe_norm(vec3_cross(T_p, U), B)
					W_p := vec3_cross(T_p, V_p)
					pr := 0.00115 * scale
					pb := u32(len(m.verts))
					for k in 0 ..< 5 {
						a := f32(math.TAU) * f32(k) / 5.0
						rad_p := V_p * math.cos(a) + W_p * math.sin(a)
						append(&m.verts, Vertex3D{A + rad_p * pr, rad_p, ped_col, {0, 0}})
					}
					for k in 0 ..< 5 {
						a := f32(math.TAU) * f32(k) / 5.0
						rad_p := V_p * math.cos(a) + W_p * math.sin(a)
						append(&m.verts, Vertex3D{O + rad_p * pr, rad_p, ped_col, {0, 1}})
					}
					for k in 0 ..< 5 {
						kn := u32((k + 1) % 5)
						ia, ib, ic, id := pb + u32(k), pb + kn, pb + 5 + kn, pb + 5 + u32(k)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}

					// Two-ring 5-pointed ivory mountain-jasmine star with golden heart
					jb := u32(len(m.verts))
					append(&m.verts, Vertex3D{O + G * (0.19 * Rf), {0, 0, 0}, jas_cen, {0.5, 0.5}})
					for k in 0 ..< 10 {
						a := beta + f32(math.TAU) * f32(k) / 10.0
						dir := E * math.cos(a) + D * math.sin(a)
						append(&m.verts, Vertex3D{O + Rf * (dir * 0.235 + G * 0.065), {0, 0, 0}, jas_in, {0.5, 0.5}})
					}
					for k in 0 ..< 10 {
						a := beta + f32(math.TAU) * f32(k) / 10.0
						rho := (k % 2 == 0) ? f32(1.0) : f32(0.39)
						dir := E * math.cos(a) + D * math.sin(a)
						append(&m.verts, Vertex3D{O + Rf * (dir * rho + G * (0.26 * rho * rho)), {0, 0, 0}, jas_pet, {0.5, 0.5}})
					}
					for k in 0 ..< 10 {
						kn := u32((k + 1) % 10)
						i_in0, i_in1 := jb + 1 + u32(k), jb + 1 + kn
						i_ou0, i_ou1 := jb + 11 + u32(k), jb + 11 + kn
						nature_push_indexed_tri(m, jb, i_in0, i_in1, G, true)
						nature_push_indexed_tri(m, i_in0, i_ou0, i_ou1, G, true)
						nature_push_indexed_tri(m, i_in0, i_ou1, i_in1, G, true)
					}
					for vi in int(jb) ..< int(jb) + 21 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, G)
					}
				}
			}
		}
	}
}

// Smooth submerged & waterline glossy dark wet river cobble clusters bordering the 4 Arched Stone Bridge
// abutments, Millhouse shallow waterline, Pier flanks & Waterfall plunge-pool banks (Pass-4 Zenith Recipe 095).
@(private="file")
add_river_cobble_clusters :: proc(m: ^Mesh_Data) {
	cx, rz, yaw := bridge_frame()
	W: f32 = -0.35

	shoals := make([dynamic]River_Boulder, 0, 64, context.temp_allocator)
	collect_river_boulders(&shoals)

	Cluster_Spec :: struct { anchor: Vec3, side: f32 }
	clusters: [12]Cluster_Spec
	ci := 0
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			clusters[ci] = {Vec3{cx, 0, rz} + rot_y({sx * 4.22, 0, sz * 5.75}, yaw), sz}
			ci += 1
		}
	}
	clusters[4]  = {Vec3{-7.15,  0,  5.10}, -1.0}
	clusters[5]  = {Vec3{-0.18,  0,  5.55}, -1.0}
	clusters[6]  = {Vec3{ 8.62,  0, 10.60},  1.0} // pier flanks
	clusters[7]  = {Vec3{14.18,  0, 10.60},  1.0}
	clusters[8]  = {Vec3{-14.65, 0,  3.55}, -1.0} // waterfall near bank
	clusters[9]  = {Vec3{-12.15, 0,  3.55}, -1.0}
	clusters[10] = {Vec3{-14.65, 0,  9.15},  1.0} // waterfall far bank
	clusters[11] = {Vec3{-12.15, 0,  9.15},  1.0}

	Accepted :: struct { x, z, a: f32 }
	accepted := make([dynamic]Accepted, 0, 480, context.temp_allocator)
	H_glint := nature_safe_norm({-0.36, 0.80, 0.48}, {0, 1, 0})

	for cl, g in clusters {
		for i in 0 ..< 40 {
			row := i / 10
			col := i % 10
			k := u32(94001 + g * 1009 + i * 37)
			h0 := hash_u32(k)
			h1 := hash_u32(k + 1)
			h2 := hash_u32(k + 2)
			h3 := hash_u32(k + 3)
			h4 := hash_u32(k + 4)
			h5 := hash_u32(k + 5)
			h6 := hash_u32(k + 6)
			h7 := hash_u32(k + 7)
			h8 := hash_u32(k + 8)

			dx := (f32(col) - 4.5) * 0.238 + 0.119 * f32(row % 2) + 0.042 * (h0 - 0.5)
			x := cl.anchor.x + dx
			cz := river_center_z(x)
			e := river_bank_extent(x, cz, cl.side, 8.5, cx, rz, yaw)

			// Scan inward from bank extent e to locate exact wet edge crossing
			found := false
			d_dry := e
			d_wet := e
			for step in 0 ..< 260 {
				d_try := e - f32(step) * 0.025
				if d_try < 0.80 { break }
				if rendered_terrain_height(x, cz + cl.side * d_try, cx, rz, yaw) <= W {
					d_wet = d_try
					d_dry = min(e, d_try + 0.025)
					found = true
					break
				}
			}
			if !found { continue }
			for _ in 0 ..< 12 {
				mid := 0.5 * (d_dry + d_wet)
				if rendered_terrain_height(x, cz + cl.side * mid, cx, rz, yaw) <= W {
					d_wet = mid
				} else {
					d_dry = mid
				}
			}
			if d_wet < 1.10 { continue }

			z := cz + cl.side * (d_wet - 0.024 - 0.193 * f32(row) - 0.065 * h1)
			ground := rendered_terrain_height(x, z, cx, rz, yaw)
			if ground > W || ground < W - 0.48 { continue }
			if abs(z - cl.anchor.z) > 1.65 { continue }

			A := (0.092 + 0.064 * h2) * (1.0 - 0.092 * f32(row))
			B := A * (0.32 + 0.19 * h3)
			C := A * (0.62 + 0.26 * h4)

			// Strict bridge, waterwheel, millhouse foundation, pier, shoal & prior-cobble clearance
			lp := rot_y({x - cx, 0, z - rz}, -yaw)
			if abs(lp.x) < 3.85 + A && abs(lp.z) < 8.0 { continue }
			if abs(x + 3.6) < 2.25 + A && abs(z - 5.30) < 2.10 + A { continue }
			if abs(x + 3.6) < 2.35 + A + 0.12 && abs(z - 2.30) < 1.85 + A + 0.12 { continue }
			if abs(x - 11.4) < 2.4 + A && abs(z - 10.6) < 2.6 + A { continue }

			blocked := false
			for sb in shoals {
				sdx := x - sb.x
				sdz := z - sb.z
				rr := 1.08 * sb.r + A
				if sdx * sdx + sdz * sdz < rr * rr {
					blocked = true
					break
				}
			}
			if blocked { continue }
			for prev in accepted {
				pdx := x - prev.x
				pdz := z - prev.z
				rr := A + prev.a + 0.004
				if pdx * pdx + pdz * pdz < rr * rr {
					blocked = true
					break
				}
			}
			if blocked { continue }

			append(&accepted, Accepted{x, z, A})
			center := Vec3{x, ground - 0.16 * B, z}
			theta := (h5 - 0.5) * 1.64

			base_rgb: Vec3
			if h6 < 0.42 {
				base_rgb = {0.185, 0.218, 0.249} // wet blue-slate
			} else if h6 < 0.70 {
				base_rgb = {0.354, 0.263, 0.157} // river ochre
			} else {
				base_rgb = {0.135, 0.263, 0.205} // river jade
			}

			shade_cobble :: proc(P, N, base_rgb, H_g: Vec3, W, h7, h8: f32) -> Vec4 {
				wet := 1.0 - smoothstep(W - 0.035, W + 0.065, P.y)
				rim := 1.0 - smoothstep(f32(0.0), f32(0.026), abs(P.y - W))
				d := max(f32(0.0), mesh_dot(N, H_g))
				d2 := d * d
				d4 := d2 * d2
				d8 := d4 * d4
				d16 := d8 * d8
				d24 := d16 * d8
				glint := (0.036 * rim + 0.115 * wet * d16) * (0.76 + 0.24 * h8)
				rgb := base_rgb * ((0.88 + 0.20 * h7) * (0.74 + 0.26 * smoothstep(-0.5, 0.85, N.y)) * (1.0 - 0.24 * wet)) + Vec3{0.79, 0.91, 1.0} * glint
				wet_90 := 1.0 - smoothstep(-0.355, -0.285, P.y)
				rgb = rgb * (1.0 - 0.23 * wet_90) + Vec3{0.153, 0.197, 0.205} * (wet_90 * d24)
				return {clamp(rgb.x, 0.04, 0.98), clamp(rgb.y, 0.04, 0.98), clamp(rgb.z, 0.04, 0.98), MAT_ROCK}
			}

			// Indexed 18x10 smooth ellipsoid with two unique poles
			base_v := u32(len(m.verts))
			p_top := center + Vec3{0, B, 0}
			append(&m.verts, Vertex3D{p_top, {0, 1, 0}, shade_cobble(p_top, {0, 1, 0}, base_rgb, H_glint, W, h7, h8), {0, 0}})
			for j in 1 ..= 9 {
				t := math.PI * f32(j) / 10.0
				st_s, ct_s := math.sin(t), math.cos(t)
				for s in 0 ..< 18 {
					u := math.TAU * f32(s) / 18.0
					q := Vec3{st_s * math.cos(u), ct_s, st_s * math.sin(u)}
					pos := center + rot_y({A * q.x, B * q.y, C * q.z}, theta)
					nrm := nature_safe_norm(rot_y({q.x / A, q.y / B, q.z / C}, theta), {0, 1, 0})
					append(&m.verts, Vertex3D{pos, nrm, shade_cobble(pos, nrm, base_rgb, H_glint, W, h7, h8), {0, 0}})
				}
			}
			south_v := u32(len(m.verts))
			p_bot := center + Vec3{0, -B, 0}
			append(&m.verts, Vertex3D{p_bot, {0, -1, 0}, shade_cobble(p_bot, {0, -1, 0}, base_rgb, H_glint, W, h7, h8), {0, 0}})

			ring_idx :: proc(base_v: u32, j, s: int) -> u32 {
				return base_v + 1 + u32((j - 1) * 18 + (s % 18))
			}
			for s in 0 ..< 18 {
				h := (s + 1) % 18
				i1, ih1 := ring_idx(base_v, 1, s), ring_idx(base_v, 1, h)
				nature_push_indexed_tri(m, base_v, ih1, i1, m.verts[base_v].normal + m.verts[ih1].normal + m.verts[i1].normal)
				i9, ih9 := ring_idx(base_v, 9, s), ring_idx(base_v, 9, h)
				nature_push_indexed_tri(m, south_v, i9, ih9, m.verts[south_v].normal + m.verts[i9].normal + m.verts[ih9].normal)
			}
			for j in 1 ..= 8 {
				for s in 0 ..< 18 {
					h := (s + 1) % 18
					ia := ring_idx(base_v, j, s)
					ib := ring_idx(base_v, j, h)
					ic := ring_idx(base_v, j + 1, s)
					id := ring_idx(base_v, j + 1, h)
					nature_push_indexed_tri(m, ia, ib, ic, m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal)
					nature_push_indexed_tri(m, ib, id, ic, m.verts[ib].normal + m.verts[id].normal + m.verts[ic].normal)
				}
			}
		}
	}
}

// =========================================================================
// SONG-DYNASTY QIANLI JIANGSHAN TU ASYMMETRIC KARST MASSIFS & WATERFALL CLIFF
// =========================================================================
@(private)
karst_smooth :: proc(lo, hi, x: f32) -> f32 {
	t := clamp((x - lo) / max(hi - lo, 1e-4), f32(0.0), f32(1.0))
	return t * t * (3.0 - 2.0 * t)
}

@(private)
karst_noise_1d :: proc(x: f32, seed: u32) -> f32 {
	i := i32(math.floor(x))
	t := x - f32(i)
	t = t * t * (3.0 - 2.0 * t)
	a := hash_u32(transmute(u32)i * 73856093 ~ seed)
	b := hash_u32(transmute(u32)(i + 1) * 73856093 ~ seed)
	return lerp_f32(a, b, t)
}

@(private)
karst_pigment :: proc(p, n: Vec3, base_y, summit_y, gully: f32, tier: int) -> Vec4 {
	indigo := Vec4{0.065, 0.155, 0.220, MAT_ROCK}
	azure  := Vec4{0.102, 0.240, 0.285, MAT_ROCK}
	pine   := Vec4{0.072, 0.195, 0.155, MAT_ROCK}
	jade   := Vec4{0.148, 0.325, 0.210, MAT_ROCK}
	slate  := Vec4{0.285, 0.330, 0.320, MAT_ROCK}
	ochre  := Vec4{0.475, 0.395, 0.265, MAT_ROCK}
	crest  := Vec4{0.565, 0.530, 0.405, MAT_ROCK}

	h := clamp((p.y - base_y) / max(summit_y - base_y, 1.0), f32(0.0), f32(1.0))
	up := clamp(n.y, f32(0.0), f32(1.0))

	wash := 0.5 + 0.28 * math.sin(p.x * 0.073 + p.z * 0.051) + 0.22 * math.sin(p.z * 0.117 - p.x * 0.043)
	e := h + (wash - 0.5) * 0.14 + 0.025 * math.sin(p.x * 0.21 + p.z * 0.15)
	bed := 0.5 + 0.5 * math.sin(p.y * 0.62 + p.x * 0.045 + p.z * 0.035 + wash * 2.0)

	col := mix_vec4(indigo, azure, karst_smooth(0.02, 0.28, e))
	forest := mix_vec4(pine, jade, 0.26 + 0.46 * wash + 0.28 * up)
	col = mix_vec4(col, forest, karst_smooth(0.16, 0.48, e))

	cliff := 1.0 - karst_smooth(0.22, 0.68, up)
	exposure := karst_smooth(0.22, 0.58, e)
	stone := mix_vec4(slate, ochre, 0.16 + 0.44 * wash + 0.24 * bed)
	col = mix_vec4(col, stone, exposure * (0.18 + 0.82 * cliff))

	col = mix_vec4(col, crest, karst_smooth(0.74, 1.02, e) * (0.28 + 0.56 * up))

	if tier == 1 {
		col = mix_vec4(col, {0.215, 0.375, 0.425, MAT_ROCK}, 0.22)
	} else if tier >= 2 {
		col = mix_vec4(col, {0.310, 0.455, 0.525, MAT_ROCK}, 0.42)
	}

	gain := clamp(0.95 + 0.08 * bed - 0.22 * gully, f32(0.68), f32(1.12))
	return {col.x * gain, col.y * gain, col.z * gain, MAT_ROCK}
}

@(private)
karst_massif_skyline :: proc(u: f32, seed: u32) -> f32 {
	env := karst_smooth(0.0, 0.14, u) * karst_smooth(0.0, 0.14, 1.0 - u)
	h := f32(0.38) + 0.08 * math.sin(u * math.PI)
	PEAKS :: 4
	for k in 0 ..< PEAKS {
		s := seed + u32(k * 131 + 17)
		c := (f32(k) + 0.25 + 0.50 * hash_u32(s)) / f32(PEAKS)
		d := u - c
		w_base := 0.215 + 0.125 * hash_u32(s + 1)
		asym := 0.78 + 0.44 * hash_u32(s + 2)
		w := (d < 0) ? (w_base * asym) : (w_base * (1.50 - 0.38 * asym))
		q := abs(d) / max(w, 0.12)
		if q < 1.0 {
			dome := 1.0 - karst_smooth(0.06, 1.0, q)
			mesa := 1.0 - karst_smooth(0.28, 1.0, q)
			crown := lerp_f32(dome, mesa, 0.44 + 0.42 * hash_u32(s + 4))
			sh := (d < 0) ? f32(-0.03) : f32(0.03)
			bench := 1.0 - 0.13 * karst_smooth(0.34 + sh, 0.45 + sh, q) - 0.15 * karst_smooth(0.62 - sh, 0.74 - sh, q)
			p := crown * 0.76 + (crown * bench) * 0.24
			ph := 0.56 + 0.40 * hash_u32(s + 3)
			peak_h := ph * p
			k_sm :: f32(0.10)
			diff := abs(h - peak_h)
			sm := max(k_sm - diff, f32(0.0))
			h = max(h, peak_h) + sm * sm / (4.0 * k_sm)
		}
	}
	h += (karst_noise_1d(u * 17.0, seed + 501) - 0.5) * 0.080
	h += (karst_noise_1d(u * 39.0, seed + 709) - 0.5) * 0.032
	cleft_c := 0.28 + 0.44 * hash_u32(seed + 887)
	cleft := math.exp(-((u - cleft_c) * (u - cleft_c)) / 0.032)
	h *= (1.0 - 0.20 * cleft)
	return clamp(h * env, f32(0.02), f32(0.98))
}

@(private)
add_karst_massif_ridge :: proc(
	m: ^Mesh_Data,
	r_mid, r_depth, a_start, a_end, base_y, max_h: f32,
	cols, rows, tier: int,
	seed: u32,
	add_pines: bool,
) {
	if cols < 6 || rows < 4 { return }
	sub := (tier == 0) ? 1 : 2
	c_eff := cols * sub
	r_eff := rows * sub + ((tier > 0) ? 8 : 0)
	stride := c_eff + 1
	base_v := u32(len(m.verts))
	phase := hash_u32(seed + 3) * math.TAU

	peak_top_y := base_y + max_h

	crest_row := r_eff - 2 * sub
	front_rows := crest_row + 1
	back_rows := r_eff - crest_row + 1
	total_rows := front_rows + back_rows
	vcount := stride * total_rows
	gully_buf := make([]f32, vcount, context.temp_allocator)
	bench_buf := make([]f32, vcount, context.temp_allocator)
	prev_y := make([]f32, stride, context.temp_allocator)
	for i in 0 ..= c_eff { prev_y[i] = base_y - 1.0 }

	// Emit front cliff rows (0..crest_row) then back slope rows (crest_row..r_eff) with split crest normal!
	for pass in 0 ..< 2 {
		j_start := (pass == 0) ? 0 : crest_row
		j_end   := (pass == 0) ? crest_row : r_eff
		for j in j_start ..= j_end {
			row_out := (pass == 0) ? j : (front_rows + (j - crest_row))
			for i in 0 ..= c_eff {
				u := f32(i) / f32(c_eff)
				ang := lerp_f32(a_start, a_end, u)
				sky_h := karst_massif_skyline(u, seed)
				summit_y := base_y + max_h * sky_h

				spine_r := r_mid + r_depth * (0.28 * math.sin(u * 6.5 + phase) + 0.18 * (karst_noise_1d(u * 9.0, seed + 41) - 0.5))

				r_val: f32
				y_val: f32
				g_val: f32 = 0.0
				bench_val: f32 = 0.0

				if pass == 0 {
					s := f32(j) / f32(crest_row)
					g_n := karst_noise_1d(u * 38.0 + s * 0.42, seed + 313)
					g_sharp := (1.0 - abs(g_n * 2.0 - 1.0))
					g_val = g_sharp * g_sharp * 4.0 * s * (1.0 - s)

					ledge := math.floor(s * 4.0 + 0.24 * g_n) / 4.0
					rise_s := 0.80 * s + 0.20 * ledge
					foot_curve := (1.0 - s) * (0.64 + 0.36 * (1.0 - ledge))
					crag_step := 0.09 * math.sin(s * math.TAU * 3.0 + u * 18.0 + phase) * s * (1.0 - s)
					r_val = spine_r - r_depth * (0.72 * foot_curve) + r_depth * (0.16 * g_val + crag_step)
					y_val = lerp_f32(base_y, summit_y, clamp(rise_s - 0.045 * g_val, f32(0.0), f32(1.0)))
					if j > 0 { y_val = max(y_val, prev_y[i] + 0.05) }
					prev_y[i] = y_val
				} else {
					bt := f32(j - crest_row) / f32(r_eff - crest_row)
					r_val = spine_r + r_depth * (0.58 * bt)
					y_val = lerp_f32(prev_y[i], base_y, bt * bt * 0.85 + bt * 0.15)
				}

				if pass == 0 && tier > 0 && j > 0 && j < crest_row {
					q := f32(j) / f32(crest_row)
					env := 4.0 * q * (1.0 - q)
					flute := 1.0 - abs(math.sin(u * math.TAU * 11.0 + phase + 0.19 * q))
					shelf := q * 4.0 - math.floor(q * 4.0)
					lip := clamp((shelf - 0.78) * 5.0, f32(0.0), f32(1.0))
					r_val += r_depth * env * (0.062 * flute * flute - 0.024 * lip)
					g_val = clamp(g_val + 0.32 * env * flute * flute, f32(0.0), f32(1.0))
				}
				// Pass-3 sculpted Song-Dynasty vertical cliff ribs & cloud-catching strata ledges (Recipe 092)
				if pass == 0 && j > 0 && j < crest_row {
					q := f32(j) / f32(crest_row)
					e := 4.0 * q * (1.0 - q)
					F := math.TAU * f32(17 + 3 * tier)
					A := F * u + phase + 0.13 * math.sin(5.0 * q + phase)
					B := 0.5 + 0.5 * math.cos(A)
					rib := B * B * B
					cleft := 1.0 - B
					cleft *= cleft
					r_val += r_depth * e * (0.032 * cleft - 0.083 * rib)
					g_val = clamp(g_val + 0.19 * e * cleft, f32(0.0), f32(1.0))
					k_l := q * 3.0 + 0.035 * math.sin(13.0 * u + phase)
					f_l := k_l - math.floor(k_l)
					lip_c := clamp((f_l - 0.60) * 3.125, f32(0.0), f32(1.0)) * clamp((1.0 - f_l) * 12.5, f32(0.0), f32(1.0))
					r_val -= r_depth * 0.046 * e * lip_c
				}
				// Pass-4 Zenith sheer vertical cliff flutes & 3 mist-catching limestone benches (Recipe 096, tier > 0)
				if pass == 0 && tier > 0 && j > 0 && j < crest_row {
					q := f32(j) / f32(crest_row)
					e := 4.0 * q * (1.0 - q)
					A4 := math.TAU * f32(13 + 2 * tier) * u + phase + 0.085 * math.sin(6.0 * q + phase)
					b4 := 0.5 + 0.5 * math.cos(A4)
					b2 := b4 * b4
					rib4 := b2 * b2
					v4 := 1.0 - b4
					cleft4 := v4 * v4 * v4
					r_val += r_depth * e * (0.037 * cleft4 - 0.059 * rib4)
					g_val = clamp(g_val + 0.21 * e * cleft4, f32(0.0), f32(1.0))
					for k_b in 0 ..< 3 {
						tb := 0.31 + 0.245 * f32(k_b) + 0.009 * math.sin(9.0 * u + phase + f32(k_b))
						lip_b := karst_smooth(tb - 0.105, tb - 0.028, q) * (1.0 - karst_smooth(tb - 0.028, tb + 0.025, q))
						r_val -= r_depth * e * lip_b * (0.048 + 0.014 * b4)
						bench_val = max(bench_val, lip_b)
					}
				}

				max_r := math.sqrt(max(184.0 * 184.0 - y_val * y_val, 64.0))
				r_val = clamp(r_val, f32(56.0), max_r)

				pos := Vec3{math.cos(ang) * r_val, y_val, math.sin(ang) * r_val}
				gully_buf[row_out * stride + i] = g_val
				bench_buf[row_out * stride + i] = bench_val
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, {0.2, 0.3, 0.3, MAT_ROCK}, {u, f32(j) / f32(r_eff)}})
			}
		}
	}

	for pass in 0 ..< 2 {
		r_start := (pass == 0) ? 0 : front_rows
		r_end   := (pass == 0) ? (front_rows - 1) : (total_rows - 1)
		for j in r_start ..< r_end {
			for i in 0 ..< c_eff {
				a := base_v + u32(j * stride + i)
				b := a + 1
				c := a + u32(stride) + 1
				d := a + u32(stride)
				pa, pb, pc, pd := m.verts[a].pos, m.verts[b].pos, m.verts[c].pos, m.verts[d].pos
				n0 := vec3_cross(pb - pa, pc - pa)
				n1 := vec3_cross(pc - pa, pd - pa)
				if mesh_dot(n0, n0) > 1e-12 {
					append(&m.indices, a, b, c)
					m.verts[a].normal += n0
					m.verts[b].normal += n0
					m.verts[c].normal += n0
				}
				if mesh_dot(n1, n1) > 1e-12 {
					append(&m.indices, a, c, d)
					m.verts[a].normal += n1
					m.verts[c].normal += n1
					m.verts[d].normal += n1
				}
			}
		}
	}

	for idx in 0 ..< vcount {
		vi := int(base_v) + idx
		vp := m.verts[vi].pos
		rad_fb := nature_safe_norm({-vp.x, 0.35, -vp.z}, {0, 1, 0})
		n := nature_safe_norm(m.verts[vi].normal, rad_fb)
		m.verts[vi].normal = n
		col := karst_pigment(vp, n, base_y, peak_top_y, gully_buf[idx], tier)
		row_out := idx / stride
		col_i := idx % stride
		if row_out > 0 && row_out < crest_row {
			q := f32(row_out) / f32(crest_row)
			e := 4.0 * q * (1.0 - q)
			u := f32(col_i) / f32(c_eff)
			k_l := q * 3.0 + 0.035 * math.sin(13.0 * u + phase)
			f_l := k_l - math.floor(k_l)
			lip_c := clamp((f_l - 0.60) * 3.125, f32(0.0), f32(1.0)) * clamp((1.0 - f_l) * 12.5, f32(0.0), f32(1.0))
			col.x = min(col.x + 0.034 * lip_c * e, f32(1.0))
			col.y = min(col.y + 0.042 * lip_c * e, f32(1.0))
			col.z = min(col.z + 0.045 * lip_c * e, f32(1.0))
			if bench_buf[idx] > 0.001 && n.y > 0.0 {
				bw := clamp(0.22 * bench_buf[idx] * n.y, f32(0.0), f32(0.40))
				col = {
					lerp_f32(col.x, 0.47, bw),
					lerp_f32(col.y, 0.57, bw),
					lerp_f32(col.z, 0.55, bw),
					MAT_ROCK,
				}
			}
		}
		m.verts[vi].color = col
	}

	if add_pines {
		for i := 5; i < c_eff - 5; i += 8 {
			sh_row := (i % 16 == 5) ? max(crest_row - 1, 1) : crest_row
			vi := int(base_v) + sh_row * stride + i
			p := m.verts[vi].pos
			if p.y < 12.0 || p.y > 42.0 { continue }
			ps := seed + u32(i * 67)
			if hash_u32(ps) < 0.36 { continue }
			ph := 3.2 + hash_u32(ps + 1) * 2.8
			pyaw := math.atan2(-p.x, -p.z) + (hash_u32(ps + 2) - 0.5) * 1.4
			add_distant_crest_pine(m, p - Vec3{0, 0.30, 0}, ph, pyaw, ps)
		}
	}

	// Pass-4 Zenith sculpted asymmetric multi-branch Song-Dynasty crown pines (5 per massif peak, Recipe 092 + 096)
	if tier > 0 && c_eff >= 12 {
		best_i := 4
		best_y := f32(-1e9)
		for i in 4 ..= c_eff - 4 {
			vi := int(base_v) + crest_row * stride + i
			if m.verts[vi].pos.y > best_y {
				best_y = m.verts[vi].pos.y
				best_i = i
			}
		}
		bark_c := Vec4{0.15, 0.14, 0.11, MAT_WOOD}
		ink_c  := Vec4{0.070, 0.170, 0.140, MAT_MATTE}
		jade_c := Vec4{0.130, 0.270, 0.190, MAT_MATTE}
		cols_p := [5]int{best_i - 2, best_i, best_i + 2, best_i - 4, best_i + 4}
		hs_p   := [5]f32{3.45, 5.65, 4.15, 2.65, 3.05}
		U := Vec3{0, 1, 0}

		for pi in 0 ..< 5 {
			c_col := clamp(cols_p[pi], 0, c_eff)
			H := hs_p[pi]
			P := m.verts[int(base_v) + crest_row * stride + c_col].pos - Vec3{0, 0.24, 0}
			ang := lerp_f32(a_start, a_end, f32(c_col) / f32(c_eff))
			W := Vec3{-math.sin(ang), 0, math.cos(ang)}
			B := vec3_cross(W, U)

			kn_xy := (pi >= 3) ? [5][2]f32{{0.0, 0.0}, {0.055, 0.23}, {0.025, 0.43}, {0.310, 0.69}, {0.540, 0.91}} : [5][2]f32{{0.0, 0.0}, {0.075, 0.25}, {0.035, 0.46}, {0.245, 0.68}, {0.405, 0.94}}
			kn_r  := [5]f32{0.046, 0.036, 0.027, 0.018, 0.009}
			K: [5]Vec3
			for k in 0 ..< 5 {
				K[k] = P + (W * kn_xy[k][0] + U * kn_xy[k][1]) * H
			}
			br_starts := [4]Vec3{K[1], K[2], K[3], (K[3] + K[4]) * 0.5}
			br_d      := (pi >= 3) ? [4]f32{-0.16, 0.32, -0.14, 0.27} : [4]f32{-0.19, 0.29, -0.21, 0.235}
			br_ends: [4]Vec3
			for bi in 0 ..< 4 {
				br_ends[bi] = br_starts[bi] + (W * br_d[bi] + U * 0.065) * H
			}
			cr_centers := [5]Vec3{br_ends[0], br_ends[1], br_ends[2], br_ends[3], K[4]}
			cr_rads    := [5]f32{0.225, 0.265, 0.195, 0.205, 0.185}

			// Preflight complete pine inside sky radius 184
			v0_snap := len(m.verts)
			i0_snap := len(m.indices)
			ok_pine := true
			for ci in 0 ..< 5 {
				cc := cr_centers[ci]
				rr := cr_rads[ci] * H
				d_rad := math.sqrt(cc.x * cc.x + cc.y * cc.y + cc.z * cc.z) + rr
				if !nature_finite3(cc) || d_rad > 183.5 {
					ok_pine = false
					break
				}
			}
			if !ok_pine { continue }

			emit_open_tube8 :: proc(m: ^Mesh_Data, p0, p1, ref_b: Vec3, r0, r1: f32, col: Vec4) {
				dv := p1 - p0
				l := math.sqrt(mesh_dot(dv, dv))
				if l < 1e-4 { return }
				D := dv / l
				X := nature_safe_norm(vec3_cross(D, ref_b), {1, 0, 0})
				Z := vec3_cross(D, X)
				tb := u32(len(m.verts))
				slope := (r0 - r1) / l
				for s in 0 ..< 8 {
					a := math.TAU * f32(s) / 8.0
					V := X * math.cos(a) + Z * math.sin(a)
					nrm := nature_safe_norm(V + D * slope, V)
					append(&m.verts, Vertex3D{p0 + V * r0, nrm, col, {f32(s) / 8.0, 0.0}})
					append(&m.verts, Vertex3D{p1 + V * r1, nrm, col, {f32(s) / 8.0, 1.0}})
				}
				for s in 0 ..< 8 {
					sn := u32((s + 1) % 8)
					ia := tb + u32(s * 2)
					ib := ia + 1
					ic := tb + sn * 2 + 1
					id := tb + sn * 2
					exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(m, ia, ic, id, exp_n)
				}
			}

			for k in 0 ..< 4 {
				emit_open_tube8(m, K[k], K[k + 1], B, kn_r[k] * H, kn_r[k + 1] * H, bark_c)
			}
			for bi in 0 ..< 4 {
				ax := nature_safe_norm(br_ends[bi] - br_starts[bi], W)
				emit_open_tube8(m, br_starts[bi] - ax * (0.012 * H), br_ends[bi], B, 0.016 * H, 0.006 * H, bark_c)
			}

			// 5 flattened ink/jade crown ellipsoids (10 sectors x 5 latitude intervals, unique poles)
			for ci in 0 ..< 5 {
				R_h := cr_rads[ci] * H
				axes := Vec3{R_h, 0.225 * R_h, 0.61 * R_h}
				cc := cr_centers[ci]
				col := (ci == 4 || ci % 2 == 1) ? jade_c : ink_c

				eb := u32(len(m.verts))
				append(&m.verts, Vertex3D{cc - U * axes.y, -U, col, {0.5, 0.0}})
				for rj in 1 ..= 4 {
					phi := -math.PI * 0.5 + math.PI * f32(rj) / 5.0
					sy, cy := math.sin(phi), math.cos(phi)
					for s in 0 ..< 10 {
						a := math.TAU * f32(s) / 10.0
						lx, ly, lz := cy * math.cos(a), sy, cy * math.sin(a)
						pos := cc + W * (lx * axes.x) + U * (ly * axes.y) + B * (lz * axes.z)
						nrm := nature_safe_norm(W * (lx / axes.x) + U * (ly / axes.y) + B * (lz / axes.z), U)
						append(&m.verts, Vertex3D{pos, nrm, col, {f32(s) / 10.0, f32(rj) / 5.0}})
					}
				}
				top_v := u32(len(m.verts))
				append(&m.verts, Vertex3D{cc + U * axes.y, U, col, {0.5, 1.0}})
				for s in 0 ..< 10 {
					sn := u32((s + 1) % 10)
					i1, in1 := eb + 1 + u32(s), eb + 1 + sn
					nature_push_indexed_tri(m, eb, i1, in1, -U)
					i4, in4 := eb + 1 + 30 + u32(s), eb + 1 + 30 + sn
					nature_push_indexed_tri(m, top_v, in4, i4, U)
				}
				for rj in 0 ..< 3 {
					r0 := eb + 1 + u32(rj * 10)
					r1 := r0 + 10
					for s in 0 ..< 10 {
						sn := u32((s + 1) % 10)
						ia, ib, ic, id := r0 + u32(s), r1 + u32(s), r1 + sn, r0 + sn
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
			}

			// Verify every emitted vertex stays strictly inside radius 184
			for vi := v0_snap; vi < len(m.verts); vi += 1 {
				vp := m.verts[vi].pos
				if !nature_finite3(vp) || vp.x * vp.x + vp.y * vp.y + vp.z * vp.z > 184.0 * 184.0 {
					resize(&m.verts, v0_snap)
					resize(&m.indices, i0_snap)
					break
				}
			}
		}
	}

	// Pass-5 Singularity Distant Karst Massifs + 3 Shimmering Mountain-Cliff Ribbon Waterfalls (Recipe 092):
	// Applied to the 3 iconic backdrop massifs (seed == 5101 || seed == 5106 || seed == 5302).
	if seed == 5101 || seed == 5106 || seed == 5302 {
		U_k := Vec3{0, 1, 0}
		K_sc := (tier == 2) ? f32(1.45) : f32(1.0)
		eval_front :: proc(m: ^Mesh_Data, base_v: u32, c_eff, crest_row, stride: int, u, q: f32) -> Vec3 {
			fx := clamp(u, f32(0.0), f32(1.0)) * f32(c_eff)
			fy := clamp(q, f32(0.0), f32(1.0)) * f32(crest_row)
			ix := clamp(int(math.floor(fx)), 0, max(c_eff - 1, 0))
			iy := clamp(int(math.floor(fy)), 0, max(crest_row - 1, 0))
			s := clamp(fx - f32(ix), f32(0.0), f32(1.0))
			t := clamp(fy - f32(iy), f32(0.0), f32(1.0))
			i0 := int(base_v) + iy * stride + ix
			pA := m.verts[i0].pos
			pB := m.verts[i0 + 1].pos
			pC := m.verts[i0 + stride + 1].pos
			pD := m.verts[i0 + stride].pos
			if s >= t {
				return pA + (pB - pA) * s + (pC - pB) * t
			}
			return pA + (pC - pD) * s + (pD - pA) * t
		}

		// 1. 18 chiseled 8x32 vertical rock cliff ribs projecting organically off the front cliff face
		for k in 0 ..< 18 {
			uc := 0.155 + 0.040 * f32(k) + 0.009 * (hash_u32(seed + u32(710 + k)) - 0.5)
			q_span := 0.65 + 0.095 * hash_u32(seed + u32(740 + k))
			depth_k := 0.95 + 1.55 * hash_u32(seed + u32(770 + k))
			ang_c := lerp_f32(a_start, a_end, uc)
			N_c := Vec3{-math.cos(ang_c), 0, -math.sin(ang_c)}
			rb := u32(len(m.verts))
			for j in 0 ..= 32 {
				v := f32(j) / 32.0
				q := 0.21 + v * q_span
				ev := karst_smooth(0.0, 0.13, v) * (1.0 - karst_smooth(0.80, 1.0, v))
				for i in 0 ..= 8 {
					x := f32(i) * 0.25 - 1.0
					u := uc + 0.014 * x + 0.0025 * math.sin(7.0 * v + f32(k))
					ang := lerp_f32(a_start, a_end, u)
					N := Vec3{-math.cos(ang), 0, -math.sin(ang)}
					rv := 1.0 - abs(x)
					d := K_sc * (ev * depth_k * rv * rv - 0.085)
					P := eval_front(m, base_v, c_eff, crest_row, stride, u, q) + N * d
					P.y += 0.11 * ev * rv * math.sin(19.0 * v + f32(k))
					rgb := lerp_vec3({0.205, 0.285, 0.275}, {0.465, 0.525, 0.485}, rv)
					if tier == 2 {
						rgb = lerp_vec3(rgb, {0.310, 0.455, 0.525}, 0.42)
					}
					append(&m.verts, Vertex3D{P, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_ROCK}, {f32(i) / 8.0, v}})
				}
			}
			for j in 0 ..< 32 {
				for i in 0 ..< 8 {
					ia := rb + u32(j * 9 + i)
					ib := ia + 1
					ic := ia + 10
					id := ia + 9
					nature_push_indexed_tri(m, ia, ib, ic, N_c, true)
					nature_push_indexed_tri(m, ia, ic, id, N_c, true)
				}
			}
			for vi in int(rb) ..< int(rb) + 33 * 9 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, N_c)
			}
		}

		// 2. Three 64x6 projecting cloud-catching limestone ledges
		D_ledge := [7]f32{-0.16, 0.38, 1.36, 1.83, 1.69, 0.72, -0.14}
		Y_ledge := [7]f32{-0.64, -0.51, -0.31, -0.08, 0.08, 0.19, 0.25}
		for b_i in 0 ..< 3 {
			lb := u32(len(m.verts))
			for j in 0 ..= 6 {
				t := f32(j) / 6.0
				rgb := lerp_vec3({0.265, 0.355, 0.345}, {0.575, 0.655, 0.615}, t)
				if tier == 2 {
					rgb = lerp_vec3(rgb, {0.310, 0.455, 0.525}, 0.42)
				}
				col := Vec4{rgb.x, rgb.y, rgb.z, MAT_ROCK}
				for i in 0 ..= 64 {
					s := f32(i) / 64.0
					u := 0.135 + 0.73 * s
					q := 0.39 + 0.175 * f32(b_i) + 0.019 * math.sin(17.0 * u + phase + f32(b_i))
					E := karst_smooth(0.0, 0.09, s) * (1.0 - karst_smooth(0.91, 1.0, s))
					ang := lerp_f32(a_start, a_end, u)
					N := Vec3{-math.cos(ang), 0, -math.sin(ang)}
					P := eval_front(m, base_v, c_eff, crest_row, stride, u, q) + N * (K_sc * D_ledge[j] * E) + U_k * (K_sc * Y_ledge[j])
					append(&m.verts, Vertex3D{P, {0, 0, 0}, col, {s, t}})
				}
			}
			for j in 0 ..< 6 {
				for i in 0 ..< 64 {
					u := 0.135 + 0.73 * (f32(i) + 0.5) / 64.0
					ang := lerp_f32(a_start, a_end, u)
					N := Vec3{-math.cos(ang), 0, -math.sin(ang)}
					ref_l := (j >= 4) ? nature_safe_norm(N + U_k * 1.2, U_k) : ((j <= 1) ? nature_safe_norm(N - U_k * 0.8, N) : N)
					ia := lb + u32(j * 65 + i)
					ib := ia + 1
					ic := ia + 66
					id := ia + 65
					nature_push_indexed_tri(m, ia, ib, ic, ref_l, true)
					nature_push_indexed_tri(m, ia, ic, id, ref_l, true)
				}
			}
			for vi in int(lb) ..< int(lb) + 7 * 65 {
				vp := m.verts[vi].pos
				fb := nature_safe_norm({-vp.x, 0.4, -vp.z}, U_k)
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
			}
		}

		// 3. Six clusters x 6 sculpted crest pine groves (36 ridge trees per selected massif)
		trunk_c := Vec4{0.155, 0.135, 0.105, MAT_WOOD}
		cr_lo := Vec4{0.075, 0.165, 0.145, MAT_MATTE}
		cr_hi := Vec4{0.145, 0.265, 0.205, MAT_MATTE}
		cr_ap := Vec4{0.205, 0.335, 0.245, MAT_MATTE}
		for k in 0 ..< 36 {
			g := k / 6
			l := k % 6
			u := 0.17 + 0.126 * f32(g) + 0.013 * f32(l) + 0.004 * hash_u32(seed + u32(810 + k))
			ang := lerp_f32(a_start, a_end, u)
			N := Vec3{-math.cos(ang), 0, -math.sin(ang)}
			T := Vec3{-math.sin(ang), 0, math.cos(ang)}
			B := eval_front(m, base_v, c_eff, crest_row, stride, u, 1.0) - U_k * 0.19
			H := K_sc * (1.12 + 1.64 * hash_u32(seed + u32(860 + k)))
			L_v := T * (H * (0.18 * hash_u32(seed + u32(910 + k)) - 0.09))
			top_ax := B + (U_k * H + L_v) * 0.86
			// Uncapped 6-vertex tapered trunk
			tb := u32(len(m.verts))
			r_bot, r_top := H * 0.042, H * 0.014
			for s in 0 ..< 6 {
				a6 := f32(math.TAU) * f32(s) / 6.0
				ray := T * math.cos(a6) + N * math.sin(a6)
				append(&m.verts, Vertex3D{B + ray * r_bot, ray, trunk_c, {0, 0}})
			}
			for s in 0 ..< 6 {
				a6 := f32(math.TAU) * f32(s) / 6.0
				ray := T * math.cos(a6) + N * math.sin(a6)
				append(&m.verts, Vertex3D{top_ax + ray * r_top, ray, trunk_c, {0, 1}})
			}
			for s in 0 ..< 6 {
				sn := u32((s + 1) % 6)
				ia, ib, ic, id := tb + u32(s), tb + sn, tb + 6 + sn, tb + 6 + u32(s)
				exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
				nature_push_indexed_tri(m, ia, ib, ic, exp_n)
				nature_push_indexed_tri(m, ia, ic, id, exp_n)
			}
			// Three tiered 8-ray pine crowns (17V/24T each)
			for b_i in 0 ..< 3 {
				z_t := 0.39 + 0.19 * f32(b_i)
				R_c := H * (0.31 - 0.061 * f32(b_i))
				C := B + (U_k * H + L_v) * z_t + T * (0.075 * H * math.sin(f32(k + b_i)))
				ap_p := B + (U_k * H + L_v) * (z_t + 0.265)
				cb := u32(len(m.verts))
				for i in 0 ..< 8 {
					a8 := f32(math.TAU) * f32(i) / 8.0 + f32(b_i) * 0.39
					ray := T * math.cos(a8) + N * math.sin(a8)
					rm := R_c * (0.82 + 0.34 * hash_u32(seed + u32(1200 + 24 * k + 8 * b_i + i)))
					append(&m.verts, Vertex3D{C + ray * rm, {0, 0, 0}, cr_lo, {0, 0}})
				}
				for i in 0 ..< 8 {
					a8 := f32(math.TAU) * f32(i) / 8.0 + f32(b_i) * 0.39
					ray := T * math.cos(a8) + N * math.sin(a8)
					rm := R_c * 0.78 * (0.82 + 0.34 * hash_u32(seed + u32(1200 + 24 * k + 8 * b_i + i)))
					append(&m.verts, Vertex3D{C + U_k * (0.085 * H) + ray * rm, {0, 0, 0}, cr_hi, {0, 0.5}})
				}
				ap_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{ap_p, {0, 0, 0}, cr_ap, {0.5, 1.0}})
				for i in 0 ..< 8 {
					inext := u32((i + 1) % 8)
					a8 := f32(math.TAU) * (f32(i) + 0.5) / 8.0 + f32(b_i) * 0.39
					ref_r := nature_safe_norm(T * math.cos(a8) + N * math.sin(a8) + U_k * 0.35, U_k)
					ia, ib, ic, id := cb + u32(i), cb + inext, cb + 8 + inext, cb + 8 + u32(i)
					nature_push_indexed_tri(m, ia, ib, ic, ref_r, true)
					nature_push_indexed_tri(m, ia, ic, id, ref_r, true)
					nature_push_indexed_tri(m, id, ic, ap_i, U_k, true)
				}
				for vi in int(cb) ..= int(ap_i) {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U_k)
				}
			}
		}

		// 4. Shimmering distant mountain-cliff ribbon waterfall (1 per selected massif -> 3 total!)
		u_lo: f32 = (seed == 5101) ? 0.30 : ((seed == 5106) ? 0.51 : 0.38)
		u_hi: f32 = (seed == 5101) ? 0.47 : ((seed == 5106) ? 0.69 : 0.58)
		i_lo := clamp(int(math.floor(u_lo * f32(c_eff))), 1, max(c_eff - 1, 1))
		i_hi := clamp(int(math.ceil(u_hi * f32(c_eff))), i_lo, max(c_eff - 1, 1))
		best_col := i_lo
		best_wy := f32(-1e9)
		for ci in i_lo ..= i_hi {
			wy := m.verts[int(base_v) + crest_row * stride + ci].pos.y
			if wy > best_wy {
				best_wy = wy
				best_col = ci
			}
		}
		uw := f32(best_col) / f32(c_eff)
		ang_w := lerp_f32(a_start, a_end, uw)
		N_w := Vec3{-math.cos(ang_w), 0, -math.sin(ang_w)}
		arc_len := max(r_mid * (a_end - a_start), f32(1.0))

		wb := u32(len(m.verts))
		for j in 0 ..= 96 {
			v := f32(j) / 96.0
			q := 0.975 - 0.685 * v
			W := K_sc * (0.19 + 0.12 * v + 0.18 * karst_smooth(0.80, 1.0, v))
			for i in 0 ..= 8 {
				x := f32(i) / 4.0 - 1.0
				u := uw + 0.0013 * math.sin(11.0 * v + phase) + x * W / arc_len
				ang := lerp_f32(a_start, a_end, u)
				N := Vec3{-math.cos(ang), 0, -math.sin(ang)}
				push_n := K_sc * (0.11 + 2.72 * karst_smooth(0.0, 0.085, v) + 0.085 * math.sin(23.0 * v + phase) + 0.045 * (1.0 - x * x))
				P := eval_front(m, base_v, c_eff, crest_row, stride, u, q) + N * push_n
				shimmer := 0.5 + 0.5 * math.sin(61.0 * v + 9.0 * x + phase)
				rgb := lerp_vec3({0.525, 0.705, 0.735}, {0.895, 0.955, 0.925}, clamp(0.26 + 0.54 * shimmer + 0.20 * abs(x), f32(0.0), f32(1.0)))
				append(&m.verts, Vertex3D{P, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_WATER}, {0.5 + 0.5 * x, 4.0 * v}})
			}
		}
		for j in 0 ..< 96 {
			for i in 0 ..< 8 {
				ia := wb + u32(j * 9 + i)
				ib := ia + 1
				ic := ia + 10
				id := ia + 9
				nature_push_indexed_tri(m, ia, ib, ic, N_w, true)
				nature_push_indexed_tri(m, ia, ic, id, N_w, true)
			}
		}
		for vi in int(wb) ..< int(wb) + 97 * 9 {
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, N_w)
		}
	}
}

@(private)
add_karst_buttress :: proc(m: ^Mesh_Data, base: Vec3, rx, rz, height, yaw: f32, seed: u32) {
	SEGS :: 84
	ROWS :: 13
	rad_prof := [ROWS + 1]f32{1.22, 1.06, 0.99, 0.96, 0.91, 0.84, 0.815, 0.78, 0.69, 0.64, 0.59, 0.56, 0.49, 0.44}
	y_prof   := [ROWS + 1]f32{0.00, 0.18, 0.325, 0.34, 0.36, 0.54, 0.645, 0.66, 0.68, 0.84, 0.925, 0.94, 0.965, 1.00}

	base_v := u32(len(m.verts))
	ph0 := hash_u32(seed + 11) * math.TAU
	ph1 := hash_u32(seed + 29) * math.TAU
	gully_buf := make([]f32, (ROWS + 1) * SEGS, context.temp_allocator)

	for r in 0 ..= ROWS {
		t := y_prof[r]
		rp := rad_prof[r]
		for s in 0 ..< SEGS {
			a := f32(s) / f32(SEGS) * math.TAU
			asym := 0.82 + 0.24 * math.sin(a * 2.0 + ph0) + 0.14 * math.cos(a * 3.0 + ph1) + 0.08 * math.sin(a * 5.0 + ph0 * 1.3)
			g := abs(math.sin(a * 7.0 + ph1 + t * 0.5))
			gully := (1.0 - g) * (1.0 - g) * 0.21 * t * (1.0 - t) * 4.0
			scale_r := rp * asym * (1.0 - gully)
			if r > 0 && r < 12 {
				E := 4.0 * t * (1.0 - t)
				C := 0.5 + 0.5 * math.cos(13.0 * a + ph0 + 0.21 * t)
				scale_r *= 1.0 + E * (0.103 * C * C * C - 0.029 * (1.0 - C))
				if r == 3 || r == 7 || r == 11 {
					scale_r += rp * asym * 0.045 * E
				} else if r == 4 || r == 8 {
					scale_r *= 1.0 - 0.037 * E
				}
			}
			lx := math.cos(a) * rx * scale_r + (1.0 - t) * rx * 0.14 * math.cos(ph0)
			lz := math.sin(a) * rz * scale_r + (1.0 - t) * rz * 0.14 * math.sin(ph0)
			p := base + rot_y({lx, height * t, lz}, yaw)
			gully_buf[r * SEGS + s] = gully * 2.5
			append(&m.verts, Vertex3D{p, {0, 0, 0}, {0.2, 0.3, 0.3, MAT_ROCK}, {f32(s) / f32(SEGS), t}})
		}
	}

	st := u32(SEGS)
	for r in 0 ..< ROWS {
		for s in 0 ..< SEGS {
			sn := (s + 1) % SEGS
			a := base_v + u32(r * SEGS + s)
			b := base_v + u32(r * SEGS + sn)
			c := b + st
			d := a + st
			append(&m.indices, a, d, c, a, c, b)
			n0 := vec3_cross(m.verts[d].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
			n1 := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[b].pos - m.verts[a].pos)
			m.verts[a].normal += n0 + n1
			m.verts[d].normal += n0
			m.verts[c].normal += n0 + n1
			m.verts[b].normal += n1
		}
	}

	summit_y := base.y + height
	for idx in 0 ..< (ROWS + 1) * SEGS {
		vi := int(base_v) + idx
		n := vec3_norm(m.verts[vi].normal)
		m.verts[vi].normal = n
		m.verts[vi].color = karst_pigment(m.verts[vi].pos, n, base.y, summit_y, gully_buf[idx], 0)
		ring := idx / SEGS
		if ring == 3 || ring == 7 || ring == 11 {
			m.verts[vi].color.x = min(m.verts[vi].color.x + 0.024, f32(0.98))
			m.verts[vi].color.y = min(m.verts[vi].color.y + 0.033, f32(0.98))
			m.verts[vi].color.z = min(m.verts[vi].color.z + 0.031, f32(0.98))
		} else if ring == 4 || ring == 8 {
			m.verts[vi].color.x *= 0.924
			m.verts[vi].color.y *= 0.924
			m.verts[vi].color.z *= 0.924
		}
	}

	top_col := karst_pigment(base + Vec3{0, height, 0}, {0, 1, 0}, base.y, summit_y, 0.0, 0)
	top_c := u32(len(m.verts))
	append(&m.verts, Vertex3D{base + Vec3{0, height + 0.15, 0}, {0, 1, 0}, top_col, {0.5, 0.5}})
	last_row := base_v + u32(ROWS * SEGS)
	for s in 0 ..< SEGS {
		sn := (s + 1) % SEGS
		append(&m.indices, top_c, last_row + u32(sn), last_row + u32(s))
	}
}

// Craggy asymmetric Sichuan mountain limestone monolith / mossy boulder (Pass-5 Singularity Recipe 076):
// Unconditionally dispatches to s4_add_singularity_crag so ZERO zebra-striped drum rocks survive worldwide!
@(private)
add_sculpted_rock_ledge :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	seed: u32,
	moss: bool,
	rings := 7,
	segs := 14,
) {
	_ = rings
	_ = segs
	s4_add_singularity_crag(m, center, radii, yaw, seed, moss)
}

// Pass-4 Zenith Clinging Wild Pink-and-White Sichuan Cliff Azalea Shrub, Arching Waterfall Ferns
// & Trailing Emerald Moss Curtains (Recipe 078, static opaque MAT_MATTE).
@(private="file")
z4_add_cliff_azalea_fern :: proc(m: ^Mesh_Data, R, N_in: Vec3, S, phase: f32) {
	if S <= 0.05 || !nature_finite3(R) { return }
	// Guard conservative XZ patch envelope against Mountain Spring 2.45m refill disk
	if dist_xz(R, SPRING_POS) < 2.45 + 0.65 * S {
		return
	}
	Y := Vec3{0, 1, 0}
	N := nature_safe_norm({N_in.x, 0, N_in.z}, {1, 0, 0})
	T := nature_safe_norm(vec3_cross(Y, N), {0, 0, 1})

	Q :: #force_inline proc(R, N, Y, T: Vec3, S, x, y, z: f32) -> Vec3 {
		return R + S * (N * x + Y * y + T * z)
	}
	eval_stem :: #force_inline proc(R, N, Y, T: Vec3, S, d, a, t: f32) -> Vec3 {
		return Q(R, N, Y, T, S,
			-0.025 + 0.19 * t + 0.035 * math.sin(math.PI * t),
			 0.015 + 0.23 * t - 0.045 * t * t,
			 0.16 * d * t + 0.024 * math.sin(a) * t,
		)
	}
	eval_stem_dt :: #force_inline proc(N, Y, T: Vec3, d, a, t: f32) -> Vec3 {
		return nature_safe_norm(
			N * (0.19 + 0.035 * math.PI * math.cos(math.PI * t)) +
			Y * (0.23 - 0.09 * t) +
			T * (0.16 * d + 0.024 * math.sin(a)),
			Y,
		)
	}

	bark_c   := Vec4{0.205, 0.125, 0.085, MAT_MATTE}
	basal_c  := Vec4{0.095, 0.105, 0.078, MAT_MATTE}
	leaf_a   := Vec4{0.055, 0.245, 0.115, MAT_MATTE}
	leaf_b   := Vec4{0.115, 0.335, 0.155, MAT_MATTE}
	throat_c := Vec3{0.760, 0.145, 0.275}
	tip_pink := Vec3{0.975, 0.435, 0.575}
	tip_wht  := Vec3{0.985, 0.945, 0.865}

	emit_sheet_2side :: #force_inline proc(m: ^Mesh_Data, a, b, c, exp_n: Vec3, col_f, col_b: Vec4) {
		nature_emit_tri(m, a, b, c, exp_n, col_f)
		nature_emit_tri(m, a, c, b, -exp_n, col_b)
	}

	// 1. Dark recessed crevice root & 3 blooming wild Sichuan cliff azalea stems
	for i in 0 ..< 3 {
		d := f32(i) - 1.0
		a := phase + 2.0943951 * f32(i)

		// 4 axial x 4 radial woody stem
		s_rings: [5][4]Vec3
		s_rads:  [5][4]Vec3
		for k in 0 ..= 4 {
			t := f32(k) / 4.0
			C := eval_stem(R, N, Y, T, S, d, a, t)
			tng := eval_stem_dt(N, Y, T, d, a, t)
			u_ax := nature_safe_norm(vec3_cross(tng, T), N)
			v_ax := vec3_cross(tng, u_ax)
			rad := S * (0.014 - 0.009 * t)
			for s in 0 ..< 4 {
				th := math.TAU * f32(s) / 4.0
				rv := u_ax * math.cos(th) + v_ax * math.sin(th)
				s_rings[k][s] = C + rv * rad
				s_rads[k][s] = rv
			}
		}
		for k in 0 ..< 4 {
			sc := (k == 0) ? basal_c : bark_c
			for s in 0 ..< 4 {
				sn := (s + 1) % 4
				rn := nature_safe_norm(s_rads[k][s] + s_rads[k][sn] + s_rads[k + 1][s] + s_rads[k + 1][sn], N)
				nature_emit_tri(m, s_rings[k][s], s_rings[k][sn], s_rings[k + 1][sn], rn, sc)
				nature_emit_tri(m, s_rings[k][s], s_rings[k + 1][sn], s_rings[k + 1][s], rn, sc)
			}
		}

		// 5 double-sided oval azalea leaves per stem (triangle / quad / triangle)
		for j in 0 ..< 5 {
			t := 0.26 + 0.145 * f32(j)
			b_ang := a + 2.399963 * f32(j)
			D := N * math.cos(b_ang) + T * math.sin(b_ang)
			H := vec3_cross(Y, D)
			base_p := eval_stem(R, N, Y, T, S, d, a, t)
			us := [4]f32{0.0, 0.32, 0.72, 1.0}
			hws := [4]f32{0.0, 0.031 * S, 0.024 * S, 0.0}
			lc: [4]Vec3
			for q in 0 ..< 4 {
				u := us[q]
				lc[q] = base_p + S * (D * (0.115 * u) + Y * (0.052 * u - 0.041 * u * u))
			}
			lf := ((i + j) % 2 == 0) ? leaf_a : leaf_b
			lb := Vec4{lf.x * 0.72, lf.y * 0.72, lf.z * 0.72, MAT_MATTE}
			p0 := lc[0]
			p1l, p1r := lc[1] - H * hws[1], lc[1] + H * hws[1]
			p2l, p2r := lc[2] - H * hws[2], lc[2] + H * hws[2]
			p3 := lc[3]
			emit_sheet_2side(m, p0, p1l, p1r, Y, lf, lb)
			emit_sheet_2side(m, p1l, p2l, p2r, Y, lf, lb)
			emit_sheet_2side(m, p1l, p2r, p1r, Y, lf, lb)
			emit_sheet_2side(m, p2l, p3, p2r, Y, lf, lb)
		}

		// 5-petal wild Sichuan cliff azalea blossom (pink on stems 0 & 2, ivory-white on stem 1!)
		F_c := eval_stem(R, N, Y, T, S, d, a, 1.0)
		W_n := nature_safe_norm(N * 0.72 + Y * 0.69, Y)
		U_f := T
		V_f := vec3_cross(W_n, U_f)
		tip_rgb := (i == 1) ? tip_wht : tip_pink
		for p_i in 0 ..< 5 {
			b_ang := a + 1.25663706 * f32(p_i)
			D := U_f * math.cos(b_ang) + V_f * math.sin(b_ang)
			H := vec3_cross(W_n, D)
			pg: [3][3]Vec3
			for ui in 0 ..< 3 {
				u := f32(ui) * 0.5
				for vi in 0 ..< 3 {
					v := f32(vi) - 1.0
					pg[ui][vi] = F_c + S * (D * (0.006 + 0.058 * u) + H * (v * (0.004 + 0.032 * u)) + W_n * (0.032 * u - 0.021 * u * u + 0.007 * v * v))
				}
			}
			for ui in 0 ..< 2 {
				rgb := lerp_vec3(throat_c, tip_rgb, (f32(ui) + 0.5) * 0.5)
				cf := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
				cb := Vec4{rgb.x * 0.84, rgb.y * 0.84, rgb.z * 0.84, MAT_MATTE}
				for vi in 0 ..< 2 {
					p00, p10, p11, p01 := pg[ui][vi], pg[ui + 1][vi], pg[ui + 1][vi + 1], pg[ui][vi + 1]
					emit_sheet_2side(m, p00, p10, p11, W_n, cf, cb)
					emit_sheet_2side(m, p00, p11, p01, W_n, cf, cb)
				}
			}
		}
	}

	// 2. Three arching waterfall ferns (8 rachis quads + 6 paired double-sided diamond pinnae each)
	fern_lo := Vec3{0.135, 0.405, 0.185}
	fern_hi := Vec3{0.345, 0.555, 0.225}
	for f in 0 ..< 3 {
		d := f32(f) - 1.0
		D := nature_safe_norm(N + T * (0.82 * d), N)
		H := vec3_cross(Y, D)
		orig_f := Q(R, N, Y, T, S, -0.018, 0.018, 0.105 * d)
		eval_a :: #force_inline proc(orig_f, D, Y: Vec3, S, t: f32) -> Vec3 {
			return orig_f + S * (D * (0.38 * t) + Y * (0.47 * t - 0.54 * t * t))
		}
		prev_l, prev_r: Vec3
		for k in 0 ..= 8 {
			t := f32(k) / 8.0
			P := eval_a(orig_f, D, Y, S, t)
			hw := S * (0.007 - 0.004 * t)
			pl, pr := P - H * hw, P + H * hw
			if k > 0 {
				rgb := lerp_vec3(fern_lo, fern_hi, t)
				cf := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
				cb := Vec4{rgb.x * 0.72, rgb.y * 0.72, rgb.z * 0.72, MAT_MATTE}
				emit_sheet_2side(m, prev_l, pl, pr, Y, cf, cb)
				emit_sheet_2side(m, prev_l, pr, prev_r, Y, cf, cb)
			}
			prev_l, prev_r = pl, pr
		}
		for j in 0 ..< 6 {
			t := 0.19 + 0.135 * f32(j)
			K := eval_a(orig_f, D, Y, S, t)
			l := S * (0.115 - 0.072 * t)
			rgb := lerp_vec3(fern_lo, fern_hi, t)
			cf := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
			cb := Vec4{rgb.x * 0.72, rgb.y * 0.72, rgb.z * 0.72, MAT_MATTE}
			for e in ([2]f32{-1.0, 1.0}) {
				p1 := K + l * (H * (0.46 * e) + D * 0.04)
				p2 := K + l * (H * e + D * 0.43 - Y * 0.12)
				p3 := K + l * (H * (0.46 * e) + D * 0.39)
				emit_sheet_2side(m, K, p1, p2, Y, cf, cb)
				emit_sheet_2side(m, K, p2, p3, Y, cf, cb)
			}
		}
	}

	// 3. Seven trailing emerald moss curtain strands (8 double-sided axial quads each with moisture gloss)
	moss_lo := Vec3{0.028, 0.155, 0.105}
	moss_hi := Vec3{0.055, 0.285, 0.175}
	for j in 0 ..< 7 {
		b_ang := phase + 1.71 * f32(j)
		L := 0.29 + 0.16 * (0.5 + 0.5 * math.sin(b_ang))
		z_off := 0.043 * (f32(j) - 3.0)
		prev_l, prev_r: Vec3
		for k in 0 ..= 8 {
			t := f32(k) / 8.0
			P := Q(R, N, Y, T, S,
				-0.022 + 0.105 * math.sin(math.PI * 0.5 * t) + 0.035 * t,
				-L * t,
				z_off + 0.012 * math.sin(5.0 * t + b_ang) * t,
			)
			hw := S * (0.023 - 0.017 * t)
			pl, pr := P - T * hw, P + T * hw
			if k > 0 {
				rgb := lerp_vec3(moss_lo, moss_hi, t)
				if (k + j) % 3 == 0 {
					rgb += Vec3{0.035, 0.065, 0.048}
				}
				cf := Vec4{min(rgb.x, 0.96), min(rgb.y, 0.96), min(rgb.z, 0.96), MAT_MATTE}
				cb := Vec4{cf.x * 0.74, cf.y * 0.74, cf.z * 0.74, MAT_MATTE}
				emit_sheet_2side(m, prev_l, pl, pr, N, cf, cb)
				emit_sheet_2side(m, prev_l, pr, prev_r, N, cf, cb)
			}
			prev_l, prev_r = pl, pr
		}
	}
}

// Pass-4 Zenith Gleaming 3D Sichuan Dragonfly (Recipe 084):
// Segmented jade-turquoise or amber-honey thorax & 9-ring abdomen, faceted ink head + compound eyes + glints,
// 4 gossamer openwork veined outstretched wings with golden forewing pterostigma (MAT_GLAZED).
@(private="file")
z4_add_hover_dragonfly :: proc(m: ^Mesh_Data, p: Vec3, yaw, bank, k: f32, amber: bool) {
	if k <= 0.05 || !nature_finite3(p) { return }
	U := Vec3{0, 1, 0}
	F := Vec3{math.cos(yaw), 0, math.sin(yaw)}
	R := vec3_cross(F, U)
	B := R * math.cos(bank) + U * math.sin(bank)
	H := U * math.cos(bank) - R * math.sin(bank)

	P :: #force_inline proc(p, F, H, B: Vec3, k, x, y, z: f32) -> Vec3 {
		return p + k * (F * x + H * y + B * z)
	}

	jade   := Vec4{0.035, 0.615, 0.585, MAT_GLAZED}
	honey  := Vec4{0.925, 0.435, 0.075, MAT_GLAZED}
	ink    := Vec4{0.035, 0.105, 0.125, MAT_GLAZED}
	accent := Vec4{0.985, 0.805, 0.345, MAT_GLAZED}
	eye_c  := Vec4{0.055, 0.335, 0.365, MAT_GLAZED}
	glint  := Vec4{0.905, 0.985, 0.955, MAT_GLAZED}
	mem_c  := Vec4{0.705, 0.865, 0.855, MAT_GLAZED}
	vein_c := Vec4{0.225, 0.445, 0.435, MAT_GLAZED}
	body   := amber ? honey : jade

	// Local oriented 4-lat x 8-lon flat-faceted ellipsoid (48 tris, unique poles)
	emit_local_ell :: proc(m: ^Mesh_Data, p, F, H, B: Vec3, k: f32, c, rad: Vec3, col: Vec4) {
		cw := P(p, F, H, B, k, c.x, c.y, c.z)
		sp := P(p, F, H, B, k, c.x, c.y - rad.y, c.z)
		np := P(p, F, H, B, k, c.x, c.y + rad.y, c.z)
		rings: [3][8]Vec3
		for i in 1 ..= 3 {
			a := -math.PI * 0.5 + f32(i) * (math.PI * 0.25)
			ca, sa := math.cos(a), math.sin(a)
			for j in 0 ..< 8 {
				b := f32(j) * (math.PI * 0.25)
				rings[i - 1][j] = P(p, F, H, B, k, c.x + rad.x * ca * math.cos(b), c.y + rad.y * sa, c.z + rad.z * ca * math.sin(b))
			}
		}
		for j in 0 ..< 8 {
			jn := (j + 1) % 8
			// South cap
			cs := (sp + rings[0][j] + rings[0][jn]) / 3.0 - cw
			nature_emit_tri(m, sp, rings[0][j], rings[0][jn], cs, col)
			// North cap
			cn := (np + rings[2][jn] + rings[2][j]) / 3.0 - cw
			nature_emit_tri(m, np, rings[2][jn], rings[2][j], cn, col)
		}
		for r in 0 ..< 2 {
			for j in 0 ..< 8 {
				jn := (j + 1) % 8
				qa, qb, qc, qd := rings[r][j], rings[r + 1][j], rings[r + 1][jn], rings[r][jn]
				ref := (qa + qb + qc + qd) * 0.25 - cw
				nature_emit_tri(m, qa, qb, qc, ref, col)
				nature_emit_tri(m, qa, qc, qd, ref, col)
			}
		}
	}

	// Thorax, head, twin compound eyes + eye glints, and 9 overlapping abdomen segments
	emit_local_ell(m, p, F, H, B, k, {0.000, 0.000, 0.000}, {0.022, 0.013, 0.012}, body)
	emit_local_ell(m, p, F, H, B, k, {0.027, 0.003, 0.000}, {0.012, 0.011, 0.015}, ink)
	for q in ([2]f32{-1.0, 1.0}) {
		emit_local_ell(m, p, F, H, B, k, {0.030, 0.006, q * 0.009}, {0.009, 0.009, 0.008}, eye_c)
		emit_local_ell(m, p, F, H, B, k, {0.034, 0.012, q * 0.012}, {0.0026, 0.0021, 0.0023}, glint)
	}
	for i in 0 ..< 9 {
		t := f32(i) / 8.0
		r := 0.0075 - 0.0036 * t
		c := Vec3{-0.023 - 0.0125 * f32(i), 0.003 * t + 0.009 * t * t, 0}
		seg_col := body
		if i == 2 || i == 6 {
			seg_col = accent
		} else if i == 8 {
			seg_col = ink
		}
		emit_local_ell(m, p, F, H, B, k, c, {0.0082, r, r}, seg_col)
	}

	// 4 gossamer veined outstretched wings (openwork lace membrane + 4-sided diamond tubular veins)
	emit_vein_seg :: proc(m: ^Mesh_Data, a, b, F, H, B: Vec3, rad: f32, col: Vec4) {
		dv := b - a
		if mesh_dot(dv, dv) <= 1e-14 { return }
		D := nature_safe_norm(dv, F)
		S := nature_safe_norm(vec3_cross(D, H), B)
		T := vec3_cross(D, S)
		dirs := [4]Vec3{S, T, -S, -T}
		for s in 0 ..< 4 {
			sn := (s + 1) % 4
			ra0, ra1 := a + dirs[s] * rad, a + dirs[sn] * rad
			rb0, rb1 := b + dirs[s] * rad, b + dirs[sn] * rad
			ref := nature_safe_norm(dirs[s] + dirs[sn], H)
			nature_emit_tri(m, ra0, ra1, rb1, ref, col)
			nature_emit_tri(m, ra0, rb1, rb0, ref, col)
		}
	}

	for q in ([2]f32{-1.0, 1.0}) {
		for f_s in ([2]f32{-1.0, 1.0}) {
			is_fore := f_s > 0
			L := is_fore ? f32(0.143) : f32(0.128)
			w_base := is_fore ? f32(0.014) : f32(0.017)

			W: [13][5]Vec3
			for i in 0 ..= 12 {
				t := f32(i) / 12.0
				st := math.sin(math.PI * t)
				w := w_base * (0.18 + 0.82 * st)
				for j in 0 ..= 4 {
					v := -1.0 + 0.5 * f32(j)
					W[i][j] = P(p, F, H, B, k,
						f_s * (0.010 + 0.030 * t) + w * v,
						0.008 + 0.022 * t + 0.008 * st + 0.0025 * (1.0 - v * v) * st,
						q * (0.006 + L * t),
					)
				}
			}

			// Openwork double-sided gossamer membrane cells (omit (i + 2*j) % 3 == 1 for airy light transmission)
			for i in 0 ..< 12 {
				for j in 0 ..< 4 {
					if (i + 2 * j) % 3 == 1 { continue }
					p00, p10, p11, p01 := W[i][j], W[i + 1][j], W[i + 1][j + 1], W[i][j + 1]
					nature_emit_tri(m, p00, p10, p11, H, mem_c)
					nature_emit_tri(m, p00, p11, p01, H, mem_c)
					nature_emit_tri(m, p00, p11, p10, -H, mem_c)
					nature_emit_tri(m, p00, p01, p11, -H, mem_c)
				}
			}

			// Longitudinal veins (leading v=+1, mid v=0, trailing v=-1) + 4 crossveins
			for i in 0 ..< 12 {
				lead_col := (is_fore && (i == 9 || i == 10)) ? accent : vein_c
				emit_vein_seg(m, W[i][4], W[i + 1][4], F, H, B, 0.00105 * k, lead_col)
				emit_vein_seg(m, W[i][2], W[i + 1][2], F, H, B, 0.00072 * k, vein_c)
				emit_vein_seg(m, W[i][0], W[i + 1][0], F, H, B, 0.00072 * k, vein_c)
			}
			for ci in ([4]int{3, 6, 9, 11}) {
				for j in 0 ..< 4 {
					emit_vein_seg(m, W[ci][j], W[ci][j + 1], F, H, B, 0.00072 * k, vein_c)
				}
			}
		}
	}
}

// Pass-5 Singularity Riverbank Weeping Willow (Recipe 088):
// Furrowed leaning trunk, 5 waterside buttress root fingers (20x8, PR #11 checked),
// 8 primary arched boughs (24x12), 64 drooping curtain tendrils (32x5) &
// 1,536 individually folded 5x3 chartreuse-jade willow leaves/tree cascading over the river!
@(private="file")
z4_add_weeping_willow :: proc(m: ^Mesh_Data, x, side, s: f32, seed: u32) {
	cx, rz, yaw := bridge_frame()
	cz := river_center_z(x)
	e := river_bank_extent(x, cz, side, 8.5, cx, rz, yaw)
	z := cz + side * (e + 0.72)
	if !prop_on_dry_bank(x, z) { return }
	base := Vec3{x, terrain_height(x, z), z}

	// Strict road, bridge, building, Overlook, Spring & traversal exclusions
	if abs(x - road_center_x(z)) < 4.65 { return }
	if dist_xz(base, OVERLOOK_POS) < 5.65 { return }
	if dist_xz(base, SPRING_POS) < 4.20 { return }
	bl := rot_y({x - cx, 0, z - rz}, -yaw)
	if abs(bl.x) < 5.2 && abs(bl.z) < 9.5 { return }
	if abs(x + 3.6) < 4.2 && abs(z - 2.3) < 4.0 { return }
	if abs(x - 16.5) < 5.5 && abs(z - 22.0) < 5.0 { return }

	U := Vec3{0, 1, 0}
	F := Vec3{0, 0, -side}
	X := Vec3{1, 0, 0}
	P :: #force_inline proc(base, X, U, F: Vec3, s, a, b, c: f32) -> Vec3 {
		return base + s * (X * a + U * b + F * c)
	}
	willow_tri_clear :: #force_inline proc(pa, pb, pc: Vec3) -> bool {
		min_x := min(pa.x, min(pb.x, pc.x))
		max_x := max(pa.x, max(pb.x, pc.x))
		min_z := min(pa.z, min(pb.z, pc.z))
		max_z := max(pa.z, max(pb.z, pc.z))
		mx := f32(0.5) * (min_x + max_x)
		mz := f32(0.5) * (min_z + max_z)
		hx := f32(0.5) * (max_x - min_x)
		hz := f32(0.5) * (max_z - min_z)
		return abs(mx - road_center_x(mz)) > f32(3.252) + hx + f32(0.3984) * hz
	}

	bark := Vec4{0.139, 0.104, 0.076, MAT_WOOD}
	moss := Vec4{0.248, 0.365, 0.126, MAT_WOOD}
	bough_col := Vec4{0.172, 0.125, 0.082, MAT_WOOD}
	strand_col := Vec4{0.328, 0.397, 0.108, MAT_WOOD}
	root_col := Vec4{0.115, 0.092, 0.065, MAT_WOOD}

	K := [6]Vec3{
		P(base, X, U, F, s,  0.00, -0.18, 0.00),
		P(base, X, U, F, s, -0.11,  0.48, 0.09),
		P(base, X, U, F, s,  0.08,  1.16, 0.31),
		P(base, X, U, F, s, -0.06,  1.94, 0.63),
		P(base, X, U, F, s,  0.13,  2.68, 0.85),
		P(base, X, U, F, s,  0.24,  3.31, 0.96),
	}
	R := [6]f32{0.43 * s, 0.34 * s, 0.258 * s, 0.203 * s, 0.148 * s, 0.084 * s}

	add_furrowed_trunk_path(m, K[:], R[:], bark, moss, s, 0.0, 1.17, seed, 7, 20, 9, false)
	add_gnarled_buttress_roots(m, base, s, 0.0, seed, bark, moss, 18, 14, false)

	// Shared parallel-transport tube emitter for waterside roots, boughs and curtain tendrils
	emit_willow_tube :: proc(
		m: ^Mesh_Data,
		pts: []Vec3,
		rads: []f32,
		sides: int,
		col: Vec4,
		base_pos: Vec3,
		d_road_base: f32,
		in_ov_base: bool,
		check_root: bool,
	) {
		n := len(pts)
		if n < 2 || sides < 3 { return }
		U_ref := Vec3{0, 1, 0}
		t0 := nature_safe_norm(pts[1] - pts[0], U_ref)
		least := (abs(t0.y) < 0.85) ? U_ref : Vec3{1, 0, 0}
		R_ax := nature_safe_norm(vec3_cross(least, t0), {1, 0, 0})

		tb := u32(len(m.verts))
		for i in 0 ..< n {
			T := nature_safe_norm(pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)], t0)
			if i > 0 {
				rp := R_ax - T * mesh_dot(R_ax, T)
				if mesh_dot(rp, rp) < 1e-6 {
					l_ax := (abs(T.y) < 0.85) ? U_ref : Vec3{1, 0, 0}
					R_ax = nature_safe_norm(vec3_cross(l_ax, T), {1, 0, 0})
				} else {
					R_ax = nature_safe_norm(rp, R_ax)
				}
			}
			S_ax := vec3_cross(T, R_ax)
			rad := max(rads[i], f32(0.002))
			for j in 0 ..< sides {
				th := f32(math.TAU) * f32(j) / f32(sides)
				rn := R_ax * math.cos(th) + S_ax * math.sin(th)
				append(&m.verts, Vertex3D{pts[i] + rn * rad, rn, col, {f32(j) / f32(sides), f32(i) / f32(n - 1)}})
			}
		}
		st := u32(sides)
		for i in 0 ..< n - 1 {
			r0 := tb + u32(i) * st
			r1 := r0 + st
			for j in 0 ..< sides {
				jn := u32((j + 1) % sides)
				ia, ib, ic, id := r0 + u32(j), r0 + jn, r1 + jn, r1 + u32(j)
				pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
				exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
				ok1 := true
				ok2 := true
				if check_root {
					ok1 = !nature_root_tri_blocked(pa, pb, pc, base_pos, d_road_base, in_ov_base)
					ok2 = !nature_root_tri_blocked(pa, pc, pd, base_pos, d_road_base, in_ov_base)
				} else {
					ok1 = willow_tri_clear(pa, pb, pc)
					ok2 = willow_tri_clear(pa, pc, pd)
				}
				if ok1 { nature_push_indexed_tri(m, ia, ib, ic, exp_n) }
				if ok2 { nature_push_indexed_tri(m, ia, ic, id, exp_n) }
			}
		}
	}

	d_road_base := abs(base.x - road_center_x(base.z))
	in_ov_base := dist_xz(base, OVERLOOK_POS) < 5.2

	// 5 waterside buttress root fingers (20 segments x 8 sides, PR #11 checked)
	for j in 0 ..< 5 {
		a := f32(-0.84) + f32(0.42) * f32(j)
		D_r := F * math.cos(a) + X * math.sin(a)
		hr := hash_u32(seed + u32(401 + j))
		r_pts: [21]Vec3
		r_rad: [21]f32
		for r in 0 ..= 20 {
			t := f32(r) / f32(20.0)
			Q := base + s * (D_r * ((f32(1.18) + f32(0.38) * hr) * t) + X * (f32(0.085) * math.sin(f32(math.TAU) * t) * math.sin(a)))
			G_y := rendered_terrain_height(Q.x, Q.z, cx, rz, yaw)
			Q.y = G_y + s * (f32(0.29) * (f32(1.0) - t) * (f32(1.0) - t) + f32(0.094) * math.sin(f32(math.PI) * t) - f32(0.055) * t * t)
			r_pts[r] = Q
			r_rad[r] = s * (f32(0.018) + f32(0.148) * (f32(1.0) - t) * (f32(1.0) - t))
		}
		emit_willow_tube(m, r_pts[:], r_rad[:], 8, root_col, base, d_road_base, in_ov_base, true)
	}

	// 8 primary arched boughs (24x12) -> 8 drooping curtain tendrils each (64/tree, 32x5) ->
	// 24 individually folded 5x3 chartreuse-jade willow leaves/tendril (1,536/tree)!
	for i in 0 ..< 8 {
		a := f32(math.TAU) * f32(i) / f32(8.0) + f32(0.23)
		D := X * math.cos(a) + F * math.sin(a)
		B := vec3_cross(U, D)
		A := K[3 + i % 3]
		L := s * (f32(1.53) + f32(0.34) * hash_u32(seed + u32(i)))

		eval_q :: #force_inline proc(A, D, U, B, F: Vec3, L, s, t: f32) -> Vec3 {
			return A + D * (L * t) + s * (U * (f32(2.14) * t - f32(1.49) * t * t) + B * (f32(0.22) * math.sin(f32(math.PI) * t) + f32(0.045) * math.sin(f32(3.0) * f32(math.PI) * t)) + F * (f32(0.39) * t))
		}
		b_pts: [25]Vec3
		b_rad: [25]f32
		for j in 0 ..= 24 {
			t := f32(j) / f32(24.0)
			b_pts[j] = eval_q(A, D, U, B, F, L, s, t)
			b_rad[j] = s * (f32(0.016) + f32(0.119) * (f32(1.0) - t) * (f32(1.0) - t) + f32(0.009) * math.sin(f32(math.PI) * t))
		}
		emit_willow_tube(m, b_pts[:], b_rad[:], 12, bough_col, base, d_road_base, in_ov_base, false)

		for k in 0 ..< 8 {
			h := hash_u32(seed + u32(31 * i + k + 97))
			q := f32(0.405) + f32(0.085) * f32(k)
			C := eval_q(A, D, U, B, F, L, s, q)
			E := D * math.cos(f32(0.94) * (h - f32(0.5))) + B * math.sin(f32(0.94) * (h - f32(0.5)))
			ph := f32(math.TAU) * h
			H := C.y - (f32(-0.35) + f32(0.115) + f32(0.155) * h)
			if H < f32(0.45) { continue }

			st_pts: [33]Vec3
			st_rad: [33]f32
			for j in 0 ..= 32 {
				t := f32(j) / f32(32.0)
				P_s := C + s * (E * (f32(0.46) * (f32(2.0) * t - t * t)) + F * (f32(0.31) * t * t) + B * (f32(0.071) * t * math.sin(f32(8.0) * t + ph)) + X * (f32(0.049) * t * t * math.sin(ph + f32(2.1) * t)))
				P_s.y += f32(0.22) * s * math.sin(f32(math.PI) * t) - H * t * t
				min_y := max(rendered_terrain_height(P_s.x, P_s.z, cx, rz, yaw) + f32(0.205), f32(-0.235))
				if P_s.y < min_y { P_s.y = min_y }
				st_pts[j] = P_s
				st_rad[j] = s * (f32(0.0032) + f32(0.0098) * (f32(1.0) - t))
			}
			emit_willow_tube(m, st_pts[:], st_rad[:], 5, strand_col, base, d_road_base, in_ov_base, false)

			// 24 alternating individually folded 5x3 lanceolate chartreuse-jade willow leaves
			for l in 0 ..< 24 {
				tl := f32(0.075) + f32(0.039) * f32(l)
				f_idx := clamp(tl * f32(32.0), f32(0.0), f32(31.999))
				i0 := int(f_idx)
				J_anc := lerp_vec3(st_pts[i0], st_pts[min(i0 + 1, 32)], f_idx - f32(i0))
				sg: f32 = (l % 2 == 0) ? 1.0 : -1.0
				g := hash_u32(seed + u32(2903 + 192 * i + 24 * k + l))
				W_l := nature_safe_norm(B * sg + E * (f32(0.18) + f32(0.24) * g), B * sg)

				m_pts: [5]Vec3
				l_pos: [15]Vec3
				l_col: [15]Vec4
				l_uv: [15]Vec2
				leaf_ok := true
				for r in 0 ..< 5 {
					u := f32(r) * f32(0.25)
					M := J_anc + s * (W_l * ((f32(0.098) + f32(0.048) * g) * u) + E * (f32(0.026) * u) - U * ((f32(0.081) + f32(0.035) * g) * u + f32(0.069) * u * u))
					m_pts[r] = M
					hw := s * (f32(0.0011) + f32(0.0128) * math.sin(f32(math.PI) * u))
					base_r := clamp(f32(0.395) + f32(0.205) * g + f32(0.079) * u, f32(0.05), f32(0.95))
					base_g := clamp(f32(0.602) + f32(0.163) * g + f32(0.065) * u, f32(0.05), f32(0.96))
					base_b := clamp(f32(0.107) + f32(0.065) * tl, f32(0.05), f32(0.92))
					for c in 0 ..< 3 {
						v := f32(c) - f32(1.0)
						Vp := M + E * (v * hw) + U * (s * f32(0.0048) * (f32(1.0) - abs(v)) * math.sin(f32(math.PI) * u))
						gy := rendered_terrain_height(Vp.x, Vp.z, cx, rz, yaw)
						Vp.y = max(Vp.y, max(f32(-0.315), gy + f32(0.025)))
						if !nature_finite3(Vp) { leaf_ok = false }
						idx := r * 3 + c
						l_pos[idx] = Vp
						mult: f32 = (c == 1) ? f32(1.09) : f32(1.0)
						l_col[idx] = {
							clamp(base_r * mult, f32(0.05), f32(0.96)),
							clamp(base_g * mult, f32(0.05), f32(0.97)),
							clamp(base_b * mult, f32(0.05), f32(0.92)),
							MAT_MATTE,
						}
						l_uv[idx] = {(v + f32(1.0)) * f32(0.5), u}
					}
				}
				if !leaf_ok || !willow_tri_clear(l_pos[0], l_pos[2], l_pos[13]) { continue }
				lb := u32(len(m.verts))
				for vi in 0 ..< 15 {
					append(&m.verts, Vertex3D{l_pos[vi], {0, 0, 0}, l_col[vi], l_uv[vi]})
				}
				exp_ln := nature_safe_norm(vec3_cross(m_pts[4] - m_pts[0], E), U)
				for r in 0 ..< 4 {
					for c in 0 ..< 2 {
						ia := lb + u32(r * 3 + c)
						ib := ia + 1
						ic := ia + 4
						id := ia + 3
						nature_push_indexed_tri(m, ia, ib, ic, exp_ln, true)
						nature_push_indexed_tri(m, ia, ic, id, exp_ln, true)
					}
				}
				for vi in int(lb) ..< int(lb) + 15 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, exp_ln)
				}
			}
		}
	}
}

// Pass-5 Singularity (Recipe 078): Lush 3D sculpted Sichuan stepped tea-plantation terraces
// following terrain_color contours on both northern (z = -34..+2.7) and far-left Shot-15 southern
// (z = 13.6..20.4) eastern hillsides -- curved mossy chiseled stone retaining walls, dense billowing
// plump emerald tea-bush hedges crowned with bright spring-flush shoots, stone harvest stairs &
// resting woven bamboo tea-picking baskets (strictly clear of 3.25m road, river, Overlook & props).
@(private="file")
s4_add_stepped_tea_terraces :: proc(m: ^Mesh_Data) {
	b_cx, b_rz, b_yaw := bridge_frame()
	U := Vec3{0, 1, 0}

	// Solid world_props.json footprints on eastern hillside (x, z, excl_radius)
	Prop_Disk :: struct { x, z, r: f32 }
	east_props := [?]Prop_Disk{
		{5.0, -30.0, 1.35}, {10.0, -25.0, 1.30}, {15.0, -18.0, 1.35}, {10.0, -4.0, 1.50},
		{12.0, 3.0, 1.35}, {22.5, -15.0, 1.40}, {17.4, -1.6, 1.45}, {22.2, -25.0, 1.35},
		{20.1, -5.2, 1.25}, {10.6, 15.0, 1.45}, {14.8, 2.6, 1.25}, {12.2, 17.8, 1.55},
		{13.4, 3.1, 1.20}, {17.4, 2.1, 1.30}, {5.0, -22.0, 1.55}, {6.42, 3.5, 1.15},
		{9.2, 3.9, 1.35}, {14.2, 16.0, 1.45}, {16.0, 2.9, 1.25}, {5.0, -5.0, 1.50},
		{8.5, -12.0, 1.45}, {6.5, -30.0, 1.25}, {7.0, -24.0, 1.30}, {4.5, -8.0, 1.25},
		{5.5, -27.0, 1.05}, {8.0, -10.0, 1.05}, {11.0, 20.0, 1.05}, {10.9, 21.0, 1.05},
		{12.2, 16.2, 1.25}, {15.2, 17.6, 1.40}, {5.0, -15.0, 1.05}, {9.7, 23.0, 1.10},
		{10.0, 24.0, 1.10},
	}

	terrace_x :: #force_inline proc(k: int, q, z: f32) -> f32 {
		denom := f32(0.416) * (f32(1.0) - f32(0.85) * karst_smooth(f32(14.0), f32(26.0), z))
		return road_center_x(z) + f32(3.4) + (f32(k) + q) / max(denom, f32(0.06))
	}

	terrace_box_ok :: proc(
		mx, mz, hx, hz, b_cx, b_rz, b_yaw: f32,
		props: []Prop_Disk,
		min_river: f32,
	) -> bool {
		if s4_new_nature_aabb_blocked(mx, mz, hx, hz, b_cx, b_rz, b_yaw, f32(3.252), f32(4.20), f32(5.65), min_river) {
			return false
		}
		if !prop_on_dry_bank(mx - hx, mz - hz) || !prop_on_dry_bank(mx + hx, mz - hz) ||
		   !prop_on_dry_bank(mx - hx, mz + hz) || !prop_on_dry_bank(mx + hx, mz + hz) {
			return false
		}
		r_pad := math.sqrt(hx * hx + hz * hz) + f32(0.15)
		for ep in props {
			dx := mx - ep.x
			dz := mz - ep.z
			rr := ep.r + r_pad
			if dx * dx + dz * dz <= rr * rr { return false }
		}
		for pp in PINE_POSITIONS {
			dx := mx - pp.x
			dz := mz - pp.z
			rr := f32(1.25) * pp.z_scale + r_pad
			if dx * dx + dz * dz <= rr * rr { return false }
		}
		for mp in MAPLE_POSITIONS {
			dx := mx - mp.x
			dz := mz - mp.z
			rr := f32(1.30) * mp.scale + r_pad
			if dx * dx + dz * dz <= rr * rr { return false }
		}
		return true
	}

	// Emit a closed 8-point chamfered chiseled stone block (24V / 44T, hard flat bevel normals)
	emit_chisel_block :: proc(
		m: ^Mesh_Data,
		cx, cz: f32,
		T, D: Vec3,
		hl, hd, y_bot, y_mid, y_top: f32,
		col_bot, col_mid, col_top: Vec4,
		b_cx, b_rz, b_yaw: f32,
		level_tread: bool,
	) {
		c_cut := f32(0.036)
		in_top := f32(0.022)
		oct_u := [8]f32{hl - c_cut, hl, hl, hl - c_cut, -(hl - c_cut), -hl, -hl, -(hl - c_cut)}
		oct_v := [8]f32{-hd, -(hd - c_cut), hd - c_cut, hd, hd, hd - c_cut, -(hd - c_cut), -hd}

		h_min := f32(1e9)
		h_max := f32(-1e9)
		if level_tread {
			for sx in ([2]f32{-1.0, 1.0}) {
				for sz in ([2]f32{-1.0, 1.0}) {
					cp := Vec3{cx, 0, cz} + T * (sx * hl) + D * (sz * hd)
					gh := rendered_terrain_height(cp.x, cp.z, b_cx, b_rz, b_yaw)
					if gh < h_min { h_min = gh }
					if gh > h_max { h_max = gh }
				}
			}
		}

		rings: [3][8]Vec3
		for r in 0 ..< 3 {
			ins: f32 = (r == 2) ? in_top : f32(0.0)
			for i in 0 ..< 8 {
				su := oct_u[i] * max(f32(0.2), f32(1.0) - ins / max(hl, f32(0.05)))
				sv := oct_v[i] * max(f32(0.2), f32(1.0) - ins / max(hd, f32(0.05)))
				p := Vec3{cx, 0, cz} + T * su + D * sv
				if level_tread {
					if r == 0 { p.y = h_min + y_bot } else if r == 1 { p.y = h_max + y_mid } else { p.y = h_max + y_top }
				} else {
					gh := rendered_terrain_height(p.x, p.z, b_cx, b_rz, b_yaw)
					if r == 0 { p.y = gh + y_bot } else if r == 1 { p.y = gh + y_mid } else { p.y = gh + y_top }
				}
				rings[r][i] = p
			}
		}

		// Side faces (lower & upper bevel bands)
		for r in 0 ..< 2 {
			col_s := (r == 0) ? col_bot : col_mid
			for i in 0 ..< 8 {
				ni := (i + 1) % 8
				a, b, c, d := rings[r][i], rings[r][ni], rings[r + 1][ni], rings[r + 1][i]
				mid_xz := f32(0.25) * (a + b + c + d) - Vec3{cx, 0, cz}
				exp_n := nature_safe_norm({mid_xz.x, (r == 1) ? f32(0.35) : f32(0.05), mid_xz.z}, {0, 1, 0})
				nature_emit_tri(m, a, b, c, exp_n, col_s)
				nature_emit_tri(m, a, c, d, exp_n, col_s)
			}
		}
		// Top & bottom closed 8-gon fans (6 tris each)
		for i in 1 ..< 7 {
			nature_emit_tri(m, rings[2][0], rings[2][i], rings[2][i + 1], {0, 1, 0}, col_top)
			nature_emit_tri(m, rings[0][0], rings[0][i + 1], rings[0][i], {0, -1, 0}, col_bot)
		}
	}

	// Emit a resting woven bamboo tea-picking basket at (bx, bz)
	emit_tea_basket :: proc(m: ^Mesh_Data, bx, bz, yaw, b_cx, b_rz, b_yaw: f32) {
		by := rendered_terrain_height(bx, bz, b_cx, b_rz, b_yaw)
		O := Vec3{bx, by, bz}
		U := Vec3{0, 1, 0}
		bam_lt := Vec4{0.645, 0.435, 0.195, MAT_WOOD}
		bam_dk := Vec4{0.435, 0.265, 0.095, MAT_WOOD}
		floor_c := Vec4{0.255, 0.155, 0.068, MAT_WOOD}

		// Shell: 20 sectors x 5 rings + dark inset floor
		s_rad := [5]f32{0.145, 0.165, 0.195, 0.215, 0.218}
		s_y := [5]f32{-0.025, 0.045, 0.165, 0.285, 0.315}
		sb := u32(len(m.verts))
		for r in 0 ..< 5 {
			col := (r % 2 == 0) ? bam_lt : bam_dk
			for s in 0 ..< 20 {
				a := yaw + f32(math.TAU) * f32(s) / f32(20.0)
				dn := Vec3{math.cos(a), 0, math.sin(a)}
				append(&m.verts, Vertex3D{O + dn * s_rad[r] + U * s_y[r], dn, col, {f32(s) / f32(20.0), f32(r) / f32(4.0)}})
			}
		}
		for r in 0 ..< 4 {
			for s in 0 ..< 20 {
				sn := (s + 1) % 20
				ia := sb + u32(r * 20 + s)
				ib := sb + u32(r * 20 + sn)
				ic := sb + u32((r + 1) * 20 + sn)
				id := sb + u32((r + 1) * 20 + s)
				en := m.verts[ia].normal + m.verts[ib].normal
				nature_push_indexed_tri(m, ia, ib, ic, en)
				nature_push_indexed_tri(m, ia, ic, id, en)
				// Inner shell facing inward
				nature_push_indexed_tri(m, ia, ic, ib, -en)
				nature_push_indexed_tri(m, ia, id, ic, -en)
			}
		}
		fc := u32(len(m.verts))
		append(&m.verts, Vertex3D{O + U * f32(0.032), U, floor_c, {0.5, 0.5}})
		for s in 0 ..< 20 {
			a := yaw + f32(math.TAU) * f32(s) / f32(20.0)
			append(&m.verts, Vertex3D{O + Vec3{math.cos(a) * f32(0.152), f32(0.032), math.sin(a) * f32(0.152)}, U, floor_c, {0, 0}})
		}
		for s in 0 ..< 20 {
			sn := (s + 1) % 20
			nature_push_indexed_tri(m, fc, fc + 1 + u32(s), fc + 1 + u32(sn), U)
		}

		// Local mini-tube helper for basket hoops, splints, rim & handle
		emit_bsk_tube :: proc(m: ^Mesh_Data, pts: []Vec3, rad: f32, sides: int, closed: bool, col: Vec4) {
			n := len(pts)
			if n < 2 || sides < 3 { return }
			U_r := Vec3{0, 1, 0}
			tb := u32(len(m.verts))
			for i in 0 ..< n {
				ip := closed ? ((i + 1) % n) : min(i + 1, n - 1)
				im := closed ? ((i + n - 1) % n) : max(i - 1, 0)
				T := nature_safe_norm(pts[ip] - pts[im], {1, 0, 0})
				lax := (abs(T.y) < 0.85) ? U_r : Vec3{1, 0, 0}
				R_a := nature_safe_norm(vec3_cross(lax, T), {1, 0, 0})
				S_a := vec3_cross(T, R_a)
				for j in 0 ..< sides {
					th := f32(math.TAU) * f32(j) / f32(sides)
					rn := R_a * math.cos(th) + S_a * math.sin(th)
					append(&m.verts, Vertex3D{pts[i] + rn * rad, rn, col, {f32(j) / f32(sides), f32(i) / f32(n)}})
				}
			}
			segs := closed ? n : (n - 1)
			st := u32(sides)
			for i in 0 ..< segs {
				inext := (i + 1) % n
				r0 := tb + u32(i) * st
				r1 := tb + u32(inext) * st
				for j in 0 ..< sides {
					jn := u32((j + 1) % sides)
					ia, ib, ic, id := r0 + u32(j), r0 + jn, r1 + jn, r1 + u32(j)
					en := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, en)
					nature_push_indexed_tri(m, ia, ic, id, en)
				}
			}
		}

		// 8 interwoven bamboo hoops (40 samples x 4 sides)
		for hp in 0 ..< 8 {
			t := (f32(hp) + f32(0.5)) / f32(8.0)
			hy := lerp_f32(f32(0.03), f32(0.30), t)
			hr := lerp_f32(f32(0.162), f32(0.219), t)
			hpts: [40]Vec3
			for s in 0 ..< 40 {
				a := yaw + f32(math.TAU) * f32(s) / f32(40.0)
				sgn: f32 = ((s + hp) % 2 == 0) ? f32(1.0) : f32(-1.0)
				r_off := hr + f32(0.004) * sgn
				hpts[s] = O + Vec3{math.cos(a) * r_off, hy, math.sin(a) * r_off}
			}
			emit_bsk_tube(m, hpts[:], f32(0.006), 4, true, (hp % 2 == 0) ? bam_lt : bam_dk)
		}
		// 10 vertical bamboo splints (5 stations x 4 sides)
		for sp in 0 ..< 10 {
			a := yaw + f32(math.TAU) * f32(sp) / f32(10.0)
			dn := Vec3{math.cos(a), 0, math.sin(a)}
			spts: [5]Vec3
			for r in 0 ..< 5 {
				spts[r] = O + dn * (s_rad[r] + f32(0.003)) + U * s_y[r]
			}
			emit_bsk_tube(m, spts[:], f32(0.0055), 4, false, bam_dk)
		}
		// Thick top bamboo rim (24x6)
		rim_pts: [24]Vec3
		for s in 0 ..< 24 {
			a := yaw + f32(math.TAU) * f32(s) / f32(24.0)
			rim_pts[s] = O + Vec3{math.cos(a) * f32(0.219), f32(0.316), math.sin(a) * f32(0.219)}
		}
		emit_bsk_tube(m, rim_pts[:], f32(0.012), 6, true, bam_lt)
		// Arched woven carrying handle (12x5)
		hdl_pts: [13]Vec3
		hd_dir := Vec3{math.cos(yaw), 0, math.sin(yaw)}
		for s in 0 ..= 12 {
			t := f32(s) / f32(12.0)
			th := f32(math.PI) * t
			hdl_pts[s] = O + hd_dir * (f32(0.218) * math.cos(th)) + U * (f32(0.315) + f32(0.215) * math.sin(th))
		}
		emit_bsk_tube(m, hdl_pts[:], f32(0.009), 5, false, bam_dk)
	}

	// Reserve basket spots before planting hedges
	Basket_Cand :: struct { k: int, z: f32 }
	basket_cands := [6]Basket_Cand{
		{2, -24.85}, {4, -26.83}, {3, -7.17}, {5, -9.15},
		{2, 16.32}, {3, 19.04},
	}
	basket_pos: [6]Vec2
	basket_ok: [6]bool
	for bc, bi in basket_cands {
		bx := terrace_x(bc.k, f32(-0.18), bc.z)
		min_riv := (bc.z > f32(10.0)) ? f32(5.80) : f32(6.60)
		if terrace_box_ok(bx, bc.z, f32(0.42), f32(0.42), b_cx, b_rz, b_yaw, east_props[:], min_riv) {
			basket_pos[bi] = {bx, bc.z}
			basket_ok[bi] = true
		}
	}

	// Emit 2 stepped stone harvest stairways in harvest alleys z0 in {-25.84, -8.16}
	for z0 in ([2]f32{-25.84, -8.16}) {
		for i in 0 ..< 24 {
			sx := road_center_x(z0) + f32(5.30) + f32(0.405) * f32(i)
			if !terrace_box_ok(sx, z0, f32(0.24), f32(0.50), b_cx, b_rz, b_yaw, east_props[:], f32(6.60)) {
				continue
			}
			scol := Vec4{0.425, 0.435, 0.355, MAT_MATTE}
			sbot := Vec4{0.310, 0.318, 0.258, MAT_MATTE}
			emit_chisel_block(
				m, sx, z0, {0, 0, 1}, {1, 0, 0},
				f32(0.482), f32(0.218), f32(-0.085), f32(0.012), f32(0.035),
				sbot, scol, scol, b_cx, b_rz, b_yaw, true,
			)
		}
	}

	// Plant curved terrace retaining walls + billowing emerald tea-bush hedges across BOTH:
	// Pass 0: Northern eastern hillside (k=1..5, z=-34.0..+2.72)
	// Pass 1: Southern far-left Shot-15 eastern hillside (k=1..4, z=13.6..20.4)
	ring_rad := [5]f32{0.61, 0.94, 1.00, 0.83, 0.39}
	ring_ht  := [5]f32{-0.055, 0.235, 0.455, 0.625, 0.715}
	ring_rgb := [5]Vec3{
		{0.045, 0.145, 0.062},
		{0.055, 0.235, 0.085},
		{0.075, 0.335, 0.105},
		{0.135, 0.435, 0.115},
		{0.245, 0.535, 0.145},
	}

	for pass in 0 ..< 2 {
		k_max := (pass == 0) ? 5 : 4
		j_max := (pass == 0) ? 28 : 6
		z_start := (pass == 0) ? f32(-34.0) : f32(13.6)
		min_riv := (pass == 0) ? f32(6.60) : f32(5.80)

		for k in 1 ..= k_max {
			for j in 0 ..< j_max {
				z := z_start + f32(1.36) * f32(j)
				if abs(z + f32(25.84)) < f32(0.75) || abs(z + f32(8.16)) < f32(0.75) {
					continue
				}
				seed := u32(78000 + pass * 11000 + k * 101 + j * 997)
				xm := terrace_x(k, f32(0.24), z)
				if !terrace_box_ok(xm, z, f32(0.88), f32(0.72), b_cx, b_rz, b_yaw, east_props[:], min_riv) {
					continue
				}
				// Respect reserved basket disks
				hit_bsk := false
				for bi in 0 ..< 6 {
					if basket_ok[bi] {
						dx := xm - basket_pos[bi].x
						dz := z - basket_pos[bi].y
						if dx * dx + dz * dz < f32(0.76) * f32(0.76) {
							hit_bsk = true
							break
						}
					}
				}
				if hit_bsk { continue }

				dx_t := terrace_x(k, f32(0.0), z + f32(0.05)) - terrace_x(k, f32(0.0), z - f32(0.05))
				T := nature_safe_norm({dx_t, 0, f32(0.10)}, {0, 0, 1})
				D := Vec3{T.z, 0, -T.x}

				// 1. Curved chiseled stone retaining wall: 2 courses x 2 staggered blocks + upper moss drapes
				for c in 0 ..< 2 {
					for b in 0 ..< 2 {
						zc := z - f32(0.34) + f32(0.68) * f32(b) + f32(0.12) * f32(c)
						xc := terrace_x(k, f32(0.48), zc)
						if !terrace_box_ok(xc, zc, f32(0.22), f32(0.36), b_cx, b_rz, b_yaw, east_props[:], min_riv) {
							continue
						}
						mult := f32(0.83) + f32(0.24) * hash_u32(seed + u32(b + 2 * c))
						s_rgb := Vec3{0.345, 0.365, 0.285} * mult
						c_top := Vec4{clamp(s_rgb.x, 0.05, 0.92), clamp(s_rgb.y, 0.05, 0.92), clamp(s_rgb.z, 0.05, 0.92), MAT_MATTE}
						c_bot := Vec4{clamp(s_rgb.x * f32(0.72), 0.04, 0.90), clamp(s_rgb.y * f32(0.72), 0.04, 0.90), clamp(s_rgb.z * f32(0.72), 0.04, 0.90), MAT_MATTE}
						yb := f32(-0.115) + f32(0.165) * f32(c)
						emit_chisel_block(
							m, xc, zc, T, D,
							f32(0.3325), f32(0.1425), yb, yb + f32(0.155), yb + f32(0.185),
							c_bot, c_top, c_top, b_cx, b_rz, b_yaw, false,
						)
						// Upper course moss cap draping downhill lip (6x3 = 18V / 20T)
						if c == 1 {
							mt := hash_u32(seed + u32(31 + b * 7))
							m_rgb := lerp_vec3({0.185, 0.335, 0.092}, {0.375, 0.495, 0.135}, mt)
							m_col := Vec4{m_rgb.x, m_rgb.y, m_rgb.z, MAT_MATTE}
							mb := u32(len(m.verts))
							for si in 0 ..< 6 {
								u := f32(si) / f32(5.0) - f32(0.5)
								for ti in 0 ..< 3 {
									v := f32(ti) / f32(2.0) - f32(0.5)
									mp := Vec3{xc, 0, zc} + T * (u * f32(0.62)) + D * (v * f32(0.28))
									gh := rendered_terrain_height(mp.x, mp.z, b_cx, b_rz, b_yaw)
									drape: f32 = (ti == 0) ? f32(-0.047) : f32(0.009)
									mp.y = gh + yb + f32(0.185) + drape
									mn := (ti == 0) ? nature_safe_norm(U * f32(0.55) - D * f32(0.83), U) : U
									append(&m.verts, Vertex3D{mp, mn, m_col, {u + f32(0.5), v + f32(0.5)}})
								}
							}
							for si in 0 ..< 5 {
								for ti in 0 ..< 2 {
									ia := mb + u32(si * 3 + ti)
									ib := ia + 1
									ic := ia + 4
									id := ia + 3
									nature_push_indexed_tri(m, ia, ib, ic, U)
									nature_push_indexed_tri(m, ia, ic, id, U)
								}
							}
						}
					}
				}

				// 2. Two overlapping plump emerald tea-bush cushions + 8 spring-flush shoots each
				q_offs := [2]f32{0.055, 0.235}
				z_offs := [2]f32{-0.105, 0.105}
				h_scls := [2]f32{1.00, 0.89}
				for ci in 0 ..< 2 {
					zc := z + z_offs[ci]
					xc := terrace_x(k, q_offs[ci], zc)
					if !terrace_box_ok(xc, zc, f32(0.45), f32(0.68), b_cx, b_rz, b_yaw, east_props[:], min_riv) {
						continue
					}
					C := Vec3{xc, 0, zc}
					hs := h_scls[ci]
					cb := u32(len(m.verts))
					ring3_pos: [12]Vec3
					for ri in 0 ..< 5 {
						c_ring := Vec4{ring_rgb[ri].x, ring_rgb[ri].y, ring_rgb[ri].z, MAT_MATTE}
						for ai in 0 ..< 12 {
							a := f32(math.TAU) * f32(ai) / f32(12.0)
							r := ring_rad[ri] * (f32(1.0) + f32(0.055) * math.sin(f32(5.0) * a + f32(k)) + f32(0.035) * math.cos(f32(3.0) * a + f32(j)))
							vp := C + D * (f32(0.415) * r * math.cos(a)) + T * (f32(0.815) * r * math.sin(a))
							vp.y = rendered_terrain_height(vp.x, vp.z, b_cx, b_rz, b_yaw) + ring_ht[ri] * hs
							append(&m.verts, Vertex3D{vp, {0, 0, 0}, c_ring, {f32(ai) / f32(12.0), f32(ri) / f32(5.0)}})
							if ri == 3 { ring3_pos[ai] = vp }
						}
					}
					apex_idx := u32(len(m.verts))
					apex_p := Vec3{xc, rendered_terrain_height(xc, zc, b_cx, b_rz, b_yaw) + f32(0.748) * hs, zc}
					append(&m.verts, Vertex3D{apex_p, {0, 0, 0}, {0.265, 0.565, 0.155, MAT_MATTE}, {0.5, 1.0}})

					for ri in 0 ..< 4 {
						for ai in 0 ..< 12 {
							an := (ai + 1) % 12
							ia := cb + u32(ri * 12 + ai)
							ib := cb + u32(ri * 12 + an)
							ic := cb + u32((ri + 1) * 12 + an)
							id := cb + u32((ri + 1) * 12 + ai)
							mid_c := f32(0.25) * (m.verts[ia].pos + m.verts[ib].pos + m.verts[ic].pos + m.verts[id].pos)
							exp_n := nature_safe_norm({mid_c.x - xc, f32(0.35) + f32(0.20) * f32(ri), mid_c.z - zc}, U)
							nature_push_indexed_tri(m, ia, ib, ic, exp_n, true)
							nature_push_indexed_tri(m, ia, ic, id, exp_n, true)
						}
					}
					for ai in 0 ..< 12 {
						an := (ai + 1) % 12
						ia := cb + u32(4 * 12 + ai)
						ib := cb + u32(4 * 12 + an)
						nature_push_indexed_tri(m, ia, ib, apex_idx, U, true)
					}
					for vi in int(cb) ..= int(apex_idx) {
						vp := m.verts[vi].pos
						fb := nature_safe_norm({vp.x - xc, f32(0.55), vp.z - zc}, U)
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
					}

					// 8 tender bright spring-flush shoots per cushion on ring 3 (paired folded lanceolate leaves)
					c_root := Vec4{0.155, 0.385, 0.075, MAT_MATTE}
					c_mid  := Vec4{0.435, 0.665, 0.145, MAT_MATTE}
					c_tip  := Vec4{0.645, 0.795, 0.225, MAT_MATTE}
					for sh in 0 ..< 8 {
						ai := (5 * sh + 3 * k + j + ci * 2) % 12
						a := f32(math.TAU) * f32(ai) / f32(12.0)
						in_dir := nature_safe_norm({xc - ring3_pos[ai].x, f32(-0.45), zc - ring3_pos[ai].z}, -U)
						root_p := ring3_pos[ai] + in_dir * f32(0.018)
						for sgn in ([2]f32{-1.0, 1.0}) {
							F_l := nature_safe_norm(U * f32(0.72) + D * (f32(0.48) * sgn) + T * (f32(0.35) * math.sin(a)), U)
							W_l := nature_safe_norm(vec3_cross(U, F_l), T)
							v0 := root_p
							v1 := root_p + F_l * f32(0.053) - W_l * f32(0.023)
							v2 := root_p + F_l * f32(0.053) + W_l * f32(0.023)
							v3 := root_p + F_l * f32(0.059) + U * f32(0.013)
							v4 := root_p + F_l * f32(0.112)
							v5 := root_p + F_l * f32(0.088) + U * f32(0.009)
							ln_l := nature_safe_norm(U + F_l * f32(0.25) - W_l * f32(0.22), U)
							ln_r := nature_safe_norm(U + F_l * f32(0.25) + W_l * f32(0.22), U)
							nature_emit_tri_smooth(m, v0, v1, v3, U, ln_l, U, c_root, c_mid, c_mid)
							nature_emit_tri_smooth(m, v0, v3, v2, U, U, ln_r, c_root, c_mid, c_mid)
							nature_emit_tri_smooth(m, v1, v5, v3, ln_l, U, U, c_mid, c_tip, c_mid)
							nature_emit_tri_smooth(m, v3, v5, v2, U, U, ln_r, c_mid, c_tip, c_mid)
							nature_emit_tri_smooth(m, v1, v4, v5, ln_l, U, U, c_mid, c_tip, c_tip)
							nature_emit_tri_smooth(m, v5, v4, v2, U, U, ln_r, c_tip, c_tip, c_mid)
						}
					}
				}
			}
		}
	}

	// Emit accepted resting woven bamboo tea-picking baskets
	for bi in 0 ..< 6 {
		if basket_ok[bi] {
			emit_tea_basket(m, basket_pos[bi].x, basket_pos[bi].y, f32(bi) * f32(1.13) + f32(0.45), b_cx, b_rz, b_yaw)
		}
	}
}

// Pass-5 Singularity (Recipe 079 + targeted Shots 02/06/12 hillside blooms):
// Wild Sichuan mountain rhododendron & rose/crimson/ivory/blush cliff azalea shrubs
// across the slopes behind Northern Pass (06), left of bridge (02), right of Inn (12),
// and framing valley hillsides (hard cap 60 shrubs, strict 3.25m road & Overlook/Spring exclusions).
@(private="file")
s4_add_hillside_rhododendrons_azaleas :: proc(m: ^Mesh_Data, b_cx, b_rz, b_yaw: f32) {
	seeds := [16]Vec2{
		{-10.0, -30.0}, {10.0, -29.0}, {-12.0, -23.0}, {13.0, -23.0},
		{-10.0, -15.0}, {-9.0, -8.0},  {10.0, -9.0},   {-11.0, -3.0},
		{11.0, -3.0},   {10.0, 16.0},  {-7.0, 23.0},   {-13.0, 28.0},
		{-2.8, 16.8},   {-11.2, -42.5}, {6.8, -42.0},  {22.2, 35.8},
	}
	palettes := [5]Vec3{
		{0.923, 0.227, 0.395}, // rose
		{0.923, 0.227, 0.395}, // rose
		{0.682, 0.043, 0.112}, // crimson
		{0.984, 0.891, 0.734}, // ivory
		{0.963, 0.476, 0.568}, // blush
	}
	Y := Vec3{0, 1, 0}
	acc_pos: [60]Vec2
	acc_cnt := 0

	for sd, si in seeds {
		if acc_cnt >= 60 { break }
		seed_acc := 0
		max_per_seed := (si >= 12) ? 4 : 5
		for j in 0 ..< 24 {
			if seed_acc >= max_per_seed || acc_cnt >= 60 { break }
			a := f32(2.39996323) * f32(j) + f32(0.71) * f32(si)
			r := f32(0.68) * math.sqrt(f32(j))
			x := sd.x + r * math.cos(a)
			z := sd.y + r * math.sin(a)

			if x < TERRAIN_MIN_X + f32(1.5) || x > TERRAIN_MAX_X - f32(1.5) ||
			   z < TERRAIN_MIN_Z + f32(1.5) || z > TERRAIN_MAX_Z - f32(1.5) {
				continue
			}
			// Separation from previously placed shrubs
			too_close := false
			for ai in 0 ..< acc_cnt {
				dx := x - acc_pos[ai].x
				dz := z - acc_pos[ai].y
				if dx * dx + dz * dz < f32(1.12) * f32(1.12) {
					too_close = true
					break
				}
			}
			if too_close { continue }

			B := Vec3{x, rendered_terrain_height(x, z, b_cx, b_rz, b_yaw), z}
			if !nature_finite3(B) || !prop_on_dry_bank(x, z) { continue }
			N := nature_safe_norm({
				rendered_terrain_height(x - f32(0.18), z, b_cx, b_rz, b_yaw) - rendered_terrain_height(x + f32(0.18), z, b_cx, b_rz, b_yaw),
				f32(0.36),
				rendered_terrain_height(x, z - f32(0.18), b_cx, b_rz, b_yaw) - rendered_terrain_height(x, z + f32(0.18), b_cx, b_rz, b_yaw),
			}, Y)
			if N.y <= f32(0.58) || N.y >= f32(0.985) { continue }

			// Strict road (4.65m > 3.25 + 0.90*1.3984), river, Overlook, Spring, bridge, building & tree exclusions
			if abs(z - river_center_z(x)) < f32(6.5) { continue }
			if z > f32(0.0) && z < f32(15.0) { continue }
			if abs(x - road_center_x(z)) <= f32(4.65) { continue }
			if dist_xz(B, OVERLOOK_POS) <= f32(5.65) { continue }
			if dist_xz(B, SPRING_POS) <= f32(5.0) { continue }
			if x >= f32(1.15) && x <= f32(11.25) && z >= f32(-21.65) && z <= f32(-12.35) { continue }
			if x < f32(-9.0) && z > f32(12.0) && z < f32(21.0) { continue }
			if x > f32(10.0) && z > f32(16.0) && z < f32(28.0) { continue }
			if s4_new_nature_aabb_blocked(x, z, f32(0.92), f32(0.92), b_cx, b_rz, b_yaw, f32(3.252), f32(4.90), f32(5.65), f32(6.50)) {
				continue
			}
			// Keep clear of hero pine/maple trunks
			tree_hit := false
			for pp in PINE_POSITIONS {
				if dist_xz(B, {pp.x, 0, pp.z}) < f32(1.85) { tree_hit = true; break }
			}
			for mp in MAPLE_POSITIONS {
				if dist_xz(B, {mp.x, 0, mp.z}) < f32(1.85) { tree_hit = true; break }
			}
			if tree_hit { continue }

			S := f32(0.78) + f32(0.20) * math.sin(f32(1.73) * f32(si) + f32(2.31) * f32(j))
			phase := a + f32(0.37)
			U_ax := nature_safe_norm(vec3_cross(N, {0, 0, 1}), {1, 0, 0})
			V_ax := vec3_cross(N, U_ax)
			pal_rgb := palettes[(si + j) % 5]

			v_snap := len(m.verts)
			i_snap := len(m.indices)
			shrub_ok := true

			// 3 branching stems per shrub
			for k in 0 ..< 3 {
				q := phase + f32(2.0943951) * f32(k)
				D_s := U_ax * math.cos(q) + V_ax * math.sin(q)
				T_s := vec3_cross(N, D_s)
				A_s := nature_safe_norm(Y * f32(0.72) + N * f32(0.28), Y)

				eval_c :: #force_inline proc(B, A_s, D_s, T_s: Vec3, S, t: f32) -> Vec3 {
					return B + S * (A_s * (f32(0.64) * t - f32(0.055)) + D_s * (f32(0.31) * t * t + f32(0.045) * math.sin(f32(6.283185) * t)) + T_s * (f32(0.062) * math.sin(f32(4.712389) * t)))
				}
				eval_dc :: #force_inline proc(A_s, D_s, T_s: Vec3, S, t: f32) -> Vec3 {
					return S * (A_s * f32(0.64) + D_s * (f32(0.62) * t + f32(0.045) * f32(6.283185) * math.cos(f32(6.283185) * t)) + T_s * (f32(0.062) * f32(4.712389) * math.cos(f32(4.712389) * t)))
				}

				// Stem: 5 axial x 6 radial
				sb := u32(len(m.verts))
				for ri in 0 ..< 5 {
					t := f32(ri) / f32(4.0)
					cp := eval_c(B, A_s, D_s, T_s, S, t)
					tang := nature_safe_norm(eval_dc(A_s, D_s, T_s, S, t), A_s)
					E_a := nature_safe_norm(vec3_cross(tang, T_s), D_s)
					F_a := vec3_cross(tang, E_a)
					s_rgb := lerp_vec3({0.143, 0.079, 0.053}, {0.292, 0.164, 0.097}, t)
					s_col := Vec4{s_rgb.x, s_rgb.y, s_rgb.z, MAT_WOOD}
					for sr in 0 ..< 6 {
						th := f32(math.TAU) * f32(sr) / f32(6.0)
						rn := E_a * math.cos(th) + F_a * math.sin(th)
						rad := S * (f32(0.024) - f32(0.017) * t) * (f32(1.0) + f32(0.11) * math.cos(f32(3.0) * th))
						vp := cp + rn * rad
						if !nature_finite3(vp) || dist_xz(vp, B) > f32(0.90) { shrub_ok = false }
						append(&m.verts, Vertex3D{vp, rn, s_col, {f32(sr) / f32(6.0), t}})
					}
				}
				for ri in 0 ..< 4 {
					for sr in 0 ..< 6 {
						sn := (sr + 1) % 6
						ia := sb + u32(ri * 6 + sr)
						ib := sb + u32(ri * 6 + sn)
						ic := sb + u32((ri + 1) * 6 + sn)
						id := sb + u32((ri + 1) * 6 + sr)
						en := m.verts[ia].normal + m.verts[ib].normal
						nature_push_indexed_tri(m, ia, ib, ic, en)
						nature_push_indexed_tri(m, ia, ic, id, en)
					}
				}

				// 6 glossy evergreen leaves/stem (3x3 double-sided grids)
				for lh in 0 ..< 6 {
					tl := f32(0.56) + f32(0.073) * f32(lh)
					bl_a := q + f32(2.399963) * f32(lh)
					R_l := U_ax * math.cos(bl_a) + V_ax * math.sin(bl_a)
					W_l := vec3_cross(N, R_l)
					O_l := eval_c(B, A_s, D_s, T_s, S, tl)
					l_pts: [9]Vec3
					for ui in 0 ..< 3 {
						u := f32(ui) * f32(0.5)
						for vi in 0 ..< 3 {
							v := f32(vi) - f32(1.0)
							lp := O_l + S * (R_l * (f32(0.182) * u) + W_l * (v * (f32(0.006) + f32(0.042) * math.sin(f32(math.PI) * u))) + N * (f32(0.054) * math.sin(f32(math.PI) * u) + f32(0.023) * u - f32(0.013) * abs(v)))
							if !nature_finite3(lp) || dist_xz(lp, B) > f32(0.90) { shrub_ok = false }
							l_pts[ui * 3 + vi] = lp
						}
					}
					for face in 0 ..< 2 {
						lb := u32(len(m.verts))
						exp_n := (face == 0) ? N : -N
						for ui in 0 ..< 3 {
							for vi in 0 ..< 3 {
								lc: Vec4
								if face == 1 {
									lc = {0.066, 0.155, 0.083, MAT_MATTE}
								} else if vi == 1 {
									lc = {0.104, 0.286, 0.137, MAT_MATTE}
								} else {
									lc = {0.026, 0.112, 0.063, MAT_MATTE}
								}
								append(&m.verts, Vertex3D{l_pts[ui * 3 + vi], {0, 0, 0}, lc, {f32(vi) * f32(0.5), f32(ui) * f32(0.5)}})
							}
						}
						for ui in 0 ..< 2 {
							for vi in 0 ..< 2 {
								ia := lb + u32(ui * 3 + vi)
								ib := ia + 1
								ic := ia + 4
								id := ia + 3
								if face == 0 {
									nature_push_indexed_tri(m, ia, ib, ic, exp_n, true)
									nature_push_indexed_tri(m, ia, ic, id, exp_n, true)
								} else {
									nature_push_indexed_tri(m, ia, ic, ib, exp_n, true)
									nature_push_indexed_tri(m, ia, id, ic, exp_n, true)
								}
							}
						}
						for vi in int(lb) ..< int(lb) + 9 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, exp_n)
						}
					}
				}

				// 3 blooming 5-petal florets per stem + pedicels + golden pollen cones
				C1 := eval_c(B, A_s, D_s, T_s, S, f32(1.0))
				for fl in 0 ..< 3 {
					bf := q + f32(math.TAU) * f32(fl) / f32(3.0)
					R_f := U_ax * math.cos(bf) + V_ax * math.sin(bf)
					K_f := nature_safe_norm(A_s * f32(0.82) + R_f * f32(0.54), A_s)
					G_f := nature_safe_norm(vec3_cross(K_f, R_f), U_ax)
					J_f := vec3_cross(K_f, G_f)
					O_f := C1 + S * (R_f * f32(0.049) + A_s * f32(0.018))
					if !nature_finite3(O_f) || dist_xz(O_f, B) > f32(0.90) { shrub_ok = false }

					// 3-sided tapered pedicel C1 -> O_f
					ped_dir := nature_safe_norm(O_f - C1, A_s)
					p_e := nature_safe_norm(vec3_cross(ped_dir, G_f), J_f)
					p_f := vec3_cross(ped_dir, p_e)
					ped_b := u32(len(m.verts))
					ped_c := Vec4{0.245, 0.145, 0.088, MAT_WOOD}
					for pr in 0 ..< 2 {
						pc := (pr == 0) ? C1 : O_f
						prad := S * ((pr == 0) ? f32(0.006) : f32(0.004))
						for ps in 0 ..< 3 {
							th := f32(math.TAU) * f32(ps) / f32(3.0)
							rn := p_e * math.cos(th) + p_f * math.sin(th)
							append(&m.verts, Vertex3D{pc + rn * prad, rn, ped_c, {0, f32(pr)}})
						}
					}
					for ps in 0 ..< 3 {
						psn := (ps + 1) % 3
						ia := ped_b + u32(ps)
						ib := ped_b + u32(psn)
						ic := ped_b + u32(3 + psn)
						id := ped_b + u32(3 + ps)
						en := m.verts[ia].normal + m.verts[ib].normal
						nature_push_indexed_tri(m, ia, ib, ic, en)
						nature_push_indexed_tri(m, ia, ic, id, en)
					}

					// 5 cupped double-sided petals (3x2 grid)
					for pt in 0 ..< 5 {
						dp := f32(math.TAU) * f32(pt) / f32(5.0) + f32(0.22) * f32(fl)
						X_p := G_f * math.cos(dp) + J_f * math.sin(dp)
						Z_p := vec3_cross(K_f, X_p)
						p_pts: [6]Vec3
						p_cols: [6]Vec4
						for ui in 0 ..< 3 {
							u := f32(ui) * f32(0.5)
							rgb := lerp_vec3({0.453, 0.072, 0.109}, pal_rgb, math.sqrt(u))
							if pt == 0 && ui == 1 {
								rgb += Vec3{0.045, 0.023, 0.008}
							}
							p_c := Vec4{clamp(rgb.x, 0.02, 0.99), clamp(rgb.y, 0.02, 0.99), clamp(rgb.z, 0.02, 0.99), MAT_MATTE}
							for vi in 0 ..< 2 {
								v: f32 = (vi == 0) ? f32(-1.0) : f32(1.0)
								pp := O_f + S * (X_p * (f32(0.012) + f32(0.059) * u) + Z_p * (v * (f32(0.007) + f32(0.022) * math.sin(f32(2.24) * u))) + K_f * (f32(0.046) * u - f32(0.022) * u * u + f32(0.007) * v * v * u))
								if !nature_finite3(pp) || dist_xz(pp, B) > f32(0.90) { shrub_ok = false }
								p_pts[ui * 2 + vi] = pp
								p_cols[ui * 2 + vi] = p_c
							}
						}
						for face in 0 ..< 2 {
							pb := u32(len(m.verts))
							exp_n := (face == 0) ? K_f : -K_f
							for idx in 0 ..< 6 {
								append(&m.verts, Vertex3D{p_pts[idx], {0, 0, 0}, p_cols[idx], {f32(idx % 2), f32(idx / 2) * f32(0.5)}})
							}
							for ui in 0 ..< 2 {
								ia := pb + u32(ui * 2)
								ib := ia + 1
								ic := ia + 3
								id := ia + 2
								if face == 0 {
									nature_push_indexed_tri(m, ia, ib, ic, exp_n, true)
									nature_push_indexed_tri(m, ia, ic, id, exp_n, true)
								} else {
									nature_push_indexed_tri(m, ia, ic, ib, exp_n, true)
									nature_push_indexed_tri(m, ia, id, ic, exp_n, true)
								}
							}
							for vi in int(pb) ..< int(pb) + 6 {
								m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, exp_n)
							}
						}
					}

					// Golden pollen cone (5 radial tris)
					pol_c := Vec4{0.973, 0.615, 0.109, MAT_MATTE}
					pol_b := u32(len(m.verts))
					apex_p := O_f + K_f * (f32(0.034) * S)
					append(&m.verts, Vertex3D{apex_p, K_f, pol_c, {0.5, 1.0}})
					for ps in 0 ..< 5 {
						th := f32(math.TAU) * f32(ps) / f32(5.0)
						rn := G_f * math.cos(th) + J_f * math.sin(th)
						append(&m.verts, Vertex3D{O_f + rn * (f32(0.013) * S), nature_safe_norm(rn + K_f * f32(0.5), K_f), pol_c, {f32(ps) / f32(5.0), 0.0}})
					}
					for ps in 0 ..< 5 {
						psn := (ps + 1) % 5
						ia := pol_b + 1 + u32(ps)
						ib := pol_b + 1 + u32(psn)
						en := nature_safe_norm(m.verts[ia].normal + m.verts[ib].normal + K_f, K_f)
						nature_push_indexed_tri(m, ia, ib, pol_b, en)
					}
				}
			}

			if !shrub_ok {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
				continue
			}
			acc_pos[acc_cnt] = {x, z}
			acc_cnt += 1
			seed_acc += 1
		}
	}
}

// Pass-5 Singularity (Recipe 081): 6 hollow mossy fallen cedar logs sprouting tiered orange-ochre
// bracket shelf-fungi & woodland ferns + weathered dry-laid mossy hillside stone boundary walls,
// with strict atomic preflight clearance & outward relocation fallback.
@(private="file")
s4_add_mossy_fallen_logs_walls :: proc(m: ^Mesh_Data) {
	b_cx, b_rz, b_yaw := bridge_frame()
	Y := Vec3{0, 1, 0}

	footprint_clear :: proc(m: ^Mesh_Data, v_start: int, b_cx, b_rz, b_yaw: f32) -> bool {
		if len(m.verts) <= v_start { return false }
		min_x, max_x := f32(1e9), f32(-1e9)
		min_z, max_z := f32(1e9), f32(-1e9)
		for vi in v_start ..< len(m.verts) {
			vp := m.verts[vi].pos
			if !nature_finite3(vp) { return false }
			if vp.x < min_x { min_x = vp.x }
			if vp.x > max_x { max_x = vp.x }
			if vp.z < min_z { min_z = vp.z }
			if vp.z > max_z { max_z = vp.z }
		}
		mx := f32(0.5) * (min_x + max_x)
		mz := f32(0.5) * (min_z + max_z)
		hx := f32(0.5) * (max_x - min_x) + f32(0.18)
		hz := f32(0.5) * (max_z - min_z) + f32(0.18)
		if s4_new_nature_aabb_blocked(mx, mz, hx, hz, b_cx, b_rz, b_yaw, f32(3.252), f32(4.40), f32(5.75), f32(6.70)) {
			return false
		}
		if !prop_on_dry_bank(min_x, min_z) || !prop_on_dry_bank(max_x, min_z) ||
		   !prop_on_dry_bank(min_x, max_z) || !prop_on_dry_bank(max_x, max_z) ||
		   !prop_on_dry_bank(mx, mz) {
			return false
		}
		r_pad := math.sqrt(hx * hx + hz * hz) + f32(0.36)
		for pp in PINE_POSITIONS {
			if dist_xz({mx, 0, mz}, {pp.x, 0, pp.z}) < f32(0.95) + r_pad { return false }
		}
		for mp in MAPLE_POSITIONS {
			if dist_xz({mx, 0, mz}, {mp.x, 0, mp.z}) < f32(0.95) + r_pad { return false }
		}
		return true
	}

	// 1. Six hollow mossy fallen cedar logs with bracket shelf-fungi & woodland ferns
	log_seeds := [6][5]f32{
		{-9.80, -33.20,  0.41, 3.12, 0.265},
		{ 2.90, -30.40, -0.57, 2.68, 0.225},
		{-10.60, -22.80, -0.32, 3.48, 0.295},
		{-9.70, -14.60,  0.64, 2.94, 0.245},
		{-7.90,  -7.80,  0.48, 3.22, 0.280},
		{ 5.40,  -5.60, -0.38, 2.76, 0.235},
	}

	for ls in log_seeds {
		lx0, lz0, lyaw, L, R := ls[0], ls[1], ls[2], ls[3], ls[4]
		out_sgn: f32 = (lx0 >= road_center_x(lz0)) ? f32(1.0) : f32(-1.0)

		for shift in 0 ..< 14 {
			lx := lx0 + out_sgn * f32(0.25) * f32(shift)
			lz := lz0
			v_snap := len(m.verts)
			i_snap := len(m.indices)

			D := Vec3{math.sin(lyaw), 0, math.cos(lyaw)}
			A := Vec3{lx, 0, lz} - D * (L * f32(0.5))
			B := Vec3{lx, 0, lz} + D * (L * f32(0.5))
			A.y = rendered_terrain_height(A.x, A.z, b_cx, b_rz, b_yaw) + f32(0.78) * R
			B.y = rendered_terrain_height(B.x, B.z, b_cx, b_rz, b_yaw) + f32(0.78) * R
			T := nature_safe_norm(B - A, D)
			S := nature_safe_norm(vec3_cross(Y, T), {1, 0, 0})
			U := vec3_cross(T, S)

			eval_cl :: #force_inline proc(A, B, U: Vec3, t: f32) -> Vec3 {
				return lerp_vec3(A, B, t) - U * (f32(0.035) * math.sin(f32(math.PI) * t))
			}
			eval_split :: #force_inline proc(a, t: f32) -> f32 {
				u := abs(f32(2.0) * t - f32(1.0))
				u2 := u * u
				u4 := u2 * u2
				return f32(0.038) * math.sin(f32(7.0) * a + f32(1.3)) * (u4 * u4)
			}
			eval_bark_p :: #force_inline proc(A, B, T, S, U: Vec3, R, a, t: f32) -> (p, e_rad: Vec3) {
				e_rad = U * math.cos(a) + S * math.sin(a)
				r := R * (f32(1.06) - f32(0.12) * t + f32(0.046) * math.sin(f32(13.0) * a + f32(2.0) * t) + f32(0.023) * math.cos(f32(21.0) * a - f32(5.0) * t))
				p = eval_cl(A, B, U, t) + e_rad * r + T * eval_split(a, t)
				return
			}
			eval_bore_p :: #force_inline proc(A, B, T, S, U: Vec3, R, a, t: f32) -> (p, e_rad: Vec3) {
				e_rad = U * math.cos(a) + S * math.sin(a)
				r := R * (f32(0.61) + f32(0.054) * math.sin(f32(5.0) * a + f32(3.0) * t) + f32(0.026) * math.cos(f32(9.0) * a))
				p = eval_cl(A, B, U, t) + e_rad * r + T * eval_split(a, t)
				return
			}

			// 1A. Outer fluted bark shell (25 x 48)
			bb := u32(len(m.verts))
			for i in 0 ..= 24 {
				t := f32(i) / f32(24.0)
				for j in 0 ..< 48 {
					a := f32(math.TAU) * f32(j) / f32(48.0)
					bp, _ := eval_bark_p(A, B, T, S, U, R, a, t)
					f_col := f32(0.86) + f32(0.14) * math.sin(f32(13.0) * a + f32(2.0) * t)
					col := Vec4{f32(0.245) * f_col, f32(0.137) * f_col, f32(0.073) * f_col, MAT_WOOD}
					append(&m.verts, Vertex3D{bp, {0, 0, 0}, col, {f32(j) / f32(48.0), t}})
				}
			}
			for i in 0 ..< 24 {
				for j in 0 ..< 48 {
					jn := (j + 1) % 48
					ia := bb + u32(i * 48 + j)
					ib := bb + u32(i * 48 + jn)
					ic := bb + u32((i + 1) * 48 + jn)
					id := bb + u32((i + 1) * 48 + j)
					a := f32(math.TAU) * (f32(j) + f32(0.5)) / f32(48.0)
					en := U * math.cos(a) + S * math.sin(a)
					nature_push_indexed_tri(m, ia, ib, ic, en, true)
					nature_push_indexed_tri(m, ia, ic, id, en, true)
				}
			}
			for i in 0 ..= 24 {
				for j in 0 ..< 48 {
					a := f32(math.TAU) * f32(j) / f32(48.0)
					vi := int(bb) + i * 48 + j
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U * math.cos(a) + S * math.sin(a))
				}
			}

			// 1B. Inner hollow bore (13 x 48, inward -E normals)
			hb := u32(len(m.verts))
			bore_col := Vec4{0.105, 0.065, 0.038, MAT_WOOD}
			for i in 0 ..= 12 {
				t := f32(i) / f32(12.0)
				for j in 0 ..< 48 {
					a := f32(math.TAU) * f32(j) / f32(48.0)
					bp, er := eval_bore_p(A, B, T, S, U, R, a, t)
					append(&m.verts, Vertex3D{bp, -er, bore_col, {f32(j) / f32(48.0), t}})
				}
			}
			for i in 0 ..< 12 {
				for j in 0 ..< 48 {
					jn := (j + 1) % 48
					ia := hb + u32(i * 48 + j)
					ib := hb + u32(i * 48 + jn)
					ic := hb + u32((i + 1) * 48 + jn)
					id := hb + u32((i + 1) * 48 + j)
					a := f32(math.TAU) * (f32(j) + f32(0.5)) / f32(48.0)
					en := -(U * math.cos(a) + S * math.sin(a))
					nature_push_indexed_tri(m, ia, ic, ib, en)
					nature_push_indexed_tri(m, ia, id, ic, en)
				}
			}

			// 1C. Two split-wood end annuli (2 x 5 x 48, hard end seams -T / +T)
			for end_i in 0 ..< 2 {
				t_end: f32 = (end_i == 0) ? f32(0.0) : f32(1.0)
				n_end := (end_i == 0) ? -T : T
				ab := u32(len(m.verts))
				for ri in 0 ..< 5 {
					q := f32(ri) / f32(4.0)
					rmul := f32(0.90) + f32(0.10) * math.cos(f32(19.0) * q)
					acol := Vec4{f32(0.55) * rmul, f32(0.335) * rmul, f32(0.158) * rmul, MAT_WOOD}
					for j in 0 ..< 48 {
						a := f32(math.TAU) * f32(j) / f32(48.0)
						p_in, _ := eval_bore_p(A, B, T, S, U, R, a, t_end)
						p_out, _ := eval_bark_p(A, B, T, S, U, R, a, t_end)
						append(&m.verts, Vertex3D{lerp_vec3(p_in, p_out, q), n_end, acol, {f32(j) / f32(48.0), q}})
					}
				}
				for ri in 0 ..< 4 {
					for j in 0 ..< 48 {
						jn := (j + 1) % 48
						ia := ab + u32(ri * 48 + j)
						ib := ab + u32(ri * 48 + jn)
						ic := ab + u32((ri + 1) * 48 + jn)
						id := ab + u32((ri + 1) * 48 + j)
						nature_push_indexed_tri(m, ia, ib, ic, n_end)
						nature_push_indexed_tri(m, ia, ic, id, n_end)
					}
				}
			}

			// 1D. Draped dorsal moss mantle (25 x 13)
			mb := u32(len(m.verts))
			for i in 0 ..= 24 {
				t := f32(0.04) + f32(0.92) * f32(i) / f32(24.0)
				for j in 0 ..= 12 {
					a := f32(-0.94) + f32(1.88) * f32(j) / f32(12.0) + f32(0.19) * math.sin(f32(9.0) * t)
					bp, er := eval_bark_p(A, B, T, S, U, R, a, t)
					lift := f32(0.004) + f32(0.024) * math.sin(f32(math.PI) * f32(j) / f32(12.0)) * math.sin(f32(math.PI) * f32(i) / f32(24.0))
					mf := f32(0.87) + f32(0.13) * math.cos(f32(17.0) * a + f32(31.0) * t)
					mcol := Vec4{f32(0.185) * mf, f32(0.292) * mf, f32(0.075) * mf, MAT_MATTE}
					append(&m.verts, Vertex3D{bp + er * lift, er, mcol, {f32(j) / f32(12.0), f32(i) / f32(24.0)}})
				}
			}
			for i in 0 ..< 24 {
				for j in 0 ..< 12 {
					ia := mb + u32(i * 13 + j)
					ib := ia + 1
					ic := ia + 14
					id := ia + 13
					en := m.verts[ia].normal + m.verts[ib].normal
					nature_push_indexed_tri(m, ia, ib, ic, en)
					nature_push_indexed_tri(m, ia, ic, id, en)
				}
			}

			// 1E. Nine tiered orange-ochre bracket shelf-fungi per log (13x9 top + mirrored underside + rim stitch)
			for bk in 0 ..< 9 {
				g := bk / 3
				h := bk % 3
				tk := f32(0.19) + f32(0.29) * f32(g) + f32(0.034) * f32(h)
				ak := (f32(1.39) - f32(0.27) * f32(h)) * ((g == 1) ? f32(-1.0) : f32(1.0))
				bp, er := eval_bark_p(A, B, T, S, U, R, ak, tk)
				F_p := bp - er * f32(0.018)
				W_b := nature_safe_norm({er.x, 0, er.z}, S)
				V_b := vec3_cross(Y, W_b)
				sb_sc := (f32(0.145) - f32(0.019) * f32(h)) * (f32(1.0) + f32(0.09) * math.sin(f32(7.0) * f32(bk)))

				top_b := u32(len(m.verts))
				for i in 0 ..= 12 {
					b_a := f32(-1.31) + f32(2.62) * f32(i) / f32(12.0)
					for j in 0 ..= 8 {
						q := f32(math.PI) * f32(j) / f32(8.0)
						d := sb_sc * (f32(0.53) + f32(0.47) * math.cos(q)) * (f32(1.0) + f32(0.045) * math.sin(f32(6.0) * b_a))
						P_f := F_p + (W_b * math.cos(b_a) + V_b * (f32(1.18) * math.sin(b_a))) * d + Y * (sb_sc * (f32(0.22) * math.sin(q) - f32(0.09) * (d / max(sb_sc, f32(0.01))) + f32(0.025) * math.cos(f32(5.0) * b_a)))
						dr := clamp(d / max(sb_sc, f32(0.01)), f32(0.0), f32(1.0))
						dr2 := dr * dr
						dr5 := dr2 * dr2 * dr
						frgb := lerp_vec3({0.91, 0.365, 0.065}, {0.95, 0.715, 0.295}, dr5)
						append(&m.verts, Vertex3D{P_f, {0, 0, 0}, {frgb.x, frgb.y, frgb.z, MAT_MATTE}, {f32(i) / f32(12.0), f32(j) / f32(8.0)}})
					}
				}
				bot_b := u32(len(m.verts))
				bot_col := Vec4{0.825, 0.685, 0.445, MAT_MATTE}
				for idx in 0 ..< 13 * 9 {
					tp := m.verts[int(top_b) + idx].pos
					bp_u := Vec3{tp.x, f32(2.0) * (F_p.y - f32(0.012)) - tp.y, tp.z}
					if bp_u.y > tp.y - f32(0.004) { bp_u.y = tp.y - f32(0.004) }
					append(&m.verts, Vertex3D{bp_u, {0, 0, 0}, bot_col, m.verts[int(top_b) + idx].uv})
				}
				for i in 0 ..< 12 {
					for j in 0 ..< 8 {
						ia := top_b + u32(i * 9 + j)
						ib := ia + 1
						ic := ia + 10
						id := ia + 9
						nature_push_indexed_tri(m, ia, ib, ic, Y, true)
						nature_push_indexed_tri(m, ia, ic, id, Y, true)

						ba := bot_b + u32(i * 9 + j)
						bb_i := ba + 1
						bc_i := ba + 10
						bd_i := ba + 9
						nature_push_indexed_tri(m, ba, bc_i, bb_i, -Y, true)
						nature_push_indexed_tri(m, ba, bd_i, bc_i, -Y, true)
					}
				}
				for vi in int(top_b) ..< int(bot_b) {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, Y)
				}
				for vi in int(bot_b) ..< int(bot_b) + 13 * 9 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, -Y)
				}
				// Stitch outer rim j == 0
				for i in 0 ..< 12 {
					t0 := m.verts[int(top_b) + i * 9].pos
					t1 := m.verts[int(top_b) + (i + 1) * 9].pos
					b0 := m.verts[int(bot_b) + i * 9].pos
					b1 := m.verts[int(bot_b) + (i + 1) * 9].pos
					en := nature_safe_norm(W_b, {1, 0, 0})
					nature_emit_tri(m, t0, t1, b1, en, {0.95, 0.715, 0.295, MAT_MATTE})
					nature_emit_tri(m, t0, b1, b0, en, {0.95, 0.715, 0.295, MAT_MATTE})
				}
			}

			// 1F. Six-frond woodland fern sprouting from the mossy log crown
			f_root := eval_cl(A, B, U, f32(0.67)) + U * (R - f32(0.018))
			sp_col := Vec4{0.24, 0.38, 0.095, MAT_MATTE}
			pn_col := Vec4{0.105, 0.315, 0.105, MAT_MATTE}
			for fk in 0 ..< 6 {
				fa := f32(fk) * f32(math.PI) / f32(3.0)
				J_f := T * math.cos(fa) + S * math.sin(fa)
				K_f := nature_safe_norm(vec3_cross(Y, J_f), S)
				eval_fq :: #force_inline proc(f_root, J_f, Y: Vec3, t: f32) -> Vec3 {
					return f_root + J_f * (f32(0.32) * t) + Y * (f32(0.48) * t - f32(0.32) * t * t)
				}
				fb := u32(len(m.verts))
				for si in 0 ..= 8 {
					t := f32(si) / f32(8.0)
					qp := eval_fq(f_root, J_f, Y, t)
					append(&m.verts, Vertex3D{qp - K_f * f32(0.004), Y, sp_col, {0, t}}, Vertex3D{qp + K_f * f32(0.004), Y, sp_col, {1, t}})
				}
				for si in 0 ..< 8 {
					ia := fb + u32(si * 2)
					nature_push_indexed_tri(m, ia, ia + 2, ia + 3, Y)
					nature_push_indexed_tri(m, ia, ia + 3, ia + 1, Y)
				}
				for pi in 0 ..< 8 {
					t := f32(0.16) + f32(0.095) * f32(pi)
					qp := eval_fq(f_root, J_f, Y, t)
					bm := qp - J_f * f32(0.013)
					bp_v := qp + J_f * f32(0.013)
					for sgn in ([2]f32{-1.0, 1.0}) {
						tip := qp + J_f * f32(0.044) + K_f * (sgn * f32(0.104) * math.sin(f32(math.PI) * t)) + Y * f32(0.014)
						mid := f32(0.5) * (qp + tip) + Y * f32(0.009)
						// Front & back faces
						nature_emit_tri(m, bm, mid, tip, Y, pn_col)
						nature_emit_tri(m, bm, tip, bp_v, Y, pn_col)
						nature_emit_tri(m, bm, tip, mid, -Y, pn_col)
						nature_emit_tri(m, bm, bp_v, tip, -Y, pn_col)
					}
				}
			}

			if footprint_clear(m, v_snap, b_cx, b_rz, b_yaw) {
				break
			}
			resize(&m.verts, v_snap)
			resize(&m.indices, i_snap)
		}
	}

	// 2. Weathered dry-laid mossy hillside stone boundary walls (3 courses x 10 chamfered stones + top moss)
	wall_seeds := [4][3]f32{
		{-11.90, -28.10,  0.28},
		{-12.40, -17.80, -0.19},
		{  7.80,  -8.40,  0.34},
		{-10.50, -37.20,  0.31},
	}
	w_rscales := [4]f32{0.80, 1.00, 0.97, 0.76}
	w_ry      := [4]f32{-0.025, 0.012, 0.132, 0.169}

	for ws, wi in wall_seeds {
		wx0, wz0, wyaw := ws[0], ws[1], ws[2]
		out_sgn: f32 = (wx0 >= road_center_x(wz0)) ? f32(1.0) : f32(-1.0)

		for shift in 0 ..< 12 {
			wx := wx0 + out_sgn * f32(0.25) * f32(shift)
			wz := wz0
			v_snap := len(m.verts)
			i_snap := len(m.indices)

			D := Vec3{math.sin(wyaw), 0, math.cos(wyaw)}
			N_w := vec3_cross(Y, D)

			for row in 0 ..< 3 {
				he_l := f32(0.226)
				he_d := f32(0.204) - f32(0.018) * f32(row)
				for i in 0 ..< 10 {
					c_p := Vec3{wx, 0, wz} + D * ((f32(i) - f32(4.5)) * f32(0.46) + f32(0.207) * f32(row % 2)) + N_w * (f32(0.12) * math.sin(f32(0.73) * f32(i)) - f32(0.035) * f32(row))
					sh := hash_u32(u32(733 * wi + 71 * row + 13 * i + 5))
					s_mul := f32(0.78) + f32(0.26) * sh
					s_col := Vec4{f32(0.335) * s_mul, f32(0.325) * s_mul, f32(0.275) * s_mul, MAT_ROCK}

					st_rings: [4][8]Vec3
					for r in 0 ..< 4 {
						sc := w_rscales[r]
						for j in 0 ..< 8 {
							a := f32(math.TAU) * (f32(j) + f32(0.5)) / f32(8.0)
							chip := f32(0.96) + f32(0.06) * hash_u32(u32(733 * wi + 71 * row + 13 * i + j))
							vp := c_p + D * (he_l * sc * chip * math.cos(a)) + N_w * (he_d * sc * chip * math.sin(a))
							vp.y = rendered_terrain_height(vp.x, vp.z, b_cx, b_rz, b_yaw) + w_ry[r] + f32(0.164) * f32(row)
							st_rings[r][j] = vp
						}
					}
					for r in 0 ..< 3 {
						for j in 0 ..< 8 {
							jn := (j + 1) % 8
							a, b, c, d := st_rings[r][j], st_rings[r][jn], st_rings[r + 1][jn], st_rings[r + 1][j]
							m_p := f32(0.25) * (a + b + c + d) - c_p
							en := nature_safe_norm({m_p.x, f32(0.15) * f32(r), m_p.z}, Y)
							nature_emit_tri(m, a, b, c, en, s_col)
							nature_emit_tri(m, a, c, d, en, s_col)
						}
					}
					top_c := Vec3{c_p.x, rendered_terrain_height(c_p.x, c_p.z, b_cx, b_rz, b_yaw) + w_ry[3] + f32(0.164) * f32(row), c_p.z}
					bot_c := Vec3{c_p.x, rendered_terrain_height(c_p.x, c_p.z, b_cx, b_rz, b_yaw) + w_ry[0] + f32(0.164) * f32(row), c_p.z}
					for j in 0 ..< 8 {
						jn := (j + 1) % 8
						nature_emit_tri(m, top_c, st_rings[3][j], st_rings[3][jn], Y, s_col)
						nature_emit_tri(m, bot_c, st_rings[0][jn], st_rings[0][j], -Y, s_col)
					}

					// Top course stones: 9x5 lush moss pillow over central 72% cap
					if row == 2 {
						m_col := Vec4{0.204, 0.301, 0.108, MAT_MATTE}
						mb := u32(len(m.verts))
						for mi in 0 ..< 9 {
							u := f32(mi) / f32(8.0)
							for mj in 0 ..< 5 {
								v := f32(mj) / f32(4.0)
								du := (u - f32(0.5)) * f32(1.44) * he_l * w_rscales[3]
								dv := (v - f32(0.5)) * f32(1.44) * he_d * w_rscales[3]
								mp := c_p + D * du + N_w * dv
								mp.y = rendered_terrain_height(mp.x, mp.z, b_cx, b_rz, b_yaw) + w_ry[3] + f32(0.164) * f32(row) + f32(0.005) + f32(0.018) * math.sin(f32(math.PI) * u) * math.sin(f32(math.PI) * v)
								append(&m.verts, Vertex3D{mp, {0, 0, 0}, m_col, {u, v}})
							}
						}
						for mi in 0 ..< 8 {
							for mj in 0 ..< 4 {
								ia := mb + u32(mi * 5 + mj)
								ib := ia + 1
								ic := ia + 6
								id := ia + 5
								nature_push_indexed_tri(m, ia, ib, ic, Y, true)
								nature_push_indexed_tri(m, ia, ic, id, Y, true)
							}
						}
						for vi in int(mb) ..< int(mb) + 45 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, Y)
						}
					}
				}
			}

			if footprint_clear(m, v_snap, b_cx, b_rz, b_yaw) {
				break
			}
			resize(&m.verts, v_snap)
			resize(&m.indices, i_snap)
		}
	}
}

// Stratified mossy weathered Sichuan limestone waterfall ledges, ravine shoulders, wet overhanging slate lips,
// cliff lichen streaks, miniature cliff ferns, hanging cliff ivy garlands, bridge abutment vines,
// and submerged wet river cobble clusters!
@(private)
add_waterfall_stepped_cliff :: proc(m: ^Mesh_Data) {
	b_cx, b_rz, b_yaw := bridge_frame()
	// 0A. Submerged & waterline dark wet river cobble clusters beside bridge piers & millhouse (Recipe 094)
	add_river_cobble_clusters(m)

	// 0B. Hanging ivy & vine garlands draping down the 4 shaded Arched Stone Bridge abutment wing caps (Recipe 079)
	{
		b_origin := Vec3{b_cx, 0, b_rz}
		tm :: f32(0.125) // wi == 0 midpoint of 4 wing_steps
		for sx in ([2]f32{-1.0, 1.0}) {
			for sz in ([2]f32{-1.0, 1.0}) {
				wx := sx * (2.68 + 0.68 * tm)
				wz := sz * (6.22 + 1.38 * tm)
				wp := b_origin + rot_y({wx, 0, wz}, b_yaw)
				h_g := raw_terrain_height(wp.x, wp.z)
				cap_y := lerp_f32(2.30, h_g + 0.18, tm)
				wyaw := b_yaw + sx * sz * 0.38
				out_n := rot_y({sx, 0, 0}, wyaw)
				v_len := min(f32(0.61), cap_y - h_g - 0.14)
				if v_len >= 0.32 {
					root := Vec3{wp.x, cap_y + 0.025, wp.z} + out_n * 0.224
					add_hanging_vine_garland(m, root, out_n, v_len, 0.62, 1.70 + sx + 0.43 * sz)
				}
			}
		}
	}

	wf_z :: proc(x: f32) -> f32 {
		return 6.30 + math.sin(x * 0.24) * 0.38
	}
	y_src := max(terrain_height(-25.8, wf_z(-25.8)), 7.2) + 0.28
	y_mid := max(terrain_height(-20.4, wf_z(-20.4)), 4.4) + 0.30
	y_low := max(terrain_height(-16.6, wf_z(-16.6)), 2.2) + 0.28
	y_pool: f32 = -0.35

	// 1. Overlapping stratified wet limestone shelf ledges tucked cleanly behind the 3 waterfall curtains
	Tier_Ledge :: struct { x, y, z, rx, ry, rz, yaw: f32, seed: u32, moss: bool }
	ledges := [?]Tier_Ledge{
		{-26.8, y_src + 0.05, wf_z(-26.8) - 1.55, 2.35, 1.55, 1.45,  0.22, 46101, true},
		{-26.9, y_src - 0.15, wf_z(-26.9) + 0.05, 1.85, 1.40, 1.65, -0.08, 46102, false},
		{-26.6, y_src + 0.02, wf_z(-26.6) + 1.65, 2.30, 1.50, 1.50, -0.26, 46103, true},
		{-23.6, lerp_f32(y_mid, y_src, 0.45), wf_z(-23.6) - 1.40, 2.10, 1.45, 1.35,  0.30, 46104, true},
		{-23.8, lerp_f32(y_mid, y_src, 0.40), wf_z(-23.8) + 0.10, 1.95, 1.40, 1.60,  0.05, 46105, false},
		{-23.5, lerp_f32(y_mid, y_src, 0.48), wf_z(-23.5) + 1.55, 2.05, 1.45, 1.40, -0.24, 46106, true},
		{-21.1, y_mid - 0.25, wf_z(-21.1) - 1.75, 2.15, 1.25, 1.38,  0.36, 46107, true},
		{-21.2, y_mid - 0.45, wf_z(-21.2) - 0.15, 1.85, 1.15, 1.55, -0.10, 46108, false},
		{-21.0, y_mid - 0.20, wf_z(-21.0) + 1.75, 2.10, 1.28, 1.42, -0.28, 46109, true},
		{-17.4, y_low - 0.35, wf_z(-17.4) - 1.95, 1.95, 1.18, 1.35,  0.28, 46110, true},
		{-17.6, y_low - 0.65, wf_z(-17.6) + 0.00, 1.90, 1.25, 1.75,  0.04, 46111, false},
		{-17.2, y_low - 0.30, wf_z(-17.2) + 2.00, 2.00, 1.20, 1.40, -0.32, 46112, true},
		{-15.2, lerp_f32(y_pool, y_low, 0.32), wf_z(-15.2) - 1.65, 1.65, 1.10, 1.25,  0.25, 46113, true},
		{-15.5, lerp_f32(y_pool, y_low, 0.24), wf_z(-15.5) + 0.05, 1.60, 1.15, 1.75, -0.06, 46114, false},
		{-15.1, lerp_f32(y_pool, y_low, 0.34), wf_z(-15.1) + 1.75, 1.70, 1.12, 1.28, -0.22, 46115, true},
	}
	lip_prof := [4][2]f32{{0.38, 0.57}, {0.92, 0.48}, {0.94, 0.40}, {0.51, 0.20}}
	lip_cols := [4]Vec4{
		{0.245, 0.335, 0.295, MAT_ROCK},
		{0.185, 0.265, 0.265, MAT_ROCK},
		{0.115, 0.185, 0.195, MAT_ROCK},
		{0.085, 0.135, 0.155, MAT_ROCK},
	}
	slate_prof := [6][2]f32{
		{-0.10, -0.11}, {0.045, -0.12}, {0.105, -0.045},
		{0.082,  0.078}, {0.018,  0.13}, {-0.11,  0.095},
	}
	azalea_slot := 0
	azalea_ks := [6]int{2, 9, 3, 10, 7, 4}
	for lg, li in ledges {
		z4_add_fupicun_granite(m, {lg.x, lg.y, lg.z}, {lg.rx, lg.ry, lg.rz}, lg.yaw, lg.seed, lg.moss)

		// Hanging cliffside ivy vine garlands draping from every mossy waterfall ravine ledge (Recipe 079 + 090)
		if lg.moss {
			s_sgn: f32 = (lg.seed % 3 == 1) ? -1.0 : 1.0
			v_out := nature_safe_norm({0.82, 0, 0.57 * s_sgn}, {1, 0, 0})
			v_root := Vec3{lg.x + 0.71 * lg.rx, lg.y + 0.38 * lg.ry, lg.z + s_sgn * 0.49 * lg.rz}
			add_hanging_vine_garland(m, v_root, v_out, 0.78 * lg.ry, 0.93, 0.47 * f32(lg.seed % 11))
		}

		// Razor-sharp wet dark-slate overhanging lips, fractured slate buttresses, cliff botany, lichen & azaleas (Recipes 085 + 088 + 078)
		if li == 0 || li == 2 || li == 6 || li == 8 || li == 9 || li == 11 {
			C := Vec3{lg.x, lg.y, lg.z}
			X := Vec3{math.cos(lg.yaw), 0, math.sin(lg.yaw)}
			Z := Vec3{-math.sin(lg.yaw), 0, math.cos(lg.yaw)}
			Y := Vec3{0, 1, 0}
			h := f32(lg.seed % 97)

			P: [13][4]Vec3
			for i in 0 ..= 12 {
				u := f32(i) / 12.0
				t := 2.0 * u - 1.0
				D := 0.028 * math.sin(17.0 * u + h) + 0.014 * math.sin(39.0 * u + h)
				A := 0.76 - 0.21 * t * t + D
				for j in 0 ..< 4 {
					P[i][j] = C + X * (lg.rx * (A + lip_prof[j][0] - 0.76)) + Y * (lg.ry * (lip_prof[j][1] + 0.45 * D)) + Z * (0.61 * lg.rz * t)
				}
			}

			// Pass-5 Singularity (Recipe 085): 10 fractured wet dark-slate buttresses/ledge (6x6 hard-normal quads)
			c_slate := Vec4{0.105, 0.157, 0.173, MAT_ROCK}
			c_frac  := Vec4{0.065, 0.102, 0.119, MAT_ROCK}
			c_glint := Vec4{0.245, 0.325, 0.334, MAT_ROCK}
			for bi in 0 ..< 10 {
				bp_a := f32(2.399963) * f32(bi) + h
				B_sl := P[bi + 1][2] - X * f32(0.035)
				L_sl := f32(0.58) + f32(0.24) * math.sin(bp_a) + f32(0.15) * lg.ry
				sl_v: [6][6]Vec3
				for j in 0 ..= 5 {
					t := f32(j) / f32(5.0)
					S_sl := f32(1.0) - f32(0.28) * t
					for k in 0 ..< 6 {
						sl_v[j][k] = B_sl + X * (slate_prof[k][0] * S_sl + f32(0.022) * math.sin(f32(13.0) * t + bp_a)) - Y * (L_sl * t) + Z * (slate_prof[k][1] * S_sl + f32(0.046) * t * math.cos(bp_a))
					}
				}
				for j in 0 ..< 5 {
					for k in 0 ..< 6 {
						kn := (k + 1) % 6
						q0, q1, q2, q3 := sl_v[j][k], sl_v[j][kn], sl_v[j + 1][kn], sl_v[j + 1][k]
						out_ref := nature_safe_norm(X * (slate_prof[k][0] + slate_prof[kn][0]) + Z * (slate_prof[k][1] + slate_prof[kn][1]), X)
						sc := c_slate
						if k == 2 && j == 1 {
							sc = c_glint
						} else if (k + j) % 2 == 1 {
							sc = c_frac
						}
						nature_emit_tri(m, q0, q1, q2, out_ref, sc)
						nature_emit_tri(m, q0, q2, q3, out_ref, sc)
					}
				}
			}

			// Pass-5 Singularity (Recipe 085): 3 clinging botanical colonies/ledge (ferns + pink-ivory azaleas + velvet moss curtains)
			for ac in 0 ..< 3 {
				R_bc := P[2 + 4 * ac][2] + X * f32(0.024)
				ph_bc := h + f32(2.399963) * f32(ac)

				// 5 arching gorge fern fronds/colony
				for b in 0 ..< 5 {
					q_b := ph_bc + f32(1.256637) * f32(b)
					D_f := X * f32(0.65) + Z * (f32(0.76) * math.sin(q_b))
					eval_gf :: #force_inline proc(R_bc, D_f, Y: Vec3, t: f32) -> Vec3 {
						return R_bc + D_f * (f32(0.39) * t) + Y * (f32(0.34) * t - f32(0.43) * t * t)
					}
					for j in 0 ..< 8 {
						t0 := f32(j) / f32(8.0)
						t1 := f32(j + 1) / f32(8.0)
						p0 := eval_gf(R_bc, D_f, Y, t0)
						p1 := eval_gf(R_bc, D_f, Y, t1)
						hw0 := f32(0.004) * (f32(1.0) - f32(0.72) * t0)
						hw1 := f32(0.004) * (f32(1.0) - f32(0.72) * t1)
						rgb := lerp_vec3({0.115, 0.315, 0.154}, {0.365, 0.565, 0.218}, t0)
						fc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						nature_emit_tri(m, p0 - Z * hw0, p0 + Z * hw0, p1 + Z * hw1, Y, fc)
						nature_emit_tri(m, p0 - Z * hw0, p1 + Z * hw1, p1 - Z * hw1, Y, fc)
					}
					for j in 0 ..< 6 {
						t := f32(0.12) + f32(0.13) * f32(j)
						fp := eval_gf(R_bc, D_f, Y, t)
						rgb := lerp_vec3({0.115, 0.315, 0.154}, {0.365, 0.565, 0.218}, t)
						fc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						for sgn in ([2]f32{-1.0, 1.0}) {
							E_p := Z * (sgn * f32(0.085) * (f32(1.0) - f32(0.55) * t)) + X * f32(0.025) + Y * f32(0.018)
							d0 := fp
							d1 := fp + E_p * f32(0.42) + Y * f32(0.014)
							d2 := fp + E_p
							d3 := fp + E_p * f32(0.42) - Y * f32(0.014)
							nature_emit_tri(m, d0, d1, d2, X, fc)
							nature_emit_tri(m, d0, d2, d3, X, fc)
						}
					}
				}

				// 5 pink-to-ivory cliff azalea flowers/colony (5-sided twig + five 5x3 cupped petals)
				twig_c := Vec4{0.242, 0.153, 0.095, MAT_WOOD}
				for b in 0 ..< 5 {
					q_b := ph_bc + f32(2.399963) * f32(b)
					O_az := R_bc + X * f32(0.075) + Z * (f32(0.092) * math.sin(q_b)) + Y * (f32(0.045) + f32(0.075) * math.cos(q_b))
					td := nature_safe_norm(O_az - R_bc, X)
					te := nature_safe_norm(vec3_cross(td, Y), Z)
					tf := vec3_cross(td, te)
					tb_v := u32(len(m.verts))
					for ri in 0 ..< 2 {
						rp := (ri == 0) ? R_bc : O_az
						rr := (ri == 0) ? f32(0.004) : f32(0.002)
						for s in 0 ..< 5 {
							a := f32(math.TAU) * f32(s) / f32(5.0)
							rn := te * math.cos(a) + tf * math.sin(a)
							append(&m.verts, Vertex3D{rp + rn * rr, rn, twig_c, {0, f32(ri)}})
						}
					}
					for s in 0 ..< 5 {
						sn := (s + 1) % 5
						ia := tb_v + u32(s)
						ib := tb_v + u32(sn)
						ic := tb_v + u32(5 + sn)
						id := tb_v + u32(5 + s)
						en := m.verts[ia].normal + m.verts[ib].normal
						nature_push_indexed_tri(m, ia, ib, ic, en)
						nature_push_indexed_tri(m, ia, ic, id, en)
					}
					for k in 0 ..< 5 {
						th := q_b + f32(1.256637) * f32(k)
						U_p := Y * math.cos(th) + Z * math.sin(th)
						W_p := Z * math.cos(th) - Y * math.sin(th)
						pb := u32(len(m.verts))
						for i in 0 ..< 5 {
							t := f32(i) / f32(4.0)
							rgb := lerp_vec3({0.825, 0.218, 0.392}, {1.0, 0.905, 0.895}, t)
							pc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
							for j in 0 ..< 3 {
								sv := f32(j) - f32(1.0)
								vp := O_az + U_p * (f32(0.043) * t) + W_p * (f32(0.018) * sv * (f32(0.18) + math.sin(f32(2.8) * t))) + X * (f32(0.012) * t * t + f32(0.005) * sv * sv)
								append(&m.verts, Vertex3D{vp, {0, 0, 0}, pc, {f32(j) * f32(0.5), t}})
							}
						}
						for i in 0 ..< 4 {
							for j in 0 ..< 2 {
								ia := pb + u32(i * 3 + j)
								ib := ia + 1
								ic := ia + 4
								id := ia + 3
								nature_push_indexed_tri(m, ia, ib, ic, X, true)
								nature_push_indexed_tri(m, ia, ic, id, X, true)
							}
						}
						for vi in int(pb) ..< int(pb) + 15 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, X)
						}
					}
				}

				// 7 trailing 3-column folded velvet moss strands/colony (33V/40T each)
				for k in 0 ..< 7 {
					qk := ph_bc + f32(k)
					mb := u32(len(m.verts))
					for i in 0 ..= 10 {
						t := f32(i) / f32(10.0)
						M := R_bc + Z * (f32(0.027) * f32(k - 3) + f32(0.013) * math.sin(f32(8.0) * t + qk)) + X * (f32(0.025) + f32(0.032) * math.sin(f32(3.0) * t)) - Y * ((f32(0.28) + f32(0.105) * math.cos(qk)) * t)
						rgb := lerp_vec3({0.093, 0.245, 0.125}, {0.285, 0.432, 0.159}, t)
						mc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						for j in 0 ..< 3 {
							sv := f32(j) - f32(1.0)
							vp := M + Z * (sv * f32(0.019) * (f32(1.0) - f32(0.78) * t)) + X * (f32(0.007) * (f32(1.0) - sv * sv))
							append(&m.verts, Vertex3D{vp, {0, 0, 0}, mc, {f32(j) * f32(0.5), t}})
						}
					}
					for i in 0 ..< 10 {
						for j in 0 ..< 2 {
							ia := mb + u32(i * 3 + j)
							ib := ia + 1
							ic := ia + 4
							id := ia + 3
							nature_push_indexed_tri(m, ia, ib, ic, X, true)
							nature_push_indexed_tri(m, ia, ic, id, X, true)
						}
					}
					for vi in int(mb) ..< int(mb) + 33 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, X)
					}
				}
			}

			// Clinging wild pink-and-white Sichuan cliff azalea shrub, arching waterfall ferns & trailing moss curtain (Recipe 078)
			if azalea_slot < 6 {
				ak := azalea_ks[azalea_slot]
				R_az := lerp_vec3(P[ak][1], P[ak][2], 0.32) - X * 0.018
				z4_add_cliff_azalea_fern(m, R_az, X, 1.05, 0.73 * f32(li))
				azalea_slot += 1
			}
			refs := [3]Vec3{Y, X, -Y}
			for j in 0 ..< 3 {
				for i in 0 ..< 12 {
					p00, p10, p11, p01 := P[i][j], P[i + 1][j], P[i + 1][j + 1], P[i][j + 1]
					nature_emit_tri(m, p00, p10, p11, refs[j], lip_cols[j])
					nature_emit_tri(m, p00, p11, p01, refs[j], lip_cols[j + 1])
				}
			}

			// 5 olive-emerald wet lichen streaks clinging to the upper lip surface (Recipe 096 harmony)
			for k in 0 ..< 5 {
				cell := 1 + 2 * k
				q00, q10, q11, q01 := P[cell][0], P[cell + 1][0], P[cell + 1][1], P[cell][1]
				n_up := nature_safe_norm(vec3_cross(q10 - q00, q01 - q00), Y)
				if mesh_dot(n_up, Y) < 0 { n_up = -n_up }
				eval_b :: proc(q00, q10, q11, q01: Vec3, s, v: f32) -> Vec3 {
					return lerp_vec3(lerp_vec3(q00, q10, s), lerp_vec3(q01, q11, s), v)
				}
				lb := u32(len(m.verts))
				for j in 0 ..= 4 {
					q := f32(j) / 4.0
					v := 0.12 + 0.78 * q
					s_c := 0.48 + 0.09 * math.sin(5.0 * q + h + f32(k))
					w_s := 0.105 - 0.055 * q
					rgb := lerp_vec3({0.310, 0.351, 0.262}, {0.409, 0.449, 0.335}, q)
					lc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					pl := eval_b(q00, q10, q11, q01, clamp(s_c - w_s, 0.02, 0.98), v) + n_up * 0.004
					pr := eval_b(q00, q10, q11, q01, clamp(s_c + w_s, 0.02, 0.98), v) + n_up * 0.004
					append(&m.verts, Vertex3D{pl, n_up, lc, {0, q}}, Vertex3D{pr, n_up, lc, {1, q}})
				}
				for j in 0 ..< 4 {
					a := lb + u32(j * 2)
					nature_push_indexed_tri(m, a, a + 2, a + 3, n_up)
					nature_push_indexed_tri(m, a, a + 3, a + 1, n_up)
				}
			}

			// 5 miniature damp cliff-fern fronds sprouting from the upper wet slate lip
			R_fern := P[6][0] - Y * 0.018
			for k in 0 ..< 5 {
				a := math.TAU * f32(k) / 5.0 + 0.13 * h
				F_f := X * math.cos(a) + Z * math.sin(a)
				S_f := -X * math.sin(a) + Z * math.cos(a)
				L_f := 0.185 + 0.025 * math.sin(h + 3.0 * f32(k))
				eval_h :: proc(R, F, Y: Vec3, L, q: f32) -> Vec3 {
					return R + F * (L * q) + Y * (0.145 * q + 0.095 * math.sin(math.PI * q))
				}
				fb := u32(len(m.verts))
				for j in 0 ..= 8 {
					q := f32(j) / 8.0
					hp := eval_h(R_fern, F_f, Y, L_f, q)
					hw := 0.004 + 0.009 * math.sin(math.PI * q)
					rgb := lerp_vec3({0.105, 0.245, 0.105}, {0.365, 0.535, 0.205}, q)
					fc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					append(&m.verts, Vertex3D{hp - S_f * hw, Y, fc, {0, q}}, Vertex3D{hp + S_f * hw, Y, fc, {1, q}})
				}
				for j in 0 ..< 8 {
					ia := fb + u32(j * 2)
					nature_push_indexed_tri(m, ia, ia + 2, ia + 3, Y)
					nature_push_indexed_tri(m, ia, ia + 3, ia + 1, Y)
				}
				for q in ([6]f32{0.25, 0.375, 0.50, 0.625, 0.75, 0.875}) {
					rgb := lerp_vec3({0.105, 0.245, 0.105}, {0.365, 0.535, 0.205}, q)
					fc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					p_a := eval_h(R_fern, F_f, Y, L_f, q - 0.035)
					p_b := eval_h(R_fern, F_f, Y, L_f, q + 0.035)
					p_m := eval_h(R_fern, F_f, Y, L_f, q)
					for e in ([2]f32{-1.0, 1.0}) {
						tip := p_m + S_f * (e * (0.022 + 0.028 * math.sin(math.PI * q))) + F_f * 0.025 + Y * 0.009
						nature_emit_tri(m, p_a, p_b, tip, Y, fc)
					}
				}
			}
		}
	}

	// 2. Stratified wet plunge-pool rim boulders & natural ravine shoulder blend into western hill wall
	pool_rocks := [6][5]f32{
		{-14.8, -0.35, 3.85, 1.12, 0.74},
		{-12.8, -0.35, 3.95, 0.90, 0.56},
		{-14.5, -0.35, 8.95, 1.18, 0.78},
		{-12.4, -0.35, 8.75, 0.94, 0.58},
		{-15.8,  0.25, 4.25, 0.98, 0.68},
		{-15.5,  0.20, 8.55, 1.02, 0.72},
	}
	for pr, i in pool_rocks {
		z4_add_fupicun_granite(
			m,
			{pr[0], pr[1] + pr[4] * 0.16, pr[2]},
			{pr[3] * 1.12, pr[4], pr[3] * 0.90},
			f32(i) * 0.85,
			u32(46900 + i * 31),
			true,
		)
	}

	for side in ([2]f32{-1.0, 1.0}) {
		for i in 0 ..< 4 {
			f := f32(i)
			x := -16.8 + f * 1.10
			z := 6.35 + side * (2.68 + 0.24 * math.sin(f * 1.7))
			gy := raw_terrain_height(x, z)
			h := 0.82 + (3.0 - f) * 0.28
			z4_add_fupicun_granite(
				m,
				{x, max(gy, -0.35) - h * 0.26, z},
				{1.24, h, 0.94},
				side * (0.24 + f * 0.19),
				u32(47800 + i * 37) + (side > 0 ? 500 : 0),
				true,
			)
		}
	}

	// 3. Arched damp-mist fern rosettes with young curled fiddlehead croziers along the waterfall ravine ledges
	wf_ferns := [5][4]f32{
		{-14.8, 0.45, 3.92, 0.95},
		{-14.5, 0.50, 8.92, 1.02},
		{-17.2, y_low + 0.82, wf_z(-17.2) + 2.02, 0.90},
		{-21.0, y_mid + 0.96, wf_z(-21.0) - 1.72, 1.05},
		{-12.8, 0.28, 4.02, 0.84},
	}
	for wf, i in wf_ferns {
		add_fern_rosette(m, {wf[0], wf[1], wf[2]}, wf[3], f32(i) * 1.25 + 0.4, u32(48200 + i * 53), 6, true)
	}

	// 4. Two graceful weeping willows draping chartreuse-jade curtains over the calm riverbank margins (Recipe 088)
	z4_add_weeping_willow(m, -17.6,  1.0, 1.06, 9101)
	z4_add_weeping_willow(m,  21.4, -1.0, 0.94, 9102)

	// 5. Pass-5 Singularity world-embedded hillside botanicals, terraces & woodland geology (Recipes 078, 079, 081)
	s4_add_stepped_tea_terraces(m)
	s4_add_hillside_rhododendrons_azaleas(m, b_cx, b_rz, b_yaw)
	s4_add_mossy_fallen_logs_walls(m)
}

// =========================================================================
// HERO MOUNTAIN SPRING GROTTO:
//  - Stratified moss-capped limestone framing rocks & 17 hanging moss drapes
//  - 24-sided hand-chiseled carved lotus-petal granite bowl with hard bevel splits,
//    weathered mossy fissures, mossy +Z overflow spillway lip & 48 smooth wet river pebbles
//  - 3 crisp flat-topped beveled chiseled natural limestone flagstones replacing legacy dome
//  - Hollow 16-seg beveled split-bamboo aqueduct trough with 5 interior nodal baffles +
//    twin lashed 3-leg tripod bamboo trestles with multi-turn `add_rope_coil` hemp lashings
//  - 9 arched 9-frond woodland fern rosettes + 3 wild mountain orchids!
// Preserves spring_inkstone {-10.8, 14.8}, eastern refill approach, and build_water_mesh!
// =========================================================================
@(private)
add_springhead_grotto :: proc(m: ^Mesh_Data, inlet: Vec3) {
	// Recover exact spring basin datum & aqueduct exit from caller's `inlet` (aq_hi = sp + {-3.35, 1.56, -0.55})
	sp := Vec3{inlet.x + 3.35, inlet.y - 1.56, inlet.z + 0.55}
	aq_hi := inlet
	aq_lo := sp + Vec3{-0.62, 0.96, -0.12}

	// ---------------------------------------------------------------------
	// 0. Replace legacy smooth dome turtle-shell stepping stone at {sp.x + 1.68, sp.z}
	//    with 3 crisp flat-topped beveled chiseled natural limestone flagstones + ferns!
	// ---------------------------------------------------------------------
	{
		step_x := sp.x + 1.68
		step_z := sp.z
		step_y := terrain_height(step_x, step_z)
		step_p := Vec3{step_x, step_y, step_z}

		// Detect exact legacy add_ellipsoid({step_x, step_y - 0.045, step_z}, {0.54, 0.090, 0.68}, -0.12, 5, 14, MAT_COBBLE)
		// emitted right before add_springhead_grotto in mesh_architecture.odin (84 verts, 420 indices) and remove cleanly.
		removed_legacy := false
		if len(m.verts) >= 84 && len(m.indices) >= 420 {
			v0 := u32(len(m.verts) - 84)
			i0 := len(m.indices) - 420
			match := true
			for idx in m.indices[i0:] {
				if idx < v0 { match = false; break }
			}
			if match {
				for v, k in m.verts[v0:] {
					if abs(v.color.w - MAT_COBBLE) > 0.015 ||
					   dist_xz(v.pos, step_p) > 0.74 ||
					   v.pos.y < step_y - 0.16 || v.pos.y > step_y + 0.07 {
						match = false
						break
					}
					if k < 14 && abs(v.pos.y - (step_y - 0.135)) > 0.015 { match = false; break }
					if k >= 70 && abs(v.pos.y - (step_y + 0.045)) > 0.015 { match = false; break }
				}
			}
			if match {
				resize(&m.verts, int(v0))
				resize(&m.indices, i0)
				removed_legacy = true
			}
		}

		already_present := false
		if !removed_legacy {
			scan_from := max(0, len(m.verts) - 512)
			for v in m.verts[scan_from:] {
				if dist_xz(v.pos, step_p) < 0.62 && v.pos.y >= step_y - 0.12 && v.pos.y <= step_y + 0.12 {
					already_present = true
					break
				}
			}
		}
		if removed_legacy || !already_present {
			add_spring_flagstones(m, step_p)
			// Pass-4 Zenith carved mossy wet stone runoff channel + 216 wet pebbles winding between flagstones (Recipe 086)
			z4_add_spring_runoff(m, sp, step_p)
		}
	}

	wet_stone := Vec4{0.15, 0.22, 0.22, MAT_ROCK}
	fissure   := Vec4{0.050, 0.082, 0.085, MAT_ROCK}
	moss_dk   := Vec4{0.14, 0.28, 0.13, MAT_MATTE}
	moss_cap  := Vec4{0.22, 0.37, 0.17, MAT_MATTE}
	bam_node  := Vec4{0.34, 0.49, 0.18, MAT_BAMBOO}
	bam_cut   := Vec4{0.62, 0.56, 0.32, MAT_BAMBOO}
	bam_leg   := Vec4{0.31, 0.44, 0.17, MAT_BAMBOO}
	hemp_col  := Vec4{0.58, 0.43, 0.24, MAT_MATTE}

	// ---------------------------------------------------------------------
	// 1. Craggy Asymmetric Sichuan Limestone Grotto Monoliths (ZERO zebra drums!) & 17 Hanging Moss Drapes
	// ---------------------------------------------------------------------
	Rock_Spec :: struct { dx, dz, crown_dy, rx, rz, yaw: f32, seed: u32 }
	rocks := [8]Rock_Spec{
		{-1.25, -0.15,  1.02, 1.08, 1.16,  0.18, 31101},
		{-0.82,  0.76,  0.76, 0.90, 0.84, -0.30, 31102},
		{-1.06, -0.98,  0.66, 0.86, 0.76,  0.34, 31103},
		{-0.30,  1.06,  0.26, 0.76, 0.68, -0.18, 31104},
		{-0.86, -1.32, -0.05, 0.70, 0.60,  0.40, 31105},
		{ 0.22,  0.96, -0.44, 0.62, 0.56, -0.38, 31106},
		{-1.58,  0.62,  0.60, 0.92, 0.90,  0.25, 31107},
		{-1.54, -0.78,  0.54, 0.88, 0.84, -0.22, 31108},
	}
	for rk in rocks {
		x := inlet.x + rk.dx
		z := inlet.z + rk.dz
		top := inlet.y + rk.crown_dy
		bottom := min(terrain_height(x, z) - 0.55, top - 0.84)
		h_tot := top - bottom
		// Pass-5 Singularity (Recipe 076): replace stacked zebra-cake drums + pancake caps with tilted craggy Sichuan limestone monoliths
		s4_add_singularity_crag(
			m,
			{x, bottom + f32(0.5) * h_tot, z},
			{rk.rx, max(f32(0.5) * h_tot, f32(0.32)), rk.rz},
			rk.yaw,
			rk.seed,
			true,
		)
		// Pass-4 Zenith clinging wild cliff azalea shrubs, waterfall ferns & moss curtains on Spring overhang (Recipe 078)
		if rk.seed == 31101 || rk.seed == 31103 {
			C_rk := Vec3{x, top, z}
			N_rk := rot_y({1, 0, 0}, rk.yaw)
			R_rk := C_rk + N_rk * (0.72 * rk.rx) + Vec3{0, 0.032, 0}
			z4_add_cliff_azalea_fern(m, R_rk, N_rk, 0.68, 0.37 * f32(rk.seed % 17))
		}
	}

	// Recessed dark wet stone spring cavity & shadowed fissure mouth (smooth 10x20 ellipsoids)
	add_clean_ellipsoid(m, inlet + Vec3{-0.14, 0.04, 0.02}, {0.62, 0.52, 0.58}, 0.0, 10, 20, wet_stone)
	add_clean_ellipsoid(m, inlet + Vec3{ 0.26, 0.02, 0.04}, {0.16, 0.22, 0.28}, 0.0, 10, 20, fissure)

	// Sculpted asymmetric cantilevered mossy limestone lintel crowning the spring mouth (zero zebra striping)
	s4_add_singularity_crag(m, inlet + Vec3{0.02, 0.36, 0.06}, {0.78, 0.24, 0.74}, 0.04, 31123, true)

	// 17 graceful curling velvety moss drapes overhanging the spring lintel lip
	for di in 0 ..< 17 {
		a := -1.20 + 0.15 * f32(di)
		d_out := rot_y({0.68 * math.cos(a), 0, 0.64 * math.sin(a)}, -0.06)
		tang := nature_safe_norm(vec3_cross({0, 1, 0}, d_out), {0, 0, 1})
		dlen := 0.135 + 0.185 * hash_u32(31700 + u32(di * 13))
		orig := inlet + Vec3{0.06, 0.57, 0.06}
		prev_l, prev_r: Vec3
		for s in 0 ..= 12 {
			t := f32(s) / 12.0
			c_p := orig + d_out * (0.77 + 0.34 * math.sin(1.72 * t)) - Vec3{0, dlen * t * t, 0}
			hw := 0.029 * (1.0 - 0.86 * t * t)
			pl, pr := c_p - tang * hw, c_p + tang * hw
			if s > 0 {
				dc := mix_vec4(moss_cap, moss_dk, t)
				dc.w = MAT_MATTE
				nature_emit_tri(m, prev_l, pl, pr, d_out, dc)
				nature_emit_tri(m, prev_l, pr, prev_r, d_out, dc)
			}
			prev_l, prev_r = pl, pr
		}
	}

	// Flanking mossy cheek stones & wet sill (south cheek kept clear of spring_inkstone at {-10.8, 14.8}!)
	add_sculpted_rock_ledge(m, inlet + Vec3{ 0.02, -0.04,  0.48}, {0.40, 0.40, 0.29},  0.14, 31121, true, 8, 14)
	add_sculpted_rock_ledge(m, inlet + Vec3{-0.54, -0.06, -0.64}, {0.34, 0.34, 0.26}, -0.18, 31122, true, 8, 14)
	add_clean_ellipsoid(m, inlet + Vec3{-0.22, -0.34, 0.08}, {0.42, 0.22, 0.40}, 0.08, 8, 16, wet_stone)

	// ---------------------------------------------------------------------
	// 2. 24-Sided Hand-Chiseled Carved Lotus-Petal Granite Catchment Bowl with Hard Bevel Splits,
	//    Weathered Mossy Stone Crevices, Mossy +Z Overflow Spillway Lip & 48 Smooth Wet River Pebbles!
	//    (Dimensions cleanly wrap & elevate above legacy mesh_architecture basin -> ZERO Z-fighting!)
	// ---------------------------------------------------------------------
	{
		N_ANG :: 288 // 24 chiseled granite facets x 12 subsamples (exact +Z spillway sample at i=72!)
		prof := [21][2]f32{
			{1.030, -0.450}, // 0: buried footing
			{1.090,  0.080}, // 1: lower plinth
			{1.155,  0.145}, // 2: lower chamfer torus (hard crease split)
			{1.145,  0.185}, // 3: lotus band start
			{1.158,  0.238}, // 4: lotus band
			{1.170,  0.295}, // 5: lotus band belly
			{1.180,  0.355}, // 6: lotus band
			{1.188,  0.415}, // 7: lotus band upper
			{1.192,  0.468}, // 8: lotus band tips
			{1.176,  0.512}, // 9: recessed neck groove under rim (hard crease split)
			{1.202,  0.548}, // 10: projecting rim lower lip
			{1.224,  0.592}, // 11: thick beveled rim outer wall
			{1.224,  0.678}, // 12: rim upper outer edge (hard crease split)
			{1.204,  0.714}, // 13: rim outer bevel
			{1.158,  0.734}, // 14: thick flat granite rim top outer (hard crease split)
			{0.935,  0.734}, // 15: thick flat granite rim top inner
			{0.892,  0.714}, // 16: inner rim bevel (hard crease split)
			{0.852,  0.665}, // 17: upper inner wall (water disc r=0.89 tucks 3.8cm cleanly inside!)
			{0.842,  0.525}, // 18: wet inner wall
			{0.822,  0.398}, // 19: lower inner curve
			{0.735,  0.368}, // 20: basin floor perimeter (8mm above legacy floor 0.360!)
		}
		notch_h   := [7]f32{0.560, 0.586, 0.606, 0.610, 0.611, 0.609, 0.606}
		notch_ext := [7]f32{0.035, 0.085, 0.115, 0.105, 0.080, 0.035, 0.008}

		granite_c  := Vec3{0.425, 0.445, 0.420}
		lotus_hi   := Vec3{0.530, 0.545, 0.492}
		lotus_bg   := Vec3{0.280, 0.318, 0.298}
		bevel_c    := Vec3{0.545, 0.555, 0.498}
		interior_c := Vec3{0.205, 0.275, 0.275}
		wet_spill  := Vec3{0.125, 0.185, 0.172}

		// Precompute all 21x288 ring positions & colors once, then emit 6 independently smooth-normalized bands
		// split cleanly across hard chamfer rows {2, 9, 12, 14, 16} for razor-crisp stone carving!
		b_pos := make([]Vec3, 21 * N_ANG, context.temp_allocator)
		b_col := make([]Vec4, 21 * N_ANG, context.temp_allocator)
		b_uv  := make([]Vec2, 21 * N_ANG, context.temp_allocator)

		face_step :: f32(math.TAU / 24.0)
		for j in 0 ..< 21 {
			r_base := prof[j][0]
			y_base := prof[j][1]
			for i in 0 ..< N_ANG {
				a := math.TAU * f32(i) / f32(N_ANG)
				d_ang := a - math.floor(a / face_step + 0.5) * face_step
				poly_f := math.cos(f32(math.PI / 24.0)) / max(math.cos(d_ang), f32(0.90))
				facet_w: f32 = (j <= 14) ? 1.0 : ((j <= 16) ? 0.55 : 0.18)
				F := lerp_f32(1.0, poly_f, facet_w)

				dr: f32 = 0.0
				dy: f32 = 0.0
				if j <= 15 {
					q_ch := hash_u32(u32(15900 + i * 17 + j * 3)) - 0.5
					dr += 0.0045 * q_ch
					dy += 0.0028 * q_ch
				}

				// 24 overlapping sculpted lotus-petal outer relief panels with recessed central midribs!
				lotus_rel: f32 = 0.0
				if j >= 3 && j <= 8 {
					t_l := (y_base - 0.185) / (0.468 - 0.185)
					u_l := d_ang / f32(math.PI / 24.0)
					env := math.sin(f32(math.PI) * clamp(t_l, f32(0.0), f32(1.0)))
					width_p := 0.88 * math.sqrt(max(env, f32(0.01)))
					petal := max(f32(0.0), 1.0 - (u_l * u_l) / max(width_p * width_p, f32(0.04)))
					midrib := max(f32(0.0), 1.0 - abs(u_l) / 0.20) * env
					lotus_rel = env * petal * petal
					dr += 0.034 * lotus_rel - 0.006 * midrib * petal
				}

				// Weathered mossy stone wandering crevices integrated into the granite body
				seam := abs(f32((i + 6) % 12) - 6.0 + 0.68 * math.sin(1.72 * f32(j)))
				crack: f32 = (j >= 3 && j <= 13 && (((i + 6) / 12) % 3 == 1)) ? (1.0 - smoothstep(0.05, 0.96, seam)) : 0.0
				dr -= 0.009 * crack

				// Carved +Z mossy dark-stone overflow spillway notch (centered at a = PI/2)
				ca, sa := math.cos(a), math.sin(a)
				spill_w: f32 = (sa > 0.0) ? (1.0 - smoothstep(0.065, 0.175, abs(ca))) : 0.0
				y_val := y_base + dy
				if j >= 10 && j <= 16 && spill_w > 0.001 {
					y_val = lerp_f32(y_val, notch_h[j - 10], spill_w)
					dr += notch_ext[j - 10] * spill_w
				}

				// Carve 5 subtle water-worn mossy drip grooves beneath the +Z overflow notch (Recipe 086)
				drip: f32 = 0.0
				if j >= 4 && j <= 9 && i >= 64 && i <= 80 {
					ends := [5]int{6, 5, 4, 6, 5}
					for dk in 0 ..< 5 {
						if j < ends[dk] { continue }
						td := f32(9 - j) / f32(10 - ends[dk])
						xd := f32(i - 66 - 3 * dk) - 0.32 * math.sin(4.8 * td + 1.7 * f32(dk))
						drip = max(drip, (1.0 - td * td) * (1.0 - smoothstep(0.08, 1.32 - 0.48 * td, abs(xd))))
					}
					dr -= 0.0042 * drip
				}

				rad := (r_base + dr) * F
				pos := sp + Vec3{rad * ca, y_val, rad * sa}

				rgb := granite_c
				if j >= 3 && j <= 8 {
					rgb = lerp_vec3(lotus_bg, lotus_hi, clamp(lotus_rel * 1.18, 0.0, 1.0))
				} else if j == 9 {
					rgb = lotus_bg * 0.84
				} else if j >= 12 && j <= 16 {
					rgb = bevel_c
				} else if j >= 17 {
					rgb = interior_c
				}
				if spill_w > 0.01 {
					wet_s := spill_w * smoothstep(0.12, 0.56, y_val)
					rgb = lerp_vec3(rgb, wet_spill, wet_s * 0.82)
				}
				rgb = lerp_vec3(rgb, Vec3{0.095, 0.155, 0.088}, 0.84 * crack)
				if j >= 10 && j <= 16 {
					rgb = lerp_vec3(rgb, Vec3{0.130, 0.235, 0.105}, clamp(1.9 * spill_w * (1.0 - spill_w), f32(0.0), f32(1.0)))
				}
				rgb = lerp_vec3(rgb, Vec3{0.102, 0.194, 0.113}, 0.74 * drip)
				idx := j * N_ANG + i
				b_pos[idx] = pos
				b_col[idx] = {clamp(rgb.x, 0.04, 0.95), clamp(rgb.y, 0.04, 0.95), clamp(rgb.z, 0.04, 0.95), MAT_ROCK}
				b_uv[idx] = {f32(i) / f32(N_ANG), y_val}
			}
		}

		// Pass-5 Singularity (Recipe 086): Replace prof[3..8] lotus relief band with 1152x20 micro-carved
		// concentric lotus-petal groove relief + watertight 4:1 transition fans at row 3 and row 8 + 9 wet mossy drips!
		coarse_bands := [5][2]int{{0, 2}, {9, 12}, {12, 14}, {14, 16}, {16, 20}}
		st := u32(N_ANG)
		for bd in coarse_bands {
			j0, j1 := bd[0], bd[1]
			n_rows := j1 - j0 + 1
			band_base := u32(len(m.verts))
			for r in 0 ..< n_rows {
				jj := j0 + r
				for i in 0 ..< N_ANG {
					idx := jj * N_ANG + i
					append(&m.verts, Vertex3D{b_pos[idx], {0, 0, 0}, b_col[idx], b_uv[idx]})
				}
			}
			for r in 0 ..< n_rows - 1 {
				r0 := band_base + u32(r) * st
				r1 := band_base + u32(r + 1) * st
				for i in 0 ..< N_ANG {
					k := u32((i + 1) % N_ANG)
					a := r0 + u32(i)
					b := r1 + u32(i)
					c := r1 + k
					d := r0 + k
					append(&m.indices, a, b, c, a, c, d)
					n0 := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
					n1 := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[d].pos - m.verts[a].pos)
					m.verts[a].normal += n0 + n1
					m.verts[b].normal += n0
					m.verts[c].normal += n0 + n1
					m.verts[d].normal += n1
				}
			}
			for idx in 0 ..< n_rows * N_ANG {
				vi := int(band_base) + idx
				fb := nature_safe_norm(m.verts[vi].pos - (sp + Vec3{0, 0.45, 0}), {0, 1, 0})
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
			}
		}

		// High-res 1152 x 20 micro-carved lotus-petal band covering prof[3..8] + watertight 4:1 fans to row 2 & row 9
		{
			N_HI :: 1152
			M_HI :: 20
			hi_pos := make([]Vec3, (M_HI + 1) * N_HI, context.temp_allocator)
			hi_col := make([]Vec4, (M_HI + 1) * N_HI, context.temp_allocator)
			hi_uv  := make([]Vec2, (M_HI + 1) * N_HI, context.temp_allocator)
			hi_nrm := make([]Vec3, (M_HI + 1) * N_HI, context.temp_allocator)

			for j in 0 ..= M_HI {
				fj := f32(3.0) + f32(j) * f32(0.25)
				j0 := min(int(fj), 7)
				j1 := j0 + 1
				tj := fj - f32(j0)
				t := f32(j) / f32(M_HI)
				e := math.sin(f32(math.PI) * t)
				w := f32(0.88) * math.sqrt(max(e, f32(0.01)))
				for i in 0 ..< N_HI {
					fi := f32(i) * f32(0.25)
					i0 := int(fi) % N_ANG
					i1 := (i0 + 1) % N_ANG
					ti := fi - math.floor(fi)
					p00 := b_pos[j0 * N_ANG + i0]
					p10 := b_pos[j0 * N_ANG + i1]
					p01 := b_pos[j1 * N_ANG + i0]
					p11 := b_pos[j1 * N_ANG + i1]
					P := lerp_vec3(lerp_vec3(p00, p10, ti), lerp_vec3(p01, p11, ti), tj)

					c00 := b_col[j0 * N_ANG + i0]
					c10 := b_col[j0 * N_ANG + i1]
					c01 := b_col[j1 * N_ANG + i0]
					c11 := b_col[j1 * N_ANG + i1]
					cm := mix_vec4(mix_vec4(c00, c10, ti), mix_vec4(c01, c11, ti), tj)
					rgb := Vec3{cm.x, cm.y, cm.z}

					a := f32(math.TAU) * f32(i) / f32(N_HI)
					u := f32(2.0) * (a / face_step - math.floor(a / face_step + f32(0.5)))
					v := abs(u) / max(w, f32(0.01))
					D := Vec3{math.cos(a), 0, math.sin(a)}
					G := f32(0.0)
					if j > 0 && j < M_HI {
						fade_v := f32(1.0) - karst_smooth(f32(0.73), f32(0.96), v)
						for k in 1 ..= 3 {
							d := abs(v - (f32(0.135) * f32(k) + f32(0.245) * t))
							groove := f32(1.0) - karst_smooth(f32(0.012), f32(0.065), d)
							G += groove * e * fade_v
						}
					}
					P -= D * (f32(0.0032) * G)
					rgb = lerp_vec3(rgb, {0.183, 0.223, 0.205}, min(f32(0.72) * G, f32(0.85)))
					idx := j * N_HI + i
					hi_pos[idx] = P
					hi_col[idx] = {clamp(rgb.x, 0.04, 0.95), clamp(rgb.y, 0.04, 0.95), clamp(rgb.z, 0.04, 0.95), MAT_ROCK}
					hi_uv[idx] = {f32(i) / f32(N_HI), P.y - sp.y}
				}
			}

			// Recompute centered dA x dY normals across the refined lotus relief
			for j in 0 ..= M_HI {
				jm := max(j - 1, 0)
				jp := min(j + 1, M_HI)
				for i in 0 ..< N_HI {
					im := (i + N_HI - 1) % N_HI
					ip := (i + 1) % N_HI
					dA := hi_pos[j * N_HI + ip] - hi_pos[j * N_HI + im]
					dY := hi_pos[jp * N_HI + i] - hi_pos[jm * N_HI + i]
					a := f32(math.TAU) * f32(i) / f32(N_HI)
					D := Vec3{math.cos(a), 0, math.sin(a)}
					n := nature_safe_norm(vec3_cross(dY, dA), D)
					if mesh_dot(n, D) < 0 { n = -n }
					hi_nrm[j * N_HI + i] = n
				}
			}

			// Emit 1152x20 interior lotus band
			hi_base := u32(len(m.verts))
			for idx in 0 ..< (M_HI + 1) * N_HI {
				append(&m.verts, Vertex3D{hi_pos[idx], hi_nrm[idx], hi_col[idx], hi_uv[idx]})
			}
			hst :: u32(N_HI)
			for j in 0 ..< M_HI {
				r0 := hi_base + u32(j) * hst
				r1 := r0 + hst
				for i in 0 ..< N_HI {
					inext := u32((i + 1) % N_HI)
					ia, ib, ic, id := r0 + u32(i), r1 + u32(i), r1 + inext, r0 + inext
					en := hi_nrm[j * N_HI + i]
					nature_push_indexed_tri(m, ia, ib, ic, en)
					nature_push_indexed_tri(m, ia, ic, id, en)
				}
			}

			// Watertight 4:1 transition fans connecting coarse row 2 -> hi row 0, and hi row M_HI -> coarse row 9
			r2_base := u32(len(m.verts))
			for i in 0 ..< N_ANG {
				idx := 2 * N_ANG + i
				a := f32(math.TAU) * f32(i) / f32(N_ANG)
				append(&m.verts, Vertex3D{b_pos[idx], {math.cos(a), 0, math.sin(a)}, b_col[idx], b_uv[idx]})
			}
			r9_base := u32(len(m.verts))
			for i in 0 ..< N_ANG {
				idx := 9 * N_ANG + i
				a := f32(math.TAU) * f32(i) / f32(N_ANG)
				append(&m.verts, Vertex3D{b_pos[idx], {math.cos(a), 0, math.sin(a)}, b_col[idx], b_uv[idx]})
			}
			for ci in 0 ..< N_ANG {
				cn := (ci + 1) % N_ANG
				c2_0 := r2_base + u32(ci)
				c2_1 := r2_base + u32(cn)
				c9_0 := r9_base + u32(ci)
				c9_1 := r9_base + u32(cn)
				f_bot := hi_base
				f_top := hi_base + u32(M_HI) * hst
				a_mid := f32(math.TAU) * (f32(ci) + f32(0.5)) / f32(N_ANG)
				en := Vec3{math.cos(a_mid), 0, math.sin(a_mid)}
				// 4:1 fan at bottom (row 2 -> hi row 0)
				for sub in 0 ..< 4 {
					h0 := f_bot + u32((ci * 4 + sub) % N_HI)
					h1 := f_bot + u32((ci * 4 + sub + 1) % N_HI)
					anchor := (sub < 2) ? c2_0 : c2_1
					nature_push_indexed_tri(m, anchor, h0, h1, en)
				}
				nature_push_indexed_tri(m, c2_0, f_bot + u32((ci * 4 + 2) % N_HI), c2_1, en)

				// 4:1 fan at top (hi row M_HI -> row 9)
				for sub in 0 ..< 4 {
					h0 := f_top + u32((ci * 4 + sub) % N_HI)
					h1 := f_top + u32((ci * 4 + sub + 1) % N_HI)
					anchor := (sub < 2) ? c9_0 : c9_1
					nature_push_indexed_tri(m, h0, anchor, h1, en)
				}
				nature_push_indexed_tri(m, c9_0, c9_1, f_top + u32((ci * 4 + 2) % N_HI), en)
			}

			// 9 wet mossy drip streaks beneath the +Z spillway sampling the refined lotus surface (24x4 each)
			for dk in 0 ..< 9 {
				dh := hash_u32(86180 + u32(dk))
				db := u32(len(m.verts))
				for i in 0 ..= 24 {
					t := f32(i) / f32(24.0)
					y_rel := f32(0.454) - (f32(0.136) + f32(0.119) * dh) * t
					v_row := clamp((y_rel - f32(0.185)) / (f32(0.468) - f32(0.185)), f32(0.0), f32(1.0)) * f32(M_HI)
					rj0 := min(int(v_row), M_HI - 1)
					rt := v_row - f32(rj0)
					rgb := lerp_vec3({0.091, 0.211, 0.092}, {0.183, 0.311, 0.137}, t)
					dcol := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					for j in 0 ..= 4 {
						q := f32(j - 2) * f32(0.5)
						a := f32(math.PI) * f32(0.5) + f32(0.038) * f32(dk - 4) + f32(0.005) * math.sin(f32(6.0) * t + f32(1.71) * f32(dk)) + q * (f32(0.009) - f32(0.006) * t)
						fi := (a / f32(math.TAU)) * f32(N_HI)
						for fi < 0 { fi += f32(N_HI) }
						ri0 := int(fi) % N_HI
						ri1 := (ri0 + 1) % N_HI
						ti := fi - math.floor(fi)
						p_s := lerp_vec3(
							lerp_vec3(hi_pos[rj0 * N_HI + ri0], hi_pos[rj0 * N_HI + ri1], ti),
							lerp_vec3(hi_pos[(rj0 + 1) * N_HI + ri0], hi_pos[(rj0 + 1) * N_HI + ri1], ti),
							rt,
						)
						n_s := nature_safe_norm(lerp_vec3(
							lerp_vec3(hi_nrm[rj0 * N_HI + ri0], hi_nrm[rj0 * N_HI + ri1], ti),
							lerp_vec3(hi_nrm[(rj0 + 1) * N_HI + ri0], hi_nrm[(rj0 + 1) * N_HI + ri1], ti),
							rt,
						), {0, 0, 1})
						lift := f32(0.0008) + f32(0.0017) * (f32(1.0) - q * q) * (f32(1.0) - t)
						append(&m.verts, Vertex3D{p_s + n_s * lift, n_s, dcol, {f32(j) * f32(0.25), t}})
					}
				}
				for i in 0 ..< 24 {
					for j in 0 ..< 4 {
						ia := db + u32(i * 5 + j)
						ib := ia + 1
						ic := ia + 6
						id := ia + 5
						en := m.verts[ia].normal + m.verts[ib].normal
						nature_push_indexed_tri(m, ia, ib, ic, en)
						nature_push_indexed_tri(m, ia, ic, id, en)
					}
				}
			}
		}

		// Submerged dark wet granite floor fan (y = 0.368, cleanly beneath water y = 0.625)
		fl_c := u32(len(m.verts))
		fl_col := Vec4{0.155, 0.220, 0.222, MAT_ROCK}
		append(&m.verts, Vertex3D{sp + Vec3{0, 0.368, 0}, {0, 1, 0}, fl_col, {0.5, 0.5}})
		fl_ring := u32(len(m.verts))
		for i in 0 ..< N_ANG {
			append(&m.verts, Vertex3D{b_pos[20 * N_ANG + i], {0, 1, 0}, fl_col, {0.5, 0.5}})
		}
		for i in 0 ..< N_ANG {
			k := u32((i + 1) % N_ANG)
			append(&m.indices, fl_c, fl_ring + k, fl_ring + u32(i))
		}

		// 24 carved granite lotus-stamen beads tucked cleanly between the 24 outer lotus petals (Recipe 086)
		for k in 0 ..< 24 {
			i := 12 * k + 6
			a := f32(math.TAU) * f32(i) / 288.0
			pb := b_pos[6 * N_ANG + i] - Vec3{0.003 * math.cos(a), 0, 0.003 * math.sin(a)}
			add_clean_ellipsoid(m, pb, {0.014, 0.019, 0.014}, 0.0, 5, 10, {0.564, 0.493, 0.342, MAT_ROCK})
		}

		// 48 smooth dark wet river pebbles resting organically on the basin floor beneath clear spring water!
		for pi in 0 ..< 48 {
			ring := pi / 16
			h0 := hash_u32(u32(15980 + pi * 13))
			h1 := hash_u32(u32(15981 + pi * 17))
			a := f32(math.TAU) * (f32(pi % 16) + 0.5 * f32(ring % 2)) / 16.0 + (h1 - 0.5) * 0.16
			pr := clamp(0.215 + 0.200 * f32(ring) + (h0 - 0.5) * 0.045, f32(0.14), f32(0.67))
			ry := 0.023 + 0.013 * h0
			pc := Vec4{0.105 + 0.080 * h0, 0.145 + 0.075 * h0, 0.148 + 0.052 * h0, MAT_ROCK}
			if pi % 6 == 0 {
				pc = {0.150 + 0.045 * h1, 0.195 + 0.040 * h1, 0.168 + 0.032 * h1, MAT_ROCK} // wet jade river pebble accent
			}
			add_clean_ellipsoid(
				m,
				sp + Vec3{pr * math.cos(a), 0.368 + ry, pr * math.sin(a)},
				{0.042 + 0.012 * h0, ry, 0.033 + 0.010 * h1},
				a + h1 * 1.4, 6, 14, pc,
			)
		}

		// 32 additional varied ochre/slate/jade smooth submerged river pebbles in 2 interstitial rings (Recipe 086)
		peb_pal := [3]Vec3{{0.344, 0.243, 0.139}, {0.133, 0.179, 0.207}, {0.144, 0.251, 0.196}}
		for q in 0 ..< 32 {
			h := hash_u32(u32(86031 + q * 37))
			g := hash_u32(u32(86117 + q * 53))
			a := f32(math.TAU) * (f32(q % 16) + 0.25 + 0.5 * f32(q / 16)) / 16.0 + 0.075 * (g - 0.5)
			r := 0.315 + 0.200 * f32(q / 16) + 0.008 * (h - 0.5)
			ry := 0.010 + 0.007 * g
			c := peb_pal[(q * 7 + q / 4) % 3] * (0.86 + 0.22 * h)
			add_clean_ellipsoid(
				m,
				sp + Vec3{r * math.cos(a), 0.368 + ry - 0.002, r * math.sin(a)},
				{0.021 + 0.006 * h, ry, 0.015 + 0.005 * g},
				a + 2.3 * g, 6, 12, {c.x, c.y, c.z, MAT_ROCK},
			)
		}

		// 18 velvety sculpted mossy cushions clinging to the stone rim & framing the dark wet spillway flanks
		for mi in 0 ..< 18 {
			a: f32
			if mi < 8 {
				sgn: f32 = (mi % 2 == 0) ? 1.0 : -1.0
				a = math.PI * 0.5 + sgn * (0.14 + 0.065 * f32(mi / 2))
			} else {
				a = 1.95 + 3.45 * f32(mi - 8) / 10.0
			}
			hk := hash_u32(u32(16020 + mi * 29))
			y_m: f32 = (mi < 8) ? (0.615 + 0.045 * hk) : (0.715 + 0.018 * hk)
			r_m: f32 = (mi < 8) ? 1.215 : 1.155
			mc := (mi % 2 == 0) ? moss_cap : moss_dk
			add_clean_ellipsoid(
				m,
				sp + Vec3{math.cos(a) * r_m, y_m, math.sin(a) * r_m},
				{0.062 + 0.032 * hk, 0.028 + 0.014 * hk, 0.052 + 0.024 * hk},
				a, 5, 10, mc,
			)
		}
	}

	// ---------------------------------------------------------------------
	// 3. Hollow 16-Seg Beveled Split-Bamboo Aqueduct Trough with 5 Interior Nodal Baffles
	//    + Twin Lashed 3-Leg Tripod Bamboo Trestles with Multi-Turn `add_rope_coil` Hemp Lashings!
	//    (r_out=0.112 > legacy 0.092, r_in=0.056 < legacy 0.068 -> ZERO Z-fighting!)
	// ---------------------------------------------------------------------
	{
		ch_v := aq_lo - aq_hi
		ch_len := math.sqrt(mesh_dot(ch_v, ch_v))
		ch_dir := ch_v / max(ch_len, 1e-4)
		ch_side := nature_safe_norm(vec3_cross({0, 1, 0}, ch_dir), {0, 0, 1})
		ch_up := vec3_cross(ch_dir, ch_side)

		start_p := aq_hi - ch_dir * 0.20 // Deeply embedded inside shadowed stone spring mouth
		LEN_N :: 96
		ARC_N :: 32
		r_out_base: f32 = 0.112
		r_in_base:  f32 = 0.056
		nodes := [5]f32{0.16, 0.32, 0.48, 0.64, 0.84}

		eval_chute_r :: proc(t, a, r_o, r_i: f32, nodes: [5]f32) -> (ro, ri, node_w: f32) {
			ro = r_o + 0.0011 * math.cos(14.0 * a + 1.5 * t) + 0.00035 * math.cos(28.0 * a - 2.0 * t)
			ri = r_i
			node_w = 0.0
			for nt in nodes {
				d := abs(t - nt)
				if d < 0.032 {
					w := 0.5 + 0.5 * math.cos(math.PI * d / 0.032)
					node_w = max(node_w, w)
					ro += 0.012 * w + 0.003 * w * w
					// Interior crescent nodal baffle rising along trough floor (sin(a)^2 peaks at bottom a=-PI/2!)
					sa := math.sin(a)
					ri -= 0.008 * w * sa * sa
				}
			}
			return
		}

		out_grid: [LEN_N + 1][ARC_N + 1]Vec3
		in_grid:  [LEN_N + 1][ARC_N + 1]Vec3
		nw_grid:  [LEN_N + 1]f32

		for li in 0 ..= LEN_N {
			t := f32(li) / f32(LEN_N)
			c_p := lerp_vec3(start_p, aq_lo, t)
			t_rel := (t * (ch_len + 0.20) - 0.20) / max(ch_len, 1e-4)
			for ai in 0 ..= ARC_N {
				a := -math.PI + math.PI * f32(ai) / f32(ARC_N)
				ro, ri, nw := eval_chute_r(t_rel, a, r_out_base, r_in_base, nodes)
				rad_d := ch_side * math.cos(a) + ch_up * math.sin(a)
				lip_lift := (ai == 0 || ai == ARC_N) ? f32(0.010) : f32(0.0)
				out_grid[li][ai] = c_p + rad_d * ro + ch_up * lip_lift
				in_grid[li][ai]  = c_p + rad_d * ri + ch_up * lip_lift
				if ai == ARC_N / 2 { nw_grid[li] = nw }
			}
		}

		// Outer golden-split bamboo rind shell with organic striped fiber coloration (Recipe 087)
		out_base := u32(len(m.verts))
		for li in 0 ..= LEN_N {
			t := f32(li) / f32(LEN_N)
			nw := nw_grid[li]
			for ai in 0 ..= ARC_N {
				a := -math.PI + math.PI * f32(ai) / f32(ARC_N)
				g := 0.50 + 0.24 * math.sin(11.0 * a + 4.0 * t) + 0.16 * math.sin(25.0 * a - 7.0 * t) + 0.10 * math.cos(37.0 * t + 3.0 * a)
				rind := mix_vec4({0.302, 0.386, 0.139, MAT_BAMBOO}, {0.628, 0.568, 0.251, MAT_BAMBOO}, g)
				col := mix_vec4(rind, {0.337, 0.318, 0.119, MAT_BAMBOO}, 0.76 * nw)
				col.w = MAT_BAMBOO
				da := out_grid[li][min(ai + 1, ARC_N)] - out_grid[li][max(ai - 1, 0)]
				dt := out_grid[min(li + 1, LEN_N)][ai] - out_grid[max(li - 1, 0)][ai]
				n := nature_safe_norm(vec3_cross(da, dt), -ch_up)
				append(&m.verts, Vertex3D{out_grid[li][ai], n, col, {f32(ai) / f32(ARC_N), t}})
			}
		}
		// Inner damp weathered split-bamboo trough with 5 interior nodal baffles
		in_base := u32(len(m.verts))
		for li in 0 ..= LEN_N {
			t := f32(li) / f32(LEN_N)
			in_rgb := lerp_vec3({0.553, 0.468, 0.237}, {0.348, 0.365, 0.172}, 0.24 + 0.42 * t)
			col := Vec4{in_rgb.x, in_rgb.y, in_rgb.z, MAT_BAMBOO}
			for ai in 0 ..= ARC_N {
				da := in_grid[li][min(ai + 1, ARC_N)] - in_grid[li][max(ai - 1, 0)]
				dt := in_grid[min(li + 1, LEN_N)][ai] - in_grid[max(li - 1, 0)][ai]
				n := nature_safe_norm(vec3_cross(dt, da), ch_up)
				append(&m.verts, Vertex3D{in_grid[li][ai], n, col, {f32(ai) / f32(ARC_N), t}})
			}
		}
		astride := u32(ARC_N + 1)
		for li in 0 ..< LEN_N {
			for ai in 0 ..< ARC_N {
				oa0 := out_base + u32(li) * astride + u32(ai)
				oa1 := oa0 + 1
				ob0 := oa0 + astride
				ob1 := ob0 + 1
				append(&m.indices, oa0, oa1, ob1, oa0, ob1, ob0)

				ia0 := in_base + u32(li) * astride + u32(ai)
				ia1 := ia0 + 1
				ib0 := ia0 + astride
				ib1 := ib0 + 1
				append(&m.indices, ia0, ib0, ib1, ia0, ib1, ia1)
			}
			// 3-strip chamfered beveled cut bamboo top lips along both longitudinal edges
			for edge in ([2]int{0, ARC_N}) {
				s_sgn: f32 = (edge == 0) ? -1.0 : 1.0
				q: [2][4]Vec3
				for k in 0 ..< 2 {
					o_p, i_p := out_grid[li + k][edge], in_grid[li + k][edge]
					q[k] = {
						o_p,
						o_p - ch_side * (s_sgn * 0.004) + ch_up * 0.003,
						i_p + ch_side * (s_sgn * 0.004) + ch_up * 0.003,
						i_p,
					}
				}
				exp_ns := [3]Vec3{
					nature_safe_norm(ch_up + ch_side * s_sgn, ch_up),
					ch_up,
					nature_safe_norm(ch_up - ch_side * s_sgn, ch_up),
				}
				for j in 0 ..< 3 {
					nature_emit_tri(m, q[0][j], q[1][j], q[1][j + 1], exp_ns[j], bam_cut)
					nature_emit_tri(m, q[0][j], q[1][j + 1], q[0][j + 1], exp_ns[j], bam_cut)
				}
			}
		}
		// Sealed cut bamboo spout end-grain face at aq_lo (li = LEN_N)
		for ai in 0 ..< ARC_N {
			o0, o1 := out_grid[LEN_N][ai], out_grid[LEN_N][ai + 1]
			i0, i1 := in_grid[LEN_N][ai],  in_grid[LEN_N][ai + 1]
			nature_emit_tri(m, o0, o1, i1, ch_dir, bam_cut)
			nature_emit_tri(m, o0, i1, i0, ch_dir, bam_cut)
		}

		// Pass-4 Zenith weathered raised outer bamboo node collars (5 x 96x8 rings with buried axial edges, Recipe 088)
		for nt, nk in nodes {
			col_base := u32(len(m.verts))
			for j in 0 ..= 8 {
				q := f32(j) / 8.0
				w := math.sin(math.PI * q)
				for i in 0 ..= 96 {
					a := -math.PI + math.PI * f32(i) / 96.0
					E := ch_side * math.cos(a) + ch_up * math.sin(a)
					x_off := 0.034 * (q - 0.5) + 0.0014 * math.sin(9.0 * a + f32(nk))
					t_loc := nt + x_off / max(ch_len, 1e-4)
					ro, _, _ := eval_chute_r(t_loc, a, r_out_base, r_in_base, nodes)
					rad := ro - 0.0025 + w * (0.0075 + 0.0011 * math.cos(17.0 * a + f32(nk)) + 0.0012 * math.cos(4.0 * math.PI * q))
					lip_b := 0.010 * max(f32(0.0), 1.0 - min(a + math.PI, -a) * (32.0 / math.PI))
					P := lerp_vec3(aq_hi, aq_lo, t_loc) + E * rad + ch_up * lip_b
					ct := clamp(0.38 + 0.32 * w + 0.18 * math.sin(23.0 * a + 5.0 * q), f32(0.0), f32(1.0))
					rgb := lerp_vec3({0.247, 0.194, 0.066}, {0.604, 0.513, 0.218}, ct)
					append(&m.verts, Vertex3D{P, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {f32(i) / 96.0, q}})
				}
			}
			cstr :: u32(97)
			for j in 0 ..< 8 {
				for i in 0 ..< 96 {
					ia := col_base + u32(j) * cstr + u32(i)
					ib := ia + 1
					ic := ia + cstr + 1
					id := ia + cstr
					am := -math.PI + math.PI * (f32(i) + 0.5) / 96.0
					exp_e := ch_side * math.cos(am) + ch_up * math.sin(am)
					nature_push_indexed_tri(m, ia, ib, ic, exp_e, true)
					nature_push_indexed_tri(m, ia, ic, id, exp_e, true)
				}
			}
			for j in 0 ..= 8 {
				for i in 0 ..= 96 {
					a := -math.PI + math.PI * f32(i) / 96.0
					E := ch_side * math.cos(a) + ch_up * math.sin(a)
					vi := int(col_base) + j * 97 + i
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, E)
				}
			}
		}

		// 6 wet moss tufts (24 tapered curved 5-sided upright blades) + 48 pendant velvet moss filaments (Recipe 087 + 088)
		for e in ([2]f32{-1.0, 1.0}) {
			for k in 0 ..< 3 {
				for j in 0 ..< 4 {
					b_root := aq_lo - ch_dir * (0.006 + 0.014 * f32(k)) + ch_side * (e * (0.077 + 0.009 * f32(j))) + ch_up * 0.011
					L := 0.014 + 0.003 * f32((j + 2 * k) % 4)
					q_off := f32(j) - 1.5
					eval_moss_c :: proc(b, U, D, S: Vec3, L, q, e, u: f32) -> Vec3 {
						return b + U * (L * u - 0.006 * u * u) + D * (0.004 * q * u + 0.007 * u * u) + S * (e * 0.004 * u)
					}
					c_pts: [5]Vec3
					for i in 0 ..= 4 {
						c_pts[i] = eval_moss_c(b_root, ch_up, ch_dir, ch_side, L, q_off, e, f32(i) / 4.0)
					}
					mb := u32(len(m.verts))
					for i in 0 ..< 4 {
						u := f32(i) / 4.0
						rad := 0.0028 * (1.0 - 0.82 * u)
						T := nature_safe_norm(c_pts[i + 1] - c_pts[max(i - 1, 0)], ch_up)
						A := nature_safe_norm(vec3_cross(T, ch_side), ch_dir)
						B := vec3_cross(T, A)
						rgb := lerp_vec3({0.139, 0.238, 0.073}, {0.417, 0.526, 0.174}, u)
						mc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						for s in 0 ..< 5 {
							th := math.TAU * f32(s) / 5.0
							rn := A * math.cos(th) + B * math.sin(th)
							append(&m.verts, Vertex3D{c_pts[i] + rn * rad, rn, mc, {f32(s) / 5.0, u}})
						}
					}
					tip_idx := u32(len(m.verts))
					t_tip := nature_safe_norm(c_pts[4] - c_pts[3], ch_up)
					append(&m.verts, Vertex3D{c_pts[4], t_tip, {0.417, 0.526, 0.174, MAT_MATTE}, {0.5, 1.0}})
					bot_idx := u32(len(m.verts))
					t_bot := nature_safe_norm(c_pts[1] - c_pts[0], ch_up)
					append(&m.verts, Vertex3D{c_pts[0], -t_bot, {0.139, 0.238, 0.073, MAT_MATTE}, {0.5, 0.0}})
					for i in 0 ..< 3 {
						r0 := mb + u32(i * 5)
						r1 := r0 + 5
						for s in 0 ..< 5 {
							sn := u32((s + 1) % 5)
							ia, ib, ic, id := r0 + u32(s), r0 + sn, r1 + sn, r1 + u32(s)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}
					last_r := mb + 15
					for s in 0 ..< 5 {
						sn := u32((s + 1) % 5)
						nature_push_indexed_tri(m, last_r + u32(s), last_r + sn, tip_idx, m.verts[last_r + u32(s)].normal + t_tip)
						nature_push_indexed_tri(m, bot_idx, mb + sn, mb + u32(s), -t_bot)
					}
				}
			}
			// 24 pendant velvet moss filaments per spout flank (48 total, 8x6 capped tubes, Recipe 088)
			Y_up_m := Vec3{0, 1, 0}
			for k in 0 ..< 6 {
				for j in 0 ..< 4 {
					b_p := aq_lo - ch_dir * (0.003 + 0.008 * f32(k)) + ch_side * (e * (0.094 + 0.004 * f32(j))) + ch_up * 0.006
					L_p := 0.031 + 0.006 * f32((3 * k + j) % 5)
					p_pts: [9]Vec3
					for i in 0 ..= 8 {
						u := f32(i) / 8.0
						p_pts[i] = b_p + ch_side * (e * 0.017 * u) + ch_dir * ((0.016 + 0.003 * f32(j)) * u + 0.004 * math.sin(math.PI * u)) - Y_up_m * (L_p * u * u)
					}
					t0_p := nature_safe_norm(p_pts[1] - p_pts[0], -Y_up_m)
					least_p := (abs(t0_p.y) < 0.85) ? Y_up_m : Vec3{1, 0, 0}
					A_p := nature_safe_norm(vec3_cross(t0_p, least_p), ch_side)
					pb_v := u32(len(m.verts))
					for i in 0 ..= 8 {
						u := f32(i) / 8.0
						T_p := nature_safe_norm(p_pts[min(i + 1, 8)] - p_pts[max(i - 1, 0)], t0_p)
						if i > 0 {
							ap := A_p - T_p * mesh_dot(A_p, T_p)
							A_p = (mesh_dot(ap, ap) < 1e-6) ? nature_safe_norm(vec3_cross(T_p, (abs(T_p.y) < 0.85) ? Y_up_m : Vec3{1, 0, 0}), ch_side) : nature_safe_norm(ap, A_p)
						}
						B_p := vec3_cross(T_p, A_p)
						rad_p := 0.00235 * (1.0 - 0.77 * u)
						rgb := lerp_vec3({0.091, 0.173, 0.046}, {0.346, 0.461, 0.123}, u)
						mc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						for s in 0 ..< 6 {
							th := math.TAU * f32(s) / 6.0
							rn := A_p * math.cos(th) + B_p * math.sin(th)
							append(&m.verts, Vertex3D{p_pts[i] + rn * rad_p, rn, mc, {f32(s) / 6.0, u}})
						}
					}
					for i in 0 ..< 8 {
						r0 := pb_v + u32(i * 6)
						r1 := r0 + 6
						for s in 0 ..< 6 {
							sn := u32((s + 1) % 6)
							ia, ib, ic, id := r0 + u32(s), r0 + sn, r1 + sn, r1 + u32(s)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}
					t_e := nature_safe_norm(p_pts[8] - p_pts[7], -Y_up_m)
					c0_p := u32(len(m.verts))
					append(&m.verts, Vertex3D{p_pts[0], -t0_p, {0.091, 0.173, 0.046, MAT_MATTE}, {0.5, 0.0}})
					r0_p := u32(len(m.verts))
					for s in 0 ..< 6 { append(&m.verts, Vertex3D{m.verts[pb_v + u32(s)].pos, -t0_p, {0.091, 0.173, 0.046, MAT_MATTE}, {0, 0}}) }
					for s in 0 ..< 6 { nature_push_indexed_tri(m, c0_p, r0_p + u32((s + 1) % 6), r0_p + u32(s), -t0_p) }

					c1_p := u32(len(m.verts))
					append(&m.verts, Vertex3D{p_pts[8], t_e, {0.346, 0.461, 0.123, MAT_MATTE}, {0.5, 1.0}})
					r1_p := u32(len(m.verts))
					for s in 0 ..< 6 { append(&m.verts, Vertex3D{m.verts[pb_v + 48 + u32(s)].pos, t_e, {0.346, 0.461, 0.123, MAT_MATTE}, {0, 1}}) }
					for s in 0 ..< 6 { nature_push_indexed_tri(m, c1_p, r1_p + u32(s), r1_p + u32((s + 1) % 6), t_e) }
				}
			}
		}

		// Twin 3-legged lashed tripod bamboo trestles with multi-turn `add_rope_coil` & crossed opposing hemp helices (Recipe 087)
		horiz_d := nature_safe_norm({ch_dir.x, 0, ch_dir.z}, {1, 0, 0})
		for si in 0 ..< 2 {
			t_tr := 0.40 + f32(si) * 0.36
			c_p := lerp_vec3(aq_hi, aq_lo, t_tr)
			joint := c_p - Vec3{0, 0.135, 0}

			leg_offs := [3]Vec3{
				 ch_side * 0.36,
				-ch_side * 0.36,
				-horiz_d * 0.30 - ch_side * 0.16,
			}
			for lo, li_k in leg_offs {
				foot := c_p + lo
				foot.y = terrain_height(foot.x, foot.z)
				// Grounded mossy footing stone beneath every tripod pole (smooth 8x16)
				add_clean_ellipsoid(m, foot + Vec3{0, -0.025, 0}, {0.16, 0.085, 0.145}, 0.25 + f32(li_k), 8, 16, {0.25, 0.34, 0.19, MAT_ROCK})
				foot.y += 0.035
				tip := joint + (joint - foot) * 0.20
				add_cylinder_between(m, foot, tip, 0.047, 0.038, 16, bam_leg)
				for nj in 1 ..= 3 {
					nt := f32(nj) * 0.26
					np := lerp_vec3(foot, tip, nt)
					ax := nature_safe_norm(tip - foot, {0, 1, 0})
					nr := lerp_f32(0.047, 0.038, nt) * 1.15
					add_cylinder_between(m, np - ax * 0.015, np + ax * 0.015, nr, nr, 16, bam_node, false)
				}
			}

			add_cylinder_between(m, c_p - Vec3{0, 0.135, 0} - ch_side * 0.175, c_p - Vec3{0, 0.135, 0} + ch_side * 0.175, 0.042, 0.042, 16, bam_leg)
			add_rope_coil(m, joint + Vec3{0, 0.015, 0}, 0.078, 0.0095, 5, 0.021, hemp_col)
			add_rope_coil(m, joint + Vec3{0, -0.045, 0}, 0.068, 0.0090, 3, 0.019, {0.48, 0.34, 0.18, MAT_MATTE})

			// Crossed opposing 3-turn hemp lashings with buried tails wrapping each tripod joint
			Y_up := Vec3{0, 1, 0}
			for h_sgn in ([2]f32{-1.0, 1.0}) {
				h_pts: [97]Vec3
				for i in 0 ..= 96 {
					u := f32(i) / 96.0
					a := h_sgn * 6.0 * math.PI * u + 0.35
					tail := 1.0 - smoothstep(0.0, 0.045, min(u, 1.0 - u))
					R := 0.089 + 0.004 * h_sgn - 0.024 * tail
					B := ch_side * math.cos(a) + horiz_d * math.sin(a)
					h_pts[i] = joint + Y_up * (-0.071 + 0.099 * u) + B * R
				}
				hb := u32(len(m.verts))
				for i in 0 ..= 96 {
					u := f32(i) / 96.0
					T := nature_safe_norm(h_pts[min(i + 1, 96)] - h_pts[max(i - 1, 0)], ch_side)
					least := (abs(T.y) < 0.85) ? Y_up : ch_side
					A := nature_safe_norm(vec3_cross(T, least), horiz_d)
					B := vec3_cross(T, A)
					rgb := lerp_vec3({0.433, 0.292, 0.143}, {0.691, 0.532, 0.295}, 0.5 + 0.5 * math.sin(42.0 * math.PI * u))
					hc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					for s in 0 ..< 6 {
						th := math.TAU * f32(s) / 6.0
						rn := A * math.cos(th) + B * math.sin(th)
						append(&m.verts, Vertex3D{h_pts[i] + rn * 0.0034, rn, hc, {f32(s) / 6.0, u}})
					}
				}
				for i in 0 ..< 96 {
					r0 := hb + u32(i * 6)
					r1 := r0 + 6
					for s in 0 ..< 6 {
						sn := u32((s + 1) % 6)
						ia, ib, ic, id := r0 + u32(s), r0 + sn, r1 + sn, r1 + u32(s)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
				// Capped buried hemp tail ends
				t0 := nature_safe_norm(h_pts[1] - h_pts[0], ch_side)
				t1 := nature_safe_norm(h_pts[96] - h_pts[95], ch_side)
				c0_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{h_pts[0], -t0, hemp_col, {0.5, 0.0}})
				r0_i := u32(len(m.verts))
				for s in 0 ..< 6 { append(&m.verts, Vertex3D{m.verts[hb + u32(s)].pos, -t0, hemp_col, {0, 0}}) }
				for s in 0 ..< 6 { nature_push_indexed_tri(m, c0_i, r0_i + u32((s + 1) % 6), r0_i + u32(s), -t0) }

				c1_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{h_pts[96], t1, hemp_col, {0.5, 1.0}})
				r1_i := u32(len(m.verts))
				for s in 0 ..< 6 { append(&m.verts, Vertex3D{m.verts[hb + 96 * 6 + u32(s)].pos, t1, hemp_col, {0, 1}}) }
				for s in 0 ..< 6 { nature_push_indexed_tri(m, c1_i, r1_i + u32(s), r1_i + u32((s + 1) % 6), t1) }
			}

			// Pass-4 Zenith outer crossed hemp lashings (96x8, buried ends) & 2 dangling knotted rope tails (16x8, Recipe 088)
			for h_sgn in ([2]f32{-1.0, 1.0}) {
				z_pts: [97]Vec3
				for i in 0 ..= 96 {
					u := f32(i) / 96.0
					a := 0.35 + h_sgn * 4.0 * math.PI * u
					B := ch_side * math.cos(a) + horiz_d * math.sin(a)
					tuck := 1.0 - smoothstep(0.0, 0.075, min(u, 1.0 - u))
					z_pts[i] = joint + Y_up * (-0.066 + 0.092 * u) + B * (0.100 + 0.004 * h_sgn - 0.033 * tuck)
				}
				t0_z := nature_safe_norm(z_pts[1] - z_pts[0], ch_side)
				A_z := nature_safe_norm(vec3_cross(t0_z, (abs(t0_z.y) < 0.85) ? Y_up : Vec3{1, 0, 0}), horiz_d)
				zb := u32(len(m.verts))
				for i in 0 ..= 96 {
					u := f32(i) / 96.0
					T_z := nature_safe_norm(z_pts[min(i + 1, 96)] - z_pts[max(i - 1, 0)], t0_z)
					if i > 0 {
						ap := A_z - T_z * mesh_dot(A_z, T_z)
						A_z = (mesh_dot(ap, ap) < 1e-6) ? nature_safe_norm(vec3_cross(T_z, (abs(T_z.y) < 0.85) ? Y_up : Vec3{1, 0, 0}), horiz_d) : nature_safe_norm(ap, A_z)
					}
					B_z := vec3_cross(T_z, A_z)
					rgb := lerp_vec3({0.386, 0.251, 0.119}, {0.714, 0.554, 0.319}, 0.5 + 0.5 * math.cos(36.0 * math.PI * u))
					hc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					for s in 0 ..< 8 {
						th := math.TAU * f32(s) / 8.0
						rn := A_z * math.cos(th) + B_z * math.sin(th)
						append(&m.verts, Vertex3D{z_pts[i] + rn * 0.0035, rn, hc, {f32(s) / 8.0, u}})
					}
				}
				for i in 0 ..< 96 {
					r0 := zb + u32(i * 8)
					r1 := r0 + 8
					for s in 0 ..< 8 {
						sn := u32((s + 1) % 8)
						ia, ib, ic, id := r0 + u32(s), r0 + sn, r1 + sn, r1 + u32(s)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}

				// Dangling knotted hemp tail (16x8 capped tube)
				b_tail := joint + ch_side * (h_sgn * 0.074) + horiz_d * 0.036 - Y_up * 0.046
				tail_pts: [17]Vec3
				for i in 0 ..= 16 {
					u := f32(i) / 16.0
					tail_pts[i] = b_tail + ch_side * (h_sgn * (0.028 * u + 0.009 * math.sin(math.PI * u))) + horiz_d * (0.013 * math.sin(2.0 * math.PI * u)) - Y_up * ((0.123 + 0.019 * h_sgn) * u)
				}
				t0_tl := nature_safe_norm(tail_pts[1] - tail_pts[0], -Y_up)
				A_tl := nature_safe_norm(vec3_cross(t0_tl, (abs(t0_tl.x) < 0.85) ? Vec3{1, 0, 0} : Vec3{0, 0, 1}), ch_side)
				tail_col := Vec4{0.552, 0.395, 0.201, MAT_MATTE}
				tlb := u32(len(m.verts))
				for i in 0 ..= 16 {
					u := f32(i) / 16.0
					T_tl := nature_safe_norm(tail_pts[min(i + 1, 16)] - tail_pts[max(i - 1, 0)], t0_tl)
					if i > 0 {
						ap := A_tl - T_tl * mesh_dot(A_tl, T_tl)
						A_tl = (mesh_dot(ap, ap) < 1e-6) ? nature_safe_norm(vec3_cross(T_tl, (abs(T_tl.x) < 0.85) ? Vec3{1, 0, 0} : Vec3{0, 0, 1}), ch_side) : nature_safe_norm(ap, A_tl)
					}
					B_tl := vec3_cross(T_tl, A_tl)
					rad_tl := 0.0041 * (1.0 - 0.42 * u)
					for s in 0 ..< 8 {
						th := math.TAU * f32(s) / 8.0
						rn := A_tl * math.cos(th) + B_tl * math.sin(th)
						append(&m.verts, Vertex3D{tail_pts[i] + rn * rad_tl, rn, tail_col, {f32(s) / 8.0, u}})
					}
				}
				for i in 0 ..< 16 {
					r0 := tlb + u32(i * 8)
					r1 := r0 + 8
					for s in 0 ..< 8 {
						sn := u32((s + 1) % 8)
						ia, ib, ic, id := r0 + u32(s), r0 + sn, r1 + sn, r1 + u32(s)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
				t1_tl := nature_safe_norm(tail_pts[16] - tail_pts[15], -Y_up)
				tc0 := u32(len(m.verts))
				append(&m.verts, Vertex3D{tail_pts[0], -t0_tl, tail_col, {0.5, 0.0}})
				tr0 := u32(len(m.verts))
				for s in 0 ..< 8 { append(&m.verts, Vertex3D{m.verts[tlb + u32(s)].pos, -t0_tl, tail_col, {0, 0}}) }
				for s in 0 ..< 8 { nature_push_indexed_tri(m, tc0, tr0 + u32((s + 1) % 8), tr0 + u32(s), -t0_tl) }

				tc1 := u32(len(m.verts))
				append(&m.verts, Vertex3D{tail_pts[16], t1_tl, tail_col, {0.5, 1.0}})
				tr1 := u32(len(m.verts))
				for s in 0 ..< 8 { append(&m.verts, Vertex3D{m.verts[tlb + 16 * 8 + u32(s)].pos, t1_tl, tail_col, {0, 1}}) }
				for s in 0 ..< 8 { nature_push_indexed_tri(m, tc1, tr1 + u32(s), tr1 + u32((s + 1) % 8), t1_tl) }
			}
		}
	}

	// ---------------------------------------------------------------------
	// 4. Nine Lush Arched 9-Frond Woodland Fern Rosettes (with Tightly Spiraled Fiddlehead Croziers),
	//    Multi-Bloom Wild Mountain Orchids, Hanging Cliff Ivy Garlands & 3 Hovering Sichuan Dragonflies!
	//    (Strictly clear of eastern refill flagstones & spring_inkstone at {-10.8, 14.8}!)
	// ---------------------------------------------------------------------
	ground_ferns := [4]Vec3{
		{-1.38, 0.86,  0.88},
		{-1.50, 0.80, -0.86},
		{-0.62, 0.74, -1.46},
		{ 0.76, 0.72,  1.26},
	}
	for f, i in ground_ferns {
		fx, fz := sp.x + f.x, sp.z + f.z
		add_fern_rosette(m, {fx, terrain_height(fx, fz), fz}, f.y, 0.32 + 1.13 * f32(i), u32(31810 + i * 71), 7, true, true)
	}
	for ri, j in ([5]int{0, 1, 2, 3, 5}) {
		rk := rocks[ri]
		root := inlet + Vec3{rk.dx, rk.crown_dy + 0.070, rk.dz}
		add_fern_rosette(m, root, 0.58 + 0.035 * f32(j), 0.47 + 1.19 * f32(j), u32(32100 + j * 71), 7, true, true)
	}

	// 3 Locked Wild Mountain Orchids (Recipe 077 + 087) + 1 sunlit foreground orchid beside spring basin & flagstones!
	add_wild_orchid(m, inlet + Vec3{rocks[1].dx + 0.22, rocks[1].crown_dy + 0.066, rocks[1].dz + 0.08}, 0.88, 0.52)
	add_wild_orchid(m, inlet + Vec3{rocks[3].dx + 0.18, rocks[3].crown_dy + 0.066, rocks[3].dz + 0.06}, 0.82, 1.85)
	ox, oz := sp.x - 1.56, sp.z + 0.38
	add_wild_orchid(m, {ox, terrain_height(ox, oz) - 0.008, oz}, 0.78, 0.94)
	fx_o, fz_o := sp.x + 1.12, sp.z + 0.94
	add_wild_orchid(m, {fx_o, terrain_height(fx_o, fz_o) - 0.008, fz_o}, 0.96, 0.48)

	// 2 Hanging Cliffside Ivy Vine Garlands draping over the Mountain Spring grotto cliff (Recipe 079 + 090)
	add_hanging_vine_garland(m, inlet + Vec3{-0.34, 0.47,  1.27}, {1, 0, 0}, 1.04, 1.00, 0.35)
	add_hanging_vine_garland(m, inlet + Vec3{-0.58, 0.52, -1.33}, {1, 0, 0}, 0.93, 0.91, 2.25)

	// 5 Gleaming Hovering 3D Sichuan Dragonflies above the Mountain Spring basin (Recipes 084 + 087, static airborne)
	z4_add_hover_dragonfly(m, sp + Vec3{-0.36, 1.165,  0.38},  0.48, -0.21, 1.04, false)
	z4_add_hover_dragonfly(m, sp + Vec3{ 0.29, 0.995, -0.32},  2.34,  0.18, 0.93, true)
	z4_add_hover_dragonfly(m, sp + Vec3{ 0.48, 1.285,  0.46}, -0.76,  0.29, 1.10, false)
	z4_add_hover_dragonfly(m, sp + Vec3{-0.53, 1.365, -0.24},  1.37,  0.16, 0.98, false)
	z4_add_hover_dragonfly(m, sp + Vec3{ 0.16, 1.455,  0.17}, -1.86, -0.24, 0.90, true)
}

// Distant poetic ridge silhouette pine (high on backdrop karst crests).
@(private)
add_distant_crest_pine :: proc(m: ^Mesh_Data, p: Vec3, h, yaw: f32, seed: u32) {
	bark := Vec4{0.15, 0.14, 0.11, MAT_WOOD}
	ink  := Vec4{0.07, 0.17, 0.14, MAT_MATTE}
	jade := Vec4{0.13, 0.27, 0.19, MAT_MATTE}
	w := rot_y({1, 0, 0}, yaw)
	k := p + Vec3{0, h * 0.48, 0} + w * (h * 0.095)
	t := p + Vec3{0, h * 0.90, 0} + w * (h * 0.34)
	add_cylinder_between(m, p, k, h * 0.048, h * 0.028, 9, bark, false)
	add_cylinder_between(m, k, t, h * 0.028, h * 0.012, 9, bark, false)
	for i in 0 ..< 4 {
		f := f32(i) / 4.0
		a := k + (t - k) * f
		side: f32 = (i % 2 == 0) ? 1.0 : -1.0
		r := h * (0.27 - 0.08 * f)
		d := rot_y(w, (hash_u32(seed + u32(i)) - 0.5) * 1.1)
		b := a + d * (r * side) + Vec3{0, h * 0.055, 0}
		add_cylinder_between(m, a, b, h * 0.018, h * 0.007, 7, bark, false)
		add_clean_ellipsoid(m, b, {r, h * 0.056, r * 0.66}, yaw, 5, 10, ink)
		add_clean_ellipsoid(m, b + w * (r * 0.26) + Vec3{0, h * 0.036, 0}, {r * 0.72, h * 0.044, r * 0.56}, yaw, 5, 10, jade)
	}
	add_clean_ellipsoid(m, t, {h * 0.22, h * 0.068, h * 0.16}, yaw, 5, 10, jade)
}


// =========================================================================
// 2. SHARED TREE SKELETONS, GNARLED BUTTRESS ROOTS, FLUTED ANCIENT BARK
//    & 3-LEVEL HIERARCHICAL BRANCHING (Huangshan Pines, Maples, Bamboo)
// =========================================================================
Pine_Placement :: struct { x, z, z_scale, lean: f32 }
PINE_POSITIONS :: [12]Pine_Placement{
	{8.2, -19.5, 1.25, -1.0},  // Iconic pine shading the cliff overlook
	{-8.2, -26.0, 1.35, 0.8},
	{-8.0, -11.0, 1.20, 1.0},
	{11.5, -5.0, 1.10, -0.7},
	{-6.5, 1.5, 1.15, 0.9},
	{9.5, 15.5, 1.30, -0.8},
	{-9.5, 18.0, 1.15, 0.6},
	{14.0, 29.0, 1.20, -0.5},
	{-14.0, 35.0, 1.25, 0.7},
	{5.5, -34.0, 1.40, -1.0},
	{-12.0, -35.0, 1.35, 0.9},
	{18.0, -16.0, 1.30, -0.8},
}

Maple_Placement :: struct { x, z, scale, yaw: f32 }
MAPLE_POSITIONS :: [5]Maple_Placement{
	{6.8,  36.2, 1.12,  0.60}, // Cloud & Pine Inn courtyard north edge
	{-8.2, 22.4, 1.05,  2.30}, // Village Tea Shop approach / Paifang corner
	{12.6, 13.8, 1.10, -0.90}, // Eastern riverbank overlooking Arched Stone Bridge
	{10.2, -14.2, 1.05, 1.40}, // Southeastern Scenic Overlook cliff rim (clear of camera ray)
	{-5.6, -34.2, 0.96, 0.20}, // Northern Pass cliff shoulder piercing morning mist
}

@(private)
prop_on_dry_bank :: proc(x, z: f32) -> bool {
	return raw_terrain_height(x, z) >= -0.10
}

@(private)
pine_spine :: proc(base: Vec3, scale, yaw: f32, seed: u32) -> [7]Vec3 {
	s := (scale > 0.05) ? scale : 1.0
	k := 0.84 + hash_u32(seed + 41) * 0.34
	tw := (hash_u32(seed + 17) - 0.5) * 0.42
	p := [7]Vec3{
		{ 0.00, -0.26,  0.00},
		{-0.09,  0.54,  0.05 + tw * 0.14},
		{ 0.08,  1.42,  0.12 + tw * 0.28},
		{ 0.36,  2.26,  0.08 + tw * 0.22},
		{ 0.30,  3.08, -0.09 + tw * 0.10},
		{ 0.52,  3.82, -0.06},
		{ 0.64,  4.46,  0.07},
	}
	for &v in p {
		v.x *= k
		v = base + rot_y(v * s, yaw)
	}
	return p
}

@(private)
pine_limb :: proc(p: [7]Vec3, i: int, scale, yaw: f32, seed: u32) -> [4]Vec3 {
	s := (scale > 0.05) ? scale : 1.0
	h := seed + u32(i * 97)
	a := yaw + f32(i) * 2.3999632 + hash_u32(h) * 0.38
	r := (1.56 - 0.14 * f32(i) + 0.18 * hash_u32(h + 1)) * s
	o := lerp_vec3(p[2 + i / 2], p[3 + i / 2], 0.18 + 0.52 * f32(i % 2))
	d := rot_y({r, 0, 0}, a)
	w := vec3_norm({-d.z, 0, d.x}) * s
	return {
		o,
		o + d * 0.33 + w * 0.08 + Vec3{0, 0.14 * s, 0},
		o + d * 0.72 + w * 0.13 + Vec3{0, 0.24 * s, 0},
		o + d        + Vec3{0, 0.44 * s, 0},
	}
}

// Sculpted raised triangular bark/pinecone scute replacing an outward face ABC (Recipe 080).
// Returns true if committed; on any degenerate/safety guard failure returns false so caller emits ABC cleanly.
@(private="file")
nature_emit_bark_scute :: proc(
	m: ^Mesh_Data,
	A, B, C, expected_n: Vec3,
	d_lift: f32,
	col_rim, col_apex: Vec4,
	guard_pr11: bool,
	base_pos: Vec3,
	d_road_base: f32,
	in_ov_base: bool,
) -> bool {
	if !nature_finite3(A) || !nature_finite3(B) || !nature_finite3(C) {
		return false
	}
	ab := B - A
	ac := C - A
	cr := vec3_cross(ab, ac)
	d2 := mesh_dot(cr, cr)
	if d2 <= 1e-16 || math.is_nan(d2) {
		return false
	}
	N := cr / math.sqrt(d2)
	pA, pB, pC := A, B, C
	if mesh_dot(N, expected_n) < 0 {
		pB, pC = C, B
		N = -N
	}
	e0 := math.sqrt(mesh_dot(pB - pA, pB - pA))
	e1 := math.sqrt(mesh_dot(pC - pB, pC - pB))
	e2 := math.sqrt(mesh_dot(pA - pC, pA - pC))
	min_edge := min(e0, min(e1, e2))
	if min_edge < 1e-4 {
		return false
	}
	d := min(d_lift, 0.18 * min_edge)
	if d <= 1e-5 {
		return false
	}
	G := (pA + pB + pC) / 3.0
	a := lerp_vec3(pA, G, 0.24) + N * d
	b := lerp_vec3(pB, G, 0.33) + N * d
	c := lerp_vec3(pC, G, 0.19) + N * d
	F := a * 0.24 + b * 0.31 + c * 0.45 + N * (0.42 * d)
	if !nature_finite3(a) || !nature_finite3(b) || !nature_finite3(c) || !nature_finite3(F) {
		return false
	}
	if guard_pr11 {
		if nature_root_tri_blocked(a, b, F, base_pos, d_road_base, in_ov_base) ||
		   nature_root_tri_blocked(b, c, F, base_pos, d_road_base, in_ov_base) ||
		   nature_root_tri_blocked(c, a, F, base_pos, d_road_base, in_ov_base) {
			return false
		}
	}
	// Emit 6 bevel rim triangles + 3 raised apex triangles with guaranteed outward flat normals
	nature_emit_tri(m, pA, pB, b, N, col_rim)
	nature_emit_tri(m, pA, b, a, N, col_rim)
	nature_emit_tri(m, pB, pC, c, N, col_rim)
	nature_emit_tri(m, pB, c, b, N, col_rim)
	nature_emit_tri(m, pC, pA, a, N, col_rim)
	nature_emit_tri(m, pC, a, c, N, col_rim)
	nature_emit_tri(m, a, b, F, N, col_apex)
	nature_emit_tri(m, b, c, F, N, col_apex)
	nature_emit_tri(m, c, a, F, N, col_apex)
	return true
}

// 6-8 undulating Catmull-Rom S-curving buttress roots splitting into forked secondary rootlets,
// arching -0.45m into terrain with fluted bark, jade-moss upper cushions, optional hero bark scutes
// & strict PR #11 full-triangle clearance audit (Recipe 097 + 080)!
@(private="file")
add_gnarled_buttress_roots :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	s, yaw: f32,
	seed: u32,
	bark, moss: Vec4,
	segs_len := 16,
	segs_rad := 16,
	hero_scutes := false,
) {
	n_roots := 6 + int(seed % 3) // 6, 7, or 8 undulating S-curving buttress roots
	up := Vec3{0, 1, 0}
	d_road_base := abs(base.x - road_center_x(base.z))
	in_ov_base := base.x >= 2.2 && base.x <= 10.2 && base.z >= -20.6 && base.z <= -13.4
	knots := [7]f32{-0.055, 0.0, 0.055, -0.038, 0.042, 0.0, -0.042}

	for ri in 0 ..< n_roots {
		h := seed + u32(ri * 113 + 17)
		a := yaw + math.TAU * f32(ri) / f32(n_roots) + (hash_u32(h) - 0.5) * 0.14
		d := rot_y({1, 0, 0}, a)
		b_lat := vec3_cross(d, up)
		desired_l := s * (0.92 + 0.44 * hash_u32(h + 1))
		r_len := nature_root_safe_reach(base, d, desired_l)
		if r_len < 0.22 {
			continue
		}
		sc := min(s, r_len / 0.85)
		ph := math.TAU * hash_u32(h + 2)
		s_curve_sgn: f32 = (ri % 2 == 0) ? 1.0 : -1.0

		for limb in 0 ..< 3 {
			fork := limb != 0
			side := f32(limb * 2 - 3)
			n_l := fork ? clamp(segs_len * 5 / 8, 8, 12) : clamp(segs_len, 10, 18)
			n_r := fork ? clamp(segs_rad * 3 / 4, 8, 12) : clamp(segs_rad, 8, 16)

			base_v := u32(len(m.verts))
			valid := true
			for k in 0 ..= n_l {
				u := f32(k) / f32(n_l)
				t := fork ? (0.50 + 0.50 * u) : u
				q := 1.0 - t
				ci := min(int(t * 4.0), 3)
				x := t * 4.0 - f32(ci)
				A, B, C, D := knots[ci], knots[ci + 1], knots[ci + 2], knots[ci + 3]
				lat := s_curve_sgn * 0.5 * (2.0 * B + x * ((C - A) + x * ((2.0 * A - 5.0 * B + 4.0 * C - D) + x * (3.0 * B - 3.0 * C + D - A))))
				cx := base + d * (r_len * (0.045 + 0.90 * t)) + b_lat * (sc * (lat + (fork ? side * 0.155 * u : 0.0)))
				z_dive := smoothstep(0.68, 1.0, t)
				cx.y = terrain_height(cx.x, cx.z) + sc * (0.28 * q * q + 0.065 * math.sin(math.PI * t)) - 0.45 * z_dive

				for j in 0 ..< n_r {
					ang := math.TAU * f32(j) / f32(n_r)
					cb, sb := math.cos(ang), math.sin(ang)
					f := sc * (1.0 + 0.085 * math.cos(5.0 * ang + ph + 2.0 * t) + 0.035 * math.cos(3.0 * ang - 3.0 * t))
					jade := clamp(smoothstep(0.18, 0.92, sb) * (0.72 + 0.22 * math.sin(13.0 * t + ph + cb)) * (1.0 - 0.30 * z_dive), f32(0.0), f32(0.94))
					w_r := fork ? (0.010 + 0.022 * (1.0 - u)) : (0.014 + 0.17 * q * q)
					v_r := fork ? (0.014 + 0.032 * (1.0 - u)) : (0.016 + 0.31 * q * q)
					p := cx + b_lat * (cb * f * w_r) + up * (sb * f * v_r * (1.0 + 0.19 * jade))

					if !nature_finite3(p) {
						valid = false
					}
					// Strict PR #11 per-vertex safety guard across ALL stations
					d_road_p := abs(p.x - road_center_x(p.z))
					if d_road_base >= 3.25 && d_road_p < 3.25 {
						valid = false
					} else if d_road_base < 3.25 && k >= 1 && d_road_p < d_road_base - 0.04 {
						valid = false
					}
					if valid && k >= 1 {
						dv := Vec3{p.x - base.x, 0, p.z - base.z}
						rr := math.sqrt(mesh_dot(dv, dv))
						if rr > max(0.24 * sc, f32(0.18)) {
							if nature_root_safe_reach(base, dv / rr, rr) + 0.01 < rr {
								valid = false
							}
						}
					}

					col := mix_vec4(bark, mix_vec4(moss, Vec4{0.18, 0.39, 0.19, MAT_WOOD}, 0.42), jade)
					shade := 0.84 + 0.16 * max(sb, -0.3) + 0.07 * math.cos(5.0 * ang + ph)
					col = {clamp(col.x * shade, 0.04, 0.95), clamp(col.y * shade, 0.04, 0.95), clamp(col.z * shade, 0.04, 0.95), MAT_WOOD}
					append(&m.verts, Vertex3D{p, {0, 0, 0}, col, {t, 0.5 + 0.5 * cb}})
				}
			}

			// Recipe 097: Whole-limb full-triangle PR #11 AABB & degeneracy preflight before index emission!
			st := u32(n_r)
			if valid {
				for k in 0 ..< n_l {
					r0 := base_v + u32(k) * st
					r1 := base_v + u32(k + 1) * st
					for j in 0 ..< n_r {
						jn := u32((j + 1) % n_r)
						pa := m.verts[r0 + u32(j)].pos
						pb := m.verts[r1 + u32(j)].pos
						pc := m.verts[r1 + jn].pos
						pd := m.verts[r0 + jn].pos
						if nature_root_tri_blocked(pa, pb, pc, base, d_road_base, in_ov_base) ||
						   nature_root_tri_blocked(pa, pc, pd, base, d_road_base, in_ov_base) {
							valid = false
							break
						}
					}
					if !valid { break }
				}
			}

			if !valid {
				resize(&m.verts, int(base_v))
				if !fork {
					break
				}
				continue
			}

			// Pick highest-Y quad face per station k in 3..<7 on accepted main root for mossy bark scutes (Recipe 080)
			scute_j: [18]int
			for &sj in scute_j { sj = -1 }
			if hero_scutes && !fork {
				for k in 3 ..< min(7, n_l) {
					r0 := base_v + u32(k) * st
					r1 := base_v + u32(k + 1) * st
					best_j := -1
					best_y := f32(-1e9)
					for j in 0 ..< n_r {
						jn := u32((j + 1) % n_r)
						cy := (m.verts[r0 + u32(j)].pos.y + m.verts[r1 + u32(j)].pos.y + m.verts[r1 + jn].pos.y) / 3.0
						if cy > best_y {
							best_y = cy
							best_j = j
						}
					}
					scute_j[k] = best_j
				}
			}

			for k in 0 ..< n_l {
				r0 := base_v + u32(k) * st
				r1 := base_v + u32(k + 1) * st
				for j in 0 ..< n_r {
					jn := u32((j + 1) % n_r)
					a_i := r0 + u32(j)
					b_i := r1 + u32(j)
					c_i := r1 + jn
					d_i := r0 + jn
					pa, pb, pc, pd := m.verts[a_i].pos, m.verts[b_i].pos, m.verts[c_i].pos, m.verts[d_i].pos
					rad_ref := b_lat * math.cos(math.TAU * (f32(j) + 0.5) / f32(n_r)) + up * math.sin(math.TAU * (f32(j) + 0.5) / f32(n_r))

					did_scute := false
					if hero_scutes && !fork && k < 18 && scute_j[k] == j {
						H_s := hash_u32(seed + u32(137 * (k + 10 * ri) + 31 * j))
						n_est := nature_safe_norm(vec3_cross(pb - pa, pc - pa), rad_ref)
						if mesh_dot(n_est, rad_ref) < 0 { n_est = -n_est }
						is_moss := H_s < 0.38 && n_est.y > -0.18
						rim_c  := is_moss ? Vec4{0.158, 0.213, 0.105, MAT_WOOD} : Vec4{0.245, 0.153, 0.096, MAT_WOOD}
						apex_c := is_moss ? Vec4{0.254, 0.314, 0.149, MAT_WOOD} : Vec4{0.342, 0.226, 0.143, MAT_WOOD}
						did_scute = nature_emit_bark_scute(m, pa, pb, pc, rad_ref, (0.005 + 0.006 * H_s) * s, rim_c, apex_c, true, base, d_road_base, in_ov_base)
						if did_scute {
							cr0 := vec3_cross(pb - pa, pc - pa)
							if mesh_dot(cr0, rad_ref) < 0 { cr0 = -cr0 }
							m.verts[a_i].normal += cr0
							m.verts[b_i].normal += cr0
							m.verts[c_i].normal += cr0
						}
					}
					if !did_scute {
						nature_push_indexed_tri(m, a_i, b_i, c_i, rad_ref, true)
					}
					nature_push_indexed_tri(m, a_i, c_i, d_i, rad_ref, true)
				}
			}
			for k in 0 ..= n_l {
				for j in 0 ..< n_r {
					vi := int(base_v) + k * n_r + j
					b_ang := math.TAU * f32(j) / f32(n_r)
					fb := nature_safe_norm(b_lat * math.cos(b_ang) + up * math.sin(b_ang), up)
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
				}
			}
		}
	}
}

// Optional lower-trunk bark ridge & shelf-fungi anchor capture for Hero Huangshan Pines (Recipe 079)
@(private="file")
Z4_Bark_Anchor :: struct {
	g:     Vec3,
	d:     Vec3,
	valid: bool,
}

@(private="file")
Z4_Bark_Capture :: struct {
	bands: [6][8]Z4_Bark_Anchor,
	fungi: [3]Z4_Bark_Anchor,
	fungi_best: [3]f32,
}

// Helically fluted & deeply V-furrowed ancient bark trunk interpolated via `mesh_catmull_rom`
// with flared buttress root collar, sculpted bough-fork collar swells, integral deadwood stub,
// optional sculpted weathered bark/moss scutes (Recipe 080), mossy patina & smooth outward normals!
@(private="file")
add_furrowed_trunk_path :: proc(
	m: ^Mesh_Data,
	knots: []Vec3,
	rads: []f32,
	bark, moss: Vec4,
	s, yaw, twist: f32,
	seed: u32,
	sub_per_span := 4,
	sides := 14,
	flutes := 7,
	hero_scutes := false,
	bark_cap: ^Z4_Bark_Capture = nil,
) {
	n_k := len(knots)
	if n_k < 2 || len(rads) < n_k {
		return
	}
	sub := clamp(sub_per_span, 2, 12)
	n_s := clamp(sides, 8, 36)
	ultra := sub == 8 && n_s == 14 && flutes == 7
	total_rings := (n_k - 1) * sub + 1
	phase := yaw + math.TAU * hash_u32(seed + 73) * 0.25
	d_road_base := abs(knots[0].x - road_center_x(knots[0].z))
	in_ov_base := knots[0].x >= 2.2 && knots[0].x <= 10.2 && knots[0].z >= -20.6 && knots[0].z <= -13.4

	if bark_cap != nil {
		for fi in 0 ..< 3 {
			bark_cap.fungi_best[fi] = -2.0
		}
	}

	base_v := u32(len(m.verts))
	centers := make([]Vec3, total_rings, context.temp_allocator)

	ring_idx := 0
	for span in 0 ..< n_k - 1 {
		p1 := knots[span]
		p2 := knots[span + 1]
		p0 := (span > 0) ? knots[span - 1] : (p1 * 2.0 - p2)
		p3 := (span + 2 < n_k) ? knots[span + 2] : (p2 * 2.0 - p1)

		k_end := (span == n_k - 2) ? sub : (sub - 1)
		for k in 0 ..= k_end {
			u := f32(k) / f32(sub)
			c_cr := mesh_catmull_rom(p0, p1, p2, p3, u)
			c := Vec3{c_cr.x, lerp_f32(p1.y, p2.y, u), c_cr.z}
			centers[ring_idx] = c

			r := lerp_f32(rads[span], rads[span + 1], u)
			if span == 0 {
				r = rads[1] + (rads[0] - rads[1]) * (1.0 - u) * (1.0 - 0.45 * u)
			}
			t := f32(ring_idx) / f32(max(total_rings - 1, 1))
			flare := max(f32(0.0), 1.0 - t * 3.8)
			theta_tw := phase + twist * (0.74 * t + 0.26 * t * t) + 0.045 * math.sin(math.TAU * t)

			// Sculpted bark collar swells around every primary bough fork!
			x_span := f32(span) + u
			collar: f32 = 0.0
			if ultra {
				for fi in 0 ..< 6 {
					fork := (n_k == 7) ? (2.18 + f32(fi / 2) + 0.52 * f32(fi % 2)) : (2.0 + f32(fi % 2))
					w := max(f32(0.0), 1.0 - abs(x_span - fork) / 0.32)
					collar = max(collar, w * w * (3.0 - 2.0 * w))
				}
			}

			for j in 0 ..< n_s {
				a := theta_tw + math.TAU * f32(j) / f32(n_s)
				ca, sa := math.cos(a), math.sin(a)
				f_main := math.cos(f32(flutes) * (a - theta_tw))
				f_sec  := math.sin(f32(flutes + 4) * (a - theta_tw) + 2.4 * t)
				f_base := 0.5 + 0.5 * math.cos(5.0 * (a - yaw))
				furrow := 0.90 + 0.105 * f_main + 0.036 * f_sec
				stub: f32 = 0.0
				if ultra {
					h_st := max(f32(0.0), 1.0 - abs(x_span - 1.625) / 0.25)
					if j == 2 * int(seed % 7) {
						stub = h_st * h_st
					}
					furrow = 0.895 + 0.145 * f_main + 0.018 * f_sec + 0.105 * collar + 0.32 * stub
				}
				rho := max(r * furrow * (1.0 + 0.16 * f_base * flare), f32(0.006))

				pos := c + Vec3{ca * rho, 0, sa * rho}
				// PR #11 protection: never let flared ancient bark collar intrude onto the widened Tea Horse Road
				if d_road_base >= 3.24 && ring_idx <= sub {
					rcx := road_center_x(pos.z)
					if abs(pos.x - rcx) < 3.25 {
						pos.x = (c.x >= rcx) ? (rcx + 3.25) : (rcx - 3.25)
					}
				}
				if ring_idx == 0 {
					pos.y = min(pos.y, terrain_height(pos.x, pos.z) - 0.14 * s)
				}

				h_v := hash_u32(seed + u32(j * 137 + ring_idx * 19))
				moss_w := clamp(flare * (0.58 + 0.34 * h_v) + 0.10 * max(f_main, f32(0.0)) * (1.0 - t), f32(0.0), f32(0.88))
				rgb := mix_vec4(bark, moss, moss_w)
				ridge_sh := (0.86 + 0.18 * f_main + 0.05 * f_sec) * (0.94 + 0.12 * h_v)
				col := Vec4{
					clamp(rgb.x * ridge_sh, f32(0.04), f32(0.95)),
					clamp(rgb.y * ridge_sh, f32(0.04), f32(0.95)),
					clamp(rgb.z * ridge_sh, f32(0.04), f32(0.95)),
					MAT_WOOD,
				}
				if ultra {
					warm := 0.5 + 0.5 * math.cos(a - yaw - 0.72)
					col.x = clamp(col.x * (0.94 + 0.17 * warm), f32(0.04), f32(0.95))
					col.z = clamp(col.z * (1.10 - 0.15 * warm), f32(0.04), f32(0.95))
					col = mix_vec4(col, Vec4{0.435, 0.302, 0.196, MAT_WOOD}, 0.76 * stub)
					col.w = MAT_WOOD
				}
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, col, {f32(j) / f32(n_s), t}})
			}
			ring_idx += 1
		}
	}

	st := u32(n_s)
	band_coords := [6]f32{0.45, 0.70, 0.95, 1.20, 1.45, 1.70}
	band_rings: [6]int
	for bi in 0 ..< 6 {
		band_rings[bi] = clamp(int(math.floor(band_coords[bi] * f32(sub) + 0.5)), 1, max(total_rings - 2, 1))
	}
	for r in 0 ..< total_rings - 1 {
		r0 := base_v + u32(r) * st
		r1 := base_v + u32(r + 1) * st
		cap_band := -1
		if bark_cap != nil {
			for bi in 0 ..< 6 {
				if r == band_rings[bi] {
					cap_band = bi
					break
				}
			}
		}
		for j in 0 ..< n_s {
			jn := u32((j + 1) % n_s)
			a := r0 + u32(j)
			b := r1 + u32(j)
			c := r1 + jn
			d := r0 + jn
			pa, pb, pc, pd := m.verts[a].pos, m.verts[b].pos, m.verts[c].pos, m.verts[d].pos
			rad_ref := nature_safe_norm({0.25 * (pa.x + pb.x + pc.x + pd.x) - centers[r].x, 0.0, 0.25 * (pa.z + pb.z + pc.z + pd.z) - centers[r].z}, {1, 0, 0})

			// Capture exact trunk ridge faces for peeling bark scale plates & bracket shelf-fungi (Recipe 079)
			if bark_cap != nil && cap_band >= 0 {
				G_f := (pa + pb + pc) / 3.0
				D_f := nature_safe_norm(vec3_cross(pb - pa, pc - pa), rad_ref)
				if mesh_dot(D_f, rad_ref) < 0 { D_f = -D_f }
				for bk in 0 ..< 8 {
					if j == (bk * n_s) / 8 {
						bark_cap.bands[cap_band][bk] = {G_f, D_f, true}
					}
				}
				if cap_band >= 1 && cap_band <= 3 {
					fi := cap_band - 1
					fa := yaw + 1.31 + 0.27 * f32(fi)
					want_d := Vec3{math.cos(fa), 0, math.sin(fa)}
					sc_f := mesh_dot(nature_safe_norm({D_f.x, 0, D_f.z}, want_d), want_d)
					if sc_f > bark_cap.fungi_best[fi] {
						bark_cap.fungi_best[fi] = sc_f
						bark_cap.fungi[fi] = {G_f, D_f, true}
					}
				}
			}

			did_scute := false
			if hero_scutes && n_s == 14 && r >= 8 && r < min(32, total_rings - 1) {
				is_sel := false
				for sh in 0 ..< 4 {
					if j == (3 * r + 2 * sh + int(seed % 14)) % 14 {
						is_sel = true
						break
					}
				}
				if is_sel {
					H_s := hash_u32(seed + u32(137 * r + 31 * j))
					n_est := nature_safe_norm(vec3_cross(pb - pa, pc - pa), rad_ref)
					if mesh_dot(n_est, rad_ref) < 0 { n_est = -n_est }
					is_moss := H_s < 0.38 && n_est.y > -0.18
					rim_c  := is_moss ? Vec4{0.158, 0.213, 0.105, MAT_WOOD} : Vec4{0.245, 0.153, 0.096, MAT_WOOD}
					apex_c := is_moss ? Vec4{0.254, 0.314, 0.149, MAT_WOOD} : Vec4{0.342, 0.226, 0.143, MAT_WOOD}
					did_scute = nature_emit_bark_scute(m, pa, pb, pc, rad_ref, (0.005 + 0.006 * H_s) * s, rim_c, apex_c, false, knots[0], d_road_base, in_ov_base)
					if did_scute {
						n0 := vec3_cross(pb - pa, pc - pa)
						if mesh_dot(n0, rad_ref) < 0 { n0 = -n0 }
						m.verts[a].normal += n0
						m.verts[b].normal += n0
						m.verts[c].normal += n0
					}
				}
			}

			if !did_scute {
				append(&m.indices, a, b, c)
				n0 := vec3_cross(pb - pa, pc - pa)
				m.verts[a].normal += n0
				m.verts[b].normal += n0
				m.verts[c].normal += n0
			}
			append(&m.indices, a, c, d)
			n1 := vec3_cross(pc - pa, pd - pa)
			m.verts[a].normal += n1
			m.verts[c].normal += n1
			m.verts[d].normal += n1
		}
	}
	for r in 0 ..< total_rings {
		for j in 0 ..< n_s {
			vi := int(base_v) + r * n_s + j
			fb := nature_safe_norm({m.verts[vi].pos.x - centers[r].x, 0.05, m.verts[vi].pos.z - centers[r].z}, {0, 1, 0})
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
		}
	}
}

// Smooth Catmull-Rom crooked bough tube with subtle organic bark cross-section fluting (zero straight sticks!).
@(private="file")
add_gnarled_bough :: proc(
	m: ^Mesh_Data,
	pts: []Vec3,
	rads: []f32,
	sub_per_span, segs: int,
	bark, moss: Vec4,
	flute_amp := f32(0.065),
) {
	n := len(pts)
	if n < 2 || len(rads) < n || segs < 4 {
		return
	}
	sub := clamp(sub_per_span, 1, 6)
	tot := (n - 1) * sub + 1
	c_pts := make([]Vec3, tot, context.temp_allocator)
	c_rad := make([]f32, tot, context.temp_allocator)

	idx := 0
	for span in 0 ..< n - 1 {
		p1 := pts[span]
		p2 := pts[span + 1]
		p0 := (span > 0) ? pts[span - 1] : (p1 * 2.0 - p2)
		p3 := (span + 2 < n) ? pts[span + 2] : (p2 * 2.0 - p1)
		k_end := (span == n - 2) ? sub : (sub - 1)
		for k in 0 ..= k_end {
			u := f32(k) / f32(sub)
			c_pts[idx] = mesh_catmull_rom(p0, p1, p2, p3, u)
			c_rad[idx] = max(lerp_f32(rads[span], rads[span + 1], u), f32(0.0035))
			idx += 1
		}
	}

	t0 := nature_safe_norm(c_pts[1] - c_pts[0], {0, 1, 0})
	up_ref := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u_ax := nature_safe_norm(vec3_cross(up_ref, t0), {1, 0, 0})
	v_ax := vec3_cross(t0, u_ax)

	start := u32(len(m.verts))
	for i in 0 ..< tot {
		t_v: Vec3
		if i == 0 {
			t_v = t0
		} else if i < tot - 1 {
			t_v = nature_safe_norm(c_pts[i + 1] - c_pts[i - 1], t0)
		} else {
			t_v = nature_safe_norm(c_pts[i] - c_pts[i - 1], t0)
		}
		if i > 0 {
			u_proj := u_ax - t_v * mesh_dot(u_ax, t_v)
			if mesh_dot(u_proj, u_proj) < 1e-6 {
				ref := (abs(t_v.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				u_ax = nature_safe_norm(vec3_cross(ref, t_v), {1, 0, 0})
			} else {
				u_ax = nature_safe_norm(u_proj, u_ax)
			}
			v_ax = vec3_cross(t_v, u_ax)
		}
		ft := f32(i) / f32(max(tot - 1, 1))
		for s in 0 ..< segs {
			a := math.TAU * f32(s) / f32(segs)
			rn := u_ax * math.cos(a) + v_ax * math.sin(a)
			fl := 1.0 + flute_amp * math.cos(5.0 * a + 2.4 * ft)
			// Subtle moss patina along sunlit upper bough faces (rn.y > 0.35)
			mw := smoothstep(0.32, 0.88, rn.y) * (1.0 - 0.55 * ft) * 0.42
			col := mix_vec4(bark, moss, mw)
			sh := 0.90 + 0.14 * math.cos(5.0 * a + 2.4 * ft)
			col = {clamp(col.x * sh, 0.04, 0.95), clamp(col.y * sh, 0.04, 0.95), clamp(col.z * sh, 0.04, 0.95), MAT_WOOD}
			append(&m.verts, Vertex3D{c_pts[i] + rn * (c_rad[i] * fl), {0, 0, 0}, col, {0, 0}})
		}
	}

	stride := u32(segs)
	for i in 0 ..< tot - 1 {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for s in 0 ..< segs {
			sn := u32((s + 1) % segs)
			a := r0 + u32(s)
			b := r0 + sn
			c := r1 + sn
			d_i := r1 + u32(s)
			append(&m.indices, a, b, c, a, c, d_i)
			n0 := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
			n1 := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[d_i].pos - m.verts[a].pos)
			m.verts[a].normal += n0 + n1
			m.verts[b].normal += n0
			m.verts[c].normal += n0 + n1
			m.verts[d_i].normal += n1
		}
	}
	for i in 0 ..< tot {
		for s in 0 ..< segs {
			vi := int(start) + i * segs + s
			fb := nature_safe_norm(m.verts[vi].pos - c_pts[i], {0, 1, 0})
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
		}
	}
	// Clean separate tip cap with outward tangent normal (zero normal conflict with side rings)
	last_r := start + u32(tot - 1) * stride
	tip_t := nature_safe_norm(c_pts[tot - 1] - c_pts[tot - 2], {0, 1, 0})
	c_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{c_pts[tot - 1], tip_t, bark, {0, 0}})
	cap_rim := u32(len(m.verts))
	for s in 0 ..< segs {
		append(&m.verts, Vertex3D{m.verts[last_r + u32(s)].pos, tip_t, bark, {0, 0}})
	}
	for s in 0 ..< segs {
		sn := u32((s + 1) % segs)
		append(&m.indices, c_idx, cap_rim + u32(s), cap_rim + sn)
	}
}

// Upgraded Huangshan Pine: 14-sided deeply V-furrowed helical bark trunk with sculpted bark/moss scutes,
// Pass-5 Singularity (Recipe 095): Village Courtyard hero tree details shared by
// Courtyard Pine (seed==108, 14.0, 29.0) & Courtyard Maple (seed==801, 6.8, 36.2):
// 7 sweeping root talons (25x16), 32 hanging trunk moss drapes (13x3) & 6 concentric bracket shelf-fungi (17x7).
@(private="file")
s4_add_courtyard_tree_details :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	s, yaw: f32,
	seed: u32,
	trunk_pts: []Vec3,
	trunk_rads: []f32,
) {
	b_cx, b_rz, b_yaw := bridge_frame()
	U := Vec3{0, 1, 0}
	d_road_base := abs(base.x - road_center_x(base.z))
	in_ov_base := false

	// Helper sampling approximate trunk center & radius at height h_rel above base.y
	eval_trunk_surf :: proc(base: Vec3, pts: []Vec3, rads: []f32, h_rel: f32) -> (c: Vec3, rad: f32) {
		y_t := base.y + h_rel
		n := len(pts)
		if n < 2 { return base + Vec3{0, h_rel, 0}, f32(0.18) }
		for i in 0 ..< n - 1 {
			if y_t <= pts[i + 1].y || i == n - 2 {
				dy := max(pts[i + 1].y - pts[i].y, f32(0.01))
				t := clamp((y_t - pts[i].y) / dy, f32(0.0), f32(1.0))
				return lerp_vec3(pts[i], pts[i + 1], t), lerp_f32(rads[i], rads[i + 1], t)
			}
		}
		return pts[n - 1], rads[n - 1]
	}

	// 1. 7 sweeping root talons (25 rings x 16 wrapped sides, PR #11 checked atomically)
	for i in 0 ..< 7 {
		h := seed + u32(19051 + 137 * i)
		a := yaw + f32(math.TAU) * (f32(i) + f32(0.43)) / f32(7.0)
		D := rot_y({1, 0, 0}, a)
		B := vec3_cross(D, U)
		L := nature_root_safe_reach(base, D, s * (f32(1.04) + f32(0.38) * hash_u32(h)))
		if L < f32(0.48) { continue }
		q := min(s, L / f32(1.04))
		ph := f32(math.TAU) * hash_u32(h + 1)

		v_snap := len(m.verts)
		i_snap := len(m.indices)
		rb := u32(len(m.verts))
		talon_ok := true
		for j in 0 ..= 24 {
			t := f32(j) / f32(24.0)
			om := f32(1.0) - t
			s_pi := math.sin(f32(math.PI) * t)
			C := base + D * (f32(0.14) * q + (L - f32(0.14) * q) * t) + B * (q * s_pi * (f32(0.093) * math.sin(f32(7.0) * t + ph) + f32(0.041)))
			if raw_terrain_height(C.x, C.z) <= f32(-0.05) { talon_ok = false }
			C.y = rendered_terrain_height(C.x, C.z, b_cx, b_rz, b_yaw) + q * (f32(0.235) * om * om * om + f32(0.044) * s_pi * s_pi - f32(0.026) * t)
			if j == 24 { C.y -= f32(0.08) * q }
			om16 := om * math.sqrt(max(om, f32(0.0)))
			for k in 0 ..< 16 {
				v := f32(math.TAU) * f32(k) / f32(16.0)
				r := q * (f32(0.012) + f32(0.126) * om16) * (f32(1.0) + f32(0.115) * math.cos(f32(5.0) * v + f32(4.0) * t) + f32(0.055) * math.sin(f32(11.0) * t + ph))
				P := C + B * (r * math.cos(v)) + U * (r * (f32(1.38) - f32(0.51) * t) * math.sin(v))
				if !nature_finite3(P) || abs(P.x - road_center_x(P.z)) <= f32(3.25) { talon_ok = false }
				crest := clamp(math.sin(v) * f32(0.5) + f32(0.5), f32(0.0), f32(1.0))
				rgb := lerp_vec3({0.238, 0.139, 0.091}, {0.406, 0.263, 0.157}, crest)
				if crest > f32(0.68) && ((j + k) % 3 == 0) {
					rgb = lerp_vec3(rgb, {0.206, 0.307, 0.139}, f32(0.58))
				}
				nrm := nature_safe_norm(B * math.cos(v) + U * math.sin(v), U)
				append(&m.verts, Vertex3D{P, nrm, {rgb.x, rgb.y, rgb.z, MAT_WOOD}, {f32(k) / f32(16.0), t}})
			}
		}
		if talon_ok {
			for j in 0 ..< 24 {
				r0 := rb + u32(j * 16)
				r1 := r0 + 16
				for k in 0 ..< 16 {
					kn := u32((k + 1) % 16)
					ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
					pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
					if nature_root_tri_blocked(pa, pb, pc, base, d_road_base, in_ov_base) ||
					   nature_root_tri_blocked(pa, pc, pd, base, d_road_base, in_ov_base) {
						talon_ok = false
						break
					}
					en := m.verts[ia].normal + m.verts[ib].normal
					nature_push_indexed_tri(m, ia, ib, ic, en)
					nature_push_indexed_tri(m, ia, ic, id, en)
				}
				if !talon_ok { break }
			}
		}
		if !talon_ok {
			resize(&m.verts, v_snap)
			resize(&m.indices, i_snap)
		}
	}

	// 2. 32 hanging lower-trunk moss drapes (13 rows x 3 columns)
	for i in 0 ..< 32 {
		a := yaw + f32(2.399963) * f32(i)
		D := rot_y({1, 0, 0}, a)
		B := vec3_cross(D, U)
		tc, tr := eval_trunk_surf(base, trunk_pts, trunk_rads, s * (f32(0.51) + f32(0.025) * f32(i)))
		A := tc + D * (tr - f32(0.004) * s)
		ph := f32(2.399963) * f32(i)
		v_snap := len(m.verts)
		i_snap := len(m.indices)
		mb := u32(len(m.verts))
		m_ok := true
		for j in 0 ..= 12 {
			t := f32(j) / f32(12.0)
			rgb := lerp_vec3({0.106, 0.191, 0.087}, {0.422, 0.481, 0.194}, t)
			mc := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
			for k in 0 ..< 3 {
				w := f32(k - 1)
				bulge: f32 = (k == 1) ? f32(0.006) * s : f32(0.0)
				P := A + s * (D * (f32(0.019) + f32(0.031) * t) + B * (f32(0.014) * math.sin(f32(8.0) * t + ph) + f32(0.017) * w * (f32(1.0) - f32(0.91) * t)) - U * (t * (f32(0.17) + f32(0.075) * math.sin(ph)))) + D * bulge
				if !nature_finite3(P) || abs(P.x - road_center_x(P.z)) <= f32(3.25) { m_ok = false }
				append(&m.verts, Vertex3D{P, {0, 0, 0}, mc, {f32(k) * f32(0.5), t}})
			}
		}
		if !m_ok {
			resize(&m.verts, v_snap)
			continue
		}
		for j in 0 ..< 12 {
			for k in 0 ..< 2 {
				ia := mb + u32(j * 3 + k)
				ib := ia + 1
				ic := ia + 4
				id := ia + 3
				nature_push_indexed_tri(m, ia, ib, ic, D, true)
				nature_push_indexed_tri(m, ia, ic, id, D, true)
			}
		}
		for vi in int(mb) ..< int(mb) + 39 {
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, D)
		}
		_ = i_snap
	}

	// 3. 6 concentric bracket shelf-fungi on the courtyard trunk (17 angular x 7 radial)
	f_rgb := [3]Vec3{{0.321, 0.137, 0.072}, {0.641, 0.302, 0.113}, {0.926, 0.748, 0.452}}
	for i in 0 ..< 6 {
		a := yaw + f32(0.78) + f32(0.37) * f32(i)
		D := rot_y({1, 0, 0}, a)
		B := vec3_cross(D, U)
		tc, tr := eval_trunk_surf(base, trunk_pts, trunk_rads, s * (f32(0.34) + f32(0.103) * f32(i)))
		A := tc + D * tr
		v_snap := len(m.verts)
		fb := u32(len(m.verts))
		f_ok := true
		for j in 0 ..< 17 {
			v := (f32(j) / f32(16.0) - f32(0.5)) * f32(2.88)
			for k in 0 ..< 7 {
				t := f32(k) / f32(6.0)
				R := s * (f32(0.028) + f32(0.112) * t) * (f32(1.0) + f32(0.043) * math.cos(f32(7.0) * v))
				P := A - D * (f32(0.021) * s) + (D * math.cos(v) + B * math.sin(v)) * R + U * (s * (f32(0.031) * math.sin(f32(math.PI) * t) - f32(0.018) * t + f32(0.004) * math.cos(f32(5.0) * v)))
				if !nature_finite3(P) || abs(P.x - road_center_x(P.z)) <= f32(3.25) { f_ok = false }
				rgb := (k == 6) ? f_rgb[2] : lerp_vec3(f_rgb[0], f_rgb[1], clamp(t * f32(1.2), f32(0.0), f32(1.0)))
				append(&m.verts, Vertex3D{P, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {f32(j) / f32(16.0), t}})
			}
		}
		if !f_ok {
			resize(&m.verts, v_snap)
			continue
		}
		for j in 0 ..< 16 {
			for k in 0 ..< 6 {
				ia := fb + u32(j * 7 + k)
				ib := ia + 1
				ic := ia + 8
				id := ia + 7
				nature_push_indexed_tri(m, ia, ib, ic, U, true)
				nature_push_indexed_tri(m, ia, ic, id, U, true)
			}
		}
		for vi in int(fb) ..< int(fb) + 17 * 7 {
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
		}
	}
}

// 6-8 Catmull-Rom forked buttress roots, exposed stripped amber deadwood `jin` tips,
// clustered sculpted scaled pinecones beneath primary bough forks & Overlook Greeting Pine extensions!
@(private)
add_pine_trunk :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32) {
	s := (scale > 0.05) ? scale : 1.0
	p := pine_spine(base, s, yaw, seed)
	bark := Vec4{0.275, 0.175, 0.118, MAT_WOOD}
	moss := Vec4{0.195, 0.265, 0.135, MAT_WOOD}
	twig := Vec4{0.310, 0.192, 0.124, MAT_WOOD}
	up := Vec3{0, 1, 0}

	is_hero := false
	for tr in PINE_POSITIONS {
		if abs(base.x - tr.x) < 1e-3 && abs(base.z - tr.z) < 1e-3 {
			is_hero = true
			break
		}
	}

	// 1. 14-sided deeply V-furrowed ancient helical bark trunk along exact pine_spine knots
	tr_r := [7]f32{0.365 * s, 0.210 * s, 0.160 * s, 0.126 * s, 0.092 * s, 0.058 * s, 0.022 * s}
	bark_cap: Z4_Bark_Capture
	add_furrowed_trunk_path(m, p[:], tr_r[:], bark, moss, s, yaw, 1.35, seed, 8, 14, 7, is_hero, is_hero ? &bark_cap : nil)

	// 1B. Pass-5 Singularity Hero Peeling 2-Ring Bark Plates (48) + Trunk Lichen Fans + Bracket Shelf-Fungi (3) (Recipes 082 + 097)
	if is_hero {
		d_road_p := abs(base.x - road_center_x(base.z))
		in_ov_p := base.x >= 2.2 && base.x <= 10.2 && base.z >= -20.6 && base.z <= -13.4
		emit_z4_wood_tri :: #force_inline proc(m: ^Mesh_Data, A, B, C, exp_n: Vec3, col: Vec4) {
			if !nature_finite3(A) || !nature_finite3(B) || !nature_finite3(C) { return }
			n := vec3_cross(B - A, C - A)
			d2 := mesh_dot(n, n)
			if d2 <= 1e-18 || math.is_nan(d2) { return }
			u_n := n / math.sqrt(d2)
			q := u32(len(m.verts))
			if mesh_dot(u_n, exp_n) >= 0 {
				append(&m.verts, Vertex3D{A, u_n, col, {0, 0}}, Vertex3D{B, u_n, col, {0, 0}}, Vertex3D{C, u_n, col, {0, 0}})
			} else {
				u_n = -u_n
				append(&m.verts, Vertex3D{A, u_n, col, {0, 0}}, Vertex3D{C, u_n, col, {0, 0}}, Vertex3D{B, u_n, col, {0, 0}})
			}
			append(&m.indices, q, q + 1, q + 2)
		}

		// 48 peeling 2-ring faceted bark scale plates (17V/24T each) + irregular 7-sector trunk lichen fans
		bark_rim_c   := Vec4{0.174, 0.089, 0.055, MAT_WOOD}
		bark_ridge_c := Vec4{0.365, 0.178, 0.094, MAT_WOOD}
		bark_apex_c  := Vec4{0.474, 0.257, 0.137, MAT_WOOD}
		lich_cen_c   := Vec4{0.353, 0.406, 0.216, MAT_WOOD}
		lich_edge_c  := Vec4{0.173, 0.252, 0.143, MAT_WOOD}
		for bi in 0 ..< 6 {
			for bk in 0 ..< 8 {
				anc := bark_cap.bands[bi][bk]
				if !anc.valid { continue }
				G := anc.g
				D := anc.d
				H := nature_safe_norm(up - D * mesh_dot(up, D), up)
				X := nature_safe_norm(vec3_cross(H, D), {1, 0, 0})
				apex := G + s * (D * f32(0.022) + H * f32(0.014))
				rim: [8]Vec3
				ridge: [8]Vec3
				for j in 0 ..< 8 {
					th := f32(math.TAU) * f32(j) / f32(8.0)
					rim[j] = G + s * (X * (f32(0.025) * math.cos(th)) + H * (f32(0.047) * math.sin(th)) + D * (f32(0.003) + f32(0.005) * max(f32(0.0), math.sin(th))))
					ridge[j] = lerp_vec3(rim[j], apex, f32(0.46)) + D * (s * (f32(0.004) + f32(0.002) * math.cos(f32(3.0) * th)))
				}
				// Recipe 097: preflight ALL 8 rim-apex triangles before emitting
				plate_blocked := false
				for j in 0 ..< 8 {
					jn := (j + 1) % 8
					if nature_root_tri_blocked(rim[j], rim[jn], apex, base, d_road_p, in_ov_p) {
						plate_blocked = true
						break
					}
				}
				if plate_blocked { continue }

				pb := u32(len(m.verts))
				for j in 0 ..< 8 { append(&m.verts, Vertex3D{rim[j], {0, 0, 0}, bark_rim_c, {f32(j) / f32(8.0), 0}}) }
				for j in 0 ..< 8 { append(&m.verts, Vertex3D{ridge[j], {0, 0, 0}, bark_ridge_c, {f32(j) / f32(8.0), 0.5}}) }
				apx_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{apex, {0, 0, 0}, bark_apex_c, {0.5, 1.0}})
				for j in 0 ..< 8 {
					jn := u32((j + 1) % 8)
					r0, r1 := pb + u32(j), pb + jn
					m0, m1 := pb + 8 + u32(j), pb + 8 + jn
					nature_push_indexed_tri(m, r0, r1, m1, D, true)
					nature_push_indexed_tri(m, r0, m1, m0, D, true)
					nature_push_indexed_tri(m, m0, m1, apx_i, D, true)
				}
				for vi in int(pb) ..= int(apx_i) {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, D)
				}

				// 3 irregular 7-sector trunk lichen fans on alternating plates
				if (bi + bk) % 2 == 0 {
					for lh in 0 ..< 3 {
						a_l := f32(2.399963) * f32(lh)
						B_l := apex + s * (X * (f32(0.006) * math.cos(a_l)) + H * (f32(0.011) * math.sin(a_l)) + D * f32(0.0015))
						lb := u32(len(m.verts))
						append(&m.verts, Vertex3D{B_l + D * (f32(0.0018) * s), D, lich_cen_c, {0.5, 0.5}})
						for ls in 0 ..< 7 {
							th := f32(math.TAU) * f32(ls) / f32(7.0)
							mod := f32(1.0) + f32(0.19) * math.cos(f32(3.0) * th + a_l)
							rp := B_l + s * (X * (f32(0.006) * math.cos(th)) + H * (f32(0.009) * math.sin(th))) * mod
							append(&m.verts, Vertex3D{rp, D, lich_edge_c, {0, 0}})
						}
						for ls in 0 ..< 7 {
							lsn := u32((ls + 1) % 7)
							nature_push_indexed_tri(m, lb, lb + 1 + u32(ls), lb + 1 + lsn, D)
						}
					}
				}
			}
		}

		// 3 layered bracket shelf-fungi on lower-trunk ridges (bands 1, 2, 3) with full 66-tri preflight (Recipe 097)
		fungi_cols := [3]Vec4{
			{0.375, 0.154, 0.076, MAT_WOOD},
			{0.559, 0.283, 0.121, MAT_WOOD},
			{0.795, 0.593, 0.337, MAT_WOOD},
		}
		fungi_bot := Vec4{0.642, 0.462, 0.268, MAT_WOOD}
		fungi_rs  := [3]f32{0.32, 0.69, 1.00}
		for fi in 0 ..< 3 {
			anc := bark_cap.fungi[fi]
			if !anc.valid { continue }
			G := anc.g
			D := anc.d
			X := nature_safe_norm(vec3_cross(up, D), {1, 0, 0})
			B_f := G - D * (0.012 * s)
			L_f := s * (1.0 - 0.13 * f32(fi))
			rows: [3][12]Vec3
			for ri in 0 ..< 3 {
				rr := fungi_rs[ri]
				for k in 0 ..< 12 {
					a := -math.PI * 0.5 + math.PI * f32(k) / 11.0
					rows[ri][k] = B_f + L_f * (X * (0.112 * rr * math.sin(a)) + D * (0.093 * rr * math.cos(a)) + up * (0.026 - 0.021 * rr * rr))
				}
			}
			top_c := B_f + up * (0.027 * L_f)
			bot_c := B_f - up * (0.009 * L_f)
			fung_blocked := false
			for k in 0 ..< 11 {
				if nature_root_tri_blocked(top_c, rows[0][k], rows[0][k + 1], base, d_road_p, in_ov_p) ||
				   nature_root_tri_blocked(rows[0][k], rows[1][k], rows[1][k + 1], base, d_road_p, in_ov_p) ||
				   nature_root_tri_blocked(rows[0][k], rows[1][k + 1], rows[0][k + 1], base, d_road_p, in_ov_p) ||
				   nature_root_tri_blocked(rows[1][k], rows[2][k], rows[2][k + 1], base, d_road_p, in_ov_p) ||
				   nature_root_tri_blocked(rows[1][k], rows[2][k + 1], rows[1][k + 1], base, d_road_p, in_ov_p) ||
				   nature_root_tri_blocked(bot_c, rows[2][k + 1], rows[2][k], base, d_road_p, in_ov_p) {
					fung_blocked = true
					break
				}
			}
			if fung_blocked { continue }
			for k in 0 ..< 11 {
				emit_z4_wood_tri(m, top_c, rows[0][k], rows[0][k + 1], up, fungi_cols[0])
				emit_z4_wood_tri(m, rows[0][k], rows[1][k], rows[1][k + 1], up, fungi_cols[1])
				emit_z4_wood_tri(m, rows[0][k], rows[1][k + 1], rows[0][k + 1], up, fungi_cols[1])
				emit_z4_wood_tri(m, rows[1][k], rows[2][k], rows[2][k + 1], up, fungi_cols[2])
				emit_z4_wood_tri(m, rows[1][k], rows[2][k + 1], rows[1][k + 1], up, fungi_cols[2])
				emit_z4_wood_tri(m, bot_c, rows[2][k + 1], rows[2][k], -up, fungi_bot)
			}
		}
	}

	// 1C. Village Courtyard Hero Pine (seed==108, 14.0, 29.0) extra root talons, moss drapes & shelf fungi (Recipe 095)
	if seed == 108 && abs(base.x - 14.0) < 1e-3 && abs(base.z - 29.0) < 1e-3 {
		s4_add_courtyard_tree_details(m, base, s, yaw, seed, p[:], tr_r[:])
	}

	// 2. 6-8 undulating Catmull-Rom S-curving forked buttress roots arching -0.45m into terrain
	add_gnarled_buttress_roots(m, base, s, yaw, seed, bark, moss, 16, 16, is_hero)

	// 3. Level-1 sinuous 12-sided primary boughs + Level-2 8-sided forks + Level-3/4 twigs + Hero Jin & Pinecones
	for i in 0 ..< 6 {
		q := pine_limb(p, i, s, yaw, seed)
		ld := q[3] - q[0]
		lw := nature_safe_norm({-ld.z, 0, ld.x}, {1, 0, 0})
		lf := nature_safe_norm({ld.x, 0, ld.z}, {0, 0, 1})
		sg: f32 = (i % 2 == 0) ? 1.0 : -1.0

		bp := [7]Vec3{
			q[0],
			lerp_vec3(q[0], q[1], 0.50) + (lw * (sg * 0.046) - up * 0.028) * s,
			q[1],
			lerp_vec3(q[1], q[2], 0.50) - (lw * (sg * 0.062) + up * 0.034) * s,
			q[2],
			lerp_vec3(q[2], q[3], 0.50) + (lw * (sg * 0.038) - up * 0.022) * s,
			q[3],
		}
		br := [7]f32{0.088 * s, 0.074 * s, 0.062 * s, 0.049 * s, 0.036 * s, 0.024 * s, 0.014 * s}
		add_gnarled_bough(m, bp[:], br[:], 3, 12, bark, moss, 0.068)

		// Hero stripped pale-amber deadwood `jin` stub on primary boughs i==1 || i==4 (Recipes 077 + 080 + 082)
		if is_hero && (i == 1 || i == 4) {
			O := lerp_vec3(bp[2], bp[3], 0.68)
			D := nature_safe_norm(lf * 0.54 - lw * (sg * 0.74) + up * 0.51, up)
			E := nature_safe_norm(vec3_cross(D, up), lw)
			V := vec3_cross(D, E)
			ax_j := [5]f32{0.0, 0.052, 0.118, 0.174, 0.213}
			rd_j := [5]f32{0.023, 0.021, 0.015, 0.009, 0.0035}
			sw_j := [5]f32{0.0, 0.004, 0.013, 0.017, 0.012}
			jin_cols := [5]Vec4{
				{0.391, 0.261, 0.159, MAT_WOOD},
				{0.585, 0.445, 0.295, MAT_WOOD},
				{0.685, 0.562, 0.395, MAT_WOOD},
				{0.748, 0.652, 0.488, MAT_WOOD},
				{0.793, 0.727, 0.568, MAT_WOOD},
			}
			jb := u32(len(m.verts))
			tip_center: Vec3
			for k in 0 ..< 5 {
				c_k := O + s * (D * ax_j[k] + E * sw_j[k])
				if k == 4 { tip_center = c_k }
				for jj in 0 ..< 7 {
					th := f32(math.TAU) * f32(jj) / f32(7.0) + f32(0.11) * f32(k)
					rad_v := E * math.cos(th) + V * math.sin(th)
					pos := c_k + rad_v * (rd_j[k] * s)
					if k == 4 {
						pos += D * (s * f32(0.006) * math.cos(f32(3.0) * th + f32(0.7)))
					}
					if dj, ok_d := s4_bounded_delta(pos - O, f32(0.225) * s); ok_d {
						pos = O + dj
					}
					append(&m.verts, Vertex3D{pos, rad_v, jin_cols[k], {f32(jj) / f32(7.0), f32(k) / f32(4.0)}})
				}
			}
			for k in 0 ..< 4 {
				r0 := jb + u32(k * 7)
				r1 := r0 + 7
				for jj in 0 ..< 7 {
					jn := u32((jj + 1) % 7)
					ia, ib, ic, id := r0 + u32(jj), r0 + jn, r1 + jn, r1 + u32(jj)
					exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(m, ia, ic, id, exp_n)
				}
			}
			// Separate 7-vertex cap rim + center for weathered deadwood tip
			jc := u32(len(m.verts))
			cap_p := tip_center + D * (f32(0.004) * s)
			if dj, ok_d := s4_bounded_delta(cap_p - O, f32(0.225) * s); ok_d { cap_p = O + dj }
			append(&m.verts, Vertex3D{cap_p, D, jin_cols[4], {0.5, 1.0}})
			jr := u32(len(m.verts))
			for jj in 0 ..< 7 {
				append(&m.verts, Vertex3D{m.verts[jb + 28 + u32(jj)].pos, D, jin_cols[4], {f32(jj) / f32(7.0), 1.0}})
			}
			for jj in 0 ..< 7 {
				jn := u32((jj + 1) % 7)
				nature_push_indexed_tri(m, jc, jr + u32(jj), jr + jn, D)
			}
		}

		// Hero clustered sculpted scaled pinecones hanging beneath primary bough forks i==0 || i==3 (Recipes 080 + 082: 3 cones/fork!)
		if is_hero && (i == 0 || i == 3) {
			ax_c := [6]f32{0.0, 0.032, 0.057, 0.086, 0.112, 0.132}
			rd_c := [6]f32{0.004, 0.009, 0.026, 0.033, 0.024, 0.009}
			core_c := Vec4{0.225, 0.120, 0.066, MAT_WOOD}
			for ch in 0 ..< 3 {
				O: Vec3
				D: Vec3
				L: f32
				sc_rim := Vec4{0.326, 0.178, 0.087, MAT_WOOD}
				sc_apx := Vec4{0.454, 0.284, 0.143, MAT_WOOD}
				if ch < 2 {
					e_s: f32 = (ch == 0) ? -1.0 : 1.0
					O = bp[3] + s * (lw * (e_s * 0.023) - up * 0.018)
					D = nature_safe_norm(-up + lw * (e_s * 0.31) + lf * 0.12, -up)
					L = s * ((ch == 0) ? f32(1.0) : f32(0.82))
				} else {
					O = bp[3] + s * (lf * f32(0.041) - up * f32(0.017))
					D = nature_safe_norm(-up + lf * f32(0.39), -up)
					L = f32(0.73) * s
					sc_rim = {0.352, 0.189, 0.091, MAT_WOOD}
					sc_apx = {0.521, 0.331, 0.166, MAT_WOOD}
				}
				E := nature_safe_norm(vec3_cross(D, lf), lw)
				V := vec3_cross(D, E)

				cb := u32(len(m.verts))
				for k in 0 ..< 6 {
					for jj in 0 ..< 8 {
						th := f32(math.TAU) * f32(jj) / f32(8.0)
						rad_v := E * math.cos(th) + V * math.sin(th)
						pos := O + L * (D * ax_c[k] + rad_v * rd_c[k])
						append(&m.verts, Vertex3D{pos, rad_v, core_c, {f32(jj) / f32(8.0), f32(k) / f32(5.0)}})
					}
				}
				for k in 0 ..< 5 {
					r0 := cb + u32(k * 8)
					r1 := r0 + 8
					for jj in 0 ..< 8 {
						jn := u32((jj + 1) % 8)
						ia, ib, ic, id := r0 + u32(jj), r0 + jn, r1 + jn, r1 + u32(jj)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						if k >= 1 && k <= 4 {
							pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
							if (k + jj) % 2 == 0 {
								if !nature_emit_bark_scute(m, pa, pb, pc, exp_n, 0.0045 * L, sc_rim, sc_apx, false, base, 10.0, false) {
									nature_push_indexed_tri(m, ia, ib, ic, exp_n)
								}
								nature_push_indexed_tri(m, ia, ic, id, exp_n)
							} else {
								nature_push_indexed_tri(m, ia, ib, id, exp_n)
								if !nature_emit_bark_scute(m, pb, pc, pd, exp_n, 0.0045 * L, sc_rim, sc_apx, false, base, 10.0, false) {
									nature_push_indexed_tri(m, ib, ic, id, exp_n)
								}
							}
						} else {
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}
				}
				// Distal pinecone apex cap
				cc := u32(len(m.verts))
				append(&m.verts, Vertex3D{O + D * (0.143 * L), D, core_c, {0.5, 1.0}})
				cr_rim := u32(len(m.verts))
				for jj in 0 ..< 8 {
					append(&m.verts, Vertex3D{m.verts[cb + 40 + u32(jj)].pos, D, core_c, {f32(jj) / f32(8.0), 1.0}})
				}
				for jj in 0 ..< 8 {
					jn := u32((jj + 1) % 8)
					nature_push_indexed_tri(m, cc, cr_rim + u32(jj), cr_rim + jn, D)
				}
			}
		}

		for j in 0 ..< 3 {
			shoulder := j == 0
			side: f32 = shoulder ? sg : ((j == 1) ? -1.0 : 1.0)
			root := shoulder ? bp[3] : q[2]
			pad  := shoulder ? q[2] : q[3]
			tip  := pad + (lw * (side * 0.24) + lf * 0.14 + up * 0.09) * s
			elbow := lerp_vec3(root, tip, 0.53) + (lw * (side * 0.062) + up * 0.026) * s
			fp := [3]Vec3{root, elbow, tip}
			fr := [3]f32{(shoulder ? 0.032 : 0.028) * s, 0.016 * s, 0.007 * s}
			add_gnarled_bough(m, fp[:], fr[:], 3, 8, twig, moss, 0.045)

			for k in ([3]f32{-1.0, 0.0, 1.0}) {
				raw_end := (lf * (0.074 - 0.024 * abs(k)) + lw * (k * 0.078) + up * (0.022 - 0.014 * abs(k))) * s
				end_d, ok_e := s4_bounded_delta(raw_end, f32(0.100) * s)
				end := tip + (ok_e ? end_d : raw_end)
				mid := lerp_vec3(elbow, end, 0.54) + (lw * (k * 0.025) - up * 0.018) * s
				tp := [3]Vec3{elbow, mid, end}
				tr := [3]f32{0.009 * s, 0.006 * s, 0.0045 * s}
				add_gnarled_bough(m, tp[:], tr[:], 2, 5, twig, moss, 0.022)

				// Pass-5 Singularity (Recipe 082): Level-4 sinuous twisted terminal shoots on hero pines (54/tree)
				if is_hero {
					l4_pts: [6]Vec3
					a4 := f32(2.399963) * f32(i + j) + k * f32(1.17)
					for r4 in 0 ..= 5 {
						t := f32(r4) / f32(5.0)
						b4 := a4 + f32(4.712389) * t
						l4_pts[r4] = end + s * (lf * (f32(0.095) * t) + up * (f32(0.058) * t + f32(0.013) * math.sin(f32(math.PI) * t)) + lw * (f32(0.039) * k * t + f32(0.015) * t * math.sin(b4)))
					}
					t0_4 := nature_safe_norm(l4_pts[1] - l4_pts[0], lf)
					R_4 := nature_safe_norm(vec3_cross((abs(t0_4.y) < 0.85) ? up : Vec3{1, 0, 0}, t0_4), lw)
					sb4 := u32(len(m.verts))
					for r4 in 0 ..= 5 {
						t := f32(r4) / f32(5.0)
						T4 := nature_safe_norm(l4_pts[min(r4 + 1, 5)] - l4_pts[max(r4 - 1, 0)], t0_4)
						if r4 > 0 {
							rp := R_4 - T4 * mesh_dot(R_4, T4)
							R_4 = (mesh_dot(rp, rp) < 1e-6) ? nature_safe_norm(vec3_cross((abs(T4.y) < 0.85) ? up : Vec3{1, 0, 0}, T4), lw) : nature_safe_norm(rp, R_4)
						}
						S_4 := vec3_cross(T4, R_4)
						rad4 := s * (f32(0.0036) - f32(0.0027) * t)
						tw4 := f32(0.78) * t
						rgb4 := lerp_vec3({0.302, 0.181, 0.105}, {0.457, 0.302, 0.158}, t)
						c4 := Vec4{rgb4.x, rgb4.y, rgb4.z, MAT_WOOD}
						for s4 in 0 ..< 5 {
							th := f32(math.TAU) * f32(s4) / f32(5.0) + tw4
							rn := R_4 * math.cos(th) + S_4 * math.sin(th)
							append(&m.verts, Vertex3D{l4_pts[r4] + rn * rad4, rn, c4, {f32(s4) / f32(5.0), t}})
						}
					}
					for r4 in 0 ..< 5 {
						r0 := sb4 + u32(r4 * 5)
						r1 := r0 + 5
						for s4 in 0 ..< 5 {
							sn := u32((s4 + 1) % 5)
							ia, ib, ic, id := r0 + u32(s4), r0 + sn, r1 + sn, r1 + u32(s4)
							en := m.verts[ia].normal + m.verts[ib].normal
							nature_push_indexed_tri(m, ia, ib, ic, en)
							nature_push_indexed_tri(m, ia, ic, id, en)
						}
					}
					// Distal center cap
					T_end := nature_safe_norm(l4_pts[5] - l4_pts[4], lf)
					cap4 := u32(len(m.verts))
					append(&m.verts, Vertex3D{l4_pts[5] + T_end * (f32(0.003) * s), T_end, {0.457, 0.302, 0.158, MAT_WOOD}, {0.5, 1.0}})
					for s4 in 0 ..< 5 {
						sn := u32((s4 + 1) % 5)
						nature_push_indexed_tri(m, sb4 + 25 + u32(s4), sb4 + 25 + sn, cap4, T_end)
					}
				}
			}
		}

		// Pass-4/5 Hero Pine Gnarled Twigs (2/limb, Recipe 077 length-guarded), Split-Weathered Jin (i==2,5) & Cones (i==4)
		if is_hero {
			emit_p_tri :: #force_inline proc(m: ^Mesh_Data, A, B, C, exp_n: Vec3, col: Vec4) {
				if !s4_tri_aspect_ok(A, B, C) { return }
				n := vec3_cross(B - A, C - A)
				d2 := mesh_dot(n, n)
				if d2 <= 1e-18 || math.is_nan(d2) { return }
				u_n := n / math.sqrt(d2)
				q := u32(len(m.verts))
				if mesh_dot(u_n, exp_n) >= 0 {
					append(&m.verts, Vertex3D{A, u_n, col, {0, 0}}, Vertex3D{B, u_n, col, {0, 0}}, Vertex3D{C, u_n, col, {0, 0}})
				} else {
					u_n = -u_n
					append(&m.verts, Vertex3D{A, u_n, col, {0, 0}}, Vertex3D{C, u_n, col, {0, 0}}, Vertex3D{B, u_n, col, {0, 0}})
				}
				append(&m.indices, q, q + 1, q + 2)
			}

			R_tw := 1.18 - 0.055 * f32(i)
			h_tw := hash_u32(seed * 137 + u32(i * 31))
			tw_rads := [7]f32{0.017, 0.015, 0.012, 0.010, 0.008, 0.0065, 0.005}
			tw_root_rgb := Vec3{0.244, 0.132, 0.079}
			tw_tip_rgb  := Vec3{0.391, 0.236, 0.132}

			// 2 gnarled twisted tertiary twigs per limb poking organically into needle pads (length-clamped)
			for e_tw in ([2]f32{-1.0, 1.0}) {
				A_tw := bp[5]
				F_tw := nature_safe_norm(lf * 0.78 + lw * (e_tw * 0.62), lf)
				W_tw := nature_safe_norm(vec3_cross(up, F_tw), lw)
				C_tw: [7]Vec3
				for k in 0 ..< 7 {
					t := f32(k) / 6.0
					a := f32(math.TAU) * t + f32(2.4) * h_tw
					raw_p := A_tw + s * (F_tw * (R_tw * f32(0.51) * t) + W_tw * (e_tw * f32(0.067) * math.sin(a) * t) + up * (f32(0.29) * t + f32(0.095) * t * t + f32(0.052) * t * math.sin(a * f32(1.5))))
					if k == 0 {
						C_tw[0] = A_tw
					} else {
						if ds_v, ok_s := s4_bounded_delta(raw_p - C_tw[k - 1], f32(0.155) * s); ok_s {
							raw_p = C_tw[k - 1] + ds_v
						}
						if dr_v, ok_r := s4_bounded_delta(raw_p - A_tw, f32(0.68) * s); ok_r {
							raw_p = A_tw + dr_v
						}
						C_tw[k] = raw_p
					}
				}
				tw_rings: [7][6]Vec3
				tw_rdir:  [7][6]Vec3
				for k in 0 ..< 7 {
					T_tw := nature_safe_norm(C_tw[min(k + 1, 6)] - C_tw[max(k - 1, 0)], F_tw)
					E_tw := nature_safe_norm(vec3_cross(T_tw, up), W_tw)
					V_tw := vec3_cross(T_tw, E_tw)
					for sj in 0 ..< 6 {
						th := f32(math.TAU) * f32(sj) / f32(6.0) + f32(0.105) * f32(k)
						rad_v := E_tw * math.cos(th) + V_tw * math.sin(th)
						tw_rings[k][sj] = C_tw[k] + rad_v * (tw_rads[k] * s)
						tw_rdir[k][sj] = rad_v
					}
				}
				for k in 0 ..< 6 {
					rgb := lerp_vec3(tw_root_rgb, tw_tip_rgb, (f32(k) + 0.5) / 6.0)
					c_tw := Vec4{rgb.x, rgb.y, rgb.z, MAT_WOOD}
					for sj in 0 ..< 6 {
						sn := (sj + 1) % 6
						rn := nature_safe_norm(tw_rdir[k][sj] + tw_rdir[k][sn] + tw_rdir[k + 1][sj] + tw_rdir[k + 1][sn], up)
						emit_p_tri(m, tw_rings[k][sj], tw_rings[k][sn], tw_rings[k + 1][sn], rn, c_tw)
						emit_p_tri(m, tw_rings[k][sj], tw_rings[k + 1][sn], tw_rings[k + 1][sj], rn, c_tw)
					}
				}
				T_tip := nature_safe_norm(C_tw[6] - C_tw[5], F_tw)
				tip_p := C_tw[6] + T_tip * (f32(0.006) * s)
				c_tip := Vec4{tw_tip_rgb.x, tw_tip_rgb.y, tw_tip_rgb.z, MAT_WOOD}
				for sj in 0 ..< 6 {
					sn := (sj + 1) % 6
					emit_p_tri(m, tw_rings[6][sj], tw_rings[6][sn], tip_p, nature_safe_norm(tw_rdir[6][sj] + T_tip, T_tip), c_tip)
				}
			}

			// Additional split-weathered pale deadwood `jin` spike on i == 2 || i == 5 (length-clamped)
			if i == 2 || i == 5 {
				O_j := bp[3]
				D_j := nature_safe_norm(lf * 0.46 + lw * (sg * 0.72) + up * 0.63, up)
				E_j := nature_safe_norm(vec3_cross(D_j, up), lw)
				V_j := vec3_cross(D_j, E_j)
				ax_j := [4]f32{0.0, 0.064, 0.131, 0.184}
				rd_j := [4]f32{0.021, 0.017, 0.010, 0.004}
				j_cols := [4]Vec4{
					{0.365, 0.217, 0.124, MAT_WOOD},
					{0.705, 0.557, 0.369, MAT_WOOD},
					{0.705, 0.557, 0.369, MAT_WOOD},
					{0.811, 0.684, 0.488, MAT_WOOD},
				}
				j_rings: [4][7]Vec3
				j_rdir:  [4][7]Vec3
				for k in 0 ..< 4 {
					cen_k := O_j + s * (D_j * ax_j[k] + E_j * (0.003 * f32(k * k)))
					for sj in 0 ..< 7 {
						th := f32(math.TAU) * f32(sj) / f32(7.0) + f32(0.09) * f32(k)
						rad_v := E_j * math.cos(th) + V_j * math.sin(th)
						vp := cen_k + rad_v * (rd_j[k] * s)
						if dj, ok_d := s4_bounded_delta(vp - O_j, f32(0.218) * s); ok_d { vp = O_j + dj }
						j_rings[k][sj] = vp
						j_rdir[k][sj] = rad_v
					}
				}
				for k in 0 ..< 3 {
					for sj in 0 ..< 7 {
						sn := (sj + 1) % 7
						rn := nature_safe_norm(j_rdir[k][sj] + j_rdir[k][sn] + j_rdir[k + 1][sj] + j_rdir[k + 1][sn], D_j)
						emit_p_tri(m, j_rings[k][sj], j_rings[k][sn], j_rings[k + 1][sn], rn, j_cols[k])
						emit_p_tri(m, j_rings[k][sj], j_rings[k + 1][sn], j_rings[k + 1][sj], rn, j_cols[k + 1])
					}
				}
				j_tip := O_j + s * (D_j * 0.211 + E_j * 0.032)
				if dj, ok_d := s4_bounded_delta(j_tip - O_j, f32(0.218) * s); ok_d { j_tip = O_j + dj }
				for sj in 0 ..< 7 {
					sn := (sj + 1) % 7
					emit_p_tri(m, j_rings[3][sj], j_rings[3][sn], j_tip, nature_safe_norm(j_rdir[3][sj] + D_j, D_j), j_cols[3])
				}
			}

			// 3 clustered scaled pendant pinecones on i == 4
			if i == 4 {
				ax_c := [6]f32{0.0, 0.034, 0.061, 0.094, 0.127, 0.151}
				rd_c := [6]f32{0.005, 0.012, 0.031, 0.038, 0.025, 0.007}
				cone_c := Vec4{0.218, 0.106, 0.053, MAT_WOOD}
				sc_apx := Vec4{0.492, 0.282, 0.127, MAT_WOOD}
				for cj in 0 ..< 3 {
					ec := f32(cj) - 1.0
					O_c := bp[4] + s * (lw * (0.019 * ec))
					D_c := nature_safe_norm(-up + lw * (0.39 * ec) + lf * 0.13, -up)
					L_c := s * (0.94 - 0.11 * ec)
					E_c := nature_safe_norm(vec3_cross(D_c, lf), lw)
					V_c := vec3_cross(D_c, E_c)
					c_rings: [6][8]Vec3
					c_rdir:  [6][8]Vec3
					for k in 0 ..< 6 {
						for sj in 0 ..< 8 {
							th := f32(math.TAU) * f32(sj) / f32(8.0)
							rad_v := E_c * math.cos(th) + V_c * math.sin(th)
							c_rings[k][sj] = O_c + L_c * (D_c * ax_c[k] + rad_v * rd_c[k])
							c_rdir[k][sj] = rad_v
						}
					}
					for k in 0 ..< 5 {
						for sj in 0 ..< 8 {
							sn := (sj + 1) % 8
							qa, qb, qc, qd := c_rings[k][sj], c_rings[k][sn], c_rings[k + 1][sn], c_rings[k + 1][sj]
							rn := nature_safe_norm(c_rdir[k][sj] + c_rdir[k][sn] + c_rdir[k + 1][sj] + c_rdir[k + 1][sn], D_c)
							if (k + sj) % 2 == 0 {
								apx := (qa + qb + qc + qd) * 0.25 + rn * (0.007 * L_c) + D_c * (0.003 * L_c)
								emit_p_tri(m, qa, qb, apx, rn, cone_c)
								emit_p_tri(m, qb, qc, apx, rn, sc_apx)
								emit_p_tri(m, qc, qd, apx, rn, sc_apx)
								emit_p_tri(m, qd, qa, apx, rn, cone_c)
							} else {
								emit_p_tri(m, qa, qb, qc, rn, cone_c)
								emit_p_tri(m, qa, qc, qd, rn, cone_c)
							}
						}
					}
					c_tip := O_c + D_c * (0.161 * L_c)
					for sj in 0 ..< 8 {
						sn := (sj + 1) % 8
						emit_p_tri(m, c_rings[5][sj], c_rings[5][sn], c_tip, nature_safe_norm(c_rdir[5][sj] + D_c, D_c), cone_c)
					}
				}
			}
		}
	}

	// Overlook Greeting Pine ("The Welcoming Sleeve" + 18 helical cork seams + 12x32 pads + 3D needle fascicles -- Recipe 094)
	if abs(base.x - 8.2) < 1e-3 && abs(base.z - (-19.5)) < 1e-3 {
		cam_pos := Vec3{7.6, base.y + f32(3.2), -19.4}
		cam_fwd := nature_safe_norm(Vec3{-7.5, 1.8, 4.0} - cam_pos, {0, 0, 1})
		ov_half_n := Vec3{0.70710678, 0, -0.70710678}

		// Helper validating complete Overlook cliff-side addition atomically
		ov_sleeve_ok :: proc(m: ^Mesh_Data, v_snap: int, cam_pos, cam_fwd, ov_half_n: Vec3) -> bool {
			for vi := v_snap; vi < len(m.verts); vi += 1 {
				vp := m.verts[vi].pos
				if !nature_finite3(vp) || vp.z >= f32(-20.35) { return false }
				if mesh_dot(vp - OVERLOOK_POS, ov_half_n) <= f32(4.605) { return false }
				if abs(vp.x - road_center_x(vp.z)) <= f32(3.25) { return false }
				if mesh_dot(vp - cam_pos, cam_fwd) >= f32(-0.05) { return false }
			}
			return true
		}

		// 18 helical raised cork seams along the cliff-side trunk flank (48x8, atomic rollback)
		for seam_j in 0 ..< 18 {
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			sb := u32(len(m.verts))
			seam_pts: [49][9]Vec3
			for si in 0 ..= 48 {
				t := f32(si) / f32(48.0)
				ft := t * f32(6.0)
				k0 := min(int(ft), 5)
				kf := ft - f32(k0)
				c_tr := lerp_vec3(p[k0], p[k0 + 1], kf)
				r_tr := lerp_f32(tr_r[k0], tr_r[k0 + 1], kf)
				a0 := f32(math.TAU) * f32(seam_j) / f32(18.0) + f32(1.35) * t + f32(0.075) * math.sin(f32(13.0) * t + f32(2.1) * f32(seam_j))
				env_t := math.sin(f32(math.PI) * t)
				for sk in 0 ..= 8 {
					w := f32(2.0) * f32(sk) / f32(8.0) - f32(1.0)
					ang := a0 + f32(0.052) * w
					rad_d := Vec3{math.cos(ang), 0, math.sin(ang)}
					disp := f32(0.009) * (f32(1.0) - w * w) * env_t
					seam_pts[si][sk] = c_tr + rad_d * (r_tr + disp)
				}
			}
			for si in 0 ..= 48 {
				sm := max(si - 1, 0)
				sp_i := min(si + 1, 48)
				for sk in 0 ..= 8 {
					km := max(sk - 1, 0)
					kp := min(sk + 1, 8)
					w := f32(2.0) * f32(sk) / f32(8.0) - f32(1.0)
					da := seam_pts[si][kp] - seam_pts[si][km]
					dt := seam_pts[sp_i][sk] - seam_pts[sm][sk]
					rad_fb := nature_safe_norm({seam_pts[si][sk].x - base.x, 0, seam_pts[si][sk].z - base.z}, {1, 0, 0})
					n := nature_safe_norm(vec3_cross(da, dt), rad_fb)
					if mesh_dot(n, rad_fb) < 0 { n = -n }
					rgb := lerp_vec3({0.115, 0.061, 0.038}, {0.315, 0.174, 0.091}, f32(1.0) - w * w)
					append(&m.verts, Vertex3D{seam_pts[si][sk], n, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {f32(sk) / f32(8.0), f32(si) / f32(48.0)}})
				}
			}
			for si in 0 ..< 48 {
				for sk in 0 ..< 8 {
					ia := sb + u32(si * 9 + sk)
					ib := ia + 1
					ic := ia + 10
					id := ia + 9
					en := m.verts[ia].normal + m.verts[ib].normal
					nature_push_indexed_tri(m, ia, ib, ic, en)
					nature_push_indexed_tri(m, ia, ic, id, en)
				}
			}
			if !ov_sleeve_ok(m, v_snap, cam_pos, cam_fwd, ov_half_n) {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}

		ext_anchors := [2]Vec3{
			pine_limb(p, 2, s, yaw, seed)[3],
			pine_limb(p, 5, s, yaw, seed)[3],
		}
		ext_offs := [2][7]Vec3{
			{{0, 0, 0}, {0.24, 0.09, -0.26}, {0.65, 0.03, -0.53}, {1.13, -0.13, -0.71}, {1.69, -0.19, -0.83}, {2.23, -0.08, -1.02}, {2.76, 0.17, -1.28}},
			{{0, 0, 0}, {0.19, 0.12, -0.25}, {0.48, 0.19, -0.49}, {0.85,  0.13, -0.69}, {1.25,  0.05, -0.91}, {1.67,  0.12, -1.16}, {2.08, 0.34, -1.39}},
		}
		a_rads := [7]f32{0.0175, 0.0168, 0.0154, 0.0138, 0.0115, 0.0085, 0.0055}
		for ei in 0 ..< 2 {
			anch := ext_anchors[ei]
			if anch.z > -20.55 { continue }
			v_snap := len(m.verts)
			i_snap := len(m.indices)

			K: [7]Vec3
			R: [7]f32
			r_sc: f32 = (ei == 0) ? 1.0 : 0.88
			for k in 0 ..< 7 {
				K[k] = anch + ext_offs[ei][k]
				R[k] = a_rads[k] * r_sc
			}
			add_gnarled_bough(m, K[:], R[:], 10, 24, bark, moss, 0.045)

			for j in 2 ..= 5 {
				h_s: f32 = (j % 2 == 0) ? 1.0 : -1.0
				fk := [4]Vec3{
					K[j],
					K[j] + Vec3{0.10, 0.08, 0.09 * h_s},
					K[j] + Vec3{0.23, 0.16, 0.22 * h_s},
					K[j] + Vec3{0.42, 0.29, 0.31 * h_s},
				}
				fr := [4]f32{0.010, 0.0078, 0.0052, 0.0032}
				add_gnarled_bough(m, fk[:], fr[:], 6, 14, twig, moss, 0.03)

				F_tip := fk[3]
				c_yaw := 0.31 + 0.08 * h_s
				for ck in 0 ..< 3 {
					cc := F_tip + Vec3{0.15 * f32(ck), 0.035 * f32(ck), -0.085 * f32(ck)}
					axes := Vec3{0.36, 0.105, 0.215} * (1.0 - 0.12 * f32(ck))
					eb := u32(len(m.verts))
					append(&m.verts, Vertex3D{cc + Vec3{0, -axes.y, 0}, {0, -1, 0}, {0.045, 0.125, 0.095, MAT_MATTE}, {0.5, 0.0}})
					for rr in 1 ..= 11 {
						b_ang := f32(math.PI) * (f32(rr) / f32(12.0) - f32(0.5))
						sb, cb := math.sin(b_ang), math.cos(b_ang)
						c_rgb := (sb < 0) ? lerp_vec3({0.045, 0.125, 0.095}, {0.075, 0.195, 0.128}, sb + 1.0) : lerp_vec3({0.075, 0.195, 0.128}, {0.158, 0.318, 0.175}, sb)
						ccol := Vec4{c_rgb.x, c_rgb.y, c_rgb.z, MAT_MATTE}
						for az in 0 ..< 32 {
							a_ang := f32(math.TAU) * f32(az) / f32(32.0)
							D := Vec3{cb * math.cos(a_ang), sb, cb * math.sin(a_ang)}
							pos := cc + rot_y({D.x * axes.x, D.y * axes.y, D.z * axes.z}, c_yaw)
							nrm := nature_safe_norm(rot_y({D.x / axes.x, D.y / axes.y, D.z / axes.z}, c_yaw), up)
							append(&m.verts, Vertex3D{pos, nrm, ccol, {f32(az) / f32(32.0), f32(rr) / f32(12.0)}})
						}
					}
					top_v := u32(len(m.verts))
					append(&m.verts, Vertex3D{cc + Vec3{0, axes.y, 0}, {0, 1, 0}, {0.158, 0.318, 0.175, MAT_MATTE}, {0.5, 1.0}})
					for az in 0 ..< 32 {
						an := u32((az + 1) % 32)
						i1, in1 := eb + 1 + u32(az), eb + 1 + an
						nature_push_indexed_tri(m, eb, i1, in1, {0, -1, 0})
						i11, in11 := eb + 1 + 10 * 32 + u32(az), eb + 1 + 10 * 32 + an
						nature_push_indexed_tri(m, top_v, in11, i11, {0, 1, 0})
					}
					for rr in 0 ..< 10 {
						r0 := eb + 1 + u32(rr * 32)
						r1 := r0 + 32
						for az in 0 ..< 32 {
							an := u32((az + 1) % 32)
							ia, ib, ic, id := r0 + u32(az), r1 + u32(az), r1 + an, r0 + an
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}

					// 64 deterministic 3-needle fascicles crowning each Welcoming Sleeve pad (7V/9T each, <=0.077m)
					c_n0 := Vec4{0.038, 0.112, 0.078, MAT_MATTE}
					c_n1 := Vec4{0.084, 0.218, 0.132, MAT_MATTE}
					c_n2 := Vec4{0.205, 0.365, 0.173, MAT_MATTE}
					for fi in 0 ..< 64 {
						a_f := f32(2.39996323) * f32(fi)
						h_f := f32(0.12) + f32(0.82) * (f32(fi) + f32(0.5)) / f32(64.0)
						r_f := math.sqrt(max(f32(1.0) - h_f * h_f, f32(0.0)))
						D_f := Vec3{r_f * math.cos(a_f), h_f, r_f * math.sin(a_f)}
						B_f := cc + rot_y({axes.x * D_f.x, axes.y * h_f, axes.z * D_f.z}, c_yaw)
						for nk in 0 ..< 3 {
							b_f := a_f + f32(0.115) * f32(nk - 1)
							U_f := nature_safe_norm(rot_y({math.cos(b_f), f32(0.24) + f32(0.31) * h_f, math.sin(b_f)}, c_yaw), up)
							L_f := f32(0.052) + f32(0.004) * f32((fi + 3 * nk) % 7)
							if L_f > f32(0.077) { continue }
							E_n := nature_safe_norm(vec3_cross((abs(U_f.y) < 0.85) ? up : Vec3{1, 0, 0}, U_f), {1, 0, 0})
							V_n := vec3_cross(U_f, E_n)
							p0 := B_f
							p1 := B_f + U_f * (L_f * f32(0.52)) + up * (f32(0.005) * f32(0.52) * f32(0.48))
							p2 := B_f + U_f * L_f
							nb := u32(len(m.verts))
							for ns in 0 ..< 3 {
								th := f32(math.TAU) * f32(ns) / f32(3.0)
								rn := E_n * math.cos(th) + V_n * math.sin(th)
								append(&m.verts, Vertex3D{p0 + rn * f32(0.00125), rn, c_n0, {0, 0}})
							}
							for ns in 0 ..< 3 {
								th := f32(math.TAU) * f32(ns) / f32(3.0)
								rn := E_n * math.cos(th) + V_n * math.sin(th)
								append(&m.verts, Vertex3D{p1 + rn * f32(0.00076), rn, c_n1, {0, 0.5}})
							}
							tip_i := u32(len(m.verts))
							append(&m.verts, Vertex3D{p2, U_f, c_n2, {0.5, 1.0}})
							for ns in 0 ..< 3 {
								nsn := u32((ns + 1) % 3)
								ia, ib := nb + u32(ns), nb + nsn
								ic, id := nb + 3 + nsn, nb + 3 + u32(ns)
								en := m.verts[ia].normal + m.verts[ib].normal
								nature_push_indexed_tri(m, ia, ib, ic, en)
								nature_push_indexed_tri(m, ia, ic, id, en)
								nature_push_indexed_tri(m, id, ic, tip_i, en + U_f)
							}
						}
					}
				}
			}

			// Atomic clearance validation: strictly cliff-side, >4.605m diagonal Overlook half-space, >3.25m road & behind Shot 04 sky cone
			if !ov_sleeve_ok(m, v_snap, cam_pos, cam_fwd, ov_half_n) {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}
	}

	// Crown apex forked spurs supporting the crowning pine cushion at p[6]
	for ci in 0 ..< 2 {
		ca := yaw + 0.55 + f32(ci) * math.PI
		cd := Vec3{math.cos(ca), 0, math.sin(ca)}
		c_pts := [3]Vec3{p[5], lerp_vec3(p[5], p[6], 0.62) + cd * (0.16 * s), p[6] + cd * (0.34 * s) + Vec3{0, 0.12 * s, 0}}
		c_rad := [3]f32{0.032 * s, 0.018 * s, 0.007 * s}
		add_gnarled_bough(m, c_pts[:], c_rad[:], 3, 7, twig, moss, 0.04)
	}
}

// Graceful spreading autumn maple trunk & multi-forked branches (shared exact coords with maple cards!).
@(private)
maple_branch_tips :: proc(base: Vec3, scale, yaw: f32, seed: u32) -> (trunk: [5]Vec3, tips: [6]Vec3) {
	s := (scale > 0.05) ? scale : 1.0
	trunk = [5]Vec3{
		base + Vec3{0, -0.25, 0},
		base + rot_y({0.06 * s, 0.72 * s, 0.04 * s}, yaw),
		base + rot_y({-0.08 * s, 1.48 * s, 0.10 * s}, yaw),
		base + rot_y({0.14 * s, 2.22 * s, -0.05 * s}, yaw),
		base + rot_y({0.08 * s, 2.95 * s, 0.04 * s}, yaw),
	}
	for i in 0 ..< 6 {
		a := yaw + f32(i) * (math.TAU / 6.0) + hash_u32(seed + u32(i * 23)) * 0.45
		rad := (1.15 + hash_u32(seed + u32(i * 31 + 5)) * 0.55) * s
		h_up := (0.65 + f32(i % 3) * 0.34) * s
		orig := (i < 3) ? trunk[2] : trunk[3]
		tips[i] = orig + Vec3{math.cos(a) * rad, h_up, math.sin(a) * rad}
	}
	return
}

// Upgraded Crimson Autumn Maple: 14-sided deeply V-furrowed helical bark trunk with collar swells
// & deadwood stub, 6-8 Catmull-Rom forked buttress roots, sinuous twin crown leaders,
// 6 14-sided primary boughs, 18 10-sided secondary forks & 24 curved 7-sided Level-3 twigs!
@(private)
add_maple_trunk :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32) {
	s := (scale > 0.05) ? scale : 1.0
	bark := Vec4{0.265, 0.145, 0.118, MAT_WOOD}
	twig := Vec4{0.412, 0.126, 0.095, MAT_WOOD}
	moss := Vec4{0.196, 0.263, 0.132, MAT_WOOD}
	trunk, tips := maple_branch_tips(base, s, yaw, seed)

	// 1. 14-sided deeply V-furrowed ancient maple trunk along exact trunk[0..4] knots
	tr_r := [5]f32{0.325 * s, 0.185 * s, 0.138 * s, 0.096 * s, 0.040 * s}
	add_furrowed_trunk_path(m, trunk[:], tr_r[:], bark, moss, s, yaw, -0.96, seed, 8, 14, 7)

	// 2. 6-8 undulating Catmull-Rom S-curving forked buttress roots arching -0.45m into terrain
	roots_v0 := len(m.verts)
	add_gnarled_buttress_roots(m, base, s, yaw, seed + 13, bark, moss, 16, 16)
	roots_v1 := len(m.verts)

	// 3. Twin graceful S-curving ascending crown leaders framing the maple apex dome
	for q_sgn in ([2]f32{-1.0, 1.0}) {
		l_pts := [4]Vec3{
			trunk[2],
			base + rot_y({(0.22 + 0.035) * q_sgn * s, 1.82 * s, (0.08 + 0.042) * s}, yaw),
			base + rot_y({(0.42 - 0.028) * q_sgn * s, 2.34 * s, (-0.10 - 0.046) * q_sgn * s}, yaw),
			base + rot_y({0.58 * q_sgn * s, 2.86 * s, 0.14 * q_sgn * s}, yaw),
		}
		l_rad := [4]f32{0.082 * s, 0.062 * s, 0.036 * s, 0.012 * s}
		add_gnarled_bough(m, l_pts[:], l_rad[:], 5, 14, bark, moss, 0.048)
	}

	// 4. Level-1 sweeping 14-sided primary boughs -> Level-2 10-sided forks -> Level-3 curved 7-sided twigs!
	for tip, i in tips {
		orig := (i < 3) ? trunk[2] : trunk[3]
		d := tip - orig
		side := nature_safe_norm({-d.z, 0, d.x}, {1, 0, 0})
		fwd  := nature_safe_norm({d.x, 0, d.z}, {0, 0, 1})
		sgn: f32 = (i % 2 == 0) ? 1.0 : -1.0
		k_pt := orig + d * 0.44 + side * (sgn * 0.15 * s) + Vec3{0, 0.07 * s, 0}
		b_pt := lerp_vec3(k_pt, tip, 0.58) + Vec3{0, 0.09 * s, 0}
		bp := [4]Vec3{orig, k_pt, b_pt, tip}
		br := [4]f32{0.080 * s, 0.056 * s, 0.032 * s, 0.012 * s}
		add_gnarled_bough(m, bp[:], br[:], 5, 14, bark, moss, 0.048)

		mid_tip := b_pt + side * (-sgn * 0.34 * s) + fwd * (0.12 * s) + Vec3{0, 0.22 * s, 0}
		mp := [3]Vec3{
			k_pt,
			lerp_vec3(k_pt, mid_tip, 0.52) + side * (sgn * 0.038 * s) + Vec3{0, 0.083 * s, 0},
			mid_tip,
		}
		mr := [3]f32{0.032 * s, 0.018 * s, 0.007 * s}
		add_gnarled_bough(m, mp[:], mr[:], 4, 10, twig, moss, 0.032)

		for j in 0 ..< 2 {
			fsgn: f32 = (j == 0) ? -1.0 : 1.0
			f_end := tip + side * (fsgn * 0.32 * s) + fwd * (0.14 * s) + Vec3{0, (0.10 + 0.08 * f32(j)) * s, 0}
			fp := [3]Vec3{
				b_pt,
				lerp_vec3(b_pt, f_end, 0.55) + side * (fsgn * 0.06 * s) - Vec3{0, 0.032 * s, 0},
				f_end,
			}
			fr := [3]f32{0.026 * s, 0.015 * s, 0.006 * s}
			add_gnarled_bough(m, fp[:], fr[:], 4, 10, twig, moss, 0.028)

			for tw_i in 0 ..< 2 {
				tsgn: f32 = (tw_i == 0) ? -1.0 : 1.0
				tw_tip := f_end + (fwd * 0.16 + side * (tsgn * 0.15) + Vec3{0, 0.09, 0}) * s
				tp := [3]Vec3{
					f_end,
					lerp_vec3(f_end, tw_tip, 0.56) + side * (tsgn * 0.018 * s) - Vec3{0, 0.036 * s, 0},
					tw_tip,
				}
				tr := [3]f32{0.008 * s, 0.0055 * s, 0.0035 * s}
				add_gnarled_bough(m, tp[:], tr[:], 3, 7, twig, moss, 0.012)

				// Fine Level-4 dark-bark terminal twigs & twin lateral spurs (Recipe 082)
				U := Vec3{0, 1, 0}
				dark_tw := Vec4{0.215, 0.103, 0.086, MAT_WOOD}
				h_tw := seed + u32(i * 131 + j * 37 + tw_i * 11)
				k_tw := 0.88 + 0.24 * hash_u32(h_tw + 1)
				A := tw_tip
				B := A + (fwd * 0.059 + side * (tsgn * 0.031) + U * 0.074) * (s * k_tw)
				C := B + (fwd * 0.041 + side * (tsgn * 0.026) + U * 0.108) * (s * k_tw)
				D := C + (fwd * 0.015 + side * (tsgn * 0.017) + U * 0.087) * (s * k_tw)

				emit_micro_twig :: proc(m: ^Mesh_Data, pts: []Vec3, rads: []f32, sides: int, fwd, side, U: Vec3, col: Vec4) {
					n_p := len(pts)
					tb := u32(len(m.verts))
					for ri in 0 ..< n_p {
						T := pts[min(ri + 1, n_p - 1)] - pts[max(ri - 1, 0)]
						dr := rads[min(ri + 1, n_p - 1)] - rads[max(ri - 1, 0)]
						for l in 0 ..< sides {
							ang := math.TAU * f32(l) / f32(sides)
							E := fwd * math.cos(ang) + side * math.sin(ang)
							W := -fwd * math.sin(ang) + side * math.cos(ang)
							nrm := nature_safe_norm(vec3_cross(T + E * dr, W), E)
							if mesh_dot(nrm, E) <= 0 { nrm = E }
							append(&m.verts, Vertex3D{pts[ri] + E * rads[ri], nrm, col, {f32(l) / f32(sides), f32(ri) / f32(n_p - 1)}})
						}
					}
					st := u32(sides)
					for ri in 0 ..< n_p - 1 {
						r0 := tb + u32(ri) * st
						r1 := r0 + st
						for l in 0 ..< sides {
							ln := u32((l + 1) % sides)
							ia, ib, ic, id := r0 + u32(l), r0 + ln, r1 + ln, r1 + u32(l)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}
					cap_c := u32(len(m.verts))
					append(&m.verts, Vertex3D{pts[n_p - 1], U, col, {0.5, 1.0}})
					cap_r := u32(len(m.verts))
					last_r := tb + u32(n_p - 1) * st
					for l in 0 ..< sides {
						append(&m.verts, Vertex3D{m.verts[last_r + u32(l)].pos, U, col, {f32(l) / f32(sides), 1.0}})
					}
					for l in 0 ..< sides {
						ln := u32((l + 1) % sides)
						nature_push_indexed_tri(m, cap_c, cap_r + ln, cap_r + u32(l), U)
					}
				}

				main_p := [4]Vec3{A, B, C, D}
				main_r := [4]f32{0.0034 * s, 0.0027 * s, 0.0019 * s, 0.0009 * s}
				emit_micro_twig(m, main_p[:], main_r[:], 6, fwd, side, U, dark_tw)

				for q_sp in ([2]f32{-1.0, 1.0}) {
					P := (q_sp < 0) ? B : C
					g_tw := 0.82 + 0.24 * hash_u32(h_tw + 3 + u32(q_sp + 1.0))
					Q := P + (fwd * 0.034 + side * (q_sp * 0.054) + U * 0.043) * (s * g_tw)
					R := Q + (fwd * 0.019 + side * (q_sp * 0.033) + U * 0.076) * (s * g_tw)
					sp_p := [3]Vec3{P, Q, R}
					sp_r := [3]f32{0.0021 * s, 0.00145 * s, 0.00075 * s}
					emit_micro_twig(m, sp_p[:], sp_r[:], 5, fwd, side, U, dark_tw)
				}

				// Pass-4 Zenith Level-5 upturned dark-bark maple terminal twig forks (Recipe 081, 2/anchor)
				{
					rk_cols := [3]Vec4{
						{0.176, 0.074, 0.061, MAT_WOOD},
						{0.236, 0.108, 0.077, MAT_WOOD},
						{0.314, 0.137, 0.081, MAT_WOOD},
					}
					rk_rads := [3]f32{0.0031 * s, 0.0021 * s, 0.0011 * s}
					for q_f in 0 ..< 2 {
						g_f := f32(2 * q_f - 1)
						h_f := h_tw + u32(9331 + q_f * 157)
						A_f := C
						B1_f := A_f + s * (fwd * 0.053 + side * (g_f * 0.042) + U * 0.018)
						E_f := A_f + s * (fwd * (0.112 + 0.028 * hash_u32(h_f + 1)) + side * (g_f * 0.102) + U * (0.083 + 0.047 * hash_u32(h_f + 2)))
						f_cen := [3]Vec3{A_f, B1_f, E_f}
						f_tan := [3]Vec3{
							nature_safe_norm(B1_f - A_f, U),
							nature_safe_norm(E_f - A_f, U),
							nature_safe_norm(E_f - B1_f, U),
						}
						fb_v := u32(len(m.verts))
						for ri in 0 ..< 3 {
							T_f := f_tan[ri]
							X_f := nature_safe_norm(vec3_cross(T_f, U), side)
							Y_f := vec3_cross(T_f, X_f)
							for k in 0 ..< 5 {
								ang := math.TAU * f32(k) / 5.0
								R_v := X_f * math.cos(ang) + Y_f * math.sin(ang)
								nrm := nature_safe_norm(R_v + T_f * 0.015, R_v)
								append(&m.verts, Vertex3D{f_cen[ri] + R_v * rk_rads[ri], nrm, rk_cols[ri], {f32(k) / 5.0, f32(ri) * 0.5}})
							}
						}
						for ri in 0 ..< 2 {
							r0 := fb_v + u32(ri * 5)
							r1 := r0 + 5
							for k in 0 ..< 5 {
								kn := u32((k + 1) % 5)
								ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
								exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
								nature_push_indexed_tri(m, ia, ib, ic, exp_n)
								nature_push_indexed_tri(m, ia, ic, id, exp_n)
							}
						}
						// Flat +T cap at tip E_f
						tc_f := u32(len(m.verts))
						append(&m.verts, Vertex3D{E_f, f_tan[2], rk_cols[2], {0.5, 1.0}})
						tr_f := u32(len(m.verts))
						for k in 0 ..< 5 {
							append(&m.verts, Vertex3D{m.verts[fb_v + 10 + u32(k)].pos, f_tan[2], rk_cols[2], {f32(k) / 5.0, 1.0}})
						}
						for k in 0 ..< 5 {
							kn := u32((k + 1) % 5)
							nature_push_indexed_tri(m, tc_f, tr_f + u32(k), tr_f + kn, f_tan[2])
						}

						// Pass-5 Singularity (Recipe 083): Ascending Level-5 terminal twig P0->P1->P2 (3x6 rings, 48/tree)
						{
							H0 := hash_u32(h_f + 17341)
							P0 := E_f
							P1 := P0 + s * (fwd * f32(0.036) + side * (f32(0.023) * g_f) + U * f32(0.031))
							P2 := P1 + s * (fwd * f32(0.028) + side * (f32(0.038) * g_f) + U * (f32(0.052) + f32(0.019) * H0))
							a_pts := [3]Vec3{P0, P1, P2}
							a_rad := [3]f32{f32(0.00115) * s, f32(0.00083) * s, f32(0.00039) * s}
							a_col := [3]Vec4{
								{0.139, 0.052, 0.043, MAT_WOOD},
								{0.206, 0.083, 0.058, MAT_WOOD},
								{0.303, 0.131, 0.076, MAT_WOOD},
							}
							t0_a := nature_safe_norm(P1 - P0, U)
							R_a := nature_safe_norm(vec3_cross((abs(t0_a.y) < 0.85) ? U : Vec3{1, 0, 0}, t0_a), side)
							ab_v := u32(len(m.verts))
							for ri in 0 ..< 3 {
								Ta := nature_safe_norm(a_pts[min(ri + 1, 2)] - a_pts[max(ri - 1, 0)], t0_a)
								if ri > 0 {
									rp := R_a - Ta * mesh_dot(R_a, Ta)
									R_a = (mesh_dot(rp, rp) < 1e-6) ? nature_safe_norm(vec3_cross((abs(Ta.y) < 0.85) ? U : Vec3{1, 0, 0}, Ta), side) : nature_safe_norm(rp, R_a)
								}
								Sa := vec3_cross(Ta, R_a)
								for k in 0 ..< 6 {
									ang := f32(math.TAU) * f32(k) / f32(6.0)
									rn := R_a * math.cos(ang) + Sa * math.sin(ang)
									append(&m.verts, Vertex3D{a_pts[ri] + rn * a_rad[ri], rn, a_col[ri], {f32(k) / f32(6.0), f32(ri) * f32(0.5)}})
								}
							}
							for ri in 0 ..< 2 {
								r0 := ab_v + u32(ri * 6)
								r1 := r0 + 6
								for k in 0 ..< 6 {
									kn := u32((k + 1) % 6)
									ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
									en := m.verts[ia].normal + m.verts[ib].normal
									nature_push_indexed_tri(m, ia, ib, ic, en)
									nature_push_indexed_tri(m, ia, ic, id, en)
								}
							}
						}
					}
				}
			}
		}
	}

	// 4B. Pass-5 Singularity (Recipe 083): 6 sculpted surface buttress roots/tree (7x9, PR #11 checked atomically)
	{
		b_cx, b_rz, b_yaw := bridge_frame()
		U := Vec3{0, 1, 0}
		d_road_base := abs(base.x - road_center_x(base.z))
		for bi in 0 ..< 6 {
			a := yaw + f32(1.04719755) * f32(bi) + f32(0.17)
			D := Vec3{math.cos(a), 0, math.sin(a)}
			R_ax := Vec3{-math.sin(a), 0, math.cos(a)}
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			rb := u32(len(m.verts))
			ok_r := true
			for j in 0 ..< 7 {
				t := f32(j) / f32(6.0)
				Q := base + s * (D * (f32(0.125) + f32(0.91) * t) + R_ax * (f32(0.073) * math.sin(f32(math.PI) * t)))
				for k in 0 ..< 9 {
					b_a := f32(math.PI) * f32(k) / f32(8.0)
					sb := math.sin(b_a)
					V := Q + R_ax * (s * (f32(0.123) - f32(0.087) * t) * math.cos(b_a))
					if raw_terrain_height(V.x, V.z) <= f32(-0.05) { ok_r = false }
					V.y = rendered_terrain_height(V.x, V.z, b_cx, b_rz, b_yaw) - f32(0.018) + s * (f32(0.024) + f32(0.233) * (f32(1.0) - t) * (f32(1.0) - t)) * sb * (f32(1.0) + f32(0.117) * math.cos(f32(6.0) * b_a))
					if !nature_finite3(V) { ok_r = false }
					rgb := lerp_vec3({0.164, 0.074, 0.052}, {0.367, 0.195, 0.098}, sb)
					if k >= 3 && k <= 5 && j >= 2 && j <= 5 {
						rgb = lerp_vec3(rgb, {0.263, 0.342, 0.119}, f32(0.67))
					}
					append(&m.verts, Vertex3D{V, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_WOOD}, {f32(k) / f32(8.0), t}})
				}
			}
			if ok_r {
				for j in 0 ..< 6 {
					for k in 0 ..< 8 {
						ia := rb + u32(j * 9 + k)
						ib := ia + 1
						ic := ia + 10
						id := ia + 9
						pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
						if nature_root_tri_blocked(pa, pb, pc, base, d_road_base, false) ||
						   nature_root_tri_blocked(pa, pc, pd, base, d_road_base, false) {
							ok_r = false
							break
						}
						nature_push_indexed_tri(m, ia, ib, ic, U, true)
						nature_push_indexed_tri(m, ia, ic, id, U, true)
					}
					if !ok_r { break }
				}
			}
			if !ok_r {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			} else {
				for vi in int(rb) ..< int(rb) + 63 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
				}
			}
		}
	}

	// 5. 32 Static 5-lobed fallen crimson/vermilion/gold autumn maple leaves around root flare (Recipe 082)
	{
		U := Vec3{0, 1, 0}
		degs := [12]f32{-145, -105, -77, -53, -29, 0, 29, 53, 77, 105, 145, 180}
		rhos := [12]f32{0.36, 0.73, 0.39, 0.91, 0.48, 1.0, 0.48, 0.91, 0.39, 0.73, 0.36, 0.23}
		col_a := Vec4{0.612, 0.074, 0.046, MAT_MATTE}
		col_b := Vec4{0.792, 0.131, 0.052, MAT_MATTE}
		col_g := Vec4{0.904, 0.312, 0.063, MAT_MATTE}

		for n in 0 ..< 32 {
			hl := seed + u32(7001 + n * 19)
			al := yaw + 2.399963 * f32(n) + 0.31 * hash_u32(hl)
			rl := (0.53 + 0.94 * hash_u32(hl + 1)) * s
			O := base + rot_y({rl, 0, 0}, al)
			if abs(O.x - road_center_x(O.z)) < 3.28 || dist_xz(O, OVERLOOK_POS) < 4.55 || dist_xz(O, SPRING_POS) < 2.45 {
				continue
			}
			bl := al + math.TAU * hash_u32(hl + 2)
			Ll := (0.047 + 0.034 * hash_u32(hl + 3)) * s
			Fl := rot_y({1, 0, 0}, bl)
			Sl := rot_y({0, 0, 1}, bl)
			O.y = terrain_height(O.x, O.z) + 0.0045
			if raw_terrain_height(O.x, O.z) <= -0.05 { continue }

			rim_pts: [12]Vec3
			ok_l := true
			for l in 0 ..< 12 {
				t_rad := degs[l] * 0.017453293
				X := O + (Fl * math.cos(t_rad) + Sl * math.sin(t_rad)) * (Ll * rhos[l])
				if abs(X.x - road_center_x(X.z)) < 3.25 {
					ok_l = false
					break
				}
				X.y = terrain_height(X.x, X.z) + 0.0035 + 0.003 * rhos[l] * rhos[l]
				rim_pts[l] = X
			}
			if !ok_l { continue }
			for l in 0 ..< 12 {
				ln := (l + 1) % 12
				lc := (n % 7 == 0) ? col_g : ((l % 2 == 0) ? col_a : col_b)
				nature_emit_tri(m, O, rim_pts[ln], rim_pts[l], U, lc)
			}
		}
	}

	// 6. Village Square Hero Maple (seed == 801): 7 sculpted mossy root crests + 72 scarlet fallen leaf fans (Recipe 096)
	if seed == 801 {
		U := Vec3{0, 1, 0}
		d_road_base := abs(base.x - road_center_x(base.z))
		in_ov_base := false
		knots := [7]f32{-0.055, 0.0, 0.055, -0.038, 0.042, 0.0, -0.042}

		for ri in 0 ..< 7 {
			h := u32(831 + 113 * ri)
			a := yaw + math.TAU * f32(ri) / 7.0 + (hash_u32(h) - 0.5) * 0.14
			D := rot_y({1, 0, 0}, a)
			B := vec3_cross(D, U)
			L := nature_root_safe_reach(base, D, s * (0.92 + 0.44 * hash_u32(h + 1)))
			if L < 0.22 { continue }
			sc := min(s, L / 0.85)
			ph := math.TAU * hash_u32(h + 2)
			s_sgn: f32 = (ri % 2 == 0) ? 1.0 : -1.0

			cb_v := u32(len(m.verts))
			ok_cr := true
			for k in 0 ..= 16 {
				t := 0.12 + 0.56 * f32(k) / 16.0
				q := 1.0 - t
				ci := min(int(t * 4.0), 3)
				x := t * 4.0 - f32(ci)
				kA, kB, kC, kD := knots[ci], knots[ci + 1], knots[ci + 2], knots[ci + 3]
				lat := s_sgn * 0.5 * (2.0 * kB + x * ((kC - kA) + x * ((2.0 * kA - 5.0 * kB + 4.0 * kC - kD) + x * (3.0 * kB - 3.0 * kC + kD - kA))))
				cx := base + D * (L * (0.045 + 0.90 * t)) + B * (sc * lat)
				z_dive := smoothstep(0.68, 1.0, t)
				cx.y = terrain_height(cx.x, cx.z) + sc * (0.28 * q * q + 0.065 * math.sin(math.PI * t)) - 0.45 * z_dive
				w_r := 0.014 + 0.17 * q * q
				v_r := 0.016 + 0.31 * q * q
				for j in 0 ..= 8 {
					ang := math.PI * 0.5 + 0.78 * (f32(j) / 4.0 - 1.0) + 0.11 * math.sin(19.0 * t + ph)
					cb_a, sb_a := math.cos(ang), math.sin(ang)
					f := sc * (1.0 + 0.085 * math.cos(5.0 * ang + ph + 2.0 * t) + 0.035 * math.cos(3.0 * ang - 3.0 * t))
					jade := clamp(smoothstep(0.18, 0.92, sb_a) * (0.72 + 0.22 * math.sin(13.0 * t + ph + cb_a)) * (1.0 - 0.30 * z_dive), f32(0.0), f32(0.94))
					E := math.sin(math.PI * f32(k) / 16.0) * math.sin(math.PI * f32(j) / 8.0)
					lift := sc * (0.0025 + E * (0.012 + 0.004 * math.cos(37.0 * t + ph)))
					P := cx + B * (cb_a * f * w_r) + U * (sb_a * f * v_r * (1.0 + 0.19 * jade) + lift)
					if !nature_finite3(P) || abs(P.x - road_center_x(P.z)) < 3.25 {
						ok_cr = false
					}
					mc := mix_vec4({0.116, 0.174, 0.078, MAT_WOOD}, {0.335, 0.415, 0.158, MAT_WOOD}, 0.24 + 0.76 * E)
					mc.w = MAT_WOOD
					append(&m.verts, Vertex3D{P, {0, 0, 0}, mc, {f32(j) / 8.0, f32(k) / 16.0}})
				}
			}
			if ok_cr {
				for k in 0 ..< 16 {
					for j in 0 ..< 8 {
						ia := cb_v + u32(k * 9 + j)
						ib := ia + 1
						ic := ia + 10
						id := ia + 9
						if nature_root_tri_blocked(m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, base, d_road_base, in_ov_base) ||
						   nature_root_tri_blocked(m.verts[ia].pos, m.verts[ic].pos, m.verts[id].pos, base, d_road_base, in_ov_base) {
							ok_cr = false
							break
						}
					}
					if !ok_cr { break }
				}
			}
			if !ok_cr {
				resize(&m.verts, int(cb_v))
				continue
			}
			for k in 0 ..< 16 {
				for j in 0 ..< 8 {
					ia := cb_v + u32(k * 9 + j)
					ib := ia + 1
					ic := ia + 10
					id := ia + 9
					nature_push_indexed_tri(m, ia, ib, ic, U, true)
					nature_push_indexed_tri(m, ia, ic, id, U, true)
				}
			}
			for vi in int(cb_v) ..< int(cb_v) + 17 * 9 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
			}
		}

		// 72 rich 5-lobed scarlet fallen maple leaf fans scattered around the Village Square hero maple
		c_cen := Vec4{0.485, 0.046, 0.025, MAT_MATTE}
		c_tip := Vec4{0.892, 0.133, 0.047, MAT_MATTE}
		c_val := Vec4{0.652, 0.075, 0.031, MAT_MATTE}
		for i in 0 ..< 72 {
			hf := u32(96101 + 41 * i)
			af := yaw + 2.39996323 * f32(i)
			Df := rot_y({1, 0, 0}, af)
			rf := s * (0.48 + 1.12 * hash_u32(hf))
			Cf := base + Df * rf
			if abs(Cf.x - road_center_x(Cf.z)) < 3.25 { continue }
			beta := math.TAU * hash_u32(hf + 1)
			Ff := rot_y({1, 0, 0}, beta)
			Wf := vec3_cross(Ff, U)
			Rf := 0.047 + 0.034 * hash_u32(hf + 2)
			cy := terrain_height(Cf.x, Cf.z)
			Cf.y = cy + 0.012
			min_y, max_y := cy, cy
			r_pts: [10]Vec3
			ok_f := true
			for j in 0 ..< 10 {
				b_a := math.TAU * f32(j) / 10.0
				rho := Rf * ((j % 2 == 0) ? f32(1.0) : f32(0.43))
				P := Cf + (Ff * math.cos(b_a) + Wf * (0.84 * math.sin(b_a))) * rho
				if abs(P.x - road_center_x(P.z)) < 3.24 {
					ok_f = false
					break
				}
				gy := terrain_height(P.x, P.z)
				min_y = min(min_y, gy)
				max_y = max(max_y, gy)
				P.y = gy + 0.006 + 0.003 * math.cos(b_a)
				r_pts[j] = P
			}
			if !ok_f || (max_y - min_y) > 0.028 { continue }
			fb := u32(len(m.verts))
			append(&m.verts, Vertex3D{Cf, {0, 0, 0}, c_cen, {0.5, 0.5}})
			for j in 0 ..< 10 {
				col_r := (j % 2 == 0) ? c_tip : c_val
				append(&m.verts, Vertex3D{r_pts[j], {0, 0, 0}, col_r, {0.5, 0.5}})
			}
			for j in 0 ..< 10 {
				jn := (j + 1) % 10
				nature_push_indexed_tri(m, fb, fb + 1 + u32(jn), fb + 1 + u32(j), U, true)
			}
			for vi in int(fb) ..< int(fb) + 11 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
			}
		}
	}

	// 7. Pass-4 Zenith Drifting Carpets of Curled Fallen Crimson, Burnt-Orange & Golden Maple Leaves (Recipe 082):
	//    5 crescent drifts x 24 candidates (8x24 on Village Square hero seed==801), y in terrain + [0.015, 0.034],
	//    strictly avoiding the 3.25m Tea Horse Road corridor, Overlook, Spring, raised roots & overlapping leaves!
	{
		U := Vec3{0, 1, 0}
		drifts := (seed == 801) ? 8 : 5
		deg12 := [12]f32{-145, -105, -77, -53, -29, 0, 29, 53, 77, 105, 145, 180}
		rho12 := [12]f32{0.36, 0.73, 0.39, 0.91, 0.48, 1.00, 0.48, 0.91, 0.39, 0.73, 0.36, 0.23}

		// Precompute 24 polar spokes (even = exact 12 lobes/sinuses, odd = midpoint at 0.94 * mean radius)
		spoke_cos: [24]f32
		spoke_sin: [24]f32
		spoke_rho: [24]f32
		spoke_tip: [24]bool
		for i in 0 ..< 12 {
			inext := (i + 1) % 12
			d0 := deg12[i]
			d1 := deg12[inext]
			if d1 <= d0 { d1 += 360.0 }
			r0 := rho12[i]
			r1 := rho12[inext]
			th0 := d0 * 0.017453293
			thm := 0.5 * (d0 + d1) * 0.017453293
			spoke_cos[2 * i] = math.cos(th0)
			spoke_sin[2 * i] = math.sin(th0)
			spoke_rho[2 * i] = r0
			spoke_tip[2 * i] = (i == 1 || i == 3 || i == 5 || i == 7 || i == 9)
			spoke_cos[2 * i + 1] = math.cos(thm)
			spoke_sin[2 * i + 1] = math.sin(thm)
			spoke_rho[2 * i + 1] = 0.94 * 0.5 * (r0 + r1)
			spoke_tip[2 * i + 1] = false
		}
		ring_qs    := [3]f32{0.34, 0.69, 1.00}
		ring_gains := [3]f32{0.84, 0.96, 1.00}

		acc_c: [192]Vec3
		acc_r: [192]f32
		acc_n := 0

		for d_i in 0 ..< drifts {
			hd := seed + u32(821003 + 101 * d_i)
			a_d := yaw + 2.39996323 * f32(d_i) + 0.28 * hash_u32(hd)
			r_d := s * (0.80 + 1.13 * hash_u32(hd + 1))
			D_d := rot_y({1, 0, 0}, a_d)
			T_d := vec3_cross(D_d, U)

			for n_i in 0 ..< 24 {
				if acc_n >= 192 { break }
				h := seed + u32(820001 + 4099 * d_i + 37 * n_i)
				h0 := hash_u32(h)
				h1 := hash_u32(h + 1)
				h2 := hash_u32(h + 2)
				h3 := hash_u32(h + 3)
				h4 := hash_u32(h + 4)
				h5 := hash_u32(h + 5)
				h6 := hash_u32(h + 6)
				h7 := hash_u32(h + 7)

				t_c := 2.0 * h0 - 1.0
				w_c := (2.0 * h1 - 1.0) * (1.0 - 0.58 * t_c * t_c)
				O := base + D_d * (r_d + s * (0.19 * w_c + 0.17 * t_c * t_c)) + T_d * (0.67 * s * t_c)
				L := s * (0.049 + 0.035 * h2)

				// Strict center exclusions (Road 3.25m, Overlook 4.55m, Spring 2.45m, trunk core 0.62*s)
				if abs(O.x - road_center_x(O.z)) <= 3.25 + 1.40 * L { continue }
				if dist_xz(O, OVERLOOK_POS) <= 4.55 + L { continue }
				if dist_xz(O, SPRING_POS) <= 2.45 + L { continue }
				if dist_xz(O, base) < 0.62 * s { continue }
				if raw_terrain_height(O.x, O.z) <= -0.05 { continue }

				overlap := false
				for ai in 0 ..< acc_n {
					if dist_xz(O, acc_c[ai]) < L + acc_r[ai] + 0.003 {
						overlap = true
						break
					}
				}
				if overlap { continue }

				// Check clearance against raised roots of this maple (avoid clipping into raised bark roots)
				oy_g := terrain_height(O.x, O.z)
				O.y = oy_g + 0.016
				root_hit := false
				for rvi := roots_v0; rvi < roots_v1; rvi += 2 {
					rvp := m.verts[rvi].pos
					dx := rvp.x - O.x
					dz := rvp.z - O.z
					rr := L + 0.045
					if dx * dx + dz * dz < rr * rr && rvp.y > oy_g + 0.014 {
						root_hit = true
						break
					}
				}
				if root_hit { continue }

				beta := a_d + math.PI * 0.5 + 0.49 * t_c + 1.14 * (h3 - 0.5)
				F_l := rot_y({1, 0, 0}, beta)
				S_l := vec3_cross(F_l, U)
				side_l := 2.0 * h4 - 1.0
				curl := 0.009 + 0.004 * h5

				// Evaluate all 72 ring positions and validate slope range, road clearance & finiteness before append
				pts_l: [3][24]Vec3
				uvs_l: [3][24]Vec2
				min_g, max_g := oy_g, oy_g
				leaf_ok := nature_finite3(O)
				for rk in 0 ..< 3 {
					q_r := ring_qs[rk]
					for j in 0 ..< 24 {
						u := q_r * spoke_rho[j] * spoke_cos[j]
						v := q_r * spoke_rho[j] * spoke_sin[j]
						P := O + F_l * (L * u) + S_l * (0.89 * L * v)
						if abs(P.x - road_center_x(P.z)) <= 3.25 ||
						   dist_xz(P, OVERLOOK_POS) <= 4.55 ||
						   dist_xz(P, SPRING_POS) <= 2.45 ||
						   raw_terrain_height(P.x, P.z) <= -0.05 {
							leaf_ok = false
							break
						}
						gy := terrain_height(P.x, P.z)
						min_g = min(min_g, gy)
						max_g = max(max_g, gy)
						off_y := clamp(0.016 + curl * v * v + 0.004 * u * u + 0.0015 * side_l * v + 0.001 * q_r * q_r, f32(0.015), f32(0.034))
						P.y = gy + off_y
						if !nature_finite3(P) {
							leaf_ok = false
							break
						}
						pts_l[rk][j] = P
						uvs_l[rk][j] = {0.5 + 0.5 * u, 0.5 + 0.5 * v}
					}
					if !leaf_ok { break }
				}
				if !leaf_ok || (max_g - min_g) > 0.028 { continue }

				// Preflight all 120 triangle upward areas before appending
				tri_ok := true
				for j in 0 ..< 24 {
					jn := (j + 1) % 24
					c0 := vec3_cross(pts_l[0][jn] - O, pts_l[0][j] - O)
					if abs(c0.y) <= 1e-10 { tri_ok = false; break }
					for rk in 0 ..< 2 {
						pA, pB, pC, pD := pts_l[rk][j], pts_l[rk][jn], pts_l[rk + 1][jn], pts_l[rk + 1][j]
						ca := vec3_cross(pB - pA, pC - pA)
						cb := vec3_cross(pC - pA, pD - pA)
						if abs(ca.y) <= 1e-10 || abs(cb.y) <= 1e-10 {
							tri_ok = false
							break
						}
					}
					if !tri_ok { break }
				}
				if !tri_ok { continue }

				base_rgb: Vec3
				if h6 < 0.48 {
					base_rgb = {0.664, 0.043, 0.027} // deep autumn crimson
				} else if h6 < 0.82 {
					base_rgb = {0.862, 0.184, 0.035} // burnt vermilion-orange
				} else {
					base_rgb = {0.946, 0.436, 0.069} // sunlit maple gold
				}
				gain := 0.86 + 0.12 * h7

				b_v := u32(len(m.verts))
				c_rgb := base_rgb * (gain * 0.71)
				append(&m.verts, Vertex3D{O, {0, 0, 0}, {min(c_rgb.x, 1.0), min(c_rgb.y, 1.0), min(c_rgb.z, 1.0), MAT_MATTE}, {0.5, 0.5}})
				for rk in 0 ..< 3 {
					for j in 0 ..< 24 {
						g_r := gain * ring_gains[rk] * (spoke_tip[j] ? f32(1.05) : f32(1.0))
						rgb := base_rgb * g_r
						append(&m.verts, Vertex3D{pts_l[rk][j], {0, 0, 0}, {min(rgb.x, 1.0), min(rgb.y, 1.0), min(rgb.z, 1.0), MAT_MATTE}, uvs_l[rk][j]})
					}
				}
				for j in 0 ..< 24 {
					jn := u32((j + 1) % 24)
					nature_push_indexed_tri(m, b_v, b_v + 1 + jn, b_v + 1 + u32(j), U, true)
					for rk in 0 ..< 2 {
						r0 := b_v + 1 + u32(rk * 24)
						r1 := r0 + 24
						nature_push_indexed_tri(m, r0 + u32(j), r0 + jn, r1 + jn, U, true)
						nature_push_indexed_tri(m, r0 + u32(j), r1 + jn, r1 + u32(j), U, true)
					}
				}
				for vi in int(b_v) ..< int(b_v) + 73 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
				}
				acc_c[acc_n] = O
				acc_r[acc_n] = L
				acc_n += 1
			}
		}

		// 8. Pass-5 Singularity (Recipe 083): +16 high-res 48-spoke curled fallen maple carpet leaves/tree
		{
			b_cx, b_rz, b_yaw := bridge_frame()
			d_road_base := abs(base.x - road_center_x(base.z))
			sub_m := [4]f32{1.0, 0.91, 1.035, 0.90}
			stops5 := [5]Vec3{
				{0.498, 0.093, 0.082},
				{0.913, 0.182, 0.097},
				{1.108, 0.363, 0.105},
				{1.163, 0.719, 0.193},
				{1.174, 1.016, 0.469},
			}
			hi_acc := 0
			for ci in 0 ..< 64 {
				if hi_acc >= 16 { break }
				h := seed + u32(49157 + ci * 101)
				a := yaw + f32(2.39996323) * f32(ci)
				d := s * (f32(1.14) + f32(1.07) * hash_u32(h))
				O := base + Vec3{d * math.cos(a), 0, d * math.sin(a)}
				L := f32(0.054) + f32(0.041) * hash_u32(h + 2)
				if abs(O.x - road_center_x(O.z)) <= f32(3.252) + f32(1.50) * L { continue }
				if dist_xz(O, OVERLOOK_POS) <= f32(4.55) + L || dist_xz(O, SPRING_POS) <= f32(2.45) + L { continue }
				if O.x >= f32(2.15) && O.x <= f32(10.25) && O.z >= f32(-20.65) && O.z <= f32(-13.35) { continue }
				if raw_terrain_height(O.x, O.z) <= f32(-0.05) { continue }

				ovl := false
				for ai in 0 ..< acc_n {
					if dist_xz(O, acc_c[ai]) <= f32(1.08) * (L + acc_r[ai]) + f32(0.012) {
						ovl = true
						break
					}
				}
				if ovl { continue }

				az := a + f32(2.31) * hash_u32(h + 1)
				F_l := Vec3{math.cos(az), 0, math.sin(az)}
				R_l := Vec3{-math.sin(az), 0, math.cos(az)}
				h5 := hash_u32(h + 5)

				v_snap := len(m.verts)
				i_snap := len(m.indices)
				hb := u32(len(m.verts))
				O.y = rendered_terrain_height(O.x, O.z, b_cx, b_rz, b_yaw) + f32(0.014)
				ok_hl := nature_finite3(O)
				append(&m.verts, Vertex3D{O, {0, 0, 0}, {0.498, 0.093, 0.082, MAT_MATTE}, {0, 0}})

				for r_i in 0 ..< 2 {
					rv: f32 = (r_i == 0) ? f32(0.49) : f32(1.0)
					for k in 0 ..< 48 {
						bi := k / 4
						bj := k % 4
						tk := f32(0.25) * f32(bj)
						d0 := deg12[bi]
						d1 := (bi == 11) ? f32(215.0) : deg12[bi + 1]
						ar := lerp_f32(d0, d1, tk) * f32(0.01745329252)
						rho := lerp_f32(rho12[bi], rho12[(bi + 1) % 12], tk) * sub_m[bj]
						X := rv * rho * math.sin(ar)
						Z := rv * rho * math.cos(ar)
						V := O + R_l * (L * X) + F_l * (L * Z)
						gy := rendered_terrain_height(V.x, V.z, b_cx, b_rz, b_yaw)
						if raw_terrain_height(V.x, V.z) <= f32(-0.05) { ok_hl = false }
						V.y = gy + f32(0.014) + L * (f32(0.23) * X * X + f32(0.18) * max(Z, f32(0.0)) * max(Z, f32(0.0)) + f32(0.034) * rv)
						if !nature_finite3(V) { ok_hl = false }
						st_f := f32(4.0) * clamp(f32(0.08) + f32(0.46) * rv + f32(0.23) * h5 + f32(0.18) * max(Z, f32(0.0)) + f32(0.05), f32(0.0), f32(1.0))
						si := min(int(st_f), 3)
						rgb := lerp_vec3(stops5[si], stops5[si + 1], st_f - f32(si))
						append(&m.verts, Vertex3D{V, {0, 0, 0}, {min(rgb.x, f32(1.0)), min(rgb.y, f32(1.0)), min(rgb.z, f32(1.0)), MAT_MATTE}, {0, 0}})
					}
				}
				if ok_hl {
					for k in 0 ..< 48 {
						kn := u32((k + 1) % 48)
						r0a, r0b := hb + 1 + u32(k), hb + 1 + kn
						r1a, r1b := hb + 49 + u32(k), hb + 49 + kn
						if nature_root_tri_blocked(m.verts[hb].pos, m.verts[r0a].pos, m.verts[r0b].pos, base, d_road_base, false) ||
						   nature_root_tri_blocked(m.verts[r0a].pos, m.verts[r0b].pos, m.verts[r1b].pos, base, d_road_base, false) ||
						   nature_root_tri_blocked(m.verts[r0a].pos, m.verts[r1b].pos, m.verts[r1a].pos, base, d_road_base, false) {
							ok_hl = false
							break
						}
						nature_push_indexed_tri(m, hb, r0a, r0b, U, true)
						nature_push_indexed_tri(m, r0a, r0b, r1b, U, true)
						nature_push_indexed_tri(m, r0a, r1b, r1a, U, true)
					}
				}
				if !ok_hl {
					resize(&m.verts, v_snap)
					resize(&m.indices, i_snap)
					continue
				}
				for vi in int(hb) ..< int(hb) + 97 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
				}
				if acc_n < 192 {
					acc_c[acc_n] = O
					acc_r[acc_n] = L
					acc_n += 1
				}
				hi_acc += 1
			}
		}

		// 9. Pass-5 Singularity (Recipe 095): Village Courtyard Hero Maple (seed==801) talons/moss/fungi + 6 crescents of 40-pt scarlet leaf drift!
		if seed == 801 {
			s4_add_courtyard_tree_details(m, base, s, yaw, seed, trunk[:], tr_r[:])
			b_cx, b_rz, b_yaw := bridge_frame()
			d_road_base := abs(base.x - road_center_x(base.z))
			lobe5 := [5]f32{0.61, 0.84, 1.00, 0.84, 0.61}
			serr8 := [8]f32{0.29, 0.65, 0.57, 0.83, 1.00, 0.83, 0.57, 0.65}
			c_hub := Vec4{0.421, 0.064, 0.041, MAT_MATTE}
			c_rim := Vec4{0.851, 0.123, 0.047, MAT_MATTE}
			c_acc := Vec4{0.969, 0.416, 0.076, MAT_MATTE}
			for ci in 0 ..< 6 {
				a_c := yaw + f32(1.047198) * f32(ci)
				D_c := rot_y({1, 0, 0}, a_c)
				B_c := vec3_cross(D_c, U)
				for cj in 0 ..< 64 {
					hc := u32(95101 + 257 * ci + 3 * cj)
					u_c := f32(2.0) * hash_u32(hc) - f32(1.0)
					O := base + s * (D_c * (f32(1.37) + f32(0.18) * f32(ci % 3) + f32(0.24) * u_c * u_c + f32(0.16) * hash_u32(hc + 1)) + B_c * (f32(0.76) * u_c))
					L := s * (f32(0.041) + f32(0.027) * hash_u32(hc + 2))
					if abs(O.x - road_center_x(O.z)) <= f32(3.252) + f32(1.5) * L { continue }
					if dist_xz(O, OVERLOOK_POS) <= f32(4.55) + L || dist_xz(O, SPRING_POS) <= f32(2.45) + L { continue }
					if raw_terrain_height(O.x, O.z) <= f32(-0.05) { continue }
					F_c := rot_y(D_c, f32(0.63) * u_c + f32(0.21) * math.sin(f32(9.0) * u_c))
					W_c := vec3_cross(F_c, U)
					oy := rendered_terrain_height(O.x, O.z, b_cx, b_rz, b_yaw)
					O.y = oy + f32(0.006)

					v_snap := len(m.verts)
					i_snap := len(m.indices)
					lb := u32(len(m.verts))
					ok_d := nature_finite3(O)
					append(&m.verts, Vertex3D{O, {0, 0, 0}, c_hub, {0.5, 0.5}})
					for k in 0 ..< 40 {
						b_k := k / 8
						d_k := k % 8
						v_a := f32(-1.55) + f32(3.10) * f32(k) / f32(39.0)
						r_k := L * lobe5[b_k] * serr8[d_k]
						P := O + (F_c * math.cos(v_a) + W_c * math.sin(v_a)) * r_k
						if raw_terrain_height(P.x, P.z) <= f32(-0.05) { ok_d = false }
						ratio := r_k / max(L, f32(0.01))
						P.y = rendered_terrain_height(P.x, P.z, b_cx, b_rz, b_yaw) + f32(0.006) + f32(0.009) * ratio * ratio
						if !nature_finite3(P) { ok_d = false }
						rc := ((k + cj) % 7 == 0) ? c_acc : c_rim
						append(&m.verts, Vertex3D{P, {0, 0, 0}, rc, {0.5, 0.5}})
					}
					if ok_d {
						for k in 0 ..< 40 {
							kn := u32((k + 1) % 40)
							ia, ib := lb + 1 + u32(k), lb + 1 + kn
							if nature_root_tri_blocked(m.verts[lb].pos, m.verts[ia].pos, m.verts[ib].pos, base, d_road_base, false) {
								ok_d = false
								break
							}
							nature_push_indexed_tri(m, lb, ia, ib, U, true)
						}
					}
					if !ok_d {
						resize(&m.verts, v_snap)
						resize(&m.indices, i_snap)
					} else {
						for vi in int(lb) ..< int(lb) + 41 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
						}
					}
				}
			}
		}
	}
}

// Deterministic bowed 12-segment bamboo culm spine shared between dressed solid culms and cutout leaf cards!
@(private)
BAMBOO_CULMS :: 5
@(private)
BAMBOO_SEGS  :: 12

@(private)
bamboo_culm_pts :: proc(base: Vec3, scale, yaw: f32, seed: u32, ci: int) -> (pts: [BAMBOO_SEGS + 1]Vec3, base_r: f32, ang: f32) {
	s := (scale > 0.05) ? scale : 1.0
	cs := seed + u32(ci * 113)
	ang = yaw + f32(ci) * 2.399963 + (hash_u32(cs + 9) - 0.5) * 0.52
	rad := (0.09 + 0.34 * hash_u32(cs)) * s
	root := base + rot_y({rad, 0, 0}, ang)
	root.y = terrain_height(root.x, root.z) - 0.08 * s
	h := (4.1 + 2.2 * hash_u32(cs + 1)) * s
	base_r = (0.043 + 0.019 * hash_u32(cs + 2)) * s
	lean := (0.16 + 0.44 * hash_u32(cs + 3)) * s
	bow := (0.18 + 0.46 * hash_u32(cs + 4)) * s
	dir := rot_y({1, 0, 0}, ang + 0.35)
	side := Vec3{-dir.z, 0, dir.x}
	for j in 0 ..= BAMBOO_SEGS {
		t := f32(j) / f32(BAMBOO_SEGS)
		pts[j] = root + Vec3{0, h * t, 0} + dir * (lean * t + bow * t * t) + side * (0.11 * s * math.sin(t * math.PI))
	}
	return
}


// =========================================================================
// 3. WIND-SWAYING FOLIAGE, CUTOUT FOLIAGE CARDS & MULTI-SEGMENT GRASS/REEDS
// =========================================================================

// Compact scalloped Song-Dynasty jade inner cloud core tucked cleanly inside hero pine cutout cards (Pass-4 Zenith Recipe 100):
// 11 profile rings (5 intervals subdivided twice) x 64..80 angular sectors -> lush sculpted volumetric silhouette!
@(private="file")
add_pine_inner_cloud_pad :: proc(m: ^Mesh_Data, center: Vec3, radius, phase: f32, segs: int) {
	n_s := clamp(segs, 8, 96)
	r := max(radius, f32(0.08))
	// Base 6-station flattened scalloped Huangshan cloud silhouette subdivided twice -> 11 smooth rings
	base_prof := [6][2]f32{
		{0.34, -0.168},
		{0.78, -0.142},
		{1.00, -0.020},
		{0.88,  0.128},
		{0.58,  0.248},
		{0.26,  0.306},
	}
	base_cols := [6]Vec4{
		{0.032, 0.086, 0.097, MAT_MATTE},
		{0.044, 0.123, 0.112, MAT_MATTE},
		{0.065, 0.176, 0.132, MAT_MATTE},
		{0.113, 0.257, 0.155, MAT_MATTE},
		{0.169, 0.332, 0.178, MAT_MATTE},
		{0.224, 0.389, 0.198, MAT_MATTE},
	}
	base_sc := [6]f32{0.0, 1.0, 1.0, 0.0, 0.0, 0.0}

	R_N :: 11
	prof:  [R_N][2]f32
	cols:  [R_N]Vec4
	sc_wt: [R_N]f32
	for k in 0 ..< R_N {
		i0 := k / 2
		if k % 2 == 0 {
			prof[k]  = base_prof[i0]
			cols[k]  = base_cols[i0]
			sc_wt[k] = base_sc[i0]
		} else {
			prof[k]  = {0.5 * (base_prof[i0][0] + base_prof[i0 + 1][0]), 0.5 * (base_prof[i0][1] + base_prof[i0 + 1][1])}
			cols[k]  = mix_vec4(base_cols[i0], base_cols[i0 + 1], 0.5)
			cols[k].w = MAT_MATTE
			sc_wt[k] = 0.5 * (base_sc[i0] + base_sc[i0 + 1])
		}
	}

	// Hoist angular trig into fixed caches reused cleanly across all 11 rings
	ca_c:   [96]f32
	sa_c:   [96]f32
	lobe_c: [96]f32
	scal_c: [96]f32
	wav_c:  [96]f32
	for j in 0 ..< n_s {
		t := math.TAU * f32(j) / f32(n_s)
		a := t + phase
		ca_c[j]   = math.cos(a)
		sa_c[j]   = math.sin(a)
		lobe_c[j] = 1.0 + 0.105 * math.cos(4.0 * t + 0.31) + 0.055 * math.sin(7.0 * t + 0.83) + 0.024 * math.cos(11.0 * t)
		scal_c[j] = 0.018 * math.sin(5.0 * t + 0.63)
		wav_c[j]  = 0.032 * math.sin(3.0 * t + 0.4)
	}

	base_v := u32(len(m.verts))
	for k in 0 ..< R_N {
		rho := prof[k][0]
		h := prof[k][1]
		sw := sc_wt[k]
		for j in 0 ..< n_s {
			t_a := f32(math.TAU) * f32(j) / f32(n_s)
			a := t_a + phase
			scallop := sw * scal_c[j]
			r_sc := f32(1.0) + f32(0.014) * sw * math.sin(f32(13.0) * a + phase)
			p := center + Vec3{
				ca_c[j] * r * rho * lobe_c[j] * r_sc,
				r * (h + scallop + rho * wav_c[j]),
				sa_c[j] * r * rho * lobe_c[j] * r_sc * 0.86,
			}
			append(&m.verts, Vertex3D{p, {0, 0, 0}, cols[k], {0, 0}})
		}
	}
	st := u32(n_s)
	for k in 0 ..< R_N - 1 {
		r0 := base_v + u32(k) * st
		r1 := base_v + u32(k + 1) * st
		for j in 0 ..< n_s {
			jn := u32((j + 1) % n_s)
			a := r0 + u32(j)
			b := r1 + u32(j)
			c := r1 + jn
			d := r0 + jn
			append(&m.indices, a, b, c, a, c, d)
			n0 := vec3_cross(m.verts[b].pos - m.verts[a].pos, m.verts[c].pos - m.verts[a].pos)
			n1 := vec3_cross(m.verts[c].pos - m.verts[a].pos, m.verts[d].pos - m.verts[a].pos)
			m.verts[a].normal += n0 + n1
			m.verts[b].normal += n0
			m.verts[c].normal += n0 + n1
			m.verts[d].normal += n1
		}
	}
	for k in 0 ..< R_N {
		for j in 0 ..< n_s {
			vi := int(base_v) + k * n_s + j
			geom_n := nature_safe_norm(m.verts[vi].normal, nature_safe_norm(m.verts[vi].pos - center, {0, 1, 0}))
			wrap_n := canopy_wrap_normal(m.verts[vi].pos, center, r, 0.36, 0.68, 0.28)
			m.verts[vi].normal = nature_safe_norm(geom_n * 0.82 + wrap_n * 0.18, geom_n)
		}
	}
	bot_c := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0, -0.184 * r, 0}, {0, -1, 0}, cols[0], {0, 0}})
	bot_rim := u32(len(m.verts))
	for j in 0 ..< n_s {
		append(&m.verts, Vertex3D{m.verts[base_v + u32(j)].pos, {0, -1, 0}, cols[0], {0, 0}})
	}
	for j in 0 ..< n_s {
		jn := u32((j + 1) % n_s)
		append(&m.indices, bot_c, bot_rim + u32(j), bot_rim + jn)
	}
	top_c := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0, 0.326 * r, 0}, {0, 1, 0}, cols[R_N - 1], {0, 0}})
	top_rim := u32(len(m.verts))
	last_r := base_v + u32(R_N - 1) * st
	for j in 0 ..< n_s {
		append(&m.verts, Vertex3D{m.verts[last_r + u32(j)].pos, {0, 1, 0}, cols[R_N - 1], {0, 0}})
	}
	for j in 0 ..< n_s {
		jn := u32((j + 1) % n_s)
		append(&m.indices, top_c, top_rim + jn, top_rim + u32(j))
	}
}

// High-res sculpted wind-swaying jade inner cloud cores
// for all 12 iconic Huangshan Pines (synced 100% with build_foliage_cards_mesh, Recipe 100!).
build_foliage_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 200000)
	reserve(&m.indices, 1080000)

	for tr, idx in PINE_POSITIONS {
		ty := terrain_height(tr.x, tr.z)
		yaw := tr.lean > 0 ? (0.15 + hash_u32(u32(idx * 19 + 5)) * 0.95) : (math.PI - 0.15 - hash_u32(u32(idx * 23 + 3)) * 0.95)
		seed := u32(idx + 101)
		s := tr.z_scale
		p := pine_spine({tr.x, ty, tr.z}, s, yaw, seed)
		for i in 0 ..< 6 {
			q := pine_limb(p, i, s, yaw, seed)
			pad_r := (1.16 - 0.055 * f32(i)) * s
			phase := yaw + f32(i) * 2.399963
			add_pine_inner_cloud_pad(&m, q[3] + Vec3{0, 0.05 * s, 0}, pad_r * 0.56, phase, 96)
			add_pine_inner_cloud_pad(&m, q[2] + Vec3{0, 0.04 * s, 0}, pad_r * 0.36, phase + 1.17, 96)
		}
		add_pine_inner_cloud_pad(&m, p[6] + Vec3{0, 0.10 * s, 0}, 0.62 * s, yaw + 0.45, 96)
	}
	return m
}

// Unified spherical top-biased normal field for true 3D crossed-dome foliage pads.
@(private="file")
canopy_wrap_normal :: proc(pos, center: Vec3, radius, thickness, spread, wrap: f32) -> Vec3 {
	r := max(radius, f32(0.06))
	q := (pos - center) / r
	h := q.y / max(thickness, f32(0.10))
	h_soft := h / math.sqrt(1.0 + h * h)
	rad_sq := q.x * q.x + q.z * q.z
	rad_soft := 1.0 / math.sqrt(1.0 + 0.48 * rad_sq)
	return nature_safe_norm({q.x * spread * rad_soft, 1.0 + wrap * h_soft, q.z * spread * rad_soft}, {0, 1, 0})
}

// Pass-5 Singularity (Shot 04 sky-slash fix): reject any Overlook pine card/needle ray that
// intrudes within 1.18m of Shot 04 camera eye or slices nearly edge-on across Shot 04's upper sky cone!
@(private="file")
s4_overlook_cam_card_blocked :: proc(r0, r1, m0, m1, t0, t1, cam_eye: Vec3) -> bool {
	cam_fwd := nature_safe_norm(Vec3{-7.5, 1.8, 4.0} - cam_eye, {0, 0, 1})
	pts := [10]Vec3{
		r0, r1, m0, m1, t0, t1,
		(m0 + t0) * f32(0.5), (m1 + t1) * f32(0.5),
		(m0 + m1) * f32(0.5), (t0 + t1) * f32(0.5),
	}
	min_d2 := f32(1e9)
	for pt in pts {
		dv := pt - cam_eye
		d2 := mesh_dot(dv, dv)
		if d2 < min_d2 { min_d2 = d2 }
	}
	if min_d2 < f32(1.18) * f32(1.18) { return true }
	if min_d2 < f32(2.65) * f32(2.65) {
		cent := (m0 + m1 + t0 + t1) * f32(0.25)
		to_c := cent - cam_eye
		if mesh_dot(to_c, cam_fwd) > f32(0.10) {
			view_d := nature_safe_norm(to_c, cam_fwd)
			n_up := nature_safe_norm(vec3_cross(m1 - m0, t0 - m0), {0, 1, 0})
			if abs(mesh_dot(n_up, view_d)) < f32(0.28) {
				return true
			}
		}
	}
	return false
}

// True 3D volumetric crossed-dome botanical foliage pad anchored cleanly at branch forks & tips:
@(private="file")
add_volumetric_foliage_pad :: proc(
	m: ^Mesh_Data,
	pad_c, hub_origin: Vec3,
	reach, pad_r, phase: f32,
	seed: u32,
	tint_root, tint_mid, tint_tip, sun_tint: Vec4,
	outer_n, cross_n, skirt_n: int,
	is_maple: bool,
	ov_cam_guard := false,
	ov_cam_eye := Vec3{0, 0, 0},
) {
	up := Vec3{0, 1, 0}
	fol_tag := tint_mid.w
	thick: f32  = is_maple ? 0.66 : 0.46
	spread: f32 = is_maple ? 0.82 : 0.68
	wrap_v: f32 = is_maple ? 0.30 : 0.25

	pad_n :: proc(v, c: Vec3, r, th, sp, wr: f32) -> Vec3 {
		return canopy_wrap_normal(v, c, r, th, sp, wr)
	}
	ao_col :: proc(pos, hub: Vec3, reach, local_t, layer_k: f32, tint: Vec4, tag: f32) -> Vec4 {
		b := pos - hub
		rad := math.sqrt(b.x * b.x + b.z * b.z)
		rt := clamp(rad / max(reach, 0.08), f32(0.0), f32(1.0))
		rt = rt * rt * (3.0 - 2.0 * rt)
		ao := lerp_f32(0.54, 1.07, 0.48 * rt + 0.52 * local_t) * layer_k
		return {min(tint.x * ao, 1.14), min(tint.y * ao, 1.14), min(tint.z * ao, 1.08), tag}
	}

	// 1. Cupped/arched outer painted needle/leaf sprays forming rounded sunlit silhouette
	for j in 0 ..< outer_n {
		h := seed + u32(j * 37 + 11)
		ang := phase + f32(j) * (math.TAU / f32(max(outer_n, 1))) + (hash_u32(h) - 0.5) * 0.34
		d := Vec3{math.cos(ang), 0, math.sin(ang)}
		w := Vec3{-d.z, 0, d.x}
		k := 0.88 + 0.24 * hash_u32(h + 1)
		clen := pad_r * (is_maple ? 0.96 : 0.94) * k
		chw := pad_r * (0.41 + 0.12 * hash_u32(h + 2))
		roll := (hash_u32(h + 3) - 0.5) * 0.85
		edge := nature_safe_norm(w + up * roll, w) * chw
		arch := pad_r * ((is_maple ? 0.39 : 0.31) + 0.14 * hash_u32(h + 4))
		bend := w * ((hash_u32(h + 5) - 0.5) * 0.18 * pad_r)

		root_c := pad_c - d * (0.14 * pad_r) + up * (0.04 * pad_r)
		mid_c  := pad_c + d * (clen * 0.46) + bend + up * arch
		tip_c  := pad_c + d * clen + bend * 1.30 + up * (arch * 0.42 - 0.06 * pad_r)

		r0, r1 := root_c - edge * 0.50, root_c + edge * 0.50
		m0, m1 := mid_c  - edge,        mid_c  + edge
		t0, t1 := tip_c  - edge * 0.70, tip_c  + edge * 0.70
		if ov_cam_guard && s4_overlook_cam_card_blocked(r0, r1, m0, m1, t0, t1, ov_cam_eye) { continue }

		sun_v := 0.36 + 0.54 * hash_u32(h + 6)
		rc := ao_col(root_c, hub_origin, reach, 0.06, 0.94, tint_root, fol_tag)
		mc := ao_col(mid_c,  hub_origin, reach, 0.58, 1.00, mix_vec4(tint_mid, sun_tint, sun_v * 0.42), fol_tag)
		tc := ao_col(tip_c,  hub_origin, reach, 1.00, 1.04, mix_vec4(tint_tip, sun_tint, sun_v), fol_tag)
		add_nature_card_bent(
			m, r0, r1, m0, m1, t0, t1,
			pad_n(r0, pad_c, pad_r, thick, spread, wrap_v), pad_n(r1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(m0, pad_c, pad_r, thick, spread, wrap_v), pad_n(m1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(t0, pad_c, pad_r, thick, spread, wrap_v), pad_n(t1, pad_c, pad_r, thick, spread, wrap_v),
			rc, mc, tc,
		)
	}

	// 2. Steeply angled vertical-cross dome infill cards (pitch 42..70 deg) slicing through cluster heart
	for j in 0 ..< cross_n {
		h := seed + u32(j * 59 + 317)
		ang := phase + 0.54 + f32(j) * (math.TAU / f32(max(cross_n, 1))) + (hash_u32(h) - 0.5) * 0.30
		d := Vec3{math.cos(ang), 0, math.sin(ang)}
		w := Vec3{-d.z, 0, d.x}
		pitch := (42.0 + 28.0 * hash_u32(h + 1)) * (math.TAU / 360.0)
		axis := d * math.cos(pitch) + up * math.sin(pitch)
		k := 0.88 + 0.22 * hash_u32(h + 2)
		edge := w * (pad_r * (0.50 + 0.08 * hash_u32(h + 3)))

		root_c := pad_c - axis * (0.40 * pad_r) - up * (0.06 * pad_r)
		mid_c  := pad_c + up * (0.06 * pad_r) + d * (0.08 * pad_r)
		tip_c  := pad_c + axis * (0.68 * pad_r * k)

		r0, r1 := root_c - edge * 0.54, root_c + edge * 0.54
		m0, m1 := mid_c  - edge,        mid_c  + edge
		t0, t1 := tip_c  - edge * 0.72, tip_c  + edge * 0.72
		if ov_cam_guard && s4_overlook_cam_card_blocked(r0, r1, m0, m1, t0, t1, ov_cam_eye) { continue }

		sun_v := 0.28 + 0.48 * hash_u32(h + 4)
		rc := ao_col(root_c, hub_origin, reach, 0.14, 0.86, tint_root, fol_tag)
		mc := ao_col(mid_c,  hub_origin, reach, 0.56, 0.94, mix_vec4(tint_mid, sun_tint, sun_v * 0.35), fol_tag)
		tc := ao_col(tip_c,  hub_origin, reach, 0.96, 1.00, mix_vec4(tint_tip, sun_tint, sun_v * 0.85), fol_tag)
		add_nature_card_bent(
			m, r0, r1, m0, m1, t0, t1,
			pad_n(r0, pad_c, pad_r, thick, spread, wrap_v), pad_n(r1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(m0, pad_c, pad_r, thick, spread, wrap_v), pad_n(m1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(t0, pad_c, pad_r, thick, spread, wrap_v), pad_n(t1, pad_c, pad_r, thick, spread, wrap_v),
			rc, mc, tc,
		)
	}

	// 3. Softly drooping underside bough skirts cradling branch underside (lush view looking UP from road!)
	for j in 0 ..< skirt_n {
		h := seed + u32(j * 71 + 709)
		ang := phase + 1.12 + f32(j) * (math.TAU / f32(max(skirt_n, 1))) + (hash_u32(h) - 0.5) * 0.32
		d := Vec3{math.cos(ang), 0, math.sin(ang)}
		w := Vec3{-d.z, 0, d.x}
		k := 0.86 + 0.22 * hash_u32(h + 1)
		roll := (hash_u32(h + 2) - 0.5) * 1.15
		edge := nature_safe_norm(w + up * roll, w) * (pad_r * 0.45)

		root_c := pad_c - d * (0.12 * pad_r) - up * (0.04 * pad_r)
		mid_c  := pad_c + d * (0.44 * pad_r) - up * (0.14 * pad_r)
		tip_c  := pad_c + d * (0.82 * pad_r * k) - up * (0.40 * pad_r * k)

		r0, r1 := root_c - edge * 0.50, root_c + edge * 0.50
		m0, m1 := mid_c  - edge,        mid_c  + edge
		t0, t1 := tip_c  - edge * 0.68, tip_c  + edge * 0.68
		if ov_cam_guard && s4_overlook_cam_card_blocked(r0, r1, m0, m1, t0, t1, ov_cam_eye) { continue }

		rc := ao_col(root_c, hub_origin, reach, 0.05, 0.78, tint_root, fol_tag)
		mc := ao_col(mid_c,  hub_origin, reach, 0.42, 0.84, tint_mid, fol_tag)
		tc := ao_col(tip_c,  hub_origin, reach, 0.84, 0.90, mix_vec4(tint_tip, sun_tint, 0.25), fol_tag)
		add_nature_card_bent(
			m, r0, r1, m0, m1, t0, t1,
			pad_n(r0, pad_c, pad_r, thick, spread, wrap_v), pad_n(r1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(m0, pad_c, pad_r, thick, spread, wrap_v), pad_n(m1, pad_c, pad_r, thick, spread, wrap_v),
			pad_n(t0, pad_c, pad_r, thick, spread, wrap_v), pad_n(t1, pad_c, pad_r, thick, spread, wrap_v),
			rc, mc, tc,
		)
	}
}

// Delicate crossed 3x3 curved bent-card tuft pinned squarely at woody twig endpoint `tip_c` (Recipe 098).
@(private="file")
add_twig_tip_crossed_spray :: proc(
	m: ^Mesh_Data,
	tip_c, pad_c: Vec3,
	half_len, half_w, ang: f32,
	c_root, c_mid, c_tip: Vec4,
) {
	up := Vec3{0, 1, 0}
	d := Vec3{math.cos(ang), 0, math.sin(ang)}
	w := Vec3{-d.z, 0, d.x}
	L := half_len
	centers := [3]Vec3{
		tip_c,
		tip_c + d * (0.48 * L) + up * (0.08 * L),
		tip_c + d * L - up * (0.10 * L),
	}
	widths := [3]f32{0.20, 1.0, 0.68}
	cols   := [3]Vec4{c_root, c_mid, c_tip}
	uv_v   := [3]f32{0.0, 0.5, 1.0}
	uv_u   := [3]f32{0.0, 0.5, 1.0}

	for roll in ([2]f32{-0.70, 0.70}) {
		E := (w * math.cos(roll) + up * math.sin(roll)) * half_w
		exp_n := canopy_wrap_normal(centers[1], pad_c, half_len * 2.4, 0.5, 0.72, 0.28)
		gb := u32(len(m.verts))
		for j in 0 ..< 3 {
			for i in 0 ..< 3 {
				pos := (i == 1 && j == 0) ? tip_c : (centers[j] + E * (widths[j] * (2.0 * uv_u[i] - 1.0)))
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, cols[j], {uv_u[i], uv_v[j]}})
			}
		}
		for j in 0 ..< 2 {
			for i in 0 ..< 2 {
				ia := gb + u32(j * 3 + i)
				ib := ia + 1
				ic := ia + 4
				id := ia + 3
				nature_push_indexed_tri(m, ia, ib, ic, exp_n, true)
				nature_push_indexed_tri(m, ia, ic, id, exp_n, true)
			}
		}
		for vi in int(gb) ..< int(gb) + 9 {
			gn := nature_safe_norm(m.verts[vi].normal, exp_n)
			wn := canopy_wrap_normal(m.verts[vi].pos, pad_c, half_len * 2.4, 0.5, 0.72, 0.28)
			m.verts[vi].normal = (mesh_dot(gn, wn) > 0) ? nature_safe_norm(gn * 0.55 + wn * 0.45, gn) : gn
		}
	}
}

// Emit 3 layered pine needle strata as deep multi-angle 3D conical star-rosette tuft clusters (Recipes 077 + 080 + 082):
// Strictly length-clamped (<=0.42*R) with optional Shot 04 camera-near clearance guard!
@(private="file")
add_pine_needle_strata :: proc(m: ^Mesh_Data, C: Vec3, R, A: f32, rays := 5, ov_cam_guard := false, ov_cam_eye := Vec3{0, 0, 0}) {
	if !nature_finite3(C) || math.is_nan(R) || math.is_inf(R) || R <= f32(0.001) || math.is_nan(A) || math.is_inf(A) {
		return
	}
	Stratum :: struct {
		count: int,
		radial, height, length, half_w, pitch, phase_off: f32,
		c_root, c_tip: Vec4,
		invert: bool,
	}
	strata := [3]Stratum{
		{5, 0.31,  0.148, 0.34, 0.115,  0.105, 0.17, {0.88, 0.98, 0.86, FOL_PINE}, {1.19, 1.12, 0.83, FOL_PINE}, false},
		{4, 0.46,  0.074, 0.32, 0.130,  0.048, 0.81, {0.78, 0.93, 0.93, FOL_PINE}, {1.04, 1.09, 0.88, FOL_PINE}, false},
		{5, 0.36, -0.092, 0.39, 0.145, -0.083, 1.43, {0.49, 0.66, 0.81, FOL_PINE}, {0.72, 0.86, 0.96, FOL_PINE}, true},
	}
	w_prof := [4]f32{0.48, 1.00, 0.84, 0.29}
	up := Vec3{0, 1, 0}
	n_rays := clamp(rays, 3, 7)
	ray_step := f32(math.TAU) / f32(n_rays)
	max_rad := f32(0.42) * R

	for st in strata {
		for j in 0 ..< st.count {
			a := A + st.phase_off + f32(math.TAU) * f32(j) / f32(st.count)
			d := Vec3{math.cos(a), 0, math.sin(a)}
			w := Vec3{-d.z, 0, d.x}
			O := C + R * (d * st.radial + up * st.height)
			axis := nature_safe_norm(d * st.length + up * st.pitch, d)
			v := nature_safe_norm(vec3_cross(w, axis), up)
			for h in 0 ..< n_rays {
				phi := ray_step * f32(h) + f32(0.37) * f32(j) + st.phase_off
				cp, sp := math.cos(phi), math.sin(phi)
				ray := w * cp + v * sp
				tangent := w * (-sp) + v * cp
				beta := f32(0.27) + f32(0.16) * f32(h % 2) + f32(0.055) * math.sin(phi * f32(3.0))
				U_r := nature_safe_norm(axis * math.cos(beta) + ray * math.sin(beta), axis)
				ell := clamp(st.length * (f32(0.94) + f32(0.075) * cp), f32(0.24), f32(0.395))
				D := U_r * ell
				N := nature_safe_norm(vec3_cross(tangent, U_r), ray)
				if mesh_dot(N, ray) < 0 { N = -N }
				light := clamp(f32(0.50) + f32(0.38) * sp + f32(0.85) * st.height, f32(0.0), f32(1.0))
				root_c := mix_vec4({0.32, 0.53, 0.65, FOL_PINE}, st.c_root, light)
				tip_c  := mix_vec4({0.49, 0.79, 0.83, FOL_PINE}, {1.31, 1.21, 0.79, FOL_PINE}, light)
				L_p: [4]Vec3
				H_p: [4]Vec3
				col: [4]Vec4
				ray_ok := true
				for k in 0 ..< 4 {
					u := f32(k) / f32(3.0)
					P := O + R * (D * u + ray * (f32(0.008) + f32(0.036) * u * (f32(1.0) - u)))
					E := tangent * (R * st.half_w * f32(0.29) * w_prof[k])
					ql := P - E
					qr := P + E
					if dl, ok_l := s4_bounded_delta(ql - O, max_rad); ok_l { ql = O + dl }
					if dr, ok_r := s4_bounded_delta(qr - O, max_rad); ok_r { qr = O + dr }
					if !nature_finite3(ql) || !nature_finite3(qr) { ray_ok = false; break }
					if ov_cam_guard {
						dv_l := ql - ov_cam_eye
						dv_r := qr - ov_cam_eye
						if mesh_dot(dv_l, dv_l) < f32(1.18) * f32(1.18) || mesh_dot(dv_r, dv_r) < f32(1.18) * f32(1.18) {
							ray_ok = false
							break
						}
					}
					L_p[k], H_p[k] = ql, qr
					col[k] = mix_vec4(root_c, tip_c, u * u)
					col[k].w = FOL_PINE
				}
				if !ray_ok { continue }
				add_foliage_card_curved3(m, L_p[0], H_p[0], L_p[1], H_p[1], L_p[2], H_p[2], L_p[3], H_p[3], N, N, col[0], col[1], col[2], col[3])
			}
		}
	}
}

// Lush 3D volumetric Huangshan pine canopies 100% synced to pine_spine, pine_limb & Level-3 twigs!
@(private="file")
add_pine_foliage_cards :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32, is_hero := false) {
	s := (scale > 0.05) ? scale : 1.0
	p := pine_spine(base, s, yaw, seed)
	wash := foliage_wash_val(base.x, base.z, seed, -0.14)
	rays := is_hero ? 7 : 3
	is_ov_pine := abs(base.x - 8.2) < 1e-3 && abs(base.z + 19.5) < 1e-3
	ov_eye := Vec3{7.6, base.y + f32(3.2), -19.4}

	tree_tint := mix_vec4({0.90, 1.00, 1.02, FOL_PINE}, {1.05, 1.02, 0.90, FOL_PINE}, wash)
	tint_root := Vec4{tree_tint.x * 0.85, tree_tint.y * 0.93, tree_tint.z * 1.02, FOL_PINE}
	sun_gold  := Vec4{1.09, 1.05, 0.90, FOL_PINE}

	for i in 0 ..< 6 {
		limb_pts := pine_limb(p, i, s, yaw, seed)
		pad_r := (1.18 - 0.055 * f32(i)) * s
		phase := yaw + f32(i) * 2.399963
		delta := limb_pts[3] - limb_pts[0]
		reach := math.sqrt(delta.x * delta.x + delta.z * delta.z) + 0.84 * pad_r

		// Terminal 3D crossed-dome cushion + multi-ray star-rosette needle strata wrapping limb_pts[3]
		term_c := limb_pts[3] + Vec3{0, 0.06 * s, 0}
		add_volumetric_foliage_pad(
			m, term_c, limb_pts[0], reach, pad_r, phase,
			seed * 997 + u32(i * 251), tint_root, tree_tint, tree_tint, sun_gold,
			5, 3, 2, false, is_ov_pine, ov_eye,
		)
		add_pine_needle_strata(m, term_c, pad_r, phase, rays, is_ov_pine, ov_eye)

		// Mid-limb shoulder cushion + multi-ray star-rosette needle strata synced to limb_pts[2]
		sh_c := limb_pts[2] + Vec3{0, 0.05 * s, 0}
		add_volumetric_foliage_pad(
			m, sh_c, limb_pts[0], reach, pad_r * 0.66, phase + 1.17,
			seed * 997 + u32((i + 7) * 251), tint_root, tree_tint, tree_tint, sun_gold,
			3, 2, 1, false, is_ov_pine, ov_eye,
		)
		add_pine_needle_strata(m, sh_c, pad_r * 0.66, phase + 1.17, rays, is_ov_pine, ov_eye)

		// Crossed needle tuft directly enveloping Level-3 terminal twig tips
		ld := limb_pts[3] - limb_pts[0]
		lw := nature_safe_norm({-ld.z, 0, ld.x}, {1, 0, 0})
		lf := nature_safe_norm({ld.x, 0, ld.z}, {0, 0, 1})
		for side in ([2]f32{-1.0, 1.0}) {
			tip_f := limb_pts[3] + lw * (side * 0.24 * s) + lf * (0.14 * s) + Vec3{0, 0.09 * s, 0}
			if is_ov_pine {
				dv := tip_f - ov_eye
				if mesh_dot(dv, dv) < f32(1.25) * f32(1.25) { continue }
			}
			add_twig_tip_crossed_spray(m, tip_f, limb_pts[3], 0.30 * s, 0.21 * s, phase + side * 0.8, tint_root, tree_tint, sun_gold)
		}
	}

	// Lush 3D crowning dome + multi-ray star-rosette needle strata anchored over trunk apex p[6]
	crown_r := 1.12 * s
	crown_c := p[6] + Vec3{0, 0.12 * s, 0}
	add_volumetric_foliage_pad(
		m, crown_c, p[5], 1.48 * s, crown_r, yaw + 0.45,
		seed * 997 + 1601, tint_root, tree_tint, tree_tint, sun_gold,
		6, 4, 3, false, is_ov_pine, ov_eye,
	)
	add_pine_needle_strata(m, crown_c, crown_r, yaw + 0.45, rays, is_ov_pine, ov_eye)
}

// Lush 5-tone plum/ruby/vermilion/scarlet/amber autumn maple canopies (FOL_MAPLE = 0.86 -> Layer 1),
// 100% synced to maple_branch_tips, exact mid-limb curve point B, mid_tip secondary fork, Level-3 twig forks & crown apex!
@(private="file")
add_maple_foliage_cards :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32) {
	s := (scale > 0.05) ? scale : 1.0
	trunk, tips := maple_branch_tips(base, s, yaw, seed)
	tree_warmth := hash_u32(seed * 43 + 11)

	core_plum   := Vec4{0.465, 0.216, 0.268, FOL_MAPLE}
	deep_ruby   := Vec4{0.738, 0.352, 0.326, FOL_MAPLE}
	mid_verm    := Vec4{0.968, 0.568, 0.442, FOL_MAPLE}
	tip_scarlet := mix_vec4({1.075, 0.735, 0.512, FOL_MAPLE}, {1.100, 0.846, 0.574, FOL_MAPLE}, tree_warmth)
	sun_amber   := Vec4{1.135, 1.035, 0.692, FOL_MAPLE}

	for ci in 0 ..< 6 {
		orig := (ci < 3) ? trunk[2] : trunk[3]
		d := tips[ci] - orig
		side := nature_safe_norm({-d.z, 0, d.x}, {1, 0, 0})
		fwd  := nature_safe_norm({d.x, 0, d.z}, {0, 0, 1})
		sgn: f32 = (ci % 2 == 0) ? 1.0 : -1.0
		k_pt := orig + d * 0.44 + side * (sgn * 0.15 * s) + Vec3{0, 0.07 * s, 0}
		b_pt := lerp_vec3(k_pt, tips[ci], 0.58) + Vec3{0, 0.09 * s, 0}

		reach := math.sqrt(d.x * d.x + d.z * d.z) + 0.88 * s
		phase := yaw + f32(ci) * 0.83

		// Exact mid-bough secondary fork pad synced to add_maple_trunk's mid_tip!
		mid_tip := b_pt + side * (-sgn * 0.34 * s) + fwd * (0.12 * s) + Vec3{0, 0.22 * s, 0}
		add_volumetric_foliage_pad(
			m, mid_tip, orig, reach, 0.43 * s, phase + 1.73,
			seed * 107 + u32(ci * 137 + 2309), core_plum, deep_ruby, mid_verm, sun_amber,
			3, 2, 1, true,
		)

		// Terminal scarlet-amber volumetric cushion
		add_volumetric_foliage_pad(
			m, tips[ci] + Vec3{0, 0.06 * s, 0}, orig, reach, 1.08 * s, phase,
			seed * 107 + u32(ci * 137), core_plum, mid_verm, tip_scarlet, sun_amber,
			6, 4, 3, true,
		)
		// Sunlit upper amber highlight tier crowning the branch tip
		add_volumetric_foliage_pad(
			m, tips[ci] + Vec3{0, 0.28 * s, 0}, orig, reach, 0.72 * s, phase + 0.92,
			seed * 107 + u32((ci + 13) * 137), mid_verm, tip_scarlet, sun_amber, sun_amber,
			3, 2, 1, true,
		)
		// Exact mid-limb shoulder cushion anchored directly on b_pt (deep ruby shadow -> vermilion -> scarlet)
		add_volumetric_foliage_pad(
			m, b_pt + Vec3{0, 0.12 * s, 0}, orig, reach, 0.68 * s, phase + 1.05,
			seed * 107 + u32((ci + 7) * 137), core_plum, deep_ruby, tip_scarlet, sun_amber,
			3, 2, 2, true,
		)
		// Crossed sprays directly enveloping twin secondary/tertiary twig forks + fine Level-4 twigs (Recipe 082)
		for j in 0 ..< 2 {
			fsgn: f32 = (j == 0) ? -1.0 : 1.0
			f_end := tips[ci] + side * (fsgn * 0.32 * s) + fwd * (0.14 * s) + Vec3{0, (0.10 + 0.08 * f32(j)) * s, 0}
			add_twig_tip_crossed_spray(m, f_end, tips[ci], 0.32 * s, 0.23 * s, phase + fsgn * 1.1, core_plum, tip_scarlet, sun_amber)

			U := Vec3{0, 1, 0}
			for tw_i in 0 ..< 2 {
				tsgn := f32(2 * tw_i - 1)
				tw_tip := f_end + (fwd * 0.16 + side * (tsgn * 0.15) + U * 0.09) * s
				h_tw := seed + u32(ci * 131 + j * 37 + tw_i * 11)
				k_tw := 0.88 + 0.24 * hash_u32(h_tw + 1)
				B := tw_tip + (fwd * 0.059 + side * (tsgn * 0.031) + U * 0.074) * (s * k_tw)
				C := B + (fwd * 0.041 + side * (tsgn * 0.026) + U * 0.108) * (s * k_tw)
				add_twig_tip_crossed_spray(m, C, tw_tip, 0.118 * s, 0.069 * s, phase + tsgn * 0.73 + fsgn * 0.41, deep_ruby, mid_verm, (tw_i == j) ? sun_amber : tip_scarlet)

				// Pass-4 Zenith Sculpted 5-Lobed Serrated Palmate Maple Leaf Clusters (Recipe 081, 480 leaves total!)
				// Uses constant verified 100%-opaque sunlit Layer-1 texel UV {0.492, 0.865} (central lobe of Leaf #15)
				{
					lobe_M := [5]f32{0.61, 0.84, 1.00, 0.84, 0.61}
					tooth_R := [9]f32{0.31, 0.66, 0.59, 0.83, 1.00, 0.83, 0.59, 0.66, 0.31}
					c_root_p := Vec4{0.512, 0.136, 0.115, FOL_MAPLE}
					c_verm_p := Vec4{0.974, 0.309, 0.154, FOL_MAPLE}
					c_scar_p := Vec4{1.092, 0.404, 0.218, FOL_MAPLE}
					c_ambr_p := Vec4{1.141, 0.738, 0.292, FOL_MAPLE}
					c_gold_p := Vec4{1.165, 1.042, 0.578, FOL_MAPLE}
					leaf_uv := Vec2{0.492, 0.865}

					for q_f in 0 ..< 2 {
						g_f := f32(2 * q_f - 1)
						h_f := h_tw + u32(9331 + q_f * 157)
						A_f := C
						B1_f := A_f + s * (fwd * 0.053 + side * (g_f * 0.042) + U * 0.018)
						E_f := A_f + s * (fwd * (0.112 + 0.028 * hash_u32(h_f + 1)) + side * (g_f * 0.102) + U * (0.083 + 0.047 * hash_u32(h_f + 2)))
						for l_i in 0 ..< 2 {
							e_l := f32(2 * l_i - 1)
							O_l := lerp_vec3(B1_f, E_f, 0.72 + 0.28 * f32(l_i))
							az := 0.68 * g_f + 0.57 * e_l + 0.46 * (hash_u32(h_f + u32(3 + l_i)) - 0.5)
							pitch := -0.29 + 0.81 * hash_u32(h_f + u32(5 + l_i))
							D_l := nature_safe_norm(fwd * math.cos(az) + side * math.sin(az), fwd)
							X_l := nature_safe_norm(vec3_cross(U, D_l), side)
							F_l := D_l * math.cos(pitch) + U * math.sin(pitch)
							N_l := nature_safe_norm(vec3_cross(F_l, X_l), U)
							roll := 0.52 * (hash_u32(h_f + u32(7 + l_i)) - 0.5)
							W_l := X_l * math.cos(roll) + N_l * math.sin(roll)
							N_l = nature_safe_norm(vec3_cross(F_l, W_l), U)
							L_l := s * (0.119 + 0.047 * hash_u32(h_f + u32(9 + l_i)))
							hub := O_l + F_l * (0.19 * L_l)

							hot := clamp(0.28 + 0.46 * hash_u32(h_f + u32(12 + l_i)) + 0.22 * f32(l_i), f32(0.0), f32(1.0))
							edge_c := mix_vec4(c_scar_p, mix_vec4(c_ambr_p, c_gold_p, hot), hot)
							hub_c := mix_vec4(c_root_p, c_verm_p, 0.62)
							hub_c.w = FOL_MAPLE

							lb_v := u32(len(m.verts))
							append(&m.verts, Vertex3D{hub, {0, 0, 0}, hub_c, leaf_uv})
							for k in 0 ..= 40 {
								a_p := (-115.0 + 5.75 * f32(k)) * 0.01745329252
								b_i := min(k / 8, 4)
								j_i := k - 8 * b_i
								r_p := (j_i == 0 || j_i == 8) ? f32(0.245) : (lobe_M[b_i] * tooth_R[j_i])
								x_p := r_p * math.sin(a_p)
								y_p := r_p * math.cos(a_p)
								P_v := hub + L_l * (W_l * x_p + F_l * y_p + N_l * (0.105 * x_p * x_p - 0.064 * y_p * y_p + 0.021 * r_p * math.cos(5.0 * a_p)))
								rc := mix_vec4(c_verm_p, edge_c, 0.25 + 0.75 * tooth_R[j_i])
								rc.w = FOL_MAPLE
								append(&m.verts, Vertex3D{P_v, {0, 0, 0}, rc, leaf_uv})
							}
							o_idx := u32(len(m.verts))
							append(&m.verts, Vertex3D{O_l, {0, 0, 0}, c_root_p, leaf_uv})

							for k in 0 ..< 40 {
								nature_push_indexed_tri(m, lb_v, lb_v + 1 + u32(k), lb_v + 2 + u32(k), N_l, true)
							}
							nature_push_indexed_tri(m, lb_v, lb_v + 41, o_idx, N_l, true)
							nature_push_indexed_tri(m, lb_v, o_idx, lb_v + 1, N_l, true)

							for vi in int(lb_v) ..= int(o_idx) {
								vn := nature_safe_norm(m.verts[vi].normal, N_l)
								if mesh_dot(vn, N_l) <= 0 { vn = N_l }
								m.verts[vi].normal = vn
							}
						}

						// Pass-5 Singularity (Recipe 083): 48-spoke 2-ring sculpted leaf perched at ascending twig tip P2 (240 leaves!)
						{
							deg12 := [12]f32{-145, -105, -77, -53, -29, 0, 29, 53, 77, 105, 145, 180}
							rho12 := [12]f32{0.36, 0.73, 0.39, 0.91, 0.48, 1.00, 0.48, 0.91, 0.39, 0.73, 0.36, 0.23}
							sub_m := [4]f32{1.0, 0.91, 1.035, 0.90}
							stops5 := [5]Vec3{
								{0.498, 0.093, 0.082},
								{0.913, 0.182, 0.097},
								{1.108, 0.363, 0.105},
								{1.163, 0.719, 0.193},
								{1.174, 1.016, 0.469},
							}
							H0 := hash_u32(h_f + 17341)
							H1 := hash_u32(h_f + 17342)
							H2 := hash_u32(h_f + 17343)
							H3 := hash_u32(h_f + 17344)
							H4 := hash_u32(h_f + 17345)
							H5 := hash_u32(h_f + 17346)
							P1 := E_f + s * (fwd * f32(0.036) + side * (f32(0.023) * g_f) + U * f32(0.031))
							P2 := P1 + s * (fwd * f32(0.028) + side * (f32(0.038) * g_f) + U * (f32(0.052) + f32(0.019) * H0))
							az := f32(0.91) * g_f + f32(0.72) * (H1 - f32(0.5))
							pitch := f32(-0.24) + f32(0.88) * H2
							D_a := fwd * math.cos(az) + side * math.sin(az)
							R_a := fwd * (-math.sin(az)) + side * math.cos(az)
							F_a := D_a * math.cos(pitch) + U * math.sin(pitch)
							N_a := U * math.cos(pitch) - D_a * math.sin(pitch)
							L_a := s * (f32(0.087) + f32(0.041) * H3)
							curl := f32(0.11) + f32(0.13) * H4

							hb := u32(len(m.verts))
							append(&m.verts, Vertex3D{P2, {0, 0, 0}, {stops5[0].x, stops5[0].y, stops5[0].z, FOL_MAPLE}, leaf_uv})
							for r_i in 0 ..< 2 {
								rv: f32 = (r_i == 0) ? f32(0.49) : f32(1.0)
								for k in 0 ..< 48 {
									bi := k / 4
									bj := k % 4
									tk := f32(0.25) * f32(bj)
									d0 := deg12[bi]
									d1 := (bi == 11) ? f32(215.0) : deg12[bi + 1]
									ar := lerp_f32(d0, d1, tk) * f32(0.01745329252)
									rho := lerp_f32(rho12[bi], rho12[(bi + 1) % 12], tk) * sub_m[bj]
									X := rv * rho * math.sin(ar)
									Z := rv * rho * math.cos(ar)
									crown := f32(0.048) * rv * (f32(1.0) - rv) + f32(0.036) * rv * math.cos(f32(5.0) * ar)
									V := P2 + L_a * (R_a * X + F_a * Z + N_a * (crown + curl * X * X - f32(0.103) * Z * Z + f32(0.048) * X * Z))
									st_f := f32(4.0) * clamp(f32(0.08) + f32(0.46) * rv + f32(0.23) * H5 + f32(0.18) * max(Z, f32(0.0)) + f32(0.05) * N_a.y, f32(0.0), f32(1.0))
									si := min(int(st_f), 3)
									rgb := lerp_vec3(stops5[si], stops5[si + 1], st_f - f32(si))
									append(&m.verts, Vertex3D{V, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, FOL_MAPLE}, leaf_uv})
								}
							}
							for k in 0 ..< 48 {
								kn := u32((k + 1) % 48)
								r0a, r0b := hb + 1 + u32(k), hb + 1 + kn
								r1a, r1b := hb + 49 + u32(k), hb + 49 + kn
								nature_push_indexed_tri(m, hb, r0a, r0b, N_a, true)
								nature_push_indexed_tri(m, r0a, r0b, r1b, N_a, true)
								nature_push_indexed_tri(m, r0a, r1b, r1a, N_a, true)
							}
							for vi in int(hb) ..< int(hb) + 97 {
								m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, N_a)
							}
						}
					}

					// Pass-5 Singularity (Recipe 095): Village Courtyard Hero Maple (seed==801) 6 layered 40-pt crown leaves/anchor (144 leaves!)
					if seed == 801 {
						serr8 := [8]f32{0.29, 0.65, 0.57, 0.83, 1.00, 0.83, 0.57, 0.65}
						chub_c := Vec4{0.513, 0.112, 0.083, FOL_MAPLE}
						cin_c  := Vec4{0.981, 0.274, 0.104, FOL_MAPLE}
						crim_c := Vec4{1.165, 0.794, 0.364, FOL_MAPLE}
						for g in 0 ..< 6 {
							ag := phase + f32(2.399963) * f32(g)
							Fg := rot_y({1, 0, 0}, ag)
							Wg := vec3_cross(Fg, U)
							Ag := C + s * (Fg * f32(0.018) + U * (f32(0.009) * f32(g) - f32(0.022)))
							Lg := s * (f32(0.092) + f32(0.007) * f32(g))
							cb := u32(len(m.verts))
							append(&m.verts, Vertex3D{Ag, {0, 0, 0}, chub_c, leaf_uv})
							for r_i in 0 ..< 2 {
								tv: f32 = (r_i == 0) ? f32(0.46) : f32(1.0)
								rc := (r_i == 0) ? cin_c : crim_c
								for k in 0 ..< 40 {
									bk := k / 8
									dk := k % 8
									va := f32(-1.55) + f32(3.10) * f32(k) / f32(39.0)
									rk := Lg * lobe_M[bk] * serr8[dk]
									P := Ag + (Fg * math.cos(va) + Wg * math.sin(va)) * (tv * rk) + U * (Lg * (f32(0.23) * tv - f32(0.34) * tv * tv + f32(0.077) * tv * math.cos(f32(5.0) * va)))
									append(&m.verts, Vertex3D{P, {0, 0, 0}, rc, leaf_uv})
								}
							}
							for k in 0 ..< 40 {
								kn := u32((k + 1) % 40)
								r0a, r0b := cb + 1 + u32(k), cb + 1 + kn
								r1a, r1b := cb + 41 + u32(k), cb + 41 + kn
								nature_push_indexed_tri(m, cb, r0a, r0b, U, true)
								nature_push_indexed_tri(m, r0a, r0b, r1b, U, true)
								nature_push_indexed_tri(m, r0a, r1b, r1a, U, true)
							}
							for vi in int(cb) ..< int(cb) + 81 {
								m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
							}
						}
					}
				}
			}
		}
	}

	// Grand glowing crimson-gold apex dome over trunk[4] + twin crown leaders
	add_volumetric_foliage_pad(
		m, trunk[4] + Vec3{0, 0.20 * s, 0}, trunk[3], 1.58 * s, 1.32 * s, yaw + 0.35,
		seed * 107 + 971, core_plum, deep_ruby, tip_scarlet, sun_amber,
		7, 4, 3, true,
	)
	add_volumetric_foliage_pad(
		m, trunk[4] + Vec3{0, 0.48 * s, 0}, trunk[3], 1.58 * s, 0.90 * s, yaw + 0.95,
		seed * 107 + 1237, mid_verm, tip_scarlet, sun_amber, sun_amber,
		4, 3, 1, true,
	)

	// Village Square Hero Maple (seed == 801): 18 tiered autumn scarlet/amber canopy rosettes (Recipe 096)
	if seed == 801 {
		U := Vec3{0, 1, 0}
		t_rads   := [3]f32{0.49 * s, 0.58 * s, 0.45 * s}
		t_counts := [3]int{10, 12, 14}
		t_roots  := [3]Vec4{{0.435, 0.141, 0.172, FOL_MAPLE}, {0.685, 0.225, 0.182, FOL_MAPLE}, {0.886, 0.384, 0.211, FOL_MAPLE}}
		t_tips   := [3]Vec4{{0.963, 0.394, 0.286, FOL_MAPLE}, {1.103, 0.716, 0.406, FOL_MAPLE}, {1.145, 1.048, 0.678, FOL_MAPLE}}
		for ci in 0 ..< 6 {
			O := (ci < 3) ? trunk[2] : trunk[3]
			d := tips[ci] - O
			F := nature_safe_norm({d.x, 0, d.z}, {1, 0, 0})
			centers := [3]Vec3{
				O + d * 0.76 - U * (0.09 * s),
				tips[ci] + U * (0.12 * s),
				trunk[4] + F * (0.62 * s) + U * (0.40 * s),
			}
			for tier in 0 ..< 3 {
				C := centers[tier]
				rad := t_rads[tier]
				cnt := t_counts[tier]
				for j in 0 ..< cnt {
					hc := u32(138701 + ci * 911 + tier * 137 + j * 17)
					a := yaw + math.TAU * f32(j) / f32(cnt) + 0.43 * f32(tier) + 0.16 * hash_u32(hc)
					D := rot_y({1, 0, 0}, a)
					B := vec3_cross(D, U)
					L := rad * (0.78 + 0.31 * hash_u32(hc + 1))
					w := L * (0.32 + 0.10 * hash_u32(hc + 2))
					cb := u32(len(m.verts))
					for k in 0 ..= 3 {
						t := f32(k) / 3.0
						st_t := math.sin(math.PI * t)
						Q := C + D * (L * (t - 0.13)) + B * (0.09 * L * st_t) + U * (L * (0.28 * st_t + (0.11 * f32(tier) - 0.12) * t))
						hw := w * (0.52 + 0.48 * st_t)
						col := mix_vec4(t_roots[tier], t_tips[tier], t)
						col.w = FOL_MAPLE
						append(&m.verts, Vertex3D{Q - B * hw, {0, 0, 0}, col, {0.0, t}})
						append(&m.verts, Vertex3D{Q + B * hw, {0, 0, 0}, col, {1.0, t}})
					}
					for k in 0 ..< 3 {
						ia := cb + u32(k * 2)
						nature_push_indexed_tri(m, ia, ia + 1, ia + 3, U, true)
						nature_push_indexed_tri(m, ia, ia + 3, ia + 2, U, true)
					}
					for vi in int(cb) ..< int(cb) + 8 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
					}
				}
			}
		}
	}
}

// Pass-5 Singularity (Recipes 077 + 100): 5-station x 3-column cupped curved botanical card (15V / 16T)
// with gentle parabolic 3D spoon camber (eliminates flat edge-on silhouette planes) & exact uv.y flutter ramp!
@(private="file")
add_nature_card_bent :: proc(
	m: ^Mesh_Data,
	r0, r1, m0, m1, t0, t1: Vec3,
	nr0, nr1, nm0, nm1, nt0, nt1: Vec3,
	c_root, c_mid, c_tip: Vec4,
) {
	if !nature_finite3(r0) || !nature_finite3(r1) || !nature_finite3(m0) ||
	   !nature_finite3(m1) || !nature_finite3(t0) || !nature_finite3(t1) {
		return
	}
	// Quadratic Bezier interpolation through root -> mid -> tip (exact endpoints & mid-station)
	// with subtle center-column 3D spoon arch along local normal
	len_v := t0 - r0
	card_sc := math.sqrt(max(mesh_dot(len_v, len_v), f32(1e-6)))
	ts := [5]f32{0.0, 0.25, 0.50, 0.75, 1.0}
	base := u32(len(m.verts))
	for si in 0 ..< 5 {
		t := ts[si]
		om := f32(1.0) - t
		w0 := om * om
		w1 := f32(2.0) * om * t
		w2 := t * t
		// Control points adjusted so t=0.5 hits m0/m1 exactly: P1 = 2*m - 0.5*(r + t)
		c0_ctrl := m0 * f32(2.0) - (r0 + t0) * f32(0.5)
		c1_ctrl := m1 * f32(2.0) - (r1 + t1) * f32(0.5)
		pl := r0 * w0 + c0_ctrl * w1 + t0 * w2
		pr := r1 * w0 + c1_ctrl * w1 + t1 * w2
		nl := nature_safe_norm(nr0 * w0 + nm0 * w1 + nt0 * w2, nm0)
		nr := nature_safe_norm(nr1 * w0 + nm1 * w1 + nt1 * w2, nm1)
		nm := nature_safe_norm(nl + nr, nm0)
		camber := f32(0.014) * card_sc * math.sin(f32(math.PI) * t)
		pm := (pl + pr) * f32(0.5) + nm * camber
		col := (t <= f32(0.5)) ? mix_vec4(c_root, c_mid, t * f32(2.0)) : mix_vec4(c_mid, c_tip, (t - f32(0.5)) * f32(2.0))
		col.w = c_mid.w
		append(
			&m.verts,
			Vertex3D{pl, nl, col, {0.0, t}},
			Vertex3D{pm, nm, col, {0.5, t}},
			Vertex3D{pr, nr, col, {1.0, t}},
		)
	}
	for si in 0 ..< 4 {
		for ci in 0 ..< 2 {
			ia := base + u32(si * 3 + ci)
			ib := ia + 1
			ic := ia + 4
			id := ia + 3
			en := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
			nature_push_indexed_tri(m, ia, ib, ic, en)
			nature_push_indexed_tri(m, ia, ic, id, en)
		}
	}
}

// Layered feathery hanging bamboo leaf sprays (FOL_BAMBOO = 0.50 -> Layer 2!) synced to the exact
// opposing diagonal branch twigs along every dry-bank 12-segment culm + arching whip tip!
@(private="file")
add_bamboo_foliage_cards :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32) {
	s := (scale > 0.05) ? scale : 1.0
	wash := foliage_wash_val(base.x, base.z, seed, 0.06)
	up := Vec3{0, 1, 0}

	root_jade := mix_vec4({0.50, 0.60, 0.54, FOL_BAMBOO}, {0.58, 0.66, 0.54, FOL_BAMBOO}, wash)
	mid_jade  := mix_vec4({0.80, 0.91, 0.78, FOL_BAMBOO}, {0.90, 0.95, 0.78, FOL_BAMBOO}, wash)
	tip_cel   := mix_vec4({0.98, 1.06, 0.90, FOL_BAMBOO}, {1.06, 1.08, 0.88, FOL_BAMBOO}, wash)

	twig_nodes := [3]int{5, 9, 12}
	for ci in 0 ..< BAMBOO_CULMS {
		pts, _, ang := bamboo_culm_pts(base, s, yaw, seed, ci)
		if !prop_on_dry_bank(pts[0].x, pts[0].z) {
			continue // Hard dry-bank guard: never emit leaves for submerged culms!
		}
		for tier in 0 ..< 3 {
			j := twig_nodes[tier]
			hub := pts[j]
			upper := f32(tier) / 2.0
			ht_boost := 0.86 + 0.18 * upper
			rc := Vec4{root_jade.x * ht_boost, root_jade.y * ht_boost, root_jade.z * ht_boost, FOL_BAMBOO}
			mc := Vec4{mid_jade.x * ht_boost, mid_jade.y * ht_boost, mid_jade.z * ht_boost, FOL_BAMBOO}
			tc := Vec4{min(tip_cel.x * ht_boost, 1.08), min(tip_cel.y * ht_boost, 1.08), min(tip_cel.z * ht_boost, 1.02), FOL_BAMBOO}

			// Emit 3-cross feathery hanging sprays rooted directly at tp[1] of the 2 opposing diagonal twigs!
			for b in 0 ..< 2 {
				h := seed + u32(ci * 317 + tier * 71 + b * 17)
				ta := ang + 2.399963 * f32(tier) + math.PI * f32(b)
				d := Vec3{math.cos(ta), 0, math.sin(ta)}
				side := Vec3{-d.z, 0, d.x}
				tlen := s * (0.64 - 0.08 * f32(tier) - 0.06 * f32(b))
				attach := hub + d * (tlen * 0.45) + up * (tlen * 0.28) + side * (tlen * 0.05)
				flen := s * (0.78 + 0.30 * hash_u32(h + 1) - 0.14 * upper)
				mid_p := attach + d * (flen * 0.48) + up * (flen * 0.15)
				tip_p := attach + d * flen - up * (flen * (0.20 + 0.22 * hash_u32(h + 2)))
				nr := nature_safe_norm(d * 0.18 + up, up)
				nm := nature_safe_norm(d * 0.44 + up, up)
				nt := nature_safe_norm(d * 0.68 + up, up)

				rolls := [3]f32{0.44, -1.02, -0.29}
				for cross in 0 ..< 3 {
					roll := rolls[cross]
					edge := (side * math.cos(roll) + up * math.sin(roll)) * (flen * (cross == 2 ? f32(0.18) : f32(0.27)))
					add_nature_card_bent(
						m,
						attach - edge * 0.20, attach + edge * 0.20,
						mid_p  - edge,        mid_p  + edge,
						tip_p  - edge * 0.48, tip_p  + edge * 0.48,
						nr, nr, nm, nm, nt, nt,
						rc, mc, tc,
					)
				}
			}
		}
		// Graceful nodding apex leaf plume at arching whip tip beyond pts[12]
		f_dir := nature_safe_norm(pts[12] - pts[11], {0, 1, 0})
		bow_d := rot_y({1, 0, 0}, ang + 0.35)
		whip_tip := pts[12] + f_dir * (0.44 * s) + bow_d * (0.28 * s) - up * (0.20 * s)
		add_twig_tip_crossed_spray(m, whip_tip, pts[12], 0.32 * s, 0.18 * s, ang + 0.35, root_jade, mid_jade, tip_cel)
	}
}

// Shared volumetric terraced tea-bush cushions (opaque foundation + crossed upward camellia sprays).
@(private="file")
add_tea_cushions :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32, cards: bool) {
	s := (scale > 0.05) ? scale : 1.0
	up := Vec3{0, 1, 0}

	for k in 0 ..< 3 {
		h := seed * 719 + u32(k * 137)
		c := base + rot_y({(f32(k) - 1.0) * 0.46 * s, 0, (hash_u32(h) - 0.5) * 0.22 * s}, yaw)
		c.y = terrain_height(c.x, c.z)
		r := (0.48 + 0.09 * hash_u32(h + 1)) * s
		ht := (0.56 + 0.14 * hash_u32(h + 2)) * s
		if k == 1 { ht += 0.07 * s }

		if !cards {
			// Organic scalloped terraced camellia tea-shrub plucking-table mound (12 irregular fluted lobes, never smooth green eggs!)
			TEA_N :: 12
			width := [5]f32{0.68, 0.98, 1.04, 0.82, 0.38}
			level := [5]f32{-0.18, 0.30, 0.62, 0.86, 0.99}
			col := [5]Vec4{
				{0.068, 0.185, 0.082, MAT_MATTE},
				{0.098, 0.275, 0.106, MAT_MATTE},
				{0.145, 0.365, 0.132, MAT_MATTE},
				{0.205, 0.445, 0.158, MAT_MATTE},
				{0.265, 0.515, 0.185, MAT_MATTE},
			}
			base_v := u32(len(m.verts))
			for j in 0 ..< 5 {
				for i in 0 ..< TEA_N {
					a := f32(i) * (math.TAU / f32(TEA_N))
					sc_lobe := 0.90 + 0.14 * math.cos(3.0 * a + yaw) + 0.08 * math.sin(5.0 * a - f32(j)) + 0.10 * hash_u32(h + u32(i) + 8)
					w := r * width[j] * sc_lobe
					dy := (j >= 2 && j <= 3) ? (0.065 * ht * math.sin(4.0 * a + yaw)) : f32(0.0)
					p := c + rot_y({math.cos(a) * w, level[j] * ht + dy, math.sin(a) * w * 0.84}, yaw)
					if j == 0 {
						p.y = min(terrain_height(p.x, p.z) - 0.12 * s, c.y + 0.15 * ht)
					}
					append(&m.verts, Vertex3D{p, {0, 0, 0}, col[j], {0, 0}})
				}
			}
			crown_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{c + Vec3{0, ht * 1.01, 0}, up, col[4], {0, 0}})
			for j in 0 ..< 4 {
				r0 := base_v + u32(j * TEA_N)
				r1 := base_v + u32((j + 1) * TEA_N)
				for i in 0 ..< TEA_N {
					n := u32((i + 1) % TEA_N)
					ia, ib, ic, id := r1 + u32(i), r1 + n, r0 + n, r0 + u32(i)
					exp_n := nature_safe_norm((m.verts[ia].pos + m.verts[ib].pos + m.verts[ic].pos + m.verts[id].pos) * 0.25 - c, up)
					nature_push_indexed_tri(m, ia, ib, ic, exp_n, true)
					nature_push_indexed_tri(m, ia, ic, id, exp_n, true)
				}
			}
			top_r := base_v + 4 * TEA_N
			for i in 0 ..< TEA_N {
				n := u32((i + 1) % TEA_N)
				nature_push_indexed_tri(m, crown_idx, top_r + n, top_r + u32(i), up, true)
			}
			for vi in int(base_v) ..= int(crown_idx) {
				fb := (vi == int(crown_idx)) ? up : nature_safe_norm(m.verts[vi].pos - c, up)
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb)
			}
			continue
		}

		for i in 0 ..< 5 {
			q := h + u32(i * 31 + 40)
			a := yaw + f32(i) * 2.399963 + hash_u32(q) * 0.38
			d := Vec3{math.cos(a), 0, math.sin(a)}
			root := c + d * (0.44 * r) + up * (0.76 * ht)
			if i == 4 { root = c + up * (0.86 * ht) }
			for j in 0 ..< 2 {
				b := a + f32(j) * 1.570796
				e := Vec3{-math.sin(b), 0, math.cos(b)} * (0.19 * s)
				mid := root + d * (0.11 * s) + up * (0.17 * s)
				tip := root + d * (0.23 * s) + up * ((0.24 + 0.13 * hash_u32(q + 1)) * s)
				n := nature_safe_norm(up + d * 0.65, up)
				add_nature_card_bent(
					m,
					root - e * 0.42, root + e * 0.42,
					mid - e, mid + e,
					tip - e * 0.62, tip + e * 0.62,
					n, n, n, n, n, n,
					{0.52, 0.65, 0.48, FOL_BAMBOO},
					{0.82, 0.96, 0.72, FOL_BAMBOO},
					{1.02, 1.08, 0.81, FOL_BAMBOO},
				)
			}
		}
	}
}

// =========================================================================
// 3B. ALL CANOPY CUTOUT FOLIAGE CARDS MESH (EXPORTED ABI #2)
// =========================================================================
build_foliage_cards_mesh :: proc(props: []World_Prop) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 560000)
	reserve(&m.indices, 2200000)

	// 1. All 12 iconic Huangshan pine canopies (full 7-ray 3D star-rosette needle clusters!)
	for tr, idx in PINE_POSITIONS {
		ty := terrain_height(tr.x, tr.z)
		yaw := tr.lean > 0 ? (0.15 + hash_u32(u32(idx * 19 + 5)) * 0.95) : (math.PI - 0.15 - hash_u32(u32(idx * 23 + 3)) * 0.95)
		add_pine_foliage_cards(&m, {tr.x, ty, tr.z}, tr.z_scale, yaw, u32(idx + 101), true)
	}

	// 2. All 5 warm autumn crimson/amber maple accent canopies (FOL_MAPLE -> Layer 1)
	for mp, idx in MAPLE_POSITIONS {
		ty := terrain_height(mp.x, mp.z)
		add_maple_foliage_cards(&m, {mp.x, ty, mp.z}, mp.scale, mp.yaw, u32(801 + idx * 37))
	}

	// 3. All dressed world_props foliage
	tea_root  := Vec4{0.52, 0.62, 0.54, FOL_BAMBOO}
	tea_mid   := Vec4{0.82, 0.92, 0.78, FOL_BAMBOO}
	fern_r    := Vec4{0.46, 0.56, 0.48, FOL_REED}
	fern_t    := Vec4{0.92, 1.02, 0.82, FOL_REED}
	reed_r    := Vec4{0.48, 0.56, 0.52, FOL_REED}
	reed_t    := Vec4{1.02, 0.98, 0.82, FOL_REED}
	fl_ivory  := Vec4{1.04, 1.02, 0.92, FOL_WILDFLOWER}
	fl_gold   := Vec4{1.06, 0.96, 0.72, FOL_WILDFLOWER}
	fl_meadow := Vec4{0.98, 0.99, 0.88, FOL_WILDFLOWER}

	for p, idx in props {
		s := (p.scale > 0.05) ? p.scale : 1.0
		ty := terrain_height(p.x, p.z)
		base := Vec3{p.x, ty, p.z}
		seed := u32(idx * 37 + 19)

		switch p.kind {
		case "pine":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			add_pine_foliage_cards(&m, base, s, p.yaw, seed)

		case "bamboo":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			add_bamboo_foliage_cards(&m, base, s, p.yaw, seed)

		case "tea_bush":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			add_tea_cushions(&m, base, s, p.yaw, seed, true)

		case "wildflower":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			for fi in 0 ..< 7 {
				fa := p.yaw + f32(fi) * (math.TAU / 7.0) + hash_u32(seed + u32(fi)) * 0.30
				d := Vec3{math.cos(fa), 0, math.sin(fa)}
				w_dir := Vec3{-d.z, 0, d.x}
				flen := (0.48 + 0.22 * hash_u32(seed + u32(fi * 7))) * s
				fhw := 0.14 * s
				root := base + Vec3{0, -0.02, 0}
				mid := root + d * (flen * 0.55) + Vec3{0, 0.28 * s, 0}
				tip := root + d * flen + Vec3{0, 0.18 * s, 0}
				nu := nature_safe_norm({d.x * 0.25, 0.94, d.z * 0.25}, {0, 1, 0})
				add_nature_card_bent(&m, root - w_dir * (fhw * 0.4), root + w_dir * (fhw * 0.4), mid - w_dir * fhw, mid + w_dir * fhw, tip - w_dir * (fhw * 0.5), tip + w_dir * (fhw * 0.5), nu, nu, nu, nu, nu, nu, fern_r, mix_vec4(fern_r, fern_t, 0.5), fern_t)
			}
			for bi in 0 ..< 6 {
				bs := seed + u32(bi * 29)
				ba := p.yaw + hash_u32(bs) * math.TAU
				br := (0.10 + hash_u32(bs + 3) * 0.38) * s
				bh := (0.34 + hash_u32(bs + 7) * 0.24) * s
				d := Vec3{math.cos(ba), 0, math.sin(ba)}
				w_dir := Vec3{-d.z, 0, d.x}
				root := base + d * br
				root.y = terrain_height(root.x, root.z) - 0.035 * s
				mid := root + d * (0.04 * s) + Vec3{0, bh * 0.55, 0}
				tip := root + d * (0.12 * s) + Vec3{0, bh, 0}
				hw := 0.12 * s
				fcol := fl_ivory
				switch (idx + bi) % 3 {
				case 0: fcol = fl_ivory
				case 1: fcol = fl_gold
				case 2: fcol = fl_meadow
				}
				stem_c := Vec4{0.58, 0.68, 0.54, FOL_WILDFLOWER}
				mid_c := mix_vec4(stem_c, fcol, 0.55)
				add_nature_card_bent(&m, root - w_dir * (hw * 0.7), root + w_dir * (hw * 0.7), mid - w_dir * hw, mid + w_dir * hw, tip - w_dir * (hw * 0.85), tip + w_dir * (hw * 0.85), {0, 1, 0}, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}, stem_c, mid_c, fcol)
			}

		case "reeds":
			r_base := Vec3{p.x, max(ty, -0.35), p.z}
			for ri in 0 ..< 9 {
				rs := seed + u32(ri * 13)
				ang := p.yaw + hash_u32(rs) * math.TAU
				rad := hash_u32(rs + 2) * 0.42 * s
				h := (0.90 + hash_u32(rs + 5) * 0.80) * s
				lean := (0.24 + hash_u32(rs + 9) * 0.30) * s
				d := Vec3{math.cos(ang), 0, math.sin(ang)}
				w_dir := Vec3{-d.z, 0, d.x}
				root := r_base + d * rad + Vec3{0, -0.08, 0}
				mid := root + d * (lean * 0.35) + Vec3{0, h * 0.55, 0}
				tip := root + d * lean + Vec3{0, h, 0}
				hw := 0.14 * s
				nu := nature_safe_norm({d.x * 0.3, 0.94, d.z * 0.3}, {0, 1, 0})
				tc := (ri % 2 == 0) ? reed_t : Vec4{1.06, 1.00, 0.80, FOL_REED}
				add_nature_card_bent(&m, root - w_dir * hw, root + w_dir * hw, mid - w_dir * (hw * 0.88), mid + w_dir * (hw * 0.88), tip - w_dir * (hw * 0.60), tip + w_dir * (hw * 0.60), nu, nu, nu, nu, nu, nu, reed_r, mix_vec4(reed_r, tc, 0.5), tc)
			}

		case "cliff_vine":
			for vi in 0 ..< 4 {
				vs := seed + u32(vi * 23)
				off := rot_y({(f32(vi) - 1.5) * 0.42 * s, 0, (hash_u32(vs) - 0.5) * 0.22 * s}, p.yaw)
				v_top := base + off
				v_top.y = terrain_height(v_top.x, v_top.z) - 0.035 * s
				v_len := (1.85 + hash_u32(vs + 4) * 1.45) * s
				prev := v_top
				n := nature_safe_norm(rot_y({0, 0.85, 0.5}, p.yaw), {0, 1, 0})
				for seg in 0 ..< 4 {
					t := f32(seg + 1) / 4.0
					sw := math.sin(t * 4.0 + f32(vi)) * 0.14 * s
					nxt := v_top + rot_y({sw, -t * v_len, t * 0.34 * s}, p.yaw)
					side := rot_y({0.26 * s, 0, 0}, p.yaw + f32(seg) * 0.9)
					delta := nxt - prev
					root := prev - delta * 0.08
					tip := nxt + delta * 0.08
					vb := u32(len(m.verts))
					append(
						&m.verts,
						Vertex3D{root - side * 0.55, n, tea_root, {0, 0}},
						Vertex3D{root + side * 0.55, n, tea_root, {1, 0}},
						Vertex3D{tip + side,         n, tea_mid,  {1, 1}},
						Vertex3D{tip - side,         n, tea_mid,  {0, 1}},
					)
					nature_push_indexed_tri(&m, vb + 0, vb + 1, vb + 2, n)
					nature_push_indexed_tri(&m, vb + 0, vb + 2, vb + 3, n)
					prev = nxt
				}
			}
		}
	}

	// 4. Extra lush camellia tea-leaf & spring-shoot cards crowning the hidden Wild Tea Grove sanctuary
	grove_trees := [3][3]f32{
		{WILD_GROVE_MESH_POS.x + 0.2, WILD_GROVE_MESH_POS.z - 1.3, 4.1},
		{WILD_GROVE_MESH_POS.x - 1.6, WILD_GROVE_MESH_POS.z + 0.2, 3.3},
		{WILD_GROVE_MESH_POS.x + 1.7, WILD_GROVE_MESH_POS.z + 0.6, 3.7},
	}
	for gt, gi in grove_trees {
		gy := terrain_height(gt[0], gt[1])
		top_c := Vec3{gt[0], gy + gt[2], gt[1]}
		for ci in 0 ..< 20 {
			h := u32(5501 + gi * 211 + ci * 29)
			a := f32(ci) * 2.399963 + hash_u32(h) * 0.4
			rad := 0.32 + hash_u32(h + 1) * 1.18
			d := Vec3{math.cos(a), 0, math.sin(a)}
			w_dir := Vec3{-d.z, 0, d.x}
			root := top_c + d * (rad * 0.55) + Vec3{0, (hash_u32(h + 2) - 0.5) * 0.65, 0}
			mid := root + d * 0.42 + Vec3{0, 0.22, 0}
			tip := root + d * 0.82 + Vec3{0, 0.10, 0}
			hw: f32 = 0.34
			nu := nature_safe_norm({d.x * 0.35, 0.92, d.z * 0.35}, {0, 1, 0})
			add_nature_card_bent(&m, root - w_dir * (hw * 0.5), root + w_dir * (hw * 0.5), mid - w_dir * hw, mid + w_dir * hw, tip - w_dir * (hw * 0.6), tip + w_dir * (hw * 0.6), nu, nu, nu, nu, nu, nu, tea_root, tea_mid, {1.02, 1.08, 0.86, FOL_BAMBOO})
		}
	}

	return m
}

// =========================================================================
// 3C. BILLOWING WIND-CURVED MULTI-SEGMENT SILVERGRASS, MEADOW TUFTS,
//     REEDS, 5-FROND FERN ROSETTES & PALE WHITE/GOLD MOUNTAIN WILDFLOWERS
//     (foliage_pipeline pass_mode=2.0, strictly road_hits=0, water_hits=0!)
// =========================================================================
@(private="file")
in_rot_rect_xz :: proc(x, z, cx, cz, hx, hz, yaw, margin: f32) -> bool {
	p := rot_y({x - cx, 0, z - cz}, -yaw)
	return abs(p.x) < hx + margin && abs(p.z) < hz + margin
}

@(private="file")
is_grass_excluded :: proc(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw: f32) -> bool {
	// 1. Cobblestone Tea Horse Road (strictly skip abs(x - road_center_x(z)) <= 2.95)
	if abs(x - road_center_x(z)) <= 2.95 {
		return true
	}
	// 2. Bridge span & aprons
	bl := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
	if abs(bl.x) < 3.7 && abs(bl.z) < 7.6 {
		return true
	}
	// 3. Village square cobbles
	if z > 22.5 && z < 40.5 && abs(x) < 13.9 {
		return true
	}
	// 4. Scenic Overlook carved flagstones & Mountain Spring stone basin
	if dist_xz({x, 0, z}, OVERLOOK_POS) < 4.6 {
		return true
	}
	if dist_xz({x, 0, z}, SPRING_POS) < 2.3 {
		return true
	}
	// 5. Building footprints + generous porch/step margins
	if in_rot_rect_xz(x, z, 14.1, 32.5, 4.10, 3.40, -0.18, 2.0) { return true }
	if in_rot_rect_xz(x, z, -13.9, 29.5, 3.60, 3.00, 0.22, 2.0) { return true }
	if in_rot_rect_xz(x, z, -7.90, 28.16, 0.65, 1.80, 0.22, 0.9) { return true }
	if in_rot_rect_xz(x, z, 12.0, 42.0, 3.20, 2.70, -0.45, 1.8) { return true }
	if in_rot_rect_xz(x, z, -11.0, 40.5, 3.00, 2.60, 0.35, 1.8) { return true }
	if in_rot_rect_xz(x, z, 16.5, 22.0, 2.90, 2.50, -0.65, 1.8) { return true }
	if in_rot_rect_xz(x, z, -3.6, 2.3, 2.25, 1.75, 0.0, 1.2) { return true }
	if in_rot_rect_xz(x, z, 0.0, -20.5, 2.20, 2.20, 0.28, 0.8) { return true }
	if in_rot_rect_xz(x, z, gx, gz, 5.40, 1.70, gyaw, 0.6) { return true }
	if dist_xz({x, 0, z}, {-0.5, 0, 34.5}) < 2.2 { return true }
	if dist_xz({x, 0, z}, {16.4, 0, -24.0}) < 1.3 { return true }
	return false
}

@(private="file")
grass_architecture_hit :: proc(x, z, h, hw, lean, gx, gz, gyaw: f32) -> bool {
	r := abs(hw) + abs(lean * h) + 0.05
	p := Vec3{x, 0, z}
	if dist_xz(p, OVERLOOK_POS) <= 4.60 + r { return true }
	if dist_xz(p, SPRING_POS) <= 2.30 + r { return true }
	if in_rot_rect_xz(x, z, -13.9, 29.5, 3.60, 3.00, 0.22, 2.00 + r) { return true }
	if in_rot_rect_xz(x, z, -7.90, 28.16, 0.65, 1.80, 0.22, 0.90 + r) { return true }
	if in_rot_rect_xz(x, z, gx, gz, 5.40, 1.70, gyaw, 0.60 + r) { return true }
	return false
}

// Pass-5 Singularity (Recipes 077 + 100): Silky 6-segment (7-station) wind-curved arched foliage card
// (14V / 12T, uv.y = 0 -> 0.17 -> 0.34 -> 0.51 -> 0.68 -> 0.84 -> 1.0) with subtle midrib curvature & aspect checks!
@(private="file")
add_foliage_card_curved3 :: proc(
	m: ^Mesh_Data,
	r0, r1, a0, a1, b0, b1, t0, t1: Vec3,
	n0, n1: Vec3,
	c0, c1, c2, c3: Vec4,
) {
	if !nature_finite3(r0) || !nature_finite3(r1) || !nature_finite3(a0) || !nature_finite3(a1) ||
	   !nature_finite3(b0) || !nature_finite3(b1) || !nature_finite3(t0) || !nature_finite3(t1) {
		return
	}
	eval_p :: #force_inline proc(p0, p1, p2, p3: Vec3, u: f32) -> Vec3 {
		if u <= f32(0.34) {
			return lerp_vec3(p0, p1, u / f32(0.34))
		} else if u <= f32(0.68) {
			return lerp_vec3(p1, p2, (u - f32(0.34)) / f32(0.34))
		}
		return lerp_vec3(p2, p3, (u - f32(0.68)) / f32(0.32))
	}
	eval_c :: #force_inline proc(c0, c1, c2, c3: Vec4, u: f32) -> Vec4 {
		res: Vec4
		if u <= f32(0.34) {
			res = mix_vec4(c0, c1, u / f32(0.34))
		} else if u <= f32(0.68) {
			res = mix_vec4(c1, c2, (u - f32(0.34)) / f32(0.34))
		} else {
			res = mix_vec4(c2, c3, (u - f32(0.68)) / f32(0.32))
		}
		res.w = c0.w
		return res
	}
	us := [7]f32{0.00, 0.17, 0.34, 0.51, 0.68, 0.84, 1.00}
	n_avg := nature_safe_norm(n0 + n1, {0, 1, 0})
	base := u32(len(m.verts))
	for i in 0 ..< 7 {
		u := us[i]
		lift := n_avg * (f32(0.0025) * math.sin(f32(math.PI) * u))
		pl := eval_p(r0, a0, b0, t0, u) + lift
		pr := eval_p(r1, a1, b1, t1, u) + lift
		col := eval_c(c0, c1, c2, c3, u)
		append(&m.verts, Vertex3D{pl, n0, col, {0.0, u}}, Vertex3D{pr, n1, col, {1.0, u}})
	}
	for i in 0 ..< 6 {
		ia := base + u32(i * 2)
		nature_push_indexed_tri(m, ia, ia + 1, ia + 3, n_avg)
		nature_push_indexed_tri(m, ia, ia + 3, ia + 2, n_avg)
	}
}

build_grass_and_reeds_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	// Multi-segment 7-station wind-curved crossed tufts + Recipe 091 + Recipe 094 + Recipe 080 hillside flora
	reserve(&m.verts, 420000)
	reserve(&m.indices, 1380000)

	b_cx, b_rz, b_yaw := bridge_frame()
	gz := NORTHERN_PASS_POS.z
	gx := road_center_x(gz)
	gyaw := math.atan2(road_center_x(gz + 0.5) - road_center_x(gz - 0.5), 1.0)

	// Emit 4 crossed 7-station wind-curved multi-blade grass/reed tufts (with Recipe 077 length/bend clamping!)
	emit_curved_tuft :: proc(
		m: ^Mesh_Data,
		root, soft_n: Vec3,
		base_yaw, h_in, hw_in, lean_in: f32,
		root_c, mid_c, tip_c: Vec4,
	) {
		up := Vec3{0, 1, 0}
		h := clamp(h_in, f32(0.25), f32(1.58))
		hw := clamp(hw_in, f32(0.16), f32(0.34))
		lean := clamp(lean_in, f32(0.15), f32(0.48))
		wind_d := Vec3{0.84, 0, 0.54} * (lean * h)
		foot := root - up * f32(0.032)
		c1 := mix_vec4(root_c, mid_c, 0.55)
		c2 := mix_vec4(mid_c, tip_c, 0.55)

		h_scales := [4]f32{0.94, 0.83, 0.71, 1.00}
		for k in 0 ..< 4 {
			ang := base_yaw + f32(k) * f32(0.78539816)
			s := Vec3{math.cos(ang), 0, math.sin(ang)}
			d := Vec3{-s.z, 0, s.x}
			plume := (k == 3) && (h >= f32(0.48))
			H := h * h_scales[k]
			w := s * (hw * (plume ? f32(0.32) : f32(0.78)))
			raw_bend := wind_d * f32(0.86) + d * (hw * f32(0.12))
			bend, ok_b := s4_bounded_delta(raw_bend, f32(0.48) * H)
			if !ok_b { bend = {0, 0, 0} }
			a := foot + up * (H * f32(0.36)) + bend * f32(0.12)
			b := foot + up * (H * f32(0.72)) + bend * f32(0.48)
			t := foot + up * (H * f32(0.99)) + bend
			n := nature_safe_norm(soft_n + d * f32(0.13), up)
			l := nature_safe_norm(n - s * f32(0.28), up)
			r := nature_safe_norm(n + s * f32(0.28), up)
			q := plume ? mix_vec4(mid_c, tip_c, 0.88) : c2
			add_foliage_card_curved3(
				m,
				foot - w * f32(0.42), foot + w * f32(0.42),
				a    - w * f32(0.91), a    + w * f32(0.91),
				b    - w,             b    + w,
				t    - w * f32(0.46), t    + w * f32(0.46),
				l, r,
				root_c, c1, q, tip_c,
			)
		}
	}

	// --- 1. Billowing Multi-Segment Mountain Meadows & Plumed Golden Silvergrass (3,550 crossed tufts = 56.8k verts) ---
	meadow_tufts := 0
	for cand in 0 ..< 16500 {
		if meadow_tufts >= 3550 { break }
		k := u32(cand) * 2654435761 + 1013904223
		x := lerp_f32(-28.0, 30.0, hash_u32(k))
		z := lerp_f32(-44.0, 46.0, hash_u32(k + 1))

		if is_grass_excluded(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
			continue
		}
		h_raw := raw_terrain_height(x, z)
		if h_raw <= -0.06 {
			continue
		}
		tn := terrain_normal(x, z)
		if tn.y < 0.72 {
			continue
		}
		clump := 0.60 + 0.22 * math.sin(x * 0.42 + z * 0.27) + 0.18 * math.cos(z * 0.51 - x * 0.19)
		if hash_u32(k + 2) > clump {
			continue
		}

		wash := foliage_wash_val(x, z, k, 0.08)
		soft_n := nature_safe_norm(lerp_vec3(tn, {0, 1, 0}, 0.74), {0, 1, 0})
		v := hash_u32(k + 3)

		is_silver := wash > 0.65
		h := is_silver ? (0.48 + v * 0.36) : (0.25 + v * 0.27)
		hw := is_silver ? (0.20 + hash_u32(k + 4) * 0.14) : (0.16 + hash_u32(k + 4) * 0.12)
		lean := is_silver ? (0.26 + hash_u32(k + 5) * 0.22) : (0.15 + hash_u32(k + 5) * 0.18)
		if grass_architecture_hit(x, z, h, hw, lean, gx, gz, gyaw) {
			continue
		}

		meadow_tufts += 1
		root_c := is_silver ? Vec4{0.56, 0.59, 0.52, FOL_GRASS} : mix_vec4({0.52, 0.58, 0.52, FOL_GRASS}, {0.58, 0.62, 0.52, FOL_GRASS}, wash)
		mid_c  := is_silver ? Vec4{0.92, 0.88, 0.72, FOL_GRASS} : mix_vec4({0.78, 0.84, 0.74, FOL_GRASS}, {0.88, 0.88, 0.74, FOL_GRASS}, wash)
		tip_c  := is_silver ? Vec4{1.08, 1.04, 0.86, FOL_GRASS} : mix_vec4({0.96, 0.98, 0.84, FOL_GRASS}, {1.06, 1.02, 0.84, FOL_GRASS}, wash)

		base_yaw := hash_u32(k + 6) * math.TAU
		emit_curved_tuft(&m, {x, h_raw, z}, soft_n, base_yaw, h, hw, lean, root_c, mid_c, tip_c)
	}

	// --- 2. Graceful Wind-Curved Riverside Reeds & Bank Sedges (520 clusters = 8.3k verts, strictly above waterline!) ---
	reed_clusters := 0
	for cand in 0 ..< 5000 {
		if reed_clusters >= 520 { break }
		k := u32(cand) * 1597334677 + 55213
		x := lerp_f32(-19.5, 34.0, hash_u32(k))
		side: f32 = (cand % 2 == 0) ? 1.0 : -1.0
		zc := river_center_z(x)
		z := zc + side * lerp_f32(2.8, 8.2, hash_u32(k + 1))

		if is_grass_excluded(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
			continue
		}
		h_raw := raw_terrain_height(x, z)
		if h_raw <= -0.06 || h_raw > 1.55 {
			continue
		}
		tn := terrain_normal(x, z)
		if tn.y < 0.68 {
			continue
		}

		v := hash_u32(k + 2)
		h := 0.84 + v * 0.74
		hw := 0.20 + hash_u32(k + 3) * 0.14
		lean := 0.24 + hash_u32(k + 4) * 0.20
		if grass_architecture_hit(x, z, h, hw, lean, gx, gz, gyaw) {
			continue
		}

		reed_clusters += 1
		soft_n := nature_safe_norm(lerp_vec3(tn, {0, 1, 0}, 0.74), {0, 1, 0})
		root_c := Vec4{0.46, 0.56, 0.52, FOL_REED}
		mid_c  := Vec4{0.78, 0.86, 0.74, FOL_REED}
		tip_c  := (reed_clusters % 3 == 0) ? Vec4{1.08, 1.02, 0.82, FOL_REED} : Vec4{0.96, 1.00, 0.84, FOL_REED}
		emit_curved_tuft(&m, {x, h_raw, z}, soft_n, hash_u32(k + 5) * math.TAU, h, hw, lean, root_c, mid_c, tip_c)
	}

	// --- 3. Road-Verge & Damp Cliff-Shoulder 5-Frond Mossy Fern Rosettes (360 rosettes x 5 fronds = 10.8k verts) ---
	fern_clusters := 0
	for cand in 0 ..< 3800 {
		if fern_clusters >= 360 { break }
		k := u32(cand) * 2246822519 + 9187
		z := lerp_f32(-39.0, 22.0, hash_u32(k))
		side: f32 = (cand % 2 == 0) ? 1.0 : -1.0
		x := road_center_x(z) + side * lerp_f32(3.10, 5.55, hash_u32(k + 1))

		if is_grass_excluded(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
			continue
		}
		h_raw := raw_terrain_height(x, z)
		if h_raw <= -0.06 {
			continue
		}
		tn := terrain_normal(x, z)
		if tn.y < 0.70 {
			continue
		}

		fern_clusters += 1
		soft_n := nature_safe_norm(lerp_vec3(tn, {0, 1, 0}, 0.74), {0, 1, 0})
		root_c := Vec4{0.44, 0.55, 0.48, FOL_REED}
		mid_c  := Vec4{0.75, 0.86, 0.70, FOL_REED}
		tip_c  := Vec4{0.94, 1.04, 0.82, FOL_REED}
		base_yaw := hash_u32(k + 2) * math.TAU
		for fi in 0 ..< 5 {
			fk := k + u32(fi * 37 + 5)
			ang := base_yaw + f32(fi) * (math.TAU / 5.0) + (hash_u32(fk) - 0.5) * 0.34
			d := Vec3{math.cos(ang), 0, math.sin(ang)}
			w := Vec3{-d.z, 0, d.x}
			fh := 0.28 + hash_u32(fk + 1) * 0.22
			fw := 0.14 + hash_u32(fk + 2) * 0.06
			lean := 0.56 + hash_u32(fk + 3) * 0.30
			foot := Vec3{x, h_raw - 0.02, z}
			mid := foot + Vec3{0, fh * 0.58, 0} + d * (lean * fh * 0.44)
			tip := foot + Vec3{0, fh * 0.72, 0} + d * (lean * fh)
			add_nature_card_bent(&m, foot - w * (fw * 0.42), foot + w * (fw * 0.42), mid - w * fw, mid + w * fw, tip - w * (fw * 0.52), tip + w * (fw * 0.52), soft_n, soft_n, soft_n, soft_n, soft_n, soft_n, root_c, mid_c, tip_c)
		}
	}

	// --- 4. Scattered Pale White, Cream & Sunlit Gold Mountain Wildflowers (420 pockets x 3 bent sprigs = 7.6k verts) ---
	fl_clusters := 0
	for cand in 0 ..< 4400 {
		if fl_clusters >= 420 { break }
		k := u32(cand) * 3266489917 + 74207
		x := lerp_f32(-22.0, 24.0, hash_u32(k))
		z := lerp_f32(-38.0, 42.0, hash_u32(k + 1))

		if is_grass_excluded(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
			continue
		}
		h_raw := raw_terrain_height(x, z)
		if h_raw <= -0.06 {
			continue
		}
		tn := terrain_normal(x, z)
		if tn.y < 0.76 {
			continue
		}

		fl_clusters += 1
		soft_n := nature_safe_norm(lerp_vec3(tn, {0, 1, 0}, 0.74), {0, 1, 0})
		stem_c := Vec4{0.56, 0.67, 0.52, FOL_WILDFLOWER}
		tip_c: Vec4
		switch fl_clusters % 4 {
		case 0: tip_c = {1.06, 0.96, 0.70, FOL_WILDFLOWER} // sunlit golden osmanthus
		case 1: tip_c = {1.05, 1.03, 0.93, FOL_WILDFLOWER} // luminous pale white mountain jasmine
		case 2: tip_c = {0.98, 1.00, 0.88, FOL_WILDFLOWER} // delicate meadow cream bloom
		case 3: tip_c = {0.91, 0.83, 1.08, FOL_WILDFLOWER} // pale lavender-blush mountain iris
		}
		mid_c := mix_vec4(stem_c, tip_c, 0.55)
		for fi in 0 ..< 5 {
			fk := k + u32(fi * 43 + 13)
			ang := hash_u32(k + 7) * math.TAU + f32(fi) * 2.3999632
			rad := 0.07 + 0.068 * f32(fi)
			bx := x + math.cos(ang) * rad
			bz := z + math.sin(ang) * rad
			if is_grass_excluded(bx, bz, b_cx, b_rz, b_yaw, gx, gz, gyaw) { continue }
			bh_raw := raw_terrain_height(bx, bz)
			if bh_raw <= 0.08 || abs(bx - road_center_x(bz)) <= 3.45 || grass_architecture_hit(bx, bz, 0.52, 0.25, 0.20, gx, gz, gyaw) { continue }
			d := Vec3{math.cos(ang), 0, math.sin(ang)}
			w := Vec3{-d.z, 0, d.x}
			bh := 0.28 + hash_u32(fk + 2) * 0.24
			hw := 0.13 + hash_u32(fk + 3) * 0.055
			foot := Vec3{bx, bh_raw - 0.02, bz}
			a := foot + Vec3{0, bh * 0.36, 0} + d * (bh * 0.015)
			b := foot + Vec3{0, bh * 0.72, 0} + d * (bh * 0.055)
			t := foot + Vec3{0, bh, 0} + d * (bh * 0.11)
			nl := nature_safe_norm(soft_n - w * 0.21, {0, 1, 0})
			nr := nature_safe_norm(soft_n + w * 0.21, {0, 1, 0})
			add_foliage_card_curved3(
				&m,
				foot - w * (hw * 0.31), foot + w * (hw * 0.31),
				a    - w * (hw * 0.58), a    + w * (hw * 0.58),
				b    - w * hw,          b    + w * hw,
				t    - w * (hw * 0.74), t    + w * (hw * 0.74),
				nl, nr,
				stem_c, mid_c, mix_vec4(mid_c, tip_c, 0.72), tip_c,
			)
		}
	}

	// --- 5. Hero Botanical Meadow Accent Flora (Recipe 091 + Shot 02 hairline-strand fix!):
	//        32 Plumed Golden Miscanthus Silvergrass, 32 White Mountain Anemones, 32 Golden Buttercups
	//        & 32 Three-Stem Blue-Violet Sichuan Iris Colonies using verified opaque Layer-3 UVs! ---
	{
		U := Vec3{0, 1, 0}
		D_ang :: proc(a: f32) -> Vec3 { return {math.cos(a), 0, math.sin(a)} }
		W_ang :: proc(a: f32) -> Vec3 { return {-math.sin(a), 0, math.cos(a)} }
		blade_uv91 :: #force_inline proc(t: f32) -> Vec2 {
			return {(f32(256.0) + f32(12.0) * t * t) / f32(512.0), f32(0.543) * t}
		}
		petal_uv91 :: Vec2{0.419, 0.543}

		pt_ok :: proc(px, pz, b_cx, b_rz, b_yaw, gx, gz, gyaw: f32) -> bool {
			if is_grass_excluded(px, pz, b_cx, b_rz, b_yaw, gx, gz, gyaw) { return false }
			if abs(px - road_center_x(pz)) <= 3.65 { return false }
			if abs(pz - river_center_z(px)) <= 5.10 { return false }
			if raw_terrain_height(px, pz) <= 0.12 { return false }
			if rendered_terrain_height(px, pz, b_cx, b_rz, b_yaw) <= 0.12 { return false }
			if grass_architecture_hit(px, pz, 1.1, 0.26, 0.24, gx, gz, gyaw) { return false }
			return true
		}

		for species in 0 ..< 4 {
			accepted := 0
			for cand in 0 ..< 2400 {
				if accepted >= 32 { break }
				k := u32(cand) * 747796405 + u32(species) * 2891336453 + 91091
				x0 := lerp_f32(-18.0, 30.0, hash_u32(k))
				side: f32 = (cand % 2 == 0) ? 1.0 : -1.0
				z0 := river_center_z(x0) + side * lerp_f32(5.8, 9.2, hash_u32(k + 1))
				A := math.TAU * hash_u32(k + 2)

				n_stems := (species == 3) ? 3 : 1
				roots: [3]Vec3
				roots_ok := true
				for sj in 0 ..< n_stems {
					off := (species == 3) ? (D_ang(A + 2.0943951 * f32(sj)) * 0.145) : Vec3{0, 0, 0}
					rx, rz := x0 + off.x, z0 + off.z
					if raw_terrain_height(rx, rz) <= 0.18 || terrain_normal(rx, rz).y < 0.84 || !pt_ok(rx, rz, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
						roots_ok = false
						break
					}
					roots[sj] = {rx, rendered_terrain_height(rx, rz, b_cx, b_rz, b_yaw) - 0.024, rz}
				}
				if !roots_ok { continue }

				v_snap := len(m.verts)
				i_snap := len(m.indices)

				if species == 0 {
					// Plumed golden-tipped Miscanthus silvergrass stalk + 12 alternating silky racemes (opaque UVs -> zero 1-px dark wires!)
					h := 0.84 + 0.24 * hash_u32(k + 3)
					da := D_ang(A)
					wa := W_ang(A)
					exp_st := nature_safe_norm(vec3_cross(wa, U), da)
					eval_c :: proc(R, U, da: Vec3, h, t: f32) -> Vec3 {
						return R + U * (h * (1.22 * t - 0.32 * t * t)) + da * (0.27 * t * t)
					}
					cb := u32(len(m.verts))
					for i in 0 ..= 8 {
						t := f32(i) / 8.0
						C := eval_c(roots[0], U, da, h, t)
						hw := f32(0.014) - f32(0.005) * t
						rgb := lerp_vec3({0.39, 0.51, 0.27}, {0.86, 0.77, 0.43}, t)
						col := Vec4{rgb.x, rgb.y, rgb.z, FOL_GRASS}
						uv := blade_uv91(min(t / f32(0.66), f32(1.0)))
						append(&m.verts, Vertex3D{C - wa * hw, {0, 0, 0}, col, uv})
						append(&m.verts, Vertex3D{C + wa * hw, {0, 0, 0}, col, uv})
					}
					for i in 0 ..< 8 {
						ia := cb + u32(i * 2)
						nature_push_indexed_tri(&m, ia, ia + 1, ia + 3, exp_st, true)
						nature_push_indexed_tri(&m, ia, ia + 3, ia + 2, exp_st, true)
					}
					for vi in int(cb) ..< int(cb) + 18 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, exp_st)
					}

					r_u  := [3]f32{0.0, 0.52, 1.0}
					r_hw := [3]f32{0.004, 0.014, 0.003}
					r_c  := [3]Vec4{{0.76, 0.66, 0.37, FOL_GRASS}, {1.02, 0.91, 0.62, FOL_GRASS}, {1.10, 1.01, 0.78, FOL_GRASS}}
					for rj in 0 ..< 12 {
						q := f32(rj) / 11.0
						t_att := 0.62 + 0.35 * q
						s_sgn: f32 = (rj % 2 == 0) ? 1.0 : -1.0
						B := eval_c(roots[0], U, da, h, t_att)
						L := 0.125 - 0.057 * q
						wr := W_ang(A + s_sgn * 0.41)
						rb := u32(len(m.verts))
						for ri in 0 ..< 3 {
							u := r_u[ri]
							P := B + (da * (0.58 * u) + wa * (s_sgn * 0.54 * u) + U * (1.35 * u - 0.66 * u * u)) * L
							append(&m.verts, Vertex3D{P - wr * r_hw[ri], {0, 0, 0}, r_c[ri], petal_uv91})
							append(&m.verts, Vertex3D{P + wr * r_hw[ri], {0, 0, 0}, r_c[ri], petal_uv91})
						}
						for ri in 0 ..< 2 {
							ia := rb + u32(ri * 2)
							nature_push_indexed_tri(&m, ia, ia + 1, ia + 3, U, true)
							nature_push_indexed_tri(&m, ia, ia + 3, ia + 2, U, true)
						}
						for vi in int(rb) ..< int(rb) + 6 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
						}
					}
				} else {
					// Mountain Anemone (species==1), Golden Buttercup (species==2), or 3-Stem Sichuan Iris (species==3)
					base_hs := [3]f32{0.34, 0.29, 0.49}
					pet_n := (species == 1) ? 4 : ((species == 2) ? 5 : 6)

					for sj in 0 ..< n_stems {
						R_st := roots[sj]
						h := base_hs[species - 1] + 0.085 * hash_u32(k + u32(4 + sj))
						a := A + 2.0943951 * f32(sj)
						da := D_ang(a)
						wa := W_ang(a)
						exp_st := nature_safe_norm(vec3_cross(wa, U), da)

						sb := u32(len(m.verts))
						B_hub: Vec3
						for i in 0 ..= 3 {
							t := f32(i) / 3.0
							S := R_st + U * (h * t) + da * (0.052 * t * t)
							if i == 3 { B_hub = S }
							hw := f32(0.008) - f32(0.0025) * t
							rgb := lerp_vec3({0.32, 0.48, 0.24}, {0.58, 0.69, 0.36}, t)
							col := Vec4{rgb.x, rgb.y, rgb.z, FOL_WILDFLOWER}
							uv := blade_uv91(t)
							append(&m.verts, Vertex3D{S - wa * hw, {0, 0, 0}, col, uv})
							append(&m.verts, Vertex3D{S + wa * hw, {0, 0, 0}, col, uv})
						}
						for i in 0 ..< 3 {
							ia := sb + u32(i * 2)
							nature_push_indexed_tri(&m, ia, ia + 1, ia + 3, exp_st, true)
							nature_push_indexed_tri(&m, ia, ia + 3, ia + 2, exp_st, true)
						}
						for vi in int(sb) ..< int(sb) + 8 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, exp_st)
						}

						for pi in 0 ..< pet_n {
							b_ang := a + math.TAU * f32(pi) / f32(pet_n)
							db := D_ang(b_ang)
							wb := W_ang(b_ang)
							rad_s, rise_s, hw_s: [4]f32
							c_r, c_m, c_t: Vec4
							if species == 1 {
								rad_s  = {0.006, 0.027, 0.050, 0.061}
								rise_s = {0.000, 0.009, 0.013, 0.009}
								hw_s   = {0.004, 0.021, 0.025, 0.008}
								c_r = {0.88, 0.84, 0.66, FOL_WILDFLOWER}
								c_m = {1.06, 1.04, 0.97, FOL_WILDFLOWER}
								c_t = {0.97, 1.00, 1.04, FOL_WILDFLOWER}
							} else if species == 2 {
								rad_s  = {0.005, 0.019, 0.034, 0.042}
								rise_s = {0.000, 0.005, 0.016, 0.023}
								hw_s   = {0.003, 0.013, 0.017, 0.006}
								c_r = {0.87, 0.43, 0.08, FOL_WILDFLOWER}
								c_m = {1.10, 0.78, 0.15, FOL_WILDFLOWER}
								c_t = {1.08, 0.94, 0.43, FOL_WILDFLOWER}
							} else {
								if pi % 2 == 0 {
									rad_s  = {0.006, 0.031, 0.058, 0.074}
									rise_s = {0.000, 0.017, 0.003, -0.026}
									hw_s   = {0.004, 0.017, 0.022, 0.007}
								} else {
									rad_s  = {0.005, 0.016, 0.025, 0.029}
									rise_s = {0.000, 0.025, 0.053, 0.068}
									hw_s   = {0.003, 0.013, 0.016, 0.005}
								}
								c_r = {0.96, 0.80, 0.39, FOL_WILDFLOWER}
								c_m = {0.49, 0.48, 0.87, FOL_WILDFLOWER}
								c_t = {0.77, 0.74, 1.06, FOL_WILDFLOWER}
							}
							p_cols := [4]Vec4{c_r, c_m, c_m, c_t}
							pb := u32(len(m.verts))
							for ki in 0 ..< 4 {
								C := B_hub + db * rad_s[ki] + U * rise_s[ki]
								append(&m.verts, Vertex3D{C - wb * hw_s[ki], {0, 0, 0}, p_cols[ki], petal_uv91})
								append(&m.verts, Vertex3D{C + wb * hw_s[ki], {0, 0, 0}, p_cols[ki], petal_uv91})
							}
							for ki in 0 ..< 3 {
								ia := pb + u32(ki * 2)
								nature_push_indexed_tri(&m, ia, ia + 1, ia + 3, U, true)
								nature_push_indexed_tri(&m, ia, ia + 3, ia + 2, U, true)
							}
							for vi in int(pb) ..< int(pb) + 8 {
								m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
							}
						}

						// Golden blossom center hub (8-ring upward fan)
						hub_col := Vec4{1.08, 0.70, 0.16, FOL_WILDFLOWER}
						hb := u32(len(m.verts))
						append(&m.verts, Vertex3D{B_hub + U * 0.012, {0, 0, 0}, hub_col, petal_uv91})
						for hi in 0 ..< 8 {
							ha := math.TAU * f32(hi) / 8.0
							append(&m.verts, Vertex3D{B_hub + Vec3{0.011 * math.cos(ha), 0.005, 0.011 * math.sin(ha)}, {0, 0, 0}, hub_col, petal_uv91})
						}
						for hi in 0 ..< 8 {
							hn := u32((hi + 1) % 8)
							nature_push_indexed_tri(&m, hb, hb + 1 + hn, hb + 1 + u32(hi), U, true)
						}
						for vi in int(hb) ..< int(hb) + 9 {
							m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
						}
					}
				}

				// Preflight every generated vertex, triangle centroid & edge midpoint identically!
				cand_ok := true
				for vi := v_snap; vi < len(m.verts); vi += 1 {
					vp := m.verts[vi].pos
					if !nature_finite3(vp) || !pt_ok(vp.x, vp.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
						cand_ok = false
						break
					}
				}
				if cand_ok {
					for ii := i_snap; ii + 2 < len(m.indices); ii += 3 {
						pa := m.verts[m.indices[ii]].pos
						pb := m.verts[m.indices[ii + 1]].pos
						pc := m.verts[m.indices[ii + 2]].pos
						cent := (pa + pb + pc) / 3.0
						m01 := (pa + pb) * 0.5
						m12 := (pb + pc) * 0.5
						m20 := (pc + pa) * 0.5
						if !pt_ok(cent.x, cent.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) ||
						   !pt_ok(m01.x, m01.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) ||
						   !pt_ok(m12.x, m12.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) ||
						   !pt_ok(m20.x, m20.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
							cand_ok = false
							break
						}
					}
				}
				if !cand_ok {
					resize(&m.verts, v_snap)
					resize(&m.indices, i_snap)
					continue
				}
				accepted += 1
			}
		}
	}

	// --- 6. Pass-4 Zenith Dry-Bank Meadow Colonies (Recipe 094): 96 lush multi-species colonies ---
	// Each colony: 6 arched grass blades + 1 plumed Miscanthus culm w/ 12 curled feathers + 2 wildflower stems
	// crowned with 5-petal white mountain anemones & golden buttercups + golden pollen disks!
	// Uses verified opaque Layer-3 UVs so zero petals clip and flower heads sway in lockstep with their stems!
	{
		U := Vec3{0, 1, 0}
		D_a :: #force_inline proc(a: f32) -> Vec3 { return {math.cos(a), 0, math.sin(a)} }
		W_a :: #force_inline proc(a: f32) -> Vec3 { return {-math.sin(a), 0, math.cos(a)} }
		blade_uv :: #force_inline proc(t: f32) -> Vec2 {
			// Tracks exact solid centerline of grass blade {256, 304, 12, 6, 9.2} in textures.odin Layer 3
			return {(256.0 + 12.0 * t * t) / 512.0, 0.543 * t}
		}
		// Verified 100%-opaque bright white-ivory texel inside Jasmine petal #0 in textures.odin Layer 3
		petal_uv :: Vec2{0.419, 0.543}

		pt94_ok :: proc(px, pz, b_cx, b_rz, b_yaw, gx, gz, gyaw: f32) -> bool {
			if is_grass_excluded(px, pz, b_cx, b_rz, b_yaw, gx, gz, gyaw) { return false }
			if abs(px - road_center_x(pz)) <= 3.85 { return false }
			if abs(pz - river_center_z(px)) <= 8.80 { return false }
			if dist_xz({px, 0, pz}, OVERLOOK_POS) <= 4.70 { return false }
			if dist_xz({px, 0, pz}, SPRING_POS) <= 2.50 { return false }
			if raw_terrain_height(px, pz) <= 0.12 { return false }
			if rendered_terrain_height(px, pz, b_cx, b_rz, b_yaw) <= 0.12 { return false }
			if terrain_normal(px, pz).y < 0.78 { return false }
			if grass_architecture_hit(px, pz, 1.25, 0.30, 0.25, gx, gz, gyaw) { return false }
			return true
		}

		acc_pos: [96]Vec2
		acc_cnt := 0
		b_hws := [5]f32{0.011, 0.022, 0.019, 0.012, 0.0045}
		f_us  := [3]f32{0.0, 0.55, 1.0}
		f_hws := [3]f32{0.004, 0.014, 0.003}
		f_cs  := [3]Vec4{{0.70, 0.56, 0.26, FOL_GRASS}, {0.99, 0.86, 0.52, FOL_GRASS}, {1.12, 1.03, 0.76, FOL_GRASS}}
		p_ts  := [4]f32{0.0, 0.38, 0.76, 1.0}
		p_hws := [4]f32{0.038, 0.245, 0.315, 0.105}

		for cand in 0 ..< 12000 {
			if acc_cnt >= 96 { break }
			k := u32(cand) * 747796405 + 940094
			x := lerp_f32(-22.0, 28.0, hash_u32(k))
			z := river_center_z(x) + ((cand % 2 == 0) ? f32(-1.0) : f32(1.0)) * (6.4 + 6.8 * hash_u32(k + 1))

			// Strict center exclusions
			if abs(x - road_center_x(z)) <= 4.65 { continue }
			if dist_xz({x, 0, z}, OVERLOOK_POS) <= 5.65 { continue }
			if dist_xz({x, 0, z}, SPRING_POS) <= 3.40 { continue }
			if abs(z - river_center_z(x)) <= 10.0 { continue }
			if !pt94_ok(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) { continue }

			too_close := false
			for ai in 0 ..< acc_cnt {
				dx := x - acc_pos[ai].x
				dz := z - acc_pos[ai].y
				if dx * dx + dz * dz < 1.10 * 1.10 {
					too_close = true
					break
				}
			}
			if too_close { continue }

			// 16 perimeter samples at radius 0.95m
			perim_ok := true
			for pi in 0 ..< 16 {
				pa := math.TAU * f32(pi) / 16.0
				if !pt94_ok(x + 0.95 * math.cos(pa), z + 0.95 * math.sin(pa), b_cx, b_rz, b_yaw, gx, gz, gyaw) {
					perim_ok = false
					break
				}
			}
			if !perim_ok { continue }

			A := math.TAU * hash_u32(k + 2)
			eval_P :: #force_inline proc(x, z, dx, dz, b_cx, b_rz, b_yaw: f32) -> Vec3 {
				px, pz := x + dx, z + dz
				return {px, rendered_terrain_height(px, pz, b_cx, b_rz, b_yaw) - 0.026, pz}
			}

			v_snap := len(m.verts)
			i_snap := len(m.indices)

			// A. 6 arched grass blades (60v / 48t, FOL_GRASS)
			b_c0 := Vec3{0.39, 0.49, 0.32}
			b_c1 := Vec3{0.67, 0.76, 0.43}
			b_c2 := Vec3{0.94, 0.91, 0.59}
			wind_d := D_a(0.57)
			for j in 0 ..< 6 {
				a := A + 2.39996323 * f32(j)
				da := D_a(a)
				wa := W_a(a)
				B := eval_P(x, z, 0.075 * da.x, 0.075 * da.z, b_cx, b_rz, b_yaw)
				H := 0.34 + 0.055 * f32(j % 3)
				ref_n := -da
				gb := u32(len(m.verts))
				for i in 0 ..< 5 {
					t := f32(i) * 0.25
					C := B + U * (H * (1.18 * t - 0.18 * t * t)) + da * (0.19 * t * t) + wind_d * (0.063 * t * t)
					rgb := (t <= 0.5) ? lerp_vec3(b_c0, b_c1, t * 2.0) : lerp_vec3(b_c1, b_c2, (t - 0.5) * 2.0)
					col := Vec4{rgb.x, rgb.y, rgb.z, FOL_GRASS}
					uv := blade_uv(t)
					append(&m.verts, Vertex3D{C - wa * b_hws[i], {0, 0, 0}, col, uv})
					append(&m.verts, Vertex3D{C + wa * b_hws[i], {0, 0, 0}, col, uv})
				}
				for i in 0 ..< 4 {
					l := gb + u32(i * 2)
					nature_push_indexed_tri(&m, l, l + 1, l + 3, ref_n, true)
					nature_push_indexed_tri(&m, l, l + 3, l + 2, ref_n, true)
				}
				for vi in int(gb) ..< int(gb) + 10 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, ref_n)
				}
			}

			// B. Plumed Miscanthus silvergrass culm (14v / 12t) + 12 curled feathers (72v / 48t, FOL_GRASS)
			{
				B_m := eval_P(x, z, 0, 0, b_cx, b_rz, b_yaw)
				dm := D_a(A)
				wm := W_a(A)
				eval_S :: #force_inline proc(B, U, d, w: Vec3, t: f32) -> Vec3 {
					return B + U * (1.22 * t - 0.32 * t * t) + d * (0.34 * t * t) + w * (0.042 * t * t * t)
				}
				cb := u32(len(m.verts))
				for i in 0 ..< 7 {
					t := f32(i) / 6.0
					C := eval_S(B_m, U, dm, wm, t)
					hw := f32(0.013) - f32(0.005) * t
					rgb := lerp_vec3({0.48, 0.57, 0.32}, {0.90, 0.78, 0.42}, t)
					col := Vec4{rgb.x, rgb.y, rgb.z, FOL_GRASS}
					uv := blade_uv(min(t / 0.66, f32(1.0)))
					append(&m.verts, Vertex3D{C - wm * hw, {0, 0, 0}, col, uv})
					append(&m.verts, Vertex3D{C + wm * hw, {0, 0, 0}, col, uv})
				}
				for i in 0 ..< 6 {
					l := cb + u32(i * 2)
					nature_push_indexed_tri(&m, l, l + 1, l + 3, -dm, true)
					nature_push_indexed_tri(&m, l, l + 3, l + 2, -dm, true)
				}
				for vi in int(cb) ..< int(cb) + 14 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, -dm)
				}

				for j in 0 ..< 12 {
					q := f32(j) / 11.0
					s_sgn: f32 = (j % 2 == 0) ? -1.0 : 1.0
					T_p := eval_S(B_m, U, dm, wm, 0.66 + 0.33 * q)
					L_f := 0.152 - 0.075 * q
					wf := W_a(A + s_sgn * 0.28)
					c_f: [3]Vec3
					for i in 0 ..< 3 {
						u := f_us[i]
						c_f[i] = T_p + L_f * (dm * (0.72 * u) + wm * (s_sgn * 0.56 * u) + U * (1.16 * u - 0.83 * u * u))
					}
					ref_f := nature_safe_norm(vec3_cross(wf, c_f[2] - c_f[0]), U)
					fb := u32(len(m.verts))
					for i in 0 ..< 3 {
						append(&m.verts, Vertex3D{c_f[i] - wf * f_hws[i], {0, 0, 0}, f_cs[i], petal_uv})
						append(&m.verts, Vertex3D{c_f[i] + wf * f_hws[i], {0, 0, 0}, f_cs[i], petal_uv})
					}
					for i in 0 ..< 2 {
						l := fb + u32(i * 2)
						nature_push_indexed_tri(&m, l, l + 1, l + 3, ref_f, true)
						nature_push_indexed_tri(&m, l, l + 3, l + 2, ref_f, true)
					}
					for vi in int(fb) ..< int(fb) + 6 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, ref_f)
					}
				}
			}

			// C. Two wildflowers: white mountain anemone (f==0) & golden buttercup (f==1) (118v / 92t, FOL_WILDFLOWER)
			for f_i in 0 ..< 2 {
				ff := f32(f_i)
				a := A + 1.83 + math.PI * ff
				da := D_a(a)
				wa := W_a(a)
				B_f := eval_P(x, z, 0.29 * da.x, 0.29 * da.z, b_cx, b_rz, b_yaw)
				H_f := 0.42 - 0.085 * ff
				sb := u32(len(m.verts))
				top_e: Vec3
				for i in 0 ..< 5 {
					t := f32(i) * 0.25
					E := B_f + U * (H_f * t) + da * (0.056 * t * t)
					if i == 4 { top_e = E }
					hw := f32(0.0075) - f32(0.0025) * t
					rgb := lerp_vec3({0.38, 0.51, 0.29}, {0.64, 0.71, 0.36}, t)
					col := Vec4{rgb.x, rgb.y, rgb.z, FOL_WILDFLOWER}
					uv := blade_uv(t)
					append(&m.verts, Vertex3D{E - wa * hw, {0, 0, 0}, col, uv})
					append(&m.verts, Vertex3D{E + wa * hw, {0, 0, 0}, col, uv})
				}
				for i in 0 ..< 4 {
					l := sb + u32(i * 2)
					nature_push_indexed_tri(&m, l, l + 1, l + 3, -da, true)
					nature_push_indexed_tri(&m, l, l + 3, l + 2, -da, true)
				}
				for vi in int(sb) ..< int(sb) + 10 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, -da)
				}

				R_p := 0.073 - 0.016 * ff
				c_lo := (f_i == 0) ? Vec3{0.88, 0.83, 0.57} : Vec3{0.96, 0.54, 0.08}
				c_hi := (f_i == 0) ? Vec3{1.08, 1.07, 1.01} : Vec3{1.12, 0.91, 0.25}
				for j in 0 ..< 5 {
					b_ang := a + math.TAU * f32(j) / 5.0
					db := D_a(b_ang)
					wb := W_a(b_ang)
					pb := u32(len(m.verts))
					for i in 0 ..< 4 {
						t := p_ts[i]
						C := top_e + db * (R_p * (0.12 + 0.88 * t)) + U * (R_p * ((0.16 + 0.28 * ff) * t * t - 0.075 * t))
						rgb := lerp_vec3(c_lo, c_hi, t)
						col := Vec4{rgb.x, rgb.y, rgb.z, FOL_WILDFLOWER}
						hw := R_p * p_hws[i]
						append(&m.verts, Vertex3D{C - wb * hw, {0, 0, 0}, col, petal_uv})
						append(&m.verts, Vertex3D{C + wb * hw, {0, 0, 0}, col, petal_uv})
					}
					for i in 0 ..< 3 {
						l := pb + u32(i * 2)
						nature_push_indexed_tri(&m, l, l + 1, l + 3, U, true)
						nature_push_indexed_tri(&m, l, l + 3, l + 2, U, true)
					}
					for vi in int(pb) ..< int(pb) + 8 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
					}
				}

				// 8-rim golden pollen disk
				disk_c := Vec4{0.96, 0.64, 0.12, FOL_WILDFLOWER}
				db_v := u32(len(m.verts))
				append(&m.verts, Vertex3D{top_e + U * 0.013, {0, 0, 0}, disk_c, petal_uv})
				for i in 0 ..< 8 {
					da_d := D_a(a + math.TAU * f32(i) / 8.0)
					append(&m.verts, Vertex3D{top_e + da_d * 0.016 + U * 0.002, {0, 0, 0}, disk_c, petal_uv})
				}
				for i in 0 ..< 8 {
					inext := u32((i + 1) % 8)
					nature_push_indexed_tri(&m, db_v, db_v + 1 + inext, db_v + 1 + u32(i), U, true)
				}
				for vi in int(db_v) ..< int(db_v) + 9 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
				}
			}

			// Final atomic validation of every emitted colony vertex
			col_ok := true
			for vi := v_snap; vi < len(m.verts); vi += 1 {
				vp := m.verts[vi].pos
				if !nature_finite3(vp) || !pt94_ok(vp.x, vp.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
					col_ok = false
					break
				}
			}
			if !col_ok {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
				continue
			}
			acc_pos[acc_cnt] = {x, z}
			acc_cnt += 1
		}

		// --- 7. Pass-5 Singularity Hillside Fern Brakes, Golden Mustard Drifts, Purple Sichuan Asters,
		//        White Wild Mountain Anemones & Arching Plumed Silvergrass (Recipe 080: 80 colonies = 40 hillside + 40 verge!) ---
		{
			acc80_pos: [80]Vec2
			acc80_cnt := 0
			B_w := D_a(f32(0.57))
			W_w := W_a(f32(0.57))

			emit_rib80 :: proc(
				m: ^Mesh_Data,
				pts: []Vec3,
				hws: []f32,
				S: Vec3,
				c0, c1: Vec4,
				use_blade_uv: bool,
			) {
				n := len(pts) - 1
				if n < 1 { return }
				ref := nature_safe_norm(vec3_cross(S, pts[n] - pts[0]), {0, 1, 0})
				if ref.y < 0 { ref = -ref }
				rb := u32(len(m.verts))
				for i in 0 ..= n {
					t := f32(i) / f32(n)
					col := mix_vec4(c0, c1, t)
					col.w = FOL_GRASS
					uv := use_blade_uv ? blade_uv(t) : petal_uv
					append(&m.verts, Vertex3D{pts[i] - S * hws[i], {0, 0, 0}, col, uv})
					append(&m.verts, Vertex3D{pts[i] + S * hws[i], {0, 0, 0}, col, uv})
				}
				for i in 0 ..< n {
					l := rb + u32(i * 2)
					nature_push_indexed_tri(m, l, l + 1, l + 3, ref, true)
					nature_push_indexed_tri(m, l, l + 3, l + 2, ref, true)
				}
				for vi in int(rb) ..< int(rb) + 2 * (n + 1) {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, ref)
				}
			}

			emit_bloom80 :: proc(m: ^Mesh_Data, Q: Vec3, A_ang: f32, N_pet, M_disk: int, L, w: f32, c0, c1: Vec4) {
				U_b := Vec3{0, 1, 0}
				for j in 0 ..< N_pet {
					a := A_ang + f32(math.TAU) * f32(j) / f32(N_pet)
					d := D_a(a)
					s := W_a(a)
					pts: [3]Vec3
					hws: [3]f32
					for i in 0 ..= 2 {
						t := f32(i) * f32(0.5)
						pts[i] = Q + d * (L * t) + U_b * (L * (f32(0.54) * t * t - f32(0.16) * t))
						hws[i] = w * (f32(0.16) + f32(3.36) * t * (f32(1.0) - t))
					}
					emit_rib80(m, pts[:], hws[:], s, c0, c1, false)
				}
				disk_c := Vec4{1.08, 0.69, 0.13, FOL_GRASS}
				db := u32(len(m.verts))
				append(&m.verts, Vertex3D{Q + U_b * f32(0.006), {0, 0, 0}, disk_c, petal_uv})
				for i in 0 ..< M_disk {
					da := D_a(f32(math.TAU) * f32(i) / f32(M_disk))
					append(&m.verts, Vertex3D{Q + da * (f32(0.29) * L) + U_b * f32(0.002), {0, 0, 0}, disk_c, petal_uv})
				}
				for i in 0 ..< M_disk {
					inext := u32((i + 1) % M_disk)
					nature_push_indexed_tri(m, db, db + 1 + inext, db + 1 + u32(i), U_b, true)
				}
				for vi in int(db) ..< int(db) + 1 + M_disk {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U_b)
				}
			}

			for zone in 0 ..< 2 {
				zone_acc := 0
				for cand in 0 ..< 12000 {
					if zone_acc >= 40 || acc80_cnt >= 80 { break }
					k := u32(cand) * 747796405 + u32(zone) * 2891336453 + 508080
					z := f32(-42.0) + f32(86.0) * hash_u32(k)
					x: f32
					if zone == 0 {
						x = f32(-26.0) + f32(54.0) * hash_u32(k + 1)
					} else {
						sgn: f32 = (cand % 2 == 0) ? f32(-1.0) : f32(1.0)
						x = road_center_x(z) + sgn * (f32(5.05) + f32(2.80) * hash_u32(k + 1))
					}
					if !pt94_ok(x, z, b_cx, b_rz, b_yaw, gx, gz, gyaw) { continue }

					too_close := false
					for ai in 0 ..< acc80_cnt {
						dx := x - acc80_pos[ai].x
						dz := z - acc80_pos[ai].y
						if dx * dx + dz * dz < f32(1.65) * f32(1.65) { too_close = true; break }
					}
					if !too_close {
						for ai in 0 ..< acc_cnt {
							dx := x - acc_pos[ai].x
							dz := z - acc_pos[ai].y
							if dx * dx + dz * dz < f32(1.15) * f32(1.15) { too_close = true; break }
						}
					}
					if too_close { continue }

					perim_ok := true
					for pi in 0 ..< 16 {
						pa := f32(math.TAU) * f32(pi) / f32(16.0)
						if !pt94_ok(x + f32(1.05) * math.cos(pa), z + f32(1.05) * math.sin(pa), b_cx, b_rz, b_yaw, gx, gz, gyaw) {
							perim_ok = false
							break
						}
					}
					if !perim_ok { continue }

					A := f32(math.TAU) * hash_u32(k + 2)
					D := D_a(A)
					W := W_a(A)
					eval_p80 :: #force_inline proc(x, z: f32, D, W: Vec3, a, b, b_cx, b_rz, b_yaw: f32) -> Vec3 {
						q := Vec3{x, 0, z} + D * a + W * b
						q.y = rendered_terrain_height(q.x, q.z, b_cx, b_rz, b_yaw) - f32(0.026)
						return q
					}

					v_snap := len(m.verts)
					i_snap := len(m.indices)

					// A. 4-frond fern brake with 4 opposite pinna pairs per frond
					F_base := eval_p80(x, z, D, W, f32(-0.35), f32(-0.16), b_cx, b_rz, b_yaw)
					c_fr0 := Vec4{0.18, 0.32, 0.15, FOL_GRASS}
					c_fr1 := Vec4{0.59, 0.73, 0.31, FOL_GRASS}
					c_pn0 := Vec4{0.16, 0.36, 0.19, FOL_GRASS}
					c_pn1 := Vec4{0.54, 0.72, 0.32, FOL_GRASS}
					for j in 0 ..< 4 {
						a_f := A + f32(2.39996323) * f32(j)
						df := D_a(a_f)
						sf := W_a(a_f)
						L_f := f32(0.34) + f32(0.035) * f32(j)
						r_pts: [6]Vec3
						r_hws: [6]f32
						for i in 0 ..= 5 {
							t := f32(i) / f32(5.0)
							r_pts[i] = F_base + df * (L_f * t) + U * (f32(0.70) * t - f32(0.49) * t * t)
							r_hws[i] = f32(0.007) - f32(0.003) * t
						}
						emit_rib80(&m, r_pts[:], r_hws[:], sf, c_fr0, c_fr1, true)
						for pi in 0 ..< 4 {
							for e in ([2]f32{-1.0, 1.0}) {
								rr := f32(0.24) + f32(0.175) * f32(pi) + f32(0.015) * e
								Q := F_base + df * (L_f * rr) + U * (f32(0.70) * rr - f32(0.49) * rr * rr)
								lp := f32(0.122) - f32(0.068) * rr
								vp := nature_safe_norm(sf * e + df * f32(0.37), df)
								Sp := Vec3{-vp.z, 0, vp.x}
								p_pts: [3]Vec3
								p_hws: [3]f32
								for ki in 0 ..= 2 {
									t := f32(ki) * f32(0.5)
									p_pts[ki] = Q + vp * (lp * t) + U * (f32(0.062) * t - f32(0.043) * t * t)
									p_hws[ki] = f32(0.003) + f32(0.019) * f32(4.0) * t * (f32(1.0) - t)
								}
								emit_rib80(&m, p_pts[:], p_hws[:], Sp, c_pn0, c_pn1, false)
							}
						}
					}

					// B. 3-stem golden mountain mustard/rapeseed drift (4 blooms/stem)
					c_st0 := Vec4{0.22, 0.39, 0.16, FOL_GRASS}
					c_st1 := Vec4{0.59, 0.69, 0.27, FOL_GRASS}
					c_gld := Vec4{0.96, 0.56, 0.06, FOL_GRASS}
					c_lem := Vec4{1.17, 0.96, 0.28, FOL_GRASS}
					for j in 0 ..< 3 {
						fj := f32(j)
						P0 := eval_p80(x, z, D, W, f32(-0.10) + f32(0.16) * fj, f32(0.29) + f32(0.065) * f32(j % 2), b_cx, b_rz, b_yaw)
						Hm := f32(0.43) + f32(0.055) * fj
						st_pts: [4]Vec3
						st_hws: [4]f32
						for i in 0 ..= 3 {
							t := f32(i) / f32(3.0)
							st_pts[i] = P0 + U * (Hm * t) + B_w * (f32(0.062) * t * t)
							st_hws[i] = f32(0.0075) - f32(0.0025) * t
						}
						emit_rib80(&m, st_pts[:], st_hws[:], W_w, c_st0, c_st1, true)
						emit_bloom80(&m, st_pts[3], A, 4, 6, f32(0.027), f32(0.013), c_gld, c_lem)
						for bi in 1 ..= 3 {
							r_b := f32(0.64) + f32(0.085) * f32(bi)
							Tr := P0 + U * (Hm * r_b) + B_w * (f32(0.062) * r_b * r_b)
							ab := A + f32(2.0943951) * f32(bi)
							Qi := Tr + D_a(ab) * f32(0.055) + U * f32(0.046)
							ped_p := [2]Vec3{Tr, Qi}
							ped_w := [2]f32{0.004, 0.0035}
							emit_rib80(&m, ped_p[:], ped_w[:], W_a(ab), c_st0, c_st1, true)
							emit_bloom80(&m, Qi, ab, 4, 6, f32(0.027), f32(0.013), c_gld, c_lem)
						}
					}

					// C. Purple Sichuan aster (12-petal bloom)
					{
						P_a := eval_p80(x, z, D, W, f32(0.35), f32(-0.13), b_cx, b_rz, b_yaw)
						st_pts: [4]Vec3
						st_hws: [4]f32
						for i in 0 ..= 3 {
							t := f32(i) / f32(3.0)
							st_pts[i] = P_a + U * (f32(0.39) * t) + B_w * (f32(0.062) * t * t)
							st_hws[i] = f32(0.0075) - f32(0.0025) * t
						}
						emit_rib80(&m, st_pts[:], st_hws[:], W_w, c_st0, c_st1, true)
						emit_bloom80(&m, st_pts[3], A, 12, 8, f32(0.054), f32(0.010), {0.39, 0.23, 0.59, FOL_GRASS}, {0.79, 0.61, 0.96, FOL_GRASS})
					}

					// D. White wild mountain anemone (6-petal bloom)
					{
						P_n := eval_p80(x, z, D, W, f32(0.12), f32(-0.37), b_cx, b_rz, b_yaw)
						st_pts: [4]Vec3
						st_hws: [4]f32
						for i in 0 ..= 3 {
							t := f32(i) / f32(3.0)
							st_pts[i] = P_n + U * (f32(0.31) * t) + B_w * (f32(0.062) * t * t)
							st_hws[i] = f32(0.0075) - f32(0.0025) * t
						}
						emit_rib80(&m, st_pts[:], st_hws[:], W_w, c_st0, c_st1, true)
						emit_bloom80(&m, st_pts[3], A, 6, 8, f32(0.047), f32(0.019), {0.83, 0.82, 0.68, FOL_GRASS}, {1.12, 1.10, 1.02, FOL_GRASS})
					}

					// E. Arching plumed silvergrass stalk + 12 golden-ivory feathers
					{
						G_s := eval_p80(x, z, D, W, f32(-0.36), f32(0.33), b_cx, b_rz, b_yaw)
						s_pts: [7]Vec3
						s_hws: [7]f32
						for i in 0 ..= 6 {
							t := f32(i) / f32(6.0)
							s_pts[i] = G_s + U * (f32(1.26) * t - f32(0.37) * t * t) + B_w * (f32(0.33) * t * t)
							s_hws[i] = f32(0.012) - f32(0.005) * t
						}
						emit_rib80(&m, s_pts[:], s_hws[:], W_w, c_st0, c_st1, true)
						c_fe0 := Vec4{0.68, 0.55, 0.32, FOL_GRASS}
						c_fe1 := Vec4{1.13, 1.08, 0.88, FOL_GRASS}
						for fi in 0 ..< 12 {
							rf := f32(0.68) + f32(0.026) * f32(fi)
							Cr := G_s + U * (f32(1.26) * rf - f32(0.37) * rf * rf) + B_w * (f32(0.33) * rf * rf)
							af := f32(0.57) + f32(2.39996323) * f32(fi)
							df := D_a(af)
							lf := f32(0.146) - f32(0.005) * f32(fi)
							f_pts: [3]Vec3
							f_hws80: [3]f32
							for ki in 0 ..= 2 {
								t := f32(ki) * f32(0.5)
								f_pts[ki] = Cr + df * (lf * f32(0.58) * t) + B_w * (f32(0.043) * t * t) + U * (lf * (f32(1.31) * t - f32(0.53) * t * t))
								f_hws80[ki] = f32(0.003) + f32(0.011) * f32(4.0) * t * (f32(1.0) - t)
							}
							emit_rib80(&m, f_pts[:], f_hws80[:], W_a(af), c_fe0, c_fe1, false)
						}
					}

					// Atomic validation of entire Recipe 080 colony
					ok80 := true
					for vi := v_snap; vi < len(m.verts); vi += 1 {
						vp := m.verts[vi].pos
						vn := m.verts[vi].normal
						if !nature_finite3(vp) || !nature_finite3(vn) || !pt94_ok(vp.x, vp.z, b_cx, b_rz, b_yaw, gx, gz, gyaw) {
							ok80 = false
							break
						}
					}
					if !ok80 {
						resize(&m.verts, v_snap)
						resize(&m.indices, i_snap)
						continue
					}
					acc80_pos[acc80_cnt] = {x, z}
					acc80_cnt += 1
					zone_acc += 1
				}
			}
		}
	}

	return m
}

// =========================================================================
// 3D. MULTI-LAYERED UNDULATING WESTERN CLIFF WATERFALL, BILLOWING 3D FOAM
//     PLUMES, AERATED PILLOWS, SPRING SPLASH BEADS & RUNOFF RIBBON,
//     AND PR #4 PRESERVED BILLOWING MIST SPRAY PILLOWS
// =========================================================================
build_waterfall_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 260000)
	reserve(&m.indices, 1480000)

	water_dp := Vec4{0.16, 0.44, 0.49, MAT_WATER}
	water_md := Vec4{0.40, 0.74, 0.76, MAT_WATER}
	foam_col := Vec4{0.92, 0.97, 0.96, MAT_WATER}
	mist_col := Vec4{0.93, 0.96, 0.95, MAT_MIST}

	wf_z :: proc(x: f32) -> f32 {
		return 6.30 + math.sin(x * 0.24) * 0.38
	}

	eval_curtain_p :: proc(u, v, x_top, x_bot, zc, hw0, hw1, y_top, y_bot, reach, seed: f32) -> Vec3 {
		s := u * 2.0 - 1.0
		edge := 1.0 - s * s
		bell := 4.0 * v * (1.0 - v)
		px := lerp_f32(x_top, x_bot, 1.35 * v - 0.35 * v * v) + reach * edge * math.sin(v * math.PI)
		px += 0.055 * math.sin(u * 18.0 + v * 2.4 + seed) + 0.025 * math.sin(u * 38.0 - v * 3.0)
		px += bell * edge * (0.032 * math.sin(42.0 * u + 5.0 * v + seed) + 0.015 * math.sin(82.0 * u - 7.5 * v + seed))
		py := lerp_f32(y_top, y_bot, 0.22 * v + 0.78 * v * v)
		hw := lerp_f32(hw0, hw1, v * v * 0.65 + v * 0.35)
		pz := zc + s * hw + 0.08 * math.sin(v * 5.0 + s * 2.0 + seed) + 0.024 * bell * math.sin(7.0 * v + seed)
		return {px, py, pz}
	}

	emit_smooth_curtain :: proc(
		m: ^Mesh_Data,
		x_top, x_bot, zc, half_w_top, half_w_bot, y_top, y_bot, arch_reach, seed: f32,
		cols, rows: int,
		c_edge, c_mid, c_foam: Vec4,
		add_split_ribbons: bool,
		boss_u, boss_v: f32,
		crest_ribbons := false,
	) {
		stride := cols + 1
		pos_grid := make([]Vec3, (cols + 1) * (rows + 1), context.temp_allocator)

		for j in 0 ..= rows {
			v: f32
			if crest_ribbons && rows == 192 {
				v = (j <= 84) ? (f32(j) / f32(504.0)) : (f32(1.0) / f32(6.0) + f32(j - 84) * (f32(5.0) / f32(648.0)))
			} else if crest_ribbons && rows == 144 {
				v = (j <= 64) ? (f32(j) / 384.0) : (1.0 / 6.0 + f32(j - 64) / 96.0)
			} else if crest_ribbons && rows == 96 {
				v = (j <= 42) ? (f32(j) / f32(252.0)) : (f32(1.0) / f32(6.0) + f32(j - 42) * (f32(5.0) / f32(324.0)))
			} else if crest_ribbons && rows == 72 {
				v = (j <= 32) ? (f32(j) / 192.0) : (1.0 / 6.0 + f32(j - 32) / 48.0)
			} else {
				v = f32(j) / f32(rows)
			}
			for i in 0 ..= cols {
				u := f32(i) / f32(cols)
				pos_grid[j * stride + i] = eval_curtain_p(u, v, x_top, x_bot, zc, half_w_top, half_w_bot, y_top, y_bot, arch_reach, seed)
				// Seamlessly sculpt paired raised split whitewater sub-streams directly into the silk curtain!
				if add_split_ribbons {
					b := 4.0 * v * (1.0 - v)
					d := (v - boss_v) / 0.145
					g := math.exp(-d * d)
					for k in ([2]f32{-1.0, 1.0}) {
						t := (u - boss_u - k * (0.074 + 0.085 * g) - 0.009 * b * math.sin(11.0 * v + seed)) / 0.052
						f := math.exp(-t * t)
						pos_grid[j * stride + i].x += b * f * (0.075 + 0.105 * g)
						pos_grid[j * stride + i].y += b * f * (0.028 + 0.098 * g)
					}
				}
			}
		}

		start := u32(len(m.verts))
		for j in 0 ..= rows {
			v: f32
			if crest_ribbons && rows == 192 {
				v = (j <= 84) ? (f32(j) / f32(504.0)) : (f32(1.0) / f32(6.0) + f32(j - 84) * (f32(5.0) / f32(648.0)))
			} else if crest_ribbons && rows == 144 {
				v = (j <= 64) ? (f32(j) / 384.0) : (1.0 / 6.0 + f32(j - 64) / 96.0)
			} else if crest_ribbons && rows == 96 {
				v = (j <= 42) ? (f32(j) / f32(252.0)) : (f32(1.0) / f32(6.0) + f32(j - 42) * (f32(5.0) / f32(324.0)))
			} else if crest_ribbons && rows == 72 {
				v = (j <= 32) ? (f32(j) / 192.0) : (1.0 / 6.0 + f32(j - 32) / 48.0)
			} else {
				v = f32(j) / f32(rows)
			}
			j0 := max(j - 1, 0)
			j1 := min(j + 1, rows)
			bell := 4.0 * v * (1.0 - v)
			for i in 0 ..= cols {
				u := f32(i) / f32(cols)
				i0 := max(i - 1, 0)
				i1 := min(i + 1, cols)
				du := pos_grid[j * stride + i1] - pos_grid[j * stride + i0]
				dv := pos_grid[j1 * stride + i] - pos_grid[j0 * stride + i]
				n := nature_safe_norm(vec3_cross(du, dv), {1, 0, 0})
				if n.x < 0 { n = -n }

				s := abs(u * 2.0 - 1.0)
				ribbon := 0.5 + 0.5 * math.sin(u * 26.0 + seed)
				streak := 0.5 + 0.5 * math.sin(50.0 * u + 3.0 * v + seed)
				streak_hi := streak * streak * streak * streak * streak * streak
				foam_w := clamp(
					(1.0 - s * s) * (0.45 + 0.35 * ribbon) +
					smoothstep(0.68, 1.0, v) * 0.55 +
					(1.0 - smoothstep(0.0, 0.18, v)) * 0.30 +
					0.16 * bell * streak_hi,
					f32(0.0), f32(1.0),
				)
				col := mix_vec4(c_edge, c_mid, 1.0 - s * 0.7)
				col = mix_vec4(col, c_foam, foam_w)
				if add_split_ribbons {
					d := (v - boss_v) / 0.145
					t := (abs(u - boss_u - 0.009 * bell * math.sin(11.0 * v + seed)) - 0.074 - 0.085 * math.exp(-d * d)) / 0.052
					col = mix_vec4(col, {0.965, 0.992, 0.985, MAT_WATER}, 0.94 * math.exp(-t * t))
				}
				// Integrated luminous foaming crest ribbons near top lip (Recipe 088)
				if crest_ribbons {
					for ck in 0 ..< 3 {
						dc := (v - 0.026 - 0.043 * f32(ck) - 0.006 * math.sin(24.0 * u + seed + f32(ck))) / 0.009
						W_c := math.exp(-dc * dc) * (0.68 + 0.22 * math.sin(39.0 * u + seed + 2.0 * f32(ck)))
						col = mix_vec4(col, {0.985, 0.998, 0.985, MAT_WATER}, clamp(W_c, f32(0.0), f32(1.0)))
					}
				}
				col.w = MAT_WATER
				append(&m.verts, Vertex3D{pos_grid[j * stride + i], n, col, {u, v}})
			}
		}

		for j in 0 ..< rows {
			for i in 0 ..< cols {
				a := start + u32(j * stride + i)
				b := a + 1
				c := start + u32((j + 1) * stride + i + 1)
				d := start + u32((j + 1) * stride + i)
				append(&m.indices, a, b, c, a, c, d)
			}
		}
	}

	y_src := max(terrain_height(-25.8, wf_z(-25.8)), 7.2) + 0.28
	y_mid := max(terrain_height(-20.4, wf_z(-20.4)), 4.4) + 0.30
	y_low := max(terrain_height(-16.6, wf_z(-16.6)), 2.2) + 0.28
	y_pool: f32 = -0.50 // Terminate 15cm beneath river surface (-0.35) for zero floating edge or Z-fighting!

	// 1. Silky 240x192 arched water curtains with foaming crest ribbons & split whitewater sub-streams (Recipes 085 + 088 + 100)
	emit_smooth_curtain(&m, -26.35, -20.45, wf_z(-23.4), 1.32, 1.62, y_src + 0.68, y_mid + 0.02, 0.56, 0.4, 240, 192, water_dp, water_md, foam_col, true,  0.36, 0.39, true)
	emit_smooth_curtain(&m, -20.55, -16.45, wf_z(-18.5), 1.54, 1.92, y_mid + 0.14, y_low + 0.02, 0.52, 1.7, 240, 192, water_dp, water_md, foam_col, true,  0.63, 0.46, true)
	emit_smooth_curtain(&m, -16.55, -13.35, wf_z(-14.9), 1.84, 2.28, y_low + 0.14, y_pool,        0.64, 3.1, 240, 192, water_dp, water_md, foam_col, true,  0.42, 0.43, true)
	// Delicate twin side-spill bridal veils (120x96) tumbling over flanking mossy rock shoulders
	emit_smooth_curtain(&m, -20.4, -16.8, wf_z(-18.6) - 1.55, 0.36, 0.52, y_mid + 0.05, y_low - 0.02, 0.32, 4.3, 120, 96, water_dp, water_md, foam_col, true,  0.50, 0.48, false)
	emit_smooth_curtain(&m, -16.6, -13.9, wf_z(-15.0) + 1.68, 0.42, 0.58, y_low + 0.08, y_pool,       0.38, 5.9, 120, 96, water_dp, water_md, foam_col, false, 0.50, 0.50, false)

	// 1B. Pass-4 Zenith Billowing 3D Waterfall Foam Plumes, Aerated Foam Pillows & Multi-Layered Streaking Filaments (Recipe 077)
	{
		Tier_Foam :: struct { xt, xb, zc, hw0, hw1, yt, yb, reach, seed, recv_y: f32 }
		tiers := [3]Tier_Foam{
			{-26.35, -20.45, wf_z(-23.4), 1.32, 1.62, y_src + 0.68, y_mid + 0.02, 0.56, 0.4, y_mid + 0.14},
			{-20.55, -16.45, wf_z(-18.5), 1.54, 1.92, y_mid + 0.14, y_low + 0.02, 0.52, 1.7, y_low + 0.14},
			{-16.55, -13.35, wf_z(-14.9), 1.84, 2.28, y_low + 0.14, y_pool,       0.64, 3.1, -0.35},
		}
		pil_foam := Vec4{0.985, 0.998, 0.985, MAT_WATER}

		for tf in tiers {
			S_t := tf.hw1 / 2.28

			// A. 8 curved tubular white-water splash plumes arcing out from plunge impact (17 x 12)
			for j in 0 ..< 8 {
				q := f32(j)
				p := 2.399963 * q + tf.seed
				u := 0.12 + 0.76 * (q + 0.5) / 8.0
				B := eval_curtain_p(u, 1.0, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
				B.y = tf.recv_y - 0.085
				L := 0.43 + 0.16 * S_t + 0.075 * math.sin(p)
				H := 0.34 + 0.19 * S_t + 0.105 * math.cos(2.0 * p)

				p_grid: [17][12]Vec3
				c_arr:  [17]Vec3
				for i in 0 ..< 17 {
					t := f32(i) / 16.0
					b := 4.0 * t * (1.0 - t)
					C := B + Vec3{L * t, H * b - 0.025 * t, 0.19 * math.sin(p) * t + 0.047 * b * math.sin(6.0 * t + p)}
					c_arr[i] = C
					for k in 0 ..< 12 {
						a := math.TAU * f32(k) / 12.0
						r := (0.074 + 0.045 * S_t) * (1.0 - 0.48 * t) * (1.0 + 0.16 * math.sin(3.0 * a + 7.0 * t + p) + 0.09 * math.cos(5.0 * a - 4.0 * t))
						p_grid[i][k] = C + Vec3{0, r * math.cos(a), 1.18 * r * math.sin(a)}
					}
				}
				pb_v := u32(len(m.verts))
				for i in 0 ..< 17 {
					t := f32(i) / 16.0
					b := 4.0 * t * (1.0 - t)
					i0, i1 := max(i - 1, 0), min(i + 1, 16)
					for k in 0 ..< 12 {
						a := math.TAU * f32(k) / 12.0
						km := (k + 11) % 12
						kp := (k + 1) % 12
						p_a := p_grid[i][kp] - p_grid[i][km]
						p_t := p_grid[i1][k] - p_grid[i0][k]
						fb := nature_safe_norm(p_grid[i][k] - c_arr[i], {0, 1, 0})
						n := nature_safe_norm(vec3_cross(p_a, p_t), fb)
						if mesh_dot(n, fb) < 0 { n = -n }
						col := mix_vec4(water_md, foam_col, clamp(0.65 + 0.23 * b + 0.10 * math.cos(a), f32(0.0), f32(1.0)))
						col.w = MAT_WATER
						append(&m.verts, Vertex3D{p_grid[i][k], n, col, {u, 0.70 + 0.29 * t}})
					}
				}
				for i in 0 ..< 16 {
					r0 := pb_v + u32(i * 12)
					r1 := r0 + 12
					for k in 0 ..< 12 {
						kn := u32((k + 1) % 12)
						ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(&m, ia, ic, id, exp_n)
					}
				}
			}

			// B. 16 overlapping closed aerated foam pillows/tier (7 interior rings x 12 sectors + 2 unique poles)
			for j in 0 ..< 16 {
				q := f32(j)
				p := 2.399963 * q + tf.seed
				u := 0.07 + 0.86 * (q + 0.5) / 16.0
				B := eval_curtain_p(u, 1.0, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
				C := Vec3{B.x + 0.16 + 0.11 * math.sin(p), tf.recv_y + 0.015 + 0.025 * math.cos(3.0 * p), B.z + 0.055 * math.sin(2.0 * p)}
				R_p := Vec3{0.24 + 0.055 * math.cos(p), 0.125 + 0.037 * math.sin(2.0 * p), 0.15 + 0.075 * S_t + 0.025 * math.cos(3.0 * p)}

				ring_p: [7][12]Vec3
				ring_d: [7][12]Vec3
				for i in 1 ..= 7 {
					h := math.PI * (f32(i) / 8.0 - 0.5)
					ch, sh := math.cos(h), math.sin(h)
					for k in 0 ..< 12 {
						a := math.TAU * f32(k) / 12.0
						D := Vec3{ch * math.cos(a), sh, ch * math.sin(a)}
						F_m := 1.0 + ch * ch * (0.105 * math.sin(3.0 * a + p) + 0.055 * math.cos(5.0 * a - 2.0 * h))
						ring_p[i - 1][k] = C + Vec3{R_p.x * D.x * F_m, R_p.y * D.y * F_m, R_p.z * D.z * F_m}
						ring_d[i - 1][k] = D
					}
				}
				p_bot := C + Vec3{0, -R_p.y, 0}
				p_top := C + Vec3{0,  R_p.y, 0}

				bot_i := u32(len(m.verts))
				c_bot := mix_vec4(water_md, pil_foam, 0.56); c_bot.w = MAT_WATER
				append(&m.verts, Vertex3D{p_bot, {0, -1, 0}, c_bot, {0.14, 0.48}})

				in_start := u32(len(m.verts))
				for ri in 0 ..< 7 {
					for k in 0 ..< 12 {
						km := (k + 11) % 12
						kp := (k + 1) % 12
						p_prev := (ri == 0) ? p_bot : ring_p[ri - 1][k]
						p_next := (ri == 6) ? p_top : ring_p[ri + 1][k]
						da := ring_p[ri][kp] - ring_p[ri][km]
						dh := p_next - p_prev
						D := ring_d[ri][k]
						fb := nature_safe_norm(ring_p[ri][k] - C, {0, 1, 0})
						n := nature_safe_norm(vec3_cross(dh, da), fb)
						if mesh_dot(n, fb) < 0 { n = -n }
						col := mix_vec4(water_md, pil_foam, clamp(0.76 + 0.20 * D.y, f32(0.0), f32(1.0)))
						col.w = MAT_WATER
						append(&m.verts, Vertex3D{ring_p[ri][k], n, col, {0.14, clamp(0.72 + 0.24 * D.y, f32(0.10), f32(0.98))}})
					}
				}

				top_i := u32(len(m.verts))
				c_top := mix_vec4(water_md, pil_foam, 0.96); c_top.w = MAT_WATER
				append(&m.verts, Vertex3D{p_top, {0, 1, 0}, c_top, {0.14, 0.96}})

				for k in 0 ..< 12 {
					kn := u32((k + 1) % 12)
					i0, i0n := in_start + u32(k), in_start + kn
					nature_push_indexed_tri(&m, bot_i, i0, i0n, m.verts[bot_i].normal + m.verts[i0].normal + m.verts[i0n].normal)
					i6, i6n := in_start + 6 * 12 + u32(k), in_start + 6 * 12 + kn
					nature_push_indexed_tri(&m, top_i, i6n, i6, m.verts[top_i].normal + m.verts[i6n].normal + m.verts[i6].normal)
				}
				for ri in 0 ..< 6 {
					r0 := in_start + u32(ri * 12)
					r1 := r0 + 12
					for k in 0 ..< 12 {
						kn := u32((k + 1) % 12)
						ia, ib, ic, id := r0 + u32(k), r1 + u32(k), r1 + kn, r0 + kn
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(&m, ia, ic, id, exp_n)
					}
				}
			}

			// C. 3 depth layers x 6 streaking aerated water-curtain filaments/tier (25 x 3)
			for l in 0 ..< 3 {
				fl := f32(l)
				for j in 0 ..< 6 {
					q := f32(j)
					p := tf.seed + 2.17 * q + 1.31 * fl
					v0 := 0.49 + 0.092 * fl + 0.035 * math.sin(p)

					f_pts: [25][3]Vec3
					f_uvs: [25][3]Vec2
					for i in 0 ..< 25 {
						t := f32(i) / 24.0
						v := v0 + (1.0 - v0) * t
						b := 4.0 * t * (1.0 - t)
						u_c := 0.095 + 0.81 * (q + 0.5) / 6.0 + 0.023 * (fl - 1.0) + 0.009 * b * math.sin(8.0 * t + p)
						W_f := (0.0085 - 0.0015 * fl) * (0.48 + 0.52 * t)
						for k in 0 ..< 3 {
							s := f32(k) - 1.0
							us := clamp(u_c + s * W_f, f32(0.01), f32(0.99))
							P := eval_curtain_p(us, v, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
							P.x += 0.018 + 0.021 * fl + 0.012 * b * math.sin(9.0 * t + p) + 0.009 * (1.0 - s * s)
							f_pts[i][k] = P
							f_uvs[i][k] = {us, v}
						}
					}
					fb_v := u32(len(m.verts))
					for i in 0 ..< 25 {
						i0, i1 := max(i - 1, 0), min(i + 1, 24)
						for k in 0 ..< 3 {
							s := f32(k) - 1.0
							k0, k1 := max(k - 1, 0), min(k + 1, 2)
							p_s := f_pts[i][k1] - f_pts[i][k0]
							p_t := f_pts[i1][k] - f_pts[i0][k]
							n := nature_safe_norm(vec3_cross(p_s, p_t), {1, 0, 0})
							if n.x < 0 { n = -n }
							col := mix_vec4(water_md, foam_col, clamp(0.48 + 0.12 * fl + 0.23 * (1.0 - s * s), f32(0.0), f32(1.0)))
							col.w = MAT_WATER
							append(&m.verts, Vertex3D{f_pts[i][k], n, col, f_uvs[i][k]})
						}
					}
					for i in 0 ..< 24 {
						r0 := fb_v + u32(i * 3)
						r1 := r0 + 3
						for k in 0 ..< 2 {
							ia, ib, ic, id := r0 + u32(k), r0 + u32(k + 1), r1 + u32(k + 1), r1 + u32(k)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(&m, ia, ic, id, exp_n)
						}
					}
				}
			}

			// D. Pass-5 Singularity (Recipe 085): 12 curved 21x12 billowing splash plumes/tier (stored normals exact {0,1,0})
			Y_up_w := Vec3{0, 1, 0}
			Z_w    := Vec3{0, 0, 1}
			for j in 0 ..< 12 {
				p := f32(2.399963) * f32(j) + tf.seed
				u := f32(0.09) + f32(0.82) * (f32(j) + f32(0.5)) / f32(12.0)
				B := eval_curtain_p(u, 1.0, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
				B.y = tf.recv_y
				D_pl := Vec3{0.82, 0, f32(0.38) * math.sin(p)}
				H_pl := f32(0.38) + f32(0.13) * math.cos(p) + f32(0.15) * S_t
				L_pl := f32(0.48) + f32(0.13) * math.sin(p)

				q_arr: [21]Vec3
				for i in 0 ..< 21 {
					t := f32(i) / f32(20.0)
					q_arr[i] = B + D_pl * (L_pl * t) + Y_up_w * (f32(4.0) * H_pl * t * (f32(1.0) - t) - f32(0.055))
				}
				geom_r: [21][12]Vec3
				pb_v := u32(len(m.verts))
				for i in 0 ..< 21 {
					t := f32(i) / f32(20.0)
					T_pl := nature_safe_norm(q_arr[min(i + 1, 20)] - q_arr[max(i - 1, 0)], {1, 0, 0})
					U_pl := nature_safe_norm(vec3_cross(T_pl, Z_w), Y_up_w)
					V_pl := vec3_cross(T_pl, U_pl)
					r_pl := (f32(0.082) - f32(0.057) * t) * (f32(1.0) + f32(0.16) * math.sin(f32(17.0) * t + p))
					crest := f32(0.78) + f32(0.22) * math.sin(f32(math.PI) * t)
					col := mix_vec4(water_md, pil_foam, crest)
					col.w = MAT_WATER
					for k in 0 ..< 12 {
						a := f32(math.TAU) * f32(k) / f32(12.0)
						rn := U_pl * math.cos(a) + V_pl * math.sin(a)
						geom_r[i][k] = rn
						append(&m.verts, Vertex3D{q_arr[i] + rn * r_pl, Y_up_w, col, {0.14, crest}})
					}
				}
				for i in 0 ..< 20 {
					r0 := pb_v + u32(i * 12)
					r1 := r0 + 12
					for k in 0 ..< 12 {
						kn := u32((k + 1) % 12)
						ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
						en := geom_r[i][k] + geom_r[i][kn] + geom_r[i + 1][kn] + geom_r[i + 1][k]
						nature_push_indexed_tri(&m, ia, ib, ic, en)
						nature_push_indexed_tri(&m, ia, ic, id, en)
					}
				}
			}

			// E. Pass-5 Singularity (Recipe 085): 24 closed aerated foam pillows/tier (7x12+2 poles, exact {0,1,0} normals)
			for j in 0 ..< 24 {
				p := f32(2.399963) * f32(j) + tf.seed
				u := f32(0.09) + f32(0.82) * (f32(j) + f32(0.5)) / f32(24.0)
				B := eval_curtain_p(u, 1.0, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
				B.y = tf.recv_y
				C_p := B + Vec3{f32(0.34) + f32(0.12) * math.cos(p), f32(0.038), f32(0.07) * math.sin(p)}
				rad_p := Vec3{f32(0.155) + f32(0.032) * math.cos(p), f32(0.096), f32(0.135) + f32(0.025) * math.sin(p)}
				pcol := (j % 2 == 0) ? Vec4{0.835, 0.948, 0.949, MAT_WATER} : Vec4{0.985, 0.998, 0.985, MAT_WATER}

				bot_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{C_p + Vec3{0, -rad_p.y, 0}, Y_up_w, pcol, {0.14, 0.88}})
				in_st := u32(len(m.verts))
				p_dirs: [7][12]Vec3
				for ri in 0 ..< 7 {
					phi := -f32(math.PI) * f32(0.5) + f32(math.PI) * f32(ri + 1) / f32(8.0)
					cp, sp_s := math.cos(phi), math.sin(phi)
					for k in 0 ..< 12 {
						a := f32(math.TAU) * f32(k) / f32(12.0)
						D := Vec3{cp * math.cos(a), sp_s, cp * math.sin(a)}
						fm := f32(1.0) + f32(0.11) * math.sin(f32(3.0) * a + p) * cp + f32(0.06) * math.cos(f32(5.0) * a - p)
						p_dirs[ri][k] = D
						append(&m.verts, Vertex3D{C_p + Vec3{rad_p.x * D.x * fm, rad_p.y * D.y * fm, rad_p.z * D.z * fm}, Y_up_w, pcol, {0.14, 0.88}})
					}
				}
				top_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{C_p + Vec3{0, rad_p.y, 0}, Y_up_w, pcol, {0.14, 0.88}})
				for k in 0 ..< 12 {
					kn := u32((k + 1) % 12)
					nature_push_indexed_tri(&m, bot_i, in_st + u32(k), in_st + kn, {0, -1, 0})
					nature_push_indexed_tri(&m, top_i, in_st + 6 * 12 + kn, in_st + 6 * 12 + u32(k), Y_up_w)
				}
				for ri in 0 ..< 6 {
					r0 := in_st + u32(ri * 12)
					r1 := r0 + 12
					for k in 0 ..< 12 {
						kn := u32((k + 1) % 12)
						ia, ib, ic, id := r0 + u32(k), r1 + u32(k), r1 + kn, r0 + kn
						en := p_dirs[ri][k] + p_dirs[ri + 1][k] + p_dirs[ri + 1][kn] + p_dirs[ri][kn]
						nature_push_indexed_tri(&m, ia, ib, ic, en)
						nature_push_indexed_tri(&m, ia, ic, id, en)
					}
				}
			}

			// F. Pass-5 Singularity (Recipe 085): 12 sparkling spray arcs x 9 tear-beads/tier (26V/48T, exact {0,1,0} normals)
			bead_c := Vec4{0.985, 0.998, 1.000, MAT_WATER}
			for j in 0 ..< 12 {
				p := f32(2.399963) * f32(j) + tf.seed
				u := f32(0.09) + f32(0.82) * (f32(j) + f32(0.5)) / f32(12.0)
				B := eval_curtain_p(u, 1.0, tf.xt, tf.xb, tf.zc, tf.hw0, tf.hw1, tf.yt, tf.yb, tf.reach, tf.seed)
				B.y = tf.recv_y
				for bi in 0 ..< 9 {
					t := (f32(bi) + f32(0.5)) / f32(9.0)
					C_b := B + Vec3{f32(0.74) * t, f32(4.0) * (f32(0.62) + f32(0.16) * math.cos(p)) * t * (f32(1.0) - t) + f32(0.065), f32(0.36) * t * math.sin(p)}
					r := f32(0.009) + f32(0.009) * (f32(1.0) - t)
					ry := f32(1.35) * r
					b0 := u32(len(m.verts))
					append(&m.verts, Vertex3D{C_b + Vec3{0, -ry, 0}, Y_up_w, bead_c, {0.14, 1.0}})
					in_b := u32(len(m.verts))
					b_dirs: [3][8]Vec3
					for ri in 0 ..< 3 {
						phi := -f32(math.PI) * f32(0.5) + f32(math.PI) * f32(ri + 1) / f32(4.0)
						cp, sp_s := math.cos(phi), math.sin(phi)
						for k in 0 ..< 8 {
							a := f32(math.TAU) * f32(k) / f32(8.0)
							D := Vec3{cp * math.cos(a), sp_s, cp * math.sin(a)}
							b_dirs[ri][k] = D
							append(&m.verts, Vertex3D{C_b + Vec3{r * D.x, ry * D.y, r * D.z}, Y_up_w, bead_c, {0.14, 1.0}})
						}
					}
					t0 := u32(len(m.verts))
					append(&m.verts, Vertex3D{C_b + Vec3{0, ry, 0}, Y_up_w, bead_c, {0.14, 1.0}})
					for k in 0 ..< 8 {
						kn := u32((k + 1) % 8)
						nature_push_indexed_tri(&m, b0, in_b + u32(k), in_b + kn, {0, -1, 0})
						nature_push_indexed_tri(&m, t0, in_b + 16 + kn, in_b + 16 + u32(k), Y_up_w)
					}
					for ri in 0 ..< 2 {
						r0 := in_b + u32(ri * 8)
						r1 := r0 + 8
						for k in 0 ..< 8 {
							kn := u32((k + 1) % 8)
							ia, ib, ic, id := r0 + u32(k), r1 + u32(k), r1 + kn, r0 + kn
							en := b_dirs[ri][k] + b_dirs[ri + 1][k] + b_dirs[ri + 1][kn] + b_dirs[ri][kn]
							nature_push_indexed_tri(&m, ia, ib, ic, en)
							nature_push_indexed_tri(&m, ia, ic, id, en)
						}
					}
				}
			}
		}
	}

	// 2. Four concentric frothy plunge-pool ripple rings + 2 fine interstitial rings around impact {-13.4, -0.35, 6.35}
	//    (PR #4 preserved: exact {0, 1, 0} horizontal normals & {0.14, crest} UVs!)
	{
		pool_c := Vec3{-13.40, -0.35, 6.35}
		RING_SEGS :: 128
		RAD_STEPS :: 6
		ring_r := [4]f32{0.28, 0.43, 0.58, 0.74}
		for h_i in 0 ..< 4 {
			fh := f32(h_i)
			r_base := u32(len(m.verts))
			r_stride :: RING_SEGS + 1
			for j in 0 ..= RAD_STEPS {
				q := 2.0 * f32(j) / f32(RAD_STEPS) - 1.0 // -1 inner edge -> 0 crest -> +1 outer edge
				crest := 1.0 - q * q
				for i in 0 ..= RING_SEGS {
					a := math.TAU * f32(i) / f32(RING_SEGS)
					rad := ring_r[h_i] + 0.020 * math.sin(7.0 * a + fh) + 0.011 * math.sin(13.0 * a - 2.0 * fh) + 0.030 * q
					py := 0.026 + (0.044 - 0.009 * fh) * crest * (1.0 + 0.24 * math.sin(9.0 * a + fh))
					pos := pool_c + Vec3{3.75 * rad * math.cos(a), py, 2.75 * rad * math.sin(a)}
					col := mix_vec4({0.46, 0.76, 0.77, MAT_WATER}, {0.96, 0.985, 0.965, MAT_WATER}, crest * (0.82 + 0.18 * math.sin(17.0 * a + fh)))
					col.w = MAT_WATER
					append(&m.verts, Vertex3D{pos, {0, 1, 0}, col, {0.14, crest}})
				}
			}
			for j in 0 ..< RAD_STEPS {
				for i in 0 ..< RING_SEGS {
					a := r_base + u32(j * r_stride + i)
					b := a + 1
					c := r_base + u32((j + 1) * r_stride + i + 1)
					d := r_base + u32((j + 1) * r_stride + i)
					append(&m.indices, a, b, c, a, c, d)
				}
			}
		}

		// Two fine 192x4 interstitial plunge-pool ripple rings (Recipe 088 -- exact {0,1,0} normal & uv.x == 0.14!)
		INTER_SEGS :: 192
		INTER_RAD  :: 4
		inter_r := [2]f32{0.355, 0.505}
		for rk in 0 ..< 2 {
			r_base := u32(len(m.verts))
			r_stride :: INTER_SEGS + 1
			for j in 0 ..= INTER_RAD {
				q := f32(j) * 0.5 - 1.0
				crest := 1.0 - q * q
				for i in 0 ..= INTER_SEGS {
					a := math.TAU * f32(i % INTER_SEGS) / f32(INTER_SEGS)
					rad := inter_r[rk] + 0.006 * math.sin(9.0 * a + f32(rk)) + 0.007 * q
					pos := Vec3{-13.40 + 3.75 * rad * math.cos(a), -0.324 + 0.012 * crest, 6.35 + 2.75 * rad * math.sin(a)}
					rgb := lerp_vec3({0.475, 0.765, 0.775}, {0.895, 0.955, 0.945}, crest * (0.69 + 0.18 * math.sin(13.0 * a + f32(rk))))
					append(&m.verts, Vertex3D{pos, {0, 1, 0}, {rgb.x, rgb.y, rgb.z, MAT_WATER}, {0.14, crest}})
				}
			}
			for j in 0 ..< INTER_RAD {
				for i in 0 ..< INTER_SEGS {
					a := r_base + u32(j * r_stride + i)
					b := a + 1
					c := r_base + u32((j + 1) * r_stride + i + 1)
					d := r_base + u32((j + 1) * r_stride + i)
					append(&m.indices, a, b, c, a, c, d)
				}
			}
		}
	}

	// 2B. Curved glistening splash impact crown where the Mountain Spring bamboo stream enters the basin (Recipe 087)
	//     Uses exact {0, 1, 0} normal so sway_mode==4 preserves exact vertical pinning above basin water Y = spy + 0.625!
	{
		spy := max(terrain_height(SPRING_POS.x, SPRING_POS.z), -0.35)
		O := Vec3{SPRING_POS.x - 0.05, spy + 0.625, SPRING_POS.z}
		sp_rip :: proc(d: f32) -> f32 {
			env := smoothstep(0.02, 0.11, d) * (1.0 - smoothstep(0.16, 0.86, d))
			return 0.0085 * env * math.sin(d * (math.TAU / 0.19))
		}
		CR_ANG :: 144
		CR_RAD :: 10
		cb := u32(len(m.verts))
		for i in 0 ..= CR_RAD {
			u := f32(i) / f32(CR_RAD)
			r := 0.043 + 0.074 * u
			su := math.sin(math.PI * u)
			rgb := lerp_vec3({0.168, 0.462, 0.493}, {0.623, 0.829, 0.813}, su)
			col := Vec4{rgb.x, rgb.y, rgb.z, MAT_WATER}
			uv_f := Vec2{0.14, 0.34 + 0.58 * su}
			for j in 0 ..< CR_ANG {
				a := math.TAU * f32(j) / f32(CR_ANG)
				H := 0.040 + 0.012 * math.sin(7.0 * a) + 0.006 * math.cos(11.0 * a)
				pos := O + Vec3{r * math.cos(a), sp_rip(r) - 0.012 + H * su, r * math.sin(a)}
				append(&m.verts, Vertex3D{pos, {0, 1, 0}, col, uv_f})
			}
		}
		for i in 0 ..< CR_RAD {
			r0 := cb + u32(i * CR_ANG)
			r1 := r0 + CR_ANG
			for j in 0 ..< CR_ANG {
				jn := u32((j + 1) % CR_ANG)
				ia, ib, ic, id := r0 + u32(j), r0 + jn, r1 + jn, r1 + u32(j)
				nature_push_indexed_tri(&m, ia, ib, ic, {0, 1, 0})
				nature_push_indexed_tri(&m, ia, ic, id, {0, 1, 0})
			}
		}

		// Pass-4 Zenith Sparkling Beaded Splash Droplets around Mountain Spring Impact Crown (Recipe 088)
		// 12 staggered sprays x 3 tear-shaped droplets (12 lon x 6 lat), exact {0,1,0} normal for sway_mode==4 pinning!
		Y_up := Vec3{0, 1, 0}
		bead_uv := Vec2{0.14, 0.94}
		for k in 0 ..< 12 {
			for j in 0 ..< 3 {
				a := math.TAU * (f32(k) + 0.12 * f32(j)) / 12.0
				v := f32(j)
				d := 0.074 + 0.026 * v + 0.005 * math.cos(7.0 * a)
				H := 0.077 + 0.016 * math.sin(5.0 * a)
				C := O + Vec3{d * math.cos(a), sp_rip(d) + H * (1.0 - 0.19 * (v - 1.0) * (v - 1.0)), d * math.sin(a)}
				r := 0.0068 - 0.00135 * v
				ry := 1.32 * r

				// Store exact {0,1,0} vertex normals for sway_mode==4 vertical pin, wind with true ellipsoid normals!
				geom_ns: [62]Vec3
				bot_v := u32(len(m.verts))
				c_bot := lerp_vec3({0.371, 0.713, 0.752}, {0.891, 0.973, 0.949}, 0.0)
				append(&m.verts, Vertex3D{C + Vec3{0, -ry, 0}, Y_up, {c_bot.x, c_bot.y, c_bot.z, MAT_WATER}, bead_uv})
				geom_ns[0] = {0, -1, 0}

				in_v := u32(len(m.verts))
				for li in 1 ..= 5 {
					phi := -math.PI * 0.5 + math.PI * f32(li) / 6.0
					cp, sp_s := math.cos(phi), math.sin(phi)
					for si in 0 ..< 12 {
						th := math.TAU * f32(si) / 12.0
						off := Vec3{r * cp * math.cos(th), ry * sp_s, r * cp * math.sin(th)}
						gn := nature_safe_norm({off.x, off.y / 1.7424, off.z}, Y_up)
						rgb := lerp_vec3({0.371, 0.713, 0.752}, {0.891, 0.973, 0.949}, 0.5 + 0.5 * gn.y)
						append(&m.verts, Vertex3D{C + off, Y_up, {rgb.x, rgb.y, rgb.z, MAT_WATER}, bead_uv})
						geom_ns[1 + (li - 1) * 12 + si] = gn
					}
				}
				top_v := u32(len(m.verts))
				c_top := lerp_vec3({0.371, 0.713, 0.752}, {0.891, 0.973, 0.949}, 1.0)
				append(&m.verts, Vertex3D{C + Vec3{0, ry, 0}, Y_up, {c_top.x, c_top.y, c_top.z, MAT_WATER}, bead_uv})
				geom_ns[61] = {0, 1, 0}

				for si in 0 ..< 12 {
					sn := (si + 1) % 12
					nature_push_indexed_tri(&m, bot_v, in_v + u32(si), in_v + u32(sn), geom_ns[0] + geom_ns[1 + si] + geom_ns[1 + sn])
					nature_push_indexed_tri(&m, top_v, in_v + 48 + u32(sn), in_v + 48 + u32(si), geom_ns[61] + geom_ns[49 + sn] + geom_ns[49 + si])
				}
				for li in 0 ..< 4 {
					r0 := in_v + u32(li * 12)
					r1 := r0 + 12
					g0 := 1 + li * 12
					g1 := g0 + 12
					for si in 0 ..< 12 {
						sn := (si + 1) % 12
						ia, ib, ic, id := r0 + u32(si), r1 + u32(si), r1 + u32(sn), r0 + u32(sn)
						exp_n := geom_ns[g0 + si] + geom_ns[g1 + si] + geom_ns[g1 + sn] + geom_ns[g0 + sn]
						nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(&m, ia, ic, id, exp_n)
					}
				}
			}
		}

		// Pass-5 Singularity (Recipe 086): 24 delicate sparkling satellite splash beads around the Spring crown (6x12, exact {0,1,0} normals)
		for k in 0 ..< 24 {
			a := f32(math.TAU) * (f32(k) + f32(0.37)) / f32(24.0)
			h := hash_u32(86290 + u32(k))
			d := f32(0.096) + f32(0.046) * h
			C := O + Vec3{d * math.cos(a), f32(0.045) + f32(0.048) * h + f32(0.009) * math.sin(f32(7.0) * a), d * math.sin(a)}
			r := f32(0.0023) + f32(0.0026) * h
			ry := f32(1.32) * r

			geom_ns: [62]Vec3
			bot_v := u32(len(m.verts))
			c_bot := Vec3{0.371, 0.713, 0.752}
			append(&m.verts, Vertex3D{C + Vec3{0, -ry, 0}, Y_up, {c_bot.x, c_bot.y, c_bot.z, MAT_WATER}, bead_uv})
			geom_ns[0] = {0, -1, 0}

			in_v := u32(len(m.verts))
			for li in 1 ..= 5 {
				phi := -f32(math.PI) * f32(0.5) + f32(math.PI) * f32(li) / f32(6.0)
				cp, sp_s := math.cos(phi), math.sin(phi)
				for si in 0 ..< 12 {
					th := f32(math.TAU) * f32(si) / f32(12.0)
					off := Vec3{r * cp * math.cos(th), ry * sp_s, r * cp * math.sin(th)}
					gn := nature_safe_norm({off.x, off.y / f32(1.7424), off.z}, Y_up)
					rgb := lerp_vec3({0.371, 0.713, 0.752}, {0.891, 0.973, 0.949}, f32(0.5) + f32(0.5) * gn.y)
					append(&m.verts, Vertex3D{C + off, Y_up, {rgb.x, rgb.y, rgb.z, MAT_WATER}, bead_uv})
					geom_ns[1 + (li - 1) * 12 + si] = gn
				}
			}
			top_v := u32(len(m.verts))
			c_top := Vec3{0.891, 0.973, 0.949}
			append(&m.verts, Vertex3D{C + Vec3{0, ry, 0}, Y_up, {c_top.x, c_top.y, c_top.z, MAT_WATER}, bead_uv})
			geom_ns[61] = {0, 1, 0}

			for si in 0 ..< 12 {
				sn := (si + 1) % 12
				nature_push_indexed_tri(&m, bot_v, in_v + u32(si), in_v + u32(sn), geom_ns[0] + geom_ns[1 + si] + geom_ns[1 + sn])
				nature_push_indexed_tri(&m, top_v, in_v + 48 + u32(sn), in_v + 48 + u32(si), geom_ns[61] + geom_ns[49 + sn] + geom_ns[49 + si])
			}
			for li in 0 ..< 4 {
				r0 := in_v + u32(li * 12)
				r1 := r0 + 12
				g0 := 1 + li * 12
				g1 := g0 + 12
				for si in 0 ..< 12 {
					sn := (si + 1) % 12
					ia, ib, ic, id := r0 + u32(si), r1 + u32(si), r1 + u32(sn), r0 + u32(sn)
					exp_n := geom_ns[g0 + si] + geom_ns[g1 + si] + geom_ns[g1 + sn] + geom_ns[g0 + sn]
					nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(&m, ia, ic, id, exp_n)
				}
			}
		}

		// 2C. Pass-4 Zenith Translucent Spring Runoff Streamlet Ribbon winding between the 4 flagstones (Recipe 086)
		//     Uses exact {0, 1, 0} normal so sway_mode==4 stays vertically pinned & renders crystal shallow water!
		sp_run := Vec3{SPRING_POS.x, spy, SPRING_POS.z}
		step_run := Vec3{SPRING_POS.x + 1.68, terrain_height(SPRING_POS.x + 1.68, SPRING_POS.z), SPRING_POS.z}
		z4_emit_spring_runoff_water(&m, sp_run, step_run)
	}

	// 3. PR #4 PRESERVED: Billowing soft translucent plunge-pool & ledge mist spray pillows (MAT_MIST = 0.20)
	sprays := [11][4]f32{
		{-13.3, 0.36, wf_z(-13.5),        1.95},
		{-13.5, 0.24, wf_z(-13.5) - 1.45, 1.55},
		{-13.5, 0.26, wf_z(-13.5) + 1.45, 1.60},
		{-12.2, 0.85, wf_z(-12.5) - 1.20, 1.55},
		{-12.0, 0.74, wf_z(-12.5) + 1.30, 1.60},
		{-14.2, 1.38, wf_z(-14.2),        1.45},
		{-16.6, y_low + 0.46, wf_z(-16.6), 1.42},
		{-16.8, y_low + 0.32, wf_z(-16.6) - 1.25, 1.15},
		{-20.3, y_mid + 0.42, wf_z(-20.3), 1.30},
		{-11.0, 0.58, wf_z(-11.2) + 0.25, 2.05},
		{-13.6, 0.92, wf_z(-13.6),        1.72},
	}
	for sp, i in sprays {
		c := Vec3{sp[0], sp[1], sp[2]}
		r := sp[3]
		h := r * (0.57 + 0.045 * math.sin(f32(i) * 2.31))
		for p_i in 0 ..< 2 {
			a := f32(i) * 0.7 + f32(p_i) * (math.PI * 0.5)
			w := Vec3{math.cos(a), 0, math.sin(a)} * (r * (0.96 + 0.04 * math.cos(f32(i) * 1.73)))
			n := nature_safe_norm({-math.sin(a), 0.35, math.cos(a)}, {1, 0, 0})
			add_quad_uv(
				&m,
				c - w + Vec3{0, -h * 0.35, 0},
				c + w + Vec3{0, -h * 0.35, 0},
				c + w + Vec3{0,  h, 0},
				c - w + Vec3{0,  h, 0},
				n, n, n, n,
				mist_col, mist_col, mist_col, mist_col,
				{0, 0}, {1, 0}, {1, 1}, {0, 1},
			)
		}
	}

	return m
}


// =========================================================================
// 3E. SCULPTED VELVET CATTAILS, FLOATING LOTUS EDDIES & DRESSED FOLIAGE MESH
// =========================================================================

// Sculpted plump beveled dark-velvet cattail seed-head clump (22 mottled velvet profile bands),
// continuous 16-sided nodal stalks, 5 arching sedge ribbons + 7 slender folded golden-tipped sedge blades (Recipe 085),
// plus Pass-4 Zenith Marsh extras (Recipe 093): velvet mottling, 2 folded bracts/stalk, 3 extra golden-tipped
// double-sided sedge blades & 1 blooming blue-violet water iris spike on accepted extra_cattails sites!
@(private="file")
add_cattail_clump :: proc(m: ^Mesh_Data, base: Vec3, scale, yaw: f32, seed: u32, stalk_count := 4, zenith_marsh := false) {
	s := clamp(scale, f32(0.55), f32(1.50))
	up := Vec3{0, 1, 0}
	b_cx, b_rz, b_yaw := bridge_frame()
	marsh_pt_ok :: proc(px, pz, b_cx, b_rz, b_yaw: f32) -> bool {
		if abs(px - road_center_x(pz)) < 3.55 { return false }
		bl := rot_y({px - b_cx, 0, pz - b_rz}, -b_yaw)
		if abs(bl.x) < 4.2 && abs(bl.z) < 8.4 { return false }
		if abs(px + 3.6) < 2.6 && abs(pz - 5.30) < 2.6 { return false }
		if abs(px - 12.5) < 2.4 && abs(pz - 7.0) < 2.4 { return false }
		return true
	}

	stem_lo   := Vec4{0.23, 0.36, 0.15, MAT_MATTE}
	stem_hi   := Vec4{0.50, 0.56, 0.25, MAT_MATTE}
	velvet_dk := Vec4{0.22, 0.10, 0.055, MAT_MATTE}
	velvet_md := Vec4{0.40, 0.21, 0.105, MAT_MATTE}
	velvet_hi := Vec4{0.52, 0.30, 0.145, MAT_MATTE}
	blade_lo  := Vec4{0.15, 0.28, 0.11, MAT_MATTE}
	blade_hi  := Vec4{0.44, 0.56, 0.22, MAT_MATTE}

	// 22-ring profile with 6 subtle mottled velvet micro-bands in ascending axial order
	prof := [22][2]f32{
		{0.000, 0.0110}, {0.004, 0.0200}, {0.011, 0.0290}, {0.022, 0.0350},
		{0.028, 0.0376}, {0.033, 0.0384}, // inserted velvet pair 0
		{0.038, 0.0380}, {0.065, 0.0390},
		{0.079, 0.0398}, {0.084, 0.0391}, // inserted velvet pair 1
		{0.105, 0.0390}, {0.145, 0.0380},
		{0.157, 0.0382}, {0.163, 0.0374}, // inserted velvet pair 2
		{0.174, 0.0360}, {0.193, 0.0310}, {0.206, 0.0230}, {0.214, 0.0140},
		{0.218, 0.0070}, {0.224, 0.0055}, {0.298, 0.0030}, {0.315, 0.0010},
	}
	orig_ord := [22]int{0, 1, 2, 3, -1, -2, 4, 5, -1, -2, 6, 7, -1, -2, 8, 9, 10, 11, 12, 13, 14, 15}

	// 1. Continuous 16-sided stalk -> plush mottled dark-velvet cattail head -> pale apical spike
	for ri in 0 ..< stalk_count {
		rs := seed + u32(ri * 31 + 7)
		ang := yaw + f32(ri) * 2.399963 + (hash_u32(rs) - 0.5) * 0.42
		rad := (0.06 + 0.30 * hash_u32(rs + 1)) * s
		h := (1.02 + 0.56 * hash_u32(rs + 2)) * s
		lean := (0.14 + 0.22 * hash_u32(rs + 3)) * s
		d := Vec3{math.cos(ang), 0, math.sin(ang)}
		root := base + d * rad + Vec3{0, -0.10, 0}
		root.y = min(root.y, raw_terrain_height(root.x, root.z) - 0.10)

		P: [35]Vec3
		R: [35]f32
		C: [35]Vec4
		is_ins: [35]bool
		for j in 0 ..< 13 {
			t := 0.75 * f32(j) / 12.0
			P[j] = root + up * (h * t) + d * (lean * t * t)
			R[j] = s * (0.014 - 0.005 * t)
			if j == 4 || j == 9 { R[j] *= 1.18 }
			C[j] = mix_vec4(stem_lo, stem_hi, t)
			if j == 0 { C[j] = {0.17, 0.26, 0.09, MAT_MATTE} }
		}
		ax := nature_safe_norm(up * h + d * (1.75 * lean), up)
		hb := root + up * (0.7625 * h) + d * (0.584375 * lean)
		for j in 0 ..< 22 {
			P[j + 13] = hb + ax * (prof[j][0] * s)
			R[j + 13] = prof[j][1] * s
			ord := orig_ord[j]
			if ord < 0 {
				is_ins[j + 13] = true
				C[j + 13] = (ord == -1) ? Vec4{0.365, 0.192, 0.102, MAT_MATTE} : Vec4{0.285, 0.135, 0.072, MAT_MATTE}
			} else {
				C[j + 13] = mix_vec4(velvet_dk, velvet_md, f32(ord) / 15.0)
				if ord == 10 || ord == 11 { C[j + 13] = velvet_hi }
				if ord >= 12 { C[j + 13] = {0.83, 0.69, 0.41, MAT_MATTE} }
			}
		}

		off := u32(len(m.verts))
		U := Vec3{-d.z, 0, d.x}
		T0 := nature_safe_norm(P[1] - P[0], up)
		T_top := nature_safe_norm(P[34] - P[33], ax)
		for j in 0 ..< 35 {
			l_idx, r_idx := max(0, j - 1), min(34, j + 1)
			D := P[r_idx] - P[l_idx]
			T := nature_safe_norm(D, up)
			V := vec3_cross(T, U)
			dlen := math.sqrt(D.x * D.x + D.y * D.y + D.z * D.z)
			for k in 0 ..< 16 {
				a := math.TAU * f32(k) / 16.0
				N := U * math.cos(a) + V * math.sin(a)
				n := nature_safe_norm(N * dlen - T * (R[r_idx] - R[l_idx]), N)
				vc := C[j]
				rj_eff := R[j]
				if zenith_marsh && j >= 14 && j <= 29 {
					rj_eff = R[j] * (f32(1.0) + f32(0.027) * math.sin(f32(5.0) * a + f32(0.71) * f32(j)) + f32(0.014) * math.cos(f32(7.0) * a - f32(1.13) * f32(j)))
					m_v := f32(0.91) + f32(0.18) * hash_u32(rs + u32(97 * j + k))
					v_rgb := lerp_vec3({0.092, 0.033, 0.018}, {0.285, 0.119, 0.054}, f32(j - 14) / f32(15.0)) * m_v
					vc = {min(v_rgb.x, 1.0), min(v_rgb.y, 1.0), min(v_rgb.z, 1.0), MAT_MATTE}
				} else if zenith_marsh && j >= 13 && j <= 30 {
					m_v := 0.93 + 0.14 * hash_u32(rs + u32(97 * j + k))
					v_rgb := lerp_vec3({0.145, 0.061, 0.032}, {0.345, 0.157, 0.073}, f32(j - 13) / 17.0) * m_v
					vc = {min(v_rgb.x, 1.0), min(v_rgb.y, 1.0), min(v_rgb.z, 1.0), MAT_MATTE}
				} else if is_ins[j] {
					m_var := 0.96 + 0.08 * hash_u32(rs + u32(j * 67 + k))
					vc = {vc.x * m_var, vc.y * m_var, vc.z * m_var, MAT_MATTE}
				}
				append(&m.verts, Vertex3D{P[j] + N * rj_eff, n, vc, {0, 0}})
				if j > 0 {
					i_v := off + u32((j - 1) * 16 + k)
					q_v := off + u32((j - 1) * 16 + (k + 1) % 16)
					append(&m.indices, i_v, q_v, q_v + 16, i_v, q_v + 16, i_v + 16)
				}
			}
		}
		// Recompute wrapped central-difference normals on perturbed velvet cattail rings (j=14..29, Recipe 090)
		if zenith_marsh {
			for j in 14 ..= 29 {
				for k in 0 ..< 16 {
					km := (k + 15) % 16
					kp := (k + 1) % 16
					vi := int(off) + j * 16 + k
					da := m.verts[int(off) + j * 16 + kp].pos - m.verts[int(off) + j * 16 + km].pos
					dt := m.verts[int(off) + (j + 1) * 16 + k].pos - m.verts[int(off) + (j - 1) * 16 + k].pos
					old_n := m.verts[vi].normal
					nn := nature_safe_norm(vec3_cross(dt, da), old_n)
					if mesh_dot(nn, old_n) < 0 { nn = -nn }
					m.verts[vi].normal = nn
				}
			}
		}
		// Clean separate flat bottom cap (-T0) & pointed apical spike tip (+T_top)
		bot_c := u32(len(m.verts))
		append(&m.verts, Vertex3D{P[0], -T0, C[0], {0, 0}})
		bot_rim := u32(len(m.verts))
		for k in 0 ..< 16 {
			append(&m.verts, Vertex3D{m.verts[off + u32(k)].pos, -T0, C[0], {0, 0}})
		}
		for k in 0 ..< 16 {
			kn := u32((k + 1) % 16)
			append(&m.indices, bot_c, bot_rim + kn, bot_rim + u32(k))
		}
		top_c := u32(len(m.verts))
		append(&m.verts, Vertex3D{P[34] + T_top * (0.002 * s), T_top, C[34], {0, 0}})
		top_rim := u32(len(m.verts))
		for k in 0 ..< 16 {
			append(&m.verts, Vertex3D{m.verts[off + 544 + u32(k)].pos, T_top, C[34], {0, 0}})
		}
		for k in 0 ..< 16 {
			kn := u32((k + 1) % 16)
			append(&m.indices, top_c, top_rim + u32(k), top_rim + kn)
		}

		// Pass-4/5 Zenith Marsh: two double-sided 8x2 folded bracts per stalk (Recipes 090 + 093)
		if zenith_marsh {
			for br_i in 0 ..< 2 {
				v_snap := len(m.verts)
				i_snap := len(m.indices)
				a_b := ang + f32(2.399963) * f32(br_i) + f32(0.42)
				Db := Vec3{math.cos(a_b), 0, math.sin(a_b)}
				Bb := Vec3{-Db.z, 0, Db.x}
				Q0 := P[9 + 3 * br_i]
				br_pts: [9][3]Vec3
				br_ok := true
				for i in 0 ..= 8 {
					t := f32(i) / f32(8.0)
					for j in 0 ..< 3 {
						u := f32(j) - f32(1.0)
						vp := Q0 + s * (up * (f32(0.175) * t - f32(0.046) * t * t) + Db * (f32(0.008) + f32(0.094) * t * t + f32(0.004) * (f32(1.0) - u * u) * (f32(1.0) - t)) + Bb * (u * (f32(0.001) + f32(0.017) * (f32(1.0) - t))))
						if !nature_finite3(vp) || !marsh_pt_ok(vp.x, vp.z, b_cx, b_rz, b_yaw) { br_ok = false }
						br_pts[i][j] = vp
					}
				}
				if br_ok {
					for side_i in 0 ..< 2 {
						sgn: f32 = (side_i == 0) ? f32(1.0) : f32(-1.0)
						bb := u32(len(m.verts))
						for i in 0 ..= 8 {
							t := f32(i) / f32(8.0)
							rgb := lerp_vec3({0.105, 0.235, 0.062}, {0.605, 0.473, 0.149}, t)
							col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
							im, ip := max(i - 1, 0), min(i + 1, 8)
							for j in 0 ..< 3 {
								jm, jp := max(j - 1, 0), min(j + 1, 2)
								dt := br_pts[ip][j] - br_pts[im][j]
								du := br_pts[i][jp] - br_pts[i][jm]
								n := nature_safe_norm(vec3_cross(dt, du), up)
								if mesh_dot(n, Db) < 0 { n = -n }
								append(&m.verts, Vertex3D{br_pts[i][j], n * sgn, col, {f32(j) * f32(0.5), t}})
							}
						}
						ref_br := Db * sgn
						for i in 0 ..< 8 {
							r0 := bb + u32(i * 3)
							r1 := r0 + 3
							for j in 0 ..< 2 {
								ia, ib, ic, id := r0 + u32(j), r0 + u32(j + 1), r1 + u32(j + 1), r1 + u32(j)
								if side_i == 0 {
									nature_push_indexed_tri(m, ia, ib, ic, ref_br)
									nature_push_indexed_tri(m, ia, ic, id, ref_br)
								} else {
									nature_push_indexed_tri(m, ia, ic, ib, ref_br)
									nature_push_indexed_tri(m, ia, id, ic, ref_br)
								}
							}
						}
					}
				} else {
					resize(&m.verts, v_snap)
					resize(&m.indices, i_snap)
				}
			}
		}
	}

	// 2. Five 16-segment arching sedge ribbons with buried terrain-anchored roots
	for bi in 0 ..< 5 {
		bs := seed + u32(bi * 47 + 19)
		a := yaw + f32(bi) * 2.399963 + hash_u32(bs) * 0.5
		d := Vec3{math.cos(a), 0, math.sin(a)}
		t_lat := Vec3{-d.z, 0, d.x}
		blen := (0.68 + 0.36 * hash_u32(bs + 1)) * s
		prev_l, prev_r: Vec3
		for j in 0 ..= 16 {
			t := f32(j) / 16.0
			pt := base + d * (0.04 * s + 0.44 * blen * t * t) + up * (blen * (1.42 * t - 0.88 * t * t))
			pt.y += (1.0 - t) * (1.0 - t) * (min(base.y, raw_terrain_height(pt.x, pt.z)) - base.y - 0.10)
			hw := (0.003 + 0.028 * math.sin(math.PI * clamp(0.08 + 0.86 * t, 0.05, 0.98))) * s
			pl, pr := pt - t_lat * hw, pt + t_lat * hw
			if j > 0 {
				bc := mix_vec4(blade_lo, blade_hi, t)
				bc.w = MAT_MATTE
				n_b := nature_safe_norm(up * (0.88 * t) - d * (1.42 - 1.76 * t), up)
				nature_emit_tri(m, prev_l, pl, pr, n_b, bc)
				nature_emit_tri(m, prev_l, pr, prev_r, n_b, bc)
			}
			prev_l, prev_r = pl, pr
		}
	}

	// 3. Seven slender folded 25x3 golden-tipped marsh sedge blades (Recipe 085)
	for bi in 0 ..< 7 {
		bs := seed + u32(791 + bi * 53)
		a := yaw + 0.83 + 2.399963 * f32(bi) + 0.24 * hash_u32(bs)
		d := Vec3{math.cos(a), 0, math.sin(a)}
		B := Vec3{-d.z, 0, d.x}
		L := s * (0.61 + 0.39 * hash_u32(bs + 1))
		O := base + d * (0.035 * s)
		O.y = min(base.y, raw_terrain_height(O.x, O.z)) - 0.10

		sb := u32(len(m.verts))
		ns_ref: [25]Vec3
		for j in 0 ..= 24 {
			t := f32(j) / 24.0
			P := O + d * (0.43 * L * t * t) + up * (L * (1.67 * t - 1.12 * t * t))
			T := nature_safe_norm(d * (0.86 * t) + up * (1.67 - 2.24 * t), up)
			N := nature_safe_norm(vec3_cross(B, T), up)
			ns_ref[j] = N
			w := s * (0.0018 + 0.014 * math.sin(math.PI * (0.10 + 0.89 * t)))
			rgb := lerp_vec3({0.135, 0.265, 0.095}, {0.405, 0.535, 0.185}, t)
			rgb = lerp_vec3(rgb, {0.820, 0.625, 0.270}, smoothstep(0.76, 1.0, t))
			c_e := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
			c_m := Vec4{min(rgb.x * 1.08, 0.98), min(rgb.y * 1.08, 0.98), min(rgb.z * 1.08, 0.98), MAT_MATTE}
			nl := nature_safe_norm(N - B * 0.23, N)
			nr := nature_safe_norm(N + B * 0.23, N)
			append(
				&m.verts,
				Vertex3D{P - B * w, nl, c_e, {0, 0}},
				Vertex3D{P + N * (0.23 * w), N, c_m, {0, 0}},
				Vertex3D{P + B * w, nr, c_e, {0, 0}},
			)
		}
		for j in 0 ..< 24 {
			r0 := sb + u32(j * 3)
			r1 := r0 + 3
			ref := nature_safe_norm(ns_ref[j] + ns_ref[j + 1], up)
			for k in 0 ..< 2 {
				ia, ib, ic, id := r0 + u32(k), r0 + u32(k + 1), r1 + u32(k + 1), r1 + u32(k)
				nature_push_indexed_tri(m, ia, ib, ic, ref)
				nature_push_indexed_tri(m, ia, ic, id, ref)
			}
		}
	}

	// 4. Pass-4 Zenith Marsh Additions (Recipe 093): 3 double-sided folded golden-tipped sedges + 1 blooming blue-violet water iris!
	if zenith_marsh {
		// 4A. Three double-sided folded golden-tipped sedge blades (12 segs)
		for bi in 0 ..< 3 {
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			a := yaw + 1.37 + 2.399963 * f32(bi)
			D := Vec3{math.cos(a), 0, math.sin(a)}
			B := Vec3{-D.z, 0, D.x}
			O := base + D * (0.048 * s)
			O.y = min(base.y, raw_terrain_height(O.x, O.z)) - 0.10
			L := s * (0.76 + 0.065 * f32(bi))

			s_ok := true
			ns_r: [13]Vec3
			for side_i in 0 ..< 2 {
				sgn: f32 = (side_i == 0) ? 1.0 : -1.0
				sb := u32(len(m.verts))
				for j in 0 ..= 12 {
					t := f32(j) / 12.0
					P := O + D * (0.36 * L * t * t) + up * (L * (1.64 * t - 1.03 * t * t))
					T := nature_safe_norm(D * (0.72 * t) + up * (1.64 - 2.06 * t), up)
					N := nature_safe_norm(vec3_cross(B, T), up)
					ns_r[j] = N
					w := s * (0.0014 + 0.012 * math.sin(math.PI * (0.12 + 0.87 * t)))
					rgb := lerp_vec3({0.105, 0.235, 0.075}, {0.43, 0.57, 0.17}, t)
					rgb = lerp_vec3(rgb, {0.91, 0.715, 0.285}, smoothstep(0.72, 1.0, t))
					c_e := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					c_m := Vec4{min(rgb.x * 1.07, 1.0), min(rgb.y * 1.07, 1.0), min(rgb.z * 1.07, 1.0), MAT_MATTE}
					nl := nature_safe_norm(N - B * 0.26, N) * sgn
					nm := N * sgn
					nr := nature_safe_norm(N + B * 0.26, N) * sgn
					p_l, p_m, p_r := P - B * w, P + N * (0.26 * w), P + B * w
					if !nature_finite3(p_l) || !nature_finite3(p_m) || !nature_finite3(p_r) ||
					   !marsh_pt_ok(p_l.x, p_l.z, b_cx, b_rz, b_yaw) ||
					   !marsh_pt_ok(p_r.x, p_r.z, b_cx, b_rz, b_yaw) {
						s_ok = false
						break
					}
					append(&m.verts, Vertex3D{p_l, nl, c_e, {0, 0}}, Vertex3D{p_m, nm, c_m, {0, 0}}, Vertex3D{p_r, nr, c_e, {0, 0}})
				}
				if !s_ok { break }
				for j in 0 ..< 12 {
					r0 := sb + u32(j * 3)
					r1 := r0 + 3
					ref := nature_safe_norm(ns_r[j] + ns_r[j + 1], up) * sgn
					for k in 0 ..< 2 {
						ia, ib, ic, id := r0 + u32(k), r0 + u32(k + 1), r1 + u32(k + 1), r1 + u32(k)
						nature_push_indexed_tri(m, ia, ib, ic, ref)
						nature_push_indexed_tri(m, ia, ic, id, ref)
					}
				}
			}
			if !s_ok {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}

		// 4B. One blooming blue-violet Water Iris spike (8-sided stem + 3 drooping golden-bearded falls + 3 upright standards)
		{
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			a_ir := yaw + 2.17
			D_ir := Vec3{math.cos(a_ir), 0, math.sin(a_ir)}
			O_ir := base + D_ir * (0.115 * s)
			O_ir.y = min(base.y, raw_terrain_height(O_ir.x, O_ir.z)) - 0.10
			A_ir := O_ir + up * (0.82 * s)
			iris_ok := nature_finite3(O_ir) && nature_finite3(A_ir) && marsh_pt_ok(O_ir.x, O_ir.z, b_cx, b_rz, b_yaw)

			if iris_ok {
				// 8-sided tapered stem O_ir -> A_ir
				r_bot := 0.007 * s
				r_top := 0.004 * s
				sl_ir := (r_bot - r_top) / max(0.82 * s, f32(1e-3))
				stem_c := Vec4{0.17, 0.355, 0.125, MAT_MATTE}
				stb := u32(len(m.verts))
				for k in 0 ..< 8 {
					th := math.TAU * f32(k) / 8.0
					rad_d := Vec3{math.cos(th), 0, math.sin(th)}
					nrm := nature_safe_norm(rad_d + up * sl_ir, rad_d)
					append(&m.verts, Vertex3D{O_ir + rad_d * r_bot, nrm, stem_c, {0, 0}})
				}
				for k in 0 ..< 8 {
					th := math.TAU * f32(k) / 8.0
					rad_d := Vec3{math.cos(th), 0, math.sin(th)}
					nrm := nature_safe_norm(rad_d + up * sl_ir, rad_d)
					append(&m.verts, Vertex3D{A_ir + rad_d * r_top, nrm, stem_c, {0, 0}})
				}
				for k in 0 ..< 8 {
					kn := u32((k + 1) % 8)
					ia, ib, ic, id := stb + u32(k), stb + kn, stb + 8 + kn, stb + 8 + u32(k)
					exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(m, ia, ic, id, exp_n)
				}

				// 6 double-sided iris petals (even: drooping golden-bearded falls, odd: upright violet standards)
				for pi in 0 ..< 6 {
					pa := yaw + math.TAU * f32(pi) / 6.0
					Dp := Vec3{math.cos(pa), 0, math.sin(pa)}
					Bp := Vec3{-Dp.z, 0, Dp.x}
					is_fall := (pi % 2 == 0)

					q_c: [9]Vec3
					q_w: [9]f32
					q_n: [9]Vec3
					for j in 0 ..= 8 {
						t := f32(j) / 8.0
						if is_fall {
							q_c[j] = A_ir + (Dp * (0.112 * t) + up * (0.105 * t - 0.139 * t * t)) * s
							q_w[j] = s * (0.002 + 0.027 * math.sin(math.PI * (0.04 + 0.92 * t)))
						} else {
							q_c[j] = A_ir + (Dp * (0.044 * t) + up * (0.121 * t - 0.026 * t * t)) * s
							q_w[j] = s * 0.72 * (0.002 + 0.027 * math.sin(math.PI * (0.04 + 0.92 * t)))
						}
					}
					for j in 0 ..= 8 {
						along := q_c[min(j + 1, 8)] - q_c[max(j - 1, 0)]
						q_n[j] = nature_safe_norm(vec3_cross(Bp, along), up)
					}

					for side_i in 0 ..< 2 {
						sgn: f32 = (side_i == 0) ? 1.0 : -1.0
						pb := u32(len(m.verts))
						for j in 0 ..= 8 {
							t := f32(j) / 8.0
							Q := q_c[j]
							w := q_w[j]
							N := q_n[j]
							rgb := lerp_vec3({0.235, 0.145, 0.53}, {0.385, 0.395, 0.865}, t)
							c_e := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
							c_m := c_e
							if is_fall && t < 0.55 {
								c_m = {0.95, 0.705, 0.205, MAT_MATTE}
							}
							nl := nature_safe_norm(N - Bp * 0.21, N) * sgn
							nm := N * sgn
							nr := nature_safe_norm(N + Bp * 0.21, N) * sgn
							p_l, p_m, p_r := Q - Bp * w, Q + up * (0.21 * w), Q + Bp * w
							if !nature_finite3(p_l) || !nature_finite3(p_m) || !nature_finite3(p_r) ||
							   !marsh_pt_ok(p_l.x, p_l.z, b_cx, b_rz, b_yaw) ||
							   !marsh_pt_ok(p_r.x, p_r.z, b_cx, b_rz, b_yaw) {
								iris_ok = false
								break
							}
							append(&m.verts, Vertex3D{p_l, nl, c_e, {0, 0}}, Vertex3D{p_m, nm, c_m, {0, 0}}, Vertex3D{p_r, nr, c_e, {0, 0}})
						}
						if !iris_ok { break }
						for j in 0 ..< 8 {
							r0 := pb + u32(j * 3)
							r1 := r0 + 3
							ref := nature_safe_norm(q_n[j] + q_n[j + 1], up) * sgn
							for k in 0 ..< 2 {
								ia, ib, ic, id := r0 + u32(k), r0 + u32(k + 1), r1 + u32(k + 1), r1 + u32(k)
								nature_push_indexed_tri(m, ia, ib, ic, ref)
								nature_push_indexed_tri(m, ia, ic, id, ref)
							}
						}
					}
					if !iris_ok { break }
				}
			}

			if !iris_ok {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}

		// 4C. Pass-5 Singularity (Recipe 090): 4 extra 16x2 double-sided golden-tipped sedges + companion 3-petal ruffled golden-bearded iris!
		for sk in 0 ..< 4 {
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			a_s := yaw + f32(0.61) + f32(2.399963) * f32(sk)
			Ds := Vec3{math.cos(a_s), 0, math.sin(a_s)}
			Bs := Vec3{-Ds.z, 0, Ds.x}
			Qs := base + Ds * (f32(0.145) * s)
			Qs.y = rendered_terrain_height(Qs.x, Qs.z, b_cx, b_rz, b_yaw) - f32(0.055)
			Ls := s * (f32(0.66) + f32(0.055) * f32(sk))
			s_pts: [17][3]Vec3
			sg_ok := nature_finite3(Qs) && marsh_pt_ok(Qs.x, Qs.z, b_cx, b_rz, b_yaw)
			for i in 0 ..= 16 {
				t := f32(i) / f32(16.0)
				w := s * (f32(0.001) + f32(0.012) * (f32(1.0) - t * t))
				for j in 0 ..< 3 {
					u := f32(j) - f32(1.0)
					vp := Qs + Ls * (Ds * (f32(0.12) * t + f32(0.54) * t * t) + up * (f32(1.18) * t - f32(0.71) * t * t * t)) + Bs * (u * w) + up * (f32(0.36) * w * (f32(1.0) - u * u))
					if !nature_finite3(vp) || !marsh_pt_ok(vp.x, vp.z, b_cx, b_rz, b_yaw) { sg_ok = false }
					s_pts[i][j] = vp
				}
			}
			if sg_ok {
				for side_i in 0 ..< 2 {
					sgn: f32 = (side_i == 0) ? f32(1.0) : f32(-1.0)
					sb := u32(len(m.verts))
					for i in 0 ..= 16 {
						t := f32(i) / f32(16.0)
						rgb := lerp_vec3({0.080, 0.217, 0.058}, {0.365, 0.535, 0.133}, t)
						rgb = lerp_vec3(rgb, {0.956, 0.718, 0.218}, karst_smooth(f32(0.76), f32(1.0), t))
						col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						im, ip := max(i - 1, 0), min(i + 1, 16)
						for j in 0 ..< 3 {
							jm, jp := max(j - 1, 0), min(j + 1, 2)
							n := nature_safe_norm(vec3_cross(s_pts[ip][j] - s_pts[im][j], s_pts[i][jp] - s_pts[i][jm]), up)
							if n.y < 0 { n = -n }
							append(&m.verts, Vertex3D{s_pts[i][j], n * sgn, col, {f32(j) * f32(0.5), t}})
						}
					}
					for i in 0 ..< 16 {
						r0 := sb + u32(i * 3)
						r1 := r0 + 3
						for j in 0 ..< 2 {
							ia, ib, ic, id := r0 + u32(j), r0 + u32(j + 1), r1 + u32(j + 1), r1 + u32(j)
							if side_i == 0 {
								nature_push_indexed_tri(m, ia, ib, ic, up)
								nature_push_indexed_tri(m, ia, ic, id, up)
							} else {
								nature_push_indexed_tri(m, ia, ic, ib, -up)
								nature_push_indexed_tri(m, ia, id, ic, -up)
							}
						}
					}
				}
			} else {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}

		// Companion 3-petal ruffled golden-bearded Sichuan marsh iris (16x8 double-sided petals)
		{
			v_snap := len(m.verts)
			i_snap := len(m.indices)
			a0 := yaw - f32(1.19)
			D0 := Vec3{math.cos(a0), 0, math.sin(a0)}
			Q0 := base + D0 * (f32(0.19) * s)
			Q0.y = rendered_terrain_height(Q0.x, Q0.z, b_cx, b_rz, b_yaw) - f32(0.065)
			A0 := Q0 + up * (f32(0.735) * s)
			comp_ok := nature_finite3(Q0) && nature_finite3(A0) && marsh_pt_ok(Q0.x, Q0.z, b_cx, b_rz, b_yaw)
			if comp_ok {
				add_cylinder_between(m, Q0, A0, f32(0.0065) * s, f32(0.0035) * s, 8, {0.119, 0.337, 0.108, MAT_MATTE}, false)
				for pk in 0 ..< 3 {
					ap := a0 + f32(2.0943951) * f32(pk)
					Dp := Vec3{math.cos(ap), 0, math.sin(ap)}
					Bp := Vec3{-Dp.z, 0, Dp.x}
					p_grid: [17][9]Vec3
					p_cols: [17][9]Vec4
					for i in 0 ..= 16 {
						t := f32(i) / f32(16.0)
						st := math.sin(f32(math.PI) * t)
						w := f32(0.002) + f32(0.047) * st * (f32(0.55) + f32(0.75) * t)
						for j in 0 ..= 8 {
							u := f32(j) * f32(0.25) - f32(1.0)
							ruff := f32(0.006) * math.sin(f32(5.0) * f32(math.PI) * u + f32(3.0) * t) * u * u * t * t
							beard := f32(0.009) * max(f32(0.0), f32(1.0) - f32(4.0) * abs(u)) * st
							vp := A0 + s * (Dp * (f32(0.005) + f32(0.123) * t) + Bp * (u * w) + up * (f32(0.094) * st - f32(0.049) * t * t + f32(0.019) * u * u * st + ruff + beard))
							if !nature_finite3(vp) || !marsh_pt_ok(vp.x, vp.z, b_cx, b_rz, b_yaw) { comp_ok = false }
							p_grid[i][j] = vp
							rgb := lerp_vec3({0.156, 0.086, 0.475}, {0.354, 0.278, 0.924}, t)
							rgb = lerp_vec3(rgb, {0.658, 0.582, 0.981}, f32(0.55) * u * u)
							b_mask := (f32(1.0) - karst_smooth(f32(0.06), f32(0.28), abs(u))) * (f32(1.0) - karst_smooth(f32(0.48), f32(0.73), t))
							rgb = lerp_vec3(rgb, {1.000, 0.694, 0.076}, b_mask)
							p_cols[i][j] = {rgb.x, rgb.y, rgb.z, MAT_MATTE}
						}
					}
					if !comp_ok { break }
					for side_i in 0 ..< 2 {
						sgn: f32 = (side_i == 0) ? f32(1.0) : f32(-1.0)
						pb := u32(len(m.verts))
						for i in 0 ..= 16 {
							im, ip := max(i - 1, 0), min(i + 1, 16)
							for j in 0 ..= 8 {
								jm, jp := max(j - 1, 0), min(j + 1, 8)
								n := nature_safe_norm(vec3_cross(p_grid[ip][j] - p_grid[im][j], p_grid[i][jp] - p_grid[i][jm]), up)
								if n.y < 0 { n = -n }
								append(&m.verts, Vertex3D{p_grid[i][j], n * sgn, p_cols[i][j], {f32(j) / f32(8.0), f32(i) / f32(16.0)}})
							}
						}
						for i in 0 ..< 16 {
							r0 := pb + u32(i * 9)
							r1 := r0 + 9
							for j in 0 ..< 8 {
								ia, ib, ic, id := r0 + u32(j), r0 + u32(j + 1), r1 + u32(j + 1), r1 + u32(j)
								if side_i == 0 {
									nature_push_indexed_tri(m, ia, ib, ic, up)
									nature_push_indexed_tri(m, ia, ic, id, up)
								} else {
									nature_push_indexed_tri(m, ia, ic, ib, -up)
									nature_push_indexed_tri(m, ia, id, ic, -up)
								}
							}
						}
					}
				}
			}
			if !comp_ok {
				resize(&m.verts, v_snap)
				resize(&m.indices, i_snap)
			}
		}
	}
}

// Pass-5 Singularity (Recipe 087): Tiny sculpted glossy jade-emerald riverbank tree-frog resting peacefully on a lily pad!
@(private="file")
s4_add_lilypad_frog :: proc(m: ^Mesh_Data, wc: Vec3, yaw, s: f32) {
	O := Vec3{wc.x, wc.y + f32(0.019), wc.z}
	P :: #force_inline proc(O: Vec3, x, y, z, yaw, s: f32) -> Vec3 {
		return O + rot_y(Vec3{x, y, z} * s, yaw)
	}
	jade_body := Vec4{0.035, 0.425, 0.205, MAT_GLAZED}
	jade_head := Vec4{0.075, 0.585, 0.295, MAT_GLAZED}
	throat_c  := Vec4{0.735, 0.845, 0.465, MAT_MATTE}
	eye_amb   := Vec4{0.825, 0.635, 0.175, MAT_GLAZED}
	pupil_ink := Vec4{0.012, 0.038, 0.025, MAT_GLAZED}
	toe_jade  := Vec4{0.255, 0.695, 0.345, MAT_GLAZED}

	add_clean_ellipsoid(m, P(O, 0, 0.019, -0.009, yaw, s), Vec3{0.029, 0.020, 0.040} * s, yaw, 10, 16, jade_body)
	add_clean_ellipsoid(m, P(O, 0, 0.026,  0.022, yaw, s), Vec3{0.033, 0.019, 0.026} * s, yaw, 10, 16, jade_head)
	add_clean_ellipsoid(m, P(O, 0, 0.014,  0.032, yaw, s), Vec3{0.023, 0.011, 0.014} * s, yaw, 8, 12, throat_c)
	for e in ([2]f32{-1.0, 1.0}) {
		add_clean_ellipsoid(m, P(O, e * 0.026, 0.014, -0.020, yaw, s), Vec3{0.016, 0.014, 0.025} * s, yaw, 8, 12, jade_body)
		add_clean_ellipsoid(m, P(O, e * 0.025, 0.010,  0.018, yaw, s), Vec3{0.008, 0.009, 0.019} * s, yaw, 6, 10, jade_head)
		add_clean_ellipsoid(m, P(O, e * 0.019, 0.041,  0.031, yaw, s), Vec3{0.009, 0.009, 0.009} * s, yaw, 8, 12, eye_amb)
		add_clean_ellipsoid(m, P(O, e * 0.019, 0.043,  0.038, yaw, s), Vec3{0.006, 0.003, 0.003} * s, yaw, 6, 8, pupil_ink)
		for j in 0 ..< 3 {
			add_clean_ellipsoid(
				m,
				P(O, e * (f32(0.025) + f32(0.005) * f32(j - 1)), f32(0.004), f32(0.036) - f32(0.003) * f32(abs(j - 1)), yaw, s),
				Vec3{0.003, 0.0025, 0.004} * s,
				yaw, 5, 8, toe_jade,
			)
		}
	}
}

// Floating notched veined emerald lotus pads (with raised primary veins & MAT_GLAZED dew drops)
// + sculpted layered blooming pale-pink lotus flowers (with foreground 96x18 veined pads w/ 7 dew drops,
// 20-petal double-layered pale-pink & ivory-tipped blossoms, 40-sector golden seed pods, 28 stamens,
// 7 hovering 3D Sichuan dragonflies & 3 glossy jade riverbank tree-frogs -- Recipe 087)!
@(private="file")
add_lotus_eddy :: proc(m: ^Mesh_Data, p: World_Prop, seed: u32) {
	s := (p.scale > 0.05) ? p.scale : 1.0
	water_y: f32 = -0.35
	bcx, brz, byaw := bridge_frame()

	to_world :: proc(p: World_Prop, s, lx, y, lz: f32) -> Vec3 {
		return Vec3{p.x, -0.35 + y, p.z} + rot_y({lx * s, 0, lz * s}, p.yaw)
	}

	emit_lotus_pad :: proc(m: ^Mesh_Data, wc: Vec3, rad, nyaw, s, water_y, bcx, brz, byaw: f32, foreground := false) -> bool {
		up := Vec3{0, 1, 0}
		// Strict 48-point rendered_terrain_height calm-water depth guard: zero pads ever touch bank/gravel!
		for k in 0 ..< 48 {
			a := math.TAU * f32(k) / 48.0
			r_g := rad * 1.04
			if rendered_terrain_height(wc.x + r_g * math.cos(a), wc.z + r_g * math.sin(a), bcx, brz, byaw) > water_y - 0.14 {
				return false
			}
		}
		if rendered_terrain_height(wc.x, wc.z, bcx, brz, byaw) > water_y - 0.14 {
			return false
		}

		col_center := Vec3{0.035, 0.245, 0.135}
		col_rim    := Vec3{0.175, 0.535, 0.265}
		col_vein   := Vec3{0.525, 0.735, 0.365}

		if foreground {
			// Pass-5 Singularity Foreground Masterwork Pad (Recipe 087): 96x18 veined notched pad + 7 MAT_GLAZED dew beads
			N_SEC :: 96
			N_RAD :: 18

			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{{wc.x, water_y + 0.019, wc.z}, {0, 0, 0}, {col_center.x, col_center.y, col_center.z, MAT_MATTE}, {0.5, 0.5}})

			for ri in 0 ..< N_RAD {
				q := f32(ri + 1) / f32(N_RAD)
				q2 := q * q
				q4 := q2 * q2
				for i in 0 ..= N_SEC {
					a := nyaw + f32(0.17) + (f32(math.TAU) - f32(0.34)) * f32(i) / f32(N_SEC)
					r_loc := rad * q * (f32(1.0) + f32(0.024) * math.sin(f32(5.0) * a + nyaw) + f32(0.012) * math.cos(f32(9.0) * a))
					dx := r_loc * math.cos(a)
					dz := r_loc * math.sin(a)
					V := f32(0.025)
					if i % 6 == 0 {
						V = f32(1.0)
					} else if i % 3 == 0 {
						V = f32(0.28)
					}
					hy := f32(0.019) + f32(0.009) * q2 + f32(0.016) * q4 + f32(0.003) * q2 * math.sin(f32(3.0) * a + nyaw) + f32(0.010) * V * q * (f32(1.0) - q)
					pos := Vec3{wc.x + dx, water_y + hy, wc.z + dz}
					rgb := lerp_vec3(lerp_vec3(col_center, col_rim, q), col_vein, f32(0.61) * V * (f32(1.0) - f32(0.35) * q))
					append(&m.verts, Vertex3D{pos, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {f32(0.5) + f32(0.5) * q * math.cos(a), f32(0.5) + f32(0.5) * q * math.sin(a)}})
				}
			}

			stride := u32(N_SEC + 1)
			first_r := c_idx + 1
			for i in 0 ..< N_SEC {
				nature_push_indexed_tri(m, c_idx, first_r + u32(i + 1), first_r + u32(i), up, true)
			}
			for ri in 0 ..< N_RAD - 1 {
				r0 := c_idx + 1 + u32(ri) * stride
				r1 := c_idx + 1 + u32(ri + 1) * stride
				for i in 0 ..< N_SEC {
					nature_push_indexed_tri(m, r0 + u32(i), r0 + u32(i + 1), r1 + u32(i + 1), up, true)
					nature_push_indexed_tri(m, r0 + u32(i), r1 + u32(i + 1), r1 + u32(i), up, true)
				}
			}
			end_v := int(len(m.verts))
			for vi in int(c_idx) ..< end_v {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, up)
			}

			// 7 glistening MAT_GLAZED water-drop beads perched naturally across the veined foreground lily pad
			dew_rc := [7][2]int{{9, 14}, {12, 44}, {7, 71}, {15, 81}, {6, 29}, {13, 62}, {10, 88}}
			dew_r  := [7]f32{0.013 * s, 0.009 * s, 0.007 * s, 0.005 * s, 0.004 * s, 0.006 * s, 0.0035 * s}
			for di in 0 ..< 7 {
				vi := int(c_idx) + 1 + dew_rc[di][0] * int(stride) + dew_rc[di][1]
				if vi < end_v {
					dv := m.verts[vi]
					R := dew_r[di]
					add_clean_ellipsoid(m, dv.pos + dv.normal * (f32(0.46) * R), {R, f32(0.72) * R, R}, 0, 8, 10, {0.73, 0.945, 0.975, MAT_GLAZED})
				}
			}
			return true
		}

		N_SEC :: 36
		N_RAD :: 10
		ring_q := [N_RAD]f32{0.07, 0.15, 0.26, 0.39, 0.53, 0.67, 0.79, 0.89, 0.96, 1.0}

		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{{wc.x, water_y + 0.019, wc.z}, {0, 0, 0}, {col_center.x, col_center.y, col_center.z, MAT_MATTE}, {0.5, 0.5}})

		for ri in 0 ..< N_RAD {
			q := ring_q[ri]
			for i in 0 ..= N_SEC {
				a := nyaw + 0.17 + (math.TAU - 0.34) * f32(i) / f32(N_SEC)
				r_loc := rad * q * (1.0 + 0.024 * math.sin(5.0 * a + nyaw) + 0.012 * math.cos(9.0 * a))
				dx := r_loc * math.cos(a)
				dz := r_loc * math.sin(a)
				vein_w := (i % 3 == 0) ? f32(0.58) : ((i % 2 == 0) ? f32(0.12) : f32(0.015))
				vein_h := (i % 3 == 0) ? (0.0014 * q * (1.0 - q) * 4.0) : f32(0.0)
				hy := 0.019 + 0.008 * q * q + 0.010 * q * q * q * q + 0.003 * q * q * math.sin(3.0 * a + nyaw) + vein_h
				pos := Vec3{wc.x + dx, water_y + hy, wc.z + dz}
				rgb := lerp_vec3(col_center, col_rim, q)
				rgb = lerp_vec3(rgb, col_vein, vein_w * (1.0 - 0.35 * q))
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {0.5 + 0.5 * q * math.cos(a), 0.5 + 0.5 * q * math.sin(a)}})
			}
		}

		stride := u32(N_SEC + 1)
		first_r := c_idx + 1
		for i in 0 ..< N_SEC {
			nature_push_indexed_tri(m, c_idx, first_r + u32(i + 1), first_r + u32(i), up, true)
		}
		for ri in 0 ..< N_RAD - 1 {
			r0 := c_idx + 1 + u32(ri) * stride
			r1 := c_idx + 1 + u32(ri + 1) * stride
			for i in 0 ..< N_SEC {
				nature_push_indexed_tri(m, r0 + u32(i), r0 + u32(i + 1), r1 + u32(i + 1), up, true)
				nature_push_indexed_tri(m, r0 + u32(i), r1 + u32(i + 1), r1 + u32(i), up, true)
			}
		}
		end_v := int(len(m.verts))
		for vi in int(c_idx) ..< end_v {
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, up)
		}

		// 3 glistening MAT_GLAZED dew drops perched naturally on the veined emerald pad surface
		dew_rc := [3][2]int{{4, 5}, {6, 17}, {3, 27}}
		dew_r  := [3]f32{0.011 * s, 0.008 * s, 0.005 * s}
		for di in 0 ..< 3 {
			vi := int(c_idx) + 1 + dew_rc[di][0] * int(stride) + dew_rc[di][1]
			if vi < end_v {
				dv := m.verts[vi]
				R := dew_r[di]
				add_clean_ellipsoid(m, dv.pos + dv.normal * (0.46 * R), {R, 0.72 * R, R}, 0, 6, 8, {0.69, 0.91, 0.92, MAT_GLAZED})
			}
		}
		return true
	}

	emit_lotus_bloom :: proc(m: ^Mesh_Data, wc: Vec3, bh, tilt_a, s, water_y, bcx, brz, byaw: f32, is_bud: bool, foreground := false) {
		up := Vec3{0, 1, 0}
		if rendered_terrain_height(wc.x, wc.z, bcx, brz, byaw) > water_y - 0.14 {
			return
		}
		stem_c := Vec4{0.205, 0.395, 0.175, MAT_MATTE}
		calyx_c := Vec3{0.48, 0.60, 0.28}
		td := Vec3{math.cos(tilt_a), 0, math.sin(tilt_a)}

		// Local graceful tilted flower frame
		Y := nature_safe_norm(up + Vec3{0.24, 0, 0.07}, up)
		X := nature_safe_norm(vec3_cross(Y, {0, 0, 1}), {1, 0, 0})
		Z := vec3_cross(X, Y)

		if foreground {
			// Pass-5 Singularity Foreground Lotus Masterwork (Recipe 087):
			// 17-station arching 16-sided stem + 20-petal (2x10, 24x14) double-layered pale-pink & ivory-tipped blossom
			// + 40-sector sculpted golden flat-topped seed pod + 28 golden stamen filaments & gleaming anthers!
			st_pts: [17]Vec3
			st_rad: [17]f32
			for j in 0 ..< 17 {
				t := f32(j) / 16.0
				st_pts[j] = wc + up * (-0.08 + (bh + 0.08) * t) + td * (s * (0.022 * t + 0.052 * math.sin(math.PI * t)))
				st_rad[j] = s * (0.011 - 0.0035 * t)
			}
			add_tube_path(m, st_pts[:], st_rad[:], 16, stem_c)
			bud_o := st_pts[16]

			open_reach := [2]f32{0.116, 0.079}
			open_H     := [2]f32{0.064, 0.094}
			bud_reach  := [2]f32{0.032, 0.022}
			bud_H      := [2]f32{0.115, 0.137}

			PJ :: 24
			PI :: 14
			PSTRIDE :: PI + 1
			for w in 0 ..< 2 {
				for k in 0 ..< 10 {
					a := tilt_a + f32(math.PI) * f32(2 * k + w) / f32(10.0)
					d := X * math.cos(a) + Z * math.sin(a)
					l := -X * math.sin(a) + Z * math.cos(a)
					base := u32(len(m.verts))
					for j in 0 ..= PJ {
						t := f32(j) / f32(PJ)
						b := max(f32(0.0), math.sin(f32(math.PI) * t))
						r, W_p, h_p: f32
						if is_bud {
							r = f32(0.006) * (f32(1.0) - t) + f32(0.0018) * t + bud_reach[w] * b
							W_p = r * (f32(0.365) + f32(0.065) * b)
							h_p = bud_H[w] * t
						} else {
							r = f32(0.008) + open_reach[w] * t * (f32(1.48) - f32(0.48) * t)
							W_p = r * (f32(0.044) + f32(0.353) * b)
							h_p = open_H[w] * t - f32(0.009) * b
						}
						for i in 0 ..= PI {
							u := f32(i) / f32(7.0) - f32(1.0)
							pos := bud_o + (d * (r - f32(0.14) * W_p * u * u) + l * (W_p * u) + Y * (h_p + f32(0.38) * W_p * u * u + f32(0.0012) * b * math.cos(f32(3.0) * f32(math.PI) * u))) * s
							rgb: Vec3
							if is_bud {
								rgb = lerp_vec3({1.0, 0.725, 0.755}, {0.855, 0.175, 0.365}, t)
							} else {
								rgb = lerp_vec3({1.0, 0.842, 0.865}, {0.975, 0.465, 0.655}, f32(0.48) * b + f32(0.32) * u * u)
								rgb = lerp_vec3(rgb, {1.0, 0.982, 0.914}, clamp((t - f32(0.74)) / f32(0.26), f32(0.0), f32(1.0)))
							}
							if j == 0 { rgb = calyx_c }
							append(&m.verts, Vertex3D{pos, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {f32(0.5) + f32(0.5) * u, t}})
						}
					}
					pet_ref := is_bud ? d : nature_safe_norm(Y - d * 0.22, Y)
					mid00 := base + u32((PJ / 2) * PSTRIDE + (PI / 2))
					mid_cr := vec3_cross(m.verts[mid00 + 1].pos - m.verts[mid00].pos, m.verts[mid00 + PSTRIDE + 1].pos - m.verts[mid00].pos)
					flip_pet := mesh_dot(mid_cr, pet_ref) < 0
					for j in 0 ..< PJ {
						for i in 0 ..< PI {
							v00 := base + u32(j * PSTRIDE + i)
							v01 := v00 + 1
							v10 := v00 + PSTRIDE
							v11 := v10 + 1
							if !flip_pet {
								n0 := vec3_cross(m.verts[v01].pos - m.verts[v00].pos, m.verts[v11].pos - m.verts[v00].pos)
								if mesh_dot(n0, n0) > 1e-16 {
									append(&m.indices, v00, v01, v11)
									m.verts[v00].normal += n0; m.verts[v01].normal += n0; m.verts[v11].normal += n0
								}
								n1 := vec3_cross(m.verts[v11].pos - m.verts[v00].pos, m.verts[v10].pos - m.verts[v00].pos)
								if mesh_dot(n1, n1) > 1e-16 {
									append(&m.indices, v00, v11, v10)
									m.verts[v00].normal += n1; m.verts[v11].normal += n1; m.verts[v10].normal += n1
								}
							} else {
								n0 := vec3_cross(m.verts[v11].pos - m.verts[v00].pos, m.verts[v01].pos - m.verts[v00].pos)
								if mesh_dot(n0, n0) > 1e-16 {
									append(&m.indices, v00, v11, v01)
									m.verts[v00].normal += n0; m.verts[v11].normal += n0; m.verts[v01].normal += n0
								}
								n1 := vec3_cross(m.verts[v10].pos - m.verts[v00].pos, m.verts[v11].pos - m.verts[v00].pos)
								if mesh_dot(n1, n1) > 1e-16 {
									append(&m.indices, v00, v10, v11)
									m.verts[v00].normal += n1; m.verts[v10].normal += n1; m.verts[v11].normal += n1
								}
							}
						}
					}
					for vi in int(base) ..< int(base) + (PJ + 1) * PSTRIDE {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, pet_ref)
					}
				}
			}

			// Open foreground bloom center: 40-sector sculpted golden flat-topped seed pod + 28 golden stamens & anthers!
			if !is_bud {
				POD_N :: 40
				pod_rh := [4][2]f32{{0.009, 0.006}, {0.016, 0.019}, {0.022, 0.037}, {0.021, 0.041}}
				pod_side := Vec4{0.94, 0.635, 0.105, MAT_MATTE}
				pod_top  := Vec4{1.00, 0.825, 0.235, MAT_GLAZED}
				pb := u32(len(m.verts))
				for ri in 0 ..< 4 {
					r0, r1 := max(ri - 1, 0), min(ri + 1, 3)
					dr := pod_rh[r1][0] - pod_rh[r0][0]
					dh := pod_rh[r1][1] - pod_rh[r0][1]
					for si in 0 ..< POD_N {
						a := f32(math.TAU) * f32(si) / f32(POD_N)
						d := X * math.cos(a) + Z * math.sin(a)
						pos := bud_o + (d * pod_rh[ri][0] + Y * pod_rh[ri][1]) * s
						nrm := nature_safe_norm(d * dh - Y * dr, d)
						append(&m.verts, Vertex3D{pos, nrm, pod_side, {f32(si) / f32(POD_N), f32(ri) / f32(3.0)}})
					}
				}
				for ri in 0 ..< 3 {
					r0 := pb + u32(ri * POD_N)
					r1 := r0 + POD_N
					for si in 0 ..< POD_N {
						sn := u32((si + 1) % POD_N)
						ia, ib, ic, id := r0 + u32(si), r0 + sn, r1 + sn, r1 + u32(si)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
				// Split hard top flat seed-pod face (+Y, MAT_GLAZED)
				tc := u32(len(m.verts))
				append(&m.verts, Vertex3D{bud_o + Y * (0.041 * s), Y, pod_top, {0.5, 0.5}})
				tr := u32(len(m.verts))
				for si in 0 ..< POD_N {
					a := f32(math.TAU) * f32(si) / f32(POD_N)
					d := X * math.cos(a) + Z * math.sin(a)
					append(&m.verts, Vertex3D{bud_o + (d * 0.021 + Y * 0.041) * s, Y, pod_top, {0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)}})
				}
				for si in 0 ..< POD_N {
					sn := u32((si + 1) % POD_N)
					nature_push_indexed_tri(m, tc, tr + sn, tr + u32(si), Y)
				}
				// Split hard bottom cap (-Y, MAT_MATTE)
				bc := u32(len(m.verts))
				append(&m.verts, Vertex3D{bud_o + Y * (0.006 * s), -Y, pod_side, {0.5, 0.5}})
				br := u32(len(m.verts))
				for si in 0 ..< POD_N {
					a := f32(math.TAU) * f32(si) / f32(POD_N)
					d := X * math.cos(a) + Z * math.sin(a)
					append(&m.verts, Vertex3D{bud_o + (d * 0.009 + Y * 0.006) * s, -Y, pod_side, {0.5, 0.5}})
				}
				for si in 0 ..< POD_N {
					sn := u32((si + 1) % POD_N)
					nature_push_indexed_tri(m, bc, br + u32(si), br + sn, -Y)
				}

				// 28 slender 6-sided golden filaments + glistening MAT_GLAZED anthers
				fil_col := Vec4{0.98, 0.69, 0.17, MAT_MATTE}
				ant_col := Vec4{1.00, 0.83, 0.245, MAT_GLAZED}
				for k in 0 ..< 28 {
					a := tilt_a + f32(math.TAU) * f32(k) / f32(28.0)
					d := X * math.cos(a) + Z * math.sin(a)
					f0 := bud_o + (d * 0.013 + Y * 0.018) * s
					f1 := bud_o + (d * 0.029 + Y * (0.047 + 0.003 * math.cos(3.0 * a))) * s
					add_cylinder_between(m, f0, f1, 0.0013 * s, 0.0013 * s, 6, fil_col, false)
					add_clean_ellipsoid(m, f1, Vec3{0.0030, 0.0055, 0.0030} * s, 0, 6, 8, ant_col)
				}
			}
			return
		}

		// Slender gracefully curving 12-sided lotus stem rising out of the calm turquoise eddy
		st_pts := [4]Vec3{
			{wc.x, water_y - 0.08, wc.z},
			{wc.x + td.x * 0.015 * s, water_y + bh * 0.38, wc.z + td.z * 0.015 * s},
			{wc.x + td.x * 0.028 * s, water_y + bh * 0.74, wc.z + td.z * 0.028 * s},
			{wc.x + td.x * 0.022 * s, water_y + bh,        wc.z + td.z * 0.022 * s},
		}
		st_r := [4]f32{0.011 * s, 0.0095 * s, 0.0085 * s, 0.0075 * s}
		add_tube_path(m, st_pts[:], st_r[:], 12, stem_c)

		bud_o := st_pts[3]
		open_reach := [2]f32{0.111, 0.073}
		open_h     := [2]f32{0.061, 0.084}
		bud_reach  := [2]f32{0.031, 0.021}
		bud_h      := [2]f32{0.105, 0.124}

		// 2 whorls x 6 cupped blush-pink petals (16 x 10 indexed cells = 17 x 11 verts per petal, consistent smooth orientation!)
		PJ :: 16
		PI :: 10
		PSTRIDE :: PI + 1
		for w in 0 ..< 2 {
			for k in 0 ..< 6 {
				a := tilt_a + math.PI * f32(2 * k + w) / 6.0
				d := X * math.cos(a) + Z * math.sin(a)
				l := -X * math.sin(a) + Z * math.cos(a)
				base := u32(len(m.verts))
				for j in 0 ..= PJ {
					t := f32(j) / f32(PJ)
					b := math.sin(math.PI * t)
					r: f32
					h: f32
					if is_bud {
						r = 0.006 + bud_reach[w] * b + 0.002 * t
						h = bud_h[w]
					} else {
						r = 0.007 + open_reach[w] * t * (1.48 - 0.48 * t)
						h = open_h[w]
					}
					W := r * (0.070 + 0.49 * b)
					for i in 0 ..= PI {
						u := f32(i) / (f32(PI) * 0.5) - 1.0
						pos := bud_o + (d * (r - 0.14 * W * u * u) + l * (W * u) + Y * (h * t + 0.32 * W * u * u)) * s
						rgb := lerp_vec3({1.0, 0.875, 0.835}, {0.965, 0.305, 0.515}, 0.72 * t * t + 0.28 * u * u)
						if j == 0 { rgb = calyx_c }
						append(&m.verts, Vertex3D{pos, {0, 0, 0}, {rgb.x, rgb.y, rgb.z, MAT_MATTE}, {0.5 + 0.5 * u, t}})
					}
				}
				// Pick ONE consistent petal orientation from the mid-petal quad so smooth normals NEVER oppose across curved tips!
				pet_ref := is_bud ? d : nature_safe_norm(Y - d * 0.22, Y)
				mid00 := base + u32((PJ / 2) * PSTRIDE + (PI / 2))
				mid_cr := vec3_cross(m.verts[mid00 + 1].pos - m.verts[mid00].pos, m.verts[mid00 + PSTRIDE + 1].pos - m.verts[mid00].pos)
				flip_pet := mesh_dot(mid_cr, pet_ref) < 0
				for j in 0 ..< PJ {
					for i in 0 ..< PI {
						v00 := base + u32(j * PSTRIDE + i)
						v01 := v00 + 1
						v10 := v00 + PSTRIDE
						v11 := v10 + 1
						if !flip_pet {
							append(&m.indices, v00, v01, v11, v00, v11, v10)
							n0 := vec3_cross(m.verts[v01].pos - m.verts[v00].pos, m.verts[v11].pos - m.verts[v00].pos)
							n1 := vec3_cross(m.verts[v11].pos - m.verts[v00].pos, m.verts[v10].pos - m.verts[v00].pos)
							m.verts[v00].normal += n0 + n1; m.verts[v01].normal += n0; m.verts[v11].normal += n0 + n1; m.verts[v10].normal += n1
						} else {
							append(&m.indices, v00, v11, v01, v00, v10, v11)
							n0 := vec3_cross(m.verts[v11].pos - m.verts[v00].pos, m.verts[v01].pos - m.verts[v00].pos)
							n1 := vec3_cross(m.verts[v10].pos - m.verts[v00].pos, m.verts[v11].pos - m.verts[v00].pos)
							m.verts[v00].normal += n0 + n1; m.verts[v11].normal += n0 + n1; m.verts[v01].normal += n0; m.verts[v10].normal += n1
						}
					}
				}
				for vi in int(base) ..< int(base) + (PJ + 1) * PSTRIDE {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, pet_ref)
				}
			}
		}

		// Open bloom center: 10x20 golden receptacle heart + 32x8 MAT_GLAZED golden torus + 18 filaments & anthers!
		if !is_bud {
			add_clean_ellipsoid(m, bud_o + Y * (0.023 * s), Vec3{0.021, 0.019, 0.021} * s, 0, 10, 20, {0.92, 0.78, 0.26, MAT_MATTE})

			// Sculpted 32x8 glazed golden seed-pod torus
			tor_col := Vec4{1.0, 0.71, 0.12, MAT_GLAZED}
			tb := u32(len(m.verts))
			for i in 0 ..< 32 {
				a := math.TAU * f32(i) / 32.0
				d := X * math.cos(a) + Z * math.sin(a)
				for j in 0 ..< 8 {
					b := math.TAU * f32(j) / 8.0
					pos := bud_o + (d * (0.019 + 0.0035 * math.cos(b)) + Y * (0.036 + 0.0035 * math.sin(b))) * s
					nrm := nature_safe_norm(d * math.cos(b) + Y * math.sin(b), Y)
					append(&m.verts, Vertex3D{pos, nrm, tor_col, {f32(i) / 32.0, f32(j) / 8.0}})
				}
			}
			for i in 0 ..< 32 {
				inext := (i + 1) % 32
				for j in 0 ..< 8 {
					jn := (j + 1) % 8
					ia := tb + u32(i * 8 + j)
					ib := tb + u32(inext * 8 + j)
					ic := tb + u32(inext * 8 + jn)
					id := tb + u32(i * 8 + jn)
					exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
					nature_push_indexed_tri(m, ia, ib, ic, exp_n)
					nature_push_indexed_tri(m, ia, ic, id, exp_n)
				}
			}

			// 18 slender 6-sided golden filaments + glistening MAT_GLAZED anthers
			fil_col := Vec4{0.98, 0.69, 0.17, MAT_MATTE}
			ant_col := Vec4{1.00, 0.83, 0.245, MAT_GLAZED}
			for k in 0 ..< 18 {
				a := tilt_a + math.TAU * f32(k) / 18.0
				d := X * math.cos(a) + Z * math.sin(a)
				f0 := bud_o + (d * 0.014 + Y * 0.022) * s
				f1 := bud_o + (d * 0.025 + Y * (0.043 + 0.003 * math.cos(3.0 * a))) * s
				add_cylinder_between(m, f0, f1, 0.0013 * s, 0.0013 * s, 6, fil_col, false)
				add_clean_ellipsoid(m, f1, Vec3{0.0033, 0.0055, 0.0033} * s, 0, 6, 8, ant_col)
			}
		}
	}

	// 12 original floating notched lotus pads flanking each sampan
	pads := [12][4]f32{
		{1.26, -1.54, 0.235, 0.38},
		{1.76, -1.46, 0.200, 2.18},
		{1.50, -1.94, 0.185, 4.72},
		{2.00, -1.86, 0.245, 5.36},
		{2.32, -1.48, 0.162, 1.17},
		{1.14, -1.98, 0.148, 3.54},
		{1.34,  0.50, 0.218, 2.62},
		{1.80,  0.58, 0.238, 0.84},
		{2.22,  0.38, 0.172, 4.11},
		{1.52,  0.94, 0.174, 5.73},
		{1.98,  1.06, 0.208, 3.13},
		{2.42,  0.84, 0.158, 1.86},
	}
	for pd in pads {
		wc := to_world(p, s, pd[0], 0.0, pd[1])
		emit_lotus_pad(m, wc, pd[2] * s, pd[3] + p.yaw, s, water_y, bcx, brz, byaw)
	}

	// 3 original pale-pink lotus blossoms (2 full 12-petal open blooms + 1 half-open pointed bud)
	buds := [3][3]f32{
		{1.90, -1.22, 0.265},
		{1.26,  0.84, 0.220},
		{2.12,  0.64, 0.245},
	}
	for bd, bi in buds {
		wc := to_world(p, s, bd[0], 0.0, bd[1])
		tilt_a := p.yaw + f32(bi) * 2.1 + hash_u32(seed + u32(bi * 19)) * 0.6
		emit_lotus_bloom(m, wc, bd[2] * s, tilt_a, s, water_y, bcx, brz, byaw, bi == 1)
	}

	// Prominent Shot 07 foreground calm-eddy lotus masterwork + 5 hovering 3D Sichuan dragonflies!
	// Strictly clear of Sampan #1 hull ([9.8..15.2] x [6.16..7.84]) and Pier #1 ([10.54..13.69] x [7.90..9.40])!
	if abs(p.x - 12.5) < 0.5 && abs(p.z - 7.0) < 0.5 {
		fg_pads := [8][4]f32{
			{9.35, 8.62, 0.275, 0.45},
			{9.82, 8.92, 0.235, 2.30},
			{8.82, 8.22, 0.255, 4.15},
			{9.42, 7.92, 0.215, 1.25},
			{8.45, 8.64, 0.220, 5.40},
			{8.78, 6.86, 0.265, 3.10},
			{9.22, 6.42, 0.225, 0.85},
			{8.32, 7.28, 0.210, 4.95},
		}
		for fp, fpi in fg_pads {
			wc_fg := Vec3{fp[0], water_y, fp[1]}
			if emit_lotus_pad(m, wc_fg, fp[2] * s, fp[3], s, water_y, bcx, brz, byaw, true) {
				// 3 tiny sculpted glossy jade-emerald riverbank tree-frogs resting peacefully on pads {0, 2, 5} (Recipe 087)
				if fpi == 0 {
					s4_add_lilypad_frog(m, wc_fg, f32(-1.92), s)
				} else if fpi == 2 {
					s4_add_lilypad_frog(m, wc_fg, f32(-0.77), s)
				} else if fpi == 5 {
					s4_add_lilypad_frog(m, wc_fg, f32(1.38), s)
				}
			}
		}
		fg_blooms := [4]struct { x, z, h, a: f32, bud: bool }{
			{9.36, 8.36, 0.395, 0.65, false},
			{8.86, 8.56, 0.355, 2.40, false},
			{8.96, 6.72, 0.375, 4.20, false},
			{9.78, 8.70, 0.325, 1.55, true},
		}
		for fb in fg_blooms {
			emit_lotus_bloom(m, {fb.x, water_y, fb.z}, fb.h * s, fb.a, s * 1.15, water_y, bcx, brz, byaw, fb.bud, true)
		}

		// 7 gleaming hovering 3D Sichuan dragonflies gracefully poised above Shot 07 foreground river lotuses (Recipes 084 + 087)
		z4_add_hover_dragonfly(m, {9.42, water_y + 0.565, 8.29},  1.18,  0.19, 1.00, false)
		z4_add_hover_dragonfly(m, {8.79, water_y + 0.510, 8.61}, -0.92, -0.23, 0.91, true)
		z4_add_hover_dragonfly(m, {9.04, water_y + 0.605, 6.79},  2.12,  0.14, 1.08, false)
		z4_add_hover_dragonfly(m, {9.73, water_y + 0.475, 8.78}, -1.35, -0.16, 0.87, true)
		z4_add_hover_dragonfly(m, {9.15, water_y + 0.685, 8.06},  0.86,  0.27, 0.96, false)
		z4_add_hover_dragonfly(m, {8.51, water_y + 0.458, 8.17},  0.34, -0.18, 0.94, false)
		z4_add_hover_dragonfly(m, {9.31, water_y + 0.535, 6.48}, -2.18,  0.22, 1.02, true)
	}
}

// Solid opaque wind-swaying botanical parts:
// - 28-ring 20-sided glossy-sheen bamboo culms with 9-ring double-collar nodal rings, speckled fibrous sheaths,
//   9-station 6-sided quadratic forks, 5-column translucent-edge drooping emerald leaves & mossy rhizomes!
// - Mottled velvet cattail clumps, 8x2 bracts, 16x2 golden-tipped sedges, ruffled irises & 4x20 duckweed domes
// - Mossy 9-frond serrated woodland fern rosettes with fiddlehead croziers around damp rocks
// - 96x18 notched veined emerald lotus pads w/ 7 dew drops, 20-petal lotuses, 3 jade tree-frogs & 7 river dragonflies
// - Organic sculpted tea-bush cores, smooth 24x8 woody cliff vines & fluttering silk shop banners!
build_dressed_foliage_mesh :: proc(props: []World_Prop) -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 1020000)
	reserve(&m.indices, 4700000)

	vine_dk    := Vec4{0.15, 0.31, 0.19, MAT_WOOD}
	sheath_a   := Vec4{0.84, 0.73, 0.48, MAT_BAMBOO}
	sheath_b   := Vec4{0.94, 0.85, 0.62, MAT_BAMBOO}
	twig_bam   := Vec4{0.28, 0.45, 0.19, MAT_BAMBOO}
	up := Vec3{0, 1, 0}

	b_cx, b_rz, b_yaw := bridge_frame()
	boulder_ferns := 0
	duckweed_patches := 0

	for p, idx in props {
		s := (p.scale > 0.05) ? p.scale : 1.0
		ty := terrain_height(p.x, p.z)
		base := Vec3{p.x, ty, p.z}
		seed := u32(idx * 37 + 19)

		switch p.kind {
		case "bamboo":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			// Pass-4 Zenith Jointed Bamboo Groves (Recipe 083):
			// 5 individually bowed 28-ring 16-sided glossy-sheen culms with 7-ring 16-sided raised nodal collars,
			// 4 overlapping fibrous culm sheaths with raised fiber ribs, 5-station arched quadratic forks,
			// 5 solid double-sided drooping lanceolate emerald leaves per fork & mossy rhizome root humps!
			sheen_dir := nature_safe_norm({-0.52, 0.18, 0.83}, up)
			for ci in 0 ..< BAMBOO_CULMS {
				pts, r_base, ang := bamboo_culm_pts(base, s, p.yaw, seed, ci)
				if !prop_on_dry_bank(pts[0].x, pts[0].z) { continue }

				// 1. 28-ring 16-sided glossy-sheen culm sweep (12 nodes + 12 internode midpoints + 4 whip rings)
				q_pts: [BAMBOO_SEGS + 4]Vec3
				q_rad: [BAMBOO_SEGS + 4]f32
				q_pts[0] = pts[0]
				q_rad[0] = r_base * 1.32 // Flared basal root collar
				for j in 1 ..= BAMBOO_SEGS {
					t := f32(j) / f32(BAMBOO_SEGS)
					q_pts[j] = pts[j]
					q_rad[j] = r_base * (1.16 - 0.69 * t)
				}
				tip_f := nature_safe_norm(pts[12] - pts[11], up)
				bow_d := rot_y({1, 0, 0}, ang + 0.35)
				for wi in 1 ..= 3 {
					wt := f32(wi) / 3.0
					q_pts[12 + wi] = pts[12] + tip_f * (0.44 * s * wt) + bow_d * (0.28 * s * wt * wt) - up * (0.20 * s * wt * wt * wt)
					q_rad[12 + wi] = max(q_rad[12] * (1.0 - 0.86 * wt), f32(0.003))
				}

				sh_pts:  [28]Vec3
				sh_rad:  [28]f32
				sh_gain: [28]f32
				si_out := 0
				for j in 0 ..< 12 {
					sh_pts[si_out]  = q_pts[j]
					sh_rad[si_out]  = q_rad[j]
					sh_gain[si_out] = 0.26
					si_out += 1
					sh_pts[si_out]  = (q_pts[j] + q_pts[j + 1]) * 0.5
					sh_rad[si_out]  = 0.965 * (q_rad[j] + q_rad[j + 1]) * 0.5
					sh_gain[si_out] = 0.88
					si_out += 1
				}
				for j in 12 ..= 15 {
					sh_pts[si_out]  = q_pts[j]
					sh_rad[si_out]  = q_rad[j]
					sh_gain[si_out] = (j == 12) ? f32(0.26) : f32(0.18)
					si_out += 1
				}

				// Parallel-transport orthonormal frame along centered tangent T (20 angular sides -- Recipe 084)
				t0 := nature_safe_norm(sh_pts[1] - sh_pts[0], up)
				u_ref := (abs(t0.y) < 0.90) ? up : Vec3{1, 0, 0}
				U_ax := nature_safe_norm(vec3_cross(u_ref, t0), {1, 0, 0})
				V_ax := vec3_cross(t0, U_ax)
				SHAFT_SEGS :: 20
				cb := u32(len(m.verts))
				for ri in 0 ..< 28 {
					p_prev := sh_pts[max(ri - 1, 0)]
					p_next := sh_pts[min(ri + 1, 27)]
					dv := p_next - p_prev
					ds := max(math.sqrt(mesh_dot(dv, dv)), f32(1e-4))
					T := dv / ds
					if ri > 0 {
						u_p := U_ax - T * mesh_dot(U_ax, T)
						U_ax = (mesh_dot(u_p, u_p) < 1e-6) ? nature_safe_norm(vec3_cross((abs(T.y) < 0.90) ? up : Vec3{1, 0, 0}, T), {1, 0, 0}) : nature_safe_norm(u_p, U_ax)
						V_ax = vec3_cross(T, U_ax)
					}
					dr_ds := (sh_rad[min(ri + 1, 27)] - sh_rad[max(ri - 1, 0)]) / ds
					for k in 0 ..< SHAFT_SEGS {
						th := f32(math.TAU) * f32(k) / f32(SHAFT_SEGS)
						D := U_ax * math.cos(th) + V_ax * math.sin(th)
						P := sh_pts[ri] + D * sh_rad[ri]
						N := nature_safe_norm(D - T * dr_ds, D)
						w1 := max(f32(0.0), mesh_dot(D, sheen_dir))
						w4 := w1 * w1 * w1 * w1
						w12 := w4 * w4 * w4
						rgb := Vec3{0.23, 0.45, 0.22} + Vec3{0.29, 0.31, 0.19} * (w4 * sh_gain[ri]) + Vec3{0.055, 0.072, 0.029} * w12
						append(&m.verts, Vertex3D{P, N, {min(rgb.x, 0.96), min(rgb.y, 0.96), min(rgb.z, 0.96), MAT_BAMBOO}, {0, 0}})
					}
				}
				for ri in 0 ..< 27 {
					r0 := cb + u32(ri * SHAFT_SEGS)
					r1 := r0 + SHAFT_SEGS
					for k in 0 ..< SHAFT_SEGS {
						kn := u32((k + 1) % SHAFT_SEGS)
						ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + u32(k), r1 + kn
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(&m, ia, ib, id, exp_n)
						nature_push_indexed_tri(&m, ia, id, ic, exp_n)
					}
				}

				// 2. Sculpted 9-ring 20-sided double-ring nodal collars at EVERY segment joint (j = 1..12, Recipe 084)!
				node_prof := [9][2]f32{
					{-0.46, 0.94},
					{-0.34, 1.10},
					{-0.23, 1.19},
					{-0.12, 1.11},
					{ 0.00, 1.045},
					{ 0.11, 1.13},
					{ 0.20, 1.22},
					{ 0.31, 1.10},
					{ 0.43, 0.94},
				}
				node_cols := [9]Vec4{
					{0.19, 0.34, 0.13, MAT_BAMBOO},
					{0.39, 0.53, 0.21, MAT_BAMBOO},
					{0.73, 0.81, 0.43, MAT_BAMBOO},
					{0.45, 0.60, 0.24, MAT_BAMBOO},
					{0.21, 0.36, 0.14, MAT_BAMBOO},
					{0.51, 0.66, 0.29, MAT_BAMBOO},
					{0.82, 0.87, 0.55, MAT_BAMBOO},
					{0.49, 0.64, 0.28, MAT_BAMBOO},
					{0.24, 0.41, 0.17, MAT_BAMBOO},
				}
				N_RING :: 20
				for j in 1 ..= BAMBOO_SEGS {
					c_p := q_pts[j]
					ax := nature_safe_norm(q_pts[j + 1] - q_pts[j - 1], up)
					h_ref := (abs(ax.y) < 0.94) ? up : Vec3{1, 0, 0}
					u_n := nature_safe_norm(vec3_cross(h_ref, ax), {1, 0, 0})
					v_n := vec3_cross(ax, u_n)
					rj := q_rad[j]

					nb_v := u32(len(m.verts))
					for l in 0 ..< 9 {
						la := max(l - 1, 0)
						lb := min(l + 1, 8)
						sl := (node_prof[lb][1] - node_prof[la][1]) / (node_prof[lb][0] - node_prof[la][0])
						off_a := r_base * node_prof[l][0]
						rad_l := rj * node_prof[l][1]
						for k in 0 ..< N_RING {
							a := f32(math.TAU) * f32(k) / f32(N_RING)
							rn := u_n * math.cos(a) + v_n * math.sin(a)
							nn := nature_safe_norm(rn - ax * (sl * rj / max(r_base, f32(0.005))), rn)
							append(&m.verts, Vertex3D{c_p + ax * off_a + rn * rad_l, nn, node_cols[l], {0, 0}})
						}
					}
					st := u32(N_RING)
					for l in 0 ..< 8 {
						r0 := nb_v + u32(l) * st
						r1 := nb_v + u32(l + 1) * st
						for k in 0 ..< N_RING {
							kn := u32((k + 1) % N_RING)
							ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(&m, ia, ic, id, exp_n)
						}
					}

					// 3. Four overlapping 8-triangle folded fibrous culm sheaths + raised longitudinal fiber ribs (j = 1..4)!
					if j <= 4 {
						sheath_dk := Vec4{0.73, 0.61, 0.36, MAT_BAMBOO}
						for sk in 0 ..< 4 {
							sa := ang + 2.399963 * f32(j) + 0.76 * f32(sk)
							sd := rot_y({1, 0, 0}, sa)
							su := nature_safe_norm(sd - ax * mesh_dot(sd, ax), u_n)
							sv := vec3_cross(ax, su)
							sh_len := rj * (4.35 - 0.22 * f32(j) - 0.31 * f32(sk))
							e := 0.035 * f32(sk)
							F_sh :: proc(c_p, su, sv, ax: Vec3, rj, sh_len, x, y, z: f32) -> Vec3 {
								return c_p + (su * x + sv * y) * rj + ax * (sh_len * z)
							}
							L_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.160 + e, -0.61, 0.018)
							M_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.355 + e,  0.00, 0.018)
							R_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.160 + e,  0.61, 0.018)
							A_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.250 + e, -0.39, 0.46)
							B_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.470 + e,  0.075, 0.51)
							C_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.250 + e,  0.46, 0.43)
							H_p := F_sh(c_p, su, sv, ax, rj, sh_len, 1.760 + e,  0.22, 1.00)
							Au1 := F_sh(c_p, su, sv, ax, rj, sh_len, 1.540 + e, -0.53, 0.68)
							Au2 := F_sh(c_p, su, sv, ax, rj, sh_len, 1.510 + e,  0.61, 0.63)

							nature_emit_tri(&m, L_p, M_p, B_p, su, sheath_a)
							nature_emit_tri(&m, L_p, B_p, A_p, su, sheath_dk)
							nature_emit_tri(&m, M_p, R_p, C_p, su, sheath_b)
							nature_emit_tri(&m, M_p, C_p, B_p, su, sheath_a)
							nature_emit_tri(&m, A_p, B_p, H_p, su, sheath_a)
							nature_emit_tri(&m, B_p, C_p, H_p, su, sheath_b)
							nature_emit_tri(&m, A_p, B_p, Au1, su, sheath_b)
							nature_emit_tri(&m, B_p, C_p, Au2, su, sheath_b)

							// 3 raised longitudinal fibrous sheath ribs + 8 speckled organic sheath flecks (Recipe 084)
							rib_pairs := [3][2]Vec3{{L_p, A_p}, {M_p, B_p}, {R_p, C_p}}
							for rp in rib_pairs {
								rx_p := rp[0] + (rp[1] - rp[0]) * 0.12 + su * (rj * 0.012)
								ry_p := rp[0] + (rp[1] - rp[0]) * 0.91 + su * (rj * 0.045)
								nature_emit_tri(&m, rx_p - sv * (rj * 0.018), rx_p + sv * (rj * 0.018), ry_p, su, sheath_b)
							}
							X_fl := nature_safe_norm(L_p - M_p, sv)
							Y_fl := nature_safe_norm(B_p - M_p, ax)
							N_fl := nature_safe_norm(vec3_cross(X_fl, Y_fl), su)
							if mesh_dot(N_fl, su) < 0 { N_fl = -N_fl }
							fl_dk := Vec4{0.32, 0.245, 0.105, MAT_BAMBOO}
							fl_lt := Vec4{0.86, 0.735, 0.435, MAT_BAMBOO}
							for flk in 0 ..< 8 {
								hf := seed + u32(ci * 8191 + j * 503 + sk * 37 + flk * 3)
								a_f := f32(0.14) + f32(0.30) * hash_u32(hf)
								b_f := f32(0.12) + f32(0.26) * hash_u32(hf + 1)
								Q_f := M_p + (L_p - M_p) * a_f + (B_p - M_p) * b_f + N_fl * (f32(0.009) * rj)
								fc := (hash_u32(hf + 2) < f32(0.65)) ? fl_dk : fl_lt
								nature_emit_tri(&m, Q_f - X_fl * (f32(0.025) * rj), Q_f + X_fl * (f32(0.025) * rj), Q_f + Y_fl * (f32(0.095) * rj), N_fl, fc)
							}
						}
					}
				}

				// 4. Slender 6-sided opposing branch twigs + 9-station 6-sided quadratic forks + 5-col drooping emerald leaves (Recipe 084)!
				twig_nodes := [3]int{5, 9, 12}
				leaf_ts := [4]f32{0.18, 0.40, 0.64, 0.84}
				leaf_ws := [4]f32{0.047, 0.072, 0.054, 0.025}
				leaf_xs := [5]f32{-1.0, -0.83, 0.0, 0.83, 1.0}
				for tier in 0 ..< 3 {
					hub := pts[twig_nodes[tier]]
					for b in 0 ..< 2 {
						ta := ang + 2.399963 * f32(tier) + math.PI * f32(b)
						td := Vec3{math.cos(ta), 0, math.sin(ta)}
						tb := Vec3{-td.z, 0, td.x}
						tlen := s * (0.64 - 0.08 * f32(tier) - 0.06 * f32(b))
						tp := [3]Vec3{
							hub,
							hub + td * (tlen * 0.45) + up * (tlen * 0.28) + tb * (tlen * 0.05),
							hub + td * tlen + up * (tlen * 0.24) + tb * (tlen * 0.09),
						}
						tr := [3]f32{0.0115 * s, 0.0075 * s, 0.003 * s}
						add_tube_path(&m, tp[:], tr[:], 6, twig_bam, false)

						eval_fork :: #force_inline proc(O_f, K_f, E_f, up: Vec3, tlen, t: f32) -> Vec3 {
							omt := 1.0 - t
							return O_f * (omt * omt) + K_f * (2.0 * t * omt) + E_f * (t * t) + up * (0.065 * tlen * t * omt)
						}

						for fi in 0 ..< 2 {
							f_sgn := 2.0 * f32(fi) - 1.0
							tf := 0.19 + 0.23 * f32(fi)
							O_f := tp[1] + (tp[2] - tp[1]) * tf
							K_f := O_f + (td * 0.115 + tb * (0.105 * f_sgn) + up * 0.070) * tlen
							E_f := O_f + (td * 0.235 + tb * (0.205 * f_sgn) + up * (0.125 + 0.025 * f_sgn)) * tlen
							fork_pts: [9]Vec3
							fork_rad: [9]f32
							for fsi in 0 ..< 9 {
								ft := f32(fsi) / f32(8.0)
								fork_pts[fsi] = eval_fork(O_f, K_f, E_f, up, tlen, ft)
								fork_rad[fsi] = s * (f32(0.0048) - f32(0.0032) * ft)
							}
							add_tube_path(&m, fork_pts[:], fork_rad[:], 6, twig_bam, false)

							// 5 solid double-sided 5-column backlit-edge drooping lanceolate emerald bamboo leaves per fork (22V / 32T per face)
							for lk in 0 ..< 5 {
								h_l := f32(lk)
								A_l := eval_fork(O_f, K_f, E_f, up, tlen, 0.25 + 0.1875 * h_l)
								a_l := ta + f_sgn * (0.22 + 0.31 * h_l)
								D_l := Vec3{math.cos(a_l), 0, math.sin(a_l)}
								W_l := Vec3{-D_l.z, 0, D_l.x}
								L_l := s * (0.225 + 0.019 * h_l + 0.012 * f32(fi))

								eval_lc :: #force_inline proc(A_l, D_l, W_l, up: Vec3, L_l, f_sgn, t: f32) -> Vec3 {
									return A_l + D_l * (L_l * t) + up * (L_l * (0.22 * t - 0.81 * t * t)) + W_l * (L_l * 0.075 * f_sgn * t * t)
								}
								p_root := eval_lc(A_l, D_l, W_l, up, L_l, f_sgn, 0.0)
								p_tip  := eval_lc(A_l, D_l, W_l, up, L_l, f_sgn, 1.0)
								if !nature_finite3(p_root) || !nature_finite3(p_tip) { continue }

								row_p: [4][5]Vec3
								row_c: [4][3]Vec4 // 0=edge, 1=interior, 2=midrib
								for rj in 0 ..< 4 {
									lt := leaf_ts[rj]
									lw := L_l * leaf_ws[rj]
									C_r := eval_lc(A_l, D_l, W_l, up, L_l, f_sgn, lt)
									for xi in 0 ..< 5 {
										xv := leaf_xs[xi]
										row_p[rj][xi] = C_r + W_l * (lw * xv) + up * (f32(0.23) * lw * (f32(1.0) - abs(xv)))
									}
									int_rgb := lerp_vec3({0.055, 0.245, 0.095}, {0.235, 0.585, 0.205}, lt)
									mid_rgb := int_rgb * f32(1.16)
									edg_rgb := lerp_vec3(int_rgb, {0.57, 0.83, 0.335}, f32(0.59))
									row_c[rj][0] = {min(edg_rgb.x, 1.0), min(edg_rgb.y, 1.0), min(edg_rgb.z, 1.0), MAT_BAMBOO}
									row_c[rj][1] = {min(int_rgb.x, 1.0), min(int_rgb.y, 1.0), min(int_rgb.z, 1.0), MAT_BAMBOO}
									row_c[rj][2] = {min(mid_rgb.x, 1.0), min(mid_rgb.y, 1.0), min(mid_rgb.z, 1.0), MAT_BAMBOO}
								}
								c_rt := Vec4{0.055, 0.245, 0.095, MAT_BAMBOO}
								c_tp := Vec4{0.395, 0.705, 0.265, MAT_BAMBOO}

								for face_i in 0 ..< 2 {
									ref_f := (face_i == 0) ? up : -up
									lb := u32(len(m.verts))
									append(&m.verts, Vertex3D{p_root, {0, 0, 0}, c_rt, {0, 0}})
									for rj in 0 ..< 4 {
										append(
											&m.verts,
											Vertex3D{row_p[rj][0], {0, 0, 0}, row_c[rj][0], {0, 0}},
											Vertex3D{row_p[rj][1], {0, 0, 0}, row_c[rj][1], {0, 0}},
											Vertex3D{row_p[rj][2], {0, 0, 0}, row_c[rj][2], {0, 0}},
											Vertex3D{row_p[rj][3], {0, 0, 0}, row_c[rj][1], {0, 0}},
											Vertex3D{row_p[rj][4], {0, 0, 0}, row_c[rj][0], {0, 0}},
										)
									}
									tip_i := u32(len(m.verts))
									append(&m.verts, Vertex3D{p_tip, {0, 0, 0}, c_tp, {0, 0}})

									// Root fan (4 tris)
									for ci_k in 0 ..< 4 {
										nature_push_indexed_tri(&m, lb, lb + 1 + u32(ci_k + 1), lb + 1 + u32(ci_k), ref_f, true)
									}
									// 3 interior spans x 4 quads = 24 tris
									for rj in 0 ..< 3 {
										ra := lb + 1 + u32(rj * 5)
										rb := ra + 5
										for ci_k in 0 ..< 4 {
											k0 := u32(ci_k)
											nature_push_indexed_tri(&m, ra + k0, rb + k0 + 1, rb + k0, ref_f, true)
											nature_push_indexed_tri(&m, ra + k0, ra + k0 + 1, rb + k0 + 1, ref_f, true)
										}
									}
									// Tip fan (4 tris)
									lr := lb + 16
									for ci_k in 0 ..< 4 {
										nature_push_indexed_tri(&m, lr + u32(ci_k), lr + u32(ci_k + 1), tip_i, ref_f, true)
									}

									for vi in int(lb) ..= int(tip_i) {
										m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, ref_f)
									}
								}
							}
						}
					}
				}

				// 5. Two mossy bamboo rhizome root humps per culm (strictly validated against prop_on_dry_bank!)
				for ri in 0 ..< 2 {
					a_r := ang + math.PI + 0.72 * (2.0 * f32(ri) - 1.0)
					D_r := rot_y({1, 0, 0}, a_r)
					W_r := vec3_cross(up, D_r)
					rh_pts: [6]Vec3
					rh_rad: [6]f32
					rh_ok := true
					for i in 0 ..= 5 {
						t := f32(i) / 5.0
						X := pts[0] + (D_r * (0.025 + 0.235 * t) + W_r * (0.024 * math.sin(math.PI * t))) * s
						r_h := s * (0.026 - 0.010 * t)
						if !prop_on_dry_bank(X.x, X.z) {
							rh_ok = false
							break
						}
						for ks in 0 ..< 8 {
							ka := math.TAU * f32(ks) / 8.0
							if !prop_on_dry_bank(X.x + r_h * math.cos(ka), X.z + r_h * math.sin(ka)) {
								rh_ok = false
								break
							}
						}
						if !rh_ok { break }
						X.y = terrain_height(X.x, X.z) + s * (-0.028 + 0.063 * math.sin(math.PI * t))
						rh_pts[i] = X
						rh_rad[i] = r_h
					}
					if !rh_ok { continue }
					rb := u32(len(m.verts))
					for i in 0 ..= 5 {
						T := nature_safe_norm(rh_pts[min(i + 1, 5)] - rh_pts[max(i - 1, 0)], D_r)
						U_r := nature_safe_norm(vec3_cross(up, T), W_r)
						V_r := vec3_cross(T, U_r)
						for k in 0 ..< 8 {
							th := math.TAU * f32(k) / 8.0
							N := U_r * math.cos(th) + V_r * math.sin(th)
							pos := rh_pts[i] + N * rh_rad[i]
							rgb := lerp_vec3({0.27, 0.32, 0.14}, {0.48, 0.57, 0.23}, max(f32(0.0), N.y))
							append(&m.verts, Vertex3D{pos, N, {rgb.x, rgb.y, rgb.z, MAT_BAMBOO}, {0, 0}})
						}
					}
					for i in 0 ..< 5 {
						r0 := rb + u32(i * 8)
						r1 := r0 + 8
						for k in 0 ..< 8 {
							kn := u32((k + 1) % 8)
							ia, ib, ic, id := r0 + u32(k), r0 + kn, r1 + kn, r1 + u32(k)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(&m, ia, ic, id, exp_n)
						}
					}
				}
			}

		case "tea_bush":
			if !prop_on_dry_bank(p.x, p.z) { continue }
			add_tea_cushions(&m, base, s, p.yaw, seed, false)

		case "reeds":
			// Sculpted brown velvet cattail seed-heads + curving stalks + folded sedge ribbons!
			r_base := Vec3{p.x, max(ty, -0.35), p.z}
			add_cattail_clump(&m, r_base, s, p.yaw, seed, 4)

		case "sampan":
			// Floating veined notched lotus pads + sculpted blooming pale-pink lotuses in calm sampan eddies!
			add_lotus_eddy(&m, p, seed)

		case "boulder":
			// 1. Nestle mossy 3D arched fern rosettes (with fiddlehead croziers!) around damp rocks
			if boulder_ferns < 12 &&
			   abs(p.x - road_center_x(p.z)) > 3.65 &&
			   dist_xz({p.x, 0, p.z}, OVERLOOK_POS) > 5.2 &&
			   raw_terrain_height(p.x, p.z) > -0.18 &&
			   (abs(p.z - river_center_z(p.x)) < 11.0 || p.x < road_center_x(p.z) - 4.0) {
				boulder_ferns += 1
				foff := rot_y({0.58 * s, 0, 0.42 * s}, p.yaw)
				fx := p.x + foff.x
				fz := p.z + foff.z
				if abs(fx - road_center_x(fz)) > 3.35 {
					fy := terrain_height(fx, fz) - 0.02
					add_fern_rosette(&m, {fx, fy, fz}, 0.72 * min(s, 1.15), p.yaw + 0.7, seed + 503, 5, true)
				}
			}

			// 2. Calm-water floating emerald duckweed rosette clusters tucked beside wet river boulders (Recipe 085)
			if duckweed_patches < 12 && abs(p.z - river_center_z(p.x)) < 6.8 {
				side_d: f32 = (p.z < river_center_z(p.x)) ? -1.0 : 1.0
				for off_d in ([4]f32{0.0, 0.10, 0.20, 0.30}) {
					W := Vec3{p.x, -0.344, p.z - side_d * (0.76 * s + 0.12 + off_d)}
					if abs(W.x - road_center_x(W.z)) < 3.755 { continue }
					bl := rot_y({W.x - b_cx, 0, W.z - b_rz}, -b_yaw)
					if abs(bl.x) < 4.405 && abs(bl.z) < 8.605 { continue }
					if abs(W.x + 3.6) < 2.805 && abs(W.z - 5.30) < 2.805 { continue }
					if abs(W.x - 12.5) < 2.605 && abs(W.z - 7.0) < 2.605 { continue }
					if dist_xz(W, OVERLOOK_POS) <= 5.405 { continue }
					if rendered_terrain_height(W.x, W.z, b_cx, b_rz, b_yaw) > -0.390 { continue }

					wet_ok := true
					for ks in 0 ..< 48 {
						ka := math.TAU * f32(ks) / 48.0
						if rendered_terrain_height(W.x + 0.205 * math.cos(ka), W.z + 0.205 * math.sin(ka), b_cx, b_rz, b_yaw) > -0.390 {
							wet_ok = false
							break
						}
					}
					if !wet_ok { continue }

					duckweed_patches += 1
					apex_c := Vec4{0.340, 0.695, 0.255, MAT_MATTE}
					for ri in 0 ..< 7 {
						rc := W
						if ri > 0 {
							ra := p.yaw + math.TAU * f32(ri - 1) / 6.0
							rc = W + Vec3{0.118 * math.cos(ra), 0, 0.118 * math.sin(ra)}
						}
						for q in 0 ..< 3 {
							la := p.yaw + 0.71 * f32(ri) + math.TAU * f32(q) / 3.0
							D := Vec3{math.cos(la), 0, math.sin(la)}
							B := Vec3{-D.z, 0, D.x}
							H := rc + D * 0.027
							// Pass-5 Singularity (Recipe 090): 4x20 multi-ring domed duckweed leaf!
							dw_cols := [4]Vec4{
								{0.302, 0.707, 0.218, MAT_MATTE},
								{0.105, 0.561, 0.187, MAT_MATTE},
								{0.047, 0.417, 0.142, MAT_MATTE},
								{0.029, 0.261, 0.096, MAT_MATTE},
							}
							db := u32(len(m.verts))
							append(&m.verts, Vertex3D{H + up * f32(0.0035), up, apex_c, {0, 0}})
							for r_i in 0 ..< 4 {
								rr := f32(r_i + 1) / f32(4.0)
								for k in 0 ..< 20 {
									ba := f32(math.TAU) * f32(k) / f32(20.0)
									cb_a, sb_a := math.cos(ba), math.sin(ba)
									rp := H + D * (f32(0.024) * rr * cb_a) + B * (f32(0.016) * rr * sb_a) + up * (f32(0.0035) * (f32(1.0) - rr * rr) + f32(0.0007) * rr * math.sin(f32(3.0) * ba))
									rn := nature_safe_norm(up + D * (f32(0.26) * rr * cb_a) + B * (f32(0.38) * rr * sb_a), up)
									append(&m.verts, Vertex3D{rp, rn, dw_cols[r_i], {0, 0}})
								}
							}
							r_first := db + 1
							for k in 0 ..< 20 {
								kn := u32((k + 1) % 20)
								nature_push_indexed_tri(&m, db, r_first + kn, r_first + u32(k), up)
							}
							for r_i in 0 ..< 3 {
								ra := db + 1 + u32(r_i * 20)
								rb := ra + 20
								for k in 0 ..< 20 {
									kn := u32((k + 1) % 20)
									nature_push_indexed_tri(&m, ra + u32(k), ra + kn, rb + kn, up)
									nature_push_indexed_tri(&m, ra + u32(k), rb + kn, rb + u32(k), up)
								}
							}
						}
					}
					break
				}
			}

		case "cliff_vine":
			// Smooth continuous 24x8 swept woody vines with independent end caps (Recipe 099)
			for vi in 0 ..< 4 {
				vs := seed + u32(vi * 23)
				off := rot_y({(f32(vi) - 1.5) * 0.42 * s, 0, (hash_u32(vs) - 0.5) * 0.22 * s}, p.yaw)
				v_top := base + off
				v_top.y = terrain_height(v_top.x, v_top.z) - 0.035 * s
				v_len := (1.85 + hash_u32(vs + 4) * 1.45) * s
				v_pts: [25]Vec3
				for j in 0 ..= 24 {
					t := f32(j) / 24.0
					sw := 0.14 * s * (math.sin(4.0 * t + f32(vi)) - (1.0 - t) * math.sin(f32(vi)))
					v_pts[j] = v_top + rot_y({sw, -t * v_len, 0.34 * t * s}, p.yaw)
				}
				ref_x := rot_y({1, 0, 0}, p.yaw)
				vb := u32(len(m.verts))
				for j in 0 ..= 24 {
					t := f32(j) / 24.0
					T := nature_safe_norm(v_pts[min(j + 1, 24)] - v_pts[max(j - 1, 0)], -up)
					A := nature_safe_norm(vec3_cross(ref_x, T), {0, 0, 1})
					B := vec3_cross(T, A)
					rad := (0.030 - 0.017 * t) * s
					for i in 0 ..< 8 {
						q := math.TAU * f32(i) / 8.0
						E := A * math.cos(q) + B * math.sin(q)
						append(&m.verts, Vertex3D{v_pts[j] + E * rad, E, vine_dk, {f32(i) / 8.0, t}})
					}
				}
				for j in 0 ..< 24 {
					r0 := vb + u32(j * 8)
					r1 := r0 + 8
					for i in 0 ..< 8 {
						inext := u32((i + 1) % 8)
						ia, ib, ic, id := r0 + u32(i), r0 + inext, r1 + inext, r1 + u32(i)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(&m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(&m, ia, ic, id, exp_n)
					}
				}
				t_start := nature_safe_norm(v_pts[1] - v_pts[0], -up)
				t_end   := nature_safe_norm(v_pts[24] - v_pts[23], -up)
				c0 := u32(len(m.verts))
				append(&m.verts, Vertex3D{v_pts[0], -t_start, vine_dk, {0.5, 0.0}})
				r0_c := u32(len(m.verts))
				for i in 0 ..< 8 { append(&m.verts, Vertex3D{m.verts[vb + u32(i)].pos, -t_start, vine_dk, {0, 0}}) }
				for i in 0 ..< 8 { nature_push_indexed_tri(&m, c0, r0_c + u32((i + 1) % 8), r0_c + u32(i), -t_start) }

				c1 := u32(len(m.verts))
				append(&m.verts, Vertex3D{v_pts[24], t_end, vine_dk, {0.5, 1.0}})
				r1_c := u32(len(m.verts))
				for i in 0 ..< 8 { append(&m.verts, Vertex3D{m.verts[vb + 24 * 8 + u32(i)].pos, t_end, vine_dk, {0, 1}}) }
				for i in 0 ..< 8 { nature_push_indexed_tri(&m, c1, r1_c + u32(i), r1_c + u32((i + 1) % 8), t_end) }
			}

		case "shop_banner":
			pen_col := (idx % 2 == 0) ? Vec4{0.70, 0.16, 0.11, MAT_MATTE} : Vec4{0.16, 0.27, 0.48, MAT_MATTE}
			trim_gold := Vec4{0.84, 0.67, 0.30, MAT_MATTE}
			nx_b :: 4
			ny_b :: 7
			for j in 0 ..< ny_b {
				t0 := f32(j) / f32(ny_b)
				t1 := f32(j + 1) / f32(ny_b)
				y0 := (3.02 - t0 * 1.55) * s
				y1 := (3.02 - t1 * 1.55) * s
				for i in 0 ..< nx_b {
					u0 := f32(i) / f32(nx_b)
					u1 := f32(i + 1) / f32(nx_b)
					x0 := lerp_f32(0.18, 0.78, u0) * s
					x1 := lerp_f32(0.18, 0.78, u1) * s
					w00 := math.sin(t0 * 3.8 + u0 * 1.4 + f32(idx)) * 0.14 * t0 * t0 * s
					w10 := math.sin(t0 * 3.8 + u1 * 1.4 + f32(idx)) * 0.14 * t0 * t0 * s
					w11 := math.sin(t1 * 3.8 + u1 * 1.4 + f32(idx)) * 0.14 * t1 * t1 * s
					w01 := math.sin(t1 * 3.8 + u0 * 1.4 + f32(idx)) * 0.14 * t1 * t1 * s
					a := base + rot_y({x0, y0, w00}, p.yaw)
					b := base + rot_y({x1, y0, w10}, p.yaw)
					c := base + rot_y({x1, y1, w11}, p.yaw)
					d := base + rot_y({x0, y1, w01}, p.yaw)
					col := (j == ny_b - 1) ? trim_gold : pen_col
					add_quad(&m, a, b, c, d, col)
				}
			}
			for tx in ([2]f32{0.22, 0.74}) {
				w_bot := math.sin(3.8 + f32(idx)) * 0.14 * s
				add_cylinder(&m, base + rot_y({tx * s, 1.28 * s, w_bot}, p.yaw), 0.025 * s, 0.015 * s, 0.20 * s, 5, trim_gold)
			}
		}
	}

	// Extra sculpted brown velvet cattail clumps tucked organically along calm riverbank margins
	// (strictly clear of bridge abutments, Tea Horse Road, waterwheel channel & moored sampan piers!)
	extra_cattails := 0
	for cand in 0 ..< 160 {
		if extra_cattails >= 14 { break }
		k := u32(cand) * 1597334677 + 88421
		x := lerp_f32(-14.0, 24.0, hash_u32(k))
		side: f32 = (cand % 2 == 0) ? 1.0 : -1.0
		zc := river_center_z(x)
		z := zc + side * lerp_f32(3.4, 6.2, hash_u32(k + 1))
		if abs(x - road_center_x(z)) < 3.55 { continue }
		bl := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
		if abs(bl.x) < 4.2 && abs(bl.z) < 8.4 { continue }
		if abs(x + 3.6) < 2.6 && abs(z - 5.30) < 2.6 { continue }
		if abs(x - 12.5) < 2.4 && abs(z - 7.0) < 2.4 { continue }
		h_raw := raw_terrain_height(x, z)
		if h_raw < -0.26 || h_raw > 0.36 { continue }
		extra_cattails += 1
		add_cattail_clump(&m, {x, h_raw, z}, 0.85 + 0.30 * hash_u32(k + 2), hash_u32(k + 3) * math.TAU, k, 3, true)
	}

	return m
}


// =========================================================================
// 4. HERO WILD MOUNTAIN TEA GROVE SANCTUARY (WILD_GROVE_MESH_POS)
//    Pass-4 Zenith Blossoming Centenarian Wild Tea Grove (Recipe 092):
//    36-Sided Moss-Patina Lichen-Crusted Ancient Trunks, Serrated Glossy
//    Tea-Leaf Rosettes, 18 White 5-Petal Camellia Blossoms w/ Golden Stamens,
//    20-Sided Luminous Silver-Tip Baihao Buds & Scattered Bench Petals!
// =========================================================================
WILD_GROVE_MESH_POS     :: Vec3{16.5, 0.0, -24.5}

build_wild_tea_grove_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	reserve(&m.verts, 190000)
	reserve(&m.indices, 900000)

	bark       := Vec4{0.285, 0.205, 0.135, MAT_WOOD}
	moss_bark  := Vec4{0.195, 0.285, 0.145, MAT_WOOD}
	lichen_a   := Vec4{0.390, 0.525, 0.345, MAT_MATTE}
	lichen_b   := Vec4{0.620, 0.710, 0.485, MAT_MATTE}
	stone_col  := Vec4{0.52, 0.51, 0.45, MAT_COBBLE}
	stone_moss := Vec4{0.34, 0.44, 0.35, MAT_COBBLE}
	stone_dark := Vec4{0.38, 0.38, 0.35, MAT_COBBLE}
	dark_wood  := Vec4{0.26, 0.18, 0.12, MAT_WOOD}
	ribbon_jd  := Vec4{0.30, 0.82, 0.58, MAT_MATTE}
	bowl_col   := Vec4{0.50, 0.72, 0.62, MAT_GLAZED}

	// Sculpted pale silver-tip spring tea bud (20-sided baihao spindle + 5 curved 3x3 sepal bracts + downy tufts + twig!)
	add_silver_tip_bud :: proc(m: ^Mesh_Data, center, twig_origin: Vec3, r, h, yaw: f32, bark: Vec4) {
		up := Vec3{0, 1, 0}
		ax := nature_safe_norm(up + rot_y({0.22, 0, 0}, yaw), up)
		u_ax := nature_safe_norm(vec3_cross({0, 0, 1}, ax), {1, 0, 0})
		v_ax := vec3_cross(ax, u_ax)

		// Connect bud base cleanly to nearest rosette/cluster center via tapered woody twig (zero floating buds!)
		bud_base := center - ax * h
		add_cylinder_between(m, twig_origin, bud_base, 0.009, 0.004, 8, bark)

		// Silver-tip luminous spindle (5 rings x 28 sides + slope-corrected normals + unique poles + 12 downy hairs -- Recipe 089)
		prof := [5][2]f32{
			{-0.82, 0.36},
			{-0.38, 0.70},
			{ 0.05, 0.66},
			{ 0.48, 0.42},
			{ 0.82, 0.16},
		}
		SEGS :: 28
		col_lo := Vec3{0.665, 0.830, 0.515}
		col_hi := Vec3{0.995, 0.999, 0.970}

		b_v := u32(len(m.verts))
		for ri in 0 ..< 5 {
			t := f32(ri) / 4.0
			yp := prof[ri][0] * h
			rp := prof[ri][1] * r
			p0 := max(ri - 1, 0)
			p1 := min(ri + 1, 4)
			dr_dy := ((prof[p1][1] - prof[p0][1]) * r) / max((prof[p1][0] - prof[p0][0]) * h, f32(1e-4))
			rgb := lerp_vec3(col_lo, col_hi, t)
			col := Vec4{rgb.x, rgb.y, rgb.z, MAT_EMISSIVE}
			for s in 0 ..< SEGS {
				a := math.TAU * f32(s) / f32(SEGS)
				rn := u_ax * math.cos(a) + v_ax * math.sin(a)
				nn := nature_safe_norm(rn - ax * dr_dy, rn)
				append(&m.verts, Vertex3D{center + ax * yp + rn * rp, nn, col, {0, 0}})
			}
		}
		st := u32(SEGS)
		for ri in 0 ..< 4 {
			r0 := b_v + u32(ri) * st
			r1 := b_v + u32(ri + 1) * st
			for s in 0 ..< SEGS {
				sn := u32((s + 1) % SEGS)
				append(&m.indices, r0 + u32(s), r0 + sn, r1 + sn, r0 + u32(s), r1 + sn, r1 + u32(s))
			}
		}
		top_c := u32(len(m.verts))
		append(&m.verts, Vertex3D{center + ax * h, ax, {col_hi.x, col_hi.y, col_hi.z, MAT_EMISSIVE}, {0, 0}})
		last_r := b_v + u32(4) * st
		for s in 0 ..< SEGS {
			sn := u32((s + 1) % SEGS)
			append(&m.indices, top_c, last_r + u32(s), last_r + sn)
		}
		bot_c := u32(len(m.verts))
		append(&m.verts, Vertex3D{bud_base, -ax, {col_lo.x, col_lo.y, col_lo.z, MAT_EMISSIVE}, {0, 0}})
		for s in 0 ..< SEGS {
			sn := u32((s + 1) % SEGS)
			append(&m.indices, bot_c, b_v + sn, b_v + u32(s))
		}

		// 5 cradling 3x3 curved emerald-to-cream sepal bracts + 2 delicate downy tufts per bract
		br_ax := [3]f32{-0.85, -0.05, 0.62}
		br_rd := [3]f32{ 0.28,  0.86, 0.52}
		br_hw := [3]f32{0.075,  0.34, 0.055}
		br_cols := [3]Vec4{
			{0.435, 0.635, 0.295, MAT_MATTE},
			{0.725, 0.825, 0.555, MAT_MATTE},
			{0.925, 0.950, 0.795, MAT_MATTE},
		}
		tuft_col := Vec4{0.980, 0.985, 0.925, MAT_MATTE}

		for si in 0 ..< 5 {
			sa := yaw + math.TAU * f32(si) / 5.0
			sd := u_ax * math.cos(sa) + v_ax * math.sin(sa)
			sw := vec3_cross(ax, sd)
			bb := u32(len(m.verts))
			for j in 0 ..< 3 {
				for u_i in -1 ..= 1 {
					u := f32(u_i)
					V := center + ax * (h * br_ax[j]) + sd * (r * (br_rd[j] + 0.045 * (1.0 - u * u))) + sw * (r * br_hw[j] * u)
					append(&m.verts, Vertex3D{V, {0, 0, 0}, br_cols[j], {0.5 + 0.5 * u, f32(j) / 2.0}})
				}
			}
			for j in 0 ..< 2 {
				for ci in 0 ..< 2 {
					ia := bb + u32(j * 3 + ci)
					ib := ia + 1
					ic := ia + 4
					id := ia + 3
					nature_push_indexed_tri(m, ia, ib, ic, sd, true)
					nature_push_indexed_tri(m, ia, ic, id, sd, true)
				}
			}
			for vi in int(bb) ..< int(bb) + 9 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, sd)
			}
			// 2 downy baihao tufts springing from middle-row edges
			for u_s in ([2]f32{-1.0, 1.0}) {
				e_idx := (u_s < 0) ? (bb + 3) : (bb + 5)
				E := m.verts[e_idx].pos
				nature_emit_tri(m, E, E + ax * 0.0035, E + ax * 0.009 + sd * 0.003 + sw * (0.002 * u_s), sd, tuft_col)
			}
		}

		// 12 fine backlit baihao down hairs ringing the luminous silver-tip spindle (Recipe 089)
		hair_col := Vec4{0.985, 0.995, 0.965, MAT_MATTE}
		for hk in 0 ..< 12 {
			ha := yaw + f32(2.399963) * f32(hk)
			D_h := u_ax * math.cos(ha) + v_ax * math.sin(ha)
			W_h := vec3_cross(ax, D_h)
			E_h := center + ax * (f32(0.05) * h) + D_h * (f32(0.655) * r)
			nature_emit_tri(m, E_h - W_h * f32(0.00065), E_h + W_h * f32(0.00065), E_h + ax * f32(0.014) + D_h * f32(0.004), D_h, hair_col)
		}
	}

	// Tiered glossy emerald camellia tea-leaf rosette cluster with finely serrated 22x5 upper-tier MAT_GLAZED blades (Recipe 089)!
	add_camellia_rosette_cluster :: proc(m: ^Mesh_Data, anchor, c: Vec3, r, yaw: f32, seed: u32, bark: Vec4) -> [7]Vec3 {
		up := Vec3{0, 1, 0}
		ros_centers: [7]Vec3
		add_clean_ellipsoid(m, c, {r * 0.56, r * 0.22, r * 0.52}, yaw, 4, 10, {0.055, 0.195, 0.105, MAT_MATTE})

		for qi in 0 ..< 7 {
			qh := seed + u32(qi * 197 + 13)
			ang := yaw + 2.399963 * f32(qi) + (hash_u32(qh) - 0.5) * 0.25
			rho: f32 = (qi == 0) ? 0.0 : (0.32 + 0.085 * f32(qi))
			d_r := Vec3{math.cos(ang), 0, math.sin(ang)}
			ros_c := c + d_r * (r * rho) + up * (r * (0.22 - 0.24 * rho * rho))
			ros_centers[qi] = ros_c

			stem_mid := lerp_vec3(anchor, ros_c, 0.52) + up * (0.06 * r)
			st_pts := [3]Vec3{anchor, stem_mid, ros_c}
			st_rad := [3]f32{0.024 * r, 0.015 * r, 0.008 * r}
			add_tube_path(m, st_pts[:], st_rad[:], 6, bark, false)

			// 8 sculpted cupped 5-column glossy camellia tea leaves per rosette across 2 sunlit height tiers (Recipe 089)!
			for li in 0 ..< 8 {
				lh := qh + u32(li * 29 + 5)
				la := ang + 2.399963 * f32(li) + (hash_u32(lh) - 0.5) * 0.22
				is_upper := li >= 4
				tier := is_upper ? f32(1.0) : f32(0.0)
				ld := Vec3{math.cos(la), 0, math.sin(la)}
				lw := Vec3{-ld.z, 0, ld.x}
				llen := r * (0.40 - 0.06 * tier) * (0.88 + 0.22 * hash_u32(lh + 1))
				lhw  := llen * 0.25
				elev := 0.12 + 0.24 * tier + 0.08 * hash_u32(lh + 2)

				J := is_upper ? 22 : 10
				mat_l := is_upper ? MAT_GLAZED : MAT_MATTE
				c_base := is_upper ? Vec4{0.065, 0.345, 0.145, mat_l} : Vec4{0.045, 0.225, 0.115, mat_l}
				c_vein := is_upper ? Vec4{0.405, 0.715, 0.285, mat_l} : Vec4{0.185, 0.445, 0.195, mat_l}
				c_tip  := is_upper ? Vec4{0.535, 0.815, 0.315, mat_l} : Vec4{0.175, 0.425, 0.185, mat_l}

				p0 := ros_c
				p3 := p0 + ld * llen + up * (llen * (elev - 0.04))
				n_pole := nature_safe_norm(up - ld * (elev - 0.04), up)

				p0_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{p0, {0, 0, 0}, c_base, {0.5, 0.0}})
				for j in 1 ..< J {
					t := f32(j) / f32(J)
					k := math.sin(f32(math.PI) * t)
					for i in -2 ..= 2 {
						u := f32(i) * f32(0.5)
						serr := (is_upper && abs(i) == 2) ? ((j % 2 == 1) ? f32(1.055) : f32(0.895)) : f32(1.0)
						w_fac := lhw * k * (f32(1.12) - f32(0.24) * t) * serr
						p := p0 + ld * (llen * t) + lw * (w_fac * u) + up * (llen * ((elev - f32(0.04)) * t + k * (f32(0.125) + f32(0.036) * u * u + f32(0.012) * (f32(1.0) - abs(u)))))
						col: Vec4
						if is_upper {
							rgb := lerp_vec3({0.065, 0.345, 0.145}, {0.535, 0.815, 0.315}, t)
							if i == 0 {
								rgb = lerp_vec3(rgb, {0.405, 0.715, 0.285}, f32(0.65) * k)
							}
							col = {min(rgb.x, 0.98), min(rgb.y, 0.98), min(rgb.z, 0.98), MAT_GLAZED}
						} else {
							col = (i == 0) ? c_vein : ((j >= 6) ? c_tip : c_base)
						}
						append(&m.verts, Vertex3D{p, {0, 0, 0}, col, {f32(0.5) + f32(0.5) * u, t}})
					}
				}
				p3_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{p3, {0, 0, 0}, c_tip, {0.5, 1.0}})

				// Exact +up oriented winding + smooth area-weighted accumulated normals including both poles (stride 5)!
				r1 := p0_idx + 1
				for ci_k in 0 ..< 4 {
					nature_push_indexed_tri(m, p0_idx, r1 + u32(ci_k + 1), r1 + u32(ci_k), up, true)
				}
				for j in 0 ..< J - 2 {
					a := p0_idx + 1 + u32(j * 5)
					d_v := a + 5
					for ci_k in 0 ..< 4 {
						k0 := u32(ci_k)
						nature_push_indexed_tri(m, a + k0, d_v + k0 + 1, d_v + k0, up, true)
						nature_push_indexed_tri(m, a + k0, a + k0 + 1,   d_v + k0 + 1, up, true)
					}
				}
				last_r := p0_idx + 1 + u32(5 * (J - 2))
				for ci_k in 0 ..< 4 {
					nature_push_indexed_tri(m, last_r + u32(ci_k), last_r + u32(ci_k + 1), p3_idx, up, true)
				}
				for vi in int(p0_idx) ..= int(p3_idx) {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, n_pole)
				}
			}
		}
		return ros_centers
	}

	nearest_rosette :: proc(ros: [7]Vec3, target: Vec3) -> Vec3 {
		best := ros[0]
		best_d2 := f32(1e9)
		for rc in ros {
			dv := rc - target
			d2 := mesh_dot(dv, dv)
			if d2 < best_d2 {
				best_d2 = d2
				best = rc
			}
		}
		return best
	}

	add_wild_tea_tree :: proc(
		m: ^Mesh_Data,
		x, z, height, yaw: f32,
		seed: u32,
		bark, moss_b, lic_a, lic_b: Vec4,
	) {
		by := terrain_height(x, z)
		base := Vec3{x, by, z}
		h := height
		twist := (hash_u32(seed) - 0.5) * 0.55

		t0 := base + Vec3{0.0, -0.35, 0.0}
		t1 := base + rot_y({0.12, h * 0.24, 0.08 * twist}, yaw)
		t2 := base + rot_y({-0.18, h * 0.50, 0.22 * twist}, yaw)
		t3 := base + rot_y({0.20, h * 0.76, -0.14 * twist}, yaw)
		t4 := base + rot_y({0.06, h * 0.94, 0.08 * twist}, yaw)
		pts := [5]Vec3{t0, t1, t2, t3, t4}
		rads := [5]f32{0.31, 0.22, 0.17, 0.125, 0.082}

		// 1. 36-sided deeply fluted ancient gnarled wild tea-tree trunk + deep bark groove deformation & moss patina (Recipe 089)
		trunk_v0 := len(m.verts)
		add_furrowed_trunk_path(m, pts[:], rads[:], bark, moss_b, 1.0, yaw, 1.45, seed, 12, 36, 7)
		trunk_v1 := len(m.verts)
		if trunk_v1 - trunk_v0 >= 49 * 36 {
			seed_f := f32(seed % 97) * f32(0.17)
			ring_c: [49]Vec3
			for j in 0 ..= 48 {
				c_sum := Vec3{0, 0, 0}
				for s_i in 0 ..< 36 {
					c_sum += m.verts[trunk_v0 + j * 36 + s_i].pos
				}
				ring_c[j] = c_sum / f32(36.0)
			}
			for j in 1 ..< 48 {
				t := f32(j) / f32(48.0)
				st_t := math.sin(f32(math.PI) * t)
				for s_i in 0 ..< 36 {
					vi := trunk_v0 + j * 36 + s_i
					a := f32(math.TAU) * f32(s_i) / f32(36.0)
					R_v := m.verts[vi].pos - ring_c[j]
					q := f32(0.5) + f32(0.5) * math.cos(f32(7.0) * a + f32(1.45) * t + f32(0.24) * math.sin(f32(11.0) * t + seed_f))
					q3 := q * q * q
					m.verts[vi].pos -= R_v * (f32(0.095) * q3 * st_t)
					gr_rgb := lerp_vec3({bark.x, bark.y, bark.z}, {0.145, 0.103, 0.071}, q3 * st_t)
					mm := clamp(f32(0.55) + f32(0.32) * math.cos(a - f32(0.8)) + f32(0.22) * math.sin(f32(13.0) * t + f32(3.0) * a) - f32(0.48) * t, f32(0.0), f32(1.0))
					rgb := lerp_vec3(gr_rgb, {0.245, 0.365, 0.135}, mm * (f32(1.0) - f32(0.5) * q3))
					m.verts[vi].color = {rgb.x, rgb.y, rgb.z, MAT_WOOD}
				}
			}
			// Recompute wrapped central-difference normals on the deeply grooved trunk surface
			for j in 1 ..< 48 {
				for s_i in 0 ..< 36 {
					vi := trunk_v0 + j * 36 + s_i
					sm := (s_i + 35) % 36
					sp := (s_i + 1) % 36
					da := m.verts[trunk_v0 + j * 36 + sp].pos - m.verts[trunk_v0 + j * 36 + sm].pos
					dt := m.verts[trunk_v0 + (j + 1) * 36 + s_i].pos - m.verts[trunk_v0 + (j - 1) * 36 + s_i].pos
					R_v := nature_safe_norm(m.verts[vi].pos - ring_c[j], m.verts[vi].normal)
					nn := nature_safe_norm(vec3_cross(dt, da), m.verts[vi].normal)
					if mesh_dot(nn, R_v) < 0 { nn = -nn }
					m.verts[vi].normal = nn
				}
			}
		}

		// 2. Sweeping Catmull-Rom forked buttress roots + 4 secondary fluted surface roots (Recipe 089)
		add_gnarled_buttress_roots(m, base, 0.88, yaw, seed + 29, bark, moss_b, 12, 14)
		{
			U := Vec3{0, 1, 0}
			for rk in 0 ..< 4 {
				a := yaw + 0.43 + math.TAU * f32(rk) / 4.0
				D := Vec3{math.cos(a), 0, math.sin(a)}
				S := vec3_cross(D, U)
				L := 0.72 + 0.035 * f32(rk)
				sp_p: [9]Vec3
				sp_r: [9]f32
				for i in 0 ..= 8 {
					t := f32(i) / 8.0
					P := base + D * (0.13 + L * t) + S * (0.055 * math.sin(math.TAU * t))
					P.y = terrain_height(P.x, P.z) + 0.036 + 0.041 * math.sin(math.PI * t) - 0.11 * t * t * t
					sp_p[i] = P
					sp_r[i] = 0.084 - 0.070 * t
				}
				rb := u32(len(m.verts))
				for i in 0 ..= 8 {
					t := f32(i) / 8.0
					T := nature_safe_norm(sp_p[min(i + 1, 8)] - sp_p[max(i - 1, 0)], D)
					B := nature_safe_norm(vec3_cross(T, U), S)
					N := vec3_cross(B, T)
					for sr in 0 ..< 10 {
						q := math.TAU * f32(sr) / 10.0
						cq, sq := math.cos(q), math.sin(q)
						F_fl := 1.0 + 0.105 * math.cos(3.0 * q + 3.8 * t)
						pos := sp_p[i] + (B * cq + N * (0.72 * sq)) * (sp_r[i] * F_fl)
						nrm := nature_safe_norm(B * cq + N * (sq / 0.72), N)
						mw := clamp(0.18 + 0.68 * sq + 0.13 * math.cos(3.0 * q + 4.0 * t), f32(0.0), f32(1.0))
						rc := mix_vec4(bark, moss_b, mw)
						rc.w = MAT_WOOD
						append(&m.verts, Vertex3D{pos, nrm, rc, {f32(sr) / 10.0, t}})
					}
				}
				for i in 0 ..< 8 {
					r0 := rb + u32(i * 10)
					r1 := r0 + 10
					for sr in 0 ..< 10 {
						sn := u32((sr + 1) % 10)
						ia, ib, ic, id := r0 + u32(sr), r0 + sn, r1 + sn, r1 + u32(sr)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
			}
		}

		// 3. 18 conformal scalloped lichen crust medallions sampled directly off the fluted trunk surface!
		if trunk_v1 > trunk_v0 {
			n_tv := trunk_v1 - trunk_v0
			for li in 0 ..< 18 {
				lk := seed + u32(li * 83 + 11)
				lt := 0.14 + 0.66 * hash_u32(lk)
				la := math.TAU * hash_u32(lk + 1)
				target_y := lerp_f32(t0.y, t4.y, lt)
				target_d := Vec3{math.cos(la), 0, math.sin(la)}
				best_vi := trunk_v0
				best_score := f32(1e9)
				for vi := trunk_v0; vi < trunk_v1; vi += 1 {
					v := m.verts[vi]
					dy := v.pos.y - target_y
					ang_err := 1.0 - mesh_dot(nature_safe_norm({v.normal.x, 0, v.normal.z}, target_d), target_d)
					sc := dy * dy * 4.0 + ang_err
					if sc < best_score {
						best_score = sc
						best_vi = vi
					}
				}
				_ = n_tv
				p_s := m.verts[best_vi].pos
				n_s := nature_safe_norm(m.verts[best_vi].normal, target_d)
				t_u := nature_safe_norm(vec3_cross({0, 1, 0}, n_s), {1, 0, 0})
				t_v := vec3_cross(n_s, t_u)
				lr := 0.036 + 0.036 * hash_u32(lk + 2)
				lh := 0.044 + 0.040 * hash_u32(lk + 3)
				span := clamp(int(lt * 4.0), 0, 3)
				curv_r := max(rads[span], f32(0.10))

				L_SEC :: 12
				L_RAD :: 3
				c_idx := u32(len(m.verts))
				append(&m.verts, Vertex3D{p_s + n_s * 0.0055, n_s, lic_b, {0.5, 0.5}})
				for rj in 1 ..= L_RAD {
					q := f32(rj) / f32(L_RAD)
					col_l := mix_vec4(lic_b, lic_a, q)
					col_l.w = MAT_MATTE
					for s in 0 ..< L_SEC {
						a := math.TAU * f32(s) / f32(L_SEC)
						scallop := 1.0 + 0.09 * math.cos(5.0 * a + la)
						xu := lr * math.cos(a) * q * scallop
						xv := lh * math.sin(a) * q * scallop
						relief := 0.004 * (1.0 - q * q) + 0.0015 * math.sin(math.PI * q) - 0.45 * (xu * xu) / curv_r
						pos := p_s + t_u * xu + t_v * xv + n_s * relief
						append(&m.verts, Vertex3D{pos, n_s, col_l, {0.5 + 0.5 * q * math.cos(a), 0.5 + 0.5 * q * math.sin(a)}})
					}
				}
				st := u32(L_SEC)
				for s in 0 ..< L_SEC {
					sn := u32((s + 1) % L_SEC)
					append(&m.indices, c_idx, c_idx + 1 + u32(s), c_idx + 1 + sn)
				}
				for rj in 0 ..< L_RAD - 1 {
					r0 := c_idx + 1 + u32(rj) * st
					r1 := c_idx + 1 + u32(rj + 1) * st
					for s in 0 ..< L_SEC {
						sn := u32((s + 1) % L_SEC)
						append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + sn, r0 + u32(s), r1 + sn, r0 + sn)
					}
				}
			}
		}

		// 4. Spreading 14-sided gnarled primary boughs + tiered sculpted camellia rosettes + anchored silver-tip buds!
		branch_specs := [3]struct { start_idx: int, dir: Vec3, droop: f32 }{
			{2, {-1.15, 0.22, 0.85}, -0.10},
			{2, { 1.05, 0.34, -0.68}, 0.08},
			{3, { 0.35, 0.42,  0.92}, 0.12},
		}
		for bs, bi in branch_specs {
			origin := pts[bs.start_idx]
			mid := origin + rot_y(bs.dir * 0.56 + Vec3{0.0, 0.18, 0.0}, yaw)
			tip := origin + rot_y(bs.dir + Vec3{0.0, bs.droop, 0.0}, yaw)
			b_pts := [3]Vec3{origin, mid, tip}
			b_rad := [3]f32{0.115, 0.078, 0.044}
			add_gnarled_bough(m, b_pts[:], b_rad[:], 6, 14, bark, moss_b, 0.065)

			crown_c := tip + Vec3{0.0, 0.12, 0.0}
			crown_yaw := yaw + f32(bi) * 0.8
			ros := add_camellia_rosette_cluster(m, tip, crown_c, 0.96, crown_yaw, seed + u32(bi * 71), bark)

			// 3 sculpted white 5-petal wild camellia tea blossoms per branch (9x5 petals + 16 stamens -- Recipe 089!)
			emit_wild_camellia_blossom :: proc(m: ^Mesh_Data, C_fl: Vec3, crown_yaw, qi_f: f32) {
				U_b := Vec3{0, 1, 0}
				st_rings := [3][3]f32{{0.0, 0.0, 0.0014}, {0.021, 0.007, 0.0013}, {0.024, 0.008, 0.0032}}
				fil_c := Vec4{0.985, 0.775, 0.225, MAT_MATTE}
				ant_c := Vec4{1.000, 0.585, 0.055, MAT_MATTE}
				A_fl := nature_safe_norm(U_b + rot_y({0.42, 0, 0}, crown_yaw + qi_f), U_b)
				X_fl := nature_safe_norm(vec3_cross({0, 0, 1}, A_fl), {1, 0, 0})
				Z_fl := vec3_cross(A_fl, X_fl)
				// 5 cupped creamy-white camellia petals (9x5 grid = 45V / 64T each)
				for p_i in 0 ..< 5 {
					a_p := crown_yaw + f32(math.TAU) * f32(p_i) / f32(5.0)
					D_p := X_fl * math.cos(a_p) + Z_fl * math.sin(a_p)
					S_p := vec3_cross(A_fl, D_p)
					pb := u32(len(m.verts))
					for j in 0 ..< 9 {
						t := f32(j) / f32(8.0)
						w := f32(0.003) + f32(0.023) * math.sin(f32(2.72) * t)
						rgb := lerp_vec3({0.965, 0.875, 0.625}, {0.998, 0.992, 0.965}, t)
						col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
						for i in 0 ..< 5 {
							u := f32(i) * f32(0.5) - f32(1.0)
							L_p := f32(0.003) + f32(0.052) * t - f32(0.003) * u * u * t
							P_v := C_fl + D_p * L_p + S_p * (w * u) + A_fl * (f32(0.003) + f32(0.016) * t * t + f32(0.006) * u * u * math.sin(f32(math.PI) * t) + f32(0.002) * t * math.sin(f32(6.0) * u + f32(p_i)))
							append(&m.verts, Vertex3D{P_v, {0, 0, 0}, col, {f32(0.5) + f32(0.5) * u, t}})
						}
					}
					for j in 0 ..< 8 {
						for i in 0 ..< 4 {
							ia := pb + u32(j * 5 + i)
							ib := ia + 1
							ic := ia + 6
							id := ia + 5
							nature_push_indexed_tri(m, ia, ib, ic, A_fl, true)
							nature_push_indexed_tri(m, ia, ic, id, A_fl, true)
						}
					}
					for vi in int(pb) ..< int(pb) + 45 {
						m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, A_fl)
					}
				}
				// 16 sculpted 3-ring pentagonal golden stamens with amber anthers
				for k in 0 ..< 16 {
					b_s := f32(2.399963) * f32(k)
					R_s := X_fl * math.cos(b_s) + Z_fl * math.sin(b_s)
					B_s := C_fl + R_s * f32(0.004) + A_fl * f32(0.003)
					h_m: f32 = (k % 2 == 1) ? f32(0.84) : f32(1.0)
					o_m: f32 = (k % 2 == 1) ? f32(1.55) : f32(1.0)
					sb := u32(len(m.verts))
					for ri in 0 ..< 3 {
						rc := B_s + A_fl * (st_rings[ri][0] * h_m) + R_s * (st_rings[ri][1] * o_m)
						rr := st_rings[ri][2]
						sc := (ri == 2) ? ant_c : fil_c
						for s_i in 0 ..< 5 {
							q := f32(math.TAU) * f32(s_i) / f32(5.0)
							rd := X_fl * math.cos(q) + Z_fl * math.sin(q)
							append(&m.verts, Vertex3D{rc + rd * rr, rd, sc, {0, 0}})
						}
					}
					apex_i := u32(len(m.verts))
					append(&m.verts, Vertex3D{B_s + A_fl * (f32(0.028) * h_m) + R_s * (f32(0.009) * o_m), A_fl, ant_c, {0, 0}})
					for ri in 0 ..< 2 {
						r0 := sb + u32(ri * 5)
						r1 := r0 + 5
						for s_i in 0 ..< 5 {
							sn := u32((s_i + 1) % 5)
							ia, ib, ic, id := r0 + u32(s_i), r0 + sn, r1 + sn, r1 + u32(s_i)
							exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
							nature_push_indexed_tri(m, ia, ib, ic, exp_n)
							nature_push_indexed_tri(m, ia, ic, id, exp_n)
						}
					}
					top_r := sb + 10
					for s_i in 0 ..< 5 {
						sn := u32((s_i + 1) % 5)
						nature_push_indexed_tri(m, top_r + u32(s_i), top_r + sn, apex_i, A_fl)
					}
				}
			}

			for qi in ([3]int{1, 3, 5}) {
				emit_wild_camellia_blossom(m, ros[qi], crown_yaw, f32(qi))
			}

			for ni in 0 ..< 5 {
				na := f32(bi * 2 + ni) * (math.TAU / 5.0) + 0.22
				bud_p := crown_c + rot_y({math.cos(na) * 0.92, 0.12 + f32(ni % 3) * 0.06, math.sin(na) * 0.84}, crown_yaw)
				add_silver_tip_bud(m, bud_p, nearest_rosette(ros, bud_p), 0.062, 0.105, crown_yaw + na, bark)
			}
		}

		// Crowning apex glossy rosette dome + 28th crown camellia blossom on seed==301 + 6 anchored luminous silver-tip buds
		upper_c := t4 + Vec3{0.0, 0.22, 0.0}
		upper_ros := add_camellia_rosette_cluster(m, t4, upper_c, 1.24, yaw, seed + 251, bark)
		if seed == 301 {
			U_b := Vec3{0, 1, 0}
			st_rings := [3][3]f32{{0.0, 0.0, 0.0014}, {0.021, 0.007, 0.0013}, {0.024, 0.008, 0.0032}}
			fil_c := Vec4{0.985, 0.775, 0.225, MAT_MATTE}
			ant_c := Vec4{1.000, 0.585, 0.055, MAT_MATTE}
			C_fl := upper_ros[2]
			A_fl := nature_safe_norm(U_b + rot_y({0.42, 0, 0}, yaw + f32(2.0)), U_b)
			X_fl := nature_safe_norm(vec3_cross({0, 0, 1}, A_fl), {1, 0, 0})
			Z_fl := vec3_cross(A_fl, X_fl)
			for p_i in 0 ..< 5 {
				a_p := yaw + f32(math.TAU) * f32(p_i) / f32(5.0)
				D_p := X_fl * math.cos(a_p) + Z_fl * math.sin(a_p)
				S_p := vec3_cross(A_fl, D_p)
				pb := u32(len(m.verts))
				for j in 0 ..< 9 {
					t := f32(j) / f32(8.0)
					w := f32(0.003) + f32(0.023) * math.sin(f32(2.72) * t)
					rgb := lerp_vec3({0.965, 0.875, 0.625}, {0.998, 0.992, 0.965}, t)
					col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					for i in 0 ..< 5 {
						u := f32(i) * f32(0.5) - f32(1.0)
						L_p := f32(0.003) + f32(0.052) * t - f32(0.003) * u * u * t
						P_v := C_fl + D_p * L_p + S_p * (w * u) + A_fl * (f32(0.003) + f32(0.016) * t * t + f32(0.006) * u * u * math.sin(f32(math.PI) * t) + f32(0.002) * t * math.sin(f32(6.0) * u + f32(p_i)))
						append(&m.verts, Vertex3D{P_v, {0, 0, 0}, col, {f32(0.5) + f32(0.5) * u, t}})
					}
				}
				for j in 0 ..< 8 {
					for i in 0 ..< 4 {
						ia := pb + u32(j * 5 + i)
						ib := ia + 1
						ic := ia + 6
						id := ia + 5
						nature_push_indexed_tri(m, ia, ib, ic, A_fl, true)
						nature_push_indexed_tri(m, ia, ic, id, A_fl, true)
					}
				}
				for vi in int(pb) ..< int(pb) + 45 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, A_fl)
				}
			}
			for k in 0 ..< 16 {
				b_s := f32(2.399963) * f32(k)
				R_s := X_fl * math.cos(b_s) + Z_fl * math.sin(b_s)
				B_s := C_fl + R_s * f32(0.004) + A_fl * f32(0.003)
				h_m: f32 = (k % 2 == 1) ? f32(0.84) : f32(1.0)
				o_m: f32 = (k % 2 == 1) ? f32(1.55) : f32(1.0)
				sb := u32(len(m.verts))
				for ri in 0 ..< 3 {
					rc := B_s + A_fl * (st_rings[ri][0] * h_m) + R_s * (st_rings[ri][1] * o_m)
					rr := st_rings[ri][2]
					sc := (ri == 2) ? ant_c : fil_c
					for s_i in 0 ..< 5 {
						q := f32(math.TAU) * f32(s_i) / f32(5.0)
						rd := X_fl * math.cos(q) + Z_fl * math.sin(q)
						append(&m.verts, Vertex3D{rc + rd * rr, rd, sc, {0, 0}})
					}
				}
				apex_i := u32(len(m.verts))
				append(&m.verts, Vertex3D{B_s + A_fl * (f32(0.028) * h_m) + R_s * (f32(0.009) * o_m), A_fl, ant_c, {0, 0}})
				for ri in 0 ..< 2 {
					r0 := sb + u32(ri * 5)
					r1 := r0 + 5
					for s_i in 0 ..< 5 {
						sn := u32((s_i + 1) % 5)
						ia, ib, ic, id := r0 + u32(s_i), r0 + sn, r1 + sn, r1 + u32(s_i)
						exp_n := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal + m.verts[id].normal
						nature_push_indexed_tri(m, ia, ib, ic, exp_n)
						nature_push_indexed_tri(m, ia, ic, id, exp_n)
					}
				}
				top_r := sb + 10
				for s_i in 0 ..< 5 {
					sn := u32((s_i + 1) % 5)
					nature_push_indexed_tri(m, top_r + u32(s_i), top_r + sn, apex_i, A_fl)
				}
			}
		}
		for ni in 0 ..< 6 {
			na := f32(ni) * (math.TAU / 6.0) + 0.30
			bud_p := upper_c + rot_y({math.cos(na) * 1.12, 0.18 + f32(ni % 2) * 0.10, math.sin(na) * 1.04}, yaw)
			add_silver_tip_bud(m, bud_p, nearest_rosette(upper_ros, bud_p), 0.068, 0.114, yaw + na, bark)
		}
	}

	// Rounded-corner beveled stone slab helper (8 samples/corner, split crease normals, flat caps, MAT_COBBLE)
	add_rounded_stone_slab :: proc(
		m: ^Mesh_Data,
		base: Vec3,
		hx, hz, corner_r, yaw: f32,
		prof: [][2]f32, // {y, inset}
		cols: []Vec4,
	) {
		n_r := len(prof)
		if n_r < 2 || len(cols) < n_r { return }
		CORN_S :: 8
		PERIM :: CORN_S * 4
		rings := make([][PERIM]Vec3, n_r, context.temp_allocator)
		for r in 0 ..< n_r {
			y := prof[r][0]
			ins := prof[r][1]
			rx := max(hx - ins, f32(0.01))
			rz := max(hz - ins, f32(0.01))
			cr := min(corner_r, min(rx, rz) * 0.85)
			ix := rx - cr
			iz := rz - cr
			c_offs := [4][2]f32{{ix, iz}, {-ix, iz}, {-ix, -iz}, {ix, -iz}}
			for ci in 0 ..< 4 {
				a0 := f32(ci) * (math.PI * 0.5)
				for si in 0 ..< CORN_S {
					a := a0 + (f32(si) + 0.5) / f32(CORN_S) * (math.PI * 0.5)
					lx := c_offs[ci][0] + cr * math.cos(a)
					lz := c_offs[ci][1] + cr * math.sin(a)
					rings[r][ci * CORN_S + si] = base + rot_y({lx, y, lz}, yaw)
				}
			}
		}
		// Split crease normals across each vertical bevel band; smooth around corner arcs
		for r in 0 ..< n_r - 1 {
			band_base := u32(len(m.verts))
			dy := prof[r + 1][0] - prof[r][0]
			dins := prof[r + 1][1] - prof[r][1] // positive inset means shrinking radius -> upward slope
			for row_k in 0 ..< 2 {
				rr := r + row_k
				for i in 0 ..< PERIM {
					ci := i / CORN_S
					si := i % CORN_S
					a := f32(ci) * (math.PI * 0.5) + (f32(si) + 0.5) / f32(CORN_S) * (math.PI * 0.5)
					out_xz := rot_y({math.cos(a), 0, math.sin(a)}, yaw)
					nn := nature_safe_norm(out_xz * dy + Vec3{0, dins, 0}, out_xz)
					append(&m.verts, Vertex3D{rings[rr][i], nn, cols[rr], {f32(i) / f32(PERIM), f32(rr) / f32(n_r - 1)}})
				}
			}
			for i in 0 ..< PERIM {
				inext := u32((i + 1) % PERIM)
				a := band_base + u32(i)
				b := band_base + u32(PERIM) + u32(i)
				c := band_base + u32(PERIM) + inext
				d := band_base + inext
				append(&m.indices, a, b, c, a, c, d)
			}
		}
		// Flat bottom cap (-Y) & flat top cap (+Y)
		bc := u32(len(m.verts))
		append(&m.verts, Vertex3D{base + Vec3{0, prof[0][0], 0}, {0, -1, 0}, cols[0], {0.5, 0.5}})
		br := u32(len(m.verts))
		for i in 0 ..< PERIM { append(&m.verts, Vertex3D{rings[0][i], {0, -1, 0}, cols[0], {0.5, 0.5}}) }
		for i in 0 ..< PERIM { append(&m.indices, bc, br + u32(i), br + u32((i + 1) % PERIM)) }

		tc := u32(len(m.verts))
		append(&m.verts, Vertex3D{base + Vec3{0, prof[n_r - 1][0], 0}, {0, 1, 0}, cols[n_r - 1], {0.5, 0.5}})
		tr := u32(len(m.verts))
		for i in 0 ..< PERIM { append(&m.verts, Vertex3D{rings[n_r - 1][i], {0, 1, 0}, cols[n_r - 1], {0.5, 0.5}}) }
		for i in 0 ..< PERIM { append(&m.indices, tc, tr + u32((i + 1) % PERIM), tr + u32(i)) }
	}

	// 3 Ancient Gnarled Lichen-Crusted Wild Tea Trees
	add_wild_tea_tree(&m, WILD_GROVE_MESH_POS.x + 0.2, WILD_GROVE_MESH_POS.z - 1.3, 4.3,  0.35, 301, bark, moss_bark, lichen_a, lichen_b)
	add_wild_tea_tree(&m, WILD_GROVE_MESH_POS.x - 1.6, WILD_GROVE_MESH_POS.z + 0.2, 3.4,  2.05, 307, bark, moss_bark, lichen_a, lichen_b)
	add_wild_tea_tree(&m, WILD_GROVE_MESH_POS.x + 1.7, WILD_GROVE_MESH_POS.z + 0.6, 3.8, -1.15, 313, bark, moss_bark, lichen_a, lichen_b)

	// 2 Sculpted Ancient Wild Tea Bushes with gnarled woody base stems, glossy leaf rosettes & anchored silver-tip buds!
	bush_coords := [2][2]f32{
		{WILD_GROVE_MESH_POS.x - 0.9, WILD_GROVE_MESH_POS.z + 1.7},
		{WILD_GROVE_MESH_POS.x + 1.0, WILD_GROVE_MESH_POS.z - 1.5},
	}
	for bc, bi in bush_coords {
		by := terrain_height(bc[0], bc[1])
		bp := Vec3{bc[0], by, bc[1]}
		yaw := f32(bi) * 1.4 + 0.4
		b_stem := [3]Vec3{bp + Vec3{0, -0.18, 0}, bp + rot_y({0.06, 0.16, 0.04}, yaw), bp + Vec3{0, 0.34, 0}}
		b_rad  := [3]f32{0.12, 0.085, 0.055}
		add_gnarled_bough(&m, b_stem[:], b_rad[:], 3, 10, bark, moss_bark, 0.07)
		ros_a := add_camellia_rosette_cluster(&m, bp + Vec3{0, 0.28, 0}, bp + Vec3{0.0, 0.36, 0.0}, 0.78, yaw, u32(419 + bi * 53), bark)
		_ = add_camellia_rosette_cluster(&m, bp + Vec3{0, 0.32, 0}, bp + rot_y({0.24, 0.50, -0.14}, yaw), 0.58, yaw + 0.7, u32(487 + bi * 53), bark)
		for ni in 0 ..< 6 {
			na := f32(ni) * (math.TAU / 6.0) + 0.18
			bud_p := bp + rot_y({math.cos(na) * 0.70, 0.46 + f32(ni % 2) * 0.12, math.sin(na) * 0.62}, yaw)
			add_silver_tip_bud(&m, bud_p, nearest_rosette(ros_a, bud_p), 0.056, 0.095, yaw + na, bark)
		}
	}

	// Rounded-corner beveled mossy stone offering bench + 32-sided celadon offering tea bowl
	b_x := WILD_GROVE_MESH_POS.x - 0.1
	b_z := WILD_GROVE_MESH_POS.z + 0.5
	b_y := terrain_height(b_x, b_z)
	b_yaw: f32 = -0.35
	bench_p := Vec3{b_x, b_y, b_z}
	foot_prof := [4][2]f32{{-0.140, 0.008}, {-0.128, 0.0}, {0.343, 0.0}, {0.355, 0.008}}
	foot_cols := [4]Vec4{stone_moss, stone_moss, stone_dark, stone_dark}
	for sx in ([2]f32{-0.48, 0.48}) {
		add_rounded_stone_slab(&m, bench_p + rot_y({sx, 0.0, 0.0}, b_yaw), 0.110, 0.180, 0.028, b_yaw, foot_prof[:], foot_cols[:])
	}
	slab_prof := [5][2]f32{{0.355, 0.012}, {0.367, 0.0}, {0.466, 0.0}, {0.480, 0.006}, {0.485, 0.014}}
	slab_cols := [5]Vec4{stone_moss, stone_moss, stone_col, stone_col, {0.56, 0.55, 0.49, MAT_COBBLE}}
	add_rounded_stone_slab(&m, bench_p, 0.710, 0.220, 0.042, b_yaw, slab_prof[:], slab_cols[:])

	bowl_p := bench_p + rot_y({0.36, 0.485, -0.04}, b_yaw)
	cup := [12][2]f32{
		{0.041, 0.000}, {0.045, 0.003}, {0.045, 0.009}, {0.054, 0.015},
		{0.072, 0.032}, {0.084, 0.057}, {0.088, 0.068}, {0.086, 0.072},
		{0.080, 0.072}, {0.076, 0.068}, {0.068, 0.039}, {0.035, 0.014},
	}
	add_lathe(&m, bowl_p, cup[:], 32, bowl_col, true, false)
	// Close celadon offering cup inner floor cleanly (+Y)
	{
		fl_c := u32(len(m.verts))
		append(&m.verts, Vertex3D{bowl_p + Vec3{0, 0.014, 0}, {0, 1, 0}, bowl_col, {0.5, 0.5}})
		fl_r := u32(len(m.verts))
		for s in 0 ..< 32 {
			a := math.TAU * f32(s) / 32.0
			append(&m.verts, Vertex3D{bowl_p + Vec3{0.035 * math.cos(a), 0.014, 0.035 * math.sin(a)}, {0, 1, 0}, bowl_col, {0.5, 0.5}})
		}
		for s in 0 ..< 32 {
			sn := u32((s + 1) % 32)
			append(&m.indices, fl_c, fl_r + sn, fl_r + u32(s))
		}
	}

	// 15 detached 9x5 fallen white camellia petals + 8 loose petals across the mossy offering bench (Recipe 089)
	{
		U := Vec3{0, 1, 0}
		bloss_specs := [3][3]f32{
			{-0.515,  0.072, 0.31},
			{-0.365, -0.096, 1.17},
			{ 0.045,  0.093, 2.42},
		}
		for bs in bloss_specs {
			for k in 0 ..< 5 {
				a := bs[2] + f32(2.399963) * f32(k)
				d := f32(0.012) + f32(0.009) * f32(k)
				C := bench_p + rot_y({bs[0] + d * math.cos(a), f32(0.4858) + f32(0.00035) * f32(k), bs[1] + d * math.sin(a)}, b_yaw)
				D := rot_y({1, 0, 0}, b_yaw + a)
				S := vec3_cross(U, D)
				pb := u32(len(m.verts))
				for j in 0 ..< 9 {
					t := f32(j) / f32(8.0)
					w := f32(0.003) + f32(0.023) * math.sin(f32(2.72) * t)
					rgb := lerp_vec3({0.965, 0.875, 0.625}, {0.998, 0.992, 0.965}, t)
					col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
					for i in 0 ..< 5 {
						u := f32(i) * f32(0.5) - f32(1.0)
						L_p := f32(0.003) + f32(0.052) * t - f32(0.003) * u * u * t
						V := C + D * (f32(0.72) * L_p) + S * (f32(0.72) * w * u) + U * (f32(0.0015) * t + f32(0.003) * u * u + f32(0.002) * t * t)
						append(&m.verts, Vertex3D{V, {0, 0, 0}, col, {f32(0.5) + f32(0.5) * u, t}})
					}
				}
				for j in 0 ..< 8 {
					for i in 0 ..< 4 {
						ia := pb + u32(j * 5 + i)
						ib := ia + 1
						ic := ia + 6
						id := ia + 5
						nature_push_indexed_tri(&m, ia, ib, ic, U, true)
						nature_push_indexed_tri(&m, ia, ic, id, U, true)
					}
				}
				for vi in int(pb) ..< int(pb) + 45 {
					m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
				}
			}
		}

		// 8 scattered fallen individual white camellia petals across the mossy offering bench (Recipe 092)
		fallen_petals := [8][2]f32{
			{-0.60, -0.12}, {-0.44,  0.14}, {-0.26,  0.12}, {-0.16, -0.14},
			{ 0.06,  0.14}, { 0.19, -0.13}, { 0.49,  0.11}, { 0.58, -0.12},
		}
		fp_wids := [5]f32{0.003, 0.017, 0.026, 0.025, 0.012}
		for fp, fk in fallen_petals {
			C_p := bench_p + rot_y({fp[0], 0.4854, fp[1]}, b_yaw)
			D_p := rot_y({1, 0, 0}, b_yaw + 2.399963 * f32(fk))
			S_p := vec3_cross(U, D_p)
			pb := u32(len(m.verts))
			for j in 0 ..= 4 {
				t := f32(j) / 4.0
				rgb := lerp_vec3({0.955, 0.875, 0.655}, {0.995, 0.990, 0.965}, t)
				col := Vec4{rgb.x, rgb.y, rgb.z, MAT_MATTE}
				for i in 0 ..= 3 {
					u := 2.0 * f32(i) / 3.0 - 1.0
					P_v := C_p + (D_p * (0.002 + 0.057 * t) + S_p * (fp_wids[j] * u) + U * (0.0018 * t * t + 0.0012 * u * u)) * 0.78
					append(&m.verts, Vertex3D{P_v, {0, 0, 0}, col, {0.5 + 0.5 * u, t}})
				}
			}
			for j in 0 ..< 4 {
				for i in 0 ..< 3 {
					ia := pb + u32(j * 4 + i)
					ib := ia + 1
					ic := ia + 5
					id := ia + 4
					nature_push_indexed_tri(&m, ia, ib, ic, U, true)
					nature_push_indexed_tri(&m, ia, ic, id, U, true)
				}
			}
			for vi in int(pb) ..< int(pb) + 20 {
				m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, U)
			}
		}
	}

	// 3 flat chiseled stepping stones leading off the eastern road toward the grove
	step_stones := [3][2]f32{
		{11.4, -22.2},
		{13.0, -23.0},
		{14.6, -23.8},
	}
	for st, si in step_stones {
		sy := terrain_height(st[0], st[1])
		add_cylinder(&m, {st[0], sy - 0.22, st[1]}, 0.50, 0.46, 0.30, 10, (si % 2 == 0) ? stone_col : stone_moss)
		add_cylinder(&m, {st[0] + 0.04, sy + 0.06, st[1] - 0.03}, 0.42, 0.40, 0.04, 10, stone_col)
	}

	// Weathered timber boundary marker with jade silk ribbon
	mk_x: f32 = 12.2
	mk_z: f32 = -22.6
	mk_y := terrain_height(mk_x, mk_z)
	mk_base := Vec3{mk_x, mk_y, mk_z}
	mk_yaw: f32 = 0.45
	add_cylinder(&m, mk_base + Vec3{0.0, -0.20, 0.0}, 0.22, 0.18, 0.30, 8, stone_moss)
	add_box_rot(&m, mk_base + Vec3{0.0, 0.68, 0.0}, {0.13, 1.48, 0.13}, 0.03, mk_yaw, -0.05, dark_wood)
	add_box_rot(&m, mk_base + rot_y({0.0, 1.40, 0.0}, mk_yaw), {0.36, 0.08, 0.24}, 0.18, mk_yaw, -0.05, stone_dark)
	add_box(&m, mk_base + Vec3{0.0, 1.12, 0.0}, {0.16, 0.075, 0.16}, mk_yaw, ribbon_jd)
	rib_pts := [4]Vec3{
		mk_base + rot_y({0.08, 1.12, 0.0}, mk_yaw),
		mk_base + rot_y({0.26, 1.04, 0.05}, mk_yaw),
		mk_base + rot_y({0.42, 0.90, -0.04}, mk_yaw),
		mk_base + rot_y({0.56, 0.78, 0.06}, mk_yaw),
	}
	for ri in 0 ..< 3 {
		add_quad(
			&m,
			rib_pts[ri] + Vec3{0.0, 0.04, 0.0},
			rib_pts[ri] + Vec3{0.0, -0.04, 0.0},
			rib_pts[ri + 1] + Vec3{0.0, -0.035, 0.0},
			rib_pts[ri + 1] + Vec3{0.0, 0.035, 0.0},
			ribbon_jd,
		)
	}

	return m
}


// =========================================================================
// 5. GRACEFUL CURVED CUPPED DRIFTING PETALS & SERRATED AUTUMN MAPLE FLECKS
//    ACROSS QINGXI VALLEY (480 PETALS/FLECKS -- Pass-5 Singularity Recipe 093!)
// =========================================================================
// CRITICAL SPIKE FIX PRESERVED: Stores a single constant seed := hash_u32(ui + 37)
// in Vertex3D.uv = {seed, 0.0} on EVERY vertex (including BOTH poles) of each curved petal (world.hlsl sway_mode == 5)!
build_blossoms_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	count :: 480
	ROWS  :: 31
	COLS  :: 17
	reserve(&m.verts, count * 529)
	reserve(&m.indices, count * 2976)

	pet_len := [4]f32{1.06, 1.16, 1.30, 1.22}
	pet_wid := [4]f32{0.72, 0.76, 0.84, 0.81}
	pet_bow := [4]f32{0.24, 0.28, -0.10, -0.06}
	pet_cup := [4]f32{0.18, 0.22, 0.14, 0.17}
	pet_rgb := [4]Vec3{
		{1.000, 0.946, 0.920}, // luminous peach-ivory mountain blossom petal
		{1.000, 0.822, 0.858}, // soft blush-pink peach petal
		{0.920, 0.145, 0.065}, // glowing crimson autumn maple fleck
		{1.000, 0.625, 0.095}, // warm golden-amber autumn maple fleck
	}

	// 31 longitudinal interior stations x 17 transverse points + single root & tip poles = 529 verts, 992 tris/petal!
	for i in 0 ..< count {
		ui := u32(i * 47 + 13)
		px := -24.0 + hash_u32(ui) * 48.0
		pz := -34.0 + hash_u32(ui + 5) * 70.0
		py := terrain_height(px, pz) + 2.0 + hash_u32(ui + 11) * 7.0
		r: f32 = 0.044 + hash_u32(ui + 17) * 0.028

		// Constant per-petal seed in [0..1] copied identically to ALL 529 vertices of this petal!
		seed := hash_u32(ui + 37)
		uv_seed := Vec2{seed, 0.0}

		k := i % 4 // 240 peach petals (k=0,1), 120 crimson maple (k=2), 120 golden maple (k=3)
		h_asym := 2.0 * hash_u32(ui + 43) - 1.0
		curl   := 0.045 + 0.055 * hash_u32(ui + 53)
		twist  := 2.0 * hash_u32(ui + 59) - 1.0
		L := pet_len[k]
		W := pet_wid[k]
		B := pet_bow[k]
		C := pet_cup[k]
		rgb_base := pet_rgb[k]

		yaw := hash_u32(ui + 23) * math.TAU
		pitch := (hash_u32(ui + 29) - 0.5) * 0.9
		roll := (hash_u32(ui + 31) - 0.5) * 0.65
		center := Vec3{px, py, pz}
		fb_n := nature_safe_norm(rot_euler({0, 1, 0}, pitch, yaw, roll), {0, 1, 0})

		base_v := u32(len(m.verts))
		// Root pole (u = -1)
		p_root := center + rot_euler(Vec3{-L, 0.08, 0} * r, pitch, yaw, roll)
		c_root := Vec4{rgb_base.x * 0.88, rgb_base.y * 0.88, rgb_base.z * 0.88, MAT_EMISSIVE}
		append(&m.verts, Vertex3D{p_root, {0, 0, 0}, c_root, uv_seed})

		// 31 interior curved rows x 17 transverse points (serrated margin + raised central midrib vein on maple flecks!)
		for j in 1 ..= ROWS {
			t := f32(j) / f32(ROWS + 1)
			u := -math.cos(f32(math.PI) * t)
			f := math.sin(f32(math.PI) * t)
			w := W * f * (f32(1.0) + B * u)
			if k >= 2 {
				w *= f32(0.66) + f32(0.30) * abs(math.sin(f32(4.0) * f32(math.PI) * t)) + f32(0.055) * math.sin(f32(16.0) * f32(math.PI) * t)
			}
			for q in 0 ..< COLS {
				s := f32(q) / f32(8.0) - f32(1.0)
				e := s * s
				rib := max(f32(0.0), f32(1.0) - f32(8.0) * abs(s))
				lx := L * u
				lz := w * s + f32(0.085) * h_asym * f * f * u
				ly := f32(0.145) * u * u - f32(0.065) + f * f * ((C + f32(0.042) * e) * e + f32(0.095) * h_asym * u * s + f32(0.072) * twist * u * s)
				ly += f * f * (curl * e * e * (f32(0.85) + f32(0.55) * u) + f32(0.022) * e * math.sin(f32(3.0) * f32(math.PI) * t))
				if k >= 2 {
					ly += f * f * (f32(0.035) * rib + f32(0.025) * abs(s) + f32(0.019) * e * math.sin(f32(8.0) * f32(math.PI) * t) + f32(0.065) * u * u * s * twist)
				}
				pos := center + rot_euler(Vec3{lx, ly, lz} * r, pitch, yaw, roll)
				tint := f32(0.88) + f32(0.06) * (u + f32(1.0)) + f * (f32(0.045) * e + f32(0.025) * h_asym * s)
				rgb := rgb_base * tint + Vec3{0.022, 0.035, 0.028} * (f * e)
				if k >= 2 {
					rgb += Vec3{0.075, 0.135, 0.024} * (f * rib) + Vec3{0.035, 0.065, 0.008} * (f * e * e)
				}
				col := Vec4{min(rgb.x, 1.0), min(rgb.y, 1.0), min(rgb.z, 1.0), MAT_EMISSIVE}
				append(&m.verts, Vertex3D{pos, {0, 0, 0}, col, uv_seed})
			}
		}

		// Tip pole (u = +1)
		p_tip := center + rot_euler(Vec3{L, 0.08, 0} * r, pitch, yaw, roll)
		c_tip := Vec4{min(rgb_base.x, 1.0), min(rgb_base.y, 1.0), min(rgb_base.z, 1.0), MAT_EMISSIVE}
		tip_v := u32(len(m.verts))
		append(&m.verts, Vertex3D{p_tip, {0, 0, 0}, c_tip, uv_seed})

		for q in 0 ..< COLS - 1 {
			a := base_v + 1 + u32(q)
			nature_push_indexed_tri(&m, base_v, a + 1, a, fb_n, true)
			for j in 0 ..< ROWS - 1 {
				nature_push_indexed_tri(&m, a, a + u32(COLS + 1), a + u32(COLS), fb_n, true)
				nature_push_indexed_tri(&m, a, a + 1,             a + u32(COLS + 1), fb_n, true)
				a += u32(COLS)
			}
			nature_push_indexed_tri(&m, a, a + 1, tip_v, fb_n, true)
		}

		// Normalize smooth cupped petal normals safely (+Y outward fallback)
		for vi := int(base_v); vi <= int(tip_v); vi += 1 {
			m.verts[vi].normal = nature_safe_norm(m.verts[vi].normal, fb_n)
		}
	}
	return m
}
