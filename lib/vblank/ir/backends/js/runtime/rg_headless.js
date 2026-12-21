/*
 * The runtime with no window: what the tests run a game against, under node.
 *
 *   node game.js frames [options] < buttons
 *
 * It is the native runtime's rg_headless.c, saying the same thing in the same words, so one Ruby
 * reader drives either (Computer::HeadlessRun, which JS::HeadlessRun is): it plays frames frames
 * and stops at the start of the next, reads each frame's buttons as a line of standard input (a
 * number, a bit per button), and at every frame boundary prints "frame N", every variable ("var
 * name value"), every list ("list name", a tab, its items), every sprite last drawn ("sprite" and
 * four numbers), what the mixer made and is playing, where the window sits ("camera X Y"), the
 * picture's check number ("picture-crc"), and then "buttons?" — and only then reads that frame's
 * line. At the end it prints "end" and the same again, how many times the whole view was built
 * again ("repaints"), and how many pages the screen has.
 *
 * The options are rg_headless.c's: --every-picture, --held-from-power-on MASK, --save FILE,
 * --save-cut-after N, --sound-out FILE, --sound-voice N, --sequencer-first-tick N, --picture-out FILE, --clock-at
 * seconds ticks set, --start-file FILE, and --state-out FILE --state-out-after N and --state-in FILE
 * (the state image, rg_state.js), each meaning what it means there.
 *
 * Everything it reads and writes is done with node's synchronous calls on the file descriptors
 * themselves, never through process.stdout: a frame's buttons have to be read before the game
 * may go on, and node's streams would hand the line over later, from its event loop.
 */

const rg_fs = require("fs");

let headless_frames_to_play = 0;
let headless_frame = 0;
let headless_every_picture = false;
let headless_sound_out = null;
let headless_picture_out = null;
let headless_save_path = null;
let headless_state_out_path = null;  /* where the state is written, if anywhere... */
let headless_state_out_after = -1;   /* ...at the boundary after this frame */
let headless_state_in = null;        /* the state read in at the first boundary, until it is */
let headless_out = [];
const headless_left = new Int16Array(RG_SOUND_FRAME_MOST);
const headless_right = new Int16Array(RG_SOUND_FRAME_MOST);
const headless_both = new Int16Array(2 * RG_SOUND_FRAME_MOST);

function headless_print(text) { headless_out.push(text); }

/* Everything printed so far goes out, in one write. */
function headless_flush() {
  if (headless_out.length === 0) return;
  const text = headless_out.join("");
  headless_out = [];
  const bytes = Buffer.from(text, "utf8");
  let written = 0;
  while (written < bytes.length) written += rg_fs.writeSync(1, bytes, written, bytes.length - written);
}

/* The bytes of standard input read but not yet taken as a line. */
let headless_input = Buffer.alloc(0);
let headless_input_ended = false;

/* The next line of standard input, or null once it has ended. */
function headless_read_line() {
  for (;;) {
    const newline = headless_input.indexOf(10);
    if (newline >= 0) {
      const line = headless_input.subarray(0, newline).toString("utf8");
      headless_input = headless_input.subarray(newline + 1);
      return line;
    }
    if (headless_input_ended) {
      if (headless_input.length === 0) return null;
      const line = headless_input.toString("utf8");
      headless_input = Buffer.alloc(0);
      return line;
    }
    const chunk = Buffer.alloc(4096);
    let read;
    try {
      read = rg_fs.readSync(0, chunk, 0, chunk.length, null);
    } catch (error) {
      if (error.code === "EAGAIN") continue;
      if (error.code === "EOF") read = 0;
      else throw error;
    }
    if (read === 0) headless_input_ended = true;
    else headless_input = Buffer.concat([headless_input, chunk.subarray(0, read)]);
  }
}

/* The CRC-32 zip files use, which Ruby's Zlib.crc32 works out from the same bytes. */
const headless_crc_table = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let bit = 0; bit < 8; bit++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c >>> 0;
  }
  return table;
})();

function headless_picture_crc(pixels) {
  let crc = 0xFFFFFFFF;
  for (let i = 0; i < pixels.length; i++) {
    crc = headless_crc_table[(crc ^ pixels[i]) & 0xFF] ^ (crc >>> 8);
    crc = headless_crc_table[(crc ^ (pixels[i] >> 8)) & 0xFF] ^ (crc >>> 8);
  }
  return ((crc ^ 0xFFFFFFFF) >>> 0).toString(16).padStart(8, "0");
}

function headless_print_pixels(word, pixels) {
  const hexes = new Array(pixels.length);
  for (let i = 0; i < pixels.length; i++) hexes[i] = pixels[i].toString(16).padStart(4, "0");
  headless_print(`${word} ${hexes.join("")}\n`);
}

