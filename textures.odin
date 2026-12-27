package tea_merchant

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:thread"
import sdl "vendor:sdl3"

MAT_TEX_SIZE   :: 1024
MAT_TEX_LAYERS :: 8
MAT_TEX_MIPS   :: 11

@(private)
MAT_TEX_PIXELS :: MAT_TEX_SIZE * MAT_TEX_SIZE
@(private)
MAT_TEX_MASK :: MAT_TEX_SIZE - 1
@(private)
TEX_LAT_SIZE :: 256
@(private)
TEX_LAT_MASK :: TEX_LAT_SIZE - 1

@(private)
Layer_Job :: struct {
	layer:      int,
	lat:        []f32,
	albedo_dst: [^]u8,
	normal_dst: [^]u8,
}

// Build paired seamless painterly 1024x1024 RGBA8 D2_ARRAY material textures
// (8 layers, 11 hardware-generated mip levels) plus an 8x anisotropic repeating sampler.
//
// Locked ABI with shaders/world.hlsl:
//   albedo_tex (R8G8B8A8_UNORM): R,G,B = painterly mineral albedo, A = cavity AO (0.64..1.0)
//   normal_tex (R8G8B8A8_UNORM): R,G = tangent-space normal XY in 0..1 (0.5,0.5 = +Z),
//                                B = perceptual roughness (0.16..0.95),
//                                A = structural relief height (0..1)
//
// Layer map:
//   0: Aged Qing lime plaster & fine woven linen/silk brushwork
//   1: Chinese fupicun axe-cut limestone cliff strata
//   2: Mid-Qing mountain cobblestone flagstones + mossy mortar
//   3: Oiled Chinese cedar timber & artisanal tea-counter planks
//   4: Scalloped Mid-Qing clay wa roof tiles (convex tong wa + concave ban wa)
//   5: Lush painterly meadow grass, tea leaves & moss ground + wildflowers
//   6: Woven split-bamboo & conical hat straw herringbone
//   7: Jingdezhen celadon ice-crackle porcelain, Yixing Zisha clay & patinated brass
build_material_texture_arrays :: proc(gpu: ^sdl.GPUDevice) -> (albedo_tex, normal_tex: ^sdl.GPUTexture, samp: ^sdl.GPUSampler) {
	if gpu == nil {
		return nil, nil, nil
	}

	layer_bytes := u32(MAT_TEX_PIXELS * 4)
	array_bytes := layer_bytes * MAT_TEX_LAYERS
	total_bytes := array_bytes * 2

	tex_info := sdl.GPUTextureCreateInfo{
		type                 = .D2_ARRAY,
		format               = .R8G8B8A8_UNORM,
		usage                = {.SAMPLER, .COLOR_TARGET}, // .COLOR_TARGET required for GenerateMipmapsForGPUTexture
		width                = MAT_TEX_SIZE,
		height               = MAT_TEX_SIZE,
		layer_count_or_depth = MAT_TEX_LAYERS,
		num_levels           = MAT_TEX_MIPS,
	}

	albedo_tex = sdl.CreateGPUTexture(gpu, tex_info)
	if albedo_tex == nil {
		fmt.eprintln("CreateGPUTexture(material_albedo_array) failed:", sdl.GetError())
		return nil, nil, nil
	}

	normal_tex = sdl.CreateGPUTexture(gpu, tex_info)
	if normal_tex == nil {
		fmt.eprintln("CreateGPUTexture(material_normal_array) failed:", sdl.GetError())
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	samp = sdl.CreateGPUSampler(gpu, {
		min_filter        = .LINEAR,
		mag_filter        = .LINEAR,
		mipmap_mode       = .LINEAR,
		address_mode_u    = .REPEAT,
		address_mode_v    = .REPEAT,
		address_mode_w    = .CLAMP_TO_EDGE,
		enable_anisotropy = true,
		max_anisotropy    = 8.0,
		max_lod           = 1000.0,
	})
	if samp == nil {
		fmt.eprintln("CreateGPUSampler(material_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	tbuf := sdl.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = total_bytes})
	if tbuf == nil {
		fmt.eprintln("CreateGPUTransferBuffer(material_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}
	defer sdl.ReleaseGPUTransferBuffer(gpu, tbuf)

	mapped := cast([^]u8)sdl.MapGPUTransferBuffer(gpu, tbuf, false)
	if mapped == nil {
		fmt.eprintln("MapGPUTransferBuffer(material_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	// Shared read-only 256x256 periodic noise lattice (heap-allocated, freed after upload).
	lat := make([]f32, TEX_LAT_SIZE * TEX_LAT_SIZE)
	defer delete(lat)
	init_tex_lattice(lat)

	jobs: [MAT_TEX_LAYERS]Layer_Job
	for layer in 0 ..< MAT_TEX_LAYERS {
		off := u32(layer) * layer_bytes
		jobs[layer] = Layer_Job{
			layer      = layer,
			lat        = lat,
			albedo_dst = mapped[off:],
			normal_dst = mapped[array_bytes + off:],
		}
	}

	// Generate all 8 independent 1024x1024 layers in parallel across CPU cores.
	cores := os.get_processor_core_count()
	worker_count := clamp(cores - 1, 0, MAT_TEX_LAYERS - 1)
	if worker_count > 0 {
		pool: thread.Pool
		thread.pool_init(&pool, context.allocator, worker_count)
		defer thread.pool_destroy(&pool)

		for layer in 0 ..< MAT_TEX_LAYERS {
			thread.pool_add_task(&pool, context.allocator, run_layer_job_task, &jobs[layer], layer)
		}
		thread.pool_start(&pool)
		thread.pool_finish(&pool)
	} else {
		for layer in 0 ..< MAT_TEX_LAYERS {
			run_layer_job(&jobs[layer])
		}
	}

	sdl.UnmapGPUTransferBuffer(gpu, tbuf)

	cmd := sdl.AcquireGPUCommandBuffer(gpu)
	if cmd == nil {
		fmt.eprintln("AcquireGPUCommandBuffer(material_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	cp := sdl.BeginGPUCopyPass(cmd)
	if cp == nil {
		fmt.eprintln("BeginGPUCopyPass(material_arrays) failed:", sdl.GetError())
		_ = sdl.CancelGPUCommandBuffer(cmd)
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	for layer in u32(0) ..< MAT_TEX_LAYERS {
		off := layer * layer_bytes
		sdl.UploadToGPUTexture(
			cp,
			{
				transfer_buffer = tbuf,
				offset          = off,
				pixels_per_row  = MAT_TEX_SIZE,
				rows_per_layer  = MAT_TEX_SIZE,
			},
			{
				texture   = albedo_tex,
				mip_level = 0,
				layer     = layer,
				w         = MAT_TEX_SIZE,
				h         = MAT_TEX_SIZE,
				d         = 1,
			},
			false,
		)
		sdl.UploadToGPUTexture(
			cp,
			{
				transfer_buffer = tbuf,
				offset          = array_bytes + off,
				pixels_per_row  = MAT_TEX_SIZE,
				rows_per_layer  = MAT_TEX_SIZE,
			},
			{
				texture   = normal_tex,
				mip_level = 0,
				layer     = layer,
				w         = MAT_TEX_SIZE,
				h         = MAT_TEX_SIZE,
				d         = 1,
			},
			false,
		)
	}
	sdl.EndGPUCopyPass(cp)

	// Must run after EndGPUCopyPass and before SubmitGPUCommandBuffer.
	sdl.GenerateMipmapsForGPUTexture(cmd, albedo_tex)
	sdl.GenerateMipmapsForGPUTexture(cmd, normal_tex)

	if !sdl.SubmitGPUCommandBuffer(cmd) {
		fmt.eprintln("SubmitGPUCommandBuffer(material_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, normal_tex)
		sdl.ReleaseGPUTexture(gpu, albedo_tex)
		return nil, nil, nil
	}

	return albedo_tex, normal_tex, samp
}

// Compatibility wrapper for callers using the legacy single-array signature.
build_material_texture_array :: proc(gpu: ^sdl.GPUDevice) -> (^sdl.GPUTexture, ^sdl.GPUSampler) {
	albedo_tex, normal_tex, samp := build_material_texture_arrays(gpu)
	if normal_tex != nil {
		sdl.ReleaseGPUTexture(gpu, normal_tex)
	}
	return albedo_tex, samp
}

@(private)
run_layer_job_task :: proc(task: thread.Task) {
	job := cast(^Layer_Job)task.data
	run_layer_job(job)
}

@(private)
run_layer_job :: proc(job: ^Layer_Job) {
	// Generate into fast cached heap RAM (never read back from write-combined mapped GPU memory).
	albedo_buf := make([]u8, MAT_TEX_PIXELS * 4)
	defer delete(albedo_buf)
	normal_buf := make([]u8, MAT_TEX_PIXELS * 4)
	defer delete(normal_buf)
	height_buf := make([]f32, MAT_TEX_PIXELS)
	defer delete(height_buf)

	generate_material_layer(job.layer, job.lat, albedo_buf, normal_buf, height_buf)

	layer_bytes := MAT_TEX_PIXELS * 4
	mem.copy(job.albedo_dst, raw_data(albedo_buf), layer_bytes)
	mem.copy(job.normal_dst, raw_data(normal_buf), layer_bytes)
}

// Exposed package-internally so tests/benchmarks can exercise all 8 layers without a GPU device.
@(private)
generate_material_layer :: proc(layer: int, lat: []f32, albedo, normal: []u8, height: []f32) {
	switch layer {
	case 0:
		gen_layer_plaster_cloth(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 14.0, 0.72)
	case 1:
		gen_layer_fupicun_rock(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 18.0, 1.05)
	case 2:
		gen_layer_flagstone_cobbles(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 16.0, 1.05)
	case 3:
		gen_layer_oiled_wood(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 10.5, 0.85)
	case 4:
		gen_layer_roof_tiles(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 20.0, 0.95)
	case 5:
		gen_layer_tea_foliage_moss(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 10.0, 0.85)
	case 6:
		gen_layer_woven_bamboo(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 14.0, 0.95)
	case 7:
		gen_layer_porcelain_yixing(lat, albedo, normal, height)
		finalize_normals_and_ao(albedo, normal, height, 6.5, 0.75)
	}
}

// ---------------------------------------------------------------------------
// Fast deterministic hashing, cached periodic noise & Sobel/AO helpers
// ---------------------------------------------------------------------------

@(private)
tex_hash_u32 :: #force_inline proc(x, y, seed: u32) -> u32 {
	h := x * 374761393 + y * 668265263 + seed * 1442695041
	h = (h ~ (h >> 13)) * 1274126177
	return h ~ (h >> 16)
}

@(private)
tex_hash01 :: #force_inline proc(x, y, seed: u32) -> f32 {
	return f32(tex_hash_u32(x, y, seed) & 0x00FFFFFF) * (1.0 / 16777216.0)
}

@(private)
tex_rng_u32 :: #force_inline proc(state: ^u32) -> u32 {
	x := state^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	state^ = x
	return x
}

@(private)
tex_rng01 :: #force_inline proc(state: ^u32) -> f32 {
	return f32(tex_rng_u32(state) & 0x00FFFFFF) * (1.0 / 16777216.0)
}

@(private)
tex_clamp01 :: #force_inline proc(v: f32) -> f32 {
	if v < 0.0 { return 0.0 }
	if v > 1.0 { return 1.0 }
	return v
}

@(private)
tex_clamp_range :: #force_inline proc(v, lo, hi: f32) -> f32 {
	if v < lo { return lo }
	if v > hi { return hi }
	return v
}

@(private)
tex_lerp :: #force_inline proc(a, b, t: f32) -> f32 {
	return a + (b - a) * t
}

@(private)
tex_smoothstep :: #force_inline proc(e0, e1, x: f32) -> f32 {
	t := tex_clamp01((x - e0) / max(e1 - e0, 1e-6))
	return t * t * (3.0 - 2.0 * t)
}

@(private)
mat_byte :: #force_inline proc(v: f32) -> u8 {
	return u8(tex_clamp01(v) * 255.0 + 0.5)
}

// C1-continuous soft highlight shoulder compression: preserves upper-end pigment relief without clipping to 1.0
@(private)
tex_soft_clip :: #force_inline proc(v: f32) -> f32 {
	if v <= 0.0 { return 0.0 }
	k :: f32(0.84)
	h :: f32(0.155)
	if v <= k { return v }
	e := v - k
	return k + (h * e) / (e + h)
}

@(private)
init_tex_lattice :: proc(lat: []f32) {
	for y in 0 ..< TEX_LAT_SIZE {
		row := y * TEX_LAT_SIZE
		for x in 0 ..< TEX_LAT_SIZE {
			lat[row + x] = tex_hash01(u32(x), u32(y), 7919)
		}
	}
}

// Fast tileable periodic value noise backed by a 256x256 precomputed lattice.
// Requires power-of-two periods <= 256; handles arbitrary positive or negative coordinates seamlessly.
@(private)
fast_noise :: #force_inline proc(lat: []f32, x, y: f32, px, py, seed: u32) -> f32 {
	ix := int(x)
	iy := int(y)
	if f32(ix) > x { ix -= 1 }
	if f32(iy) > y { iy -= 1 }

	fx := x - f32(ix)
	fy := y - f32(iy)
	sx := fx * fx * (3.0 - 2.0 * fx)
	sy := fy * fy * (3.0 - 2.0 * fy)

	ox := int((seed * 73 + (seed >> 4) * 31) & TEX_LAT_MASK)
	oy := int((seed * 151 + (seed >> 3) * 59) & TEX_LAT_MASK)
	mx := int(px) - 1
	my := int(py) - 1

	x0 := ((ix & mx) + ox) & TEX_LAT_MASK
	x1 := (((ix + 1) & mx) + ox) & TEX_LAT_MASK
	y0 := (((iy & my) + oy) & TEX_LAT_MASK) * TEX_LAT_SIZE
	y1 := ((((iy + 1) & my) + oy) & TEX_LAT_MASK) * TEX_LAT_SIZE

	n00 := lat[y0 + x0]
	n10 := lat[y0 + x1]
	n01 := lat[y1 + x0]
	n11 := lat[y1 + x1]

	nx0 := n00 + (n10 - n00) * sx
	nx1 := n01 + (n11 - n01) * sx
	return nx0 + (nx1 - nx0) * sy
}

// Write one texel across the synchronized albedo, roughness, structural AO, and height buffers.
@(private)
put_texel :: #force_inline proc(albedo, normal: []u8, height: []f32, idx_px: int, r, g, b, struct_ao, rough, h: f32) {
	j := idx_px * 4
	albedo[j + 0] = mat_byte(tex_soft_clip(r))
	albedo[j + 1] = mat_byte(tex_soft_clip(g))
	albedo[j + 2] = mat_byte(tex_soft_clip(b))
	albedo[j + 3] = mat_byte(tex_clamp_range(struct_ao, 0.64, 1.0))
	normal[j + 2] = mat_byte(tex_clamp_range(rough, 0.16, 0.95))
	height[idx_px] = tex_clamp01(h)
}

@(private)
blend_albedo_only :: #force_inline proc(albedo: []u8, x, y: int, r, g, b, a: f32) {
	wx := x & MAT_TEX_MASK
	wy := y & MAT_TEX_MASK
	j := (wy * MAT_TEX_SIZE + wx) * 4
	inv := 1.0 - a
	or := f32(albedo[j + 0]) * (1.0 / 255.0)
	og := f32(albedo[j + 1]) * (1.0 / 255.0)
	ob := f32(albedo[j + 2]) * (1.0 / 255.0)
	albedo[j + 0] = mat_byte(tex_soft_clip(or * inv + r * a))
	albedo[j + 1] = mat_byte(tex_soft_clip(og * inv + g * a))
	albedo[j + 2] = mat_byte(tex_soft_clip(ob * inv + b * a))
}

// Stamp a seamless wrapped painterly brushstroke depositing albedo, optional height relief, roughness, and AO.
@(private)
stamp_painterly_stroke :: proc(
	albedo, normal: []u8,
	height: []f32,
	cx, cy, length, half_w, angle: f32,
	sr, sg, sb, base_a, curve, bristle_seed: f32,
	h_target, h_blend, rough_target, rough_blend, ao_target, ao_blend: f32,
) {
	ca := math.cos(angle)
	sa := math.sin(angle)
	px := -sa
	py := ca
	steps := max(4, int(length * 0.92))
	inv_s := 1.0 / f32(steps)
	b_seed := u32(int(bristle_seed))

	for i in 0 ..= steps {
		t := f32(i) * inv_s // 0..1
		along := (t - 0.5) * length
		dt := t - 0.5
		bend := dt * dt * curve * length

		// Smooth loaded-belly calligraphic taper (fast polynomial, zero pow/sin in inner loop)
		bell := 4.0 * t * (1.0 - t)
		if bell <= 0.01 { continue }
		taper := math.sqrt(bell) * (1.0 - t * 0.30)
		hw := half_w * taper
		if hw < 0.45 { continue }

		i_hw := max(1, int(hw + 0.5))
		fade_len := (1.0 - t * 0.38) * base_a * (0.55 + 0.45 * bell)
		sx := cx + ca * along + px * bend
		sy := cy + sa * along + py * bend
		inv_hw := 1.0 / (hw + 0.65)

		for w in -i_hw ..= i_hw {
			wf := f32(w)
			// Coherent along-stroke bristle split
			bristle := tex_hash01(u32(int(wf * 1.6 + 64.0)), b_seed, 271)
			if bristle < (0.10 + t * 0.20) {
				continue
			}
			norm_w := math.abs(wf) * inv_hw
			if norm_w >= 1.0 { continue }
			edge := 1.0 - norm_w * norm_w
			a := fade_len * edge

			wx := int(math.floor(sx + px * wf)) & MAT_TEX_MASK
			wy := int(math.floor(sy + py * wf)) & MAT_TEX_MASK
			idx_px := wy * MAT_TEX_SIZE + wx
			j := idx_px * 4

			inv_a := 1.0 - a
			or := f32(albedo[j + 0]) * (1.0 / 255.0)
			og := f32(albedo[j + 1]) * (1.0 / 255.0)
			ob := f32(albedo[j + 2]) * (1.0 / 255.0)
			albedo[j + 0] = mat_byte(tex_soft_clip(or * inv_a + sr * a))
			albedo[j + 1] = mat_byte(tex_soft_clip(og * inv_a + sg * a))
			albedo[j + 2] = mat_byte(tex_soft_clip(ob * inv_a + sb * a))

			if h_blend > 0.001 {
				// Smooth center-spine elevation profile across the stroke width
				ha := min(1.0, edge * h_blend * (0.65 + 0.35 * bell))
				height[idx_px] = tex_clamp01(tex_lerp(height[idx_px], h_target, ha))
			}
			if rough_blend > 0.001 {
				ra := min(1.0, edge * rough_blend)
				old_r := f32(normal[j + 2]) * (1.0 / 255.0)
				normal[j + 2] = mat_byte(tex_clamp_range(tex_lerp(old_r, rough_target, ra), 0.16, 0.95))
			}
			if ao_blend > 0.001 {
				aa := min(1.0, edge * ao_blend)
				old_ao := f32(albedo[j + 3]) * (1.0 / 255.0)
				albedo[j + 3] = mat_byte(tex_clamp_range(tex_lerp(old_ao, ao_target, aa), 0.64, 1.0))
			}
		}
	}
}

