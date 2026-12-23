# frozen_string_literal: true

require "test_helper"
require "stringio"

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

  # A field can hold a name that is no colour, such as `:none` for a thing that is not drawn. So
  # the game is built. A draw under no test of the game's own warns of the name and the line that
  # gives it, and a draw under a test does not.
  private def build(&game)
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    VBlank::Cartridge::EvaluatedGame.new(block)
  end

  private def warnings_of(&game)
    evaluated = build(&game)
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.select { |each| each.check == VBlank::IR::Guardrails::Checks::NoColourInField::NAME }.map(&:message)
  end

  private def line_named_in(message) = File.readlines(__FILE__)[message[/\.rb:(\d+)/, 1].to_i - 1]

  def test_a_thing_made_with_a_name_that_is_no_colour_is_warned_of_naming_it
    messages = warnings_of do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :purple) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal 1, messages.size
    assert_includes messages.first, "`:purple`"
    assert_includes line_named_in(messages.first), "ColourDot.new(40, :purple)"
    assert_includes messages.first, ":red"
  end

  # A `next` leaves only its own loop, so one in a walk above the draw is no test of the draw.
  def test_a_next_in_an_earlier_loop_does_not_quiet_the_warning
    messages = warnings_of do
      dots = [ColourDot.new(8, :red)]
      rows = [1, 2, 3]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :purple) if passes == 2
        rows.each do |row|
          next if row == passes

          draw_rect_at row, 90, 4, 4, :white
        end
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal 1, messages.size
  end

  def test_a_field_given_a_name_that_is_no_colour_is_warned_of_naming_it
    messages = warnings_of do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(140, :red) if passes == 2
        dots.each { |d| d.color = :puce if d.x > 100 }
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_includes messages.join, "`:puce`"
    assert_includes line_named_in(messages.first), "d.color = :puce"
  end

  def test_a_draw_in_that_name_stops_the_game_listing_the_colours
    error = assert_raises(VBlank::IR::ProgramError) do
      game_player.run(build do
        dots = [ColourDot.new(8, :red)]
        passes = 0
        game_loop do
          passes += 1
          dots << ColourDot.new(40, :purple) if passes == 2
          dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
        end
      end.program, frames: 6)
    end

    assert_match(/is no colour.*:red/m, error.message)
  end

  # The thing that holds `:none` is left out by the game's own test, however it writes it.
  private def assert_quiet_and_drawn(&game)
    assert_empty warnings_of(&game)
    played = play(frames: 8, &game)
    assert_equal rgb(:red), colour_at(played, 8)
  end

  def test_a_draw_unless_the_name_is_there_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :none) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color unless d.color == :none }
      end
    end
  end

  def test_a_draw_after_next_on_the_name_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :none) if passes == 2
        dots.each do |d|
          next if d.color == :none

          draw_rect_at d.x, 10, 4, 4, d.color
        end
      end
    end
  end

  def test_a_draw_in_the_else_of_a_case_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :rainbow) if passes == 2
        dots.each do |d|
          case d.color
          when :rainbow then draw_rect_at d.x, 10, 4, 4, :white
          else draw_rect_at d.x, 10, 4, 4, d.color
          end
        end
      end
    end
  end

  def test_a_name_in_a_thing_the_game_does_not_draw_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourThing.new(8, :red, :red, true)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourThing.new(40, :dead, :red, false) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color if d.shown }
      end
    end
  end

  def test_a_name_copied_under_a_test_of_it_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourThing.new(8, :red, :none, true)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourThing.new(40, :blue, :green, true) if passes == 2
        dots.each { |d| d.color = d.next_color unless d.next_color == :none }
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end
  end

  def test_a_name_replaced_in_a_local_under_a_test_of_it_is_quiet
    assert_quiet_and_drawn do
      dots = [ColourThing.new(8, :red, :none, true)]
      passes = 0
      game_loop do
        passes += 1
        dots << ColourThing.new(40, :blue, :none, true) if passes == 2
        dots.each do |d|
          colour = d.next_color
          colour = d.color if colour == :none
          draw_rect_at d.x, 10, 4, 4, colour
        end
      end
    end
  end

  def test_a_thing_added_in_a_func_is_drawn
    played = play(frames: 6) do
      dots = [ColourDot.new(8, :red)]
      passes = 0
      func(:add) { dots << ColourDot.new(40, :cyan) }
      game_loop do
        passes += 1
        call :add if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal rgb(:cyan), colour_at(played, 40)
  end

  def test_things_added_by_a_method_of_the_games_are_drawn
    played = play(frames: 6) do
      dots = [ColourDot.new(8, :red)]
      adder = ColourAdder.new(self)
      passes = 0
      game_loop do
        passes += 1
        adder.add(dots) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal rgb(:cyan), colour_at(played, 40)
  end

  def test_a_colour_a_func_gives_a_thing_is_drawn
    played = play(frames: 8) do
      dots = [ColourDot.new(8, :red)]
      func(:turn) { dots.each { |d| d.color = :magenta if d.x == 40 } }
      passes = 0
      game_loop do
        passes += 1
        dots << ColourDot.new(40, :red) if passes == 2
        call :turn if passes == 4
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal rgb(:magenta), colour_at(played, 40)
  end

  def test_a_colour_a_func_sets_in_a_local_is_drawn
    played = play(frames: 6) do
      dots = [ColourDot.new(8, :red)]
      pick = :red
      func(:choose) { pick = :yellow }
      passes = 0
      game_loop do
        passes += 1
        call :choose if passes == 1
        dots << ColourDot.new(40, pick) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end

    assert_equal rgb(:yellow), colour_at(played, 40)
  end

  # A name the game picks as it plays is not known while it is built, so the game stops at it.
  def test_a_name_picked_in_play_that_is_no_colour_stops_the_game_listing_the_colours
    error = assert_raises(VBlank::IR::ProgramError) do
      play(frames: 6) do
        dots = [ColourDot.new(8, :red)]
        pick = :green
        passes = 0
        game_loop do
          passes += 1
          pick = :sideways if passes == 2
          dots << ColourDot.new(40, pick) if passes == 3
          dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
        end
      end
    end

    assert_match(/is no colour.*:red.*:green/m, error.message)
  end

  # The square is drawn only in the colours its field is ever given, not in every colour the game
  # names elsewhere: the Color holds few colours in one place.
  def test_the_color_draws_a_field_only_in_the_colours_it_is_given
    VBlank.build("FIELDS", console: :gbc, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      passes = 0
      sky = :blue
      dots = [ColourDot.new(8, :red)]
      fill_rect 100, 100, 8, 8, :magenta
      game_loop do
        passes += 1
        sky = :cyan if passes == 3
        fill_rect 60, 60, 8, 8, sky
        draw_rect_at 80, 80, 4, 4, (passes > 4 ? :yellow : :white)
        dots << ColourDot.new(40, :green) if passes == 2
        dots.each { |d| draw_rect_at d.x, 10, 4, 4, d.color }
      end
    end
  end
end
