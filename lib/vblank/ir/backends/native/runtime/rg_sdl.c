/*
 * The runtime with a window, through SDL3: what a player runs.
 *
 *   ./pong                               play it
 *   ./pong --headless FRAMES             the same program with no window (see rg_headless.c)
 *   ./pong --trace 2> buttons.log        play it, and write down what the window made of the buttons
 *   ./pong --scripted-keys FRAMES < keys play frames frames with keys pressed from a script (tests)
 *   ./pong --frame-times                 play it, and say at the end how evenly its pictures were shown
 *   ./pong --refresh-rate 144            choose its pacing as for a monitor of that rate (this one still
 *                                        refreshes at its own, so a rate above it plays the game slow)
 *   ./pong --counted-clock               pace by a clock that counts its waits and never sleeps (tests)
 *   ./pong --save-file my.sav            keep the game's save in that file, in place of the usual one
 *   ./pong --settings-file my.txt        read and write the window's settings (see the settings) in that
 *                                        file alone, in place of the usual ones
 *   ./pong --config-dir DIR              keep the settings files in that folder, in place of the usual one
 *   ./pong --usual-settings              with --scripted-keys, use the usual settings files as a player's run does
 *   ./pong --window-picture shot.bmp     with --scripted-keys, save the window as it ends (menu and all)
 *   ./pong --told told.txt               write a line in told.txt for each box the window tells the
 *                                        player something in, and for each box of the system's (tests)
 *   ./pong --start-up                    with --scripted-keys, play the console's start-up first, as a
 *                                        player's run does where it has the BIOS (tests)
 *
 * A script (--scripted-keys) is a line a frame: the console buttons held, as a number (a=1, b=2, select=4,
 * start=8, right=16, left=32, up=64, down=128, r=256, l=512), and then any of these words, each pressed
 * through the window's own loop as a player's fingers would:
 *
 *   key:NAME keydown:NAME keyup:NAME            a key by SDL's name for it, "_" for a space (Right_Shift)
 *   hotkey:NAME hotkeydown:NAME hotkeyup:NAME   the key a hotkey is on now: pause, step, frame_rate,
 *                                               fullscreen, mute, menu, fast_forward
 *   panel:NAME                                  open or shut a window of the menu: variables
 *
 * While the game is paused a line is read for each time round the pause, and a script that runs out
 * while paused ends there.
 *
 * The game owns the loop. A game waits for the next frame wherever it likes — at the top of its
 * game loop, or deep inside a routine that runs before the loop starts — so it cannot hand
 * control back to SDL once a frame and be called again. Instead SDL is driven from inside
 * rg_wait_vblank: show the frame, read the window's events and the buttons, and wait for the
 * next frame's moment to come round. That is SDL3's ordinary main() rather than its callback
 * style, and the game runs on the program's first thread, which is where macOS wants a window
 * looked after.
 *
 * The monitor paces the frames where it can, and the console's clock where it cannot. A game is
 * written to the console's pace, a little under sixty frames a second. On a monitor that
 * refreshes at very nearly a whole number of times that rate, each picture is shown for that
 * many refreshes and the game simply runs at the monitor's pace, a shade fast or slow; rg_pacing.h
 * says which monitors those are and why timing them from the console's clock stutters. The
 * window asks again whenever it is moved to another monitor or its monitor changes rate.
 *
 * On any other monitor the frames are timed from the console's clock. A game a frame or two late
 * then runs its next frames without waiting until it is back on time, so a moment's hitch does
 * not slow the game for good; one more than four frames late (the computer was asleep, the
 * window was being dragged) starts afresh from now instead, rather than racing through the
 * frames it missed.
 *
 * A clock stands behind the monitor too, for when the window is hidden and showing a picture
 * waits for nothing: the game is held to a pace a shade faster than the monitor's, which a monitor
 * that is doing its job never lets it reach (rg_pacing.h again, and keep_under_fastest).
 *
 * The picture is the console's 240x160 screen, its 15-bit colors handed to SDL as they are (SDL
 * has a pixel format for exactly that layout), and scaled up by a whole number with each pixel
 * kept square and sharp — never smoothed — and the window's spare room left black. A game of big
 * pixels (RG_PIXEL_SIZE, rg_console.h) hands over a smaller picture, which is stretched to the
 * console's size first, so its window and its scale are the console's as for any game.
 *
 * The buttons are a gamepad's, and the keyboard is a gamepad. The game is asked one question —
 * which of the console's buttons are down on any gamepad — and the keyboard answers it by
 * pressing the buttons of a gamepad SDL makes up for it (a "virtual joystick"), which is then
 * read exactly as a real one plugged in beside it is. One way in means a real controller needs
 * nothing of its own, and a test that presses keys goes down the same path a player's fingers do.
 * The keyboard's gamepad is player 1's. In a game for several players each real gamepad is the
 * player it took when it was plugged in, and player 2 has keys of their own on the keyboard
 * (rg_window.c keeps both players' keys).
 *
 * The keys start as mGBA's, so a player who has used it already knows them: the arrows for
 * the pad, X for A, Z for B, A and S for the shoulders, Return for Start and Backspace for
 * Select — and Right Shift for Select as well, for a keyboard with no Backspace. A console that has
 * them has W for X, Q for Y and the C key for C. They are read by
 * where they sit on the keyboard, not by what is printed on them. On a gamepad the buttons are
 * where the console has them: A on the right, B below it, X on top, Y and C on the left. Only the
 * buttons the game's console has are read (RG_CONSOLE_BUTTONS). A player can choose others (rg_window.h
 * keeps which key is which button and which gamepad button is which; the menu and the settings
 * file change them). The keyboard's own gamepad always has the console's layout: what a player
 * chooses is which button of a real gamepad is which.
 *
 * The window's own keys, the hotkeys, are keys no console button is mapped to: pause, step a
 * frame, fullscreen, mute, the frame rate, the menu, and fast forward while held. They are looked
 * for before the buttons and never reach the game. A pause holds the game, its sound and its
 * clock where they are and keeps the picture up (hold_while_paused); neither the pacing nor the
 * sound counts the time as the game running late. Fast forward plays several frames for each
 * picture shown and makes no sound meanwhile, rather than a pile of it the speaker plays late.
 *
 * The menu is the library's own (rg_window_menu.h, the same menu vblank run draws), opened with
 * F1 or the key above Tab, or a gamepad's guide button, or its Back and Start together. It is drawn
 * over the picture in the window's own pixels, so its letters are sharp on any screen, and holds
 * the game while it is open. It changes nothing but what the hotkeys and the settings file change,
 * through the plain functions of rg_window.h. Its Developer heading opens a window of the game's
 * variables over the game as it plays (rg_window_menu.h says how it is worked), which this file
 * reads the variables for each time it is drawn (watch_variables). What the window says over the
 * picture (a settings file it could not use, what a shell tells the player, a save file that is not
 * the game's, a game that stopped on a fault) is the menu's drawing too, and the next console button
 * pressed answers it (answer_messages); the last two end the program once answered (tell_and_end).
 * Everything over the picture is drawn here with SDL's renderer: there is no other library for it,
 * and a box of the system's is only for when nothing can be drawn (show_system_box_without_window).
 *
 * The settings are the scale, fullscreen, volume, mute, frame rate, fast forward's speed, the keys,
 * the gamepad buttons and the hotkeys, in one small text file a player can edit (rg_window.h says
 * its format). There is one for everyone who plays any game built this way and one for each game,
 * in folders where this computer keeps a person's settings (rg_settings_root.h says where, and
 * --config-dir names another). Both are read when the window opens, the game's over the player's. A
 * change is written back a moment after it is made (rg_window_settings_due): to the game's file
 * where it has one, which keeps only what it sets itself and what was changed while the game
 * played, so the rest goes on following the player's file; otherwise to the player's, whole. A
 * file that cannot be read is said in plain words, over the picture as the window opens too, and
 * its defaults used: it never stops the window opening. A scripted run (--scripted-keys) uses none
 * unless told one with --settings-file, so a test never depends on the keys of whoever runs it.
 *
 * The sound is made a frame at a time by rg_sound.c and handed to SDL as it is made (at the
 * player's volume, rg_window_apply_volume), which keeps
 * a little of it waiting so a frame that arrives a moment late is not heard as a gap. Where the
 * monitor paces the game a shade fast or slow, the sound is played that much faster or slower,
 * so as much is played as is made. A computer with nothing to play sound through still plays the
 * game.
 *
 * The console's own start-up plays before an Advance game on a computer where the player keeps a
 * copy of the console's BIOS (rg_console_bios.h says where it is looked for): the logo and its
 * chime, run by the BIOS itself in a small emulator of the console (rg_bios_boot.h), its pictures and
 * its sound handed to the window as the game's are. Where there is no BIOS the game starts at once
 * and nothing is said; a file named as the BIOS that cannot be used is said, and the game starts
 * anyway. A scripted run plays it only when told (--start-up), so a test never depends on whether
 * the computer running it has a BIOS; it then prints how many frames it played.
 *
 * The save is a file, for a game that has save memory (rg_save.h): the bytes a cartridge's chip
 * would hold, which is what an emulator calls a .sav file, so one can be carried between the two.
 * It is kept where the operating system keeps a program's own files for the person using the
 * computer, in a folder named for the game, and read once before the game starts. It is written
 * a frame after the game has finished saving, and as the window closes. Writing never touches the
 * file that is there: a new file is written beside it and then takes its place in one step, so a
 * computer that stops part way through leaves the last save whole — the promise a cartridge makes
 * about its own chip.
 */
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rg_driver.h"
#include "rg_list.h"
#include "rg_menu_font.h"
#include "rg_pacing.h"
#include "rg_pause.h"
#include "rg_runtime.h"
#include "rg_save.h"
#include "rg_screen.h"
#include "rg_seats.h"
#include "rg_settings_root.h"
#include "rg_shell.h"
#include "rg_sound.h"
#include "rg_state.h"
#include "rg_window.h"
#include "rg_window_menu.h"
#if RG_CONSOLE_PLAYS_BIOS_START_UP
#include "rg_bios_boot.h"
#include "rg_cartridge_start.h"
#include "rg_console_bios.h"
#endif

/* One frame of the console, in nanoseconds. */
#define FRAME_NS ((Uint64)RG_CONSOLE_TICKS_A_FRAME * 1000000000ull / RG_CONSOLE_TICKS_A_SECOND)

#define BUTTONS 15
/* L2 and R2, the last two buttons: a gamepad's triggers, which can be pulled part of the way. The
 * keyboard's gamepad has no trigger to press, so their keys reach player 1 directly. */
#define FIRST_TRIGGER_BUTTON 13
/* As many gamepads as are read at once, the keyboard's among them. */
#define MOST_PADS 8

/* rg_window.c keeps the keys and gamepad buttons as numbers, so it needs no SDL; these are the
 * numbers it holds, and each is SDL's. */
#define SAME_AS_SDL(name, number) _Static_assert((int)(name) == (number), #name " is not the number rg_window.c holds for it")
SAME_AS_SDL(SDL_SCANCODE_UNKNOWN, RG_NO_KEY);
SAME_AS_SDL(SDL_SCANCODE_ESCAPE, RG_KEY_ESCAPE);
SAME_AS_SDL(SDL_SCANCODE_A, 4);
SAME_AS_SDL(SDL_SCANCODE_C, 6);
SAME_AS_SDL(SDL_SCANCODE_Q, 20);
SAME_AS_SDL(SDL_SCANCODE_W, 26);
SAME_AS_SDL(SDL_SCANCODE_M, 16);
SAME_AS_SDL(SDL_SCANCODE_N, 17);
SAME_AS_SDL(SDL_SCANCODE_P, 19);
SAME_AS_SDL(SDL_SCANCODE_S, 22);
SAME_AS_SDL(SDL_SCANCODE_X, 27);
SAME_AS_SDL(SDL_SCANCODE_Z, 29);
SAME_AS_SDL(SDL_SCANCODE_RETURN, 40);
SAME_AS_SDL(SDL_SCANCODE_BACKSPACE, 42);
SAME_AS_SDL(SDL_SCANCODE_TAB, 43);
SAME_AS_SDL(SDL_SCANCODE_F1, 58);
SAME_AS_SDL(SDL_SCANCODE_F3, 60);
SAME_AS_SDL(SDL_SCANCODE_F11, 68);
SAME_AS_SDL(SDL_SCANCODE_RIGHT, 79);
SAME_AS_SDL(SDL_SCANCODE_LEFT, 80);
SAME_AS_SDL(SDL_SCANCODE_DOWN, 81);
SAME_AS_SDL(SDL_SCANCODE_UP, 82);
SAME_AS_SDL(SDL_SCANCODE_RSHIFT, 229);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_SOUTH, 0);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_EAST, 1);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_WEST, 2);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_NORTH, 3);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_BACK, 4);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_GUIDE, 5);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_START, 6);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_LEFT_STICK, 7);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_RIGHT_STICK, 8);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, 9);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, 10);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_DPAD_UP, 11);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_DPAD_DOWN, 12);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_DPAD_LEFT, 13);
SAME_AS_SDL(SDL_GAMEPAD_BUTTON_DPAD_RIGHT, 14);
_Static_assert(BUTTONS == RG_WINDOW_BUTTONS, "the window and the runtime count the console's buttons differently");

/* The gamepad the keyboard presses has the console's own layout whatever a player has chosen for
 * a real one: A on the right, B below it. Console buttons in the order rg_runtime.h numbers them.
 * C is the left face button, and so is Y except beside a C, as on a real one (RG_Y_PAD_BUTTON). */
static const SDL_GamepadButton keyboard_pad_buttons[BUTTONS] = {
  SDL_GAMEPAD_BUTTON_EAST,           /* a */
  SDL_GAMEPAD_BUTTON_SOUTH,          /* b */
  SDL_GAMEPAD_BUTTON_BACK,           /* select */
  SDL_GAMEPAD_BUTTON_START,          /* start */
  SDL_GAMEPAD_BUTTON_DPAD_RIGHT,     /* right */
  SDL_GAMEPAD_BUTTON_DPAD_LEFT,      /* left */
  SDL_GAMEPAD_BUTTON_DPAD_UP,        /* up */
  SDL_GAMEPAD_BUTTON_DPAD_DOWN,      /* down */
  SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, /* r */
  SDL_GAMEPAD_BUTTON_LEFT_SHOULDER,  /* l */
  SDL_GAMEPAD_BUTTON_NORTH,          /* x */
  (SDL_GamepadButton)RG_Y_PAD_BUTTON, /* y */
  SDL_GAMEPAD_BUTTON_WEST,           /* c */
  SDL_GAMEPAD_BUTTON_INVALID,        /* l2: no button; its key reaches player 1 directly */
  SDL_GAMEPAD_BUTTON_INVALID,        /* r2: the same */
};
static const char *const button_names[BUTTONS] = {"a", "b", "select", "start", "right", "left", "up", "down", "r", "l", "x", "y", "c",
                                                  "l2", "r2"};
_Static_assert(RG_PAD_LEFT_TRIGGER == SDL_GAMEPAD_BUTTON_DPAD_RIGHT + 1, "the triggers' numbers follow SDL's standard buttons");

/* How far trigger +pad_button+ (RG_PAD_LEFT_TRIGGER or RG_PAD_RIGHT_TRIGGER) of +pad+ is pulled, in
 * percent: SDL reads a trigger from 0 to 32767 (SDL_GetGamepadAxis). */
static int trigger_percent(SDL_Gamepad *pad, int pad_button) {
  SDL_GamepadAxis axis = pad_button == RG_PAD_LEFT_TRIGGER ? SDL_GAMEPAD_AXIS_LEFT_TRIGGER : SDL_GAMEPAD_AXIS_RIGHT_TRIGGER;
  int value = SDL_GetGamepadAxis(pad, axis);
  return value <= 0 ? 0 : value * 100 / 32767;
}

/* How far L2 or R2 (+button+) is pulled kept in a player's number, above the buttons' bits,
 * RG_PULL_BITS a trigger from RG_PULL_SHIFT (IR::Buttons.pull_shift): the furthest given, of any key or
 * gamepad of the player's (IR::Buttons.pulls). */
static void keep_pull(uint32_t *number, int button, int percent) {
  uint32_t shift = (uint32_t)RG_PULL_SHIFT + (uint32_t)RG_PULL_BITS * (uint32_t)(button - FIRST_TRIGGER_BUTTON);
  uint32_t field = (1u << RG_PULL_BITS) - 1u;
  uint32_t had = (*number >> shift) & field;
  if ((uint32_t)percent > had) *number = (*number & ~(field << shift)) | ((uint32_t)percent << shift);
}

static SDL_Window *window;
static SDL_Renderer *renderer;
static SDL_Texture *texture;

/* The menu's letters on the screen's card, at the density they were drawn for (0 before the first
 * time), and what the menu last gave to draw. */
static SDL_Texture *menu_letters;
static int menu_letters_density;
static rg_menu_drawing menu_drawing;

/* SDL's numbers for the keys and gamepad buttons that work the menu. The key above Tab opens it as
 * F1 does, while no console button has that key; a gamepad's guide button opens it, and so do its
 * Back and Start pressed together. */
#define MENU_KEY_ABOVE_TAB SDL_SCANCODE_GRAVE
#define PAD_OPENERS_TOGETHER ((1u << SDL_GAMEPAD_BUTTON_BACK) | (1u << SDL_GAMEPAD_BUTTON_START))
/* The buttons down on each real gamepad (by its place in pads[]), and those pressed for the menu,
 * which are kept from the game until they come up: an A that chose Resume is not then the game's
 * a. A bit for each of SDL's gamepad buttons. */
static uint32_t pad_buttons_down[MOST_PADS];
static uint32_t pad_buttons_kept;

static rg_pacing pacing = {0, 0, 1.0}; /* what paces the frames on the monitor the window is on */
static int draws_per_picture = 1;        /* how many times the window is drawn and presented for each picture */
static int display_waits_refreshes;    /* how many refreshes the display waits for each time it is presented; 0 for none */
static Uint64 next_frame_ns;           /* when the next frame is due, on the console's clock */
static Uint64 earliest_next_ns;        /* where the monitor paces: the moment before which the next may not begin */

/* --refresh-rate: the rate to pace for, whatever the monitor reports its own is. */
static double pretended_refreshes_a_second;

