# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The Color's return stack with routines that call themselves as deep as they may go
# (IR::SelfCalls::MOST_CALLS), at a call's dearest: two routines that call each other, each in a
# bank of the cartridge of its own, so every call goes through the runtime's far call.
class TestGBCDeepestCalls < Minitest::Test
  include VBlank::IR::Build

  GBC = VBlank::IR::Backends::GBC
  Memory = GBC::Memory
  DEEPEST = VBlank::IR::SelfCalls::MOST_CALLS

  # Lines of a routine too big to share a bank with another such, and of one too big for any bank,
  # which is cut into parts that it calls (RoutineCuts).
  FILLS_A_BANK = 170
  CUT_INTO_PARTS = 420

  private def long_routine(name, other, length)
    lines = Array.new(length) { |at| set(:sum, binop(:^, binop(:+, var_ref(:sum), int(at + 1)), int(70_000 + at))) }
    func(name, *lines, add(:calls, int(1)), sub(:left, int(1)), if_(binop(:>, var_ref(:left), int(0)), call(other)))
  end

  private def game(deep, length: FILLS_A_BANK)
    made = program(set(:sum, int(0)), set(:calls, int(0)), set(:left, int(deep)),
                   long_routine(:there, :back, length), long_routine(:back, :there, length),
                   call(:there), loop_(wait_vblank), console: :gbc)
    VBlank::IR::SelfCalls.new(made, own: [], made: [], moved_out: [], new_variable: ->(what) { what },
                                    subject: ->(name) { "`#{name}`" }, error: VBlank::BuildError).apply!
    made
  end

  # The most of the return stack a game used, in bytes.
  private def stack_used(program)
    Dir.mktmpdir("cartridges") do |folder|
      path = File.join(folder, "deep.gbc")
      File.binwrite(path, GBC.new.build(program, title: "DEEP").bytes)
      VBlank::Playthroughs::Probe.open(path) do |probe|
        120.times { probe.step }
        stack = Array.new(Memory::STACK_BYTES) { |at| probe.read(Memory::LOW_END + at) }
        return Memory::STACK_BYTES - stack.index { |byte| byte != 0 }
      end
    end
  end

  # The bytes of stack each call takes in a game of routines +length+ lines long.
  private def stack_of_a_call(length)
    half = DEEPEST / 2
    (stack_used(game(DEEPEST, length: length)) - stack_used(game(DEEPEST - half, length: length))) / half
  end

  # The banks that hold the code of each routine.
  private def banks_of(program)
    GBC.new.build(program, title: "DEEP").built.routines.group_by(&:routine).transform_values { |held| held.map(&:bank) }
  end

  def test_a_call_from_bank_to_bank_takes_the_stack_the_depth_is_worked_out_from
    banks = banks_of(game(DEEPEST))

    refute_equal banks["there"], banks["back"], "each call goes to another bank"
    assert_equal Memory::CALL_STACK_BYTES, stack_of_a_call(FILLS_A_BANK)
  end

  # The inner call is made by the routine and not by a part of it, which would be a call more of the
  # stack each time.
  def test_a_call_of_a_routine_cut_into_parts_takes_no_more
    assert_operator banks_of(game(DEEPEST, length: CUT_INTO_PARTS))["there"].size, :>, 1, "the routine was cut"
    assert_operator stack_of_a_call(CUT_INTO_PARTS), :<=, Memory::CALL_STACK_BYTES
  end

  def test_one_call_deeper_stops_the_game
    error = assert_raises(VBlank::IR::ProgramError) { GBC::CheckedRun.new.run(game(DEEPEST + 1), frames: 120) }

    assert_match(/called itself more than #{DEEPEST} calls deep/, error.message)
  end
end
