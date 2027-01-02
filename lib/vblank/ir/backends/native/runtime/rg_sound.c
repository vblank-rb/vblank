/*
 * The console's four voices, the sounds the game makes itself and the sound log (see rg_sound.h).
 *
 * The music player (the music runtime feature) and the mixer of recordings (the mix runtime
 * feature) are not here: a game that plays no tune or no recording is built without them. They are
 * joined into this file at its end (see the hooks below), and this file calls them only through
 * those hooks.
 *
 * The voices. The console has four of its own, and every rule below is the console's
 * (Audio::Sound has them in one place for every backend, and the lowering writes the numbers
 * here from there).
 *
 * Two play a square wave: a wave that is high for part of its length and low for the rest.
 *
 *   - its pitch is how many ticks of a 131,072-a-second clock one wave lasts, a whole number;
 *   - its tone is how many eighths of the wave are high — half is full and hollow, less is
 *     thinner and brighter;
 *   - its loudness is 0 to 15, and a note that fades loses one of those every so many 64ths of a
 *     second until it is silent.
 *
 * One loops a WAVEFORM: 32 steps of 0 to 15, played one after another and round again, which
 * can be any shape — a triangle, a sine, a pulse of the game's own.
 *
 *   - its pitch is how many ticks of a 65,536-a-second clock all 32 steps last;
 *   - its loudness is one of five: so many quarters of each step, none to all four, with what
 *     does not divide dropped. It does not fade; it plays until it is told otherwise.
 *
 * There is one waveform in the voice at a time. A `wave` puts its own there, and so does a tune
 * with a part on this voice, as it starts. `stop_wave` switches the voice off, and it then stays
 * silent whatever notes it is given until one of those two switches it on again.
 *
 * One makes a hiss: a row of bits shuffled along a place at a time, the voice high or low by the
 * bit that falls off the end.
 *
 *   - its pitch is how many ticks of a 524,288-a-second clock one step lasts — fast is a thin
 *     high hiss, slow a rumble;
 *   - its tone is how many bits are in the row: fifteen is a plain hiss, and seven comes round
 *     so soon it is heard as a rattle;
 *   - its loudness is 0 to 15 and fades the way a square voice's does.
 *
 * A song's first square part plays on the first voice and its second on the second, and a note
 * there holds until the next one. A beep plays on the second voice and fades. So a song with two
 * square parts and a beep share that voice, and whichever was started last is what it plays — as
 * on the console. The wave voice is shared the same way by a song's wave part and the game's
 * `wave`, and the noise voice by a song's drums and the game's `noise`.
 *
 * What the lowering writes for the voices, all whole numbers.
 *
 * rg_game_sound_rules: the ticks a second of the square voices' clock, the wave voice's and the
 * noise voice's; how many times a second the console hands its voices on to the speaker; then
 * the numbers only the music player reads: the music volume a part sounds at in full and how far
 * to shift back down by it (IR::Tunes::FULL_LEVEL and LEVEL_SHIFT); sixteen numbers, the wave
 * voice's loudness in quarters for each volume from 0 to 15; and the part of a rank that is a
 * sound effect's order (IR::Tunes::ORDER_MASK), nought for the song; the 256ths of a 64th of
 * a second a frame lasts (IR::Tunes::COUNTED_A_FRAME); and the main volume the game named, in
 * 127ths, or -1 for none (Program#main_volume).
 *
 * rg_game_waveforms: how many waveforms there are, then 32 steps for each.
 *
 * rg_game_beeps: how many beeps there are, then four numbers a beep — the ticks one wave lasts,
 * eighths high, the volume it starts at, and the 64ths of a second it holds each step of volume
 * as it fades (0 never fades).
 *
 * rg_game_waves: how many different things the game tells the wave voice to play, then three
 * numbers each — which waveform, the ticks one wave lasts, and its loudness in quarters.
 *
 * rg_game_hits: how many different hits the game makes on the noise voice, then four numbers
 * each — the ticks one step of the hiss lasts, the bits in its row, the volume it starts at, and
 * the 64ths of a second it holds each step of volume as it fades.
 */
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rg_sound.h"
#include "rg_driver.h"
#include "rg_state.h"
#include "rg_runtime.h"
#include "rg_console.h"

#define NUMBERS_PER_BEEP 4
#define NUMBERS_PER_WAVE 3
#define NUMBERS_PER_HIT 4
#define BEEP_VOICE 2
#define WAVE_STEPS 32
#define VOLUMES 16

/* A note's fade (Audio::NoteFade#bits): the 64ths of a second a step lasts, and set when it swells. */
#define FADE_STEP_BITS 7
#define FADE_UP 8

/* A square note's slide (Audio::PitchSlide#bits): set when it slides down, the shift, and the
 * 128ths of a second a step waits, above them, in three bits. The first square voice keeps its
 * pitch as a count that climbs as the note gets higher: this less the ticks a wave lasts. */
#define SLIDE_DOWN 8
#define SLIDE_SHIFT_BITS 7
#define SLIDE_EVERY_AT 4
#define SLIDE_EVERY_BITS 7
#define PITCH_COUNT_TOP 2048

/* The speaker a voice plays from (Audio::Pan.bits_of): the left alone, the right alone, or nought
 * for both. */
#define PAN_LEFT 1
#define PAN_RIGHT 2

/* Where things are in rg_game_sound_rules (see the layout above). */
#define SQUARE_CLOCK_HZ (rg_game_sound_rules[0])
#define WAVE_CLOCK_HZ (rg_game_sound_rules[1])
#define NOISE_CLOCK_HZ (rg_game_sound_rules[2])
#define OUTPUT_HZ (rg_game_sound_rules[3])
/* The main volume the game named for all its sound, in 127ths of the loudest, or -1 for none: the
 * last of the rules, after the wave voice's sixteen loudnesses and the two numbers past them. */
#define MAIN_VOLUME (rg_game_sound_rules[6 + VOLUMES + 2])
#define MAIN_VOLUME_LOUDEST 127

/* --- the hooks a sound feature takes ---
 *
 * The music player and the mixer are runtime features (backends/runtime_features/), and the build
 * includes them at the END of this file only for a game that plays a tune or a recording, so they
 * read this file's own voices. This file calls them only through these, which the same included
 * file defines (RuntimeFeatures::HOOKS says what each is for). A hook no feature takes does what
 * the sound does without one. */
static void rg_hook_sound_wakes_before_blank(void);              /* the pass is over: the wakes before its blank */
static void rg_hook_sound_frame(void);                           /* the frame begins */
static void rg_hook_sound_frame_ended(void);                     /* ...and what follows the tune's frame */
static void rg_hook_voice_taken_by_game(int32_t voice);          /* a beep, wave or stop_wave took a voice */
static int32_t rg_hook_own_voices_late(void);                    /* the game's own sound waits for the pass's end */
static void rg_hook_own_chip_heard(int32_t which);               /* a chip sound's play or stop is heard */
static void rg_hook_voice_lent(int32_t voice);                   /* a chip sound's play borrows a tune's voice */
static void rg_hook_voice_returned(int32_t voice);               /* ...and gives it back */
static int32_t rg_hook_mixed_slice(const int32_t **samples);     /* the newest mixed slice, or 0 for none */
static int32_t rg_hook_mixed_sample_shift(void);                 /* ...and how far the speaker takes it down */
static inline void rg_hook_recordings_told(void);               /* the chip told what each mixer voice plays */
static void rg_hook_moment_printed(void);                        /* a windowless run prints a moment */
static void rg_hook_visit_sound_state(void);                     /* the state image visits each feature's fields */