/* --counted-clock: the pacing's clock moves only by the waits it asks for, and never sleeps. The
 * moments the pacing reads, waits until and keeps for --frame-times are then a count of the frames
 * it waited out, the same on a busy computer as on an idle one, where the real clock also counts
 * however long the computer was busy elsewhere. What a test asks of the pacing's own rules (a pause
 * is not the game running late) it asks this way, since only a clock nothing else moves gives one
 * answer every time. A player's run never names it, and reads the real clock as ever. */
static int counted_clock;
static Uint64 counted_clock_ns;

/* The pacing's clock now: the real one, or with --counted-clock the waits counted so far. */
static Uint64 pacing_now_ns(void) { return counted_clock ? counted_clock_ns : SDL_GetTicksNS(); }

/* Waits +ns+ on the pacing's clock: sleeps, or with --counted-clock counts it and goes on at once.
 * +precise+ spins the last part of a real sleep, for a wait that must end on time. */
static void pacing_wait_ns(Uint64 ns, bool precise) {
  if (counted_clock) {
    counted_clock_ns += ns;
  } else if (precise) {
    SDL_DelayPrecise(ns);
  } else {
    SDL_DelayNS(ns);
  }
}

/* --frame-times: when each picture was handed to the display, to say at the end how evenly they
 * were shown. A picture a monitor shows twice, or never, is one handed over late or early, and
 * this is the only way to see that without looking at the screen. */
static int timing_frames;
static Uint64 *shown_at_ns;
static size_t shown_count, shown_room;
static long frames_held_by_clock; /* frames the monitor was pacing and the window's own clock had to hold */

/* The picture already up. A picture the game finished that is the same as the one the window is
 * showing is not uploaded and not drawn again: the window shows it as it is, and a still title
 * screen costs the computer and its graphics card next to nothing. +texture_holds+ is the picture
 * in the texture; +window_owed_a_drawing+ marks that something other than the picture asks for the
 * window to be drawn (it was uncovered, resized, moved to another screen, or lost its drawing
 * surface), and +picture_due_ns+ is, where the monitor paces the game, when the picture handed over
 * last is due to be replaced. */
static uint16_t texture_holds[RG_WHOLE_WIDTH * RG_WHOLE_HEIGHT];
static bool texture_has_picture;
static bool window_owed_a_drawing = true;
static Uint64 picture_due_ns;
static long pictures_not_drawn; /* --frame-times: pictures that were the one already up */
static long sound_frames_dropped; /* frames whose sound was thrown away because too much was waiting */
static long sound_ran_dry;        /* times quiet was put in because almost none was */
static int speaker_emptied_on_purpose;    /* the speaker was just emptied by a pause or fast forward, so quiet put in is not "ran dry" */

static SDL_AudioStream *speaker; /* where the sound goes; none on a computer with no sound */

/* How much sound may be waiting to be played, in frames' worth. Two are put in ahead whenever
 * there is less than a frame waiting — at the start, or after the game was held up — so a frame
 * a moment late does not leave the speaker with nothing. More than six waiting means the
 * speaker is behind the game, and a frame's sound is dropped to let it catch up. */
#define SOUND_AHEAD_FRAMES 2
#define SOUND_BEHIND_FRAMES 6
/* Between those two ends, the sound is played a shade faster or slower to keep this many frames'
 * worth waiting (see keep_sound_in_step): what there is just after two were put in ahead of one. */
#define SOUND_WAITING_FRAMES (SOUND_AHEAD_FRAMES + 1)
/* The most it is played faster or slower for that, in parts of a hundred. It has to be more than
 * the game can run ahead of the sound, which is as far as the limit behind the monitor lets it
 * run ahead of the monitor: a nudge that only just matched would settle with as much sound
 * waiting as is thrown away. */
#define SOUND_NUDGE_MOST_PERCENT 3
_Static_assert(SOUND_NUDGE_MOST_PERCENT > RG_FASTEST_PERCENT_OVER_MONITOR, "the sound cannot keep up with the game");

static SDL_Gamepad *pads[MOST_PADS]; /* every gamepad open, the keyboard's among them */
static SDL_Joystick *keyboard_pad;   /* the gamepad SDL makes up for the keyboard to press */
static SDL_JoystickID keyboard_pad_id;
static uint32_t keys_down;           /* the keys down now, player 1's, a bit per button */
static uint32_t keys_tapped;         /* ...and those that went down since the buttons were last read */
static uint32_t second_keys_down;    /* player 2's keys down now, a bit per button */
static uint32_t second_keys_tapped;  /* ...and those that went down since the buttons were last read */
static rg_seats seats;               /* the player each real gamepad is */

/* --trace: say on the error stream what the window made of the buttons. A fault that only shows
 * with a real keyboard or controller cannot be seen by a test, so this is how a person shows it:
 * play, and send what it printed. */
static int tracing;
static uint32_t traced_buttons;
static int traced_frames_left;

/* --scripted-keys: keys pressed from standard input, a line a frame as --headless reads them,
 * but as key events through SDL and the window's own loop. It stops after its frames and prints
 * where the game's variables stand, the way --headless ends. */
static int scripted;
static long frames_to_play;
static long frames_played;
static uint32_t scripted_keys;
/* A script's lines are read from here: a shell's menu is played from a file of its own
 * (--shell-menu-keys), everything else from standard input (NULL). */
static FILE *script_lines;
/* A part of a shell (--part RESULT; rg_shell.c): played with no window, its pictures sent down its
 * standard output to the shell that started it (play_part), and where a game would halt it writes
 * where every variable and list stands into the result file, and ends. --part-fast is an
 * unpacking, played on a thread of its own (play_part_on_thread). */
static const char *part_result_path;
static FILE *part_result;
static int part_fast;
/* A shell's parts shown in this window (rg_shell.h's rg_shell_window, at the foot of this file):
 * true from the window opening until the game has its data pack, the part playing now, and the
 * picture a part last sent, which is what the window shows until the game draws its own. */
static bool showing_shell;
static SDL_Process *part_shown;
static SDL_Texture *part_texture;
static int part_texture_width, part_texture_height;
static int printing_script_end; /* the variables being printed are the script's last word */
static const char *window_picture_file; /* --window-picture: where the window is saved as the script ends */
/* --told: a file that gets a line for each box the window draws to tell the player something, and
 * for each box of the system's it shows: a test's way to see what was told, and how. */
static const char *told_file;
/* What the program ends with when the window is closed or Escape pressed: 0, or 1 while a box says
 * why it is ending (tell_and_end). */
static int status_on_close;

/* The settings (rg_window.h) are kept in a file; the one that changes are written to, and the new
 * file written beside it that then takes its place, as the save is. None for a scripted run that
 * was not given one. */
static char *settings_path;
static char *settings_being_written;
static rg_settings_part settings_written_part; /* a game's own file keeps only its own settings */
static int settings_failure_said;

/* When the game was last handed back its thread, so the time until it next waits is its work. */
static Uint64 game_resumed_ns;

/* The game's variables are being asked for by the menu's developer window (rg_window_watch_note),
 * not printed. */
static int collecting_variables;

/* Fast forward: the frames played since the last picture was shown, and whether it was in force at
 * the last frame (so a change of speed is seen once). */
static int frames_in_slot;
static int was_fast_forwarding;

/* The file the game's save memory is kept in, and the new one written beside it that then takes
 * its place. Neither, for a game with no save memory. */
static char *save_path;
static char *save_being_written;
static int save_failure_said; /* a file that cannot be written is said once, not once a second */

static double in_ms(Uint64 ns) { return (double)ns / 1000000.0; }

/* Save memory written to its file, when it holds something the file does not: whole, to a new
 * file, which is then put in the old one's place. SDL's own renaming replaces a file that is
 * there on every system; C's does not on Windows. */
static void write_save_file(void) {
  if (!save_path || !rg_save_unwritten()) return;
  if (SDL_SaveFile(save_being_written, rg_save_bytes(), (size_t)rg_save_size()) &&
      SDL_RenamePath(save_being_written, save_path)) {
    rg_save_file_written();
    return;
  }
  if (!save_failure_said) fprintf(stderr, "%s cannot write its save to %s (%s)\n", rg_game_title, save_path, SDL_GetError());
  save_failure_said = 1;
}

static int by_length(const void *a, const void *b) {
  Uint64 one = *(const Uint64 *)a, other = *(const Uint64 *)b;
  return (one > other) - (one < other);
}

/* Whether a gap between two pictures is more than two milliseconds from the middle one. */
static int uneven_gap(Uint64 gap, Uint64 middle) { return (gap > middle ? gap - middle : middle - gap) > 2000000; }

/* --frame-times' last word, on the error stream: what paced the frames, whether the sound kept
 * step, and how far apart the pictures were handed to the display. An even run has them all
 * within a millisecond or two of the middle one; the pictures after which a gap was further out
 * than that are named, since a stutter is a clump of those. */
static void report_frame_times(void) {
  if (pacing.refreshes) {
    fprintf(stderr, "pacing: the monitor, %d refreshes a picture, the game at %.4f of the console's speed\n",
            pacing.refreshes, pacing.speed);
    fprintf(stderr, "frames the window's own clock had to hold back: %ld\n", frames_held_by_clock);
    fprintf(stderr, "drawing: each picture is drawn %d time%s, the display waiting for %d refresh%s each time\n", draws_per_picture,
            draws_per_picture == 1 ? "" : "s", display_waits_refreshes, display_waits_refreshes == 1 ? "" : "es");
  } else {
    fprintf(stderr, "pacing: the console's clock, each picture %s\n",
            pacing.waits_for_refresh ? "waiting for a refresh" : "handed over as it is finished");
  }
  if (speaker) {
    /* Quiet is put in once at the start of any run: there is no sound waiting before any is made. */
    fprintf(stderr, "sound: %ld frames thrown away with too much waiting, %ld times quiet was put in with too little\n",
            sound_frames_dropped, sound_ran_dry);
  }
  fprintf(stderr, "pictures shown that were the one already up, so not drawn again: %ld\n", pictures_not_drawn);
  if (shown_count < 2) return;

  /* The gaps between one picture and the next, in the order they came and sorted by length. */
  size_t count = shown_count - 1;
  Uint64 *gaps = malloc(2 * count * sizeof *gaps);
  if (!gaps) return;
  Uint64 *sorted = gaps + count;
  for (size_t i = 0; i < count; i++) sorted[i] = gaps[i] = shown_at_ns[i + 1] - shown_at_ns[i];
  qsort(sorted, count, sizeof *sorted, by_length);
  Uint64 middle = sorted[count / 2];
  fprintf(stderr, "pictures: %zu, %.2f to %.2f ms apart, %.2f in the middle\n", shown_count, in_ms(sorted[0]),
          in_ms(sorted[count - 1]), in_ms(middle));

  size_t uneven = 0;
  for (size_t i = 0; i < count; i++) uneven += (size_t)uneven_gap(gaps[i], middle);
  fprintf(stderr, "uneven (more than 2 ms from the middle): %zu", uneven);
  if (uneven) fprintf(stderr, ", after pictures");
  for (size_t i = 0; i < count; i++)
    if (uneven_gap(gaps[i], middle)) fprintf(stderr, " %zu", i + 1);
  fputc('\n', stderr);
  free(gaps);
}

/* Every way out of the program comes through here, so a save the file does not hold yet is
 * written on all of them. */
static void write_settings_file(void);
static _Noreturn void finish_script(void);

static _Noreturn void quit(int status) {
  /* A shell's part still playing ends with the window that was showing it, and waited for, so it
   * writes nothing after what it left beside the pack is removed. */
  if (part_shown) {
    SDL_KillProcess(part_shown, true);
    SDL_WaitProcess(part_shown, true, NULL);
  }
  if (showing_shell) rg_shell_remove_working_files();
  write_save_file();
  write_settings_file();
  if (timing_frames) report_frame_times();
  SDL_Quit();
  exit(status);
}

static _Noreturn void refuse_to_start(const char *what) {
  fprintf(stderr, "%s cannot start: %s (%s)\n", rg_game_title, what, SDL_GetError());
  quit(1);
}

/* A line in the --told file: +title+, then +words+ with each line break made a space, so a box is
 * one line however many its words fill. */
static void note_told(const char *title, const char *words) {
  if (!told_file) return;
  FILE *told = fopen(told_file, "ab");
  if (!told) return;
  fprintf(told, "%s: ", title);
  for (const char *c = words; *c; c++) fputc(*c == '\n' ? ' ' : *c, told);
  fputc('\n', told);
  fclose(told);
}

/* A box of the system's own, only where the window cannot draw one: everything the window tells the
 * player is a box it draws over its picture (tell_and_end), and this is left for when there is no
 * renderer to draw it with, or drawing failed. A player who started the program from the Finder has
 * no terminal, so the words go somewhere they can be read even then.
 *
 * Why not always one of these. SDL runs a loop of its own until the box is answered, and a shell
 * once put such a box up as it started, before it had read one event: on a Mac the box's button did
 * nothing, the program never came back and had to be force-quit. A program that has read no event
 * has not finished starting as the system sees it. So the events waiting are read before the box
 * goes up, and the box is given no window, since it needs nothing of a window that may not be on
 * the screen. Nobody has seen one answered on a Mac since, which is why it is only the last resort.
 *
 * A run with nobody at it shows none: a script's, or one on SDL's stand-in for a display, where a
 * box with no window would be a real one on the screen of whoever runs the tests. --told is still
 * given its line, so a test sees that one was asked for. */
static void show_system_box_without_window(const char *title, const char *message) {
  note_told("system box", message);
  const char *driver = SDL_GetCurrentVideoDriver();
  if (scripted || (driver && strcmp(driver, "dummy") == 0)) return;
  SDL_PumpEvents();
  char heading[160];
  snprintf(heading, sizeof heading, "%s: %s", rg_game_title, title);
  SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, heading, message, NULL);
}

static _Noreturn void tell_and_end(const char *title, const char *words);

/* The folder a game's save goes in is named for the game, and a folder's name can hold less than
 * a game's title can: a letter, a digit or a space stays, and anything else becomes an
 * underscore. */
static void name_save_folder(char *name, size_t room) {
  size_t length = 0;
  for (const char *c = rg_game_title; *c && length + 1 < room; c++) {
    name[length++] = SDL_isalnum((unsigned char)*c) || *c == ' ' ? *c : '_';
  }
  name[length] = '\0';
  if (length == 0) SDL_strlcpy(name, "game", room);
}

/* Decides where the save is kept, for a game that has save memory: the file +asked+ for
 * (--save-file), or else save.sav in the game's own folder among the files the operating system
 * keeps for each program and each person — which SDL finds, and makes if it is not there. */
static void choose_save_file(const char *asked) {
  if (rg_save_size() == 0) return;
  if (asked) {
    save_path = SDL_strdup(asked);
  } else {
    char game[64];
    name_save_folder(game, sizeof game);
    char *folder = SDL_GetPrefPath("vblank", game);
    if (!folder) refuse_to_start("the folder for its save cannot be made");
    if (SDL_asprintf(&save_path, "%ssave.sav", folder) < 0) save_path = NULL;
    SDL_free(folder);
  }
  if (!save_path || SDL_asprintf(&save_being_written, "%s.writing", save_path) < 0) {
    refuse_to_start("there is no room for the name of its save file");
  }
}

/* Reads the save the last run left, before the game starts. No file there is a new cartridge.
 * A file that is there and cannot be read, or that save memory does not take
 * (rg_save_take_file), is another game's or a damaged one, and the game does not start:
 * carrying on would write over it. That is told in a box in the window, and the program ends
 * once it is answered. */
static void read_save_file(void) {
  if (!save_path || !SDL_GetPathInfo(save_path, NULL)) return;
  size_t size = 0;
  void *held = SDL_LoadFile(save_path, &size);
  if (held && rg_save_take_file(held, size)) {
    SDL_free(held);
    return;
  }

  char why[160];
  if (rg_save_file_grows())
    snprintf(why, sizeof why, "%s", rg_save_file_problem());
  else
    snprintf(why, sizeof why, "is not a save of this game, whose save is %d bytes", (int)rg_save_size());
  char message[512];
  snprintf(message, sizeof message, "The file at %s %s. Move the file away, and the game starts a new one.",
           save_path, why);
  fprintf(stderr, "%s cannot start: %s\n", rg_game_title, message);
  tell_and_end("The save file", message);
}

/* --- save states: the quick one and slots 1 to 10, a file each beside where the game's save is kept --- */

#ifndef RG_GAME_CODE
#define RG_GAME_CODE "0000" /* a build that was not told the game's code */
#endif

/* The folder the states are kept in, with its closing slash, or NULL for a game with no menu or
 * where the folder cannot be made (and then the menu has no Save or Load, and F5 and F9 do nothing). */
static char *state_folder;
/* What starts the name of each state file: nothing in the game's own folder, and the game's code with
 * --save-file, since that folder may be shared with another game's save and states. */
static char state_file_start[16];

/* The folder a game's states go in is named for the game's title, as the save's is, and then its
 * code, which keeps two games of one title from writing over each other's states and stays the
 * same when the game is built again (Live::StateSlots.folder_name says the same in Ruby). */
static void name_state_folder(char *name, size_t room) {
  char title[64];
  name_save_folder(title, sizeof title);
  snprintf(name, room, "%s %s", title, RG_GAME_CODE);
}

/* Where the states are kept: beside the file --save-file asked for, or else in the game's folder
 * among the files the operating system keeps for each program and each person. */
static void choose_state_folder(const char *save_file_asked) {
  if (!rg_game_has_menu || !rg_game_has_states) return;
  if (save_file_asked) {
    snprintf(state_file_start, sizeof state_file_start, "%s-", RG_GAME_CODE);
    const char *slash = strrchr(save_file_asked, '/');
    const char *backslash = strrchr(save_file_asked, '\\');
    if (backslash && (!slash || backslash > slash)) slash = backslash;
    int length = slash ? (int)(slash - save_file_asked) + 1 : 0;
    if (SDL_asprintf(&state_folder, "%.*s", length, length ? save_file_asked : "") < 0) state_folder = NULL;
    return;
  }
  char name[128];
  name_state_folder(name, sizeof name);
  char *folder = SDL_GetPrefPath("vblank", name);
  if (!folder) return;
  state_folder = SDL_strdup(folder);
  SDL_free(folder);
}

