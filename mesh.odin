package tea_merchant

import "core:math"

Mesh_Data :: struct {
	verts:   [dynamic]Vertex3D,
	indices: [dynamic]u32,
}

// Material tag bands encoded in Vertex3D.color.a (matched to shaders/world.hlsl)
MAT_MATTE    :: f32(0.00) // cloth, plaster, skin, grass, tea leaves, moss, foliage
MAT_ROCK     :: f32(0.10) // cliffs, karst peaks, cliff boulders, wet riverbed stone
MAT_MIST     :: f32(0.20) // valley mist ribbons, waterfall mist spray, translucent steam
MAT_COBBLE   :: f32(0.30) // cobblestones, sandstone, bridge stone, stone lanterns, plinths
MAT_WOOD     :: f32(0.40) // timber, bark, counters, carts, fences, racks, piers, sampan hull
MAT_WATER    :: f32(0.50) // river, waterfall cascades, plunge pool, spring pool
MAT_GLAZED   :: f32(0.65) // Yixing glaze accents, porcelain, iron kettle, brass, silk cap, inkstone, lacquer
MAT_ROOF     :: f32(0.72) // scalloped Mid-Qing clay roof tiles
MAT_BAMBOO   :: f32(0.76) // woven bamboo hats, baskets, drying trays, reed mats, sampan canopy, bamboo culms
MAT_EMISSIVE :: f32(1.00) // lanterns, glowing windows, embers, flame chambers, fireflies

// Cutout foliage card species tags encoded in Vertex3D.color.a when drawn via foliage_pipeline
// Synchronized with shaders/world.hlsl & shaders/shadow.hlsl:
//   < 0.38 -> Layer 3 (Grass/Reed) | < 0.62 -> Layer 2 (Bamboo) | < 0.81 -> Layer 0 (Pine)
//   0.81..0.92 -> Layer 1 (Autumn Maple) | >= 0.92 -> Layer 3 (Wildflower/Grass Tuft)
FOL_GRASS      :: f32(0.00) // curved mountain grass blade
FOL_REED       :: f32(0.25) // riverside reed / fern frond
FOL_BAMBOO     :: f32(0.50) // airy lanceolate bamboo leaf fan / camellia tea leaf
FOL_PINE       :: f32(0.75) // feathered Chinese pine needle bough spray
FOL_MAPLE      :: f32(0.86) // autumn crimson/amber maple canopy branch (Layer 1 ONLY)
FOL_WILDFLOWER :: f32(0.96) // blooming mountain wildflower / osmanthus tuft (Layer 3 ONLY)

mesh_destroy :: proc(m: ^Mesh_Data) {
	delete(m.verts)
	delete(m.indices)
}

@(private)
vec3_cross :: proc(a, b: Vec3) -> Vec3 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

@(private)
mesh_dot :: proc(a, b: Vec3) -> f32 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

@(private)
vec3_norm :: proc(v: Vec3) -> Vec3 {
	l := math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
	if l < 1e-6 {
		return {0, 1, 0}
	}
	return v / l
}

@(private)
hash_u32 :: proc(n: u32) -> f32 {
	x := n
	x = (x ~ (x >> 16)) * 0x45d9f3b
	x = (x ~ (x >> 16)) * 0x45d9f3b
	x = x ~ (x >> 16)
	return f32(x & 0xFFFF) / 65535.0
}

@(private)
cubic_bezier :: proc(a, b, c, d: Vec3, t: f32) -> Vec3 {
	s := 1.0 - t
	return a * (s * s * s) + b * (3.0 * s * s * t) + c * (3.0 * s * t * t) + d * (t * t * t)
}

@(private)
quad_bezier :: proc(a, b, c: Vec3, t: f32) -> Vec3 {
	s := 1.0 - t
	return a * (s * s) + b * (2.0 * s * t) + c * (t * t)
}

@(private)
mix_vec4 :: proc(a, b: Vec4, t: f32) -> Vec4 {
	u := clamp(t, f32(0.0), f32(1.0))
	return a + (b - a) * u
}

@(private)
foliage_cell :: proc(x, z: i32) -> f32 {
	return hash_u32(transmute(u32)x * 73856093 ~ transmute(u32)z * 19349663 ~ 0x53A91D47)
}

// Smooth spatial mineral-pigment wash so vegetation forms cohesive Shan-Shui color colonies.
@(private)
foliage_wash_val :: proc(x, z: f32, seed: u32, bias: f32) -> f32 {
	u := x * 0.088
	v := z * 0.088
	ix := i32(math.floor(u))
	iz := i32(math.floor(v))
	a := u - f32(ix)
	b := v - f32(iz)
	a = a * a * (3.0 - 2.0 * a)
	b = b * b * (3.0 - 2.0 * b)
	lo := lerp_f32(foliage_cell(ix, iz), foliage_cell(ix + 1, iz), a)
	hi := lerp_f32(foliage_cell(ix, iz + 1), foliage_cell(ix + 1, iz + 1), a)
	return clamp(lerp_f32(lo, hi, b) + (hash_u32(seed + 811) - 0.5) * 0.24 + bias, f32(0.0), f32(1.0))
}

// =========================================================================
// CORE TRIANGLE, QUAD, UV-CARD & SMOOTH ORGANIC SWEEP PRIMITIVES
// =========================================================================
add_tri :: proc(m: ^Mesh_Data, a, b, c: Vec3, col: Vec4) {
	n := vec3_norm(vec3_cross(b - a, c - a))
	base := u32(len(m.verts))
	append(&m.verts, Vertex3D{a, n, col, {0, 0}}, Vertex3D{b, n, col, {0, 0}}, Vertex3D{c, n, col, {0, 0}})
	append(&m.indices, base, base + 1, base + 2)
}

add_tri_normals :: proc(m: ^Mesh_Data, a, b, c, na, nb, nc: Vec3, col: Vec4) {
	base := u32(len(m.verts))
	append(&m.verts, Vertex3D{a, na, col, {0, 0}}, Vertex3D{b, nb, col, {0, 0}}, Vertex3D{c, nc, col, {0, 0}})
	append(&m.indices, base, base + 1, base + 2)
}

add_quad :: proc(m: ^Mesh_Data, a, b, c, d: Vec3, col: Vec4) {
	n := vec3_norm(vec3_cross(b - a, c - a))
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{a, n, col, {0, 0}},
		Vertex3D{b, n, col, {0, 0}},
		Vertex3D{c, n, col, {0, 0}},
		Vertex3D{d, n, col, {0, 0}},
	)
	append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
}

add_quad_normals :: proc(m: ^Mesh_Data, a, b, c, d, na, nb, nc, nd: Vec3, col: Vec4) {
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{a, na, col, {0, 0}},
		Vertex3D{b, nb, col, {0, 0}},
		Vertex3D{c, nc, col, {0, 0}},
		Vertex3D{d, nd, col, {0, 0}},
	)
	append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
}

add_tri_uv :: proc(
	m: ^Mesh_Data,
	a, b, c, na, nb, nc: Vec3,
	ca, cb, cc: Vec4,
	uva, uvb, uvc: Vec2,
) {
	base := u32(len(m.verts))
	append(&m.verts, Vertex3D{a, na, ca, uva}, Vertex3D{b, nb, cb, uvb}, Vertex3D{c, nc, cc, uvc})
	append(&m.indices, base, base + 1, base + 2)
}

add_quad_uv :: proc(
	m: ^Mesh_Data,
	a, b, c, d: Vec3,
	na, nb, nc, nd: Vec3,
	ca, cb, cc, cd: Vec4,
	uva, uvb, uvc, uvd: Vec2,
) {
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{a, na, ca, uva},
		Vertex3D{b, nb, cb, uvb},
		Vertex3D{c, nc, cc, uvc},
		Vertex3D{d, nd, cd, uvd},
	)
	append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
}

add_uv_quad :: proc(m: ^Mesh_Data, a, b, c, d: Vec3, col: Vec4, uva, uvb, uvc, uvd: Vec2) {
	n := vec3_norm(vec3_cross(b - a, c - a))
	add_quad_uv(m, a, b, c, d, n, n, n, n, col, col, col, col, uva, uvb, uvc, uvd)
}

// Single-segment cutout foliage card with uv = {0..1, 0..1} (root v=0 -> tip v=1).
add_foliage_card :: proc(
	m: ^Mesh_Data,
	p00, p10, p11, p01: Vec3,
	n00, n10, n11, n01: Vec3,
	root_col, tip_col: Vec4,
) {
	add_quad_uv(
		m,
		p00, p10, p11, p01,
		n00, n10, n11, n01,
		root_col, root_col, tip_col, tip_col,
		{0, 0}, {1, 0}, {1, 1}, {0, 1},
	)
}

// Curved 2-segment arched cutout foliage card (6 verts, 4 tris, uv.y = 0 -> 0.5 -> 1.0).
add_foliage_card_bent :: proc(
	m: ^Mesh_Data,
	r0, r1, m0, m1, t0, t1: Vec3,
	nr0, nr1, nm0, nm1, nt0, nt1: Vec3,
	root_col, mid_col, tip_col: Vec4,
) {
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{r0, nr0, root_col, {0.0, 0.0}},
		Vertex3D{r1, nr1, root_col, {1.0, 0.0}},
		Vertex3D{m0, nm0, mid_col,  {0.0, 0.5}},
		Vertex3D{m1, nm1, mid_col,  {1.0, 0.5}},
		Vertex3D{t0, nt0, tip_col,  {0.0, 1.0}},
		Vertex3D{t1, nt1, tip_col,  {1.0, 1.0}},
	)
	append(
		&m.indices,
		base + 0, base + 1, base + 3,
		base + 0, base + 3, base + 2,
		base + 2, base + 3, base + 5,
		base + 2, base + 5, base + 4,
	)
}

@(private)
rot_x :: proc(p: Vec3, pitch: f32) -> Vec3 {
	c := math.cos(pitch)
	s := math.sin(pitch)
	return {p.x, p.y * c - p.z * s, p.y * s + p.z * c}
}

@(private)
rot_y :: proc(p: Vec3, yaw: f32) -> Vec3 {
	c := math.cos(yaw)
	s := math.sin(yaw)
	return {p.x * c + p.z * s, p.y, -p.x * s + p.z * c}
}

@(private)
rot_z :: proc(p: Vec3, roll: f32) -> Vec3 {
	c := math.cos(roll)
	s := math.sin(roll)
	return {p.x * c - p.y * s, p.x * s + p.y * c, p.z}
}

@(private)
rot_euler :: proc(p: Vec3, pitch, yaw, roll: f32) -> Vec3 {
	return rot_y(rot_x(rot_z(p, roll), pitch), yaw)
}

add_box_rot :: proc(m: ^Mesh_Data, center, size: Vec3, pitch, yaw, roll: f32, col: Vec4) {
	hx := size.x * 0.5
	hy := size.y * 0.5
	hz := size.z * 0.5

	corners := [8]Vec3{
		{-hx, -hy, -hz}, {hx, -hy, -hz}, {hx, hy, -hz}, {-hx, hy, -hz},
		{-hx, -hy,  hz}, {hx, -hy,  hz}, {hx, hy,  hz}, {-hx, hy,  hz},
	}
	for i in 0 ..< 8 {
		corners[i] = center + rot_euler(corners[i], pitch, yaw, roll)
	}
	add_quad(m, corners[4], corners[5], corners[6], corners[7], col) // +Z
	add_quad(m, corners[1], corners[0], corners[3], corners[2], col) // -Z
	add_quad(m, corners[5], corners[1], corners[2], corners[6], col) // +X
	add_quad(m, corners[0], corners[4], corners[7], corners[3], col) // -X
	add_quad(m, corners[7], corners[6], corners[2], corners[3], col) // +Y
	add_quad(m, corners[0], corners[1], corners[5], corners[4], col) // -Y
}

add_box :: proc(m: ^Mesh_Data, center, size: Vec3, yaw: f32, col: Vec4) {
	add_box_rot(m, center, size, 0, yaw, 0, col)
}

// Oriented cylinder tapered from radius r_a at point a to radius r_b at point b (shared indexed rings!).
add_cylinder_between :: proc(m: ^Mesh_Data, a, b: Vec3, r_a, r_b: f32, segs: int, col: Vec4, cap_ends := true) {
	axis := b - a
	len_a := math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
	if len_a < 1e-5 || segs < 3 {
		return
	}
	dir := axis / len_a
	up_ref := (abs(dir.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := vec3_norm(vec3_cross(up_ref, dir))
	v := vec3_cross(dir, u)
	slope := (r_a - r_b) / len_a

	start := u32(len(m.verts))
	for i in 0 ..< segs {
		ang := f32(i) / f32(segs) * math.TAU
		rn := u * math.cos(ang) + v * math.sin(ang)
		n := vec3_norm(rn + dir * slope)
		append(&m.verts, Vertex3D{a + rn * r_a, n, col, {0, 0}})
		append(&m.verts, Vertex3D{b + rn * r_b, n, col, {0, 0}})
	}
	for i in 0 ..< segs {
		inext := (i + 1) % segs
		a0 := start + u32(i * 2)
		b0 := a0 + 1
		a1 := start + u32(inext * 2)
		b1 := a1 + 1
		append(&m.indices, a0, a1, b1, a0, b1, b0)
	}
	if cap_ends {
		if r_b > 0.001 {
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{b, dir, col, {0, 0}})
			for i in 0 ..< segs {
				inext := (i + 1) % segs
				append(&m.indices, c_idx, start + u32(i * 2 + 1), start + u32(inext * 2 + 1))
			}
		}
		if r_a > 0.001 {
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{a, -dir, col, {0, 0}})
			for i in 0 ..< segs {
				inext := (i + 1) % segs
				append(&m.indices, c_idx, start + u32(inext * 2), start + u32(i * 2))
			}
		}
	}
}

add_cylinder :: proc(m: ^Mesh_Data, base: Vec3, r_bot, r_top, height: f32, segs: int, col: Vec4) {
	if abs(height) < 1e-6 || segs < 3 {
		return
	}
	slope := (r_bot - r_top) / height
	start := u32(len(m.verts))
	for i in 0 ..< segs {
		ang := f32(i) / f32(segs) * math.TAU
		ca, sa := math.cos(ang), math.sin(ang)
		n := vec3_norm({ca, slope, sa})
		append(&m.verts, Vertex3D{base + Vec3{ca * r_bot, 0, sa * r_bot}, n, col, {0, 0}})
		append(&m.verts, Vertex3D{base + Vec3{ca * r_top, height, sa * r_top}, n, col, {0, 0}})
	}
	for i in 0 ..< segs {
		inext := (i + 1) % segs
		p0 := start + u32(i * 2)
		p3 := p0 + 1
		p1 := start + u32(inext * 2)
		p2 := p1 + 1
		append(&m.indices, p0, p3, p2, p0, p2, p1)
	}
	if r_top > 0.001 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{base + Vec3{0, height, 0}, {0, 1, 0}, col, {0, 0}})
		for i in 0 ..< segs {
			inext := (i + 1) % segs
			append(&m.indices, c_idx, start + u32(inext * 2 + 1), start + u32(i * 2 + 1))
		}
	}
	if r_bot > 0.001 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{base, {0, -1, 0}, col, {0, 0}})
		for i in 0 ..< segs {
			inext := (i + 1) % segs
			append(&m.indices, c_idx, start + u32(i * 2), start + u32(inext * 2))
		}
	}
}

// Smooth-shaded revolved surface from a (radius, y) profile around +Y (shared indexed rings!).
add_lathe :: proc(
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

	ring_stride := u32(segs)
	start := u32(len(m.verts))

	for ri in 0 ..< n_pts {
		r := profile[ri][0]
		y := profile[ri][1]
		prev_i := max(ri - 1, 0)
		next_i := min(ri + 1, n_pts - 1)
		dr := profile[next_i][0] - profile[prev_i][0]
		dy := profile[next_i][1] - profile[prev_i][1]
		l := math.sqrt(dr * dr + dy * dy)
		nr, ny: f32 = 1.0, 0.0
		if l > 1e-5 {
			nr = dy / l
			ny = -dr / l
		}
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			ca, sa := math.cos(a), math.sin(a)
			p := base + Vec3{ca * r, y, sa * r}
			n := vec3_norm({ca * nr, ny, sa * nr})
			append(&m.verts, Vertex3D{p, n, col, {f32(s) / f32(segs), f32(ri) / f32(n_pts - 1)}})
		}
	}

	for ri in 0 ..< n_pts - 1 {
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

	if close_bottom && profile[0][0] > 0.001 {
		r := profile[0][0]
		y := profile[0][1]
		c := base + Vec3{0, y, 0}
		for s in 0 ..< segs {
			a0 := f32(s) / f32(segs) * math.TAU
			a1 := f32(s + 1) / f32(segs) * math.TAU
			p0 := base + Vec3{math.cos(a0) * r, y, math.sin(a0) * r}
			p1 := base + Vec3{math.cos(a1) * r, y, math.sin(a1) * r}
			add_tri_normals(m, c, p0, p1, {0, -1, 0}, {0, -1, 0}, {0, -1, 0}, col)
		}
	}
	if close_top && profile[n_pts - 1][0] > 0.001 {
		r := profile[n_pts - 1][0]
		y := profile[n_pts - 1][1]
		c := base + Vec3{0, y, 0}
		for s in 0 ..< segs {
			a0 := f32(s) / f32(segs) * math.TAU
			a1 := f32(s + 1) / f32(segs) * math.TAU
			p0 := base + Vec3{math.cos(a0) * r, y, math.sin(a0) * r}
			p1 := base + Vec3{math.cos(a1) * r, y, math.sin(a1) * r}
			add_tri_normals(m, c, p1, p0, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}, col)
		}
	}
}

// Smooth elliptical lathed garment with subtle sculpted vertical cloth folds and hem band.
@(private)
add_lathe_elliptical :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	profile: [][2]f32,
	z_aspect, fold_amp: f32,
	segs: int,
	col, hem_col: Vec4,
	hem_rows := 1,
) {
	n_pts := len(profile)
	if n_pts < 2 || segs < 6 {
		return
	}

	eval_pt :: proc(base: Vec3, r, y, a, z_aspect, fold_amp, y_min, y_max: f32) -> Vec3 {
		t := clamp((y - y_min) / max(y_max - y_min, 0.001), f32(0.0), f32(1.0))
		fold := fold_amp * (1.0 - smoothstep(0.05, 0.72, t)) * (math.sin(a * 7.0 + y * 1.8) + 0.35 * math.sin(a * 11.0 - 0.5))
		rad := r + fold
		return base + Vec3{math.cos(a) * rad, y, math.sin(a) * rad * z_aspect}
	}

	y_min := profile[0][1]
	y_max := profile[n_pts - 1][1]
	grid := make([]Vec3, n_pts * segs, context.temp_allocator)
	for ri in 0 ..< n_pts {
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			grid[ri * segs + s] = eval_pt(base, profile[ri][0], profile[ri][1], a, z_aspect, fold_amp, y_min, y_max)
		}
	}

	start := u32(len(m.verts))
	for ri in 0 ..< n_pts {
		c := (ri < hem_rows) ? hem_col : col
		r_prev := max(ri - 1, 0)
		r_next := min(ri + 1, n_pts - 1)
		for s in 0 ..< segs {
			s_prev := (s + segs - 1) % segs
			s_next := (s + 1) % segs
			dp_a := grid[ri * segs + s_next] - grid[ri * segs + s_prev]
			dp_y := grid[r_next * segs + s] - grid[r_prev * segs + s]
			n := vec3_norm(vec3_cross(dp_y, dp_a))
			// Ensure outward normal
			out_ref := grid[ri * segs + s] - (base + Vec3{0, profile[ri][1], 0})
			if mesh_dot(n, out_ref) < 0 {
				n = -n
			}
			append(&m.verts, Vertex3D{grid[ri * segs + s], n, c, {0, 0}})
		}
	}

	stride := u32(segs)
	for ri in 0 ..< n_pts - 1 {
		row0 := start + u32(ri) * stride
		row1 := start + u32(ri + 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a := row0 + u32(s)
			b := row0 + u32(sn)
			c := row1 + u32(sn)
			d := row1 + u32(s)
			append(&m.indices, a, d, c, a, c, b)
		}
	}
}

// Smooth swept tube along a 3D polyline using twist-free parallel-transport framing (shared indexed rings!).
add_tube_path :: proc(m: ^Mesh_Data, pts: []Vec3, radii: []f32, segs: int, col: Vec4, cap_ends := true) {
	n := len(pts)
	if n < 2 || len(radii) < n || segs < 3 {
		return
	}

	closed := false
	if !cap_ends && n >= 3 && abs(radii[n - 1] - radii[0]) < 1e-5 {
		d_end := pts[n - 1] - pts[0]
		if mesh_dot(d_end, d_end) < 1e-10 {
			closed = true
		}
	}

	ring_count := closed ? (n - 1) : n
	d0 := closed ? (pts[1] - pts[ring_count - 1]) : (pts[1] - pts[0])
	t0 := (mesh_dot(d0, d0) > 1e-12) ? vec3_norm(d0) : vec3_norm(pts[1] - pts[0])
	up_ref := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := vec3_norm(vec3_cross(up_ref, t0))
	v := vec3_cross(t0, u)

	transport_u :: proc(u, prev_t, t: Vec3) -> Vec3 {
		c := mesh_dot(prev_t, t)
		if c > -0.999 {
			return vec3_norm(u - (mesh_dot(u, t) / (1.0 + c)) * (prev_t + t))
		}
		u_proj := u - t * mesh_dot(u, t)
		if mesh_dot(u_proj, u_proj) < 1e-6 {
			ref := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
			return vec3_norm(vec3_cross(ref, t))
		}
		return vec3_norm(u_proj)
	}

	start := u32(len(m.verts))
	prev_t := t0

	if closed {
		ts := make([]Vec3, ring_count, context.temp_allocator)
		us := make([]Vec3, ring_count, context.temp_allocator)
		vs := make([]Vec3, ring_count, context.temp_allocator)
		slopes := make([]f32, ring_count, context.temp_allocator)
		for i in 0 ..< ring_count {
			lo := (i + ring_count - 1) % ring_count
			hi := (i + 1) % ring_count
			delta := pts[hi] - pts[lo]
			dlen := math.sqrt(mesh_dot(delta, delta))
			t := (dlen > 1e-6) ? (delta / dlen) : prev_t
			if i > 0 {
				u = transport_u(u, prev_t, t)
				v = vec3_cross(t, u)
			}
			ts[i] = t
			us[i] = u
			vs[i] = v
			slopes[i] = (radii[lo] - radii[hi]) / max(dlen, 1e-6)
			prev_t = t
		}
		// Remove any non-planar holonomy twist across the closed loop so the final strip joins seamlessly.
		u_end := transport_u(us[ring_count - 1], ts[ring_count - 1], ts[0])
		twist_err := math.atan2(mesh_dot(u_end, vs[0]), mesh_dot(u_end, us[0]))
		for i in 0 ..< ring_count {
			ang_off := -twist_err * (f32(i) / f32(ring_count))
			cu, su := math.cos(ang_off), math.sin(ang_off)
			ui := us[i] * cu + vs[i] * su
			vi := vs[i] * cu - us[i] * su
			ti := ts[i]
			sl := slopes[i]
			for s in 0 ..< segs {
				a := f32(s) / f32(segs) * math.TAU
				rn := ui * math.cos(a) + vi * math.sin(a)
				nrm := vec3_norm(rn + ti * sl)
				append(&m.verts, Vertex3D{pts[i] + rn * radii[i], nrm, col, {0, 0}})
			}
		}

		stride := u32(segs)
		for i in 0 ..< ring_count {
			r0 := start + u32(i) * stride
			r1 := start + u32((i + 1) % ring_count) * stride
			for s in 0 ..< segs {
				sn := (s + 1) % segs
				append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
			}
		}
		return
	}

	for i in 0 ..< n {
		lo := max(i - 1, 0)
		hi := min(i + 1, n - 1)
		delta := pts[hi] - pts[lo]
		dlen := math.sqrt(mesh_dot(delta, delta))
		t: Vec3
		if i == 0 {
			t = t0
		} else if dlen > 1e-6 {
			t = delta / dlen
		} else {
			t = prev_t
		}
		if i > 0 {
			u = transport_u(u, prev_t, t)
			v = vec3_cross(t, u)
		}
		slope := (radii[lo] - radii[hi]) / max(dlen, 1e-6)
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			rn := u * math.cos(a) + v * math.sin(a)
			nrm := vec3_norm(rn + t * slope)
			append(&m.verts, Vertex3D{pts[i] + rn * radii[i], nrm, col, {0, 0}})
		}
		prev_t = t
	}

	stride := u32(segs)
	for i in 0 ..< n - 1 {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}

	if cap_ends && radii[0] > 0.001 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[0], -t0, col, {0, 0}})
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, start + u32(sn), start + u32(s))
		}
	}
	if cap_ends && radii[n - 1] > 0.001 {
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{pts[n - 1], prev_t, col, {0, 0}})
		last_r := start + u32(n - 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, last_r + u32(s), last_r + u32(sn))
		}
	}
}

// Smooth elliptical swept tube with parallel transport, optional cloth drape folds & smooth normals.
// Each Vec4 holds (x, y, z, radius).
@(private)
add_smooth_sweep :: proc(
	m: ^Mesh_Data,
	pts: []Vec4,
	aspect, fold_amp: f32,
	segs: int,
	col: Vec4,
	cap_start := false,
	cap_end := false,
) {
	n := len(pts)
	if n < 2 || segs < 4 {
		return
	}
	p0 := Vec3{pts[0].x, pts[0].y, pts[0].z}
	p1 := Vec3{pts[1].x, pts[1].y, pts[1].z}
	t := vec3_norm(p1 - p0)
	up_ref := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := vec3_norm(vec3_cross(up_ref, t))
	v := vec3_cross(t, u)

	start := u32(len(m.verts))
	for i in 0 ..< n {
		pi := Vec3{pts[i].x, pts[i].y, pts[i].z}
		ri := pts[i].w
		if i > 0 {
			pa := Vec3{pts[max(0, i - 1)].x, pts[max(0, i - 1)].y, pts[max(0, i - 1)].z}
			pb := Vec3{pts[min(n - 1, i + 1)].x, pts[min(n - 1, i + 1)].y, pts[min(n - 1, i + 1)].z}
			t = vec3_norm(pb - pa)
			u_proj := u - t * mesh_dot(u, t)
			if mesh_dot(u_proj, u_proj) < 1e-6 {
				ref := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				u = vec3_norm(vec3_cross(ref, t))
			} else {
				u = vec3_norm(u_proj)
			}
			v = vec3_cross(t, u)
		}
		for s in 0 ..< segs {
			ang := math.TAU * f32(s) / f32(segs)
			ca, sa := math.cos(ang), math.sin(ang)
			rf := ri * (1.0 + fold_amp * math.cos(6.0 * ang + 0.25 * f32(i)))
			pos := pi + u * (rf * ca) + v * (rf * aspect * sa)
			nrm := vec3_norm(u * ca + v * (sa / max(aspect, 0.2)))
			append(&m.verts, Vertex3D{pos, nrm, col, {0, 0}})
		}
	}

	stride := u32(segs)
	for i in 0 ..< n - 1 {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a := r0 + u32(s)
			b := r0 + u32(sn)
			c := r1 + u32(sn)
			d := r1 + u32(s)
			append(&m.indices, a, b, c, a, c, d)
		}
	}

	if cap_start && pts[0].w > 0.001 {
		c_pos := Vec3{pts[0].x, pts[0].y, pts[0].z}
		cn := vec3_norm(p0 - p1)
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_pos, cn, col, {0, 0}})
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, start + u32(sn), start + u32(s))
		}
	}
	if cap_end && pts[n - 1].w > 0.001 {
		c_pos := Vec3{pts[n - 1].x, pts[n - 1].y, pts[n - 1].z}
		pa := Vec3{pts[n - 2].x, pts[n - 2].y, pts[n - 2].z}
		cn := vec3_norm(c_pos - pa)
		c_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{c_pos, cn, col, {0, 0}})
		last_row := start + u32(n - 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, c_idx, last_row + u32(s), last_row + u32(sn))
		}
	}
}

add_cone :: proc(m: ^Mesh_Data, base: Vec3, radius, height: f32, segs: int, col: Vec4) {
	if segs < 3 { return }
	apex := base + Vec3{0, height, 0}
	slope := radius / max(height, 1e-4)
	apex_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{apex, {0, 1, 0}, col, {0, 0}})
	bot_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{base, {0, -1, 0}, col, {0, 0}})
	ring_start := u32(len(m.verts))
	for i in 0 ..< segs {
		a := f32(i) / f32(segs) * math.TAU
		ca, sa := math.cos(a), math.sin(a)
		p := base + Vec3{ca * radius, 0, sa * radius}
		n := vec3_norm({ca, slope, sa})
		append(&m.verts, Vertex3D{p, n, col, {0, 0}})
	}
	for i in 0 ..< segs {
		inext := (i + 1) % segs
		p0 := ring_start + u32(i)
		p1 := ring_start + u32(inext)
		append(&m.indices, p0, apex_idx, p1, bot_idx, p0, p1)
	}
}

add_sphere :: proc(m: ^Mesh_Data, center: Vec3, radius: f32, rings, segs: int, col: Vec4) {
	if rings < 2 || segs < 3 { return }
	start := u32(len(m.verts))
	for r in 0 ..= rings {
		phi := -math.PI * 0.5 + math.PI * f32(r) / f32(rings)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< segs {
			t := math.TAU * f32(s) / f32(segs)
			n := Vec3{math.cos(t) * cy, sy, math.sin(t) * cy}
			append(&m.verts, Vertex3D{center + n * radius, n, col, {0, 0}})
		}
	}
	st := u32(segs)
	for r in 0 ..< rings {
		r0 := start + u32(r) * st
		r1 := start + u32(r + 1) * st
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
		}
	}
}

