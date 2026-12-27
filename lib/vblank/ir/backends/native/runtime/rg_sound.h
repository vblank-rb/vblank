/*
 * The game's sound: the console's four voices, the game's own sounds, and the log of what was
 * played.
 *
 * A game that plays a tune or a sound effect also has the music player, and one that plays a
 * recording has the mixer: each a runtime feature of its own (rg_music.h, rg_mix.h) joined into
 * rg_sound.c, so a game without them is built without them. What they do is said as the lines of
 * the log (the interpreter's `audio`), handed to the driver as they happen.
 *
 * The voices are the console's, made here because a desktop has no sound chip to ask. Two play
 * a square wave, high for part of its length and low for the rest. One loops a waveform of 32
 * steps, which is rounder than a square wave and reaches an octave lower. One makes a hiss, for
 * drums and explosions. Each plays at the pitch and loudness the player or the game last gave
 * it. A driver asks for a frame's worth of that sound at every frame and does what it likes with
 * it — a window plays it, a test writes it down.
 */
#ifndef RG_SOUND_H
#define RG_SOUND_H

#include <stdint.h>

/* The sound comes out as whole numbers from -32768 to 32767, one speaker's worth, this many a
 * second. A frame of the console is a little over eight hundred of them. */
#define RG_SOUND_RATE 48000
#define RG_SOUND_FRAME_MOST 1024

/* The voices by the console's own count of them, which is what the log names a voice by and what
 * a test asks to hear one by. */
#define RG_SQUARE_VOICES 2
#define RG_WAVE_VOICE 3
#define RG_NOISE_VOICE 4

/* The rules the voices keep and every sound the game makes itself, as numbers (the lowering writes
 * them; see rg_sound.c for the layouts). */
extern const int32_t rg_game_sound_rules[];
/* A game with a part that reads its wave from the start file writes it into this table as it
 * starts (the music feature does, through its own header), and defines RG_WAVEFORMS_WRITABLE
 * before this header. */
#ifdef RG_WAVEFORMS_WRITABLE
extern int32_t rg_game_waveforms[];
#else
extern const int32_t rg_game_waveforms[];
#endif
/* On a console whose voices read sound memory, the wave numbered +which+ (just written from the
 * start file into +waveforms+) written into its loop of +memory+, the game's sound memory
 * (rg_spu.c). */
void rg_spu_fill_wave(int32_t *memory, const int32_t *waveforms, int32_t which);
/* On such a console, a recording whose samples, hold or length are read from the start file, encoded
 * into the loops of +memory+ kept for it (PS1::SoundMemory.laid_out_at_start), as the build encodes
 * one written in the game: once through, and laid out round its way back. +recordings+ is the mixer's
 * table of recordings, whose length for it is filled already; +spu_recordings+ the table of where each
 * recording is in sound memory, its way back filled already where it is read from the file (by the
 * mix feature's fills of holds and backs); +recording_samples+ the mixer's samples, filled already.
 * Each is handed in, so this file names nothing of the mix feature's. +rules+: the recording's
 * number, where its samples start, and where its loop played once through and its loop played
 * holding start, in 8-byte steps, -1 for a way it is never played. */
void rg_spu_fill_recording(int32_t *memory, const int32_t *recordings, const int32_t *spu_recordings, const int8_t *recording_samples,
                           const int32_t *rules);
extern const int32_t rg_game_beeps[];
extern const int32_t rg_game_waves[];
extern const int32_t rg_game_hits[];

/* The sound switched on, and beep number +which+ of the game's beeps (numbered by the lowering and by
 * the test reading the log the same way, so the number is all that needs saying). */
void rg_sound_enabled(void);
void rg_sound_beep(int32_t which);

/* `wave`: the wave voice plays number +which+ of the things the game tells it to, until it is
 * told something else. And `stop_wave`, which switches the voice off. */
void rg_sound_wave(int32_t which);
void rg_sound_stop_wave(void);

/* `noise`: hit number +which+ of the game's hits, on the noise voice. */
void rg_sound_noise(int32_t which);

/* The sound features' share of one frame, at the start of each frame (rg_frame_begins): the
 * mixer's slice, then the tune, then every sounding note's shape, for the features a game has. */
void rg_sound_frame(void);

/* Something is played where the game asks for it at once (`now: true`): the game's own sound
 * so far is heard first, and what is made until the end is made at the blank that started the pass. */
void rg_sound_play_own_for_here(void);
void rg_sound_play_own_at_blank(void);
void rg_sound_log_at_pass_end(void);

/* The run stops in a pass: the game's own sound it made is heard, as the pass's end would hear it. */
void rg_sound_finish_run(void);

/* The sound program's timer wake number +wake+ runs, +distance+ units of its clock past the blank that
 * started the pass: what the log says next is made there. */
void rg_sound_log_at_wake(int32_t wake, int64_t distance);

/* What the sound features print of their own state for a windowless run (rg_headless.c). */
void rg_sound_print_moment(void);

/* The sound of the frame that has just been played, the left speaker's written to +left+ and the
 * right's to +right+ (room for RG_SOUND_FRAME_MOST each); gives back how many each. Asked once a
 * frame, at the frame's end and before rg_frame_begins starts the next: a beep the game made
 * during the frame is then in that frame's sound, where the console plays it, and not a frame
 * behind. */
int32_t rg_sound_render_frame(int16_t *left, int16_t *right);

/* One line of the sound log, said the way printf says it, handed to the driver as it happens. */
void rg_sound_log(const char *format, ...);
/* A play or stop of a sound an FM chip makes, to be heard at the end of the pass with the game's
 * own sounds (runtime_features/mix). */
void rg_sound_chip(int32_t which);

/* Only voice +voice+ is heard from now on — 1 or 2 for a square voice, RG_WAVE_VOICE,
 * RG_NOISE_VOICE — or every voice for 0: how a test listens to one voice at a time. */
void rg_sound_hear_only(int32_t voice);

/* The frame sequencer's first tick falls +samples+ (1 to 750) into the run, where it would fall 656 in: how a check
 * against the console gives the desktop sound the console's own phase. */
void rg_sound_start_sequencer_at(int32_t samples);

#endif
