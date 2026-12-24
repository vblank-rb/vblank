# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `while @scan <= LAST` reading an Array at `@scan`, a counter a part keeps, steps it at the end of
# each round. Such a read is inside the Array, so the build asks no more of it than of a read in a
# `repeat`: it warns of no nil. A body that moves the counter some other way keeps the warning.
class TestArrayReadsInCountedWhiles < Minitest::Test
  include RubyAnswers

  # A part that asks of one button a round, by a counter of its own.
  class Buttons
    def initialize(game)
      @game = game
      @scan = 0
    end

    def ask
      @scan = 0
      while @scan < 4
        @game.draw_rect_at @scan, 8, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # The last round's number is LAST, not one past it.
    def ask_to_the_last
      @scan = 1
      while @scan <= 3
        @game.draw_rect_at @scan, 16, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # A step of the body's own, taken in a later round only, puts the read past the end.
    def ask_after_a_skip
      @scan = 0
      while @scan < 4
        @scan += 4 if @scan == 2 && @game.held(:start)
        @game.draw_rect_at @scan, 24, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # The same step, made in a routine the body calls.
    def ask_after_a_skip_elsewhere
      @scan = 0
      while @scan < 4
        skip
        @game.draw_rect_at @scan, 32, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    def skip
      @scan += 4 if @scan == 2 && @game.held(:start)
    end

    def ask_past_the_end
      @scan = 0
      while @scan < 5
        @game.draw_rect_at @scan, 40, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # A counter the line before the loop does not set holds what a pass before left in it.
    def ask_from_where_it_is
      while @scan < 4
        @game.draw_rect_at @scan, 48, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # The set is followed by a line that can move the counter back.
    def ask_after_a_move_back
      @scan = 0
      @scan += -3 if @game.held(:start)
      while @scan < 4
        @game.draw_rect_at @scan + 3, 64, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end

    # Ruby reads index -1 as the last item.
    def ask_from_before_the_start
      @scan = -1
      while @scan < 2
        @game.draw_rect_at @scan + 1, 56, 1, 1, :white if @game.held(%i[a b right left][@scan])
        @scan += 1
      end
    end
  end

  private def warnings_of(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.map(&:message)
  end

  def test_a_counted_while_of_a_part_reads_inside_its_array
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        clear_screen :black
        buttons.ask
        buttons.ask_to_the_last
      end
    end

    assert_empty warnings_of(&game)

    player = game_player.input_each_frame { %i[b left] }
    player.run(built_program(:compiled, &game), frames: 3)
    assert_equal [false, true, false, true], (0..3).map { |x| player.screen.pixel(x, 8) != 0 }
    assert_equal [false, true, false, true], (0..3).map { |x| player.screen.pixel(x, 16) != 0 }
  end

  def test_a_counter_the_body_moves_is_still_warned_of
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        buttons.ask_after_a_skip
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  def test_a_counter_a_called_routine_moves_is_still_warned_of
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        buttons.ask_after_a_skip_elsewhere
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  def test_a_counted_while_past_the_end_of_its_array_is_still_warned_of
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        buttons.ask_past_the_end
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  def test_a_counter_the_line_before_the_loop_does_not_set_is_still_warned_of
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        buttons.ask_from_where_it_is
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  def test_a_counter_moved_between_its_set_and_the_loop_is_still_warned_of
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        buttons.ask_after_a_move_back
      end
    end

    assert_match(/`held` can be given nil/, warnings_of(&game).join)
  end

  def test_a_counted_while_from_below_zero_reads_from_the_end_as_ruby_does
    game = proc do
      screen :bitmap
      buttons = Buttons.new(self)
      game_loop do
        clear_screen :black
        buttons.ask_from_before_the_start
      end
    end

    player = game_player.input_each_frame { %i[left b] }
    player.run(built_program(:compiled, &game), frames: 3)
    assert_equal [true, false, true], (0..2).map { |x| player.screen.pixel(x, 56) != 0 }
  end
end
