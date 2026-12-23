# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `fade ..., by:` costs the PlayStation beside the percentage form, as the share of each
# frame Beetle PSX spends in the colours' routines. The budget is the percentage form's own,
# measured beside it: the walk of the colours and the copy of the tables are the same, and `by:`
# fills its three tables of 32 values with no multiply.
class TestPS1FadeByStepsCost < Minitest::Test
  PASSES = 24
  COLOR_ROUTINES = /\Art_(tint|color)/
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
      [toward, colour_share(game(nil, toward: toward, moving: moving))]
    end
    WAYS.each do |word, toward|
      percentage = percentages.fetch(toward)
      steps = colour_share(game(word, toward: toward, moving: moving))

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
    VBlank.game("FADE COST", consoles: %i[ps1]) do
      screen :tiled
      image :stripes, width: 8, height: 8, data: Array.new(64) { |i| %i[red green blue][i % 3] }
      tiles :ground, "#" => :stripes
      background :field, tiles: :ground, map: Array.new(30) { "#" * 40 }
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

  private def colour_share(game)
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: PASSES)

    assert_equal({ 1 => PASSES }, result.passes_by_frames, "every pass fits in one frame")
    result.runtime.select { |spent| spent.routine.to_s.match?(COLOR_ROUTINES) }.sum(&:share)
  end
end
