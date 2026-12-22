/*
 * Everything the game asks of the machine it runs on that is not the picture, the sound or the
 * save memory (the native runtime's rg_runtime.c): the buttons, the timers, the end of a frame,
 * and stopping.
 *
 * The game never names a page, a canvas or a file. It calls these, and the driver that started it
 * answers what only a driver can: rg_headless.js, which node runs and prints from, or rg_page.js,
 * which draws to a canvas. A driver sets rg_active_driver to an object with these:
 *
 *   halted()                   the game stopped on purpose (`halt`)
 *   dump_variable(name, value) one variable, for the driver to print if it prints
 *   dump_list(list)            one list, the same way
 *   sound_logged(line)         one line of the sound log, as it happens
 *
 * and plays the game by calling rg_game_pass for one frame after another (see Printer).
 */

let rg_active_driver = null;

/* The game stopped, on purpose or because it went wrong. Thrown rather than returned, so it
 * comes out of however deep in the game's routines it happened, and the driver catches it. */
class RgStopped extends Error {
  constructor(message, went_wrong) {
    super(message);
    this.went_wrong = went_wrong;
  }
}

/* The game did something the interpreter refuses: says so in +message+ and stops. A driver with
 * no window ends with RG_GAME_WENT_WRONG, so whoever started it can tell the game going wrong from
 * the program failing in its own right. */
const RG_GAME_WENT_WRONG = 3;
function rg_fault(message) { throw new RgStopped(message, true); }

/* The game stops with +message+, the words the build kept for it (IR::Nodes::Stop). */
function rg_stop(message, ...numbers) {
  let next = 0;
  rg_fault(message.replace(/\u0001/g, () => String(numbers[next++])));
}

/* The game stopped on purpose (`halt`), which stops the motor too. Never comes back. */
function rg_halt() {
  rumble_left = 0;
  motor_on = 0;
  throw new RgStopped("halt", false);
}

/* --- the motor (Reference#exec_rumble, #step_motor) --- */

/* The cartridge's motor, kept as the native runtime keeps it (rg_runtime.c says how a pattern is
 * read), on a console whose cartridge carries one. A web page shakes no gamepad yet. */
let rumble_left = 0, rumble_bits = 0, motor_on = 0;

function rg_rumble(frames, pattern) {
  if (!RG_CONSOLE_RUMBLES) return;
  rumble_left = Math.min(Math.max(frames, 0), 0xFFFF);
  rumble_bits = pattern & 0xFF;
}

function rg_motor_frame() {
  if (rumble_left <= 0) {
    motor_on = 0;
    return;
  }
  rumble_bits = ((rumble_bits >> 1) | (rumble_bits << 7)) & 0xFF;
  motor_on = rumble_bits & 1;
  rumble_left--;
}

function rg_motor_on() { return motor_on; }

/* --- the state image (rg_state.js) --- */

/* A typed array of numbers as a field, written as it stands or filled from the image. */
function rg_runtime_visit_array(name, array) {
  const values = Array.from(array);
  rg_state_numbers(name, values);
  array.set(values);
}

/* Every timer as five numbers: started, running, its rate, its frames a second, and how far it has
 * ticked. Then the order they were first started in: how many, and the timers' numbers (-1 for none). */
function rg_runtime_visit_timers() {
  const values = [];
  for (const timer of rg_timers) {
    values.push(timer.started, timer.running, timer.ticks_a_second, timer.frames_a_second, timer.parts);
  }
  rg_state_numbers("runtime.timers", values);
  for (let i = 0; i < RG_MAX_TIMERS; i++) {
    const [started, running, ticks_a_second, frames_a_second, parts] = values.slice(i * 5, i * 5 + 5);
    rg_timers[i] = { started, running, ticks_a_second, frames_a_second, parts };
  }
  const order = [rg_timers_started.length];
  for (let i = 0; i < RG_MAX_TIMERS; i++) order.push(i < rg_timers_started.length ? rg_timers_started[i] : -1);
  rg_state_numbers("runtime.timers.order", order);
  rg_timers_started.length = order[0];
  for (let i = 0; i < order[0]; i++) rg_timers_started[i] = order[i + 1];
  const walk = [rg_walk_place, rg_walk_ticks_left, rg_handler_state, rg_frame_end_pending];
  rg_state_numbers("runtime.timers.walk", walk);
  [rg_walk_place, rg_walk_ticks_left, rg_handler_state, rg_frame_end_pending] = walk;
}

/* The runtime's own fields, in Computer::StateFields's order. */
function rg_runtime_visit_state() {
  rg_runtime_visit_array("runtime.buttons.held", rg_buttons_held);
  rg_runtime_visit_array("runtime.buttons.seen", rg_buttons_seen);
  rg_runtime_visit_array("runtime.buttons.pressed", rg_buttons_pressed);
  rg_connected = rg_state_number("runtime.players.connected", rg_connected);
  rg_runtime_visit_timers();
  const clock = [rg_clock_present, rg_clock_set, rg_clock_counts_frames, rg_clock_seconds, rg_clock_ticks,
                 rg_clock_days_kept, rg_clock_seconds_kept];
  rg_state_numbers("runtime.clock", clock);
  [rg_clock_present, rg_clock_set, rg_clock_counts_frames, rg_clock_seconds, rg_clock_ticks,
   rg_clock_days_kept, rg_clock_seconds_kept] = clock;
  const motor = [rumble_left, rumble_bits, motor_on];
  rg_state_numbers("runtime.motor", motor);
  [rumble_left, rumble_bits, motor_on] = motor;
}

/* --- tables --- */

/* A table of the game's numbers, written into the file as base64 (see Printer#print_const_array)
 * and made into a typed array of +Type+ when the script starts. JavaScript's own. A big game
 * carries millions of numbers — its maps, its pictures, its sound — and written as an array
 * literal each one is a piece of code for the browser to read and build, which runs a browser out
 * of memory before the game starts. A string is one piece however long it is. The bytes are
 * little-endian, read so on any machine; atob passes over the line breaks that keep the file
 * scrollable. */
function rg_table_from_base64(Type, text) {
  const raw = atob(text);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return rg_table_from_bytes(Type, bytes, 0, bytes.length / Type.BYTES_PER_ELEMENT);
}

/* +count+ numbers of +Type+ from +bytes+ (a Uint8Array), starting +at+ that many bytes in: a table
 * written as base64, or one of the tables in a game's data file (see JS::Printer#data_file). */
function rg_table_from_bytes(Type, bytes, at, count) {
  const view = new DataView(bytes.buffer, bytes.byteOffset + at, count * Type.BYTES_PER_ELEMENT);
  const read = { Int8Array: "getInt8", Uint8Array: "getUint8", Int16Array: "getInt16", Uint16Array: "getUint16",
                 Int32Array: "getInt32" }[Type.name];
  const table = new Type(count);
  for (let i = 0; i < count; i++) table[i] = view[read](i * Type.BYTES_PER_ELEMENT, true);
  return table;
}

/* --- buttons --- */

/* Each player's buttons, a number each, the first player's first (IR::Buttons.masks), a bit a
 * button in IR::Buttons::NAMES's order. RG_ONE_PLAYERS_BUTTONS, written ahead of the runtime
 * (Computer::ConsoleNumbers), has every button's bit set. The lists are as long as the most
 * players any build reads; only the first +rg_connected+ can hold anything, and a player past
 * them holds nothing. */
const rg_buttons_held = new Int32Array(RG_MOST_PLAYERS);    /* buttons down now */
const rg_buttons_seen = new Int32Array(RG_MOST_PLAYERS);    /* ...and at the last frame boundary, to tell a press from a hold */
const rg_buttons_pressed = new Int32Array(RG_MOST_PLAYERS); /* buttons that went down at the last frame boundary */
const rg_buttons_pulls = new Int32Array(RG_MOST_PLAYERS);   /* how far the triggers are part pulled, above the buttons' bits (IR::Buttons.pull_shift) */
let rg_connected = 1; /* players connected: never fewer than the driver has said */

/* +masks+, one number for each player a driver reports is connected, as held now. A player stays
 * connected once a driver has reported it, and one it leaves out holds nothing. */
function rg_hold_players(masks) {
  const count = masks.length > RG_MOST_PLAYERS ? RG_MOST_PLAYERS : masks.length;
  if (count > rg_connected) rg_connected = count;
  for (let player = 0; player < RG_MOST_PLAYERS; player++) {
    rg_buttons_held[player] = player < count ? (masks[player] | 0) & RG_ONE_PLAYERS_BUTTONS : 0;
    rg_buttons_pulls[player] = player < count ? (masks[player] | 0) & ~RG_ONE_PLAYERS_BUTTONS : 0;
  }
}

/* A driver reports which buttons are down at every frame boundary. A button counts as pressed on the
 * one frame it goes down, however long it is then held. */
