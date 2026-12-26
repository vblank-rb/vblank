# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "early_try_games"

# A part that reads an Array for the game.
class NilAnswerKeeper
  def initialize(items) = @items = items
  attr_accessor :items

  def take = @items.shift
  def at(place) = @items[place]
  def pick(number) = number ? number : 30
end

# A part that keeps what an Array gave it.
class NilAnswerFoe
  def initialize(x)
    @x = x
    @hp = 1
  end

  attr_accessor :x, :hp
end

# The nil an Array gives for an item past its end, and for pop, shift, first, last, max and min of nothing:
# the game has it as Ruby does wherever it can tell it from a number (VBlank::RubyCompiler::NilAnswers).
class TestNilAnswers < Minitest::Test
  # Stands in for a check of the finished build that refuses a nil no line was walked for, which
  # refuses every build that tries one, counting them.
  module RefuseWhileSettling
    def settle(block, builder)
      if Ractor.current[:nil_answers_refusals] && block.tried_nil_answers?
        Ractor.current[:nil_answers_refusals] += 1
        raise VBlank::RubyCompiler::Refused, "refused while settling"
      end
      super
    end
  end
  VBlank::RubyCompiler.singleton_class.prepend(RefuseWhileSettling)

  include RubyAnswers

  def test_an_item_past_either_end_is_nil
    agrees("xs[k].nil?, xs[k] || 50, xs[k] == 2, if x", reads: %i[m e t], passes: 12, on: COMPILER) do
      xs = [1, 2, 3]
      k = -6
      m = e = t = 0
      game_loop do
        k += 1
        xs[0] = k
        m += xs[k].nil? ? 10 : 1
        m += xs[k] || 50
        m += 100 if xs[k] == 2
        m += 200 if xs[k] != 3
        m += 400 if 3 == xs[k] # rubocop:disable Style/YodaCondition -- the case
        e += 1 if xs[k] && xs[k] > 1
        e += 10 if k > 0 && xs[k]
        e += (xs[k] && xs[k] + 1) || 3
        x = xs[k]
        e += x ? x + 1 : 7
        t = xs[k]
        e += 1000 if t == 2
        e += 2000 unless t
        e += t || 5
        t = 0
        e += case xs[k] when nil then 5 when 2 then 6 else 7 end
        e += case xs[k] when 0..2 then 100 else 200 end
        e += case xs[k] when Integer then 1000 else 2000 end
      end
    end
  end

  def test_loops_that_end_where_the_array_is_empty
    agrees("while (x = q.shift), until (x = q.pop).nil?, break unless x", reads: %i[m], passes: 8, on: COMPILER) do
      q = []
      k = m = 0
      game_loop do
        k += 1
        q << k if k.odd?
        q << 3 * k
        while (x = q.shift)
          m += x
        end
        q << k << 2
        until (x = q.pop).nil?
          m += x * 10
        end
        q << k
        loop do
          y = q.pop
          break unless y

          m += y * 100
        end
        q << k << 4
        z = q.shift
        while z
          m += z * 1000
          z = q.shift
        end
      end
    end
  end

  # The test stands above the line that gives the place nil, and the next pass runs it.
  def test_a_place_tested_before_the_line_that_gives_it_nil
    agrees("if x ... x = q.shift, x above", reads: %i[m], passes: 8, on: COMPILER) do
      q = []
      k = m = 0
      x = 5
      @foe = NilAnswerFoe.new(1)
      foe = NilAnswerFoe.new(2)
      game_loop do
        k += 1
        m += 1 if x
        m += 10 if x.nil?
        m += 5 if @foe.hp
        m += 50 if foe.hp
        @foe = NilAnswerFoe.new(k) if k == 3
        q << k if k.even?
        x = q.shift
        q << k if k % 3 == 0
        foe.hp = q.pop
        q << k if k % 4 == 0
        @foe.hp = q.pop
      end
    end
  end

  def test_first_last_max_and_min_of_nothing
    agrees("q.first || 3, q.max.nil?, q.first&.abs", reads: %i[m], passes: 8, on: COMPILER) do
      q = []
      fs = [0.5]
      k = m = 0
      game_loop do
        k += 1
        m += q.first || 3
        m += q.last.nil? ? 100 : q.last
        m += q.max || 5
        m += 1000 if q.min.nil?
        m += q.first&.abs || 7
        m += fs.last ? 10_000 : 20_000
        fs << 1.5 if k.even?
        f = fs.pop
        m += f ? (f > 1.0 ? 1 : 2) : 5
        q << -k if k % 3 == 1
        q.pop if k == 5
      end
    end
  end

  def test_answers_given_through_methods_fields_and_several_names
    agrees("p.take, p.at(i), a, b = q.shift, q.shift", reads: %i[m], passes: 8, on: COMPILER) do
      q = []
      p = NilAnswerKeeper.new(q)
      k = m = 0
      game_loop do
        k += 1
        q << k if k.even?
        x = p.take
        m += x ? x : 9
        m += p.at(k - 3) || 5
        m += p.pick(q.shift)
        q << k << 2 if k == 4
        a, b = q.shift, q.shift
        m += a ? a : 10
        m += b.nil? ? 20 : b
        c = k.odd? ? q.shift : 4
        m += c || 100
        @made ||= q.pop
        m += @made || 1000
        q << 6 if k == 5
      end
    end
  end

  def test_questions_of_a_read_that_may_be_nil
    agrees("xs[k].is_a?(Integer), xs.include?(xs[k]), xs[k] <=> 2", reads: %i[m], passes: 8, on: COMPILER) do
      xs = [1, 2]
      q = [5]
      r = [4]
      k = m = 0
      game_loop do
        k += 1
        xs[0] = k
        m += 1 if xs[k].is_a?(Integer)
        m += 10 if xs.include?(xs[k])
        m += 100 if (xs[k - 1] <=> 2) == 0
        m += (xs[k] <=> 2) ? 1000 : 2000
        # Kept in an Array, and asked of there.
        r << q.pop
        m += r.last || 70
        m += r.shift.nil? ? 10_000 : 20_000 if r.size > 2
        q << k if k.even?
      end
    end
  end

  # Where the same read is compared and the number then used where nothing but a number is built, the read
  # keeps its stop, whichever line comes first.
  def test_a_read_compared_and_used_as_a_number_alone
    agrees("x == 2 and (0..x), before and after a loop that nil ends", reads: %i[m], passes: 8, on: COMPILER) do
      xs = [1, 2, 3]
      q = [1]
      j = k = m = 0
      game_loop do
        k += 1
        xs[0] = k & 1
        j = k % 3
        x = xs[j]
        m += 1 if x == 2
        q << k
        while (y = q.pop)
          m += y
        end
        (0..x).each { |i| m += i }
        z = xs[(k + 1) % 3]
        m += k.clamp(0, z) if z == 3
      end
    end
  end

  # The order of two reads is a number where both are there, and is told of nil only where its answer is.
  def test_the_order_of_two_reads
    agrees("2 <=> xs[j], xs[j] <=> ys[j], its to_i, a clamp by it", reads: %i[m], passes: 9, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [3, 1, 2]
      j = k = m = 0
      game_loop do
        k += 1
        xs[0] = k & 3
        ys[0] = k & 1
        j = k % 3
        m += 2 <=> xs[j]
        m += xs[j] <=> ys[j]
        m += case xs[j] <=> ys[j] when 1 then 10 when 0 then 20 else 30 end
        m += (xs[j] <=> 2).to_i
        y = xs[j] <=> 2
        m += k.clamp(y, 3)
        m += 100 if (xs[0] <=> xs[j]) == 1
      end
    end
    agrees("xs[k] <=> 2, 2 <=> xs[k] and xs[k] <=> ys[k], asked of nil", reads: %i[m], passes: 9, on: COMPILER) do
      xs = [1, 2, 3]
      ys = [3, 1, 2, 5]
      k = m = 0
      game_loop do
        k += 1
        xs[0] = ys[0] = k & 3
        m += (xs[k] <=> 2) || 5
        m += (2 <=> xs[k]) ? 10 : 20
        m += (xs[k] <=> ys[k]).nil? ? 100 : 200
        m += (xs[k + 1] <=> ys[k + 1]) || 50
        m = (m * 3) % 100_003
      end
    end
  end

  # A read only compared keeps its stop where it goes into an Array, whose items are numbers alone.
  def test_a_compared_read_put_in_an_array_used_as_numbers
    agrees("x == 2; q << x; (0..q.last), clamp, between?, step, through a second Array", reads: %i[m], passes: 9, on: COMPILER) do
      xs = [1, 2, 3]
      q = [1]
      r = [1]
      j = k = m = 0
      game_loop do
        k += 1
        xs[0] = k & 3
        j = k % 3
        x = xs[j]
        m += 1 if x == 2
        q << x
        (0..q.last).each { |i| m += i }
        m += k.clamp(0, q.last)
        m += q.first.to_i
        m += 10 if k.between?(0, q.last)
        0.step(q.last, 2) { |i| m += i }
        q.each { |item| (0..item).each { |i| m += i } }
        r << q.shift
        m += k.clamp(0, r.last)
        r.shift
      end
    end
  end

  # An end of a Range takes nothing that may be nil yet, so the read keeps its stop and the game
  # builds.
  def test_an_item_past_the_end_that_a_line_cannot_take_stops_at_the_read
    stops("a read past the end, the end of a Range", /has no such item, so `\[\]` gives nil in Ruby/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      at = sum = 0
      game_loop do
        at += 1
        last = items[at]
        (0..last).each { |n| sum += n } if at < 3
      end
    end
  end

  # Only the read whose nil a line cannot take keeps its stop: another beside it still gives nil.
  def test_one_read_keeps_its_stop_and_another_past_the_end_gives_nil
    agrees("a read for the end of a Range beside one no line uses", reads: %i[sum], passes: 8, on: COMPILER) do
      items = [1, 2, 3]
      at = sum = place = 0
      game_loop do
        at += 1
        place = at > 2 ? 0 : at
        last = items[place]
        (0..last).each { |n| sum += n }
        _unread = items[at]
      end
    end
  end

  # A refusal that names no line gives every read its stop back, so no game is refused for a try.
  def test_a_tried_build_refused_while_it_settles_is_built_with_every_read_stopping
    Ractor.current[:nil_answers_refusals] = 0
    stops("a read nothing uses, in a build refused while it settles", /has no such item/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      at = seen = 0
      game_loop do
        at += 1
        _unread = items[at]
        seen += 1
      end
    end

    # One build that tried early, then one that tried once the build had settled.
    assert_equal 2, Ractor.current[:nil_answers_refusals] / COMPILER.size
  ensure
    Ractor.current[:nil_answers_refusals] = nil
  end

  # The line between the read and its use is played, as Ruby plays it, before the game stops.
  def test_an_item_past_the_end_used_after_a_line_that_shows_stops_where_it_is_used
    stops("a read past the end, used after a line that shows", /undefined method '\+' for nil/, passes: 6, on: COMPILER) do
      items = [1, 2, 3]
      at = seen = sum = 0
      game_loop do
        at += 1
        value = items[at]
        seen += 1
        sum = value + 1
      end
    end
  end

  # The reads a build finds are found together, however many, one after another or one inside another.
  def test_a_game_of_many_reads_is_built_again_once
    in_a_row = built_times do
      q = [1]
      k = m = 0
      game_loop do
        k += 1
        while (a = q.pop) do m += a end
        q << k
        while (b = q.pop) do m += b end
        q << k
        while (c = q.pop) do m += c end
        q << k
        while (d = q.pop) do m += d end
      end
    end
    nested = built_times do
      q = [1, 2]
      k = m = 0
      game_loop do
        k += 1
        a = q.pop
        if a.nil?
          b = q.pop
          if b.nil?
            c = q.shift
            if c.nil?
              q << k
              m += 1
            end
          end
        end
        q << k
      end
    end

    assert_equal [2, 2], [in_a_row, nested]
  end

  # A read found while the build still has something else to find gives nil from the next build on,
  # which is built for that anyway, and is not left to a build of its own once all else is found.
  def test_a_read_is_tried_in_the_build_after_the_one_that_meets_it
    builds = built_times do
      items = [10, 20, 30]
      at = 0
      game_loop do
        at += 1
        _unread = items[at % 4]
      end
    end

    assert_equal 2, builds
  end

  # The same where the first build ends early, at a `case` over a state it has not yet seen change.
  def test_a_read_met_by_a_build_that_ends_early_is_tried_in_the_next
    builds = built_times do
      items = [10, 20, 30]
      at = 0
      state = :title
      scene :title do
        at += 1
        _unread = items[at % 4]
        state = :over if at == 50
      end
      scene :over do
        state = :title
      end
      game_loop do
        case state
        when :title then call :title
        when :over then call :over
        end
      end
    end

    assert_equal 2, builds
  end

  # A read written straight into a call that refuses a value that may be nil is not tried: the try
  # would be refused, and everything learnt since it was made would be read again.
  def test_a_read_written_into_a_call_that_takes_no_nil_is_not_tried
    builds = built_times do
      image :dot, "r" => :red do
        (["rrrrrrrr"] * 8).join("\n")
      end
      flying = sprite :dot, at: [0, 0]
      places = [10, 20, 30]
      at = 0
      game_loop do
        at += 1
        flying.move_to places[at % 4], 8
      end
    end

    assert_equal 2, builds
  end

  def test_a_read_written_into_a_call_that_takes_no_nil_stops_past_the_end
    stops("a sprite moved to an item that is not there", /has no such item/, passes: 6, on: COMPILER) do
      image :dot, "r" => :red do
        (["rrrrrrrr"] * 8).join("\n")
      end
      flying = sprite :dot, at: [0, 0]
      places = [10, 20, 30]
      at = 0
      game_loop do
        at += 1
        flying.move_to places[at], 8
      end
    end
  end

  # A name that holds the answer can be tested before the call, so the read is still tried.
  def test_a_read_kept_in_a_name_and_tested_before_such_a_call_gives_nil
    agrees("a sprite moved only where there is an item", reads: %i[at moved], passes: 6) do
      image :dot, "r" => :red do
        (["rrrrrrrr"] * 8).join("\n")
      end
      flying = sprite :dot, at: [0, 0]
      places = [10, 20, 30]
      at = moved = 0
      game_loop do
        at += 1
        place = places[at]
        if place
          flying.move_to place, 8
          moved += 1
        end
      end
    end
  end

  # A place that keeps a tried nil is asked whether it is one, so what else is put there is read as
  # Ruby reads it, also where that read's answer goes into an Array too.
  def test_a_read_that_shares_a_place_with_a_tried_one_gives_nil_too
    agrees("an item read put where a tried nil is, and in an Array", reads: %i[at], passes: 6) do
      items = [1, 2, 3]
      queue = [4, 5]
      held = [0]
      box = Struct.new(:last).new(0)
      at = 0
      game_loop do
        at += 1
        box.last = items[at]
        value = queue[at]
        held[0] = value
        box.last = value
      end
    end
  end

  # A build refused at a line of its own tries no read after the reading that met the line, so it is
  # refused as soon as with no tries: the build an author sees most while writing.
  def test_a_game_refused_at_a_line_of_its_own_is_read_as_often_as_with_no_tries
    game = proc do
      screen :bitmap
      items = [10, 20, 30]
      xs = [3, 1, 2]
      at = 0
      game_loop do
        at += 1
        _unread = items[at % 4]
        ys = xs.sort_by { |x| x * at }
        draw_number ys[0], 0, 0, :white
      end
    end
    early = readings_of_a_refused_game(&game)
    Ractor.current[:ruby_compiler_early_tries] = false

    assert_equal readings_of_a_refused_game(&game), early
  ensure
    Ractor.current[:ruby_compiler_early_tries] = nil
  end

  private def readings_of_a_refused_game(&game)
    builds = RubyAnswers::Builds.new
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        builds << :built
        instance_exec(&game)
      end
    end
    assert_match(/sort_by/, error.message)
    builds.count
  end

  # Early tries get one chance: the first refused sends the build back to read as if none was made,
  # so it is read at most as often again as it had been.
  def test_tries_refused_one_after_another_cost_one_round_of_readings
    early = built_times(&EarlyTryGames.refused_a_stage_at_a_time)
    Ractor.current[:ruby_compiler_early_tries] = false
    without = built_times(&EarlyTryGames.refused_a_stage_at_a_time)

    assert_operator early, :<=, without * 2
  ensure
    Ractor.current[:ruby_compiler_early_tries] = nil
  end

  def test_a_refused_try_gives_no_other_read_a_stop
    agrees("a read beside a refused one", reads: %i[sum at], passes: 8, on: COMPILER, &EarlyTryGames.refused_read_beside_one_that_is_popped)
  end

  # A read tried before the build settles that then has to stop the game leaves nothing behind it:
  # what the build learnt while it was tried goes too (EarlyTryGames).
  def test_a_refused_try_kept_in_a_local_stops_at_the_read
    stops("a refused try kept in a local", /has no such item/, passes: 6, on: COMPILER, &EarlyTryGames.kept_in_a_local)
  end

  def test_a_refused_try_kept_in_a_member_stops_at_the_read
    stops("a refused try kept in a member", /has no such item/, passes: 6, on: COMPILER, &EarlyTryGames.kept_in_a_member)
  end

  def test_a_try_refused_by_a_line_a_later_build_walks_is_taken_back
    stops("a try refused on a line walked later", /has no such item/, passes: 6, on: COMPILER,
          &EarlyTryGames.refused_on_a_line_walked_later)
  end

  def test_a_try_put_in_an_array_by_a_line_a_later_build_walks_is_taken_back
    stops("a try put in an Array on a line walked later", /has no such item/, passes: 6, on: COMPILER,
          &EarlyTryGames.put_in_an_array_on_a_line_walked_later)
  end

  # A build that must keep less in work memory stops every read past an end but one the game asks
  # about (EvaluatedGame#with_less_in_work_memory), and it may find that one only as it settles.
  def test_a_build_that_keeps_less_still_finds_a_read_asked_about_late
    options = answer_options(console: :gba)
    block = game_block_for(:compiled, EarlyTryGames.asked_about_late)
    settled = VBlank::Cartridge::EvaluatedGame.new(block, options: options).settled_block
    assert_predicate settled, :tried_nil_answers?, "the game tries no read, so it says nothing here"

    player = VBlank::IR::Backends::Reference.new
    player.run(VBlank::Cartridge::EvaluatedGame.new(settled.stopping_again([]), options: options).program, frames: 8)

    assert_equal [8, 18], [player[:k], player[:s]]
  end

  # How many times the game is built: its setup notes each.
  private def built_times(&game)
    builds = RubyAnswers::Builds.new
    built_program(:compiled) do
      builds << :built
      instance_exec(&game)
    end
    builds.count
  end

  # What takes no nil stops the game as Ruby's error would, and takes the number on every other pass.
  def test_an_answer_tested_and_handed_on
    agrees("xs[x], [x, 2].max, 0.upto(x), draw_rect_at x", reads: %i[m], passes: 3, on: COMPILER) do
      xs = [1, 2, 0]
      ys = [4, 5, 6]
      k = m = 0
      game_loop do
        k += 1
        xs[0] = ys[0] = 1
        x = xs[k - 1]
        m += 1 if x
        m += ys[x] + ys[xs[k - 1]]
        m += [x, 2].max
        0.upto(x) { |i| m += i }
        x.times { m += 3 }
        m += 10 if ys.include?(x)
        draw_rect_at x, xs[k - 1], 2, 2, :white
      end
    end
    stops("draw_rect_at x, x nil", /`draw_rect_at` is given nil/, passes: 5, on: COMPILER) do
      xs = [1, 2, 0]
      k = m = 0
      game_loop do
        k += 1
        xs[0] = 1
        x = xs[k - 1]
        m += 1 if x
        draw_rect_at x, 2, 2, 2, :white
      end
    end
    stops("ys[x], x nil", /no implicit conversion from nil to integer \(TypeError\)/, passes: 5, on: COMPILER) do
      xs = [1, 2, 0]
      k = m = 0
      game_loop do
        k += 1
        xs[0] = 1
        x = xs[k - 1]
        m += 1 if x
        m += xs[x]
      end
    end
  end

  # A pop whose answer nothing uses is asked nothing, and one only added up stops.
  def test_answers_nothing_asks_anything_of
    agrees("q.pop, then a tested pop", reads: %i[m], passes: 6, on: COMPILER) do
      q = [1, 2, 0]
      k = m = 0
      game_loop do
        k += 1
        q.pop
        m += q.size
        x = q.pop
        m += 100 if x.nil?
        q << k if k == 3
      end
    end
    stops("m += q.pop", /has no such item, so `pop` gives nil in Ruby/, passes: 5, on: COMPILER) do
      q = [1, 2, 0]
      m = 0
      game_loop { m += q.pop }
    end
  end

  # Puts back what each of its Arrays holds for a turn, where two lines ask for it. On one turn of
  # four there is nothing to put back.
  class Undoing
    attr_reader :sum

    def initialize
      @froms = [3, 1, 4]
      @overs = [1, 5, 9]
      @tos = [2, 6, 5]
      @sides = [3, 5, 8]
      @turn = @sum = @from = @over = @to = @mixed = @calls = 0
    end

    def step
      @turn += 1
      @turn = 0 if @turn == 4
      put_back
      @calls += 1
      put_back if @calls.even?
      @sum = (@sum + (@from * 5) + (@over * 3) + @to + @mixed) & 0xFFFF
    end

    def put_back
      from = @froms[@turn]
      over = @overs[@turn]
      to = @tos[@turn]
      side = @sides[@turn]
      @froms[0] = @overs[1] = @tos[2] = @calls & 7
      @over = over if side == 5
      @from = from if side == 8
      @to = to if side == 3
      @mixed += side.nil? ? 1 : side
      @mixed = (@mixed ^ from) & 0xFF if side == 3
      @mixed = (@mixed ^ over) & 0xFF if side == 5
      @mixed = (@mixed ^ to) & 0xFF if side == 8
      nil
    end
  end

  def undoing_game
    proc do
      undoing = Undoing.new
      sum = 0
      game_loop do
        undoing.step
        sum = undoing.sum
      end
    end
  end

  def test_a_method_that_keeps_reads_that_may_be_nil
    agrees("four reads kept while their Arrays change", reads: %i[sum], passes: 9, on: COMPILER, &undoing_game)
  end

  # The number a read gives is set past the end too, so neither copy of the method takes one from
  # its caller, and the two are one routine.
  def test_a_method_that_keeps_reads_that_may_be_nil_is_one_routine
    routines = built_program(:compiled, &undoing_game).children.select { |node| node.kind == :func }

    assert_equal(1, routines.count { |routine| routine.name.to_s.include?("put_back") })
  end

  # What says that a number is nil is 0 or 1, which its byte holds, so nothing wraps it to one.
  def test_what_says_a_number_is_nil_is_not_wrapped_to_its_byte
    shifted = built_program(:compiled, &undoing_game).walk.select { |node| node.kind == :binop && node.op == :<< }

    assert_empty(shifted)
  end
end