/* What the sound chip of a console whose voices read sound memory is told beside the voices (rg_spu.c,
 * joined in below them): a voice struck by a song's note or by the game's own beep, hit or wave, the
 * waveform the wave voice holds, and a square note started, whose slide counts from there. Every
 * console's build keeps them, and only such a console's plays them. */
static inline void voice_struck(int32_t voice);
static inline void game_voice_struck(int32_t voice);
static inline void game_voice_let_go(int32_t voice);
static inline void spu_waveform_put_in(int32_t which);
static inline void spu_slide_started(int32_t voice);

/* How much one step of loudness moves the speaker (rg_console.h). On most consoles two voices at
 * their loudest then swing through half of what a sample can hold, and all four can ask for more
 * than a sample holds, and the sum is then held at the end of what it can (see
 * rg_sound_render_frame). */
#define STEP_SIZE RG_VOICE_STEP

/* How much one step of the mixer's byte moves the speaker: on most consoles its loudest, 127, is about
 * half of what a sample holds, as two console voices at their loudest are. */
#define MIX_STEP RG_RECORDING_STEP

/* Whether each speaker is heard through a capacitor (through_the_capacitor). Each voice is then the
 * level the chip makes, from nought up, and the capacitor centres the sum; with none, each voice is
 * centred by itself. */
#define HAS_CAPACITOR (RG_CHARGE_KEPT != 0)

/* A frame is RG_CONSOLE_TICKS_A_FRAME ticks of the console's clock (rg_console.h), as rg_sdl.c
 * has it. A frame's samples are that share of a second's, and the part of a sample left over is
 * carried to the next frame so no time is lost or made up. The clock is not a power of two on
 * every console, so the share is a division. */

/* --- a loudness that fades --- */

/* The chip steps every voice's volume envelope from one clock it keeps for all four voices, the
 * frame sequencer, which ticks 64 times a second whatever the voices are doing (Pan Docs, "Audio
 * details"). A note's envelope counts its steps in those ticks, so a note struck part way through
 * a tick has a first step that comes sooner than a whole step: a step of three ticks lasts three
 * ticks only from the second step on, and the first lasts two ticks and what is left of the one
 * the note was struck in.
 *
 * ### Where the ticks fall
 *
 * The emulator the sound is checked against (mGBA, gba/audio.c and gb/audio.c) schedules the
 * sequencer on a grid of 32,768 console clocks counted from power-on, and turning the sound on
 * starts the sequencer's eight-step count at its next grid point. The envelope is clocked on the
 * last step, so its ticks are 262,144 clocks apart, the first one 7 grid steps (229,376 clocks)
 * after that grid point. So where the ticks fall against a game's passes depends on how long the
 * cartridge's setup took before it turned the sound on, and a console's note can last a tick
 * longer or shorter for it.
 *
 * A player has no power-on to match, so the first tick defaults to SEQUENCER_DEFAULT_FIRST_TICK:
 * 656 samples in, which is the phase of a game that turns its sound on in the last eighth of the
 * first envelope period, and as good as any boot. A check against the console reads the console's
 * own phase from its run and hands it over with rg_sound_start_sequencer_at, so the two compare
 * with no allowance for it. */
#define SEQUENCER_SAMPLES (RG_SOUND_RATE / 64)
#define SEQUENCER_DEFAULT_FIRST_TICK 656
static int32_t sequencer_left = SEQUENCER_DEFAULT_FIRST_TICK; /* samples until the sequencer's next tick */

/* The loudness of a square voice or the noise voice: 0 to 15 now, and how it fades — or swells,
 * which is the same counting the other way, one step up each time until it is at full. */
typedef struct {
  int32_t volume;       /* 0 to 15, now */
  int32_t hold_samples; /* samples it holds each step of volume for; 0 never fades */
  int32_t left;         /* samples until the next step */
  int32_t up;           /* 1 when it swells */
} fading_volume;

/* +fade+ is the voice's four bits of it (Audio::NoteFade#bits): the 64ths of a second each step
 * lasts, and 8 when it counts up. A fade that only ever counts down is its step alone.
 *
 * Where the voices read sound memory the fade is the program's runtime's work, counted a frame at a
 * time (rg_spu.c, spu_fade_a_frame): a step is then so many 256ths of a 64th of a second, counted
 * from nought. */
static fading_volume volume_from(int32_t volume, int32_t fade) {
  if (RG_VOICES_READ_SOUND_MEMORY) return (fading_volume){volume, (fade & FADE_STEP_BITS) * 256, 0, (fade & FADE_UP) != 0};
  int32_t hold = (fade & FADE_STEP_BITS) * RG_SOUND_RATE / 64;
  int32_t first_step = hold > 0 ? hold - SEQUENCER_SAMPLES + sequencer_left : hold;
  return (fading_volume){volume, hold, first_step, (fade & FADE_UP) != 0};
}

/* One sample has gone by. */
static void fade_one_sample(fading_volume *fading) {
  if (fading->hold_samples == 0 || --fading->left > 0) return;

  fading->left = fading->hold_samples;
  if (fading->up && fading->volume < VOLUMES - 1) fading->volume++;
  if (!fading->up && fading->volume > 0) fading->volume--;
}

/* Is the voice silent for good: at no volume, and not swelling out of it? */
static int32_t stays_silent(const fading_volume *fading) { return fading->volume == 0 && !fading->up; }

/* --- the square voices --- */

typedef struct {
  int32_t wave_ticks;      /* ticks one wave lasts; 0 when the voice has nothing to play */
  int32_t eighths_high;    /* how many eighths of the wave are high */
  fading_volume loudness;
  int32_t eighth;          /* which eighth of the wave it is in */
  int64_t eighth_progress; /* how far through that eighth, in ticks times samples a second */
  int32_t slide;           /* how its pitch slides (Audio::PitchSlide#bits); 0 holds it */
  int32_t slide_left;      /* ticks of the slide clock until the slide's next step */
  int32_t slid_ticks;      /* the wave a slide has moved it to, which it takes up at its next eighth */
} square_voice;

static square_voice squares[RG_SQUARE_VOICES];
static int32_t heard_only; /* a test listening to one voice: its number, or 0 for every voice */
static uint64_t sample_carry; /* the fraction of a sample left over from the last frame */

/* --- a pitch that slides --- */

/* The slide clock ticks 128 times a second, and a slide steps on every so many of its ticks — the
 * console's own clock, which a note does not start again. So a note's first step comes part way
 * into a tick, as early as the next one.
 *
 * It is the frame sequencer's own clock (mGBA, gb/audio.c, GBAudioUpdateFrame): the sweep steps on
 * the sequencer's counts 2 and 6, one grid step (an eighth of the envelope's period) before the
 * count 7 that steps the envelope, and every four grid steps from there. So its ticks fall on the
 * envelope ticks' grid, one grid step earlier (the sequencer's first tick says where those fall). */
