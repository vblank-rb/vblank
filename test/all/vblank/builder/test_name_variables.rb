# frozen_string_literal: true

require "test_helper"
require "differential"
require "compiled_program"
require "stringio"

# A variable that holds a name: `var :mode, :title`, `mode = :playing`, `call mode`.
#
# A game's states are names, and what keeps them is a variable, which holds a number. Written
# out, the author picks the numbers, keeps a comment saying which is which, and keeps any list
# of routines in that same order. Here the author writes names and the framework numbers them,
# the way it already numbers the colours somebody names.
#
# What is stored is still a number, so this is the same dispatch a number picks — and these
# tests are about the surface over it: that a name means what it says wherever it is written,
# that each instance of a pool keeps its own, and that the set of names is complete even when
# one of them is first used deep inside another routine.
#
# The `var` lines in this file stay: the trees are hand-built, where a plain number is not a game
# number.
class TestNameVariables < Minitest::Test
  include CompiledProgram
  include Differential

  private def program_with(&block)
    b = VBlank::Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # --- a name says which routine ---

  def test_the_name_a_variable_holds_says_which_routine_runs
    program = program_with do
      screen :bitmap
      ran = 0
      mode = var :mode, :title
      b = self
      b.func(:title) { ran = 1 }
      b.func(:playing) { ran = 2 }
      game_loop { b.call mode }
    end

    assert_equal 1, game_player.run(program)[:ran], "it starts holding the name it was declared with"
  end

  def test_setting_a_name_changes_which_routine_runs
    program = program_with do
      screen :bitmap
      ran = 0
      mode = var :mode, :title
      b = self
      b.func(:title) { ran = 1 }
      b.func(:playing) { ran = 2 }
      game_loop do
        b.call mode
        mode = :playing
      end
    end

    assert_equal 2, game_player.run(program)[:ran]
  end

  # A name reads the same way in a test as it does in an assignment.
  def test_a_name_can_be_compared_against
    program = program_with do
      screen :bitmap
      saw = 0
      mode = var :mode, :title
      b = self
      b.func(:title) { b.halt }
      game_loop do
        saw = 1 if mode == :title
        saw = 2 if mode != :title
        b.halt
      end
    end

    assert_equal 1, game_player.run(program)[:saw]
  end

  # The ordering case. A state can be reached only from inside another routine — :over is named
  # nowhere but in the body of :playing, and a routine's body is built at the end of the build.
  # So the set of names a variable holds is not complete where the `call` is written, and the
  # list of routines it picks from has to be gathered after everything is built.
  def test_a_name_first_used_inside_a_routine_is_still_one_of_them
    program = program_with do
      screen :bitmap
      ran = 0
      mode = var :mode, :title
      b = self
      b.func(:title) { mode = :playing }
      b.func(:playing) { mode = :over }
      b.func(:over) { ran = 99 }
      game_loop { b.call mode }
    end

    assert_equal 99, game_player.run(program)[:ran],
                 "the game walked title -> playing -> over, and :over was reachable"
  end

  # --- one per instance ---

  # The case a pool wants: thirty guards, each in its own state, and one line inside `each`
  # running a different routine for every one of them.
  def test_each_pooled_instance_keeps_its_own_state
    program = compiled_program do
      screen :bitmap
      idled = 0
      chased = 0
      guards = pool :guard, x: 0, state: :idle, capacity: 8
      func(:idle) { idled += 1 }
      func(:chase) { chased += 1 }
      guards.spawn(x: 0)                  # takes the state it was declared with
      guards.spawn(x: 1, state: :chase)   # ...and this one is given another
      guards.spawn(x: 2, state: :chase)
      game_loop do
        guards.each { |g| call g.state }
        halt
      end
    end
    interpreted = game_player.run(program)

    assert_equal 1, interpreted[:idled]
    assert_equal 2, interpreted[:chased]
  end

  def test_an_instance_can_change_its_own_state
    program = compiled_program do
      screen :bitmap
      chased = 0
      guards = pool :guard, x: 0, state: :idle, capacity: 8
      func(:idle) { nil }
      func(:chase) { chased += 1 }
      guards.spawn(x: 0)
      game_loop do
        guards.each do |g|
          g.state = :chase if g.state == :idle
          call g.state
        end
      end
    end

    assert_operator game_player.run(program)[:chased], :>, 0
  end

  # --- and the console agrees ---

  def test_both_backends_run_the_routine_the_name_picked
    program = program_with do
      screen :bitmap
      clear_screen :black
      mode = var :mode, :title
      b = self
      b.func(:title) { b.fill_rect 10, 10, 40, 40, :red }
      b.func(:playing) { b.fill_rect 100, 10, 40, 40, :green }
      b.func(:over) { b.fill_rect 190, 10, 40, 40, :blue }
      game_loop do
        b.call mode
        mode = :playing
      end
    end

    assert_backends_agree(program, frames: 3)
  end

  # --- what it refuses ---

  def test_a_variable_that_holds_numbers_cannot_name_a_routine
    err = assert_raises(ArgumentError) do
      program_with do
        screen :bitmap
        count = 0
        game_loop do
          count += 1
          call count
        end
      end
    end

    assert_match(/holds numbers, not names/, err.message)
    assert_match(/number:/, err.message, "and it says what to write instead")
  end

  def test_a_name_with_no_routine_of_its_own_stops_the_game
    program = program_with do
      screen :bitmap
      mode = :title
      ran = 0
      func(:title) { ran = 1 }
      game_loop do
        call mode
        mode = :paused # a state, but nothing to run for it
      end
    end

    err = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 4) }

    assert_match(/names no routine/, err.message)
  end

  # --- a name that picks a SCENE ---
  #
  # `call mode` over names that are scenes is the same thing as a `case` calling them: each
  # scene owns what it declares — its tiled text, its sprites, its scenery — and shows it only
  # while it runs.

  # A name that is both a scene and a routine leaves `call` not knowing which to run.
  def test_a_name_that_is_a_scene_and_a_routine_is_refused
    err = assert_raises(ArgumentError) do
      program_with do
        screen :bitmap
        mode = var :mode, :title
        b = self
        b.scene(:title) { b.halt }
        b.func(:title) { b.halt }
        game_loop { b.call mode }
      end
    end

    assert_match(/:title is both a scene and a func/, err.message)
  end

  # A variable whose names are partly scenes and partly funcs would make `call` pick a screen
  # for some values and run a routine for others, so it is refused, naming which are which.
  def test_names_that_mix_scenes_and_routines_run_each_as_what_it_is
    program = program_with do
      screen :bitmap
      mode = :title
      ran_func = 0
      scene(:title) { mode = :tick }
      func(:tick) { ran_func = 1 }
      game_loop { call mode }
    end

    assert_equal 1, game_player.run(program, frames: 4)[:ran_func]
  end

  # The same mix said where the game loop reads it, before any routine's body is built.
  def test_names_that_mix_scenes_and_routines_run_each_wherever_the_func_is_named
    program = program_with do
      screen :bitmap
      mode = :title
      ran_func = 0
      scene(:title) { halt }
      func(:tick) { ran_func = 1 }
      game_loop do
        mode = :tick if ran_func == 0
        call mode
      end
    end

    assert_equal 1, game_player.run(program, frames: 4)[:ran_func]
  end

  # The mix the other way round: the variable starts on a func, and a scene's name is set
  # only inside that func's body, so it is first seen after the build looked for scenes.
  def test_a_scene_set_only_inside_a_routine_beside_funcs_runs
    program = program_with do
      screen :bitmap
      mode = :tick
      reached = 0
      func(:tick) { mode = :title }
      scene(:title) { reached = 1 }
      game_loop { call mode }
    end

    assert_equal 1, game_player.run(program, frames: 4)[:reached]
  end

  # Names that are no routine at all, beside scenes, are named as missing, along with any func.
  def test_names_beside_scenes_that_name_nothing_stop_the_game
    program = program_with do
      screen :bitmap
      mode = :title
      scene(:title) { mode = :walk }
      func(:tick) { mode = :title }
      game_loop { call mode }
    end

    err = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 4) }

    assert_match(/names no routine/, err.message)
  end

  def test_a_value_and_a_number_together_are_refused
    err = assert_raises(ArgumentError) do
      program_with do
        screen :bitmap
        mode = var :mode, :title
        b = self
        b.func(:title) { b.halt }
        game_loop { b.call mode, number: 0 }
      end
    end

    assert_match(/already says which routine/, err.message)
  end

  # The number that stands for a name is never written into a line, so a verb names the variable.
  def test_a_name_given_where_a_written_number_goes_names_the_variable
    err = assert_raises(ArgumentError) do
      program_with do
        screen :bitmap
        mode = var :mode, :title
        b = self
        game_loop { b.after(mode, :frames) { b.halt } }
      end
    end

    assert_match(/You gave the variable `mode`/, err.message)
  end

  # A name is not a number: nothing in the program says which number a name got, and nothing
  # needs to. What this pins is that the two never leak into each other — a game that writes
  # `mode = :playing` and one that never mentions a number behave the same whichever order
  # the names happened to be numbered in.
  def test_the_numbering_is_the_framework_s_own_business
    ran_first = game_player.run(states_in_order(%i[title playing over]))[:ran]
    ran_last = game_player.run(states_in_order(%i[over playing title]))[:ran]

    assert_equal 2, ran_first, "whichever order the names were first seen in"
    assert_equal 2, ran_last
  end

  private

  # A game that declares its states in +order+ and then plays :playing, whose routine sets
  # :ran to 2. Which numbers the names got depends on the order; what runs does not.
  def states_in_order(order)
    program_with do
      screen :bitmap
      ran = 0
      mode = var :mode, order.first
      b = self
      b.func(:title) { ran = 1 }
      b.func(:playing) { ran = 2 }
      b.func(:over) { ran = 3 }
      game_loop do
        order.each { |state| ran += 0 if mode == state } # names them, changes nothing
        mode = :playing
        b.call mode
        b.halt
      end
    end
  end
end
