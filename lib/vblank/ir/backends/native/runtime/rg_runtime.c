/*
 * What rg_runtime.h promises the game, handed to the driver that started the program (see
 * rg_driver.h). Nothing here knows whether there is a window.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rg_runtime.h"
#include "rg_console.h"
#include "rg_driver.h"
#include "rg_list.h"
#include "rg_pacing.h"
#include "rg_refusal.h"
#include "rg_screen.h"
#include "rg_sound.h"
#include "rg_state.h"

const rg_driver *rg_active_driver;

/* Each player's buttons, a number each, the first player's first (IR::Buttons.masks), a bit a
 * button; RG_ONE_PLAYERS_BUTTONS (rg_console.h) has every button's bit set. The lists are as long
 * as the most players any build reads; only the first +connected+ can hold anything, and a player
 * past them holds nothing. */
static uint32_t held[RG_MOST_PLAYERS];    /* buttons down now */
static uint32_t seen[RG_MOST_PLAYERS];    /* ...and at the last frame boundary, to tell a press from a hold */
static uint32_t pressed[RG_MOST_PLAYERS]; /* buttons that went down at the last frame boundary */
static uint32_t pulls[RG_MOST_PLAYERS];   /* how far the triggers are part pulled, above the buttons' bits (IR::Buttons.pull_shift) */
static int32_t connected = 1; /* players connected: never fewer than the driver has reported */

/* +count+ players' buttons as held now. A player stays connected once a driver has reported it, and
 * one it leaves out holds nothing, as the Ruby runtime's rg_players_buttons does. */
static void hold_players(int32_t count, const uint32_t *masks) {
  if (count > RG_MOST_PLAYERS) count = RG_MOST_PLAYERS;
  if (count > connected) connected = count;
  for (int32_t player = 0; player < RG_MOST_PLAYERS; player++) {
    held[player] = player < count ? masks[player] & RG_ONE_PLAYERS_BUTTONS : 0;
    pulls[player] = player < count ? masks[player] & ~(uint32_t)RG_ONE_PLAYERS_BUTTONS : 0;
  }
}

/* A button counts as pressed on the one frame it goes down, however long it is then held — the
 * edge the interpreter's read_buttons finds. */
void rg_players_read(int32_t count, const uint32_t *masks) {
  hold_players(count, masks);
  for (int32_t player = 0; player < RG_MOST_PLAYERS; player++) {
    pressed[player] = held[player] & ~seen[player];
    seen[player] = held[player];
  }
}

/* Down before the first frame boundary and not yet seen there, so the first boundary still finds
 * them going down — the interpreter's hold, and the console's keys from power-on. */
void rg_players_held_from_power_on(int32_t count, const uint32_t *masks) { hold_players(count, masks); }

/* The frame the game drew has ended, whoever is driving and whether or not the run stops here. */
void rg_wait_vblank(void) { rg_screen_frame_ended(); }

void rg_play_frames(void) {
  while (rg_game_pass()) rg_active_driver->wait_vblank();
}

void rg_wait_vblank_while_answering(void) {
  rg_fault("the game waited for the screen while working out an answer the picture or a timer asked for");
}

/* --- timers (Reference @timers) --- */

/* One timer: whether it has ever been started, whether it is running, its rate, and how far it
 * has ticked since it was last started, in +frames_a_second+-ths of a tick — each frame adds its
 * rate, and the whole ticks are how many whole +frames_a_second+ that comes to. Whole numbers,
 * as the interpreter keeps them (Reference#accrue_timer), so the two cross a whole tick on the
 * same frame; a fraction added each frame lands a hair under a tick on the frame one falls due. */
typedef struct { int32_t started, running, ticks_a_second, frames_a_second; int64_t parts; } game_timer;
static game_timer timers[RG_MAX_TIMERS];

/* How many whole times a timer has ticked since it was started (Reference#whole_overflows). */
static int64_t whole_ticks(const game_timer *timer) { return timer->parts / timer->frames_a_second; }

/* The timers in the order each was first started, which is the order the interpreter walks them
 * in (the order its Hash got them). */
static int32_t timers_started[RG_MAX_TIMERS];
static int32_t timers_started_count;

enum { NO_TIMER = -1 };
static int32_t ticking = NO_TIMER;

static void fault_unless_timer(int32_t timer) {
  if (timer < 0 || timer >= RG_MAX_TIMERS) rg_fault("timer number %d is not one of the %d there is room for", (int)timer, RG_MAX_TIMERS);
}

/* Reference#exec_timer_start */
void rg_timer_start(int32_t timer, int32_t ticks_a_second, int32_t frames_a_second) {
  fault_unless_timer(timer);
  if (!timers[timer].started) timers_started[timers_started_count++] = timer;
  timers[timer] = (game_timer){1, 1, ticks_a_second, frames_a_second, 0};
}

/* Reference#exec_timer_stop: a timer never started has nothing to stop. */
void rg_timer_stop(int32_t timer) {
  fault_unless_timer(timer);
  timers[timer].running = 0;
}

/* Reference#timer_ticks */
int32_t rg_timer_ticks(int32_t timer) {
  fault_unless_timer(timer);
  return timers[timer].started ? (int32_t)(whole_ticks(&timers[timer]) % 65536) : 0;
}

int32_t rg_timer_ticking(int32_t timer) { return timer == ticking; }

/* A frame's worth of ticks more for +timer+ (Reference#accrue_timer), and how many whole ticks
 * that crossed. How many is settled before the first handler runs, so a handler that stops its
 * own timer, or starts it again, still finishes the ticks this frame crossed. */
static int64_t ticks_crossed(game_timer *timer) {
  int64_t before = whole_ticks(timer);
  timer->parts += timer->ticks_a_second;
  return whole_ticks(timer) - before;
}

/* A handler that waits. The interpreter runs a timer's handler inside the frame boundary, and a wait
 * in the handler is a frame boundary of its own (Reference#accrue_timer, #advance_frame): that one
 * moves every timer on and runs the handlers to their end, the frame it reaches is shown, and the
 * handler carries on. Only once it ends do the boundary's other timers tick, and then its frame ends:
 * the sound moves on and the frame is shown, one more time.
 *
 * The game's handler is resumable in such a game (Computer::Resumable, TIMER_STEPS): it tells the
 * runtime it stopped (rg_timer_handler_waited), and the boundary's walk through the timers stops with
 * it, keeping its place and the ticks still to answer. The driver then shows nothing (rg_frame_begins
 * gives back 1) and asks for the game's next pass, which is the boundary of the handler's wait: one
 * that, while a handler is stopped (rg_timer_handler_paused), runs every handler from its start to its
 * end. The pass after it carries the handler on in place of the game (rg_game_pass). When the walk is
 * over, the frame it began ends at the next boundary (rg_frame_ends_late). A game whose handlers never
 * wait never stops the walk. */
enum { HANDLER_NONE_STOPPED, HANDLER_STOPPED, HANDLER_WAIT_OVER };
static int32_t walk_place;      /* the timer the boundary's walk is at, by its place in timers_started... */
static int64_t walk_ticks_left; /* ...and that timer's ticks still to answer, a stopped one among them */
static int32_t handler_state;   /* a handler stopped inside the boundary that ran it, and whether its wait is over */
static int32_t handler_waited;  /* whether the handler the game just ran stopped */
static int32_t frame_end_pending;  /* the walk is over: the frame it began ends at the next boundary */

void rg_timer_handler_waited(int32_t waited) { handler_waited = waited; }
int32_t rg_timer_handler_paused(void) { return handler_state != HANDLER_NONE_STOPPED; }
int32_t rg_frame_ends_late(void) { return frame_end_pending; }

/* The boundary's walk through every running timer, the game's handler once for each whole tick it
 * crossed, from where it stopped: 1 when a handler stopped to wait (marked HANDLER_STOPPED), 0
 * when it is over. */
static int32_t walk_timers(void) {
  handler_state = HANDLER_NONE_STOPPED;
  for (; walk_place < timers_started_count; walk_place++) {
    int32_t number = timers_started[walk_place];
    if (walk_ticks_left == 0) {
      if (!timers[number].running) continue;
      walk_ticks_left = ticks_crossed(&timers[number]);
    }
    for (; walk_ticks_left > 0; walk_ticks_left--) {
      ticking = number;
      handler_waited = 0;
      rg_game_timer_ticks();
      ticking = NO_TIMER;
      if (handler_waited) {
        handler_state = HANDLER_STOPPED;
        return 1;
      }
    }
  }
  walk_place = 0;
  return 0;
}

/* The same at a boundary inside a stopped handler's wait, which runs each handler to its end and
 * keeps nothing of the walk it is inside. */
static void timers_frame_inside_wait(void) {
  for (int32_t i = 0; i < timers_started_count; i++) {
    game_timer *timer = &timers[timers_started[i]];
    if (!timer->running) continue;
    int64_t crossed = ticks_crossed(timer);
    ticking = timers_started[i];
    for (int64_t tick = 0; tick < crossed; tick++) rg_game_timer_ticks();
    ticking = NO_TIMER;
  }
}

int32_t rg_game_pass(void) {
  if (handler_state == HANDLER_NONE_STOPPED) return rg_game_main();
  if (handler_state == HANDLER_STOPPED) return 1; /* the boundary of its wait comes first */
  if (!walk_timers()) frame_end_pending = 1;
  return 1;
}

/* --- the cartridge's clock (Reference#value_of_clock) --- */

/* The readings in IR::Clock::READINGS's order, which is the number the game asks by. Nothing ties
 * the two together but the native run of test_clock.rb, which reads every one of them. */
enum { CLOCK_HOUR, CLOCK_MINUTE, CLOCK_SECOND, CLOCK_YEAR, CLOCK_MONTH, CLOCK_DAY, CLOCK_WEEKDAY, CLOCK_PRESENT, CLOCK_SET };

#define SECONDS_A_DAY 86400

/* A console whose clock is always there (RG_CLOCK_ALWAYS_PRESENT) starts it, set, at a moment of
 * its own until a test names another (rg_clock_starts_at). */
static int32_t clock_present = RG_CLOCK_ALWAYS_PRESENT;
static int32_t clock_set = RG_CLOCK_ALWAYS_PRESENT;
static int32_t clock_counts_frames = RG_CLOCK_ALWAYS_PRESENT; /* moved on a frame at each boundary, rather than told the time */
static int64_t clock_seconds = RG_CLOCK_ALWAYS_PRESENT ? RG_CLOCK_UNTOLD_SECONDS : 0;       /* the time now, as seconds from the start of 1970... */
static int64_t clock_ticks;                                   /* ...and the console's ticks into the next second */

/* 1 January 2000, in days from the start of 1970: the day a clock that keeps no date reads as
 * starting on. */
