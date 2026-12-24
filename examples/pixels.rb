#!/usr/bin/env ruby
# frozen_string_literal: true

# Pixels — colored pixels and rectangles on a painted screen.
#
# It draws a flag in the middle, three dots under it, and a marker in each corner.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. Everything is placed from the screen's own size
# (`screen_width`, `screen_height`), so on each of those screens the flag stays in the middle
# and the markers stay in the corners.
#
# Run it to build the game for each of those consoles:
#   ruby examples/pixels.rb
#
# The files are named for the game's title: examples/build/rubygba.gba, rubygba.sfc, rubygba.gen,
# rubygba-ps1.exe, rubygba-dos.exe and rubygba.gbc.

require_relative "../lib/vblank"

# The game lives in a module, as every example's does, so its block belongs to the module
# rather than to Ruby's own main object, which two cores may never share.
module Pixels
  GAME = VBlank.game("RUBYGBA", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :bitmap

    # Draw an Italian flag in the center of the screen
    stripe_w = 33
    flag_h = 60
    flag_x = (screen_width - (stripe_w * 3)) / 2
    flag_y = (screen_height - flag_h) / 2

    # A paint program shows a colour as three numbers from 0 to 255, and `rgb8` takes those, so a
    # colour picked there can be typed in as it reads. (`rgb` is the same thing counted 0 to 31,
    # which is how finely the console tells colours apart.)
    fill_rect flag_x,                flag_y, stripe_w, flag_h, rgb8(0, 255, 0) # green
    fill_rect flag_x + stripe_w,     flag_y, stripe_w, flag_h, :white          # white
    fill_rect flag_x + stripe_w * 2, flag_y, stripe_w, flag_h, :red            # red

    # RGB dots below the flag, in its middle: they are 23 pixels across and the flag is 99
    dot_x = flag_x + 38
    dot_y = flag_y + flag_h + 10
    pixel dot_x,      dot_y, :red
    pixel dot_x + 1,  dot_y, :red
    pixel dot_x + 2,  dot_y, :red

    pixel dot_x + 10, dot_y, :green
    pixel dot_x + 11, dot_y, :green
    pixel dot_x + 12, dot_y, :green

    pixel dot_x + 20, dot_y, :blue
    pixel dot_x + 21, dot_y, :blue
    pixel dot_x + 22, dot_y, :blue

    # Corner markers
    right = screen_width - 4
    bottom = screen_height - 4
    fill_rect 0, 0, 4, 4, :yellow                   # top-left
    fill_rect right, 0, 4, 4, :cyan                 # top-right
    fill_rect 0, bottom, 4, 4, :magenta             # bottom-left
    fill_rect right, bottom, 4, 4, color("#FF8800") # bottom-right (orange via hex)

    halt
  end
end

Pixels::GAME.write_if_main
