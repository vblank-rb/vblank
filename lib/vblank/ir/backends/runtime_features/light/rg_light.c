/*
 * A light (Framebuffer#shade_outside, Reference#work_out_shade): a `spotlight` or an `iris_out`,
 * which darkens the picture everywhere outside one span of each row, as it is shown. A runtime
 * feature (backends/runtime_features.rb): this file is included at the end of rg_screen.c, for a
 * game that has a light, so it reads the screen's own state and painters as if it were written
 * there. A game with no light builds without it.
 *
 * The screen never asks it about a pixel. It asks once a read for the colour table and the rows
 * (rg_light_dim_filter) that the darkened part of the picture is read through.
 */
#include "rg_light.h"

/* Each row's lit span as the gap between frames last worked it out, and how many sixteenths the
 * rest of the row is darkened by: nought until then, which darkens nothing. */
static int32_t shade_spans[RG_SCREEN_HEIGHT][2];
static int32_t shade_steps;
static int32_t shade_row;

int32_t rg_shade_line(void) { return shade_row; }

/* Where the row's span starts, and then where it ends: two calls, so the game works the left
 * edge out before the right one, as the interpreter does — the arguments of one call could be
 * worked out in either order. */
void rg_shade_left(int32_t left) { shade_spans[shade_row][0] = left; }
void rg_shade_right(int32_t right) { shade_spans[shade_row][1] = right; }

/* FadeSteps.sixteenths: the amount out of 100, in the display's sixteenths. */
void rg_shade_darkness(int32_t amount) { shade_steps = whole_sixteenths(amount); }

/* A light that shows nothing outside it (Nodes::ShadeOutside#shuts_out, Framebuffer#outside_light):
 * the same amount, which is then only on (more than no sixteenths) or off, and the rest of each
 * row shows the colour of nothing drawn in place of the picture darkened. */
static int32_t shade_shuts_out;
void rg_shade_shut_out(int32_t amount) {
  shade_steps = whole_sixteenths(amount);
  shade_shuts_out = 1;
}

/* The filter the darkened part of the picture is read through: the table darkens a colour by the
 * light's steps, and each screen row says which of its pixels are dark, a pixel being changed when
 * +inverted+ XOR from <= x < to (see shown_filter). Worked out at the end of
 * rg_screen_work_out_shade, which is the only place the spans change. */
static shown_filter dim_filter;
static uint16_t dim_table[65536];
static int32_t dim_rows[RG_SCREEN_HEIGHT][3];
static int32_t dim_table_steps = -1; /* the steps the table was made for, or -1 for none yet */

/* Framebuffer#lit?, row by row: is (x, y) inside its row's span? A span that comes round the edge
 * (left past right) is lit outside [right, left), so the dark pixels are the ones within it; a
 * span that does not is lit within [left, right), so the dark ones are outside it. */
static void fill_dim_rows(void) {
  for (int32_t y = 0; y < RG_SCREEN_HEIGHT; y++) {
    int32_t left = shade_spans[y][0], right = shade_spans[y][1];
    dim_rows[y][0] = left <= right ? left : right;
    dim_rows[y][1] = left <= right ? right : left;
    dim_rows[y][2] = left <= right;
  }
}

/* Reference#work_out_shade: every row's span from the game's own expressions, top to bottom,
 * then the amount. */
void rg_screen_work_out_shade(void) {
  for (shade_row = 0; shade_row < RG_SCREEN_HEIGHT; shade_row++) rg_game_shade_span();
  rg_game_shade_amount();
  fill_dim_rows();
}

/* Framebuffer#light_off=: whether the scene that just ran has the light switched off, set as
 * the frame ends, before it is shown (Reference#advance_frame). */
static int32_t shade_off;
void rg_shade_switch(int32_t on) { shade_off = on == 0; }

/* Whether no light is darkening any of the picture. */
static int32_t every_pixel_lit(void) { return shade_steps == 0 || shade_off; }

/* The colour a light that shows nothing outside it shows there (Framebuffer#outside_light): the
 * backdrop, through the fade or tint in force, as the console's display keeps that colour in the
 * table a walked fade walks. */
static uint16_t shown_backdrop(void) {
  const shown_filter *fade = rg_hook_fade_filter();
  return fade ? fade->table[(uint16_t)backdrop] : (uint16_t)backdrop;
}

/* The colour every entry of the table holds for a light that shows nothing outside it, or -1
 * while the table is not such a table. */
static int32_t dim_table_backdrop = -1;

/* rg_hook_visit_state (Computer::StateFields "light"): the darkness, whether the light shuts out,
 * whether it is switched off, then each row's lit span. The picture a state is read in front of is
 * shown before the light is worked out again, so the state holds it. A state with no light fields
 * keeps the light as it stands. */
static void rg_light_visit_state(void) {
  if (!rg_state_holds("light")) return;
  int64_t numbers[] = {shade_steps, shade_shuts_out, shade_off};
  rg_state_numbers("light", numbers, 3);
  int64_t spans[RG_SCREEN_HEIGHT * 2];
  for (int32_t i = 0; i < RG_SCREEN_HEIGHT * 2; i++) spans[i] = shade_spans[i / 2][i % 2];
  rg_state_numbers("light.spans", spans, RG_SCREEN_HEIGHT * 2);
  if (!rg_state_reading()) return;
  shade_steps = (int32_t)numbers[0], shade_shuts_out = numbers[1] != 0, shade_off = numbers[2] != 0;
  for (int32_t i = 0; i < RG_SCREEN_HEIGHT * 2; i++) shade_spans[i / 2][i % 2] = (int32_t)spans[i];
  fill_dim_rows();
  dim_table_steps = dim_table_backdrop = -1;
}

/* rg_hook_dim_filter (Framebuffer#shade_outside, #lit?): nothing while no light darkens any of the
 * picture, else the filter above, its table made again when the steps are not the ones it was
 * made for. For a light that shows nothing outside it, every colour reads as the colour of nothing
 * drawn, and the table is made again when that colour changes. */
static const shown_filter *rg_light_dim_filter(void) {
  if (every_pixel_lit()) return NULL;
  if (shade_shuts_out) {
    int32_t shows = shown_backdrop();
    if (dim_table_backdrop != shows) {
      for (uint32_t color = 0; color < 65536; color++) dim_table[color] = (uint16_t)shows;
      dim_table_backdrop = shows;
    }
  } else if (dim_table_steps != shade_steps) {
    for (uint32_t color = 0; color < 65536; color++) dim_table[color] = darkened_by_display((uint16_t)color, shade_steps);
    dim_table_steps = shade_steps;
  }
  dim_filter.table = dim_table;
  dim_filter.everywhere = 0;
  dim_filter.rows = dim_rows;
  dim_filter.remix = 0;
  return &dim_filter;
}
