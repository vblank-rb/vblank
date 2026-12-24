#!/usr/bin/env ruby
# frozen_string_literal: true

# Floating digits — the numbers 0 through 9 drift around the screen and bounce off
# the walls, each in its own solid color.
#
# It is a study in moving a picture. A thing that moves has to be picked up and set down again
# each pass, or it leaves a trail. Here the game does that by hand: it clears the screen, then
# paints each digit at its new place with `blit`, the verb that puts a picture of yours anywhere.
# The pictures are the built-in font's digits, one image in each color. (`draw_text` and
# `draw_number` take a moving place too.) A game with many moving things makes each one a sprite
# instead, as examples/sprite_mover.rb and examples/sparks.rb do, and then has nothing to clear
# or paint again.
#
# It is manual about time as well. A `game_loop` normally waits for the screen by itself at the
# top of every pass. `frame_sync: :manual` takes that away, and `wait_vblank` is the wait written
# out: it holds the game until the console has finished showing a picture. Leave it out and the
# game runs flat out: on the Game Boy Advance the digits flicker, and on the other consoles
# nothing shows at all. The Super Nintendo, the Genesis and DOS send the picture to the screen
# at the wait, and the PlayStation turns its screen on only at the first one.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation and DOS:
#
# * The screen is cleared and painted right after the wait. On the Advance and the PlayStation
#   the ten small digits are painted before the next picture starts, so none of them flickers. A
#   game that paints more needs `tear_free: true` (examples/buffered_bounce.rb).
# * On the Super Nintendo, painting this way takes two to four frames a pass, so the digits
#   drift slower there.
# * DOS shows 70 pictures a second rather than 60, so they drift a little faster there.
#
# Run it to build the game for each of those consoles:
#   ruby examples/floating_digits.rb

require_relative "../lib/vblank"

module FloatingDigits
  W = VBlank::Graphics::Fonts.default.width  # 5px wide glyph
  H = VBlank::Graphics::Fonts.default.height # 7px tall glyph

  # One solid color per digit (5-bit R,G,B channels, 0..31), all clearly distinct.
  COLORS = [
    [31,  0,  0], [0, 31,  0], [8, 12, 31], [31, 31,  0], [0, 31, 31],
    [31,  0, 31], [31, 31, 31], [31, 18,  0], [18, 31,  0], [0, 18, 31],
  ]

  # The glyph for digit +d+ as ASCII art ('#' = a lit pixel, '.' = transparent),
  # read straight from the built-in bitmap font — so we don't hand-draw ten digits.
  def self.glyph_art(d)
    lit = {}
    VBlank::Graphics::Fonts.default.each_pixel(d.to_s) { |x, y| lit[[x, y]] = true }
    (0...H).map { |y| (0...W).map { |x| lit[[x, y]] ? "#" : "." }.join }.join("\n")
  end

  # The game as a block the builder runs (so a test can drive the exact program
  # that ships — the interpreter runs THIS, the console runs the ROM built from it).
  GAME = VBlank.game("FLOATNUM", consoles: %i[gba snes genesis ps1 dos], frame_sync: :manual) do
    screen :bitmap

    # A colored glyph image per digit. '.' is transparent, so only the digit's lit
    # pixels are drawn and the black field shows through the rest of the 5x7 box.
    10.times do |d|
      image(:"digit#{d}", "." => :transparent, "#" => rgb(*COLORS[d])) { FloatingDigits.glyph_art(d) }
    end

    # Each digit gets a position and a velocity, each drifting a little differently. They start in
    # two rows of five, laid out for a 240 by 160 screen and set in the middle of a bigger one.
    left = (screen_width - 240) / 2
    top = (screen_height - 160) / 2
    movers = 10.times.map do |d|
      {
        d: d,
        x:  left + 10 + (d % 5) * 44,
        y:  top + 22 + (d / 5) * 74,
        dx: [2, -2, 1, -1, 2][d % 5],
        dy: [1, 2, -1, -2, 1][(d + 2) % 5],
      }
    end

    max_x = screen_width - W # rightmost x that keeps the whole glyph on screen
    max_y = screen_height - H

    game_loop do
      wait_vblank # wait for the next picture: the line the game loop would have added

      # The simple, unclever way: wipe the screen and redraw every digit. It's a touch
      # wasteful (a real game would erase only where each digit was), but it keeps the
      # example plain, and it fits in a frame on every console but the Super Nintendo.
      clear_screen :black

      movers.each do |m|
        m[:x] += m[:dx]
        m[:y] += m[:dy]

        # Bounce off each wall: pin the digit to the edge and reverse its direction.
        if m[:x] < 0
          m[:x] = 0
          m[:dx] = -m[:dx]
        end
        if m[:x] > max_x
          m[:x] = max_x
          m[:dx] = -m[:dx]
        end
        if m[:y] < 0
          m[:y] = 0
          m[:dy] = -m[:dy]
        end
        if m[:y] > max_y
          m[:y] = max_y
          m[:dy] = -m[:dy]
        end

        blit :"digit#{m[:d]}", m[:x], m[:y]
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

FloatingDigits::GAME.write_if_main
