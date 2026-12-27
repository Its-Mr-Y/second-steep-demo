package tea_merchant

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:sync"
import "core:time"

SAVE_FILE_PATH     :: "save.json"
SETTINGS_FILE_PATH :: "settings.json"
SETTINGS_LOCK_PATH :: "settings.json.lock"
SAVE_VERSION       :: 1

// Optional thread-local directory prefix used by tests to isolate file I/O without mutating process CWD.
@(private)
@(thread_local)
save_dir_override: string

@(private)
resolve_save_path :: proc(filename: string) -> string {
	if len(save_dir_override) == 0 {
		return filename
	}
	return fmt.tprintf("%s/%s", save_dir_override, filename)
}

Save_Data :: struct {
	version:              int,
	day_number:           int,
	day_time:             f32,
	weather:              int,
	merchant_pos:         [3]f32,
	merchant_yaw:         f32,
	copper:               int,
	water_cups:           int,
	max_water_cups:       int,
	fatigue:              f32,
	yi:                   int,
	li:                   int,
	tea_stock:            [16]int,
	selected_tea:         int,
	cake_stock:           int,
	stall_tier:           int,
	vessel_tier:          int,
	total_cups_brewed:    int,
	second_steeps_served: int,
	wild_plucked_today:   bool,
	secrets_found:            int,
	discovered_secrets:       [8]bool,
	credit_rep_applied_today: bool,
	rumor_insight:            bool,
	heard_rumors:             [32]bool,
	first_cup:                First_Cup_Memory,
	last_event_day:           int,
	seen_events:              [32]bool,
	tax_bribed_today:         bool,
	tax_confronted_today:     bool,
	served_today:             int,
	free_today:               int,
	gouged_today:             int,
	earned_today:             int,
	companions:               [NUM_COMPANIONS]Companion_Memory,
	analects_notes_unlocked:  [32]bool,
	teas_tasted:              [16]bool,
	lin_cheng_mercy:          bool,
	settings:                 User_Settings,
	onboarding:               Onboarding_Flags,
}

@(private)
sanitize_f32 :: proc(v, fallback: f32) -> f32 {
	if math.is_nan(v) || math.is_inf(v) {
		return fallback
	}
	return v
}

@(private)
wrap_angle_pi :: proc(a: f32) -> f32 {
	if math.is_nan(a) || math.is_inf(a) {
		return 0.0
	}
	return math.remainder(a, math.TAU)
}

@(private = "file")
atomic_tmp_seq: u64

@(private)
write_file_atomic :: proc(path: string, data: []u8) -> bool {
	seq := sync.atomic_add(&atomic_tmp_seq, 1)
	tmp := fmt.tprintf("%s.%d.%d.tmp", path, os.get_pid(), seq)
	if err := os.write_entire_file(tmp, data); err != nil {
		fmt.eprintln("write_file_atomic: failed to write", tmp, ":", err)
		return false
	}
	if err := os.rename(tmp, path); err != nil {
		_ = os.remove(tmp)
		fmt.eprintln("write_file_atomic: failed to rename", tmp, "->", path, ":", err)
		return false
	}
	return true
}

@(private)
acquire_settings_lock :: proc() -> (string, bool) {
	lock_path := resolve_save_path(SETTINGS_LOCK_PATH)
	for _ in 0 ..< 200 {
		lf, err := os.open(lock_path, {.Write, .Create, .Excl}, os.Permissions_Read_Write_All)
		if err == nil {
			_ = os.close(lf)
			return lock_path, true
		}
		if err != .Exist {
			fmt.eprintln("acquire_settings_lock: failed to create", lock_path, ":", err)
			return "", false
		}
		if info, stat_err := os.stat(lock_path, context.temp_allocator); stat_err == nil {
			if time.since(info.modification_time) > 10 * time.Second {
				_ = os.remove(lock_path)
				continue
			}
		}
		time.sleep(5 * time.Millisecond)
	}
	fmt.eprintln("acquire_settings_lock: timed out waiting for", lock_path)
	return "", false
}

@(private)
default_user_settings :: proc() -> User_Settings {
	return User_Settings{
		shader_style = int(Shader_Style.Shan_Shui),
		audio_volume = 0.85,
		mouse_sens   = 1.0,
		fullscreen   = false,
		invert_y     = false,
	}
}

