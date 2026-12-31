/*
 * What the window keeps for a player (see rg_window.h), as plain C with no window under it.
 */
#include "rg_window.h"
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* SDL's scancodes are USB's usage numbers for the key, which do not change; rg_sdl.c asserts
 * every one of these is SDL's. */
#define KEY_A 4
#define KEY_C 6
#define KEY_E 8
#define KEY_R 21
#define KEY_Q 20
#define KEY_W 26
#define KEY_N 17
#define KEY_M 16
#define KEY_P 19
#define KEY_S 22
#define KEY_X 27
#define KEY_Z 29
#define KEY_RETURN 40
#define KEY_BACKSPACE 42
#define KEY_TAB 43
#define KEY_F1 58
#define KEY_F3 60
#define KEY_F11 68
#define KEY_RIGHT 79
#define KEY_LEFT 80
#define KEY_DOWN 81
#define KEY_UP 82
#define KEY_RIGHT_SHIFT 229

/* Every key a button can have, all the buttons together. */
#define BUTTON_KEY_SLOTS (RG_WINDOW_BUTTONS * RG_WINDOW_KEYS_A_BUTTON)

/* A console button: the keys and the gamepad button it starts on, and its names.
 *
 * The keys are mGBA's, so a player who has used it knows them: the arrows for the pad, X for A, Z
 * for B, A and S for the shoulders, Return for Start and Backspace for Select, and Right Shift for
 * Select too, for a keyboard with no Backspace. On a gamepad the buttons are where the console has
 * them: A on the right, B below it (the numbers are SDL_GamepadButton's, in the order pad_kinds
 * lists them).
 *
 * The buttons only some consoles have start where those consoles' controllers have them: the Super
 * Nintendo's X and Y (a PlayStation's Triangle and Square) are W and Q, above the shoulders' S and A,
 * and the top and left face buttons; the Genesis's C is the C key, beside Z and X, and the left face
 * button, so its Y starts elsewhere, on a settings line of its own (rg_window_use_y_pad). A
 * PlayStation's L2 and R2 are E and R, on the top row beside Q and W, and the gamepad's triggers.
 * Live::Settings has the same table. */
typedef struct {
  int keys[RG_WINDOW_KEYS_A_BUTTON];
  int pad;
  const char *name;    /* what a player sees */
  const char *setting; /* its name in the settings file */
} button_kind;

#define WINDOW_Y 11 /* Y's row in button_kinds */
static const button_kind button_kinds[RG_WINDOW_BUTTONS] = {
  {{KEY_X, 0}, 1, "A", "a"},
  {{KEY_Z, 0}, 0, "B", "b"},
  {{KEY_BACKSPACE, KEY_RIGHT_SHIFT}, 4, "Select", "select"},
  {{KEY_RETURN, 0}, 6, "Start", "start"},
  {{KEY_RIGHT, 0}, 14, "Right", "right"},
  {{KEY_LEFT, 0}, 13, "Left", "left"},
  {{KEY_UP, 0}, 11, "Up", "up"},
  {{KEY_DOWN, 0}, 12, "Down", "down"},
  {{KEY_S, 0}, 10, "R", "r"},
  {{KEY_A, 0}, 9, "L", "l"},
  {{KEY_W, 0}, 3, "X", "x"},
  {{KEY_Q, 0}, 2, "Y", "y"},
  {{KEY_C, 0}, 2, "C", "c"},
  {{KEY_E, 0}, RG_PAD_LEFT_TRIGGER, "L2", "l2"},
  {{KEY_R, 0}, RG_PAD_RIGHT_TRIGGER, "R2", "r2"},
};

/* The rows of keys there are. A game for one player reads row ONE_PLAYER, whose keys start as
 * button_kinds has them. A game for two or more has two keyboard players and reads rows 1 and 2,
 * whose keys start as the game was built with (rg_window_use_keyboard). Every row is kept, read
 * and written back whatever the game, since one settings file serves them all. */
#define ONE_PLAYER 0
#define KEY_ROWS 3

/* A hotkey: the key it starts on, its names, and what it does. The keys are ones the console has
 * no use for, so no button is ever mapped to one: tab is held to fast forward as an emulator does,
 * and the others are near enough to the letters they stand for. Fast forward is the one that is
 * held, and is told when it comes up as well as down; every other acts as it goes down. */
typedef struct {
  int key;
  const char *name;
  const char *setting;
  void (*pressed)(void);
  void (*held)(int down);
} hotkey_kind;

static const hotkey_kind hotkey_kinds[RG_HOTKEY_COUNT] = {
  [RG_HOTKEY_PAUSE] = {KEY_P, "Pause", "pause", rg_window_toggle_pause, NULL},
  [RG_HOTKEY_STEP] = {KEY_N, "Step one frame", "step", rg_window_step, NULL},
  [RG_HOTKEY_FRAME_RATE] = {KEY_F3, "Show frame rate", "frame_rate", rg_window_toggle_frame_rate, NULL},
  [RG_HOTKEY_FULLSCREEN] = {KEY_F11, "Fullscreen", "fullscreen", rg_window_toggle_fullscreen, NULL},
  [RG_HOTKEY_MUTE] = {KEY_M, "Mute", "mute", rg_window_toggle_mute, NULL},
  [RG_HOTKEY_MENU] = {KEY_F1, "Show menu", "menu", NULL, NULL}, /* the window opens its menu itself (rg_window_menu.h) */
  [RG_HOTKEY_FAST_FORWARD] = {KEY_TAB, "Fast forward", "fast_forward", NULL, rg_window_fast_forward},
};

/* A gamepad button: what a player sees, and its name in the settings file. */
static const struct {
  const char *name;
  const char *setting;
} pad_kinds[RG_WINDOW_PAD_BUTTONS] = {
  {"south", "south"},
  {"east", "east"},
  {"west", "west"},
  {"north", "north"},
  {"back", "back"},
  {"guide", "guide"},
  {"start", "start"},
  {"left stick", "left_stick"},
  {"right stick", "right_stick"},
  {"left shoulder", "left_shoulder"},
  {"right shoulder", "right_shoulder"},
  {"d-pad up", "dpad_up"},
  {"d-pad down", "dpad_down"},
  {"d-pad left", "dpad_left"},
  {"d-pad right", "dpad_right"},
  {"left trigger", "left_trigger"},
  {"right trigger", "right_trigger"},
};

static const char *const panel_names[RG_PANEL_COUNT] = {"variables"};

/* What is remembered, and so what is written to the settings file. Every field is an int, which is
 * what lets +owned+ below mark each one in the same place; the assert stops a field of any other
 * kind being added without that being looked at. */
#define SETTINGS_FLAGS 7
typedef struct {
  int scale, fullscreen, volume, muted, show_frame_rate, show_frame_time, fast_speed;
  int keys[KEY_ROWS][RG_WINDOW_BUTTONS][RG_WINDOW_KEYS_A_BUTTON];
  int pad[RG_WINDOW_BUTTONS + 1][RG_WINDOW_PADS_A_BUTTON]; /* the last row is OTHER_Y_ROW */
  int hotkeys[RG_HOTKEY_COUNT];
  int gamepads[RG_WINDOW_GAMEPADS]; /* the player chosen for each gamepad, by its seat; 0 for none */
} settings;
/* The gamepad buttons of the Y line this console does not read, kept to be written back. */
#define OTHER_Y_ROW RG_WINDOW_BUTTONS
_Static_assert(sizeof(settings) == sizeof(int) * (SETTINGS_FLAGS + KEY_ROWS * BUTTON_KEY_SLOTS + (RG_WINDOW_BUTTONS + 1) * RG_WINDOW_PADS_A_BUTTON + RG_HOTKEY_COUNT + RG_WINDOW_GAMEPADS),
               "every setting is an int, so owner_flag finds its flag in the same place");

static settings now;

/* Which settings the file being written to holds for itself: a 1 in the place of each that a
 * line of it named, that settling a clash as it was read changed, or that was changed since. A
 * setting changed and then changed back to what the shared file sets stays this file's own. A
 * game's own file keeps only these (see rg_window_mark_settings_inherited); the rest go on coming
 * from the file every game shares. */