#define UNDATED_FIRST_DAY 10957

/* Division that rounds down rather than towards nothing, so a moment before 1970 lands on the
 * day it is in. */
static int64_t floor_div(int64_t a, int64_t b) { return a / b - (a % b != 0 && (a < 0) != (b < 0)); }

/* A chip that keeps no date (RG_CLOCK_KEEPS_DATE 0, the Color's; IR::Clock.undated) counts only
 * the days and the time of day since it started, taken as that many days on from 1 January 2000:
 * so it starts on that day, at the time of day it was started at. */
void rg_clock_starts_at(int64_t seconds, int64_t ticks, int32_t set) {
  clock_present = 1;
  clock_set = set != 0;
  clock_counts_frames = 1;
  clock_seconds = RG_CLOCK_KEEPS_DATE ? seconds
                                      : (int64_t)UNDATED_FIRST_DAY * SECONDS_A_DAY + (seconds - floor_div(seconds, SECONDS_A_DAY) * SECONDS_A_DAY);
  clock_ticks = ticks;
}

/* The days from the start of 1970 to a date, and back. A calendar of plain arithmetic rather than
 * the C library's, which would bring the computer's time zone into it: every fourth year a leap
 * year, but not every hundredth, but every four hundredth. The year is counted from March, so
 * the leap day falls at the end of it, and the counting goes in whole 400-year cycles, which
 * always hold the same number of days. */
static int64_t days_from_date(int64_t year, int64_t month, int64_t day) {
  year -= month <= 2;
  int64_t era = floor_div(year, 400);
  int64_t year_of_era = year - era * 400;
  int64_t day_of_year = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1;
  int64_t day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
  return era * 146097 + day_of_era - 719468;
}

static void date_from_days(int64_t days, int64_t *year, int32_t *month, int32_t *day) {
  days += 719468;
  int64_t era = floor_div(days, 146097);
  int64_t day_of_era = days - era * 146097;
  int64_t year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36524 - day_of_era / 146096) / 365;
  int64_t day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
  int64_t from_march = (5 * day_of_year + 2) / 153;
  *day = (int32_t)(day_of_year - (153 * from_march + 2) / 5 + 1);
  *month = (int32_t)(from_march < 10 ? from_march + 3 : from_march - 9);
  *year = year_of_era + era * 400 + (*month <= 2);
}

void rg_clock_reads(int32_t year, int32_t month, int32_t day, int32_t hour, int32_t minute, int32_t second) {
  clock_present = 1;
  clock_set = 1;
  clock_counts_frames = 0;
  clock_seconds = days_from_date(year, month, day) * SECONDS_A_DAY + hour * 3600 + minute * 60 + second;
  clock_ticks = 0;
}

/* A frame of the console's later: as many of its clock's ticks as it takes to draw one
 * (RG_CONSOLE_TICKS_A_FRAME, from rg_console.h), close to a sixtieth of a second. */
static void clock_frame(void) {
  if (!clock_counts_frames) return;
  clock_ticks += RG_CONSOLE_TICKS_A_FRAME;
  clock_seconds += clock_ticks / RG_CONSOLE_TICKS_A_SECOND;
  clock_ticks %= RG_CONSOLE_TICKS_A_SECOND;
}

/* A chip that keeps no date has no date of its own to give, so it reads as never set until the
 * game has set a time on it: an offset of anything but nought (IR::Clock.undated_set?). */
int32_t rg_clock_reading(int32_t reading, int32_t offset_days, int32_t offset_seconds) {
  if (!clock_present) return 0;
  if (reading == CLOCK_PRESENT) return 1;
  if (!clock_set) return 0;
  if (!RG_CLOCK_KEEPS_DATE && offset_days == 0 && offset_seconds == 0) return 0;
  if (reading == CLOCK_SET) return 1;

  int64_t now = clock_seconds + (int64_t)offset_days * SECONDS_A_DAY + offset_seconds;
  int64_t days = floor_div(now, SECONDS_A_DAY);
  int64_t into_day = now - days * SECONDS_A_DAY;
  int64_t year;
  int32_t month, day;
  date_from_days(days, &year, &month, &day);
  switch (reading) {
  case CLOCK_HOUR: return (int32_t)(into_day / 3600);
  case CLOCK_MINUTE: return (int32_t)(into_day / 60 % 60);
  case CLOCK_SECOND: return (int32_t)(into_day % 60);
  case CLOCK_YEAR: return (int32_t)year;
  case CLOCK_MONTH: return month;
  case CLOCK_DAY: return day;
  case CLOCK_WEEKDAY: return (int32_t)(days + 4 - floor_div(days + 4, 7) * 7); /* 1 January 1970 was a Thursday */
  default: rg_fault("the clock has no reading numbered %d", (int)reading);
  }
}

/* Setting the clock (Reference#exec_set_clock): how far the time set is from the clock's own, to
 * the whole second, in days and the seconds left over, kept here until the game takes the two
 * parts into its saved numbers (rg_clock_kept_days and rg_clock_kept_seconds). The clock itself is never changed — in a
 * window it is the computer's — and from then on it reads as set. */
static int32_t clock_kept_days;
static int32_t clock_kept_seconds;

void rg_clock_set_to(int32_t year, int32_t month, int32_t day, int32_t hour, int32_t minute, int32_t second) {
  if (!clock_present) return;
  int64_t today = floor_div(clock_seconds, SECONDS_A_DAY);
  int64_t days = days_from_date(year, month, day) - today;
  int64_t seconds = hour * 3600 + minute * 60 + second - (clock_seconds - today * SECONDS_A_DAY);
  if (seconds < 0) {
    seconds += SECONDS_A_DAY;
    days -= 1;
  }
  clock_kept_days = (int32_t)days;
  clock_kept_seconds = (int32_t)seconds;
  clock_set = 1;
}

/* The days and the seconds rg_clock_set_to kept — or +current+, the game's own number as it was,
 * with no clock to have set. */
int32_t rg_clock_kept_days(int32_t current) { return clock_present ? clock_kept_days : current; }
int32_t rg_clock_kept_seconds(int32_t current) { return clock_present ? clock_kept_seconds : current; }

/* --- the motor (Reference#exec_rumble, #step_motor) --- */

/* The cartridge's motor, which shakes the player's hands: on a console whose cartridge carries
 * one, it runs on or off each frame by an eight-frame pattern, for the frames the game set. A
 * desktop or a web page shakes nothing yet, but the motor is kept all the same, so a test can
 * ask whether it runs. The pattern is read as IR::Rumble reads it: turned a place to the right
 * each frame, and on where its lowest bit is 1. */
static int32_t rumble_left, rumble_bits, motor_on;

void rg_rumble(int32_t frames, int32_t pattern) {
  if (!RG_CONSOLE_RUMBLES) return;
  rumble_left = frames < 0 ? 0 : frames > 0xFFFF ? 0xFFFF : frames;
  rumble_bits = pattern & 0xFF;
}

static void motor_frame(void) {
  if (rumble_left <= 0) {
    motor_on = 0;
    return;
  }
  rumble_bits = ((rumble_bits >> 1) | (rumble_bits << 7)) & 0xFF;
  motor_on = rumble_bits & 1;
  rumble_left--;
}

int32_t rg_motor_on(void) { return motor_on; }

/* --- the state image (rg_state.h) --- */

/* +count+ numbers of a field kept as unsigned 32-bit numbers, through the 64-bit numbers a field holds. */
static void visit_unsigned(const char *name, uint32_t *at, int32_t count) {
  int64_t values[RG_MOST_PLAYERS];
  for (int32_t i = 0; i < count; i++) values[i] = at[i];
  rg_state_numbers(name, values, count);
  for (int32_t i = 0; i < count; i++) at[i] = (uint32_t)values[i];
}

/* Every timer as five numbers: started, running, its rate, its frames a second, and how far it has
 * ticked. Then the order they were first started in: how many, and the timers' numbers. */
static void visit_timers(void) {
  int64_t values[RG_MAX_TIMERS * 5];
  for (int32_t i = 0; i < RG_MAX_TIMERS; i++) {
    const game_timer *timer = &timers[i];
    int64_t each[5] = {timer->started, timer->running, timer->ticks_a_second, timer->frames_a_second, timer->parts};
    memcpy(&values[i * 5], each, sizeof each);
  }
  rg_state_numbers("runtime.timers", values, RG_MAX_TIMERS * 5);
  for (int32_t i = 0; i < RG_MAX_TIMERS; i++) {
    int64_t *each = &values[i * 5];
    timers[i] = (game_timer){(int32_t)each[0], (int32_t)each[1], (int32_t)each[2], (int32_t)each[3], each[4]};
  }
  int64_t order[RG_MAX_TIMERS + 1] = {timers_started_count};
  for (int32_t i = 0; i < RG_MAX_TIMERS; i++) order[i + 1] = i < timers_started_count ? timers_started[i] : -1;
  rg_state_numbers("runtime.timers.order", order, RG_MAX_TIMERS + 1);
  timers_started_count = (int32_t)order[0];
  for (int32_t i = 0; i < RG_MAX_TIMERS; i++) timers_started[i] = (int32_t)order[i + 1];
  int64_t walk[4] = {walk_place, walk_ticks_left, handler_state, frame_end_pending};
  rg_state_numbers("runtime.timers.walk", walk, 4);
  walk_place = (int32_t)walk[0];
  walk_ticks_left = walk[1];
  handler_state = (int32_t)walk[2];
  frame_end_pending = (int32_t)walk[3];
}

/* The runtime's own fields, in Computer::StateFields's order. */
void rg_runtime_visit_state(void) {
  visit_unsigned("runtime.buttons.held", held, RG_MOST_PLAYERS);
  visit_unsigned("runtime.buttons.seen", seen, RG_MOST_PLAYERS);
  visit_unsigned("runtime.buttons.pressed", pressed, RG_MOST_PLAYERS);
  connected = rg_state_number("runtime.players.connected", connected);
  visit_timers();
  int64_t clock[7] = {clock_present, clock_set, clock_counts_frames, clock_seconds, clock_ticks, clock_kept_days, clock_kept_seconds};
  rg_state_numbers("runtime.clock", clock, 7);
  clock_present = (int32_t)clock[0];
  clock_set = (int32_t)clock[1];
  clock_counts_frames = (int32_t)clock[2];
  clock_seconds = clock[3];
  clock_ticks = clock[4];
  clock_kept_days = (int32_t)clock[5];
  clock_kept_seconds = (int32_t)clock[6];
  int64_t motor[3] = {rumble_left, rumble_bits, motor_on};
  rg_state_numbers("runtime.motor", motor, 3);
  rumble_left = (int32_t)motor[0];
  rumble_bits = (int32_t)motor[1];
  motor_on = (int32_t)motor[2];
}

