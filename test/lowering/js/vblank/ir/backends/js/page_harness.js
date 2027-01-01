/*
 * Plays a web page (runtime/rg_page.js and the game, in the page a template wrote) in node, with a
 * stand-in for each part of the browser it uses: a canvas that keeps the last picture put on it
 * and can fill the screen, a window that hands out key presses, focus and the browser's frame
 * callbacks, a document that can be hidden behind another tab, a sound device that can be paused,
 * and storage that keeps the save, a server for the files beside the page, and the global scope a
 * classic script or a module finds all that on. The WebPage test helper (test/web_page.rb) drives
 * it, so what runs is the page's own driver and not the windowless one. Of the page's parts the script looks for by id, only those
 * the page's HTML has are there to find — and, as in a browser, which reads a page from the top
 * and runs a script where it meets it, only those above the script while the script first runs.
 * The rest are there once the page has loaded, which the document then says (DOMContentLoaded).
 *
 * The page is named on the command line. Each line read from the input is one step:
 *
 *   down KEY [meta|ctrl|alt] / up KEY   a key going down, with Cmd, Ctrl or Alt held if named,
 *                       or coming up, by the browser's name for it (ArrowRight)
 *   pad connect         a controller plugged in, laid out the standard way (the browser's
 *                       "standard" mapping), which the page is told of
 *   pad connect SHAPE   ...or one a browser gives with no "standard" mapping, by a shape of SHAPES:
 *                       its id, and how many buttons and axes it has
 *   pad disconnect      ...and taken out again
 *   pad press N / pad release N   its button N going down or coming up, by the standard
 *                       layout's numbering (0 the bottom face button, 12 to 15 the d-pad)
 *   pad stick X Y       its left stick pushed to X, Y, each from -1 to 1
 *   pad axis N V        its axis N reading V, which is not held to -1 to 1 (a hat at rest is past 1)
 *   pad N ...           any of those for the controller at index N (0 to 3), where "pad" alone is 0
 *   blur / focus        the window losing the keyboard to another, and getting it back
 *   hide / show         the page's tab hidden behind another, and shown again
 *   click ID            the page's element of that id clicked
 *   finger N ID [DX DY] finger N put on the page's element of that id, or slid onto it if it is
 *                       down already: at its middle, or DX and DY of the way from there to its
 *                       right and bottom edges (each -1 to 1, so "1 0" is its right edge)
 *   finger N nowhere    ...slid off every part of the page
 *   lift N / cancel N   finger N lifted, or taken back by the browser (a scroll, a call coming in);
 *                       a lift is a press that lets a page open a file picker, and a finger
 *                       going down is not, as in a browser
 *   pointer coarse / pointer fine   the screen's main pointer becoming a finger (a tablet with its
 *                       keyboard taken off) or a mouse (with it put back), which the page is told of
 *   check ID / uncheck ID   the page's checkbox of that id ticked or cleared (each starts as the
 *                       page's HTML says, ticked where it is written "checked")
 *   play N              N of the browser's frames, each a console frame after the one before, so
 *                       the page plays one frame of the game on each; none come while hidden. A
 *                       file the page fetches (from beside it) arrives before the first of them.
 *   skip N              N console frames of time go by with no browser frame: the page was busy,
 *                       and its next frame finds the frames it owes
 *   allocated N         plays N frames as "play" does, and prints "allocated" and the bytes the page
 *                       allocated a frame meanwhile, counted by V8's allocation sampler
 *   counts              prints "counts", how many frames the page has asked the browser for
 *                       (frames=), how many pictures it has put on a canvas (pictures=) and how many
 *                       sound buffers it has made (buffers=)
 *   speaker N           the browser's audio thread asks the page's AudioWorklet speaker for N times
 *                       128 samples (while the sound device is running), and keeps what it gives
 *   heard / posted      print "heard" and how many samples the speaker has put out and then them, its
 *                       left channel; or "posted", how many messages the page has sent its speaker and
 *                       the left channel of all of them
 *   pixel ID X Y        prints "pixel" and the four bytes (red, green, blue, alpha) the canvas of that id
 *                       holds at (X, Y), as the browser keeps them
 *   picture [ID]        prints "picture" and every pixel last put on the canvas of that id
 *                       ("screen" unless named), as the console's fifteen-bit colours
 *   js code             runs code in the page, and prints "js" and what it comes to, if anything:
 *                       how a test reaches a game a page made with createGame (`games[0].pause()`)
 *   choose path         the file picker, if the page opened one, is given the file at path, or the
 *                       folder at path where the page asked for a folder
 *   cancel-pick         ...or closed without a file
 *   picker              prints "picker" and how many times the page opened the file picker
 *   settle              lets the page's promises run on for a while with no frame, any worker the
 *                       page started first running until the page ends it
 *   work                gives the page a frame every few milliseconds of real time for as long as a
 *                       worker it started is running (three frames at the least), and prints "worked"
 *                       and how many frames the page asked the browser for meanwhile (frames=): a
 *                       page that is busy the whole time asks for one or two
 *   text ID             prints "text ID", then "hidden" if it is, then the words in the page's
 *                       element of that id now, or "text ID (none)" for a page without one
 *   downloaded          prints "downloaded", then for each file the page downloaded, its name and its
 *                       bytes as hex ("downloaded SAVER.sav 07ff..."), one line each
 *   reloads             prints "reloads" and how many times the page asked the browser to reload it
 *   confirmed           prints "confirmed" and each question the page asked with confirm(), joined by " | "
 *   persist             prints "persist" and how many times the page asked the browser to keep its storage
 *   cookie              prints "cookie" and document.cookie as the page reads it
 *   resize WxH [R]      the layout now gives the canvas W by H, and the ratio becomes R if given; the
 *                       window is told it was resized (and, with R, the page's resolution query changes)
 *   style ID            prints "style ID" and the element's style width, height and outline, each "-"
 *                       where none is set
 *   drag-enter / drag-leave   a dragged file entering the page (or one of its parts) and leaving it;
 *                       an enter is followed by a dragover, as in a browser
 *   drop PATH           the file or folder at PATH dropped on the page, as a browser's DataTransfer
 *                       gives it: its first item's file-system entry (a folder's entries handed out
 *                       two at a time, then an empty batch) and its file; prints "opened NAME"
 *                       where the page left the browser to open it in place of the page
 *   entries-read        prints "entries-read" and the names of the files whose bytes the page read
 *                       through a dropped entry, in order, joined by ","
 *   workers             prints "workers" and how many workers the page has started and not ended
 *   wait MS             waits MS milliseconds of real time, for a page's own timer to run out
 *   clipboard           prints "clipboard" and what the page last copied
 *   state               prints "state" and what the browser holds now: the sound device
 *                       (none, running or suspended), what fills the screen (none or an id),
 *                       and how many key presses the page kept from the browser
 *
 * Started with "local-storage:FILE", the page's localStorage is read from FILE (JSON, key to text)
 * when the page opens and written to it each time the page sets or removes a key, so a second run
 * of the page finds what the first kept. With "confirm-no" every confirm() is answered No (Yes
 * otherwise).
 *
 * Started with "device-pixel-ratio:R", window.devicePixelRatio is R (1 unless given); with
 * "canvas-box:WxH", the page's layout gives the canvas that size when the page sets none of its own
 * (720x480 unless given).
 *
 * Started with "platform:NAME", navigator.platform is NAME (empty unless given); with
 * "refuse-gamepads", navigator.getGamepads throws, as in a frame not allowed controllers.
 *
 * Started with "cookie:NAME=VALUE" the page starts with that cookie set (once for each such flag);
 * with "persist-refused" the browser answers the page's request to keep its storage with false.
 *
 * The page's IndexedDB is a stand-in too: a database of byte strings. Started with "idb:FILE" it
 * is read from FILE when the page opens and written to it as the page puts something in, so a
 * second run of the page finds what the first kept. "idb-error" and "idb-silent" make it fail or
 * never answer, and "no-local-storage" makes asking for localStorage throw: a browser that keeps
 * nothing for the page. With "idb-slow:MS" the first time the page opens a database it is answered
 * after MS milliseconds of real time, as a phone opening its storage for the first time is; every
 * open after it is answered at once.
 *
 * Started with "address:URL", the page's address (location.href, and location.search from the
 * URL's query) is URL instead of the file it is read from. With "framed" the page is in a frame
 * of another site: window.top is another window whose location throws when read, as a parent
 * from another origin does; with "framed-same-origin:URL" the parent is of the same origin and
 * its location.href is URL. With "referrer:URL", document.referrer is URL.
 *
 * Started with "unfocused" after the page, the window starts without the keyboard, as a page in
 * a frame on another site does. With "touchscreen" the screen's main pointer is a finger, as a
 * phone's is; with "touch-and-mouse" a finger can point but a mouse is the main pointer, as on a
 * laptop with a touch screen. At the end it prints "said" and the words the page showed under the
 * canvas, if it showed any.
 *
 * There is no layout here: each part of the page is a box of its own, side by side in the order
 * the page first asks for them, so a finger is on one part or on none. A finger's events go to the
 * touchpad, as a browser's go up to it from the part a finger is on, and stay there once it
 * captures them.
 */
