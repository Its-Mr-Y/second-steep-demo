package tea_merchant

import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:strings"
import sdl "vendor:sdl3"

// Key world landmarks (vertical slice: Cliff Pass -> Overlook -> Stone Bridge -> Qing Mountain Village)
NORTHERN_PASS_POS :: Vec3{-2.135, 0.0, -38.5}
OVERLOOK_POS      :: Vec3{5.8, 0.0, -17.0}
WILD_GROVE_POS    :: Vec3{16.5, 0.0, -24.5}
BRIDGE_CENTER     :: Vec3{0.0, 0.0, 8.0}
SPRING_POS        :: Vec3{-8.0, 0.0, 15.6}
VILLAGE_INN_POS   :: Vec3{10.5, 0.0, 32.5}
INN_DOOR_POS      :: Vec3{10.36, 0.0, 31.82}
VILLAGE_SHOP_POS  :: Vec3{-10.5, 0.0, 29.5}
SHOP_COUNTER_POS  :: Vec3{-7.90, 0.0, 28.16}

VILLAGE_SQUARE_Z_MIN :: f32(21.5)
VILLAGE_SQUARE_Z_MAX :: f32(39.0)

// Hardcore Mid-Qing economy balance
OPENING_KETTLE_COST   :: 3
INN_BED_COST          :: 8
TEA_CAKE_COST         :: 8
TAX_BRIBE_COST        :: 8
HANDCART_COST         :: 38
MOBILE_TEAHOUSE_COST  :: 88
YIXING_POT_COST       :: 28
PORCELAIN_GAIWAN_COST :: 55
RICE_WINE_COST        :: 8

// Floating HUD toast palette (matches renderer ink-and-brass colors)
TOAST_AMBER    :: Vec4{0.55, 0.29, 0.03, 1.0}
TOAST_JADE     :: Vec4{0.08, 0.34, 0.25, 1.0}
TOAST_BRASS    :: Vec4{0.42, 0.25, 0.10, 1.0}
TOAST_CINNABAR :: Vec4{0.66, 0.13, 0.08, 1.0}
TOAST_INK      :: Vec4{0.13, 0.10, 0.08, 1.0}

road_center_x :: proc(z: f32) -> f32 {
	// Graceful winding Tea Horse Road S-curve through the valley
	return math.sin(z * 0.068) * 5.2 + math.cos(z * 0.032) * 1.4
}

@(private)
road_grade_ramp :: proc(d, span: f32) -> f32 {
	if d <= 0.0 {
		return 0.0
	}
	if d >= span {
		return d - span * 0.5
	}
	t := d / span
	return span * t * t * t * (1.0 - 0.5 * t)
}

// Smooth C2-continuous monotonic elevation profile of the Tea Horse Road:
// Dead-level Village Square (y = 2.20 for z >= 14.0), smoothly climbing through the
// mountain pass to Overlook (z = -17 -> ~5.52m) and Northern Pass (z = -38.5 -> ~7.95m).
road_profile_y :: proc(z: f32) -> f32 {
	VILLAGE_Y :: f32(2.20)
	VILLAGE_Z :: f32(14.0)
	GRADE     :: f32(0.113)
	RAMP      :: f32(3.2)
	MAX_RISE  :: f32(7.60)

	d := VILLAGE_Z - z
	if d <= 0.0 {
		return VILLAGE_Y
	}
	summit_start: f32 = MAX_RISE / GRADE
	if d >= summit_start + RAMP {
		return VILLAGE_Y + MAX_RISE
	}
	ascent := road_grade_ramp(d, RAMP)
	ease_out := road_grade_ramp(d - summit_start, RAMP)
	return VILLAGE_Y + GRADE * (ascent - ease_out)
}

// Raw geological terrain height BEFORE the bridge deck lift (used so the open river gorge flows visibly under the arch)
raw_terrain_height :: proc(x, z: f32) -> f32 {
	rcx := road_center_x(z)
	dx := x - rcx
	adx := abs(dx)

	// Smooth C2-continuous longitudinal road elevation datum (zero slope kinks!)
	base := road_profile_y(z)

	// Retained for smooth mountain-wall & valley-relief attenuation across the Village Square
	village_t := smoothstep(14.0, 26.0, z)

	// Carve the misty river gorge running roughly East-West around z = +8
	river_z := 8.0 + math.sin(x * 0.09) * 1.6
	river_dist := abs(z - river_z)
	river_carve := (1.0 - smoothstep(2.4, 7.2, river_dist)) * 4.5

	// Dead-level roadbed AND wide walkable shoulders (zero sideways banking across cobblestone road)
	road_flat := 1.0 - smoothstep(3.2, 6.2, adx)

	// Keep the river gorge deeply carved UNDER the open bridge arch (abs(bl.z) < 4.6),
	// while cleanly fading river_carve to 0 along the road approaches outside the stone abutments
	b_cx, b_rz, b_yaw := bridge_frame()
	bl := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
	alx := abs(bl.x)
	alz := abs(bl.z)
	bridge_lane := (1.0 - smoothstep(2.65, 3.60, alx)) * (1.0 - smoothstep(9.0, 12.0, alz))
	road_core := 1.0 - smoothstep(2.65, 3.65, adx)
	approach_lane := max(road_core, bridge_lane)
	abutment_t := smoothstep(4.55, 5.40, alz)
	river_carve *= (1.0 - max(road_flat, bridge_lane) * abutment_t)

	// Western mountain wall rises sharply; eastern valley drops into smooth sculpted terraced tea hills
	side_relief: f32 = 0.0
	if dx < -3.2 {
		wall := -dx - 3.2
		wall_fade := smoothstep(0.0, 2.5, wall)
		side_relief = wall * 0.42 + math.sin(z * 0.22 + x * 0.17) * 0.55 * wall_fade
		// Attenuate western mountain wall smoothly inside the village square so shop & western cottage sit on grounded terraces
		side_relief *= (1.0 - village_t * 0.88)
		// Carve open western river plunge basin (x in [-20, -10]) so the waterfall meets visible water at y = -0.35
		river_channel_open := (1.0 - smoothstep(3.8, 6.8, river_dist)) * smoothstep(-22.5, -16.2, x)
		side_relief *= (1.0 - river_channel_open)
	} else if dx > 3.4 {
		// Smooth sculpted terraced valley shelves downward on the east (no hard math.floor ledges)
		drop := (dx - 3.4) * 0.26 * (1.0 - village_t * 0.85)
		terrace := drop - math.sin(drop * math.TAU * 1.6) * 0.055
		side_relief = -terrace
	}

	h := base + side_relief * (1.0 - road_flat) - river_carve

	// Subtle organic undulation off-road (applied BEFORE all terrace flattenings so every terrace is truly flat)
	h += (math.sin(x * 0.19) * math.cos(z * 0.23)) * 0.14 * (1.0 - road_flat)

	// Clamp eastern valley ground outside the river channel so the river never floats over sunken terrain
	if dx > 2.5 {
		outside_river := smoothstep(5.2, 6.6, river_dist)
		h = lerp_f32(h, max(h, -0.18), outside_river)
	}

	// Millhouse hillside cutout (-3.6, 2.3) kept crisp on the west bank without pulling down the road edge
	md := max(abs(x + 3.6) - 2.35, abs(z - 2.3) - 2.25)
	h = lerp_f32(min(h, 1.35), h, smoothstep(0.0, 1.2, md))

	// Dry mountain spring shelf (SPRING_POS = {-8.0, 15.6})
	sp_dx := x - SPRING_POS.x
	sp_dz := z - SPRING_POS.z
	sp_d := math.sqrt(sp_dx * sp_dx + sp_dz * sp_dz)
	sp_blend := (1.0 - smoothstep(2.4, 5.0, sp_d)) * (1.0 - road_flat)
	h = lerp_f32(h, 2.65, sp_blend)

	// Overlook rectangular plateau (X in [2.2, 10.2], Z in [-20.6, -13.4])
	ov_rect := max(max(2.2 - x, x - 10.2), max(-20.6 - z, z - (-13.4)))
	ov_blend := (1.0 - smoothstep(0.0, 2.8, max(ov_rect, 0.0))) * (1.0 - road_flat)
	h = lerp_f32(h, 5.65, ov_blend)

	// Flatten the hidden Wild Tea Grove shelf with a graded walkable approach after organic undulation
	grove_dx := x - WILD_GROVE_POS.x
	grove_dz := z - WILD_GROVE_POS.z
	grove_d := math.sqrt(grove_dx * grove_dx + grove_dz * grove_dz)
	target_grove_h: f32 = 2.41532
	rise := max(grove_d - 2.6, 0.0) * 0.38
	graded := clamp(h, target_grove_h - rise, target_grove_h + rise)
	h = lerp_f32(graded, h, smoothstep(7.0, 10.0, grove_d))

	// Smoothly blend the road approaches toward bridge_deck_y(5.4) = 2.5805 over abs(bl.z) in [5.4..11.0]
	edge_y := bridge_deck_y(5.4)
	approach_t := smoothstep(5.4, 11.0, alz)
	approach_y := lerp_f32(edge_y, base, approach_t)
	bridge_zone := abutment_t * (1.0 - smoothstep(11.0, 13.5, alz))
	h = lerp_f32(h, approach_y, approach_lane * bridge_zone)
	return h
}

// LOCKED bridge deck formula (100% identical to mesh.odin: crown 3.15m, abutment at dz=+/-5.4 is 2.5805m)
bridge_deck_y :: proc(dz: f32) -> f32 {
	t := clamp(dz / 6.4, -1.0, 1.0)
	return 2.35 + (1.0 - t * t) * 0.80
}

@(private)
northern_pass_frame :: proc() -> (gx, gz, gyaw: f32) {
	gz = NORTHERN_PASS_POS.z
	gx = road_center_x(gz)
	rcx_n := road_center_x(gz - 0.5)
	rcx_p := road_center_x(gz + 0.5)
	gyaw = math.atan2(rcx_p - rcx_n, 1.0)
	return
}

terrain_height :: proc(x, z: f32) -> f32 {
	b_cx, b_rz, b_yaw := bridge_frame()
	bl := rot_y({x - b_cx, 0, z - b_rz}, -b_yaw)
	alx := abs(bl.x)
	alz := abs(bl.z)

	if alx <= 2.52 && alz <= 5.4 {
		return bridge_deck_y(bl.z)
	}
	if alx <= 2.52 && alz <= 6.6 {
		// Match mesh.odin's sloped apron wedge (abs(local_z) = 5.4..6.6)
		dz_out: f32 = (bl.z < 0.0) ? -6.6 : 6.6
		edge_w := rot_y({bl.x, 0.0, dz_out}, b_yaw)
		raw_edge := raw_terrain_height(b_cx + edge_w.x, b_rz + edge_w.z)
		t := clamp((alz - 5.4) / 1.2, 0.0, 1.0)
		return lerp_f32(bridge_deck_y(5.4), raw_edge, t)
	}
	return raw_terrain_height(x, z)
}

@(private)
push_out_rot_aabb :: proc(pos, center: Vec3, half: Vec2, yaw, radius: f32) -> Vec3 {
	p := rot_y({pos.x - center.x, 0, pos.z - center.z}, -yaw)
	qx := clamp(p.x, -half.x, half.x)
	qz := clamp(p.z, -half.y, half.y)
	dx := p.x - qx
	dz := p.z - qz
	d2 := dx * dx + dz * dz
	if d2 >= radius * radius {
		return pos
	}
	if d2 > 1e-8 {
		d := math.sqrt(d2)
		push := radius - d
		p.x += (dx / d) * push
		p.z += (dz / d) * push
	} else {
		px_dist := half.x - abs(p.x)
		pz_dist := half.y - abs(p.z)
		if px_dist < pz_dist {
			p.x = (p.x >= 0) ? (half.x + radius) : -(half.x + radius)
		} else {
			p.z = (p.z >= 0) ? (half.y + radius) : -(half.y + radius)
		}
	}
	w := rot_y(p, yaw)
	return {center.x + w.x, pos.y, center.z + w.z}
}

@(private)
point_in_rot_aabb :: proc(pos, center: Vec3, half: Vec2, yaw, margin: f32) -> bool {
	p := rot_y({pos.x - center.x, 0, pos.z - center.z}, -yaw)
	return abs(p.x) < half.x + margin && abs(p.z) < half.y + margin
}

@(private)
push_out_circle :: proc(pos, center: Vec3, excl_radius: f32) -> Vec3 {
	dx := pos.x - center.x
	dz := pos.z - center.z
	d2 := dx * dx + dz * dz
	if d2 >= excl_radius * excl_radius {
		return pos
	}
	if d2 > 1e-8 {
		d := math.sqrt(d2)
		push := excl_radius - d
		return {pos.x + (dx / d) * push, pos.y, pos.z + (dz / d) * push}
	}
	return {center.x + excl_radius, pos.y, center.z}
}

resolve_solid_obstacles :: proc(pos: Vec3, radius: f32) -> Vec3 {
	res := pos

	// Buildings & counter
	res = push_out_rot_aabb(res, {14.1, 0, 32.5}, {4.10, 3.40}, -0.18, radius)      // Cloud & Pine Inn
	res = push_out_rot_aabb(res, Vec3{14.1, 0, 32.5} + rot_y({-5.65, 0, -1.45}, -0.18), {0.3626, 0.3234}, -0.18, radius) // Inn South Lion
	res = push_out_rot_aabb(res, Vec3{14.1, 0, 32.5} + rot_y({-5.65, 0,  1.45}, -0.18), {0.3626, 0.3234}, -0.18, radius) // Inn North Lion
	res = push_out_rot_aabb(res, {-13.9, 0, 29.5}, {3.60, 3.00}, 0.22, radius)      // Village Tea Shop
	res = push_out_rot_aabb(res, {-7.90, 0, 28.16}, {0.50, 1.50}, 0.22, radius)     // Tea Shop Counter
	res = push_out_rot_aabb(res, {12.0, 0, 42.0}, {3.20, 2.70}, -0.45, radius)      // Northern Cottage
	res = push_out_rot_aabb(res, {-11.0, 0, 40.5}, {3.00, 2.60}, 0.35, radius)      // Western Cottage
	res = push_out_rot_aabb(res, {16.5, 0, 22.0}, {2.90, 2.50}, -0.65, radius)      // Southern Cottage
	res = push_out_rot_aabb(res, {-3.6, 0, 2.3}, {2.05, 1.55}, 0.0, radius)         // Riverside Millhouse

	// Village Entrance Paifang stone piers at z = 21.5
	paifang_x := road_center_x(21.5)
	res = push_out_rot_aabb(res, {paifang_x - 3.2, 0, 21.5}, {0.71, 0.83}, 0.0, radius)
	res = push_out_rot_aabb(res, {paifang_x + 3.2, 0, 21.5}, {0.71, 0.83}, 0.0, radius)

	// Northern Pass Gate pillars (+/-3.1 in gate-local space) & closed toll bar (x in [-3.45, 2.75], z = 0.36)
	gx, gz, gyaw := northern_pass_frame()
	g_base := Vec3{gx, 0, gz}
	res = push_out_rot_aabb(res, g_base + rot_y({-3.1, 0, 0.0}, gyaw), {0.55, 0.55}, gyaw, radius)
	res = push_out_rot_aabb(res, g_base + rot_y({3.1, 0, 0.0}, gyaw), {0.55, 0.55}, gyaw, radius)
	res = push_out_rot_aabb(res, g_base + rot_y({-0.35, 0, 0.36}, gyaw), {3.10, 0.098}, gyaw, radius)

	// Village Square Well, Inn Noticeboard & Mountain Spring granite basin
	res = push_out_rot_aabb(res, {-0.5, 0, 34.5}, {1.05, 1.05}, 0.0, radius)
	res = push_out_rot_aabb(res, {7.2, 0, 30.8}, {0.79, 0.11}, -0.18, radius)
	res = push_out_rot_aabb(res, {SPRING_POS.x, 0, SPRING_POS.z}, {1.18, 1.18}, 0.0, radius)

	// Overlook Rest Pavilion (Liangting at {0, 0, -20.5}, yaw 0.28): 4 structural columns & 2 perimeter benches
	lt_base := Vec3{0.0, 0.0, -20.5}
	lt_yaw: f32 = 0.28
	for sx in ([2]f32{-1.38, 1.38}) {
		for sz in ([2]f32{-1.38, 1.38}) {
			res = push_out_rot_aabb(res, lt_base + rot_y({sx, 0, sz}, lt_yaw), {0.23, 0.23}, lt_yaw, radius)
		}
	}
	for sz in ([2]f32{-1.18, 1.18}) {
		res = push_out_rot_aabb(res, lt_base + rot_y({0.0, 0, sz}, lt_yaw), {1.16, 0.23}, lt_yaw, radius)
	}

	// Overlook Stele, Weiqi Table + Stools & three carved stone cliff balustrades (East, North, South)
	res = push_out_rot_aabb(res, {8.0, 0, -17.5}, {0.55, 0.38}, -0.35, radius)
	res = push_out_rot_aabb(res, {6.6, 0, -16.2}, {0.62, 0.62}, 0.0, radius)
	res = push_out_rot_aabb(res, {5.72, 0, -16.04}, {0.24, 0.24}, 0.0, radius)
	res = push_out_rot_aabb(res, {7.48, 0, -16.36}, {0.24, 0.24}, 0.0, radius)
	res = push_out_rot_aabb(res, {9.2, 0, -17.0}, {0.20, 3.25}, 0.0, radius)
	res = push_out_rot_aabb(res, {6.2, 0, -20.1}, {3.15, 0.20}, 0.0, radius)
	res = push_out_rot_aabb(res, {6.2, 0, -13.9}, {3.15, 0.20}, 0.0, radius)

	// Bridge Parapets & Approach Bollards (smooth AABB push-out with end-face collision, zero sideways snap)
	b_cx, b_rz, b_yaw := bridge_frame()
	b_base := Vec3{b_cx, 0, b_rz}
	res = push_out_rot_aabb(res, b_base + rot_y({-2.36, 0, 0.0}, b_yaw), {0.22, 6.6}, b_yaw, radius)
	res = push_out_rot_aabb(res, b_base + rot_y({ 2.36, 0, 0.0}, b_yaw), {0.22, 6.6}, b_yaw, radius)
	for sx in ([2]f32{-1.0, 1.0}) {
		for sz in ([2]f32{-1.0, 1.0}) {
			bol_c := b_base + rot_y({sx * 2.40, 0, sz * 6.88}, b_yaw)
			res = push_out_circle(res, bol_c, 0.21 + radius)
		}
	}
	return res
}

@(private)
keep_camera_clear_of_buildings :: proc(cam_pos, cam_target: Vec3) -> Vec3 {
	Building_Box :: struct {
		center: Vec3,
		half:   Vec2,
		yaw:    f32,
		height: f32,
	}
	buildings := [6]Building_Box{
		{{14.1, 0, 32.5}, {4.10, 3.40}, -0.18, 8.0},
		{{-13.9, 0, 29.5}, {3.60, 3.00}, 0.22, 6.0},
		{{12.0, 0, 42.0}, {3.20, 2.70}, -0.45, 5.8},
		{{-11.0, 0, 40.5}, {3.00, 2.60}, 0.35, 5.8},
		{{16.5, 0, 22.0}, {2.90, 2.50}, -0.65, 5.8},
		{{-3.6, 0, 2.3}, {2.05, 1.55}, 0.0, 5.2},
	}

	best_t: f32 = 1.0

	// 1. Target-to-camera segment intersection against every padded rotated building box
	for b in buildings {
		base_y := terrain_height(b.center.x, b.center.z)
		p0_xz := rot_y({cam_target.x - b.center.x, 0, cam_target.z - b.center.z}, -b.yaw)
		p1_xz := rot_y({cam_pos.x - b.center.x, 0, cam_pos.z - b.center.z}, -b.yaw)
		p0 := Vec3{p0_xz.x, cam_target.y, p0_xz.z}
		d := Vec3{p1_xz.x - p0_xz.x, cam_pos.y - cam_target.y, p1_xz.z - p0_xz.z}

		box_min := Vec3{-(b.half.x + 0.35), base_y - 2.0, -(b.half.y + 0.35)}
		box_max := Vec3{ (b.half.x + 0.35), base_y + b.height + 0.25, (b.half.y + 0.35)}

		t_enter: f32 = -1e9
		t_exit: f32 = 1e9
		hit := true
		for axis in 0 ..< 3 {
			if abs(d[axis]) < 1e-7 {
				if p0[axis] < box_min[axis] || p0[axis] > box_max[axis] {
					hit = false
					break
				}
			} else {
				t0 := (box_min[axis] - p0[axis]) / d[axis]
				t1 := (box_max[axis] - p0[axis]) / d[axis]
				if t0 > t1 {
					t0, t1 = t1, t0
				}
				t_enter = max(t_enter, t0)
				t_exit = min(t_exit, t1)
				if t_enter > t_exit {
					hit = false
					break
				}
			}
		}
		if hit && t_exit > 0.0 && t_enter < 1.0 {
			if t_enter > 0.0 {
				best_t = min(best_t, max(t_enter - 0.005, 0.01))
			} else if t_exit > 0.05 {
				best_t = min(best_t, 0.01)
			}
		}
	}

	// 2. Target-to-camera segment intersection against twin bridge lantern masts (X = +/-2.36, Z = 0, Y = 4.23..6.47, R = 0.21)
	b_cx, b_rz, b_yaw := bridge_frame()
	lp0_xz := rot_y({cam_target.x - b_cx, 0, cam_target.z - b_rz}, -b_yaw)
	lp1_xz := rot_y({cam_pos.x - b_cx, 0, cam_pos.z - b_rz}, -b_yaw)
	lp0 := Vec3{lp0_xz.x, cam_target.y, lp0_xz.z}
	ld := Vec3{lp1_xz.x - lp0_xz.x, cam_pos.y - cam_target.y, lp1_xz.z - lp0_xz.z}
	MAST_R :: f32(0.21)
	MAST_Y_MIN :: f32(4.23)
	MAST_Y_MAX :: f32(6.47)

	for sx in ([2]f32{-1.0, 1.0}) {
		ox := lp0.x - sx * 2.36
		oz := lp0.z
		a := ld.x * ld.x + ld.z * ld.z
		b := 2.0 * (ox * ld.x + oz * ld.z)
		c := ox * ox + oz * oz - MAST_R * MAST_R

		tx0: f32 = -1e9
		tx1: f32 = 1e9
		if a > 1e-8 {
			disc := b * b - 4.0 * a * c
			if disc < 0.0 {
				continue
			}
			sq := math.sqrt(disc)
			tx0 = (-b - sq) / (2.0 * a)
			tx1 = (-b + sq) / (2.0 * a)
		} else if c > 0.0 {
			continue
		}

		ty0: f32 = -1e9
		ty1: f32 = 1e9
		if abs(ld.y) > 1e-7 {
			ty0 = (MAST_Y_MIN - lp0.y) / ld.y
			ty1 = (MAST_Y_MAX - lp0.y) / ld.y
			if ty0 > ty1 {
				ty0, ty1 = ty1, ty0
			}
		} else if lp0.y < MAST_Y_MIN || lp0.y > MAST_Y_MAX {
			continue
		}

		t_enter := max(tx0, ty0)
		t_exit := min(tx1, ty1)
		if t_enter <= t_exit && t_exit > 0.0 && t_enter < 1.0 {
			if t_enter > 0.0 {
				best_t = min(best_t, max(t_enter - 0.005, 0.01))
			} else if t_exit > 0.05 {
				best_t = min(best_t, 0.01)
			}
		}
	}

	if best_t < 1.0 {
		return lerp_vec3(cam_target, cam_pos, best_t)
	}
	return cam_pos
}

init_game_state :: proc(g: ^Game_State) {
	load_game_data(g)
	load_settings_only(g)
	g.has_saved_game = save_file_exists()
	reset_run_state(g, nil, .Title_Screen)
}

@(private)
init_tax_clerk :: proc(g: ^Game_State) {
	start_z: f32 = 25.0
	start_x := road_center_x(start_z) + 1.8
	lin_idx := int(Companion_ID.Lin_Cheng)
	lin_retired := g.companions[lin_idx].stage >= 2 || g.companions[lin_idx].keepsake_gifted
	lin_on_road := is_companion_active_on_road(g, lin_idx)
	g.tax_clerk = Tax_Clerk{
		active = !lin_retired && !lin_on_road,
		pos    = {start_x, terrain_height(start_x, start_z), start_z},
		yaw    = 0.0,
	}
}

@(private)
update_water_temp :: proc(g: ^Game_State) {
	// Charcoal drifts gently between 78 C (delicate green/white sweet spot) and 98 C (rolling boil for oolong/dark tea)
	g.merchant.brazier_heat = clamp(g.merchant.brazier_heat, 0.0, 1.0)
	g.water_temp_c = 76.0 + g.merchant.brazier_heat * 22.0
}

reset_run_state :: proc(g: ^Game_State, audio: ^Audio_State, start_mode: Game_Mode) {
	saved_settings := g.settings
	saved_settings.shader_style = clamp(saved_settings.shader_style, int(min(Shader_Style)), int(max(Shader_Style)))

	g.day_number = 1
	g.day_time = 0.20 // Crisp Mid-Qing sunlit afternoon on launch
	g.time_paused = false
	g.elapsed_time = 0.0
	g.rain_wetness = 0.08
	g.weather = .Clear
	g.settings = saved_settings
	g.shader_style = Shader_Style(g.settings.shader_style)
	g.mode = start_mode
	g.seated_seats = {-1, -1, -1}
	g.seat_tea = {-1, -1, -1}
	g.active_seat = 0
	g.seated_customer = -1
	g.cam_yaw = math.PI + 0.14 // Frame the winding road downhill toward Overlook, Bridge & Village
	g.cam_pitch = 0.24
	g.mouse_dragging = false
	g.fp_look_yaw = 0.0
	g.fp_look_pitch = 0.0

	g.brew_phase = .Idle
	g.brew_progress = 0.0
	g.brew_quality = 0.0
	g.pour_tilt = 0.0
	g.cup_fill = 0.0
	g.steep_number = 1
	g.offered_second_steep = false
	g.second_steep_available = false
	g.second_steep_bitter = false
	g.is_story_pour = false
	g.cake_paired_this_cup = false
	g.poured_tea_idx = 0
	g.poured_temp_ideal = true
	g.poured_temp_c = 90.0
	g.poured_poetic_hour = false
	g.first_steep_progress = 0.0
	g.first_steep_poetic = false
	g.steam_bloom = 0.0
	g.first_brew_spot = 0.0

	g.dialogue_lock_timer = 0.0
	g.pour_arm_gate = false
	g.event_outcome_active = false
	set_dialogue_rumor(g, "")
	set_dialogue_payout(g, "")
	set_event_outcome(g, "")

	g.rumor_insight = false
	g.heard_rumors = {}
	g.first_cup = {}

	g.shop_cursor = 0
	g.reflection_idx = 0
	g.slept_in_inn = false
	g.onboarding = {}
	g.pause_cursor = 0
	g.pause_return_mode = .Exploring
	g.has_saved_game = save_file_exists()
	g.wants_quit = false
	g.wants_fullscreen_toggle = false
	g.active_secret = -1
	g.secret_just_found = false
	g.active_ending = -1
	g.secrets_found = 0
	g.total_cups_brewed = 0
	g.walk_cycle = 0.0
	g.step_accum = 0.0
	g.merchant_moving = false
	g.journal_tab = 0
	g.journal_cursor = {}
	g.journal_return_mode = .Exploring
	g.active_event_idx = -1
	g.event_dialogue_stage = 0
	g.encounter_runner = {}
	g.is_story_pour = false
	g.ui_click_zone_count = 0
	g.last_served_companion = -1
	g.last_served_archetype = -1
	g.last_event_day = 0
	g.road_walk_dist = 0.0
	g.seen_events = {}

	g.toasts = {}
	g.toast_head = 0
	clear(&g.world_flags)

	// Phase I Story Core: 6 Recurring Souls & Xiao-He's Margin-Annotated Analects
	for i in 0 ..< NUM_COMPANIONS {
		g.companions[i] = Companion_Memory{
			last_tea_idx = -1,
		}
	}
	g.analects_notes_unlocked = {}
	g.teas_tasted = {}
	g.lin_cheng_mercy = false
	ensure_starting_analects_notes(g)

	for i in 0 ..< len(g.secrets) {
		g.secrets[i].discovered = false
	}

	// Authentic humble starter kit before the Opening Dilemma: 1 tea brick (4 cups), water jug, Analects, 5 copper
	start_z: f32 = -24.0
	start_x := road_center_x(start_z)
	g.merchant = Merchant{
		pos            = {start_x, terrain_height(start_x, start_z), start_z},
		yaw            = 0.0,
		copper         = 5,
		water_cups     = 4,
		max_water_cups = 4,
		fatigue        = 0.05,
		yi             = 1,
		li             = 0,
		selected_tea   = 0,
		brazier_heat   = 0.78,
		stall_tier     = .Biandan_Mat,
		vessel_tier    = .Clay_Kettle,
	}
	g.merchant.tea_stock[0] = 4 // 1 compressed tea brick = 4 brewed cups
	update_water_temp(g)
	roll_daily_market_and_weather(g)
	pick_active_maxims(g, -1)

	spawn_initial_travelers(g)
	init_tax_clerk(g)

	if start_mode == .Opening_Dilemma {
		g.dialogue_lock_timer = 0.55
		set_opening_dilemma_subtitle(g)
		if audio != nil {
			audio_play_guzheng_chord(audio, true)
		}
	} else {
		g.subtitle_len = 0
		g.speaker_len = 0
		g.subtitle = ""
		g.subtitle_speaker = ""
		g.subtitle_timer = 0.0
	}
}

