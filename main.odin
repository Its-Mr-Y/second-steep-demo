package tea_merchant

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import sdl "vendor:sdl3"

RELEASE_BUILD :: #config(RELEASE_BUILD, false)

@(private = "file")
make_unique_screenshot_path :: proc(allocator := context.temp_allocator) -> string {
	now := time.now()
	year, month, day := time.date(now)
	hour, minute, second := time.clock_from_time(now)
	base := fmt.tprintf("screenshot_%04d%02d%02d_%02d%02d%02d", year, int(month), day, hour, minute, second)
	cand := fmt.aprintf("%s.png", base, allocator = allocator)
	if !os.exists(cand) {
		return cand
	}
	for suffix := 1; suffix < 10000; suffix += 1 {
		next := fmt.aprintf("%s_%d.png", base, suffix, allocator = allocator)
		if !os.exists(next) {
			return next
		}
	}
	return fmt.aprintf("%s_%d.png", base, sdl.GetTicks(), allocator = allocator)
}

@(private = "file")
cancel_active_mouse_pour :: proc(g: ^Game_State, lmb_down: bool) {
	if lmb_down && g.mode == .Brewing_Counter && g.brew_phase == .Pouring {
		g.brew_phase = .Idle
		g.brew_progress = 0.0
		g.cup_fill = 0.0
		g.pour_tilt = 0.0
		g.pour_arm_gate = true
	}
}

