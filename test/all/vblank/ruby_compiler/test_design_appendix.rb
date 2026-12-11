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

# Things a part's Array holds.
RowDot = Struct.new(:x, :y)
RowSpot = Data.define(:x, :y)
RowSpark = Struct.new(:x, :y)

# A Struct ordered by its fields added together, which a sort cannot read as one field.
RowSummed = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = (x + y) <=> (other.x + other.y)
end

# A Struct ordered by its y.
RowOrdered = Struct.new(:x, :y) do
  include Comparable

  def <=>(other) = y <=> other.y
end

# Two classes answering the same names.
RowBat = Struct.new(:x)
RowRat = Struct.new(:x)

# A part with an Array readers reach.
class RowOpenFlock
  attr_reader :dots

  def initialize = @dots = Array.new(capacity: 8)
end

# A part whose class is opened again below.
class RowReopened
  def initialize = @dots = Array.new(capacity: 8)
end

class RowReopened
  def add(at) = @dots << RowDot.new(at, 0)

  def total
    sum = 0
    @dots.each { |dot| sum += dot.x }
    sum
  end
end

# A part adding up its Array in a lambda handed to `each` with `&`.
class RowSummer
  def initialize = @counts = [0, 0, 0]
  def bump = @counts[1] += 1

  def total
    sum = 0
    add = ->(count) { sum += count }
    @counts.each(&add)
    sum
  end
end

# A part with an Array of numbers, read through a reader and changed by a method.
class RowTally
  attr_reader :counts

  def initialize(counts = [0, 0, 0]) = @counts = counts
  def bump(at) = @counts[at] += 1
end

# A part that adds to the Array it was given.
class RowAdder
  def initialize(list, step)
    @list = list
    @step = step
  end

  def add = @list[0] += @step
end

# A part with an Array of Symbols that a method changes.
class RowNames
  def initialize = @used = %i[free free free]
  def use(at) = @used[at] = :taken
  def taken = @used.count(:taken)
end

# A part whose routine takes a place of the Array it is given.
class RowTaker
  def take(sparks) = sparks.shift
end

# A table of records a game reads at a number it works out.
RowCell = Data.define(:a, :b)

