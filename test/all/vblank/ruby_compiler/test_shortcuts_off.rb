# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that says what it is, for a place that holds one of two.
class AnswerShortLeft
  def worth = 1
  def bump(amount) = amount + 1
end

class AnswerShortRight
  def worth = 2
  def bump(amount) = amount + 20
end

# A part made once, whose number the game gives it.
class AnswerShortCounter
  def initialize(start) = @start = start

  attr_reader :start
end

# A part made as the game plays, which the game puts away as it goes.
class AnswerShortPoint
  def initialize(x, y)
    @x = x
    @y = y
  end

  attr_reader :x, :y

  def moved(by) = AnswerShortPoint.new(@x + by, @y)
end

# A part the game keeps and moves, whose one field changes after it is made.
class AnswerShortBall
  def initialize(x) = @x = x
  attr_reader :x

  def move(by) = @x += by
end

# One proof of one shortcut, answered wrongly on purpose, to see that the shortcut's switch makes the fault go away.
#
# The fault is in this test double and nowhere in the compiler: the compiler asks every proof through
# Shortcuts#proved, and this subclass answers the one named wrongly while the shortcut is on. The shipped code holds
# no fault and no hook for one.
class PlantedProof < VBlank::RubyCompiler::Shortcuts
  # +answer+ is what the proof of +name+ gives, whatever the block would have found.
  def initialize(name, answer, off: [])
    @name = name
    @answer = answer
    super(off)
  end

  def proved(name, &)
    return super unless name == @name

    enabled?(name) ? @answer : nil
  end
end