/* The file of slot +slot+ (0 is the quick one), in +path+, or nothing when there is no folder. */
static void state_path(int slot, char *path, size_t room) {
  if (slot == 0) snprintf(path, room, "%s%sstate-quick", state_folder, state_file_start);
  else snprintf(path, room, "%s%sstate-%d", state_folder, state_file_start, slot);
}

/* What each slot shows in the menu: when its file was written, by the computer's clock, or empty. */
static void show_state_slots(void) {
  if (!state_folder) return;
  for (int slot = 0; slot < RG_WINDOW_STATE_SLOTS; slot++) {
    char path[1024], words[32] = "";
    state_path(slot, path, sizeof path);
    SDL_PathInfo info;
    SDL_DateTime when;
    if (SDL_GetPathInfo(path, &info) && SDL_TimeToDateTime(info.modify_time, &when, true))
      snprintf(words, sizeof words, "%04d-%02d-%02d %02d:%02d", when.year, when.month, when.day, when.hour, when.minute);
    rg_window_set_state_slot_text(slot, words);
  }
}

/* Tells the player how a save or load went: on the error stream, and in the menu's notice. */
static void show_state_result(const char *format, int slot) {
  char words[256], place[32];
  if (slot == 0) snprintf(place, sizeof place, "the quick slot");
  else snprintf(place, sizeof place, "slot %d", slot);
  snprintf(words, sizeof words, format, place);
  fprintf(stderr, "%s: %s\n", rg_game_title, words);
  rg_window_set_notice(words);
}

/* The game's state written to the file of +slot+: to a new file beside it, which then takes its
 * place, so a state that cannot be written leaves the one before it whole. */
static void save_state_to(int slot) {
  char path[1024], writing[1100];
  state_path(slot, path, sizeof path);
  snprintf(writing, sizeof writing, "%s.writing", path);
  FILE *out = fopen(writing, "wb");
  int written = 0;
  if (out) {
    rg_state_write(out);
    written = fclose(out) == 0 && SDL_RenamePath(writing, path);
  }
  if (written) {
    show_state_result("Saved to %s", slot);
  } else {
    fprintf(stderr, "%s cannot write the state to %s\n", rg_game_title, path);
    rg_window_set_notice("The state cannot be written. The folder for it cannot be written to.");
  }
  show_state_slots();
}

/* The state in the file of +slot+ put back into the game, unless the slot has none or its state is
 * another build's, which is told in plain words and leaves the game as it is. */
static void load_state_from(int slot) {
  char path[1024];
  state_path(slot, path, sizeof path);
  size_t size = 0;
  void *loaded = SDL_GetPathInfo(path, NULL) ? SDL_LoadFile(path, &size) : NULL;
  if (!loaded) {
    show_state_result("There is no state in %s", slot);
    return;
  }
  char *text = malloc(size + 1);
  if (!text) {
    SDL_free(loaded);
    return;
  }
  memcpy(text, loaded, size);
  text[size] = '\0';
  SDL_free(loaded);
  const char *problem = rg_state_header_problem(text);
  if (problem) {
    fprintf(stderr, "%s: %s\n", rg_game_title, problem);
    rg_window_set_notice(problem);
  } else {
    rg_state_read(text);
    show_state_result("Loaded %s", slot);
  }
  free(text);
}

/* What the player asked to save or load, done now: the frame that has just ended is the one place a
 * state can be taken or put back (the windowless run does the same, in rg_headless.c), so it is
 * done at the top of the frame boundary, before the frame's sound is made. */
static void serve_state_request(void) {
  rg_state_request request;
  if (!rg_window_take_state_request(&request)) return;
  if (!state_folder) return;
  if (request.saving) save_state_to(request.slot);
  else load_state_from(request.slot);
}

/* --- the settings file (rg_window.h says what is in it and how it is read) --- */

static const char *scancode_name(int key) { return SDL_GetScancodeName((SDL_Scancode)key); }
static int scancode_named(const char *name) { return (int)SDL_GetScancodeFromName(name); }

/* The settings in the file at +path+, read over those there are, and any lines it could not use
 * added to +said+ (+room+ bytes) with the file's name. A file that is not there is no problem: a
 * player who has never changed anything has none. One that is there and cannot be read is. */
static void read_settings_file(const char *path, char *said, size_t room) {
  if (!SDL_GetPathInfo(path, NULL)) return;
  size_t size = 0;
  void *loaded = SDL_LoadFile(path, &size);
  size_t used = strlen(said);
  if (!loaded) {
    snprintf(said + used, room - used, "The window cannot read %s (%s), so the settings are as they start.\n", path, SDL_GetError());
    return;
  }
  char *text = malloc(size + 1);
  if (text) {
    memcpy(text, loaded, size);
    text[size] = '\0';
    char problems[1024];
    if (rg_window_settings_read(text, problems, sizeof problems) > 0)
      snprintf(said + used, room - used, "%s:\n%s", path, problems);
    free(text);
  }
  SDL_free(loaded);
}

/* The folder --config-dir named, or NULL. */
static const char *config_dir_asked_for;

/* The settings file inside the operating system's own place for +folder+ (a game's name, or the one
 * folder every game shares), or NULL when the folder cannot be made. */
static char *settings_file_in_programs_place(const char *folder) {
  char *base = SDL_GetPrefPath("vblank", folder);
  if (!base) return NULL;
  char *path = NULL;
  if (SDL_asprintf(&path, "%ssettings.txt", base) < 0) path = NULL;
  SDL_free(base);
  return path;
}

#if RG_CONSOLE_PLAYS_BIOS_START_UP
/* --- the player's BIOS, for the console's start-up (THE CONSOLE'S OWN START-UP, above) --- */

static int start_up_asked;          /* --start-up: a scripted run plays it too */
static int console_bios_looked_for;
static char console_bios_path[1024]; /* the player's BIOS where one was found that can be used, or "" */

static bool start_up_wanted(void) { return !scripted || start_up_asked; }

/* Looks for the player's BIOS: VBLANK_GBA_BIOS, then gba_bios.bin in +shared_folder+, the folder of
 * settings every game shares, or no folder (NULL). A file named as the BIOS that cannot be used is
 * said; one simply not there is not. */
static void find_console_bios(const char *shared_folder) {
  static const char *const known_sha1[] = {RG_CONSOLE_BIOS_RETAIL_SHA1};
  char message[2048];
  console_bios_looked_for = 1;
  rg_console_bios_answer answer =
      rg_console_bios_find(SDL_getenv(RG_CONSOLE_BIOS_ENVIRONMENT_VARIABLE), NULL, shared_folder, known_sha1, 1,
                           console_bios_path, sizeof console_bios_path, message, sizeof message);
  if (answer == RG_CONSOLE_BIOS_REFUSED) fprintf(stderr, "%s: %s\n", rg_game_title, message);
  if (answer != RG_CONSOLE_BIOS_FOUND) console_bios_path[0] = '\0';
}

/* Looks for the player's BIOS with the folder +settings_file+ is in as the shared folder. */
static void find_console_bios_beside(const char *settings_file) {
  char folder[1024];
  snprintf(folder, sizeof folder, "%s", settings_file);
  char *last = strrchr(folder, '/');
  char *last_back = strrchr(folder, '\\');
  if (last_back && (!last || last_back > last)) last = last_back;
  if (last) *last = '\0';
  find_console_bios(folder);
}
#endif

/* The settings file inside +folder+, in the place rg_settings_root.h says, or NULL when the folder
 * cannot be made. Settings used to be kept in the operating system's own place, so a player with
 * no file here yet has the one from there copied across, once, and it stays where it was. */
static char *settings_file_in(const char *folder) {
#ifdef __linux__
  int linux_system = 1;
#else
  int linux_system = 0;
#endif
  char root[1024];
  if (!rg_settings_root(root, sizeof root, config_dir_asked_for, SDL_getenv("XDG_CONFIG_HOME"), SDL_getenv("HOME"),
                        linux_system))
    return settings_file_in_programs_place(folder);

  char *base = NULL;
  if (SDL_asprintf(&base, "%s/%s", root, folder) < 0) return NULL;
  char *path = NULL;
  if (!SDL_CreateDirectory(base) || SDL_asprintf(&path, "%s/settings.txt", base) < 0) path = NULL;
  SDL_free(base);
  if (path && !config_dir_asked_for && !SDL_GetPathInfo(path, NULL)) {
    char *old = settings_file_in_programs_place(folder);
    if (old && SDL_GetPathInfo(old, NULL)) SDL_CopyFile(old, path);
    SDL_free(old);
  }
  return path;
}

/* Starts the settings as the file or files set them, before the window opens. +asked+ is the file
 * --settings-file named, which is then the only one there is. */
static void load_settings(const char *asked, int usual_files_asked) {
  rg_window_use_key_names(scancode_name, scancode_named);
  rg_window_use_game_controls(rg_game_controls);
  rg_window_use_keyboard(rg_game_keyboard);
  rg_window_use_players(rg_game_seats[0]);
  rg_window_use_console_buttons(RG_CONSOLE_BUTTONS);
  rg_window_use_y_pad(RG_Y_PAD_BUTTON, RG_Y_ON_ITS_OWN_LINE);
  rg_window_use_defaults();
  char said[2048] = "";

  if (asked) {
    settings_path = SDL_strdup(asked);
    read_settings_file(asked, said, sizeof said);
  } else if (!scripted || usual_files_asked || config_dir_asked_for) {
    char game[64];
    name_save_folder(game, sizeof game);
    char *everyones = settings_file_in("(all games)");
#if RG_CONSOLE_PLAYS_BIOS_START_UP
    if (everyones && start_up_wanted()) find_console_bios_beside(everyones);
#endif
    char *own_file = settings_file_in(game);
    if (everyones) read_settings_file(everyones, said, sizeof said);
    int game_has_its_own = own_file && SDL_GetPathInfo(own_file, NULL);
    if (game_has_its_own) {
      /* What the player's file set is the player's, and the game's file keeps only its own. */
      rg_window_mark_settings_inherited();
      read_settings_file(own_file, said, sizeof said);
      settings_written_part = RG_SETTINGS_OWN;
    }
    /* Changes go where the player last looked for them: the game's file when it has one. */
    settings_path = game_has_its_own ? own_file : everyones;
    if (settings_path != own_file) SDL_free(own_file);
    if (settings_path != everyones) SDL_free(everyones);
  }
  if (settings_path && SDL_asprintf(&settings_being_written, "%s.writing", settings_path) < 0) settings_being_written = NULL;

  if (said[0]) {
    fprintf(stderr, "%s: the window cannot use some of the settings file:\n%s", rg_game_title, said);
    rg_window_set_problems(said);
    note_told("The settings file", said);
  }
}

/* The settings written to their file when something has changed, as the save is: to a new file
 * beside it, which then takes its place. */
static void write_settings_file(void) {
  if (!rg_window_settings_unwritten()) return;
  if (!settings_path || !settings_being_written) {
    rg_window_mark_settings_written(); /* a run with no file keeps nothing */
    return;
  }
  static char text[8192];
  size_t wanted = rg_window_settings_text(text, sizeof text, settings_written_part);
  if (wanted < sizeof text && SDL_SaveFile(settings_being_written, text, wanted) &&
      SDL_RenamePath(settings_being_written, settings_path)) {
    rg_window_mark_settings_written();
    return;
  }
  if (!settings_failure_said) fprintf(stderr, "%s cannot write its settings to %s (%s)\n", rg_game_title, settings_path, SDL_GetError());
  settings_failure_said = 1;
  rg_window_mark_settings_write_failed();
}

/* Each file that is owed is written: the save once the game has finished saving, the settings once
 * nothing has changed for a moment. */
static void write_files_due(void) {
  if (rg_save_file_is_due()) write_save_file();
  if (rg_window_settings_due(SDL_GetTicksNS())) write_settings_file();
}

/* Does to the real window what the settings now ask for: fullscreen on or off, and the size. */
static void apply_window_changes(void) {
  static int size_owed;
  int changes = rg_window_consume_changes();
  if (!changes) return;
  if (changes & RG_CHANGE_SCALE) size_owed = 1;
  if (changes & RG_CHANGE_FULLSCREEN) {
    if (SDL_SetWindowFullscreen(window, rg_window_fullscreen() != 0)) SDL_SyncWindow(window);
    else rg_window_fullscreen_happened((SDL_GetWindowFlags(window) & SDL_WINDOW_FULLSCREEN) != 0);
  }
  if (size_owed && !rg_window_fullscreen()) {
    SDL_SetWindowSize(window, RG_SHOWN_WIDTH * rg_window_scale(), RG_SHOWN_HEIGHT * rg_window_scale());
    size_owed = 0;
  }
}

/* Works out what paces the frames from the monitor the window is on now, and tells the display
 * whether a picture is to wait for a refresh, and for how many. The speaker follows the pacing as
 * each frame's sound is handed over (keep_sound_in_step).
 *
 * A picture meant for several refreshes (a monitor of a hundred and twenty a second shows the
 * console's sixty for two each) is drawn once, with the display told to wait for as many refreshes
 * as the picture is shown for: SDL's vsync takes that number. Not every driver takes every number,
 * and it reports a refusal, so a driver that refuses is asked for one refresh and the picture is drawn once
 * for each of its refreshes instead, which every driver can wait for. Worked out again whenever
 * the window moves to another monitor, so the number follows the monitor. */
static void choose_pacing(void) {
  double refreshes_a_second = pretended_refreshes_a_second;
  if (!(refreshes_a_second > 0.0)) {
    const SDL_DisplayMode *mode = SDL_GetCurrentDisplayMode(SDL_GetDisplayForWindow(window));
    refreshes_a_second = mode ? (double)mode->refresh_rate : 0.0;
  }
  pacing = rg_pacing_for(refreshes_a_second);
  bool took_interval = pacing.waits_for_refresh && pacing.refreshes > 1 && SDL_SetRenderVSync(renderer, pacing.refreshes);
  bool took_one = pacing.waits_for_refresh && !took_interval && SDL_SetRenderVSync(renderer, 1);
  rg_handover handover = rg_handover_for(pacing, took_interval, took_one);
  if (pacing.waits_for_refresh && !handover.waits) pacing = rg_pacing_for(0.0); /* a display that cannot be made to wait */
  if (!pacing.waits_for_refresh) SDL_SetRenderVSync(renderer, 0);
  draws_per_picture = handover.draws;
  display_waits_refreshes = handover.refreshes_waited;
  earliest_next_ns = 0;
  picture_due_ns = 0;
  window_owed_a_drawing = true; /* a window on another screen is drawn there afresh */
}

/* --frame-times: the moment a picture was handed over is kept, for the report at the end. */
static void remember_picture_shown(void) {
  if (shown_count == shown_room) {
    size_t room = shown_room ? shown_room * 2 : 4096;
    Uint64 *grown = realloc(shown_at_ns, room * sizeof *grown);
    if (!grown) return;
    shown_at_ns = grown;
    shown_room = room;
  }
  shown_at_ns[shown_count++] = pacing_now_ns();
}

/* --- the menu, drawn (rg_window_menu.h says what goes where) --- */

/* How many of the screen's pixels a point of the window is: two on a Retina screen. */
static double pixel_density(void) {
  float density = SDL_GetWindowPixelDensity(window);
  return density > 1.0f ? (double)density : 1.0;
}

/* The biggest the window can be made, in times the picture's size, on the screen it is on. */
static int largest_scale_that_fits(void) {
  SDL_Rect room;
  if (!SDL_GetDisplayUsableBounds(SDL_GetDisplayForWindow(window), &room)) return RG_WINDOW_SCALE_MOST;
  int fits = SDL_min(room.w / RG_SHOWN_WIDTH, room.h / RG_SHOWN_HEIGHT);
  return SDL_min(fits, RG_WINDOW_SCALE_MOST);
}

/* The scale the window was made bigger to for a box (grow_window_for_messages), or 0 while it is
 * the size the settings set. */
static int grown_to_scale;

/* A box too big for the window makes the window bigger. A window can be as small as the console's
 * screen, a Color game's 160 by 144, where a long box (a fault, a file's path) would run off the
 * window. So while a box is shown that does not fit (rg_window_menu_messages_fit), the window is
 * made the smallest whole number of times the picture that holds it, and no bigger than the screen
 * has room for, the picture staying sharp; and it goes back to the size the settings set once
 * every box is answered. The settings keep the player's scale: the size is the box's, not the
 * player's (read_events leaves a resize made here out of the scale it keeps). Fullscreen has room
 * already. */
static void grow_window_for_messages(void) {
  if (rg_window_fullscreen()) return;
  if (!rg_window_menu_message_shown()) {
    if (!grown_to_scale) return;
    grown_to_scale = 0;
    SDL_SetWindowSize(window, RG_SHOWN_WIDTH * rg_window_scale(), RG_SHOWN_HEIGHT * rg_window_scale());
    window_owed_a_drawing = true;
    return;
  }
  int width = 0, height = 0;
  SDL_GetRenderOutputSize(renderer, &width, &height);
  double density = pixel_density();
  if (rg_window_menu_messages_fit(width, height, density)) return;
  int scale = SDL_max(rg_window_scale(), grown_to_scale);
  int most = largest_scale_that_fits();
  int chosen = scale;
  while (chosen < most) {
    chosen++;
    int across = (int)(RG_SHOWN_WIDTH * chosen * density), down = (int)(RG_SHOWN_HEIGHT * chosen * density);
    if (rg_window_menu_messages_fit(across, down, density)) break;
  }
  if (chosen == scale) return;
  grown_to_scale = chosen;
  SDL_SetWindowSize(window, RG_SHOWN_WIDTH * chosen, RG_SHOWN_HEIGHT * chosen);
  SDL_SyncWindow(window);
  window_owed_a_drawing = true;
}

/* The menu font's picture of every letter at the screen's density, on the screen's card, from
 * which each letter of the menu's words is copied: white, as opaque as the letter covers each
 * pixel, and coloured as it is copied. A window moved to a screen of another density has it put
 * there again. A card that cannot take it leaves the menu without words, and the game plays on. */