#define SLIDE_TICK_SAMPLES (RG_SOUND_RATE / 128)
#define SLIDE_FIRST_TICK(sequencer_first) ((((sequencer_first) - SEQUENCER_SAMPLES / 8) % SLIDE_TICK_SAMPLES + SLIDE_TICK_SAMPLES) % SLIDE_TICK_SAMPLES)
static int32_t slide_clock = SLIDE_TICK_SAMPLES - SLIDE_FIRST_TICK(SEQUENCER_DEFAULT_FIRST_TICK); /* samples since the slide clock last ticked */

/* A run whose first sequencer tick falls +samples+ into it (1 to SEQUENCER_SAMPLES): the slide clock follows it. */
void rg_sound_start_sequencer_at(int32_t samples) {
  sequencer_left = samples;
  slide_clock = SLIDE_TICK_SAMPLES - SLIDE_FIRST_TICK(samples);
}

/* The ticks between two steps of a slide: so many 128ths of a second. */
static int32_t slide_step_ticks(int32_t slide) { return (slide >> SLIDE_EVERY_AT) & SLIDE_EVERY_BITS; }

/* Where a step of the slide takes the pitch. The first square voice keeps its pitch as a count that
 * climbs as the note gets higher — PITCH_COUNT_TOP less the ticks one wave lasts — and a step moves
 * the count by itself shifted right by the slide's shift, up or down. Past the top of the count
 * there is no pitch to play, and the voice switches itself off: that answers 0. */
static int32_t slid_wave_ticks(int32_t wave_ticks, int32_t slide) {
  int32_t count = PITCH_COUNT_TOP - wave_ticks, by = count >> (slide & SLIDE_SHIFT_BITS);
  int32_t next = slide & SLIDE_DOWN ? count - by : count + by;
  return next >= PITCH_COUNT_TOP ? 0 : PITCH_COUNT_TOP - next;
}

/* The voice looks one step ahead, as the console's does: as a note starts and after every step, it
 * works out the next step up, and a next step past the top switches it off then — so the highest
 * pitch a slide up reaches is never heard. A slide down never runs out. */
static int32_t slide_runs_out(int32_t wave_ticks, int32_t slide) {
  return (slide & SLIDE_SHIFT_BITS) != 0 && !(slide & SLIDE_DOWN) && slid_wave_ticks(wave_ticks, slide) == 0;
}

/* The slide clock has ticked, on a voice whose note slides. A slide with no shift steps without
 * moving. The voice takes a step's new pitch up as it starts its next eighth of a wave, as the chip
 * does: the eighth it is in runs out at the old one. Switching itself off is at once. */
static void slide_one_tick(square_voice *square) {
  if (slide_step_ticks(square->slide) == 0 || square->wave_ticks == 0 || --square->slide_left > 0) return;

  square->slide_left = slide_step_ticks(square->slide);
  if ((square->slide & SLIDE_SHIFT_BITS) == 0) return;

  square->slid_ticks = slid_wave_ticks(square->slid_ticks, square->slide);
  if (square->slid_ticks == 0 || slide_runs_out(square->slid_ticks, square->slide)) square->wave_ticks = 0;
}

/* A voice starts a note where it is in its wave, as the chip does in the emulator the cartridge is
 * checked in: starting a note again leaves its place in the wave alone. A game fading its music
 * starts every held note again each frame, and a voice that went back to the top of its wave each
 * time would break a wave every frame, heard as a rumble under the note. No ticks, or no volume, is
 * silence. +slide+ is how the note slides its pitch (0 holds it), which only a note on the first voice
 * has (Guardrails::Checks::SlideOffFirstSquare). */
static void square_start(int32_t voice, int32_t wave_ticks, int32_t eighths_high, int32_t volume, int32_t fade,
                         int32_t slide) {
  square_voice *square = &squares[voice - 1];
  square->wave_ticks = wave_ticks != 0 && slide_runs_out(wave_ticks, slide) ? 0 : wave_ticks;
  square->slid_ticks = wave_ticks;
  square->eighths_high = eighths_high;
  square->loudness = volume_from(volume, fade);
  square->slide = slide;
  square->slide_left = slide_step_ticks(slide);
  spu_slide_started(voice);
}

/* The console's own order of high and low through a wave, for each tone: which of the eight
 * parts are high. (It makes no difference to the ear where in the wave the high part falls.) */
static int32_t eighth_is_high(int32_t eighths_high, int32_t eighth) {
  switch (eighths_high) {
  case 1: return eighth == 7;
  case 2: return eighth == 0 || eighth == 7;
  case 4: return eighth == 0 || eighth >= 5;
  default: return eighth >= 1 && eighth <= 6;
  }
}

/* One sample of a voice. On a console with a capacitor it stands from nought up, as the chip makes
 * it, and the capacitor centres it. With none, high and low are set either side of nought by how
 * long each lasts, so a wave averages nought whatever its tone and starting or stopping one does not
 * jolt the speaker to one side. */
static int32_t square_sample(square_voice *square) {
  if (square->wave_ticks == 0 || stays_silent(&square->loudness)) return 0;

  int32_t high = eighth_is_high(square->eighths_high, square->eighth);
  int32_t loudest = STEP_SIZE * square->loudness.volume;
  int32_t sample = HAS_CAPACITOR ? (high ? loudest : 0) : loudest * (high ? 8 - square->eighths_high : -square->eighths_high) / 8;

  /* An eighth of a wave lasts wave_ticks / 8 ticks, and a sample lasts the clock's ticks a
   * second over the samples a second: kept as whole numbers by counting in ticks times samples
   * a second. */
  int64_t eighth_length = (int64_t)square->wave_ticks * RG_SOUND_RATE;
  square->eighth_progress += (int64_t)SQUARE_CLOCK_HZ * 8;
  while (square->eighth_progress >= eighth_length) {
    square->eighth_progress -= eighth_length;
    square->eighth = (square->eighth + 1) & 7;
    square->wave_ticks = square->slid_ticks;
    eighth_length = (int64_t)square->wave_ticks * RG_SOUND_RATE;
  }
  fade_one_sample(&square->loudness);
  return sample;
}

/* --- the wave voice --- */

typedef struct {
  int32_t steps[WAVE_STEPS]; /* the waveform it loops, each step 0 to 15 */
  int32_t switched_on;       /* off, it is silent whatever it is told to play */
  int32_t wave_ticks;        /* ticks all its steps last; 0 when the voice has nothing to play */
  int32_t quarters;          /* its loudness: how many quarters of each step it keeps, 0 to 4 */
  int32_t cut_sum;           /* every step at that loudness, added up */
  int32_t step;              /* which step it is on */
  int64_t step_progress;     /* how far through that step, in ticks times samples a second */
} wave_voice;

static wave_voice wave;
/* Which waveform a tune's note last put in the voice, or -1 once the game's own `wave` or
 * `stop_wave` has been there since (the music feature's wave_put_in). It is kept here because
 * wave_load, which every waveform goes in by, is. */
static int32_t loaded_waveform = -1;

/* A step at the voice's loudness: so many quarters of it, and what does not divide is dropped. */
static int32_t wave_step_cut(int32_t step) { return (step * wave.quarters) / 4; }

