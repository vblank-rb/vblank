/*
 * Which player each gamepad and key is, in the desktop window (rg_sdl.c). A game for more than
 * one player reads player 2, 3 and 4's buttons (`held(:left, player: 2)`), so the window gives
 * those players something to press. Only a game whose `players:` seats two or more is played this
 * way (rg_seats_several_players); any other plays as it always did, every gamepad and key player 1's,
 * so a second gamepad, or one the computer reports twice, is never a player the game does not read.
 *
 * Each gamepad is a player. A gamepad plugged in takes the lowest player nobody's gamepad has, from
 * player 1 up, and keeps that player for as long as it stays plugged in. So the first gamepad is
 * player 1, as it always was, and the second is player 2. A gamepad pulled out leaves its player
 * free, and the next one plugged in takes it: pull out player 2's gamepad and plug it in again, and
 * it is player 2 again, while player 3 stayed player 3 throughout.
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

/* As many gamepads as have a player at once. */
#define RG_SEATS_MOST 8

/* Whether a game whose build seats +max_players+ (rg_game_seats, 0 for none named) gives each
 * gamepad a player of its own and player 2 keys. */
static inline int rg_seats_several_players(int32_t max_players) { return max_players > 1; }

/* The gamepads plugged in and each one's player: +ids+ is the window's number for the gamepad,
 * and +players+ its player from 1, 0 where the place is empty. Starts zeroed. */
typedef struct {
  uint32_t ids[RG_SEATS_MOST];
  int players[RG_SEATS_MOST];
} rg_seats;

/* The player gamepad +id+ is: 0 when it has none. */
static inline int rg_seats_player(const rg_seats *seats, uint32_t id) {
  for (int i = 0; i < RG_SEATS_MOST; i++)
    if (seats->players[i] && seats->ids[i] == id) return seats->players[i];
  return 0;
}

/* Gamepad +id+ plugged in: it takes the lowest player no gamepad has, and that player is returned.
 * A gamepad already seated keeps its player. 0 when every place is taken. */
static inline int rg_seats_join(rg_seats *seats, uint32_t id) {
  int had = rg_seats_player(seats, id);
  if (had) return had;
  int player = 1;
  for (int taken = 1; taken;) {
    taken = 0;
    for (int i = 0; i < RG_SEATS_MOST; i++)
      if (seats->players[i] == player) taken = 1;
    if (taken) player++;
  }
  for (int i = 0; i < RG_SEATS_MOST; i++) {
    if (seats->players[i]) continue;
    seats->ids[i] = id;
    seats->players[i] = player;
    return player;
  }
  return 0;
}

/* Gamepad +id+ pulled out: its player is free for the next one. */
static inline void rg_seats_leave(rg_seats *seats, uint32_t id) {
  for (int i = 0; i < RG_SEATS_MOST; i++)
    if (seats->players[i] && seats->ids[i] == id) seats->players[i] = 0;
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
