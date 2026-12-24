# frozen_string_literal: true

require "test_helper"

# Which of the numbers the build keeps for itself can share a place (IR::ScratchSlots), and games
# that keep them across calls, scenes and timers, played against the interpreter.
class TestScratchSlots < Minitest::Test
  include VBlank::IR

  def program(&block) = VBlank.game("SHARED", consoles: %i[snes], &block).program(console: :snes)

  def places(program, apart_in: []) = ScratchSlots.loop_places(program, apart_in: apart_in)

  # The place of each loop of the program, in the order they are written.
  def places_in_order(program, apart_in: [])
    found = places(program, apart_in: apart_in)
    program.walk.select { |node| node.kind == :repeat }.map { |node| found[node] }
  end

  def test_two_loops_that_never_run_at_once_share_a_place
    built = program do
      sum = 0
      func(:one) { repeat(3) { sum += 1 } }
      func(:two) { repeat(3) { sum += 1 } }
      game_loop { call :one; call :two }
    end

    first, second = places_in_order(built)

    assert_equal first, second
  end

  # The build's own numbers, named as it names them, in hand-built lines.
  def variable_places(*lines)
    tree = VBlank::IR::Build.program(*lines)
    ScratchSlots.variable_places(tree, %i[__kept_1 __kept_2 __kept_3]) { |_name| 4 }
  end

  def test_a_counter_of_the_builds_shares_a_place_once_it_is_set_before_it_is_added_to
    build = VBlank::IR::Build
    lines = %i[__kept_1 __kept_2].flat_map do |name|
      [build.set(name, build.int(0)), build.add(name, build.int(1)),
       build.set(:"#{name}_out", build.var_ref(name))]
    end

    assert_equal({ __kept_2: :__kept_1 }, variable_places(*lines, build.halt))
  end

  def test_a_counter_added_to_before_any_set_keeps_its_own_place
    build = VBlank::IR::Build

    lines = [build.add(:__kept_1, build.int(1)), build.set(:__kept_2, build.int(0)),
             build.set(:a, build.var_ref(:__kept_2)), build.halt]

    assert_empty variable_places(*lines)
  end

  def test_a_loop_running_while_another_is_keeps_a_place_of_its_own
    built = program do
      sum = 0
      func(:inner) { repeat(3) { sum += 1 } }
      func(:outer) { repeat(3) { call :inner } }
      game_loop do
        repeat(2) { repeat(2) { sum += 1 } }
        call :outer
      end
    end

    inner_of_routine, outer_of_routine, outer_of_main, inner_of_main = places_in_order(built)

    refute_equal outer_of_main, inner_of_main
    refute_equal inner_of_routine, outer_of_routine
  end

  def test_a_loop_of_a_timers_handler_shares_no_place
    built = program do
      sum = 0
      clock = timer :clock, per_second: 10
      clock.on_tick { repeat(3) { sum += 1 } }
      game_loop { repeat(3) { sum += 1 } }
    end

    in_handler, = places_in_order(built)

    assert_nil in_handler
  end

  def test_a_loop_of_a_routine_a_frame_boundary_runs_again_shares_no_place
    built = program do
      sum = 0
      func(:one) { repeat(3) { sum += 1 } }
      func(:two) { repeat(3) { sum += 1 } }
      game_loop { call :one; call :two }
    end

    assert_nil places_in_order(built, apart_in: [:one]).first
  end

  private def program_of(game)
    game.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # A played game that shares nothing would pass whatever the sharing got wrong.
  private def assert_some_loops_share(program)
    found = places(program).values

    assert_operator found.uniq.size, :<, found.size, "no two loops share a place"
  end

  private def assert_some_copies_share(program)
    names = program.walk.filter_map { |node| node.var if %i[set add].include?(node.kind) }.uniq

    refute_empty ScratchSlots.variable_places(program, names) { |_name| 4 }, "no two copies share a place"
  end

  # Every loop has a count of its own, so a place shared with a loop running at the same moment
  # gives a wrong total. The loops of the two scenes never run at once, so theirs can be shared.
  def test_loops_across_calls_and_a_scene_switch_play_as_the_interpreter_does
    game = VBlank.game("LOOPS", consoles: [game_console]) do
      screen :bitmap
      total = 0
      mode = :first
      two = 2
      three = 3
      five = 5
      seven = 7
      func(:leaf) { repeat(five) { |i| total += i } }
      func(:pair) { repeat(two) { |i| call :leaf; total += i * 100 } }
      scene(:first) do
        repeat(three) { |i| call :pair; total += i * 1000 }
        mode = :second
      end
      scene(:second) do
        repeat(seven) { |i| total += i; call :leaf; total += i * 3 }
        mode = :first
      end
      game_loop do
        wait_vblank
        if pressed(:a) # a write of each, so that the counts are numbers the game keeps
          two += 1
          three += 1
          five += 1
          seven += 1
        end
        call mode
      end
    end

    program = program_of(game)

    assert_some_loops_share(program)
    game_player.run(program, frames: 6)
  end

  # Numbers taken from lists are held across calls of methods that take numbers of their own.
  def test_the_compilers_copies_kept_across_calls_play_as_the_interpreter_does
    game = VBlank.game("COPIES", consoles: [game_console]) do
      screen :bitmap
      @queue = [3, 9, 4, 1, 7, 2, 8, 5]
      @stack = [13, 19, 14, 11, 17, 12, 18, 15]
      @sum = 0

      def one
        held = @queue.shift
        @queue << held + 1
        two
        @sum += held * 100
      end

      def two
        taken = @stack.shift
        @stack << taken + 1
        @sum += taken
      end

      def three
        total = @queue.sum
        two
        @sum += total + @stack.max
      end

      def four
        evens = @queue.count(&:even?)
        two
        @sum += evens * 7
      end

      game_loop do
        wait_vblank
        one
        three
        four
      end
    end

    program = program_of(game)

    assert_some_copies_share(program)
    game_player.run(program, frames: 8)
  end

  # A console that sends its sprites and scroll from a copy places them as the pass ends, after
  # the lines that follow where they are written, so a number one of them reads keeps a place of
  # its own. The builder hands those writes only the game's own variables, so this one is written
  # by hand. Sharing its place would scroll the background to 40 instead of 8.
  def test_a_number_read_where_the_pass_ends_shares_no_place
    build = VBlank::Builder.new
    build.screen :tiled
    build.image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
    build.tiles :set, "#" => :floor
    build.background :field, tiles: :set, map: Array.new(32) { " #".ljust(32) }
    build.var :total, 0
    build.game_loop do
      build.wait_vblank
      build.record_statement Build.set(:__kept_1, Build.int(8))
      build.record_statement Build.scroll_background(:field, x: Build.var_ref(:__kept_1), y: Build.int(0))
      build.record_statement Build.set(:__kept_2, Build.int(40))
      build.record_statement Build.set(:total, Build.var_ref(:__kept_2))
    end
    build.finalize_program

    program = build.program

    assert_some_copies_share(program)
    game_player.run(program, frames: 4)
  end

  # The handler runs at a frame boundary, and the loop set up before the game loop waits for one in
  # the middle of its turns, so the two loops are running at once though neither calls the other.
  def test_a_timers_handler_with_a_loop_leaves_the_games_loops_alone
    game = VBlank.game("TICKS", consoles: [game_console]) do
      screen :bitmap
      ticked = 0
      total = 0
      three = 3
      five = 5
      nine = 9
      clock = timer :clock, per_second: 60
      clock.on_tick { repeat(nine) { |i| ticked += i } }
      repeat(five) { |i| total += i; wait_vblank; total += i * 100 }
      game_loop do
        if pressed(:a) # a write of each, so that the counts are numbers the game keeps
          three += 1
          nine += 1
        end
        repeat(three) { |i| total += i }
        repeat(three) { |i| total += i * 10 }
      end
    end

    program = program_of(game)

    assert_some_loops_share(program)
    game_player.run(program, frames: 20)
  end
end