// Compute wrapped 3x3 Sobel tangent-space normals + multi-radius cavity AO from true structural height.
@(private)
finalize_normals_and_ao :: proc(
	albedo:      []u8,
	normal:      []u8,
	height:      []f32,
	normal_gain: f32,
	cavity_gain: f32,
) {
	S :: MAT_TEX_SIZE
	M :: MAT_TEX_MASK

	for y in 0 ..< S {
		ym := ((y - 1) & M) * S
		yc := y * S
		yp := ((y + 1) & M) * S
		ym4 := ((y - 4) & M) * S
		yp4 := ((y + 4) & M) * S

		for x in 0 ..< S {
			xm := (x - 1) & M
			xp := (x + 1) & M
			xm4 := (x - 4) & M
			xp4 := (x + 4) & M

			h_tl := height[ym + xm]
			h_tc := height[ym + x]
			h_tr := height[ym + xp]
			h_ml := height[yc + xm]
			h_mc := height[yc + x]
			h_mr := height[yc + xp]
			h_bl := height[yp + xm]
			h_bc := height[yp + x]
			h_br := height[yp + xp]

			dh_dx := ((h_tr + 2.0 * h_mr + h_br) - (h_tl + 2.0 * h_ml + h_bl)) * 0.125
			dh_dy := ((h_bl + 2.0 * h_bc + h_br) - (h_tl + 2.0 * h_tc + h_tr)) * 0.125

			nx := -dh_dx * normal_gain
			ny := -dh_dy * normal_gain
			inv_len := 1.0 / math.sqrt(nx * nx + ny * ny + 1.0)

			j := (yc + x) * 4
			normal[j + 0] = mat_byte(0.5 + 0.5 * nx * inv_len)
			normal[j + 1] = mat_byte(0.5 + 0.5 * ny * inv_len)
			// normal[j + 2] already stores calibrated perceptual roughness (0.16..0.95)
			normal[j + 3] = mat_byte(h_mc)

			avg1 := (h_tl + h_tc + h_tr + h_ml + h_mr + h_bl + h_bc + h_br) * 0.125
			avg4 := (height[yc + xm4] + height[yc + xp4] + height[ym4 + x] + height[yp4 + x]) * 0.25
			conc := max(0.0, avg1 - h_mc) * 1.35 + max(0.0, avg4 - h_mc) * 1.15
			base_ao := f32(albedo[j + 3]) * (1.0 / 255.0)
			albedo[j + 3] = mat_byte(tex_clamp_range(base_ao - conc * cavity_gain, 0.64, 1.0))
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 0: Aged Qing lime plaster & fine woven linen/silk brushwork
// ---------------------------------------------------------------------------
@(private)
gen_layer_plaster_cloth :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	TAU :: f32(math.TAU)

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Broad hand-troweled limewash undulations + Xuan-paper mineral wash
			n0 := fast_noise(lat, u * 2.0, v * 2.0, 2, 2, 97)
			n1 := fast_noise(lat, u * 4.0 + n0 * 0.38, v * 4.0 - n0 * 0.28, 4, 4, 101)
			n2 := fast_noise(lat, u * 8.0 + n1 * 0.45, v * 16.0 - n1 * 0.35, 8, 16, 103)
			drag := fast_noise(lat, u * 8.0 + n0 * 0.5, v * 64.0 + n1 * 0.4, 8, 64, 109)
			fine := fast_noise(lat, u * 128.0, v * 128.0, 128, 128, 111)
			grain := tex_hash01(u32(x), u32(y), 113) - 0.5

			// Hand-loomed Qing linen/silk warp-weft crosshatch (96 threads/repeat, softly warped)
			w_u := fast_noise(lat, u * 16.0, v * 16.0, 16, 16, 117) - 0.5
			w_v := fast_noise(lat, u * 16.0, v * 8.0, 16, 8, 119) - 0.5
			a := (u * 96.0 + w_u * 0.34) * TAU
			b := (v * 96.0 + w_v * 0.30) * TAU
			ax := math.cos(a)
			by := math.cos(b)
			over := 0.5 + 0.5 * math.cos(a * 0.5) * math.cos(b * 0.5)
			fiber := tex_lerp(ax, by, over) // -1..+1 true over-under thread profile
			coverage := 0.5 + 0.5 * fiber

			// Soft plaster trowel ridges
			ridge := 1.0 - math.abs(drag * 2.0 - 1.0)
			ridge = ridge * ridge * ridge
			stain := tex_smoothstep(0.54, 0.86, n0 * 0.55 + n1 * 0.45)

			// Luminous warm ivory-lime plaster & neutral silk base (high-value so dyed robes stay pure)
			lum := 0.83 + (n0 - 0.5) * 0.11 + (n1 - 0.5) * 0.10 + (n2 - 0.5) * 0.065 + (drag - 0.5) * 0.045
			lum += fiber * 0.032 + (fine - 0.5) * 0.025 + grain * 0.018

			warm := (n1 - 0.5) * 0.042 + stain * 0.030
			dark_fleck := tex_smoothstep(0.478, 0.500, grain)
			light_fleck := tex_smoothstep(0.480, 0.500, -grain)
			speck := -0.048 * dark_fleck + 0.020 * light_fleck

			r := lum + warm + 0.018 - stain * 0.035 + speck
			g := lum + warm * 0.45 + 0.005 - stain * 0.048 + speck
			b_col := lum - warm * 0.75 - 0.024 - stain * 0.058 + speck

			// Structural relief height: smooth trowel billows + ridge sweeps + crisp linen weave
			h := 0.48 + (n0 - 0.5) * 0.24 + (n1 - 0.5) * 0.16 + (n2 - 0.5) * 0.08 + ridge * 0.085 + fiber * 0.055 + (fine - 0.5) * 0.028
			rough := 0.83 + (n2 - 0.5) * 0.07 + (fine - 0.5) * 0.04 - coverage * 0.055
			s_ao := 0.91 + coverage * 0.08

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Hand-swept lime-trowel dry-brush strokes
	rng: u32 = 0x1A2B3C4D
	for i in 0 ..< 540 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 48.0 + tex_rng01(&rng) * 84.0
		hw := 3.6 + tex_rng01(&rng) * 7.5
		angle := (tex_rng01(&rng) - 0.5) * 0.44 + ((i % 5 == 0) ? 1.57 : 0.0)
		curve := (tex_rng01(&rng) - 0.5) * 0.12
		if tex_rng01(&rng) < 0.52 {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.91, 0.88, 0.81, 0.13, curve, f32(i), 0.66, 0.14, 0.80, 0.12, 0.98, 0.08)
		} else {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.64, 0.61, 0.55, 0.11, curve, f32(i), 0.38, 0.12, 0.87, 0.12, 0.88, 0.10)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 1: Chinese fupicun axe-cut limestone cliff strata
// ---------------------------------------------------------------------------
@(private)
gen_layer_fupicun_rock :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Integer-sheared periodic axes (100% seamless across both tile seams)
			a := 3.0 * u - 2.0 * v
			b := 2.0 * u + 3.0 * v

			macro := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 197)
			warp := fast_noise(lat, u * 8.0 + macro * 0.35, v * 8.0 - macro * 0.30, 8, 8, 199) - 0.5
			chip := fast_noise(lat, a * 4.0 + warp * 0.42, b * 8.0 - warp * 0.36, 4, 8, 201)
			dry := fast_noise(lat, a * 16.0, b * 64.0, 16, 64, 207)
			chisel := fast_noise(lat, a * 32.0 + warp * 0.65, b * 16.0, 32, 16, 211)
			grit := fast_noise(lat, u * 128.0, v * 128.0, 128, 128, 217)
			micro := tex_hash01(u32(x), u32(y), 223) - 0.5

			// Chiseled angular fupicun axe-cut cleavage planes (restrained warp -> crisp rock facets, never wavy contours)
			// Piece-wise angular ridge warp breaks parallel strata into interlocking fractured limestone slabs
			facet_step := math.abs(chip * 2.0 - 1.0)
			q := b * 3.0 + warp * 0.72 + (facet_step - 0.5) * 0.48
			t := q - math.floor(q)
			lip := tex_smoothstep(0.012, 0.085, t)
			face := lip * (1.0 - tex_smoothstep(0.14, 0.96, t))
			split := 1.0 - tex_smoothstep(0.008, 0.088, min(t, 1.0 - t))
			breakup := tex_smoothstep(0.16, 0.74, chip)
			crack := split * (0.35 + 0.65 * breakup)

			// Secondary diagonal cross-cleavage facets create chiseled blocky limestone ledges
			q2 := a * 3.0 - warp * 0.58 + (macro - 0.5) * 0.62
			t2 := q2 - math.floor(q2)
			face2 := tex_smoothstep(0.018, 0.13, t2) * (1.0 - tex_smoothstep(0.20, 0.95, t2))
			cross_crack := (1.0 - tex_smoothstep(0.006, 0.068, min(t2, 1.0 - t2))) * tex_smoothstep(0.24, 0.72, chisel)

			// Fine stepped chisel facets along axe-cut rock faces
			q3 := b * 6.0 + a * 2.0 + (chisel - 0.5) * 0.55
			t3 := q3 - math.floor(q3)
			sub_facet := tex_smoothstep(0.04, 0.22, t3) * (1.0 - tex_smoothstep(0.26, 0.96, t3))

			stroke := tex_smoothstep(0.36, 0.78, dry)
			pocket := fast_noise(lat, u * 16.0 + macro * 0.4, v * 16.0 - macro * 0.4, 16, 16, 229)
			moss := tex_smoothstep(0.52, 0.82, pocket) * tex_clamp01(crack * 0.95 + cross_crack * 0.75 + 0.24 * (1.0 - face))
			azurite := tex_smoothstep(0.36, 0.80, macro) * tex_clamp01(crack + cross_crack * 0.70)

			// True structural rock height: angular chiseled cleavage faces, cross-facets, carved fracture crevices
			h := 0.34 + 0.30 * face + 0.15 * face2 + 0.09 * sub_facet + 0.13 * (macro - 0.5) + 0.07 * (chip - 0.5) + 0.045 * (chisel - 0.5)
			h = h - 0.26 * crack - 0.16 * cross_crack + 0.03 * (dry - 0.5) + 0.02 * (grit - 0.5) + 0.04 * moss

			// Song-dynasty mineral pigment wash: slate-azurite crevices, malachite-limestone body, warm ochre crests
			k := tex_clamp01(0.22 + 0.36 * face + 0.16 * face2 + 0.10 * sub_facet + 0.14 * macro + 0.09 * stroke - 0.32 * crack - 0.18 * cross_crack)
			crev_r, crev_g, crev_b := f32(0.28), f32(0.35), f32(0.45)
			mid_r, mid_g, mid_b    := f32(0.64), f32(0.73), f32(0.69)
			hi_r, hi_g, hi_b       := f32(0.90), f32(0.83), f32(0.66)

			r, g, b_col: f32
			if k < 0.55 {
				u_k := k * (1.0 / 0.55)
				r = tex_lerp(crev_r, mid_r, u_k)
				g = tex_lerp(crev_g, mid_g, u_k)
				b_col = tex_lerp(crev_b, mid_b, u_k)
			} else {
				u_k := (k - 0.55) * (1.0 / 0.45)
				r = tex_lerp(mid_r, hi_r, u_k)
				g = tex_lerp(mid_g, hi_g, u_k)
				b_col = tex_lerp(mid_b, hi_b, u_k)
			}

			// Azurite mineral fissures & damp malachite moss pockets
			r = tex_lerp(r, 0.21, azurite * 0.62)
			g = tex_lerp(g, 0.34, azurite * 0.62)
			b_col = tex_lerp(b_col, 0.46, azurite * 0.62)

			r = tex_lerp(r, 0.36, moss * 0.72)
			g = tex_lerp(g, 0.54, moss * 0.72)
			b_col = tex_lerp(b_col, 0.30, moss * 0.72)

			d := micro * 0.028
			rough := 0.79 - 0.06 * face + 0.08 * crack + 0.11 * moss + (grit - 0.5) * 0.05
			s_ao := 0.98 - 0.30 * crack - 0.16 * cross_crack - 0.08 * moss

			put_texel(albedo, normal, height, row + x, r + d, g + d, b_col + d, s_ao, rough, h)
		}
	}

	// Directional fupicun axe-cut dry-brush strokes sculpting both pigment and shallow chisel relief
	rng: u32 = 0x51A7C32F
	for i in 0 ..< 920 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		stroke_len := 32.0 + tex_rng01(&rng) * 76.0
		stroke_hw := 3.2 + tex_rng01(&rng) * 8.5
		kind := tex_rng01(&rng)

		angle: f32
		if (i % 7) == 0 {
			angle = 0.32 + tex_rng01(&rng) * 0.46
		} else {
			angle = -1.04 + tex_rng01(&rng) * 0.78
		}
		curve := (tex_rng01(&rng) - 0.5) * 0.18

		if kind < 0.34 {
			// Deep azurite-sumi carved axe shadow
			stamp_painterly_stroke(albedo, normal, height, cx, cy, stroke_len, stroke_hw, angle, 0.20, 0.26, 0.35, 0.36, curve, f32(i), 0.24, 0.20, 0.86, 0.18, 0.72, 0.22)
		} else if kind < 0.58 {
			// Malachite mineral flat wash
			stamp_painterly_stroke(albedo, normal, height, cx, cy, stroke_len, stroke_hw, angle, 0.52, 0.69, 0.60, 0.25, curve, f32(i), 0.58, 0.12, 0.80, 0.10, 0.95, 0.08)
		} else if kind < 0.78 {
			// Cool slate-azurite glaze
			stamp_painterly_stroke(albedo, normal, height, cx, cy, stroke_len, stroke_hw, angle, 0.44, 0.55, 0.66, 0.22, curve, f32(i), 0.48, 0.10, 0.78, 0.10, 0.92, 0.08)
		} else {
			// Dry-brush warm ochre limestone crest
			stamp_painterly_stroke(albedo, normal, height, cx, cy, stroke_len, stroke_hw, angle, 0.90, 0.80, 0.60, 0.30, curve, f32(i), 0.80, 0.18, 0.74, 0.14, 1.00, 0.12)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 2: Mid-Qing mountain cobblestone flagstones (exact Voronoi bisectors)
// ---------------------------------------------------------------------------
@(private)
gen_layer_flagstone_cobbles :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	GX :: 8
	GY :: 10
	COUNT :: GX * GY

	// Precompute staggered hand-laid Qing flagstone Voronoi seeds bounded within [0.16, 0.84]
	// so 3x3 exact perpendicular bisector evaluation is mathematically exact and fast.
	seed_x: [COUNT]f32
	seed_y: [COUNT]f32
	stone_lum: [COUNT]f32
	stone_warm: [COUNT]f32
	stone_elev: [COUNT]f32
	stone_type: [COUNT]f32

	for gy in 0 ..< GY {
		for gx in 0 ..< GX {
			id := gy * GX + gx
			// Subtle staggered masonry cadence while staying strictly inside [0.16, 0.84]
			jx := ((gy & 1) == 0) ? (0.17 + tex_hash01(u32(gx), u32(gy), 301) * 0.42) : (0.41 + tex_hash01(u32(gx), u32(gy), 301) * 0.42)
			jy := 0.18 + tex_hash01(u32(gx), u32(gy), 307) * 0.64
			seed_x[id] = f32(gx) + jx
			seed_y[id] = f32(gy) + jy
			stone_lum[id] = 0.56 + tex_hash01(u32(gx), u32(gy), 311) * 0.20
			stone_warm[id] = (tex_hash01(u32(gx), u32(gy), 313) - 0.5) * 0.12
			stone_elev[id] = (tex_hash01(u32(gx), u32(gy), 317) - 0.5) * 0.14
			stone_type[id] = tex_hash01(u32(gx), u32(gy), 319)
		}
	}

	pts_x: [9]f32
	pts_y: [9]f32
	pts_d2: [9]f32
	pts_id: [9]int

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Organic hand-quarried stone warp (subtle enough to preserve crisp slab silhouettes)
			macro := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 323)
			w_med_x := fast_noise(lat, u * 16.0, v * 16.0, 16, 16, 331) - 0.5
			w_med_y := fast_noise(lat, u * 16.0, v * 16.0, 16, 16, 337) - 0.5
			chip_n := fast_noise(lat, u * 64.0, v * 64.0, 64, 64, 343) - 0.5

			fx := u * f32(GX) + w_med_x * 0.14 + chip_n * 0.032
			fy := v * f32(GY) + w_med_y * 0.14 + chip_n * 0.032
			cgx := int(math.floor(fx))
			cgy := int(math.floor(fy))

			dmin := f32(1e9)
			best_k := 0
			k := 0
			for oy in -1 ..= 1 {
				ny_raw := cgy + oy
				ny := ((ny_raw % GY) + GY) % GY
				y_wrap := f32(ny_raw - ny)
				row_off := ny * GX
				for ox in -1 ..= 1 {
					nx_raw := cgx + ox
					nx := ((nx_raw % GX) + GX) % GX
					x_wrap := f32(nx_raw - nx)
					id := row_off + nx
					dx := (seed_x[id] + x_wrap) - fx
					dy := (seed_y[id] + y_wrap) - fy
					d2 := dx * dx + dy * dy
					pts_x[k] = dx
					pts_y[k] = dy
					pts_d2[k] = d2
					pts_id[k] = id
					if d2 < dmin {
						dmin = d2
						best_k = k
					}
					k += 1
				}
			}

			// Exact perpendicular distance to nearest Voronoi bisector (uniform mortar width everywhere!)
			qx := pts_x[best_k]
			qy := pts_y[best_k]
			edge := f32(1e9)
			for i in 0 ..< 9 {
				if i == best_k { continue }
				vx := pts_x[i] - qx
				vy := pts_y[i] - qy
				vlen_sq := vx * vx + vy * vy
				if vlen_sq < 1e-8 { continue }
				num := pts_d2[i] - dmin
				// Quick squared early-reject before sqrt
				if edge < 1e8 && (num * num) >= (4.0 * edge * edge * vlen_sq) {
					continue
				}
				d_bis := num / (2.0 * math.sqrt(vlen_sq))
				if d_bis < edge {
					edge = d_bis
				}
			}

			best_id := pts_id[best_k]
			moss_n := fast_noise(lat, u * 16.0 + macro * 0.45, v * 16.0 - macro * 0.45, 16, 16, 347)
			stone_n := fast_noise(lat, u * 32.0, v * 32.0, 32, 32, 349)
			fine_n := fast_noise(lat, u * 128.0, v * 128.0, 128, 128, 351)
			grain := tex_hash01(u32(x), u32(y), 353) - 0.5

			// Crisp recessed mortar trench + chamfered flagstone shoulder
			e_chipped := edge + chip_n * 0.024
			slab_mask := tex_smoothstep(0.036, 0.072, e_chipped)
			bevel := tex_smoothstep(0.044, 0.165, e_chipped)
			dome := tex_clamp01(1.0 - dmin * 0.55)

			// Varied Qing weathered sandstone, neutral river limestone & cool blue-slate slabs
			strata_n := fast_noise(lat, u * 8.0 + f32(best_id & 7) * 0.31, v * 32.0 + macro * 0.6, 8, 32, 359)
			mineral_mod := 1.0 + (macro - 0.5) * 0.16 + (stone_n - 0.5) * 0.16 + (strata_n - 0.5) * 0.12 + (fine_n - 0.5) * 0.08 + grain * 0.045
			lip := tex_smoothstep(0.055, 0.135, e_chipped) * (1.0 - tex_smoothstep(0.145, 0.24, e_chipped))

			stype := stone_type[best_id]
			cool_w := 1.0 - tex_smoothstep(0.08, 0.42, stype)
			warm_w := tex_smoothstep(0.62, 0.94, stype)
			lum_scale := stone_lum[best_id] * (1.0 / 0.66)

			// Coherent geological palette: muted Sichuan blue-slate <-> neutral river stone <-> warm sandstone
			base_r := tex_lerp(0.66, 0.58, cool_w)
			base_g := tex_lerp(0.66, 0.62, cool_w)
			base_b := tex_lerp(0.63, 0.65, cool_w)
			base_r = tex_lerp(base_r, 0.76, warm_w)
			base_g = tex_lerp(base_g, 0.68, warm_w)
			base_b = tex_lerp(base_b, 0.56, warm_w)

			wt := stone_warm[best_id] + (strata_n - 0.5) * 0.045
			sr := (base_r + wt * 0.65) * lum_scale * mineral_mod + lip * 0.048
			sg := (base_g + wt * 0.22) * lum_scale * mineral_mod + lip * 0.044
			sb := (base_b - wt * 0.55) * lum_scale * mineral_mod + lip * 0.036

			// Foot-traffic softly burnished stone crowns
			wear := tex_smoothstep(0.28, 0.84, macro * 0.65 + strata_n * 0.35)
			burnish := tex_smoothstep(0.56, 0.96, bevel) * dome * wear
			sr = tex_lerp(sr, 0.78, burnish * 0.22)
			sg = tex_lerp(sg, 0.76, burnish * 0.22)
			sb = tex_lerp(sb, 0.70, burnish * 0.22)

			// Natural earthy damp dark moss-charcoal mortar joints (muted olive-charcoal, NEVER neon green!)
			sed_mix := tex_clamp01(macro * 0.55 + stone_n * 0.45)
			mr := tex_lerp(0.21, 0.29, sed_mix)
			mg := tex_lerp(0.22, 0.295, sed_mix)
			mb := tex_lerp(0.19, 0.25, sed_mix)

			// Restrained sheltered olive-charcoal moss strictly in occasional damp joint pockets
			moss_amt := tex_smoothstep(0.54, 0.86, moss_n + (fine_n - 0.5) * 0.14)
			mr = tex_lerp(mr, 0.27, moss_amt * 0.55) + (fine_n - 0.5) * 0.04 + grain * 0.022
			mg = tex_lerp(mg, 0.31, moss_amt * 0.55) + (fine_n - 0.5) * 0.04 + grain * 0.022
			mb = tex_lerp(mb, 0.21, moss_amt * 0.55) + (fine_n - 0.5) * 0.03 + grain * 0.016

			r := tex_lerp(mr, sr, slab_mask)
			g := tex_lerp(mg, sg, slab_mask)
			b_col := tex_lerp(mb, sb, slab_mask)

			// Subtle damp patina creeping softly onto lower chamfer edges (muted olive-charcoal)
			creep := (1.0 - tex_smoothstep(0.08, 0.20, e_chipped)) * tex_smoothstep(0.58, 0.86, moss_n) * slab_mask
			r = tex_lerp(r, 0.26, creep * 0.36)
			g = tex_lerp(g, 0.30, creep * 0.36)
			b_col = tex_lerp(b_col, 0.21, creep * 0.36)

			// Structural relief height: deep mortar (0.10..0.22), proud chamfered stone slabs (0.64..0.92)
			mortar_h := 0.10 + 0.05 * fine_n + 0.08 * moss_amt
			stone_h := 0.72 + stone_elev[best_id] + 0.07 * dome + (stone_n - 0.5) * 0.055 + (fine_n - 0.5) * 0.032 + 0.02 * lip
			h := tex_lerp(mortar_h, stone_h, bevel)
			h = tex_lerp(h, h + 0.02, creep)

			// Perceptual roughness: ~0.60..0.74 traffic-burnished stone, ~0.86 damp mortar & moss
			stone_rough := 0.74 - 0.14 * burnish - 0.03 * dome + (stone_n - 0.5) * 0.07 + (fine_n - 0.5) * 0.04
			mortar_rough := 0.88 - 0.05 * moss_amt + (fine_n - 0.5) * 0.05
			rough := tex_lerp(mortar_rough, stone_rough, slab_mask)
			rough = tex_lerp(rough, 0.85, creep * 0.65)

			s_ao := tex_lerp(0.67, 0.99, bevel) - creep * 0.07

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Sparse hand-hewn quarry chisel marks across flagstones
	rng: u32 = 0x33771199
	for i in 0 ..< 520 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		angle := tex_rng01(&rng) * math.PI
		length := 18.0 + tex_rng01(&rng) * 34.0
		hw := 2.0 + tex_rng01(&rng) * 4.2
		if tex_rng01(&rng) < 0.55 {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.30, 0.32, 0.35, 0.16, 0.06, f32(i), 0.55, 0.08, 0.78, 0.08, 0.88, 0.08)
		} else {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.84, 0.81, 0.74, 0.13, 0.06, f32(i), 0.84, 0.08, 0.68, 0.08, 1.00, 0.06)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 3: Oiled Chinese cedar timber & artisanal tea-counter planks
