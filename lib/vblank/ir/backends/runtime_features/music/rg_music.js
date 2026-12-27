/*
 * The music player, the sound effects and the pitch wobble, swell and shape stepping that only
 * notes do. A port of rg_music.c, function for function (that file says every rule and the layout
 * of rg_game_music and rg_game_effects). A runtime feature (backends/runtime_features.rb), joined
 * into the script after rg_sound.js for a game that plays a tune or a sound effect, so it reads the
 * sound runtime's own voices as if it were written there. A game with neither builds without it.
 *
 * Its share of the sound runtime's hooks: the timer's wakes before a blank (sound_wakes_before_blank),
 * the blank's wake (sound_frame, after the mixer's slice is made if the game has the mix feature), the
 * blank passed (sound_frame_ended), and a voice the game's own beep, wave or stop_wave took
 * (voice_taken_by_game).
 */

/* A song's notes on a recording are sounded by the mixer, when the game has the mix feature. A
 * recorded part can only exist in a game that has it (a recording is a declaration of the mix), so
 * a game with music and no recordings builds without the mixer: these then answer that nothing is
 * sounding, and no part ever asks. Asked once, as the script loads: a function declaration is
 * available from anywhere in the script, so the answer does not depend on which file comes first. */
const MUSIC_MIXES = typeof rg_mix_start_music_note === "function";
function mixer_start_note(effect, lane, rank, sound, loudness, cuts) {
  return MUSIC_MIXES ? rg_mix_start_music_note(effect, lane, rank, sound, loudness, cuts) : 0;
}
function mixer_glide_note(effect, lane, sound, loudness) {
  return MUSIC_MIXES ? rg_mix_glide_music_note(effect, lane, sound, loudness) : 0;
}
function mixer_release_note(effect, lane) { return MUSIC_MIXES ? rg_mix_release_music(effect, lane) : 0; }
function mixer_release_all_notes() { if (MUSIC_MIXES) rg_mix_release_all_music(); }
function mixer_rescale_note(lane, loudness) { return MUSIC_MIXES ? rg_mix_rescale_music(lane, loudness) : 0; }
function mixer_record_peak() {} // the JavaScript mixer keeps no peak

const PARTS_MOST = 20;
const NUMBERS_PER_NOTE = 6;
const PART_SQUARE = 0, PART_WAVE = 1, PART_NOISE = 2, PART_RECORDED = 3;
// A part on one of the FM chip's voices, which the log names from FM_FIRST_VOICE (IR::Tunes::FM_CHANNEL): only its log is made here.
const FM_FILE_PATCH = 1 << 24, FM_PATCH_BYTES = 46; // a patch of the start file is the first plus where it is there; its bytes (Computer::SoundLog::FM_FILE_PATCH)
const PART_FM = 4, FM_FIRST_VOICE = 5, FM_VOICES = 6;
function SONG_COUNT() { return rg_game_music[0]; }
const SONG_STARTS = 1;
const NUMBERS_PER_SONG = 8; // five numbers, then the loop's whole frames, its fraction in 65536ths, and the count's value at the first time round's end
const NUMBERS_PER_PART = 11; // six numbers, then where the part comes round at and to when it loops on its own (0 and 0 when it does not), then
// the loop's whole frames, its fraction in 65536ths and the count's value at the first time round's end (all 0 for a loop of whole frames)
function EFFECT_COUNT() { return rg_game_effects[0]; }
function NOTES_PUT_IN_WAVEFORMS() { return rg_game_effects[1]; }
// A note's sixth number: set on a drum hit that says whether it rattles, its noise bits above; set
// on a wave note that names a waveform of its own, that waveform's number above (rg_music.c's).
const HAS_NOISE_BITS = 1 << 11, NOISE_BITS_AT = 12, NOISE_BITS = 0xF, HAS_WAVE = 1 << 16, WAVE_AT = 17;
// Set on a square or noise note that falls (Audio::NoteFall): its row of note_sounds is above it, from FALL_AT.
const HAS_FALL = 1 << 30, FALL_AT = 17, FALL_ROW_BITS = 0xFFF;
function EFFECTS_CUT_NOTES() { return rg_game_effects[4]; } // 1 where an effect's note takes its part's own voice
function EFFECT_COUNT_AT_SONG_START() { return rg_game_effects[5]; } // where a song's start sets the tempo count, -1 for nowhere
// The sound driver's habits, a bit each (rg_music.c's EFFECT_DRIVER_HABITS and HABIT_ bits).
const HABIT_TUNE_TEMPO = 1, HABIT_STARTS_ON_TICK = 2, HABIT_SILENT_STOPS_TICKS = 4, HABIT_EFFECTS_TAKE_VOICES = 8, HABIT_KEEPS_LAST_REQUEST = 16, HABIT_CALL_ROUNDS_TICKS = 32, HABIT_CALL_WAITS_FOR_LOOP = 64;
function EFFECTS_ON_TUNE_TEMPO() { return rg_game_effects[6] & HABIT_TUNE_TEMPO; } // the count is the tune's tempo
function EFFECTS_AT_ONCE() { return rg_game_effects[6] >> 8; } // the most effects of no group running at once, nought for no cap
function EFFECTS_START_ON_TICK() { return rg_game_effects[6] & HABIT_STARTS_ON_TICK; } // an effect starts only on a wake holding a tick
function EFFECTS_TAKE_VOICES() { return rg_game_effects[6] & HABIT_EFFECTS_TAKE_VOICES; } // a voice an effect sounded on stays silent for the song
function SILENT_MUSIC_STOPS_TICKS() { return rg_game_effects[6] & HABIT_SILENT_STOPS_TICKS; } // the count stands still while the music is at volume 0
function KEEPS_LAST_REQUEST() { return rg_game_effects[6] & HABIT_KEEPS_LAST_REQUEST; } // a wake hears only the last effect and song asked before it
const EFFECT_ROWS = 7;
const NUMBERS_PER_EFFECT = 6;
const EFFECT_SONG = 0, EFFECT_NOTES = 1, EFFECT_RANK = 2, EFFECT_GROUP = 3, EFFECT_PRIORITY = 4, EFFECT_KEEPS_VOICES = 5;
const EFFECTS_MOST = 512;

/* --- the player --- */

let wanted = -1;
let playing = -1;
let ended = -1;
let stops = 0;
let stops_seen = 0;
let music_held = false; // the game called hold_music: the tune stays where it is

let song = 0; /* where the playing song's numbers start in rg_game_music */
let song_frame = 0;
let song_end = 0; /* the frame this time round ends on (an exact loop moves it each time round) */
let loop_phase = 0; /* ...and where it stood as this time round started (the part's own, while a part that loops on its own plays) */
let loop_started = 0; /* ...and as the first time round started (the same) */
let loop_fraction = 0; /* where the count of the loop's fraction of a frame has got to, in 65536ths */
let voices_taken = 0; /* a bit a console voice a sound effect has sounded on since the song started */
let part_count = 0;
const parts = [];
for (let i = 0; i < PARTS_MOST; i++) parts.push(null);

let level_variable = null; /* reads the game's music volume, for a game that keeps one */
let level = -1;
let song_level = -1;   // the level the song's notes play at on this wake (rg_music.c's song_level)
let level_picked = -1; // ...and the music volume the program last picked up

let holding = [];

/* --- the program's clock (rg_music.c says how it is counted) --- */

function TIMER_CLOCK() { return rg_game_effects[2] == 1; }
// A driver woken by the vertical blank (rg_music.c's DRIVER_ON_BLANK).
function DRIVER_ON_BLANK() { return rg_game_effects[2] == 2; }
function TIMER_NUMBERS_AT() { return EFFECT_ROWS + EFFECT_COUNT() * NUMBERS_PER_EFFECT + EFFECT_COUNT(); }
function WAKE_UNITS() { return rg_game_effects[TIMER_NUMBERS_AT()]; }
// How many units before a blank the console makes the slice of mixed sound that blank ends
// (IR::SoundTimeline#mix_moment): nought where it makes it at the blank.
function MIX_EARLY_UNITS() { return rg_game_effects[TIMER_NUMBERS_AT() + 4]; }
function FRAME_UNITS() { return TIMER_CLOCK() || DRIVER_ON_BLANK() ? rg_game_effects[TIMER_NUMBERS_AT() + 1] : 1; }
function FIRST_UNITS() {
  const at = TIMER_NUMBERS_AT();
  return (rg_game_effects[at + 2] >>> 0) * 4294967296 + (rg_game_effects[at + 3] >>> 0);
}
let next_wake = -1;
let woken = 0;
let walked = -1;

/* --- the requests (rg_music.c's) --- */

const REQUEST_EFFECT = 0, REQUEST_SONG = 1, REQUEST_STOP = 2, REQUEST_HOLD = 3, REQUEST_LEVEL = 4;
const RANK_PASS_END = 0, RANK_BLANK_WAKE = 1, RANK_ROW = 2, RANK_CALL = 3, RANK_TIMER_WAKE = 4;
let requests = []; // every request kept until a wake picks it up, as many as the game sends
let requests_sent = 0;

function CALL_ROUNDS_TICKS() { return rg_game_effects[6] & HABIT_CALL_ROUNDS_TICKS; }
function CALL_WAITS_FOR_LOOP() { return rg_game_effects[6] & HABIT_CALL_WAITS_FOR_LOOP; }
function requests_wait() { return TIMER_CLOCK() || DRIVER_ON_BLANK() || KEEPS_LAST_REQUEST(); }

function pick_up(request) {
  switch (request.kind) {
    case REQUEST_EFFECT:
      if (request.value >= 0) request_effect(request.value);
      break;
    case REQUEST_SONG:
      if (request.value >= 0) wanted = request.value;
      break;
    case REQUEST_STOP:
      wanted = -1;
      stops++;
      break;
    case REQUEST_HOLD: music_held = request.value !== 0; break;
    default: level_picked = request.value; break;
  }
}

function deliver(kind, value, at, rank) {
  const request = { kind, value, rank, order: ++requests_sent, at };
  if (!requests_wait()) {
    pick_up(request);
    return;
  }
  requests.push(request);
}

// The music volume a pass leaves: on the timer clock it takes the place of one kept for the same wake
// (rg_music.c's deliver_level).
function deliver_level(value) {
  if (TIMER_CLOCK() && next_wake >= FRAME_UNITS()) {
    const kept = requests.findIndex((request) => request.kind === REQUEST_LEVEL);
    if (kept >= 0) {
      requests[kept] = { kind: REQUEST_LEVEL, value, rank: RANK_PASS_END, order: ++requests_sent, at: FRAME_UNITS() };
      return;
    }
  }
  deliver(REQUEST_LEVEL, value, FRAME_UNITS(), RANK_PASS_END);
}

function deliver_plain(kind, value) { deliver(kind, value, FRAME_UNITS(), RANK_PASS_END); }

function request_slot(kind) { return kind === REQUEST_EFFECT ? 1 : kind === REQUEST_SONG || kind === REQUEST_STOP ? 2 : 0; }

function pick_up_before(at, rank, last_only) {
  const due = [];
  const kept = [];
  for (const request of requests) (request.at < at || (request.at === at && request.rank < rank) ? due : kept).push(request);
  requests = kept;
  due.sort((a, b) => a.at - b.at || a.rank - b.rank || a.order - b.order);
  const last = [-1, -1, -1];
  if (last_only) due.forEach((request, i) => { last[request_slot(request.kind)] = i; });
  due.forEach((request, i) => {
    const slot = request_slot(request.kind);
    if (!last_only || slot === 0 || last[slot] === i) pick_up(request);
  });
}

function pick_up_requests_here() {
  rg_sound_play_own_for_here();
  pick_up_before(Infinity, RANK_TIMER_WAKE, false);
}

function refuse_unknown_song(number) {
  if (number < 0 || number >= SONG_COUNT()) rg_fault(`there is no song number ${number}`);
}

function rg_music_request(number) {
  refuse_unknown_song(number);
  deliver_plain(REQUEST_SONG, number);
}

function rg_music_request_one_of(songs, count, which) {
  if (which >= 0 && which < count) refuse_unknown_song(songs[which]);
  deliver_plain(REQUEST_SONG, which >= 0 && which < count ? songs[which] : -1);
}

function rg_music_request_at_row(number, at) {
  refuse_unknown_song(number);
  deliver(REQUEST_SONG, number, at, RANK_ROW);
}

function rg_music_row_request_one_of(songs, count, which, at) {
  if (which >= 0 && which < count) refuse_unknown_song(songs[which]);
  deliver(REQUEST_SONG, which >= 0 && which < count ? songs[which] : -1, at, RANK_ROW);
}

function rg_music_stop() { deliver_plain(REQUEST_STOP, 0); }

// A `now:` request on the timer has just been sent, at row 0 (rg_music.c's rg_music_call_made).
function rg_music_call_made() {
  const call = requests[requests.length - 1];
  if (level_variable) deliver_level(level_variable());
  call.rank = RANK_CALL;
  for (const request of requests) {
    if (request.rank !== RANK_PASS_END || request.at !== FRAME_UNITS()) continue;
    request.at = 0;
    request.rank = RANK_CALL;
  }
}

