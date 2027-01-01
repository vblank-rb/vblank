/*
 * The runtime in a browser: the picture in a <canvas>, the keyboard and any controller as the
 * gamepad, the sound through Web Audio, and the save memory kept between visits. The native
 * runtime's window (rg_sdl.c) does the same with SDL, and the frame goes the same way here: the
 * frame's sound is played, the next frame begins, its picture is shown, and its buttons are read.
 *
 * A browser cannot be made to wait inside a script, so the game is asked for one frame at a time
 * (rg_game_pass, which carries on from where it stopped; see Printer), whenever the browser is about to draw — about sixty times a
 * second, more on a faster monitor, so a frame of the game is played only once a sixtieth of a
 * second has gone by since the last.
 *
 * This file is inside createGame(host) (see JS#factory), so each game made has all of it — and
 * every game's state — to itself. Everything it uses that a page might want otherwise comes from
 * +host+, and everything left out is what a page of its own would want:
 *
 *   canvas             where the picture goes: the one thing a host must give
 *   keys               false to leave the keyboard alone (true)
 *   keyTarget          what to hear keys on (the window); a canvas given tabindex="0" keeps two
 *                      games on one page from hearing each other
 *   keyMap             { browser key code: button name } in place of PAGE_KEYS and the game's own keys
 *   menu               true for the window menu, hotkeys and remembered settings of a computer's
 *                      build (rg_page_menu.js), over +keyMap+; the page VBlank writes sets it
 *   gamepads           false to leave controllers alone (true)
 *   storage            where the save is kept: anything with getItem and setItem (the browser's
 *                      localStorage), or null to keep nothing
 *   saveKey            the name it is kept under ("vblank-save:" and the game's title)
 *   audio              false for no sound, or a Web Audio context of the host's (one made on the
 *                      first key or click, as a browser allows)
 *   fullscreenKey      the key that fills the screen ("KeyF"), or null for none
 *   fullscreenElement  what fills the screen (the canvas): a part of the page holding the canvas
 *                      and whatever else has to come with it, such as buttons on the screen
 *   pauseWhenUnfocused false to play on while another window has the keyboard (true)
 *   autostart          false to wait for start() (true)
 *   startFile          the bytes (a Uint8Array) of the file a game reads as it starts, if it reads one
 *   uncapped           true to play as fast as the page can go, showing the last picture of each batch
 *   menuOpen           true to start with the window menu open (a menu must be on)
 *   frames             who gives the game its frames, { ask(tick) -> id, cancel(id) }, in place of
 *                      the browser's requestAnimationFrame: a game played where there is no window
 *                      (a worker, as a shell's unpacking is: rg_shell.js) is given a timer
 *   data               for a game built with its data separate (--data=separate): where its data
 *                      file is (beside the script or module, or beside the page), or its bytes
 *                      already in hand as an ArrayBuffer or Uint8Array
 *   onMessage(kind, text)   what the game would say: "controller" (which are connected, and whose
 *                      each is),
 *                      "save_cleared" (the browser cleared the game's save),
 *                      "save_not_read" (the kept save cannot be read), "keyboard" (to
 *                      click the game, or null once it has the keyboard) and "stopped" (why
 *                      a game that went wrong stopped)
 *
 * and createGame gives back the game to steer: start, pause, resume, stop, press and release a
 * button by name, for player 1 or a player named after it (press("a", 2); a press counts for the
 * next frame even if it is released before then, as a tapped key does), setKeyMap (a player's keys
 * as { browser key code: button name }, or null for the page's own again, on a page with no menu),
 * readSave and writeSave, readState (every variable and list, by name),
 * setPauseWhenUnfocused, toggleFullscreen, canFillScreen,
 * paused, title, saveSize (the save memory's bytes, 0 for a game with none), keepsSave (whether the
 * page keeps the save between visits),
 * finished — a promise that settles with { wentWrong, message } when the game stops — and ready,
 * which settles once the game has what it needs to play its first frame (its data file).
 */

const PAGE_FRAME_MS = 1000 * RG_CONSOLE_TICKS_A_FRAME / RG_CONSOLE_TICKS_A_SECOND; /* the console's frame, by its clock */

/* A list of bytes (rg_list_new's width 1) as a Uint8Array of its items in order, copied from its
 * storage in at most two pieces, since the list may start part way along and come round. */
function page_list_bytes(list) {
  const stored = new Uint8Array(list.items.buffer, list.items.byteOffset, list.capacity);
  const bytes = new Uint8Array(list.length);
  const first = Math.min(list.length, list.capacity - list.front);
  bytes.set(stored.subarray(list.front, list.front + first), 0);
  if (first < list.length) bytes.set(stored.subarray(0, list.length - first), first);
  return bytes;
}

/* Every console's buttons by name, in the order rg_players_read takes them, a bit each
 * (IR::Buttons::NAMES). */
const PAGE_BUTTONS = ["a", "b", "select", "start", "right", "left", "up", "down", "r", "l", "x", "y", "c", "l2", "r2"];

/* A controller's triggers, by the browser's standard numbers (buttons 6 and 7, whose value is how
 * far each is pulled, 0 to 1). One counts as held from RG_TRIGGER_HELD_FROM percent
 * (IR::Buttons::HELD_FROM, written ahead of the runtime and the same in every window). */
const PAGE_TRIGGERS = [6, 7];

/* How far controller button +button+ (the browser's, by +number+) is pulled, in percent: a trigger
 * by its value, any other all or nothing. */
function page_pad_percent(button, number) {
  if (!button) return 0;
  if (PAGE_TRIGGERS.includes(number)) return Math.floor((button.value || 0) * 100);
  return button.pressed ? 100 : 0;
}

/* How far L2 or R2 (+name+) is pulled kept in a player's number +mask+, above the buttons' bits,
 * RG_PULL_BITS a trigger from RG_PULL_SHIFT (IR::Buttons.pull_shift): the furthest given, of any key
 * or controller of the player's (IR::Buttons.pulls). Gives the number. */
const PAGE_PULL_FIELD = (1 << RG_PULL_BITS) - 1;
function page_pull_shift(name) { return RG_PULL_SHIFT + RG_PULL_BITS * (PAGE_BUTTONS.indexOf(name) - PAGE_BUTTONS.indexOf("l2")); }
function page_pull_of(mask, name) { return (mask >>> page_pull_shift(name)) & PAGE_PULL_FIELD; }
function page_keep_pull(mask, name, percent) {
  const shift = page_pull_shift(name);
  return percent > page_pull_of(mask, name) ? (mask & ~(PAGE_PULL_FIELD << shift)) | (percent << shift) : mask;
}

/* A key for L2 or R2 pulls it all the way, whatever a controller says: +mask+ with each held key's
 * trigger kept at 100. */
function page_keys_pull_fully(mask) {
  let pulled = mask;
  for (const name of ["l2", "r2"]) if (mask & page_bit(name)) pulled = page_keep_pull(pulled, name, 100);
  return pulled;
}

/* Whether the game's console has the button +name+ (RG_CONSOLE_BUTTONS, written ahead of the
 * runtime): only those are read and shown in the menu, so W, Q and C press nothing for the Advance. */
function page_console_has(name) {
  const at = PAGE_BUTTONS.indexOf(name);
  return at >= 0 && ((RG_CONSOLE_BUTTONS >> at) & 1) === 1;
}

/* The window's keys: the arrows, X for A, Z for B, Enter for Start, Backspace or right Shift for
 * Select, A for L and S for R; and on a console that has them, W for X, Q for Y, C for C, and E and
 * R for L2 and R2 (Live::Settings::BUTTONS). */
const PAGE_KEYS = { KeyX: "a", KeyZ: "b", Backspace: "select", ShiftRight: "select", Enter: "start",
  ArrowRight: "right", ArrowLeft: "left", ArrowUp: "up", ArrowDown: "down", KeyS: "r", KeyA: "l",
  KeyW: "x", KeyQ: "y", KeyC: "c", KeyE: "l2", KeyR: "r2" };

/* The keys a keyboard player of a game that seats two or more starts on, { code: button name },
 * from the list the game was built with (rg_game_keyboard, laid out as
 * IR::ComputerControls.keyboard_numbers says: FIRST_PLAYER_KEYS and SECOND_PLAYER_KEYS), for the
 * buttons the console has. Players 3 and 4 are controllers only, and a game for one player has no
 * list: its keys are PAGE_KEYS. */
