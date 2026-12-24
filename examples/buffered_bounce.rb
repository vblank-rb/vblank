#!/usr/bin/env ruby
# frozen_string_literal: true

# Buffered bounce — three balls on a screen repainted whole every frame, with no tearing.
#
# Three balls bounce around, and the whole screen is cleared and painted again every frame: the
# "redraw everything" way to write a game. A screen that shows while it is painted can tear or
# flicker, so that the player sees a frame only partly painted. `tear_free: true` asks for a
# screen that shows finished frames only.
#
# What that takes is different on each console, and the drawing code is the same on all of them:
#
# * Game Boy Advance and PlayStation: the build keeps two pictures, and shows one while the game
#   paints the other. Remove `tear_free: true` and the game paints into the picture that shows.
#   Three small balls are painted soon enough that you may see nothing wrong. On the Advance, a
#   game that paints more shows pieces that are missing or that flicker.
# * Super Nintendo, Sega Genesis and DOS: the game paints a picture in memory, and the build
#   sends it to the screen between frames. The flag changes nothing there. On the Sega Genesis
#   the very first picture arrives from the top down, before the balls move.
#
# Everything here is plain rectangles and named colors: no palette, no pages, no hardware to
# think about.
#
# Run it to build the game for each of those consoles:
#   ruby examples/buffered_bounce.rb

require_relative "../lib/vblank"

module BufferedBounce
  BALL = 8
  SPEED = 2

  GAME = VBlank.game("BOUNCE", consoles: %i[gba snes genesis ps1 dos]) do
    screen :bitmap, tear_free: true # finished frames only; the header says what each console does

    # Each ball is a position (x, y) and a velocity (dx, dy).
    balls = [
      { x: 20,  y: 20,  dx: SPEED,  dy: SPEED,  color: :yellow },
      { x: 120, y: 40,  dx: SPEED,  dy: -SPEED, color: :cyan },
      { x: 200, y: 100, dx: -SPEED, dy: SPEED,  color: :magenta },
    ]

    game_loop do
      clear_screen :blue                                   # wipe the whole screen...
      balls.each do |b|                                    # ...then repaint every ball
        draw_rect_at b[:x], b[:y], BALL, BALL, b[:color]
      end

      balls.each do |b|
        b[:x] += b[:dx]
        b[:y] += b[:dy]
        # Bounce: at a wall, point the velocity back toward the middle.
        b[:dx] = SPEED if b[:x] <= 0
        b[:dx] = -SPEED if b[:x] >= screen_width - BALL
        b[:dy] = SPEED if b[:y] <= 0
        b[:dy] = -SPEED if b[:y] >= screen_height - BALL
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

BufferedBounce::GAME.write_if_main
