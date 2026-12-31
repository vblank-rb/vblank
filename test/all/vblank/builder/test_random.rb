# frozen_string_literal: true

require "test_helper"

# The randomness DSL: `seed`, `roll`, `rand`, `chance`. A deterministic
# pseudo-random stream — the same seed always replays the same sequence, and it's
# built entirely from ordinary IR ops (a multiply-and-add churning a hidden var),
# so both backends agree for free.
#
# The games a marker is drawn in at a rolled position, shared with the Advance cartridge's own
# tests (test/lowering/gba/vblank/builder/test_random_cartridge.rb).
module RandomGames
  # The real usage: stir every frame on a title screen until the player presses
  # START. Two players with different reaction times get different games; the same
  # reaction time replays the same one.
  private def reaction_program
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :white
      done = 0
      game_loop do
        wait_vblank
        if done == 0
          randomize
          if pressed(:start)
            roll :rx, 0..200
            done = 1
          end
        end
        if done > 0
          draw_rect_at :rx, 80, 4, 4, :red
          halt
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # A 4x4 marker drawn at a rolled (x, y) on a white field.
  private def marker_program
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap
      clear_screen :white
      roll :x, 0..200
      roll :y, 0..140
      draw_rect_at :x, :y, 4, 4, :red
      halt
    end
    builder.finalize_program
    builder.program
  end
end

