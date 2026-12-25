# frozen_string_literal: true

require "test_helper"

# Copies that are never alive together can have one variable between them (IR::SharedSlots). The
# Super Nintendo keeps a number proven to fit 16 bits in two bytes and any other in four, and works
# on four bytes in two halves, so a small number does not share with a large one.
class TestSharedSlotWidthsOnTheSuperNintendo < Minitest::Test
  def test_a_copy_proven_in_two_bytes_shares_with_no_copy_that_needs_four
    program = built_program
    built = VBlank::IR::Backends::SNES.new.build(program).built

    assert_equal [2], copies_of(program, :step).map { |name| built.variable_bytes(name) }
    assert_equal [4], copies_of(program, :score).map { |name| built.variable_bytes(name) }
  end

  # In one variable the two copies would be worked out from each other by a sum, which nothing shows
  # to stay small, and both would take four bytes.
  def test_two_small_copies_worked_out_one_from_the_other_stay_in_two_bytes
    program = game_with_a_copy_of_a_copy_and_one.program(console: :snes)
    built = VBlank::IR::Backends::SNES.new.build(program).built

    assert_equal [2, 2], copies_of(program, :step, :ahead).map { |name| built.variable_bytes(name) }
  end

  private

  def game_with_a_copy_of_a_copy_and_one
    VBlank.game("COPY AND ONE", consoles: %i[gba snes]) do
      screen :bitmap
      step = ahead = 0
      game_loop do
        step_before = step
        step = (step + 7) & 63
        ahead = step_before + 1
        ahead_before = ahead
        ahead = 0 if step > 40
        step = 0 if ahead_before > step
      end
    end
  end

  # Each number is kept past the line that changes it, so each has a copy the build made.
  def built_program
    game = VBlank.game("SLOT WIDTHS", consoles: %i[gba snes]) do
      screen :bitmap
      step = 0
      score = 0
      game_loop do
        step_before = step
        step = (step + 7) & 63
        step = 0 if step_before > step
        score_before = score
        score = (score + 40_000) & 0xF_FFFF
        score = 0 if score_before > score
      end
    end
    game.program(console: :snes)
  end

  # The variables the build made to hold the number of one of +fields+.
  def copies_of(program, *fields)
    sets = program.walk.select { |node| node.kind == :set && node.value.kind == :var_ref && fields.include?(node.value.name) }
    sets.map(&:var).uniq
  end
end