@(private)
sanitize_user_settings :: proc(s: User_Settings) -> User_Settings {
	out := s
	out.shader_style = clamp(out.shader_style, int(min(Shader_Style)), int(max(Shader_Style)))
	out.audio_volume = clamp(sanitize_f32(out.audio_volume, 0.85), 0.0, 1.0)
	sens := sanitize_f32(out.mouse_sens, 1.0)
	if sens <= 0.0001 {
		out.mouse_sens = 1.0
	} else {
		out.mouse_sens = clamp(sens, 0.4, 2.0)
	}
	return out
}

save_file_exists :: proc() -> bool {
	return os.exists(resolve_save_path(SAVE_FILE_PATH))
}

save_game :: proc(g: ^Game_State) -> bool {
	sd := Save_Data{
		version              = SAVE_VERSION,
		day_number           = max(g.day_number, 1),
		day_time             = clamp(sanitize_f32(g.day_time, 0.12), 0.0, 1.0),
		weather              = clamp(int(g.weather), int(min(Weather_Kind)), int(max(Weather_Kind))),
		merchant_pos         = [3]f32{
			clamp(sanitize_f32(g.merchant.pos.x, 0.0), -26.0, 26.0),
			sanitize_f32(g.merchant.pos.y, 0.0),
			clamp(sanitize_f32(g.merchant.pos.z, 0.0), -42.0, 42.0),
		},
		merchant_yaw         = wrap_angle_pi(g.merchant.yaw),
		copper               = max(g.merchant.copper, 0),
		water_cups           = clamp(g.merchant.water_cups, 0, max(g.merchant.max_water_cups, 1)),
		max_water_cups       = max(g.merchant.max_water_cups, 1),
		fatigue              = clamp(sanitize_f32(g.merchant.fatigue, 0.0), 0.0, 1.0),
		yi                   = g.merchant.yi,
		li                   = g.merchant.li,
		tea_stock            = g.merchant.tea_stock,
		selected_tea         = clamp(g.merchant.selected_tea, 0, max(len(g.teas) - 1, 0)),
		cake_stock           = max(g.merchant.cake_stock, 0),
		stall_tier           = int(g.merchant.stall_tier),
		vessel_tier          = int(g.merchant.vessel_tier),
		total_cups_brewed    = max(g.total_cups_brewed, 0),
		second_steeps_served = max(g.merchant.second_steeps_served, 0),
		wild_plucked_today       = g.merchant.wild_plucked_today,
		secrets_found            = max(g.secrets_found, 0),
		credit_rep_applied_today = g.merchant.credit_rep_applied_today,
		rumor_insight            = g.rumor_insight,
		heard_rumors             = g.heard_rumors,
		first_cup                = g.first_cup,
		last_event_day           = g.last_event_day,
		seen_events              = g.seen_events,
		tax_bribed_today         = g.tax_clerk.bribed_today,
		tax_confronted_today     = g.tax_clerk.confronted_today,
		served_today             = max(g.merchant.served_today, 0),
		free_today               = max(g.merchant.free_today, 0),
		gouged_today             = max(g.merchant.gouged_today, 0),
		earned_today             = max(g.merchant.earned_today, 0),
		analects_notes_unlocked  = g.analects_notes_unlocked,
		teas_tasted              = g.teas_tasted,
		lin_cheng_mercy          = g.lin_cheng_mercy,
		settings                 = sanitize_user_settings(g.settings),
		onboarding               = g.onboarding,
	}

	max_tea_idx := max(len(g.teas) - 1, 0)
	for i in 0..<NUM_COMPANIONS {
		cm := g.companions[i]
		cm.warmth          = clamp(cm.warmth, -5, 10)
		cm.cups_served     = max(cm.cups_served, 0)
		cm.second_steeps   = max(cm.second_steeps, 0)
		cm.free_cups_given = max(cm.free_cups_given, 0)
		cm.times_gouged    = max(cm.times_gouged, 0)
		cm.stage           = clamp(cm.stage, 0, 2)
		cm.fate            = clamp(cm.fate, 0, 3)
		if !cm.met || cm.last_tea_idx < 0 {
			cm.last_tea_idx = -1
		} else {
			cm.last_tea_idx = clamp(cm.last_tea_idx, 0, max_tea_idx)
		}
		sd.companions[i] = cm
	}

	discovered_count := 0
	for i in 0..<min(len(g.secrets), len(sd.discovered_secrets)) {
		if g.secrets[i].discovered {
			sd.discovered_secrets[i] = true
			discovered_count += 1
		}
	}
	if len(g.secrets) > 0 {
		sd.secrets_found = discovered_count
	}

	bytes, marshal_err := json.marshal(sd, {pretty = true}, context.temp_allocator)
	if marshal_err != nil {
		fmt.eprintln("save_game: failed to marshal save data:", marshal_err)
		return false
	}
	if !write_file_atomic(resolve_save_path(SAVE_FILE_PATH), bytes) {
		return false
	}

	g.has_saved_game = true
	return true
}