/* The end of Reference#advance_frame's middle, in the interpreter's order: the sound features' frame
 * (rg_sound_frame: the mix, the tune and every sounding note's shape, or with the mix after the
 * shapes where the console mixes in the blank), and then the frame is
 * counted, which moves a clock started at a test's moment. */
static void frame_ends(void) {
  rg_sound_frame();
  motor_frame();
  clock_frame();
}

/* The middle of Reference#advance_frame, in its order: the picture is switched on, the timers
 * tick, and then the sound moves on — or, where a handler stopped (a handler that waits above), only
 * as far as that, or only the end of the frame its walk began. */
int32_t rg_frame_begins(void) {
  if (frame_end_pending) {
    frame_end_pending = 0;
    frame_ends();
    return 0;
  }
  rg_screen_frame_started();
  if (handler_state != HANDLER_NONE_STOPPED) {
    timers_frame_inside_wait();
    handler_state = HANDLER_WAIT_OVER;
  } else if (walk_timers()) {
    return 1;
  }
  frame_ends();
  return 0;
}

/* A driver's halt and fault never come back; abort() is only there to say so to the compiler.
 * A game that halts stops the motor (Reference#exec_halt). */
_Noreturn void rg_halt(void) {
  rumble_left = 0;
  motor_on = 0;
  rg_active_driver->halt();
  abort();
}

_Noreturn void rg_fault(const char *format, ...) {
  va_list args;
  va_start(args, format);
  rg_active_driver->fault(format, args);
  va_end(args);
  abort();
}

_Noreturn void rg_stop(const char *message, ...) {
  char words[1024];
  size_t used = 0;
  va_list numbers;
  va_start(numbers, message);
  for (const char *c = message; *c && used + 12 < sizeof words; c++) {
    if (*c == '\1') used += (size_t)snprintf(words + used, sizeof words - used, "%d", (int)va_arg(numbers, int32_t));
    else words[used++] = *c;
  }
  va_end(numbers);
  words[used] = '\0';
  rg_fault("%s", words);
}

void rg_dump_variable(const char *name, int32_t value) { rg_active_driver->dump_variable(name, value); }

void rg_dump_list(const struct rg_list *list) {
  if (rg_active_driver->dump_list) rg_active_driver->dump_list(list);
}

/* A button's bit in +buttons+, or any of the first player's for -1. */
static int32_t button_down(uint32_t buttons, int32_t button) {
  if (button < 0) return (buttons & RG_ONE_PLAYERS_BUTTONS) != 0;
  return (int32_t)((buttons >> button) & 1u);
}

int32_t rg_held(int32_t button) { return button_down(held[0], button); }
int32_t rg_pressed(int32_t button) { return button_down(pressed[0], button); }

/* Whether any of the buttons in +mask+ is down for +player+ (1 and up), or for any connected
 * player for 0, for a test that names a player. */
static int32_t down_by(const uint32_t *buttons, int32_t player, int32_t mask) {
  if (player == 0) {
    for (int32_t each = 0; each < connected; each++)
      if (buttons[each] & (uint32_t)mask) return 1;
    return 0;
  }
  if (player < 1 || player > RG_MOST_PLAYERS) return 0;
  return (buttons[player - 1] & (uint32_t)mask) != 0;
}

int32_t rg_held_by(int32_t player, int32_t mask) { return down_by(held, player, mask); }
int32_t rg_pressed_by(int32_t player, int32_t mask) { return down_by(pressed, player, mask); }

/* How far a trigger is pulled: the part pull handed (seven bits from +shift+, nought for none), or
 * all or nothing as the button is held (Reference#value_of_pulled). */
int32_t rg_pulled(int32_t button, int32_t shift, int32_t player) {
  if (player < 1 || player > RG_MOST_PLAYERS) return 0;
  int32_t part = (int32_t)((pulls[player - 1] >> (uint32_t)shift) & ((1u << RG_PULL_BITS) - 1u));
  if (part) return part;
  return button_down(held[player - 1], button) ? 100 : 0;
}

/* How many players are connected now. */
int32_t rg_players_connected(void) { return connected; }

/* Which player the person at this machine is: the first, until a match names another. */
int32_t rg_local_player(void) { return 1; }

/* The seed added to the game's random numbers: nought, since the desktop build plays no match yet,
 * unless the windowless program was handed a playing's own seed (rg_seed_given). */
static int32_t seed_given;
void rg_seed_given(int32_t seed) { seed_given = seed; }
int32_t rg_match_seed(void) { return seed_given; }

/* The file the game is handed as it starts (see rg_runtime.h): its bytes, a copy of the
 * driver's, or none yet. */
static uint8_t *start_file;
static int32_t start_file_size = -1;

void rg_start_file_hand(const uint8_t *bytes, int32_t size) {
  free(start_file);
  start_file = malloc(size > 0 ? (size_t)size : 1);
  if (!start_file) rg_fault("there is no room for the %d bytes of the file handed to the game", (int)size);
  if (size > 0) memcpy(start_file, bytes, (size_t)size);
  start_file_size = size;
}

/* The whole of +file+, whose size can be asked, read straight into the start file's room, so a
 * copy of hundreds of megabytes is held once as it is read and not twice. 1 when it was read, 0
 * when it could not be, and -1 when the file cannot say its size (a pipe), which is then read
 * a piece at a time. */
static int read_sized_start_file(FILE *file) {
  if (fseek(file, 0, SEEK_END) != 0) return -1;
  long size = ftell(file);
  if (size < 0 || fseek(file, 0, SEEK_SET) != 0) return -1;
  if (size > INT32_MAX) return 0;
  uint8_t *bytes = malloc(size > 0 ? (size_t)size : 1);
  if (!bytes) return 0;
  if (fread(bytes, 1, (size_t)size, file) != (size_t)size || fgetc(file) != EOF) {
    free(bytes);
    return 0;
  }
  free(start_file);
  start_file = bytes;
  start_file_size = (int32_t)size;
  return 1;
}

int rg_start_file_read(const char *path) {
  FILE *file = fopen(path, "rb");
  if (!file) return 0;
  int sized = read_sized_start_file(file);
  if (sized >= 0) {
    fclose(file);
    return sized;
  }
  uint8_t *bytes = NULL;
  size_t size = 0;
  size_t room = 0;
  int ok = 1;
  for (;;) {
    if (size == room) {
      room = room ? room * 2 : 65536;
      uint8_t *more = realloc(bytes, room);
      if (!more) {
        ok = 0;
        break;
      }
      bytes = more;
    }
    size_t got = fread(bytes + size, 1, room - size, file);
    size += got;
    if (got == 0) break;
  }
  if (ferror(file) || size > INT32_MAX) ok = 0;
  fclose(file);
  if (ok) rg_start_file_hand(bytes, (int32_t)size);
  free(bytes);
  return ok;
}

void rg_start_file_open(const int32_t *rules, const char *missing, const char *wrong_size, const char *wrong_check) {
  char words[RG_WORDS_ROOM];
  rg_start_file_words sentences = {missing, wrong_size, wrong_check};
  if (rg_start_file_refusal(start_file_size < 0 ? NULL : start_file, start_file_size, rules, &sentences, words, sizeof words))
    rg_fault("%s", words);
}

/* The number +width+ bytes from +at+ in the file hold, low byte first, or high byte first where
 * +high_byte_first+ is 1. */
static uint32_t start_file_number(int32_t at, int32_t width, int32_t high_byte_first) {
  uint32_t number = 0;
  for (int32_t i = 0; i < width; i++) number = (number << 8) | start_file[at + (high_byte_first ? i : width - 1 - i)];
  return number;
}

/* What a runtime feature that reads the file itself asks (rg_runtime.h). */
const uint8_t *rg_start_file_bytes(void) { return start_file; }
uint32_t rg_start_file_number(int32_t at, int32_t width, int32_t high_byte_first) { return start_file_number(at, width, high_byte_first); }

void rg_start_file_fill_table(void *table, int32_t kept, int32_t count, int32_t at, int32_t high_byte_first) {
  for (int32_t i = 0; i < count; i++) {
    switch (kept) {
    case RG_TABLE_INT8: ((int8_t *)table)[i] = (int8_t)start_file_number(at + i, 1, high_byte_first); break;
    case RG_TABLE_UINT8: ((uint8_t *)table)[i] = (uint8_t)start_file_number(at + i, 1, high_byte_first); break;
    case RG_TABLE_INT16: ((int16_t *)table)[i] = (int16_t)start_file_number(at + (i * 2), 2, high_byte_first); break;
    case RG_TABLE_UINT16: ((uint16_t *)table)[i] = (uint16_t)start_file_number(at + (i * 2), 2, high_byte_first); break;
    default: ((int32_t *)table)[i] = (int32_t)start_file_number(at + (i * 4), 4, high_byte_first); break;
    }
  }
}

void rg_start_file_fill_bytes(int8_t *samples, int32_t at, int32_t count, int32_t file_at) {
  for (int32_t i = 0; i < count; i++) samples[at + i] = (int8_t)start_file[file_at + i];
}

/* The place of the pixel at +row+ and +column+ of a picture read from the file: +across+ tiles
 * wide, from +places_at+ on, each tile kept in the layout set at +tile+ (rg_runtime.h, RG_TILE_FORMAT_NUMBERS):
 * bit +plane+ of the pixel is the bit plane_bits[plane] + row * row_bits + column_bits[column] of
 * the tile (IR::FormatReading.place). */
static int32_t start_file_place(int32_t places_at, const int32_t *tile, int32_t across, int32_t row, int32_t column) {
  int32_t tile_bytes = tile[RG_TILE_BYTES_AT], planes = tile[RG_TILE_PLANES_AT], row_bits = tile[RG_TILE_ROW_BITS_AT];
  int32_t start = places_at + ((((row / 8) * across) + (column / 8)) * tile_bytes);
  int32_t place = 0;
  for (int32_t plane = 0; plane < planes; plane++) {
    int32_t bit = tile[RG_TILE_PLANE_BITS_AT + plane] + ((row % 8) * row_bits) + tile[RG_TILE_COLUMN_BITS_AT + (column % 8)];
    place |= ((start_file[start + (bit / 8)] >> (bit % 8)) & 1) << plane;
  }
  return place;
}

/* The channel at bit +at+ of a colour kept as +kept+, +bits+ wide, widened to five bits by repeating
 * its top bits (IR::FormatReading.channel). */
static int32_t start_file_channel(uint32_t kept, int32_t at, int32_t bits) {
  int32_t level = (int32_t)((kept >> at) & ((1u << bits) - 1u));
  return bits >= 5 ? level : (level << (5 - bits)) | (level >> ((2 * bits) - 5));
}