/* The voice's loudness is now +quarters+, whatever it is playing. */
static void wave_set_loudness(int32_t quarters) {
  wave.quarters = quarters;
  wave.cut_sum = 0;
  for (int32_t i = 0; i < WAVE_STEPS; i++) wave.cut_sum += wave_step_cut(wave.steps[i]);
}

/* Waveform number +which+ goes into the voice, which switches it on. It plays nothing until its
 * next note: putting a waveform in stops whatever the voice was playing. */
static void wave_load(int32_t which) {
  if (which < 0 || which >= rg_game_waveforms[0]) rg_fault("there is no waveform number %d", (int)which);
  const int32_t *steps = &rg_game_waveforms[1 + (which * WAVE_STEPS)];
  for (int32_t i = 0; i < WAVE_STEPS; i++) wave.steps[i] = steps[i];
  loaded_waveform = which;
  spu_waveform_put_in(which);
  wave.switched_on = 1;
  wave.wave_ticks = 0;
  wave_set_loudness(wave.quarters);
}

/* The voice starts a note from the top of its waveform — if it is switched on. */
static void wave_start(int32_t wave_ticks, int32_t quarters) {
  wave.wave_ticks = wave.switched_on ? wave_ticks : 0;
  wave.step = 0;
  wave.step_progress = 0;
  wave_set_loudness(quarters);
}

static void wave_switch_off(void) {
  wave.switched_on = 0;
  wave.wave_ticks = 0;
}

/* One sample of the voice. On a console with a capacitor each step stands from nought up. With
 * none, it is set either side of the middle of the whole waveform at this loudness, so a wave
 * averages nought whatever its shape, as a square voice's does. */
static int32_t wave_sample(void) {
  if (wave.wave_ticks == 0) return 0;

  int32_t level = wave_step_cut(wave.steps[wave.step]);
  int32_t sample = HAS_CAPACITOR ? STEP_SIZE * level : STEP_SIZE * ((WAVE_STEPS * level) - wave.cut_sum) / WAVE_STEPS;

  /* A step lasts wave_ticks / 32 ticks: counted, like a square voice's eighth, in ticks times
   * samples a second. */
  int64_t step_length = (int64_t)wave.wave_ticks * RG_SOUND_RATE;
  wave.step_progress += (int64_t)WAVE_CLOCK_HZ * WAVE_STEPS;
  while (wave.step_progress >= step_length) {
    wave.step_progress -= step_length;
    wave.step = (wave.step + 1) % WAVE_STEPS;
  }
  return sample;
}

/* --- the noise voice --- */

typedef struct {
  int32_t step_ticks;    /* ticks one step of the hiss lasts; 0 when the voice has nothing to play */
  int32_t bits;          /* how many bits are in the row */
  uint32_t row;          /* the row of bits */
  int32_t high;          /* which way the last bit to fall off left the voice */
  int32_t heard_high;    /* ...and which way it stood when the speaker was last handed it */
  int32_t held_sample;   /* what the last hit left on the speaker until this one's first step, or -1 for none */
  fading_volume loudness;
  int64_t row_progress;  /* how far through a step, in ticks times hand-overs a second */
  int64_t hand_progress; /* how far to the next hand-over, in hand-overs times samples a second */
} noise_voice;

static noise_voice hiss;

/* One step of the hiss: the bit at the end falls off and marks which way the voice stands, and
 * when it was set it is stirred back into the two places at the other end. That is the whole of
 * what makes the pattern long: every arrangement of the row comes up before any comes again. */
static void noise_step(void) {
  uint32_t fell = hiss.row & 1u;
  hiss.row >>= 1;
  if (fell) hiss.row ^= (uint32_t)3 << (hiss.bits - 2);
  hiss.high = (int32_t)fell;
}

/* What the voice is playing now: nothing, what a hit before this one left until the new hit's
 * first step, or the volume if the hiss is high. */
static int32_t noise_output(void) {
  if (hiss.step_ticks == 0 || stays_silent(&hiss.loudness)) return 0;
  if (hiss.held_sample >= 0) return hiss.held_sample;
  return hiss.heard_high ? STEP_SIZE * hiss.loudness.volume : 0;
}

/* A hit: the row starts with every bit set, and steps from there. No ticks, or no volume, is
 * silence.
 *
 * Where a hit starts in its pattern is the emulator's answer. The pattern is one long loop and
 * the same loop wherever it is picked up, so the start is all there is to choose, and every bit
 * set is where the emulator this sound is checked against picks it up.
 *
 * A new hit sets the row and its timer going and nothing more: the output is the level the last
 * step left (mGBA's ch4.sample, which GBAudioWriteNR44 does not touch), and the first state of the
 * row reaches it one step later. From silence that is a step of silence. A hit struck on one still
 * sounding carries that level on for the step. */
static void noise_start(int32_t step_ticks, int32_t bits, int32_t volume, int32_t fade) {
  int32_t left_on_speaker = noise_output();
  hiss.step_ticks = step_ticks;
  hiss.bits = bits;
  hiss.row = ((uint32_t)1 << bits) - 1;
  hiss.high = 0;
  hiss.heard_high = 0;
  hiss.held_sample = left_on_speaker;
  hiss.loudness = volume_from(volume, fade);
  hiss.row_progress = 0;
}

/* One sample of the voice: the volume when high and silence when low. The channel's digital output
 * is 0 to 15 and its DAC maps that to the speaker (Pan Docs, "Audio details"), so it never swings
 * below nought.
 *
 * The hiss steps on its own clock, however fast, but the speaker is handed it only so many times
 * a second, and hears whichever way it stood then until the next time. A hiss stepping faster
 * than that is heard as those moments and nothing between them — which is the sound the console
 * makes of it, and so the one made here.
 *
 * The moments the speaker is handed the voice are the console's own, a fixed beat that a hit does
 * not start again (mGBA gba/audio.c, GBAAudioSample), so the beat keeps counting while the voice
 * is silent. */
static int32_t noise_sample(void) {
  int32_t sounding = hiss.step_ticks != 0 && !stays_silent(&hiss.loudness);
  hiss.hand_progress += OUTPUT_HZ;
  while (hiss.hand_progress >= RG_SOUND_RATE) {
    hiss.hand_progress -= RG_SOUND_RATE;
    if (!sounding) continue;
    int64_t step_length = (int64_t)hiss.step_ticks * OUTPUT_HZ;
    hiss.row_progress += NOISE_CLOCK_HZ;
    while (hiss.row_progress >= step_length) {
      hiss.row_progress -= step_length;
      noise_step();
      hiss.held_sample = -1;
    }
    hiss.heard_high = hiss.high;
  }
  if (!sounding) return 0;

  int32_t sample = noise_output();
  fade_one_sample(&hiss.loudness);
  return sample;
}

/* --- the sound of a frame --- */

void rg_sound_hear_only(int32_t voice) { heard_only = voice; }

static int32_t heard(int32_t voice, int32_t sample) { return heard_only == 0 || heard_only == voice ? sample : 0; }

/* Which speaker each console voice plays from (Audio::Pan), by the voice's number: PAN_LEFT,
 * PAN_RIGHT, or nought for both, which every voice is at power-on. A song's note sets its voice's
 * as it starts, and the game's own sound sets its voice back to both. */
