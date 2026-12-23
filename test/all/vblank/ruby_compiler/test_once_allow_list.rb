# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# A part made only of what it is handed and literals: what a once may make while the game builds.
class AllowShip
  attr_reader :speed, :name, :marks

  def initialize(game, speed = 2, name: :ship)
    @game = game
    @speed = speed * 3
    @name = name
    @marks = [1, 2, 3].map { |each| each * speed }
    @game.colors(name, %i[transparent white])
  end

  def fast? = @speed > 5
end

# A ship that adds a field to what its superclass sets, by `super` and by `super(...)`.
class AllowBigShip < AllowShip
  def initialize(game, speed = 2, name: :bigger)
    super
    @size = speed + 1
  end
end

AllowPoint = Struct.new(:x, :y)

# A point that sets a field of its own beside the Struct's.
class AllowNamedPoint < AllowPoint
  def initialize(x, y)
    super(x, y)
    @label = :named
  end
end

# A part setup makes and the game changes; its methods mark it, read it, and hand values on.
class AllowBox
  attr_accessor :v

  def initialize(v = 1) = @v = v
  def mark = @marked = true
  def marked = @marked ? 1 : 2
  def hand = yield(@v)
  def keep(*given) = given
  def take(&given) = given
  def listed = [to_enum(:hand)]
  def pair = yield(self, 1)
  def first_pair_is?(other) = to_enum(:pair).first == other

  private def hidden = 1
end

# A part whose field is set to two kinds of thing, read between them.
class AllowTwoKinds
  def initialize
    @kind = 1
    @first = @kind + 1
    @kind = :one
  end
end

# A part that numbers itself from a counter its class keeps.
class AllowCounted
  @made = 0
  class << self
    attr_accessor :made
  end

  attr_reader :id

  def initialize
    AllowCounted.made += 1
    @id = AllowCounted.made
  end
end

# A part whose `initialize` calls a method of its own, which reads a field the once set.
class AllowGauge
  attr_reader :top

  def initialize(size)
    @size = size
    @top = measure(2)
  end

  def measure(by) = (@size * by) + 1
end

# A part that walks itself, its own way.
class AllowWalker
  include Enumerable

  def each = yield(1)
end

# A part that answers any name.
class AllowAnswering
  def method_missing(name, *) = name == :size ? 1 : super
  def respond_to_missing?(name, all = false) = name == :size || super
end

# Parts whose methods take values in ways the reading does not follow, or hand on what they are given.
class AllowTaker
  def initialize(first, second: 2) = @sum = first + second
  def self.spread(*given) = given
  def gives_back = return(3)
  def from_above = super
end

AllowPair = Data.define(:a, :b)

# A pair whose `initialize` hands Data its members by name.
class AllowNamedPair < Struct.new(:a, :b) # rubocop:disable Style/StructInheritance -- a Struct made by a subclass
  def initialize(a, b)
    super
    @label = :named
  end
end

# A part whose making walks most of what the reading follows: its own constant, fields set by `||=` and `+=`,
# a method of its own called twice, a `return` of nothing, a field that `super` leaves to Object.
class AllowCovered
  LIMIT = 4
  FROZEN_SIZES = [1, 2].freeze

  attr_reader :total

  def initialize(table)
    super()
    @total ||= 0
    @total += table.fetch(:a) + LIMIT + AllowCovered::LIMIT + ::AllowCovered::LIMIT
    @count = sum_of(3) + sum_of(3) + sum_of(4.5).floor
    @early = early(false)
  end

  def sum_of(count)
    sum = 0
    sum ||= 1
    sum + count
  end

  def early(stop)
    return if stop

    FROZEN_SIZES.map { |size| size * 2 }.size
  end
end

# A part that counts each time it is compared, hashed or ordered: code of the game's that Ruby's own
# methods run when they meet it inside an Array or a Hash.
class AllowNoisy
  attr_reader :asked

  def initialize = @asked = 0
  def ==(other) = (@asked += 1).negative? && other
  def eql?(other) = (@asked += 1).negative? && other
  def hash = (@asked += 1) * 0
  def <=>(other) = (@asked += 1) * 0 + (other.is_a?(AllowNoisy) ? 0 : 1)
  def coerce(other) = (@asked += 1) && [other, 0]
end

# A part with no Kernel at all.
class AllowBare < BasicObject
  def initialize = @n = 1
end

# Parts whose methods the reading cannot follow: one made by `define_method`, one whose `super` is Ruby's
# own Array, one that hands `super` a block.
class AllowMadeByBlock
  define_method(:size) { 1 }
end

class AllowRow < Array
  def initialize = super(2)
end

class AllowBlockAbove < AllowBox
  def hand = super { |v| v }
end

# Methods entered again from inside themselves with other values.
class AllowMixer
  def mix(a, b, c, times) = times == 0 ? 1 : mix(b, c, a, times - 1) + mix([a], [b], [c], times - 1)
  def wrap(value, times) = times == 0 ? 1 : wrap(AllowPoint.new(value, 0), times - 1)
