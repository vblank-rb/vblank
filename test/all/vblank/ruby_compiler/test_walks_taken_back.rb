# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What the compiler walks to find out and then takes back (PerFrameVerbs#undo_to): the right side of
# `||`, or a loop walked as rounds that are all known. Nothing of such a walk may reach the game,
# and what comes after the line that decides it is not walked for nothing.
class TestWalksTakenBack < Minitest::Test
  include RubyAnswers

  # The loop is walked as three known rounds, taken back at the `break`, and walked again as the
  # game's. From the second call on, each of the two walks is lent the variables that the call
  # before was done with: one for `rung`, and one for the `rung` of the ladder above, which is asked
  # while the first is still to be read.
  class Ladder
    attr_reader :total

    def initialize(upper = nil)
      @upper = upper
      @turn = 0
      @total = 0
    end

    def climb
      @turn += 1
      @total = rungs(@turn)
      @total += rungs(@turn + 1) * 10
      @total += rungs(@turn + 2) * 100
    end

    def rungs(count)
      sum = 0
      3.times do |step|
        rung = count + step
        rung += 1 if count == 2
        break if rung == 6

        sum += @upper.rungs(rung) if @upper
        sum += rung
      end
      sum
    end
  end

  # A variable lent twice by one call, to the walk taken back and to the one that stays, is free
  # once when the call ends. Free twice, it would hold `rung` for a ladder and for the one above it.
  def test_a_variable_lent_in_a_walk_taken_back_is_lent_to_one_call_at_a_time
    agrees("a loop walked twice, with a call of the same method inside it", reads: %i[total], passes: 9, on: COMPILER) do
      ladder = Ladder.new(Ladder.new)
      total = 0
      game_loop do
        ladder.climb
        total = ladder.total
      end
    end
  end

  # The second call and the third keep their locals where the first kept them, though each walks its
  # loop twice.
  def test_a_variable_lent_in_a_walk_taken_back_is_lent_again
    one, three = [1, 3].map do |calls|
      program = built_program(:compiled) do
        ladder = Ladder.new
        total = 0
        game_loop do
          total = 0
          calls.times { |call| total += ladder.rungs(total + call) }
        end
      end
      variables_made_in(program).size
    end

    assert_equal one, three, "variables the build made for the locals of one call, and of three"
  end

  # Reads two tables at places kept in locals, the second only where the first did not answer. Until
  # a build knows the first place is inside its table, the walk of `near` is left at the check of
  # it, and never gets to `far`.
  class Lookout
    FIVE = [3, 1, 4, 0, 2].freeze
    MANY = Array.new(33) { |i| ((i * 7) + 2) % 33 }.freeze

    attr_reader :found

    def initialize
      @found = 0
      @turn = 0
      @five = 0
      @many = 0
    end

    def near
      place = @five
      FIVE[place] == @turn || far
    end

    def far
      place = @many
      MANY[place] == @turn || both
    end

    def both
      place = @many
      MANY[place] + FIVE[@five] == @turn
    end

    def step
      @found += 1 if @turn == 2 || near
      @turn = (@turn + 1) % 9
      @five = (@five + 1) % 5
      @many = (@many + 2) % 33
    end
  end

  # So each build walks `far` another number of times. What one found of `far`'s place still has to
  # be known of it in the next, or its check stays, and the test is built as branches for it.
  def test_a_place_met_in_walks_taken_back_is_known_in_the_next_build
    game = proc do
      lookout = Lookout.new
      found = 0
      game_loop do
        lookout.step
        found = lookout.found
      end
    end

    agrees("two tables read in one test", reads: %i[found], passes: 40, on: COMPILER, &game)
    assert_equal 1, built_program(:compiled, &game).walk.count { |node| node.kind == :if }, "branches"
  end

  # A test whose right sides are walked more often in the builds that know fewer bounds.
  class Finder
    FIVE = [3, 1, 4, 0, 2].freeze
    TWELVE = Array.new(12) { |i| ((i * 3) + 4) % 12 }.freeze
    MANY = Array.new(33) { |i| ((i * 7) + 2) % 33 }.freeze

    attr_reader :found

    def initialize
      @found = 0
      @turn = 0
      @other = 0
    end

    def look(place)
      five = @other % 5
      _next = FIVE[five]
      _most = MANY[(place > five ? five : place)] + 0 # Used at once, so no build tries it as nil
      TWELVE[place] + TWELVE[place]
    end

    def step
      @found += 1 if @turn == 2 || ((@turn != @other ? @other : @other) == @turn || look(@other) != @other)
      @turn += 1
      @other += 1 if @other < 11
    end
  end

  # A variable lent to a walk taken back is free again for the walk in its place, so the calls after
  # it are lent the same ones whether or not there was such a walk, and a bound found of one in one
  # build is of the same one in the next.
  def test_a_walk_taken_back_moves_no_later_call_to_another_variable
    Thread.current[:builds] = 0
    built_program(:compiled) do
      Thread.current[:builds] += 1
      screen :bitmap
      finder = Finder.new
      game_loop do
        finder.step
        draw_rect_at finder.found % 200, 8, 1, 1, :white
      end
    end

    assert_operator Thread.current[:builds], :<=, 3
  end

  # Asks three times of the square it stands on, nil past the last one, the second and third time
  # only where Ruby gets to them. Each asking keeps the square in a local, so each walk of it makes
  # a variable for the number and one for the nil, before the first line that is more than a copy.
  class Ledge
    attr_reader :found

    def initialize
      @squares = [1, 0, 2]
      @square = nil
      @at = 0
      @found = 0
    end

    def step
      @square = @squares[@at]
      @found += 1 if gone?(1) || gone?(2) || gone?(3)
      @squares[0] = 1 - @squares[0]
      @at = (@at * 2) + 1
      @at = 0 if @at > 3
    end

    def gone?(time)
      square = @square
      square = 1 if @at == time
      return true if square.nil?

      square == 2
    end
  end

  def test_the_squares_a_ledge_finds
    agrees("a || b || c, each keeping a number that may be nil", reads: %i[found], passes: 9, on: COMPILER) do
      ledge = Ledge.new
      found = 0
      game_loop do
        ledge.step
        found = ledge.found
      end
    end
  end

  def test_a_walk_taken_back_leaves_no_variable_behind
    program = built_program(:compiled) do
      ledge = Ledge.new
      game_loop do
        ledge.step
        draw_rect_at ledge.found, 8, 1, 1, :white
      end
    end

    assert_empty variables_only_started(program), "variables that start at power-on and that nothing reads or writes"
  end

  # Its purse starts with seven, and is first met on the right side of an `||`.
  class Buyer
    attr_reader :bought

    def initialize
      @turn = 0
      @bought = 0
      @purse = 7
    end

    def step
      @turn += 1
      @bought += 1 if @turn == 2 || paid?(2)
    end

    def paid?(price)
      return false if @purse < price

      @purse -= price
      true
    end
  end

  def test_a_field_first_met_in_a_walk_taken_back_keeps_its_start
    agrees("a field that starts at 7, first read right of ||", reads: %i[bought], passes: 7, on: COMPILER) do
      buyer = Buyer.new
      bought = 0
      game_loop do
        buyer.step
        bought = buyer.bought
      end
    end
  end

  # Asks that do something first and then ask +deeper?+, whose walks are counted.
  class Asker
    attr_reader :asked

    def initialize
      @asked = 0
      @depth = 0
    end

    def odd?(number)
      @asked += 1
      deeper?(number)
    end

    def both?(number)
      odd?(number) || odd?(number + 1)
    end

    def deeper?(number)
      @depth = number
      @depth % 5 == 3
    end
  end

  def test_the_right_side_of_an_or_is_walked_no_further_than_the_line_that_decides_it
    walks = walks_of(:deeper?) do
      asker = Asker.new
      turn = 0
      game_loop do
        turn += 1 if asker.both?(turn) || asker.both?(turn + 2)
        turn += 1
        draw_rect_at asker.asked % 200, 8, 1, 1, :white
      end
    end

    assert_equal 4, walks, "walks of a method that four calls reach"
  end

  def test_the_tests_of_an_if_are_walked_no_further_than_the_one_that_decides_it
    walks = walks_of(:deeper?) do
      asker = Asker.new
      turn = 0
      game_loop do
        turn += 1
        turn = 0 if asker.odd?(turn) && asker.odd?(turn + 5) && asker.odd?(turn + 10)
        draw_rect_at asker.asked % 200, 8, 1, 1, :white
      end
    end

    # Three calls reach it, and the first is walked again: once to find that the test after it is a
    # branch, and once in the branch.
    assert_equal 4, walks, "walks of a method that three calls reach"
  end

  def test_what_the_askers_find
    agrees("|| and && of calls that do something, one inside another", reads: %i[turn asked], passes: 14, on: COMPILER) do
      asker = Asker.new
      turn = asked = 0
      game_loop do
        turn += 1 if asker.both?(turn) || asker.both?(turn + 2)
        turn += 1
        turn = 0 if asker.odd?(turn) && asker.odd?(turn + 5) && asker.odd?(turn + 10)
        asked = asker.asked
      end
    end
  end

  # Adds and compares a number read before a test whose right side changes it, and hands a method a
  # block whose own test is one part of that method's.
  class Till
    attr_reader :total

    def initialize
      @coins = 3
      @total = 0
      @turn = 0
    end

    def step
      @turn += 1
      @total = (@coins * 2) + (@turn == 2 || even_after?(1) ? 1 : 0)
      @total += 100 if (@coins * 3) > (@turn == 4 || even_after?(3) ? 30 : 40)
      @total += 1000 if both?(@turn) { |number| number > 2 && even_after?(number) } && even_after?(4)
    end

    def even_after?(number)
      @coins += number
      @coins.even?
    end

    def both?(number)
      return true if yield(number) && even_after?(1)

      false
    end
  end

  def test_what_a_till_adds_up
    agrees("a number read before the right side that changes it", reads: %i[total], passes: 12, on: COMPILER) do
      till = Till.new
      total = 0
      game_loop do
        till.step
        total = till.total
      end
    end
  end

  # Keeps foes that are let go as it plays. Its first line asks a question whose right side is
  # walked and taken back, or is the test of a loop.
  WaveFoe = Struct.new(:hp)

  class Wave
    attr_reader :found

    def initialize
      @found = 0
      @turn = 0
      @luck = 1
      @foes = Array.new(3, capacity: 12) { |i| WaveFoe.new(i + 1) }
    end

    def lucky?(number)
      @luck = (@luck + number) % 9
      @luck > 2
    end

    def met? = @foes.any? { |foe| foe.hp.zero? || lucky?(foe.hp) }

    def cleared?(most)
      @foes.reject! { |foe| foe.hp > most }
      @foes.empty?
    end

    def step
      @found += 1 if met? && (@turn == 2 || cleared?(@turn))
      @foes << WaveFoe.new(@turn + 1) if @foes.size < 5
      @turn = (@turn + 1) % 5
    end

    def grown?
      @foes << WaveFoe.new(@turn + 1)
      @turn += 1
      @foes.size < 5
    end

    def clear
      @foes.reject! { |foe| foe.hp < 900 }
      @found += @turn
    end
  end

  # Room for a foe let go is free in the next pass, which the game knows by a count of its passes.
  # The count goes up at the top of the pass, where the first line starts too, and stays there
  # whatever is done with that line.
  def test_foes_let_go_leave_room_for_more_for_as_long_as_the_game_plays
    agrees("a first line with a walk taken back", reads: %i[found], passes: 60, on: COMPILER) do
      wave = Wave.new
      found = 0
      game_loop do
        wave.step
        found = wave.found
      end
    end
    agrees("a while as the first line", reads: %i[found], passes: 40, on: COMPILER) do
      wave = Wave.new
      found = 0
      game_loop do
        nil while wave.grown?
        wave.clear
        found = wave.found
      end
    end
  end

  # An object of a class with a room, made by setup and first met on the right side of an `||`. Its
  # place in the room, and what it holds, are set at power-on from wherever it is first met.
  class Coin
    attr_reader :worth

    def initialize(worth)
      @worth = worth
    end
  end

  class Pocket
    attr_reader :found, :spare

    def initialize
      @spare = Coin.new(7)
    end

    def find
      @found ||= Coin.new(4)
    end
  end

  def test_an_object_first_met_in_a_walk_taken_back_starts_as_setup_made_it
    agrees("(pocket.found || pocket.spare).worth", reads: %i[worth], passes: 4, on: COMPILER) do
      pocket = Pocket.new
      given = nil
      turn = 0
      worth = 0
      game_loop do
        turn += 1
        given = Coin.new(turn) if turn == 2
        pocket.find if turn > 2
        worth = (pocket.found || pocket.spare).worth
        worth += 100 if given
      end
    end
  end

  private

  # The variables +program+ sets before the game starts and names nowhere else.
  def variables_only_started(program)
    starts = program.children.select { |node| node.kind == :set }
    named = program.children.reject { |node| starts.include?(node) }.flat_map { |node| node.walk.to_a }.flat_map { |node| node.attrs.values.flatten.grep(Symbol) }
    starts.map(&:var) - named
  end

  # The variables of the build's own that +program+ writes.
  def variables_made_in(program)
    written = program.walk.select { |node| node.kind == :set }.map(&:var).uniq
    written.select { |name| name.start_with?(VBlank::IR::Build::KEPT_VARIABLE_PREFIX) }
  end

  # How many times the last build of +game+ walks a call of the method +name+.
  def walks_of(name, &game)
    Ractor.current[:walks_counted] = 0
    trace = TracePoint.new(:call) do |point|
      case point.method_id
      when :start_compiling then Ractor.current[:walks_counted] = 0
      when :walk_method then Ractor.current[:walks_counted] += 1 if point.binding.local_variable_get(:method).name == name
      end
    end
    trace.enable(target_thread: Thread.current) { built_program(:compiled, &game) }
    Ractor.current[:walks_counted]
  end
end