static void upload_menu_letters(double density) {
  const rg_menu_atlas *atlas = rg_menu_font_atlas(density);
  if (menu_letters_density == atlas->density) return;
  if (menu_letters) SDL_DestroyTexture(menu_letters);
  menu_letters_density = atlas->density;
  menu_letters = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGBA32, SDL_TEXTUREACCESS_STATIC, atlas->width, atlas->height);
  if (!menu_letters) return;
  size_t count = (size_t)atlas->width * (size_t)atlas->height;
  uint8_t *pixels = malloc(count * 4);
  if (pixels) {
    for (size_t i = 0; i < count; i++) {
      pixels[i * 4] = pixels[i * 4 + 1] = pixels[i * 4 + 2] = 255;
      pixels[i * 4 + 3] = atlas->alpha[i];
    }
    SDL_UpdateTexture(menu_letters, NULL, pixels, atlas->width * 4);
    free(pixels);
  }
  SDL_SetTextureBlendMode(menu_letters, SDL_BLENDMODE_BLEND);
  SDL_SetTextureScaleMode(menu_letters, SDL_SCALEMODE_LINEAR);
}

/* Straight pieces a round corner is drawn with. */
#define CORNER_STEPS 8
#define EDGE_POINTS (4 * (CORNER_STEPS + 1))

/* A box with round corners as triangles: a fan from its middle out to its edge, and round the edge a
 * band a pixel wide that fades from its colour to clear, so the edge is not jagged. The edge is
 * walked round the four corners, top left first, each point with which way is out from it. A box
 * with square corners is a plain rectangle, on whole pixels, with nothing to smooth: as triangles
 * its see-through colour would show where they overlap. */
static void draw_box(const rg_menu_part *box) {
  if (box->radius < 1) {
    SDL_SetRenderDrawColor(renderer, box->color[0], box->color[1], box->color[2], box->color[3]);
    SDL_FRect whole = {(float)box->x, (float)box->y, (float)box->width, (float)box->height};
    SDL_RenderFillRect(renderer, &whole);
    return;
  }
  double radius = SDL_clamp((double)box->radius, 0.0, SDL_min(box->width, box->height) / 2.0);
  int steps = radius < 1.0 ? 1 : CORNER_STEPS;
  SDL_FColor color = {box->color[0] / 255.0f, box->color[1] / 255.0f, box->color[2] / 255.0f, box->color[3] / 255.0f};
  SDL_FColor clear = color;
  clear.a = 0.0f;
  SDL_Vertex points[1 + 2 * EDGE_POINTS];
  int indices[9 * EDGE_POINTS];
  points[0] = (SDL_Vertex){{(float)(box->x + box->width / 2.0), (float)(box->y + box->height / 2.0)}, color, {0.0f, 0.0f}};
  const double middles[4][3] = {{box->x + radius, box->y + radius, 180.0},
                                {box->x + box->width - radius, box->y + radius, 270.0},
                                {box->x + box->width - radius, box->y + box->height - radius, 0.0},
                                {box->x + radius, box->y + box->height - radius, 90.0}};
  int ring = 0;
  for (int corner = 0; corner < 4; corner++) {
    for (int step = 0; step <= steps; step++) {
      double angle = (middles[corner][2] + 90.0 * step / steps) * SDL_PI_D / 180.0;
      double out_x = SDL_cos(angle), out_y = SDL_sin(angle);
      double x = middles[corner][0] + out_x * radius, y = middles[corner][1] + out_y * radius;
      points[1 + 2 * ring] = (SDL_Vertex){{(float)(x - out_x / 2), (float)(y - out_y / 2)}, color, {0.0f, 0.0f}};
      points[2 + 2 * ring] = (SDL_Vertex){{(float)(x + out_x / 2), (float)(y + out_y / 2)}, clear, {0.0f, 0.0f}};
      ring++;
    }
  }
  int count = 0;
  for (int at = 0; at < ring; at++) {
    int inner = 1 + 2 * at, next_inner = 1 + 2 * ((at + 1) % ring);
    const int triangles[9] = {0, inner, next_inner, inner, inner + 1, next_inner + 1, inner, next_inner + 1, next_inner};
    for (int i = 0; i < 9; i++) indices[count++] = triangles[i];
  }
  SDL_RenderGeometry(renderer, NULL, points, 1 + 2 * ring, indices, count);
}

/* Each letter of +words+ copied from the letters' card to where the menu put it, in its colour. */
static void draw_words(const rg_menu_part *words) {
  if (!menu_letters) return;
  SDL_SetTextureColorMod(menu_letters, words->color[0], words->color[1], words->color[2]);
  SDL_SetTextureAlphaMod(menu_letters, words->color[3]);
  for (int i = words->first_letter; i < words->first_letter + words->letter_count; i++) {
    const rg_menu_letter *letter = &menu_drawing.letters[i];
    SDL_FRect from = {(float)letter->from[0], (float)letter->from[1], (float)letter->from[2], (float)letter->from[3]};
    SDL_FRect to = {(float)letter->to[0], (float)letter->to[1], (float)letter->to[2], (float)letter->to[3]};
    SDL_RenderTexture(renderer, menu_letters, &from, &to);
  }
}

static bool game_held(void) { return rg_window_paused() || rg_window_menu_is_open(); }

/* Whether the menu can be opened: the game has one, or a shell's first screen is up, whose settings
 * line opens it whatever the game has. */
static bool window_has_menu(void) { return rg_game_has_menu || showing_shell; }

/* The words the window puts in its corner when asked: the frame rate, and how long the game's own
 * work took a frame. What was last drawn is kept, so a still picture is drawn again when the words
 * change and not before (see something_is_drawn_over_the_picture). */
static char drawn_rate[32], drawn_work[32];

static void status_words(char rate[32], char work[32]) {
  Uint64 now = SDL_GetTicksNS();
  snprintf(rate, 32, "%.1f", rg_window_frames_a_second(now));
  snprintf(work, 32, "%.2f", rg_window_frame_work_ms(now));
}

/* What the menu gives to draw, in the window's own pixels: the picture was drawn through the
 * console's own size (the logical presentation, which scales it by a whole number with bars where
 * the window is the wrong shape), which is put aside while the menu draws and put back after. */
static void draw_menu_and_status(void) {
  char rate[32], work[32];
  status_words(rate, work);
  snprintf(drawn_rate, sizeof drawn_rate, "%s", rg_window_shows_frame_rate() ? rate : "");
  snprintf(drawn_work, sizeof drawn_work, "%s", rg_window_shows_frame_time() ? work : "");
  int width = 0, height = 0;
  SDL_GetRenderOutputSize(renderer, &width, &height);
  double density = pixel_density();
  if (rg_window_menu_is_open()) rg_window_menu_set_most_scale(largest_scale_that_fits());
  int fast = !game_held() && rg_window_fast_forwarding() ? rg_window_fast_speed() : 0;
  rg_window_menu_draw(&menu_drawing, width, height, density, game_held(), fast, rg_window_shows_frame_rate() ? rate : NULL,
                      rg_window_shows_frame_time() ? work : NULL);
  if (menu_drawing.part_count == 0) return;

  upload_menu_letters(density);
  int logical_width = 0, logical_height = 0;
  SDL_RendererLogicalPresentation mode = SDL_LOGICAL_PRESENTATION_DISABLED;
  SDL_GetRenderLogicalPresentation(renderer, &logical_width, &logical_height, &mode);
  SDL_SetRenderLogicalPresentation(renderer, 0, 0, SDL_LOGICAL_PRESENTATION_DISABLED);
  for (int i = 0; i < menu_drawing.part_count; i++) {
    const rg_menu_part *part = &menu_drawing.parts[i];
    if (part->is_box) draw_box(part);
    else draw_words(part);
  }
  SDL_SetRenderLogicalPresentation(renderer, logical_width, logical_height, mode);
}

/* The picture in the texture, and the menu and all else the window draws over it. Not yet shown. */
static void draw_window(void) {
  grow_window_for_messages(); /* first, so the picture and the boxes are drawn at one size */
  SDL_SetRenderDrawColor(renderer, 0, 0, 0, 255);
  SDL_RenderClear(renderer);
  /* While a shell's parts are shown the picture is the last one a part sent, if any has yet. */
  if (!showing_shell) SDL_RenderTexture(renderer, texture, NULL, NULL);
  else if (part_texture) SDL_RenderTexture(renderer, part_texture, NULL, NULL);
  draw_menu_and_status();
}

/* Asks the game for its variables while the menu's window of them is open. */
static void watch_variables(void) {
  if (!rg_window_panel_shown(RG_PANEL_VARIABLES)) return;
  rg_window_watch_begin();
  collecting_variables = 1;
  rg_game_dump_state();
  collecting_variables = 0;
}

/* Whether the menu, the window of variables, or what the window says until a button answers it is
 * over the picture: each answers keys, and the variables change as the game plays, so while one is
 * up the window is drawn every frame. */
static bool window_open_over_picture(void) {
  return rg_window_menu_is_open() || rg_window_menu_variables_open() || rg_window_menu_message_shown();
}

/* Whether the window draws anything over the picture that moves or changes whether or not the
 * picture does: a window open over it, the speed fast forward puts in the corner, and the frame
 * rate and frame time when the words they would say are not the words drawn last. */
static bool something_is_drawn_over_the_picture(void) {
  if (window_open_over_picture() || rg_window_fast_forwarding()) return true;
  char rate[32], work[32];
  status_words(rate, work);
  return strcmp(rg_window_shows_frame_rate() ? rate : "", drawn_rate) != 0 ||
         strcmp(rg_window_shows_frame_time() ? work : "", drawn_work) != 0;
}

/* A picture that is not drawn again still lasts as long as one that is. Where the monitor paces
 * the game that time is the monitor's, and drawing is what waits for it, so without drawing the
 * game waits it out here, from when the last picture went up. Leaning on keep_under_fastest alone
 * would hold a still screen only to two parts in a hundred faster than the monitor, and the game
 * and its sound would run that much faster for as long as the screen stood still. Where the
 * console's clock paces the game, the wait at the end of the frame is all there is. */
static void wait_out_undrawn_picture(void) {
  if (!pacing.refreshes) return;
  Uint64 picture_ns = rg_picture_ns(pacing);
  Uint64 now = pacing_now_ns();
  if (picture_due_ns == 0 || now > picture_due_ns + 2 * picture_ns) picture_due_ns = now; /* a start, or fell behind */
  picture_due_ns += picture_ns;
  if (picture_due_ns > now) pacing_wait_ns(picture_due_ns - now, false);
}

/* Shows the picture as it stands: once, or where the monitor paces the frames, once for each
 * refresh a picture is shown for, each waiting for its refresh. A picture that is the one already
 * up, with nothing over it and nothing owed to the window, is neither uploaded nor drawn. */
static void present_picture(const uint16_t *picture, bool game_is_ours);

/* The whole screen, with the border round a game shown in one (rg_screen_framed). */
static void present(void) { present_picture(rg_screen_framed(), true); }

/* ...+picture+, which is the game's own unless +game_is_ours+ is false: an unpacking plays on another
 * thread, and its variables are not this thread's to read. */
static void present_picture(const uint16_t *picture, bool game_is_ours) {
  bool same_picture = texture_has_picture && memcmp(picture, texture_holds, sizeof texture_holds) == 0;
  bool drawn_over = something_is_drawn_over_the_picture();
  if (same_picture && !window_owed_a_drawing && !drawn_over) {
    pictures_not_drawn++;
    wait_out_undrawn_picture();
    if (timing_frames) remember_picture_shown();
    return;
  }
  if (!same_picture) {
    SDL_UpdateTexture(texture, NULL, picture, RG_WHOLE_WIDTH * (int)sizeof(uint16_t));
    memcpy(texture_holds, picture, sizeof texture_holds);
    texture_has_picture = true;
  }
  if (game_is_ours) watch_variables();
  for (int i = 0; i < draws_per_picture; i++) {
    draw_window();
    SDL_RenderPresent(renderer);
  }
  window_owed_a_drawing = drawn_over; /* what is over the picture now needs drawing away once it goes */
  picture_due_ns = pacing_now_ns();
  if (timing_frames) remember_picture_shown();
}

/* The picture that is already up, shown again for a paused game: the menu still moves under the
 * player's mouse. Not one of the game's pictures, so --frame-times does not count it. */
static void present_still(void) {
  watch_variables();
  draw_window();
  SDL_RenderPresent(renderer);
  window_owed_a_drawing = true; /* it may say PAUSED, which must go when the game goes on */
}

/* The window as the last picture drew it, menu and all, saved as a BMP at +path+: a test's way to see it. */
static void save_window_picture_at(const char *path) {
  draw_window();
  SDL_Surface *seen = SDL_RenderReadPixels(renderer, NULL);
  if (!seen || !SDL_SaveBMP(seen, path)) fprintf(stderr, "%s cannot save the window to %s (%s)\n", rg_game_title, path, SDL_GetError());
  SDL_DestroySurface(seen);
}

static void save_window_picture(void) { save_window_picture_at(window_picture_file); }

/* Where the environment names a file (VBLANK_WINDOW_LOG), a line is added to it for the window
 * this program has just opened. A program this one starts is handed the same environment, so a
 * test counts in it every window a shell and its parts opened between them: one. */
static void note_window_opened(void) {
  const char *log = SDL_getenv("VBLANK_WINDOW_LOG");
  FILE *lines = log && *log ? fopen(log, "ab") : NULL;
  if (!lines) return;
  fprintf(lines, "window %u opened by %s\n", (unsigned)SDL_GetWindowID(window), rg_game_title);
  fclose(lines);
}

/* The sound is kept in step with the game by playing it a shade faster or slower. A frame of the
 * game makes a frame of sound, and how many frames there are in a second is the monitor's doing
 * where it paces the game (rg_pacing.h), so the sound is played at the game's pace to begin with.
 * That alone is not enough: neither a monitor nor a sound card runs at exactly the rate it reports,
 * so a little more sound is made than played, or a little less, all the time. Left alone that
 * piles up until some has to be thrown away, or runs dry, and either is a click.
 *
 * So the pace is nudged by how much is waiting: faster the more there is past what should be
 * waiting, slower the less, and never by more than SOUND_NUDGE_MOST_PERCENT of itself. On a
 * monitor that is pacing the game the nudge is a small part of that, too little to hear as a
 * change of pitch. */
static void keep_sound_in_step(int waiting, int frame_bytes) {
  double wanted = (double)(SOUND_WAITING_FRAMES * frame_bytes);
  double over = ((double)waiting - wanted) / wanted;
  if (over > 1.0) over = 1.0;
  if (over < -1.0) over = -1.0;
  SDL_SetAudioStreamFrequencyRatio(speaker, (float)(pacing.speed * (1.0 + SOUND_NUDGE_MOST_PERCENT / 100.0 * over)));
}

/* The sound of the frame that has just been played goes to the speaker. It is made whether or
 * not there is a speaker, since making it is what moves the voices on. */
static void play_frame_sound(void) {
  int16_t left[RG_SOUND_FRAME_MOST], right[RG_SOUND_FRAME_MOST];
  int count = (int)rg_sound_render_frame(left, right);
  if (!speaker || count <= 0) return;
  /* Paused, or fast forwarding, the speaker is given nothing: it was emptied when that began. */
  if (rg_window_paused() || rg_window_fast_forwarding()) return;
  /* The two speakers' samples side by side, a moment at a time, as the speaker takes them. */
  int16_t samples[2 * RG_SOUND_FRAME_MOST];
  for (int i = 0; i < count; i++) {
    samples[2 * i] = left[i];
    samples[(2 * i) + 1] = right[i];
  }
  rg_window_apply_volume(samples, (size_t)(2 * count));

  int bytes = 2 * count * (int)sizeof samples[0];
  int waiting = SDL_GetAudioStreamQueued(speaker);
  keep_sound_in_step(waiting, bytes);
  if (waiting > SOUND_BEHIND_FRAMES * bytes) {
    sound_frames_dropped++;
    return;
  }
  if (waiting < bytes) {
    static const int16_t quiet[2 * RG_SOUND_FRAME_MOST];
    for (int i = 0; i < SOUND_AHEAD_FRAMES; i++) SDL_PutAudioStreamData(speaker, quiet, bytes);
    /* After a pause or fast forward the speaker is empty on purpose: not the game running late. */
    if (!speaker_emptied_on_purpose) sound_ran_dry++;
    speaker_emptied_on_purpose = 0;
  }
  SDL_PutAudioStreamData(speaker, samples, bytes);
}

/* Two speakers' worth of whole numbers, the left's and the right's a moment at a time, as
 * rg_sound.c makes them; SDL turns that into whatever the computer's own sound wants. */
static void open_speaker(void) {
  if (!SDL_InitSubSystem(SDL_INIT_AUDIO)) return;
  SDL_AudioSpec made = {SDL_AUDIO_S16, 2, RG_SOUND_RATE};
  speaker = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &made, NULL, NULL);
  if (speaker) SDL_ResumeAudioStreamDevice(speaker);
}

/* The menu lists the gamepads by their seats. */
static void tell_menu_gamepads(void) {
  int taken[RG_SEATS_MOST];
  int count = rg_seats_taken(&seats, taken);
  rg_window_menu_set_gamepads(taken, count);
}

/* Whether the window plays each gamepad as a player of its own. A shell's menu, shown in the
 * window before its game, is one player's, worked from any of them. */
static bool several_players(void) { return rg_seats_several_players(rg_game_seats[0]) && !showing_shell; }

/* The player the gamepad SDL numbers +id+ plays: player 1 where the game is for one, and 0 where
 * it plays nobody. */
static int player_of_pad(SDL_JoystickID id) {
  if (id == keyboard_pad_id || !several_players()) return 1;
  return rg_window_player_of_gamepad(rg_seats_seat(&seats, id));
}

/* A gamepad arrived — a real one plugged in, or the keyboard's own — and is read from now on. A real
 * one takes the lowest seat no gamepad has (rg_seats.h); the keyboard's is player 1's. */
static void open_pad(SDL_JoystickID id) {
  for (int i = 0; i < MOST_PADS; i++) {
    if (pads[i]) continue;
    pads[i] = SDL_OpenGamepad(id);
    if (pads[i] && id != keyboard_pad_id) rg_seats_join(&seats, id);
    tell_menu_gamepads();
    return;
  }
}