/* Colour +place+ of the colours from +colors_at+ on, kept in the layout set at +format+ (rg_runtime.h,
 * RG_COLOR_FORMAT_NUMBERS), as fifteen bits (IR::FormatReading.colors). */
static uint16_t start_file_color(int32_t colors_at, const int32_t *format, int32_t place) {
  uint32_t kept = start_file_number(colors_at + (place * 2), 2, format[RG_COLOR_HIGH_BYTE_FIRST_AT]);
  int32_t bits = format[RG_COLOR_CHANNEL_BITS_AT];
  return (uint16_t)(start_file_channel(kept, format[RG_COLOR_RED_AT], bits) |
                    (start_file_channel(kept, format[RG_COLOR_GREEN_AT], bits) << 5) |
                    (start_file_channel(kept, format[RG_COLOR_BLUE_AT], bits) << 10));
}

void rg_start_file_fill_colors(int32_t *colors, int32_t first, int32_t count, int32_t at, const int32_t *format) {
  for (int32_t place = 0; place < count; place++) colors[first + place] = start_file_color(at, format, place);
}

void rg_start_file_fill_places(int32_t *numbers, int32_t first, int32_t count, int32_t at, int32_t places) {
  for (int32_t i = 0; i < count; i++) {
    int32_t place = start_file[at + i];
    numbers[first + i] = place < places ? place : 0;
  }
}

/* +color+ with each of its three channels moved +steps+ toward those of +far+, and no further
 * (Graphics::Color.walked_toward). */
static int32_t start_file_walked_color(int32_t color, int32_t far, int32_t steps) {
  int32_t walked = 0;
  for (int32_t shift = 0; shift <= 10; shift += 5) {
    int32_t own = (color >> shift) & 31, limit = (far >> shift) & 31;
    int32_t moved = own < limit ? own + steps : own - steps;
    if (own < limit ? moved > limit : moved < limit) moved = limit;
    walked |= moved << shift;
  }
  return walked;
}

void rg_start_file_walk_colors(int32_t *colors, int32_t first, int32_t count, const int32_t *made) {
  for (int32_t entry = 0; entry < count; entry++)
    colors[first + entry] = start_file_walked_color(colors[made[entry * 3]], made[(entry * 3) + 1], made[(entry * 3) + 2]);
}

/* +color+ as a walk from +far+ that waits for a falling count shows it after +steps+ steps of
 * +step+, the count starting at +count+, a channel stopping at its height where +hold+ is 1
 * (Graphics::Color.counted_walk, which states the rule). */
static int32_t start_file_counted_walk_color(int32_t color, int32_t far, int32_t step, int32_t count, int32_t steps, int32_t hold) {
  int32_t walked = 0;
  for (int32_t shift = 0; shift <= 10; shift += 5) {
    int32_t height = (color >> shift) & 31, level = (far >> shift) & 31;
    int32_t toward = height > level ? 1 : -1;
    for (int32_t number = 1; number <= steps; number++) {
      int32_t now = count - (step * number);
      if (now < 0) now = 0;
      int32_t to_go = (height - level) * toward;
      if (to_go < 0) {
        level -= toward * step;
        if ((height - level) * toward > 0) level = height;
      } else if (to_go > 0 && to_go >= now) {
        level += toward * step;
        if (level < 0) level = 0;
        if (level > 31) level = 31;
        if (hold && (height - level) * toward < 0) level = height;
      }
    }
    walked |= level << shift;
  }
  return walked;
}

void rg_start_file_count_walk_colors(int32_t *colors, int32_t first, int32_t count, const int32_t *made) {
  for (int32_t entry = 0; entry < count; entry++) {
    const int32_t *its = made + (entry * 6);
    colors[first + entry] = start_file_counted_walk_color(colors[its[0]], its[1], its[2], its[3], its[4], its[5]);
  }
}

/* Is +held+, the sixteen bits a pixel or a colour is kept in, a marker (IR::StartFile, "MARKERS")?
 * The sixteenth bit alone and all sixteen each mark a pixel that is not drawn. */
static int start_file_marked(uint16_t held) { return held > RG_MARKED_COLOR && held != 0xFFFFu; }

int32_t rg_start_file_marked_color(const int32_t *colors, int32_t color) {
  return start_file_marked((uint16_t)color) ? colors[(color & 0xFFFF) - RG_MARKED_COLOR - 1] : color;
}

void rg_start_file_fill_marked_pixels(const int32_t *colors, int32_t kind, int32_t total, int32_t start, int32_t count) {
  if (kind == RG_FILL_TILE) {
    uint16_t *pixels = rg_screen_tile_pixels_to_fill(total);
    for (int32_t at = start; at < start + count; at++)
      if (start_file_marked(pixels[at])) pixels[at] = (uint16_t)colors[pixels[at] - RG_MARKED_COLOR - 1];
  } else {
    int16_t *pixels = rg_screen_image_pixels_to_fill(total);
    for (int32_t at = start; at < start + count; at++) {
      uint16_t held = (uint16_t)pixels[at];
      if (start_file_marked(held)) pixels[at] = (int16_t)colors[held - RG_MARKED_COLOR - 1];
    }
  }
}

void rg_start_file_fill_marked_numbers(const int32_t *colors, void *table, int32_t kept, int32_t start, int32_t count) {
  for (int32_t at = start; at < start + count; at++) {
    if (kept == RG_TABLE_UINT16) {
      uint16_t *numbers = table;
      if (start_file_marked(numbers[at])) numbers[at] = (uint16_t)colors[numbers[at] - RG_MARKED_COLOR - 1];
    } else {
      int32_t *numbers = table;
      if (numbers[at] > 0 && numbers[at] <= 0xFFFF && start_file_marked((uint16_t)numbers[at]))
        numbers[at] = colors[numbers[at] - RG_MARKED_COLOR - 1];
    }
  }
}

void rg_start_file_fill_picture(const int32_t *rules) {
  int32_t kind = rules[0], total = rules[1], start = rules[2], width = rules[3], height = rules[4];
  int32_t turn = rules[5], across = rules[6], places_at = rules[7], colors_at = rules[8];
  int32_t colors_count = rules[9], swapped_count = rules[10], places_by_byte = rules[11], see_through = rules[12];
  int32_t row_bytes = rules[13];
  const int32_t *tile_format = rules + RG_FILL_RULES_HEADER_NUMBERS;
  const int32_t *color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const int32_t *held_places = color_format + RG_COLOR_FORMAT_NUMBERS;
  const int32_t *held_colors = held_places + (places_at < 0 ? width * height : 0);
  const int32_t *swapped = held_colors + (colors_at < 0 ? colors_count : 0);
  uint16_t *tile_pixels = kind == RG_FILL_TILE ? rg_screen_tile_pixels_to_fill(total) : NULL;
  int16_t *image_pixels = kind == RG_FILL_TILE ? NULL : rg_screen_image_pixels_to_fill(total);
  for (int32_t row = 0; row < height; row++) {
    for (int32_t column = 0; column < width; column++) {
      int32_t from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
      int32_t from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
      int32_t place = places_at < 0     ? held_places[(from_row * width) + from_column]
                      : places_by_byte ? start_file[places_at + (from_row * row_bytes) + from_column]
                                       : start_file_place(places_at, tile_format, across, from_row, from_column);
      uint16_t color = 0xFFFFu;
      if (place != see_through) {
        color = 0;
        if (place < swapped_count) {
          color = (uint16_t)swapped[place];
        } else if (place < colors_count) {
          color = colors_at < 0 ? (uint16_t)held_colors[place] : start_file_color(colors_at, color_format, place);
        }
      }
      if (tile_pixels) tile_pixels[start + (row * width) + column] = color;
      else image_pixels[start + (row * width) + column] = (int16_t)color;
    }
  }
}

/* How many pixels a tile has, and how many a side. */
enum { RG_FILL_TILE_SIDE = 8, RG_FILL_TILE_PIXELS = 64 };

/* A frame of a sprite in the file is a record of VBlank's own, one layout whatever the original:
 * lib/vblank/original/frame_record.rb (Original::FrameRecord) is where it is written down, and
 * rg_console.h says it again beside the numbers (RG_FRAME_, RG_PIECE_). The pack's unpacking wrote
 * the record from the original's frame, so nothing here knows how an original keeps one.
 *
 * One piece of a pose's frame, its record from +at+ in the file, painted into +places+ (a picture
 * +width+ by +height+) behind what is there already, each place it draws moved on by +shift+ (its
 * bank's part of a pose of several banks' colours). The rest are rg_start_file_fill_pose's. */
static void start_file_paint_piece(int32_t *places, int32_t width, int32_t height, int32_t at, const int32_t *tile_format,
                                   int32_t origin_x, int32_t origin_y, int32_t tiles_at, int32_t tile_count, int32_t shift) {
  int32_t left = origin_x + (int16_t)start_file_number(at + RG_PIECE_X_AT, 2, 0);
  int32_t top = origin_y + (int16_t)start_file_number(at + RG_PIECE_Y_AT, 2, 0);
  int32_t first_tile = (int32_t)start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
  int32_t column_step = (int32_t)start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
  int32_t row_step = (int32_t)start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
  int32_t columns = start_file[at + RG_PIECE_COLUMNS_AT], rows = start_file[at + RG_PIECE_ROWS_AT];
  int32_t mirrored = start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_MIRRORED;
  int32_t upside_down = start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_UPSIDE_DOWN;
  int32_t across = columns * RG_FILL_TILE_SIDE, tall = rows * RG_FILL_TILE_SIDE;
  for (int32_t y = 0; y < tall; y++) {
    int32_t down = top + y;
    if (down < 0 || down >= height) continue;
    for (int32_t x = 0; x < across; x++) {
      int32_t along = left + x;
      if (along < 0 || along >= width || places[(down * width) + along] != 0) continue;
      int32_t from_x = mirrored ? across - 1 - x : x, from_y = upside_down ? tall - 1 - y : y;
      int32_t column = from_x / RG_FILL_TILE_SIDE, row = from_y / RG_FILL_TILE_SIDE;
      int32_t tile = first_tile + (column * column_step) + (row * row_step);
      if (tile >= tile_count) continue;
      int32_t place = start_file_place(tiles_at + (tile * tile_format[RG_TILE_BYTES_AT]), tile_format, 1,
                                       from_y % RG_FILL_TILE_SIDE, from_x % RG_FILL_TILE_SIDE);
      places[(down * width) + along] = place != 0 ? place + shift : 0;
    }
  }
}

/* Whether the piece whose record is at +at+ is painted: every piece, or those of +only_bank+ where
 * it is not -1, or those of the banks whose bits +banks_mask+ holds where it is not 0 (a pose of
 * several banks, IR::StartFile::Pose#banks). */
