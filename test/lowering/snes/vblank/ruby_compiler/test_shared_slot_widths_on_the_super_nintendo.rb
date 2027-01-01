# frozen_string_literal: true

require "test_helper"

# Copies that are never alive together can have one variable between them (IR::SharedSlots). The
# Super Nintendo keeps a number proven to fit 16 bits in two bytes and any other in four, and works
# on four bytes in two halves, so a small number does not share with a large one.
class TestSharedSlotWidthsOnTheSuperNintendo < Minitest::Test
  Thing = Struct.new(:place) { narrow place: :unsigned_half }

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

  # A field of `width: :unsigned_half` is cut to 0..65535 by lines added once the copies have their
  # slots, so the slots are given out knowing it: a copy of `place >> 8` is a small number.
  def test_a_copy_of_an_unsigned_half_field_shifted_down_shares_with_no_wide_copy
    program = game_with_a_field_copy_and_a_wide_copy.program(console: :snes)
    built = VBlank::IR::Backends::SNES.new.build(program).built

    copies = program.walk.select { |node| node.kind == :set && shifted_field?(node.value) }.map(&:var)

    refute_empty copies
    assert_equal [2], copies.map { |name| built.variable_bytes(name) }.uniq
  end

  # A copy of a number a byte holds and one of a number that fills two bytes are both kept in two,
  # and do not share: a sum from the first is then still proven in two bytes.
  def test_a_sum_of_a_copy_that_a_byte_holds_stays_in_two_bytes
    program = game_with_a_field_copy_and_a_half_copy.program(console: :snes)
    built = VBlank::IR::Backends::SNES.new.build(program).built

    assert_equal 2, built.variable_bytes(:ahead)
  end

  def test_the_answers_are_the_interpreters_on_every_pass
    [game_with_a_field_copy_and_a_wide_copy, game_with_a_field_copy_and_a_half_copy].each do |game|
      game_player.run(game.program(console: :snes), frames: 30)
    end
  end

  private

  # The number of a half list is kept past the line that writes the list.
  def game_with_a_field_copy_and_a_half_copy
    VBlank.game("FIELD AND HALF", consoles: %i[gba snes]) do
      screen :bitmap
      rows = Array.new(4, 0, width: :half)
      things = Array.new(capacity: 5)
      things << Thing.new(10_000)
      ahead = 0
      total = 0
      turn = 0
      game_loop do
        turn = (turn + 1) & 3
        row_before = rows[turn]
        rows[turn] = total
        total = (total + row_before + 1) & 0x7FFF
        things.each do |thing|
          at = thing.place >> 8
          thing.place += 3
          ahead = at + 1
        end
        things.delete_if { |thing| thing.place == 70_000 }
      end
    end
  end

  def shifted_field?(value)
    value.kind == :binop && value.op == :>> && value.lhs.kind == :list_get && value.lhs.name.to_s.include?("place")
  end

  # Each routine keeps a number past a line that changes it: a field shifted down, and a number
  # worked out from itself.
  def game_with_a_field_copy_and_a_wide_copy
    VBlank.game("FIELD SLOT", consoles: %i[gba snes]) do
      screen :bitmap
      things = Array.new(capacity: 5)
      things << Thing.new(10_000)
      ahead = 0
      bits = 1
      total = 0
      game_loop do
        bits_before = bits
        bits = (bits | (bits << 1) | (bits >> 1)) & 0x00FF_FFFF
        total = (total + bits_before) & 0x00FF_FFFF
        things.each do |thing|
          at = thing.place >> 8
          thing.place += 3
          ahead = at + 1
        end
        things.delete_if { |thing| thing.place == 70_000 }
      end
    end
  end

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