static int32_t sides[RG_NOISE_VOICE + 1];

/* A sample of a voice, added to the speakers it plays from. */
static void add_to_sides(int32_t voice, int32_t sample, int32_t *left, int32_t *right) {
  if (sides[voice] != PAN_RIGHT) *left += sample;
  if (sides[voice] != PAN_LEFT) *right += sample;
}

/* Past what a sample holds, it is held at the end: left to wrap, the loudest moment of a game
 * would come out as a jump to the other side of nought. */
static int16_t held_in_range(int32_t sum) {
  if (sum > INT16_MAX) return INT16_MAX;
  if (sum < INT16_MIN) return INT16_MIN;
  return (int16_t)sum;
}

/* The main volume scales the whole mix, songs and effects alike, as a sound chip's main volume
 * does after each voice's own: that many 127ths of the sum, rounded toward nought. A game that
 * named none plays the sum as it is. (A console whose voices read sound memory plays its chip's
 * own main volume instead, rg_spu.c.) */
static int32_t at_main_volume(int32_t sum) {
  if (MAIN_VOLUME < 0) return sum;
  return (int32_t)(((int64_t)sum * MAIN_VOLUME) / MAIN_VOLUME_LOUDEST);
}

/* A speaker's sample as it leaves the capacitor: the level less the charge, which then is the level
 * less RG_CHARGE_KEPT 65536ths of that difference (mGBA gb/audio.c, GBAudioSample). +charge+ is in
 * 65536ths of a sample's step, one for each speaker, and runs on from frame to frame. It comes after
 * the main volume, as on the chip (Pan Docs, "Audio details").
 *
 * The difference is kept in those 65536ths too. Taken from the whole sample, a level held still would
 * never come all the way back: a 65536th's share of a small sample rounds to none. */
static int64_t left_charge, right_charge;

static int32_t through_the_capacitor(int32_t level, int64_t *charge) {
  if (!HAS_CAPACITOR) return level;
  int64_t from = (int64_t)level * 65536, above = from - *charge;
  *charge = from - ((above * RG_CHARGE_KEPT) >> 16);
  return (int32_t)((above + 32768) >> 16);
}

#include "rg_spu.c"

/* ### Making a frame's sound in parts
 *
 * The sound program's timer wakes of a frame run one after another when the frame is over (the music
 * feature's run_wakes_before), but each is at a moment of its own inside the frame, and a note a wake
 * starts begins at that moment on the console. So the voices' samples are made up to a wake's moment
 * before the wake runs (rg_sound_render_until_wake), and the rest of the frame once the speaker asks for
 * it (rg_sound_render_frame). The mixer's slice and the main volume are put on at the end, since the
 * slice is only made after the wakes before the mix.
 *
 * A frame's sound is the sound of the wakes that ran just before it was made, so the moment a note
 * starts at is a frame later than the interpreter's. The line it starts at is the same. */
static int32_t frame_samples;               /* the samples in the frame being made; 0 before it has begun */
static int32_t frame_samples_made;                /* how many of them the voices have made */
static int32_t frame_voices_left[RG_SOUND_FRAME_MOST], frame_voices_right[RG_SOUND_FRAME_MOST]; /* the voices' sum so far */

/* The frame being made begins: how many samples it holds is worked out, the leftover carried on. */
static void frame_samples_begin(void) {
  if (frame_samples != 0) return;
  sample_carry += (uint64_t)RG_SOUND_RATE * RG_CONSOLE_TICKS_A_FRAME;
  frame_samples = (int32_t)(sample_carry / RG_CONSOLE_TICKS_A_SECOND);
  sample_carry %= RG_CONSOLE_TICKS_A_SECOND;
  frame_samples_made = 0;
}

/* The voices' samples of the frame, up to sample +upto+. */
static void make_voices_until(int32_t upto) {
  for (; frame_samples_made < upto; frame_samples_made++) {
    if (--sequencer_left == 0) sequencer_left = SEQUENCER_SAMPLES;
    if (++slide_clock == SLIDE_TICK_SAMPLES) {
      slide_clock = 0;
      for (int32_t voice = 1; voice <= RG_SQUARE_VOICES; voice++) slide_one_tick(&squares[voice - 1]);
    }
    int32_t on_left = 0, on_right = 0; /* every voice moves on, heard or not */
    for (int32_t voice = 1; voice <= RG_SQUARE_VOICES; voice++) {
      add_to_sides(voice, heard(voice, square_sample(&squares[voice - 1])), &on_left, &on_right);
    }
    add_to_sides(RG_WAVE_VOICE, heard(RG_WAVE_VOICE, wave_sample()), &on_left, &on_right);
    add_to_sides(RG_NOISE_VOICE, heard(RG_NOISE_VOICE, noise_sample()), &on_left, &on_right);
    frame_voices_left[frame_samples_made] = on_left;
    frame_voices_right[frame_samples_made] = on_right;
  }
}

/* The wake at +distance+ units past the blank that began its frame, of +frame_units+ to a frame, is
 * about to run: the voices are made up to its moment. */
__attribute__((unused)) static void rg_sound_render_until_wake(int64_t distance, int64_t frame_units) { /* unused in a game with no wakes */
#if RG_VOICES_READ_SOUND_MEMORY
  if (RG_VOICES_READ_SOUND_MEMORY) {
    spu_render_until_wake(distance, frame_units);
    return;
  }
#endif
  frame_samples_begin();
  if (distance < 0) distance = 0;
  int64_t upto = distance * frame_samples / frame_units;
  make_voices_until(upto > frame_samples ? frame_samples : (int32_t)upto);
}

int32_t rg_sound_render_frame(int16_t *left, int16_t *right) {
#if RG_VOICES_READ_SOUND_MEMORY
  if (RG_VOICES_READ_SOUND_MEMORY) return spu_render_frame(left, right);
#endif
  frame_samples_begin();
  make_voices_until(frame_samples);
  int32_t count = frame_samples;
  frame_samples = 0;

  /* The mixer's newest slice (the mix feature's), at the mix's own rate, is stretched over the
   * frame: each sample the speaker plays holds the slice's sample at the same point of the frame,
   * as the console's stream holds each sample until the next. It is heard only with every voice.
   * It is asked once here and never once a sample. */
  const int32_t *mixed;
  int32_t mixed_count = heard_only == 0 ? rg_hook_mixed_slice(&mixed) : 0;
  int32_t mixed_shift = rg_hook_mixed_sample_shift();

  for (int32_t i = 0; i < count; i++) {
    int32_t on_left = frame_voices_left[i], on_right = frame_voices_right[i];
    if (mixed_count > 0) { /* the recordings play from both */
      int32_t sample = (mixed[(int64_t)i * mixed_count / count] * MIX_STEP) >> mixed_shift;
      on_left += sample;
      on_right += sample;
    }
    left[i] = held_in_range(through_the_capacitor(at_main_volume(on_left), &left_charge));
    right[i] = held_in_range(through_the_capacitor(at_main_volume(on_right), &right_charge));
  }
  return count;
}
/* --- the log --- */