static settings owned;

/* The value of the file's hotkey.record line. A window that records keeps that key in this file;
 * this one records nothing, so the line is kept as it was read and written back to the same file. */
static char record_hotkey_value[256];

/* What is not: it is how the window is at this moment. */
static int paused, step_owed, fast_held, changes;
static int panels[RG_PANEL_COUNT];
static int unwritten;
static uint64_t quiet_since_ns; /* when the wait for quiet began; 0 until the window next asks */
static char problems_read[1024];
static int problems_unseen;

static const char *(*name_of_key)(int);
static int (*key_with_name)(const char *);

/* --- names --- */

void rg_window_use_key_names(const char *(*name_of)(int), int (*named)(const char *)) {
  name_of_key = name_of;
  key_with_name = named;
}

const char *rg_window_key_name(int key) {
  /* A few buffers taken in turn, so a sentence that names two keys can ask for both. */
  static char names[4][64];
  static int next;
  char *name = names[next++ % 4];
  if (key == RG_NO_KEY) return "none";
  const char *given = name_of_key ? name_of_key(key) : NULL;
  if (given && given[0]) {
    snprintf(name, sizeof names[0], "%s", given);
  } else {
    snprintf(name, sizeof names[0], "key %d", key);
  }
  return name;
}

/* The key a name is, or RG_NO_KEY for one that is not a key's. "key 4" is always understood, as
 * the name of a key nothing else names. */
static int key_named(const char *name) {
  int number;
  char more;
  if (sscanf(name, "key %d%c", &number, &more) == 1 && number > 0) return number;
  return key_with_name ? key_with_name(name) : RG_NO_KEY;
}

static int is_button(int button) { return button >= 0 && button < RG_WINDOW_BUTTONS; }

/* The console's buttons, a bit each: the Advance's ten until told. */
static uint32_t console_buttons = (1u << 10) - 1;

void rg_window_use_console_buttons(uint32_t buttons) { console_buttons = buttons; }

static int y_pad_start = 2, y_on_its_own_line = 0;

void rg_window_use_y_pad(int pad_button, int own_line) {
  y_pad_start = pad_button;
  y_on_its_own_line = own_line;
}

/* Y's line in the settings file: the one this console reads, or with +other+ the one it does not. */
static const char *y_setting(int other) { return (y_on_its_own_line != other) ? "genesis_y" : "y"; }
int rg_window_console_has(int button) { return is_button(button) && ((console_buttons >> (uint32_t)button) & 1u); }
static int is_hotkey(int hotkey) { return hotkey >= 0 && hotkey < RG_HOTKEY_COUNT; }
static int is_pad_button(int pad_button) { return pad_button >= 0 && pad_button < RG_WINDOW_PAD_BUTTONS; }

const char *rg_window_button_name(int button) { return is_button(button) ? button_kinds[button].name : "?"; }
const char *rg_window_hotkey_name(int hotkey) { return is_hotkey(hotkey) ? hotkey_kinds[hotkey].name : "?"; }
const char *rg_window_pad_button_name(int pad_button) { return is_pad_button(pad_button) ? pad_kinds[pad_button].name : "?"; }
const char *rg_window_button_setting(int button) { return is_button(button) ? button_kinds[button].setting : "?"; }
const char *rg_window_hotkey_setting(int hotkey) { return is_hotkey(hotkey) ? hotkey_kinds[hotkey].setting : "?"; }

const char *rg_window_panel_name(int panel) { return panel >= 0 && panel < RG_PANEL_COUNT ? panel_names[panel] : "?"; }
int rg_window_panel_named(const char *name) {
  for (int i = 0; i < RG_PANEL_COUNT; i++)
    if (strcmp(name, panel_names[i]) == 0) return i;
  return -1;
}

/* --- remembering --- */

/* The flag in +owned+ for a setting of +in+: the same place in the other struct. */
static int *owner_flag(const settings *in, const int *setting) {
  size_t at = (size_t)((const char *)setting - (const char *)in);
  return (int *)(void *)((char *)&owned + at);
}

/* Something that is remembered changed: it is due to be written once things are quiet. */
static void remember_change(void) {
  unwritten = 1;
  quiet_since_ns = 0;
}

static void set_int(int *setting, int value) {
  if (*setting == value) return;
  *setting = value;
  *owner_flag(&now, setting) = 1;
  remember_change();
}

/* A setting of +in+ given +value+ by the file being read, or by settling a clash in it: it is now
 * that file's own. */
static void set_as_own(settings *in, int *setting, int value) {
  *setting = value;
  *owner_flag(in, setting) = 1;
}

/* The build's keys for two keyboard players: how many, then a player, a button and a key each.
 * NULL, or a count of 0, for a game for one player. */
static const int32_t *keyboard;

void rg_window_use_keyboard(const int32_t *table) { keyboard = table; }

static int two_players(void) { return keyboard && keyboard[0] > 0; }

/* How many players the game seats. */
static int players = 1;

void rg_window_use_players(int seated) { players = seated > 1 ? seated : 1; }

static int is_seat(int seat) { return seat >= 1 && seat <= RG_WINDOW_GAMEPADS; }
static int first_row(void) { return two_players() ? 1 : ONE_PLAYER; }
static int rows_read(void) { return two_players() ? 2 : 1; }

/* The key +slot+ of +button+ starts on in row +row+. */
static int start_key(int row, int button, int slot) {
  if (row == ONE_PLAYER) return button_kinds[button].keys[slot] ? button_kinds[button].keys[slot] : RG_NO_KEY;
  int found = 0;
  for (int i = 0; keyboard && i < keyboard[0]; i++) {
    if (keyboard[1 + 3 * i] != row || keyboard[2 + 3 * i] != button) continue;
    if (found++ == slot) return keyboard[3 + 3 * i];
  }
  return RG_NO_KEY;
}

/* Whether any key of +button+ in row +row+ is the file's own: its keys are written together, a
 * line each. */
static int button_keys_owned(int row, int button) {
  for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
    if (owned.keys[row][button][s]) return 1;
  return 0;
}

static int button_pads_owned(int button) {
  for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++)
    if (owned.pad[button][s]) return 1;
  return 0;
}

static int clamped(int value, int least, int most) { return value < least ? least : value > most ? most : value; }

int rg_window_settings_due(uint64_t now_ns) {
  if (!unwritten) return 0;
  if (quiet_since_ns == 0) {
    quiet_since_ns = now_ns ? now_ns : 1;
    return 0;
  }
  return now_ns - quiet_since_ns >= RG_SETTINGS_QUIET_NS;
}
int rg_window_settings_unwritten(void) { return unwritten; }
void rg_window_mark_settings_written(void) { unwritten = 0; }
void rg_window_mark_settings_write_failed(void) { quiet_since_ns = 0; }
void rg_window_mark_settings_inherited(void) {
  memset(&owned, 0, sizeof owned);
  record_hotkey_value[0] = '\0';
}

void rg_window_set_problems(const char *text) {
  snprintf(problems_read, sizeof problems_read, "%s", text);
  problems_unseen = problems_read[0] != '\0';
}
const char *rg_window_problems(void) { return problems_read; }
int rg_window_problems_unseen(void) { return problems_unseen; }
void rg_window_mark_problems_seen(void) { problems_unseen = 0; }

static char told[1024];
static char told_title[64];
void rg_window_tell(const char *title, const char *words) {
  snprintf(told_title, sizeof told_title, "%s", title);
  snprintf(told, sizeof told, "%s", words);
}
const char *rg_window_told(void) { return told; }
const char *rg_window_told_title(void) { return told_title; }
void rg_window_clear_told(void) { told[0] = '\0'; }

/* --- pause, step, fast forward --- */

void rg_window_pause(void) { paused = 1; }
void rg_window_resume(void) {
  paused = 0;
  step_owed = 0;
}
void rg_window_toggle_pause(void) {
  if (paused) rg_window_resume();
  else rg_window_pause();
}
int rg_window_paused(void) { return paused; }

