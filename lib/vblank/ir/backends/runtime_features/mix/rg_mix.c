/*
 * The mixer (see rg_mix.h): the interpreter's Reference::Mixer, step for step.
 *
 * A runtime feature (backends/runtime_features.rb): this file is included at the end of
 * rg_sound.c, for a game that declares a recording, so it reads the sound runtime's own log. A
 * game with none builds without it. It takes four of the sound runtime's hooks: sound_frame (the
 * frame's slice is made before the tune plays), sound_frame_ended (every sounding note's shape
 * moves on after it), mixed_slice (the newest slice, for the speaker) and moment_printed (what a
 * windowless run prints of the mix).
 *
 * One frame's slice. Each sounding voice reads its recording from where it got to, one sample for
 * each sample of the slice, and adds the sample times its loudness into a running total for that
 * place in the slice. How fast it reads is its step: how many samples of the recording go by for
 * each sample of the slice, in 65536ths, so a note pitched up reads faster and one recorded at
 * another rate is read at the rate the mix runs at. The part of a sample that does not make a
 * whole one is carried, frame to frame. A voice that reaches the end of its recording reads back
 * by however far it holds from, or, with nothing to go back to, stops there and gives its voice
 * back. When every voice is in, each total is held to what a byte holds, -128 to 127: on the
 * finished sum, so a loud voice and a loud one of the other sign cancel.
 *
 * A note with a shape slides its loudness rather than stepping it: once a frame its shape gives
 * where the note should be by the frame's end, and the loudness moves there a little with every
 * sample. That loudness, its GAIN, keeps sixteen bits of fraction, since a slow fade moves it by
 * much less than one a sample. Whether the game shapes any note at all is settled once for the
 * whole game, and it decides what the mix reads for a note without a shape: its gain in a game
 * that shapes something, set as the note starts and again when the music volume moves, and its
 * loudness in one that shapes nothing. That is the console's arithmetic, kept to the bit.
 *
 * What the lowering writes, all whole numbers.
 *
 * rg_game_mix: 1 if the game mixes anything at all; how many samples a frame's slice holds; 1 if
 * any note in the game has a shape; one sample's share of a frame, out of 65536 (what a shaped
 * note's distance to its next gain is multiplied by to slide it there); how many voices there
 * are; and the shifts the arithmetic is done in — the gain's whole 256ths, the step's, the gain's
 * fraction, the slide's split, a shape's full level and the shift it scales by, how far a
 * loudness (out of 512) is shifted up to be its gain, how far a loudness times a level is
 * shifted down to the whole 256ths a shaped note's gain aims at, and how far a byte is shifted up
 * in a game that mixes at sixteen bits (IR::Mixing::FULL_DEPTH_SHIFT), nought in any other; and 1 if
 * the frame's slice is mixed after its wake and shapes (MIXES_IN_BLANK).
 *
 * rg_game_recordings: how many recordings, then seven numbers each — where its samples start in
 * rg_game_recording_samples, how many there are, 1 if it has a shape, and the shape's four
 * numbers (attack, decay, sustain, release).
 *
 * rg_game_recording_samples: every recording's samples, -128 to 127, a byte each.
 *
 * At sixteen bits (IR::Mixing.full_depth?), for a game given a recording of sixteen bits:
 * rg_game_recording_samples holds each sample's high byte and rg_game_recording_low_bytes, as
 * long, its low byte (an 8-bit recording's are nought), so a sample is the high byte shifted up
 * and the low byte added. The arithmetic is the same, and each total of the slice is held to what
 * sixteen bits hold rather than a byte. The speaker takes the slice down by that shift again
 * (rg_mix_mixed_sample_shift), so a recording is as loud as at eight bits; with the speaker's
 * other half kept for the console's voices, it hears fifteen of the sixteen bits.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "rg_mix.h"
#include "rg_runtime.h"
#include "rg_sound.h"

#define VOICES_MOST 16
#define NUMBERS_PER_RECORDING 7

#define MIXES (rg_game_mix[0])
#define SLICE_SAMPLES (rg_game_mix[1])
#define SHAPES (rg_game_mix[2])
#define SLIDE_SHARE (rg_game_mix[3])
#define VOICES (rg_game_mix[4])
#define VOL_SHIFT (rg_game_mix[5])
#define STEP_SHIFT (rg_game_mix[6])
#define GAIN_FRACTION (rg_game_mix[7])
#define RAMP_SPLIT (rg_game_mix[8])
#define SHAPE_FULL (rg_game_mix[9])
#define SHAPE_SCALE (rg_game_mix[10])
#define LOUDNESS_TO_GAIN (rg_game_mix[11])
#define WHOLE_GAIN_SHIFT (rg_game_mix[12])
#define FULL_DEPTH_SHIFT (rg_game_mix[13])
/* Whether the slice is mixed after the frame's wake and shapes, as a blank's handler mixes it
 * (IR::SoundTimeline#mixes_in_blank?), rather than before them. */
#define MIXES_IN_BLANK (rg_game_mix[14])
#define CHIP_VOICES (rg_game_mix[15])
/* A chip sound's recording plays on a voice after the console's own (IR::ChipSounds). */
#define VOICES_PLAYED (VOICES + CHIP_VOICES)

/* Which part of its shape a note is in, and the frame after it has fallen to nothing, which the
 * voice is held for so it comes free on the same frame the console's does. */
#define CLIMBING 0
#define HOLDING 1
#define FALLING 2
#define DONE 3

/* Whose a voice is: the game's own sound, a part of the song playing, or a part of a sound effect
 * — a part by its lane, counted among the parts that play recordings, and an effect by its
 * number (rg_mix.h). */
#define GAME 0
#define SONG 1
#define EFFECT 2

typedef struct {
  int32_t sounding;
  int32_t owner;
  int32_t effect;   /* a sound effect's number, for an effect's part */
  int32_t lane;     /* a song's or an effect's part, which of its recorded parts */
  int32_t rank;     /* the song's or the effect's rank (IR::Tunes); -1 for the game's own sound */
  int32_t loops;    /* a game's sound asked to loop, which gives way after every one-shot */
  int32_t ticket;   /* how many sounds the game had started, this one among them */
  int32_t recording;
  int32_t position; /* the sample it reads next */
  int32_t fraction; /* the part of a sample carried toward the next one, out of 65536 */
  int32_t step;     /* how far it moves for each sample of the slice; 65536 is one */
  int32_t back;     /* how far it reads back at the end of its recording; 0 stops there */
  int32_t loudness; /* out of 512 */
  int32_t gain;     /* the loudness the mix multiplies by, in 256ths with GAIN_FRACTION bits under it */
  int32_t ramp;     /* how far the gain moves each sample, while a shaped note slides */
  int32_t shaped;
  int32_t level;    /* how far its shape has climbed or fallen, 0 to SHAPE_FULL */
  int32_t phase;
  int32_t attack, decay, sustain, release;
} mix_voice;

static mix_voice voices[VOICES_MOST];
/* One frame's slice of the mix. Its length is the game's (SLICE_SAMPLES), worked out from the
 * rates its recordings were made at, so it is made that long the first time a frame is mixed
 * rather than given a size that a game with a fast recording would outgrow. */