@(private)
add_ellipsoid :: proc(m: ^Mesh_Data, center, radii: Vec3, yaw: f32, rings, segs: int, col: Vec4) {
	if rings < 2 || segs < 3 { return }
	start := u32(len(m.verts))
	for r in 0 ..= rings {
		phi := -math.PI * 0.5 + math.PI * f32(r) / f32(rings)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< segs {
			t := math.TAU * f32(s) / f32(segs)
			l := Vec3{math.cos(t) * cy, sy, math.sin(t) * cy}
			p := center + rot_y(l * radii, yaw)
			n := vec3_norm(rot_y({l.x / radii.x, l.y / radii.y, l.z / radii.z}, yaw))
			append(&m.verts, Vertex3D{p, n, col, {0, 0}})
		}
	}
	st := u32(segs)
	for r in 0 ..< rings {
		r0 := start + u32(r) * st
		r1 := start + u32(r + 1) * st
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, r0 + u32(s), r1 + u32(s), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r0 + u32(sn))
		}
	}
}

// =========================================================================
// SHARED CHISELED / FACETED & PROP PRIMITIVES
// =========================================================================
// Heroic octagonal cross-section (CCW from outside on +Z -> +X so cross(b-a, d-a) points outward).
@(private)
HERO_OCT := [8][2]f32{
	{-0.52,  1.00}, { 0.52,  1.00},
	{ 1.00,  0.46}, { 1.00, -0.46},
	{ 0.52, -1.00}, {-0.52, -1.00},
	{-1.00, -0.46}, {-1.00,  0.46},
}

// Degenerate-safe flat-shaded sculptural triangle (guarantees unit normal, zero NaN).
@(private)
add_chiseled_tri :: proc(m: ^Mesh_Data, a, b, c: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a)
	if mesh_dot(raw, raw) < 1e-12 {
		return
	}
	n := vec3_norm(raw)
	base := u32(len(m.verts))
	append(&m.verts, Vertex3D{a, n, col, {0, 0}}, Vertex3D{b, n, col, {0, 0}}, Vertex3D{c, n, col, {0, 0}})
	append(&m.indices, base, base + 1, base + 2)
}

// Degenerate-safe flat-shaded sculptural quad (single crisp planar normal for both triangles).
@(private)
add_chiseled_quad :: proc(m: ^Mesh_Data, a, b, c, d: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a) + vec3_cross(c - a, d - a)
	if mesh_dot(raw, raw) < 1e-12 {
		return
	}
	n := vec3_norm(raw)
	base := u32(len(m.verts))
	append(
		&m.verts,
		Vertex3D{a, n, col, {0, 0}},
		Vertex3D{b, n, col, {0, 0}},
		Vertex3D{c, n, col, {0, 0}},
		Vertex3D{d, n, col, {0, 0}},
	)
	append(&m.indices, base, base + 1, base + 2, base, base + 2, base + 3)
}

// Flat-faceted tapered octagonal/polygonal sculptural loft.
// Each row specifies {y, rx, rz, z_off}, ascending in y.
@(private)
add_faceted_loft :: proc(
	m: ^Mesh_Data,
	origin: Vec3,
	rows: [][4]f32,
	col: Vec4,
	cap_bot := true,
	cap_top := true,
	yaw := f32(0.0),
) {
	n_rows := len(rows)
	if n_rows < 2 {
		return
	}
	prev: [8]Vec3
	curr: [8]Vec3
	for r in 0 ..< n_rows {
		row := rows[r]
		for i in 0 ..< 8 {
			q := Vec3{HERO_OCT[i][0] * row[1], row[0], HERO_OCT[i][1] * row[2] + row[3]}
			if yaw != 0 {
				q = rot_y(q, yaw)
			}
			curr[i] = origin + q
		}
		if r > 0 {
			for i in 0 ..< 8 {
				j := (i + 1) % 8
				add_chiseled_quad(m, prev[i], prev[j], curr[j], curr[i], col)
			}
		}
		if r == 0 && cap_bot {
			c_loc := Vec3{0, row[0], row[3]}
			if yaw != 0 {
				c_loc = rot_y(c_loc, yaw)
			}
			c_bot := origin + c_loc
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{c_bot, {0, -1, 0}, col, {0, 0}})
			for i in 0 ..< 8 {
				append(&m.verts, Vertex3D{curr[i], {0, -1, 0}, col, {0, 0}})
			}
			for i in 0 ..< 8 {
				j := (i + 1) % 8
				append(&m.indices, c_idx, c_idx + 1 + u32(j), c_idx + 1 + u32(i))
			}
		}
		if r == n_rows - 1 && cap_top {
			c_loc := Vec3{0, row[0], row[3]}
			if yaw != 0 {
				c_loc = rot_y(c_loc, yaw)
			}
			c_top := origin + c_loc
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{c_top, {0, 1, 0}, col, {0, 0}})
			for i in 0 ..< 8 {
				append(&m.verts, Vertex3D{curr[i], {0, 1, 0}, col, {0, 0}})
			}
			for i in 0 ..< 8 {
				j := (i + 1) % 8
				append(&m.indices, c_idx, c_idx + 1 + u32(i), c_idx + 1 + u32(j))
			}
		}
		prev = curr
	}
}

// Flat-faceted tapered cylinder between points a and b (crisp hand-carved planes, zero rubber-hose shading!).
@(private)
add_faceted_cylinder_between :: proc(
	m: ^Mesh_Data,
	a, b: Vec3,
	r_a, r_b: f32,
	segs: int,
	col: Vec4,
	cap_ends := true,
) {
	axis := b - a
	len_a := math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
	if len_a < 1e-5 || segs < 3 {
		return
	}
	dir := axis / len_a
	up_ref := (abs(dir.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := vec3_norm(vec3_cross(up_ref, dir))
	v := vec3_cross(dir, u)

	for i in 0 ..< segs {
		a0_ang := f32(i) / f32(segs) * math.TAU
		a1_ang := f32((i + 1) % segs) / f32(segs) * math.TAU
		d0 := u * math.cos(a0_ang) + v * math.sin(a0_ang)
		d1 := u * math.cos(a1_ang) + v * math.sin(a1_ang)
		p0 := a + d0 * r_a
		p1 := a + d1 * r_a
		q1 := b + d1 * r_b
		q0 := b + d0 * r_b
		add_chiseled_quad(m, p0, p1, q1, q0, col)
	}
	if cap_ends {
		if r_b > 0.001 {
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{b, dir, col, {0, 0}})
			for i in 0 ..< segs {
				ang := f32(i) / f32(segs) * math.TAU
				d0 := u * math.cos(ang) + v * math.sin(ang)
				append(&m.verts, Vertex3D{b + d0 * r_b, dir, col, {0, 0}})
			}
			for i in 0 ..< segs {
				inext := (i + 1) % segs
				append(&m.indices, c_idx, c_idx + 1 + u32(i), c_idx + 1 + u32(inext))
			}
		}
		if r_a > 0.001 {
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{a, -dir, col, {0, 0}})
			for i in 0 ..< segs {
				ang := f32(i) / f32(segs) * math.TAU
				d0 := u * math.cos(ang) + v * math.sin(ang)
				append(&m.verts, Vertex3D{a + d0 * r_a, -dir, col, {0, 0}})
			}
			for i in 0 ..< segs {
				inext := (i + 1) % segs
				append(&m.indices, c_idx, c_idx + 1 + u32(inext), c_idx + 1 + u32(i))
			}
		}
	}
}

// Flat-faceted vertical cylinder (base at y = base.y, extending +height).
@(private)
add_faceted_cylinder :: proc(m: ^Mesh_Data, base: Vec3, r_bot, r_top, height: f32, segs: int, col: Vec4, cap_ends := true) {
	add_faceted_cylinder_between(m, base, base + Vec3{0, height, 0}, r_bot, r_top, segs, col, cap_ends)
}

// Chiseled planar Ashen / RuneScape: Dragonwilds head & face (7.2-head heroic proportion, ~0.25m tall).
// ZERO cartoon black dot eyes or bowling-ball spheres! Strong projecting brow ridge casts real 3D shadow
// over warm umber/terracotta recessed orbital planes, with crisp angular nose bridge & underside shadow,
// cheekbone facets, tapered chin, sculpted ears, strong tapered neck & carved-wood facial hair!


// =========================================================================
// SHARED ARCHITECTURAL & LANDSCAPE SCULPTING HELPERS
// =========================================================================

// Artisanal fluted 12-rib crimson-amber silk lantern with carved dark cedar collars,
// brass crown cap & hanging hook, incandescent equatorial belly -> vermilion pole glow gradient,
// dark vertical rib seams & delicate hanging crimson silk tassel (zero flat yellow balls!).
@(private)
add_hanging_lantern :: proc(
	m: ^Mesh_Data,
	hook_top: Vec3,
	cord_len, r, yaw: f32,
	dark_wood, brass, lantern_em, cinnabar: Vec4,
	tabletop := false,
) {
	_ = lantern_em
	cedar := Vec4{min(dark_wood.x * 0.68, 0.16), min(dark_wood.y * 0.62, 0.09), min(dark_wood.z * 0.58, 0.06), MAT_WOOD}
	silk_tassel := Vec4{0.64, 0.10, 0.06, MAT_MATTE}

	// Brass mounting ring & taut suspension rod overlapping hook_top by +0.01m (zero gap)
	if cord_len > 0.01 {
		add_cylinder(m, hook_top + Vec3{0, -cord_len - 0.008, 0}, r * 0.075, r * 0.075, cord_len + 0.018, 6, brass)
	}
	cap_top_y := hook_top.y - cord_len
	h := r * 1.12
	body_cy := cap_top_y - h - r * 0.10

	// Brass crown hanging eye, domed crown cap & stepped dark cedar top collar
	add_sphere(m, {hook_top.x, cap_top_y + r * 0.04, hook_top.z}, r * 0.12, 4, 7, brass)
	add_cylinder(m, {hook_top.x, cap_top_y - r * 0.08, hook_top.z}, r * 0.44, r * 0.22, r * 0.11, 12, brass)
	add_cylinder(m, {hook_top.x, cap_top_y - r * 0.20, hook_top.z}, r * 0.56, r * 0.50, r * 0.13, 12, cedar)
	add_cylinder(m, {hook_top.x, cap_top_y - r * 0.22, hook_top.z}, r * 0.58, r * 0.58, r * 0.032, 12, brass)

	// Fluted 12-rib ellipsoid silk body (24 angular samples = 12 pillowed gores + 12 recessed rib seams)
	N_ANG  :: 24
	N_RING :: 8
	base_v := u32(len(m.verts))
	pole_col  := Vec3{0.88, 0.26, 0.10} // Rich vermilion-cinnabar silk at upper & lower poles
	belly_col := Vec3{1.00, 0.72, 0.24} // Incandescent warm amber-gold glowing equatorial flame belly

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
			flute: f32 = is_rib ? 0.915 : 1.035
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

	// Carved dark cedar bottom collar, brass rim ring, tassel bead & flowing crimson silk tassel
	bot_y := body_cy - h
	add_cylinder(m, {hook_top.x, bot_y - r * 0.02, hook_top.z}, r * 0.58, r * 0.58, r * 0.032, 12, brass)
	add_cylinder(m, {hook_top.x, bot_y - r * 0.14, hook_top.z}, r * 0.48, r * 0.55, r * 0.13, 12, cedar)
	if !tabletop {
		add_cylinder(m, {hook_top.x, bot_y - r * 0.28, hook_top.z}, r * 0.12, r * 0.22, r * 0.15, 10, brass)
		add_sphere(m, {hook_top.x, bot_y - r * 0.33, hook_top.z}, r * 0.11, 4, 7, cinnabar)
		add_cylinder(m, {hook_top.x, bot_y - r * 0.94, hook_top.z}, r * 0.16, r * 0.08, r * 0.60, 8, silk_tassel)
		add_cylinder(m, {hook_top.x, bot_y - r * 1.12, hook_top.z}, r * 0.04, r * 0.12, r * 0.20, 6, cinnabar)
	}
}

// True upright spoked wooden wheel with iron rim & hub (axle along local X or Z axis)
@(private)
add_spoked_wheel :: proc(
	m: ^Mesh_Data,
	center: Vec3,
	radius, rim_w: f32,
	axle_along_z: bool,
	wood, dark_w, iron: Vec4,
) {
	segs :: 16
	spokes :: 10
	half_w := rim_w * 0.5
	rim_r := radius * 0.90
	rim_th := radius * 0.12

	wheel_pt :: proc(c: Vec3, a, rad, ax_off: f32, along_z: bool) -> Vec3 {
		if along_z {
			return c + Vec3{math.cos(a) * rad, math.sin(a) * rad, ax_off}
		}
		return c + Vec3{ax_off, math.sin(a) * rad, math.cos(a) * rad}
	}

	add_cylinder_between(
		m,
		wheel_pt(center, 0, 0, -half_w * 1.25, axle_along_z),
		wheel_pt(center, 0, 0,  half_w * 1.25, axle_along_z),
		radius * 0.18, radius * 0.18, 10, dark_w,
	)
	add_cylinder_between(
		m,
		wheel_pt(center, 0, 0, -half_w * 1.40, axle_along_z),
		wheel_pt(center, 0, 0,  half_w * 1.40, axle_along_z),
		radius * 0.085, radius * 0.085, 8, iron,
	)

	for i in 0 ..< segs {
		a0 := f32(i) / f32(segs) * math.TAU
		a1 := f32(i + 1) / f32(segs) * math.TAU
		p0 := wheel_pt(center, a0, rim_r, 0, axle_along_z)
		p1 := wheel_pt(center, a1, rim_r, 0, axle_along_z)
		add_cylinder_between(m, p0, p1, rim_th * 0.72, rim_th * 0.72, 6, wood)

		t0 := wheel_pt(center, a0, radius - rim_th * 0.16, 0, axle_along_z)
		t1 := wheel_pt(center, a1, radius - rim_th * 0.16, 0, axle_along_z)
		add_cylinder_between(m, t0, t1, rim_th * 0.34, rim_th * 0.34, 5, iron)
	}

	for si in 0 ..< spokes {
		sa := f32(si) / f32(spokes) * math.TAU
		sp0 := wheel_pt(center, sa, radius * 0.14, 0, axle_along_z)
		sp1 := wheel_pt(center, sa, rim_r - rim_th * 0.1, 0, axle_along_z)
		add_cylinder_between(m, sp0, sp1, rim_th * 0.32, rim_th * 0.24, 5, dark_w)
	}
}


// =========================================================================
// SHARED LIMIT-PUSHING PROCEDURAL SCULPTING HELPERS (M0 -> M1/M2/M3/M4)
// =========================================================================

// Uniform cubic Catmull-Rom spline interpolation between p1 (t=0) and p2 (t=1).
mesh_catmull_rom :: proc(p0, p1, p2, p3: Vec3, t: f32) -> Vec3 {
	u := clamp(t, f32(0.0), f32(1.0))
	u2 := u * u
	u3 := u2 * u
	return (p1 * 2.0 +
		(p2 - p0) * u +
		(p0 * 2.0 - p1 * 5.0 + p2 * 4.0 - p3) * u2 +
		(-p0 + p1 * 3.0 - p2 * 3.0 + p3) * u3) * 0.5
}

// Chamfered architectural & furniture box catching crisp sunlight & ink-edge outlines.
// Preserves exact `size` bounding envelope and `col.w` material tag (96 verts, 44 tris).
add_beveled_box :: proc(m: ^Mesh_Data, center, size: Vec3, yaw: f32, bevel: f32, col: Vec4) {
	h := size * 0.5
	s := min(h.x, min(h.y, h.z))
	if s <= 1e-5 {
		return
	}
	r := clamp(bevel, f32(0.0), 0.45 * s)
	if r < 1e-5 {
		add_box(m, center, size, yaw, col)
		return
	}
	q := h - Vec3{r, r, r}

	verts: [8][3]Vec3
	for oct in 0 ..< 8 {
		sx := (oct & 1) != 0 ? f32(1.0) : f32(-1.0)
		sy := (oct & 2) != 0 ? f32(1.0) : f32(-1.0)
		sz := (oct & 4) != 0 ? f32(1.0) : f32(-1.0)
		base_p := Vec3{sx * q.x, sy * q.y, sz * q.z}
		verts[oct][0] = center + rot_y(base_p + Vec3{sx * r, 0, 0}, yaw)
		verts[oct][1] = center + rot_y(base_p + Vec3{0, sy * r, 0}, yaw)
		verts[oct][2] = center + rot_y(base_p + Vec3{0, 0, sz * r}, yaw)
	}

	oct_idx :: proc(sx, sy, sz: int) -> int {
		return (sx > 0 ? 1 : 0) | (sy > 0 ? 2 : 0) | (sz > 0 ? 4 : 0)
	}
	emit_oriented_quad :: proc(m: ^Mesh_Data, a, b, c, d, n: Vec3, col: Vec4) {
		cr := vec3_cross(b - a, c - a)
		if mesh_dot(cr, cr) < 1e-16 {
			return
		}
		if mesh_dot(cr, n) >= 0 {
			add_quad_normals(m, a, b, c, d, n, n, n, n, col)
		} else {
			add_quad_normals(m, a, d, c, b, n, n, n, n, col)
		}
	}
	emit_oriented_tri :: proc(m: ^Mesh_Data, a, b, c, n: Vec3, col: Vec4) {
		cr := vec3_cross(b - a, c - a)
		if mesh_dot(cr, cr) == 0 {
			return
		}
		if mesh_dot(cr, n) >= 0 {
			add_tri_normals(m, a, b, c, n, n, n, col)
		} else {
			add_tri_normals(m, a, c, b, n, n, n, col)
		}
	}

	edge_col := Vec4{min(col.x * 1.055, f32(1.0)), min(col.y * 1.055, f32(1.0)), min(col.z * 1.055, f32(1.0)), col.w}
	corn_col := Vec4{min(col.x * 1.075, f32(1.0)), min(col.y * 1.075, f32(1.0)), min(col.z * 1.075, f32(1.0)), col.w}

	// 6 planar main faces
	axes := [3]Vec3{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}
	cycle := [4][2]int{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
	for axis in 0 ..< 3 {
		ax_j := (axis + 1) % 3
		ax_k := (axis + 2) % 3
		for sign_i in ([2]int{-1, 1}) {
			p4: [4]Vec3
			for ci in 0 ..< 4 {
				s3: [3]int
				s3[axis] = sign_i
				s3[ax_j] = cycle[ci][0]
				s3[ax_k] = cycle[ci][1]
				p4[ci] = verts[oct_idx(s3[0], s3[1], s3[2])][axis]
			}
			n := rot_y(axes[axis] * f32(sign_i), yaw)
			emit_oriented_quad(m, p4[0], p4[1], p4[2], p4[3], n, col)
		}
	}

	// 12 chamfered 45-degree edge strips
	inv_sqrt2 :: f32(0.70710678)
	for ax_i in 0 ..< 3 {
		for ax_j in ax_i + 1 ..< 3 {
			ax_k := 3 - ax_i - ax_j
			for si in ([2]int{-1, 1}) {
				for sj in ([2]int{-1, 1}) {
					s_lo, s_hi: [3]int
					s_lo[ax_i] = si; s_lo[ax_j] = sj; s_lo[ax_k] = -1
					s_hi[ax_i] = si; s_hi[ax_j] = sj; s_hi[ax_k] =  1
					o_lo := oct_idx(s_lo[0], s_lo[1], s_lo[2])
					o_hi := oct_idx(s_hi[0], s_hi[1], s_hi[2])
					n := rot_y((axes[ax_i] * f32(si) + axes[ax_j] * f32(sj)) * inv_sqrt2, yaw)
					emit_oriented_quad(m, verts[o_lo][ax_i], verts[o_lo][ax_j], verts[o_hi][ax_j], verts[o_hi][ax_i], n, edge_col)
				}
			}
		}
	}

	// 8 corner bevel triangles
	inv_sqrt3 :: f32(0.57735027)
	for oct in 0 ..< 8 {
		sx := (oct & 1) != 0 ? f32(1.0) : f32(-1.0)
		sy := (oct & 2) != 0 ? f32(1.0) : f32(-1.0)
		sz := (oct & 4) != 0 ? f32(1.0) : f32(-1.0)
		n := rot_y(Vec3{sx, sy, sz} * inv_sqrt3, yaw)
		emit_oriented_tri(m, verts[oct][0], verts[oct][1], verts[oct][2], n, corn_col)
	}
}

// Fluted & twisted sculptural loft for gnarled bark trunks, carved columns, and fluted ceramic jars.
// Each entry in `rings` specifies {x_off, y, z_off, radius} relative to `base` (ascending in y).
// Preserves col_bot.w material tag cleanly across the entire loft (never interpolates MAT_* tags).
add_fluted_loft :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	rings: [][4]f32,
	segs: int,
	flutes: int,
	flute_amp: f32,
	twist: f32,
	col_bot, col_top: Vec4,
	cap_bot := true,
	cap_top := true,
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
		for j in 0 ..< segs {
			theta := math.TAU * f32(j) / f32(segs)
			g := flutes > 0 ? math.cos(f32(flutes) * (theta - twist * t)) : f32(0.0)
			rho := rad * (1.0 + amp * g)
			idx := r * segs + j
			grid_pos[idx] = c + Vec3{rho * math.cos(theta), 0, rho * math.sin(theta)}
			sh := flutes > 0 ? (1.0 + 0.14 * clamp(amp * 3.0, f32(-0.5), f32(0.5)) * g) : f32(1.0)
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

	if cap_bot {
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

	if cap_top {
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

// Beveled dressed limestone ashlar block with stepped octagonal chamfers, organic height-graded shading,
// and optional separate mossy MAT_MATTE top cap (zero material-tag interpolation across faces).
add_chiseled_stone_block :: proc(m: ^Mesh_Data, center, size: Vec3, yaw: f32, col: Vec4, moss_top := false) {
	a := size.x * 0.5
	b_h := size.y * 0.5
	c := size.z * 0.5
	s := min(a, min(b_h, c))
	if s < 1e-4 {
		return
	}

	sx_i := u32(abs(i32(center.x * 137.0)))
	sy_i := u32(abs(i32(center.y * 193.0)))
	sz_i := u32(abs(i32(center.z * 251.0)))
	seed := sx_i * 73856093 ~ sy_i * 19349663 ~ sz_i * 83492791 + 17301

	bev := s * (0.09 + 0.025 * hash_u32(seed + 1))
	taper := s * (0.018 + 0.012 * hash_u32(seed + 2))
	k := min(bev * 1.45, min(a, c) * 0.36)

	prof := [6][2]f32{
		{-b_h,              1.00 * bev},
		{-b_h + 0.34 * bev, 0.36 * bev},
		{-b_h + 1.00 * bev, 0.00},
		{ b_h - 1.10 * bev, taper},
		{ b_h - 0.34 * bev, taper + 0.36 * bev},
		{ b_h,              taper + 1.05 * bev},
	}
	gains := [6]f32{0.76, 0.87, 0.96, 1.00, 1.07, 1.03}
	tone := 0.96 + 0.08 * hash_u32(seed + 3)

	rings: [6][8]Vec3
	for r in 0 ..< 6 {
		y := prof[r][0]
		ins := prof[r][1]
		rx := max(a - ins, f32(0.002))
		rz := max(c - ins, f32(0.002))
		rk := min(k, min(rx, rz) * 0.72)
		local8 := [8]Vec3{
			{-rx + rk, y, -rz},
			{ rx - rk, y, -rz},
			{ rx,      y, -rz + rk},
			{ rx,      y,  rz - rk},
			{ rx - rk, y,  rz},
			{-rx + rk, y,  rz},
			{-rx,      y,  rz - rk},
			{-rx,      y, -rz + rk},
		}
		for i in 0 ..< 8 {
			rings[r][i] = center + rot_y(local8[i], yaw)
		}
	}

	// 5 chiseled side bands x 8 facets
	for r in 0 ..< 5 {
		g := (gains[r] + gains[r + 1]) * 0.5 * tone
		band_col := Vec4{
			clamp(col.x * g, f32(0.0), f32(1.0)),
			clamp(col.y * g, f32(0.0), f32(1.0)),
			clamp(col.z * g, f32(0.0), f32(1.0)),
			col.w,
		}
		for i in 0 ..< 8 {
			q := (i + 1) % 8
			add_chiseled_quad(m, rings[r][i], rings[r + 1][i], rings[r + 1][q], rings[r][q], band_col)
		}
	}

	// Bottom stone cap (-Y)
	bot_col := Vec4{
		clamp(col.x * gains[0] * tone, f32(0.0), f32(1.0)),
		clamp(col.y * gains[0] * tone, f32(0.0), f32(1.0)),
		clamp(col.z * gains[0] * tone, f32(0.0), f32(1.0)),
		col.w,
	}
	bc_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0, -b_h, 0}, {0, -1, 0}, bot_col, {0.5, 0.5}})
	b_rim := u32(len(m.verts))
	for i in 0 ..< 8 {
		append(&m.verts, Vertex3D{rings[0][i], {0, -1, 0}, bot_col, {0.5, 0.5}})
	}
	for i in 0 ..< 8 {
		q := (i + 1) % 8
		append(&m.indices, bc_idx, b_rim + u32(i), b_rim + u32(q))
	}

	// Top stone cap (+Y)
	top_col := Vec4{
		clamp(col.x * gains[5] * tone, f32(0.0), f32(1.0)),
		clamp(col.y * gains[5] * tone, f32(0.0), f32(1.0)),
		clamp(col.z * gains[5] * tone, f32(0.0), f32(1.0)),
		col.w,
	}
	tc_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0, b_h, 0}, {0, 1, 0}, top_col, {0.5, 0.5}})
	t_rim := u32(len(m.verts))
	for i in 0 ..< 8 {
		append(&m.verts, Vertex3D{rings[5][i], {0, 1, 0}, top_col, {0.5, 0.5}})
	}
	for i in 0 ..< 8 {
		q := (i + 1) % 8
		append(&m.indices, tc_idx, t_rim + u32(q), t_rim + u32(i))
	}

	// Optional sculpted mossy MAT_MATTE crown cushion
	if moss_top {
		moss_edge := Vec4{0.17, 0.31, 0.14, MAT_MATTE}
		moss_crown := Vec4{0.26, 0.43, 0.19, MAT_MATTE}
		mh := min(bev * 0.65, f32(0.032))
		m_rx := max(a - taper - bev * 1.10, f32(0.002))
		m_rz := max(c - taper - bev * 1.10, f32(0.002))
		m_rk := min(k * 0.9, min(m_rx, m_rz) * 0.72)

		lo8, hi8: [8]Vec3
		l_base := [8][2]f32{
			{-m_rx + m_rk, -m_rz}, { m_rx - m_rk, -m_rz},
			{ m_rx, -m_rz + m_rk}, { m_rx,  m_rz - m_rk},
			{ m_rx - m_rk,  m_rz}, {-m_rx + m_rk,  m_rz},
			{-m_rx,  m_rz - m_rk}, {-m_rx, -m_rz + m_rk},
		}
		for i in 0 ..< 8 {
			lo8[i] = center + rot_y({l_base[i][0], b_h - 0.002, l_base[i][1]}, yaw)
			hi8[i] = center + rot_y({l_base[i][0] * 0.84, b_h + mh, l_base[i][1] * 0.84}, yaw)
		}
		for i in 0 ..< 8 {
			q := (i + 1) % 8
			add_chiseled_quad(m, lo8[i], hi8[i], hi8[q], lo8[q], moss_edge)
		}
		mc_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{center + Vec3{0, b_h + mh + 0.006, 0}, {0, 1, 0}, moss_crown, {0.5, 0.5}})
		m_rim := u32(len(m.verts))
		for i in 0 ..< 8 {
			append(&m.verts, Vertex3D{hi8[i], {0, 1, 0}, moss_crown, {0.5, 0.5}})
		}
		for i in 0 ..< 8 {
			q := (i + 1) % 8
			append(&m.indices, mc_idx, m_rim + u32(q), m_rim + u32(i))
		}
	}
}