end

# A part that does nothing when marked.
class AllowDud
  def mark = 0
end

# Methods with a `return` in a block that never runs.
class AllowUnrunReturn
  def initialize
    @box = AllowBox.new
    @dud = AllowDud.new
    @none = []
  end

  def target
    [AllowDud.new].select { false }.filter_map { |dud| return dud }.first
    @box
  end

  def mark_target = target.mark

  # Ruby gives nil here, so the build must not read `mark` as the dud's and run it.
  def mark_nothing = (@dud && @none.map { |each| return each }.first).mark
end

# A part that hands on an Enumerator where a block answers one.
class AllowKeeper
  def initialize = @count = 2
  def pass = yield
  def counts = enum_for(:each_count)
  def each_count = yield(@count)
  def from_new = Array.new(1) { counts }
  def from_yield = pass { counts }
end

# A part whose yields leave a block's second name nil on some or all of them.
class AllowRows
  attr_reader :item

  def initialize = @item = AllowBox.new

  def short_array = yield([@item])

  def short_yield
    yield 1
    yield 2, @item
  end

  def from_short_array = short_array { |_one, two| two.mark if two }
  def from_short_yield = short_yield { |_one, two| two.mark if two }
end

# Methods whose last line leaves on every side.
class AllowEverySide
  def initialize = @number = 2

  def by_if
    if @number > 1
      return 2
    else
      return 3
    end
  end

  def by_unless
    unless @number > 1
      return 2
    else
      return 3
    end
  end

  def by_case
    case @number
    when 1 then return 2
    else return 3
    end
  end

  def by_ternary
    @number > 1 ? (return 2) : (return 3)
  end

  def by_begin
    begin
      return 3
    end
  end

  def total = [by_if, by_unless, by_case, by_ternary, by_begin].sum * 2
end

# `next` in a block gives the block's answer, and a `break` in a block inside belongs to that call.
class AllowNexts
  def initialize
    @box = AllowBox.new
  end

  def selected
    Array.new(3) { |at| AllowPoint.new(at, 0) }.select do |point|
      next false if point.x == 0

      point.x > 0
    end.length
  end

  def mapped
    [0, 1, 2].map do |each|
      next 5 if each == 0

      each
    end.sum
  end

  def walked
    list = []
    walk = [1, 0, 3].each do |each|
      next if each == 0

      list << AllowPoint.new(each, 0)
    end
    walk.length + list.length
  end

  def made
    Array.new(3) do |at|
      next 0 if at == 0

      at * 2
    end.sum
  end

  def both_sides
    [1, 2].map do |each|
      if each > 1
        next 3
      else
        next 4
      end
    end.sum
  end

  def inner_break
    [1, 2, 3].map do |each|
      [1, 2].each { |inner| break if inner == 1 }
      each
    end.sum
  end

  def pair_size = [1].map { |each| next each, each }.first.size

  # The `next` hands on what play changes, so the answers of the block are of two kinds.
  def next_of_another_kind
    [1, 2].map do |each|
      next @box if each > 1

      AllowDud.new
    end.first.mark
  end
end

# Parts that read what an Array taken apart into a block's names, or a call with two values, gives.
class AllowValues
  def initialize
    @box = AllowBox.new
  end

  def zipped
    one = Array.new(2) { |at| AllowPoint.new(at + 1, 0) }
    two = Array.new(2) { |at| AllowPoint.new(at + 5, 0) }
    one.zip(two).map { |left, right| left.x * right.x }.sum
  end

  def fetched = { 1 => 5 }.fetch(1, 0) + 2
  def sliced = Array.new(3) { |at| AllowPoint.new(at, 0) }[0, 2].length
  def sliced_rows = [[1], [2], [3]][0, 2].length
  def fetched_default_of_another_kind = { 1 => 5 }.fetch(1, :none).abs

  def one_value = yield([AllowNilMarked.new])
  def nil_named = one_value { |_first, second| second.vblank_nil_mark }
end

class AllowNilMarked
  def vblank_nil_mark = 1
end

# The game gave nil a method, so a call on a name an Array may leave nil runs it.
class NilClass
  def vblank_nil_mark = 2
end