static int32_t *slice;
static int32_t slices_made;
static int32_t peak;
static int32_t drops;
static int32_t drops_music;

static const int32_t *recording_numbers(int32_t recording) {
  if (recording < 0 || recording >= rg_game_recordings[0]) rg_fault("there is no recording number %d", (int)recording);
  return &rg_game_recordings[1 + (recording * NUMBERS_PER_RECORDING)];
}

static int32_t voices_sounding(void) {
  int32_t count = 0;
  for (int32_t i = 0; i < VOICES; i++) count += voices[i].sounding;
  return count;
}

static void record_peak(void) {
  int32_t now = voices_sounding();
  if (now > peak) peak = now;
}

/* A play that found every voice busy is dropped rather than cutting off one already sounding,
 * and counted, with how many voices the music was holding then. */
static void record_drop(void) {
  int32_t music = 0;
  for (int32_t i = 0; i < VOICES; i++) music += voices[i].sounding && voices[i].owner != GAME;
  drops++;
  if (music > drops_music) drops_music = music;
}

static int32_t free_voice(void) {
  if (VOICES > VOICES_MOST) rg_fault("the mixer has %d voices, and the most is %d", (int)VOICES, VOICES_MOST);
  for (int32_t i = 0; i < VOICES; i++) {
    if (!voices[i].sounding) return i;
  }
  return -1;
}

/* A note of the song's that has ended and is falling away, or has just finished falling. */
static int32_t releasing(const mix_voice *voice) {
  return voice->owner != GAME && (voice->phase == FALLING || voice->phase == DONE);
}

/* The quietest note falling away — the first thing to give way when a voice is wanted and none is
 * free, since it is on its way out already. The first of them, when two are as quiet. */
static int32_t quietest_releasing_voice(void) {
  int32_t found = -1;
  for (int32_t i = 0; i < VOICES; i++) {
    if (!voices[i].sounding || !releasing(&voices[i])) continue;
    if (found < 0 || voices[i].level < voices[found].level) found = i;
  }
  return found;
}

/* The lowest-ranked sound ranked below +rank+ — the game's own first, since they rank below every
 * song, and of those the one playing longest, a one-shot before a loop. The first of them in the
 * order of the voices, when two are the same. */
static int32_t lowest_ranked_voice_below(int32_t rank) {
  int32_t found = -1;
  for (int32_t i = 0; i < VOICES; i++) {
    const mix_voice *voice = &voices[i];
    if (!voice->sounding || voice->rank >= rank) continue;
    if (found >= 0) {
      const mix_voice *best = &voices[found];
      if (voice->rank > best->rank) continue;
      if (voice->rank == best->rank &&
          (voice->loops > best->loops || (voice->loops == best->loops && voice->ticket >= best->ticket))) {
        continue;
      }
    }
    found = i;
  }
  return found;
}

/* A voice at the top of +recording+, read +step+ at a time, going +back+ at its end, at +loudness+
 * out of 512, and shaped by +shape+ (whether it has one, then its four numbers). One with a shape
 * starts at nothing and climbs, its gain at nothing until the shape's first frame sets it; one
 * without sounds flat out from its first sample. */
static void start_voice(int32_t at, int32_t recording, int32_t step, int32_t back, int32_t loudness, const int32_t *shape) {
  recording_numbers(recording);
  int32_t shaped = shape[0];
  voices[at] = (mix_voice){.sounding = 1,
                           .owner = GAME,
                           .rank = -1,
                           .recording = recording,
                           .step = step,
                           .back = back,
                           .loudness = loudness,
                           .gain = shaped ? 0 : loudness << LOUDNESS_TO_GAIN,
                           .shaped = shaped,
                           .level = shaped ? 0 : SHAPE_FULL,
                           .phase = CLIMBING,
                           .attack = shape[1],
                           .decay = shape[2],
                           .sustain = shape[3],
                           .release = shape[4]};
}

static void step_shape(mix_voice *voice);
static void slide_gain(mix_voice *voice, int32_t first);

/* Reference::Mixer#step_shape_at_start: a sound the game plays with a shape takes its shape's first step
 * as it is played, its gain at that level with no slide, so it has climbed before it is first
 * mixed, as a song's note has. */
static void step_shape_at_start(mix_voice *voice) {
  step_shape(voice);
  slide_gain(voice, 1);
}

static int32_t tickets; /* how many sounds the game has started */

void rg_mix_play(int32_t recording, int32_t step, int32_t loudness, int32_t back, int32_t loops) {
  rg_sound_log("sample %d", (int)recording);
  int32_t at = free_voice();
  if (at < 0) at = quietest_releasing_voice();
  if (at < 0) {
    record_drop();
    return;
  }

  start_voice(at, recording, step, back, loudness, &recording_numbers(recording)[2]);
  if (voices[at].shaped) step_shape_at_start(&voices[at]);
  voices[at].loops = loops;
  voices[at].ticket = ++tickets;
  spu_recording_struck(at, 1);
  record_peak();
}

/* --- the voices the recorded parts of songs and sound effects borrow --- */

/* The voice sounding part +lane+'s note now — the song's part for an +effect+ of -1, else that
 * effect's — and not one of its earlier notes falling away. */
static int32_t sounding_voice(int32_t effect, int32_t lane) {
  int32_t owner = effect < 0 ? SONG : EFFECT;
  for (int32_t i = 0; i < VOICES; i++) {
    const mix_voice *voice = &voices[i];
    if (!voice->sounding || voice->owner != owner || voice->lane != lane || releasing(voice)) continue;
    if (owner == SONG || voice->effect == effect) return i;
  }
  return -1;
}

/* Tell a voice its note has ended. True when it has a shape to fall through, so it is kept; false
 * when it has none and simply stops. */
static int32_t start_release(mix_voice *voice) {
  if (!voice->shaped) return 0;
  voice->phase = FALLING;
  return 1;
}

/* ...or, for an effect's part that cuts its own notes, one of its notes falling away
 * (Reference::Mixer#owned_slot). */
static int32_t owned_voice(int32_t effect, int32_t lane) {
  int32_t at = sounding_voice(effect, lane);
  for (int32_t i = 0; at < 0 && i < VOICES; i++) {
    const mix_voice *voice = &voices[i];
    if (voice->sounding && voice->owner == EFFECT && voice->effect == effect && voice->lane == lane) at = i;
  }
  return at;
}

int32_t rg_mix_start_music_note(int32_t effect, int32_t lane, int32_t rank, const int32_t *sound, int32_t loudness,
                                int32_t cuts) {
  int32_t cutting = cuts && effect >= 0;
  int32_t at = cutting ? owned_voice(effect, lane) : sounding_voice(effect, lane);
  if (at >= 0 && !cutting && start_release(&voices[at])) at = -1;
  if (at < 0) at = free_voice();
  if (at < 0) at = quietest_releasing_voice();
  if (at < 0) at = lowest_ranked_voice_below(rank);
  if (at < 0) {
    record_drop();
    return 0;
  }

  start_voice(at, sound[0], sound[1], sound[2], loudness, &sound[3]);
  voices[at].owner = effect < 0 ? SONG : EFFECT;
  voices[at].effect = effect;
  voices[at].lane = lane;
  voices[at].rank = rank;
  spu_recording_struck(at, 0);
  return 1;
}