// The tune stays where it is, or carries on (Reference::Player#hold).
function rg_music_hold(held) { deliver_plain(REQUEST_HOLD, held !== 0 ? 1 : 0); }

function rg_music_follow_level(variable) { level_variable = variable; }


/* Where song number +number+'s numbers start, from its length on. */
function song_numbers(number) { return rg_game_music[SONG_STARTS + number]; }

/* The part of song number +number+ written at +part+ (a place in rg_game_music), as a walk of its
 * notes. Gives back the walk and where the song's next part is written. */
function read_part(number, part, again, squares_met) {
  const kind = rg_game_music[part], first = rg_game_music[part + 4], after = rg_game_music[part + 5];
  const first_notes = part + NUMBERS_PER_PART;
  const after_notes = first_notes + NUMBERS_PER_NOTE * first;
  const voice = kind === PART_WAVE ? RG_WAVE_VOICE
    : kind === PART_NOISE ? RG_NOISE_VOICE
      : kind === PART_RECORDED ? 0
        : kind === PART_FM ? FM_FIRST_VOICE + rg_game_music[part + 3] + squares_met.fms++
          : ++squares_met.count;
  if (squares_met.count > RG_SQUARE_VOICES) {
    rg_fault(`song number ${number} has more parts on the square wave than the ${RG_SQUARE_VOICES} there are`);
  }
  const walk = { notes: again ? after_notes : first_notes, count: again ? after : first, next: 0, kind, voice,
    number: rg_game_music[part + 1], tone: rg_game_music[part + 2], fade: rg_game_music[part + 3],
    again_notes: again ? first_notes : after_notes, again_count: again ? first : after,
    loop_end: rg_game_music[part + 6], loop_from: rg_game_music[part + 7], frame: again ? rg_game_music[part + 7] : 0,
    exact_whole: rg_game_music[part + 8], exact_fraction: rg_game_music[part + 9], exact_count: rg_game_music[part + 10],
    exact_phase: (rg_game_music[part + 10] - rg_game_music[part + 9]) & 0xFFFF, exact_start: (rg_game_music[part + 10] - rg_game_music[part + 9]) & 0xFFFF };
  return [walk, after_notes + NUMBERS_PER_NOTE * after];
}

// The instrument each FM voice last loaded, -1 for none (Reference::Player's @fm_patches).
const fm_patches = new Array(FM_VOICES).fill(-1);
// The voice a play has borrowed, 0 for none, and the instrument the song last loaded on each FM voice (rg_music.c's).
let lent_voice = 0;
const song_patches = new Array(FM_VOICES).fill(-1);

function song_patches_set(part, instrument) {
  const at = part.voice - FM_FIRST_VOICE, held = fm_patches[at];
  fm_patches[at] = song_patches[at] = instrument;
  return held;
}

function start_walks(again) {
  let part = song + NUMBERS_PER_SONG;
  const squares_met = { count: 0, fms: 0 };
  for (let i = 0; i < part_count; i++) {
    const [walk, next] = read_part(playing, part, again, squares_met);
    parts[i] = walk;
    part = next;
  }
  fm_patches.fill(-1);
}

function scaled_volume(volume) { return (volume * level) >> LEVEL_SHIFT(); }

function wave_quarters_at(volume) {
  if (volume < 0) volume = 0;
  if (volume >= VOLUMES) volume = VOLUMES - 1;
  return rg_game_sound_rules[WAVE_QUARTERS + volume];
}

function log_held_loudness(note) {
  if (note.voice === 0) rg_sound_log(`mixer_loudness ${note.lane} ${scaled_volume(note.volume)}`);
  else rg_sound_log(`loudness ${note.voice} ${scaled_volume(note.volume)}`);
}

function hold_note(note) {
  let at = 0;
  while (at < holding.length && (holding[at].voice !== note.voice || (note.voice === 0 && holding[at].lane !== note.lane))) at++;
  holding[at] = note;
  log_held_loudness(note);
}

function follow_level(now) {
  if (now === level) return;
  level = now;
  for (const note of holding) {
    if (note.volume <= 0) continue;
    if (note.voice === 0 && !mixer_rescale_note(note.lane, scaled_volume(note.volume))) continue;
    if (note.voice !== 0 && note.voice === lent_voice) continue;
    log_held_loudness(note);
    if (note.voice === 0 || note.voice >= FM_FIRST_VOICE) continue;
    if (note.voice === RG_WAVE_VOICE) {
      wave_set_loudness(wave_quarters_at(scaled_volume(note.volume)));
    } else {
      square_restrike(note, scaled_volume(note.volume));
    }
  }
}

/* A held square note struck again at a new music volume, at the duty and the pitch it has
 * (rg_music.c's square_restrike). */
function square_restrike(note, volume) {
  const square = squares[note.voice - 1];
  const { wave_ticks, slid_ticks, eighths_high } = square;
  square_start(note.voice, note.wave_ticks, note.eighths_high, volume, note.fade, 0);
  if (shapes[note.voice].steps) square.eighths_high = eighths_high;
  if ((wobbles[note.voice].vibrato & VIBRATO_FOUR_BITS) && wave_ticks !== 0) {
    square.wave_ticks = wave_ticks;
    square.slid_ticks = slid_ticks;
  }
}

/* --- a pitch that wobbles (rg_sound.c's own section says how) --- */

function still_wobble() { return { vibrato: 0, wait: 0, left: 0, rising: 0, steps: 0, ticks: 0 }; }
const wobbles = Array.from({ length: FM_FIRST_VOICE + FM_VOICES }, still_wobble);
const WOBBLED_VOICES = [1, 2, 3, ...Array.from({ length: FM_VOICES }, (_, i) => FM_FIRST_VOICE + i)]; // the voices that can wobble

function note_vibrato(note) {
  const flags = rg_game_music[note + 4];
  return flags & HAS_VIBRATO ? (flags >>> VIBRATO_AT) & VIBRATO_BITS : 0;
}

function wobble_start(voice, note) {
  if (voice === RG_NOISE_VOICE) return;
  const vibrato = rg_game_music[note + 1] === 0 ? 0 : note_vibrato(note);
  const was = wobbles[voice];
  if ((vibrato & VIBRATO_FOUR_BITS) === 0) {
    was.vibrato = 0;
    was.steps = 0;
    return;
  }
  const carries = rg_game_music[note + 5] & CARRIES_VIBRATO;
  wobbles[voice] = { vibrato, wait: vibrato >> VIBRATO_AFTER_AT, left: carries ? was.left : 0, rising: carries ? was.rising : 0,
                     steps: 0, ticks: rg_game_music[note + 3] };
}

function wobble_stop(voice) {
  if (voice !== RG_NOISE_VOICE) wobbles[voice].vibrato = 0;
}

function step_wobbles() {
  for (const voice of WOBBLED_VOICES) {
    const moving = wobbles[voice];
    const depth = moving.vibrato & VIBRATO_FOUR_BITS;
    if (depth === 0 || held_still(voice)) continue;
    if (moving.wait > 0) {
      moving.wait--;
      continue;
    }
    if (moving.left === 0) {
      moving.rising = moving.rising ? 0 : 1;
      moving.left = ((moving.vibrato >> VIBRATO_SPEED_AT) & VIBRATO_FOUR_BITS) + 1; // kept less one
      const steps = moving.rising ? Math.trunc((depth + 1) / 2) : -Math.trunc(depth / 2);
      if (steps !== moving.steps) rg_sound_log(`wobble ${voice} ${steps}`);
      moving.steps = steps;
    }
    moving.left--;
    if (voice >= FM_FIRST_VOICE) continue; // the chip's pitch is the cartridge's; only the log says it
    let count = PITCH_COUNT_TOP - moving.ticks + moving.steps;
    if (count < 0) count = 0;
    if (count > PITCH_COUNT_TOP - 1) count = PITCH_COUNT_TOP - 1;
    if (voice === RG_WAVE_VOICE) {
      if (wave.wave_ticks !== 0) wave.wave_ticks = PITCH_COUNT_TOP - count;
    } else if (squares[voice - 1].wave_ticks !== 0) {
      squares[voice - 1].slid_ticks = PITCH_COUNT_TOP - count;
    }
  }
}

/* A square note's shapes, by its voice: rg_sound.c's shape_walk. */
const shapes = [null, { bits: 0, frame: 0, steps: 0 }, { bits: 0, frame: 0, steps: 0 }];
const EIGHTHS_OF_SHAPE = [1, 2, 4, 6];

function shape_at(bits, frame) { return (bits >> (2 * (frame % 4))) & 3; }

function note_eighths(part, note) {
  const flags = rg_game_music[note + 5];
  return flags & HAS_DUTY ? EIGHTHS_OF_SHAPE[shape_at(flags, 0)] : part.tone;
}

function shape_start(voice, note) {
  swell_stop(voice);
  if (voice > RG_SQUARE_VOICES) return;
  const flags = rg_game_music[note + 5];
  const bits = rg_game_music[note + 1] !== 0 && (flags & HAS_DUTY) ? flags & DUTY_BITS : 0;
  let steps = 0;
  for (let frame = 1; frame < 4; frame++) if (shape_at(bits, frame) !== shape_at(bits, 0)) steps = 1;
  shapes[voice] = { bits, frame: 0, steps };
}

function shape_stop(voice) {
  if (voice <= RG_SQUARE_VOICES) shapes[voice].steps = 0;
  swell_stop(voice);
}

/* A song's swelling note held under the music volume, by its voice: rg_sound.c's swell_walk. */
const swells = [null, { active: 0 }, { active: 0 }, { active: 0 }, { active: 0 }];

function swell_stop(voice) {
  swells[voice].active = 0;
}

function swell_strike(voice, swell, volume, fade) {
  if (voice === RG_NOISE_VOICE) noise_start(swell.wave_ticks, swell.eighths_high, volume, fade);
  else square_start(voice, swell.wave_ticks, swell.eighths_high, volume, fade, 0);
}

function swell_start(voice, note, eighths_high, volume, fade) {
  if (rg_game_music[note + 1] === 0 || !(fade & FADE_UP) || (fade & FADE_STEP_BITS) === 0) return;
  swells[voice] = { active: 1, step: fade & FADE_STEP_BITS, volume, counted: 0, swelling: 1,
                    wave_ticks: rg_game_music[note + 3], eighths_high };
}

/* rg_sound.c's step_swells: each struck again where the music volume sets, then counted a frame. */
function step_swells() {
  const ceiling = (LOUDEST * level) >> LEVEL_SHIFT();
  for (let voice = 1; voice <= RG_NOISE_VOICE; voice++) {
    const swell = swells[voice];
    if (!swell.active) continue;
    if (swell.swelling ? swell.volume >= ceiling && ceiling < LOUDEST : swell.volume > ceiling) {
      swell.volume = ceiling;
      swell.counted = 0;
      swell.swelling = 0;
      rg_sound_log(`loudness ${voice} ${ceiling}`);
      swell_strike(voice, swell, ceiling, 0);
    } else if (!swell.swelling && swell.volume < ceiling) {
      swell.counted = 0;
      swell.swelling = 1;
      rg_sound_log(`loudness ${voice} ${swell.volume} ${FADE_UP | swell.step}`);
      swell_strike(voice, swell, swell.volume, FADE_UP | swell.step);
    }
    if (!swell.swelling || swell.volume >= LOUDEST) continue;
    swell.counted += COUNTED_A_FRAME();
    while (swell.counted >= swell.step * 256 && swell.volume < LOUDEST) {
      swell.counted -= swell.step * 256;
      swell.volume++;
    }
  }
}

function step_shapes() {
  for (let voice = 1; voice <= RG_SQUARE_VOICES; voice++) {
    const walk = shapes[voice];
    if (!walk.steps || held_still(voice)) continue;
    const now = shape_at(walk.bits, walk.frame);
    if (walk.frame > 0 && now !== shape_at(walk.bits, walk.frame - 1)) rg_sound_log(`duty ${voice} ${now}`);
    squares[voice - 1].eighths_high = EIGHTHS_OF_SHAPE[now];
    walk.frame++;
  }
}

function silence_voice(voice) {
  wobble_stop(voice);
  shape_stop(voice);
  switch (voice) {
    case RG_WAVE_VOICE: wave_set_loudness(0); break;
    case RG_NOISE_VOICE: noise_start(0, hiss.bits, 0, 0); break;
    default: square_start(voice, 0, 0, 0, 0, 0); break;
  }
}

function rest_on(part) {
  if (part.kind === PART_FM) wobble_stop(part.voice);
  else if (part.kind !== PART_RECORDED) silence_voice(part.voice);
}

/* --- who holds a console voice --- */

function ORDER_MASK() { return rg_game_sound_rules[WAVE_QUARTERS + VOLUMES]; }
const holders = [0, 0, 0, 0, 0];

// Is the note on +voice+ the held tune's? A sound effect on a voice keeps moving.
// An FM voice is never a sound effect's, so the held tune holds it still.
function held_still(voice) { return music_held && (voice >= FM_FIRST_VOICE || (holders[voice] & ORDER_MASK()) === 0); }
const holder_order = [];

