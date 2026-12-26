# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

require_relative "../../../ruby_answers_parts"

SelfCallPoint = Struct.new(:x, :y)
SelfCallMark = Struct.new(:x)

# One of many objects that setup makes, each of which the build knows apart.
class SelfCallTile
  attr_reader :worth

  def initialize(worth) = @worth = worth
end

# Methods that call themselves, each a method of its own.
class SelfCaller
  attr_reader :sum, :step

  def initialize
    @sum = 0
    @grid = Array.new(8, 0)
    @step = 0
    @cells = [3, 1, 4, 1, 5, 9, 2, 6]
  end

  # Inside its own argument.
  def nested(n) = n > 20 ? n - 3 : nested(nested(n + 4))

  def worth_down(tile, n) = n <= 0 ? tile.worth : worth_down(tile, n - 1) + 1

  # A new object at every call, as Ruby makes one.
  def wrapped(tile, n) = n <= 0 ? tile.worth : wrapped(SelfCallTile.new(tile.worth + 1), n - 1)

  # A list the build knows, longer at every call.
  def longer(list, n) = n <= 0 ? list.size : longer(list + [1], n - 1)

  # Twice in one sum.
  def fib(n)
    return n if n < 2

    fib(n - 1) + fib(n - 2)
  end

  # Two that call each other.
  def even_steps(n)
    return @sum if n <= 0

    @sum += 2
    odd_steps(n - 1) + n
  end

  def odd_steps(n)
    return @sum * 3 if n <= 0

    @sum += 1
    even_steps(n - 1) - n
  end

  # Ways out of a loop that calls itself.
  def first_over(least, from)
    @cells.each_with_index do |cell, at|
      next if at < from
      return cell if cell > least

      found = first_over(least - cell, at + 1)
      return (found * 10) + at if found > 0
    end
    0
  end

  # +extra+ is set on one way through, and is nil on the other.
  def sometimes(n)
    return 0 if n <= 0

    extra = n * 5 if n.even?
    deeper = sometimes(n - 1)
    extra.nil? ? deeper + 1 : deeper + extra
  end

  # The field is a number the build knows at the first call, and another at the inner one.
  def stepped(n)
    now = @step
    @step += 1
    return now if n <= 0

    (now * 10) + stepped(n - 1) + @step
  end

  def start_stepping(n)
    @step = 4
    stepped(n)
  end

  # Each call's own Array.
  def best(n, seed)
    return seed if n <= 0

    moves = []
    moves << (seed + n)
    moves << (seed * n)
    deeper = best(n - 1, seed + 1)
    moves[0] + (moves[1] * 10) + deeper
  end

  def twice(n, seed)
    return seed if n <= 0

    moves = []
    moves << (seed + n)
    moves << twice(n - 1, seed + 1)
    two = twice(n - 1, seed + 2)
    (moves[0] * 3) + (moves[1] * 5) + two + moves.size
  end

  def filled(n, seed)
    return seed if n <= 0

    row = Array.new(3, seed + n)
    row[n % 3] = seed
    deeper = filled(n - 1, seed + 1)
    row[0] + (row[1] * 7) + (row[2] * 49) + deeper
  end

  def looped(n, seed)
    return seed if n <= 0

    moves = []
    3.times { |i| moves << (seed + i) }
    total = 0
    moves.each { |move| total += looped(n - 1, move) }
    total + moves.size
  end

  def copied(n, cells)
    return cells[0] + (cells[1] * 7) + (cells[2] * 49) if n <= 0

    copy = cells.dup
    copy[n % 3] += n
    copied(n - 1, copy) + copy[0] + (copy[1] * 3)
  end

  # One Array handed down through every call.
  def marked(n, cells)
    return cells.sum if n <= 0

    was = cells[n % 3]
    cells[n % 3] = n
    deeper = marked(n - 1, cells)
    cells[n % 3] = was
    deeper + was
  end

  # An object of its own at each call, read after the inner one.
  def pointed(n, seed)
    return seed if n <= 0

    point = SelfCallPoint.new(n, seed)
    deeper = pointed(n - 1, seed + 2)
    point.x += deeper
    point.x + (point.y * 3)
  end

  # A local that is nil at some calls, and one that holds a number at some and true at others.
  def maybe(n)
    return 1 if n <= 0

    half = n.even? ? n * 2 : nil
    mark = (n % 3).zero? ? true : n
    deeper = maybe(n - 1)
    deeper += half.nil? ? 100 : half
    mark == true ? deeper + 1000 : deeper + mark
  end

  # A local that holds an object of either of two classes.
  def either(n)
    return 0 if n <= 0

    held = n.even? ? SelfCallPoint.new(n, 1) : SelfCallMark.new(n)
    deeper = either(n - 1)
    deeper + held.x
  end

  # A Hash made at every call, read after the inner one.
  def tallied(n)
    return 0 if n <= 0

    tally = { low: n, high: n * 10 }
    deeper = tallied(n - 1)
    tally[:low] += deeper
    tally[:low] + tally[:high]
  end

  # a -> long -> a, long is moved into a routine
  def outer(n)
    return n if n <= 0

    mine = n * 3
    got = long(n, mine)
    got + mine
  end

  def long(n, given)
    before = given + 1
    @grid[0] = n; @grid[1] = n + 1; @grid[2] = n + 2; @grid[3] = n + 3; @grid[4] = n + 4; @grid[5] = n; @grid[6] = n; @grid[7] = n
    @grid[0] += n; @grid[1] += n; @grid[2] += n; @grid[3] += n; @grid[4] += n; @grid[5] += n; @grid[6] += n; @grid[7] += n
    @grid[0] += 2; @grid[1] += 2; @grid[2] += 2; @grid[3] += 2; @grid[4] += 2; @grid[5] += 2; @grid[6] += 2; @grid[7] += 2
    @grid[0] ^= 2; @grid[1] ^= 2; @grid[2] ^= 2; @grid[3] ^= 2; @grid[4] ^= 2; @grid[5] ^= 2; @grid[6] ^= 2; @grid[7] ^= 2
    @grid[0] += 5; @grid[1] += 5; @grid[2] += 5; @grid[3] += 5; @grid[4] += 5; @grid[5] += 5; @grid[6] += 5; @grid[7] += 5
    @grid[0] += 6; @grid[1] += 6; @grid[2] += 6; @grid[3] += 6; @grid[4] += 6; @grid[5] += 6; @grid[6] += 6; @grid[7] += 6
    deeper = outer(n - 1)
    after = deeper * 2
    after += 1 if deeper.odd?
    after + before + n
  end

  # a helper called from two places of the method, that calls the method
  def two_ways(n)
    return 1 if n <= 0

    a = mid(n, 1)
    b = mid(n, 2)
    (a * 2) + b + n
  end

  def mid(n, by)
    keep = n * by
    down = two_ways(n - by)
    keep + (down % 1000)
  end

  def spoken(n)
    return 0 if n <= 0

    said = "n #{n}"
    deeper = spoken(n - 1)
    said == "n #{n}" ? deeper + 10 : deeper + 1
  end

  def remembered(n)
    return 0 if n <= 0

    @best ||= n * 7
    deeper = remembered(n - 1)
    deeper + @best
  end

  def tabled(n)
    return 0 if n <= 0

    t = {}
    t[n % 3] = n
    deeper = tabled(n - 1)
    deeper + (t[n % 3] || 50)
  end

  def looped_twice(n)
    return 1 if n <= 0

    sum = 0
    [1, 2].each_with_index do |v, i|
      2.times do |j|
        next if j == 1 && n.even?

        sum += looped_twice(n - 1) * v
        sum += i + j
      end
    end
    sum
  end

  def in_a_while(n)
    i = 0
    sum = n
    while i < n
      sum += in_a_while(i)
      i += 1
    end
    sum
  end

  def half(n, by)
    return 0.0 if n <= 0

    mine = by * 0.5
    deeper = half(n - 1, by + 1)
    deeper + mine
  end

  def picked(n)
    return 1 if n <= 0

    here = [n, n * 2, n * 5]
    at = n % 3
    deeper = picked(n - 1)
    deeper + here[at]
  end

  def walked(n)
    return 1 if n <= 0

    sum = 0
    [n, n * 2, n * 5].each { |v| sum += walked(n - 1) + v }
    sum
  end

  def tally_passed(n)
    return 1 if n <= 0

    t = { low: n, high: 0 }
    t[:high] = n * 4
    deeper = tally_passed(n - 1)
    deeper + tally_of(t)
  end

  def tally_of(tally) = tally[:low] + tally[:high]

  def handed_down(n, held)
    return held.x if n <= 0

    mine = SelfCallPoint.new(n + held.y, held.x)
    deeper = handed_down(n - 1, mine)
    deeper + mine.x + (held.x * 2)
  end

  # The Array its helper makes is done with before the call.
  def helped(n)
    return 0 if n <= 0

    most = most_of_three(n)
    helped(n - 1) + most
  end

  def most_of_three(n)
    three = []
    3.times { |i| three << ((n * (i + 2)) % 7) }
    three.max
  end

  # How deep it goes, and nothing else.
  def down(n)
    return 0 if n <= 1

    down(n - 1) + 1
  end

  def down_twice(n) = down(n) + down(n + 1)

  def look_and_wait(n, game)
    return n if n <= 0

    game.wait_vblank if n % 3 == 0
    look_and_wait(n - 1, game) + n
  end
