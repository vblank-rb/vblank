# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require_relative "../../../ruby_answers_parts"

# Tests, loops and the locals of a pass on the plain Ruby compiler, held to Ruby's own answers
# (RubyAnswers): each case runs as plain Ruby and as the game built by the compiler, and by the
# rewrite where the rewrite answers it too, on every lowering.
NextBall = Struct.new(:x, :speed)

# Counts, for a loop whose body is a method of the game's.
class LoopTicker
  attr_reader :n

  def initialize = @n = 0

  def tick = @n += 1
end

class TestTestsAndLoops < Minitest::Test
  include RubyAnswers

  # --- locals of the pass ---

  # A test whose answer nothing uses is a line that does nothing, and no mistake: it builds, as each line's own answer.
  def test_a_test_that_nothing_uses
    agrees("k > 3", reads: %i[k m], passes: 6, on: COMPILER) do
      flags = [true, false]
      names = %i[fire ice]
      q = [1]
      f = false
      @f = false
      mode = :fire
      o = nil
      k = m = 0
      game_loop do
        k += 1
        k > 3 # rubocop:disable Lint/Void -- the case
        f = k > 3
        @f = k > 3
        f = !f
        f && k > 2
        f || !(k > 2)
        k > 2 if f
        f ? k > 1 : k < 1
        (k > 2) & f # rubocop:disable Lint/Void -- the case
        k.nil?
        mode == :ice # rubocop:disable Lint/Void -- the case
        o.nil?
        o = k if k.odd?
        o == 3 # rubocop:disable Lint/Void -- the case
        f = flags[k & 1]
        f = flags.fetch(k, true)
        f = names.include?(mode)
        flags.each { |each_flag| f = each_flag }
        f = q.empty?
        q.include?(k)
        mode = names[k & 1]
        [k > 2, f] # rubocop:disable Lint/Void -- the case
        case k when 1 then f else k > 2 end
        2.times { |at| k > at }
        m += (f ? 1 : 2) + (@f ? 4 : 8)
      end
    end
  end

  # Setup's tests are Ruby's own, which takes one of the game's as true.
  def test_a_test_in_setup_that_ruby_takes_as_true_stops_the_build
    refused("if hp > 2 in setup", /test on a value the game works out cannot run above the game loop/, on: :compiled) do
      hp = var :hp, 3
      start = hp > 2 ? 1 : 0
      m = 0
      game_loop { m += start }
    end
  end

  # true and false compared with a flag the game changes: the flag's test, either way round.
  def test_true_or_false_compared_with_a_flag_the_game_changes
    agrees("true == flag, false != flag", reads: %i[m], passes: 4, on: COMPILER) do
      flag = false
      m = 0
      game_loop do
        flag = !flag
        m += 1 if true == flag
        m += 10 if false != flag
        m += 100 if false == flag
      end
    end
  end

  def test_a_local_of_the_pass_keeps_what_it_was_given
    agrees("x = hp, then hp changes", reads: %i[seen hp], passes: 3) do
      hp = 5
      seen = 0
      game_loop do
        x = hp
        hp += 2
        seen = x + 1
      end
    end
  end

  # A local a side of a played test first sets to a value written in the code is that value on the side, so a verb that
  # wants a number written in the program takes it; after the test it is a variable, nil where the side was not taken.
  def test_a_local_first_set_to_a_known_value_under_a_played_test
    agrees("a column for draw_number", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        if m.odd?
          left = 10
          draw_number m, left + 8, 20, :white
          left = 30
          draw_number m, left, 20, :white
          n += left
        end
        n += 100 if left.nil?
      end
    end
    agrees("changed on the side after", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        if m > 1
          left = 5
          left += m if m.odd?
          3.times { left += 1 }
          n += left
        else
          left = 2
        end
        n += left
      end
    end
    agrees("a side that leaves", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      func :side do
        m += 1
        if m.odd?
          k = 7
          n += k
          next if m > 2

          n += k
        end
        n += k.nil? ? 1 : k
      end
      game_loop { call :side }
    end
    agrees("a loop the game runs", reads: %i[m n], passes: 6, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        while n < m * 4
          k = 3
          n += k
        end
        n += k.nil? ? 1 : k
      end
    end
    refused("a number past 32 bits is a variable at once", /A place that holds 1099511627776/) do
      m = 0
      n = 0
      game_loop do
        m += 1
        if m.odd?
          big = 2**40
          n += 1 if big > m
        end
      end
    end
    agrees("a round of a counted walk and a side inside it", reads: %i[m n], passes: 4, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        m += 1
        m.times do |at|
          k = 3
          n += k + at
          if at.odd?
            left = 4
            draw_number n, left, 20, :white
            n += left
          end
        end
      end
    end
  end

  def test_a_local_written_on_both_sides_of_a_played_test
    agrees("x set under if and else", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        x = 10
        if n > 2
          x = 20
        else
          x += 1
        end
        m += x
      end
    end
  end

  def test_a_test_answer_kept_as_a_number
    agrees("x = n > 2 ? 7 : 3", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        x = n > 2 ? 7 : 3
        m += x
      end
    end
  end

  def test_a_number_is_true_to_ruby_zero_too
    agrees("if hp, hp 0", reads: %i[m], passes: 2, on: COMPILER) do
      hp = 0
      m = 0
      game_loop do
        hp -= 1
        m += 1 if hp
        m += 10 unless hp
      end
    end
  end

  def test_and_or_and_not_on_tests
    agrees("&&, || and !", reads: %i[m], passes: 6) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m += 1 if n > 1 && n < 5
        m += 10 if n == 1 || n == 6
        m += 100 if !(n > 3)
      end
    end
  end

  # `x || y` on a value Ruby takes as true gives that value, not true.
  def test_or_on_a_true_number_or_state_gives_it
    agrees("y = x || 5, compared with true", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        x = n
        y = x || 5
        m += 1 if y == true
        m += 10 if y == n
      end
    end
    agrees("s = st || :run", reads: %i[m], passes: 3, on: COMPILER) do
      st = :idle
      m = 0
      game_loop do
        st = st == :idle ? :jump : :idle
        s = st || :run
        m += 1 if s == :jump
        m += 10 if s == true
      end
    end
    agrees("m += (x || 100), x or 7", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        x = n * 2
        m += (x || 100)
        m += (x or 7)
      end
    end
  end

  # `x && y` gives y where x is true to Ruby, and a false or nil x itself.
  def test_and_on_a_true_number_gives_the_right_side
    agrees("m += (x && 3)", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        x = n
        m += (x && 3)
        m += 10 unless x
      end
    end
  end

  def test_a_flag_kept_and_tested
    agrees("ready = n > 2, then if ready", reads: %i[m], passes: 5, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        ready = n > 2
        m += 1 if ready
        m += 10 unless ready
      end
    end
  end

  # --- case ---

  def test_case_on_ranges_and_numbers
    agrees("case n when 1, when 2..3, else", reads: %i[m], passes: 5) do
      n = 0
      m = 0
      game_loop do
        n += 1
        case n
        when 1 then m += 1
        when 2..3 then m += 10
        else m += 100
        end
      end
    end
  end

  def test_case_with_no_subject
    agrees("case when n > 3", reads: %i[m], passes: 5, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        case
        when n > 3 then m += 5
        when n == 2 then m += 50
        end
      end
    end
  end

  def test_a_state_named_by_symbols
    agrees("state = :rising, then :falling", reads: %i[m], passes: 6, on: COMPILER) do
      state = :rising
      n = 0
      m = 0
      game_loop do
        n += 1
        case state
        when :rising
          m += 1
          state = :falling if n > 2
        when :falling then m += 10
        end
      end
    end
  end

  def test_two_states_compare_by_their_names
    agrees("s == t, two states", reads: %i[m], passes: 2, on: COMPILER) do
      s = :idle
      t = :walk
      m = 0
      game_loop do
        s = :jump
        t = :fall
        m += 1 if s == t
        m += 10 if s != t
        t = s
        m += 100 if t == s
      end
    end
  end

  def test_a_state_is_never_a_number
    agrees("s == 0 on a state", reads: %i[m], passes: 3, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        s = s == :idle ? :run : :idle
        m += 1 if s == 0
        m += 10 if 1 == s
        m += 100 if s == :run
        m += 1000 if :idle == s
      end
    end
  end

  def test_a_case_on_a_state_passes_numbers_by
    agrees("case state when 0, 1, 2 / when :run", reads: %i[m], passes: 2, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        s = :run
        case s
        when 0, 1, 2 then m += 100
        when 0..5 then m += 200
        when :run then m += 1
        end
      end
    end
  end

  def test_a_state_is_a_symbol_to_when
    agrees("case state when Integer / when Symbol", reads: %i[m], passes: 2, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        s = :run
        case s
        when Integer then m += 100
        when Symbol then m += 1
        end
      end
    end
  end

  def test_a_state_compared_with_a_name_it_never_holds
    agrees("s == :never", reads: %i[m], passes: 2, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        s = :run
        m += 1 if s == :never
        m += 10 if s == :run
      end
    end
  end

  def test_a_method_a_symbol_lacks_stops_as_ruby_raises
    stops("s.zero?", /undefined method 'zero\?' for an instance of Symbol \(NoMethodError\)/, passes: 2, on: COMPILER) do
      s = :idle
      n = 0
      game_loop do
        n += 1
        s = :run
        s.zero? if n > 1
      end
    end
  end

  def test_a_whole_number_compared_with_a_known_fraction
    agrees("n < 1.5 and its relatives", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m += 1 if n < 1.5
        m += 10 if n <= 2.5
        m += 100 if n > 2.5
        m += 1_000 if n >= 3.0
        m += 10_000 if n == 2.0
        m += 100_000 if n != 2.5
        m += 1_000_000 if 1.5 > n
      end
    end
  end

  # A fraction past what a whole number the game keeps can reach is above or below every one.
  def test_a_whole_number_compared_with_a_fraction_past_32_bits
    agrees("n < 5.0e9 and its relatives", reads: %i[m], passes: 2, on: COMPILER) do
      n = 1_000_000_000
      m = 0
      game_loop do
        n += 1
        m += 1 if n < 5.0e9
        m += 10 if n <= 2_147_483_647.5
        m += 100 if n > -5.0e9
        m += 1_000 if n >= -2_147_483_648.5
        m += 10_000 if n > 5.0e9
        m += 100_000 if n == 5.0e9
        m += 1_000_000 if n != -5.0e9
        m += 10_000_000 if -5.0e9 > n
      end
    end
  end

  def test_a_name_the_game_never_writes_reads_as_setup_left_it
    agrees("s == 0 on a state", reads: %i[m], passes: 2, on: COMPILER) do
      s = :idle
      m = 0
      game_loop do
        s = s == :idle ? :run : :idle
        m += 1 if s == 0
      end
    end
  end

  def test_a_whole_number_place_given_a_fraction_holds_both
    agrees("x = 0, x += 0.5", reads: %i[n halves], passes: 6, on: COMPILER) do
      n = halves = 0
      x = 0
      game_loop do
        n += 1
        x += 0.5
        halves += 1 if x == 1.5
        halves += 10 if x == 2
      end
    end
    agrees("x = 0, x = x + 0.5", reads: %i[n halves], passes: 6, on: COMPILER) do
      n = halves = 0
      x = 0
      game_loop do
        n += 1
        x = x + 0.5 # rubocop:disable Style/SelfAssignment -- the spelling under test
        halves += 1 if x > 1
      end
    end
  end

  def test_a_state_is_kept_in_a_byte
    program = built_program(:compiled) do
      s = :idle
      game_loop { s = s == :idle ? :run : :idle }
    end

    assert_equal :byte, program.kept_width_of(:s)
    assert_equal 0, program.walk.count { |node| VBlank::IR::KeptWidths.wrap?(node, :byte) }, "a state set to a name or another state needs no wrap"
  end

  # --- loops ---

  def test_a_while_on_a_number_the_game_works_out
    agrees("while i < n", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 2
        i = 0
        while i < n
          m += i
          i += 1
        end
      end
    end
  end

  def test_an_until_and_a_while_after_a_statement
    agrees("until and modifier while", reads: %i[m left], passes: 3, on: COMPILER) do
      left = 10
      m = 0
      game_loop do
        k = 0
        k += 3 until k > left
        m += k
        left -= 1 while left > 7
      end
    end
  end

  def test_a_known_while_is_gone_round_while_building
    agrees("while i < 4 on known numbers", reads: %i[m], passes: 2) do
      m = 0
      game_loop do
        i = 0
        while i < 4
          m += i
          i += 1
        end
      end
    end
  end

  # A `while` of a known count longer than Loops::MOST_ROUNDS_WRITTEN_OUT is a loop the game runs, as a counted walk
  # of that length is, and is not written out round by round: a loop of thousands of rounds would be thousands of
  # statements to build, to check and to lower.
  def test_a_known_while_of_many_rounds_answers_as_ruby_does
    agrees("while i < 300 on known numbers", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        i = 0
        while i < 300
          m += i
          i += 1
        end
      end
    end
  end

  def test_a_known_while_of_many_rounds_is_not_written_out_round_by_round
    program = built_program(:compiled) do
      m = 0
      game_loop do
        i = 0
        while i < 300
          m += i
          i += 1
        end
      end
    end

    assert_operator program.walk.count, :<, 100, "the loop of 300 rounds was written out as #{program.walk.count} nodes"
  end

  # A `loop do` that no line can leave is the game's loop from the start. Gone round while building
  # it does not end, so the build is given a limit of its own here: it only catches a hang.
  def test_a_loop_do_that_nothing_leaves_builds_as_the_games_loop
    program = built_within(60) do
      at = 0
      ticker = LoopTicker.new
      game_loop do
        loop do
          at = (at + 1) & 3
          ticker.tick
        end
      end
    end

    assert_operator program.walk.count, :<, 100
  end

  def test_a_loop_do_that_nothing_leaves_runs_as_the_game_plays
    game = proc do
      t = 0
      ticker = LoopTicker.new
      game_loop do
        loop do
          ticker.tick
          t = ticker.n
          wait_vblank
        end
      end
    end
    built_within(60, &game)

    assert_operator game_player.run(built_program(&game), frames: 10)[:t], :>, 3
  end

  # A String or a Hash of the pass read and then given another in such a loop keeps the last one
  # given, as a later round reads it.
  def test_a_value_given_in_a_loop_do_that_nothing_leaves_is_the_one_read_next
    game = proc do
      m = 0
      passes = 0
      game_loop do
        word = "a"
        step = { by: 1 }
        loop do
          word = word == "a" ? "bb" : "a"
          if passes < 4
            m += word.size + step[:by]
            passes += 1
          end
          step = { by: 4 }
          wait_vblank
        end
      end
    end

    assert_equal 19, game_player.run(built_program(&game), frames: 12)[:m]
  end

  # So does a String in a loop the game runs that reads no local of setup before those lines.
  def test_a_string_given_in_a_loop_the_game_runs_is_the_one_read_next
    game = proc do
      m = 0
      passes = 0
      game_loop do
        word = "a"
        while !held(:a)
          word = word == "a" ? "bb" : "a"
          if passes < 4
            m += word.size
            passes += 1
          end
          wait_vblank
        end
      end
    end

    assert_equal 6, game_player.run(built_program(&game), frames: 12)[:m]
  end

  # The `break` rests on a name that no line changes, so Ruby never leaves the loop. The build ends
  # and the game goes round.
  def test_a_loop_do_whose_break_never_comes_runs_as_the_game_plays
    game = proc do
      t = 0
      over = false
      ticker = LoopTicker.new
      game_loop do
        loop do
          ticker.tick
          t = ticker.n
          wait_vblank
          break if over
        end
      end
    end
    built_within(60, &game)

    assert_operator game_player.run(built_program(&game), frames: 10)[:t], :>, 3
  end

  # The first build takes the Array's size as nought, so each `while` goes round as many times as it
  # is written out. Gone round again for each round of the one around it, four held the build for
  # minutes. The limit here only catches that.
  def test_whiles_inside_one_another_that_add_structs
    game = proc do
      balls = []
      n = 0
      game_loop do
        balls.clear
        while balls.size < 7
          while balls.size < 6
            while balls.size < 5
              while balls.size < 4
                balls << NextBall.new(balls.size, 1)
              end
              balls << NextBall.new(20, 1)
            end
            balls << NextBall.new(300, 1)
          end
          balls << NextBall.new(4000, 1)
        end
        n += balls.sum(&:x)
      end
    end
    built_within(60, &game)

    agrees("while ... while ... while ... while ... balls << ... end", reads: %i[n], rooms: { NextBall => 16 }, &game)
  end

  # A loop of rounds the build knows is written out, so its cost grows with the rounds alone. Left
  # to the game, the text each round draws is picked as it plays, and it cost a hundred times more.
  def test_a_long_loop_of_known_rounds_that_reads_a_text_field_is_written_out
    short, long = [64, 100].map do |rounds|
      built_program do
        screen :bitmap
        words = Array.new(100) { |at| AnswerHolder.new("w#{at}") }
        n = 0
        game_loop do
          i = 0
          loop do
            draw_text words[i].held, i, 0, :red
            n += words[i].held.size
            i += 1
            break if i == rounds
          end
        end
      end.walk.count
    end

    assert_operator long, :<, short * 2
  end

  # A `break` in a loop or a block inside ends that one, so nothing here leaves the outer
  # `loop do` either.
  def test_a_loop_do_whose_breaks_all_end_inner_loops_runs_as_the_game_plays
    game = proc do
      m = 0
      passes = 0
      game_loop do
        loop do
          k = 0
          loop do
            k += 1
            break if k > 3
          end
          j = 0
          while j < 9
            j += 1
            break if j == 2
          end
          [1, 2, 3].each { |x| break if x == 2 }
          if passes < 3
            m += k + j
            passes += 1
          end
          wait_vblank
        end
      end
    end
    built_within(60, &game)

    assert_equal 18, game_player.run(built_program(&game), frames: 12)[:m]
  end

  def test_times_upto_downto_step_and_each_with_index_over_known_counts
    agrees("known counted walks", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        3.times { |i| m += i }
        2.upto(4) { |i| m += i * 10 }
        4.downto(2) { |i| m += i * 100 }
        0.step(9, 3) { |i| m += i * 1000 }
        [5, 6].each_with_index { |v, i| m += v * i }
      end
    end
  end

  # The last value of an exclusive Range is one below its end, whatever the step.
  def test_a_step_over_a_range_that_leaves_out_its_end
    agrees("(0...10).step(3)", reads: %i[m n], passes: 2, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        (0...10).step(3) { |at| m += at }
        (1...10).step(4) { |at| n += at }
      end
    end
    agrees("negative steps", reads: %i[m n o p q], passes: 2, on: COMPILER) do
      m = 0
      n = 0
      o = 0
      p = 0
      q = 0
      game_loop do
        (10...0).step(-1) { |at| m += at; n += 1 }
        (10...0).step(-2) { |at| o += at }
        (10..0).step(-3) { |at| p += at }
        (10...0).step(-1).each { |at| q += at }
        (10..0).step(-2).each { |at| q += at * 100 }
      end
    end
  end

  def test_counted_walks_over_a_number_the_game_works_out
    agrees("n.times, 1.upto(n), (0...n).each and for", reads: %i[m o p q], passes: 4, on: COMPILER) do
      n = 0
      m = o = p = q = 0
      game_loop do
        n += 1
        n.times { |i| m += i }
        1.upto(n) { |i| o += i }
        (0...n).each { |i| p += i * 2 }
        for i in 0..n
          q += i
        end
      end
    end
  end

  def test_a_large_known_count_is_a_loop_the_game_runs
    agrees("100.times", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop { 100.times { |i| m += i } }
    end
  end

  def test_break_and_next_on_a_played_test_in_a_known_count
    agrees("5.times with break and next on n", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        5.times do |i|
          next if i == n
          break if i > n + 1

          m += i
        end
      end
    end
  end

  def test_a_break_after_a_loop_inside_the_loop_it_leaves
    agrees("loop do ... 2.times ... break", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        i = 0
        loop do
          i += 1
          2.times { m += 1 }
          break if i > 1
        end
      end
    end
  end

  def test_loop_with_a_break
    agrees("loop do ... break", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        k = 0
        loop do
          k += 1
          break if k > n
        end
        m += k
      end
    end
  end

  def test_upto_a_played_end_with_a_block_that_takes_no_name
    agrees("1.upto(k) { m += 1 }, k 3", reads: %i[m], passes: 2, on: COMPILER) do
      k = 3
      m = 0
      game_loop do
        k += 0
        1.upto(k) { m += 1 }
      end
    end
    agrees("1.upto(k) { |i| m += i }, k -3", reads: %i[m], passes: 2, on: COMPILER) do
      k = -3
      m = 0
      game_loop do
        k += 0
        1.upto(k) { |i| m += i }
      end
    end
  end

  def test_a_for_index_after_a_played_loop_of_no_rounds
    agrees("for i in 0...n, i read after", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 0
        for i in 0...n # rubocop:disable Style/For -- the spelling under test
          m += 1
        end
        m += i.nil? ? 100 : 1
      end
    end
  end

  # --- a local first set under a test inside a known loop ---

  # The loop is gone round while building, so the local is made under the test in the first
  # round and met again, unset, under the same test in the next.
  def test_a_local_first_set_under_a_case_inside_a_known_while
    agrees("while, case st when :idle then t = i", reads: %i[m], passes: 3, on: COMPILER) do
      st = :idle
      m = 0
      game_loop do
        i0 = 0
        while i0 < 4
          i0 += 1
          case st
          when :idle then tl1 = i0
          end
          st = :jump
        end
        m += st == :jump ? 1 : 100
      end
    end
  end

  def test_a_local_first_set_under_an_if_inside_a_known_while_read_in_its_round
    agrees("while, if n > 1 then t = i, read there", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 4
          i0 += 1
          if n > 1
            tl1 = i0 * 10
            m += tl1
          end
          m += 1
        end
      end
    end
  end

  def test_a_local_first_set_under_a_test_inside_a_known_until
    agrees("until, case st when :idle then t = i, read there", reads: %i[m], passes: 3, on: COMPILER) do
      st = :idle
      m = 0
      game_loop do
        i0 = 0
        until i0 >= 3
          i0 += 1
          case st
          when :idle
            tl1 = i0
            m += tl1
          end
          st = st == :idle ? :jump : :idle
        end
      end
    end
  end

  # Unset after the first round, then set on both sides of a test in the next: Ruby's value on
  # every path, read after.
  def test_a_local_unset_in_one_round_then_set_on_both_sides_in_the_next
    agrees("round 1 one side, round 2 both sides", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          if i0 == 1
            tl1 = 5 if n > 2
          else
            if n > 1 # rubocop:disable Style/IfInsideElse -- the shape under test
              tl1 = 7
            else
              tl1 = 9
            end
            m += tl1
          end
        end
      end
    end
  end

  # A local set under a test in a later round only: unset in the rounds after it, as it is in
  # Ruby where the test does not hold.
  def test_a_local_set_under_a_test_in_a_later_round_only
    agrees("round 2 sets t under n > 1, read there", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 3
          i0 += 1
          if i0 == 2 && n > 1
            tl1 = n * 100
            m += tl1
          end
          m += 1
        end
      end
    end
  end

  # Set on every path in the first round, then under a test in the next and read there: the
  # first round's value where the test does not hold.
  def test_a_local_set_in_one_round_and_read_in_the_next
    agrees("round 1 sets t on both sides, round 2 under n > 2", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          if i0 == 1
            tl1 = n > 1 ? 1 : 2
          else
            tl1 = 30 if n > 2
            m += tl1
          end
        end
      end
    end
  end

  # Unset, then set on both sides of a test inside a block: set after the block's rounds.
  def test_a_local_unset_then_set_on_both_sides_inside_a_block
    agrees("unset t, then 2.times { if/else sets t }", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        2.times do |i|
          if n > i
            tl1 = 5
          else
            tl1 = i
          end
        end
        m += tl1
      end
    end
  end

  def test_a_local_unset_then_set_under_a_test_inside_a_block_read_after
    agrees("unset t, 2.times { t = 5 if n > 1 }, read after", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        2.times { tl1 = 5 if n > 1 }
        m += tl1 ? tl1 : 1000
      end
    end
  end

  # A `for` the game runs a known number of times: a local made in it is set after, and its
  # index too, but one made after a `next` may be skipped on every round, nil to Ruby.
  def test_a_local_made_in_a_large_known_for
    agrees("for i in 0...100, t = i, read after", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        for i in 0...100 # rubocop:disable Style/For -- the spelling under test
          tl1 = i
        end
        m += tl1 + i
      end
    end
    agrees("for i in 0...100, next on a test, i read after", reads: %i[m], passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        for i in 0...100 # rubocop:disable Style/For -- the spelling under test
          next if n > 0
        end
        m += i
      end
    end
    agrees("for i in 0...300, t = i before a next on a test, t read after", reads: %i[m], passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        for i in 0...300 # rubocop:disable Style/For -- the spelling under test
          tl1 = i
          next if n > 0

          m += 1
        end
        m += tl1
      end
    end
  end

  def test_a_local_made_after_a_next_in_a_known_for_read_after
    agrees("for i in 0...100, next on a test, t = i, read after", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        for i in 0...100 # rubocop:disable Style/For -- the spelling under test
          next if n > 0

          tl1 = i
        end
        m += tl1 ? tl1 : 1000
      end
    end
  end

  def test_a_local_first_set_under_a_test_inside_a_known_loop_read_after
    agrees("while, case st when :idle then t = i, t read after", reads: %i[m], passes: 4, on: COMPILER) do
      st = :idle
      m = 0
      game_loop do
        i0 = 0
        while i0 < 4
          i0 += 1
          case st
          when :idle then tl1 = i0
          end
          st = :jump
        end
        m += tl1 ? tl1 : 1000
      end
    end
  end

  # A local unset before a loop the game runs, set inside it: nil after where the loop went
  # round no times, and never a value no path set.
  def test_a_local_unset_then_set_in_a_loop_the_game_runs_read_after
    agrees("unset t, set in n.times, read after", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 0
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        n.times { tl1 = 4 }
        m += tl1 ? tl1 : 1000
      end
    end
  end

  # A loop the game runs that goes round at least once sets, on every pass, a local it sets
  # before any jump in it: Ruby has its value after the loop.
  def test_a_local_unset_then_set_in_a_loop_that_goes_round_once_at_least
    agrees("unset t, then loop do t = k ... break end", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        k = 0
        loop do
          k += 1
          tl1 = k * 10
          break if k > n
        end
        m += tl1
      end
    end
    agrees("unset t, then 100.times and for over 0...100 set t", reads: %i[m], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        100.times { |i| tl1 = i + n }
        m += tl1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl2 = 3 if n > i0
        end
        for i in 0...100 # rubocop:disable Style/For -- the spelling under test
          tl2 = i
        end
        m += tl2
      end
    end
  end

  def test_a_local_unset_then_set_after_a_break_in_a_loop_read_after
    agrees("unset t, then loop do break ... t = k end", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        k = 0
        loop do
          k += 1
          break if k > n

          tl1 = k
        end
        m += tl1 ? tl1 : 1000
      end
    end
    agrees("unset t, then loop do t = k under a test ... break end", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        i0 = 0
        while i0 < 2
          i0 += 1
          tl1 = 3 if n > i0
        end
        k = 0
        loop do
          k += 1
          tl1 = k if n > 2
          break if k > n
        end
        m += tl1 ? tl1 : 1000
      end
    end
  end

  # --- division ---

  def test_division_rounds_down_as_ruby_does
    agrees("-7 / 2 and others", reads: %i[a b c d e], passes: 2, on: COMPILER) do
      n = -6
      a = b = c = d = e = 0
      game_loop do
        n -= 1
        a = n / 2
        b = n / 3
        c = n % 3
        d = n.remainder(3)
        e = 7 / n
      end
    end
  end

  def test_division_toward_zero_when_the_game_asks
    game = VBlank.game("ZERO", consoles: %i[gba gbc snes genesis ps1 dos], division: :toward_zero) do
      screen :bitmap
      n = -7
      a = 0
      game_loop { a = n / 2 }
    end

    assert_equal(-3, game_player.run(game.program(console: game_console), frames: 2)[:a])
  end

  def test_division_toward_zero_changes_only_slash_and_percent
    played = toward_zero(2) do
      n = -7
      k = -1
      a = b = c = d = e = 0
      game_loop do
        n += 0
        k += 0
        a = n.div(2)
        b = n.modulo(2)
        c = n % 2
        d = -7.div(2)
        e = 0
        0.step(k, 2) { e += 1 }
      end
    end

    assert_equal({ a: -4, b: 1, c: -1, d: -4, e: 0 }, %i[a b c d e].to_h { |name| [name, played[name]] })
  end

  def test_division_toward_zero_of_known_and_played_numbers
    played = toward_zero(2) do
      n = -7
      a = b = c = d = 0
      game_loop do
        n += 0
        a = n / 3
        b = 7 / 2
        c = -7 / 2
        d = 7.remainder(2) + (-7 % 2)
      end
    end

    assert_equal({ a: -2, b: 3, c: -3, d: 0 }, %i[a b c d].to_h { |name| [name, played[name]] })
    error = assert_raises(VBlank::IR::ProgramError) do
      toward_zero(3) do
        n = 0
        game_loop do
          n += 1
          n = 7 / 0 if n > 1
        end
      end
    end
    assert_match(/divided by 0 \(ZeroDivisionError\)/, error.message)
  end

  def test_a_known_divide_by_zero_stops_where_the_line_runs
    stops("7 / 0 under a test", /divided by 0 \(ZeroDivisionError\)/, passes: 3, on: COMPILER) do
      n = 0
      q = 0
      game_loop do
        n += 1
        q = 7 / 0 if n > 1
      end
    end
  end

  def test_a_known_remainder_by_zero_toward_zero_stops
    error = assert_raises(VBlank::IR::ProgramError) do
      toward_zero(3) do
        n = 0
        q = 0
        game_loop do
          n += 1
          q = 7 % 0 if n > 1
        end
      end
    end
    assert_match(/divided by 0 \(ZeroDivisionError\)/, error.message)
  end

  def test_dividing_by_zero_stops_the_game_with_rubys_words
    stops("n / d with d 0", /divided by 0 \(ZeroDivisionError\)/, passes: 3, on: COMPILER) do
      n = 7
      d = 2
      a = 0
      game_loop do
        d -= 1
        a = n / d
      end
    end
  end

  # The game built on the compiler with `division: :toward_zero`, played +passes+ passes.
  # Ruby works a keyword out once, as the call is made: `stop_when:` is false, so the loop goes all five rounds, and
  # the count it changes is changed once. A copy of a read is made again each round (TestUnpackingRoutines), a
  # write of the game's is not. Ruby's answer: c is 1 and k is 5. (RubyAnswers' `repeat` takes no `stop_when:`.)
  def test_a_stop_when_that_changes_a_local_changes_it_once
    player = played_game(2, :compiled) do
      c = 0
      k = 0
      game_loop do
        c = 0
        k = 0
        repeat(5, stop_when: (c += 1) > 2) { k += 1 }
      end
    end

    assert_equal [1, 5], [player[:c], player[:k]]
  end

  # The loop's test reads `hit`, which the body sets, so it is asked again before each round. Where every copy is kept
  # (shortcut copies_left_out off) the test's own copy is made before the loop and must be made again each round too,
  # or the loop never sees `hit` change and goes all five rounds. Ruby's answer for the same intent: two rounds.
  def test_a_stop_when_on_a_variable_the_body_sets_stops_with_every_copy_kept
    [VBlank::RubyCompiler::Shortcuts::ALL_ON, VBlank::RubyCompiler::Shortcuts.without(:copies_left_out)].each do |shortcuts|
      program = built_program(:compiled, shortcuts: shortcuts) do
        rx = 3
        k = 0
        hit = 0
        game_loop do
          rx = 3
          k = 0
          hit = 0
          repeat(5, stop_when: hit == 1) do
            rx += 1
            k += 1
            hit = 1 if rx >= 5
          end
        end
      end

      assert_equal 2, game_player.run(program, frames: 2)[:k], "shortcuts off: #{shortcuts.off.inspect}"
    end
  end

  # The program of +game+, built in a thread that has +seconds+ to finish: a build that does not
  # end fails the test in place of holding the run.
  private def built_within(seconds, &game)
    build = Thread.new { built_program(&game) }
    return build.value if build.join(seconds)

    build.kill
    flunk "the build did not end in #{seconds} s"
  end

  private def toward_zero(passes, &game)
    settings = VBlank::RubyCompiler::Settings.new(allow: answer_parts, division: :toward_zero)
    program = VBlank::Cartridge::EvaluatedGame.new(VBlank::RubyCompiler.game_block(game, settings)).program
    game_player.run(program, frames: passes)
  end

  def test_a_break_with_a_value_from_a_known_loop
    agrees("x = loop { break k if ... }", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        k = 0
        found = loop do
          k += 3
          break k if k > 10
        end
        m += found
      end
    end
  end

  def test_a_break_with_a_value_from_a_loop_the_game_runs
    agrees("x = loop { break n * 2 if n > ... }", reads: %i[m n], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        start = n
        found = loop do
          n += 1
          break n * 2 if n > start + 2
        end
        m += found
      end
    end
  end

  def test_a_break_with_a_value_from_a_while_the_game_runs
    agrees("while ... break n end", reads: %i[m], passes: 4) do
      n = 0
      m = 0
      game_loop do
        n += 1
        found = while n < 100
                  break n if n.odd?

                  n += 1
                end
        m = found ? 1 : 0
      end
    end
  end

  def test_next_with_a_value_in_a_counted_walk_works_out_the_value
    agrees("next (k += 1) if ...", reads: %i[m k], passes: 3, on: COMPILER) do
      k = 0
      m = 0
      game_loop do
        3.times do |i|
          next (k += 1) if (i + k).odd?

          m += 1
        end
      end
    end
  end

  def test_a_counted_walk_gives_its_receiver_or_what_a_break_gave
    agrees("found = 4.times { |i| break i * 10 if ... }", reads: %i[m n], passes: 2, on: COMPILER) do
      m = 0
      n = 0
      game_loop do
        found = 4.times { |i| break i * 10 if i == 2 }
        m += found
        n += 3.times { m += 1 }
      end
    end
  end

  # Ruby works out the right side of `&&` and `||` where the left has not decided, and not before: a
  # local it writes is as it was where it did not.
  def test_a_known_local_written_on_the_right_of_and_or_or
    agrees("a > 2 && (n = 5) == 5", reads: %i[b c d], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        n = 7
        b += 1 if a > 2 && (n = 5) == 5
        b += n
        m = 7
        c += 1 if a > 2 || (m = 5) == 4
        c += m
        k = 1
        a > 3 and k = 2
        a > 3 or k += 4
        d += k
        d += 100 if (case a when 2, (k = 9) then true else false end)
        d += k
      end
    end
  end

  def test_a_jump_on_the_right_of_and_or_or
    agrees("i + a > 3 && next", reads: %i[b], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        5.times do |i|
          b += 1
          i + a > 3 && next
          b += 10
        end
        5.times do |i|
          b += 1
          i + a > 4 and break
          i + a > 2 or next
          b += 10
        end
        i = 0
        while i < a + 5
          i += 1
          i + a > 3 && break
          b += 10
        end
        i = 0
        loop do
          i += 1
          b += 1
          i + a > 6 and break
          b += 10
        end
        5.times do |k|
          if k + a > 3 && (next)
            b += 1
          end
          x = k + a > 2 ? (break) : 2
          b += x
        end
      end
    end
  end

  def test_a_jump_in_the_test_of_a_loop_is_refused
    refused("while a < 5 && (break)", /`break` in the test of a loop the game runs/, on: :compiled) do
      a = 0
      game_loop do
        a += 1
        while a < 5 && (break)
          a += 1
        end
      end
    end
  end

  def test_a_jump_in_the_test_of_a_known_loop
    agrees("while i < 5 && (i < 3 || (break))", reads: %i[a], on: COMPILER) do
      a = 0
      game_loop do
        i = 0
        while i < 5 && (i < 3 || (break))
          i += 1
          a += 1
        end
      end
    end
  end

  def test_a_lambda_in_a_when_is_refused
    refused("when ->", /A lambda in a `when`/, on: :compiled) do
      a = 0
      limit = 1
      over = ->(n) { n > limit }
      game_loop do
        limit += 1
        a = case 3 when over then 1 else 2 end
      end
    end
  end

  # A local that one side of a test sets on some of its own paths, set by the other side and again after.
  def test_a_local_set_on_some_paths_of_one_side_and_by_the_other
    agrees("tl = a * 2", reads: %i[b c], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      game_loop do
        a += 1
        if a > 1
          if a > 2
            b += 1
          else
            tl = a * 2
            b += tl
          end
        else
          tl = a + 5
          b += tl
        end
        if a > 2
          tl = 4
          c += tl
        end
      end
    end
  end

  # The body runs only where the whole test held, so a local its right side wrote is set there.
  def test_a_local_written_on_the_right_of_a_test_is_set_in_its_body
    agrees("if a > 2 && (n = 5) == 5", reads: %i[b c d], passes: 6, on: COMPILER) do
      a = 0
      b = 0
      c = 0
      d = 0
      game_loop do
        a += 1
        if a > 2 && (n = 5) == 5
          b += n
        end
        if a > 1 && (m = a * 2) < 9 && (k = m + 1) > 5
          c += m + k
        else
          m = 2
        end
        c += m
        d += a > 3 && (j = a) > 4 ? j : 1
        d += 10 unless !(a > 2 && (i = 4) == 4)
        unless a > 2 && (z = a) > 3
          d += 100
        else
          d += z
        end
      end
    end
  end

  def test_a_number_on_the_right_of_a_test_the_game_keeps
    agrees("x = a > 2 || a", reads: %i[b], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        x = a > 2 || a
        b += x == true ? 10 : 1
      end
    end
    agrees("x = a > 2 && a", reads: %i[b], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        x = a > 2 && a
        b += 1 if x
      end
    end
  end

  def test_a_number_on_the_right_of_a_test_is_true
    agrees("if a > 2 || a", reads: %i[b], passes: 4, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        b += 1 if a > 2 && a
        b += 10 if !(a > 2 || a + 1)
        b += 100 unless (a > 3) && a
        i = 0
        while i < 3 && a
          i += 1
          b += 1
        end
        f = a > 2 && a < 4
        b += 1000 if f
        b += 1 if a == (a > 1)
      end
    end
  end

  def test_next_in_a_second_test_of_a_when
    agrees("case a when 2, (a > 3 && next)", reads: %i[b], passes: 5, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        a += 1
        case a when 2, (a > 3 && next) then b += 1 else b += 5 end
        case when a == 2, (a > 2 && next) then b += 1 else b += 5 end
        b += 10
      end
    end
  end

  # --- next in a block a game verb is given ---

  def test_next_in_a_repeat_under_a_known_test
    agrees("repeat(5) { |i| next if i.odd?; m += i }", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        repeat(5) do |i|
          next if i.odd?

          m += i
        end
      end
    end
  end

  def test_next_in_a_repeat_under_a_played_test
    agrees("repeat(4) { |i| next if i == n; m += i }", reads: %i[m], passes: 5, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(4) do |i|
          next if i == n

          m += i
        end
      end
    end
  end

  def test_next_in_a_repeat_whose_count_is_played
    agrees("repeat(n) { |i| next if i == 1; m += 10 + i }", reads: %i[m], passes: 5, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(n) do |i|
          next if i == 1

          m += 10 + i
        end
      end
    end
  end

  def test_next_in_every_under_a_known_and_a_played_test
    agrees("every(2) { next if n > 3; m += 1 }", reads: %i[m], passes: 12, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        every(2) do
          next if n > 8

          m += 1
          next unless n.odd?

          m += 10
        end
      end
    end
  end

  def test_next_in_an_each_over_a_list
    agrees("xs.each { |x| next if x == n; m += x }", reads: %i[m], passes: 5, on: COMPILER) do
      xs = [1, 2, 3, 4]
      n = 0
      m = 0
      game_loop do
        n += 1
        xs.each do |x|
          next if x == n
          next if x == 4 && n == 3

          m += x
        end
      end
    end
  end

  def test_next_in_each_with_index_over_a_list
    agrees("xs.each_with_index { |x, i| next if i == n; m += x * i }", reads: %i[m], passes: 5, on: COMPILER) do
      xs = [5, 6, 7, 8]
      n = 0
      m = 0
      game_loop do
        n += 1
        xs.each_with_index do |x, i|
          next if i == n

          m += x * i
        end
      end
    end
  end

  def test_next_in_a_played_list_walk_with_a_value
    agrees("list.each { |x| next (m += 1) if x.odd?; m += x }", reads: %i[m], passes: 4, on: COMPILER) do
      xs = [0, 0, 0]
      m = 0
      game_loop do
        xs[m % 3] += 1
        xs.each do |x|
          next (m += 1) if x.odd?

          m += x
        end
      end
    end
  end

  def test_next_in_a_func_body
    agrees("func(:bump) { next if k > 2; m += 1 }", reads: %i[m], passes: 6, on: COMPILER) do
      k = 0
      m = 0
      func(:bump) do
        next if k > 2

        m += 1
      end
      game_loop do
        k += 1
        call :bump
      end
    end
  end

  def test_next_in_a_walk_of_structs_the_game_changes
    agrees("balls.each { |ball| next if ball.speed > n; ball.x += ball.speed }", reads: %i[m], passes: 5, on: COMPILER) do
      balls = [NextBall.new(10, 1), NextBall.new(20, 3), NextBall.new(30, 2)]
      n = 0
      m = 0
      game_loop do
        n += 1
        balls.each do |ball|
          next if ball.speed > n

          ball.x += ball.speed
        end
        m = balls.sum { |ball| ball.x }
      end
    end
  end

  def test_next_with_a_value_and_inside_a_test_in_a_repeat
    agrees("repeat(4) { |i| a > 1 && next; next (m += 1) if i == 2; m += 10 }", reads: %i[m a], passes: 4, on: COMPILER) do
      a = 0
      m = 0
      game_loop do
        a += 1
        repeat(4) do |i|
          a > 2 && next
          next (m += 1) if i == 2

          m += 10
        end
      end
    end
  end

  def test_a_local_set_before_and_after_a_next_in_a_repeat
    agrees("repeat(3) { t = i; next if t == n; u = t * 2; m += u }", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(3) do |i|
          t = i
          next if t == n

          u = t * 2
          m += u
        end
      end
    end
  end

  def test_next_in_a_block_inside_a_repeat_belongs_to_that_block
    agrees("repeat(2) { 3.times { |j| next if j == 1; m += j }; m += 100 }", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        repeat(2) do
          3.times do |j|
            next if j == 1

            m += j
          end
          m += 100
        end
      end
    end
  end

  # --- break in a repeat ---

  def test_break_in_a_repeat_under_a_played_test
    agrees("repeat(5) { |i| m += 1; break if i + k > 6 }", reads: %i[k m], passes: 8, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        repeat(5) do |i|
          m += 1
          break if i + k > 6
        end
      end
    end
  end

  def test_break_in_a_repeat_under_a_known_test
    agrees("repeat(5) { |i| break if i == 2; m += 1 }", reads: %i[m], passes: 3, on: COMPILER) do
      m = 0
      game_loop do
        repeat(5) do |i|
          break if i == 2

          m += 1
        end
      end
    end
  end

  def test_break_in_a_repeat_whose_count_is_played
    agrees("repeat(n) { |i| break if i == 3; m += 10 + i }", reads: %i[m], passes: 7, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(n) do |i|
          break if i == 3

          m += 10 + i
        end
      end
    end
  end

  def test_break_in_nested_repeats_leaves_the_inner_only
    agrees("repeat(3) { repeat(4) { break if j == k }; outer += 1 }", reads: %i[k m outer], passes: 5, on: COMPILER) do
      k = m = outer = 0
      game_loop do
        k += 1
        repeat(3) do
          repeat(4) do |j|
            break if j == k

            m += 1
          end
          outer += 1
        end
      end
    end
  end

  def test_break_in_a_repeat_in_a_func_and_beside_one_in_the_loop
    agrees("repeat in a func and in the loop", reads: %i[k m n], passes: 6, on: COMPILER) do
      k = m = n = 0
      func(:count_up) do
        repeat(6) do |i|
          break if i >= k

          m += 1
        end
      end
      game_loop do
        k += 1
        call :count_up
        repeat(4) do |i|
          n += 1
          break if i == k
        end
      end
    end
  end

  def test_a_local_set_before_and_after_a_break_in_a_repeat
    agrees("repeat(3) { t = i; break if t == n; u = t * 2; m += u }", reads: %i[m], passes: 4, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(3) do |i|
          t = i
          break if t == n

          u = t * 2
          m += u
        end
      end
    end
  end

  def test_break_in_a_block_inside_a_repeat_belongs_to_that_block
    agrees("repeat(2) { 3.times { |j| break if j == 1; m += j }; m += 100 }", reads: %i[m], passes: 2, on: COMPILER) do
      m = 0
      game_loop do
        repeat(2) do
          3.times do |j|
            break if j == 1

            m += j
          end
          m += 100
        end
      end
    end
  end

  def test_break_and_next_in_one_repeat_block
    agrees("repeat(6) { |i| next if i.odd?; break if i + k > 7; m += 10 + i }", reads: %i[k m], passes: 8, on: COMPILER) do
      k = m = 0
      game_loop do
        k += 1
        repeat(6) do |i|
          next if i.odd?
          break if i + k > 7

          m += 10 + i
        end
      end
    end
  end

  def test_break_before_next_in_one_repeat_block_and_a_local_after_them
    agrees("repeat(5) { break if i == n; t = i; next if t == 1; u = t * 3; m += u }", reads: %i[m], passes: 6, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        repeat(5) do |i|
          break if i == n

          t = i
          next if t == 1

          u = t * 3
          m += u
        end
        m += 100
      end
    end
  end

  def test_break_and_next_in_nested_repeats_leave_the_inner_only
    agrees("repeat(3) { repeat(4) { next if j == 1; break if j == k; m += 1 }; outer += 1 }", reads: %i[k m outer], passes: 5, on: COMPILER) do
      k = m = outer = 0
      game_loop do
        k += 1
        repeat(3) do
          repeat(4) do |j|
            next if j == 1
            break if j == k

            m += 1
          end
          outer += 1
        end
      end
    end
  end

  def test_break_in_every_ends_that_run_of_the_block
    agrees("every(2) { break if n > 3; m += 1 }", reads: %i[n m], passes: 12, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        every(2) do
          break if n > 5

          m += 1
        end
      end
    end
  end

  def test_break_and_next_in_every
    agrees("every(2) { next if n == 4; break if n > 7; m += 1 }", reads: %i[n m], passes: 12, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        every(2) do
          next if n == 4
          break if n > 7

          m += 1
        end
      end
    end
  end
end