"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");
const { fileURLToPath, pathToFileURL } = require("url");

const FRAME_MS = 1000 * 280896 / 2 ** 24;

/* The page's one script: a classic one, run where the browser meets it, or a module
 * (type="module"), which a browser runs once the whole page is read, importing what it names from
 * beside the page. */
const html = fs.readFileSync(process.argv[2], "utf8");
const page_dir = path.dirname(path.resolve(process.argv[2]));
const found_script = html.match(/<script( type="module")?>\n([\s\S]*)<\/script>/);
const is_module = Boolean(found_script[1]);
const script = found_script[2];
const ids_in = (text) => new Set(Array.from(text.matchAll(/\bid="([^"]+)"/g), (found) => found[1]));
const at_script = html.indexOf(script);
let ids = ids_in(is_module ? html : html.slice(0, at_script));

/* Who is listening for what: the window's own, the document's, and each element's. */
function listening() {
  const heard = {};
  return {
    heard,
    addEventListener(type, listener) { (heard[type] ||= []).push(listener); },
    removeEventListener(type, listener) { heard[type] = (heard[type] || []).filter((each) => each !== listener); },
  };
}

function tell(target, type, more = {}) {
  for (const listener of target.heard[type] || []) listener({ preventDefault() { kept += 1; }, ...more });
}

const waiting = [];
/* What the page has asked of the browser: frames asked for, and pictures put on a canvas. */
const asked = { frames: 0, pictures: 0, buffers: 0 };
const posted = []; /* every message the page sent its speaker */
const heard = [[], []]; /* what the speaker has put out, each channel */
let next_frame_id = 1;
const local_flag = process.argv.slice(3).find((flag) => flag.startsWith("local-storage:"));
const local_path = local_flag ? local_flag.slice("local-storage:".length) : null;
const stored = new Map(local_path && fs.existsSync(local_path) ? Object.entries(JSON.parse(fs.readFileSync(local_path, "utf8"))) : []);
function local_write() {
  if (local_path) fs.writeFileSync(local_path, JSON.stringify(Object.fromEntries(stored)));
}
const downloads = []; /* every file the page made a link download */
const blobs = new Map(); /* each blob by the address the page made for it */
const questions = []; /* every question the page asked with confirm() */
let reloads = 0;
let persist_asks = 0;
const entries_read = []; /* the files read through a dropped entry, by path from the dropped folder */
const ratio_flag = process.argv.slice(3).find((flag) => flag.startsWith("device-pixel-ratio:"));
let pixel_ratio = ratio_flag ? Number(ratio_flag.slice("device-pixel-ratio:".length)) : 1;
const box_flag = process.argv.slice(3).find((flag) => flag.startsWith("canvas-box:"));
let canvas_box = (box_flag ? box_flag.slice("canvas-box:".length) : "720x480").split("x").map(Number); /* the room the layout gives the canvas */
/* The page's cookies, by name, seeded by each "cookie:NAME=VALUE" flag. */
const cookies = new Map(process.argv.slice(3).filter((flag) => flag.startsWith("cookie:")).map((flag) => {
  const pair = flag.slice("cookie:".length);
  return [pair.slice(0, pair.indexOf("=")), pair.slice(pair.indexOf("=") + 1)];
}));
let clipboard = null; /* what the page last copied */
let now = 0;
const shown = {};
let kept = 0;
const flags = process.argv.slice(3);
let focused = !flags.includes("unfocused");
let finger_first = flags.includes("touchscreen");
const finger_too = finger_first || flags.includes("touch-and-mouse");

/* Every element of the page, made the first time it is asked for: each can hold words, be hidden,
 * be ticked, be listened to, be drawn on as a canvas or fill the screen, and has a box of its own
 * a finger can be on. Asked for the parts whose id starts a certain way, it finds them all. */
const BOX = 100;
const elements = {};
/* Whether the page's own tag for +id+ has the hidden attribute. */
function hidden_in_html(id) {
  return new RegExp(`<[a-z]+[^>]*\\bid="${id}"[^>]*\\bhidden\\b|<[a-z]+[^>]*\\bhidden\\b[^>]*\\bid="${id}"`).test(html);
}

/* The width and height written in the page's own canvas tag. */
function canvas_size_in_html() {
  const tag = html.match(/<canvas[^>]*\bid="screen"[^>]*>/);
  const number = (name) => Number(tag && (tag[0].match(new RegExp(`\\b${name}="(\\d+)"`)) || [])[1]);
  return { width: number("width"), height: number("height") };
}

/* A part of a page that holds other parts, for a page started with "dom": what the menu is drawn in.
 * Given words, it lets go of the parts it held, as a browser's does. */
function made_part() {
  const made = { style: {}, children: [], appendChild(child) { this.children.push(child); } };
  let words = "";
  Object.defineProperty(made, "textContent", { get: () => words, set: (value) => { words = value; made.children.length = 0; } });
  return made;
}

function element(id) {
  if (elements[id]) return elements[id];
  const checked = new RegExp(`<input[^>]*\\bid="${id}"[^>]*\\bchecked\\b|<input[^>]*\\bchecked\\b[^>]*\\bid="${id}"`).test(html);
  const left = Object.keys(elements).length * BOX * 2;
  elements[id] = {
    id, textContent: "", blur() {}, style: {}, ...(id === "screen" ? canvas_size_in_html() : {}), hidden: id === "said" || hidden_in_html(id), checked, ...listening(),
    ...(flags.includes("dom") ? { parentNode: made_part() } : {}),
    getContext: () => ({
      createImageData: (width, height) => ({ width, height, data: new Uint8ClampedArray(width * height * 4) }),
      putImageData: (image) => { asked.pictures += 1; shown[id] = Uint8ClampedArray.from(image.data); },
    }),
    requestFullscreen() { document.fullscreenElement = this; tell(document, "fullscreenchange"); return Promise.resolve(); },
    /* The screen has the size its style gives it, or else the room the layout gives it; every other
     * part is a box of its own. */
    getBoundingClientRect() {
      if (id !== "screen") return { left, top: 0, right: left + BOX, bottom: BOX, width: BOX, height: BOX };
      const [width, height] = this.style.width ? [parseFloat(this.style.width), parseFloat(this.style.height)] : canvas_box;
      return { left, top: 0, right: left + width, bottom: height, width, height };
    },
    querySelectorAll(selector) {
      const start = selector.match(/^\[id\^="([^"]+)"\]$/)[1];
      return [...ids].filter((each) => each.startsWith(start)).map(element);
    },
    setPointerCapture() {},
  };
  return elements[id];
}

/* What the page asks of the screen's pointers: whether the main one is a finger, and whether any
 * is. A page listening for the answer to change is told when the main one does. */
const asked_media = [];
function media(query) {
  const resolution = query.match(/^\(resolution: ([\d.]+)dppx\)$/);
  const answer = {
    ...listening(),
    query,
    seen: resolution ? Number(resolution[1]) === pixel_ratio : false,
    get matches() {
      if (resolution) return Number(resolution[1]) === pixel_ratio;
      if (query === "(pointer: coarse)") return finger_first;
      if (query === "(any-pointer: coarse)") return finger_too || finger_first;
      return false;
    },
  };
  asked_media.push(answer);
  return answer;
}

/* The layout now gives the canvas +room+ (W by H), and the ratio becomes +ratio+ where given. A
 * resolution query that stopped or started matching is told, once; the window is told of the resize. */
function resize(room, ratio) {
  canvas_box = room.split("x").map(Number);
  if (ratio !== undefined) {
    pixel_ratio = Number(ratio);
    for (const answer of asked_media) {
      if (!answer.query.startsWith("(resolution:") || answer.matches === answer.seen) continue;
      answer.seen = answer.matches;
      tell(answer, "change", { matches: answer.matches });
    }
  }
  tell(page, "resize");
}

function pointer(kind) {
  finger_first = kind === "coarse";
  for (const answer of asked_media.filter((each) => !each.query.startsWith("(resolution:"))) {
    tell(answer, "change", { matches: answer.matches });
  }
}

/* The fingers down, and what each was last put on. */
const fingers = new Set();
function finger(n, id, dx = 0, dy = 0) {
  const at = id === "nowhere" ? { clientX: -BOX, clientY: -BOX } : (() => {
    const box = element(id).getBoundingClientRect();
    /* The middle, and a pixel short of an edge at the most: as in a browser, a box's right and
     * bottom edges are just outside it. */
    const reach = BOX / 2 - 1;
    return { clientX: box.left + BOX / 2 + reach * Number(dx), clientY: box.top + BOX / 2 + reach * Number(dy) };
  })();
  const pad = element("touchpad");
  if (fingers.has(n)) {
    tell(pad, "pointermove", { pointerId: Number(n), pointerType: "touch", ...at });
  } else {
    fingers.add(n);
    tell(pad, "pointerdown", { pointerId: Number(n), pointerType: "touch", ...at });
    tell(page, "pointerdown", { pointerId: Number(n), pointerType: "touch" });
  }
}

/* A finger's events go on up to the window, as a browser's do, the touch event after the pointer one. */
function lift(n, type) {
  fingers.delete(n);
  tell(element("touchpad"), type, { pointerId: Number(n), pointerType: "touch" });
  tell(page, type, { pointerId: Number(n), pointerType: "touch" });
  tell(page, type === "pointerup" ? "touchend" : "touchcancel");
}

/* The file picker: an <input type="file"> the page makes and clicks waits here for a "choose" or "cancel-pick" step. */
const pickers = [];

/* A file as a picker gives it: its name, the path a folder picker gives it from the folder's own name,
 * and its bytes read only when the page asks. */
function picked_file(file_path, relative) {
  return { name: path.basename(file_path), webkitRelativePath: relative,
           arrayBuffer: async () => { const bytes = fs.readFileSync(file_path); return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length); } };
}

