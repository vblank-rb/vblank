/*
 * The music player, the sound effects and the pitch wobble, swell and shape stepping that only
 * notes do (see rg_music.h). A runtime feature (backends/runtime_features.rb): this file is
 * included at the end of rg_sound.c, for a game that plays a tune or a sound effect, so it reads
 * the sound runtime's own voices as if it were written there. A game with neither builds without
 * it.
 *
 * The player. A song is a set of parts played together, each walking its own list of notes, all
 * reading one frame counter so they stay in step. Every frame the player first catches up with
 * what the game asked for — a different tune silences the old one and starts the new one from
 * its first frame — then plays each part's next note if it is due on this frame, then moves the
 * counter on, coming round at the song's end to the frame it loops from. A song that plays once
 * does not come round: it ends there, and on the next frame its parts go quiet and no tune is
 * playing. That is the interpreter's order (Reference::Player#blank_wake), and keeping it is what
 * makes the two logs agree line for line. A game on its sound driver's timer walks the same steps on
 * the timer's wakes instead (Reference::Player#timer_wake), counted in whole numbers (see "the
 * program's clock" below).
 *
 * Its share of the sound runtime's hooks: the timer's wakes before the blank (sound_wakes_before_blank),
 * the blank's wake (sound_frame, after the mixer's slice is made if the game has the mix feature), the
 * blank passed (sound_frame_ended), a voice the game's own beep, wave or stop_wave took
 * (voice_taken_by_game), and a windowless run printing a moment (moment_printed).
 *
 * What the lowering writes for the player, all whole numbers. (The rules it reads from
 * rg_game_sound_rules are described atop rg_sound.c.)
 *
 * rg_game_effects: how many sound effects there are, 1 if each wave note puts its waveform in — any
 * effect plays the wave voice, or a note names a waveform of its own (see wave_put_in) — 1 for the
 * sound program's timer clock, 2 for a driver woken by the blank, else 0 (TIMER_CLOCK,
 * DRIVER_ON_BLANK) — what the effects' tempo count adds a wake of a driver, 0 with none
 * (EFFECT_STEP) — 1 where the effects cut their own notes
 * (rg_mix_start_music_note's +cuts+), else 0 — where a song's start sets the tempo count, -1 for nowhere,
 * and the sound driver's habits as bits (see EFFECT_DRIVER_HABITS) — then six numbers each, in the order
 * they were declared — the song it plays (by which the log names it), which entry of rg_game_music holds
 * its notes, its rank (IR::Tunes.effect_rank), its group (-1 for none, else which of the game's groups),
 * its priority (IR::Tunes.priority_of) and whether it keeps its voices — then every effect's number
 * again, highest rank first (IR::Tunes.effects_by_rank). An effect plays its parts' notes once each as
 * written, so only the first list of each part of its entry is walked. For a driver, on the timer or woken by the blank, the clock's
 * numbers follow (Computer::Sound#driver_wake_clock_numbers): a wake and a frame in its units, the first wake
 * in two halves, the high first, how many units before a blank its slice is made, what a wake adds to the
 * count of the frames of a note's shapes (0 where they step once a wake), then for each song where its
 * tempo's stretches are, and the stretches.
 *
 * rg_game_music:
 *
 *   how many entries there are — every song, numbered as the log numbers them, and then every
 *   sound effect's notes again, as written, since the same Score played as a tune is put right for
 *   coming round and an effect never comes round — then where each entry starts in the array,
 *   then each entry:
 *     total frames, the frame it loops from, 1 if it plays once and ends, its rank
 *     (IR::Tunes.song_rank: who gives way on the mixer), how many parts, then three numbers for a
 *     loop that keeps the fraction of a frame it has (IR::Tunes.exact_loop): its whole frames, its
 *     fraction in 65536ths and the count's value as the first time round ends (all 0 for a loop of
 *     whole frames),
 *     then each part:
 *       the kind of voice it plays on (0 square, 1 wave, 2 noise, 3 a recording on the mixer),
 *       which of its song's parts it is, two numbers for what the voice sounds like — a square
 *       part's eighths high and 0, a wave part's waveform and 0, a noise part's bits and the
 *       64ths of a second it holds each step of volume, a recorded part's lane (which of the
 *       song's recorded parts it is) and 0 — notes the first time through, notes every time
 *       after,
 *       then those notes, six numbers each: the frame it starts on, which of the songs' pitches
 *       it is (0 is a rest; a pitch need not be a whole number of Hz, so the log is given the
 *       number and reads the pitch back from it), its volume, and the ticks it lasts on its
 *       voice's clock (one wave, or one step of the hiss) — or, on a recorded part, which row of
 *       rg_game_note_sounds it sounds (-1 for a rest) — and how it fades or swells when the note
 *       or its part set it: the voice's four bits of it (Audio::NoteFade#bits) with HAS_FADE
 *       set, or 0 to leave it to the voice (see note_fade) — and in the same number, how it
 *       slides its pitch when it or its part set it: HAS_SLIDE set, and the slide's seven bits
 *       (Audio::PitchSlide#bits) from SLIDE_AT up (see note_slide), how it wobbles (HAS_VIBRATO
 *       and VIBRATO_AT), and the speaker it plays from in the top two bits (see note_pan) — and
 *       a square note's shapes when it or its part set them: HAS_DUTY set, and the shapes'
 *       eight bits under it (Audio::Duty#bits; see shape_start), or 0 for its part's one shape
 *
 * rg_game_note_sounds: how many rows, then eight numbers each — the recording a note plays, how
 * far through it the mixer reads for each of its own samples (the note's pitch), how far back it
 * reads at the recording's end, and the note's shape: 1 if it has one, then its four numbers.
 * The note's own shape, else its part's, else its recording's; everything a recorded note is,
 * but how loud.
 *
 * A part has two more numbers after its notes' counts: the frame it comes round at and the frame it comes round to
 * (Audio::Music::PartLoop), both 0 for a part that follows its song's own loop. A song's parts all have them or none does.
 * Such a part walks a frame count of its own, from the first frame of the song.
 *
 * A part has two lists because a song that loops from part way through plays its introduction
 * once: the first list is the whole part, the second what it plays each time it comes round
 * (worked out once, for every backend, by IR::Tunes.loop_passes).
 */
#include "rg_music.h"

/* A song has at most a part for each of the console's own voices and one for each of the mixer's:
 * a game is checked the way a cartridge build checks it, and that refuses a song with more. */
#define PARTS_MOST 20
#define NUMBERS_PER_NOTE 6
#define HAS_FADE 16        /* a note's fade bits (FADE_STEP_BITS, FADE_UP), and beside them, set when the note or its part set one */
#define HAS_SLIDE 32       /* ...and above that, set when the note or its part set a slide */
#define SLIDE_AT 6         /* ...whose seven bits (Audio::PitchSlide#bits) are above that again */
#define SLIDE_BITS 0x7F
#define HAS_VIBRATO (1 << 13)  /* ...and in a note, set when it or its part set a wobble, */
#define VIBRATO_AT 14          /* ...whose sixteen bits (Audio::Vibrato#bits) are above it: */
#define VIBRATO_BITS 0xFFFF
#define VIBRATO_FOUR_BITS 0xF  /* the depth, */
#define VIBRATO_SPEED_AT 4     /* ...the speed above it, */
#define VIBRATO_AFTER_AT 8     /* ...and the wait above that */
#define PAN_AT 30              /* ...and at the top of a note, its speaker (Audio::Pan.bits_of; see PAN_LEFT): */
#define PAN_BITS 3
#define HAS_DUTY (1 << 8)      /* a note's sixth number: set when it or its part set its shapes, */
#define DUTY_BITS 0xFF         /* ...whose eight bits (Audio::Duty#bits) are under it */
#define CARRIES_VIBRATO (1 << 9) /* ...and above it, set when its vibrato carries its swing on */
#define GLIDES (1 << 10)         /* ...and set on a recorded note that carries on the one sounding */
#define GLIDE_KEEPS_LOUDNESS (1 << 29) /* ...and with it where that note keeps its loudness, naming none */
#define HAS_NOISE_BITS (1 << 11) /* ...and set on a drum hit that says whether it rattles, */
#define NOISE_BITS_AT 12         /* ...its noise bits (Audio::Sound.noise_register_bits) above it */
#define NOISE_BITS 0xF
#define HAS_FALL (1 << 30)      /* set on a square or noise note that falls (Audio::NoteFall): its row of rg_game_note_sounds is above it, */
#define FALL_AT 17
#define FALL_ROW_BITS 0xFFF
#define HAS_WAVE (1 << 16)       /* ...and set on a wave note that names a waveform of its own, */
#define WAVE_AT 17               /* ...that waveform's number above it */
#define VIBRATO_CARRIES_LOGGED (1 << 16) /* ...which the log says above the vibrato's bits */
#define NUMBERS_PER_NOTE_SOUND 8

/* The kinds of part, by the number the lowering writes for each. */
#define PART_SQUARE 0
#define PART_WAVE 1
#define PART_NOISE 2
#define PART_RECORDED 3
/* A part on one of the FM chip's voices, which the log names from FM_FIRST_VOICE (IR::Tunes::FM_CHANNEL), after the
 * voice a wave takes (the part's second tone number): only its log is made here. */
#define PART_FM 4
#define FM_FIRST_VOICE 5
#define FM_VOICES 6
#define FM_FILE_PATCH (1 << 24) /* a patch of the start file is this plus where it is there (Computer::SoundLog::FM_FILE_PATCH) */
#define FM_PATCH_BYTES 46      /* a patch's bytes in the start file */

/* Where things are in rg_game_sound_rules (after the four atop rg_sound.c) and rg_game_music. */
#define FULL_LEVEL (rg_game_sound_rules[4])
#define LEVEL_SHIFT (rg_game_sound_rules[5])
#define WAVE_QUARTERS 6
#define COUNTED_A_FRAME (rg_game_sound_rules[WAVE_QUARTERS + VOLUMES + 1])
#define LOUDEST (VOLUMES - 1)
#define SONG_COUNT (rg_game_music[0])
#define SONG_STARTS 1
#define NUMBERS_PER_SONG 8 /* five numbers, then the loop's whole frames, its fraction in 65536ths, and the count's value at the first time round's end */
#define NUMBERS_PER_PART 11 /* six numbers, then where the part comes round at and to when it loops on its own (0 and 0 when it does not), then
                            * the loop's whole frames, its fraction in 65536ths and the count's value at the first time round's end (all 0 for a
                            * loop of whole frames) */
#define EFFECT_COUNT (rg_game_effects[0])
#define NOTES_PUT_IN_WAVEFORMS (rg_game_effects[1])
#define EFFECTS_CUT_NOTES (rg_game_effects[4]) /* 1 where an effect's note takes its part's own voice */
#define EFFECT_COUNT_AT_SONG_START (rg_game_effects[5]) /* where a song's start sets the tempo count, -1 for nowhere */
/* The sound driver's habits (Audio::SoundDriver), a bit each, none set for a game that names none. */
#define EFFECT_DRIVER_HABITS (rg_game_effects[6])
#define HABIT_TUNE_TEMPO 1          /* the count is the tune's tempo (see tune_tempo) */
#define HABIT_STARTS_ON_TICK 2      /* an effect starts only on a wake holding a tick */
#define HABIT_SILENT_STOPS_TICKS 4  /* the count stands still while the music is at volume 0 */
#define HABIT_EFFECTS_TAKE_VOICES 8 /* a voice an effect sounded on stays silent for the song until a song starts */
#define EFFECTS_TAKE_VOICES (EFFECT_DRIVER_HABITS & HABIT_EFFECTS_TAKE_VOICES)
#define HABIT_KEEPS_LAST_REQUEST 16 /* a wake hears only the last effect and the last song asked before it */
#define HABIT_CALL_ROUNDS_TICKS 32 /* a call rounds ticks to the nearest wake */
#define HABIT_CALL_WAITS_FOR_LOOP 64 /* a call before the game loop waits for the first wake */
#define EFFECTS_ON_TUNE_TEMPO (EFFECT_DRIVER_HABITS & HABIT_TUNE_TEMPO)
#define EFFECTS_START_ON_TICK (EFFECT_DRIVER_HABITS & HABIT_STARTS_ON_TICK)
#define EFFECTS_AT_ONCE (EFFECT_DRIVER_HABITS >> 8) /* the most effects of no group running at once, nought for no cap */
#define SILENT_MUSIC_STOPS_TICKS (EFFECT_DRIVER_HABITS & HABIT_SILENT_STOPS_TICKS)
#define KEEPS_LAST_REQUEST (EFFECT_DRIVER_HABITS & HABIT_KEEPS_LAST_REQUEST)
#define CALL_ROUNDS_TICKS (EFFECT_DRIVER_HABITS & HABIT_CALL_ROUNDS_TICKS)
#define CALL_WAITS_FOR_LOOP (EFFECT_DRIVER_HABITS & HABIT_CALL_WAITS_FOR_LOOP)
#define EFFECT_ROWS 7
#define NUMBERS_PER_EFFECT 6
/* Each effect's numbers in rg_game_effects, by where they are in its row. */
#define EFFECT_SONG 0
#define EFFECT_NOTES 1
#define EFFECT_RANK 2
#define EFFECT_GROUP 3
#define EFFECT_PRIORITY 4
#define EFFECT_KEEPS_VOICES 5
/* Room for every sound effect a game has, each keeping where it is: a game's own effects are a
 * handful, and a cartridge's whole set of sequences, decoded, is a few hundred. More stops the
 * program, saying so. */
#define EFFECTS_MOST 512

/* A song's notes on a recording are sounded by the mixer, when the game has the mix feature. A
 * recorded part can only exist in a game that has it (a recording is a declaration of the mix), so
 * a game with music and no recordings builds without the mixer: these then answer that nothing is
 * sounding, and no part ever asks. (The mix feature is included before this one: it names
 * itself first, RuntimeFeatures `after:`.) */
#ifdef RG_FEATURE_MIX
#define mixer_start_note rg_mix_start_music_note
#define mixer_glide_note rg_mix_glide_music_note
#define mixer_release_note rg_mix_release_music
#define mixer_release_all_notes rg_mix_release_all_music
#define mixer_rescale_note rg_mix_rescale_music
#define mixer_record_peak record_peak
#else
static inline int32_t mixer_start_note(int32_t effect, int32_t lane, int32_t rank, const int32_t *sound, int32_t loudness,
                                       int32_t cuts) {
  (void)effect, (void)lane, (void)rank, (void)sound, (void)loudness, (void)cuts;
  return 0;
}
static inline int32_t mixer_glide_note(int32_t effect, int32_t lane, const int32_t *sound, int32_t loudness) {
  (void)effect, (void)lane, (void)sound, (void)loudness;
  return 0;
}
static inline int32_t mixer_release_note(int32_t effect, int32_t lane) {
  (void)effect, (void)lane;
  return 0;
}
static inline void mixer_release_all_notes(void) {}
static inline void mixer_record_peak(void) {}
static inline int32_t mixer_rescale_note(int32_t lane, int32_t loudness) {
  (void)lane, (void)loudness;
  return 0;
}
#endif

/* --- the player --- */

/* One part of the playing song: the list of notes it is walking now, which comes next, and what
 * it plays them on. */
typedef struct {
  const int32_t *notes;
  int32_t count;
  int32_t next;
  int32_t kind;   /* PART_SQUARE, PART_WAVE, PART_NOISE, PART_RECORDED or PART_FM */
  int32_t voice;  /* the voice it plays on, by the console's count of them; 0 for a recorded part */
  int32_t number; /* which of its song's parts it is, which is how the log names it */
  int32_t tone;   /* a square part's eighths high, a wave part's waveform, a noise part's bits, a
                   * recorded part's lane: which of the song's recorded parts it is */
  int32_t fade;   /* a noise part: the 64ths of a second a hit holds each step of volume */
  const int32_t *again_notes; /* the other list: the notes every time round after the first, which a part that loops on its own goes to */
  int32_t again_count;
  int32_t loop_end;  /* a part that loops on its own (Audio::Music::PartLoop): the frame it comes round at, else 0 */
  int32_t loop_from; /* ...and the frame it comes round to */
  int32_t frame;     /* ...and how far into its own loop it is */
  int32_t exact_whole;    /* ...a loop that keeps the fraction of a frame it has (IR::Tunes::ExactLoop): its whole frames, */
  int32_t exact_fraction; /* its fraction in 65536ths, */
  int32_t exact_count;    /* where the count of that fraction has got to, */
  int32_t exact_phase;    /* where it stood as this time round started, */
  int32_t exact_start;    /* and as the first time round started */
} part_walk;

/* A note a song's part is holding on a voice: the volume it was written at (0 for a rest), and
 * what it sounds like. Kept here and not read back off the voice, because a beep can borrow the
 * second voice while the part's note is still being held, and it is the part's note the music
 * volume sounds again. A hit on the noise voice is never held: it rings and fades by itself, so
 * a new volume waits for the next hit. A recorded part's note is held on the mixer, by its lane,
 * and its volume is a loudness out of 512. */
typedef struct {
  int32_t voice; /* a console voice, or 0 for the mixer */
  int32_t lane;  /* a recorded part's lane, for the mixer */
  int32_t volume;
  int32_t wave_ticks;
  int32_t eighths_high;
  int32_t fade;  /* how a square note fades or swells, as note_fade has it */
} held_note;

static int32_t wanted = -1;  /* the tune the game last named, or -1 for none */
static int32_t playing = -1; /* ...and the one the player is on, which catches up each frame */
static int32_t ended = -1;   /* a tune that played once and reached its end, or -1 */
static int32_t stops;        /* how many times the game has asked to stop... */
static int32_t stops_seen;   /* ...and how many of those the player has acted on */
static bool music_held;      /* the game called hold_music: the tune stays where it is */

static const int32_t *song; /* the playing song's numbers */
static int32_t song_frame;  /* how far into it, in frames */
static int32_t song_end;    /* the frame this time round ends on (an exact loop moves it each time round) */
static int32_t loop_phase;    /* ...and where it stood as this time round started (the part's own, while a part that loops on its own plays) */
static int32_t loop_started;  /* ...and as the first time round started (the same) */
static int32_t loop_fraction; /* where the count of the loop's fraction of a frame has got to, in 65536ths */
static int32_t voices_taken;  /* a bit a console voice a sound effect has sounded on since the song started */
static int32_t part_count;
static part_walk parts[PARTS_MOST];