/* --- sounds an FM chip makes, played by name (IR::ChipSounds) ---
 *
 * The computer's build has no FM chip, so it plays each sound's recording, on a mixer voice kept
 * for that voice of the chip, and logs what the chip would be written: the interpreter's rule
 * (Reference::Player#play_chip_sound). Which play takes which voice is settled where it is asked
 * for; what is logged, at the end of the pass, with the game's other sounds. rg_game_chips is the
 * channel of the first voice and whether it is borrowed from the songs, then for each different
 * play the sound's number, how many frames a held note lasts (0 for one that dies away by itself),
 * how many a note counts as sounding, and how many a borrowed voice is busy with it and dies away
 * in. */
enum { CHIP_VOICES_MOST = 6, CHIP_NUMBERS = 3 + (4 * CHIP_VOICES_MOST), CHIP_ROW_NUMBERS = 5 };
/* The next voice a play takes, then for each voice: the sound it holds, the sound of the note left
 * sounding (each from 1, 0 for none), the frames a held note has left and the frames the note still
 * counts as sounding, as its recording would last. */
static int32_t chips[CHIP_NUMBERS];
#define CHIP_NEXT chips[0]
#define CHIP_HELD(at) chips[1 + (at)]
#define CHIP_NAMED(at) chips[1 + CHIP_VOICES_MOST + (at)]
#define CHIP_LEFT(at) chips[1 + (2 * CHIP_VOICES_MOST) + (at)]
#define CHIP_HEARD(at) chips[1 + (3 * CHIP_VOICES_MOST) + (at)]
#define CHIP_LENT chips[1 + (4 * CHIP_VOICES_MOST)]         /* frames before the borrowed voice goes back */
#define CHIP_LENT_RELEASE chips[2 + (4 * CHIP_VOICES_MOST)] /* ...and how long its note takes to die away */
#define CHIP_BORROWED rg_game_chips[1]
#define CHIP_ROW(row, field) rg_game_chips[2 + (CHIP_ROW_NUMBERS * (row)) + (field)]

void rg_mix_chip_play(int32_t row, int32_t recording, int32_t step, int32_t loudness) {
  static const int32_t flat[5] = {0, 0, 0, 0, 0};
  int32_t at = CHIP_NEXT;
  CHIP_NEXT = (at + 1) % CHIP_VOICES;
  start_voice(VOICES + at, recording, step, 0, loudness, flat);
  rg_sound_chip((row * 8) + at);
}

void rg_mix_chip_stop(int32_t sound, int32_t recording) {
  for (int32_t at = 0; at < CHIP_VOICES; at++) {
    if (voices[VOICES + at].recording == recording) voices[VOICES + at].sounding = 0;
  }
  rg_sound_chip(-(sound + 1));
}

static void chip_key_off(int32_t at) {
  rg_sound_log("chip_off %d %d", (int)(rg_game_chips[0] + at), (int)(CHIP_NAMED(at) - 1));
  CHIP_NAMED(at) = 0;
  CHIP_LEFT(at) = 0;
  CHIP_HEARD(at) = 0;
}

static void rg_mix_own_chip_heard(int32_t which) {
  if (which < 0) {
    for (int32_t at = 0; at < CHIP_VOICES; at++) {
      if (CHIP_NAMED(at) != -which) continue;
      if (CHIP_LENT > CHIP_LENT_RELEASE) CHIP_LENT = CHIP_LENT_RELEASE;
      chip_key_off(at);
    }
    return;
  }
  int32_t at = which % 8, row = which / 8;
  int32_t sound = CHIP_ROW(row, 0), channel = rg_game_chips[0] + at;
  if (CHIP_BORROWED) {
    CHIP_LENT = CHIP_ROW(row, 3);
    CHIP_LENT_RELEASE = CHIP_ROW(row, 4);
    rg_hook_voice_lent(channel);
  }
  if (CHIP_HELD(at) != sound + 1) {
    CHIP_HELD(at) = sound + 1;
    rg_sound_log("chip_instrument %d %d", (int)channel, (int)sound);
  }
  rg_sound_log("chip_voice %d %d", (int)channel, (int)row);
  CHIP_NAMED(at) = sound + 1;
  CHIP_LEFT(at) = CHIP_ROW(row, 1);
  CHIP_HEARD(at) = CHIP_ROW(row, 2);
}

/* Reference::Player#preload_chip_voices: the game's one sound, its first, loaded into every voice. */
void rg_mix_chip_preload(void) {
  for (int32_t at = 0; at < CHIP_VOICES; at++) {
    CHIP_HELD(at) = 1;
    rg_sound_log("chip_instrument %d %d", (int)(rg_game_chips[0] + at), 0);
  }
}

static void chip_frame(void) {
  for (int32_t at = 0; at < CHIP_VOICES; at++) {
    if (CHIP_HEARD(at) > 0) CHIP_HEARD(at)--;
    if (CHIP_LEFT(at) > 0 && --CHIP_LEFT(at) == 0) chip_key_off(at);
  }
  if (CHIP_LENT > 0 && --CHIP_LENT == 0) {
    CHIP_HELD(0) = 0;
    CHIP_NAMED(0) = 0; /* the play is over: a stop after this cuts nothing */
    CHIP_LEFT(0) = 0;
    CHIP_HEARD(0) = 0;
    rg_hook_voice_returned(rg_game_chips[0]);
  }
}

/* Reference::Mixer#glide_music_note: the note sounding reads on at the row's pitch, at +loudness+, or at
 * its own where that is -1. */
int32_t rg_mix_glide_music_note(int32_t effect, int32_t lane, const int32_t *sound, int32_t loudness) {
  int32_t at = sounding_voice(effect, lane);
  if (at < 0) return 0;
  voices[at].step = sound[1];
  if (loudness < 0) return 1;
  voices[at].loudness = loudness;
  if (!voices[at].shaped) voices[at].gain = loudness << LOUDNESS_TO_GAIN;
  return 1;
}

int32_t rg_mix_release_music(int32_t effect, int32_t lane) {
  int32_t at = sounding_voice(effect, lane);
  if (at < 0) return 0;
  if (!start_release(&voices[at])) voices[at].sounding = 0;
  return 1;
}

void rg_mix_release_all_music(void) {
  for (int32_t i = 0; i < VOICES; i++) {
    mix_voice *voice = &voices[i];
    if (!voice->sounding || voice->owner != SONG || releasing(voice)) continue;
    if (!start_release(voice)) voice->sounding = 0;
  }
}

int32_t rg_mix_rescale_music(int32_t lane, int32_t loudness) {
  int32_t at = sounding_voice(-1, lane);
  if (at < 0) return 0;
  voices[at].loudness = loudness;
  /* In a game that shapes a note the mix reads the gain, and a note with no shape has nothing
   * else to move it. */
  if (!voices[at].shaped) voices[at].gain = loudness << LOUDNESS_TO_GAIN;
  return 1;
}