# These assert behavior: build a tiny program through the DSL, run it on every run's
# player, and read the numbers it drew — never the tree it built. The emulator tests in
# test/lowering/gba/vblank/builder/test_random_cartridge.rb confirm the same draws land on
# the Advance's cartridge, which (running the same IR) also proves the two backends produce
# an identical sequence.
class TestRandom < Minitest::Test
  include RandomGames

  # Build through the DSL and run it on the reference backend, returning the
  # interpreter so a test can read the variables the draws wrote.
  private def interpret(**opts, &block)
    ruby = game_player
    ruby.run(tree(&block), **opts)
    ruby
  end

  # Build the IR tree without running it (for the guardrail and shape tests).
  private def tree(&block)
    builder = Builder.new
    builder.instance_eval(&block)
    builder.finalize_program
    builder.program
  end

  # Draw n values from `range` into vars d0..d(n-1) and read them back in order.
  private def draw_sequence(n, range, seed: 42)
    i = interpret do
      seed seed
      n.times { |k| roll :"d#{k}", range }
    end
    Array.new(n) { |k| i[:"d#{k}"] }
  end

  # ---- determinism: the same seed replays the same sequence ----

  def test_same_seed_replays_the_same_sequence
    first  = draw_sequence(8, 0..999, seed: 1234)
    second = draw_sequence(8, 0..999, seed: 1234)
    assert_equal first, second, "a fixed seed must reproduce its sequence every run"
  end

  def test_different_seeds_diverge
    from_one = draw_sequence(8, 0..999, seed: 1)
    from_two = draw_sequence(8, 0..999, seed: 2)
    refute_equal from_one, from_two, "different seeds should give different sequences"
  end

  # An unseeded game still runs from a fixed default, so it's reproducible too.
  def test_unseeded_stream_is_deterministic
    run = lambda do
      i = interpret { 5.times { |k| roll :"d#{k}", 0..999 } }
      Array.new(5) { |k| i[:"d#{k}"] }
    end
    assert_equal run.call, run.call, "an unseeded stream must still be reproducible"
  end

  # ---- draws land in range ----

  def test_roll_stays_within_an_inclusive_range
    draw_sequence(50, 3..7, seed: 99).each do |v|
      assert_includes 3..7, v, "roll 3..7 produced #{v}, out of range"
    end
  end

  def test_roll_stays_within_an_exclusive_range
    draw_sequence(50, 0...10, seed: 7).each do |v|
      assert_includes 0..9, v, "roll 0...10 produced #{v}, out of range"
    end
  end

  def test_roll_covers_a_negative_range
    values = draw_sequence(50, -2..2, seed: 5)
    values.each { |v| assert_includes(-2..2, v, "roll -2..2 produced #{v}") }
    assert_operator values.uniq.size, :>, 1, "a real range should produce more than one value"
  end

  # A single-value range is a corner the reduction must still get right.
  def test_roll_of_a_one_value_range_is_that_value
    draw_sequence(4, 5..5, seed: 3).each { |v| assert_equal 5, v }
  end

  # The widest allowed span — every 15-bit color — must be accepted and in range,
  # backing the claim that real game ranges never hit the cap.
  def test_roll_covers_the_full_color_range
    draw_sequence(30, 0..0x7FFF, seed: 8).each do |v|
      assert_includes 0..0x7FFF, v, "a full-color-range roll produced #{v}, out of range"
    end
  end

  # ---- quality: draws come from the high bits, so a coin flip doesn't just
  # alternate 0,1,0,1 (the classic low-bit tell of a naive generator) ----

  def test_a_coin_flip_does_not_simply_alternate
    flips = draw_sequence(20, 0..1, seed: 2024)
    assert_equal [0, 1].sort, flips.uniq.sort, "a coin flip should turn up both faces"
    assert flips.each_cons(2).any? { |a, b| a == b },
           "a strictly alternating sequence is the low-bit footgun this must avoid"
  end

  # ---- rand: the value form ----

  def test_rand_assigns_a_value_in_range
    i = interpret do
      seed 1
      draws = Array.new(10, 0)
      game_loop do
        10.times { |k| draws[k] = rand(1..6) }
        halt
      end
    end
    (0...10).each { |k| assert_includes 1..6, i.list(:draws)[k], "rand(1..6) out of range" }
  end

  # `x = rand(1..6)` draws the numbers `roll :x, 1..6` does, from the same stream, and keeps no
  # variable of its own for the draw.
  def test_rand_assigned_to_a_variable_draws_what_roll_draws
    rolled = interpret do
      seed 7
      game_loop { roll :x, 1..6 }
    end
    drawn = interpret do
      seed 7
      x = 0
      game_loop { x = rand(1..6) }
    end
    assert_equal rolled[:x], drawn[:x]
  end

  # `roll :x` writes the number the local `x` keeps, as `x = rand(1..6)` does.
  def test_rand_assigned_to_a_variable_is_as_small_as_roll
    program = lambda do |assigned|
      builder = VBlank::Builder.new
      builder.instance_eval do
        x = 0
        game_loop do
          if assigned
            x = rand(1..6)
          else
            roll :x, 1..6
          end
        end
      end
      builder.finalize_program
      builder.program
    end
    rolled = program.call(false)
    drawn = program.call(true)
    assert_equal rolled.walk.count, drawn.walk.count, "a copy of the draw is left out"
  end

  # A timer's handler runs between any two lines of the game. It would see x holding the stream's
  # bits, then their absolute value, before the draw is done, so the draw goes into a variable of
  # its own and x is set in one store.
  def test_rand_is_drawn_apart_where_a_timer_handler_reads_the_variable
    draws_into_copy = lambda do |handler_reads|
      builder = VBlank::Builder.new
      builder.instance_eval do
        screen :bitmap
        x = 0
        seen = 0
        beat = timer :beat, per_second: 60
        beat.on_tick { seen = x } if handler_reads
        game_loop { x = rand(0..3) }
      end
      builder.finalize_program
      builder.program.walk.any? do |node|
        node.kind == :set && node.var == :x && node.value.kind == :var_ref && node.value.name.to_s.start_with?("__rand_")
      end
    end
    assert draws_into_copy.call(true), "a handler reads x, so x is set in one store"
    refute draws_into_copy.call(false), "nothing else reads x, so the draw goes into it"
  end

  def test_rand_of_a_number_picked_while_the_game_runs_draws_as_the_range_does
    drawn = [->(top) { rand(top) }, ->(top) { rand(0...top) }].map do |draw|
      ruby = interpret(frames: 6) do
        seed 3
        k = 0
        draws = Array.new(6, 0)
        game_loop do
          draws[k % 6] = instance_exec(k % 4 < 2 ? 5 : 900, &draw)
          k += 1
        end
      end
      ruby.list(:draws)
    end
    assert_equal drawn.last, drawn.first
    assert_operator drawn.first.max, :>, 5
  end

  def test_rand_composes_inside_an_expression
    # rand(0..0) always draws 0, so the sum is a fixed, checkable number — this
    # exercises the whole draw pipeline feeding an expression, deterministically.
    i = interpret do
      x = 0
      game_loop do
        x = rand(0..0) + 100
        halt
      end
    end
    assert_equal 100, i[:x]
  end

  def test_two_draws_in_one_expression_are_independent
    # Each rand() gets its own hidden var and churns the stream once, so the two
    # halves of the product are separate draws (their own values), not the same one.
    i = interpret do
      seed 42
      y = 0
      game_loop do
        y = rand(10..10) * rand(2..2) # fixed operands: 10 * 2, proves both draws ran
        halt
      end
    end
    assert_equal 20, i[:y]
  end

  # ---- chance: a Condition true a given percent of the time ----

  def test_chance_zero_never_fires_and_hundred_always_fires
    i = interpret do
      seed 1
      never = 0
      always = 0
      repeat 10 do
        never += 1 if chance(0)
        always += 1 if chance(100)
      end
    end
    assert_equal 0,  i[:never],  "chance(0) must never fire"
    assert_equal 10, i[:always], "chance(100) must always fire"
  end

  def test_chance_fifty_fires_about_half_the_time
    i = interpret do
      seed 777
      hits = 0
      repeat(100) { hits += 1 if chance(50) }
    end
    # Deterministic given the seed, but assert a band so the test states the intent
    # (roughly half) rather than pinning an incidental exact count.
    assert_includes 30..70, i[:hits], "chance(50) fired #{i[:hits]}/100 times — not near half"
  end

  # ---- randomize: entropy from the player's reaction time ----

  # Stirring moves the stream, so a draw after N stirs differs from one after M.
  def test_randomize_stirs_the_stream
    after = lambda do |stirs|
      i = interpret do
        seed 100
        stirs.times { randomize }
        roll :r, 0..30_000
      end
      i[:r]
    end
    assert_equal after.call(3), after.call(3), "the same number of stirs is reproducible"
    refute_equal after.call(3), after.call(8), "a different number of stirs should land elsewhere"
  end

  # Press START on a given frame (held from then on, so its edge fires that frame).
  private def press_start_on(frame)
    ->(f) { f >= frame ? [:start] : [] }
  end

  private def result_when_start_pressed_on(frame)
    game_player.input_each_frame(&press_start_on(frame)).run(reaction_program)[:rx]
  end

  def test_reaction_time_decides_the_outcome
    quick = result_when_start_pressed_on(2)
    slow  = result_when_start_pressed_on(9)
    assert_includes 0..200, quick
    assert_includes 0..200, slow
    refute_equal quick, slow, "a different reaction time should give a different draw"
  end

  def test_same_reaction_time_replays_the_same_outcome
    assert_equal result_when_start_pressed_on(5), result_when_start_pressed_on(5)
  end

  def test_randomize_marker_lands_where_it_was_drawn
    # Hold START from the first frame (a fixed timing), so the draw position is defined.
    i = game_player.input_each_frame { [:start] }.run(reaction_program)
    x = i[:rx]
    assert_equal Color.resolve(:red), i.screen.pixel(x, 80), "the game drew the marker at x=#{x}"
  end

  # ---- the boot seed: planted once, at the very start ----

  def test_the_default_seed_is_planted_first_when_unseeded
    program = tree { roll :x, 0..9 }
    first = program.children.first
    assert_equal :set, first.kind
    assert_equal Builder::RNG_STATE, first.var
    assert_equal Builder::DEFAULT_SEED, first.value.value
  end

  def test_no_boot_seed_when_randomness_is_unused
    program = tree do
      x = 1
      game_loop { x += 1 if pressed(:a) } # a write, so that x is a number the game keeps
    end
    refute program.children.any? { |n| n.kind == :set && n.var == Builder::RNG_STATE },
           "a game that never draws shouldn't carry the random stream at all"
  end

  # ---- guardrails: misuse gets a plain error ----

  def test_roll_rejects_a_non_range
    err = assert_raises(ArgumentError) { tree { roll :x, 5 } }
    assert_match(/range/, err.message)
  end

  # Ruby's `rand`, `rand(0)`, `rand(-3)` and `rand(1.5)` give other things than a whole number
  # from 0 up to the number, so each is refused, in setup and in the loop, saying what to write.
  def test_rand_of_what_is_no_number_above_zero_says_what_to_write
    [[], [nil], [0], [-3], [1.5]].each do |given|
      in_setup = assert_raises(ArgumentError, given.inspect) { tree { rand(*given) } }
      in_loop = assert_raises(ArgumentError, given.inspect) do
        tree do
          x = 0
          game_loop { x = rand(*given) }
        end
      end
      [in_setup, in_loop].each { |err| assert_match(/rand\(6\)/, err.message) }
    end
  end

  def test_rand_of_a_number_the_game_works_out_is_refused_in_plain_words
    err = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(size)
        end
      end
    end
    assert_match(/rand\(1000\) % size/, err.message)
  end

  # A range the game works out the end of is quoted as the author wrote it, with the line that
  # draws from the same numbers.
  def test_rand_of_a_range_with_an_end_the_game_works_out_shows_the_line_that_draws_from_it
    below = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(0...size)
        end
      end
    end.message
    from_one = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(1..size)
        end
      end
    end.message
    through = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(0..size)
        end
      end
    end.message

    assert_match(/0\.\.\.the variable `size`/, below)
    assert_includes below, "keep the remainder: `rand(1000) % size`."
    assert_includes from_one, "keep the remainder: `rand(1000) % size + 1`."
    assert_includes through, "keep the remainder: `rand(1000) % (size + 1)`."
    [below, from_one, through].each { |message| refute_match(/#</, message) }
  end

  # The lines shown, played: each draws every number of its range and no other.
  def test_the_lines_shown_for_a_range_draw_from_that_range
    i = interpret do
      seed 3
      size = 4
      below = Array.new(40, 0)
      from_one = Array.new(40, 0)
      through = Array.new(40, 0)
      game_loop do
        40.times do |k|
          below[k] = rand(1000) % size
          from_one[k] = rand(1000) % size + 1
          through[k] = rand(1000) % (size + 1)
        end
        halt
      end
    end

    assert_equal (0...4).to_a, i.list(:below).to_a.uniq.sort
    assert_equal (1..4).to_a, i.list(:from_one).to_a.uniq.sort
    assert_equal (0..4).to_a, i.list(:through).to_a.uniq.sort
  end

  # A game's build knows what is written on the line, so the line shown is the author's own.
  def test_rand_in_a_built_game_shows_the_number_as_the_game_writes_it
    cart = Struct.new(:size)
    { built_refusal do
        @size = 1
        x = 0
        game_loop do
          @size += 1
          x = rand(0...@size)
        end
      end => "rand(1000) % @size",
      built_refusal do
        box = cart.new(1)
        x = 0
        game_loop do
          box.size += 1
          x = rand(1..box.size)
        end
      end => "rand(1000) % box.size + 1",
      built_refusal do
        size = 1
        x = 0
        game_loop do
          size += 1
          x = rand(size * 2)
        end
      end => "rand(1000) % (size * 2)" }.each do |message, line|
      assert_includes message, "keep the remainder: `#{line}`."
    end
  end

  private def built_refusal(&game)
    assert_raises(ArgumentError) { VBlank.build("DRAW", console: :gba, out: StringIO.new, err: StringIO.new, &game) }.message
  end

  # No line is shown where the line cannot be written.
  def test_rand_shows_no_line_for_a_start_it_cannot_write
    from_two = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(2..size)
        end
      end
    end.message
    below_from_one = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(1...size)
        end
      end
    end.message
    to_nine = assert_raises(ArgumentError) do
      tree do
        x = 0
        size = 1
        game_loop do
          size += 1
          x = rand(size..9)
        end
      end
    end.message

    [from_two, below_from_one, to_nine].each do |message|
      assert_includes message, "keep the remainder with `%`."
      refute_match(/rand\(1000\)/, message)
    end
  end

  def test_rand_of_a_number_rejects_more_values_than_a_draw_can_cover
    err = assert_raises(ArgumentError) { tree { rand(100_000) } }
    assert_match(/at most/, err.message)
  end

  def test_roll_rejects_non_whole_number_bounds
    err = assert_raises(ArgumentError) { tree { roll :x, 0.0..1.0 } }
    assert_match(/whole numbers/, err.message)
  end

  def test_roll_rejects_an_endless_range
    err = assert_raises(ArgumentError) { tree { roll :x, (0..) } }
    assert_match(/whole numbers/, err.message)
  end

  def test_roll_rejects_an_empty_range
    err = assert_raises(ArgumentError) { tree { roll :x, 9..3 } }
    assert_match(/empty/, err.message)
  end

  # Ruby's `srand` seeds Ruby's generator, and the game's `rand` draws from the game's own
  # generator, so `srand(5)` then `rand` would give numbers Ruby does not give. It is refused.
  def test_srand_in_a_game_is_refused_and_points_at_seed
    err = assert_raises(ArgumentError) { tree { srand(5) } }
    assert_match(/`srand`/, err.message)
    assert_match(/`seed 5`/, err.message)
    assert_match(/Random\.new/, err.message)
    assert_match(/test_random\.rb:\d+/, err.message)
  end

  def test_seed_then_rand_still_draws_as_before
    first = interpret do
      seed 5
      roll :a, 0..999
    end
    again = interpret do
      seed 5
      roll :a, 0..999
    end
    assert_equal again[:a], first[:a]
  end

  # A bignum bound would wrap through the console's 32-bit numbers to something
  # bogus (worst case a zero width, i.e. a divide-by-zero in the reduction).
  def test_roll_rejects_a_bound_too_big_for_32_bits
    err = assert_raises(ArgumentError) { tree { roll :x, 0..(2**40) } }
    assert_match(/32-bit/, err.message)
  end

  # A range wider than a draw can resolve would silently never reach its top.
  def test_roll_rejects_a_range_wider_than_a_draw_can_cover
    err = assert_raises(ArgumentError) { tree { roll :x, 0..100_000 } }
    assert_match(/at most/, err.message)
  end

  def test_chance_rejects_a_percent_out_of_bounds
    err = assert_raises(ArgumentError) { tree { chance(150) } }
    assert_match(/0 to 100/, err.message)
  end

  # ---- the drawn position: a marker drawn where the roll landed ----

  def test_the_marker_is_drawn_at_the_drawn_position
    i = game_player.run(marker_program)
    x = i[:x]
    y = i[:y]

    # The game drew the 4x4 marker here.
    assert_equal Color.resolve(:red), i.screen.pixel(x, y), "the game drew the marker at (#{x},#{y})"
  end
end
