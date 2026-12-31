/*
 * The window menu's C (runtime/rg_window_menu.c) driven a command to a line, for
 * test_native_window_menu.rb to play the same keys through it and through the Ruby copy:
 *
 *   players N NUMBERS...             the window of a game for N players, whose keyboard table is
 *                                    NUMBERS (rg_game_keyboard); before any other command
 *   gamepads SEATS...                the seats that have a gamepad now
 *   picture 240 160                  a window that many pixels at each size, the menu closed
 *   most_scale 6                     the biggest the window can be made
 *   toggle                           open the menu, or close it
 *   leave_page                       back from a page of the menu to the list
 *   press up|down|left|right|enter|close
 *   hotkey name                      a hotkey pressed, as rg_window.c takes it: frame_rate, mute...
 *   capture_key N                    a key pressed, by number, while one is being chosen
 *   capture_pad N                    a gamepad button pressed, by SDL's number, the same
 *   draw WIDTH HEIGHT DENSITY HELD FAST RATE WORK
 *                                    print what the menu draws; rate and work are words, - for none
 *   watch_begin                      the game's variables read afresh: none yet
 *   watch name value                 ...and one of them, as the window reads it from the game
 *   type_key N                       a key pressed, by SDL's number, for the window of variables
 *   variables up|down|close          a key of the menu's pressed, for the window of variables
 *   problems words                   what could not be used in the settings file, a | for each line break
 *   tell words                       what a shell tells the player, the same, under the title Load ROM
 *   tell_titled title words          what the window tells the player under title, a _ for each space in it
 *   fits width height density        print "fits 1" when every box shown fits a window that size, else "fits 0"
 *   answer                           a button pressed, which answers what the window says
 *   state                            print whether it is open and whether Quit was chosen
 *   slot N WORDS                     what slot N (0 is the quick one) says at its right, as a state's time
 *   request                          print the save or load the menu asked for and use it up:
 *                                    "request save 3", "request load 0", or "request none"
 *
 * What is drawn is printed a part to a line: "box x y width height radius r g b a", or
 * "words r g b a text" followed by a "letter" line for each letter, its rectangle in the font's
 * picture and in the window. Then "end".
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rg_window.h"
#include "rg_window_menu.h"

static rg_menu_drawing drawing;

/* The menu's key a word names, in rg_menu_key's order. */
static rg_menu_key key_named(const char *name) {
  static const char *const names[] = {"up", "down", "left", "right", "enter", "close"};
  for (int i = 0; i < (int)(sizeof names / sizeof names[0]); i++)
    if (strcmp(name, names[i]) == 0) return (rg_menu_key)i;
  fprintf(stderr, "no menu key is called %s\n", name);
  exit(2);
}

static void print_drawing(void) {
  for (int i = 0; i < drawing.part_count; i++) {
    const rg_menu_part *part = &drawing.parts[i];
    if (part->is_box) {
      printf("box %d %d %d %d %d %d %d %d %d\n", part->x, part->y, part->width, part->height, part->radius, part->color[0], part->color[1],
             part->color[2], part->color[3]);
      continue;
    }
    printf("words %d %d %d %d %s\n", part->color[0], part->color[1], part->color[2], part->color[3], part->text);
    for (int l = part->first_letter; l < part->first_letter + part->letter_count; l++) {
      const rg_menu_letter *letter = &drawing.letters[l];
      printf("letter %d %d %d %d %d %d %d %d\n", letter->from[0], letter->from[1], letter->from[2], letter->from[3], letter->to[0],
             letter->to[1], letter->to[2], letter->to[3]);
    }
  }
  printf("end\n");
}