// ---------------------------------------------------------------------------
@(private)
gen_layer_oiled_wood :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	TAU :: f32(math.TAU)
	PLANKS :: 12 // Refined fine joinery counter planks (~85px/plank -> crisp, never oversized!)

	plank_seed: [PLANKS]f32
	plank_tone: [PLANKS]f32
	plank_warm: [PLANKS]f32
	plank_elev: [PLANKS]f32
	plank_freq: [PLANKS]f32
	joint_u: [PLANKS]f32
	knot_u: [PLANKS]f32
	knot_t: [PLANKS]f32
	knot_r: [PLANKS]f32
	has_knot: [PLANKS]bool

	for p in 0 ..< PLANKS {
		up := u32(p)
		plank_seed[p] = tex_hash01(up, 1, 401)
		// Rich aged walnut-cedar plank tone variation (deep hand-rubbed patina, no bright orange stripes)
		plank_tone[p] = 0.70 + tex_hash01(up, 2, 403) * 0.14
		plank_warm[p] = (tex_hash01(up, 3, 405) - 0.5) * 0.036
		plank_elev[p] = (tex_hash01(up, 4, 407) - 0.5) * 0.04
		plank_freq[p] = 14.0 + tex_hash01(up, 5, 409) * 7.0
		// Well-staggered horizontal butt joints
		joint_u[p] = math.mod(f32(p) * 0.37 + 0.11 + tex_hash01(up, 6, 411) * 0.12, 1.0)
		// Subtle refined cedar knots on selected planks
		has_knot[p] = (p % 3 == 1)
		knot_u[p] = math.mod(joint_u[p] + 0.34 + tex_hash01(up, 7, 419) * 0.30, 1.0)
		knot_t[p] = 0.28 + tex_hash01(up, 8, 421) * 0.44
		knot_r[p] = 0.018 + tex_hash01(up, 9, 431) * 0.014
	}

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S

		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Crisp straight hand-planed joinery (only sub-texel organic micro-drift, zero wavy wobble!)
			micro_drift := (fast_noise(lat, u * 8.0, v * 8.0, 8, 8, 457) - 0.5) * 0.00055
			py_all := (v + micro_drift) * f32(PLANKS)
			p_raw := int(math.floor(py_all))
			plank := ((p_raw % PLANKS) + PLANKS) % PLANKS
			t := py_all - f32(p_raw) // 0..1 across plank width
			tv := t - 0.5

			// Fine crisp beveled plank seam
			edge_t := min(t, 1.0 - t)
			seam_groove := 1.0 - tex_smoothstep(0.008, 0.026, edge_t)
			bevel_slope := 1.0 - tex_smoothstep(0.014, 0.062, edge_t)
			bevel_hi := tex_smoothstep(0.032, 0.056, edge_t) * (1.0 - tex_smoothstep(0.058, 0.095, edge_t))

			// Subtle staggered butt joint + flanking recessed hardwood pegs
			du_j := u - joint_u[plank]
			if du_j > 0.5 { du_j -= 1.0 }
			if du_j < -0.5 { du_j += 1.0 }
			abs_du_j := math.abs(du_j)
			butt_groove := 1.0 - tex_smoothstep(0.0009, 0.0026, abs_du_j)
			butt_bevel := 1.0 - tex_smoothstep(0.0015, 0.0055, abs_du_j)

			// Twin recessed hardwood pegs beside each butt joint (in isotropic texel units)
			peg_mask := f32(0.0)
			peg_rim := f32(0.0)
			if abs_du_j < 0.045 {
				px_off := math.abs(abs_du_j - 0.017) * f32(S)
				py_off1 := (t - 0.26) * (f32(S) / f32(PLANKS))
				py_off2 := (t - 0.74) * (f32(S) / f32(PLANKS))
				dp := min(math.sqrt(px_off * px_off + py_off1 * py_off1), math.sqrt(px_off * px_off + py_off2 * py_off2))
				peg_mask = 1.0 - tex_smoothstep(3.0, 4.1, dp)
				peg_rim = 1.0 - tex_smoothstep(0.0, 1.1, math.abs(dp - 3.7))
			}

			// Optional subtle knot swirl deflection
			knot_dark := f32(0.0)
			knot_warp := f32(0.0)
			if has_knot[plank] {
				kdu := u - knot_u[plank]
				if kdu > 0.5 { kdu -= 1.0 }
				if kdu < -0.5 { kdu += 1.0 }
				kdv := (t - knot_t[plank]) / f32(PLANKS)
				kd := math.sqrt(kdu * kdu * 0.45 + kdv * kdv * 6.5)
				kr := knot_r[plank]
				if kd < kr * 2.4 {
					kt := 1.0 - kd / (kr * 2.4)
					knot_warp = kdv * kt * kt * 6.5
					if kd < kr {
						kring := math.sin((kd / kr) * TAU * 3.0) * 0.5 + 0.5
						knot_dark = (1.0 - kd / kr) * (0.28 + 0.14 * kring)
					}
				}
			}

			// Sweeping organic cedar cathedral growth rings (exact horizontal wrap via TAU * u!)
			seed := plank_seed[plank]
			p_phase := TAU * (u + seed)
			grain_flow := fast_noise(lat, u * 4.0 + seed * 3.0, v * 16.0, 4, 16, 433 + u32(plank)) - 0.5
			grain_med := fast_noise(lat, u * 8.0 + seed * 5.0, v * 32.0, 8, 32, 461 + u32(plank)) - 0.5
			sweep := 0.20 * math.sin(p_phase) + 0.075 * math.sin(2.0 * p_phase + 1.3 + seed * 4.0) + 0.04 * math.sin(3.0 * p_phase - seed * 2.5)
			q := tv + sweep + knot_warp + grain_flow * 0.34 + grain_med * 0.10
			rad := math.sqrt(q * q + 0.058 + 0.040 * math.cos(p_phase + seed * 6.0))
			ring_phase := TAU * (plank_freq[plank] * rad + 0.32 * grain_flow)
			ring_s := math.sin(ring_phase)
			// Asymmetric crisp latewood bands + broad warm earlywood
			latewood := tex_smoothstep(0.36, 0.93, ring_s)
			mid_ring := 0.5 + 0.5 * ring_s

			// Crisp 1024-native longitudinal cedar wood fibers + subtle dark elongated vessel pores
			fiber_a := fast_noise(lat, u * 8.0 + seed * 2.0, v * 256.0, 8, 256, 439) - 0.5
			fiber_b := fast_noise(lat, u * 16.0, v * 128.0 + grain_flow * 1.6, 16, 128, 443) - 0.5
			pore_n := fast_noise(lat, u * 32.0, v * 256.0, 32, 256, 447)
			pore := tex_smoothstep(0.75, 0.92, pore_n) * (0.45 + 0.55 * latewood)
			macro := fast_noise(lat, u * 2.0, v * 4.0, 2, 4, 479) - 0.5
			micro := tex_hash01(u32(x), u32(y), 449) - 0.5

			// Rich aged warm walnut-cedar oiled patina (restrained warm chestnut depth, zero bright orange-amber!)
			seam_all := max(seam_groove, butt_groove)
			bevel_all := max(bevel_slope, butt_bevel)
			tone := plank_tone[plank] * (0.86 - 0.27 * latewood + 0.055 * (mid_ring - 0.5) + 0.095 * fiber_a + 0.055 * fiber_b - 0.20 * pore + 0.072 * macro + micro * 0.018)
			tone += bevel_hi * 0.055 - knot_dark * 1.15
			tone = tex_lerp(tone, tone * 0.70, peg_mask) - 0.14 * peg_rim
			tone *= (1.0 - 0.58 * seam_all - 0.14 * bevel_all)

			// Restrained aged walnut-cedar patina: rich dark walnut pores & rings, warm hand-rubbed satin chestnut fibers
			wt := plank_warm[plank]
			pore_cool := tex_clamp01(pore * 0.65 + latewood * 0.35 + seam_all * 0.50)
			r := tone * tex_lerp(0.91 + wt, 0.80, pore_cool * 0.42)
			g := tone * tex_lerp(0.76 + wt * 0.30, 0.68, pore_cool * 0.34)
			b_col := tone * tex_lerp(0.61 - wt * 0.28, 0.59, pore_cool * 0.24)

			// Structural relief height: crisp plank bevels, deep tight joinery groove, wood grain & recessed walnut pores
			h := 0.78 + plank_elev[plank] - 0.085 * latewood + 0.038 * fiber_a + 0.022 * fiber_b - 0.068 * pore - 0.048 * knot_dark
			h -= 0.18 * bevel_all + 0.45 * seam_all + 0.07 * peg_mask + 0.12 * peg_rim

			// Hand-rubbed tung-oil satin roughness (~0.35..0.44 on raised fibers, rougher ~0.56..0.76 in pores & seams)
			rough := 0.36 + 0.10 * latewood + 0.10 * pore + 0.035 * math.abs(fiber_a) + 0.28 * seam_all + 0.09 * bevel_all + 0.10 * peg_mask
			s_ao := 0.99 - 0.32 * seam_all - 0.10 * bevel_all - 0.15 * peg_rim - 0.08 * pore

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Whisper-fine longitudinal tung-oil sheen & aged walnut grain strokes
	rng: u32 = 0x9922CC11
	for i in 0 ..< 420 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 64.0 + tex_rng01(&rng) * 128.0
		hw := 1.1 + tex_rng01(&rng) * 2.2
		angle := (tex_rng01(&rng) - 0.5) * 0.035
		curve := (tex_rng01(&rng) - 0.5) * 0.03
		if tex_rng01(&rng) < 0.58 {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.22, 0.17, 0.14, 0.12, curve, f32(i), 0.68, 0.04, 0.52, 0.08, 0.92, 0.05)
		} else {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.72, 0.63, 0.52, 0.09, curve, f32(i), 0.82, 0.04, 0.34, 0.08, 1.00, 0.04)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 4: Scalloped Mid-Qing clay wa roof tiles (convex tong wa + concave ban wa)
// ---------------------------------------------------------------------------
@(private)
gen_layer_roof_tiles :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	COLS :: 16 // 64px per cylindrical rib column at 1024 -> razor-crisp curved arcs
	ROWS :: 12 // 12 overlapping courses with curved scalloped drip edges

	col_jit: [COLS]f32
	for c in 0 ..< COLS {
		col_jit[c] = (tex_hash01(u32(c), 0, 501) - 0.5) * 0.07
	}

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Subtle hand-laid roof tile imperfection (~1.5 texels, preserves crisp cylindrical arcs)
			du_w := (fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 547) - 0.5) * 0.0028
			dv_w := (fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 563) - 0.5) * 0.0036

			au := (u + du_w) * f32(COLS)
			col_raw := int(math.floor(au))
			col := ((col_raw % COLS) + COLS) % COLS
			cu := au - f32(col_raw) // 0..1 across one cover-tile + drainage-pan cycle
			q := math.abs(cu - 0.5) * 2.0 // 0 at convex rib crest, 1 at concave channel center

			// Convex cylindrical tong wa cover tile (q in 0..0.38) + concave ban wa channel (q in 0.38..1.0)
			rib_half :: f32(0.38)
			rib_q := q / rib_half
			rib := (rib_q < 1.0) ? math.sqrt(max(0.0, 1.0 - rib_q * rib_q)) : f32(0.0)
			// Deep narrow mortar/contact crease where cylindrical cover tile meets concave pan
			rib_seam := 1.0 - tex_smoothstep(0.0, 0.075, math.abs(q - rib_half))

			pan_u := tex_clamp01((q - rib_half) / (1.0 - rib_half)) // 0 at rib seam, 1 at channel bottom
			// Concave U-pan scoops softly down toward center (pan_u = 1)
			pan_bowl := (1.0 - pan_u) * (1.0 - pan_u)
			trough_mask := tex_smoothstep(0.30, 0.92, pan_u)

			// Scalloped curved overlapping drip edge per course
			bv := (v + dv_w) * f32(ROWS) - 0.16 * rib + col_jit[col]
			row_raw := int(math.floor(bv))
			rc_row := ((row_raw % ROWS) + ROWS) % ROWS
			t := bv - f32(row_raw) // 0 = top under previous tile, 1 = bottom scalloped drip lip

			// Shingle overlap ramp + crisp stepped drop + fired-clay bevel lip
			lap := t - tex_smoothstep(0.935, 1.0, t)
			course_shadow := 1.0 - tex_smoothstep(0.0, 0.12, t)
			course_step := 1.0 - tex_smoothstep(0.0, 0.055, t)
			lip := tex_smoothstep(0.84, 0.93, t) * (1.0 - tex_smoothstep(0.935, 1.0, t))

			// Per-tile kiln variation & weathering
			tile_var := 0.78 + tex_hash01(u32(col), u32(rc_row), 503) * 0.20
			tile_warm := (tex_hash01(u32(col), u32(rc_row), 577) - 0.5) * 0.065
			macro := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 571)
			clay_n := fast_noise(lat, u * 32.0, v * 32.0, 32, 32, 509)
			moss_n := fast_noise(lat, u * 8.0 + macro * 0.5, v * 8.0 - macro * 0.5, 8, 8, 521)
			streak := fast_noise(lat, u * 64.0, v * 4.0, 64, 4, 541)
			grit := fast_noise(lat, u * 128.0, v * 128.0, 128, 128, 523)
			micro := tex_hash01(u32(x), u32(y), 527) - 0.5

			// Structural relief height: strong cylindrical arcs + scalloped course steps -> bold moon/sun glints!
			h := 0.16 + 0.54 * rib + 0.12 * pan_bowl + 0.16 * lap + 0.032 * lip - 0.095 * course_step - 0.075 * rib_seam + 0.022 * (grit - 0.5)

			// Normalized bright kiln-slate albedo (multiplied by dark vertex tile_roof {0.21, 0.25, 0.30} in world.hlsl!)
			shade := (0.64 + 0.26 * rib + 0.07 * pan_bowl) * tile_var * (1.0 - 0.44 * course_shadow - 0.18 * rib_seam)
			shade += 0.10 * lip + (clay_n - 0.5) * 0.09 + (macro - 0.5) * 0.09 + micro * 0.024
			shade -= (1.0 - streak) * 0.065 * (1.0 - t * 0.3)

			// Cool Qing blue-charcoal kiln glaze with faint warm terracotta wear along fired drip lips
			r := shade * (0.93 + tile_warm) + lip * 0.05
			g := shade * (0.98 + tile_warm * 0.3) + lip * 0.022
			b_col := shade * (1.06 - tile_warm * 0.6)

			// Aged olive-jade kiln lichen & damp moss nestled inside concave drainage valleys
			moss := tex_smoothstep(0.54, 0.84, moss_n * (0.65 + 0.35 * course_shadow) + trough_mask * 0.24) * (1.0 - rib * 0.82)
			r = tex_lerp(r, 0.38 + clay_n * 0.07, moss * 0.48)
			g = tex_lerp(g, 0.50 + clay_n * 0.08, moss * 0.48)
			b_col = tex_lerp(b_col, 0.35 + clay_n * 0.05, moss * 0.48)

			// Kiln-fired clay sheen (~0.58 avg; smoother ~0.48 on rain-washed ribs for crisp glints, matte in moss)
			rough := 0.61 - 0.12 * rib + 0.08 * course_shadow + (clay_n - 0.5) * 0.06
			rough = tex_lerp(rough, 0.84, moss)
			s_ao := 0.99 - 0.32 * course_shadow - 0.20 * rib_seam - 0.08 * moss

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Subtle vertical rain-wash weathering strokes down concave tile valleys
	rng: u32 = 0x5588AA33
	for i in 0 ..< 420 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 38.0 + tex_rng01(&rng) * 70.0
		hw := 2.2 + tex_rng01(&rng) * 4.2
		angle := 1.57 + (tex_rng01(&rng) - 0.5) * 0.14
		if tex_rng01(&rng) < 0.60 {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.30, 0.33, 0.38, 0.16, 0.04, f32(i), 0.35, 0.05, 0.68, 0.08, 0.86, 0.08)
		} else {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.74, 0.78, 0.82, 0.12, 0.04, f32(i), 0.65, 0.04, 0.52, 0.08, 0.98, 0.05)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 5: Lush painterly meadow grass, tea leaves & moss ground + wildflowers
