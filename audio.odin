package tea_merchant

import "core:c"
import "core:math"
import sdl "vendor:sdl3"

SAMPLE_RATE      :: 44100
MAX_QUEUE_BYTES  :: (SAMPLE_RATE * 3 / 4) * size_of(f32) // ~0.75s cap keeps UI/voice responsive
MAX_CHORD_QUEUE  :: (SAMPLE_RATE * 3 / 2) * size_of(f32) // ~1.50s cap lets transition chords play back-to-back
AMB_CHUNK_SAMPLES :: 1024                                // ~23.2ms per continuous ambient chunk
AMB_LOW_WATER     :: (SAMPLE_RATE * 136 / 1000) * size_of(f32) // Top up below ~136ms -> ~159ms max queued
AMB_WRAP_SAMPLES  :: SAMPLE_RATE * 120                   // Exact 120s common period for all ambient LFOs

Audio_State :: struct {
	stream:         ^sdl.AudioStream,
	hiss_stream:    ^sdl.AudioStream, // Separate stream so kettle steam & brazier fan mix concurrently
	ambient_stream: ^sdl.AudioStream, // Dedicated continuous spatial soundscape stream
	rng_state:      u32,
	master_volume:  f32,
	ready:          bool,

	// Continuous spatial ambient oscillator, filter & transient state
	amb_seed:        u32,
	wind_lp:         f32,
	wind_lp2:        f32,
	river_lp:        f32,
	river_lp2:       f32,
	rain_lp:         f32,
	rain_lp2:        f32,
	ember_lp:        f32,
	crackle_lp:      f32,
	amb_sample:      int,
	crackle_timer:   f32,
	crackle_env:     f32,
	crackle_mul:     f32,
	drop_timer:      f32,
	drop_env:        f32,
	drop_phase:      f32,
	drop_freq:       f32,
	drop_mul:        f32,
	amb_wind_cur:    f32,
	amb_river_cur:   f32,
	amb_wf_cur:      f32,
	amb_brazier_cur: f32,
	amb_rain_cur:    f32,
	amb_refuge_cur:  f32,
	amb_music_cur:   f32,

	// Sparse procedural guzheng mountain chamber music bed (4 polyphonic silk-string voices)
	gz_seed:         u32,
	gz_next_timer:   f32,
	gz_phrase_rem:   int,
	gz_last_note:    int,
	gz_voice_active: [4]bool,
	gz_voice_freq:   [4]f32,
	gz_voice_phase:  [4]f32,
	gz_voice_age:    [4]f32,
	gz_voice_gain:   [4]f32,
	gz_voice_damp:   [4]f32,
}

audio_init :: proc(a: ^Audio_State) {
	if a == nil {
		return
	}
	if a.stream != nil || a.hiss_stream != nil || a.ambient_stream != nil {
		audio_shutdown(a)
	}
	spec := sdl.AudioSpec{
		format   = .F32,
		channels = 1,
		freq     = SAMPLE_RATE,
	}
	a^ = Audio_State{
		rng_state     = 0x9E3779B9,
		amb_seed      = 0x51F7D2A3,
		gz_seed       = 0x3C6EF372,
		gz_next_timer = 1.65,
		gz_phrase_rem = 3,
		gz_last_note  = 2,
		master_volume = 0.85,
		crackle_timer = 0.35,
		crackle_mul   = 0.985,
		drop_timer    = 0.14,
		drop_mul      = 0.996,
	}

	a.stream = sdl.OpenAudioDeviceStream(sdl.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nil, nil)
	if a.stream != nil {
		_ = sdl.ResumeAudioStreamDevice(a.stream)
		a.ready = true

		a.hiss_stream = sdl.OpenAudioDeviceStream(sdl.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nil, nil)
		if a.hiss_stream != nil {
			_ = sdl.ResumeAudioStreamDevice(a.hiss_stream)
		}

		a.ambient_stream = sdl.OpenAudioDeviceStream(sdl.AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nil, nil)
		if a.ambient_stream != nil {
			_ = sdl.ResumeAudioStreamDevice(a.ambient_stream)
		}

		audio_set_volume(a, a.master_volume)
	}
}

audio_shutdown :: proc(a: ^Audio_State) {
	if a == nil {
		return
	}
	if a.ambient_stream != nil {
		sdl.DestroyAudioStream(a.ambient_stream)
		a.ambient_stream = nil
	}
	if a.hiss_stream != nil {
		sdl.DestroyAudioStream(a.hiss_stream)
		a.hiss_stream = nil
	}
	if a.stream != nil {
		sdl.DestroyAudioStream(a.stream)
		a.stream = nil
	}
	a.ready = false
}

// Clamp master volume to 0..1 and apply cleanly to all open SDL3 audio streams.
audio_set_volume :: proc(a: ^Audio_State, vol: f32) {
	if a == nil {
		return
	}
	v := vol
	if math.is_nan(v) {
		v = 0.85
	}
	a.master_volume = clamp(v, 0.0, 1.0)
	if a.stream != nil {
		_ = sdl.SetAudioStreamGain(a.stream, a.master_volume)
	}
	if a.hiss_stream != nil {
		_ = sdl.SetAudioStreamGain(a.hiss_stream, a.master_volume)
	}
	if a.ambient_stream != nil {
		_ = sdl.SetAudioStreamGain(a.ambient_stream, a.master_volume)
	}
}

// --- Internal synthesis helpers (zero heap, non-blocking) ---

@(private = "file")
next_u32 :: proc(state: ^u32) -> u32 {
	s := state^ * 1664525 + 1013904223
	state^ = s
	return s
}

@(private = "file")
next_f32_01 :: proc(state: ^u32) -> f32 {
	// High 24 bits give clean uniform [0, 1) values from an LCG.
	return f32(next_u32(state) >> 8) * (1.0 / 16777216.0)
}

@(private = "file")
next_white :: proc(state: ^u32) -> f32 {
	return next_f32_01(state) * 2.0 - 1.0
}

@(private = "file")
can_queue :: proc(stream: ^sdl.AudioStream, max_bytes: int) -> bool {
	if stream == nil {
		return false
	}
	queued := sdl.GetAudioStreamQueued(stream)
	return queued >= 0 && int(queued) <= max_bytes
}

// Raised-cosine fade at buffer/syllable edges prevents clicks between queued chunks.
@(private = "file")
edge_fade :: proc(i, total, fade_in, fade_out: int) -> f32 {
	gain: f32 = 1.0
	if fade_in > 0 && i < fade_in {
		u := f32(i) / f32(fade_in)
		gain *= 0.5 * (1.0 - math.cos(math.PI * u))
	}
	rem := total - 1 - i
	if fade_out > 0 && rem < fade_out {
		u := f32(max(rem, 0)) / f32(fade_out)
		gain *= 0.5 * (1.0 - math.cos(math.PI * u))
	}
	return gain
}