static const int32_t *level_variable; /* where the game keeps its music volume, if it has one */
static int32_t level = -1;            /* the volume the notes sounding were set at (full, at power-on) */

/* The voices holding a note, in the order each first took one since the song started — the order
 * the interpreter's own record keeps, and so the order a change of volume is logged in. */
static held_note holding[PARTS_MOST];
static int32_t holding_count;

/* The level the song's notes play at on this wake: the music volume the program picked up, or the
 * game's own where a tune starts as the game names it; -1 for a game that never names one
 * (Reference::Player#play_song_frame's +level+). */
static int32_t song_level = -1;
/* ...and the music volume the program last picked up, -1 for a game that never sets one. */
static int32_t level_picked = -1;

/* --- the program's clock ---
 *
 * The sound program wakes at every vertical blank (the blank clock), or on the game's sound driver's
 * timer (the timer clock, TIMER_CLOCK): Reference::SoundProgram and IR::SoundTimeline say how. On the
 * timer clock every length is a whole number of one unit (IR::SoundTimeline#wake_clock): a wake is
 * WAKE_UNITS, a frame FRAME_UNITS, and the first wake is FIRST_UNITS from the start of pass 0. The
 * program keeps the next wake's distance past the blank that started the pass running now, adds a wake
 * each wake and takes a frame off at each blank, so it never divides, never rounds and never drifts. */
#define TIMER_CLOCK (rg_game_effects[2] == 1)
/* A driver woken by the vertical blank (IR::SoundTimeline#driver_on_blank?): the blank clock, with the
 * timer wake's counts and order (Reference::SoundProgram#wake_driver_at_blank). */
#define DRIVER_ON_BLANK (rg_game_effects[2] == 2)
#define TIMER_NUMBERS_AT (EFFECT_ROWS + (EFFECT_COUNT * NUMBERS_PER_EFFECT) + EFFECT_COUNT)
#define WAKE_UNITS ((int64_t)rg_game_effects[TIMER_NUMBERS_AT])
/* With no driver a frame is one unit, so the stamp of a request a pass sends is the next blank. A
 * driver woken by the blank counts units as the timer's does, so a request at a row has a moment. */
#define FRAME_UNITS (TIMER_CLOCK || DRIVER_ON_BLANK ? (int64_t)rg_game_effects[TIMER_NUMBERS_AT + 1] : 1)
#define FIRST_UNITS ((int64_t)(((uint64_t)(uint32_t)rg_game_effects[TIMER_NUMBERS_AT + 2] << 32) | \
                               (uint32_t)rg_game_effects[TIMER_NUMBERS_AT + 3]))
/* How many units before a blank the console makes the slice of mixed sound that blank ends
 * (IR::SoundTimeline#mix_moment): nought where it makes it at the blank. */
#define MIX_EARLY_UNITS ((int64_t)rg_game_effects[TIMER_NUMBERS_AT + 4])
static int64_t next_wake = -1; /* the next timer wake, in units past the pass's first blank; -1 before the first is counted */
static int32_t woken;          /* how many timer wakes have run */
static int32_t loop_begun; /* 1 from the game loop's start */
static int32_t walked = -1;    /* the tick of the song the player walked last, or -1 before its first */

/* --- the requests ---
 *
 * What the game asks of the sound program (Reference::SoundProgram#deliver) is kept until a wake picks
 * it up: every request stamped at or before the wake, in stamp order and then in the order the game
 * sent them. A request's stamp is its distance in units past the first blank of the pass that runs
 * now, and its place among things at one moment: the requests a pass sends with no row are stamped
 * at the blank that ends it, before that blank's wake, and one sent at a row that many lines after
 * the blank that started it, after that blank's wake. A wake on the timer clock comes after all three.
 *
 * On the blank clock, a driver that hears every request picks each up as it is sent: the blank's wake
 * would pick every one up in the order sent, and nothing between reads what they change, so the two
 * are the same. */
enum { REQUEST_EFFECT, REQUEST_SONG, REQUEST_STOP, REQUEST_HOLD, REQUEST_LEVEL };
enum { RANK_PASS_END = 0, RANK_BLANK_WAKE = 1, RANK_ROW = 2, RANK_CALL = 3, RANK_TIMER_WAKE = 4 };

typedef struct {
  int32_t kind;  /* REQUEST_ */
  int32_t value; /* the effect or song (-1 for a number naming none), whether held, or the level */
  int32_t rank;  /* RANK_PASS_END, RANK_ROW or RANK_CALL */
  int32_t order; /* the order the game sent it in */
  int64_t at;    /* its stamp, in units past the pass's first blank */
} sound_request;

/* The program keeps every request until a wake picks it up, as many as the game sends, as the interpreter
 * does: a pass keeps a few, and a first wake far into the game keeps all sent before it. */
static sound_request *requests, *due_requests;
static int32_t request_count, request_room;
static int32_t requests_sent;

/* Room for +count+ requests, and for as many picked up at one wake. */
static void make_request_room(int32_t count) {
  if (count <= request_room) return;
  request_room = count > 2 * request_room ? count : 2 * request_room;
  requests = realloc(requests, (size_t)request_room * sizeof *requests);
  due_requests = realloc(due_requests, (size_t)request_room * sizeof *due_requests);
  if (!requests || !due_requests) rg_fault("there is no memory left for the requests to the sound program");
}

static void request_effect(int32_t effect);

static int requests_wait(void) { return TIMER_CLOCK || DRIVER_ON_BLANK || KEEPS_LAST_REQUEST; }

/* Act on +request+ as the game asked it (Reference::SoundProgram#pick_up). */
static void pick_up(const sound_request *request) {
  switch (request->kind) {
  case REQUEST_EFFECT:
    if (request->value >= 0) request_effect(request->value);
    break;
  case REQUEST_SONG:
    if (request->value >= 0) wanted = request->value;
    break;
  case REQUEST_STOP:
    wanted = -1;
    stops++;
    break;
  case REQUEST_HOLD: music_held = request->value != 0; break;
  default: level_picked = request->value; break;
  }
}

static void deliver(int32_t kind, int32_t value, int64_t at, int32_t rank) {
  sound_request request = {kind, value, rank, ++requests_sent, at};
  if (!requests_wait()) {
    pick_up(&request);
    return;
  }
  make_request_room(request_count + 1);
  requests[request_count++] = request;
}

/* The music volume a pass leaves, sent as it ends. On the timer clock, where the next wake is not before
 * this one's stamp, a volume still kept from an earlier pass is picked up by that same wake, which hears
 * only the later: so this one takes its place, and a first wake far into the game keeps one volume rather
 * than one a pass. */
static void deliver_level(int32_t value) {
  if (TIMER_CLOCK && next_wake >= FRAME_UNITS) {
    for (int32_t i = 0; i < request_count; i++) {
      if (requests[i].kind != REQUEST_LEVEL) continue;
      requests[i] = (sound_request){REQUEST_LEVEL, value, RANK_PASS_END, ++requests_sent, FRAME_UNITS};
      return;
    }
  }
  deliver(REQUEST_LEVEL, value, FRAME_UNITS, RANK_PASS_END);
}

static void deliver_plain(int32_t kind, int32_t value) { deliver(kind, value, FRAME_UNITS, RANK_PASS_END); }

static int request_before(const sound_request *a, const sound_request *b) {
  if (a->at != b->at) return a->at < b->at;
  if (a->rank != b->rank) return a->rank < b->rank;
  return a->order < b->order;
}

/* The place a driver that keeps the last request has for each kind (SoundProgram::REQUEST_SLOT_BY_KIND):
 * 1 for an effect, 2 for a song or a stop, 0 for a kind that has none. */
static int32_t request_slot(int32_t kind) { return kind == REQUEST_EFFECT ? 1 : kind == REQUEST_SONG || kind == REQUEST_STOP ? 2 : 0; }

/* Every request stamped before +at+ and +rank+, picked up in stamp order; with +last_only+, only the last
 * of each slot of those (Reference::SoundProgram#pick_up_before, #play_here). */
static void pick_up_before(int64_t at, int32_t rank, int last_only) {
  sound_request *due = due_requests;
  int32_t count = 0, kept = 0;
  for (int32_t i = 0; i < request_count; i++) {
    const sound_request *request = &requests[i];
    if (request->at < at || (request->at == at && request->rank < rank)) {
      int32_t place = count++;
      while (place > 0 && request_before(request, &due[place - 1])) {
        due[place] = due[place - 1];
        place--;
      }
      due[place] = *request;
    } else {
      requests[kept++] = *request;
    }
  }
  request_count = kept;
  int32_t last[3] = {-1, -1, -1};
  for (int32_t i = 0; last_only && i < count; i++) last[request_slot(due[i].kind)] = i;
  for (int32_t i = 0; i < count; i++) {
    int32_t slot = request_slot(due[i].kind);
    if (!last_only || slot == 0 || last[slot] == i) pick_up(&due[i]);
  }
}

/* Every request kept so far, picked up where the game asks for something to be played at once
 * (`now: true`, Reference::SoundProgram#play_here), after the game's own sound. */
static void pick_up_requests_here(void) {
  rg_sound_play_own_for_here();
  pick_up_before(INT64_MAX, RANK_TIMER_WAKE, 0);
}

static void refuse_unknown_song(int32_t number) {
  if (number < 0 || number >= SONG_COUNT) rg_fault("there is no song number %d", (int)number);
}

void rg_music_request(int32_t number) {
  refuse_unknown_song(number);
  deliver_plain(REQUEST_SONG, number);
}

void rg_music_request_one_of(const int32_t *songs, int32_t count, int32_t which) {
  if (which >= 0 && which < count) refuse_unknown_song(songs[which]);
  deliver_plain(REQUEST_SONG, which >= 0 && which < count ? songs[which] : -1);
}

void rg_music_request_at_row(int32_t number, int32_t at) {
  refuse_unknown_song(number);
  deliver(REQUEST_SONG, number, at, RANK_ROW);
}

void rg_music_row_request_one_of(const int32_t *songs, int32_t count, int32_t which, int32_t at) {
  if (which >= 0 && which < count) refuse_unknown_song(songs[which]);
  deliver(REQUEST_SONG, which >= 0 && which < count ? songs[which] : -1, at, RANK_ROW);
}

void rg_music_stop(void) { deliver_plain(REQUEST_STOP, 0); }

/* A `now:` request on the timer has just been sent, at row 0 (Reference::SoundProgram#deliver_at_call):
 * it comes after what is sent at that row, and what the pass sent before it with no row goes with it, at its
 * moment and in the order sent, the music volume as it is now among them. */
void rg_music_call_made(void) {
  int32_t call = request_count - 1;
  if (level_variable) deliver_level(*level_variable);
  requests[call].rank = RANK_CALL;
  for (int32_t i = 0; i < request_count; i++) {
    if (requests[i].rank != RANK_PASS_END || requests[i].at != FRAME_UNITS) continue;
    requests[i].at = 0;
    requests[i].rank = RANK_CALL;
  }
}

/* The tune stays where it is, or carries on (Reference::Player#hold). */
void rg_music_hold(int32_t held) { deliver_plain(REQUEST_HOLD, held != 0); }

void rg_music_follow_level(const int32_t *variable) { level_variable = variable; }

/* Song number +number+'s numbers, from its length on. */
static const int32_t *song_numbers(int32_t number) { return &rg_game_music[rg_game_music[SONG_STARTS + number]]; }

/* The part of song number +number+ written at +part+, as a walk of its notes from their start:
 * the first time through, or every time after. Hands back where the song's next part is written.
 * The square parts take the square voices in the order they are written (+squares_met+ counts
 * them); there is one wave voice and one noise voice; a recorded part takes no console voice,
 * and the mixer finds it one a note at a time. */
static const int32_t *read_part(int32_t number, const int32_t *part, int again, int32_t *squares_met, part_walk *walk) {
  /* +squares_met+ is the square parts met and then the FM parts met. */
  int32_t kind = part[0], first = part[4], after = part[5];
  const int32_t *first_notes = part + NUMBERS_PER_PART;
  const int32_t *after_notes = first_notes + (NUMBERS_PER_NOTE * first);
  int32_t voice = kind == PART_WAVE      ? RG_WAVE_VOICE
                  : kind == PART_NOISE    ? RG_NOISE_VOICE
                  : kind == PART_RECORDED ? 0
                  : kind == PART_FM       ? FM_FIRST_VOICE + part[3] + squares_met[1]++
                                          : ++squares_met[0];
  if (squares_met[0] > RG_SQUARE_VOICES) {
    rg_fault("song number %d has more parts on the square wave than the %d there are", (int)number, RG_SQUARE_VOICES);
  }
  *walk = (part_walk){again ? after_notes : first_notes, again ? after : first, 0, kind, voice, part[1], part[2], part[3],
                      again ? first_notes : after_notes, again ? first : after, part[6], part[7], again ? part[7] : 0,
                      part[8], part[9], part[10], (part[10] - part[9]) & 0xFFFF, (part[10] - part[9]) & 0xFFFF};
  return after_notes + (NUMBERS_PER_NOTE * after);
}

/* The instrument each FM voice last loaded, -1 for none (Reference::Player's @fm_patches). */
static int32_t fm_patches[FM_VOICES] = {-1, -1, -1, -1, -1, -1};
/* The voice a play has borrowed from the songs (IR::ChipSounds), 0 for none, and the instrument the song last loaded on
 * each FM voice, -1 for none, loaded again as a voice goes back (Reference::Player's @song_patches). */
static int32_t lent_voice;
static int32_t song_patches[FM_VOICES] = {-1, -1, -1, -1, -1, -1};

/* Every part of the playing song, walked from its start. */
static void start_walks(int again) {
  const int32_t *part = song + NUMBERS_PER_SONG;
  int32_t squares_met[2] = {0, 0};
  for (int32_t i = 0; i < part_count; i++) part = read_part(playing, part, again, squares_met, &parts[i]);
  for (int32_t i = 0; i < FM_VOICES; i++) fm_patches[i] = -1;
}

/* A note's written volume (0 to 15) at the music volume in force: multiplied and shifted back
 * down, so it never rounds up past what was written. */
static int32_t scaled_volume(int32_t volume) { return (volume * level) >> LEVEL_SHIFT; }

/* The wave voice's loudness, in quarters, for a volume of 0 to 15: the nearest of its five. */
static int32_t wave_quarters_at(int32_t volume) {
  if (volume < 0) volume = 0;
  if (volume >= VOLUMES) volume = VOLUMES - 1;
  return rg_game_sound_rules[WAVE_QUARTERS + volume];
}

/* The log's line for a note held at +volume+ at the music volume in force: a console voice by its
 * number, a recorded part by its lane on the mixer. */
static void log_held_loudness(const held_note *note) {
  if (note->voice == 0) {
    rg_sound_log("mixer_loudness %d %d", (int)note->lane, (int)scaled_volume(note->volume));
  } else {
    rg_sound_log("loudness %d %d", (int)note->voice, (int)scaled_volume(note->volume));
  }
}

/* A voice now holds +note+ for its part. */
static void hold_note(held_note note) {
  int32_t at = 0;
  while (at < holding_count && (holding[at].voice != note.voice || (note.voice == 0 && holding[at].lane != note.lane))) at++;
  if (at == holding_count) holding_count++;
  holding[at] = note;
  log_held_loudness(&note);
}

/* The song's note held on +voice+, if it has one, is gone: a sound effect has written the voice,
 * or the part's new note fades by itself, so a change of music volume leaves it alone. */
static void drop_held_note(int32_t voice) {
  int32_t kept = 0;
  for (int32_t i = 0; i < holding_count; i++) {
    if (holding[i].voice != voice) holding[kept++] = holding[i];
  }
  holding_count = kept;
}

/* The music volume has moved: every voice holding a note takes it. A square voice takes a volume
 * only as a note starts, so the part's note is sounded again at the new one; the wave voice and a
 * mixer voice take one while they play, so their notes carry on — a recorded part's only while
 * the mixer is still sounding it, since its recording may have run out or its note be falling
 * away after a rest. */
static void square_restrike(const held_note *note, int32_t volume);

static void follow_level(int32_t now) {
  if (now == level) return;
  level = now;
  for (int32_t i = 0; i < holding_count; i++) {
    const held_note *note = &holding[i];
    if (note->volume <= 0) continue;
    if (note->voice == 0 && !mixer_rescale_note(note->lane, scaled_volume(note->volume))) continue;
    if (note->voice != 0 && note->voice == lent_voice) continue;
    log_held_loudness(note);
    if (note->voice == 0 || note->voice >= FM_FIRST_VOICE) continue;
    if (note->voice == RG_WAVE_VOICE) {
      wave_set_loudness(wave_quarters_at(scaled_volume(note->volume)));
    } else {
      square_restrike(note, scaled_volume(note->volume));
    }
  }
}

/* --- a pitch that wobbles --- */

/* A note a voice wobbles, by the voice it is on (Audio::Vibrato says what a wobble is, and
 * IR::Tunes::Wobble how it steps): its vibrato's bits (no depth holds still), the frames still to
 * wait, the frames the swing it is in has left, whether that swing is the one above, the steps it
 * moves the pitch by now, and the ticks a wave of the note's own pitch lasts. */
typedef struct {
  int32_t vibrato, wait, left, rising, steps, ticks;
} wobble;

static wobble wobbles[FM_FIRST_VOICE + FM_VOICES];

/* The voices that can wobble, in the order the log steps them: the squares, the wave, the FM voices. */
static bool can_wobble(int32_t voice) { return voice != RG_NOISE_VOICE; }

static int32_t note_vibrato(const int32_t *note) {
  return note[4] & HAS_VIBRATO ? (note[4] >> VIBRATO_AT) & VIBRATO_BITS : 0;
}

/* +voice+ has just been given +note+: it wobbles that, or — a rest, or a note that sets none —
 * holds still, its swing left where it was. A vibrato that carries takes that swing up; any other
 * starts it over. The hiss has no pitch to wobble. */