function rg_players_read(masks) {
  rg_hold_players(masks);
  for (let player = 0; player < RG_MOST_PLAYERS; player++) {
    rg_buttons_pressed[player] = rg_buttons_held[player] & ~rg_buttons_seen[player];
    rg_buttons_seen[player] = rg_buttons_held[player];
  }
}

/* Down before the first frame boundary and not yet seen there, so the first boundary still finds
 * them going down. */
function rg_players_held_from_power_on(masks) { rg_hold_players(masks); }

/* A button's bit in +buttons+, or any of the first player's for -1. */
function rg_button_down(buttons, button) {
  if (button < 0) return (buttons & RG_ONE_PLAYERS_BUTTONS) !== 0 ? 1 : 0;
  return (buttons >> button) & 1;
}

function rg_held(button) { return rg_button_down(rg_buttons_held[0], button); }
function rg_pressed(button) { return rg_button_down(rg_buttons_pressed[0], button); }

/* Whether any of the buttons in +mask+ is down for +player+ (1 and up), or for any connected
 * player for 0, for a test that names a player. */
function rg_down_by(buttons, player, mask) {
  if (player === 0) {
    for (let each = 0; each < rg_connected; each++)
      if ((buttons[each] & mask) !== 0) return 1;
    return 0;
  }
  if (player < 1 || player > RG_MOST_PLAYERS) return 0;
  return (buttons[player - 1] & mask) !== 0 ? 1 : 0;
}

function rg_held_by(player, mask) { return rg_down_by(rg_buttons_held, player, mask); }
function rg_pressed_by(player, mask) { return rg_down_by(rg_buttons_pressed, player, mask); }

/* How far a trigger is pulled: the part pull handed (seven bits from +shift+, nought for none), or
 * all or nothing as the button is held (rg_runtime.c's rg_pulled). */
function rg_pulled(button, shift, player) {
  if (player < 1 || player > RG_MOST_PLAYERS) return 0;
  const part = (rg_buttons_pulls[player - 1] >>> shift) & ((1 << RG_PULL_BITS) - 1);
  if (part !== 0) return part;
  return rg_button_down(rg_buttons_held[player - 1], button) ? 100 : 0;
}

/* How many players are connected now. */
function rg_players_connected() { return rg_connected; }

/* Which player the person at this machine is, and the seed machines in one match share for the game's
 * random numbers: the first player and nought until a match sets them (rg_lockstep.js, a driver). */
let rg_local_player_number = 1;
let rg_match_seed_number = 0;
function rg_local_player() { return rg_local_player_number; }
function rg_match_seed() { return rg_match_seed_number; }

/* --- the end of a frame --- */

/* The frame the game drew has ended; the game then gives back 1 from rg_game_pass, and the driver
 * takes the frame. */
function rg_wait_vblank() { rg_screen_frame_ended(); }

/* A routine the runtime asked for an answer cannot wait for a frame: the answer is wanted now. */
function rg_wait_vblank_while_answering() {
  rg_fault("the game waited for the screen while working out an answer the picture or a timer asked for");
}

/* Calls a routine picked out of an array of them. */
function rg_call_routine(routine) { routine(); }

/* --- timers (Reference @timers) --- */

const RG_MAX_TIMERS = 32;

/* One timer: whether it has ever been started, whether it is running, its rate, and how far it has
 * ticked since it was last started, in frames_a_second-ths of a tick — whole numbers, as the
 * interpreter keeps them (Reference#accrue_timer), so the two cross a whole tick on the same frame.
 * A JavaScript number holds a whole number exactly far past any count a game reaches, and the
 * division below is then exact too. */
const rg_timers = [];
/* All noughts until started, as C's start: nothing works out a timer's ticks before it is. */
for (let i = 0; i < RG_MAX_TIMERS; i++) rg_timers.push({ started: 0, running: 0, ticks_a_second: 0, frames_a_second: 0, parts: 0 });
function rg_timer_whole_ticks(timer) { return Math.floor(timer.parts / timer.frames_a_second); }
/* The timers in the order each was first started, which is the order the interpreter walks them. */
const rg_timers_started = [];
let rg_timer_now_ticking = -1;

function rg_fault_unless_timer(timer) {
  if (timer < 0 || timer >= RG_MAX_TIMERS) rg_fault(`timer number ${timer} is not one of the ${RG_MAX_TIMERS} there is room for`);
}

function rg_timer_start(timer, ticks_a_second, frames_a_second) {
  rg_fault_unless_timer(timer);
  if (!rg_timers[timer].started) rg_timers_started.push(timer);
  rg_timers[timer] = { started: 1, running: 1, ticks_a_second, frames_a_second, parts: 0 };
}

function rg_timer_stop(timer) {
  rg_fault_unless_timer(timer);
  rg_timers[timer].running = 0;
}

function rg_timer_ticks(timer) {
  rg_fault_unless_timer(timer);
  return rg_timers[timer].started ? rg_timer_whole_ticks(rg_timers[timer]) % 65536 : 0;
}

function rg_timer_ticking(timer) { return timer === rg_timer_now_ticking ? 1 : 0; }

/* A frame's worth of ticks more for +timer+ (Reference#accrue_timer), and how many whole ticks that
 * crossed, settled before the first handler runs. */
function rg_timer_ticks_crossed(timer) {
  const before = rg_timer_whole_ticks(timer);
  timer.parts += timer.ticks_a_second;
  return rg_timer_whole_ticks(timer) - before;
}

/* A handler that waits: runtime/rg_runtime.c says how a boundary's walk through the timers stops
 * where a handler waits and carries on later. The same numbers, and the same steps. */
const RG_HANDLER_NONE_STOPPED = 0, RG_HANDLER_STOPPED = 1, RG_HANDLER_WAIT_OVER = 2;
let rg_walk_place = 0;
let rg_walk_ticks_left = 0;
let rg_handler_state = RG_HANDLER_NONE_STOPPED;
let rg_handler_waited = 0;
let rg_frame_end_pending = 0;

function rg_timer_handler_waited(waited) { rg_handler_waited = waited; }
function rg_timer_handler_paused() { return rg_handler_state !== RG_HANDLER_NONE_STOPPED ? 1 : 0; }
function rg_frame_ends_late() { return rg_frame_end_pending; }

/* The boundary's walk through every running timer, from where it stopped: 1 when a handler stopped
 * to wait (marked RG_HANDLER_STOPPED), 0 when it is over. */
function rg_walk_timers() {
  rg_handler_state = RG_HANDLER_NONE_STOPPED;
  for (; rg_walk_place < rg_timers_started.length; rg_walk_place++) {
    const number = rg_timers_started[rg_walk_place];
    if (rg_walk_ticks_left === 0) {
      if (!rg_timers[number].running) continue;
      rg_walk_ticks_left = rg_timer_ticks_crossed(rg_timers[number]);
    }
    for (; rg_walk_ticks_left > 0; rg_walk_ticks_left--) {
      rg_timer_now_ticking = number;
      rg_handler_waited = 0;
      rg_game_timer_ticks();
      rg_timer_now_ticking = -1;
      if (rg_handler_waited) {
        rg_handler_state = RG_HANDLER_STOPPED;
        return 1;
      }
    }
  }
  rg_walk_place = 0;
  return 0;
}

/* The same at a boundary inside a stopped handler's wait: each handler run to its end. */
function rg_timers_frame_inside_wait() {
  for (const number of rg_timers_started) {
    const timer = rg_timers[number];
    if (!timer.running) continue;
    const crossed = rg_timer_ticks_crossed(timer);
    rg_timer_now_ticking = number;
    for (let tick = 0; tick < crossed; tick++) rg_game_timer_ticks();
    rg_timer_now_ticking = -1;
  }
}

/* The game's next pass: rg_game_main, or a stopped handler carried on once its wait's boundary is over. */
function rg_game_pass() {
  if (rg_handler_state === RG_HANDLER_NONE_STOPPED) return rg_game_main();
  if (rg_handler_state === RG_HANDLER_STOPPED) return 1;
  if (!rg_walk_timers()) rg_frame_end_pending = 1;
  return 1;
}

/* The end of the middle of Reference#advance_frame: the sound features' frame (rg_sound_frame: the
 * mix, the tune and every sounding note's shape, in the order it gives), and then the frame is counted, which moves a clock started at a test's moment. */
function rg_frame_ends() {
  rg_sound_frame();
  rg_motor_frame();
  rg_clock_frame();
}

/* The middle of Reference#advance_frame, in its order: the picture switched on, the timers tick,
 * then the frame ends (#rg_frame_ends) — or only as far as a handler that stopped, or only the end
 * of the frame its walk began. 1 where the handler stopped, and nothing is shown yet. */
