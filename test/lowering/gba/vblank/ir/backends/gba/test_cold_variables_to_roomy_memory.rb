# frozen_string_literal: true

require "test_helper"

# A game with more variables than the quick memory has room for beside its code: the variables
# are placed first, at one end, and the code is what is left out. Most of those variables are
# named only by routines that never ran when the game was measured, so they need not be quick
# at all. The build moves as many of those to the roomy memory as the code it wanted needs, and
# leaves every variable a frame touches where it is.
class TestColdVariablesToRoomyMemory < Minitest::Test
  Placement = VBlank::IR::Backends::GBA::Placement
  QUICK_MEMORY = 0x03000000...0x03008000
  ROOMY_MEMORY = 0x02000000...0x02040000

  COLD_VARIABLES = 1500
  HOT_VARIABLES = 300
  # The bytes the game asks for its stack. It leaves the variables and the game loop (about
  # five thousand bytes) a little more than three thousand bytes short of fitting together.
  STACK_BYTES = 22_000

  # +COLD_VARIABLES+ named only in :rarely, which the measuring never saw run, and a loop that
  # adds to +HOT_VARIABLES+ others every frame.
  private def program_with_cold_variables(cold_count: COLD_VARIABLES, hot_count: HOT_VARIABLES, name_one_cold_in_loop: false)
    builder = Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :black
      hot_total = 0
      # `var`: the test is about how many variables there are, and an Array of numbers is one list.
      hots = Array.new(hot_count) { |index| var(:"hot_#{index}", 0) }
      cold = Array.new(cold_count) { |index| var(:"cold_#{index}", 0) }
      func(:rarely) { cold.each_index { |at| cold[at] += 1 } }
      game_loop do
        hot_total += 1 if pressed(:a) # a write, so that hot_total is a number the game keeps
        call :rarely if hot_total == 12_345
        hot_total = cold[0] if name_one_cold_in_loop
        hots.each_index { |at| hots[at] += hot_total }
      end
    end
    builder.finalize_program
    builder.program
  end

  private def lowered(program, work: { Placement::FRAME_ROUTINE => 2000, rarely: 0 }, stack: STACK_BYTES)
    profile = VBlank::Diagnostics::RoutineProfile.new(work: work)
    backend = VBlank::IR::Backends::GBA.new(routine_profile: profile, stack_room: stack)
    backend.lower(program)
    backend
  end

  def test_the_game_loop_runs_from_quick_memory_when_cold_variables_gave_the_room
    backend = lowered(program_with_cold_variables)
    report = backend.iwram_report

    assert_includes report.funcs, Placement::FRAME_ROUTINE,
                    "the loop was left in the cartridge: #{report.passed_over.map(&:name)}"
    assert(backend.var_addresses.fetch(:cold_1499).then { |address| ROOMY_MEMORY.cover?(address) },
           "the variables of the routine that never ran were the ones moved")
  end

  def test_variables_a_frame_names_stay_in_quick_memory
    backend = lowered(program_with_cold_variables(name_one_cold_in_loop: true))
    addresses = backend.var_addresses

    assert_includes QUICK_MEMORY, addresses.fetch(:cold_0), "named by the loop, so not cold"
    assert(addresses.slice(*(0...HOT_VARIABLES).map { |index| :"hot_#{index}" }).values.all? { |a| QUICK_MEMORY.cover?(a) })
    assert_includes backend.iwram_report.funcs, Placement::FRAME_ROUTINE
  end

  # What the loop lacks, read off a build that moves nothing: the profile never saw :rarely, so
  # nothing it names is cold. Four bytes a variable.
  def test_only_as_many_variables_move_as_the_code_lacks
    unmoved = lowered(program_with_cold_variables, work: { Placement::FRAME_ROUTINE => 2000 })
    passed = unmoved.iwram_report.passed_over.find { |routine| routine.name == Placement::FRAME_ROUTINE }
    lacking_variables = (passed.bytes - passed.room) / 4

    backend = lowered(program_with_cold_variables)
    moved = backend.var_addresses.count { |name, address| name.to_s.start_with?("cold_") && ROOMY_MEMORY.cover?(address) }

    assert_operator moved, :>=, lacking_variables
    assert_operator moved, :<=, lacking_variables + 4, "the rest stay where the game put them"
  end

  def test_a_variable_named_by_a_routine_the_profile_never_saw_stays
    backend = lowered(program_with_cold_variables, work: { Placement::FRAME_ROUTINE => 2000 })

    assert(backend.var_addresses.values.all? { |address| QUICK_MEMORY.cover?(address) })
    assert_includes backend.iwram_report.passed_over.map(&:name), Placement::FRAME_ROUTINE
  end

  # Only code measured worth the quick memory asks for room: a cold routine the plan passed over
  # moves nothing, and the game builds as it did.
  def test_a_passed_over_cold_routine_moves_no_variable
    backend = lowered(program_with_cold_variables(hot_count: 20))
    report = backend.iwram_report

    assert_includes report.funcs, Placement::FRAME_ROUTINE
    assert(backend.var_addresses.values.all? { |address| QUICK_MEMORY.cover?(address) })
  end

  # The few cold variables there are would not give the loop enough room, so moving them gains
  # nothing, and they are put back.
  def test_variables_that_would_not_make_room_enough_stay
    backend = lowered(program_with_cold_variables(cold_count: 100), stack: 29_000)

    assert_includes backend.iwram_report.passed_over.map(&:name), Placement::FRAME_ROUTINE, "the premise"
    assert(backend.var_addresses.values.all? { |address| QUICK_MEMORY.cover?(address) })
  end

  def test_a_game_that_needs_no_room_keeps_its_variables_where_they_were
    backend = lowered(program_with_cold_variables(cold_count: 20))

    assert(backend.var_addresses.values.all? { |address| QUICK_MEMORY.cover?(address) })
  end
end