static void wobble_start(int32_t voice, const int32_t *note) {
  if (!can_wobble(voice)) return;
  int32_t vibrato = note[1] == 0 ? 0 : note_vibrato(note);
  wobble *was = &wobbles[voice];
  if ((vibrato & VIBRATO_FOUR_BITS) == 0) {
    was->vibrato = 0;
    was->steps = 0;
    return;
  }
  int32_t carries = note[5] & CARRIES_VIBRATO;
  *was = (wobble){vibrato, vibrato >> VIBRATO_AFTER_AT, carries ? was->left : 0, carries ? was->rising : 0, 0, note[3]};
}

/* A song's swelling note held under the music volume, by the voice it is on
 * (IR::Tunes::Swell says how it is counted): whether the voice has one, its step, how loud the voice
 * has it now, the 256ths of a 64th counted toward its next step, whether it is still swelling, and
 * the note's wave and shape, to strike it again with: a drum hit's hiss, on the noise voice. */
typedef struct {
  int32_t active, step, volume, counted, swelling, wave_ticks, eighths_high;
} swell_walk;

static swell_walk swells[RG_NOISE_VOICE + 1];

static void swell_stop(int32_t voice) { swells[voice].active = 0; }

/* The note +swell+ holds, struck again on +voice+. */
static void swell_strike(int32_t voice, const swell_walk *swell, int32_t volume, int32_t fade) {
  if (voice == RG_NOISE_VOICE) noise_start(swell->wave_ticks, swell->eighths_high, volume, fade);
  else square_start(voice, swell->wave_ticks, swell->eighths_high, volume, fade, 0);
}

/* Every swelling note held under the music volume, at the end of the player's frame before the
 * wobbles and the shapes, which put a note struck again back at its frame's pitch and shape, the
 * voices in order (Reference::Player#step_swells): struck again at the loudest the
 * music volume lets a note be, holding, or where it was held, swelling on, and logged as it is;
 * then counted on a frame. */
static void step_swells(void) {
  int32_t ceiling = (LOUDEST * level) >> LEVEL_SHIFT;
  for (int32_t voice = 1; voice <= RG_NOISE_VOICE; voice++) {
    swell_walk *swell = &swells[voice];
    if (!swell->active) continue;
    if (swell->swelling ? swell->volume >= ceiling && ceiling < LOUDEST : swell->volume > ceiling) {
      swell->volume = ceiling;
      swell->counted = 0;
      swell->swelling = 0;
      rg_sound_log("loudness %d %d", (int)voice, (int)ceiling);
      swell_strike(voice, swell, ceiling, 0);
    } else if (!swell->swelling && swell->volume < ceiling) {
      swell->counted = 0;
      swell->swelling = 1;
      rg_sound_log("loudness %d %d %d", (int)voice, (int)swell->volume, (int)(FADE_UP | swell->step));
      swell_strike(voice, swell, swell->volume, FADE_UP | swell->step);
    }
    if (!swell->swelling || swell->volume >= LOUDEST) continue;
    swell->counted += COUNTED_A_FRAME;
    while (swell->counted >= swell->step * 256 && swell->volume < LOUDEST) {
      swell->counted -= swell->step * 256;
      swell->volume++;
    }
  }
}

/* +voice+ has just been struck with a song's note at +volume+ under the music volume: counted from
 * here when it swells by itself. */
static void swell_start(int32_t voice, const int32_t *note, int32_t eighths_high, int32_t volume, int32_t fade) {
  if (note[1] == 0 || !(fade & FADE_UP) || (fade & FADE_STEP_BITS) == 0) return;
  swells[voice] = (swell_walk){1, fade & FADE_STEP_BITS, volume, 0, 1, note[3], eighths_high};
}

/* A square note's shapes, by the voice it is on (Audio::Duty says what they are, and
 * Reference::Player#step_shapes how they step): the shapes' bits, the frame of the note it is on,
 * and whether they change at all — a note of one shape is never stepped. */
typedef struct {
  int32_t bits, frame, steps;
} shape_walk;

static shape_walk shapes[RG_SQUARE_VOICES + 1];

/* How many eighths of the wave are high, by the register's two bits for a shape (Audio::Sound::
 * SQUARE_HIGH_EIGHTHS). */
static const int32_t eighths_of_shape[] = {1, 2, 4, 6};

/* The register's two bits for the shape on frame +frame+ of a note. */
static int32_t shape_at(int32_t bits, int32_t frame) { return (bits >> (2 * (frame % 4))) & 3; }

/* How many eighths of a square note's wave are high as it starts: its first shape, when it or its
 * part set its shapes, or else its part's one. */
static int32_t note_eighths(const part_walk *part, const int32_t *note) {
  return note[5] & HAS_DUTY ? eighths_of_shape[shape_at(note[5], 0)] : part->tone;
}

/* +voice+ has just been given +note+: a square voice steps its shapes from here, or — a rest, or a
 * note of one shape — steps nothing. */
static void shape_start(int32_t voice, const int32_t *note) {
  swell_stop(voice);
  if (voice > RG_SQUARE_VOICES) return;
  int32_t bits = note[1] != 0 && (note[5] & HAS_DUTY) ? note[5] & DUTY_BITS : 0;
  int32_t steps = 0;
  for (int32_t frame = 1; frame < 4; frame++) steps |= shape_at(bits, frame) != shape_at(bits, 0);
  shapes[voice] = (shape_walk){bits, 0, steps};
}

static void shape_stop(int32_t voice) {
  if (voice <= RG_SQUARE_VOICES) shapes[voice].steps = 0;
  swell_stop(voice);
}

/* Every square note that steps its shapes given the shape of the frame it is on, at the end of the
 * player's frame after the wobbles, the voices in order (Reference::Player#step_shapes), and logged
 * as it changes. A held note sounded again at a new music volume is struck in its frame's shape
 * already (square_restrike). */
static bool held_still(int32_t voice);

static void step_shapes(void) {
  for (int32_t voice = 1; voice <= RG_SQUARE_VOICES; voice++) {
    shape_walk *walk = &shapes[voice];
    if (!walk->steps || held_still(voice)) continue;
    int32_t now = shape_at(walk->bits, walk->frame);
    if (walk->frame > 0 && now != shape_at(walk->bits, walk->frame - 1)) rg_sound_log("duty %d %d", (int)voice, (int)now);
    squares[voice - 1].eighths_high = eighths_of_shape[now];
    walk->frame++;
  }
}

static void wobble_stop(int32_t voice) {
  if (can_wobble(voice)) wobbles[voice].vibrato = 0;
}

/* Every wobbling voice moved on, once at the end of the player's frame, the voices in order
 * (Reference::Player#step_wobbles), and logged as each moves its pitch. Once its wait is over a
 * voice is put at its note's pitch moved by its steps every frame. A held note sounded again at a
 * new music volume is struck where its wobble has it (square_restrike). A square voice takes the
 * pitch up at the start of its next eighth of a wave, as the chip does; the pitch number never
 * goes past the voice's ends. */
static void step_wobbles(void) {
  for (int32_t voice = 1; voice < FM_FIRST_VOICE + FM_VOICES; voice++) {
    if (!can_wobble(voice)) continue;
    wobble *moving = &wobbles[voice];
    int32_t depth = moving->vibrato & VIBRATO_FOUR_BITS;
    if (depth == 0 || held_still(voice)) continue;
    if (moving->wait > 0) {
      moving->wait--;
      continue;
    }
    if (moving->left == 0) {
      moving->rising = !moving->rising;
      moving->left = ((moving->vibrato >> VIBRATO_SPEED_AT) & VIBRATO_FOUR_BITS) + 1; /* kept less one */
      int32_t steps = moving->rising ? (depth + 1) / 2 : -(depth / 2);
      if (steps != moving->steps) rg_sound_log("wobble %d %d", (int)voice, (int)steps);
      moving->steps = steps;
    }
    moving->left--;
    if (voice >= FM_FIRST_VOICE) continue; /* the chip's pitch is the cartridge's; only the log says it */
    int32_t count = PITCH_COUNT_TOP - moving->ticks + moving->steps;
    if (count < 0) count = 0;
    if (count > PITCH_COUNT_TOP - 1) count = PITCH_COUNT_TOP - 1;
    if (voice == RG_WAVE_VOICE) {
      if (wave.wave_ticks != 0) wave.wave_ticks = PITCH_COUNT_TOP - count;
    } else if (squares[voice - 1].wave_ticks != 0) {
      squares[voice - 1].slid_ticks = PITCH_COUNT_TOP - count;
    }
  }
}

/* A held square note struck again at a new music volume, at the duty and the pitch its shapes and
 * wobble have it at: on a wake with no frame of them due, nothing else puts them back. */
static void square_restrike(const held_note *note, int32_t volume) {
  square_voice *square = &squares[note->voice - 1];
  square_voice was = *square;
  square_start(note->voice, note->wave_ticks, note->eighths_high, volume, note->fade, 0);
  if (shapes[note->voice].steps) square->eighths_high = was.eighths_high;
  if ((wobbles[note->voice].vibrato & VIBRATO_FOUR_BITS) && was.wave_ticks != 0) {
    square->wave_ticks = was.wave_ticks;
    square->slid_ticks = was.slid_ticks;
  }
}

/* A console voice goes quiet, the way a rest on it does: a square voice and the noise voice with
 * nothing to play, the wave voice at no loudness. */
static void silence_voice(int32_t voice) {
  wobble_stop(voice);
  shape_stop(voice);
  switch (voice) {
  case RG_WAVE_VOICE: wave_set_loudness(0); break;
  case RG_NOISE_VOICE: noise_start(0, hiss.bits, 0, 0); break;
  default: square_start(voice, 0, 0, 0, 0, 0); break;
  }
}

/* A part rests: its console voice goes quiet. A recorded part's rest is the mixer's. */
static void rest_on(const part_walk *part) {
  if (part->kind == PART_FM) wobble_stop(part->voice);
  else if (part->kind != PART_RECORDED) silence_voice(part->voice);
}

/* --- who holds a console voice --- */

/* A console voice a song and the sound effects share is held by whoever last wrote a note there
 * that sounds, by their rank (IR::Tunes.song_rank and effect_rank): a note takes the voice when
 * nobody holding it outranks it, and a rest or a note at volume 0 lets it go. Nobody is rank 0. The
 * voices are kept in the order each was first written, which is the order an effect's end lets
 * them go in (Reference::Player#finish_effect). */
#define ORDER_MASK (rg_game_sound_rules[WAVE_QUARTERS + VOLUMES])
static int32_t holders[RG_NOISE_VOICE + 1];

/* Is the note on +voice+ the held tune's? A sound effect on a voice keeps moving. An FM voice is never a sound effect's. */
static bool held_still(int32_t voice) { return music_held && (voice >= FM_FIRST_VOICE || (holders[voice] & ORDER_MASK) == 0); }
static int32_t holder_order[RG_NOISE_VOICE];
static int32_t holder_count;

static int32_t claim_voice(int32_t voice, int32_t rank, int32_t sounds) {
  if (holders[voice] > rank) return 0;

  int32_t known = 0;
  for (int32_t i = 0; i < holder_count; i++) known |= holder_order[i] == voice;
  if (!known) holder_order[holder_count++] = voice;
  holders[voice] = sounds ? rank : 0;
  return 1;
}

/* Does a note on a console voice make a sound (IR::Tunes.note_sounds?)? Not a rest, and not at
 * volume 0 unless +fade+ (note_fade's bits) swells it up from there a step at a time on a square
 * or the noise voice — nor, on the wave voice, at a volume whose nearest of that voice's five is
 * none. */
static int32_t note_sounds(int32_t kind, int32_t pitch, int32_t volume, int32_t fade) {
  if (pitch == 0) return 0;
  if ((fade & FADE_UP) && (fade & FADE_STEP_BITS) && (kind == PART_SQUARE || kind == PART_NOISE)) return 1;
  if (volume <= 0) return 0;
  return kind != PART_WAVE || wave_quarters_at(volume) != 0;
}

/* A note in its own waveform, in a game whose sound effects play the wave voice. The tune and an
 * effect can each want theirs in the voice, which holds one, so a note there — not a rest — puts
 * its own in first when another is there, switching the voice on, as the console's player does.
 * Nothing is put in as a tune starts, since an effect may hold the voice then; and the game's own
 * `wave` and `stop_wave` leave no player's waveform there, so the next note puts its own back.
 * A game whose effects never play the wave voice keeps the plain rule instead: a tune puts its
 * waveform in as it starts, and its notes play whatever is there. */
static void wave_put_in(int32_t which) {
  if (which == loaded_waveform) return;
  wave_load(which);
}

/* Every voice the playing tune uses goes quiet — its own voices and no others, so a one-part tune
 * ending does not cut off a beep on the second voice, nor a note of a sound effect holding one —
 * and none of them holds a note any more. Its notes on the mixer end, a shaped one falling away. */
static void silence_song(void) {
  rg_sound_log("stop_music");
  for (int32_t i = 0; i < part_count; i++) {
    if (parts[i].kind == PART_RECORDED || (parts[i].kind != PART_FM && (holders[parts[i].voice] & ORDER_MASK) != 0)) continue;
    rest_on(&parts[i]);
  }
  for (int32_t voice = 1; voice <= RG_NOISE_VOICE; voice++) {
    if ((holders[voice] & ORDER_MASK) == 0) holders[voice] = 0;
  }
  holding_count = 0;
  for (int32_t i = 0; i < FM_VOICES; i++) song_patches[i] = -1;
  mixer_release_all_notes();
}

/* The tune the game asked for has changed, or it asked to stop: silence what was playing and start
 * the new one from its first frame — with its waveform in the wave voice if it has a part there,
 * unless the game's sound effects play that voice too, when each note puts its own in instead
 * (see wave_put_in).
 *
 * A tune that played once and ended is looked at first (IR::Tunes.plays_once? has the rule every
 * backend keeps). While the game still names it and has not asked to stop, nothing plays: its parts
 * go quiet on the frame after its last, and it stays that way. Anything else the game asks for —
 * another tune, no tune, or a stop and the same tune named again — forgets the end, and is then
 * caught up with as usual, which for the same tune is from its first note.
 *
 * True when it changed what is playing. */
static bool switch_to_wanted_song(void) {
  if (ended >= 0) {
    if (wanted == ended && stops == stops_seen) {
      if (playing >= 0) silence_song();
      playing = -1;
      return false;
    }
    ended = -1;
  }
  if (wanted == playing && stops == stops_seen) return false;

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
  song_end = song[0];
  loop_fraction = song[7];
  loop_phase = (song[7] - song[6]) & 0xFFFF;
  loop_started = loop_phase;
  part_count = song[4];
  if (part_count > PARTS_MOST) {
    rg_fault("song number %d has %d parts, and the most is %d", (int)playing, (int)part_count, PARTS_MOST);
  }
  start_walks(0);
  if (NOTES_PUT_IN_WAVEFORMS) return true; /* each note puts its own waveform in (see wave_put_in) */
  for (int32_t i = 0; i < part_count; i++) {
    if (parts[i].kind != PART_WAVE) continue;
    wave_load(parts[i].tone);
    break;
  }
  return true;
}

/* A note of a part that plays a recording, due on this frame (Reference::Player#play_song_frame's
 * recorded branch). Its loudness on the mixer, out of 512, is written in the note itself (see
 * IR::Tunes.mix_loudness), since a recorded note's volume can hold a fraction. A note that makes
 * no sound — a rest, or one at loudness 0 — lets the part's voice go and is heard; one that does
 * is heard only if the mixer found it a voice, and a note that was not heard is not logged at
 * all: the part carries on in time, silent there. Its loudness follows the music volume when the
 * game keeps one. */
static void play_recorded_note(const part_walk *part, const int32_t *note) {
  int32_t pitch = note[1], loudness = note[2], sound = note[3];
  if (pitch == 0 || loudness <= 0) {
    mixer_release_note(-1, part->tone);
  } else {
    const int32_t *numbers = &rg_game_note_sounds[1 + (sound * NUMBERS_PER_NOTE_SOUND)];
    int32_t heard_loudness = song_level >= 0 ? scaled_volume(loudness) : loudness;
    int32_t heard = note[5] & GLIDES ? mixer_glide_note(-1, part->tone, numbers, note[5] & GLIDE_KEEPS_LOUDNESS ? -1 : heard_loudness)
                                     : mixer_start_note(-1, part->tone, song[3], numbers, heard_loudness, 0);
    if (!heard) return;
  }
  rg_sound_log("note %d %d", (int)playing, (int)pitch);
  if (song_level >= 0) hold_note((held_note){0, part->tone, pitch == 0 ? 0 : loudness, 0, 0, 0});
}

/* How a note on a square or the noise voice fades or swells (IR::Tunes.said_fade), as the voice's
 * four bits of it: what the note or its part set, or else the voice's own way — a drum hit rings
 * out as its part sets, and a square note holds. */
static int32_t note_fade(const part_walk *part, const int32_t *note) {
  if (note[4] & HAS_FADE) return note[4] & (FADE_UP | FADE_STEP_BITS);
  return part->kind == PART_NOISE ? part->fade : 0;
}

/* How a note on the first square voice slides its pitch (IR::Tunes.said_slide), as the voice's seven
 * bits of it, or 0 to hold it. Only the song's first square part can set one. */
static int32_t note_slide(const int32_t *note) { return (note[4] >> SLIDE_AT) & SLIDE_BITS; }

/* A drum hit's noise bits (IR::Tunes.said_metallic): its own where it said whether it rattles, else
 * its part's. */
static int32_t note_noise_bits(const part_walk *part, const int32_t *note) {
  return note[5] & HAS_NOISE_BITS ? (note[5] >> NOISE_BITS_AT) & NOISE_BITS : part->tone;
}

/* A wave note's waveform (IR::Tunes.said_wave): its own where it named one, else its part's. */
static int32_t note_waveform(const part_walk *part, const int32_t *note) {
  return note[5] & HAS_WAVE ? (int32_t)((uint32_t)note[5] >> WAVE_AT) : part->tone;
}

/* The log's line for a note on the wave or noise voice, +what+ (part_wave or part_noise): with the
 * waveform or the noise bits after it where the note named its own (Computer::SoundLog#entry_from). */