function rg_frame_begins() {
  if (rg_frame_end_pending) {
    rg_frame_end_pending = 0;
    rg_frame_ends();
    return 0;
  }
  rg_screen_frame_started();
  if (rg_handler_state !== RG_HANDLER_NONE_STOPPED) {
    rg_timers_frame_inside_wait();
    rg_handler_state = RG_HANDLER_WAIT_OVER;
  } else if (rg_walk_timers()) {
    return 1;
  }
  rg_frame_ends();
  return 0;
}

/* --- the cartridge's clock (Reference#value_of_clock) --- */

/* The readings in IR::Clock::READINGS's order, which is the number the game asks by. Nothing ties
 * the two together but the JavaScript run of test_clock.rb, which reads every one of them. */
const RG_CLOCK_HOUR = 0, RG_CLOCK_MINUTE = 1, RG_CLOCK_SECOND = 2, RG_CLOCK_YEAR = 3, RG_CLOCK_MONTH = 4, RG_CLOCK_DAY = 5,
  RG_CLOCK_WEEKDAY = 6, RG_CLOCK_PRESENT = 7, RG_CLOCK_SET = 8;

const RG_SECONDS_A_DAY = 86400;

/* Whether there is a clock and it was set; whether it moves on a frame at each boundary rather
 * than being told the time; and the time now, as seconds from the start of 1970 and the console's
 * ticks into the next second. Every one a whole number well inside what a JavaScript number holds
 * exactly. */
let rg_clock_present = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0; /* a console whose clock is always there starts it, set, */
let rg_clock_set = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0;     /* at a moment of its own until a test names another */
let rg_clock_counts_frames = RG_CLOCK_ALWAYS_PRESENT ? 1 : 0;
let rg_clock_seconds = RG_CLOCK_ALWAYS_PRESENT ? RG_CLOCK_UNTOLD_SECONDS : 0;
let rg_clock_ticks = 0;

/* 1 January 2000, in days from the start of 1970: the day a clock that keeps no date reads as
 * starting on. */
const RG_UNDATED_FIRST_DAY = 10957;

/* The windowless driver starts the clock at a test's moment, and it moves on from there. A chip
 * that keeps no date (RG_CLOCK_KEEPS_DATE 0, the Color's; IR::Clock.undated) counts only the days
 * and the time of day since it started, taken as that many days on from 1 January 2000. */
function rg_clock_starts_at(seconds, ticks, set) {
  rg_clock_present = 1;
  rg_clock_set = set ? 1 : 0;
  rg_clock_counts_frames = 1;
  rg_clock_seconds = RG_CLOCK_KEEPS_DATE
    ? seconds
    : RG_UNDATED_FIRST_DAY * RG_SECONDS_A_DAY + (seconds - Math.floor(seconds / RG_SECONDS_A_DAY) * RG_SECONDS_A_DAY);
  rg_clock_ticks = ticks;
}

/* The days from the start of 1970 to a date, and back: the native runtime's calendar of plain
 * arithmetic, every fourth year a leap year, but not every hundredth, but every four hundredth.
 * Every division rounds down. Where C's own division cuts towards nothing, the numbers are never
 * below nothing and the two agree; where they can be (the era, the days, the weekday), rounding
 * down is what the C does too, so a moment before 1970 lands on the day it is in. */
function rg_days_from_date(year, month, day) {
  year -= month <= 2 ? 1 : 0;
  const era = Math.floor(year / 400);
  const year_of_era = year - era * 400;
  const day_of_year = Math.floor((153 * (month > 2 ? month - 3 : month + 9) + 2) / 5) + day - 1;
  const day_of_era = year_of_era * 365 + Math.floor(year_of_era / 4) - Math.floor(year_of_era / 100) + day_of_year;
  return era * 146097 + day_of_era - 719468;
}

function rg_date_from_days(days) {
  days += 719468;
  const era = Math.floor(days / 146097);
  const day_of_era = days - era * 146097;
  const year_of_era = Math.floor((day_of_era - Math.floor(day_of_era / 1460) + Math.floor(day_of_era / 36524) -
                                  Math.floor(day_of_era / 146096)) / 365);
  const day_of_year = day_of_era - (365 * year_of_era + Math.floor(year_of_era / 4) - Math.floor(year_of_era / 100));
  const from_march = Math.floor((5 * day_of_year + 2) / 153);
  const month = from_march < 10 ? from_march + 3 : from_march - 9;
  return { year: year_of_era + era * 400 + (month <= 2 ? 1 : 0), month, day: day_of_year - Math.floor((153 * from_march + 2) / 5) + 1 };
}

/* The page gives what the browser's own clock reads instead, its local time, as each frame of the
 * game starts. */
function rg_clock_reads(year, month, day, hour, minute, second) {
  rg_clock_present = 1;
  rg_clock_set = 1;
  rg_clock_counts_frames = 0;
  rg_clock_seconds = rg_days_from_date(year, month, day) * RG_SECONDS_A_DAY + hour * 3600 + minute * 60 + second;
  rg_clock_ticks = 0;
}

/* A frame of the console's later: as many of its clock's ticks as it takes to draw one, close to
 * a sixtieth of a second (the console's RG_CONSOLE_TICKS_A_FRAME and RG_CONSOLE_TICKS_A_SECOND,
 * written ahead of the runtime). */
function rg_clock_frame() {
  if (!rg_clock_counts_frames) return;
  rg_clock_ticks += RG_CONSOLE_TICKS_A_FRAME;
  rg_clock_seconds += Math.floor(rg_clock_ticks / RG_CONSOLE_TICKS_A_SECOND);
  rg_clock_ticks %= RG_CONSOLE_TICKS_A_SECOND;
}

/* A time the game set is added on: how far it is from the clock's own, in whole days and the
 * seconds left over (IR::Clock::OFFSET_DAYS), 0 and 0 in a game that never sets one. */
function rg_clock_reading(reading, offset_days, offset_seconds) {
  if (!rg_clock_present) return 0;
  if (reading === RG_CLOCK_PRESENT) return 1;
  if (!rg_clock_set) return 0;
  /* A chip that keeps no date reads as never set until the game sets a time on it. */
  if (!RG_CLOCK_KEEPS_DATE && offset_days === 0 && offset_seconds === 0) return 0;
  if (reading === RG_CLOCK_SET) return 1;

  const now = rg_clock_seconds + offset_days * RG_SECONDS_A_DAY + offset_seconds;
  const days = Math.floor(now / RG_SECONDS_A_DAY);
  const into_day = now - days * RG_SECONDS_A_DAY;
  const date = rg_date_from_days(days);
  switch (reading) {
  case RG_CLOCK_HOUR: return Math.floor(into_day / 3600);
  case RG_CLOCK_MINUTE: return Math.floor(into_day / 60) % 60;
  case RG_CLOCK_SECOND: return into_day % 60;
  case RG_CLOCK_YEAR: return date.year;
  case RG_CLOCK_MONTH: return date.month;
  case RG_CLOCK_DAY: return date.day;
  case RG_CLOCK_WEEKDAY: return days + 4 - Math.floor((days + 4) / 7) * 7; /* 1 January 1970 was a Thursday */
  default: return rg_fault(`the clock has no reading numbered ${reading}`);
  }
}

/* Setting the clock (rg_runtime.c's rg_clock_set_to): how far the time set is from the clock's
 * own, kept here until the game takes the two parts into its saved numbers. */
let rg_clock_days_kept = 0;
let rg_clock_seconds_kept = 0;

function rg_clock_set_to(year, month, day, hour, minute, second) {
  if (!rg_clock_present) return;
  const today = Math.floor(rg_clock_seconds / RG_SECONDS_A_DAY);
  let days = rg_days_from_date(year, month, day) - today;
  let seconds = hour * 3600 + minute * 60 + second - (rg_clock_seconds - today * RG_SECONDS_A_DAY);
  if (seconds < 0) {
    seconds += RG_SECONDS_A_DAY;
    days -= 1;
  }
  rg_clock_days_kept = days;
  rg_clock_seconds_kept = seconds;
  rg_clock_set = 1;
}

function rg_clock_kept_days(current) { return rg_clock_present ? rg_clock_days_kept : current; }
function rg_clock_kept_seconds(current) { return rg_clock_present ? rg_clock_seconds_kept : current; }

/* --- what the game hands the driver --- */

function rg_dump_variable(name, value) { rg_active_driver.dump_variable(name, value); }
function rg_dump_list(list) { rg_active_driver.dump_list(list); }

/* The game's name, as VBlank.game was given it, from the bytes the lowering writes it as. */
function rg_title() {
  let text = "";
  for (let i = 0; i < rg_game_title.length && rg_game_title[i] !== 0; i++) text += String.fromCharCode(rg_game_title[i]);
  return text;
}

/* --- the file the game is handed as it starts (rg_runtime.h says the rest) --- */

/* Its bytes, a Uint8Array, or null when none was handed over. */
let rg_start_file = null;