// ---------------------------------------------------------------------------
@(private)
gen_layer_tea_foliage_moss :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	TAU :: f32(math.TAU)

	// Under-painting: layered burnt-umber soil depth, terraced mountain contour wash & malachite moss bed
	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			n0 := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 599)
			n1 := fast_noise(lat, u * 8.0 + n0 * 0.45, v * 8.0 - n0 * 0.35, 8, 8, 601)
			n2 := fast_noise(lat, u * 32.0, v * 32.0 + n1 * 0.5, 32, 32, 607)
			n3 := fast_noise(lat, u * 128.0, v * 128.0, 128, 128, 611)
			contour := math.sin((v * 6.0 + n1 * 0.75 + n0 * 0.35) * TAU) * 0.5 + 0.5
			micro := tex_hash01(u32(x), u32(y), 613) - 0.5

			// Lush Sichuan mountain malachite & deep pine-moss bed (harmonized mineral tone, zero neon lime)
			moss_bed := tex_smoothstep(0.16, 0.54, n0 * 0.55 + n1 * 0.30 + n2 * 0.15)
			g_var := 0.52 * n1 + 0.32 * n2 + 0.16 * contour

			soil_r, soil_g, soil_b := f32(0.28), f32(0.26), f32(0.18)
			turf_r := 0.24 + 0.24 * g_var
			turf_g := 0.41 + 0.22 * g_var
			turf_b := 0.27 + 0.15 * g_var

			r := tex_lerp(soil_r, turf_r, moss_bed) + micro * 0.022
			g := tex_lerp(soil_g, turf_g, moss_bed) + micro * 0.022
			b_col := tex_lerp(soil_b, turf_b, moss_bed) + micro * 0.018

			h := 0.18 + 0.25 * moss_bed + 0.09 * n2 + 0.04 * (n3 - 0.5) + 0.03 * contour
			rough := 0.90 - 0.04 * moss_bed + (n3 - 0.5) * 0.04
			s_ao := 0.74 + 0.18 * moss_bed

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Layered painterly grass tufts & tea-leaf brushstrokes (back-to-front painter's order!)
	rng: u32 = 0x7E4F01A9
	// Pass 1: Deep sumi-pine & shadowed malachite undergrowth tufts (2200 strokes)
	for i in 0 ..< 2200 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 16.0 + tex_rng01(&rng) * 30.0
		hw := 3.2 + tex_rng01(&rng) * 5.6
		swirl := fast_noise(lat, cx * INV * 4.0, cy * INV * 4.0, 4, 4, 619) - 0.5
		angle := -1.15 + swirl * 1.45 + (tex_rng01(&rng) - 0.5) * 0.85
		curve := (tex_rng01(&rng) - 0.5) * 0.28
		if tex_rng01(&rng) < 0.50 {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.17, 0.31, 0.24, 0.52, curve, f32(i), 0.44, 0.34, 0.88, 0.22, 0.76, 0.22)
		} else {
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.24, 0.43, 0.31, 0.50, curve, f32(i), 0.52, 0.34, 0.86, 0.22, 0.84, 0.20)
		}
	}

	// Pass 2: Mid-layer Sichuan malachite, deep pine moss & sunlit olive-ochre meadow grass (4400 strokes)
	for i in 0 ..< 4400 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 14.0 + tex_rng01(&rng) * 28.0
		hw := 2.4 + tex_rng01(&rng) * 4.6
		swirl := fast_noise(lat, cx * INV * 4.0, cy * INV * 4.0, 4, 4, 623) - 0.5
		angle := -1.10 + swirl * 1.35 + (tex_rng01(&rng) - 0.5) * 0.95
		curve := (tex_rng01(&rng) - 0.5) * 0.32
		tone := tex_rng01(&rng)
		if tone < 0.36 {
			// Mineral blue-malachite mountain mist jade
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.28, 0.50, 0.43, 0.50, curve, f32(i + 3000), 0.66, 0.36, 0.84, 0.24, 0.91, 0.22)
		} else if tone < 0.76 {
			// Lush Sichuan pine-emerald mountain grass (restrained mineral green, zero neon lime)
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.36, 0.56, 0.35, 0.52, curve, f32(i + 3000), 0.72, 0.38, 0.84, 0.24, 0.95, 0.24)
		} else {
			// Warm sunlit olive-ochre dry meadow blade
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.64, 0.59, 0.32, 0.46, curve, f32(i + 3000), 0.76, 0.36, 0.86, 0.24, 0.96, 0.24)
		}
	}

	// Pass 3: Sunlit highland tea tips & warm olive-gold meadow highlights (2000 crisp strokes)
	for i in 0 ..< 2000 {
		cx := tex_rng01(&rng) * f32(S)
		cy := tex_rng01(&rng) * f32(S)
		length := 10.0 + tex_rng01(&rng) * 20.0
		hw := 1.6 + tex_rng01(&rng) * 3.0
		swirl := fast_noise(lat, cx * INV * 4.0, cy * INV * 4.0, 4, 4, 629) - 0.5
		angle := -1.05 + swirl * 1.20 + (tex_rng01(&rng) - 0.5) * 0.80
		curve := (tex_rng01(&rng) - 0.5) * 0.30
		if tex_rng01(&rng) < 0.68 {
			// Restrained celadon-malachite spring tea bud tip
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.54, 0.67, 0.42, 0.52, curve, f32(i + 8000), 0.88, 0.42, 0.79, 0.28, 1.00, 0.28)
		} else {
			// Warm sunlit olive-ochre highland grass highlight
			stamp_painterly_stroke(albedo, normal, height, cx, cy, length, hw, angle, 0.74, 0.66, 0.36, 0.48, curve, f32(i + 8000), 0.86, 0.40, 0.83, 0.26, 1.00, 0.26)
		}
	}

	// Delicate multi-petal wildflower flecks (golden osmanthus, cinnabar meadow blossom, ivory jasmine)
	for i in 0 ..< 240 {
		cx := int(tex_rng01(&rng) * f32(S))
		cy := int(tex_rng01(&rng) * f32(S))
		kind := i % 5
		fr, fg, fb: f32
		if kind == 0 || kind == 1 {
			fr, fg, fb = 0.88, 0.70, 0.26 // golden osmanthus (r > g triggers meadow flower_hint!)
		} else if kind == 2 || kind == 3 {
			fr, fg, fb = 0.82, 0.37, 0.23 // warm cinnabar wildflower
		} else {
			fr, fg, fb = 0.88, 0.84, 0.70 // ivory tea blossom
		}
		petals := 4 + (i & 1)
		p_rad := 3.2 + tex_rng01(&rng) * 2.2
		rot0 := tex_rng01(&rng) * TAU
		for p in 0 ..< petals {
			pa := rot0 + f32(p) * (TAU / f32(petals))
			px := cx + int(math.cos(pa) * p_rad)
			py := cy + int(math.sin(pa) * p_rad)
			for dy in -2 ..= 2 {
				for dx in -2 ..= 2 {
					d2 := dx * dx + dy * dy
					if d2 <= 4 {
						a := (d2 <= 1) ? f32(0.88) : f32(0.45)
						wx := (px + dx) & MAT_TEX_MASK
						wy := (py + dy) & MAT_TEX_MASK
						blend_albedo_only(albedo, wx, wy, fr, fg, fb, a)
						idx_px := wy * S + wx
						height[idx_px] = tex_lerp(height[idx_px], 0.94, a * 0.45)
					}
				}
			}
		}
		// Warm stamen center dot
		for dy in -1 ..= 1 {
			for dx in -1 ..= 1 {
				if dx * dx + dy * dy <= 1 {
					blend_albedo_only(albedo, cx + dx, cy + dy, 0.56, 0.35, 0.14, 0.85)
				}
			}
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 6: Woven split-bamboo & conical hat straw herringbone
// ---------------------------------------------------------------------------
@(private)
gen_layer_woven_bamboo :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	STRIPS :: 48 // Multiple of 4 -> exact seamless 2-over-2 twill herringbone (~21.3px/slat at 1024)

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Gentle hand-woven organic flex (~1.8 texels) without distorting crisp herringbone
			dw_u := (fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 727) - 0.5) * 0.0036
			dw_v := (fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 739) - 0.5) * 0.0036
			wu := u + dw_u
			wv := v + dw_v

			su := wu * f32(STRIPS)
			sv := wv * f32(STRIPS)
			bx_raw := int(math.floor(su))
			by_raw := int(math.floor(sv))
			bx := ((bx_raw % STRIPS) + STRIPS) % STRIPS
			by := ((by_raw % STRIPS) + STRIPS) % STRIPS
			ux := su - f32(bx_raw) // 0..1 inside cell
			vy := sv - f32(by_raw)

			// 2-over-2 diagonal twill herringbone (exact wrap because STRIPS % 4 == 0!)
			twill := (bx + by) & 3
			is_horiz := twill < 2

			across, along: f32
			strip_id: u32
			phase: int
			if is_horiz {
				across = vy
				along = ux
				strip_id = u32(by)
				phase = twill // 0 or 1
			} else {
				across = ux
				along = vy
				strip_id = u32(bx)
				phase = twill - 2 // 0 or 1
			}

			// Position along the 2-cell over-pass (0 = emerging from under, 0.5 = crest, 1 = tucking under)
			s_along := (f32(phase) + along) * 0.5
			over_arch := tex_smoothstep(0.0, 0.26, s_along) * (1.0 - tex_smoothstep(0.74, 1.0, s_along))

			// Rounded split-bamboo slat cross-section + crisp shadow groove between adjacent slats
			gap := tex_smoothstep(0.0, 0.13, min(across, 1.0 - across))
			lat_profile := math.sqrt(max(0.0, math.sin(across * math.PI)))

			// Crisp 1024-native longitudinal vascular bamboo fibers (16:1 anisotropic ratio, power-of-two periodic!)
			fib: f32
			if is_horiz {
				fib = fast_noise(lat, wu * 16.0, wv * 256.0, 16, 256, 701)
			} else {
				fib = fast_noise(lat, wu * 256.0, wv * 16.0, 256, 16, 701)
			}
			macro := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 751)
			grain := tex_hash01(u32(x), u32(y), 709) - 0.5
			st_var := 0.78 + tex_hash01(strip_id, is_horiz ? 1 : 2, 719) * 0.20 + (macro - 0.5) * 0.14

			// True interlocking 3D weave structural height
			h := 0.08 + 0.80 * gap * (0.36 + 0.64 * lat_profile) * (0.44 + 0.56 * over_arch) + 0.045 * (fib - 0.5) * gap

			// Albedo: luminous sunlit split-bamboo & straw with crisp inter-weave shadow grooves
			val := (0.54 + 0.48 * lat_profile) * (0.54 + 0.46 * over_arch) * st_var * (0.42 + 0.58 * gap)
			val += (fib - 0.5) * 0.12 + grain * 0.024

			r := val * 0.98
			g := val * 0.91
			b_col := val * 0.76

			// Siliceous bamboo outer rind sheen (~0.58 on crown, ~0.64 avg, ~0.85 in deep grooves)
			rough := 0.84 - 0.25 * gap * (0.4 + 0.6 * over_arch) + (fib - 0.5) * 0.08
			s_ao := 0.64 + 0.36 * gap * (0.38 + 0.62 * over_arch)

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 7: Jingdezhen celadon ice-crackle porcelain, Yixing Zisha clay & brass
// ---------------------------------------------------------------------------
@(private)
gen_layer_porcelain_yixing :: proc(lat: []f32, albedo, normal: []u8, height: []f32) {
	S :: MAT_TEX_SIZE
	INV :: f32(1.0 / f32(S))
	TAU :: f32(math.TAU)

	// Primary (8x8) and secondary (16x16) power-of-two Voronoi craze seeds -> fast bitwise wrap, zero modulo!
	G1 :: 8
	G2 :: 16
	G1_M :: G1 - 1
	G2_M :: G2 - 1
	s1_x: [G1 * G1]f32
	s1_y: [G1 * G1]f32
	for gy in 0 ..< G1 {
		for gx in 0 ..< G1 {
			id := gy * G1 + gx
			s1_x[id] = f32(gx) + 0.16 + tex_hash01(u32(gx), u32(gy), 809) * 0.68
			s1_y[id] = f32(gy) + 0.16 + tex_hash01(u32(gx), u32(gy), 811) * 0.68
		}
	}
	s2_x: [G2 * G2]f32
	s2_y: [G2 * G2]f32
	for gy in 0 ..< G2 {
		for gx in 0 ..< G2 {
			id := gy * G2 + gx
			s2_x[id] = f32(gx) + 0.16 + tex_hash01(u32(gx), u32(gy), 877) * 0.68
			s2_y[id] = f32(gy) + 0.16 + tex_hash01(u32(gx), u32(gy), 881) * 0.68
		}
	}

	p_x: [9]f32
	p_y: [9]f32
	p_d2: [9]f32

	for y in 0 ..< S {
		v := (f32(y) + 0.5) * INV
		row := y * S
		for x in 0 ..< S {
			u := (f32(x) + 0.5) * INV

			// Domain-warped subtle translucent kiln glaze mottling + potter's wheel lathe rings
			w1 := fast_noise(lat, u * 4.0, v * 4.0, 4, 4, 821)
			w2 := fast_noise(lat, u * 4.0 + w1 * 0.62, v * 4.0 - w1 * 0.54, 4, 4, 823)
			cloud := tex_smoothstep(0.30, 0.84, fast_noise(lat, u * 4.0 + w2 * 0.42, v * 4.0 + w1 * 0.42, 4, 4, 827))
			wheel := math.sin((v * 24.0 + w1 * 0.28) * TAU) * 0.5 + 0.5
			wheel_fine := math.sin((v * 64.0 + w2 * 0.22) * TAU) * 0.5 + 0.5

			// Warm subtle Yixing Zisha iron-quartz clay granulation
			clay_sand := fast_noise(lat, u * 64.0, v * 64.0, 64, 64, 829)
			clay_fine := fast_noise(lat, u * 256.0, v * 256.0, 256, 256, 833)
			micro := tex_hash01(u32(x), u32(y), 839) - 0.5

			// Organic thermal-stress warp for binglie crackle network
			cw_x := (w1 - 0.5) * 0.48 + (fast_noise(lat, u * 16.0, v * 16.0, 16, 16, 853) - 0.5) * 0.20
			cw_y := (w2 - 0.5) * 0.48 + (fast_noise(lat, u * 16.0, v * 16.0, 16, 16, 857) - 0.5) * 0.20

			// Primary exact-bisector Voronoi ice-crackle (razor-fine hairline at 1024px)
			fx1 := u * f32(G1) + cw_x
			fy1 := v * f32(G1) + cw_y
			cgx1 := int(math.floor(fx1))
			cgy1 := int(math.floor(fy1))
			dmin1 := f32(1e9)
			best1 := 0
			k1 := 0
			for oy in -1 ..= 1 {
				ny_raw := cgy1 + oy
				ny := ny_raw & G1_M
				yw := f32(ny_raw - ny)
				ro := ny * G1
				for ox in -1 ..= 1 {
					nx_raw := cgx1 + ox
					nx := nx_raw & G1_M
					xw := f32(nx_raw - nx)
					id := ro + nx
					dx := (s1_x[id] + xw) - fx1
					dy := (s1_y[id] + yw) - fy1
					d2 := dx * dx + dy * dy
					p_x[k1] = dx
					p_y[k1] = dy
					p_d2[k1] = d2
					if d2 < dmin1 { dmin1 = d2; best1 = k1 }
					k1 += 1
				}
			}
			qx1, qy1 := p_x[best1], p_y[best1]
			edge1 := f32(1e9)
			for i in 0 ..< 9 {
				if i == best1 { continue }
				vx := p_x[i] - qx1
				vy := p_y[i] - qy1
				vls := vx * vx + vy * vy
				if vls < 1e-8 { continue }
				num := p_d2[i] - dmin1
				if edge1 < 1e8 && (num * num) >= (4.0 * edge1 * edge1 * vls) { continue }
				db := num / (2.0 * math.sqrt(vls))
				if db < edge1 { edge1 = db }
			}
			crackle1 := 1.0 - tex_smoothstep(0.007, 0.022, edge1)

			// Secondary delicate sub-crackle network (bitwise power-of-two wrap)
			crackle2 := f32(0.0)
			if crackle1 < 0.85 {
				fx2 := u * f32(G2) + cw_x * 1.4
				fy2 := v * f32(G2) + cw_y * 1.4
				cgx2 := int(math.floor(fx2))
				cgy2 := int(math.floor(fy2))
				d1_2 := f32(1e9)
				d2_2 := f32(1e9)
				for oy in -1 ..= 1 {
					ny_raw := cgy2 + oy
					ny := ny_raw & G2_M
					yw := f32(ny_raw - ny)
					ro := ny * G2
					for ox in -1 ..= 1 {
						nx_raw := cgx2 + ox
						nx := nx_raw & G2_M
						xw := f32(nx_raw - nx)
						id := ro + nx
						dx := (s2_x[id] + xw) - fx2
						dy := (s2_y[id] + yw) - fy2
						d2 := dx * dx + dy * dy
						if d2 < d1_2 {
							d2_2 = d1_2
							d1_2 = d2
						} else if d2 < d2_2 {
							d2_2 = d2
						}
					}
				}
				if (d2_2 - d1_2) < 0.075 {
					e2 := math.sqrt(d2_2) - math.sqrt(d1_2)
					crackle2 = (1.0 - tex_smoothstep(0.005, 0.026, e2)) * 0.55
				}
			}

			// High-value luminous celadon-neutral albedo (subtle pale jade-ivory kiln depth so celadon, Yixing clay & brass all stay pure!)
			base := 0.89 + (clay_sand - 0.5) * 0.075 + (clay_fine - 0.5) * 0.052 + (wheel - 0.5) * 0.026 + (wheel_fine - 0.5) * 0.016 + micro * 0.020
			r := base - cloud * 0.062 - crackle1 * 0.21 - crackle2 * 0.11
			g := base - cloud * 0.036 - crackle1 * 0.18 - crackle2 * 0.09
			b_col := base - cloud * 0.024 - crackle1 * 0.16 - crackle2 * 0.08

			// Subtle iron-quartz Zisha clay mineral flecks
			speck_h := f32(0.0)
			if micro > 0.468 {
				r -= 0.19
				g -= 0.20
				b_col -= 0.21
				speck_h = -0.058
			} else if micro < -0.474 {
				r += 0.048
				g += 0.046
				b_col += 0.040
				speck_h = 0.042
			}

			// Refined ceramic glaze structural height: smooth glazed sheen, subtle lathe bands, hairline craze grooves
			h := 0.64 + 0.044 * cloud + 0.026 * (wheel - 0.5) + 0.016 * (wheel_fine - 0.5) + 0.032 * (clay_sand - 0.5) + 0.022 * (clay_fine - 0.5) + speck_h
			h -= 0.20 * crackle1 + 0.09 * crackle2

			// Refined low perceptual roughness (~0.24..0.32 ceramic glaze, rising gently in craze seams & pores)
			rough := 0.25 + 0.035 * cloud + 0.038 * (clay_fine - 0.5) + 0.14 * crackle1 + 0.07 * crackle2 + ((micro > 0.468) ? f32(0.12) : f32(0.0))
			s_ao := 1.00 - 0.18 * crackle1 - 0.08 * crackle2

			put_texel(albedo, normal, height, row + x, r, g, b_col, s_ao, rough, h)
		}
	}

	// Whisper-soft translucent celadon-ivory glaze swirls
	rng: u32 = 0x771188EE
	for i in 0 ..< 240 {
		cx_s := tex_rng01(&rng) * f32(S)
		cy_s := tex_rng01(&rng) * f32(S)
		length := 42.0 + tex_rng01(&rng) * 76.0
		hw := 2.8 + tex_rng01(&rng) * 6.5
		angle := (tex_rng01(&rng) - 0.5) * 0.78
		curve := (tex_rng01(&rng) - 0.5) * 0.30
		stamp_painterly_stroke(albedo, normal, height, cx_s, cy_s, length, hw, angle, 0.78, 0.83, 0.81, 0.07, curve, f32(i), 0.68, 0.04, 0.24, 0.08, 1.00, 0.04)
	}
}

// ===========================================================================
// PAINTED PAINTERLY FOLIAGE ATLAS (512x512x4, 10 ALPHA-COVERAGE-PRESERVING MIPS)
// ===========================================================================
//
// Locked ABI with renderer.odin, shaders/world.hlsl & shaders/shadow.hlsl:
//   fol_tex (R8G8B8A8_UNORM D2_ARRAY, 512x512x4, 10 mips):
//     R,G,B = straight-alpha painted mineral foliage/branch/leaf pigment (edge-dilated)
//     A     = crisp cutout alpha (0 background .. 255 opaque leaf/needle/twig core),
//             with custom CPU alpha-coverage-preserving mip chain targeting cutoff 0.42
//   fol_nrm (R8G8B8A8_UNORM D2_ARRAY, 512x512x4, 10 mips):
//     R,G   = tangent-space normal XY in 0..1 (0.5,0.5 = +Z), re-normalized per mip
//     B     = backlit SSS translucency mask (0.0 woody twig .. 0.95 thin sunlit leaf tip)
//     A     = internal leaf/bough AO (0.45..1.0)
//   samp: linear min/mag/mip, CLAMP_TO_EDGE on U/V/W, 8x anisotropy
//
// Strict Orientation Contract (matches mesh.odin UV.y = 0 root -> UV.y = 1 tip):
//   y = 0   (v = 0.0) = branch root / stem attachment / ground grass base
//   y = 511 (v = 1.0) = outer bough tip / skyward crown / grass plume apex
//
// Layer map:
//   0: Huangshan Chinese Pine Needle Bough Cluster (38 radiating needle rosettes + pine cones)
//   1: Autumn Crimson / Vermilion / Gold Chinese Maple Branch (16 5-lobed veined leaves)
//   2: Airy Calligraphic Chinese Bamboo Leaf Spray (22 mo-zhu lanceolate leaves)
//   3: Mountain Grass, Plumed Silvergrass & Jasmine/Osmanthus/Blush Wildflower Tuft

FOL_TEX_SIZE   :: 512
FOL_TEX_LAYERS :: 4
FOL_TEX_MIPS   :: 10

@(private)
FOL_TEX_PIXELS :: FOL_TEX_SIZE * FOL_TEX_SIZE
@(private)
FOL_CUTOFF_U8 :: 108 // 108 / 255 ≈ 0.4235 (clears locked cutout threshold 0.42)

@(private)
Fol_Canvas :: struct {
	r, g, b, a: []f32,
	nx, ny:     []f32,
	sss, ao:    []f32,
}

@(private)
Fol_Layer_Job :: struct {
	layer:      int,
	lat:        []f32,
	mip_offs:   [FOL_TEX_MIPS]u32,
	albedo_dst: [^]u8,
	normal_dst: [^]u8,
}

@(private)
fol_mip_offsets :: proc() -> (offs: [FOL_TEX_MIPS]u32, layer_chain_bytes: u32) {
	off := u32(0)
	w := u32(FOL_TEX_SIZE)
	for m in 0 ..< FOL_TEX_MIPS {
		offs[m] = off
		mip_bytes := w * w * 4
		// 512-byte offset alignment per mip subresource (strict D3D12/SDL3 safety)
		off += (mip_bytes + 511) & ~u32(511)
		if w > 1 { w >>= 1 }
	}
	layer_chain_bytes = off
	return
}

