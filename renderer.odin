package tea_merchant

import "core:c"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:strings"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"

MAX_UI_VERTS    :: 32768
SHADOW_MAP_SIZE :: u32(4096)
CAM_NEAR        :: f32(0.12)
CAM_FAR         :: f32(220.0)

CUSTOMER_HAT_STYLES :: [5]string{"guapimao", "douli", "scholar", "monk", "official"}

GPU_Mesh :: struct {
	vbuf:        ^sdl.GPUBuffer,
	ibuf:        ^sdl.GPUBuffer,
	index_count: u32,
}

// Matches shaders/shadow.hlsl cbuffer ShadowUniforms (register(b0, space1))
Shadow_Uniforms :: struct {
	light_vp:       Mat4,
	model:          Mat4,
	time_and_flags: Vec4,
}

// Matches shaders/world.hlsl cbuffer VertexUniforms (register(b0, space1))
Vertex_Uniforms :: struct {
	view_proj:      Mat4,
	model:          Mat4,
	light_vp:       Mat4,
	time_and_flags: Vec4,
	color_override: Vec4,
}

// Matches shaders/world.hlsl cbuffer FragmentUniforms (register(b0, space3)) — exact 32 float4 = 512 bytes
Fragment_Uniforms :: struct {
	camera_pos:   Vec4,
	sun_dir:      Vec4,
	sun_color:    Vec4,
	shadow_color: Vec4,
	fog_color:    Vec4,
	fog_params:   Vec4,
	light_pos:    [12]Vec4,
	light_color:  [12]Vec4,
	misc:         Vec4,
	wind_params:  Vec4, // xy = wind dir, z = wind strength, w = weather_rain (0..1)
}

#assert(size_of(Vertex3D) == 48)
#assert(size_of(Fragment_Uniforms) == 512)

// Matches shaders/bloom.hlsl cbuffer BloomUniforms (register(b0, space3))
Bloom_Uniforms :: struct {
	params: Vec4, // xy = inv_src_size, z = threshold / spread, w = knee / weight
}
#assert(size_of(Bloom_Uniforms) == 16)

// Matches shaders/post.hlsl cbuffer PostUniforms (register(b0, space3))
Post_Uniforms :: struct {
	params0:      Vec4, // x = inv_w, y = inv_h, z = style_mode (0=Shan-Shui, 1=Sumi-e, 2=Woodblock), w = time
	params1:      Vec4, // rgb = fog_color, a = night_glow
	cam_fwd_fov:  Vec4, // xyz = camera forward, w = tan(fovy * 0.5)
	cam_right_ap: Vec4, // xyz = camera right, w = aspect
	cam_up_dof:   Vec4, // xyz = camera up, w = dof_strength (0=exploring, 1=1st-person brewing)
	sun_dir_day:  Vec4, // xyz = normalized sun/moon dir, w = day_time (0..1)
	sun_uv_vis:   Vec4, // xy = projected sun screen UV, z = godray visibility (0..1), w = is_night (0 or 1)
	sky_horizon:  Vec4, // rgb = warm horizon tint, a = godray intensity
	sky_zenith:   Vec4, // rgb = deep upper sky tint, a = weather_rain (0..1)
}

UI_Uniforms :: struct {
	screen_size: Vec4,
}

Renderer :: struct {
	gpu:              ^sdl.GPUDevice,
	window:           ^sdl.Window,
	swap_fmt:         sdl.GPUTextureFormat,
	scene_fmt:        sdl.GPUTextureFormat,

	shadow_pipeline:          ^sdl.GPUGraphicsPipeline,
	world_pipeline:           ^sdl.GPUGraphicsPipeline,
	foliage_pipeline:         ^sdl.GPUGraphicsPipeline,
	water_pipeline:           ^sdl.GPUGraphicsPipeline,
	steam_pipeline:           ^sdl.GPUGraphicsPipeline,
	mist_pipeline:            ^sdl.GPUGraphicsPipeline,
	bloom_prefilter_pipeline: ^sdl.GPUGraphicsPipeline,
	bloom_down_pipeline:      ^sdl.GPUGraphicsPipeline,
	bloom_up_pipeline:        ^sdl.GPUGraphicsPipeline,
	sky_pipeline:             ^sdl.GPUGraphicsPipeline,
	post_pipeline:            ^sdl.GPUGraphicsPipeline,
	ui_pipeline:              ^sdl.GPUGraphicsPipeline,

	shadow_tex:       ^sdl.GPUTexture,
	shadow_sampler:   ^sdl.GPUSampler,
	mat_tex_array:    ^sdl.GPUTexture,
	mat_nrm_array:    ^sdl.GPUTexture,
	mat_sampler:      ^sdl.GPUSampler,
	fol_tex_array:    ^sdl.GPUTexture,
	fol_nrm_array:    ^sdl.GPUTexture,
	fol_sampler:      ^sdl.GPUSampler,

	scene_color_tex:  ^sdl.GPUTexture,
	scene_sampler:    ^sdl.GPUSampler,
	normal_tex:       ^sdl.GPUTexture,
	normal_sampler:   ^sdl.GPUSampler,
	depth_tex:        ^sdl.GPUTexture,
	depth_sampler:    ^sdl.GPUSampler,
	bloom_mips:       [4]^sdl.GPUTexture,
	bloom_w:          [4]u32,
	bloom_h:          [4]u32,
	target_w:         u32,
	target_h:         u32,

	font_sys:         Font_Atlas_System,
	font_tex:         ^sdl.GPUTexture,
	font_sampler:     ^sdl.GPUSampler,
	ui_vbuf:          ^sdl.GPUBuffer,
	ui_transfer:      ^sdl.GPUTransferBuffer,
	ui_verts:         [dynamic]VertexUI,
	ui_light:         f32, // how bright the UI paper is: a little dimmer at night

	// Static & dynamic 3D meshes
	mesh_terrain:          GPU_Mesh,
	mesh_water:            GPU_Mesh,
	mesh_static:           GPU_Mesh,
	mesh_dressed_static:   GPU_Mesh,
	mesh_secrets:          GPU_Mesh,
	mesh_foliage:          GPU_Mesh,
	mesh_dressed_foliage:  GPU_Mesh,
	mesh_foliage_cards:    GPU_Mesh,
	mesh_grass_reeds:      GPU_Mesh,
	mesh_waterfall:        GPU_Mesh,
	mesh_crane:            GPU_Mesh,
	mesh_mist_ribbons:     GPU_Mesh,
	mesh_fireflies:        GPU_Mesh,
	mesh_blossoms:         GPU_Mesh,
	mesh_sampan:           GPU_Mesh,
	mesh_waterwheel:       GPU_Mesh,
	mesh_merchant:         GPU_Mesh,
	mesh_fp_left_hand:     GPU_Mesh,
	mesh_fp_right_hand:    GPU_Mesh,
	mesh_stalls:           [3]GPU_Mesh,
	keepsake_meshes:       [3]GPU_Mesh,
	mesh_teapots:          [3]GPU_Mesh,
	mesh_tea_stream:       GPU_Mesh,
	mesh_steam:            GPU_Mesh,
	mesh_liquid_cube:      GPU_Mesh,
	mesh_wild_grove:       GPU_Mesh,
	mesh_tax_clerk:        GPU_Mesh,
	mesh_donkey_head:      GPU_Mesh,
	mesh_merchant_leg:     GPU_Mesh,
	mesh_traveler_leg:     GPU_Mesh,
	mesh_merchant_arm_l:   GPU_Mesh,
	mesh_merchant_baskets: GPU_Mesh,
	mesh_traveler_arm_l:   GPU_Mesh,
	mesh_traveler_arm_r:   GPU_Mesh,
	mesh_seated_sip_arm:   GPU_Mesh,
	mesh_customers_by_hat: [5]GPU_Mesh,
	mesh_customers_seated_by_hat: [5]GPU_Mesh,
	mesh_runner_female_bun: GPU_Mesh,
	mesh_runner_female_douli: GPU_Mesh,
	mesh_runner_clean_scholar: GPU_Mesh,
	mesh_runner_clean_douli: GPU_Mesh,
	mesh_travelers:        [dynamic]GPU_Mesh,
	mesh_travelers_seated: [dynamic]GPU_Mesh,
	mesh_companions:        [dynamic]GPU_Mesh,
	mesh_companions_seated: [dynamic]GPU_Mesh,
}

renderer_init :: proc(r: ^Renderer, gpu: ^sdl.GPUDevice, window: ^sdl.Window, g: ^Game_State) -> bool {
	r.gpu = gpu
	r.window = window
	swap_fmt := sdl.GetGPUSwapchainTextureFormat(gpu, window)
	r.swap_fmt = swap_fmt

	// Prefer FP16 offscreen target so emissive lantern/ember peaks (>1.0) bloom warmly;
	// fall back cleanly to R8G8B8A8_UNORM or swapchain format if unavailable.
	r.scene_fmt = swap_fmt
	if sdl.GPUTextureSupportsFormat(gpu, .R16G16B16A16_FLOAT, .D2, {.COLOR_TARGET, .SAMPLER}) {
		r.scene_fmt = .R16G16B16A16_FLOAT
	} else if sdl.GPUTextureSupportsFormat(gpu, .R8G8B8A8_UNORM, .D2, {.COLOR_TARGET, .SAMPLER}) {
		r.scene_fmt = .R8G8B8A8_UNORM
	}

	if !sdl.GPUTextureSupportsFormat(gpu, .D32_FLOAT, .D2, {.DEPTH_STENCIL_TARGET, .SAMPLER}) {
		fmt.eprintln("Warning: D32_FLOAT with DEPTH_STENCIL_TARGET+SAMPLER reported unsupported.")
	}

	// 1. Load compiled DXIL shaders
	shadow_vs          := load_shader(gpu, "shaders/compiled/shadow_vs.dxil",          .VERTEX,   0, 1)
	shadow_ps          := load_shader(gpu, "shaders/compiled/shadow_ps.dxil",          .FRAGMENT, 1, 0)
	world_vs           := load_shader(gpu, "shaders/compiled/world_vs.dxil",           .VERTEX,   0, 1)
	world_ps           := load_shader(gpu, "shaders/compiled/world_ps.dxil",           .FRAGMENT, 5, 1)
	bloom_vs           := load_shader(gpu, "shaders/compiled/bloom_vs.dxil",           .VERTEX,   0, 0, "VSMain")
	bloom_prefilter_ps := load_shader(gpu, "shaders/compiled/bloom_prefilter_ps.dxil", .FRAGMENT, 1, 1, "PSPrefilter")
	bloom_down_ps      := load_shader(gpu, "shaders/compiled/bloom_down_ps.dxil",      .FRAGMENT, 1, 1, "PSDown")
	bloom_up_ps        := load_shader(gpu, "shaders/compiled/bloom_up_ps.dxil",        .FRAGMENT, 1, 1, "PSUp")
	post_vs            := load_shader(gpu, "shaders/compiled/post_vs.dxil",            .VERTEX,   0, 0)
	post_ps            := load_shader(gpu, "shaders/compiled/post_ps.dxil",            .FRAGMENT, 4, 1)
	ui_vs              := load_shader(gpu, "shaders/compiled/ui_vs.dxil",              .VERTEX,   0, 1)
	ui_ps              := load_shader(gpu, "shaders/compiled/ui_ps.dxil",              .FRAGMENT, 1, 0)
	if shadow_vs == nil || shadow_ps == nil || world_vs == nil || world_ps == nil ||
	   bloom_vs == nil || bloom_prefilter_ps == nil || bloom_down_ps == nil || bloom_up_ps == nil ||
	   post_vs == nil || post_ps == nil || ui_vs == nil || ui_ps == nil {
		fmt.eprintln("Failed to load compiled shaders. Run build.bat first!")
		if shadow_vs          != nil { sdl.ReleaseGPUShader(gpu, shadow_vs) }
		if shadow_ps          != nil { sdl.ReleaseGPUShader(gpu, shadow_ps) }
		if world_vs           != nil { sdl.ReleaseGPUShader(gpu, world_vs) }
		if world_ps           != nil { sdl.ReleaseGPUShader(gpu, world_ps) }
		if bloom_vs           != nil { sdl.ReleaseGPUShader(gpu, bloom_vs) }
		if bloom_prefilter_ps != nil { sdl.ReleaseGPUShader(gpu, bloom_prefilter_ps) }
		if bloom_down_ps      != nil { sdl.ReleaseGPUShader(gpu, bloom_down_ps) }
		if bloom_up_ps        != nil { sdl.ReleaseGPUShader(gpu, bloom_up_ps) }
		if post_vs            != nil { sdl.ReleaseGPUShader(gpu, post_vs) }
		if post_ps            != nil { sdl.ReleaseGPUShader(gpu, post_ps) }
		if ui_vs              != nil { sdl.ReleaseGPUShader(gpu, ui_vs) }
		if ui_ps              != nil { sdl.ReleaseGPUShader(gpu, ui_ps) }
		return false
	}
	defer {
		sdl.ReleaseGPUShader(gpu, shadow_vs)
		sdl.ReleaseGPUShader(gpu, shadow_ps)
		sdl.ReleaseGPUShader(gpu, world_vs)
		sdl.ReleaseGPUShader(gpu, world_ps)
		sdl.ReleaseGPUShader(gpu, bloom_vs)
		sdl.ReleaseGPUShader(gpu, bloom_prefilter_ps)
		sdl.ReleaseGPUShader(gpu, bloom_down_ps)
		sdl.ReleaseGPUShader(gpu, bloom_up_ps)
		sdl.ReleaseGPUShader(gpu, post_vs)
		sdl.ReleaseGPUShader(gpu, post_ps)
		sdl.ReleaseGPUShader(gpu, ui_vs)
		sdl.ReleaseGPUShader(gpu, ui_ps)
	}

	// Shared extended 48-byte Vertex3D input layout for shadow, world, foliage, water, steam & mist pipelines
	world_vbuf_desc := [1]sdl.GPUVertexBufferDescription{{
		slot       = 0,
		pitch      = size_of(Vertex3D),
		input_rate = .VERTEX,
	}}
	world_attrs := [4]sdl.GPUVertexAttribute{
		{location = 0, buffer_slot = 0, format = .FLOAT3, offset = u32(offset_of(Vertex3D, pos))},
		{location = 1, buffer_slot = 0, format = .FLOAT3, offset = u32(offset_of(Vertex3D, normal))},
		{location = 2, buffer_slot = 0, format = .FLOAT4, offset = u32(offset_of(Vertex3D, color))},
		{location = 3, buffer_slot = 0, format = .FLOAT2, offset = u32(offset_of(Vertex3D, uv))},
	}

	// 2A. Build Pass 0: Depth-Only Directional Shadow Map Pipeline (4096x4096 D32_FLOAT)
	shadow_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader   = shadow_vs,
		fragment_shader = shadow_ps,
		vertex_input_state = {
			vertex_buffer_descriptions = raw_data(world_vbuf_desc[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(world_attrs[:]),
			num_vertex_attributes      = len(world_attrs),
		},
		primitive_type = .TRIANGLELIST,
		rasterizer_state = {
			fill_mode                  = .FILL,
			cull_mode                  = .NONE,
			front_face                 = .COUNTER_CLOCKWISE,
			enable_depth_bias          = true,
			depth_bias_constant_factor = 1.1,
			depth_bias_slope_factor    = 1.6,
			depth_bias_clamp           = 0.0,
		},
		depth_stencil_state = {
			compare_op         = .LESS,
			enable_depth_test  = true,
			enable_depth_write = true,
		},
		target_info = {
			num_color_targets        = 0,
			depth_stencil_format     = .D32_FLOAT,
			has_depth_stencil_target = true,
		},
	}
	r.shadow_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, shadow_pipe_info)
	if r.shadow_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(shadow) failed:", sdl.GetError())
		return false
	}

	// 2B. Build Pass 1: MRT 3D World Pipeline (scene_color_tex + normal_tex + depth_tex)
	world_color_targets := [2]sdl.GPUColorTargetDescription{
		{format = r.scene_fmt},
		{format = .R8G8B8A8_UNORM},
	}
	world_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader   = world_vs,
		fragment_shader = world_ps,
		vertex_input_state = {
			vertex_buffer_descriptions = raw_data(world_vbuf_desc[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(world_attrs[:]),
			num_vertex_attributes      = len(world_attrs),
		},
		primitive_type = .TRIANGLELIST,
		rasterizer_state = {
			fill_mode         = .FILL,
			cull_mode         = .NONE,
			front_face        = .COUNTER_CLOCKWISE,
			enable_depth_clip = true,
		},
		depth_stencil_state = {
			compare_op         = .LESS,
			enable_depth_test  = true,
			enable_depth_write = true,
		},
		target_info = {
			color_target_descriptions = raw_data(world_color_targets[:]),
			num_color_targets         = len(world_color_targets),
			depth_stencil_format      = .D32_FLOAT,
			has_depth_stencil_target  = true,
		},
	}
	r.world_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, world_pipe_info)
	if r.world_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(world) failed:", sdl.GetError())
		return false
	}

	// 2C. Build Pass 1B: Two-Sided Alpha-Cutout Painterly Foliage & Grass Pipeline (depth test + depth write ON)
	foliage_pipe_info := world_pipe_info
	foliage_pipe_info.rasterizer_state.cull_mode = .NONE
	foliage_pipe_info.depth_stencil_state = {
		compare_op         = .LESS,
		enable_depth_test  = true,
		enable_depth_write = true,
	}
	r.foliage_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, foliage_pipe_info)
	if r.foliage_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(foliage) failed:", sdl.GetError())
		return false
	}

	// Shared translucent target config: SRC_ALPHA/ONE_MINUS_SRC_ALPHA on target 0 color,
	// ZERO/ONE on target 0 alpha with RGB write mask so emissive bloom mask stays intact,
	// and target 1 normal write disabled ({}) so water, steam & mist never trigger ink edges.
	translucent_color_targets := [2]sdl.GPUColorTargetDescription{
		{
			format = r.scene_fmt,
			blend_state = {
				enable_blend            = true,
				src_color_blendfactor   = .SRC_ALPHA,
				dst_color_blendfactor   = .ONE_MINUS_SRC_ALPHA,
				color_blend_op          = .ADD,
				src_alpha_blendfactor   = .ZERO,
				dst_alpha_blendfactor   = .ONE,
				alpha_blend_op          = .ADD,
				color_write_mask        = {.R, .G, .B},
				enable_color_write_mask = true,
			},
		},
		{
			format = .R8G8B8A8_UNORM,
			blend_state = {
				color_write_mask        = {},
				enable_color_write_mask = true,
			},
		},
	}
	translucent_pipe_info := world_pipe_info
	translucent_pipe_info.depth_stencil_state = {
		compare_op         = .LESS,
		enable_depth_test  = true,
		enable_depth_write = false,
	}
	translucent_pipe_info.target_info = {
		color_target_descriptions = raw_data(translucent_color_targets[:]),
		num_color_targets         = len(translucent_color_targets),
		depth_stencil_format      = .D32_FLOAT,
		has_depth_stencil_target  = true,
	}

	// 2D. Build Pass 1C: Translucent Stylized River & Waterfall Water Pipeline (depth-read-only, zero normal write)
	r.water_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, translucent_pipe_info)
	if r.water_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(water) failed:", sdl.GetError())
		return false
	}

	// 2E. Build Pass 1D: Translucent Gossamer Steam & Chimney Smoke Pipeline (depth-read-only, zero normal write)
	r.steam_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, translucent_pipe_info)
	if r.steam_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(steam) failed:", sdl.GetError())
		return false
	}

	// 2F. Build Pass 1D: Soft Alpha-Blended Valley Mist Pipeline (depth-read-only, zero normal write)
	r.mist_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, translucent_pipe_info)
	if r.mist_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(mist) failed:", sdl.GetError())
		return false
	}

	// 2G. Build Pass 1.5: Multi-Pass Dual-Kawase / Tent HDR Bloom Pipelines (targeting r.scene_fmt)
	bloom_opaque_targets := [1]sdl.GPUColorTargetDescription{{format = r.scene_fmt}}
	bloom_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader      = bloom_vs,
		fragment_shader    = bloom_prefilter_ps,
		vertex_input_state = {},
		primitive_type     = .TRIANGLELIST,
		rasterizer_state   = {fill_mode = .FILL, cull_mode = .NONE},
		depth_stencil_state = {
			enable_depth_test  = false,
			enable_depth_write = false,
		},
		target_info = {
			color_target_descriptions = raw_data(bloom_opaque_targets[:]),
			num_color_targets         = 1,
			has_depth_stencil_target  = false,
		},
	}
	r.bloom_prefilter_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, bloom_pipe_info)
	if r.bloom_prefilter_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(bloom_prefilter) failed:", sdl.GetError())
		return false
	}

	bloom_down_info := bloom_pipe_info
	bloom_down_info.fragment_shader = bloom_down_ps
	r.bloom_down_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, bloom_down_info)
	if r.bloom_down_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(bloom_down) failed:", sdl.GetError())
		return false
	}

	bloom_up_targets := [1]sdl.GPUColorTargetDescription{{
		format = r.scene_fmt,
		blend_state = {
			enable_blend          = true,
			src_color_blendfactor = .ONE,
			dst_color_blendfactor = .ONE,
			color_blend_op        = .ADD,
			src_alpha_blendfactor = .ONE,
			dst_alpha_blendfactor = .ONE,
			alpha_blend_op        = .ADD,
		},
	}}
	bloom_up_info := bloom_pipe_info
	bloom_up_info.fragment_shader = bloom_up_ps
	bloom_up_info.target_info = {
		color_target_descriptions = raw_data(bloom_up_targets[:]),
		num_color_targets         = 1,
		has_depth_stencil_target  = false,
	}
	r.bloom_up_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, bloom_up_info)
	if r.bloom_up_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(bloom_up) failed:", sdl.GetError())
		return false
	}

	// 2H. Build Pass 1B.5: Procedural Sky Pre-Translucency Pipeline (targeting r.scene_fmt before water/steam/mist)
	sky_color_targets := [1]sdl.GPUColorTargetDescription{{format = r.scene_fmt}}
	sky_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader      = post_vs,
		fragment_shader    = post_ps,
		vertex_input_state = {},
		primitive_type     = .TRIANGLELIST,
		rasterizer_state   = {fill_mode = .FILL, cull_mode = .NONE},
		depth_stencil_state = {
			enable_depth_test  = false,
			enable_depth_write = false,
		},
		target_info = {
			color_target_descriptions = raw_data(sky_color_targets[:]),
			num_color_targets         = 1,
			has_depth_stencil_target  = false,
		},
	}
	r.sky_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, sky_pipe_info)
	if r.sky_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(sky) failed:", sdl.GetError())
		return false
	}

	// 3. Build Pass 2: Full-Screen Post-Process Pipeline (Sobel sumi-ink outlines, multi-pass bloom, xuan vignette)
	post_color_targets := [1]sdl.GPUColorTargetDescription{{format = swap_fmt}}
	post_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader      = post_vs,
		fragment_shader    = post_ps,
		vertex_input_state = {},
		primitive_type     = .TRIANGLELIST,
		rasterizer_state   = {fill_mode = .FILL, cull_mode = .NONE},
		depth_stencil_state = {
			enable_depth_test  = false,
			enable_depth_write = false,
		},
		target_info = {
			color_target_descriptions = raw_data(post_color_targets[:]),
			num_color_targets         = 1,
			has_depth_stencil_target  = false,
		},
	}
	r.post_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, post_pipe_info)
	if r.post_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(post) failed:", sdl.GetError())
		return false
	}

	// 4. Build Pass 3: 2D UI Overlay Pipeline (Alpha Blended directly on swapchain)
	ui_vbuf_desc := [1]sdl.GPUVertexBufferDescription{{
		slot       = 0,
		pitch      = size_of(VertexUI),
		input_rate = .VERTEX,
	}}
	ui_attrs := [4]sdl.GPUVertexAttribute{
		{location = 0, buffer_slot = 0, format = .FLOAT2, offset = u32(offset_of(VertexUI, pos))},
		{location = 1, buffer_slot = 0, format = .FLOAT2, offset = u32(offset_of(VertexUI, uv))},
		{location = 2, buffer_slot = 0, format = .FLOAT4, offset = u32(offset_of(VertexUI, color))},
		{location = 3, buffer_slot = 0, format = .FLOAT4, offset = u32(offset_of(VertexUI, param))},
	}
	ui_color_targets := [1]sdl.GPUColorTargetDescription{{
		format = swap_fmt,
		blend_state = {
			enable_blend          = true,
			src_color_blendfactor = .SRC_ALPHA,
			dst_color_blendfactor = .ONE_MINUS_SRC_ALPHA,
			color_blend_op        = .ADD,
			src_alpha_blendfactor = .ONE,
			dst_alpha_blendfactor = .ONE_MINUS_SRC_ALPHA,
			alpha_blend_op        = .ADD,
		},
	}}
	ui_pipe_info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader   = ui_vs,
		fragment_shader = ui_ps,
		vertex_input_state = {
			vertex_buffer_descriptions = raw_data(ui_vbuf_desc[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(ui_attrs[:]),
			num_vertex_attributes      = len(ui_attrs),
		},
		primitive_type = .TRIANGLELIST,
		rasterizer_state = {fill_mode = .FILL, cull_mode = .NONE},
		target_info = {
			color_target_descriptions = raw_data(ui_color_targets[:]),
			num_color_targets         = 1,
			has_depth_stencil_target  = false,
		},
	}
	r.ui_pipeline = sdl.CreateGPUGraphicsPipeline(gpu, ui_pipe_info)
	if r.ui_pipeline == nil {
		fmt.eprintln("CreateGPUGraphicsPipeline(ui) failed:", sdl.GetError())
		return false
	}

	// 5. Create Shadow Map (4096x4096 D32_FLOAT), Material + Foliage D2_ARRAY & Offscreen Post Samplers
	shadow_props := sdl.CreateProperties()
	defer sdl.DestroyProperties(shadow_props)
	_ = sdl.SetFloatProperty(shadow_props, sdl.PROP_GPU_TEXTURE_CREATE_D3D12_CLEAR_DEPTH_FLOAT, 1.0)

	r.shadow_tex = sdl.CreateGPUTexture(gpu, {
		type                 = .D2,
		format               = .D32_FLOAT,
		usage                = {.DEPTH_STENCIL_TARGET, .SAMPLER},
		width                = SHADOW_MAP_SIZE,
		height               = SHADOW_MAP_SIZE,
		layer_count_or_depth = 1,
		num_levels           = 1,
		props                = shadow_props,
	})
	r.shadow_sampler = sdl.CreateGPUSampler(gpu, {
		min_filter     = .NEAREST,
		mag_filter     = .NEAREST,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	if r.shadow_tex == nil || r.shadow_sampler == nil {
		fmt.eprintln("Create shadow map texture/sampler failed:", sdl.GetError())
		return false
	}

	r.mat_tex_array, r.mat_nrm_array, r.mat_sampler = build_material_texture_arrays(gpu)
	if r.mat_tex_array == nil || r.mat_nrm_array == nil || r.mat_sampler == nil {
		fmt.eprintln("build_material_texture_arrays failed!")
		return false
	}

	r.fol_tex_array, r.fol_nrm_array, r.fol_sampler = build_foliage_texture_arrays(gpu)
	if r.fol_tex_array == nil || r.fol_nrm_array == nil || r.fol_sampler == nil {
		fmt.eprintln("build_foliage_texture_arrays failed!")
		return false
	}

	r.scene_sampler = sdl.CreateGPUSampler(gpu, {
		min_filter     = .LINEAR,
		mag_filter     = .LINEAR,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	r.normal_sampler = sdl.CreateGPUSampler(gpu, {
		min_filter     = .NEAREST,
		mag_filter     = .NEAREST,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	r.depth_sampler = sdl.CreateGPUSampler(gpu, {
		min_filter     = .NEAREST,
		mag_filter     = .NEAREST,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	if r.scene_sampler == nil || r.normal_sampler == nil || r.depth_sampler == nil {
		fmt.eprintln("CreateGPUSampler(post) failed:", sdl.GetError())
		return false
	}

	// 6. Create Font Atlas Texture & Nearest Sampler
	if !upload_font_atlas(r) {
		return false
	}

	// 7. Create Dynamic UI Buffer + Transfer Buffer
	ui_buf_bytes := u32(MAX_UI_VERTS * size_of(VertexUI))
	r.ui_vbuf = sdl.CreateGPUBuffer(gpu, {usage = {.VERTEX}, size = ui_buf_bytes})
	r.ui_transfer = sdl.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = ui_buf_bytes})
	if r.ui_vbuf == nil || r.ui_transfer == nil {
		fmt.eprintln("Failed to allocate UI GPU buffers:", sdl.GetError())
		return false
	}
	reserve(&r.ui_verts, 4096)

	// 8. Build and Upload Procedural 3D World, Dressing, Secrets, Atmosphere & Character Meshes
	upload_ok := true
	upload_req :: proc(gpu: ^sdl.GPUDevice, mesh_in: Mesh_Data, all_ok: ^bool) -> GPU_Mesh {
		if !all_ok^ {
			m := mesh_in
			mesh_destroy(&m)
			return {}
		}
		gm, ok := upload_mesh(gpu, mesh_in)
		if !ok {
			all_ok^ = false
		}
		return gm
	}

	r.mesh_terrain         = upload_req(gpu, build_terrain_mesh(), &upload_ok)
	r.mesh_water           = upload_req(gpu, build_water_mesh(), &upload_ok)
	r.mesh_static          = upload_req(gpu, build_world_static_mesh(), &upload_ok)
	r.mesh_dressed_static  = upload_req(gpu, build_dressed_static_mesh(g.world_props[:]), &upload_ok)
	r.mesh_secrets         = upload_req(gpu, build_secrets_props_mesh(g.secrets[:]), &upload_ok)
	r.mesh_foliage         = upload_req(gpu, build_foliage_mesh(), &upload_ok)
	r.mesh_dressed_foliage = upload_req(gpu, build_dressed_foliage_mesh(g.world_props[:]), &upload_ok)
	r.mesh_foliage_cards   = upload_req(gpu, build_foliage_cards_mesh(g.world_props[:]), &upload_ok)
	r.mesh_grass_reeds     = upload_req(gpu, build_grass_and_reeds_mesh(), &upload_ok)
	r.mesh_waterfall       = upload_req(gpu, build_waterfall_mesh(), &upload_ok)
	r.mesh_crane           = upload_req(gpu, build_crane_mesh(), &upload_ok)
	r.mesh_mist_ribbons    = upload_req(gpu, build_mist_ribbons_mesh(), &upload_ok)
	r.mesh_fireflies       = upload_req(gpu, build_fireflies_mesh(), &upload_ok)
	r.mesh_blossoms        = upload_req(gpu, build_blossoms_mesh(), &upload_ok)
	r.mesh_sampan          = upload_req(gpu, build_sampan_mesh(), &upload_ok)
	r.mesh_waterwheel      = upload_req(gpu, build_waterwheel_mesh(), &upload_ok)
	r.mesh_merchant        = upload_req(gpu, build_merchant_mesh(), &upload_ok)
	r.mesh_fp_left_hand    = upload_req(gpu, build_fp_left_hand_mesh(), &upload_ok)
	r.mesh_fp_right_hand   = upload_req(gpu, build_fp_right_hand_mesh(), &upload_ok)
	r.mesh_stalls[0]       = upload_req(gpu, build_stall_mesh(.Biandan_Mat), &upload_ok)
	r.mesh_stalls[1]       = upload_req(gpu, build_stall_mesh(.Handcart), &upload_ok)
	r.mesh_stalls[2]       = upload_req(gpu, build_stall_mesh(.Mobile_Teahouse), &upload_ok)
	r.keepsake_meshes[int(Companion_ID.Xu_Wenyuan)]  = upload_req(r.gpu, build_keepsake_tassel_mesh(), &upload_ok)
	r.keepsake_meshes[int(Companion_ID.Lin_Cheng)]   = upload_req(r.gpu, build_keepsake_scale_mesh(), &upload_ok)
	r.keepsake_meshes[int(Companion_ID.Gao_Tieshan)] = upload_req(r.gpu, build_keepsake_lantern_mesh(), &upload_ok)
	r.mesh_teapots[0]      = upload_req(gpu, build_teapot_mesh(.Clay_Kettle), &upload_ok)
	r.mesh_teapots[1]      = upload_req(gpu, build_teapot_mesh(.Yixing_Pot), &upload_ok)
	r.mesh_teapots[2]      = upload_req(gpu, build_teapot_mesh(.Porcelain_Gaiwan), &upload_ok)
	r.mesh_tea_stream      = upload_req(gpu, build_tea_stream_mesh(), &upload_ok)
	r.mesh_steam           = upload_req(gpu, build_steam_mesh(), &upload_ok)
	r.mesh_liquid_cube     = upload_req(gpu, build_unit_disc_mesh({1, 1, 1, 1.0}), &upload_ok)
	r.mesh_wild_grove      = upload_req(gpu, build_wild_tea_grove_mesh(), &upload_ok)
	r.mesh_tax_clerk       = upload_req(gpu, build_tax_clerk_mesh(), &upload_ok)
	r.mesh_donkey_head     = upload_req(gpu, build_donkey_head_mesh(), &upload_ok)
	r.mesh_merchant_leg     = upload_req(gpu, build_leg_mesh({0.18, 0.28, 0.44, MAT_MATTE}), &upload_ok)
	r.mesh_traveler_leg     = upload_req(gpu, build_leg_mesh({0.26, 0.24, 0.22, MAT_MATTE}), &upload_ok)
	r.mesh_merchant_arm_l   = upload_req(gpu, build_merchant_arm_l_mesh(), &upload_ok)
	r.mesh_merchant_baskets = upload_req(gpu, build_merchant_baskets_mesh(), &upload_ok)
	r.mesh_traveler_arm_l   = upload_req(gpu, build_traveler_arm_mesh(-1.0), &upload_ok)
	r.mesh_traveler_arm_r   = upload_req(gpu, build_traveler_arm_mesh( 1.0), &upload_ok)
	r.mesh_seated_sip_arm   = upload_req(gpu, build_seated_sip_arm_mesh(), &upload_ok)
	if !upload_ok {
		return false
	}

	// 5 canonical hat-variant meshes ("guapimao", "douli", "scholar", "monk", "official")
	default_robes := [5][3]f32{
		{0.34, 0.24, 0.26}, // guapimao merchant silk
		{0.24, 0.32, 0.42}, // douli porter indigo
		{0.34, 0.40, 0.48}, // scholar slate
		{0.48, 0.44, 0.35}, // monk ash
		{0.18, 0.22, 0.34}, // official navy
	}
	hat_styles := CUSTOMER_HAT_STYLES
	for i in 0 ..< 5 {
		r.mesh_customers_by_hat[i]        = upload_req(gpu, build_customer_mesh_styled(default_robes[i], hat_styles[i]), &upload_ok)
		r.mesh_customers_seated_by_hat[i] = upload_req(gpu, build_customer_seated_mesh_styled(default_robes[i], hat_styles[i]), &upload_ok)
	}
	// Gender- & youth-matched roadside encounter traveler variants (female coiffure + clean-shaven youth)
	r.mesh_runner_female_bun    = upload_req(gpu, build_customer_mesh_styled({0.46, 0.30, 0.36}, "guapimao", true, true), &upload_ok)
	r.mesh_runner_female_douli  = upload_req(gpu, build_customer_mesh_styled({0.34, 0.42, 0.32}, "douli",    true, true), &upload_ok)
	r.mesh_runner_clean_scholar = upload_req(gpu, build_customer_mesh_styled({0.34, 0.40, 0.48}, "scholar",  false, true), &upload_ok)
	r.mesh_runner_clean_douli   = upload_req(gpu, build_customer_mesh_styled({0.26, 0.34, 0.44}, "douli",    false, true), &upload_ok)
	if !upload_ok {
		return false
	}

	// Distinct per-archetype meshes so all 20 Mid-Qing travelers wear their exact robe_rgb + hat_style
	// and gender-matched coiffure / facial sculpts without tinting skin or accessories.
	reserve(&r.mesh_travelers, len(g.archetypes))
	reserve(&r.mesh_travelers_seated, len(g.archetypes))
	for a in g.archetypes {
		is_f := a.female || infer_female_name(a.archetype)
		is_cs := a.clean_shaven || is_f
		append(&r.mesh_travelers, upload_req(gpu, build_customer_mesh_styled(a.robe_rgb, a.hat_style, is_f, is_cs), &upload_ok))
		append(&r.mesh_travelers_seated, upload_req(gpu, build_customer_seated_mesh_styled(a.robe_rgb, a.hat_style, is_f, is_cs), &upload_ok))
	}
	if !upload_ok {
		return false
	}

	// Distinct per-companion meshes so all 6 recurring souls wear their exact robe_rgb, hat_style & gender sculpt.
	reserve(&r.mesh_companions, len(g.companions_def))
	reserve(&r.mesh_companions_seated, len(g.companions_def))
	for comp, ci in g.companions_def {
		probe := Customer{companion_idx = ci}
		robe := customer_robe_rgb(g, probe)
		hat := customer_hat_style(g, probe)
		is_f := comp.female || infer_female_name(comp.name) || infer_female_name(comp.title)
		is_cs := comp.clean_shaven || is_f
		append(&r.mesh_companions, upload_req(gpu, build_customer_mesh_styled(robe, hat, is_f, is_cs), &upload_ok))
		append(&r.mesh_companions_seated, upload_req(gpu, build_customer_seated_mesh_styled(robe, hat, is_f, is_cs), &upload_ok))
	}

	return upload_ok
}

renderer_shutdown :: proc(r: ^Renderer) {
	gpu := r.gpu
	if gpu == nil {
		return
	}
	_ = sdl.WaitForGPUIdle(gpu)

	release_mesh(gpu, &r.mesh_terrain)
	release_mesh(gpu, &r.mesh_water)
	release_mesh(gpu, &r.mesh_static)
	release_mesh(gpu, &r.mesh_dressed_static)
	release_mesh(gpu, &r.mesh_secrets)
	release_mesh(gpu, &r.mesh_foliage)
	release_mesh(gpu, &r.mesh_dressed_foliage)
	release_mesh(gpu, &r.mesh_foliage_cards)
	release_mesh(gpu, &r.mesh_grass_reeds)
	release_mesh(gpu, &r.mesh_waterfall)
	release_mesh(gpu, &r.mesh_crane)
	release_mesh(gpu, &r.mesh_mist_ribbons)
	release_mesh(gpu, &r.mesh_fireflies)
	release_mesh(gpu, &r.mesh_blossoms)
	release_mesh(gpu, &r.mesh_sampan)
	release_mesh(gpu, &r.mesh_waterwheel)
	release_mesh(gpu, &r.mesh_merchant)
	release_mesh(gpu, &r.mesh_fp_left_hand)
	release_mesh(gpu, &r.mesh_fp_right_hand)
	for i in 0 ..< 3 {
		release_mesh(gpu, &r.mesh_stalls[i])
		release_mesh(gpu, &r.keepsake_meshes[i])
		release_mesh(gpu, &r.mesh_teapots[i])
	}
	release_mesh(gpu, &r.mesh_tea_stream)
	release_mesh(gpu, &r.mesh_steam)
	release_mesh(gpu, &r.mesh_liquid_cube)
	release_mesh(gpu, &r.mesh_wild_grove)
	release_mesh(gpu, &r.mesh_tax_clerk)
	release_mesh(gpu, &r.mesh_donkey_head)
	release_mesh(gpu, &r.mesh_merchant_leg)
	release_mesh(gpu, &r.mesh_traveler_leg)
	release_mesh(gpu, &r.mesh_merchant_arm_l)
	release_mesh(gpu, &r.mesh_merchant_baskets)
	release_mesh(gpu, &r.mesh_traveler_arm_l)
	release_mesh(gpu, &r.mesh_traveler_arm_r)
	release_mesh(gpu, &r.mesh_seated_sip_arm)
	for i in 0 ..< 5 {
		release_mesh(gpu, &r.mesh_customers_by_hat[i])
		release_mesh(gpu, &r.mesh_customers_seated_by_hat[i])
	}
	release_mesh(gpu, &r.mesh_runner_female_bun)
	release_mesh(gpu, &r.mesh_runner_female_douli)
	release_mesh(gpu, &r.mesh_runner_clean_scholar)
	release_mesh(gpu, &r.mesh_runner_clean_douli)
	for i in 0 ..< len(r.mesh_travelers) {
		release_mesh(gpu, &r.mesh_travelers[i])
	}
	delete(r.mesh_travelers)
	r.mesh_travelers = nil
	for i in 0 ..< len(r.mesh_travelers_seated) {
		release_mesh(gpu, &r.mesh_travelers_seated[i])
	}
	delete(r.mesh_travelers_seated)
	r.mesh_travelers_seated = nil
	for i in 0 ..< len(r.mesh_companions) {
		release_mesh(gpu, &r.mesh_companions[i])
	}
	delete(r.mesh_companions)
	r.mesh_companions = nil
	for i in 0 ..< len(r.mesh_companions_seated) {
		release_mesh(gpu, &r.mesh_companions_seated[i])
	}
	delete(r.mesh_companions_seated)
	r.mesh_companions_seated = nil

	if r.ui_vbuf != nil         { sdl.ReleaseGPUBuffer(gpu, r.ui_vbuf);            r.ui_vbuf = nil }
	if r.ui_transfer != nil     { sdl.ReleaseGPUTransferBuffer(gpu, r.ui_transfer); r.ui_transfer = nil }
	if r.font_sampler != nil    { sdl.ReleaseGPUSampler(gpu, r.font_sampler);      r.font_sampler = nil }
	if r.font_tex != nil        { sdl.ReleaseGPUTexture(gpu, r.font_tex);          r.font_tex = nil }
	if r.fol_sampler != nil      { sdl.ReleaseGPUSampler(gpu, r.fol_sampler);       r.fol_sampler = nil }
	if r.fol_nrm_array != nil    { sdl.ReleaseGPUTexture(gpu, r.fol_nrm_array);     r.fol_nrm_array = nil }
	if r.fol_tex_array != nil    { sdl.ReleaseGPUTexture(gpu, r.fol_tex_array);     r.fol_tex_array = nil }
	if r.mat_sampler != nil      { sdl.ReleaseGPUSampler(gpu, r.mat_sampler);       r.mat_sampler = nil }
	if r.mat_nrm_array != nil    { sdl.ReleaseGPUTexture(gpu, r.mat_nrm_array);     r.mat_nrm_array = nil }
	if r.mat_tex_array != nil    { sdl.ReleaseGPUTexture(gpu, r.mat_tex_array);     r.mat_tex_array = nil }
	if r.shadow_sampler != nil   { sdl.ReleaseGPUSampler(gpu, r.shadow_sampler);    r.shadow_sampler = nil }
	if r.shadow_tex != nil       { sdl.ReleaseGPUTexture(gpu, r.shadow_tex);        r.shadow_tex = nil }
	if r.scene_sampler != nil    { sdl.ReleaseGPUSampler(gpu, r.scene_sampler);     r.scene_sampler = nil }
	if r.normal_sampler != nil   { sdl.ReleaseGPUSampler(gpu, r.normal_sampler);    r.normal_sampler = nil }
	if r.depth_sampler != nil    { sdl.ReleaseGPUSampler(gpu, r.depth_sampler);     r.depth_sampler = nil }
	release_scene_targets(r)
	if r.ui_pipeline != nil              { sdl.ReleaseGPUGraphicsPipeline(gpu, r.ui_pipeline);              r.ui_pipeline = nil }
	if r.post_pipeline != nil            { sdl.ReleaseGPUGraphicsPipeline(gpu, r.post_pipeline);            r.post_pipeline = nil }
	if r.sky_pipeline != nil             { sdl.ReleaseGPUGraphicsPipeline(gpu, r.sky_pipeline);             r.sky_pipeline = nil }
	if r.bloom_up_pipeline != nil        { sdl.ReleaseGPUGraphicsPipeline(gpu, r.bloom_up_pipeline);        r.bloom_up_pipeline = nil }
	if r.bloom_down_pipeline != nil      { sdl.ReleaseGPUGraphicsPipeline(gpu, r.bloom_down_pipeline);      r.bloom_down_pipeline = nil }
	if r.bloom_prefilter_pipeline != nil { sdl.ReleaseGPUGraphicsPipeline(gpu, r.bloom_prefilter_pipeline); r.bloom_prefilter_pipeline = nil }
	if r.mist_pipeline != nil            { sdl.ReleaseGPUGraphicsPipeline(gpu, r.mist_pipeline);            r.mist_pipeline = nil }
	if r.steam_pipeline != nil           { sdl.ReleaseGPUGraphicsPipeline(gpu, r.steam_pipeline);           r.steam_pipeline = nil }
	if r.water_pipeline != nil           { sdl.ReleaseGPUGraphicsPipeline(gpu, r.water_pipeline);           r.water_pipeline = nil }
	if r.foliage_pipeline != nil         { sdl.ReleaseGPUGraphicsPipeline(gpu, r.foliage_pipeline);         r.foliage_pipeline = nil }
	if r.world_pipeline != nil           { sdl.ReleaseGPUGraphicsPipeline(gpu, r.world_pipeline);           r.world_pipeline = nil }
	if r.shadow_pipeline != nil          { sdl.ReleaseGPUGraphicsPipeline(gpu, r.shadow_pipeline);          r.shadow_pipeline = nil }

	delete(r.ui_verts)
	r.ui_verts = nil
	r.gpu = nil
}

@(private)
hat_style_index :: proc(hat: string) -> int {
	for name, i in CUSTOMER_HAT_STYLES {
		if hat == name {
			return i
		}
	}
	return 0
}

@(private)
load_shader :: proc(gpu: ^sdl.GPUDevice, path: string, stage: sdl.GPUShaderStage, samplers, uniforms: u32, entrypoint: cstring = "") -> ^sdl.GPUShader {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintln("Missing shader file:", path, err)
		return nil
	}
	defer delete(data)

	entry: cstring = entrypoint
	if entry == "" {
		entry = (stage == .VERTEX) ? "VSMain" : "PSMain"
	}
	info := sdl.GPUShaderCreateInfo{
		code_size           = len(data),
		code                = raw_data(data),
		entrypoint          = entry,
		format              = {.DXIL},
		stage               = stage,
		num_samplers        = samplers,
		num_uniform_buffers = uniforms,
	}
	sh := sdl.CreateGPUShader(gpu, info)
	if sh == nil {
		fmt.eprintln("CreateGPUShader failed for", path, ":", sdl.GetError())
	}
	return sh
}

@(private)
upload_mesh :: proc(gpu: ^sdl.GPUDevice, mesh_in: Mesh_Data) -> (GPU_Mesh, bool) {
	m := mesh_in
	defer mesh_destroy(&m)

	vbytes := u32(len(m.verts) * size_of(Vertex3D))
	ibytes := u32(len(m.indices) * size_of(u32))
	if vbytes == 0 || ibytes == 0 {
		return {}, true
	}

	vbuf := sdl.CreateGPUBuffer(gpu, {usage = {.VERTEX}, size = vbytes})
	ibuf := sdl.CreateGPUBuffer(gpu, {usage = {.INDEX}, size = ibytes})
	tbuf := sdl.CreateGPUTransferBuffer(gpu, {usage = .UPLOAD, size = vbytes + ibytes})
	if vbuf == nil || ibuf == nil || tbuf == nil {
		if tbuf != nil { sdl.ReleaseGPUTransferBuffer(gpu, tbuf) }
		if ibuf != nil { sdl.ReleaseGPUBuffer(gpu, ibuf) }
		if vbuf != nil { sdl.ReleaseGPUBuffer(gpu, vbuf) }
		fmt.eprintln("upload_mesh: GPU buffer allocation failed:", sdl.GetError())
		return {}, false
	}
	defer sdl.ReleaseGPUTransferBuffer(gpu, tbuf)

	dst := cast([^]u8)sdl.MapGPUTransferBuffer(gpu, tbuf, false)
	if dst == nil {
		sdl.ReleaseGPUBuffer(gpu, ibuf)
		sdl.ReleaseGPUBuffer(gpu, vbuf)
		fmt.eprintln("upload_mesh: MapGPUTransferBuffer failed:", sdl.GetError())
		return {}, false
	}
	mem.copy(dst, raw_data(m.verts), int(vbytes))
	mem.copy(dst[vbytes:], raw_data(m.indices), int(ibytes))
	sdl.UnmapGPUTransferBuffer(gpu, tbuf)

	cmd := sdl.AcquireGPUCommandBuffer(gpu)
	if cmd == nil {
		sdl.ReleaseGPUBuffer(gpu, ibuf)
		sdl.ReleaseGPUBuffer(gpu, vbuf)
		fmt.eprintln("upload_mesh: AcquireGPUCommandBuffer failed:", sdl.GetError())
		return {}, false
	}
	cp := sdl.BeginGPUCopyPass(cmd)
	if cp == nil {
		_ = sdl.CancelGPUCommandBuffer(cmd)
		sdl.ReleaseGPUBuffer(gpu, ibuf)
		sdl.ReleaseGPUBuffer(gpu, vbuf)
		fmt.eprintln("upload_mesh: BeginGPUCopyPass failed:", sdl.GetError())
		return {}, false
	}
	sdl.UploadToGPUBuffer(cp, {transfer_buffer = tbuf, offset = 0}, {buffer = vbuf, offset = 0, size = vbytes}, false)
	sdl.UploadToGPUBuffer(cp, {transfer_buffer = tbuf, offset = vbytes}, {buffer = ibuf, offset = 0, size = ibytes}, false)
	sdl.EndGPUCopyPass(cp)
	if !sdl.SubmitGPUCommandBuffer(cmd) {
		sdl.ReleaseGPUBuffer(gpu, ibuf)
		sdl.ReleaseGPUBuffer(gpu, vbuf)
		fmt.eprintln("upload_mesh: SubmitGPUCommandBuffer failed:", sdl.GetError())
		return {}, false
	}

	return GPU_Mesh{vbuf = vbuf, ibuf = ibuf, index_count = u32(len(m.indices))}, true
}

@(private)
release_mesh :: proc(gpu: ^sdl.GPUDevice, m: ^GPU_Mesh) {
	if m.vbuf != nil { sdl.ReleaseGPUBuffer(gpu, m.vbuf); m.vbuf = nil }
	if m.ibuf != nil { sdl.ReleaseGPUBuffer(gpu, m.ibuf); m.ibuf = nil }
	m.index_count = 0
}

@(private)
upload_font_atlas :: proc(r: ^Renderer) -> bool {
	sys, pixels := build_serif_font_atlas()
	defer delete(pixels)
	r.font_sys = sys

	if len(pixels) == 0 || sys.tex_w == 0 || sys.tex_h == 0 {
		fmt.eprintln("build_serif_font_atlas returned empty atlas!")
		return false
	}

	r.font_tex = sdl.CreateGPUTexture(r.gpu, {
		type                 = .D2,
		format               = .R8G8B8A8_UNORM,
		usage                = {.SAMPLER},
		width                = sys.tex_w,
		height               = sys.tex_h,
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	if r.font_tex == nil {
		fmt.eprintln("CreateGPUTexture(font) failed:", sdl.GetError())
		return false
	}

	filter := sys.using_ttf ? sdl.GPUFilter.LINEAR : sdl.GPUFilter.NEAREST
	r.font_sampler = sdl.CreateGPUSampler(r.gpu, {
		min_filter     = filter,
		mag_filter     = filter,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	if r.font_sampler == nil {
		fmt.eprintln("CreateGPUSampler(font) failed:", sdl.GetError())
		return false
	}

	pix_bytes := u32(len(pixels))
	tbuf := sdl.CreateGPUTransferBuffer(r.gpu, {usage = .UPLOAD, size = pix_bytes})
	if tbuf == nil {
		fmt.eprintln("upload_font_atlas: CreateGPUTransferBuffer failed:", sdl.GetError())
		return false
	}
	defer sdl.ReleaseGPUTransferBuffer(r.gpu, tbuf)

	dst := sdl.MapGPUTransferBuffer(r.gpu, tbuf, false)
	if dst == nil {
		fmt.eprintln("upload_font_atlas: MapGPUTransferBuffer failed:", sdl.GetError())
		return false
	}
	mem.copy(dst, raw_data(pixels), int(pix_bytes))
	sdl.UnmapGPUTransferBuffer(r.gpu, tbuf)

	cmd := sdl.AcquireGPUCommandBuffer(r.gpu)
	if cmd == nil {
		return false
	}
	cp := sdl.BeginGPUCopyPass(cmd)
	if cp == nil {
		_ = sdl.CancelGPUCommandBuffer(cmd)
		return false
	}
	sdl.UploadToGPUTexture(
		cp,
		{transfer_buffer = tbuf, offset = 0, pixels_per_row = sys.tex_w, rows_per_layer = sys.tex_h},
		{texture = r.font_tex, w = sys.tex_w, h = sys.tex_h, d = 1},
		false,
	)
	sdl.EndGPUCopyPass(cp)
	return sdl.SubmitGPUCommandBuffer(cmd)
}

@(private)
release_scene_targets :: proc(r: ^Renderer) {
	if r.gpu == nil {
		return
	}
	if r.scene_color_tex != nil {
		sdl.ReleaseGPUTexture(r.gpu, r.scene_color_tex)
		r.scene_color_tex = nil
	}
	if r.normal_tex != nil {
		sdl.ReleaseGPUTexture(r.gpu, r.normal_tex)
		r.normal_tex = nil
	}
	if r.depth_tex != nil {
		sdl.ReleaseGPUTexture(r.gpu, r.depth_tex)
		r.depth_tex = nil
	}
	for i in 0 ..< len(r.bloom_mips) {
		if r.bloom_mips[i] != nil {
			sdl.ReleaseGPUTexture(r.gpu, r.bloom_mips[i])
			r.bloom_mips[i] = nil
		}
		r.bloom_w[i] = 0
		r.bloom_h[i] = 0
	}
	r.target_w = 0
	r.target_h = 0
}

@(private)
ensure_scene_targets :: proc(r: ^Renderer, w, h: u32) -> bool {
	if w == 0 || h == 0 {
		return false
	}
	if r.scene_color_tex != nil && r.normal_tex != nil && r.depth_tex != nil &&
	   r.bloom_mips[0] != nil && r.bloom_mips[1] != nil && r.bloom_mips[2] != nil && r.bloom_mips[3] != nil &&
	   r.target_w == w && r.target_h == h {
		return true
	}
	release_scene_targets(r)

	r.scene_color_tex = sdl.CreateGPUTexture(r.gpu, {
		type                 = .D2,
		format               = r.scene_fmt,
		usage                = {.COLOR_TARGET, .SAMPLER},
		width                = w,
		height               = h,
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	if r.scene_color_tex == nil {
		fmt.eprintln("CreateGPUTexture(scene_color_tex) failed:", sdl.GetError())
		release_scene_targets(r)
		return false
	}

	r.normal_tex = sdl.CreateGPUTexture(r.gpu, {
		type                 = .D2,
		format               = .R8G8B8A8_UNORM,
		usage                = {.COLOR_TARGET, .SAMPLER},
		width                = w,
		height               = h,
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	if r.normal_tex == nil {
		fmt.eprintln("CreateGPUTexture(normal_tex) failed:", sdl.GetError())
		release_scene_targets(r)
		return false
	}

	depth_props := sdl.CreateProperties()
	defer sdl.DestroyProperties(depth_props)
	_ = sdl.SetFloatProperty(depth_props, sdl.PROP_GPU_TEXTURE_CREATE_D3D12_CLEAR_DEPTH_FLOAT, 1.0)

	r.depth_tex = sdl.CreateGPUTexture(r.gpu, {
		type                 = .D2,
		format               = .D32_FLOAT,
		usage                = {.DEPTH_STENCIL_TARGET, .SAMPLER},
		width                = w,
		height               = h,
		layer_count_or_depth = 1,
		num_levels           = 1,
		props                = depth_props,
	})
	if r.depth_tex == nil {
		fmt.eprintln("CreateGPUTexture(depth_tex) failed:", sdl.GetError())
		release_scene_targets(r)
		return false
	}

	// 4-mip Dual-Kawase / Tent HDR bloom pyramid (w/2, w/4, w/8, w/16) in FP16 scene_fmt
	bw := w
	bh := h
	for i in 0 ..< len(r.bloom_mips) {
		bw = max(bw / 2, 1)
		bh = max(bh / 2, 1)
		r.bloom_w[i] = bw
		r.bloom_h[i] = bh
		r.bloom_mips[i] = sdl.CreateGPUTexture(r.gpu, {
			type                 = .D2,
			format               = r.scene_fmt,
			usage                = {.COLOR_TARGET, .SAMPLER},
			width                = bw,
			height               = bh,
			layer_count_or_depth = 1,
			num_levels           = 1,
		})
		if r.bloom_mips[i] == nil {
			fmt.eprintln("CreateGPUTexture(bloom_mips) failed:", sdl.GetError())
			release_scene_targets(r)
			return false
		}
	}

	r.target_w = w
	r.target_h = h
	return true
}

@(private)
run_bloom_pass :: proc(
	cmd: ^sdl.GPUCommandBuffer,
	pipe: ^sdl.GPUGraphicsPipeline,
	src_tex, dst_tex: ^sdl.GPUTexture,
	sampler: ^sdl.GPUSampler,
	params: Vec4,
	additive: bool,
) {
	target := sdl.GPUColorTargetInfo{
		texture  = dst_tex,
		load_op  = additive ? .LOAD : .DONT_CARE,
		store_op = .STORE,
		cycle    = false,
	}
	bpass := sdl.BeginGPURenderPass(cmd, &target, 1, nil)
	sdl.BindGPUGraphicsPipeline(bpass, pipe)
	samp_bind := sdl.GPUTextureSamplerBinding{
		texture = src_tex,
		sampler = sampler,
	}
	sdl.BindGPUFragmentSamplers(bpass, 0, &samp_bind, 1)
	u := Bloom_Uniforms{params = params}
	sdl.PushGPUFragmentUniformData(cmd, 0, &u, size_of(u))
	sdl.DrawGPUPrimitives(bpass, 3, 1, 0, 0)
	sdl.EndGPURenderPass(bpass)
}

// =========================================================================
// MAIN FRAME RENDER (Pass 0: Shadow -> Pass 1: MRT 3D -> Pass 1.5: Bloom -> Pass 2: Post -> Pass 3: HUD)
// =========================================================================
renderer_draw_frame :: proc(r: ^Renderer, g: ^Game_State, capture_path: string = "") -> (captured: bool) {
	cmd := sdl.AcquireGPUCommandBuffer(r.gpu)
	if cmd == nil {
		return
	}

	swapchain: ^sdl.GPUTexture
	sw, sh: u32
	if !sdl.WaitAndAcquireGPUSwapchainTexture(cmd, r.window, &swapchain, &sw, &sh) || swapchain == nil || sw == 0 || sh == 0 {
		_ = sdl.SubmitGPUCommandBuffer(cmd)
		return
	}

	if !ensure_scene_targets(r, sw, sh) {
		_ = sdl.SubmitGPUCommandBuffer(cmd)
		return
	}

	cap_tex: ^sdl.GPUTexture = nil
	dl_buf: ^sdl.GPUTransferBuffer = nil
	final_target := swapchain
	if len(capture_path) > 0 {
		cap_tex = sdl.CreateGPUTexture(r.gpu, {
			type                 = .D2,
			format               = r.swap_fmt,
			usage                = {.COLOR_TARGET, .SAMPLER},
			width                = sw,
			height               = sh,
			layer_count_or_depth = 1,
			num_levels           = 1,
		})
		dl_buf = sdl.CreateGPUTransferBuffer(r.gpu, {
			usage = .DOWNLOAD,
			size  = sw * sh * 4,
		})
		if cap_tex != nil && dl_buf != nil {
			final_target = cap_tex
		} else {
			if dl_buf != nil  { sdl.ReleaseGPUTransferBuffer(r.gpu, dl_buf); dl_buf = nil }
			if cap_tex != nil { sdl.ReleaseGPUTexture(r.gpu, cap_tex);       cap_tex = nil }
		}
	}

	// High-DPI logical virtual canvas keeps 1280x720-tuned HUD panels razor-sharp at 1080p/1440p/4K
	// while clamping logical width >= 832 on tall/portrait windows so modals never crush horizontally.
	ui_s := max(min(f32(sh) / 720.0, f32(sw) / 832.0), 1.0)
	vw := f32(sw) / ui_s
	vh := f32(sh) / ui_s

	aspect := f32(sw) / f32(sh)
	fov := (g.mode == .Brewing_Counter) ? f32(60.0 * math.PI / 180.0) : f32(58.0 * math.PI / 180.0)
	proj := perspective_zo_rh(fov, aspect, CAM_NEAR, CAM_FAR)
	view := look_at_rh(g.cam_pos, g.cam_target, {0, 1, 0})
	vp := proj * view

	// Build 2D HUD geometry & upload BEFORE opening render passes (SDL3 GPU rule)
	build_hud(r, g, vw, vh, vp)
	ui_vert_count := u32(min(len(r.ui_verts), MAX_UI_VERTS))
	if ui_vert_count > 0 {
		bytes := ui_vert_count * size_of(VertexUI)
		dst := sdl.MapGPUTransferBuffer(r.gpu, r.ui_transfer, true)
		if dst != nil {
			mem.copy(dst, raw_data(r.ui_verts), int(bytes))
			sdl.UnmapGPUTransferBuffer(r.gpu, r.ui_transfer)

			cp := sdl.BeginGPUCopyPass(cmd)
			if cp != nil {
				sdl.UploadToGPUBuffer(cp, {transfer_buffer = r.ui_transfer, offset = 0}, {buffer = r.ui_vbuf, offset = 0, size = bytes}, true)
				sdl.EndGPUCopyPass(cp)
			} else {
				ui_vert_count = 0
			}
		} else {
			ui_vert_count = 0
		}
	}

	// Compute living day/night sky & mineral-pigment lighting palette + weather modifiers
	sky, sun_dir, sun_col, shadow_col, fog_col, sky_hor, sky_zen, night_glow := compute_lighting(g.day_time, g.shader_style)
	fog_params := Vec4{28.0, 148.0, 2.2, 0.20}
	wind_strength: f32 = 1.00
	godray_mult: f32 = 1.0
	shadow_mult: f32 = 1.0
	mist_alpha: f32 = 0.92
	weather_rain: f32 = 0.0
	switch g.weather {
	case .Clear:
		// Crisp sunlit Shan-Shui mountain clarity; distant karst peaks dissolve like silk mineral washes
	case .Misty:
		fog_params = {12.0, 88.0, 3.8, 0.26}
		mist_jade := Vec3{0.72, 0.82, 0.80}
		fog_col = lerp_vec4(fog_col, {mist_jade.x, mist_jade.y, mist_jade.z, fog_col.w}, 0.22)
		sky_hor = lerp_vec3(sky_hor, mist_jade, 0.22)
		wind_strength = 0.78
		godray_mult = 0.45
		mist_alpha = 0.99
	case .Rainy:
		// Preserve deep sapphire-indigo skies at night while daytime rain shifts to cool mountain slate
		slate := lerp_vec3({0.34, 0.41, 0.50}, {0.055, 0.095, 0.185}, night_glow)
		sky_hor = lerp_vec3(sky_hor, slate, 0.35)
		sky_zen = lerp_vec3(sky_zen, slate, 0.35)
		fog_col = lerp_vec4(fog_col, {slate.x, slate.y, slate.z, fog_col.w}, 0.35)
		fog_params = {16.0, 104.0, 2.8, 0.22}
		wind_strength = 1.65
		godray_mult = 0.20
		shadow_mult = 0.50
		weather_rain = 0.92
		mist_alpha = 0.96
	}
	t := g.elapsed_time
	w := wind_strength
	is_night := g.day_time >= 0.62
	celestial_dir := sun_dir
	if is_night {
		moon_t := clamp((g.day_time - 0.62) / 0.38, 0.0, 1.0)
		moon_ang := moon_t * math.PI
		celestial_dir = vec3_norm({math.cos(moon_ang) * 0.78, 0.28 + math.sin(moon_ang) * 0.56, -0.52})
	}

	// ---------------------------------------------------------------------
	// PASS 0: 4096x4096 DIRECTIONAL SHADOW MAP (Texel-Snapped Ortho [0,1])
	// ---------------------------------------------------------------------
	shadow_r: f32 = 38.0
	shadow_near: f32 = 1.0
	shadow_far: f32 = 152.0
	shadow_dist: f32 = 72.0
	cam_fwd_raw := g.cam_target - g.cam_pos
	cam_fwd_xz := Vec3{cam_fwd_raw.x, 0, cam_fwd_raw.z}
	fwd_xz_len := math.sqrt(cam_fwd_xz.x * cam_fwd_xz.x + cam_fwd_xz.z * cam_fwd_xz.z)
	if fwd_xz_len > 1e-4 {
		cam_fwd_xz /= fwd_xz_len
	} else {
		cam_fwd_xz = {0, 0, 1}
	}
	shadow_focus := (g.mode == .Title_Screen) ? g.cam_target : (g.merchant.pos + cam_fwd_xz * 6.5)
	if g.mode == .Brewing_Counter {
		shadow_focus = g.merchant.stall_pos + cam_fwd_xz * 3.5
	}
	shadow_up := (abs(celestial_dir.y) > 0.95) ? Vec3{0, 0, 1} : Vec3{0, 1, 0}
	tmp_view := look_at_rh(shadow_focus + celestial_dir * shadow_dist, shadow_focus, shadow_up)
	texel_world := (2.0 * shadow_r) / f32(SHADOW_MAP_SIZE)
	fx := tmp_view[0, 0] * shadow_focus.x + tmp_view[0, 1] * shadow_focus.y + tmp_view[0, 2] * shadow_focus.z
	fy := tmp_view[1, 0] * shadow_focus.x + tmp_view[1, 1] * shadow_focus.y + tmp_view[1, 2] * shadow_focus.z
	right_v := Vec3{tmp_view[0, 0], tmp_view[0, 1], tmp_view[0, 2]}
	up_v    := Vec3{tmp_view[1, 0], tmp_view[1, 1], tmp_view[1, 2]}
	snap_dx := math.floor(fx / texel_world + 0.5) * texel_world - fx
	snap_dy := math.floor(fy / texel_world + 0.5) * texel_world - fy
	snapped_focus := shadow_focus + right_v * snap_dx + up_v * snap_dy
	light_view := look_at_rh(snapped_focus + celestial_dir * shadow_dist, snapped_focus, shadow_up)
	light_proj := ortho_zo_rh(-shadow_r, shadow_r, -shadow_r, shadow_r, shadow_near, shadow_far)
	light_vp := light_proj * light_view

	ident := mat4_identity()
	shadow_depth_target := sdl.GPUDepthStencilTargetInfo{
		texture          = r.shadow_tex,
		clear_depth      = 1.0,
		load_op          = .CLEAR,
		store_op         = .STORE,
		stencil_load_op  = .DONT_CARE,
		stencil_store_op = .DONT_CARE,
		cycle            = false,
	}
	shadow_pass := sdl.BeginGPURenderPass(cmd, nil, 0, &shadow_depth_target)
	sdl.BindGPUGraphicsPipeline(shadow_pass, r.shadow_pipeline)
	shadow_fol_bind := sdl.GPUTextureSamplerBinding{
		texture = r.fol_tex_array,
		sampler = r.fol_sampler,
	}
	sdl.BindGPUFragmentSamplers(shadow_pass, 0, &shadow_fol_bind, 1)

	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_terrain,         light_vp, ident, {t, w, 0.0, 1.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_static,          light_vp, ident, {t, w, 0.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_dressed_static,  light_vp, ident, {t, w, 0.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_secrets,         light_vp, ident, {t, w, 0.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_wild_grove,      light_vp, ident, {t, w, 0.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_foliage,         light_vp, ident, {t, w, 1.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_dressed_foliage, light_vp, ident, {t, w, 1.0, 0.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_foliage_cards,   light_vp, ident, {t, w, 1.0, 2.0})
	draw_shadow_mesh(cmd, shadow_pass, &r.mesh_grass_reeds,     light_vp, ident, {t, w, 6.0, 2.0})

	// Bobbing river sampans & rotating bridge-side water-wheel cast animated shadows
	{
		sampan_idx := 0
		for p in g.world_props {
			if p.kind == "sampan" {
				draw_shadow_mesh(cmd, shadow_pass, &r.mesh_sampan, light_vp, sampan_model_mat(p, t, sampan_idx), {t, w, 0.0, 0.0})
				sampan_idx += 1
			}
		}
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_waterwheel, light_vp, waterwheel_model_mat(t), {t, w, 0.0, 0.0})
	}

	if g.mode != .Brewing_Counter {
		m_mat, l_leg, r_leg, m_arm_l, m_baskets := merchant_anim_mats(g, t)
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_merchant,         light_vp, m_mat,     {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_merchant_leg,     light_vp, l_leg,     {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_merchant_leg,     light_vp, r_leg,     {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_merchant_arm_l,   light_vp, m_arm_l,   {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_merchant_baskets, light_vp, m_baskets, {t, w, 0.0, 0.0})
	}
	if g.merchant.stall_pitched {
		tier_idx := int(g.merchant.stall_tier)
		stall_mat := mat4_trs(g.merchant.stall_pos, 0, g.merchant.stall_yaw, {1, 1, 1})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_stalls[tier_idx], light_vp, stall_mat, {t, w, 0.0, 0.0})
		ks_cy: f32 = 0.90
		if g.merchant.stall_tier == .Handcart        { ks_cy = 1.02 }
		if g.merchant.stall_tier == .Mobile_Teahouse { ks_cy = 1.12 }
		ks_mat := mat4_trs(g.merchant.stall_pos + Vec3{0, ks_cy, 0}, 0, g.merchant.stall_yaw, {1, 1, 1})
		for ki in 0 ..< 3 {
			if g.companions[ki].keepsake_gifted {
				draw_shadow_mesh(cmd, shadow_pass, &r.keepsake_meshes[ki], light_vp, ks_mat, {t, w, 0.0, 0.0})
			}
		}
		if g.merchant.stall_tier == .Mobile_Teahouse {
			nod_pitch := 0.06 + math.sin(t * 1.15) * 0.07
			look_yaw  := math.sin(t * 0.62) * 0.14
			head_local := mat4_trs(DONKEY_HEAD_STALL_LOCAL, nod_pitch, DONKEY_STALL_YAW + look_yaw, {1, 1, 1})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_donkey_head, light_vp, stall_mat * head_local, {t, w, 0.0, 0.0})
		}
	} else if g.mode == .Stall_Confirm {
		tier_idx := int(g.merchant.stall_tier)
		preview_mat := mat4_trs(g.stall_confirm_pos, 0, g.stall_confirm_yaw, {1, 1, 1})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_stalls[tier_idx], light_vp, preview_mat, {t, w, 0.0, 0.0})
		if g.merchant.stall_tier == .Mobile_Teahouse {
			head_local := mat4_trs(DONKEY_HEAD_STALL_LOCAL, 0.06, DONKEY_STALL_YAW, {1, 1, 1})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_donkey_head, light_vp, preview_mat * head_local, {t, w, 0.0, 0.0})
		}
	}
	if g.tax_clerk.active {
		tc := &g.tax_clerk
		tc_moving := g.mode != .Tax_Confrontation && g.mode != .Pause_Menu
		tc_run: f32 = tc.approaching ? 0.30 : 0.0
		tc_talking := g.mode == .Tax_Confrontation
		tc_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(tc.pos, tc.yaw, tc.walk_phase, tc_moving, t, 0.7, 0.048, tc_run, tc_talking)
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_tax_clerk,      light_vp, tc_mat, {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, l_leg,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, r_leg,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_l, light_vp, l_arm,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_r, light_vp, r_arm,  {t, w, 0.0, 0.0})
	}
	if g.encounter_runner.active {
		er := &g.encounter_runner
		er_moving := (er.state == .Running_To_Player || er.state == .Departing) && g.mode != .Pause_Menu
		er_run: f32 = (er.state == .Running_To_Player) ? 1.0 : ((er.state == .Departing) ? 0.30 : 0.0)
		er_talking := (er.state == .Talking || g.mode == .Roadside_Event)
		er_mesh := encounter_runner_mesh_ptr(r, er^)
		er_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(er.pos, er.yaw, er.walk_phase, er_moving, t, 3.1, 0.055, er_run, er_talking)
		draw_shadow_mesh(cmd, shadow_pass, er_mesh,                light_vp, er_mat, {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, l_leg,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, r_leg,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_l, light_vp, l_arm,  {t, w, 0.0, 0.0})
		draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_r, light_vp, r_arm,  {t, w, 0.0, 0.0})
	}
	for c, ci in g.customers {
		if !c.active {
			continue
		}
		if c.state == .Seated {
			mesh_ptr := customer_seated_mesh_ptr(r, g, c)
			c_talking := g.mode == .Brewing_Counter && ci == g.seated_customer && (g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold)
			c_mat, sip_arm := seated_customer_anim_mats(c.pos, c.yaw, t, ci, c_talking)
			draw_shadow_mesh(cmd, shadow_pass, mesh_ptr,               light_vp, c_mat,   {t, w, 0.0, 0.0})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_seated_sip_arm, light_vp, sip_arm, {t, w, 0.0, 0.0})
		} else {
			mesh_ptr := customer_mesh_ptr(r, g, c)
			c_moving := c.walk_speed > 0.01 && g.mode != .Pause_Menu
			c_phase := t * c.walk_speed * 2.45 + f32(ci) * 1.4
			c_run: f32 = (c.state == .Approaching_Stall && c.walk_speed > 1.75) ? 0.25 : 0.0
			c_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(c.pos, c.yaw, c_phase, c_moving, t, f32(ci) * 1.7, 0.050, c_run, false)
			draw_shadow_mesh(cmd, shadow_pass, mesh_ptr,               light_vp, c_mat, {t, w, 0.0, 0.0})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, l_leg, {t, w, 0.0, 0.0})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_leg,   light_vp, r_leg, {t, w, 0.0, 0.0})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_l, light_vp, l_arm, {t, w, 0.0, 0.0})
			draw_shadow_mesh(cmd, shadow_pass, &r.mesh_traveler_arm_r, light_vp, r_arm, {t, w, 0.0, 0.0})
		}
	}
	sdl.EndGPURenderPass(shadow_pass)

	// ---------------------------------------------------------------------
	// PASS 1A: OPAQUE MRT 3D WORLD PASS (scene_color_tex + normal_tex + depth_tex)
	// ---------------------------------------------------------------------
	color_targets := [2]sdl.GPUColorTargetInfo{
		{
			texture     = r.scene_color_tex,
			clear_color = sdl.FColor{sky.r, sky.g, sky.b, 0.0},
			load_op     = .CLEAR,
			store_op    = .STORE,
			cycle       = false,
		},
		{
			texture     = r.normal_tex,
			clear_color = sdl.FColor{0.5, 0.5, 0.5, 0.0},
			load_op     = .CLEAR,
			store_op    = .STORE,
			cycle       = false,
		},
	}
	depth_target := sdl.GPUDepthStencilTargetInfo{
		texture          = r.depth_tex,
		clear_depth      = 1.0,
		load_op          = .CLEAR,
		store_op         = .STORE,
		stencil_load_op  = .DONT_CARE,
		stencil_store_op = .DONT_CARE,
		cycle            = false,
	}

	pass := sdl.BeginGPURenderPass(cmd, raw_data(color_targets[:]), len(color_targets), &depth_target)
	sdl.BindGPUGraphicsPipeline(pass, r.world_pipeline)

	world_samplers := [5]sdl.GPUTextureSamplerBinding{
		{texture = r.shadow_tex,    sampler = r.shadow_sampler},
		{texture = r.mat_tex_array, sampler = r.mat_sampler},
		{texture = r.mat_nrm_array, sampler = r.mat_sampler},
		{texture = r.fol_tex_array, sampler = r.fol_sampler},
		{texture = r.fol_nrm_array, sampler = r.fol_sampler},
	}
	sdl.BindGPUFragmentSamplers(pass, 0, raw_data(world_samplers[:]), 5)

	// 12 Dynamic Point Lights: Stall brazier/canopy, Inn, Tea Shop, Paifang, Well, Bridge twin lanterns, Millhouse & Northern Pass
	light_pos: [12]Vec4
	light_color: [12]Vec4
	for i in 0 ..< 12 {
		light_pos[i]   = {0, -100, 0, 0}
		light_color[i] = {0, 0, 0, 0}
	}

	stall_cy: f32 = 0.90
	if g.merchant.stall_tier == .Handcart        { stall_cy = 1.02 }
	if g.merchant.stall_tier == .Mobile_Teahouse { stall_cy = 1.12 }

	// Weather-responsive night-rain hospitality lift (strictly 0.0 during morning/daytime!)
	hosp := night_rain_hospitality_weight(night_glow, weather_rain)
	hosp_rad := 1.0 + 0.06 * hosp

	// [0] Pitched Tea Stall brazier (screen-left at +0.58; warm amber key/rim bounce onto teapot, hands & customer!)
	// [1] Pitched Tea Stall canopy lantern (active when Handcart or Mobile Teahouse pitched)
	if g.merchant.stall_pitched {
		if g.mode == .Brewing_Counter {
			b_pos := g.merchant.stall_pos + rot_y({+0.54, stall_cy + 0.38, 0.16}, g.merchant.stall_yaw)
			heat_boost := 0.84 + 0.26 * clamp(g.merchant.brazier_heat, 0.0, 1.0)
			light_pos[0]   = {b_pos.x, b_pos.y, b_pos.z, 9.4}
			light_color[0] = {1.00, 0.54, 0.20, (1.26 + night_glow * 1.12) * heat_boost * light_flicker(t, 0, true)}
		} else {
			b_pos := g.merchant.stall_pos + rot_y({+0.58, stall_cy + 0.48, 0.08}, g.merchant.stall_yaw)
			b_rad := (8.0 + f32(int(g.merchant.stall_tier)) * 2.2) * hosp_rad
			light_pos[0]   = {b_pos.x, b_pos.y, b_pos.z, b_rad}
			light_color[0] = warm_lantern_radiance({1.00, 0.44, 0.12}, (0.76 + night_glow * 1.48) * light_flicker(t, 0, true), hosp)
		}
		if g.merchant.stall_tier != .Biandan_Mat {
			c_loc := (g.merchant.stall_tier == .Handcart) ? Vec3{-0.62, 2.15, -0.35} : Vec3{0.0, 2.18, 0.95}
			c_pos := g.merchant.stall_pos + rot_y(c_loc, g.merchant.stall_yaw)
			c_rad: f32 = ((g.merchant.stall_tier == .Handcart) ? 10.5 : 13.5) * hosp_rad
			c_int := (0.26 + night_glow * 1.50) * light_flicker(t, 1, false)
			if g.mode == .Brewing_Counter {
				c_int = max(c_int, 0.50 * light_flicker(t, 1, false))
				light_pos[1]   = {c_pos.x, c_pos.y, c_pos.z, c_rad}
				light_color[1] = {1.00, 0.64, 0.26, c_int}
			} else {
				light_pos[1]   = {c_pos.x, c_pos.y, c_pos.z, c_rad}
				light_color[1] = warm_lantern_radiance({1.00, 0.60, 0.22}, c_int, hosp)
			}
		}
	}
	// [2] Cloud & Pine Inn entrance porch lantern (~1.65m clear of front plaster wall: gentle honey-gold lift, zero wall blowout!)
	// [3] Cloud & Pine Inn upper courtyard lantern (~1.75m clear of upper plaster wall & balcony)
	{
		inn_y := terrain_height(VILLAGE_INN_POS.x + 3.6, VILLAGE_INN_POS.z)
		inn_base := Vec3{VILLAGE_INN_POS.x + 3.6, inn_y, VILLAGE_INN_POS.z}
		inn_yaw: f32 = -0.18
		inn_hosp := hosp * 0.50
		p2 := inn_base + rot_y({-5.45, 2.75, 0.25}, inn_yaw)
		light_pos[2]   = {p2.x, p2.y, p2.z, 11.5 * (1.0 + 0.03 * hosp)}
		light_color[2] = warm_lantern_radiance({1.00, 0.56, 0.24}, (0.16 + night_glow * 0.92) * light_flicker(t, 2, false), inn_hosp)

		p3 := inn_base + rot_y({-5.55, 4.35, -1.80}, inn_yaw)
		light_pos[3]   = {p3.x, p3.y, p3.z, 9.8 * (1.0 + 0.03 * hosp)}
		light_color[3] = warm_lantern_radiance({1.00, 0.64, 0.30}, (0.12 + night_glow * 0.68) * light_flicker(t, 3, false), inn_hosp)
	}
	// [4] Village Tea Shop display counter lantern
	{
		p := Vec3{SHOP_COUNTER_POS.x, terrain_height(SHOP_COUNTER_POS.x, SHOP_COUNTER_POS.z) + 2.6, SHOP_COUNTER_POS.z + 0.4}
		light_pos[4]   = {p.x, p.y, p.z, 13.0 * hosp_rad}
		light_color[4] = warm_lantern_radiance({1.00, 0.55, 0.20}, (0.22 + night_glow * 1.42) * light_flicker(t, 4, false), hosp)
	}
	// [5] Village Square Ceremonial Paifang archway lantern
	{
		pf_x := road_center_x(21.5)
		p := Vec3{pf_x, terrain_height(pf_x, 21.5) + 4.4, 21.5}
		light_pos[5]   = {p.x, p.y, p.z, 15.5 * hosp_rad}
		light_color[5] = warm_lantern_radiance({1.00, 0.47, 0.16}, (0.22 + night_glow * 1.52) * light_flicker(t, 5, false), hosp)
	}
	// [6] Village Square Well / Southern Cottage warm lantern
	{
		p := Vec3{1.5, terrain_height(1.5, 34.5) + 2.8, 34.5}
		light_pos[6]   = {p.x, p.y, p.z, 14.0 * hosp_rad}
		light_color[6] = warm_lantern_radiance({1.00, 0.58, 0.22}, (0.18 + night_glow * 1.38) * light_flicker(t, 6, false), hosp)
	}
	// [7] Arched Stone Bridge West/South lantern & [8] East/North lantern
	{
		b_cx, b_rz, b_yaw := bridge_frame()
		b_org := Vec3{b_cx, 0, b_rz}
		p_west := b_org + rot_y({-1.30, 6.12, 0.0}, b_yaw)
		p_east := b_org + rot_y({ 1.30, 6.12, 0.0}, b_yaw)
		light_pos[7]   = {p_west.x, p_west.y, p_west.z, 13.5 * hosp_rad}
		light_color[7] = warm_lantern_radiance({1.00, 0.58, 0.20}, (0.26 + night_glow * 1.72) * light_flicker(t, 7, false), hosp)
		light_pos[8]   = {p_east.x, p_east.y, p_east.z, 13.5 * hosp_rad}
		light_color[8] = warm_lantern_radiance({1.00, 0.58, 0.20}, (0.26 + night_glow * 1.72) * light_flicker(t, 8, false), hosp)
	}
	// [9] Riverside Millhouse glowing hearth window
	{
		light_pos[9]   = {-3.6, 2.65, 3.78, 12.5 * hosp_rad}
		light_color[9] = warm_lantern_radiance({1.00, 0.62, 0.24}, (0.24 + night_glow * 1.62) * light_flicker(t, 9, false), hosp)
	}
	// [10] Northern Pass Guard Booth brazier (aligned to mesh_architecture.odin gate-local {-3.25, 0.685, +1.15})
	{
		gx, gz, gyaw := northern_pass_frame()
		p := Vec3{gx, 0, gz} + rot_y({-3.25, 0, 1.15}, gyaw)
		p.y = terrain_height(p.x, p.z) + 0.685
		light_pos[10]   = {p.x, p.y, p.z, 16.0 * hosp_rad}
		light_color[10] = warm_lantern_radiance({1.00, 0.38, 0.10}, (0.65 + night_glow * 1.95) * light_flicker(t, 10, true), hosp)
	}
	// [11] Northern Pass Gate central imperial lantern
	{
		gp_x := NORTHERN_PASS_POS.x
		gp_z := NORTHERN_PASS_POS.z
		p := Vec3{gp_x, terrain_height(gp_x, gp_z) + 4.2, gp_z}
		light_pos[11]   = {p.x, p.y, p.z, 16.5 * hosp_rad}
		light_color[11] = warm_lantern_radiance({1.00, 0.46, 0.14}, (0.26 + night_glow * 1.85) * light_flicker(t, 11, false), hosp)
	}
	// Old Iron-Back Gao's woven bamboo storm lantern on the pitched counter (+0.48, stall_cy + 0.14, +0.34)
	if g.merchant.stall_pitched && g.companions[int(Companion_ID.Gao_Tieshan)].keepsake_gifted {
		gao_slot := -1
		for i in 0 ..< 12 {
			if light_pos[i].w <= 0.01 {
				gao_slot = i
				break
			}
		}
		if gao_slot < 0 {
			// Borrow only a distant landmark light well outside its influence radius from both camera and stall
			best_margin: f32 = 12.0
			for i in 2 ..< 12 {
				lp := Vec3{light_pos[i].x, light_pos[i].y, light_pos[i].z}
				rad := light_pos[i].w
				margin := min(dist_xz(g.cam_pos, lp) - rad, dist_xz(g.merchant.stall_pos, lp) - rad)
				if margin > best_margin {
					best_margin = margin
					gao_slot = i
				}
			}
		}
		if gao_slot >= 0 {
			gp := g.merchant.stall_pos + rot_y({+0.48, stall_cy + 0.14, +0.34}, g.merchant.stall_yaw)
			g_rad: f32 = (g.mode == .Brewing_Counter) ? 3.8 : (4.6 * hosp_rad)
			light_pos[gao_slot] = {gp.x, gp.y, gp.z, g_rad}
			if g.mode == .Brewing_Counter {
				g_int := (0.34 + night_glow * 0.54) * light_flicker(t, gao_slot, false)
				light_color[gao_slot] = {1.00, 0.58, 0.22, g_int}
			} else {
				g_int := (0.28 + night_glow * 0.82) * light_flicker(t, gao_slot, false)
				light_color[gao_slot] = warm_lantern_radiance({1.00, 0.58, 0.22}, g_int, hosp)
			}
		}
	}

	// Smoothly fade directional shadows across sun<->moon handover (day_time 0.62 and 0.0/1.0)
	dusk_fade := smoothstep(0.0, 0.05, abs(g.day_time - 0.62))
	dawn_fade := smoothstep(0.0, 0.04, min(g.day_time, 1.0 - g.day_time))
	shadow_strength: f32 = (is_night ? 0.42 : lerp_f32(0.84, 0.56, clamp(night_glow * 0.72, 0.0, 1.0))) * dusk_fade * dawn_fade * shadow_mult
	frag_u := Fragment_Uniforms{
		camera_pos   = {g.cam_pos.x, g.cam_pos.y, g.cam_pos.z, f32(int(g.shader_style))},
		sun_dir      = {celestial_dir.x, celestial_dir.y, celestial_dir.z, g.day_time},
		sun_color    = sun_col,
		shadow_color = shadow_col,
		fog_color    = fog_col,
		fog_params   = fog_params,
		light_pos    = light_pos,
		light_color  = light_color,
		misc         = {t, g.rain_wetness, 1.0 / f32(SHADOW_MAP_SIZE), shadow_strength},
		wind_params  = {0.8, 0.6, wind_strength, weather_rain},
	}
	sdl.PushGPUFragmentUniformData(cmd, 0, &frag_u, size_of(frag_u))

	// Draw terrain (pass_mode=1.0 analytical splatting), static landmarks, dressed props, secrets & swaying foliage trunks/culms
	draw_mesh(cmd, pass, &r.mesh_terrain,         vp, ident, light_vp, {t, w, 0.0, 1.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_static,          vp, ident, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_dressed_static,  vp, ident, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_secrets,         vp, ident, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_wild_grove,      vp, ident, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_foliage,         vp, ident, light_vp, {t, w, 1.0, 0.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_dressed_foliage, vp, ident, light_vp, {t, w, 1.0, 0.0}, {0, 0, 0, 0})

	// 5 gently soaring red-crowned cranes circling high above the valley (sky disc now painted in post.hlsl)
	{
		Crane_Orbit :: struct { cx, cz, rx, rz, base_y, speed, phase, scale: f32 }
		cranes := [5]Crane_Orbit{
			{-6.0, -14.0, 14.0, 11.0, 21.5,  0.22, 0.00, 1.05},
			{ 7.0,  -8.0, 16.0, 12.0, 24.0, -0.18, 1.40, 1.15},
			{-3.0,   4.0, 18.0, 13.0, 26.5,  0.15, 2.80, 0.95},
			{ 4.0,  14.0, 15.0, 10.0, 22.8, -0.20, 4.10, 1.10},
			{ 0.0, -24.0, 19.0, 14.0, 28.5,  0.14, 5.20, 1.25},
		}
		for co in cranes {
			ang := t * co.speed + co.phase
			px := co.cx + math.cos(ang) * co.rx
			pz := co.cz + math.sin(ang) * co.rz
			py := co.base_y + math.sin(ang * 2.0 + co.phase) * 0.95
			vx := -math.sin(ang) * co.rx * co.speed
			vz :=  math.cos(ang) * co.rz * co.speed
			vy :=  math.cos(ang * 2.0 + co.phase) * 1.90 * co.speed
			h_spd := max(math.sqrt(vx * vx + vz * vz), 0.01)
			yaw := math.atan2(vx, vz)
			pitch := clamp(-math.atan2(vy, h_spd), -0.20, 0.20)
			bank: f32 = (co.speed > 0.0) ? -0.16 : 0.16
			c_mat := mat4_trs({px, py, pz}, pitch, yaw, {co.scale, co.scale, co.scale}) * mat4_rot_z(bank)
			draw_mesh(cmd, pass, &r.mesh_crane, vp, c_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		}
	}

	// Living river life: bobbing sampans & continuously rotating water-wheel (chimney smoke drawn in Pass 1D!)
	{
		sampan_idx := 0
		for p in g.world_props {
			if p.kind == "sampan" {
				draw_mesh(cmd, pass, &r.mesh_sampan, vp, sampan_model_mat(p, t, sampan_idx), light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
				sampan_idx += 1
			}
		}
		draw_mesh(cmd, pass, &r.mesh_waterwheel, vp, waterwheel_model_mat(t), light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	}

	// Drifting valley osmanthus petals during daytime & dusk (sway_mode = 5)
	if night_glow < 0.75 {
		draw_mesh(cmd, pass, &r.mesh_blossoms, vp, ident, light_vp, {t, w, 5.0, 0.0}, {0, 0, 0, 0})
	}

	// Glowing dusk & night fireflies floating near pines, shrine & river bridge (sway_mode = 3)
	if night_glow > 0.12 {
		draw_mesh(cmd, pass, &r.mesh_fireflies, vp, ident, light_vp, {t, w, 3.0, 0.0}, {0, 0, 0, 0})
	}

	// Draw 3rd-person Merchant with grounded boots, articulated left arm & pendulum-swaying biandan baskets
	if g.mode != .Brewing_Counter {
		m_mat, l_leg, r_leg, m_arm_l, m_baskets := merchant_anim_mats(g, t)
		draw_mesh(cmd, pass, &r.mesh_merchant,         vp, m_mat,     light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_merchant_leg,     vp, l_leg,     light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_merchant_leg,     vp, r_leg,     light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_merchant_arm_l,   vp, m_arm_l,   light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_merchant_baskets, vp, m_baskets, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	}

	// Draw Qing Tea-Tax Patrol Clerk with grounded legs & articulated swinging arms
	if g.tax_clerk.active {
		tc := &g.tax_clerk
		tc_moving := g.mode != .Tax_Confrontation && g.mode != .Pause_Menu
		tc_run: f32 = tc.approaching ? 0.30 : 0.0
		tc_talking := g.mode == .Tax_Confrontation
		tc_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(tc.pos, tc.yaw, tc.walk_phase, tc_moving, t, 0.7, 0.048, tc_run, tc_talking)
		draw_mesh(cmd, pass, &r.mesh_tax_clerk,      vp, tc_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, l_leg,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, r_leg,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_arm_l, vp, l_arm,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_arm_r, vp, r_arm,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	}

	// Draw Tangible Roadside Encounter Traveler (sprints up with floating Quest seal, talks face-to-face, then departs)
	if g.encounter_runner.active {
		er := &g.encounter_runner
		er_moving := (er.state == .Running_To_Player || er.state == .Departing) && g.mode != .Pause_Menu
		er_run: f32 = (er.state == .Running_To_Player) ? 1.0 : ((er.state == .Departing) ? 0.30 : 0.0)
		er_talking := (er.state == .Talking || g.mode == .Roadside_Event)
		er_mesh := encounter_runner_mesh_ptr(r, er^)
		er_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(er.pos, er.yaw, er.walk_phase, er_moving, t, 3.1, 0.055, er_run, er_talking)
		draw_mesh(cmd, pass, er_mesh,                vp, er_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, l_leg,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, r_leg,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_arm_l, vp, l_arm,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		draw_mesh(cmd, pass, &r.mesh_traveler_arm_r, vp, r_arm,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
	}

	// Draw pitched Roadside Tea Stall + animated Donkey Head + Teapot + Dynamic Tea Pour + 1st-Person Hands
	// (Kettle steam & cup steam_bloom are drawn translucent in Pass 1D via steam_pipeline!)
	if g.merchant.stall_pitched {
		tier_idx := int(g.merchant.stall_tier)
		stall_mat := mat4_trs(g.merchant.stall_pos, 0, g.merchant.stall_yaw, {1, 1, 1})
		draw_mesh(cmd, pass, &r.mesh_stalls[tier_idx], vp, stall_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		ks_mat := mat4_trs(g.merchant.stall_pos + Vec3{0, stall_cy, 0}, 0, g.merchant.stall_yaw, {1, 1, 1})
		for ki in 0 ..< 3 {
			if g.companions[ki].keepsake_gifted {
				draw_mesh(cmd, pass, &r.keepsake_meshes[ki], vp, ks_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			}
		}
		if g.merchant.stall_tier == .Mobile_Teahouse {
			nod_pitch := 0.06 + math.sin(t * 1.15) * 0.07
			look_yaw  := math.sin(t * 0.62) * 0.14
			head_local := mat4_trs(DONKEY_HEAD_STALL_LOCAL, nod_pitch, DONKEY_STALL_YAW + look_yaw, {1, 1, 1})
			draw_mesh(cmd, pass, &r.mesh_donkey_head, vp, stall_mat * head_local, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		}

		cy := stall_cy

		// Natural screen-right pouring: teapot sits on -X (screen-right when camera looks +Z)
		// and rotates clockwise (-Z) so its spout tip ({+0.192, 0.178, 0} local) stays centered
		// cleanly over the porcelain cup at {0.0, cy, 0.12}.
		v_idx := int(g.merchant.vessel_tier)
		pot_x := -0.20 - 0.045 * g.pour_tilt - 0.085 * (1.0 - smoothstep(0.15, 0.35, g.pour_tilt))
		pot_y := cy + 0.14 * g.pour_tilt
		pot_local := mat4_trs({pot_x, pot_y, 0.12}, 0, 0, {1, 1, 1}) * mat4_rot_z(-0.52 * g.pour_tilt)
		draw_mesh(cmd, pass, &r.mesh_teapots[v_idx], vp, stall_mat * pot_local, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})

		// Independent 1st-person hands: left hand anchored at cup (screen-left), right hand locked to teapot handle (screen-right)
		if g.mode == .Brewing_Counter {
			idle_breath := math.sin(t * 1.9) * 0.006 * (1.0 - g.pour_tilt)
			left_local := mat4_trs({0, cy + idle_breath, 0}, 0, 0, {1, 1, 1})
			draw_mesh(cmd, pass, &r.mesh_fp_left_hand,  vp, stall_mat * left_local, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_fp_right_hand, vp, stall_mat * pot_local,  light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		}

		// Selected/poured tea liquor RGB color (locked to poured tea while pricing or chatting!)
		liq_idx := (g.brew_phase == .Ready_To_Price || g.brew_phase == .Dialogue_Hold) ? g.poured_tea_idx : g.merchant.selected_tea
		liq := [3]f32{0.85, 0.52, 0.16}
		if liq_idx >= 0 && liq_idx < len(g.teas) {
			liq = g.teas[liq_idx].liquor_rgb
		}
		liq_override := Vec4{liq[0], liq[1], liq[2], 1.0}
		fill_c := clamp(g.cup_fill, 0.0, 1.0)
		cup_y := cy + 0.024 + fill_c * 0.056

		// Glossy curved tea pouring arc anchored cleanly from transformed spout tip down into cup_y
		if g.pour_tilt > 0.35 {
			spout_local := pot_local * Vec4{+0.192, 0.178, 0.0, 1.0}
			stream_h := max(spout_local.y - cup_y, 0.02)
			stream_local := mat4_trs({spout_local.x, cup_y, spout_local.z}, 0, 0, {0.022, stream_h, 0.022})
			draw_mesh(cmd, pass, &r.mesh_tea_stream, vp, stall_mat * stream_local, light_vp, {t, w, 0.0, 0.0}, liq_override)
		}
		// Rising circular tea liquid disc tracking the flared porcelain teacup's exact inner wall profile
		if g.cup_fill > 0.02 {
			disc_h :: f32(0.008)
			local_y := (cup_y + disc_h * 0.5) - (cy + 0.010)
			cup_d := cup_inner_radius(local_y) * 2.0
			cup_liq := mat4_trs({0.0, cup_y, 0.12}, 0, 0, {cup_d, disc_h, cup_d})
			draw_mesh(cmd, pass, &r.mesh_liquid_cube, vp, stall_mat * cup_liq, light_vp, {t, w, 0.0, 0.0}, liq_override)
		}
	} else if g.mode == .Stall_Confirm {
		// Live 3D placement preview so Lao Gu sees the exact spot & forward-facing orientation before confirming!
		tier_idx := int(g.merchant.stall_tier)
		preview_mat := mat4_trs(g.stall_confirm_pos, 0, g.stall_confirm_yaw, {1, 1, 1})
		draw_mesh(cmd, pass, &r.mesh_stalls[tier_idx], vp, preview_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		v_idx := int(g.merchant.vessel_tier)
		pot_local := mat4_trs({-0.285, stall_cy, 0.12}, 0, 0, {1, 1, 1})
		draw_mesh(cmd, pass, &r.mesh_teapots[v_idx], vp, preview_mat * pot_local, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		if g.merchant.stall_tier == .Mobile_Teahouse {
			nod_pitch := 0.06 + math.sin(t * 1.15) * 0.07
			look_yaw  := math.sin(t * 0.62) * 0.14
			head_local := mat4_trs(DONKEY_HEAD_STALL_LOCAL, nod_pitch, DONKEY_STALL_YAW + look_yaw, {1, 1, 1})
			draw_mesh(cmd, pass, &r.mesh_donkey_head, vp, preview_mat * head_local, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		}
	}

	// Draw Passing & Seated Mid-Qing Travelers & Named Companions
	for c, ci in g.customers {
		if !c.active {
			continue
		}
		if c.state == .Seated {
			mesh_ptr := customer_seated_mesh_ptr(r, g, c)
			c_talking := g.mode == .Brewing_Counter && ci == g.seated_customer && (g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold)
			c_mat, sip_arm := seated_customer_anim_mats(c.pos, c.yaw, t, ci, c_talking)
			draw_mesh(cmd, pass, mesh_ptr,               vp, c_mat,   light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_seated_sip_arm, vp, sip_arm, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		} else {
			mesh_ptr := customer_mesh_ptr(r, g, c)
			c_moving := c.walk_speed > 0.01 && g.mode != .Pause_Menu
			c_phase := t * c.walk_speed * 2.45 + f32(ci) * 1.4
			c_run: f32 = (c.state == .Approaching_Stall && c.walk_speed > 1.75) ? 0.25 : 0.0
			c_mat, l_leg, r_leg, l_arm, r_arm := standing_human_anim_mats(c.pos, c.yaw, c_phase, c_moving, t, f32(ci) * 1.7, 0.050, c_run, false)
			draw_mesh(cmd, pass, mesh_ptr,               vp, c_mat, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, l_leg, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_traveler_leg,   vp, r_leg, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_traveler_arm_l, vp, l_arm, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
			draw_mesh(cmd, pass, &r.mesh_traveler_arm_r, vp, r_arm, light_vp, {t, w, 0.0, 0.0}, {0, 0, 0, 0})
		}
	}

	// ---------------------------------------------------------------------
	// PASS 1B: ALPHA-CUTOUT PAINTERLY FOLIAGE & GRASS (foliage_pipeline)
	// ---------------------------------------------------------------------
	sdl.BindGPUGraphicsPipeline(pass, r.foliage_pipeline)
	sdl.BindGPUFragmentSamplers(pass, 0, raw_data(world_samplers[:]), 5)
	sdl.PushGPUFragmentUniformData(cmd, 0, &frag_u, size_of(frag_u))
	draw_mesh(cmd, pass, &r.mesh_foliage_cards, vp, ident, light_vp, {t, w, 1.0, 2.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_grass_reeds,   vp, ident, light_vp, {t, w, 6.0, 2.0}, {0, 0, 0, 0})
	sdl.EndGPURenderPass(pass)

	// Precompute shared camera/sky/post uniforms for Pass 1B.5 (Sky) and Pass 2 (Post)
	cam_fwd   := vec3_norm(g.cam_target - g.cam_pos)
	cam_right := vec3_norm(vec3_cross(cam_fwd, {0, 1, 0}))
	cam_up    := vec3_cross(cam_right, cam_fwd)
	dof_strength: f32 = (g.mode == .Brewing_Counter) ? 0.85 : 0.0

	sun_uv := Vec2{0.5, 0.5}
	godray_vis: f32 = 0.0
	godray_int: f32 = 0.0
	if !is_night {
		fwd_dot := vec3_dot(cam_fwd, celestial_dir)
		if fwd_dot > 0.02 {
			clip := vp * Vec4{celestial_dir.x, celestial_dir.y, celestial_dir.z, 0.0}
			if clip.w > 0.02 {
				ndc_x := clip.x / clip.w
				ndc_y := clip.y / clip.w
				sun_uv = {ndc_x * 0.5 + 0.5, 0.5 - ndc_y * 0.5}
				dx := sun_uv.x - 0.5
				dy := sun_uv.y - 0.5
				off_dist := math.sqrt(dx * dx + dy * dy)
				facing_fade := smoothstep(0.02, 0.28, fwd_dot)
				edge_fade   := 1.0 - smoothstep(0.55, 1.15, off_dist)
				godray_vis = facing_fade * edge_fade
			}
		}
		godray_int = lerp_f32(0.54, 1.00, clamp(night_glow * 1.4, 0.0, 1.0)) * godray_mult
	}

	post_u := Post_Uniforms{
		params0      = {1.0 / f32(sw), 1.0 / f32(sh), f32(int(g.shader_style)), g.elapsed_time},
		params1      = {fog_col.x, fog_col.y, fog_col.z, night_glow},
		cam_fwd_fov  = {cam_fwd.x, cam_fwd.y, cam_fwd.z, math.tan(fov * 0.5)},
		cam_right_ap = {cam_right.x, cam_right.y, cam_right.z, aspect},
		cam_up_dof   = {cam_up.x, cam_up.y, cam_up.z, dof_strength},
		sun_dir_day  = {celestial_dir.x, celestial_dir.y, celestial_dir.z, g.day_time},
		sun_uv_vis   = {sun_uv.x, sun_uv.y, godray_vis, is_night ? 1.0 : 0.0},
		sky_horizon  = {sky_hor.x, sky_hor.y, sky_hor.z, godray_int},
		sky_zenith   = {sky_zen.x, sky_zen.y, sky_zen.z, weather_rain},
	}

	// ---------------------------------------------------------------------
	// PASS 1B.5: PROCEDURAL SKY INTO scene_color_tex BEFORE TRANSLUCENT PASSES
	// Keeps chimney smoke, tea steam, waterfall spray & valley mist intact against the sky!
	// ---------------------------------------------------------------------
	{
		sky_target := sdl.GPUColorTargetInfo{
			texture  = r.scene_color_tex,
			load_op  = .LOAD,
			store_op = .STORE,
			cycle    = false,
		}
		sky_pass := sdl.BeginGPURenderPass(cmd, &sky_target, 1, nil)
		sdl.BindGPUGraphicsPipeline(sky_pass, r.sky_pipeline)
		sky_samplers := [4]sdl.GPUTextureSamplerBinding{
			{texture = r.normal_tex, sampler = r.normal_sampler},
			{texture = r.depth_tex,  sampler = r.depth_sampler},
			{texture = r.normal_tex, sampler = r.normal_sampler},
			{texture = r.normal_tex, sampler = r.normal_sampler},
		}
		sdl.BindGPUFragmentSamplers(sky_pass, 0, raw_data(sky_samplers[:]), 4)
		sky_u := post_u
		sky_u.cam_up_dof.w = -1.0
		sdl.PushGPUFragmentUniformData(cmd, 0, &sky_u, size_of(sky_u))
		sdl.DrawGPUPrimitives(sky_pass, 3, 1, 0, 0)
		sdl.EndGPURenderPass(sky_pass)
	}

	// ---------------------------------------------------------------------
	// PASS 1C: TRANSLUCENT STYLIZED WATER & WATERFALL (water_pipeline)
	// ---------------------------------------------------------------------
	trans_color_targets := [2]sdl.GPUColorTargetInfo{
		{texture = r.scene_color_tex, load_op = .LOAD, store_op = .STORE, cycle = false},
		{texture = r.normal_tex,      load_op = .LOAD, store_op = .STORE, cycle = false},
	}
	trans_depth_target := sdl.GPUDepthStencilTargetInfo{
		texture          = r.depth_tex,
		load_op          = .LOAD,
		store_op         = .STORE,
		stencil_load_op  = .DONT_CARE,
		stencil_store_op = .DONT_CARE,
		cycle            = false,
	}
	pass = sdl.BeginGPURenderPass(cmd, raw_data(trans_color_targets[:]), len(trans_color_targets), &trans_depth_target)
	sdl.BindGPUGraphicsPipeline(pass, r.water_pipeline)
	sdl.BindGPUFragmentSamplers(pass, 0, raw_data(world_samplers[:]), 5)
	sdl.PushGPUFragmentUniformData(cmd, 0, &frag_u, size_of(frag_u))
	draw_mesh(cmd, pass, &r.mesh_water,     vp, ident, light_vp, {t, w, 0.0, 4.0}, {0, 0, 0, 0})
	draw_mesh(cmd, pass, &r.mesh_waterfall, vp, ident, light_vp, {t, w, 4.0, 4.0}, {0, 0, 0, 0})

	// ---------------------------------------------------------------------
	// PASS 1D: TRANSLUCENT GOSSAMER STEAM, CHIMNEY SMOKE & VALLEY MIST
	// ---------------------------------------------------------------------
	sdl.BindGPUGraphicsPipeline(pass, r.steam_pipeline)
	sdl.BindGPUFragmentSamplers(pass, 0, raw_data(world_samplers[:]), 5)
	sdl.PushGPUFragmentUniformData(cmd, 0, &frag_u, size_of(frag_u))
	{
		// Inn chimney hearth smoke rising softly into the mountain sky
		inn_y := terrain_height(VILLAGE_INN_POS.x + 3.6, VILLAGE_INN_POS.z)
		chimney_pos := Vec3{VILLAGE_INN_POS.x + 5.6, inn_y + 7.62, VILLAGE_INN_POS.z - 1.6}
		smoke_s := 3.6 + night_glow * 0.9
		smoke_mat := mat4_trs(chimney_pos, 0, 0.35, {smoke_s, smoke_s * 1.15, smoke_s})
		draw_mesh(cmd, pass, &r.mesh_steam, vp, smoke_mat, light_vp, {t * 0.55, w, 2.0, 3.0}, {0.86, 0.85, 0.82, 0.85})

		// Gossamer kettle steam (rising from screen-left brazier at +0.58) & cup steam bloom
		if g.merchant.stall_pitched {
			stall_mat := mat4_trs(g.merchant.stall_pos, 0, g.merchant.stall_yaw, {1, 1, 1})
			bellows_boost := (g.cup_fill <= 0.02) ? (g.steam_bloom * 0.32) : (g.steam_bloom * 0.14)
			steam_scale := 0.92 + g.pour_tilt * 0.22 + bellows_boost
			if g.mode == .Brewing_Counter {
				steam_scale *= 0.82
			}
			steam_local := mat4_trs({+0.58, stall_cy + 0.45, 0.05}, 0, 0, {steam_scale, steam_scale, steam_scale})
			draw_mesh(cmd, pass, &r.mesh_steam, vp, stall_mat * steam_local, light_vp, {t, w, 2.0, 3.0}, {0, 0, 0, 0})

			if g.steam_bloom > 0.01 && g.cup_fill > 0.02 {
				bs := 0.24 + 0.34 * g.steam_bloom
				cup_steam_local := mat4_trs({0.0, stall_cy + 0.11, 0.12}, 0, 0, {bs, bs, bs})
				draw_mesh(cmd, pass, &r.mesh_steam, vp, stall_mat * cup_steam_local, light_vp, {t * 1.35, w, 2.0, 3.0}, {0, 0, 0, 0})
			}
		}
	}

	// Drifting valley mist ribbons drawn last with soft alpha blending, depth-write off & no normal write
	sdl.BindGPUGraphicsPipeline(pass, r.mist_pipeline)
	sdl.BindGPUFragmentSamplers(pass, 0, raw_data(world_samplers[:]), 5)
	sdl.PushGPUFragmentUniformData(cmd, 0, &frag_u, size_of(frag_u))
	{
		mist_dx := math.sin(t * 0.14) * 4.2
		mist_dy := math.sin(t * 0.27) * 0.18
		mist_dz := math.cos(t * 0.11) * 0.85
		mist_mat := mat4_trs({mist_dx, mist_dy, mist_dz}, 0, 0, {1, 1, 1})
		mist_tint := Vec4{
			min(fog_col.x * 1.06 + 0.04, 1.0),
			min(fog_col.y * 1.06 + 0.04, 1.0),
			min(fog_col.z * 1.05 + 0.03, 1.0),
			mist_alpha,
		}
		draw_mesh(cmd, pass, &r.mesh_mist_ribbons, vp, mist_mat, light_vp, {t, w, 0.0, 0.0}, mist_tint)
		if g.weather == .Misty {
			mist_mat2 := mat4_trs({-mist_dx * 0.65 + 4.5, mist_dy + 0.55, mist_dz + 2.4}, 0, 0, {1, 1, 1})
			draw_mesh(cmd, pass, &r.mesh_mist_ribbons, vp, mist_mat2, light_vp, {t + 3.1, w, 0.0, 0.0}, mist_tint)
		}
	}

	sdl.EndGPURenderPass(pass)

	// ---------------------------------------------------------------------
	// PASS 1.5: MULTI-PASS DUAL-KAWASE / TENT HDR BLOOM PYRAMID (4 MIPS)
	// ---------------------------------------------------------------------
	run_bloom_pass(cmd, r.bloom_prefilter_pipeline, r.scene_color_tex, r.bloom_mips[0], r.scene_sampler,
		{1.0 / f32(sw), 1.0 / f32(sh), 1.05, 0.45}, false)
	for i in 0 ..< 3 {
		run_bloom_pass(cmd, r.bloom_down_pipeline, r.bloom_mips[i], r.bloom_mips[i + 1], r.scene_sampler,
			{1.0 / f32(r.bloom_w[i]), 1.0 / f32(r.bloom_h[i]), 1.0, 1.0}, false)
	}
	bloom_up_weights := [3]f32{0.85, 0.78, 0.72}
	for step in 0 ..< 3 {
		src_i := 3 - step
		dst_i := 2 - step
		run_bloom_pass(cmd, r.bloom_up_pipeline, r.bloom_mips[src_i], r.bloom_mips[dst_i], r.scene_sampler,
			{1.0 / f32(r.bloom_w[src_i]), 1.0 / f32(r.bloom_h[src_i]), 1.15, bloom_up_weights[step]}, true)
	}

	// ---------------------------------------------------------------------
	// PASS 2: FULL-SCREEN POST-PROCESS PASS (God-Rays, Ink, SSAO, Bloom, DoF)
	// ---------------------------------------------------------------------
	post_target := sdl.GPUColorTargetInfo{
		texture  = final_target,
		load_op  = .DONT_CARE,
		store_op = .STORE,
	}
	post_pass := sdl.BeginGPURenderPass(cmd, &post_target, 1, nil)
	sdl.BindGPUGraphicsPipeline(post_pass, r.post_pipeline)

	post_samplers := [4]sdl.GPUTextureSamplerBinding{
		{texture = r.scene_color_tex, sampler = r.scene_sampler},
		{texture = r.depth_tex,       sampler = r.depth_sampler},
		{texture = r.normal_tex,      sampler = r.normal_sampler},
		{texture = r.bloom_mips[0],   sampler = r.scene_sampler},
	}
	sdl.BindGPUFragmentSamplers(post_pass, 0, raw_data(post_samplers[:]), 4)

	sdl.PushGPUFragmentUniformData(cmd, 0, &post_u, size_of(post_u))
	sdl.DrawGPUPrimitives(post_pass, 3, 1, 0, 0)
	sdl.EndGPURenderPass(post_pass)

	// ---------------------------------------------------------------------
	// PASS 3: CRISP 2D INK-AND-BRASS HUD OVERLAY PASS (Untouched by Post!)
	// ---------------------------------------------------------------------
	if ui_vert_count > 0 {
		ui_target := sdl.GPUColorTargetInfo{
			texture  = final_target,
			load_op  = .LOAD,
			store_op = .STORE,
		}
		ui_pass := sdl.BeginGPURenderPass(cmd, &ui_target, 1, nil)
		sdl.BindGPUGraphicsPipeline(ui_pass, r.ui_pipeline)

		ui_u := UI_Uniforms{screen_size = {vw, vh, 0, 0}}
		sdl.PushGPUVertexUniformData(cmd, 0, &ui_u, size_of(ui_u))

		samp_bind := sdl.GPUTextureSamplerBinding{texture = r.font_tex, sampler = r.font_sampler}
		sdl.BindGPUFragmentSamplers(ui_pass, 0, &samp_bind, 1)

		vb_bind := sdl.GPUBufferBinding{buffer = r.ui_vbuf, offset = 0}
		sdl.BindGPUVertexBuffers(ui_pass, 0, &vb_bind, 1)
		sdl.DrawGPUPrimitives(ui_pass, ui_vert_count, 1, 0, 0)
		sdl.EndGPURenderPass(ui_pass)
	}

	if cap_tex != nil && dl_buf != nil {
		cp := sdl.BeginGPUCopyPass(cmd)
		if cp != nil {
			sdl.DownloadFromGPUTexture(
				cp,
				{texture = cap_tex, w = sw, h = sh, d = 1},
				{transfer_buffer = dl_buf, offset = 0, pixels_per_row = sw, rows_per_layer = sh},
			)
			sdl.EndGPUCopyPass(cp)
		}

		sdl.BlitGPUTexture(cmd, {
			source      = {texture = cap_tex, w = sw, h = sh},
			destination = {texture = swapchain, w = sw, h = sh},
			load_op     = .DONT_CARE,
			filter      = .NEAREST,
		})

		fence := sdl.SubmitGPUCommandBufferAndAcquireFence(cmd)
		if fence != nil {
			fences := [1]^sdl.GPUFence{fence}
			wait_ok := sdl.WaitForGPUFences(r.gpu, true, raw_data(fences[:]), 1)
			sdl.ReleaseGPUFence(r.gpu, fence)
			if !wait_ok {
				fmt.eprintln("WaitForGPUFences(screenshot) failed:", sdl.GetError())
			} else if cp != nil {
				mapped := cast([^]u8)sdl.MapGPUTransferBuffer(r.gpu, dl_buf, false)
				if mapped != nil {
					nbytes := int(sw * sh * 4)
					rgba := make([]u8, nbytes)
					defer delete(rgba)
					mem.copy(raw_data(rgba), mapped, nbytes)
					sdl.UnmapGPUTransferBuffer(r.gpu, dl_buf)
					if r.swap_fmt == .B8G8R8A8_UNORM || r.swap_fmt == .B8G8R8A8_UNORM_SRGB {
						for i := 0; i < nbytes; i += 4 {
							rgba[i], rgba[i + 2] = rgba[i + 2], rgba[i]
							rgba[i + 3] = 255
						}
					} else {
						for i := 0; i < nbytes; i += 4 {
							rgba[i + 3] = 255
						}
					}
					cpath := strings.clone_to_cstring(capture_path, context.temp_allocator)
					ok := stbi.write_png(cpath, c.int(sw), c.int(sh), 4, raw_data(rgba), c.ptrdiff_t(sw * 4))
					fmt.println("Captured screenshot:", capture_path, "ok=", ok)
					captured = (ok != 0)
				}
			}
		}
		sdl.ReleaseGPUTransferBuffer(r.gpu, dl_buf)
		sdl.ReleaseGPUTexture(r.gpu, cap_tex)
		return captured
	}

	_ = sdl.SubmitGPUCommandBuffer(cmd)
	return false
}

@(private)
sampan_model_mat :: proc(p: World_Prop, t: f32, idx: int) -> Mat4 {
	phase := f32(idx) * 2.1
	bob_y := -0.28 + math.sin(t * 1.4 + phase) * 0.035
	pitch := math.sin(t * 1.15 + phase + 0.7) * 0.028
	roll  := math.cos(t * 1.65 + phase * 1.3) * 0.038
	s := (p.scale > 0.01) ? p.scale : 1.0
	return mat4_trs({p.x, bob_y, p.z}, pitch, p.yaw, {s, s, s}) * mat4_rot_z(roll)
}

@(private)
waterwheel_model_mat :: proc(t: f32) -> Mat4 {
	// Aligned directly with the Riverside Millhouse axle bearing in mesh.odin
	pos := Vec3{-3.6, 1.15, 5.30}
	return mat4_trs(pos, 0, 0, {1, 1, 1}) * mat4_rot_z(t * 0.95)
}

@(private)
merchant_anim_mats :: proc(g: ^Game_State, t: f32) -> (body, leg_l, leg_r, arm_l, baskets: Mat4) {
	carrying := !g.merchant.stall_pitched
	talking := g.mode == .Roadside_Event || g.mode == .Tax_Confrontation
	stride: f32 = g.merchant_moving ? (math.sin(g.walk_cycle) * 0.50) : 0.0
	bob_y: f32 = 0.0
	sway_z: f32 = 0.0
	twist_y: f32 = 0.0
	lean_x: f32 = carrying ? 0.030 : 0.010

	if g.merchant_moving {
		bob_y = abs(math.cos(g.walk_cycle)) * 0.052 - 0.44 * (1.0 - math.cos(stride))
		sway_z = math.sin(g.walk_cycle) * 0.044
		twist_y = math.sin(g.walk_cycle) * 0.078
		lean_x = carrying ? 0.068 : 0.028
	} else {
		bob_y = math.sin(t * 1.55) * 0.008
		sway_z = math.sin(t * 0.68) * 0.014
		if talking {
			twist_y = math.sin(t * 1.85) * 0.055
			lean_x += 0.025 + math.sin(t * 2.2) * 0.018
		} else {
			twist_y = math.sin(t * 0.48) * 0.045
		}
	}
	body = mat4_trs(g.merchant.pos + Vec3{0, bob_y, 0}, lean_x, g.merchant.yaw + twist_y, {1, 1, 1}) * mat4_rot_z(sway_z)

	// Grounded boots compensate slightly for elder forward lean so steps stay crisp and flat
	leg_l = body * mat4_trs({-0.10, 0.44, 0.0},  stride - lean_x * 0.45, 0, {1, 1, 1})
	leg_r = body * mat4_trs({ 0.10, 0.44, 0.0}, -stride - lean_x * 0.45, 0, {1, 1, 1})

	// Free left arm swings briskly in counter-phase to left leg, gestures warmly in conversation, or breathes at rest
	arm_pitch: f32 = 0.0
	if g.merchant_moving {
		arm_pitch = -math.sin(g.walk_cycle) * 0.50
	} else if talking {
		arm_pitch = -0.22 + math.sin(t * 2.8) * 0.18
	} else {
		arm_pitch = math.sin(t * 1.45) * 0.055
	}
	arm_l = body * mat4_trs({-0.21, 1.28, 0.0}, arm_pitch, 0, {1, 1, 1})

	// Twin suspended biandan baskets sway with pendulum lag while walking and settle gently at rest
	b_pitch := g.merchant_moving ? (math.sin(g.walk_cycle - 0.55) * 0.19) : (math.sin(t * 1.25) * 0.028)
	baskets = body * mat4_trs({0.0, 1.292, -0.135}, b_pitch - lean_x * 0.55, 0, {1, 1, 1})
	return
}

@(private)
standing_human_anim_mats :: proc(pos: Vec3, yaw, phase: f32, moving: bool, t, idle_seed, bob_amp: f32, run_blend: f32 = 0.0, talking: bool = false) -> (body, leg_l, leg_r, arm_l, arm_r: Mat4) {
	rb := clamp(run_blend, 0.0, 1.0)
	stride: f32 = 0.0
	bob: f32 = 0.0
	sway: f32 = 0.0
	twist: f32 = 0.0
	lean: f32 = 0.0
	arm_l_pitch: f32 = 0.0
	arm_r_pitch: f32 = 0.0
	arm_l_roll: f32 = 0.0
	arm_r_roll: f32 = 0.0

	if moving {
		stride_amp := lerp_f32(0.52, 0.78, rb)
		arm_amp    := lerp_f32(0.54, 0.92, rb)
		stride = math.sin(phase) * stride_amp
		bob    = abs(math.cos(phase)) * lerp_f32(bob_amp * 0.90, bob_amp * 1.50, rb) - 0.44 * (1.0 - math.cos(stride))
		sway   = math.sin(phase) * lerp_f32(0.042, 0.068, rb)
		twist  = math.sin(phase) * lerp_f32(0.088, 0.145, rb)
		lean   = lerp_f32(0.048, 0.155, rb)
		arm_l_pitch = -math.sin(phase) * arm_amp
		arm_r_pitch =  math.sin(phase) * arm_amp
		arm_l_roll  =  lerp_f32(0.04, 0.11, rb)
		arm_r_roll  = -lerp_f32(0.04, 0.11, rb)
	} else {
		bob   = math.sin(t * 1.70 + idle_seed) * 0.011
		sway  = math.sin(t * 0.85 + idle_seed * 1.3) * 0.022
		if talking {
			twist = math.sin(t * 1.95 + idle_seed) * 0.085
			lean  = 0.045 + math.sin(t * 2.55 + idle_seed * 0.8) * 0.030
			arm_l_pitch = -0.28 + math.sin(t * 3.25 + idle_seed) * 0.24
			arm_r_pitch = -0.36 + math.cos(t * 2.75 + idle_seed * 0.7) * 0.28
			arm_l_roll  =  0.09 + math.sin(t * 2.1 + idle_seed) * 0.05
			arm_r_roll  = -0.09 - math.cos(t * 2.3 + idle_seed) * 0.05
		} else {
			twist = math.sin(t * 0.62 + idle_seed * 2.1) * 0.090
			lean  = math.sin(t * 0.95 + idle_seed) * 0.018
			arm_l_pitch =  math.sin(t * 1.45 + idle_seed) * 0.075
			arm_r_pitch = -math.cos(t * 1.18 + idle_seed * 1.4) * 0.068
			arm_l_roll  =  0.03
			arm_r_roll  = -0.03
		}
	}
	body = mat4_trs(pos + Vec3{0, bob, 0}, lean, yaw + twist, {1, 1, 1}) * mat4_rot_z(sway)

	leg_l = body * mat4_trs({-0.10, 0.44, 0.0},  stride - lean * 0.45, 0, {1, 1, 1})
	leg_r = body * mat4_trs({ 0.10, 0.44, 0.0}, -stride - lean * 0.45, 0, {1, 1, 1})

	arm_l = body * mat4_trs({-0.21, 1.26, 0.0}, arm_l_pitch, 0, {1, 1, 1}) * mat4_rot_z(arm_l_roll)
	arm_r = body * mat4_trs({ 0.21, 1.26, 0.0}, arm_r_pitch, 0, {1, 1, 1}) * mat4_rot_z(arm_r_roll)
	return
}

// Piecewise-linear inner wall radius of the flared porcelain teacup (cup_body_prof in mesh_props_teaware.odin)
// evaluated at local height `y` relative to cup_base = cy + 0.010.
@(private)
cup_inner_radius :: proc(y: f32) -> f32 {
	pts := [7][2]f32{
		{0.009, 0.0460}, {0.014, 0.0510}, {0.024, 0.0570},
		{0.040, 0.0630}, {0.058, 0.0695}, {0.075, 0.0745}, {0.088, 0.0778},
	}
	if y <= pts[0][0] {
		return pts[0][1]
	}
	for i in 0 ..< len(pts) - 1 {
		if y <= pts[i + 1][0] {
			u := (y - pts[i][0]) / (pts[i + 1][0] - pts[i][0])
			return lerp_f32(pts[i][1], pts[i + 1][1], u)
		}
	}
	return pts[len(pts) - 1][1]
}

@(private)
seated_customer_anim_mats :: proc(pos: Vec3, yaw, t: f32, ci: int, talking: bool = false) -> (body, sip_arm: Mat4) {
	seed := f32(ci) * 1.93
	// Serene periodic tea-sipping curve (~5.8s cycle staggered by customer index):
	// eases smoothly up to 1.11 rad with -0.16 rad inward yaw so the celadon rim meets the lips,
	// holds ~1.1s for tasting, then gently lowers back to resting 0.04.
	cycle :: f32(5.8)
	phase := math.mod(t + seed, cycle)
	if phase < 0.0 {
		phase += cycle
	}
	lift  := smoothstep(1.8, 2.7, phase)
	lower := smoothstep(3.8, 4.8, phase)
	sip_t := clamp(lift - lower, 0.0, 1.0)

	// Expressive seated breathing, subtle look-around & attentive conversation lean/nod
	breath_y := math.sin(t * 1.80 + seed) * 0.008
	sway_z   := math.sin(t * 0.76 + seed) * 0.022
	look_yaw := talking ? (math.sin(t * 1.65 + seed) * 0.055) : (math.sin(t * 0.55 + seed) * 0.048)
	lean_x   := talking ? (0.042 + math.sin(t * 2.45 + seed) * 0.028) : (0.012 + sip_t * 0.042)
	body = mat4_trs(pos + Vec3{0, breath_y, 0}, lean_x, yaw + look_yaw, {1, 1, 1}) * mat4_rot_z(sway_z)

	sip_pitch := lerp_f32(0.04, 1.11, sip_t)
	if talking && sip_t < 0.05 {
		sip_pitch = 0.14 + math.sin(t * 2.6 + seed) * 0.08
	}
	sip_arm = body * mat4_trs({0.20, 0.98, 0.06}, -sip_pitch, -0.16 * sip_t, {1, 1, 1})
	return
}

@(private)
infer_female_name :: proc(name: string) -> bool {
	return strings.contains(name, "Widow") ||
		strings.contains(name, "Daughter") ||
		strings.contains(name, "Girl") ||
		strings.contains(name, "Auntie") ||
		strings.contains(name, "Sister") ||
		strings.contains(name, "Madam") ||
		strings.contains(name, "Lady")
}

@(private)
encounter_runner_mesh_ptr :: proc(r: ^Renderer, er: Encounter_Runner) -> ^GPU_Mesh {
	hat_idx := clamp(er.hat_style_idx, 0, len(r.mesh_customers_by_hat) - 1)
	if er.female {
		if hat_idx == 1 {
			return &r.mesh_runner_female_douli
		}
		return &r.mesh_runner_female_bun
	}
	if er.clean_shaven {
		if hat_idx == 1 {
			return &r.mesh_runner_clean_douli
		}
		if hat_idx == 2 {
			return &r.mesh_runner_clean_scholar
		}
	}
	return &r.mesh_customers_by_hat[hat_idx]
}

@(private)
customer_mesh_ptr :: proc(r: ^Renderer, g: ^Game_State, c: Customer) -> ^GPU_Mesh {
	if c.companion_idx >= 0 && c.companion_idx < len(r.mesh_companions) && r.mesh_companions[c.companion_idx].index_count > 0 {
		return &r.mesh_companions[c.companion_idx]
	}
	if c.companion_idx < 0 && c.archetype_idx >= 0 && c.archetype_idx < len(r.mesh_travelers) && r.mesh_travelers[c.archetype_idx].index_count > 0 {
		return &r.mesh_travelers[c.archetype_idx]
	}
	hat_idx := hat_style_index(customer_hat_style(g, c))
	return &r.mesh_customers_by_hat[hat_idx]
}

@(private)
customer_seated_mesh_ptr :: proc(r: ^Renderer, g: ^Game_State, c: Customer) -> ^GPU_Mesh {
	if c.companion_idx >= 0 && c.companion_idx < len(r.mesh_companions_seated) && r.mesh_companions_seated[c.companion_idx].index_count > 0 {
		return &r.mesh_companions_seated[c.companion_idx]
	}
	if c.companion_idx < 0 && c.archetype_idx >= 0 && c.archetype_idx < len(r.mesh_travelers_seated) && r.mesh_travelers_seated[c.archetype_idx].index_count > 0 {
		return &r.mesh_travelers_seated[c.archetype_idx]
	}
	hat_idx := hat_style_index(customer_hat_style(g, c))
	return &r.mesh_customers_seated_by_hat[hat_idx]
}

@(private)
draw_shadow_mesh :: proc(
	cmd: ^sdl.GPUCommandBuffer,
	pass: ^sdl.GPURenderPass,
	mesh: ^GPU_Mesh,
	light_vp, model: Mat4,
	time_flags: Vec4,
) {
	if mesh.index_count == 0 {
		return
	}
	u := Shadow_Uniforms{
		light_vp       = light_vp,
		model          = model,
		time_and_flags = time_flags,
	}
	sdl.PushGPUVertexUniformData(cmd, 0, &u, size_of(u))

	vb := sdl.GPUBufferBinding{buffer = mesh.vbuf, offset = 0}
	ib := sdl.GPUBufferBinding{buffer = mesh.ibuf, offset = 0}
	sdl.BindGPUVertexBuffers(pass, 0, &vb, 1)
	sdl.BindGPUIndexBuffer(pass, ib, ._32BIT)
	sdl.DrawGPUIndexedPrimitives(pass, mesh.index_count, 1, 0, 0, 0)
}

@(private)
draw_mesh :: proc(
	cmd: ^sdl.GPUCommandBuffer,
	pass: ^sdl.GPURenderPass,
	mesh: ^GPU_Mesh,
	vp, model, light_vp: Mat4,
	time_flags, color_override: Vec4,
) {
	if mesh.index_count == 0 {
		return
	}
	u := Vertex_Uniforms{
		view_proj      = vp,
		model          = model,
		light_vp       = light_vp,
		time_and_flags = time_flags,
		color_override = color_override,
	}
	sdl.PushGPUVertexUniformData(cmd, 0, &u, size_of(u))

	vb := sdl.GPUBufferBinding{buffer = mesh.vbuf, offset = 0}
	ib := sdl.GPUBufferBinding{buffer = mesh.ibuf, offset = 0}
	sdl.BindGPUVertexBuffers(pass, 0, &vb, 1)
	sdl.BindGPUIndexBuffer(pass, ib, ._32BIT)
	sdl.DrawGPUIndexedPrimitives(pass, mesh.index_count, 1, 0, 0, 0)
}

// =========================================================================
// DAY / NIGHT LIVING SHAN-SHUI MINERAL-PIGMENT LIGHTING PALETTE
// =========================================================================
@(private)
night_rain_hospitality_weight :: proc(night_glow, weather_rain: f32) -> f32 {
	n := clamp((night_glow - 0.24) / 0.58, 0.0, 1.0)
	r := clamp(weather_rain, 0.0, 1.0)
	return n * n * (3.0 - 2.0 * n) * (0.72 + 0.28 * r)
}

@(private)
warm_lantern_radiance :: proc(base_rgb: Vec3, intensity, hosp: f32) -> Vec4 {
	return {
		base_rgb.x * (1.0 + 0.13 * hosp),
		base_rgb.y * (1.0 + 0.10 * hosp),
		base_rgb.z * (1.0 + 0.03 * hosp),
		intensity,
	}
}

@(private)
light_flicker :: proc(t: f32, idx: int, is_fire: bool) -> f32 {
	seed := f32(idx) * 2.399963
	wave := math.sin(t * 6.8 + seed) * 0.55 +
		math.sin(t * 13.1 + seed * 2.1) * 0.30 +
		math.sin(t * 21.7 + seed * 3.7) * 0.15
	amp: f32 = is_fire ? 0.105 : 0.038
	return 1.0 + wave * amp
}

@(private)
compute_lighting :: proc(t: f32, style: Shader_Style) -> (
	sky: sdl.FColor,
	sun_dir: Vec3,
	sun_col: Vec4,
	shadow_col: Vec4,
	fog_col: Vec4,
	sky_hor: Vec3,
	sky_zen: Vec3,
	night_glow: f32,
) {
	// 8-period looping AAA mineral-pigment color script:
	// Rose Dawn -> Crisp Golden Morning -> Luminous Sunlit Midday -> Sun-Drenched Afternoon
	// -> Coral-Amber Golden Hour -> Twilight Plum-Indigo -> Lush Sapphire Moonlit Night -> Pre-Dawn -> Rose Dawn
	// Hermite smoothstep + rich azurite-malachite shadows eliminate dim/muddy olive daytime tones.
	Key_Palette :: struct {
		t:          f32,
		sky:        Vec3,
		hor:        Vec3,
		zen:        Vec3,
		sun:        Vec4,
		shd:        Vec4,
		night_glow: f32,
	}
	keys := [9]Key_Palette{
		// 0.00: Rose-gold mountain dawn
		{0.00, {0.92, 0.74, 0.66}, {1.00, 0.78, 0.58}, {0.30, 0.48, 0.76}, {1.00, 0.76, 0.50, 1.06}, {0.34, 0.46, 0.68, 0.48}, 0.32},
		// 0.12: Crisp golden morning (luminous sun-drenched mountain clarity)
		{0.12, {0.80, 0.90, 0.90}, {0.98, 0.90, 0.75}, {0.23, 0.60, 0.86}, {1.00, 0.93, 0.76, 1.40}, {0.39, 0.60, 0.78, 0.52}, 0.08},
		// 0.26: Sunlit mineral midday (radiant golden-ivory sun vs airy azurite-malachite shadows)
		{0.26, {0.75, 0.89, 0.93}, {0.90, 0.95, 0.91}, {0.20, 0.58, 0.88}, {1.00, 0.97, 0.86, 1.48}, {0.38, 0.62, 0.80, 0.54}, 0.00},
		// 0.40: Sun-drenched clear afternoon (sustains razor-vibrant clarity through 0.44)
		{0.40, {0.78, 0.89, 0.88}, {0.96, 0.89, 0.76}, {0.23, 0.55, 0.82}, {1.00, 0.92, 0.75, 1.42}, {0.38, 0.57, 0.75, 0.52}, 0.04},
		// 0.52: Breathtaking coral-amber golden hour with deep plum-indigo mineral shadows
		{0.52, {0.92, 0.52, 0.36}, {1.00, 0.56, 0.28}, {0.22, 0.25, 0.52}, {1.00, 0.56, 0.24, 1.34}, {0.30, 0.22, 0.48, 0.50}, 0.54},
		// 0.62: Twilight plum-indigo bridge (zero muddy taupe crossover)
		{0.62, {0.22, 0.20, 0.38}, {0.50, 0.26, 0.40}, {0.08, 0.11, 0.30}, {0.76, 0.46, 0.66, 0.74}, {0.16, 0.16, 0.34, 0.48}, 0.86},
		// 0.76: Lush sapphire-indigo moonlit night where all 12 cinnabar & amber lanterns sing
		{0.76, {0.07, 0.12, 0.24}, {0.12, 0.20, 0.36}, {0.03, 0.06, 0.18}, {0.52, 0.72, 1.00, 0.66}, {0.09, 0.15, 0.29, 0.48}, 1.00},
		// 0.88: Pre-dawn azurite-violet mist
		{0.88, {0.24, 0.30, 0.48}, {0.48, 0.38, 0.52}, {0.11, 0.18, 0.38}, {0.70, 0.62, 0.86, 0.74}, {0.16, 0.20, 0.36, 0.48}, 0.74},
		// 1.00: Seamless loop back to rose-gold dawn
		{1.00, {0.92, 0.74, 0.66}, {1.00, 0.78, 0.58}, {0.30, 0.48, 0.76}, {1.00, 0.76, 0.50, 1.06}, {0.34, 0.46, 0.68, 0.48}, 0.32},
	}

	tw := t - math.floor(t)
	k0 := keys[0]
	k1 := keys[1]
	u: f32 = 0.0
	for i in 0 ..< len(keys) - 1 {
		if tw >= keys[i].t && tw <= keys[i + 1].t {
			k0 = keys[i]
			k1 = keys[i + 1]
			span := max(k1.t - k0.t, 1e-4)
			u = clamp((tw - k0.t) / span, 0.0, 1.0)
			u = u * u * (3.0 - 2.0 * u)
			break
		}
	}

	sky_v      := lerp_vec3(k0.sky, k1.sky, u)
	sky_hor     = lerp_vec3(k0.hor, k1.hor, u)
	sky_zen     = lerp_vec3(k0.zen, k1.zen, u)
	sun_col     = lerp_vec4(k0.sun, k1.sun, u)
	shadow_col  = lerp_vec4(k0.shd, k1.shd, u)
	night_glow  = lerp_f32(k0.night_glow, k1.night_glow, u)

	if style == .Sumi_E {
		luma := sky_v.x * 0.3 + sky_v.y * 0.59 + sky_v.z * 0.11
		sky_v = lerp_vec3({0.14, 0.16, 0.19}, {0.92, 0.89, 0.82}, clamp(luma * 1.1, 0, 1))
		hl := sky_hor.x * 0.3 + sky_hor.y * 0.59 + sky_hor.z * 0.11
		zl := sky_zen.x * 0.3 + sky_zen.y * 0.59 + sky_zen.z * 0.11
		sky_hor = lerp_vec3(sky_hor, lerp_vec3({0.18, 0.20, 0.22}, {0.95, 0.91, 0.82}, clamp(hl * 1.12, 0, 1)), 0.45)
		sky_zen = lerp_vec3(sky_zen, lerp_vec3({0.10, 0.12, 0.15}, {0.82, 0.80, 0.74}, clamp(zl * 1.08, 0, 1)), 0.45)
	} else if style == .Woodblock {
		// Gate cream print tint to daytime so night Woodblock stays rich Prussian indigo
		day_wb := clamp(1.0 - night_glow, 0.0, 1.0)
		sky_v   = lerp_vec3(sky_v,   {0.89, 0.84, 0.72}, 0.18 * clamp(sun_col.a, 0, 1) * day_wb)
		sky_hor = lerp_vec3(sky_hor, {0.93, 0.86, 0.72}, 0.22 * day_wb)
		sky_zen = lerp_vec3(sky_zen, {0.24, 0.43, 0.58}, 0.20 * day_wb)
		sky_v   = lerp_vec3(sky_v,   {0.06, 0.11, 0.22}, 0.26 * night_glow)
		sky_hor = lerp_vec3(sky_hor, {0.09, 0.15, 0.28}, 0.24 * night_glow)
	}

	sky = sdl.FColor{sky_v.x, sky_v.y, sky_v.z, 1.0}
	fog_col = {sky_v.x, sky_v.y, sky_v.z, 0.86}

	angle := t * math.TAU - 0.4
	sun_dir = vec3_norm({math.cos(angle) * 0.8, max(math.sin(angle) * 0.75 + 0.35, 0.25), -0.45})
	return
}

@(private)
lerp_vec4 :: proc(a, b: Vec4, t: f32) -> Vec4 {
	return a + (b - a) * t
}

// =========================================================================
// INK-ON-PAPER SCROLL HUD, COMPASS & MODALS (PURE ASCII UI TEXT ONLY)
// =========================================================================
@(private)
HUD_Palette :: struct {
	ink:      Vec4,
	brass:    Vec4,
	jade:     Vec4,
	amber:    Vec4,
	cinnabar: Vec4,
	indigo:   Vec4,
	muted:    Vec4,
}

@(private)
count_non_gate_secrets :: proc(g: ^Game_State) -> int {
	n := 0
	for s in g.secrets {
		if s.id != "northern_pass_gate" {
			n += 1
		}
	}
	return max(n, 1)
}

@(private)
ui_register_click :: proc(g: ^Game_State, x, y, w, h: f32, action: UI_Action, param: int) {
	if g == nil || g.ui_click_zone_count >= MAX_UI_CLICK_ZONES {
		return
	}
	g.ui_click_zones[g.ui_click_zone_count] = UI_Click_Zone{
		x      = x,
		y      = y,
		w      = w,
		h      = h,
		action = action,
		param  = param,
	}
	g.ui_click_zone_count += 1
}

@(private)
build_hud :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, vp: Mat4) {
	clear(&r.ui_verts)
	g.ui_click_zone_count = 0

	// Mineral pigments and walnut-sumi ink calibrated for bright mulberry paper
	pal := HUD_Palette{
		ink      = {0.13, 0.10, 0.08, 1.0},
		brass    = {0.42, 0.25, 0.10, 1.0},
		jade     = {0.08, 0.34, 0.25, 1.0},
		amber    = {0.55, 0.29, 0.03, 1.0},
		cinnabar = {0.66, 0.13, 0.08, 1.0},
		indigo   = {0.12, 0.25, 0.46, 1.0},
		muted    = {0.38, 0.31, 0.24, 1.0},
	}

	// Dim paper slightly at night so scrolls stay comfortable against a dark sky
	night := smoothstep(0.55, 0.68, g.day_time) * (1.0 - smoothstep(0.94, 1.0, g.day_time))
	r.ui_light = 1.0 - 0.13 * night

	// Full-vista & modal scroll modes suppress corner gameplay HUD completely
	switch g.mode {
	case .Title_Screen:
		build_title_overlay(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Opening_Dilemma:
		build_opening_dilemma_card(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Tea_Shop_Menu:
		build_shop_menu(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Night_Reflection:
		build_night_reflection(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Secret_Inspect:
		build_secret_scroll_modal(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Demo_Ending:
		build_demo_ending_card(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Tax_Confrontation:
		build_tax_confrontation_modal(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Pause_Menu:
		build_pause_menu_modal(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Travel_Journal:
		build_journal_modal(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Roadside_Event:
		build_roadside_event_modal(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Stall_Confirm:
		build_day_seal(r, g, sw, pal)
		build_merchant_ledger(r, g, sh, pal)
		build_stall_confirm_prompt(r, g, sw, sh, pal)
		build_toasts(r, g, sw, sh, pal)
		return

	case .Exploring, .Brewing_Counter:
		// Continue to minimalist ink-on-paper gameplay HUD below
	}

	dialogue_scroll_active := g.mode == .Brewing_Counter && (g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold)

	// Diegetic world-space [E] paper slips drawn FIRST so HUD scrolls sit cleanly on top
	if g.mode == .Exploring {
		build_world_markers(r, g, sw, sh, vp, pal)
	}

	// --- TOP-RIGHT: Minimalist Day & Celestial Seal (~196x46px handscroll) ---
	build_day_seal(r, g, sw, pal)

	// --- TOP-LEFT: Subtle 3-Step First-Cup Onboarding Slip (auto-hides once complete or during Story Pours!) ---
	if !dialogue_scroll_active && !g.is_story_pour {
		build_onboarding_slip(r, g, pal)
	}

	// --- TOP-CENTER: Slim Paper Compass Slip (~320x26px, Exploring only) ---
	if g.mode == .Exploring && sw >= 760 {
		build_compass_strip(r, g, sw, pal)
	}

	// --- BOTTOM-LEFT: Minimalist Merchant Ledger Handscroll (~292x68px) ---
	if !dialogue_scroll_active {
		build_merchant_ledger(r, g, sh, pal)
	}

	// --- LOWER-CENTER: Exploring Context Slip OR Brewing HUD / Conversation Scroll ---
	sub_anchor_y := sh - 92.0
	if g.mode == .Brewing_Counter {
		brew_top_y := build_brewing_hud(r, g, sw, sh, pal)
		if brew_top_y > 0.0 {
			sub_anchor_y = brew_top_y - 14.0
		}
	} else if g.mode == .Exploring {
		prompt := nearby_prompt(g)
		if len(prompt) > 0 {
			p_scale: f32 = 1.30
			p_max_w := max(sw - 376.0, 220.0)
			p_min_w := min(260.0, p_max_w)
			pw := clamp(ui_measure(r, p_scale, prompt) + 34.0, p_min_w, p_max_w)
			p_lines := count_wrapped_lines(r, prompt, p_scale, pw - 30.0)
			ph := 16.0 + f32(p_lines) * (ui_text_px_size(p_scale) * 1.18)
			px := (sw - pw) * 0.5
			if px < 344.0 && sw >= 640.0 {
				px = min(344.0, sw - pw - 16.0)
			}
			px = clamp(px, 16.0, max(16.0, sw - pw - 16.0))
			py := sh - 18.0 - ph
			ui_slip(r, px, py, pw, ph, pal.cinnabar)
			ui_text_wrapped(r, px + 15, py + 8, p_scale, pal.ink, prompt, pw - 28.0)
			sub_anchor_y = py - 12.0
		}
	}

	// --- TRANSIENT WORLD SUBTITLE SLIP (Suppressed while Hero Conversation Scroll owns dialogue) ---
	if !dialogue_scroll_active && g.subtitle_timer > 0 && len(g.subtitle) > 0 {
		sub_scale: f32 = 1.32
		sub_w := min(max(sw - 384.0, 320.0), 660.0)
		s_lines := count_wrapped_lines(r, g.subtitle, sub_scale, sub_w - 32.0)
		sub_h := 34.0 + f32(s_lines) * (ui_text_px_size(sub_scale) * 1.18)
		sx := (sw - sub_w) * 0.5
		if sx < 344.0 && sw >= 680.0 {
			sx = min(344.0, sw - sub_w - 16.0)
		}
		sx = clamp(sx, 16.0, max(16.0, sw - sub_w - 16.0))
		min_sub_y: f32 = (g.mode == .Brewing_Counter && g.merchant.stall_tier > .Biandan_Mat && occupied_seat_count(g) >= 2) ? 104.0 : 86.0
		sy := max(sub_anchor_y - sub_h, min_sub_y)
		ui_slip(r, sx, sy, sub_w, sub_h, pal.jade)
		ui_text(r, sx + 15, sy + 7, 1.28, pal.cinnabar, g.subtitle_speaker)
		ui_text_wrapped(r, sx + 15, sy + 26, sub_scale, pal.ink, g.subtitle, sub_w - 30.0)
	}

	// --- CLEAN FLOATING PAPER TOAST SLIPS ---
	build_toasts(r, g, sw, sh, pal)
}

@(private)
build_day_seal :: proc(r: ^Renderer, g: ^Game_State, sw: f32, pal: HUD_Palette) {
	w: f32 = 196.0
	h: f32 = 46.0
	x := sw - w - 16.0
	y: f32 = 16.0

	ui_handscroll(r, x, y, w, h)

	label := fmt.tprintf("DAY %d | %s", g.day_number, day_phase_label(g.day_time))
	scale: f32 = 1.18
	avail_w: f32 = 132.0
	lw := ui_measure(r, scale, label)
	if lw > avail_w && lw > 1.0 {
		scale *= avail_w / lw
		lw = ui_measure(r, scale, label)
	}
	tx := x + 14.0 + max((avail_w - lw) * 0.5, 0.0)
	ty := y + (h - ui_text_px_size(scale)) * 0.5
	ui_text(r, tx, ty, scale, pal.ink, label)

	// Inked brass sun/moon medallion inside the right margin of the handscroll
	build_celestial_dial(r, x + w - 27.0, y + h * 0.5, 15.0, g.day_time, pal)
}

@(private)
build_onboarding_slip :: proc(r: ^Renderer, g: ^Game_State, pal: HUD_Palette) {
	step1 := g.onboarding.pitched
	step2 := g.onboarding.brewed
	step3 := g.onboarding.second_steeped || g.total_cups_brewed >= 3
	if step1 && step2 && step3 {
		return
	}
	x: f32 = 16.0
	y: f32 = 16.0
	w: f32 = 278.0
	h: f32 = 84.0
	ui_handscroll(r, x, y, w, h)
	ui_text(r, x + 14, y + 7, 1.04, pal.cinnabar, "FIRST STEPS ON THE ROAD")
	ui_brush(r, x + 14, y + 23, w - 28, 1.5, {pal.brass.r, pal.brass.g, pal.brass.b, 0.45})

	draw_step :: proc(r: ^Renderer, x, y, max_w: f32, done: bool, text: string, pal: HUD_Palette) {
		col := done ? pal.jade : pal.ink
		cx := x + 6.0
		cy := y + 6.5
		if done {
			ui_diamond(r, cx, cy, 4.2, pal.jade)
		} else {
			ui_diamond(r, cx, cy, 4.0, pal.brass)
			ui_diamond(r, cx, cy, 2.2, {0.93 * r.ui_light, 0.87 * r.ui_light, 0.74 * r.ui_light, 0.96})
		}
		ui_text_ellipsis(r, x + 18, y, 0.98, col, text, max_w - 18.0)
	}
	draw_step(r, x + 14, y + 28, w - 28, step1, "Pitch tea stall [E]", pal)
	draw_step(r, x + 14, y + 45, w - 28, step2, "Pour 1st cup [HOLD SPACE/CLICK]", pal)
	draw_step(r, x + 14, y + 62, w - 28, step3, "Try 2nd Steep [Q] or visit village", pal)
}

@(private)
build_merchant_ledger :: proc(r: ^Renderer, g: ^Game_State, sh: f32, pal: HUD_Palette) {
	m := &g.merchant
	x: f32 = 16.0
	w: f32 = 314.0
	h: f32 = 74.0
	y := sh - h - 16.0

	ui_handscroll(r, x, y, w, h)
	ui_brush(r, x + 14, y + 34, w - 28, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.42})

	// Top Row: Bold Copper + compact YI / LI ui_card chop badges
	copper_str := fmt.tprintf("%dc", m.copper)
	ui_text_ellipsis(r, x + 15, y + 8, 1.56, pal.ink, copper_str, 134.0)

	yi_x := x + 158.0
	yi_y := y + 7.0
	badge_w: f32 = 68.0
	badge_h: f32 = 21.0
	ui_card(r, yi_x, yi_y, badge_w, badge_h, pal.cinnabar, 1.15)
	ui_text_ellipsis(r, yi_x + 8, yi_y + 4, 1.12, pal.cinnabar, fmt.tprintf("YI %d", m.yi), badge_w - 12.0)

	li_x := x + 232.0
	ui_card(r, li_x, yi_y, badge_w, badge_h, pal.jade, 1.15)
	ui_text_ellipsis(r, li_x + 8, yi_y + 4, 1.12, pal.jade, fmt.tprintf("LI %d", m.li), badge_w - 12.0)

	// Bottom Row Left: Explicit Water Meter (count + ~cups + segmented jade cup-slots!)
	cap_w := max(m.max_water_cups, 1)
	cur_w := clamp(m.water_cups, 0, cap_w)
	w_col := (cur_w > 0) ? pal.jade : pal.cinnabar
	w_lbl := (cur_w == 0) ? fmt.tprintf("WATER 0/%d (EMPTY)", cap_w) : ((cur_w == 1) ? fmt.tprintf("WATER 1/%d (~1 cup)", cap_w) : fmt.tprintf("WATER %d/%d (~%d cups)", cur_w, cap_w, cur_w))
	ui_text_ellipsis(r, x + 15, y + 38, 0.96, w_col, w_lbl, 140.0)

	// Segmented jade cup bar directly below the water readout so players visually count remaining cups
	bar_x := x + 15.0
	bar_y := y + 55.0
	bar_w: f32 = 132.0
	bar_h: f32 = 9.0
	gap_px: f32 = (cap_w > 8) ? 2.0 : 3.0
	seg_w := max((bar_w - f32(cap_w - 1) * gap_px) / f32(cap_w), 4.0)
	for i in 0 ..< cap_w {
		sx := bar_x + f32(i) * (seg_w + gap_px)
		if sx + seg_w > bar_x + bar_w + 1.0 {
			break
		}
		if i < cur_w {
			ui_wash(r, sx, bar_y, seg_w, bar_h, {pal.jade.r, pal.jade.g, pal.jade.b, 0.88})
			ui_rect(r, sx, bar_y, seg_w, 1.5, {0.82, 0.96, 0.90, 0.55})
		} else {
			ui_wash(r, sx, bar_y, seg_w, bar_h, {pal.ink.r, pal.ink.g, pal.ink.b, 0.14})
		}
		ui_rect(r, sx, bar_y + bar_h - 1.0, seg_w, 1.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.35})
	}

	ui_brush(r, x + 154, y + 39, 2, 26, {pal.brass.r, pal.brass.g, pal.brass.b, 0.45})

	// Bottom Row Right: Active Tea Leaf & Remaining Cups
	tea_name := "No Tea"
	tea_cups := 0
	if m.selected_tea >= 0 && m.selected_tea < len(g.teas) && m.selected_tea < len(m.tea_stock) {
		tea_name = g.teas[m.selected_tea].short_name
		tea_cups = m.tea_stock[m.selected_tea]
	}
	qty_str := fmt.tprintf("x%d", tea_cups)
	t_scale: f32 = 1.22
	qty_w := ui_measure(r, t_scale, qty_str)
	tea_x := x + 163.0
	max_name_w := max(x + w - 14.0 - tea_x - qty_w - 6.0, 40.0)
	ui_text_ellipsis(r, tea_x, y + 45, t_scale, pal.ink, tea_name, max_name_w)
	drawn_name_w := min(ui_measure(r, t_scale, tea_name), max_name_w)
	ui_text(r, tea_x + drawn_name_w + 5.0, y + 45, t_scale, (tea_cups > 0) ? pal.jade : pal.cinnabar, qty_str)
}

@(private)
build_stall_confirm_prompt :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	cw := min(max(sw - 380.0, 420.0), 500.0)
	ch: f32 = 104.0
	cx := (sw - cw) * 0.5
	if cx < 344.0 && sw >= 780.0 {
		cx = min(344.0, sw - cw - 16.0)
	}
	cx = clamp(cx, 16.0, max(16.0, sw - cw - 16.0))
	cy := sh - ch - 20.0
	if cx < 344.0 {
		cy = sh - 104.0 - ch
	}

	ui_small_scroll(r, cx, cy, cw, ch)
	ui_seal(r, cx + 16, cy + 12, 24, '茶')
	ui_text_ellipsis(r, cx + 48, cy + 12, 1.44, pal.ink, "SET UP TEA STALL HERE?", cw - 66.0)

	loc_txt := "Tea Horse Mountain Road  |  Tax-Free Roadside Pitch"
	loc_col := pal.muted
	if dist_xz(g.stall_confirm_pos, OVERLOOK_POS) < 7.5 {
		loc_txt = "Scenic Overlook  |  Tax-Free Literati Vista (+Bonus)"
		loc_col = pal.jade
	} else if is_in_village_square(g.stall_confirm_pos) {
		loc_txt = "Qingxi Village Square  |  Busy Foot Traffic (Tax Patrol)"
		loc_col = pal.amber
	}
	ui_text_ellipsis(r, cx + 48, cy + 34, 1.10, loc_col, loc_txt, cw - 66.0)
	ui_brush(r, cx + 16, cy + 54, cw - 32, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})

	gap: f32 = 14.0
	btn_w := (cw - 32.0 - gap) * 0.5
	btn_y := cy + 62.0
	btn_h: f32 = 28.0
	ui_card(r, cx + 16, btn_y, btn_w, btn_h, pal.jade, 1.45)
	ui_text_centered(r, cx + 16 + btn_w * 0.5, btn_y + 6, 1.24, pal.jade, "[E] Confirm Set Up")
	ui_register_click(g, cx + 16, btn_y, btn_w, btn_h, .Key_Press, int(sdl.Scancode.E))

	rx := cx + 16 + btn_w + gap
	ui_card(r, rx, btn_y, btn_w, btn_h, pal.brass, 1.0)
	ui_text_centered(r, rx + btn_w * 0.5, btn_y + 6, 1.24, pal.ink, "[ESC] Cancel")
	ui_register_click(g, rx, btn_y, btn_w, btn_h, .Key_Press, int(sdl.Scancode.ESCAPE))
}

@(private)
project_world_to_ui :: proc(vp: Mat4, world_pos: Vec3, vw, vh: f32) -> (sx, sy: f32, visible: bool) {
	clip := vp * Vec4{world_pos.x, world_pos.y, world_pos.z, 1.0}
	if clip.w <= 0.25 {
		return 0, 0, false
	}
	ndc_x := clip.x / clip.w
	ndc_y := clip.y / clip.w
	ndc_z := clip.z / clip.w
	if ndc_z < 0.0 || ndc_z > 1.0 {
		return 0, 0, false
	}
	sx = (ndc_x * 0.5 + 0.5) * vw
	sy = (0.5 - ndc_y * 0.5) * vh
	if sx < 36.0 || sx > vw - 36.0 || sy < 56.0 || sy > vh - 80.0 {
		return 0, 0, false
	}
	return sx, sy, true
}

@(private)
draw_world_marker_pill :: proc(r: ^Renderer, vp: Mat4, sw, sh: f32, merchant_pos, target_pos: Vec3, max_dist, fade_start: f32, label: string, accent: Vec4, pal: HUD_Palette) -> (px, py, pw, ph: f32, drawn: bool) {
	d := dist_xz(merchant_pos, target_pos)
	if d > max_dist {
		return 0, 0, 0, 0, false
	}
	sx, sy, vis := project_world_to_ui(vp, target_pos, sw, sh)
	if !vis {
		return 0, 0, 0, 0, false
	}
	alpha := 1.0 - smoothstep(fade_start, max_dist, d)
	if alpha <= 0.04 {
		return 0, 0, 0, 0, false
	}
	scale: f32 = 1.16
	tw := ui_measure(r, scale, label)
	pw = math.ceil(tw) + 22.0
	ph = 24.0
	px = math.floor(clamp(sx - pw * 0.5, 16.0, sw - pw - 16.0) + 0.5)
	py = math.floor(clamp(sy - ph * 0.5, 58.0, sh - 80.0 - ph) + 0.5)

	fg := Vec4{pal.ink.r, pal.ink.g, pal.ink.b, alpha}
	ui_slip(r, px, py, pw, ph, {accent.r, accent.g, accent.b, alpha})
	ui_text(r, px + 11, py + 5, scale, fg, label)
	return px, py, pw, ph, true
}

@(private)
draw_world_marker_pip :: proc(r: ^Renderer, sx, sy, alpha: f32, pal: HUD_Palette) {
	if alpha <= 0.04 {
		return
	}
	cx := math.floor(sx + 0.5)
	cy := math.floor(sy + 0.5)
	paper := Vec4{0.94 * r.ui_light, 0.89 * r.ui_light, 0.77 * r.ui_light, 0.96 * alpha}
	ui_diamond(r, cx, cy, 3.8, {pal.ink.r, pal.ink.g, pal.ink.b, 0.82 * alpha})
	ui_diamond(r, cx, cy, 2.6, paper)
	ui_diamond(r, cx, cy, 1.1, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, 0.92 * alpha})
}

@(private)
build_world_markers :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, vp: Mat4, pal: HUD_Palette) {
	m := &g.merchant

	// Floating Chinese Quest Medallion ('務') above active Roadside Encounter Traveler!
	if g.encounter_runner.active && (g.encounter_runner.state == .Running_To_Player || g.encounter_runner.state == .Waiting_For_Talk) {
		er := &g.encounter_runner
		d_er := dist_xz(m.pos, er.pos)
		if d_er <= 42.0 {
			head_p := er.pos + Vec3{0.0, 2.38, 0.0}
			if sx, sy, vis := project_world_to_ui(vp, head_p, sw, sh); vis {
				bob := math.sin(g.elapsed_time * 3.8) * 4.5
				pulse := 0.5 + 0.5 * math.sin(g.elapsed_time * 4.8)
				seal_sz := clamp(38.0 - d_er * 0.35, 26.0, 38.0)
				qx := math.floor(clamp(sx - seal_sz * 0.5, 20.0, sw - seal_sz - 20.0) + 0.5)
				qy := math.floor(clamp(sy - seal_sz + bob - 8.0, 58.0, sh - 120.0 - seal_sz) + 0.5)

				// Warm golden-parchment halo behind the carved cinnabar quest chop
				ui_wash(r, qx - 5.0, qy - 5.0, seal_sz + 10.0, seal_sz + 10.0, {0.96, 0.78, 0.34, 0.24 + 0.20 * pulse})
				ui_card(r, qx - 3.0, qy - 3.0, seal_sz + 6.0, seal_sz + 6.0, lerp_vec4(pal.amber, pal.cinnabar, 0.5 + 0.3 * pulse), 1.6)
				ui_seal(r, qx, qy, seal_sz, '務')
				ui_diamond(r, qx + seal_sz * 0.5, qy + seal_sz + 8.0, 4.0, lerp_vec4(pal.cinnabar, pal.amber, pulse * 0.5))

				if er.event_idx >= 0 && er.event_idx < len(g.events) && d_er <= 20.0 {
					ev := g.events[er.event_idx]
					spk := encounter_speaker_name(ev)
					tag := (d_er <= 5.2) ? fmt.tprintf("[E] Speak: %s", spk) : spk
					t_scale: f32 = 1.14
					tw := ui_measure(r, t_scale, tag)
					pw := math.ceil(tw) + 22.0
					ph: f32 = 24.0
					px := math.floor(clamp(qx + seal_sz * 0.5 - pw * 0.5, 16.0, sw - pw - 16.0) + 0.5)
					py := qy + seal_sz + 17.0
					ui_slip(r, px, py, pw, ph, pal.cinnabar)
					ui_text(r, px + 11.0, py + 5.0, t_scale, pal.ink, tag)
				}
			}
		}
	}

	World_Marker :: struct {
		pos:    Vec3,
		label:  string,
		accent: Vec4,
		dist:   f32,
		sx:     f32,
		sy:     f32,
	}
	MAX_LABEL_DIST   :: f32(15.0)
	LABEL_FADE_START :: f32(11.0)
	MAX_PIP_DIST     :: f32(24.0)
	PIP_FADE_START   :: f32(18.0)

	cands: [24]World_Marker
	n := 0

	add_cand := proc(cands: ^[24]World_Marker, n: ^int, vp: Mat4, sw, sh: f32, merchant_pos, target_pos: Vec3, label: string, accent: Vec4) {
		if n^ >= len(cands) {
			return
		}
		d := dist_xz(merchant_pos, target_pos)
		if d > MAX_PIP_DIST {
			return
		}
		sx, sy, vis := project_world_to_ui(vp, target_pos, sw, sh)
		if !vis {
			return
		}
		cands[n^] = World_Marker{pos = target_pos, label = label, accent = accent, dist = d, sx = sx, sy = sy}
		n^ += 1
	}

	spring_p := Vec3{SPRING_POS.x, terrain_height(SPRING_POS.x, SPRING_POS.z) + 1.5, SPRING_POS.z}
	shop_p   := Vec3{SHOP_COUNTER_POS.x, terrain_height(SHOP_COUNTER_POS.x, SHOP_COUNTER_POS.z) + 2.4, SHOP_COUNTER_POS.z}
	inn_p    := Vec3{INN_DOOR_POS.x, terrain_height(INN_DOOR_POS.x, INN_DOOR_POS.z) + 2.4, INN_DOOR_POS.z}
	grove_p  := Vec3{WILD_GROVE_POS.x, terrain_height(WILD_GROVE_POS.x, WILD_GROVE_POS.z) + 2.2, WILD_GROVE_POS.z}
	pass_p   := Vec3{NORTHERN_PASS_POS.x, terrain_height(NORTHERN_PASS_POS.x, NORTHERN_PASS_POS.z) + 2.6, NORTHERN_PASS_POS.z}

	add_cand(&cands, &n, vp, sw, sh, m.pos, spring_p, "[E] Spring Water",     pal.jade)
	add_cand(&cands, &n, vp, sw, sh, m.pos, shop_p,   "[E] Tea Supplier",     pal.amber)
	add_cand(&cands, &n, vp, sw, sh, m.pos, inn_p,    "[E] Cloud & Pine Inn", pal.amber)
	if !m.wild_plucked_today {
		add_cand(&cands, &n, vp, sw, sh, m.pos, grove_p, "[E] Wild Tea Grove", pal.jade)
	}
	if m.stall_pitched {
		stall_p := m.stall_pos + Vec3{0, 1.9, 0}
		add_cand(&cands, &n, vp, sw, sh, m.pos, stall_p, "[E] Tea Counter", pal.amber)
	}
	pass_label := can_take_smuggler_track(g) ? "[E] Gate | [F] Track" : "[E] Northern Pass"
	add_cand(&cands, &n, vp, sw, sh, m.pos, pass_p, pass_label, can_cross_northern_pass(g) ? pal.jade : pal.brass)

	for s in g.secrets {
		if s.discovered || s.id == "northern_pass_gate" {
			continue
		}
		sec_p := Vec3{s.pos_x, terrain_height(s.pos_x, s.pos_z) + 1.7, s.pos_z}
		add_cand(&cands, &n, vp, sw, sh, m.pos, sec_p, "[E] Inspect", pal.cinnabar)
	}

	// Sort nearest visible landmarks first
	for i in 1 ..< n {
		key := cands[i]
		j := i - 1
		for j >= 0 && cands[j].dist > key.dist {
			cands[j + 1] = cands[j]
			j -= 1
		}
		cands[j + 1] = key
	}

	if n == 0 {
		return
	}

	// ONLY the single nearest actionable landmark within 15m displays a full [E] paper slip
	pill_x, pill_y, pill_w, pill_h: f32
	has_pill := false
	start_pip := 0
	if cands[0].dist <= MAX_LABEL_DIST {
		pill_x, pill_y, pill_w, pill_h, has_pill = draw_world_marker_pill(
			r, vp, sw, sh, m.pos, cands[0].pos, MAX_LABEL_DIST, LABEL_FADE_START, cands[0].label, cands[0].accent, pal,
		)
		if has_pill {
			start_pip = 1
		}
	}

	// Secondary landmarks display only a tiny paper-and-ink diamond pip
	placed_pips: [6]Vec2
	n_pips := 0
	for i in start_pip ..< n {
		if n_pips >= len(placed_pips) {
			break
		}
		cm := cands[i]
		pip_x := cm.sx
		pip_y := cm.sy + math.sin(g.elapsed_time * 1.7 + f32(i) * 1.9) * 1.2

		if has_pill {
			pad: f32 = 10.0
			if pip_x >= pill_x - pad && pip_x <= pill_x + pill_w + pad &&
			   pip_y >= pill_y - pad && pip_y <= pill_y + pill_h + pad {
				continue
			}
		}
		overlap := false
		for p in 0 ..< n_pips {
			dx := pip_x - placed_pips[p].x
			dy := pip_y - placed_pips[p].y
			if dx * dx + dy * dy < 14.0 * 14.0 {
				overlap = true
				break
			}
		}
		if overlap {
			continue
		}

		pip_alpha := (1.0 - smoothstep(PIP_FADE_START, MAX_PIP_DIST, cm.dist)) * 0.84
		if i == 0 {
			pip_alpha *= smoothstep(LABEL_FADE_START, MAX_LABEL_DIST, cm.dist)
		}
		draw_world_marker_pip(r, pip_x, pip_y, pip_alpha, pal)
		placed_pips[n_pips] = {pip_x, pip_y}
		n_pips += 1
	}
}

@(private)
build_title_overlay :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	_ = sh
	// Compact hanging scroll in upper sky band so the mountain valley shines uninterrupted below
	cw := min(sw - 80.0, 640.0)
	ch: f32 = g.has_saved_game ? 286.0 : 254.0
	cx := (sw - cw) * 0.5
	cy: f32 = 34.0
	ty := cy + 5.0
	mid_x := sw * 0.5

	ui_hanging_scroll(r, cx, cy, cw, ch)

	// Cinnabar "ACT I DEMO" stamp on top-left corner of title scroll
	demo_tag := "ACT I DEMO"
	dw := ui_measure(r, 0.96, demo_tag) + 16.0
	ui_card(r, cx + 20, cy + 16, dw, 21, pal.cinnabar, 1.45)
	ui_text(r, cx + 28, cy + 20, 0.96, pal.cinnabar, demo_tag)

	// Brushed vertical title column ("Second Steep") signed with a cinnabar tea seal
	col_x := cx + cw - 62.0
	for ch_rune, i in ([3]rune{'第', '二', '泡'}) {
		ui_seal_char(r, col_x, cy + 26.0 + f32(i) * 38.0, 38.0, pal.ink, ch_rune)
	}
	ui_seal(r, col_x + 3.0, cy + 150.0, 32.0, '茶')

	ui_text_centered(r, mid_x, ty + 18, 4.1, pal.ink, "SECOND STEEP")
	ui_text_centered(r, mid_x, ty + 72, 1.38, pal.brass, "QINGXI MIST-VALLEY  |  PUBLIC DEMO")
	ui_brush(r, mid_x - 180, ty + 96, 360, 3, pal.ink)

	journal_lbl := fmt.tprintf("[J] TRAVEL JOURNAL (%d/5 ENDINGS)", count_unlocked_endings(g))
	btn_w: f32 = 344.0
	btn_x := mid_x - btn_w * 0.5
	cur_y := ty + 108.0

	if g.has_saved_game {
		ui_card(r, btn_x, cur_y, btn_w, 30, pal.amber, 1.55)
		ui_text_centered(r, mid_x, cur_y + 5, 1.56, pal.amber, "[ENTER / CLICK] CONTINUE JOURNEY")
		ui_register_click(g, btn_x, cur_y, btn_w, 30, .Key_Press, int(sdl.Scancode.RETURN))
		cur_y += 36.0

		ui_card(r, btn_x, cur_y, btn_w, 26, pal.ink, 0.95)
		ui_text_centered(r, mid_x, cur_y + 5, 1.34, pal.ink, "[N] NEW JOURNEY")
		ui_register_click(g, btn_x, cur_y, btn_w, 26, .Key_Press, int(sdl.Scancode.N))
		cur_y += 34.0
	} else {
		ui_card(r, btn_x, cur_y, btn_w, 32, pal.amber, 1.55)
		ui_text_centered(r, mid_x, cur_y + 6, 1.60, pal.amber, "[ENTER / CLICK] BEGIN THE ROAD")
		ui_register_click(g, btn_x, cur_y, btn_w, 32, .Key_Press, int(sdl.Scancode.RETURN))
		cur_y += 40.0
	}

	// Clickable Art Style pills ([F1] Shan-Shui / [F2] Sumi-e / [F3] Woodblock)
	pill_gap: f32 = 10.0
	pill_w: f32 = 136.0
	pills_w := pill_w * 3.0 + pill_gap * 2.0
	px0 := mid_x - pills_w * 0.5
	style_labels := [3]string{"[F1] SHAN-SHUI", "[F2] SUMI-E", "[F3] WOODBLOCK"}
	style_keys   := [3]sdl.Scancode{.F1, .F2, .F3}
	for si in 0 ..< 3 {
		px := px0 + f32(si) * (pill_w + pill_gap)
		active := int(g.shader_style) == si
		acc := active ? pal.jade : pal.brass
		ui_card(r, px, cur_y, pill_w, 24, acc, active ? 1.55 : 0.75)
		ui_text_centered(r, px + pill_w * 0.5, cur_y + 5, 1.04, active ? pal.jade : pal.muted, style_labels[si])
		ui_register_click(g, px, cur_y, pill_w, 24, .Key_Press, int(style_keys[si]))
	}
	cur_y += 32.0

	ui_card(r, btn_x, cur_y, btn_w, 24, pal.brass, 0.90)
	ui_text_centered(r, mid_x, cur_y + 5, 1.18, pal.brass, journal_lbl)
	ui_register_click(g, btn_x, cur_y, btn_w, 24, .Key_Press, int(sdl.Scancode.J))
}

@(private)
build_opening_dilemma_card :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.28})

	mw := min(sw - 68.0, 764.0)
	iw := mw - 56.0
	compact := sh < 580.0

	title := "FIRST MORNING ON THE ROAD"
	subtitle := "ONE TEA BRICK, FIVE WEN, AND LITTLE CRANE'S LIST"
	byline := "Gu Fuyuan (Lao Gu, 61) -- Walking north after his frail son Xiao-He ('Little Crane') passed before spring."
	body := "After folding his leaky two-copper Qionglai copyist awning, sixty-one-year-old Lao Gu shoulders a bamboo carrying pole with his last five copper, one coarse tea brick, their battered margin-annotated Analects (a flat paper crane tucked in the back), and Xiao-He's cloth-wrapped chipped clay cup."
	closing := "The first steep wakes the bitter leaf and is poured away in haste; only in the second steep does the mountain open its sweetness."

	idx := find_ending_index_by_id(g, "opening_dilemma")
	if idx >= 0 && idx < len(g.endings) {
		e := g.endings[idx]
		if len(e.title) > 0            { title = e.title }
		if len(e.subtitle) > 0         { subtitle = e.subtitle }
		if len(e.body) > 0             { body = e.body }
		if len(e.analects_closing) > 0 { closing = e.analects_closing }
	}

	opt_e_hdr  := "[1] BUY KETTLE & CUPS (-3C)"
	opt_e_desc := "Keep your coarse tea brick (4 cups), water jug, Xiao-He's chipped cup & Analects. Walk Little Crane's tea road."
	opt_w_hdr  := "[2] SELL BRICK FOR RICE WINE"
	opt_w_desc := "Trade your lone tea brick for warm huangjiu rice wine and a soft inn bed tonight (early ending)."

	by_scale: f32        = compact ? 1.06 : 1.16
	body_scale: f32      = compact ? 1.18 : 1.32
	quote_scale: f32     = compact ? 1.14 : 1.26
	card_hdr_scale: f32  = compact ? 1.28 : 1.44
	card_body_scale: f32 = compact ? 1.12 : 1.24

	hdr_h: f32 = compact ? 64.0 : 72.0
	gap: f32 = 16.0
	card_w := (iw - gap) * 0.5
	pad_v: f32 = compact ? 8.0 : 12.0
	foot_h: f32 = compact ? 34.0 : 40.0

	measure_opening := proc(
		r: ^Renderer, iw, card_w, hdr_h, pad_v, foot_h: f32, compact: bool,
		byline, body, closing, opt_e_desc, opt_w_desc: string,
		by_s, body_s, quote_s, card_s: f32,
	) -> (by_h, body_h, quote_h, card_h, total_h: f32) {
		by_h = f32(max(count_wrapped_lines(r, byline, by_s, iw), 1)) * (ui_text_px_size(by_s) * 1.18)
		body_h = f32(max(count_wrapped_lines(r, body, body_s, iw), 1)) * (ui_text_px_size(body_s) * 1.18)
		quote_h = f32(max(count_wrapped_lines(r, closing, quote_s, iw - 28.0), 1)) * (ui_text_px_size(quote_s) * 1.18) + 14.0
		cl_lines := max(
			count_wrapped_lines(r, opt_e_desc, card_s, card_w - 26.0),
			count_wrapped_lines(r, opt_w_desc, card_s, card_w - 26.0),
		)
		card_h = max(compact ? 82.0 : 100.0, 36.0 + f32(max(cl_lines, 1)) * (ui_text_px_size(card_s) * 1.18) + 12.0)
		total_h = hdr_h + pad_v + by_h + 6.0 + body_h + pad_v + quote_h + pad_v + card_h + foot_h
		return
	}

	by_h, body_h, quote_h, card_h, total_h := measure_opening(
		r, iw, card_w, hdr_h, pad_v, foot_h, compact,
		byline, body, closing, opt_e_desc, opt_w_desc,
		by_scale, body_scale, quote_scale, card_body_scale,
	)
	if total_h > sh - 48.0 {
		by_scale *= 0.90
		body_scale *= 0.90
		quote_scale *= 0.90
		card_body_scale *= 0.90
		by_h, body_h, quote_h, card_h, total_h = measure_opening(
			r, iw, card_w, hdr_h, pad_v, foot_h, compact,
			byline, body, closing, opt_e_desc, opt_w_desc,
			by_scale, body_scale, quote_scale, card_body_scale,
		)
	}

	mh := clamp(total_h, 336.0, sh - 48.0)
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5, 30.0)
	ui_hanging_scroll(r, mx, my, mw, mh)

	ui_seal(r, mx + 20, my + (compact ? 14.0 : 18.0), 32, '晨')
	ui_text_ellipsis(r, mx + 60, my + (compact ? 14.0 : 18.0), compact ? 1.72 : 1.92, pal.brass, title, mw - 86.0)
	ui_text_ellipsis(r, mx + 60, my + (compact ? 38.0 : 45.0), compact ? 1.18 : 1.28, pal.muted, subtitle, mw - 86.0)
	ui_brush(r, mx + 24, my + hdr_h - 2.0, mw - 48, 3, pal.ink)

	cur_y := my + hdr_h + pad_v
	ui_text_wrapped(r, mx + 28, cur_y, by_scale, pal.cinnabar, byline, iw)
	cur_y += by_h + 6.0

	ui_text_wrapped(r, mx + 28, cur_y, body_scale, pal.ink, body, iw)
	cur_y += body_h + pad_v

	ui_card(r, mx + 28, cur_y, iw, quote_h, pal.jade, 0.85)
	ui_brush(r, mx + 34, cur_y + 6.0, 3, max(quote_h - 12.0, 12.0), pal.jade)
	ui_text_wrapped(r, mx + 44, cur_y + 7.0, quote_scale, pal.jade, closing, iw - 28.0)
	cur_y += quote_h + pad_v

	// Side-by-side brushed decision cards clamped inside scroll bounds
	avail_card_h := (my + mh - foot_h + 4.0) - cur_y
	eff_card_h := min(card_h, max(avail_card_h, 74.0))

	ui_card(r, mx + 28, cur_y, card_w, eff_card_h, pal.jade)
	ui_text_ellipsis(r, mx + 40, cur_y + 11.0, card_hdr_scale, pal.jade, opt_e_hdr, card_w - 24.0)
	ui_text_wrapped(r, mx + 40, cur_y + 34.0, card_body_scale, pal.ink, opt_e_desc, card_w - 26.0)
	ui_register_click(g, mx + 28, cur_y, card_w, eff_card_h, .Key_Press, int(sdl.Scancode._1))

	rx := mx + 28.0 + card_w + gap
	ui_card(r, rx, cur_y, card_w, eff_card_h, pal.amber)
	ui_text_ellipsis(r, rx + 12.0, cur_y + 11.0, card_hdr_scale, pal.amber, opt_w_hdr, card_w - 24.0)
	ui_text_wrapped(r, rx + 12.0, cur_y + 34.0, card_body_scale, pal.ink, opt_w_desc, card_w - 26.0)
	ui_register_click(g, rx, cur_y, card_w, eff_card_h, .Key_Press, int(sdl.Scancode._2))

	footer := (g.dialogue_lock_timer > 0.0) ? "..." : "[1] / [2] OR CLICK CARD TO CHOOSE  |  [F1-F3] ART STYLE  |  [ESC] TITLE"
	ui_text_centered(r, sw * 0.5, my + mh - (compact ? 25.0 : 28.0), compact ? 1.16 : 1.24, pal.muted, footer)
}

@(private)
build_shop_menu :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.28})

	m := &g.merchant
	mw: f32 = min(sw - 64.0, 660.0)
	mh: f32 = 446.0
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5 - 4.0, 34.0)
	ui_hanging_scroll(r, mx, my, mw, mh)

	ui_seal(r, mx + mw - 56, my + 20, 32, '市')
	ui_text(r, mx + 24, my + 20, 1.86, pal.brass, "VILLAGE TEA SUPPLIER & CARTWRIGHT")
	ui_text(r, mx + 24, my + 54, 1.24, pal.amber, fmt.tprintf("COPPER: %dc  |  [W/S] MOVE  |  [ENTER / CLICK] BUY  |  [E] CLOSE", m.copper))
	ui_brush(r, mx + 24, my + 74, mw - 48, 3, pal.ink)

	items: [16]Shop_Item
	count := build_shop_items(g, &items)
	max_vis :: 13
	win_start := 0
	if count > max_vis && g.shop_cursor >= max_vis {
		win_start = min(g.shop_cursor - max_vis + 1, count - max_vis)
	}
	ry := my + 84.0
	for i in win_start ..< min(win_start + max_vis, count) {
		it := items[i]
		selected := (i == g.shop_cursor)
		if selected {
			wash_c := it.demo_locked ? pal.brass : pal.amber
			ui_wash(r, mx + 20, ry - 4, mw - 40, 22, {wash_c.r, wash_c.g, wash_c.b, 0.24})
		}
		ui_register_click(g, mx + 20, ry - 4, mw - 40, 22, .Shop_Select, i)

		row_label := it.label
		if it.kind == 0 && !it.demo_locked && it.param >= 0 && it.param < len(g.teas) && it.param < len(m.tea_stock) {
			row_label = fmt.tprintf("%s (+%d | Stock %d)", it.label, g.teas[it.param].servings_per_buy, m.tea_stock[it.param])
		}
		if it.demo_locked {
			lock_str := "NORTH OF PASS (FULL GAME)"
			lw := ui_measure(r, 1.06, lock_str)
			ui_text_ellipsis(r, mx + 28, ry, 1.26, pal.muted, row_label, mw - 72 - lw)
			ui_text(r, mx + mw - 28 - lw, ry + 2, 1.06, pal.brass, lock_str)
		} else {
			col := selected ? pal.amber : (m.copper >= it.cost ? pal.ink : pal.muted)
			cost_str := fmt.tprintf("%d COPPER", it.cost)
			cost_w := ui_measure(r, 1.32, cost_str)
			ui_text_ellipsis(r, mx + 28, ry, 1.32, col, row_label, mw - 68 - cost_w)
			ui_text(r, mx + mw - 28 - cost_w, ry, 1.32, m.copper >= it.cost ? pal.jade : pal.cinnabar, cost_str)
		}
		ry += 24.0
	}
	// Clickable Close pill in bottom-right corner of shop scroll
	cls_w: f32 = 96.0
	cls_x := mx + mw - 24.0 - cls_w
	cls_y := my + mh - 36.0
	ui_card(r, cls_x, cls_y, cls_w, 22, pal.brass, 0.95)
	ui_text_centered(r, cls_x + cls_w * 0.5, cls_y + 4, 1.08, pal.ink, "[E] Close")
	ui_register_click(g, cls_x, cls_y, cls_w, 22, .Key_Press, int(sdl.Scancode.ESCAPE))
	if win_start > 0 {
		ui_text(r, mx + mw - 38, my + 74, 1.3, pal.brass, "^")
	}
	if win_start + max_vis < count {
		ui_text(r, mx + mw - 38, my + mh - 30, 1.3, pal.brass, "v")
	}

	// Surface shopkeeper feedback (e.g. insufficient copper) cleanly in the footer strip when no toast is shown
	has_visible_toast := false
	for ti in 0 ..< MAX_TOASTS {
		if g.toasts[ti].timer > 0 && g.toasts[ti].text_len > 0 {
			has_visible_toast = true
			break
		}
	}
	if !has_visible_toast && g.subtitle_timer > 0 && len(g.subtitle) > 0 {
		ui_text_ellipsis(r, mx + 28, my + 408, 1.18, pal.cinnabar, g.subtitle, mw - 76.0)
	}
}

@(private)
build_night_reflection :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.34})

	m := &g.merchant
	mw := min(sw - 64.0, 760.0)
	iw := mw - 64.0

	title := g.slept_in_inn ? "CLOUD & PINE INN - CANDLELIGHT REFLECTION" : "ROADSIDE CAMPFIRE - NIGHTLY ANALECTS"
	summary := fmt.tprintf("DAY %d  |  SERVED %d CUPS  |  EARNED %d COPPER  |  YI %d / LI %d",
		g.day_number, m.served_today, m.earned_today, m.yi, m.li)
	quote := ""
	reflection := ""
	if g.reflection_idx >= 0 && g.reflection_idx < len(g.analects) {
		a := g.analects[g.reflection_idx]
		quote = a.quote
		reflection = a.reflection
	}

	q_h := f32(max(count_wrapped_lines(r, quote, 1.50, iw), 1)) * (ui_text_px_size(1.50) * 1.22)
	r_h := f32(max(count_wrapped_lines(r, reflection, 1.40, iw - 14.0), 1)) * (ui_text_px_size(1.40) * 1.22)
	mh := clamp(160.0 + q_h + r_h, 256.0, sh - 72.0)
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5 - 4.0, 34.0)

	ui_hanging_scroll(r, mx, my, mw, mh)
	ui_seal(r, mx + mw - 56, my + 20, 32, '夜')
	ui_text_ellipsis(r, mx + 26, my + 20, 1.72, pal.brass, title, mw - 94.0)
	ui_text_ellipsis(r, mx + 26, my + 48, 1.26, pal.muted, summary, mw - 94.0)
	ui_brush(r, mx + 24, my + 72, mw - 48, 3, pal.ink)

	qy := my + 88.0
	if len(quote) > 0 {
		ui_text_wrapped(r, mx + 32, qy, 1.50, pal.ink, quote, iw)
	}
	ry := qy + q_h + 18.0
	if len(reflection) > 0 {
		ui_brush(r, mx + 28, ry, 3, max(r_h - 4.0, 16.0), pal.jade)
		ui_text_wrapped(r, mx + 42, ry, 1.40, pal.jade, reflection, iw - 14.0)
	}

	if g.dialogue_lock_timer <= 0.0 {
		pulse := 0.78 + 0.22 * (0.5 + 0.5 * math.sin(g.elapsed_time * 3.6))
		ui_text_centered(r, sw * 0.5, my + mh - 36, 1.46, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse}, "[SPACE / ENTER] WAKE AT DAWN")
	} else {
		ui_text_centered(r, sw * 0.5, my + mh - 36, 1.36, pal.muted, "...")
	}
}

@(private)
compass_strip_bounds :: proc(sw: f32) -> (cx, cw: f32) {
	cw = min(320.0, max(sw - 440.0, 200.0))
	cx = math.floor((sw - cw) * 0.5)
	return
}

@(private)
build_compass_strip :: proc(r: ^Renderer, g: ^Game_State, sw: f32, pal: HUD_Palette) {
	cx, cw := compass_strip_bounds(sw)
	ch: f32 = 26.0
	cy: f32 = 16.0
	mid_x := cx + cw * 0.5

	ink   := Vec4{pal.ink.r, pal.ink.g, pal.ink.b, 0.96}
	faint := Vec4{pal.ink.r, pal.ink.g, pal.ink.b, 0.34}

	// Torn mulberry paper slip with brushed brass outline
	ui_slip(r, cx, cy, cw, ch, pal.brass)

	// Camera horizontal forward (N = -Z, E = +X, S = +Z, W = -X)
	fx := g.cam_target.x - g.cam_pos.x
	fz := g.cam_target.z - g.cam_pos.z
	fl := math.sqrt(fx * fx + fz * fz)
	if fl < 1e-4 {
		fx = -math.sin(g.cam_yaw)
		fz = -math.cos(g.cam_yaw)
	} else {
		fx /= fl
		fz /= fl
	}
	heading := math.atan2(fx, -fz) * (180.0 / math.PI)

	pixels_per_deg := (cw - 20.0) / 120.0
	labels := [4]string{"N", "E", "S", "W"}
	for i in 0 ..< 72 {
		bearing := f32(i) * 5.0
		delta := bearing - heading
		for delta > 180.0  { delta -= 360.0 }
		for delta < -180.0 { delta += 360.0 }
		if delta < -56.0 || delta > 56.0 {
			continue
		}
		tx := math.floor(mid_x + delta * pixels_per_deg + 0.5)
		if i % 18 == 0 {
			letter := labels[i / 18]
			tw := ui_measure(r, 1.16, letter)
			ui_text(r, tx - tw * 0.5, cy + 5, 1.16, ink, letter)
		} else {
			major := (i % 3 == 0)
			tick_h: f32 = major ? 7.0 : 3.5
			ui_rect(r, tx, cy + ch - 4 - tick_h, 1, tick_h, major ? ink : faint)
		}
	}

	// Subtle jade pip for pitched stall if within view arc
	if g.merchant.stall_pitched {
		sdx := g.merchant.stall_pos.x - g.merchant.pos.x
		sdz := g.merchant.stall_pos.z - g.merchant.pos.z
		if sdx * sdx + sdz * sdz > 4.0 {
			s_bearing := math.atan2(sdx, -sdz) * (180.0 / math.PI)
			s_delta := s_bearing - heading
			for s_delta > 180.0  { s_delta -= 360.0 }
			for s_delta < -180.0 { s_delta += 360.0 }
			if s_delta >= -56.0 && s_delta <= 56.0 {
				sx := math.floor(mid_x + s_delta * pixels_per_deg + 0.5)
				ui_diamond(r, sx, cy + 6, 3.0, pal.jade)
			}
		}
	}

	// Stationary cinnabar cardinal diamond centered on bottom edge
	ui_diamond(r, mid_x, cy + ch - 1, 4.4, pal.brass)
	ui_diamond(r, mid_x, cy + ch - 1, 3.2, pal.cinnabar)
}

@(private)
build_dialogue_scroll :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) -> f32 {
	m := &g.merchant
	is_greeting := g.brew_phase == .Greeting

	speaker := g.subtitle_speaker
	body := g.subtitle
	tea_hint := ""
	is_companion := false
	comp_idx := -1
	comp_title := ""
	if g.seated_customer >= 0 && g.seated_customer < len(g.customers) {
		c := g.customers[g.seated_customer]
		if c.companion_idx >= 0 && c.companion_idx < len(g.companions_def) && c.companion_idx < NUM_COMPANIONS {
			is_companion = true
			comp_idx = c.companion_idx
		}
		disp_name := customer_display_name(g, c)
		comp_title = customer_display_title(g, c)
		if len(speaker) == 0 {
			speaker = disp_name
		}
		if len(body) == 0 && is_greeting {
			if is_companion {
				cd := g.companions_def[comp_idx]
				st := clamp(g.companions[comp_idx].stage, 0, len(cd.stages) - 1)
				body = cd.stages[st].greeting
			} else if len(g.archetypes) > 0 {
				a_idx := clamp(c.archetype_idx, 0, len(g.archetypes) - 1)
				body = g.archetypes[a_idx].greeting
			}
		}
		if is_greeting && len(g.teas) > 0 {
			req_idx := clamp(c.requested_tea, 0, len(g.teas) - 1)
			tea_hint = fmt.tprintf("Longs for: %s", g.teas[req_idx].short_name)
			if req_idx < len(m.tea_stock) && m.tea_stock[req_idx] <= 0 {
				tea_hint = fmt.tprintf("Longs for: %s (Out)", g.teas[req_idx].short_name)
			}
		}
	}
	if len(speaker) == 0 { speaker = "Wayfarer" }
	if len(body) == 0    { body = "A warm bowl of tea takes the chill from the pass." }

	header_speaker := speaker
	if is_companion && len(comp_title) > 0 && !strings.contains(speaker, comp_title) {
		header_speaker = fmt.tprintf("%s -- %s", speaker, comp_title)
	}

	rumor := (!is_greeting && len(g.dialogue_rumor) > 0) ? g.dialogue_rumor : ""
	payout := (!is_greeting && len(g.dialogue_payout) > 0) ? g.dialogue_payout : ""

	// Hero silk-mounted small scroll anchored cleanly in the lower third
	card_w := min(sw - 64.0, 680.0)
	text_w := card_w - 56.0
	extra_comp_h: f32 = is_companion ? 26.0 : 0.0
	max_card_h := min(sh * 0.50, 336.0)

	body_scale: f32 = (sh < 580.0) ? 1.32 : 1.44
	rumor_scale: f32 = (sh < 580.0) ? 1.18 : 1.28

	rumor_line := (len(rumor) > 0) ? fmt.tprintf("Whispered on the road: %s", rumor) : ""
	extra_rumor_gap: f32 = (len(rumor_line) > 0) ? 10.0 : 0.0

	body_lines := max(count_wrapped_lines(r, body, body_scale, text_w), 1)
	body_h := f32(body_lines) * (ui_text_px_size(body_scale) * 1.20)
	rumor_h: f32 = 0.0
	if len(rumor_line) > 0 {
		rl := max(count_wrapped_lines(r, rumor_line, rumor_scale, text_w - 22.0), 1)
		rumor_h = 14.0 + f32(rl) * (ui_text_px_size(rumor_scale) * 1.18)
	}
	if 106.0 + extra_comp_h + body_h + extra_rumor_gap + rumor_h > max_card_h {
		body_scale = min(body_scale, 1.20)
		rumor_scale = min(rumor_scale, 1.12)
		body_lines = max(count_wrapped_lines(r, body, body_scale, text_w), 1)
		body_h = f32(body_lines) * (ui_text_px_size(body_scale) * 1.18)
		if len(rumor_line) > 0 {
			rl := max(count_wrapped_lines(r, rumor_line, rumor_scale, text_w - 22.0), 1)
			rumor_h = 14.0 + f32(rl) * (ui_text_px_size(rumor_scale) * 1.18)
		}
		if 106.0 + extra_comp_h + body_h + extra_rumor_gap + rumor_h > max_card_h {
			body_scale = min(body_scale, 1.06)
			rumor_scale = min(rumor_scale, 1.00)
			body_lines = max(count_wrapped_lines(r, body, body_scale, text_w), 1)
			body_h = f32(body_lines) * (ui_text_px_size(body_scale) * 1.18)
			if len(rumor_line) > 0 {
				rl := max(count_wrapped_lines(r, rumor_line, rumor_scale, text_w - 22.0), 1)
				rumor_h = 14.0 + f32(rl) * (ui_text_px_size(rumor_scale) * 1.18)
			}
		}
	}

	card_h := clamp(106.0 + extra_comp_h + body_h + extra_rumor_gap + rumor_h, 162.0 + extra_comp_h, max_card_h)
	sx := math.floor((sw - card_w) * 0.5)
	sy := math.floor(sh - 32.0 - card_h)

	ui_small_scroll(r, sx, sy, card_w, card_h)

	// Carved cinnabar tea seal + speaker header
	ui_seal(r, sx + 18, sy + 14, 26, '茶')

	right_tag := is_greeting ? tea_hint : payout
	right_tag_w: f32 = 0.0
	if len(right_tag) > 0 {
		tag_scale: f32 = 1.12
		right_tag_w = min(ui_measure(r, tag_scale, right_tag) + 20.0, card_w * 0.38)
		tx := sx + card_w - 20.0 - right_tag_w
		ty := sy + 14.0
		tag_col := is_greeting ? pal.brass : pal.jade
		ui_card(r, tx, ty, right_tag_w, 24, tag_col, is_greeting ? 0.9 : 1.35)
		ui_text_ellipsis(r, tx + 10.0, ty + 5.0, tag_scale, tag_col, right_tag, right_tag_w - 18.0)
	}

	spk_scale: f32 = is_companion ? 1.42 : 1.54
	spk_max_w := card_w - 78.0 - (right_tag_w > 0 ? right_tag_w + 10.0 : 0.0)
	ui_text_ellipsis(r, sx + 52, sy + 17, spk_scale, pal.cinnabar, header_speaker, max(spk_max_w, 120.0))

	// Named Companion Soul-on-the-Road warmth pips & optional Keepsake brass tag
	if is_companion {
		cd := g.companions_def[comp_idx]
		cm := g.companions[comp_idx]
		rib_y := sy + 44.0
		rib_h: f32 = 21.0

		soul_lbl := "SOUL ON THE ROAD"
		lbl_scale: f32 = 0.96
		lbl_w := ui_measure(r, lbl_scale, soul_lbl)
		warmth_txt := (cm.warmth > 0) ? fmt.tprintf("+%d", cm.warmth) : fmt.tprintf("%d", cm.warmth)
		wtxt_w := ui_measure(r, lbl_scale, warmth_txt)
		pips_w: f32 = 5.0 * 9.5
		badge_w := 16.0 + lbl_w + 10.0 + pips_w + 6.0 + wtxt_w + 8.0
		badge_col := (cm.warmth >= 0) ? pal.jade : pal.cinnabar
		ui_card(r, sx + 22, rib_y, badge_w, rib_h, badge_col, 1.0)
		ui_text(r, sx + 30, rib_y + 5.0, lbl_scale, badge_col, soul_lbl)

		pip_x0 := sx + 30.0 + lbl_w + 11.0
		pip_cy := rib_y + rib_h * 0.5
		filled_pips := (cm.warmth <= 0) ? 0 : clamp((cm.warmth + 1) / 2, 1, 5)
		empty_col := (cm.warmth < 0) ? Vec4{pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, 0.36} : Vec4{pal.brass.r, pal.brass.g, pal.brass.b, 0.32}
		fill_col := (cm.warmth >= 5) ? pal.amber : pal.jade
		for pi in 0 ..< 5 {
			px := pip_x0 + f32(pi) * 9.5
			ui_diamond(r, px, pip_cy, 3.2, (pi < filled_pips) ? fill_col : empty_col)
		}
		ui_text(r, pip_x0 + pips_w + 2.0, rib_y + 5.0, lbl_scale, badge_col, warmth_txt)

		if cm.keepsake_gifted && len(cd.keepsake_name) > 0 {
			ks_txt := fmt.tprintf("Keepsake: %s", cd.keepsake_name)
			ks_avail := (sx + card_w - 20.0) - (sx + 22.0 + badge_w + 10.0)
			if ks_avail > 96.0 {
				ks_w := min(ui_measure(r, 0.98, ks_txt) + 18.0, ks_avail)
				ks_x := sx + card_w - 20.0 - ks_w
				ui_card(r, ks_x, rib_y, ks_w, rib_h, pal.amber, 1.35)
				ui_text_ellipsis(r, ks_x + 9.0, rib_y + 5.0, 0.98, pal.brass, ks_txt, ks_w - 16.0)
			}
		}
	}

	div_y := sy + (is_companion ? 71.0 : 46.0)
	ui_brush(r, sx + 18, div_y, card_w - 36, 2, {pal.ink.r, pal.ink.g, pal.ink.b, 0.72})

	// Generous walnut-sumi Palatino dialogue prose
	body_y := div_y + 8.0
	ui_text_wrapped(r, sx + 28, body_y, body_scale, pal.ink, body, text_w)

	// Optional golden rumor ui_card inset in .Dialogue_Hold
	if len(rumor_line) > 0 {
		ry := body_y + body_h + 10.0
		max_rh := (sy + card_h - 40.0) - ry
		if max_rh >= 26.0 {
			ui_card(r, sx + 24, ry, card_w - 48, min(rumor_h, max_rh), pal.amber, 1.35)
			ui_text_wrapped(r, sx + 36, ry + 6, rumor_scale, pal.amber, rumor_line, text_w - 22.0)
		}
	}

	// Bottom-right Continue button reflecting anti-skip dialogue_lock_timer
	if g.dialogue_lock_timer <= 0.0 {
		hint := "[SPACE / CLICK] Continue"
		pulse := 0.78 + 0.22 * (0.5 + 0.5 * math.sin(g.elapsed_time * 3.8))
		hw := ui_measure(r, 1.26, hint)
		bw := hw + 26.0
		bh: f32 = 24.0
		bx := sx + card_w - 22.0 - bw
		by := sy + card_h - 34.0
		ui_card(r, bx, by, bw, bh, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse}, 1.15)
		ui_diamond(r, bx + 9.0, by + bh * 0.5, 2.8, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse})
		ui_text(r, bx + 17.0, by + 5.0, 1.26, {pal.ink.r, pal.ink.g, pal.ink.b, pulse}, hint)
	} else {
		dots := "..."
		dw := ui_measure(r, 1.30, dots)
		ui_text(r, sx + card_w - 26.0 - dw, sy + card_h - 30.0, 1.30, pal.muted, dots)
	}
	return sy - 10.0
}

@(private)
build_brewing_hud :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) -> f32 {
	m := &g.merchant
	at_overlook := is_stall_at_overlook(g)
	poetic_hour := at_overlook && is_poetic_hour(g.day_time)

	// Compact Overlook paper slips cleanly at top-left (y=16, zero WASD wall!)
	if at_overlook {
		bx: f32 = 16.0
		by: f32 = 16.0
		bh: f32 = 26.0
		b_scale: f32 = 1.08
		max_bw := min(300.0, max((sw - 420.0) * 0.5 - 20.0, 190.0))

		vista_lbl := "SCENIC OVERLOOK | LITERATI VISTA"
		vista_w := min(ui_measure(r, b_scale, vista_lbl) + 26.0, max_bw)
		ui_slip(r, bx, by, vista_w, bh, pal.jade)
		ui_text_ellipsis(r, bx + 12, by + 6, b_scale, pal.jade, vista_lbl, vista_w - 20.0)

		if poetic_hour {
			pulse := 0.5 + 0.5 * math.sin(g.elapsed_time * 3.4)
			py_b := by + bh + 8.0
			poetic_lbl := "POETIC HOUR (+1C, +1 YI)"
			poetic_w := min(ui_measure(r, b_scale, poetic_lbl) + 26.0, max_bw)
			poetic_bd := lerp_vec4(pal.amber, pal.cinnabar, pulse)
			ui_slip(r, bx, py_b, poetic_w, bh, poetic_bd)
			ui_wash(r, bx + 4, py_b + 4, poetic_w - 8, bh - 8, {poetic_bd.r, poetic_bd.g, poetic_bd.b, 0.12 + 0.14 * pulse})
			ui_text_ellipsis(r, bx + 12, py_b + 6, b_scale, poetic_bd, poetic_lbl, poetic_w - 20.0)
		}
	}

	// Hero Conversation Scroll owns the lower screen during .Greeting and .Dialogue_Hold
	if g.brew_phase == .Greeting || g.brew_phase == .Dialogue_Hold {
		return build_dialogue_scroll(r, g, sw, sh, pal)
	}

	// Multi-seat header: HIDE all empty seats; show sleek seat tabs ONLY when occupied > 1!
	max_seats := max_stall_seats(m.stall_tier)
	other_occupied := 0
	vis_seats: [3]int
	vis_count := 0
	if m.stall_tier > .Biandan_Mat && max_seats > 1 {
		for s in SEAT_ORDER {
			if s >= max_seats { continue }
			c_idx := (s < len(g.seated_seats)) ? g.seated_seats[s] : -1
			if c_idx >= 0 && c_idx < len(g.customers) {
				st := g.customers[c_idx].state
				if st == .Seated || st == .Approaching_Stall {
					vis_seats[vis_count] = s
					vis_count += 1
					if s != g.active_seat {
						other_occupied += 1
					}
				}
			}
		}
	}

	if m.stall_tier > .Biandan_Mat && other_occupied > 0 && vis_count >= 2 {
		gap: f32 = 10.0
		card_w := clamp((min(sw - 520.0, 440.0) - f32(vis_count - 1) * gap) / f32(vis_count), 110.0, 180.0)
		total_w := card_w * f32(vis_count) + gap * f32(vis_count - 1)
		card_h: f32 = 52.0
		tx := (sw - total_w) * 0.5
		ty: f32 = 16.0

		for vi in 0 ..< vis_count {
			s := vis_seats[vi]
			is_active := s == g.active_seat
			cust_idx := g.seated_seats[s]
			c := g.customers[cust_idx]
			seated := c.state == .Seated && len(g.archetypes) > 0 && len(g.teas) > 0

			bd := is_active ? pal.cinnabar : pal.jade
			ui_slip(r, tx, ty, card_w, card_h, bd)
			if is_active {
				ui_wash(r, tx + 6, ty + 4, card_w - 12, 13, {pal.amber.r, pal.amber.g, pal.amber.b, 0.24})
			}

			pos_lbl := "CENTER"
			if s == 1 { pos_lbl = "LEFT" }
			if s == 2 { pos_lbl = "RIGHT" }
			ui_text_centered(r, tx + card_w * 0.5, ty + 5, 0.94, is_active ? pal.cinnabar : pal.muted, pos_lbl)

			if seated {
				req_idx := clamp(c.requested_tea, 0, len(g.teas) - 1)
				pref := g.teas[req_idx]
				guest_name := customer_display_name(g, c)
				is_named := c.companion_idx >= 0 && c.companion_idx < len(g.companions_def)
				name_col := is_named ? (is_active ? pal.cinnabar : pal.brass) : pal.ink
				ui_text_ellipsis(r, tx + 8, ty + 19, 1.06, name_col, guest_name, card_w - 16.0)
				ui_text_ellipsis(r, tx + 8, ty + 34, 0.96, pal.jade, pref.short_name, card_w - 16.0)
			} else {
				ui_text_centered(r, tx + card_w * 0.5, ty + 25, 1.00, pal.jade, "Approaching...")
			}
			tx += card_w + gap
		}

		if g.brew_phase == .Idle && g.steep_number != 2 {
			hint_txt := "[LEFT/RIGHT] Switch Seat"
			hint_w := ui_measure(r, 1.02, hint_txt) + 22.0
			hint_y := ty + card_h + 8.0
			ui_slip(r, (sw - hint_w) * 0.5, hint_y, hint_w, 20.0, pal.brass)
			ui_text_centered(r, sw * 0.5, hint_y + 4.0, 1.02, pal.ink, hint_txt)
		}
	} else {
		// Compact single-guest header (zero empty seat clutter!)
		badge_y: f32 = 16.0
		if g.seated_customer >= 0 && g.seated_customer < len(g.customers) && len(g.teas) > 0 {
			c := g.customers[g.seated_customer]
			req_idx := clamp(c.requested_tea, 0, len(g.teas) - 1)
			pref := g.teas[req_idx]
			guest_name := customer_display_name(g, c)
			is_named := c.companion_idx >= 0 && c.companion_idx < len(g.companions_def)

			status := ""
			s_col := pal.muted
			if (g.brew_phase == .Ready_To_Price || g.steep_number == 2) && g.poured_tea_idx == req_idx {
				status = "Poured +1c"
				s_col = pal.jade
			} else if req_idx < len(m.tea_stock) && m.tea_stock[req_idx] <= 0 {
				status = "Out of Stock"
				s_col = pal.cinnabar
			} else if m.selected_tea == req_idx {
				status = "Match +1c"
				s_col = pal.jade
			}
			sub_txt := (len(status) > 0) ? fmt.tprintf("Craves: %s  |  %s", pref.short_name, status) : fmt.tprintf("Craves: %s", pref.short_name)
			bw := clamp(max(ui_measure(r, 1.32, guest_name), ui_measure(r, 1.14, sub_txt)) + 48.0, 236.0, min(sw - 440.0, 400.0))
			bx := (sw - bw) * 0.5
			ui_handscroll(r, bx, badge_y, bw, 46)
			name_w := min(ui_measure(r, 1.30, guest_name), bw - 34.0)
			name_x := sw * 0.5 - name_w * 0.5
			ui_text_ellipsis(r, name_x, badge_y + 7, 1.30, is_named ? pal.cinnabar : pal.ink, guest_name, bw - 34.0)
			if is_named {
				ui_diamond(r, max(name_x - 8.0, bx + 12.0), badge_y + 14.0, 2.8, pal.jade)
				ui_diamond(r, min(name_x + name_w + 8.0, bx + bw - 12.0), badge_y + 14.0, 2.8, pal.jade)
			}
			sub_w := min(ui_measure(r, 1.12, sub_txt), bw - 28.0)
			ui_text_ellipsis(r, sw * 0.5 - sub_w * 0.5, badge_y + 25, 1.12, s_col, sub_txt, bw - 28.0)
		} else {
			best_d: f32 = 999.0
			approaching := false
			for c in g.customers {
				if !c.active { continue }
				if c.state == .Approaching_Stall { approaching = true }
				d := dist_xz(c.pos, m.stall_pos)
				if d < best_d { best_d = d }
			}
			wait_txt := approaching ? "Traveler approaching stall..." : fmt.tprintf("Nearest traveler: %dm", int(best_d + 0.5))
			bw := max(ui_measure(r, 1.18, wait_txt) + 30.0, 210.0)
			ui_slip(r, (sw - bw) * 0.5, badge_y, bw, 30, approaching ? pal.jade : pal.brass)
			ui_text_centered(r, sw * 0.5, badge_y + 8, 1.18, approaching ? pal.jade : pal.muted, wait_txt)
		}
	}

	// Sleek uncluttered Right-Side Tea Stock Small Scroll (shows stocked + selected + craved teas only!)
	req_tea := -1
	if g.seated_customer >= 0 && g.seated_customer < len(g.customers) {
		req_tea = g.customers[g.seated_customer].requested_tea
	}
	vis_teas: [12]int
	vis_tea_n := 0
	for _, idx in g.teas {
		if idx >= 12 || vis_tea_n >= len(vis_teas) { break }
		stock := (idx < len(m.tea_stock)) ? m.tea_stock[idx] : 0
		if stock > 0 || idx == m.selected_tea || idx == req_tea {
			vis_teas[vis_tea_n] = idx
			vis_tea_n += 1
		}
	}
	if vis_tea_n > 0 && sw >= 820 && g.brew_phase != .Ready_To_Price {
		rp_w: f32 = 236.0
		rp_x := sw - rp_w - 16.0
		rp_y: f32 = 82.0
		rp_h := f32(vis_tea_n) * 21.0 + 42.0
		ui_small_scroll(r, rp_x, rp_y, rp_w, rp_h)
		ui_text(r, rp_x + 14, rp_y + 11, 1.14, pal.brass, "TEA LEAF [1-9 / [ ]]")
		ui_brush(r, rp_x + 12, rp_y + 28, rp_w - 24, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.45})

		row_y := rp_y + 35.0
		for vi in 0 ..< vis_tea_n {
			idx := vis_teas[vi]
			t := g.teas[idx]
			stock := (idx < len(m.tea_stock)) ? m.tea_stock[idx] : 0
			is_sel := idx == m.selected_tea
			is_craved := idx == req_tea
			is_daily := idx == g.daily_craving_tea
			is_rain_bonus := g.weather == .Rainy && (t.id == "red" || t.id == "liu_bao")

			if is_sel {
				ui_wash(r, rp_x + 10, row_y - 2, rp_w - 20, 19, {pal.amber.r, pal.amber.g, pal.amber.b, 0.24})
			} else if is_craved {
				ui_wash(r, rp_x + 10, row_y - 2, rp_w - 20, 19, {pal.jade.r, pal.jade.g, pal.jade.b, 0.20})
			} else if is_rain_bonus {
				ui_wash(r, rp_x + 10, row_y - 2, rp_w - 20, 19, {pal.indigo.r, pal.indigo.g, pal.indigo.b, 0.20})
			}

			// Framed tea liquor swatch
			ui_rect(r, rp_x + 14, row_y + 1, 9, 11, pal.muted)
			ui_rect(r, rp_x + 15, row_y + 2, 7, 9, {t.liquor_rgb[0], t.liquor_rgb[1], t.liquor_rgb[2], 1.0})

			col := (stock <= 0) ? pal.cinnabar : (is_sel ? pal.amber : (is_craved ? pal.jade : pal.ink))
			crave_mark := is_craved ? "*" : ""
			label := (idx < 9) ? fmt.tprintf("%d. %s%s (%d)", idx + 1, crave_mark, t.short_name, stock) : fmt.tprintf("-. %s%s (%d)", crave_mark, t.short_name, stock)

			tag := ""
			tag_col := pal.amber
			if is_rain_bonus && is_daily {
				tag = "+62.5%"
				tag_col = pal.indigo
			} else if is_rain_bonus {
				tag = "+30%"
				tag_col = pal.indigo
			} else if is_daily {
				tag = "+25%"
				tag_col = pal.amber
			}
			tag_w := (len(tag) > 0) ? (ui_measure(r, 1.00, tag) + 8.0) : 0.0
			ui_text_ellipsis(r, rp_x + 28, row_y + 1, 1.16, col, label, rp_w - 40.0 - tag_w)
			if len(tag) > 0 {
				ui_text(r, rp_x + rp_w - 12.0 - ui_measure(r, 1.00, tag), row_y + 2, 1.00, tag_col, tag)
			}
			row_y += 21.0
		}
	}

	// --- READY TO PRICE: Silk-Mounted Analects Choice Scroll (or Bespoke Act I Story Pour!) ---
	if g.brew_phase == .Ready_To_Price && g.seated_customer >= 0 {
		if g.is_story_pour {
			// Reverent, unhurried single-choice scroll: commerce fades away when remembering Little Crane
			card_w := min(clamp(sw - 376.0, 440.0, 560.0), sw - 32.0)
			card_h: f32 = 148.0
			card_x := clamp((sw - card_w) * 0.5, 16.0, max(16.0, sw - card_w - 16.0))
			card_y := sh - card_h - 24.0
			ui_small_scroll(r, card_x, card_y, card_w, card_h)
			ui_seal(r, card_x + 16, card_y + 12, 24, '茶')
			ui_text(r, card_x + 48, card_y + 14, 1.44, pal.cinnabar, "A CUP FOR LITTLE CRANE")
			ui_brush(r, card_x + 16, card_y + 42, card_w - 32, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.58})

			story_quote := "\"Never mind the wen tonight, Brother Gu. Sit a breath beside Xiao-He's cup and let the leaf open slow.\""
			ui_text_wrapped(r, card_x + 22, card_y + 50, 1.18, pal.ink, story_quote, card_w - 44.0)

			btn_x := card_x + 22.0
			btn_y := card_y + card_h - 42.0
			btn_w := card_w - 44.0
			btn_h: f32 = 30.0
			ui_card(r, btn_x, btn_y, btn_w, btn_h, pal.jade, 1.55)
			ui_text_centered(r, btn_x + btn_w * 0.5, btn_y + 7, 1.24, pal.jade, "[1 / CLICK] Share Quietly Beside Old Gao")
			ui_register_click(g, btn_x, btn_y, btn_w, btn_h, .Key_Press, int(sdl.Scancode._1))
			return card_y - 10.0
		}

		// Show Kettle & Water Jug Handscroll beside the pricing scroll so players can judge water before choosing [Q] 2nd Steep!
		build_kettle_water_panel(r, g, sh, pal)

		card_w := min(clamp(sw - 376.0, 460.0, 620.0), sw - 32.0)
		card_x := (sw - card_w) * 0.5
		if card_x < 344.0 && sw >= 860.0 {
			card_x = min(344.0, sw - card_w - 16.0)
		}
		card_x = clamp(card_x, 16.0, max(16.0, sw - card_w - 16.0))

		hdr_scale: f32 = 1.22
		quote_scale: f32 = 1.12
		quote_adv := ui_text_px_size(quote_scale) * 1.18

		fair_pay := compute_cup_payout(g, g.poured_tea_idx, g.seated_customer)
		flatter_pay := compute_cup_payout(g, g.poured_tea_idx, g.seated_customer, true)
		lines := [3]string{
			"An honest cup needs no gilt saucer.",
			"Rare leaves shine brightest in noble hands.",
			"Keep your cash; the road owes us a story.",
		}
		for s in 0 ..< 3 {
			mi := g.active_maxims[s]
			if mi >= 0 && mi < len(g.maxims) && len(g.maxims[mi].line) > 0 {
				lines[s] = g.maxims[mi].line
			}
		}

		sweet_second := g.offered_second_steep && !g.second_steep_bitter
		vista_second_steep := at_overlook && sweet_second
		overlook_yi := (vista_second_steep ? 1 : 0) + (poetic_hour ? 1 : 0)
		second_yi := sweet_second ? ((g.brew_quality >= 0.85) ? 3 : 1) : 0
		cake_yi := g.cake_paired_this_cup ? (sweet_second ? 2 : 1) : 0
		extra_yi := second_yi + cake_yi
		fair_yi := 1 + extra_yi + overlook_yi
		free_yi := 3 + extra_yi + overlook_yi

		// Include exact maxim class-resonance bonuses matching world.odin complete_service
		if g.seated_customer >= 0 && g.seated_customer < len(g.customers) {
			cust := g.customers[g.seated_customer]
			for s in 0 ..< 3 {
				mi := g.active_maxims[s]
				if mi >= 0 && mi < len(g.maxims) {
					mx := g.maxims[mi]
					if mx.favored_class != "any" && maxim_matches_customer(g, mx.favored_class, cust) {
						switch s {
						case 0: fair_yi += 1
						case 1: flatter_pay += 1
						case 2: free_yi += 1
						}
					}
				}
			}
		}

		scenic_tag := ""
		if vista_second_steep && poetic_hour {
			scenic_tag = " | Vista+Poetic"
		} else if vista_second_steep {
			scenic_tag = " | +1c Vista"
		} else if poetic_hour {
			scenic_tag = " | +1c Poetic"
		}

		fair_hdr: string
		if sweet_second {
			fair_hdr = fmt.tprintf("[1] Honest Cup  (+%dc, +1 Li, +%d Yi, Rumor%s)", fair_pay, fair_yi, scenic_tag)
		} else {
			fair_hdr = fmt.tprintf("[1] Honest Cup  (+%dc, +1 Li, +%d Yi%s)", fair_pay, fair_yi, scenic_tag)
		}
		hdrs := [3]string{
			fair_hdr,
			fmt.tprintf("[2] Sweet Talk  (+%dc, +2 Li, -1 Yi)", flatter_pay),
			fmt.tprintf("[3] Free Cup  (+%d Yi, Rumor)", free_yi),
		}
		q_texts := [3]string{
			fmt.tprintf("\"%s\"", lines[0]),
			fmt.tprintf("\"%s\"", lines[1]),
			fmt.tprintf("\"%s\"", lines[2]),
		}
		row_accents := [3]Vec4{pal.jade, pal.amber, pal.cinnabar}

		can_second := g.second_steep_available && !g.offered_second_steep && g.steep_number == 1 && m.water_cups > 0
		show_cake_btn := !g.cake_paired_this_cup && m.cake_stock > 0
		show_bonus_strip := can_second || g.offered_second_steep || show_cake_btn || g.cake_paired_this_cup

		row_hs: [3]f32
		total_rows_h: f32 = 0.0
		for s in 0 ..< 3 {
			ql := max(count_wrapped_lines(r, q_texts[s], quote_scale, card_w - 52.0), 1)
			row_hs[s] = 22.0 + f32(ql) * quote_adv + 8.0
			total_rows_h += row_hs[s] + 6.0
		}

		bonus_h: f32 = show_bonus_strip ? 32.0 : 0.0
		card_h := 48.0 + bonus_h + total_rows_h + 12.0
		bottom_pad: f32 = (card_x < 344.0) ? 186.0 : 28.0
		card_y := max(sh - bottom_pad - card_h, 74.0)

		ui_small_scroll(r, card_x, card_y, card_w, card_h)

		// Header: carved tea seal + heading + poured steep stamp
		ui_seal(r, card_x + 16, card_y + 11, 22, '茶')
		ui_text(r, card_x + 44, card_y + 13, 1.38, pal.ink, "HOW SHALL YOU SERVE?")
		tea_tag := g.offered_second_steep ? (g.second_steep_bitter ? "2ND STEEP (BITTER)" : "2ND STEEP (SWEET)") : "FIRST STEEP"
		if g.poured_tea_idx >= 0 && g.poured_tea_idx < len(g.teas) {
			tea_tag = fmt.tprintf("%s  |  %s", g.teas[g.poured_tea_idx].short_name, tea_tag)
		}
		ui_text(r, card_x + card_w - 16.0 - ui_measure(r, 1.10, tea_tag), card_y + 15, 1.10, g.second_steep_bitter ? pal.cinnabar : pal.muted, tea_tag)
		ui_brush(r, card_x + 16, card_y + 38, card_w - 32, 2, {pal.ink.r, pal.ink.g, pal.ink.b, 0.65})

		cur_y := card_y + 46.0

		// Highlighted Optional Bonus Strip ([Q] Push-Your-Luck 2nd Steep & [R] Tea Cake ONLY when stock > 0)
		if show_bonus_strip {
			right_used: f32 = 0.0
			if g.cake_paired_this_cup || show_cake_btn {
				cake_txt := g.cake_paired_this_cup ? (sweet_second ? "Master's Cake (+5c, +2 Yi)" : "Tea Cake Paired (+3c, +1 Yi)") : (sweet_second ? fmt.tprintf("[R] Cake (+5c Master's | %d)", m.cake_stock) : fmt.tprintf("[R] Tea Cake (+3c | %d)", m.cake_stock))
				c_col := g.cake_paired_this_cup ? pal.jade : pal.amber
				pw_c := ui_measure(r, 1.04, cake_txt) + 18.0
				cx_btn := card_x + card_w - 16.0 - pw_c
				ui_card(r, cx_btn, cur_y, pw_c, 23, c_col, g.cake_paired_this_cup ? 1.6 : 1.0)
				ui_text(r, cx_btn + 9, cur_y + 5, 1.04, c_col, cake_txt)
				if show_cake_btn {
					ui_register_click(g, cx_btn, cur_y, pw_c, 23, .Key_Press, int(sdl.Scancode.R))
				}
				right_used = pw_c + 10.0
			}

			max_left_w := max(card_w - 32.0 - right_used, 170.0)
			if can_second {
				pulse := (g.first_brew_spot > 0.01) ? (0.5 + 0.5 * math.sin(g.elapsed_time * 5.2)) : 0.0
				v_txt := at_overlook ? "[Q] 2ND STEEP (Tight Gold: +3c Vista, +4 Yi, 1 Water)" : "[Q] 2ND STEEP (Tight Gold: +2c, +3 Yi, 1 Water)"
				pw_s := min(ui_measure(r, 1.04, v_txt) + 20.0, max_left_w)
				v_col := lerp_vec4(pal.cinnabar, pal.amber, pulse * 0.45)
				ui_card(r, card_x + 16, cur_y, pw_s, 23, v_col, 1.1 + 1.4 * pulse)
				if pulse > 0.05 {
					ui_wash(r, card_x + 18, cur_y + 2, pw_s - 4, 19, {v_col.r, v_col.g, v_col.b, 0.14 * pulse})
				}
				ui_text_ellipsis(r, card_x + 25, cur_y + 5, 1.04, v_col, v_txt, pw_s - 16.0)
				ui_register_click(g, card_x + 16, cur_y, pw_s, 23, .Key_Press, int(sdl.Scancode.Q))
			} else if g.second_steep_bitter {
				v_txt := "2nd Steep Bitter (Over-Steeped -- No Bonus)"
				pw_s := min(ui_measure(r, 1.04, v_txt) + 18.0, max_left_w)
				ui_card(r, card_x + 16, cur_y, pw_s, 23, pal.cinnabar, 1.4)
				ui_text_ellipsis(r, card_x + 24, cur_y + 5, 1.04, pal.cinnabar, v_txt, pw_s - 14.0)
			} else if g.offered_second_steep {
				v_txt := at_overlook ? "2nd Steep Sweet! (+3c Vista, +4 Yi, Rumor)" : "2nd Steep Sweet! (+2c, +3 Yi, Rumor)"
				pw_s := min(ui_measure(r, 1.04, v_txt) + 18.0, max_left_w)
				ui_card(r, card_x + 16, cur_y, pw_s, 23, pal.jade, 1.4)
				ui_text_ellipsis(r, card_x + 24, cur_y + 5, 1.04, pal.jade, v_txt, pw_s - 14.0)
			}
			cur_y += 32.0
		}

		// Three Analects Choice Rows drawn on ui_card (clickable with mouse OR [1]/[2]/[3])
		choice_keys := [3]sdl.Scancode{._1, ._2, ._3}
		for s in 0 ..< 3 {
			acc := row_accents[s]
			ui_card(r, card_x + 16, cur_y, card_w - 32, row_hs[s], acc, 0.95)
			ui_text_ellipsis(r, card_x + 26, cur_y + 5, hdr_scale, acc, hdrs[s], card_w - 52.0)
			ui_text_wrapped(r, card_x + 26, cur_y + 22, quote_scale, pal.ink, q_texts[s], card_w - 52.0)
			ui_register_click(g, card_x + 16, cur_y, card_w - 32, row_hs[s], .Key_Press, int(choice_keys[s]))
			cur_y += row_hs[s] + 6.0
		}
		return card_y - 10.0
	}

	// --- IDLE / POURING: Kettle Temperature & Water Handscroll + Clean Pour Bar ---
	build_kettle_water_panel(r, g, sh, pal)

	liq_idx := (g.steep_number >= 2) ? g.poured_tea_idx : m.selected_tea
	liq := [3]f32{0.78, 0.46, 0.14}
	tea_title := "Tea"
	if liq_idx >= 0 && liq_idx < len(g.teas) {
		liq = g.teas[liq_idx].liquor_rgb
		tea_title = g.teas[liq_idx].short_name
	}
	is_second := g.steep_number >= 2 && !g.is_story_pour
	gold_lo: f32 = g.is_story_pour ? 0.58 : (is_second ? 0.78 : 0.72)
	gold_hi: f32 = g.is_story_pour ? 1.20 : (is_second ? 1.02 : 1.08)
	in_gold := g.brew_progress >= gold_lo && g.brew_progress <= gold_hi
	in_bitter := is_second && g.brew_progress > gold_hi

	gw := min(max(sw - 384.0, 328.0), 430.0)
	gh: f32 = 64.0
	gx := (sw - gw) * 0.5
	if gx < 344.0 && sw >= 760.0 {
		gx = min(344.0, sw - gw - 16.0)
	}
	gx = clamp(gx, 16.0, max(16.0, sw - gw - 16.0))
	gy := sh - gh - 18.0
	if gx < 344.0 {
		gy = sh - 186.0 - gh
	}

	ui_handscroll(r, gx, gy, gw, gh)

	// Top row: Active tea name + FIRST STEEP / SECOND STEEP / STORY POUR cinnabar chop card
	stamp_txt := g.is_story_pour ? "FOR LITTLE CRANE" : (is_second ? "2ND STEEP (PUSH LUCK)" : "FIRST STEEP")
	stamp_w := ui_measure(r, 1.00, stamp_txt) + 16.0
	stamp_x := gx + gw - 16.0 - stamp_w
	ui_card(r, stamp_x, gy + 7, stamp_w, 18, pal.cinnabar, 1.45)
	ui_text(r, stamp_x + 8, gy + 10, 1.00, pal.cinnabar, stamp_txt)

	ui_text_ellipsis(r, gx + 16, gy + 8, 1.28, pal.ink, tea_title, stamp_x - (gx + 24.0))

	// Middle track: Ink wash track, golden sweet-spot wash & bitter danger zone on Steep 2
	track_x := gx + 16.0
	track_y := gy + 30.0
	track_w := gw - 32.0
	track_h: f32 = 13.0

	ui_wash(r, track_x, track_y, track_w, track_h, {pal.ink.r, pal.ink.g, pal.ink.b, 0.16})

	gx0 := track_x + track_w * (gold_lo / 1.32)
	gx1 := track_x + track_w * (gold_hi / 1.32)
	gold_col := in_gold ? Vec4{0.90, 0.64, 0.12, 0.94} : Vec4{0.82, 0.56, 0.14, 0.58}
	ui_wash(r, gx0, track_y - 1.0, gx1 - gx0, track_h + 2.0, gold_col)
	bitter_alpha: f32 = is_second ? (in_bitter ? 0.72 : 0.44) : 0.24
	ui_wash(r, gx1, track_y + 1.0, (track_x + track_w) - gx1, track_h - 2.0, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, bitter_alpha})
	if is_second {
		b_lbl := "BITTER"
		bw_t := ui_measure(r, 0.84, b_lbl)
		ui_text(r, gx1 + max(((track_x + track_w) - gx1 - bw_t) * 0.5, 2.0), track_y + 2.0, 0.84, {0.96, 0.92, 0.84, 0.92}, b_lbl)
	}

	fill_frac := clamp(g.brew_progress / 1.32, 0.0, 1.0)
	if fill_frac > 0.005 {
		bar_col := in_bitter ? Vec4{0.58, 0.14, 0.10, 0.96} : Vec4{liq[0] * 0.80, liq[1] * 0.70, liq[2] * 0.52, 0.96}
		ui_wash(r, track_x, track_y + 2.0, track_w * fill_frac, track_h - 4.0, bar_col)
	}

	// Crisp ink boundary ticks & live needle
	ui_rect(r, gx0, track_y - 2.0, 1.5, track_h + 4.0, pal.ink)
	ui_rect(r, gx1, track_y - 2.0, 1.5, track_h + 4.0, pal.ink)
	if g.brew_progress > 0.005 {
		nx := track_x + track_w * fill_frac
		ui_rect(r, nx - 1.0, track_y - 3.0, 2.5, track_h + 6.0, pal.ink)
		ui_diamond(r, nx, track_y - 3.0, 3.0, in_gold ? pal.cinnabar : pal.ink)
	}

	// Bottom 1-line cue (100% identical hold-and-release mechanic for First Steep & Second Steep!)
	cue_txt := g.is_story_pour ? "HOLD [SPACE / CLICK] -- POUR SLOW & UNHURRIED" : (is_second ? "HOLD [SPACE / CLICK] -- RELEASE IN TIGHT GOLD (AVOID BITTER!)" : "HOLD [SPACE / CLICK] -- RELEASE IN GOLD")
	cue_col := in_bitter ? pal.cinnabar : (in_gold ? pal.cinnabar : pal.muted)
	if g.seated_customer < 0 || g.seated_customer >= len(g.customers) || g.customers[g.seated_customer].state != .Seated {
		cue_txt = "WAITING FOR TRAVELER  |  [E] STAND UP"
		cue_col = pal.muted
	} else if m.water_cups <= 0 {
		cue_txt = "WATER EMPTY -- [E] REFILL AT SPRING"
		cue_col = pal.cinnabar
	} else if g.steep_number == 1 && liq_idx >= 0 && liq_idx < len(m.tea_stock) && m.tea_stock[liq_idx] <= 0 {
		cue_txt = "OUT OF LEAF -- [1-9] SWITCH TEA"
		cue_col = pal.cinnabar
	}
	ui_text_centered(r, gx + gw * 0.5, gy + 47.0, 0.96, cue_col, cue_txt)

	// Quiet clickable [E] Stand paper slip at bottom-right when idle
	if g.brew_phase == .Idle {
		st_txt := "[E] Stand"
		st_w := ui_measure(r, 1.12, st_txt) + 22.0
		st_x := sw - st_w - 16.0
		st_y := sh - 44.0
		ui_slip(r, st_x, st_y, st_w, 28.0, pal.brass)
		ui_text(r, st_x + 11, st_y + 7, 1.12, pal.ink, st_txt)
		ui_register_click(g, st_x, st_y, st_w, 28.0, .Key_Press, int(sdl.Scancode.E))
	}

	return gy
}

@(private)
build_kettle_water_panel :: proc(r: ^Renderer, g: ^Game_State, sh: f32, pal: HUD_Palette) {
	m := &g.merchant
	x: f32 = 16.0
	w: f32 = 314.0
	h: f32 = 80.0
	y := sh - 74.0 - 16.0 - 8.0 - h // Sits neatly 8px above the Merchant Ledger!

	ui_handscroll(r, x, y, w, h)

	// Determine active tea's ideal water temperature
	t_idx := (g.brew_phase == .Ready_To_Price || g.steep_number >= 2) ? g.poured_tea_idx : m.selected_tea
	ideal_c: f32 = 90.0
	if t_idx >= 0 && t_idx < len(g.teas) {
		ideal_c = tea_ideal_temp_c(g.teas[t_idx].id)
	}
	temp_c := g.water_temp_c
	temp_i := int(math.round(temp_c))
	ideal_i := int(math.round(ideal_c))
	in_ideal := abs(temp_c - ideal_c) <= 7.0

	state_lbl := "WARM"
	if temp_c >= 93.0 {
		state_lbl = "BOIL"
	} else if temp_c >= 84.0 {
		state_lbl = "SIMMER"
	}
	t_col := in_ideal ? pal.jade : ((temp_c >= 92.0) ? pal.cinnabar : pal.amber)

	// Row 1: Kettle Temperature Readout + Ideal Temp + [F] Fan cue (clickable to fan!)
	ui_text_ellipsis(r, x + 14, y + 8, 1.16, t_col, fmt.tprintf("KETTLE %dC (%s)", temp_i, state_lbl), 160.0)
	fan_str := fmt.tprintf("Ideal ~%dC  [F] Fan", ideal_i)
	fw := ui_measure(r, 0.96, fan_str)
	ui_text(r, x + w - 14.0 - fw, y + 10, 0.96, pal.muted, fan_str)
	ui_register_click(g, x + 8, y + 4, w - 16, 36, .Key_Press, int(sdl.Scancode.F))

	// Thermometer bar (72..100 C) with jade ideal band and ember needle
	tx := x + 14.0
	ty := y + 27.0
	tw := w - 28.0
	th: f32 = 10.0
	T_MIN :: f32(72.0)
	T_MAX :: f32(100.0)
	ui_wash(r, tx, ty, tw, th, {pal.ink.r, pal.ink.g, pal.ink.b, 0.14})

	id_lo := clamp((ideal_c - 7.0 - T_MIN) / (T_MAX - T_MIN), 0.0, 1.0)
	id_hi := clamp((ideal_c + 7.0 - T_MIN) / (T_MAX - T_MIN), 0.0, 1.0)
	ui_wash(r, tx + tw * id_lo, ty - 1.0, tw * (id_hi - id_lo), th + 2.0, {pal.jade.r, pal.jade.g, pal.jade.b, in_ideal ? 0.56 : 0.32})

	t_frac := clamp((temp_c - T_MIN) / (T_MAX - T_MIN), 0.0, 1.0)
	ember_col := lerp_vec4(pal.amber, pal.cinnabar, smoothstep(0.45, 0.95, t_frac))
	ui_wash(r, tx, ty + 2.0, tw * t_frac, th - 4.0, {ember_col.r, ember_col.g, ember_col.b, 0.90})
	nx := tx + tw * t_frac
	ui_rect(r, nx - 1.0, ty - 2.0, 2.5, th + 4.0, pal.ink)

	ui_brush(r, x + 14, y + 43, w - 28, 1.5, {pal.brass.r, pal.brass.g, pal.brass.b, 0.42})

	// Row 2: Explicit Water Jug Cup Capacity (~cups)
	cap_w := max(m.max_water_cups, 1)
	cur_w := clamp(m.water_cups, 0, cap_w)
	w_col := (cur_w > 0) ? pal.jade : pal.cinnabar
	ui_text(r, x + 14, y + 48, 1.04, w_col, fmt.tprintf("WATER JUG: %d/%d", cur_w, cap_w))
	cups_hint := (cur_w == 0) ? "REFILL AT SPRING!" : ((cur_w == 1) ? "~1 cup left" : fmt.tprintf("~%d cups left", cur_w))
	chw := ui_measure(r, 0.98, cups_hint)
	ui_text(r, x + w - 14.0 - chw, y + 49, 0.98, (cur_w <= 1) ? pal.cinnabar : pal.muted, cups_hint)

	// Crisp individual jade cup-cells across the full width
	bx := x + 14.0
	by := y + 63.0
	bw := w - 28.0
	bh: f32 = 9.0
	gap_px: f32 = (cap_w > 8) ? 2.5 : 4.0
	cell_w := max((bw - f32(cap_w - 1) * gap_px) / f32(cap_w), 6.0)
	for i in 0 ..< cap_w {
		cx := bx + f32(i) * (cell_w + gap_px)
		if cx + cell_w > bx + bw + 1.0 {
			break
		}
		if i < cur_w {
			ui_wash(r, cx, by, cell_w, bh, {pal.jade.r, pal.jade.g, pal.jade.b, 0.88})
			ui_rect(r, cx, by, cell_w, 1.5, {0.84, 0.96, 0.90, 0.55})
		} else {
			ui_wash(r, cx, by, cell_w, bh, {pal.ink.r, pal.ink.g, pal.ink.b, 0.14})
		}
		ui_rect(r, cx, by + bh - 1.0, cell_w, 1.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.34})
	}
}

@(private)
build_tax_confrontation_modal :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.34})

	mw := min(sw - 72.0, 700.0)
	base_mh: f32 = g.rumor_insight ? 520.0 : 444.0
	mh := min(base_mh, sh - 48.0)
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5, 30.0)
	compact := mh < base_mh - 8.0 || !r.font_sys.using_ttf
	ui_hanging_scroll(r, mx, my, mw, mh)

	// Crimson official seal stamp beside header
	ui_seal(r, mx + 20, my + 16, 32, '官')
	ui_text_ellipsis(r, mx + 60, my + 18, compact ? 1.72 : 1.88, pal.cinnabar, "CLERK LIN CHENG -- QING TEA-TAX PATROL", mw - 86.0)
	ui_text_ellipsis(r, mx + 60, my + 45, compact ? 1.20 : 1.28, pal.brass, "UNLICENSED STALL IN QINGXI VILLAGE SQUARE", mw - 86.0)
	ui_brush(r, mx + 24, my + 68, mw - 48, 3, pal.ink)

	flavour := "Nervous young county clerk Lin Cheng pulls his oversized cap straight, fingers trembling on his brass tally book as he demands village-square stall levies. Qingxi cobblestones fall under the Qing tea monopoly unless you hold a magistrate's seal, move outside the gates, or settle his tally today."
	flav_scale: f32 = compact ? 1.18 : 1.32
	flav_y := my + (compact ? 76.0 : 82.0)
	ui_text_wrapped(r, mx + 28, flav_y, flav_scale, pal.ink, flavour, mw - 56.0)
	flav_lines := max(count_wrapped_lines(r, flavour, flav_scale, mw - 56.0), 1)
	flav_h := f32(flav_lines) * (ui_text_px_size(flav_scale) * 1.18)

	m := &g.merchant
	can_yi := m.yi >= 6
	can_bribe := m.copper >= TAX_BRIBE_COST

	n_opts: f32 = g.rumor_insight ? 4.0 : 3.0
	gap: f32 = compact ? 7.0 : 11.0
	cy := flav_y + flav_h + (compact ? 8.0 : 12.0)
	avail_h := (my + mh - (compact ? 32.0 : 38.0)) - cy
	ch := clamp((avail_h - (n_opts - 1.0) * gap) / n_opts, 48.0, compact ? 58.0 : 66.0)
	lbl_y: f32 = (ch < 56.0) ? 6.0 : (compact ? 8.0 : 11.0)
	desc_y: f32 = (ch < 56.0) ? 25.0 : (compact ? 28.0 : 30.0)
	lbl_scale: f32 = compact ? 1.32 : 1.42
	desc_scale: f32 = compact ? 1.14 : 1.24
	card_tw := mw - 88.0

	// Choice 1: Pack up & move
	escape_desc := "Safe, free -- road travelers outside Qingxi gates welcome humble peddlers."
	if g.brew_phase == .Pouring {
		if g.steep_number == 1 {
			escape_desc = "Spills 1 water and 1 tea -- road travelers outside Qingxi gates welcome humble peddlers."
		} else {
			escape_desc = "Spills 1 water -- road travelers outside Qingxi gates welcome humble peddlers."
		}
	}
	ui_card(r, mx + 28, cy, mw - 56, ch, pal.ink, 0.6)
	ui_text_ellipsis(r, mx + 42, cy + lbl_y, lbl_scale, pal.ink, "[1] PACK UP & MOVE TO MOUNTAIN ROAD", card_tw)
	ui_text_wrapped(r, mx + 42, cy + desc_y, desc_scale, pal.muted, escape_desc, card_tw)
	ui_register_click(g, mx + 28, cy, mw - 56, ch, .Key_Press, int(sdl.Scancode._1))
	cy += ch + gap

	// Choice 2: Quote the Analects
	yi_col := can_yi ? pal.jade : pal.muted
	ui_card(r, mx + 28, cy, mw - 56, ch, yi_col, can_yi ? 1.0 : 0.4)
	ui_text_ellipsis(r, mx + 42, cy + lbl_y, lbl_scale, yi_col, fmt.tprintf("[2] QUOTE THE ANALECTS (Requires 6+ Yi | You have %d)", m.yi), card_tw)
	ui_text_wrapped(r, mx + 42, cy + desc_y, desc_scale, can_yi ? pal.ink : pal.muted, "Steadies Lin Cheng's conscience, +2 Yi, and exempt in the village square today.", card_tw)
	ui_register_click(g, mx + 28, cy, mw - 56, ch, .Key_Press, int(sdl.Scancode._2))
	cy += ch + gap

	// Choice 3: Slip fee
	br_col := can_bribe ? pal.amber : pal.cinnabar
	ui_card(r, mx + 28, cy, mw - 56, ch, br_col, can_bribe ? 1.0 : 0.4)
	ui_text_ellipsis(r, mx + 42, cy + lbl_y, lbl_scale, br_col, fmt.tprintf("[3] SLIP %d COPPER FEE (Have %dc)", TAX_BRIBE_COST, m.copper), card_tw)
	ui_text_wrapped(r, mx + 42, cy + desc_y, desc_scale, can_bribe ? pal.ink : pal.muted, "+2 Li, -2 Yi -- Lin Cheng pockets the copper with downcast eyes and walks on today.", card_tw)
	ui_register_click(g, mx + 28, cy, mw - 56, ch, .Key_Press, int(sdl.Scancode._3))

	if g.rumor_insight {
		cy += ch + gap
		ui_card(r, mx + 28, cy, mw - 56, ch, pal.jade, 1.8)
		ui_text_ellipsis(r, mx + 42, cy + lbl_y, lbl_scale, pal.jade, "[4] RUMOR INSIGHT -- FREE PASS TODAY", card_tw)
		ui_text_wrapped(r, mx + 42, cy + desc_y, compact ? 1.10 : 1.20, pal.ink,
			"Speak quietly of the road whispers about clerk Lin -- trade freely today (0c, no Yi loss).",
			card_tw)
		ui_register_click(g, mx + 28, cy, mw - 56, ch, .Key_Press, int(sdl.Scancode._4))
	}

	footer := g.rumor_insight ? "[1] - [4] ANSWER CLERK LIN CHENG" : "[1] - [3] ANSWER CLERK LIN CHENG"
	if g.dialogue_lock_timer > 0.0 {
		footer = "..."
	}
	ui_text_centered(r, sw * 0.5, my + mh - (compact ? 24.0 : 28.0), compact ? 1.18 : 1.26, pal.cinnabar, footer)
}

@(private)
build_pause_menu_modal :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.34})

	mw := min(sw - 64.0, 824.0)
	mh: f32 = 424.0
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5 - 4.0, 34.0)
	ui_hanging_scroll(r, mx, my, mw, mh)

	ui_seal(r, mx + mw - 58, my + 16, 32, '歇')
	ui_text(r, mx + 26, my + 20, 1.90, pal.brass, "SECOND STEEP - PAUSE & CONTROLS")
	ui_brush(r, mx + 24, my + 54, mw - 48, 3, pal.ink)

	style_name := "Living Shan-Shui"
	switch g.shader_style {
	case .Shan_Shui: style_name = "Living Shan-Shui"
	case .Sumi_E:    style_name = "Sumi-e Ink Wash"
	case .Woodblock: style_name = "Qing Woodblock"
	}

	labels := [8]string{
		"Resume Journey",
		"Art Style",
		"Audio Volume",
		"Mouse Sensitivity",
		"Fullscreen (F11)",
		"Invert Look Y",
		"Save & Return to Title",
		"Save & Quit",
	}
	values := [8]string{
		"",
		fmt.tprintf("< %s >", style_name),
		fmt.tprintf("< %d%% >", int(math.round(g.settings.audio_volume * 100.0))),
		fmt.tprintf("< %.1fx >", g.settings.mouse_sens),
		g.settings.fullscreen ? "< ON >" : "< OFF >",
		g.settings.invert_y ? "< ON >" : "< OFF >",
		"",
		"",
	}

	// Left Column: Settings & Session Menu
	left_x := mx + 24.0
	left_w := (mw - 72.0) * 0.54
	div_x := left_x + left_w + 12.0
	right_x := div_x + 14.0
	right_w := (mx + mw - 24.0) - right_x

	ry := my + 68.0
	row_h: f32 = 36.0
	for i in 0 ..< 8 {
		active := i == g.pause_cursor
		if active {
			ui_card(r, left_x, ry - 3, left_w, row_h - 4, pal.amber, 1.7)
		}
		ui_register_click(g, left_x, ry - 3, left_w, row_h - 4, .Pause_Activate, i)
		l_col := active ? pal.amber : pal.ink
		prefix := active ? "> " : "  "
		ui_text(r, left_x + 10, ry + 4, 1.34, l_col, fmt.tprintf("%s%s", prefix, labels[i]))
		if len(values[i]) > 0 {
			vw_txt := ui_measure(r, 1.24, values[i])
			v_col := active ? pal.cinnabar : pal.muted
			ui_text(r, left_x + left_w - 8 - vw_txt, ry + 5, 1.24, v_col, values[i])
		}
		ry += row_h
	}

	// Vertical brushed ink divider between menu and controls reference
	ui_brush(r, div_x, my + 64, 2, mh - 118, {pal.brass.r, pal.brass.g, pal.brass.b, 0.58})

	// Right Column: Compact CONTROLS Reference
	ui_diamond(r, right_x + 5, my + 74, 3.6, pal.cinnabar)
	ui_text(r, right_x + 14, my + 65, 1.36, pal.cinnabar, "CONTROLS")
	ui_brush(r, right_x, my + 86, right_w, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.48})

	Ctrl_Row :: struct { key, desc: string }
	ctrl_rows := [13]Ctrl_Row{
		{"WASD / SHIFT",   "Walk / Hurry (Slower w/ Rig)"},
		{"DRAG / Q",       "Orbit Camera"},
		{"E / X",          "Interact, Pitch / Pack Stall"},
		{"SPACE / CLICK",  "Hold to Steep, Release Gold"},
		{"Q (Counter)",    "2nd Steep (Tight Gold, Risk!)"},
		{"R (Counter)",    "Pair Steamed Tea Cake"},
		{"1 / 2 / 3",      "Analects & Dialogue Choices"},
		{"SPACE / CLICK",  "Continue Dialogue Scroll"},
		{"1-9 / [ ]",      "Select Tea Leaf (Idle)"},
		{"F",              "Fan Kettle / Smuggler Track"},
		{"J",              "Travel Journal & Analects"},
		{"R (Road)",       "Make Roadside Camp (Sleep)"},
		{"F1-F3 / F12",    "Art Styles / Screenshot"},
	}

	key_w := min(right_w * 0.44, 134.0)
	cy := my + 95.0
	for row in ctrl_rows {
		ui_text_ellipsis(r, right_x, cy, 1.10, pal.jade, row.key, key_w - 6.0)
		ui_text_ellipsis(r, right_x + key_w, cy, 1.10, pal.ink, row.desc, right_w - key_w)
		cy += 20.5
	}

	ui_brush(r, mx + 24, my + mh - 46, mw - 48, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.62})
	ui_text_centered(r, sw * 0.5, my + mh - 32, 1.22, pal.muted, "[W/S] Select  |  [A/D] Adjust  |  [ENTER] Confirm  |  [ESC] Resume")
}

@(private)
build_secret_scroll_modal :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.32})

	mw := min(sw - 80.0, 680.0)
	mh: f32 = 420.0
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5 - 4.0, 34.0)
	ui_hanging_scroll(r, mx, my, mw, mh)

	if g.active_secret < 0 || g.active_secret >= len(g.secrets) {
		ui_seal(r, mx + 20, my + 18, 32, '秘')
		ui_text_centered(r, sw * 0.5, my + 160, 1.72, pal.ink, "NO SCROLL SELECTED")
		ui_text_centered(r, sw * 0.5, my + mh - 34, 1.38, pal.cinnabar, "[E / SPACE / ESC] CLOSE")
		return
	}

	s := g.secrets[g.active_secret]
	total_sec := count_non_gate_secrets(g)

	ui_seal(r, mx + 20, my + 18, 32, '秘')
	count_str := fmt.tprintf("FOUND %d/%d", g.secrets_found, total_sec)
	count_w := ui_measure(r, 1.32, count_str)
	ui_text_ellipsis(r, mx + 60, my + 20, 1.78, pal.brass, s.title, mw - 96.0 - count_w)
	ui_text_ellipsis(r, mx + 60, my + 47, 1.26, pal.muted, s.location_hint, mw - 96.0 - count_w)
	ui_text(r, mx + mw - 24 - count_w, my + 24, 1.32, pal.cinnabar, count_str)

	ui_brush(r, mx + 24, my + 72, mw - 48, 3, pal.ink)

	ui_text(r, mx + 28, my + 88, 1.24, pal.muted, "INSCRIPTION")
	ui_text_wrapped(r, mx + 28, my + 108, 1.50, pal.ink, s.inscription, mw - 56)

	ui_brush(r, mx + 24, my + 208, mw - 48, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.62})
	ui_text(r, mx + 28, my + 224, 1.24, pal.muted, "MERCHANT'S NOTE")
	ui_text_wrapped(r, mx + 28, my + 244, 1.46, pal.jade, s.merchant_thought, mw - 56)

	// Reward summary strip
	prefix := g.secret_just_found ? "REWARD" : "LEDGER"
	reward_txt := "LEDGER: RECORDED IN TRAVEL JOURNAL"
	if s.reward_copper > 0 && s.reward_yi > 0 {
		reward_txt = fmt.tprintf("%s: +%d COPPER, +%d YI", prefix, s.reward_copper, s.reward_yi)
	} else if s.reward_copper > 0 {
		reward_txt = fmt.tprintf("%s: +%d COPPER", prefix, s.reward_copper)
	} else if s.reward_yi > 0 {
		reward_txt = fmt.tprintf("%s: +%d YI", prefix, s.reward_yi)
	} else if len(s.reward_tea_id) > 0 {
		t_idx := find_tea_index_by_id(g, s.reward_tea_id)
		t_name := (t_idx >= 0 && t_idx < len(g.teas)) ? g.teas[t_idx].short_name : s.reward_tea_id
		reward_txt = fmt.tprintf("%s: PACKED %s LEAF", prefix, t_name)
	}
	ui_card(r, mx + 28, my + 326, mw - 56, 36, pal.amber)
	ui_text_centered(r, sw * 0.5, my + 337, 1.38, pal.amber, reward_txt)

	footer := (g.dialogue_lock_timer > 0.0) ? "..." : "[A/D] FLIP SCROLL  |  [E / SPACE / ENTER / ESC] CLOSE"
	ui_text_centered(r, sw * 0.5, my + mh - 30, 1.32, pal.cinnabar, footer)
}

@(private)
format_first_cup_memory :: proc(g: ^Game_State) -> string {
	if g.world_flags["early_wine_ending"] == 1 {
		return "Memory: Xiao-He's chipped cup remained wrapped beside the cold stove."
	}
	if !g.first_cup.recorded {
		return "Memory: You carried an unpoured cup all the way to the pass."
	}
	is_named := false
	arch_name := "traveler"
	if g.first_cup.companion_idx_plus_one > 0 {
		ci := g.first_cup.companion_idx_plus_one - 1
		if ci >= 0 && ci < len(g.companions_def) {
			arch_name = g.companions_def[ci].name
			is_named = true
		}
	} else if g.first_cup.archetype_idx >= 0 && g.first_cup.archetype_idx < len(g.archetypes) {
		arch_name = g.archetypes[g.first_cup.archetype_idx].archetype
	}
	tea_name := "tea"
	if g.first_cup.tea_idx >= 0 && g.first_cup.tea_idx < len(g.teas) {
		tea_name = g.teas[g.first_cup.tea_idx].short_name
	}
	if is_named {
		switch g.first_cup.choice {
		case 0:
			return fmt.tprintf("Memory: Your first cup (%s) went fairly to %s.", tea_name, arch_name)
		case 1:
			return fmt.tprintf("Memory: %s still remembers being overcharged for your first %s.", arch_name, tea_name)
		case 2:
			return fmt.tprintf("Memory: %s still speaks warmly of your first free cup of %s.", arch_name, tea_name)
		}
		return fmt.tprintf("Memory: Your first cup (%s) went fairly to %s.", tea_name, arch_name)
	}
	switch g.first_cup.choice {
	case 0:
		return fmt.tprintf("Memory: Your first cup (%s) went fairly to a %s.", tea_name, arch_name)
	case 1:
		return fmt.tprintf("Memory: A %s still remembers being overcharged for your first %s.", arch_name, tea_name)
	case 2:
		return fmt.tprintf("Memory: A %s still speaks warmly of your first free cup of %s.", arch_name, tea_name)
	}
	return fmt.tprintf("Memory: Your first cup (%s) went fairly to a %s.", tea_name, arch_name)
}

@(private)
build_demo_ending_card :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.38})

	mw := min(sw - 64.0, 780.0)
	mh := min(f32(588.0), sh - 36.0)
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5, 18.0)
	compact := mh < 556.0
	mid_x := sw * 0.5
	ui_hanging_scroll(r, mx, my, mw, mh)

	title := "JOURNEY COMPLETE"
	subtitle := "ACT I DEMO FINALE"
	body := "The mountain road opens northward into the mist."
	closing := "The noble person seeks righteousness before gain."
	if g.active_ending >= 0 && g.active_ending < len(g.endings) {
		e := g.endings[g.active_ending]
		title = e.title
		subtitle = e.subtitle
		body = e.body
		closing = e.analects_closing
	}

	ui_seal(r, mx + 20, my + (compact ? 14.0 : 18.0), 32, '終')
	ui_text_ellipsis(r, mx + 60, my + (compact ? 14.0 : 18.0), compact ? 1.68 : 1.88, pal.brass, title, mw - 180.0)
	ui_text_ellipsis(r, mx + 60, my + (compact ? 36.0 : 44.0), compact ? 1.14 : 1.24, pal.cinnabar, subtitle, mw - 180.0)

	// Shareable Demo Seal stamp on top-right
	stamp := fmt.tprintf("ACT I DEMO | %d/5", count_unlocked_endings(g))
	sw_st := ui_measure(r, 0.94, stamp) + 16.0
	ui_card(r, mx + mw - 24.0 - sw_st, my + (compact ? 18.0 : 22.0), sw_st, 22, pal.cinnabar, 1.4)
	ui_text(r, mx + mw - 16.0 - sw_st, my + (compact ? 22.0 : 26.0), 0.94, pal.cinnabar, stamp)
	ui_brush(r, mx + 24, my + (compact ? 60.0 : 68.0), mw - 48, 3, pal.ink)

	body_y := my + (compact ? 68.0 : 76.0)
	body_scale: f32 = compact ? 1.08 : 1.22
	body_lines := max(count_wrapped_lines(r, body, body_scale, mw - 56.0), 1)
	body_h := f32(body_lines) * (ui_text_px_size(body_scale) * 1.16)
	ui_text_wrapped(r, mx + 28, body_y, body_scale, pal.ink, body, mw - 56.0)

	// Closing Analects quote box
	quote_y := body_y + body_h + (compact ? 6.0 : 9.0)
	q_scale: f32 = compact ? 1.06 : 1.20
	q_lines := max(count_wrapped_lines(r, closing, q_scale, mw - 84.0), 1)
	quote_h := max(compact ? 44.0 : 54.0, 20.0 + f32(q_lines) * (ui_text_px_size(q_scale) * 1.15) + 6.0)
	ui_card(r, mx + 28, quote_y, mw - 56, quote_h, pal.jade)
	ui_text(r, mx + 42, quote_y + 5, compact ? 0.98 : 1.08, pal.muted, "CLOSING ANALECTS")
	ui_text_wrapped(r, mx + 42, quote_y + 19, q_scale, pal.jade, closing, mw - 84)

	// Shareable Act I Journey Ledger (3 clean columns + first-cup memory!)
	m := &g.merchant
	total_sec := count_non_gate_secrets(g)
	act1_met := 0
	act1_keepsakes := 0
	for ci in 0 ..< 3 {
		if g.companions[ci].met             { act1_met += 1 }
		if g.companions[ci].keepsake_gifted { act1_keepsakes += 1 }
	}
	sy := quote_y + quote_h + (compact ? 6.0 : 9.0)
	ledger_h: f32 = compact ? 104.0 : 116.0
	ui_card(r, mx + 28, sy, mw - 56, ledger_h, pal.brass)
	ui_text(r, mx + 42, sy + 7, compact ? 1.16 : 1.26, pal.brass, "ACT I JOURNEY LEDGER  (SECOND STEEP DEMO)")
	ui_brush(r, mx + 42, sy + 24, mw - 84, 1.5, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})

	col_w := (mw - 84.0) / 3.0
	c0 := mx + 42.0
	c1 := c0 + col_w
	c2 := c1 + col_w
	row0 := sy + 31.0
	rstep: f32 = compact ? 19.0 : 22.0
	ss: f32 = compact ? 1.12 : 1.22
	ui_text(r, c0, row0,         ss, pal.ink,   fmt.tprintf("DAYS: %d", g.day_number))
	ui_text(r, c0, row0 + rstep, ss, pal.amber, fmt.tprintf("CUPS BREWED: %d", g.total_cups_brewed))
	ui_text(r, c1, row0,         ss, pal.jade,  fmt.tprintf("YI / LI: %d / %d", m.yi, m.li))
	ui_text(r, c1, row0 + rstep, ss, pal.ink,   fmt.tprintf("SECRETS: %d / %d", g.secrets_found, total_sec))
	ui_text(r, c2, row0,         ss, pal.brass, fmt.tprintf("SOULS MET: %d / 3", act1_met))
	ui_text(r, c2, row0 + rstep, ss, pal.cinnabar, fmt.tprintf("KEEPSAKES: %d / 3", act1_keepsakes))

	mem_txt := format_first_cup_memory(g)
	ui_text_ellipsis(r, mx + 42, row0 + rstep * 2.0 + 4.0, compact ? 1.02 : 1.12, pal.muted, mem_txt, mw - 84.0)

	// Full-Game Act II-V Teaser Ribbon
	tease_y := sy + ledger_h + (compact ? 6.0 : 9.0)
	tease_h: f32 = compact ? 48.0 : 54.0
	ui_card(r, mx + 28, tease_y, mw - 56, tease_h, pal.amber, 1.25)
	ui_text(r, mx + 42, tease_y + 6, compact ? 1.00 : 1.10, pal.cinnabar, "NEXT NORTH OF THE PASS -- COMING IN THE FULL GAME (ACTS II-V)")
	tease_body := "Sail to Red-Cliff River Ferry, Ya'an Lantern Market, Cloud-Ladder Gorge & Snow-Gate Shrine -- meet Little Sparrow, Auntie Mei & Factor Pan."
	ui_text_wrapped(r, mx + 42, tease_y + 21, compact ? 0.98 : 1.08, pal.ink, tease_body, mw - 84.0)

	// Clickable Action Buttons at bottom
	btn_y := my + mh - (compact ? 38.0 : 42.0)
	btn_h: f32 = 28.0
	if g.dialogue_lock_timer > 0.0 {
		ui_text_centered(r, mid_x, btn_y + 6, 1.24, pal.muted, "...")
	} else if g.world_flags["early_wine_ending"] == 1 {
		bw: f32 = 240.0
		bx := mid_x - bw * 0.5
		ui_card(r, bx, btn_y, bw, btn_h, pal.cinnabar, 1.45)
		ui_text_centered(r, mid_x, btn_y + 6, 1.22, pal.cinnabar, "[R / CLICK] Begin Again")
		ui_register_click(g, bx, btn_y, bw, btn_h, .Key_Press, int(sdl.Scancode.R))
	} else {
		gap: f32 = 16.0
		bw := min((mw - 56.0 - gap) * 0.5, 290.0)
		lx := mid_x - bw - gap * 0.5
		rx := mid_x + gap * 0.5
		ui_card(r, lx, btn_y, bw, btn_h, pal.jade, 1.45)
		ui_text_centered(r, lx + bw * 0.5, btn_y + 6, 1.20, pal.jade, "[ENTER] Keep Brewing in Qingxi")
		ui_register_click(g, lx, btn_y, bw, btn_h, .Key_Press, int(sdl.Scancode.RETURN))

		ui_card(r, rx, btn_y, bw, btn_h, pal.cinnabar, 1.20)
		ui_text_centered(r, rx + bw * 0.5, btn_y + 6, 1.20, pal.cinnabar, "[R] New Journey")
		ui_register_click(g, rx, btn_y, bw, btn_h, .Key_Press, int(sdl.Scancode.R))
	}
}

@(private)
is_analects_note_unlocked :: proc(g: ^Game_State, idx: int) -> bool {
	if idx < 0 || idx >= len(g.annotated_analects) {
		return false
	}
	if idx < len(g.analects_notes_unlocked) && g.analects_notes_unlocked[idx] {
		return true
	}
	entry := g.annotated_analects[idx]
	if entry.id == "departure_qionglai" {
		return true
	}
	if len(entry.unlock_tea_id) > 0 {
		for t, ti in g.teas {
			if t.id == entry.unlock_tea_id && ti < len(g.teas_tasted) && g.teas_tasted[ti] {
				return true
			}
		}
	}
	return false
}

@(private)
journal_tea_name_by_id :: proc(g: ^Game_State, id: string) -> string {
	for t in g.teas {
		if t.id == id {
			return t.name
		}
	}
	return id
}

@(private)
analects_locked_hint :: proc(g: ^Game_State, entry: Analects_Margin_Entry) -> string {
	if len(entry.unlock_tea_id) > 0 {
		t_name := journal_tea_name_by_id(g, entry.unlock_tea_id)
		return fmt.tprintf(
			"Xiao-He brushed a quiet margin note beside %s. Steep or acquire %s along the mountain road to open Little Crane's words.",
			entry.analects_ref, t_name,
		)
	}
	switch entry.id {
	case "note_iron_back_gao":
		return "The paper beside this passage smells faintly of roasted brick and rain mist. Share a warm cup with Old Iron-Back Gao along the valley road to recall his song."
	case "note_xu_wenyuan":
		return "An ink-smudged thumbprint lingers on this page corner. Pour clear mountain tea for disgraced scholar Xu Wenyuan near the bridge to open this memory."
	case "note_lin_cheng":
		return "A faint tally mark sits beside Master Kong's words on kindness. Persuade Lin Cheng in Qingxi Square with 6+ Yi [2] or Rumor Insight [4] to unlock this note."
	case "note_snow_gate":
		return "Circled in faded red ink at the back of the book. Discover two valley secrets or approach the Northern Pass to open Little Crane's final mountain promise."
	}
	return "Walk the Tea Horse Road, steep new leaves, and listen to fellow travelers to unlock Xiao-He's margin note."
}

@(private)
companion_warmth_label :: proc(warmth: int) -> string {
	if warmth <= -2 { return "Chilled" }
	if warmth < 0   { return "Guarded" }
	if warmth == 0  { return "Acquainted" }
	if warmth <= 2  { return "Cordial" }
	if warmth <= 5  { return "Warm" }
	if warmth <= 8  { return "Trusted" }
	return "Kindred"
}

@(private)
companion_act1_reflection :: proc(g: ^Game_State, cd: Companion_Def, cm: Companion_Memory) -> string {
	if cm.times_gouged > 0 && cm.warmth < 0 {
		return "Sharp scales chilled our friendship. An unhurried second steep and honest copper may still mend the road between us."
	}
	switch cd.id {
	case "xu_wenyuan":
		if cm.keepsake_gifted {
			return "Young Xu finally brushed an honest letter home to his father over green leaf. His jade-blue calligraphy tassel hangs beside our kettle now."
		}
		if cm.stage >= 1 {
			return "Failed three times in Chengdu, circling Qingxi bridge for six days. He needs fewer lectures and more gentle hot water."
		}
		return "Ink-smudged cuffs and stiff scholar pride, yet his cold fingers warmed fast around an honest bowl of mountain green."
	case "lin_cheng":
		if cm.keepsake_gifted {
			return "Lin Cheng surrendered his Qingxi tax seal for an honest ferry-clerk post north at Red-Cliff. His retired brass weight now measures generous leaves."
		}
		if cm.stage >= 1 || g.lin_cheng_mercy {
			return "Every stray copper he skimmed went to lung-medicine for his younger sister. An old father knows the sound of an empty purse beside a coughing child."
		}
		return "His county cap sits too heavy over his ears and his brass tally trembles around honest porters. Beneath the stiff robe sits a frightened young brother."
	case "gao_tieshan":
		if cm.keepsake_gifted {
			return "Thirty-four winters hauling tea bricks finally settled into Old Iron-Back's knees. His woven bamboo storm lantern now rides on Lao Gu's pole."
		}
		if cm.stage >= 1 {
			return "Old Gao spotted Little Crane's chipped clay cup wrapped on the counter corner and remembered slipping roasted Ya'an leaf into my sleeve."
		}
		return "Ten years I copied letters for his married sister at two copper a sheet -- now my old friend laughs to see these ink-stained hands boiling Liu Bao."
	case "mei_suyun":
		return "Sharp tongue and steady hands above Red-Cliff Ferry -- she binds cracked clay with gold lacquer so broken vessels still hold warmth."
	case "a_que":
		return "Blue dye on his fingers and hunger for every written character -- he wants to trace 'snow' and fold paper cranes beside Little Crane's."
	case "pan_dechang":
		return "Twelve rosewood tables and plum brocade, yet Factor Pan still remembers five-copper shipping lists and unhurried second steeps."
	}
	return "Another familiar face along the Tea Horse Road -- one warm bowl at a time."
}

@(private)
build_journal_modal :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	ui_rect(r, 0, 0, sw, sh, {0.14, 0.10, 0.06, 0.34})

	mw := min(sw - 68.0, 980.0)
	mh := min(sh - 60.0, 624.0)
	mx := (sw - mw) * 0.5
	my := max((sh - mh) * 0.5, 30.0)
	mid_x := sw * 0.5
	compact := mh < 520.0
	pad_x: f32 = compact ? 24.0 : 28.0
	inner_w := mw - pad_x * 2.0
	ui_hanging_scroll(r, mx, my, mw, mh)

	// Header with cinnabar record seal top-right
	seal_sz: f32 = compact ? 28.0 : 32.0
	ui_seal(r, mx + mw - pad_x - seal_sz, my + (compact ? 11.0 : 15.0), seal_sz, '記')
	ui_text_ellipsis(r, mx + pad_x, my + (compact ? 12.0 : 16.0), compact ? 1.66 : 1.90, pal.brass, "LAO GU'S TRAVEL JOURNAL", inner_w - seal_sz - 12.0)
	ui_text_ellipsis(r, mx + pad_x, my + (compact ? 35.0 : 43.0), compact ? 1.08 : 1.18, pal.muted, "Xiao-He's Analects, Souls on the Road, Tea Almanac & Legacy", inner_w - seal_sz - 12.0)
	ui_brush(r, mx + pad_x, my + (compact ? 53.0 : 63.0), inner_w, 3, pal.ink)

	// Compact Merchant Ledger Stats Summary Bar (includes XIAO-HE'S LIST: N/11 TEAS!)
	m := &g.merchant
	stat_y := my + (compact ? 60.0 : 71.0)
	stat_h: f32 = compact ? 37.0 : 42.0
	ui_card(r, mx + pad_x, stat_y, inner_w, stat_h, pal.brass, 0.85)
	energy_pct := int(math.round(clamp(1.0 - m.fatigue, 0.0, 1.0) * 100.0))
	tasted_n := count_teas_tasted(g)
	total_teas := max(len(g.teas), 11)
	s1_scale: f32 = compact ? 1.04 : 1.14
	s2_scale: f32 = compact ? 1.00 : 1.10
	stat_row1 := fmt.tprintf("Day %d  |  Copper: %dc  |  Yi: %d  |  Li: %d  |  Water: %d/%d  |  Energy: %d%%",
		g.day_number, m.copper, m.yi, m.li, m.water_cups, m.max_water_cups, energy_pct)
	list_tag := fmt.tprintf("XIAO-HE'S LIST: %d/%d TEAS", tasted_n, total_teas)
	stat_row2_tail := fmt.tprintf("  |  Cups: %d  |  2nd Steeps: %d  |  Secrets: %d/%d  |  %s",
		g.total_cups_brewed, m.second_steeps_served, g.secrets_found, count_non_gate_secrets(g), stall_tier_label(m.stall_tier))
	ui_text_ellipsis(r, mx + pad_x + 11.0, stat_y + (compact ? 4.0 : 5.0), s1_scale, pal.ink, stat_row1, inner_w - 22.0)
	row2_y := stat_y + (compact ? 20.0 : 22.0)
	list_w_px := ui_measure(r, s2_scale, list_tag)
	ui_text(r, mx + pad_x + 11.0, row2_y, s2_scale, pal.jade, list_tag)
	tail_avail := (inner_w - 22.0) - list_w_px
	if tail_avail > 24.0 {
		ui_text_ellipsis(r, mx + pad_x + 11.0 + list_w_px, row2_y, s2_scale, pal.muted, stat_row2_tail, tail_avail)
	}

	// 4 Silk-Scroll Tab Buttons
	active_tab := clamp(g.journal_tab, 0, 3)
	tab_y := stat_y + stat_h + (compact ? 7.0 : 10.0)
	tab_h: f32 = compact ? 27.0 : 32.0
	tab_gap: f32 = 6.0
	tab_w := (inner_w - 3.0 * tab_gap) / 4.0
	tab_labels := [4]string{
		"1. XIAO-HE'S ANALECTS",
		"2. SOULS ON THE ROAD",
		"3. TEA ALMANAC",
		"4. SECRETS & ENDINGS",
	}
	tab_scale: f32 = compact ? 0.96 : 1.08
	for i in 0 ..< 4 {
		tx := mx + pad_x + f32(i) * (tab_w + tab_gap)
		is_act := i == active_tab
		ui_card(r, tx, tab_y, tab_w, tab_h, is_act ? pal.jade : pal.brass, is_act ? 1.8 : 0.5)
		if is_act {
			ui_brush(r, tx + 7.0, tab_y + tab_h - 4.0, tab_w - 14.0, 3, pal.cinnabar)
		}
		ui_text_ellipsis(r, tx + 8.0, tab_y + (compact ? 7.0 : 9.0), tab_scale, is_act ? pal.ink : pal.muted, tab_labels[i], tab_w - 14.0)
	}

	// Split Body Geometry (clamped strictly inside scroll bounds at 800x520!)
	body_y := tab_y + tab_h + (compact ? 8.0 : 11.0)
	foot_y := my + mh - (compact ? 22.0 : 28.0)
	body_bot := foot_y - (compact ? 7.0 : 10.0)
	body_h := max(body_bot - body_y, 120.0)
	list_x := mx + pad_x
	list_w := mw * (compact ? 0.355 : 0.36)
	div_x := list_x + list_w + 7.0
	detail_x := list_x + list_w + 16.0
	detail_w := (mx + mw - pad_x) - detail_x
	ui_brush(r, div_x, body_y, 2, body_h, {pal.brass.r, pal.brass.g, pal.brass.b, 0.65})

	max_vis := compact ? 8 : 9
	row_h := clamp((body_h - 18.0) / f32(max_vis), 22.0, 36.0)

	switch active_tab {
	case 0:
		// --- TAB 0: XIAO-HE'S ANALECTS (NEW DEFAULT TAB!) ---
		total := len(g.annotated_analects)
		if total == 0 {
			ui_text(r, list_x + 8, body_y + 12, 1.24, pal.muted, "No Analects pages recorded.")
			break
		}
		unlocked_cnt := 0
		for i in 0 ..< total {
			if is_analects_note_unlocked(g, i) {
				unlocked_cnt += 1
			}
		}
		cur := clamp(g.journal_cursor[0], 0, total - 1)
		win_start := 0
		if total > max_vis && cur >= max_vis {
			win_start = min(cur - max_vis + 1, total - max_vis)
		}
		ry := body_y
		for i in win_start ..< min(win_start + max_vis, total) {
			entry := g.annotated_analects[i]
			unlocked := is_analects_note_unlocked(g, i)
			sel := i == cur
			if sel {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.24})
				ui_card(r, list_x, ry, list_w, row_h - 3.0, pal.amber, 1.0)
			} else {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.05})
			}
			pip_col := unlocked ? (sel ? pal.cinnabar : pal.jade) : Vec4{pal.brass.r, pal.brass.g, pal.brass.b, 0.38}
			ui_diamond(r, list_x + 11.0, ry + (row_h - 3.0) * 0.5, 2.8, pip_col)
			lbl := entry.title
			col := sel ? pal.ink : pal.ink
			if !unlocked {
				lbl = (len(entry.unlock_tea_id) > 0) ? "[Locked] Unbrewed Leaf..." : "[Locked] Road Memory..."
				col = sel ? pal.brass : pal.muted
			} else if sel {
				col = pal.cinnabar
			}
			l_scale: f32 = compact ? 1.04 : 1.14
			ui_text_ellipsis(r, list_x + 20.0, ry + (row_h - 3.0 - ui_text_px_size(l_scale)) * 0.5, l_scale, col, lbl, list_w - 26.0)
			ry += row_h
		}
		if win_start > 0 {
			ui_text(r, list_x + 6, body_bot - 15, 1.00, pal.brass, "^ More")
		}
		if win_start + max_vis < total {
			ui_text(r, list_x + list_w - 50, body_bot - 15, 1.00, pal.brass, "v More")
		}
		ui_text_centered(r, list_x + list_w * 0.5, body_bot - 15, 1.00, pal.muted, fmt.tprintf("%d / %d (%d Open)", cur + 1, total, unlocked_cnt))

		// Right Open-Book Reading Pane
		entry := g.annotated_analects[cur]
		unlocked := is_analects_note_unlocked(g, cur)
		ui_card(r, detail_x, body_y, detail_w, body_h, pal.brass, 0.68)
		rx := detail_x + 12.0
		rw := detail_w - 24.0
		dy := body_y + (compact ? 8.0 : 12.0)

		if unlocked {
			ref_scale: f32 = compact ? 0.98 : 1.08
			ref_w := ui_measure(r, ref_scale, entry.analects_ref) + 14.0
			ui_card(r, rx + rw - ref_w, dy - 1.0, ref_w, compact ? 19.0 : 22.0, pal.jade, 0.95)
			ui_text(r, rx + rw - ref_w + 7.0, dy + 3.0, ref_scale, pal.jade, entry.analects_ref)

			title_scale: f32 = compact ? 1.22 : 1.44
			ui_text_ellipsis(r, rx, dy + 1.0, title_scale, pal.cinnabar, entry.title, max(rw - ref_w - 10.0, 90.0))
			dy += compact ? 23.0 : 29.0

			ui_text(r, rx, dy, compact ? 0.92 : 1.02, pal.muted, "THE ANALECTS (WALNUT INK)")
			dy += compact ? 13.0 : 16.0

			q_scale: f32 = compact ? 1.06 : 1.24
			n_scale: f32 = compact ? 1.04 : 1.22
			q_lines := max(count_wrapped_lines(r, entry.quote, q_scale, rw), 1)
			q_h := f32(q_lines) * (ui_text_px_size(q_scale) * 1.18)
			n_lines := max(count_wrapped_lines(r, entry.xiao_he_note, n_scale, rw - 20.0), 1)
			n_h := f32(n_lines) * (ui_text_px_size(n_scale) * 1.18)

			avail_both := (body_bot - 10.0) - dy - (compact ? 42.0 : 50.0)
			if q_h + n_h > avail_both && avail_both > 60.0 {
				q_scale *= 0.88
				n_scale *= 0.88
				q_lines = max(count_wrapped_lines(r, entry.quote, q_scale, rw), 1)
				q_h = f32(q_lines) * (ui_text_px_size(q_scale) * 1.18)
			}

			ui_text_wrapped(r, rx, dy, q_scale, pal.ink, entry.quote, rw)
			dy += q_h + (compact ? 8.0 : 12.0)

			// Delicate brush divider between Confucius and Little Crane
			ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.58})
			dy += compact ? 8.0 : 12.0

			// Warm parchment-tinted Xiao-He Margin Note card
			note_h := max((body_bot - 10.0) - dy, 54.0)
			ui_card(r, rx, dy, rw, note_h, pal.amber, 1.25)
			ui_wash(r, rx + 3.0, dy + 3.0, rw - 6.0, note_h - 6.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.08})
			ui_text(r, rx + 10.0, dy + (compact ? 6.0 : 8.0), compact ? 1.00 : 1.12, pal.amber, "Xiao-He's Margin Note:")
			ui_text_wrapped(r, rx + 10.0, dy + (compact ? 21.0 : 26.0), n_scale, pal.brass, entry.xiao_he_note, rw - 20.0)
		} else {
			ui_text(r, rx, dy, compact ? 0.96 : 1.06, pal.muted, "UNOPENED MARGIN PAGE")
			dy += compact ? 16.0 : 20.0
			lock_hdr := (len(entry.unlock_tea_id) > 0) ? "[Locked] Unbrewed Leaf..." : "[Locked] Unspoken Road Memory..."
			ui_text_ellipsis(r, rx, dy, compact ? 1.32 : 1.52, pal.brass, lock_hdr, rw)
			dy += compact ? 24.0 : 30.0
			ui_text(r, rx, dy, compact ? 1.04 : 1.14, pal.muted, fmt.tprintf("Passage Reference: %s", entry.analects_ref))
			dy += compact ? 20.0 : 24.0
			ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
			dy += compact ? 12.0 : 16.0

			hint := analects_locked_hint(g, entry)
			h_scale: f32 = compact ? 1.12 : 1.26
			h_lines := max(count_wrapped_lines(r, hint, h_scale, rw - 20.0), 1)
			h_box := min(20.0 + f32(h_lines) * (ui_text_px_size(h_scale) * 1.18), max((body_bot - 12.0) - dy, 48.0))
			ui_card(r, rx, dy, rw, h_box, pal.brass, 0.95)
			ui_text_wrapped(r, rx + 10.0, dy + 10.0, h_scale, pal.brass, hint, rw - 20.0)
		}

	case 1:
		// --- TAB 1: SOULS ON THE ROAD (NEW!) ---
		total := len(g.companions_def)
		if total == 0 {
			ui_text(r, list_x + 8, body_y + 12, 1.24, pal.muted, "No companions recorded.")
			break
		}
		met_count := 0
		for i in 0 ..< min(total, NUM_COMPANIONS) {
			if g.companions[i].met {
				met_count += 1
			}
		}
		cur := clamp(g.journal_cursor[1], 0, total - 1)
		c_row_h := clamp((body_h - 20.0) / f32(max(total, 1)), 30.0, compact ? 42.0 : 52.0)
		ry := body_y
		for i in 0 ..< total {
			cd := g.companions_def[i]
			cm := (i < NUM_COMPANIONS) ? g.companions[i] : Companion_Memory{}
			sel := i == cur
			if sel {
				ui_wash(r, list_x, ry, list_w, c_row_h - 4.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.22})
				ui_card(r, list_x, ry, list_w, c_row_h - 4.0, pal.amber, 1.5)
			} else {
				ui_wash(r, list_x, ry, list_w, c_row_h - 4.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.05})
			}

			// Robe pigment swatch
			sw_h: f32 = min(14.0, c_row_h - 14.0)
			sw_y := ry + (c_row_h - 4.0 - sw_h) * 0.5
			ui_rect(r, list_x + 7, sw_y - 1, 10, sw_h + 2, pal.muted)
			swatch_col := cm.met ? Vec4{cd.robe_rgb[0], cd.robe_rgb[1], cd.robe_rgb[2], 1.0} : Vec4{cd.robe_rgb[0] * 0.55 + 0.25, cd.robe_rgb[1] * 0.55 + 0.22, cd.robe_rgb[2] * 0.55 + 0.18, 0.65}
			ui_rect(r, list_x + 8, sw_y, 8, sw_h, swatch_col)

			tag_txt := ""
			tag_col := pal.muted
			if cm.met {
				tag_txt = (cm.warmth > 0) ? fmt.tprintf("+%d", cm.warmth) : fmt.tprintf("%d", cm.warmth)
				if cm.keepsake_gifted {
					tag_txt = fmt.tprintf("* %s", tag_txt)
				}
				tag_col = (cm.warmth >= 0) ? pal.jade : pal.cinnabar
			} else {
				tag_txt = (cd.act_introduced <= 1) ? "Act I" : "Road North"
				tag_col = pal.muted
			}
			tag_scale: f32 = compact ? 0.94 : 1.02
			tag_w := ui_measure(r, tag_scale, tag_txt) + 6.0
			name_scale: f32 = compact ? 1.06 : 1.18
			name_col := cm.met ? (sel ? pal.cinnabar : pal.ink) : (sel ? pal.brass : pal.muted)
			ty_row := ry + (c_row_h - 4.0 - ui_text_px_size(name_scale)) * 0.5
			ui_text_ellipsis(r, list_x + 22.0, ty_row, name_scale, name_col, cd.name, max(list_w - 30.0 - tag_w, 60.0))
			ui_text(r, list_x + list_w - 8.0 - ui_measure(r, tag_scale, tag_txt), ty_row + 1.0, tag_scale, tag_col, tag_txt)
			ry += c_row_h
		}
		ui_text_centered(r, list_x + list_w * 0.5, body_bot - 15, 1.00, pal.muted, fmt.tprintf("MET %d / %d SOULS", met_count, total))

		// Right Detail Pane
		cd := g.companions_def[cur]
		cm := (cur < NUM_COMPANIONS) ? g.companions[cur] : Companion_Memory{}
		ui_card(r, detail_x, body_y, detail_w, body_h, pal.brass, 0.68)
		rx := detail_x + 12.0
		rw := detail_w - 24.0
		dy := body_y + (compact ? 8.0 : 12.0)

		if cm.met {
			ui_text_ellipsis(r, rx, dy, compact ? 1.34 : 1.58, pal.ink, cd.name, rw)
			dy += compact ? 18.0 : 23.0
			ui_text_ellipsis(r, rx, dy, compact ? 1.02 : 1.16, pal.cinnabar, cd.title, rw)
			dy += compact ? 16.0 : 21.0

			// Warmth progress wash bar (-5..+10)
			w_lbl := fmt.tprintf("Warmth: %+d / 10  (%s)", cm.warmth, companion_warmth_label(cm.warmth))
			w_col := (cm.warmth >= 4) ? pal.jade : ((cm.warmth >= 0) ? pal.amber : pal.cinnabar)
			ui_text_ellipsis(r, rx, dy, compact ? 0.98 : 1.08, w_col, w_lbl, rw)
			dy += compact ? 13.0 : 16.0
			bar_h: f32 = compact ? 8.0 : 10.0
			ui_wash(r, rx, dy, rw, bar_h, {pal.ink.r, pal.ink.g, pal.ink.b, 0.14})
			fill_f := clamp(f32(cm.warmth + 5) / 15.0, 0.0, 1.0)
			if fill_f > 0.001 {
				ui_wash(r, rx, dy + 1.0, rw * fill_f, bar_h - 2.0, {w_col.r, w_col.g, w_col.b, 0.78})
			}
			zero_x := rx + rw * (5.0 / 15.0)
			ui_rect(r, zero_x, dy - 1.0, 1.5, bar_h + 2.0, pal.ink)
			dy += bar_h + (compact ? 6.0 : 9.0)

			// Service stats & preferred tea
			stats_line := fmt.tprintf("Cups Served: %d  |  2nd Steeps: %d  |  Free Cups: %d", cm.cups_served, cm.second_steeps, cm.free_cups_given)
			pref_line := fmt.tprintf("Preferred Tea: %s", journal_tea_name_by_id(g, cd.preferred_tea))
			ui_text_ellipsis(r, rx, dy, compact ? 0.98 : 1.08, pal.ink, stats_line, rw)
			dy += compact ? 14.0 : 17.0
			ui_text_ellipsis(r, rx, dy, compact ? 0.98 : 1.08, pal.jade, pref_line, rw)
			dy += compact ? 15.0 : 19.0

			ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
			dy += compact ? 7.0 : 10.0

			// Keepsake card
			ks_scale: f32 = compact ? 0.96 : 1.08
			ks_body := cm.keepsake_gifted ? cd.keepsake_desc : "Share unhurried bowls and honest second steeps as this soul's road unfolds."
			ks_lines := max(count_wrapped_lines(r, ks_body, ks_scale, rw - 18.0), 1)
			ks_h := (compact ? 22.0 : 26.0) + f32(ks_lines) * (ui_text_px_size(ks_scale) * 1.16) + 6.0
			if cm.keepsake_gifted {
				ui_card(r, rx, dy, rw, ks_h, pal.amber, 1.45)
				ui_wash(r, rx + 3.0, dy + 3.0, rw - 6.0, ks_h - 6.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.12})
				ui_text_ellipsis(r, rx + 9.0, dy + 5.0, compact ? 1.02 : 1.14, pal.amber, fmt.tprintf("GIFTED: %s", cd.keepsake_name), rw - 18.0)
				ui_text_wrapped(r, rx + 9.0, dy + (compact ? 19.0 : 23.0), ks_scale, pal.ink, ks_body, rw - 18.0)
			} else {
				ui_card(r, rx, dy, rw, ks_h, pal.brass, 0.62)
				ui_text_ellipsis(r, rx + 9.0, dy + 5.0, compact ? 1.00 : 1.10, pal.muted, "KEEPSAKE: NOT YET GIFTED", rw - 18.0)
				ui_text_wrapped(r, rx + 9.0, dy + (compact ? 19.0 : 23.0), ks_scale, pal.muted, ks_body, rw - 18.0)
			}
			dy += ks_h + (compact ? 7.0 : 10.0)

			// Current Act I reflection (clamped cleanly inside detail pane)
			rem_h := (body_bot - 8.0) - dy
			if rem_h >= 28.0 {
				ui_text(r, rx, dy, compact ? 0.90 : 1.00, pal.muted, fmt.tprintf("ROAD REFLECTION (STAGE %d/3)", clamp(cm.stage, 0, 2) + 1))
				dy += compact ? 13.0 : 16.0
				ref_txt := companion_act1_reflection(g, cd, cm)
				ref_s: f32 = compact ? 0.98 : 1.12
				if f32(count_wrapped_lines(r, ref_txt, ref_s, rw)) * (ui_text_px_size(ref_s) * 1.16) > (body_bot - 8.0) - dy {
					ref_s = 0.90
				}
				ui_text_wrapped(r, rx, dy, ref_s, pal.brass, ref_txt, rw)
			}
		} else {
			ui_text_ellipsis(r, rx, dy, compact ? 1.38 : 1.62, pal.brass, cd.name, rw)
			dy += compact ? 20.0 : 25.0
			ui_text_ellipsis(r, rx, dy, compact ? 1.04 : 1.18, pal.muted, cd.title, rw)
			dy += compact ? 20.0 : 24.0

			act_badge := (cd.act_introduced <= 1) ? "ACT I -- WALKING QINGXI VALLEY" : "ROAD NORTH -- BEYOND THE PASS (ACT II+)"
			act_col := (cd.act_introduced <= 1) ? pal.jade : pal.amber
			ab_w := min(ui_measure(r, compact ? 0.96 : 1.06, act_badge) + 18.0, rw)
			ui_card(r, rx, dy, ab_w, compact ? 21.0 : 24.0, act_col, 1.0)
			ui_text_ellipsis(r, rx + 9.0, dy + 5.0, compact ? 0.96 : 1.06, act_col, act_badge, ab_w - 16.0)
			dy += compact ? 28.0 : 34.0

			ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
			dy += compact ? 10.0 : 14.0

			ui_text(r, rx, dy, compact ? 0.96 : 1.06, pal.muted, "WHISPERS ON THE ROAD")
			dy += compact ? 16.0 : 20.0

			wh_s: f32 = compact ? 1.10 : 1.24
			wh_lines := max(count_wrapped_lines(r, cd.road_whisper, wh_s, rw - 20.0), 1)
			wh_h := min(18.0 + f32(wh_lines) * (ui_text_px_size(wh_s) * 1.18), max((body_bot - 42.0) - dy, 48.0))
			ui_card(r, rx, dy, rw, wh_h, pal.brass, 0.90)
			ui_text_wrapped(r, rx + 10.0, dy + 9.0, wh_s, pal.brass, cd.road_whisper, rw - 20.0)
			dy += wh_h + (compact ? 10.0 : 14.0)

			if dy + 22.0 < body_bot {
				act_hint := (cd.act_introduced <= 1) ? "Pitch your stall along the Qingxi valley road -- this soul walks nearby." : "Farther north toward Red-Cliff Ferry and Ya'an Lantern Market, their path crosses Lao Gu's kettle."
				ui_text_wrapped(r, rx, dy, compact ? 1.00 : 1.12, pal.muted, act_hint, rw)
			}
		}

	case 2:
		// --- TAB 2: TEA ALMANAC ---
		total := len(g.teas)
		if total == 0 {
			ui_text(r, list_x + 8, body_y + 12, 1.24, pal.muted, "No teas catalogued.")
			break
		}
		cur := clamp(g.journal_cursor[2], 0, total - 1)
		win_start := 0
		if total > max_vis && cur >= max_vis {
			win_start = min(cur - max_vis + 1, total - max_vis)
		}
		ry := body_y
		for i in win_start ..< min(win_start + max_vis, total) {
			t := g.teas[i]
			stock := (i < len(g.merchant.tea_stock)) ? g.merchant.tea_stock[i] : 0
			tasted := (i < len(g.teas_tasted)) && g.teas_tasted[i]
			sel := i == cur
			if sel {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.22})
				ui_card(r, list_x, ry, list_w, row_h - 3.0, pal.amber, 1.5)
			} else {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.05})
			}
			sw_y := ry + (row_h - 15.0) * 0.5
			ui_rect(r, list_x + 7, sw_y - 1, 13, 14, pal.muted)
			ui_rect(r, list_x + 8, sw_y, 11, 12, {t.liquor_rgb[0], t.liquor_rgb[1], t.liquor_rgb[2], 1.0})
			lbl := fmt.tprintf("%s (%d)", t.short_name, stock)
			t_col := sel ? pal.amber : (stock > 0 ? pal.ink : pal.muted)
			l_scale: f32 = compact ? 1.06 : 1.16
			ui_text_ellipsis(r, list_x + 25.0, ry + (row_h - 3.0 - ui_text_px_size(l_scale)) * 0.5, l_scale, t_col, lbl, list_w - 44.0)
			if tasted {
				ui_diamond(r, list_x + list_w - 11.0, ry + (row_h - 3.0) * 0.5, 3.2, pal.jade)
			}
			ry += row_h
		}
		if win_start > 0 {
			ui_text(r, list_x + 6, body_bot - 15, 1.00, pal.brass, "^ More")
		}
		if win_start + max_vis < total {
			ui_text(r, list_x + list_w - 50, body_bot - 15, 1.00, pal.brass, "v More")
		}
		ui_text_centered(r, list_x + list_w * 0.5, body_bot - 15, 1.00, pal.muted, fmt.tprintf("%d / %d (%d Tasted)", cur + 1, total, tasted_n))

		// Right Detail Pane
		t := g.teas[cur]
		stock := (cur < len(g.merchant.tea_stock)) ? g.merchant.tea_stock[cur] : 0
		tasted := (cur < len(g.teas_tasted)) && g.teas_tasted[cur]
		mult: f32 = (cur < len(g.daily_price_mult) && g.daily_price_mult[cur] > 0.0) ? g.daily_price_mult[cur] : 1.0
		mkt_price := max(int(math.round(f32(t.fair_price) * mult)), t.fair_price)

		ui_card(r, detail_x, body_y, detail_w, body_h, pal.brass, 0.68)
		rx := detail_x + 12.0
		rw := detail_w - 24.0
		dy := body_y + (compact ? 8.0 : 12.0)

		ui_rect(r, rx - 1, dy + 1, 18, 18, pal.muted)
		ui_rect(r, rx, dy + 2, 16, 16, {t.liquor_rgb[0], t.liquor_rgb[1], t.liquor_rgb[2], 1.0})
		ui_text_ellipsis(r, rx + 24.0, dy, compact ? 1.38 : 1.62, pal.ink, t.name, rw - 24.0)
		dy += compact ? 23.0 : 28.0

		base_steep := max(t.steep_seconds, 0.8) / max(pour_rate(t.id), 0.01)
		meta := fmt.tprintf("Region: %s  |  Fair: %dc (Market: %dc)  |  Base steep: %.1fs", t.region, t.fair_price, mkt_price, base_steep)
		m_s: f32 = compact ? 1.02 : 1.14
		ui_text_wrapped(r, rx, dy, m_s, pal.cinnabar, meta, rw)
		dy += f32(max(count_wrapped_lines(r, meta, m_s, rw), 1)) * (ui_text_px_size(m_s) * 1.18) + 4.0

		pack_meta := fmt.tprintf("In Pack: %d cups  |  Bundle: %dc (%d cups)", stock, t.buy_cost, t.servings_per_buy)
		p_s: f32 = compact ? 1.00 : 1.12
		ui_text_wrapped(r, rx, dy, p_s, pal.muted, pack_meta, rw)
		dy += f32(max(count_wrapped_lines(r, pack_meta, p_s, rw), 1)) * (ui_text_px_size(p_s) * 1.18) + (compact ? 6.0 : 8.0)

		// Badges row (Xiao-He's List tasted status + daily craving + rainy bonus, wrapping cleanly if needed)
		bx := rx
		b_scale: f32 = compact ? 0.94 : 1.04
		bh: f32 = compact ? 20.0 : 23.0

		list_badge_txt := tasted ? "[On Xiao-He's List: Tasted]" : "[Untasted]"
		list_badge_col := tasted ? pal.jade : pal.muted
		lb_w := min(ui_measure(r, b_scale, list_badge_txt) + 16.0, rw)
		ui_card(r, bx, dy, lb_w, bh, list_badge_col, tasted ? 1.35 : 0.65)
		ui_text(r, bx + 8.0, dy + (compact ? 4.0 : 5.0), b_scale, list_badge_col, list_badge_txt)
		bx += lb_w + 6.0

		if cur == g.daily_craving_tea {
			btxt := "DAILY CRAVING +25%"
			bw := min(ui_measure(r, b_scale, btxt) + 16.0, rw)
			if bx + bw > rx + rw {
				bx = rx
				dy += bh + 4.0
			}
			ui_card(r, bx, dy, bw, bh, pal.amber, 1.15)
			ui_text(r, bx + 8.0, dy + (compact ? 4.0 : 5.0), b_scale, pal.amber, btxt)
			bx += bw + 6.0
		}
		if g.weather == .Rainy && (t.id == "red" || t.id == "liu_bao") {
			btxt := "RAINY +30%"
			bw := min(ui_measure(r, b_scale, btxt) + 16.0, rw)
			if bx + bw > rx + rw {
				bx = rx
				dy += bh + 4.0
			}
			ui_card(r, bx, dy, bw, bh, pal.indigo, 1.15)
			ui_text(r, bx + 8.0, dy + (compact ? 4.0 : 5.0), b_scale, pal.indigo, btxt)
		}
		dy += bh + (compact ? 7.0 : 10.0)

		ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
		dy += compact ? 8.0 : 12.0

		n_s: f32 = compact ? 1.08 : 1.26
		ui_text(r, rx, dy, compact ? 0.96 : 1.08, pal.muted, "TASTING NOTE")
		dy += compact ? 14.0 : 18.0
		ui_text_wrapped(r, rx, dy, n_s, pal.ink, t.note, rw)
		dy += f32(max(count_wrapped_lines(r, t.note, n_s, rw), 1)) * (ui_text_px_size(n_s) * 1.18) + (compact ? 10.0 : 14.0)

		if dy + 24.0 < body_bot {
			ui_text(r, rx, dy, compact ? 0.96 : 1.08, pal.muted, "BREWING TIP")
			dy += compact ? 14.0 : 18.0
			ui_text_wrapped(r, rx, dy, compact ? 1.06 : 1.24, pal.jade, t.brewing_tip, rw)
		}

	case 3:
		// --- TAB 3: SECRETS & ENDINGS (COMBINED) ---
		gallery_ids := [5]string{
			"early_wine",
			"righteous_peddler",
			"velvet_merchant",
			"confucian_merchant",
			"unlicensed_ghost",
		}
		gallery_hints := [5]string{
			"Trade your lone Qionglai tea brick for warm wine on the first morning.",
			"Cross the Northern Pass with humble, honest cups and steady Yi.",
			"Cross with Li > Yi + 2 or a Mobile Teahouse, keeping Yi or Li below 8.",
			"Cross the pass balancing both Yi >= 8 and Li >= 8.",
			"Discover 4+ valley secrets, then press [F] for the Smuggler's Track at the Pass.",
		}

		Comb_Entry :: struct {
			is_ending: bool,
			idx:       int,
		}
		entries: [32]Comb_Entry
		n_ent := 0
		skip_gate := journal_tab_item_count(g, 3) == count_non_gate_secrets(g) + 5 && count_non_gate_secrets(g) < len(g.secrets)
		for s, i in g.secrets {
			if skip_gate && s.id == "northern_pass_gate" {
				continue
			}
			if n_ent < len(entries) - 5 {
				entries[n_ent] = {false, i}
				n_ent += 1
			}
		}
		for ei in 0 ..< 5 {
			if n_ent < len(entries) {
				entries[n_ent] = {true, ei}
				n_ent += 1
			}
		}

		if n_ent == 0 {
			ui_text(r, list_x + 8, body_y + 12, 1.24, pal.muted, "No valley records yet.")
			break
		}
		cur := clamp(g.journal_cursor[3], 0, n_ent - 1)
		win_start := 0
		if n_ent > max_vis && cur >= max_vis {
			win_start = min(cur - max_vis + 1, n_ent - max_vis)
		}
		ry := body_y
		for i in win_start ..< min(win_start + max_vis, n_ent) {
			ent := entries[i]
			sel := i == cur
			if sel {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.amber.r, pal.amber.g, pal.amber.b, 0.22})
				ui_card(r, list_x, ry, list_w, row_h - 3.0, pal.amber, 1.5)
			} else {
				ui_wash(r, list_x, ry, list_w, row_h - 3.0, {pal.ink.r, pal.ink.g, pal.ink.b, 0.05})
			}

			lbl := ""
			col := pal.muted
			if ent.is_ending {
				unlocked := g.settings.unlocked_endings[ent.idx]
				if unlocked {
					e_idx := find_ending_index_by_id(g, gallery_ids[ent.idx])
					e_title := (e_idx >= 0 && e_idx < len(g.endings)) ? g.endings[e_idx].title : gallery_ids[ent.idx]
					lbl = fmt.tprintf("[UNLOCKED] %s", e_title)
					col = sel ? pal.cinnabar : pal.jade
				} else {
					lbl = fmt.tprintf("[LOCKED] Ending %d/5", ent.idx + 1)
					col = sel ? pal.ink : pal.muted
				}
			} else {
				s := g.secrets[ent.idx]
				if s.discovered {
					lbl = s.title
					col = sel ? pal.amber : pal.ink
				} else if s.id == "northern_pass_gate" {
					lbl = "Northern Pass Toll Gate"
					col = sel ? pal.brass : pal.muted
				} else {
					lbl = "??? (Valley Secret)"
					col = sel ? pal.ink : pal.muted
				}
			}
			l_scale: f32 = compact ? 1.02 : 1.12
			ui_text_ellipsis(r, list_x + 10.0, ry + (row_h - 3.0 - ui_text_px_size(l_scale)) * 0.5, l_scale, col, lbl, list_w - 16.0)
			ry += row_h
		}
		if win_start > 0 {
			ui_text(r, list_x + 6, body_bot - 15, 1.00, pal.brass, "^ More")
		}
		if win_start + max_vis < n_ent {
			ui_text(r, list_x + list_w - 50, body_bot - 15, 1.00, pal.brass, "v More")
		}
		ui_text_centered(r, list_x + list_w * 0.5, body_bot - 15, 0.96, pal.muted,
			fmt.tprintf("Sec %d/%d | End %d/5", g.secrets_found, count_non_gate_secrets(g), count_unlocked_endings(g)))

		// Right Detail Pane
		sel_ent := entries[cur]
		ui_card(r, detail_x, body_y, detail_w, body_h, pal.brass, 0.68)
		rx := detail_x + 12.0
		rw := detail_w - 24.0
		dy := body_y + (compact ? 8.0 : 12.0)

		if sel_ent.is_ending {
			ei := sel_ent.idx
			unlocked := g.settings.unlocked_endings[ei]
			e_seal: f32 = compact ? 24.0 : 28.0
			if unlocked {
				ui_seal(r, rx + rw - e_seal, dy, e_seal, '終')
			} else {
				ui_card(r, rx + rw - e_seal, dy, e_seal, e_seal, pal.muted, 0.35)
			}

			badge_txt := unlocked ? fmt.tprintf("[UNLOCKED] ENDING %d/5", ei + 1) : fmt.tprintf("[LOCKED] ENDING %d/5", ei + 1)
			ui_text(r, rx, dy, compact ? 0.96 : 1.06, unlocked ? pal.jade : pal.muted, badge_txt)
			dy += compact ? 15.0 : 18.0

			if unlocked {
				e_idx := find_ending_index_by_id(g, gallery_ids[ei])
				e_title := gallery_ids[ei]
				e_sub := "UNLOCKED ENDING"
				e_body := "Ending recorded in Lao Gu's travel ledger."
				e_close := ""
				if e_idx >= 0 && e_idx < len(g.endings) {
					e := g.endings[e_idx]
					e_title = e.title
					e_sub = e.subtitle
					e_body = e.body
					e_close = e.analects_closing
				}
				ui_text_ellipsis(r, rx, dy, compact ? 1.32 : 1.54, pal.brass, e_title, rw - e_seal - 8.0)
				dy += compact ? 19.0 : 24.0
				ui_text_ellipsis(r, rx, dy, compact ? 1.00 : 1.12, pal.amber, e_sub, rw - e_seal - 8.0)
				dy += compact ? 16.0 : 20.0
				ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
				dy += compact ? 8.0 : 11.0

				eb_s: f32 = compact ? 0.98 : 1.16
				cl_s: f32 = compact ? 0.94 : 1.10
				eb_h := f32(max(count_wrapped_lines(r, e_body, eb_s, rw), 1)) * (ui_text_px_size(eb_s) * 1.16)
				cl_h := (len(e_close) > 0) ? (22.0 + f32(max(count_wrapped_lines(r, e_close, cl_s, rw - 20.0), 1)) * (ui_text_px_size(cl_s) * 1.16)) : 0.0
				if dy + eb_h + 8.0 + cl_h > body_bot - 8.0 {
					eb_s *= 0.88
					cl_s *= 0.88
					eb_h = f32(max(count_wrapped_lines(r, e_body, eb_s, rw), 1)) * (ui_text_px_size(eb_s) * 1.16)
				}
				ui_text_wrapped(r, rx, dy, eb_s, pal.ink, e_body, rw)
				dy += eb_h + (compact ? 7.0 : 11.0)
				if len(e_close) > 0 && dy + 34.0 < body_bot - 6.0 {
					ch := min(22.0 + f32(max(count_wrapped_lines(r, e_close, cl_s, rw - 20.0), 1)) * (ui_text_px_size(cl_s) * 1.16), (body_bot - 8.0) - dy)
					ui_card(r, rx, dy, rw, ch, pal.jade)
					ui_text(r, rx + 10.0, dy + 4.0, compact ? 0.88 : 0.98, pal.muted, "ANALECTS CLOSING")
					ui_text_wrapped(r, rx + 10.0, dy + 16.0, cl_s, pal.jade, e_close, rw - 20.0)
				}
			} else {
				ui_text(r, rx, dy, compact ? 1.40 : 1.62, pal.muted, "???")
				dy += compact ? 22.0 : 28.0
				ui_text(r, rx, dy, compact ? 0.98 : 1.08, pal.brass, fmt.tprintf("Carved Seals Earned: %d / 5", count_unlocked_endings(g)))
				dy += compact ? 18.0 : 22.0
				ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
				dy += compact ? 10.0 : 14.0
				ui_text(r, rx, dy, compact ? 1.02 : 1.12, pal.amber, "ROAD HINT")
				dy += compact ? 16.0 : 20.0
				ui_text_wrapped(r, rx, dy, compact ? 1.12 : 1.26, pal.ink, gallery_hints[ei], rw)
			}
		} else {
			// Valley Secret + Rumor Insight status
			s := g.secrets[sel_ent.idx]
			rum_txt := g.rumor_insight ? "RUMOR INSIGHT: READY [4]" : fmt.tprintf("RUMORS HEARD: %d", count_heard_rumors(g))
			rum_col := g.rumor_insight ? pal.jade : pal.muted
			rum_s: f32 = compact ? 0.90 : 0.98
			rum_w := min(ui_measure(r, rum_s, rum_txt) + 14.0, rw * 0.55)
			ui_card(r, rx + rw - rum_w, dy - 2.0, rum_w, compact ? 19.0 : 22.0, rum_col, g.rumor_insight ? 1.25 : 0.65)
			ui_text_ellipsis(r, rx + rw - rum_w + 7.0, dy + 2.0, rum_s, rum_col, rum_txt, rum_w - 12.0)

			if s.discovered {
				ui_text_ellipsis(r, rx, dy, compact ? 0.94 : 1.04, pal.jade, "DISCOVERED SECRET", max(rw - rum_w - 6.0, 60.0))
				dy += compact ? 16.0 : 20.0
				ui_text_ellipsis(r, rx, dy, compact ? 1.32 : 1.54, pal.brass, s.title, rw)
				dy += compact ? 19.0 : 24.0
				loc_line := fmt.tprintf("Location: %s", s.location_hint)
				ui_text_ellipsis(r, rx, dy, compact ? 1.02 : 1.14, pal.amber, loc_line, rw)
				dy += compact ? 16.0 : 20.0
				ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
				dy += compact ? 8.0 : 10.0

				ins_s: f32 = compact ? 1.02 : 1.18
				tht_s: f32 = compact ? 1.00 : 1.16
				ins_h := f32(max(count_wrapped_lines(r, s.inscription, ins_s, rw), 1)) * (ui_text_px_size(ins_s) * 1.16)
				tht_h := f32(max(count_wrapped_lines(r, s.merchant_thought, tht_s, rw), 1)) * (ui_text_px_size(tht_s) * 1.16)
				if dy + 34.0 + ins_h + tht_h > body_bot - 8.0 {
					ins_s *= 0.88
					tht_s *= 0.88
					ins_h = f32(max(count_wrapped_lines(r, s.inscription, ins_s, rw), 1)) * (ui_text_px_size(ins_s) * 1.16)
				}
				ui_text(r, rx, dy, compact ? 0.90 : 1.00, pal.muted, "INSCRIPTION")
				dy += compact ? 13.0 : 16.0
				ui_text_wrapped(r, rx, dy, ins_s, pal.ink, s.inscription, rw)
				dy += ins_h + (compact ? 8.0 : 11.0)
				if dy + 24.0 < body_bot - 4.0 {
					ui_text(r, rx, dy, compact ? 0.90 : 1.00, pal.muted, "LAO GU'S NOTE")
					dy += compact ? 13.0 : 16.0
					ui_text_wrapped(r, rx, dy, tht_s, pal.jade, s.merchant_thought, rw)
				}
			} else {
				ui_text_ellipsis(r, rx, dy, compact ? 0.94 : 1.04, pal.muted, (s.id == "northern_pass_gate") ? "NORTHERN PASS LANDMARK" : "UNDISCOVERED SECRET", max(rw - rum_w - 6.0, 60.0))
				dy += compact ? 16.0 : 20.0
				ui_text_ellipsis(r, rx, dy, compact ? 1.34 : 1.56, pal.muted, (s.id == "northern_pass_gate") ? s.title : "???", rw)
				dy += compact ? 22.0 : 26.0
				loc_line := fmt.tprintf("Location Hint: %s", s.location_hint)
				ui_text_wrapped(r, rx, dy, compact ? 1.06 : 1.18, pal.amber, loc_line, rw)
				dy += f32(max(count_wrapped_lines(r, loc_line, compact ? 1.06 : 1.18, rw), 1)) * (ui_text_px_size(compact ? 1.06 : 1.18) * 1.18) + 8.0
				ui_brush(r, rx, dy, rw, 2, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
				dy += compact ? 10.0 : 14.0
				hint_body := "Explore Qingxi Valley off the main road to inspect this landmark and record its inscription."
				if s.id == "northern_pass_gate" {
					hint_body = fmt.tprintf("Serve 8 cups (%d/8), reach Day 3 (%d/3), or uncover 3 secrets (%d/3) to cross northward.",
						min(g.total_cups_brewed, 8), min(g.day_number, 3), min(g.secrets_found, 3))
				}
				ui_text_wrapped(r, rx, dy, compact ? 1.08 : 1.22, pal.ink, hint_body, rw)
				dy += f32(max(count_wrapped_lines(r, hint_body, compact ? 1.08 : 1.22, rw), 1)) * (ui_text_px_size(compact ? 1.08 : 1.22) * 1.18) + 12.0
				if g.rumor_insight && dy + 38.0 < body_bot - 6.0 {
					ri_txt := "RUMOR INSIGHT ACTIVE: Press [4] if young clerk Lin Cheng confronts your stall in Qingxi Square for a free pass today!"
					ri_s: f32 = compact ? 0.98 : 1.08
					ri_h := min(16.0 + f32(max(count_wrapped_lines(r, ri_txt, ri_s, rw - 20.0), 1)) * (ui_text_px_size(ri_s) * 1.18), (body_bot - 8.0) - dy)
					ui_card(r, rx, dy, rw, ri_h, pal.jade, 1.15)
					ui_text_wrapped(r, rx + 10.0, dy + 8.0, ri_s, pal.jade, ri_txt, rw - 20.0)
				}
			}
		}
	}

	ui_text_centered(r, mid_x, foot_y, compact ? 1.08 : 1.20, pal.muted, "[A/D] Switch Tab  |  [W/S] Browse  |  [J / ESC] Close Journal")
}

@(private)
format_event_deltas :: proc(g: ^Game_State, copper, yi, li: int, tea_id: string, tea_cups, cakes: int) -> string {
	parts: [5]string
	np := 0
	if copper != 0 {
		parts[np] = (copper > 0) ? fmt.tprintf("+%dc", copper) : fmt.tprintf("%dc", copper)
		np += 1
	}
	if yi != 0 {
		parts[np] = (yi > 0) ? fmt.tprintf("+%d Yi", yi) : fmt.tprintf("%d Yi", yi)
		np += 1
	}
	if li != 0 {
		parts[np] = (li > 0) ? fmt.tprintf("+%d Li", li) : fmt.tprintf("%d Li", li)
		np += 1
	}
	if tea_cups != 0 {
		t_name := "Tea"
		if len(tea_id) > 0 {
			for t in g.teas {
				if t.id == tea_id {
					t_name = t.short_name
					break
				}
			}
		}
		parts[np] = (tea_cups > 0) ? fmt.tprintf("+%d %s", tea_cups, t_name) : fmt.tprintf("%d %s", tea_cups, t_name)
		np += 1
	}
	if cakes != 0 {
		c_word := (abs(cakes) == 1) ? "Cake" : "Cakes"
		parts[np] = (cakes > 0) ? fmt.tprintf("+%d %s", cakes, c_word) : fmt.tprintf("%d %s", cakes, c_word)
		np += 1
	}
	if np == 0 {
		return "No ledger change"
	}
	return strings.join(parts[:np], "  ", context.temp_allocator)
}

@(private)
build_roadside_event_modal :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	// Lower-anchored Tea-Stained Papyrus Conversation Scroll — leaves the upper ~58% completely open
	// so the face-to-face 3D two-shot of Lao Gu and the speaking traveler stays vivid and unobstructed!
	mw := min(sw - 64.0, 780.0)
	mid_x := sw * 0.5

	if g.active_event_idx < 0 || g.active_event_idx >= len(g.events) {
		mh: f32 = 152.0
		mx := (sw - mw) * 0.5
		my := sh - mh - 20.0
		ui_small_scroll(r, mx, my, mw, mh)
		ui_seal(r, mx + 18, my + 14, 28, '務')
		ui_text(r, mx + 54, my + 16, 1.56, pal.brass, "ROADSIDE CONVERSATION")
		ui_text(r, mx + 24, my + 62, 1.32, pal.ink, "The mountain road grows quiet once more.")
		ui_text_centered(r, mid_x, my + mh - 28, 1.22, pal.muted, "[ESC] Return to the Road")
		return
	}

	ev := g.events[g.active_event_idx]
	speaker := encounter_speaker_name(ev)

	// STAGE 2: Spoken Farewell / Outcome Scroll
	if g.event_outcome_active || g.event_dialogue_stage == 2 {
		outcome_raw := (len(g.event_outcome) > 0) ? g.event_outcome : "The road opens quietly ahead."
		outcome_body := outcome_raw
		reward_summary := ""
		if len(outcome_raw) > 2 && outcome_raw[len(outcome_raw) - 1] == ']' {
			lb := strings.last_index_byte(outcome_raw, '[')
			if lb > 0 && lb + 1 < len(outcome_raw) - 1 {
				outcome_body = strings.trim_right_space(outcome_raw[:lb])
				reward_summary = outcome_raw[lb + 1 : len(outcome_raw) - 1]
			}
		}

		out_scale: f32 = 1.38
		out_h := f32(max(count_wrapped_lines(r, outcome_body, out_scale, mw - 56.0), 1)) * (ui_text_px_size(out_scale) * 1.22)
		rew_extra: f32 = (len(reward_summary) > 0) ? 42.0 : 0.0
		mh := clamp(128.0 + out_h + rew_extra, 188.0, sh * 0.48)
		mx := (sw - mw) * 0.5
		my := sh - mh - 20.0
		ui_small_scroll(r, mx, my, mw, mh)

		ui_seal(r, mx + 18, my + 12, 28, '務')
		ui_text_ellipsis(r, mx + 54, my + 12, 1.48, pal.cinnabar, speaker, mw - 80.0)
		ui_text_ellipsis(r, mx + 54, my + 34, 1.08, pal.muted, ev.title, mw - 80.0)
		ui_brush(r, mx + 20, my + 54, mw - 40, 2, {pal.ink.r, pal.ink.g, pal.ink.b, 0.72})

		ui_text_wrapped(r, mx + 28, my + 64, out_scale, pal.ink, outcome_body, mw - 56.0)

		if len(reward_summary) > 0 {
			ry := my + 64.0 + out_h + 12.0
			ui_card(r, mx + 28, ry, mw - 56, 30, pal.amber, 1.25)
			ui_text_centered(r, mid_x, ry + 7, 1.22, pal.amber, reward_summary)
		}

		if g.dialogue_lock_timer <= 0.0 {
			hint := "[SPACE / CLICK] Finish"
			pulse := 0.78 + 0.22 * (0.5 + 0.5 * math.sin(g.elapsed_time * 3.8))
			hw := ui_measure(r, 1.22, hint)
			bw := hw + 26.0
			bh: f32 = 24.0
			bx := mx + mw - 24.0 - bw
			by := my + mh - 36.0
			ui_card(r, bx, by, bw, bh, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse}, 1.15)
			ui_diamond(r, bx + 9.0, by + bh * 0.5, 2.8, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse})
			ui_text(r, bx + 17.0, by + 5.0, 1.22, {pal.ink.r, pal.ink.g, pal.ink.b, pulse}, hint)
		} else {
			dots := "..."
			dw := ui_measure(r, 1.28, dots)
			ui_text(r, mx + mw - 28.0 - dw, my + mh - 32.0, 1.28, pal.muted, dots)
		}
		return
	}

	// STAGE 0: Traveler's Spoken Opening Greeting
	if g.event_dialogue_stage == 0 {
		open_line := (len(ev.opening_line) > 0) ? ev.opening_line : ev.body
		line_txt := fmt.tprintf("\"%s\"", open_line)
		open_scale: f32 = 1.40
		open_h := f32(max(count_wrapped_lines(r, line_txt, open_scale, mw - 56.0), 1)) * (ui_text_px_size(open_scale) * 1.22)
		mh := clamp(122.0 + open_h, 168.0, sh * 0.42)
		mx := (sw - mw) * 0.5
		my := sh - mh - 20.0
		ui_small_scroll(r, mx, my, mw, mh)

		ui_seal(r, mx + 18, my + 12, 28, '務')
		ui_text_ellipsis(r, mx + 54, my + 12, 1.48, pal.cinnabar, speaker, mw - 80.0)
		ui_text_ellipsis(r, mx + 54, my + 34, 1.08, pal.muted, ev.title, mw - 80.0)
		ui_brush(r, mx + 20, my + 54, mw - 40, 2, {pal.ink.r, pal.ink.g, pal.ink.b, 0.72})

		ui_text_wrapped(r, mx + 28, my + 66, open_scale, pal.ink, line_txt, mw - 56.0)

		ui_text(r, mx + 26, my + mh - 30, 1.10, pal.muted, "[ESC] Step Back")
		if g.dialogue_lock_timer <= 0.0 {
			hint := "[SPACE / CLICK] Listen"
			pulse := 0.78 + 0.22 * (0.5 + 0.5 * math.sin(g.elapsed_time * 3.8))
			hw := ui_measure(r, 1.22, hint)
			bw := hw + 26.0
			bh: f32 = 24.0
			bx := mx + mw - 24.0 - bw
			by := my + mh - 36.0
			ui_card(r, bx, by, bw, bh, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse}, 1.15)
			ui_diamond(r, bx + 9.0, by + bh * 0.5, 2.8, {pal.cinnabar.r, pal.cinnabar.g, pal.cinnabar.b, pulse})
			ui_text(r, bx + 17.0, by + 5.0, 1.22, {pal.ink.r, pal.ink.g, pal.ink.b, pulse}, hint)
		} else {
			dots := "..."
			dw := ui_measure(r, 1.28, dots)
			ui_text(r, mx + mw - 28.0 - dw, my + mh - 32.0, 1.28, pal.muted, dots)
		}
		return
	}

	// STAGE 1: Traveler's Plea & Two Single-Key Responses ([1] / [2])
	gap: f32 = 16.0
	card_w := (mw - 52.0 - gap) * 0.5
	inner_cw := card_w - 28.0

	body_scale: f32 = 1.32
	lbl_scale: f32 = 1.24
	del_scale: f32 = 1.14

	lbl_a := fmt.tprintf("[1] %s", ev.opt_a_label)
	lbl_b := fmt.tprintf("[2] %s", ev.opt_b_label)
	delta_a := format_event_deltas(g, ev.opt_a_copper, ev.opt_a_yi, ev.opt_a_li, ev.opt_a_tea_id, ev.opt_a_tea_cups, ev.opt_a_cakes)
	delta_b := format_event_deltas(g, ev.opt_b_copper, ev.opt_b_yi, ev.opt_b_li, ev.opt_b_tea_id, ev.opt_b_tea_cups, ev.opt_b_cakes)
	if ev.id == "ev_tax_rumor" {
		delta_b = (delta_b == "No ledger change") ? "Rumor Insight" : fmt.tprintf("%s  Rumor Insight", delta_b)
	}
	can_a := ev.opt_a_copper >= 0 || g.merchant.copper >= -ev.opt_a_copper
	can_b := ev.opt_b_copper >= 0 || g.merchant.copper >= -ev.opt_b_copper

	body_h := f32(max(count_wrapped_lines(r, ev.body, body_scale, mw - 52.0), 1)) * (ui_text_px_size(body_scale) * 1.18)
	la_h := f32(max(count_wrapped_lines(r, lbl_a, lbl_scale, inner_cw), 1)) * (ui_text_px_size(lbl_scale) * 1.16)
	lb_h := f32(max(count_wrapped_lines(r, lbl_b, lbl_scale, inner_cw), 1)) * (ui_text_px_size(lbl_scale) * 1.16)
	da_h := f32(max(count_wrapped_lines(r, delta_a, del_scale, inner_cw), 1)) * (ui_text_px_size(del_scale) * 1.16)
	db_h := f32(max(count_wrapped_lines(r, delta_b, del_scale, inner_cw), 1)) * (ui_text_px_size(del_scale) * 1.16)
	warn_extra: f32 = (!can_a || !can_b) ? 18.0 : 0.0
	card_h := max(82.0, 12.0 + max(la_h, lb_h) + 8.0 + max(da_h, db_h) + warn_extra + 12.0)

	mh := clamp(70.0 + body_h + 14.0 + card_h + 36.0, 232.0, sh * 0.56)
	mx := (sw - mw) * 0.5
	my := sh - mh - 20.0
	ui_small_scroll(r, mx, my, mw, mh)

	ui_seal(r, mx + 18, my + 12, 28, '務')
	ui_text_ellipsis(r, mx + 54, my + 12, 1.48, pal.cinnabar, speaker, mw - 80.0)
	ui_text_ellipsis(r, mx + 54, my + 34, 1.08, pal.muted, ev.title, mw - 80.0)
	ui_brush(r, mx + 20, my + 54, mw - 40, 2, {pal.ink.r, pal.ink.g, pal.ink.b, 0.72})

	ui_text_wrapped(r, mx + 26, my + 62, body_scale, pal.ink, ev.body, mw - 52.0)

	cy := my + 66.0 + body_h + 12.0

	a_bd := can_a ? pal.jade : Vec4{pal.cinnabar.r * 0.75, pal.cinnabar.g * 0.75, pal.cinnabar.b * 0.75, 0.65}
	ui_card(r, mx + 26, cy, card_w, card_h, a_bd, can_a ? 1.1 : 0.4)
	ui_text_wrapped(r, mx + 38, cy + 12, lbl_scale, can_a ? pal.jade : pal.muted, lbl_a, inner_cw)
	ui_text_wrapped(r, mx + 38, cy + 12 + la_h + 6, del_scale, can_a ? pal.ink : pal.muted, delta_a, inner_cw)
	if !can_a {
		ui_text(r, mx + 38, cy + card_h - 20, 1.02, pal.cinnabar, fmt.tprintf("Need %dc (Have %dc)", -ev.opt_a_copper, g.merchant.copper))
	}
	ui_register_click(g, mx + 26, cy, card_w, card_h, .Key_Press, int(sdl.Scancode._1))

	rx := mx + 26 + card_w + gap
	b_bd := can_b ? pal.amber : Vec4{pal.cinnabar.r * 0.75, pal.cinnabar.g * 0.75, pal.cinnabar.b * 0.75, 0.65}
	ui_card(r, rx, cy, card_w, card_h, b_bd, can_b ? 1.1 : 0.4)
	ui_text_wrapped(r, rx + 12, cy + 12, lbl_scale, can_b ? pal.amber : pal.muted, lbl_b, inner_cw)
	ui_text_wrapped(r, rx + 12, cy + 12 + lb_h + 6, del_scale, can_b ? pal.ink : pal.muted, delta_b, inner_cw)
	if !can_b {
		ui_text(r, rx + 12, cy + card_h - 20, 1.02, pal.cinnabar, fmt.tprintf("Need %dc (Have %dc)", -ev.opt_b_copper, g.merchant.copper))
	}
	ui_register_click(g, rx, cy, card_w, card_h, .Key_Press, int(sdl.Scancode._2))

	footer := (g.dialogue_lock_timer > 0.0) ? "..." : "[1] / [2] OR CLICK RESPONSE  |  [ESC] Step Back"
	ui_text_centered(r, mid_x, my + mh - 24, 1.16, pal.muted, footer)
}

@(private)
map_toast_accent :: proc(raw_col: Vec4, pal: HUD_Palette) -> Vec4 {
	// Map bright toast color tags onto rich mineral pigments that read crisply on mulberry paper
	if raw_col.r > 0.72 && raw_col.g < 0.48 {
		return pal.cinnabar
	}
	if raw_col.g > 0.65 && raw_col.r < 0.55 {
		return pal.jade
	}
	if raw_col.r > 0.78 && raw_col.g > 0.56 && raw_col.b < 0.52 {
		return pal.amber
	}
	return pal.brass
}

@(private)
build_toasts :: proc(r: ^Renderer, g: ^Game_State, sw, sh: f32, pal: HUD_Palette) {
	// Floating torn-paper notification slips positioned to never obscure title calligraphy,
	// shop prices, secret discovery counts, or compact multi-seat brewing scrolls.
	stack := 0
	for offset in 1 ..= MAX_TOASTS {
		idx := (g.toast_head - offset + MAX_TOASTS * 2) % MAX_TOASTS
		t := g.toasts[idx]
		if t.timer <= 0 || t.text_len <= 0 {
			continue
		}
		dur := max(t.duration, 0.01)
		p := 1.0 - clamp(t.timer / dur, 0.0, 1.0)
		enter := smoothstep(0.0, 0.10, p)
		leave := 1.0 - smoothstep(0.74, 1.0, p)
		alpha := clamp(enter * leave, 0.0, 1.0)
		if alpha <= 0.02 {
			continue
		}

		msg := string(t.text_buf[:t.text_len])
		scale: f32 = 1.22
		tw := clamp(ui_measure(r, scale, msg) + 34.0, 136.0, min(330.0, sw - 32.0))
		th: f32 = 27.0
		accent := map_toast_accent(t.color, pal)

		tx := sw - tw - 16.0
		ty := 72.0 + f32(stack) * 34.0 + (1.0 - enter) * 6.0
		single_toast_only := false

		if g.mode == .Title_Screen {
			ty += 260.0
		} else if g.mode == .Tea_Shop_Menu {
			shop_my := max((sh - 446.0) * 0.5 - 4.0, 34.0)
			tx = (sw - tw) * 0.5
			ty = shop_my + 400.0 + (1.0 - enter) * 4.0
			single_toast_only = true
		} else if g.mode == .Secret_Inspect {
			tx = (sw - tw) * 0.5
			ty = sh - 34.0 + (1.0 - enter) * 4.0
			single_toast_only = true
		} else if g.mode == .Brewing_Counter {
			multi_seat_vis := g.merchant.stall_tier > .Biandan_Mat &&
				g.brew_phase != .Greeting &&
				g.brew_phase != .Dialogue_Hold &&
				occupied_seat_count(g) >= 2
			if multi_seat_vis && g.brew_phase == .Ready_To_Price && sh < 620.0 {
				p_card_w := min(clamp(sw - 356.0, 460.0, 600.0), sw - 32.0)
				p_card_x := (sw - p_card_w) * 0.5
				if p_card_x < 322.0 && sw >= 840.0 {
					p_card_x = min(322.0, sw - p_card_w - 16.0)
				}
				p_card_x = clamp(p_card_x, 16.0, max(16.0, sw - p_card_w - 16.0))
				tw = min(tw, max(p_card_x - 32.0, 110.0))
				tx = 16.0
				ty = 72.0 + f32(stack) * 34.0 + (1.0 - enter) * 6.0
			} else {
				tx = (sw - tw) * 0.5
				base_y: f32 = multi_seat_vis ? 104.0 : 76.0
				ty = base_y + f32(stack) * 34.0 + (1.0 - enter) * 6.0
			}
		}
		tx = clamp(tx, 16.0, max(16.0, sw - tw - 16.0))

		acc := Vec4{accent.r, accent.g, accent.b, alpha}
		ink := Vec4{pal.ink.r, pal.ink.g, pal.ink.b, alpha}

		ui_slip(r, tx, ty, tw, th, acc)
		ui_diamond(r, tx + 11, ty + th * 0.5, 3.0, acc)
		ui_text_ellipsis(r, tx + 21, ty + 6, scale, ink, msg, tw - 30.0)

		stack += 1
		if single_toast_only || stack >= 3 {
			break
		}
	}
}

@(private)
ui_rect :: proc(r: ^Renderer, x, y, w, h: f32, col: Vec4) {
	if w <= 0.0 || h <= 0.0 || len(r.ui_verts) + 6 > MAX_UI_VERTS { return }
	x0 := math.floor(x + 0.5)
	y0 := math.floor(y + 0.5)
	x1 := math.floor(x + w + 0.5)
	y1 := math.floor(y + h + 0.5)
	if x1 <= x0 || y1 <= y0 { return }
	uv := r.font_sys.white_uv
	append(&r.ui_verts,
		VertexUI{{x0, y0}, uv, col, {}},
		VertexUI{{x1, y0}, uv, col, {}},
		VertexUI{{x1, y1}, uv, col, {}},
		VertexUI{{x0, y0}, uv, col, {}},
		VertexUI{{x1, y1}, uv, col, {}},
		VertexUI{{x0, y1}, uv, col, {}},
	)
}

@(private)
ui_diamond :: proc(r: ^Renderer, cx, cy, half_size: f32, col: Vec4) {
	if half_size <= 0.0 || len(r.ui_verts) + 6 > MAX_UI_VERTS {
		return
	}
	uv := r.font_sys.white_uv
	top := Vec2{cx, cy - half_size}
	rgt := Vec2{cx + half_size, cy}
	bot := Vec2{cx, cy + half_size}
	lft := Vec2{cx - half_size, cy}
	append(&r.ui_verts,
		VertexUI{top, uv, col, {}},
		VertexUI{rgt, uv, col, {}},
		VertexUI{bot, uv, col, {}},
		VertexUI{top, uv, col, {}},
		VertexUI{bot, uv, col, {}},
		VertexUI{lft, uv, col, {}},
	)
}

// Strict pure-ASCII normalization guard (font_ttf.odin covers ASCII 32..126 + '\n')
@(private)
ui_ascii_valid :: proc(text: string) -> bool {
	for i in 0 ..< len(text) {
		b := text[i]
		if b != '\n' && (b < 32 || b > 126) {
			return false
		}
	}
	return true
}

@(private)
ui_ascii_normalize :: proc(raw_text: string) -> string {
	if ui_ascii_valid(raw_text) {
		return raw_text
	}
	buf := make([dynamic]u8, 0, len(raw_text) + 8, context.temp_allocator)
	for ch in raw_text {
		if ch == '\n' || (ch >= 32 && ch <= 126) {
			append(&buf, u8(ch))
			continue
		}
		rep := "?"
		switch ch {
		case 0x00B7:                 rep = " | "
		case 0x2022, 0x2013, 0x2212: rep = "-"
		case 0x2014:                 rep = " -- "
		case 0x2018, 0x2019, 0x02BC: rep = "'"
		case 0x201C, 0x201D:         rep = "\""
		case 0x2026:                 rep = "..."
		case 0x00A0, '\t', '\r':     rep = " "
		case 0x2192:                 rep = "->"
		case 0x2190:                 rep = "<-"
		case 0x00D7:                 rep = "x"
		}
		for i in 0 ..< len(rep) {
			append(&buf, rep[i])
		}
	}
	return string(buf[:])
}

ui_text_px_size :: proc(scale: f32) -> f32 {
	return scale * 11.0
}

@(private)
ui_measure :: proc(r: ^Renderer, scale: f32, raw_text: string) -> f32 {
	text := ui_ascii_normalize(raw_text)
	return font_measure_text(&r.font_sys, text, ui_text_px_size(scale))
}

@(private)
ui_text :: proc(r: ^Renderer, x, y, scale: f32, col: Vec4, raw_text: string) {
	text := ui_ascii_normalize(raw_text)
	font_emit_text(&r.font_sys, &r.ui_verts, MAX_UI_VERTS, math.round(x), math.round(y), ui_text_px_size(scale), col, text)
}

@(private)
ui_text_ellipsis :: proc(r: ^Renderer, x, y, scale: f32, col: Vec4, raw_text: string, max_w: f32) {
	text := ui_ascii_normalize(raw_text)
	if len(text) == 0 || max_w <= 8.0 {
		return
	}
	if font_measure_text(&r.font_sys, text, ui_text_px_size(scale)) <= max_w {
		font_emit_text(&r.font_sys, &r.ui_verts, MAX_UI_VERTS, math.round(x), math.round(y), ui_text_px_size(scale), col, text)
		return
	}
	ell := "..."
	best := 0
	for i in 1 ..= len(text) {
		cand := fmt.tprintf("%s%s", text[:i], ell)
		if font_measure_text(&r.font_sys, cand, ui_text_px_size(scale)) <= max_w {
			best = i
		} else {
			break
		}
	}
	out := (best > 0) ? fmt.tprintf("%s%s", text[:best], ell) : ell
	font_emit_text(&r.font_sys, &r.ui_verts, MAX_UI_VERTS, math.round(x), math.round(y), ui_text_px_size(scale), col, out)
}

@(private)
ui_circle :: proc(r: ^Renderer, cx, cy, rad: f32, segs: int, col: Vec4) {
	if segs < 3 || len(r.ui_verts) + segs * 3 > MAX_UI_VERTS { return }
	uv := r.font_sys.white_uv
	for i in 0 ..< segs {
		a0 := f32(i) / f32(segs) * math.TAU
		a1 := f32(i + 1) / f32(segs) * math.TAU
		append(&r.ui_verts,
			VertexUI{{cx, cy}, uv, col, {}},
			VertexUI{{cx + math.cos(a0) * rad, cy + math.sin(a0) * rad}, uv, col, {}},
			VertexUI{{cx + math.cos(a1) * rad, cy + math.sin(a1) * rad}, uv, col, {}},
		)
	}
}

@(private)
ui_ring :: proc(r: ^Renderer, cx, cy, r_in, r_out: f32, segs: int, col: Vec4) {
	if segs < 3 || len(r.ui_verts) + segs * 6 > MAX_UI_VERTS { return }
	uv := r.font_sys.white_uv
	for i in 0 ..< segs {
		a0 := f32(i) / f32(segs) * math.TAU
		a1 := f32(i + 1) / f32(segs) * math.TAU
		c0, s0 := math.cos(a0), math.sin(a0)
		c1, s1 := math.cos(a1), math.sin(a1)
		p0 := Vec2{cx + c0 * r_in,  cy + s0 * r_in}
		p1 := Vec2{cx + c0 * r_out, cy + s0 * r_out}
		p2 := Vec2{cx + c1 * r_out, cy + s1 * r_out}
		p3 := Vec2{cx + c1 * r_in,  cy + s1 * r_in}
		append(&r.ui_verts,
			VertexUI{p0, uv, col, {}},
			VertexUI{p1, uv, col, {}},
			VertexUI{p2, uv, col, {}},
			VertexUI{p0, uv, col, {}},
			VertexUI{p2, uv, col, {}},
			VertexUI{p3, uv, col, {}},
		)
	}
}

// Inked brass sun/moon medallion for the top-right day seal
@(private)
build_celestial_dial :: proc(r: ^Renderer, cx, cy, rad, day_time: f32, pal: HUD_Palette) {
	is_night := day_time >= 0.62
	ink_disc := Vec4{pal.ink.r, pal.ink.g, pal.ink.b, 0.90}
	sky_tint := is_night ? Vec4{0.14, 0.19, 0.31, 1.0} : ((day_time > 0.45 || day_time < 0.16) ? Vec4{0.86, 0.66, 0.50, 1.0} : Vec4{0.76, 0.82, 0.76, 1.0})
	sky_tint.r *= r.ui_light
	sky_tint.g *= r.ui_light
	sky_tint.b *= r.ui_light
	ui_circle(r, cx, cy, rad, 20, ink_disc)
	ui_circle(r, cx, cy, rad - 1.8, 20, sky_tint)
	// Faint inner orbital track + engraved brass outer bezel
	ui_ring(r, cx, cy, rad - 6.6, rad - 5.9, 20, {pal.brass.r, pal.brass.g, pal.brass.b, 0.45})
	ui_ring(r, cx, cy, rad - 1.5, rad, 20, pal.brass)
	// Horizon hairline + 4 cardinal brass ticks
	ui_rect(r, cx - rad + 2.5, cy - 0.5, (rad - 2.5) * 2.0, 1.0, {pal.brass.r, pal.brass.g, pal.brass.b, 0.55})
	ui_rect(r, cx - 0.5, cy - rad + 1.5, 1.0, 2.5, pal.brass)
	ui_rect(r, cx - 0.5, cy + rad - 4.0, 1.0, 2.5, pal.brass)
	ui_rect(r, cx - rad + 1.5, cy - 0.5, 2.5, 1.0, pal.brass)
	ui_rect(r, cx + rad - 4.0, cy - 0.5, 2.5, 1.0, pal.brass)

	// Orbiting red sun (as on a painted scroll) or pale crescent moon
	ang := day_time * math.TAU - math.PI
	orbit_r := rad - 6.0
	ox := cx + math.cos(ang) * orbit_r
	oy := cy + math.sin(ang) * orbit_r
	if is_night {
		moon_col := Vec4{0.93 * r.ui_light, 0.90 * r.ui_light, 0.78 * r.ui_light, 1.0}
		ui_circle(r, ox, oy, 3.8, 12, moon_col)
		ui_circle(r, ox + 1.6, oy - 0.9, 3.1, 12, sky_tint)
	} else {
		ui_circle(r, ox, oy, 3.8, 14, UI_CINNABAR)
	}
	ui_circle(r, cx, cy, 1.2, 8, pal.brass)
}

@(private)
ui_text_centered :: proc(r: ^Renderer, center_x, y, scale: f32, col: Vec4, raw_text: string) {
	tw := ui_measure(r, scale, raw_text)
	ui_text(r, center_x - tw * 0.5, y, scale, col, raw_text)
}

@(private)
next_wrapped_line :: proc(r: ^Renderer, text: string, start: int, scale, max_w: f32) -> (line_end, next_start: int) {
	n := len(text)
	i := start
	for i < n && text[i] == ' ' {
		i += 1
	}
	if i >= n {
		return n, n
	}
	if text[i] == '\n' {
		return i, i + 1
	}

	eff_w := max(max_w, 24.0)
	cur_start := i
	last_fit_end := i
	for i < n {
		if text[i] == '\n' {
			if last_fit_end > cur_start {
				return last_fit_end, i + 1
			}
			return i, i + 1
		}
		sp_end := i
		for sp_end < n && text[sp_end] == ' ' {
			sp_end += 1
		}
		if sp_end >= n || text[sp_end] == '\n' {
			next_s := (sp_end < n && text[sp_end] == '\n') ? sp_end + 1 : n
			return last_fit_end, next_s
		}
		w_end := sp_end
		for w_end < n && text[w_end] != ' ' && text[w_end] != '\n' {
			w_end += 1
		}
		cand := text[cur_start:w_end]
		if font_measure_text(&r.font_sys, cand, ui_text_px_size(scale)) <= eff_w {
			last_fit_end = w_end
			i = w_end
			continue
		}
		if last_fit_end > cur_start {
			return last_fit_end, sp_end
		}
		best := sp_end
		for bi in (sp_end + 1) ..= w_end {
			if font_measure_text(&r.font_sys, text[sp_end:bi], ui_text_px_size(scale)) <= eff_w {
				best = bi
			} else {
				break
			}
		}
		if best <= sp_end {
			best = min(sp_end + 1, w_end)
		}
		return best, best
	}
	return max(last_fit_end, cur_start), n
}

@(private)
count_wrapped_lines :: proc(r: ^Renderer, raw_text: string, scale, max_w: f32) -> int {
	text := ui_ascii_normalize(raw_text)
	if len(text) == 0 {
		return 0
	}
	start := 0
	lines := 0
	for start < len(text) {
		_, next_start := next_wrapped_line(r, text, start, scale, max_w)
		lines += 1
		if next_start <= start {
			break
		}
		start = next_start
	}
	return max(lines, 1)
}

@(private)
ui_text_wrapped :: proc(r: ^Renderer, x, y, scale: f32, col: Vec4, raw_text: string, max_w: f32) {
	text := ui_ascii_normalize(raw_text)
	if len(text) == 0 {
		return
	}
	line_adv := ui_text_px_size(scale) * 1.18
	start := 0
	line_y := y
	for start < len(text) {
		ls := start
		for ls < len(text) && text[ls] == ' ' {
			ls += 1
		}
		line_end, next_start := next_wrapped_line(r, text, start, scale, max_w)
		if line_end > ls {
			font_emit_text(&r.font_sys, &r.ui_verts, MAX_UI_VERTS, math.round(x), math.round(line_y), ui_text_px_size(scale), col, text[ls:line_end])
		}
		line_y += line_adv
		if next_start <= start {
			break
		}
		start = next_start
	}
}

// =========================================================================
// 3D MATRIX MATH (Right-Handed Y-Up, Direct3D [0, 1] Clip Depth)
// =========================================================================
mat4_identity :: proc() -> Mat4 {
	return Mat4{
		1, 0, 0, 0,
		0, 1, 0, 0,
		0, 0, 1, 0,
		0, 0, 0, 1,
	}
}

ortho_zo_rh :: proc(left, right, bottom, top, near, far: f32) -> Mat4 {
	m: Mat4
	m[0, 0] = 2.0 / (right - left)
	m[1, 1] = 2.0 / (top - bottom)
	m[2, 2] = 1.0 / (near - far)
	m[0, 3] = -(right + left) / (right - left)
	m[1, 3] = -(top + bottom) / (top - bottom)
	m[2, 3] = near / (near - far)
	m[3, 3] = 1.0
	return m
}

perspective_zo_rh :: proc(fovy, aspect, near, far: f32) -> Mat4 {
	f := 1.0 / math.tan(fovy * 0.5)
	m: Mat4
	m[0, 0] = f / aspect
	m[1, 1] = f
	m[2, 2] = far / (near - far)
	m[2, 3] = (near * far) / (near - far)
	m[3, 2] = -1.0
	return m
}

look_at_rh :: proc(eye, target, up: Vec3) -> Mat4 {
	f := vec3_norm(target - eye)
	s := vec3_norm(vec3_cross(f, up))
	u := vec3_cross(s, f)

	m := mat4_identity()
	m[0, 0] = s.x;  m[0, 1] = s.y;  m[0, 2] = s.z;  m[0, 3] = -vec3_dot(s, eye)
	m[1, 0] = u.x;  m[1, 1] = u.y;  m[1, 2] = u.z;  m[1, 3] = -vec3_dot(u, eye)
	m[2, 0] = -f.x; m[2, 1] = -f.y; m[2, 2] = -f.z; m[2, 3] =  vec3_dot(f, eye)
	return m
}

@(private)
vec3_dot :: proc(a, b: Vec3) -> f32 {
	return a.x * b.x + a.y * b.y + a.z * b.z
}

mat4_trs :: proc(pos: Vec3, rx, ry: f32, scale: Vec3) -> Mat4 {
	cy, sy := math.cos(ry), math.sin(ry)
	cx, sx := math.cos(rx), math.sin(rx)
	// R_y * R_x * S + T
	r_y := Mat4{
		 cy, 0, sy, 0,
		  0, 1,  0, 0,
		-sy, 0, cy, 0,
		  0, 0,  0, 1,
	}
	r_x := Mat4{
		1,  0,   0, 0,
		0, cx, -sx, 0,
		0, sx,  cx, 0,
		0,  0,   0, 1,
	}
	sc := Mat4{
		scale.x, 0, 0, 0,
		0, scale.y, 0, 0,
		0, 0, scale.z, 0,
		0, 0, 0, 1,
	}
	m := r_y * r_x * sc
	m[0, 3] = pos.x
	m[1, 3] = pos.y
	m[2, 3] = pos.z
	return m
}

mat4_rot_z :: proc(rz: f32) -> Mat4 {
	c, s := math.cos(rz), math.sin(rz)
	return Mat4{
		c, -s, 0, 0,
		s,  c, 0, 0,
		0,  0, 1, 0,
		0,  0, 0, 1,
	}
}
