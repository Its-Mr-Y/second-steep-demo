package tea_merchant

import "core:mem"

MAX_TOASTS         :: 6
NUM_COMPANIONS     :: 6
MAX_UI_CLICK_ZONES :: 32

UI_Action :: enum int {
	None = 0,
	Key_Press,
	Shop_Select,
	Pause_Activate,
}

UI_Click_Zone :: struct {
	x, y, w, h: f32,
	action:     UI_Action,
	param:      int,
}

Vec2 :: [2]f32
Vec3 :: [3]f32
Vec4 :: [4]f32
Mat4 :: matrix[4, 4]f32

Vertex3D :: struct {
	pos:    Vec3,
	normal: Vec3,
	color:  Vec4, // rgb = albedo, a = material tag (or foliage species when drawn in foliage cutout pass)
	uv:     Vec2, // card UV (0..1) for cutout foliage/steam/particles, or (water_depth, foam_hint) for river water
}

VertexUI :: struct {
	pos:   Vec2,
	uv:    Vec2,
	color: Vec4,
	param: Vec4, // zero for text and flat shapes; see ui_shape
}

Shader_Style :: enum int {
	Shan_Shui = 0,
	Sumi_E    = 1,
	Woodblock = 2,
}

Stall_Tier :: enum int {
	Biandan_Mat     = 0,
	Handcart        = 1,
	Mobile_Teahouse = 2,
}

Vessel_Tier :: enum int {
	Clay_Kettle      = 0,
	Yixing_Pot       = 1,
	Porcelain_Gaiwan = 2,
}

Weather_Kind :: enum int {
	Clear = 0,
	Misty = 1,
	Rainy = 2,
}

Game_Mode :: enum int {
	Title_Screen,
	Opening_Dilemma,
	Exploring,
	Stall_Confirm,
	Brewing_Counter,
	Tea_Shop_Menu,
	Secret_Inspect,
	Night_Reflection,
	Demo_Ending,
	Tax_Confrontation,
	Pause_Menu,
	Travel_Journal,
	Roadside_Event,
}

Brew_Phase :: enum int {
	Greeting,       // Traveler arrives and greets you on a Tea-Stained Papyrus Scroll
	Idle,           // Ready to hold SPACE/LMB to pour (identical for Steep 1 & Steep 2!)
	Pouring,        // Holding SPACE/LMB -> release in golden zone
	Ready_To_Price, // Cup poured -> [Q] Second Steep, [R] Cake, or [1]/[2]/[3] Analects choices
	Dialogue_Hold,  // Traveler delivers reply & rumor on a Papyrus Scroll until SPACE/CLICK
}

Tea_Def :: struct {
	id:               string,
	name:             string,
	short_name:       string,
	buy_cost:         int,
	fair_price:       int,
	steep_seconds:    f32,
	servings_per_buy: int,
	liquor_rgb:       [3]f32,
	note:             string,
	brewing_tip:      string,
	region:           string,
}

Analects_Entry :: struct {
	id:         string,
	tag:        string, // "righteous", "greedy", "balanced"
	quote:      string,
	reflection: string,
}

Companion_ID :: enum int {
	Xu_Wenyuan  = 0, // Disgraced Xiucai Scholar (Act I)
	Lin_Cheng   = 1, // Young Qing Tax Clerk — sick sister's lung-medicine (Act I)
	Gao_Tieshan = 2, // Old Iron-Back Gao — Lao Gu's old letter-customer & tea porter (Act I)
	Mei_Suyun   = 3, // Auntie Mei — Widowed Mountain Herbalist (Act II+)
	A_Que       = 4, // Little Sparrow — Runaway Apprentice (Act II+)
	Pan_Dechang = 5, // Master Pan — Velvet Silk & Tea Factor (Act II+)
}

Companion_Stage_Lines :: struct {
	greeting:           string,
	fair_reply:         string,
	greedy_reply:       string,
	free_reply:         string,
	second_steep_reply: string,
	rumor:              string,
}

Companion_Def :: struct {
	id:             string,
	name:           string,
	title:          string,
	act_introduced: int, // 1 = active in Act I valley, 2+ = met further north
	hat_style:      string,
	robe_rgb:       [3]f32,
	voice_pitch:    f32,
	female:         bool,
	clean_shaven:   bool,
	preferred_tea:  string, // matches Tea_Def.id
	road_whisper:   string, // short atmospheric hint shown before meeting
	keepsake_name:  string,
	keepsake_desc:  string,
	stages:         [3]Companion_Stage_Lines,
}