@(private)
set_opening_dilemma_subtitle :: proc(g: ^Game_State) {
	set_subtitle(g, "First Morning - Lao Gu",
		"Five wen, one Qionglai brick, Xiao-He's chipped clay cup, and his margin-annotated Analects. [1] Buy kettle & cups (3c) to walk north, or [2] trade the brick for wine and a warm bed.",
		18.0)
}

// Shared Phase I helpers exported for both world.odin and renderer.odin
customer_display_name :: proc(g: ^Game_State, c: Customer) -> string {
	if g == nil {
		return "Traveler"
	}
	if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
		return g.companions_def[c.companion_idx].name
	}
	if len(g.archetypes) > 0 {
		idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
		return g.archetypes[idx].archetype
	}
	return "Traveler"
}

customer_display_title :: proc(g: ^Game_State, c: Customer) -> string {
	if g != nil && c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
		return g.companions_def[c.companion_idx].title
	}
	return ""
}

customer_hat_style :: proc(g: ^Game_State, c: Customer) -> string {
	if g != nil {
		if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
			if len(g.companions_def[c.companion_idx].hat_style) > 0 {
				return g.companions_def[c.companion_idx].hat_style
			}
		} else if len(g.archetypes) > 0 {
			idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
			if len(g.archetypes[idx].hat_style) > 0 {
				return g.archetypes[idx].hat_style
			}
		}
	}
	return "guapimao"
}

customer_robe_rgb :: proc(g: ^Game_State, c: Customer) -> [3]f32 {
	if g != nil {
		if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
			return g.companions_def[c.companion_idx].robe_rgb
		}
		if len(g.archetypes) > 0 {
			idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
			return g.archetypes[idx].robe_rgb
		}
	}
	return {0.28, 0.32, 0.40}
}

count_teas_tasted :: proc(g: ^Game_State) -> int {
	if g == nil {
		return 0
	}
	n := 0
	limit := min(len(g.teas), len(g.teas_tasted))
	for i in 0 ..< limit {
		if g.teas_tasted[i] {
			n += 1
		}
	}
	return n
}

unlock_analects_note_by_id :: proc(g: ^Game_State, audio: ^Audio_State, id: string, silent := false) {
	if g == nil || len(id) == 0 {
		return
	}
	limit := min(len(g.annotated_analects), len(g.analects_notes_unlocked))
	for i in 0 ..< limit {
		if g.annotated_analects[i].id == id {
			if !g.analects_notes_unlocked[i] {
				g.analects_notes_unlocked[i] = true
				if !silent {
					push_toast(g, "XIAO-HE'S ROAD MEMORY UNLOCKED [J]", TOAST_BRASS, 3.0)
					if audio != nil {
						audio_play_xiaohe_lullaby(audio)
					}
				}
			}
			return
		}
	}
}

mark_tea_tasted :: proc(g: ^Game_State, audio: ^Audio_State, tea_idx: int) {
	if g == nil || tea_idx < 0 || tea_idx >= len(g.teas) || tea_idx >= len(g.teas_tasted) {
		return
	}
	if g.teas_tasted[tea_idx] {
		return
	}
	g.teas_tasted[tea_idx] = true
	tea_id := g.teas[tea_idx].id
	if len(tea_id) == 0 {
		return
	}
	limit := min(len(g.annotated_analects), len(g.analects_notes_unlocked))
	for i in 0 ..< limit {
		if g.annotated_analects[i].unlock_tea_id == tea_id {
			if !g.analects_notes_unlocked[i] {
				g.analects_notes_unlocked[i] = true
				push_toast(g, "XIAO-HE'S MARGIN NOTE UNLOCKED [J]", TOAST_BRASS, 3.0)
				if audio != nil {
					audio_play_xiaohe_lullaby(audio)
				}
			}
			break
		}
	}
}

@(private)
ensure_starting_analects_notes :: proc(g: ^Game_State) {
	if g == nil {
		return
	}
	unlock_analects_note_by_id(g, nil, "departure_qionglai", true)
	rb_idx := find_tea_index_by_id(g, "road_brick")
	if rb_idx >= 0 && rb_idx < len(g.teas) && rb_idx < len(g.teas_tasted) {
		g.teas_tasted[rb_idx] = true
	} else if len(g.teas_tasted) > 0 {
		g.teas_tasted[0] = true
	}
	limit := min(len(g.annotated_analects), len(g.analects_notes_unlocked))
	for i in 0 ..< limit {
		if g.annotated_analects[i].unlock_tea_id == "road_brick" || g.annotated_analects[i].id == "tea_road_brick" {
			g.analects_notes_unlocked[i] = true
		}
	}
}

is_companion_active_on_road :: proc(g: ^Game_State, comp_idx: int, exclude_cust: int = -1) -> bool {
	if g == nil || comp_idx < 0 || comp_idx >= NUM_COMPANIONS {
		return false
	}
	for i in 0 ..< len(g.customers) {
		if i == exclude_cust {
			continue
		}
		if g.customers[i].active && g.customers[i].companion_idx == comp_idx {
			return true
		}
	}
	return false
}

@(private)
is_archetype_active_on_road :: proc(g: ^Game_State, arch_idx: int, exclude_cust: int = -1) -> bool {
	if g == nil || arch_idx < 0 {
		return false
	}
	for i in 0 ..< len(g.customers) {
		if i == exclude_cust {
			continue
		}
		c := g.customers[i]
		if c.active && c.companion_idx < 0 && c.archetype_idx == arch_idx {
			return true
		}
	}
	return false
}

@(private)
is_same_customer_identity :: proc(a, b: Customer) -> bool {
	if a.companion_idx >= 0 || b.companion_idx >= 0 {
		return a.companion_idx >= 0 && a.companion_idx == b.companion_idx
	}
	return a.archetype_idx == b.archetype_idx
}

@(private)
is_same_as_last_served :: proc(g: ^Game_State, c: Customer) -> bool {
	if g == nil {
		return false
	}
	if c.companion_idx >= 0 {
		return g.last_served_companion == c.companion_idx
	}
	return g.last_served_archetype >= 0 && g.last_served_archetype == c.archetype_idx
}

@(private)
is_same_as_any_seated_or_approaching :: proc(g: ^Game_State, c: Customer, exclude_cust: int) -> bool {
	if g == nil {
		return false
	}
	for i in 0 ..< len(g.customers) {
		if i == exclude_cust {
			continue
		}
		other := g.customers[i]
		if other.active && (other.state == .Seated || other.state == .Approaching_Stall) {
			if is_same_customer_identity(c, other) {
				return true
			}
		}
	}
	return false
}

@(private)
is_companion_eligible_act1 :: proc(g: ^Game_State, comp_idx: int, exclude_cust: int = -1) -> bool {
	if g == nil || comp_idx < 0 || comp_idx >= len(g.companions_def) || comp_idx >= NUM_COMPANIONS {
		return false
	}
	if g.companions_def[comp_idx].act_introduced > 1 {
		return false
	}
	if comp_idx == int(Companion_ID.Lin_Cheng) && !g.lin_cheng_mercy {
		return false
	}
	if comp_idx == g.last_served_companion {
		return false
	}
	if is_companion_active_on_road(g, comp_idx, exclude_cust) {
		return false
	}
	return true
}

@(private)
pick_act1_companion :: proc(g: ^Game_State, exclude_cust: int = -1) -> int {
	if len(g.companions_def) == 0 {
		return -1
	}
	gao_idx := int(Companion_ID.Gao_Tieshan)
	xu_idx := int(Companion_ID.Xu_Wenyuan)

	// Day 1 early reunion bias: strongly prefer Old Iron-Back Gao if unmet and not already on the road
	if g.day_number <= 1 && g.total_cups_brewed == 0 && gao_idx < NUM_COMPANIONS && !g.companions[gao_idx].met {
		if is_companion_eligible_act1(g, gao_idx, exclude_cust) && rand.int_max(100) < 80 {
			return gao_idx
		}
	}

	// At Scholar's Overlook, give Xu Wenyuan ~45% spawn priority when not already active
	if is_stall_at_overlook(g) {
		if is_companion_eligible_act1(g, xu_idx, exclude_cust) && rand.int_max(100) < 45 {
			return xu_idx
		}
		others: [NUM_COMPANIONS]int
		other_n := 0
		for ci in 0 ..< min(len(g.companions_def), NUM_COMPANIONS) {
			if ci == xu_idx {
				continue
			}
			if is_companion_eligible_act1(g, ci, exclude_cust) {
				others[other_n] = ci
				other_n += 1
			}
		}
		if other_n > 0 && rand.int_max(100) < 18 {
			return others[rand.int_max(other_n)]
		}
		return -1
	}

	// Main road: ~35% combined chance across eligible Act I companions not currently active
	eligible: [NUM_COMPANIONS]int
	elig_n := 0
	priority: [NUM_COMPANIONS]int
	prio_n := 0
	for ci in 0 ..< min(len(g.companions_def), NUM_COMPANIONS) {
		if is_companion_eligible_act1(g, ci, exclude_cust) {
			eligible[elig_n] = ci
			elig_n += 1
			if !g.companions[ci].keepsake_gifted {
				priority[prio_n] = ci
				prio_n += 1
			}
		}
	}
	if elig_n > 0 && rand.int_max(100) < 35 {
		if prio_n > 0 && rand.int_max(100) < 70 {
			return priority[rand.int_max(prio_n)]
		}
		return eligible[rand.int_max(elig_n)]
	}
	return -1
}

@(private)
assign_customer_companion :: proc(g: ^Game_State, c: ^Customer, comp_idx: int) {
	if comp_idx < 0 || comp_idx >= len(g.companions_def) || comp_idx >= NUM_COMPANIONS {
		assign_customer_archetype(g, c, next_road_archetype(g))
		return
	}
	def := g.companions_def[comp_idx]
	c.companion_idx = comp_idx
	c.archetype_idx = 0
	c.greeted = false
	pref_idx := find_tea_index_by_id(g, def.preferred_tea)
	c.requested_tea = pref_idx
}

@(private)
assign_road_traveler :: proc(g: ^Game_State, cust_idx: int, avoid_current_companion: bool = false) {
	if cust_idx < 0 || cust_idx >= len(g.customers) {
		return
	}
	exclude := avoid_current_companion ? -1 : cust_idx
	comp_idx := pick_act1_companion(g, exclude)
	if comp_idx >= 0 {
		assign_customer_companion(g, &g.customers[cust_idx], comp_idx)
	} else {
		assign_customer_archetype(g, &g.customers[cust_idx], next_road_archetype(g, exclude))
	}
}

@(private)
spawn_initial_travelers :: proc(g: ^Game_State) {
	start_zs := [6]f32{-20.0, -34.0, -7.0, 5.0, 19.0, 33.0}
	start_dirs := [6]f32{-1.0, 1.0, 1.0, -1.0, 1.0, -1.0}
	arch_count := max(len(g.archetypes), 1)
	for i in 0 ..< len(g.customers) {
		rz := start_zs[i]
		rx := road_center_x(rz) + (f32(i % 2) * 1.4 - 0.7)
		g.customers[i] = Customer{
			active        = true,
			companion_idx = -1,
			road_z        = rz,
			road_dir      = start_dirs[i],
			walk_speed    = 1.60 + f32(i) * 0.14,
			pos           = {rx, terrain_height(rx, rz), rz},
			state         = .Walking_Road,
		}
	}
	g.world_flags["next_arch_idx"] = 0

	// On Day 1 before the first cup, place Old Iron-Back Gao in slot 0 right along the road heading toward Lao Gu (-20 -> -24)
	fresh_run := g.day_number <= 1 && g.total_cups_brewed == 0
	gao_idx := int(Companion_ID.Gao_Tieshan)
	xu_idx := int(Companion_ID.Xu_Wenyuan)
	gao_placed := false
	if fresh_run && gao_idx < len(g.companions_def) && !g.companions[gao_idx].met {
		assign_customer_companion(g, &g.customers[0], gao_idx)
		gao_placed = true
	}

	for i in 0 ..< len(g.customers) {
		if i == 0 && gao_placed {
			continue
		}
		// Place Xu Wenyuan near Qingxi Bridge (z=5.0 walking north toward Overlook) on a fresh run
		if i == 3 && fresh_run && xu_idx < len(g.companions_def) && !g.companions[xu_idx].met && !is_companion_active_on_road(g, xu_idx, i) {
			assign_customer_companion(g, &g.customers[i], xu_idx)
			continue
		}
		if !fresh_run {
			assign_road_traveler(g, i, false)
		} else {
			assign_customer_archetype(g, &g.customers[i], next_archetype_index(g) % arch_count)
		}
	}
}

@(private)
next_archetype_index :: proc(g: ^Game_State, exclude_cust: int = -1) -> int {
	arch_count := len(g.archetypes)
	if arch_count <= 0 {
		return 0
	}
	start := g.world_flags["next_arch_idx"] % arch_count
	// Pass 1: avoid both the customer just served and any ambient archetype already on the road
	for step in 0 ..< arch_count {
		cand := (start + step) % arch_count
		if cand == g.last_served_archetype || is_archetype_active_on_road(g, cand, exclude_cust) {
			continue
		}
		g.world_flags["next_arch_idx"] = (cand + 1) % arch_count
		return cand
	}
	// Pass 2 (tiny archetype fallback): still strictly avoid repeating the last served customer
	for step in 0 ..< arch_count {
		cand := (start + step) % arch_count
		if cand == g.last_served_archetype {
			continue
		}
		g.world_flags["next_arch_idx"] = (cand + 1) % arch_count
		return cand
	}
	g.world_flags["next_arch_idx"] = (start + 1) % arch_count
	return start
}

@(private)
assign_customer_archetype :: proc(g: ^Game_State, c: ^Customer, arch_idx: int) {
	c.companion_idx = -1
	c.archetype_idx = arch_idx
	c.greeted = false
	c.requested_tea = 0
	if len(g.archetypes) > 0 && arch_idx >= 0 && arch_idx < len(g.archetypes) {
		c.requested_tea = find_tea_index_by_id(g, g.archetypes[arch_idx].preferred_tea)
	}
}

push_toast :: proc(g: ^Game_State, text: string, color: Vec4, duration: f32 = 2.4) {
	slot := g.toast_head % MAX_TOASTS
	t := &g.toasts[slot]
	n := copy(t.text_buf[:], text)
	t.text_len = n
	t.color = color
	t.timer = duration
	t.duration = duration
	g.toast_head = (slot + 1) % MAX_TOASTS
}

set_subtitle :: proc(g: ^Game_State, speaker, text: string, duration: f32) {
	sn := copy(g.speaker_buf[:], speaker)
	tn := copy(g.subtitle_buf[:], text)
	g.speaker_len = sn
	g.subtitle_len = tn
	g.subtitle_speaker = string(g.speaker_buf[:sn])
	g.subtitle = string(g.subtitle_buf[:tn])
	g.subtitle_timer = duration
}

set_dialogue_rumor :: proc(g: ^Game_State, text: string) {
	n := copy(g.dialogue_rumor_buf[:], text)
	g.dialogue_rumor_len = n
	g.dialogue_rumor = string(g.dialogue_rumor_buf[:n])
}

set_dialogue_payout :: proc(g: ^Game_State, text: string) {
	n := copy(g.dialogue_payout_buf[:], text)
	g.dialogue_payout_len = n
	g.dialogue_payout = string(g.dialogue_payout_buf[:n])
}

set_event_outcome :: proc(g: ^Game_State, text: string) {
	n := copy(g.event_outcome_buf[:], text)
	g.event_outcome_len = n
	g.event_outcome = string(g.event_outcome_buf[:n])
}

weather_label :: proc(w: Weather_Kind) -> string {
	switch w {
	case .Clear: return "CLEAR"
	case .Misty: return "MISTY"
	case .Rainy: return "RAINY"
	}
	return "CLEAR"
}

max_stall_seats :: proc(tier: Stall_Tier) -> int {
	switch tier {
	case .Biandan_Mat:     return 1
	case .Handcart:        return 2
	case .Mobile_Teahouse: return 3
	}
	return 1
}

SEAT_ORDER :: [3]int{1, 0, 2}

seat_order_index :: proc(seat: int) -> int {
	for s, i in SEAT_ORDER {
		if s == seat {
			return i
		}
	}
	return 1
}

seat_local_offset :: proc(seat_idx: int) -> Vec3 {
	switch seat_idx {
	case 0: return {0.0, 0.0, 1.45}
	case 1: return {-0.95, 0.0, 1.45}
	case 2: return {0.95, 0.0, 1.45}
	}
	return {0.0, 0.0, 1.45}
}

pour_rate :: proc(tea_id: string) -> f32 {
	switch tea_id {
	case "green", "white", "jasmine":
		return 0.85
	case "road_brick":
		return 1.10
	}
	return 1.0
}

count_heard_rumors :: proc(g: ^Game_State) -> int {
	n := 0
	limit := min(len(g.heard_rumors), len(g.archetypes))
	for i in 0 ..< limit {
		if g.heard_rumors[i] {
			n += 1
		}
	}
	return n
}

count_unlocked_endings :: proc(g: ^Game_State) -> int {
	n := 0
	for u in g.settings.unlocked_endings {
		if u {
			n += 1
		}
	}
	return n
}

@(private)
world_non_gate_secret_count :: proc(g: ^Game_State) -> int {
	n := 0
	for s in g.secrets {
		if s.id != "northern_pass_gate" {
			n += 1
		}
	}
	return n
}

journal_tab_item_count :: proc(g: ^Game_State, tab: int) -> int {
	switch tab {
	case 0: return max(len(g.annotated_analects), 1)
	case 1: return max(len(g.companions_def), 1)
	case 2: return max(len(g.teas), 1)
	case 3: return max(len(g.secrets) + 5, 1)
	}
	return 1
}

open_travel_journal :: proc(g: ^Game_State, audio: ^Audio_State) {
	if g.mode != .Travel_Journal {
		g.journal_return_mode = g.mode
	}
	g.mode = .Travel_Journal
	g.journal_tab = clamp(g.journal_tab, 0, 3)
	cnt := max(journal_tab_item_count(g, g.journal_tab), 1)
	g.journal_cursor[g.journal_tab] = clamp(g.journal_cursor[g.journal_tab], 0, cnt - 1)
	audio_play_page_turn(audio)
	if g.journal_tab == 0 {
		audio_play_xiaohe_lullaby(audio)
	}
}

tea_ideal_temp_c :: proc(tea_id: string) -> f32 {
	switch tea_id {
	case "green", "white", "jasmine":
		return 80.0
	}
	return 95.0
}

is_temp_ideal :: proc(tea_id: string, temp_c: f32) -> bool {
	return abs(temp_c - tea_ideal_temp_c(tea_id)) <= 7.0
}

is_in_village_square :: proc(pos: Vec3) -> bool {
	return pos.z >= VILLAGE_SQUARE_Z_MIN && pos.z <= VILLAGE_SQUARE_Z_MAX && abs(pos.x) <= 18.0
}

is_near_wild_grove :: proc(g: ^Game_State) -> bool {
	return dist_xz(g.merchant.pos, WILD_GROVE_POS) < 4.8
}

// Scholar's Overlook shared predicates (package-visible for both world.odin and renderer.odin)
is_stall_at_overlook :: proc(g: ^Game_State) -> bool {
	return g.merchant.stall_pitched && dist_xz(g.merchant.stall_pos, OVERLOOK_POS) < 6.0
}

is_poetic_hour :: proc(day_time: f32) -> bool {
	tw := day_time - math.floor(day_time)
	return tw < 0.20 || (tw >= 0.46 && tw <= 0.62)
}

@(private)
overlook_preferred_tea :: proc(id: string) -> bool {
	switch id {
	case "jasmine", "sheng_puer", "white", "red", "oolong", "liu_bao", "aged_white", "da_hong_pao", "ancient_tree":
		return true
	}
	return false
}

@(private)
is_overlook_literati_hat :: proc(hat_style: string) -> bool {
	switch hat_style {
	case "scholar", "monk", "official":
		return true
	}
	return false
}

@(private)
next_road_archetype :: proc(g: ^Game_State, exclude_cust: int = -1) -> int {
	if !is_stall_at_overlook(g) || len(g.archetypes) == 0 {
		return next_archetype_index(g, exclude_cust)
	}

	// ~78% discerning literati/pilgrims & higher-tier tea seekers (50% scholar/monk/official + 28% fine-tea connoisseurs),
	// ~22% ordinary wayfarers so humble travelers still climb the steps occasionally.
	roll := rand.int_max(100)
	want_bucket := 2 // 0 = literati/pilgrim hat, 1 = other fine-tea seeker, 2 = ordinary wayfarer
	if roll < 50 {
		want_bucket = 0
	} else if roll < 78 {
		want_bucket = 1
	}

	chosen := -1
	matches := 0
	for a, i in g.archetypes {
		if i == g.last_served_archetype || is_archetype_active_on_road(g, i, exclude_cust) {
			continue
		}
		bucket := 2
		if is_overlook_literati_hat(a.hat_style) {
			bucket = 0
		} else if overlook_preferred_tea(a.preferred_tea) {
			bucket = 1
		}
		if bucket != want_bucket {
			continue
		}
		matches += 1
		if rand.int_max(matches) == 0 {
			chosen = i
		}
	}
	if chosen >= 0 {
		return chosen
	}
	return next_archetype_index(g, exclude_cust)
}

@(private)
is_overlook_weiqi_guest :: proc(g: ^Game_State) -> bool {
	if !is_stall_at_overlook(g) {
		return false
	}
	idx := g.seated_customer
	if idx < 0 || idx >= len(g.customers) {
		return false
	}
	c := &g.customers[idx]
	if c.state != .Seated {
		return false
	}
	return is_overlook_literati_hat(customer_hat_style(g, c^))
}

@(private)
overlook_poetic_reply :: proc(g: ^Game_State, cust_idx: int, second_steep: bool) -> string {
	if !is_stall_at_overlook(g) {
		return ""
	}
	seed := abs(g.total_cups_brewed * 7 + cust_idx * 11 + g.day_number * 13)
	poetic_time := is_poetic_hour(g.day_time)
	if second_steep || poetic_time {
		if seed % 3 == 2 {
			return ""
		}
	} else if seed % 2 != 0 {
		return ""
	}

	tw := g.day_time - math.floor(g.day_time)
	pick := (seed / 3) % 4
	if tw < 0.20 && pick < 2 {
		if pick == 0 {
			return "Brother, look there. Dawn mist swallows a thousand peaks, and one thread of road brings us together."
		}
		return "Before the monastery bell strikes, a warm bowl up here wakes the whole ridge. Come, sit a moment."
	}
	if tw >= 0.46 && tw <= 0.62 && pick < 2 {
		if pick == 0 {
			return "Across the valley, one curl of kitchen smoke. Someone down there is expecting a son home before dark."
		}
		return "The far hills grow pale, the near hills turn blue. Laoban, leave the pot here -- the moon is coming over the ridge."
	}
	switch pick {
	case 0:
		return "An old pine, a stone bench, two cups of tea. Tell me, Brother, what more could an emperor buy?"
	case 1:
		return "The river hurries all day. The mountain never moves. Sit, sit -- let us learn a little from the mountain."
	case 2:
		return "Clouds come and go of their own accord. Shifu, your tea has real huigan -- the bitterness goes, and sweetness returns."
	case 3:
		return "From up here, the stone bridge looks like a jade thread and the mule trains like a stroke of ink. One more cup before we part."
	}
	return ""
}

@(private)
apply_daily_market_prices :: proc(g: ^Game_State) {
	for i in 0 ..< len(g.daily_price_mult) {
		g.daily_price_mult[i] = 1.0
	}
	if len(g.teas) == 0 {
		g.daily_craving_tea = 0
		return
	}
	seed := abs(g.day_number * 7 + 2)
	g.daily_craving_tea = seed % len(g.teas)
	if g.daily_craving_tea >= 0 && g.daily_craving_tea < len(g.daily_price_mult) {
		g.daily_price_mult[g.daily_craving_tea] = 1.25
	}
	if g.weather == .Rainy {
		for t, i in g.teas {
			if i < len(g.daily_price_mult) && (t.id == "red" || t.id == "liu_bao") {
				g.daily_price_mult[i] *= 1.30
			}
		}
	}
}

roll_daily_market_and_weather :: proc(g: ^Game_State) {
	if g.day_number <= 1 {
		g.weather = .Clear
	} else {
		seed := abs(g.day_number * 5 + g.total_cups_brewed * 3 + 1)
		g.weather = Weather_Kind(seed % 3)
	}
	apply_daily_market_prices(g)
}

@(private)
maxim_matches_traveler :: proc(maxim_class: string, arch: Traveler_Archetype) -> bool {
	switch maxim_class {
	case "scholar":
		return arch.hat_style == "scholar" || strings.contains(arch.archetype, "Scholar") || strings.contains(arch.archetype, "Poet")
	case "monk":
		return arch.hat_style == "monk" || strings.contains(arch.archetype, "Monk")
	case "official":
		return arch.hat_style == "official" || strings.contains(arch.archetype, "Clerk") || strings.contains(arch.archetype, "Bannerman")
	case "laborer":
		return arch.hat_style == "douli" || strings.contains(arch.archetype, "Porter") || strings.contains(arch.archetype, "Farmer") || strings.contains(arch.archetype, "Boatman") || strings.contains(arch.archetype, "Ferryman") || strings.contains(arch.archetype, "Muleteer") || strings.contains(arch.archetype, "Soldier")
	case "merchant":
		return (arch.hat_style == "guapimao" && !strings.contains(arch.archetype, "Clerk")) || strings.contains(arch.archetype, "Merchant") || strings.contains(arch.archetype, "Caravan") || strings.contains(arch.archetype, "Factor") || strings.contains(arch.archetype, "Peddler")
	}
	return false
}

@(private)
maxim_matches_customer :: proc(g: ^Game_State, maxim_class: string, c: Customer) -> bool {
	if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
		def := g.companions_def[c.companion_idx]
		switch maxim_class {
		case "scholar":
			return def.hat_style == "scholar" || strings.contains(def.title, "Scholar")
		case "monk":
			return def.hat_style == "monk" || strings.contains(def.title, "Monk")
		case "official":
			return def.hat_style == "official" || strings.contains(def.title, "Clerk")
		case "laborer":
			return def.hat_style == "douli" || strings.contains(def.title, "Porter") || strings.contains(def.title, "Apprentice")
		case "merchant":
			return strings.contains(def.title, "Factor") || strings.contains(def.title, "Merchant") || strings.contains(def.title, "Herbalist")
		}
		return false
	}
	if len(g.archetypes) == 0 {
		return false
	}
	a_idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
	return maxim_matches_traveler(maxim_class, g.archetypes[a_idx])
}