/* Every file under the folder +folder_path+, those in folders inside it too, as a browser's folder
 * picker (webkitdirectory) gives them. */
function folder_files(folder_path, relative = path.basename(folder_path)) {
  return fs.readdirSync(folder_path).sort().flatMap((name) => {
    const inside = path.join(folder_path, name);
    return fs.statSync(inside).isDirectory() ? folder_files(inside, `${relative}/${name}`) : [picked_file(inside, `${relative}/${name}`)];
  });
}
let picks_asked = 0;

/* A file-system entry for what is dropped, as a browser's DataTransfer item gives one: a folder
 * hands out its entries two at a time and then an empty batch, and a file hands over its bytes
 * when asked, which is noted in entries_read. +relative+ is the path from the dropped folder. */
function entry_for(entry_path, relative = path.basename(entry_path), root = true) {
  const name = path.basename(entry_path);
  if (!fs.statSync(entry_path).isDirectory()) {
    return { isFile: true, isDirectory: false, name,
             file(ok) { entries_read.push(relative); setImmediate(() => ok(picked_file(entry_path, name))); } };
  }
  return { isFile: false, isDirectory: true, name,
    createReader() {
      const inside = fs.readdirSync(entry_path).sort().map((each) => entry_for(path.join(entry_path, each), root ? each : `${relative}/${each}`, false));
      let at = 0;
      return { readEntries(ok) { const batch = inside.slice(at, at + 2); at += 2; setImmediate(() => ok(batch)); } };
    } };
}