function rg_start_file_hand(bytes) { rg_start_file = Uint8Array.from(bytes); }

function rg_start_file_open(rules, missing, wrong_size, wrong_check) {
  const refusal = rg_start_file_refusal(rg_start_file, rules, { missing, wrong_size, wrong_check });
  if (refusal !== null) rg_fault(refusal);
}

/* The number +width+ bytes from +at+ in the file hold, low byte first, or high byte first where
 * +high_byte_first+ is 1, as a whole number from 0. */
function rg_start_file_number(at, width, high_byte_first) {
  let number = 0;
  for (let i = 0; i < width; i++) number = number * 256 + rg_start_file[at + (high_byte_first ? i : width - 1 - i)];
  return number;
}

/* Each entry goes into the table's own kind of array, which keeps the bits that kind keeps, so an
 * entry below zero comes out below zero. */
function rg_start_file_fill_table(table, kept, count, at, high_byte_first) {
  const width = kept === RG_TABLE_INT8 || kept === RG_TABLE_UINT8 ? 1 : kept === RG_TABLE_INT32 ? 4 : 2;
  for (let i = 0; i < count; i++) table[i] = rg_start_file_number(at + i * width, width, high_byte_first);
}

/* +count+ bytes of +samples+ from index +at+, each the file's byte from +file_at+ on, as a signed number. */
function rg_start_file_fill_bytes(samples, at, count, file_at) {
  for (let i = 0; i < count; i++) samples[at + i] = (rg_start_file[file_at + i] << 24) >> 24;
}

const RG_FILL_TILE = 0, RG_TURN_MIRRORED = 1, RG_TURN_UPSIDE_DOWN = 2;

/* The place of the pixel at +row+ and +column+ of a picture read from the file: +across+ tiles wide,
 * from +places_at+ on, each tile kept in the layout set by the numbers of +rules+ from +tile+ on (rg_runtime.c's
 * start_file_place). */
function rg_start_file_place(places_at, rules, tile, across, row, column) {
  const tile_bytes = rules[tile + RG_TILE_BYTES_AT], planes = rules[tile + RG_TILE_PLANES_AT], row_bits = rules[tile + RG_TILE_ROW_BITS_AT];
  const start = places_at + ((row >> 3) * across + (column >> 3)) * tile_bytes;
  let place = 0;
  for (let plane = 0; plane < planes; plane++) {
    const bit = rules[tile + RG_TILE_PLANE_BITS_AT + plane] + (row & 7) * row_bits + rules[tile + RG_TILE_COLUMN_BITS_AT + (column & 7)];
    place |= ((rg_start_file[start + (bit >> 3)] >> (bit & 7)) & 1) << plane;
  }
  return place;
}

/* rg_runtime.c's start_file_channel. */
function rg_start_file_channel(kept, at, bits) {
  const level = (kept >> at) & ((1 << bits) - 1);
  return bits >= 5 ? level : (level << (5 - bits)) | (level >> (2 * bits - 5));
}

/* Colour +place+ of the colours from +colors_at+ on, kept in the layout set by the numbers of +rules+ from +format+
 * (rg_runtime.c's start_file_color). */
function rg_start_file_color(colors_at, rules, format, place) {
  const kept = rg_start_file_number(colors_at + place * 2, 2, rules[format + RG_COLOR_HIGH_BYTE_FIRST_AT]);
  const bits = rules[format + RG_COLOR_CHANNEL_BITS_AT];
  return rg_start_file_channel(kept, rules[format + RG_COLOR_RED_AT], bits) |
    (rg_start_file_channel(kept, rules[format + RG_COLOR_GREEN_AT], bits) << 5) |
    (rg_start_file_channel(kept, rules[format + RG_COLOR_BLUE_AT], bits) << 10);
}

/* Colours that are no part of a picture, into the game's own array of them (rg_runtime.h,
 * rg_start_file_fill_colors). */
function rg_start_file_fill_colors(colors, first, count, at, format) {
  for (let place = 0; place < count; place++) colors[first + place] = rg_start_file_color(at, format, 0, place);
}

/* The levels of a shading read from the file (rg_runtime.h, rg_start_file_fill_places). */
function rg_start_file_fill_places(numbers, first, count, at, places) {
  for (let i = 0; i < count; i++) {
    const place = rg_start_file[at + i];
    numbers[first + i] = place < places ? place : 0;
  }
}

/* rg_runtime.c's start_file_walked_color. */
function rg_start_file_walked_color(color, far, steps) {
  let walked = 0;
  for (let shift = 0; shift <= 10; shift += 5) {
    const own = (color >> shift) & 31, limit = (far >> shift) & 31;
    const moved = own < limit ? Math.min(own + steps, limit) : Math.max(own - steps, limit);
    walked |= moved << shift;
  }
  return walked;
}

/* Colours made from entries before them (rg_runtime.h, rg_start_file_walk_colors). */
function rg_start_file_walk_colors(colors, first, count, made) {
  for (let entry = 0; entry < count; entry++) {
    colors[first + entry] = rg_start_file_walked_color(colors[made[entry * 3]], made[entry * 3 + 1], made[entry * 3 + 2]);
  }
}

/* rg_runtime.c's start_file_counted_walk_color. */
function rg_start_file_counted_walk_color(color, far, step, count, steps, hold) {
  let walked = 0;
  for (let shift = 0; shift <= 10; shift += 5) {
    const height = (color >> shift) & 31;
    let level = (far >> shift) & 31;
    const toward = height > level ? 1 : -1;
    for (let number = 1; number <= steps; number++) {
      const now = Math.max(count - step * number, 0);
      const toGo = (height - level) * toward;
      if (toGo < 0) {
        level -= toward * step;
        if ((height - level) * toward > 0) level = height;
      } else if (toGo > 0 && toGo >= now) {
        level = Math.min(Math.max(level + toward * step, 0), 31);
        if (hold && (height - level) * toward < 0) level = height;
      }
    }
    walked |= level << shift;
  }
  return walked;
}

/* Colours made by a walk that waits for a falling count (rg_runtime.h, rg_start_file_count_walk_colors). */
function rg_start_file_count_walk_colors(colors, first, count, made) {
  for (let entry = 0; entry < count; entry++) {
    const at = entry * 6;
    colors[first + entry] = rg_start_file_counted_walk_color(colors[made[at]], made[at + 1], made[at + 2], made[at + 3], made[at + 4], made[at + 5]);
  }
}

/* rg_runtime.c's start_file_marked, of the sixteen bits +held+. */
function rg_start_file_marked(held) { return held > RG_MARKED_COLOR && held !== 0xFFFF; }

/* +color+, or the entry of +colors+ it names where it is a marker (rg_runtime.h). */
function rg_start_file_marked_color(colors, color) {
  const held = color & 0xFFFF;
  return rg_start_file_marked(held) ? colors[held - RG_MARKED_COLOR - 1] : color;
}

/* The pixels written as markers, put in their colours (rg_runtime.h, rg_start_file_fill_marked_pixels).
 * A marker kept in sixteen signed bits is below zero, so its sixteen bits are read. */
function rg_start_file_fill_marked_pixels(colors, kind, total, start, count) {
  const pixels = kind === RG_FILL_TILE ? rg_game_tile_pixels : rg_game_image_pixels;
  for (let at = start; at < start + count; at++) {
    const held = pixels[at] & 0xFFFF;
    if (rg_start_file_marked(held)) pixels[at] = colors[held - RG_MARKED_COLOR - 1];
  }
}

/* The numbers of a table of colours written as markers, put in their colours (rg_runtime.h,
 * rg_start_file_fill_marked_numbers). */
function rg_start_file_fill_marked_numbers(colors, table, kept, start, count) {
  for (let at = start; at < start + count; at++) {
    const held = table[at];
    if (held > 0 && held <= 0xFFFF && rg_start_file_marked(held)) table[at] = colors[held - RG_MARKED_COLOR - 1];
  }
}

/* One picture's pixels (rg_runtime.h, rg_start_file_fill_picture). The pixels are the game's own
 * arrays, which JavaScript can write; the C needs the +total+ to copy them first. */