void rg_mix_stop(int32_t recording) {
  for (int32_t i = 0; i < VOICES; i++) {
    mix_voice *voice = &voices[i];
    if (voice->sounding && voice->owner == GAME && (recording < 0 || voice->recording == recording)) {
      voice->sounding = 0;
      spu_recording_stopped_by_game(i);
    }
  }
  rg_sound_log("stop_sample");
}

/* One voice's frame into the totals. Nought when its recording ran out partway and it stopped,
 * which is the rest of the frame left out of the totals. The product is worked out in 64 bits
 * and shifted down as a whole number, which rounds toward minus infinity as Ruby's does. */
static int32_t mix_voice_into(mix_voice *voice, int32_t *totals) {
  const int32_t *numbers = recording_numbers(voice->recording);
  const int8_t *data = &rg_game_recording_samples[numbers[0]];
  int32_t full_depth = FULL_DEPTH_SHIFT;
  int32_t high_scale = 1 << full_depth;
  const uint8_t *low = full_depth ? &rg_game_recording_low_bytes[numbers[0]] : NULL;
  int32_t length = numbers[1];
  int32_t whole = voice->step >> STEP_SHIFT;
  int32_t part = voice->step & ((1 << STEP_SHIFT) - 1);
  int32_t gain = SHAPES ? voice->gain : voice->loudness << LOUDNESS_TO_GAIN;
  for (int32_t at = 0; at < SLICE_SAMPLES; at++) {
    int32_t sample = full_depth ? (data[voice->position] * high_scale) + low[voice->position] : data[voice->position];
    totals[at] += (int32_t)(((int64_t)gain * sample) >> (VOL_SHIFT + GAIN_FRACTION));
    gain += voice->ramp;
    voice->fraction += part;
    voice->position += whole + (voice->fraction >> STEP_SHIFT);
    voice->fraction &= (1 << STEP_SHIFT) - 1;
    if (voice->position < length) continue;
    if (voice->back == 0) return 0;

    while (voice->position >= length) voice->position -= voice->back;
    if (voice->owner == GAME) rg_sound_log("sample %d", (int)voice->recording);
  }
  voice->gain = gain;
  return 1;
}

static void mix_slice(void) {
  if (!MIXES) return;
  if (!slice) slice = malloc((size_t)SLICE_SAMPLES * sizeof *slice);
  if (!slice) rg_fault("no memory for a slice of %d samples", (int)SLICE_SAMPLES);

  for (int32_t at = 0; at < SLICE_SAMPLES; at++) slice[at] = 0;
  for (int32_t i = 0; i < VOICES_PLAYED; i++) {
    if (voices[i].sounding && !mix_voice_into(&voices[i], slice)) voices[i].sounding = 0;
  }
  int32_t highest = (128 << FULL_DEPTH_SHIFT) - 1;
  for (int32_t at = 0; at < SLICE_SAMPLES; at++) {
    if (slice[at] > highest) slice[at] = highest;
    if (slice[at] < -highest - 1) slice[at] = -highest - 1;
  }
  slices_made++;
}

static void rg_mix_sound_frame(void) {
  if (!MIXES_IN_BLANK) mix_slice();
  chip_frame();
}

/* --- shapes --- */

/* One frame of a shape (Audio::Envelope#step, the rule every backend keeps). */
static void step_shape(mix_voice *voice) {
  switch (voice->phase) {
  case CLIMBING: {
    int32_t climbed = voice->level + voice->attack;
    if (climbed >= SHAPE_FULL) {
      voice->level = SHAPE_FULL;
      voice->phase = HOLDING;
    } else {
      voice->level = climbed;
    }
    break;
  }
  case HOLDING:
    if (voice->level > voice->sustain) {
      int32_t fallen = (voice->level * voice->decay) >> SHAPE_SCALE;
      voice->level = fallen > voice->sustain ? fallen : voice->sustain;
    }
    break;
  default: voice->level = (voice->level * voice->release) >> SHAPE_SCALE; break;
  }
}

/* The whole loudness nearest +gain+, which keeps GAIN_FRACTION bits of fraction: half a step
 * added and the fraction cleared (IR::Mixing.nearest_whole_gain). A mask rather than shifts, since
 * shifting a negative number left is not defined in C. */
static int32_t nearest_whole_gain(int32_t gain) {
  return (gain + (1 << (GAIN_FRACTION - 1))) & ~((1 << GAIN_FRACTION) - 1);
}

/* The gain a shaped note ends the frame at — the loudness scaled by the level, a full 255
 * counting as 256, as a whole number of 256ths with the rest dropped (the loudness's half a 256th
 * with it), the way a cartridge's own sound engine works a channel's loudness out once a frame,
 * (level x (right + left)) >> 9 — and the slide there, one step a sample. A note's
 * first frame does not slide: it starts there. Any other frame starts from the gain rounded to the
 * nearest whole loudness, since a slide shared out in whole steps lands off where it was going.
 * The distance is shifted down before it is multiplied and the product after, so the sum fits in
 * 32 bits, as the console's does. */
static void slide_gain(mix_voice *voice, int32_t first) {
  int32_t level = voice->level;
  int32_t target = ((voice->loudness * (level + (level >> 7))) >> WHOLE_GAIN_SHIFT) << GAIN_FRACTION;
  voice->gain = first ? target : nearest_whole_gain(voice->gain);
  voice->ramp = (((target - voice->gain) >> RAMP_SPLIT) * SLIDE_SHARE) >> RAMP_SPLIT;
}

static void rg_mix_sound_frame_ended(void) {
  record_peak();
  for (int32_t i = 0; i < VOICES; i++) {
    mix_voice *voice = &voices[i];
    if (!voice->sounding || !voice->shaped) continue;
    if (voice->phase == DONE) {
      voice->sounding = 0;
      continue;
    }

    int32_t first = voice->phase == CLIMBING && voice->level == 0;
    step_shape(voice);
    if (voice->level == 0 && voice->phase == FALLING) voice->phase = DONE;
    slide_gain(voice, first);
  }
  if (MIXES_IN_BLANK) mix_slice();
}

/* Whether +voice+ stopped because its recording, played once through, ran out: not stopped by the
 * game, let go by a rest or fallen away. A chip that plays the recording on a voice of its own plays
 * it to its end itself, however soon the mix got there. */
static int32_t ran_out(const mix_voice *voice) {
  if (voice->sounding || voice->back != 0 || voice->recording < 0 || voice->recording >= rg_game_recordings[0]) return 0;
  return voice->position >= recording_numbers(voice->recording)[1];
}

/* rg_hook_recordings_told: each voice told to the sound chip that plays recordings on voices of its
 * own (rg_spu.c), as it stands where the frame's tune and shapes have played. */
static inline void rg_mix_recordings_told(void) {
  for (int32_t i = 0; i < VOICES; i++) {
    const mix_voice *voice = &voices[i];
    spu_tell_recording(i, voice->sounding, ran_out(voice), voice->recording, voice->back, voice->step, voice->loudness, voice->level,
                       voice->shaped);
  }
}

/* --- what the speaker and a windowless run read back --- */

static int32_t rg_mix_slices_made(void) { return slices_made; }

/* The newest slice of the mix (see rg_hook_mixed_slice): how many samples it holds and, in
 * +samples+, where they are; none for a game that has made no slice. */