/* Tells the page's listeners of a drag event of +type+. Gives whether one of them prevented the
 * browser's own handling of it. */
function tell_drag(type, transfer) {
  let prevented = false;
  for (const listener of page.heard[type] || []) listener({ dataTransfer: transfer, preventDefault() { prevented = true; } });
  return prevented;
}

/* A file dragged over the page: it enters, and the browser then sends dragover. */
function drag_enter() {
  const transfer = { dropEffect: "" };
  tell_drag("dragenter", transfer);
  tell_drag("dragover", transfer);
}

/* A file or folder dropped on the page, as a browser drops it: a dragover first. Where the page
 * prevents neither the dragover nor the drop, the browser opens the file in place of the page;
 * where the dragover's dropEffect is "none", no drop is sent and nothing opens. The DataTransfer
 * is emptied once the page's listeners return, as a browser's is, so a page that reads it later
 * finds nothing. Gives whether the browser opened the file. */
function drop(dropped_path) {
  const transfer = { items: [{ webkitGetAsEntry: () => entry_for(dropped_path) }],
                     files: [picked_file(dropped_path, path.basename(dropped_path))], dropEffect: "" };
  let opened = !tell_drag("dragover", transfer);
  if (!opened && transfer.dropEffect !== "none") opened = !tell_drag("drop", transfer);
  transfer.items = [];
  transfer.files = [];
  return opened;
}

/* IndexedDB, as far as the shell uses it: one object store of byte strings under a key, kept in
 * a file between runs where the page is started with "idb:FILE". */
const idb_flag = flags.find((flag) => flag.startsWith("idb:"));
const idb_path = idb_flag ? idb_flag.slice(4) : null;
const idb_kept = new Map(idb_path && fs.existsSync(idb_path)
  ? Object.entries(JSON.parse(fs.readFileSync(idb_path, "utf8"))).map(([key, text]) => [key, Buffer.from(text, "base64")]) : []);
function idb_write() {
  if (idb_path) fs.writeFileSync(idb_path, JSON.stringify(Object.fromEntries([...idb_kept].map(([k, v]) => [k, v.toString("base64")]))));
}
/* Started with "idb-slow:MS", the first open is answered after MS milliseconds. */
const idb_slow_flag = flags.find((flag) => flag.startsWith("idb-slow:"));
let idb_slow_left = idb_slow_flag ? Number(idb_slow_flag.slice(9)) : 0;
function idb_request(answer) {
  const request = {};
  setImmediate(() => {
    request.result = answer();
    if (request.onsuccess) request.onsuccess();
  });
  return request;
}
/* Started with "idb-error", opening a database fails, as a browser that keeps nothing for the page
 * answers; with "idb-silent" it never answers at all, as some apps' built-in browsers do. */