@(private)
pick_active_maxims :: proc(g: ^Game_State, cust_idx: int) {
	g.active_maxims = {0, 0, 0}
	if len(g.maxims) == 0 {
		return
	}
	has_cust := cust_idx >= 0 && cust_idx < len(g.customers) && (len(g.archetypes) > 0 || g.customers[cust_idx].companion_idx >= 0)

	stances := [3]string{"sincere", "flattery", "wit"}
	for s in 0 ..< 3 {
		stance := stances[s]
		all_matches: [16]int
		all_n := 0
		class_matches: [16]int
		class_n := 0
		any_matches: [16]int
		any_n := 0

		for mx, i in g.maxims {
			if mx.stance != stance {
				continue
			}
			if all_n < len(all_matches) {
				all_matches[all_n] = i
				all_n += 1
			}
			if has_cust && mx.favored_class != "any" && maxim_matches_customer(g, mx.favored_class, g.customers[cust_idx]) && class_n < len(class_matches) {
				class_matches[class_n] = i
				class_n += 1
			} else if mx.favored_class == "any" && any_n < len(any_matches) {
				any_matches[any_n] = i
				any_n += 1
			}
		}

		seed := abs(g.day_number * 3 + g.total_cups_brewed * 5 + max(cust_idx, 0) * 7 + s)
		if class_n > 0 {
			g.active_maxims[s] = class_matches[seed % class_n]
		} else if any_n > 0 {
			g.active_maxims[s] = any_matches[seed % any_n]
		} else if all_n > 0 {
			g.active_maxims[s] = all_matches[seed % all_n]
		} else {
			g.active_maxims[s] = s % len(g.maxims)
		}
	}
}

@(private)
find_empty_seat :: proc(g: ^Game_State) -> int {
	max_seats := max_stall_seats(g.merchant.stall_tier)
	for s in 0 ..< max_seats {
		if g.seated_seats[s] < 0 {
			return s
		}
	}
	return -1
}

@(private)
find_customer_seat :: proc(g: ^Game_State, cust_idx: int) -> int {
	for s in 0 ..< len(g.seated_seats) {
		if g.seated_seats[s] == cust_idx {
			return s
		}
	}
	return -1
}

@(private)
occupied_seat_count :: proc(g: ^Game_State) -> int {
	count := 0
	max_seats := max_stall_seats(g.merchant.stall_tier)
	for s in 0 ..< max_seats {
		if g.seated_seats[s] >= 0 {
			count += 1
		}
	}
	return count
}

@(private)
select_seat_tea :: proc(g: ^Game_State, idx: int) {
	if len(g.teas) == 0 {
		return
	}
	max_count := min(len(g.teas), len(g.merchant.tea_stock))
	if max_count <= 0 {
		return
	}
	clamped := clamp(idx, 0, max_count - 1)
	g.merchant.selected_tea = clamped
	if g.active_seat >= 0 && g.active_seat < len(g.seat_tea) && g.seated_seats[g.active_seat] >= 0 {
		g.seat_tea[g.active_seat] = clamped
	}
}

@(private)
restore_seat_tea :: proc(g: ^Game_State) {
	if g.active_seat < 0 || g.active_seat >= len(g.seat_tea) || len(g.teas) == 0 {
		return
	}
	saved := g.seat_tea[g.active_seat]
	max_count := min(len(g.teas), len(g.merchant.tea_stock))
	if saved >= 0 && saved < max_count {
		g.merchant.selected_tea = saved
	}
}

@(private)
sync_active_seat :: proc(g: ^Game_State) {
	prev_seat := g.active_seat
	max_seats := max_stall_seats(g.merchant.stall_tier)
	if g.active_seat < 0 || g.active_seat >= max_seats {
		g.active_seat = 0
	}
	if g.seated_seats[g.active_seat] < 0 {
		for cand in SEAT_ORDER {
			if cand < max_seats && g.seated_seats[cand] >= 0 {
				g.active_seat = cand
				break
			}
		}
	}
	g.seated_customer = g.seated_seats[g.active_seat]
	if g.active_seat != prev_seat {
		restore_seat_tea(g)
	}
}

@(private)
auto_select_craved_tea :: proc(g: ^Game_State, cust_idx: int) {
	if cust_idx < 0 || cust_idx >= len(g.customers) || len(g.teas) == 0 || g.steep_number == 2 {
		return
	}
	m := &g.merchant
	n := min(len(g.teas), len(m.tea_stock))
	if n <= 0 {
		return
	}
	wanted := g.customers[cust_idx].requested_tea
	if wanted >= 0 && wanted < n && m.tea_stock[wanted] > 0 {
		select_seat_tea(g, wanted)
		return
	}
	cur := clamp(m.selected_tea, 0, n - 1)
	if m.tea_stock[cur] <= 0 {
		for i in 0 ..< n {
			if m.tea_stock[i] > 0 {
				select_seat_tea(g, i)
				return
			}
		}
	}
}

@(private)
greet_customer :: proc(g: ^Game_State, audio: ^Audio_State, cust_idx: int) {
	if cust_idx < 0 || cust_idx >= len(g.customers) || len(g.teas) == 0 {
		return
	}
	c := &g.customers[cust_idx]
	pref_idx := clamp(c.requested_tea, 0, len(g.teas) - 1)
	pref := g.teas[pref_idx]
	if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) && c.companion_idx < NUM_COMPANIONS {
		ci := c.companion_idx
		def := g.companions_def[ci]
		g.companions[ci].met = true
		stage := clamp(g.companions[ci].stage, 0, 2)
		lines := def.stages[stage]
		set_subtitle(g, def.name, fmt.tprintf("%s (Craves: %s)", lines.greeting, pref.short_name), 6.5)
		if audio != nil {
			audio_play_voice(audio, def.voice_pitch, 7)
		}
		return
	}
	if len(g.archetypes) == 0 {
		return
	}
	arch_idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
	arch := g.archetypes[arch_idx]
	set_subtitle(g, arch.archetype, fmt.tprintf("%s (Craves: %s)", arch.greeting, pref.short_name), 6.5)
	if audio != nil {
		audio_play_voice(audio, arch.voice_pitch, 7)
	}
}

@(private)
try_begin_greeting :: proc(g: ^Game_State, audio: ^Audio_State) -> bool {
	if g.mode != .Brewing_Counter || g.brew_phase != .Idle || g.steep_number == 2 {
		return false
	}
	cust_idx := g.seated_customer
	if cust_idx < 0 || cust_idx >= len(g.customers) || len(g.teas) == 0 {
		return false
	}
	c := &g.customers[cust_idx]
	if c.state != .Seated || c.greeted {
		return false
	}
	is_comp := c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) && c.companion_idx < NUM_COMPANIONS
	if !is_comp && len(g.archetypes) == 0 {
		return false
	}
	c.greeted = true
	g.brew_phase = .Greeting
	g.dialogue_lock_timer = 0.55
	g.pour_arm_gate = true
	g.pour_tilt = 0.0
	set_dialogue_rumor(g, "")
	set_dialogue_payout(g, "")
	auto_select_craved_tea(g, cust_idx)
	pref_idx := clamp(c.requested_tea, 0, len(g.teas) - 1)
	pref := g.teas[pref_idx]
	g.is_story_pour = false
	if is_comp {
		ci := c.companion_idx
		def := g.companions_def[ci]
		g.companions[ci].met = true
		stage := clamp(g.companions[ci].stage, 0, 2)
		lines := def.stages[stage]
		// Signature Act I Emotional Story Pour: Old Iron-Back Gao recognizes Xiao-He's chipped clay cup!
		if ci == int(Companion_ID.Gao_Tieshan) && stage == 1 {
			g.is_story_pour = true
			set_subtitle(g, def.name, lines.greeting, 999.0)
			push_toast(g, "A QUIET CUP -- REMEMBERING LITTLE CRANE", TOAST_BRASS, 3.4)
			audio_play_xiaohe_lullaby(audio)
		} else {
			set_subtitle(g, def.name, fmt.tprintf("%s (Craves: %s)", lines.greeting, pref.short_name), 999.0)
		}
		if audio != nil {
			audio_play_voice(audio, def.voice_pitch, 7)
		}
	} else {
		arch_idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
		arch := g.archetypes[arch_idx]
		set_subtitle(g, arch.archetype, fmt.tprintf("%s (Craves: %s)", arch.greeting, pref.short_name), 999.0)
		if audio != nil {
			audio_play_voice(audio, arch.voice_pitch, 7)
		}
	}
	return true
}

@(private)
advance_greeting :: proc(g: ^Game_State, audio: ^Audio_State) {
	if g.brew_phase != .Greeting || g.dialogue_lock_timer > 0.0 {
		return
	}
	g.brew_phase = .Idle
	g.pour_arm_gate = true
	g.subtitle_timer = 0.0
	if audio != nil {
		audio_play_chime(audio, 523.25)
	}
}

@(private)
finish_dialogue_hold :: proc(g: ^Game_State, audio: ^Audio_State, trigger_next_greeting: bool = true) {
	if g.brew_phase != .Dialogue_Hold {
		return
	}
	cust_idx := g.seated_customer
	if cust_idx >= 0 && cust_idx < len(g.customers) {
		c := &g.customers[cust_idx]
		c.state = .Leaving
		c.served_cooldown = 9.0
		c.greeted = false
	}
	if g.active_seat >= 0 && g.active_seat < len(g.seated_seats) {
		g.seated_seats[g.active_seat] = -1
		g.seat_tea[g.active_seat] = -1
	}
	if cust_idx >= 0 {
		if old_seat := find_customer_seat(g, cust_idx); old_seat >= 0 {
			g.seated_seats[old_seat] = -1
			g.seat_tea[old_seat] = -1
		}
	}

	g.brew_phase = .Idle
	g.brew_progress = 0.0
	g.cup_fill = 0.0
	g.pour_tilt = 0.0
	g.steep_number = 1
	g.offered_second_steep = false
	g.second_steep_available = false
	g.second_steep_bitter = false
	g.is_story_pour = false
	g.cake_paired_this_cup = false
	g.poured_temp_ideal = true
	g.poured_poetic_hour = false
	g.first_steep_progress = 0.0
	g.first_steep_poetic = false
	g.first_brew_spot = 0.0
	g.dialogue_lock_timer = 0.0
	g.pour_arm_gate = true
	g.subtitle_timer = 0.0
	set_dialogue_rumor(g, "")
	set_dialogue_payout(g, "")

	sync_active_seat(g)
	if trigger_next_greeting && g.mode == .Brewing_Counter {
		if !try_begin_greeting(g, audio) {
			if audio != nil {
				audio_play_chime(audio, 493.88)
			}
		}
	}
}

encounter_speaker_name :: proc(ev: Roadside_Event) -> string {
	if len(ev.speaker) > 0 {
		return ev.speaker
	}
	if len(ev.title) > 0 {
		return ev.title
	}
	return "Road Traveler"
}

@(private)
encounter_voice_pitch :: proc(ev: Roadside_Event) -> f32 {
	if ev.voice_pitch > 0.4 && ev.voice_pitch < 2.0 {
		return ev.voice_pitch
	}
	return 0.96
}

is_near_encounter_runner :: proc(g: ^Game_State) -> bool {
	er := &g.encounter_runner
	if !er.active || er.event_idx < 0 || er.event_idx >= len(g.events) {
		return false
	}
	if er.state != .Waiting_For_Talk && er.state != .Running_To_Player {
		return false
	}
	return dist_xz(g.merchant.pos, er.pos) <= 4.4
}

@(private)
begin_encounter_dialogue :: proc(g: ^Game_State, audio: ^Audio_State) {
	er := &g.encounter_runner
	if !er.active || er.event_idx < 0 || er.event_idx >= len(g.events) {
		return
	}
	ev := g.events[er.event_idx]
	er.state = .Talking
	er.speed = 0.0

	// Turn both Lao Gu and the traveler to face one another naturally
	dx := er.pos.x - g.merchant.pos.x
	dz := er.pos.z - g.merchant.pos.z
	if dx * dx + dz * dz > 1e-4 {
		g.merchant.yaw = math.atan2(dx, dz)
		er.yaw = math.atan2(-dx, -dz)
	}

	g.active_event_idx = er.event_idx
	if er.event_idx >= 0 && er.event_idx < len(g.seen_events) {
		g.seen_events[er.event_idx] = true
	}
	g.event_dialogue_stage = (len(ev.opening_line) > 0) ? 0 : 1
	g.event_outcome_active = false
	set_event_outcome(g, "")
	g.subtitle_timer = 0.0
	g.mode = .Roadside_Event
	g.dialogue_lock_timer = 0.42
	if audio != nil {
		audio_play_voice(audio, encounter_voice_pitch(ev), 7)
	}
}

@(private)
dismiss_roadside_event_outcome :: proc(g: ^Game_State, audio: ^Audio_State) {
	g.event_outcome_active = false
	g.event_dialogue_stage = 0
	set_event_outcome(g, "")
	g.active_event_idx = -1
	g.subtitle_timer = 0.0
	g.mode = .Exploring
	if g.encounter_runner.active {
		g.encounter_runner.state = .Departing
		g.encounter_runner.wait_timer = 0.0
	}
	if audio != nil {
		audio_play_chime(audio, 440.0)
	}
}

handle_screen_click :: proc(g: ^Game_State, audio: ^Audio_State) -> bool {
	#partial switch g.mode {
	case .Brewing_Counter:
		if g.brew_phase == .Greeting {
			if g.dialogue_lock_timer <= 0.0 {
				advance_greeting(g, audio)
			}
			return true
		}
		if g.brew_phase == .Dialogue_Hold {
			if g.dialogue_lock_timer <= 0.0 {
				finish_dialogue_hold(g, audio, true)
			}
			return true
		}
	case .Roadside_Event:
		if g.event_outcome_active || g.event_dialogue_stage == 2 {
			if g.dialogue_lock_timer <= 0.0 {
				dismiss_roadside_event_outcome(g, audio)
			}
			return true
		}
		if g.event_dialogue_stage == 0 {
			if g.dialogue_lock_timer <= 0.0 {
				g.event_dialogue_stage = 1
				g.dialogue_lock_timer = 0.30
				if g.active_event_idx >= 0 && g.active_event_idx < len(g.events) && audio != nil {
					audio_play_voice(audio, encounter_voice_pitch(g.events[g.active_event_idx]), 6)
				}
			}
			return true
		}
	case .Secret_Inspect:
		if g.dialogue_lock_timer <= 0.0 {
			g.mode = .Exploring
			if audio != nil {
				audio_play_chime(audio, 440.0)
			}
		}
		return true
	case .Night_Reflection:
		if g.dialogue_lock_timer <= 0.0 {
			wake_next_day(g, audio)
		}
		return true
	}
	return false
}

@(private)
cycle_active_seat :: proc(g: ^Game_State, audio: ^Audio_State, dir: int) {
	max_seats := max_stall_seats(g.merchant.stall_tier)
	if max_seats <= 1 || g.steep_number == 2 {
		return
	}
	order := SEAT_ORDER
	n := len(order)
	cur_pos := seat_order_index(g.active_seat)
	for step in 1 ..= n {
		cand := order[(cur_pos + dir * step + n * 2) % n]
		if cand >= max_seats || g.seated_seats[cand] < 0 {
			continue
		}
		cand_cust := g.seated_seats[cand]
		if cand_cust < 0 || cand_cust >= len(g.customers) || g.customers[cand_cust].state != .Seated {
			continue
		}
		if cand != g.active_seat {
			g.active_seat = cand
			g.seated_customer = cand_cust
			restore_seat_tea(g)
			g.steep_number = 1
			g.second_steep_available = false
			g.offered_second_steep = false
			g.cake_paired_this_cup = false
			g.poured_temp_ideal = true
			g.poured_poetic_hour = false
			g.first_steep_progress = 0.0
			g.first_steep_poetic = false
			g.first_brew_spot = 0.0
			audio_play_chime(audio, dir > 0 ? 523.25 : 440.0)
			if g.customers[g.seated_customer].state == .Seated && !try_begin_greeting(g, audio) {
				greet_customer(g, audio, g.seated_customer)
			}
		}
		return
	}
}

day_phase_label :: proc(t: f32) -> string {
	if t < 0.16 {
		return "DAWN"
	} else if t < 0.44 {
		return "AFTERNOON"
	} else if t < 0.62 {
		return "DUSK"
	}
	return "NIGHT"
}

shader_style_label :: proc(s: Shader_Style) -> string {
	switch s {
	case .Shan_Shui: return "LIVING SHAN-SHUI"
	case .Sumi_E:    return "SUMI-E INK WASH"
	case .Woodblock: return "QING WOODBLOCK"
	}
	return "SHAN-SHUI"
}

stall_tier_label :: proc(t: Stall_Tier) -> string {
	switch t {
	case .Biandan_Mat:     return "Biandan & Mat"
	case .Handcart:        return "Wooden Handcart"
	case .Mobile_Teahouse: return "Mobile Teahouse"
	}
	return "Biandan"
}

vessel_tier_label :: proc(v: Vessel_Tier) -> string {
	switch v {
	case .Clay_Kettle:      return "Iron Kettle"
	case .Yixing_Pot:       return "Yixing Teapot"
	case .Porcelain_Gaiwan: return "Porcelain Gaiwan"
	}
	return "Kettle"
}

dist_xz :: proc(a, b: Vec3) -> f32 {
	dx := a.x - b.x
	dz := a.z - b.z
	return math.sqrt(dx * dx + dz * dz)
}

total_tea_cups :: proc(g: ^Game_State) -> int {
	total := 0
	for stock in g.merchant.tea_stock[:min(len(g.teas), len(g.merchant.tea_stock))] {
		total += stock
	}
	return total
}

min_tea_cost :: proc(g: ^Game_State) -> int {
	if len(g.teas) == 0 {
		return 4
	}
	best := g.teas[0].buy_cost
	for t in g.teas {
		if t.buy_cost < best {
			best = t.buy_cost
		}
	}
	return max(best, 1)
}

needs_credit_rescue :: proc(g: ^Game_State) -> bool {
	return total_tea_cups(g) == 0 && g.merchant.copper < min_tea_cost(g)
}

@(private)
try_grant_credit_brick :: proc(g: ^Game_State, audio: ^Audio_State, speaker: string) -> bool {
	if !needs_credit_rescue(g) {
		return false
	}
	m := &g.merchant
	brick_idx := find_tea_index_by_id(g, "road_brick")
	if brick_idx < 0 || brick_idx >= len(m.tea_stock) {
		brick_idx = 0
	}
	add_cups := 2
	m.tea_stock[brick_idx] += add_cups
	m.selected_tea = brick_idx
	mark_tea_tasted(g, audio, brick_idx)
	penalized := !m.credit_rep_applied_today
	if penalized {
		m.credit_rep_applied_today = true
		m.li -= 1
	}
	set_subtitle(g, speaker,
		penalized ? "A little short today, Brother? No shame in that. Take two bowls of road brick on credit -- even a thousand li begins with an empty basket. (-1 Li)" : "Still a little short, Brother? Take two more bowls on credit -- repay with honest work.",
		6.5)
	push_toast(g, penalized ? "CREDIT: +2 CUPS  -1 LI" : "CREDIT: +2 CUPS", TOAST_BRASS, 2.8)
	audio_play_chime(audio, 523.25)
	return true
}

can_cross_northern_pass :: proc(g: ^Game_State) -> bool {
	return g.total_cups_brewed >= 8 || g.day_number >= 3 || g.secrets_found >= 3
}

can_take_smuggler_track :: proc(g: ^Game_State) -> bool {
	return g.secrets_found >= 4 && is_near_northern_pass(g)
}

is_near_northern_pass :: proc(g: ^Game_State) -> bool {
	gx, gz, gyaw := northern_pass_frame()
	p := rot_y({g.merchant.pos.x - gx, 0, g.merchant.pos.z - gz}, -gyaw)
	return abs(p.x) <= 2.6 && p.z >= 0.3 && p.z < 4.8
}

is_near_spring :: proc(g: ^Game_State) -> bool {
	return dist_xz(g.merchant.pos, SPRING_POS) <= 2.4 && abs(g.merchant.pos.y - terrain_height(SPRING_POS.x, SPRING_POS.z)) <= 0.85
}

is_near_inn :: proc(g: ^Game_State) -> bool {
	return dist_xz(g.merchant.pos, INN_DOOR_POS) < 2.8
}

is_near_shop :: proc(g: ^Game_State) -> bool {
	return dist_xz(g.merchant.pos, SHOP_COUNTER_POS) < 2.8
}

can_pitch_stall_at :: proc(sp: Vec3, syaw: f32) -> (ok: bool, reason: string) {
	b_cx, b_rz, b_yaw := bridge_frame()
	bl := rot_y({sp.x - b_cx, 0, sp.z - b_rz}, -b_yaw)
	if abs(bl.x) <= 2.8 && abs(bl.z) <= 6.8 {
		return false, "KEEP THE BRIDGE CLEAR"
	}
	if terrain_height(sp.x, sp.z) < -0.20 {
		return false, "FIND DRY GROUND"
	}
	if dist_xz(sp, SPRING_POS) < 3.4 || dist_xz(sp, SHOP_COUNTER_POS) < 3.4 || dist_xz(sp, INN_DOOR_POS) < 3.4 {
		return false, "LEAVE ROOM FOR VISITORS"
	}

	offsets := [9]Vec3{
		{0.0, 0.0, 0.0},
		{-0.95, 0.0, -0.82},
		{0.95, 0.0, -0.82},
		{-0.95, 0.0, 0.82},
		{0.95, 0.0, 0.82},
		{-0.95, 0.0, 1.45},
		{0.0, 0.0, 1.45},
		{0.95, 0.0, 1.45},
		{0.0, 0.0, -1.28},
	}
	min_h: f32 = 999.0
	max_h: f32 = -999.0
	for off in offsets {
		pt := sp + rot_y(off, syaw)
		if dist_xz(pt, resolve_solid_obstacles(pt, 0.25)) > 0.05 {
			return false, "NEED OPEN SPACE TO PITCH"
		}
		hy := terrain_height(pt.x, pt.z)
		if hy < -0.20 {
			return false, "FIND DRY GROUND"
		}
		if hy < min_h { min_h = hy }
		if hy > max_h { max_h = hy }
	}
	if max_h - min_h > 0.75 {
		return false, "FIND FLATTER GROUND"
	}
	return true, ""
}

// Finds the closest interactable non-gate secret near the merchant,
// balancing overlap with SPRING_POS, INN_DOOR_POS, and OVERLOOK_POS.
find_nearby_secret :: proc(g: ^Game_State) -> int {
	m := &g.merchant
	best_idx := -1
	best_d: f32 = 999.0
	d_spring := dist_xz(m.pos, SPRING_POS)
	d_inn := dist_xz(m.pos, INN_DOOR_POS)
	d_overlook := dist_xz(m.pos, OVERLOOK_POS)

	for s, i in g.secrets {
		if s.id == "northern_pass_gate" {
			continue
		}
		if abs(m.pos.y - terrain_height(s.pos_x, s.pos_z)) > 1.1 {
			continue
		}
		d := dist_xz(m.pos, {s.pos_x, 0.0, s.pos_z})
		radius: f32 = 3.8

		if s.id == "spring_inkstone" {
			if s.discovered {
				// Let spring water refills win unless standing directly by the inkstone
				radius = (m.water_cups < m.max_water_cups) ? 1.8 : 3.0
				if d > d_spring + 0.2 {
					continue
				}
			} else {
				radius = 3.4
			}
		} else if s.id == "inn_notice" {
			if s.discovered {
				radius = 2.6
				if d > d_inn {
					continue
				}
			} else {
				radius = 2.6
			}
		} else if s.id == "imperial_edict" {
			radius = 1.8
		} else if s.id == "overlook_stele" {
			if s.discovered {
				radius = 2.1
				if d > d_overlook {
					continue
				}
			} else {
				radius = 2.4
			}
		}

		if d < radius && d < best_d {
			best_d = d
			best_idx = i
		}
	}
	return best_idx
}