static void log_wave_or_noise(const char *what, int32_t who, const part_walk *part, int32_t pitch, const int32_t *note) {
  int32_t own = part->kind == PART_WAVE ? note[5] & HAS_WAVE : note[5] & HAS_NOISE_BITS;
  if (!own) {
    rg_sound_log("%s %d %d %d", what, (int)who, (int)part->number, (int)pitch);
  } else {
    int32_t named = part->kind == PART_WAVE ? note_waveform(part, note) : note_noise_bits(part, note);
    rg_sound_log("%s %d %d %d %d", what, (int)who, (int)part->number, (int)pitch, (int)named);
  }
}

/* The speaker a note plays from (IR::Tunes.note_side): PAN_LEFT, PAN_RIGHT, or nought for both. */
static int32_t note_pan(const int32_t *note) { return (int32_t)(((uint32_t)note[4] >> PAN_AT) & PAN_BITS); }

/* The log's line for a note setting its voice (IR::Tunes.voice_entry): with the note's fade after it
 * when it set one, its slide, its wobble, its speaker and its shapes after that when it set
 * them — with -1, for none, before one set after it. */
static int note_falls(const int32_t *note) { return (note[5] & HAS_FALL) != 0; }

/* The four numbers of a note's fall, from its row of rg_game_note_sounds: the steps, the 256ths of a frame to
 * its first drop and between drops, and one more than the attenuation it starts at (nought for none). */
static const int32_t *note_fall(const int32_t *note) {
  return &rg_game_note_sounds[1 + ((((uint32_t)note[5] >> FALL_AT) & FALL_ROW_BITS) * NUMBERS_PER_NOTE_SOUND)];
}

/* How many 256ths of a frame later a note's first drop falls on this time round of a song that keeps the fraction of a
 * frame its loop has, than on the first (IR::Tunes.fall_shift). */
static int32_t fall_shift(const int32_t *note) {
  int32_t place = (int32_t)(((uint32_t)note[0] >> 16) << 8);
  return ((((loop_phase + place) & 0xFFFF) - ((loop_started + place) & 0xFFFF)) + 128) >> 8;
}

static void log_voice_set(int32_t voice, int32_t who, int32_t pitch, int32_t volume, const int32_t *note, int32_t shift) {
  int32_t after[9] = {note[4] & HAS_FADE ? note[4] & (FADE_UP | FADE_STEP_BITS) : -1,
                     note[4] & HAS_SLIDE ? note_slide(note) : -1,
                     note[4] & HAS_VIBRATO ? note_vibrato(note) | (note[5] & CARRIES_VIBRATO ? VIBRATO_CARRIES_LOGGED : 0) : -1,
                     note_pan(note) ? note_pan(note) : -1,
                     note[5] & HAS_DUTY ? note[5] & DUTY_BITS : -1};
  int32_t count = 5;
  if (note_falls(note)) {
    for (int32_t i = 0; i < 3; i++) after[5 + i] = note_fall(note)[i];
    after[6] += shift;
    after[8] = note_fall(note)[3] - 1;
    count = 9;
  }
  while (count > 0 && after[count - 1] < 0) count--;
  char line[128];
  int at = snprintf(line, sizeof line, "voice %d %d %d %d", (int)voice, (int)who, (int)pitch, (int)volume);
  for (int32_t i = 0; i < count && at < (int)sizeof line; i++) {
    at += snprintf(line + at, sizeof line - (size_t)at, " %d", (int)after[i]);
  }
  rg_sound_log("%s", line);
}

/* A note of a part on an FM voice. No voice is claimed, since no sound effect takes an FM voice. The chip is the
 * cartridge's: here the note is only what the interpreter logs of it (Reference::Player#play_song_frame), an
 * [:instrument ...] before its voice entry when the voice does not hold the note's instrument, and its loudness
 * under the music volume. The note's instrument is its fourth number, a rest's nought. */
/* Whether instrument numbers `held` and `named` are the one instrument: the same number, or two patches of the start file
 * whose bytes are the same, as the interpreter counts them. */
static int fm_same_patch(int32_t held, int32_t named) {
  if (held == named) return 1;
  if (held < FM_FILE_PATCH || named < FM_FILE_PATCH) return 0;
  return memcmp(rg_start_file_bytes() + (held - FM_FILE_PATCH), rg_start_file_bytes() + (named - FM_FILE_PATCH), FM_PATCH_BYTES) == 0;
}

/* The instrument the voice of +part+ held, which it holds now that the note loads +instrument+: kept too for the
 * voice to have loaded again if a play borrows it. */
static int32_t song_patches_set(const part_walk *part, int32_t instrument) {
  int32_t at = part->voice - FM_FIRST_VOICE, held = fm_patches[at];
  fm_patches[at] = song_patches[at] = instrument;
  return held;
}

static void play_fm_note(const part_walk *part, const int32_t *note) {
  int32_t pitch = note[1], volume = note[2], instrument = note[3];
  int32_t written = pitch == 0 ? 0 : volume;
  rg_sound_log("note %d %d", (int)playing, (int)pitch);
  if (note_sounds(part->kind, pitch, volume, 0) && !fm_same_patch(song_patches_set(part, instrument), instrument)) {
    rg_sound_log("instrument %d %d", (int)part->voice, (int)instrument);
  }
  log_voice_set(part->voice, playing, pitch, volume, note, fall_shift(note));
  wobble_start(part->voice, note);
  if (!level_variable) return;
  if (note_slide(note) != 0) {
    drop_held_note(part->voice);
    rg_sound_log("loudness %d %d", (int)part->voice, (int)scaled_volume(written));
  } else {
    hold_note((held_note){part->voice, 0, written, 0, 0, 0});
  }
}

/* One note of a part, due on this frame: said in the log the way the interpreter's player says
 * it, and started on the part's voice — when the song may have the voice: a sound effect ranked
 * above it holding the voice keeps it, and the note is not played (the part carries on in time,
 * silent there). */
static void play_note(part_walk *part, const int32_t *note) {
  if (part->kind == PART_RECORDED) {
    play_recorded_note(part, note);
    return;
  }

  int32_t pitch = note[1], volume = note[2], ticks = note[3];
  /* A voice a play has borrowed: the part carries on in time, silent, and what it would load is kept. */
  if (lent_voice != 0 && part->voice == lent_voice) {
    if (part->kind == PART_FM && note_sounds(part->kind, pitch, volume, 0)) song_patches_set(part, ticks);
    return;
  }
  if (EFFECTS_TAKE_VOICES && (voices_taken & (1 << part->voice))) return;
  if (part->kind == PART_FM) {
    play_fm_note(part, note);
    return;
  }
  if (!claim_voice(part->voice, song[3], note_sounds(part->kind, pitch, volume, note_fade(part, note)))) return;

  int32_t written = pitch == 0 ? 0 : volume;
  int32_t sounded = song_level >= 0 ? scaled_volume(written) : written;
  int32_t fade = note_fade(part, note);
  rg_sound_log("note %d %d", (int)playing, (int)pitch);
  log_voice_set(part->voice, playing, pitch, volume, note, fall_shift(note));
  wobble_start(part->voice, note);
  shape_start(part->voice, note);
  sides[part->voice] = note_pan(note);
  switch (part->kind) {
  case PART_WAVE:
    if (song_level >= 0) hold_note((held_note){part->voice, 0, written, 0, 0, 0});
    if (pitch == 0) {
      rg_sound_log("stop_wave");
      rest_on(part);
    } else {
      log_wave_or_noise("part_wave", playing, part, pitch, note);
      if (NOTES_PUT_IN_WAVEFORMS) wave_put_in(note_waveform(part, note));
      wave_start(ticks, wave_quarters_at(sounded));
      voice_struck(RG_WAVE_VOICE);
    }
    break;
  case PART_NOISE:
    if (song_level >= 0) rg_sound_log("loudness %d %d", (int)part->voice, (int)sounded);
    if (pitch == 0) {
      rg_sound_log("noise_rest");
      rest_on(part);
    } else {
      log_wave_or_noise("part_noise", playing, part, pitch, note);
      noise_start(ticks, note_noise_bits(part, note), sounded, fade);
      voice_struck(RG_NOISE_VOICE);
      if (song_level >= 0) swell_start(part->voice, note, note_noise_bits(part, note), sounded, fade);
    }
    break;
  default:
    /* A note that fades, swells or slides by itself is left to it, as a drum hit is: striking it
     * again at a new music volume would start its counting over (IR::Tunes.changes_by_itself?). */
    if (song_level >= 0 && ((fade & FADE_STEP_BITS) != 0 || note_slide(note) != 0 || (note_falls(note) && note_fall(note)[0] > 0))) {
      drop_held_note(part->voice);
      rg_sound_log("loudness %d %d", (int)part->voice, (int)sounded);
    } else if (song_level >= 0) {
      hold_note((held_note){part->voice, 0, written, ticks, note_eighths(part, note), fade});
    }
    square_start(part->voice, ticks, note_eighths(part, note), sounded, fade, note_slide(note));
    if (pitch != 0) voice_struck(part->voice);
    /* ...and one that slides is not held under the music volume either, for the same reason. */
    if (song_level >= 0 && note_slide(note) == 0) swell_start(part->voice, note, note_eighths(part, note), sounded, fade);
    break;
  }
}

/* --- sound effects --- */

/* Every sound effect's state, by its number. An effect is a song played once over the tune,
 * walking its parts as a song does, from its first note each time it is asked for. */
static uint8_t effect_asked[EFFECTS_MOST];     /* asked for since the last wake */
static uint8_t effect_asked_now[EFFECTS_MOST]; /* ...as this wake found it, starting here */
static uint8_t effect_waiting[EFFECTS_MOST];   /* picked up, and waiting for a tick to start on (HABIT_STARTS_ON_TICK) */
static uint8_t effect_stopping[EFFECTS_MOST];  /* cut off by another of its group, on this wake */
static uint8_t effect_running[EFFECTS_MOST];
static int32_t effect_frame[EFFECTS_MOST];
static int32_t effect_cursors[EFFECTS_MOST][PARTS_MOST];

static const int32_t *effect_row(int32_t effect) { return &rg_game_effects[EFFECT_ROWS + (effect * NUMBERS_PER_EFFECT)]; }

/* Is this effect its group's one now: asked for — even when it is stopping first, to start again
 * — waiting for a tick to start on, or sounding and not stopping? */
static int32_t effect_pending(int32_t effect) {
  return effect_asked[effect] || effect_waiting[effect] || (effect_running[effect] && !effect_stopping[effect]);
}

static void refuse_too_many_effects(void) {
  if (EFFECT_COUNT > EFFECTS_MOST) rg_fault("the game has %d sound effects, and the most is %d", (int)EFFECT_COUNT, EFFECTS_MOST);
}

/* START effect number +effect+ at the next wake, from its first note, whether or not it is
 * sounding already (Reference::Player#request_effect). If another of its group is sounding,
 * waiting or already asked for — the first of them, in the order they were declared — one of lower
 * priority is not played, and one of at least that priority stops that one on the next wake and
 * starts in its place. */
static void request_effect(int32_t effect) {
  refuse_too_many_effects();
  const int32_t *row = effect_row(effect);
  if (row[EFFECT_GROUP] >= 0) {
    for (int32_t other = 0; other < EFFECT_COUNT; other++) {
      const int32_t *other_row = effect_row(other);
      if (other_row[EFFECT_GROUP] != row[EFFECT_GROUP] || !effect_pending(other)) continue;
      if (row[EFFECT_PRIORITY] < other_row[EFFECT_PRIORITY]) return;
      effect_asked[other] = 0;
      effect_waiting[other] = 0;
      effect_stopping[other] = 1;
      break;
    }
  }
  effect_asked[effect] = 1;
}

void rg_effect_request_one_of(const int32_t *effects, int32_t count, int32_t which) {
  deliver_plain(REQUEST_EFFECT, which >= 0 && which < count ? effects[which] : -1);
}

/* ...sent at a screen row (`sent_after_rows:`), +at+ units past the pass's first blank: the first wake
 * at or after it picks it up. */
void rg_effect_row_request_one_of(const int32_t *effects, int32_t count, int32_t which, int32_t at) {
  deliver(REQUEST_EFFECT, which >= 0 && which < count ? effects[which] : -1, at, RANK_ROW);
}

/* An effect over (Reference::Player#finish_effect): every console voice it still holds goes quiet
 * and is free, in the order each was first written, and its notes on the mixer end, a shaped one
 * falling away as it would at a rest. */
static void finish_effect(int32_t effect) {
  const int32_t *row = effect_row(effect);
  int32_t number = row[EFFECT_SONG], rank = row[EFFECT_RANK];
  effect_running[effect] = 0;
  for (int32_t i = 0; i < holder_count; i++) {
    int32_t voice = holder_order[i];
    if (holders[voice] != rank) continue;
    holders[voice] = 0;
    rg_sound_log("note %d 0", (int)number);
    rg_sound_log("voice %d %d 0 0", (int)voice, (int)number);
    if (voice == RG_NOISE_VOICE) rg_sound_log("noise_rest");
    if (voice == RG_WAVE_VOICE) rg_sound_log("stop_wave");
    silence_voice(voice);
  }

  const int32_t *numbers = song_numbers(row[EFFECT_NOTES]);
  const int32_t *part = numbers + NUMBERS_PER_SONG;
  int32_t squares_met[2] = {0, 0};
  for (int32_t i = 0; i < numbers[4]; i++) {
    part_walk walk;
    part = read_part(number, part, 0, squares_met, &walk);
    if (walk.kind == PART_RECORDED && mixer_release_note(effect, walk.tone)) rg_sound_log("note %d 0", (int)number);
  }
}

/* One note of an effect's part, due on this frame. A recorded note sounds on a voice of the mixer
 * at its own volume (an effect is not the music), and is logged only if it was heard. A note on a
 * console voice is played if the effect's rank lets it take the voice, at its written volume. */
static void play_effect_note(int32_t effect, const part_walk *part, const int32_t *note) {
  const int32_t *row = effect_row(effect);
  int32_t number = row[EFFECT_SONG], rank = row[EFFECT_RANK];
  int32_t pitch = note[1], volume = note[2];
  int32_t sounds = note_sounds(part->kind, pitch, volume, note_fade(part, note));

  if (part->kind == PART_RECORDED) {
    int32_t sound = note[3];    /* its row of rg_game_note_sounds */
    int32_t loudness = note[2]; /* a recorded note's volume is written as its loudness, out of 512 */
    const int32_t *numbers = &rg_game_note_sounds[1 + (sound * NUMBERS_PER_NOTE_SOUND)];
    int32_t heard = !sounds            ? mixer_release_note(effect, part->tone)
                    : note[5] & GLIDES ? mixer_glide_note(effect, part->tone, numbers, note[5] & GLIDE_KEEPS_LOUDNESS ? -1 : loudness)
                                       : mixer_start_note(effect, part->tone, rank, numbers, loudness, EFFECTS_CUT_NOTES);
    if (heard) rg_sound_log("note %d %d", (int)number, (int)pitch);
    return;
  }
  int32_t holds = sounds || row[EFFECT_KEEPS_VOICES];
  if (!claim_voice(part->voice, rank, holds)) return;
  if (holds) voices_taken |= 1 << part->voice;

  int32_t ticks = note[3], fade = note_fade(part, note);
  drop_held_note(part->voice);
  rg_sound_log("note %d %d", (int)number, (int)pitch);
  log_voice_set(part->voice, number, pitch, volume, note, 0);
  wobble_start(part->voice, note);
  shape_start(part->voice, note);
  sides[part->voice] = note_pan(note);
  switch (part->kind) {
  case PART_WAVE:
    if (pitch == 0) {
      rg_sound_log("stop_wave");
      silence_voice(part->voice);
    } else {
      log_wave_or_noise("part_wave", number, part, pitch, note);
      wave_put_in(note_waveform(part, note));
      wave_start(ticks, wave_quarters_at(volume));
      voice_struck(RG_WAVE_VOICE);
    }
    break;
  case PART_NOISE:
    if (pitch == 0) {
      rg_sound_log("noise_rest");
      silence_voice(part->voice);
    } else {
      log_wave_or_noise("part_noise", number, part, pitch, note);
      noise_start(ticks, note_noise_bits(part, note), volume, fade);
      voice_struck(RG_NOISE_VOICE);
    }
    break;
  default:
    square_start(part->voice, ticks, note_eighths(part, note), pitch == 0 ? 0 : volume, fade, note_slide(note));
    if (pitch != 0) voice_struck(part->voice);
    break;
  }
}

/* One sound effect's frame (Reference::Player#play_effect_frame). Cut off by another of its group,
 * it stops first. Asked for, it starts from its first note; past its last frame it lets go of
 * what it still holds; and sounding, it plays whatever notes are due. */
static void play_effect_frame(int32_t effect) {
  int32_t number = effect_row(effect)[EFFECT_SONG];
  const int32_t *numbers = song_numbers(effect_row(effect)[EFFECT_NOTES]);
  if (effect_stopping[effect]) {
    effect_stopping[effect] = 0;
    finish_effect(effect);
  }
  if (effect_asked_now[effect]) {
    effect_running[effect] = 1;
    effect_frame[effect] = 0;
    for (int32_t i = 0; i < PARTS_MOST; i++) effect_cursors[effect][i] = 0;
    rg_sound_log("sound_effect %d", (int)effect);
  } else if (effect_running[effect] && effect_frame[effect] >= numbers[0]) {
    finish_effect(effect);
  }
  if (!effect_running[effect]) return;

  if (numbers[4] > PARTS_MOST) rg_fault("a sound effect has %d parts, and the most is %d", (int)numbers[4], PARTS_MOST);
  const int32_t *part = numbers + NUMBERS_PER_SONG;
  int32_t squares_met[2] = {0, 0};
  for (int32_t i = 0; i < numbers[4]; i++) {
    part_walk walk;
    part = read_part(number, part, 0, squares_met, &walk);
    int32_t *cursor = &effect_cursors[effect][i];
    if (*cursor >= walk.count) continue;
    const int32_t *note = walk.notes + (NUMBERS_PER_NOTE * *cursor);
    if (note[0] != effect_frame[effect]) continue;
    (*cursor)++;
    play_effect_note(effect, &walk, note);
  }
  effect_frame[effect]++;
}

/* --- the wakes --- */

static void play_song_frame(int32_t at_level);

