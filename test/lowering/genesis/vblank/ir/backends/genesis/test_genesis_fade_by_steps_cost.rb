# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `fade ..., by:` costs a Genesis beside the percentage form, as the share of each frame the
# emulator spends in the colours' routines. The budget is the percentage form's own, measured beside
# it: the walk of the colours and the lines written to colour memory are the same, and `by:` fills
# the walk's tables by the same loop with no multiply.
class TestGenesisFadeByStepsCost < Minitest::Test
  PASSES = 24
  COLOR_ROUTINES = /\Art_(tint|colors|backdrop)/
  # Eight amounts, each a different step of the walk from the one before it, for either form.
  PERCENTS = [10, 20, 30, 40, 50, 60, 70, 80].freeze
  STEPS = [4, 8, 11, 14, 17, 20, 23, 27].freeze
  # Eight amounts of `back_by:` that all hold a channel to one of the console's levels: 31 less each
  # of them is from 24 to 27.
  ONE_LEVEL = [4, 5, 6, 7, 6, 5, 4, 7].freeze
  # Every way of counting a channel's steps: `by:` and `back_by:`, toward white and black.
  WAYS = [%i[by white], %i[by black], %i[back_by white], %i[back_by black]].freeze

  def test_a_frame_on_which_the_fade_moves_costs_no_more_than_a_percentage_fade_moving
    assert_costs_no_more_than_a_percentage(moving: true)
  end

  def test_a_frame_on_which_the_fade_holds_costs_no_more_than_a_held_percentage_fade
    assert_costs_no_more_than_a_percentage(moving: false)
  end

  # A `back_by:` that moves within one level shows nothing new, so it walks no colour and writes
  # none: it costs a held frame and a few instructions.
  def test_a_back_by_that_moves_within_a_level_walks_nothing
    %i[white black].each do |toward|
      walked = colour_share(game(:back_by, toward: toward, values: STEPS, moving: true))
      held = colour_share(game(:back_by, toward: toward, values: ONE_LEVEL, moving: false))
      within = colour_share(game(:back_by, toward: toward, values: ONE_LEVEL, moving: true))

      assert_operator within, :<, held + ((walked - held) / 10), "back_by toward #{toward}"
    end
  end

  # What only a fade or a tint by a share runs.
  SHARE_PARTS = %w[rt_tint_to_color rt_tint_tables_one_sum rt_tint_tables_channels].freeze

  def test_a_game_that_only_counts_steps_carries_nothing_of_the_percentage_fade
    code = routines(game(:by, toward: :white, values: STEPS, moving: true))

    SHARE_PARTS.each { |label| refute code.key?(label), "#{label} can never run here" }
    percentage = routines(game(nil, toward: :white, values: PERCENTS, moving: true))
    SHARE_PARTS.each { |label| assert percentage.key?(label), label }
  end

  private def routines(game)
    game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false).built.code
  end

  private def assert_costs_no_more_than_a_percentage(moving:)
    percentages = %i[white black].to_h do |toward|
      [toward, colour_share(game(nil, toward: toward, values: PERCENTS, moving: moving))]
    end
    WAYS.each do |word, toward|
      percentage = percentages.fetch(toward)
      steps = colour_share(game(word, toward: toward, values: STEPS, moving: moving))

      assert_operator percentage, :>, 0
      assert_operator steps, :<=, percentage, "#{word} toward #{toward}, moving: #{moving}"
    end
  end

  # A game that says one fade a pass: the percentage form, or `by:` or `back_by:` when +word+ names
  # one, toward +toward+, its amount from +values+. +moving+ changes the amount on every pass.
  private def game(word, toward:, values:, moving:)
    changes = moving ? 7 : 0
    steps_by = word == :by
    steps_back = word == :back_by
    black = toward == :black
    VBlank.game("FADE COST", consoles: %i[genesis]) do
      screen :tiled
      image :ground, width: 8, height: 8, data: Array.new(64) { |at| rgb((at % 15 % 8) * 4, (at % 15 / 8) * 4, 16) }
      tiles :set, "g" => :ground
      background :field, tiles: :set, map: Array.new(28) { "g" * 40 }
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
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: PASSES)

    assert_equal({ 1 => PASSES }, result.passes_by_frames, "every pass fits in one frame")
    result.runtime.select { |spent| spent.routine.to_s.match?(COLOR_ROUTINES) }.sum(&:share)
  end
end
