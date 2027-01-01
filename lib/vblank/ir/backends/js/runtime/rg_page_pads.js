/*
 * The controllers of a web page. One place asks the browser for them (navigator.getGamepads), and
 * everything else (the game, the menu, choosing a button, the players) asks here. Each controller
 * comes with its buttons by the numbers of the W3C Gamepad specification's "standard" layout and its
 * left stick as axes 0 and 1. A controller with nothing to press is left out.
 *
 * ### What a browser gives
 *
 * A button's number means a place on the controller only where its mapping is "standard"
 * (https://www.w3.org/TR/gamepad/#remapping). Where it is not, the numbers are the browser's own.
 * Firefox's source (dom/gamepad) shows which controllers that is. On macOS it remaps the models it
 * lists to the standard layout, and gives any other by number. On Windows it gives every XInput
 * controller as standard ("xinput"), and remaps the others it lists. On Linux it gives standard for
 * a controller whose driver reports gamepad buttons (BTN_GAMEPAD), and uses its list for the rest.
 *
 * An axis reads 0 until the browser first hears of it, whatever it reads at rest.
 *
 * This file is inside createGame(host), as rg_page.js is.
 */

/* The controllers given with no "standard" mapping whose numbers are known. A row names the start of
 * the id, the system (navigator.platform), and how many buttons and axes there are, since another
 * driver under the same id can list others. Its +buttons+ are the browser's number of each standard
 * button, 0 to 16 (null where the standard button is a trigger), and its +triggers+ the axes of the
 * left trigger and the right.
 *
 * ### 045e-028e in Firefox on macOS
 *
 * This id is an Xbox 360 wired controller, and more than one model gives it: a controller with an
 * Xbox 360 mode, and the stand-in macOS makes for a controller its Game Controller framework
 * drives, once the player turns on "Increase controller compatibility" for the browser (Apple,
 * "Understanding game controller backward compatibility").
 *
 * Firefox on macOS numbers buttons and axes in the order IOKit lists the device's elements
 * (dom/gamepad/cocoa/CocoaGamepad.cpp, Gamepad::init) and has no remapping for 045e:028e
 * (GamepadRemapping.cpp, GetGamepadRemapper). For macOS's own driver that order is: both sticks
 * (axes 0 to 3); the d-pad up, down, left and right; Start, Back, the two stick buttons, the two
 * shoulders and the guide; the bottom, right, left and top face buttons; then the two triggers
 * (axes 4 and 5). It was read from the element list, and the d-pad, Start, Back and shoulders were
 * confirmed by presses. A third-party driver can list them otherwise, and the player then chooses
 * the buttons in the menu. */
const PAGE_PAD_TABLE = [
  { id: "045e-028e-", system: /^Mac/, button_count: 15, axis_count: 6,
    buttons: [11, 12, 13, 14, 8, 9, null, null, 5, 4, 6, 7, 0, 1, 2, 3, 10], triggers: [4, 5] },
];

const PAGE_BUTTON_DOWN = { pressed: true, value: 1 };
const PAGE_BUTTON_UP = { pressed: false, value: 0 };

/* The standard d-pad buttons of each way a hat points, from up and then clockwise. */
const PAGE_HAT_WAYS = [[12], [12, 15], [15], [15, 13], [13], [13, 14], [14], [14, 12]];

/* Whose numbers a controller's buttons are in, as page_pads gives it: the standard layout's, or,
 * for a controller the page does not know, the browser's own for that id. */
function page_pad_numbers(pad) { return pad.unknown ? pad.id : "standard"; }

/* Whether the page can use the controller +pad+: one connected, with a button to press. macOS can
 * list a controller with no buttons beside the stand-in that has them, and it must not be a player. */
function page_pad_usable(pad) { return Boolean(pad && pad.connected && pad.buttons.length > 0); }

