/*
 * Which seat each gamepad is in, in the desktop window (rg_sdl.c). A game for more than
 * one player reads player 2, 3 and 4's buttons (`held(:left, player: 2)`), so the window gives
 * those players something to press. Only a game whose `players:` seats two or more is played this
 * way (rg_seats_several_players); any other plays as it always did, every gamepad and key player 1's,
 * so a second gamepad, or one the computer reports twice, is never a player the game does not read.
 *
 * A gamepad plugged in takes the lowest seat no gamepad has, from 1 up, and keeps it for as long
 * as it stays plugged in. It plays the player of its seat's number until player 1 gives it another
 * in the menu (rg_window_player_of_gamepad): the first gamepad is player 1, as it always was, and
 * the second is player 2. A gamepad pulled out leaves its seat free, and the next one plugged in
 * takes it: pull out the second gamepad and plug it in again, and it is in seat 2 again, while the
 * third stayed in seat 3 throughout.
 *
 * The keyboard is player 1's and player 2's, each with keys of their own, which rg_window.c keeps
 * (rg_window_use_keyboard).
 *
 * Players 3 and 4 are gamepads only. Four people round one keyboard do not fit, and many keyboards
 * cannot report more than a few keys down at once: a third set would lose presses as soon as two
 * players held a direction and a button each.
 *
 * Nothing here is SDL's, so it is tested as plain C (test_native_seats.rb).
 */
#ifndef RG_SEATS_H
#define RG_SEATS_H

#include <stdint.h>

/* As many gamepads as have a seat at once. */
#define RG_SEATS_MOST 8

/* Whether a game whose build seats +max_players+ (rg_game_seats, 0 for none named) gives each
 * gamepad a player of its own and player 2 keys. */
static inline int rg_seats_several_players(int32_t max_players) { return max_players > 1; }

/* The gamepads plugged in and each one's seat: +ids+ is the window's number for the gamepad,
 * and +seats+ its seat from 1, 0 where the place is empty. Starts zeroed. */
typedef struct {
  uint32_t ids[RG_SEATS_MOST];
  int seats[RG_SEATS_MOST];
} rg_seats;

/* The seat gamepad +id+ is in: 0 when it has none. */
static inline int rg_seats_seat(const rg_seats *seats, uint32_t id) {
  for (int i = 0; i < RG_SEATS_MOST; i++)
    if (seats->seats[i] && seats->ids[i] == id) return seats->seats[i];
  return 0;
}

/* Gamepad +id+ plugged in: it takes the lowest seat no gamepad has, and that seat is returned.
 * A gamepad already seated keeps its seat. 0 when every place is taken. */
static inline int rg_seats_join(rg_seats *seats, uint32_t id) {
  int had = rg_seats_seat(seats, id);
  if (had) return had;
  int seat = 1;
  for (int taken = 1; taken;) {
    taken = 0;
    for (int i = 0; i < RG_SEATS_MOST; i++)
      if (seats->seats[i] == seat) taken = 1;
    if (taken) seat++;
  }
  for (int i = 0; i < RG_SEATS_MOST; i++) {
    if (seats->seats[i]) continue;
    seats->ids[i] = id;
    seats->seats[i] = seat;
    return seat;
  }
  return 0;
}

/* The seats that have a gamepad, the lowest first, into +taken+ (RG_SEATS_MOST of them); gives
 * how many. */
static inline int rg_seats_taken(const rg_seats *seats, int *taken) {
  int count = 0;
  for (int i = 0; i < RG_SEATS_MOST; i++) {
    if (!seats->seats[i]) continue;
    int at = count++;
    for (; at > 0 && taken[at - 1] > seats->seats[i]; at--) taken[at] = taken[at - 1];
    taken[at] = seats->seats[i];
  }
  return count;
}

/* Gamepad +id+ pulled out: its seat is free for the next one. */
static inline void rg_seats_leave(rg_seats *seats, uint32_t id) {
  for (int i = 0; i < RG_SEATS_MOST; i++)
    if (seats->seats[i] && seats->ids[i] == id) seats->seats[i] = 0;
}

/* How many players to hand the runtime: up to the last of +masks+ (+most+ of them) holding a
 * button, and at least 1. The runtime keeps a player connected once it has been handed one. */
static inline int32_t rg_seats_players_holding(const uint32_t *masks, int32_t most) {
  int32_t count = 1;
  for (int32_t player = 0; player < most; player++)
    if (masks[player]) count = player + 1;
  return count;
}

#endif
