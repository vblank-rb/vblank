#!/usr/bin/env ruby
# frozen_string_literal: true

# Corridor — a first-person crawl with a status bar, and the example that runs CLOSE TO THE
# LINE on purpose.
#
# Every other example is comfortable on the Game Boy Advance. This one is near the edge there.
# It casts twice as many rays as examples/raycaster.rb, draws them into a letterboxed view with
# a status bar underneath, and spends most of a frame doing it. Build it and run `rom.profile`
# — how little of each frame is left over is the point of the example.
#
# What a frame is spent on, on the Advance, is not what people guess. Nearly all of it is the
# ray casting: sixty rays, each marching until it meets a wall, each one a handful of table
# reads and a divide. The DRAWING is cheap by comparison — the sky and the floor are one
# transfer each, and a wall column is one fill however tall it is. If you want the frame back,
# cast fewer rays; everything else is rounding. Cast twice as many and it stops fitting.
#
# `inside` IS WHY THE STATUS BAR IS FREE. The view is drawn inside a window above it, so the
# rows under the view are never touched by the sky, the floor or a wall column — those pixels
# are not drawn and then covered, they are not drawn. Without it a near wall paints the full
# height of the screen and the bar goes on top, and you pay for every pixel underneath.
#
# Each console casts what it can (.layout):
#
# - Game Boy Advance: sixty rays, sixty pictures a second.
# - PlayStation and DOS: sixty-four rays on their wider screens, at the screen's own rate.
# - Super Nintendo: a half-size picture shown twice as big, thirty-two rays, a few pictures a
#   second. Its painted screen costs the processor far more for each pixel, and the walk and
#   the turn go further each picture to make up some of it.
# - Sega Genesis: left out for now. VBlank's painting there is slow today: it fills a rectangle
#   a byte at a time, so this view takes most of a second for each picture.
# - Game Boy Color: left out. It has no painted screen.
#
# Walk with UP / DOWN, turn with LEFT / RIGHT. Gold is scattered through the maze; step on a
# cell to take it, and the bar counts what you have. Build it:
#   ruby examples/corridor.rb

require_relative "../lib/vblank"