/* The table's row for +pad+, or undefined. */
function page_pad_row(pad) {
  const system = (typeof navigator !== "undefined" && navigator.platform) || "";
  return PAGE_PAD_TABLE.find((row) => pad.id.startsWith(row.id) && row.system.test(system) &&
    pad.buttons.length === row.button_count && pad.axes.length === row.axis_count);
}

/* A trigger given as an axis, from -1 let go to 1 pulled all the way, as the standard layout's
 * button. An axis that reads exactly 0 has not been heard of, since a trigger of 256 steps never
 * gives 0 (2 * step / 255 - 1). */
function page_axis_trigger(value) {
  const pulled = value ? (value + 1) / 2 : 0;
  return { pressed: pulled >= 0.5, value: pulled };
}

/* +pad+ by the standard layout's numbers, as its +row+ has them. */
function page_translated_pad(pad, row) {
  const buttons = row.buttons.map((from) => (from === null ? PAGE_BUTTON_UP : pad.buttons[from]));
  row.triggers.forEach((axis, at) => { buttons[6 + at] = page_axis_trigger(pad.axes[axis]); });
  return { index: pad.index, id: pad.id, buttons, axes: pad.axes.slice(0, 4) };
}

/* A controller the page does not know: its buttons by the browser's own numbers, for the player to
 * choose from in the menu. The stick is axes 0 and 1, the usual order, read as they are.
 *
 * Some give the d-pad as one axis, a hat. Firefox scales a hat's values to -1 for up and then
 * clockwise in sevenths, and its 8 for "no way" comes out past 1. No stick or trigger reads past 1,
 * so an axis that once did is a hat, kept in +hats+, and presses the standard d-pad's buttons. This
 * holds for a hat numbered from 0. One numbered from 1 rests below -1 instead, and is not read as a
 * d-pad; a reading below -1 points no way. */
function page_unknown_pad(pad, hats) {
  pad.axes.forEach((value, at) => { if (value > 1) hats.add(at); });
  let buttons = pad.buttons;
  if (hats.size) {
    buttons = Array.from(pad.buttons);
    while (buttons.length < 16) buttons.push(PAGE_BUTTON_UP);
    for (const at of hats) {
      const value = pad.axes[at];
      if (!value || value > 1 || value < -1) continue;
      for (const number of PAGE_HAT_WAYS[Math.round((value + 1) * 3.5)]) buttons[number] = PAGE_BUTTON_DOWN;
    }
  }
  const axes = [0, 1].map((at) => {
    const value = pad.axes[at] || 0;
    return hats.has(at) || value < -1 ? 0 : value;
  });
  return { index: pad.index, id: pad.id, buttons, axes, unknown: true };
}

/* The controllers of a game made with +host+: read() gives the ones connected now. A browser that
 * throws when asked (a frame that is not allowed controllers) has none, and +refused+ says so until
 * it answers. */
function page_pads(host) {
  const hats_by_index = new Map(); /* each unknown controller's hats, and its id (page_unknown_pad) */
  let refused = false;

  function given_by_browser() {
    if (host.gamepads === false || typeof navigator === "undefined" || !navigator.getGamepads) return [];
    try {
      const given = navigator.getGamepads();
      refused = false;
      return given;
    } catch (error) {
      refused = true;
      return [];
    }
  }

  function by_standard_numbers(pad) {
    if (pad.mapping === "standard") return pad;
    const row = page_pad_row(pad);
    if (row) return page_translated_pad(pad, row);
    let seen = hats_by_index.get(pad.index);
    if (!seen || seen.id !== pad.id) {
      seen = { id: pad.id, hats: new Set() };
      hats_by_index.set(pad.index, seen);
    }
    return page_unknown_pad(pad, seen.hats);
  }

  return {
    get refused() { return refused; },
    read() {
      const found = [];
      for (const pad of given_by_browser()) if (page_pad_usable(pad)) found.push(by_standard_numbers(pad));
      for (const index of hats_by_index.keys()) if (!found.some((pad) => pad.index === index)) hats_by_index.delete(index);
      return found;
    },
  };
}
