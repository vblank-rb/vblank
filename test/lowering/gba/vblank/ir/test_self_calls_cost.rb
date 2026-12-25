# frozen_string_literal: true

require "test_helper"

# A method that calls itself and has numbers to keep.
SelfCallCost = Class.new do
  # Six numbers read after the inner call, so six are kept around it.
  def down(n)
    return 0 if n <= 0

    a = n + 1
    b = n + 2
    c = n + 3
    d = n + 4
    e = n + 5
    f = n + 6
    under = down(n - 1)
    under + a + b + c + d + e + f
  end
end

# What one number costs a method that calls itself on the Advance (IR::SelfCalls): it is put in a
# list before the inner call and read back after.
#
# ARM code of a console's own pushes a number kept in memory and pops it back in four
# instructions, `ldr` and a `str` to the stack, then `ldr` from the stack and `str` (ARM7TDMI Data
# Sheet, "Single Data Transfer"). This takes several times as many, for each access also loads the
# depth, holds it to the list's length, scales it and adds the list's place.
class TestSelfCallsCost < Minitest::Test
  # About nine to put a number away and nine to read it back.
  INSTRUCTIONS_FOR_SIX_KEPT = 110

  KEPT = 6

  def test_the_numbers_kept_around_a_call_of_itself
    whole = program.copy
    without_saves = program.copy
    saves = remove_saves(without_saves)

    assert_equal KEPT * 2, saves
    assert_operator (bytes(whole) - bytes(without_saves)) / 4, :<=, INSTRUCTIONS_FOR_SIX_KEPT
  end

  private

  def program
    VBlank.game("SELFCOST", consoles: %i[gba]) do
      screen :bitmap
      counter = SelfCallCost.new
      n = 0
      total = 0
      game_loop do
        n += 1 if n < 20
        total += counter.down(n)
        draw_number total, 0, 0, :white
      end
    end.program(console: :gba)
  end

  def bytes(program) = VBlank::IR::Backends::GBA.new.lower(program).bytesize

  # Takes out of +program+ the lines that save a number and read it back, and counts them.
  def remove_saves(program)
    holders = program.walk.select { |node| node.kind == :func && node.reentrant }.flat_map { |func| func.walk.to_a }
    holders.sum do |holder|
      before = holder.children.size
      holder.children.reject! { |line| save_or_restore?(line) }
      before - holder.children.size
    end
  end

  def save_or_restore?(line)
    return saved_list?(line.name) if line.kind == :list_set

    line.kind == :set && line.value.is_a?(VBlank::IR::Node) && line.value.kind == :list_get && saved_list?(line.value.name)
  end

  def saved_list?(name) = VBlank::Messages::MadeNames.read(name)&.first == :saved_number
end
