# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A view of the game with a flag for each state, where a view built without a part holds nil.
class StateView
  game_variables :over, :dying, :watching, saved: false

  def initialize(with_watching:)
    @over = 0
    @dying = 0
    @watching = with_watching ? 0 : nil
  end

  attr_reader :over, :dying, :watching

  # The game raises its flags as it plays.
  def tick
    @over += 1
    @dying = @over % 2
    @watching += 1 if @watching
  end
end

# A screen that pauses unless one of the flags it is given is set.
class PauseScreen
  attr_reader :paused

  def initialize(view)
    @view = view
    @paused = 0
  end

  def pausing = pause_unless([@view.over, @view.dying, @view.watching].compact)

  # Each of +flags+ is 1 while the game must not pause.
  def pause_unless(flags)
    if flags.empty?
      @paused += 1
    elsif flags.first == 0
      pause_unless(flags.drop(1))
    end
  end
end

# `[a, b, c].compact` of variables of the game and nil, which a part made without one of them holds.
class TestCompactOfVariablesAndNils < Minitest::Test
  include RubyAnswers

  def test_compact_drops_the_nil_a_view_without_a_part_holds
    agrees("compact of flags", reads: %i[paused], passes: 3) do
      view = StateView.new(with_watching: false)
      screen = PauseScreen.new(view)
      paused = 0
      game_loop do
        view.tick
        screen.pausing
        paused = screen.paused
      end
    end
  end

  def test_compact_keeps_every_variable_a_whole_view_holds
    agrees("compact of whole view", reads: %i[paused], passes: 3) do
      view = StateView.new(with_watching: true)
      screen = PauseScreen.new(view)
      paused = 0
      game_loop do
        view.tick
        screen.pausing
        paused = screen.paused
      end
    end
  end
end