Companion_Memory :: struct {
	met:             bool,
	warmth:          int, // -5..+10
	cups_served:     int,
	second_steeps:   int,
	free_cups_given: int,
	times_gouged:    int,
	last_tea_idx:    int, // -1 if none
	stage:           int, // 0..2 story progression in Act I
	keepsake_gifted: bool,
	fate:            int, // 0=journeying, 1=healed, 2=hardened, 3=parted
}

Analects_Margin_Entry :: struct {
	id:            string,
	title:         string,
	unlock_tea_id: string, // non-empty => unlocks when tea is brewed/bought; empty => story/default unlock
	analects_ref:  string, // e.g. "Analects IV.16"
	quote:         string, // Confucius passage (walnut ink)
	xiao_he_note:  string, // Xiao-He's handwritten margin note (sepia ink)
}

Analects_Maxim :: struct {
	id:            string,
	stance:        string, // "sincere", "flattery", "wit"
	short_label:   string,
	line:          string,
	favored_class: string, // "scholar", "laborer", "merchant", "monk", "official", "any"
}

Traveler_Archetype :: struct {
	archetype:          string,
	hat_style:          string,
	preferred_tea:      string,
	greeting:           string,
	fair_reply:         string,
	greedy_reply:       string,
	free_reply:         string,
	second_steep_reply: string,
	rumor:              string,
	robe_rgb:           [3]f32,
	voice_pitch:        f32,
	female:             bool,
	clean_shaven:       bool,
}

Roadside_Event :: struct {
	id:             string,
	title:          string,
	speaker:        string,
	hat_style:      string,
	voice_pitch:    f32,
	female:         bool,
	clean_shaven:   bool,
	hail_line:      string,
	opening_line:   string,
	body:           string,
	opt_a_label:    string,
	opt_a_result:   string,
	opt_a_copper:   int,
	opt_a_yi:       int,
	opt_a_li:       int,
	opt_a_tea_id:   string,
	opt_a_tea_cups: int,
	opt_a_cakes:    int,
	opt_b_label:    string,
	opt_b_result:   string,
	opt_b_copper:   int,
	opt_b_yi:       int,
	opt_b_li:       int,
	opt_b_tea_id:   string,
	opt_b_tea_cups: int,
	opt_b_cakes:    int,
}

Encounter_Runner_State :: enum {
	Inactive,
	Running_To_Player,
	Waiting_For_Talk,
	Talking,
	Departing,
}

Encounter_Runner :: struct {
	active:        bool,
	state:         Encounter_Runner_State,
	event_idx:     int,
	pos:           Vec3,
	yaw:           f32,
	walk_phase:    f32,
	speed:         f32,
	wait_timer:    f32,
	depart_dir:    f32,
	hailed:        bool,
	hat_style_idx: int,
	female:        bool,
	clean_shaven:  bool,
	voice_pitch:   f32,
}

First_Cup_Memory :: struct {
	recorded:               bool,
	archetype_idx:          int,
	companion_idx_plus_one: int, // 0 = ambient traveler / legacy save, 1..NUM_COMPANIONS = named companion
	tea_idx:                int,
	choice:                 int, // 0=fair, 1=greedy, 2=free
}

Secret_Spot :: struct {
	id:               string,
	title:            string,
	location_hint:    string,
	pos_x:            f32,
	pos_z:            f32,
	inscription:      string,
	merchant_thought: string,
	reward_copper:    int,
	reward_yi:        int,
	reward_tea_id:    string,
	discovered:       bool,
}

Ending_Def :: struct {
	id:               string,
	title:            string,
	subtitle:         string,
	body:             string,
	analects_closing: string,
}

World_Prop :: struct {
	kind:  string,
	x:     f32,
	z:     f32,
	scale: f32,
	yaw:   f32,
}

Toast :: struct {
	text_buf: [64]u8,
	text_len: int,
	color:    Vec4,
	timer:    f32,
	duration: f32,
}

Customer_State :: enum int {
	Walking_Road,
	Approaching_Stall,
	Seated,
	Leaving,
}