function rg_start_file_fill_picture(rules) {
  const [kind, , start, width, height, turn, across, places_at, colors_at, colors_count, swapped_count, places_by_byte, see_through, row_bytes] = rules;
  const tile_format = RG_FILL_RULES_HEADER_NUMBERS;
  const color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const held_places = color_format + RG_COLOR_FORMAT_NUMBERS;
  const held_colors = held_places + (places_at < 0 ? width * height : 0);
  const swapped = held_colors + (colors_at < 0 ? colors_count : 0);
  const pixels = kind === RG_FILL_TILE ? rg_game_tile_pixels : rg_game_image_pixels;
  for (let row = 0; row < height; row++) {
    for (let column = 0; column < width; column++) {
      const from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
      const from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
      const place = places_at < 0 ? rules[held_places + from_row * width + from_column]
        : places_by_byte ? rg_start_file[places_at + from_row * row_bytes + from_column]
          : rg_start_file_place(places_at, rules, tile_format, across, from_row, from_column);
      let color = kind === RG_FILL_TILE ? RG_SEE_THROUGH : -1;
      if (place !== see_through) {
        color = 0;
        if (place < swapped_count) color = rules[swapped + place];
        else if (place < colors_count) color = colors_at < 0 ? rules[held_colors + place] : rg_start_file_color(colors_at, rules, color_format, place);
      }
      pixels[start + row * width + column] = color;
    }
  }
}

/* A frame of a sprite in the file is a record of VBlank's own, one layout whatever the original:
 * lib/vblank/original/frame_record.rb (Original::FrameRecord) is where it is written down, and its
 * numbers (RG_FRAME_, RG_PIECE_) are written ahead of this file from there. Every number is low
 * byte first: a frame is the pieces it holds and the pieces the original names, two bytes each,
 * then RG_FRAME_PIECE_BYTES a piece.
 *
 * One piece of a pose's frame, its record from +at+ in the file, painted into +places+, behind what
 * is there already, each place it draws moved on by +shift+ (rg_runtime.c's start_file_paint_piece).
 * +tile_format+ is where that layout starts in +rules+. */
function rg_start_file_paint_piece(places, width, height, at, rules, tile_format, origin_x, origin_y, tiles_at, tile_count, shift) {
  const left = origin_x + ((rg_start_file_number(at + RG_PIECE_X_AT, 2, 0) << 16) >> 16);
  const top = origin_y + ((rg_start_file_number(at + RG_PIECE_Y_AT, 2, 0) << 16) >> 16);
  const first_tile = rg_start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
  const column_step = rg_start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
  const row_step = rg_start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
  const columns = rg_start_file[at + RG_PIECE_COLUMNS_AT], rows = rg_start_file[at + RG_PIECE_ROWS_AT];
  const mirrored = (rg_start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_MIRRORED) !== 0;
  const upside_down = (rg_start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_UPSIDE_DOWN) !== 0;
  const across = columns * 8, tall = rows * 8;
  for (let y = 0; y < tall; y++) {
    const down = top + y;
    if (down < 0 || down >= height) continue;
    for (let x = 0; x < across; x++) {
      const along = left + x;
      if (along < 0 || along >= width || places[down * width + along] !== 0) continue;
      const from_x = mirrored ? across - 1 - x : x, from_y = upside_down ? tall - 1 - y : y;
      const column = from_x >> 3, row = from_y >> 3;
      const tile = first_tile + column * column_step + row * row_step;
      if (tile >= tile_count) continue;
      const place = rg_start_file_place(tiles_at + tile * rules[tile_format + RG_TILE_BYTES_AT], rules, tile_format, 1,
        from_y & 7, from_x & 7);
      places[down * width + along] = place !== 0 ? place + shift : 0;
    }
  }
}

/* Whether the piece whose record is at +at+ is painted (rg_runtime.c's start_file_piece_painted). */
function rg_start_file_piece_painted(at, only_bank, banks_mask) {
  const bank = rg_start_file_number(at + RG_PIECE_BANK_AT, 2, 0);
  if (only_bank >= 0 && bank !== only_bank) return false;
  return banks_mask === 0 || (bank < 31 && (banks_mask & (1 << bank)) !== 0);
}

/* How far into a pose of several banks' colours a piece counts its places (rg_runtime.c's
 * start_file_piece_shift). */
function rg_start_file_piece_shift(at, banks_mask, bank_places) {
  if (banks_mask === 0) return 0;
  const bank = rg_start_file_number(at + RG_PIECE_BANK_AT, 2, 0);
  let below = 0;
  for (let named = 0; named < bank && named < 31; named++) below += (banks_mask >> named) & 1;
  return below * bank_places;
}

/* How many pieces the frame whose entry is at +entry_at+ holds, and where the first of them is in
 * the file: [count, first] (rg_runtime.c's start_file_frame_pieces). The frame's entry says where
 * its record starts, counted from +records_at+; 0 is a frame with no record. The file is the
 * player's: a record is read while it is inside the file. */
function rg_start_file_frame_pieces(entry_at, records_at) {
  const size = rg_start_file.length;
  const offset = entry_at + RG_FRAME_ENTRY_BYTES <= size ? rg_start_file_number(entry_at, 4, 0) : 0;
  let count = 0, first = 0;
  if (offset !== 0 && records_at + offset + RG_FRAME_HEADER_BYTES <= size) {
    first = records_at + offset + RG_FRAME_HEADER_BYTES;
    count = Math.min(rg_start_file_number(first - RG_FRAME_HEADER_BYTES, 2, 0), Math.floor((size - first) / RG_FRAME_PIECE_BYTES));
  }
  return [count, first];
}

/* Colours of a list the file chooses (rg_runtime.h, rg_start_file_choose_colors). */
function rg_start_file_choose_colors(colors, first, count, rules) {
  const [entry_at, records_at, colors_at, list_colors, lists, first_place] = rules;
  const [pieces, first_piece] = rg_start_file_frame_pieces(entry_at, records_at);
  const list = pieces > 0 ? rg_start_file_number(first_piece + RG_PIECE_BANK_AT, 2, 0) : 0;
  for (let entry = 0; entry < count; entry++) {
    colors[first + entry] = list < lists
      ? rg_start_file_color(colors_at + list * list_colors * 2, rules, RG_CHOSEN_COLORS_HEADER_NUMBERS, first_place + entry)
      : 0;
  }
}

/* The bank a frame's front piece names (rg_runtime.h, rg_start_file_frame_bank). */
function rg_start_file_frame_bank(entry_at, records_at) {
  const [pieces, first_piece] = rg_start_file_frame_pieces(entry_at, records_at);
  return pieces > 0 ? rg_start_file_number(first_piece + RG_PIECE_BANK_AT, 2, 0) : 0;
}

/* A pose's pieces as the console's sprite table holds them (rg_runtime.c's start_file_pose_pieces
 * and pose_listed_pieces, which say how). */
const RG_PIECES_SMALL = 1, RG_PIECES_SQUARES = 2, RG_PIECES_RECTANGLES = 3, RG_MOST_RECTANGLE_TILES = 4;

/* rg_runtime.c's start_file_tile_blank */
function rg_start_file_tile_blank(tile, rules, tile_format, tiles_at, tile_count) {
  if (tile >= tile_count) return true;
  const at = tiles_at + tile * rules[tile_format + RG_TILE_BYTES_AT];
  for (let row = 0; row < 8; row++)
    for (let column = 0; column < 8; column++)
      if (rg_start_file_place(at, rules, tile_format, 1, row, column) !== 0) return false;
  return true;
}

/* rg_runtime.c's pose_listed_pieces: each block is { left, top, side, group, blank: [4] }. */
function rg_pose_listed_pieces(blocks, columns, rows, shape, tall) {
  const list = [0];
  const entry = (left, top, width, height) => { list.push(left, top, width, height); list[0]++; };
  const all_blank = (block) => block.blank.slice(0, block.side === 16 ? 4 : 1).every((blank) => blank);
  if (shape === RG_PIECES_SQUARES || shape === RG_PIECES_RECTANGLES) {
    blocks.forEach((block, b) => {
      const group = block.group;
      const whole = shape === RG_PIECES_RECTANGLES && columns[group] <= RG_MOST_RECTANGLE_TILES && rows[group] <= RG_MOST_RECTANGLE_TILES;
      if (!whole) {
        if (!all_blank(block)) entry(block.left, block.top, block.side, block.side);
        return;
      }
      if (b > 0 && blocks[b - 1].group === group) return;
      const inside = blocks.filter((other) => other.group === group);
      if (inside.every(all_blank)) return;
      entry(Math.min(...inside.map((other) => other.left)), Math.min(...inside.map((other) => other.top)),
        columns[group] * 8, rows[group] * 8);
    });
    return Int32Array.from(list);
  }
  const squares = [];
  for (const block of blocks) {
    if (block.side === 8) {
      squares.push({ left: block.left, top: block.top, blank: block.blank[0], taken: false });
      continue;
    }
    for (let q = 0; q < 4; q++)
      if (!block.blank[q]) squares.push({ left: block.left + (q % 2) * 8, top: block.top + (q >> 1) * 8, blank: false, taken: false });
  }
  squares.forEach((square, s) => {
    if (square.taken) return;
    let top = square.top, blank = square.blank;
    if (tall === 16) {
      const later = squares.slice(s + 1).filter((other) => !other.taken && other.left === square.left);
      const under = later.find((other) => other.top === square.top + 8);
      const over = under ? undefined : later.find((other) => other.top === square.top - 8);
      const partner = under || over;
      if (partner) {
        blank = blank && partner.blank;
        partner.taken = true;
        if (over) top -= 8;
      }
    }
    if (!blank) entry(square.left, top, 8, tall);
  });
  return Int32Array.from(list);
}