static int32_t rg_mix_mixed_slice(const int32_t **samples) {
  *samples = slice;
  return slices_made > 0 ? SLICE_SAMPLES : 0;
}

/* How many bits the speaker takes a sample of the slice down by (see rg_hook_mixed_sample_shift):
 * eight at sixteen bits, so a sample is as loud as its byte would be, and none otherwise. */
static int32_t rg_mix_mixed_sample_shift(void) { return FULL_DEPTH_SHIFT; }

/* What a sounding voice is playing: the recording, its loudness out of 512, how far its shape has
 * climbed or fallen, and whose it is — +owner+ 0 for the game's own sound, 1 for the song's, 2 for
 * a sound effect's, with the effect's number (-1 for none) and the part's lane. */
typedef struct {
  int32_t recording;
  int32_t loudness;
  int32_t level;
  int32_t owner;
  int32_t effect;
  int32_t lane;
} rg_mix_voice_reading;

static int32_t rg_mix_voice_count(void) { return VOICES; }

static int32_t rg_mix_voice_sounding(int32_t voice, rg_mix_voice_reading *reading) {
  const mix_voice *sounding = &voices[voice];
  if (!sounding->sounding) return 0;
  *reading = (rg_mix_voice_reading){.recording = sounding->recording,
                                    .loudness = sounding->loudness,
                                    .level = sounding->level,
                                    .owner = sounding->owner,
                                    .effect = sounding->owner == EFFECT ? sounding->effect : -1,
                                    .lane = sounding->lane};
  return 1;
}

static int32_t rg_mix_peak(void) { return peak; }

static int32_t rg_mix_drops(int32_t *music_held) {
  *music_held = drops_music;
  return drops;
}

/* For a game that mixes recordings, a windowless run prints (rg_headless.c): the slice made since
 * the last moment ("mix" and its samples), each sounding voice's recording, loudness out of 512,
 * how far its shape has climbed or fallen, and whose it is — 0 the game's, 1 the song's, 2 a sound
 * effect's, then the effect's number and the part's lane ("mixing", six numbers a voice;
 * rg_mix_voice_reading), the most voices that ever sounded at once ("mix_peak"), and how many
 * plays found every voice busy with the most the music held at one of those moments
 * ("mix_drops"). A game that declares a recording and mixes none prints nothing. */
static int32_t slices_printed;

static void rg_mix_moment_printed(void) {
  if (!MIXES) return;

  if (rg_mix_slices_made() > slices_printed) {
    const int32_t *samples;
    int32_t count = rg_mix_mixed_slice(&samples);
    printf("mix");
    for (int32_t i = 0; i < count; i++) printf(" %d", (int)samples[i]);
    fputc('\n', stdout);
    slices_printed = rg_mix_slices_made();
  }
  /* The plays of the FM chip's sounds still sounding, the sound's number a voice each. */
  if (CHIP_VOICES > 0) {
    printf("chiming");
    for (int32_t at = 0; at < CHIP_VOICES; at++) {
      if (CHIP_HEARD(at) > 0) printf(" %d", (int)(CHIP_NAMED(at) - 1));
    }
    fputc('\n', stdout);
  }
  printf("mixing");
  for (int32_t voice = 0; voice < rg_mix_voice_count(); voice++) {
    rg_mix_voice_reading reading;
    if (!rg_mix_voice_sounding(voice, &reading)) continue;
    printf(" %d %d %d %d %d %d", (int)reading.recording, (int)reading.loudness, (int)reading.level, (int)reading.owner,
           (int)reading.effect, (int)reading.lane);
  }
  int32_t music_held;
  int32_t dropped = rg_mix_drops(&music_held);
  printf("\nmix_peak %d\nmix_drops %d %d\n", (int)rg_mix_peak(), (int)dropped, (int)music_held);
}

/* --- the state image --- */

/* A voice in "mix.voices" is its 22 numbers in the order mix_voice keeps them, every one a whole
 * number, so the struct is read as that many in a row. */
enum { MIX_VOICE_NUMBERS = 22, MIX_STATE_NUMBERS = 5 };
_Static_assert(sizeof(mix_voice) == MIX_VOICE_NUMBERS * sizeof(int32_t), "a mixer voice is its numbers and nothing else");

/* rg_hook_visit_sound_state: how many slices were made, the most voices at once, the plays dropped
 * and the most the music held then, the sounds the game has started, each voice, and the newest
 * slice (Computer::StateFields "mix" and the rest). A game that mixes nothing keeps the counts
 * alone. */
static void rg_mix_visit_sound_state(void) {
  int64_t counts[MIX_STATE_NUMBERS] = {slices_made, peak, drops, drops_music, tickets};
  rg_state_numbers("mix", counts, MIX_STATE_NUMBERS);
  slices_made = (int32_t)counts[0], peak = (int32_t)counts[1], drops = (int32_t)counts[2], drops_music = (int32_t)counts[3];
  tickets = (int32_t)counts[4];
  slices_printed = slices_made; /* the writer's run printed the newest already */

  if (VOICES_PLAYED > VOICES_MOST) rg_fault("the mixer has %d voices, and the most is %d", (int)VOICES_PLAYED, VOICES_MOST);
  int64_t numbers[VOICES_MOST * MIX_VOICE_NUMBERS];
  for (int32_t i = 0; i < VOICES_PLAYED; i++) {
    const int32_t *fields = (const int32_t *)&voices[i];
    for (int32_t k = 0; k < MIX_VOICE_NUMBERS; k++) numbers[i * MIX_VOICE_NUMBERS + k] = fields[k];
  }
  rg_state_numbers("mix.voices", numbers, VOICES_PLAYED * MIX_VOICE_NUMBERS);
  for (int32_t i = 0; i < VOICES_PLAYED; i++) {
    int32_t *fields = (int32_t *)&voices[i];
    for (int32_t k = 0; k < MIX_VOICE_NUMBERS; k++) fields[k] = (int32_t)numbers[i * MIX_VOICE_NUMBERS + k];
    if (voices[i].sounding && (voices[i].recording < 0 || voices[i].recording >= rg_game_recordings[0] || voices[i].position < 0))
      rg_state_refuse_damaged("the mixer plays a recording the game does not have");
  }

  int64_t kept[CHIP_NUMBERS];
  for (int32_t i = 0; i < CHIP_NUMBERS; i++) kept[i] = chips[i];
  rg_state_numbers("mix.chips", kept, CHIP_NUMBERS);
  if (kept[0] < 0 || (kept[0] > 0 && kept[0] >= CHIP_VOICES)) rg_state_refuse_damaged("the next chip sound has no voice to take");
  for (int32_t i = 0; i < CHIP_NUMBERS; i++) chips[i] = (int32_t)kept[i];

  int32_t samples = MIXES ? SLICE_SAMPLES : 0;
  if (!slice) slice = calloc((size_t)(samples ? samples : 1), sizeof *slice);
  if (!slice) rg_fault("no memory for a slice of %d samples", (int)samples);
  int64_t *newest = rg_state_room(samples);
  for (int32_t at = 0; at < samples; at++) newest[at] = slice[at];
  rg_state_numbers("mix.slice", newest, samples);
  for (int32_t at = 0; at < samples; at++) slice[at] = (int32_t)newest[at];
  free(newest);
}