end

# A player that looks ahead by calling itself: take one, two or three from three heaps, and the one
# who takes the last wins. It changes one board and changes it back.
class HeapPlayer
  attr_reader :heap, :taken, :looked

  def initialize
    @heaps = [0, 0, 0]
    @heap = @taken = @looked = 0
  end

  def set(first, second, third)
    @heaps[0] = first
    @heaps[1] = second
    @heaps[2] = third
  end

  def choose(ahead)
    @looked = 0
    best = -100
    3.times do |at|
      1.upto(3) do |count|
        next if @heaps[at] < count

        @heaps[at] -= count
        worth = -look(ahead, -100, 100)
        @heaps[at] += count
        next unless worth > best

        best = worth
        @heap = at
        @taken = count
      end
    end
    best
  end

  def look(ahead, sure, limit)
    @looked += 1
    return -10 - ahead if @heaps[0] + @heaps[1] + @heaps[2] == 0
    return @heaps[0] ^ @heaps[1] ^ @heaps[2] if ahead == 0

    3.times do |at|
      1.upto(3) do |count|
        next if @heaps[at] < count

        @heaps[at] -= count
        worth = -look(ahead - 1, -limit, -sure)
        @heaps[at] += count
        return worth if worth >= limit

        sure = worth if worth > sure
      end
    end
    sure
  end

  # +ply+ is how many moves were made. A win in fewer is worth more.
  def to_the_end(ply)
    best = ply - 50
    at = 0
    while at < 3
      if @heaps[at] > 0
        @heaps[at] -= 1
        worth = -to_the_end(ply + 1)
        @heaps[at] += 1
        best = worth if worth > best
      end
      at += 1
    end
    best
  end
