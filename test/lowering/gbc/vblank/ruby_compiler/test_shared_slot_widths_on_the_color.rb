# frozen_string_literal: true

require "test_helper"

# Copies that are never alive together can have one variable between them (IR::SharedSlots). The
# Color keeps a variable in as many bytes as its largest number needs, and works on four bytes
# through its runtime, so a small number that shared with a large one would be read and tested much
# more slowly than it need be.
class TestSharedSlotWidthsOnTheColor < Minitest::Test
  def test_a_copy_proven_in_a_byte_shares_with_no_copy_that_needs_four
    assert_equal({ step: [1], score: [4] }, bytes_of_copies(limits: { step: 64, score: 1_048_576 }))
  end

  def test_two_copies_proven_in_a_byte_share_one_variable
    program = built_program(step: 64, score: 32)

    assert_equal 1, copies_of(program, :step, :score).size
  end

  private

  # A step and a score that each start again past their limit. Each keeps the number it began the
  # pass with after the line that changes it, so each has a copy the build made.
  def built_program(limits)
    game = VBlank.game("SLOT WIDTHS", consoles: %i[gba gbc]) do
      screen :bitmap
      step = 0
      score = 0
      game_loop do
        step_before = step
        step = (step + 7) & (limits.fetch(:step) - 1)
        step = 0 if step_before > step
        score_before = score
        score = (score + 40_000) & (limits.fetch(:score) - 1)
        score = 0 if score_before > score
      end
    end
    game.program(console: :gbc)
  end

  # The variables the build made to hold the number of one of +fields+.
  def copies_of(program, *fields)
    sets = program.walk.select { |node| node.kind == :set && node.value.kind == :var_ref && fields.include?(node.value.name) }
    sets.map(&:var).uniq
  end

  # The bytes the cartridge keeps each field's copies in.
  def bytes_of_copies(limits:)
    program = built_program(limits)
    built = VBlank::IR::Backends::GBC.new.build(program).built
    limits.keys.to_h { |field| [field, copies_of(program, field).map { |name| built.variable_bytes(name) }] }
  end
end