/* --- a recording's settings in the start file (rg_mix.h says what each of these is handed) --- */

/* The number of a recording's setting: +where+ is where it is in the file, how many bytes it is,
 * 1 for the high byte first, and 1 where it can be below zero (RG_FILE_NUMBER_NUMBERS numbers). */
enum { RG_FILE_NUMBER_NUMBERS = 4 };
static int64_t start_file_setting(const int32_t *where) {
  uint32_t number = rg_start_file_number(where[0], where[1], where[2]);
  if (!where[3]) return (int64_t)number;
  if (where[1] == 1) return (int64_t)(int8_t)number;
  return where[1] == 2 ? (int64_t)(int16_t)number : (int64_t)(int32_t)number;
}

/* The number with a fraction that two of the game's numbers hold, the high half first (IEEE 754). */
static double number_of_halves(int32_t high, int32_t low) {
  uint64_t bits = ((uint64_t)(uint32_t)high << 32) | (uint64_t)(uint32_t)low;
  double number;
  memcpy(&number, &bits, sizeof number);
  return number;
}

void rg_mix_fill_steps(int32_t *into, const int32_t *rules) {
  int64_t rate = start_file_setting(rules);
  const int32_t *rest = rules + RG_FILE_NUMBER_NUMBERS;
  double mix_rate = number_of_halves(rest[0], rest[1]);
  int32_t count = rest[2];
  if (rate < 1) rate = 1;
  for (int32_t i = 0; i < count; i++) {
    const int32_t *entry = rest + 3 + (i * 3);
    /* IR::Mixing.step's sum, in its order, rounded to the nearest whole step. */
    double step = (((double)rate / mix_rate) * number_of_halves(entry[1], entry[2])) * 65536.0;
    into[entry[0]] = step >= 2147483647.0 ? INT32_MAX : step < 1.0 ? 1 : (int32_t)(step + 0.5);
  }
}

/* Whether the hold at +where+ has every bit set, which is no hold (IR::StartFile.no_hold?). */
static int start_file_no_hold(const int32_t *where) {
  uint32_t every_bit = where[1] >= 4 ? UINT32_MAX : (((uint32_t)1 << (where[1] * 8)) - 1);
  return rg_start_file_number(where[0], where[1], where[2]) == every_bit;
}

/* How far back a play or a note reads at the end of a recording of +length+ samples that holds
 * from +holds_from+, or from none where +none+: all of it again where +whole+, nothing otherwise. */
static int32_t start_file_back(int64_t holds_from, int none, int32_t length, int32_t whole) {
  if (none) return whole ? length : 0;
  if (holds_from < 0) holds_from = 0;
  if (holds_from > length - 1) holds_from = length - 1;
  return length - (int32_t)holds_from;
}

void rg_mix_fill_holds(int32_t *into, const int32_t *rules) {
  const int32_t *rest = rules + RG_FILE_NUMBER_NUMBERS;
  int32_t length = rest[0], whole = rest[1], count = rest[2];
  int32_t back = start_file_back(start_file_setting(rules), start_file_no_hold(rules), length, whole);
  for (int32_t i = 0; i < count; i++) into[rest[3 + i]] = back;
}

/* A recording's length from the file, of the +room+ its samples have: 1 at least, all of them at most. */
static int32_t start_file_length(const int32_t *rules) {
  int64_t length = start_file_setting(rules);
  int32_t room = rules[RG_FILE_NUMBER_NUMBERS];
  return length < 1 ? 1 : length > room ? room : (int32_t)length;
}

void rg_mix_fill_length(int32_t *into, const int32_t *rules) {
  const int32_t *rest = rules + RG_FILE_NUMBER_NUMBERS + 1;
  int32_t length = start_file_length(rules);
  for (int32_t i = 0; i < rest[0]; i++) into[rest[1 + i]] = length;
}

void rg_mix_fill_backs(int32_t *into, const int32_t *rules) {
  int32_t length = start_file_length(rules);
  const int32_t *hold = rules + RG_FILE_NUMBER_NUMBERS + 1;
  const int32_t *rest = hold + 1 + RG_FILE_NUMBER_NUMBERS + 1;
  int64_t holds_from = hold[0] ? start_file_setting(hold + 1) : hold[1 + RG_FILE_NUMBER_NUMBERS];
  int none = hold[0] ? start_file_no_hold(hold + 1) : holds_from < 0;
  int32_t back = start_file_back(holds_from, none, length, rest[0]);
  for (int32_t i = 0; i < rest[1]; i++) into[rest[2 + i]] = back;
}

/* An arithmetic shift down, as Ruby's >> is: a number below nought rounds toward below. */
static int64_t shifted_down(int64_t number, int32_t by) { return number >= 0 ? number >> by : ~((~number) >> by); }

/* --- THE NEAREST ORDINARY ENVELOPE TO THE SUPER NINTENDO CHIP'S THREE BYTES ---
 * Audio::SNESEnvelope#closest_envelope, step for step: the chip's level frame by frame from key-on
 * (#chip_levels), then the attack and the decay whose levels come nearest it. The chip's numbers
 * are Audio::SNESEnvelope's. */
enum { CHIP_SAMPLE_RATE = 32000, CHIP_TOP = 0x7FF, CHIP_ADSR_ON = 0x80, CHIP_BENDS_AT = 0x600, CHIP_MOST_FRAMES = 4096 };
enum { CHIP_ATTACK, CHIP_DECAY, CHIP_SUSTAIN };
static const int32_t chip_rate_samples[32] = {0,   2048, 1536, 1280, 1024, 768, 640, 512, 384, 320, 256,
                                              192, 160,  128,  96,   80,   64,  48,  40,  32,  24,  20,
                                              16,  12,   10,   8,    6,    5,   4,   3,   2,   1};

/* A level of the chip's as one of an envelope's (#heard): its top seven bits out of 127, rounded,
 * worked in whole numbers (no level falls halfway). */
static int32_t chip_heard(int32_t level, int32_t full) { return (int32_t)(((int64_t)(level >> 4) * full * 2 + 127) / 254); }

static int32_t chip_fallen_by_part(int32_t level) { return level - 1 - (int32_t)shifted_down(level - 1, 8); }

/* #chip_step and #gain_step: the level the chip moves to, the rate it waits at, and the part of
 * the note after it. */