function claim_voice(voice, rank, sounds) {
  if (holders[voice] > rank) return 0;
  if (!holder_order.includes(voice)) holder_order.push(voice);
  holders[voice] = sounds ? rank : 0;
  return 1;
}

function note_sounds(kind, pitch, volume, fade) {
  if (pitch === 0) return 0;
  if ((fade & FADE_UP) && (fade & FADE_STEP_BITS) && (kind === PART_SQUARE || kind === PART_NOISE)) return 1;
  if (volume <= 0) return 0;
  return kind !== PART_WAVE || wave_quarters_at(volume) !== 0 ? 1 : 0;
}

function wave_put_in(which) {
  if (which === loaded_waveform) return;
  wave_load(which);
}

function silence_song() {
  rg_sound_log("stop_music");
  for (let i = 0; i < part_count; i++) {
    if (parts[i].kind === PART_RECORDED || (parts[i].kind !== PART_FM && (holders[parts[i].voice] & ORDER_MASK()) !== 0)) continue;
    rest_on(parts[i]);
  }
  for (let voice = 1; voice <= RG_NOISE_VOICE; voice++) {
    if ((holders[voice] & ORDER_MASK()) === 0) holders[voice] = 0;
  }
  holding = [];
  song_patches.fill(-1);
  mixer_release_all_notes();
}

function switch_to_wanted_song() {
  if (ended >= 0) {
    if (wanted === ended && stops === stops_seen) {
      if (playing >= 0) silence_song();
      playing = -1;
      return false;
    }
    ended = -1;
  }
  if (wanted === playing && stops === stops_seen) return false;

  stops_seen = stops;
  music_held = false;
  voices_taken = 0;
  if (playing >= 0) silence_song();
  playing = wanted;
  walked = -1;
  song_frame = 0;
  part_count = 0;
  if (playing < 0) return true;

  song = song_numbers(playing);
  song_end = rg_game_music[song];
  loop_fraction = rg_game_music[song + 7];
  loop_phase = (rg_game_music[song + 7] - rg_game_music[song + 6]) & 0xFFFF;
  loop_started = loop_phase;
  part_count = rg_game_music[song + 4];
  if (part_count > PARTS_MOST) rg_fault(`song number ${playing} has ${part_count} parts, and the most is ${PARTS_MOST}`);
  start_walks(0);
  if (NOTES_PUT_IN_WAVEFORMS()) return true;
  for (let i = 0; i < part_count; i++) {
    if (parts[i].kind !== PART_WAVE) continue;
    wave_load(parts[i].tone);
    break;
  }
  return true;
}

function play_recorded_note(part, note) {
  const pitch = rg_game_music[note + 1], loudness = rg_game_music[note + 2], sound = rg_game_music[note + 3];
  if (pitch === 0 || loudness <= 0) {
    mixer_release_note(-1, part.tone);
  } else {
    const numbers = 1 + sound * NUMBERS_PER_NOTE_SOUND;
    const heard_loudness = song_level >= 0 ? scaled_volume(loudness) : loudness;
    const heard = rg_game_music[note + 5] & GLIDES
      ? mixer_glide_note(-1, part.tone, numbers, rg_game_music[note + 5] & GLIDE_KEEPS_LOUDNESS ? -1 : heard_loudness)
      : mixer_start_note(-1, part.tone, rg_game_music[song + 3], numbers, heard_loudness, 0);
    if (!heard) return;
  }
  rg_sound_log(`note ${playing} ${pitch}`);
  if (song_level >= 0) hold_note({ voice: 0, lane: part.tone, volume: pitch === 0 ? 0 : loudness, wave_ticks: 0, eighths_high: 0, fade: 0 });
}

function note_fade(part, note) {
  const flags = rg_game_music[note + 4];
  if (flags & HAS_FADE) return flags & (FADE_UP | FADE_STEP_BITS);
  return part.kind === PART_NOISE ? part.fade : 0;
}

function note_slide(note) { return (rg_game_music[note + 4] >> SLIDE_AT) & SLIDE_BITS; }

function note_pan(note) { return (rg_game_music[note + 4] >>> PAN_AT) & PAN_BITS; }

// A drum hit's noise bits, and a wave note's waveform: its own where it named one, else its part's.
function note_noise_bits(part, note) {
  const own = rg_game_music[note + 5];
  return own & HAS_NOISE_BITS ? (own >> NOISE_BITS_AT) & NOISE_BITS : part.tone;
}

function note_waveform(part, note) {
  const own = rg_game_music[note + 5];
  return own & HAS_WAVE ? own >>> WAVE_AT : part.tone;
}

// The log's line for a note on the wave or noise voice, with the waveform or the noise bits after
// it where the note named its own.
function log_wave_or_noise(what, who, part, pitch, note) {
  const own = rg_game_music[note + 5] & (part.kind === PART_WAVE ? HAS_WAVE : HAS_NOISE_BITS);
  if (!own) {
    rg_sound_log(`${what} ${who} ${part.number} ${pitch}`);
  } else {
    rg_sound_log(`${what} ${who} ${part.number} ${pitch} ${part.kind === PART_WAVE ? note_waveform(part, note) : note_noise_bits(part, note)}`);
  }
}

function note_falls(note) {
  return (rg_game_music[note + 5] & HAS_FALL) !== 0;
}

// The four numbers of a note's fall, from its row of note_sounds: the steps, the 256ths of a frame to its first drop and
// between drops, and the attenuation it starts at (-1 for none).
function note_fall(note) {
  const at = 1 + ((rg_game_music[note + 5] >> FALL_AT) & FALL_ROW_BITS) * NUMBERS_PER_NOTE_SOUND;
  return [rg_game_note_sounds[at], rg_game_note_sounds[at + 1], rg_game_note_sounds[at + 2], rg_game_note_sounds[at + 3] - 1];
}

// How many 256ths of a frame later a note's first drop falls on this time round of a song that keeps the fraction of a
// frame its loop has, than on the first (IR::Tunes.fall_shift).
function fall_shift(note) {
  const place = (rg_game_music[note] >>> 16) << 8;
  return ((((loop_phase + place) & 0xFFFF) - ((loop_started + place) & 0xFFFF)) + 128) >> 8;
}

function log_voice_set(voice, who, pitch, volume, note, shift) {
  const flags = rg_game_music[note + 4];
  const after = [flags & HAS_FADE ? flags & (FADE_UP | FADE_STEP_BITS) : -1,
                 flags & HAS_SLIDE ? note_slide(note) : -1,
                 flags & HAS_VIBRATO ? note_vibrato(note) | (rg_game_music[note + 5] & CARRIES_VIBRATO ? VIBRATO_CARRIES_LOGGED : 0) : -1,
                 note_pan(note) || -1,
                 rg_game_music[note + 5] & HAS_DUTY ? rg_game_music[note + 5] & DUTY_BITS : -1];
  if (note_falls(note)) {
    const fall = note_fall(note);
    fall[1] += shift;
    after.push(...fall);
  }
  while (after.length > 0 && after[after.length - 1] < 0) after.pop();
  rg_sound_log([`voice ${voice} ${who} ${pitch} ${volume}`, ...after].join(" "));
}

function play_note(part, note) {
  if (part.kind === PART_RECORDED) {
    play_recorded_note(part, note);
    return;
  }

  const pitch = rg_game_music[note + 1], volume = rg_game_music[note + 2], ticks = rg_game_music[note + 3];
  // A voice a play has borrowed: the part carries on in time, silent, and what it would load is kept.
  if (lent_voice !== 0 && part.voice === lent_voice) {
    if (part.kind === PART_FM && note_sounds(part.kind, pitch, volume, 0)) song_patches_set(part, ticks);
    return;
  }
  if (EFFECTS_TAKE_VOICES() && (voices_taken & (1 << part.voice))) return;
  if (part.kind === PART_FM) {
    play_fm_note(part, note);
    return;
  }
  if (!claim_voice(part.voice, rg_game_music[song + 3], note_sounds(part.kind, pitch, volume, note_fade(part, note)))) return;

  const written = pitch === 0 ? 0 : volume;
  const sounded = song_level >= 0 ? scaled_volume(written) : written;
  const fade = note_fade(part, note);
  rg_sound_log(`note ${playing} ${pitch}`);
  log_voice_set(part.voice, playing, pitch, volume, note, fall_shift(note));
  wobble_start(part.voice, note);
  shape_start(part.voice, note);
  sides[part.voice] = note_pan(note);
  switch (part.kind) {
    case PART_WAVE:
      if (song_level >= 0) hold_note({ voice: part.voice, lane: 0, volume: written, wave_ticks: 0, eighths_high: 0, fade: 0 });
      if (pitch === 0) {
        rg_sound_log("stop_wave");
        rest_on(part);
      } else {
        log_wave_or_noise("part_wave", playing, part, pitch, note);
        if (NOTES_PUT_IN_WAVEFORMS()) wave_put_in(note_waveform(part, note));
        wave_start(ticks, wave_quarters_at(sounded));
        voice_struck(RG_WAVE_VOICE);
      }
      break;
    case PART_NOISE:
      if (song_level >= 0) rg_sound_log(`loudness ${part.voice} ${sounded}`);
      if (pitch === 0) {
        rg_sound_log("noise_rest");
        rest_on(part);
      } else {
        log_wave_or_noise("part_noise", playing, part, pitch, note);
        noise_start(ticks, note_noise_bits(part, note), sounded, fade);
        voice_struck(RG_NOISE_VOICE);
        if (song_level >= 0) swell_start(part.voice, note, note_noise_bits(part, note), sounded, fade);
      }
      break;
    default:
      // A note that fades, swells or slides by itself is left to it (rg_sound.c's play_note says why).
      if (song_level >= 0 && ((fade & FADE_STEP_BITS) !== 0 || note_slide(note) !== 0 || (note_falls(note) && note_fall(note)[0] > 0))) {
        drop_held_note(part.voice);
        rg_sound_log(`loudness ${part.voice} ${sounded}`);
      } else if (song_level >= 0) {
        hold_note({ voice: part.voice, lane: 0, volume: written, wave_ticks: ticks, eighths_high: note_eighths(part, note), fade });
      }
      square_start(part.voice, ticks, note_eighths(part, note), sounded, fade, note_slide(note));
      if (pitch !== 0) voice_struck(part.voice);
      if (song_level >= 0 && note_slide(note) === 0) swell_start(part.voice, note, note_eighths(part, note), sounded, fade);
      break;
  }
}

/* A note of a part on an FM voice. No voice is claimed, since no sound effect takes an FM voice. The chip is the
 * cartridge's: here the note is only what the interpreter logs of it (Reference::Player#play_song_frame), an
 * [:instrument ...] before its voice entry when the voice does not hold the note's instrument, and its loudness under
 * the music volume. The note's instrument is its fourth number, a rest's nought. */
// Whether instrument numbers +held+ and +named+ are the one instrument: the same number, or two patches of the start file
// whose bytes are the same, as the interpreter counts them.
function fm_same_patch(held, named) {
  if (held === named) return true;
  if (held < FM_FILE_PATCH || named < FM_FILE_PATCH) return false;
  const a = held - FM_FILE_PATCH, b = named - FM_FILE_PATCH;
  for (let i = 0; i < FM_PATCH_BYTES; i++) if (rg_start_file[a + i] !== rg_start_file[b + i]) return false;
  return true;
}

function play_fm_note(part, note) {
  const pitch = rg_game_music[note + 1], volume = rg_game_music[note + 2], instrument = rg_game_music[note + 3];
  const written = pitch === 0 ? 0 : volume;
  rg_sound_log(`note ${playing} ${pitch}`);
  if (note_sounds(part.kind, pitch, volume, 0) && !fm_same_patch(song_patches_set(part, instrument), instrument)) {
    rg_sound_log(`instrument ${part.voice} ${instrument}`);
  }
  log_voice_set(part.voice, playing, pitch, volume, note, fall_shift(note));
  wobble_start(part.voice, note);
  if (!level_variable) return;
  if (note_slide(note) !== 0) {
    drop_held_note(part.voice);
    rg_sound_log(`loudness ${part.voice} ${scaled_volume(written)}`);
  } else {
    hold_note({ voice: part.voice, lane: 0, volume: written, wave_ticks: 0, eighths_high: 0, fade: 0 });
  }
}

/* --- sound effects --- */

const effect_asked = new Uint8Array(EFFECTS_MOST);
const effect_asked_now = new Uint8Array(EFFECTS_MOST);
const effect_waiting = new Uint8Array(EFFECTS_MOST); // rg_music.c's
const effect_stopping = new Uint8Array(EFFECTS_MOST);
const effect_running = new Uint8Array(EFFECTS_MOST);
const effect_frame = new Int32Array(EFFECTS_MOST);
const effect_cursors = [];
for (let i = 0; i < EFFECTS_MOST; i++) effect_cursors.push(null);