# A once runs while the game builds only where its code, read and never run, is on the list
# (OnceAllowList): anything else runs as the game plays, as Ruby runs it, on the first pass that
# reaches it. Each case below gave a wrong answer while it ran as the game was built.
class TestOnceAllowList < Minitest::Test
  include RubyAnswers

  # Counters a class keeps are the whole process's, which a test in a Ractor cannot change.
  runs_on_the_main_ractor!

  # Why each once of +game+ runs as the game plays, as the build warns, or as the refusal of one that cannot says.
  private def played_reasons(&game)
    err = StringIO.new
    VBlank.build("ONCES", console: :gba, out: StringIO.new, err: err, &game)
    err.string.scan(/runs while the game plays, on the first pass that gets to it\. It (.*?)\. This costs/m).flatten
  rescue VBlank::RubyCompiler::Refused => e
    found = e.message.scan(/because it (.*?)\. To make the part/m).flatten
    found.empty? ? raise : found
  end

  private def assert_played(reason, &game) = assert_match(reason, played_reasons(&game).join("\n"))
  private def assert_built(&game) = assert_empty(played_reasons(&game))

  # Worked out while building, and what the game then answers is what Ruby answers.
  private def assert_built_as_ruby(name, reads, &game)
    assert_built(&game)
    agrees(name, reads: reads, passes: 3, &game)
  end

  def test_a_last_line_that_returns_on_every_side_leaves_for_certain
    assert_built_as_ruby("every side returns", %i[n]) do
      part = AllowEverySide.new
      n = 0
      game_loop do
        n = once { part.total }
      end
    end
  end

  def test_a_next_gives_the_answer_of_the_block_and_not_of_the_call
    assert_built_as_ruby("next in a block", %i[a b c d e f g]) do
      part = AllowNexts.new
      a = b = c = d = e = f = g = 0
      game_loop do
        a = once { part.selected }
        b = once { part.mapped }
        c = once { part.walked }
        d = once { part.made }
        e = once { part.both_sides }
        f = once { part.inner_break }
        g = once { part.pair_size }
      end
    end
  end

  def test_what_a_next_hands_on_is_joined_to_what_the_block_answers
    assert_played(/calls `mark` on what this reading cannot tell/) do
      part = AllowNexts.new
      n = 0
      game_loop do
        n = once { part.next_of_another_kind }
      end
    end
  end

  def test_the_names_an_array_is_taken_apart_into_are_read_as_its_items
    assert_built_as_ruby("an Array taken apart", %i[n]) do
      part = AllowValues.new
      n = 0
      game_loop do
        n = once { part.zipped }
      end
    end
  end

  def test_a_name_an_array_may_leave_nil_is_not_an_item_where_the_game_gave_nil_that_method
    assert_played(/calls `vblank_nil_mark` on what this reading cannot tell/) do
      part = AllowValues.new
      n = 0
      game_loop do
        n = once { part.nil_named }
      end
    end
  end

  def test_a_call_with_two_values_gives_what_its_values_say
    assert_built_as_ruby("a default and a slice", %i[a b c]) do
      part = AllowValues.new
      a = b = c = 0
      game_loop do
        a = once { part.fetched }
        b = once { part.sliced }
        c = once { part.sliced_rows }
      end
    end
  end

  def test_a_default_of_another_kind_than_the_items_is_not_known
    assert_played(/calls `abs` on what this reading cannot tell/) do
      part = AllowValues.new
      n = 0
      game_loop do
        n = once { part.fetched_default_of_another_kind }
      end
    end
  end

  # --- what Ruby answers ---

  def test_a_once_that_counts_in_its_class_is_refused
    AllowCounted.made = 0
    refused("n = once { Counted.new }.id, the onces reached in another order than they are written", /no local of setup holds/, on: :compiled) do
      m = n = 0
      game_loop do
        m += 1
        n = once { AllowCounted.new }.id if m > 2
        n = once { AllowCounted.new }.id * 10 if m < 3
      end
    end
  ensure
    AllowCounted.made = 0
  end

  def test_a_once_that_marks_a_part_marks_it_on_the_pass_it_runs
    agrees("m = box.marked; once { box.mark } if k > 1", reads: %i[m], passes: 4, on: COMPILER) do
      box = AllowBox.new
      k = m = 0
      game_loop do
        k += 1
        m = box.marked
        once { box.mark } if k > 1
      end
    end
  end

  def test_a_once_that_freezes_a_list_setup_made_is_refused
    refused("once { list.freeze } if k > 1", /because it asks `freeze` of an object it did not make/, on: :compiled) do
      list = [1, 2]
      k = m = 0
      game_loop do
        k += 1
        m = list.frozen? ? 1 : 2
        once { list.freeze } if k > 1
      end
    end
  end

  def test_a_once_that_reads_what_setup_made_is_made_while_building
    agrees("once { box.v + list.size + @n + point.x + list.first }", reads: %i[n], passes: 2, on: COMPILER) do
      box = AllowBox.new(3)
      list = [1, 2]
      point = AllowPoint.new(4, 5)
      @n = 7
      n = 0
      game_loop { n = once { box.v + list.size + @n + point.x + list.first } }
    end
  end

  # A name worked out from a Symbol and bytes cut from a String, which setup holds fixed, leave
  # the once a part of the build.
  def test_a_once_that_cuts_a_name_and_a_slice_of_bytes_is_made_while_building
    assert_built do
      label = :effect_12
      rom = [1, 2, 3, 4, 5, 6].pack("C*").freeze
      n = 0
      game_loop do
        sized = once { label.to_s.delete_prefix("effect_").size + rom.byteslice(1, 3).bytes.size }
        n = sized
      end
    end
  end

  # A once runs while building where Ruby runs it, so what setup changes on a later line is no part of its answer:
  # each case below changes, after the once's line and above `game_loop`, a field the once reads (a line below the loop
  # is refused, BelowLoop).

  def test_a_once_in_a_scene_reads_a_field_setup_changes_below_it
    agrees("scene(:s) { n = once { box.v } }; box.v = 4", reads: %i[n], passes: 3, on: COMPILER) do
      box = AllowBox.new(3)
      n = m = 0
      now = 1
      scene(:s) do
        n = once { box.v }
      end
      box.v = 4
      game_loop do
        case now when 1 then call :s end
        m += 1
        now = 2 if m > 100
      end
    end
  end

  def test_a_once_in_a_func_reads_a_field_setup_changes_below_it
    agrees("func(:f) { n = once { box.v } }; box.v = 4", reads: %i[n], passes: 3, on: COMPILER) do
      box = AllowBox.new(3)
      n = 0
      func(:first) do
        n = once { box.v }
      end
      box.v = 4
      game_loop { call :first }
    end
  end

  def test_a_once_in_every_and_after_reads_a_field_setup_changes_below_them
    agrees("every(1) { n = once { box.v } }; after(1) { m = once { box.v } }; box.v = 4", reads: %i[m n], passes: 3, on: COMPILER) do
      box = AllowBox.new(3)
      m = n = 0
      every(1) do
        n = once { box.v }
      end
      after(1) do
        m = once { box.v * 10 }
      end
      box.v = 4
      game_loop { n += 0 }
    end
  end

  # --- what a block gives, and what it is not handed ---

  def test_a_method_entered_again_with_values_of_another_shape_is_played
    assert_played(/calls `mix` from inside itself/) do
      part = AllowMixer.new
      n = 0
      game_loop do
        n = once { part.mix(1, :a, "s", 2) }
      end
    end
  end

  # `filter_map` gave no item, so what `target` gives is the box: the reading must not take the
  # `return` for a line that always leaves, and it cannot tell which the method gives.
  def test_a_return_in_a_block_is_not_a_line_that_leaves
    assert_played(/calls `mark` on what this reading cannot tell/) do
      part = AllowUnrunReturn.new
      n = 0
      game_loop do
        once { part.mark_target }
        n += 1
      end
    end
  end

  def test_a_block_that_returns_gives_a_value_that_is_not_known
    assert_played(/calls `mark` on what this reading cannot tell/) do
      part = AllowUnrunReturn.new
      n = 0
      game_loop do
        once { part.mark_nothing }
        n += 1
      end
    end
  end

  def test_an_enumerator_a_new_array_is_given_by_its_block_is_not_kept
    assert_played(/keeps an Enumerator/) do
      part = AllowKeeper.new
      n = 0
      game_loop do
        n = once { part.from_new.size }
      end
    end
  end

  def test_an_enumerator_a_yield_is_given_by_its_block_is_not_kept
    assert_played(/keeps an Enumerator/) do
      part = AllowKeeper.new
      n = 0
      game_loop do
        once { part.from_yield }
        n += 1
      end
    end
  end

  def test_a_method_entered_again_with_another_part_that_holds_no_items_is_made_while_building
    assert_built do
      part = AllowMixer.new
      n = 0
      game_loop do
        n = once { part.wrap(1, 3) }
      end
    end
  end

  # The name is read as the item, which reads more than Ruby runs: the call it makes on a part
  # setup made is found.
  def test_a_name_an_array_is_too_short_for_is_read_as_its_item
    assert_played(/changes `@marked` of an object it did not make/) do
      part = AllowRows.new
      n = 0
      game_loop do
        once { part.from_short_array }
        n += 1
      end
    end
  end

  def test_a_name_one_yield_hands_no_value_is_not_taken_for_the_others_value
    assert_played(/calls `mark` on what this reading cannot tell/) do
      part = AllowRows.new
      n = 0
      game_loop do
        once { part.from_short_yield }
        n += 1
      end
    end
  end

  # --- made while building ---

  def test_a_part_made_of_what_it_is_handed_is_made_while_building
    assert_built do
      screen :bitmap
      game_loop do
        ship = once { AllowShip.new(self, 3, name: :big) }
        big = (@big ||= AllowBigShip.new(self))
        point = once { AllowNamedPoint.new(1, 2) }
        gauge = once { AllowGauge.new(4) }
        fill_rect 0, 0, ship.fast? ? 4 : 2, big.speed + point.x + gauge.top, :white
      end
    end
  end

  def test_core_methods_on_values_the_once_made_are_made_while_building
    assert_built do
      screen :bitmap
      game_loop do
        rows = once do
          list = Array.new(3) { |at| at * 2 }
          list << 7
          table = { a: list.size, b: "#{list.first}x".size }
          total = 0
          pairs = [1, 2]
          (1..3).each { |at| total += at }
          pairs.each_with_index { |item, at| total += item * at } while total > 100
          kind = case total when 1..3 then :low else :high end
          total.clamp(0, 9) + table[:a] + (kind == :low ? 1 : 2) + list.sum + (total.even? ? 1 : 0)
        end
        fill_rect 0, 0, rows, 2, :white
      end
    end
  end

  # --- played, and why ---

  def test_a_once_that_changes_a_part_it_did_not_make_is_played
    assert_played(/changes `@marked` of an object it did not make/) do
      box = AllowBox.new
      game_loop { once { box.mark } }
    end
  end

  def test_a_once_that_changes_a_local_around_it_is_played
    assert_played(/changes `x`, a local of the code around it/) do
      x = 0
      game_loop { once { x = 3 } }
    end
  end

  def test_a_once_that_asks_a_verb_that_does_not_declare_is_played
    assert_played(/asks the game's `rand`/) { game_loop { once { rand(0..3) } } }
  end

  def test_a_once_that_calls_a_core_method_not_on_the_list_is_played
    assert_played(/calls `rotate`, which a once that runs while the game builds cannot call/) { game_loop { once { [1, 2].rotate.size } } }
  end

  def test_a_once_that_names_a_global_is_played
    assert_played(/uses `\$allow_unset`/) { game_loop { once { $allow_unset } } } # rubocop:disable Style/GlobalVars -- a global a once names
  end

  def test_a_once_with_rescue_is_played
    assert_played(/uses `rescue` or `ensure`/) do
      game_loop do
        once do
          1
        rescue StandardError
          2
        end
      end
    end
  end

  def test_a_once_that_hands_a_method_of_the_game_a_block_is_built
    assert_built do
      box = AllowBox.new
      game_loop { once { box.hand { |v| v } } }
    end
  end

  # What a `yield` answers is not followed, so the once may not ask it anything of its own class.
  def test_a_once_that_asks_what_a_yield_answered_is_played
    assert_played(/calls `succ` on what this reading cannot tell/) do
      box = AllowBox.new
      game_loop { once { box.hand { |v| v }.succ } }
    end
  end

  def test_a_once_that_hands_a_block_to_new_is_played
    assert_played(/hands `new` a block/) { game_loop { once { AllowBox.new { 1 } } } }
  end

  def test_a_once_that_spreads_arguments_is_played
    assert_played(/spreads its arguments/) do
      box = AllowBox.new
      game_loop { once { box.keep(*[1, 2]) } }
    end
  end

  def test_a_once_that_spreads_keywords_is_played
    assert_played(/spreads its keywords/) do
      box = AllowBox.new
      options = { speed: 1 }
      game_loop { once { box.keep(**options) } }
    end
  end

  def test_a_once_that_calls_a_private_method_is_played
    assert_played(/calls `hidden`, which is private/) do
      box = AllowBox.new
      game_loop { once { box.hidden } }
    end
  end

  def test_a_once_that_calls_with_safe_navigation_is_built
    assert_built { game_loop { once { [1]&.size } } }
  end

  def test_a_once_that_calls_with_safe_navigation_on_nil_is_played
    reasons = played_reasons { game_loop { once { nil&.size } } }

    assert_match(/with `&\.` on what may be nil/, reasons.join("\n"))
  end

  def test_a_once_that_asks_an_equals_of_values_yielded_together_is_played
    reasons = played_reasons do
      box = AllowBox.new
      game_loop { once { box.first_pair_is?([box, 1]) ? 1 : 0 } }
    end

    assert_match(/calls `==`/, reasons.join("\n"))
  end

  def test_a_once_that_keeps_an_enumerator_is_played
    reasons = played_reasons do
      box = AllowBox.new
      game_loop { once { box.listed } }
    end

    assert_match(/keeps an Enumerator/, reasons.join("\n"))
  end

  def test_a_once_that_changes_by_safe_navigation_what_it_did_not_make_is_played
    assert_played(/calls `<<` with what it cannot read|changes|asks `<<`/) do
      list = [1]
      game_loop { once { list&.<<(2) } }
    end
  end

  def test_a_once_that_makes_what_it_cannot_follow_is_played
    assert_played(/makes Object, which this reading cannot follow/) { game_loop { once { Object.new(1) } } }
  end

  def test_a_once_whose_local_holds_two_kinds_is_played
    assert_played(/reads `a`, set to more than one kind of thing/) do
      game_loop do
        once do
          a = AllowBox.new
          b = a.v
          a = AllowPoint.new(1, 2)
          b
        end
      end
    end
  end

  def test_a_once_whose_part_holds_two_kinds_in_a_field_is_played
    assert_played(/reads `@kind`, set to more than one kind of thing/) { game_loop { once { AllowTwoKinds.new } } }
  end

  def test_a_once_that_names_a_constant_not_set_is_played
    assert_played(/names `AllowNotSet`, which is not set yet/) { game_loop { once { AllowNotSet if false } } }
  end

  def test_shapes_on_the_list_are_made_while_building
    assert_built do
      screen :bitmap
      game_loop do
        size = once do
          pair = AllowNamedPair.new(1, 2)
          taker = AllowTaker.new(1, second: 3)
          AllowTaker.new(2, second: 3)
          AllowTaker.new(2, second: 1.5)
          name = "ab".to_sym
          words = "a#{pair.a}"
          table = { one: 1 }
          flag = !taker.nil? && taker.itself.equal?(taker) && taker == taker
          count = 0
          3.times { |at| count += at unless flag }
          count += 1 until count > 3
          kind = case :one when Symbol then 1 else 0 end
          [words.size, name == :ab ? 1 : 0, table.fetch(:one), table[:one], (1..4).sum, AllowPair.new(a: 1, b: 2).a, kind, count, 2.5.floor].sum +
            taker.gives_back + Array.new(2, 0).size + Array.new(capacity: 4).size + Hash.new.size
        end
        fill_rect 0, 0, size, 2, :white
      end
    end
  end

  def test_a_once_that_changes_a_frozen_list_is_played
    assert_played(/asks `<<` of an object it did not make/) { game_loop { once { %i[a b].freeze << :c } } }
  end

  def test_a_once_that_walks_a_game_class_is_played
    assert_played(/calls `map` of a class that walks itself its own way/) { game_loop { once { AllowWalker.new.map { |each| each } } } }
  end

  def test_a_once_that_calls_a_name_a_part_answers_by_method_missing_is_played
    assert_played(/calls `size`, which this reading cannot follow to a method/) { game_loop { once { AllowAnswering.new.size } } }
  end

  def test_a_once_that_hands_a_method_too_many_values_is_played
    assert_played(/calls a method with values it does not take/) { game_loop { once { AllowTaker.new(1, 2) } } }
  end

  def test_a_once_that_calls_a_method_taking_many_values_is_played
    assert_played(/takes its values in a shape this reading does not follow/) { game_loop { once { AllowTaker.spread(1) } } }
  end

  def test_a_once_whose_super_has_no_method_above_is_played
    assert_played(/calls `super` with no method above/) do
      game_loop { once { AllowTaker.new(1).from_above } }
    end
  end

  def test_a_once_that_keys_a_hash_by_a_part_is_played
    assert_played(/keys a Hash by what may answer `hash` its own way/) { game_loop { once { { AllowTaker => 1 }.size } } }
  end

  def test_a_once_that_puts_a_part_in_a_string_is_played
    assert_played(/puts in a String what may turn itself into words its own way/) { game_loop { once { "#{AllowPair.new(a: 1, b: 2)}" } } }
  end

  def test_a_once_that_hands_a_block_made_elsewhere_is_played
    assert_played(/hands `map` a block made elsewhere/) { game_loop { once { [1].map(&:to_s) } } }
  end

  def test_more_shapes_on_the_list_are_made_while_building
    assert_built do
      screen :bitmap
      table = { a: 1 }
      mixed = [1, :a]
      game_loop do
        size = once do
          made = AllowCovered.new(table)
          box = AllowBox.new
          box.v = 2
          begin
            flag = !box.nil? && true && !false && nil.equal?(nil)
          end
          word = "w"
          tag = :"a#{1}"
          late = __LINE__
          empty = []
          pairs = table.map { |key, value| value }
          span = (1.5..2.5)
          floats = (1..3).include?(2) && span ? 1.5 + 1 : 0.5 # rubocop:disable Performance/RangeInclude -- Range#include? on the list
          picked = [1, 2].select { |each| each > 1 }
          words = [late.to_s, word, tag]
          count = 0
          3.times { count += 1 }
          [4].each { count += it }
          [5].each { count += _1 }
          [6].each { || count += 1 }
          [7].map { |each| next 2 if each > 9; each }
          count += [1, 2][0] + 5.to_f.floor + mixed.size + table.size
          [made.total, box.v, floats.floor, picked.size, words.size, empty.size, pairs.size, count, flag ? 1 : 0].sum
        end
        fill_rect 0, 0, size, 2, :white
      end
    end
  end

  def test_a_once_that_declares_a_picture_with_a_block_is_made_while_building
    assert_built do
      screen :bitmap
      game_loop do
        once { image(:allow_dot, "." => :transparent, "#" => :white) { "#.\n.#" } }
      end
    end
  end

  def test_a_once_that_reads_a_local_before_it_is_set_is_played
    assert_played(/reads `c`, set to more than one kind of thing/) { game_loop { once { c = c } } }
  end

  def test_a_once_that_adds_what_it_cannot_tell_is_played
    assert_played(/calls `\+` with what it cannot read/) do
      game_loop { once { 1 + { a: 1, b: :x }[:a] } }
    end
  end

  def test_a_once_that_spreads_an_array_or_a_hash_is_played
    assert_played(/spreads an Array with `\*`/) { game_loop { once { [*[1]] } } }
    assert_played(/spreads a Hash with `\*\*`/) { game_loop { once { { **{ a: 1 } } } } }
  end

  def test_a_once_that_calls_a_method_of_a_class_not_on_the_list_is_played
    assert_played(/calls `to_a`, which a once that runs while the game builds cannot call/) { game_loop { once { nil.to_a } } }
  end

  def test_a_once_that_hands_a_core_method_a_block_it_does_not_take_is_played
    assert_played(/hands `size` a block/) { game_loop { once { [1].size { 2 } } } }
  end

  def test_a_once_that_takes_two_values_from_one_is_played
    assert_played(/takes more from a block than it is handed/) { game_loop { once { [1].each { |one, two| one } } } }
  end

  def test_a_once_that_hands_a_member_it_does_not_have_is_played
    assert_played(/names a member AllowPair does not have/) { game_loop { once { AllowPair.new(a: 1, c: 2) } } }
  end

  def test_a_once_that_calls_a_method_made_by_a_block_is_played
    assert_played(/calls `size`, which this reading cannot read/) { game_loop { once { AllowMadeByBlock.new.size } } }
  end

  def test_a_once_whose_super_reaches_ruby_or_takes_a_block_is_played
    assert_played(/calls `super`, which reaches a method this reading cannot follow/) { game_loop { once { AllowRow.new } } }
    assert_played(/hands `super` a block/) { game_loop { once { AllowBlockAbove.new.hand } } }
  end

  def test_a_once_that_holds_an_object_with_no_kernel_is_refused
    refused("once { Box.new(bare) }.marked", /An object of a class with no Kernel/, on: :compiled) do
      bare = AllowBare.new
      m = 0
      game_loop { m = once { AllowBox.new(bare) }.marked }
    end
  end

  def test_a_once_that_reads_a_constant_off_a_value_is_refused
    refused("once { AllowBox.new::V }", /`AllowBox.new::V` cannot run on the console yet/, on: :compiled) { game_loop { once { AllowBox.new::V } } }
  end

  def test_a_once_that_asks_a_hash_whose_block_fills_it_runs_as_the_game_plays
    refused("h = Hash.new { |all, key| all[key] = all.size + 1 }; once { h[:a] }", /because it asks `\[\]` of an object it did not make/, on: :compiled) do
      table = Hash.new { |all, key| all[key] = all.size + 1 }
      m = n = 0
      game_loop do
        n = once { table[:a] } if m > 1
        n = once { table[:b] } * 10 if m.zero?
        m += 1
      end
    end
  end

  def test_a_once_that_asks_a_hash_keyed_by_parts_runs_as_the_game_plays
    assert_played(/asks `size` of an object it did not make/) do
      table = { AllowBox.new => 1 }
      game_loop { once { table.size } }
    end
  end

  def test_a_once_that_compares_with_a_part_inside_a_list_is_refused
    refused("list = [noisy]; once { list.include?(1) }", /because it asks `include\?` of an object it did not make/, on: :compiled) do
      noisy = AllowNoisy.new
      list = [noisy]
      m = 0
      game_loop do
        m = noisy.asked
        once { list.include?(1) } if m.zero?
      end
    end
  end

  def test_core_methods_asked_of_values_with_parts_inside_are_played
    ["include?", "sum", "max", "min", "first", "[]", "fetch", "key?", "each"].each do |name|
      assert_match(/asks `#{Regexp.escape(name)}` of an object it did not make/, played_with_noisy(name))
    end
  end

  # Why a once asking +name+ of a setup value with a part inside runs as the game plays.
  private def played_with_noisy(name)
    played_reasons do
      noisy = AllowNoisy.new
      list = [noisy]
      table = { noisy => 1 }
      rows = [[noisy]]
      game_loop do
        case name
        when "include?" then once { list.include?(1) }
        when "sum" then once { list.sum }
        when "max" then once { list.max }
        when "min" then once { list.min }
        when "first" then once { list.first }
        when "[]" then once { table[1] }
        when "fetch" then once { table.fetch(1) }
        when "key?" then once { table.key?(1) }
        else once { rows.each { |each| each } }
        end
      end
    end.join("\n")
  end

  def test_a_once_that_pushes_a_part_onto_a_list_of_numbers_is_played
    assert_played(/calls `<<` with what it cannot read/) { game_loop { once { [1] << AllowBox.new } } }
  end

  def test_a_once_that_draws_is_played
    assert_played(/asks the game's `fill_rect`/) do
      screen :bitmap
      game_loop { once { fill_rect 0, 0, 2, 2, :white } }
    end
  end

  # --- a block's names are its own inside it alone ---

  def test_a_once_that_sets_a_local_after_a_block_whose_parameter_had_its_name_is_played
    agrees("q = 5; once { [1].each { |q| }; q = 7; 3 }; m = q", reads: %i[m n], passes: 3, on: COMPILER) do
      q = 5
      m = n = 0
      game_loop do
        n = once do
          [1].each { |q| } # rubocop:disable Lint/ShadowingOuterLocalVariable -- the name the case is about
          q = 7
          3
        end
        m = q
      end
    end
  end

  def test_a_once_that_adds_to_a_local_after_a_block_whose_parameter_had_its_name_is_played
    agrees("m = q; once { [1].each { |q| }; q += 1; q }", reads: %i[m n], passes: 3, on: COMPILER) do
      q = 5
      m = n = 0
      game_loop do
        m = q
        n = once do
          [1].each { |q| } # rubocop:disable Lint/ShadowingOuterLocalVariable -- the name the case is about
          q += 1
          q
        end
      end
    end
  end

  def test_a_once_that_sets_a_local_after_a_block_local_of_its_name_is_played
    agrees("once { [1].each { |x; q| q = x }; q = 7; 3 }", reads: %i[m n], passes: 3, on: COMPILER) do
      q = 5
      m = n = 0
      game_loop do
        m = q
        n = once do
          [1].each { |x; q| q = x }
          q = 7
          3
        end
      end
    end
  end

  def test_a_once_that_pushes_onto_a_list_after_a_block_whose_parameter_had_its_name_is_played
    agrees("m = q.size; once { [5].each { |q| }; q << 1; 0 }", reads: %i[m n], passes: 3, on: COMPILER) do
      q = [0]
      m = n = 0
      game_loop do
        m = q.size
        n = once do
          [5].each { |q| } # rubocop:disable Lint/ShadowingOuterLocalVariable -- the name the case is about
          q << 1
          0
        end
      end
    end
  end

  def test_a_once_that_sets_a_field_after_a_block_whose_parameter_had_its_name_is_played
    refused("m = q.v; once { [Box.new].each { |q| }; q.v = 9; 0 }", /because it changes `@v` of an object it did not make/, on: :compiled) do
      q = AllowBox.new(1)
      m = n = 0
      game_loop do
        m = q.v
        n = once do
          [AllowBox.new].each { |q| } # rubocop:disable Lint/ShadowingOuterLocalVariable -- the name the case is about
          q.v = 9
          0
        end
      end
    end
  end

  # A once that sets a local nothing reads answers as Ruby does whether it runs as the game plays or while building,
  # so where the list let it through, only the check after the once ran would see the change.
  def test_a_once_that_sets_a_local_nothing_reads_is_played
    agrees("x = 0; n = once { x = 1; 2 }", reads: %i[n], passes: 3, on: COMPILER) do
      x = 0
      n = 0
      x += 0
      game_loop do
        n = once do
          x = 1
          2
        end
      end
    end
  end

  def test_ordinary_writes_and_core_methods_on_plain_values_are_made_while_building
    game = proc do
      n = 0
      game_loop do
        n = once do
          list = [3, 1, 2]
          list[0] = 4
          list[1] += 5
          table = {}
          table[:a] = 1
          first, second = 1, 2 # rubocop:disable Style/ParallelAssignment -- the shape the case is about
          pairs = list.dup.reverse.sort.zip([7, 8, 9])
          grid = [[1, 2], [3]].flatten
          filled = Array.new(2, 0).fill(6)
          filled.concat([1])
          slices = 0
          list.each_slice(2) { |slice| slices += slice.size }
          root = Math.sqrt(16).floor
          power = 2**3
          [list.sum, table.size, first + second, pairs.sum { |one, other| one + other }, grid.size, filled.size, slices, root, 7.div(2), list.index(4) ? 1 : 0,
           3.between?(1, 5) ? 1 : 0, [power].size].sum
        end
      end
    end
    agrees("a[i] = v, a[i] += 1, h[k] = v, a, b = 1, 2, dup, reverse, sort, zip, flatten, fill, concat, each_slice, Math.sqrt",
           reads: %i[n], passes: 2, on: COMPILER, &game)
    assert_built { screen :bitmap; instance_exec(&game) } # rubocop:disable Style/Semicolon -- one line of setup before the game
  end

  def test_a_once_that_writes_a_part_into_a_list_of_numbers_is_played
    assert_played(/calls `\[\]=` with what it cannot read/) { game_loop { once { [1][0] = AllowNoisy.new } } }
  end

  def test_a_once_that_adds_up_parts_a_block_gives_is_played
    assert_played(/adds up what may add itself its own way/) { game_loop { once { [1].sum { AllowNoisy.new } } } }
  end
end
