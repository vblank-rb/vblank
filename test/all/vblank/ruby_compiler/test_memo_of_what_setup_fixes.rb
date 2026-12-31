# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "open3"
require "tmpdir"

# Ways a line of a once could be left unread, or a value taken for another one. The once is asked
# after two passes; the bulb's `lit` shows whether it brightened it while the game built.
module UnreadGames
  class Bulb
    attr_reader :lit

    def initialize = @lit = 1
    def brighten = @lit += 1
  end

  # A bulb that does nothing when asked to brighten.
  class Dud
    def brighten = 0
  end

  class Part
    def initialize(bulb)
      @bulb = bulb
      @spare = Bulb.new
      @empty = []
    end

    def ask = @x ||= work

    def array_then_two
      yield [1, @bulb]
      yield 2, nil
    end
  end

  class BreakGivesTheLoop < Part
    def work
      found = while true
                break @bulb
              end
      found&.brighten
      7
    end
  end

  class SliceIsNotAnItem < Part
    def work
      [nil, nil][0, 1]&.each { |_| @bulb.brighten }
      7
    end
  end

  class LineAfterABlockThatReturns < Part
    def work
      @empty.filter_map { |x| return x }.first
      @bulb.brighten
      7
    end
  end

  class SetterAnswers < Part
    def hold=(_bulb)
      Dud.new
    end

    def work
      got = (self.hold = @bulb)
      got&.brighten
      7
    end
  end

  class YieldsOfTwoLengths < Part
    def work
      array_then_two { |_, bulb| bulb&.brighten }
      7
    end
  end

  # Not a once: the walk of the game spreads one Array over a block's names.
  class OneArrayTakenApart < Part
    def ask
      array_then_two { |_, bulb| bulb&.brighten }
      7
    end
  end

  class ArgumentsThatGrow < Part
    def wrap(value, times) = times == 0 ? 1 : wrap([value], times - 1)
    def work = wrap(1, 3)
  end

  # A method entered again from inside itself adds to an Array that the call outside still takes
  # to hold what it held.
  class AddsToTheArrayItIsEnteredAgainWith < Part
    def gather(into, depth)
      into << @bulb
      return 1 if depth == 0

      inner = [Dud.new]
      gather(inner, depth - 1)
      inner.last.brighten
    end

    def work
      gather([], 1)
      7
    end
  end

  class EnteredAgainWithItsArraysSwapped < Part
    def fill(one, two, times) = times == 0 ? two << @bulb : fill(two, one, times - 1)

    def work
      list = [Dud.new]
      fill(list, [], 1)
      list.last.brighten
      7
    end
  end

  class Tree
    def initialize(left) = @left = left
    def total = @left ? @left.total + 1 : 1
  end

  # A method entered again with another object that setup made, or with another number.
  class RecursionOverWhatSetupMade < Part
    def initialize(bulb)
      super
      @tree = Tree.new(Tree.new(Tree.new(nil)))
      @depth = 3
    end

    def factorial(number) = number <= 1 ? 1 : number * factorial(number - 1)
    def work = (factorial(@depth) * 10) + @tree.total
  end

  # `quiet` and `played` are readers, so no line of the method that asks names a field.
  class SecondArgumentIsPlayed
    attr_reader :quiet, :played

    def initialize(quiet, played)
      @quiet = quiet
      @played = played
    end

    def lit_of(bulb) = bulb.lit
    def ask = @x ||= (lit_of(quiet) * 10) + lit_of(played)
  end
end