function effect_row(effect) { return EFFECT_ROWS + effect * NUMBERS_PER_EFFECT; }
function effect_field(effect, field) { return rg_game_effects[effect_row(effect) + field]; }

function effect_pending(effect) {
  return effect_asked[effect] || effect_waiting[effect] || (effect_running[effect] && !effect_stopping[effect]);
}

function refuse_too_many_effects() {
  if (EFFECT_COUNT() > EFFECTS_MOST) rg_fault(`the game has ${EFFECT_COUNT()} sound effects, and the most is ${EFFECTS_MOST}`);
}

function request_effect(effect) {
  refuse_too_many_effects();
  if (effect_field(effect, EFFECT_GROUP) >= 0) {
    for (let other = 0; other < EFFECT_COUNT(); other++) {
      if (effect_field(other, EFFECT_GROUP) !== effect_field(effect, EFFECT_GROUP) || !effect_pending(other)) continue;
      if (effect_field(effect, EFFECT_PRIORITY) < effect_field(other, EFFECT_PRIORITY)) return;
      effect_asked[other] = 0;
      effect_waiting[other] = 0;
      effect_stopping[other] = 1;
      break;
    }
  }
  effect_asked[effect] = 1;
}

function rg_effect_request_one_of(effects, count, which) {
  deliver_plain(REQUEST_EFFECT, which >= 0 && which < count ? effects[which] : -1);
}

function rg_effect_row_request_one_of(effects, count, which, at) {
  deliver(REQUEST_EFFECT, which >= 0 && which < count ? effects[which] : -1, at, RANK_ROW);
}

function drop_held_note(voice) { holding = holding.filter((note) => note.voice !== voice); }

function finish_effect(effect) {
  const number = effect_field(effect, EFFECT_SONG), rank = effect_field(effect, EFFECT_RANK);
  effect_running[effect] = 0;
  for (const voice of holder_order) {
    if (holders[voice] !== rank) continue;
    holders[voice] = 0;
    rg_sound_log(`note ${number} 0`);
    rg_sound_log(`voice ${voice} ${number} 0 0`);
    if (voice === RG_NOISE_VOICE) rg_sound_log("noise_rest");
    if (voice === RG_WAVE_VOICE) rg_sound_log("stop_wave");
    silence_voice(voice);
  }

  const numbers = song_numbers(effect_field(effect, EFFECT_NOTES));
  let part = numbers + NUMBERS_PER_SONG;
  const squares_met = { count: 0, fms: 0 };
  for (let i = 0; i < rg_game_music[numbers + 4]; i++) {
    const [walk, next] = read_part(number, part, 0, squares_met);
    part = next;
    if (walk.kind === PART_RECORDED && mixer_release_note(effect, walk.tone)) rg_sound_log(`note ${number} 0`);
  }
}

function play_effect_note(effect, part, note) {
  const number = effect_field(effect, EFFECT_SONG), rank = effect_field(effect, EFFECT_RANK);
  const pitch = rg_game_music[note + 1], volume = rg_game_music[note + 2];
  const sounds = note_sounds(part.kind, pitch, volume, note_fade(part, note));

  if (part.kind === PART_RECORDED) {
    const sound = rg_game_music[note + 3];
    const loudness = rg_game_music[note + 2];
    const numbers = 1 + sound * NUMBERS_PER_NOTE_SOUND;
    const was_heard = !sounds ? mixer_release_note(effect, part.tone)
      : rg_game_music[note + 5] & GLIDES ? mixer_glide_note(effect, part.tone, numbers, rg_game_music[note + 5] & GLIDE_KEEPS_LOUDNESS ? -1 : loudness)
        : mixer_start_note(effect, part.tone, rank, numbers, loudness, EFFECTS_CUT_NOTES());
    if (was_heard) rg_sound_log(`note ${number} ${pitch}`);
    return;
  }
  const holds = sounds || effect_field(effect, EFFECT_KEEPS_VOICES) === 1;
  if (!claim_voice(part.voice, rank, holds)) return;
  if (holds) voices_taken |= 1 << part.voice;

  const ticks = rg_game_music[note + 3], fade = note_fade(part, note);
  drop_held_note(part.voice);
  rg_sound_log(`note ${number} ${pitch}`);
  log_voice_set(part.voice, number, pitch, volume, note, 0);
  wobble_start(part.voice, note);
  shape_start(part.voice, note);
  sides[part.voice] = note_pan(note);
  switch (part.kind) {
    case PART_WAVE:
      if (pitch === 0) {
        rg_sound_log("stop_wave");
        silence_voice(part.voice);
      } else {
        log_wave_or_noise("part_wave", number, part, pitch, note);
        wave_put_in(note_waveform(part, note));
        wave_start(ticks, wave_quarters_at(volume));
        voice_struck(RG_WAVE_VOICE);
      }
      break;
    case PART_NOISE:
      if (pitch === 0) {
        rg_sound_log("noise_rest");
        silence_voice(part.voice);
      } else {
        log_wave_or_noise("part_noise", number, part, pitch, note);
        noise_start(ticks, note_noise_bits(part, note), volume, fade);
        voice_struck(RG_NOISE_VOICE);
      }
      break;
    default:
      square_start(part.voice, ticks, note_eighths(part, note), pitch === 0 ? 0 : volume, fade, note_slide(note));
      if (pitch !== 0) voice_struck(part.voice);
      break;
  }
}

function play_effect_frame(effect) {
  const number = effect_field(effect, EFFECT_SONG);
  const numbers = song_numbers(effect_field(effect, EFFECT_NOTES));
  if (effect_stopping[effect]) {
    effect_stopping[effect] = 0;
    finish_effect(effect);
  }
  if (effect_asked_now[effect]) {
    effect_running[effect] = 1;
    effect_frame[effect] = 0;
    effect_cursors[effect] = new Int32Array(PARTS_MOST);
    rg_sound_log(`sound_effect ${effect}`);
  } else if (effect_running[effect] && effect_frame[effect] >= rg_game_music[numbers]) {
    finish_effect(effect);
  }
  if (!effect_running[effect]) return;

  const part_total = rg_game_music[numbers + 4];
  if (part_total > PARTS_MOST) rg_fault(`a sound effect has ${part_total} parts, and the most is ${PARTS_MOST}`);
  let part = numbers + NUMBERS_PER_SONG;
  const squares_met = { count: 0, fms: 0 };
  const cursors = effect_cursors[effect];
  for (let i = 0; i < part_total; i++) {
    const [walk, next] = read_part(number, part, 0, squares_met);
    part = next;
    if (cursors[i] >= walk.count) continue;
    const note = walk.notes + NUMBERS_PER_NOTE * cursors[i];
    if (rg_game_music[note] !== effect_frame[effect]) continue;
    cursors[i]++;
    play_effect_note(effect, walk, note);
  }
  effect_frame[effect]++;
}

/* --- the wakes (rg_music.c's) --- */

function effects_by_rank() { return EFFECT_ROWS + EFFECT_COUNT() * NUMBERS_PER_EFFECT; }

function effects_above_tune(by_rank) {
  const tune = playing >= 0 ? rg_game_music[song + 3] : -1;
  let at = 0;
  while (at < EFFECT_COUNT() && effect_field(rg_game_effects[by_rank + at], EFFECT_RANK) > tune) at++;
  return at;
}

// The notes that swell, wobble and step their shapes moved on +frames+ frames.
function finish_wake(frames) {
  for (let frame = 0; frame < frames; frame++) {
    step_swells();
    step_wobbles();
    step_shapes();
  }
  mixer_record_peak();
}

function blank_wake() {
  switch_to_wanted_song();
  for (let effect = 0; effect < EFFECT_COUNT(); effect++) {
    effect_asked_now[effect] = effect_asked[effect];
    effect_asked[effect] = 0;
  }
  const by_rank = effects_by_rank();
  const above = effects_above_tune(by_rank);
  for (let at = 0; at < above; at++) play_effect_frame(rg_game_effects[by_rank + at]);
  if (playing >= 0) play_song_frame(level_picked);
  for (let at = above; at < EFFECT_COUNT(); at++) play_effect_frame(rg_game_effects[by_rank + at]);
  effect_asked_now.fill(0);
  finish_wake(1);
}

/* --- the timer clock's tempo counts (rg_music.c's) --- */

function EFFECT_STEP() { return rg_game_effects[3]; }
const CLOCK_MODULUS = 65536;
const tempo_counts = { song: 0, song_share: 0, effects: 0, effects_share: 0 };
let kept_step = -1; // what the song last played added a wake, -1 before any
let shape_count = CLOCK_MODULUS / 2; // the count of the shapes' frames, started half way

// rg_music.c's advance_shape_count: the frames of the shapes due on this wake.
function advance_shape_count() {
  const step = rg_game_effects[TIMER_NUMBERS_AT() + 5];
  if (step === 0) return 1;
  const total = shape_count + step;
  shape_count = total % CLOCK_MODULUS;
  return Math.floor(total / CLOCK_MODULUS);
}

// The count named +name+ after one wake adding +step+, or its share; how many times it came round, the ticks
// the wake walks.
function tempo_stepped(name, step) {
  const share = tempo_counts[`${name}_share`];
  const added = share ? share : step;
  const total = tempo_counts[name] + added;
  const ticks = added > 0 ? Math.floor(total / CLOCK_MODULUS) : 0;
  tempo_counts[name] = total % CLOCK_MODULUS;
  if (ticks > 0) tempo_counts[`${name}_share`] = 0;
  return ticks;
}

function song_step() {
  const stretches = rg_game_effects[TIMER_NUMBERS_AT() + 6 + playing];
  const tick = walked >= 0 ? walked : 0;
  let step = rg_game_effects[stretches + 2];
  for (let i = 0; i < rg_game_effects[stretches]; i++) {
    if (rg_game_effects[stretches + 1 + 2 * i] <= tick) step = rg_game_effects[stretches + 2 + 2 * i];
  }
  return step;
}

// What the one count of songs and effects adds on a wake (`effects_tempo: :song`): the playing song's
// step, or the last one while none plays. Before any song it is the effects' own.
function shared_step() {
  if (playing >= 0) kept_step = song_step();
  return kept_step >= 0 ? kept_step : EFFECT_STEP();
}

function step_tempo_counts() {
  const started = switch_to_wanted_song() && playing >= 0;
  const at_start = EFFECT_COUNT_AT_SONG_START();
  if (started && at_start >= 0) {
    const name = EFFECTS_ON_TUNE_TEMPO() ? "song" : "effects";
    tempo_counts[name] = tempo_counts[`${name}_share`] = at_start;
  }
  if (SILENT_MUSIC_STOPS_TICKS() && level_picked === 0) return [0, 0];

  if (EFFECTS_ON_TUNE_TEMPO()) {
    const ticks = tempo_stepped("song", shared_step());
    return [ticks, ticks];
  }
  const song_ticks = tempo_stepped("song", playing >= 0 ? song_step() : 0);
  return [song_ticks, tempo_stepped("effects", EFFECT_STEP())];
}

function mark_effects_starting(effects_tick) {
  const at_once = EFFECTS_AT_ONCE();
  const holds = EFFECTS_START_ON_TICK() || at_once;
  for (let effect = 0; effect < EFFECT_COUNT(); effect++) {
    if (holds) {
      effect_waiting[effect] |= effect_asked[effect];
      effect_asked_now[effect] = 0;
    } else {
      effect_asked_now[effect] = effect_asked[effect];
    }
    effect_asked[effect] = 0;
  }
  if (!holds || (EFFECTS_START_ON_TICK() && !effects_tick)) return;

  // Those waiting start, highest rank first, an effect of no group only while fewer than at_once of them run
  // (Reference::Player#within_effects_at_once): one already running starts over and takes no room, and an effect
  // of a group is never held back. The rest keep waiting.
  let room = at_once;
  if (at_once) {
    for (let effect = 0; effect < EFFECT_COUNT(); effect++) {
      if (effect_field(effect, EFFECT_GROUP) < 0 && effect_running[effect]) room--;
    }
  }
  const by_rank = effects_by_rank();
  for (let at = 0; at < EFFECT_COUNT(); at++) {
    const effect = rg_game_effects[by_rank + at];
    if (!effect_waiting[effect]) continue;
    if (at_once && effect_field(effect, EFFECT_GROUP) < 0 && !effect_running[effect]) {
      if (room <= 0) continue;
      room--;
    }
    effect_asked_now[effect] = 1;
    effect_waiting[effect] = 0;
  }
}

function walk_song_or_follow_level(song_tick, first_tick) {
  if (song_tick && playing >= 0) play_song_frame(level_picked);
  else if (first_tick && level_picked >= 0) follow_level(level_picked);
}

