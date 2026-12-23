# frozen_string_literal: true

require "test_helper"

# What `fade ..., by:` costs the Color beside the percentage form, in the processor's cycles. The
# budget is the percentage form's own, measured beside it: the walk of the colours is the same, and
# `by:` fills its three tables of 32 values with no sum to start and no multiply.
class TestGBCFadeByStepsCost < Minitest::Test
  FRAMES_MEASURED = 120
  TINT_ROUTINES = /\Art_tint/
  # Eight amounts, each a different step of the walk from the one before it, for either form.
  PERCENTS = [10, 20, 30, 40, 50, 60, 70, 80].freeze
  STEPS = [4, 8, 11, 14, 17, 20, 23, 27].freeze

  private def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  # A game that says one fade a pass: the percentage form, or `by:` or `back_by:` when +word+
  # names one, toward +toward+. +moving+ changes the amount on every pass.
  private def game(word, toward:, moving:)
    values = word ? STEPS : PERCENTS
    changes = moving ? 7 : 0
    steps_by = word == :by
    steps_back = word == :back_by
    black = toward == :black
    program_of do
      screen :tiled
      image :stripes, width: 8, height: 8, data: Array.new(64) { |i| %i[red green blue][i % 3] }
      tiles :ground, "#" => :stripes
      background :field, tiles: :ground, map: ["#" * 32] * 32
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

  # The cycles a frame spends in the fade's routines, once the fade is under way.
  private def fade_cycles(program)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      fixed = cartridge.built.code.select { |_label, place| place.address < 0x4000 }
      starts = fixed.map { |label, place| [label, place.address] }.sort_by(&:last)
      spent.sum do |key, took|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_label, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(TINT_ROUTINES) ? took : 0
      end.fdiv(FRAMES_MEASURED)
    ensure
      core&.destroy
    end
  end

  # Every way of counting a channel's steps: `by:` and `back_by:`, toward white and black.
  WAYS = [%i[by white], %i[by black], %i[back_by white], %i[back_by black]].freeze

  private def assert_costs_no_more_than_a_percentage(moving:)
    percentages = %i[white black].to_h do |toward|
      [toward, fade_cycles(game(nil, toward: toward, moving: moving))]
    end
    WAYS.each do |word, toward|
      percentage = percentages.fetch(toward)
      steps = fade_cycles(game(word, toward: toward, moving: moving))

      assert_operator percentage, :>, 0
      assert_operator steps, :<=, percentage,
                      "#{word} toward #{toward}: #{steps.round} cycles a frame, " \
                      "a percentage #{percentage.round}"
    end
  end

  def test_a_frame_on_which_the_fade_moves_costs_no_more_than_a_percentage_fade_moving
    assert_costs_no_more_than_a_percentage(moving: true)
  end

  def test_a_frame_on_which_the_fade_holds_costs_no_more_than_a_held_percentage_fade
    assert_costs_no_more_than_a_percentage(moving: false)
  end
end