static int start_file_piece_painted(int32_t at, int32_t only_bank, int32_t banks_mask) {
  int32_t bank = (int32_t)start_file_number(at + RG_PIECE_BANK_AT, 2, 0);
  if (only_bank >= 0 && bank != only_bank) return 0;
  return banks_mask == 0 || (bank < 31 && (banks_mask & (1 << bank)) != 0);
}

/* How far into a pose of several banks' colours the piece at +at+ counts its places: +bank_places+
 * for each of +banks_mask+'s banks below its own (IR::StartFile::Pose#bank_places_before). */
static int32_t start_file_piece_shift(int32_t at, int32_t banks_mask, int32_t bank_places) {
  if (banks_mask == 0) return 0;
  int32_t bank = (int32_t)start_file_number(at + RG_PIECE_BANK_AT, 2, 0), below = 0;
  for (int32_t named = 0; named < bank && named < 31; named++) below += (banks_mask >> named) & 1;
  return below * bank_places;
}

/* How many pieces the frame whose entry is at +entry_at+ holds, and, in +first+, where the first of
 * them is in the file. The frame's entry says where its record starts, counted from +records_at+;
 * 0 is a frame with no record. The file is the player's: a record is read while it is inside the
 * file. */
static int32_t start_file_frame_pieces(int32_t entry_at, int32_t records_at, int32_t *first) {
  uint32_t offset = entry_at + RG_FRAME_ENTRY_BYTES <= start_file_size ? start_file_number(entry_at, 4, 0) : 0;
  int32_t count = 0, room = start_file_size - records_at - RG_FRAME_HEADER_BYTES;
  *first = 0;
  if (offset != 0 && room >= 0 && offset <= (uint32_t)room) {
    *first = records_at + (int32_t)offset + RG_FRAME_HEADER_BYTES;
    count = (int32_t)start_file_number(*first - RG_FRAME_HEADER_BYTES, 2, 0);
    if (count > (start_file_size - *first) / RG_FRAME_PIECE_BYTES) count = (start_file_size - *first) / RG_FRAME_PIECE_BYTES;
  }
  return count;
}

void rg_start_file_choose_colors(int32_t *colors, int32_t first, int32_t count, const int32_t *rules) {
  int32_t entry_at = rules[0], records_at = rules[1], colors_at = rules[2], list_colors = rules[3], lists = rules[4];
  int32_t first_place = rules[5], first_piece = 0;
  const int32_t *format = rules + RG_CHOSEN_COLORS_HEADER_NUMBERS;
  int32_t list = start_file_frame_pieces(entry_at, records_at, &first_piece) > 0
                     ? (int32_t)start_file_number(first_piece + RG_PIECE_BANK_AT, 2, 0)
                     : 0;
  for (int32_t entry = 0; entry < count; entry++)
    colors[first + entry] = list < lists ? start_file_color(colors_at + (list * list_colors * 2), format, first_place + entry) : 0;
}

int32_t rg_start_file_frame_bank(int32_t entry_at, int32_t records_at) {
  int32_t first_piece = 0;
  return start_file_frame_pieces(entry_at, records_at, &first_piece) > 0
             ? (int32_t)start_file_number(first_piece + RG_PIECE_BANK_AT, 2, 0)
             : 0;
}

/* A pose's pieces as the console's sprite table holds them (rg_start_file_pose_pieces), worked out
 * from the frame's pieces as IR::StartFile.fill_pose and Backends::SpriteLines.picture_places do it.
 * Each piece of the frame is cut into blocks of 16x16 and of 8x8 along an odd edge
 * (Original::FrameRecord::Piece#blocks); a block knows where it is in the picture, how big it is,
 * which piece of the frame it is from, and which of its 8x8 squares draw nothing, left top, right
 * top, left bottom, right bottom. */
enum { RG_PIECES_SMALL = 1, RG_PIECES_SQUARES = 2, RG_PIECES_RECTANGLES = 3, RG_MOST_RECTANGLE_TILES = 4 };
typedef struct { int32_t left, top, side, group, blank[4]; } pose_block;
typedef struct { int32_t left, top, blank; } pose_square;

/* Whether tile +tile+ of the file draws nothing: every place 0, or a tile past the file's. */
static int start_file_tile_blank(int32_t tile, int32_t tiles_at, int32_t tile_count, const int32_t *tile_format) {
  if (tile >= tile_count) return 1;
  for (int32_t row = 0; row < RG_FILL_TILE_SIDE; row++)
    for (int32_t column = 0; column < RG_FILL_TILE_SIDE; column++)
      if (start_file_place(tiles_at + (tile * tile_format[RG_TILE_BYTES_AT]), tile_format, 1, row, column) != 0) return 0;
  return 1;
}

/* One entry of +list+ (how many, then four numbers each): +left+, +top+, +width+, +height+. */
static void pose_piece_entry(int32_t *list, int32_t left, int32_t top, int32_t width, int32_t height) {
  int32_t *entry = list + 1 + (4 * list[0]++);
  entry[0] = left;
  entry[1] = top;
  entry[2] = width;
  entry[3] = height;
}

/* SpriteLines.picture_places of a pose of +blocks+, as a console whose entries are +shape+ holds
 * them, +tall+ pixels a piece where they are small. +columns+ and +rows+ are each frame piece's
 * size in tiles, by its number. Hands back how many pieces, then four numbers each, the one in
 * front first. */
static int32_t *pose_listed_pieces(const pose_block *blocks, int32_t block_count, const int32_t *columns, const int32_t *rows,
                                   int32_t shape, int32_t tall) {
  int32_t squares_most = 0;
  for (int32_t b = 0; b < block_count; b++) squares_most += blocks[b].side == 16 ? 4 : 1;
  int32_t *list = malloc((size_t)(1 + (4 * squares_most)) * sizeof *list);
  if (!list) rg_fault("there is no room to list a pose's %d pieces", (int)squares_most);
  list[0] = 0;
  if (shape == RG_PIECES_SQUARES || shape == RG_PIECES_RECTANGLES) {
    /* SpriteLines.square_picture_places and SpritePieces.group_rectangles: a block that draws
     * something, or a frame piece of up to four tiles each way as one rectangle. */
    for (int32_t b = 0; b < block_count; b++) {
      const pose_block *block = &blocks[b];
      int32_t group = block->group;
      int whole = shape == RG_PIECES_RECTANGLES && columns[group] <= RG_MOST_RECTANGLE_TILES && rows[group] <= RG_MOST_RECTANGLE_TILES;
      if (whole) {
        if (b > 0 && blocks[b - 1].group == group) continue;
        int32_t left = block->left, top = block->top, blank = 1;
        for (int32_t in = b; in < block_count && blocks[in].group == group; in++) {
          if (blocks[in].left < left) left = blocks[in].left;
          if (blocks[in].top < top) top = blocks[in].top;
          for (int32_t q = 0; q < (blocks[in].side == 16 ? 4 : 1); q++) blank &= blocks[in].blank[q];
        }
        if (!blank) pose_piece_entry(list, left, top, columns[group] * RG_FILL_TILE_SIDE, rows[group] * RG_FILL_TILE_SIDE);
        continue;
      }
      int blank = 1;
      for (int32_t q = 0; q < (block->side == 16 ? 4 : 1); q++) blank &= block->blank[q];
      if (!blank) pose_piece_entry(list, block->left, block->top, block->side, block->side);
    }
    return list;
  }
  /* SpriteLines.small_picture_places: every 8x8 square, a block of 16x16 less those of its four
   * that draw nothing, then put together two by two where a piece is 8x16 (SpritePieces.stacked). */
  pose_square *squares = malloc((size_t)(squares_most > 0 ? squares_most : 1) * sizeof *squares);
  if (!squares) rg_fault("there is no room to list a pose's %d pieces", (int)squares_most);
  int32_t square_count = 0;
  for (int32_t b = 0; b < block_count; b++) {
    const pose_block *block = &blocks[b];
    if (block->side == 8) {
      squares[square_count++] = (pose_square){block->left, block->top, block->blank[0]};
      continue;
    }
    for (int32_t q = 0; q < 4; q++)
      if (!block->blank[q])
        squares[square_count++] = (pose_square){block->left + ((q % 2) * 8), block->top + ((q / 2) * 8), 0};
  }
  for (int32_t s = 0; s < square_count; s++) {
    pose_square square = squares[s];
    if (square.blank == -1) continue; /* taken already, as the half of another */
    int32_t top = square.top, blank = square.blank;
    if (tall == 16) {
      int32_t under = -1, over = -1;
      for (int32_t o = s + 1; o < square_count && under < 0; o++)
        if (squares[o].blank != -1 && squares[o].left == square.left && squares[o].top == square.top + 8) under = o;
      for (int32_t o = s + 1; o < square_count && under < 0 && over < 0; o++)
        if (squares[o].blank != -1 && squares[o].left == square.left && squares[o].top == square.top - 8) over = o;
      int32_t partner = under >= 0 ? under : over;
      if (partner >= 0) {
        blank &= squares[partner].blank;
        squares[partner].blank = -1;
        if (over >= 0) top -= 8;
      }
    }
    if (!blank) pose_piece_entry(list, square.left, top, 8, tall);
  }
  free(squares);
  return list;
}

/* The pieces of a pose's frame, from +first+ in the file, +count+ of them (those
 * start_file_piece_painted keeps), as rg_screen_read_image_pieces takes them: see
 * pose_listed_pieces. The pose is +width+ by +height+ and turned +turn+ once painted, as its
 * pixels are. */