/* rg_runtime.c's start_file_pose_pieces */
function rg_start_file_pose_pieces(first, count, only_bank, banks_mask, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
  width, height, turn, shape, tall) {
  const blocks = [], columns = [], rows = [];
  for (let piece = 0; piece < count; piece++) {
    const at = first + piece * RG_FRAME_PIECE_BYTES;
    columns[piece] = rows[piece] = 0;
    if (!rg_start_file_piece_painted(at, only_bank, banks_mask)) continue;
    const x = origin_x + ((rg_start_file_number(at + RG_PIECE_X_AT, 2, 0) << 16) >> 16);
    const y = origin_y + ((rg_start_file_number(at + RG_PIECE_Y_AT, 2, 0) << 16) >> 16);
    const first_tile = rg_start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
    const column_step = rg_start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
    const row_step = rg_start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
    const wide = rg_start_file[at + RG_PIECE_COLUMNS_AT], high = rg_start_file[at + RG_PIECE_ROWS_AT];
    const mirrored = (rg_start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_MIRRORED) !== 0;
    const upside_down = (rg_start_file[at + RG_PIECE_TURNS_AT] & RG_PIECE_UPSIDE_DOWN) !== 0;
    columns[piece] = wide;
    rows[piece] = high;
    for (let row = 0; row < high; row += 2) {
      for (let column = 0; column < wide; column += 2) {
        const big = column + 2 <= wide && row + 2 <= high;
        for (let r = row; r < row + 2 && r < high; r++) {
          for (let c = column; c < column + 2 && c < wide; c++) {
            const tile = first_tile + (mirrored ? wide - 1 - c : c) * column_step + (upside_down ? high - 1 - r : r) * row_step;
            const blank = rg_start_file_tile_blank(tile, rules, tile_format, tiles_at, tile_count);
            if (big) {
              if (r === row && c === column) blocks.push({ left: x + column * 8, top: y + row * 8, side: 16, group: piece, blank: [false, false, false, false] });
              blocks[blocks.length - 1].blank[(r - row) * 2 + (c - column)] = blank;
            } else {
              blocks.push({ left: x + c * 8, top: y + r * 8, side: 8, group: piece, blank: [blank, false, false, false] });
            }
          }
        }
      }
    }
  }
  for (const block of blocks) {
    const b = block.blank;
    if (turn & RG_TURN_MIRRORED) {
      block.left = width - block.left - block.side;
      block.blank = [b[1], b[0], b[3], b[2]];
    }
    const c = block.blank;
    if (turn & RG_TURN_UPSIDE_DOWN) {
      block.top = height - block.top - block.side;
      block.blank = [c[2], c[3], c[0], c[1]];
    }
  }
  return rg_pose_listed_pieces(blocks, columns, rows, shape, tall);
}

/* The pixels of a pose whose pieces are in the file (rg_runtime.h, rg_start_file_fill_pose). */
function rg_start_file_fill_pose(rules) {
  const [kind, , copies, width, height, turn, colors_at, colors_count, entry_at, records_at, origin_x, origin_y,
    tiles_at, tile_count, only_bank, piece_shape, piece_tall, place_count, banks_mask, bank_places] = rules;
  const tile_format = RG_FILL_POSE_HEADER_NUMBERS;
  const color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const held_colors = color_format + RG_COLOR_FORMAT_NUMBERS;
  let copy = held_colors + (colors_at < 0 ? colors_count : 0);
  const [count, first] = rg_start_file_frame_pieces(entry_at, records_at);
  const places = new Int32Array(width * height);
  for (let piece = 0; piece < count; piece++) {
    const at = first + piece * RG_FRAME_PIECE_BYTES;
    if (!rg_start_file_piece_painted(at, only_bank, banks_mask)) continue;
    rg_start_file_paint_piece(places, width, height, at, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
      rg_start_file_piece_shift(at, banks_mask, bank_places));
  }
  const pieces = kind === RG_FILL_TILE || piece_shape === 0 ? null
    : rg_start_file_pose_pieces(first, count, only_bank, banks_mask, rules, tile_format, origin_x, origin_y, tiles_at, tile_count,
      width, height, turn, piece_shape, piece_tall);
  const pixels = kind === RG_FILL_TILE ? rg_game_tile_pixels : rg_game_image_pixels;
  const not_drawn = kind === RG_FILL_TILE ? RG_SEE_THROUGH : -1;
  // rg_runtime.c's pose_place_color
  const place_color = (place, swapped, swapped_count) => {
    if (place === 0) return not_drawn;
    if (place < swapped_count) return rules[swapped + place];
    if (place < colors_count) return colors_at < 0 ? rules[held_colors + place] : rg_start_file_color(colors_at, rules, color_format, place);
    return 0;
  };
  let places_written_at = -1;
  for (let each = 0; each < copies; each++) {
    const start = rules[copy], place_colors_at = rules[copy + 1], image = rules[copy + 2], swapped_count = rules[copy + 3];
    const swapped = copy + 4;
    if (pieces && image >= 0) rg_screen_read_image_pieces(image, pieces);
    copy = swapped + swapped_count;
    if (place_colors_at >= 0) {
      // Held once: the places where the copy's pixels are, and the colour of each place after.
      if (start !== places_written_at) {
        for (let row = 0; row < height; row++) {
          for (let column = 0; column < width; column++) {
            const from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
            const from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
            const place = places[from_row * width + from_column];
            pixels[start + row * width + column] = place !== 0 ? place : -1;
          }
        }
        places_written_at = start;
      }
      for (let place = 0; place < place_count; place++) pixels[place_colors_at + place] = place_color(place, swapped, swapped_count);
      continue;
    }
    for (let row = 0; row < height; row++) {
      for (let column = 0; column < width; column++) {
        const from_row = (turn & RG_TURN_UPSIDE_DOWN) ? height - 1 - row : row;
        const from_column = (turn & RG_TURN_MIRRORED) ? width - 1 - column : column;
        pixels[start + row * width + column] = place_color(places[from_row * width + from_column], swapped, swapped_count);
      }
    }
  }
}

/* rg_runtime.c's tile_pose_listed_pieces */
function tile_pose_listed_pieces(pieces, count, tall) {
  const list = [0];
  const taken = new Array(count).fill(false);
  for (let p = 0; p < count; p++) {
    if (taken[p]) continue;
    const dx = pieces[3 * p], tile = pieces[3 * p + 2];
    let dy = pieces[3 * p + 1];
    if (tall === 16) {
      let under = -1, over = -1;
      for (let o = p + 1; o < count && under < 0; o++)
        if (!taken[o] && pieces[3 * o] === dx && pieces[3 * o + 1] === dy + 8 && pieces[3 * o + 2] === tile + 1) under = o;
      for (let o = p + 1; o < count && under < 0 && over < 0; o++)
        if (!taken[o] && pieces[3 * o] === dx && pieces[3 * o + 1] === dy - 8 && pieces[3 * o + 2] === tile - 1) over = o;
      const top = under >= 0 ? tile : tile - 1;
      if ((under >= 0 || over >= 0) && top % 2 === 0) {
        taken[under >= 0 ? under : over] = true;
        if (over >= 0) dy -= 8;
      }
    }
    list.push(dx, dy, 8, tall);
    list[0]++;
  }
  return list;
}

/* The pieces of a pose of sprite tiles whose pieces are a frame in the file (rg_runtime.h,
 * rg_start_file_fill_tile_pose). */
