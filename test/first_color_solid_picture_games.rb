# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# A field and a status bar of pictures given `places:` and a list of four colours whose place 0 is
# a colour, each picture told `first_color_solid: true` or not, the bar sharing the field's colours.
# The field's list is walked through two other lists, one step a pass.
module FirstColorSolidPictureGames
  include CompiledGame

  OWN = %i[yellow red green blue].freeze
  STEPS = [%i[cyan white red green], %i[magenta green white red]].freeze
  # A column of each place, two pixels wide, so each pixel says its place.
  PLACES = (0...64).map { |at| (at % 8) / 2 }.freeze
  BAR_TOP = 128
  VBlank::Testing::InRactors.share_constants(self)

  # +others+ more lists, each drawn by a tile of the field, so the screen needs that many palettes
  # beside the field's and the bar's.
  private def solid_picture_game(field_solid:, bar_solid:, others: [], sprite_behind: false, walked: true)
    compiled_game("Solid pictures") do
      screen :tiled
      colors :sea, OWN
      STEPS.each_with_index { |step, at| colors :"step#{at}", step }
      image :water, width: 8, height: 8, places: PLACES, colors: :sea, **(field_solid ? { first_color_solid: true } : {})
      image :strip, width: 8, height: 8, places: PLACES, colors: :sea, **(bar_solid ? { first_color_solid: true } : {})
      drawn = { "#" => :water }
      others.each_with_index do |(a, b, c), at|
        image :"still#{at}", width: 8, height: 8, colors: [:transparent, a, b, c], data: ([a] * 24) + ([b] * 24) + ([c] * 16)
        drawn[at.to_s] = :"still#{at}"
      end
      tiles :ground, drawn
      tiles :bars, "#" => :strip
      row = "##{(0...others.length).to_a.join}".ljust(32, "#")
      step = var :step, 0
      if sprite_behind
        image :mark, width: 8, height: 8, data: Array.new(64, :green)
        layers :behind, :front
        layer(:behind) { sprite :marker, at: [0, 0], image: :mark }
      end
      field = nil
      declare = -> { field = background :field, tiles: :ground, map: Array.new(32) { row } }
      if sprite_behind
        layer(:front) { declare.call }
      else
        declare.call
      end
      unless sprite_behind # the Color puts a sprite behind a background behind the status bar too
        status_bar :score, tiles: :bars, map: ["#" * 32, "#" * 32], top: BAR_TOP, shares_colors_with: field
      end
      game_loop do
        field.draw_with({ sea: %i[step0 step1] }, showing: step) if walked
        wait_vblank
        step = (step + 1) % 3
      end
    end
  end

  # The colours of the first tile of the field and of the bar, each pixel by pixel, after +frames+.
  private def tiles_shown(program, frames)
    screen = game_player.run(program, frames: frames).screen
    [0, BAR_TOP].map { |top| (0...8).map { |x| screen.pixel(x, top + 1) } }
  end

  private def place_row(colors) = (0...8).map { |x| VBlank::Graphics::Color.resolve(colors.fetch(x / 2)) }
end