static void chip_step(int32_t adsr1, int32_t adsr2, int32_t gain, int32_t level, int32_t phase, int32_t *moved_to,
                      int32_t *rate, int32_t *phase_after) {
  int32_t moved;
  *phase_after = phase;
  if (!(adsr1 & CHIP_ADSR_ON)) {
    int32_t mode = gain >> 5;
    if (mode < 4) {
      *moved_to = gain * 0x10;
      *rate = 31;
      return;
    }
    if (mode == 4) moved = level - 0x20;
    else if (mode == 5) moved = chip_fallen_by_part(level);
    else if (mode == 6) moved = level + 0x20;
    else moved = level + (level + 0x20 >= CHIP_BENDS_AT ? 0x08 : 0x20);
    *rate = gain & 0x1F;
  } else {
    if (phase == CHIP_ATTACK) {
      *rate = ((adsr1 & 0x0F) * 2) + 1;
      moved = level + (*rate < 31 ? 0x20 : 0x400);
    } else {
      moved = chip_fallen_by_part(level);
      *rate = phase == CHIP_DECAY ? ((adsr1 >> 3) & 0x0E) + 0x10 : adsr2 & 0x1F;
    }
    if (phase == CHIP_DECAY && (moved >> 8) == (adsr2 >> 5)) *phase_after = CHIP_SUSTAIN;
    if (phase == CHIP_ATTACK && moved > CHIP_TOP) *phase_after = CHIP_DECAY;
  }
  *moved_to = moved < 0 ? 0 : moved > CHIP_TOP ? CHIP_TOP : moved;
}

/* #record_frames: +level+ for every frame that ends before sample +now+ and is not in yet. */
static void chip_record_frames(int32_t *frames, int32_t *count, int32_t level, int64_t now, int32_t full, int32_t frame_rate) {
  while (*count < CHIP_MOST_FRAMES && ((int64_t)(*count + 1) * CHIP_SAMPLE_RATE / frame_rate) < now) frames[(*count)++] = chip_heard(level, full);
}

/* #chip_levels: the levels into +frames+, how many there are into +count+; whether it settled. */
static int chip_levels(int32_t adsr1, int32_t adsr2, int32_t gain, int32_t full, int32_t frame_rate, int32_t *frames, int32_t *count) {
  int32_t level = 0, phase = CHIP_ATTACK;
  int64_t now = 0;
  int settled = 0;
  *count = 0;
  while (*count < CHIP_MOST_FRAMES) {
    int32_t moved, rate, phase_after;
    chip_step(adsr1, adsr2, gain, level, phase, &moved, &rate, &phase_after);
    int32_t wait = chip_rate_samples[rate];
    if (phase_after != phase) {
      now += 1;
      phase = phase_after;
      chip_record_frames(frames, count, level, now, full, frame_rate);
      if (wait && now % wait == 0) level = moved;
      continue;
    }
    if (wait == 0 || moved == level) {
      settled = 1;
      break;
    }
    now = ((now / wait) + 1) * wait;
    chip_record_frames(frames, count, level, now, full, frame_rate);
    level = moved;
  }
  if (settled && *count < CHIP_MOST_FRAMES) frames[(*count)++] = chip_heard(level, full);
  return settled;
}

/* A sum of numbers with fractions as Ruby's Array#sum makes it (Kahan-Babuska), so the nearest
 * number is picked from exactly the sums the build picks it from. */
typedef struct { double sum, carried; } ruby_float_sum;
static void ruby_float_add(ruby_float_sum *total, double x) {
  double t = total->sum + x;
  if (fabs(total->sum) >= fabs(x)) total->carried += (total->sum - t) + x;
  else total->carried += (x - t) + total->sum;
  total->sum = t;
}
static double ruby_float_total(const ruby_float_sum *total) { return total->sum + total->carried; }

/* The levels attack +number+ climbs to over +frames+ frames (#closest_attack's): even steps, held at full. */
static int64_t chip_attack_level(int32_t number, int32_t frame, int32_t full) {
  int64_t level = (int64_t)number * frame;
  return level < full ? level : full;
}

/* #closest_attack: the attack whose climb to full comes nearest the chip's levels up to +peak+. */
static int32_t chip_closest_attack(const int32_t *climb, int32_t frames, int32_t peak, int32_t full) {
  ruby_float_sum wanted_total = {0.0, 0.0};
  for (int32_t f = 0; f < frames; f++) ruby_float_add(&wanted_total, (double)((int64_t)climb[f] * full) / (double)peak);
  double wanted = ruby_float_total(&wanted_total);
  /* #nearest_number: the first number whose levels' sum is not under the wanted sum, found by halving. */
  int32_t low = 1, high = full, over = -1;
  while (low <= high) {
    int32_t middle = low + ((high - low) / 2);
    int64_t sum = 0;
    for (int32_t f = 0; f < frames; f++) sum += chip_attack_level(middle, f + 1, full);
    if ((double)sum >= wanted) {
      over = middle;
      high = middle - 1;
    } else {
      low = middle + 1;
    }
  }
  if (over < 0) over = full;
  int32_t best = -1;
  double best_out = 0.0;
  for (int32_t number = over - 1; number <= over; number++) {
    if (number < 1) continue;
    ruby_float_sum out = {0.0, 0.0};
    for (int32_t f = 0; f < frames; f++) {
      double apart = (double)chip_attack_level(number, f + 1, full) - ((double)((int64_t)climb[f] * full) / (double)peak);
      ruby_float_add(&out, apart * apart);
    }
    double total = ruby_float_total(&out);
    if (best < 0 || total < best_out) {
      best = number;
      best_out = total;
    }
  }
  return best;
}

/* How far the levels decay +number+ falls through over +frames+ frames from full, never below
 * +floor+, are from +fall+: the sum of the squares of what each frame is out. The levels' own sum
 * goes into +sum+. */
static int64_t chip_decay_squared_error(int32_t number, const int32_t *fall, int32_t frames, int32_t floor_level, int32_t full,
                              int32_t scale, int64_t *sum) {
  int64_t level = full, out = 0;
  *sum = 0;
  for (int32_t f = 0; f < frames; f++) {
    level = (level * number) >> scale;
    if (level < floor_level) level = floor_level;
    *sum += level;
    out += (level - fall[f]) * (level - fall[f]);
  }
  return out;
}

/* #closest_decay: the decay whose fall from full to +floor+ comes nearest the chip's levels after its highest. */
static int32_t chip_closest_decay(const int32_t *fall, int32_t frames, int32_t floor_level, int32_t full, int32_t scale) {
  if (frames == 0) return 0;
  int64_t wanted = 0, sum;
  for (int32_t f = 0; f < frames; f++) wanted += fall[f];
  int32_t low = 0, high = full, over = -1;
  while (low <= high) {
    int32_t middle = low + ((high - low) / 2);
    chip_decay_squared_error(middle, fall, frames, floor_level, full, scale, &sum);
    if (sum >= wanted) {
      over = middle;
      high = middle - 1;
    } else {
      low = middle + 1;
    }
  }
  if (over < 0) over = full;
  int32_t best = -1;
  int64_t best_out = 0;
  for (int32_t number = over - 1; number <= over; number++) {
    if (number < 0) continue;
    int64_t out = chip_decay_squared_error(number, fall, frames, floor_level, full, scale, &sum);
    if (best < 0 || out < best_out) {
      best = number;
      best_out = out;
    }
  }
  return best;
}