// Clean helical 3-strand twisted rope coil centered vertically around `center` along +Y
// (for mooring posts, bamboo trestle lashings, keepsake cords, and bucket wraps).
add_rope_coil :: proc(m: ^Mesh_Data, center: Vec3, radius, tube_r: f32, turns: int, pitch_y: f32, col: Vec4) {
	if radius <= 1e-4 || tube_r <= 1e-5 || turns <= 0 {
		return
	}
	n_turns := clamp(turns, 1, 24)
	pitch := abs(pitch_y) < 1e-5 ? (tube_r * 2.15) : pitch_y
	steps_per_turn :: 24
	n_steps := n_turns * steps_per_turn
	segs :: 8

	start := u32(len(m.verts))
	p_first, t_first: Vec3
	p_last, t_last: Vec3
	rim_first, rim_last: [segs]Vec3

	for i in 0 ..= n_steps {
		t := f32(i) / f32(steps_per_turn)
		a := math.TAU * t
		ca, sa := math.cos(a), math.sin(a)
		radial := Vec3{ca, 0, sa}
		tang_h := Vec3{-sa, 0, ca}
		p := center + radial * radius + Vec3{0, pitch * (t - 0.5 * f32(n_turns)), 0}
		T := vec3_norm(tang_h * (math.TAU * radius) + Vec3{0, pitch, 0})
		U := radial
		V := vec3_cross(T, U)

		if i == 0 {
			p_first = p
			t_first = T
		}
		if i == n_steps {
			p_last = p
			t_last = T
		}

		for j in 0 ..< segs {
			q := math.TAU * f32(j) / f32(segs)
			strand := math.cos(3.0 * q - math.TAU * f32(i) / 6.0)
			rho := tube_r * (0.94 + 0.06 * strand)
			dir_r := U * math.cos(q) + V * math.sin(q)
			pos := p + dir_r * rho
			rgb_mul := 0.92 + 0.08 * strand
			vcol := Vec4{
				clamp(col.x * rgb_mul, f32(0.0), f32(1.0)),
				clamp(col.y * rgb_mul, f32(0.0), f32(1.0)),
				clamp(col.z * rgb_mul, f32(0.0), f32(1.0)),
				col.w,
			}
			append(&m.verts, Vertex3D{pos, vec3_norm(dir_r), vcol, {0, 0}})
			if i == 0 {
				rim_first[j] = pos
			}
			if i == n_steps {
				rim_last[j] = pos
			}
		}
	}

	stride := u32(segs)
	for i in 0 ..< n_steps {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for j in 0 ..< segs {
			jn := (j + 1) % segs
			a0 := r0 + u32(j)
			a1 := r0 + u32(jn)
			b0 := r1 + u32(j)
			b1 := r1 + u32(jn)
			append(&m.indices, a0, a1, b1, a0, b1, b0)
		}
	}

	// Start flat cap (-t_first)
	c0_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{p_first, -t_first, col, {0, 0}})
	r0_idx := u32(len(m.verts))
	for j in 0 ..< segs {
		append(&m.verts, Vertex3D{rim_first[j], -t_first, col, {0, 0}})
	}
	for j in 0 ..< segs {
		jn := (j + 1) % segs
		append(&m.indices, c0_idx, r0_idx + u32(jn), r0_idx + u32(j))
	}

	// End flat cap (+t_last)
	c1_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{p_last, t_last, col, {0, 0}})
	r1_idx := u32(len(m.verts))
	for j in 0 ..< segs {
		append(&m.verts, Vertex3D{rim_last[j], t_last, col, {0, 0}})
	}
	for j in 0 ..< segs {
		jn := (j + 1) % segs
		append(&m.indices, c1_idx, r1_idx + u32(j), r1_idx + u32(jn))
	}
}

// Curved catenary Mid-Qing roof slope panel with genuine 3D raised smooth semicircular barrel-tile ribs (tongwa),
// sculpted lotus-boss circular eave medallions (wadang), alternating stepped triangular drip-tile lip flanges (dishui),
// and closed soffit perimeters.
// Corners: p00, p10 along one horizontal edge and p01, p11 along the opposite edge (lower edge auto-detected for wadang/dishui).
add_qing_tiled_roof_panel :: proc(
	m: ^Mesh_Data,
	p00, p10, p11, p01: Vec3,
	sag: f32,
	tile_cols: int,
	tile_col, ridge_col, eave_cap_col: Vec4,
) {
	// Ensure e0..e1 is the lower eave edge (v=0) and r0..r1 is the upper ridge edge (v=1).
	e0, e1, r0, r1 := p00, p10, p01, p11
	if (p00.y + p10.y) > (p01.y + p11.y) {
		e0, e1, r0, r1 = p01, p11, p00, p10
	}

	eval_roof :: proc(e0, e1, r0, r1: Vec3, sag, u, v: f32) -> Vec3 {
		p := (e0 * (1.0 - u) + e1 * u) * (1.0 - v) + (r0 * (1.0 - u) + r1 * u) * v
		p.y -= sag * 4.0 * v * (1.0 - v)
		return p
	}

	cols := clamp(tile_cols, 2, 48)
	nu := clamp(cols * 2, 4, 96)
	nv :: 12
	stride := nu + 1

	// Determine panel winding orientation so top surface faces upward (+Y)
	du_mid := eval_roof(e0, e1, r0, r1, sag, 0.55, 0.5) - eval_roof(e0, e1, r0, r1, sag, 0.45, 0.5)
	dv_mid := eval_roof(e0, e1, r0, r1, sag, 0.5, 0.55) - eval_roof(e0, e1, r0, r1, sag, 0.5, 0.45)
	ref_n := vec3_cross(du_mid, dv_mid)
	if mesh_dot(ref_n, ref_n) < 1e-12 {
		return
	}
	flip := ref_n.y < 0

	pts := make([]Vec3, (nu + 1) * (nv + 1), context.temp_allocator)
	nrms := make([]Vec3, (nu + 1) * (nv + 1), context.temp_allocator)
	for j in 0 ..= nv {
		v := f32(j) / f32(nv)
		for i in 0 ..= nu {
			u := f32(i) / f32(nu)
			pts[j * stride + i] = eval_roof(e0, e1, r0, r1, sag, u, v)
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
			k := 0.95 + 0.025 * f32((i * 5 + j * 3) % 4)
			vcol := Vec4{
				clamp(tile_col.x * k, f32(0.0), f32(1.0)),
				clamp(tile_col.y * k, f32(0.0), f32(1.0)),
				clamp(tile_col.z * k, f32(0.0), f32(1.0)),
				tile_col.w,
			}
			append(&m.verts, Vertex3D{pts[j * stride + i], n, vcol, {f32(i) / f32(nu), f32(j) / f32(nv)}})
		}
	}

	// Shaded underside soffit so curved eaves have solid structural thickness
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

	// Close perimeter edges (eave, ridge, left, right) connecting top tiles and soffit
	for i in 0 ..< nu {
		// Lower eave edge (j = 0)
		e_t0 := pts[i]
		e_t1 := pts[i + 1]
		e_b0 := e_t0 - nrms[i] * 0.065
		e_b1 := e_t1 - nrms[i + 1] * 0.065
		if !flip {
			add_chiseled_quad(m, e_t0, e_b0, e_b1, e_t1, soffit_col)
		} else {
			add_chiseled_quad(m, e_t0, e_t1, e_b1, e_b0, soffit_col)
		}
		// Upper ridge edge (j = nv)
		r_i0 := nv * stride + i
		r_i1 := r_i0 + 1
		r_t0 := pts[r_i0]
		r_t1 := pts[r_i1]
		r_b0 := r_t0 - nrms[r_i0] * 0.065
		r_b1 := r_t1 - nrms[r_i1] * 0.065
		if !flip {
			add_chiseled_quad(m, r_t0, r_t1, r_b1, r_b0, soffit_col)
		} else {
			add_chiseled_quad(m, r_t0, r_b0, r_b1, r_t1, soffit_col)
		}
	}
	for j in 0 ..< nv {
		// Left side edge (i = 0)
		l_i0 := j * stride
		l_i1 := (j + 1) * stride
		l_t0 := pts[l_i0]
		l_t1 := pts[l_i1]
		l_b0 := l_t0 - nrms[l_i0] * 0.065
		l_b1 := l_t1 - nrms[l_i1] * 0.065
		if !flip {
			add_chiseled_quad(m, l_t0, l_t1, l_b1, l_b0, soffit_col)
		} else {
			add_chiseled_quad(m, l_t0, l_b0, l_b1, l_t1, soffit_col)
		}
		// Right side edge (i = nu)
		rg_i0 := j * stride + nu
		rg_i1 := (j + 1) * stride + nu
		rg_t0 := pts[rg_i0]
		rg_t1 := pts[rg_i1]
		rg_b0 := rg_t0 - nrms[rg_i0] * 0.065
		rg_b1 := rg_t1 - nrms[rg_i1] * 0.065
		if !flip {
			add_chiseled_quad(m, rg_t0, rg_b0, rg_b1, rg_t1, soffit_col)
		} else {
			add_chiseled_quad(m, rg_t0, rg_t1, rg_b1, rg_b0, soffit_col)
		}
	}

	// Local helper: emit a closed 5-point stepped triangular dishui drip-tile flange prism
	// `poly` must be strictly CCW in (d_lat, d_up) with right-handed (d_lat, d_up, d_out).
	emit_dishui_prism :: proc(
		m: ^Mesh_Data,
		origin, d_lat, d_up, d_out: Vec3,
		poly: [5]Vec2,
		z0, z1: f32,
		col: Vec4,
		emit_back: bool,
	) {
		b, f: [5]Vec3
		for i in 0 ..< 5 {
			p2 := d_lat * poly[i].x + d_up * poly[i].y
			b[i] = origin + p2 + d_out * z0
			f[i] = origin + p2 + d_out * z1
		}
		// Front face (+d_out)
		add_chiseled_tri(m, f[0], f[1], f[2], col)
		add_chiseled_tri(m, f[0], f[2], f[3], col)
		add_chiseled_tri(m, f[0], f[3], f[4], col)
		// Optional back face (-d_out)
		if emit_back {
			add_chiseled_tri(m, b[0], b[2], b[1], col)
			add_chiseled_tri(m, b[0], b[3], b[2], col)
			add_chiseled_tri(m, b[0], b[4], b[3], col)
		}
		// 5 outward side walls
		for i in 0 ..< 5 {
			ni := (i + 1) % 5
			add_chiseled_quad(m, b[i], b[ni], f[ni], f[i], col)
		}
	}

	// Genuine 3D smooth semicircular barrel-tile ribs (tongwa) + sculpted lotus-boss wadang medallions
	// + alternating stepped triangular dishui drip-tile lip flanges tucked between every pair of medallions
	eave_vec := e1 - e0
	eave_len := math.sqrt(mesh_dot(eave_vec, eave_vec))
	rib_r := clamp(eave_len / f32(cols) * 0.24, f32(0.022), f32(0.068))
	z_sc := clamp(rib_r / f32(0.042), f32(0.65), f32(1.15))
	arch_pts :: 13

	cap_recess_col := Vec4{
		eave_cap_col.x * 0.76,
		eave_cap_col.y * 0.76,
		eave_cap_col.z * 0.76,
		eave_cap_col.w,
	}
	boss_col := Vec4{
		min(eave_cap_col.x * 1.14, f32(1.0)),
		min(eave_cap_col.y * 1.14, f32(1.0)),
		min(eave_cap_col.z * 1.14, f32(1.0)),
		eave_cap_col.w,
	}
	dishui_col := Vec4{
		clamp(eave_cap_col.x * 0.90, f32(0.0), f32(1.0)),
		clamp(eave_cap_col.y * 0.90, f32(0.0), f32(1.0)),
		clamp(eave_cap_col.z * 0.90, f32(0.0), f32(1.0)),
		eave_cap_col.w,
	}

	prev_eave_c, prev_eave_dn, prev_eave_n: Vec3
	for k in 0 ..< cols {
		uk := (f32(k) + 0.5) / f32(cols)
		tone := 0.94 + 0.11 * hash_u32(u32(k * 97 + 13))
		rcol := Vec4{
			clamp(ridge_col.x * tone, f32(0.0), f32(1.0)),
			clamp(ridge_col.y * tone, f32(0.0), f32(1.0)),
			clamp(ridge_col.z * tone, f32(0.0), f32(1.0)),
			ridge_col.w,
		}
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
				pos := c + b_ax * (rib_r * ca) + n_up * (rib_r * sa - 0.005)
				nrm := vec3_norm(b_ax * ca + n_up * sa)
				// Subtle crown-to-trough clay shading across the semicircular barrel wave
				arch_sh := 0.94 + 0.09 * sa
				ac := Vec4{
					clamp(rcol.x * arch_sh, f32(0.0), f32(1.0)),
					clamp(rcol.y * arch_sh, f32(0.0), f32(1.0)),
					clamp(rcol.z * arch_sh, f32(0.0), f32(1.0)),
					rcol.w,
				}
				append(&m.verts, Vertex3D{pos, nrm, ac, {f32(q) / f32(arch_pts - 1), v}})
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

		// Sculpted circular lotus-boss wadang eave medallion at foot of each barrel tile
		{
			MED_SEGS :: 16
			z_out := vec3_norm(eave_dn)
			y_up := vec3_norm(eave_n - z_out * mesh_dot(eave_n, z_out))
			x_lat := vec3_norm(vec3_cross(y_up, z_out))
			med_o := eave_c + y_up * (rib_r * 0.34)

			// Outer 3 split-normal rim bands: cylinder sleeve -> beveled rim -> recessed groove
			rim_r := [4]f32{1.06 * rib_r, 1.06 * rib_r, 0.92 * rib_r, 0.78 * rib_r}
			rim_z := [4]f32{-0.012 * z_sc, 0.024 * z_sc, 0.032 * z_sc, 0.025 * z_sc}
			rim_c := [3]Vec4{eave_cap_col, boss_col, cap_recess_col}
			for b in 0 ..< 3 {
				r_a, r_b := rim_r[b], rim_r[b + 1]
				z_a, z_b := rim_z[b], rim_z[b + 1]
				dr := r_b - r_a
				dz := z_b - z_a
				b_start := u32(len(m.verts))
				for i in 0 ..< MED_SEGS {
					a := math.TAU * f32(i) / f32(MED_SEGS)
					rad := x_lat * math.cos(a) + y_up * math.sin(a)
					nrm := vec3_norm(rad * dz - z_out * dr)
					append(&m.verts,
						Vertex3D{med_o + rad * r_a + z_out * z_a, nrm, rim_c[b], {0, 0}},
						Vertex3D{med_o + rad * r_b + z_out * z_b, nrm, rim_c[b], {0, 0}},
					)
				}
				for i in 0 ..< MED_SEGS {
					ni := (i + 1) % MED_SEGS
					p00 := b_start + u32(i * 2)
					p10 := p00 + 1
					p01 := b_start + u32(ni * 2)
					p11 := p01 + 1
					append(&m.indices, p00, p01, p11, p00, p11, p10)
				}
			}

			// Closed back cap (-z_out)
			bc_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{med_o + z_out * rim_z[0], -z_out, eave_cap_col, {0, 0}})
			br_start := u32(len(m.verts))
			for i in 0 ..< MED_SEGS {
				a := math.TAU * f32(i) / f32(MED_SEGS)
				rad := x_lat * math.cos(a) + y_up * math.sin(a)
				append(&m.verts, Vertex3D{med_o + rad * rim_r[0] + z_out * rim_z[0], -z_out, eave_cap_col, {0, 0}})
			}
			for i in 0 ..< MED_SEGS {
				ni := (i + 1) % MED_SEGS
				append(&m.indices, bc_idx, br_start + u32(ni), br_start + u32(i))
			}

			// Smooth sculpted 8-petal lotus boss relief dome (3 rings + central seed-pod apex)
			dome_start := u32(len(m.verts))
			dome_r := [3]f32{0.78 * rib_r, 0.60 * rib_r, 0.28 * rib_r}
			dome_z := [3]f32{0.025 * z_sc, 0.034 * z_sc, 0.042 * z_sc}
			dome_c := [3]Vec4{cap_recess_col, boss_col, boss_col}
			for j in 0 ..< 3 {
				for i in 0 ..< MED_SEGS {
					a := math.TAU * f32(i) / f32(MED_SEGS)
					rad := x_lat * math.cos(a) + y_up * math.sin(a)
					petal_h: f32 = (j == 1) ? (0.005 * z_sc * (0.5 + 0.5 * math.cos(8.0 * a))) : f32(0.0)
					append(&m.verts, Vertex3D{med_o + rad * dome_r[j] + z_out * (dome_z[j] + petal_h), {0, 0, 0}, dome_c[j], {0, 0}})
				}
			}
			apex_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{med_o + z_out * (0.047 * z_sc), {0, 0, 0}, boss_col, {0, 0}})

			idx_start := len(m.indices)
			for j in 0 ..< 2 {
				r0_i := dome_start + u32(j * MED_SEGS)
				r1_i := dome_start + u32((j + 1) * MED_SEGS)
				for i in 0 ..< MED_SEGS {
					ni := (i + 1) % MED_SEGS
					p00 := r0_i + u32(i)
					p01 := r0_i + u32(ni)
					p10 := r1_i + u32(i)
					p11 := r1_i + u32(ni)
					append(&m.indices, p00, p01, p11, p00, p11, p10)
				}
			}
			r2_i := dome_start + u32(2 * MED_SEGS)
			for i in 0 ..< MED_SEGS {
				ni := (i + 1) % MED_SEGS
				append(&m.indices, apex_idx, r2_i + u32(i), r2_i + u32(ni))
			}
			for ti := idx_start; ti < len(m.indices); ti += 3 {
				ia, ib, ic := m.indices[ti], m.indices[ti + 1], m.indices[ti + 2]
				raw := vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos)
				m.verts[ia].normal += raw
				m.verts[ib].normal += raw
				m.verts[ic].normal += raw
			}
			for vi := int(dome_start); vi <= int(apex_idx); vi += 1 {
				vn := m.verts[vi].normal
				m.verts[vi].normal = (mesh_dot(vn, vn) > 1e-12) ? vec3_norm(vn) : z_out
			}
		}

		// Stepped triangular/pointed drip-tile lip flange (dishui) tucked cleanly between adjacent wadang medallions
		if k > 0 {
			span_vec := eave_c - prev_eave_c
			span_len := math.sqrt(mesh_dot(span_vec, span_vec))
			clear_half := span_len * 0.5 - rib_r * 1.02
			if span_len > 1e-4 && clear_half > 0.004 {
				mid_c := (prev_eave_c + eave_c) * 0.5
				d_lat := span_vec / span_len
				avg_dn := vec3_norm(prev_eave_dn + eave_dn)
				avg_n := vec3_norm(prev_eave_n + eave_n)
				d_out := vec3_norm(avg_dn - d_lat * mesh_dot(avg_dn, d_lat))
				d_up := vec3_norm(vec3_cross(d_out, d_lat))
				if mesh_dot(d_up, avg_n) < 0 {
					d_lat = -d_lat
					d_up = -d_up
				}
				hw := clear_half * 1.04
				drop := clamp(rib_r * 1.18, f32(0.024), f32(0.082))
				poly_outer := [5]Vec2{
					{-hw, 0.004},
					{-hw * 0.86, -drop * 0.36},
					{0.0, -drop},
					{hw * 0.86, -drop * 0.36},
					{hw, 0.004},
				}
				poly_step := [5]Vec2{
					{-hw * 0.66, -drop * 0.05},
					{-hw * 0.54, -drop * 0.36},
					{0.0, -drop * 0.78},
					{hw * 0.54, -drop * 0.36},
					{hw * 0.66, -drop * 0.05},
				}
				emit_dishui_prism(m, mid_c, d_lat, d_up, d_out, poly_outer, -0.010 * z_sc, 0.022 * z_sc, dishui_col, true)
				emit_dishui_prism(m, mid_c, d_lat, d_up, d_out, poly_step, 0.022 * z_sc, 0.031 * z_sc, boss_col, false)
			}
		}

		prev_eave_c = eave_c
		prev_eave_dn = eave_dn
		prev_eave_n = eave_n
	}

	// Raised ceramic ridge cap bar along upper edge (r0 -> r1)
	up_avg := vec3_norm(nrms[nv * stride + nu / 2])
	add_cylinder_between(m, r0 + up_avg * (rib_r * 0.55), r1 + up_avg * (rib_r * 0.55), rib_r * 1.15, rib_r * 1.15, 12, ridge_col, true)
}

// Multi-tier interlocking Mid-Qing eave corbel bracket cluster (dougong):
// carved stepped beveled `dou` bearing blocks (zuodou, sandou, qixindou), arched juansha `gong` bow arms,
// an angled downward-projecting `ang` cantilever beak beneath the eave, and recessed cinnabar-lacquer/gilt
// decorative bracket pockets. Faces outward along local +Z rotated by `yaw`.
add_dougong_bracket :: proc(m: ^Mesh_Data, pos: Vec3, yaw: f32, scale: f32, wood_col, accent_col: Vec4) {
	if scale <= 1e-4 {
		return
	}
	red  := Vec4{0.50, 0.075, 0.042, MAT_GLAZED}
	gilt := Vec4{0.90, 0.58, 0.18, MAT_GLAZED}
	dark := Vec4{wood_col.x * 0.72, wood_col.y * 0.72, wood_col.z * 0.72, wood_col.w}

	// kind 0: carved stepped dou bearing block (+Y); 1: arched juansha gong bow arm (+X); 2: descending ang cantilever beak (+Z).
	Part :: struct { k: int, p: Vec3, a, b, l: f32, c: Vec4 }
	parts := [10]Part{
		{0, {0, -0.033, 0},     0.115,  0.115, 0.034,  dark},
		{0, {0,  0.001, 0},     0.150,  0.155, 0.088,  wood_col},
		{1, {-0.240, 0.089, 0.025}, 0.0335, 0.065, 0.480, wood_col},
		{0, {-0.185, 0.156, 0.038}, 0.052,  0.049, 0.046, accent_col},
		{0, { 0.185, 0.156, 0.038}, 0.052,  0.049, 0.046, accent_col},
		{2, {0,  0.179, -0.035}, 0.0525, 0.023, 0.3975, dark},
		{1, {-0.330, 0.202, 0.108}, 0.035,  0.064, 0.660, wood_col},
		{0, {-0.270, 0.272, 0.108}, 0.056,  0.048, 0.044, accent_col},
		{0, { 0.270, 0.272, 0.108}, 0.056,  0.048, 0.044, accent_col},
		{0, {0,  0.272, 0.194}, 0.150,  0.056, 0.047,  wood_col},
	}

	dou_f := [6]f32{0.76, 0.84, 0.84, 1.00, 1.00, 0.93}
	dou_h := [6]f32{0.00, 0.15, 0.39, 0.76, 0.89, 1.00}

	for d in parts {
		n := d.k == 0 ? 5 : (d.k == 1 ? 16 : 12)
		rings: [17][8]Vec3
		for i in 0 ..= n {
			t := f32(i) / f32(n)
			r := 2.0 * t - 1.0
			f: f32 = 1.0
			h := t * d.l
			if d.k == 0 {
				f = dou_f[i]
				h = d.l * dou_h[i]
			}
			a, b := d.a * f, d.b * f
			e := min(a, b) * 0.19
			oct := [8][2]f32{
				{a - e, b}, {-a + e, b}, {-a, b - e}, {-a, -b + e},
				{-a + e, -b}, {a - e, -b}, {a, -b + e}, {a, b - e},
			}
			for q, j in oct {
				u, v := q[0], q[1]
				p := Vec3{v, h, u}
				if d.k == 1 {
					// Arched upward-swept juansha soffit while keeping upper bearing plane 100% flush
					w := max(abs(r) - 0.72, f32(0.0)) / 0.28
					p = {h, u + a + 0.021 * w * w * (a - u) / (2.0 * a), v}
				} else if d.k == 2 {
					// Angled downward-projecting cantilever beak with sculpted upper snout bevel
					w := max(t - 0.55, f32(0.0)) / 0.45
					snout := (v > 0) ? (0.012 * w * w * (v / max(b, f32(1e-4)))) : f32(0.0)
					p = {u * (1.0 - 0.16 * w), v - 0.052 * w * w - snout, h}
				}
				rings[i][j] = pos + rot_y((d.p + p) * scale, yaw)
			}
		}

		for i in 0 ..< n {
			for j in 0 ..< 8 {
				k := (j + 1) % 8
				qa, qb, qc, qe := rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]
				if d.k == 0 {
					add_chiseled_quad(m, qa, qb, qc, qe, d.c)
					continue
				}
				fcol := (d.k == 2 && i >= 10) ? accent_col : d.c
				t_lo := (rings[min(n, i + 1)][j] + rings[min(n, i + 1)][k]) - (rings[max(0, i - 1)][j] + rings[max(0, i - 1)][k])
				t_hi := (rings[min(n, i + 2)][j] + rings[min(n, i + 2)][k]) - (rings[i][j] + rings[i][k])
				raw_a := vec3_cross(qb - qa, t_lo)
				raw_b := vec3_cross(qc - qe, t_hi)
				if mesh_dot(raw_a, raw_a) < 1e-14 || mesh_dot(raw_b, raw_b) < 1e-14 {
					add_chiseled_quad(m, qa, qb, qc, qe, fcol)
				} else {
					na := vec3_norm(raw_a)
					nb := vec3_norm(raw_b)
					add_quad_normals(m, qa, qb, qc, qe, na, na, nb, nb, fcol)
				}
			}
		}

		for end in 0 ..= 1 {
			ring := rings[end * n]
			center := (ring[0] + ring[4]) * 0.5
			col := d.c
			if d.k == 2 && end == 1 {
				// Recessed gilt-framed cinnabar-lacquer pocket on the projecting ang cantilever beak nose
				for step in 0 ..< 2 {
					next: [8]Vec3
					for rp, j in ring {
						sc_f := (step == 0) ? f32(0.80) : f32(0.75)
						back_z := (step == 0) ? f32(0.0) : (0.006 * scale)
						next[j] = center + (rp - center) * sc_f - rot_y({0, 0, back_z}, yaw)
					}
					for j in 0 ..< 8 {
						k := (j + 1) % 8
						add_chiseled_quad(m, ring[j], ring[k], next[k], next[j], step == 0 ? gilt : dark)
					}
					ring = next
				}
				center = (ring[0] + ring[4]) * 0.5
				col = red
			}
			for j in 0 ..< 8 {
				k := (j + 1) % 8
				if end == 0 {
					add_chiseled_tri(m, center, ring[k], ring[j], col)
				} else {
					add_chiseled_tri(m, center, ring[j], ring[k], col)
				}
			}
		}
	}

	// Subtle recessed cinnabar-lacquer & gilt bracket pockets (caihua cartouches) on Tier 1 & Tier 2 gong front faces
	emit_front_pocket :: proc(m: ^Mesh_Data, pos: Vec3, yaw, scale, cx, cy, z_face, hw, hh: f32, gilt, dark, red: Vec4) {
		rim := min(hw, hh) * 0.24
		bevel_c := min(hw, hh) * 0.28
		make_oct :: proc(pos: Vec3, yaw, scale, cx, cy, z, rx, ry, ch: f32) -> [8]Vec3 {
			c := min(ch, min(rx, ry) * 0.45)
			pts := [8][2]f32{
				{rx - c, ry}, {-rx + c, ry}, {-rx, ry - c}, {-rx, -ry + c},
				{-rx + c, -ry}, {rx - c, -ry}, {rx, -ry + c}, {rx, ry - c},
			}
			out: [8]Vec3
			for q, j in pts {
				out[j] = pos + rot_y(Vec3{cx + q[0], cy + q[1], z} * scale, yaw)
			}
			return out
		}
		z_rim := z_face + 0.0052
		z_in := z_face + 0.0016
		r0 := make_oct(pos, yaw, scale, cx, cy, z_face, hw, hh, bevel_c)
		r1 := make_oct(pos, yaw, scale, cx, cy, z_rim, hw - rim * 0.25, hh - rim * 0.25, bevel_c * 0.9)
		r2 := make_oct(pos, yaw, scale, cx, cy, z_rim, hw - rim, hh - rim, bevel_c * 0.72)
		r3 := make_oct(pos, yaw, scale, cx, cy, z_in, hw - rim * 1.15, hh - rim * 1.15, bevel_c * 0.65)
		c_in := pos + rot_y(Vec3{cx, cy, z_in} * scale, yaw)
		for j in 0 ..< 8 {
			k := (j + 1) % 8
			add_chiseled_quad(m, r0[j], r0[k], r1[k], r1[j], gilt)
			add_chiseled_quad(m, r1[j], r1[k], r2[k], r2[j], gilt)
			add_chiseled_quad(m, r2[j], r2[k], r3[k], r3[j], dark)
			add_chiseled_tri(m, c_in, r3[j], r3[k], red)
		}
	}

	for sx in ([2]f32{-1.0, 1.0}) {
		emit_front_pocket(m, pos, yaw, scale, sx * 0.105, 0.1225, 0.090, 0.050, 0.018, gilt, dark, red)
		emit_front_pocket(m, pos, yaw, scale, sx * 0.148, 0.2370, 0.172, 0.066, 0.019, gilt, dark, red)
	}
}