/* Effects in rank order, highest first (IR::Tunes.effects_by_rank), and how many of them outrank the
 * playing tune, which play before its parts. */
static const int32_t *effects_by_rank(void) { return &rg_game_effects[EFFECT_ROWS + (EFFECT_COUNT * NUMBERS_PER_EFFECT)]; }

static int32_t effects_above_tune(const int32_t *by_rank) {
  int32_t tune = playing >= 0 ? song[3] : -1;
  int32_t at = 0;
  while (at < EFFECT_COUNT && effect_row(by_rank[at])[EFFECT_RANK] > tune) at++;
  return at;
}

/* What every wake ends with: the notes that swell, wobble and step their shapes moved on
 * +frames+ frames (Reference::Player#finish_frame). */
static void finish_wake(int32_t frames) {
  for (int32_t frame = 0; frame < frames; frame++) {
    step_swells();
    step_wobbles();
    step_shapes();
  }
  mixer_record_peak();
}

/* The blank clock's wake (Reference::Player#blank_wake): the tune caught up with, then each effect's
 * frame around the song's, highest rank first — the effects that outrank the tune before its parts,
 * the rest after. So a note that loses its voice to one due on the same frame is never written at
 * all: whoever writes a voice first on a frame keeps it. */
static void blank_wake(void) {
  switch_to_wanted_song();
  for (int32_t effect = 0; effect < EFFECT_COUNT; effect++) {
    effect_asked_now[effect] = effect_asked[effect];
    effect_asked[effect] = 0;
  }
  const int32_t *by_rank = effects_by_rank();
  int32_t above = effects_above_tune(by_rank);
  for (int32_t at = 0; at < above; at++) play_effect_frame(by_rank[at]);
  if (playing >= 0) play_song_frame(level_picked);
  for (int32_t at = above; at < EFFECT_COUNT; at++) play_effect_frame(by_rank[at]);
  for (int32_t effect = 0; effect < EFFECT_COUNT; effect++) effect_asked_now[effect] = 0;
  finish_wake(1);
}

/* --- the timer clock's tempo counts ---
 *
 * The song's count and the effects' count each add a step a wake, in 65536ths of a tick, and a count
 * that comes round is a tick (Reference::Player::TempoCount): the song's by the stretch of its tempo
 * it is in, the effects' by EFFECT_STEP, or both the song's under `effects_tempo: :song`. A song's
 * start sets the count where the driver names where, and the count adds that share until it next comes
 * round. */
#define EFFECT_STEP (rg_game_effects[3])
#define CLOCK_MODULUS 65536
static int32_t song_count, song_share, effect_count, effect_share;
static int32_t kept_step = -1; /* what the song last played added a wake, -1 before any */
static int32_t shape_count = CLOCK_MODULUS / 2; /* the count of the shapes' frames, started half way */

/* The count after one wake adding +step+, or its share; how many times it came round, the ticks the
 * wake walks. */
static int32_t tempo_stepped(int32_t *count, int32_t *share, int32_t step) {
  int32_t added = *share ? *share : step;
  int32_t total = *count + added;
  int32_t ticks = added > 0 ? total / CLOCK_MODULUS : 0;
  *count = total % CLOCK_MODULUS;
  if (ticks > 0) *share = 0;
  return ticks;
}

/* What the playing song's count adds a wake: the step of its tempo's stretch the tick it walked last
 * is in, its first before it walks one (Reference::Player#song_step). Each song's stretches are a
 * count and then each stretch's first tick and step (IR::Tunes.song_wake_steps), found from the
 * song's place after the timer's numbers. */
static int32_t song_step(void) {
  const int32_t *stretches = &rg_game_effects[rg_game_effects[TIMER_NUMBERS_AT + 6 + playing]];
  int32_t tick = walked >= 0 ? walked : 0;
  int32_t step = stretches[2];
  for (int32_t i = 0; i < stretches[0]; i++) {
    if (stretches[1 + (2 * i)] <= tick) step = stretches[2 + (2 * i)];
  }
  return step;
}

/* What the one count of songs and effects adds on a wake (`effects_tempo: :song`): the playing
 * song's step, or the last one while none plays, as a driver with one tempo variable does. Before
 * any song it is the effects' own. */
static int32_t shared_step(void) {
  if (playing >= 0) kept_step = song_step();
  return kept_step >= 0 ? kept_step : EFFECT_STEP;
}

/* The song picked up started, and the two counts stepped (Reference::Player#step_tempo_counts):
 * how many times the song's came round, and the effects'. Nothing comes round while the music is at
 * volume 0 under SILENT_MUSIC_STOPS_TICKS. */
static void step_tempo_counts(int32_t *song_ticks, int32_t *effects_ticks) {
  int32_t started = switch_to_wanted_song() && playing >= 0;
  if (started && EFFECT_COUNT_AT_SONG_START >= 0) {
    if (EFFECTS_ON_TUNE_TEMPO) song_count = song_share = EFFECT_COUNT_AT_SONG_START;
    else effect_count = effect_share = EFFECT_COUNT_AT_SONG_START;
  }
  *song_ticks = *effects_ticks = 0;
  if (SILENT_MUSIC_STOPS_TICKS && level_picked == 0) return;

  if (EFFECTS_ON_TUNE_TEMPO) {
    *song_ticks = *effects_ticks = tempo_stepped(&song_count, &song_share, shared_step());
    return;
  }
  *song_ticks = tempo_stepped(&song_count, &song_share, playing >= 0 ? song_step() : 0);
  *effects_ticks = tempo_stepped(&effect_count, &effect_share, EFFECT_STEP);
}

/* The effects that start on this wake, into effect_asked_now (Reference::Player#effects_starting):
 * those picked up, or for a driver that keys an effect only on a tick, those waiting when the effects'
 * count comes round. */
static void mark_effects_starting(int32_t effects_tick) {
  const int32_t at_once = EFFECTS_AT_ONCE;
  const int holds = EFFECTS_START_ON_TICK || at_once;
  for (int32_t effect = 0; effect < EFFECT_COUNT; effect++) {
    if (holds) {
      effect_waiting[effect] |= effect_asked[effect];
      effect_asked_now[effect] = 0;
    } else {
      effect_asked_now[effect] = effect_asked[effect];
    }
    effect_asked[effect] = 0;
  }
  if (!holds || (EFFECTS_START_ON_TICK && !effects_tick)) return;

  /* Those waiting start, highest rank first, an effect of no group only while fewer than +at_once+ of them
   * run (Reference::Player#within_effects_at_once): one already running starts over and takes no room,
   * and an effect of a group is never held back. The rest keep waiting. */
  int32_t room = at_once;
  if (at_once) {
    for (int32_t effect = 0; effect < EFFECT_COUNT; effect++)
      if (effect_row(effect)[EFFECT_GROUP] < 0 && effect_running[effect]) room--;
  }
  const int32_t *by_rank = effects_by_rank();
  for (int32_t at = 0; at < EFFECT_COUNT; at++) {
    const int32_t effect = by_rank[at];
    if (!effect_waiting[effect]) continue;
    if (at_once && effect_row(effect)[EFFECT_GROUP] < 0 && !effect_running[effect]) {
      if (room <= 0) continue;
      room--;
    }
    effect_asked_now[effect] = 1;
    effect_waiting[effect] = 0;
  }
}

/* On a song's tick the song walks a tick at the music volume picked up; on any other wake the notes it
 * holds follow that volume. */
static void walk_song_or_follow_level(int32_t song_tick, int32_t first_tick) {
  if (song_tick && playing >= 0) play_song_frame(level_picked);
  else if (first_tick && level_picked >= 0) follow_level(level_picked);
}

/* The frames of the shapes due on this wake (Reference::Player#advance_shape_count): one where the
 * table names no step, and else as many whole frames as the count passes, a frame being CLOCK_MODULUS
 * on it (Audio::ShapeClock). */
static int32_t advance_shape_count(void) {
  const int32_t step = rg_game_effects[TIMER_NUMBERS_AT + 5];
  if (step == 0) return 1;
  const int32_t total = shape_count + step;
  shape_count = total % CLOCK_MODULUS;
  return total / CLOCK_MODULUS;
}

/* One wake of the timer clock (Reference::Player#timer_wake): the counts stepped, each effect starting
 * keyed, each a group cut off let go, and on an effects' tick every other effect sounding walked a tick;
 * on a song's tick the song walked between the effects that outrank it and the rest; then the voices
 * moved on. Every tick that is due on the wake is walked in order, and an effect started on the wake
 * takes the first tick as its start, then walks the rest. */
static void timer_wake(void) {
  int32_t song_ticks, effects_ticks;
  step_tempo_counts(&song_ticks, &effects_ticks);
  mark_effects_starting(effects_ticks > 0);
  const int32_t *by_rank = effects_by_rank();
  int32_t above = effects_above_tune(by_rank);
  int32_t ticks = song_ticks > effects_ticks ? song_ticks : effects_ticks;
  if (ticks < 1) ticks = 1;
  for (int32_t tick = 0; tick < ticks; tick++) {
    int32_t first_tick = tick == 0;
    int32_t walks_effects = tick < effects_ticks;
    for (int32_t at = 0; at < EFFECT_COUNT; at++) {
      if (at == above) walk_song_or_follow_level(tick < song_ticks, first_tick);
      int32_t effect = by_rank[at];
      if ((first_tick && effect_asked_now[effect]) || effect_stopping[effect] || walks_effects) play_effect_frame(effect);
    }
    if (above == EFFECT_COUNT) walk_song_or_follow_level(tick < song_ticks, first_tick);
    /* An effect started on the wake starts once: later ticks only walk it. */
    for (int32_t effect = 0; effect < EFFECT_COUNT; effect++) effect_asked_now[effect] = 0;
  }
  for (int32_t effect = 0; effect < EFFECT_COUNT; effect++) effect_asked_now[effect] = 0;
  finish_wake(advance_shape_count());
}

/* --- the hooks of the frame (rg_sound_frame) --- */

static void run_wakes_before(int64_t limit);

/* The pass is over and the blank that ends it is coming: the music volume it left is sent, and on the
 * timer clock every wake before the mix of the slice that blank ends runs, each picking up what is stamped at
 * or before it (Reference::SoundProgram#run_wakes_before). */
static void rg_music_sound_wakes_before_blank(void) {
  if (level < 0) level = FULL_LEVEL;
  refuse_too_many_effects();
  if (TIMER_CLOCK && next_wake < 0) next_wake = FIRST_UNITS;
  if (level_variable) deliver_level(*level_variable);
  if (!TIMER_CLOCK) return;

  run_wakes_before(FRAME_UNITS - MIX_EARLY_UNITS);
}

/* Every timer wake before +limit+, in units past the blank that started the pass. */
static void run_wakes_before(int64_t limit) {
  /* A wake exactly on the blank is heard by it, picking up what the pass ending there sent
   * (IR::SoundTimeline#wakes_through). */
  while (next_wake < limit || (limit == FRAME_UNITS && next_wake == limit)) {
    rg_sound_render_until_wake(next_wake, FRAME_UNITS);
    if (next_wake == FRAME_UNITS) rg_sound_play_own_at_blank();
    rg_sound_log_at_wake(++woken, next_wake);
    pick_up_before(next_wake, RANK_TIMER_WAKE, KEEPS_LAST_REQUEST);
    timer_wake();
    next_wake += WAKE_UNITS;
  }
}

/* The blank's wake, on the blank clock, picking up what the pass ending there sent
 * (Reference::SoundProgram#wake_at_blank). After the mixer's slice is made. */
static void rg_music_sound_frame(void) {
  if (TIMER_CLOCK) {
    run_wakes_before(FRAME_UNITS); /* the wakes from the mix to the blank (Reference::SoundProgram#run_wakes_after_mix) */
    return;
  }
  pick_up_before(FRAME_UNITS, RANK_BLANK_WAKE, KEEPS_LAST_REQUEST);
  if (DRIVER_ON_BLANK) {
    timer_wake();
    return;
  }
  blank_wake();
}

/* The blank is past, so it is the first blank of the next pass: every distance counted from the old one
 * is a frame less. */
static void rg_music_sound_frame_ended(void) {
  if (!requests_wait()) return;
  if (TIMER_CLOCK && next_wake >= 0) next_wake -= FRAME_UNITS;
  for (int32_t i = 0; i < request_count; i++) requests[i].at -= FRAME_UNITS;
}

/* A sound asked `now: true` before the game loop, on a driver the blank wakes, waits for
 * the first wake (Reference#starts_here?). */
static int call_waits(void) { return CALL_WAITS_FOR_LOOP && TIMER_CLOCK && !loop_begun; }

void rg_music_loop_begun(void) { loop_begun = 1; }

/* The wanted tune taken up and its first frame played, at the call. No wake took it up, so its
 * count is put half a step on, and the effects' own count set where a song's start sets it
 * (Reference::Player#set_counts_at_call). */
static void start_wanted_song_here(void) {
  if (!switch_to_wanted_song() || playing < 0) return;
  play_song_frame(level_variable ? *level_variable : -1);
  if (!(CALL_ROUNDS_TICKS && TIMER_CLOCK)) return;
  int32_t half = song_step() / 2;
  song_count = half < CLOCK_MODULUS ? half : CLOCK_MODULUS - 1, song_share = 0;
  if (EFFECT_COUNT_AT_SONG_START >= 0 && !EFFECTS_ON_TUNE_TEMPO) effect_count = effect_share = EFFECT_COUNT_AT_SONG_START;
}

/* What was asked before a call picked up, and the volume set by then taken with the call: the
 * wakes after it play at that volume. */
static void pick_up_requests_at_call(void) {
  pick_up_requests_here();
  if (level_variable) level_picked = *level_variable;
}

/* A tune named `now: true`, started where the game names it rather than at the next frame
 * (Reference::Player#start_song_here): what was asked before it picked up, then the catching up and
 * the tune's first frame, here, so the next frame plays its second. The sound effects are not moved
 * on — they had this frame already. */
void rg_music_start_here(void) {
  if (call_waits()) return;
  if (level < 0) level = FULL_LEVEL;
  pick_up_requests_at_call();
  start_wanted_song_here();
  rg_sound_log_at_pass_end();
}

/* An effect asked for `now: true`, started where the game asks rather than at the next frame
 * (Reference::Player#start_effect_here): in rank order, every effect of a group waiting to be cut
 * off is cut off, and this one plays its first frame. Nothing sounding is moved on. One not played
 * because another of its group outranks it is not asked for, and nothing happens. */