/* Every line of the log is made at a moment of the sound program's (Reference#timed_audio), which a
 * windowless run is handed before the first line made there, as "@ <kind> <number>", or "@ timer <wake>
 * <frame> <distance>" for a timer wake <distance> units past blank <frame>
 * (Computer::HeadlessRun#timed_audio): the game's own sound and what the pass made as it ran, at the
 * blank that ends it ("own"); what is played at once (`now: true`), at the blank that started the
 * pass ("here_own" for the game's own sound, "here" for the rest); and what a blank's or a timer's wake
 * made ("blank", "timer"). */
enum { AT_OWN, AT_HERE_OWN, AT_HERE, AT_BLANK, AT_TIMER };
static int32_t sound_blank;  /* the blanks so far: the first blank of the pass running now */
static int32_t at_kind = AT_OWN, at_number = 1, at_frame;
static int64_t at_distance;
static int at_printed; /* the moment has been printed since it was set */

static void sound_log_at(int32_t kind, int32_t number) {
  if (kind == at_kind && number == at_number) return;
  at_kind = kind, at_number = number, at_printed = 0;
}

/* Timer wake number +wake+, +distance+ units past the pass's first blank, is running. */
void rg_sound_log_at_wake(int32_t wake, int64_t distance) {
  at_kind = AT_TIMER, at_number = wake, at_frame = sound_blank, at_distance = distance, at_printed = 0;
}

static void print_sound_moment(void) {
  static const char *const kinds[] = {"own", "here_own", "here", "blank"};
  char line[64];
  if (at_kind == AT_TIMER) snprintf(line, sizeof line, "@ timer %d %d %lld", (int)at_number, (int)at_frame, (long long)at_distance);
  else snprintf(line, sizeof line, "@ %s %d", kinds[at_kind], (int)at_number);
  at_printed = 1;
  rg_active_driver->sound_logged(line);
}

void rg_sound_log(const char *format, ...) {
  if (!at_printed) print_sound_moment();
  char line[64];
  va_list args;
  va_start(args, format);
  vsnprintf(line, sizeof line, format, args);
  va_end(args);
  rg_active_driver->sound_logged(line);
}

/* --- the sounds the game makes itself --- */

void rg_sound_enabled(void) {
  if (MAIN_VOLUME < 0) rg_sound_log("enabled");
  else rg_sound_log("enabled %d", (int)MAIN_VOLUME);
  for (int32_t voice = 1; voice <= RG_NOISE_VOICE; voice++) sides[voice] = 0; /* every voice from both */
}

/* The game's own sound is on its voice at once, so the speaker plays it in the frame that made it. What
 * the sound program hears of it, the line of the log and the voice it takes from a song's note, which
 * then wobbles no more nor steps its shapes (Reference::Player#game_sound_on, handed to the features
 * through rg_hook_voice_taken_by_game), comes as the pass that made it ends: before the blank's mix and
 * after any timer wake in the pass (Reference::SoundProgram#play_own_sound_before), or where the game
 * asks for something to be played at once. Each is kept here till then, in the order made.
 *
 * On the timer clock the voice waits too (rg_hook_own_voices_late), and longer than the log. The console
 * strikes it at the blank that ends the pass, after every wake due before that blank. A frame's samples
 * stand for the frame that has just ended and hold each of its wakes at its own moment, so the blank is
 * where the next frame's samples start: the voice is written as that frame's sound starts, before its
 * wakes. So the whole of the sound is a buffer behind the picture, every part of it alike. A wake
 * exactly on the blank hears the sound first, and has it written before it runs. */
enum { OWN_BEEP, OWN_WAVE, OWN_STOP_WAVE, OWN_NOISE, OWN_CHIP };
/* Added to a kept sound's kind once the sound program has heard it and its voice waits. */
enum { OWN_HEARD = 8 };
static int32_t *own_kinds, *own_values;
static int32_t own_count, own_room;

/* Room for +count+ of the game's own sounds: a pass keeps as many as it makes, as the interpreter does. */
static void make_own_room(int32_t count) {
  if (count <= own_room) return;
  own_room = count > 2 * own_room ? count : 2 * own_room;
  own_kinds = realloc(own_kinds, (size_t)own_room * sizeof *own_kinds);
  own_values = realloc(own_values, (size_t)own_room * sizeof *own_values);
  if (!own_kinds || !own_values) rg_fault("there is no memory left for the game's own sound");
}

static void keep_own(int32_t kind, int32_t which) {
  make_own_room(own_count + 1);
  own_kinds[own_count] = kind, own_values[own_count] = which;
  own_count++;
}

static void write_beep(int32_t which) {
  const int32_t *beep = &rg_game_beeps[1 + (which * NUMBERS_PER_BEEP)];
  sides[BEEP_VOICE] = 0;
  square_start(BEEP_VOICE, beep[0], beep[1], beep[2], beep[3], 0);
  game_voice_struck(BEEP_VOICE);
}

static void write_wave(int32_t which) {
  const int32_t *said = &rg_game_waves[1 + (which * NUMBERS_PER_WAVE)];
  sides[RG_WAVE_VOICE] = 0;
  wave_load(said[0]);
  wave_start(said[1], said[2]);
  game_voice_struck(RG_WAVE_VOICE);
  loaded_waveform = -1; /* no player's waveform is there now (see the music feature's wave_put_in) */
}

static void write_stop_wave(void) {
  wave_switch_off();
  game_voice_let_go(RG_WAVE_VOICE);
  loaded_waveform = -1;
}

static void write_noise(int32_t which) {
  const int32_t *hit = &rg_game_hits[1 + (which * NUMBERS_PER_HIT)];
  sides[RG_NOISE_VOICE] = 0;
  noise_start(hit[0], hit[1], hit[2], hit[3]);
  game_voice_struck(RG_NOISE_VOICE);
}

/* +kind+'s sound written on its voice. */
static void write_own_voice(int32_t kind, int32_t which) {
  switch (kind) {
  case OWN_BEEP: write_beep(which); break;
  case OWN_WAVE: write_wave(which); break;
  case OWN_STOP_WAVE: write_stop_wave(); break;
  case OWN_CHIP: break; /* a chip sound's recording plays on the mixer's voice from where it was asked for */
  default: write_noise(which); break;
  }
}

static void make_own(int32_t kind, int32_t which) {
  keep_own(kind, which);
  if (!rg_hook_own_voices_late()) write_own_voice(kind, which);
}

void rg_sound_beep(int32_t which) {
  if (which < 0 || which >= rg_game_beeps[0]) rg_fault("there is no beep number %d", (int)which);
  make_own(OWN_BEEP, which);
}

void rg_sound_wave(int32_t which) {
  if (which < 0 || which >= rg_game_waves[0]) rg_fault("there is no wave number %d", (int)which);
  make_own(OWN_WAVE, which);
}

void rg_sound_stop_wave(void) { make_own(OWN_STOP_WAVE, 0); }

void rg_sound_chip(int32_t which) { make_own(OWN_CHIP, which); }

void rg_sound_noise(int32_t which) {
  if (which < 0 || which >= rg_game_hits[0]) rg_fault("there is no hit number %d", (int)which);
  make_own(OWN_NOISE, which);
}

/* What the sound program hears of the game's own sound not yet heard, in the order made. On the timer
 * clock each is kept till its voice is written; on any other it was written where it was made. */