Customer :: struct {
	active:          bool,
	archetype_idx:   int,
	companion_idx:   int, // -1 = ambient traveler, 0..NUM_COMPANIONS-1 = named recurring soul
	pos:             Vec3,
	yaw:             f32,
	road_z:          f32,
	road_dir:        f32, // +1 or -1 along road
	walk_speed:      f32,
	state:           Customer_State,
	requested_tea:   int,
	greeted:         bool,
	served_cooldown: f32,
	seat_timer:      f32,
	nav_best_dist:   f32,  // Best progress distance toward nav_target while approaching stall
	nav_last_target: Vec2, // XZ of previous nav_target to detect waypoint transitions
}

Merchant :: struct {
	pos:                  Vec3,
	yaw:                  f32,
	stall_pitched:        bool,
	stall_pos:            Vec3,
	stall_yaw:            f32,
	copper:               int,
	water_cups:           int,
	max_water_cups:       int,
	fatigue:              f32, // 0 = rested, 1 = exhausted
	yi:                   int, // Righteousness
	li:                   int, // Profit / worldly ambition
	tea_stock:            [16]int,
	selected_tea:         int,
	cake_stock:           int, // Steamed osmanthus & mung-bean tea cakes (chadian)
	brazier_heat:         f32, // 0.0..1.0, maps to 65..100 C water temp
	wild_plucked_today:   bool,
	second_steeps_served: int,
	stall_tier:           Stall_Tier,
	vessel_tier:          Vessel_Tier,
	served_today:         int,
	free_today:           int,
	gouged_today:         int,
	earned_today:             int,
	has_rice_wine:            bool,
	credit_rep_applied_today: bool,
}

Tax_Clerk :: struct {
	active:           bool,
	pos:              Vec3,
	yaw:              f32,
	patrol_t:         f32,
	approaching:      bool,
	bribed_today:     bool,
	confronted_today: bool,
	walk_phase:       f32,
}

User_Settings :: struct {
	shader_style:     int,
	audio_volume:     f32,
	mouse_sens:       f32,
	fullscreen:       bool,
	invert_y:         bool,
	unlocked_endings: [5]bool, // 0=early_wine, 1=righteous_peddler, 2=velvet_merchant, 3=confucian_merchant, 4=unlicensed_ghost
}

Onboarding_Flags :: struct {
	moved:          bool,
	pitched:        bool,
	brewed:         bool,
	second_steeped: bool,
	shopped:        bool,
}