void rg_window_step(void) {
  if (paused) step_owed = 1;
}
int rg_window_consume_step(void) {
  if (!paused || !step_owed) return 0;
  step_owed = 0;
  return 1;
}

void rg_window_fast_forward(int held) { fast_held = held != 0; }
int rg_window_fast_forwarding(void) { return fast_held && !paused; }
void rg_window_set_fast_speed(int times) { set_int(&now.fast_speed, clamped(times, RG_FAST_SPEED_LEAST, RG_FAST_SPEED_MOST)); }
int rg_window_fast_speed(void) { return now.fast_speed; }

/* --- the window --- */

void rg_window_set_scale(int scale) {
  scale = clamped(scale, RG_WINDOW_SCALE_LEAST, RG_WINDOW_SCALE_MOST);
  if (scale == now.scale) return;
  set_int(&now.scale, scale);
  changes |= RG_CHANGE_SCALE;
}
int rg_window_scale(void) { return now.scale; }

void rg_window_size_changed(int width, int height, int picture_width, int picture_height) {
  if (now.fullscreen || picture_width <= 0 || picture_height <= 0) return;
  int across = width / picture_width, down = height / picture_height;
  set_int(&now.scale, clamped(across < down ? across : down, RG_WINDOW_SCALE_LEAST, RG_WINDOW_SCALE_MOST));
}

void rg_window_set_fullscreen(int on) {
  on = on != 0;
  if (on == now.fullscreen) return;
  set_int(&now.fullscreen, on);
  changes |= RG_CHANGE_FULLSCREEN;
}
void rg_window_toggle_fullscreen(void) { rg_window_set_fullscreen(!now.fullscreen); }
int rg_window_fullscreen(void) { return now.fullscreen; }
void rg_window_fullscreen_happened(int on) { set_int(&now.fullscreen, on != 0); }

int rg_window_consume_changes(void) {
  int taken = changes;
  changes = 0;
  return taken;
}

/* --- sound --- */

void rg_window_set_volume(int percent) { set_int(&now.volume, clamped(percent, 0, 100)); }
int rg_window_volume(void) { return now.volume; }
void rg_window_set_mute(int on) { set_int(&now.muted, on != 0); }
void rg_window_toggle_mute(void) { rg_window_set_mute(!now.muted); }
int rg_window_muted(void) { return now.muted; }

uint32_t rg_window_gain(void) {
  if (now.muted) return 0;
  return (uint32_t)now.volume * (uint32_t)now.volume * 65536u / 10000u;
}

void rg_window_apply_volume(int16_t *samples, size_t count) {
  uint32_t gain = rg_window_gain();
  if (gain >= 65536u) return;
  for (size_t i = 0; i < count; i++) samples[i] = (int16_t)(((int64_t)samples[i] * (int64_t)gain) / 65536);
}

/* --- what is shown --- */

void rg_window_set_show_frame_rate(int on) { set_int(&now.show_frame_rate, on != 0); }
void rg_window_toggle_frame_rate(void) { rg_window_set_show_frame_rate(!now.show_frame_rate); }
int rg_window_shows_frame_rate(void) { return now.show_frame_rate; }
void rg_window_set_show_frame_time(int on) { set_int(&now.show_frame_time, on != 0); }
void rg_window_toggle_frame_time(void) { rg_window_set_show_frame_time(!now.show_frame_time); }
int rg_window_shows_frame_time(void) { return now.show_frame_time; }

/* The meter counts the frames played and the game's work in them over half a second at a time,
 * whether or not anything is shown, so what is read is always the last half second's. The first
 * frame only starts the clock: a half second holds the frames that ended in it. */
#define METER_NS 500000000ull
static uint64_t meter_began_ns;
static uint64_t meter_frames;
static uint64_t meter_work_ns;
static double meter_rate;
static double meter_work_ms;
static int meter_measured;

/* Ends the half second when it is up, keeping what it held. */
static void roll_meter(uint64_t now_ns) {
  if (meter_began_ns == 0 || now_ns < meter_began_ns) return;
  uint64_t elapsed = now_ns - meter_began_ns;
  if (elapsed < METER_NS) return;
  meter_rate = (double)meter_frames * 1e9 / (double)elapsed;
  /* A paused game plays no frames, and the last reading stays for a developer who paused to read it. */
  if (meter_frames) meter_work_ms = (double)meter_work_ns / (double)meter_frames / 1e6;
  meter_measured = 1;
  meter_began_ns = now_ns;
  meter_frames = 0;
  meter_work_ns = 0;
}

void rg_window_frame_played(uint64_t now_ns, uint64_t work_ns) {
  if (meter_began_ns == 0) {
    meter_began_ns = now_ns;
    return;
  }
  meter_frames++;
  meter_work_ns += work_ns;
  roll_meter(now_ns);
}

/* Until the first half second is up, what there is so far: a window is not to say 0 fps for its
 * first moments. */
double rg_window_frames_a_second(uint64_t now_ns) {
  roll_meter(now_ns);
  if (!meter_measured && meter_frames && now_ns > meter_began_ns) return (double)meter_frames * 1e9 / (double)(now_ns - meter_began_ns);
  return meter_rate;
}

double rg_window_frame_work_ms(uint64_t now_ns) {
  roll_meter(now_ns);
  if (!meter_measured && meter_frames) return (double)meter_work_ns / (double)meter_frames / 1e6;
  return meter_work_ms;
}

void rg_window_show_panel(int panel, int shown) {
  if (panel >= 0 && panel < RG_PANEL_COUNT) panels[panel] = shown != 0;
}
int rg_window_panel_shown(int panel) { return panel >= 0 && panel < RG_PANEL_COUNT && panels[panel]; }

/* --- keys and gamepad buttons --- */

/* The console button +key+ is in the rows the game reads, and in +row+ whose; -1 for none. */
static int key_owner(int key, int *row) {
  if (key == RG_NO_KEY) return -1;
  for (int r = first_row(); r < first_row() + rows_read(); r++)
    for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
      for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
        if (rg_window_console_has(b) && now.keys[r][b][s] == key) {
          *row = r;
          return b;
        }
  return -1;
}

int rg_window_key_button(int key) {
  int row;
  return key_owner(key, &row);
}

int rg_window_key_player(int key) {
  int row;
  return key_owner(key, &row) < 0 ? -1 : row;
}

int rg_window_key_hotkey(int key) {
  if (key == RG_NO_KEY) return -1;
  for (int h = 0; h < RG_HOTKEY_COUNT; h++)
    if (now.hotkeys[h] == key) return h;
  return -1;
}

int rg_window_player_button_key(int player, int button, int slot) {
  if (player < ONE_PLAYER || player >= KEY_ROWS || !is_button(button) || slot < 0 || slot >= RG_WINDOW_KEYS_A_BUTTON) return RG_NO_KEY;
  return now.keys[player][button][slot];
}
int rg_window_button_key(int button, int slot) { return rg_window_player_button_key(first_row(), button, slot); }
int rg_window_hotkey_key(int hotkey) { return is_hotkey(hotkey) ? now.hotkeys[hotkey] : RG_NO_KEY; }
int rg_window_pad_button(int button, int slot) {
  return is_button(button) && slot >= 0 && slot < RG_WINDOW_PADS_A_BUTTON ? now.pad[button][slot] : RG_NO_PAD;
}

/* Adds +words+ to the text in +text+, as far as +room+ goes. */
static void add_words(char *text, size_t room, const char *between, const char *words) {
  size_t used = strlen(text);
  if (used + 1 < room) snprintf(text + used, room - used, "%s%s", between, words);
}

void rg_window_button_text(int button, char *text, size_t room) { rg_window_player_button_text(first_row(), button, text, room); }