// Build paired 512x512x4 painterly foliage texture arrays (albedo+cutout, normal+SSS+AO)
// with full-layer RGB edge dilation, CPU alpha-coverage-preserving mips (0..9),
// and an 8x anisotropic CLAMP_TO_EDGE sampler.
build_foliage_texture_arrays :: proc(gpu: ^sdl.GPUDevice) -> (fol_tex, fol_nrm: ^sdl.GPUTexture, samp: ^sdl.GPUSampler) {
	if gpu == nil {
		return nil, nil, nil
	}

	tex_info := sdl.GPUTextureCreateInfo{
		type                 = .D2_ARRAY,
		format               = .R8G8B8A8_UNORM,
		usage                = {.SAMPLER, .COLOR_TARGET},
		width                = FOL_TEX_SIZE,
		height               = FOL_TEX_SIZE,
		layer_count_or_depth = FOL_TEX_LAYERS,
		num_levels           = FOL_TEX_MIPS,
	}

	fol_tex = sdl.CreateGPUTexture(gpu, tex_info)
	if fol_tex == nil {
		fmt.eprintln("CreateGPUTexture(foliage_albedo_array) failed:", sdl.GetError())
		return nil, nil, nil
	}

	fol_nrm = sdl.CreateGPUTexture(gpu, tex_info)
	if fol_nrm == nil {
		fmt.eprintln("CreateGPUTexture(foliage_normal_array) failed:", sdl.GetError())
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	samp = sdl.CreateGPUSampler(gpu, {
		min_filter        = .LINEAR,
		mag_filter        = .LINEAR,
		mipmap_mode       = .LINEAR,
		address_mode_u    = .CLAMP_TO_EDGE,
		address_mode_v    = .CLAMP_TO_EDGE,
		address_mode_w    = .CLAMP_TO_EDGE,
		enable_anisotropy = true,
		max_anisotropy    = 8.0,
		min_lod           = 0.0,
		max_lod           = 8.0,
	})
	if samp == nil {
		fmt.eprintln("CreateGPUSampler(foliage_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	mip_offs, layer_chain_bytes := fol_mip_offsets()
	array_bytes := layer_chain_bytes * FOL_TEX_LAYERS
	total_bytes := array_bytes * 2

	tbuf := sdl.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = total_bytes})
	if tbuf == nil {
		fmt.eprintln("CreateGPUTransferBuffer(foliage_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}
	defer sdl.ReleaseGPUTransferBuffer(gpu, tbuf)

	mapped := cast([^]u8)sdl.MapGPUTransferBuffer(gpu, tbuf, false)
	if mapped == nil {
		fmt.eprintln("MapGPUTransferBuffer(foliage_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	lat := make([]f32, TEX_LAT_SIZE * TEX_LAT_SIZE)
	defer delete(lat)
	init_tex_lattice(lat)

	jobs: [FOL_TEX_LAYERS]Fol_Layer_Job
	for layer in 0 ..< FOL_TEX_LAYERS {
		off := u32(layer) * layer_chain_bytes
		jobs[layer] = Fol_Layer_Job{
			layer      = layer,
			lat        = lat,
			mip_offs   = mip_offs,
			albedo_dst = mapped[off:],
			normal_dst = mapped[array_bytes + off:],
		}
	}

	// Parallelize all 4 foliage layers (painting + edge dilation + alpha-preserving mip chain)
	cores := os.get_processor_core_count()
	worker_count := clamp(cores - 1, 0, FOL_TEX_LAYERS - 1)
	if worker_count > 0 {
		pool: thread.Pool
		thread.pool_init(&pool, context.allocator, worker_count)
		defer thread.pool_destroy(&pool)

		for layer in 0 ..< FOL_TEX_LAYERS {
			thread.pool_add_task(&pool, context.allocator, run_foliage_layer_task, &jobs[layer], layer)
		}
		thread.pool_start(&pool)
		thread.pool_finish(&pool)
	} else {
		for layer in 0 ..< FOL_TEX_LAYERS {
			run_foliage_layer_job(&jobs[layer])
		}
	}

	sdl.UnmapGPUTransferBuffer(gpu, tbuf)

	cmd := sdl.AcquireGPUCommandBuffer(gpu)
	if cmd == nil {
		fmt.eprintln("AcquireGPUCommandBuffer(foliage_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	cp := sdl.BeginGPUCopyPass(cmd)
	if cp == nil {
		fmt.eprintln("BeginGPUCopyPass(foliage_arrays) failed:", sdl.GetError())
		_ = sdl.CancelGPUCommandBuffer(cmd)
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	// Upload all 10 custom CPU mips for all 4 layers of both fol_tex & fol_nrm (80 subresources)
	for layer in u32(0) ..< FOL_TEX_LAYERS {
		layer_base := layer * layer_chain_bytes
		mip_w := u32(FOL_TEX_SIZE)
		for m in u32(0) ..< FOL_TEX_MIPS {
			sub_off := layer_base + mip_offs[m]
			sdl.UploadToGPUTexture(
				cp,
				{
					transfer_buffer = tbuf,
					offset          = sub_off,
					pixels_per_row  = mip_w,
					rows_per_layer  = mip_w,
				},
				{
					texture   = fol_tex,
					mip_level = m,
					layer     = layer,
					w         = mip_w,
					h         = mip_w,
					d         = 1,
				},
				false,
			)
			sdl.UploadToGPUTexture(
				cp,
				{
					transfer_buffer = tbuf,
					offset          = array_bytes + sub_off,
					pixels_per_row  = mip_w,
					rows_per_layer  = mip_w,
				},
				{
					texture   = fol_nrm,
					mip_level = m,
					layer     = layer,
					w         = mip_w,
					h         = mip_w,
					d         = 1,
				},
				false,
			)
			if mip_w > 1 { mip_w >>= 1 }
		}
	}
	sdl.EndGPUCopyPass(cp)

	// NOTE: Do NOT call sdl.GenerateMipmapsForGPUTexture here — it would overwrite our
	// custom alpha-coverage-preserving mip chain and re-normalized tangent normal mips!
	if !sdl.SubmitGPUCommandBuffer(cmd) {
		fmt.eprintln("SubmitGPUCommandBuffer(foliage_arrays) failed:", sdl.GetError())
		sdl.ReleaseGPUSampler(gpu, samp)
		sdl.ReleaseGPUTexture(gpu, fol_nrm)
		sdl.ReleaseGPUTexture(gpu, fol_tex)
		return nil, nil, nil
	}

	return fol_tex, fol_nrm, samp
}

@(private)
run_foliage_layer_task :: proc(task: thread.Task) {
	job := cast(^Fol_Layer_Job)task.data
	run_foliage_layer_job(job)
}

@(private)
run_foliage_layer_job :: proc(job: ^Fol_Layer_Job) {
	// Generate all mips into fast cached heap RAM, then copy sequentially into mapped GPU staging memory.
	alb_m0 := make([]u8, FOL_TEX_PIXELS * 4)
	defer delete(alb_m0)
	nrm_m0 := make([]u8, FOL_TEX_PIXELS * 4)
	defer delete(nrm_m0)

	generate_foliage_layer(job.layer, job.lat, alb_m0, nrm_m0)
	build_foliage_mip_chain_into(alb_m0, nrm_m0, job.mip_offs, job.albedo_dst, job.normal_dst)
}

// Package-internal entry point for generating & edge-dilating one 512x512 foliage layer (mip 0).
@(private)
generate_foliage_layer :: proc(layer: int, lat: []f32, albedo_m0, normal_m0: []u8) {
	c := fol_canvas_init()
	defer fol_canvas_destroy(&c)

	switch layer {
	case 0:
		gen_fol_layer_pine(&c, lat)
	case 1:
		gen_fol_layer_maple(&c, lat)
	case 2:
		gen_fol_layer_bamboo(&c, lat)
	case 3:
		gen_fol_layer_grass(&c, lat)
	}

	fol_pack_canvas(&c, albedo_m0, normal_m0)
	foliage_dilate_edges(albedo_m0, normal_m0, FOL_TEX_SIZE)
}

// Build complete 10-level CPU mip chain:
// - fol_tex: alpha-weighted RGB + alpha-coverage-preserving cutout scaling targeting >= 0.42
// - fol_nrm: alpha-weighted re-normalized tangent XY + SSS + internal AO
@(private)
build_foliage_mip_chain_into :: proc(
	alb_m0, nrm_m0: []u8,
	mip_offs: [FOL_TEX_MIPS]u32,
	albedo_dst, normal_dst: [^]u8,
) {
	base_cov := fol_measure_coverage(alb_m0, FOL_TEX_SIZE)

	// Upload base mip 0 untouched
	m0_bytes := FOL_TEX_PIXELS * 4
	mem.copy(albedo_dst[mip_offs[0]:], raw_data(alb_m0), m0_bytes)
	mem.copy(normal_dst[mip_offs[0]:], raw_data(nrm_m0), m0_bytes)

	// Ping-pong raw pyramid buffers (never scale the raw pyramid in-place so lower mips stay unbiased!)
	half_px := (FOL_TEX_SIZE / 2) * (FOL_TEX_SIZE / 2)
	raw_alb_a := make([]u8, half_px * 4)
	raw_alb_b := make([]u8, half_px * 4)
	raw_nrm_a := make([]u8, half_px * 4)
	raw_nrm_b := make([]u8, half_px * 4)
	upload_tmp := make([]u8, half_px * 4)
	defer {
		delete(raw_alb_a)
		delete(raw_alb_b)
		delete(raw_nrm_a)
		delete(raw_nrm_b)
		delete(upload_tmp)
	}

	src_alb: []u8 = alb_m0
	src_nrm: []u8 = nrm_m0
	src_n := FOL_TEX_SIZE

	for m in 1 ..< FOL_TEX_MIPS {
		dst_n := max(1, src_n >> 1)
		dst_bytes := dst_n * dst_n * 4

		dst_alb := ((m & 1) == 1) ? raw_alb_a[:dst_bytes] : raw_alb_b[:dst_bytes]
		dst_nrm := ((m & 1) == 1) ? raw_nrm_a[:dst_bytes] : raw_nrm_b[:dst_bytes]

		fol_downsample_pair(src_alb, src_nrm, dst_alb, dst_nrm, src_n)

		// Copy raw mip into upload_tmp and apply coverage-preserving alpha gain for fol_tex
		out_alb := upload_tmp[:dst_bytes]
		mem.copy(raw_data(out_alb), raw_data(dst_alb), dst_bytes)
		fol_preserve_coverage(out_alb, dst_n, base_cov)

		mem.copy(albedo_dst[mip_offs[m]:], raw_data(out_alb), dst_bytes)
		mem.copy(normal_dst[mip_offs[m]:], raw_data(dst_nrm), dst_bytes)

		src_alb = dst_alb
		src_nrm = dst_nrm
		src_n = dst_n
	}
}

@(private)
fol_measure_coverage :: proc(rgba: []u8, size: int) -> f32 {
	count := 0
	total := size * size
	for i in 0 ..< total {
		if rgba[i * 4 + 3] >= FOL_CUTOFF_U8 {
			count += 1
		}
	}
	return f32(count) / f32(max(total, 1))
}

@(private)
fol_downsample_pair :: proc(src_alb, src_nrm, dst_alb, dst_nrm: []u8, src_n: int) {
	dst_n := max(1, src_n >> 1)
	for y in 0 ..< dst_n {
		sy0 := y * 2
		sy1 := min(src_n - 1, sy0 + 1)
		for x in 0 ..< dst_n {
			sx0 := x * 2
			sx1 := min(src_n - 1, sx0 + 1)

			idxs := [4]int{
				(sy0 * src_n + sx0) * 4,
				(sy0 * src_n + sx1) * 4,
				(sy1 * src_n + sx0) * 4,
				(sy1 * src_n + sx1) * 4,
			}

			sum_a := int(src_alb[idxs[0] + 3]) + int(src_alb[idxs[1] + 3]) + int(src_alb[idxs[2] + 3]) + int(src_alb[idxs[3] + 3])

			// Alpha-weighted straight RGB (falls back to equal weights on fully transparent blocks so dilated pigment survives!)
			sr, sg, sb, sw: int
			nx_acc, ny_acc, nz_acc, sss_acc, ao_acc, wf_acc: f32

			for k in 0 ..< 4 {
				j := idxs[k]
				w := (sum_a > 0) ? int(src_alb[j + 3]) : 1
				if w == 0 { continue }
				sr += int(src_alb[j + 0]) * w
				sg += int(src_alb[j + 1]) * w
				sb += int(src_alb[j + 2]) * w
				sw += w

				wf := f32(w)
				nx := f32(src_nrm[j + 0]) * (2.0 / 255.0) - 1.0
				ny := f32(src_nrm[j + 1]) * (2.0 / 255.0) - 1.0
				nz := math.sqrt(max(0.0, 1.0 - nx * nx - ny * ny))
				nx_acc  += nx * wf
				ny_acc  += ny * wf
				nz_acc  += nz * wf
				sss_acc += f32(src_nrm[j + 2]) * wf
				ao_acc  += f32(src_nrm[j + 3]) * wf
				wf_acc  += wf
			}

			d := (y * dst_n + x) * 4
			half_w := sw / 2
			inv_sw := max(sw, 1)
			dst_alb[d + 0] = u8((sr + half_w) / inv_sw)
			dst_alb[d + 1] = u8((sg + half_w) / inv_sw)
			dst_alb[d + 2] = u8((sb + half_w) / inv_sw)
			dst_alb[d + 3] = u8((sum_a + 2) / 4)

			// Re-normalize accumulated tangent normal vector cleanly
			n_len := math.sqrt(nx_acc * nx_acc + ny_acc * ny_acc + nz_acc * nz_acc)
			if n_len > 1e-5 {
				inv_l := 1.0 / n_len
				dst_nrm[d + 0] = mat_byte(0.5 + 0.5 * (nx_acc * inv_l))
				dst_nrm[d + 1] = mat_byte(0.5 + 0.5 * (ny_acc * inv_l))
			} else {
				dst_nrm[d + 0] = 128
				dst_nrm[d + 1] = 128
			}
			inv_wf := 1.0 / max(wf_acc, 1.0)
			dst_nrm[d + 2] = u8(clamp(sss_acc * inv_wf + 0.5, 0.0, 255.0))
			dst_nrm[d + 3] = u8(clamp(ao_acc * inv_wf + 0.5, 0.0, 255.0))
		}
	}
}

// Histogram-based alpha-coverage preservation targeting cutoff >= 0.42 (u8 >= 107).
@(private)
fol_preserve_coverage :: proc(rgba: []u8, size: int, base_cov: f32) {
	if base_cov <= 0.001 { return }
	total := size * size
	if total == 1 {
		if base_cov >= 0.22 && rgba[3] < 140 {
			rgba[3] = 140
		}
		return
	}

	hist: [256]int
	for i in 0 ..< total {
		hist[int(rgba[i * 4 + 3])] += 1
	}

	target := max(1, int(base_cov * f32(total) + 0.5))
	visible := 0
	cutoff := 1
	for a := 255; a >= 1; a -= 1 {
		prev := visible
		visible += hist[a]
		if visible >= target {
			cutoff = a
			if prev > 0 && a < 255 && (visible - target) > (target - prev) {
				cutoff = a + 1
			}
			break
		}
	}

	// Scale alpha so pixel fraction passing >= FOL_CUTOFF_U8 matches base_cov tightly across mips
	// without leaking the (cutoff - 1) bucket across threshold or inflating empty-sky texels.
	gain := clamp((f32(FOL_CUTOFF_U8) - 0.15) / f32(cutoff), 0.72, 3.25)
	for i in 0 ..< total {
		j := i * 4 + 3
		a := rgba[j]
		if a > 0 {
			rgba[j] = u8(min(255.0, f32(a) * gain + 0.5))
		}
	}
}

// Multi-source BFS edge color & normal dilation: fills ALL transparent texels (alpha < 8)
// with the exact straight-alpha RGB & surface detail of the nearest painted foliage edge.
// NEVER modifies destination alpha, completely eliminating dark halo fringes at all mip levels!
@(private)
foliage_dilate_edges :: proc(rgba, nrm: []u8, size: int) {
	count := size * size
	queue := make([]int, count)
	filled := make([]bool, count)
	defer delete(queue)
	defer delete(filled)

	head, tail := 0, 0
	for i in 0 ..< count {
		if rgba[i * 4 + 3] >= 8 {
			filled[i] = true
			queue[tail] = i
			tail += 1
		}
	}
	if tail == 0 || tail == count {
		return
	}

	dx := [4]int{-1, 1, 0, 0}
	dy := [4]int{0, 0, -1, 1}

	for head < tail {
		src := queue[head]
		head += 1
		x := src % size
		y := src / size
		s := src * 4

		for k in 0 ..< 4 {
			nx := x + dx[k]
			ny := y + dy[k]
			if nx < 0 || nx >= size || ny < 0 || ny >= size {
				continue
			}
			dst := ny * size + nx
			if filled[dst] {
				continue
			}
			filled[dst] = true
			queue[tail] = dst
			tail += 1

			d := dst * 4
			// Copy RGB only — leave rgba[d+3] (alpha) 100% untouched!
			rgba[d + 0] = rgba[s + 0]
			rgba[d + 1] = rgba[s + 1]
			rgba[d + 2] = rgba[s + 2]
			// Propagate nearest surface normal + SSS + AO so bilinear edge taps stay clean
			nrm[d + 0] = nrm[s + 0]
			nrm[d + 1] = nrm[s + 1]
			nrm[d + 2] = nrm[s + 2]
			nrm[d + 3] = nrm[s + 3]
		}
	}
}

// ---------------------------------------------------------------------------
// Shared Painterly Foliage Canvas & Botanical Rasterization Primitives
// ---------------------------------------------------------------------------

@(private)
fol_canvas_init :: proc() -> Fol_Canvas {
	c := Fol_Canvas{
		r   = make([]f32, FOL_TEX_PIXELS),
		g   = make([]f32, FOL_TEX_PIXELS),
		b   = make([]f32, FOL_TEX_PIXELS),
		a   = make([]f32, FOL_TEX_PIXELS),
		nx  = make([]f32, FOL_TEX_PIXELS),
		ny  = make([]f32, FOL_TEX_PIXELS),
		sss = make([]f32, FOL_TEX_PIXELS),
		ao  = make([]f32, FOL_TEX_PIXELS),
	}
	for i in 0 ..< FOL_TEX_PIXELS {
		c.ao[i] = 0.85
	}
	return c
}

@(private)
fol_canvas_destroy :: proc(c: ^Fol_Canvas) {
	delete(c.r)
	delete(c.g)
	delete(c.b)
	delete(c.a)
	delete(c.nx)
	delete(c.ny)
	delete(c.sss)
	delete(c.ao)
}

@(private)
fol_pack_canvas :: proc(c: ^Fol_Canvas, albedo_m0, normal_m0: []u8) {
	for i in 0 ..< FOL_TEX_PIXELS {
		j := i * 4
		albedo_m0[j + 0] = mat_byte(c.r[i])
		albedo_m0[j + 1] = mat_byte(c.g[i])
		albedo_m0[j + 2] = mat_byte(c.b[i])
		albedo_m0[j + 3] = mat_byte(c.a[i])

		nx := c.nx[i]
		ny := c.ny[i]
		len2 := nx * nx + ny * ny
		if len2 > 0.86 {
			sc := math.sqrt(0.86 / len2)
			nx *= sc
			ny *= sc
		}
		normal_m0[j + 0] = mat_byte(0.5 + 0.5 * nx)
		normal_m0[j + 1] = mat_byte(0.5 + 0.5 * ny)
		normal_m0[j + 2] = mat_byte(tex_clamp_range(c.sss[i], 0.0, 0.95))
		normal_m0[j + 3] = mat_byte(tex_clamp_range(c.ao[i], 0.45, 1.0))
	}
}

@(private)
fol_blend_pixel :: #force_inline proc(
	c: ^Fol_Canvas,
	x, y: int,
	r, g, b, a, nx, ny, sss, ao: f32,
) {
	if a <= 0.001 { return }
	idx := y * FOL_TEX_SIZE + x
	old_a := c.a[idx]
	if a >= 0.999 || old_a <= 0.001 {
		c.r[idx]   = r
		c.g[idx]   = g
		c.b[idx]   = b
		c.nx[idx]  = nx
		c.ny[idx]  = ny
		c.sss[idx] = sss
		c.ao[idx]  = ao
		c.a[idx]   = (a >= 0.999) ? 1.0 : a
		return
	}
	inv_a := 1.0 - a
	out_a := a + old_a * inv_a
	inv_out := 1.0 / out_a
	w_old := old_a * inv_a
	c.r[idx]   = (r * a + c.r[idx] * w_old) * inv_out
	c.g[idx]   = (g * a + c.g[idx] * w_old) * inv_out
	c.b[idx]   = (b * a + c.b[idx] * w_old) * inv_out
	c.nx[idx]  = (nx * a + c.nx[idx] * w_old) * inv_out
	c.ny[idx]  = (ny * a + c.ny[idx] * w_old) * inv_out
	c.sss[idx] = (sss * a + c.sss[idx] * w_old) * inv_out
	c.ao[idx]  = (ao * a + c.ao[idx] * w_old) * inv_out
	c.a[idx]   = out_a
}

// Soft contact occlusion darkened ONLY onto already-painted deeper foliage (never touches empty background).
@(private)
fol_cast_ao_disc :: proc(c: ^Fol_Canvas, cx, cy, rad, strength: f32) {
	x0 := max(0, int(math.floor(cx - rad)))
	x1 := min(FOL_TEX_SIZE - 1, int(math.ceil(cx + rad)))
	y0 := max(0, int(math.floor(cy - rad)))
	y1 := min(FOL_TEX_SIZE - 1, int(math.ceil(cy + rad)))
	inv_r := 1.0 / max(rad, 1.0)
	r2 := rad * rad

	for y in y0 ..= y1 {
		dy := f32(y) + 0.5 - cy
		dy2 := dy * dy
		row := y * FOL_TEX_SIZE
		for x in x0 ..= x1 {
			idx := row + x
			if c.a[idx] <= 0.02 { continue }
			dx := f32(x) + 0.5 - cx
			d2 := dx * dx + dy2
			if d2 >= r2 { continue }
			f := 1.0 - math.sqrt(d2) * inv_r
			s := f * f * strength
			c.r[idx]  *= (1.0 - s * 0.30)
			c.g[idx]  *= (1.0 - s * 0.28)
			c.b[idx]  *= (1.0 - s * 0.22)
			c.ao[idx]  = max(0.45, c.ao[idx] * (1.0 - s * 0.32))
		}
	}
}

// Analytic curved tapered capsule primitive with cylindrical 3D cross-section normals.
// Used for gnarled pine twigs, individual pine needles, maple branches, bamboo culms & silvergrass awns.
@(private)
fol_draw_curved_stroke :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	ax, ay, bx, by: f32,
	bend: f32,
	r0, r1: f32,
	c0, c1: [3]f32,
	sss0, sss1, ao0, ao1: f32,
	bark_tex: bool,
	seed: u32,
) {
	dx := bx - ax
	dy := by - ay
	seg_len := math.sqrt(dx * dx + dy * dy)
	if seg_len < 0.25 { return }
	inv_l := 1.0 / seg_len
	ex := dx * inv_l
	ey := dy * inv_l
	px := -ey
	py := ex

	mx := (ax + bx) * 0.5 + px * bend
	my := (ay + by) * 0.5 + py * bend
	max_r := max(r0, r1) + 2.0

	x0 := max(0, int(math.floor(min(min(ax, bx), mx) - max_r)))
	x1 := min(FOL_TEX_SIZE - 1, int(math.ceil(max(max(ax, bx), mx) + max_r)))
	y0 := max(0, int(math.floor(min(min(ay, by), my) - max_r)))
	y1 := min(FOL_TEX_SIZE - 1, int(math.ceil(max(max(ay, by), my) + max_r)))

	u_pad := max_r * inv_l
	w_lim := max(r0, r1) + 1.15
	w_lim2 := w_lim * w_lim

	for y in y0 ..= y1 {
		py_f := f32(y) + 0.5 - ay
		for x in x0 ..= x1 {
			px_f := f32(x) + 0.5 - ax
			u := (px_f * ex + py_f * ey) * inv_l
			if u < -u_pad || u > 1.0 + u_pad { continue }

			t := tex_clamp01(u)
			curve_off := 4.0 * bend * t * (1.0 - t)
			lat_d := (px_f * px + py_f * py) - curve_off
			if math.abs(lat_d) > w_lim { continue }

			end_d := (u < 0.0) ? (-u * seg_len) : ((u > 1.0) ? ((u - 1.0) * seg_len) : f32(0.0))
			dist2 := lat_d * lat_d + end_d * end_d
			if dist2 >= w_lim2 { continue }

			w := tex_lerp(r0, r1, t)
			if bark_tex {
				// Subtle gnarled bark roughness along woody twigs
				bn := fast_noise(lat, (f32(x) + 0.5) * 0.06, (f32(y) + 0.5) * 0.06, 32, 32, seed)
				w *= 0.86 + 0.28 * bn
			}

			bound := w + 0.65
			if dist2 >= bound * bound { continue }
			dist := math.sqrt(dist2)
			alpha := tex_clamp01(w + 0.55 - dist)
			if alpha <= 0.001 { continue }

			frac_lat := tex_clamp_range(lat_d / max(w, 0.45), -1.0, 1.0)
			ridge := math.sqrt(max(0.0, 1.0 - frac_lat * frac_lat))

			// Cylindrical cross-section normal + gentle sunlit tip pitch
			nx := px * frac_lat * 0.66 + ex * (0.14 - 0.10 * t)
			ny := py * frac_lat * 0.66 + ey * (0.14 - 0.10 * t)

			cr := tex_lerp(c0[0], c1[0], t)
			cg := tex_lerp(c0[1], c1[1], t)
			cb := tex_lerp(c0[2], c1[2], t)

			if bark_tex {
				// Scaly cedar-bark ridge highlights & longitudinal fissure shading
				grain := fast_noise(lat, u * 16.0, frac_lat * 4.0 + 8.0, 16, 16, seed + 17)
				shade := (0.76 + 0.34 * ridge) * (0.86 + 0.28 * grain)
				// Warm upper-left sunlit rim on gnarled bark
				sun_rim := tex_clamp01(-frac_lat * 0.5 + 0.5) * ridge
				cr = cr * shade + 0.08 * sun_rim
				cg = cg * shade + 0.055 * sun_rim
				cb = cb * shade + 0.03 * sun_rim
			} else {
				// Crisp cylindrical needle/blade volume highlight along centerline
				shade := 0.85 + 0.20 * ridge
				cr *= shade
				cg *= shade
				cb *= shade
			}

			sss := tex_lerp(sss0, sss1, t) * (0.85 + 0.15 * ridge)
			ao := tex_lerp(ao0, ao1, t) * (0.90 + 0.10 * ridge)
			fol_blend_pixel(c, x, y, tex_clamp01(cr), tex_clamp01(cg), tex_clamp01(cb), alpha, nx, ny, sss, ao)
		}
	}
}

// ---------------------------------------------------------------------------
// Layer 0: Huangshan Chinese Pine Needle Bough Cluster (y=0 root -> y=511 tip)
// ---------------------------------------------------------------------------

// Small sculpted ovoid Chinese mountain pine cone (imbricated woody scales catching sunlit ochre).
@(private)
fol_draw_pine_cone :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	cx, cy, len_px, wid_px, angle: f32,
	seed: u32,
) {
	ca := math.cos(angle)
	sa := math.sin(angle)
	px := -sa
	py := ca
	rad := max(len_px, wid_px) + 3.0
	x0 := max(4, int(math.floor(cx - rad)))
	x1 := min(FOL_TEX_SIZE - 5, int(math.ceil(cx + rad)))
	y0 := max(4, int(math.floor(cy - rad)))
	y1 := min(FOL_TEX_SIZE - 5, int(math.ceil(cy + rad)))

	inv_l := 1.0 / max(len_px, 1.0)
	inv_w := 1.0 / max(wid_px, 1.0)

	for y in y0 ..= y1 {
		dy := f32(y) + 0.5 - cy
		for x in x0 ..= x1 {
			dx := f32(x) + 0.5 - cx
			// u along cone axis (-1 base .. +1 apex), v across cone width (-1 .. +1)
			u := (dx * ca + dy * sa) * inv_l
			v := (dx * px + dy * py) * inv_w
			if u < -1.15 || u > 1.15 || v < -1.15 || v > 1.15 { continue }

			// Slight egg-shaped pine-cone taper (fuller near base, gently pointed toward apex)
			taper := 1.0 - 0.16 * u
			vu := v / max(taper, 0.55)
			q := math.sqrt(u * u + vu * vu)
			alpha := tex_clamp01((1.0 - q) * min(len_px, wid_px) + 0.55)
			if alpha <= 0.001 { continue }

			// Diagonal crisscross imbricated diamond scale relief
			s1 := (u * 3.8 + vu * 2.5 + 8.0)
			s2 := (u * 3.8 - vu * 2.5 + 8.0)
			f1 := s1 - math.floor(s1)
			f2 := s2 - math.floor(s2)
			scale_lip := tex_smoothstep(0.14, 0.52, min(f1, f2))
			scale_rim := tex_smoothstep(0.58, 0.90, (f1 + f2) * 0.5)
			grain := (fast_noise(lat, (f32(x) + 0.5) * 0.12, (f32(y) + 0.5) * 0.12, 32, 32, seed) - 0.5) * 0.08

			dome := math.sqrt(max(0.0, 1.0 - min(1.0, q * q)))
			// Deep umber scale gaps -> warm cedar body -> sunlit ochre scale umbos
			cr := tex_lerp(0.16, 0.36, scale_lip) + scale_rim * 0.18 + grain
			cg := tex_lerp(0.09, 0.22, scale_lip) + scale_rim * 0.13 + grain * 0.7
			cb := tex_lerp(0.05, 0.12, scale_lip) + scale_rim * 0.07 + grain * 0.4
			shade := 0.72 + 0.36 * dome
			cr *= shade
			cg *= shade
			cb *= shade

			nx := (ca * u * 0.45 + px * vu * 0.65)
			ny := (sa * u * 0.45 + py * vu * 0.65)
			ao := 0.50 + 0.28 * dome * scale_lip
			fol_blend_pixel(c, x, y, tex_clamp01(cr), tex_clamp01(cg), tex_clamp01(cb), alpha, nx, ny, 0.06, ao)
		}
	}
}

@(private)
gen_fol_layer_pine :: proc(c: ^Fol_Canvas, lat: []f32) {
	wood_dk := [3]f32{0.18, 0.11, 0.07}
	wood_lt := [3]f32{0.39, 0.26, 0.15}

	// 1. Slightly fuller gnarled Huangshan crooked woody main bough anchored cleanly at y=0 root -> tip (252, 420)
	spine := [6][2]f32{
		{256,   4},
		{243,  90},
		{270, 176},
		{242, 262},
		{264, 344},
		{252, 418},
	}
	spine_r := [6]f32{9.2, 7.2, 5.6, 4.3, 3.0, 1.7}
	for i in 0 ..< 5 {
		fol_draw_curved_stroke(
			c, lat,
			spine[i][0], spine[i][1], spine[i + 1][0], spine[i + 1][1],
			((i & 1) == 0) ? 6.4 : -6.4,
			spine_r[i], spine_r[i + 1],
			wood_dk, wood_lt, 0.04, 0.06, 0.47, 0.62, true, u32(1001 + i * 13),
		)
	}

	// Asymmetric gnarled lateral sub-twigs & sturdy woody forks supporting outer Huangshan cloud pads
	Sub_Branch :: struct { ax, ay, mx, my, bx, by, r0, r1: f32 }
	subs := [10]Sub_Branch{
		{246,  82, 178, 114, 106, 142, 5.2, 1.5},
		{252,  96, 332, 124, 404, 150, 5.0, 1.5},
		{258, 146, 198, 176, 134, 198, 4.0, 1.4},
		{266, 156, 326, 184, 386, 206, 3.9, 1.4},
		{262, 178, 174, 210,  86, 236, 4.6, 1.4},
		{268, 192, 350, 222, 426, 248, 4.5, 1.4},
		{246, 260, 170, 300, 104, 342, 3.9, 1.3},
		{256, 274, 342, 312, 408, 352, 3.8, 1.3},
		{260, 342, 204, 382, 158, 406, 2.9, 1.2},
		{258, 350, 314, 386, 354, 412, 2.8, 1.2},
	}
	for sb, idx in subs {
		rm := (sb.r0 + sb.r1) * 0.56
		fol_draw_curved_stroke(c, lat, sb.ax, sb.ay, sb.mx, sb.my, 4.4, sb.r0, rm, wood_dk, wood_lt, 0.04, 0.06, 0.49, 0.60, true, u32(1101 + idx * 17))
		fol_draw_curved_stroke(c, lat, sb.mx, sb.my, sb.bx, sb.by, -3.8, rm, sb.r1, wood_dk, wood_lt, 0.05, 0.07, 0.54, 0.64, true, u32(1151 + idx * 17))
	}

	// Short gnarled woody junction spurs grounding the inner forks
	fol_draw_curved_stroke(c, lat, 248, 128, 226, 154, -2.5, 3.2, 1.5, wood_dk, wood_lt, 0.04, 0.06, 0.48, 0.58, true, 1211)
	fol_draw_curved_stroke(c, lat, 264, 212, 290, 236,  2.5, 2.9, 1.4, wood_dk, wood_lt, 0.04, 0.06, 0.48, 0.58, true, 1223)

	// 2. 36 Lush Overlapping Semicircular Pine Needle Fan Rosettes (~1,656 curved needles across 4 depth tiers!)
	// Rich layered Huangshan cloud-pad cushions:
	//   Tier 0 = deep cool-pine shadow core (10 rosettes)
	//   Tier 1 = rich malachite structural mid-layer (10 rosettes)
	//   Tier 2 = lush jade-emerald upper-mid layer (9 rosettes)
	//   Tier 3 = sunlit olive-jade outer shoots (7 rosettes)
	Pine_Rosette :: struct {
		cx, cy:   f32,
		base_ang: f32,
		arc_span: f32,
		len_px:   f32,
		needles:  int,
		tier:     int,
	}

	rosettes := [37]Pine_Rosette{
		// Tier 0: 10 back recessed deep cool-pine shadow core rosettes knitting inner boughs
		{182, 112, 2.06, 3.24, 76, 46, 0},
		{330, 120, 1.08, 3.24, 76, 46, 0},
		{254, 132, 1.57, 3.32, 78, 48, 0},
		{150, 184, 2.14, 3.18, 76, 46, 0},
		{364, 192, 1.00, 3.18, 76, 46, 0},
		{248, 206, 1.57, 3.28, 78, 48, 0},
		{180, 262, 1.96, 3.18, 76, 46, 0},
		{336, 270, 1.18, 3.18, 76, 46, 0},
		{254, 294, 1.57, 3.24, 76, 46, 0},
		{256, 366, 1.57, 3.14, 74, 46, 0},

		// Tier 1: 11 lower-mid rich malachite rosettes filling outer branches & sweeping flanks
		{102, 142, 2.36, 2.98, 75, 46, 1},
		{408, 150, 0.78, 2.98, 75, 46, 1},
		{ 84, 232, 2.28, 3.00, 78, 46, 1},
		{428, 244, 0.86, 3.00, 78, 46, 1},
		{136, 292, 2.12, 2.96, 76, 46, 1},
		{378, 302, 1.02, 2.96, 76, 46, 1},
		{106, 348, 2.08, 2.94, 75, 46, 1},
		{406, 356, 1.06, 2.94, 75, 46, 1},
		{194, 338, 1.84, 2.98, 74, 46, 1},
		{320, 344, 1.30, 2.98, 74, 46, 1},
		{152, 134, 2.18, 2.90, 70, 44, 1},

		// Tier 2: 9 upper-mid lush jade-emerald rosettes bridging flanks & asymmetric crown shoulders
		{140, 190, 2.10, 2.90, 72, 46, 2},
		{372, 198, 1.04, 2.90, 72, 46, 2},
		{212, 166, 1.84, 2.94, 72, 46, 2},
		{304, 174, 1.30, 2.94, 72, 46, 2},
		{124, 252, 2.16, 2.90, 72, 46, 2},
		{390, 260, 0.98, 2.90, 72, 46, 2},
		{254, 246, 1.57, 2.98, 74, 46, 2},
		{150, 392, 1.88, 2.86, 70, 44, 2},
		{362, 396, 1.26, 2.86, 70, 44, 2},

		// Tier 3: 7 front sunlit olive-jade outer shoots (subtle natural asymmetry across upper terrace!)
		{186, 224, 1.88, 2.80, 68, 44, 3},
		{328, 232, 1.26, 2.80, 68, 44, 3},
		{202, 314, 1.82, 2.84, 70, 44, 3},
		{312, 322, 1.32, 2.84, 70, 44, 3},
		{254, 344, 1.57, 2.88, 70, 46, 3},
		{196, 408, 1.76, 2.76, 68, 44, 3},
		{316, 416, 1.38, 2.76, 68, 44, 3},
	}

	// Render Tier 0 back shadow core first, then tuck 3 artisanal pine-cone accents at woody forks,
	// then render Tiers 1..3 so cones peek organically from within the lush pine cloud pads!
	draw_pine_rosette := proc(c: ^Fol_Canvas, lat: []f32, ros: Pine_Rosette, ri: int, wood_dk, wood_lt: [3]f32) {
		if ros.tier >= 1 {
			ao_str: f32
			switch ros.tier {
			case 1: ao_str = 0.28
			case 2: ao_str = 0.36
			case:   ao_str = 0.44
			}
			fol_cast_ao_disc(c, ros.cx, ros.cy - 4.0, ros.len_px * 0.62, ao_str)
		}

		base_c, tip_c: [3]f32
		ao_lo, ao_hi, sss_lo, sss_hi: f32
		switch ros.tier {
		case 0:
			// Deep cool blue-pine shadow core
			base_c = {0.052, 0.160, 0.148}
			tip_c  = {0.145, 0.305, 0.238}
			ao_lo, ao_hi = 0.45, 0.66
			sss_lo, sss_hi = 0.30, 0.48
		case 1:
			// Rich Sichuan malachite mid-layer
			base_c = {0.078, 0.232, 0.190}
			tip_c  = {0.252, 0.460, 0.295}
			ao_lo, ao_hi = 0.54, 0.82
			sss_lo, sss_hi = 0.40, 0.64
		case 2:
			// Lush jade-emerald upper-mid layer
			base_c = {0.108, 0.292, 0.218}
			tip_c  = {0.375, 0.562, 0.315}
			ao_lo, ao_hi = 0.62, 0.92
			sss_lo, sss_hi = 0.48, 0.76
		case:
			// Sunlit olive-jade outer shoots
			base_c = {0.150, 0.358, 0.242}
			tip_c  = {0.540, 0.675, 0.338}
			ao_lo, ao_hi = 0.72, 1.00
			sss_lo, sss_hi = 0.56, 0.88
		}

		for ni in 0 ..< ros.needles {
			h0 := tex_hash01(u32(ri * 83 + ni), 1, 1301)
			h1 := tex_hash01(u32(ri * 83 + ni), 2, 1307)
			h2 := tex_hash01(u32(ri * 83 + ni), 3, 1319)
			h3 := tex_hash01(u32(ri * 83 + ni), 4, 1327)

			frac_u := (f32(ni) + 0.5) / f32(ros.needles) - 0.5
			ang := ros.base_ang + frac_u * ros.arc_span + (h0 - 0.5) * 0.15

			// Three interleaved fascicle lengths (dense inner collar + lush mid body + crisp feathery perimeter tips)
			crest := 0.80 + 0.20 * math.cos(frac_u * math.PI)
			rem := ni % 3
			len_scale: f32
			r_root: f32
			if rem == 0 {
				len_scale = 0.49 + 0.24 * h1
				r_root = 2.28 + 0.35 * h2
			} else if rem == 1 {
				len_scale = 0.75 + 0.26 * h1
				r_root = 2.11 + 0.33 * h2
			} else {
				len_scale = 0.91 + 0.26 * h1
				r_root = 1.99 + 0.33 * h2
			}
			nlen := ros.len_px * crest * len_scale

			ca := math.cos(ang)
			sa := math.sin(ang)
			ox := ros.cx + (h2 - 0.5) * 4.8
			oy := ros.cy + (h0 - 0.5) * 4.8
			tx := clamp(ox + ca * nlen, 10.0, 501.0)
			ty := clamp(oy + sa * nlen, 10.0, 501.0)

			bend := (frac_u * 6.8) + (h2 - 0.5) * 4.4

			warm := (h3 - 0.42) * 0.14
			nc0 := [3]f32{
				tex_clamp01(base_c[0] + warm * 0.22),
				tex_clamp01(base_c[1] + warm * 0.18),
				tex_clamp01(base_c[2] - warm * 0.10),
			}
			nc1 := [3]f32{
				tex_clamp01(tip_c[0] + warm * 0.92),
				tex_clamp01(tip_c[1] + warm * 0.62),
				tex_clamp01(tip_c[2] - warm * 0.24),
			}

			r_tip := 0.55 + 0.14 * h1
			fol_draw_curved_stroke(
				c, lat,
				ox, oy, tx, ty,
				bend, r_root, r_tip,
				nc0, nc1, sss_lo, sss_hi, ao_lo, ao_hi, false, u32(ri * 97 + ni),
			)
		}

		// Tiny dark woody pine-fascicle sheath dot grounding the rosette hub
		fol_draw_curved_stroke(
			c, lat,
			ros.cx - math.cos(ros.base_ang) * 4.5, ros.cy - math.sin(ros.base_ang) * 4.5,
			ros.cx + math.cos(ros.base_ang) * 2.5, ros.cy + math.sin(ros.base_ang) * 2.5,
			0.0, 3.4, 2.2,
			wood_dk, wood_lt, 0.05, 0.08, 0.46, 0.56, false, u32(1900 + ri),
		)
	}

	// Pass A: Tier 0 back shadow core
	for ri in 0 ..< 10 {
		draw_pine_rosette(c, lat, rosettes[ri], ri, wood_dk, wood_lt)
	}
	// Pass B: Artisanal Huangshan pine-cone accents nestled snugly at woody forks
	fol_draw_pine_cone(c, lat, 224.0, 150.0, 11.5, 7.6, -2.35, 1801)
	fol_draw_pine_cone(c, lat, 290.0, 234.0, 10.8, 7.2, -0.78, 1811)
	// Pass C: Tiers 1..2 mid & upper-mid malachite cloud pads
	for ri in 10 ..< 30 {
		draw_pine_rosette(c, lat, rosettes[ri], ri, wood_dk, wood_lt)
	}
	// Small upper-fork pine cone tucked neatly along the upper-left woody branch
	fol_draw_pine_cone(c, lat, 238.0, 304.0, 9.5, 6.4, -2.22, 1823)
	// Pass D: Tier 3 sunlit olive-jade outer shoots + apex summit rosette (38 total rosettes!)
	for ri in 30 ..< 37 {
		draw_pine_rosette(c, lat, rosettes[ri], ri, wood_dk, wood_lt)
	}
	apex_ros := Pine_Rosette{254, 434, 1.59, 2.70, 66, 46, 3}
	draw_pine_rosette(c, lat, apex_ros, 37, wood_dk, wood_lt)
}

// ---------------------------------------------------------------------------
// Layer 1: Autumn Crimson/Vermilion/Gold Chinese Maple Branch (y=0 root -> y=511 tip)
// ---------------------------------------------------------------------------

// Evaluate a crisp 5-lobed palmate Chinese maple leaf (Acer palmatum) in normalized local space:
// petiole junction at (0, 0), central lobe extends toward +Y (length = 1.0).
// Returns: signed interior distance d, primary+lateral vein intensity, and lobe cross-fold normal & relief.
@(private)
maple_leaf_eval :: #force_inline proc(
	lx, ly: f32,
	lobe_cos, lobe_sin: [5]f32,
	lobe_len: [5]f32,
	lobe_wid: [5]f32,
	asym: f32,
) -> (best_d, vein, fold_u, fold_v, along_t: f32) {
	best_d = -10.0

	for i in 0 ..< 5 {
		cc := lobe_cos[i]
		ss := lobe_sin[i]
		// Project local (lx, ly) into lobe frame: v along lobe axis, u across lobe width
		u := lx * cc - ly * ss
		v := lx * ss + ly * cc

		llen := lobe_len[i]
		t := tex_clamp01(v / llen)

		// Pinched basal sinus -> graceful lanceolate shoulder -> razor-pointed acuminate apex
		sin_t := math.sin(math.PI * t)
		shoulder := 0.22 + 0.78 * tex_smoothstep(0.0, 0.24, t)
		taper := 1.28 - 0.68 * t
		half_w := lobe_wid[i] * sin_t * shoulder * taper

		// Fine botanical double-serration teeth along outer 70% of each lobe margin
		tooth_env := tex_smoothstep(0.18, 0.42, t) * (1.0 - tex_smoothstep(0.86, 1.0, t))
		tooth := 0.015 * math.sin(38.0 * t + f32(i) * 1.9 + asym * 3.0) * tooth_env

		// Soft base overlap at palmate hub (allow small negative v near hub for smooth union)
		d_side := (half_w + tooth) - math.abs(u)
		d_len  := min(v + 0.055, llen - v)
		d := min(d_side, d_len)

		if d > best_d {
			best_d = d
			along_t = t

			// Crisp central primary vein + delicate chevron lateral veins branching at ~44 deg
			v_main := tex_clamp01(1.0 - math.abs(u) / (0.016 * (1.0 - 0.45 * t))) * (1.0 - t * 0.85)
			chev_phase := (v * 11.5 - math.abs(u) * 12.0)
			chev_frac := math.abs(chev_phase - math.floor(chev_phase + 0.5))
			v_lat := tex_clamp01(1.0 - chev_frac / 0.12) * tex_smoothstep(0.12, 0.28, t) * (1.0 - tex_smoothstep(0.75, 0.96, t)) * 0.48
			vein = max(v_main, v_lat)

			// Subtle V-fold normal across each lobe ridge (rotated back to local leaf frame)
			n_across := tex_clamp_range(u / max(half_w, 0.03), -1.0, 1.0)
			fold_u = cc * n_across
			fold_v = -ss * n_across
		}
	}

	// Small organic palmate hub fill uniting the 5 lobe bases cleanly at the petiole
	hub_d := 0.135 - math.sqrt(lx * lx + (ly - 0.09) * (ly - 0.09))
	if hub_d > best_d {
		best_d = hub_d
		vein = max(vein, 0.45)
	}
	return
}

@(private)
fol_draw_maple_leaf :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	px, py, length_px, rot: f32,
	col_base, col_mid, col_tip, col_vein: [3]f32,
	tier: int,
	seed: u32,
) {
	// Precompute per-leaf organic lobe angles, lengths & widths ONCE outside pixel loop
	asym := (tex_hash01(seed, 1, 2101) - 0.5) * 0.12
	base_angs := [5]f32{-1.38, -0.69, 0.0, 0.69, 1.38}
	base_lens := [5]f32{0.58, 0.86, 1.00, 0.85, 0.56}
	base_wids := [5]f32{0.155, 0.185, 0.205, 0.185, 0.155}

	lobe_cos, lobe_sin, lobe_len, lobe_wid: [5]f32
	for i in 0 ..< 5 {
		jit_a := (tex_hash01(seed, u32(i + 10), 2111) - 0.5) * 0.08 + asym * 0.35
		jit_l := 0.94 + tex_hash01(seed, u32(i + 20), 2113) * 0.12
		a := base_angs[i] + jit_a
		lobe_cos[i] = math.cos(a)
		lobe_sin[i] = math.sin(a)
		lobe_len[i] = base_lens[i] * jit_l
		lobe_wid[i] = base_wids[i]
	}

	cr := math.cos(rot)
	sr := math.sin(rot)
	inv_len := 1.0 / max(length_px, 1.0)

	// Per-leaf subtle 3D plane tilt so adjacent overlapping leaves catch sunlight on distinct planes!
	tilt_x := (tex_hash01(seed, 31, 2131) - 0.5) * 0.52
	tilt_y := (tex_hash01(seed, 32, 2137) - 0.5) * 0.42

	// Cast soft contact shadow onto already-painted deeper leaves right beneath Tier 1 & Tier 2 leaves
	if tier >= 1 {
		sh_cx := px + sr * (length_px * 0.42)
		sh_cy := py + cr * (length_px * 0.42) - 5.0
		fol_cast_ao_disc(c, sh_cx, sh_cy, length_px * 0.58, (tier == 2) ? 0.38 : 0.26)
	}

	// Tight bounding box around the leaf (clamped to safe border margin)
	rad_box := length_px * 1.12 + 4.0
	cx_box := px + sr * (length_px * 0.38)
	cy_box := py + cr * (length_px * 0.38)
	x0 := max(2, int(math.floor(cx_box - rad_box)))
	x1 := min(FOL_TEX_SIZE - 3, int(math.ceil(cx_box + rad_box)))
	y0 := max(2, int(math.floor(cy_box - rad_box)))
	y1 := min(FOL_TEX_SIZE - 3, int(math.ceil(cy_box + rad_box)))

	ao_lo, ao_hi, sss_lo, sss_hi: f32
	switch tier {
	case 0:
		ao_lo, ao_hi = 0.47, 0.68
		sss_lo, sss_hi = 0.62, 0.78
	case 1:
		ao_lo, ao_hi = 0.66, 0.88
		sss_lo, sss_hi = 0.72, 0.88
	case:
		ao_lo, ao_hi = 0.82, 1.00
		sss_lo, sss_hi = 0.80, 0.95
	}

	for y in y0 ..= y1 {
		dy := f32(y) + 0.5 - py
		for x in x0 ..= x1 {
			dx := f32(x) + 0.5 - px

			// Transform into normalized leaf frame (rot=0 -> +Y central lobe)
			lx := (dx * cr - dy * sr) * inv_len
			ly := (dx * sr + dy * cr) * inv_len
			if lx < -0.92 || lx > 0.92 || ly < -0.26 || ly > 1.12 { continue }

			d, vein, fu, fv, t := maple_leaf_eval(lx, ly, lobe_cos, lobe_sin, lobe_len, lobe_wid, asym)
			alpha := tex_clamp01(d * length_px + 0.55)
			if alpha <= 0.001 { continue }

			// Painterly mineral mottled autumn pigment wash along each lobe
			n_mottle := fast_noise(lat, (f32(x) + 0.5) * 0.045, (f32(y) + 0.5) * 0.045, 32, 32, seed + 53)
			grad_t := tex_clamp01(t * 0.84 + (n_mottle - 0.5) * 0.28 + 0.08 * tex_clamp01(ly))

			pr, pg, pb: f32
			if grad_t < 0.50 {
				u2 := grad_t * 2.0
				pr = tex_lerp(col_base[0], col_mid[0], u2)
				pg = tex_lerp(col_base[1], col_mid[1], u2)
				pb = tex_lerp(col_base[2], col_mid[2], u2)
			} else {
				u2 := (grad_t - 0.50) * 2.0
				pr = tex_lerp(col_mid[0], col_tip[0], u2)
				pg = tex_lerp(col_mid[1], col_tip[1], u2)
				pb = tex_lerp(col_mid[2], col_tip[2], u2)
			}

			// Subtle crisp edge warmth & fine luminous radiating leaf veins
			edge_glow := 1.0 - tex_smoothstep(0.0, 0.055, d)
			pr = tex_lerp(pr, col_vein[0], vein * 0.42) + edge_glow * 0.04
			pg = tex_lerp(pg, col_vein[1], vein * 0.42) + edge_glow * 0.025
			pb = tex_lerp(pb, col_vein[2], vein * 0.42)

			// Rotate lobe V-fold normal into texture space + add organic per-leaf 3D tilt
			nx := (fu * cr + fv * sr) * 0.36 + tilt_x
			ny := (-fu * sr + fv * cr) * 0.36 + tilt_y

			// Thin translucent autumn leaf blades (veins slightly thicker & lower SSS)
			sss := tex_lerp(sss_lo, sss_hi, grad_t) * (1.0 - vein * 0.26)
			ao := tex_lerp(ao_lo, ao_hi, 0.35 + 0.65 * grad_t)

			fol_blend_pixel(c, x, y, tex_clamp01(pr), tex_clamp01(pg), tex_clamp01(pb), alpha, nx, ny, sss, ao)
		}
	}
}

@(private)
gen_fol_layer_maple :: proc(c: ^Fol_Canvas, lat: []f32) {
	stem_dk := [3]f32{0.19, 0.09, 0.06}
	stem_lt := [3]f32{0.35, 0.19, 0.13}
	pet_c0  := [3]f32{0.30, 0.12, 0.08}
	pet_c1  := [3]f32{0.46, 0.18, 0.11}

	// 1. Slender crooked dark lacquer-cedar maple stem entering at (256, 8) -> (260, 405)
	trunk := [5][2]f32{
		{256,   8},
		{242, 118},
		{270, 228},
		{246, 336},
		{258, 404},
	}
	tr_r := [5]f32{6.0, 4.4, 3.3, 2.3, 1.3}
	for i in 0 ..< 4 {
		fol_draw_curved_stroke(
			c, lat,
			trunk[i][0], trunk[i][1], trunk[i + 1][0], trunk[i + 1][1],
			((i & 1) == 0) ? 4.5 : -4.5,
			tr_r[i], tr_r[i + 1],
			stem_dk, stem_lt, 0.04, 0.07, 0.48, 0.62, true, u32(2001 + i * 19),
		)
	}

	// Secondary woody branchlets reaching left & right across the bough
	fol_draw_curved_stroke(c, lat, 245, 112, 168, 178,  8.0, 3.1, 1.2, stem_dk, stem_lt, 0.04, 0.07, 0.50, 0.64, true, 2041)
	fol_draw_curved_stroke(c, lat, 250, 126, 344, 198, -8.0, 3.0, 1.2, stem_dk, stem_lt, 0.04, 0.07, 0.50, 0.64, true, 2053)
	fol_draw_curved_stroke(c, lat, 262, 232, 166, 298,  7.0, 2.6, 1.1, stem_dk, stem_lt, 0.05, 0.08, 0.52, 0.66, true, 2069)
	fol_draw_curved_stroke(c, lat, 266, 244, 340, 314, -7.0, 2.5, 1.1, stem_dk, stem_lt, 0.05, 0.08, 0.52, 0.66, true, 2081)

	// 2. 16 Hand-Composed Overlapping 5-Lobed Palmate Maple Leaves (asymmetric natural spread, Back -> Mid -> Front!)
	Maple_Spec :: struct {
		ax, ay:   f32, // branch attachment point for slender petiole
		px, py:   f32, // leaf petiole base
		len_px:   f32,
		rot:      f32, // 0 = +Y tip, negative = left, positive = right
		tier:     int, // 0 = recessed deep crimson, 1 = mid vermilion/amber, 2 = foreground sunlit gold-crimson
		palette:  int, // 0..4 mineral autumn pigment blend
	}

	leaves := [16]Maple_Spec{
		// Tier 0: 4 recessed deep oxide-crimson & crimson-lacquer shadow leaves
		{245, 110, 212, 124, 120, -1.16, 0, 0},
		{252, 124, 302, 144, 124,  1.14, 0, 0},
		{248, 228, 192, 248, 128, -0.80, 0, 1},
		{268, 244, 322, 266, 124,  0.84, 0, 0},

		// Tier 1: 7 vibrant crimson-lacquer, vermilion-cinnabar & burnt-amber canopy leaves
		{186, 162, 152, 176, 118, -1.04, 1, 1},
		{332, 188, 362, 204, 118,  1.02, 1, 2},
		{182, 286, 148, 302, 118, -0.70, 1, 2},
		{326, 302, 354, 318, 118,  0.66, 1, 3},
		{262, 206, 246, 222, 126, -0.16, 1, 2},
		{254, 296, 274, 312, 124,  0.20, 1, 3},
		{340, 202, 378, 248, 102,  1.24, 1, 3},

		// Tier 2: 5 foreground sunlit vermilion, burnt-amber & imperial-gold crown leaves
		{220, 122, 194, 138, 108, -0.60, 2, 3},
		{288, 134, 314, 150, 112,  0.58, 2, 2},
		{246, 336, 212, 354, 116, -0.36, 2, 3},
		{256, 346, 298, 362, 114,  0.38, 2, 4},
		{258, 384, 254, 392, 102, -0.05, 2, 4},
	}

	// Mineral autumn pigment palette triplets (base, mid, tip, vein)
	pal_base := [5][3]f32{
		{0.34, 0.055, 0.045}, // 0: deep oxide maroon
		{0.48, 0.075, 0.050}, // 1: deep crimson lacquer
		{0.62, 0.110, 0.055}, // 2: crimson -> cinnabar
		{0.72, 0.175, 0.060}, // 3: vermilion -> burnt amber
		{0.78, 0.285, 0.065}, // 4: amber -> imperial gold
	}
	pal_mid := [5][3]f32{
		{0.54, 0.085, 0.055},
		{0.72, 0.145, 0.060},
		{0.84, 0.235, 0.070},
		{0.91, 0.380, 0.085},
		{0.94, 0.565, 0.125},
	}
	pal_tip := [5][3]f32{
		{0.66, 0.130, 0.065},
		{0.83, 0.250, 0.075},
		{0.92, 0.420, 0.105},
		{0.96, 0.630, 0.165},
		{0.97, 0.785, 0.245},
	}
	pal_vein := [5][3]f32{
		{0.70, 0.24, 0.12},
		{0.85, 0.38, 0.14},
		{0.94, 0.56, 0.18},
		{0.98, 0.74, 0.26},
		{0.99, 0.86, 0.38},
	}

	// Draw slender petioles connecting each leaf cleanly to the branch, then paint leaf in back-to-front order
	for lf, li in leaves {
		fol_draw_curved_stroke(
			c, lat,
			lf.ax, lf.ay, lf.px, lf.py,
			((li & 1) == 0) ? 2.8 : -2.8,
			1.5, 1.0,
			pet_c0, pet_c1, 0.08, 0.14, 0.52, 0.66, false, u32(2300 + li),
		)
		p := lf.palette
		fol_draw_maple_leaf(
			c, lat,
			lf.px, lf.py, lf.len_px, lf.rot,
			pal_base[p], pal_mid[p], pal_tip[p], pal_vein[p],
			lf.tier, u32(2500 + li * 37),
		)
	}
}

// ---------------------------------------------------------------------------
// Layer 2: Airy Calligraphic Chinese Bamboo Leaf Spray (y=0 root -> y=511 tip)
// ---------------------------------------------------------------------------
@(private)
bamboo_stem_pt :: #force_inline proc(t: f32) -> (f32, f32) {
	// Graceful arching mo-zhu stem rooted at (256, 8) curving toward (284, 434)
	x := 256.0 - 40.0 * math.sin(t * 2.55) + 52.0 * t * t
	y := 8.0 + 426.0 * t
	return x, y
}

@(private)
fol_draw_bamboo_leaf :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	ax, ay, bx, by: f32,
	bend, width_px: f32,
	col_base, col_mid, col_tip: [3]f32,
	tier: int,
	seed: u32,
) {
	dx := bx - ax
	dy := by - ay
	seg_len := math.sqrt(dx * dx + dy * dy)
	if seg_len < 4.0 { return }
	inv_l := 1.0 / seg_len
	ex := dx * inv_l
	ey := dy * inv_l
	px := -ey
	py := ex

	// Tight bounding box including quadratic arch apex
	mx := (ax + bx) * 0.5 + px * bend
	my := (ay + by) * 0.5 + py * bend
	pad := width_px * 1.15 + 4.0
	x0 := max(2, int(math.floor(min(min(ax, bx), mx) - pad)))
	x1 := min(FOL_TEX_SIZE - 3, int(math.ceil(max(max(ax, bx), mx) + pad)))
	y0 := max(2, int(math.floor(min(min(ay, by), my) - pad)))
	y1 := min(FOL_TEX_SIZE - 3, int(math.ceil(max(max(ay, by), my) + pad)))

	if tier == 2 {
		fol_cast_ao_disc(c, mx, my - 3.0, width_px * 1.6, 0.24)
	}

	tilt_x := (tex_hash01(seed, 1, 3109) - 0.5) * 0.42
	tilt_y := (tex_hash01(seed, 2, 3119) - 0.5) * 0.36
	ao_lo, ao_hi, sss_lo, sss_hi: f32
	switch tier {
	case 0:
		ao_lo, ao_hi = 0.50, 0.70
		sss_lo, sss_hi = 0.62, 0.78
	case 1:
		ao_lo, ao_hi = 0.70, 0.90
		sss_lo, sss_hi = 0.74, 0.88
	case:
		ao_lo, ao_hi = 0.84, 1.00
		sss_lo, sss_hi = 0.82, 0.95
	}

	for y in y0 ..= y1 {
		qy := f32(y) + 0.5 - ay
		for x in x0 ..= x1 {
			qx := f32(x) + 0.5 - ax
			t := (qx * ex + qy * ey) * inv_l
			if t <= 0.0 || t >= 1.0 { continue }

			// Curved longitudinal blade centerline
			curve := 4.0 * bend * t * (1.0 - t)
			lat_y := (qx * px + qy * py) - curve

			// Authentic calligraphic bamboo lanceolate silhouette:
			// crisp petiole entry -> loaded brush belly around t=0.26 -> razor-fine swept tip
			half_w := width_px * 2.48 * math.sqrt(t) * (1.0 - t) * (1.0 - 0.18 * t)
			abs_y := math.abs(lat_y)
			if abs_y > half_w + 1.1 { continue }

			alpha := tex_clamp01(half_w - abs_y + 0.55)
			if alpha <= 0.001 { continue }

			u_lat := tex_clamp_range(lat_y / max(half_w, 0.5), -1.0, 1.0)
			ridge := 1.0 - math.abs(u_lat)

			// Delicate pale celadon-ochre central midrib highlight + whisper-fine parallel veins
			midrib := tex_clamp01(1.0 - abs_y / 1.35) * tex_smoothstep(0.02, 0.12, t) * (1.0 - tex_smoothstep(0.74, 0.94, t))
			striation := math.sin(u_lat * 18.0) * 0.5 + 0.5
			wash := fast_noise(lat, (f32(x) + 0.5) * 0.04, (f32(y) + 0.5) * 0.04, 32, 32, seed + 13) - 0.5

			// Mineral emerald -> jade -> luminous celadon wash along blade
			kt := tex_clamp01(t * 0.86 + 0.14 * ridge + wash * 0.18)
			pr, pg, pb: f32
			if kt < 0.52 {
				u2 := kt * (1.0 / 0.52)
				pr = tex_lerp(col_base[0], col_mid[0], u2)
				pg = tex_lerp(col_base[1], col_mid[1], u2)
				pb = tex_lerp(col_base[2], col_mid[2], u2)
			} else {
				u2 := (kt - 0.52) * (1.0 / 0.48)
				pr = tex_lerp(col_mid[0], col_tip[0], u2)
				pg = tex_lerp(col_mid[1], col_tip[1], u2)
				pb = tex_lerp(col_mid[2], col_tip[2], u2)
			}

			// Subtle cross-blade light gradient + delicate luminous midrib highlight
			blade_mod := 0.92 + 0.10 * ridge + 0.04 * u_lat + 0.03 * (striation - 0.5)
			pr = tex_lerp(pr * blade_mod, 0.78, midrib * 0.42)
			pg = tex_lerp(pg * blade_mod, 0.86, midrib * 0.42)
			pb = tex_lerp(pb * blade_mod, 0.54, midrib * 0.42)

			// Crisp V-ridge tangent normal across midrib + organic blade plane tilt
			fold_s := (lat_y >= 0.0) ? f32(0.42) : f32(-0.42)
			nx := px * fold_s * (0.45 + 0.55 * math.abs(u_lat)) + tilt_x
			ny := py * fold_s * (0.45 + 0.55 * math.abs(u_lat)) + tilt_y

			sss := tex_lerp(sss_lo, sss_hi, t) * (1.0 - midrib * 0.25)
			ao := tex_lerp(ao_lo, ao_hi, 0.30 + 0.70 * t)
			fol_blend_pixel(c, x, y, tex_clamp01(pr), tex_clamp01(pg), tex_clamp01(pb), alpha, nx, ny, sss, ao)
		}
	}
}

@(private)
gen_fol_layer_bamboo :: proc(c: ^Fol_Canvas, lat: []f32) {
	stem_c0 := [3]f32{0.23, 0.33, 0.19}
	stem_c1 := [3]f32{0.44, 0.53, 0.28}
	node_c  := [3]f32{0.18, 0.24, 0.13}

	// 1. Arching slender jade-olive bamboo twig with swollen node rings (y=8 root -> y=434 tip)
	segs :: 10
	for i in 0 ..< segs {
		t0 := f32(i) / f32(segs)
		t1 := f32(i + 1) / f32(segs)
		x0, y0 := bamboo_stem_pt(t0)
		x1, y1 := bamboo_stem_pt(t1)
		r0 := tex_lerp(4.2, 1.3, t0)
		r1 := tex_lerp(4.2, 1.3, t1)
		fol_draw_curved_stroke(c, lat, x0, y0, x1, y1, 0.0, r0, r1, stem_c0, stem_c1, 0.12, 0.18, 0.56, 0.72, false, u32(3001 + i))
	}

	// Bamboo node rings + delicate side branchlets
	node_ts := [4]f32{0.22, 0.45, 0.68, 0.88}
	for nt, ni in node_ts {
		nx, ny := bamboo_stem_pt(nt)
		nr := tex_lerp(4.4, 1.8, nt) + 0.9
		fol_draw_curved_stroke(c, lat, nx - nr, ny, nx + nr, ny, 0.0, 1.6, 1.6, node_c, stem_c1, 0.10, 0.12, 0.52, 0.58, false, u32(3040 + ni))
	}

	// Delicate fine side branchlets forking asymmetrically off bamboo nodes (mo-zhu calligraphy rhythm)
	nx1, ny1 := bamboo_stem_pt(0.22)
	nx2, ny2 := bamboo_stem_pt(0.45)
	nx3, ny3 := bamboo_stem_pt(0.68)
	nx4, ny4 := bamboo_stem_pt(0.88)
	fol_draw_curved_stroke(c, lat, nx1, ny1, nx1 - 68, ny1 + 42,  8.0, 2.0, 0.9, stem_c0, stem_c1, 0.14, 0.20, 0.58, 0.72, false, 3061)
	fol_draw_curved_stroke(c, lat, nx1, ny1, nx1 + 58, ny1 + 30, -6.0, 1.8, 0.9, stem_c0, stem_c1, 0.14, 0.20, 0.58, 0.72, false, 3065)
	fol_draw_curved_stroke(c, lat, nx2, ny2, nx2 - 58, ny2 + 48,  8.0, 1.8, 0.9, stem_c0, stem_c1, 0.14, 0.20, 0.58, 0.72, false, 3066)
	fol_draw_curved_stroke(c, lat, nx2, ny2, nx2 + 78, ny2 + 46, -9.0, 1.9, 0.9, stem_c0, stem_c1, 0.14, 0.20, 0.58, 0.72, false, 3062)
	fol_draw_curved_stroke(c, lat, nx3, ny3, nx3 - 60, ny3 + 48,  7.0, 1.6, 0.8, stem_c0, stem_c1, 0.15, 0.22, 0.62, 0.76, false, 3063)
	fol_draw_curved_stroke(c, lat, nx3, ny3, nx3 + 56, ny3 + 38, -6.0, 1.5, 0.8, stem_c0, stem_c1, 0.15, 0.22, 0.62, 0.76, false, 3067)
	fol_draw_curved_stroke(c, lat, nx4, ny4, nx4 + 44, ny4 + 34, -5.0, 1.3, 0.8, stem_c0, stem_c1, 0.16, 0.22, 0.66, 0.80, false, 3064)

	// 2. 22 Graceful Tapering Lanceolate Bamboo Leaves arranged in authentic Song-Dynasty
	//    "ge" (个 3-leaf) and "jie" (介 4-5 leaf) calligraphic fan clusters with airy negative space!
	Bamboo_Blade :: struct {
		ax, ay:   f32,
		bx, by:   f32,
		bend:     f32,
		width_px: f32,
		tier:     int, // 0 = deep blue-jade back, 1 = rich emerald mid, 2 = sunlit celadon crown
	}

	ax_top, ay_top := bamboo_stem_pt(0.98)
	// Cluster origins at the tips of slender side twigs
	c1l_x, c1l_y := nx1 - 64, ny1 + 40
	c1r_x, c1r_y := nx1 + 54, ny1 + 28
	c2l_x, c2l_y := nx2 - 54, ny2 + 44
	c2r_x, c2r_y := nx2 + 74, ny2 + 42
	c3l_x, c3l_y := nx3 - 56, ny3 + 44
	c3r_x, c3r_y := nx3 + 52, ny3 + 36

	blades := [22]Bamboo_Blade{
		// Tier 0: 7 deeper blue-jade shadow leaves anchoring the back of each calligraphic fan
		{c1l_x, c1l_y,  34,  96,  20, 19, 0},
		{c1r_x, c1r_y, 444,  92, -22, 19, 0},
		{c2l_x, c2l_y,  26, 206,  24, 20, 0},
		{c2r_x, c2r_y, 482, 202, -24, 20, 0},
		{c3l_x, c3l_y,  48, 368,  22, 19, 0},
		{c3r_x, c3r_y, 476, 332, -22, 19, 0},
		{nx2 + 6, ny2 + 8, 224, 376, -16, 18, 0},

		// Tier 1: 9 rich emerald-jade calligraphic blades forming "ge" & "jie" node fans
		{c1l_x, c1l_y,  38, 168,  20, 20, 1},
		{c1l_x, c1l_y, 108, 238,  16, 18, 1},
		{c1r_x, c1r_y, 466, 168, -22, 20, 1},
		{c1r_x, c1r_y, 388, 242, -16, 18, 1},
		{c2l_x, c2l_y,  46, 304,  20, 21, 1},
		{c2l_x, c2l_y, 134, 368,  16, 19, 1},
		{c2r_x, c2r_y, 474, 294, -24, 20, 1},
		{c2r_x, c2r_y, 384, 368, -18, 18, 1},
		{c3r_x, c3r_y, 456, 418, -20, 18, 1},

		// Tier 2: 6 luminous sunlit emerald-to-celadon foreground crown fans
		{c3l_x, c3l_y,  96, 444,  18, 18, 2},
		{c3l_x, c3l_y, 182, 486,  14, 17, 2},
		{nx4 - 2, ny4 + 4, 208, 494,  14, 17, 2},
		{ax_top,  ay_top,  278, 498, -10, 17, 2},
		{nx4 + 38, ny4 + 30, 356, 492, -16, 17, 2},
		{nx4 + 42, ny4 + 32, 434, 464, -18, 16, 2},
	}

	c_t0_b := [3]f32{0.095, 0.245, 0.200}
	c_t0_m := [3]f32{0.165, 0.370, 0.265}
	c_t0_t := [3]f32{0.290, 0.495, 0.310}

	c_t1_b := [3]f32{0.135, 0.335, 0.240}
	c_t1_m := [3]f32{0.275, 0.515, 0.295}
	c_t1_t := [3]f32{0.520, 0.660, 0.345}

	c_t2_b := [3]f32{0.220, 0.445, 0.270}
	c_t2_m := [3]f32{0.425, 0.625, 0.340}
	c_t2_t := [3]f32{0.715, 0.775, 0.415}

	for bl, bi in blades {
		cb, cm, ct: [3]f32
		switch bl.tier {
		case 0: cb, cm, ct = c_t0_b, c_t0_m, c_t0_t
		case 1: cb, cm, ct = c_t1_b, c_t1_m, c_t1_t
		case:   cb, cm, ct = c_t2_b, c_t2_m, c_t2_t
		}
		fol_draw_bamboo_leaf(c, lat, bl.ax, bl.ay, bl.bx, bl.by, bl.bend, bl.width_px, cb, cm, ct, bl.tier, u32(3400 + bi * 29))
	}
}

// ---------------------------------------------------------------------------
// Layer 3: Mountain Grass, Plumed Silvergrass & Wildflower Tuft (y=0 root -> y=511 tip)
// ---------------------------------------------------------------------------

// Fast scanline-exact analytic curved grass blade rooted cleanly at y = 0 (v = 0.0) -> arching toward +Y.
@(private)
fol_draw_grass_blade :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	root_x, height_px, sweep_x, curl_x, base_hw: f32,
	col_root, col_mid, col_tip: [3]f32,
	ao_root, ao_tip, sss_root, sss_tip: f32,
	seed: u32,
) {
	y_max := min(FOL_TEX_SIZE - 4, int(math.ceil(height_px)))
	if y_max < 4 { return }
	inv_h := 1.0 / max(height_px, 1.0)
	tilt_y := (tex_hash01(seed, 1, 4109) - 0.5) * 0.24

	for y in 0 ..= y_max {
		t := tex_clamp01((f32(y) + 0.5) * inv_h)
		// Graceful quadratic arch + gentle natural tip bend
		cx := root_x + sweep_x * t * t + curl_x * t * t * t
		// Tangent slope dx/dy for accurate perpendicular normal
		dx_dt := (2.0 * sweep_x * t + 3.0 * curl_x * t * t) * inv_h
		inv_norm := 1.0 / math.sqrt(1.0 + dx_dt * dx_dt)
		px := inv_norm
		py := -dx_dt * inv_norm

		// Tapered organic grass blade width: sturdy grounded base -> razor-pointed tip
		hw := base_hw * (1.0 - t * t * 0.90) * (1.0 - 0.18 * t) + 0.45
		// Slightly widen horizontal reach when blade leans sharply so width stays uniform perpendicularly
		horiz_hw := hw / max(inv_norm, 0.35)

		x0 := max(4, int(math.floor(cx - horiz_hw - 1.5)))
		x1 := min(FOL_TEX_SIZE - 5, int(math.ceil(cx + horiz_hw + 1.5)))

		// Smooth root-to-tip botanical pigment gradient
		br, bg, bb: f32
		if t < 0.52 {
			u2 := t * (1.0 / 0.52)
			br = tex_lerp(col_root[0], col_mid[0], u2)
			bg = tex_lerp(col_root[1], col_mid[1], u2)
			bb = tex_lerp(col_root[2], col_mid[2], u2)
		} else {
			u2 := (t - 0.52) * (1.0 / 0.48)
			br = tex_lerp(col_mid[0], col_tip[0], u2)
			bg = tex_lerp(col_mid[1], col_tip[1], u2)
			bb = tex_lerp(col_mid[2], col_tip[2], u2)
		}

		// Soft ground-root AO rising cleanly toward sunlit tips
		ao_y := tex_lerp(ao_root, ao_tip, tex_smoothstep(0.0, 0.58, t))
		sss_y := tex_lerp(sss_root, sss_tip, t)

		for x in x0 ..= x1 {
			lat_d := (f32(x) + 0.5 - cx) * inv_norm
			abs_d := math.abs(lat_d)
			if abs_d > hw + 1.0 { continue }
			alpha := tex_clamp01(hw + 0.55 - abs_d)
			if alpha <= 0.001 { continue }

			frac_u := tex_clamp_range(lat_d / max(hw, 0.45), -1.0, 1.0)
			ridge := 1.0 - math.abs(frac_u)
			keel := tex_clamp01(1.0 - abs_d / 1.15) * (1.0 - t * 0.7)

			// Subtle painterly pigment brush variation & sunlit blade keel
			bn := (fast_noise(lat, (f32(x) + 0.5) * 0.05, (f32(y) + 0.5) * 0.05, 32, 32, seed + 7) - 0.5) * 0.08
			shade := 0.88 + 0.16 * ridge + bn
			r := tex_clamp01(br * shade + keel * 0.075)
			g := tex_clamp01(bg * shade + keel * 0.085)
			b := tex_clamp01(bb * shade + keel * 0.040)

			nx := px * frac_u * 0.58
			ny := py * frac_u * 0.58 + tilt_y
			fol_blend_pixel(c, x, y, r, g, b, alpha, nx, ny, sss_y, ao_y)
		}
	}
}

