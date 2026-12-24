# frozen_string_literal: true

require "test_helper"
require "stringio"

# Work memory starts at nought, all of it. A console's memory holds no such thing at power-on (the
# emulator fills it with stripes of ones and noughts), and what the framework keeps for itself is
# never told a first value, so a game that fills the low half and spills into the banked one reads
# its own counters as -1 unless power-on has cleared that half too.
class TestGBCWorkMemory < Minitest::Test
  private def rom(kind)
    VBlank.build("WORKMEM", console: :gbc, out: StringIO.new, err: StringIO.new) do
      screen kind
      if kind == :tiled
        image(:dot, "#" => :white) { (["#" * 8] * 8).join("\n") }
        sprite :dot, at: [8, 8]
      end
      # Kept in bytes, as many as reach past the low half: a list of words nothing writes is kept in
      # bytes on the Color (NumberRanges#list_widths), and a thousand of those fit the low half.
      big = list :big, capacity: 4000, width: :byte
      game_loop { wait_vblank if big.length == 0 }
    end
  end

  # The list's own slots in the banked half, which nothing writes: it starts the half and ends past
  # 0xDF00, and what follows it is the run's own (where a sprite was last placed), which the game
  # writes once it runs.
  private def bytes_left_over(built)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 4, vars: built.var_addresses)
    (0xD800...0xDF00).reject { |address| reader.mem8(address).zero? }
  end

  # A game's own variables that spill past the low half read nought from its first frame, as the
  # interpreter's do: the check against the interpreter from power-on finds them nowhere else.
  def test_variables_in_the_banked_half_agree_with_the_interpreter_from_power_on
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled, backdrop: :black
      # `var`: a name each, made from a list.
      many = Array.new(900) { |n| var :"many_#{n}", 0 }
      spilled = 0
      game_loop do
        # Each run of 50 variables is added up, and a run that adds to nothing is counted.
        added = 0
        many.each_with_index do |one, at|
          added += one
          if (at % 50) == 49
            spilled += 1 if added == 0
            added = 0
          end
        end
      end
    end
    b.finalize_program

    assert_equal 18 * 3, game_player.run(b.program, frames: 3)[:spilled]
  end

  def test_the_banked_half_starts_at_nought_on_a_tiled_screen
    assert_empty bytes_left_over(rom(:tiled))
  end

  def test_the_banked_half_starts_at_nought_on_a_painted_screen
    assert_empty bytes_left_over(rom(:bitmap))
  end
end