nearby_prompt :: proc(g: ^Game_State) -> string {
	m := &g.merchant
	switch g.mode {
	case .Title_Screen:
		if g.has_saved_game {
			return "[ENTER / SPACE] Continue Journey  |  [N] New Game  |  [F1-F3] Art Style"
		}
		return "[ENTER / SPACE] Begin Journey  |  [F1-F3] Art Style"
	case .Opening_Dilemma:
		return "[1] Buy Kettle & Cups (3c)  |  [2] Sell Tea Brick for Wine & Bed"
	case .Stall_Confirm:
		return "[E] Confirm Set Up Tea Stall  |  [ESC] Cancel"
	case .Secret_Inspect:
		return "[A/D] Flip Discovered Scroll  |  [E / SPACE / ENTER] Close Scroll"
	case .Demo_Ending:
		return "[ENTER] Keep Playing Freely  |  [R] Begin Again"
	case .Night_Reflection:
		return "[SPACE / ENTER] Wake at Dawn"
	case .Tea_Shop_Menu:
		return "[W/S] Browse  |  [ENTER / SPACE] Buy  |  [E / ESC] Close Market"
	case .Tax_Confrontation:
		if g.rumor_insight {
			return fmt.tprintf("[1] Move  |  [2] Analects (6+ Yi)  |  [3] Pay Fee (%dc)  |  [4] Rumor Insight", TAX_BRIBE_COST)
		}
		return fmt.tprintf("[1] Pack Up & Move  |  [2] Quote Analects (6+ Yi)  |  [3] Pay Fee (%dc)", TAX_BRIBE_COST)
	case .Pause_Menu:
		return "[W/S] Select  |  [A/D / ENTER] Adjust  |  [ESC] Resume"
	case .Travel_Journal:
		return "[A/D] Switch Tab  |  [W/S] Browse  |  [J / ESC] Close Journal"
	case .Roadside_Event:
		if g.event_outcome_active || g.event_dialogue_stage == 2 {
			if g.dialogue_lock_timer > 0.0 {
				return "..."
			}
			return "[SPACE / CLICK] Finish Conversation"
		}
		if g.event_dialogue_stage == 0 {
			if g.dialogue_lock_timer > 0.0 {
				return "..."
			}
			return "[SPACE / CLICK] Listen  |  [ESC] Step Back"
		}
		return "[1] First Response  |  [2] Second Response  |  [ESC] Step Back"
	case .Brewing_Counter:
		if g.seated_customer < 0 {
			if g.total_cups_brewed == 0 && !g.companions[int(Companion_ID.Gao_Tieshan)].met {
		// Guarantee zero dead air on a new player's very first stall pitch: Old Iron-Back Gao strolls right up!
		gao_id := int(Companion_ID.Gao_Tieshan)
		gao_slot := 0
		for i in 0 ..< len(g.customers) {
			if g.customers[i].active && g.customers[i].companion_idx == gao_id {
				gao_slot = i
				break
			}
		}
		assign_customer_companion(g, &g.customers[gao_slot], gao_id)
		gc := &g.customers[gao_slot]
		gc.active = true
		gc.served_cooldown = 0.0
		if dist_xz(gc.pos, m.stall_pos) > 9.5 {
			spawn_z := clamp(m.stall_pos.z + 6.5, -34.0, 36.0)
			if abs(spawn_z - m.stall_pos.z) < 4.5 {
				spawn_z = clamp(m.stall_pos.z - 6.5, -34.0, 36.0)
			}
			spawn_x := road_center_x(spawn_z)
			gp := resolve_solid_obstacles({spawn_x, 0, spawn_z}, 0.34)
			gp.y = terrain_height(gp.x, gp.z)
			gc.pos = gp
			gc.road_z = gp.z
		}
		if find_empty_seat(g) == 0 {
			gc.state = .Approaching_Stall
			gc.seat_timer = 0.0
			gc.nav_best_dist = 0.0
			gc.nav_last_target = {}
			g.seated_seats[0] = gao_slot
			g.seat_tea[0] = m.selected_tea
			sync_active_seat(g)
		}
	}

	if is_stall_at_overlook(g) {
				if is_poetic_hour(g.day_time) {
					return "OVERLOOK POETIC HOUR (+1c, +1 Yi)  |  [1-9 / [ ]] Tea  |  [F] Fan Embers  |  [E] Stand"
				}
				return "SCENIC OVERLOOK (Tax-Free)  |  [1-9 / [ ]] Tea  |  [F] Fan Embers  |  [E] Stand"
			}
			return "[1-9 / [ ]] Tea  |  [F] Fan Embers  |  [E / TAB] Stand Up  |  Waiting for a traveler..."
		}
		switch g.brew_phase {
		case .Greeting:
			if g.dialogue_lock_timer > 0.0 {
				return "..."
			}
			return "[SPACE / ENTER / E / CLICK] Welcome Traveler  |  [ESC] Stand Up"
		case .Idle:
			if m.water_cups <= 0 {
				return "Water jug empty! [E] Stand up and refill at the river spring."
			}
			if g.steep_number == 2 {
				return "SECOND STEEP READY -- [HOLD SPACE / CLICK] and release in gold!  |  [E] Stand"
			}
			if m.selected_tea >= 0 && m.selected_tea < len(m.tea_stock) && m.tea_stock[m.selected_tea] <= 0 {
				if total_tea_cups(g) == 0 {
					return "Out of tea! [E] Stand up and visit the village shop for more leaf."
				}
				return "Out of this leaf! [1-9 / [ ]] Switch tea or visit village shop."
			}
			if max_stall_seats(m.stall_tier) > 1 && occupied_seat_count(g) > 1 {
				return "[HOLD SPACE/LMB] Steep & Pour  |  [LEFT/RIGHT] Seat  |  [1-9 / [ ]] Tea  |  [E] Stand"
			}
			return "[HOLD SPACE / LMB] Steep & Pour  |  [1-9 / [ ]] Tea  |  [F] Fan Embers  |  [E] Stand"
		case .Pouring:
			if g.steep_number == 2 {
				return "SECOND STEEP -- Release [SPACE / LMB] in GOLDEN ZONE!"
			}
			return "Release [SPACE / LMB] in GOLDEN ZONE!"
		case .Ready_To_Price:
			fair_pay := compute_cup_payout(g, g.poured_tea_idx, g.seated_customer)
			flatter_pay := compute_cup_payout(g, g.poured_tea_idx, g.seated_customer, true)
			steep_hint := (g.second_steep_available && !g.offered_second_steep && g.steep_number == 1 && m.water_cups > 0) ? "  |  [Q] 2nd Steep" : ""
			cake_hint := (!g.cake_paired_this_cup && m.cake_stock > 0) ? "  |  [R] Cake (+3c)" : ""
			if g.total_cups_brewed == 0 && !g.companions[int(Companion_ID.Gao_Tieshan)].met {
		// Guarantee zero dead air on a new player's very first stall pitch: Old Iron-Back Gao strolls right up!
		gao_id := int(Companion_ID.Gao_Tieshan)
		gao_slot := 0
		for i in 0 ..< len(g.customers) {
			if g.customers[i].active && g.customers[i].companion_idx == gao_id {
				gao_slot = i
				break
			}
		}
		assign_customer_companion(g, &g.customers[gao_slot], gao_id)
		gc := &g.customers[gao_slot]
		gc.active = true
		gc.served_cooldown = 0.0
		if dist_xz(gc.pos, m.stall_pos) > 9.5 {
			spawn_z := clamp(m.stall_pos.z + 6.5, -34.0, 36.0)
			if abs(spawn_z - m.stall_pos.z) < 4.5 {
				spawn_z = clamp(m.stall_pos.z - 6.5, -34.0, 36.0)
			}
			spawn_x := road_center_x(spawn_z)
			gp := resolve_solid_obstacles({spawn_x, 0, spawn_z}, 0.34)
			gp.y = terrain_height(gp.x, gp.z)
			gc.pos = gp
			gc.road_z = gp.z
		}
		if find_empty_seat(g) == 0 {
			gc.state = .Approaching_Stall
			gc.seat_timer = 0.0
			gc.nav_best_dist = 0.0
			gc.nav_last_target = {}
			g.seated_seats[0] = gao_slot
			g.seat_tea[0] = m.selected_tea
			sync_active_seat(g)
		}
	}

	if is_stall_at_overlook(g) {
				vista_tag := ""
				poetic := g.poured_poetic_hour
				if g.offered_second_steep && !g.second_steep_bitter && poetic {
					vista_tag = " [Vista+Poetic]"
				} else if g.offered_second_steep && !g.second_steep_bitter {
					vista_tag = " [Vista]"
				} else if poetic {
					vista_tag = " [Poetic]"
				}
				if len(steep_hint) > 0 {
					steep_hint = "  |  [Q] 2nd Steep (+Vista)"
				}
				return fmt.tprintf("[1] Honest (+%dc%s)  |  [2] Sweet Talk (+%dc)  |  [3] Free Cup%s%s",
					fair_pay, vista_tag, flatter_pay, steep_hint, cake_hint)
			}
			return fmt.tprintf("[1] Honest (+%dc)  |  [2] Sweet Talk (+%dc)  |  [3] Free Cup%s%s",
				fair_pay, flatter_pay, steep_hint, cake_hint)
		case .Dialogue_Hold:
			if g.dialogue_lock_timer > 0.0 {
				return "..."
			}
			return "[SPACE / CLICK] Continue"
		}
	case .Exploring:
		// Fall through to proximity checks below
	}

	// Exploring proximity prompts (priority matches handle_exploring_key exactly!)
	if is_near_encounter_runner(g) {
		ev := g.events[g.encounter_runner.event_idx]
		return fmt.tprintf("[E] Speak with %s (%s)", encounter_speaker_name(ev), ev.title)
	}
	if can_take_smuggler_track(g) {
		return "[E] Cross Imperial Toll Gate  |  [F] Slip Down Smuggler's Track"
	}
	if is_near_northern_pass(g) {
		if can_cross_northern_pass(g) {
			return "[E] Cross the Northern Pass (Demo Finale)"
		}
		return fmt.tprintf("[E] Northern Pass Gate (%d/8 Cups | Day %d/3 | %d/3 Secrets)",
			min(g.total_cups_brewed, 8), min(g.day_number, 3), min(g.secrets_found, 3))
	}
	if sec_idx := find_nearby_secret(g); sec_idx >= 0 {
		return fmt.tprintf("[E] Inspect: %s", g.secrets[sec_idx].title)
	}
	if is_near_wild_grove(g) {
		if !m.wild_plucked_today {
			return "[E] Wild Tea Grove: Pluck High-Mountain Bud (+1 Cup, +1 Yi)"
		}
		return "[E] Wild Tea Grove (Branches rest until dawn)"
	}
	if is_near_inn(g) {
		return fmt.tprintf("[E] Cloud & Pine Inn - Warm Bed (%d Copper)  |  [R] Camp Free", INN_BED_COST)
	}
	if is_near_shop(g) {
		if needs_credit_rescue(g) {
			return "[E] Village Tea Supplier (Borrow Road Brick on Credit!)"
		}
		return "[E] Visit Village Tea Supplier & Cartwright"
	}
	if is_near_spring(g) {
		if needs_credit_rescue(g) {
			return (m.water_cups < m.max_water_cups) ? "[E] Mountain Spring (Refill Water & Borrow Road Brick)" : "[E] Mountain Spring (Borrow Road Brick on Credit)"
		}
		return (m.water_cups < m.max_water_cups) ? "[E] Refill Mountain Spring Water Jug (Free)" : "[E] Mountain Spring (Water Jug Full)"
	}
	if m.stall_pitched && dist_xz(m.pos, m.stall_pos) < 4.4 {
		return "[E] Sit at Tea Counter (1st Person)  |  [X] Pack Up Stall"
	}
	if m.stall_pitched {
		return "[X] Recall & Pack Stall  |  Walk to your stall or village"
	}
	if dist_xz(m.pos, OVERLOOK_POS) < 6.0 {
		return "[E] Pitch Stall at Scenic Overlook (Literati Vista | Tax-Free)  |  [R] Camp"
	}
	return "[E] Pitch Tea Stall Here  |  [R] Make Roadside Camp (Sleep)"
}

open_pause_menu :: proc(g: ^Game_State, audio: ^Audio_State) {
	if g.mode != .Pause_Menu {
		g.pause_return_mode = g.mode
	}
	g.mode = .Pause_Menu
	g.pause_cursor = 0
	audio_play_chime(audio, 440.0)
}

@(private)
persist_settings :: proc(g: ^Game_State) -> bool {
	if save_settings_only(g) {
		g.settings_dirty = false
		return true
	}
	g.settings_dirty = true
	push_toast(g, "SETTINGS SAVE FAILED", TOAST_CINNABAR, 2.2)
	return false
}

@(private)
sanitize_loaded_first_cup :: proc(g: ^Game_State) {
	if !g.first_cup.recorded {
		return
	}
	if g.first_cup.companion_idx_plus_one > 0 {
		if g.first_cup.companion_idx_plus_one <= len(g.companions_def) {
			g.first_cup.archetype_idx = -1
		} else {
			g.first_cup.companion_idx_plus_one = 0
		}
	}
}

@(private)
handle_pause_menu_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	PAUSE_ITEM_COUNT :: 8
	#partial switch scancode {
	case .ESCAPE:
		g.mode = g.pause_return_mode
		audio_play_chime(audio, 392.0)
		return
	case .W, .UP:
		g.pause_cursor = (g.pause_cursor - 1 + PAUSE_ITEM_COUNT) % PAUSE_ITEM_COUNT
		audio_play_chime(audio, 480.0)
		return
	case .S, .DOWN:
		g.pause_cursor = (g.pause_cursor + 1) % PAUSE_ITEM_COUNT
		audio_play_chime(audio, 420.0)
		return
	case .A, .LEFT, .D, .RIGHT, .RETURN, .KP_ENTER, .SPACE:
		is_left := (scancode == .A || scancode == .LEFT)
		is_adjust := (is_left || scancode == .D || scancode == .RIGHT)
		is_activate := (scancode == .RETURN || scancode == .KP_ENTER || scancode == .SPACE)
		step := is_left ? -1 : 1

		switch g.pause_cursor {
		case 0: // Resume
			if is_activate {
				g.mode = g.pause_return_mode
				audio_play_chime(audio, 523.25)
			}
		case 1: // Art Style
			if is_adjust || is_activate {
				next := (int(g.shader_style) + step + 3) % 3
				g.shader_style = Shader_Style(next)
				g.settings.shader_style = next
				_ = persist_settings(g)
				push_toast(g, fmt.tprintf("STYLE: %s", shader_style_label(g.shader_style)), TOAST_BRASS, 1.6)
				audio_play_chime(audio, 523.25 + f32(next) * 65.0)
			}
		case 2: // Audio Volume
			if is_adjust {
				g.settings.audio_volume = clamp(g.settings.audio_volume + f32(step) * 0.10, 0.0, 1.0)
				audio_set_volume(audio, g.settings.audio_volume)
				_ = persist_settings(g)
				audio_play_chime(audio, 587.33)
			}
		case 3: // Mouse Sensitivity
			if is_adjust {
				g.settings.mouse_sens = clamp(g.settings.mouse_sens + f32(step) * 0.20, 0.4, 2.0)
				_ = persist_settings(g)
				audio_play_chime(audio, 523.25)
			}
		case 4: // Fullscreen
			if is_adjust || is_activate {
				g.settings.fullscreen = !g.settings.fullscreen
				g.wants_fullscreen_toggle = true
				_ = persist_settings(g)
			}
		case 5: // Invert Look Y
			if is_adjust || is_activate {
				g.settings.invert_y = !g.settings.invert_y
				_ = persist_settings(g)
				audio_play_chime(audio, 493.88)
			}
		case 6: // Save & Return to Title
			if is_activate {
				if g.settings_dirty && !persist_settings(g) {
					audio_play_chime(audio, 260.0)
					return
				}
				if g.pause_return_mode != .Title_Screen {
					if !save_game(g) {
						push_toast(g, "SAVE FAILED - TRY AGAIN", TOAST_CINNABAR, 2.4)
						audio_play_chime(audio, 260.0)
						return
					}
					push_toast(g, "GAME SAVED", TOAST_JADE, 2.0)
				}
				g.mode = .Title_Screen
				g.subtitle_timer = 0.0
				audio_play_chime(audio, 329.63)
			}
		case 7: // Save & Quit
			if is_activate {
				if g.settings_dirty && !persist_settings(g) {
					audio_play_chime(audio, 260.0)
					return
				}
				if g.pause_return_mode != .Title_Screen {
					if !save_game(g) {
						push_toast(g, "SAVE FAILED - TRY AGAIN", TOAST_CINNABAR, 2.4)
						audio_play_chime(audio, 260.0)
						return
					}
				}
				g.wants_quit = true
			}
		}
	}
}

@(private)
handle_tax_confrontation_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	if g.dialogue_lock_timer > 0.0 {
		return
	}
	m := &g.merchant
	lin := &g.companions[int(Companion_ID.Lin_Cheng)]
	#partial switch scancode {
	case ._1, .ESCAPE:
		if g.brew_phase == .Pouring {
			m.water_cups = max(m.water_cups - 1, 0)
			if g.steep_number == 1 {
				p_idx := clamp(g.poured_tea_idx, 0, len(m.tea_stock) - 1)
				if p_idx >= 0 && p_idx < len(m.tea_stock) {
					m.tea_stock[p_idx] = max(m.tea_stock[p_idx] - 1, 0)
				}
			}
			push_toast(g, "POT SPILLED FLEEING PATROL!", TOAST_CINNABAR, 2.6)
		}
		pack_up_stall(g)
		g.tax_clerk.approaching = false
		lin.met = true
		if is_in_village_square(m.pos) {
			safe_z: f32 = VILLAGE_SQUARE_Z_MIN - 2.4
			safe_x := road_center_x(safe_z)
			m.pos = {safe_x, terrain_height(safe_x, safe_z), safe_z}
			m.yaw = math.PI
		}
		g.mode = .Exploring
		push_toast(g, "MOVED TO MOUNTAIN ROAD", TOAST_INK, 2.2)
		set_subtitle(g, "Clerk Lin Cheng", "Old Copyist Gu? Wait -- alright, alright, shoulder your pole past the village gate. Out on the mountain road my ledger does not reach...", 6.2)
		audio_play_chime(audio, 329.63)

	case ._2:
		if m.yi >= 6 {
			g.tax_clerk.bribed_today = true
			g.tax_clerk.confronted_today = true
			g.tax_clerk.approaching = false
			m.yi += 2
			lin.met = true
			g.lin_cheng_mercy = true
			lin.warmth = min(lin.warmth + 2, 10)
			unlock_analects_note_by_id(g, audio, "note_lin_cheng")
			stand_up_from_counter(g, audio)
			push_toast(g, "+2 YI: LIN CHENG WAVED YOU ON!", TOAST_JADE, 2.8)
			set_subtitle(g, "Lin Cheng", "Old Copyist Gu... forgive me. My brass abacus shakes because apothecary lung-medicine for my little sister takes every wen. Keep pouring -- when I am off duty, may I sit at your mountain stall?", 7.5)
			audio_play_guzheng_chord(audio, true)
		} else {
			push_toast(g, "NEED 6+ YI TO CONVINCE CLERK", TOAST_CINNABAR, 2.2)
			audio_play_voice(audio, 0.78, 5)
		}

	case ._3:
		if m.copper >= TAX_BRIBE_COST {
			m.copper -= TAX_BRIBE_COST
			m.li += 2
			m.yi -= 2
			g.tax_clerk.bribed_today = true
			g.tax_clerk.confronted_today = true
			g.tax_clerk.approaching = false
			lin.met = true
			stand_up_from_counter(g, audio)
			audio_play_coin(audio)
			push_toast(g, fmt.tprintf("-%dC BRIBE  +2 LI  -2 YI", TAX_BRIBE_COST), TOAST_CINNABAR, 2.6)
			set_subtitle(g, "Lin Cheng", "Aiya... eight wen. Forgive me, Uncle Gu -- apothecary herbs for my little sister do not wait. Keep your charcoal low, and my ledger saw nothing today.", 6.0)
		} else {
			push_toast(g, fmt.tprintf("NEED %d COPPER", TAX_BRIBE_COST), TOAST_CINNABAR, 2.2)
			audio_play_voice(audio, 0.78, 4)
		}

	case ._4:
		if g.rumor_insight {
			g.rumor_insight = false
			g.tax_clerk.bribed_today = true
			g.tax_clerk.confronted_today = true
			g.tax_clerk.approaching = false
			lin.met = true
			g.lin_cheng_mercy = true
			lin.warmth = min(lin.warmth + 2, 10)
			unlock_analects_note_by_id(g, audio, "note_lin_cheng")
			stand_up_from_counter(g, audio)
			push_toast(g, "RUMOR USED: LIN CHENG SPARED YOU!", TOAST_JADE, 2.8)
			set_subtitle(g, "Lin Cheng", "Aiya -- who told you my boots leak at the pass? Please, Uncle Gu, lower your voice... I only chase tallies for my little sister's lung-medicine. Go free -- let me visit your mountain stall off duty.", 7.5)
			audio_play_guzheng_chord(audio, true)
		}
	}
}

@(private)
handle_journal_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	#partial switch scancode {
	case .J, .ESCAPE:
		g.mode = g.journal_return_mode
		audio_play_page_turn(audio)
	case .A, .LEFT, .Q:
		g.journal_tab = (g.journal_tab + 3) % 4
		cnt := max(journal_tab_item_count(g, g.journal_tab), 1)
		g.journal_cursor[g.journal_tab] = clamp(g.journal_cursor[g.journal_tab], 0, cnt - 1)
		audio_play_page_turn(audio)
	case .D, .RIGHT, .TAB:
		g.journal_tab = (g.journal_tab + 1) % 4
		cnt := max(journal_tab_item_count(g, g.journal_tab), 1)
		g.journal_cursor[g.journal_tab] = clamp(g.journal_cursor[g.journal_tab], 0, cnt - 1)
		audio_play_page_turn(audio)
	case .W, .UP:
		g.journal_tab = clamp(g.journal_tab, 0, 3)
		cnt := max(journal_tab_item_count(g, g.journal_tab), 1)
		g.journal_cursor[g.journal_tab] = (g.journal_cursor[g.journal_tab] - 1 + cnt) % cnt
		audio_play_chime(audio, 480.0)
	case .S, .DOWN:
		g.journal_tab = clamp(g.journal_tab, 0, 3)
		cnt := max(journal_tab_item_count(g, g.journal_tab), 1)
		g.journal_cursor[g.journal_tab] = (g.journal_cursor[g.journal_tab] + 1) % cnt
		audio_play_chime(audio, 420.0)
	}
}

@(private)
apply_event_outcome :: proc(g: ^Game_State, audio: ^Audio_State, ev: Roadside_Event, choose_a: bool) {
	m := &g.merchant
	copper := choose_a ? ev.opt_a_copper : ev.opt_b_copper
	yi := choose_a ? ev.opt_a_yi : ev.opt_b_yi
	li := choose_a ? ev.opt_a_li : ev.opt_b_li
	tea_id := choose_a ? ev.opt_a_tea_id : ev.opt_b_tea_id
	tea_cups := choose_a ? ev.opt_a_tea_cups : ev.opt_b_tea_cups
	cakes := choose_a ? ev.opt_a_cakes : ev.opt_b_cakes
	result := choose_a ? ev.opt_a_result : ev.opt_b_result

	if copper < 0 && m.copper < -copper {
		push_toast(g, "NOT ENOUGH COPPER FOR THIS CHOICE", TOAST_CINNABAR, 2.2)
		audio_play_chime(audio, 260.0)
		return
	}

	m.copper = max(m.copper + copper, 0)
	m.yi += yi
	m.li += li
	m.cake_stock += cakes

	if copper > 0 {
		push_toast(g, fmt.tprintf("+%d COPPER", copper), TOAST_AMBER, 2.4)
	} else if copper < 0 {
		push_toast(g, fmt.tprintf("%d COPPER", copper), TOAST_CINNABAR, 2.4)
	}
	if yi != 0 || li != 0 {
		if yi != 0 && li != 0 {
			push_toast(g, fmt.tprintf("%+d YI  %+d LI", yi, li), (yi > 0) ? TOAST_JADE : TOAST_CINNABAR, 2.4)
		} else if yi != 0 {
			push_toast(g, fmt.tprintf("%+d YI", yi), (yi > 0) ? TOAST_JADE : TOAST_CINNABAR, 2.4)
		} else {
			push_toast(g, fmt.tprintf("%+d LI", li), TOAST_BRASS, 2.4)
		}
	}
	if cakes > 0 {
		push_toast(g, fmt.tprintf("+%d TEA CAKES", cakes), TOAST_AMBER, 2.4)
	}
	tea_reward_name := ""
	if len(tea_id) > 0 && tea_cups > 0 {
		t_idx := find_tea_index_by_id(g, tea_id)
		if t_idx >= 0 && t_idx < len(g.teas) && g.teas[t_idx].id == tea_id && t_idx < len(m.tea_stock) {
			m.tea_stock[t_idx] += tea_cups
			tea_reward_name = g.teas[t_idx].short_name
			push_toast(g, fmt.tprintf("+%d %s", tea_cups, tea_reward_name), TOAST_INK, 2.6)
			mark_tea_tasted(g, audio, t_idx)
		}
	}
	gain_insight := ev.id == "ev_tax_rumor" && !choose_a && !g.rumor_insight
	if gain_insight {
		g.rumor_insight = true
		push_toast(g, "RUMOR INSIGHT GAINED!", TOAST_JADE, 2.8)
		audio_play_rumor_chime(audio)
	}

	// Build concise ASCII outcome + reward summary and keep the papyrus scroll open until acknowledged!
	rew_sb := strings.builder_make(context.temp_allocator)
	append_rew :: proc(sb: ^strings.Builder, part: string) {
		if strings.builder_len(sb^) > 0 {
			strings.write_string(sb, " | ")
		}
		strings.write_string(sb, part)
	}
	if copper != 0 {
		append_rew(&rew_sb, fmt.tprintf("%+dc", copper))
	}
	if yi != 0 {
		append_rew(&rew_sb, fmt.tprintf("%+d Yi", yi))
	}
	if li != 0 {
		append_rew(&rew_sb, fmt.tprintf("%+d Li", li))
	}
	if cakes > 0 {
		append_rew(&rew_sb, fmt.tprintf("+%d Cake(s)", cakes))
	}
	if len(tea_reward_name) > 0 && tea_cups > 0 {
		append_rew(&rew_sb, fmt.tprintf("+%d %s", tea_cups, tea_reward_name))
	}
	if gain_insight {
		append_rew(&rew_sb, "Rumor Insight")
	}

	rew_str := strings.to_string(rew_sb)
	if len(rew_str) > 0 {
		set_event_outcome(g, fmt.tprintf("%s [%s]", result, rew_str))
	} else {
		set_event_outcome(g, result)
	}
	g.event_outcome_active = true
	g.event_dialogue_stage = 2
	g.dialogue_lock_timer = 0.48
	set_subtitle(g, encounter_speaker_name(ev), g.event_outcome, 999.0)
	if audio != nil {
		audio_play_voice(audio, encounter_voice_pitch(ev), 6)
	}
	if choose_a {
		audio_play_guzheng_chord(audio, true)
	} else if copper > 0 {
		audio_play_coin(audio)
	} else {
		audio_play_chime(audio, 440.0)
	}
}

@(private)
handle_roadside_event_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	if g.active_event_idx < 0 || g.active_event_idx >= len(g.events) {
		g.active_event_idx = -1
		g.event_outcome_active = false
		g.event_dialogue_stage = 0
		g.mode = .Exploring
		return
	}
	if g.dialogue_lock_timer > 0.0 {
		return
	}
	if g.event_outcome_active || g.event_dialogue_stage == 2 {
		#partial switch scancode {
		case .SPACE, .RETURN, .KP_ENTER, .E, .ESCAPE:
			dismiss_roadside_event_outcome(g, audio)
		}
		return
	}
	ev := g.events[g.active_event_idx]
	if g.event_dialogue_stage == 0 {
		#partial switch scancode {
		case .SPACE, .RETURN, .KP_ENTER, .E:
			g.event_dialogue_stage = 1
			g.dialogue_lock_timer = 0.30
			if audio != nil {
				audio_play_voice(audio, encounter_voice_pitch(ev), 6)
			}
		case .ESCAPE:
			g.mode = .Exploring
			g.active_event_idx = -1
			g.event_dialogue_stage = 0
			if g.encounter_runner.active {
				g.encounter_runner.state = .Waiting_For_Talk
			}
			audio_play_chime(audio, 329.63)
		}
		return
	}
	#partial switch scancode {
	case ._1:
		apply_event_outcome(g, audio, ev, true)
	case ._2:
		apply_event_outcome(g, audio, ev, false)
	case .ESCAPE:
		g.mode = .Exploring
		g.active_event_idx = -1
		g.event_outcome_active = false
		g.event_dialogue_stage = 0
		set_event_outcome(g, "")
		if g.encounter_runner.active {
			g.encounter_runner.state = .Waiting_For_Talk
		}
		audio_play_chime(audio, 329.63)
		set_subtitle(g, encounter_speaker_name(ev), "You nod politely; they wait a moment along the verge in case you return.", 4.0)
	}
}

handle_key_down :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	// Live Art-Style Switcher (works anytime, including on the Title Screen vista!)
	#partial switch scancode {
	case .F1:
		g.shader_style = .Shan_Shui
		g.settings.shader_style = int(Shader_Style.Shan_Shui)
		_ = persist_settings(g)
		push_toast(g, "STYLE: SHAN-SHUI", TOAST_BRASS, 1.8)
		audio_play_chime(audio, 523.25)
		return
	case .F2:
		g.shader_style = .Sumi_E
		g.settings.shader_style = int(Shader_Style.Sumi_E)
		_ = persist_settings(g)
		push_toast(g, "STYLE: SUMI-E INK", TOAST_INK, 1.8)
		audio_play_chime(audio, 587.33)
		return
	case .F3:
		g.shader_style = .Woodblock
		g.settings.shader_style = int(Shader_Style.Woodblock)
		_ = persist_settings(g)
		push_toast(g, "STYLE: WOODBLOCK", TOAST_AMBER, 1.8)
		audio_play_chime(audio, 659.25)
		return
	case .J:
		if g.mode == .Title_Screen || g.mode == .Exploring || (g.mode == .Brewing_Counter && (g.brew_phase == .Idle || g.brew_phase == .Ready_To_Price)) {
			if g.mode == .Title_Screen && g.has_saved_game {
				if load_saved_game(g) {
					saved_weather := g.weather
					apply_daily_market_prices(g)
					g.weather = saved_weather
					g.merchant.pos = resolve_solid_obstacles(g.merchant.pos, 0.36)
					g.merchant.pos.y = terrain_height(g.merchant.pos.x, g.merchant.pos.z)
					saved_tax_bribed := g.tax_clerk.bribed_today
					saved_tax_confronted := g.tax_clerk.confronted_today
					ensure_starting_analects_notes(g)
					sanitize_loaded_first_cup(g)
					spawn_initial_travelers(g)
					init_tax_clerk(g)
					g.tax_clerk.bribed_today = saved_tax_bribed
					g.tax_clerk.confronted_today = saved_tax_confronted
					g.mode = .Title_Screen
				}
			}
			open_travel_journal(g, audio)
			return
		}
	}

	switch g.mode {
	case .Title_Screen:
		if scancode == .RETURN || scancode == .KP_ENTER || scancode == .SPACE {
			if g.has_saved_game {
				if load_saved_game(g) {
					saved_weather := g.weather
					apply_daily_market_prices(g)
					g.weather = saved_weather
					g.merchant.brazier_heat = 0.78
					update_water_temp(g)
					g.poured_temp_c = g.water_temp_c
					g.poured_temp_ideal = true
					g.merchant.pos = resolve_solid_obstacles(g.merchant.pos, 0.36)
					g.merchant.pos.y = terrain_height(g.merchant.pos.x, g.merchant.pos.z)
					saved_tax_bribed := g.tax_clerk.bribed_today
					saved_tax_confronted := g.tax_clerk.confronted_today
					ensure_starting_analects_notes(g)
					sanitize_loaded_first_cup(g)
					spawn_initial_travelers(g)
					init_tax_clerk(g)
					g.tax_clerk.bribed_today = saved_tax_bribed
					g.tax_clerk.confronted_today = saved_tax_confronted
					pick_active_maxims(g, -1)
					audio_set_volume(audio, g.settings.audio_volume)
					audio_play_guzheng_chord(audio, true)
					push_toast(g, "JOURNEY RESUMED", TOAST_JADE, 2.4)
					set_subtitle(g, fmt.tprintf("Day %d - Resumed", g.day_number),
						"Back on the Tea Horse Road with your satchel intact.", 4.5)
				} else {
					push_toast(g, "SAVE UNREADABLE - PRESS [N] FOR NEW", TOAST_CINNABAR, 3.0)
					audio_play_chime(audio, 260.0)
				}
			} else {
				reset_run_state(g, audio, .Opening_Dilemma)
			}
		} else if scancode == .N {
			reset_run_state(g, audio, .Opening_Dilemma)
			push_toast(g, "NEW JOURNEY", TOAST_BRASS, 2.2)
		}
		return

	case .Opening_Dilemma:
		handle_opening_dilemma_key(g, audio, scancode)
		return

	case .Secret_Inspect:
		handle_secret_inspect_key(g, audio, scancode)
		return

	case .Demo_Ending:
		if g.dialogue_lock_timer > 0.0 {
			return
		}
		if scancode == .RETURN || scancode == .KP_ENTER || scancode == .ESCAPE {
			if g.world_flags["early_wine_ending"] == 1 {
				push_toast(g, "PRESS [R] TO START A NEW JOURNEY", TOAST_AMBER, 2.4)
				audio_play_chime(audio, 280.0)
				return
			}
			g.mode = .Exploring
			audio_play_chime(audio, 523.25)
			if needs_credit_rescue(g) {
				set_subtitle(g, "Free Roam", "Visit the Village Tea Supplier or Spring for a credit brick to keep brewing.", 5.5)
			} else if total_tea_cups(g) == 0 {
				set_subtitle(g, "Free Roam", "Back on the road! Visit the Village Tea Supplier to buy a fresh brick.", 5.0)
			} else {
				set_subtitle(g, "Free Roam", "The Tea Horse Road remains open. Keep brewing, exploring secrets, or press [R] at camp.", 4.5)
			}
			push_toast(g, "FREE ROAM RESUMED", TOAST_JADE, 2.0)
		} else if scancode == .R {
			reset_run_state(g, audio, .Opening_Dilemma)
			push_toast(g, "NEW JOURNEY", TOAST_BRASS, 2.2)
		}
		return

	case .Night_Reflection:
		if g.dialogue_lock_timer > 0.0 {
			return
		}
		if scancode == .SPACE || scancode == .RETURN || scancode == .KP_ENTER || scancode == .E {
			wake_next_day(g, audio)
		}
		return

	case .Tea_Shop_Menu:
		handle_shop_key(g, audio, scancode)
		return

	case .Brewing_Counter:
		handle_brewing_key(g, audio, scancode)
		return

	case .Tax_Confrontation:
		handle_tax_confrontation_key(g, audio, scancode)
		return

	case .Pause_Menu:
		handle_pause_menu_key(g, audio, scancode)
		return

	case .Travel_Journal:
		handle_journal_key(g, audio, scancode)
		return

	case .Roadside_Event:
		handle_roadside_event_key(g, audio, scancode)
		return

	case .Stall_Confirm:
		handle_stall_confirm_key(g, audio, scancode)
		return

	case .Exploring:
		handle_exploring_key(g, audio, scancode)
	}
}