// Feathery golden-ochre Sichuan silvergrass (Miscanthus) seed plume atop a slender arching culm.
@(private)
fol_draw_silvergrass_plume :: proc(
	c: ^Fol_Canvas,
	lat: []f32,
	root_x, peak_y, sweep_x: f32,
	seed: u32,
) {
	culm_c0 := [3]f32{0.26, 0.35, 0.19}
	culm_c1 := [3]f32{0.64, 0.55, 0.28}
	core_c0 := [3]f32{0.66, 0.49, 0.24}
	core_c1 := [3]f32{0.84, 0.70, 0.40}
	awn_c0  := [3]f32{0.76, 0.60, 0.31}
	awn_c1  := [3]f32{0.97, 0.91, 0.70}

	// Slender arching culm stalk from y = 0 up to plume crown
	segs :: 12
	for i in 0 ..< segs {
		t0 := f32(i) / f32(segs)
		t1 := f32(i + 1) / f32(segs)
		x0 := root_x + sweep_x * t0 * t0
		y0 := peak_y * t0
		x1 := root_x + sweep_x * t1 * t1
		y1 := peak_y * t1
		r0 := tex_lerp(2.5, 0.9, t0)
		r1 := tex_lerp(2.5, 0.9, t1)
		fol_draw_curved_stroke(
			c, lat, x0, y0, x1, y1, 0.0, r0, r1,
			culm_c0, culm_c1, 0.42, 0.72,
			tex_lerp(0.50, 0.88, t0), tex_lerp(0.50, 0.90, t1), false, seed + u32(i),
		)
	}

	// Soft golden-amber feathered plume rachis core (gives silky body so plumes never look hollow!)
	for i in 0 ..< 6 {
		q0 := f32(i) / 6.0
		q1 := f32(i + 1) / 6.0
		t0 := 0.60 + 0.38 * q0
		t1 := 0.60 + 0.38 * q1
		x0 := root_x + sweep_x * t0 * t0
		y0 := peak_y * t0
		x1 := root_x + sweep_x * t1 * t1
		y1 := peak_y * t1
		r0 := 6.5 * math.sin(math.PI * math.pow(q0, 0.75)) + 1.4
		r1 := 6.5 * math.sin(math.PI * math.pow(q1, 0.75)) + 1.4
		fol_draw_curved_stroke(
			c, lat, x0, y0, x1, y1, 0.0, r0, r1,
			core_c0, core_c1, 0.80, 0.90, 0.76, 0.88, false, seed + 80 + u32(i),
		)
	}

	// 96 dense silky feathery golden-ochre & sunlit wheat-ivory spikelets streaming softly in the breeze!
	wind_dir := (sweep_x >= 0.0) ? f32(1.0) : f32(-1.0)
	awn_count :: 96
	for ai in 0 ..< awn_count {
		q := f32(ai) / f32(awn_count - 1) // 0 = lower plume collar, 1 = plume tip
		t := 0.56 + 0.44 * q
		sx := root_x + sweep_x * t * t
		sy := peak_y * t

		h0 := tex_hash01(seed, u32(ai * 4 + 1), 4301)
		h1 := tex_hash01(seed, u32(ai * 4 + 2), 4307)
		h2 := tex_hash01(seed, u32(ai * 4 + 3), 4319)
		h3 := tex_hash01(seed, u32(ai * 4 + 4), 4327)

		// Asymmetric wind-swept silky distribution (more wisps trailing leeward like real pampas grass!)
		side := (h3 < 0.62) ? wind_dir : -wind_dir
		env := (0.24 + 0.76 * math.sin(math.PI * math.pow(q, 0.72))) * (1.0 - 0.28 * q)
		awn_len := (26.0 + 38.0 * env) * (0.68 + 0.56 * h0)

		lean_ang := math.atan2(peak_y, 2.0 * sweep_x * t)
		splay := side * (0.14 + 0.54 * env * (0.45 + 0.65 * h1)) + (h2 - 0.5) * 0.14
		ang := lean_ang + splay

		ex := clamp(sx + math.cos(ang) * awn_len, 14.0, 497.0)
		ey := clamp(sy + math.sin(ang) * awn_len, 14.0, 497.0)
		// Soft feathery droop curving along the wind direction
		bend := -wind_dir * (3.5 + 5.5 * h2)

		// Alternating warm ochre-gold interior wisps & luminous wheat-ivory backlit outer silk
		is_ivory := ((ai & 1) == 1)
		bright := tex_clamp01(q * 0.46 + h1 * 0.42 + (is_ivory ? 0.18 : -0.10))
		c0 := [3]f32{
			tex_lerp(awn_c0[0], awn_c1[0], bright * 0.55),
			tex_lerp(awn_c0[1], awn_c1[1], bright * 0.55),
			tex_lerp(awn_c0[2], awn_c1[2], bright * 0.55),
		}
		c1 := [3]f32{
			tex_clamp01(awn_c1[0] + (h2 - 0.5) * 0.05),
			tex_clamp01(awn_c1[1] + (h2 - 0.5) * 0.05),
			tex_clamp01(awn_c1[2] + (h2 - 0.5) * 0.08),
		}
		fol_draw_curved_stroke(
			c, lat, sx, sy, ex, ey, bend,
			2.05 - 0.65 * q, 0.38,
			c0, c1, 0.85, 0.95,
			0.78 + 0.16 * bright, 0.99, false, seed + 200 + u32(ai),
		)
	}
}