# A floor that looks up where it starts when it is first asked, from cells setup gave it, and the
# rooms beside it, whose answer the build can work out only while no field they can reach changes.
module FirstAnswerGames
  Start = Struct.new(:x, :y, :facing, keyword_init: true)
  FACINGS = { 1 => :north }.freeze

  module Cells
    def initialize(number) = @number = number

    def each_cell
      return enum_for(:each_cell) unless block_given?

      2.times { |y| 3.times { |x| yield x, y } }
    end

    def area(x) = x + @number
  end

  class Level
    include Cells

    def code(x, y) = y == 1 && x == 1 ? 1 : 0
    def start = @start ||= each_cell.filter_map { |x, y| FACINGS[code(x, y)]&.then { |f| Start.new(x: x + @number, y: y, facing: f) } }.first
    def exits = @exits ||= each_cell.select { |x, y| x == 2 && y.zero? }
    def worth = start.x + (exits.length * 100)
  end

  class OtherNameLevel
    include Cells

    def worth = @cache ||= each_cell.count { |x, _y| x == 1 }
  end

  # A method handed a block of the once's own.
  class BlockLevel
    include Cells

    def total
      sum = 0
      each_cell { |x, _y| sum += x }
      sum
    end

    def worth = @worth ||= total
  end

  # `to_enum` with an argument, and one value a yield.
  class CountingLevel
    include Cells

    def each_of(rows)
      return to_enum(:each_of, rows) unless block_given?

      rows.times { |y| yield y + @number }
    end

    def worth = @worth ||= each_of(4).map { |each| each * 2 }.sum
  end

  # The yield hands out a part that play changes, and the block asks it something.
  class Lamp
    attr_reader :lit

    def initialize = @lit = 1
    def light = @lit += 1
  end

  class AskingLevel
    include Cells

    def initialize(number)
      super
      @lamps = [Lamp.new, Lamp.new]
    end

    attr_reader :lamps

    def each_lamp
      return enum_for(:each_lamp) unless block_given?

      @lamps.each { |lamp| yield lamp }
    end

    def worth = @worth ||= each_lamp.map { |lamp| lamp.lit }.sum
  end

  class SteppingLevel
    include Cells

    def worth = @worth ||= each_cell.next.sum
  end

  class Walls
    attr_reader :walls

    def initialize = @walls = [1, 2]
  end

  class Floor
    attr_reader :level, :walls

    def initialize(level)
      @level = level
      @walls = Walls.new
    end
  end

  # Builds a collection of its own at each call, which the build works out while it builds.
  class Rooms
    def joined(floor) = floor.walls.walls.each_cons(1).map { |(wall)| [floor.level.area(wall), wall] }
  end

  class World
    attr_reader :sum, :floors

    def initialize(kind)
      @floors = Array.new(3) { |number| Floor.new(kind.new(number)) }
      @rooms = Rooms.new
      @number = 0
      @sum = 0
    end

    def begin_floor
      @floors.each_with_index { |floor, at| @sum += floor.level.worth if @number == at }
    end

    def join
      @floors.flat_map { |floor| @rooms.joined(floor) }.uniq.each { |near, far| @sum += near + far }
    end

    def move = @number = (@number + 1) % 3
  end
end

# One program for each way a right side can be taken for one answer when it is not. Each floor
# asks `ok` of what it keeps, so a method of the game's is part of every right side.
module Asking
  def ok(value) = block_given? ? 0 : value
end

class FieldOnlyTested
  include Asking

  def on = @on = true
  def answer = @on ? ok(5) : ok(6)
  def ask = @got ||= answer
end

class Above
  include Asking

  def initialize = @shift = 1
  def level = @shift
  def move = @shift += 1
end

class AnswerFromSuper < Above
  def level = super
  def ask = @got ||= ok(level)
end

class FalseAnswerAskedForNil
  include Asking

  def known = @got.nil? ? 0 : 1
  def ask = @got ||= ok(false)
end

class LocalFromParameter
  include Asking

  def ask(number)
    ten = number * 10
    @got ||= ok(ten == 10 ? nil : ten)
  end
end

class BlockParameter
  include Asking

  def ask
    sum = 0
    [1, 2].each { |i| sum += (@got ||= ok(i == 1 ? nil : i)) || 0 }
    sum
  end
end

class ItemCountedBeforeItIsAsked
  include Asking

  def initialize = @table = {}
  def count = @table.length
  def ask = @table[2] ||= ok(7)
end

