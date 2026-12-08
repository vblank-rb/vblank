# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A point whose fields game code changes.
RowPoint = Struct.new(:x, :y)

# A door that a method opens and another asks about.
class RowDoor
  def initialize = @open = false
  def open! = @open = true
  def opened? = @open
end

# A part whose number game code changes.
class RowCounter
  attr_reader :n

  def initialize = @n = 0
  def bump = @n += 1
end

# A part holding another, made each pass.
class RowKeeper
  def initialize = @inner = RowCounter.new
  def bump = @inner.bump
end

# Two classes sharing a writer's name.
class RowDial
  attr_accessor :level

  def initialize = @level = 0
end

class RowGauge
  attr_accessor :level

  def initialize = @level = 0
end

# A method that changes its own argument.
class RowMedic
  def heal(amount) = amount + 5
end

# A place holding one number.
class RowCursor
  attr_accessor :at

  def initialize(at) = @at = at
end

# A part that fills an Array when it is made.
class RowFlock
  def initialize
    @dots = []
    3.times { |at| @dots << at }
  end

  def total = @dots.sum
end

# The rows of the design's appendix (docs/plain-ruby-compiler.md, "PLAIN_RUBY.md's 94 cases on the
# compiler") for numbers, tests, loops, methods, Structs and parts, each one a case held to Ruby's own answers
# (RubyAnswers): the row's own words name its test. A row Ruby answers is `agrees`; a row whose answer is a
# stop where the line runs is `stops`; and a row the compiler does not build yet is `refused` in plain words.
class TestDesignAppendix < Minitest::Test
  include RubyAnswers

  # --- Numbers and tests ---

  # A name that started as true holds one kind of value; the tagged value that would hold two is not built yet.
  def test_a_flag_given_a_number
    refused("alive = hp when alive started true", /true or false/i, on: :compiled) do
      alive = true
      hp = 3
      game_loop do
        hp -= 1
        alive = hp
      end
    end
  end

  # --- Loops and leaving a block ---

  def test_next_out_of_the_game_loop_under_a_game_test
    agrees("next if hp > 2", reads: %i[hp seen], passes: 6, on: COMPILER) do
      hp = 5
      seen = 0
      game_loop do
        hp -= 1
        next if hp > 2

        seen += 1
      end
    end
  end

  def test_break_on_a_game_test_in_times
    agrees("3.times { break if hp > i }", reads: %i[hp total], passes: 5, on: COMPILER) do
      hp = 4
      total = 0
      game_loop do
        hp -= 1
        3.times do |i|
          break if hp > i

          total += 1
        end
      end
    end
  end

  # --- Methods, Structs and parts ---

  def test_an_instance_variable_set_in_a_method_and_tested_elsewhere
    agrees("@open set in a method, tested elsewhere", reads: %i[k m], passes: 6, on: COMPILER) do
      door = RowDoor.new
      k = m = 0
      game_loop do
        k += 1
        door.open! if k > 3
        m += 1 if door.opened?
      end
    end
  end

  # The line is a stop where Ruby's own error is, since nothing gave @point a value before the loop's first line ran.
  def test_an_instance_variable_only_a_func_sets_stops_where_ruby_does
    stops("@point only a func sets", /undefined method 'x' for nil/, passes: 3, on: COMPILER) do
      k = m = 0
      func(:place) { @point = RowPoint.new(5, 5) }
      game_loop do
        k += 1
        m = @point.x
        call :place
      end
    end
  end

  def test_a_struct_made_under_a_test_and_used_after
    agrees("point = RowPoint.new under an if, used after", reads: %i[hp m], passes: 4, on: COMPILER) do
      hp = 9
      m = 0
      game_loop do
        hp -= 1
        point = RowPoint.new(5, 5) if hp > 1
        m += point.x
      end
    end
  end

  def test_a_struct_made_under_a_test_and_kept_for_a_later_pass
    agrees("@point = RowPoint.new under an if, used on later passes", reads: %i[k m], passes: 6, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        @point = RowPoint.new(k, 5) if k.odd?
        m = @point.x
      end
    end
  end

  def test_a_part_made_in_the_game_loop
    agrees("Counter.new in the game loop", reads: %i[shown], passes: 4, on: COMPILER) do
      shown = 0
      game_loop do
        counter = RowCounter.new
        counter.bump
        shown += counter.n
      end
    end
  end

  def test_a_struct_given_a_new_one_after_it_was_read
    agrees("@point = RowPoint.new after a read", reads: %i[shown], passes: 8, on: COMPILER) do
      shown = 0
      @point = RowPoint.new(1, 1)
      game_loop do
        @point.x += 1
        shown = @point.x
        @point = RowPoint.new(1, 1) if @point.x > 3
      end
    end
  end

  # --- Reaching outside the game ---

  def test_eval_in_game_code
    refused("eval(\"1\")", /eval/, on: :compiled) do
      hp = 3
      game_loop do
        hp -= 1
        eval("1")
      end
    end
  end

  def test_a_library_in_game_code
    refused("JSON.parse in game code", /JSON/, on: :compiled) do
      hp = 3
      game_loop do
        hp -= 1
        hp = JSON.parse("[1]").first
      end
    end
  end

  # --- Builds, but surprises you ---

  def test_if_on_a_number
    agrees("if hp, with hp 0", reads: %i[hp seen], passes: 4, on: COMPILER) do
      hp = 2
      seen = 0
      game_loop do
        hp -= 1
        seen += 1 if hp
      end
    end
  end

  def test_division_of_a_negative_number
    agrees("x / 2 and x % 2 on a negative number", reads: %i[x half rest], passes: 5, on: COMPILER) do
      x = -4
      half = rest = 0
      game_loop do
        x -= 1
        half = x / 2
        rest = x % 2
      end
    end
  end

  def test_a_writer_name_changing_two_classes
    agrees("dial.level += 3 beside a gauge's level=", reads: %i[a b], passes: 4, on: COMPILER) do
      dial = RowDial.new
      gauge = RowGauge.new
      a = b = 0
      game_loop do
        dial.level += 3
        gauge.level = 7
        a = dial.level
        b = gauge.level
      end
    end
  end

  def test_a_count_first_set_in_the_game_loop
    agrees("this_pass = 0 inside game_loop", reads: %i[total], passes: 4, on: COMPILER) do
      total = 0
      game_loop do
        this_pass = 0
        this_pass += 1
        total += this_pass
      end
    end
  end

  def test_a_methods_argument_changed_inside_it
    agrees("medic.heal(hp) alone, then hp = medic.heal(hp)", reads: %i[hp healed], passes: 4, on: COMPILER) do
      medic = RowMedic.new
      hp = 3
      healed = 0
      game_loop do
        hp += 1
        medic.heal(hp)
        healed = medic.heal(hp)
      end
    end
  end

  def test_an_instance_variable_the_game_never_changes
    agrees("@fixed read, @moving changed", reads: %i[a b], passes: 4, on: COMPILER) do
      @fixed = 5
      @moving = 0
      a = b = 0
      game_loop do
        @moving += 1
        a = @fixed
        b = @moving
      end
    end
  end

  def test_a_part_kept_in_a_part_made_every_pass
    agrees("keeper = RowKeeper.new each pass", reads: %i[shown], passes: 4, on: COMPILER) do
      shown = 0
      game_loop do
        keeper = RowKeeper.new
        shown += keeper.bump
      end
    end
  end

  def test_a_kept_part_s_initialize_runs_once
    agrees("@counter ||= RowCounter.new", reads: %i[shown], passes: 4, on: COMPILER) do
      shown = 0
      game_loop do
        counter = (@counter ||= RowCounter.new)
        counter.bump
        shown = counter.n
      end
    end
  end

  def test_a_handed_number_given_another_to_change_its_owner
    agrees("marker = RowCursor.new(cursor.at); marker.at += 5", reads: %i[a b], passes: 4, on: COMPILER) do
      cursor = RowCursor.new(0)
      a = b = 0
      game_loop do
        cursor.at += 1
        marker = RowCursor.new(cursor.at)
        marker.at += 5
        a = cursor.at
        b = marker.at
      end
    end
  end

  def test_a_counting_loop
    agrees("3.times { total += hp }", reads: %i[hp total], passes: 4, on: COMPILER) do
      hp = 1
      total = 0
      game_loop do
        hp += 1
        3.times { total += hp }
      end
    end
  end

  def test_a_number_copied_into_a_field_far_from_where_it_is_read
    agrees("box.x = hp, read two methods away", reads: %i[hp shown], passes: 4, on: COMPILER) do
      hp = 1
      shown = 0
      box = RowCursor.new(0)
      game_loop do
        hp += 1
        box.at = hp
        shown = box.at
      end
    end
  end

  def test_an_array_filled_in_a_kept_part_s_initialize
    agrees("@flock ||= RowFlock.new, its Array filled in initialize", reads: %i[shown], passes: 4, on: COMPILER) do
      shown = 0
      game_loop do
        flock = (@flock ||= RowFlock.new)
        shown += flock.total
      end
    end
  end
  # Ruby's loop never stops, so the game is refused with the teaching line.
  def test_while_on_a_bare_number
    refused("while left", /every number is true/i, on: :compiled) do
      left = 3
      game_loop { left -= 1 while left }
    end
  end

  # The same loop with a `break` under a game test in it is Ruby's too: it ends where the `break` does.
  def test_while_on_a_bare_number_that_a_break_leaves
    agrees("while left ... break if left < k", reads: %i[left k], passes: 4, on: COMPILER) do
      left = 3
      k = 0
      game_loop do
        k += 1
        while left
          left -= 1
          break if left < k
        end
      end
    end
  end
end