// One wake: each tick that is due is walked in order (Reference::Player#timer_wake). An effect started on the
// wake takes the first tick as its start, then walks the rest.
function timer_wake() {
  const [song_ticks, effects_ticks] = step_tempo_counts();
  mark_effects_starting(effects_ticks > 0);
  const by_rank = effects_by_rank();
  const above = effects_above_tune(by_rank);
  const ticks = Math.max(song_ticks, effects_ticks, 1);
  for (let tick = 0; tick < ticks; tick++) {
    const first_tick = tick === 0;
    const walks_effects = tick < effects_ticks;
    for (let at = 0; at < EFFECT_COUNT(); at++) {
      if (at === above) walk_song_or_follow_level(tick < song_ticks, first_tick);
      const effect = rg_game_effects[by_rank + at];
      if ((first_tick && effect_asked_now[effect]) || effect_stopping[effect] || walks_effects) play_effect_frame(effect);
    }
    if (above === EFFECT_COUNT()) walk_song_or_follow_level(tick < song_ticks, first_tick);
    effect_asked_now.fill(0); // an effect started on the wake starts once: later ticks only walk it
  }
  effect_asked_now.fill(0);
  finish_wake(advance_shape_count());
}

/* --- the hooks of the frame (rg_sound.js's rg_sound_frame) --- */

function rg_music_sound_wakes_before_blank() {
  if (level < 0) level = FULL_LEVEL();
  refuse_too_many_effects();
  if (TIMER_CLOCK() && next_wake < 0) next_wake = FIRST_UNITS();
  if (level_variable) deliver_level(level_variable());
  if (!TIMER_CLOCK()) return;

  run_wakes_before(FRAME_UNITS() - MIX_EARLY_UNITS());
}

// Every timer wake before +limit+, in units past the blank that started the pass.
function run_wakes_before(limit) {
  // A wake exactly on the blank is heard by it (IR::SoundTimeline#wakes_through).
  while (next_wake < limit || (limit == FRAME_UNITS() && next_wake == limit)) {
    rg_sound_render_until_wake(next_wake, FRAME_UNITS());
    if (next_wake == FRAME_UNITS()) rg_sound_play_own_at_blank();
    rg_sound_log_at_wake(++woken, next_wake);
    pick_up_before(next_wake, RANK_TIMER_WAKE, KEEPS_LAST_REQUEST());
    timer_wake();
    next_wake += WAKE_UNITS();
  }
}

function rg_music_sound_frame() {
  if (TIMER_CLOCK()) {
    run_wakes_before(FRAME_UNITS()); // the wakes from the mix to the blank (Reference::SoundProgram#run_wakes_after_mix)
    return;
  }
  pick_up_before(FRAME_UNITS(), RANK_BLANK_WAKE, KEEPS_LAST_REQUEST());
  if (DRIVER_ON_BLANK()) {
    timer_wake();
    return;
  }
  blank_wake();
}

function rg_music_sound_frame_ended() {
  if (!requests_wait()) return;
  if (TIMER_CLOCK() && next_wake >= 0) next_wake -= FRAME_UNITS();
  for (const request of requests) request.at -= FRAME_UNITS();
}

// A sound asked `now: true` before the game loop, on a driver the blank wakes, waits for the
// first wake (Reference#starts_here?).
let loop_begun = 0;
function call_waits() { return CALL_WAITS_FOR_LOOP() && TIMER_CLOCK() && !loop_begun; }
function rg_music_loop_begun() { loop_begun = 1; }

// The wanted tune taken up and its first frame played, at the call. No wake took it up, so its
// count is put half a step on, and the effects' own count set where a song's start sets it
// (Reference::Player#set_counts_at_call).
function start_wanted_song_here() {
  if (!switch_to_wanted_song() || playing < 0) return;
  play_song_frame(level_variable ? level_variable() : -1);
  if (!(CALL_ROUNDS_TICKS() && TIMER_CLOCK())) return;
  tempo_counts.song = Math.min(Math.floor(song_step() / 2), CLOCK_MODULUS - 1);
  tempo_counts.song_share = 0;
  const at_start = EFFECT_COUNT_AT_SONG_START();
  if (at_start >= 0 && !EFFECTS_ON_TUNE_TEMPO()) tempo_counts.effects = tempo_counts.effects_share = at_start;
}

// What was asked before a call picked up, and the volume set by then taken with the call: the
// wakes after it play at that volume.
function pick_up_requests_at_call() {
  pick_up_requests_here();
  if (level_variable) level_picked = level_variable();
}

function rg_music_start_here() {
  if (call_waits()) return;
  if (level < 0) level = FULL_LEVEL();
  pick_up_requests_at_call();
  start_wanted_song_here();
  rg_sound_log_at_pass_end();
}

function rg_effect_start_here_one_of(effects, count, which) {
  if (call_waits()) return rg_effect_request_one_of(effects, count, which);
  pick_up_requests_at_call();
  if (which >= 0 && which < count) {
    const asked = effects[which];
    request_effect(asked);
    if (effect_asked[asked]) {
      const by_rank = effects_by_rank();
      for (let at = 0; at < EFFECT_COUNT(); at++) {
        const effect = rg_game_effects[by_rank + at];
        if (effect === asked) {
          effect_asked[asked] = 0;
          effect_waiting[asked] = 0;
          effect_asked_now[asked] = 1;
          play_effect_frame(asked);
          effect_asked_now[asked] = 0;
        } else if (effect_stopping[effect]) {
          effect_stopping[effect] = 0;
          finish_effect(effect);
        }
      }
    }
  }
  rg_sound_log_at_pass_end();
}

function rg_music_start_here_one_of(songs, count, which) {
  if (call_waits()) return rg_music_request_one_of(songs, count, which);
  if (level < 0) level = FULL_LEVEL();
  pick_up_requests_at_call();
  if (which >= 0 && which < count) {
    refuse_unknown_song(songs[which]);
    wanted = songs[which];
    start_wanted_song_here();
  }
  rg_sound_log_at_pass_end();
}

// The frame a note of the song is struck on (rg_music.c's note_due).
function note_due(at) {
  if (at <= 0xFFFF) return at;
  return (at & 0xFFFF) + ((loop_phase + ((at >> 16) << 8)) >> 16);
}

/* A song whose parts loop each on its own has no frame of the song to come round on. Each part moves its own frame on,
 * and at its own end goes back to the frame it loops from, on its notes for the time rounds after the first
 * (Reference::Player#advance_part_frames). An FM voice forgets the instrument it loaded, as a song coming round does. */
function advance_part_frames() {
  for (let i = 0; i < part_count; i++) {
    const part = parts[i];
    if (++part.frame < part.loop_end) continue;

    part.frame = part.loop_from;
    part.notes = part.again_notes;
    part.count = part.again_count;
    part.next = 0;
    if (part.exact_whole !== 0 || part.exact_fraction !== 0) {
      part.exact_phase = part.exact_count;
      part.exact_count += part.exact_fraction;
      part.loop_end = part.loop_from + part.exact_whole + (part.exact_count >> 16);
      part.exact_count &= 0xFFFF;
    }
    if (part.kind === PART_FM) fm_patches[part.voice - FM_FIRST_VOICE] = -1;
  }
}

function play_song_frame(at_level) {
  song_level = at_level;
  if (song_level >= 0) follow_level(song_level);
  if (music_held) return;
  walked = song_frame;
  for (let i = 0; i < part_count; i++) {
    const part = parts[i];
    if (part.next >= part.count) continue;
    const note = part.notes + NUMBERS_PER_NOTE * part.next;
    if (part.loop_end) { // the part's own count, for note_due and fall_shift
      loop_phase = part.exact_phase;
      loop_started = part.exact_start;
    }
    if (note_due(rg_game_music[note]) !== (part.loop_end ? part.frame : song_frame)) continue;

    play_note(part, note);
    part.next++;
  }

  if (part_count > 0 && parts[0].loop_end) {
    advance_part_frames();
    return;
  }
  song_frame++;
  if (song_frame < song_end) return;
  if (rg_game_music[song + 2]) {
    ended = playing;
    return;
  }
  song_frame = rg_game_music[song + 1];
  song_end = rg_game_music[song];
  if (rg_game_music[song + 5] !== 0 || rg_game_music[song + 6] !== 0) {
    loop_phase = loop_fraction;
    loop_fraction += rg_game_music[song + 6];
    song_end = song_frame + rg_game_music[song + 5] + (loop_fraction >> 16);
    loop_fraction &= 0xFFFF;
  }
  start_walks(1);
}

/* The game's own beep, wave or stop_wave took +voice+ (Reference::Player#game_sound_on): a song's
 * note there no longer wobbles or steps its shapes. */
function rg_music_voice_taken_by_game(voice) {
  wobble_stop(voice);
  shape_stop(voice);
}

// A play borrows +voice+ from the songs, and gives it back: the song's instrument is loaded into it again.
function rg_music_voice_lent(voice) {
  lent_voice = voice;
  wobble_stop(voice);
}

function rg_music_voice_returned(voice) {
  lent_voice = 0;
  if (song_patches[voice - FM_FIRST_VOICE] >= 0) rg_sound_log(`instrument ${voice} ${song_patches[voice - FM_FIRST_VOICE]}`);
}

// On the timer clock the game's own sound is written on its voice after the pass's wakes (rg_music.c's).
function rg_music_own_voices_late() { return TIMER_CLOCK() ? 1 : 0; }

/* rg_hook_moment_printed, asked only by the windowless run (rg_headless.js): the tune the player
 * is on, by the number the log names it by, -1 for none (Reference#music_playing). */
function rg_music_moment_printed() {
  headless_print(`music_playing ${playing}\n`);
}

/* --- the state image (rg_music.c says what each field holds) --- */

// Where each number sits among the "music" field's.
const [MUSIC_AT_WANTED, MUSIC_AT_PLAYING, MUSIC_AT_ENDED, MUSIC_AT_STOPS, MUSIC_AT_STOPS_SEEN, MUSIC_AT_HELD,
  MUSIC_AT_SONG_FRAME, MUSIC_AT_LEVEL, MUSIC_AT_HOLDING_COUNT, MUSIC_AT_HOLDER_COUNT, MUSIC_AT_NEXT_WAKE,
  MUSIC_AT_WOKEN, MUSIC_AT_SONG_COUNT, MUSIC_AT_SONG_SHARE, MUSIC_AT_EFFECT_COUNT, MUSIC_AT_EFFECT_SHARE, MUSIC_AT_WALKED,
  MUSIC_AT_LEVEL_PICKED, MUSIC_AT_REQUEST_COUNT, MUSIC_AT_REQUESTS_SENT,
  MUSIC_AT_SONG_END, MUSIC_AT_LOOP_FRACTION, MUSIC_AT_VOICES_TAKEN, MUSIC_AT_LOOP_PHASE, MUSIC_AT_KEPT_STEP,
  MUSIC_AT_SHAPE_COUNT] = Array.from({ length: 26 }, (_, i) => i);

const PART_STATE_NUMBERS = 6, HELD_NOTE_NUMBERS = 6, WOBBLE_NUMBERS = 6, SWELL_NUMBERS = 7, SHAPE_NUMBERS = 3;
const EFFECT_STATE_NUMBERS = 6 + PARTS_MOST, REQUEST_STATE_NUMBERS = 5;