// Recessed wooden window frame + warm glowing oiled-paper pane + crisp 3D beveled ogee geometric lattice mullions,
// delicate carved corner floral spandrel blocks in all 4 inner corners, and stepped rain-sill molding.
// `center` is the window center on the wall plane; local +Z faces outward rotated by `yaw`.
// `pattern`: 0 = Wanzi / stepped key-fret lattice, 1 = Binglie (ice-ray crackle), 2 = octagonal garden medallion.
add_qing_window_lattice :: proc(m: ^Mesh_Data, center: Vec3, w, h, yaw: f32, frame_col, glow_col: Vec4, pattern := 0) {
	if w < 0.08 || h < 0.08 {
		return
	}
	wp :: proc(c, local: Vec3, yaw: f32) -> Vec3 {
		return c + rot_y(local, yaw)
	}

	recess_col := Vec4{frame_col.x * 0.56, frame_col.y * 0.56, frame_col.z * 0.56, frame_col.w}
	mullion_col := Vec4{frame_col.x * 0.86, frame_col.y * 0.86, frame_col.z * 0.86, frame_col.w}
	sill_hi_col := Vec4{
		min(frame_col.x * 1.06, f32(1.0)),
		min(frame_col.y * 1.06, f32(1.0)),
		min(frame_col.z * 1.06, f32(1.0)),
		frame_col.w,
	}
	fw := clamp(min(w, h) * 0.075, f32(0.036), f32(0.076))
	iw := max(w - fw * 1.2, f32(0.04))
	ih := max(h - fw * 1.2, f32(0.04))

	// Deep recessed backing + warm candlelit gradient oiled-paper pane (preserving glow_col.w)
	add_box(m, wp(center, {0, 0, 0.012}, yaw), {w, h, 0.020}, yaw, recess_col)
	{
		nx :: 6
		ny :: 4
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
				vc := Vec4{
					clamp(glow_col.x * sc, f32(0.0), f32(1.0)),
					clamp(glow_col.y * sc, f32(0.0), f32(1.0)),
					clamp(glow_col.z * sc, f32(0.0), f32(1.0)),
					glow_col.w,
				}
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

	// Beveled projecting outer casing, stepped upper drip-lintel & carved 3-tier stepped rain-sill molding
	bev := fw * 0.16
	add_beveled_box(m, wp(center, {0, h * 0.5 + fw * 0.12, 0.072}, yaw), {w + fw * 1.90, fw, 0.088}, yaw, bev, frame_col)
	add_beveled_box(m, wp(center, {0, h * 0.5 + fw * 0.62, 0.086}, yaw), {w + fw * 2.22, fw * 0.34, 0.114}, yaw, bev * 0.8, sill_hi_col)
	add_beveled_box(m, wp(center, {-w * 0.5, 0, 0.072}, yaw), {fw, h, 0.082}, yaw, bev, frame_col)
	add_beveled_box(m, wp(center, { w * 0.5, 0, 0.072}, yaw), {fw, h, 0.082}, yaw, bev, frame_col)

	// Stepped 3-tier carved rain-sill molding (wash-ledge top flush at -hy -> middle fascia -> recessed drip apron)
	add_beveled_box(m, wp(center, {0, -h * 0.5 + fw * 0.09, 0.094}, yaw), {w + fw * 2.40, fw * 0.58, 0.132}, yaw, bev * 0.90, sill_hi_col)
	add_beveled_box(m, wp(center, {0, -h * 0.5 - fw * 0.42, 0.083}, yaw), {w + fw * 2.08, fw * 0.44, 0.110}, yaw, bev * 0.85, frame_col)
	add_beveled_box(m, wp(center, {0, -h * 0.5 - fw * 0.79, 0.071}, yaw), {w + fw * 1.72, fw * 0.30, 0.086}, yaw, bev * 0.75, mullion_col)

	// Crisp 8-facet beveled ogee 3D geometric lattice mullions proud of the glowing paper pane at z = 0.064
	mz: f32 = 0.064
	mt: f32 = clamp(min(w, h) * 0.024, f32(0.014), f32(0.026))
	md: f32 = 0.026

	emit_bar :: proc(m: ^Mesh_Data, center: Vec3, p0, p1: Vec2, mz, mt, md, yaw: f32, col: Vec4) {
		dx := p1.x - p0.x
		dy := p1.y - p0.y
		l := math.sqrt(dx * dx + dy * dy)
		if l < 1e-4 {
			return
		}
		t := Vec3{dx / l, dy / l, 0}
		n := Vec3{-t.y, t.x, 0}
		ext := mt * 0.18
		s0 := Vec3{p0.x, p0.y, 0} - t * ext
		s1 := Vec3{p1.x, p1.y, 0} + t * ext
		q := [8]Vec2{
			{-0.50, -0.50}, { 0.50, -0.50},
			{ 0.50,  0.16}, { 0.42,  0.34}, { 0.28,  0.50},
			{-0.28,  0.50}, {-0.42,  0.34}, {-0.50,  0.16},
		}
		a, b: [8]Vec3
		for v, i in q {
			off := n * (v.x * mt) + Vec3{0, 0, mz + md * v.y}
			a[i] = center + rot_y(s0 + off, yaw)
			b[i] = center + rot_y(s1 + off, yaw)
		}
		hi_col := Vec4{
			min(col.x * 1.07, f32(1.0)),
			min(col.y * 1.07, f32(1.0)),
			min(col.z * 1.07, f32(1.0)),
			col.w,
		}
		for i in 0 ..< 8 {
			j := (i + 1) % 8
			fc := (i >= 2 && i <= 5) ? hi_col : col
			add_chiseled_quad(m, a[i], a[j], b[j], b[i], fc)
		}
		// Flat end caps
		ca := center + rot_y(s0 + Vec3{0, 0, mz}, yaw)
		cb := center + rot_y(s1 + Vec3{0, 0, mz}, yaw)
		for i in 0 ..< 8 {
			j := (i + 1) % 8
			add_chiseled_tri(m, ca, a[j], a[i], col)
			add_chiseled_tri(m, cb, b[i], b[j], col)
		}
	}

	hx := max(w * 0.5 - fw * 0.5, f32(0.02))
	hy := max(h * 0.5 - fw * 0.38, f32(0.02))

	// Delicate carved corner floral spandrel blocks (huajiao) in all 4 inner corners of the window frame
	{
		sp_s := clamp(min(hx, hy) * 0.32, f32(0.042), f32(0.105))
		if sp_s < min(hx, hy) * 0.65 {
			sp_col := frame_col
			sp_hi := sill_hi_col
			sp_dark := Vec4{frame_col.x * 0.76, frame_col.y * 0.76, frame_col.z * 0.76, frame_col.w}
			z0: f32 = 0.041
			z1: f32 = 0.074
			SP_SEGS :: 6
			POLY_N :: SP_SEGS + 2
			for sx in ([2]f32{-1.0, 1.0}) {
				for sy in ([2]f32{-1.0, 1.0}) {
					cx := sx * hx
					cy := sy * hy
					ix := -sx
					iy := -sy
					raw_p: [POLY_N]Vec2
					raw_p[0] = {cx, cy}
					for q in 0 ..= SP_SEGS {
						th := (f32(q) / f32(SP_SEGS)) * (math.PI * 0.5)
						lobe := 0.14 * sp_s * math.sin(2.0 * th) * math.sin(2.0 * th)
						u := sp_s * (1.0 - math.sin(th)) + lobe
						v := sp_s * (1.0 - math.cos(th)) + lobe
						raw_p[q + 1] = {cx + ix * u, cy + iy * v}
					}
					// Ensure strictly CCW ordering in XY (so +Z faces outward) for all 4 quadrants
					poly: [POLY_N]Vec2
					if sx * sy > 0 {
						poly = raw_p
					} else {
						poly[0] = raw_p[0]
						for q in 1 ..< POLY_N {
							poly[q] = raw_p[POLY_N - q]
						}
					}
					fb, ff: [POLY_N]Vec3
					for q in 0 ..< POLY_N {
						fb[q] = wp(center, {poly[q].x, poly[q].y, z0}, yaw)
						ff[q] = wp(center, {poly[q].x, poly[q].y, z1}, yaw)
					}
					// Front & back fan from inner corner vertex poly[0]
					for q in 1 ..< POLY_N - 1 {
						add_chiseled_tri(m, ff[0], ff[q], ff[q + 1], sp_col)
						add_chiseled_tri(m, fb[0], fb[q + 1], fb[q], sp_dark)
					}
					// Perimeter edge walls (outward normals)
					for q in 0 ..< POLY_N {
						nq := (q + 1) % POLY_N
						wc := (q >= 1 && q < POLY_N - 1) ? sp_hi : sp_col
						add_chiseled_quad(m, fb[q], fb[nq], ff[nq], ff[q], wc)
					}

					// Carved 5-petal plum-blossom floral relief boss nestled on the spandrel front face
					fc_x := cx + ix * (sp_s * 0.31)
					fc_y := cy + iy * (sp_s * 0.31)
					fr := sp_s * 0.25
					FL_SEGS :: 15
					FL_RINGS :: 3
					fl_start := u32(len(m.verts))
					append(&m.verts, Vertex3D{wp(center, {fc_x, fc_y, z1 + 0.011}, yaw), {0, 0, 0}, sp_hi, {0, 0}})
					for rj in 1 ..= FL_RINGS {
						rt := f32(rj) / f32(FL_RINGS)
						for fi in 0 ..< FL_SEGS {
							ang := math.TAU * f32(fi) / f32(FL_SEGS)
							petal := 0.82 + 0.18 * math.cos(5.0 * ang)
							rr := fr * rt * petal
							dz := 0.011 * (1.0 - rt * rt) + 0.0028 * math.sin(math.PI * rt) * (0.5 + 0.5 * math.cos(5.0 * ang))
							vcol := (rj == FL_RINGS) ? sp_dark : sp_hi
							append(&m.verts, Vertex3D{wp(center, {fc_x + math.cos(ang) * rr, fc_y + math.sin(ang) * rr, z1 + dz}, yaw), {0, 0, 0}, vcol, {0, 0}})
						}
					}
					fl_idx0 := len(m.indices)
					for fi in 0 ..< FL_SEGS {
						nfi := (fi + 1) % FL_SEGS
						append(&m.indices, fl_start, fl_start + 1 + u32(fi), fl_start + 1 + u32(nfi))
					}
					for rj in 1 ..< FL_RINGS {
						r0_i := fl_start + 1 + u32((rj - 1) * FL_SEGS)
						r1_i := fl_start + 1 + u32(rj * FL_SEGS)
						for fi in 0 ..< FL_SEGS {
							nfi := (fi + 1) % FL_SEGS
							p00 := r0_i + u32(fi)
							p01 := r0_i + u32(nfi)
							p10 := r1_i + u32(fi)
							p11 := r1_i + u32(nfi)
							append(&m.indices, p00, p10, p11, p00, p11, p01)
						}
					}
					for ti := fl_idx0; ti < len(m.indices); ti += 3 {
						ia, ib, ic := m.indices[ti], m.indices[ti + 1], m.indices[ti + 2]
						raw := vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos)
						m.verts[ia].normal += raw
						m.verts[ib].normal += raw
						m.verts[ic].normal += raw
					}
					fl_out := rot_y({0, 0, 1}, yaw)
					for vi := int(fl_start); vi < len(m.verts); vi += 1 {
						vn := m.verts[vi].normal
						m.verts[vi].normal = (mesh_dot(vn, vn) > 1e-12) ? vec3_norm(vn) : fl_out
					}
				}
			}
		}
	}

	if pattern == 1 {
		// Binglie (ice-ray crackle) geometric shard mullions
		nodes := [10]Vec2{
			{-hx,  0.18 * hy}, {-0.34 * hx,  0.34 * hy}, { 0.28 * hx,  0.42 * hy}, { hx,  0.22 * hy},
			{-hx, -0.32 * hy}, {-0.26 * hx, -0.18 * hy}, { 0.36 * hx, -0.26 * hy}, { hx, -0.38 * hy},
			{-0.08 * hx,  hy}, { 0.10 * hx, -hy},
		}
		edges := [15][2]int{
			{0, 1}, {1, 2}, {2, 3},
			{4, 5}, {5, 6}, {6, 7},
			{1, 8}, {2, 8}, {5, 9}, {6, 9},
			{1, 5}, {2, 6}, {1, 6}, {0, 5}, {3, 6},
		}
		for e in edges {
			emit_bar(m, center, nodes[e[0]], nodes[e[1]], mz, mt * 0.92, md, yaw, mullion_col)
		}
	} else if pattern == 2 {
		// Octagonal / diamond garden medallion lattice
		for sx in ([2]f32{-1.0, 1.0}) {
			emit_bar(m, center, {sx * hx * 0.72, -hy}, {sx * hx * 0.72, hy}, mz, mt, md, yaw, mullion_col)
		}
		for sy in ([2]f32{-1.0, 1.0}) {
			emit_bar(m, center, {-hx, sy * hy * 0.68}, {hx, sy * hy * 0.68}, mz, mt, md, yaw, mullion_col)
		}
		rx := hx * 0.58
		ry := hy * 0.58
		oct_pts: [8]Vec2
		for i in 0 ..< 8 {
			a := math.TAU * f32(i) / 8.0 + math.PI / 8.0
			oct_pts[i] = {math.cos(a) * rx, math.sin(a) * ry}
		}
		for i in 0 ..< 8 {
			emit_bar(m, center, oct_pts[i], oct_pts[(i + 1) % 8], mz, mt, md, yaw, mullion_col)
		}
		emit_bar(m, center, {-hx, 0}, {-rx * 0.92, 0}, mz, mt, md, yaw, mullion_col)
		emit_bar(m, center, { rx * 0.92, 0}, { hx, 0}, mz, mt, md, yaw, mullion_col)
		emit_bar(m, center, {0, -hy}, {0, -ry * 0.92}, mz, mt, md, yaw, mullion_col)
		emit_bar(m, center, {0,  ry * 0.92}, {0,  hy}, mz, mt, md, yaw, mullion_col)
	} else {
		// Pattern 0: Classic Mid-Qing Wanzi / stepped key-fretwork lattice
		for vi in ([2]f32{-0.34, 0.34}) {
			emit_bar(m, center, {vi * hx, -hy}, {vi * hx, hy}, mz, mt, md, yaw, mullion_col)
		}
		for hi in ([2]f32{-0.34, 0.34}) {
			emit_bar(m, center, {-hx, hi * hy}, {hx, hi * hy}, mz, mt, md, yaw, mullion_col)
		}
		// Corner stepped key-fret returns
		for sx in ([2]f32{-1.0, 1.0}) {
			for sy in ([2]f32{-1.0, 1.0}) {
				emit_bar(m, center, {sx * 0.68 * hx, sy * 0.34 * hy}, {sx * 0.68 * hx, sy * 0.68 * hy}, mz, mt * 0.88, md, yaw, mullion_col)
				emit_bar(m, center, {sx * 0.34 * hx, sy * 0.68 * hy}, {sx * 0.68 * hx, sy * 0.68 * hy}, mz, mt * 0.88, md, yaw, mullion_col)
			}
		}
		// Central inner jewel diamond frame
		emit_bar(m, center, {0, 0.30 * hy}, {0.30 * hx, 0}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_bar(m, center, {0.30 * hx, 0}, {0, -0.30 * hy}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_bar(m, center, {0, -0.30 * hy}, {-0.30 * hx, 0}, mz, mt * 0.85, md, yaw, mullion_col)
		emit_bar(m, center, {-0.30 * hx, 0}, {0, 0.30 * hy}, mz, mt * 0.85, md, yaw, mullion_col)
	}
}

// Beveled circular carved lotus/cloud relief medallion disc for stone parapets, drum plinths, plaques & brass seals.
// Splits normals & vertices cleanly between `col_outer` (beveled frame collar) and `col_inner` (sculpted 8-petal relief)
// so distinct MAT_* tags never interpolate across shared triangles.
add_carved_medallion :: proc(
	m: ^Mesh_Data,
	center, normal, up_hint: Vec3,
	radius, depth: f32,
	col_outer, col_inner: Vec4,
) {
	if radius <= 1e-4 || depth <= 1e-5 || mesh_dot(normal, normal) < 1e-12 {
		return
	}
	n := vec3_norm(normal)
	u_proj := up_hint - n * mesh_dot(up_hint, n)
	if mesh_dot(u_proj, u_proj) < 1e-8 {
		ref := (abs(n.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		u_proj = ref - n * mesh_dot(ref, n)
	}
	v_ax := vec3_norm(u_proj)
	u_ax := vec3_norm(vec3_cross(v_ax, n)) // Right-handed: cross(u_ax, v_ax) == +n

	SEGS :: 32
	RINGS :: 8

	// 1. Beveled outer frame collar (`col_outer`, 3 split-normal bevel bands + closed back cap)
	outer_hi := Vec4{
		min(col_outer.x * 1.07, f32(1.0)),
		min(col_outer.y * 1.07, f32(1.0)),
		min(col_outer.z * 1.07, f32(1.0)),
		col_outer.w,
	}
	outer_sh := Vec4{
		col_outer.x * 0.82,
		col_outer.y * 0.82,
		col_outer.z * 0.82,
		col_outer.w,
	}
	st_r := [4]f32{1.00 * radius, 0.96 * radius, 0.86 * radius, 0.78 * radius}
	st_h := [4]f32{-0.08 * depth, 0.82 * depth, 0.82 * depth, 0.44 * depth}
	st_c := [3]Vec4{col_outer, outer_hi, outer_sh}

	for b in 0 ..< 3 {
		r0, r1 := st_r[b], st_r[b + 1]
		h0, h1 := st_h[b], st_h[b + 1]
		dr := r1 - r0
		dh := h1 - h0
		b_start := u32(len(m.verts))
		for i in 0 ..< SEGS {
			a := math.TAU * f32(i) / f32(SEGS)
			rad := u_ax * math.cos(a) + v_ax * math.sin(a)
			nrm := vec3_norm(rad * dh - n * dr)
			append(&m.verts,
				Vertex3D{center + rad * r0 + n * h0, nrm, st_c[b], {f32(i) / f32(SEGS), 0}},
				Vertex3D{center + rad * r1 + n * h1, nrm, st_c[b], {f32(i) / f32(SEGS), 1}},
			)
		}
		for i in 0 ..< SEGS {
			ni := (i + 1) % SEGS
			p00 := b_start + u32(i * 2)
			p10 := p00 + 1
			p01 := b_start + u32(ni * 2)
			p11 := p01 + 1
			append(&m.indices, p00, p01, p11, p00, p11, p10)
		}
	}

	// Closed back cap (-n)
	back_c := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + n * st_h[0], -n, outer_sh, {0.5, 0.5}})
	back_rim := u32(len(m.verts))
	for i in 0 ..< SEGS {
		a := math.TAU * f32(i) / f32(SEGS)
		rad := u_ax * math.cos(a) + v_ax * math.sin(a)
		append(&m.verts, Vertex3D{center + rad * st_r[0] + n * st_h[0], -n, outer_sh, {0.5, 0.5}})
	}
	for i in 0 ..< SEGS {
		ni := (i + 1) % SEGS
		append(&m.indices, back_c, back_rim + u32(ni), back_rim + u32(i))
	}

	// 2. Sculpted inner 8-petal lotus / swirling cloud relief disc (`col_inner`, smooth averaged normals)
	inner_start := u32(len(m.verts))
	apex_col := Vec4{
		min(col_inner.x * 1.09, f32(1.0)),
		min(col_inner.y * 1.09, f32(1.0)),
		min(col_inner.z * 1.09, f32(1.0)),
		col_inner.w,
	}
	append(&m.verts, Vertex3D{center + n * depth, {0, 0, 0}, apex_col, {0.5, 0.5}})

	inner_max_r := st_r[3]
	for j in 1 ..= RINGS {
		u := f32(j) / f32(RINGS)
		r := inner_max_r * u
		s_ring := math.sin(u * math.PI)
		c_core := math.cos(u * math.PI * 0.5)
		core_dome := 0.56 * (1.0 - u) * (1.0 - u) * c_core * c_core
		for i in 0 ..< SEGS {
			a := math.TAU * f32(i) / f32(SEGS)
			rad := u_ax * math.cos(a) + v_ax * math.sin(a)
			petal := 0.34 * s_ring * s_ring * (0.5 + 0.5 * math.cos(8.0 * a + 1.5 * u))
			h_norm := 0.44 + core_dome + petal
			shade := clamp(0.84 + 0.25 * ((h_norm - 0.44) / 0.56), f32(0.80), f32(1.10))
			vcol := Vec4{
				clamp(col_inner.x * shade, f32(0.0), f32(1.0)),
				clamp(col_inner.y * shade, f32(0.0), f32(1.0)),
				clamp(col_inner.z * shade, f32(0.0), f32(1.0)),
				col_inner.w,
			}
			append(&m.verts, Vertex3D{center + rad * r + n * (h_norm * depth), {0, 0, 0}, vcol, {0.5 + 0.5 * u * math.cos(a), 0.5 + 0.5 * u * math.sin(a)}})
		}
	}

	idx0 := len(m.indices)
	// Center fan (apex -> ring 1, CCW around +n)
	for i in 0 ..< SEGS {
		ni := (i + 1) % SEGS
		append(&m.indices, inner_start, inner_start + 1 + u32(i), inner_start + 1 + u32(ni))
	}
	// Concentric outward rings (dr > 0 -> quad (p00, p10, p11, p01) gives +n outward)
	for j in 1 ..< RINGS {
		r0_i := inner_start + 1 + u32((j - 1) * SEGS)
		r1_i := inner_start + 1 + u32(j * SEGS)
		for i in 0 ..< SEGS {
			ni := (i + 1) % SEGS
			p00 := r0_i + u32(i)
			p01 := r0_i + u32(ni)
			p10 := r1_i + u32(i)
			p11 := r1_i + u32(ni)
			append(&m.indices, p00, p10, p11, p00, p11, p01)
		}
	}

	// Area-weighted smooth averaged normals across sculpted relief
	for ti := idx0; ti < len(m.indices); ti += 3 {
		ia, ib, ic := m.indices[ti], m.indices[ti + 1], m.indices[ti + 2]
		raw := vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos)
		m.verts[ia].normal += raw
		m.verts[ib].normal += raw
		m.verts[ic].normal += raw
	}
	for vi := int(inner_start); vi < len(m.verts); vi += 1 {
		vn := m.verts[vi].normal
		m.verts[vi].normal = (mesh_dot(vn, vn) > 1e-12) ? vec3_norm(vn) : n
	}
}

// Twist-free parallel-transport Catmull-Rom swept tube with smooth area-weighted averaged normals,
// optional helical flutes, smooth color gradient (preserving col_bot.w MAT tag), and split-normal end caps.
add_smooth_curve_loft :: proc(
	m: ^Mesh_Data,
	pts: []Vec3,
	radii: []f32,
	segs: int,
	flute_n: int,
	flute_amp: f32,
	col_bot, col_top: Vec4,
	cap_ends := true,
) {
	n_pts := len(pts)
	if n_pts < 2 || len(radii) < n_pts || segs < 3 {
		return
	}

	closed := false
	if !cap_ends && n_pts >= 3 && abs(radii[n_pts - 1] - radii[0]) < 1e-5 {
		d_end := pts[n_pts - 1] - pts[0]
		if mesh_dot(d_end, d_end) < 1e-10 {
			closed = true
		}
	}

	n_spans := n_pts - 1
	sub_steps := (n_pts <= 8) ? 6 : ((n_pts <= 16) ? 4 : 2)
	n_rings := closed ? (n_spans * sub_steps) : (n_spans * sub_steps + 1)

	spine_p := make([]Vec3, n_rings, context.temp_allocator)
	spine_t := make([]Vec3, n_rings, context.temp_allocator)
	spine_r := make([]f32, n_rings, context.temp_allocator)

	// Sample uniform cubic Catmull-Rom spline positions, tangents & C1 smoothstep radii
	prev_t := Vec3{0, 1, 0}
	for ri in 0 ..< n_rings {
		span := min(ri / sub_steps, n_spans - 1)
		u := f32(ri - span * sub_steps) / f32(sub_steps)
		if !closed && ri == n_rings - 1 {
			span = n_spans - 1
			u = 1.0
		}
		i0, i1, i2, i3: int
		if closed {
			i0 = (span + n_spans - 1) % n_spans
			i1 = span
			i2 = (span + 1) % n_spans
			i3 = (span + 2) % n_spans
		} else {
			i0 = max(span - 1, 0)
			i1 = span
			i2 = span + 1
			i3 = min(span + 2, n_pts - 1)
		}
		p0, p1, p2, p3 := pts[i0], pts[i1], pts[i2], pts[i3]
		spine_p[ri] = mesh_catmull_rom(p0, p1, p2, p3, u)
		dp := ((p2 - p0) +
			(p0 * 2.0 - p1 * 5.0 + p2 * 4.0 - p3) * (2.0 * u) +
			(-p0 + p1 * 3.0 - p2 * 3.0 + p3) * (3.0 * u * u)) * 0.5
		if mesh_dot(dp, dp) > 1e-12 {
			prev_t = vec3_norm(dp)
		} else {
			ch := p2 - p1
			if mesh_dot(ch, ch) > 1e-12 {
				prev_t = vec3_norm(ch)
			}
		}
		spine_t[ri] = prev_t
		r_t := u * u * (3.0 - 2.0 * u)
		spine_r[ri] = max(lerp_f32(radii[i1], radii[i2], r_t), f32(0.0005))
	}

	// Parallel-transport Bishop frames
	us := make([]Vec3, n_rings, context.temp_allocator)
	vs := make([]Vec3, n_rings, context.temp_allocator)
	t0 := spine_t[0]
	up_ref := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u_vec := vec3_norm(vec3_cross(up_ref, t0))
	v_vec := vec3_cross(t0, u_vec)
	us[0] = u_vec
	vs[0] = v_vec

	transport_frame :: proc(u_in, prev_t, cur_t: Vec3) -> Vec3 {
		c := mesh_dot(prev_t, cur_t)
		if c > -0.999 {
			return vec3_norm(u_in - (mesh_dot(u_in, cur_t) / (1.0 + c)) * (prev_t + cur_t))
		}
		u_proj := u_in - cur_t * mesh_dot(u_in, cur_t)
		if mesh_dot(u_proj, u_proj) < 1e-6 {
			ref := (abs(cur_t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
			return vec3_norm(vec3_cross(ref, cur_t))
		}
		return vec3_norm(u_proj)
	}

	for ri in 1 ..< n_rings {
		u_vec = transport_frame(u_vec, spine_t[ri - 1], spine_t[ri])
		v_vec = vec3_cross(spine_t[ri], u_vec)
		us[ri] = u_vec
		vs[ri] = v_vec
	}

	if closed {
		u_end := transport_frame(us[n_rings - 1], spine_t[n_rings - 1], spine_t[0])
		twist_err := math.atan2(mesh_dot(u_end, vs[0]), mesh_dot(u_end, us[0]))
		for ri in 0 ..< n_rings {
			ang_off := -twist_err * (f32(ri) / f32(n_rings))
			cu, su := math.cos(ang_off), math.sin(ang_off)
			ui := us[ri] * cu + vs[ri] * su
			vi := vs[ri] * cu - us[ri] * su
			us[ri] = ui
			vs[ri] = vi
		}
	}

	amp := clamp(flute_amp, f32(-0.35), f32(0.35))
	has_flutes := flute_n > 0 && abs(amp) > 1e-5
	mat_tag := col_bot.w
	start := u32(len(m.verts))
	fallback_n := make([]Vec3, n_rings * segs, context.temp_allocator)

	for ri in 0 ..< n_rings {
		ft := f32(ri) / f32(max(n_rings - 1, 1))
		c_mix := mix_vec4(col_bot, col_top, ft)
		helix := closed ? f32(0.0) : (ft * 1.25)
		ui, vi, cp, cr := us[ri], vs[ri], spine_p[ri], spine_r[ri]
		for s in 0 ..< segs {
			ang := math.TAU * f32(s) / f32(segs)
			rn := ui * math.cos(ang) + vi * math.sin(ang)
			flute := has_flutes ? math.cos(f32(flute_n) * (ang - helix)) : f32(0.0)
			rad := cr * (1.0 + amp * flute)
			sh := has_flutes ? (1.0 + 0.12 * clamp(amp * 3.0, f32(-0.5), f32(0.5)) * flute) : f32(1.0)
			vcol := Vec4{
				clamp(c_mix.x * sh, f32(0.0), f32(1.0)),
				clamp(c_mix.y * sh, f32(0.0), f32(1.0)),
				clamp(c_mix.z * sh, f32(0.0), f32(1.0)),
				mat_tag,
			}
			fallback_n[ri * segs + s] = vec3_norm(rn)
			append(&m.verts, Vertex3D{cp + rn * rad, {0, 0, 0}, vcol, {f32(s) / f32(segs), ft}})
		}
	}

	// Emit side strip triangles & accumulate area-weighted smooth normals
	stride := u32(segs)
	strip_count := closed ? n_rings : (n_rings - 1)
	idx_start := len(m.indices)
	for ri in 0 ..< strip_count {
		r0 := start + u32(ri) * stride
		r1 := start + u32((ri + 1) % n_rings) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a0 := r0 + u32(s)
			a1 := r0 + u32(sn)
			b0 := r1 + u32(s)
			b1 := r1 + u32(sn)
			append(&m.indices, a0, a1, b1, a0, b1, b0)
		}
	}
	for ti := idx_start; ti < len(m.indices); ti += 3 {
		ia, ib, ic := m.indices[ti], m.indices[ti + 1], m.indices[ti + 2]
		raw := vec3_cross(m.verts[ib].pos - m.verts[ia].pos, m.verts[ic].pos - m.verts[ia].pos)
		m.verts[ia].normal += raw
		m.verts[ib].normal += raw
		m.verts[ic].normal += raw
	}
	for vi in 0 ..< n_rings * segs {
		idx := int(start) + vi
		vn := m.verts[idx].normal
		m.verts[idx].normal = (mesh_dot(vn, vn) > 1e-12) ? vec3_norm(vn) : fallback_n[vi]
	}

	// Split-normal flat end caps for open curves
	if cap_ends && !closed {
		if spine_r[0] > 0.001 {
			cn := -spine_t[0]
			c_col := Vec4{col_bot.x, col_bot.y, col_bot.z, mat_tag}
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{spine_p[0], cn, c_col, {0.5, 0.5}})
			rim := u32(len(m.verts))
			for s in 0 ..< segs {
				sv := m.verts[start + u32(s)]
				append(&m.verts, Vertex3D{sv.pos, cn, sv.color, {0.5, 0.5}})
			}
			for s in 0 ..< segs {
				sn := (s + 1) % segs
				append(&m.indices, c_idx, rim + u32(sn), rim + u32(s))
			}
		}
		last := n_rings - 1
		if spine_r[last] > 0.001 {
			cn := spine_t[last]
			c_col := Vec4{col_top.x, col_top.y, col_top.z, mat_tag}
			c_idx := u32(len(m.verts))
			append(&m.verts, Vertex3D{spine_p[last], cn, c_col, {0.5, 0.5}})
			rim := u32(len(m.verts))
			last_row := start + u32(last) * stride
			for s in 0 ..< segs {
				sv := m.verts[last_row + u32(s)]
				append(&m.verts, Vertex3D{sv.pos, cn, sv.color, {0.5, 0.5}})
			}
			for s in 0 ..< segs {
				sn := (s + 1) % segs
				append(&m.indices, c_idx, rim + u32(s), rim + u32(sn))
			}
		}
	}
}

// =========================================================================
// 1. HIGH-RES SMOOTH TERRAIN MESH (136 x 192, Seam-Aware Shared Verts + AO)
//    AND TRANSLUCENT DEPTH-ENCODED RIVER WATER MESH (build_water_mesh)
// =========================================================================
terrain_normal :: proc(x, z: f32) -> Vec3 {
	eps: f32 = 0.25
	hx0 := terrain_height(x - eps, z)
	hx1 := terrain_height(x + eps, z)
	hz0 := terrain_height(x, z - eps)
	hz1 := terrain_height(x, z + eps)
	return vec3_norm({hx0 - hx1, 2.0 * eps, hz0 - hz1})
}

@(private)
bridge_frame :: proc() -> (cx, rz_c, yaw: f32) {
	bx_ref := road_center_x(8.0)
	rz_c = 8.0 + math.sin(bx_ref * 0.09) * 1.6
	x0 := road_center_x(rz_c - 5.85)
	x1 := road_center_x(rz_c + 5.85)
	cx = (x0 + x1) * 0.5
	yaw = math.atan2(x1 - x0, 11.70)
	return
}

@(private)
river_center_z :: proc(x: f32) -> f32 {
	return 8.0 + math.sin(x * 0.09) * 1.6
}

// Shared deterministic river shoal boulders (used in both build_world_static_mesh & build_water_mesh foam).
@(private)
River_Boulder :: struct {
	x, z, r, h, yaw: f32,
	seed: u32,
}

@(private)
collect_river_boulders :: proc(out: ^[dynamic]River_Boulder) {
	// Hero waterfall framing boulders
	wf_b := [6][4]f32{
		{-25.6, 4.9, 1.35, 1.10},
		{-25.4, 7.8, 1.45, 1.20},
		{-20.8, 4.6, 1.15, 0.95},
		{-20.6, 8.1, 1.25, 1.05},
		{-17.0, 4.3, 1.05, 0.85},
		{-16.7, 8.5, 1.18, 0.90},
	}
	for bs, i in wf_b {
		append(out, River_Boulder{bs[0], bs[1], bs[2], bs[3], f32(i) * 0.7, u32(901 + i * 29)})
	}
	// Natural limestone shoal outcrops hugging river margins (strictly clear of road/bridge)
	b_cx, b_rz, _ := bridge_frame()
	for i in 0 ..< 44 {
		k := u32(i) * 137 + 8101
		x := -15.5 + f32(i) * 1.18 + hash_u32(k) * 0.55
		zc := river_center_z(x)
		if abs(x - b_cx) < 6.2 && abs(zc - b_rz) < 9.0 {
			continue
		}
		if abs(x + 3.6) < 3.6 && zc < 7.8 {
			continue // keep waterwheel channel clear
		}
		side: f32 = (i % 2 == 0) ? 1.0 : -1.0
		z := zc + side * (2.5 + hash_u32(k + 1) * 2.6)
		y := raw_terrain_height(x, z)
		if y < -1.10 || y > 0.65 {
			continue
		}
		r := 0.32 + hash_u32(k + 2) * 0.62
		append(out, River_Boulder{x, z, r, r * 0.62, hash_u32(k + 3) * math.TAU, k})
	}
}

@(private)
TERRAIN_NX    :: 384
@(private)
TERRAIN_NZ    :: 384
@(private)
TERRAIN_MIN_X :: f32(-44.0)
@(private)
TERRAIN_MAX_X :: f32(44.0)
@(private)
TERRAIN_MIN_Z :: f32(-76.0)
@(private)
TERRAIN_MAX_Z :: f32(54.0)

@(private)
terrain_mesh_vertex_height :: proc(x, z, b_cx, b_rz, b_yaw: f32) -> f32 {
	h_walk := terrain_height(x, z)
	h_raw := raw_terrain_height(x, z)
	lp := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
	under_x := 1.0 - smoothstep(2.85, 4.15, abs(lp.x))
	under_z := 1.0 - smoothstep(5.95, 6.75, abs(lp.z))
	open_t := under_x * under_z
	h_val := lerp_f32(h_walk, h_raw, open_t)
	// Keep rendered terrain cleanly below the linear stone bridge aprons (abs(lp.z) = 5.4..6.6)
	if abs(lp.x) <= 2.52 && abs(lp.z) >= 5.4 && abs(lp.z) <= 6.6 {
		h_val = min(h_val, h_walk - 0.02)
	} else if abs(lp.x) <= 2.90 && abs(lp.z) >= 5.2 && abs(lp.z) <= 6.9 {
		mx := 1.0 - smoothstep(2.52, 2.90, abs(lp.x))
		mz := smoothstep(5.2, 5.4, abs(lp.z)) * (1.0 - smoothstep(6.6, 6.9, abs(lp.z)))
		h_val -= 0.02 * mx * mz
	}
	if z < -54.0 {
		ridge_t := smoothstep(-54.0, -72.0, z)
		undul := 0.5 + 0.5 * math.sin(x * 0.14 + 0.6) * math.cos(x * 0.055 - 0.3)
		spur := 0.5 + 0.5 * math.sin(x * 0.27 - z * 0.09)
		pass_gap := smoothstep(0.0, 14.0, abs(x - road_center_x(-54.0)))
		ridge_h := 12.0 + 9.0 * undul + 3.0 * spur + pass_gap * 4.0
		h_val += ridge_t * ridge_h
	}
	return h_val
}

// Barycentric height of the rendered terrain mesh matching build_terrain_mesh's i0->i2 diagonal.
@(private)
rendered_terrain_height :: proc(x, z, b_cx, b_rz, b_yaw: f32) -> f32 {
	dx := (TERRAIN_MAX_X - TERRAIN_MIN_X) / f32(TERRAIN_NX)
	dz := (TERRAIN_MAX_Z - TERRAIN_MIN_Z) / f32(TERRAIN_NZ)
	gx := (x - TERRAIN_MIN_X) / dx
	gz := (z - TERRAIN_MIN_Z) / dz
	ix := clamp(int(math.floor(gx)), 0, TERRAIN_NX - 1)
	iz := clamp(int(math.floor(gz)), 0, TERRAIN_NZ - 1)
	fx := clamp(gx - f32(ix), f32(0.0), f32(1.0))
	fz := clamp(gz - f32(iz), f32(0.0), f32(1.0))
	x0 := TERRAIN_MIN_X + f32(ix) * dx
	x1 := TERRAIN_MIN_X + f32(ix + 1) * dx
	z0 := TERRAIN_MIN_Z + f32(iz) * dz
	z1 := TERRAIN_MIN_Z + f32(iz + 1) * dz
	h00 := terrain_mesh_vertex_height(x0, z0, b_cx, b_rz, b_yaw)
	h11 := terrain_mesh_vertex_height(x1, z1, b_cx, b_rz, b_yaw)
	if fx <= fz {
		h01 := terrain_mesh_vertex_height(x0, z1, b_cx, b_rz, b_yaw)
		return (1.0 - fz) * h00 + (fz - fx) * h01 + fx * h11
	}
	h10 := terrain_mesh_vertex_height(x1, z0, b_cx, b_rz, b_yaw)
	return (1.0 - fx) * h00 + (fx - fz) * h10 + fz * h11
}

build_terrain_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	nx :: TERRAIN_NX
	nz :: TERRAIN_NZ
	min_x: f32 = TERRAIN_MIN_X
	max_x: f32 = TERRAIN_MAX_X
	min_z: f32 = TERRAIN_MIN_Z
	max_z: f32 = TERRAIN_MAX_Z

	dx := (max_x - min_x) / f32(nx)
	dz := (max_z - min_z) / f32(nz)

	b_cx, b_rz, b_yaw := bridge_frame()

	stride :: nx + 1
	vcount :: (nx + 1) * (nz + 1)
	hs  := make([]f32,  vcount, context.temp_allocator)
	ns  := make([]Vec3, vcount, context.temp_allocator)
	aos := make([]f32,  vcount, context.temp_allocator)
	vcol := make([]Vec4, vcount, context.temp_allocator)

	// 1. Sample terrain heightfield (preserving open river gorge beneath bridge arch & northern backdrop ridge)
	for iz in 0 ..= nz {
		z := min_z + f32(iz) * dz
		for ix in 0 ..= nx {
			x := min_x + f32(ix) * dx
			idx := iz * stride + ix
			hs[idx] = terrain_mesh_vertex_height(x, z, b_cx, b_rz, b_yaw)
		}
	}

	// 2. Smooth averaged vertex normals + subtle concave riverbed/valley baked AO
	for iz in 0 ..= nz {
		iz0 := max(iz - 1, 0)
		iz1 := min(iz + 1, nz)
		iz_a0 := max(iz - 2, 0)
		iz_a1 := min(iz + 2, nz)
		span_z := f32(iz1 - iz0) * dz
		for ix in 0 ..= nx {
			ix0 := max(ix - 1, 0)
			ix1 := min(ix + 1, nx)
			ix_a0 := max(ix - 3, 0)
			ix_a1 := min(ix + 3, nx)
			span_x := f32(ix1 - ix0) * dx
			idx := iz * stride + ix
			hx0 := hs[iz * stride + ix0]
			hx1 := hs[iz * stride + ix1]
			hz0 := hs[iz0 * stride + ix]
			hz1 := hs[iz1 * stride + ix]
			ns[idx] = vec3_norm({(hx0 - hx1) / span_x, 1.0, (hz0 - hz1) / span_z})

			// 8-neighbor concavity at preserved world-space radius for painterly valley/riverbed AO
			avg_h := (
				hs[iz * stride + ix_a0] + hs[iz * stride + ix_a1] +
				hs[iz_a0 * stride + ix] + hs[iz_a1 * stride + ix] +
				hs[iz_a0 * stride + ix_a0] + hs[iz_a0 * stride + ix_a1] +
				hs[iz_a1 * stride + ix_a0] + hs[iz_a1 * stride + ix_a1]
			) * 0.125
			concavity := avg_h - hs[idx]
			ao := clamp(1.0 - concavity * 0.44, f32(0.75), f32(1.05))
			// Deepen submerged riverbed ambient shadow slightly so water depth reads richly
			if hs[idx] < -0.35 {
				sub_depth := clamp((-0.35 - hs[idx]) * 0.22, f32(0.0), f32(0.28))
				ao *= (1.0 - sub_depth)
			}
			aos[idx] = ao

			x := min_x + f32(ix) * dx
			z := min_z + f32(iz) * dz
			c := terrain_color(x, hs[idx], z, ns[idx].y, ix, iz)
			vcol[idx] = {
				clamp(c.x * ao, f32(0.02), f32(0.98)),
				clamp(c.y * ao, f32(0.02), f32(0.98)),
				clamp(c.z * ao, f32(0.02), f32(0.98)),
				c.w,
			}
		}
	}

	// 3. Seam-aware shared grid emission (TERRAIN_NX=384, TERRAIN_NZ=384)
	// splitting ONLY along material-tag transitions so mat_tag NEVER interpolates across triangles!
	reserve(&m.verts, vcount + 190000)
	reserve(&m.indices, nx * nz * 6 + 440000)

	for iz in 0 ..= nz {
		z := min_z + f32(iz) * dz
		for ix in 0 ..= nx {
			x := min_x + f32(ix) * dx
			idx := iz * stride + ix
			append(&m.verts, Vertex3D{{x, hs[idx], z}, ns[idx], vcol[idx], {0, 0}})
		}
	}

	for iz in 0 ..< nz {
		z0 := min_z + f32(iz) * dz
		z1 := min_z + f32(iz + 1) * dz
		cz := (z0 + z1) * 0.5
		for ix in 0 ..< nx {
			x0 := min_x + f32(ix) * dx
			x1 := min_x + f32(ix + 1) * dx
			cx := (x0 + x1) * 0.5

			i0 := iz * stride + ix
			i1 := i0 + 1
			i3 := (iz + 1) * stride + ix
			i2 := i3 + 1

			cy := (hs[i0] + hs[i1] + hs[i2] + hs[i3]) * 0.25
			avg_ny := (ns[i0].y + ns[i1].y + ns[i2].y + ns[i3].y) * 0.25
			cell_c := terrain_color(cx, cy, cz, avg_ny, ix, iz)
			cell_mat := cell_c.w

			corners := [4]int{i0, i3, i2, i1}
			vidx: [4]u32
			for k in 0 ..< 4 {
				ci := corners[k]
				if abs(vcol[ci].w - cell_mat) < 0.005 {
					vidx[k] = u32(ci)
				} else {
					ao := aos[ci]
					sc := Vec4{
						clamp(cell_c.x * ao, f32(0.02), f32(0.98)),
						clamp(cell_c.y * ao, f32(0.02), f32(0.98)),
						clamp(cell_c.z * ao, f32(0.02), f32(0.98)),
						cell_mat,
					}
					vidx[k] = u32(len(m.verts))
					append(&m.verts, Vertex3D{m.verts[ci].pos, ns[ci], sc, {0, 0}})
				}
			}
			append(&m.indices, vidx[0], vidx[1], vidx[2], vidx[0], vidx[2], vidx[3])
		}
	}

	// Pass-5 Singularity: submerged wet riverbed cobble shingle stones & flush hand-dressed road shoulder curbs
	s2_add_riverbed_shingle(&m, b_cx, b_rz, b_yaw)
	s2_add_road_shoulder_curbs(&m, b_cx, b_rz, b_yaw)

	return m
}

