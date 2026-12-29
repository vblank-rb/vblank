# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# How much oil is left.
class TraceOil
  attr_accessor :left

  def initialize(left) = @left = left
  def cups = @left * 4
end

# Where the oil that the games below use up is kept.
class TraceShed
  class << self
    attr_reader :tank
  end

  @tank = TraceOil.new(5)
end

# A lamp that nothing changes.
class TraceLamp
  attr_reader :beats

  def initialize(beats) = @beats = beats
  def frames = @beats * 8
  def time_left = TraceShed.tank.left - @beats
  def blinks = Array.new(3) { |at| at * @beats }.sum
  def trace_wicks = 1
  def trace_hours = 1
  def trace_days = 1
end

# Two lamps that never change. One has a method of its own, which reads the oil that is left.
lit_lamp = TraceLamp.new(2)
def lit_lamp.trace_days = TraceShed.tank.left
TRACE_LAMPS = [TraceLamp.new(1).freeze, lit_lamp.freeze].freeze

# A dial whose method calls a private one.
class TraceDial
  def shown = turns
  private def turns = 1
end

# Two dials that never change. One has a private method of its own, which reads the oil that is
# left.
turned_dial = TraceDial.new
class << turned_dial
  private def turns = TraceShed.tank.left
end
TRACE_DIALS = [TraceDial.new.freeze, turned_dial.freeze].freeze

# Words with a method of their own, which reads the oil that is left.
trace_words = String.new("wick")
def trace_words.==(_other) = TraceShed.tank.left < 90
TRACE_WORDS = trace_words.freeze

# What the game gives nil through a module.
module TraceHours
  def trace_hours = TraceShed.tank.left
end

# The game gives Ruby's own classes methods. Those of nil and false read the oil that is left.
class NilClass
  include TraceHours

  def trace_wicks = TraceShed.tank.left
end

class TrueClass
  def trace_wicks = 1
end

class FalseClass
  def trace_wicks = TraceShed.tank.left
end

# A shop that works out the price of what it has no constant for.
class TraceShop
  def self.const_missing(_name) = TraceShed.tank.left
  def self.oil_left = TraceShed.tank.left
  def price = TRACE_PRICE
end

# Makes the spots.
class TraceMaker
  def go(side) = TraceSpot.new(side, 2)
end

# Holds the spot it is handed.
class TraceSeen
  def initialize(spot) = @spot = spot
  def far = @spot.far
end

# Hills lifted as they are read, by an Array of the game's own kind.
class TraceHills < Array
  def map = super { |height| yield height + TraceShed.tank.left }
end

TraceSpot = Struct.new(:x, :y) do
  def far = x + y
end

# A guard that has no number until it is counted.
class TraceGuard
  attr_reader :number

  def count = @number ||= 5
end

# A scale whose methods name things as the games below name the number they change.
class TraceScale
  def weight(n) = n * 3

  def loaded
    n = 7
    n + 1
  end

  def spread = [1, 2].sum { |n| n * 5 }
end