static void play_own_sounds(void) {
  int32_t late = rg_hook_own_voices_late();
  for (int32_t i = 0; i < own_count; i++) {
    if (own_kinds[i] & OWN_HEARD) continue;
    switch (own_kinds[i]) {
    case OWN_BEEP:
      rg_sound_log("beep %d", (int)own_values[i]);
      rg_hook_voice_taken_by_game(BEEP_VOICE);
      break;
    case OWN_WAVE:
      rg_sound_log("wave %d", (int)own_values[i]);
      rg_hook_voice_taken_by_game(RG_WAVE_VOICE);
      break;
    case OWN_STOP_WAVE:
      rg_sound_log("stop_wave");
      rg_hook_voice_taken_by_game(RG_WAVE_VOICE);
      break;
    case OWN_CHIP: rg_hook_own_chip_heard(own_values[i]); break;
    default: rg_sound_log("noise %d", (int)own_values[i]); break;
    }
    if (late) own_kinds[i] += OWN_HEARD;
  }
  if (!late) own_count = 0;
}

/* Each voice that waits is written now, and its sound is done with. */
static void write_heard_sounds(void) {
  int32_t kept = 0;
  for (int32_t i = 0; i < own_count; i++) {
    if (own_kinds[i] & OWN_HEARD) {
      write_own_voice(own_kinds[i] - OWN_HEARD, own_values[i]);
    } else {
      own_kinds[kept] = own_kinds[i], own_values[kept] = own_values[i];
      kept++;
    }
  }
  own_count = kept;
}

/* --- the sound features' share of the frame --- */

/* The interpreter's order (Reference#advance_frame): the sound program's wakes before the blank, the
 * game's own sound, the frame's slice of sound, the blank's wake, which plays the tune, and every
 * sounding note's shape moving on. Where the console mixes in the blank and not at the first line
 * (the mix feature's MIXES_IN_BLANK), the slice comes last, after the shapes, so a note the blank's
 * wake starts is in it. The features' hook for the first is sound_wakes_before_blank, for the mix and
 * the blank's wake sound_frame, and for the shapes and the later mix sound_frame_ended. */
void rg_sound_frame(void) {
  write_heard_sounds(); /* the last blank's, where this frame's samples start */
  rg_hook_sound_wakes_before_blank();
  sound_log_at(AT_OWN, sound_blank + 1);
  play_own_sounds();
  sound_log_at(AT_BLANK, sound_blank + 1);
  rg_hook_sound_frame();
  rg_hook_sound_frame_ended();
  sound_blank++;
  sound_log_at(AT_OWN, sound_blank + 1);
}

/* Something is played at once (`now: true`): the game's own sound so far is played first, and
 * what follows is made at the blank that started the pass (Reference::SoundProgram#play_here). */
void rg_sound_play_own_for_here(void) {
  sound_log_at(AT_HERE_OWN, sound_blank);
  play_own_sounds();
  write_heard_sounds();
  sound_log_at(AT_HERE, sound_blank);
}

/* The game's own sound of the pass the blank ends, played ahead of the timer's wake on that
 * blank, which hears it. */
void rg_sound_play_own_at_blank(void) {
  sound_log_at(AT_OWN, sound_blank + 1);
  play_own_sounds();
  write_heard_sounds();
}

void rg_sound_log_at_pass_end(void) { sound_log_at(AT_OWN, sound_blank + 1); }

/* The run stops in a pass, at a halt or the frames it was asked for: the game's own sound it made is
 * played, as its end would play it (Reference::SoundProgram#finish_run). */
void rg_sound_finish_run(void) {
  play_own_sounds();
  write_heard_sounds();
}

void rg_sound_print_moment(void) { rg_hook_moment_printed(); }

/* --- the state image --- */

/* A loudness as four numbers: now, samples it holds a step, samples left, and whether it swells. */
/* Where a square's and the noise voice's loudness starts among their numbers, which end with it. */
enum { LOUDNESS_NUMBERS = 4, SQUARE_LOUDNESS_AT = 7, NOISE_LOUDNESS_AT = 8,
       SQUARE_STATE_NUMBERS = SQUARE_LOUDNESS_AT + LOUDNESS_NUMBERS, WAVE_STATE_NUMBERS = WAVE_STEPS + 6,
       NOISE_STATE_NUMBERS = NOISE_LOUDNESS_AT + LOUDNESS_NUMBERS, SOUND_STATE_NUMBERS = 3 + RG_NOISE_VOICE + 5 };

/* The highest eighth of a square's wave, and the fewest and most bits the noise's row can hold. */
enum { EIGHTH_HIGHEST = 7, NOISE_BITS_FEWEST = 2, NOISE_BITS_MOST = 31 };

static void put_loudness(int64_t *at, const fading_volume *fading) {
  at[0] = fading->volume, at[1] = fading->hold_samples, at[2] = fading->left, at[3] = fading->up;
}

static fading_volume loudness_from(const int64_t *at) {
  if (at[0] < 0 || at[0] >= VOLUMES) rg_state_refuse_damaged("a voice is louder than a voice can be");
  return (fading_volume){(int32_t)at[0], (int32_t)at[1], (int32_t)at[2], at[3] != 0};
}

/* More charge than any sum of the voices and the mixer leaves, and few enough bits to work on. */
#define CHARGE_MOST ((int64_t)1 << 40)

/* The console voices' fields (Computer::StateFields "sound" and the rest), then each sound
 * feature's (rg_hook_visit_sound_state). +heard_only+ is a test's, not the game's, and stays. */