@(private)
terrain_color :: proc(x, y, z, ny: f32, ix, iz: int) -> Vec4 {
	rcx := road_center_x(z)
	adx := abs(x - rcx)
	ov_d := dist_xz({x, 0, z}, OVERLOOK_POS)
	river_dist := abs(z - river_center_z(x))
	tile_var := f32(((ix * 37 + iz * 17) & 7) - 3) * 0.011

	// Scenic overlook carved sandstone flags
	if ov_d < 4.2 {
		return {0.64 + tile_var, 0.59 + tile_var, 0.49 + tile_var, MAT_COBBLE}
	}

	// Wet riverbed shingle & mossy river stone beneath translucent build_water_mesh() (MAT_ROCK, NOT MAT_WATER!)
	if river_dist < 7.8 && y < -0.15 {
		peb := 0.025 * math.sin(x * 1.9 + z * 2.3)
		return {0.16 + tile_var + peb, 0.25 + tile_var + peb, 0.24 + peb * 0.5, MAT_ROCK}
	}
	if river_dist < 8.0 && y < 0.52 {
		return {0.29 + tile_var, 0.35 + tile_var, 0.32, MAT_ROCK}
	}

	// Winding Tea Horse Road cobblestones (hide road paint on dropped riverbed under bridge arch)
	b_cx, b_rz, b_yaw := bridge_frame()
	lp := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
	in_vault := abs(lp.x) < 2.6 && abs(lp.z) < 4.8
	if adx < 2.45 && !in_vault && z > -56.0 {
		return {0.57 + tile_var, 0.51 + tile_var, 0.41 + tile_var, MAT_COBBLE}
	}

	// Village square stone paving
	if z > 23.0 && z < 40.0 && abs(x) < 13.5 {
		return {0.51 + tile_var, 0.49 + tile_var, 0.44 + tile_var, MAT_COBBLE}
	}

	// Eastern terraced green tea plantations
	if x > rcx + 3.2 && z < 23.0 && z > -36.0 && river_dist > 5.8 {
		village_t := smoothstep(14.0, 26.0, z)
		drop := (x - rcx - 3.4) * 0.26 * (1.0 - village_t * 0.85)
		phase := drop * 1.6 - math.floor(drop * 1.6)
		if phase < 0.58 {
			return {0.20 + tile_var, 0.46 + tile_var, 0.21, MAT_MATTE} // lush jade tea treads
		}
		return {0.46 + tile_var, 0.33 + tile_var * 0.5, 0.21, MAT_MATTE} // warm umber clay risers
	}

	// Western cliff rock, distant northern ridge wall & steep non-terrace slopes
	if x < rcx - 4.0 || ny < 0.78 || z <= -58.0 {
		rock_t := clamp((y - 4.0) / 8.0, f32(0.0), f32(1.0))
		return {
			lerp_f32(0.22, 0.35, rock_t) + tile_var,
			lerp_f32(0.39, 0.46, rock_t) + tile_var,
			lerp_f32(0.38, 0.34, rock_t),
			MAT_ROCK,
		}
	}

	// Lush Shan-Shui mineral mountain grass & moss with organic wash variation
	w := 0.5 + 0.5 * math.sin(x * 0.14 + z * 0.11)
	return {
		lerp_f32(0.22, 0.31, w) + tile_var,
		lerp_f32(0.41, 0.48, w) + tile_var,
		lerp_f32(0.24, 0.26, w),
		MAT_MATTE,
	}
}

// Terrain-following shoreline extent solver: searches inward from outer river margin so
// river mesh vertices contour tightly to the rendered triangulated waterline without leaving dry gaps.
@(private)
river_bank_extent :: proc(x, cz, side, half_w, b_cx, b_rz, b_yaw: f32) -> f32 {
	cutoff: f32 = -0.06
	steps :: 36

	outer := half_w
	if rendered_terrain_height(x, cz + side * outer, b_cx, b_rz, b_yaw) < cutoff {
		return outer
	}
	for i in 1 ..= steps {
		inner := half_w * (1.0 - f32(i) / f32(steps))
		if rendered_terrain_height(x, cz + side * inner, b_cx, b_rz, b_yaw) < cutoff {
			lo := inner
			hi := outer
			for _ in 0 ..< 8 {
				mid := (lo + hi) * 0.5
				if rendered_terrain_height(x, cz + side * mid, b_cx, b_rz, b_yaw) < cutoff {
					lo = mid
				} else {
					hi = mid
				}
			}
			return lo
		}
		outer = inner
	}
	return 0.08
}

// Shared helper to emit a smooth parabolic translucent water jet/stream inside build_water_mesh()
// with outward radial tube normals (automatically shaded as flowing whitewater in world.hlsl!).
@(private)
add_translucent_stream_tube :: proc(
	m: ^Mesh_Data,
	pts: []Vec3,
	radii: []f32,
	segs: int,
	water_col: Vec4,
	uv_depth: f32,
	foam_start, foam_end: f32,
) {
	n := len(pts)
	if n < 2 || len(radii) < n || segs < 3 {
		return
	}
	t0 := vec3_norm(pts[1] - pts[0])
	up_ref := (abs(t0.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
	u := vec3_norm(vec3_cross(up_ref, t0))
	v := vec3_cross(t0, u)

	start := u32(len(m.verts))
	for i in 0 ..< n {
		ft := f32(i) / f32(n - 1)
		t: Vec3
		if i == 0 {
			t = t0
		} else if i < n - 1 {
			t = vec3_norm(pts[i + 1] - pts[i - 1])
		} else {
			t = vec3_norm(pts[i] - pts[i - 1])
		}
		if i > 0 {
			u_proj := u - t * mesh_dot(u, t)
			if mesh_dot(u_proj, u_proj) < 1e-6 {
				ref := (abs(t.y) < 0.9) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
				u = vec3_norm(vec3_cross(ref, t))
			} else {
				u = vec3_norm(u_proj)
			}
			v = vec3_cross(t, u)
		}
		foam := lerp_f32(foam_start, foam_end, ft * ft)
		for s in 0 ..< segs {
			a := f32(s) / f32(segs) * math.TAU
			rn := vec3_norm(u * math.cos(a) + v * math.sin(a))
			// Keep radial normal slightly tilted away from pure vertical so world.hlsl treats stream as flowing silk water
			if abs(rn.y) > 0.65 {
				rn = vec3_norm({rn.x, rn.y * 0.45, rn.z})
			}
			append(&m.verts, Vertex3D{pts[i] + rn * radii[i], rn, water_col, {uv_depth, foam}})
		}
	}

	stride := u32(segs)
	for i in 0 ..< n - 1 {
		r0 := start + u32(i) * stride
		r1 := start + u32(i + 1) * stride
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}
}

// =========================================================================
// 1B. TRANSLUCENT DEPTH-ENCODED RIVER, SPRING STREAM & SLUICE WATER MESH (EXPORTED ABI #1)
// =========================================================================
build_water_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	water_col := Vec4{0.16, 0.44, 0.46, MAT_WATER}
	up_n := Vec3{0, 1, 0}
	water_y: f32 = -0.35

	// Pass-5 Singularity high-res contour-fitted river mesh covering x in [-24..44]
	// with 3D concentric eddy wake ripples & current flow lines around piers, waterwheel, waterfall & sampans!
	nx :: 960
	nz :: 280
	min_x: f32 = -24.0
	max_x: f32 = 44.0
	half_w: f32 = 8.5

	b_cx, b_rz, b_yaw := bridge_frame()
	boulders := make([dynamic]River_Boulder, 0, 96, context.temp_allocator)
	collect_river_boulders(&boulders)

	// Known static sampan & pier mooring anchors from data/world_props.json (retains 0-arg ABI)
	Sampan_Wake :: struct { x, z, scale, yaw: f32 }
	sampans := [2]Sampan_Wake{
		{12.5, 7.0, 1.10, 1.57},
		{17.0, 9.2, 0.95, 3.14},
	}

	s2_eddy :: proc(x, z, rx, rz, amp, k: f32) -> f32 {
		if abs(x) > 3.2 * rx || abs(z) > 3.2 * rz {
			return 0.0
		}
		u := x / rx
		v := z / rz
		r := math.sqrt(u * u + v * v + 0.0001)
		return amp * smoothstep(0.12, 0.48, r) * (1.0 - smoothstep(0.65, 3.2, r)) * math.sin(k * r - 0.65 * u)
	}

	bank_neg := make([]f32, nx + 1, context.temp_allocator)
	bank_pos := make([]f32, nx + 1, context.temp_allocator)
	for ix in 0 ..= nx {
		wx := lerp_f32(min_x, max_x, f32(ix) / f32(nx))
		cz := river_center_z(wx)
		bank_neg[ix] = river_bank_extent(wx, cz, -1.0, half_w, b_cx, b_rz, b_yaw)
		bank_pos[ix] = river_bank_extent(wx, cz,  1.0, half_w, b_cx, b_rz, b_yaw)
	}

	stride :: nx + 1
	ground_grid := make([]f32, (nx + 1) * (nz + 1), context.temp_allocator)
	reserve(&m.verts, (nx + 1) * (nz + 1) + 16384)
	reserve(&m.indices, nx * nz * 6 + 65536)

	for iz in 0 ..= nz {
		v_t := -1.0 + 2.0 * f32(iz) / f32(nz)
		u_abs := abs(v_t)
		// Concentrate water subdivisions smoothly toward both riverbanks for crisp shallow contour transitions
		edge_t := u_abs * (1.52 - 0.52 * u_abs)
		side: f32 = (v_t < 0.0) ? -1.0 : 1.0
		for ix in 0 ..= nx {
			wx := lerp_f32(min_x, max_x, f32(ix) / f32(nx))
			cz := river_center_z(wx)
			extent := (v_t < 0.0) ? bank_neg[ix] : bank_pos[ix]
			wz := cz + side * extent * edge_t

			ground_y := rendered_terrain_height(wx, wz, b_cx, b_rz, b_yaw)
			ground_grid[iz * stride + ix] = ground_y
			physical_depth := max(f32(0.0), water_y - ground_y)
			depth := physical_depth * smoothstep(0.0, 0.18, physical_depth)

			// 1. Organic wavy shoreline froth fading cleanly into damp banks (no hard uniform stripe!)
			wave_a := math.sin(wx * 2.17 + wz * 1.43)
			wave_b := math.sin(wx * 4.31 - wz * 2.61)
			variation := 0.50 + 0.30 * wave_a + 0.20 * wave_b
			foam_w := 0.28 + 0.24 * variation
			shore := 1.0 - smoothstep(0.02, foam_w, physical_depth)
			buried := 1.0 - smoothstep(water_y, -0.08, ground_y)
			foam := shore * buried * (0.56 + 0.34 * variation)

			// 2. Bridge abutment pier & cutwater foam collars
			lp := rot_y({wx - b_cx, 0, wz - b_rz}, -b_yaw)
			if abs(lp.x) < 6.0 && abs(lp.z) < 9.0 {
				for sz in ([2]f32{-1.0, 1.0}) {
					for sx in ([2]f32{-1.0, 1.0}) {
						pdx := (lp.x - sx * 2.55) / 1.15
						pdz := (lp.z - sz * 5.75) / 1.35
						pd := math.sqrt(pdx * pdx + pdz * pdz)
						foam = max(foam, (1.0 - smoothstep(0.68, 1.48, pd)) * 0.92)
					}
				}
			}

			// 3. Western waterfall plunge pool radial impact turbulence & downstream foam wake
			wf_dx := (wx - (-13.4)) / 3.8
			wf_dz := (wz - 6.35) / 2.8
			wf_d := math.sqrt(wf_dx * wf_dx + wf_dz * wf_dz)
			impact := 1.0 - smoothstep(0.12, 0.68, wf_d)
			plunge_ring := 1.0 - smoothstep(0.0, 0.20, abs(wf_d - 0.72))
			foam = max(foam, max(1.0 - smoothstep(0.45, 1.35, wf_d), impact * 0.98 + plunge_ring * 0.64))
			if wx > -13.5 && wx < -7.0 {
				wake_x := 1.0 - smoothstep(-13.5, -7.0, wx)
				wake_z := 1.0 - smoothstep(0.6, 2.9, abs(wz - river_center_z(wx)))
				foam = max(foam, wake_x * wake_z * 0.62)
			}

			// 4. Riverside mill waterwheel paddle churn & spreading downstream wake around {-3.6, -0.35, 5.30}
			wh_dx := wx + 3.60
			wh_dz := wz - 5.30
			wh_core := math.sqrt(wh_dx * wh_dx / 1.05 + wh_dz * wh_dz / 0.45)
			wh_spray := 1.0 - smoothstep(0.32, 1.45, wh_core)
			wh_wake := (1.0 - smoothstep(0.0, 3.4, wh_dx)) * smoothstep(-0.65, 0.15, wh_dx) * (1.0 - smoothstep(0.18, 1.18, abs(wh_dz)))
			foam = max(foam, max(wh_spray * 0.90, wh_wake * 0.74))

			// 5. Riverbank & shoal boulder contact foam rings
			for b in boulders {
				bdx := wx - b.x
				bdz := wz - b.z
				bd2 := bdx * bdx + bdz * bdz
				outer := b.r + 0.72
				if bd2 < outer * outer {
					bd := math.sqrt(bd2)
					foam = max(foam, (1.0 - smoothstep(b.r * 0.65, outer, bd)) * 0.80)
				}
			}

			// 6. Pass-5 3D concentric eddy wake ripples & current flow lines (bridge piers, wheel, waterfall, sampans & pilings)
			dy: f32 = 0.0
			dy += s2_eddy(wh_dx, wh_dz, 1.18, 0.84, 0.022, 10.5)
			dy += 0.0085 * wh_wake * math.sin(13.0 * wh_dz - 2.4 * wh_dx + 0.6 * wave_a)
			dy += s2_eddy(wx + 13.4, wz - 6.35, 2.45, 1.95, 0.018, 9.2)
			if abs(lp.x) < 7.2 && abs(lp.z) < 10.5 {
				for sz in ([2]f32{-1.0, 1.0}) {
					for sx in ([2]f32{-1.0, 1.0}) {
						dy += s2_eddy(lp.x - sx * 2.55, lp.z - sz * 5.75, 1.22, 1.38, 0.013, 11.0)
					}
				}
			}
			for sp_w in sampans {
				sc := (sp_w.scale > 0.05) ? sp_w.scale : 1.0
				q := rot_y({wx - sp_w.x, 0, wz - sp_w.z}, -sp_w.yaw) / sc
				if abs(q.x) < 6.5 && abs(q.z) < 9.5 {
					dy += s2_eddy(q.x, q.z, 0.86, 2.72, 0.009, 12.0)
					for lx_p in ([2]f32{-0.52, 0.52}) {
						for lz_p in ([3]f32{-1.12, 0.0, 1.12}) {
							dy += s2_eddy(q.x + 1.50 - lx_p, q.z + 0.35 - lz_p, 0.46, 0.46, 0.006, 6.4)
						}
					}
					// Subtle piling & hull waterline froth halo
					hull_r := math.sqrt((q.x / 0.82) * (q.x / 0.82) + (q.z / 2.55) * (q.z / 2.55))
					foam = max(foam, (1.0 - smoothstep(0.85, 1.32, hull_r)) * 0.42)
				}
			}
			dy += 0.0032 * math.sin(13.5 * (wz - cz) + 0.85 * wave_a - 0.72 * wx) * (1.0 - smoothstep(0.48, 0.94, u_abs))
			dy = clamp(dy, f32(-0.026), f32(0.026)) * smoothstep(0.06, 0.32, physical_depth)

			foam = clamp(foam, f32(0.0), f32(1.0))
			append(&m.verts, Vertex3D{{wx, water_y + dy, wz}, up_n, water_col, {depth, foam}})
		}
	}

	// Second grid pass: smooth central-difference wave normals (clamped gently upright so is_fall_water stays 0.0)
	for iz in 0 ..= nz {
		iz_m := max(iz - 1, 0)
		iz_p := min(iz + 1, nz)
		for ix in 0 ..= nx {
			ix_m := max(ix - 1, 0)
			ix_p := min(ix + 1, nx)
			dx_v := m.verts[iz * stride + ix_p].pos - m.verts[iz * stride + ix_m].pos
			dz_v := m.verts[iz_p * stride + ix].pos - m.verts[iz_m * stride + ix].pos
			raw_n := vec3_cross(dz_v, dx_v)
			if mesh_dot(raw_n, raw_n) > 1e-12 {
				wn := vec3_norm(raw_n)
				if wn.y < 0.0 {
					wn = -wn
				}
				if wn.y < 0.86 {
					wn = vec3_norm({wn.x * 0.5, 1.0, wn.z * 0.5})
				}
				m.verts[iz * stride + ix].normal = wn
			}
		}
	}

	for iz in 0 ..< nz {
		for ix in 0 ..< nx {
			g0 := ground_grid[iz * stride + ix]
			g1 := ground_grid[iz * stride + ix + 1]
			g2 := ground_grid[(iz + 1) * stride + ix + 1]
			g3 := ground_grid[(iz + 1) * stride + ix]
			if g0 > 0.16 && g1 > 0.16 && g2 > 0.16 && g3 > 0.16 {
				continue
			}
			i0 := u32(iz * stride + ix)
			i1 := i0 + 1
			i3 := u32((iz + 1) * stride + ix)
			i2 := i3 + 1
			append(&m.indices, i0, i3, i2, i0, i2, i1)
		}
	}

	// --- Translucent Millhouse Wooden Sluice Stream cascading onto rotating Waterwheel paddles ---
	{
		inlet := Vec3{-6.92, 3.265, 5.30}
		lip   := Vec3{-4.15, 3.105, 5.30}
		hit   := Vec3{-3.58, 2.020, 5.30}

		run_n  :: 24
		fall_n :: 32
		across :: 16
		row    :: across + 1
		base := u32(len(m.verts))

		for i in 0 ..= run_n + fall_n {
			p: Vec3
			tangent: Vec3
			half_width: f32 = 0.145
			foam: f32 = 0.14
			depth: f32 = 0.12

			if i <= run_n {
				t := f32(i) / f32(run_n)
				p = lerp_vec3(inlet, lip, t)
				tangent = lip - inlet
				foam += 0.18 * t * t
			} else {
				t := f32(i - run_n) / f32(fall_n)
				dx := hit.x - lip.x
				dy := hit.y - lip.y
				slope := (lip.y - inlet.y) / max(lip.x - inlet.x, 0.01)
				vy := dx * slope
				p = lip + Vec3{dx * t, vy * t + (dy - vy) * t * t, 0}
				tangent = {dx, vy + 2.0 * (dy - vy) * t, 0}
				half_width *= 1.0 - 0.24 * t
				foam = 0.30 + 0.64 * t * t
				depth = 0.12 - 0.04 * t
			}

			n := vec3_norm({-tangent.y, tangent.x, 0})
			for j in 0 ..= across {
				u := 2.0 * f32(j) / f32(across) - 1.0
				v := p + Vec3{0, 0, u * half_width} + n * (0.012 * (1.0 - u * u))
				edge_f := 0.14 * u * u
				// Tilt edge normals gently outward so narrow translucent trough stream catches flowing whitewater glints
				vn := vec3_norm(n + Vec3{0, 0, u * 0.42})
				append(&m.verts, Vertex3D{v, vn, water_col, {depth, min(f32(1.0), foam + edge_f)}})
			}
		}

		for i in 0 ..< run_n + fall_n {
			for j in 0 ..< across {
				a := base + u32(i * row + j)
				b := a + u32(row)
				append(&m.indices, a, a + 1, b + 1, a, b + 1, b)
			}
		}

		// Pass-5 Singularity: 8 translucent water drip rivulets & detached droplets weeping from sluice plank seams
		s2_add_sluice_seam_drips(&m, water_col)
	}

	// --- Mountain Spring Basin: High-Res 144x48 Concentric Splash-Ripple Water Surface + Stream + Spillway ---
	spy := max(terrain_height(SPRING_POS.x, SPRING_POS.z), -0.35)
	sp_center := Vec3{SPRING_POS.x, spy + 0.625, SPRING_POS.z}
	impact_xz := Vec2{SPRING_POS.x - 0.05, SPRING_POS.z}
	sp_segs :: 144
	sp_rings :: 48
	sp_rad: f32 = 0.89

	sp_ripple_h :: proc(d: f32) -> f32 {
		env := smoothstep(0.02, 0.11, d) * (1.0 - smoothstep(0.16, 0.86, d))
		return 0.0085 * env * math.sin(d * (math.TAU / 0.19))
	}

	c_idx := u32(len(m.verts))
	c_d0 := math.sqrt((sp_center.x - impact_xz.x) * (sp_center.x - impact_xz.x) + (sp_center.z - impact_xz.y) * (sp_center.z - impact_xz.y))
	c_core := 1.0 - smoothstep(0.03, 0.24, c_d0)
	append(&m.verts, Vertex3D{sp_center + Vec3{0, sp_ripple_h(c_d0), 0}, up_n, water_col, {lerp_f32(0.36, 0.14, c_core), lerp_f32(0.14, 0.94, c_core)}})

	for ri in 1 ..= sp_rings {
		ft := f32(ri) / f32(sp_rings)
		rr := sp_rad * ft
		wall_edge := smoothstep(0.74, 0.89, rr)
		for s in 0 ..< sp_segs {
			a := f32(s) / f32(sp_segs) * math.TAU
			wx := sp_center.x + math.cos(a) * rr
			wz := sp_center.z + math.sin(a) * rr
			dx := wx - impact_xz.x
			dz := wz - impact_xz.y
			imp_d := math.sqrt(dx * dx + dz * dz)

			h := sp_ripple_h(imp_d)
			dh := (sp_ripple_h(imp_d + 0.005) - sp_ripple_h(max(imp_d - 0.005, 0.0))) / 0.010
			dir_x := (imp_d > 1e-4) ? (dx / imp_d) : 0.0
			dir_z := (imp_d > 1e-4) ? (dz / imp_d) : 0.0
			n := vec3_norm({-dir_x * dh, 1.0, -dir_z * dh})

			core := 1.0 - smoothstep(0.03, 0.24, imp_d)
			ring_f := 1.0 - smoothstep(0.015, 0.085, abs(imp_d - 0.165))
			crest := max(f32(0.0), h / 0.0085)
			depth_r := lerp_f32(0.36, 0.14, max(core, wall_edge * 0.65))
			foam_r := clamp(0.14 + core * 0.80 + ring_f * 0.52 + crest * 0.16 + wall_edge * 0.22, f32(0.12), f32(0.96))

			append(&m.verts, Vertex3D{{wx, sp_center.y + h, wz}, n, water_col, {depth_r, foam_r}})
		}
	}
	for s in 0 ..< sp_segs {
		sn := (s + 1) % sp_segs
		append(&m.indices, c_idx, c_idx + 1 + u32(sn), c_idx + 1 + u32(s))
	}
	for ri in 1 ..< sp_rings {
		r0 := c_idx + 1 + u32((ri - 1) * sp_segs)
		r1 := c_idx + 1 + u32(ri * sp_segs)
		for s in 0 ..< sp_segs {
			sn := (s + 1) % sp_segs
			append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
		}
	}

	// Translucent spring water runnel inside the open split-bamboo aqueduct + parabolic pouring jet into basin!
	{
		aq_hi := Vec3{SPRING_POS.x - 3.35, spy + 1.56, SPRING_POS.z - 0.55}
		aq_lo := Vec3{SPRING_POS.x - 0.62, spy + 0.96, SPRING_POS.z - 0.12}

		// Shallow gleaming water runnel gliding down inside the carved bamboo half-pipe
		ch_pts: [9]Vec3
		ch_rad: [9]f32
		for i in 0 ..< 9 {
			t := f32(i) / 8.0
			ch_pts[i] = lerp_vec3(aq_hi, aq_lo, t) + Vec3{0, -0.015, 0}
			ch_rad[i] = 0.036
		}
		add_translucent_stream_tube(&m, ch_pts[:], ch_rad[:], 7, water_col, 0.14, 0.22, 0.42)

		// Curved gravity-accelerated parabolic translucent stream from aq_lo -> {SPRING_POS.x - 0.05, spy + 0.585, SPRING_POS.z}
		jet_start := aq_lo + Vec3{-0.01, -0.018, 0.0}
		jet_end   := Vec3{SPRING_POS.x - 0.05, spy + 0.585, SPRING_POS.z}
		d_jet := jet_end - jet_start
		jet_pts: [16]Vec3
		jet_rad: [16]f32
		for i in 0 ..< 16 {
			t := f32(i) / 15.0
			// Parabolic free-fall curve matching bamboo exit slope
			y_curve := -0.095 * t + (d_jet.y + 0.095) * t * t
			jet_pts[i] = jet_start + Vec3{d_jet.x * t, y_curve, d_jet.z * t}
			jet_rad[i] = 0.038 - 0.011 * t + 0.010 * smoothstep(0.82, 1.0, t)
		}
		add_translucent_stream_tube(&m, jet_pts[:], jet_rad[:], 9, water_col, 0.14, 0.34, 0.92)
	}

	// Delicate translucent overflow trickle spilling over the carved front (+Z) stone spillway notch
	{
		sp_base := Vec3{SPRING_POS.x, spy, SPRING_POS.z}
		ov_gy := terrain_height(sp_base.x, sp_base.z + 1.41)
		ov_pts := [7]Vec3{
			sp_base + Vec3{0.0, 0.625, 0.85},
			sp_base + Vec3{0.0, 0.626, 0.99},
			sp_base + Vec3{0.0, 0.625, 1.15},
			sp_base + Vec3{0.0, 0.624, 1.34},
			sp_base + Vec3{0.0, 0.440, 1.38},
			sp_base + Vec3{0.0, 0.220, 1.40},
			sp_base + Vec3{0.0, ov_gy - spy - 0.025, 1.41},
		}
		ov_rad := [7]f32{0.032, 0.030, 0.028, 0.025, 0.020, 0.015, 0.012}
		add_translucent_stream_tube(&m, ov_pts[:], ov_rad[:], 7, water_col, 0.10, 0.38, 0.68)
	}

	// --- Village Square Stone Well: Deep Sheltered 64-Segment Freshwater Disc ---
	{
		wl_x: f32 = -0.5
		wl_z: f32 = 34.5
		wl_y := terrain_height(wl_x, wl_z)
		wl_c := Vec3{wl_x, wl_y + 0.44, wl_z}

		wl_segs :: 64
		wl_rings :: 8
		wl_col_in  := Vec4{0.160, 0.440, 0.460, MAT_WATER}
		wl_col_out := Vec4{0.122, 0.358, 0.390, MAT_WATER}

		wl_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{wl_c, up_n, water_col, {1.58, 0.09}})
		for ri in 1 ..= wl_rings {
			ft := f32(ri) / f32(wl_rings)
			rr := 0.63 * ft
			col_r := mix_vec4(wl_col_in, wl_col_out, ft * ft)
			col_r.w = MAT_WATER
			for s in 0 ..< wl_segs {
				a := f32(s) / f32(wl_segs) * math.TAU
				p := wl_c + Vec3{math.cos(a) * rr, 0.002 * math.sin(ft * math.TAU * 2.0), math.sin(a) * rr}
				append(&m.verts, Vertex3D{p, up_n, col_r, {1.58, 0.10}})
			}
		}
		for s in 0 ..< wl_segs {
			sn := (s + 1) % wl_segs
			append(&m.indices, wl_idx, wl_idx + 1 + u32(sn), wl_idx + 1 + u32(s))
		}
		for ri in 1 ..< wl_rings {
			r0 := wl_idx + 1 + u32((ri - 1) * wl_segs)
			r1 := wl_idx + 1 + u32(ri * wl_segs)
			for s in 0 ..< wl_segs {
				sn := (s + 1) % wl_segs
				append(&m.indices, r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r0 + u32(s), r1 + u32(sn), r1 + u32(s))
			}
		}
	}

	return m
}