@(private)
handle_opening_dilemma_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	if g.dialogue_lock_timer > 0.0 {
		return
	}
	m := &g.merchant
	#partial switch scancode {
	case ._1:
		// Spend 3 copper on a kettle & cups, keeping your tea brick (4 cups), water jug & Analects
		m.copper = max(m.copper - OPENING_KETTLE_COST, 0)
		m.vessel_tier = .Clay_Kettle
		m.stall_tier = .Biandan_Mat
		m.water_cups = m.max_water_cups
		g.world_flags["opening_done"] = 1
		g.mode = .Exploring
		set_subtitle(g, "First Morning - Lao Gu",
			"Kettle tied to the bamboo pole, Xiao-He's chipped cup wrapped safe beside the coals, two wen left in the sleeve. Walk the mountain road or press [E] to pitch your stall.",
			9.5)
		push_toast(g, "-3C: KETTLE & XIAO-HE'S CUP READY", TOAST_AMBER, 2.4)
		push_toast(g, "PRESS [E] TO PITCH STALL", TOAST_JADE, 3.0)
		audio_play_guzheng_chord(audio, true)

	case ._2:
		// Sell your only tea brick at the tavern for huangjiu rice wine and a warm bed tonight
		m.tea_stock[0] = 0
		m.has_rice_wine = true
		m.fatigue = 0.0
		m.li += 1
		m.yi -= 1
		g.slept_in_inn = true
		g.world_flags["early_wine_ending"] = 1
		trigger_demo_ending(g, audio, "early_wine")
		set_subtitle(g, "First Morning - Lao Gu",
			"Warm huangjiu and soft quilts tonight; by dawn, an empty basket, cold ash, and Xiao-He's chipped cup still wrapped beside an unlit stove. Press [R] to walk north again.",
			9.0)
	}
}

@(private)
confirm_pitch_stall :: proc(g: ^Game_State, audio: ^Audio_State) {
	m := &g.merchant
	sp := g.stall_confirm_pos
	syaw := g.stall_confirm_yaw
	if ok, why := can_pitch_stall_at(sp, syaw); !ok {
		push_toast(g, why, TOAST_AMBER, 2.4)
		audio_play_chime(audio, 280.0)
		g.mode = .Exploring
		return
	}
	if m.stall_pitched {
		pack_up_stall(g)
	}
	m.stall_pitched = true
	g.onboarding.pitched = true
	m.stall_pos = sp
	m.stall_yaw = syaw
	m.brazier_heat = max(m.brazier_heat, 0.65)
	update_water_temp(g)
	g.mode = .Brewing_Counter
	g.brew_phase = .Idle
	g.brew_progress = 0
	g.cup_fill = 0
	g.steep_number = 1
	g.second_steep_available = false
	g.second_steep_bitter = false
	g.offered_second_steep = false
	g.cake_paired_this_cup = false
	g.poured_poetic_hour = false
	g.first_steep_progress = 0.0
	g.first_steep_poetic = false
	g.pour_arm_gate = true
	set_dialogue_rumor(g, "")
	set_dialogue_payout(g, "")
	if g.total_cups_brewed == 0 && !g.companions[int(Companion_ID.Gao_Tieshan)].met {
		// Guarantee zero dead air on a new player's very first stall pitch: Old Iron-Back Gao strolls right up!
		gao_id := int(Companion_ID.Gao_Tieshan)
		gao_slot := 0
		for i in 0 ..< len(g.customers) {
			if g.customers[i].active && g.customers[i].companion_idx == gao_id {
				gao_slot = i
				break
			}
		}
		assign_customer_companion(g, &g.customers[gao_slot], gao_id)
		gc := &g.customers[gao_slot]
		gc.active = true
		gc.served_cooldown = 0.0
		if dist_xz(gc.pos, m.stall_pos) > 9.5 {
			spawn_z := clamp(m.stall_pos.z + 6.5, -34.0, 36.0)
			if abs(spawn_z - m.stall_pos.z) < 4.5 {
				spawn_z = clamp(m.stall_pos.z - 6.5, -34.0, 36.0)
			}
			spawn_x := road_center_x(spawn_z)
			gp := resolve_solid_obstacles({spawn_x, 0, spawn_z}, 0.34)
			gp.y = terrain_height(gp.x, gp.z)
			gc.pos = gp
			gc.road_z = gp.z
		}
		if find_empty_seat(g) == 0 {
			gc.state = .Approaching_Stall
			gc.seat_timer = 0.0
			gc.nav_best_dist = 0.0
			gc.nav_last_target = {}
			g.seated_seats[0] = gao_slot
			g.seat_tea[0] = m.selected_tea
			sync_active_seat(g)
		}
	}

	if is_stall_at_overlook(g) {
		for i in 0 ..< len(g.customers) {
			c := &g.customers[i]
			if c.active && c.state == .Walking_Road && dist_xz(c.pos, m.stall_pos) > 18.0 {
				if c.companion_idx != int(Companion_ID.Xu_Wenyuan) {
					assign_road_traveler(g, i, false)
				}
			}
		}
		if is_poetic_hour(g.day_time) {
			set_subtitle(g, "Scenic Overlook - Poetic Hour",
				"Golden mist drapes the peaks! Honest cups earn +1c & +1 Yi now; Second Steeps earn +1c & +1 Yi more.",
				6.5)
			push_toast(g, "POETIC HOUR AT OVERLOOK: +1C & +1 YI ON HONEST CUPS!", TOAST_BRASS, 4.2)
		} else {
			set_subtitle(g, "Scenic Overlook",
				"Steady mountain breeze, literati guests, and a tax-free vista. Good pours invite a high-reward Second Steep.",
				6.0)
			push_toast(g, "SCENIC OVERLOOK: LITERATI VISTA | STEADY POUR | TAX-FREE", TOAST_JADE, 3.8)
		}
	} else {
		set_subtitle(g, "Roadside Stall", "Charcoal glowing, kettle humming. Sit, sit -- a warm cup awaits the next traveler.", 4.5)
		push_toast(g, "STALL PITCHED", TOAST_BRASS, 2.0)
	}
	audio_play_chime(audio, 392.0)
	audio_play_kettle_hiss(audio)
}

@(private)
handle_stall_confirm_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	#partial switch scancode {
	case .E, .RETURN, .KP_ENTER:
		confirm_pitch_stall(g, audio)
	case .ESCAPE:
		g.mode = .Exploring
		audio_play_chime(audio, 329.63)
	}
}

@(private)
handle_secret_inspect_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	if g.dialogue_lock_timer > 0.0 {
		return
	}
	#partial switch scancode {
	case .E, .SPACE, .RETURN, .KP_ENTER, .ESCAPE:
		g.mode = .Exploring
		audio_play_chime(audio, 440.0)
	case .A, .LEFT:
		cycle_discovered_secret(g, audio, -1)
	case .D, .RIGHT:
		cycle_discovered_secret(g, audio, 1)
	}
}

@(private)
cycle_discovered_secret :: proc(g: ^Game_State, audio: ^Audio_State, dir: int) {
	n := len(g.secrets)
	if n == 0 || g.secrets_found <= 1 {
		return
	}
	cur := g.active_secret
	if cur < 0 || cur >= n {
		cur = 0
	}
	for step in 1 ..= n {
		idx := (cur + dir * step + n * 2) % n
		if g.secrets[idx].discovered && g.secrets[idx].id != "northern_pass_gate" {
			g.active_secret = idx
			g.secret_just_found = false
			audio_play_page_turn(audio)
			return
		}
	}
}

@(private)
inspect_secret :: proc(g: ^Game_State, audio: ^Audio_State, idx: int) {
	if idx < 0 || idx >= len(g.secrets) {
		return
	}
	m := &g.merchant
	s := &g.secrets[idx]
	g.active_secret = idx
	g.secret_just_found = !s.discovered
	g.mode = .Secret_Inspect
	g.dialogue_lock_timer = 0.55

	if !s.discovered {
		s.discovered = true
		g.secrets_found += 1
		g.world_flags[s.id] = 1

		push_toast(g, "SECRET DISCOVERED!", TOAST_BRASS, 3.0)
		if s.reward_copper > 0 {
			m.copper += s.reward_copper
			push_toast(g, fmt.tprintf("+%d COPPER", s.reward_copper), TOAST_AMBER, 2.6)
		}
		if s.reward_yi > 0 {
			m.yi += s.reward_yi
			push_toast(g, fmt.tprintf("+%d YI", s.reward_yi), TOAST_JADE, 2.6)
		}
		if len(s.reward_tea_id) > 0 {
			t_idx := find_tea_index_by_id(g, s.reward_tea_id)
			if t_idx >= 0 && t_idx < len(g.teas) && t_idx < len(m.tea_stock) {
				add_cups := 1
				m.tea_stock[t_idx] += add_cups
				m.selected_tea = t_idx
				push_toast(g, fmt.tprintf("+1 %s CUP", g.teas[t_idx].short_name), TOAST_INK, 2.8)
				mark_tea_tasted(g, audio, t_idx)
			}
		}
		if g.secrets_found >= 2 {
			unlock_analects_note_by_id(g, audio, "note_snow_gate")
		}
		if g.secrets_found == 3 && g.total_cups_brewed < 8 && g.day_number < 3 {
			push_toast(g, "NORTHERN PASS UNLOCKED!", TOAST_BRASS, 3.0)
		}
		set_subtitle(g, s.title, s.merchant_thought, 7.5)
		audio_play_guzheng_chord(audio, true)
		_ = save_game(g)
	} else {
		set_subtitle(g, s.title, s.merchant_thought, 6.0)
		audio_play_chime(audio, 523.25)
	}
}

@(private)
evaluate_demo_ending :: proc(g: ^Game_State) -> string {
	if g.merchant.yi >= 8 && g.merchant.li >= 8 {
		return "confucian_merchant"
	}
	if g.merchant.li > g.merchant.yi + 2 || g.merchant.stall_tier == .Mobile_Teahouse {
		return "velvet_merchant"
	}
	return "righteous_peddler"
}

@(private)
trigger_demo_ending :: proc(g: ^Game_State, audio: ^Audio_State, ending_id: string) {
	pack_up_stall(g)
	idx := find_ending_index_by_id(g, ending_id)
	if idx < 0 {
		idx = 0
	}
	g.active_ending = idx
	g.mode = .Demo_Ending
	g.dialogue_lock_timer = 0.55
	audio_play_guzheng_chord(audio, false)
	if ending_id == "early_wine" {
		push_toast(g, "SECRET EARLY ENDING!", TOAST_AMBER, 3.0)
	} else {
		push_toast(g, "DEMO FINALE REACHED!", TOAST_BRASS, 3.0)
	}
	if unlock_ending_in_gallery(g, ending_id) {
		push_toast(g, "ENDING RECORDED IN JOURNAL!", TOAST_JADE, 2.8)
	}
}

@(private)
handle_exploring_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	m := &g.merchant
	#partial switch scancode {
	case .E:
		// 0. Tangible Running Roadside Encounter NPC (highest interactive priority!)
		if is_near_encounter_runner(g) {
			begin_encounter_dialogue(g, audio)
			return
		}

		// 1. Northern Pass Toll Gate (Demo Finale)
		if is_near_northern_pass(g) {
			unlock_analects_note_by_id(g, audio, "note_snow_gate")
			if can_cross_northern_pass(g) {
				ending_id := evaluate_demo_ending(g)
				trigger_demo_ending(g, audio, ending_id)
				if g.active_ending >= 0 && g.active_ending < len(g.endings) {
					e := g.endings[g.active_ending]
					set_subtitle(g, e.title, e.analects_closing, 9.0)
				}
			} else {
				need_cups := max(8 - g.total_cups_brewed, 0)
				need_sec := max(3 - g.secrets_found, 0)
				set_subtitle(g, "Pass Guard",
					fmt.tprintf("Hold on, Laoban. No unknown kettle crosses the Northern Pass -- serve %d more cup(s), reach Day 3, or uncover %d more secret(s).",
						need_cups, need_sec),
					5.5)
				push_toast(g, "BUILD YOUR NAME FIRST", TOAST_CINNABAR, 2.2)
				audio_play_voice(audio, 0.84, 6)
			}
			return
		}

		// 2. Inspectable valley secrets (7 non-gate spots)
		if sec_idx := find_nearby_secret(g); sec_idx >= 0 {
			inspect_secret(g, audio, sec_idx)
			return
		}

		// 2.5 Hidden Wild Tea Grove (daily dawn foraging)
		if is_near_wild_grove(g) {
			if !m.wild_plucked_today {
				target_id := (g.day_number >= 2 && m.yi >= 4) ? "ancient_tree" : "white"
				t_idx := find_tea_index_by_id(g, target_id)
				if t_idx < 0 || t_idx >= len(g.teas) || g.teas[t_idx].id != target_id || t_idx >= len(m.tea_stock) {
					t_idx = min(4, max(len(g.teas) - 1, 0))
				}
				if t_idx >= 0 && t_idx < len(g.teas) && t_idx < len(m.tea_stock) {
					m.tea_stock[t_idx] += 1
					m.selected_tea = t_idx
					push_toast(g, fmt.tprintf("+1 %s BUD", g.teas[t_idx].short_name), TOAST_INK, 2.6)
					mark_tea_tasted(g, audio, t_idx)
				}
				m.yi += 1
				m.wild_plucked_today = true
				push_toast(g, "PLUCKED WILD TEA BUD!", TOAST_JADE, 2.8)
				set_subtitle(g, "Wild Tea Grove", "Dew-kissed wild mountain buds tucked into your tin (+1 cup, +1 Yi). What faithful old trees -- nobody tends them, yet they still give.", 5.8)
				audio_play_guzheng_chord(audio, true)
			} else {
				set_subtitle(g, "Wild Tea Grove", "The old tea branches rest in the mist until tomorrow's morning dew.", 4.0)
				audio_play_chime(audio, 440.0)
			}
			return
		}

		// 3. Village Inn
		if is_near_inn(g) {
			if m.copper >= INN_BED_COST {
				m.copper -= INN_BED_COST
				push_toast(g, fmt.tprintf("-%d COPPER: INN BED", INN_BED_COST), TOAST_AMBER, 2.2)
				trigger_sleep(g, audio, true)
			} else {
				set_subtitle(g, "Cloud & Pine Innkeeper",
					fmt.tprintf("Come in out of the wind, Brother. A clean quilt and hot soup cost %d wen -- if copper is tight, dry ground waits beneath the pines [R].", INN_BED_COST),
					5.2)
				audio_play_voice(audio, 0.88, 5)
			}
			return
		}

		// 4. Village Tea Supplier & Cartwright (+ credit rescue so the demo can never soft-lock!)
		if is_near_shop(g) {
			if try_grant_credit_brick(g, audio, "Old Tea Supplier") {
				return
			}
			g.mode = .Tea_Shop_Menu
			g.shop_cursor = 0
			audio_play_voice(audio, 1.04, 4)
			return
		}

		// 5. Mountain Spring (+ credit rescue if a stranded traveler walks here dry & broke!)
		if is_near_spring(g) {
			rescued := try_grant_credit_brick(g, audio, "Old Tea Supplier")
			if m.water_cups < m.max_water_cups {
				m.water_cups = m.max_water_cups
				audio_play_pour(audio)
				push_toast(g, "WATER REFILLED", TOAST_JADE, 2.2)
				if !rescued {
					set_subtitle(g, "Mountain Spring", "Clear cold mountain spring water fills your jug to the brim. Good water is already half the tea.", 4.2)
					audio_play_chime(audio, 698.46)
				}
			} else if !rescued {
				push_toast(g, "WATER JUG ALREADY FULL", TOAST_INK, 2.0)
				set_subtitle(g, "Mountain Spring", "Your mountain spring water jug is already full to the brim.", 3.5)
				audio_play_chime(audio, 440.0)
			}
			return
		}

		// 6. Sit at pitched stall (preserve an already-poured cup or armed Second Steep if the traveler is still waiting)
		if m.stall_pitched && dist_xz(m.pos, m.stall_pos) < 4.4 {
			g.mode = .Brewing_Counter
			g.pour_arm_gate = true
			update_water_temp(g)
			keep_cup := (g.brew_phase == .Ready_To_Price && g.seated_customer >= 0)
			keep_second := (g.brew_phase == .Idle && g.steep_number == 2 && g.offered_second_steep && g.seated_customer >= 0)
			if !keep_cup && !keep_second {
				g.brew_phase = .Idle
				g.brew_progress = 0
				g.cup_fill = 0
				g.steep_number = 1
				g.second_steep_available = false
				g.offered_second_steep = false
				g.cake_paired_this_cup = false
				g.poured_poetic_hour = false
				g.first_steep_progress = 0.0
				g.first_steep_poetic = false
			}
			if !try_begin_greeting(g, audio) {
				audio_play_chime(audio, 440.0)
			}
			return
		}

		// 7. Preview & Confirm Tea Stall facing FORWARD (opposite of legacy m.yaw + math.PI!)
		fwd := Vec3{math.sin(m.yaw), 0, math.cos(m.yaw)}
		sp := m.pos + fwd * 2.0
		sp.y = terrain_height(sp.x, sp.z)
		syaw := m.yaw
		if ok, why := can_pitch_stall_at(sp, syaw); !ok {
			push_toast(g, why, TOAST_AMBER, 2.4)
			audio_play_chime(audio, 280.0)
			return
		}
		g.stall_confirm_pos = sp
		g.stall_confirm_yaw = syaw
		g.mode = .Stall_Confirm
		audio_play_chime(audio, 440.0)

	case .X:
		if m.stall_pitched {
			pack_up_stall(g)
			set_subtitle(g, "Roadside Stall", "You pack your teaware and shoulder your gear back onto the road.", 3.0)
			push_toast(g, "STALL PACKED", TOAST_INK, 1.8)
			audio_play_chime(audio, 329.63)
		}

	case .R:
		trigger_sleep(g, audio, false)

	case .F:
		if can_take_smuggler_track(g) {
			trigger_demo_ending(g, audio, "unlicensed_ghost")
			if g.active_ending >= 0 && g.active_ending < len(g.endings) {
				e := g.endings[g.active_ending]
				set_subtitle(g, e.title, e.analects_closing, 9.0)
			}
		}
	}
}

@(private)
stand_up_from_counter :: proc(g: ^Game_State, audio: ^Audio_State = nil) {
	if g.brew_phase == .Dialogue_Hold {
		finish_dialogue_hold(g, audio, false)
	} else if g.brew_phase == .Greeting {
		if g.seated_customer >= 0 && g.seated_customer < len(g.customers) {
			g.customers[g.seated_customer].greeted = false
		}
		g.brew_phase = .Idle
		g.dialogue_lock_timer = 0.0
		g.subtitle_timer = 0.0
	}

	g.mode = .Exploring
	g.pour_tilt = 0
	g.pour_arm_gate = true
	// Standing up mid-Second-Steep pour restores the already-paid First Steep instead of discarding it.
	if g.brew_phase == .Pouring && g.steep_number == 2 && g.seated_customer >= 0 && g.merchant.stall_pitched {
		g.brew_phase = .Ready_To_Price
		g.steep_number = 1
		g.offered_second_steep = false
		g.second_steep_available = true
		restored_p := (g.first_steep_progress > 0.0) ? g.first_steep_progress : 0.90
		g.brew_progress = restored_p
		g.cup_fill = clamp(restored_p, 0.0, 1.0)
		g.poured_poetic_hour = g.first_steep_poetic
		g.subtitle_timer = 0.0
		return
	}
	// Keep an already-poured cup or armed Second Steep ready if the customer stays seated at the pitched stall.
	keep_cup := (g.brew_phase == .Ready_To_Price && g.seated_customer >= 0 && g.merchant.stall_pitched)
	keep_second := (g.brew_phase == .Idle && g.steep_number == 2 && g.offered_second_steep && g.seated_customer >= 0 && g.merchant.stall_pitched)
	if !keep_cup && !keep_second {
		g.brew_phase = .Idle
		g.brew_progress = 0
		g.cup_fill = 0
		g.steep_number = 1
		g.offered_second_steep = false
		g.second_steep_available = false
		g.is_story_pour = false
		g.cake_paired_this_cup = false
		g.poured_temp_ideal = true
		g.poured_poetic_hour = false
		g.first_steep_progress = 0.0
		g.first_steep_poetic = false
		g.first_brew_spot = 0.0
	}
}

@(private)
handle_brewing_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	m := &g.merchant

	// Protected Greeting scroll: SPACE/ENTER/E advances to .Idle after lock clears; ESC/TAB stands up cleanly
	if g.brew_phase == .Greeting {
		#partial switch scancode {
		case .SPACE, .RETURN, .KP_ENTER, .E:
			if g.dialogue_lock_timer <= 0.0 {
				advance_greeting(g, audio)
			}
		case .TAB, .ESCAPE:
			stand_up_from_counter(g, audio)
			audio_play_chime(audio, 392.0)
		}
		return
	}

	// Protected Dialogue_Hold scroll: SPACE/ENTER/E finishes farewell after lock clears; ESC/TAB finishes & stands up
	if g.brew_phase == .Dialogue_Hold {
		#partial switch scancode {
		case .SPACE, .RETURN, .KP_ENTER, .E:
			if g.dialogue_lock_timer <= 0.0 {
				finish_dialogue_hold(g, audio, true)
			}
		case .TAB, .ESCAPE:
			if g.dialogue_lock_timer > 0.0 {
				return
			}
			stand_up_from_counter(g, audio)
			audio_play_chime(audio, 392.0)
		}
		return
	}

	#partial switch scancode {
	case .E, .TAB, .ESCAPE:
		stand_up_from_counter(g, audio)
		audio_play_chime(audio, 392.0)
		return
	case .X:
		pack_up_stall(g)
		g.mode = .Exploring
		set_subtitle(g, "Roadside Stall", "Stall packed. Back on the road.", 2.5)
		push_toast(g, "STALL PACKED", TOAST_INK, 1.8)
		audio_play_chime(audio, 329.63)
		return
	case ._1 ..= ._9:
		// In Ready_To_Price, [1]/[2]/[3] cleanly select Honest Cup / Sweet Talk / Free Cup (or [1] Story Pour!)
		if g.brew_phase == .Ready_To_Price && g.seated_customer >= 0 && g.seated_customer < len(g.customers) {
			if g.is_story_pour {
				if scancode == ._1 {
					complete_service(g, audio, 2)
				}
				return
			}
			choice_idx := int(scancode) - int(sdl.Scancode._1)
			if choice_idx >= 0 && choice_idx <= 2 {
				complete_service(g, audio, choice_idx)
			}
			return
		}
		if g.brew_phase != .Idle || g.steep_number == 2 {
			push_toast(g, g.steep_number == 2 ? "SECOND STEEP USES SAME LEAVES" : "FINISH CURRENT CUP FIRST", TOAST_CINNABAR, 1.6)
			audio_play_chime(audio, 260.0)
			return
		}
		idx := int(scancode) - int(sdl.Scancode._1)
		if idx >= 0 && idx < len(g.teas) && idx < len(m.tea_stock) {
			select_seat_tea(g, idx)
			audio_play_chime(audio, 440.0 + f32(idx) * 35.0)
		}
		return
	case .LEFTBRACKET:
		if g.brew_phase != .Idle || g.steep_number == 2 {
			push_toast(g, g.steep_number == 2 ? "SECOND STEEP USES SAME LEAVES" : "FINISH CURRENT CUP FIRST", TOAST_CINNABAR, 1.6)
			audio_play_chime(audio, 260.0)
			return
		}
		if len(g.teas) > 0 {
			n := min(len(g.teas), len(m.tea_stock))
			select_seat_tea(g, (m.selected_tea - 1 + n) % n)
			audio_play_chime(audio, 420.0)
		}
		return
	case .RIGHTBRACKET:
		if g.brew_phase != .Idle || g.steep_number == 2 {
			push_toast(g, g.steep_number == 2 ? "SECOND STEEP USES SAME LEAVES" : "FINISH CURRENT CUP FIRST", TOAST_CINNABAR, 1.6)
			audio_play_chime(audio, 260.0)
			return
		}
		if len(g.teas) > 0 {
			n := min(len(g.teas), len(m.tea_stock))
			select_seat_tea(g, (m.selected_tea + 1) % n)
			audio_play_chime(audio, 480.0)
		}
		return
	case .SPACE, .RETURN, .KP_ENTER:
		if g.is_story_pour && g.brew_phase == .Ready_To_Price && g.seated_customer >= 0 {
			complete_service(g, audio, 2)
			return
		}
		if scancode == .SPACE && g.seated_customer >= 0 && g.brew_phase == .Idle && len(g.teas) > 0 {
			tea_idx := clamp(m.selected_tea, 0, len(g.teas) - 1)
			if m.water_cups <= 0 {
				push_toast(g, "WATER EMPTY - REFILL AT SPRING", TOAST_CINNABAR, 1.8)
				audio_play_chime(audio, 280.0)
			} else if g.steep_number != 2 && tea_idx < len(m.tea_stock) && m.tea_stock[tea_idx] <= 0 {
				push_toast(g, "OUT OF LEAF - SWITCH TEA", TOAST_CINNABAR, 1.8)
				audio_play_chime(audio, 280.0)
			}
		}
	case .F:
		// Fan embers to raise kettle temperature up to rolling boil (~98 C) with fragrant steam burst!
		m.brazier_heat = 1.0
		update_water_temp(g)
		g.steam_bloom = max(g.steam_bloom, 0.85)
		audio_play_brazier_fan(audio)
		push_toast(g, fmt.tprintf("EMBERS FANNED -- KETTLE %dC", int(math.round(g.water_temp_c))), TOAST_AMBER, 1.6)
		return
	case .LEFT, .A:
		if g.brew_phase == .Idle && g.steep_number != 2 {
			cycle_active_seat(g, audio, -1)
		}
		return
	case .RIGHT, .D:
		if g.brew_phase == .Idle && g.steep_number != 2 {
			cycle_active_seat(g, audio, 1)
		}
		return
	case .Q:
		if !g.is_story_pour && g.brew_phase == .Ready_To_Price && g.second_steep_available && !g.offered_second_steep && g.steep_number == 1 {
			if m.water_cups <= 0 {
				push_toast(g, "WATER EMPTY - REFILL AT SPRING", TOAST_CINNABAR, 1.8)
				audio_play_chime(audio, 280.0)
				return
			}
			// Arm Push-Your-Luck Second Steep (tighter golden crest, higher reward, bitter cliff if over-poured!)
			g.first_steep_progress = g.brew_progress
			g.first_steep_poetic = g.poured_poetic_hour
			g.brew_phase = .Idle
			g.steep_number = 2
			g.offered_second_steep = true
			g.second_steep_available = false
			g.second_steep_bitter = false
			g.brew_progress = 0.0
			g.cup_fill = 0.0
			g.pour_tilt = 0.0
			g.first_brew_spot = 0.0
			g.pour_arm_gate = true
			if len(g.teas) > 0 {
				m.selected_tea = clamp(g.poured_tea_idx, 0, len(g.teas) - 1)
			}
			g.onboarding.second_steeped = true
			audio_play_second_steep(audio)
			push_toast(g, "2ND STEEP ARMED -- TIGHT GOLD CREST!", TOAST_BRASS, 2.2)
			set_subtitle(g, "Second Steep (Push Your Luck)", "Tighter golden crest (0.78..1.02) -- nail it for big Yi & tip, or overshoot into bitter leaves! HOLD [SPACE / CLICK].", 5.2)
		}
		return
	case .R:
		if !g.is_story_pour && g.brew_phase == .Ready_To_Price && !g.cake_paired_this_cup {
			if m.cake_stock > 0 {
				m.cake_stock -= 1
				g.cake_paired_this_cup = true
				push_toast(g, g.offered_second_steep && !g.second_steep_bitter ? "MASTER'S POUR + CAKE (+5c, +2 Yi)!" : "TEA CAKE PAIRED (+3c, +1 Yi)", TOAST_AMBER, 2.4)
				audio_play_chime(audio, 698.46)
				if is_overlook_weiqi_guest(g) {
					c := &g.customers[g.seated_customer]
					set_subtitle(g, customer_display_name(g, c^),
						"A steamed tea cake! Brother, sit, sit. One bite for you, one for me -- I spent all morning saving three stones, and now I see the whole board.",
						6.2)
					push_toast(g, "TEA & WEIQI AT THE OVERLOOK!", TOAST_JADE, 2.6)
				}
			} else {
				push_toast(g, "NO TEA CAKES - BUY IN VILLAGE", TOAST_CINNABAR, 2.0)
				audio_play_chime(audio, 280.0)
			}
		}
		return
	}
}

