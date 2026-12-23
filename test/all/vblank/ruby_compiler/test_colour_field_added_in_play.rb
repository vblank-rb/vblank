# frozen_string_literal: true

require "test_helper"

# A thing with a colour, in an Array the game adds to as it plays, is drawn in its colour:
# `draw_rect_at d.x, 10, 4, 4, d.color`. The colour of a thing the game added is one the game
# works out, so the build draws it in whichever colour it holds when the line runs.
VBlank.require_game_file "colour_dot_parts"

class TestColourFieldAddedInPlay < Minitest::Test
  # A Struct the game's block names sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  private def play(frames:, &game)
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(block)
    errors = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks).errors
    assert_empty errors.map(&:message)
    game_player.run(evaluated.program, frames: frames)
  end

  private def colour_at(played, x) = played.screen.pixel(x + 1, 11)

  private def rgb(name) = VBlank::Graphics::Color.resolve(name)

  def test_a_thing_added_in_play_is_drawn_in_its_colour
    played = play(frames: 6) do
      dots = [ColourDot.new(8, :red), ColourDot.new(40, :green)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(72, :cyan) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal rgb(:red), colour_at(played, 8)
    assert_equal rgb(:green), colour_at(played, 40)
    assert_equal rgb(:cyan), colour_at(played, 72)
  end

  def test_a_colour_kept_in_a_local_is_drawn
    played = play(frames: 6) do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :green) if passes == 2
        dots.each do |d|
          colour = d.color
          draw_rect_at d.x, 10, 4, 4, colour
        end
      end
    end

    assert_equal rgb(:red), colour_at(played, 8)
    assert_equal rgb(:green), colour_at(played, 40)
  end

  # A Symbol the field holds that is no colour stops the game, as Ruby raises for it.
  def test_a_thing_holding_a_name_that_is_no_colour_stops_the_game
    error = assert_raises(VBlank::IR::ProgramError) do
      play(frames: 6) do
        dots = [ColourDot.new(8, :red)]
        passes = 0
        game_loop do
          passes += 1
          dots << ColourDot.new(40, :sideways) if passes == 2
          dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
        end
      end
    end

    assert_match(/is no colour/, error.message)
  end
end