/* rg_hook_visit_sound_state (rg_music.c's rg_music_visit_sound_state). */
function rg_music_visit_sound_state() {
  const reading = rg_state_reading();
  const general = [wanted, playing, ended, stops, stops_seen, music_held ? 1 : 0, song_frame, level, holding.length,
    holder_order.length, next_wake, woken, tempo_counts.song, tempo_counts.song_share, tempo_counts.effects,
    tempo_counts.effects_share, walked, level_picked, requests.length, requests_sent,
    song_end, loop_fraction, voices_taken, loop_phase, kept_step, shape_count];
  rg_state_numbers("music", general);
  if (general[MUSIC_AT_WANTED] < -1 || general[MUSIC_AT_WANTED] >= SONG_COUNT() || general[MUSIC_AT_PLAYING] < -1 || general[MUSIC_AT_PLAYING] >= SONG_COUNT() || general[MUSIC_AT_ENDED] < -1 ||
      general[MUSIC_AT_ENDED] >= SONG_COUNT() || general[MUSIC_AT_HOLDING_COUNT] < 0 || general[MUSIC_AT_HOLDING_COUNT] > PARTS_MOST || general[MUSIC_AT_HOLDER_COUNT] < 0 || general[MUSIC_AT_HOLDER_COUNT] > RG_NOISE_VOICE ||
      general[MUSIC_AT_REQUEST_COUNT] < 0 || general[MUSIC_AT_SONG_COUNT] < 0 ||
      general[MUSIC_AT_SONG_COUNT] >= CLOCK_MODULUS || general[MUSIC_AT_EFFECT_COUNT] < 0 || general[MUSIC_AT_EFFECT_COUNT] >= CLOCK_MODULUS) {
    rg_state_refuse_damaged("the music holds more than it can");
  }
  [wanted, playing, ended, stops, stops_seen] = general;
  music_held = general[MUSIC_AT_HELD] !== 0;
  [song_frame, level] = [general[MUSIC_AT_SONG_FRAME], general[MUSIC_AT_LEVEL]];
  [next_wake, woken] = [general[MUSIC_AT_NEXT_WAKE], general[MUSIC_AT_WOKEN]];
  [tempo_counts.song, tempo_counts.song_share] = [general[MUSIC_AT_SONG_COUNT], general[MUSIC_AT_SONG_SHARE]];
  [tempo_counts.effects, tempo_counts.effects_share] = [general[MUSIC_AT_EFFECT_COUNT], general[MUSIC_AT_EFFECT_SHARE]];
  [walked, level_picked, requests_sent] = [general[MUSIC_AT_WALKED], general[MUSIC_AT_LEVEL_PICKED], general[MUSIC_AT_REQUESTS_SENT]];
  [song_end, loop_fraction, voices_taken, loop_phase] = [general[MUSIC_AT_SONG_END], general[MUSIC_AT_LOOP_FRACTION], general[MUSIC_AT_VOICES_TAKEN], general[MUSIC_AT_LOOP_PHASE]];
  kept_step = general[MUSIC_AT_KEPT_STEP];
  shape_count = general[MUSIC_AT_SHAPE_COUNT];

  if (reading) {
    song = playing >= 0 ? song_numbers(playing) : 0;
    part_count = playing >= 0 ? rg_game_music[song + 4] : 0;
    if (part_count > PARTS_MOST) rg_state_refuse_damaged("the song has more parts than a song can");
  }
  const squares_met = { count: 0, fms: 0 };
  let written = song + NUMBERS_PER_SONG;
  const walks = [];
  for (let i = 0; !reading && i < part_count; i++) {
    const [first, next] = read_part(playing, written, 0, squares_met);
    written = next;
    walks.push(parts[i].notes !== first.notes || parts[i].count !== first.count ? 1 : 0, parts[i].next, parts[i].frame,
      parts[i].loop_end, parts[i].exact_count, parts[i].exact_phase);
  }
  if (reading) walks.push(...new Array(part_count * PART_STATE_NUMBERS).fill(0));
  rg_state_numbers("music.parts", walks);
  for (let i = 0; reading && i < part_count; i++) {
    const [walk, next] = read_part(playing, written, walks[i * PART_STATE_NUMBERS] !== 0, squares_met);
    written = next;
    const at = walks[i * PART_STATE_NUMBERS + 1];
    if (at < 0 || at > walk.count) rg_state_refuse_damaged("a part of the song is past its last note");
    walk.next = at;
    const frame = walks[i * PART_STATE_NUMBERS + 2];
    if (frame < 0) rg_state_refuse_damaged("a part of the song is on a frame there is not");
    walk.frame = frame;
    const [end, count, phase] = [walks[i * PART_STATE_NUMBERS + 3], walks[i * PART_STATE_NUMBERS + 4], walks[i * PART_STATE_NUMBERS + 5]];
    if (end < 0 || end > 0x7FFFFFFF || count < 0 || count > 0xFFFF || phase < 0 || phase > 0xFFFF) rg_state_refuse_damaged("a part of the song is on a loop there is not");
    [walk.loop_end, walk.exact_count, walk.exact_phase] = [end, count, phase];
    parts[i] = walk;
  }

  const held = reading ? new Array(general[MUSIC_AT_HOLDING_COUNT] * HELD_NOTE_NUMBERS).fill(0) :
    holding.flatMap((h) => [h.voice, h.lane, h.volume, h.wave_ticks, h.eighths_high, h.fade]);
  rg_state_numbers("music.holding", held);
  holding = [];
  for (let i = 0; i < general[MUSIC_AT_HOLDING_COUNT]; i++) {
    const n = held.slice(i * HELD_NOTE_NUMBERS, (i + 1) * HELD_NOTE_NUMBERS);
    if (n[0] < 0 || n[0] >= FM_FIRST_VOICE + FM_VOICES) rg_state_refuse_damaged("a held note is on a voice there is not");
    holding.push({ voice: n[0], lane: n[1], volume: n[2], wave_ticks: n[3], eighths_high: n[4], fade: n[5] });
  }

  const voices = [];
  for (const v of WOBBLED_VOICES) {
    const w = wobbles[v];
    voices.push(w.vibrato, w.wait, w.left, w.rising, w.steps, w.ticks);
  }
  for (let v = 1; v <= RG_NOISE_VOICE; v++) {
    const s = swells[v];
    voices.push(s.active, s.step ?? 0, s.volume ?? 0, s.counted ?? 0, s.swelling ?? 0, s.wave_ticks ?? 0, s.eighths_high ?? 0);
  }
  for (let v = 1; v <= RG_SQUARE_VOICES; v++) voices.push(shapes[v].bits, shapes[v].frame, shapes[v].steps);
  for (let v = 1; v <= RG_NOISE_VOICE; v++) voices.push(holders[v]);
  for (let i = 0; i < RG_NOISE_VOICE; i++) voices.push(holder_order[i] ?? 0);
  voices.push(...fm_patches, ...song_patches, lent_voice);
  rg_state_numbers("music.voices", voices);
  let at = 0;
  for (const v of WOBBLED_VOICES) {
    const n = voices.slice(at, at + WOBBLE_NUMBERS);
    at += WOBBLE_NUMBERS;
    wobbles[v] = { vibrato: n[0], wait: n[1], left: n[2], rising: n[3], steps: n[4], ticks: n[5] };
  }
  for (let v = 1; v <= RG_NOISE_VOICE; v++, at += SWELL_NUMBERS) {
    const n = voices.slice(at, at + SWELL_NUMBERS);
    swells[v] = { active: n[0], step: n[1], volume: n[2], counted: n[3], swelling: n[4], wave_ticks: n[5], eighths_high: n[6] };
  }
  for (let v = 1; v <= RG_SQUARE_VOICES; v++, at += SHAPE_NUMBERS) {
    shapes[v] = { bits: voices[at], frame: voices[at + 1], steps: voices[at + 2] };
  }
  for (let v = 1; v <= RG_NOISE_VOICE; v++) holders[v] = voices[at + v - 1];
  holder_order.length = 0;
  for (let i = 0; i < general[MUSIC_AT_HOLDER_COUNT]; i++) {
    const voice = voices[at + RG_NOISE_VOICE + i];
    if (voice < 1 || voice > RG_NOISE_VOICE) rg_state_refuse_damaged("a voice is held that there is not");
    holder_order.push(voice);
  }
  for (let i = 0; i < FM_VOICES; i++) fm_patches[i] = voices[at + (2 * RG_NOISE_VOICE) + i];
  for (let i = 0; i < FM_VOICES; i++) song_patches[i] = voices[at + (2 * RG_NOISE_VOICE) + FM_VOICES + i];
  lent_voice = voices[at + (2 * RG_NOISE_VOICE) + (2 * FM_VOICES)];

  const effects = [];
  for (let e = 0; e < EFFECT_COUNT(); e++) {
    effects.push(effect_asked[e], effect_asked_now[e], effect_waiting[e], effect_stopping[e], effect_running[e], effect_frame[e]);
    for (let p = 0; p < PARTS_MOST; p++) effects.push(effect_cursors[e] ? effect_cursors[e][p] : 0);
  }
  rg_state_numbers("music.effects", effects);
  for (let e = 0; e < EFFECT_COUNT(); e++) {
    const n = effects.slice(e * EFFECT_STATE_NUMBERS, (e + 1) * EFFECT_STATE_NUMBERS);
    effect_asked[e] = n[0] !== 0 ? 1 : 0;
    effect_asked_now[e] = n[1] !== 0 ? 1 : 0;
    effect_waiting[e] = n[2] !== 0 ? 1 : 0;
    effect_stopping[e] = n[3] !== 0 ? 1 : 0;
    effect_running[e] = n[4] !== 0 ? 1 : 0;
    effect_frame[e] = n[5];
    effect_cursors[e] = Int32Array.from(n.slice(6));
  }

  const kept = reading ? new Array(general[MUSIC_AT_REQUEST_COUNT] * REQUEST_STATE_NUMBERS).fill(0) :
    requests.flatMap((r) => [r.kind, r.value, r.rank, r.order, r.at]);
  rg_state_numbers("music.requests", kept);
  requests = [];
  for (let i = 0; i < general[MUSIC_AT_REQUEST_COUNT]; i++) {
    const n = kept.slice(i * REQUEST_STATE_NUMBERS, (i + 1) * REQUEST_STATE_NUMBERS);
    if (n[0] < REQUEST_EFFECT || n[0] > REQUEST_LEVEL || n[2] < RANK_PASS_END || n[2] > RANK_CALL) rg_state_refuse_damaged("a sound request is of a kind there is not");
    requests.push({ kind: n[0], value: n[1], rank: n[2], order: n[3], at: n[4] });
  }
}

/* --- a part's notes in the file (rg_music.h, rg_music_fill_notes; rg_music.c says each step) --- */

const RG_NOTES_AT = 0, RG_NOTES_TICKS = 1, RG_NOTES_FIRST_ROOM = 2, RG_NOTES_RECORDS_AT = 4, RG_NOTES_RECORDS = 5;
const RG_NOTES_SONG_AT = 6, RG_NOTES_COMES_ROUND = 7, RG_NOTES_REST_LAST = 8;
const RG_NOTES_FLAGS = 9, RG_NOTES_SHAPES = 10, RG_NOTES_INSTRUMENTS = 11, RG_NOTES_RECORDED = 12;
const RG_NOTES_SIDE_FLAGS = 13, RG_NOTES_CLOCKS = 16, RG_NOTES_RECORD_BYTES = 17, RG_NOTES_HEADER_NUMBERS = 18;
const RG_NOTE_KEYS = 128, RG_NOTE_VOLUMES = 16, RG_NOTE_VOICED_BYTES = 32, RG_NOTE_NUMBERS = 6, RG_NOTE_ENDS_PART = 0xFFFF;
const RG_NOTE_NO_LOUDNESS = 0xFFFF, RG_NOTE_FULL_LOUDNESS = 512, RG_NOTE_SIDES = 3;
/* rg_music.c's voiced record settings and the bits they take in a note's fifth and sixth numbers. */
const RG_NAMES_PITCH = 1, RG_NAMES_FADE = 2, RG_NAMES_DUTY = 4, RG_NAMES_VIBRATO = 8, RG_NAMES_SLIDE = 16, RG_NAMES_SHADE = 32;
const RG_NAMES_CARRIES = 64, RG_NOTE_MOST_PITCH = 2047, RG_NOTE_MOST_FADE = 15, RG_NOTE_MOST_SLIDE = 127;
const RG_NOTE_SHADE_WHOLE = 64, RG_NOTE_SHADE_CODES = 4 + 64;
const RG_FLAG_FADE_BITS = 0x1F, RG_FLAG_HAS_FADE = 16, RG_FLAG_SLIDE_BITS = 0x1FE0, RG_FLAG_HAS_SLIDE = 32, RG_FLAG_SLIDE_AT = 6;
const RG_FLAG_HAS_VIBRATO = 1 << 13, RG_FLAG_VIBRATO_AT = 14, RG_SHAPE_DUTY_BITS = 0x1FF, RG_SHAPE_HAS_DUTY = 1 << 8;
const RG_SHAPE_CARRIES = 1 << 9;
const RG_NAMES_HZ = 128, RG_NAMES_GLIDES = 256, RG_NOTE_MOST_HZ = 524288 * 16;
const RG_NAMES_METALLIC = 512, RG_NAMES_WAVE = 1024, RG_NOTE_MOST_METALLIC = 1;
const RG_NAMES_FALL = 2048, RG_NOTE_MOST_FALL_STEPS = 15, RG_FALL_RULES = 4;
const RG_NAMES_ATTENUATION = 4096, RG_NOTE_MOST_ATTENUATION = 15;
// The nearest linear volume to each attenuation (Audio::NoteFall::NEAREST_VOLUME).
const RG_NEAREST_VOLUME = [15, 12, 9, 8, 6, 5, 4, 3, 2, 2, 2, 1, 1, 1, 1, 0];
const RG_HZ_RECORDED = 2, RG_HZ_SQUARE = 3, RG_SQUARE_CLOCK_HZ = 131072, RG_SQUARE_LONGEST_WAVE = 2048, RG_NOISE_RUNGS = 8 * 14, RG_NOTE_SOUND_NUMBERS = 8, RG_HZ_LIST_NUMBERS = 8, RG_NOTE_GLIDES = 1 << 10;

/* rg_music.c's start_file_double. */
function rg_start_file_double(high, low) {
  const view = new DataView(new ArrayBuffer(8));
  view.setInt32(0, high);
  view.setInt32(4, low);
  return view.getFloat64(0);
}

/* rg_music.c's start_file_wave_rules: where a voiced part's rules for its notes' waves start. */
function rg_start_file_wave_rules(rules) {
  const instruments = rules[RG_NOTES_INSTRUMENTS];
  const same_recording = RG_NOTES_HEADER_NUMBERS + RG_NOTE_VOLUMES + 1;
  const clock_pitches = same_recording + instruments + RG_NOTE_KEYS + (rules[RG_NOTES_RECORDED] ? instruments + 1 : 1) * RG_NOTE_KEYS;
  const voiced = clock_pitches + 2 * rules[RG_NOTES_CLOCKS];
  return voiced + 2 + 2 * rules[voiced + 1];
}