# The rows of the design's appendix (docs/plain-ruby-compiler/appendix-94-cases.md, "PLAIN_RUBY.md's
# 94 cases on the compiler") for numbers, tests, loops, methods, Structs and parts, each one a case
# held to Ruby's own answers (RubyAnswers): the row's own words name its test. A row Ruby answers is
# `agrees`; a row whose answer is a stop where the line runs is `stops`; and a row the compiler does
# not build yet is `refused` in plain words.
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

  # The same loop written before the game loop runs in setup as plain Ruby: it is refused too, and
  # the build does not go round for ever.
  def test_while_on_a_bare_number_in_setup
    worker = Thread.new do
      refused("setup while n", /every number is true|never stops/i, on: :compiled) do
        n = 5
        n -= 1 while n
        game_loop { clear_screen :black }
      end
    end
    return if worker.join(20)

    worker.kill
    flunk "the build was still going after 20 seconds"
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
  # --- Rows the compiler refuses in words ---
  #
  # Each is outside the short list the epic allows in per-frame code, or waits on a piece nobody builds yet; the words
  # name the line and say why. The appendix says what each waits on.

  # A place that is a number on one line and true or false on another is the tagged value (P8), which stays refused.
  def test_nonzero_as_a_number
    refused("lives.nonzero? || 1", /true or false on some passes and whole numbers on others/, on: :compiled) do
      lives = 2
      shown = 0
      game_loop do
        lives -= 1
        shown = lives.nonzero? || 1
      end
    end
  end

  # A line that works out a number and keeps nothing is refused by the same check as on the old front end, with its words.
  def test_a_number_worked_out_and_not_kept
    refused("hp + 1 on its own line", /worked out a number and then did nothing with it/, on: :compiled) do
      hp = 3
      game_loop do
        hp -= 1
        hp + 1 # rubocop:disable Lint/Void -- the case
      end
    end
  end

  # What a line with no `else` gives when its test fails is nil, which a place that held a number now holds.
  def test_if_with_no_else_as_a_value
    agrees("x = if hp > 1 then 5 end", reads: %i[hp m], passes: 4, on: COMPILER) do
      hp = 4
      shown = 0
      m = 0
      game_loop do
        hp -= 1
        shown = (5 if hp > 1)
        m += shown ? shown : 100
      end
    end
  end

  def test_a_class_pattern_on_a_number
    agrees("case hp in Integer => n", reads: %i[shown], passes: 4, on: COMPILER) do
      hp = 4
      shown = 0
      game_loop do
        hp -= 1
        case hp
        in Integer => n if n > 2 then shown = 10 + n
        in Integer => n then shown = n
        end
      end
    end
  end

  def test_fdiv_on_a_game_number
    refused("hp.fdiv(2)", /`fdiv`/, on: :compiled) do
      hp = 3
      ratio = 0.0
      game_loop do
        hp += 1
        ratio = hp.fdiv(2)
      end
    end
  end

  def test_a_power_the_game_works_out
    refused("2**level", /power/, on: :compiled) do
      level = 1
      points = 0
      game_loop do
        level += 1
        points = 2**level
      end
    end
  end

  def test_round_with_digits_on_a_fraction
    refused("speed.round(1)", /`round`/, on: :compiled) do
      speed = 0.5
      shown = 0.0
      game_loop do
        speed += 0.5
        shown = speed.round(1)
      end
    end
  end

  def test_other_integer_methods
    refused("hp.gcd(4)", /`gcd`/, on: :compiled) do
      hp = 3
      g = 0
      game_loop do
        hp += 1
        g = hp.gcd(4)
      end
    end
  end

  # A routine named by text with a number in it waits for played text (gba-0fzvl.42).
  def test_a_routine_named_by_a_game_number
    refused("call :\"level\#{level}\"", /String with an Integer the game works out/, on: :compiled) do
      level = 0
      total = 0
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        level = level % 2 + 1
        call :"level#{level}"
      end
    end
  end

  def test_step_with_a_game_number_as_the_step
    refused("0.step(10, by)", /step/, on: :compiled) do
      by = 1
      total = 0
      game_loop do
        by += 1
        0.step(10, by) { |i| total += i }
      end
    end
  end

  def test_break_with_a_value_in_a_loop
    refused("found = while ... break 5", /`break` with a value/, on: :compiled) do
      at = 0
      found = 0
      game_loop do
        at = 0
        found = while at < 10
          at += 1
          break 5 if at > 3
        end
      end
    end
  end

  def test_a_frozen_struct_of_game_numbers
    refused("RowPoint.new(hp, 0).freeze", /`freeze`/, on: :compiled) do
      hp = 0
      shown = 0
      game_loop do
        hp += 1
        point = RowPoint.new(hp, 0).freeze
        shown = point.x
      end
    end
  end

  def test_instance_variable_get
    refused("instance_variable_get(:@hp)", /`instance_variable_get`/, on: :compiled) do
      @hp = 9
      shown = 0
      game_loop do
        @hp -= 1
        shown = instance_variable_get(:@hp) # rubocop:disable VBlank/ReachAround -- the case
      end
    end
  end
  # --- Structs and parts in Arrays ---

  def test_two_things_kept_in_one_name_with_or_equals
    agrees("@enemy ||= RowBat under a test, @enemy ||= RowRat", reads: %i[k m], passes: 6, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        @enemy ||= RowBat.new(1) if k > 2
        @enemy ||= RowRat.new(2)
        @enemy.x += 1
        m = @enemy.x
      end
    end
  end

  def test_an_array_filled_from_outside_its_class
    agrees("flock.dots << RowDot.new(...) from outside the class", reads: %i[k m], passes: 6, on: COMPILER) do
      flock = RowOpenFlock.new
      k = m = 0
      game_loop do
        k += 1
        flock.dots << RowDot.new(k, 0) if k.odd?
        m = 0
        flock.dots.each { |dot| m += dot.x }
      end
    end
  end

  def test_an_array_filled_from_a_reopened_class
    agrees("a method of a reopened class adds to @dots", reads: %i[k m], passes: 5, on: COMPILER) do
      flock = RowReopened.new
      k = m = 0
      game_loop do
        k += 1
        flock.add(k) if k.odd?
        m = flock.total
      end
    end
  end

  # A part made above the game block keeps its Array as Ruby made it, and its numbers change as game code changes them.
  # Each play gets a part of its own, since Ruby's play would change the one the game starts from.
  def test_a_part_made_above_the_game_changing_its_array
    game = proc do |tallies|
      proc do
        at = m = 0
        game_loop do
          at = (at + 1) % 3
          tallies.bump(at)
          m = tallies.counts[0] + tallies.counts[1] * 10
        end
      end
    end
    ruby = ruby_answers(4, %i[m], &game.call(VBlank::Builder::Session.running_as_plain_ruby { RowTally.new }))
    program = built_program(:compiled, &game.call(VBlank::Builder::Session.running_as_plain_ruby { RowTally.new }))

    assert_equal ruby[:m], game_player.run(program, frames: 4)[:m]
  end

  def test_a_lambda_summing_a_local_over_an_array
    agrees("add = ->(c) { sum += c }; @counts.each(&add)", reads: %i[m], passes: 4, on: COMPILER) do
      summer = RowSummer.new
      m = 0
      game_loop do
        summer.bump
        m = summer.total
      end
    end
  end

  def test_a_part_s_array_read_then_changed_through_its_reader
    agrees("tally.counts[0] read, then tally.counts[at] += 1", reads: %i[at m], passes: 6, on: COMPILER) do
      tally = RowTally.new
      at = m = 0
      game_loop do
        m = tally.counts[0]
        at = (at + 1) % 3
        tally.counts[at] += 1
      end
    end
  end

  def test_a_local_given_to_a_part_read_after_the_part_changes_it
    agrees("src given to RowTally, src[1] and tally.counts[1]", reads: %i[a b], passes: 4, on: COMPILER) do
      src = [0, 0, 0]
      tally = RowTally.new(src)
      a = b = 0
      game_loop do
        tally.bump(1)
        a = src[1]
        b = tally.counts[1]
      end
    end
  end

  def test_one_array_given_to_two_parts_that_both_change_it
    agrees("two RowAdder parts on one Array", reads: %i[m], passes: 4, on: COMPILER) do
      list = [0]
      one = RowAdder.new(list, 1)
      two = RowAdder.new(list, 10)
      m = 0
      game_loop do
        one.add
        two.add
        m = list[0]
      end
    end
  end

  def test_a_part_s_array_of_names_changed_in_game_code
    agrees("@used[at] = :taken", reads: %i[at m], passes: 5, on: COMPILER) do
      names = RowNames.new
      at = m = 0
      game_loop do
        names.use(at) if at < 3
        m = names.taken
        at += 1
      end
    end
  end

  def test_an_array_of_data_that_game_code_grows
    agrees("spots << RowSpot.new(k, 2); spots.each { total += s.x }", reads: %i[k total], passes: 5, on: COMPILER) do
      spots = [RowSpot.new(1, 2)]
      k = total = 0
      game_loop do
        k += 1
        spots << RowSpot.new(k, 2) if spots.size < 4
        total = 0
        spots.each { |spot| total += spot.x }
      end
    end
  end

  def test_a_data_object_read_as_it
    agrees("spots.each { total += it.x }", reads: %i[total], passes: 4, on: COMPILER) do
      spots = [RowSpot.new(1, 2), RowSpot.new(3, 4)]
      k = total = 0
      game_loop do
        k += 1
        total = 0
        spots.each { total += it.x + k }
      end
    end
  end

  def test_min_by_on_an_array_of_structs
    agrees("sparks.min_by { |s| s.y }", reads: %i[m], passes: 5, on: COMPILER) do
      sparks = [RowSpark.new(5, 8), RowSpark.new(6, 3)]
      k = m = 0
      game_loop do
        k += 1
        sparks << RowSpark.new(k, 9 - k) if sparks.size < 4
        m = sparks.min_by { |spark| spark.y }.x
      end
    end
  end

  def test_sorting_an_array_of_structs_inside_a_walk_of_it
    agrees("sparks.each { s.y += 1; sparks.sort_by! { |t| t.y } }", reads: %i[m], passes: 3, on: COMPILER) do
      sparks = [RowSpark.new(1, 5), RowSpark.new(2, 3), RowSpark.new(3, 4)]
      m = 0
      game_loop do
        sparks.each do |spark|
          spark.y += 1
          sparks.sort_by! { |other| other.y }
        end
        m = 0
        sparks.each { |spark| m = m * 100 + spark.x * 10 + spark.y }
      end
    end
  end

  def test_a_less_than_order_that_adds_fields
    agrees("sparks.sort! with a <=> that adds fields", reads: %i[sparks], passes: 3) do
      sparks = [RowSummed.new(5, 1), RowSummed.new(1, 2), RowSummed.new(2, 6)]
      k = 0
      game_loop do
        k += 1
        sparks[0].x += k
        sparks.sort!
      end
    end
  end

  # Ruby stops where the line runs, with an ArgumentError; the build says so before the game plays.
  def test_sort_on_structs_with_no_order
    refused("sparks.sort! on RowSpark", /`sort!`/, on: :compiled) do
      sparks = [RowSpark.new(5, 1), RowSpark.new(1, 2)]
      game_loop { sparks.sort! }
    end
  end

  def test_shift_then_push_in_one_walk
    agrees("sparks.each { shift; << }", reads: %i[m], passes: 4, on: COMPILER) do
      sparks = [RowSpark.new(1, 9), RowSpark.new(2, 1), RowSpark.new(3, 9)]
      k = m = 0
      game_loop do
        k += 1
        sparks.each do |spark|
          sparks.shift if spark.y > 5 && sparks.size > 1
          sparks << RowSpark.new(k, 9) if sparks.size < 4
        end
        m = 0
        sparks.each { |spark| m = m * 100 + spark.x * 10 + spark.y }
      end
    end
  end

  def test_a_push_in_a_walk_where_a_called_routine_took_a_place
    agrees("sparks.each { taker.take(sparks); << }", reads: %i[m], passes: 4, on: COMPILER) do
      taker = RowTaker.new
      sparks = [RowSpark.new(1, 9), RowSpark.new(2, 1), RowSpark.new(3, 9)]
      k = m = 0
      game_loop do
        k += 1
        sparks.each do |spark|
          taker.take(sparks) if spark.y > 5 && sparks.size > 1
          sparks << RowSpark.new(k, 9) if sparks.size < 4
        end
        m = 0
        sparks.each { |spark| m = m * 100 + spark.x * 10 + spark.y }
      end
    end
  end

  def test_clamp_between_two_things
    agrees("s.clamp(low, high) on Comparable Structs", reads: %i[m], passes: 3) do
      low = RowOrdered.new(0, 2)
      high = RowOrdered.new(0, 5)
      spark = RowOrdered.new(1, 0)
      m = 0
      game_loop do
        spark.y += 2
        m += spark.clamp(low, high).y
      end
    end
  end
  # Setup is real Ruby, so a setup loop that never ends hangs the build as Ruby would. A thread says
  # where it is, and the build goes on until the person stops it. (A name holding a number is
  # refused as the loop starts; one holding `true` is Ruby's own endless loop.)
  def test_a_setup_loop_that_never_ends_says_where
    said = StringIO.new
    logger = VBlank.logger
    VBlank.logger = VBlank::Logger.new(said, level: :warn)
    worker = nil
    VBlank::RubyCompiler::SetupNotice.every(0.1) do
      worker = Thread.new do
        built_program(:compiled) do
          n = 5
          going = true
          n -= 1 while going
          game_loop { n += 1 }
        end
      end
      200.times do
        break if said.string.include?("n -= 1 while going")

        sleep 0.05
      end
    end
    worker.kill
    worker.join

    assert_match(/Still building after \d+ s, at test_design_appendix\.rb:\d+ \(n -= 1 while going\)/, said.string)
  ensure
    VBlank.logger = logger
  end
  # --- What the games write today (gba-0fzvl.21's checks) ---

  def test_a_frozen_array_of_flags_read_at_a_game_number
    agrees("flags[k & 3] and flags[k % 4] == false", reads: %i[k m], passes: 8, on: COMPILER) do
      flags = [true, false, false, true].freeze
      k = m = 0
      game_loop do
        k += 1
        m += 1 if flags[k & 3]
        m += 10 if flags[k % 4] == false
      end
    end
  end

  def test_a_frozen_array_of_data_read_at_a_worked_out_index
    agrees("table[k % 3].a + table[(k + 1) % 3].b", reads: %i[k m], passes: 6, on: COMPILER) do
      table = [RowCell.new(1, 2), RowCell.new(3, 4), RowCell.new(5, 6)].freeze
      k = m = 0
      game_loop do
        k += 1
        m += table[k % 3].a + table[(k + 1) % 3].b
      end
    end
  end

  def test_a_frozen_hash_of_numbers_read_at_a_worked_out_key
    agrees("hash[k % 3 + 1]", reads: %i[k m], passes: 6, on: COMPILER) do
      hash = { 1 => 10, 2 => 20, 3 => 30 }.freeze
      k = m = 0
      game_loop do
        k += 1
        m += hash[k % 3 + 1]
      end
    end
  end

  def test_a_frozen_hash_of_data_read_at_a_worked_out_key
    agrees("hash[k % 3 + 1].b", reads: %i[k m], passes: 6, on: COMPILER) do
      hash = { 1 => RowCell.new(1, 2), 2 => RowCell.new(3, 4), 3 => RowCell.new(5, 6) }.freeze
      k = m = 0
      game_loop do
        k += 1
        m += hash[k % 3 + 1].b
      end
    end
  end

  # A number set above the game block and changed inside it: each play starts from the number Ruby's own play found.
  def test_a_number_set_above_the_game_and_changed_inside
    score = 0
    game = proc do
      shown = 0
      game_loop do
        score += 1
        shown = score
      end
    end
    ruby = ruby_answers(4, %i[shown], &game)
    score = 0
    program = built_program(:compiled, &game)
    score = 0

    assert_equal ruby[:shown], game_player.run(program, frames: 4)[:shown]
  end
  # `holds:` is a setting of the old front end's Arrays; plain Ruby's Array.new has no such keyword.
  def test_an_array_given_a_vblank_keyword_that_plain_ruby_does_not_have
    refused("Array.new(capacity: 4, holds: :fraction)", /holds/, on: :compiled) do
      list = Array.new(capacity: 4, holds: :fraction)
      game_loop { list << 0.5 if list.size < 4 }
    end
  end
end