module Corridor
  MAP_W = 8 # an 8x8 maze: a solid border ring with a few inner walls
  MAP = [
    1, 1, 1, 1, 1, 1, 1, 1,
    1, 0, 0, 0, 0, 0, 0, 1,
    1, 0, 1, 1, 0, 0, 0, 1,
    1, 0, 0, 0, 0, 1, 0, 1,
    1, 0, 0, 1, 0, 1, 0, 1,
    1, 0, 0, 1, 0, 0, 0, 1,
    1, 0, 0, 0, 0, 0, 0, 1,
    1, 1, 1, 1, 1, 1, 1, 1
  ]

  # The cells holding gold, as map indices. Walk onto one to take it.
  GOLD = [17, 22, 41, 46, 51, 54].freeze

  STEPS_PER_CELL = 10         # a ray advances a tenth of a cell at a time...
  STEP = 1.0 / STEPS_PER_CELL
  STEPS = 50                  # ...50 times, so it sees five cells before it gives up

  # The view is the top of the screen; the status bar has the rest. These are the Advance's;
  # .layout works out every screen's.
  NUM_COLS = 60 # sixty strips across the view
  COL_W = 4     # four pixels each: 240 wide
  BAR_H = 32
  VIEW_H = 160 - BAR_H
  WALK = 0.09                 # how far a step of walking moves, in cells
  TURN_STEP = 4               # how far a step of turning turns

  # The direction tables. A full turn is 512 angle units. Cosine is the same curve read
  # a quarter turn (128) later.
  TURN = 512
  QUARTER = TURN / 4
  SIN = (0...TURN).map { |a| Math.sin(a * 2 * Math::PI / TURN) }

  # Keeps a wall you are nose-to-nose with from being infinitely tall.
  SOFTEN = 0.5

  # Where the view and the bar go on a screen of +width+ by +height+. A strip's +angle+ is how far
  # its ray turns from the strip before it, so the fan stays about as wide on every screen, and
  # +half_fan+ is how far the first ray turns from straight ahead, half the whole fan.
  Layout = Data.define(:cols, :col_w, :angle, :half_fan, :view_h, :bar_h, :horizon, :wall_scale, :tallest, :shortest)

  # The layout for a screen. The Advance's is sixty strips of four pixels, a view 128 rows high
  # and a bar of 32. A wider screen has more strips; the Super Nintendo's half-size picture has
  # thirty-two, each turned twice as far, and a bar half as high. +cols+ and +col_w+, when given,
  # are used as they are, for a test that casts more rays.
  def self.layout(width, height, cols: nil, col_w: nil)
    small = width < 240
    cols ||= if small
               width / 4
             else
               width > 240 ? 64 : NUM_COLS
             end
    col_w ||= width / cols
    angle = small ? 4 : 2
    bar_h = small ? BAR_H / 2 : BAR_H
    view_h = height - bar_h
    # A wall's height grows with the screen's width, as the fan's spread over it does, so walls
    # keep their shape; the band keeps one inside the view up close and from vanishing far away.
    Layout.new(cols: cols, col_w: col_w, angle: angle, half_fan: (cols - 1) * angle / 2, view_h: view_h,
               bar_h: bar_h, horizon: view_h / 2, wall_scale: width * 3 / 10, tallest: view_h - 8,
               shortest: small ? 3 : 6)
  end

  SKY = VBlank::Graphics::Color.rgb(4, 6, 11)
  FLOOR = VBlank::Graphics::Color.rgb(10, 7, 4)
  NEAR = VBlank::Graphics::Color.rgb(29, 26, 20)
  MID = VBlank::Graphics::Color.rgb(19, 17, 13)
  FAR = VBlank::Graphics::Color.rgb(10, 9, 8)
  BAR = VBlank::Graphics::Color.rgb(2, 2, 4)
  GOLD_C = VBlank::Graphics::Color.rgb(31, 27, 6)
  WALL_SHADES = [NEAR, MID, FAR].freeze

  # The game, with the ray count left as a parameter. It is a parameter because it is the one
  # knob that decides whether this fits in a frame on the Advance, and the example is about that:
  # at the sixty rays it ships with the console spends most of a frame, and at a hundred and
  # twenty it does not fit at all. A test plays both sides on the console to show it.
  def self.game(name: "CORRIDOR", cols: nil, col_w: nil)
    VBlank.game(name, consoles: %i[gba snes ps1 dos]) do
      # Double-buffered: the whole view is repainted each pass. The Super Nintendo draws a picture
      # half as wide and high and shows each pixel as a square of four, a quarter of the work.
      screen :bitmap, tear_free: true, pixel_size: (built_for?(:snes) ? 2 : 1)
      laid = Corridor.layout(screen_width, screen_height, cols: cols, col_w: col_w)
      cols, col_w, angle, half_fan = laid.cols, laid.col_w, laid.angle, laid.half_fan
      view_h, bar_h, horizon = laid.view_h, laid.bar_h, laid.horizon
      wall_scale, tallest, shortest = laid.wall_scale, laid.tallest, laid.shortest
      text_y = view_h + (bar_h == BAR_H ? 9 : 4)
      # The Super Nintendo shows few pictures a second, so each one walks and turns further.
      pace = built_for?(:snes) ? 3 : 1
      walk = WALK * pace
      turn = TURN_STEP * pace
      enable_sound
      sound_driver
      define_sound :chime, frequency: 1400, duty: :half, decay: :fast

      sin = table :sin, SIN
      world = table :world, MAP, width: :byte
      gold_at = table :gold_at, GOLD, width: :byte
      taken = Array.new(GOLD.length, false) # one flag per piece of gold, true once it is taken

      view = 0    # the way the player faces (0..511, wraps freely)
      px = 3.5      # standing in the middle of cell (3, 3)
      py = 3.5
      score = 0

      # The ray's step in x and y. Both start as a fraction here, in setup, so each is kept as the
      # same size of fraction as before. Set first in the loop, a step worked out from the table
      # would keep the table's finer size, and a wall edge would land a pixel off.
      dx = 0.0
      dy = 0.0

      game_loop do
        # The status bar first, so the view is painted over a clean strip either way.
        fill_rect 0, view_h, screen_width, bar_h, BAR

        inside 0, 0, screen_width, view_h do
          # The room: sky down to the eye line, boards below it. Two block fills, so the
          # backdrop costs the same however much of it a wall ends up covering.
          fill_rect 0, 0, screen_width, horizon, SKY
          fill_rect 0, horizon, screen_width, view_h - horizon, FLOOR

          repeat(cols) do |col|
            # Fan the rays across the view: this column looks a little left or right of center.
            # The strips are an even number, so straight ahead falls between the two middle ones,
            # half a step from each, and no ray points exactly along it.
            ang = view
            ang += col * angle
            ang -= half_fan

            # Step vector for this ray. cos(ang) = sin[ang + QUARTER]; a tenth of a cell per step.
            dx = sin[ang + QUARTER] * STEP
            dy = sin[ang] * STEP

            rx = px
            ry = py
            dist = STEPS * STEP # if nothing is hit in range, treat it as far away

            # March until the ray meets a wall, and stop there. This loop is the frame.
            repeat(STEPS) do |step|
              rx += dx
              ry += dy
              if world[(ry.to_i * MAP_W) + rx.to_i] == 1
                dist = step * STEP
                break
              end
            end

            # Correct for the fan, so a flat wall reads flat instead of bowing outward.
            seen = dist * sin[(col * angle) + (QUARTER - half_fan)]

            # The perspective divide: a wall twice as far covers half as much of the view.
            col_h = (wall_scale / (seen + SOFTEN)).to_i
            col_h = col_h.clamp(shortest, tallest)
            top = horizon
            top -= col_h / 2

            # Shade by distance, which is what reads as depth. Exactly one band runs.
            if dist < 1.5
              draw_rect_at((col * col_w), top, col_w, col_h, NEAR)
            else
              if dist < 3.0
                draw_rect_at((col * col_w), top, col_w, col_h, MID)
              else
                draw_rect_at((col * col_w), top, col_w, col_h, FAR)
              end
            end
          end
        end

        # Turning and walking, the same as any first-person game: the step is WALK cells in the
        # direction the player faces, and it is only taken if the cell it lands in is empty.
        view -= turn if held(:left)
        view += turn if held(:right)

        step_x = sin[view + QUARTER] * walk
        step_y = sin[view] * walk
        step_x = -step_x if held(:down)
        step_y = -step_y if held(:down)

        if held(:up) || held(:down)
          nx = px
          nx += step_x
          ny = py
          ny += step_y
          if world[(ny.to_i * MAP_W) + nx.to_i] == 0
            px = nx
            py = ny
          end
        end

        # Gold: if the cell underfoot holds a piece nobody has taken, take it.
        cell = (py.to_i * MAP_W) + px.to_i
        repeat(GOLD.length) do |g|
          if gold_at[g] == cell && !taken[g]
            taken[g] = true
            score += 1
            beep :chime
          end
        end

        # The bar: how much gold, out of how much there is.
        draw_text "GOLD", 8, text_y, :white
        draw_number :score, 46, text_y + 1, GOLD_C, digits: 2, font: :tiny
        draw_text "OF", 66, text_y, :gray
        draw_number GOLD.length, 82, text_y + 1, :white, digits: 2, font: :tiny
      end
    end
  end

  # The default corridor, made afresh each time it is asked for rather than kept in a constant.
  # The tests play games on several cores at once, so a constant they read must freeze all the
  # way down. `game` above takes how many columns and how wide, and its block reaches for those,
  # which a block that freezes cannot do.
  def self.default = game

  def self.program = default.program
  def self.build_rom(**kwargs) = default.build_rom(**kwargs)
end

Corridor.default.write_if_main