// Glowing stylized XY unit Sun / Crescent Moon disc (mat_tag = 1.00).
build_sky_disc_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	segs :: 20
	col := Vec4{1.00, 0.95, 0.82, MAT_EMISSIVE}
	append(&m.verts, Vertex3D{{0, 0, 0}, {0, 0, 1}, col, {0.5, 0.5}})

	for i in 0 ..< segs {
		a := f32(i) / f32(segs) * math.TAU
		cx := math.cos(a)
		sy := math.sin(a)
		append(&m.verts, Vertex3D{{cx, sy, 0}, {cx, sy, 0}, col, {cx * 0.5 + 0.5, sy * 0.5 + 0.5}})
	}
	for i in 0 ..< segs {
		n := u32(1 + (i + 1) % segs)
		append(&m.indices, 0, u32(1 + i), n)
	}
	return m
}

// Soft layered valley mist ribbons hovering above the river gorge + sweeping Song-Dynasty
// silk-scroll mist veils wrapping organically around the Tier-0 & Tier-1 karst massif foundations!
build_mist_ribbons_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	mist_col := Vec4{0.86, 0.90, 0.88, MAT_MIST}

	Ribbon_Spec :: struct { z_off, y, x0, x1, half_w: f32, phase: f32 }
	ribbons := [7]Ribbon_Spec{
		{-4.5, 1.35, -36.0, 32.0, 2.8, 0.0},
		{ 0.0, 1.95, -40.0, 36.0, 3.4, 1.1},
		{ 4.8, 2.60, -34.0, 38.0, 2.9, 2.3},
		{-10.5, 3.10, -28.0, 28.0, 3.1, 0.7},
		{ 9.2, 1.65, -32.0, 30.0, 2.5, 3.4},
		{-19.0, 3.85, -36.0, 22.0, 3.2, 1.9},
		{ 16.5, 2.25, -24.0, 36.0, 2.4, 4.2},
	}

	// Pass-5 Singularity Song Cloud-Scroll Mist Ribbons (yunhai)
	reserve(&m.verts, 72000)
	reserve(&m.indices, 380000)

	U_MIST :: 128
	V_MIST :: 16
	for rb in ribbons {
		p := rb.phase
		base := u32(len(m.verts))
		for i in 0 ..= U_MIST {
			t := f32(i) / f32(U_MIST)
			a := math.TAU * t
			e := max(math.sin(math.PI * t), f32(0.0))
			billow := 0.58 * math.sin(3.0 * a + p) + 0.29 * math.sin(7.0 * a - 1.3 * p) + 0.13 * math.cos(13.0 * a + p)
			x := lerp_f32(rb.x0, rb.x1, t)
			w := rb.half_w * e * math.sqrt(e) * (1.0 + 0.12 * billow)
			z_c := river_center_z(x) + rb.z_off + 1.4 * math.cos(4.2 * t + p)
			y_b := rb.y + 0.26 * math.sin(5.0 * t + p)
			for j in 0 ..= V_MIST {
				v := f32(j) / f32(V_MIST)
				q := 2.0 * v - 1.0
				edge := q * q * q * q
				curl := edge * math.sin(5.0 * a + 2.6 * q + p)
				scroll := math.cos(4.0 * a + 3.8 * q + 1.2 * billow + p)
				z := z_c + w * (q + 0.035 * curl)
				y := y_b + e * (0.08 * q + 0.21 * billow + 0.16 * curl + 0.09 * scroll * (1.0 - q * q))
				append(&m.verts, Vertex3D{{x, y, z}, {0, 1, 0}, mist_col, {t, v}})
			}
		}
		for i in 0 ..< U_MIST {
			for j in 0 ..< V_MIST {
				k := base + u32(i * (V_MIST + 1) + j)
				h := k + u32(V_MIST + 1)
				if i > 0 {
					append(&m.indices, k, k + 1, h + 1)
				}
				if i < U_MIST - 1 {
					append(&m.indices, k, h + 1, h)
				}
			}
		}

		// Secondary elevated gossamer cloud-scroll crest drifting softly above each valley ribbon
		U2 :: 96
		V2 :: 12
		p2 := rb.phase + 1.75
		col2 := Vec4{0.90, 0.93, 0.91, MAT_MIST}
		base2 := u32(len(m.verts))
		for i in 0 ..= U2 {
			t := f32(i) / f32(U2)
			a := math.TAU * t
			e := max(math.sin(math.PI * t), f32(0.0))
			billow := 0.55 * math.sin(4.0 * a + p2) + 0.30 * math.cos(9.0 * a - p2)
			x := lerp_f32(rb.x0 * 0.94, rb.x1 * 0.94, t)
			w := rb.half_w * 0.72 * e * math.sqrt(e) * (1.0 + 0.16 * billow)
			z_c := river_center_z(x) + rb.z_off + 1.15 * math.sin(3.7 * t + p2)
			y_b := rb.y + 0.52 + 0.34 * math.cos(4.4 * t + p2)
			for j in 0 ..= V2 {
				v := f32(j) / f32(V2)
				q := 2.0 * v - 1.0
				curl := (q * q * q * q) * math.sin(6.0 * a + 2.4 * q + p2)
				z := z_c + w * (q + 0.04 * curl)
				y := y_b + e * (0.12 * q + 0.24 * billow + 0.14 * curl)
				append(&m.verts, Vertex3D{{x, y, z}, {0, 1, 0}, col2, {t, v}})
			}
		}
		for i in 0 ..< U2 {
			for j in 0 ..< V2 {
				k := base2 + u32(i * (V2 + 1) + j)
				h := k + u32(V2 + 1)
				if i > 0 {
					append(&m.indices, k, k + 1, h + 1)
				}
				if i < U2 - 1 {
					append(&m.indices, k, h + 1, h)
				}
			}
		}
	}

	// Layered Song-scroll vertical silk mist curtains cradling Tier-0, Tier-1 & Tier-2 massif lower slopes
	// so broadened mountain ridges float with authentic Qianli Jiangshan Tu depth separation!
	Veil_Spec :: struct { r, a0, a1, y_mid, half_h: f32, col: Vec4, phase: f32 }
	veils := [16]Veil_Spec{
		// Tier-0 foreground mountain-base celadon-azure veils cradling broadened shoulders (r = 58..66m)
		{60.0, -2.65, -1.20,  6.8, 4.8, {0.74, 0.84, 0.84, MAT_MIST}, 0.3},
		{64.0, -1.60, -0.15,  7.4, 5.4, {0.78, 0.86, 0.84, MAT_MIST}, 1.4},
		{62.0, -0.55,  0.75,  6.5, 4.8, {0.76, 0.85, 0.84, MAT_MIST}, 2.5},
		{65.0,  0.45,  1.85,  6.8, 4.8, {0.78, 0.86, 0.85, MAT_MIST}, 3.6},
		{60.0,  1.55,  2.95,  6.4, 4.6, {0.76, 0.84, 0.85, MAT_MIST}, 4.7},
		{58.0,  2.55,  3.95,  7.2, 5.0, {0.74, 0.83, 0.84, MAT_MIST}, 5.8},
		// Tier-1 mid-range waist veils floating between near & middle broadened karst massifs (r = 88..96m)
		{90.0, -2.95, -1.50, 14.0, 7.2, {0.80, 0.88, 0.88, MAT_MIST}, 0.8},
		{94.0, -1.95, -0.40, 15.2, 7.8, {0.82, 0.89, 0.88, MAT_MIST}, 1.9},
		{92.0, -0.85,  0.65, 13.8, 7.2, {0.80, 0.88, 0.87, MAT_MIST}, 3.1},
		{94.0,  0.35,  1.75, 13.5, 7.0, {0.82, 0.89, 0.88, MAT_MIST}, 4.2},
		{90.0,  1.45,  2.85, 14.0, 7.2, {0.80, 0.88, 0.88, MAT_MIST}, 5.3},
		{88.0,  2.55,  3.70, 14.8, 7.4, {0.80, 0.88, 0.88, MAT_MIST}, 0.4},
		// Tier-2 high-horizon silk haze bands separating middle & distant blue-green massifs (r = 132..138m)
		{134.0, -2.60, -0.90, 20.5, 8.6, {0.83, 0.90, 0.90, MAT_MIST}, 1.1},
		{136.0, -1.10,  0.55, 19.8, 8.4, {0.84, 0.90, 0.90, MAT_MIST}, 2.7},
		{136.0,  0.40,  2.05, 19.2, 8.2, {0.83, 0.90, 0.90, MAT_MIST}, 4.1},
		{132.0,  1.85,  3.50, 20.0, 8.4, {0.83, 0.90, 0.90, MAT_MIST}, 5.4},
	}

	for vl in veils {
		p := vl.phase
		base_v := u32(len(m.verts))
		for i in 0 ..= U_MIST {
			t := f32(i) / f32(U_MIST)
			a := math.TAU * t
			e := max(math.sin(math.PI * t), f32(0.0))
			ang := lerp_f32(vl.a0, vl.a1, t)
			billow := 0.58 * math.sin(3.0 * a + p) + 0.29 * math.sin(7.0 * a - 1.3 * p) + 0.13 * math.cos(13.0 * a + p)
			yc := vl.y_mid + vl.half_h * (0.24 * math.sin(1.5 * a + p) + 0.075 * e * billow)
			in_n := vec3_norm({-math.cos(ang), 0.14, -math.sin(ang)})
			ca, sa := math.cos(ang), math.sin(ang)
			for j in 0 ..= V_MIST {
				v := f32(j) / f32(V_MIST)
				q := 2.0 * v - 1.0
				edge := q * q * q * q
				curl := edge * math.sin(5.0 * a + 2.6 * q + p)
				scroll := math.cos(4.0 * a + 3.8 * q + 1.2 * billow + p)
				r_w := vl.r + 3.2 * math.sin(a + p) - 2.4 * e + e * (1.15 * billow + 0.85 * curl + 0.48 * scroll)
				yy := yc + vl.half_h * (0.55 + 0.45 * e) * (q + 0.055 * e * curl)
				append(&m.verts, Vertex3D{{r_w * ca, yy, r_w * sa}, in_n, vl.col, {t, v}})
			}
		}
		for i in 0 ..< U_MIST {
			for j in 0 ..< V_MIST {
				k := base_v + u32(i * (V_MIST + 1) + j)
				h := k + u32(V_MIST + 1)
				append(&m.indices, k, h, h + 1, k, h + 1, k + 1)
			}
		}
	}

	return m
}

// Sculpted 3D miniature luminous firefly beetles hovering near pines, overlook & river gorge (MAT_EMISSIVE = 1.00).
build_fireflies_mesh :: proc() -> Mesh_Data {
	m: Mesh_Data
	count :: 32
	reserve(&m.verts, 42000)
	reserve(&m.indices, 88000)

	anchors := [8]Vec2{
		{8.2, -19.5},
		{OVERLOOK_POS.x, OVERLOOK_POS.z},
		{-6.5, -8.5},
		{-8.0, -11.0},
		{-6.5, 1.5},
		{0.5, 8.0},
		{9.5, 15.5},
		{5.5, -34.0},
	}

	for i in 0 ..< count {
		fi := f32(i)
		anc := anchors[i % len(anchors)]
		ang := fi * 2.399963
		rad := 1.1 + math.mod(fi * 1.73, 4.4)
		fx := anc.x + math.cos(ang) * rad
		fz := anc.y + math.sin(ang) * rad
		fy := terrain_height(fx, fz) + 0.9 + math.mod(fi * 0.67, 2.5)
		r: f32 = 0.048 + math.mod(fi * 0.017, 0.028)

		col: Vec4
		switch i % 3 {
		case 0: col = {1.00, 0.80, 0.30, MAT_EMISSIVE}
		case 1: col = {1.00, 0.56, 0.18, MAT_EMISSIVE}
		case 2: col = {0.82, 0.98, 0.48, MAT_EMISSIVE}
		}

		s2_emit_firefly_beetle(&m, {fx, fy, fz}, fi, r, col)
	}
	return m
}


// =========================================================================
// TEAM Z2 PASS-4 SHARED ARCHITECTURAL HELPERS (APPEND-ONLY)
// =========================================================================

// Degenerate-safe flat-shaded oriented triangle with guaranteed outward winding.
z2_emit_tri_flat :: proc(m: ^Mesh_Data, a, b, c, expected_n: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a)
	l2 := mesh_dot(raw, raw)
	if !(l2 > 1e-18) {
		return
	}
	n := raw / math.sqrt(l2)
	if mesh_dot(n, expected_n) < 0 {
		n = -n
		add_tri_normals(m, a, c, b, n, n, n, col)
	} else {
		add_tri_normals(m, a, b, c, n, n, n, col)
	}
}

// Degenerate-safe flat-shaded oriented quad with guaranteed outward winding.
z2_emit_quad_flat :: proc(m: ^Mesh_Data, a, b, c, d, expected_n: Vec3, col: Vec4) {
	raw := vec3_cross(b - a, c - a) + vec3_cross(c - a, d - a)
	l2 := mesh_dot(raw, raw)
	if !(l2 > 1e-18) {
		return
	}
	n := raw / math.sqrt(l2)
	if mesh_dot(n, expected_n) < 0 {
		n = -n
		add_quad_normals(m, a, d, c, b, n, n, n, n, col)
	} else {
		add_quad_normals(m, a, b, c, d, n, n, n, n, col)
	}
}

// Degenerate-safe oriented box prism defined by center, orthonormal axes (ax_u, ax_v, ax_w), and full extents (w, h, t).
z2_emit_oriented_prism :: proc(
	m: ^Mesh_Data,
	center, ax_u, ax_v, ax_w: Vec3,
	w, h, t: f32,
	col: Vec4,
) {
	hu := ax_u * (w * 0.5)
	hv := ax_v * (h * 0.5)
	hw := ax_w * (t * 0.5)
	c0 := center - hu - hv - hw
	c1 := center + hu - hv - hw
	c2 := center + hu + hv - hw
	c3 := center - hu + hv - hw
	c4 := center - hu - hv + hw
	c5 := center + hu - hv + hw
	c6 := center + hu + hv + hw
	c7 := center - hu + hv + hw
	z2_emit_quad_flat(m, c4, c5, c6, c7,  ax_w, col)
	z2_emit_quad_flat(m, c1, c0, c3, c2, -ax_w, col)
	z2_emit_quad_flat(m, c5, c1, c2, c6,  ax_u, col)
	z2_emit_quad_flat(m, c0, c4, c7, c3, -ax_u, col)
	z2_emit_quad_flat(m, c7, c6, c2, c3,  ax_v, col)
	z2_emit_quad_flat(m, c0, c1, c5, c4, -ax_v, col)
}

// Single-pole indexed smooth ellipsoid (zero collapsed polar quads, analytic inverse-radius normals).
z2_emit_ellipsoid :: proc(
	m: ^Mesh_Data,
	center, radii: Vec3,
	yaw: f32,
	lat_bands, lon_segs: int,
	col: Vec4,
) {
	if lat_bands < 2 || lon_segs < 3 {
		return
	}
	if radii.x < 1e-5 || radii.y < 1e-5 || radii.z < 1e-5 {
		return
	}
	inv_r2 := Vec3{1.0 / (radii.x * radii.x), 1.0 / (radii.y * radii.y), 1.0 / (radii.z * radii.z)}
	rings := lat_bands - 1

	sp_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0, -radii.y, 0}, {0, -1, 0}, col, {0.5, 0.0}})
	np_idx := u32(len(m.verts))
	append(&m.verts, Vertex3D{center + Vec3{0,  radii.y, 0}, {0,  1, 0}, col, {0.5, 1.0}})

	ring_base := u32(len(m.verts))
	for r in 0 ..< rings {
		phi := -math.PI * 0.5 + math.PI * f32(r + 1) / f32(lat_bands)
		sy, cy := math.sin(phi), math.cos(phi)
		for s in 0 ..< lon_segs {
			a := math.TAU * f32(s) / f32(lon_segs)
			loc := Vec3{math.cos(a) * cy * radii.x, sy * radii.y, math.sin(a) * cy * radii.z}
			nrm := vec3_norm(rot_y({loc.x * inv_r2.x, loc.y * inv_r2.y, loc.z * inv_r2.z}, yaw))
			append(&m.verts, Vertex3D{center + rot_y(loc, yaw), nrm, col, {f32(s) / f32(lon_segs), f32(r + 1) / f32(lat_bands)}})
		}
	}

	st := u32(lon_segs)
	// South pole fan
	for s in 0 ..< lon_segs {
		sn := (s + 1) % lon_segs
		a0 := ring_base + u32(s)
		a1 := ring_base + u32(sn)
		pa0 := m.verts[a0].pos
		pa1 := m.verts[a1].pos
		ps := m.verts[sp_idx].pos
		cr := vec3_cross(pa0 - ps, pa1 - ps)
		if mesh_dot(cr, cr) > 1e-18 {
			if mesh_dot(cr, {0, -1, 0}) >= 0 {
				append(&m.indices, sp_idx, a0, a1)
			} else {
				append(&m.indices, sp_idx, a1, a0)
			}
		}
	}
	// Interior latitude strips
	for r in 0 ..< rings - 1 {
		r0 := ring_base + u32(r) * st
		r1 := ring_base + u32(r + 1) * st
		for s in 0 ..< lon_segs {
			sn := (s + 1) % lon_segs
			ia := r0 + u32(s)
			ib := r0 + u32(sn)
			ic := r1 + u32(sn)
			id := r1 + u32(s)
			pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
			nref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
			c0 := vec3_cross(pb - pa, pc - pa)
			if mesh_dot(c0, c0) > 1e-18 {
				if mesh_dot(c0, nref) >= 0 {
					append(&m.indices, ia, ib, ic)
				} else {
					append(&m.indices, ia, ic, ib)
				}
			}
			c1 := vec3_cross(pc - pa, pd - pa)
			if mesh_dot(c1, c1) > 1e-18 {
				if mesh_dot(c1, m.verts[ia].normal + m.verts[ic].normal + m.verts[id].normal) >= 0 {
					append(&m.indices, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic)
				}
			}
		}
	}
	// North pole fan
	top_r := ring_base + u32(rings - 1) * st
	for s in 0 ..< lon_segs {
		sn := (s + 1) % lon_segs
		b0 := top_r + u32(s)
		b1 := top_r + u32(sn)
		pb0 := m.verts[b0].pos
		pb1 := m.verts[b1].pos
		pn := m.verts[np_idx].pos
		cr := vec3_cross(pb1 - pn, pb0 - pn)
		if mesh_dot(cr, cr) > 1e-18 {
			if mesh_dot(cr, {0, 1, 0}) >= 0 {
				append(&m.indices, np_idx, b1, b0)
			} else {
				append(&m.indices, np_idx, b0, b1)
			}
		}
	}
}