int main(void) {
  rg_window_use_defaults();
  rg_window_menu_reset(240, 160);
  char line[1024];
  while (fgets(line, sizeof line, stdin)) {
    char *command = strtok(line, " \n");
    if (!command) continue;
    if (strcmp(command, "players") == 0) {
      static int32_t table[1 + 3 * 80];
      int players = atoi(strtok(NULL, " \n"));
      size_t used = 0;
      for (char *word = strtok(NULL, " \n"); word && used < sizeof table / sizeof table[0]; word = strtok(NULL, " \n"))
        table[used++] = atoi(word);
      rg_window_use_keyboard(table);
      rg_window_use_players(players);
      rg_window_use_defaults();
    } else if (strcmp(command, "gamepads") == 0) {
      int seats[8], count = 0;
      for (char *word = strtok(NULL, " \n"); word && count < 8; word = strtok(NULL, " \n")) seats[count++] = atoi(word);
      rg_window_menu_set_gamepads(seats, count);
    } else if (strcmp(command, "picture") == 0) {
      int width = atoi(strtok(NULL, " \n"));
      int height = atoi(strtok(NULL, " \n"));
      rg_window_menu_reset(width, height);
    } else if (strcmp(command, "most_scale") == 0) {
      rg_window_menu_set_most_scale(atoi(strtok(NULL, " \n")));
    } else if (strcmp(command, "toggle") == 0) {
      rg_window_menu_toggle();
    } else if (strcmp(command, "press") == 0) {
      rg_window_menu_press(key_named(strtok(NULL, " \n")));
    } else if (strcmp(command, "leave_page") == 0) {
      rg_window_menu_leave_page();
    } else if (strcmp(command, "capture_key") == 0) {
      rg_window_capture_key(atoi(strtok(NULL, " \n")));
    } else if (strcmp(command, "capture_pad") == 0) {
      rg_window_capture_pad(atoi(strtok(NULL, " \n")));
    } else if (strcmp(command, "hotkey") == 0) {
      const char *name = strtok(NULL, " \n");
      for (int h = 0; h < RG_HOTKEY_COUNT; h++)
        if (strcmp(rg_window_hotkey_setting(h), name) == 0) rg_window_hotkey_changed(h, 1);
    } else if (strcmp(command, "draw") == 0) {
      int width = atoi(strtok(NULL, " \n"));
      int height = atoi(strtok(NULL, " \n"));
      double density = strtod(strtok(NULL, " \n"), NULL);
      int held = atoi(strtok(NULL, " \n"));
      int fast = atoi(strtok(NULL, " \n"));
      const char *rate = strtok(NULL, " \n");
      const char *work = strtok(NULL, " \n");
      rg_window_menu_draw(&drawing, width, height, density, held, fast, strcmp(rate, "-") ? rate : NULL,
                          strcmp(work, "-") ? work : NULL);
      print_drawing();
    } else if (strcmp(command, "watch_begin") == 0) {
      rg_window_watch_begin();
    } else if (strcmp(command, "watch") == 0) {
      const char *name = strtok(NULL, " \n");
      rg_window_watch_note(name, (int32_t)atol(strtok(NULL, " \n")));
    } else if (strcmp(command, "type_key") == 0) {
      rg_window_menu_type_key(atoi(strtok(NULL, " \n")));
    } else if (strcmp(command, "variables") == 0) {
      rg_window_menu_press_on_variables(key_named(strtok(NULL, " \n")));
    } else if (strcmp(command, "problems") == 0 || strcmp(command, "tell") == 0 || strcmp(command, "tell_titled") == 0) {
      int problems = strcmp(command, "problems") == 0;
      char shell_title[] = "Load ROM";
      char *title = strcmp(command, "tell_titled") == 0 ? strtok(NULL, " \n") : shell_title;
      for (char *c = title; c && *c; c++)
        if (*c == '_') *c = ' ';
      char *words = strtok(NULL, "\n");
      for (char *c = words; c && *c; c++)
        if (*c == '|') *c = '\n';
      if (problems) rg_window_set_problems(words ? words : "");
      else rg_window_tell(title ? title : "", words ? words : "");
    } else if (strcmp(command, "fits") == 0) {
      int width = atoi(strtok(NULL, " \n"));
      int height = atoi(strtok(NULL, " \n"));
      double density = strtod(strtok(NULL, " \n"), NULL);
      printf("fits %d\n", rg_window_menu_messages_fit(width, height, density));
    } else if (strcmp(command, "answer") == 0) {
      rg_window_menu_answer_messages();
    } else if (strcmp(command, "slot") == 0) {
      int slot = atoi(strtok(NULL, " \n"));
      const char *words = strtok(NULL, "\n");
      rg_window_set_state_slot_text(slot, words ? words : "");
    } else if (strcmp(command, "request") == 0) {
      rg_state_request request;
      if (rg_window_take_state_request(&request)) printf("request %s %d\n", request.saving ? "save" : "load", request.slot);
      else printf("request none\n");
    } else if (strcmp(command, "state") == 0) {
      printf("open %d quit %d\n", rg_window_menu_is_open(), rg_window_menu_quit_chosen());
    }
  }
  return 0;
}