function rg_start_file_fill_tile_pose(pieces, rules) {
  const [entry_at, records_at, origin_x, origin_y, first_tile, tile_count, width, height, room] = rules;
  const [count, first] = rg_start_file_frame_pieces(entry_at, records_at);
  let kept = 0;
  for (let piece = 0; piece < count; piece++) {
    const at = first + piece * RG_FRAME_PIECE_BYTES;
    const left = origin_x + ((rg_start_file_number(at + RG_PIECE_X_AT, 2, 0) << 16) >> 16);
    const top = origin_y + ((rg_start_file_number(at + RG_PIECE_Y_AT, 2, 0) << 16) >> 16);
    const tile = rg_start_file_number(at + RG_PIECE_TILE_AT, 2, 0);
    const column_step = rg_start_file_number(at + RG_PIECE_COLUMN_STEP_AT, 2, 0);
    const row_step = rg_start_file_number(at + RG_PIECE_ROW_STEP_AT, 2, 0);
    const columns = rg_start_file[at + RG_PIECE_COLUMNS_AT], rows = rg_start_file[at + RG_PIECE_ROWS_AT];
    const turned = (rg_start_file[at + RG_PIECE_TURNS_AT] & (RG_PIECE_MIRRORED | RG_PIECE_UPSIDE_DOWN)) !== 0;
    for (let row = 0; row < rows; row++) {
      for (let column = 0; column < columns; column++) {
        const dx = left + column * 8, dy = top + row * 8;
        const shown = tile + column * column_step + row * row_step - first_tile;
        if (turned || dx < 0 || dy < 0 || dx % 8 !== 0 || dy % 8 !== 0 || dx + 8 > width || dy + 8 > height ||
            shown < 0 || shown >= tile_count || kept >= room) continue;
        let taken = false;
        for (let before = 0; before < kept; before++) {
          if (pieces[3 * before] === dx && pieces[3 * before + 1] === dy) taken = true;
        }
        if (taken) continue;
        pieces[3 * kept] = dx;
        pieces[3 * kept + 1] = dy;
        pieces[3 * kept + 2] = shown;
        kept++;
      }
    }
  }
  const tall = rules[9], images = rules[10];
  if (tall > 0 && images > 0) {
    const listed = tile_pose_listed_pieces(pieces, kept, tall);
    for (let image = 0; image < images; image++) rg_screen_read_image_pieces(rules[11 + image], listed);
  }
  for (; kept < room; kept++) {
    pieces[3 * kept] = 0;
    pieces[3 * kept + 1] = 0;
    pieces[3 * kept + 2] = -1;
  }
}

/* A tile the game holds that draws something the file does not fill, put into the room made for
 * its background (rg_runtime.h, rg_start_file_put_tile_pixels). */
function rg_start_file_put_tile_pixels(total, start, count, pixels) {
  rg_game_tile_pixels.set(pixels.subarray(0, count), start);
}

/* The pixels made +total+ long where the game holds the first +held+: room for what the file fills
 * whole, which the game is written without (rg_screen.h, rg_screen_tile_pixels_room and
 * rg_screen_image_pixels_room). The game declares each with `let`, so it is named again here. */
function rg_screen_tile_pixels_room(total, held) {
  const grown = new Uint16Array(Math.max(total, 1)).fill(RG_SEE_THROUGH);
  grown.set(rg_game_tile_pixels.subarray(0, held));
  rg_game_tile_pixels = grown;
}

function rg_screen_image_pixels_room(total, held) {
  const grown = new Int16Array(Math.max(total, 1)).fill(RG_NOT_DRAWN);
  grown.set(rg_game_image_pixels.subarray(0, held));
  rg_game_image_pixels = grown;
}

/* Which tiles of a background whose map is in the file are drawn from one list it follows
 * (rg_runtime.h, rg_start_file_fill_followed_tiles). */
/* Where the tile +down+ and +along+ of map cell +cell+ is among the places of such a map
 * (rg_runtime.c's start_file_map_place). */
function rg_start_file_map_place(cell, down, along, across, side) {
  return (Math.floor(cell / across) * side + down) * across * side + (cell % across) * side + along;
}

/* The tiles as drawn of each background read from the file, by the number the runtime knows it by
 * (rg_runtime.h, rg_drawn_tiles): an Array of records each. */
const rg_drawn_tiles_of = [];

function rg_drawn_tiles(background) { return rg_drawn_tiles_of[background] || null; }

/* The told cells' tiles drawn from one list such a background follows (rg_runtime.h). */
function rg_start_file_fill_followed_tiles(followed, rules, banks) {
  const [, , , , , , map_high_byte_first, , , , bank_at, bank_bits, , , , , bank_count, , , , cell_bytes] = rules;
  let count = followed[2];
  const [told_at, told_count, told_first] = rules.slice(21, 24);
  for (let told = 0; told < told_count; told++) {
    const word = rg_start_file_number(told_at + told * cell_bytes, cell_bytes, map_high_byte_first);
    const bank = (word >> bank_at) & ((1 << bank_bits) - 1);
    if (bank < bank_count && bank <= 30 && ((banks >> bank) & 1) !== 0) followed[3 + count++] = told_first + told;
  }
  followed[2] = count;
}

/* The cells of such a background naming a tile that takes turns through pictures (rg_runtime.h,
 * rg_start_file_fill_moving_cells). */
function rg_start_file_fill_moving_cells(painted, rules, moving, pointed) {
  const map_high_byte_first = rules[6];
  const [cell_bytes, told_at, told_count, told_first] = rules.slice(20, 24);
  for (let told = 0; told < told_count; told++) {
    rg_start_file_mark_moving_tile(painted, rules, moving, pointed,
      rg_start_file_number(told_at + told * cell_bytes, cell_bytes, map_high_byte_first), 0, 0, told_first + told);
  }
}

/* Which tiles of such a background are in front of the sprites (rg_runtime.h,
 * rg_start_file_fill_front_tiles). */
function rg_start_file_fill_front_tiles(front, rules, start, front_bit) {
  const map_high_byte_first = rules[6];
  const [cell_bytes, told_at, told_count, told_first] = rules.slice(20, 24);
  for (let told = 0; told < told_count; told++) {
    const word = rg_start_file_number(told_at + told * cell_bytes, cell_bytes, map_high_byte_first);
    front[start + told_first + told] = (word >>> front_bit) & 1;
  }
}

/* One tile of a cell of such a background, shown as a run's tile where it takes turns, and that
 * run marked in +pointed+ (rg_runtime.c's start_file_mark_moving_tile). */
function rg_start_file_mark_moving_tile(painted, rules, moving, pointed, word, down, along, slot) {
  const [, , , , , side, , tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles, , , , bank_count] = rules;
  const start = moving[0], count = moving[1], entry = 1 + bank_count * 8;
  const first_tile = word & ((1 << tile_bits) - 1);
  const mirrored = (word >>> mirror_bit) & 1, upside_down = (word >>> flip_bit) & 1;
  const bank = (word >>> bank_at) & ((1 << bank_bits) - 1);
  if (bank >= bank_count) return;
  const tile = first_tile + (upside_down ? side - 1 - down : down) * row_tiles + (mirrored ? side - 1 - along : along);
  for (let which = 0; which < count; which++) {
    const at = 2 + which * entry;
    if (moving[at] !== tile) continue;
    const shown = at + 1 + (bank * 4 + mirrored + 2 * upside_down) * 2;
    painted[start + 2 * slot] = moving[shown];
    painted[start + 2 * slot + 1] = moving[shown + 1];
    pointed[moving[shown]] = 1;
    return;
  }
}

/* Tiles of the file as a run of painted tiles keeps them (rg_runtime.h, rg_start_file_fill_painted_tiles). */
function rg_start_file_fill_painted_tiles(table, tiles, rules) {
  const turns = RG_TILE_FORMAT_NUMBERS;
  for (let tile = 0; tile < tiles; tile++) {
    const at = rules[turns + 2 * tile], turn = rules[turns + 2 * tile + 1];
    for (let row = 0; row < 8; row++) {
      for (let column = 0; column < 8; column += 2) {
        const from_row = (turn & RG_TURN_UPSIDE_DOWN) ? 7 - row : row;
        const near = (turn & RG_TURN_MIRRORED) ? 7 - column : column;
        const far = (turn & RG_TURN_MIRRORED) ? 6 - column : column + 1;
        const left = rg_start_file_place(at, rules, 0, 1, from_row, near) & 0xF;
        const right = rg_start_file_place(at, rules, 0, 1, from_row, far) & 0xF;
        table[tile * 32 + row * 4 + column / 2] = left | (right << 4);
      }
    }
  }
}

/* The tiles of a background whose map is in the file (rg_runtime.h, rg_start_file_fill_background). */
/* The number a tile as drawn is known by in its pool (rg_runtime.c's start_file_tile_key). */
function rg_start_file_tile_key(rules, word, down, along) {
  const [, , , , , side, , tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles, , tile_count, , bank_count] = rules;
  const front_bit = rules[29];
  const mirrored = Math.floor(word / 2 ** mirror_bit) % 2, upside_down = Math.floor(word / 2 ** flip_bit) % 2;
  const in_front = Math.floor(word / 2 ** front_bit) % 2;
  let bank = Math.floor(word / 2 ** bank_at) % 2 ** bank_bits;
  const tile = word % 2 ** tile_bits + (upside_down ? side - 1 - down : down) * row_tiles + (mirrored ? side - 1 - along : along);
  const banks = bank_count + 1;
  if (tile >= tile_count) return tile_count * banks * 8;
  if (bank > bank_count) bank = bank_count;
  return (((tile * banks + bank) * 2 + mirrored) * 2 + upside_down) * 2 + in_front;
}