/* ...and one pulled out leaves its seat free for the next. */
static void close_pad(SDL_JoystickID id) {
  for (int i = 0; i < MOST_PADS; i++) {
    if (!pads[i] || SDL_GetGamepadID(pads[i]) != id) continue;
    SDL_CloseGamepad(pads[i]);
    pads[i] = NULL;
    pad_buttons_down[i] = 0;
  }
  rg_seats_leave(&seats, id);
  tell_menu_gamepads();
}

/* The player chose to quit (Escape, or Quit in the menu): a script's run ends as its last line
 * would, with what it prints at its end. Under a box saying why the program ends, it ends as the
 * box would have. */
static _Noreturn void quit_play(void) {
  if (status_on_close) {
    if (scripted && window_picture_file) save_window_picture();
    quit(status_on_close);
  }
  if (scripted) finish_script();
  quit(0);
}

/* A key meant for the menu, and what the window does about what the menu then asks for: Quit ends the
 * play. Resume carries
 * on, even from a pause before the menu was opened; closing the menu (the gamepad's B) leaves such a
 * pause as it was, as F1 does. */
static void press_menu(rg_menu_key key) {
  rg_window_menu_set_most_scale(largest_scale_that_fits());
  rg_window_menu_press(key);
  if (!rg_window_menu_is_open() && key != RG_MENU_CLOSE) rg_window_resume();
  if (rg_window_menu_quit_chosen()) quit_play();
}

/* The menu's way of moving for a key, or -1: the arrows, and Return for Enter. */
static int menu_key_of(SDL_Scancode code) {
  switch (code) {
  case SDL_SCANCODE_UP:
    return RG_MENU_UP;
  case SDL_SCANCODE_DOWN:
    return RG_MENU_DOWN;
  case SDL_SCANCODE_LEFT:
    return RG_MENU_LEFT;
  case SDL_SCANCODE_RIGHT:
    return RG_MENU_RIGHT;
  case SDL_SCANCODE_RETURN:
    return RG_MENU_ENTER;
  default:
    return -1;
  }
}

/* The menu's own hotkey, and the key above Tab while no console button has it. */
static bool opens_menu(int code, int hotkey) {
  return window_has_menu() && (hotkey == RG_HOTKEY_MENU || (code == MENU_KEY_ABOVE_TAB && rg_window_key_button(code) < 0));
}

/* Each key down now as what it was when it went down: 0 for none, else one past the button, and
 * player 2's past every button of player 1's. */
static uint8_t key_down_as[SDL_SCANCODE_COUNT];

static void note_keys_down(void) {
  keys_down = second_keys_down = 0;
  for (int code = 0; code < SDL_SCANCODE_COUNT; code++) {
    if (!key_down_as[code]) continue;
    int as = key_down_as[code] - 1;
    if (as < RG_WINDOW_BUTTONS) keys_down |= 1u << (uint32_t)as;
    else second_keys_down |= 1u << (uint32_t)(as - RG_WINDOW_BUTTONS);
  }
}

static void press_key(int code, int player, int button) {
  if (code < 0 || code >= SDL_SCANCODE_COUNT) return;
  int second = player == 2;
  key_down_as[code] = (uint8_t)(1 + button + (second ? RG_WINDOW_BUTTONS : 0));
  *(second ? &second_keys_tapped : &keys_tapped) |= 1u << (uint32_t)button;
  note_keys_down();
}

static void release_key(int code) {
  if (code < 0 || code >= SDL_SCANCODE_COUNT || !key_down_as[code]) return;
  key_down_as[code] = 0;
  note_keys_down();
}

/* A key went down or came up. A key held makes the keyboard send it again and again, which is
 * not a second press, so those are passed over, but for moving about the open menu.
 *
 * A key being chosen for a button or a hotkey is taken for that, and not played. The menu's keys
 * are its own while it is open, and Escape stops the play. A hotkey is the window's own and is not
 * handed on, and pause and step wait for the menu to close; a key a console button has is the
 * button, and a player 1 button answers what the window says over the picture as an OK would, as
 * it reaches the game (Live::SDL answers on the same keys).
 * The window of variables keeps the keys typed into it from the game, but not their coming up, so a
 * button that went down is never left held. */
static void key_changed(const SDL_KeyboardEvent *key) {
  int code = (int)key->scancode;
  int moves = menu_key_of(key->scancode);
  if (key->repeat) {
    if (key->down && rg_window_menu_is_open() && moves >= 0 && moves != RG_MENU_ENTER) press_menu((rg_menu_key)moves);
    if (key->down && (moves == RG_MENU_UP || moves == RG_MENU_DOWN)) rg_window_menu_press_on_variables((rg_menu_key)moves);
    if (key->down && code == SDL_SCANCODE_BACKSPACE) rg_window_menu_type_key(code);
    return;
  }
  /* A key coming up lets go of what it was when it went down, whoever has the key now, so a key
   * given to another button or player or a hotkey while it was held leaves nothing held. */
  if (!key->down) release_key(code);
  if (key->down && rg_window_capture_key(code)) return;
  /* The window of the game's variables, open with the menu shut, has the keys that type a name and
   * the arrows that scroll it; the game plays on with the rest. */
  if (key->down && rg_window_menu_type_key(code)) return;
  if (key->down && (moves == RG_MENU_UP || moves == RG_MENU_DOWN) && rg_window_menu_press_on_variables((rg_menu_key)moves)) return;
  /* Escape goes back from a page of the menu, and anywhere else stops the play. */
  if (key->down && code == RG_KEY_ESCAPE) {
    if (!rg_window_menu_leave_page()) quit_play();
    return;
  }

  int hotkey = rg_window_key_hotkey(code);
  if (key->down && state_folder && (code == SDL_SCANCODE_F5 || code == SDL_SCANCODE_F9) && hotkey < 0 && rg_window_key_button(code) < 0) {
    rg_window_ask_state(code == SDL_SCANCODE_F5, 0);
    return;
  }
  if (opens_menu(code, hotkey)) {
    if (key->down) rg_window_menu_toggle();
    return;
  }
  /* Only going down: an arrow held for the game before the menu opened is let go of as usual. */
  if (key->down && rg_window_menu_is_open() && moves >= 0) {
    press_menu((rg_menu_key)moves);
    return;
  }
  if (hotkey >= 0) {
    bool waits_for_menu = hotkey == RG_HOTKEY_PAUSE || hotkey == RG_HOTKEY_STEP;
    if (!(waits_for_menu && rg_window_menu_is_open())) rg_window_hotkey_changed(hotkey, key->down);
    return;
  }
  int button = rg_window_key_button(code);
  if (button < 0 || !key->down) return;
  int player = rg_window_key_player(code);
  press_key(code, player, button);
  if (player != 2) rg_window_menu_answer_messages();
}

/* The menu's way of moving for a gamepad button, or -1: the D-pad, A (the right face button, as the
 * console has it) for Enter, and B (the bottom one) to close it. */
static int menu_pad_key_of(int button) {
  switch (button) {
  case SDL_GAMEPAD_BUTTON_DPAD_UP:
    return RG_MENU_UP;
  case SDL_GAMEPAD_BUTTON_DPAD_DOWN:
    return RG_MENU_DOWN;
  case SDL_GAMEPAD_BUTTON_DPAD_LEFT:
    return RG_MENU_LEFT;
  case SDL_GAMEPAD_BUTTON_DPAD_RIGHT:
    return RG_MENU_RIGHT;
  case SDL_GAMEPAD_BUTTON_EAST:
    return RG_MENU_ENTER;
  case SDL_GAMEPAD_BUTTON_SOUTH:
    return RG_MENU_CLOSE;
  default:
    return -1;
  }
}

/* Whether a real gamepad's +button+ (SDL's number) is one of the console's buttons. */
static bool console_has_pad_button(int button) {
  for (int i = 0; i < BUTTONS; i++) {
    if (!rg_window_console_has(i)) continue;
    for (int slot = 0; slot < RG_WINDOW_PADS_A_BUTTON; slot++)
      if (rg_window_pad_button(i, slot) == button) return true;
  }
  return false;
}

/* A gamepad button went down or came up. If a button of the console is waiting to be given one,
 * this is it. Otherwise the guide button, or Back and Start together, opens or closes the menu, and
 * while it is open the D-pad, A and B work it. Back and Start each come as an event of their own,
 * and only the second of them, with the first still down, opens it. A button pressed for the menu
 * is kept from the game until it comes up. The keyboard's own gamepad is not a player's, and its
 * keys reach the menu as keys. In a game for several players only player 1's gamepads choose a
 * button, answer what the window says, open the menu or work it. */
static void pad_button_changed(const SDL_GamepadButtonEvent *event) {
  if (event->which == keyboard_pad_id) return;
  int slot = 0;
  while (slot < MOST_PADS && !(pads[slot] && SDL_GetGamepadID(pads[slot]) == event->which)) slot++;
  if (slot == MOST_PADS) return; /* not a gamepad the window has open */
  int button = (int)event->button;
  uint32_t bit = 1u << (uint32_t)button;
  if (!event->down) {
    pad_buttons_down[slot] &= ~bit;
    pad_buttons_kept &= ~bit;
    return;
  }
  pad_buttons_down[slot] |= bit;
  bool works_menu = player_of_pad(event->which) == 1;
  if (works_menu && rg_window_capture_pad(button)) return;
  if (works_menu && console_has_pad_button(button)) rg_window_menu_answer_messages();
  if (!window_has_menu() || !works_menu) return;

  uint32_t down = pad_buttons_down[slot];
  bool together = (bit & PAD_OPENERS_TOGETHER) && (down & PAD_OPENERS_TOGETHER) == PAD_OPENERS_TOGETHER &&
                  (pad_buttons_kept & PAD_OPENERS_TOGETHER) != PAD_OPENERS_TOGETHER;
  int moves = menu_pad_key_of(button);
  if (button == SDL_GAMEPAD_BUTTON_GUIDE || together) {
    rg_window_menu_toggle();
    pad_buttons_kept |= together ? PAD_OPENERS_TOGETHER : bit;
  } else if (rg_window_menu_is_open() && moves >= 0) {
    pad_buttons_kept |= bit;
    press_menu((rg_menu_key)moves);
  } else if (moves >= 0 && rg_window_menu_press_on_variables((rg_menu_key)moves)) {
    pad_buttons_kept |= bit; /* the D-pad's up and down scroll the window of variables, and B shuts it */
  }
}

/* A gamepad's trigger moved. Crossing RG_TRIGGER_HELD_FROM it goes down or comes up as a button of the
 * window's own number does (RG_PAD_LEFT_TRIGGER), so a trigger can be chosen for a button in the
 * menu, and is kept from the game while the menu has it, as any gamepad button is. How far it is
 * pulled is read with the buttons (players_held). */
static void trigger_moved(const SDL_GamepadAxisEvent *event) {
  if (event->axis != SDL_GAMEPAD_AXIS_LEFT_TRIGGER && event->axis != SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) return;
  int slot = 0;
  while (slot < MOST_PADS && !(pads[slot] && SDL_GetGamepadID(pads[slot]) == event->which)) slot++;
  if (slot == MOST_PADS) return;
  int button = event->axis == SDL_GAMEPAD_AXIS_LEFT_TRIGGER ? RG_PAD_LEFT_TRIGGER : RG_PAD_RIGHT_TRIGGER;
  bool down = (event->value > 0 ? event->value * 100 / 32767 : 0) >= RG_TRIGGER_HELD_FROM;
  bool was = (pad_buttons_down[slot] >> (uint32_t)button) & 1u;
  if (down == was) return;
  SDL_GamepadButtonEvent as_button;
  SDL_zero(as_button);
  as_button.which = event->which;
  as_button.button = (Uint8)button;
  as_button.down = down;
  pad_button_changed(&as_button);
}

/* Everything the window reports: closing it ends the game, a key presses the keyboard's
 * gamepad, a gamepad plugged in or pulled out is taken up or let go, and a window moved to
 * another monitor, or a monitor set to another rate, is paced afresh. Returns whether there were any. */
static bool read_events(void) {
  bool any = false;
  SDL_Event event;
  while (SDL_PollEvent(&event)) {
    any = true;
    switch (event.type) {
    case SDL_EVENT_QUIT:
      quit(status_on_close);
    case SDL_EVENT_KEY_DOWN:
    case SDL_EVENT_KEY_UP:
      key_changed(&event.key);
      break;
    case SDL_EVENT_GAMEPAD_BUTTON_DOWN:
    case SDL_EVENT_GAMEPAD_BUTTON_UP:
      /* Past the standard fifteen, the window's numbers are the triggers' (RG_PAD_LEFT_TRIGGER). */
      if (event.gbutton.button < RG_PAD_LEFT_TRIGGER) pad_button_changed(&event.gbutton);
      break;
    case SDL_EVENT_GAMEPAD_AXIS_MOTION:
      trigger_moved(&event.gaxis);
      break;
    case SDL_EVENT_WINDOW_RESIZED:
      window_owed_a_drawing = true;
      if (!grown_to_scale) rg_window_size_changed(event.window.data1, event.window.data2, RG_SHOWN_WIDTH, RG_SHOWN_HEIGHT);
      break;
    case SDL_EVENT_WINDOW_ENTER_FULLSCREEN:
      window_owed_a_drawing = true;
      rg_window_fullscreen_happened(1);
      break;
    case SDL_EVENT_WINDOW_LEAVE_FULLSCREEN:
      window_owed_a_drawing = true;
      rg_window_fullscreen_happened(0);
      break;
    case SDL_EVENT_WINDOW_EXPOSED:
    case SDL_EVENT_WINDOW_SHOWN:
    case SDL_EVENT_WINDOW_RESTORED:
    case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
    case SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED:
      window_owed_a_drawing = true;
      break;
    case SDL_EVENT_RENDER_TARGETS_RESET:
    case SDL_EVENT_RENDER_DEVICE_RESET:
      /* The picture in the texture went with the drawing surface. */
      texture_has_picture = false;
      window_owed_a_drawing = true;
      break;
    case SDL_EVENT_GAMEPAD_ADDED:
      open_pad(event.gdevice.which);
      break;
    case SDL_EVENT_GAMEPAD_REMOVED:
      close_pad(event.gdevice.which);
      break;
    case SDL_EVENT_WINDOW_DISPLAY_CHANGED:
    case SDL_EVENT_DISPLAY_CURRENT_MODE_CHANGED:
      choose_pacing();
      break;
    default:
      break;
    }
  }
  return any;
}

/* The window's events read, and what they asked of the real window done to it. Returns whether there
 * were any events. */
static bool read_and_apply_events(void) {
  bool any = read_events();
  apply_window_changes();
  return any;
}

/* Waits for the next frame's moment on the console's clock. The moment is an absolute one, so a
 * sleep that runs a little over is made up on the next frame, and the sleep need not be a precise
 * one, which spins the computer for the last part of it. */
static void wait_on_console_clock(void) {
  Uint64 now = pacing_now_ns();
  if (next_frame_ns == 0 || now > next_frame_ns + 4 * FRAME_NS) next_frame_ns = now; /* fell behind: start afresh */
  next_frame_ns += FRAME_NS;
  now = pacing_now_ns();
  if (next_frame_ns > now) pacing_wait_ns(next_frame_ns - now, false);
}

/* Holds a game the monitor paces to the fastest it may go (rg_pacing.h), by a clock of the
 * window's own. On a monitor that is holding the game it does nothing. With the window hidden or
 * minimised, when showing a picture waits for nothing, it is all that paces the game. */
static void keep_under_fastest(void) {
  Uint64 now = pacing_now_ns();
  earliest_next_ns = rg_earliest_next_frame(earliest_next_ns, now, rg_fastest_frame_ns(pacing));
  if (earliest_next_ns <= now) return;
  frames_held_by_clock++;
  pacing_wait_ns(earliest_next_ns - now, true);
}

/* The end of a frame. Where the monitor paces the frames, showing the picture has already waited
 * for the monitor, and all that is left is to see the game is not running away. */
static void wait_for_next_frame(void) {
  if (pacing.refreshes) keep_under_fastest();
  else wait_on_console_clock();
}

/* Every frame the buttons change, and the two after it (so what the game did about a press is
 * there to read): the buttons held, the ones that count as just pressed, and every variable. */
static void trace_frame(uint32_t held) {
  if (held != traced_buttons) traced_frames_left = 3;
  traced_buttons = held;
  if (traced_frames_left == 0) return;
  traced_frames_left--;

  fprintf(stderr, "frame %ld held", frames_played);
  for (int32_t i = 0; i < BUTTONS; i++)
    if (rg_held(i)) fprintf(stderr, " %s", button_names[i]);
  fprintf(stderr, " | pressed");
  for (int32_t i = 0; i < BUTTONS; i++)
    if (rg_pressed(i)) fprintf(stderr, " %s", button_names[i]);
  fprintf(stderr, " |");
  rg_game_dump_state();
  fputc('\n', stderr);
}

/* The keyboard presses its gamepad's buttons, and then every gamepad is read: a button down on
 * any of one player's is down for that player. A key that went down and came up again between two frames still counts
 * for the frame that follows, so a quick tap is never lost. A real gamepad is read by the buttons
 * a player has chosen for it; the keyboard's has the console's layout, whatever was chosen.
 *
 * In a game for several players each gamepad is the player it has been given in the menu
 * (rg_window_player_of_gamepad), the keyboard's own gamepad is player 1's, and player 2's keys
 * press player 2's buttons directly; in any other game every one of them is player 1's.
 *
 * Fills +masks+ (RG_MOST_PLAYERS of them) with each player's buttons held, a bit each, and returns
 * how many players to hand the runtime: read_buttons hands them to the game, and a shell's part
 * shown in this window is sent all of them as one player's. */