/* A picture's pixels as bytes, two each with the low byte first. */
function headless_pixel_bytes(pixels) {
  const bytes = Buffer.alloc(pixels.length * 2);
  for (let i = 0; i < pixels.length; i++) bytes.writeUInt16LE(pixels[i], i * 2);
  return bytes;
}

function headless_write_picture(shown_pixels) {
  const parts = [headless_pixel_bytes(shown_pixels), headless_pixel_bytes(rg_screen_stored())];
  if (rg_screen_bordered || RG_SCREEN_OF_ITS_OWN) parts.push(headless_pixel_bytes(rg_screen_framed())); /* rg_headless.c's write_picture */
  const both = Buffer.concat(parts);
  rg_fs.writeSync(headless_picture_out, both, 0, both.length, 0);
}

function headless_print_sprites() {
  for (let place = 0; place < rg_screen_drawn_count(); place++) {
    const drawn = rg_screen_drawn_sprite(place);
    headless_print(`sprite ${drawn.name} ${drawn.picture} ${drawn.x} ${drawn.y}\n`);
  }
}

function headless_print_moment(heading, with_picture) {
  headless_print(`${heading}\n`);
  rg_game_dump_state();
  headless_print_sprites();
  rg_hook_moment_printed(); /* each sound feature's own lines (the mixer's), none for a game without */
  headless_print(`camera ${rg_screen_camera_x()} ${rg_screen_camera_y()}\n`);
  headless_print(`motor ${rg_motor_on()}\n`);
  const shown_pixels = rg_screen_shown();
  if (with_picture) headless_print_pixels("picture", shown_pixels);
  else headless_print(`picture-crc ${headless_picture_crc(shown_pixels)}\n`);
  if (headless_picture_out !== null) headless_write_picture(shown_pixels);
}

function headless_write_save_file() {
  const writing = `${headless_save_path}.writing`;
  try {
    rg_fs.writeFileSync(writing, rg_save_bytes());
    rg_fs.renameSync(writing, headless_save_path);
  } catch (error) {
    rg_fs.writeSync(2, `the save memory could not be written to ${headless_save_path}\n`);
    process.exit(1);
  }
}

function headless_finish() {
  rg_sound_finish_run();
  headless_print_moment("end", headless_picture_out === null);
  if (headless_picture_out === null) headless_print_pixels("stored", rg_screen_stored());
  headless_print(`repaints ${rg_screen_repaints_painted()}\n`);
  headless_print(`drawn-tiles-set-up ${rg_screen_drawn_tiles_set_up()}\n`);
  headless_print(`pages ${rg_screen_two_pages() ? 2 : 1}\n`);
  headless_flush();
  if (headless_sound_out !== null) rg_fs.closeSync(headless_sound_out);
  if (headless_picture_out !== null) rg_fs.closeSync(headless_picture_out);
  if (headless_save_path) headless_write_save_file();
  process.exit(0);
}

/* The frame's sound, written down as rg_headless.c writes it: a sample of the left speaker, then
 * the right's at the same moment, and so on. */
function headless_write_frame_sound() {
  const count = rg_sound_render_frame(headless_left, headless_right);
  if (headless_sound_out === null) return;
  for (let i = 0; i < count; i++) {
    headless_both[2 * i] = headless_left[i];
    headless_both[2 * i + 1] = headless_right[i];
  }
  const bytes = Buffer.from(headless_both.buffer, 0, count * 4);
  rg_fs.writeSync(headless_sound_out, bytes);
}

/* --- a match played through the test (--match-host SEED DELAY CHECKPOINT PLAYERS, or --match-join) ---
 *
 * The copy joins a match with other copies (rg_lockstep.js, the session Network::Lockstep is in Ruby), but
 * it cannot reach a network of its own: the test that started it carries its messages (test/node_copy.rb).
 * What the copy says to the room it prints as a line, `net-out JSON`. When the session must wait for a
 * message it prints `net?` and reads lines until `net-end`: each `net-in JSON` is a message that has come,
 * with who sent it, and `net-closed` says the link is gone. After each pass it prints `pass N state picture`,
 * the number for the game's state and the picture's check number, so a test can hold it against another
 * copy's. At the end it prints `event pass kind player` for each event.
 *
 * --chat-at pass text says a line of chat on that pass, and at the end each line that came is printed as
 * `chat from text`. --leave-at PASS leaves the match on that pass (RgLockstep#leave), which the copy says as
 * `net-leave` (or `relay-leave` through a relay) for the test to close its link, and ends.
 *
 * --you N names which player this copy is (its number in the room), --title the game's title for the words
 * of a refusal, and --hold MASK the buttons its player holds, from pass --hold-from (2 unless set).
 *
 * A copy that meets the others through a relay (rg_relay.js) is given --relay-make, to make a room as player 1, or
 * --relay-join CODE. What it says to the relay is a line for the test to carry to one, `relay-out TEXT`; it
 * asks `relay?` when it waits, and is answered `relay-in TEXT` lines, `relay-closed` and then `relay-end`. It
 * says `room CODE` once it has made or joined a room. */