const indexedDB_stand_in = {
  open(name) {
    const request = {};
    if (flags.includes("idb-silent")) return request;
    if (flags.includes("idb-error")) {
      setImmediate(() => {
        request.error = new Error("the browser keeps nothing for this page");
        if (request.onerror) request.onerror();
      });
      return request;
    }
    const slow = idb_slow_left;
    idb_slow_left = 0;
    const later = slow > 0 ? (work) => setTimeout(work, slow) : setImmediate;
    later(() => {
      const database = {
        createObjectStore() {},
        transaction: () => ({
          objectStore: () => ({
            get: (key) => idb_request(() => {
              const kept = idb_kept.get(`${name}/${key}`);
              return kept ? kept.buffer.slice(kept.byteOffset, kept.byteOffset + kept.length) : undefined;
            }),
            put: (value, key) => idb_request(() => {
              idb_kept.set(`${name}/${key}`, Buffer.from(value));
              idb_write();
              return key;
            }),
            delete: (key) => idb_request(() => {
              idb_kept.delete(`${name}/${key}`);
              idb_write();
              return undefined;
            }),
          }),
        }),
      };
      request.result = database;
      if (request.onupgradeneeded && !idb_kept.has(`${name}/opened`)) request.onupgradeneeded();
      if (request.onsuccess) request.onsuccess();
    });
    return request;
  },
};

const referrer_flag = flags.find((flag) => flag.startsWith("referrer:"));
const document = {
  ...listening(),
  referrer: referrer_flag ? referrer_flag.slice(9) : "",
  createElement(tag) {
    if (tag === "a") {
      return { href: "", download: "", click() { downloads.push({ name: this.download, bytes: blobs.get(this.href).bytes }); } };
    }
    if (tag === "div" && flags.includes("dom")) return made_part();
    if (tag !== "input") throw new Error(`page_harness: no element called ${tag} can be made`);
    const input = { ...listening(), type: "", files: [], click() { picks_asked += 1; pickers.push(this); } };
    return input;
  },
  get cookie() { return [...cookies].map(([name, value]) => `${name}=${value}`).join("; "); },
  set cookie(text) {
    const [pair, ...attributes] = text.split(";");
    const name = pair.slice(0, pair.indexOf("="));
    if (attributes.some((each) => each.trim() === "max-age=0")) cookies.delete(name);
    else cookies.set(name, pair.slice(pair.indexOf("=") + 1));
  },
  hidden: false,
  visibilityState: "visible",
  readyState: "loading",
  fullscreenElement: null,
  documentElement: { id: "page", requestFullscreen() { document.fullscreenElement = this; tell(document, "fullscreenchange"); return Promise.resolve(); } },
  getElementById: (id) => (ids.has(id) ? element(id) : null),
  hasFocus: () => focused,
  exitFullscreen() { document.fullscreenElement = null; tell(document, "fullscreenchange"); return Promise.resolve(); },
};

/* The sound device: made on a page's first key press or click, as a browser allows. It runs at the
 * rate it was asked for (the console's sound rate, unless the page made it another way), has no
 * AudioWorklet where the page is started with "no-worklet" (a page that is not a secure context),
 * and refuses to load one from a Blob where it is started with "refuse-worklet" (a content
 * security policy). A worklet it does load is the page's own processor code, run here, and pulled
 * 128 samples at a time by the "speaker" step, as the browser's audio thread would. */
let audio = null;
let speaker_node = null;
const processors = new Map();
const blob_texts = new Map();
class Blob {
  constructor(parts) {
    this.parts = parts;
    this.text = parts.filter((part) => typeof part === "string").join("");
    this.bytes = Buffer.concat(parts.filter((part) => part instanceof Uint8Array));
  }
}
URL.createObjectURL = (blob) => {
  const url = `blob:stand-in/${blob_texts.size}`;
  blob_texts.set(url, blob.text);
  blobs.set(url, blob);
  return url;
};
URL.revokeObjectURL = () => {};
class AudioWorkletProcessor {
  constructor() { this.port = { onmessage: null }; }
}

/* A web worker: the code at a Blob's address run on a thread of its own (node's worker_threads),
 * with the names a worker's code finds in a browser put in front of it: self, postMessage and
 * onmessage. It has no window and no document, as a browser's has none. Each one the page has
 * started and not ended is in +workers+. */
const workers = new Set();
const WORKER_NAMES = `
const { parentPort } = require("worker_threads");
const self = globalThis;
self.postMessage = (data, transfer) => parentPort.postMessage(data, transfer);
parentPort.on("message", (data) => { if (self.onmessage) self.onmessage({ data }); });
`;
class Worker {
  constructor(url) {
    const code = blob_texts.get(url);
    if (code === undefined) throw new Error(`no worker's code at ${url}`);
    this.thread = new (require("worker_threads").Worker)(WORKER_NAMES + code, { eval: true });
    /* A browser hands the page nothing from a worker it has ended, even what was already on its way. */
    this.thread.on("message", (data) => { if (workers.has(this) && this.onmessage) this.onmessage({ data }); });
    this.thread.on("error", (error) => {
      if (workers.has(this) && this.onerror) this.onerror({ message: String(error && error.stack || error) });
    });
    workers.add(this);
  }
  postMessage(data, transfer) { this.thread.postMessage(data, transfer); }
  terminate() {
    workers.delete(this);
    this.thread.terminate();
  }
}

const real_ms = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/* Waits, in real time, for the page to end every worker it started; a worker left running a minute
 * is a fault in the page. */