void rg_effect_start_here_one_of(const int32_t *effects, int32_t count, int32_t which) {
  if (call_waits()) {
    rg_effect_request_one_of(effects, count, which);
    return;
  }
  pick_up_requests_at_call();
  if (which >= 0 && which < count) {
    int32_t asked = effects[which];
    request_effect(asked);
    if (effect_asked[asked]) {
      const int32_t *by_rank = effects_by_rank();
      for (int32_t at = 0; at < EFFECT_COUNT; at++) {
        int32_t effect = by_rank[at];
        if (effect == asked) {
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

void rg_music_start_here_one_of(const int32_t *songs, int32_t count, int32_t which) {
  if (call_waits()) {
    rg_music_request_one_of(songs, count, which);
    return;
  }
  if (level < 0) level = FULL_LEVEL;
  pick_up_requests_at_call();
  if (which >= 0 && which < count) {
    refuse_unknown_song(songs[which]);
    wanted = songs[which];
    start_wanted_song_here();
  }
  rg_sound_log_at_pass_end();
}

/* The frame a note of the song is struck on: a note of a loop that keeps its fraction of a frame holds how far past
 * its frame it falls, in 256ths of a frame, above bit 16 of its frame, and is a frame later where that and the loop's
 * count add up past a whole frame (IR::Tunes.due_frame). */
static int32_t note_due(int32_t at) {
  if (at <= 0xFFFF) return at;
  return (at & 0xFFFF) + ((loop_phase + ((at >> 16) << 8)) >> 16);
}

/* A song whose parts loop each on its own has no frame of the song to come round on. Each part moves its own frame on,
 * and at its own end goes back to the frame it loops from, on its notes for the time rounds after the first
 * (Reference::Player#advance_part_frames). An FM voice forgets the instrument it loaded, as a song coming round does. */
static void advance_part_frames(void) {
  for (int32_t i = 0; i < part_count; i++) {
    part_walk *part = &parts[i];
    if (++part->frame < part->loop_end) continue;

    part->frame = part->loop_from;
    part->notes = part->again_notes;
    part->count = part->again_count;
    part->next = 0;
    if (part->exact_whole || part->exact_fraction) {
      part->exact_phase = part->exact_count;
      part->exact_count += part->exact_fraction;
      part->loop_end = part->loop_from + part->exact_whole + (part->exact_count >> 16);
      part->exact_count &= 0xFFFF;
    }
    if (part->kind == PART_FM) fm_patches[part->voice - FM_FIRST_VOICE] = -1;
  }
}

static void play_song_frame(int32_t at_level) {
  song_level = at_level;
  if (song_level >= 0) follow_level(song_level);
  if (music_held) return;
  walked = song_frame;
  for (int32_t i = 0; i < part_count; i++) {
    part_walk *part = &parts[i];
    if (part->next >= part->count) continue;
    const int32_t *note = part->notes + (NUMBERS_PER_NOTE * part->next);
    if (part->loop_end) loop_phase = part->exact_phase, loop_started = part->exact_start; /* the part's own count, for note_due and fall_shift */
    if (note_due(note[0]) != (part->loop_end ? part->frame : song_frame)) continue;

    play_note(part, note);
    part->next++;
  }

  if (part_count > 0 && parts[0].loop_end) {
    advance_part_frames();
    return;
  }
  song_frame++;
  if (song_frame < song_end) return;
  if (song[2]) {
    /* A tune that plays once goes no further: its last frame's notes sound for that frame, and
     * the next frame is the one its parts go quiet on. */
    ended = playing;
    return;
  }
  song_frame = song[1];
  song_end = song[0];
  if (song[5] != 0 || song[6] != 0) {
    loop_phase = loop_fraction;
    loop_fraction += song[6];
    song_end = song_frame + song[5] + (loop_fraction >> 16);
    loop_fraction &= 0xFFFF;
  }
  start_walks(1);
}

/* --- the hooks of the sound runtime --- */

/* The game's own beep, wave or stop_wave took +voice+: a note held there wobbles no more and
 * steps its shapes no more (Reference::Player#game_sound_on). A beep on the second voice and a
 * `wave` on the wave voice each end both; neither ever comes for the noise voice. */
static void rg_music_voice_taken_by_game(int32_t voice) {
  wobble_stop(voice);
  shape_stop(voice);
}

/* A play borrows +voice+ from the songs, and gives it back: the song's instrument is loaded into it again. */
static void rg_music_voice_lent(int32_t voice) {
  lent_voice = voice;
  wobble_stop(voice);
}

static void rg_music_voice_returned(int32_t voice) {
  lent_voice = 0;
  if (song_patches[voice - FM_FIRST_VOICE] >= 0) rg_sound_log("instrument %d %d", (int)voice, (int)song_patches[voice - FM_FIRST_VOICE]);
}

/* On the timer clock the wakes inside a pass run as it ends, before the game's own sound is heard, so the
 * game's own sound is written on its voice then too, after them (rg_sound.c's own sound). */
static int32_t rg_music_own_voices_late(void) { return TIMER_CLOCK != 0; }

/* A windowless run prints a moment: the tune the player is on, by the number the log names it by,
 * -1 for none (Reference#music_playing). */
static void rg_music_moment_printed(void) { printf("music_playing %d\n", (int)playing); }

/* --- the state image --- */

/* The music in "music": the tune wanted and playing, a tune ended, the stops asked and seen,
 * whether it is held, how far into the tune, the volume its notes were set at, how many notes
 * are held and voices have been held; the program's clock (the next timer wake and how many have run)
 * and its tempo counts, the tick walked last, the level picked up, and how many requests are kept and
 * have been sent. Each part of the playing tune in "music.parts": whether it is walking its notes
 * after the first time through, and which comes next; the rest of a part is the song's, worked out
 * again from it. Each request kept in "music.requests". */
/* Where each number sits among the "music" field's. */
enum {
  MUSIC_AT_WANTED, MUSIC_AT_PLAYING, MUSIC_AT_ENDED, MUSIC_AT_STOPS, MUSIC_AT_STOPS_SEEN, MUSIC_AT_HELD,
  MUSIC_AT_SONG_FRAME, MUSIC_AT_LEVEL, MUSIC_AT_HOLDING_COUNT, MUSIC_AT_HOLDER_COUNT, MUSIC_AT_NEXT_WAKE,
  MUSIC_AT_WOKEN, MUSIC_AT_SONG_COUNT, MUSIC_AT_SONG_SHARE, MUSIC_AT_EFFECT_COUNT, MUSIC_AT_EFFECT_SHARE,
  MUSIC_AT_WALKED, MUSIC_AT_LEVEL_PICKED, MUSIC_AT_REQUEST_COUNT, MUSIC_AT_REQUESTS_SENT, MUSIC_AT_SONG_END, MUSIC_AT_LOOP_FRACTION, MUSIC_AT_VOICES_TAKEN, MUSIC_AT_LOOP_PHASE, MUSIC_AT_KEPT_STEP,
  MUSIC_AT_SHAPE_COUNT,
  MUSIC_STATE_NUMBERS,
};

enum {
  PART_STATE_NUMBERS = 6, HELD_NOTE_NUMBERS = 6, WOBBLE_NUMBERS = 6, SWELL_NUMBERS = 7,
  SHAPE_NUMBERS = 3, EFFECT_STATE_NUMBERS = 6 + PARTS_MOST, REQUEST_STATE_NUMBERS = 5,
};

/* The voice the n-th wobble of the state image is of: the squares and the wave voice, then the FM voices. */
static int32_t wobbled_voice(int32_t n) { return n < RG_WAVE_VOICE ? n + 1 : FM_FIRST_VOICE + (n - RG_WAVE_VOICE); }

/* rg_hook_visit_sound_state: the tune wanted and playing and where in it, each part's walk, the
 * notes held under the music volume, each voice's wobble, swell and shapes, who holds each voice,
 * every sound effect's place, and the requests kept (Computer::StateFields "music" and the rest).
 * +level_variable+ is where the game keeps its volume, set as it starts, and stays. */
static void rg_music_visit_sound_state(void) {
  int reading = rg_state_reading();
  int64_t general[MUSIC_STATE_NUMBERS] = {wanted,       playing,    ended,       stops,         stops_seen,   music_held, song_frame,
                                          level,        holding_count, holder_count, next_wake,  woken,        song_count, song_share,
                                          effect_count, effect_share, walked,      level_picked, request_count, requests_sent,
                                          song_end,     loop_fraction, voices_taken, loop_phase, kept_step,
                                          shape_count};
  rg_state_numbers("music", general, MUSIC_STATE_NUMBERS);
  if (general[MUSIC_AT_WANTED] < -1 || general[MUSIC_AT_WANTED] >= SONG_COUNT || general[MUSIC_AT_PLAYING] < -1 || general[MUSIC_AT_PLAYING] >= SONG_COUNT || general[MUSIC_AT_ENDED] < -1 ||
      general[MUSIC_AT_ENDED] >= SONG_COUNT || general[MUSIC_AT_HOLDING_COUNT] < 0 || general[MUSIC_AT_HOLDING_COUNT] > PARTS_MOST || general[MUSIC_AT_HOLDER_COUNT] < 0 || general[MUSIC_AT_HOLDER_COUNT] > RG_NOISE_VOICE ||
      general[MUSIC_AT_REQUEST_COUNT] < 0 || general[MUSIC_AT_REQUEST_COUNT] > INT32_MAX / REQUEST_STATE_NUMBERS || general[MUSIC_AT_SONG_COUNT] < 0 ||
      general[MUSIC_AT_SONG_COUNT] >= CLOCK_MODULUS || general[MUSIC_AT_EFFECT_COUNT] < 0 || general[MUSIC_AT_EFFECT_COUNT] >= CLOCK_MODULUS)
    rg_state_refuse_damaged("the music holds more than it can");
  wanted = (int32_t)general[MUSIC_AT_WANTED], playing = (int32_t)general[MUSIC_AT_PLAYING], ended = (int32_t)general[MUSIC_AT_ENDED], stops = (int32_t)general[MUSIC_AT_STOPS];
  stops_seen = (int32_t)general[MUSIC_AT_STOPS_SEEN], music_held = general[MUSIC_AT_HELD] != 0, song_frame = (int32_t)general[MUSIC_AT_SONG_FRAME], level = (int32_t)general[MUSIC_AT_LEVEL];
  holding_count = (int32_t)general[MUSIC_AT_HOLDING_COUNT], holder_count = (int32_t)general[MUSIC_AT_HOLDER_COUNT];
  next_wake = general[MUSIC_AT_NEXT_WAKE], woken = (int32_t)general[MUSIC_AT_WOKEN];
  song_count = (int32_t)general[MUSIC_AT_SONG_COUNT], song_share = (int32_t)general[MUSIC_AT_SONG_SHARE];
  effect_count = (int32_t)general[MUSIC_AT_EFFECT_COUNT], effect_share = (int32_t)general[MUSIC_AT_EFFECT_SHARE];
  walked = (int32_t)general[MUSIC_AT_WALKED], level_picked = (int32_t)general[MUSIC_AT_LEVEL_PICKED];
  request_count = (int32_t)general[MUSIC_AT_REQUEST_COUNT], requests_sent = (int32_t)general[MUSIC_AT_REQUESTS_SENT];
  song_end = (int32_t)general[MUSIC_AT_SONG_END], loop_fraction = (int32_t)general[MUSIC_AT_LOOP_FRACTION], voices_taken = (int32_t)general[MUSIC_AT_VOICES_TAKEN];
  loop_phase = (int32_t)general[MUSIC_AT_LOOP_PHASE];
  kept_step = (int32_t)general[MUSIC_AT_KEPT_STEP];
  shape_count = (int32_t)general[MUSIC_AT_SHAPE_COUNT];
  make_request_room(request_count);

  /* The playing tune's parts, read again from the song, each from where the image says. */
  if (reading) {
    song = playing >= 0 ? song_numbers(playing) : NULL;
    part_count = playing >= 0 ? song[4] : 0;
    if (part_count > PARTS_MOST) rg_state_refuse_damaged("the song has more parts than a song can");
  }
  int64_t walks[PARTS_MOST * PART_STATE_NUMBERS];
  const int32_t *written = song ? song + NUMBERS_PER_SONG : NULL;
  int32_t squares_met[2] = {0, 0};
  for (int32_t i = 0; !reading && i < part_count; i++) {
    part_walk first;
    written = read_part(playing, written, 0, squares_met, &first);
    walks[i * PART_STATE_NUMBERS] = parts[i].notes != first.notes || parts[i].count != first.count;
    walks[i * PART_STATE_NUMBERS + 1] = parts[i].next;
    walks[i * PART_STATE_NUMBERS + 2] = parts[i].frame;
    walks[i * PART_STATE_NUMBERS + 3] = parts[i].loop_end;
    walks[i * PART_STATE_NUMBERS + 4] = parts[i].exact_count;
    walks[i * PART_STATE_NUMBERS + 5] = parts[i].exact_phase;
  }
  rg_state_numbers("music.parts", walks, part_count * PART_STATE_NUMBERS);
  for (int32_t i = 0; reading && i < part_count; i++) {
    written = read_part(playing, written, walks[i * PART_STATE_NUMBERS] != 0, squares_met, &parts[i]);
    int64_t next = walks[i * PART_STATE_NUMBERS + 1];
    if (next < 0 || next > parts[i].count) rg_state_refuse_damaged("a part of the song is past its last note");
    parts[i].next = (int32_t)next;
    int64_t frame = walks[i * PART_STATE_NUMBERS + 2];
    if (frame < 0 || frame > INT32_MAX) rg_state_refuse_damaged("a part of the song is on a frame there is not");
    parts[i].frame = (int32_t)frame;
    int64_t end = walks[i * PART_STATE_NUMBERS + 3], count = walks[i * PART_STATE_NUMBERS + 4], phase = walks[i * PART_STATE_NUMBERS + 5];
    if (end < 0 || end > INT32_MAX || count < 0 || count > 0xFFFF || phase < 0 || phase > 0xFFFF) rg_state_refuse_damaged("a part of the song is on a loop there is not");
    parts[i].loop_end = (int32_t)end, parts[i].exact_count = (int32_t)count, parts[i].exact_phase = (int32_t)phase;
  }

  int64_t held[PARTS_MOST * HELD_NOTE_NUMBERS];
  for (int32_t i = 0; !reading && i < holding_count; i++) {
    const held_note *h = &holding[i];
    int64_t kept[HELD_NOTE_NUMBERS] = {h->voice, h->lane, h->volume, h->wave_ticks, h->eighths_high, h->fade};
    memcpy(held + i * HELD_NOTE_NUMBERS, kept, sizeof kept);
  }
  rg_state_numbers("music.holding", held, holding_count * HELD_NOTE_NUMBERS);
  for (int32_t i = 0; reading && i < holding_count; i++) {
    const int64_t *n = held + i * HELD_NOTE_NUMBERS;
    if (n[0] < 0 || n[0] >= FM_FIRST_VOICE + FM_VOICES) rg_state_refuse_damaged("a held note is on a voice there is not");
    holding[i] = (held_note){(int32_t)n[0], (int32_t)n[1], (int32_t)n[2], (int32_t)n[3], (int32_t)n[4], (int32_t)n[5]};
  }

  enum { WOBBLED_VOICES = RG_WAVE_VOICE + FM_VOICES };
  int64_t voices[WOBBLED_VOICES * WOBBLE_NUMBERS + RG_NOISE_VOICE * SWELL_NUMBERS + RG_SQUARE_VOICES * SHAPE_NUMBERS +
                 2 * RG_NOISE_VOICE + 2 * FM_VOICES + 1];
  int64_t *at = voices;
  for (int32_t n = 0; n < WOBBLED_VOICES; n++, at += WOBBLE_NUMBERS) {
    const wobble *w = &wobbles[wobbled_voice(n)];
    at[0] = w->vibrato, at[1] = w->wait, at[2] = w->left, at[3] = w->rising, at[4] = w->steps, at[5] = w->ticks;
  }
  for (int32_t v = 1; v <= RG_NOISE_VOICE; v++, at += SWELL_NUMBERS) {
    const swell_walk *s = &swells[v];
    at[0] = s->active, at[1] = s->step, at[2] = s->volume, at[3] = s->counted, at[4] = s->swelling, at[5] = s->wave_ticks;
    at[6] = s->eighths_high;
  }
  for (int32_t v = 1; v <= RG_SQUARE_VOICES; v++, at += SHAPE_NUMBERS) {
    at[0] = shapes[v].bits, at[1] = shapes[v].frame, at[2] = shapes[v].steps;
  }
  for (int32_t v = 1; v <= RG_NOISE_VOICE; v++) at[v - 1] = holders[v];
  for (int32_t i = 0; i < RG_NOISE_VOICE; i++) at[RG_NOISE_VOICE + i] = i < holder_count ? holder_order[i] : 0;
  for (int32_t i = 0; i < FM_VOICES; i++) at[(2 * RG_NOISE_VOICE) + i] = fm_patches[i];
  for (int32_t i = 0; i < FM_VOICES; i++) at[(2 * RG_NOISE_VOICE) + FM_VOICES + i] = song_patches[i];
  at[(2 * RG_NOISE_VOICE) + (2 * FM_VOICES)] = lent_voice;
  rg_state_numbers("music.voices", voices, (int32_t)(sizeof voices / sizeof voices[0]));
  at = voices;
  for (int32_t n = 0; n < WOBBLED_VOICES; n++, at += WOBBLE_NUMBERS)
    wobbles[wobbled_voice(n)] = (wobble){(int32_t)at[0], (int32_t)at[1], (int32_t)at[2], (int32_t)at[3], (int32_t)at[4], (int32_t)at[5]};
  for (int32_t v = 1; v <= RG_NOISE_VOICE; v++, at += SWELL_NUMBERS)
    swells[v] = (swell_walk){(int32_t)at[0], (int32_t)at[1], (int32_t)at[2], (int32_t)at[3], (int32_t)at[4], (int32_t)at[5], (int32_t)at[6]};
  for (int32_t v = 1; v <= RG_SQUARE_VOICES; v++, at += SHAPE_NUMBERS)
    shapes[v] = (shape_walk){(int32_t)at[0], (int32_t)at[1], (int32_t)at[2]};
  for (int32_t v = 1; v <= RG_NOISE_VOICE; v++) holders[v] = (int32_t)at[v - 1];
  for (int32_t i = 0; i < holder_count; i++) {
    if (at[RG_NOISE_VOICE + i] < 1 || at[RG_NOISE_VOICE + i] > RG_NOISE_VOICE) rg_state_refuse_damaged("a voice is held that there is not");
    holder_order[i] = (int32_t)at[RG_NOISE_VOICE + i];
  }
  for (int32_t i = 0; i < FM_VOICES; i++) fm_patches[i] = (int32_t)at[(2 * RG_NOISE_VOICE) + i];
  for (int32_t i = 0; i < FM_VOICES; i++) song_patches[i] = (int32_t)at[(2 * RG_NOISE_VOICE) + FM_VOICES + i];
  lent_voice = (int32_t)at[(2 * RG_NOISE_VOICE) + (2 * FM_VOICES)];

  refuse_too_many_effects();
  int64_t *effects = rg_state_room((int64_t)EFFECT_COUNT * EFFECT_STATE_NUMBERS);
  for (int32_t e = 0; e < EFFECT_COUNT; e++) {
    int64_t *n = effects + (int64_t)e * EFFECT_STATE_NUMBERS;
    n[0] = effect_asked[e], n[1] = effect_asked_now[e], n[2] = effect_waiting[e], n[3] = effect_stopping[e], n[4] = effect_running[e];
    n[5] = effect_frame[e];
    for (int32_t p = 0; p < PARTS_MOST; p++) n[6 + p] = effect_cursors[e][p];
  }
  rg_state_numbers("music.effects", effects, EFFECT_COUNT * EFFECT_STATE_NUMBERS);
  for (int32_t e = 0; e < EFFECT_COUNT; e++) {
    const int64_t *n = effects + (int64_t)e * EFFECT_STATE_NUMBERS;
    effect_asked[e] = n[0] != 0, effect_asked_now[e] = n[1] != 0, effect_waiting[e] = n[2] != 0, effect_stopping[e] = n[3] != 0;
    effect_running[e] = n[4] != 0, effect_frame[e] = (int32_t)n[5];
    for (int32_t p = 0; p < PARTS_MOST; p++) effect_cursors[e][p] = (int32_t)n[6 + p];
  }
  free(effects);

  int64_t *kept = rg_state_room((int64_t)request_count * REQUEST_STATE_NUMBERS);
  for (int32_t i = 0; !reading && i < request_count; i++) {
    const sound_request *r = &requests[i];
    int64_t *n = kept + (int64_t)i * REQUEST_STATE_NUMBERS;
    n[0] = r->kind, n[1] = r->value, n[2] = r->rank, n[3] = r->order, n[4] = r->at;
  }
  rg_state_numbers("music.requests", kept, request_count * REQUEST_STATE_NUMBERS);
  for (int32_t i = 0; reading && i < request_count; i++) {
    const int64_t *n = kept + (int64_t)i * REQUEST_STATE_NUMBERS;
    if (n[0] < REQUEST_EFFECT || n[0] > REQUEST_LEVEL || n[2] < RANK_PASS_END || n[2] > RANK_CALL) rg_state_refuse_damaged("a sound request is of a kind there is not");
    requests[i] = (sound_request){(int32_t)n[0], (int32_t)n[1], (int32_t)n[2], (int32_t)n[3], n[4]};
  }
  free(kept);
}

/* --- a part's notes in the file (rg_music.h, rg_music_fill_notes) --- */

/* Where the numbers of a part's rules are, and the sizes of a record and a note. */
enum {
  RG_NOTES_AT = 0,
  RG_NOTES_TICKS = 1,
  RG_NOTES_FIRST_ROOM = 2,
  RG_NOTES_RECORDS_AT = 4,
  RG_NOTES_RECORDS = 5,
  RG_NOTES_SONG_AT = 6, /* where the song's length is in the music table, its loop frame next */
  RG_NOTES_COMES_ROUND = 7,
  RG_NOTES_REST_LAST = 8,
  RG_NOTES_FLAGS = 9,
  RG_NOTES_SHAPES = 10,
  RG_NOTES_INSTRUMENTS = 11,
  RG_NOTES_RECORDED = 12, /* 1 for a part that plays a recording, which takes a record's loudness */
  RG_NOTES_SIDE_FLAGS = 13, /* a note's fifth number for each speaker a record names: both, left, right */
  RG_NOTES_CLOCKS = 16,     /* how many noise clocks the part takes, whose pitches and lasts follow the keys' */
  RG_NOTES_RECORD_BYTES = 17, /* 12, or 32 for a voiced record, whose rules end the rules */
  RG_NOTES_HEADER_NUMBERS = 18,
  RG_NOTE_SIDES = 3, /* and one more, the part's own */
  RG_NOTE_KEYS = 128,
  RG_NOTE_VOLUMES = 16, /* and one more, the part's own */
  RG_NOTE_VOICED_BYTES = 32,
  RG_NOTE_NO_LOUDNESS = 0xFFFF,
  RG_NOTE_FULL_LOUDNESS = 512,
  RG_NOTE_NUMBERS = 6,
  RG_NOTE_ENDS_PART = 0xFFFF
};

/* A voiced record's settings (Original::PackNote): the bits of its names, and the most each
 * setting can be. A shade's side code (start_file_event's side) is RG_NOTE_SHADE_CODES plus the
 * shade, past the part's own. And the bits of a note's fifth and sixth numbers each setting takes
 * (Computer::Sound's HAS_ and _AT constants). */
enum {
  RG_NAMES_PITCH = 1,
  RG_NAMES_FADE = 2,
  RG_NAMES_DUTY = 4,
  RG_NAMES_VIBRATO = 8,
  RG_NAMES_SLIDE = 16,
  RG_NAMES_SHADE = 32,
  RG_NAMES_CARRIES = 64,
  RG_NAMES_HZ = 128,
  RG_NAMES_GLIDES = 256,
  RG_NAMES_METALLIC = 512,
  RG_NAMES_WAVE = 1024,
  RG_NAMES_FALL = 2048,
  RG_NAMES_ATTENUATION = 4096,
  RG_NOTE_MOST_ATTENUATION = 15,
  RG_NOTE_MOST_FALL_STEPS = 15,
  RG_FALL_RULES = 4, /* a voiced part's fixed rules for a fall (Computer::Sound#fall_note_rules), then two for each stretch */
  RG_NOTE_MOST_METALLIC = 1,
  RG_NOTE_MOST_HZ = 524288 * 16, /* in 16ths of a hertz */
  RG_HZ_NONE = 0,                /* how a part works a pitch between keys out (Computer::Sound#hz_note_rules) */
  RG_HZ_NOISE = 1,
  RG_HZ_RECORDED = 2,
  RG_HZ_SQUARE = 3,
  RG_SQUARE_CLOCK_HZ = 131072, /* Audio::Sound::SQUARE_CLOCK_HZ */
  RG_SQUARE_LONGEST_WAVE = 2048,
  RG_NOISE_RUNGS = 8 * 14,
  RG_NOTE_SOUND_NUMBERS = 8, /* a row of note_sounds, its step second */
  RG_HZ_LIST_NUMBERS = 8,    /* an instrument list's: its row, the rate (five numbers), the recording's hz (two) */
  RG_NOTE_MOST_PITCH = 2047,
  RG_NOTE_MOST_FADE = 15,
  RG_NOTE_MOST_SLIDE = 127,
  RG_NOTE_SHADE_WHOLE = 64,
  RG_NOTE_SHADE_CODES = 4 + 64,
  RG_FLAG_FADE_BITS = 0x1F, /* HAS_FADE and the four bits under it */
  RG_FLAG_HAS_FADE = 16,
  RG_FLAG_SLIDE_BITS = 0x1FE0, /* HAS_SLIDE and the seven bits from SLIDE_AT */
  RG_FLAG_HAS_SLIDE = 32,
  RG_FLAG_SLIDE_AT = 6,
  RG_FLAG_HAS_VIBRATO = 1 << 13,
  RG_FLAG_VIBRATO_AT = 14,
  RG_SHAPE_DUTY_BITS = 0x1FF, /* HAS_DUTY and the eight bits under it */
  RG_SHAPE_HAS_DUTY = 1 << 8,
  RG_SHAPE_CARRIES = 1 << 9
};

/* An event of a part: the frame it is on, its key (-1 for a rest), which list of the part's
 * instruments it plays (0 for the part's own), the first instrument that names the same recording
 * (-1 for the part's own), and its volume (RG_NOTE_VOLUMES for the part's own; a loudness of L
 * 512ths, past those, RG_NOTE_VOLUMES + 1 + L, so two events are as loud exactly when the numbers are
 * the same: see start_file_event_volume), the speaker it names (RG_NOTE_SIDES for the part's own,
 * or a shade's code past it), and the noise clock it plays in place of its key (-1 for its key).
 * Then a voiced record's own settings, each -1 for the part's own: the pitch number it plays in
 * place of its key, its fade's bits, its duty's, its vibrato's (with Vibrato::CARRIES_BIT) and its
 * slide's; its pitch between keys in 16ths of a hertz, and the row of note_sounds a recorded one
 * is written into; and 1 where it glides. */
typedef struct {
  int32_t frame, key, instrument, recording, volume, side, clock, pitch, fade, duty, vibrato, slide, hz, row, glides;
  int32_t metallic, wave; /* 1 where it rattles and 0 where not, and which of the part's waves; -1 for the part's own */
  int32_t fall_steps, fall_after, fall_every, fall_row; /* a fall (Audio::NoteFall) in 256ths of a frame, and its row of note_sounds; no steps for none */
  int32_t attenuation; /* the chip's own attenuation it names, -1 for none; a row of note_sounds holds it with no fall */
} start_file_event;

/* The number with a fraction that two of the game's numbers hold, the high half first (IEEE 754),
 * as rg_mix.c's number_of_halves. */
static double start_file_double(int32_t high, int32_t low) {
  uint64_t bits = ((uint64_t)(uint32_t)high << 32) | (uint64_t)(uint32_t)low;
  double number;
  memcpy(&number, &bits, sizeof number);
  return number;
}

/* Where a voiced part's rules for its notes' waves start (Computer::Sound#voiced_note_rules): how
 * many waves it names, each one's waveform, then a hit's noise bits when it rattles and when not. */
static const int32_t *start_file_wave_rules(const int32_t *rules) {
  const int32_t *same_recording = rules + RG_NOTES_HEADER_NUMBERS + RG_NOTE_VOLUMES + 1;
  int32_t instruments = rules[RG_NOTES_INSTRUMENTS];
  const int32_t *clock_pitches = same_recording + instruments + RG_NOTE_KEYS + ((rules[RG_NOTES_RECORDED] ? instruments + 1 : 1) * RG_NOTE_KEYS);
  const int32_t *voiced = clock_pitches + (2 * rules[RG_NOTES_CLOCKS]);
  return voiced + 2 + (2 * voiced[1]);
}

/* ...and for a pitch between keys (Computer::Sound#hz_note_rules), after those. */
static const int32_t *start_file_hz_rules(const int32_t *rules) {
  const int32_t *waves = start_file_wave_rules(rules);
  const int32_t *fall = waves + 1 + waves[0] + 2;
  return fall + RG_FALL_RULES + (2 * fall[3]);
}

/* ...and for a fall (Computer::Sound#fall_note_rules), before those. */
static const int32_t *start_file_fall_rules(const int32_t *rules) {
  const int32_t *waves = start_file_wave_rules(rules);
  return waves + 1 + waves[0] + 2;
}

/* The fourth number of a hit on the noise voice at +hz+ 16ths of a hertz: the rung of its ladder
 * nearest, the first of two as near (Audio::Sound.noise_rung). */
static int32_t start_file_noise_hz_ticks(const int32_t *hz_rules, int32_t hz) {
  const int32_t *rungs = hz_rules + 1;
  double wanted = hz / 16.0, nearest = 0;
  int32_t ticks = 0;
  for (int32_t r = 0; r < RG_NOISE_RUNGS; r++) {
    double away = start_file_double(rungs[r * 3], rungs[(r * 3) + 1]) - wanted;
    if (away < 0) away = -away;
    if (r == 0 || away < nearest) nearest = away, ticks = rungs[(r * 3) + 2];
  }
  return ticks;
}

/* The fourth number of a note on a square voice at +hz+ 16ths of a hertz: how many ticks a wave lasts
 * (Audio::Sound.square_wave_ticks). */
static int32_t start_file_square_hz_ticks(int32_t hz) {
  double wave = (double)RG_SQUARE_LONGEST_WAVE - ((double)RG_SQUARE_CLOCK_HZ / (hz / 16.0));
  /* Rounded half away from nought, as Ruby's round is; a negative number is kept at nought anyway. */
  int32_t kept = wave < 0 ? 0 : wave > RG_SQUARE_LONGEST_WAVE - 1 ? RG_SQUARE_LONGEST_WAVE - 1 : (int32_t)(wave + 0.5);
  if (kept > RG_SQUARE_LONGEST_WAVE - 1) kept = RG_SQUARE_LONGEST_WAVE - 1;
  return RG_SQUARE_LONGEST_WAVE - kept;
}

/* The fourth number of a note on a voice of the console's at +hz+ 16ths of a hertz: a square's, or a hit's. */
static int32_t start_file_hz_ticks(const int32_t *hz_rules, int32_t hz) {
  return hz_rules[0] == RG_HZ_SQUARE ? start_file_square_hz_ticks(hz) : start_file_noise_hz_ticks(hz_rules, hz);
}

/* A recorded note at +hz+ 16ths of a hertz on instrument list +list+, written into row +row+ of
 * +note_sounds+: the list's row at key 60 with a step of its own, IR::Mixing.step's sum in its
 * order with the recording's rate, from the file where it is read there (at least 1). */
static void start_file_hz_row(int32_t *note_sounds, int32_t row, const int32_t *hz_rules, int32_t list, int32_t hz) {
  const int32_t *entry = hz_rules + 5 + (list * RG_HZ_LIST_NUMBERS);
  double mix_rate = start_file_double(hz_rules[1], hz_rules[2]), rate;
  if (entry[1]) {
    uint32_t number = rg_start_file_number(entry[2], entry[3], entry[4]);
    int64_t read = !entry[5] ? (int64_t)number : entry[3] == 1 ? (int64_t)(int8_t)number
                 : entry[3] == 2 ? (int64_t)(int16_t)number : (int64_t)(int32_t)number;
    rate = (double)(read < 1 ? 1 : read);
  } else {
    rate = start_file_double(entry[2], entry[3]);
  }
  double ratio = (hz / 16.0) / start_file_double(entry[6], entry[7]);
  double step = ((rate / mix_rate) * ratio) * 65536.0;
  int32_t *into = note_sounds + 1 + (row * RG_NOTE_SOUND_NUMBERS);
  memcpy(into, note_sounds + 1 + (entry[0] * RG_NOTE_SOUND_NUMBERS), sizeof *into * RG_NOTE_SOUND_NUMBERS);
  into[1] = step >= 2147483647.0 ? INT32_MAX : step < 1.0 ? 1 : (int32_t)(step + 0.5);
}

static int32_t start_file_record_tick(int32_t records_at, int32_t record_bytes, int32_t record) {
  return (int32_t)rg_start_file_number(records_at + (record * record_bytes), 2, 0);
}

/* The speaker a shade of 64ths from the middle plays from on a voice that only switches between
 * them (Audio::Pan.side_of): 1 the left, 2 the right, 0 both. */
static int32_t start_file_shade_side(int32_t shade) {
  int32_t left = shade < 0 ? RG_NOTE_SHADE_WHOLE : RG_NOTE_SHADE_WHOLE - shade;
  int32_t right = shade > 0 ? RG_NOTE_SHADE_WHOLE : RG_NOTE_SHADE_WHOLE + shade;
  if (left >= right * 2) return 1;
  if (right >= left * 2) return 2;
  return 0;
}

/* The side code of a shade: the three speakers' own where it is one of them, so a shade and the
 * speaker it is are one event alike (Audio::Pan.shade). */
static int32_t start_file_shade_code(int32_t shade) {
  if (shade == 0) return 0;
  if (shade == -RG_NOTE_SHADE_WHOLE) return 1;
  if (shade == RG_NOTE_SHADE_WHOLE) return 2;
  return RG_NOTE_SHADE_CODES + shade;
}

/* Whether a slide byte names a slide: none, or a wait and a shift of one or more each. */
static int32_t start_file_slide_named(int32_t slide) {
  return slide == 0 || (slide <= RG_NOTE_MOST_SLIDE && (slide >> 4) > 0 && (slide & 7) > 0);
}

/* A voiced +record+'s settings into +event+, those the part takes (+takes+, the bits of
 * RG_NAMES_) and in range, on a note that is no rest (IR::StartFile.voice_settings_of). */
static void start_file_event_voice(start_file_event *event, const uint8_t *record, int32_t takes, int32_t wave_count) {
  int32_t all_names = record[20] | (record[21] << 8), names = all_names & takes;
  int32_t pitch = record[12] | (record[13] << 8), vibrato = record[16] | (record[17] << 8);
  int32_t shade = (int32_t)(int8_t)record[19];
  if ((names & RG_NAMES_PITCH) && pitch <= RG_NOTE_MOST_PITCH) event->pitch = pitch, event->key = 0;
  if ((names & RG_NAMES_FADE) && record[14] <= RG_NOTE_MOST_FADE) event->fade = record[14];
  if (names & RG_NAMES_DUTY) event->duty = record[15];
  if (names & RG_NAMES_VIBRATO) event->vibrato = (vibrato & 0xF) == 0 ? 0 : vibrato | ((all_names & RG_NAMES_CARRIES) ? 1 << 16 : 0);
  if ((names & RG_NAMES_SLIDE) && start_file_slide_named(record[18])) event->slide = record[18];
  if ((names & RG_NAMES_SHADE) && shade >= -RG_NOTE_SHADE_WHOLE && shade <= RG_NOTE_SHADE_WHOLE) event->side = start_file_shade_code(shade);
  int32_t hz = record[22] | (record[23] << 8) | (record[24] << 16);
  /* A noise clock is played in place of a pitch between keys. */
  if ((names & RG_NAMES_HZ) && event->clock < 0 && hz >= 1 && hz <= RG_NOTE_MOST_HZ) event->hz = hz, event->key = 0;
  /* It carries on the note sounding, at its own volume or the part's (rg_music_fill_notes gives it the
   * recording that note struck). */
  if (names & RG_NAMES_GLIDES) event->glides = 1;
  if ((names & RG_NAMES_METALLIC) && record[25] <= RG_NOTE_MOST_METALLIC) event->metallic = record[25];
  /* A wave the part does not name is the part's own. */
  if ((names & RG_NAMES_WAVE) && record[26] < wave_count) event->wave = record[26];
}

/* A voiced record's fall into +event+, where the record names one the part takes and it is in range. A tick's
 * time is rounded to the nearest 256th of a frame, a half up, as Audio::NoteFall.in_frames rounds it. The first drop is
 * counted from the note's own frame, not its exact time: the time of the tick it falls on, less the note's frame. */
/* The nearest linear volume to each attenuation (Audio::NoteFall::NEAREST_VOLUME). */
static const int32_t start_file_nearest_volume[16] = {15, 12, 9, 8, 6, 5, 4, 3, 2, 2, 2, 1, 1, 1, 1, 0};

/* The 256ths of a frame from tick 0 to +tick+, over the rules' denominator: each stretch of one
 * tempo's ticks before it, at its numerator. */
static int64_t start_file_fall_time(const int32_t *fall, int64_t tick) {
  const int32_t *stretch = fall + RG_FALL_RULES;
  int64_t time = 0;
  for (int32_t i = 0; i < fall[3]; i++) {
    int64_t from = stretch[2 * i];
    int64_t to = (i + 1 < fall[3] && stretch[2 * (i + 1)] < tick) ? stretch[2 * (i + 1)] : tick;
    if (to > from) time += (to - from) * stretch[(2 * i) + 1];
  }
  return time;
}

/* +time+ over +denominator+, to the nearest whole 256th. */
static int32_t start_file_fall_round(int64_t time, int64_t denominator) {
  return (int32_t)(((2 * time) + denominator) / (2 * denominator));
}

static void start_file_event_fall(start_file_event *event, const uint8_t *record, int32_t takes, const int32_t *rules) {
  int32_t names = (record[20] | (record[21] << 8)) & takes;
  int32_t steps = record[27], every = record[28] | (record[29] << 8), after = record[30] | (record[31] << 8);
  /* A record that names an attenuation sounds at the nearest linear volume, whatever its volume byte says. */
  if ((names & RG_NAMES_ATTENUATION) && record[11] <= RG_NOTE_MOST_ATTENUATION) {
    event->attenuation = record[11];
    event->volume = start_file_nearest_volume[record[11]];
  }
  if ((names & RG_NAMES_FALL) && steps >= 1 && steps <= RG_NOTE_MOST_FALL_STEPS && every >= 1) {
    const int32_t *fall = start_file_fall_rules(rules);
    int64_t tick = record[0] | (record[1] << 8), denominator = fall[2];
    int64_t first = start_file_fall_time(fall, tick + after);
    int32_t from_tick = fall[1];
    event->fall_steps = steps;
    event->fall_after = from_tick ? start_file_fall_round(first - start_file_fall_time(fall, tick), denominator)
                                  : start_file_fall_round(first, denominator) - (256 * event->frame);
    event->fall_every = start_file_fall_round(start_file_fall_time(fall, tick + after + every) - first, denominator);
  }
}

/* A note's fifth and sixth numbers with +event+'s own settings in their places, and a note whose
 * slide and vibrato both move holding its pitch still for the vibrato (IR::StartFile::Notes). A
 * hit's rattle and a wave note's waveform come from +waves+ (start_file_wave_rules). */
static void start_file_voice_numbers(int32_t *flags, int32_t *shapes, const start_file_event *event, const int32_t *waves) {
  int32_t f = *flags, s = *shapes;
  const int32_t *noise_bits = waves + 1 + waves[0]; /* when it rattles, then when not */
  if (event->metallic >= 0) s |= HAS_NOISE_BITS | (noise_bits[event->metallic ? 0 : 1] << NOISE_BITS_AT);
  if (event->wave >= 0) s |= HAS_WAVE | (waves[1 + event->wave] << WAVE_AT);
  if (event->fade >= 0) f = (f & ~RG_FLAG_FADE_BITS) | RG_FLAG_HAS_FADE | event->fade;
  if (event->slide >= 0) f = (f & ~RG_FLAG_SLIDE_BITS) | RG_FLAG_HAS_SLIDE | (event->slide << RG_FLAG_SLIDE_AT);
  if (event->vibrato >= 0) {
    f = (f & ~(RG_FLAG_HAS_VIBRATO | (0xFFFF << RG_FLAG_VIBRATO_AT))) | RG_FLAG_HAS_VIBRATO | ((event->vibrato & 0xFFFF) << RG_FLAG_VIBRATO_AT);
    s = (s & ~RG_SHAPE_CARRIES) | ((event->vibrato >> 16) ? RG_SHAPE_CARRIES : 0);
  }
  if (event->duty >= 0) s = (s & ~RG_SHAPE_DUTY_BITS) | RG_SHAPE_HAS_DUTY | event->duty;
  int32_t slides = (f & RG_FLAG_HAS_SLIDE) && ((f >> RG_FLAG_SLIDE_AT) & 0x7F) != 0;
  int32_t wobbles = (f & RG_FLAG_HAS_VIBRATO) && ((f >> RG_FLAG_VIBRATO_AT) & 0xF) != 0;
  if (slides && wobbles) {
    f &= ~(0xFFFF << RG_FLAG_VIBRATO_AT);
    s &= ~RG_SHAPE_CARRIES;
  }
  *flags = f, *shapes = s;
}

/* +event+ after the +made+ already in +events+: the later of two on one frame is kept, and none
 * is kept on a frame at or past the song's end. Hands back how many there are now. */
static int32_t start_file_keep_event(start_file_event *events, int32_t made, start_file_event event, int32_t total_frames) {
  if (event.frame >= total_frames) return made;
  if (made > 0 && events[made - 1].frame == event.frame) {
    events[made - 1] = event;
    return made;
  }
  events[made] = event;
  return made + 1;
}

/* +event+ as a note's six numbers, at +into+. */
static void start_file_write_note(int32_t *into, const start_file_event *event, const int32_t *rules) {
  const int32_t *heard = rules + RG_NOTES_HEADER_NUMBERS;
  const int32_t *pitches = heard + RG_NOTE_VOLUMES + 1 + rules[RG_NOTES_INSTRUMENTS];
  const int32_t *lasts = pitches + RG_NOTE_KEYS;
  const int32_t *clock_pitches = lasts + ((rules[RG_NOTES_RECORDED] ? rules[RG_NOTES_INSTRUMENTS] + 1 : 1) * RG_NOTE_KEYS);
  const int32_t *clock_lasts = clock_pitches + rules[RG_NOTES_CLOCKS];
  /* A voiced part's rules: the settings it takes, how many pitch numbers, their pitches and lasts. */
  const int32_t *voiced = clock_lasts + rules[RG_NOTES_CLOCKS];
  /* Only a voiced part's rules go on past the clocks. */
  int32_t numbers = rules[RG_NOTES_RECORD_BYTES] == RG_NOTE_VOICED_BYTES ? voiced[1] : 0;
  const int32_t *number_pitches = voiced + 2, *number_lasts = number_pitches + numbers;
  int32_t rest = event->key < 0, clocked = event->clock >= 0, numbered = event->pitch >= 0, between = event->hz >= 0;
  into[0] = event->frame;
  into[1] = rest      ? 0
            : clocked  ? clock_pitches[event->clock]
            : numbered ? number_pitches[event->pitch]
            : between  ? -event->hz - 1 /* SoundLog#pitch_of */
                       : pitches[event->key];
  into[2] = event->volume <= RG_NOTE_VOLUMES ? heard[event->volume] : event->volume - RG_NOTE_VOLUMES - 1;
  into[3] = rest       ? rules[RG_NOTES_REST_LAST]
            : clocked  ? clock_lasts[event->clock]
            : numbered ? number_lasts[event->pitch]
            : between  ? (rules[RG_NOTES_RECORDED] ? event->row : start_file_hz_ticks(start_file_hz_rules(rules), event->hz))
            : (!rules[RG_NOTES_RECORDED] && event->recording >= 0) ? event->recording /* an FM note's own patch */
                       : lasts[(event->instrument * RG_NOTE_KEYS) + event->key];
  int32_t side = event->side >= RG_NOTE_SHADE_CODES - RG_NOTE_SHADE_WHOLE ? start_file_shade_side(event->side - RG_NOTE_SHADE_CODES)
                                                                         : event->side;
  into[4] = rest ? 0 : side < RG_NOTE_SIDES ? rules[RG_NOTES_SIDE_FLAGS + side] : rules[RG_NOTES_FLAGS];
  into[5] = rest ? 0 : rules[RG_NOTES_SHAPES];
  if (!rest && rules[RG_NOTES_RECORD_BYTES] == RG_NOTE_VOICED_BYTES) start_file_voice_numbers(&into[4], &into[5], event, start_file_wave_rules(rules));
  if (!rest && (event->fall_steps || event->attenuation >= 0)) into[5] |= HAS_FALL | ((uint32_t)event->fall_row << FALL_AT);
  if (!rest && event->glides) into[5] |= GLIDES | (event->volume == RG_NOTE_VOLUMES ? GLIDE_KEEPS_LOUDNESS : 0);
}

/* The speaker an event names from a record's pan byte: one of the three on a part that does not
 * play a recording, else the part's own (Original::PackNote). */
static int32_t start_file_event_side(int32_t pan, int32_t recorded) {
  return !recorded && pan < RG_NOTE_SIDES ? pan : RG_NOTE_SIDES;
}

/* The noise clock an event plays from a record's byte: the byte where the part takes that many
 * clocks and the note is no rest, else -1 for its key. */
static int32_t start_file_event_clock(int32_t clock, int32_t key, int32_t clocks) {
  return key >= 0 && clock < clocks ? clock : -1;
}

/* The volume of an event (start_file_event) from a record's +volume+ and +loudness+: a loudness on a
 * part that plays a recording, held to the recording's size, else the volume, the part's own past
 * 15. A loudness of none or all of the recording is the volume 0 or 15, which it is, so it compares
 * equal to that volume as the interpreter's numbers do. */
static int32_t start_file_event_volume(int32_t volume, int32_t loudness, int32_t recorded) {
  if (recorded && loudness != RG_NOTE_NO_LOUDNESS) {
    if (loudness >= RG_NOTE_FULL_LOUDNESS) return RG_NOTE_VOLUMES - 1;
    return loudness == 0 ? 0 : RG_NOTE_VOLUMES + 1 + loudness;
  }
  return volume < RG_NOTE_VOLUMES ? volume : RG_NOTE_VOLUMES;
}

void rg_music_fill_notes(int32_t *music, int32_t *note_sounds, const int32_t *rules, const int32_t *tick_frames) {
  int32_t ticks = rules[RG_NOTES_TICKS], records_at = rules[RG_NOTES_RECORDS_AT];
  int32_t total_frames = music[rules[RG_NOTES_SONG_AT]], loop_frame = music[rules[RG_NOTES_SONG_AT] + 1];
  /* A song the file says plays once (rg_music_fill_song_length) does not come round. */
  int32_t comes_round = rules[RG_NOTES_COMES_ROUND] && !music[rules[RG_NOTES_SONG_AT] + 2];
  /* A part that loops on its own comes round at its own frame, to its own: the two numbers before its notes' room. */
  const int32_t *own_loop = music + rules[RG_NOTES_AT] - 5;
  if (own_loop[0] > 0) {
    total_frames = own_loop[0];
    loop_frame = own_loop[1];
    comes_round = 1;
  }
  int32_t instruments = rules[RG_NOTES_INSTRUMENTS], record_bytes = rules[RG_NOTES_RECORD_BYTES];
  const int32_t *same_recording = rules + RG_NOTES_HEADER_NUMBERS + RG_NOTE_VOLUMES + 1;
  const int32_t *clock_pitches = same_recording + instruments + RG_NOTE_KEYS + ((rules[RG_NOTES_RECORDED] ? instruments + 1 : 1) * RG_NOTE_KEYS);
  int32_t takes = record_bytes == RG_NOTE_VOICED_BYTES ? clock_pitches[2 * rules[RG_NOTES_CLOCKS]] : 0;
  const start_file_event rest_of_part = {0, -1, 0, -1, RG_NOTE_VOLUMES, RG_NOTE_SIDES, -1, -1, -1, -1, -1, -1, -1, -1, 0, -1, -1, 0, 0, 0, 0, -1};
  const int32_t *hz_rules = takes ? start_file_hz_rules(rules) : NULL;

  /* The records before the one that ends the part, in the order of their ticks; those on one
   * tick stay in the file's order. */
  int32_t records = 0;
  while (records < rules[RG_NOTES_RECORDS] && start_file_record_tick(records_at, record_bytes, records) != RG_NOTE_ENDS_PART) records++;
  int32_t *order = malloc(sizeof *order * (size_t)(records + 1));
  start_file_event *events = malloc(sizeof *events * (size_t)((records * 2) + 1));
  if (!order || !events) rg_fault("there is no room to read the %d notes of a song's part", (int)records);
  for (int32_t i = 0; i < records; i++) {
    int32_t at = i;
    while (at > 0 && start_file_record_tick(records_at, record_bytes, order[at - 1]) > start_file_record_tick(records_at, record_bytes, i)) {
      order[at] = order[at - 1];
      at--;
    }
    order[at] = i;
  }

  /* Each record is an event, and a rest where its length runs out, unless the next has begun. A glide
   * reads the recording the note before it struck (IR::Tunes.struck_instrument). */
  int32_t made = 0, struck_instrument = 0, struck_recording = -1;
  for (int32_t n = 0; n < records; n++) {
    const uint8_t *record = rg_start_file_bytes() + records_at + (order[n] * record_bytes);
    int32_t tick = record[0] | (record[1] << 8), length = record[2] | (record[3] << 8);
    /* A note that plays a noise clock has no key, so its key is 0 whatever the record names: two
     * such notes are the same pitch exactly when their clocks are. */
    int32_t named = record[5] < instruments, key = record[4] < RG_NOTE_KEYS ? record[4] : -1;
    int32_t clock = start_file_event_clock(record[10], key, rules[RG_NOTES_CLOCKS]);
    start_file_event event = {tick < ticks ? tick_frames[tick] : total_frames, clock >= 0 ? 0 : key,
                              named ? record[5] + 1 : 0, named ? same_recording[record[5]] : -1,
                              start_file_event_volume(record[6], record[8] | (record[9] << 8), rules[RG_NOTES_RECORDED]),
                              start_file_event_side(record[7], rules[RG_NOTES_RECORDED]), clock, -1, -1, -1, -1, -1, -1, -1, 0, -1, -1, 0, 0, 0, 0, -1};
    if (takes && key >= 0) {
      start_file_event_voice(&event, record, takes, start_file_wave_rules(rules)[0]);
      start_file_event_fall(&event, record, takes, rules);
    }
    /* A note that falls has a row of note_sounds of its own, one for each record. */
    if (event.fall_steps || event.attenuation >= 0) {
      event.fall_row = start_file_fall_rules(rules)[0] + order[n];
      int32_t *row = &note_sounds[1 + (event.fall_row * RG_NOTE_SOUND_NUMBERS)];
      row[0] = event.fall_steps, row[1] = event.fall_after, row[2] = event.fall_steps ? event.fall_every : 1, row[3] = event.attenuation + 1;
    }
    if (event.glides) {
      event.instrument = struck_instrument, event.recording = struck_recording;
    } else if (key >= 0) {
      struck_instrument = event.instrument, struck_recording = event.recording;
    }
    /* A recorded note between keys has a row of its own, one for each record. */
    if (event.hz >= 0 && hz_rules[0] == RG_HZ_RECORDED) {
      event.row = hz_rules[3] + order[n];
      start_file_hz_row(note_sounds, event.row, hz_rules, event.instrument, event.hz);
    }
    made = start_file_keep_event(events, made, event, total_frames);
    int32_t ends = tick + length;
    if (length > 0 && !(n + 1 < records && start_file_record_tick(records_at, record_bytes, order[n + 1]) <= ends)) {
      start_file_event rest = rest_of_part;
      rest.frame = ends < ticks ? tick_frames[ends] : total_frames;
      made = start_file_keep_event(events, made, rest, total_frames);
    }
  }

  /* What the part is doing at the loop frame, for a song that comes round (IR::Tunes.loop_passes):
   * a part with a note starting there needs nothing; one silent there and sounding at the end is
   * silenced there; one holding a note across it sounds that note again there every time after
   * the first, unless the song ends on the same note. */
  int32_t split = 0, silence = 0, strike = 0;
  if (comes_round) {
    while (split < made && events[split].frame < loop_frame) split++;
    if (!(split < made && events[split].frame == loop_frame)) {
      const start_file_event *held = split > 0 ? &events[split - 1] : NULL;
      const start_file_event *ending = made > 0 ? &events[made - 1] : NULL;
      if (!(held && held->key >= 0)) silence = ending && ending->key >= 0;
      else strike = !(ending->key == held->key && ending->recording == held->recording && ending->volume == held->volume &&
                      ending->side == held->side && ending->clock == held->clock && ending->pitch == held->pitch &&
                      ending->fade == held->fade && ending->duty == held->duty && ending->vibrato == held->vibrato &&
                      ending->slide == held->slide && ending->hz == held->hz && ending->glides == held->glides &&
                      ending->metallic == held->metallic && ending->wave == held->wave &&
                      ending->fall_steps == held->fall_steps && ending->fall_after == held->fall_after && ending->fall_every == held->fall_every &&
                      ending->attenuation == held->attenuation);
    }
  }

  int32_t *first = music + rules[RG_NOTES_AT];
  int32_t *again = first + (rules[RG_NOTES_FIRST_ROOM] * RG_NOTE_NUMBERS);
  start_file_event at_loop = strike ? events[split - 1] : rest_of_part;
  at_loop.frame = loop_frame;
  for (int32_t i = 0; i < split; i++, first += RG_NOTE_NUMBERS) start_file_write_note(first, &events[i], rules);
  if (silence) {
    start_file_write_note(first, &at_loop, rules);
    first += RG_NOTE_NUMBERS;
  }
  if (silence || strike) {
    start_file_write_note(again, &at_loop, rules);
    again += RG_NOTE_NUMBERS;
  }
  for (int32_t i = split; i < made; i++, first += RG_NOTE_NUMBERS) {
    start_file_write_note(first, &events[i], rules);
    if (comes_round) {
      start_file_write_note(again, &events[i], rules);
      again += RG_NOTE_NUMBERS;
    }
  }
  free(order);
  free(events);
}

/* --- a song's length in the file (rg_music.h, rg_music_fill_song_length) --- */

enum {
  RG_LENGTH_SONG_AT = 0,
  RG_LENGTH_TICKS = 1,
  RG_LENGTH_LONGEST = 2,
  RG_LENGTH_LENGTH = 3, /* 1 where the length is in the file, then its four numbers */
  RG_LENGTH_LOOP = 8,   /* 1 where the loop tick is in the file, then its four numbers */
};

/* The tick a number of the file names: +where+ is where it is, how many bytes, 1 for the high
 * byte first, and 1 where it can be below zero, which is tick 0. */
static int32_t start_file_tick(const int32_t *where) {
  uint32_t number = rg_start_file_number(where[0], where[1], where[2]);
  int64_t tick = (int64_t)number;
  if (where[3]) tick = where[1] == 1 ? (int8_t)number : where[1] == 2 ? (int16_t)number : (int32_t)number;
  return tick < 0 ? 0 : tick > INT32_MAX ? INT32_MAX : (int32_t)tick;
}

/* Whether the number of the file at +where+ (as start_file_tick reads it) has all its bits set. */
static bool start_file_every_bit_set(const int32_t *where) {
  uint32_t number = rg_start_file_number(where[0], where[1], where[2]);
  uint32_t every_bit = where[1] >= 4 ? 0xFFFFFFFFu : (1u << (8 * where[1])) - 1;
  return number == every_bit;
}

void rg_music_fill_song_length(int32_t *music, const int32_t *rules, const int32_t *tick_frames) {
  int32_t *song = music + rules[RG_LENGTH_SONG_AT];
  int32_t ticks = rules[RG_LENGTH_TICKS], longest = rules[RG_LENGTH_LONGEST];
  int32_t total = song[0], loop = song[1];
  if (rules[RG_LENGTH_LENGTH]) {
    int32_t tick = start_file_tick(rules + RG_LENGTH_LENGTH + 1);
    total = tick < ticks ? tick_frames[tick] : longest;
    if (total < 1) total = 1;
    if (total > longest) total = longest;
  }
  if (rules[RG_LENGTH_LOOP]) {
    const int32_t *where = rules + RG_LENGTH_LOOP + 1;
    if (start_file_every_bit_set(where)) {
      /* No loop (IR::StartFile.no_loop?): the song plays once. */
      loop = 0;
      song[2] = 1;
    } else {
      int32_t tick = start_file_tick(where);
      loop = tick < ticks ? tick_frames[tick] : longest;
    }
  }
  song[0] = total;
  song[1] = loop < total ? loop : 0;
}

/* --- a part's wave in the file (rg_music.h, rg_music_fill_wave) --- */

enum { RG_WAVE_FILL_BYTES = 16, RG_WAVE_FILL_STEPS = 32 };

void rg_music_fill_wave(int32_t *waveforms, int32_t which, int32_t at) {
  const uint8_t *bytes = rg_start_file_bytes() + at;
  int32_t *steps = waveforms + 1 + (which * RG_WAVE_FILL_STEPS);
  for (int32_t i = 0; i < RG_WAVE_FILL_BYTES; i++) {
    steps[2 * i] = bytes[i] >> 4;
    steps[(2 * i) + 1] = bytes[i] & 0xF;
  }
}