static int32_t *start_file_pose_pieces(int32_t first, int32_t count, int32_t only_bank, int32_t banks_mask, const int32_t *tile_format,
                                       int32_t origin_x, int32_t origin_y, int32_t tiles_at, int32_t tile_count,
                                       int32_t width, int32_t height, int32_t turn, int32_t shape, int32_t tall) {
  int32_t most = 0;
  for (int32_t piece = 0; piece < count; piece++) {
    int32_t at = first + (piece * RG_FRAME_PIECE_BYTES);
    most += start_file[at + RG_PIECE_COLUMNS_AT] * start_file[at + RG_PIECE_ROWS_AT];
  }
  pose_block *blocks = malloc((size_t)(most > 0 ? most : 1) * sizeof *blocks);
  int32_t *columns = malloc((size_t)(count > 0 ? count : 1) * sizeof *columns);
  int32_t *rows = malloc((size_t)(count > 0 ? count : 1) * sizeof *rows);
  if (!blocks || !columns || !rows) rg_fault("there is no room to list the pieces of a frame of %d", (int)count);
  int32_t block_count = 0;
  for (int32_t piece = 0; piece < count; piece++) {
    int32_t at = first + (piece * RG_FRAME_PIECE_BYTES);
    columns[piece] = rows[piece] = 0;
    if (!start_file_piece_painted(at, only_bank, banks_mask)) continue;
    int32_t x = origin_x + (int16_t)start_file_number(at + RG_PIECE_X_AT, 2, 0);
    int32_t y = origin_y + (int16_t)start_file_number(at + RG_PIECE_Y_AT, 2, 0);
    int32_t first_tile = (int32_t)start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
    int32_t column_step = (int32_t)start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
    int32_t row_step = (int32_t)start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
    int32_t wide = start_file[at + RG_PIECE_COLUMNS_AT], high = start_file[at + RG_PIECE_ROWS_AT];
    int32_t mirrored = start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_MIRRORED;
    int32_t upside_down = start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_UPSIDE_DOWN;
    columns[piece] = wide;
    rows[piece] = high;
    for (int32_t row = 0; row < high; row += 2) {
      for (int32_t column = 0; column < wide; column += 2) {
        int big = column + 2 <= wide && row + 2 <= high;
        for (int32_t r = row; r < row + 2 && r < high; r++) {
          for (int32_t c = column; c < column + 2 && c < wide; c++) {
            int32_t tile = first_tile + ((mirrored ? wide - 1 - c : c) * column_step) + ((upside_down ? high - 1 - r : r) * row_step);
            int blank = start_file_tile_blank(tile, tiles_at, tile_count, tile_format);
            if (big) {
              if (r == row && c == column)
                blocks[block_count++] = (pose_block){x + (column * 8), y + (row * 8), 16, piece, {0, 0, 0, 0}};
              blocks[block_count - 1].blank[((r - row) * 2) + (c - column)] = blank;
            } else {
              blocks[block_count++] = (pose_block){x + (c * 8), y + (r * 8), 8, piece, {blank, 0, 0, 0}};
            }
          }
        }
      }
    }
  }
  for (int32_t b = 0; b < block_count; b++) {
    pose_block *block = &blocks[b];
    if (turn & RG_TURN_MIRRORED) {
      block->left = width - block->left - block->side;
      int32_t swap = block->blank[0];
      block->blank[0] = block->blank[1], block->blank[1] = swap;
      swap = block->blank[2];
      block->blank[2] = block->blank[3], block->blank[3] = swap;
    }
    if (turn & RG_TURN_UPSIDE_DOWN) {
      block->top = height - block->top - block->side;
      int32_t swap = block->blank[0];
      block->blank[0] = block->blank[2], block->blank[2] = swap;
      swap = block->blank[1];
      block->blank[1] = block->blank[3], block->blank[3] = swap;
    }
  }
  int32_t *list = pose_listed_pieces(blocks, block_count, columns, rows, shape, tall);
  free(blocks);
  free(columns);
  free(rows);
  return list;
}

/* The colour place +place+ of a pose is drawn in: 0xFFFF for place 0, which is see-through; the
 * list it is drawn in instead where that has the place; else its own colours, held by the game or
 * read from the file at +colors_at+; and 0 for a place past them. */
static uint16_t pose_place_color(int32_t place, const int32_t *swapped, int32_t swapped_count, const int32_t *held_colors,
                                 int32_t colors_at, int32_t colors_count, const int32_t *color_format) {
  if (place == 0) return 0xFFFFu;
  if (place < swapped_count) return (uint16_t)swapped[place];
  if (place < colors_count) return colors_at < 0 ? (uint16_t)held_colors[place] : start_file_color(colors_at, color_format, place);
  return 0;
}

void rg_start_file_fill_pose(const int32_t *rules) {
  int32_t kind = rules[0], total = rules[1], copies = rules[2], width = rules[3], height = rules[4], turn = rules[5];
  int32_t colors_at = rules[6], colors_count = rules[7], entry_at = rules[8], records_at = rules[9];
  int32_t origin_x = rules[10], origin_y = rules[11], tiles_at = rules[12], tile_count = rules[13], only_bank = rules[14];
  int32_t piece_shape = rules[15], piece_tall = rules[16], place_count = rules[17], banks_mask = rules[18];
  int32_t bank_places = rules[19];
  const int32_t *tile_format = rules + RG_FILL_POSE_HEADER_NUMBERS;
  const int32_t *color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const int32_t *held_colors = color_format + RG_COLOR_FORMAT_NUMBERS;
  const int32_t *copy = held_colors + (colors_at < 0 ? colors_count : 0);
  int32_t first = 0, count = start_file_frame_pieces(entry_at, records_at, &first);
  int32_t *places = calloc((size_t)(width * height), sizeof *places);
  if (!places) rg_fault("there is no room to paint a pose of %d by %d pixels", (int)width, (int)height);
  for (int32_t piece = 0; piece < count; piece++) {
    int32_t at = first + (piece * RG_FRAME_PIECE_BYTES);
    if (!start_file_piece_painted(at, only_bank, banks_mask)) continue;
    start_file_paint_piece(places, width, height, at, tile_format, origin_x, origin_y, tiles_at, tile_count,
                           start_file_piece_shift(at, banks_mask, bank_places));
  }
  /* Listed once and kept for the game's life, shared by every copy. */
  const int32_t *pieces = kind == RG_FILL_TILE || piece_shape == 0
                              ? NULL
                              : start_file_pose_pieces(first, count, only_bank, banks_mask, tile_format, origin_x, origin_y, tiles_at,
                                                       tile_count, width, height, turn, piece_shape, piece_tall);
  uint16_t *tile_pixels = kind == RG_FILL_TILE ? rg_screen_tile_pixels_to_fill(total) : NULL;
  int16_t *image_pixels = kind == RG_FILL_TILE ? NULL : rg_screen_image_pixels_to_fill(total);
  int32_t places_written_at = -1;
  for (int32_t each = 0; each < copies; each++) {
    int32_t start = copy[0], place_colors_at = copy[1], image = copy[2], swapped_count = copy[3];
    const int32_t *swapped = copy + 4;
    if (pieces && image >= 0) rg_screen_read_image_pieces(image, pieces);
    copy = swapped + swapped_count;
    if (place_colors_at >= 0) {
      /* Held once: the places where the copy's pixels are, and the colour of each place after. */
      if (start != places_written_at) {
        for (int32_t row = 0; row < height; row++) {
          for (int32_t column = 0; column < width; column++) {
            int32_t from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
            int32_t from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
            int32_t place = places[(from_row * width) + from_column];
            image_pixels[start + (row * width) + column] = (int16_t)(place != 0 ? place : RG_NOT_DRAWN);
          }
        }
        places_written_at = start;
      }
      for (int32_t place = 0; place < place_count; place++)
        image_pixels[place_colors_at + place] =
            (int16_t)pose_place_color(place, swapped, swapped_count, held_colors, colors_at, colors_count, color_format);
      continue;
    }
    for (int32_t row = 0; row < height; row++) {
      for (int32_t column = 0; column < width; column++) {
        int32_t from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
        int32_t from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
        int32_t place = places[(from_row * width) + from_column];
        uint16_t color = pose_place_color(place, swapped, swapped_count, held_colors, colors_at, colors_count, color_format);
        if (tile_pixels) tile_pixels[start + (row * width) + column] = color;
        else image_pixels[start + (row * width) + column] = (int16_t)color;
      }
    }
  }
  free(places);
}

/* SpriteLines.tile_pose_places: a tile pose's +count+ pieces (three numbers each: across, down,
 * tile) as rg_screen_read_image_pieces takes them, each 8 wide and +tall+ high. Where +tall+ is 16
 * a tile with the next tile of the set right under it, or the one before over it, is one piece
 * whose upper tile is even (SpritePieces.paired_tiles). */
static int32_t *tile_pose_listed_pieces(const int32_t *pieces, int32_t count, int32_t tall) {
  int32_t *list = malloc((size_t)(1 + (4 * count)) * sizeof *list);
  char *taken = calloc((size_t)(count > 0 ? count : 1), 1);
  if (!list || !taken) rg_fault("there is no room to list a pose's %d pieces", (int)count);
  list[0] = 0;
  for (int32_t p = 0; p < count; p++) {
    if (taken[p]) continue;
    int32_t dx = pieces[3 * p], dy = pieces[(3 * p) + 1], tile = pieces[(3 * p) + 2];
    if (tall == 16) {
      int32_t under = -1, over = -1;
      for (int32_t o = p + 1; o < count && under < 0; o++)
        if (!taken[o] && pieces[3 * o] == dx && pieces[(3 * o) + 1] == dy + 8 && pieces[(3 * o) + 2] == tile + 1) under = o;
      for (int32_t o = p + 1; o < count && under < 0 && over < 0; o++)
        if (!taken[o] && pieces[3 * o] == dx && pieces[(3 * o) + 1] == dy - 8 && pieces[(3 * o) + 2] == tile - 1) over = o;
      int32_t top = under >= 0 ? tile : tile - 1;
      if ((under >= 0 || over >= 0) && top % 2 == 0) {
        taken[under >= 0 ? under : over] = 1;
        if (over >= 0) dy -= 8;
      }
    }
    pose_piece_entry(list, dx, dy, 8, tall);
  }
  free(taken);
  return list;
}

void rg_start_file_fill_tile_pose(int32_t *pieces, const int32_t *rules) {
  int32_t entry_at = rules[0], records_at = rules[1], origin_x = rules[2], origin_y = rules[3], first_tile = rules[4];
  int32_t tile_count = rules[5], width = rules[6], height = rules[7], room = rules[8];
  int32_t first = 0, count = start_file_frame_pieces(entry_at, records_at, &first), kept = 0;
  for (int32_t piece = 0; piece < count; piece++) {
    int32_t at = first + (piece * RG_FRAME_PIECE_BYTES);
    int32_t left = origin_x + (int16_t)start_file_number(at + RG_PIECE_X_AT, 2, 0);
    int32_t top = origin_y + (int16_t)start_file_number(at + RG_PIECE_Y_AT, 2, 0);
    int32_t tile = (int32_t)start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
    int32_t column_step = (int32_t)start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
    int32_t row_step = (int32_t)start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
    int32_t columns = start_file[at + RG_PIECE_COLUMNS_AT], rows = start_file[at + RG_PIECE_ROWS_AT];
    int32_t turned = start_file[at + RG_PIECE_TURNS_AT] & (RG_PIECE_MIRRORED | RG_PIECE_UPSIDE_DOWN);
    for (int32_t row = 0; row < rows; row++) {
      for (int32_t column = 0; column < columns; column++) {
        int32_t dx = left + (column * RG_FILL_TILE_SIDE), dy = top + (row * RG_FILL_TILE_SIDE);
        int32_t shown = tile + (column * column_step) + (row * row_step) - first_tile;
        if (turned || dx < 0 || dy < 0 || dx % RG_FILL_TILE_SIDE || dy % RG_FILL_TILE_SIDE || dx + RG_FILL_TILE_SIDE > width ||
            dy + RG_FILL_TILE_SIDE > height || shown < 0 || shown >= tile_count || kept >= room)
          continue;
        int32_t taken = 0;
        for (int32_t before = 0; before < kept; before++)
          if (pieces[3 * before] == dx && pieces[(3 * before) + 1] == dy) taken = 1;
        if (taken) continue;
        pieces[3 * kept] = dx;
        pieces[(3 * kept) + 1] = dy;
        pieces[(3 * kept) + 2] = shown;
        kept++;
      }
    }
  }
  int32_t tall = rules[9], images = rules[10];
  if (tall > 0 && images > 0) {
    /* Listed once and kept for the game's life, shared by every image showing the pose. */
    const int32_t *listed = tile_pose_listed_pieces(pieces, kept, tall);
    for (int32_t image = 0; image < images; image++) rg_screen_read_image_pieces(rules[11 + image], listed);
  }
  for (; kept < room; kept++) {
    pieces[3 * kept] = 0;
    pieces[(3 * kept) + 1] = 0;
    pieces[(3 * kept) + 2] = -1;
  }
}