// Pierced wooden cloud-scroll eave arch (gualuo fretwork) anchored under an eave midpoint `o`.
// +Y up, +Z outward, local X spans [-span*0.5, +span*0.5].
z2_add_carved_gualuo_fretwork :: proc(m: ^Mesh_Data, o: Vec3, yaw, span: f32) {
	if span < 1.20 {
		return
	}
	s := span / 2.40
	W := Vec4{0.245, 0.112, 0.052, MAT_WOOD}
	D := Vec4{0.153, 0.065, 0.031, MAT_WOOD}
	G := Vec4{0.560, 0.295, 0.105, MAT_WOOD}

	P :: proc(o: Vec3, yaw: f32, q: Vec3) -> Vec3 {
		return o + rot_y(q, yaw)
	}

	emit_ribbon :: proc(m: ^Mesh_Data, o: Vec3, yaw: f32, pts: []Vec3, hw, hd: f32, col: Vec4) {
		n := len(pts) - 1
		if n < 1 {
			return
		}
		rings := make([][4]Vec3, n + 1, context.temp_allocator)
		wctrs := make([]Vec3, n + 1, context.temp_allocator)
		Z := Vec3{0, 0, 1}
		for i in 0 ..= n {
			dp := pts[min(i + 1, n)] - pts[max(i - 1, 0)]
			dl2 := mesh_dot(dp, dp)
			T := (dl2 > 1e-12) ? (dp / math.sqrt(dl2)) : Vec3{1, 0, 0}
			B := Vec3{-T.y, T.x, 0}
			bl2 := mesh_dot(B, B)
			B = (bl2 > 1e-12) ? (B / math.sqrt(bl2)) : Vec3{0, 1, 0}
			c := pts[i]
			wctrs[i] = P(o, yaw, c)
			rings[i][0] = P(o, yaw, c - B * hw - Z * hd)
			rings[i][1] = P(o, yaw, c + B * hw - Z * hd)
			rings[i][2] = P(o, yaw, c + B * hw + Z * hd)
			rings[i][3] = P(o, yaw, c - B * hw + Z * hd)
		}
		for i in 0 ..< n {
			cm := (wctrs[i] + wctrs[i + 1]) * 0.5
			for j in 0 ..< 4 {
				h := (j + 1) % 4
				qa, qb, qc, qd := rings[i][j], rings[i][h], rings[i + 1][h], rings[i + 1][j]
				out_n := vec3_norm((qa + qb + qc + qd) * 0.25 - cm)
				z2_emit_quad_flat(m, qa, qb, qc, qd, out_n, col)
			}
		}
		t_start := vec3_norm(wctrs[0] - wctrs[1])
		t_end   := vec3_norm(wctrs[n] - wctrs[n - 1])
		z2_emit_quad_flat(m, rings[0][0], rings[0][3], rings[0][2], rings[0][1], t_start, col)
		z2_emit_quad_flat(m, rings[n][0], rings[n][1], rings[n][2], rings[n][3], t_end, col)
	}

	// 1. Upper carved dark-cedar rail
	add_beveled_box(m, P(o, yaw, {0, -0.038 * s, 0}), Vec3{2.40, 0.076, 0.092} * s, yaw, 0.008 * s, D)

	// 2. Sweeping parabolic arched ribbon (64 segments)
	ARCH_N :: 64
	arch_pts: [ARCH_N + 1]Vec3
	for i in 0 ..= ARCH_N {
		t := f32(i) / f32(ARCH_N)
		x := 2.34 * t - 1.17
		xr := x / 1.17
		y := -0.298 - 0.225 * xr * xr
		arch_pts[i] = {x * s, y * s, 0}
	}
	emit_ribbon(m, o, yaw, arch_pts[:], 0.034 * s, 0.035 * s, W)

	// 3. Six pierced carved cloud-scroll curls & anchoring timber stems
	CURL_N :: 40
	curl_pts: [CURL_N + 1]Vec3
	for k in 0 ..< 6 {
		cx := -0.975 + 0.390 * f32(k)
		q := (k % 2 == 0) ? f32(1.0) : f32(-1.0)
		xr := cx / 1.17
		a_drop := 0.298 + 0.225 * xr * xr
		for i in 0 ..= CURL_N {
			t := f32(i) / f32(CURL_N)
			theta := f32(1.57079633) + q * f32(8.79645943) * t
			r := 0.151 - 0.119 * t
			lx := cx + r * math.cos(theta)
			ly := -(a_drop + 0.076) * 0.5 + (a_drop - 0.076) * 0.5 * (r / 0.151) * math.sin(theta)
			curl_pts[i] = {lx * s, ly * s, 0}
		}
		emit_ribbon(m, o, yaw, curl_pts[:], 0.011 * s, 0.023 * s, G)

		stem_h := max(a_drop - 0.075, f32(0.04))
		add_beveled_box(
			m,
			P(o, yaw, {cx * s, (-0.075 - stem_h * 0.5) * s, -0.019 * s}),
			Vec3{0.024, stem_h, 0.032} * s,
			yaw,
			0.003 * s,
			W,
		)
	}
}

// Sichuan dark-cedar chuan-dou timber post-and-tie wall frame with projecting mortise tenons,
// grounded foot collars, and diagonal upper knee-braces. `o` is finished wall bottom midpoint, +Z outward.
z2_add_chuan_dou_frame :: proc(m: ^Mesh_Data, o: Vec3, yaw, span, height: f32, bays: int) {
	if height < 1.60 || bays < 1 || bays > 8 {
		return
	}
	b := span / f32(bays)
	if b < 0.72 {
		return
	}
	W := Vec4{0.245, 0.112, 0.052, MAT_WOOD}
	D := Vec4{0.153, 0.065, 0.031, MAT_WOOD}
	G := Vec4{0.560, 0.295, 0.105, MAT_WOOD}

	P :: proc(o: Vec3, yaw: f32, q: Vec3) -> Vec3 {
		return o + rot_y(q, yaw)
	}

	ties := [3]f32{0.145, 0.72 * height, height - 0.095}
	for ty in ties {
		add_beveled_box(m, P(o, yaw, {0, ty, 0}), {span + 0.032, 0.105, 0.096}, yaw, 0.007, D)
	}

	ax_n := rot_y({0, 0, 1}, yaw)
	for i in 0 ..= bays {
		x := -span * 0.5 + f32(i) * b
		add_beveled_box(m, P(o, yaw, {x, height * 0.5, 0}), {0.116, height, 0.126}, yaw, 0.009, W)
		add_beveled_box(m, P(o, yaw, {x, 0.065, 0}), {0.144, 0.130, 0.148}, yaw, 0.008, D)
		for ty in ties {
			add_beveled_box(m, P(o, yaw, {x, ty, 0.070}), {0.061, 0.049, 0.028}, yaw, 0.004, G)
		}
	}

	// Diagonal cedar knee-braces tying posts into the top eave tie-beam across every bay
	kb_reach := min(0.32 * b, f32(0.36))
	kb_y0 := max(ties[1] + 0.10, ties[2] - kb_reach * 1.10)
	kb_y1 := ties[2] - 0.025
	for i in 0 ..< bays {
		xl := -span * 0.5 + f32(i) * b
		xr := xl + b
		for pair in ([2][2]Vec3{
			{P(o, yaw, {xl + 0.040, kb_y0, 0.005}), P(o, yaw, {xl + 0.040 + kb_reach, kb_y1, 0.005})},
			{P(o, yaw, {xr - 0.040, kb_y0, 0.005}), P(o, yaw, {xr - 0.040 - kb_reach, kb_y1, 0.005})},
		}) {
			dv := pair[1] - pair[0]
			dl2 := mesh_dot(dv, dv)
			if dl2 < 1e-6 {
				continue
			}
			dl := math.sqrt(dl2)
			ax_t := dv / dl
			ax_v := vec3_norm(vec3_cross(ax_n, ax_t))
			z2_emit_oriented_prism(m, (pair[0] + pair[1]) * 0.5, ax_t, ax_v, ax_n, dl, 0.074, 0.064, W)
		}
	}
}

// Gently wind-rippled hanging Qing tea-shop cloth banner (pennant) with raised 3D brush tea glyph
// and 32 wind-fluttering jagged silk fringe strips mounted on a tilted bamboo pole & carved wall bracket.
z2_add_cloth_pennant :: proc(
	m: ^Mesh_Data,
	base: Vec3,
	yaw, side, wall_w, z_off, phase: f32,
	field_col: Vec4,
	mount_y := f32(2.685),
) {
	y_shift := mount_y - 2.685
	I := Vec4{0.082, 0.153, 0.265, MAT_MATTE}
	R := Vec4{0.685, 0.112, 0.056, MAT_MATTE}
	C := Vec4{0.915, 0.794, 0.557, MAT_MATTE}
	W := Vec4{0.265, 0.119, 0.054, MAT_WOOD}
	B := Vec4{0.638, 0.454, 0.211, MAT_BAMBOO}
	H := Vec4{0.694, 0.533, 0.324, MAT_MATTE}
	stripe_col := (field_col.x > 0.4) ? I : R

	P :: proc(base: Vec3, yaw, side, wall_w, z_off, y_shift, a, b, c: f32) -> Vec3 {
		return base + rot_y({side * (0.5 * wall_w + a), b + y_shift, z_off + c}, yaw)
	}

	// Generic twist-free elliptical sweep along centerline with capped ends & verified outward normals.
	emit_sweep :: proc(m: ^Mesh_Data, ctr: []Vec3, rx, ry: []f32, segs: int, col: Vec4) {
		n := len(ctr)
		if n < 2 || segs < 3 {
			return
		}
		t0 := vec3_norm(ctr[1] - ctr[0])
		ref := (abs(t0.y) < 0.85) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
		E := vec3_norm(vec3_cross(t0, ref))
		J := vec3_cross(t0, E)

		start := u32(len(m.verts))
		prev_t := t0
		e_first, j_first: Vec3
		e_last, j_last, t_last: Vec3
		for i in 0 ..< n {
			dp := ctr[min(i + 1, n - 1)] - ctr[max(i - 1, 0)]
			dl2 := mesh_dot(dp, dp)
			T := (dl2 > 1e-12) ? (dp / math.sqrt(dl2)) : prev_t
			if i > 0 {
				ep := E - T * mesh_dot(E, T)
				if mesh_dot(ep, ep) > 1e-10 {
					E = vec3_norm(ep)
				} else {
					rf := (abs(T.y) < 0.85) ? Vec3{0, 1, 0} : Vec3{1, 0, 0}
					E = vec3_norm(vec3_cross(T, rf))
				}
				J = vec3_cross(T, E)
			}
			if i == 0 {
				e_first = E
				j_first = J
			}
			if i == n - 1 {
				e_last = E
				j_last = J
				t_last = T
			}
			rxi := max(rx[i], f32(0.0008))
			ryi := max(ry[i], f32(0.0008))
			for s in 0 ..< segs {
				th := math.TAU * f32(s) / f32(segs)
				ct, st := math.cos(th), math.sin(th)
				pos := ctr[i] + E * (rxi * ct) + J * (ryi * st)
				nrm := vec3_norm(E * (ct / rxi) + J * (st / ryi))
				append(&m.verts, Vertex3D{pos, nrm, col, {f32(s) / f32(segs), f32(i) / f32(n - 1)}})
			}
			prev_t = T
		}
		st := u32(segs)
		for i in 0 ..< n - 1 {
			r0 := start + u32(i) * st
			r1 := start + u32(i + 1) * st
			for s in 0 ..< segs {
				sn := (s + 1) % segs
				ia, ib, ic, id := r0 + u32(s), r0 + u32(sn), r1 + u32(sn), r1 + u32(s)
				pa, pb, pc, pd := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos, m.verts[id].pos
				nref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
				c0 := vec3_cross(pb - pa, pc - pa)
				if mesh_dot(c0, c0) > 1e-18 {
					if mesh_dot(c0, nref) >= 0 {
						append(&m.indices, ia, ib, ic)
					} else {
						append(&m.indices, ia, ic, ib)
					}
				}
				c1 := vec3_cross(pc - pa, pd - pa)
				if mesh_dot(c1, c1) > 1e-18 {
					if mesh_dot(c1, m.verts[ia].normal + m.verts[ic].normal + m.verts[id].normal) >= 0 {
						append(&m.indices, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic)
					}
				}
			}
		}
		// Start cap (-t0) and End cap (+t_last) with separate flat vertices
		for s in 0 ..< segs {
			sn := (s + 1) % segs
			a0 := math.TAU * f32(s) / f32(segs)
			a1 := math.TAU * f32(sn) / f32(segs)
			p0 := ctr[0] + e_first * (rx[0] * math.cos(a0)) + j_first * (ry[0] * math.sin(a0))
			p1 := ctr[0] + e_first * (rx[0] * math.cos(a1)) + j_first * (ry[0] * math.sin(a1))
			z2_emit_tri_flat(m, ctr[0], p1, p0, -t0, col)
			q0 := ctr[n - 1] + e_last * (rx[n - 1] * math.cos(a0)) + j_last * (ry[n - 1] * math.sin(a0))
			q1 := ctr[n - 1] + e_last * (rx[n - 1] * math.cos(a1)) + j_last * (ry[n - 1] * math.sin(a1))
			z2_emit_tri_flat(m, ctr[n - 1], q0, q1, t_last, col)
		}
	}

	// 1. Dark walnut wall shoe (embedded 0.015m into wall) & carved cubic-Bezier knee brace
	add_beveled_box(m, P(base, yaw, side, wall_w, z_off, y_shift, 0.065, 2.685, 0), {0.16, 0.49, 0.19}, yaw, 0.014, W)
	{
		KN :: 24
		k_ctr: [KN + 1]Vec3
		k_rx:  [KN + 1]f32
		k_ry:  [KN + 1]f32
		k0 := P(base, yaw, side, wall_w, z_off, y_shift, 0.10, 2.49, 0)
		k1 := P(base, yaw, side, wall_w, z_off, y_shift, 0.35, 2.51, 0)
		k2 := P(base, yaw, side, wall_w, z_off, y_shift, 0.22, 2.81, 0)
		k3 := P(base, yaw, side, wall_w, z_off, y_shift, 0.51, 2.91, 0)
		for i in 0 ..= KN {
			t := f32(i) / f32(KN)
			k_ctr[i] = cubic_bezier(k0, k1, k2, k3, t)
			k_rx[i] = 0.043 + 0.009 * math.sin(math.PI * t)
			k_ry[i] = 0.055
		}
		emit_sweep(m, k_ctr[:], k_rx[:], k_ry[:], 12, W)
	}

	// 2. Tilted tapered bamboo pole (36 spans x 20 sectors) + 5 bamboo node rings + 5-turn hemp lashing
	pole_pt :: proc(base: Vec3, yaw, side, wall_w, z_off, y_shift, t: f32) -> Vec3 {
		return base + rot_y({side * (0.5 * wall_w + 0.095 + 1.46 * t), 2.845 + 0.225 * t + y_shift, z_off}, yaw)
	}
	{
		PN :: 36
		p_ctr: [PN + 1]Vec3
		p_rad: [PN + 1]f32
		for i in 0 ..= PN {
			t := f32(i) / f32(PN)
			p_ctr[i] = pole_pt(base, yaw, side, wall_w, z_off, y_shift, t)
			p_rad[i] = 0.031 - 0.012 * t
		}
		emit_sweep(m, p_ctr[:], p_rad[:], p_rad[:], 20, B)

		// 5 sculpted bamboo node rings
		for nt in ([5]f32{0.16, 0.34, 0.52, 0.70, 0.88}) {
			n_ctr: [7]Vec3
			n_rad: [7]f32
			pr := 0.031 - 0.012 * nt
			dt_half := f32(0.011 / 1.477)
			for j in 0 ..= 6 {
				q := f32(j) / 6.0
				tt := nt + (2.0 * q - 1.0) * dt_half
				n_ctr[j] = pole_pt(base, yaw, side, wall_w, z_off, y_shift, tt)
				n_rad[j] = pr + 0.001 + 0.005 * math.sin(math.PI * q)
			}
			emit_sweep(m, n_ctr[:], n_rad[:], n_rad[:], 20, B)
		}

		// 5-turn coiled hemp pole lashing near bracket junction
		p_dir := vec3_norm(p_ctr[PN] - p_ctr[0])
		p_u := vec3_norm(vec3_cross(p_dir, rot_y({0, 0, 1}, yaw)))
		p_v := vec3_cross(p_dir, p_u)
		LN :: 100
		l_ctr: [LN + 1]Vec3
		l_rad: [LN + 1]f32
		for i in 0 ..= LN {
			q := f32(i) / f32(LN)
			tt := 0.09 + 0.075 * q
			ang := math.TAU * 5.0 * q
			l_ctr[i] = pole_pt(base, yaw, side, wall_w, z_off, y_shift, tt) + (p_u * math.cos(ang) + p_v * math.sin(ang)) * 0.033
			l_rad[i] = 0.0035
		}
		emit_sweep(m, l_ctr[:], l_rad[:], l_rad[:], 8, H)

		// 7 hemp suspension torus rings attaching cloth top hem to tilted bamboo pole
		for k in 0 ..< 7 {
			tt := 0.355 + 0.096 * f32(k)
			tc := pole_pt(base, yaw, side, wall_w, z_off, y_shift, tt)
			t_start := u32(len(m.verts))
			TM :: 20
			TN :: 6
			for ti in 0 ..< TM {
				a := math.TAU * f32(ti) / f32(TM)
				rad := p_u * math.cos(a) + p_v * math.sin(a)
				rc := tc + rad * 0.033
				for tj in 0 ..< TN {
					b := math.TAU * f32(tj) / f32(TN)
					nrm := vec3_norm(rad * math.cos(b) + p_dir * math.sin(b))
					append(&m.verts, Vertex3D{rc + nrm * 0.003, nrm, H, {0, 0}})
				}
			}
			for ti in 0 ..< TM {
				tin := (ti + 1) % TM
				r0 := t_start + u32(ti * TN)
				r1 := t_start + u32(tin * TN)
				for tj in 0 ..< TN {
					tjn := (tj + 1) % TN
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

	// 3. Double-sided wind-rippled cloth grid (64x80 cells) + stitched perimeter
	cloth_pt :: proc(base: Vec3, yaw, side, wall_w, z_off, y_shift, phase, u, v: f32) -> Vec3 {
		t := 0.345 + 0.60 * u
		d := 0.092 * v * math.sin(math.PI * u) +
			0.036 * v * math.sin(math.TAU * (1.65 * u - 0.43 * v) + phase) +
			0.014 * v * v * math.sin(math.TAU * (3.0 * u + 0.6 * v) + phase)
		a := 0.095 + 1.46 * t + 0.046 * v * v
		b := 2.845 + 0.225 * t - 0.018 - 0.785 * v - 0.022 * v * math.sin(math.PI * u)
		return base + rot_y({side * (0.5 * wall_w + a), b + y_shift, z_off + d}, yaw)
	}
	cloth_nrm :: proc(base: Vec3, yaw, side, wall_w, z_off, y_shift, phase, u, v: f32) -> Vec3 {
		h: f32 = 0.0005
		fu := cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u + h, v) - cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u - h, v)
		fv := cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u, v + h) - cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u, v - h)
		cr := vec3_cross(fu, fv)
		l2 := mesh_dot(cr, cr)
		if !(l2 > 1e-18) {
			return rot_y({0, 0, 1}, yaw)
		}
		return cr / math.sqrt(l2)
	}

	CU :: 64
	CV :: 80
	c_st := CU + 1
	c_cnt := (CU + 1) * (CV + 1)
	c_pos := make([]Vec3, c_cnt, context.temp_allocator)
	c_nrm := make([]Vec3, c_cnt, context.temp_allocator)
	for j in 0 ..= CV {
		v := f32(j) / f32(CV)
		for i in 0 ..= CU {
			u := f32(i) / f32(CU)
			idx := j * c_st + i
			c_pos[idx] = cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u, v)
			c_nrm[idx] = cloth_nrm(base, yaw, side, wall_w, z_off, y_shift, phase, u, v)
		}
	}

	f_base := u32(len(m.verts))
	for j in 0 ..= CV {
		for i in 0 ..= CU {
			idx := j * c_st + i
			cc := field_col
			if i < 3 || i >= CU - 3 || j < 3 || j >= CV - 3 {
				cc = C
			} else if i == 4 || i == CU - 5 || j == 5 || j == CV - 6 {
				cc = stripe_col
			}
			append(&m.verts, Vertex3D{c_pos[idx] + c_nrm[idx] * 0.0015, c_nrm[idx], cc, {f32(i) / f32(CU), f32(j) / f32(CV)}})
		}
	}
	b_base := u32(len(m.verts))
	for j in 0 ..= CV {
		for i in 0 ..= CU {
			idx := j * c_st + i
			cc := field_col
			if i < 3 || i >= CU - 3 || j < 3 || j >= CV - 3 {
				cc = C
			} else if i == 4 || i == CU - 5 || j == 5 || j == CV - 6 {
				cc = stripe_col
			}
			append(&m.verts, Vertex3D{c_pos[idx] - c_nrm[idx] * 0.0015, -c_nrm[idx], cc, {f32(i) / f32(CU), f32(j) / f32(CV)}})
		}
	}
	for j in 0 ..< CV {
		for i in 0 ..< CU {
			o00 := u32(j * c_st + i)
			o10 := o00 + 1
			o11 := o00 + u32(c_st) + 1
			o01 := o00 + u32(c_st)
			pa := m.verts[f_base + o00].pos
			pb := m.verts[f_base + o10].pos
			pc := m.verts[f_base + o11].pos
			nref := c_nrm[o00] + c_nrm[o10] + c_nrm[o11]
			if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
				append(&m.indices, f_base + o00, f_base + o10, f_base + o11, f_base + o00, f_base + o11, f_base + o01)
				append(&m.indices, b_base + o00, b_base + o01, b_base + o11, b_base + o00, b_base + o11, b_base + o10)
			} else {
				append(&m.indices, f_base + o00, f_base + o01, f_base + o11, f_base + o00, f_base + o11, f_base + o10)
				append(&m.indices, b_base + o00, b_base + o10, b_base + o11, b_base + o00, b_base + o11, b_base + o01)
			}
		}
	}
	// Stitch all 288 perimeter hem edges cleanly between front and back cloth skins
	for i in 0 ..< CU {
		// Top edge (j = 0)
		a0, a1 := i, i + 1
		up_e := vec3_norm(c_pos[a0] - c_pos[c_st + a0])
		z2_emit_quad_flat(m, c_pos[a0] + c_nrm[a0] * 0.0015, c_pos[a1] + c_nrm[a1] * 0.0015, c_pos[a1] - c_nrm[a1] * 0.0015, c_pos[a0] - c_nrm[a0] * 0.0015, up_e, C)
		// Bottom edge (j = CV)
		b0, b1 := CV * c_st + i, CV * c_st + i + 1
		dn_e := vec3_norm(c_pos[b0] - c_pos[(CV - 1) * c_st + i])
		z2_emit_quad_flat(m, c_pos[b0] + c_nrm[b0] * 0.0015, c_pos[b1] + c_nrm[b1] * 0.0015, c_pos[b1] - c_nrm[b1] * 0.0015, c_pos[b0] - c_nrm[b0] * 0.0015, dn_e, C)
	}
	for j in 0 ..< CV {
		// Left edge (i = 0)
		l0, l1 := j * c_st, (j + 1) * c_st
		lt_e := vec3_norm(c_pos[l0] - c_pos[l0 + 1])
		z2_emit_quad_flat(m, c_pos[l0] + c_nrm[l0] * 0.0015, c_pos[l1] + c_nrm[l1] * 0.0015, c_pos[l1] - c_nrm[l1] * 0.0015, c_pos[l0] - c_nrm[l0] * 0.0015, lt_e, C)
		// Right edge (i = CU)
		r0, r1 := j * c_st + CU, (j + 1) * c_st + CU
		rt_e := vec3_norm(c_pos[r0] - c_pos[r0 - 1])
		z2_emit_quad_flat(m, c_pos[r0] + c_nrm[r0] * 0.0015, c_pos[r1] + c_nrm[r1] * 0.0015, c_pos[r1] - c_nrm[r1] * 0.0015, c_pos[r0] - c_nrm[r0] * 0.0015, rt_e, C)
	}

	// 4. Raised 3D curved brush-ribbon tea character (9 calligraphy strokes mapped to BOTH faces!)
	tea_strokes := [9][4]f32{
		{0.220, 0.235, 0.780, 0.215},
		{0.360, 0.155, 0.385, 0.315},
		{0.625, 0.145, 0.595, 0.305},
		{0.500, 0.295, 0.205, 0.490},
		{0.490, 0.305, 0.795, 0.475},
		{0.285, 0.545, 0.715, 0.525},
		{0.500, 0.435, 0.490, 0.835},
		{0.425, 0.605, 0.265, 0.755},
		{0.565, 0.595, 0.755, 0.745},
	}
	for face_sgn in ([2]f32{1.0, -1.0}) {
		for st_def, sk in tea_strokes {
			du := st_def[2] - st_def[0]
			dv := st_def[3] - st_def[1]
			sl := math.sqrt(du * du + dv * dv)
			if sl < 1e-5 {
				continue
			}
			pu := -dv / sl
			pv :=  du / sl
			GS :: 16
			GW :: 4
			g_off := u32(len(m.verts))
			depth := face_sgn * (0.0035 + 0.00012 * f32(sk))
			for i in 0 ..= GS {
				q := f32(i) / f32(GS)
				cu := st_def[0] + du * q
				cv := st_def[1] + dv * q
				hw := 0.014 + 0.009 * math.sin(math.PI * q)
				for j in 0 ..= GW {
					r := 2.0 * f32(j) / f32(GW) - 1.0
					uu := clamp(cu + pu * hw * r, f32(0.05), f32(0.95))
					vv := clamp(cv + pv * hw * r, f32(0.05), f32(0.95))
					cp := cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, uu, vv)
					cn := cloth_nrm(base, yaw, side, wall_w, z_off, y_shift, phase, uu, vv)
					append(&m.verts, Vertex3D{cp + cn * depth, cn * face_sgn, C, {q, f32(j) / f32(GW)}})
				}
			}
			gst := u32(GW + 1)
			for i in 0 ..< GS {
				for j in 0 ..< GW {
					ia := g_off + u32(i) * gst + u32(j)
					ib := ia + 1
					ic := ia + gst + 1
					id := ia + gst
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					nref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
					if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
		}
	}

	// 5. 32 independent wind-fluttering jagged silk fringe strips along lower hem (double-sided)
	fringe_cols := [3]Vec4{C, R, I}
	for k in 0 ..< 32 {
		fk := f32(k)
		fc := fringe_cols[k % 3]
		L := 0.076 + 0.031 * math.sin(2.17 * fk + phase) + 0.018 * f32(k % 2)
		FQ :: 10
		FR :: 3
		f_st := FR + 1
		g_pos: [(FQ + 1) * (FR + 1)]Vec3
		g_nrm: [(FQ + 1) * (FR + 1)]Vec3
		for iq in 0 ..= FQ {
			q := f32(iq) / f32(FQ)
			for ir in 0 ..= FR {
				r := f32(ir) / f32(FR)
				u := (fk + 0.5 + (r - 0.5) * (0.92 - 0.67 * q)) / 32.0
				root := cloth_pt(base, yaw, side, wall_w, z_off, y_shift, phase, u, 1.0)
				disp := rot_y({side * 0.029 * q * q, -L * q, 0.026 * q * math.sin(0.73 * fk + 3.0 * q + phase)}, yaw)
				g_pos[iq * f_st + ir] = root + disp
			}
		}
		for iq in 0 ..= FQ {
			q0, q1 := max(iq - 1, 0), min(iq + 1, FQ)
			for ir in 0 ..= FR {
				r0, r1 := max(ir - 1, 0), min(ir + 1, FR)
				dr := g_pos[iq * f_st + r1] - g_pos[iq * f_st + r0]
				dq := g_pos[q1 * f_st + ir] - g_pos[q0 * f_st + ir]
				cr := vec3_cross(dr, dq)
				l2 := mesh_dot(cr, cr)
				g_nrm[iq * f_st + ir] = (l2 > 1e-18) ? (cr / math.sqrt(l2)) : rot_y({0, 0, 1}, yaw)
			}
		}
		ff_off := u32(len(m.verts))
		for idx in 0 ..< len(g_pos) {
			append(&m.verts, Vertex3D{g_pos[idx] + g_nrm[idx] * 0.0008, g_nrm[idx], fc, {0, 0}})
		}
		fb_off := u32(len(m.verts))
		for idx in 0 ..< len(g_pos) {
			append(&m.verts, Vertex3D{g_pos[idx] - g_nrm[idx] * 0.0008, -g_nrm[idx], fc, {0, 0}})
		}
		for iq in 0 ..< FQ {
			for ir in 0 ..< FR {
				o00 := u32(iq * f_st + ir)
				o10 := o00 + 1
				o11 := o00 + u32(f_st) + 1
				o01 := o00 + u32(f_st)
				pa := m.verts[ff_off + o00].pos
				pb := m.verts[ff_off + o10].pos
				pc := m.verts[ff_off + o11].pos
				nref := g_nrm[o00] + g_nrm[o10] + g_nrm[o11]
				if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
					append(&m.indices, ff_off + o00, ff_off + o10, ff_off + o11, ff_off + o00, ff_off + o11, ff_off + o01)
					append(&m.indices, fb_off + o00, fb_off + o01, fb_off + o11, fb_off + o00, fb_off + o11, fb_off + o10)
				} else {
					append(&m.indices, ff_off + o00, ff_off + o01, ff_off + o11, ff_off + o00, ff_off + o11, ff_off + o10)
					append(&m.indices, fb_off + o00, fb_off + o10, fb_off + o11, fb_off + o00, fb_off + o11, fb_off + o01)
				}
			}
		}
	}
}