let match_enabled = false;
let match_host_settings = null;
let match_session = null;
let match_you = 1;
let match_title = "";
let match_hold = 0;
let match_hold_from = 2;
let match_pass = 0;
let match_seed_mixed = false;
let match_chat_pass = 0;
let match_chat_text = "";
let match_leave_pass = 0;
let match_closed = false;
const match_inbox = [];
let match_relay = false;
let match_relay_code = null; /* the room to join, or null to make one */
const match_line_inbox = [];
let match_line_closed = false;

const match_transport = {
  get id() { return match_you; },
  send(message) { headless_print(`net-out ${JSON.stringify(message)}\n`); headless_flush(); },
  receive() { return match_inbox.length > 0 ? match_inbox.shift() : null; },
  /* The copy goes: the test closes its end of the link, and the room tells the others. */
  close() { headless_print("net-leave\n"); headless_flush(); match_closed = true; },
  closed() { return match_closed; },
};

/* Asks the test for the messages that have come, and takes them. */
function match_fetch() {
  headless_print("net?\n");
  headless_flush();
  for (;;) {
    const line = headless_read_line();
    if (line === null) { match_closed = true; return; }
    if (line === "net-end") return;
    if (line === "net-closed") match_closed = true;
    else if (line.startsWith("net-in ")) {
      const message = rg_wire_decode(line.slice("net-in ".length));
      match_inbox.push({ from: message.from, message });
    }
  }
}

/* The line to the relay, as the test carries it. */
const match_line = {
  send_text(text) { headless_print(`relay-out ${text}\n`); headless_flush(); },
  receive_text() { return match_line_inbox.length > 0 ? match_line_inbox.shift() : null; },
  close() { headless_print("relay-leave\n"); headless_flush(); match_line_closed = true; },
  closed() { return match_line_closed && match_line_inbox.length === 0; },
};

/* Asks the test for the relay's text that has come, and takes it. */
function match_fetch_relay() {
  headless_print("relay?\n");
  headless_flush();
  for (;;) {
    const line = headless_read_line();
    if (line === null) { match_line_closed = true; return; }
    if (line === "relay-end") return;
    if (line === "relay-closed") match_line_closed = true;
    else if (line.startsWith("relay-in ")) match_line_inbox.push(line.slice("relay-in ".length));
  }
}

/* Plays one of the session's generators to its end, asking the test for messages wherever it must wait. */
function match_run(generator) {
  let step = generator.next();
  while (!step.done) {
    if (match_relay) match_fetch_relay(); else match_fetch();
    step = generator.next();
  }
  return step.value;
}

function match_begin() {
  headless_print(`fingerprint ${RG_FINGERPRINT.console} ${RG_FINGERPRINT.digest}\n`);
  const fingerprint = { title: match_title, console: RG_FINGERPRINT.console, digest: RG_FINGERPRINT.digest };
  let transport = match_transport;
  if (match_relay) {
    transport = new RgRelayTransport(match_line);
    match_run(match_relay_code === null ? transport.make_room() : transport.join_room(match_relay_code));
    headless_print(`room ${transport.code}\n`);
    headless_flush();
  }
  match_session = new RgLockstep(transport, fingerprint, match_host_settings);
  match_run(match_session.begin_match());
  rg_match_seed_number = match_session.seed;
  rg_local_player_number = match_session.player;
}

function match_finish() {
  for (const event of match_session.events) headless_print(`event ${event.pass} ${event.kind} ${event.player}\n`);
  for (const line of match_session.chat_lines) headless_print(`chat ${line.player} ${line.text}\n`);
  headless_finish();
}

/* A pass has ended, in the order Ruby's live driver takes it: the match's seed goes into the game's random
 * numbers once the game has set itself up, the frame's sound, the next frame begun, and then this
 * machine's buttons are sent and every player's for the pass that starts are waited for. */