load_saved_game :: proc(g: ^Game_State) -> bool {
	save_path := resolve_save_path(SAVE_FILE_PATH)
	raw, err := os.read_entire_file(save_path, context.allocator)
	if err != nil {
		g.has_saved_game = save_file_exists()
		return false
	}
	defer delete(raw)

	sd := Save_Data{
		version        = -1,
		day_number     = 1,
		max_water_cups = 12,
		settings       = default_user_settings(),
	}
	for i in 0..<NUM_COMPANIONS {
		sd.companions[i].last_tea_idx = -1
	}
	if unmarshal_err := json.unmarshal(raw, &sd, spec = .JSON, allocator = context.temp_allocator); unmarshal_err != nil {
		fmt.eprintln("load_saved_game: failed to parse", save_path, ":", unmarshal_err)
		return false
	}
	if sd.version != SAVE_VERSION {
		fmt.eprintln("load_saved_game: unsupported save version:", sd.version)
		return false
	}

	max_tea_idx := max(len(g.teas) - 1, 0)

	g.day_number = max(sd.day_number, 1)
	g.day_time   = clamp(sanitize_f32(sd.day_time, 0.12), 0.0, 1.0)
	g.weather    = Weather_Kind(clamp(sd.weather, int(min(Weather_Kind)), int(max(Weather_Kind))))

	mx := clamp(sanitize_f32(sd.merchant_pos[0], 0.0), -26.0, 26.0)
	mz := clamp(sanitize_f32(sd.merchant_pos[2], 0.0), -42.0, 42.0)
	g.merchant.pos                  = Vec3{mx, terrain_height(mx, mz), mz}
	g.merchant.yaw                  = wrap_angle_pi(sd.merchant_yaw)
	g.merchant.copper               = max(sd.copper, 0)
	g.merchant.max_water_cups       = max(sd.max_water_cups, 1)
	g.merchant.water_cups           = clamp(sd.water_cups, 0, g.merchant.max_water_cups)
	g.merchant.fatigue              = clamp(sanitize_f32(sd.fatigue, 0.0), 0.0, 1.0)
	g.merchant.yi                   = sd.yi
	g.merchant.li                   = sd.li
	for i in 0..<len(g.merchant.tea_stock) {
		g.merchant.tea_stock[i] = max(sd.tea_stock[i], 0)
	}
	g.merchant.selected_tea         = clamp(sd.selected_tea, 0, max_tea_idx)
	g.merchant.cake_stock           = max(sd.cake_stock, 0)
	g.merchant.stall_tier           = Stall_Tier(clamp(sd.stall_tier, int(min(Stall_Tier)), int(max(Stall_Tier))))
	g.merchant.vessel_tier          = Vessel_Tier(clamp(sd.vessel_tier, int(min(Vessel_Tier)), int(max(Vessel_Tier))))
	g.total_cups_brewed             = max(sd.total_cups_brewed, 0)
	g.merchant.second_steeps_served = max(sd.second_steeps_served, 0)
	g.merchant.wild_plucked_today   = sd.wild_plucked_today

	discovered_count := 0
	for i in 0..<len(g.secrets) {
		if i < len(sd.discovered_secrets) {
			g.secrets[i].discovered = sd.discovered_secrets[i]
		} else {
			g.secrets[i].discovered = false
		}
		if g.secrets[i].discovered {
			discovered_count += 1
		}
	}
	if len(g.secrets) > 0 {
		g.secrets_found = discovered_count
	} else {
		g.secrets_found = max(sd.secrets_found, 0)
	}

	// Recover any unlocked endings recorded inside save.json (e.g. if settings.json was lost or reset).
	endings_merged := false
	for i in 0 ..< len(g.settings.unlocked_endings) {
		if sd.settings.unlocked_endings[i] && !g.settings.unlocked_endings[i] {
			g.settings.unlocked_endings[i] = true
			endings_merged = true
		}
	}

	// Keep settings.json as the single source of truth for user preferences!
	g.settings     = sanitize_user_settings(g.settings)
	g.shader_style = Shader_Style(g.settings.shader_style)
	if endings_merged {
		_ = save_settings_only(g)
	}
	g.onboarding   = sd.onboarding

	// Reset transient world, stall, brewing, and customer state safely into .Exploring.
	g.merchant.stall_pitched = false
	g.merchant.stall_pos     = g.merchant.pos
	g.merchant.stall_yaw     = g.merchant.yaw
	g.merchant.brazier_heat             = 0.78
	g.merchant.served_today             = max(sd.served_today, 0)
	g.merchant.free_today               = max(sd.free_today, 0)
	g.merchant.gouged_today             = max(sd.gouged_today, 0)
	g.merchant.earned_today             = max(sd.earned_today, 0)
	g.merchant.has_rice_wine            = false
	g.merchant.credit_rep_applied_today = sd.credit_rep_applied_today

	g.rumor_insight  = sd.rumor_insight
	g.heard_rumors   = sd.heard_rumors
	fc := sd.first_cup
	if fc.recorded {
		fc.archetype_idx = clamp(fc.archetype_idx, 0, max(len(g.archetypes) - 1, 0))
		fc.tea_idx       = clamp(fc.tea_idx, 0, max_tea_idx)
		fc.choice        = clamp(fc.choice, 0, 2)
	} else {
		fc = {}
	}
	g.first_cup      = fc
	g.last_event_day = max(sd.last_event_day, 0)
	g.seen_events    = sd.seen_events

	for i in 0..<NUM_COMPANIONS {
		cm := sd.companions[i]
		cm.warmth          = clamp(cm.warmth, -5, 10)
		cm.cups_served     = max(cm.cups_served, 0)
		cm.second_steeps   = max(cm.second_steeps, 0)
		cm.free_cups_given = max(cm.free_cups_given, 0)
		cm.times_gouged    = max(cm.times_gouged, 0)
		cm.stage           = clamp(cm.stage, 0, 2)
		cm.fate            = clamp(cm.fate, 0, 3)
		if !cm.met || cm.last_tea_idx < 0 {
			cm.last_tea_idx = -1
		} else {
			cm.last_tea_idx = clamp(cm.last_tea_idx, 0, max_tea_idx)
		}
		g.companions[i] = cm
	}
	g.analects_notes_unlocked = sd.analects_notes_unlocked
	g.teas_tasted             = sd.teas_tasted
	g.lin_cheng_mercy         = sd.lin_cheng_mercy

	// Backfill tea-tasting and Xiao-He margin notes for pre-Phase-I saves while preserving existing true flags.
	for i in 0 ..< min(len(g.teas), min(len(g.merchant.tea_stock), len(g.teas_tasted))) {
		if g.merchant.tea_stock[i] > 0 {
			g.teas_tasted[i] = true
		}
	}
	if g.first_cup.recorded && g.first_cup.tea_idx >= 0 && g.first_cup.tea_idx < min(len(g.teas), len(g.teas_tasted)) {
		g.teas_tasted[g.first_cup.tea_idx] = true
	}
	for s in g.secrets {
		if s.discovered && len(s.reward_tea_id) > 0 {
			t_idx := find_tea_index_by_id(g, s.reward_tea_id)
			if t_idx >= 0 && t_idx < len(g.teas) && g.teas[t_idx].id == s.reward_tea_id && t_idx < len(g.teas_tasted) {
				g.teas_tasted[t_idx] = true
			}
		}
	}
	note_limit := min(len(g.annotated_analects), len(g.analects_notes_unlocked))
	for ni in 0 ..< note_limit {
		uid := g.annotated_analects[ni].unlock_tea_id
		if len(uid) == 0 {
			continue
		}
		for t, ti in g.teas {
			if ti < len(g.teas_tasted) && g.teas_tasted[ti] && t.id == uid {
				g.analects_notes_unlocked[ni] = true
				break
			}
		}
	}
	if g.secrets_found >= 2 {
		unlock_analects_note_by_id(g, nil, "note_snow_gate", true)
	}

	g.customers             = {}
	g.seated_seats          = {-1, -1, -1}
	g.seat_tea              = {-1, -1, -1}
	g.active_seat           = 0
	g.seated_customer       = -1
	g.last_served_companion = -1
	g.last_served_archetype = -1
	g.tax_clerk                  = {}
	g.tax_clerk.bribed_today     = sd.tax_bribed_today
	g.tax_clerk.confronted_today = sd.tax_confronted_today

	g.brew_phase             = .Idle
	g.brew_progress          = 0.0
	g.brew_quality           = 0.0
	g.pour_tilt              = 0.0
	g.cup_fill               = 0.0
	g.steep_number           = 1
	g.offered_second_steep   = false
	g.second_steep_available = false
	g.second_steep_bitter    = false
	g.is_story_pour          = false
	g.cake_paired_this_cup   = false
	g.poured_tea_idx         = g.merchant.selected_tea
	g.water_temp_c           = 89.5
	g.poured_temp_ideal      = true
	g.poured_temp_c          = 89.5
	g.steam_bloom            = 0.0
	g.first_brew_spot        = 0.0
	g.fp_look_yaw            = 0.0
	g.fp_look_pitch          = 0.0
	g.dialogue_lock_timer    = 0.0
	g.dialogue_rumor_len     = 0
	g.dialogue_rumor         = ""
	g.dialogue_payout_len    = 0
	g.dialogue_payout        = ""
	g.event_outcome_active   = false
	g.event_outcome_len      = 0
	g.event_outcome          = ""
	g.pour_arm_gate          = false

	g.daily_craving_tea = clamp(g.daily_craving_tea, 0, max_tea_idx)
	for i in 0..<len(g.daily_price_mult) {
		if g.daily_price_mult[i] <= 0.0 {
			g.daily_price_mult[i] = 1.0
		}
	}
	if len(g.maxims) > 0 {
		for i in 0..<len(g.active_maxims) {
			g.active_maxims[i] = clamp(g.active_maxims[i], 0, len(g.maxims) - 1)
		}
	} else {
		g.active_maxims = {0, 0, 0}
	}

	g.active_secret       = -1
	g.secret_just_found   = false
	g.pause_cursor        = 0
	g.pause_return_mode   = .Exploring
	g.journal_tab         = 0
	g.journal_cursor      = {}
	g.journal_return_mode = .Exploring
	g.active_event_idx    = -1
	g.event_dialogue_stage = 0
	g.encounter_runner    = {}
	g.road_walk_dist      = 0.0
	g.step_accum          = 0.0
	g.subtitle_len        = 0
	g.speaker_len       = 0
	g.subtitle          = ""
	g.subtitle_speaker  = ""
	g.subtitle_timer    = 0.0
	g.time_paused       = false
	g.mode              = .Exploring
	g.has_saved_game    = true

	return true
}