end

# Methods that call themselves to a depth only play knows, held to Ruby's answers on every build.
class TestSelfCalls < Minitest::Test
  include RubyAnswers

  def test_a_call_inside_its_own_argument
    agrees "f(f(n + 4))", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 3
        a = m.nested(k)
      end
    end
  end

  def test_two_calls_in_one_sum
    agrees "f(n - 1) + f(n - 2)", reads: %i[a k], passes: 9 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.fib(k)
      end
    end
  end

  def test_two_methods_that_call_each_other
    agrees "two methods in turn", reads: %i[a b s k], passes: 6 do
      m = SelfCaller.new
      a = b = s = k = 0
      game_loop do
        k += 1
        a = m.even_steps(k)
        b = m.odd_steps(k + 1)
        s = m.sum
      end
    end
  end

  def test_a_way_out_from_inside_a_loop_that_calls_itself
    agrees "return from a loop", reads: %i[a k], passes: 6 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 3
        a = m.first_over(k, k % 3)
      end
    end
  end

  def test_a_local_not_set_on_every_way_through_is_nil
    agrees "a local set on one side", reads: %i[a k], passes: 6 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.sometimes(k)
      end
    end
  end

  def test_a_field_known_at_the_first_call_alone
    agrees "a field that counts the calls", reads: %i[a s k], passes: 4 do
      m = SelfCaller.new
      a = s = k = 0
      game_loop do
        k += 1
        a = m.start_stepping(k)
        s = m.step
      end
    end
  end

  def test_an_array_made_by_each_call_of_a_known_depth_is_its_own
    agrees "moves = [] at a known depth", reads: %i[a b c d e k], passes: 3 do
      m = SelfCaller.new
      cells = [1, 2, 3]
      a = b = c = d = e = k = 0
      game_loop do
        k += 1
        cells[k % 3] += 1
        a = m.best(3, k)
        b = m.twice(3, k)
        c = m.filled(3, k)
        d = m.looped(2, k)
        e = m.copied(3, cells)
      end
    end
  end

  # Each call's Array would have to be kept while the inner call makes its own.
  def test_an_array_made_by_each_call_of_a_depth_only_play_knows_is_refused
    %i[best twice filled looped].each do |name|
      refused "#{name}, to a depth the game works out", /`#{name}` calls itself.*makes an Array/m do
        m = SelfCaller.new
        a = k = 0
        game_loop do
          k += 1
          a = case name
              when :best then m.best(k, k)
              when :twice then m.twice(k, k)
              when :filled then m.filled(k, k)
              else m.looped(k, k)
              end
        end
      end
    end
  end

  def test_an_object_made_by_each_call_is_its_own
    agrees "a Struct made at every call", reads: %i[a k], passes: 5 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.pointed(k, k)
      end
    end
  end

  def test_a_local_that_is_nil_or_of_another_kind_at_some_calls
    agrees "a local that may be nil", reads: %i[a k], passes: 6 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.maybe(k)
      end
    end
  end

  def test_a_local_that_holds_an_object_of_either_class
    agrees "a local of either class", reads: %i[a k], passes: 6 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.either(k)
      end
    end
  end

  def test_a_hash_made_by_each_call_is_its_own
    agrees "a Hash made at every call", reads: %i[a k], passes: 6 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.tallied(k)
      end
    end
  end

  def test_a_long_method_in_the_middle_of_the_circle
    agrees "a method long enough for a routine", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.outer(k)
      end
    end
  end

  def test_a_helper_called_twice_that_calls_the_method
    agrees "a helper called twice", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.two_ways(k)
      end
    end
  end

  def test_text_with_a_number_in_it_kept_across_the_call
    agrees "text made at every call", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.spoken(k)
      end
    end
  end

  def test_a_field_given_its_number_once
    agrees "a field kept by ||=", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.remembered(k)
      end
    end
  end

  def test_a_hash_given_a_key_the_game_works_out
    agrees "a Hash with a worked-out key", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.tabled(k)
      end
    end
  end

  def test_a_loop_in_a_loop_that_calls_itself
    agrees "a loop in a loop", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.looped_twice(k)
      end
    end
  end

  def test_a_while_loop_that_calls_itself
    agrees "a while loop", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.in_a_while(k)
      end
    end
  end

  def test_a_fraction_kept_across_the_call
    agrees "a fraction", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = (m.half(k, k) * 4).to_i
      end
    end
  end

  def test_an_object_made_by_one_call_and_handed_to_the_next
    agrees "an object handed down", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.handed_down(k, SelfCallPoint.new(k, 3))
      end
    end
  end

  # In Ruby each call makes its own. The build keeps one for them all, so it refuses these.
  def test_an_array_read_after_the_call_is_refused
    refused "an Array read after the call", /`picked` calls itself, and makes an Array that it still reads/ do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.picked(k)
      end
    end
  end

  def test_an_array_walked_by_a_loop_that_calls_itself_is_refused
    refused "an Array walked by the loop", /`walked` calls itself, and makes an Array that it still reads/ do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.walked(k)
      end
    end
  end

  def test_a_hash_a_helper_is_handed_after_the_call_is_refused
    refused "a Hash handed on after the call", /`tally_passed` calls itself, and makes a Hash that it still reads/ do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.tally_passed(k)
      end
    end
  end

  def test_an_array_a_helper_has_done_with_before_the_call
    agrees "a helper that makes an Array", reads: %i[a k], passes: 5 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.helped(k)
      end
    end
  end

  # The timer can stop the game part way through the same method.
  def test_a_method_that_calls_itself_run_by_the_game_and_by_a_timer_is_refused
    refused "a timer that runs the method the game is in", /`fib` calls itself, and a timer's `on_tick` runs it/ do
      m = SelfCaller.new
      a = b = k = 0
      timer(:beat, per_second: 4).on_tick { b = m.fib(k) }
      game_loop do
        k += 1
        a = m.fib(k)
      end
    end
  end

  # A row bend is run beside the game too, as the game wakes for each frame. The refusal names the
  # file and the line, not the path to it.
  def test_a_method_that_calls_itself_run_by_the_game_and_by_a_row_bend_is_refused
    refused "a bend that runs the method the game is in",
            /\Atest_self_calls\.rb:\d+: `fib` calls itself, and the block of `scroll_each_row` runs it/ do
      m = SelfCaller.new
      a = k = 0
      screen :tiled
      image(:answer_brick, "#" => :red) { "########\n" * 8 }
      tiles :answer_wall, "#" => :answer_brick
      land = background :answer_land, tiles: :answer_wall, map: Array.new(20, "#" * 30)
      land.scroll_each_row { |row| m.fib(row & 3) }
      game_loop do
        k += 1
        a = m.fib(k & 7)
      end
    end
  end

  # A lambda that calls itself is walked into itself without end, so it is refused by the line.
  def test_a_lambda_that_calls_itself_is_refused
    refused "a lambda that sums by calling itself", /test_self_calls\.rb:\d+: A lambda or a proc that calls itself/ do
      def total(n)
        sum = nil
        sum = ->(x) { x <= 0 ? 0 : x + sum.call(x - 1) }
        sum.call(n)
      end
      a = k = 0
      game_loop do
        k += 1
        a = total(k)
      end
    end
  end

  # An object made before is not made to answer it, and the refusal says what was given back.
  def test_a_method_that_calls_itself_and_gives_back_an_object_made_before_is_refused
    words = /`which`, which calls itself and gives back an object/
    refused "a point of setup answered from a test", words do
      def which(n)
        return @low if n <= 0
        return @high if n % 3 == 0

        which(n - 1)
      end
      @low = AnswerPlain.new(0, 1)
      @high = AnswerPlain.new(2, 3)
      a = k = 0
      game_loop do
        k += 1
        a = which(k).x
      end
    end
    refused "a point of setup found, or else the inner call's", words do
      def which(n)
        return nil if n <= 0

        @points.find { |point| point.x == n } || which(n - 2)
      end
      @points = [AnswerPlain.new(1, 2), AnswerPlain.new(2, 3)]
      a = k = 0
      game_loop do
        k += 1
        a = (point = which(k)) ? point.y : 55
      end
    end
    refused "a list of setup answered beside the inner call", words do
      def which(n) = n <= 0 ? @cells : which(n - 1)
      @cells = [4, 7, 1]
      a = k = 0
      game_loop do
        k += 1
        a = which(k)[1]
      end
    end
  end

  def test_a_method_that_calls_itself_and_waits_is_refused
    refused "a wait in the middle of the calls", /`look_and_wait` calls itself, and waits for the next frame/ do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.look_and_wait(k, self)
      end
    end
  end

  # The message for two funcs says what to write in their place: the game loop picks the next one.
  def test_two_funcs_that_call_each_other_and_wait_are_refused
    refused "a title and a play that call each other", /:title and :play call each other.*`case mode`/m do
      screen :tiled
      func :title do
        hold_frame
        call :play
      end
      func :play do
        hold_frame
        call :title
      end
      k = 0
      game_loop do
        k += 1
        call :title if k == 1
      end
    end
  end

  def test_a_method_that_calls_itself_and_gives_back_an_object_is_refused
    refused "a point worked out from the one before", /`walked`, which calls itself and gives back an object/ do
      def walked(n)
        return AnswerPlain.new(0, 1) if n <= 0

        before = walked(n - 1)
        AnswerPlain.new(n + before.x, before.y)
      end
      a = k = 0
      game_loop do
        k += 1
        a = walked(k).x
      end
    end
  end

  # A verb's block is one place in the program, and a call that comes back would open it again
  # inside itself.
  def test_a_call_of_itself_inside_once_a_frame_is_refused
    refused "once_a_frame", /`down` calls itself from inside the block of `once_a_frame`.*call of `down` out of the block/m do
      def down(n)
        return 0 if n <= 0

        once_a_frame { down(n - 1) }
        n
      end
      a = k = 0
      game_loop do
        k += 1
        a = down(k)
      end
    end
  end

  def test_a_call_of_itself_inside_each_pass_is_refused
    refused "each_pass", /`down` calls itself from inside the block of `each_pass`.*call of `down` out of the block/m do
      def down(n)
        return 0 if n <= 0

        t = 0
        each_pass { t += down(n - 1) }
        t
      end
      a = k = 0
      game_loop do
        k += 1
        a = down(k)
      end
    end
  end

  def test_a_call_of_itself_inside_inside_is_refused
    refused "inside", /`down` calls itself from inside the block of `inside`.*call of `down` out of the block/m do
      def down(n)
        return if n <= 0

        inside(0, 0, 10, 10) { down(n - 1) }
      end
      k = 0
      game_loop do
        k += 1
        down(k)
      end
    end
  end

  # The block writes a local of the method, so its answer is asked for there.
  def test_an_answer_taken_of_itself_inside_inside_is_refused
    refused "inside, with the answer added", /`down` calls itself from inside the block of `inside`/ do
      def down(n)
        return 0 if n <= 0

        t = 0
        inside(0, 0, 10, 10) { t += down(n - 1) }
        t
      end
      a = k = 0
      game_loop do
        k += 1
        a = down(k)
      end
    end
  end

  def test_a_known_depth_inside_inside_is_refused
    refused "inside, two deep", /`down` calls itself from inside the block of `inside`/ do
      def down(n)
        return if n <= 0

        inside(0, 0, 10, 10) { down(n - 1) }
      end
      game_loop { down(2) }
    end
  end

  def test_a_func_that_calls_itself_inside_inside_is_refused
    refused "a func, inside", /:down calls itself from inside the block of `inside`.*call of :down out of the block/m do
      n = 0
      func :down do
        next if n <= 0

        n -= 1
        inside(0, 0, 10, 10) { call :down }
      end
      game_loop do
        n = 5
        call :down
      end
    end
  end

  # A depth the build knows is written out, a copy for each, and no copy calls itself.
  def test_a_known_depth_inside_once_a_frame_still_builds
    VBlank.build("W", console: :gba, out: StringIO.new, err: StringIO.new) do
      def down(n)
        return if n <= 0

        once_a_frame { down(n - 1) }
      end
      game_loop { down(2) }
    end
  end

  def test_one_array_handed_down_through_every_call
    agrees "the same Array at every call", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      cells = [1, 2, 3]
      a = k = 0
      game_loop do
        k += 1
        cells[k % 3] += 1
        a = m.marked(k, cells)
      end
    end
  end

  def test_a_player_that_looks_ahead_by_calling_itself
    agrees "a search that changes one board and changes it back", reads: %i[worth heap taken looked], passes: 4 do
      player = HeapPlayer.new
      worth = heap = taken = looked = turn = 0
      game_loop do
        turn += 1
        player.set(turn % 4, (turn + 1) % 5, 2)
        worth = player.choose(1 + (turn % 2))
        heap = player.heap
        taken = player.taken
        looked = player.looked
      end
    end
  end

  # The build knows how deep it goes, and writes a copy of the method for each depth.
  def test_a_search_of_a_depth_written_in_the_game
    agrees "a search two moves deep", reads: %i[worth looked], passes: 3 do
      player = HeapPlayer.new
      worth = looked = turn = 0
      game_loop do
        turn += 1
        player.set(turn % 3, 2, 1)
        worth = player.choose(2)
        looked = player.looked
      end
    end
  end

  # The build knows +ply+ at the first call and could work out the next for ever: only the board
  # says when to stop.
  def test_a_search_that_counts_its_depth_up_from_a_written_number
    agrees "a search that ends when the heaps are empty", reads: %i[best turn], passes: 3 do
      player = HeapPlayer.new
      best = turn = 0
      game_loop do
        turn += 1
        player.set(turn % 3, 1, 1)
        best = player.to_the_end(0)
      end
    end
  end

  # The build says nothing of a loop it wrote out itself, nor of an argument of an inner call.
  def test_a_search_builds_with_no_warning
    err = StringIO.new
    VBlank.build("HEAPS", console: :gba, out: StringIO.new, err: err) do
      player = HeapPlayer.new
      worth = turn = 0
      game_loop do
        turn = (turn + 1) & 3
        player.set(turn, 1, 1)
        worth = player.choose(1 + (turn & 1))
        worth += player.to_the_end(0)
      end
    end

    assert_empty err.string
  end

  # A method called at several places that calls one that calls itself.
  def test_a_shared_method_that_calls_one_that_calls_itself
    agrees "down_twice from three places", reads: %i[a b c k], passes: 4 do
      m = SelfCaller.new
      a = b = c = k = 0
      game_loop do
        k += 1
        a = m.down_twice(k)
        b = m.down_twice(k + 2)
        c = m.down_twice(5)
      end
    end
  end

  # The build makes the method once for each object it is handed that a variable cannot hold.
  def test_a_method_handed_each_of_many_objects
    agrees "worth_down of twenty tiles", reads: %i[a k], passes: 3 do
      m = SelfCaller.new
      tiles = Array.new(20) { |at| SelfCallTile.new(at * 3) }
      a = k = 0
      game_loop do
        k += 1
        a = 0
        tiles.each { |tile| a += m.worth_down(tile, k) }
      end
    end
  end

  def test_a_block_handed_to_a_method_that_calls_itself_is_refused
    words = /A block handed to `each_down`, which calls itself,.*To fix this, pass a lambda/m
    refused "a block at the first call", words do
      def each_down(n)
        return if n <= 0

        yield n
        each_down(n - 1) { |v| yield v }
      end
      a = k = 0
      game_loop do
        k += 1
        each_down(k) { |v| a += v }
      end
    end
    refused "a block taken by name and handed on", words do
      def each_down(n, &block)
        return if n <= 0

        block.call(n)
        each_down(n - 1, &block)
      end
      a = k = 0
      game_loop do
        k += 1
        each_down(k) { |v| a += v }
      end
    end
  end

  def test_an_object_given_back_is_the_one_line_refused
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled) do
        def pick(point, n)
          return point if n <= 0

          pick(point, n - 1)
        end
        @points = [AnswerPlain.new(1, 2)]
        a = k = 0
        game_loop do
          k += 1
          a = pick(@points[0], k).x
        end
      end
    end

    assert_match(/`pick`, which calls itself and gives back an object/, error.message)
    refute_match(/on Integer/, error.message)
  end

  def test_a_method_handed_an_object_made_at_every_call
    agrees "wrapped, a new tile at every call", reads: %i[a k], passes: 4 do
      m = SelfCaller.new
      tile = SelfCallTile.new(1)
      a = k = 0
      game_loop do
        k += 1
        a = m.wrapped(tile, k)
      end
    end
  end

  def test_a_method_handed_another_object_the_build_knows_at_every_call_is_refused
    refused "longer", /`longer`, which calls itself, handed another object at every call.*Called from \S+, from \S+\.\z/m do
      m = SelfCaller.new
      list = [1, 2]
      a = k = 0
      game_loop do
        k += 1
        a = m.longer(list, k)
      end
    end
  end

  DEEPEST = VBlank::IR::SelfCalls::MOST_CALLS

  def test_the_deepest_the_calls_may_go
    deepest = DEEPEST
    agrees "as many calls inside one another as there may be", reads: %i[a k], passes: 3 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.down(k + deepest - 3)
      end
    end
  end

  # A timer's handler runs in the middle of the game's own lines, and on some consoles on a return
  # stack of its own.
  def test_the_deepest_the_calls_may_go_from_a_timer
    deepest = DEEPEST
    player = played_game(5, :compiled) do
      m = SelfCaller.new
      a = ticks = 0
      timer(:beat, per_second: 60).on_tick do
        ticks += 1
        a += m.down(deepest - 5 + ticks)
      end
      game_loop { wait_vblank }
    end

    assert_equal (DEEPEST - 5..DEEPEST - 1).sum, player[:a]
  end

  def test_one_call_deeper_stops_the_game
    deepest = DEEPEST
    stops "one call too many", /`down` called itself.*#{deepest} calls/m, passes: 3 do
      m = SelfCaller.new
      a = k = 0
      game_loop do
        k += 1
        a = m.down(k + deepest - 2)
      end
    end
  end
end