function match_wait_vblank() {
  if (!match_seed_mixed) {
    rg_game_mix_seed();
    match_seed_mixed = true;
  }
  headless_write_frame_sound();
  rg_frame_begins();
  match_pass++;
  if (match_leave_pass > 0 && match_pass === match_leave_pass) {
    match_session.leave();
    match_finish();
  }
  if (match_pass >= headless_frames_to_play) match_finish();
  const held = match_pass >= match_hold_from ? match_hold : 0;
  if (match_chat_pass > 0 && match_pass === match_chat_pass) match_session.send_chat(match_chat_text);
  const masks = match_run(match_session.exchange(match_pass, held, rg_match_state_crc));
  headless_print(`pass ${match_pass} ${rg_match_state_crc()} ${headless_picture_crc(rg_screen_shown())}\n`);
  rg_players_read(masks);
}

/* The state read in or written out at this frame boundary, as the options asked: read in at the
 * first boundary, written where the frames started so far are the number asked for. */
function headless_state_at_boundary() {
  if (headless_state_in !== null) {
    const text = headless_state_in;
    headless_state_in = null;
    rg_state_read(text);
  }
  if (headless_state_out_path === null || headless_frame !== headless_state_out_after) return;
  try {
    rg_fs.writeFileSync(headless_state_out_path, rg_state_write());
  } catch (error) {
    if (error instanceof RgStopped) throw error;
    rg_fs.writeSync(2, `the state could not be written to ${headless_state_out_path}\n`);
    process.exit(1);
  }
}

/* A frame boundary, after the game has handed it back: the frame's sound, then the next frame begun,
 * shown, and its buttons read — or the run over, once it has played every frame it was asked for. */
/*
 * A boundary that only ends the frame a waiting timer's handler held up is no new frame, and one a
 * handler stopped in shows nothing yet (rg_frame_begins), as rg_headless.c's begin_frame has it, and
 * a frame's sound is written once for each time the sound moves on, as it says. */
let headless_sound_held_up = 0;
function headless_wait_vblank() {
  headless_state_at_boundary();
  if (rg_frame_ends_late()) {
    headless_write_frame_sound();
    rg_frame_begins();
  } else {
    if (!headless_sound_held_up) headless_write_frame_sound();
    if (headless_frame >= headless_frames_to_play) headless_finish();
    const held_up = rg_frame_begins();
    headless_sound_held_up = held_up;
    headless_frame++;
    if (held_up) return;
  }
  headless_print_moment(`frame ${headless_frame}`, headless_every_picture);
  headless_print("buttons?\n");
  headless_flush();
  rg_players_read(headless_players(headless_read_line()));
}

/* A line of buttons: one number for each connected player, the first player's first
 * (IR::Buttons.masks), separated by spaces, as rg_headless.c reads it. Players past
 * RG_MOST_PLAYERS are not read. */
function headless_players(line) {
  if (line === null) return [];
  const masks = [];
  for (const word of line.trim().split(/\s+/)) {
    const mask = parseInt(word, 10);
    if (Number.isNaN(mask) || masks.length >= RG_MOST_PLAYERS) break;
    masks.push(mask | 0);
  }
  return masks;
}

const headless_driver = {
  dump_variable(name, value) { headless_print(`var ${name} ${value}\n`); },
  dump_list(list) {
    const items = [];
    for (let i = 0; i < list.length; i++) items.push(list.items[rg_list_slot(list, i)]);
    headless_print(`list ${list.name}\t${items.join(" ")}\n`);
  },
  sound_logged(line) { headless_print(`sound ${line}\n`); },
};

function headless_open_or_stop(path, flags, what) {
  try {
    return rg_fs.openSync(path, flags);
  } catch (error) {
    rg_fs.writeSync(2, `the ${what} could not be written to ${path}\n`);
    process.exit(2);
  }
}