/* rg_music.c's start_file_hz_rules: where a voiced part's rules for a pitch between keys start. */
function rg_start_file_hz_rules(rules) {
  const waves = rg_start_file_wave_rules(rules);
  const fall = waves + 1 + rules[waves] + 2;
  return fall + RG_FALL_RULES + 2 * rules[fall + 3];
}

/* rg_music.c's start_file_fall_rules: where a voiced part's rules for a fall start, before the hz rules: the first row
 * of note_sounds its falling notes are written into, whether a fall counts from its note's own tick, the denominator,
 * how many stretches of one tempo there are, and each one's first tick and numerator. */
function rg_start_file_fall_rules(rules) {
  const waves = rg_start_file_wave_rules(rules);
  return waves + 1 + rules[waves] + 2;
}

/* rg_music.c's start_file_fall_time. */
function rg_start_file_fall_time(rules, at, tick) {
  const count = rules[at + 3], stretch = at + RG_FALL_RULES;
  let time = 0;
  for (let i = 0; i < count; i++) {
    const from = rules[stretch + 2 * i];
    const to = i + 1 < count && rules[stretch + 2 * (i + 1)] < tick ? rules[stretch + 2 * (i + 1)] : tick;
    if (to > from) time += (to - from) * rules[stretch + 2 * i + 1];
  }
  return time;
}

/* rg_music.c's start_file_noise_hz_ticks. */
function rg_start_file_noise_hz_ticks(rules, hz_rules, hz) {
  const wanted = hz / 16;
  let nearest = 0, ticks = 0;
  for (let r = 0; r < RG_NOISE_RUNGS; r++) {
    const at = hz_rules + 1 + r * 3;
    const away = Math.abs(rg_start_file_double(rules[at], rules[at + 1]) - wanted);
    if (r === 0 || away < nearest) { nearest = away; ticks = rules[at + 2]; }
  }
  return ticks;
}

/* rg_music.c's start_file_square_hz_ticks. */
function rg_start_file_square_hz_ticks(hz) {
  const kept = Math.min(Math.max(Math.round(RG_SQUARE_LONGEST_WAVE - RG_SQUARE_CLOCK_HZ / (hz / 16)), 0), RG_SQUARE_LONGEST_WAVE - 1);
  return RG_SQUARE_LONGEST_WAVE - kept;
}

/* rg_music.c's start_file_hz_ticks. */
function rg_start_file_hz_ticks(rules, hz_rules, hz) {
  return rules[hz_rules] === RG_HZ_SQUARE ? rg_start_file_square_hz_ticks(hz) : rg_start_file_noise_hz_ticks(rules, hz_rules, hz);
}

/* rg_music.c's start_file_hz_row: a recorded note between keys written into row +row+. */
function rg_start_file_hz_row(note_sounds, row, rules, hz_rules, list, hz) {
  const entry = hz_rules + 5 + list * RG_HZ_LIST_NUMBERS;
  const mix_rate = rg_start_file_double(rules[hz_rules + 1], rules[hz_rules + 2]);
  let rate;
  if (rules[entry + 1]) {
    const width = rules[entry + 3];
    const number = rg_start_file_number(rules[entry + 2], width, rules[entry + 4]);
    const top = 2 ** (width * 8 - 1);
    const read = rules[entry + 5] && number >= top ? number - top * 2 : number;
    rate = read < 1 ? 1 : read;
  } else {
    rate = rg_start_file_double(rules[entry + 2], rules[entry + 3]);
  }
  const ratio = (hz / 16) / rg_start_file_double(rules[entry + 6], rules[entry + 7]);
  const step = ((rate / mix_rate) * ratio) * 65536;
  const into = 1 + row * RG_NOTE_SOUND_NUMBERS, from = 1 + rules[entry] * RG_NOTE_SOUND_NUMBERS;
  for (let i = 0; i < RG_NOTE_SOUND_NUMBERS; i++) note_sounds[into + i] = note_sounds[from + i];
  note_sounds[into + 1] = step >= 2147483647 ? 2147483647 : step < 1 ? 1 : Math.floor(step + 0.5);
}

/* rg_music.c's start_file_shade_side, start_file_shade_code and start_file_slide_named. */
function rg_start_file_shade_side(shade) {
  const left = shade < 0 ? RG_NOTE_SHADE_WHOLE : RG_NOTE_SHADE_WHOLE - shade;
  const right = shade > 0 ? RG_NOTE_SHADE_WHOLE : RG_NOTE_SHADE_WHOLE + shade;
  if (left >= right * 2) return 1;
  if (right >= left * 2) return 2;
  return 0;
}

function rg_start_file_shade_code(shade) {
  if (shade === 0) return 0;
  if (shade === -RG_NOTE_SHADE_WHOLE) return 1;
  if (shade === RG_NOTE_SHADE_WHOLE) return 2;
  return RG_NOTE_SHADE_CODES + shade;
}

function rg_start_file_slide_named(slide) {
  return slide === 0 || (slide <= RG_NOTE_MOST_SLIDE && (slide >> 4) > 0 && (slide & 7) > 0);
}

/* rg_music.c's start_file_event_fall: the record at +record+'s fall into +event+, where it names one the part takes and it is
 * in range. A tick's time is rounded to the nearest 256th of a frame, a half up, as Audio::NoteFall.in_frames rounds it.
 * The first drop is counted from the note's own frame, not its exact time (the time of the tick it falls on, less the note's frame). */
function rg_start_file_event_fall(event, record, takes, rules) {
  const names = rg_start_file_number(record + 20, 2, 0) & takes;
  const steps = rg_start_file[record + 27], every = rg_start_file_number(record + 28, 2, 0), after = rg_start_file_number(record + 30, 2, 0);
  // A record that names an attenuation sounds at the nearest linear volume, whatever its volume byte says.
  if ((names & RG_NAMES_ATTENUATION) && rg_start_file[record + 11] <= RG_NOTE_MOST_ATTENUATION) {
    event.attenuation = rg_start_file[record + 11];
    event.volume = RG_NEAREST_VOLUME[event.attenuation];
  }
  if ((names & RG_NAMES_FALL) && steps >= 1 && steps <= RG_NOTE_MOST_FALL_STEPS && every >= 1) {
    const at = rg_start_file_fall_rules(rules);
    const tick = rg_start_file_number(record, 2, 0), denominator = rules[at + 2];
    const round = (time) => Math.floor((2 * time + denominator) / (2 * denominator));
    const first = rg_start_file_fall_time(rules, at, tick + after);
    event.fall_steps = steps;
    event.fall_after = rules[at + 1] ? round(first - rg_start_file_fall_time(rules, at, tick)) : round(first) - 256 * event.frame;
    event.fall_every = round(rg_start_file_fall_time(rules, at, tick + after + every) - first);
  }
}

/* rg_music.c's start_file_event_voice: the record at +record+'s settings into +event+. */
function rg_start_file_event_voice(event, record, takes, wave_count) {
  const all_names = rg_start_file_number(record + 20, 2, 0), names = all_names & takes;
  const pitch = rg_start_file_number(record + 12, 2, 0), vibrato = rg_start_file_number(record + 16, 2, 0);
  const fade = rg_start_file[record + 14], slide = rg_start_file[record + 18];
  const shade = (rg_start_file[record + 19] << 24) >> 24;
  if ((names & RG_NAMES_PITCH) && pitch <= RG_NOTE_MOST_PITCH) { event.pitch = pitch; event.key = 0; }
  if ((names & RG_NAMES_FADE) && fade <= RG_NOTE_MOST_FADE) event.fade = fade;
  if (names & RG_NAMES_DUTY) event.duty = rg_start_file[record + 15];
  if (names & RG_NAMES_VIBRATO) {
    event.vibrato = (vibrato & 0xF) === 0 ? 0 : vibrato | ((all_names & RG_NAMES_CARRIES) ? 1 << 16 : 0);
  }
  if ((names & RG_NAMES_SLIDE) && rg_start_file_slide_named(slide)) event.slide = slide;
  if ((names & RG_NAMES_SHADE) && shade >= -RG_NOTE_SHADE_WHOLE && shade <= RG_NOTE_SHADE_WHOLE) event.side = rg_start_file_shade_code(shade);
  const hz = rg_start_file[record + 22] | (rg_start_file[record + 23] << 8) | (rg_start_file[record + 24] << 16);
  if ((names & RG_NAMES_HZ) && event.clock < 0 && hz >= 1 && hz <= RG_NOTE_MOST_HZ) { event.hz = hz; event.key = 0; }
  /* It carries on the note sounding, at its own volume or the part's (rg_music_fill_notes gives it the
   * recording that note struck). */
  if (names & RG_NAMES_GLIDES) event.glides = 1;
  const metallic = rg_start_file[record + 25], wave = rg_start_file[record + 26];
  if ((names & RG_NAMES_METALLIC) && metallic <= RG_NOTE_MOST_METALLIC) event.metallic = metallic;
  if ((names & RG_NAMES_WAVE) && wave < wave_count) event.wave = wave;
}

/* rg_music.c's start_file_voice_numbers: [fifth, sixth] with +event+'s settings in their places,
 * a hit's rattle and a wave note's waveform from the rules at +waves+ (rg_start_file_wave_rules). */
function rg_start_file_voice_numbers(flags, shapes, event, rules, waves) {
  let f = flags, s = shapes;
  const noise_bits = waves + 1 + rules[waves]; // when it rattles, then when not
  if (event.metallic >= 0) s |= HAS_NOISE_BITS | (rules[noise_bits + (event.metallic ? 0 : 1)] << NOISE_BITS_AT);
  if (event.wave >= 0) s |= HAS_WAVE | (rules[waves + 1 + event.wave] << WAVE_AT);
  if (event.fade >= 0) f = (f & ~RG_FLAG_FADE_BITS) | RG_FLAG_HAS_FADE | event.fade;
  if (event.slide >= 0) f = (f & ~RG_FLAG_SLIDE_BITS) | RG_FLAG_HAS_SLIDE | (event.slide << RG_FLAG_SLIDE_AT);
  if (event.vibrato >= 0) {
    f = (f & ~(RG_FLAG_HAS_VIBRATO | (0xFFFF << RG_FLAG_VIBRATO_AT))) | RG_FLAG_HAS_VIBRATO | ((event.vibrato & 0xFFFF) << RG_FLAG_VIBRATO_AT);
    s = (s & ~RG_SHAPE_CARRIES) | ((event.vibrato >> 16) ? RG_SHAPE_CARRIES : 0);
  }
  if (event.duty >= 0) s = (s & ~RG_SHAPE_DUTY_BITS) | RG_SHAPE_HAS_DUTY | event.duty;
  const slides = (f & RG_FLAG_HAS_SLIDE) && ((f >> RG_FLAG_SLIDE_AT) & 0x7F) !== 0;
  const wobbles = (f & RG_FLAG_HAS_VIBRATO) && ((f >> RG_FLAG_VIBRATO_AT) & 0xF) !== 0;
  if (slides && wobbles) {
    f &= ~(0xFFFF << RG_FLAG_VIBRATO_AT);
    s &= ~RG_SHAPE_CARRIES;
  }
  return [f, s];
}

/* rg_music.c's start_file_event_side and start_file_event_clock. */
function rg_start_file_event_side(pan, recorded) {
  return !recorded && pan < RG_NOTE_SIDES ? pan : RG_NOTE_SIDES;
}

function rg_start_file_event_clock(clock, key, clocks) {
  return key >= 0 && clock < clocks ? clock : -1;
}

/* An event of the part's own rest (rg_music.c's rest_of_part), on +frame+. */
function rg_start_file_rest(frame) {
  return { frame, key: -1, instrument: 0, recording: -1, volume: RG_NOTE_VOLUMES, side: RG_NOTE_SIDES, clock: -1,
           pitch: -1, fade: -1, duty: -1, vibrato: -1, slide: -1, hz: -1, row: -1, glides: 0, metallic: -1, wave: -1, attenuation: -1 };
}

/* rg_music.c's start_file_event_volume. */
function rg_start_file_event_volume(volume, loudness, recorded) {
  if (recorded && loudness !== RG_NOTE_NO_LOUDNESS) {
    if (loudness >= RG_NOTE_FULL_LOUDNESS) return RG_NOTE_VOLUMES - 1;
    return loudness === 0 ? 0 : RG_NOTE_VOLUMES + 1 + loudness;
  }
  return volume < RG_NOTE_VOLUMES ? volume : RG_NOTE_VOLUMES;
}

function rg_start_file_record_tick(records_at, record_bytes, record) {
  return rg_start_file_number(records_at + record * record_bytes, 2, 0);
}

/* rg_music.c's start_file_keep_event: +event+ after those in +events+. */
function rg_start_file_keep_event(events, event, total_frames) {
  if (event.frame >= total_frames) return;
  if (events.length > 0 && events[events.length - 1].frame === event.frame) events[events.length - 1] = event;
  else events.push(event);
}