static int32_t players_held(uint32_t *masks) {
  uint32_t keyboard = keys_down | keys_tapped;
  keys_tapped = 0;
  for (uint32_t i = 0; i < FIRST_TRIGGER_BUTTON; i++)
    if (rg_window_console_has((int)i)) SDL_SetJoystickVirtualButton(keyboard_pad, keyboard_pad_buttons[i], (keyboard >> i) & 1u);
  SDL_UpdateGamepads();

  memset(masks, 0, RG_MOST_PLAYERS * sizeof *masks);
  for (uint32_t i = FIRST_TRIGGER_BUTTON; i < BUTTONS; i++)
    if (rg_window_console_has((int)i)) masks[0] |= keyboard & (1u << i); /* a key is all or nothing */
  uint32_t second_keys = second_keys_down | second_keys_tapped;
  masks[1] = second_keys;
  second_keys_tapped = 0;
  for (int pad = 0; pad < MOST_PADS; pad++) {
    if (!pads[pad]) continue;
    SDL_JoystickID id = SDL_GetGamepadID(pads[pad]);
    bool keyboards = id == keyboard_pad_id;
    int player = player_of_pad(id);
    if (player < 1 || player > RG_MOST_PLAYERS) continue;
    uint32_t *held = &masks[player - 1];
    for (uint32_t i = 0; i < BUTTONS; i++) {
      if (!rg_window_console_has((int)i)) continue; /* a button the console lacks presses nothing */
      if (keyboards) {
        if (i < FIRST_TRIGGER_BUTTON && SDL_GetGamepadButton(pads[pad], keyboard_pad_buttons[i])) *held |= 1u << i;
        continue;
      }
      for (int slot = 0; slot < RG_WINDOW_PADS_A_BUTTON; slot++) {
        int chosen = rg_window_pad_button((int)i, slot);
        if (chosen == RG_NO_PAD) continue;
        if ((pad_buttons_kept >> (uint32_t)chosen) & 1u) continue; /* pressed for the menu */
        if (chosen >= RG_PAD_LEFT_TRIGGER) {
          /* A trigger is down from RG_TRIGGER_HELD_FROM, and L2 and R2 keep how far it is pulled. */
          int percent = trigger_percent(pads[pad], chosen);
          if (percent >= RG_TRIGGER_HELD_FROM) *held |= 1u << i;
          if (i >= FIRST_TRIGGER_BUTTON && percent > 0) keep_pull(held, (int)i, percent);
        } else if (SDL_GetGamepadButton(pads[pad], (SDL_GamepadButton)chosen)) {
          *held |= 1u << i;
        }
      }
    }
  }
  /* A key for L2 or R2 is pulled all the way, whatever a gamepad says: player 1's keys and player 2's. */
  for (uint32_t i = FIRST_TRIGGER_BUTTON; i < BUTTONS; i++) {
    if (!rg_window_console_has((int)i)) continue;
    if ((keyboard >> i) & 1u) keep_pull(&masks[0], (int)i, 100);
    if ((second_keys >> i) & 1u) keep_pull(&masks[1], (int)i, 100);
  }
  return rg_seats_players_holding(masks, RG_MOST_PLAYERS);
}

/* Every player's buttons held as one, for a shell's part: its menu is one player's, worked from
 * any gamepad or key. */
static uint32_t buttons_held(void) {
  uint32_t masks[RG_MOST_PLAYERS];
  int32_t count = players_held(masks);
  uint32_t held = 0;
  for (int32_t player = 0; player < count; player++) held |= masks[player];
  return held;
}

static void read_buttons(void) {
  uint32_t masks[RG_MOST_PLAYERS];
  int32_t count = players_held(masks);
  rg_players_read(count, masks);
  if (tracing) trace_frame(masks[0]);
}

/* A gamepad SDL makes up, open: the keyboard's, or one a script plugs in. */
static SDL_Joystick *attach_virtual_pad(const char *name) {
  SDL_VirtualJoystickDesc pad;
  SDL_INIT_INTERFACE(&pad);
  pad.type = SDL_JOYSTICK_TYPE_GAMEPAD;
  pad.name = name;
  pad.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
  SDL_JoystickID id = SDL_AttachVirtualJoystick(&pad);
  if (!id) refuse_to_start("a gamepad cannot be made up");
  SDL_Joystick *made = SDL_OpenJoystick(id);
  if (!made) refuse_to_start("a made-up gamepad cannot be opened");
  return made;
}

/* A key as a script names it: SDL's name for it, with an underscore for each space (Right_Shift). */
static SDL_Scancode scripted_key_named(const char *name) {
  char spaced[64];
  size_t i = 0;
  for (; name[i] && i + 1 < sizeof spaced; i++) spaced[i] = name[i] == '_' ? ' ' : name[i];
  spaced[i] = '\0';
  return SDL_GetScancodeFromName(spaced);
}

static void push_key(SDL_Scancode key, bool down) {
  SDL_Event event;
  SDL_zero(event);
  event.type = down ? SDL_EVENT_KEY_DOWN : SDL_EVENT_KEY_UP;
  event.key.scancode = key;
  event.key.down = down;
  SDL_PushEvent(&event);
}

/* A part's last word: where every variable and list stands, in its result file. Written beside the
 * file and then moved into place, so an answer is never left half written by a window closed as it
 * was being written. Whether it was written.
 *
 * Must run on the thread the game plays on, and once: it reads every variable and list, through
 * part_result. */
static bool write_part_result(void) {
  char *writing = NULL;
  if (SDL_asprintf(&writing, "%s.writing", part_result_path) < 0) return false;
  part_result = fopen(writing, "wb");
  bool written = part_result != NULL;
  if (written) {
    rg_game_dump_state();
    written = fclose(part_result) == 0 && SDL_RenamePath(writing, part_result_path);
    part_result = NULL;
  }
  SDL_free(writing);
  return written;
}

/* A scripted run's last word: every variable, as --headless prints them at its end. A script that
 * runs out, or quits, while a shell's first screen is up ends the program with no word: the game
 * never started, so there are no variables of its to print. The window is saved either way. */
static _Noreturn void finish_script(void) {
  if (window_picture_file) save_window_picture();
  if (showing_shell) quit(0);
  puts("end");
  printing_script_end = 1;
  rg_game_dump_state();
  fflush(stdout);
  quit(0);
}

static _Noreturn void refuse_script(const char *word) {
  fprintf(stderr, "%s: the script has \"%s\", which is not a button mask or one of key:, keydown:, keyup:, hotkey:, hotkeydown:, "
                  "hotkeyup: or panel: with a name\n", rg_game_title, word);
  quit(2);
}

/* The made-up gamepads a script plugs in and presses, as a person's would come: padplug:1
 * plugs one in, and paddown:1:east and padup:1:east press and let go a button of it, by its name in
 * the settings file. */
#define SCRIPT_PADS 4
static SDL_Joystick *script_pads[SCRIPT_PADS];

static void apply_script_pad(const char *how, char *what) {
  char *button_name = strchr(what, ':');
  if (button_name) *button_name++ = '\0';
  int at = atoi(what) - 1;
  if (at < 0 || at >= SCRIPT_PADS) refuse_script(what);
  if (strcmp(how, "plug") == 0 && !button_name) {
    script_pads[at] = attach_virtual_pad("Gamepad");
    return;
  }
  bool down = strcmp(how, "down") == 0;
  if ((!down && strcmp(how, "up") != 0) || !button_name || !script_pads[at]) refuse_script(how);
  int button = rg_window_pad_button_named(button_name);
  if (button == RG_NO_PAD || button >= SDL_GAMEPAD_BUTTON_COUNT) refuse_script(button_name);
  SDL_SetJoystickVirtualButton(script_pads[at], button, down);
  SDL_UpdateJoysticks(); /* the button's event is queued after what the line said before it */
}

/* One word of a script line after its buttons: a key pressed by name, or the key a hotkey is on
 * now pressed (so what is tried is the key a player would press, which goes the way a player's
 * does, through the window's loop), a made-up gamepad, or a panel of the menu opened or shut. */
static void apply_script_word(char *word) {
  char *name = strchr(word, ':');
  if (!name) refuse_script(word);
  *name++ = '\0';
  bool is_hotkey = strncmp(word, "hotkey", 6) == 0;
  const char *how = word + (is_hotkey ? 6 : 3);
  if (strncmp(word, "pad", 3) == 0) {
    apply_script_pad(word + 3, name);
    return;
  }
  if (strcmp(word, "panel") == 0) {
    int panel = rg_window_panel_named(name);
    if (panel < 0) refuse_script(name);
    rg_window_show_panel(panel, !rg_window_panel_shown(panel));
    return;
  }
  if (!is_hotkey && strncmp(word, "key", 3) != 0) refuse_script(word);
  SDL_Scancode key = SDL_SCANCODE_UNKNOWN;
  if (is_hotkey) {
    for (int h = 0; h < RG_HOTKEY_COUNT; h++)
      if (strcmp(rg_window_hotkey_setting(h), name) == 0) key = (SDL_Scancode)rg_window_hotkey_key(h);
  } else {
    key = scripted_key_named(name);
  }
  if (key == SDL_SCANCODE_UNKNOWN) refuse_script(name);
  if (strcmp(how, "") == 0) {
    push_key(key, true);
    push_key(key, false);
  } else if (strcmp(how, "down") == 0) {
    push_key(key, true);
  } else if (strcmp(how, "up") == 0) {
    push_key(key, false);
  } else {
    refuse_script(word);
  }
}

/* The key a script presses for a console button: the first it has, or RG_NO_KEY for none. */
static int first_key_of(int button) {
  for (int slot = 0; slot < RG_WINDOW_KEYS_A_BUTTON; slot++) {
    int key = rg_window_button_key(button, slot);
    if (key != RG_NO_KEY) return key;
  }
  return RG_NO_KEY;
}

/* A button with no key cannot be pressed from the keyboard at all, so a script that holds one
 * stops there and says so, rather than playing on as if it had not. */
static _Noreturn void refuse_script_button_without_key(int button) {
  const char *name = rg_window_button_name(button);
  fprintf(stderr, "%s: the script holds %s, but %s has no key. Give %s a key in the settings file.\n", rg_game_title, name, name,
          name);
  quit(2);
}

/* The script's keys for the frame that is starting, a line of standard input: the buttons held
 * as a number (as --headless reads them), each one that changed sent as the key event a keyboard
 * would send, and then any words naming keys, hotkeys or panels. Returns whether there was a line:
 * a script that has run out holds nothing down. */
static bool press_scripted_keys(void) {
  char line[512];
  bool had_a_line = fgets(line, sizeof line, script_lines ? script_lines : stdin) != NULL;
  if (!had_a_line) line[0] = '\0';
  char *word = strtok(line, " \t\r\n");
  unsigned long mask = 0;
  if (word && word[0] >= '0' && word[0] <= '9') {
    mask = strtoul(word, NULL, 10);
    word = strtok(NULL, " \t\r\n");
  }
  for (uint32_t i = 0; i < BUTTONS; i++) {
    bool down = (mask >> i) & 1u;
    if (down == (bool)((scripted_keys >> i) & 1u)) continue;
    int key = first_key_of((int)i);
    if (key == RG_NO_KEY) refuse_script_button_without_key((int)i);
    push_key((SDL_Scancode)key, down);
  }
  scripted_keys = (uint32_t)mask;
  for (; word; word = strtok(NULL, " \t\r\n")) apply_script_word(word);
  return had_a_line;
}

/* Fresh clocks, for after the game was held and is going again: the time that went by is no
 * lateness, and no frames are owed to make it up. */
static void restart_clocks(void) {
  next_frame_ns = 0;
  earliest_next_ns = 0;
}

/* The speaker is emptied whenever the game stops making sound at the pace it plays (a pause, fast
 * forward), and is let run again once it does. What is queued would otherwise play late, and what
 * the game is held back from making is not owed. */
static void silence_speaker(bool silent) {
  if (!speaker) return;
  if (silent) {
    SDL_PauseAudioStreamDevice(speaker);
    SDL_ClearAudioStream(speaker);
  } else {
    SDL_ResumeAudioStreamDevice(speaker);
  }
  speaker_emptied_on_purpose = 1;
}

/* A step asked for while paused, with the menu closed, used up by asking. A save or load asked for
 * counts as one: the game plays a frame, to the boundary where a state is taken (the request stays until
 * serve_state_request takes it there), and the pause holds again. */
static bool consume_step_outside_menu(void) {
  if (rg_window_menu_is_open()) return false;
  return rg_window_consume_step() || rg_window_state_request_pending();
}

/* A pause, or the menu open: the game, its sound and its clock stop where they are and the picture
 * stays up, while the window goes on answering the menu, the hotkeys and the player's mouse. A step
 * lets the game run one frame and comes straight back here at the end of it.
 *
 * Nothing moves while a game is paused, so the window is drawn only when it has something new to
 * show: after an event, for a few frames while it settles, and every frame while the menu or a
 * window over the picture is open. Between those it sleeps until the window has an event
 * (rg_pause.h), and does nothing else. A paused game being played from a script is held a frame at
 * a time instead, since each time round it reads a line of the script, and is not drawn at all. */
static void hold_while_paused(void) {
  if (!game_held()) return;
  silence_speaker(true);
  int drawings_owed = 1;
  Uint64 next_line_due_ns = pacing_now_ns();
  while (game_held() && !consume_step_outside_menu()) {
    Uint64 began = SDL_GetTicksNS();
    if (scripted && !press_scripted_keys()) finish_script(); /* nothing left in the script could end the pause */
    drawings_owed = rg_pause_drawings_owed(drawings_owed, read_and_apply_events());
    write_files_due();
    bool window_open = window_open_over_picture();
    if (!scripted && (drawings_owed > 0 || window_open)) {
      present_still();
      if (drawings_owed > 0) drawings_owed--;
    }
    Uint64 spent = SDL_GetTicksNS() - began;
    if (scripted) {
      /* A frame between one line of the script and the next, on a clock of its own so that a sleep
       * that runs over is made up on the next. */
      Uint64 now = pacing_now_ns();
      next_line_due_ns += FRAME_NS;
      if (now > next_line_due_ns + 4 * FRAME_NS) next_line_due_ns = now;
      if (next_line_due_ns > now) pacing_wait_ns(next_line_due_ns - now, false);
      continue;
    }
    Uint64 frame_left = spent < FRAME_NS ? FRAME_NS - spent : 0;
    bool owes_a_file = rg_save_unwritten() || rg_window_settings_unwritten();
    /* An event cuts the sleep short, and is looked at at once. */
    SDL_WaitEventTimeout(NULL, rg_pause_wait_ms(drawings_owed, window_open, owes_a_file, frame_left));
  }
  restart_clocks();
  if (!game_held()) silence_speaker(false);
}

/* Fast forward plays several frames of the game for each picture shown (a "slot"): everything the
 * game does is done on every frame, and only the showing and the waiting happen once a slot. The
 * speaker is silent, since the game would make several times what it can play. A change of speed
 * starts the clocks afresh. */
static bool end_of_slot(void) {
  bool fast = rg_window_fast_forwarding() != 0;
  if (fast != was_fast_forwarding) {
    was_fast_forwarding = fast;
    silence_speaker(fast);
    restart_clocks();
    frames_in_slot = 0;
  }
  if (!fast) return true;
  if (++frames_in_slot < rg_window_fast_speed()) return false;
  frames_in_slot = 0;
  return true;
}

/* The computer's own clock, in its local time, handed to the cartridge's (rg_clock_reads). A
 * computer whose clock cannot be read leaves the cartridge's as it last was, or with no clock at
 * all, which the game is told. */
static void read_computer_clock(void) {
  SDL_Time now;
  SDL_DateTime local;
  if (!SDL_GetCurrentTime(&now) || !SDL_TimeToDateTime(now, &local, true)) return;
  rg_clock_reads(local.year, local.month, local.day, local.hour, local.minute, local.second);
}

/* The frame boundary: the picture the frame drew is shown, the clock comes round, and the
 * buttons for the next frame are read. A boundary that only ends the frame a waiting timer's
 * handler held up is no new frame, so a scripted run neither counts it nor stops before it
 * (rg_frame_ends_late), as the windowless run does; the window still shows it. */
static void sdl_wait_vblank(void) {
  serve_state_request();
  int late = rg_frame_ends_late();
  if (scripted && !late && frames_played >= frames_to_play) finish_script();
  Uint64 frame_ended = SDL_GetTicksNS();
  rg_window_frame_played(frame_ended, game_resumed_ns ? frame_ended - game_resumed_ns : 0);
  play_frame_sound();
  rg_frame_begins();
  if (!late) frames_played++;
  bool shown = end_of_slot();
  if (shown) present();
  write_files_due();
  read_events();
  if (shown) wait_for_next_frame();
  if (scripted) press_scripted_keys();
  read_and_apply_events();
  /* The one place a pause takes hold, after everything that could ask for it has been read: a step
   * leaves it for the game's next frame and not for a second look at the pause on the way. */
  hold_while_paused();
  read_buttons();
  read_computer_clock(); /* after any pause, so the frame it goes on with has the time now */
  game_resumed_ns = SDL_GetTicksNS();
}

/* The game stopped on purpose: its last picture stays up until the window is closed. */
static void sdl_halt(void) {
  if (scripted) finish_script();
  for (;;) {
    present();
    write_files_due();
    read_and_apply_events();
    wait_for_next_frame();
  }
}

/* A box that says why the program ends, drawn by the window over its last picture under +title+, as
 * the menu draws everything else it tells the player (rg_window_tell): a player who started the
 * program from the Finder has no terminal to read. The game is over, so nothing plays under it:
 * the sound stops, and the window waits on its events, drawing itself again after each so the menu
 * and a resize still work, until a button answers the box as its OK does, or the window is closed
 * or Escape pressed. Each ends the program failing, as the reason does.
 *
 * A script's run ends at the line that answers it, or with the box still up once its lines run
 * out, its --window-picture taken as it ends either way. Where the window cannot draw the box (it
 * has no renderer, or showing a picture failed) the system's own box says it instead
 * (show_system_box_without_window). */
static _Noreturn void tell_and_end(const char *title, const char *words) {
  status_on_close = 1;
  note_told(title, words);
  if (!renderer) {
    show_system_box_without_window(title, words);
    quit(1);
  }
  silence_speaker(true);
  rg_window_tell(title, words);
  for (;;) {
    draw_window();
    if (!SDL_RenderPresent(renderer)) {
      show_system_box_without_window(title, words);
      break;
    }
    if (!rg_window_told()[0]) break;
    if (scripted && !press_scripted_keys()) break;
    read_and_apply_events();
    if (scripted) pacing_wait_ns(FRAME_NS, false);
    else SDL_WaitEventTimeout(NULL, 100);
  }
  if (scripted && window_picture_file) save_window_picture();
  quit(1);
}