function headless_read_options(args) {
  if (args.length < 1) {
    rg_fs.writeSync(2, "give the number of frames to play, and the buttons for each frame on standard input\n");
    process.exit(2);
  }
  headless_frames_to_play = parseInt(args[0], 10);
  for (let i = 1; i < args.length; i++) {
    const option = args[i], next = args[i + 1];
    if (option === "--every-picture") {
      headless_every_picture = true;
    } else if (option === "--sound-out" && next !== undefined) {
      headless_sound_out = headless_open_or_stop(next, "w", "sound");
      i++;
    } else if (option === "--picture-out" && next !== undefined) {
      headless_picture_out = headless_open_or_stop(next, "w", "picture");
      i++;
    } else if (option === "--sound-voice" && next !== undefined) {
      rg_sound_hear_only(parseInt(next, 10));
      i++;
    } else if (option === "--sequencer-first-tick" && next !== undefined) {
      rg_sound_start_sequencer_at(parseInt(next, 10));
      i++;
    } else if (option === "--save" && next !== undefined) {
      i++;
      if (rg_save_size() === 0) continue;
      headless_save_path = next;
      if (rg_fs.existsSync(next)) {
        const kept = rg_fs.readFileSync(next);
        if (kept.length !== rg_save_size()) {
          rg_fs.writeSync(2, `the file at ${next} is not this game's save memory, which is ${rg_save_size()} bytes\n`);
          process.exit(2);
        }
        rg_save_bytes().set(kept);
      }
    } else if (option === "--save-cut-after" && next !== undefined) {
      rg_save_cut_power_after(parseInt(next, 10));
      i++;
    } else if (option === "--held-from-power-on" && next !== undefined) {
      rg_players_held_from_power_on(headless_players(next));
      i++;
    } else if (option === "--match-host" && i + 4 < args.length) {
      match_enabled = true;
      match_host_settings = { seed: parseInt(args[i + 1], 10), input_delay: parseInt(args[i + 2], 10),
                              checkpoint_every: parseInt(args[i + 3], 10), players: parseInt(args[i + 4], 10) };
      i += 4;
    } else if (option === "--match-join") {
      match_enabled = true;
    } else if (option === "--chat-at" && i + 2 < args.length) {
      match_chat_pass = parseInt(next, 10);
      match_chat_text = args[i + 2];
      i += 2;
    } else if (option === "--leave-at" && next !== undefined) {
      match_leave_pass = parseInt(next, 10);
      i++;
    } else if (option === "--relay-make") {
      match_relay = true;
    } else if (option === "--relay-join" && next !== undefined) {
      match_relay = true;
      match_relay_code = next;
      i++;
    } else if (option === "--you" && next !== undefined) {
      match_you = parseInt(next, 10);
      i++;
    } else if (option === "--title" && next !== undefined) {
      match_title = next;
      i++;
    } else if (option === "--hold" && next !== undefined) {
      match_hold = parseInt(next, 10);
      i++;
    } else if (option === "--hold-from" && next !== undefined) {
      match_hold_from = parseInt(next, 10);
      i++;
    } else if (option === "--clock-at" && i + 3 < args.length) {
      rg_clock_starts_at(parseInt(args[i + 1], 10), parseInt(args[i + 2], 10), parseInt(args[i + 3], 10));
      i += 3;
    } else if (option === "--state-out" && next !== undefined) {
      headless_state_out_path = next;
      i++;
    } else if (option === "--state-out-after" && next !== undefined) {
      headless_state_out_after = parseInt(next, 10);
      i++;
    } else if (option === "--state-in" && next !== undefined) {
      try {
        headless_state_in = rg_fs.readFileSync(next, "utf8");
      } catch (error) {
        rg_fs.writeSync(2, `the state at ${next} could not be read\n`);
        process.exit(2);
      }
      i++;
    } else if (option === "--start-file" && next !== undefined) {
      let bytes = null;
      try {
        bytes = rg_fs.readFileSync(next);
      } catch (error) {
        /* missing, a folder, or not ours to read: said as the C and the Ruby say it */
      }
      if (bytes === null) {
        rg_fs.writeSync(2, `the file at ${next} could not be read\n`);
        process.exit(2);
      }
      rg_start_file_hand(bytes);
      i++;
    }
  }
}

/* Plays the game: each time rg_game_pass gives back 1, a frame has ended (its routines are
 * resumable, Computer::Resumable). A game that stops — halted, gone wrong, or run out of program —
 * ends the run. */
function rg_driver_start() {
  rg_active_driver = headless_driver;
  headless_read_options(process.argv.slice(2));
  try {
    if (match_enabled) match_begin();
    while (rg_game_pass()) (match_enabled ? match_wait_vblank() : headless_wait_vblank());
  } catch (error) {
    /* The match's errors exist only in a game for several players, which is the only one a match plays. */
    if (match_enabled && (error instanceof RgDesync || error instanceof RgRefused || error instanceof RgConnectionLost ||
        error instanceof RgMatchCutOff ||
        error instanceof RgRoomRefused || error instanceof RgVersionMismatch || error instanceof RgBadMessage ||
        error instanceof RgMessageVersionMismatch)) {
      headless_flush();
      rg_fs.writeSync(2, `${error.message}\n`);
      process.exit(error instanceof RgDesync ? 4 : 5);
    }
    if (!(error instanceof RgStopped)) throw error;
    if (error.went_wrong) {
      headless_flush();
      rg_fs.writeSync(2, `${error.message}\n`);
      process.exit(RG_GAME_WENT_WRONG);
    }
  }
  headless_finish();
}
