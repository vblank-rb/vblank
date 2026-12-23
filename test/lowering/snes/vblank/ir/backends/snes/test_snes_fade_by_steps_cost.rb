# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `fade ..., by:` costs a Super Nintendo beside the percentage fade toward white, as the share
# of each frame the emulator spends in the colours' routines. The budget is that fade's own,
# measured beside it: the walk of the colours and the copy to colour memory are the same, and `by:`
# makes the walk's tables with no multiply. A percentage fade toward black is no budget, since it is
# the display's brightness and walks nothing.
class TestSNESFadeByStepsCost < Minitest::Test
  PASSES = 24
  COLOR_ROUTINES = /\Art_(tint|colors|backdrop)/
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

  # What only a fade or a tint by a share runs.
  SHARE_PARTS = %w[rt_tint_all rt_tint_times rt_tint_table_color].freeze

  def test_a_game_that_only_counts_steps_carries_nothing_of_the_percentage_fade
    code = routines(game(:by, toward: :white, values: STEPS, moving: true))

    SHARE_PARTS.each { |label| refute code.key?(label), "#{label} can never run here" }
    percentage = routines(game(nil, toward: :white, values: PERCENTS, moving: true))
    SHARE_PARTS.each { |label| assert percentage.key?(label), label }
  end

  private def routines(game)
    game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false).built.code
  end

  private def assert_costs_no_more_than_a_percentage(moving:)
    percentage = colour_share(game(nil, toward: :white, values: PERCENTS, moving: moving))
    assert_operator percentage, :>, 0
    WAYS.each do |word, toward|
      steps = colour_share(game(word, toward: toward, values: STEPS, moving: moving))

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
    VBlank.game("FADE COST", consoles: %i[snes]) do
      screen :tiled
      image :ground, width: 8, height: 8, data: Array.new(64) { |at| rgb((at % 15 % 8) * 4, (at % 15 / 8) * 4, 16) }
      tiles :set, "g" => :ground
      background :field, tiles: :set, map: Array.new(32) { "g" * 32 }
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
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: PASSES)

    assert_equal({ 1 => PASSES }, result.passes_by_frames, "every pass fits in one frame")
    result.runtime.select { |spent| spent.routine.to_s.match?(COLOR_ROUTINES) }.sum(&:share)
  end
end
