# frozen_string_literal: true

require "test_helper"
require "stringio"

# What `fade ..., by:` costs an Advance, as the share of each frame the game is busy. The budget is
# `tint` by a percentage, which walks the same tables. A percentage `fade` is no budget: the
# display's blend does it, and a blend cannot move a channel by a number of steps, so a fade by
# steps has to write the tables.
class TestGBAFadeByStepsCost < Minitest::Test
  PERCENTS = [10, 20, 30, 40, 50, 60, 70, 80].freeze
  STEPS = [4, 8, 11, 14, 17, 20, 23, 27].freeze
  WAYS = [%i[by white], %i[by black], %i[back_by white], %i[back_by black]].freeze

  def test_a_frame_on_which_the_fade_moves_costs_no_more_than_a_tint_moving
    assert_costs_no_more_than_a_tint(moving: true)
  end

  def test_a_frame_on_which_the_fade_holds_costs_no_more_than_a_held_tint
    assert_costs_no_more_than_a_tint(moving: false)
  end

  private def assert_costs_no_more_than_a_tint(moving:)
    tint = busy_share(game(nil, toward: :white, values: PERCENTS, moving: moving))
    WAYS.each do |word, toward|
      steps = busy_share(game(word, toward: toward, values: STEPS, moving: moving))

      assert_operator steps, :<=, tint, "#{word} toward #{toward}, moving: #{moving}"
    end
  end

  # A game that says one a pass: `tint`, or `by:` or `back_by:` when +word+ names one, toward
  # +toward+, its amount from +values+. +moving+ changes the amount on every pass.
  private def game(word, toward:, values:, moving:)
    changes = moving ? 7 : 0
    steps_by = word == :by
    steps_back = word == :back_by
    black = toward == :black
    VBlank.game("FADE COST", consoles: %i[gba]) do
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
          tint :white, level
        end
      end
    end
  end

  private def busy_share(game)
    rom = game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 24).idle_share
  end
end