void rg_window_player_button_text(int player, int button, char *text, size_t room) {
  if (!room) return;
  text[0] = '\0';
  const char *between = "";
  for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++) {
    int key = rg_window_player_button_key(player, button, s);
    if (key == RG_NO_KEY) continue;
    add_words(text, room, between, rg_window_key_name(key));
    between = ", ";
  }
  if (!between[0]) add_words(text, room, "", "none");
  between = " / ";
  for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++) {
    int pad = rg_window_pad_button(button, s);
    if (pad == RG_NO_PAD) continue;
    add_words(text, room, between, rg_window_pad_button_name(pad));
    between = ", ";
  }
}

/* --- the game's own keys and gamepad buttons --- */

/* The list the game was built with: how many, then a button, 0 for a key or 1 for a gamepad
 * button, and its number, for each. NULL for none. */
static const int32_t *game_controls;
#define GAME_KEY 0

void rg_window_use_game_controls(const int32_t *controls) { game_controls = controls; }

static int game_control_count(void) { return game_controls ? game_controls[0] : 0; }
static int game_control_button(int i) { return game_controls[1 + 3 * i]; }
static int game_control_is_key(int i) { return game_controls[2 + 3 * i] == GAME_KEY; }
static int game_control_code(int i) { return game_controls[3 + 3 * i]; }

/* Whether the game added +code+ (a key, or a gamepad button) to +button+. */
static int game_added(int button, int is_key, int code) {
  for (int i = 0; i < game_control_count(); i++)
    if (game_control_button(i) == button && game_control_is_key(i) == is_key && game_control_code(i) == code) return 1;
  return 0;
}

static int key_taken(const settings *in, int key) {
  for (int r = first_row(); r < first_row() + rows_read(); r++)
    for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
      for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
        if (rg_window_console_has(b) && in->keys[r][b][s] == key) return 1;
  for (int h = 0; h < RG_HOTKEY_COUNT; h++)
    if (in->hotkeys[h] == key) return 1;
  return 0;
}

static int pad_taken(const settings *in, int pad) {
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
    for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++)
      if (rg_window_console_has(b) && in->pad[b][s] == pad) return 1;
  return 0;
}

/* The game's keys and gamepad buttons taken out of +in+, wherever they are on the button the game
 * gave them to (a second gamepad button only: the first is the player's choice). */
static void remove_game_controls(settings *in) {
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
    int *keys = in->keys[first_row()][b];
    for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
      if (keys[s] != RG_NO_KEY && game_added(b, 1, keys[s])) keys[s] = RG_NO_KEY;
    for (int s = 1; s < RG_WINDOW_PADS_A_BUTTON; s++)
      if (in->pad[b][s] != RG_NO_PAD && game_added(b, 0, in->pad[b][s])) in->pad[b][s] = RG_NO_PAD;
  }
}

/* The game's keys (+keys+) and gamepad buttons (+pads+) put in +in+, each in its button's first
 * free place, wherever nothing else has it: a player who gave the key to something else keeps
 * that. Nothing is marked as changed, since it is how things start. */
static void add_game_controls(settings *in, int keys, int pads) {
  for (int i = 0; i < game_control_count(); i++) {
    int button = game_control_button(i), code = game_control_code(i);
    if (!rg_window_console_has(button)) continue;
    if (game_control_is_key(i)) {
      if (!keys || key_taken(in, code)) continue;
      int *taken = in->keys[first_row()][button]; /* player 1's, in a game for two */
      for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
        if (taken[s] == RG_NO_KEY) {
          taken[s] = code;
          break;
        }
    } else {
      if (!pads || !is_pad_button(code) || pad_taken(in, code)) continue;
      for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++)
        if (in->pad[button][s] == RG_NO_PAD) {
          in->pad[button][s] = code;
          break;
        }
    }
  }
}

/* --- save states --- */

static char state_slot_text[RG_WINDOW_STATE_SLOTS][32];
static int state_asked;
static rg_state_request state_request;

void rg_window_set_state_slot_text(int slot, const char *text) {
  if (slot < 0 || slot >= RG_WINDOW_STATE_SLOTS) return;
  snprintf(state_slot_text[slot], sizeof state_slot_text[slot], "%s", text);
}

const char *rg_window_state_slot_text(int slot) {
  if (slot < 0 || slot >= RG_WINDOW_STATE_SLOTS || !state_slot_text[slot][0]) return "Empty";
  return state_slot_text[slot];
}

void rg_window_ask_state(int saving, int slot) {
  state_asked = 1;
  state_request.saving = saving;
  state_request.slot = slot;
}

int rg_window_state_request_pending(void) { return state_asked; }

int rg_window_take_state_request(rg_state_request *request) {
  if (!state_asked) return 0;
  state_asked = 0;
  *request = state_request;
  return 1;
}

static char notice[192];

const char *rg_window_notice(void) { return notice; }
void rg_window_clear_notice(void) { notice[0] = '\0'; }
void rg_window_set_notice(const char *text) { snprintf(notice, sizeof notice, "%s", text); }

static const char *say(const char *format, ...) __attribute__((format(printf, 1, 2)));
static const char *say(const char *format, ...) {
  va_list args;
  va_start(args, format);
  vsnprintf(notice, sizeof notice, format, args);
  va_end(args);
  return notice;
}

/* Why +key+ cannot be a button's or a hotkey's, when another has it: a sentence, or NULL when it
 * is free. +button+ and +hotkey+ are the one asking, -1 for neither. */
static const char *refusal(int key, int player, int button, int hotkey) {
  int row = ONE_PLAYER;
  int owner = key_owner(key, &row);
  if (owner >= 0 && (owner != button || row != player)) {
    if (row == ONE_PLAYER || row == player)
      return say("%s is already the %s button. Clear it there first, then it can be used here.", rg_window_key_name(key),
                 button_kinds[owner].name);
    return say("%s is already player %d's %s button. Change it there first, then it can be used here.", rg_window_key_name(key), row,
               button_kinds[owner].name);
  }
  int taken = rg_window_key_hotkey(key);
  if (taken >= 0 && taken != hotkey)
    return say("%s is the hotkey for \"%s\". Change that hotkey first, then this key can be used here.", rg_window_key_name(key),
               hotkey_kinds[taken].name);
  return NULL;
}

const char *rg_window_bind_player_key(int player, int button, int slot, int key) {
  if (player < ONE_PLAYER || player >= KEY_ROWS || !is_button(button) || slot < 0 || slot >= RG_WINDOW_KEYS_A_BUTTON)
    return say("There is no such button.");
  int *keys = now.keys[player][button];
  if (key != RG_NO_KEY) {
    if (key == RG_KEY_ESCAPE) return say("Escape gives up choosing a key, so it cannot be one.");
    const char *why = refusal(key, player, button, -1);
    if (why) return why;
    /* Already this button's other key: it moves here, rather than being the button's twice. */
    for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++)
      if (s != slot && keys[s] == key) set_int(&keys[s], RG_NO_KEY);
  }
  set_int(&keys[slot], key);
  rg_window_clear_notice();
  return NULL;
}

const char *rg_window_bind_key(int button, int slot, int key) { return rg_window_bind_player_key(first_row(), button, slot, key); }

const char *rg_window_bind_hotkey(int hotkey, int key) {
  if (!is_hotkey(hotkey)) return say("There is no such hotkey.");
  if (key != RG_NO_KEY) {
    if (key == RG_KEY_ESCAPE) return say("Escape gives up choosing a key, so it cannot be one.");
    const char *why = refusal(key, -1, -1, hotkey);
    if (why) return why;
  }
  set_int(&now.hotkeys[hotkey], key);
  rg_window_clear_notice();
  return NULL;
}

const char *rg_window_bind_pad(int button, int pad_button) {
  if (!is_button(button)) return say("There is no such button.");
  if (!is_pad_button(pad_button)) return say("The window cannot use that gamepad button.");
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
    if (!rg_window_console_has(b)) continue;
    if (b != button && now.pad[b][0] == pad_button) set_int(&now.pad[b][0], now.pad[button][0]);
    for (int s = 1; s < RG_WINDOW_PADS_A_BUTTON; s++)
      if (now.pad[b][s] == pad_button) set_int(&now.pad[b][s], RG_NO_PAD);
  }
  set_int(&now.pad[button][0], pad_button);
  rg_window_clear_notice();
  return NULL;
}

