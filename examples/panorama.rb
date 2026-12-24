#!/usr/bin/env ruby
# frozen_string_literal: true

# Panorama — a picture wider than the screen, shown whole where it fits and panned across where it does not.
#
# `ruby examples/panorama.rb` builds a cartridge for each console the game names, and `vblank build
# examples/panorama.rb --format=web` (or native, or ruby) builds the same file for a computer.
#
# The picture is 320×200: a sky with a sun, the ground, and a post at each edge, red on the left
# and blue on the right, so you can tell when you see all of it.
#
# The game asks for a screen that size with `screen :bitmap, size: [320, 200]`. A computer's build
# (the desktop program, the web page, the Ruby file) gives it, and the window opens that size. A
# console cannot change its screen, so it keeps its own and nothing is refused. `screen_width` and
# `screen_height` say which the build gave, as plain Ruby numbers while the game is built, so the
# game asks "does the picture fit?" once, and each build holds only the half of the answer it uses.
# The Advance's screen (240 wide) and a Super Nintendo's (256) are narrower than the picture, so
# those two pan. A Genesis, a PlayStation and DOS have screens 320 wide, so they show it whole.
#
# Press Start for the second scene, a box to walk with the D-pad (B goes back). It is laid out for
# 240×160 and says so on its own screen line: a computer shows it at that size in the middle of the
# same window, black round it, so the title can be 320×200 and the walk 240×160 in one game file.
# A console shows both on its own screen.
#
# There are two ways to draw the two scenes, each in a file of its own, and one line below picks:
#
# - examples/panorama/painted.rb paints the pixels on a bitmap screen.
# - examples/panorama/tiled.rb is for a Super Nintendo and a Genesis. They draw their screens from
#   8×8 tiles, and painting the whole picture again on each pass is far too slow there. So the
#   picture is cut into tiles while the game is built, laid out as a background, and panned by
#   scrolling the background, which costs the game nothing.

require_relative "../lib/vblank"
require_relative "panorama/painted"
require_relative "panorama/tiled"

module Panorama
  WIDTH = 320
  HEIGHT = 200
  POST = 8         # how wide each edge's post is
  HORIZON = 130    # the first row of ground
  SUN_X = 160      # the middle of the sun
  SUN_Y = 60
  SUN_RADIUS = 20

  # The colour of the picture at (+x+, +y+).
  def self.color_at(x, y)
    return :red if x < POST
    return :blue if x >= WIDTH - POST
    return :yellow if ((x - SUN_X)**2) + ((y - SUN_Y)**2) < SUN_RADIUS**2

    y < HORIZON ? :cyan : :green
  end

  WALK = [240, 160].freeze # the walk's own screen, the Advance's size
  BOX = 8           # how big the walker is

  # How far the title's screen is from the picture's left edge, and which way it is going, where
  # the screen is too narrow for the picture.
  class Pan
    attr_reader :at

    def initialize
      @at = 0
      @step = 1
    end

    # A pixel further on, turning round at the picture's left edge and at +farthest+.
    def move(farthest)
      @at += @step
      if @at <= 0
        @step = @step.abs
      elsif @at >= farthest
        @step = -@step.abs
      end
    end
  end

  GAME = VBlank.game("PANORAMA", consoles: %i[gba snes genesis ps1 dos]) do
    # The one place that picks how the two scenes draw. A computer's build paints whichever console
    # it is told it is, since only a painted screen can have the size the game asks for.
    way = !built_for_computer? && (built_for?(:snes) || built_for?(:genesis)) ? Tiled : Painted
    way.declare_screen(self)

    pan = Pan.new
    title = scene way::Title, pan
    walk = scene way::Walk
    mode = :title

    game_loop do
      case mode
      when :title
        title.update
        mode = :walk if pressed(:start)
      when :walk
        walk.update
        mode = :title if pressed(:b)
      end
    end
  end

  def self.program(**kwargs) = GAME.program(**kwargs)
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Panorama::GAME.write_if_main