/* A tile as drawn of a background read from the file (rg_runtime.h, RG_DRAWN_*). */
const RG_DRAWN_PLACES_MASK = 0xFFFF, RG_DRAWN_TABLE_SHIFT = 16, RG_DRAWN_TABLE_MASK = 0xFFF;
const RG_DRAWN_MIRRORED = 2 ** 28, RG_DRAWN_UPSIDE_DOWN = 2 ** 29, RG_DRAWN_IN_FRONT = 2 ** 30, RG_DRAWN_RUN = 2 ** 31;
const RG_MOST_DRAWN_CELL = 32767;

/* Whether the record +drawn+ has the flag +flag+ (one of RG_DRAWN_MIRRORED and the rest). Records
 * are kept as numbers from 0 to 2 ** 32 - 1, so they are read without JavaScript's signed bits. */
function rg_drawn_has(drawn, flag) { return Math.floor(drawn / flag) % 2 === 1; }

/* The slot's tiles as places, and the tables of colours of every bank in every set of colours, of
 * the pool whose first map's rules are +rules+ (rg_runtime.c's start_file_fill_pool_art). */
function rg_start_file_fill_pool_art(rules) {
  const [, start, , , , , , , , , , , , tiles_at, tile_count, colors_at, bank_count, bank_size, sets, held] = rules;
  const set_tiles = rules[24], places = rules[26], tiles_per_bank = rules[31];
  const solid = (rules[27] & RG_FILL_FIRST_COLOR_SOLID) !== 0;
  const tile_format = RG_FILL_BACKGROUND_HEADER_NUMBERS;
  const color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const lists = color_format + RG_COLOR_FORMAT_NUMBERS;
  for (let tile = 0; tile < tile_count; tile++) {
    for (let at = 0; at < 64; at++) {
      rg_game_tile_pixels[places + tile * 64 + at] =
        rg_start_file_place(tiles_at + tile * rules[tile_format + RG_TILE_BYTES_AT], rules, tile_format, 1, at >> 3, at & 7);
    }
  }
  for (let set = 0; set < sets; set++) {
    for (let bank = 0; bank <= bank_count; bank++) {
      const list = lists + (set * bank_count + bank) * (1 + bank_size);
      const table = start + (set * set_tiles + held + bank * tiles_per_bank) * 64;
      for (let place = 0; place < bank_size; place++) {
        let color = 0;
        if (place === 0 && !solid) color = RG_SEE_THROUGH;
        else if (bank >= bank_count) color = 0;
        else if (rules[list] < 0) color = rules[list + 1 + place];
        else if (rules[list] < bank_count) color = rg_start_file_color(colors_at + rules[list] * bank_size * 2, rules, color_format, place);
        rg_game_tile_pixels[table + place] = color;
      }
    }
  }
}

/* The cell of the map that shows the tile +down+ and +along+ of the cell +word+ (rg_runtime.c's
 * start_file_drawn_cell). */
function rg_start_file_drawn_cell(rules, moving, pointed, word, down, along) {
  const [, , , , , side, , tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles, , tile_count, , bank_count, , , held] = rules;
  const set_tiles = rules[24], front_bit = rules[29], background = rules[30], tiles_per_bank = rules[31];
  const first_place = rules[32], first_table = rules[33];
  const mirrored = Math.floor(word / 2 ** mirror_bit) % 2, upside_down = Math.floor(word / 2 ** flip_bit) % 2;
  const in_front = Math.floor(word / 2 ** front_bit) % 2;
  const bank = Math.floor(word / 2 ** bank_at) % 2 ** bank_bits;
  const tile = word % 2 ** tile_bits + (upside_down ? side - 1 - down : down) * row_tiles + (mirrored ? side - 1 - along : along);
  if (tile >= tile_count) return -1;
  let record = 0;
  const entry = 1 + bank_count * 8;
  for (let which = 0; bank < bank_count && which < moving[1] && record === 0; which++) {
    const at = 2 + which * entry;
    if (moving[at] !== tile) continue;
    const shown = at + 1 + (bank * 4 + mirrored + 2 * upside_down) * 2;
    pointed[moving[shown]] = 1;
    record = RG_DRAWN_RUN + moving[shown] + moving[shown + 1] * 2 ** RG_DRAWN_TABLE_SHIFT;
  }
  if (record === 0) {
    const table = held - first_table + Math.min(bank, bank_count) * tiles_per_bank;
    record = first_place + tile + table * 2 ** RG_DRAWN_TABLE_SHIFT + (mirrored ? RG_DRAWN_MIRRORED : 0) +
      (upside_down ? RG_DRAWN_UPSIDE_DOWN : 0);
  }
  if (in_front) record += RG_DRAWN_IN_FRONT;
  const drawn = rg_drawn_tiles_of[background] || (rg_drawn_tiles_of[background] = []);
  const number = set_tiles + drawn.length;
  drawn.push(record);
  if (number > RG_MOST_DRAWN_CELL) {
    rg_fault(`a background read from the data pack names more different tiles than this build can draw (${RG_MOST_DRAWN_CELL - set_tiles} at most). ` +
      "To fix this, build the game all-in-one");
  }
  return number;
}

/* Which cell each tile as drawn of the pool reading now was given (rg_runtime.c's pool_tiles). */
let rg_start_file_pool_tiles = null;

function rg_start_file_fill_background(rules, map_cells, moving, pointed) {
  const [, , map_at, cells, across, side, map_high_byte_first] = rules;
  const [cell_bytes, told_at, told_count, told_first] = rules.slice(20, 24);
  const [cells_at, , pool_flags, ends_pool] = rules.slice(25, 29);
  if (pool_flags & RG_FILL_STARTS_POOL) {
    rg_start_file_pool_tiles = new Map();
    rg_start_file_fill_pool_art(rules);
  }
  for (let cell = 0; cell < cells; cell++) {
    const word = rg_start_file_number(map_at + cell * cell_bytes, cell_bytes, map_high_byte_first);
    for (let down = 0; down < side; down++) {
      for (let along = 0; along < side; along++) {
        const key = rg_start_file_tile_key(rules, word, down, along);
        let shown = rg_start_file_pool_tiles.get(key);
        if (shown === undefined) {
          shown = rg_start_file_drawn_cell(rules, moving, pointed, word, down, along);
          rg_start_file_pool_tiles.set(key, shown);
        }
        map_cells[cells_at + rg_start_file_map_place(cell, down, along, across, side)] = shown;
      }
    }
  }
  if (ends_pool) rg_start_file_pool_tiles = null;
  for (let told = 0; told < told_count; told++) {
    rg_start_file_paint_cell_tile(rules, rg_start_file_number(told_at + told * cell_bytes, cell_bytes, map_high_byte_first), 0, 0,
      told_first + told);
  }
}

/* One tile of a cell of such a background, painted into tile +slot+ of each set of its tiles
 * (rg_runtime.c's start_file_paint_cell_tile). */
function rg_start_file_paint_cell_tile(rules, word, down, along, slot) {
  const [, start, , , , side, , tile_bits, mirror_bit, flip_bit, bank_at, bank_bits, row_tiles,
    tiles_at, tile_count, colors_at, bank_count, bank_size, sets] = rules;
  const set_tiles = rules[24];
  const tile_format = RG_FILL_BACKGROUND_HEADER_NUMBERS;
  const color_format = tile_format + RG_TILE_FORMAT_NUMBERS;
  const lists = color_format + RG_COLOR_FORMAT_NUMBERS;
  const places = new Int32Array(64);
  const solid = (rules[27] & RG_FILL_FIRST_COLOR_SOLID) !== 0;
  const first_tile = word & ((1 << tile_bits) - 1);
  const mirrored = (word >> mirror_bit) & 1, upside_down = (word >> flip_bit) & 1;
  const bank = (word >> bank_at) & ((1 << bank_bits) - 1);
  const tile = first_tile + (upside_down ? side - 1 - down : down) * row_tiles + (mirrored ? side - 1 - along : along);
  for (let at = 0; at < 64; at++) {
    const row = at >> 3, column = at & 7;
    places[at] = tile < tile_count
      ? rg_start_file_place(tiles_at + tile * rules[tile_format + RG_TILE_BYTES_AT], rules, tile_format, 1,
        upside_down ? 7 - row : row, mirrored ? 7 - column : column)
      : 0;
  }
  for (let set = 0; set < sets; set++) {
    const list = lists + (set * bank_count + bank) * (1 + bank_size);
    const drawn = start + (set * set_tiles + slot) * 64;
    for (let at = 0; at < 64; at++) {
      let color = 0;
      if (places[at] === 0 && !solid) color = RG_SEE_THROUGH;
      else if (bank >= bank_count) color = 0;
      else if (rules[list] < 0) color = rules[list + 1 + places[at]];
      else if (rules[list] < bank_count) color = rg_start_file_color(colors_at + rules[list] * bank_size * 2, rules, color_format, places[at]);
      rg_game_tile_pixels[drawn + at] = color;
    }
  }
}