int rg_window_player_of_gamepad(int seat) {
  if (seat < 1) return 0;
  int chosen = is_seat(seat) ? now.gamepads[seat - 1] : 0;
  /* A choice of a player the game does not seat is no choice here: the gamepad plays its seat's. */
  int player = chosen && chosen <= players ? chosen : seat;
  return player <= players ? player : 0;
}

void rg_window_cycle_gamepad(int seat) {
  if (is_seat(seat)) set_int(&now.gamepads[seat - 1], rg_window_player_of_gamepad(seat) % players + 1);
}

/* Every button's gamepad buttons as VBlank's layout and the game's have them. */
static void fill_starting_pads(settings *in) {
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
    in->pad[b][0] = b == WINDOW_Y ? y_pad_start : button_kinds[b].pad;
    for (int s = 1; s < RG_WINDOW_PADS_A_BUTTON; s++) in->pad[b][s] = RG_NO_PAD;
  }
  add_game_controls(in, 0, 1);
}

void rg_window_reset_pad(void) {
  settings fresh = now;
  fill_starting_pads(&fresh);
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
    for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++) set_int(&now.pad[b][s], fresh.pad[b][s]);
}

/* Every key a button or a hotkey has, in the order a clash is settled in: the later one of two
 * that share a key is the one that loses it. Each slot is told as an index into this walk, the
 * rows the game reads first and then the hotkeys. */
#define MOST_KEY_SLOTS (KEY_ROWS * BUTTON_KEY_SLOTS + RG_HOTKEY_COUNT)
static int button_slots(void) { return rows_read() * BUTTON_KEY_SLOTS; }
static int key_slot_count(void) { return button_slots() + RG_HOTKEY_COUNT; }
static int slot_row(int index) { return first_row() + index / BUTTON_KEY_SLOTS; }
static int slot_button(int index) { return index % BUTTON_KEY_SLOTS / RG_WINDOW_KEYS_A_BUTTON; }

static int *key_slot(settings *in, int index) {
  if (index >= button_slots()) return &in->hotkeys[index - button_slots()];
  return &in->keys[slot_row(index)][slot_button(index)][index % RG_WINDOW_KEYS_A_BUTTON];
}

/* Whether the window reads the key in slot +index+: a hotkey's, or a button's of the console. */
static int slot_read(int index) { return index >= button_slots() || rg_window_console_has(slot_button(index)); }

/* Whose slot +index+ is, as a problem names it: whose button too, where there are two players. */
static void slot_owner_name(int index, char *name, size_t room) {
  if (index >= button_slots()) snprintf(name, room, "%s", hotkey_kinds[index - button_slots()].name);
  else if (slot_row(index) == ONE_PLAYER) snprintf(name, room, "%s", button_kinds[slot_button(index)].name);
  else snprintf(name, room, "player %d's %s", slot_row(index), button_kinds[slot_button(index)].name);
}

/* Whether slot +index+ is a two players' key still as it starts, that no file or player set. */
static int unchosen(settings *in, int index) {
  if (!two_players() || index >= button_slots()) return 0;
  int *key = key_slot(in, index);
  return !*owner_flag(in, key) && *key == start_key(slot_row(index), slot_button(index), index % RG_WINDOW_KEYS_A_BUTTON);
}

/* Where two players have keys of their own, a starting key nobody chose gives way to the same key
 * chosen for anything else: a hotkey given W while a game had one player takes it from player 2's
 * Up, and nothing is said. */
static void yield_unchosen_keys(settings *in) {
  int gives_way[MOST_KEY_SLOTS];
  int count = key_slot_count();
  for (int i = 0; i < count; i++) {
    gives_way[i] = 0;
    if (!slot_read(i) || !unchosen(in, i)) continue;
    for (int other = 0; other < count; other++)
      if (slot_read(other) && !unchosen(in, other) && *key_slot(in, other) == *key_slot(in, i)) gives_way[i] = 1;
  }
  for (int i = 0; i < count; i++)
    if (gives_way[i]) *key_slot(in, i) = RG_NO_KEY;
}

/* Appends a sentence and a newline to +out+, which holds +room+ bytes; a sentence that does not
 * fit is left out. */
static void append(char *out, size_t room, const char *format, ...) __attribute__((format(printf, 3, 4)));
static void append(char *out, size_t room, const char *format, ...) {
  size_t used = strlen(out);
  if (used + 1 >= room) return;
  va_list args;
  va_start(args, format);
  int wrote = vsnprintf(out + used, room - used, format, args);
  va_end(args);
  if (wrote < 0 || (size_t)wrote + 2 > room - used) {
    out[used] = '\0';
    return;
  }
  out[used + (size_t)wrote] = '\n';
  out[used + (size_t)wrote + 1] = '\0';
}

/* No key is two things: where two have one, the later loses it and it is said. A button's key
 * that a hotkey would have taken is the button's, since a console button is what a player came
 * for. Only the console's buttons are looked at. Gives how many keys were taken off. */
static int clear_clashing_keys(settings *in, char *problems, size_t room) {
  int found = 0;
  for (int later = 1; later < key_slot_count(); later++) {
    int *key = key_slot(in, later);
    if (*key == RG_NO_KEY || !slot_read(later)) continue;
    for (int earlier = 0; earlier < later; earlier++) {
      if (!slot_read(earlier) || *key_slot(in, earlier) != *key) continue;
      /* Two keys of the same button are the same thing set twice, and are not a clash. */
      if (later < button_slots() && earlier / RG_WINDOW_KEYS_A_BUTTON == later / RG_WINDOW_KEYS_A_BUTTON) {
        set_as_own(in, key, RG_NO_KEY);
        break;
      }
      char first[48], second[48];
      slot_owner_name(earlier, first, sizeof first);
      slot_owner_name(later, second, sizeof second);
      append(problems, room, "%s is used for both %s and %s. It stays with %s and is taken off %s.", rg_window_key_name(*key), first,
             second, first, second);
      set_as_own(in, key, RG_NO_KEY);
      found++;
      break;
    }
  }
  return found;
}

void rg_window_reset_keys(void) {
  settings fresh = now;
  for (int r = first_row(); r < first_row() + rows_read(); r++)
    for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
      for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++) fresh.keys[r][b][s] = start_key(r, b, s);
  add_game_controls(&fresh, 1, 0);
  char said[256] = "";
  clear_clashing_keys(&fresh, said, sizeof said);
  for (int i = 0; i < key_slot_count(); i++) set_int(key_slot(&now, i), *key_slot(&fresh, i));
  if (two_players())
    for (int i = 0; i < RG_WINDOW_GAMEPADS; i++) set_int(&now.gamepads[i], 0); /* each its own seat's player again */
  if (said[0]) say("Keys are back as they were. %s", said);
  else rg_window_clear_notice();
}

void rg_window_reset_hotkeys(void) {
  for (int h = 0; h < RG_HOTKEY_COUNT; h++) {
    /* The defaults are no console button's, but a button can have been given one since. */
    int key = hotkey_kinds[h].key;
    set_int(&now.hotkeys[h], rg_window_key_button(key) >= 0 ? RG_NO_KEY : key);
  }
  rg_window_clear_notice();
}

void rg_window_use_defaults(void) {
  memset(&now, 0, sizeof now);
  now.scale = RG_WINDOW_SCALE_START;
  now.volume = 100;
  now.show_frame_rate = 1;
  now.fast_speed = 4;
  for (int r = 0; r < KEY_ROWS; r++)
    for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
      for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++) now.keys[r][b][s] = start_key(r, b, s);
  for (int h = 0; h < RG_HOTKEY_COUNT; h++) now.hotkeys[h] = hotkey_kinds[h].key;
  add_game_controls(&now, 1, 0);
  fill_starting_pads(&now);
  for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++) now.pad[OTHER_Y_ROW][s] = RG_NO_PAD;
  memset(&owned, 0, sizeof owned);
  record_hotkey_value[0] = '\0';
  paused = step_owed = fast_held = changes = 0;
  memset(panels, 0, sizeof panels);
  unwritten = 0;
  quiet_since_ns = 0;
  problems_read[0] = '\0';
  problems_unseen = 0;
  notice[0] = '\0';
  meter_began_ns = 0;
  meter_frames = 0;
  meter_work_ns = 0;
  meter_rate = 0.0;
  meter_work_ms = 0.0;
  meter_measured = 0;
}