function page_player_keys(player) {
  const keys = {};
  const list = rg_game_keyboard;
  for (let i = 0; i < list[0]; i++) {
    const button = PAGE_BUTTONS[list[2 + 3 * i]];
    if (list[1 + 3 * i] === player && page_console_has(button)) keys[page_key_code(list[3 + 3 * i])] = button;
  }
  return keys;
}

/* Whether the game seats two or more players (rg_game_seats, 0 for none named): only then is each
 * controller a player of its own, and do two players have keys of their own. Any other game plays
 * with every controller and key player 1's. */
function page_several_players() { return rg_game_seats[0] > 1; }

/* How many players the game seats: a game that names none seats one. */
function page_seated() { return Math.max(rg_game_seats[0], 1); }

/* +player+, where the game seats one of that number, or a plain error naming +verb+. */
function page_player(player, verb) {
  const seated = page_seated();
  if (Number.isInteger(player) && player >= 1 && player <= seated) return player;
  const people = seated === 1 ? `1 player, so ${verb} takes 1` : `${seated} players, so ${verb} takes 1 to ${seated}`;
  throw new Error(`There is no player ${player}. This game seats ${people}.`);
}

/* Each controller is a player: one connected takes the lowest player no controller has, from
 * player 1 up, and keeps it while it stays connected; one taken out leaves its player free for the
 * next. +seats+ is each controller's player by the browser's index for it. Gives the player. */
function page_seat(seats, index) {
  if (!seats.has(index)) {
    const taken = new Set(seats.values());
    let player = 1;
    while (taken.has(player)) player += 1;
    seats.set(index, player);
  }
  return seats.get(index);
}

/* The players' buttons, a number each, as long as the last player holding one (at least one), as
 * rg_players_read takes them. */
function page_masks_through_last_held(masks) {
  let count = 1;
  masks.forEach((mask, at) => { if (mask) count = at + 1; });
  return masks.slice(0, count);
}

/* The browser's standard number for a controller button, by SDL's number for it, and the
 * triggers' after them (IR::ComputerControls::PADS). */
const PAGE_PAD_BY_SDL = [0, 1, 2, 3, 8, 16, 9, 10, 11, 4, 5, 12, 13, 14, 15, 6, 7];

/* A controller's buttons, by the numbers the browser's "standard" layout gives them (the layout
 * nearly every controller is reported in), to the console's: the bottom face button is A and the
 * right one B, as an Xbox controller labels them, the shoulder buttons are L and R, and the d-pad
 * is the d-pad. X is the top face button and Y the left, as a Super Nintendo controller has
 * them, and C the left too: beside a C, Y is elsewhere (RG_Y_PAD_BUTTON). L2 and R2 are the
 * triggers. */
const PAGE_PAD_BUTTONS = [[0, "a"], [1, "b"], [8, "select"], [9, "start"], [15, "right"], [14, "left"], [12, "up"],
  [13, "down"], [5, "r"], [4, "l"], [3, "x"], [PAGE_PAD_BY_SDL[RG_Y_PAD_BUTTON], "y"], [2, "c"], [6, "l2"], [7, "r2"]];

/* The browser's name for a key, by its USB number (SDL's scancode), for the keys a game can add
 * (IR::ComputerControls::KEYS). */
const PAGE_KEY_CODES_BY_NUMBER = { 40: "Enter", 41: "Escape", 42: "Backspace", 43: "Tab", 44: "Space", 45: "Minus", 46: "Equal",
  47: "BracketLeft", 48: "BracketRight", 49: "Backslash", 51: "Semicolon", 52: "Quote", 53: "Backquote", 54: "Comma", 55: "Period",
  56: "Slash", 79: "ArrowRight", 80: "ArrowLeft", 81: "ArrowDown", 82: "ArrowUp", 224: "ControlLeft", 225: "ShiftLeft",
  226: "AltLeft", 228: "ControlRight", 229: "ShiftRight", 230: "AltRight" };

function page_key_code(number) {
  if (number >= 4 && number <= 29) return `Key${String.fromCharCode(65 + number - 4)}`;
  if (number >= 30 && number <= 38) return `Digit${number - 29}`;
  if (number === 39) return "Digit0";
  return PAGE_KEY_CODES_BY_NUMBER[number] || null;
}

/* The keys and controller buttons the game adds to the page's layout (Builder::Input#computer_keys
 * and #computer_gamepad), read from the list it was built with (rg_game_controls, laid out as
 * IR::ComputerControls.runtime_numbers says): { keys: [[code, button]], pads: [[number, button]] }. They are
 * added to PAGE_KEYS and PAGE_PAD_BUTTONS, never in place of one, and with the menu on they are
 * where a player's keys start and where Reset puts them (rg_page_menu.js). A page's own keyMap
 * replaces them with the rest. */
function page_game_controls() {
  const keys = [];
  const pads = [];
  const list = rg_game_controls;
  for (let i = 0; i < list[0]; i++) {
    const button = PAGE_BUTTONS[list[1 + 3 * i]];
    const code = list[3 + 3 * i];
    if (list[2 + 3 * i] === 0) {
      const name = page_key_code(code);
      if (name) keys.push([name, button]);
    } else if (PAGE_PAD_BY_SDL[code] !== undefined) {
      pads.push([PAGE_PAD_BY_SDL[code], button]);
    }
  }
  return { keys, pads };
}

/* How far the left stick goes, out of 1, before it counts as the d-pad. A stick at rest seldom
 * reads exactly 0, and a worn one rests well off it, so a little way counts as nothing. */
const PAGE_STICK_DEAD_ZONE = 0.5;

const PAGE_NO_CONTROLLER = "To use a controller, connect it and press a button on it.";
const PAGE_CONTROLLER_REFUSED = "This page is not allowed to use a controller.";
const PAGE_CONTROLLER_UNKNOWN = "The page does not know where the buttons of this controller are.";
const PAGE_SAVE_NOT_KEPT = "The save cannot be kept. The page's storage is full or cannot be written to.";
const PAGE_SAVE_CLEARED = "This browser cleared the game's save. The game starts with a new save.";
const PAGE_SAVE_NOT_READ = "This browser holds a save that the game cannot read. The game starts with a new save and does " +
  "not keep it, so the old save stays as it is. To replace it, use Import save.";
const PAGE_SAVE_MARKER_SECONDS = 400 * 24 * 60 * 60; /* the longest a browser keeps a cookie */
const PAGE_CLICK_TO_PLAY = "Click the game to play.";

function page_key_taken_words(code, owner, button, player) {
  return `${code} is a key of player ${owner} (${button}) already. A key belongs to one player. To fix this, give player ` +
    `${player} another key, or first give player ${owner} a map without ${code}.`;
}

function page_bit(name) {
  const at = PAGE_BUTTONS.indexOf(name);
  if (at < 0) throw new Error(`There is no button called ${name}. The buttons are ${PAGE_BUTTONS.join(", ")}.`);
  return 1 << at;
}

/* The browser's own storage for this page, or null where it keeps none (a page opened in some
 * browsers' private windows refuses when asked). */
function page_default_storage() {
  try {
    return typeof localStorage === "undefined" ? null : localStorage;
  } catch (error) {
    return null;
  }
}