class SampleOfAnArray
  include Asking

  def ask = @got ||= ok([3, 4, 5, 6, 7, 8].sample)
end

class Counter
  attr_reader :n

  def initialize = @n = 1
  def bump = @n += 1
end

class Holder
  attr_reader :other

  def initialize(other) = @other = other
end

class PeerOfAPeerChanges
  include Asking

  def initialize(other) = @other = other
  def ask = @got ||= ok(@other.other.n)
end

class SubclassSetsAField
  include Asking

  def ask = @got ||= ok(7)
end

class SubclassSetsAFieldLow < SubclassSetsAField
  def wipe = @got = 60
end

class FieldResetByPlay
  include Asking

  def ask(on)
    @got ||= ok(7)
    @got = 9 if on
    @got
  end
end

# An item whose right side leaves the pass: setup code has no pass to leave.
class NextInAnItem
  def initialize = @table = {}

  def ask
    sum = 0
    [1, 2].each { |i| sum += (@table[i] ||= (next if i == 1) || (i * 5)) }
    sum
  end
end

# A floor that keeps its first answer with an early `return`, not `||=`.
class EarlyReturnLevel
  include FirstAnswerGames::Cells

  def worth
    return @worth if @worth

    @worth = @number + 1 # the early write
  end
end

class EarlyReturnWithDefaultLevel
  include FirstAnswerGames::Cells

  def worth(scale = 2)
    return @worth if @worth

    @worth = @number + scale # the write of a method with a parameter
  end
end

class EarlyReturnOfPlayedLevel
  include FirstAnswerGames::Cells

  def mark = @seen = @number

  def worth
    return @worth if @worth

    @worth = @seen + 1 # the write of what play sets
  end
end

class EarlyReturnWalkLevel
  include FirstAnswerGames::Cells

  def worth
    return @worth if @worth

    @worth = each_cell.count { |x, _y| x == 1 } # the walked write
  end
end

# A first answer kept with `||=` in a method of more lines than one.
class WalkInAMethodOfItsOwnLevel
  include FirstAnswerGames::Cells

  def worth = @worth ||= first_worth

  def first_worth
    ones = each_cell.count { |x, _y| x == 1 }
    ones + @number
  end
end

# A memo of what play changes, so made as the game plays.
class PlayedMemoLevel
  include FirstAnswerGames::Cells

  def worth
    return @worth if @worth

    @worth ||= each_cell.count { |x, _y| x == 1 } # the played memo
  end
  def mark = @seen = @number
end

# A memo beside a line that cannot run whatever the field holds.
class SleepingLevel
  include FirstAnswerGames::Cells

  def worth
    return @worth if @worth

    sleep 1
    @worth = @number + 1
  end
end

# A floor where play sets a field that the call beside it only reaches.
class MarkedLevel
  include FirstAnswerGames::Cells

  def worth = @number
  def mark = @seen = @number # the plain write
end

class MarkedWorld < FirstAnswerGames::World
  def mark_floor
    @floors.each_with_index { |floor, at| floor.level.mark if @number == at }
  end
end