/* The game went wrong: said on the error stream, and in a box in the window. */
static void sdl_fault(const char *format, va_list args) {
  char message[512];
  vsnprintf(message, sizeof message, format, args);
  fprintf(stderr, "%s\n", message);
  tell_and_end("The game stopped", message);
}

/* A player's window has nobody to print the variables to: only a trace, on the error stream as
 * it goes, and a script's end, on the output, do; and the menu's window of them, which keeps them. */
static void sdl_dump_variable(const char *name, int32_t value) {
  if (part_result) {
    fprintf(part_result, "var %s %d\n", name, (int)value);
  } else if (collecting_variables) {
    rg_window_watch_note(name, value);
  } else if (printing_script_end) {
    printf("var %s %d\n", name, (int)value);
  } else if (tracing) {
    fprintf(stderr, " %s=%d", name, (int)value);
  }
}

/* ...nor the log of what was played: the window plays the sound itself. */
static void sdl_sound_logged(const char *line) { (void)line; }

/* ...nor the lists, but a part's answer holds them: "list NAME COUNT" and the items, oldest first. */
static void sdl_dump_list(const rg_list *list) {
  if (!part_result) return;
  fprintf(part_result, "list %s %d", list->name, (int)list->length);
  for (int32_t i = 0; i < list->length; i++) fprintf(part_result, " %d", (int)rg_list_load(list, rg_list_slot(list, i)));
  fputc('\n', part_result);
}

static const rg_driver sdl = {sdl_wait_vblank, sdl_halt, sdl_fault, sdl_dump_variable, sdl_sound_logged, sdl_dump_list};

/* A part of a shell plays with no window (--part RESULT). The shell that started it owns the one
 * window (show_shell_part, below), and the two talk down the part's standard streams:
 *
 *   from the part   each picture it draws: its width and height, two bytes each, then its pixels,
 *                   two bytes each, a row at a time (send_part_picture)
 *   to the part     after each picture of a menu, a line holding the buttons held for the frame
 *                   that starts, as one number with a bit a button, as --headless reads them
 *
 * The part ending is its last word: its answer is in result by then (write_part_result), or the
 * words of its fault are beside it (write_part_fault). A shell that goes away closes both streams,
 * and the part ends at the next picture it cannot send or line it cannot read, leaving no answer. */

/* Standard output takes the pictures as bytes. Windows would otherwise write a line's end its own way
 * inside them. */
static void send_part_pictures_as_bytes(void) {
#ifdef _WIN32
  _setmode(_fileno(stdout), _O_BINARY);
#endif
}

static void send_part_picture(const uint16_t *picture) {
  const uint16_t size[2] = {RG_SCREEN_WIDTH, RG_SCREEN_HEIGHT};
  size_t pixels = (size_t)RG_SCREEN_WIDTH * RG_SCREEN_HEIGHT;
  bool sent = fwrite(size, sizeof size, 1, stdout) == 1 && fwrite(picture, sizeof *picture, pixels, stdout) == pixels &&
              fflush(stdout) == 0;
  if (!sent) exit(0); /* the shell has gone */
}

/* The words a part stopped with, left beside its answer for the shell to tell the player in its
 * window (rg_shell.c's tell_part_fault), and on the error stream. */
static void write_part_fault(const char *words) {
  fprintf(stderr, "%s\n", words);
  char *path = NULL;
  if (SDL_asprintf(&path, "%s.fault", part_result_path) >= 0) SDL_SaveFile(path, words, strlen(words) + 1);
  SDL_free(path);
}

/* A menu's frame boundary: the picture goes to the shell, and the buttons for the next frame come back. */
static void part_wait_vblank(void) {
  rg_frame_begins();
  frames_played++;
  send_part_picture(rg_screen_shown());
  char line[64];
  if (!fgets(line, sizeof line, stdin)) exit(0); /* the shell has gone */
  uint32_t held = (uint32_t)strtoul(line, NULL, 10);
  rg_players_read(1, &held);
}

static void part_fault(const char *format, va_list args) {
  char words[512];
  vsnprintf(words, sizeof words, format, args);
  write_part_fault(words);
  exit(1);
}

/* The part came to its end. The picture of the frame it halted in is not sent: the shell would
 * answer it with buttons nobody is left to read. */
static void part_halt(void) {
  if (!write_part_result()) {
    write_part_fault("The answer of a part of this game cannot be written.");
    exit(1);
  }
  exit(0);
}

static const rg_driver part_driver = {part_wait_vblank, part_halt, part_fault, sdl_dump_variable, sdl_sound_logged, sdl_dump_list};

/* An unpacking plays on a thread of its own (--part-fast). An unpacking is a game whose routine may
 * work for a long time between two waits for a frame (a port rendering its music before it writes a
 * byte). Played on the thread that sends the pictures, a picture could be sent only at those waits,
 * and the shell's window would show a bar that stands still for as long as the routine works. So
 * the game plays on another thread, as fast as that thread goes, and the first thread sends the
 * newest picture a frame at a time.
 *
 * What crosses between the two is the picture and one number. The unpacking draws its own progress
 * bar, as game code, so at a wait for a frame its thread copies the picture it has drawn into
 * part_picture under a lock, at most once a frame's time, and the sending thread copies it out and
 * sends it. part_state says how the unpacking ended. Everything else of the game (its variables,
 * its lists, the screen it draws on) is the unpacking thread's alone while it plays.
 *
 * SDL's threads, locks and atomic numbers are used, which the program already links on every desktop
 * it is built for, so there is no code here for one system's threads.
 *
 * A shell that goes away part way (its window was closed) ends this program from the sending
 * thread, and the unpacking thread ends with it. Its answer is written beside the file and moved
 * into place (write_part_result), so no half an answer is left. */
enum { PART_PLAYING, PART_DONE, PART_FAULTED };
static SDL_AtomicInt part_state;
static SDL_Mutex *part_picture_lock;
static uint16_t part_picture[RG_SCREEN_WIDTH * RG_SCREEN_HEIGHT]; /* the newest the unpacking drew, under the lock */
static Uint64 part_picture_copied_ns;                             /* the unpacking thread's: when it last copied one */
static char part_fault_words[512];                                /* written before part_state says PART_FAULTED */

/* Must be 8 MB or more: the game's routines were written for the main thread's stack, and a
 * thread's own is far smaller on some systems unless it is asked for. */
#define PART_THREAD_STACK_BYTES (8 * 1024 * 1024)

/* The unpacking's picture as it stands, copied for the window: every time when +always+, else only
 * when a frame's time has gone by since the last, since making the picture is work of its own. */
static void copy_part_picture(bool always) {
  Uint64 now = SDL_GetTicksNS();
  if (!always && part_picture_copied_ns && now - part_picture_copied_ns < FRAME_NS) return;
  part_picture_copied_ns = now;
  const uint16_t *picture = rg_screen_shown();
  SDL_LockMutex(part_picture_lock);
  memcpy(part_picture, picture, sizeof part_picture);
  SDL_UnlockMutex(part_picture_lock);
}

/* The unpacking thread has nothing left to do, and waits for the sending thread to end the program. */
static _Noreturn void part_thread_rests(int state) {
  SDL_SetAtomicInt(&part_state, state);
  for (;;) SDL_Delay(1000);
}

/* The unpacking's frame boundary: nothing waits, no button is read and no sound is played. */
static void part_thread_wait_vblank(void) {
  rg_frame_begins();
  frames_played++;
  copy_part_picture(false);
}

static void part_thread_fault(const char *format, va_list args) {
  vsnprintf(part_fault_words, sizeof part_fault_words, format, args);
  part_thread_rests(PART_FAULTED);
}

/* The unpacking came to its end: its last picture (the whole bar) and its answer. */
static void part_thread_halt(void) {
  copy_part_picture(true);
  if (!write_part_result()) {
    snprintf(part_fault_words, sizeof part_fault_words, "%s cannot write its answer (%s)", rg_game_title, SDL_GetError());
    part_thread_rests(PART_FAULTED);
  }
  part_thread_rests(PART_DONE);
}

static const rg_driver part_thread_driver = {part_thread_wait_vblank, part_thread_halt, part_thread_fault,
                                             sdl_dump_variable,       sdl_sound_logged, sdl_dump_list};

static int play_part(void *unused) {
  (void)unused;
  rg_play_frames();
  part_thread_halt(); /* a game with no game loop ends */
  return 0;
}

/* Starts the unpacking on its thread and sends its pictures until it ends: the newest one each
 * frame's time. How the unpacking ended is read before its picture is, so its last picture, the
 * whole bar, is sent before the program ends. */
static _Noreturn void play_part_on_thread(void) {
  static uint16_t sent[RG_SCREEN_WIDTH * RG_SCREEN_HEIGHT];
  part_picture_lock = SDL_CreateMutex();
  rg_active_driver = &part_thread_driver;
  SDL_PropertiesID properties = SDL_CreateProperties();
  SDL_SetPointerProperty(properties, SDL_PROP_THREAD_CREATE_ENTRY_FUNCTION_POINTER, (void *)play_part);
  SDL_SetStringProperty(properties, SDL_PROP_THREAD_CREATE_NAME_STRING, "unpacking");
  SDL_SetNumberProperty(properties, SDL_PROP_THREAD_CREATE_STACKSIZE_NUMBER, PART_THREAD_STACK_BYTES);
  SDL_Thread *thread = part_picture_lock ? SDL_CreateThreadWithProperties(properties) : NULL;
  SDL_DestroyProperties(properties);
  if (!thread) {
    write_part_fault("The unpacking cannot be started.");
    exit(1);
  }
  SDL_DetachThread(thread);
  for (;;) {
    int state = SDL_GetAtomicInt(&part_state);
    SDL_LockMutex(part_picture_lock);
    memcpy(sent, part_picture, sizeof sent);
    SDL_UnlockMutex(part_picture_lock);
    send_part_picture(sent);
    if (state == PART_DONE) exit(0);
    if (state == PART_FAULTED) {
      write_part_fault(part_fault_words);
      exit(1);
    }
    SDL_DelayNS(FRAME_NS);
  }
}

/* A part played to its end, from this program's own start (--part RESULT): never returns. */
static _Noreturn void play_part_for_shell(void) {
  send_part_pictures_as_bytes();
  if (part_fast) play_part_on_thread();
  rg_active_driver = &part_driver;
  rg_play_frames();
  part_halt(); /* a game with no game loop ends */
  exit(0);
}

/* --- a shell's parts, shown in this window (rg_shell.h's rg_shell_window) --- */

/* What a part has sent and the window has not yet drawn, read as it comes. */
typedef struct {
  SDL_IOStream *from;
  uint8_t *bytes;
  size_t held, room;
  bool ended; /* the part closed its end, or sent what is no picture */
} part_output;

/* Room for two pictures of four times the game's own pixels: a part of a game shown in bigger
 * pixels draws the whole screen. */
#define PART_OUTPUT_ROOM (2 * (2 * sizeof(uint16_t) + 4 * sizeof(uint16_t) * RG_SCREEN_WIDTH * RG_SCREEN_HEIGHT))

/* Reads what the part has sent so far. Never waits: SDL hands back at once when there is nothing yet. */
static void read_part_output(part_output *output) {
  while (!output->ended && output->held < output->room) {
    size_t got = SDL_ReadIO(output->from, output->bytes + output->held, output->room - output->held);
    if (got == 0) {
      if (SDL_GetIOStatus(output->from) != SDL_IO_STATUS_NOT_READY) output->ended = true;
      return;
    }
    output->held += got;
  }
}

/* The oldest whole picture the part has sent, put in the part's texture and taken off the front:
 * whether there was one. */
static bool take_part_picture(part_output *output) {
  uint16_t size[2];
  if (output->held < sizeof size) return false;
  memcpy(size, output->bytes, sizeof size);
  size_t whole = sizeof size + sizeof(uint16_t) * size[0] * size[1];
  if (size[0] == 0 || size[1] == 0 || whole > output->room) {
    output->ended = true;
    return false;
  }
  if (output->held < whole) return false;
  if (!part_texture || part_texture_width != size[0] || part_texture_height != size[1]) {
    if (part_texture) SDL_DestroyTexture(part_texture);
    part_texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_XBGR1555, SDL_TEXTUREACCESS_STREAMING, size[0], size[1]);
    if (part_texture) SDL_SetTextureScaleMode(part_texture, SDL_SCALEMODE_NEAREST);
    part_texture_width = size[0];
    part_texture_height = size[1];
  }
  if (part_texture) SDL_UpdateTexture(part_texture, NULL, output->bytes + sizeof size, size[0] * (int)sizeof(uint16_t));
  memmove(output->bytes, output->bytes + whole, output->held - whole);
  output->held -= whole;
  return true;
}

/* Waits for the part's next picture, reading the window's events now and then meanwhile: whether
 * one came, or the part ended. */
static bool wait_for_part_picture(part_output *output) {
  for (int waits = 1; !take_part_picture(output); waits++) {
    if (output->ended) return false;
    size_t held = output->held;
    read_part_output(output);
    if (output->held != held || output->ended) continue;
    SDL_Delay(1);
    if (waits % 16 == 0) read_and_apply_events();
  }
  return true;
}

/* The picture a part last sent, with the menu over it, shown. */
static void present_part_picture(void) {
  for (int i = 0; i < draws_per_picture; i++) {
    draw_window();
    SDL_RenderPresent(renderer);
  }
  window_owed_a_drawing = true;
  if (timing_frames) remember_picture_shown();
}

/* The buttons held, sent to the part as the line it reads for its next frame. A part that has
 * ended takes none, and its end is found when its next picture is waited for. */
static void send_part_buttons(SDL_IOStream *to, uint32_t held) {
  char line[16];
  size_t length = (size_t)snprintf(line, sizeof line, "%u\n", (unsigned)held);
  size_t sent = 0;
  while (sent < length) {
    size_t wrote = SDL_WriteIO(to, line + sent, length - sent);
    if (wrote == 0 && SDL_GetIOStatus(to) != SDL_IO_STATUS_NOT_READY) return;
    sent += wrote;
  }
  SDL_FlushIO(to);
}

/* A menu, a frame at a time: its picture shown, then the window's events, the frame's wait and a
 * pause (the window's menu open over it holds it here), and the buttons sent for its next frame. */
static void show_menu_part(part_output *output, SDL_IOStream *buttons) {
  while (wait_for_part_picture(output)) {
    present_part_picture();
    write_files_due();
    read_events();
    wait_for_next_frame();
    if (scripted) press_scripted_keys();
    read_and_apply_events();
    hold_while_paused();
    /* A button pressed answers what the shell told the player, as its OK does (key_changed), and
     * does what it does on the menu as well: a player with no mouse is never left under the box. */
    send_part_buttons(buttons, buttons_held());
  }
}

/* An unpacking, which plays as fast as it can and takes no buttons: the newest picture it has sent
 * is shown each frame, so the window keeps answering however long it works between two. */
static void show_unpacking_part(part_output *output) {
  for (;;) {
    read_part_output(output);
    while (take_part_picture(output)) {}
    present_part_picture();
    if (output->ended) return;
    write_files_due();
    read_and_apply_events();
    wait_for_next_frame();
  }
}

/* rg_shell_window's show_part. The script a test plays the menu from is read for as long as this
 * part plays, in place of the game's own, and the keys it left down are let go at the end. */
static int show_shell_part(SDL_Process *part, int fast, const char *keys) {
  part_output output = {SDL_GetProcessOutput(part), malloc(PART_OUTPUT_ROOM), 0, PART_OUTPUT_ROOM, false};
  if (!output.from || !output.bytes) output.ended = true;
  int game_is_scripted = scripted;
  script_lines = keys ? fopen(keys, "rb") : NULL;
  scripted = script_lines != NULL;
  part_shown = part;
  if (fast) show_unpacking_part(&output);
  else show_menu_part(&output, SDL_GetProcessInput(part));
  int status = 1;
  bool ended_well = SDL_WaitProcess(part, true, &status) && status == 0;
  part_shown = NULL;
  free(output.bytes);
  for (uint32_t i = 0; i < BUTTONS; i++)
    if ((scripted_keys >> i) & 1u) push_key((SDL_Scancode)first_key_of((int)i), false);
  scripted_keys = 0;
  read_events();
  if (script_lines) fclose(script_lines);
  script_lines = NULL;
  scripted = game_is_scripted;
  return ended_well;
}

typedef struct {
  bool done;
  char *path;
} picked_file;

static void file_picked(void *user, const char *const *files, int filter) {
  (void)filter;
  picked_file *picked = user;
  if (files && files[0]) picked->path = SDL_strdup(files[0]);
  picked->done = true;
}

/* rg_shell_window's pick_copy. THE DIALOG IS THE WINDOW'S OWN: given the window, a Mac opens it as
 * a sheet on the window, where one given none is a panel by itself that can open behind another
 * program's windows. SDL answers from the events it reads on this thread, so they are read here
 * until it has, and the window is drawn meanwhile: it stays as it was, the chosen line showing.
 *
 * The keyboard is let go afterwards. The key that chose the line can come up while the dialog has
 * the keyboard, and the window would then go on holding it down. */
static char *pick_shell_copy(int folder) {
  picked_file picked = {false, NULL};
  if (folder) SDL_ShowOpenFolderDialog(file_picked, &picked, window, NULL, false);
  else SDL_ShowOpenFileDialog(file_picked, &picked, window, NULL, 0, NULL, false);
  while (!picked.done) {
    read_and_apply_events();
    present_still();
    SDL_Delay(10);
  }
  SDL_ResetKeyboard();
  read_events();
  keys_down = keys_tapped = 0;
  second_keys_down = second_keys_tapped = 0;
  memset(key_down_as, 0, sizeof key_down_as);
  return picked.path;
}

/* rg_shell_window's tell: a box the window draws over its picture (rg_window_tell), under the title
 * of the shell's Load ROM line, which nothing waits for: not a box of the system's
 * (show_system_box_without_window says why). A box drawn here is answered through the events the
 * window already reads, and a player who never answers it still has the menu under it. */
static void tell_in_shell_window(const char *words) {
  rg_window_tell("Load ROM", words);
  note_told("Load ROM", words);
  window_owed_a_drawing = true;
}

static void open_shell_settings(void) {
  if (!rg_window_menu_is_open()) rg_window_menu_toggle();
}