function page_create(host) {
  if (!host.canvas || !host.canvas.getContext) {
    throw new Error("createGame needs a canvas to draw on: createGame({ canvas: document.querySelector(\"canvas\") }).");
  }
  const canvas = host.canvas;
  const context = canvas.getContext("2d");
  const image = context.createImageData(RG_WHOLE_WIDTH, RG_WHOLE_HEIGHT);
  const say = host.onMessage || (() => {});
  const game_controls = page_game_controls();
  const several_players = page_several_players();
  const console_keys = several_players ? page_player_keys(1)
    : Object.fromEntries(Object.entries(PAGE_KEYS).filter(([, button]) => page_console_has(button)));
  const console_pads = PAGE_PAD_BUTTONS.filter(([, button]) => page_console_has(button));
  /* Each player's keys on a page with no menu, from player 1: the page's own, until the host sets
   * others (setKeyMap). A host's own keyMap option leaves player 2 none. */
  const page_key_maps = [host.keyMap || { ...console_keys, ...Object.fromEntries(game_controls.keys) },
    host.keyMap ? {} : page_player_keys(2)];
  const key_maps = [...page_key_maps];
  const page_pad_buttons = host.keyMap ? console_pads : console_pads.concat(game_controls.pads);
  const fullscreen_key = host.fullscreenKey === undefined ? "KeyF" : host.fullscreenKey;
  const storage = host.storage === undefined ? page_default_storage() : host.storage;
  /* The menu, the hotkeys and what a player keeps: a page VBlank wrote asks for them (rg_mount.js).
   * A page of the host's own has keys of its own to think of, so it asks if it wants them. */
  const has_menu = Boolean(host.menu && RG_PAGE_MENU);
  const player = has_menu ? page_settings(storage, () => draw_menu(), game_controls) : null;
  /* Save states are kept in the page's storage, a state a key, under the game's title and code: the
   * code is stable when the game is built again, and tells two games of one title apart. A page with no
   * storage keeps none, and its menu has no Save or Load. */
  const state_key = (slot) => `vblank-state:${rg_title()}:${RG_GAME_CODE}:${slot}`;
  let state_asked = null; /* the save or load the player asked for, done at the next frame boundary */
  const states = !has_menu || !storage || !RG_PAGE_MENU.headings.some((heading) => heading.states) ? {} : {
    state(action, slot) { state_asked = { action, slot }; },
    state_text(slot) {
      const kept = read_state(slot);
      return kept === null ? "Empty" : page_time_words(kept.at);
    },
  };
  const menu = has_menu ? page_menu(player, { fullscreen() { toggle_fullscreen(); }, quit() { menu.toggle(); handle.stop(); present_stopped(); },
    variables: game_variables, status: status_lines, frame_work() { return frame_work; }, gamepads: connected_seats, ...states }) : null;
  let paused_by_key = false;
  let fast_held = false;
  if (player) {
    /* What the page could not use of what it kept is shown over the picture, named, until a button
     * answers it, as a computer's window shows it for its settings file. */
    const problems = player.read_kept();
    menu.problems = problems.length ? [`${PAGE_SETTINGS_KEY}, in this site's storage:`, ...problems] : [];
  }
  const save_key = host.saveKey || `vblank-save:${rg_title()}`;
  const left_samples = new Int16Array(RG_SOUND_FRAME_MOST);
  const right_samples = new Int16Array(RG_SOUND_FRAME_MOST);
  const page_unfocused = () => typeof document !== "undefined" && document.hasFocus && !document.hasFocus();

  /* Everything the game listens to, so a game that stops can let go of all of it (release_page). */
  const listening = [];
  function listen_to(target, type, listener) {
    target.addEventListener(type, listener);
    listening.push([target, type, listener]);
  }
  function release_page() {
    for (const [target, type, listener] of listening.splice(0)) target.removeEventListener(type, listener);
  }

  let audio = host.audio && host.audio !== true ? host.audio : null;
  let sound_at = 0;
  /* The buttons the keys hold and have tapped, each player's, from player 1. */
  const keys_down = new Array(RG_MOST_PLAYERS).fill(0);
  const keys_tapped = new Array(RG_MOST_PLAYERS).fill(0);
  /* Each key down now, by its code, as what it was when it went down: whose, and which button. */
  const held_keys = new Map();
  const pads = page_pads(host); /* the one reader of the controllers */
  const pad_seats = new Map(); /* each controller's player, by its index (page_seat) */
  let controllers_said = null; /* the words last said about them */
  /* ...and the buttons the host's own code holds and has tapped (press), each player's. */
  const pressed_by_caller = new Array(RG_MOST_PLAYERS).fill(0);
  const tapped_by_caller = new Array(RG_MOST_PLAYERS).fill(0);
  let pause_when_unfocused = host.pauseWhenUnfocused !== false;
  let paused_by_caller = false;
  let paused_by_focus = false;
  let started = false;
  let stopped = false;
  let finish;
  const finished = new Promise((resolve) => { finish = resolve; });

  rg_active_driver = { dump_variable() {}, dump_list() {}, sound_logged() {} };
  /* A game that reads a file as it starts (a data pack, or a copy to unpack) is handed it here. */
  if (host.startFile) rg_start_file_hand(host.startFile);

  /* --- the save --- */

  /* A browser that clears a page's storage when the computer runs short clears localStorage and
   * IndexedDB together, so nothing kept there can say a save was lost. Cookies it keeps apart, so
   * when the page writes a save it sets a cookie too, and a visit that finds the cookie and no save
   * knows the save was cleared. Only the browser's own localStorage is marked: a host that hands in
   * its own storage keeps its own business. A page opened from a disk (file:) may keep no cookies,
   * and Safari may clear them with the rest; there the page says nothing rather than something false. */
  const browser_storage = host.storage === undefined && storage !== null;
  const save_marker = `vblank-kept-${encodeURIComponent(save_key)}`; /* the cookie's name */
  let marked_save = false;
  let asked_to_keep = false;
  /* A kept save the game did not read is never written over, unless the player imports
   * one. */
  let save_not_read = false;

  function save_marker_set() {
    try {
      return typeof document !== "undefined" && document.cookie.split("; ").includes(`${save_marker}=1`);
    } catch (error) {
      return false;
    }
  }

  function mark_save_kept() {
    if (marked_save || typeof document === "undefined") return;
    marked_save = true;
    try {
      document.cookie = `${save_marker}=1; max-age=${PAGE_SAVE_MARKER_SECONDS}; path=/; SameSite=Lax`;
    } catch (error) {
      /* no cookies here: the page never warns */
    }
  }

  function forget_save_marker() {
    if (typeof document === "undefined") return;
    try {
      document.cookie = `${save_marker}=; max-age=0; path=/; SameSite=Lax`;
    } catch (error) {
      /* no cookies here */
    }
    marked_save = false;
  }

  /* Asks the browser to keep this page's data even when the computer runs short of space, once a page. */
  function ask_to_keep_storage() {
    if (asked_to_keep || typeof navigator === "undefined" || !navigator.storage || typeof navigator.storage.persist !== "function") return;
    asked_to_keep = true;
    try {
      navigator.storage.persist().catch(() => {});
    } catch (error) {
      /* a browser that refuses is played on */
    }
  }

  function load_save() {
    if (rg_save_size() === 0 || !storage) return;
    try {
      const kept = storage.getItem(save_key);
      if (!kept) {
        if (browser_storage && save_marker_set()) {
          say("save_cleared", PAGE_SAVE_CLEARED);
          forget_save_marker();
        }
        return;
      }
      if (!rg_save_take_file(Uint8Array.from(atob(kept), (char) => char.charCodeAt(0)))) leave_save_unread();
    } catch (error) {
      /* a browser that cannot say what it keeps: the game plays from a new save */
      leave_save_unread();
    }
  }

  function leave_save_unread() {
    save_not_read = true;
    say("save_not_read", PAGE_SAVE_NOT_READ);
  }

  /* Keeps the save in storage. Gives whether it went in: false with no storage, or when it threw. */
  function write_save() {
    if (!storage || save_not_read) return false;
    try {
      let text = "";
      for (const byte of rg_save_bytes()) text += String.fromCharCode(byte);
      storage.setItem(save_key, btoa(text));
      rg_save_file_written();
      if (browser_storage && rg_save_size() > 0) {
        mark_save_kept();
        ask_to_keep_storage();
      }
      return true;
    } catch (error) {
      /* tried again when the save is next due */
      return false;
    }
  }

  /* --- the picture: fifteen bits a pixel, each channel widened to eight --- */

  /* Every colour the console can show, finished: the five bits of each channel widened to eight by
   * repeating its top bits underneath ((c << 3) | (c >> 2)), so the brightest is 255 and not 248,
   * and an opaque alpha. The canvas's bytes are viewed as one 32-bit number a pixel, and a number
   * written is its four bytes in the order the machine keeps them, which on every machine a
   * browser runs on has the lowest byte first: red is the lowest byte, then green, blue, and alpha
   * the top one. */
  const finished_colors = new Uint32Array(0x8000);
  for (let color = 0; color < finished_colors.length; color++) {
    const red = color & 0x1F, green = (color >> 5) & 0x1F, blue = (color >> 10) & 0x1F;
    finished_colors[color] = (255 << 24 | (((blue << 3) | (blue >> 2)) << 16) | (((green << 3) | (green >> 2)) << 8) |
                              ((red << 3) | (red >> 2))) >>> 0;
  }
  const image_words = new Uint32Array(image.data.buffer);
  const picture_up = new Uint16Array(RG_WHOLE_WIDTH * RG_WHOLE_HEIGHT); /* what the canvas shows */
  let canvas_has_a_picture = false;

  /* A picture that is the one already on the canvas is not put there again. It is the whole screen,
   * with the border round a game shown in one (rg_screen_framed). */
  function present() {
    const pixels = rg_screen_framed();
    if (canvas_has_a_picture) {
      let at = 0;
      while (at < pixels.length && pixels[at] === picture_up[at]) at++;
      if (at === pixels.length) return;
    }
    for (let i = 0; i < pixels.length; i++) image_words[i] = finished_colors[pixels[i] & 0x7FFF];
    picture_up.set(pixels);
    canvas_has_a_picture = true;
    context.putImageData(image, 0, 0);
  }

  /* A page cannot close its own tab, so a game quit from the menu leaves its last picture up, dimmed
   * to a quarter, with RG_PAGE_MENU.stopped's words lit white over it in the middle of the screen:
   * they say the game has stopped and to reload the page. */
  function present_stopped() {
    const words = RG_PAGE_MENU.stopped;
    const left = Math.max(0, (RG_WHOLE_WIDTH - words.width) >> 1);
    const top = Math.max(0, (RG_WHOLE_HEIGHT - words.height) >> 1);
    /* Each five-bit channel shifted down two, as one number: the bits that cross into the channel
     * below are masked off. */
    for (let i = 0; i < picture_up.length; i++) image_words[i] = finished_colors[(picture_up[i] >> 2) & 0x1CE7];
    const white = finished_colors[0x7FFF];
    for (let at = 0; at < words.points.length; at += 2) {
      const x = left + words.points[at], y = top + words.points[at + 1];
      if (x < RG_WHOLE_WIDTH && y < RG_WHOLE_HEIGHT) image_words[y * RG_WHOLE_WIDTH + x] = white;
    }
    context.putImageData(image, 0, 0);
  }

  /* --- the sound --- */

  /* The sound is played by a worklet where the browser has one. A worklet is a little program
   * that runs on the browser's audio thread, which keeps going whatever the page is busy with: a
   * frame's sound is handed to it as a message and waits in a ring of samples, so a frame the page
   * is late with is covered by what is already waiting, where a sound scheduled from the page one
   * frame at a time is a gap the moment the page is late. It also makes nothing for the browser to
   * collect: the old way made two objects for every frame, sixty times a second.
   *
   * The worklet runs at the sound device's rate and the game makes sound at RG_SOUND_RATE, so
   * each sample the device is given is read from between two of the game's, which plays the sound
   * at the right pitch on any device: one this page makes, which is asked for the game's own rate and
   * so reads each sample as it is, and one a host handed in at whatever rate it has. A device that
   * ran dry waits for a little sound to be ready before it starts again, and one with more waiting
   * than it should have lets the oldest go, so the sound never falls far behind the game.
   *
   * Its code is written here and loaded from a Blob, since the game is one file. A browser that has
   * no worklets (a page that is not served over https or from localhost is not a secure context),
   * or a page whose content security policy refuses a Blob, plays each frame's sound the old way,
   * as buffers scheduled one after another (play_in_buffers). */
  const SPEAKER_NAME = "vblank-speaker";
  const SPEAKER_CODE = `
    class VBlankSpeaker extends AudioWorkletProcessor {
      constructor(options) {
        super();
        this.rate = options.processorOptions.rate;
        this.step = this.rate / sampleRate; /* the game's samples used up for each one the device is given */
        this.size = Math.ceil(this.rate * 2);
        this.left = new Float32Array(this.size);
        this.right = new Float32Array(this.size);
        this.written = 0; /* the game's samples taken in, ever */
        this.read = 0; /* how far through them the device has got: a fraction, the game's samples being read in between */
        this.priming = true; /* waiting for a little sound to be ready before playing */
        this.port.onmessage = (event) => this.take(event.data.left, event.data.right);
      }
      take(left, right) {
        for (let i = 0; i < left.length; i++) {
          this.left[(this.written + i) % this.size] = left[i];
          this.right[(this.written + i) % this.size] = right[i];
        }
        this.written += left.length;
        if (this.written - this.read > this.rate * 0.25) this.read = this.written - this.rate * 0.05;
      }
      process(inputs, outputs) {
        const out = outputs[0];
        const left = out[0], right = out[1] || out[0];
        for (let i = 0; i < left.length; i++) {
          const waiting = this.written - this.read;
          if (this.priming && waiting >= this.rate * 0.05) this.priming = false;
          if (this.priming || waiting < 2) {
            this.priming = true;
            left[i] = 0;
            right[i] = 0;
            continue;
          }
          const first = Math.floor(this.read), share = this.read - first;
          const a = first % this.size, b = (first + 1) % this.size;
          left[i] = this.left[a] + (this.left[b] - this.left[a]) * share;
          right[i] = this.right[a] + (this.right[b] - this.right[a]) * share;
          this.read += this.step;
        }
        return true;
      }
    }
    registerProcessor(${JSON.stringify(SPEAKER_NAME)}, VBlankSpeaker);
  `;

  let speaker = null; /* the worklet's node, once it is playing */
  let speaker_loading = false;
  let speaker_cannot_load = false;

  /* Starts loading the worklet for the sound device, once. Until it is ready a frame's sound is made
   * and dropped, which still moves every voice on; if it cannot load, the old way takes over. */
  function load_speaker() {
    if (!audio || speaker || speaker_loading || speaker_cannot_load) return;
    if (!audio.audioWorklet || typeof AudioWorkletNode === "undefined" || typeof Blob === "undefined" ||
        typeof URL === "undefined" || typeof URL.createObjectURL !== "function") {
      speaker_cannot_load = true;
      return;
    }
    let address;
    try {
      address = URL.createObjectURL(new Blob([SPEAKER_CODE], { type: "text/javascript" }));
    } catch (error) {
      speaker_cannot_load = true;
      return;
    }
    speaker_loading = true;
    audio.audioWorklet.addModule(address).then(() => {
      const node = new AudioWorkletNode(audio, SPEAKER_NAME, {
        numberOfInputs: 0, numberOfOutputs: 1, outputChannelCount: [2], processorOptions: { rate: RG_SOUND_RATE },
      });
      node.connect(audio.destination);
      speaker = node;
    }).catch(() => {
      speaker_cannot_load = true;
    }).finally(() => {
      speaker_loading = false;
      URL.revokeObjectURL(address);
    });
  }

  /* How loud the player has it, out of 1, by rg_window_gain's rule: the square of the volume, since
   * an ear hears a sound's power. */
  function sound_gain() {
    if (!player) return 1;
    return player.now.muted ? 0 : (player.now.volume * player.now.volume) / 10000;
  }

  /* The frame's sound, sent to play straight after the frame before's. A browser plays nothing
   * until somebody has clicked or pressed a key on the page, so until then it is made and
   * dropped, which still moves every voice on. */
  function play_sound() {
    const count = rg_sound_render_frame(left_samples, right_samples);
    if (!audio || audio.state !== "running" || count === 0) return;
    load_speaker(); /* a device the host handed in is loaded for here, since nothing has been clicked */
    if (speaker) {
      const left = new Float32Array(count), right = new Float32Array(count);
      const gain = sound_gain() / 32768;
      for (let i = 0; i < count; i++) {
        left[i] = left_samples[i] * gain;
        right[i] = right_samples[i] * gain;
      }
      speaker.port.postMessage({ left, right }, [left.buffer, right.buffer]);
    } else if (speaker_cannot_load) {
      play_in_buffers(count);
    }
  }

  /* Each frame's sound a buffer of its own, scheduled to start where the one before ends. */
  function play_in_buffers(count) {
    const buffer = audio.createBuffer(2, count, RG_SOUND_RATE);
    const left = buffer.getChannelData(0), right = buffer.getChannelData(1);
    const gain = sound_gain() / 32768;
    for (let i = 0; i < count; i++) {
      left[i] = left_samples[i] * gain;
      right[i] = right_samples[i] * gain;
    }
    const source = audio.createBufferSource();
    source.buffer = buffer;
    source.connect(audio.destination);
    const now = audio.currentTime;
    if (sound_at < now + 0.02 || sound_at > now + 0.25) sound_at = now + 0.05;
    source.start(sound_at);
    sound_at += count / RG_SOUND_RATE;
  }

  function start_sound() {
    if (host.audio === false) return;
    if (!audio && typeof window !== "undefined") {
      const Context = window.AudioContext || window.webkitAudioContext;
      if (Context) audio = made_at_game_rate(Context);
    }
    load_speaker();
    /* A device a click made while the game is paused waits with the game. */
    match_sound();
  }

  /* A sound device at the game's own rate, so that nothing has to be read in between: asked for, and
   * the browser's own where it will not give one. */
  function made_at_game_rate(Context) {
    try {
      return new Context({ sampleRate: RG_SOUND_RATE });
    } catch (error) {
      return new Context();
    }
  }

  function tab_hidden() { return typeof document !== "undefined" && document.hidden; }

  /* The sound waits while the game does: paused, or in a tab behind another. */
  function match_sound() {
    if (!audio) return;
    if ((is_paused() || tab_hidden()) && audio.state === "running") audio.suspend();
    else if (!is_paused() && !tab_hidden() && audio.state === "suspended") audio.resume();
  }

  /* --- pausing --- */

  function is_paused() { return paused_by_caller || paused_by_focus || paused_by_key || Boolean(menu && menu.open); }

  /* What is over the game, as the player's settings set it now. */
  function draw_menu() {
    if (menu) page_menu_draw(canvas, menu);
  }

  /* What the page is doing, shown in the top right corner as Live::Menu#draw_status shows it: the frame
   * rate, how long the game's own work took a frame (the developer's reading), and PAUSED or the speed
   * of fast forward. */
  function status_lines() {
    const status = [];
    if (player.now.frame_rate) status.push(`${Math.round(frames_a_second)} fps`);
    if (player.now.frame_time && frame_work !== null) status.push(`${frame_work} ms of work a frame`);
    if (is_paused()) status.push("PAUSED");
    else if (fast_held) status.push(`FAST FORWARD ${player.now.fast_forward_speed}x`);
    return status;
  }

  /* The game's variables as name and value pairs, for the window of them: read only while it is open,
   * so a game nobody is watching pays nothing. */
  function game_variables() {
    return menu.variables_open ? Object.entries(handle.readState({ lists: false }).vars) : [];
  }

  /* The menu opened or closed, or a key pressed in it: the game holds while it is open, and goes on
   * as it stood when it closes. */
  function after_menu() {
    match_sound();
    draw_menu();
    say_controllers(); /* the menu can give a controller another player */
    wake();
  }

  /* A key the page has kept for itself down: what it does is the player's hotkeys'. */
  function hotkey_pressed(name, repeat) {
    if (name === "menu") {
      if (!repeat) menu.toggle();
    } else if (name === "fast_forward") {
      fast_held = true;
    } else if (menu.open) {
      if (name !== "pause" && name !== "step" && !repeat) switch_hotkey(name);
    } else if (name === "pause") {
      if (!repeat) paused_by_key = !paused_by_key;
    } else if (name === "step") {
      if (paused_by_key) play_frame(true);
    } else if (!repeat) {
      switch_hotkey(name);
    }
    after_menu();
  }

  function switch_hotkey(name) {
    if (name === "fullscreen") return toggle_fullscreen();
    const setting = name === "mute" ? "muted" : "frame_rate";
    player.now[setting] = !player.now[setting];
    return player.write_kept();
  }

  /* A key down, for a page with the menu: gives whether the page took it, so the game does not. */
  function menu_key_down(event) {
    if (player.capturing) {
      if (!event.repeat) player.capture_key(event.code);
      after_menu();
      return true;
    }
    if (variables_key_down(event)) {
      after_menu();
      return true;
    }
    const button = player.button_of_key(event.code); /* player 1's: only theirs answers or moves */
    const owner = player.key_owner(event.code); /* ...and whoever's button the key is */
    const hotkey = player.hotkey_of_key(event.code);
    if (PAGE_MENU_OPEN_KEYS.includes(event.code) && owner === undefined && hotkey === undefined) {
      hotkey_pressed("menu", event.repeat);
      return true;
    }
    if (states.state && PAGE_STATE_KEYS[event.code] && owner === undefined && hotkey === undefined) {
      if (!event.repeat) {
        states.state(PAGE_STATE_KEYS[event.code], 0);
        /* Paused, a frame plays as a step does, so the request is done at the boundary at once. */
        if (paused_by_key && !menu.open) play_frame(true);
      }
      return true;
    }
    if (menu.open && PAGE_MENU_MOVES[event.code]) {
      if (!(event.repeat && event.code === "Enter")) menu.press(PAGE_MENU_MOVES[event.code]);
      after_menu();
      return true;
    }
    if (button !== undefined && !event.repeat && menu.messages_shown) {
      /* A console button answers what is shown over the picture, as its OK does, and plays the game too. */
      menu.answer_messages();
      draw_menu();
    }
    if (hotkey === undefined) return false;
    hotkey_pressed(hotkey, event.repeat);
    return true;
  }

  /* The window of the game's variables, open with the menu shut, has the arrows that scroll it, Escape
   * that shuts it, and the keys that type a name, held ones too for the arrows and Backspace; the game
   * plays on with the rest. Gives whether the key was the window's. */
  function variables_key_down(event) {
    if (!menu.variables_open || menu.open) return false;
    const moves = { ArrowUp: "up", ArrowDown: "down", Escape: "close" }[event.code];
    if (moves) return (!event.repeat || moves !== "close") && menu.press_on_variables(moves);
    return (!event.repeat || event.code === "Backspace") && menu.type_key(event.code);
  }

  /* The controller's buttons that work the menu, read as it stands since a browser keeps no events
   * for them. Back and Start together, or the guide button, open it; the d-pad moves, the bottom
   * face button chooses, as it presses A here, and the right one closes. */
  const PAGE_PAD_MOVES = { 12: "up", 13: "down", 14: "left", 15: "right", 0: "enter", 1: "close" };
  /* Each controller's buttons down at the last look, by its index: every controller's, so one given
   * to player 1 with a button held presses nothing until a button goes down after. */
  let pads_were_down = new Map();
  const pad_withheld = new Set(); /* controller buttons the window of variables took, by number, until they come up */

  function read_menu_pad() {
    if (!menu) return;
    const down = new Set();
    const went_down = new Map(); /* each button that went down, and whose numbers it is in */
    const down_now = new Map();
    for (const pad of pads.read()) {
      const mine = new Set();
      pad.buttons.forEach((button, number) => { if (page_pad_percent(button, number) >= RG_TRIGGER_HELD_FROM) mine.add(number); });
      down_now.set(pad.index, mine);
      if (!works_the_menu(pad.index)) continue;
      const before = pads_were_down.get(pad.index) || new Set();
      for (const number of mine) {
        down.add(number);
        if (!before.has(number)) went_down.set(number, page_pad_numbers(pad));
      }
    }
    pads_were_down = down_now;
    for (const number of [...pad_withheld]) if (!down.has(number)) pad_withheld.delete(number);
    for (const [number, numbers] of went_down) {
      if (player.capture_pad(number, numbers)) return after_menu();
      if (menu.messages_shown && PAGE_BUTTONS.filter(page_console_has).some((button) => player.pads_for(numbers)[button].includes(number))) {
        menu.answer_messages(); /* a console button answers what is shown over the picture */
        draw_menu();
      }
      /* The d-pad's up and down scroll the window of variables, and the right face button shuts it:
       * kept from the game until they come up. */
      if (!menu.open && PAGE_PAD_MOVES[number] && menu.press_on_variables(PAGE_PAD_MOVES[number])) {
        pad_withheld.add(number);
        after_menu();
        continue;
      }
      if (number === 16 || (down.has(8) && down.has(9) && (number === 8 || number === 9))) {
        menu.toggle();
        return after_menu();
      }
      if (menu.open && PAGE_PAD_MOVES[number]) {
        menu.press(PAGE_PAD_MOVES[number]);
        after_menu();
      }
    }
    return undefined;
  }

  function set_focus_pause(paused) {
    paused_by_focus = paused;
    match_sound();
    wake();
  }

  /* --- the buttons --- */

  /* Every console button held on each controller connected, the left stick as the d-pad, into
   * +masks+ at the controller's player (page_seat; player 1 in a game for one). The browser keeps no events for these: a
   * controller is read as it stands, once a frame. A controller the page was not told of is seated
   * as it is first read, and one gone leaves its player free. */
  function read_pad_buttons(masks) {
    const connected = new Set();
    for (const pad of pads.read()) {
      connected.add(pad.index);
      const menu_pad = works_the_menu(pad.index);
      let held = 0;
      const chosen_pads = player && player.pads_for(page_pad_numbers(pad));
      const buttons = player ? PAGE_BUTTONS.filter(page_console_has).flatMap((name) => chosen_pads[name].filter((number) => number !== null).map((number) => [number, name]))
        : page_pad_buttons;
      for (const [from, to] of buttons) {
        if (menu_pad && pad_withheld.has(from)) continue;
        const percent = page_pad_percent(pad.buttons[from], from);
        if (percent >= RG_TRIGGER_HELD_FROM) held |= page_bit(to);
        if (PAGE_TRIGGERS.includes(from) && (to === "l2" || to === "r2") && percent > 0) held = page_keep_pull(held, to, percent);
      }
      const [x = 0, y = 0] = pad.axes;
      if (x > PAGE_STICK_DEAD_ZONE) held |= page_bit("right");
      if (x < -PAGE_STICK_DEAD_ZONE) held |= page_bit("left");
      if (y < -PAGE_STICK_DEAD_ZONE) held |= page_bit("up");
      if (y > PAGE_STICK_DEAD_ZONE) held |= page_bit("down");
      const at = several_players ? pad_player(pad.index) - 1 : 0;
      if (at < 0 || at >= RG_MOST_PLAYERS) continue;
      /* The buttons join the player's, and each trigger keeps the furthest pull of the player's controllers. */
      let mask = masks[at] | (held & RG_ONE_PLAYERS_BUTTONS);
      for (const name of ["l2", "r2"]) mask = page_keep_pull(mask, name, page_pull_of(held, name));
      masks[at] = mask;
    }
    for (const index of [...pad_seats.keys()]) if (!connected.has(index)) pad_seats.delete(index);
  }

  /* The player the controller at +index+ plays in a game for several, or 0 for nobody: the one
   * it took when it was connected, or the one the menu has given it. */
  function pad_player(index) {
    const seat = page_seat(pad_seats, index);
    if (player) return player.player_of_gamepad(seat) || 0;
    return seat <= page_seated() ? seat : 0;
  }

  /* Only player 1's controllers work the menu in a game for several. */
  function works_the_menu(index) { return !several_players || pad_player(index) === 1; }

  /* The seats that have a controller, which the menu lists under each player's keys. */
  function connected_seats() {
    return several_players && host.gamepads !== false ? [...pad_seats.values()].sort((a, b) => a - b) : [];
  }

  /* A controller connected takes its player now, and one taken out leaves it, so the order they
   * were connected in is the order of their players. */
  function seat_controller(event, connected) {
    if (!event || !event.gamepad) return;
    if (!connected) pad_seats.delete(event.gamepad.index);
    else if (page_pad_usable(event.gamepad)) page_seat(pad_seats, event.gamepad.index);
  }

  /* Says which controllers are connected and the player each is, when that changes. */
  function say_controllers() {
    if (host.gamepads === false || typeof navigator === "undefined") return;
    const words = controller_words(pads.read());
    if (words === controllers_said) return;
    controllers_said = words;
    say("controller", words);
  }

  function controller_words(found) {
    if (pads.refused) return PAGE_CONTROLLER_REFUSED;
    if (found.length === 0) return PAGE_NO_CONTROLLER;
    const each = found.map((pad) => {
      const number = several_players ? pad_player(pad.index) : 1;
      return `${pad.id}, ${number ? `player ${number}` : "no player"}.`;
    });
    const words = [`Controller: ${each.join(" ")}`];
    if (found.some((pad) => pad.unknown)) words.push(unknown_controller_words());
    return words.join(" ");
  }

  /* A controller the page does not know is set by pressing its buttons, in the menu. Where a finger
   * points, as on a phone, there is no key to name. */
  function unknown_controller_words() {
    const finger = typeof window !== "undefined" && window.matchMedia && window.matchMedia("(pointer: coarse)").matches;
    if (!menu || finger) return PAGE_CONTROLLER_UNKNOWN;
    const key = page_key_name(player.now.hotkeys.menu || PAGE_MENU_OPEN_KEYS[0]);
    return `${PAGE_CONTROLLER_UNKNOWN} To set them, press ${key} and open Controls.`;
  }

  /* A key that went down and came up again between two frames still counts for the next one. The
   * keyboard and the caller's presses are player 1. In a game for several players the keyboard has
   * keys for player 2 as well, and each controller is the player it took when it was connected
   * (page_seat), so the first controller is player 1 beside the keyboard. */
  function read_buttons() {
    const masks = new Array(RG_MOST_PLAYERS).fill(0);
    for (let at = 0; at < RG_MOST_PLAYERS; at++) {
      masks[at] = page_keys_pull_fully(keys_down[at] | keys_tapped[at] | pressed_by_caller[at] | tapped_by_caller[at]);
    }
    read_pad_buttons(masks);
    rg_players_read(page_masks_through_last_held(masks));
    tapped_by_caller.fill(0);
    keys_tapped.fill(0);
  }

  /* Whose button the key +code+ is, { at, button } with +at+ counting players from 0, or
   * undefined. With the menu, the player's settings say; without it, the first player whose keys
   * have it. */
  function find_key(code) {
    if (player) {
      const owner = player.key_owner(code);
      return owner && { at: owner.row === 2 ? 1 : 0, button: owner.button };
    }
    const at = key_maps.findIndex((map) => map && map[code] !== undefined);
    return at < 0 ? undefined : { at, button: key_maps[at][code] };
  }

  /* The buttons the keys down now are, each player's. A key let go lets go of what it was when it
   * went down, so a key given to another button while held leaves nothing held. */
  function note_keys_down() {
    keys_down.fill(0);
    for (const { at, bit } of held_keys.values()) keys_down[at] |= bit;
  }

  function press_key(code, { at, button }) {
    const bit = page_bit(button);
    held_keys.set(code, { at, bit });
    keys_tapped[at] |= bit;
    note_keys_down();
  }

  function release_keys() {
    held_keys.clear();
    note_keys_down();
  }

  /* --- the screen --- */

  /* The canvas fills the screen, unless the host names something holding it. A browser keeps the
   * shape of a canvas that fills the screen, with black either side, and the page's
   * `image-rendering` keeps every pixel square however big. Safari before 16.4 names these with
   * "webkit". */
  const filling = host.fullscreenElement || canvas;
  const can_fill_screen = Boolean(filling.requestFullscreen || filling.webkitRequestFullscreen);

  function toggle_fullscreen() {
    let asked;
    if (document.fullscreenElement || document.webkitFullscreenElement) {
      asked = (document.exitFullscreen || document.webkitExitFullscreen).call(document);
    } else if (can_fill_screen) {
      asked = (filling.requestFullscreen || filling.webkitRequestFullscreen).call(filling);
    }
    /* A browser that refuses (a page in a frame not allowed to) leaves the page as it was. */
    if (asked && asked.catch) asked.catch(() => {});
  }

  /* --- listening to the browser --- */

  function listen() {
    if (typeof window === "undefined") return;
    if (host.keys !== false) {
      const target = host.keyTarget || window;
      listen_to(target,"keydown", (event) => {
        start_sound();
        /* With Cmd, Ctrl or Alt it is the browser's shortcut (Cmd+A, Ctrl+S, Alt+Left), not a button. */
        if (event.metaKey || event.ctrlKey || event.altKey) return;
        if (player) {
          if (menu_key_down(event)) {
            event.preventDefault();
            return;
          }
        } else if (fullscreen_key && event.code === fullscreen_key) {
          if (!event.repeat) toggle_fullscreen();
          event.preventDefault();
          return;
        }
        /* A held key said again is the press it was, whatever its button has become since. */
        if (event.repeat && held_keys.has(event.code)) {
          event.preventDefault();
          return;
        }
        const found = find_key(event.code);
        if (found === undefined) return;
        press_key(event.code, found);
        event.preventDefault();
      });
      listen_to(target,"keyup", (event) => {
        if (player && player.hotkey_of_key(event.code) === "fast_forward") {
          fast_held = false;
          draw_menu();
        }
        const was_held = held_keys.delete(event.code);
        note_keys_down();
        if (was_held || find_key(event.code) !== undefined) event.preventDefault();
      });
    }
    listen_to(window,"pointerdown", start_sound);
    /* A key let go while the page has not got the keyboard never reaches it, and would be held
     * for ever: so whenever the page loses it, every key is let go — and, unless the host asks
     * not to, the game pauses, so a player who looks away does not come back to a game that went on
     * without them. */
    listen_to(window,"blur", () => {
      release_keys();
      if (pause_when_unfocused) set_focus_pause(true);
    });
    listen_to(window,"focus", () => {
      set_focus_pause(false);
      say("keyboard", null);
    });
    /* A tab behind another gets no frames, so the game stops where it is; its sound waits with
     * it, rather than playing out what was queued. */
    listen_to(document, "visibilitychange", () => {
      if (tab_hidden()) release_keys();
      match_sound();
    });
    if (host.gamepads !== false) {
      const controllers_changed = (event, connected) => {
        seat_controller(event, connected);
        say_controllers();
        if (menu && menu.open) draw_menu(); /* it has a line for each controller */
      };
      listen_to(window,"gamepadconnected", (event) => controllers_changed(event, true));
      listen_to(window,"gamepaddisconnected", (event) => controllers_changed(event, false));
    }
  }

  /* --- the data file, for a game built with its data separate --- */

  /* A game built with its big tables in a file of their own (JS::Printer#data_file) has them
   * filled in from it (rg_data_fill) before its first frame. It is fetched from beside the script
   * unless the host names where it is, or hands its bytes over. A file that is not there, or that
   * another build of the game wrote, stops the game before it starts. */
  const needs_data = typeof rg_data_fill === "function";

  async function load_data() {
    const source = host.data != null ? host.data : (typeof rg_data_beside === "undefined" ? null : rg_data_beside);
    let bytes;
    if (source instanceof ArrayBuffer) {
      bytes = new Uint8Array(source);
    } else if (ArrayBuffer.isView(source)) {
      bytes = new Uint8Array(source.buffer, source.byteOffset, source.byteLength);
    } else if (typeof source === "string" || (typeof URL !== "undefined" && source instanceof URL)) {
      let response;
      try {
        response = await fetch(source);
      } catch (error) {
        response = { ok: false, statusText: error.message };
      }
      if (!response.ok) {
        throw new Error(`it cannot load its data file ${source} (${response.status || response.statusText}). ` +
                        "Put the data file beside the game, or give its address to createGame as data.");
      }
      bytes = new Uint8Array(await response.arrayBuffer());
    } else {
      throw new Error("it cannot read the data that createGame was given. Give the data file's address, " +
                      "or its bytes as an ArrayBuffer or a Uint8Array.");
    }
    const stamp = Array.from(bytes.subarray(0, RG_DATA_STAMP.length / 2), (byte) => byte.toString(16).padStart(2, "0")).join("");
    if (stamp !== RG_DATA_STAMP) {
      const named = typeof source === "string" ? `${source} ` : "";
      throw new Error(`its data file ${named}is from a different build of the game. Build the game again, ` +
                      "and put the new data file beside it.");
    }
    rg_data_fill(bytes);
  }

  const ready = needs_data ? load_data() : Promise.resolve();
  ready.catch(() => {}); /* said by start, when the game is started */

  /* --- save states --- */

  /* What the page keeps for +slot+ (0 is the quick one): { at, text }, or null for a slot that holds none. */
  function read_state(slot) {
    try {
      const kept = JSON.parse(storage.getItem(state_key(slot)));
      return kept && typeof kept.text === "string" ? kept : null;
    } catch (error) {
      return null;
    }
  }

  /* Tells the player how a save or load went, in the menu's notice and to the host. */
  function show_state_result(format, slot) {
    const words = format.replace("%s", slot === 0 ? "the quick slot" : `slot ${slot}`);
    player.say(words);
    say("state", words);
    draw_menu();
  }

  /* The save or load the player asked for, done as the game's frame ends, before its sound is made: the one
   * moment every routine is stopped at its wait, so a state written now is the game whole and one read back
   * puts the game where it was (the windowless run does the same, in rg_headless.js). A state another build
   * saved is shown in plain words and the game plays on. */
  function serve_state_request() {
    if (state_asked === null) return;
    const { action, slot } = state_asked;
    state_asked = null;
    if (action === "save") {
      try {
        storage.setItem(state_key(slot), JSON.stringify({ at: Date.now(), text: rg_state_write() }));
        show_state_result("Saved to %s", slot);
      } catch (error) {
        if (error instanceof RgStopped) throw error;
        player.say("The state cannot be kept. The page's storage is full or cannot be written to.");
        draw_menu();
      }
      return;
    }
    const kept = read_state(slot);
    if (kept === null) return show_state_result("There is no state in %s", slot);
    const problem = rg_state_header_problem(kept.text);
    if (problem !== null) {
      player.say(problem);
      draw_menu();
      return;
    }
    rg_state_read(kept.text);
    show_state_result("Loaded %s", slot);
  }

  /* --- the frames --- */

  let due = 0;

  /* The browser's own clock, in its local time, handed to the cartridge's (rg_clock_reads) as each
   * frame of the game starts, the first among them. A clock keeps real time, so a page paused or
   * left in the background finds the time gone by on the first frame it plays after. */
  function read_browser_clock() {
    const now = new Date();
    rg_clock_reads(now.getFullYear(), now.getMonth() + 1, now.getDate(), now.getHours(), now.getMinutes(), now.getSeconds());
  }

  /* However the game stops, it lets go of the page — its keys go back to the page, F and the
   * window's focus are no longer its business — and its sound stops with it, and no frame is
   * left asked for. */
  function stop_with(went_wrong, message) {
    stopped = true;
    release_page();
    if (frame_request !== null) frames.cancel(frame_request);
    frame_request = null;
    if (audio && audio.state === "running") audio.suspend();
    finish({ wentWrong: went_wrong, message });
  }

  /* One frame of the game: it plays until it waits for the screen, and that frame's boundary
   * follows. +draw+ marks whether its picture is put on the canvas: a page that is behind plays every
   * frame it owes, and only the last of them is ever seen, so the others are not drawn. A game
   * that stops leaves its last picture up, however many frames were owed. The sound and the save
   * are the frame's own work and are done for every frame, drawn or not. */
  function play_frame(draw) {
    try {
      read_browser_clock();
      const work_began = performance.now();
      const went_on = rg_game_pass();
      second.work_ms += performance.now() - work_began;
      second.passes += 1;
      if (!went_on) {
        present();
        stop_with(false, "the game ended");
        return;
      }
      if (draw && menu && menu.variables_open) draw_menu(); /* the variables it shows have changed */
      serve_state_request();
      play_sound();
      rg_frame_begins();
      if (draw) present();
      if (rg_save_file_is_due()) write_save();
      read_buttons();
    } catch (error) {
      if (!(error instanceof RgStopped)) {
        stop_with(true, String(error));
        throw error;
      }
      present();
      if (rg_save_unwritten()) write_save();
      if (error.went_wrong) say("stopped", `The game stopped: ${error.message}`);
      stop_with(error.went_wrong, error.message);
    }
  }

  /* The browser is asked for one frame at a time, and not at all while the game is paused: a page
   * that asks for a frame sixty times a second keeps the computer awake for nothing. Whatever ends
   * a pause (wake) asks again. */
  let running = false;
  let frame_request = null;
  const frames = host.frames || {
    ask: (tick_asked) => window.requestAnimationFrame(tick_asked),
    cancel: (id) => { if (typeof window.cancelAnimationFrame === "function") window.cancelAnimationFrame(id); },
  };

  function ask_for_a_frame() {
    if (stopped || !running || frame_request !== null) return;
    frame_request = frames.ask(host.uncapped ? tick_uncapped : tick);
  }

  /* The pause is over, or about to be looked at again: the game goes on from where it stood. */
  function wake() {
    if (!running || stopped || is_paused() || frame_request !== null) return;
    due = performance.now();
    ask_for_a_frame();
  }

  function tick(now) {
    frame_request = null;
    if (stopped) return;
    read_menu_pad();
    if (is_paused()) {
      due = now + PAGE_FRAME_MS; /* and when the pause ends, the game goes on from where it stood */
      /* A controller has no events, so a menu open is the one pause that goes on looking at it. */
      if (menu && menu.open) ask_for_a_frame();
      return;
    }
    if (now - due > 250) due = now; /* a page left in the background does not race to catch up */
    const frame_ms = fast_held ? PAGE_FRAME_MS / player.now.fast_forward_speed : PAGE_FRAME_MS;
    while (!stopped && now >= due) {
      due += frame_ms;
      play_frame(now < due);
    }
    measure_frame_rate(now);
    ask_for_a_frame();
  }

  /* A game played as fast as the page can go (host.uncapped): the frames of a part of a second
   * are played with no picture but the last, and the browser is given the page back in between. */
  const UNCAPPED_BATCH_MS = 12;
  const UNCAPPED_BATCH_FRAMES = 20000;

  function tick_uncapped() {
    frame_request = null;
    if (stopped) return;
    const batch_ends = performance.now() + UNCAPPED_BATCH_MS;
    let played = 0;
    do {
      play_frame(false);
      played += 1;
    } while (!stopped && performance.now() < batch_ends && played < UNCAPPED_BATCH_FRAMES);
    if (!stopped) present();
    ask_for_a_frame();
  }

  /* The pictures shown in the last second, for a player who asked to see the rate. */
  let frames_a_second = 0;
  /* What the second now running has counted, begun again each second. */
  const new_second = (began) => ({ began, frames: 0, passes: 0, work_ms: 0 });
  let second = new_second(0);
  /* The game's own work a frame over the last whole second, in milliseconds, as words ("0.42"), for a
   * player who asked to see the frame time; null until a second has gone by. */
  let frame_work = null;

  function measure_frame_rate(now) {
    second.frames += 1;
    if (now - second.began < 1000) return;
    if (second.began) frames_a_second = (second.frames * 1000) / (now - second.began);
    if (second.passes) frame_work = (second.work_ms / second.passes).toFixed(2);
    second = new_second(now);
    if (player && (player.now.frame_rate || player.now.frame_time)) draw_menu();
  }

  function start() {
    if (started) return;
    started = true;
    listen();
    say_controllers();
    /* A page in a frame on another site starts without the keyboard: a key pressed then goes to
     * the page around it, so it says to click the game, and pauses until it has the keyboard. */
    if (page_unfocused()) {
      say("keyboard", PAGE_CLICK_TO_PLAY);
      if (pause_when_unfocused) set_focus_pause(true);
    }
    if (!needs_data) {
      play_from_first_frame();
      return;
    }
    ready.then(play_from_first_frame, (error) => {
      say("stopped", `The game stopped: ${error.message}`);
      stop_with(true, error.message);
    });
  }

  /* Once the game has its data: the save read in, and the first frame asked for. */
  function play_from_first_frame() {
    if (stopped) return;
    load_save();
    due = performance.now();
    running = true;
    ask_for_a_frame();
  }

  const handle = {
    /* What the menu shows now, for a host and for a test: null on a game with none. */
    get menu() { return menu ? menu.shown : null; },
    title: rg_title(),
    finished,
    ready,
    canFillScreen: can_fill_screen,
    get paused() { return is_paused(); },
    start,
    pause() { paused_by_caller = true; match_sound(); },
    resume() { paused_by_caller = false; match_sound(); wake(); },
    stop() {
      if (stopped) return;
      if (rg_save_unwritten()) write_save();
      stop_with(false, "stopped by the page");
    },
    /* Where every variable and list of the game stands, by the names the game gave them: for a
     * page that plays a program only for what it works out (the shell's menu and unpacking).
     * A list is its items in order, as the game sees them. With +byteListsPacked+, a list of bytes
     * is a Uint8Array of them instead, each the item's low 8 bits: an unpacking's pack is tens of
     * megabytes, which as an Array of numbers costs many times that, and past V8's longest Array
     * cannot be made at all. */
    readState({ byteListsPacked = false, lists: withLists = true } = {}) {
      const vars = {}, lists = {};
      const before = rg_active_driver;
      rg_active_driver = {
        dump_variable(name, value) { vars[name] = value; },
        /* With lists: false, the variables alone: what a shell's worker reads its count of bytes
         * done from many times a second, where a list is the pack of tens of megabytes. */
        dump_list(list) {
          if (!withLists) return;
          lists[list.name] = byteListsPacked && list.width === 1 ? page_list_bytes(list)
            : Array.from({ length: list.length }, (_, i) => list.items[(list.front + i) % list.capacity]);
        },
        sound_logged() {},
      };
      try {
        rg_game_dump_state();
      } finally {
        rg_active_driver = before;
      }
      return { vars, lists };
    },
    /* The save memory as it stands, a copy, for a page to keep (an "export my save" button). */
    readSave() { return Uint8Array.from(rg_save_bytes()); },
    /* Puts +bytes+ in the save memory (an "import a save" button), and keeps them where the
     * host keeps saves, in place of any kept there. They must be a save of this game's
     * (takesSave). */
    writeSave(bytes) {
      if (!bytes || !rg_save_take_file(bytes)) {
        const wanted = file_grows() ? `${SAVE_MOST_BYTES} bytes at most` : `${rg_save_size()} bytes`;
        throw new Error(`A save for this game must be ${wanted}, and this one is ${bytes ? bytes.length : 0}.`);
      }
      save_not_read = false;
      if (storage && !write_save()) throw new Error(PAGE_SAVE_NOT_KEPT);
    },
    /* How many bytes the save memory is, 0 for a game that has none. */
    get saveSize() { return rg_save_size(); },
    /* Whether a file of +length+ bytes is a save of this game's. */
    takesSave(length) { return rg_save_takes(length); },
    /* Whether the page keeps the save between visits: it has somewhere to keep it, and a save to keep. */
    get keepsSave() { return Boolean(storage) && rg_save_size() > 0; },
    /* A press let go before the next frame still counts for it, as a key's does: a quick tap on
     * an on-screen pad is over in less than a frame. */
    press(name, player = 1) {
      const at = page_player(player, "press") - 1;
      pressed_by_caller[at] |= page_bit(name);
      tapped_by_caller[at] |= page_bit(name);
    },
    release(name, player = 1) { pressed_by_caller[page_player(player, "release") - 1] &= ~page_bit(name); },
    /* The keys of +player+ become +map+, { browser key code: button name }, as the game plays; null
     * gives the page's own back. A key held stays what it was until it comes up. A key belongs to one
     * player, so one the other player has is refused. */
    setKeyMap(map, player = 1) {
      const at = page_player(player, "setKeyMap") - 1;
      if (menu) throw new Error("This game's keys are chosen in its menu. To use setKeyMap, create the game without menu: true.");
      if (map) for (const name of Object.values(map)) page_bit(name);
      const wanted = map ? { ...map } : page_key_maps[at];
      key_maps.forEach((other, other_at) => {
        if (other_at === at || other_at >= page_seated()) return;
        const taken = Object.keys(wanted).find((code) => other[code] !== undefined);
        if (taken !== undefined) throw new Error(page_key_taken_words(taken, other_at + 1, other[taken], player));
      });
      key_maps[at] = wanted;
    },
    setPauseWhenUnfocused(on) {
      pause_when_unfocused = on;
      set_focus_pause(on && page_unfocused());
    },
    toggleFullscreen: toggle_fullscreen,
  };
  if (menu && host.menuOpen) menu.toggle();
  if (host.autostart !== false) start();
  return handle;
}