Shop_Item :: struct {
	label:       string,
	cost:        int,
	kind:        int, // 0 = tea (idx in param), 1 = stall upgrade, 2 = vessel upgrade, 3 = rice wine, 4 = tea cakes
	param:       int,
	owned:       bool,
	demo_locked: bool, // Act II+ full-game preview item (locked north of the Pass in the Act I Demo)
}

is_demo_shop_tea :: proc(tea_id: string) -> bool {
	switch tea_id {
	case "road_brick", "green", "jasmine", "white", "liu_bao":
		return true
	}
	return false
}

build_shop_items :: proc(g: ^Game_State, out: ^[16]Shop_Item) -> int {
	n := 0
	// Act I Upgrades first (Wooden Handcart + Yixing Teapot available in Demo; Mobile Teahouse & Gaiwan teased for Acts II+)
	if g.merchant.stall_tier == .Biandan_Mat {
		out[n] = Shop_Item{"Upgrade: Wooden Handcart (+3 Water, 2 Seats)", HANDCART_COST, 1, int(Stall_Tier.Handcart), false, false}
		n += 1
	} else if g.merchant.stall_tier == .Handcart {
		out[n] = Shop_Item{"Mobile Teahouse Carriage (3 Seats)", MOBILE_TEAHOUSE_COST, 1, int(Stall_Tier.Mobile_Teahouse), false, true}
		n += 1
	}

	if g.merchant.vessel_tier == .Clay_Kettle {
		out[n] = Shop_Item{"Upgrade: Yixing Clay Teapot (+1c / cup)", YIXING_POT_COST, 2, int(Vessel_Tier.Yixing_Pot), false, false}
		n += 1
	} else if g.merchant.vessel_tier == .Yixing_Pot {
		out[n] = Shop_Item{"Jingdezhen Porcelain Gaiwan (+2c / cup)", PORCELAIN_GAIWAN_COST, 2, int(Vessel_Tier.Porcelain_Gaiwan), false, true}
		n += 1
	}

	if n < 15 {
		out[n] = Shop_Item{"Steamed Osmanthus Tea Cakes (3x Chadian)", TEA_CAKE_COST, 4, 0, false, false}
		n += 1
	}

	// 5 Act I buyable teas (tight, focused demo economy; Sheng Pu'er stays a hidden Bridge Cache find!)
	for t, i in g.teas {
		if n >= 13 || i >= len(g.merchant.tea_stock) {
			break
		}
		if is_demo_shop_tea(t.id) {
			out[n] = Shop_Item{t.name, t.buy_cost, 0, i, false, false}
			n += 1
		}
	}

	if n < 14 {
		out[n] = Shop_Item{"Jug of Huangjiu Yellow Rice Wine (-35% Fatigue)", RICE_WINE_COST, 3, 0, false, false}
		n += 1
	}

	// Tasteful Act II+ northern tea teasers so players glimpse what waits past the Northern Pass!
	for t, i in g.teas {
		if n >= 16 || i >= len(g.merchant.tea_stock) {
			break
		}
		if t.id == "da_hong_pao" || t.id == "ancient_tree" {
			out[n] = Shop_Item{t.name, t.buy_cost, 0, i, false, true}
			n += 1
		}
	}
	return n
}

@(private)
handle_shop_key :: proc(g: ^Game_State, audio: ^Audio_State, scancode: sdl.Scancode) {
	items: [16]Shop_Item
	count := build_shop_items(g, &items)

	#partial switch scancode {
	case .E, .TAB, .ESCAPE:
		g.mode = .Exploring
		audio_play_chime(audio, 392.0)
		return
	case .W, .UP:
		g.shop_cursor = (g.shop_cursor - 1 + count) % max(count, 1)
		audio_play_chime(audio, 480.0)
	case .S, .DOWN:
		g.shop_cursor = (g.shop_cursor + 1) % max(count, 1)
		audio_play_chime(audio, 420.0)
	case .SPACE, .RETURN, .KP_ENTER:
		if g.shop_cursor >= 0 && g.shop_cursor < count {
			it := items[g.shop_cursor]
			if it.demo_locked {
				set_subtitle(g, "Old Tea Supplier", "Those rare northern leaves and grand carriages wait past the Pass in Red-Cliff Ferry & Ya'an -- coming in the full release of Second Steep!", 5.2)
				push_toast(g, "FULL GAME: NORTH OF THE PASS", TOAST_BRASS, 2.4)
				audio_play_chime(audio, 392.0)
				return
			}
			if g.merchant.copper < it.cost {
				if !try_grant_credit_brick(g, audio, "Old Tea Supplier") {
					set_subtitle(g, "Old Tea Supplier", "A little short of wen today, Laoban? Go gently up the ridge -- brew a few cups and come knock on my door again.", 4.2)
					audio_play_voice(audio, 0.82, 4)
				}
				return
			}
			g.merchant.copper -= it.cost
			g.onboarding.shopped = true
			audio_play_coin(audio)
			switch it.kind {
			case 0: // Tea stock
				t := g.teas[it.param]
				g.merchant.tea_stock[it.param] += t.servings_per_buy
				g.merchant.selected_tea = it.param
				set_subtitle(g, "Old Tea Supplier", fmt.tprintf("There, a full measure of %s (+%d cups). Wrap it tight -- mountain mist gets into everything.", t.short_name, t.servings_per_buy), 4.0)
				push_toast(g, fmt.tprintf("+%d %s CUPS", t.servings_per_buy, t.short_name), TOAST_JADE, 2.4)
				mark_tea_tasted(g, audio, it.param)
				audio_play_chime(audio, 660.0)
			case 1: // Stall tier upgrade
				g.merchant.stall_tier = Stall_Tier(it.param)
				water_gain := (g.merchant.stall_tier == .Handcart) ? 3 : 4
				g.merchant.max_water_cups += water_gain
				g.merchant.water_cups = g.merchant.max_water_cups
				set_subtitle(g, "Cartwright", "Good cedar and tight joinery, Laoban! Pitch your new rig [E] on the road -- travelers will spot your banner from half a li away.", 4.8)
				push_toast(g, "UPGRADE UNLOCKED!", TOAST_BRASS, 2.8)
				audio_play_guzheng_chord(audio, true)
				_ = save_game(g)
			case 2: // Vessel upgrade
				g.merchant.vessel_tier = Vessel_Tier(it.param)
				set_subtitle(g, "Potter", "Fine clay wakes up even humble leaves, Shifu. Wait for the huigan -- your guests will taste the difference.", 4.5)
				push_toast(g, "UPGRADE UNLOCKED!", TOAST_BRASS, 2.8)
				audio_play_guzheng_chord(audio, true)
				_ = save_game(g)
			case 3: // Yellow rice wine
				g.merchant.fatigue = max(g.merchant.fatigue - 0.35, 0.0)
				g.merchant.has_rice_wine = true
				set_subtitle(g, "Tavern", "Warm huangjiu from the back jar, Brother. Takes the mountain damp right out of your shoulders.", 4.0)
				push_toast(g, "FATIGUE EASED", TOAST_AMBER, 2.2)
				audio_play_chime(audio, 660.0)
			case 4: // Steamed tea cakes (chadian)
				g.merchant.cake_stock += 3
				if is_stall_at_overlook(g) {
					set_subtitle(g, "Tea Baker", "Fresh steamed osmanthus chadian for the Overlook scholars (+3 cakes). A fine companion to a second steep, Laoban!", 5.0)
				} else {
					set_subtitle(g, "Tea Baker", "Warm steamed osmanthus chadian (+3 cakes). Sit by the Overlook at dawn or dusk -- scholars love a sweet bite with their tea.", 5.8)
				}
				push_toast(g, "+3 STEAMED TEA CAKES", TOAST_AMBER, 2.4)
				audio_play_chime(audio, 698.46)
			}
			new_count := build_shop_items(g, &items)
			g.shop_cursor = clamp(g.shop_cursor, 0, max(new_count - 1, 0))
		}
	}
}

compute_cup_payout :: proc(g: ^Game_State, tea_idx, cust_idx: int, flatter: bool = false) -> int {
	if len(g.teas) == 0 {
		return 0
	}
	t_idx := clamp(tea_idx, 0, len(g.teas) - 1)
	tea := g.teas[t_idx]
	mult: f32 = 1.0
	if t_idx < len(g.daily_price_mult) && g.daily_price_mult[t_idx] > 0.0 {
		mult = g.daily_price_mult[t_idx]
	}
	market_price := max(int(math.round(f32(tea.fair_price) * mult)), tea.fair_price)
	if flatter {
		market_price += max(market_price / 2, 1)
	}
	vessel_bonus := 0
	switch g.merchant.vessel_tier {
	case .Clay_Kettle:      vessel_bonus = 0
	case .Yixing_Pot:       vessel_bonus = 1
	case .Porcelain_Gaiwan: vessel_bonus = 2
	}
	stall_bonus := (g.merchant.stall_tier == .Mobile_Teahouse) ? 1 : 0
	master_bonus := (g.brew_quality >= 0.85) ? 1 : -1
	pref_bonus := 0
	if cust_idx >= 0 && cust_idx < len(g.customers) && t_idx == g.customers[cust_idx].requested_tea {
		pref_bonus = 1
	}
	// Direction #3 Push-Your-Luck Second Steep: sweet crest awards +2c (and +2c Master's Pour cake synergy); bitter over-steep forfeits bonus!
	temp_bonus := 0
	sweet_second := g.offered_second_steep && !g.second_steep_bitter
	second_steep_bonus := sweet_second ? ((g.brew_quality >= 0.85) ? 2 : 1) : 0
	cake_bonus := g.cake_paired_this_cup ? (sweet_second ? 5 : 3) : 0
	overlook_bonus := 0
	if is_stall_at_overlook(g) && !flatter {
		if sweet_second {
			overlook_bonus += 1 // Vista Second Steep
		}
		poetic := (g.brew_phase == .Ready_To_Price) ? g.poured_poetic_hour : is_poetic_hour(g.day_time)
		if poetic {
			overlook_bonus += 1 // Poetic Hour
		}
	}
	return max(1, market_price + vessel_bonus + stall_bonus + master_bonus + pref_bonus + temp_bonus + second_steep_bonus + cake_bonus) + overlook_bonus
}

@(private)
companion_non_gift_reply :: proc(ci, choice: int, is_second_steep, was_gifted: bool, def: Companion_Def) -> string {
	if is_second_steep && choice != 1 && len(def.stages[2].second_steep_reply) > 0 {
		return def.stages[2].second_steep_reply
	}
	if choice == 1 {
		if Companion_ID(ci) == .Xu_Wenyuan && len(def.stages[2].greedy_reply) > 0 {
			return def.stages[2].greedy_reply
		}
		switch Companion_ID(ci) {
		case .Lin_Cheng:
			return "Steep copper today, Lao Gu... Still, here is every wen. Keep your scales honest on the road north."
		case .Gao_Tieshan:
			return "Hmph -- still pinching copper like a Chengdu guild boss, Lao Gu? Here is your wen; don't let coin chill a good kettle."
		case .Mei_Suyun:
			return "Take your sharp copper if you must, stubborn old copyist -- don't let silver turn your hands cold."
		case .A_Que:
			return "Heavy price today, Uncle Gu... Here is my ferry coin; I'll keep practicing my characters anyway."
		case .Pan_Dechang:
			return "Bold price and steady hands, Brother Gu -- though Ya'an has plenty of silver scales already."
		case .Xu_Wenyuan:
			return def.stages[2].greedy_reply
		}
	}
	if was_gifted {
		switch Companion_ID(ci) {
		case .Xu_Wenyuan:
			if choice == 2 {
				return "Put my copper back again, Uncle Gu? You already taught this failed scholar more than any examination hall."
			}
			return "Clear green tea and steady company, Uncle Gu -- my father already wrote back, and your stall feels like home on this road."
		case .Lin_Cheng:
			if choice == 2 {
				return "My sister slept straight through till dawn, Uncle Gu -- no coin can ever settle what we owe your little stove."
			}
			return "Honest copper for an honest cup, Uncle Gu. When your carrying pole reaches Red-Cliff pier, my ink-table waits for you."
		case .Gao_Tieshan:
			if choice == 2 {
				return "Still refusing Old Gao's coin? Keep that lantern swinging bright on the pass, Brother Gu -- I'll meet you further north!"
			}
			return "Dark Liu Bao and level weight, just like always. Good to see my old lantern swinging proud above your coals, Brother Gu!"
		case .Mei_Suyun:
			if choice == 2 {
				return "Still waving my coins away, impossible old scholar? Drink up -- the cliff wind won't wait for either of us."
			}
			return "Honest wen and gentle water, Old Gu. That gold-mended lid still holds its warmth nicely, doesn't it?"
		case .A_Que:
			if choice == 2 {
				return "No coin again, Uncle Gu? Just watch -- one day I'll pour sweet jasmine for you on the summit road!"
			}
			return "Straight copper for my teacher! My wooden crane still rides safe on your kettle handle, Uncle Gu!"
		case .Pan_Dechang:
			if choice == 2 {
				return "Still refusing Factor Pan's coin, Old Gu? You truly are the rarest tea merchant between Qionglai and Snow-Gate."
			}
			return "Level scales and unhurried steam, Brother Gu. Walk steady up to Snow-Gate -- Pan Dechang salutes a genuine rushang."
		}
	}
	// Stage 2 without keepsake unlock yet (e.g. warmth still below threshold): stay warm without promising the keepsake
	if choice == 2 {
		return def.stages[1].free_reply
	}
	return def.stages[1].fair_reply
}

@(private)
complete_service :: proc(g: ^Game_State, audio: ^Audio_State, choice: int) {
	if g.brew_phase != .Ready_To_Price {
		return
	}
	if g.seated_customer < 0 || g.seated_customer >= len(g.customers) {
		return
	}
	if len(g.teas) == 0 {
		return
	}

	m := &g.merchant
	cust_idx := g.seated_customer
	c := &g.customers[cust_idx]
	is_comp := c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) && c.companion_idx < NUM_COMPANIONS
	if !is_comp && len(g.archetypes) == 0 {
		return
	}

	arch_idx := (len(g.archetypes) > 0) ? clamp(c.archetype_idx, 0, len(g.archetypes) - 1) : 0
	speaker_name := customer_display_name(g, c^)
	voice_pitch: f32 = 1.0
	fair_line, greedy_line, free_line, second_line, rumor_line: string
	if is_comp {
		ci := c.companion_idx
		def := g.companions_def[ci]
		stage := clamp(g.companions[ci].stage, 0, 2)
		lines := def.stages[stage]
		voice_pitch = def.voice_pitch
		fair_line = lines.fair_reply
		greedy_line = lines.greedy_reply
		free_line = lines.free_reply
		second_line = lines.second_steep_reply
		rumor_line = lines.rumor
	} else {
		arch := g.archetypes[arch_idx]
		voice_pitch = arch.voice_pitch
		fair_line = arch.fair_reply
		greedy_line = arch.greedy_reply
		free_line = arch.free_reply
		second_line = arch.second_steep_reply
		rumor_line = arch.rumor
	}

	poured_idx := clamp(g.poured_tea_idx, 0, len(g.teas) - 1)
	base_pay := compute_cup_payout(g, poured_idx, cust_idx)
	is_second_steep := (g.steep_number == 2 || g.offered_second_steep) && !g.second_steep_bitter
	bitter_second := (g.steep_number == 2 || g.offered_second_steep) && g.second_steep_bitter

	// Check 3-maxim resonance against seated traveler (named companion or ambient archetype)
	resonated := false
	c_idx := clamp(choice, 0, 2)
	if len(g.maxims) > 0 {
		mx_idx := g.active_maxims[c_idx]
		if mx_idx >= 0 && mx_idx < len(g.maxims) {
			mx := g.maxims[mx_idx]
			if mx.favored_class != "any" && maxim_matches_customer(g, mx.favored_class, c^) {
				resonated = true
			}
		}
	}

	at_overlook := is_stall_at_overlook(g)
	vista_second_steep := at_overlook && is_second_steep
	poetic_now := at_overlook && g.poured_poetic_hour
	overlook_yi_bonus := (vista_second_steep ? 1 : 0) + (poetic_now ? 1 : 0)
	overlook_sincere_rumor := false

	reply := fair_line
	payout_sb := strings.builder_make(context.temp_allocator)
	append_tag :: proc(sb: ^strings.Builder, tag: string) {
		if len(tag) == 0 {
			return
		}
		if strings.builder_len(sb^) > 0 {
			strings.write_string(sb, " | ")
		}
		strings.write_string(sb, tag)
	}

	// Bespoke Act I Story Pour: quiet shared cup remembering Xiao-He (no commerce, deep warmth & Xiao-He's lullaby)
	if g.is_story_pour {
		yi_gain := 4 + overlook_yi_bonus
		m.yi += yi_gain
		m.free_today += 1
		reply = free_line
		append_tag(&payout_sb, "For Little Crane")
		append_tag(&payout_sb, fmt.tprintf("+%d Yi", yi_gain))
		push_toast(g, fmt.tprintf("+%d YI: SHARED FOR LITTLE CRANE", yi_gain), TOAST_JADE, 2.8)
		audio_play_xiaohe_lullaby(audio)
	} else {
	switch choice {
	case 0: // Sincere / Fair price
		pay := base_pay
		yi_gain := 1 + overlook_yi_bonus
		if resonated {
			yi_gain += 1
			push_toast(g, "MAXIM RESONATED!", TOAST_BRASS, 2.2)
		}
		if is_second_steep {
			yi_gain += (g.brew_quality >= 0.85) ? 3 : 1
			m.second_steeps_served += 1
		}
		if g.cake_paired_this_cup {
			yi_gain += is_second_steep ? 2 : 1
		}
		m.copper += pay
		m.earned_today += pay
		m.yi += yi_gain
		m.li += 1
		overlook_sincere_rumor = at_overlook && !is_second_steep && len(rumor_line) > 0 && rand.int_max(100) < 80
		poetic_reply := (!is_comp && at_overlook && !bitter_second) ? overlook_poetic_reply(g, cust_idx, is_second_steep) : ""
		fallback_reply := bitter_second ? "Aiya -- steeped a breath too long, Laoban! Bitter as mountain bark, yet I still thank you for the warm heart." : ((is_second_steep && len(second_line) > 0) ? second_line : fair_line)
		reply = (len(poetic_reply) > 0) ? poetic_reply : fallback_reply

		append_tag(&payout_sb, fmt.tprintf("+%dc", pay))
		append_tag(&payout_sb, fmt.tprintf("+%d Yi", yi_gain))
		if vista_second_steep && poetic_now {
			append_tag(&payout_sb, "Overlook 2nd Steep + Poetic")
		} else if vista_second_steep {
			append_tag(&payout_sb, "Overlook Second Steep")
		} else if poetic_now {
			append_tag(&payout_sb, "Poetic Hour")
		} else if is_second_steep {
			append_tag(&payout_sb, "Second Steep")
		}
		if g.cake_paired_this_cup {
			append_tag(&payout_sb, "+Cake")
		}
		if resonated {
			append_tag(&payout_sb, "Resonated")
		}

		push_toast(g, fmt.tprintf("+%d COPPER", pay), TOAST_AMBER, 2.2)
		push_toast(g, fmt.tprintf("+%d YI", yi_gain), TOAST_JADE, 2.2)
		if vista_second_steep {
			push_toast(g, "+1C +1 YI: VISTA SECOND STEEP!", TOAST_JADE, 2.8)
		}
		if poetic_now {
			push_toast(g, "+1C +1 YI: POETIC HOUR AT OVERLOOK!", TOAST_BRASS, 2.8)
		}
		audio_play_coin(audio)
		audio_play_voice(audio, voice_pitch, 6)
	case 1: // Flattery / Greedy overcharge (+50% of base market price only; bonuses never doubled, breaks Overlook spell!)
		pay := compute_cup_payout(g, poured_idx, cust_idx, true)
		yi_delta := -1
		if resonated {
			pay += 1
			push_toast(g, "MAXIM RESONATED! (+1c)", TOAST_BRASS, 2.2)
		}
		if is_second_steep {
			m.second_steeps_served += 1
		}
		m.copper += pay
		m.earned_today += pay
		m.li += 2
		m.yi += yi_delta
		m.gouged_today += 1
		reply = greedy_line

		append_tag(&payout_sb, fmt.tprintf("+%dc", pay))
		append_tag(&payout_sb, "+2 Li")
		append_tag(&payout_sb, "-1 Yi")
		if resonated {
			append_tag(&payout_sb, "Resonated")
		}

		push_toast(g, fmt.tprintf("+%d COPPER", pay), TOAST_AMBER, 2.2)
		push_toast(g, "+2 LI  -1 YI", TOAST_CINNABAR, 2.2)
		audio_play_coin(audio)
		audio_play_voice(audio, voice_pitch * 0.90, 7)
	case 2: // Wit / Free cup + traveler rumor!
		yi_gain := 3 + overlook_yi_bonus
		if resonated {
			yi_gain += 1
			push_toast(g, "MAXIM RESONATED!", TOAST_BRASS, 2.2)
		}
		if is_second_steep {
			yi_gain += (g.brew_quality >= 0.85) ? 3 : 1
			m.second_steeps_served += 1
		}
		if g.cake_paired_this_cup {
			yi_gain += is_second_steep ? 2 : 1
		}
		m.yi += yi_gain
		m.free_today += 1
		poetic_reply := (!is_comp && at_overlook && !bitter_second) ? overlook_poetic_reply(g, cust_idx, is_second_steep) : ""
		fallback_reply := bitter_second ? "Bitter as willow bark on that second steep, Elder -- haha, yet free warmth on a mountain road still beats cold wind!" : ((is_second_steep && len(second_line) > 0) ? second_line : free_line)
		reply = (len(poetic_reply) > 0) ? poetic_reply : fallback_reply

		append_tag(&payout_sb, "Gift Cup")
		append_tag(&payout_sb, fmt.tprintf("+%d Yi", yi_gain))
		if vista_second_steep && poetic_now {
			append_tag(&payout_sb, "Overlook 2nd Steep + Poetic")
		} else if vista_second_steep {
			append_tag(&payout_sb, "Overlook Second Steep")
		} else if poetic_now {
			append_tag(&payout_sb, "Poetic Hour")
		} else if is_second_steep {
			append_tag(&payout_sb, "Second Steep")
		}
		if g.cake_paired_this_cup {
			append_tag(&payout_sb, "+Cake")
		}
		if resonated {
			append_tag(&payout_sb, "Resonated")
		}

		push_toast(g, fmt.tprintf("+%d YI", yi_gain), TOAST_JADE, 2.4)
		if vista_second_steep {
			push_toast(g, "+1 YI: VISTA SECOND STEEP!", TOAST_JADE, 2.8)
		}
		if poetic_now {
			push_toast(g, "+1 YI: POETIC HOUR AT OVERLOOK!", TOAST_BRASS, 2.8)
		}
		audio_play_voice(audio, voice_pitch * 1.08, 6)
	}
	}

	rumor_shared := (g.is_story_pour || choice == 2 || (choice == 0 && (is_second_steep || overlook_sincere_rumor)))
	if rumor_shared {
		g.rumor_insight = true
		if !is_comp && arch_idx >= 0 && arch_idx < len(g.heard_rumors) {
			g.heard_rumors[arch_idx] = true
		}
		audio_play_rumor_chime(audio)
		push_toast(g, "RUMOR INSIGHT: FREE PATROL PASS!", TOAST_JADE, 2.8)
	}

	// Mark served tea tasted & unlock Xiao-He's margin note if new
	mark_tea_tasted(g, audio, poured_idx)

	// Update named companion relationship memory, story stage, keepsake & Xiao-He margin notes
	if is_comp {
		ci := c.companion_idx
		def := g.companions_def[ci]
		cm := &g.companions[ci]
		pre_stage := clamp(cm.stage, 0, 2)
		was_gifted := cm.keepsake_gifted
		cm.met = true
		cm.cups_served += 1
		cm.last_tea_idx = poured_idx

		switch choice {
		case 0: // Fair cup
			cm.warmth += 2
		case 1: // Greedy cup
			cm.times_gouged += 1
			cm.warmth -= 2
		case 2: // Free cup
			cm.free_cups_given += 1
			cm.warmth += 3
		}

		if is_second_steep {
			cm.second_steeps += 1
			cm.warmth += 2
		}
		cm.warmth = clamp(cm.warmth, -5, 10)
		if choice != 1 {
			cm.stage = min(cm.stage + 1, 2)
		}

		if !was_gifted && pre_stage == 2 && cm.cups_served >= 3 && cm.warmth >= 3 && choice != 1 {
			cm.keepsake_gifted = true
			cm.fate = 1 // Healed
			push_toast(g, fmt.tprintf("KEEPSAKE GIFTED: %s", def.keepsake_name), TOAST_BRASS, 3.2)
			if audio != nil {
				audio_play_guzheng_chord(audio, true)
			}
		} else if !cm.keepsake_gifted && cm.times_gouged >= 2 && cm.warmth <= -2 {
			cm.fate = 2 // Hardened
		} else if !cm.keepsake_gifted && cm.fate == 2 && cm.warmth > 0 {
			cm.fate = 0 // Journeying
		}

		gifted_now := !was_gifted && cm.keepsake_gifted
		if gifted_now {
			reply = (choice == 2) ? free_line : fair_line
		} else if pre_stage == 2 {
			reply = companion_non_gift_reply(ci, choice, is_second_steep, was_gifted, def)
		}

		if Companion_ID(ci) == .Lin_Cheng && (cm.stage >= 2 || cm.keepsake_gifted) {
			g.tax_clerk.active = false
			g.tax_clerk.approaching = false
		}

		switch Companion_ID(ci) {
		case .Gao_Tieshan:
			unlock_analects_note_by_id(g, audio, "note_iron_back_gao")
		case .Xu_Wenyuan:
			unlock_analects_note_by_id(g, audio, "note_xu_wenyuan")
		case .Lin_Cheng:
			unlock_analects_note_by_id(g, audio, "note_lin_cheng")
		case .Mei_Suyun, .A_Que, .Pan_Dechang:
		}
	}

	if !g.first_cup.recorded {
		g.first_cup = First_Cup_Memory{
			recorded               = true,
			archetype_idx          = is_comp ? -1 : arch_idx,
			companion_idx_plus_one = is_comp ? (c.companion_idx + 1) : 0,
			tea_idx                = poured_idx,
			choice                 = choice,
		}
	}

	m.served_today += 1
	g.total_cups_brewed += 1
	g.onboarding.brewed = true
	// Record last served identity so the same companion or ambient traveler never sits twice in a row
	if is_comp {
		g.last_served_companion = c.companion_idx
		g.last_served_archetype = -1
	} else {
		g.last_served_companion = -1
		g.last_served_archetype = arch_idx
	}
	service_fatigue: f32 = at_overlook ? (0.08 * 0.70) : 0.08
	m.fatigue = min(m.fatigue + service_fatigue, 1.0)

	// Notify the player right when the Northern Pass unlocks!
	if g.total_cups_brewed == 8 && g.day_number < 3 && g.secrets_found < 3 {
		push_toast(g, "NORTHERN PASS UNLOCKED!", TOAST_BRASS, 3.2)
	}

	// Populate the prominent Papyrus Dialogue Hold scroll; keep traveler seated until player acknowledges!
	set_subtitle(g, speaker_name, reply, 999.0)
	if rumor_shared && len(rumor_line) > 0 {
		set_dialogue_rumor(g, rumor_line)
	} else {
		set_dialogue_rumor(g, "")
	}
	set_dialogue_payout(g, strings.to_string(payout_sb))

	g.brew_phase = .Dialogue_Hold
	g.dialogue_lock_timer = 0.65
	g.pour_arm_gate = true
	g.brew_progress = 0.0
	g.pour_tilt = 0.0
	g.steep_number = 1
	g.offered_second_steep = false
	g.second_steep_available = false
	g.second_steep_bitter = false
	g.is_story_pour = false
	g.cake_paired_this_cup = false
	g.poured_temp_ideal = true
	g.poured_poetic_hour = false
	g.first_steep_progress = 0.0
	g.first_steep_poetic = false
	g.first_brew_spot = 0.0
}