/* --- choosing a key by pressing it --- */

static enum { WAITING_FOR_NOTHING, WAITING_FOR_BUTTON_KEY, WAITING_FOR_HOTKEY, WAITING_FOR_PAD, WAITING_FOR_KEY_OR_PAD } waiting;
static int waiting_button, waiting_slot, waiting_hotkey, waiting_player;

/* A wait for a button, slot or hotkey that is not there is no wait at all. */
void rg_window_capture_key_for_button(int button, int slot) {
  rg_window_clear_notice();
  waiting = is_button(button) && slot >= 0 && slot < RG_WINDOW_KEYS_A_BUTTON ? WAITING_FOR_BUTTON_KEY : WAITING_FOR_NOTHING;
  waiting_button = button;
  waiting_slot = slot;
  waiting_player = first_row();
}
void rg_window_capture_key_for_hotkey(int hotkey) {
  rg_window_clear_notice();
  waiting = is_hotkey(hotkey) ? WAITING_FOR_HOTKEY : WAITING_FOR_NOTHING;
  waiting_hotkey = hotkey;
}
void rg_window_capture_pad_for_button(int button) {
  rg_window_clear_notice();
  waiting = is_button(button) ? WAITING_FOR_PAD : WAITING_FOR_NOTHING;
  waiting_button = button;
}
void rg_window_capture_for_button(int button) { rg_window_capture_for_player_button(first_row(), button); }
void rg_window_capture_for_player_button(int player, int button) {
  rg_window_clear_notice();
  waiting = is_button(button) ? WAITING_FOR_KEY_OR_PAD : WAITING_FOR_NOTHING;
  waiting_button = button;
  waiting_slot = 0;
  waiting_player = player;
}
void rg_window_capture_cancel(void) { waiting = WAITING_FOR_NOTHING; }
int rg_window_capturing(void) { return waiting != WAITING_FOR_NOTHING; }

int rg_window_capture_key(int key) {
  if (waiting != WAITING_FOR_BUTTON_KEY && waiting != WAITING_FOR_HOTKEY && waiting != WAITING_FOR_KEY_OR_PAD) return 0;
  if (key == RG_KEY_ESCAPE) {
    waiting = WAITING_FOR_NOTHING;
    return 1;
  }
  const char *why = waiting == WAITING_FOR_HOTKEY ? rg_window_bind_hotkey(waiting_hotkey, key)
                                                  : rg_window_bind_player_key(waiting_player, waiting_button, waiting_slot, key);
  /* A key that was refused is said, and the window goes on waiting for another. */
  if (!why) waiting = WAITING_FOR_NOTHING;
  return 1;
}

int rg_window_capture_pad(int pad_button) {
  if (waiting != WAITING_FOR_PAD && waiting != WAITING_FOR_KEY_OR_PAD) return 0;
  if (rg_window_bind_pad(waiting_button, pad_button)) return 1; /* a button that is not a standard one: wait for another */
  waiting = WAITING_FOR_NOTHING;
  return 1;
}

const char *rg_window_capture_prompt(void) {
  static char prompt[96];
  switch (waiting) {
  case WAITING_FOR_BUTTON_KEY:
    snprintf(prompt, sizeof prompt, "Press a key for %s (Escape to give up)...", button_kinds[waiting_button].name);
    break;
  case WAITING_FOR_HOTKEY:
    snprintf(prompt, sizeof prompt, "Press a key for \"%s\" (Escape to give up)...", hotkey_kinds[waiting_hotkey].name);
    break;
  case WAITING_FOR_PAD:
    snprintf(prompt, sizeof prompt, "Press a gamepad button for %s...", button_kinds[waiting_button].name);
    break;
  case WAITING_FOR_KEY_OR_PAD:
    snprintf(prompt, sizeof prompt, "Press a key or a gamepad button for %s (Escape to give up)...", button_kinds[waiting_button].name);
    break;
  default:
    prompt[0] = '\0';
  }
  return prompt;
}

/* --- hotkeys --- */

void rg_window_hotkey_changed(int hotkey, int down) {
  if (!is_hotkey(hotkey)) return;
  const hotkey_kind *kind = &hotkey_kinds[hotkey];
  if (kind->held) kind->held(down);
  else if (down && kind->pressed) kind->pressed();
}

/* --- the game's variables --- */

#define WATCH_MOST 512
static struct {
  char name[56];
  int32_t value;
} watched[WATCH_MOST];
static int watched_count, watched_dropped;

void rg_window_watch_begin(void) {
  watched_count = 0;
  watched_dropped = 0;
}
void rg_window_watch_note(const char *name, int32_t value) {
  if (watched_count == WATCH_MOST) {
    watched_dropped++;
    return;
  }
  snprintf(watched[watched_count].name, sizeof watched[watched_count].name, "%s", name);
  watched[watched_count].value = value;
  watched_count++;
}
int rg_window_watch_count(void) { return watched_count; }
const char *rg_window_watch_name(int i) { return i >= 0 && i < watched_count ? watched[i].name : ""; }
int32_t rg_window_watch_value(int i) { return i >= 0 && i < watched_count ? watched[i].value : 0; }
int rg_window_watch_dropped(void) { return watched_dropped; }

/* --- the settings file --- */

size_t rg_window_settings_text(char *out, size_t room, rg_settings_part part) {
  size_t used = 0;
  int all = part == RG_SETTINGS_ALL;
  /* Each line is written as far as the room goes, and the length it wanted is counted all the
   * same, as snprintf does: a result of +room+ or more shows the text was cut short. */
#define LINE(...)                                                                                      \
  do {                                                                                                 \
    int wrote = snprintf(used < room ? out + used : NULL, used < room ? room - used : 0, __VA_ARGS__); \
    if (wrote > 0) used += (size_t)wrote;                                                              \
  } while (0)
  LINE("# The window's settings: one `name = value` to a line, and a line starting with # is a note.\n");
  LINE("# The window writes this file when something is changed in its menu, and reads it when it opens,\n");
  LINE("# so it can be edited by hand while the window is closed.\n");
  if (!all) {
    LINE("# This is one game's own file. It holds only what this game changes: every other setting comes\n");
    LINE("# from the file every game shares, so a change there still reaches this game.\n");
  }
  if (all || owned.scale) LINE("scale = %d\n", now.scale);
  if (all || owned.fullscreen) LINE("fullscreen = %s\n", now.fullscreen ? "on" : "off");
  if (all || owned.volume) LINE("volume = %d\n", now.volume);
  if (all || owned.muted) LINE("mute = %s\n", now.muted ? "on" : "off");
  if (all || owned.show_frame_rate) LINE("frame_rate = %s\n", now.show_frame_rate ? "on" : "off");
  if (all || owned.show_frame_time) LINE("frame_time = %s\n", now.show_frame_time ? "on" : "off");
  if (all || owned.fast_speed) LINE("fast_forward_speed = %d\n", now.fast_speed);
  LINE("\n# Keys, as SDL names them (Backspace, Right Shift, Left, X). A button has a line for each of its keys.\n");
  /* The game's own keys and gamepad buttons are left out: the game adds them again as it starts,
   * and the file every game shares must not give them to every game. */
#define KEY_LINES(row, b)                                                                                    \
  do {                                                                                                       \
    char name[16];                                                                                           \
    if ((row) == ONE_PLAYER) snprintf(name, sizeof name, "key.%s", button_kinds[b].setting);                 \
    else snprintf(name, sizeof name, "key.p%d.%s", (row), button_kinds[b].setting);                          \
    int written = 0;                                                                                         \
    for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++) {                                                      \
      int key = now.keys[row][b][s];                                                                         \
      if (key == RG_NO_KEY || ((row) == first_row() && game_added(b, 1, key))) continue;                     \
      LINE("%s = %s\n", name, rg_window_key_name(key));                                                      \
      written++;                                                                                             \
    }                                                                                                        \
    if (!written) LINE("%s = none\n", name);                                                                 \
  } while (0)
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
    if (all || button_keys_owned(ONE_PLAYER, b)) KEY_LINES(ONE_PLAYER, b);
  /* The two players' lines are written only where somebody chose them, so that a starting key that
   * changes still reaches a player who never chose one. */
  int two_said = 0;
  for (int r = 1; r < KEY_ROWS; r++)
    for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
      if (!button_keys_owned(r, b)) continue;
      if (!two_said++) LINE("\n# Two players at one keyboard (p1 and p2), and the player each gamepad plays.\n");
      KEY_LINES(r, b);
    }
