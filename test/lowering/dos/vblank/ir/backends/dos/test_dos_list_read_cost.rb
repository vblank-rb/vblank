# frozen_string_literal: true

require "test_helper"
require "list_read_cost_games"
require "stringio"

# What a list read at a worked-out index costs on DOS, in DOSBox's cycles (one for each instruction, as
# Diagnostics::DOSProfiler counts them). The bounds are budgets, not another console's numbers: cycles of
# one console cannot be set against another's.
#
# A read at a variable is a call to the runtime's rt_list_get, which compares the index with the list's
# length and branches away only when it is outside. A checked index from plain Ruby is the same shape the
# shared ControlFlow#emit_if gives every console: a compare and a branch over an inline stop (the
# game stops where the interpreter does).
class TestDOSListReadCost < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  # Each read is one call, a few instructions to turn the index into a place, the load and the store into
  # the variable, plus the compare and the branch not taken. A read the build knows is inside needs no
  # compare in the game but the call still runs the runtime's, so a mask costs only its own instructions
  # more. Budgets: about a fifth above what each costs now.
  BOUNDS = { variable: 24, mask: 30, count: 24, written: 29 }.freeze

  BOUNDS.each do |index, bound|
    define_method(:"test_a_read_at_a_#{index}_costs_under_#{bound}_cycles") do
      cost = ListReadCostGames.cycles_a_read(:dos, index, FRAME_CYCLES)

      assert_operator cost, :<, bound, "a read at a #{index} costs #{cost.round(1)} cycles"
    end
  end

  # Four reads at indexes that came out of an Array, so the build cannot know they are inside: each keeps
  # its check. The same four masked to the length need none. The machine code holds one write of the stop's
  # number into the fault place for each check, so the count of them is the count of checks.
  def test_each_unproven_index_keeps_one_check_in_the_machine_code
    assert_equal 4, stops_in_machine_code(checked: true) - stops_in_machine_code(checked: false)
  end

  # What the check adds to a read is a compare and a branch over the stop: a few instructions, and the
  # branch is taken on the way that stays in the list, as ControlFlow#emit_if lays out every test.
  CHECK_BOUND = 8

  def test_a_checked_array_index_from_plain_ruby_adds_under_its_bound
    cost = (awake_share(checked: true) - awake_share(checked: false)) * FRAME_CYCLES / 4

    assert_operator cost, :<, CHECK_BOUND, "a check costs #{cost.round(1)} cycles a read"
  end

  private

  def stops_in_machine_code(checked:)
    rom = built(checked)
    at = rom.built.runtime.fetch(DOS::Runtime::Frame::FAULT)
    flat = ENV[VBlank::Testing::Lowering::BUILT_AS_SETTING] == "flat"
    asm = DOS::X86.new(flat: flat)
    asm.bits(32) if flat
    asm.mov(DOS::X86.mem(nil, at, size: 32), VBlank::IR::Backends::CartridgeFaults::STOPPED)
    rom.bytes.b.scan(asm.assemble.bytes.b).size
  end

  def awake_share(checked:) = 1 - built(checked).profile(out: StringIO.new, settle: 10, frames: 30).idle_share

  def built(checked) = checked_reads_game(checked).build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)

  def checked_reads_game(checked)
    VBlank.game("CHECKED #{checked}", consoles: %i[dos], plain_ruby: :compiled) do
      screen :bitmap
      a = Array.new(32, 3)
      idx = Array.new(32, 0)
      t = 0
      x = 0
      game_loop do
        t = (t + 1) & 31
        idx[t] = t
        a[t] = t
        i = idx[t]
        j = idx[(t + 3) & 31]
        k = idx[(t + 5) & 31]
        m = idx[(t + 7) & 31]
        if checked
          x = a[i]
          x = a[j]
          x = a[k]
          x = a[m]
        else
          x = a[i & 31]
          x = a[j & 31]
          x = a[k & 31]
          x = a[m & 31]
        end
        t += x - x
      end
    end
  end
end
