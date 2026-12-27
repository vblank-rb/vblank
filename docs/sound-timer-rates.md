# How often retail sound drivers woke, per console

What rate (wakes a second) each console's common music and effects drivers ran at, whether that
came from a timer or once a frame from the vertical blank, and whether the console's own timer can
count that rate in whole clock cycles. Written to choose a default wake rate for a game with no
original to match.

Every claim names the file or page that owns it. Where a claim could not be followed to its owner,
it is in "Not verified" at the end and nowhere else. Source files were read on 2026-12-21 from the
branches named in each link.

## Summary

| Console | Common habit | Rate | Exact in whole cycles of the console's clock? |
|---|---|---|---|
| Game Boy Advance | Once a frame, from the vertical blank interrupt | 59.7275 a second (one frame is 280,896 cycles) | The frame is, and a timer can count it: 280,896 = 64 x 4,389. 60 is not. |
| Game Boy Color | Once a frame, from the vertical blank (the two Pokemon engines) | 59.73 a second (70,224 dots) | The frame is. No single timer setting counts a frame (see below). 64 a second is exact on the timer. |
| Super Nintendo | A timer on the sound unit; no vertical blank reaches it | N-SPC steps at 500 a second and scales tempo from there | Exact in the sound unit's own clock, not in the 21,477,270 master clock (a separate resonator) |
| Sega Genesis | Once a frame, from the vertical blank interrupt (Z80 drivers) | 59.92 a second (896,040 master cycles) | The frame is. 60 is not. Timer B cannot count a frame exactly. |
| DOS | A timer: the PC's PIT, set by the game | 700 a second for id's AdLib music in Wolfenstein 3D, 140 a second for the music in Keen Dreams | No. 1,193,182 does not divide by 70, 140, 560 or 700. |
| PlayStation | libsnd: the vertical blank or a root counter, chosen with SsSetTickMode | 60 (the vertical blank), 120 or 240 | 120 and 240 are exact in system clock cycles; the vertical blank is not. |

The operator's leads, checked:

- GBA once a frame: confirmed, from pret/pokeemerald.
- GBC "once a frame, or 64 a second on the timer": once a frame is confirmed. 64 a second on the
  timer is exact on the hardware but no driver that used it was found.
- SNES timer 0 at a divisor of 0x10, so 500 a second: 500 a second is confirmed for Super Mario
  World's driver, but through a reimplementation, not the driver's own source. The divisor 0x10 was
  found only as a Konami variant's default.
- Genesis ticked from the frame interrupt: confirmed for Sonic 2 and Sonic 3 & Knuckles. No driver
  that used YM2612 Timer B was found.
- DOS 560 or 700: 700 is confirmed from the Wolfenstein 3D source. 560 is on a community wiki only.
  The Keen Dreams source does not run music at 560.
- PlayStation tick modes: the modes are 60, 240, 120, 50 and the vertical blank. 1000 is not a
  named mode.

## Game Boy Advance

**Habit: once a frame, from the vertical blank interrupt.**