# The compiler's shortcuts (RubyCompiler::Shortcuts), and the way each is tested: a proof answered wrongly makes a game
# play otherwise than Ruby does (or stops its build), and turning the shortcut off makes it right again.
class TestShortcutsOff < Minitest::Test
  include RubyAnswers

  Shortcuts = VBlank::RubyCompiler::Shortcuts

  # What the game built with +shortcuts+ answers otherwise than Ruby does: the differences in words, or the words of the
  # build that refused it.
  private def differences_with(shortcuts, reads:, passes:, &game)
    ruby = ruby_answers_by_pass(passes, reads, &game)
    start = ruby_answers(0, reads, &game)
    differences_by_pass(built_program(:compiled, shortcuts: shortcuts, &game), ruby, start)
  rescue StandardError, VBlank::RubyCompiler::Making::ChangedAfterMade, VBlank::RubyCompiler::Making::NeedsRoom => e
    ["the game was refused: #{e.message.lines.first.strip}"]
  end

  # The shortcut +name+ with its proof answered +answer+: the game plays wrong, and with the shortcut off it is right.
  private def assert_planted_fault_goes_with_its_switch(name, answer, reads:, passes: 4, &game)
    assert_empty differences_with(Shortcuts::ALL_ON, reads: reads, passes: passes, &game), "#{name}: right with no fault"
    refute_empty differences_with(PlantedProof.new(name, answer), reads: reads, passes: passes, &game), "#{name}: the planted fault is seen"
    assert_empty differences_with(PlantedProof.new(name, answer, off: [name]), reads: reads, passes: passes, &game),
                 "#{name}: the fault goes with its switch"
    assert_empty differences_with(Shortcuts::ALL_OFF, reads: reads, passes: passes, &game), "#{name}: right with every shortcut off"
  end

  def test_a_test_on_a_known_value_is_decided_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:branches_not_taken, true, reads: %i[m], passes: 4) do
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 1 if k > 2
        m += 10 unless k > 2
        m += 100 if 3 > 2
        m += 1000 if 3 < 2
      end
    end
  end

  def test_a_divide_of_a_tested_number_is_plain_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:floors_of_nonnegatives, true, reads: %i[m], passes: 6) do
      a = -3
      m = 0
      game_loop do
        a -= 4
        # Ruby rounds -7 / 10 down to -1 and -15 / 10 to -2.
        m = a / 10
      end
    end
  end

  def test_a_place_in_range_by_its_tree_is_not_checked_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:place_checks, 1, reads: %i[m], passes: 5) do
      items = [10, 20, 30]
      k = 0
      m = 0
      game_loop do
        k += 1
        # A place below 0 counts from the end in Ruby.
        m = (m * 3) + items[k - 3]
      end
    end
  end

  def test_a_loops_number_is_taken_below_its_count_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:loop_places, 1, reads: %i[m], passes: 3) do
      items = [10, 20]
      m = 0
      game_loop do
        # The third round reads past the end, which is nil in Ruby.
        repeat(3) { |i| m += (items[i] || 7) }
      end
    end
  end

  def test_an_array_given_a_name_in_place_of_the_last_shares_its_row_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:replaced_arrays, true, reads: %i[m], passes: 5) do
      xs = Array.new(2) { |i| i + 1 }
      k = 0
      m = 0
      game_loop do
        k += 1
        # Each round reads the Array the name held, so the new one cannot be made in its row.
        xs = Array.new(2 + (k % 2)) { |i| xs[1 - (i % 2)] + i }
        m = (m * 7) + xs[0] + xs.size
      end
    end
  end

  def test_an_item_compared_with_a_variable_keeps_no_flag_for_nil_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:item_against_variable, 5, reads: %i[hits], passes: 12) do
      ys = [1, 2]
      fy = 0
      hits = 0
      k = 0
      game_loop do
        k += 1
        fy = k % 3
        # The third and fourth rounds read past the end, which is nil in Ruby, and nil is no number, 0 included.
        repeat(4) { |i| hits += 1 if ys[i] == fy }
      end
    end
  end

  # A push past the room of an Array stops the game, and the check is one the lines before it have not answered once the room
  # is more than the pushes made. The fault leaves the check out where it is needed, so the game plays on.
  def test_a_check_of_a_size_is_left_out_only_where_the_lines_before_answered_it_unless_the_shortcut_is_off
    game = proc do
      xs = Array.new(capacity: 2)
      b = 0
      game_loop do
        xs = Array.new(capacity: 2)
        xs.push 1
        xs.push 2
        xs.push 3
        b += xs.last
      end
    end
    assert stopped_by?(Shortcuts::ALL_ON, &game), "the game stops where the Array is full"
    refute stopped_by?(PlantedProof.new(:sizes_in_flow, true), &game), "the planted fault is seen"
    assert stopped_by?(PlantedProof.new(:sizes_in_flow, true, off: [:sizes_in_flow]), &game), "the fault goes with its switch"
    assert stopped_by?(Shortcuts::ALL_OFF, &game), "the game stops with every shortcut off"
  end

  # A byte cell holding 256 reads as 0, so the fraction divide by it must still stop with the pass on.
  def test_a_byte_cell_is_not_taken_to_hold_what_was_written_to_it
    game = proc do
      xs = Array.new(4, 0, width: :byte)
      b = 0.0
      f = 1.5
      game_loop do
        xs[0] = 256
        b = f / xs[0]
      end
    end
    assert stopped_by?(Shortcuts::ALL_ON, &game), "the game stops where the cell reads 0"
    assert stopped_by?(Shortcuts::ALL_OFF, &game)
  end

  private def stopped_by?(shortcuts, &game)
    game_player.run(built_program(:compiled, shortcuts: shortcuts, &game), frames: 3)
    false
  rescue VBlank::IR::ProgramError
    true
  end

  # The interpreter keeps a table's entries whole whatever width it is given, so the width is read off the program.
  def test_a_table_entry_is_kept_narrow_unless_the_shortcut_is_off
    game = proc do
      items = [300, 5, 70_000]
      k = 0
      m = 0
      game_loop do
        k += 1
        m = items[k % 3] + k
      end
    end
    assert_empty tables_too_narrow(Shortcuts::ALL_ON, &game)
    refute_empty tables_too_narrow(PlantedProof.new(:narrow_tables, [:byte, false]), &game), "the planted fault is seen"
    assert_empty tables_too_narrow(PlantedProof.new(:narrow_tables, [:byte, false], off: [:narrow_tables]), &game), "the fault goes with its switch"
    assert_equal [:word], widths_of_tables(Shortcuts.without(:narrow_tables), &game).uniq
  end

  # The tables of the program that hold an entry that does not fit the table's width.
  private def tables_too_narrow(shortcuts, &game)
    built_program(:compiled, shortcuts: shortcuts, &game).walk.select { |node| node.kind == :table }.reject do |table|
      bits = VBlank::IR::Build::ELEMENT_BYTES.fetch(table.width) * 8
      low, high = table.signed ? [-(1 << (bits - 1)), (1 << (bits - 1)) - 1] : [0, (1 << bits) - 1]
      table.values.all? { |value| value.between?(low, high) }
    end
  end

  private def widths_of_tables(shortcuts, &game)
    built_program(:compiled, shortcuts: shortcuts, &game).walk.select { |node| node.kind == :table }.map(&:width)
  end

  def test_a_value_read_before_a_change_is_kept_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:copies_left_out, true, reads: %i[m x], passes: 3) do
      x = 0
      m = 0
      game_loop do
        m = x + (x += 1)
      end
    end
  end

  def test_a_value_tested_for_nil_is_not_tested_again_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:not_nil, true, reads: %i[m], passes: 5) do
      n = nil
      k = 0
      m = 0
      game_loop do
        k += 1
        n = 5 if k == 3
        n = nil if k == 5
        m = (m * 2) + (n || 7)
      end
    end
  end

  def test_one_of_several_parts_is_known_after_a_test_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:class_narrowing, true, reads: %i[m], passes: 6) do
      @left = AnswerShortLeft.new
      @right = AnswerShortRight.new
      @target = @left
      k = 0
      m = 0
      func(:flip) { @target = k.odd? ? @right : @left }
      game_loop do
        k += 1
        @target = @right if k.even?
        if @target.is_a?(AnswerShortLeft)
          m += @target.worth
          call :flip
          m += @target.worth * 100
        end
      end
    end
  end

  def test_a_once_that_reads_nothing_played_is_one_known_part_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:known_once_part, true, reads: %i[m], passes: 4) do
      k = 0
      m = 0
      game_loop do
        k += 1
        first = once { k + 100 }
        m += first
      end
    end
  end

  def test_an_array_no_line_changes_is_a_table_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:array_tables, true, reads: %i[m], passes: 6) do
      items = [1, 2, 3]
      k = 0
      m = 0
      game_loop do
        k += 1
        m = (m * 3) + items[k % 3]
        items[0] += 10 if k == 3
      end
    end
  end

  def test_a_row_is_taken_again_when_no_variable_holds_it_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:row_reuse, true, reads: %i[a b], passes: 40) do
      xs = [1]
      a = 0
      b = 0
      game_loop do
        a += 1
        old = xs
        (a % 5).times { |i| xs = [i, a] }
        b = (b + (xs[0] * 3) + old[0] + 1) % 1000
      end
    end
  end

  def test_an_object_made_as_the_game_plays_is_kept_by_value_unless_the_shortcut_is_off
    assert_planted_fault_goes_with_its_switch(:parts_by_value, true, reads: %i[m], passes: 8) do
      @ball = AnswerShortBall.new(10)
      k = 0
      m = 0
      game_loop do
        k += 1
        @ball.move(1)
        @ball = AnswerShortBall.new(k * 100) if k % 3 == 0
        m += @ball.x
      end
    end
  end

  def test_every_shortcut_that_can_be_turned_off_is_named_once_with_its_plain_form
    assert_equal Shortcuts::NAMES.uniq, Shortcuts::NAMES
    assert Shortcuts::LIST.all? { |each| each.proves.size > 10 && each.plain.size > 10 }
    assert_empty Shortcuts::NAMES & Shortcuts::NOT_SWITCHABLE.map(&:name)
  end

  def test_a_shortcut_that_does_not_exist_is_refused_by_name
    error = assert_raises(ArgumentError) { Shortcuts.without(:place_checkz) }
    assert_match(/place_checkz/, error.message)
  end

  def test_an_off_switch_never_runs_its_proof
    ran = false
    assert_nil Shortcuts.without(:not_nil).proved(:not_nil) { ran = true }
    refute ran
    assert Shortcuts::ALL_ON.proved?(:not_nil) { true }
  end
end