Game_State :: struct {
	merchant:                Merchant,
	day_number:              int,
	day_time:                f32, // 0.0 = dawn, 0.25 = afternoon, 0.55 = dusk, 0.78 = night
	time_paused:             bool,
	elapsed_time:            f32,
	rain_wetness:            f32,
	weather:                 Weather_Kind,
	shader_style:            Shader_Style,
	mode:                    Game_Mode,

	// Daily tea market demand
	daily_craving_tea:       int,
	daily_price_mult:        [16]f32,

	// Camera state
	cam_yaw:                 f32,
	cam_pitch:               f32,
	cam_pos:                 Vec3,
	cam_target:              Vec3,
	mouse_dragging:          bool,
	fp_look_yaw:             f32, // Subtle 1st-person counter mouse free-look
	fp_look_pitch:           f32,

	// Brewing state (1st-person counter)
	brew_phase:              Brew_Phase,
	brew_progress:           f32, // 0..1.35 (sweet spot 0.72..1.08)
	brew_quality:            f32, // 0..1
	pour_tilt:               f32,
	cup_fill:                f32,
	steep_number:            int, // 1 = First Steep, 2 = Second Steep
	offered_second_steep:    bool,
	second_steep_available:  bool, // True right after First Steep pour for [Q] Second Steep or [R] Tea Cake
	second_steep_bitter:     bool, // True if Steep 2 over-steeped past the tighter golden crest (> 1.02)
	is_story_pour:           bool, // True during bespoke emotional Story Pour (e.g., Old Gao Stage 2 / Xiao-He's cup)
	cake_paired_this_cup:    bool,
	poured_tea_idx:          int, // Locks which tea was actually poured
	water_temp_c:            f32, // 65..100 C
	poured_temp_ideal:       bool,
	poured_temp_c:           f32,
	poured_poetic_hour:      bool, // Captured when each pour finishes (Overlook + Poetic Hour)
	first_steep_progress:    f32,  // Preserved while Steep 2 is armed so cancelling restores Steep 1 fill
	first_steep_poetic:      bool,
	steam_bloom:             f32,
	first_brew_spot:         f32,
	active_maxims:           [3]int, // Indices into maxims for [1] Sincere, [2] Flattery, [3] Wit

	// Travelers & narrative sockets
	customers:               [6]Customer,
	seated_customer:         int, // -1 if none (kept synced to seated_seats[active_seat])
	seated_seats:            [3]int, // -1 if empty; Tier 1: [0], Tier 2: [0..1], Tier 3: [0..2]
	seat_tea:                [3]int,
	active_seat:             int, // 0..2, currently served seat
	last_served_companion:   int, // -1 if none or last served was ambient (prevents back-to-back repeats)
	last_served_archetype:   int, // -1 if none or last served was a named companion
	rumor_insight:           bool,
	heard_rumors:            [32]bool,
	first_cup:               First_Cup_Memory,
	tax_clerk:               Tax_Clerk,
	subtitle_buf:            [256]u8,
	subtitle_len:            int,
	speaker_buf:             [64]u8,
	speaker_len:             int,
	subtitle:                string,
	subtitle_speaker:        string,
	subtitle_timer:          f32,
	dialogue_lock_timer:     f32, // Anti-accidental-skip grace lock (~0.55..0.65s) for narrative scrolls
	dialogue_rumor_buf:      [256]u8,
	dialogue_rumor_len:      int,
	dialogue_rumor:          string,
	dialogue_payout_buf:     [96]u8,
	dialogue_payout_len:     int,
	dialogue_payout:         string,
	event_outcome_active:    bool,
	event_outcome_buf:       [256]u8,
	event_outcome_len:       int,
	event_outcome:           string,
	pour_arm_gate:           bool, // Prevents click/space that dismissed Greeting/Dialogue_Hold from auto-pouring
	shop_cursor:             int,
	reflection_idx:          int,
	slept_in_inn:            bool,

	// Settings, onboarding, pause & lifecycle flags
	settings:                User_Settings,
	onboarding:              Onboarding_Flags,
	pause_cursor:            int,
	pause_return_mode:       Game_Mode,
	has_saved_game:          bool,
	wants_quit:              bool,
	wants_fullscreen_toggle: bool,
	settings_dirty:          bool,

	// Floating HUD toasts (ring buffer of up to MAX_TOASTS active items)
	toasts:                  [MAX_TOASTS]Toast,
	toast_head:              int,

	// Per-frame clickable UI button/card hitboxes (populated by build_hud, queried on mouse click)
	ui_click_zones:          [MAX_UI_CLICK_ZONES]UI_Click_Zone,
	ui_click_zone_count:     int,

	// Secrets, endings, traversal, journal, events & run stats
	active_secret:           int,
	secret_just_found:       bool,
	active_ending:           int,
	secrets_found:           int,
	total_cups_brewed:       int,
	walk_cycle:              f32,
	step_accum:              f32,
	merchant_moving:         bool,
	journal_tab:             int,
	journal_cursor:          [4]int,
	journal_return_mode:     Game_Mode,
	active_event_idx:        int,
	event_dialogue_stage:    int, // 0 = Spoken Opening, 1 = Spoken Choice, 2 = Spoken Farewell/Outcome
	encounter_runner:        Encounter_Runner,
	stall_confirm_pos:       Vec3,
	stall_confirm_yaw:       f32,
	last_event_day:          int,
	road_walk_dist:          f32,
	seen_events:             [32]bool,

	// Phase I Story Core: 6 Recurring Souls & Xiao-He's Margin-Annotated Analects
	companions:              [NUM_COMPANIONS]Companion_Memory,
	analects_notes_unlocked: [32]bool,
	teas_tasted:             [16]bool,
	lin_cheng_mercy:         bool,

	// Loaded JSON data (strings live in data_arena; call destroy_game_data on shutdown)
	teas:                    [dynamic]Tea_Def,
	analects:                [dynamic]Analects_Entry,
	annotated_analects:      [dynamic]Analects_Margin_Entry,
	companions_def:          [dynamic]Companion_Def,
	maxims:                  [dynamic]Analects_Maxim,
	archetypes:              [dynamic]Traveler_Archetype,
	secrets:                 [dynamic]Secret_Spot,
	endings:                 [dynamic]Ending_Def,
	events:                  [dynamic]Roadside_Event,
	world_props:             [dynamic]World_Prop,
	data_arena:              mem.Dynamic_Arena,
	world_flags:             map[string]int,
}