async function workers_ended() {
  const gives_up = Date.now() + 60000;
  while (workers.size > 0) {
    if (Date.now() > gives_up) throw new Error("page_harness: a worker the page started is still running a minute on");
    await real_ms(2);
  }
}
class AudioContext {
  constructor(options = {}) {
    this.state = "running";
    this.currentTime = 0;
    this.destination = {};
    this.sampleRate = options.sampleRate || 48000;
    if (!flags.includes("no-worklet")) this.audioWorklet = { addModule: (url) => this.add_module(url) };
    audio = this;
  }
  resume() { this.state = "running"; return Promise.resolve(); }
  suspend() { this.state = "suspended"; return Promise.resolve(); }
  createBuffer(_channels, length) { asked.buffers += 1; return { getChannelData: () => new Float32Array(length) }; }
  createBufferSource() { return { connect() {}, start() {} }; }
  async add_module(url) {
    if (flags.includes("refuse-worklet")) throw new Error("the page's content security policy refuses it");
    const code = blob_texts.get(url);
    if (code === undefined) throw new Error(`no module at ${url}`);
    const sandbox = vm.createContext({
      AudioWorkletProcessor, sampleRate: this.sampleRate, Float32Array, Math,
      registerProcessor: (name, processor) => processors.set(name, processor),
    });
    vm.runInContext(code, sandbox);
  }
}
class AudioWorkletNode {
  constructor(context, name, options) {
    this.processor = new (processors.get(name))(options);
    this.port = { postMessage: (data) => { posted.push(data); this.processor.port.onmessage({ data }); } };
    speaker_node = this;
  }
  connect() { this.connected = true; }
}

/* The four controllers there can be, in the browser's own shape for one, each at the index the
 * browser gives it: "pad" alone is the first. */
const pads = [null, null, null, null];
const controllers = [0, 1, 2, 3].map((index) => ({
  id: "Stand-in Controller (STANDARD GAMEPAD)", index, mapping: "standard", connected: true,
  buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
  axes: [0, 0, 0, 0],
}));

/* Controllers a browser gives with no "standard" mapping, by the shape "pad connect" takes. Every
 * axis reads 0 until a step moves it, as a browser's does before the first it hears of it. */
const SHAPES = {
  /* As Firefox on macOS gives a wired Xbox 360 controller, and the stand-in macOS makes of one. */
  "mac-xbox": { id: "045e-028e-Controller", buttons: 15, axes: 6 },
  unknown: { id: "1234-abcd-Some Pad", buttons: 12, axes: 4 },
  "other-unknown": { id: "5678-abcd-Other Pad", buttons: 12, axes: 4 },
  /* The measured id with another number of buttons, as another driver can list it. */
  "mac-xbox-other-driver": { id: "045e-028e-Controller", buttons: 11, axes: 6 },
  /* A controller macOS lists with nothing a browser can read. */
  buttonless: { id: "045e-0b12-Controller", buttons: 0, axes: 0 },
};

function shaped(shape, index) {
  const { id, buttons, axes } = SHAPES[shape];
  return { id, index, mapping: "", connected: true,
           buttons: Array.from({ length: buttons }, () => ({ pressed: false, value: 0 })), axes: new Array(axes).fill(0) };
}

const platform_flag = process.argv.slice(3).find((flag) => flag.startsWith("platform:"));
function get_gamepads() {
  if (!process.argv.includes("refuse-gamepads")) return pads.slice();
  const refused = new Error("Access to the feature \"gamepad\" is disallowed by permissions policy.");
  refused.name = "SecurityError";
  throw refused;
}

/* The browser's own names, put on node's global scope — node has a navigator, a performance clock
 * and a localStorage of its own, which these take the place of — so a classic script and a
 * module both find them as they would in a browser. */
const page = globalThis;
const address_flag = flags.find((flag) => flag.startsWith("address:"));
const address_location = address_flag
  ? { href: address_flag.slice(8), search: new URL(address_flag.slice(8)).search, reload() { reloads += 1; } }
  : { href: pathToFileURL(path.resolve(process.argv[2])).href, search: "", reload() { reloads += 1; } };
/* The window at the top of the frames: this one, or a frame's parent. */
const parent_flag = flags.find((flag) => flag.startsWith("framed-same-origin:"));
const top_window = parent_flag ? { location: { href: parent_flag.slice(19) } }
  : flags.includes("framed") ? { get location() { throw new Error("SecurityError: a window of another origin"); } }
  : page;
const browser = {
  ...listening(),
  window: page,
  document,
  AudioContext,
  AudioWorkletNode,
  Blob,
  /* Started with "refuse-worker", the browser refuses to start one, as a content security policy can. */
  Worker: flags.includes("refuse-worker") ? class { constructor() { throw new Error("the page's content security policy refuses it"); } } : Worker,
  navigator: {
    getGamepads: get_gamepads, platform: platform_flag ? platform_flag.slice("platform:".length) : "", clipboard: { writeText: async (words) => { clipboard = words; } },
    storage: { persist: async () => { persist_asks += 1; return !flags.includes("persist-refused"); } },
  },
  location: address_location,
  confirm(question) { questions.push(question); return !flags.includes("confirm-no"); },
  performance: { now: () => now },
  requestAnimationFrame: (callback) => {
    asked.frames += 1;
    const id = next_frame_id++;
    waiting.push({ id, callback });
    return id;
  },
  cancelAnimationFrame: (id) => {
    const at = waiting.findIndex((each) => each.id === id);
    if (at >= 0) waiting.splice(at, 1);
  },
  matchMedia: media,
  /* A web server holding the files beside the page: a name, or a file: URL to one of them. */
  fetch: async (url) => {
    const name = String(url).startsWith("file:") ? fileURLToPath(String(url)) : path.resolve(page_dir, String(url));
    if (!fs.existsSync(name)) return { ok: false, status: 404, statusText: "Not Found" };
    const bytes = fs.readFileSync(name);
    return { ok: true, status: 200, arrayBuffer: async () => bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length) };
  },
  indexedDB: indexedDB_stand_in,
  top: top_window,
  localStorage: { getItem: (key) => stored.get(key) ?? null,
                  setItem: (key, value) => { stored.set(key, value); local_write(); },
                  removeItem: (key) => { stored.delete(key); local_write(); } },
};
if (flags.includes("dom")) page.getComputedStyle = () => ({ position: "static" });
for (const [name, value] of Object.entries(browser)) {
  Object.defineProperty(page, name, { value, writable: true, configurable: true, enumerable: true });
}
Object.defineProperty(page, "devicePixelRatio", { get: () => pixel_ratio, configurable: true });
/* Started with "no-local-storage", asking for localStorage throws, as a browser that blocks storage
 * in a framed page does. */