/* rg_music.c's start_file_write_note: +event+ as a note's six numbers, from +into+ on in +music+. */
function rg_start_file_write_note(music, into, event, rules) {
  const heard = RG_NOTES_HEADER_NUMBERS;
  const pitches = heard + RG_NOTE_VOLUMES + 1 + rules[RG_NOTES_INSTRUMENTS];
  const lasts = pitches + RG_NOTE_KEYS;
  const clock_pitches = lasts + (rules[RG_NOTES_RECORDED] ? rules[RG_NOTES_INSTRUMENTS] + 1 : 1) * RG_NOTE_KEYS;
  const clock_lasts = clock_pitches + rules[RG_NOTES_CLOCKS];
  const voiced = clock_lasts + rules[RG_NOTES_CLOCKS];
  // Only a voiced part's rules go on past the clocks.
  const numbers = rules[RG_NOTES_RECORD_BYTES] === RG_NOTE_VOICED_BYTES ? rules[voiced + 1] : 0;
  const number_pitches = voiced + 2, number_lasts = number_pitches + numbers;
  const rest = event.key < 0, clocked = event.clock >= 0, numbered = event.pitch >= 0, between = event.hz >= 0;
  music[into] = event.frame;
  music[into + 1] = rest ? 0 : clocked ? rules[clock_pitches + event.clock]
    : numbered ? rules[number_pitches + event.pitch] : between ? -event.hz - 1 : rules[pitches + event.key];
  music[into + 2] = event.volume <= RG_NOTE_VOLUMES ? rules[heard + event.volume] : event.volume - RG_NOTE_VOLUMES - 1;
  music[into + 3] = rest ? rules[RG_NOTES_REST_LAST]
    : clocked ? rules[clock_lasts + event.clock]
    : numbered ? rules[number_lasts + event.pitch]
    : between ? (rules[RG_NOTES_RECORDED] ? event.row : rg_start_file_hz_ticks(rules, rg_start_file_hz_rules(rules), event.hz))
    : rules[RG_NOTES_RECORDED] === 0 && event.recording >= 0 ? event.recording // an FM note's own patch
    : rules[lasts + event.instrument * RG_NOTE_KEYS + event.key];
  const side = event.side >= RG_NOTE_SHADE_CODES - RG_NOTE_SHADE_WHOLE ? rg_start_file_shade_side(event.side - RG_NOTE_SHADE_CODES)
    : event.side;
  music[into + 4] = rest ? 0 : side < RG_NOTE_SIDES ? rules[RG_NOTES_SIDE_FLAGS + side] : rules[RG_NOTES_FLAGS];
  music[into + 5] = rest ? 0 : rules[RG_NOTES_SHAPES];
  if (!rest && rules[RG_NOTES_RECORD_BYTES] === RG_NOTE_VOICED_BYTES) {
    [music[into + 4], music[into + 5]] = rg_start_file_voice_numbers(music[into + 4], music[into + 5], event, rules, rg_start_file_wave_rules(rules));
  }
  if (!rest && (event.fall_steps || event.attenuation >= 0)) music[into + 5] |= HAS_FALL | (event.fall_row << FALL_AT);
  if (!rest && event.glides) music[into + 5] |= RG_NOTE_GLIDES | (event.volume === RG_NOTE_VOLUMES ? GLIDE_KEEPS_LOUDNESS : 0);
}

function rg_music_fill_notes(music, note_sounds, rules, tick_frames) {
  const ticks = rules[RG_NOTES_TICKS], records_at = rules[RG_NOTES_RECORDS_AT];
  // A part that loops on its own comes round at its own frame, to its own: the two numbers before its notes' room.
  const own_loop = music[rules[RG_NOTES_AT] - 5] > 0;
  const total_frames = own_loop ? music[rules[RG_NOTES_AT] - 5] : music[rules[RG_NOTES_SONG_AT]];
  const loop_frame = own_loop ? music[rules[RG_NOTES_AT] - 4] : music[rules[RG_NOTES_SONG_AT] + 1];
  const instruments = rules[RG_NOTES_INSTRUMENTS], record_bytes = rules[RG_NOTES_RECORD_BYTES];
  const same_recording = RG_NOTES_HEADER_NUMBERS + RG_NOTE_VOLUMES + 1;
  const clock_pitches = same_recording + instruments + RG_NOTE_KEYS + (rules[RG_NOTES_RECORDED] ? instruments + 1 : 1) * RG_NOTE_KEYS;
  const takes = record_bytes === RG_NOTE_VOICED_BYTES ? rules[clock_pitches + 2 * rules[RG_NOTES_CLOCKS]] : 0;
  const hz_rules = takes ? rg_start_file_hz_rules(rules) : -1;
  const frame_of = (tick) => (tick < ticks ? tick_frames[tick] : total_frames);

  let records = 0;
  while (records < rules[RG_NOTES_RECORDS] && rg_start_file_record_tick(records_at, record_bytes, records) !== RG_NOTE_ENDS_PART) records++;
  const order = [];
  for (let i = 0; i < records; i++) {
    let at = i;
    while (at > 0 && rg_start_file_record_tick(records_at, record_bytes, order[at - 1]) > rg_start_file_record_tick(records_at, record_bytes, i)) {
      order[at] = order[at - 1];
      at--;
    }
    order[at] = i;
  }

  const events = [];
  /* A glide reads the recording the note before it struck (IR::Tunes.struck_instrument). */
  let struck_instrument = 0, struck_recording = -1;
  for (let n = 0; n < records; n++) {
    const record = records_at + order[n] * record_bytes;
    const tick = rg_start_file_number(record, 2, 0), length = rg_start_file_number(record + 2, 2, 0);
    const key = rg_start_file[record + 4], instrument = rg_start_file[record + 5], volume = rg_start_file[record + 6];
    const named = instrument < instruments, played = key < RG_NOTE_KEYS ? key : -1;
    const clock = rg_start_file_event_clock(rg_start_file[record + 10], played, rules[RG_NOTES_CLOCKS]);
    const event = {
      frame: frame_of(tick), key: clock >= 0 ? 0 : played, instrument: named ? instrument + 1 : 0,
      recording: named ? rules[same_recording + instrument] : -1,
      volume: rg_start_file_event_volume(volume, rg_start_file_number(record + 8, 2, 0), rules[RG_NOTES_RECORDED]),
      side: rg_start_file_event_side(rg_start_file[record + 7], rules[RG_NOTES_RECORDED]), clock,
      pitch: -1, fade: -1, duty: -1, vibrato: -1, slide: -1, hz: -1, row: -1, glides: 0, metallic: -1, wave: -1, attenuation: -1,
    };
    if (takes && played >= 0) {
      rg_start_file_event_voice(event, record, takes, rules[rg_start_file_wave_rules(rules)]);
      rg_start_file_event_fall(event, record, takes, rules);
    }
    /* A note that falls has a row of note_sounds of its own, one for each record. */
    if (event.fall_steps || event.attenuation >= 0) {
      event.fall_row = rules[rg_start_file_fall_rules(rules)] + order[n];
      const into = 1 + event.fall_row * RG_NOTE_SOUND_NUMBERS;
      note_sounds[into] = event.fall_steps || 0;
      note_sounds[into + 1] = event.fall_steps ? event.fall_after : 0;
      note_sounds[into + 2] = event.fall_steps ? event.fall_every : 1;
      note_sounds[into + 3] = event.attenuation + 1;
    }
    if (event.glides) {
      event.instrument = struck_instrument;
      event.recording = struck_recording;
    } else if (played >= 0) {
      struck_instrument = event.instrument;
      struck_recording = event.recording;
    }
    if (event.hz >= 0 && rules[hz_rules] === RG_HZ_RECORDED) {
      event.row = rules[hz_rules + 3] + order[n];
      rg_start_file_hz_row(note_sounds, event.row, rules, hz_rules, event.instrument, event.hz);
    }
    rg_start_file_keep_event(events, event, total_frames);
    const ends = tick + length;
    if (length > 0 && !(n + 1 < records && rg_start_file_record_tick(records_at, record_bytes, order[n + 1]) <= ends)) {
      rg_start_file_keep_event(events, rg_start_file_rest(frame_of(ends)), total_frames);
    }
  }

  /* A song the file says plays once (rg_music_fill_song_length) does not come round. */
  const comes_round = own_loop || (rules[RG_NOTES_COMES_ROUND] !== 0 && music[rules[RG_NOTES_SONG_AT] + 2] === 0);
  const made = events.length;
  let split = 0, silence = false, strike = false;
  if (comes_round) {
    while (split < made && events[split].frame < loop_frame) split++;
    if (!(split < made && events[split].frame === loop_frame)) {
      const held = split > 0 ? events[split - 1] : null;
      const ending = made > 0 ? events[made - 1] : null;
      if (!(held && held.key >= 0)) silence = ending !== null && ending.key >= 0;
      else {
        strike = !(ending.key === held.key && ending.recording === held.recording && ending.volume === held.volume &&
                   ending.side === held.side && ending.clock === held.clock && ending.pitch === held.pitch &&
                   ending.fade === held.fade && ending.duty === held.duty && ending.vibrato === held.vibrato &&
                   ending.slide === held.slide && ending.hz === held.hz && ending.glides === held.glides &&
                   ending.metallic === held.metallic && ending.wave === held.wave &&
                   ending.fall_steps === held.fall_steps && ending.fall_after === held.fall_after && ending.fall_every === held.fall_every &&
                   ending.attenuation === held.attenuation);
      }
    }
  }

  let first = rules[RG_NOTES_AT];
  let again = first + rules[RG_NOTES_FIRST_ROOM] * RG_NOTE_NUMBERS;
  const at_loop = strike ? { ...events[split - 1], frame: loop_frame } : rg_start_file_rest(loop_frame);
  for (let i = 0; i < split; i++, first += RG_NOTE_NUMBERS) rg_start_file_write_note(music, first, events[i], rules);
  if (silence) {
    rg_start_file_write_note(music, first, at_loop, rules);
    first += RG_NOTE_NUMBERS;
  }
  if (silence || strike) {
    rg_start_file_write_note(music, again, at_loop, rules);
    again += RG_NOTE_NUMBERS;
  }
  for (let i = split; i < made; i++, first += RG_NOTE_NUMBERS) {
    rg_start_file_write_note(music, first, events[i], rules);
    if (comes_round) {
      rg_start_file_write_note(music, again, events[i], rules);
      again += RG_NOTE_NUMBERS;
    }
  }
}

/* --- a song's length in the file (rg_music.h, rg_music_fill_song_length; rg_music.c says each step) --- */

const RG_LENGTH_SONG_AT = 0, RG_LENGTH_TICKS = 1, RG_LENGTH_LONGEST = 2, RG_LENGTH_LENGTH = 3, RG_LENGTH_LOOP = 8;

/* rg_music.c's start_file_tick: the tick the four numbers of +rules+ from +where+ on name. */
function rg_start_file_tick(rules, where) {
  const width = rules[where + 1];
  const number = rg_start_file_number(rules[where], width, rules[where + 2]);
  const top = 2 ** (width * 8 - 1);
  const tick = rules[where + 3] && number >= top ? number - top * 2 : number;
  return Math.min(Math.max(tick, 0), 0x7fffffff);
}

/* rg_music.c's start_file_every_bit_set: whether the number the rules from +where+ on name has all its bits set. */
function rg_start_file_every_bit_set(rules, where) {
  const width = rules[where + 1];
  return rg_start_file_number(rules[where], width, rules[where + 2]) === 2 ** (width * 8) - 1;
}

function rg_music_fill_song_length(music, rules, tick_frames) {
  const song = rules[RG_LENGTH_SONG_AT], ticks = rules[RG_LENGTH_TICKS], longest = rules[RG_LENGTH_LONGEST];
  const frame_of = (tick) => (tick < ticks ? tick_frames[tick] : longest);
  let total = music[song], loop = music[song + 1];
  if (rules[RG_LENGTH_LENGTH]) total = Math.min(Math.max(frame_of(rg_start_file_tick(rules, RG_LENGTH_LENGTH + 1)), 1), longest);
  if (rules[RG_LENGTH_LOOP]) {
    if (rg_start_file_every_bit_set(rules, RG_LENGTH_LOOP + 1)) {
      /* No loop (IR::StartFile.no_loop?): the song plays once. */
      loop = 0;
      music[song + 2] = 1;
    } else {
      loop = frame_of(rg_start_file_tick(rules, RG_LENGTH_LOOP + 1));
    }
  }
  music[song] = total;
  music[song + 1] = loop < total ? loop : 0;
}

/* --- a part's wave in the file (rg_music.h, rg_music_fill_wave; rg_music.c says each step) --- */

const RG_WAVE_FILL_BYTES = 16, RG_WAVE_FILL_STEPS = 32;

function rg_music_fill_wave(waveforms, which, at) {
  const steps = 1 + which * RG_WAVE_FILL_STEPS;
  for (let i = 0; i < RG_WAVE_FILL_BYTES; i++) {
    waveforms[steps + 2 * i] = rg_start_file[at + i] >> 4;
    waveforms[steps + 2 * i + 1] = rg_start_file[at + i] & 0xf;
  }
}
