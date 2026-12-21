#!/usr/bin/env ruby
# frozen_string_literal: true

# Everywhere — one game file for five consoles.
#
# The consoles are the Game Boy Advance, the Game Boy Color, the Super Nintendo, the Sega Genesis
# and DOS. `ruby examples/everywhere.rb` builds a cartridge for each of the four consoles, and a
# program for DOS, from the one block below.
#
# A ball bounces round the edges of the screen with a click at every wall, under the game's name,
# while a little tune plays.
#
# The five screens are different sizes, from the Color's 160×144 to the Genesis's 320×224, and
# DOS's is 320×200. So the game never writes a number for one screen: every place comes from
# `screen_width` and `screen_height`, the size of the screen this build is for, read like any other
# Ruby number. That one habit is most of what fitting a game to several consoles takes, and there
# is ONE game loop.
#
# The rest is a choice the game makes while it is built, by asking `built_for?(:snes)` or
# `built_for?(:dos)`. It is a plain Ruby true or false, worked out once, before any of the game
# runs, so each console's cartridge holds only what that console was given:
#
#   - The Super Nintendo's title says SUPER BOUNCE, as its games liked to.
#   - The Super Nintendo's cartridge has no tune. A game whose music is long recordings might do
#     this, since a Super Nintendo keeps every sound it plays in 64 kilobytes of its own memory.
#     Here the tune is a few notes, and it is left out only to show how.
#   - DOS's program has a second ball going the other way, added only to show how. The game loop
#     moves however many balls the setting at the top made, so it is the same code on every console.
#
# The game as C, in a web page or as Ruby (`vblank run`) answers for the console it was built as,
# so all of them play the same game that console's cartridge does.

require_relative "../lib/vblank"

module Everywhere
  BALL = <<~ART
    ..####..
    .######.
    ########
    ########
    ########
    ########
    .######.
    ..####..
  ART
  BALL_SIZE = 8
  TITLE_ROW = 8 # how far down the title's letters are

  # How far each ball moves a pass, right and down. A negative number goes left or up.
  BALL_SPEEDS = [[2, 1], [-2, 2]].freeze

  # One ball: its picture and the numbers that say where it is and how fast it moves.
  Ball = Struct.new(:sprite, :x, :y, :dx, :dy)

  GAME = VBlank.game("EVERYWHERE", consoles: %i[gba gbc snes genesis dos]) do
    # A screen of tiles and sprites, with nothing behind the balls but a dark blue backdrop.
    screen :tiled, backdrop: rgb(0, 0, 8)
    enable_sound
    sound_driver interrupts_per_second: 8000 / 96r

    # --- What this console gets: choices made once, while the game is built ---
    super_nintendo = built_for?(:snes)
    title = super_nintendo ? "SUPER BOUNCE" : "BOUNCE"
    music = !super_nintendo
    # DOS is given a second ball, only to show `built_for?(:dos)`.
    ball_count = built_for?(:dos) ? 2 : 1

    define_sound :click, frequency: 660, duty: :quarter, decay: :fast
    if music
      song :tune do
        tempo 120
        note :C4, :eighth
        note :E4, :eighth
        note :G4, :quarter
        rest :quarter
      end
    end

    # --- Laid out from the screen this build is for ---
    right  = screen_width - BALL_SIZE  # the furthest right a ball's corner can go
    bottom = screen_height - BALL_SIZE # ...and the furthest down
    draw_text title, :center, TITLE_ROW, :yellow

    image(:ball, "#" => :white, "." => :transparent) { BALL }
    # A Ball for each ball the console is given. The Array is Ruby's, made while the game is built, so
    # the loop below is written out once for each ball.
    balls = Array.new(ball_count) do |i|
      dx, dy = BALL_SPEEDS[i]
      Ball.new(sprite(:ball, at: [screen_width / 2, screen_height / 2]),
               screen_width / 2, screen_height / 2, dx, dy)
    end

    # The loop is the same on every console: it moves however many balls the settings above made.
    game_loop do
      play_song :tune if music

      balls.each do |ball|
        ball.x += ball.dx
        ball.y += ball.dy
        # At a wall the ball turns round: at the low end its speed is made to point right or down,
        # at the high end left or up, and it clicks at each turn.
        if ball.x <= 0
          ball.dx = ball.dx.abs
          beep :click
        elsif ball.x >= right
          ball.dx = -ball.dx.abs
          beep :click
        end
        if ball.y <= 0
          ball.dy = ball.dy.abs
          beep :click
        elsif ball.y >= bottom
          ball.dy = -ball.dy.abs
          beep :click
        end
        ball.sprite.move_to ball.x, ball.y
      end
    end
  end

  def self.program(**kwargs) = GAME.program(**kwargs)
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Everywhere::GAME.write_if_main