void rg_sound_visit_state(void) {
  int64_t general[SOUND_STATE_NUMBERS] = {(int64_t)sample_carry, slide_clock, loaded_waveform};
  for (int32_t voice = 1; voice <= RG_NOISE_VOICE; voice++) general[2 + voice] = sides[voice];
  general[3 + RG_NOISE_VOICE] = sound_blank, general[4 + RG_NOISE_VOICE] = own_count;
  general[5 + RG_NOISE_VOICE] = sequencer_left;
  /* Between frames the count of samples made is left at the last frame's, and means nothing. */
  general[6 + RG_NOISE_VOICE] = frame_samples, general[7 + RG_NOISE_VOICE] = frame_samples != 0 ? frame_samples_made : 0;
  rg_state_numbers("sound", general, SOUND_STATE_NUMBERS);
  if (general[3 + RG_NOISE_VOICE] < 0 || general[4 + RG_NOISE_VOICE] < 0 || general[4 + RG_NOISE_VOICE] > INT32_MAX / 2)
    rg_state_refuse_damaged("the sound is somewhere it cannot be");
  sound_blank = (int32_t)general[3 + RG_NOISE_VOICE], own_count = (int32_t)general[4 + RG_NOISE_VOICE];
  make_own_room(own_count);
  if (rg_state_reading()) at_kind = AT_OWN, at_number = sound_blank + 1, at_printed = 0;
  if (general[0] < 0 || general[0] >= RG_CONSOLE_TICKS_A_SECOND || general[1] < 0 || general[1] >= SLIDE_TICK_SAMPLES ||
      general[2] < -1 || general[2] >= rg_game_waveforms[0] || general[5 + RG_NOISE_VOICE] < 1 ||
      general[5 + RG_NOISE_VOICE] > SEQUENCER_SAMPLES || general[6 + RG_NOISE_VOICE] < 0 ||
      general[6 + RG_NOISE_VOICE] > RG_SOUND_FRAME_MOST || general[7 + RG_NOISE_VOICE] < 0 ||
      general[7 + RG_NOISE_VOICE] > general[6 + RG_NOISE_VOICE])
    rg_state_refuse_damaged("the sound is somewhere it cannot be");
  sample_carry = (uint64_t)general[0], slide_clock = (int32_t)general[1], loaded_waveform = (int32_t)general[2];
  sequencer_left = (int32_t)general[5 + RG_NOISE_VOICE];
  frame_samples = (int32_t)general[6 + RG_NOISE_VOICE], frame_samples_made = (int32_t)general[7 + RG_NOISE_VOICE];
  for (int32_t voice = 1; voice <= RG_NOISE_VOICE; voice++) {
    if (general[2 + voice] != 0 && general[2 + voice] != PAN_LEFT && general[2 + voice] != PAN_RIGHT)
      rg_state_refuse_damaged("a voice plays from a speaker there is not");
    sides[voice] = (int32_t)general[2 + voice];
  }

  int64_t square_numbers[RG_SQUARE_VOICES * SQUARE_STATE_NUMBERS];
  for (int32_t i = 0; i < RG_SQUARE_VOICES; i++) {
    const square_voice *s = &squares[i];
    int64_t *at = square_numbers + i * SQUARE_STATE_NUMBERS;
    at[0] = s->wave_ticks, at[1] = s->eighths_high, at[2] = s->eighth, at[3] = s->eighth_progress, at[4] = s->slide;
    at[5] = s->slide_left, at[6] = s->slid_ticks;
    put_loudness(at + SQUARE_LOUDNESS_AT, &s->loudness);
  }
  rg_state_numbers("sound.squares", square_numbers, RG_SQUARE_VOICES * SQUARE_STATE_NUMBERS);
  for (int32_t i = 0; i < RG_SQUARE_VOICES; i++) {
    const int64_t *at = square_numbers + i * SQUARE_STATE_NUMBERS;
    if (at[2] < 0 || at[2] > EIGHTH_HIGHEST || at[0] < 0 || at[6] < 0) rg_state_refuse_damaged("a square voice is part way through a wave it cannot be");
    squares[i] = (square_voice){(int32_t)at[0], (int32_t)at[1], loudness_from(at + SQUARE_LOUDNESS_AT), (int32_t)at[2], at[3], (int32_t)at[4],
                                (int32_t)at[5], (int32_t)at[6]};
  }

  int64_t wave_numbers[WAVE_STATE_NUMBERS];
  for (int32_t i = 0; i < WAVE_STEPS; i++) wave_numbers[i] = wave.steps[i];
  int64_t *rest = wave_numbers + WAVE_STEPS;
  rest[0] = wave.switched_on, rest[1] = wave.wave_ticks, rest[2] = wave.quarters, rest[3] = wave.cut_sum, rest[4] = wave.step;
  rest[5] = wave.step_progress;
  rg_state_numbers("sound.wave", wave_numbers, WAVE_STATE_NUMBERS);
  if (rest[4] < 0 || rest[4] >= WAVE_STEPS || rest[1] < 0) rg_state_refuse_damaged("the wave voice is on a step it does not have");
  for (int32_t i = 0; i < WAVE_STEPS; i++) wave.steps[i] = (int32_t)wave_numbers[i];
  wave.switched_on = rest[0] != 0, wave.wave_ticks = (int32_t)rest[1], wave.quarters = (int32_t)rest[2];
  wave.cut_sum = (int32_t)rest[3], wave.step = (int32_t)rest[4], wave.step_progress = rest[5];

  int64_t noise_numbers[NOISE_STATE_NUMBERS] = {hiss.step_ticks, hiss.bits,         hiss.row,         hiss.high,
                                                hiss.heard_high, hiss.row_progress, hiss.hand_progress, hiss.held_sample};
  put_loudness(noise_numbers + NOISE_LOUDNESS_AT, &hiss.loudness);
  rg_state_numbers("sound.noise", noise_numbers, NOISE_STATE_NUMBERS);
  if (noise_numbers[0] < 0 || (noise_numbers[0] != 0 && (noise_numbers[1] < NOISE_BITS_FEWEST || noise_numbers[1] > NOISE_BITS_MOST)) || noise_numbers[2] < 0 ||
      noise_numbers[2] > UINT32_MAX)
    rg_state_refuse_damaged("the noise voice holds a row of bits it cannot");
  hiss = (noise_voice){(int32_t)noise_numbers[0], (int32_t)noise_numbers[1], (uint32_t)noise_numbers[2], (int32_t)noise_numbers[3],
                       (int32_t)noise_numbers[4], (int32_t)noise_numbers[7], loudness_from(noise_numbers + NOISE_LOUDNESS_AT),
                       noise_numbers[5], noise_numbers[6]};

  int64_t *own = rg_state_room((int64_t)own_count * 2);
  for (int32_t i = 0; i < own_count; i++) own[2 * i] = own_kinds[i], own[(2 * i) + 1] = own_values[i];
  rg_state_numbers("sound.own", own, own_count * 2);
  for (int32_t i = 0; i < own_count; i++) {
    if (own[2 * i] < OWN_BEEP || own[2 * i] > OWN_CHIP + OWN_HEARD) rg_state_refuse_damaged("a sound of the game's own is of a kind there is not");
    own_kinds[i] = (int32_t)own[2 * i], own_values[i] = (int32_t)own[(2 * i) + 1];
  }

  /* A frame whose voices are part made, as the wakes before the blank make them. */
  int32_t made_count = frame_samples != 0 ? frame_samples_made : 0;
  int64_t *made = rg_state_room((int64_t)made_count * 2);
  for (int32_t i = 0; i < made_count; i++) made[2 * i] = frame_voices_left[i], made[(2 * i) + 1] = frame_voices_right[i];
  rg_state_numbers("sound.frame", made, made_count * 2);
  for (int32_t i = 0; i < made_count; i++) frame_voices_left[i] = (int32_t)made[2 * i], frame_voices_right[i] = (int32_t)made[(2 * i) + 1];
  free(own);

#if RG_CHARGE_KEPT != 0
  int64_t charges[2] = {left_charge, right_charge};
  rg_state_numbers("sound.charge", charges, 2);
  if (charges[0] < -CHARGE_MOST || charges[0] > CHARGE_MOST || charges[1] < -CHARGE_MOST || charges[1] > CHARGE_MOST)
    rg_state_refuse_damaged("a speaker holds a charge it cannot");
  left_charge = charges[0], right_charge = charges[1];
#endif

  rg_spu_visit_state();
  rg_hook_visit_sound_state();
}

/* The game's sound features and the hooks they take, written by the build beside game.c
 * (RuntimeFeatures#c_text); then what a hook none of them takes does. A file read on its own, by
 * the editor's checker, has no game and so no features. */
#if __has_include("rg_sound_features.h")
#include "rg_sound_features.h"
#endif
#include "rg_sound_hook_defaults.h"