if (flags.includes("no-local-storage")) {
  Object.defineProperty(page, "localStorage", {
    get() { throw new Error("SecurityError: the browser keeps nothing for this page"); }, configurable: true,
  });
}

function key(type, code, modifier, repeat = false) {
  tell(page, type, { code, repeat, metaKey: modifier === "meta", ctrlKey: modifier === "ctrl", altKey: modifier === "alt" });
}

function pad(...words) {
  const index = /^\d$/.test(words[0]) ? Number(words.shift()) : 0;
  const [action, a, b] = words;
  if (action === "connect" && a) controllers[index] = shaped(a, index);
  const controller = controllers[index];
  if (action === "connect") {
    pads[index] = controller;
    tell(page, "gamepadconnected", { gamepad: controller });
  } else if (action === "disconnect") {
    pads[index] = null;
    tell(page, "gamepaddisconnected", { gamepad: controller });
  } else if (action === "press" || action === "release") {
    controller.buttons[Number(a)] = { pressed: action === "press", value: action === "press" ? 1 : 0 };
  } else if (action === "pull") {
    /* A trigger part pulled: its value is how far, and the browser calls it pressed from half way. */
    controller.buttons[Number(a)] = { pressed: Number(b) >= 0.5, value: Number(b) };
  } else if (action === "axis") {
    controller.axes[Number(a)] = Number(b);
  } else if (action === "stick") {
    controller.axes[0] = Number(a);
    controller.axes[1] = Number(b);
  } else {
    throw new Error(`page_harness: no pad step called ${action}`);
  }
}

function visible(shown_now) {
  document.hidden = !shown_now;
  document.visibilityState = shown_now ? "visible" : "hidden";
  tell(document, "visibilitychange");
}

/* A browser gives a hidden page no frames; the time still passes. */
function play(frames) {
  for (let i = 0; i < frames; i++) {
    if (!document.hidden) for (const { callback } of waiting.splice(0)) callback(now);
    now += FRAME_MS;
  }
}

/* How much the page allocates a frame, while it plays +frames+ of them: V8's allocation sampler,
 * told to take a sample at every ALLOCATION_SAMPLE_BYTES allocated, with no randomness in where, and
 * to keep the samples of what was collected since, so the count is of everything allocated and the
 * same on every run. Gives the bytes a frame, to the nearest sample. The browser's collector has to
 * take back every byte of it, and a page that leaves it a great deal pauses for it. */
const ALLOCATION_SAMPLE_BYTES = 256;
function allocated_a_frame(frames) {
  const v8 = require("v8");
  const inspector = require("inspector");
  v8.setFlagsFromString("--sampling-heap-profiler-suppress-randomness");
  const session = new inspector.Session();
  session.connect();
  let samples = 0;
  session.post("HeapProfiler.enable");
  session.post("HeapProfiler.startSampling", {
    samplingInterval: ALLOCATION_SAMPLE_BYTES, includeObjectsCollectedByMajorGC: true, includeObjectsCollectedByMinorGC: true,
  });
  play(frames);
  session.post("HeapProfiler.stopSampling", (error, result) => {
    if (error) throw new Error(`page_harness: the allocation sampler stopped: ${error.message}`);
    samples = result.profile.samples.length;
  });
  session.disconnect();
  return Math.round((samples * ALLOCATION_SAMPLE_BYTES) / frames);
}

/* The page was busy with something else: the time passes and no frame comes. */
function skip(frames) {
  now += Number(frames) * FRAME_MS;
}

function picture(id = "screen") {
  const pixels = shown[id];
  if (!pixels) throw new Error(`page_harness: nothing was drawn on a canvas of id ${id}`);
  const colors = [];
  for (let i = 0; i < pixels.length; i += 4) {
    colors.push((pixels[i] >> 3) | ((pixels[i + 1] >> 3) << 5) | ((pixels[i + 2] >> 3) << 10));
  }
  return colors.join(",");
}

/* The four bytes (red, green, blue, alpha) the canvas of that id holds at (x, y), as the browser keeps them. */
function bytes_at(id, x, y) {
  const pixels = shown[id];
  if (!pixels) throw new Error(`page_harness: nothing was drawn on a canvas of id ${id}`);
  const at = (y * 240 + x) * 4;
  return Array.from(pixels.slice(at, at + 4)).join(",");
}

/* The browser's audio thread: while the sound device is running, its speaker is asked for its next
 * 128 samples, +quanta+ times, and what it puts out is kept (the left channel, and the right). */
function pull_speaker(quanta) {
  for (let i = 0; i < quanta; i++) {
    if (!audio || audio.state !== "running" || !speaker_node) continue;
    const out = [new Float32Array(128), new Float32Array(128)];
    speaker_node.processor.process([], [out], {});
    heard[0].push(...out[0]);
    heard[1].push(...out[1]);
  }
}

function text(id) {
  const found = document.getElementById(id);
  if (!found) return `text ${id} (none)`;
  return `text ${id} ${found.hidden ? "hidden " : ""}${found.textContent}`;
}

function state() {
  const filling = document.fullscreenElement ? document.fullscreenElement.id : "none";
  return `state audio=${audio ? audio.state : "none"} fullscreen=${filling} kept=${kept}`;
}

/* The rest of the page read in: every part there, and the document says it has loaded. */
function page_read() {
  ids = new Set([...ids, ...ids_in(html)]);
  document.readyState = "interactive";
  tell(document, "DOMContentLoaded");
}

/* A module is written beside the page for the moment it runs, so what it imports by a relative
 * name ("./game.mjs") is found where the browser would find it. */
async function run_module() {
  const file = path.join(path.dirname(path.resolve(process.argv[2])), `.page-module-${process.pid}.mjs`);
  fs.writeFileSync(file, script);
  try {
    await import(pathToFileURL(file).href);
  } finally {
    fs.rmSync(file, { force: true });
  }
}