/* #closest_envelope: the four numbers, attack, decay, sustain and release, into +shape+. */
static void chip_closest_envelope(int32_t adsr1, int32_t adsr2, int32_t gain, int32_t full, int32_t scale, int32_t frame_rate,
                                  int32_t *shape) {
  static int32_t frames[CHIP_MOST_FRAMES];
  int32_t count;
  int settled = chip_levels(adsr1, adsr2, gain, full, frame_rate, frames, &count);
  int32_t peak = 0, climb = 0;
  for (int32_t f = 0; f < count; f++) {
    if (frames[f] > peak) {
      peak = frames[f];
      climb = f + 1;
    }
  }
  if (peak == 0) {
    shape[0] = 0, shape[1] = 0, shape[2] = full, shape[3] = 0;
    return;
  }
  int32_t floor_level = settled ? frames[count - 1] : 0;
  shape[0] = chip_closest_attack(frames, climb, peak, full);
  shape[1] = chip_closest_decay(frames + climb, count - climb, floor_level, full, scale);
  shape[2] = floor_level;
  shape[3] = 0;
}

void rg_mix_fill_shapes(int32_t *into, const int32_t *rules) {
  int32_t at = rules[0], kept_as = rules[1], full = rules[2], scale = rules[3], frame_rate = rules[4], count = rules[5];
  const uint8_t *kept = rg_start_file_bytes() + at;
  int32_t numbers[4];
  if (kept_as == 1) {
    chip_closest_envelope(kept[0], kept[1], kept[2], full, scale, frame_rate, numbers);
  } else {
    for (int32_t i = 0; i < 4; i++) numbers[i] = kept[i];
  }
  int32_t attack = numbers[0], decay = numbers[1], sustain = numbers[2], release = numbers[3];
  /* A shape that climbs at once, holds at full and stops dead is no shape (Audio::Envelope#plain?). */
  int32_t shaped = !(attack == full && sustain == full && release == 0);
  for (int32_t i = 0; i < count; i++) {
    int32_t *shape = into + rules[6 + i];
    shape[0] = shaped;
    shape[1] = shaped ? attack : 0;
    shape[2] = shaped ? decay : 0;
    shape[3] = shaped ? sustain : 0;
    shape[4] = shaped ? release : 0;
  }
}

/* --- a recording in the Super Nintendo chip's format, decoded as the game starts ---
 * Audio::SNESRecording#decoded, held as IR::StartFile::BRR says, step for step. */
enum { BRR_BLOCK_BYTES = 9, BRR_BLOCK_SAMPLES = 16, BRR_END_BIT = 0x01, BRR_LOOP_BIT = 0x02, BRR_MOST_SHIFT = 12, BRR_MOST_PASSES = 64 };

/* #decode_block: the blocks from +first+ to before +past+ decoded onto the two samples before
 * (+older+, the one before last, and +last+), each sample's top eight bits written from +samples+[*made]
 * while there is +room+. */
static void brr_decode_blocks(const uint8_t *bytes, int32_t first, int32_t past, int32_t *older, int32_t *last, int8_t *samples,
                              int32_t *made, int32_t room) {
  for (int32_t block = first; block < past; block++) {
    const uint8_t *kept = bytes + (block * BRR_BLOCK_BYTES);
    int32_t shift = kept[0] >> 4, filter = (kept[0] >> 2) & 3;
    for (int32_t n = 0; n < BRR_BLOCK_SAMPLES; n++) {
      int32_t nibble = n % 2 == 0 ? kept[1 + (n / 2)] >> 4 : kept[1 + (n / 2)] & 0xF;
      int64_t sample = nibble >= 8 ? nibble - 16 : nibble;
      sample = shift <= BRR_MOST_SHIFT ? shifted_down(sample * ((int64_t)1 << shift), 1) : (sample < 0 ? -2048 : 0);
      int64_t newest = *last, before = shifted_down(*older, 1);
      if (filter == 1) sample += shifted_down(newest, 1) + shifted_down(-newest, 5);
      else if (filter == 2) sample += newest - before + shifted_down(before, 4) + shifted_down(newest * -3, 6);
      else if (filter == 3) sample += newest - before + shifted_down(newest * -13, 7) + shifted_down(before * 3, 4);
      if (sample < -0x8000) sample = -0x8000;
      if (sample > 0x7FFF) sample = 0x7FFF;
      int32_t kept_sample = (int32_t)((((sample * 2) + 0x8000) & 0xFFFF) - 0x8000);
      *older = *last;
      *last = kept_sample;
      if (*made < room) samples[*made] = (int8_t)shifted_down(kept_sample, 8);
      (*made)++;
    }
  }
}

void rg_mix_fill_brr(int8_t *samples, int32_t *decoded, const int32_t *rules) {
  int32_t start = rules[0], room = rules[1], at = rules[2], count = rules[3], entry = rules[4], most_passes = rules[5];
  int64_t loop_at = rules[6] ? start_file_setting(rules + 8) : rules[7];
  const uint8_t *bytes = rg_start_file_bytes() + at;
  /* The blocks up to the first that ends the recording; all of them, ending without a loop, where none does. */
  int32_t blocks = count / BRR_BLOCK_BYTES, taken = blocks, loops = 0;
  for (int32_t block = 0; block < blocks; block++) {
    if (bytes[block * BRR_BLOCK_BYTES] & BRR_END_BIT) {
      taken = block + 1;
      loops = (bytes[block * BRR_BLOCK_BYTES] & BRR_LOOP_BIT) != 0;
      break;
    }
  }
  int64_t loop_block = (loop_at < 0 ? 0 : loop_at) / BRR_BLOCK_BYTES;
  if (loop_block > taken - 1) loop_block = taken - 1;
  int32_t older = 0, last = 0, made = 0, hold = -1;
  int8_t *into = samples + start;
  brr_decode_blocks(bytes, 0, loops ? (int32_t)loop_block : taken, &older, &last, into, &made, room);
  if (loops) {
    /* Round the loop until it would start from two samples a time round started from before. */
    int32_t started_older[BRR_MOST_PASSES], started_last[BRR_MOST_PASSES], started_at[BRR_MOST_PASSES], passes = 0;
    if (most_passes > BRR_MOST_PASSES) rg_fault("a BRR recording decodes round its loop %d times, and the most is %d", (int)most_passes, BRR_MOST_PASSES);
    for (;;) {
      int32_t found = -1;
      for (int32_t pass = 0; pass < passes; pass++) {
        if (started_older[pass] == older && started_last[pass] == last) found = pass;
      }
      if (found >= 0) {
        hold = started_at[found];
        break;
      }
      if (passes == most_passes) {
        hold = made - ((taken - (int32_t)loop_block) * BRR_BLOCK_SAMPLES);
        break;
      }
      started_older[passes] = older, started_last[passes] = last, started_at[passes] = made, passes++;
      brr_decode_blocks(bytes, (int32_t)loop_block, taken, &older, &last, into, &made, room);
    }
  }
  decoded[entry] = made < room ? made : room;
  decoded[entry + 1] = hold;
}

void rg_mix_fill_decoded_length(int32_t *into, const int32_t *decoded, const int32_t *rules) {
  for (int32_t i = 0; i < rules[1]; i++) into[rules[2 + i]] = decoded[rules[0]];
}

void rg_mix_fill_decoded_backs(int32_t *into, const int32_t *decoded, const int32_t *rules) {
  int32_t length = decoded[rules[0]], hold = decoded[rules[0] + 1];
  int32_t back = start_file_back(hold, hold < 0, length, rules[1]);
  for (int32_t i = 0; i < rules[2]; i++) into[rules[3 + i]] = back;
}