void rg_start_file_put_tile_pixels(int32_t total, int32_t start, int32_t count, const uint16_t *pixels) {
  memcpy(rg_screen_tile_pixels_to_fill(total) + start, pixels, (size_t)count * sizeof *pixels);
}

/* Where the tile +down+ and +along+ of map cell +cell+ is among the places of a background's map
 * read from the file: a cell is +side+ tiles square, +across+ cells to a row. */
static int32_t start_file_map_place(int32_t cell, int32_t down, int32_t along, int32_t across, int32_t side) {
  return ((((cell / across) * side) + down) * across * side) + ((cell % across) * side) + along;
}

/* The tiles as drawn of each background read from the file (rg_start_file_fill_background), by the
 * number the runtime knows the background by: a record each, as rg_runtime.h says. Kept for the
 * game's life, and grown as the file is read, so they cost what the maps name and not what they
 * could. */
static uint32_t **drawn_tiles;
static int32_t *drawn_counts, *drawn_rooms;
static int32_t drawn_backgrounds;

const uint32_t *rg_drawn_tiles(int32_t background) { return background < drawn_backgrounds ? drawn_tiles[background] : NULL; }

/* +record+ kept as the next tile as drawn of +background+; gives back its number among them. */
static int32_t add_drawn_tile(int32_t background, uint32_t record) {
  if (background >= drawn_backgrounds) {
    int32_t more = background + 1;
    drawn_tiles = realloc(drawn_tiles, (size_t)more * sizeof *drawn_tiles);
    drawn_counts = realloc(drawn_counts, (size_t)more * sizeof *drawn_counts);
    drawn_rooms = realloc(drawn_rooms, (size_t)more * sizeof *drawn_rooms);
    if (!drawn_tiles || !drawn_counts || !drawn_rooms) rg_fault("there is no room to read the map of a background from the file");
    for (int32_t at = drawn_backgrounds; at < more; at++) {
      drawn_tiles[at] = NULL;
      drawn_counts[at] = drawn_rooms[at] = 0;
    }
    drawn_backgrounds = more;
  }
  if (drawn_counts[background] == drawn_rooms[background]) {
    drawn_rooms[background] = drawn_rooms[background] ? drawn_rooms[background] * 2 : 256;
    drawn_tiles[background] = realloc(drawn_tiles[background], (size_t)drawn_rooms[background] * sizeof **drawn_tiles);
    if (!drawn_tiles[background]) rg_fault("there is no room to read the map of a background from the file");
  }
  drawn_tiles[background][drawn_counts[background]] = record;
  return drawn_counts[background]++;
}

/* The tiles of the cells a slot told such a background, drawn from one list it follows (the maps'
 * cells are drawn through their banks' tables, which the build names). */
void rg_start_file_fill_followed_tiles(int32_t *followed, const int32_t *rules, int32_t banks) {
  int32_t map_high_byte_first = rules[6], bank_at = rules[10], bank_bits = rules[11], bank_count = rules[16], cell_bytes = rules[20];
  int32_t count = followed[2];
  int32_t told_at = rules[21], told_count = rules[22], told_first = rules[23];
  for (int32_t told = 0; told < told_count; told++) {
    uint32_t word = start_file_number(told_at + (told * cell_bytes), cell_bytes, map_high_byte_first);
    int32_t bank = (int32_t)((word >> bank_at) & ((1u << bank_bits) - 1u));
    if (bank < bank_count && bank <= 30 && ((banks >> bank) & 1)) followed[3 + count++] = told_first + told;
  }
  followed[2] = count;
}

/* One tile of a cell of such a background (rg_start_file_fill_moving_cells): the tile +down+ and
 * +along+ of the cell +word+, shown as the run's tile for its bank and turn where it is one that
 * takes turns, in the background's tile +slot+, and that run marked in +pointed+. */
static void start_file_mark_moving_tile(int32_t *painted, const int32_t *rules, const int32_t *moving, int32_t *pointed,
                                        uint32_t word, int32_t down, int32_t along, int32_t slot) {
  int32_t side = rules[5], tile_bits = rules[7], mirror_bit = rules[8], flip_bit = rules[9], bank_at = rules[10];
  int32_t bank_bits = rules[11], row_tiles = rules[12], bank_count = rules[16];
  int32_t start = moving[0], count = moving[1], entry = 1 + (bank_count * 8);
  int32_t first_tile = (int32_t)(word & ((1u << tile_bits) - 1u));
  int32_t mirrored = (int32_t)((word >> mirror_bit) & 1u), upside_down = (int32_t)((word >> flip_bit) & 1u);
  int32_t bank = (int32_t)((word >> bank_at) & ((1u << bank_bits) - 1u));
  if (bank >= bank_count) return;
  int32_t tile = first_tile + ((upside_down ? side - 1 - down : down) * row_tiles) + (mirrored ? side - 1 - along : along);
  for (int32_t which = 0; which < count; which++) {
    const int32_t *each = moving + 2 + (which * entry);
    if (each[0] != tile) continue;
    const int32_t *shown = each + 1 + ((((bank * 4) + mirrored + (2 * upside_down))) * 2);
    painted[start + (2 * slot)] = shown[0];
    painted[start + (2 * slot) + 1] = shown[1];
    pointed[shown[0]] = 1;
    return;
  }
}

/* The cells a slot told such a background naming a tile that takes turns (the maps' cells are
 * tiles as drawn of their own, rg_start_file_fill_background). */
void rg_start_file_fill_moving_cells(int32_t *painted, const int32_t *rules, const int32_t *moving, int32_t *pointed) {
  int32_t map_high_byte_first = rules[6], cell_bytes = rules[20], told_at = rules[21], told_count = rules[22], told_first = rules[23];
  for (int32_t told = 0; told < told_count; told++)
    start_file_mark_moving_tile(painted, rules, moving, pointed,
                                start_file_number(told_at + (told * cell_bytes), cell_bytes, map_high_byte_first), 0, 0, told_first + told);
}

/* The cells a slot told such a background marked in front of the sprites (the maps' cells keep
 * their marks in their tiles as drawn, rg_start_file_fill_background). */
void rg_start_file_fill_front_tiles(uint8_t *front, const int32_t *rules, int32_t start, int32_t front_bit) {
  int32_t map_high_byte_first = rules[6], cell_bytes = rules[20], told_at = rules[21], told_count = rules[22], told_first = rules[23];
  for (int32_t told = 0; told < told_count; told++) {
    uint32_t word = start_file_number(told_at + (told * cell_bytes), cell_bytes, map_high_byte_first);
    front[start + told_first + told] = (uint8_t)((word >> front_bit) & 1u);
  }
}

void rg_start_file_fill_painted_tiles(uint8_t *table, int32_t tiles, const int32_t *rules) {
  const int32_t *turns = rules + RG_TILE_FORMAT_NUMBERS;
  for (int32_t tile = 0; tile < tiles; tile++) {
    int32_t at = turns[2 * tile], turn = turns[(2 * tile) + 1];
    for (int32_t row = 0; row < RG_FILL_TILE_SIDE; row++) {
      for (int32_t column = 0; column < RG_FILL_TILE_SIDE; column += 2) {
        int32_t from_row = (turn & RG_TURN_UPSIDE_DOWN) ? RG_FILL_TILE_SIDE - 1 - row : row;
        int32_t near = (turn & RG_TURN_MIRRORED) ? RG_FILL_TILE_SIDE - 1 - column : column;
        int32_t far = (turn & RG_TURN_MIRRORED) ? RG_FILL_TILE_SIDE - 2 - column : column + 1;
        int32_t left = start_file_place(at, rules, 1, from_row, near) & 0xF, right = start_file_place(at, rules, 1, from_row, far) & 0xF;
        table[(tile * 32) + (row * 4) + (column / 2)] = (uint8_t)(left | (right << 4));
      }
    }
  }
}

/* One tile of a cell of a background read from the file (rg_start_file_fill_background): the tile
 * +down+ and +along+ of the cell +word+, painted into tile +slot+ of each set of the background's
 * tiles. */
static void start_file_paint_cell_tile(const int32_t *rules, uint16_t *pixels, uint32_t word, int32_t down, int32_t along,
                                       int32_t slot) {
  int32_t start = rules[1], side = rules[5];
  int32_t tile_bits = rules[7], mirror_bit = rules[8], flip_bit = rules[9];
  int32_t bank_at = rules[10], bank_bits = rules[11], row_tiles = rules[12], tiles_at = rules[13], tile_count = rules[14];
  int32_t colors_at = rules[15], bank_count = rules[16], bank_size = rules[17], sets = rules[18], set_tiles = rules[24];
  int32_t solid = rules[27] & RG_FILL_FIRST_COLOR_SOLID;
  const int32_t *tile_format = rules + RG_FILL_BACKGROUND_HEADER_NUMBERS;
  const int32_t *color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const int32_t *lists = color_format + RG_COLOR_FORMAT_NUMBERS;
  int32_t first_tile = (int32_t)(word & ((1u << tile_bits) - 1u));
  int32_t mirrored = (int32_t)((word >> mirror_bit) & 1u), upside_down = (int32_t)((word >> flip_bit) & 1u);
  int32_t bank = (int32_t)((word >> bank_at) & ((1u << bank_bits) - 1u));
  int32_t tile = first_tile + ((upside_down ? side - 1 - down : down) * row_tiles) + (mirrored ? side - 1 - along : along);
  int32_t places[RG_FILL_TILE_PIXELS];
  for (int32_t at = 0; at < RG_FILL_TILE_PIXELS; at++) {
    int32_t row = at / RG_FILL_TILE_SIDE, column = at % RG_FILL_TILE_SIDE;
    places[at] = tile < tile_count ? start_file_place(tiles_at + (tile * tile_format[RG_TILE_BYTES_AT]), tile_format, 1,
                                                      upside_down ? RG_FILL_TILE_SIDE - 1 - row : row,
                                                      mirrored ? RG_FILL_TILE_SIDE - 1 - column : column)
                                   : 0;
  }
  for (int32_t set = 0; set < sets; set++) {
    const int32_t *list = lists + ((((set * bank_count) + bank) * (1 + bank_size)));
    uint16_t *drawn = pixels + start + (((set * set_tiles) + slot) * RG_FILL_TILE_PIXELS);
    for (int32_t at = 0; at < RG_FILL_TILE_PIXELS; at++) {
      uint16_t color = 0;
      if (places[at] == 0 && !solid) color = 0xFFFFu;
      else if (bank >= bank_count) color = 0;
      else if (list[0] < 0) color = (uint16_t)list[1 + places[at]];
      else if (list[0] < bank_count) color = start_file_color(colors_at + (list[0] * bank_size * 2), color_format, places[at]);
      drawn[at] = color;
    }
  }
}