- `src/main.c`, `VBlankIntr`, in
  [pret/pokeemerald](https://github.com/pret/pokeemerald/blob/master/src/main.c): the vertical
  blank interrupt calls `m4aSoundMain()` once, after the graphics copies and DMA requests.
- `src/m4a_1.s`, `SoundMain`, in
  [pret/pokeemerald](https://github.com/pret/pokeemerald/blob/master/src/m4a_1.s): `SoundMain`
  reads `o_SoundInfo_MPlayMainHead` and runs each music player once per call. So one call is one
  wake of the music code and the mixer.
- `src/m4a_1.s`, `MPlayMain`: it adds `tempoI` to `tempoC` and steps the music one tick for every
  150 it takes off `tempoC`. `src/m4a.c` sets the tempo at `MPlayStart` to `tempoD = 150`,
  `tempoI = 150`. So the default tempo is one music tick per wake, and a higher tempo runs several
  ticks in one wake. The driver never wakes faster than the frame.
- `src/m4a.c`, `SampleFreqSet`: `pcmFreq = (597275 * pcmSamplesPerVBlank + 5000) / 10000`, with
  the comment "LCD refresh rate 59.7275Hz". The mixer makes `pcmSamplesPerVBlank` samples a frame
  (224 at the 13,379 a second mode, from `gPcmSamplesPerVBlankTable` in `src/m4a_tables.c`).
  `REG_TM0CNT_L = -(280896 / pcmSamplesPerVBlank)` gives that sample timer a reload of 1,254
  cycles.
- `m4aSoundVSync` (`src/m4a_1.s`, called from `VCountIntr` in `src/main.c`) is a second, separate
  wake. It only restarts the sound DMA every `pcmDmaPeriod` frames. It does not read music.

**Timer arithmetic.** [GBATEK](https://problemkaputt.de/gbatek.htm), "GBA Timers": four 16-bit
timers, prescaler F/1, F/64, F/256, F/1024, F = 16.78 MHz (16,777,216). "LCD Video Controller
Timing": 228 lines, 280,896 cycles, about 59.737 Hz (GBATEK's figure; 16,777,216 / 280,896 is
59.7275). 280,896 = 64 x 4,389, so a timer at F/64 with a reload of 4,389 counts exactly one frame.
64 a second is 262,144 cycles and exact at F/1. 60 a second is 279,620.27 cycles and is not.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** once a frame, from the vertical blank, at one music tick
per wake.

## Game Boy Color

**Habit: once a frame, from the vertical blank.**

- `home/vblank.asm`, `VBlank`, in
  [pret/pokecrystal](https://github.com/pret/pokecrystal/blob/master/home/vblank.asm): the header
  comment says "VBlank has been hijacked to act as the main loop ... joypad input and sound
  functions are executed". Every handler (`VBlank0` to `VBlank6`, and `VBlank_SoundOnly`) calls
  `_UpdateSound`.
- `home/vblank.asm`, `VBlank`, in
  [pret/pokered](https://github.com/pret/pokered/blob/master/home/vblank.asm): it calls
  `Audio1_UpdateMusic`, `Audio2_UpdateMusic` or `Audio3_UpdateMusic` by bank, once a vertical
  blank.
- [hUGEDriver](https://github.com/SuperDisk/hUGEDriver) `README.md`: "calling `hUGE_dosound` at a
  regular interval (usually on VBlank, the timer interrupt, or simply in your game's main loop)".
  This is the one first-party statement found that a timer interrupt is a normal home for a Game
  Boy driver. It gives no rate.

**Timer arithmetic.** [Pan Docs](https://gbdev.io/pandocs/Timer_and_Divider_Registers.html),
"FF07 - TAC": the timer counts at 4,096, 262,144, 65,536 or 16,384 a second in normal speed (256, 4,
16 or 64 M-cycles). `TIMA` is 8 bits and reloads from `TMA`. The 4,096 setting with `TMA` = 192
gives 4,096 / 64 = 64 a second, exactly 65,536 cycles of the 4,194,304 clock.
[Pan Docs](https://gbdev.io/pandocs/Specifications.html) says the vertical sync is 59.73 Hz, and
"Rendering" gives 70,224 dots a frame. 70,224 = 16 x 4,389, so one frame is at least 4,389 ticks of
the fastest timer setting, more than the 256 that `TIMA` counts. No setting counts a frame in one
interrupt.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** once a frame from the vertical blank. 64 a second on the
timer is available and exact, but nothing read shows a retail driver doing it.

## Super Nintendo

**Habit: a timer on the sound unit.** The sound unit (SPC700) runs its own program and has no
vertical blank input: the main processor reaches it through four I/O ports only
([fullsnes](https://problemkaputt.de/fullsnes.htm), the SPC700 register list at `00F1h` to
`00FFh`). That the sound unit has no
vertical blank line is read from the register list there, not from a sentence that says so.

- Timer registers, [fullsnes](https://problemkaputt.de/fullsnes.htm), "00FAh - T0DIV": timers 0
  and 1 count a clock of 8,000 a second divided by the value in `T0DIV`/`T1DIV` (1 to 255, 0 is
  256); timer 2 counts 64,000 a second. "APU oscillator 24.576MHz; SPC700 cpu clock 1.024MHz
  (24.576MHz/24); SPC700 timer 0+1 8000Hz (24.576MHz/24/128)". The
  [SNESdev wiki](https://snes.nesdev.org/wiki/S-SMP) says the same for `$FA`.
- Super Mario World's driver, through
  [snesrev/smw](https://github.com/snesrev/smw/blob/master/src/smw_spc_player.c)
  `src/smw_spc_player.c`, `SmwSpcPlayer_GenerateSamples`: the music code runs once for every 64
  output samples (`Spc_Loop_Part2(p, p->timer_cycles >> 6)`, with the comment "sample rate
  32000"). 32,000 / 64 = 500 a second, which is timer 0 at a divisor of 16 (0x10). This file is a
  reimplementation of the driver, and its `Spc_Loop_Part2` is checked against an emulated copy of
  the real driver's program counter in the same file. It is not the driver's own source.
- Tempo, same file: `Spc_Loop_Part2` adds `ticks * HIBYTE(tempo)` to `main_tempo_accum` and runs
  `Music_Process` when the sum reaches 256. So one wake of 500 a second runs a music tick when the
  tempo byte has accumulated 256, which is 500 x tempo / 256 music ticks a second. Effects run on
  their own accumulator with a rate byte of 0x38.
  [SnesLab](https://sneslab.net/wiki/N-SPC_Engine), "4.16 Tempo (VCMD $E7)": "xx defines one tempo
  tick as one timer 0 tick multiplied by 256x".
- Other drivers: [SNES Development Wiki](https://wiki.superfamicom.org/nintendo-music-format-(n-spc)),
  N-SPC page, "Early titles from Konami": "timer0 the period has been set to `$10`, [Gradius 3] or
  `$20` if you have set". That is where a divisor of 0x10 is stated. The same page says the player
  "seems to vary slightly from game to game".

**Timer arithmetic.** The sound unit does not run from the 21,477,270 master clock.
[SNESdev wiki, Timing](https://snes.nesdev.org/wiki/Timing): the sound unit "runs on its own clock,
independent of the main CPU"; the resonator is "usually found to be ~0.25% higher than specified".
"DAC samplerate: 32000 Hz by specification ... varies from console to console anywhere from 32000 Hz
to 32160 Hz". In its own cycles, timer 0 at a divisor of 16 is exactly 1,024,000 / 2,048 = 500 a
second. In master-clock cycles there is no exact count, because there is no fixed ratio. The
picture frame is 357,366 master cycles (fullsnes, "NTSC frame rate 60.09880627Hz
(21.477270MHz/(262*1364-4/2))"), and 60 a second is not a whole number of master cycles.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** timer 0 at a divisor of 16 (500 a second), with the music
stepped by a tempo accumulator, as N-SPC does.

## Sega Genesis

**Habit: once a frame, from the vertical blank interrupt.**

- `s2.sounddriver.asm`, `zVInt`, in
  [sonicretro/s2disasm](https://github.com/sonicretro/s2disasm/blob/master/s2.sounddriver.asm): the
  Z80 interrupt entry (`org 38h`) is commented "This is called every VBLANK (38h is the interrupt
  entry point, and VBLANK is the only one Z80 is hooked up to.)". It runs `zUpdateMusic` and the
  effects once.
- Same file, `TempoWait`: "Tempo works as divisions of the 60Hz clock ... a tempo of 80h will
  update every other frame, or 30 times a second." The tempo byte is added to `TempoTimeout` once a
  frame and the music steps when the sum does not carry.
- Same file, `.pal_timer`, `zPALUpdTick`: a PAL console runs `zUpdateMusic` twice every sixth frame
  "to sort of keep up". So the driver counts frames at 60 and the 50 a second console is patched.
- `Sound/Z80 Sound Driver.asm`, `zVInt`, in
  [sonicretro/skdisasm](https://github.com/sonicretro/skdisasm/blob/master/Sound/Z80%20Sound%20Driver.asm):
  Sonic 3 & Knuckles does the same: `zUpdateEverything` once from `zVInt`, with a `zPalDblUpdCounter`
  for PAL. A comment at `zFM3Settings` says it "is read in Z80 Type 1 for YM timer-related
  purposes", so an earlier Z80 driver type did read the YM2612 timers. That is the only hint found
  of a Timer B driver, and the driver it names was not read.
- Sonic 1, `sonic.asm`, in
  [sonicretro/s1disasm](https://github.com/sonicretro/s1disasm/blob/master/sonic.asm): the comment
  at the `Queue Sound Routines` include says sound commands are queued "to be executed by the sound
  driver during VBlank".

**Timer arithmetic.** Frame: [SpritesMind forum](https://gendev.spritesmind.net/forum/viewtopic.php?f=22&t=519),
"Megadrive video timings": "a 'line' is 3420 Mcycles", "framerate is 53693175/3420/262 = 59.92 fps".
A frame is 3,420 x 262 = 896,040 master cycles. 60 a second is 894,886.25 and is not whole. The
YM2612 timers: the Sega manual as transcribed at
[SMS Power](https://www.smspower.org/maxim/Documents/YM2612), "Register 26H - Timer B": "288 x (256 -
Timer B) microseconds", "Timer A = 18 x (1024 - Timer A) microseconds". The same page says "the
system has two software timers, which may be used as an alternative to the Z80 VBLANK interrupt.
Unfortunately, these timers do not cause interrupts - they must be read by the software", and "No
one at Sega has used the timer feature". The longest Timer B period is 73.44 ms, so a frame
(16.7 ms) is within its range, but its step of 288 microseconds is 1.7 percent of a frame. If the
chip clock is the 68000's (master / 7), Timer B steps 16 x 144 x 7 = 16,128 master cycles, and 55 steps
is 887,040 against a frame of 896,040. The chip clock ratio is not in the pages read (see "Not
verified"), so treat that last figure as derived.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** once a frame from the vertical blank, at the console's
59.92 a second.

## DOS

**Habit: a timer, the PC's PIT, which the game sets itself.** DOS has no sound driver in the box.
Each game's sound code programs PIT channel 0 and runs from its interrupt.

- `WOLFSRC/ID_SD.C`, `SDL_SetTimerSpeed`, in
  [id-Software/wolf3d](https://github.com/id-Software/wolf3d/blob/master/WOLFSRC/ID_SD.C):
  `rate = TickBase * 10` (700 a second) while AdLib music or the Sound Source plays, `TickBase * 100`
  (7,000 a second) for digitized PC speaker sound, and `TickBase * 2` (140 a second) otherwise.
  `WOLFSRC/ID_SD.H` has `#define TickBase 70 // 70Hz per tick - used as a base for timer 0`.
- `WOLFSRC/ID_SD_A.ASM`, `SDL_t0FastAsmService` ("Timer 0 ISR for 700Hz interrupts"): every
  interrupt runs the AdLib sequencer (the IMF stream, `sqHack`), and every fifth one (`count_fx` =
  5, so 140 a second) runs effects. Every tenth one counts game time at 70 a second. So Wolfenstein
  3D's IMF music is 700 a second.
- `id_sd.c`, `SDL_t0Service`, `t0CountTable[] = {2,2,2,2,10,10}` and `SDL_SetIntsPerSec`, in
  [keendreams/keen](https://github.com/keendreams/keen/blob/master/id_sd.c) (Keen Dreams): the timer
  runs at `TickBase * t0CountTable[SoundMode]`, 140 a second for PC speaker, AdLib and Sound
  Blaster, 700 for Sound Source. The AdLib music call runs when `alcount` falls to 0, reloaded to
  `t0CountTable[SoundMode] / 2`, so one tick on those modes (140 a second). So Keen Dreams plays
  IMF music at 140 a second, not 560.
- id's PIT constant is not the PIT's real clock: Wolfenstein 3D divides 1,192,030 and Keen Dreams
  1,192,755, where the PIT counts 1,193,182. The divisor for 700 is 1,702, a real rate of 701.05 a
  second.
- [ModdingWiki, IMF Format](https://moddingwiki.shikadi.net/wiki/IMF_Format), "Timing": IMF files
  exist at 280 Hz (Duke Nukem II), 560 Hz (Bio Menace, Commander Keen, Cosmo's Cosmic Adventures,
  Monster Bash, Major Stryker) and 700 Hz (Blake Stone, Operation Body Count, Wolfenstein 3-D,
  Corridor 7), and the speed "is determined by the game, not the IMF file". Only 700 was confirmed
  against source. The 560 and 280 rows are the wiki's word.
- [ModdingWiki, OPL chip](https://moddingwiki.shikadi.net/wiki/OPL_chip): the chip's timers have a
  resolution of 80 and 320 microseconds, and "Timer interrupts are not wired to any IRQ". So a DOS
  driver that wanted to wake from the sound chip would have to poll, and the games read here use
  the PIT.

**Timer arithmetic.** The PIT input is 1,193,182 Hz (the
[OSDev wiki](https://wiki.osdev.org/Programmable_Interval_Timer), "Programmable Interval Timer";
reached by search only, the page itself refused a direct read). 1,193,182 does not divide by 70, 140,
560 or 700, so a game with that rate gets the nearest whole divisor: 70.002, 140.012, 560.18 and 700.22
a second at the exact divisors, and the real rates are a little different again (above). The VGA
dot clock (25,175,000) is a separate crystal from the PIT and has no whole ratio to it.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** 140 a second. It is Keen Dreams' music rate, Wolfenstein
3D's effects rate, and two wakes in each frame of the 70 a second VGA mode (the 70 comes from id's
`TickBase`, not from a display document read here).

## PlayStation

**Habit: libsnd's tick mode, set once with `SsSetTickMode`.** Sony's own documentation was not
found. Everything below comes from the decompilation of the PsyQ library that Castlevania:
Symphony of the Night links
([Xeeynamo/sotn-decomp](https://github.com/Xeeynamo/sotn-decomp/tree/master/src/main/psxsdk/libsnd),
`sstick.c`, `ssstart.c`, `tempo.c`, and `include/psxsdk/libsnd.h`).

- `libsnd.h`: `SS_NOTICK 0x1000`, `SS_NOTICK0 0`, `SS_TICK60 1`, `SS_TICK240 2`, `SS_TICK120 3`,
  `SS_TICK50 4`, `SS_TICKVSYNC 5`. The header says `SsSetTickMode` "Sets the resolution of a tick.
  Call this function only once before calling SsSeqOpen(), SsSepOpen() or SsStart()". With a mode
  that calls `SsSeqCalledTbyT()` automatically, `SsStart` makes it be "called each tick".
- `sstick.c`, `SsSetTickMode`: stores the tick rate in `VBLANK_MINUS` (60, 50, 120, 240) and uses
  the video mode (`GetVideoMode`) to pick NTSC or PAL. A number of 6 or more is taken as a rate.
  `tempo.c` divides the tempo by `VBLANK_MINUS * 60`, so the tick rate is the unit tempo is
  counted in.
- `ssstart.c`, `_SsStart`: `SS_TICK60` on an NTSC machine becomes the vertical blank mode
  (`VSyncCallback`), so 60 here is "once a frame". `SS_TICK120` sets root counter 2 to a target of
  0x89D0 (35,280), `SS_TICK240` to 0x44E8 (17,640). A tick mode of 60 on PAL, or any number below 70, sets
  root counter 2 to `0x204CC0 / rate` and calls the sequencer on every second interrupt.
- [psx-spx](https://psx-spx.consoledev.net/timers/), "Timers": timer 2 counts the system clock,
  optionally divided by 8. 33,868,800 / 8 = 4,233,600, so 4,233,600 / 35,280 = 120.000 and
  4,233,600 / 17,640 = 240.000: both exact in system clock cycles. 60 a second is 564,480 cycles and
  exact too, but the vertical blank is not counted by the system clock:
  [psx-spx, GPU](https://psx-spx.consoledev.net/graphicsprocessingunitgpu/), "Vertical Refresh
  Rates", gives 59.940 Hz interlaced and 59.826 Hz not interlaced on an NTSC video clock, derived
  from "Video Clock = 53.222400MHz (44100Hz*300h*11/7)" over 263 lines of 3,413 video cycles.
- Which mode games used: the same decompilation calls `SsSetTickMode(SS_TICK60)` in Symphony of the
  Night (`src/dra/sound.c`, `SoundInit`) and in
  [hansbonini/psx_tomba](https://github.com/hansbonini/psx_tomba) (`src/main/audio/sound.c`). Two
  games is not "commonly", and no count across games was made.

**The retail habit (a plain `sound_driver` wakes at the rate in "What the code wakes at"):** once a frame from the vertical blank (`SS_TICK60`, the
mode both games read here chose). 240 a second is exact on the system clock and a finer tick if a
game needs one.

## What the code wakes at

A plain `sound_driver` wakes at the rate in `Console::Description#sound_timer_rate`, and that is not
always the retail habit below. The PlayStation wakes once a frame, as its retail drivers did. Three
consoles still wake twice a frame: a score ticks 60 times a second (`Audio::Score::FRAME_RATE`), a
frame comes a little under 60 times, and their default is the rate it had when one wake walked one
tick at most. A wake that walks every due tick (`Console::Description#sound_walks_every_due_tick`)
keeps a score's time at once a frame, and steps a wobble, a swell and a shape as often as the old
once-a-frame sound did.

| Console | What a plain `sound_driver` wakes at | Once a frame, the retail habit |
|---|---|---|
| Game Boy Advance | 16,777,216 / 140,448 a second, twice a frame | what the table below records |
| Game Boy Color | 4,194,304 / 35,112 a second, twice a frame | what the table below records |
| Super Nintendo | 125 a second (timer 0 at a divisor of 64), faster for faster ticks | not the habit: the sound unit has no vertical blank |
| Sega Genesis | 53,693,175 / 448,020 a second, twice a frame | what the table below records |
| DOS | 140 a second on the PC's interval timer | as below |
| PlayStation | once a frame, 33,868,800 / 566,122 a second (`SS_TICK60`) | the same |

The Super Nintendo does not wake at its drivers' common 500, nor at 250. Measured in bsnes by its
phase marks, a wake of this library's sound program at 250 takes 1.1 periods for a plain four part
song or a three part song that fades, and more with effects asked as a note starts; at 500 a three
part song takes up to 1.65. At 125 only the dearest games run past a period, such as six effects
started again on every pass over four parts, and the build warns of them. A wake is not promised
to end in its period. A wake plays one tick, so a game whose song ticks faster than 125 a second
wakes at the slowest timer that holds its ticks, as does a game with an effect that fast on a driver
that counts its effects. An effect laid out on the wakes ticks once on each, whatever its tempo.
250 and 500 are the divisors 32 and 16 of the N-SPC page.

A game that matches an original's driver names that rate with `interrupts_per_second:`.

## Recommended defaults

These are the retail habits, what a game with an original would match. The code's own rates are
above.

| Console | Default wake rate | Why |
|---|---|---|
| Game Boy Advance | Once a frame, vertical blank | MP2K does it; a tick per wake at the default tempo |
| Game Boy Color | Once a frame, vertical blank | Both Pokemon engines do it; the only timer rate that is exact is 64 a second |
| Super Nintendo | 500 a second on timer 0 (divisor 16), tempo accumulated | The sound unit has no vertical blank; this is Super Mario World's step |
| Sega Genesis | Once a frame, vertical blank | Sonic 2 and Sonic 3 & Knuckles; no Timer B driver found |
| DOS | 140 a second on the PIT | Keen Dreams' music and Wolfenstein 3D's effects rate; 700 a second where an IMF tune is authored at that speed |
| PlayStation | Once a frame, vertical blank (`SS_TICK60`) | The mode both games read here chose; 240 a second is exact if finer is needed |

These are judgments from the sources above, not a measurement across all retail games.

## Not verified

- **GBC 64 a second on the timer.** The rate is exact on the hardware (Pan Docs), but no retail
  driver found uses it. Only hUGEDriver's README names the timer interrupt, with no rate.
- **SNES divisor 0x10 in Nintendo's driver.** Found only as a Konami variant default on the SNES
  Development Wiki. The 500 a second figure for Super Mario World is read through snesrev/smw, a
  reimplementation, not through a disassembly of the SPC700 program. No Super Mario World SPC700
  disassembly was found. Nintendo's own Book I manual could not be fetched (archive.org returned
  an error page).
- **SNES 32,040 samples a second.** Not in the sources read. The SNESdev wiki gives a nominal
  32,000 and a range of 32,000 to 32,160.
- **Genesis Timer B drivers.** No driver (GEMS, Echo, others) was found that wakes from YM2612
  Timer B. The GEMS source search turned up only research tools. The SMS Power manual page says
  "No one at Sega has used the timer feature", which is the manual's claim about Sega's own games.
- **The YM2612 clock ratio.** That the chip runs at the 68000's clock (master / 7) and a sample is
  144 clocks was not read from a source in this pass. The 288 microsecond step in the Sega manual
  would match an 8 MHz clock, not 7.67 MHz (which gives 300.4), so the manual and the ratio
  disagree by about 4 percent and neither was resolved. The Timer B figure in master cycles above
  rests on the ratio.
- **Genesis frame and clock figures** come from a forum thread (Charles MacDonald and Eke on the
  SpritesMind forum), not from a first-party Sega document. Sega Retro could not be read.
- **DOS 560 a second.** Only on ModdingWiki. The only id source released for Commander Keen is Keen
  Dreams, which runs music at 140. Keen 4 to 6 and Apogee's own drivers were not read. 280 a second
  for Duke Nukem II is also the wiki's word.
- **DOS PIT clock and VGA frame.** The 1,193,182 figure was reached by a search result for the OSDev
  page, not by reading it (the page returned a block page). The VGA dot clock and the 70 a second
  frame it gives were not checked against a VGA document.
- **Doom and other DOS drivers (DMX, Miles).** Not read; DMX is not published as source and the Doom
  wiki refused a read.
- **PlayStation libsnd.** No Sony or PsyQ document was found. The tick modes come from a
  decompilation, and its default state (a stored tick of 60 with the `SS_NOTICK` flag set, in
  `ssstart.c`, which makes `_SsStart` install nothing so the game calls `SsSeqCalledTbyT` itself)
  is read from the initial values, not from a document. A 1,000 a second mode does not exist among
  the named modes; whether a numeric rate that high works was not tested. Only two games' choice of
  mode was read.