static const rg_shell_window window_for_shell = {show_shell_part, pick_shell_copy, tell_in_shell_window, open_shell_settings,
                                                 save_window_picture_at};

/* A shell's first screen is done and the game has its data pack: the window is the game's from
 * here. What the window's menu was asked for meanwhile is not the game's to do, and the menu shuts
 * if the game has none. The last picture a part drew stays up until the game shows its first. */
static void end_shell_showing(void) {
  showing_shell = false;
  rg_window_clear_told();
  if (part_texture) SDL_DestroyTexture(part_texture);
  part_texture = NULL;
  if (rg_window_menu_is_open() && !rg_game_has_menu) rg_window_menu_toggle();
  rg_state_request request;
  rg_window_take_state_request(&request);
  window_owed_a_drawing = true;
  restart_clocks();
}

#if RG_CONSOLE_PLAYS_BIOS_START_UP
/* The player's BIOS, read whole, or NULL. */
static void *read_console_bios(void) {
  if (!console_bios_looked_for) find_console_bios(NULL);
  if (!console_bios_path[0]) return NULL;
  size_t size = 0;
  void *bytes = SDL_LoadFile(console_bios_path, &size);
  if (bytes && size == RG_BIOS_BOOT_BIOS_BYTES) return bytes;
  SDL_free(bytes);
  fprintf(stderr, "%s: VBlank cannot read %s.%s\n", rg_game_title, console_bios_path, RG_CONSOLE_BIOS_NO_START_UP_SENTENCE);
  return NULL;
}

/* One frame of the start-up's sound to the speaker, at the player's volume: the console's own
 * mix, at its own rate, which the speaker's stream changes to the computer's. The stream is kept a
 * few frames ahead, as the game's sound is. */
static void play_start_up_sound(const int16_t *samples, int count) {
  if (!speaker || count <= 0) return;
  int16_t loud[2 * RG_BIOS_BOOT_SOUND_MOST];
  memcpy(loud, samples, sizeof loud[0] * 2u * (size_t)count);
  rg_window_apply_volume(loud, (size_t)(2 * count));
  int bytes = 2 * count * (int)sizeof loud[0];
  int waiting = SDL_GetAudioStreamQueued(speaker);
  if (waiting > SOUND_BEHIND_FRAMES * bytes) return;
  if (waiting < bytes) {
    static const int16_t quiet[2 * RG_BIOS_BOOT_SOUND_MOST];
    for (int i = 0; i < SOUND_AHEAD_FRAMES; i++) SDL_PutAudioStreamData(speaker, quiet, bytes);
  }
  SDL_PutAudioStreamData(speaker, loud, bytes);
}

/* The console's own start-up, before the game's first frame (see the top of this file). Each of its
 * frames is shown and heard the way the game's are, on the same pacing; its pictures have eight bits
 * a colour (mGBA's way of working out the console's blends), so they go through a texture of their
 * own. Closing the window ends it, and the program, as it ends a game. */
static void play_console_start_up(void) {
  if (!start_up_wanted()) return;
  void *bios = read_console_bios();
  if (!bios) return;
  rg_bios_boot *boot = rg_bios_boot_open(bios, rg_cartridge_start, rg_cartridge_size);
  SDL_free(bios);
  if (!boot) return;
  SDL_Texture *start_up = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_XBGR8888, SDL_TEXTUREACCESS_STREAMING,
                                            RG_BIOS_BOOT_WIDTH, RG_BIOS_BOOT_HEIGHT);
  if (start_up) SDL_SetTextureScaleMode(start_up, SDL_SCALEMODE_NEAREST);
  if (speaker) {
    SDL_AudioSpec mixed = {SDL_AUDIO_S16, 2, rg_bios_boot_sound_rate(boot)};
    SDL_SetAudioStreamFormat(speaker, &mixed, NULL);
    SDL_SetAudioStreamFrequencyRatio(speaker, (float)pacing.speed);
  }

  long frames = 0;
  while (rg_bios_boot_play_frame(boot)) {
    frames++;
    const int16_t *samples;
    int count = rg_bios_boot_sound(boot, &samples);
    if (!rg_window_paused() && !rg_window_fast_forwarding()) play_start_up_sound(samples, count);
    if (start_up && !scripted) {
      SDL_UpdateTexture(start_up, NULL, rg_bios_boot_picture(boot), RG_BIOS_BOOT_WIDTH * (int)sizeof(uint32_t));
      for (int i = 0; i < draws_per_picture; i++) {
        SDL_SetRenderDrawColor(renderer, 0, 0, 0, 255);
        SDL_RenderClear(renderer);
        SDL_RenderTexture(renderer, start_up, NULL, NULL);
        SDL_RenderPresent(renderer);
      }
    }
    read_and_apply_events();
    if (!scripted) wait_for_next_frame();
  }

  if (speaker) {
    SDL_AudioSpec game = {SDL_AUDIO_S16, 2, RG_SOUND_RATE};
    SDL_SetAudioStreamFormat(speaker, &game, NULL);
  }
  if (start_up) SDL_DestroyTexture(start_up);
  rg_bios_boot_close(boot);
  window_owed_a_drawing = true;
  restart_clocks();
  if (scripted) printf("start_up_frames %ld\n", frames);
}
#endif

/* The gamepad the keyboard presses: one SDL makes up. It turns up among the gamepads like any
 * other, and is opened and read the way they are.
 *
 * It is given every button a standard gamepad has, though the keyboard presses ten of them. SDL
 * numbers a made-up gamepad's buttons by counting only the ones it is declared to have, so a pad declared
 * to have just these ten would have its directions under different numbers from a real one's. */
static void attach_keyboard_pad(void) {
  keyboard_pad = attach_virtual_pad("Keyboard");
  keyboard_pad_id = SDL_GetJoystickID(keyboard_pad);
  read_events(); /* takes it up as a gamepad, with any real ones already plugged in */
}

/* Player 2's keys as --help says them: the four that move, then "H is A" for each other button of
 * the console's, the words before them on the line, kept within 80 columns, with a full stop. */
static void print_second_player_keys(void) {
  /* Up, left, down and right, in the order W A S D is said; then the rest. */
  static const int pad[] = {6, 5, 7, 4};
  static const int rest[] = {0, 1, 9, 8, 2, 3, 10, 11, 12, 13, 14};
  printf(" %s, %s, %s and %s move,", rg_window_key_name(rg_window_player_button_key(2, pad[0], 0)),
         rg_window_key_name(rg_window_player_button_key(2, pad[1], 0)), rg_window_key_name(rg_window_player_button_key(2, pad[2], 0)),
         rg_window_key_name(rg_window_player_button_key(2, pad[3], 0)));
  int column = 57; /* the end of "  Player 2 can also use these keys: W, A, S and D move," */
  int left = 0;
  for (size_t i = 0; i < sizeof rest / sizeof rest[0]; i++)
    if (rg_window_console_has(rest[i])) left++;
  for (size_t i = 0; i < sizeof rest / sizeof rest[0]; i++) {
    if (!rg_window_console_has(rest[i])) continue;
    char words[48];
    left--;
    snprintf(words, sizeof words, "%s is %s%s", rg_window_key_name(rg_window_player_button_key(2, rest[i], 0)),
             rg_window_button_name(rest[i]), left ? "," : ".");
    int length = (int)strlen(words);
    if (column + 1 + length > 78) {
      printf("\n  %s", words);
      column = 2 + length;
    } else {
      printf(" %s", words);
      column += 1 + length;
    }
  }
  printf("\n\n");
}

/* What --help prints: the keys as the window starts with them, read from the window's own table so
 * this cannot say a key the window does not use, and the options a player has a use for. The rest
 * (--headless, --scripted-keys, --trace, --window-picture, --usual-settings, and --frame-times,
 * --refresh-rate and --counted-clock, which measure the pacing and are told in
 * .claude/testing/desktop.md) are how the tests and the framework's own people drive the program,
 * and are left out. Nothing is opened: no window, no settings file, no folder. */
static void print_usage(const char *program) {
  const char *name = program;
  for (const char *c = program; *c; c++) {
    if (*c == '/' || *c == '\\') name = c + 1; /* the program's own name, not the folders it is in */
  }
  rg_window_use_key_names(scancode_name, scancode_named);
  rg_window_use_game_controls(rg_game_controls);
  rg_window_use_keyboard(rg_game_keyboard);
  rg_window_use_players(rg_game_seats[0]);
  rg_window_use_console_buttons(RG_CONSOLE_BUTTONS);
  rg_window_use_y_pad(RG_Y_PAD_BUTTON, RG_Y_ON_ITS_OWN_LINE);
  rg_window_use_defaults();

  printf("Usage: %s [options]\n\n", name);
  printf("Play %s, a game built with VBlank.\n\n", rg_game_title);
  printf("Keys:\n");
  for (int button = 0; button < RG_WINDOW_BUTTONS; button++) {
    if (!rg_window_console_has(button)) continue;
    printf("  %-18s", rg_window_button_name(button));
    const char *between = "";
    for (int slot = 0; slot < RG_WINDOW_KEYS_A_BUTTON; slot++) {
      int key = rg_window_button_key(button, slot);
      if (key == RG_NO_KEY) continue;
      printf("%s%s", between, rg_window_key_name(key));
      between = ", ";
    }
    printf("\n");
  }
  for (int hotkey = 0; hotkey < RG_HOTKEY_COUNT; hotkey++) {
    printf("  %-18s%s%s\n", rg_window_hotkey_name(hotkey), rg_window_key_name(rg_window_hotkey_key(hotkey)),
           hotkey == RG_HOTKEY_FAST_FORWARD ? " (hold it down)" : "");
  }
  printf("  %-18s%s\n", "Quit", "Escape");
  if (rg_game_has_menu)
    printf("\nPress F1, or the key above Tab, to open the menu. The game waits while the\n"
           "menu is open. In the menu, you can change fast forward, the window size,\n"
           "fullscreen, the volume, mute and the frame rate. You can also quit there.\n"
           "Use the arrows to move, and Return to choose.\n");
  printf("\nA gamepad works too.\n");
  if (rg_game_has_menu)
    printf("To open the menu with a gamepad, press Back and Start together, or the guide\n"
           "button. In the menu, the D-pad moves, A chooses and B closes the menu.\n");
  printf("The settings file changes the keys and the gamepad buttons.\n\n");
  if (rg_seats_several_players(rg_game_seats[0])) {
    printf("More players:\n"
           "  Each gamepad is one player. The first gamepad is player 1, the second is\n"
           "  player 2, and so on. A gamepad keeps its player until you disconnect it.\n");
    if (rg_game_has_menu)
      printf("  In the menu, under %s, player 1 can change the keys of each player, and\n"
             "  the player of each gamepad. Only player 1 works the menu.\n",
             rg_menu_controls_heading);
    printf("  Player 2 can also use these keys:");
    print_second_player_keys();
  }
  printf("Files:\n"
         "  The save and the settings are kept in a folder named for the game, among\n"
         "  the files this computer keeps for each program. The settings are a text\n"
         "  file, settings.txt, which you can edit.\n\n");
  printf("Options:\n"
         "  --save-file PATH       Keep the save in PATH. A .sav file from an emulator\n"
         "                         works.\n"
         "  --data-pack PATH       The data pack, for a game built with its pack left out.\n"
         "  --pack-folder DIR      With a shell, keep the data pack in DIR.\n"
         "  --settings-file PATH   Read and write the settings in PATH only.\n"
         "  --config-dir DIR       Keep the settings files in DIR.\n"
         "  -h, --help             Print this.\n");
}

int main(int argc, char **argv) {
  if (argc > 1 && strcmp(argv[1], "--headless") == 0) return rg_headless_main(argc - 1, argv + 1);
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
      print_usage(argv[0]);
      return 0;
    }
  }
  rg_shell_asked shell_asked = {NULL, NULL, NULL, NULL, NULL, NULL, NULL};
  const char *save_file_asked_for = NULL;
  const char *settings_file_asked_for = NULL;
  int usual_settings_asked_for = 0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--save-file") == 0 && i + 1 < argc) save_file_asked_for = argv[i + 1];
    if (strcmp(argv[i], "--settings-file") == 0 && i + 1 < argc) settings_file_asked_for = argv[i + 1];
    if (strcmp(argv[i], "--config-dir") == 0 && i + 1 < argc) config_dir_asked_for = argv[i + 1];
    if (strcmp(argv[i], "--usual-settings") == 0) usual_settings_asked_for = 1;
    if (strcmp(argv[i], "--window-picture") == 0 && i + 1 < argc) window_picture_file = argv[i + 1];
    if (strcmp(argv[i], "--told") == 0 && i + 1 < argc) told_file = argv[i + 1];
    if (strcmp(argv[i], "--trace") == 0) tracing = 1;
    if (strcmp(argv[i], "--part") == 0 && i + 1 < argc) part_result_path = argv[i + 1];
    if (strcmp(argv[i], "--part-fast") == 0) part_fast = 1;
    if (strcmp(argv[i], "--pack-folder") == 0 && i + 1 < argc) shell_asked.pack_folder = argv[i + 1];
    if (strcmp(argv[i], "--shell-copy") == 0 && i + 1 < argc) shell_asked.copy = argv[i + 1];
    if (strcmp(argv[i], "--shell-menu-keys") == 0 && i + 1 < argc) shell_asked.menu_keys = argv[i + 1];
    if (strcmp(argv[i], "--shell-settings-keys") == 0 && i + 1 < argc) shell_asked.settings_keys = argv[i + 1];
    if (strcmp(argv[i], "--shell-picks") == 0 && i + 1 < argc) shell_asked.picks = argv[i + 1];
    if (strcmp(argv[i], "--shell-pick-pictures") == 0 && i + 1 < argc) shell_asked.pick_pictures = argv[i + 1];
    if (strcmp(argv[i], "--shell-told") == 0 && i + 1 < argc) shell_asked.told = argv[i + 1];
#if RG_CONSOLE_PLAYS_BIOS_START_UP
    if (strcmp(argv[i], "--start-up") == 0) start_up_asked = 1;
#endif
    if (strcmp(argv[i], "--frame-times") == 0) timing_frames = 1;
    if (strcmp(argv[i], "--counted-clock") == 0) counted_clock = 1;
    if (strcmp(argv[i], "--refresh-rate") == 0 && i + 1 < argc) pretended_refreshes_a_second = strtod(argv[i + 1], NULL);
    if (strcmp(argv[i], "--scripted-keys") == 0 && i + 1 < argc) {
      scripted = 1;
      frames_to_play = strtol(argv[i + 1], NULL, 10);
    }
    /* A game built with its data pack left out is handed the pack here (rg_start_file_read). */
    if (strcmp(argv[i], "--data-pack") == 0 && i + 1 < argc && !rg_start_file_read(argv[i + 1]))
      refuse_to_start("the data pack cannot be read");
  }

  /* A part of a shell has no window: the shell that started it shows what it draws. */
  if (part_result_path) play_part_for_shell();

  if (!SDL_Init(SDL_INIT_VIDEO)) refuse_to_start("the display cannot be reached");
  if (!SDL_InitSubSystem(SDL_INIT_GAMEPAD)) refuse_to_start("the buttons cannot be read");
  load_settings(settings_file_asked_for, usual_settings_asked_for);
  /* High pixel density asks for the screen's real pixels on a Retina display. Without it the
   * whole number the picture is scaled by is worked out in the display's larger "points", and the
   * system then stretches the result to the real pixels itself, smoothing it as it goes. The
   * window opens the size it was left at, and fullscreen if that is how it was left. */
  SDL_WindowFlags flags = SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY;
  if (rg_window_fullscreen()) flags |= SDL_WINDOW_FULLSCREEN;
  window = SDL_CreateWindow(rg_game_title, RG_SHOWN_WIDTH * rg_window_scale(), RG_SHOWN_HEIGHT * rg_window_scale(), flags);
  if (!window) refuse_to_start("the window cannot be opened");
  note_window_opened();
  SDL_SetWindowMinimumSize(window, RG_SHOWN_WIDTH, RG_SHOWN_HEIGHT);
  rg_window_consume_changes(); /* the window opened as the settings ask: nothing is left to do to it */
  renderer = SDL_CreateRenderer(window, NULL);
  if (!renderer) refuse_to_start("nothing can draw into the window");
  /* The picture is drawn over the whole of the logical size, so a game of big pixels has each of its
   * pixels stretched to RG_PIXEL_SIZE of the console's, and the window's scale counts those. */
  SDL_SetRenderLogicalPresentation(renderer, RG_SHOWN_WIDTH, RG_SHOWN_HEIGHT, SDL_LOGICAL_PRESENTATION_INTEGER_SCALE);
  texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_XBGR1555, SDL_TEXTUREACCESS_STREAMING, RG_WHOLE_WIDTH,
                              RG_WHOLE_HEIGHT);
  if (!texture) refuse_to_start("the picture cannot be made");
  SDL_SetTextureScaleMode(texture, SDL_SCALEMODE_NEAREST);
  /* The menu's boxes are see-through, and fade at their edges. */
  SDL_SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_BLEND);
  rg_window_menu_reset(RG_SHOWN_WIDTH, RG_SHOWN_HEIGHT);
  attach_keyboard_pad();
  open_speaker();
  choose_pacing();
  /* A shell has no data pack until the player's copy has been unpacked: the pack is made first, by
   * its parts (rg_shell.c), each shown in this window, and then the game starts in it as any game
   * handed its pack does. The window is opened before any of that and is never closed between. */
  if (rg_shell_facts) {
    showing_shell = true;
    char *pack = rg_shell_pack_path(&shell_asked, &window_for_shell);
    if (!pack) quit(0);
    end_shell_showing();
    if (!rg_start_file_read(pack)) refuse_to_start("the data pack cannot be read");
    SDL_free(pack);
  }
  choose_save_file(save_file_asked_for);
  read_save_file();
  choose_state_folder(save_file_asked_for);
  show_state_slots();

#if RG_CONSOLE_PLAYS_BIOS_START_UP
  play_console_start_up();
#endif
  read_computer_clock();
  rg_active_driver = &sdl;
  rg_play_frames();
  /* A game with no game loop ends; its last picture stays up like a halt's. */
  sdl_halt();
  return 0;
}
