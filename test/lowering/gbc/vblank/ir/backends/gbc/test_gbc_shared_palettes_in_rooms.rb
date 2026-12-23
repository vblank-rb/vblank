# frozen_string_literal: true

require "test_helper"

# Two scenes whose lists of colours are more than a Color holds at once, so each scene brings its
# own in, each with a field and a bar sharing its colours. Every pass of the checked run is held to
# the interpreter.
class TestGBCSharedPalettesInRooms < Minitest::Test
  LISTS = [%i[red blue yellow], %i[green blue yellow], %i[blue yellow cyan], %i[yellow cyan magenta],
           %i[cyan magenta white], %i[magenta white red], %i[white red yellow], %i[blue red green]].freeze

  def test_each_scenes_bar_shows_its_fields_step_as_the_scene_arrives
    lists = LISTS
    program = VBlank.game("Rooms", consoles: %i[gbc]) do
      screen :tiled
      colors :step0, %i[transparent white red green]
      colors :step1, %i[transparent white white red]
      lists.each_with_index do |(a, b, c), at|
        image :"still#{at}", width: 8, height: 8, colors: [:transparent, a, b, c],
                             data: ([a] * 24) + ([b] * 24) + ([c] * 16)
      end
      colors :upper, %i[transparent red green blue]
      colors :lower, %i[transparent green blue red]
      image :upper_art, width: 8, height: 8, colors: :upper, data: ([:red] * 24) + ([:green] * 24) + ([:blue] * 16)
      image :lower_art, width: 8, height: 8, colors: :lower, data: ([:green] * 24) + ([:blue] * 24) + ([:red] * 16)
      tiles :upper_tiles, "#" => :upper_art, "0" => :still0, "1" => :still1, "2" => :still2, "3" => :still3
      tiles :lower_tiles, "#" => :lower_art, "4" => :still4, "5" => :still5, "6" => :still6, "7" => :still7
      state = var :state, 0
      tick = var :tick, 0
      scene(:upper_scene) do
        field = background :field, tiles: :upper_tiles, map: Array.new(32) { ("#0123" * 7)[0, 32] }
        status_bar :score, tiles: :upper_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16,
                           shares_colors_with: field
        field.draw_with({ upper: %i[step0 step1] }, showing: (tick / 2) % 3)
      end
      scene(:lower_scene) do
        field = background :field, tiles: :lower_tiles, map: Array.new(32) { ("#4567" * 7)[0, 32] }
        status_bar :score, tiles: :lower_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16,
                           shares_colors_with: field
        field.draw_with({ lower: %i[step0 step1] }, showing: (tick / 3) % 3)
      end
      game_loop do
        tick += 1
        state = 1 if tick == 7
        state = 0 if tick == 14
        call({ 0 => :upper_scene, 1 => :lower_scene }, number: :state)
      end
    end.program(console: :gbc)

    game_player.run(program, frames: 24)
  end
end