#undef KEY_LINES
  for (int i = 0; i < RG_WINDOW_GAMEPADS; i++) {
    if (!owned.gamepads[i]) continue;
    if (!two_said++) LINE("\n# Two players at one keyboard (p1 and p2), and the player each gamepad plays.\n");
    LINE("gamepad.%d = %d\n", i + 1, now.gamepads[i] ? now.gamepads[i] : i + 1);
  }
  LINE("\n# Gamepad buttons: south, east, west, north, back, guide, start, left_stick, right_stick,\n");
  LINE("# left_shoulder, right_shoulder, dpad_up, dpad_down, dpad_left, dpad_right, left_trigger, right_trigger.\n");
  LINE("# A button has a line for each of its own.\n");
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
    if (!all && !button_pads_owned(b)) continue;
    for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++) {
      int pad = now.pad[b][s];
      if (pad == RG_NO_PAD || (s > 0 && game_added(b, 0, pad))) continue;
      LINE("pad.%s = %s\n", b == WINDOW_Y ? y_setting(0) : button_kinds[b].setting, pad_kinds[pad].setting);
    }
  }
  if (all || button_pads_owned(OTHER_Y_ROW))
    for (int s = 0; s < RG_WINDOW_PADS_A_BUTTON; s++) {
      int pad = now.pad[OTHER_Y_ROW][s];
      if (pad != RG_NO_PAD) LINE("pad.%s = %s\n", y_setting(1), pad_kinds[pad].setting);
    }
  LINE("\n# Keys the window keeps for itself. A console button cannot use one of them.\n");
  for (int h = 0; h < RG_HOTKEY_COUNT; h++)
    if (all || owned.hotkeys[h]) LINE("hotkey.%s = %s\n", hotkey_kinds[h].setting, rg_window_key_name(now.hotkeys[h]));
  if (record_hotkey_value[0]) LINE("hotkey.record = %s\n", record_hotkey_value);
#undef LINE
  return used;
}

/* The text with its ends trimmed of spaces, tabs and the line's end; changes the text in place. */
static char *trimmed(char *text) {
  while (*text == ' ' || *text == '\t') text++;
  size_t length = strlen(text);
  while (length && (text[length - 1] == ' ' || text[length - 1] == '\t' || text[length - 1] == '\r' || text[length - 1] == '\n')) length--;
  text[length] = '\0';
  return text;
}

static int equal_ignoring_case(const char *a, const char *b) {
  for (; *a && *b; a++, b++) {
    char one = *a >= 'A' && *a <= 'Z' ? (char)(*a - 'A' + 'a') : *a;
    char other = *b >= 'A' && *b <= 'Z' ? (char)(*b - 'A' + 'a') : *b;
    if (one != other) return 0;
  }
  return *a == *b;
}

/* on/off in the ways a person writes them; -1 for neither. */
static int truth(const char *value) {
  static const char *const yes[] = {"on", "yes", "true", "1"};
  static const char *const no[] = {"off", "no", "false", "0"};
  for (size_t i = 0; i < sizeof yes / sizeof yes[0]; i++) {
    if (equal_ignoring_case(value, yes[i])) return 1;
    if (equal_ignoring_case(value, no[i])) return 0;
  }
  return -1;
}

static int button_with_setting(const char *name) {
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++)
    if (equal_ignoring_case(button_kinds[b].setting, name)) return b;
  return -1;
}
static int hotkey_with_setting(const char *name) {
  for (int h = 0; h < RG_HOTKEY_COUNT; h++)
    if (equal_ignoring_case(hotkey_kinds[h].setting, name)) return h;
  return -1;
}
static int pad_button_with_setting(const char *name) {
  for (int p = 0; p < RG_WINDOW_PAD_BUTTONS; p++)
    if (equal_ignoring_case(pad_kinds[p].setting, name)) return p;
  return -1;
}
int rg_window_pad_button_named(const char *setting) {
  int pad = pad_button_with_setting(setting);
  return pad < 0 ? RG_NO_PAD : pad;
}

/* The number +text+ is, when it is digits alone, held to +most+; -1 when it is not. */
static int digits_alone(const char *text, int most) {
  int number = 0;
  if (!*text) return -1;
  for (const char *c = text; *c; c++) {
    if (*c < '0' || *c > '9') return -1;
    if (number <= most) number = number * 10 + (*c - '0');
  }
  return number > most ? most + 1 : number;
}

/* Puts +number+ in +into+ and gives 1 when +value+ is a whole number from +least+ to +most+;
 * gives 0 and leaves +into+ alone for anything else. */
static int whole_number(const char *value, int least, int most, int *into) {
  char *end;
  long number = strtol(value, &end, 10);
  if (end == value || *end != '\0' || number < least || number > most) return 0;
  *into = (int)number;
  return 1;
}

/* The buttons' names in the settings file, "a, b, select, ...", for a line that names none of them. */
static const char *button_setting_list(void) {
  static char list[96];
  if (list[0]) return list;
  for (int b = 0; b < RG_WINDOW_BUTTONS; b++) {
    size_t used = strlen(list);
    snprintf(list + used, sizeof list - used, "%s%s", b ? ", " : "", button_kinds[b].setting);
  }
  return list;
}

#define NO_SUCH_BUTTON(name) PROBLEM("there is no button called \"%s\" (they are %s).", name, button_setting_list())