// Crisp painted botanical wildflower bloom (jasmine, golden osmanthus, or pale-blush mountain flower).
// Elliptical tapered petals with throat-to-tip mineral wash, cupped 3D normals, translucent SSS & warm stamen.
@(private)
fol_draw_wildflower_bloom :: proc(
	c: ^Fol_Canvas,
	cx, cy, petal_len, petal_wid: f32,
	petals: int,
	throat_col, tip_col, center_col: [3]f32,
	rot0: f32,
	pointed: bool,
) {
	// Soft micro contact shadow onto underlying grass right beneath the bloom so petals pop cleanly
	fol_cast_ao_disc(c, cx, cy - 2.0, petal_len * 1.45, 0.22)

	for p in 0 ..< petals {
		a := rot0 + f32(p) * (math.TAU / f32(petals))
		ca := math.cos(a)
		sa := math.sin(a)
		// Petal center offset outward from blossom throat
		pcx := cx + ca * (petal_len * 0.72)
		pcy := cy + sa * (petal_len * 0.72)
		rx := petal_len * 0.68
		ry := petal_wid * 0.58
		pad := max(rx, ry) + 2.0

		x0 := max(4, int(math.floor(pcx - pad)))
		x1 := min(FOL_TEX_SIZE - 5, int(math.ceil(pcx + pad)))
		y0 := max(4, int(math.floor(pcy - pad)))
		y1 := min(FOL_TEX_SIZE - 5, int(math.ceil(pcy + pad)))

		inv_rx := 1.0 / max(rx, 1.0)
		inv_ry := 1.0 / max(ry, 1.0)

		for y in y0 ..= y1 {
			dy := f32(y) + 0.5 - pcy
			for x in x0 ..= x1 {
				dx := f32(x) + 0.5 - pcx
				// Rotate into petal local axis: u along petal (-1 base .. +1 tip), v across width
				u := (dx * ca + dy * sa) * inv_rx
				v := (-dx * sa + dy * ca) * inv_ry
				if u < -1.18 || u > 1.18 || v < -1.18 || v > 1.18 { continue }

				// Graceful botanical petal taper: narrower at throat; softly pointed for jasmine or rounded-cupped for osmanthus/blush
				t_along := tex_clamp01(u * 0.5 + 0.5)
				taper := pointed ? (0.76 + 0.34 * math.sin(t_along * math.PI) - 0.24 * t_along * t_along) : (0.82 + 0.24 * math.sin(t_along * math.PI))
				vt := v / max(taper, 0.36)
				q := math.sqrt(u * u + vt * vt)
				alpha := tex_clamp01((1.0 - q) * min(rx, ry) + 0.55)
				if alpha <= 0.001 { continue }

				dome := math.sqrt(max(0.0, 1.0 - min(1.0, q * q)))
				// Delicate central petal crease & smooth throat-to-tip pigment gradient
				vein := 1.0 - tex_clamp01(math.abs(vt) * 2.2)
				grad := tex_clamp01(t_along * 0.85 + 0.15 * dome)
				pr := tex_lerp(throat_col[0], tip_col[0], grad) * (0.90 + 0.13 * dome + 0.03 * vein)
				pg := tex_lerp(throat_col[1], tip_col[1], grad) * (0.90 + 0.13 * dome + 0.03 * vein)
				pb := tex_lerp(throat_col[2], tip_col[2], grad) * (0.90 + 0.13 * dome + 0.03 * vein)

				nx := (ca * u * 0.36 - sa * vt * 0.44)
				ny := (sa * u * 0.36 + ca * vt * 0.44)
				fol_blend_pixel(c, x, y, tex_clamp01(pr), tex_clamp01(pg), tex_clamp01(pb), alpha, nx, ny, 0.90, 0.93 + 0.06 * t_along)
			}
		}
	}

	// Warm honey-amber pollen stamen center + tiny bright pistil highlight
	cr := max(2.2, petal_wid * 0.46)
	x0 := max(4, int(math.floor(cx - cr - 1.5)))
	x1 := min(FOL_TEX_SIZE - 5, int(math.ceil(cx + cr + 1.5)))
	y0 := max(4, int(math.floor(cy - cr - 1.5)))
	y1 := min(FOL_TEX_SIZE - 5, int(math.ceil(cy + cr + 1.5)))
	for y in y0 ..= y1 {
		dy := f32(y) + 0.5 - cy
		for x in x0 ..= x1 {
			dx := f32(x) + 0.5 - cx
			dist := math.sqrt(dx * dx + dy * dy)
			alpha := tex_clamp01(cr + 0.55 - dist)
			if alpha <= 0.001 { continue }
			dome := math.sqrt(max(0.0, 1.0 - min(1.0, (dist * dist) / max(cr * cr, 1.0))))
			hi := tex_smoothstep(0.55, 0.95, dome) * 0.14
			r := tex_clamp01(center_col[0] * (0.85 + 0.22 * dome) + hi)
			g := tex_clamp01(center_col[1] * (0.85 + 0.22 * dome) + hi * 0.85)
			b := tex_clamp01(center_col[2] * (0.85 + 0.22 * dome) + hi * 0.35)
			fol_blend_pixel(c, x, y, r, g, b, alpha, dx / max(cr, 1.0) * 0.32, dy / max(cr, 1.0) * 0.32, 0.78, 0.92)
		}
	}
}

