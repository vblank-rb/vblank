# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `fade ..., by:` costs DOS beside the percentage form, in DOSBox's cycles (one for each
# instruction, as Diagnostics::DOSProfiler counts them) spent in the runtime's walk of the palette.
# The budget is the percentage form's own, measured beside it: the walk and the sending of the
# palette are the same, and `by:` moves and holds each channel with no multiply.
class TestDOSFadeByStepsCost < Minitest::Test
  PASSES = 24
  WALK_ROUTINES = /\Art_walk/
  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200
  # Eight amounts, each a different step of the walk from the one before it, for either form.
  PERCENTS = [10, 20, 30, 40, 50, 60, 70, 80].freeze
  STEPS = [4, 8, 11, 14, 17, 20, 23, 27].freeze
  # Every way of counting a channel's steps: `by:` and `back_by:`, toward white and black.
  WAYS = [%i[by white], %i[by black], %i[back_by white], %i[back_by black]].freeze

  def test_a_frame_on_which_the_fade_moves_costs_no_more_than_a_percentage_fade_moving
    assert_costs_no_more_than_a_percentage(moving: true)
  end

  def test_a_frame_on_which_the_fade_holds_costs_no_more_than_a_held_percentage_fade
    assert_costs_no_more_than_a_percentage(moving: false)
  end

  private def assert_costs_no_more_than_a_percentage(moving:)
    percentages = %i[white black].to_h do |toward|
      [toward, walk_cycles(game(nil, toward: toward, moving: moving))]
    end
    WAYS.each do |word, toward|
      percentage = percentages.fetch(toward)
      steps = walk_cycles(game(word, toward: toward, moving: moving))

      assert_operator percentage, :>, 0
      assert_operator steps, :<=, percentage, "#{word} toward #{toward}, moving: #{moving}"
    end
  end

  # A game that says one fade a pass: the percentage form, or `by:` or `back_by:` when +word+ names
  # one, toward +toward+. +moving+ changes the amount on every pass.
  private def game(word, toward:, moving:)
    values = word ? STEPS : PERCENTS
    changes = moving ? 7 : 0
    steps_by = word == :by
    steps_back = word == :back_by
    black = toward == :black
    VBlank.game("FADE COST", consoles: %i[dos]) do
      screen :tiled
      image :stripes, width: 8, height: 8, data: Array.new(64) { |i| %i[red green blue][i % 3] }
      tiles :ground, "#" => :stripes
      background :field, tiles: :ground, map: Array.new(25) { "#" * 40 }
      amounts = table :amounts, values
      pass = var :pass, 0
      game_loop do
        pass += 1
        level = amounts[pass & changes]
        if steps_by
          black ? fade(:black, by: level) : fade(:white, by: level)
        elsif steps_back
          black ? fade(:black, back_by: level) : fade(:white, back_by: level)
        else
          black ? fade(:black, level) : fade(:white, level)
        end
      end
    end
  end

  private def walk_cycles(game)
    rom = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, settle: 10, frames: PASSES)

    spent = result.runtime.select { |routine| routine.routine.to_s.match?(WALK_ROUTINES) }
    spent.sum(&:share) * FRAME_CYCLES
  end
end