int rg_window_settings_read(const char *text, char *problems, size_t room) {
  if (room) problems[0] = '\0';
  settings candidate = now;
  /* The game's own keys come off first and go back on at the end, wherever the file leaves them
   * free: a key the file gives to something else is the player's, and is no clash. */
  remove_game_controls(&candidate);
  int touched_keys[KEY_ROWS][RG_WINDOW_BUTTONS] = {{0}};
  int touched_pads[RG_WINDOW_BUTTONS + 1] = {0};
  int said = 0;
  int line_number = 0;
  char copy[256];

#define PROBLEM(...)                                                    \
  do {                                                                  \
    char what[200];                                                     \
    snprintf(what, sizeof what, __VA_ARGS__);                           \
    if (room) append(problems, room, "Line %d: %s", line_number, what); \
    said++;                                                             \
  } while (0)

  for (const char *at = text; *at;) {
    const char *start = at;
    const char *end = strchr(at, '\n');
    size_t length = end ? (size_t)(end - at) : strlen(at);
    at += length + (end ? 1 : 0);
    line_number++;
    if (length >= sizeof copy) {
      PROBLEM("that line is too long to be a setting, so it is left out.");
      continue;
    }
    memcpy(copy, start, length);
    copy[length] = '\0';
    char *line = trimmed(copy);
    if (*line == '\0' || *line == '#') continue;
    char *equals = strchr(line, '=');
    if (!equals) {
      PROBLEM("\"%s\" is not `name = value`, so it is left out.", line);
      continue;
    }
    *equals = '\0';
    char *name = trimmed(line);
    char *value = trimmed(equals + 1);
    for (char *c = name; *c; c++)
      if (*c >= 'A' && *c <= 'Z') *c = (char)(*c - 'A' + 'a');
    int number, flag;

    if (strcmp(name, "scale") == 0) {
      if (whole_number(value, RG_WINDOW_SCALE_LEAST, RG_WINDOW_SCALE_MOST, &number)) set_as_own(&candidate, &candidate.scale, number);
      else PROBLEM("scale is a whole number from %d to %d, not \"%s\".", RG_WINDOW_SCALE_LEAST, RG_WINDOW_SCALE_MOST, value);
    } else if (strcmp(name, "volume") == 0) {
      if (whole_number(value, 0, 100, &number)) set_as_own(&candidate, &candidate.volume, number);
      else PROBLEM("volume is a whole number from 0 to 100, not \"%s\".", value);
    } else if (strcmp(name, "fast_forward_speed") == 0) {
      if (whole_number(value, RG_FAST_SPEED_LEAST, RG_FAST_SPEED_MOST, &number)) set_as_own(&candidate, &candidate.fast_speed, number);
      else PROBLEM("fast_forward_speed is a whole number from %d to %d, not \"%s\".", RG_FAST_SPEED_LEAST, RG_FAST_SPEED_MOST, value);
    } else if (strcmp(name, "fullscreen") == 0 || strcmp(name, "mute") == 0 || strcmp(name, "frame_rate") == 0 ||
               strcmp(name, "frame_time") == 0) {
      flag = truth(value);
      if (flag < 0) {
        PROBLEM("%s is on or off, not \"%s\".", name, value);
      } else if (strcmp(name, "fullscreen") == 0) {
        set_as_own(&candidate, &candidate.fullscreen, flag);
      } else if (strcmp(name, "mute") == 0) {
        set_as_own(&candidate, &candidate.muted, flag);
      } else if (strcmp(name, "frame_rate") == 0) {
        set_as_own(&candidate, &candidate.show_frame_rate, flag);
      } else {
        set_as_own(&candidate, &candidate.show_frame_time, flag);
      }
    } else if (strncmp(name, "gamepad.", 8) == 0 && name[8] != '0' && digits_alone(name + 8, RG_WINDOW_GAMEPADS) > 0) {
      int seat = digits_alone(name + 8, RG_WINDOW_GAMEPADS);
      int player = digits_alone(value, RG_WINDOW_GAMEPADS);
      if (player < 1 || player > RG_WINDOW_GAMEPADS)
        PROBLEM("%s is a player from 1 to %d, not \"%s\".", name, RG_WINDOW_GAMEPADS, value);
      else if (is_seat(seat)) set_as_own(&candidate, &candidate.gamepads[seat - 1], player);
    } else if (strncmp(name, "key.", 4) == 0) {
      /* "key.a" is a game for one player's; "key.p1.a" and "key.p2.a" the two players'. */
      int row = name[4] == 'p' && (name[5] == '1' || name[5] == '2') && name[6] == '.' ? name[5] - '0' : ONE_PLAYER;
      const char *button_setting = name + (row == ONE_PLAYER ? 4 : 7);
      int button = button_with_setting(button_setting);
      int key = equal_ignoring_case(value, "none") ? RG_NO_KEY : key_named(value);
      char label[48] = "";
      if (button >= 0) {
        if (row == ONE_PLAYER) snprintf(label, sizeof label, "%s", button_kinds[button].name);
        else snprintf(label, sizeof label, "player %d's %s", row, button_kinds[button].name);
      }
      if (button < 0) {
        NO_SUCH_BUTTON(button_setting);
      } else if (key == RG_NO_KEY && !equal_ignoring_case(value, "none")) {
        PROBLEM("\"%s\" is not a key's name, so %s keeps the key it had.", value, label);
      } else {
        /* The first line for a button replaces the keys it had; each after that adds one. */
        int *keys = candidate.keys[row][button];
        if (!touched_keys[row][button])
          for (int s = 0; s < RG_WINDOW_KEYS_A_BUTTON; s++) set_as_own(&candidate, &keys[s], RG_NO_KEY);
        touched_keys[row][button] = 1;
        int slot = 0;
        while (slot < RG_WINDOW_KEYS_A_BUTTON && keys[slot] != RG_NO_KEY) slot++;
        if (key == RG_NO_KEY) continue;
        if (slot == RG_WINDOW_KEYS_A_BUTTON) PROBLEM("%s has room for %d keys, so \"%s\" is left out.", label, RG_WINDOW_KEYS_A_BUTTON, value);
        else set_as_own(&candidate, &keys[slot], key);
      }
    } else if (strncmp(name, "pad.", 4) == 0) {
      int button = equal_ignoring_case(name + 4, y_setting(1))   ? OTHER_Y_ROW
                   : equal_ignoring_case(name + 4, y_setting(0)) ? WINDOW_Y
                                                                 : button_with_setting(name + 4);
      const char *button_name = button == OTHER_Y_ROW ? "Y" : button < 0 ? "" : button_kinds[button].name;
      int pad = pad_button_with_setting(value);
      if (button < 0) NO_SUCH_BUTTON(name + 4);
      else if (pad < 0) PROBLEM("\"%s\" is not a gamepad button the window knows, so %s keeps the one it had.", value, button_name);
      else {
        /* The first line for a button replaces its gamepad buttons; one after that adds one. */
        if (!touched_pads[button])
          for (int s = 1; s < RG_WINDOW_PADS_A_BUTTON; s++) set_as_own(&candidate, &candidate.pad[button][s], RG_NO_PAD);
        int slot = touched_pads[button] ? 1 : 0;
        while (slot && slot < RG_WINDOW_PADS_A_BUTTON && candidate.pad[button][slot] != RG_NO_PAD) slot++;
        touched_pads[button] = 1;
        if (slot == RG_WINDOW_PADS_A_BUTTON) PROBLEM("%s has room for %d gamepad buttons, so \"%s\" is left out.", button_name, RG_WINDOW_PADS_A_BUTTON, value);
        else set_as_own(&candidate, &candidate.pad[button][slot], pad);
      }
    } else if (strncmp(name, "hotkey.", 7) == 0) {
      int hotkey = hotkey_with_setting(name + 7);
      int key = equal_ignoring_case(value, "none") ? RG_NO_KEY : key_named(value);
      if (equal_ignoring_case(name + 7, "record")) snprintf(record_hotkey_value, sizeof record_hotkey_value, "%s", value);
      else if (hotkey < 0) PROBLEM("there is no hotkey called \"%s\".", name + 7);
      else if (key == RG_NO_KEY && !equal_ignoring_case(value, "none")) PROBLEM("\"%s\" is not a key's name, so \"%s\" keeps the key it had.", value, hotkey_kinds[hotkey].name);
      else set_as_own(&candidate, &candidate.hotkeys[hotkey], key);
    } else {
      PROBLEM("there is no setting called \"%s\", so the line is left out.", name);
    }
  }
#undef NO_SUCH_BUTTON
#undef PROBLEM

  /* Escape gives up choosing a key, so it is no button's and no hotkey's. */
  for (int i = 0; i < key_slot_count(); i++)
    if (slot_read(i) && *key_slot(&candidate, i) == RG_KEY_ESCAPE) {
      char owner[48];
      slot_owner_name(i, owner, sizeof owner);
      if (room) append(problems, room, "Escape gives up choosing a key, so %s cannot use it and has no key.", owner);
      set_as_own(&candidate, key_slot(&candidate, i), RG_NO_KEY);
      said++;
    }

  yield_unchosen_keys(&candidate);
  char clashes[512] = "";
  said += clear_clashing_keys(&candidate, clashes, sizeof clashes);
  if (room && clashes[0]) {
    size_t used = strlen(problems);
    snprintf(problems + used, room - used, "%s", clashes);
  }
  /* The file holds none of the game's own keys and gamepad buttons (rg_window_settings_text), so
   * they are added again wherever it left them free. */
  add_game_controls(&candidate, 1, 1);

  /* What is read is not due to be written back, but a window that is already open has to be
   * told what changed in it. */
  if (candidate.fullscreen != now.fullscreen) changes |= RG_CHANGE_FULLSCREEN;
  if (candidate.scale != now.scale) changes |= RG_CHANGE_SCALE;
  now = candidate;
  return said;
}
