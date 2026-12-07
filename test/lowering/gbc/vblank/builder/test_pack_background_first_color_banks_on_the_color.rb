# frozen_string_literal: true

require "pack_first_color_solid_tests"

# How many of the Color's eight background palettes a background told `first_color_solid: true`
# takes. An empty cell shows its palette's first colour, so a palette that starts with the backdrop
# is kept first for the cells the map leaves empty. A bank whose first colour is not the backdrop
# cannot be that palette, so seven banks of such colours need an eighth palette of the backdrop
# alone, and eight need a ninth, which the Color does not have: the build refuses that in words. A
# bank that starts with the backdrop is the first palette itself, and eight banks fit.
class TestPackBackgroundFirstColorBanksOnTheColor < Minitest::Test
  include PackFirstColorSolidGames

  EIGHT_SOLID_SCREEN = SOLID_SCREEN.with(cells: EIGHT_BANKS_SCREEN.cells, video: EIGHT_BANKS_SCREEN.video, across: 8)
  # Bank 0 starts with black, the backdrop.
  EIGHT_WITH_BACKDROP_FIRST = EIGHT_SOLID_SCREEN.with(palette: [0, *EIGHT_SOLID_SCREEN.palette.drop(1)])
  VBlank::Testing::InRactors.share_constants(self)

  def test_seven_banks_that_do_not_start_with_the_backdrop_fit_beside_a_palette_of_the_backdrop
    Dir.mktmpdir do |folder|
      game_player.run(solid_game(color_original(folder, SOLID_SCREEN), SOLID_SCREEN, walked: true), frames: FADE_STEPS + 2)
    end
  end

  def test_eight_banks_that_do_not_start_with_the_backdrop_are_refused_naming_the_eight_lists
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_SOLID_SCREEN), EIGHT_SOLID_SCREEN)
      error = assert_raises(VBlank::IR::Backends::GBC::LoweringError) { game_player.run(program, frames: 3) }

      assert_includes error.message, "8 lists of colours"
    end
  end

  # A bank that starts with the backdrop is the first palette, whose first colour the empty cells show,
  # so a fade that moves that colour needs a palette of the backdrop beside it: a ninth.
  def test_a_fade_that_moves_the_first_palettes_backdrop_is_refused
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_WITH_BACKDROP_FIRST), EIGHT_WITH_BACKDROP_FIRST, walked: true, black_moves: true)
      error = assert_raises(VBlank::IR::Backends::GBC::LoweringError) { game_player.run(program, frames: FADE_STEPS + 2) }

      assert_includes error.message, "8 lists of colours"
    end
  end

  def test_eight_banks_one_of_which_starts_with_the_backdrop_fit
    Dir.mktmpdir do |folder|
      program = solid_game(color_original(folder, EIGHT_WITH_BACKDROP_FIRST), EIGHT_WITH_BACKDROP_FIRST, walked: true)

      game_player.run(program, frames: FADE_STEPS + 2)
    end
  end
end