pack_up_stall :: proc(g: ^Game_State) {
	g.merchant.stall_pitched = false
	g.brew_phase = .Idle
	g.brew_progress = 0
	g.pour_tilt = 0
	g.cup_fill = 0
	g.steep_number = 1
	g.second_steep_available = false
	g.offered_second_steep = false
	g.is_story_pour = false
	g.cake_paired_this_cup = false
	g.poured_temp_ideal = true
	g.poured_temp_c = 89.5
	g.poured_poetic_hour = false
	g.first_steep_progress = 0.0
	g.first_steep_poetic = false
	g.steam_bloom = 0.0
	g.first_brew_spot = 0.0
	g.dialogue_lock_timer = 0.0
	g.pour_arm_gate = false
	if g.subtitle_timer > 60.0 {
		g.subtitle_timer = 0.0
	}
	set_dialogue_rumor(g, "")
	set_dialogue_payout(g, "")
	for s in 0 ..< len(g.seated_seats) {
		idx := g.seated_seats[s]
		if idx >= 0 && idx < len(g.customers) {
			c := &g.customers[idx]
			c.state = .Leaving
			c.road_z = c.pos.z
			c.served_cooldown = 9.0
			c.greeted = false
			c.seat_timer = 0.0
			c.nav_best_dist = 0.0
		}
		g.seated_seats[s] = -1
		g.seat_tea[s] = -1
	}
	for i in 0 ..< len(g.customers) {
		if g.customers[i].state == .Approaching_Stall || g.customers[i].state == .Seated {
			g.customers[i].state = .Leaving
			g.customers[i].road_z = g.customers[i].pos.z
			g.customers[i].served_cooldown = 9.0
			g.customers[i].greeted = false
			g.customers[i].seat_timer = 0.0
			g.customers[i].nav_best_dist = 0.0
		}
	}
	g.active_seat = 0
	g.seated_customer = -1
}

@(private)
on_day_rollover :: proc(g: ^Game_State, audio: ^Audio_State) {
	g.day_number += 1
	g.merchant.served_today = 0
	g.merchant.free_today = 0
	g.merchant.gouged_today = 0
	g.merchant.earned_today = 0
	g.merchant.wild_plucked_today = false
	g.merchant.credit_rep_applied_today = false
	g.tax_clerk.bribed_today = false
	g.tax_clerk.confronted_today = false
	g.tax_clerk.approaching = false
	g.road_walk_dist = 0.0
	roll_daily_market_and_weather(g)
	if g.day_number == 3 && g.total_cups_brewed < 8 && g.secrets_found < 3 {
		push_toast(g, "NORTHERN PASS UNLOCKED!", TOAST_BRASS, 3.0)
		audio_play_chime(audio, 523.25)
	}
}

trigger_sleep :: proc(g: ^Game_State, audio: ^Audio_State, in_inn: bool) {
	pack_up_stall(g)
	g.slept_in_inn = in_inn
	g.mode = .Night_Reflection
	g.dialogue_lock_timer = 0.55

	// Pick an Analects quote matching how the day went (all 7 tags in analects.json reachable)
	desired_tag := "balanced"
	if needs_credit_rescue(g) {
		desired_tag = "broke"
	} else if g.merchant.copper >= MOBILE_TEAHOUSE_COST {
		desired_tag = "wealthy"
	} else if g.merchant.gouged_today > g.merchant.free_today && g.merchant.gouged_today > 0 {
		desired_tag = "greedy"
	} else if g.merchant.free_today > 0 || g.merchant.yi >= g.merchant.li + 3 {
		desired_tag = "righteous"
	} else if g.merchant.served_today == 0 || g.day_number % 2 == 0 {
		desired_tag = in_inn ? "inn" : "camp"
	}

	chosen := 0
	matches: [16]int
	mcount := 0
	for a, i in g.analects {
		if a.tag != desired_tag {
			continue
		}
		if desired_tag == "righteous" && g.merchant.free_today == 0 && a.id == "a10_gentle_charity" {
			continue
		}
		if mcount < len(matches) {
			matches[mcount] = i
			mcount += 1
		}
	}
	if mcount > 0 {
		idx_seed := (desired_tag == "balanced") ? (max(g.day_number - 1, 0) / 2) : max(g.day_number - 1, 0)
		chosen = matches[idx_seed % mcount]
	}
	g.reflection_idx = chosen
	audio_play_chime(audio, 293.66)
}

wake_next_day :: proc(g: ^Game_State, audio: ^Audio_State) {
	g.day_number += 1
	g.day_time = 0.06 // Fresh misty dawn
	g.merchant.fatigue = g.slept_in_inn ? 0.0 : 0.40
	g.merchant.brazier_heat = 0.78
	update_water_temp(g)
	g.merchant.pos = resolve_solid_obstacles(g.merchant.pos, 0.36)
	g.merchant.pos.y = terrain_height(g.merchant.pos.x, g.merchant.pos.z)
	g.merchant.served_today = 0
	g.merchant.free_today = 0
	g.merchant.gouged_today = 0
	g.merchant.earned_today = 0
	g.merchant.wild_plucked_today = false
	g.merchant.credit_rep_applied_today = false
	g.tax_clerk.bribed_today = false
	g.tax_clerk.confronted_today = false
	g.tax_clerk.approaching = false
	g.road_walk_dist = 0.0
	roll_daily_market_and_weather(g)
	g.mode = .Exploring
	set_subtitle(g, fmt.tprintf("Day %d - Dawn", g.day_number),
		g.slept_in_inn ? "Slept well, Laoban? Wash your face with warm water -- dawn mist is lifting over the valley, and the road awaits." : "A pine for a roof, a sleeve for a pillow. Morning dew sparkles on your bamboo hat, and you saved the innkeeper's eight-wen fee.",
		5.5)
	if g.day_number == 3 && g.total_cups_brewed < 8 && g.secrets_found < 3 {
		push_toast(g, "NORTHERN PASS UNLOCKED!", TOAST_BRASS, 3.0)
	}
	audio_play_chime(audio, 523.25)
	_ = save_game(g)
}

update_game :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32, keys: [^]bool, mouse_down: bool) {
	g.elapsed_time += dt
	g.steam_bloom = max(g.steam_bloom - dt, 0.0)

	if g.dialogue_lock_timer > 0.0 {
		g.dialogue_lock_timer = max(g.dialogue_lock_timer - dt, 0.0)
	}

	if g.mode != .Pause_Menu && g.subtitle_timer > 0 {
		g.subtitle_timer -= dt
	}

	// Update active floating HUD toasts
	for i in 0 ..< MAX_TOASTS {
		if g.toasts[i].timer > 0 {
			g.toasts[i].timer = max(g.toasts[i].timer - dt, 0.0)
		}
	}

	// Day/night cycle progression (1 full day ~ 150 seconds during active play)
	active_clock := g.mode == .Exploring || g.mode == .Brewing_Counter || g.mode == .Tea_Shop_Menu
	if !g.time_paused && active_clock {
		g.day_time += dt / 150.0
		if g.day_time >= 1.0 {
			g.day_time -= 1.0
			on_day_rollover(g, audio)
		}
	}

	// Dynamic weather wetness (Rainy -> wet sheen, Misty -> damp, Clear dusk -> gentle drizzle)
	target_wet: f32 = 0.08
	if g.weather == .Rainy {
		target_wet = 0.92
	} else if g.weather == .Misty {
		target_wet = 0.36
	} else if g.day_time > 0.62 {
		target_wet = 0.75
	}
	g.rain_wetness = lerp_f32(g.rain_wetness, target_wet, clamp(dt * 0.5, 0, 1))

	// Spatial ambient soundscape (mountain breeze, river/waterfall, brazier crackle, rain patter)
	river_dist := abs(g.merchant.pos.z - (8.0 + math.sin(g.merchant.pos.x * 0.09) * 1.6))
	waterfall_dist := dist_xz(g.merchant.pos, {-18.5, 0.0, 9.0})
	near_brazier := g.merchant.stall_pitched && (g.mode == .Brewing_Counter || dist_xz(g.merchant.pos, g.merchant.stall_pos) < 5.5)
	rain_amt: f32 = (g.weather == .Rainy) ? 0.85 : 0.0
	seated_refuge := g.mode == .Brewing_Counter && g.merchant.stall_pitched
	music_gain: f32 = 0.82
	if g.mode == .Pause_Menu || g.mode == .Night_Reflection {
		music_gain = 0.30
	} else if g.is_story_pour && g.mode == .Brewing_Counter {
		music_gain = 0.16
	} else if g.mode == .Roadside_Event || g.mode == .Tax_Confrontation || g.mode == .Opening_Dilemma ||
		(g.mode == .Brewing_Counter && (g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold)) {
		music_gain = 0.34
	}
	audio_update_ambient(audio, dt, g.merchant.pos.y, river_dist, waterfall_dist, near_brazier, rain_amt, seated_refuge, music_gain)

	// Update gameplay based on active mode
	g.merchant_moving = false
	switch g.mode {
	case .Exploring:
		update_exploring(g, audio, dt, keys)
	case .Brewing_Counter:
		update_brewing(g, audio, dt, keys, mouse_down)
	case .Title_Screen, .Opening_Dilemma, .Stall_Confirm, .Tea_Shop_Menu, .Secret_Inspect, .Night_Reflection, .Demo_Ending, .Tax_Confrontation, .Pause_Menu, .Travel_Journal, .Roadside_Event:
		// Gently relax teapot tilt if exiting counter mode
		g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
	}

	// Keep road travelers and Qing tea-tax patrol moving smoothly
	if g.mode != .Pause_Menu && g.mode != .Opening_Dilemma {
		update_customers(g, audio, dt)
	}
	update_tax_clerk(g, audio, dt)
	update_roadside_events(g, audio, dt)

	// Update camera (cinematic orbit on Title Screen, 3rd-person road, 1st-person tea counter, encounter two-shot)
	update_camera(g, dt)
}

@(private)
spawn_encounter_runner :: proc(g: ^Game_State, audio: ^Audio_State, chosen: int) {
	if chosen < 0 || chosen >= len(g.events) {
		return
	}
	ev := g.events[chosen]
	m := &g.merchant
	// Spawn ~14m ahead along the Tea Horse Road in Lao Gu's facing Z direction (clamped cleanly onto scenic road)
	dir_z: f32 = (math.cos(m.yaw) >= 0.0) ? 1.0 : -1.0
	spawn_z := clamp(m.pos.z + dir_z * 14.5, -22.0, 36.0)
	if abs(spawn_z - m.pos.z) < 7.5 {
		dir_z = -dir_z
		spawn_z = clamp(m.pos.z + dir_z * 14.5, -22.0, 36.0)
	}
	spawn_x := road_center_x(spawn_z) + dir_z * 0.75
	sp := resolve_solid_obstacles({spawn_x, 0, spawn_z}, 0.36)
	sp.y = terrain_height(sp.x, sp.z)

	dx := m.pos.x - sp.x
	dz := m.pos.z - sp.z
	g.encounter_runner = Encounter_Runner{
		active        = true,
		state         = .Running_To_Player,
		event_idx     = chosen,
		pos           = sp,
		yaw           = math.atan2(dx, dz),
		walk_phase    = 0.0,
		speed         = 4.4,
		wait_timer    = 0.0,
		depart_dir    = dir_z,
		hailed        = false,
		hat_style_idx = hat_style_index(ev.hat_style),
		female        = ev.female,
		clean_shaven  = ev.clean_shaven,
		voice_pitch   = encounter_voice_pitch(ev),
	}
	if audio != nil {
		audio_play_chime(audio, 523.25)
	}
}

@(private)
update_roadside_events :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32) {
	// 1. Update active tangible runner NPC (sprinting up, waiting for [E], talking, or departing down road)
	er := &g.encounter_runner
	if er.active && g.mode != .Pause_Menu && g.mode != .Opening_Dilemma && g.mode != .Title_Screen {
		m := &g.merchant
		ev := (er.event_idx >= 0 && er.event_idx < len(g.events)) ? g.events[er.event_idx] : Roadside_Event{}
		d_player := dist_xz(er.pos, m.pos)
		switch er.state {
		case .Inactive:
			er.active = false
		case .Running_To_Player:
			if g.mode != .Exploring && g.mode != .Stall_Confirm {
				er.speed = 0.0
				break
			}
			// Shout a voiced road hail once within earshot
			if !er.hailed && d_player <= 11.5 {
				er.hailed = true
				hail := (len(ev.hail_line) > 0) ? ev.hail_line : "Laoban! Wait a step -- spare a word!"
				push_toast(g, "SOMEONE IS RUNNING OVER!", TOAST_AMBER, 2.6)
				set_subtitle(g, encounter_speaker_name(ev), hail, 5.5)
				if audio != nil {
					audio_play_voice(audio, er.voice_pitch, 5)
				}
			}
			if d_player <= 2.15 {
				er.state = .Waiting_For_Talk
				er.speed = 0.0
				er.wait_timer = 0.0
			} else if d_player > 36.0 {
				er.state = .Departing
				er.wait_timer = 0.0
			} else {
				er.speed = 4.4
				step := min(er.speed * dt, max(d_player - 1.95, 0.0))
				old_p := er.pos
				er.pos = step_actor_clear_of_obstacles(er.pos, m.pos, step, 0.36, -1.0, false)
				er.pos.y = terrain_height(er.pos.x, er.pos.z)
				mx := er.pos.x - old_p.x
				mz := er.pos.z - old_p.z
				if mx * mx + mz * mz > 1e-6 {
					er.yaw = lerp_angle(er.yaw, math.atan2(mx, mz), clamp(dt * 12.0, 0, 1))
					er.walk_phase += math.sqrt(mx * mx + mz * mz) * 2.55
					if er.walk_phase >= math.TAU { er.walk_phase -= math.TAU }
				}
			}
		case .Waiting_For_Talk:
			er.speed = 0.0
			er.wait_timer += dt
			dx := m.pos.x - er.pos.x
			dz := m.pos.z - er.pos.z
			if dx * dx + dz * dz > 1e-4 {
				er.yaw = lerp_angle(er.yaw, math.atan2(dx, dz), clamp(dt * 8.0, 0, 1))
			}
			er.pos.y = terrain_height(er.pos.x, er.pos.z)
			if g.mode == .Exploring && d_player > 5.0 && d_player < 22.0 && er.wait_timer < 40.0 {
				er.state = .Running_To_Player
			} else if er.wait_timer >= 50.0 || d_player > 34.0 || g.mode == .Night_Reflection {
				er.state = .Departing
				er.wait_timer = 0.0
			}
		case .Talking:
			er.speed = 0.0
			dx := m.pos.x - er.pos.x
			dz := m.pos.z - er.pos.z
			if dx * dx + dz * dz > 1e-4 {
				er.yaw = lerp_angle(er.yaw, math.atan2(dx, dz), clamp(dt * 10.0, 0, 1))
			}
			er.pos.y = terrain_height(er.pos.x, er.pos.z)
		case .Departing:
			er.speed = 2.65
			er.wait_timer += dt
			tz := clamp(er.pos.z + er.depart_dir * 4.0, -34.0, 40.0)
			tx := road_center_x(tz) + er.depart_dir * 0.85
			old_p := er.pos
			er.pos = step_actor_clear_of_obstacles(er.pos, {tx, 0, tz}, er.speed * dt, 0.36, -1.0, false)
			er.pos.y = terrain_height(er.pos.x, er.pos.z)
			mx := er.pos.x - old_p.x
			mz := er.pos.z - old_p.z
			if mx * mx + mz * mz > 1e-6 {
				er.yaw = lerp_angle(er.yaw, math.atan2(mx, mz), clamp(dt * 10.0, 0, 1))
				er.walk_phase += math.sqrt(mx * mx + mz * mz) * 2.2
				if er.walk_phase >= math.TAU { er.walk_phase -= math.TAU }
			}
			if d_player > 26.0 || er.wait_timer > 11.0 || abs(er.pos.z) >= 38.5 {
				er.active = false
				er.state = .Inactive
			}
		}
		return
	}

	// 2. Spawn a fresh tangible encounter runner on the road once Lao Gu walks ~22m on a new day
	if !(g.mode == .Exploring && !g.time_paused && g.brew_phase == .Idle && !g.tax_clerk.approaching && len(g.events) > 0 && g.last_event_day != g.day_number && g.elapsed_time > 6.0) {
		return
	}
	if g.road_walk_dist < 22.0 {
		return
	}
	chosen := max(g.day_number - 1, 0) % len(g.events)
	for i in 0 ..< len(g.events) {
		if i >= len(g.seen_events) || !g.seen_events[i] {
			chosen = i
			break
		}
	}
	g.last_event_day = g.day_number
	g.road_walk_dist = 0.0
	spawn_encounter_runner(g, audio, chosen)
}

@(private)
update_tax_clerk :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32) {
	tc := &g.tax_clerk
	lin_idx := int(Companion_ID.Lin_Cheng)
	lin_retired := g.companions[lin_idx].stage >= 2 || g.companions[lin_idx].keepsake_gifted
	tc.active = !lin_retired && !is_companion_active_on_road(g, lin_idx)
	if !tc.active {
		tc.approaching = false
		return
	}
	if g.mode == .Pause_Menu || g.mode == .Tax_Confrontation || g.mode == .Title_Screen || g.mode == .Opening_Dilemma || g.mode == .Night_Reflection || g.mode == .Demo_Ending || g.mode == .Secret_Inspect || g.mode == .Travel_Journal || g.mode == .Roadside_Event {
		tc.approaching = false
		return
	}
	if g.mode == .Brewing_Counter && (g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold) {
		return
	}

	m := &g.merchant
	merchant_near := g.mode == .Brewing_Counter || dist_xz(m.pos, m.stall_pos) < 12.0
	should_confront := g.companions[lin_idx].stage < 2 && m.stall_pitched && merchant_near && is_in_village_square(m.stall_pos) && !is_stall_at_overlook(g) && !tc.bribed_today && (g.mode == .Exploring || g.mode == .Brewing_Counter)
	if should_confront {
		tc.approaching = true
		tc.walk_phase += dt * 7.4
		dx := m.stall_pos.x - tc.pos.x
		dz := m.stall_pos.z - tc.pos.z
		d := math.sqrt(dx * dx + dz * dz)
		if d < 2.6 {
			g.mode = .Tax_Confrontation
			g.dialogue_lock_timer = 0.55
			tc.approaching = false
			tc.confronted_today = true
			g.companions[int(Companion_ID.Lin_Cheng)].met = true
			audio_play_voice(audio, 1.04, 7)
			set_subtitle(g, "Clerk Lin Cheng",
				fmt.tprintf("Halt, stall keeper! Your name, tea tally, and county seal -- ah, Old Copyist Gu? County rules require %dc, a lawful defense, or clearing the square!", TAX_BRIBE_COST),
				9.0)
			push_toast(g, "TAX PATROL: CLERK LIN CHENG!", TOAST_CINNABAR, 2.6)
		} else {
			step := min(d, 3.4 * dt)
			old_pos := tc.pos
			tc.pos = step_actor_clear_of_obstacles(tc.pos, m.stall_pos, step, 0.36, 1.0, true)
			mx := tc.pos.x - old_pos.x
			mz := tc.pos.z - old_pos.z
			tc.yaw = (mx * mx + mz * mz > 1e-6) ? math.atan2(mx, mz) : math.atan2(dx, dz)
		}
		tc.pos.y = terrain_height(tc.pos.x, tc.pos.z)
	} else {
		tc.approaching = false
		tc.patrol_t += dt * 0.24
		tc.walk_phase += dt * 5.2
		target_z := 30.0 + math.sin(tc.patrol_t) * 7.5
		target_x := road_center_x(target_z) + 1.8
		dx := target_x - tc.pos.x
		dz := target_z - tc.pos.z
		d := math.sqrt(dx * dx + dz * dz)
		if d > 0.01 {
			step := min(d, 2.2 * dt)
			old_pos := tc.pos
			tc.pos = step_actor_clear_of_obstacles(tc.pos, {target_x, 0, target_z}, step, 0.36, -1.0, true)
			mx := tc.pos.x - old_pos.x
			mz := tc.pos.z - old_pos.z
			tc.yaw = (mx * mx + mz * mz > 1e-6) ? math.atan2(mx, mz) : math.atan2(dx, dz)
		}
		tc.pos.y = terrain_height(tc.pos.x, tc.pos.z)
	}
}

@(private)
update_exploring :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32, keys: [^]bool) {
	m := &g.merchant

	// Keyboard camera yaw orbit with Q / Left and Right arrows
	if keys[sdl.Scancode.Q] || keys[sdl.Scancode.LEFT] {
		g.cam_yaw -= 1.7 * dt
	}
	if keys[sdl.Scancode.RIGHT] {
		g.cam_yaw += 1.7 * dt
	}

	move_fwd: f32 = 0
	move_right: f32 = 0
	if keys[sdl.Scancode.W] || keys[sdl.Scancode.UP] {
		move_fwd += 1
	}
	if keys[sdl.Scancode.S] || keys[sdl.Scancode.DOWN] {
		move_fwd -= 1
	}
	if keys[sdl.Scancode.D] {
		move_right += 1
	}
	if keys[sdl.Scancode.A] {
		move_right -= 1
	}

	if move_fwd != 0 || move_right != 0 {
		// Camera forward on XZ plane
		fwd := Vec3{-math.sin(g.cam_yaw), 0, -math.cos(g.cam_yaw)}
		right := Vec3{math.cos(g.cam_yaw), 0, -math.sin(g.cam_yaw)}
		dir := fwd * move_fwd + right * move_right
		len_d := math.sqrt(dir.x * dir.x + dir.z * dir.z)
		if len_d > 0.001 {
			dir /= len_d
			// Grounded 61-year-old elder walking pace: noticeably slower when carrying tea setup!
			speed: f32 = 3.75 // Walking light (stall pitched, hands free)
			if !m.stall_pitched {
				switch m.stall_tier {
				case .Biandan_Mat:     speed = 2.75 // Carrying pole, kettle, charcoal & baskets on shoulders
				case .Handcart:        speed = 3.10 // Rolling wooden tea handcart
				case .Mobile_Teahouse: speed = 3.45 // Donkey pulling the mobile teahouse
				}
			}
			speed *= 1.0 - 0.14 * smoothstep(0.65, 1.0, m.fatigue)
			if keys[sdl.Scancode.LSHIFT] {
				speed *= 1.32
			}
			old_pos := m.pos

			can_step :: proc(old_p: Vec3, tx, tz: f32) -> (ok: bool, out: Vec3) {
				c := resolve_solid_obstacles({clamp(tx, -26.0, 26.0), 0, clamp(tz, -42.0, 42.0)}, 0.36)
				if c.x < -26.0 || c.x > 26.0 || c.z < -42.0 || c.z > 42.0 {
					return false, old_p
				}
				// Prevent bypassing the closed Northern Pass toll gate around the pillars on foot
				gx, gz, gyaw := northern_pass_frame()
				gp_old := rot_y({old_p.x - gx, 0, old_p.z - gz}, -gyaw)
				gp_new := rot_y({c.x - gx, 0, c.z - gz}, -gyaw)
				if gp_new.z < -0.25 && (gp_old.z >= -0.25 || gp_new.z < gp_old.z) {
					return false, old_p
				}
				cy := terrain_height(c.x, c.z)
				if cy < -0.42 && cy < old_p.y {
					return false, old_p
				}
				md := dist_xz(old_p, c)
				if md > 0.001 && abs(cy - old_p.y) > md * 1.55 {
					return false, old_p
				}
				c.y = cy
				return true, c
			}

			// Subdivide movement into steps <= 0.36m so sprinting cannot tunnel through narrow balustrades
			total_dist := speed * dt
			substeps := max(int(math.ceil(total_dist / 0.36)), 1)
			step_dist := total_dist / f32(substeps)
			for _ in 0 ..< substeps {
				cur_p := m.pos
				next_x := clamp(cur_p.x + dir.x * step_dist, -26.0, 26.0)
				next_z := clamp(cur_p.z + dir.z * step_dist, -42.0, 42.0)
				if ok, cand := can_step(cur_p, next_x, next_z); ok {
					m.pos = cand
				} else if ok_x, cx := can_step(cur_p, next_x, cur_p.z); ok_x && dist_xz(cur_p, cx) > 0.0005 {
					m.pos = cx
				} else if ok_z, cz := can_step(cur_p, cur_p.x, next_z); ok_z && dist_xz(cur_p, cz) > 0.0005 {
					m.pos = cz
				} else {
					m.pos.y = terrain_height(m.pos.x, m.pos.z)
					break
				}
			}

			target_yaw := math.atan2(dir.x, dir.z)
			m.yaw = lerp_angle(m.yaw, target_yaw, clamp(dt * 10.0, 0, 1))

			// Distance-gated walking cycle, fatigue, road micro-event accumulator & footsteps
			traveled := dist_xz(old_pos, m.pos)
			if traveled > 0.0001 {
				g.merchant_moving = true
				g.onboarding.moved = true
				m.fatigue = min(m.fatigue + dt * 0.0035, 1.0)
				g.walk_cycle += traveled * 2.25
				if g.walk_cycle >= math.TAU {
					g.walk_cycle -= math.TAU
				}
				if abs(m.pos.x - road_center_x(m.pos.z)) < 3.2 {
					g.road_walk_dist += traveled
				}
				stride: f32 = keys[sdl.Scancode.LSHIFT] ? 1.10 : 0.85
				g.step_accum += traveled / stride
				steps := 0
				for g.step_accum >= 1.0 && steps < 2 {
					g.step_accum -= 1.0
					steps += 1
					on_stone := abs(m.pos.x - road_center_x(m.pos.z)) < 2.8 || is_in_village_square(m.pos)
					audio_play_footstep(audio, on_stone)
				}
				if is_near_northern_pass(g) {
					unlock_analects_note_by_id(g, audio, "note_snow_gate")
				}
			}
		}
	} else {
		m.pos.y = terrain_height(m.pos.x, m.pos.z)
	}
}