@(private = "file")
run :: proc() -> int {
	if !sdl.Init({.VIDEO, .AUDIO}) {
		fmt.eprintln("SDL Init failed:", sdl.GetError())
		return 1
	}
	defer sdl.Quit()

	// Preserve any caller-relative --capture-dir before normalizing CWD to the executable folder
	// so shaders/compiled/*.dxil, data/*.json, fonts, and save.json resolve from any launch directory.
	raw_capture_dir := ""
	for i := 1; i < len(os.args); i += 1 {
		if os.args[i] == "--capture-dir" {
			if i + 1 >= len(os.args) || len(strings.trim_space(os.args[i + 1])) == 0 {
				fmt.eprintln("Error: --capture-dir requires a non-empty directory path")
				return 1
			}
			raw_capture_dir = os.args[i + 1]
			i += 1
		}
	}

	capture_dir := ""
	if len(raw_capture_dir) > 0 {
		abs_dir, abs_err := filepath.abs(raw_capture_dir, context.temp_allocator)
		if abs_err != nil {
			fmt.eprintln("Error: failed to resolve --capture-dir:", raw_capture_dir, abs_err)
			return 1
		}
		capture_dir = strings.clone(abs_dir)
	}
	defer if len(capture_dir) > 0 { delete(capture_dir) }

	base := sdl.GetBasePath()
	if base == nil {
		fmt.eprintln("SDL_GetBasePath failed:", sdl.GetError())
		return 1
	}
	base_str := string(base)
	if len(base_str) == 0 {
		fmt.eprintln("SDL_GetBasePath returned an empty path")
		return 1
	}
	if cwd_err := os.set_working_directory(base_str); cwd_err != nil {
		fmt.eprintln("Failed to set working directory to base path:", base_str, cwd_err)
		return 1
	}

	window := sdl.CreateWindow("Second Steep — Act I Demo", 1280, 720, {.RESIZABLE, .HIGH_PIXEL_DENSITY})
	if window == nil {
		fmt.eprintln("Window failed:", sdl.GetError())
		return 1
	}
	defer sdl.DestroyWindow(window)
	_ = sdl.SetWindowMinimumSize(window, 800, 520)

	// Ask SDL3 for a GPU device that accepts DXIL (Direct3D 12) shaders.
	gpu := sdl.CreateGPUDevice({.DXIL}, !RELEASE_BUILD, nil)
	if gpu == nil {
		fmt.eprintln("GPU Device failed:", sdl.GetError())
		return 1
	}
	defer sdl.DestroyGPUDevice(gpu)

	if !sdl.ClaimWindowForGPUDevice(gpu, window) {
		fmt.eprintln("ClaimWindow failed:", sdl.GetError())
		return 1
	}
	defer sdl.ReleaseWindowFromGPUDevice(gpu, window)

	fmt.println("GPU driver ready:", sdl.GetGPUDeviceDriver(gpu))

	audio: Audio_State
	audio_init(&audio)
	defer audio_shutdown(&audio)

	game: Game_State
	init_game_state(&game)
	defer destroy_game_data(&game)

	audio_set_volume(&audio, game.settings.audio_volume)
	if game.settings.fullscreen {
		if !sdl.SetWindowFullscreen(window, true) {
			fmt.eprintln("SetWindowFullscreen(startup) failed:", sdl.GetError())
			game.settings.fullscreen = false
		}
	}

	renderer: Renderer
	defer renderer_shutdown(&renderer)
	if !renderer_init(&renderer, gpu, window, &game) {
		return 1
	}

	if len(capture_dir) > 0 {
		run_visual_capture_tour(&renderer, &game, capture_dir)
		return 0
	}

	last_ticks := sdl.GetTicksNS()
	running := true
	minimized := false
	lmb_down := false
	orbit_lmb := false
	orbit_rmb := false
	pending_shot := false

	for running {
		now := sdl.GetTicksNS()
		dt := min(f32(now - last_ticks) / 1e9, 0.05)
		last_ticks = now

		event: sdl.Event
		for sdl.PollEvent(&event) {
			#partial switch event.type {
			case .QUIT:
				running = false

			case .KEY_DOWN:
				if event.key.scancode == .F12 && !event.key.repeat {
					pending_shot = true
				} else if event.key.scancode == .F11 && !event.key.repeat {
					target_fs := game.wants_fullscreen_toggle ? !game.settings.fullscreen : !(.FULLSCREEN in sdl.GetWindowFlags(window))
					game.wants_fullscreen_toggle = false
					if sdl.SetWindowFullscreen(window, target_fs) {
						game.settings.fullscreen = target_fs
						if save_settings_only(&game) {
							game.settings_dirty = false
						} else {
							game.settings_dirty = true
							push_toast(&game, "SETTINGS SAVE FAILED", TOAST_CINNABAR, 2.2)
						}
						push_toast(&game, game.settings.fullscreen ? "FULLSCREEN ON" : "FULLSCREEN OFF", TOAST_BRASS, 1.8)
						audio_play_chime(&audio, 523.25)
					} else {
						game.settings.fullscreen = .FULLSCREEN in sdl.GetWindowFlags(window)
						if save_settings_only(&game) {
							game.settings_dirty = false
						} else {
							game.settings_dirty = true
						}
						push_toast(&game, "FULLSCREEN TOGGLE FAILED", TOAST_CINNABAR, 2.0)
					}
				} else if event.key.scancode == .ESCAPE && !event.key.repeat {
					switch game.mode {
					case .Title_Screen:
						running = false
					case .Exploring:
						open_pause_menu(&game, &audio)
						lmb_down = false
						orbit_lmb = false
						orbit_rmb = false
						game.mouse_dragging = false
					case .Opening_Dilemma:
						if game.dialogue_lock_timer <= 0.0 {
							game.mode = .Title_Screen
							game.subtitle_timer = 0.0
							audio_play_chime(&audio, 329.63)
						}
						lmb_down = false
						orbit_lmb = false
						orbit_rmb = false
						game.mouse_dragging = false
					case .Stall_Confirm, .Brewing_Counter, .Tea_Shop_Menu, .Secret_Inspect, .Demo_Ending, .Tax_Confrontation, .Pause_Menu, .Travel_Journal, .Roadside_Event:
						handle_key_down(&game, &audio, .ESCAPE)
						lmb_down = false
						orbit_lmb = false
						orbit_rmb = false
						game.mouse_dragging = false
					case .Night_Reflection:
						if game.dialogue_lock_timer <= 0.0 {
							wake_next_day(&game, &audio)
						}
						lmb_down = false
						orbit_lmb = false
						orbit_rmb = false
						game.mouse_dragging = false
					}
				} else if !event.key.repeat {
					handle_key_down(&game, &audio, event.key.scancode)
					if game.mode != .Brewing_Counter {
						lmb_down = false
					}
					if game.mode != .Exploring {
						orbit_lmb = false
						orbit_rmb = false
						game.mouse_dragging = false
					}
				}

			case .WINDOW_MINIMIZED:
				cancel_active_mouse_pour(&game, lmb_down)
				minimized = true
				lmb_down = false
				orbit_lmb = false
				orbit_rmb = false
				game.mouse_dragging = false
				audio_set_volume(&audio, 0.0)

			case .WINDOW_RESTORED:
				minimized = false
				last_ticks = sdl.GetTicksNS()
				audio_set_volume(&audio, game.settings.audio_volume)

			case .WINDOW_FOCUS_LOST:
				cancel_active_mouse_pour(&game, lmb_down)
				lmb_down = false
				orbit_lmb = false
				orbit_rmb = false
				game.mouse_dragging = false

			case .MOUSE_BUTTON_DOWN:
				click_consumed := false
				if event.button.button == 1 {
					ww, wh, pw, ph: i32
					_ = sdl.GetWindowSize(window, &ww, &wh)
					_ = sdl.GetWindowSizeInPixels(window, &pw, &ph)
					sx: f32 = (ww > 0 && pw > 0) ? (f32(pw) / f32(ww)) : 1.0
					sy: f32 = (wh > 0 && ph > 0) ? (f32(ph) / f32(wh)) : 1.0
					click_consumed = handle_ui_click_zones(&game, &audio, event.button.x * sx, event.button.y * sy)
					if !click_consumed {
						click_consumed = handle_screen_click(&game, &audio)
					}
				}
				if click_consumed {
					lmb_down = false
					orbit_lmb = false
					orbit_rmb = false
					game.mouse_dragging = false
				} else {
					if event.button.button == 1 && game.mode == .Brewing_Counter {
						lmb_down = true
					}
					if event.button.button == 1 && game.mode == .Exploring {
						orbit_lmb = true
					}
					if event.button.button == 3 && game.mode == .Exploring {
						orbit_rmb = true
					}
					game.mouse_dragging = orbit_lmb || orbit_rmb
				}

			case .MOUSE_BUTTON_UP:
				if event.button.button == 1 {
					lmb_down = false
					orbit_lmb = false
				}
				if event.button.button == 3 {
					orbit_rmb = false
				}
				game.mouse_dragging = orbit_lmb || orbit_rmb

			case .MOUSE_MOTION:
				sens := game.settings.mouse_sens
				if sens <= 0.001 {
					sens = 1.0
				}
				y_sign: f32 = game.settings.invert_y ? -1.0 : 1.0
				if game.mouse_dragging && game.mode == .Exploring {
					game.cam_yaw -= event.motion.xrel * 0.0055 * sens
					game.cam_pitch = clamp(game.cam_pitch + event.motion.yrel * 0.0045 * sens * y_sign, -0.65, 1.15)
				} else if game.mode == .Brewing_Counter && !lmb_down && game.brew_phase != .Pouring {
					game.fp_look_yaw = clamp(game.fp_look_yaw - event.motion.xrel * 0.0022 * sens, -0.36, 0.36)
					game.fp_look_pitch = clamp(game.fp_look_pitch - event.motion.yrel * 0.0018 * sens * y_sign, -0.18, 0.06)
				}
			}

			if !running || game.wants_quit {
				running = false
				break
			}
		}

		if !running || game.wants_quit {
			break
		}

		if minimized {
			sdl.Delay(16)
			free_all(context.temp_allocator)
			continue
		}

		keys := sdl.GetKeyboardState(nil)
		update_game(&game, &audio, dt, keys, lmb_down)
		if game.mode != .Brewing_Counter {
			lmb_down = false
		}
		if game.mode != .Exploring {
			orbit_lmb = false
			orbit_rmb = false
			game.mouse_dragging = false
		}

		if game.wants_fullscreen_toggle {
			game.wants_fullscreen_toggle = false
			if sdl.SetWindowFullscreen(window, game.settings.fullscreen) {
				if save_settings_only(&game) {
					game.settings_dirty = false
				} else {
					game.settings_dirty = true
					push_toast(&game, "SETTINGS SAVE FAILED", TOAST_CINNABAR, 2.2)
				}
				push_toast(&game, game.settings.fullscreen ? "FULLSCREEN ON" : "FULLSCREEN OFF", TOAST_BRASS, 1.8)
				audio_play_chime(&audio, 523.25)
			} else {
				game.settings.fullscreen = .FULLSCREEN in sdl.GetWindowFlags(window)
				if save_settings_only(&game) {
					game.settings_dirty = false
				} else {
					game.settings_dirty = true
				}
				push_toast(&game, "FULLSCREEN TOGGLE FAILED", TOAST_CINNABAR, 2.0)
			}
		}
		if game.wants_quit {
			running = false
			break
		}

		shot_path := ""
		if pending_shot {
			shot_path = make_unique_screenshot_path(context.temp_allocator)
		}
		shot_ok := renderer_draw_frame(&renderer, &game, shot_path)
		if pending_shot {
			if shot_ok {
				push_toast(&game, "SCREENSHOT SAVED", TOAST_JADE, 1.8)
			} else {
				push_toast(&game, "SCREENSHOT FAILED", TOAST_CINNABAR, 2.0)
			}
			pending_shot = false
		}
		free_all(context.temp_allocator)
	}
	return 0
}

main :: proc() {
	os.exit(run())
}