// =========================================================================
// TEAM S2 PASS-5 SINGULARITY CORE WORLD MESH HELPERS (APPEND-ONLY)
// =========================================================================

// Submerged smooth river cobble shingle stones scattered cleanly along the riverbed & bars.
@(private="file")
s2_add_riverbed_shingle :: proc(m: ^Mesh_Data, b_cx, b_rz, b_yaw: f32) {
	N_AZ :: 10
	lats := [3]f32{-0.46, 0.18, 0.83}
	col_lo := Vec3{0.135, 0.205, 0.195}
	col_hi := Vec3{0.345, 0.365, 0.305}

	for i in 0 ..< 8192 {
		k := u32(i) * 31 + 260026
		h0 := hash_u32(k + 0)
		h1 := hash_u32(k + 1)
		x := -23.5 + 67.0 * h0
		side: f32 = (i % 2 == 0) ? 1.0 : -1.0
		z := river_center_z(x) + side * (0.65 + 4.85 * h1)

		if abs(x - road_center_x(z)) < 3.45 {
			continue
		}
		if abs(x - b_cx) < 6.2 && abs(z - b_rz) < 9.0 {
			continue
		}
		if abs(x + 3.6) < 3.6 && z < 7.8 {
			continue
		}

		h := rendered_terrain_height(x, z, b_cx, b_rz, b_yaw)
		if h < -1.65 || h > -0.49 {
			continue
		}

		rx := 0.045 + 0.115 * hash_u32(k + 2)
		rz := rx * (0.48 + 0.34 * hash_u32(k + 3))
		ry := rx * (0.22 + 0.24 * hash_u32(k + 4))
		yaw := 0.48 * (hash_u32(k + 5) - 0.5)

		h_xp := rendered_terrain_height(x + rx, z, b_cx, b_rz, b_yaw)
		h_xm := rendered_terrain_height(x - rx, z, b_cx, b_rz, b_yaw)
		h_zp := rendered_terrain_height(x, z + rx, b_cx, b_rz, b_yaw)
		h_zm := rendered_terrain_height(x, z - rx, b_cx, b_rz, b_yaw)
		if h_xp > -0.45 || h_xm > -0.45 || h_zp > -0.45 || h_zm > -0.45 {
			continue
		}
		if abs(h_xp - h) > 0.045 || abs(h_xm - h) > 0.045 || abs(h_zp - h) > 0.045 || abs(h_zm - h) > 0.045 {
			continue
		}

		c_pos := Vec3{x, h - 0.18 * ry, z}
		base_rgb := lerp_vec3(col_lo, col_hi, hash_u32(k + 6))
		inv_rx2 := f32(1.0) / (rx * rx)
		inv_ry2 := f32(1.0) / (ry * ry)
		inv_rz2 := f32(1.0) / (rz * rz)

		q_scale: [N_AZ]f32
		for j in 0 ..< N_AZ {
			q_scale[j] = 0.92 + 0.14 * hash_u32(k + 8 + u32(j))
		}

		base_v := u32(len(m.verts))
		// 3 latitude rings (30 vertices)
		for ri in 0 ..< 3 {
			lat := lats[ri]
			ct := math.cos(lat)
			st := math.sin(lat)
			for j in 0 ..< N_AZ {
				a := math.TAU * f32(j) / f32(N_AZ)
				q := q_scale[j]
				loc := Vec3{rx * q * math.cos(a) * ct, ry * st, rz * q * math.sin(a) * ct}
				p := c_pos + rot_y(loc, yaw)
				n := vec3_norm(rot_y({loc.x * inv_rx2, loc.y * inv_ry2, loc.z * inv_rz2}, yaw))
				shade := 0.78 + 0.22 * max(n.y, f32(0.0))
				vc := Vec4{clamp(base_rgb.x * shade, 0.02, 0.98), clamp(base_rgb.y * shade, 0.02, 0.98), clamp(base_rgb.z * shade, 0.02, 0.98), MAT_ROCK}
				append(&m.verts, Vertex3D{p, n, vc, {0, 0}})
			}
		}
		// Bottom pole (index 30) and top pole (index 31)
		bot_rgb := base_rgb * 0.78
		top_rgb := base_rgb
		bot_idx := base_v + 30
		top_idx := base_v + 31
		append(&m.verts,
			Vertex3D{c_pos + Vec3{0, -ry, 0}, {0, -1, 0}, {bot_rgb.x, bot_rgb.y, bot_rgb.z, MAT_ROCK}, {0, 0}},
			Vertex3D{c_pos + Vec3{0,  ry, 0}, {0,  1, 0}, {top_rgb.x, top_rgb.y, top_rgb.z, MAT_ROCK}, {0, 0}},
		)

		// Connect ring strips (0->1, 1->2)
		for ri in 0 ..< 2 {
			r0 := base_v + u32(ri * N_AZ)
			r1 := base_v + u32((ri + 1) * N_AZ)
			for j in 0 ..< N_AZ {
				jn := (j + 1) % N_AZ
				ia := r0 + u32(j)
				ib := r1 + u32(j)
				ic := r1 + u32(jn)
				id := r0 + u32(jn)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				nref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
				if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		// Bottom pole fan & top pole fan
		for j in 0 ..< N_AZ {
			jn := (j + 1) % N_AZ
			b0 := base_v + u32(j)
			b1 := base_v + u32(jn)
			if mesh_dot(vec3_cross(m.verts[b0].pos - m.verts[bot_idx].pos, m.verts[b1].pos - m.verts[bot_idx].pos), {0, -1, 0}) >= 0 {
				append(&m.indices, bot_idx, b0, b1)
			} else {
				append(&m.indices, bot_idx, b1, b0)
			}
			t0 := base_v + u32(2 * N_AZ + j)
			t1 := base_v + u32(2 * N_AZ + jn)
			if mesh_dot(vec3_cross(m.verts[t1].pos - m.verts[top_idx].pos, m.verts[t0].pos - m.verts[top_idx].pos), {0, 1, 0}) >= 0 {
				append(&m.indices, top_idx, t1, t0)
			} else {
				append(&m.indices, top_idx, t0, t1)
			}
		}
	}
}

// Flush weathered granite road shoulder curbing along both margins of the winding Tea Horse Road.
// Conforms per-corner to rendered_terrain_height (max +0.018m flush bevel lip, zero walk obstruction).
@(private="file")
s2_add_road_shoulder_curbs :: proc(m: ^Mesh_Data, b_cx, b_rz, b_yaw: f32) {
	stone_a := Vec3{0.525, 0.505, 0.440}
	stone_b := Vec3{0.445, 0.445, 0.398}
	stone_m := Vec3{0.340, 0.405, 0.325}

	curb_step: f32 = 0.56
	z_start: f32 = -42.5
	z_end: f32 = 19.2
	n_steps := int((z_end - z_start) / curb_step)

	for i in 0 ..< n_steps {
		zm := z_start + (f32(i) + 0.5) * curb_step
		// Skip Northern Pass gate piers & approach zone
		if abs(zm + 38.5) < 2.6 {
			continue
		}
		rcx := road_center_x(zm)
		rcx_m := road_center_x(zm - 0.25)
		rcx_p := road_center_x(zm + 0.25)
		tang := vec3_norm({rcx_p - rcx_m, 0.0, 0.50})
		out_r := Vec3{tang.z, 0.0, -tang.x}

		for side in ([2]f32{-1.0, 1.0}) {
			// Leave Overlook terrace opening & Mountain Spring refill lane completely open
			if side > 0 && zm > -21.2 && zm < -13.0 {
				continue
			}
			if side < 0 && zm > 13.0 && zm < 18.2 {
				continue
			}

			cx := rcx + side * 2.48
			cz := zm
			lp := rot_y({cx - b_cx, 0, cz - b_rz}, -b_yaw)
			if abs(lp.x) < 4.2 && abs(lp.z) < 7.4 {
				continue
			}
			if abs(cz - river_center_z(cx)) < 5.6 {
				continue
			}

			k := u32(i) * 29 + (side > 0 ? u32(7103) : u32(9419))
			half_l := 0.235 + 0.025 * hash_u32(k)
			half_w := 0.095 + 0.014 * hash_u32(k + 1)
			jitter_w := (hash_u32(k + 2) - 0.5) * 0.028
			c_xz := Vec3{cx, 0, cz} + out_r * (side * jitter_w)

			// 4 bottom buried corners (-0.065m), 4 upper shoulder corners (+0.010m), 4 top beveled crown (+0.018m)
			uv_out := [4][2]f32{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}
			r_bot: [4]Vec3
			r_mid: [4]Vec3
			r_top: [4]Vec3
			valid := true
			for ci in 0 ..< 4 {
				u := uv_out[ci][0]
				v := uv_out[ci][1]
				wp_o := c_xz + tang * (u * half_l) + out_r * (v * half_w)
				wp_t := c_xz + tang * (u * (half_l - 0.024)) + out_r * (v * (half_w - 0.022))
				hy_o := rendered_terrain_height(wp_o.x, wp_o.z, b_cx, b_rz, b_yaw)
				hy_t := rendered_terrain_height(wp_t.x, wp_t.z, b_cx, b_rz, b_yaw)
				if hy_o < -0.10 || hy_t < -0.10 {
					valid = false
					break
				}
				r_bot[ci] = {wp_o.x, hy_o - 0.065, wp_o.z}
				r_mid[ci] = {wp_o.x, hy_o + 0.008, wp_o.z}
				r_top[ci] = {wp_t.x, hy_t + 0.018, wp_t.z}
			}
			if !valid {
				continue
			}

			blend_c := lerp_vec3(stone_a, stone_b, hash_u32(k + 3))
			if hash_u32(k + 4) > 0.68 {
				blend_c = lerp_vec3(blend_c, stone_m, 0.38)
			}
			c_top := Vec4{blend_c.x, blend_c.y, blend_c.z, MAT_COBBLE}
			c_bev := Vec4{blend_c.x * 0.94, blend_c.y * 0.94, blend_c.z * 0.94, MAT_COBBLE}
			c_sid := Vec4{blend_c.x * 0.78, blend_c.y * 0.78, blend_c.z * 0.78, MAT_COBBLE}

			mid_c := (r_mid[0] + r_mid[1] + r_mid[2] + r_mid[3]) * 0.25
			for ci in 0 ..< 4 {
				cn := (ci + 1) % 4
				out_e := vec3_norm((r_mid[ci] + r_mid[cn]) * 0.5 - mid_c)
				z2_emit_quad_flat(m, r_bot[ci], r_bot[cn], r_mid[cn], r_mid[ci], out_e, c_sid)
				z2_emit_quad_flat(m, r_mid[ci], r_mid[cn], r_top[cn], r_top[ci], vec3_norm(out_e + Vec3{0, 1.2, 0}), c_bev)
			}
			z2_emit_quad_flat(m, r_top[0], r_top[1], r_top[2], r_top[3], {0, 1, 0}, c_top)
		}
	}
}

// Translucent dripping water rivulets & detached droplets weeping from Millhouse wooden sluice plank seams.
@(private="file")
s2_add_sluice_seam_drips :: proc(m: ^Mesh_Data, water_col: Vec4) {
	SPANS :: 18
	SIDES :: 10
	sl_a := Vec3{-6.95, 3.22, 5.30}
	sl_b := Vec3{-4.15, 3.06, 5.30}

	for s in ([2]f32{-1.0, 1.0}) {
		for idx in 1 ..= 4 {
			t := f32(idx) / 7.0
			R := lerp_vec3(sl_a, sl_b, t) + Vec3{0, -0.078, s * 0.219}
			L := 0.084 + 0.037 * f32((idx + (s > 0 ? 1 : 0)) % 3)

			ctrs: [SPANS + 1]Vec3
			rads: [SPANS + 1]f32
			for j in 0 ..= SPANS {
				u := f32(j) / f32(SPANS)
				ctrs[j] = R + Vec3{0.007 * u, -L * u, s * 0.009 * math.sin(1.57 * u)}
				rads[j] = 0.0022 + 0.0038 * (1.0 - u) * (1.0 - u) + 0.003 * math.sin(math.PI * u)
			}

			base_v := u32(len(m.verts))
			for j in 0 ..= SPANS {
				u := f32(j) / f32(SPANS)
				j0 := max(j - 1, 0)
				j1 := min(j + 1, SPANS)
				dp := ctrs[j1] - ctrs[j0]
				T := (mesh_dot(dp, dp) > 1e-12) ? vec3_norm(dp) : Vec3{0, -1, 0}
				U := vec3_norm(vec3_cross(T, {1, 0, 0}))
				V := vec3_cross(T, U)
				uv := Vec2{0.045 + 0.015 * u, 0.19 + 0.29 * u}
				for k in 0 ..< SIDES {
					a := math.TAU * f32(k) / f32(SIDES)
					rn := vec3_norm(U * math.cos(a) + V * math.sin(a))
					if abs(rn.y) > 0.65 {
						rn = vec3_norm({rn.x, rn.y * 0.45, rn.z})
					}
					append(&m.verts, Vertex3D{ctrs[j] + rn * rads[j], rn, water_col, uv})
				}
			}
			for j in 0 ..< SPANS {
				r0 := base_v + u32(j * SIDES)
				r1 := base_v + u32((j + 1) * SIDES)
				for k in 0 ..< SIDES {
					kn := (k + 1) % SIDES
					ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}

			// Detached falling water droplet ellipsoid below drip tip
			dc := ctrs[SPANS] - Vec3{0, 0.021, 0}
			dr := Vec3{0.005, 0.009, 0.005}
			D_LON :: 10
			D_LAT :: 6
			duv := Vec2{0.055, 0.46}
			sp_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{dc + Vec3{0, -dr.y, 0}, {0, -1, 0}, water_col, duv})
			np_i := u32(len(m.verts))
			append(&m.verts, Vertex3D{dc + Vec3{0,  dr.y, 0}, {0,  1, 0}, water_col, duv})
			rb := u32(len(m.verts))
			for ri in 0 ..< D_LAT - 1 {
				phi := -math.PI * 0.5 + math.PI * f32(ri + 1) / f32(D_LAT)
				sy, cy := math.sin(phi), math.cos(phi)
				for k in 0 ..< D_LON {
					a := math.TAU * f32(k) / f32(D_LON)
					loc := Vec3{math.cos(a) * cy * dr.x, sy * dr.y, math.sin(a) * cy * dr.z}
					nrm := vec3_norm({loc.x / (dr.x * dr.x), loc.y / (dr.y * dr.y), loc.z / (dr.z * dr.z)})
					append(&m.verts, Vertex3D{dc + loc, nrm, water_col, duv})
				}
			}
			for k in 0 ..< D_LON {
				kn := (k + 1) % D_LON
				a0, a1 := rb + u32(k), rb + u32(kn)
				if mesh_dot(vec3_cross(m.verts[a0].pos - m.verts[sp_i].pos, m.verts[a1].pos - m.verts[sp_i].pos), {0, -1, 0}) >= 0 {
					append(&m.indices, sp_i, a0, a1)
				} else {
					append(&m.indices, sp_i, a1, a0)
				}
			}
			for ri in 0 ..< D_LAT - 2 {
				r0 := rb + u32(ri * D_LON)
				r1 := rb + u32((ri + 1) * D_LON)
				for k in 0 ..< D_LON {
					kn := (k + 1) % D_LON
					ia, ib, ic, id := r0 + u32(k), r0 + u32(kn), r1 + u32(kn), r1 + u32(k)
					pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
					if mesh_dot(vec3_cross(pb - pa, pc - pa), m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal) >= 0 {
						append(&m.indices, ia, ib, ic, ia, ic, id)
					} else {
						append(&m.indices, ia, id, ic, ia, ic, ib)
					}
				}
			}
			tr := rb + u32((D_LAT - 2) * D_LON)
			for k in 0 ..< D_LON {
				kn := (k + 1) % D_LON
				b0, b1 := tr + u32(k), tr + u32(kn)
				if mesh_dot(vec3_cross(m.verts[b1].pos - m.verts[np_i].pos, m.verts[b0].pos - m.verts[np_i].pos), {0, 1, 0}) >= 0 {
					append(&m.indices, np_i, b1, b0)
				} else {
					append(&m.indices, np_i, b0, b1)
				}
			}
		}
	}
}

// Sculpted 3D miniature luminous firefly beetle: glossy dark head & mahogany thorax,
// faceted glowing golden-amber lantern abdomen, outstretched openwork silk wings & delicate radial glow filaments.
@(private="file")
s2_emit_firefly_beetle :: proc(m: ^Mesh_Data, c: Vec3, fi, r: f32, col: Vec4) {
	a_yaw := fi * 1.37
	F := Vec3{math.cos(a_yaw), 0, math.sin(a_yaw)}
	U := Vec3{0, 1, 0}
	R := vec3_cross(U, F)

	P :: proc(c, R, U, F: Vec3, r, x, y, z: f32) -> Vec3 {
		return c + (R * x + U * y + F * z) * r
	}

	// Smooth single-pole indexed ellipsoid in local beetle frame
	emit_smooth_ellip :: proc(m: ^Mesh_Data, c, R, U, F: Vec3, r: f32, ctr, dim: Vec3, n_lon, n_lat: int, vc: Vec4) {
		np_pos := P(c, R, U, F, r, ctr.x, ctr.y + dim.y, ctr.z)
		sp_pos := P(c, R, U, F, r, ctr.x, ctr.y - dim.y, ctr.z)
		np_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{np_pos, U, vc, {0.5, 1.0}})
		sp_idx := u32(len(m.verts))
		append(&m.verts, Vertex3D{sp_pos, -U, vc, {0.5, 0.0}})
		rb := u32(len(m.verts))
		for k in 1 ..< n_lat {
			phi := math.PI * f32(k) / f32(n_lat)
			sp_p, cp_p := math.sin(phi), math.cos(phi)
			for j in 0 ..< n_lon {
				th := math.TAU * f32(j) / f32(n_lon)
				q := Vec3{sp_p * math.cos(th), cp_p, sp_p * math.sin(th)}
				pos := P(c, R, U, F, r, ctr.x + dim.x * q.x, ctr.y + dim.y * q.y, ctr.z + dim.z * q.z)
				nrm := vec3_norm(R * (q.x / dim.x) + U * (q.y / dim.y) + F * (q.z / dim.z))
				append(&m.verts, Vertex3D{pos, nrm, vc, {0.5 + 0.5 * q.x, 0.5 + 0.5 * q.y}})
			}
		}
		for j in 0 ..< n_lon {
			jn := (j + 1) % n_lon
			a0, a1 := rb + u32(j), rb + u32(jn)
			if mesh_dot(vec3_cross(m.verts[a0].pos - np_pos, m.verts[a1].pos - np_pos), U) >= 0 {
				append(&m.indices, np_idx, a0, a1)
			} else {
				append(&m.indices, np_idx, a1, a0)
			}
		}
		for k in 0 ..< n_lat - 2 {
			r0 := rb + u32(k * n_lon)
			r1 := rb + u32((k + 1) * n_lon)
			for j in 0 ..< n_lon {
				jn := (j + 1) % n_lon
				ia, ib, ic, id := r0 + u32(j), r0 + u32(jn), r1 + u32(jn), r1 + u32(j)
				pa, pb, pc := m.verts[ia].pos, m.verts[ib].pos, m.verts[ic].pos
				nref := m.verts[ia].normal + m.verts[ib].normal + m.verts[ic].normal
				if mesh_dot(vec3_cross(pb - pa, pc - pa), nref) >= 0 {
					append(&m.indices, ia, ib, ic, ia, ic, id)
				} else {
					append(&m.indices, ia, id, ic, ia, ic, ib)
				}
			}
		}
		bot_r := rb + u32((n_lat - 2) * n_lon)
		for j in 0 ..< n_lon {
			jn := (j + 1) % n_lon
			b0, b1 := bot_r + u32(j), bot_r + u32(jn)
			if mesh_dot(vec3_cross(m.verts[b1].pos - sp_pos, m.verts[b0].pos - sp_pos), -U) >= 0 {
				append(&m.indices, sp_idx, b1, b0)
			} else {
				append(&m.indices, sp_idx, b0, b1)
			}
		}
	}

	// 1. Head & Thorax (glossy dark chitin, MAT_GLAZED)
	emit_smooth_ellip(m, c, R, U, F, r, {0, 0.045, 0.710}, {0.195, 0.165, 0.205}, 10, 6, {0.055, 0.041, 0.029, MAT_GLAZED})
	emit_smooth_ellip(m, c, R, U, F, r, {0, 0.015, 0.335}, {0.275, 0.225, 0.285}, 10, 6, {0.135, 0.083, 0.032, MAT_GLAZED})

	// 2. Faceted Jewel-Like Glowing Lantern Abdomen (12x8 flat-faceted, MAT_EMISSIVE)
	{
		LN :: 12
		LM :: 8
		lc := Vec3{0, -0.035, -0.350}
		ld := Vec3{0.405, 0.355, 0.585}
		l_grid: [LM + 1][LN]Vec3
		l_loc:  [LM + 1][LN]Vec3
		for k in 0 ..= LM {
			phi := math.PI * f32(k) / f32(LM)
			sp_p, cp_p := math.sin(phi), math.cos(phi)
			for j in 0 ..< LN {
				th := math.TAU * f32(j) / f32(LN)
				q := Vec3{sp_p * math.cos(th), cp_p, sp_p * math.sin(th)}
				loc := Vec3{lc.x + ld.x * q.x, lc.y + ld.y * q.y, lc.z + ld.z * q.z}
				l_loc[k][j] = loc
				l_grid[k][j] = P(c, R, U, F, r, loc.x, loc.y, loc.z)
			}
		}
		l_ctr_w := P(c, R, U, F, r, lc.x, lc.y, lc.z)
		emit_lantern_tri :: proc(m: ^Mesh_Data, pa, pb, pc, l_ctr_w: Vec3, loc_mid: Vec3, j, k: int, base_col: Vec4) {
			raw := vec3_cross(pb - pa, pc - pa)
			l2 := mesh_dot(raw, raw)
			if !(l2 > 1e-18) {
				return
			}
			out_d := (pa + pb + pc) * f32(1.0 / 3.0) - l_ctr_w
			n := raw / math.sqrt(l2)
			va, vb, vc := pa, pb, pc
			if mesh_dot(n, out_d) < 0 {
				n = -n
				vb, vc = pc, pb
			}
			fc: Vec4
			if loc_mid.z < -0.65 {
				fc = {1.00, 0.90, 0.43, MAT_EMISSIVE}
			} else if loc_mid.z > -0.10 {
				fc = {1.00, 0.48, 0.075, MAT_EMISSIVE}
			} else {
				fc = {1.00, clamp(0.68 + 0.12 * base_col.y, 0, 1), clamp(0.115 + 0.12 * base_col.z, 0, 1), MAT_EMISSIVE}
			}
			if (j + k) % 3 == 0 {
				fc.x *= 0.91
				fc.y *= 0.91
				fc.z *= 0.91
			}
			b := u32(len(m.verts))
			uv := Vec2{0.5, 0.5}
			append(&m.verts, Vertex3D{va, n, fc, uv}, Vertex3D{vb, n, fc, uv}, Vertex3D{vc, n, fc, uv})
			append(&m.indices, b, b + 1, b + 2)
		}
		for k in 0 ..< LM {
			for j in 0 ..< LN {
				jn := (j + 1) % LN
				if k == 0 {
					lm := (l_loc[0][0] + l_loc[1][j] + l_loc[1][jn]) * f32(1.0 / 3.0)
					emit_lantern_tri(m, l_grid[0][0], l_grid[1][j], l_grid[1][jn], l_ctr_w, lm, j, k, col)
				} else if k == LM - 1 {
					lm := (l_loc[LM][0] + l_loc[LM - 1][jn] + l_loc[LM - 1][j]) * f32(1.0 / 3.0)
					emit_lantern_tri(m, l_grid[LM][0], l_grid[LM - 1][jn], l_grid[LM - 1][j], l_ctr_w, lm, j, k, col)
				} else {
					lm0 := (l_loc[k][j] + l_loc[k + 1][j] + l_loc[k + 1][jn]) * f32(1.0 / 3.0)
					lm1 := (l_loc[k][j] + l_loc[k + 1][jn] + l_loc[k][jn]) * f32(1.0 / 3.0)
					emit_lantern_tri(m, l_grid[k][j], l_grid[k + 1][j], l_grid[k + 1][jn], l_ctr_w, lm0, j, k, col)
					emit_lantern_tri(m, l_grid[k][j], l_grid[k + 1][jn], l_grid[k][jn], l_ctr_w, lm1, j, k, col)
				}
			}
		}
	}

	// 3. Outstretched Double-Sided Openwork Silk Wings (3 translucent-gap ribbons per wing, MAT_GLAZED)
	{
		lift := 0.36 + 0.105 * math.sin(fi * 2.17)
		wing_pt :: proc(c, R, U, F: Vec3, r, s, lift, t, v: f32) -> Vec3 {
			h := 0.025 + 0.185 * math.sin(math.PI * t)
			lx := s * (0.155 + 1.075 * t)
			ly := 0.155 + lift * t + 0.105 * math.sin(math.PI * t) - 0.045 * v * v
			lz := 0.390 - 0.660 * t + h * v
			return P(c, R, U, F, r, lx, ly, lz)
		}
		ribbons_v := [3][2]f32{{-1.0, -0.81}, {-0.065, 0.065}, {0.81, 1.0}}
		outer_col := Vec4{0.86, 0.72, 0.39, MAT_GLAZED}
		vein_col  := Vec4{0.98, 0.86, 0.57, MAT_GLAZED}

		for s in ([2]f32{-1.0, 1.0}) {
			for rb, rbi in ribbons_v {
				wcol := (rbi == 1) ? vein_col : outer_col
				v0, v1 := rb[0], rb[1]
				uv_v0 := 0.5 + 0.5 * v0
				uv_v1 := 0.5 + 0.5 * v1
				for j in 0 ..< 10 {
					t0 := f32(j) / 10.0
					t1 := f32(j + 1) / 10.0
					p0 := wing_pt(c, R, U, F, r, s, lift, t0, v0)
					p1 := wing_pt(c, R, U, F, r, s, lift, t1, v0)
					p2 := wing_pt(c, R, U, F, r, s, lift, t1, v1)
					p3 := wing_pt(c, R, U, F, r, s, lift, t0, v1)
					raw := vec3_cross(p1 - p0, p3 - p0)
					if mesh_dot(raw, raw) < 1e-18 {
						continue
					}
					fn := vec3_norm(raw)
					flip_w := false
					if fn.y < 0 {
						fn = -fn
						flip_w = true
					}
					uv0 := Vec2{t0, uv_v0}
					uv1 := Vec2{t1, uv_v0}
					uv2 := Vec2{t1, uv_v1}
					uv3 := Vec2{t0, uv_v1}
					fb := u32(len(m.verts))
					append(&m.verts,
						Vertex3D{p0, fn, wcol, uv0},
						Vertex3D{p1, fn, wcol, uv1},
						Vertex3D{p2, fn, wcol, uv2},
						Vertex3D{p3, fn, wcol, uv3},
					)
					bb := u32(len(m.verts))
					append(&m.verts,
						Vertex3D{p0, -fn, wcol, uv0},
						Vertex3D{p1, -fn, wcol, uv1},
						Vertex3D{p2, -fn, wcol, uv2},
						Vertex3D{p3, -fn, wcol, uv3},
					)
					if flip_w {
						append(&m.indices, fb, fb + 2, fb + 1, fb, fb + 3, fb + 2)
						append(&m.indices, bb, bb + 1, bb + 2, bb, bb + 2, bb + 3)
					} else {
						append(&m.indices, fb, fb + 1, fb + 2, fb, fb + 2, fb + 3)
						append(&m.indices, bb, bb + 2, bb + 1, bb, bb + 3, bb + 2)
					}
				}
			}
		}
	}

	// 4. Delicate Radial Golden-Amber Halo Filaments framing the lantern tail (MAT_EMISSIVE bloom catch)
	{
		halo_col := Vec4{col.x, min(col.y + 0.10, 1.0), min(col.z + 0.08, 1.0), MAT_EMISSIVE}
		tail_c := P(c, R, U, F, r, 0, -0.035, -0.42)
		for hi in 0 ..< 6 {
			ang := math.TAU * f32(hi) / 6.0 + fi * 0.41
			ca, sa := math.cos(ang), math.sin(ang)
			rad_d := R * ca + U * sa
			lat_d := vec3_norm(vec3_cross(F, rad_d))
			p_in  := tail_c + rad_d * (0.44 * r)
			p_mid := tail_c + rad_d * (0.72 * r) - F * (0.14 * r)
			p_out := tail_c + rad_d * (1.02 * r) - F * (0.28 * r)
			hw := 0.042 * r
			n_f := vec3_norm(vec3_cross(p_mid - p_in, lat_d))
			z2_emit_tri_flat(m, p_in - lat_d * hw, p_in + lat_d * hw, p_out,  n_f, halo_col)
			z2_emit_tri_flat(m, p_in + lat_d * hw, p_in - lat_d * hw, p_out, -n_f, halo_col)
		}
	}
}