/* The number a tile as drawn is known by in its pool (rg_start_file_fill_background): the tile
 * +down+ and +along+ of the cell +word+, its bank, its turn and its mark for being in front. A tile
 * past the file's tiles is one number whatever else, since it draws nothing, and a bank past the
 * colours is one more bank, since every such bank draws colour 0. The numbers run from 0 to
 * start_file_tile_keys(rules) - 1. */
static int64_t start_file_tile_key(const int32_t *rules, uint32_t word, int32_t down, int32_t along) {
  int32_t side = rules[5], tile_bits = rules[7], mirror_bit = rules[8], flip_bit = rules[9], bank_at = rules[10];
  int32_t bank_bits = rules[11], row_tiles = rules[12], tile_count = rules[14], bank_count = rules[16], front_bit = rules[29];
  /* A bit past a cell of four bytes is never set; C cannot shift a number by all its bits. */
  int32_t mirrored = mirror_bit < 32 ? (int32_t)((word >> mirror_bit) & 1u) : 0;
  int32_t upside_down = flip_bit < 32 ? (int32_t)((word >> flip_bit) & 1u) : 0;
  int32_t in_front = front_bit < 32 ? (int32_t)((word >> front_bit) & 1u) : 0;
  int64_t bank = (int64_t)((word >> bank_at) & ((1u << bank_bits) - 1u));
  int64_t tile = (int64_t)(word & ((1u << tile_bits) - 1u)) + ((upside_down ? side - 1 - down : down) * row_tiles) +
                 (mirrored ? side - 1 - along : along);
  int64_t banks = (int64_t)bank_count + 1;
  if (tile >= tile_count) return (int64_t)tile_count * banks * 8;
  if (bank > bank_count) bank = bank_count;
  return ((((tile * banks) + bank) * 2 + mirrored) * 2 + upside_down) * 2 + in_front;
}

static int64_t start_file_tile_keys(const int32_t *rules) { return ((int64_t)rules[14] * ((int64_t)rules[16] + 1) * 8) + 1; }

/* The slot's tiles as places, and the tables of colours of every bank in every set of colours, of
 * the pool whose first map's rules are +rules+ (rg_start_file_fill_background). A table's first
 * place is see-through; a bank past the colours draws its other places in colour 0. */
static void start_file_fill_pool_art(const int32_t *rules, uint16_t *pixels) {
  int32_t start = rules[1], tiles_at = rules[13], tile_count = rules[14], colors_at = rules[15], bank_count = rules[16];
  int32_t bank_size = rules[17], sets = rules[18], held = rules[19], set_tiles = rules[24], places = rules[26], tiles_per_bank = rules[31];
  int32_t solid = rules[27] & RG_FILL_FIRST_COLOR_SOLID;
  const int32_t *tile_format = rules + RG_FILL_BACKGROUND_HEADER_NUMBERS;
  const int32_t *color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const int32_t *lists = color_format + RG_COLOR_FORMAT_NUMBERS;
  for (int32_t tile = 0; tile < tile_count; tile++)
    for (int32_t at = 0; at < RG_FILL_TILE_PIXELS; at++)
      pixels[places + (tile * RG_FILL_TILE_PIXELS) + at] =
          (uint16_t)start_file_place(tiles_at + (tile * tile_format[RG_TILE_BYTES_AT]), tile_format, 1, at / RG_FILL_TILE_SIDE,
                                     at % RG_FILL_TILE_SIDE);
  for (int32_t set = 0; set < sets; set++)
    for (int32_t bank = 0; bank <= bank_count; bank++) {
      const int32_t *list = lists + ((((set * bank_count) + bank) * (1 + bank_size)));
      uint16_t *table = pixels + start + (((set * set_tiles) + held + (bank * tiles_per_bank)) * RG_FILL_TILE_PIXELS);
      for (int32_t place = 0; place < bank_size; place++) {
        uint16_t color = 0;
        if (place == 0 && !solid) color = 0xFFFFu;
        else if (bank >= bank_count) color = 0;
        else if (list[0] < 0) color = (uint16_t)list[1 + place];
        else if (list[0] < bank_count) color = start_file_color(colors_at + (list[0] * bank_size * 2), color_format, place);
        table[place] = color;
      }
    }
}

/* The cell of the map that shows the tile +down+ and +along+ of the cell +word+: RG_CELL_EMPTY for a
 * tile past the file's, which draws nothing; for a tile that takes turns (+moving+, as
 * rg_start_file_fill_moving_cells reads it) a tile as drawn showing its run's tile for its bank and
 * turn, that run marked in +pointed+; and otherwise a tile as drawn naming its tile of places, its
 * bank's table and its turn. */
static int32_t start_file_drawn_cell(const int32_t *rules, const int32_t *moving, int32_t *pointed, uint32_t word, int32_t down,
                                     int32_t along) {
  int32_t side = rules[5], tile_bits = rules[7], mirror_bit = rules[8], flip_bit = rules[9], bank_at = rules[10];
  int32_t bank_bits = rules[11], row_tiles = rules[12], tile_count = rules[14], bank_count = rules[16], held = rules[19];
  int32_t set_tiles = rules[24], front_bit = rules[29], background = rules[30], tiles_per_bank = rules[31];
  int32_t first_place = rules[32], first_table = rules[33];
  uint32_t mirrored = mirror_bit < 32 ? (word >> mirror_bit) & 1u : 0u;
  uint32_t upside_down = flip_bit < 32 ? (word >> flip_bit) & 1u : 0u;
  uint32_t in_front = front_bit < 32 ? (word >> front_bit) & 1u : 0u;
  int32_t bank = (int32_t)((word >> bank_at) & ((1u << bank_bits) - 1u));
  int32_t tile = (int32_t)(word & ((1u << tile_bits) - 1u)) + ((upside_down ? side - 1 - down : down) * row_tiles) +
                 (mirrored ? side - 1 - along : along);
  if (tile >= tile_count) return RG_FILL_CELL_EMPTY;
  uint32_t record = 0;
  int32_t entry = 1 + (bank_count * 8);
  for (int32_t which = 0; bank < bank_count && which < moving[1] && !record; which++) {
    const int32_t *each = moving + 2 + (which * entry);
    if (each[0] != tile) continue;
    const int32_t *shown = each + 1 + ((((bank * 4) + (int32_t)mirrored + (2 * (int32_t)upside_down))) * 2);
    pointed[shown[0]] = 1;
    record = RG_DRAWN_RUN | (uint32_t)shown[0] | ((uint32_t)shown[1] << RG_DRAWN_TABLE_SHIFT);
  }
  if (!record) {
    int32_t table = held - first_table + ((bank > bank_count ? bank_count : bank) * tiles_per_bank);
    record = (uint32_t)(first_place + tile) | ((uint32_t)table << RG_DRAWN_TABLE_SHIFT) | (mirrored ? RG_DRAWN_MIRRORED : 0u) |
             (upside_down ? RG_DRAWN_UPSIDE_DOWN : 0u);
  }
  if (in_front) record |= RG_DRAWN_IN_FRONT;
  int32_t number = set_tiles + add_drawn_tile(background, record);
  /* Which tiles as drawn the map names is in the player's file, which the build never reads, so
   * only here can a map naming more than a cell can number be found
   * (Builder::PackBackgrounds#refuse_oversized_map_at_start!). */
  if (number > RG_MOST_DRAWN_CELL)
    rg_fault("a background read from the data pack names more different tiles than this build can draw (%d at most). "
             "To fix this, build the game all-in-one", (int)(RG_MOST_DRAWN_CELL - set_tiles));
  return number;
}

/* Which cell each tile as drawn of the pool reading now was given, two more than it (0 for none
 * yet), by start_file_tile_key, from the pool's first map to its last. */
static int32_t *pool_tiles;

void rg_start_file_fill_background(const int32_t *rules, int16_t *map_cells, const int32_t *moving, int32_t *pointed) {
  int32_t total = rules[0], map_at = rules[2], cells = rules[3], across = rules[4], side = rules[5];
  int32_t map_high_byte_first = rules[6], cell_bytes = rules[20];
  int32_t told_at = rules[21], told_count = rules[22], told_first = rules[23];
  int32_t cells_at = rules[25], starts_pool = rules[27] & RG_FILL_STARTS_POOL, ends_pool = rules[28];
  uint16_t *pixels = rg_screen_tile_pixels_to_fill(total);
  if (starts_pool) {
    free(pool_tiles);
    pool_tiles = calloc((size_t)start_file_tile_keys(rules), sizeof *pool_tiles);
    if (!pool_tiles) rg_fault("there is no room to read the map of a background from the file");
    start_file_fill_pool_art(rules, pixels);
  }
  for (int32_t cell = 0; cell < cells; cell++) {
    uint32_t word = start_file_number(map_at + (cell * cell_bytes), cell_bytes, map_high_byte_first);
    for (int32_t down = 0; down < side; down++)
      for (int32_t along = 0; along < side; along++) {
        int64_t key = start_file_tile_key(rules, word, down, along);
        if (!pool_tiles[key]) pool_tiles[key] = start_file_drawn_cell(rules, moving, pointed, word, down, along) + 2;
        map_cells[cells_at + start_file_map_place(cell, down, along, across, side)] = (int16_t)(pool_tiles[key] - 2);
      }
  }
  if (ends_pool) {
    free(pool_tiles);
    pool_tiles = NULL;
  }
  for (int32_t told = 0; told < told_count; told++)
    start_file_paint_cell_tile(rules, pixels, start_file_number(told_at + (told * cell_bytes), cell_bytes, map_high_byte_first),
                               0, 0, told_first + told);
}