save_settings_only :: proc(g: ^Game_State) -> bool {
	clean := sanitize_user_settings(g.settings)
	settings_path := resolve_save_path(SETTINGS_FILE_PATH)

	lock_path, locked := acquire_settings_lock()
	if !locked {
		return false
	}
	defer _ = os.remove(lock_path)

	if raw, err := os.read_entire_file(settings_path, context.allocator); err == nil {
		defer delete(raw)
		existing := default_user_settings()
		if json.unmarshal(raw, &existing, spec = .JSON, allocator = context.temp_allocator) == nil {
			for i in 0 ..< len(clean.unlocked_endings) {
				clean.unlocked_endings[i] = clean.unlocked_endings[i] || existing.unlocked_endings[i]
			}
		}
	} else if err != .Not_Exist {
		fmt.eprintln("save_settings_only: failed to read existing", settings_path, ":", err)
		return false
	}

	g.settings = clean

	bytes, marshal_err := json.marshal(clean, {pretty = true}, context.temp_allocator)
	if marshal_err != nil {
		fmt.eprintln("save_settings_only: failed to marshal settings:", marshal_err)
		return false
	}
	if !write_file_atomic(settings_path, bytes) {
		return false
	}
	return true
}

unlock_ending_in_gallery :: proc(g: ^Game_State, ending_id: string) -> bool {
	idx := ending_gallery_index(ending_id)
	if idx >= 0 && idx < len(g.settings.unlocked_endings) && !g.settings.unlocked_endings[idx] {
		g.settings.unlocked_endings[idx] = true
		if !save_settings_only(g) {
			g.settings.unlocked_endings[idx] = false
			return false
		}
		return true
	}
	return false
}

load_settings_only :: proc(g: ^Game_State) {
	s := default_user_settings()
	if raw, err := os.read_entire_file(resolve_save_path(SETTINGS_FILE_PATH), context.allocator); err == nil {
		defer delete(raw)
		if json.unmarshal(raw, &s, spec = .JSON, allocator = context.temp_allocator) != nil {
			s = default_user_settings()
		}
	}
	g.settings     = sanitize_user_settings(s)
	g.shader_style = Shader_Style(g.settings.shader_style)
}