@(private)
update_brewing :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32, keys: [^]bool, mouse_down: bool) {
	m := &g.merchant
	at_overlook := is_stall_at_overlook(g)
	g.first_brew_spot = max(g.first_brew_spot - dt, 0.0)

	// Kettle cools slowly from boiling (~98 C) down toward gentle simmer (~78 C); [F] fans embers back to boil!
	m.brazier_heat = max(m.brazier_heat - dt * 0.025, 0.10)
	update_water_temp(g)

	// Automatically open the Greeting Papyrus Scroll when a seated traveler awaits introduction!
	if g.brew_phase == .Idle && try_begin_greeting(g, audio) {
		return
	}

	holding_pour := keys[sdl.Scancode.SPACE] || mouse_down

	if g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold {
		g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
		g.subtitle_timer = max(g.subtitle_timer, 1.0)
		return
	}

	if g.seated_customer >= 0 && g.seated_customer < len(g.customers) && len(g.teas) > 0 {
		cust_seated := g.customers[g.seated_customer].state == .Seated
		tea_idx := clamp(m.selected_tea, 0, len(g.teas) - 1)
		switch g.brew_phase {
		case .Greeting, .Dialogue_Hold:
			g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
		case .Idle:
			g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
			if g.pour_arm_gate {
				if !holding_pour {
					g.pour_arm_gate = false
				}
				return
			}
			can_steep_leaf := (g.steep_number == 2) || (tea_idx < len(m.tea_stock) && m.tea_stock[tea_idx] > 0)
			if cust_seated && holding_pour && m.water_cups > 0 && can_steep_leaf {
				g.brew_phase = .Pouring
				if g.steep_number != 2 {
					g.steep_number = 1
					g.second_steep_available = false
					g.offered_second_steep = false
					g.cake_paired_this_cup = false
					g.poured_poetic_hour = false
					g.first_steep_progress = 0.0
					g.first_steep_poetic = false
					g.poured_tea_idx = tea_idx
				} else {
					g.poured_tea_idx = clamp(g.poured_tea_idx, 0, len(g.teas) - 1)
					m.selected_tea = g.poured_tea_idx
				}
				g.brew_progress = 0.0
				g.cup_fill = 0.0
				g.poured_temp_ideal = true
				g.steam_bloom = 0.0
				g.first_brew_spot = 0.0
				audio_play_pour(audio)
			}
		case .Pouring:
			p_tea_idx := clamp(g.poured_tea_idx, 0, len(g.teas) - 1)
			p_tea := g.teas[p_tea_idx]
			g.pour_tilt = lerp_f32(g.pour_tilt, 1.0, clamp(dt * 9.0, 0, 1))
			if holding_pour {
				prev_p := g.brew_progress
				// Fatigue never wrecks pour timing; Overlook & Story Pours offer a calm, unhurried pour!
				fatigue_mul: f32 = 1.0
				vista_pour_mul: f32 = g.is_story_pour ? 0.78 : (at_overlook ? 0.88 : 1.0)
				g.brew_progress += dt * pour_rate(p_tea.id) * fatigue_mul * vista_pour_mul / max(p_tea.steep_seconds, 0.8)
				g.cup_fill = clamp(g.brew_progress, 0.0, 1.0)
				tick_lo: f32 = g.is_story_pour ? 0.58 : ((g.steep_number == 2) ? 0.78 : 0.72)
				if prev_p < tick_lo && g.brew_progress >= tick_lo {
					audio_play_sweet_tick(audio)
					g.steam_bloom = (g.steep_number == 2 || g.is_story_pour) ? 0.90 : 0.45
				}
			}
			// BOTH Steep 1 AND Steep 2 use 100% identical Hold & Release muscle memory!
			finish_pour := !holding_pour || g.brew_progress >= 1.32
			if finish_pour {
				g.poured_tea_idx = p_tea_idx
				g.poured_temp_c = g.water_temp_c
				g.poured_temp_ideal = true
				g.poured_poetic_hour = at_overlook && is_poetic_hour(g.day_time)
				mark_tea_tasted(g, audio, p_tea_idx)
				// Evaluate brew quality:
				// Story Pour: tender, forgiving golden crest 0.58..1.20 (never ruins an emotional beat!).
				// Steep 1: forgiving golden zone 0.72..1.08.
				// Steep 2 (Push-Your-Luck): tighter golden crest 0.78..1.02; > 1.02 turns BITTER!
				gold_lo: f32 = g.is_story_pour ? 0.58 : ((g.steep_number == 2) ? 0.78 : 0.72)
				gold_hi: f32 = g.is_story_pour ? 1.20 : ((g.steep_number == 2) ? 1.02 : 1.08)
				g.second_steep_bitter = false
				if g.is_story_pour {
					g.brew_quality = 1.0
					push_toast(g, "WARM STEAM FOR LITTLE CRANE", TOAST_BRASS, 2.4)
					audio_play_chime(audio, 659.25)
				} else if g.brew_progress >= gold_lo && g.brew_progress <= gold_hi {
					g.brew_quality = 1.0
					push_toast(g, (g.steep_number == 2) ? "SWEET SECOND STEEP!" : "MASTER BREW!", TOAST_BRASS, 2.4)
					audio_play_chime(audio, (g.steep_number == 2) ? 783.99 : 659.25)
				} else if g.steep_number == 2 && g.brew_progress > gold_hi {
					g.second_steep_bitter = true
					g.brew_quality = 0.40
					push_toast(g, "OVER-STEEPED -- BITTER!", TOAST_CINNABAR, 2.6)
					audio_play_chime(audio, 240.0)
				} else if at_overlook && ((g.brew_progress >= 0.60 && g.brew_progress < gold_lo) || (g.steep_number == 1 && g.brew_progress > gold_hi && g.brew_progress <= 1.18)) {
					g.brew_quality = 0.60
					audio_play_chime(audio, 440.0)
				} else {
					g.brew_quality = 0.55
					audio_play_chime(audio, 392.0)
				}

				if g.steep_number == 1 {
					m.water_cups = max(m.water_cups - 1, 0)
					if p_tea_idx < len(m.tea_stock) {
						m.tea_stock[p_tea_idx] = max(m.tea_stock[p_tea_idx] - 1, 0)
					}
					steep_thresh: f32 = at_overlook ? 0.60 : 0.85
					g.second_steep_available = g.brew_quality >= steep_thresh
					g.offered_second_steep = false
					g.cake_paired_this_cup = false
					can_second_now := g.second_steep_available && m.water_cups > 0
					if can_second_now && !g.onboarding.second_steeped {
						g.first_brew_spot = 3.6
					}
					pick_active_maxims(g, g.seated_customer)
					if g.is_story_pour {
						g.second_steep_available = false
						set_subtitle(g, "A Quiet Cup for Little Crane",
							"Warm steam curls past Xiao-He's wrapped cup. Press [1 / CLICK] to share quietly beside Old Gao.",
							6.5)
					} else if g.brew_progress >= 0.72 && g.brew_progress <= 1.08 {
						set_subtitle(g, "Master Brew!",
							can_second_now ? "Fragrant steam curls. [Q] 2nd Steep (push luck!), [R] Cake, or serve [1] Honest / [2] Sweet Talk / [3] Free." : "Fragrant steam curls. [R] Cake, or serve [1] Honest / [2] Sweet Talk / [3] Free.",
							6.5)
					} else if g.second_steep_available {
						set_subtitle(g, "Overlook Pour",
							can_second_now ? "Misty peaks invite a second cup! [Q] 2nd Steep, [R] Cake, or serve [1] / [2] / [3]." : "Misty peaks frame your cup! [R] Cake, or serve [1] / [2] / [3].",
							6.5)
					} else {
						set_subtitle(g, "Tea Poured",
							g.brew_progress < 0.72 ? "A touch light. [R] Cake, or serve [1] Honest / [2] Sweet Talk / [3] Free." : "Bold and brisk. [R] Cake, or serve [1] Honest / [2] Sweet Talk / [3] Free.",
							6.5)
					}
				} else {
					// Push-Your-Luck Second Steep: consumes 1 water + extra daylight time!
					m.water_cups = max(m.water_cups - 1, 0)
					if !g.time_paused {
						g.day_time = min(g.day_time + 0.018, 0.995)
					}
					g.second_steep_available = false
					g.offered_second_steep = true
					if g.second_steep_bitter {
						set_subtitle(g, "Bitter Second Steep", "Steeped past the crest -- bitter as medicine (bonuses lost). Serve [1] Honest, [2] Sweet Talk, or [3] Free.", 6.5)
					} else if at_overlook {
						set_subtitle(g, "A View Worth a Second Steep", "Mountain mist lingers in the sweet amber cup (+3c/+3 Yi!). Pair [R] Cake or serve [1] / [2] / [3].", 6.5)
					} else {
						set_subtitle(g, "Sweet Second Steep!", "Returning sweetness blooms from the same leaves (+2c, +3 Yi)! Pair [R] Cake (Master's Pour!) or serve [1] / [2] / [3].", 6.5)
					}
				}
				g.brew_phase = .Ready_To_Price
			}
		case .Ready_To_Price:
			g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
		}
	} else {
		g.pour_tilt = lerp_f32(g.pour_tilt, 0.0, clamp(dt * 8.0, 0, 1))
		if g.pour_arm_gate && !holding_pour {
			g.pour_arm_gate = false
		}
	}
}

@(private)
step_actor_clear_of_obstacles :: proc(pos, target: Vec3, step, radius, prefer_side: f32, avoid_water: bool) -> Vec3 {
	dx := target.x - pos.x
	dz := target.z - pos.z
	d := math.sqrt(dx * dx + dz * dz)
	if d <= 1e-4 {
		return pos
	}
	nx := dx / d
	nz := dz / d
	in_water :: proc(p: Vec3) -> bool {
		return terrain_height(p.x, p.z) < -0.42
	}
	cand := Vec3{pos.x + nx * step, pos.y, pos.z + nz * step}
	res := resolve_solid_obstacles(cand, radius)
	direct_bad := dist_xz(pos, res) < step * 0.45 || (avoid_water && in_water(res))
	if direct_bad {
		s := (prefer_side < 0.0) ? f32(-1.0) : f32(1.0)
		// Try consistent tangent direction first (prevents frame-to-frame oscillation on flat walls)
		t1 := resolve_solid_obstacles({pos.x - nz * s * step, pos.y, pos.z + nx * s * step}, radius)
		t2 := resolve_solid_obstacles({pos.x + nz * s * step, pos.y, pos.z - nx * s * step}, radius)
		ok1 := dist_xz(pos, t1) > step * 0.25 && (!avoid_water || !in_water(t1))
		ok2 := dist_xz(pos, t2) > step * 0.25 && (!avoid_water || !in_water(t2))
		if ok1 {
			res = t1
		} else if ok2 {
			res = t2
		} else if avoid_water && in_water(res) {
			return pos
		}
	}
	res.y = terrain_height(res.x, res.z)
	return res
}

@(private)
step_customer_clear_of_obstacles :: proc(pos, target: Vec3, step: f32, prefer_side: f32 = 1.0) -> Vec3 {
	return step_actor_clear_of_obstacles(pos, target, step, 0.32, prefer_side, true)
}

@(private)
update_customers :: proc(g: ^Game_State, audio: ^Audio_State, dt: f32) {
	m := &g.merchant
	at_overlook := is_stall_at_overlook(g)
	road_dt := at_overlook ? dt * 0.80 : dt // ~1.25x calmer, unhurried road cadence at Overlook
	attract_radius: f32 = 16.0 + f32(int(m.stall_tier)) * 5.0
	if at_overlook {
		attract_radius += 4.5 // Scenic overlook draws travelers reliably up from the mountain road
	}
	can_greet := (g.mode == .Exploring || g.mode == .Brewing_Counter)

	for i in 0 ..< len(g.customers) {
		c := &g.customers[i]
		if !c.active {
			continue
		}
		if c.served_cooldown > 0 {
			c.served_cooldown -= (c.state == .Walking_Road) ? road_dt : dt
		}

		switch c.state {
		case .Walking_Road:
			c.road_z += c.road_dir * c.walk_speed * road_dt
			if c.road_z > 39.0 {
				c.road_z = 39.0
				c.road_dir = -1.0
				// Rotate to a fresh Mid-Qing archetype or Act I companion when looping from far end of the road
				if !m.stall_pitched || dist_xz(c.pos, m.stall_pos) > 18.0 {
					assign_road_traveler(g, i, false)
				}
			} else if c.road_z < -36.5 {
				c.road_z = -36.5
				c.road_dir = 1.0
				if !m.stall_pitched || dist_xz(c.pos, m.stall_pos) > 18.0 {
					assign_road_traveler(g, i, false)
				}
			}
			target_x := road_center_x(c.road_z) + (f32(i % 2) * 1.4 - 0.7)
			dx := target_x - c.pos.x
			dz := c.road_z - c.pos.z
			c.pos.x += dx * clamp(dt * 2.5, 0, 1)
			c.pos.z += dz * clamp(dt * 2.5, 0, 1)
			c.pos = resolve_solid_obstacles(c.pos, 0.32)
			c.pos.y = terrain_height(c.pos.x, c.pos.z)
			c.yaw = math.atan2(dx, dz)

			// If stall is pitched and ANY seat is open, nearby traveler notices the kettle smoke!
			// Never seat the same customer twice in a row or duplicate someone already at the stall.
			if can_greet && m.stall_pitched && c.served_cooldown <= 0 {
				if dist_xz(c.pos, m.stall_pos) < attract_radius {
					if is_same_as_last_served(g, c^) || is_same_as_any_seated_or_approaching(g, c^, i) {
						c.served_cooldown = 4.0
					} else {
						seat := find_empty_seat(g)
						if seat >= 0 {
							c.state = .Approaching_Stall
							c.seat_timer = 0.0
							c.nav_best_dist = 0.0
							c.nav_last_target = {}
							g.seated_seats[seat] = i
							g.seat_tea[seat] = m.selected_tea
							sync_active_seat(g)
						}
					}
				}
			}

		case .Approaching_Stall:
			seat := find_customer_seat(g, i)
			if !m.stall_pitched || seat < 0 {
				c.state = .Leaving
				c.road_z = c.pos.z
				c.served_cooldown = 9.0
				c.seat_timer = 0.0
				c.nav_best_dist = 0.0
				if seat >= 0 {
					g.seated_seats[seat] = -1
					g.seat_tea[seat] = -1
				}
				sync_active_seat(g)
				continue
			}
			seat_pos := m.stall_pos + rot_y(seat_local_offset(seat), m.stall_yaw)
			dx := seat_pos.x - c.pos.x
			dz := seat_pos.z - c.pos.z
			d := math.sqrt(dx * dx + dz * dz)
			if d < 0.28 {
				c.pos = seat_pos
				c.yaw = math.atan2(m.stall_pos.x - c.pos.x, m.stall_pos.z - c.pos.z)
				c.state = .Seated
				c.seat_timer = 0.0
				c.nav_best_dist = 0.0
				if g.mode == .Brewing_Counter && seat == g.active_seat {
					_ = try_begin_greeting(g, audio)
				} else if g.mode == .Exploring && !c.greeted && seat == g.active_seat {
					if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) {
						push_toast(g, fmt.tprintf("%s SEATED AT STALL!", g.companions_def[c.companion_idx].name), TOAST_BRASS, 2.6)
					} else {
						push_toast(g, "TRAVELER SEATED AT STALL!", TOAST_BRASS, 2.4)
					}
					audio_play_chime(audio, 523.25)
				}
			} else {
				nav_target := seat_pos
				// Route cross-river approaches over the stone bridge instead of wading underwater
				pos_side := c.pos.z - river_center_z(c.pos.x)
				tgt_side := seat_pos.z - river_center_z(seat_pos.x)
				if pos_side * tgt_side < 0.0 {
					b_cx, b_rz, _ := bridge_frame()
					if dist_xz(c.pos, {b_cx, 0, b_rz}) > 3.5 {
						nav_target = Vec3{b_cx, 0.0, b_rz}
					}
				}
				// Guide road travelers cleanly up onto the Overlook plateau before heading to the seat
				if at_overlook && seat_pos.x >= 2.2 && c.pos.x < 2.2 && abs(c.pos.z - OVERLOOK_POS.z) > 2.6 {
					nav_target = Vec3{2.6, 0.0, clamp(seat_pos.z, -19.2, -14.8)}
				}
				old_pos := c.pos
				cur_dist := dist_xz(old_pos, nav_target)
				if c.nav_best_dist <= 0.0 || dist_xz({c.nav_last_target.x, 0, c.nav_last_target.y}, nav_target) > 0.5 {
					c.nav_best_dist = cur_dist
					c.nav_last_target = {nav_target.x, nav_target.z}
				}
				step := min(cur_dist, 2.8 * dt)
				pref_side: f32 = (i % 2 == 0) ? 1.0 : -1.0
				c.pos = step_customer_clear_of_obstacles(c.pos, nav_target, step, pref_side)
				new_dist := dist_xz(c.pos, nav_target)
				if new_dist < c.nav_best_dist - 0.02 {
					c.nav_best_dist = new_dist
					c.seat_timer = 0.0
				} else {
					c.seat_timer += dt
				}
				if c.seat_timer >= 8.0 {
					// Release seat if traveler cannot make real progress toward stall so stalls never softlock
					g.seated_seats[seat] = -1
					g.seat_tea[seat] = -1
					sync_active_seat(g)
					c.state = .Walking_Road
					c.road_z = clamp(c.pos.z, -36.5, 39.0)
					c.served_cooldown = 8.0
					c.seat_timer = 0.0
					c.nav_best_dist = 0.0
					continue
				}
				mx := c.pos.x - old_pos.x
				mz := c.pos.z - old_pos.z
				if mx * mx + mz * mz > 1e-6 {
					c.yaw = math.atan2(mx, mz)
				} else {
					c.yaw = math.atan2(dx, dz)
				}
			}

		case .Seated:
			seat := find_customer_seat(g, i)
			if !m.stall_pitched || seat < 0 {
				c.state = .Leaving
				c.road_z = c.pos.z
				c.served_cooldown = 9.0
				if seat >= 0 {
					g.seated_seats[seat] = -1
					g.seat_tea[seat] = -1
				}
				sync_active_seat(g)
			} else if g.mode == .Brewing_Counter && !c.greeted && seat == g.active_seat {
				_ = try_begin_greeting(g, audio)
			}

		case .Leaving:
			// Walk safely back onto the main road (staying dry and clear of cliffs/river) before cycling
			rx := road_center_x(c.pos.z)
			leave_target := Vec3{rx, 0.0, clamp(c.pos.z + c.road_dir * 3.0, -36.5, 39.0)}
			// Exit Overlook plateau westward toward the road opening before turning along Z
			if c.pos.x >= 2.2 && abs(c.pos.z - OVERLOOK_POS.z) <= 3.4 {
				leave_target = Vec3{1.6, 0.0, clamp(c.pos.z, -19.0, -15.0)}
			}
			// Never step straight into the river gorge when leaving near the riverbank
			pos_side := c.pos.z - river_center_z(c.pos.x)
			tgt_side := leave_target.z - river_center_z(leave_target.x)
			if pos_side * tgt_side < 0.0 {
				b_cx, b_rz, _ := bridge_frame()
				if dist_xz(c.pos, {b_cx, 0, b_rz}) > 3.5 {
					leave_target = Vec3{b_cx, 0.0, b_rz}
				}
			}
			old_pos := c.pos
			c.pos = step_customer_clear_of_obstacles(c.pos, leave_target, 2.2 * dt)
			c.pos.y = terrain_height(c.pos.x, c.pos.z)
			mx := c.pos.x - old_pos.x
			mz := c.pos.z - old_pos.z
			if mx * mx + mz * mz > 1e-6 {
				c.yaw = math.atan2(mx, mz)
			}
			c.road_z = c.pos.z
			if c.served_cooldown < 5.5 && abs(c.pos.x - road_center_x(c.pos.z)) <= 1.0 {
				c.road_z = clamp(c.pos.z, -36.5, 39.0)
				assign_road_traveler(g, i, true)
				c.state = .Walking_Road
			}
		}
	}
	sync_active_seat(g)
}

@(private)
update_camera :: proc(g: ^Game_State, dt: f32) {
	m := &g.merchant
	target_pos: Vec3
	target_look: Vec3

	if g.mode != .Brewing_Counter {
		g.fp_look_yaw = lerp_f32(g.fp_look_yaw, 0.0, clamp(dt * 6.0, 0, 1))
		g.fp_look_pitch = lerp_f32(g.fp_look_pitch, 0.0, clamp(dt * 6.0, 0, 1))
	}

	if g.mode == .Title_Screen {
		// Elevated cinematic sweep keeping Overlook, Bridge & Village mid-frame with upper sky clear for Title Card
		pivot := Vec3{0.5, 4.0, 5.0}
		angle := math.PI - 0.22 + math.sin(g.elapsed_time * 0.13) * 0.28
		orbit_r: f32 = 31.0
		target_look = pivot
		target_pos = Vec3{
			pivot.x + math.sin(angle) * orbit_r,
			13.5 + math.sin(g.elapsed_time * 0.21) * 0.65,
			pivot.z + math.cos(angle) * orbit_r,
		}
		ground_y := terrain_height(target_pos.x, target_pos.z) + 3.4
		if target_pos.y < ground_y {
			target_pos.y = ground_y
		}
	} else if g.mode == .Opening_Dilemma {
		// Smoothly glide down behind the merchant overlooking the downhill Tea Horse Road
		yaw := math.PI + 0.14 + math.sin(g.elapsed_time * 0.18) * 0.12
		dist: f32 = 8.4
		pitch: f32 = 0.26
		cp := math.cos(pitch)
		sp := math.sin(pitch)
		offset := Vec3{math.sin(yaw) * cp * dist, sp * dist + 1.9, math.cos(yaw) * cp * dist}
		target_look = m.pos + Vec3{0, 1.35, 0}
		target_pos = target_look + offset
		ground_y := terrain_height(target_pos.x, target_pos.z) + 1.0
		if target_pos.y < ground_y {
			target_pos.y = ground_y
		}
	} else if g.mode == .Roadside_Event && g.encounter_runner.active {
		// Cinematic face-to-face over-the-shoulder two-shot framing the speaking traveler above the lower dialogue scroll!
		er := g.encounter_runner
		mid := lerp_vec3(m.pos, er.pos, 0.58)
		dir_xz := Vec3{er.pos.x - m.pos.x, 0, er.pos.z - m.pos.z}
		d_len := math.sqrt(dir_xz.x * dir_xz.x + dir_xz.z * dir_xz.z)
		fwd := (d_len > 0.01) ? (dir_xz / d_len) : Vec3{math.sin(m.yaw), 0, math.cos(m.yaw)}
		side := Vec3{fwd.z, 0, -fwd.x}
		target_look = Vec3{mid.x, er.pos.y + 1.24, mid.z}
		target_pos = m.pos - fwd * 2.15 + side * 1.38 + Vec3{0, 1.66, 0}
		ground_y := terrain_height(target_pos.x, target_pos.z) + 0.45
		if target_pos.y < ground_y {
			target_pos.y = ground_y
		}
	} else if g.mode == .Brewing_Counter && m.stall_pitched {
		// Intimate 1st-person counter view with subtle free-look (and gentle push-in during Story Pours!)
		cy_lift: f32 = 0.0
		if m.stall_tier == .Handcart        { cy_lift = 0.12 }
		if m.stall_tier == .Mobile_Teahouse { cy_lift = 0.22 }
		stall_fwd := Vec3{math.sin(m.stall_yaw), 0, math.cos(m.stall_yaw)}
		back_dist: f32 = g.is_story_pour ? 1.06 : 1.28
		eye_h: f32 = g.is_story_pour ? (1.48 + cy_lift) : (1.56 + cy_lift)
		target_pos = m.stall_pos - stall_fwd * back_dist + Vec3{0, eye_h, 0}
		look_yaw := m.stall_yaw + clamp(g.fp_look_yaw, -0.48, 0.48)
		base_pitch: f32 = g.is_story_pour ? -0.155 : -0.188
		look_pitch := base_pitch + clamp(g.fp_look_pitch, -0.24, 0.06)
		cp := math.cos(look_pitch)
		look_dir := Vec3{math.sin(look_yaw) * cp, math.sin(look_pitch), math.cos(look_yaw) * cp}
		target_look = target_pos + look_dir * 2.78
	} else {
		// Scenic 3rd-person over-the-shoulder camera (sweeps smoothly down to grass-level low angles)
		dist: f32 = 7.4
		cp := math.cos(g.cam_pitch)
		sp := math.sin(g.cam_pitch)
		scenic_lift := f32(1.85) * clamp((g.cam_pitch + 0.10) / 0.34, 0.0, 1.0)
		look_up_boost := max(f32(0.0), -0.15 - g.cam_pitch) * 3.8
		offset := Vec3{
			math.sin(g.cam_yaw) * cp * dist,
			sp * dist + scenic_lift,
			math.cos(g.cam_yaw) * cp * dist,
		}
		target_look = m.pos + Vec3{0, 1.35 + look_up_boost, 0}
		target_pos = target_look + offset
		// Keep camera just above the near-clip plane over terrain so low angles skim cleanly
		ground_y := terrain_height(target_pos.x, target_pos.z) + 0.22
		if target_pos.y < ground_y {
			target_pos.y = ground_y
		}
	}

	if g.elapsed_time < 0.05 {
		g.cam_pos = target_pos
		g.cam_target = target_look
	} else if g.mode != .Brewing_Counter && g.mode != .Title_Screen && g.mode != .Opening_Dilemma {
		// Buttery-smooth 3rd-person camera with gentler vertical Y damping over hills & bridge crown
		s_xz := 1.0 - math.exp(-8.5 * max(dt, 0.0))
		s_y := 1.0 - math.exp(-5.2 * max(dt, 0.0))
		g.cam_pos.x = lerp_f32(g.cam_pos.x, target_pos.x, s_xz)
		g.cam_pos.y = lerp_f32(g.cam_pos.y, target_pos.y, s_y)
		g.cam_pos.z = lerp_f32(g.cam_pos.z, target_pos.z, s_xz)
		g.cam_target.x = lerp_f32(g.cam_target.x, target_look.x, s_xz)
		g.cam_target.y = lerp_f32(g.cam_target.y, target_look.y, s_y)
		g.cam_target.z = lerp_f32(g.cam_target.z, target_look.z, s_xz)

		g.cam_pos.y = max(g.cam_pos.y, terrain_height(g.cam_pos.x, g.cam_pos.z) + 0.22)
		g.cam_pos = keep_camera_clear_of_buildings(g.cam_pos, g.cam_target)
		// Keep the full sightline above terrain ridges (e.g. near the Overlook plateau) by sampling every 0.1m
		seg := g.cam_pos - g.cam_target
		seg_len := math.sqrt(seg.x * seg.x + seg.y * seg.y + seg.z * seg.z)
		obstructed := false
		if seg_len > 0.2 {
			last_clear := g.cam_target + seg * (0.2 / seg_len)
			steps := max(int(math.ceil((seg_len - 0.2) / 0.1)), 1)
			for si in 0 ..= steps {
				d := min(0.2 + f32(si) * 0.1, seg_len)
				sample := g.cam_target + seg * (d / seg_len)
				if sample.y < terrain_height(sample.x, sample.z) + 0.18 {
					obstructed = true
					break
				}
				last_clear = sample
			}
			if obstructed {
				g.cam_pos = last_clear
			}
		}
		min_clearance: f32 = obstructed ? 0.18 : 0.22
		g.cam_pos.y = max(g.cam_pos.y, terrain_height(g.cam_pos.x, g.cam_pos.z) + min_clearance)
	} else {
		rate: f32 = (g.mode == .Title_Screen || g.mode == .Opening_Dilemma) ? 2.4 : 7.5
		s := clamp(dt * rate, 0, 1)
		g.cam_pos = lerp_vec3(g.cam_pos, target_pos, s)
		g.cam_target = lerp_vec3(g.cam_target, target_look, s)
	}
}

lerp_f32 :: proc(a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

lerp_vec3 :: proc(a, b: Vec3, t: f32) -> Vec3 {
	return a + (b - a) * t
}

smoothstep :: proc(edge0, edge1, x: f32) -> f32 {
	t := clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
}

lerp_angle :: proc(a, b, t: f32) -> f32 {
	if math.is_nan(a) || math.is_inf(a) || math.is_nan(b) || math.is_inf(b) {
		return 0.0
	}
	diff := math.remainder(b - a, math.TAU)
	return a + diff * t
}

handle_ui_click_zones :: proc(g: ^Game_State, audio: ^Audio_State, mx, my: f32) -> bool {
	if g == nil || g.ui_click_zone_count <= 0 {
		return false
	}
	// Check last-drawn (topmost) click zone first
	for i := g.ui_click_zone_count - 1; i >= 0; i -= 1 {
		z := g.ui_click_zones[i]
		if mx >= z.x && mx <= z.x + z.w && my >= z.y && my <= z.y + z.h {
			switch z.action {
			case .None:
				continue
			case .Key_Press:
				handle_key_down(g, audio, sdl.Scancode(z.param))
				return true
			case .Shop_Select:
				if g.mode == .Tea_Shop_Menu {
					g.shop_cursor = z.param
					handle_shop_key(g, audio, .RETURN)
					return true
				}
			case .Pause_Activate:
				if g.mode == .Pause_Menu {
					g.pause_cursor = clamp(z.param, 0, 7)
					key: sdl.Scancode = (g.pause_cursor >= 1 && g.pause_cursor <= 5) ? .D : .RETURN
					handle_pause_menu_key(g, audio, key)
					return true
				}
			}
		}
	}
	return false
}