@(private = "file")
soft_limit :: proc(x: f32) -> f32 {
	return math.tanh(x)
}

// Synthesize a warm pentatonic chime (wooden/jade UI feedback)
audio_play_chime :: proc(a: ^Audio_State, freq: f32) {
	if a == nil || !a.ready || !can_queue(a.stream, MAX_QUEUE_BYTES) {
		return
	}
	n :: SAMPLE_RATE / 6 // ~0.16s
	fade_in  :: SAMPLE_RATE * 3 / 1000
	fade_out :: SAMPLE_RATE * 12 / 1000
	buf: [n]f32
	for i in 0 ..< n {
		t := f32(i) / f32(SAMPLE_RATE)
		s := math.sin(math.TAU * freq * t) * 0.13 * math.exp(-t * 15.0) +
			math.sin(math.TAU * freq * 2.0 * t) * 0.04 * math.exp(-t * 24.0) +
			math.sin(math.TAU * freq * 3.0 * t) * 0.014 * math.exp(-t * 36.0)
		buf[i] = soft_limit(s * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(a.stream, &buf[0], c.int(len(buf) * size_of(f32)))
}

// Warm plucked D-E-G-A-B-D pentatonic guzheng arpeggio with harmonic decay and pick transient.
// bright = true  -> crisp D4-E4-G4-A4-B4-D5 roll (Title Start, Secret Discovery, Upgrade Purchase)
// bright = false -> mellow D3-E3-G3-A3-B3-D4 cadence (Demo Finale, quiet reflection)
audio_play_guzheng_chord :: proc(a: ^Audio_State, bright: bool) {
	if a == nil || !a.ready || !can_queue(a.stream, MAX_CHORD_QUEUE) {
		return
	}
	total_samples :: SAMPLE_RATE * 7 / 5 // 1.4s mixed sustain buffer (< 256 KB stack)
	buf: [total_samples]f32

	// D-E-G-A-B-D (Chinese zhi pentatonic mode on D)
	notes: [6]f32
	stagger_s: f32
	harmonics: [5]f32
	decay_base: f32
	decay_step: f32
	bend_amt: f32
	pluck_amp: f32
	body_freq: f32
	body_amp: f32
	vib_depth: f32

	if bright {
		notes      = {293.66, 329.63, 392.00, 440.00, 493.88, 587.33}
		stagger_s  = 0.085
		harmonics  = {0.50, 0.26, 0.14, 0.07, 0.03} // Normalized sum = 1.0
		decay_base = 3.2
		decay_step = 2.6
		bend_amt   = 0.015
		pluck_amp  = 0.044
		body_freq  = 246.0
		body_amp   = 0.022
		vib_depth  = 0.0018
	} else {
		notes      = {146.83, 164.81, 196.00, 220.00, 246.94, 293.66}
		stagger_s  = 0.112
		harmonics  = {0.52, 0.30, 0.12, 0.04, 0.02} // Normalized sum = 1.0 (rich h2 for small speakers)
		decay_base = 2.9
		decay_step = 3.2
		bend_amt   = 0.011
		pluck_amp  = 0.028
		body_freq  = 196.0
		body_amp   = 0.026
		vib_depth  = 0.0028
	}

	attack_samples :: SAMPLE_RATE * 5 / 2000 // 2.5 ms silk attack ramp
	pluck_samples  :: SAMPLE_RATE * 4 / 1000 // 4.0 ms fingernail/plectrum transient
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	for note_idx in 0 ..< len(notes) {
		base_freq := notes[note_idx]
		start_idx := int(f32(note_idx) * stagger_s * f32(SAMPLE_RATE))
		if start_idx >= total_samples {
			break
		}

		// Slight tonic resolution emphasis on the final D string
		note_gain: f32 = 0.092
		if note_idx == len(notes) - 1 {
			note_gain *= 1.18
		}
		// Gently scale damping with pitch so bass strings bloom and high strings stay crisp
		pitch_damp := math.pow(base_freq / 293.66, 0.24)
		// Subtle per-string jitter keeps repeated chords feeling hand-plucked
		freq_detune := 1.0 + (next_f32_01(&a.rng_state) - 0.5) * 0.0025
		note_freq := base_freq * freq_detune
		vib_rate: f32 = 4.6 + next_f32_01(&a.rng_state) * 0.5
		vib_phase: f32 = next_f32_01(&a.rng_state) * math.TAU

		phase: f32 = 0.0
		pluck_lp: f32 = 0.0
		span := total_samples - start_idx

		for k in 0 ..< span {
			t := f32(k) * inv_sr
			// Brief pluck tension pitch-settle + delayed hand vibrato (rou/yin)
			bend := bend_amt * math.exp(-t * 54.0)
			vib_env := clamp((t - 0.14) * 3.0, 0.0, 1.0)
			vib := math.sin(vib_phase + math.TAU * vib_rate * t) * vib_depth * vib_env
			inst_freq := note_freq * (1.0 + bend + vib)
			phase += math.TAU * inst_freq * inv_sr

			// Progressive harmonic decay mimics wood-bridge silk-string damping
			string_sig: f32 = 0.0
			for h in 0 ..< len(harmonics) {
				decay := (decay_base + decay_step * f32(h)) * pitch_damp
				env := math.exp(-t * decay)
				string_sig += math.sin(phase * f32(h + 1)) * harmonics[h] * env
			}
			// Soft octave shimmer on final bright note
			if bright && note_idx == len(notes) - 1 {
				string_sig += math.sin(phase * 2.0) * 0.055 * math.exp(-t * 3.6)
			}

			// Smooth onset ramp avoids hard clicks at pluck start
			if k < attack_samples {
				u := f32(k) / f32(attack_samples)
				string_sig *= 0.5 * (1.0 - math.cos(math.PI * u))
			}

			// Filtered plectrum click + brief paulownia soundboard resonance
			sample := string_sig * note_gain
			if k < pluck_samples {
				white := next_white(&a.rng_state)
				pluck_lp = pluck_lp * 0.48 + white * 0.52
				sample += pluck_lp * pluck_amp * math.exp(-t * 520.0)
			}
			if t < 0.08 {
				sample += math.sin(math.TAU * body_freq * t) * body_amp * math.exp(-t * 48.0)
			}

			buf[start_idx + k] += sample
		}
	}

	fade_in  :: SAMPLE_RATE * 3 / 1000
	fade_out :: SAMPLE_RATE / 10 // 100 ms gentle tail fade-out
	for i in 0 ..< total_samples {
		buf[i] = soft_limit(buf[i] * edge_fade(i, total_samples, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(a.stream, &buf[0], c.int(len(buf) * size_of(f32)))
}

// Xiao-He's ("Little Crane") 5-note tender pentatonic lullaby motif (E5 -> D5 -> B4 -> A4 -> E4).
// Played softly when opening Xiao-He's margin notes in [J] and during Old Iron-Back Gao's Story Pour.
audio_play_xiaohe_lullaby :: proc(a: ^Audio_State) {
	if a == nil || !a.ready || !can_queue(a.stream, MAX_CHORD_QUEUE) {
		return
	}
	total_samples :: SAMPLE_RATE * 23 / 10 // 2.3s lingering silk-string lullaby
	buf := make([]f32, total_samples)
	defer delete(buf)

	notes     := [5]f32{659.25, 587.33, 493.88, 440.00, 329.63}
	starts_s  := [5]f32{0.00,   0.36,   0.74,   1.14,   1.52}
	gains     := [5]f32{0.068,  0.064,  0.062,  0.070,  0.082}
	harmonics := [4]f32{0.62, 0.24, 0.10, 0.04}

	attack_samples :: SAMPLE_RATE * 9 / 1000 // Soft, unhurried fingertip pluck (9ms)
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	for ni in 0 ..< len(notes) {
		start_idx := int(starts_s[ni] * f32(SAMPLE_RATE))
		if start_idx >= total_samples {
			break
		}
		note_freq := notes[ni]
		note_gain := gains[ni]
		phase: f32 = 0.0
		span := total_samples - start_idx

		for k in 0 ..< span {
			t := f32(k) * inv_sr
			vib_env := clamp((t - 0.18) * 2.4, 0.0, 1.0)
			vib := math.sin(math.TAU * 4.4 * t) * 0.0024 * vib_env
			phase += math.TAU * (note_freq * (1.0 + vib)) * inv_sr

			sig: f32 = 0.0
			for h in 0 ..< len(harmonics) {
				decay := 1.85 + f32(h) * 2.15
				sig += math.sin(phase * f32(h + 1)) * harmonics[h] * math.exp(-t * decay)
			}
			// Fragile porcelain-harmonic chime shimmer on the opening E5 and resting E4
			if ni == 0 || ni == 4 {
				sig += math.sin(phase * 2.0) * 0.08 * math.exp(-t * 3.0)
			}
			if k < attack_samples {
				u := f32(k) / f32(attack_samples)
				sig *= 0.5 * (1.0 - math.cos(math.PI * u))
			}
			buf[start_idx + k] += sig * note_gain
		}
	}

	// Warm low A3 silk pedal tone cradling the final two notes
	pedal_start := int(1.14 * f32(SAMPLE_RATE))
	if pedal_start < total_samples {
		p_phase: f32 = 0.0
		for k in 0 ..< (total_samples - pedal_start) {
			t := f32(k) * inv_sr
			p_phase += math.TAU * 220.0 * inv_sr
			env := (1.0 - math.exp(-t * 14.0)) * math.exp(-t * 1.45)
			buf[pedal_start + k] += (math.sin(p_phase) * 0.72 + math.sin(p_phase * 2.0) * 0.28) * 0.036 * env
		}
	}

	fade_in  :: SAMPLE_RATE * 6 / 1000
	fade_out :: SAMPLE_RATE * 18 / 100
	for i in 0 ..< total_samples {
		buf[i] = soft_limit(buf[i] * edge_fade(i, total_samples, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(a.stream, &buf[0], c.int(len(buf) * size_of(f32)))
}

// Gentle warm bubbling/simmer burst when pitching the stall or starting a steep
audio_play_kettle_hiss :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	target := a.hiss_stream != nil ? a.hiss_stream : a.stream
	n :: SAMPLE_RATE * 11 / 20 // ~0.55s cozy kettle puff
	// Skip stacking redundant bursts if a hiss is already mostly queued
	if !can_queue(target, (n * size_of(f32)) / 2) {
		return
	}

	Bubble :: struct {
		start: int,
		dur:   int,
		freq:  f32,
		amp:   f32,
	}

	buf: [n]f32
	bubbles: [6]Bubble
	for b in 0 ..< len(bubbles) {
		start_u := 0.06 + next_f32_01(&a.rng_state) * 0.68
		dur_s   := 0.018 + next_f32_01(&a.rng_state) * 0.018
		bubbles[b] = Bubble{
			start = int(start_u * f32(n)),
			dur   = int(dur_s * f32(SAMPLE_RATE)),
			freq  = 360.0 + next_f32_01(&a.rng_state) * 380.0,
			amp   = 0.018 + next_f32_01(&a.rng_state) * 0.016,
		}
	}

	lp_hi:   f32 = 0.0
	lp_lo:   f32 = 0.0
	lp_body: f32 = 0.0
	inv_sr:  f32 = 1.0 / f32(SAMPLE_RATE)
	fade_in  :: SAMPLE_RATE * 35 / 1000
	fade_out :: SAMPLE_RATE * 160 / 1000

	for i in 0 ..< n {
		t := f32(i) * inv_sr
		white := next_white(&a.rng_state)

		// Soft band-pass (~1.1-4.5 kHz) shapes white noise into gentle clay-kettle steam
		lp_hi = lp_hi * 0.56 + white * 0.44
		lp_lo = lp_lo * 0.85 + lp_hi * 0.15
		steam := lp_hi - lp_lo

		// Quiet charcoal/kettle warmth underneath
		lp_body = lp_body * 0.96 + white * 0.04

		// Slow breathing LFO keeps the hiss cozy and organic
		breath := 0.72 + 0.28 * math.sin(math.TAU * 4.2 * t)
		sample := steam * 0.095 * breath + lp_body * 0.028

		// Sparse tiny water-bubble pops
		for b in 0 ..< len(bubbles) {
			k := i - bubbles[b].start
			if k >= 0 && k < bubbles[b].dur {
				u := f32(k) / f32(bubbles[b].dur)
				bt := f32(k) * inv_sr
				bf := bubbles[b].freq * (1.0 + 0.35 * u)
				benv := math.sin(u * math.PI) * math.exp(-u * 2.2)
				sample += math.sin(math.TAU * bf * bt) * bubbles[b].amp * benv
			}
		}

		buf[i] = soft_limit(sample * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Simulated tonal Chinese-cadence phonetic speech with warm formant vowels and gentle variation
audio_play_voice :: proc(a: ^Audio_State, base_pitch: f32, syllables: int) {
	if a == nil || !a.ready || !can_queue(a.stream, MAX_QUEUE_BYTES) {
		return
	}
	// Warm pentatonic melody notes (G3, A3, B3, D4, E4) cohesive with the guzheng chord
	notes := [5]f32{196.0, 220.0, 246.94, 293.66, 329.63}
	// Four soft vowel formant colorings (a, o, e, u) weighting harmonics 1..4
	vowels := [4][4]f32{
		{0.58, 0.34, 0.16, 0.06}, // warm "a"
		{0.72, 0.28, 0.09, 0.03}, // round "o"
		{0.55, 0.30, 0.20, 0.07}, // mellow "e"
		{0.80, 0.18, 0.05, 0.02}, // soft "u"
	}

	bp := clamp(base_pitch, 0.65, 1.65)
	count := clamp(syllables, 2, 8)
	// Per-utterance subtle pitch register nudge and melodic start offset
	phrase_pitch := bp * (0.965 + next_f32_01(&a.rng_state) * 0.07)
	note_cursor := int(next_u32(&a.rng_state) % 5)
	prev_tone := -1
	same_tone_run := 0

	max_phrase_samples :: SAMPLE_RATE * 13 / 10 // ~1.30s upper bound for 8 syllables + gaps
	buf: [max_phrase_samples]f32
	cursor := 0

	fade_in  :: SAMPLE_RATE * 6 / 1000  // 6 ms cozy onset
	fade_out :: SAMPLE_RATE * 11 / 1000 // 11 ms gentle tail
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	for s in 0 ..< count {
		if cursor >= max_phrase_samples {
			break
		}
		// Step softly through pentatonic intervals so voices lilt instead of jumping wildly
		step := 1 + int(next_u32(&a.rng_state) % 3)
		note_cursor = (note_cursor + step) % 5
		// Gentle conversational pitch declination (~9% drift downward across the phrase)
		phrase_u := f32(s) / f32(max(count - 1, 1))
		declination := 1.0 - 0.09 * phrase_u
		f0 := notes[note_cursor] * phrase_pitch * declination

		// Pick one of four Mandarin-like pitch contours, avoiding 3 identical tones in a row
		tone := int(next_u32(&a.rng_state) % 4)
		if tone == prev_tone && same_tone_run >= 1 {
			tone = (tone + 1 + int(next_u32(&a.rng_state) % 3)) % 4
		}
		if tone == prev_tone {
			same_tone_run += 1
		} else {
			prev_tone = tone
			same_tone_run = 0
		}

		// Variable syllable duration (72-104 ms), with a relaxed lengthened final syllable
		syl_s := 0.072 + next_f32_01(&a.rng_state) * 0.032
		if s == count - 1 {
			syl_s *= 1.22
		}
		syl_len := min(int(syl_s * f32(SAMPLE_RATE)), max_phrase_samples - cursor)
		vowel := vowels[int(next_u32(&a.rng_state) % 4)]
		vib_phase := next_f32_01(&a.rng_state) * math.TAU
		phase: f32 = 0.0
		lp_voice: f32 = 0.0
		lp_breath: f32 = 0.0

		for i in 0 ..< syl_len {
			u := f32(i) / f32(max(syl_len, 1))
			t := f32(i) * inv_sr
			f := f0
			vib: f32 = 0.0
			switch tone {
			case 0: // Tone 1: calm high level
				f = f0 * 1.02
				vib = math.sin(vib_phase + math.TAU * 5.0 * t) * 0.0045
			case 1: // Tone 2: gentle rising
				f = f0 * (0.93 + 0.21 * u)
				vib = math.sin(vib_phase + math.TAU * 5.2 * t) * 0.0035 * u
			case 2: // Tone 3: warm dipping contour
				f = f0 * (0.96 - 0.15 * math.sin(u * math.PI))
				vib = math.sin(vib_phase + math.TAU * 4.8 * t) * 0.0040
			case 3: // Tone 4: relaxed falling
				f = f0 * (1.11 - 0.26 * u)
			}
			phase += math.TAU * (f * (1.0 + vib)) * inv_sr

			// Soft formant-weighted harmonics passed through a cozy low-pass filter
			raw_wave := math.sin(phase) * vowel[0] +
				math.sin(phase * 2.0) * vowel[1] +
				math.sin(phase * 3.0) * vowel[2] +
				math.sin(phase * 4.0) * vowel[3]
			lp_voice = lp_voice * 0.45 + raw_wave * 0.55

			// Subtle breathy consonant puff at the start of each syllable
			breath: f32 = 0.0
			if t < 0.014 {
				lp_breath = lp_breath * 0.72 + next_white(&a.rng_state) * 0.28
				breath = lp_breath * 0.045 * (1.0 - t / 0.014)
			}

			// Natural vowel swell + smooth cosine edges (never beepy or clicky)
			swell := math.sin(u * math.PI) * math.exp(-u * 1.15)
			env := swell * edge_fade(i, syl_len, fade_in, fade_out)
			buf[cursor + i] = soft_limit((lp_voice * 0.145 + breath) * env)
		}
		cursor += syl_len

		// Short unvoiced gap between syllables gives natural spoken articulation
		if s < count - 1 {
			gap_s := 0.016 + next_f32_01(&a.rng_state) * 0.014
			gap_len := min(int(gap_s * f32(SAMPLE_RATE)), max_phrase_samples - cursor)
			cursor += gap_len // buf is zero-initialized
		}
	}

	if cursor > 0 {
		_ = sdl.PutAudioStreamData(a.stream, &buf[0], c.int(cursor * size_of(f32)))
	}
}

// Gentle warm tea-pouring liquid sound
audio_play_pour :: proc(a: ^Audio_State) {
	if a == nil || !a.ready || !can_queue(a.stream, MAX_QUEUE_BYTES) {
		return
	}
	n :: SAMPLE_RATE / 3 // ~0.33s trickle
	fade_in  :: SAMPLE_RATE * 12 / 1000
	fade_out :: SAMPLE_RATE * 20 / 1000
	buf: [n]f32
	prev: f32 = 0.0
	for i in 0 ..< n {
		u := f32(i) / f32(n)
		white := next_white(&a.rng_state)
		// Simple low-pass filter + rising cup pitch resonance
		prev = prev * 0.82 + white * 0.18
		bubble := math.sin(math.TAU * (360.0 + u * 280.0) * f32(i) / f32(SAMPLE_RATE)) * 0.028
		env := math.sin(u * math.PI) * edge_fade(i, n, fade_in, fade_out)
		buf[i] = soft_limit((prev * 0.09 + bubble) * env)
	}
	_ = sdl.PutAudioStreamData(a.stream, &buf[0], c.int(len(buf) * size_of(f32)))
}

// Keep the dedicated ambient stream topped up (~80-160ms buffered) with a gentle,
// continuous, zero-allocation spatial soundscape: pine breeze, river/waterfall,
// charcoal brazier crackle, and blue-hour rain patter.
audio_update_ambient :: proc(
	a: ^Audio_State,
	dt: f32,
	altitude: f32,
	river_dist: f32,
	waterfall_dist: f32,
	near_brazier: bool,
	rain_amount: f32,
	seated: bool = false,
	music_gain: f32 = 0.85,
) {
	_ = dt // Synthesis advances sample-accurately so LFOs stay smooth despite frame jitter
	if a == nil || !a.ready || a.ambient_stream == nil {
		return
	}
	queued := sdl.GetAudioStreamQueued(a.ambient_stream)
	if queued < 0 || int(queued) >= AMB_LOW_WATER {
		return
	}

	alt   := math.is_nan(altitude) ? 0.0 : altitude
	rdist := math.is_nan(river_dist) ? 999.0 : max(river_dist, 0.0)
	wdist := math.is_nan(waterfall_dist) ? 999.0 : max(waterfall_dist, 0.0)
	rain  := math.is_nan(rain_amount) ? 0.0 : rain_amount

	// Smooth spatial target envelopes
	alt_u := clamp((alt - 5.0) / 40.0, 0.0, 1.0)
	wind_target := 0.24 + alt_u * 0.56

	ru := clamp(1.0 - rdist / 24.0, 0.0, 1.0)
	wu := clamp(1.0 - wdist / 26.0, 0.0, 1.0)
	wf_target := wu * wu
	river_target := ru * ru * (1.0 - 0.65 * wf_target)

	brazier_target: f32 = near_brazier ? 1.0 : 0.0
	rain_target: f32    = rain > 0.05 ? clamp((rain - 0.05) / 0.95, 0.0, 1.0) : 0.0
	refuge_target: f32  = seated ? 1.0 : 0.0
	music_target: f32   = clamp(math.is_nan(music_gain) ? 0.0 : music_gain, 0.0, 1.0)

	// Sichuan zhi pentatonic guzheng tuning spanning warm bass to delicate mist harmonics
	gz_scale := [10]f32{146.83, 196.00, 220.00, 246.94, 293.66, 329.63, 392.00, 440.00, 493.88, 587.33}

	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)
	smooth: f32 = 1.0 / (f32(SAMPLE_RATE) * 0.085) // ~85ms click-free spatial transition ramp
	buf: [AMB_CHUNK_SAMPLES]f32

	// Cap chunks written per call so startup fills cleanly without stalling a frame
	for chunks := 0; chunks < 6 && int(queued) < AMB_LOW_WATER; chunks += 1 {
		for i in 0 ..< AMB_CHUNK_SAMPLES {
			a.amb_sample += 1
			if a.amb_sample >= AMB_WRAP_SAMPLES {
				a.amb_sample -= AMB_WRAP_SAMPLES
			}
			t := f32(a.amb_sample) / f32(SAMPLE_RATE)

			// Per-sample gain smoothing eliminates step clicks across chunk boundaries
			a.amb_wind_cur    += (wind_target - a.amb_wind_cur) * smooth
			a.amb_river_cur   += (river_target - a.amb_river_cur) * smooth
			a.amb_wf_cur      += (wf_target - a.amb_wf_cur) * smooth
			a.amb_brazier_cur += (brazier_target - a.amb_brazier_cur) * smooth
			a.amb_rain_cur    += (rain_target - a.amb_rain_cur) * smooth
			a.amb_refuge_cur  += (refuge_target - a.amb_refuge_cur) * smooth
			a.amb_music_cur   += (music_target - a.amb_music_cur) * smooth

			// 1. Mountain Pine Breeze: slow-breathing filtered wind stronger above 5m altitude
			// LFO frequencies are exact multiples of 1/120 Hz for seamless wrapping at 120s.
			w_white := next_white(&a.amb_seed)
			swell1 := 0.62 + 0.38 * math.sin(math.TAU * (0.05 * t))
			swell2 := 0.78 + 0.22 * math.sin(math.TAU * (0.125 * t) + 1.3)
			gust := swell1 * swell2
			wc := 0.032 + 0.034 * gust
			a.wind_lp  = a.wind_lp * (1.0 - wc) + w_white * wc
			a.wind_lp2 = a.wind_lp2 * 0.94 + a.wind_lp * 0.06
			pine_sigh := a.wind_lp - a.wind_lp2 * 0.62
			wind_sig := (pine_sigh * 0.070 * gust + a.wind_lp2 * 0.036) * a.amb_wind_cur
			wind_sig *= (1.0 - 0.20 * a.amb_refuge_cur)

			// 2. Spatial River & Waterfall Murmur: distinct stone-babble vs. deep cascade pool
			wat_white := next_white(&a.amb_seed)
			a.river_lp  = a.river_lp * 0.89 + wat_white * 0.11
			a.river_lp2 = a.river_lp2 * 0.975 + a.river_lp * 0.025
			river_sig: f32 = 0.0
			if a.amb_river_cur > 0.0005 {
				lap := 0.80 + 0.20 * math.sin(math.TAU * (0.45 * t) + 0.7) * math.sin(math.TAU * (0.175 * t))
				river_sig = (a.river_lp - a.river_lp2 * 0.55) * lap * 0.105 * a.amb_river_cur
			}
			wf_sig: f32 = 0.0
			if a.amb_wf_cur > 0.0005 {
				wf_sig = (a.river_lp2 * 0.165 + a.river_lp * 0.052) * a.amb_wf_cur
			}

			// 3. Charcoal Brazier Crackle: cozy low ember hum + occasional tiny spark pops
			brazier_sig: f32 = 0.0
			if a.amb_brazier_cur > 0.0005 {
				b_white := next_white(&a.amb_seed)
				a.ember_lp = a.ember_lp * 0.986 + b_white * 0.014
				ember_breath := 0.76 + 0.24 * math.sin(math.TAU * (0.625 * t))
				ember_sig := a.ember_lp * 0.072 * ember_breath

				if a.amb_brazier_cur > 0.05 {
					a.crackle_timer -= inv_sr
					if a.crackle_timer <= 0.0 {
						// Occasional cozy double-pop cluster, otherwise gentle irregular spacing
						if next_f32_01(&a.amb_seed) < 0.24 {
							a.crackle_timer = 0.045 + next_f32_01(&a.amb_seed) * 0.065
						} else {
							a.crackle_timer = 0.22 + next_f32_01(&a.amb_seed) * 0.70
						}
						a.crackle_env = 0.042 + next_f32_01(&a.amb_seed) * 0.075
						decay_rate := 420.0 + next_f32_01(&a.amb_seed) * 760.0
						a.crackle_mul = math.exp(-inv_sr * decay_rate)
					}
				} else {
					a.crackle_timer = 0.15
				}

				pop_sig: f32 = 0.0
				if a.crackle_env > 0.0005 {
					hp := b_white - a.crackle_lp
					a.crackle_lp = a.crackle_lp * 0.62 + b_white * 0.38
					pop_sig = hp * a.crackle_env
					a.crackle_env *= a.crackle_mul
				}
				brazier_sig = (ember_sig + pop_sig) * a.amb_brazier_cur
			} else {
				a.crackle_timer = 0.15
				a.crackle_env = 0.0
			}

			// 4. Blue-Hour Rain Patter: warm roof sheet + delicate bamboo/tile raindrop pings
			rain_sig: f32 = 0.0
			if a.amb_rain_cur > 0.0005 {
				r_white := next_white(&a.amb_seed)
				a.rain_lp  = a.rain_lp * 0.64 + r_white * 0.36
				a.rain_lp2 = a.rain_lp2 * 0.90 + a.rain_lp * 0.10
				rain_sheet := (a.rain_lp - a.rain_lp2 * 0.72) * 0.060 + a.rain_lp2 * 0.025
				rain_sheet *= (1.0 - 0.35 * a.amb_refuge_cur)

				if a.amb_rain_cur > 0.02 {
					a.drop_timer -= inv_sr
					if a.drop_timer <= 0.0 {
						base_gap := 0.24 - 0.19 * a.amb_rain_cur
						a.drop_timer = max(base_gap + (next_f32_01(&a.amb_seed) - 0.25) * 0.08, 0.022)
						a.drop_env = (0.012 + next_f32_01(&a.amb_seed) * 0.020) * (0.45 + 0.55 * a.amb_rain_cur)
						a.drop_freq = 780.0 + next_f32_01(&a.amb_seed) * 1450.0
						a.drop_phase = 0.0
						drop_decay := 95.0 + next_f32_01(&a.amb_seed) * 140.0
						a.drop_mul = math.exp(-inv_sr * drop_decay)
					}
				} else {
					a.drop_timer = 0.12
				}

				drop_sig: f32 = 0.0
				if a.drop_env > 0.0002 {
					a.drop_phase += math.TAU * a.drop_freq * inv_sr
					if a.drop_phase > math.TAU {
						a.drop_phase -= math.TAU
					}
					drop_sig = math.sin(a.drop_phase) * a.drop_env
					a.drop_env *= a.drop_mul
				}
				rain_sig = (rain_sheet + drop_sig) * a.amb_rain_cur
			} else {
				a.drop_timer = 0.12
				a.drop_env = 0.0
			}

			// 5. Sparse Mountain Guzheng Chamber Bed: gentle plucked pentatonic phrases separated by breathing silence
			music_sig: f32 = 0.0
			if a.amb_music_cur > 0.002 {
				a.gz_next_timer -= inv_sr
				if a.gz_next_timer <= 0.0 {
					// Pick an idle voice (or steal the oldest ringing string)
					slot := 0
					oldest_age: f32 = -1.0
					for v in 0 ..< len(a.gz_voice_active) {
						if !a.gz_voice_active[v] {
							slot = v
							break
						}
						if a.gz_voice_age[v] > oldest_age {
							oldest_age = a.gz_voice_age[v]
							slot = v
						}
					}

					// Step melodically through the pentatonic scale; begin new phrases with a warm tonic anchor
					note_idx := a.gz_last_note
					if a.gz_phrase_rem <= 0 {
						a.gz_phrase_rem = 2 + int(next_u32(&a.gz_seed) % 3) // 2..4 tender notes per phrase
						note_idx = (next_f32_01(&a.gz_seed) < 0.55) ? 4 : 6 // D4 or G4 opening
					} else {
						delta := int(next_u32(&a.gz_seed) % 5) - 2 // -2..+2 scale degrees
						if delta == 0 { delta = 1 }
						note_idx = clamp(a.gz_last_note + delta, 2, 9)
					}
					a.gz_last_note = note_idx
					a.gz_phrase_rem -= 1

					a.gz_voice_active[slot] = true
					a.gz_voice_freq[slot]   = gz_scale[note_idx] * (0.999 + next_f32_01(&a.gz_seed) * 0.002)
					a.gz_voice_phase[slot]  = 0.0
					a.gz_voice_age[slot]    = 0.0
					a.gz_voice_gain[slot]   = 0.026 + next_f32_01(&a.gz_seed) * 0.012
					a.gz_voice_damp[slot]   = 1.15 + f32(note_idx) * 0.10

					// Occasionally accompany the first note of a phrase with a quiet low D3/A3 silk bass note
					if a.gz_phrase_rem >= 2 && next_f32_01(&a.gz_seed) < 0.45 {
						bass_slot := (slot + 1) % len(a.gz_voice_active)
						a.gz_voice_active[bass_slot] = true
						a.gz_voice_freq[bass_slot]   = (next_f32_01(&a.gz_seed) < 0.65) ? gz_scale[0] : gz_scale[2]
						a.gz_voice_phase[bass_slot]  = 0.0
						a.gz_voice_age[bass_slot]    = 0.0
						a.gz_voice_gain[bass_slot]   = 0.022
						a.gz_voice_damp[bass_slot]   = 0.85
					}

					if a.gz_phrase_rem <= 0 {
						// Unhurried mountain silence between phrases (3.4s .. 6.2s)
						a.gz_next_timer = 3.4 + next_f32_01(&a.gz_seed) * 2.8
					} else {
						// Natural breathing rhythm inside a phrase (0.62s .. 1.38s)
						a.gz_next_timer = 0.62 + next_f32_01(&a.gz_seed) * 0.76
					}
				}

				for v in 0 ..< len(a.gz_voice_active) {
					if !a.gz_voice_active[v] {
						continue
					}
					age := a.gz_voice_age[v]
					a.gz_voice_age[v] = age + inv_sr
					if age > 4.2 {
						a.gz_voice_active[v] = false
						continue
					}
					freq := a.gz_voice_freq[v]
					vib := math.sin(math.TAU * 4.5 * age) * 0.0018 * clamp((age - 0.16) * 2.5, 0.0, 1.0)
					bend := 0.009 * math.exp(-age * 46.0)
					a.gz_voice_phase[v] += math.TAU * freq * (1.0 + bend + vib) * inv_sr
					if a.gz_voice_phase[v] > math.TAU {
						a.gz_voice_phase[v] -= math.TAU
					}
					ph := a.gz_voice_phase[v]
					atk := (age < 0.008) ? (age / 0.008) : 1.0
					d := a.gz_voice_damp[v]
					sig := math.sin(ph) * 0.62 * math.exp(-age * d) +
						math.sin(ph * 2.0) * 0.26 * math.exp(-age * (d + 1.6)) +
						math.sin(ph * 3.0) * 0.10 * math.exp(-age * (d + 3.4))
					music_sig += sig * a.gz_voice_gain[v] * atk
				}
				music_sig *= a.amb_music_cur
			}

			buf[i] = soft_limit(wind_sig + river_sig + wf_sig + brazier_sig + rain_sig + music_sig)
		}

		if !sdl.PutAudioStreamData(a.ambient_stream, &buf[0], size_of(buf)) {
			break
		}
		queued += c.int(size_of(buf))
	}
}

// Subtle grounded footstep tap: crisp cobblestone click vs. soft muffled terrace grass brush
audio_play_footstep :: proc(a: ^Audio_State, on_stone: bool) {
	if a == nil || !a.ready {
		return
	}
	// Prefer hiss_stream so footsteps remain instant even during guzheng chords or voice lines
	target := a.hiss_stream != nil ? a.hiss_stream : a.stream
	max_step_queue :: (SAMPLE_RATE * 14 / 100) * size_of(f32)
	if !can_queue(target, max_step_queue) {
		return
	}

	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)
	pitch_jit := 0.88 + next_f32_01(&a.rng_state) * 0.24
	gain_jit  := 0.82 + next_f32_01(&a.rng_state) * 0.32

	if on_stone {
		n :: SAMPLE_RATE * 65 / 1000 // ~65ms dry cobblestone tap
		fade_in  :: SAMPLE_RATE * 2 / 1000
		fade_out :: SAMPLE_RATE * 14 / 1000
		buf: [n]f32
		lp_hi: f32 = 0.0
		lp_lo: f32 = 0.0
		f_body := 168.0 * pitch_jit
		f_tap  := 445.0 * pitch_jit

		for i in 0 ..< n {
			t := f32(i) * inv_sr
			white := next_white(&a.rng_state)
			// Brief band-shaped grit click (~700-2400 Hz)
			lp_hi = lp_hi * 0.68 + white * 0.32
			lp_lo = lp_lo * 0.91 + lp_hi * 0.09
			grit := (lp_hi - lp_lo) * 0.085 * math.exp(-t * 145.0)
			// Subtle stone sole knock
			knock := math.sin(math.TAU * f_body * t) * 0.050 * math.exp(-t * 90.0) +
				math.sin(math.TAU * f_tap * t) * 0.026 * math.exp(-t * 155.0)
			buf[i] = soft_limit((grit + knock) * gain_jit * edge_fade(i, n, fade_in, fade_out))
		}
		_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
	} else {
		n :: SAMPLE_RATE * 105 / 1000 // ~105ms soft grass/earth brush
		fade_in  :: SAMPLE_RATE * 12 / 1000
		fade_out :: SAMPLE_RATE * 28 / 1000
		buf: [n]f32
		lp_brush: f32 = 0.0
		lp_earth: f32 = 0.0
		phase: f32 = 0.0

		for i in 0 ..< n {
			u := f32(i) / f32(n)
			t := f32(i) * inv_sr
			white := next_white(&a.rng_state)
			// Gentle low-pass foliage brush
			lp_brush = lp_brush * 0.84 + white * 0.16
			lp_earth = lp_earth * 0.97 + white * 0.03
			// Soft heel-to-toe earth thud sweeping down gently
			f_thud := (102.0 - 40.0 * u) * pitch_jit
			phase += math.TAU * f_thud * inv_sr
			thud := math.sin(phase) * 0.032 * math.exp(-t * 42.0)
			brush_env := math.sin(u * math.PI) * math.exp(-u * 1.4)
			sample := (lp_brush * 0.048 + lp_earth * 0.032) * brush_env + thud
			buf[i] = soft_limit(sample * gain_jit * edge_fade(i, n, fade_in, fade_out))
		}
		_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
	}
}

// Warm breathy bamboo-fan whoosh + tiny spark crackles when fanning charcoal embers ([F])
audio_play_brazier_fan :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	target := a.hiss_stream != nil ? a.hiss_stream : a.stream
	max_fan_queue :: (SAMPLE_RATE * 30 / 100) * size_of(f32)
	if !can_queue(target, max_fan_queue) {
		return
	}

	n :: SAMPLE_RATE * 42 / 100 // ~0.42s gentle fan puff
	fade_in  :: SAMPLE_RATE * 16 / 1000
	fade_out :: SAMPLE_RATE * 90 / 1000

	Spark :: struct {
		start: int,
		dur:   int,
		amp:   f32,
	}
	sparks: [5]Spark
	for s in 0 ..< len(sparks) {
		start_u := 0.22 + next_f32_01(&a.rng_state) * 0.56
		dur_s   := 0.005 + next_f32_01(&a.rng_state) * 0.008
		sparks[s] = Spark{
			start = int(start_u * f32(n)),
			dur   = max(int(dur_s * f32(SAMPLE_RATE)), 1),
			amp   = 0.035 + next_f32_01(&a.rng_state) * 0.055,
		}
	}

	buf: [n]f32
	lp_hi:   f32 = 0.0
	lp_lo:   f32 = 0.0
	lp_body: f32 = 0.0
	lp_spk:  f32 = 0.0

	for i in 0 ..< n {
		u := f32(i) / f32(n)
		white := next_white(&a.rng_state)

		// Asymmetric fan-stroke swell: crisp rise then warm lingering ember lift
		swell := math.pow(math.sin(u * math.PI), 0.85) * math.exp(-u * 1.15) * 1.65
		// Sweep bandpass brightness upward as air accelerates across the coals
		c_hi := 0.14 + 0.26 * clamp(swell, 0.0, 1.0)
		lp_hi = lp_hi * (1.0 - c_hi) + white * c_hi
		lp_lo = lp_lo * 0.94 + lp_hi * 0.06
		whoosh := (lp_hi - lp_lo * 0.68) * 0.145 * swell

		lp_body = lp_body * 0.975 + white * 0.025
		glow := lp_body * 0.055 * math.sin(u * math.PI)

		spark_sig: f32 = 0.0
		for s in 0 ..< len(sparks) {
			k := i - sparks[s].start
			if k >= 0 && k < sparks[s].dur {
				su := f32(k) / f32(sparks[s].dur)
				hp := white - lp_spk
				lp_spk = lp_spk * 0.58 + white * 0.42
				spark_sig += hp * sparks[s].amp * (1.0 - su) * (1.0 - su)
			}
		}

		buf[i] = soft_limit((whoosh + glow + spark_sig) * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Crisp metallic Qing copper-cash clink (two high inharmonic bronze bell partials)
audio_play_coin :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	// Prefer an idle stream so economy clinks never wait behind a long guzheng chord or voice line
	short_cap :: (SAMPLE_RATE * 9 / 100) * size_of(f32)
	target: ^sdl.AudioStream
	if can_queue(a.stream, short_cap) {
		target = a.stream
	} else if a.hiss_stream != nil && can_queue(a.hiss_stream, short_cap * 2) {
		target = a.hiss_stream
	} else if can_queue(a.stream, MAX_QUEUE_BYTES) {
		target = a.stream
	} else {
		return
	}

	n :: SAMPLE_RATE * 22 / 100 // ~0.22s bright copper-cash clink + tiny bounce
	fade_in  :: SAMPLE_RATE * 1 / 1000
	fade_out :: SAMPLE_RATE * 18 / 1000
	bounce_idx :: SAMPLE_RATE * 44 / 1000 // ~44ms secondary cash-on-cash tap
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	jit := 0.975 + next_f32_01(&a.rng_state) * 0.05
	// Two inharmonic bronze partials (~1:1.59 ratio) evoke pierced square-hole copper cash
	f1 := 2480.0 * jit
	f2 := 3942.0 * jit
	f1_b := f1 * 1.065
	f2_b := f2 * 1.045

	buf: [n]f32
	for i in 0 ..< n {
		t := f32(i) * inv_sr
		s := math.sin(math.TAU * f1 * t) * 0.095 * math.exp(-t * 28.0) +
			math.sin(math.TAU * f2 * t) * 0.058 * math.exp(-t * 42.0)

		if i >= bounce_idx {
			bt := f32(i - bounce_idx) * inv_sr
			s += math.sin(math.TAU * f1_b * bt) * 0.052 * math.exp(-bt * 36.0) +
				math.sin(math.TAU * f2_b * bt) * 0.032 * math.exp(-bt * 52.0)
		}

		buf[i] = soft_limit(s * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Helper for instant UI/timing cues: prefer hiss_stream with a short queue cap,
// falling back to stream only if it also has headroom (never lag behind voice/chords).
@(private = "file")
pick_cue_stream :: proc(a: ^Audio_State, max_bytes: int) -> ^sdl.AudioStream {
	if a.hiss_stream != nil && can_queue(a.hiss_stream, max_bytes) {
		return a.hiss_stream
	}
	if can_queue(a.stream, max_bytes) {
		return a.stream
	}
	return nil
}

// Crisp 60ms porcelain/jade chime tick fired the instant a pour enters the golden sweet spot
audio_play_sweet_tick :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	short_cap :: (SAMPLE_RATE * 10 / 100) * size_of(f32)
	target := pick_cue_stream(a, short_cap)
	if target == nil {
		return
	}

	n :: SAMPLE_RATE * 60 / 1000 // 60ms
	fade_in  :: SAMPLE_RATE * 1 / 1000
	fade_out :: SAMPLE_RATE * 12 / 1000
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	buf: [n]f32
	for i in 0 ..< n {
		t := f32(i) * inv_sr
		s := math.sin(math.TAU * 1760.0 * t) * 0.095 * math.exp(-t * 65.0) +
			math.sin(math.TAU * 2640.0 * t) * 0.035 * math.exp(-t * 90.0)
		buf[i] = soft_limit(s * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Warm 420ms resonant harmonic two-note porcelain bloom for offering a Second Steep
audio_play_second_steep :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	short_cap :: (SAMPLE_RATE * 16 / 100) * size_of(f32)
	target := pick_cue_stream(a, short_cap)
	if target == nil {
		return
	}

	n :: SAMPLE_RATE * 420 / 1000 // 420ms
	note2_idx :: SAMPLE_RATE * 85 / 1000
	attack2   :: SAMPLE_RATE * 4 / 1000
	fade_in   :: SAMPLE_RATE * 4 / 1000
	fade_out  :: SAMPLE_RATE * 60 / 1000
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	buf: [n]f32
	for i in 0 ..< n {
		t := f32(i) * inv_sr
		s := math.sin(math.TAU * 587.33 * t) * 0.095 * math.exp(-t * 7.2) +
			math.sin(math.TAU * 1174.66 * t) * 0.028 * math.exp(-t * 13.0)

		if i >= note2_idx {
			k := i - note2_idx
			t2 := f32(k) * inv_sr
			s2 := math.sin(math.TAU * 880.0 * t2) * 0.085 * math.exp(-t2 * 7.8) +
				math.sin(math.TAU * 1760.0 * t2) * 0.024 * math.exp(-t2 * 14.5)
			if k < attack2 {
				u := f32(k) / f32(attack2)
				s2 *= 0.5 * (1.0 - math.cos(math.PI * u))
			}
			s += s2
		}

		buf[i] = soft_limit(s * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Subtle 180ms dry rice-paper rustle for flipping the [J] Travel Journal and Secret Scrolls
audio_play_page_turn :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	short_cap :: (SAMPLE_RATE * 12 / 100) * size_of(f32)
	target := pick_cue_stream(a, short_cap)
	if target == nil {
		return
	}

	n :: SAMPLE_RATE * 180 / 1000 // 180ms
	fade_in  :: SAMPLE_RATE * 10 / 1000
	fade_out :: SAMPLE_RATE * 20 / 1000

	// Local seed leaves a.rng_state untouched for consistent gameplay/voice randomness
	local_seed: u32 = 0x7E2A5C91
	lp_hi: f32 = 0.0
	lp_lo: f32 = 0.0
	buf: [n]f32

	for i in 0 ..< n {
		u := f32(i) / f32(n)
		white := next_white(&local_seed)
		lp_hi = lp_hi * 0.52 + white * 0.48
		lp_lo = lp_lo * 0.86 + lp_hi * 0.14
		rustle := (lp_hi - lp_lo) * 0.145
		arch := math.sin(u * math.PI)
		env := arch * (0.78 + 0.22 * math.sin(u * math.PI * 2.5))
		buf[i] = soft_limit(rustle * env * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}

// Gentle 360ms hushed pentatonic whisper bell when a traveler whispers a usable rumor insight
audio_play_rumor_chime :: proc(a: ^Audio_State) {
	if a == nil || !a.ready {
		return
	}
	short_cap :: (SAMPLE_RATE * 14 / 100) * size_of(f32)
	target := pick_cue_stream(a, short_cap)
	if target == nil {
		return
	}

	n :: SAMPLE_RATE * 360 / 1000 // 360ms
	fade_in  :: SAMPLE_RATE * 8 / 1000
	fade_out :: SAMPLE_RATE * 45 / 1000
	inv_sr: f32 = 1.0 / f32(SAMPLE_RATE)

	buf: [n]f32
	for i in 0 ..< n {
		t := f32(i) * inv_sr
		s := math.sin(math.TAU * 659.25 * t) * 0.072 * math.exp(-t * 8.5) +
			math.sin(math.TAU * 987.77 * t) * 0.044 * math.exp(-t * 11.5) +
			math.sin(math.TAU * 1321.0 * t) * 0.026 * math.exp(-t * 15.0)
		buf[i] = soft_limit(s * edge_fade(i, n, fade_in, fade_out))
	}
	_ = sdl.PutAudioStreamData(target, &buf[0], size_of(buf))
}