@(private)
gen_fol_layer_grass :: proc(c: ^Fol_Canvas, lat: []f32) {
	// 1. Graceful feathery wheat-gold silvergrass seed plumes sweeping in the mountain breeze
	//    (two tall asymmetric hero plumes + one shorter delicate leeward plume for layered depth)
	fol_draw_silvergrass_plume(c, lat, 232.0, 468.0, -104.0, 4401)
	fol_draw_silvergrass_plume(c, lat, 282.0, 428.0,  112.0, 4507)
	fol_draw_silvergrass_plume(c, lat, 258.0, 358.0,   42.0, 4549)

	// 2. 30 Interleaved Graceful Arching Mountain Grass Blades rooted strictly along y = 0 (v = 0.0)
	// Sweeping outward in wide organic Ghost-of-Tsushima arcs (lush grounded base -> airy feathery tips).
	Grass_Blade :: struct {
		root_x:  f32,
		height:  f32,
		sweep_x: f32,
		curl_x:  f32,
		base_hw: f32,
		tier:    int, // 0 = deep shaded back blades, 1 = mid Sichuan malachite-jade, 2 = sunlit olive-straw
	}

	blades := [30]Grass_Blade{
		// Tier 0: 9 deep malachite-pine shadow blades anchoring the tuft base & broad outer silhouette
		{154, 218, -116, -24,  9.4, 0},
		{358, 228,  120,  24,  9.2, 0},
		{178, 268, -124, -26,  9.2, 0},
		{334, 278,  126,  26,  9.2, 0},
		{204, 330,  -98, -24,  9.0, 0},
		{308, 342,  100,  24,  9.0, 0},
		{234, 366,  -56, -18,  9.0, 0},
		{276, 384,   48,  16,  8.8, 0},
		{256, 304,   12,   6,  9.2, 0},

		// Tier 1: 12 mid lush Sichuan mountain grass blades fanning widely left & right
		{136, 158, -104, -18,  8.4, 1},
		{376, 166,  102,  18,  8.4, 1},
		{154, 206, -122, -22,  8.8, 1},
		{358, 214,  118,  22,  8.6, 1},
		{174, 260, -132, -24,  8.6, 1},
		{340, 268,  128,  24,  8.6, 1},
		{192, 314, -124, -26,  8.8, 1},
		{322, 322,  122,  26,  8.8, 1},
		{218, 370,  -88, -24,  8.4, 1},
		{296, 366,   92,  24,  8.4, 1},
		{242, 336,  -30, -14,  8.6, 1},
		{270, 324,   54,  18,  8.4, 1},

		// Tier 2: 9 foreground sunlit emerald -> warm olive-straw arching blades
		{166, 174,  -94, -18,  7.6, 2},
		{348, 182,   96,  18,  7.6, 2},
		{192, 236, -110, -24,  8.0, 2},
		{320, 244,  112,  24,  8.0, 2},
		{214, 290,  -78, -20,  7.8, 2},
		{294, 298,   82,  20,  7.8, 2},
		{234, 260,  -40, -14,  7.6, 2},
		{276, 268,   44,  14,  7.6, 2},
		{252, 212,   16,   8,  7.4, 2},
	}

	r_t0 := [3]f32{0.082, 0.190, 0.142}
	m_t0 := [3]f32{0.172, 0.342, 0.212}
	t_t0 := [3]f32{0.335, 0.460, 0.242}

	r_t1 := [3]f32{0.102, 0.232, 0.158}
	m_t1 := [3]f32{0.252, 0.452, 0.242}
	t_t1 := [3]f32{0.550, 0.622, 0.302}

	r_t2 := [3]f32{0.138, 0.282, 0.172}
	m_t2 := [3]f32{0.352, 0.542, 0.272}
	t_t2 := [3]f32{0.730, 0.716, 0.382}

	// Paint Tiers 0 & 1 grass blades first
	for bi in 0 ..< 21 {
		bl := blades[bi]
		cr, cm, ct: [3]f32
		ao_lo, ao_hi, sss_lo, sss_hi: f32
		if bl.tier == 0 {
			cr, cm, ct = r_t0, m_t0, t_t0
			ao_lo, ao_hi = 0.45, 0.76
			sss_lo, sss_hi = 0.48, 0.78
		} else {
			cr, cm, ct = r_t1, m_t1, t_t1
			ao_lo, ao_hi = 0.48, 0.92
			sss_lo, sss_hi = 0.56, 0.88
		}
		fol_draw_grass_blade(c, lat, bl.root_x, bl.height, bl.sweep_x, bl.curl_x, bl.base_hw, cr, cm, ct, ao_lo, ao_hi, sss_lo, sss_hi, u32(4600 + bi * 23))
	}

	// 3. Slender rooted green wildflower pedicel stems (woven naturally inside the tuft, y = 0 -> bloom base!)
	Bloom_Kind :: enum {
		Jasmine,   // Delicate white-ivory 5-petal mountain jasmine
		Osmanthus, // Warm golden-amber 4-petal Chinese osmanthus floret
		Blush,     // Tiny pale-blush 5-petal mountain wildflower
	}
	Blossom_Spec :: struct {
		rx, fx, fy:       f32,
		plen, pwid, bend: f32,
		kind:             Bloom_Kind,
		rot:              f32,
	}
	// Asymmetric wild-meadow scatter (breaks any diagonal line, balanced across left/center/right & heights!)
	blossoms := [9]Blossom_Spec{
		// 3 Delicate white-ivory jasmine blooms
		{232, 208, 276, 9.6, 5.4, -10.0, .Jasmine,   0.32},
		{306, 344, 216, 8.6, 4.9,  10.0, .Jasmine,   0.88},
		{188, 128, 152, 7.2, 4.2, -12.0, .Jasmine,   1.18},
		// 3 Warm golden osmanthus florets (natural twin sprig left-mid + sunlit bloom right-upper)
		{204, 158, 224, 7.8, 5.3,  -9.0, .Osmanthus, 0.42},
		{212, 184, 194, 6.4, 4.4,  -6.0, .Osmanthus, 1.04},
		{288, 310, 260, 7.8, 5.4,   8.0, .Osmanthus, 0.68},
		// 3 Tiny pale-blush mountain wildflowers
		{262, 268, 298, 7.8, 5.1,   6.0, .Blush,     0.54},
		{326, 376, 154, 7.0, 4.6,  12.0, .Blush,     1.32},
		{234, 240, 212, 6.4, 4.3,  -5.0, .Blush,     0.15},
	}

	stem_g0 := [3]f32{0.13, 0.27, 0.16}
	stem_g1 := [3]f32{0.31, 0.49, 0.25}
	calyx_c := [3]f32{0.24, 0.42, 0.22}

	for bs, bi in blossoms {
		fol_draw_curved_stroke(
			c, lat, bs.rx, 0.0, bs.fx, bs.fy,
			bs.bend, 2.1, 1.05,
			stem_g0, stem_g1, 0.50, 0.78, 0.48, 0.88, false, u32(4900 + bi),
		)
	}

	// Paint Tier 2 foreground sunlit grass blades (interleaving naturally in front of lower stems!)
	for bi in 21 ..< 30 {
		bl := blades[bi]
		fol_draw_grass_blade(c, lat, bl.root_x, bl.height, bl.sweep_x, bl.curl_x, bl.base_hw, r_t2, m_t2, t_t2, 0.52, 1.00, 0.64, 0.94, u32(4600 + bi * 23))
	}

	// 4. Paint crisp blossom heads + subtle snug calyx sepal bases atop their stems
	jas_th := [3]f32{0.84, 0.86, 0.74}
	jas_tp := [3]f32{0.97, 0.95, 0.87}
	jas_ct := [3]f32{0.86, 0.62, 0.18}

	osm_th := [3]f32{0.84, 0.56, 0.14}
	osm_tp := [3]f32{0.97, 0.82, 0.30}
	osm_ct := [3]f32{0.70, 0.38, 0.08}

	blu_th := [3]f32{0.82, 0.61, 0.65}
	blu_tp := [3]f32{0.96, 0.85, 0.86}
	blu_ct := [3]f32{0.90, 0.72, 0.26}

	for bs, bi in blossoms {
		// Snug green calyx base connecting blossom throat cleanly to stem
		fol_draw_curved_stroke(c, lat, bs.fx, bs.fy - 6.0, bs.fx, bs.fy, 0.0, 1.4, 2.2, stem_g1, calyx_c, 0.62, 0.76, 0.72, 0.86, false, u32(4950 + bi))
		switch bs.kind {
		case .Jasmine:
			fol_draw_wildflower_bloom(c, bs.fx, bs.fy, bs.plen, bs.pwid, 5, jas_th, jas_tp, jas_ct, bs.rot, true)
		case .Osmanthus:
			fol_draw_wildflower_bloom(c, bs.fx, bs.fy, bs.plen, bs.pwid, 4, osm_th, osm_tp, osm_ct, bs.rot, false)
		case .Blush:
			fol_draw_wildflower_bloom(c, bs.fx, bs.fy, bs.plen, bs.pwid, 5, blu_th, blu_tp, blu_ct, bs.rot, false)
		}
	}
}