# A `once` is watched while it runs, for what it reads that the game changes. A trace of the whole
# process marks every method there is, and Ruby never takes the marks off, so every reading of the
# game after it is slower. The watch sets its trace on the methods that the `once` can call, and on
# the whole process only where those are not all it must be told of.
class TestOnceTraces < Minitest::Test
  include RubyAnswers

  # The games change constants, which a test in a Ractor cannot.
  runs_on_the_main_ractor!

  # Why a `once` that reads how much oil is left is made as the game plays.
  READS_THE_TANK = "reaches `TraceShed.@tank.@left`, which the game changes as it plays"

  def test_a_once_that_makes_a_part_sets_no_trace_on_the_whole_process
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      n = 0
      game_loop do
        lamp = once { TraceLamp.new(3) }
        n += lamp.frames
      end
    end

    assert_equal 0, whole_process_traces(game)
  end

  def test_a_make_once_with_a_block_in_it_sets_no_trace_on_the_whole_process
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      n = 0
      game_loop do
        @lamps ||= Array.new(3) { |at| TraceLamp.new(at) }
        n += @lamps[2].frames
      end
    end

    assert_equal 0, whole_process_traces(game)
  end

  # Ruby throws away all that YJIT has compiled each time a trace is set. A build runs a `once` more
  # than once, since it reads the game more than once.
  def test_a_method_that_a_once_calls_is_traced_once_however_often_the_once_runs
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      oil = TraceOil.new(9)
      game_loop do
        lamps = once { [TraceLamp.new(3), TraceLamp.new(4.5)] }
        oil.left += lamps[0].beats
      end
    end

    traced = []
    lamps = calls_of(TraceLamp.instance_method(:initialize)) { traced = traces_set { game.program }.grep(UnboundMethod) }

    assert_equal %i[initialize], traced.map(&:name)
    assert_operator lamps, :>, 1
  end

  # A game can have a `once` for each thing it makes, and Ruby throws away what YJIT has compiled
  # for each trace set. So no `once` has a trace of its own, though a block is written in it.
  def test_a_second_once_that_calls_the_same_method_sets_no_trace
    one = VBlank.game("TRACES", consoles: %i[gba]) do
      oil = TraceOil.new(9)
      game_loop do
        near = once { [1, 2].map { |at| TraceLamp.new(at) }.last }
        oil.left += near.beats
      end
    end
    two = VBlank.game("TRACES", consoles: %i[gba]) do
      oil = TraceOil.new(9)
      game_loop do
        near = once { [1, 2].map { |at| TraceLamp.new(at) }.last }
        far = once { [3, 4].map { |at| TraceLamp.new(at) }.last }
        oil.left += near.beats + far.beats
      end
    end

    assert_equal traces_set { one.program }.size, traces_set { two.program }.size
  end

  # What a method reads is found though the line that calls it names nothing the game changes.
  def test_a_once_whose_method_reads_what_the_game_changes_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { TraceLamp.new(3).time_left }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # The first method that a `once` calls is held to the rule as the ones after it are.
  def test_a_once_that_only_asks_a_method_what_the_game_changes_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { TraceShop.oil_left }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # A block in the `once` itself is held to what every block on its line reads.
  def test_a_once_on_the_line_of_a_block_that_reads_a_changing_number_is_made_as_the_game_plays
    reasons = played_reasons do
      n = 0
      game_loop do
        2.times { |turn| n += once { 3 } + turn }
      end
    end

    assert_equal ["reads `n`, which the game changes as it plays"], reasons
  end

  def test_a_block_in_a_once_on_the_line_of_one_that_reads_a_changing_number_is_made_as_the_game_plays
    reasons = played_reasons do
      n = 0
      game_loop do
        n = once do
          [1, 2].sum { |each| each } end + [3, 4].sum { |each| each + (n & 1) }
      end
    end

    assert_equal ["reads `n`, which the game changes as it plays"], reasons
  end

  # A name is the game's number only where Ruby would read that number by it. A method's names are
  # its own, so what it calls `n` is not the game's `n`.
  def test_a_once_whose_method_has_a_parameter_named_as_a_changing_number_runs_while_building
    answers_and_warns("a parameter named n", []) do
      n = 0
      game_loop do
        n += once { TraceScale.new.weight(4) }
      end
    end
  end

  def test_a_once_whose_method_sets_a_local_named_as_a_changing_number_runs_while_building
    answers_and_warns("a method's local named n", []) do
      n = 0
      game_loop do
        n += once { TraceScale.new.loaded }
      end
    end
  end

  def test_a_once_whose_method_has_a_block_parameter_named_as_a_changing_number_runs_while_building
    answers_and_warns("a parameter of a method's block named n", []) do
      n = 0
      game_loop do
        n += once { TraceScale.new.spread }
      end
    end
  end

  # rubocop:disable Lint/ShadowingOuterLocalVariable -- the names the cases are about
  def test_a_once_with_a_block_parameter_named_as_a_changing_number_runs_while_building
    answers_and_warns("a parameter of the once's block named n", []) do
      n = 0
      game_loop do
        n += once { [1, 2].sum { |n| n * 2 } }
        n += once { [1, 2].sum { |each; n| n = each + 1 } }
        n += (@worked_out ||= [3, 4].sum { |n| n * 2 })
      end
    end
  end

  # The name is a part's here, and the game changes a number in the part.
  def test_a_once_with_a_block_parameter_named_as_a_part_the_game_changes_runs_while_building
    answers_and_warns("a block's parameter named as a part", []) do
      oil = TraceOil.new(1)
      n = 0
      game_loop do
        oil.left += 1
        cups = once do
          tins = [TraceOil.new(3)]
          tins.sum { |oil| oil.left }
        end
        n += cups + oil.left
      end
    end
  end

  # One `n` is the block's and the other is the game's.
  def test_a_once_that_reads_a_changing_number_beside_a_block_parameter_of_its_name_is_made_as_the_game_plays
    answers_and_warns("n in a block and beside it", ["reads `n`, which the game changes as it plays"]) do
      n = 5
      game_loop do
        n += once { [1, 2].sum { |n| n * 2 } + n }
      end
    end
  end
  # rubocop:enable Lint/ShadowingOuterLocalVariable

  def test_a_once_that_reads_a_changing_number_is_made_as_the_game_plays
    answers_and_warns("once { n + 3 }", ["reads `n`, which the game changes as it plays"]) do
      n = 1
      game_loop do
        n += 1
        n += once { n + 3 }
      end
    end
  end

  def test_a_once_that_reads_a_changing_number_in_a_nested_block_is_made_as_the_game_plays
    answers_and_warns("3.times { |k| sum += k + n }", ["reads `n`, which the game changes as it plays"]) do
      n = 1
      game_loop do
        n += 1
        n += once do
          sum = 0
          3.times { |k| sum += k + n }
          sum
        end
      end
    end
  end

  def test_a_once_that_hands_a_changing_number_to_a_method_is_made_as_the_game_plays
    answers_and_warns("once { scale.weight(n) }", ["reads `n`, which the game changes as it plays"]) do
      n = 1
      game_loop do
        n += 1
        n += once { TraceScale.new.weight(n) }
      end
    end
  end

  # VBlank's own code asks the game's Array for its numbers, and no line of the game's shows that.
  def test_a_once_that_hands_a_verb_a_part_of_the_games_is_watched_in_what_the_verb_calls
    reasons = played_reasons do
      hills = TraceHills.new([1, 2, 3])
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        heights = once { table :hills, hills }
        n += heights[0]
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # Ruby runs no line of the game's for an `attr_reader`, so only a trace that is told of the calls
  # of Ruby's own methods finds that the `once` read a field that nothing had set yet.
  def test_a_once_that_reads_a_field_before_another_line_sets_it_reads_nil
    agrees("a once that reads a make-once's field", reads: %i[beats], passes: 4) do
      guard = TraceGuard.new
      turn = 0
      beats = 0
      game_loop do
        turn += 1
        guard.count if turn > 2
        beats += once { guard.number || 8 }
      end
    end
  end

  # The game makes spots as it plays, so their class is kept in a room. Those the `once` makes are
  # new, and nothing has changed them.
  def test_a_once_that_makes_things_of_a_class_the_game_also_makes_as_it_plays_runs_while_building
    reasons = played_reasons do
      n = 0
      spots = []
      game_loop do
        far = once { [1, 2].map { |at| TraceSpot.new(at, at) }.select { |spot| spot.far > 3 } }
        spots << TraceSpot.new(n, 1) if spots.size < 4
        n += far.size + spots.sum(&:x)
      end
    end

    assert_empty reasons
  end

  # The same, where a method that a method of the game's calls makes the spot.
  def test_a_once_that_makes_a_thing_the_game_also_makes_far_inside_a_call_runs_while_building
    reasons = played_reasons do
      n = 0
      spots = []
      game_loop do
        n += once { TraceSeen.new(TraceMaker.new.go(5)).far }
        spots << TraceSpot.new(n, 1) if spots.size < 4
        n += spots.sum(&:x)
      end
    end

    assert_empty reasons
  end

  # The items of a list that never changes are read as things of their class, and one of them can
  # have a method of its own.
  def test_a_once_that_asks_an_item_for_a_method_of_its_own_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once do
          one, two = TRACE_LAMPS
          one.trace_days + two.trace_days
        end
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  def test_a_once_that_asks_an_item_what_a_private_method_of_its_own_answers_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once do
          one, two = TRACE_DIALS
          one.shown + two.shown
        end
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # An item past the end of a list is nil, which the reading takes for what the list holds. The
  # game gave nil a method of the name that is asked.
  def test_a_once_that_asks_nil_for_a_method_of_the_games_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { [TraceLamp.new(3)][1].trace_wicks }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  def test_a_once_that_asks_nil_for_a_method_of_a_module_of_the_games_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { [TraceLamp.new(3)].select { |lamp| lamp.beats > 5 }.last.trace_hours }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # The reading takes a comparison for true, and the game gave true and false a method each.
  def test_a_once_that_asks_false_for_a_method_of_the_games_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { (3 > 4).trace_wicks }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # `sort` asks each item how it compares, which no line of the game's shows.
  def test_a_once_in_which_ruby_calls_a_method_of_the_games_is_made_as_the_game_plays
    FalseClass.class_eval { def <=>(other) = Ractor.main? ? (TraceShed.tank.left > 90 ? 1 : 0) : super }
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { [3 > 4, 3 > 5].sort.size }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  ensure
    FalseClass.remove_method(:<=>)
  end

  # `include?` asks the words whether they are what it looks for.
  def test_a_once_that_compares_words_with_a_method_of_their_own_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { [TRACE_WORDS].include?("wax") ? 1 : 2 }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # The reading takes what is past the end of a list of classes for a class, and it is nil.
  def test_a_once_that_asks_nil_for_a_new_of_the_games_is_made_as_the_game_plays
    NilClass.class_eval { def new(*) = TraceShed.tank.left }
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { [TraceLamp][1].new(3) }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  ensure
    NilClass.remove_method(:new)
  end

  # `each_slice` asks a Range how many it holds.
  def test_a_once_whose_range_ruby_asks_for_a_size_of_the_games_is_made_as_the_game_plays
    reasons = putting_back(Range, :size) do
      Range.class_eval { def size = Ractor.main? ? TraceShed.tank.left : rubys_size }
      played_reasons do
        oil = TraceShed.tank
        n = 0
        game_loop do
          oil.left += 1
          n = once do
            slices = 0
            (1..4).each_slice(2) { slices += 1 }
            slices
          end
        end
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # A Hash with no such key asks itself what to give. The build looks names up in Hashes of its own,
  # so only the game's Hash answers with the oil.
  def test_a_once_whose_hash_ruby_asks_for_a_default_of_the_games_is_made_as_the_game_plays
    reasons = putting_back(Hash, :default) do
      Hash.class_eval { def default(*key) = Ractor.main? && self == { wick: 1 } ? TraceShed.tank.left : rubys_default(*key) }
      played_reasons do
        oil = TraceShed.tank
        n = 0
        game_loop do
          oil.left += 1
          n = once { { wick: 1 }[:wax] + 0 }
        end
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # `upto` compares two numbers at each step, and asks whether what that gives is nil.
  def test_a_once_whose_count_ruby_asks_for_nil_by_a_method_of_the_games_is_made_as_the_game_plays
    FalseClass.class_eval { def nil? = Ractor.main? && TraceShed.tank.left > 9000 }
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { 1.upto(3) { |each| each } }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  ensure
    FalseClass.remove_method(:nil?)
  end

  # Ruby asks the class for a constant it does not have, as the build does when it reads the `once`.
  def test_a_once_that_names_a_constant_the_game_works_out_is_made_as_the_game_plays
    reasons = played_reasons do
      oil = TraceShed.tank
      n = 0
      game_loop do
        oil.left += 1
        n = once { TraceShop.new.price }
      end
    end

    assert_equal [READS_THE_TANK], reasons
  end

  # A `return` in a `once` leaves the method around it, and the build runs the `once` in no method.
  # So it stops, and builds nothing in which the `return` ended the `once` alone.
  def test_a_return_in_a_once_stops_the_build
    game = VBlank.game("TRACES", consoles: %i[gba]) do
      n = 0
      game_loop do
        n += once do
          return 3 if [1].size == 1

          4
        end
      end
    end

    assert_raises(LocalJumpError) { game.program }
  end

  # Another thread, such as one that loads files, can call a method of the game's at any moment.
  # Here one asks the tank for its cups while the `once` makes a tank that nothing changes.
  def test_what_another_thread_reads_while_a_once_runs_is_not_the_onces
    reasons = []
    asked = []
    trace = TracePoint.new(:call) { asked << Thread.new { TraceShed.tank.cups }.value }
    trace.enable(target: TraceOil.instance_method(:initialize)) do
      reasons = played_reasons do
        oil = TraceShed.tank
        n = 0
        game_loop do
          oil.left += 1
          n += once { TraceOil.new(3).cups }
        end
      end
    end

    assert_empty reasons
    refute_empty asked
  end

  # The error is told at its own line, though the build runs the `once` inside a line of its own.
  def test_an_error_in_a_once_names_the_line_it_is_on
    stops("an error in a once", /rb:#{__LINE__ + 3}.*nil can't be coerced into Integer/m, passes: 1) do
      n = 0
      game_loop do
        n += once { [1, nil].sum { |each| 1 + each } }
      end
    end
  end

  def test_a_once_with_blocks_answers_as_ruby_does
    agrees("a once with blocks", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        n += once { TraceLamp.new(2).blinks + [3, 4].sum { |each| each * 2 } }
        n += once do
          empty = [1, 2].select { }.size
          empty + "höhe".size + [[1, 2], [3]].sum { |row| row.sum { |each| each + 1 } }
        end
      end
    end
  end

  # The text of a heredoc is below the `once`, and so is a block written in it.
  def test_a_once_with_a_block_in_a_heredoc_answers_as_ruby_does
    agrees("a once with a block in a heredoc", reads: %i[n], passes: 3) do
      n = 0
      game_loop do
        n += once { [1, 2].sum { |each| each } + <<~WORDS.size }
          #{[1, 2].map { |each| each * 50 }.sum} lamps
        WORDS
      end
    end
  end

  private

  # Runs the block, which gives +kind+, a class of Ruby's own, another method +name+, and then gives
  # it back Ruby's, which goes by a name of its own from then on (`rubys_default`). Other tests run
  # in Ractors meanwhile, so the method given answers as Ruby's does in every Ractor but this one.
  def putting_back(kind, name)
    kind.alias_method(:"rubys_#{name}", name) unless kind.method_defined?(:"rubys_#{name}")
    yield
  ensure
    kind.alias_method(name, :"rubys_#{name}")
  end

  # The game's `n` is what plain Ruby gives as each pass ends, and the build warns of +reasons+
  # alone.
  def answers_and_warns(name, reasons, &game)
    agrees(name, reads: %i[n], passes: 3, &game)
    assert_equal reasons, played_reasons(&game), name
  end

  # Why each `once` of the game runs as the game plays, as the build warns, or as it is told where
  # the console cannot run what the `once` does.
  def played_reasons(&game)
    err = StringIO.new
    VBlank.build("TRACES", console: :gba, out: nil, err: err, &game)
    err.string.scan(/on the first pass that gets to it\. It (.*?)\. This costs/m).flatten
  rescue VBlank::RubyCompiler::Refused => e
    e.message.scan(/a `once` that runs while the game plays, because it (.*?)\. To make the part/m).flatten
  end

  # How many traces are set on the whole process as +game+ builds.
  def whole_process_traces(game) = traces_set { game.program }.count(&:nil?)

  # How many times +method+ is called while the block runs.
  def calls_of(method, &)
    calls = 0
    trace = TracePoint.new(:call) { calls += 1 }
    trace.enable(target: method, &)
    calls
  end

  # What each trace set while the block runs is set on, nil for the whole process.
  def traces_set(&)
    targets = []
    trace = TracePoint.new(:call) do |point|
      next unless point.method_id == :enable && point.defined_class == TracePoint

      targets << point.binding.local_variable_get(:target)
    end
    trace.enable(target_thread: Thread.current, &)
    targets
  end
end