async function main() {
  if (is_module) {
    document.readyState = "interactive";
    await run_module();
    page_read();
  } else {
    /* An inline script is the document's current one while it runs, with no address of its own. */
    document.currentScript = { src: "" };
    vm.runInThisContext(script);
    document.currentScript = null;
    page_read();
  }
  /* Whatever the page fetched has arrived, as it would long before a person pressed anything. */
  await new Promise((resolve) => setTimeout(resolve, 20));
  await steps();
}

/* Between steps the page's promises settle (a worklet loaded, a sound device suspended), as they
 * would in the time between a person's key presses. */
const settle = () => new Promise((resolve) => setImmediate(resolve));

/* Every step read from the input, in order, and then what was printed. */
async function steps() {
  const printed = [];
  for (const line of fs.readFileSync(0, "utf8").split("\n")) {
    const [step, what, ...rest] = line.trim().split(" ");
    if (step === "down") key("keydown", what, rest[0]);
    else if (step === "repeat") key("keydown", what, rest[0], true);
    else if (step === "up") key("keyup", what);
    else if (step === "pad") pad(what, ...rest);
    else if (step === "blur") { focused = false; tell(page, "blur"); }
    else if (step === "focus") { focused = true; tell(page, "focus"); }
    else if (step === "hide") visible(false);
    else if (step === "show") visible(true);
    else if (step === "click") { tell(element(what), "click"); tell(page, "pointerdown", { pointerType: "mouse" }); tell(page, "click"); }
    else if (step === "finger") finger(what, ...rest);
    else if (step === "lift") lift(what, "pointerup");
    else if (step === "cancel") lift(what, "pointercancel");
    else if (step === "pointer") pointer(what);
    else if (step === "check" || step === "uncheck") { element(what).checked = step === "check"; tell(element(what), "change"); }
    else if (step === "play") play(Number(what));
    else if (step === "skip") skip(what);
    else if (step === "allocated") printed.push(`allocated ${allocated_a_frame(Number(what))}`);
    else if (step === "pixel") printed.push(`pixel ${bytes_at(what, Number(rest[0]), Number(rest[1]))}`);
    else if (step === "counts") printed.push(`counts frames=${asked.frames} pictures=${asked.pictures} buffers=${asked.buffers}`);
    else if (step === "speaker") pull_speaker(Number(what));
    else if (step === "heard") printed.push(`heard ${heard[0].length} ${heard[0].join(",")}`);
    else if (step === "posted") printed.push(`posted ${posted.length} ${posted.flatMap((data) => Array.from(data.left || data)).join(",")}`);
    else if (step === "picture") printed.push(`picture ${picture(what)}`);
    else if (step === "js") {
      const result = vm.runInThisContext(line.trim().slice(3));
      if (result !== undefined) printed.push(`js ${result}`);
    }
    else if (step === "choose") {
      const picker = pickers.shift();
      const folder = fs.statSync(what).isDirectory();
      if (folder !== Boolean(picker.webkitdirectory)) {
        throw new Error(`page_harness: the page opened a ${picker.webkitdirectory ? "folder" : "file"} picker, and ${what} is not one`);
      }
      picker.files = folder ? folder_files(what) : [picked_file(what, path.basename(what))];
      tell(picker, "change");
      for (let i = 0; i < 20; i++) await settle();
    }
    else if (step === "cancel-pick") tell(pickers.shift(), "cancel");
    else if (step === "picker") printed.push(`picker ${picks_asked}`);
    else if (step === "settle") {
      await workers_ended();
      for (let i = 0; i < 20; i++) await settle();
    }
    else if (step === "work") {
      const before = asked.frames;
      for (let frames = 0; frames < 3 || workers.size > 0; frames++) {
        play(1);
        await real_ms(2);
      }
      printed.push(`worked frames=${asked.frames - before}`);
    }
    else if (step === "text") printed.push(text(what));
    else if (step === "downloaded") {
      printed.push("downloaded");
      for (const file of downloads) printed.push(`downloaded ${file.name} ${file.bytes.toString("hex")}`);
    }
    else if (step === "reloads") printed.push(`reloads ${reloads}`);
    else if (step === "confirmed") printed.push(`confirmed ${questions.join(" | ")}`);
    else if (step === "resize") resize(what, rest[0]);
    else if (step === "style") {
      const style = element(what).style;
      printed.push(`style ${what} width=${style.width || "-"} height=${style.height || "-"} outline=${style.outline || "-"}`);
    }
    else if (step === "drag-enter") drag_enter();
    else if (step === "drag-leave") tell(page, "dragleave");
    else if (step === "drop") {
      if (drop(what)) printed.push(`opened ${path.basename(what)}`);
      for (let i = 0; i < 20; i++) await settle();
    }
    else if (step === "entries-read") printed.push(`entries-read ${entries_read.join(",")}`);
    else if (step === "persist") printed.push(`persist ${persist_asks}`);
    else if (step === "cookie") printed.push(`cookie ${document.cookie}`);
    else if (step === "workers") printed.push(`workers ${workers.size}`);
    else if (step === "wait") await real_ms(Number(what));
    else if (step === "clipboard") printed.push(`clipboard ${clipboard}`);
    else if (step === "state") printed.push(state());
    else if (step) throw new Error(`page_harness: no step called ${step}`);
    await settle();
  }
  if (ids.has("said") && !element("said").hidden) printed.push(`said ${element("said").textContent}`);
  write_whole(`${printed.join("\n")}\n`);
}

/* Everything printed, written whole: one write to a pipe may take only part of a long text (a
 * picture is a great many numbers), or none while the reader is behind. */
function write_whole(text) {
  const bytes = Buffer.from(text);
  for (let at = 0; at < bytes.length;) {
    try {
      at += fs.writeSync(1, bytes, at);
    } catch (error) {
      if (error.code !== "EAGAIN") throw error;
    }
  }
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