class TestMemoOfWhatSetupFixes < Minitest::Test
  include RubyAnswers
  include FirstAnswerGames

  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # A game that asks a method of every cell of a map, which counts the searches of what setup
  # reaches and prints them. It runs in a Ruby of its own, so that the count is only its own.
  COUNT_SEARCHES = <<~SCRIPT
    require "vblank"
    require "stringio"

    class MapFloor
      def initialize(side)
        @side = side
        @cells = Array.new(side * side, 1)
      end

      def cell(x, y) = @cells[(y * @side) + x]

      def total
        sum = 0
        @side.times { |y| @side.times { |x| sum += cell(x, y) } }
        sum
      end

      def worth = @worth ||= total
    end

    module CountedSearches
      def reach(roots)
        $searches += 1
        super
      end
    end
    VBlank::RubyCompiler::Places.prepend(CountedSearches)

    $searches = 0
    side = Integer(ARGV.first)
    VBlank.build("SEARCHES", console: :gba, out: StringIO.new, err: StringIO.new) do
      floor = MapFloor.new(side)
      total = 0
      game_loop { total = floor.worth }
    end
    puts $searches
  SCRIPT

  private def plays_a_part(name, kind)
    agrees(name, reads: %i[a b], passes: 6) do
      bulb = UnreadGames::Bulb.new
      part = kind.new(bulb)
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = bulb.lit
        a = part.ask if p > 2
      end
    end
  end

  private def refuses_a_part(reason, kind)
    refused(kind.name, reason, on: :compiled) do
      bulb = UnreadGames::Bulb.new
      part = kind.new(bulb)
      a = 0
      game_loop { a = part.ask }
    end
  end

  def test_a_break_gives_the_loop_a_value = plays_a_part("break_value", UnreadGames::BreakGivesTheLoop)
  def test_a_safe_call_on_a_slice_is_not_skipped = plays_a_part("slice", UnreadGames::SliceIsNotAnItem)
  def test_a_line_after_a_block_that_returns_is_read = plays_a_part("after_return", UnreadGames::LineAfterABlockThatReturns)
  def test_a_write_answers_what_was_written = plays_a_part("setter", UnreadGames::SetterAnswers)
  def test_a_value_one_yield_lacks_is_unknown = plays_a_part("two_lengths", UnreadGames::YieldsOfTwoLengths)
  def test_one_array_yielded_to_two_names_is_taken_apart = plays_a_part("array_apart", UnreadGames::OneArrayTakenApart)
  def test_a_method_entered_again_with_growing_arguments_ends = plays_a_part("growing", UnreadGames::ArgumentsThatGrow)

  # Neither can be built as game code yet, and worked out while building each gives a wrong number.
  def test_an_array_added_to_by_an_inner_call_is_not_taken_for_what_it_held
    refuses_a_part(/because it calls `gather` from inside itself/, UnreadGames::AddsToTheArrayItIsEnteredAgainWith)
  end

  def test_arrays_swapped_by_an_inner_call_are_not_taken_for_what_they_held
    refuses_a_part(/because it calls `fill` from inside itself/, UnreadGames::EnteredAgainWithItsArraysSwapped)
  end

  def test_recursion_over_what_setup_made_is_worked_out_while_building
    plays_a_part("recursion_over_setup", UnreadGames::RecursionOverWhatSetupMade)
  end

  def test_a_second_call_of_a_method_with_a_played_argument_is_checked
    agrees("second_argument_is_played", reads: %i[a], passes: 6) do
      quiet = UnreadGames::Bulb.new
      played = UnreadGames::Bulb.new
      part = UnreadGames::SecondArgumentIsPlayed.new(quiet, played)
      a = 0
      p = 0
      game_loop do
        p += 1
        played.brighten
        a = part.ask if p > 2
      end
    end
  end

  private def plays_floors(name, kind)
    agrees(name, reads: %i[total], passes: 7) do
      world = FirstAnswerGames::World.new(kind)
      total = 0
      game_loop do
        world.begin_floor
        world.join
        world.move
        total = world.sum
      end
    end
  end

  private def searches_building(side)
    Dir.mktmpdir do |folder|
      game = File.join(folder, "searches.rb")
      File.write(game, COUNT_SEARCHES)
      output, status = Open3.capture2e(RUBY, "-I", LIB, game, side.to_s)

      assert_predicate status, :success?, output
      output.lines.last.to_i
    end
  end

  def test_a_call_beside_memos_that_walk_their_cells_is_worked_out_while_building = plays_floors("memos_that_walk_cells", Level)
  def test_a_field_of_another_name_is_worked_out_while_building = plays_floors("a_field_of_another_name", OtherNameLevel)
  def test_a_block_handed_to_a_method_is_worked_out_while_building = plays_floors("a_block_handed_to_a_method", BlockLevel)
  def test_a_to_enum_with_an_argument_is_worked_out_while_building = plays_floors("a_to_enum_with_an_argument", CountingLevel)

  # "file.rb:12" for the line of this file that ends with the comment `# +marked+`.
  private def line_marked(marked)
    number = File.foreach(__FILE__).find_index { |line| line.chomp.end_with?("# #{marked}") }
    "#{File.basename(__FILE__)}:#{number + 1}"
  end

  # The refusal of a world of +kind+ floors, played a pass at a time.
  private def refusal(kind, world_class: FirstAnswerGames::World, marks: false)
    assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        world = world_class.new(kind)
        total = 0
        game_loop do
          world.mark_floor if marks
          world.begin_floor
          world.join
          world.move
          total = world.sum
        end
      end
    end.message
  end

  # A refusal says what, then why, then the way out. +phrase+ must be on the line after the why.
  private def assert_reason_first(message, phrase) = assert_includes(message.lines[2], phrase, message)

  def test_a_call_held_back_by_an_early_return_memo_is_told_the_field_the_line_and_the_way_to_write_it
    message = refusal(EarlyReturnLevel)

    assert_includes message, "`floor.@level.@worth`"
    assert_includes message, line_marked("the early write")
    assert_includes message, "`@worth ||= value`"
    assert_reason_first(message, "`floor.@level.@worth`")
  end

  def test_an_early_return_memo_refused_for_its_own_walk_is_told_the_line_and_the_way_to_write_it
    message = refusal(EarlyReturnWalkLevel)

    assert_includes message, "`@worth`"
    assert_includes message, line_marked("the walked write")
    assert_includes message, "`@worth ||= value`"
    refute_includes message, "def worth"
  end

  def test_a_method_with_a_parameter_is_told_only_the_field_and_the_line
    message = refusal(EarlyReturnWithDefaultLevel)

    assert_includes message, "@worth"
    assert_includes message, line_marked("the write of a method with a parameter")
    refute_includes message, "||="
  end

  def test_a_first_answer_of_what_play_sets_is_told_only_the_field_and_the_line
    message = refusal(EarlyReturnOfPlayedLevel, world_class: MarkedWorld, marks: true)

    assert_includes message, "@worth"
    assert_includes message, line_marked("the write of what play sets")
    refute_includes message, "||="
  end

  def test_a_memo_of_more_lines_builds = plays_floors("a_memo_of_more_lines", WalkInAMethodOfItsOwnLevel)

  def test_a_memo_made_as_the_game_plays_is_told_its_line
    message = refusal(PlayedMemoLevel, world_class: MarkedWorld, marks: true)

    assert_includes message, "`floor.@level.@worth`"
    assert_includes message, "changes that place at #{line_marked('the played memo')}"
    assert_includes message, "`@worth ||= value`"
  end

  def test_a_line_refused_for_its_own_sake_is_not_told_about_a_memo
    message = refusal(SleepingLevel)

    assert_includes message, "`sleep`"
    refute_includes message[message.index(": `sleep`")..], "keeps its first answer"
  end

  def test_a_call_held_back_by_a_field_play_sets_is_told_the_field_and_the_line
    message = refusal(MarkedLevel, world_class: MarkedWorld, marks: true)

    assert_includes message, "`floor.@level.@seen`"
    assert_includes message, line_marked("the plain write")
    refute_includes message, "||="
    assert_reason_first(message, "`floor.@level.@seen`")
  end

  def test_a_method_asked_of_every_cell_is_held_to_the_played_places_once
    assert_equal searches_building(4), searches_building(8)
  end

  def test_a_part_a_yield_hands_out_is_not_taken_for_what_it_held_at_the_start
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        world = FirstAnswerGames::World.new(AskingLevel)
        total = 0
        game_loop do
          world.floors.each { |floor| floor.level.lamps.each(&:light) }
          world.begin_floor
          world.join
          total = world.sum
        end
      end
    end

    assert_includes error.message, "each_lamp"
  end

  def test_an_enumerator_walked_a_step_at_a_time_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        level = SteppingLevel.new(1)
        total = 0
        game_loop { total = level.worth }
      end
    end

    assert_includes error.message, "enum_for"
  end

  def test_a_field_only_tested_in_a_helper
    agrees("a_field_only_tested_in_a_helper", reads: %i[a], passes: 6) do
      floor = FieldOnlyTested.new
      a = 0
      p = 0
      game_loop do
        p += 1
        floor.on if p == 2
        a = floor.ask if p > 2
      end
    end
  end

  def test_an_answer_from_super
    agrees("an_answer_from_super", reads: %i[a], passes: 6) do
      floor = AnswerFromSuper.new
      a = 0
      p = 0
      game_loop do
        p += 1
        floor.move
        a = floor.ask if p > 2
      end
    end
  end

  def test_a_false_answer_is_not_nil
    agrees("a_false_answer_is_not_nil", reads: %i[b], passes: 6) do
      floor = FalseAnswerAskedForNil.new
      a = 0
      p = 0
      b = 0
      game_loop do
        p += 1
        b = floor.known
        floor.ask if p > 2
      end
    end
  end

  def test_a_local_made_from_a_parameter
    agrees("a_local_made_from_a_parameter", reads: %i[a b], passes: 6) do
      floor = LocalFromParameter.new
      a = 0
      p = 0
      b = 0
      game_loop do
        p += 1
        a = floor.ask(1) || 0 if p > 3
        b = floor.ask(2) if p > 1
      end
    end
  end

  def test_a_parameter_of_a_block
    agrees("a_parameter_of_a_block", reads: %i[a], passes: 6) do
      floor = BlockParameter.new
      a = 0
      p = 0
      game_loop do
        p += 1
        a = floor.ask
      end
    end
  end

  def test_an_item_counted_before_it_is_asked
    agrees("an_item_counted_before_it_is_asked", reads: %i[a b], passes: 6) do
      floor = ItemCountedBeforeItIsAsked.new
      a = 0
      p = 0
      b = 0
      game_loop do
        p += 1
        b = floor.count
        a = floor.ask if p > 2
      end
    end
  end

  # The once is not worked out while the game builds: it draws when the game first asks, as
  # `rand` does there, and keeps what it drew.
  # Which item it draws is by chance, so the item itself is not held to Ruby's.
  def test_a_sample_of_an_array_is_drawn_as_the_game_plays
    agrees("a_sample_of_an_array", reads: %i[same], passes: 6, wrong_by_name: %i[floor first]) do
      floor = SampleOfAnArray.new
      first = 0
      same = 0
      p = 0
      game_loop do
        p += 1
        if p == 3
          seed 7
          first = floor.ask
          seed 7
          same += 1 if first == [3, 4, 5, 6, 7, 8][rand(0...6)]
        end
        same += 10 if p > 3 && floor.ask == first
      end
    end
  end

  def test_a_field_of_a_peers_peer
    agrees("a_field_of_a_peers_peer", reads: %i[a], passes: 6) do
      counter = Counter.new
      floor = PeerOfAPeerChanges.new(Holder.new(counter))
      a = 0
      p = 0
      game_loop do
        p += 1
        counter.bump
        a = floor.ask if p > 2
      end
    end
  end

  def test_a_subclass_that_sets_the_field
    agrees("a_subclass_that_sets_the_field", reads: %i[a], passes: 6) do
      floor = SubclassSetsAFieldLow.new
      a = 0
      p = 0
      game_loop do
        p += 1
        a = floor.ask
        floor.wipe if p == 3
      end
    end
  end

  def test_a_field_play_resets
    agrees("a_field_play_resets", reads: %i[a], passes: 6) do
      floor = FieldResetByPlay.new
      a = 0
      p = 0
      game_loop do
        p += 1
        a = floor.ask(p == 3)
      end
    end
  end

  def test_an_item_whose_right_side_holds_next
    agrees("an_item_whose_right_side_holds_next", reads: %i[a], passes: 6) do
      floor = NextInAnItem.new
      a = 0
      p = 0
      game_loop do
        p += 1
        a = floor.ask
      end
    end
  end
end
