# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "first_pass_presses"

# A part that works at double speed only while one of its methods says so.
class KnownGauge
  def initialize
    @now = false
    @steps = 0
  end

  attr_reader :steps

  def on! = @now = true
  def off! = @now = false

  def work(count)
    @now = true
    add(count)
    @now = false
  end

  def add(count) = @steps += (@now ? count * 2 : count)

  def read(count) = @now ? count * 2 : count
end

# A part whose field is set up from a number the game holds elsewhere.
class KnownHolder
  attr_accessor :hp

  def initialize(hp) = @hp = hp
end

# A part whose field a save record keeps.
class KnownSavedPart
  attr_accessor :hearts

  def initialize = @hearts = 3
end

# A field of a part that per-frame code sets to a number written in the game is that number in the
# lines straight after (Walk#note_known_field). What is known ends where Ruby's answer could differ:
# each case here is one of those ends, held to Ruby's own answer.
class TestKnownFields < Minitest::Test
  include RubyAnswers
  include FirstPassPresses

  def test_a_field_set_then_read_by_a_method_the_line_calls
    agrees("g.work(r)", reads: %i[r total], passes: 6, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.work(r)
        total = g.steps
      end
    end
  end

  def test_a_call_of_a_routine_ends_what_is_known
    agrees("g.on!; call :calm; g.read(r)", reads: %i[r total], passes: 5, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      func(:calm) { g.off! }
      game_loop do
        r += 1
        g.on!
        call :calm
        total += g.read(r)
      end
    end
  end

  def test_a_write_through_another_name_for_the_part_ends_what_is_known
    agrees("a.on!; b.off!; a.read(r)", reads: %i[r total], passes: 5, on: COMPILER) do
      a = KnownGauge.new
      b = a
      r = 0
      total = 0
      game_loop do
        r += 1
        a.on!
        b.off!
        total += a.read(r)
      end
    end
  end

  def test_a_write_through_another_name_that_gives_the_number_is_known
    agrees("a.off!; b.on!; a.read(r)", reads: %i[r total], passes: 5, on: COMPILER) do
      a = KnownGauge.new
      b = a
      r = 0
      total = 0
      game_loop do
        r += 1
        a.off!
        b.on!
        total += a.read(r)
      end
    end
  end

  def test_a_side_of_a_test_ends_what_is_known
    agrees("g.on!; g.off! if r.odd?; g.read(r)", reads: %i[r total], passes: 6, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.on!
        g.off! if r.odd?
        total += g.read(r)
        g.on! if r == 4
      end
    end
  end

  def test_what_a_test_sets_on_one_side_is_not_known_after_it
    agrees("g.off!; (g.on! if r.odd?); g.read(r)", reads: %i[r total], passes: 6, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.off!
        g.on! if r.odd?
        total += g.read(r)
      end
    end
  end

  def test_a_loops_later_round_ends_what_is_known
    agrees("while i < r - 1; g.read(1); g.on!", reads: %i[r total], passes: 5, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.off!
        i = 0
        while i < r - 1
          total += g.read(1)
          g.on!
          i += 1
        end
        total += g.read(100)
      end
    end
  end

  def test_a_number_known_before_a_loop_is_not_known_inside_it
    agrees("g.on!; while i < r; g.read(1); g.off!", reads: %i[r total], passes: 5, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.on!
        i = 0
        while i < r
          total += g.read(1)
          g.off!
          i += 1
        end
      end
    end
  end

  def test_a_number_the_game_works_out_is_not_a_known_number
    agrees("@now = r.odd?", reads: %i[r total], passes: 6, on: COMPILER) do
      g = KnownGauge.new
      r = 0
      total = 0
      game_loop do
        r += 1
        g.on!
        g.off! if r > 3
        total += g.read(r)
      end
    end
  end

  # A load puts a kept field back as it was saved, which is a write the lines do not show: the
  # number the game just gave the field is not what it holds after. Ruby's answer is 9 hearts,
  # so 90.
  def test_a_load_ends_what_is_known
    program = built_program(:compiled) do
      files = save_data(:file)
      part = KnownSavedPart.new
      files.keep part.hearts
      got = 0
      game_loop do
        if pressed(:a)
          part.hearts = 9
          files[0].save
        end
        if pressed(:start)
          part.hearts = 1
          files[0].load
          got = part.hearts == 1 ? 10 : 90
        end
      end
    end

    assert_equal 90, played_with_saves(program, { 2 => :a, 5 => :start })[:got]
  end

  # A reset puts every kept field back as declared: 3 hearts, so 30.
  def test_a_reset_ends_what_is_known
    program = built_program(:compiled) do
      files = save_data(:file)
      part = KnownSavedPart.new
      files.keep part.hearts
      got = 0
      game_loop do
        if pressed(:start)
          part.hearts = 1
          files.reset
          got = part.hearts == 1 ? 10 : 30
        end
      end
    end

    assert_equal 30, played_with_saves(program, { 3 => :start })[:got]
  end

  # `start_over` puts a part's fields back as declared, so the read after it is of a field that is
  # false again. Ruby does not restart the pass, so the answer is worked out here: each pass adds
  # the pass's number, then 100 for the fresh field.
  def test_start_over_ends_what_is_known
    player = played_game(4, :compiled) do
      r = 0
      total = 0
      part :play
      g = KnownGauge.new
      game_loop do
        r += 1
        total += g.read(r)
        g.on!
        start_over :play
        total += g.read(100)
      end
    end

    assert_equal (1 + 2 + 3 + 4) + (4 * 100), player[:total]
  end

  # A timer's handler runs between any two lines, so a field it writes is not the number the line
  # before gave it: the test stays in the program (a tick at the vblank cannot show it in the
  # interpreter, which runs the handler there).
  def test_a_field_a_timer_s_handler_writes_is_still_tested
    assert_equal 1, tests_of_the_field { |g| timer(:beat, per_second: 120).on_tick { g.off! } }
  end

  def test_a_field_a_routine_a_timer_s_handler_calls_writes_is_still_tested
    assert_equal 1, tests_of_the_field { |g|
      func(:calm) { g.off! }
      timer(:beat, per_second: 120).on_tick { call :calm }
    }
  end

  def test_a_field_no_handler_touches_is_not_tested
    assert_equal 0, tests_of_the_field { |g| timer(:beat, per_second: 120).on_tick { g.steps } }
  end

  def test_a_field_a_bend_reads_is_not_tested_in_the_lines_that_set_it
    assert_equal 0, tests_of_the_field(bend: true) { |_g| nil }
  end

  # A field that holds a `var` line's number shares that variable, which `roll` writes.
  def test_a_roll_of_a_var_a_field_holds_ends_what_is_known
    player = played_game(3, :compiled) do
      g = KnownHolder.new(var(:hp, 0))
      total = 0
      game_loop do
        g.hp = 3
        roll :hp, 7..7
        total += (g.hp == 3 ? 1 : 100)
      end
    end

    assert_equal 300, player[:total]
  end

  # A field's own variable has a built name, and `roll` can be told it.
  def test_a_roll_of_the_name_of_a_fields_variable_ends_what_is_known
    player = played_game(3, :compiled) do
      g = KnownHolder.new(0)
      total = 0
      game_loop do
        g.hp = 3
        roll :g_hp, 7..7
        total += (g.hp == 3 ? 1 : 100)
      end
    end

    assert_equal 300, player[:total]
  end

  # A field that holds a sprite's place shares the sprite's variable, which `move_to` writes.
  def test_a_sprite_move_of_a_place_a_field_holds_ends_what_is_known
    player = played_game(3, :compiled) do
      screen :tiled
      image(:dot, "#" => :white) { Minitest::Test::SOLID_TILE }
      hero = sprite(:dot, at: [8, 8])
      g = KnownHolder.new(hero.x)
      total = 0
      game_loop do
        g.hp = 5
        hero.move_to(40, 0)
        total += (g.hp == 5 ? 1 : 100)
      end
    end

    assert_equal 300, player[:total]
  end

  private

  def played_with_saves(program, pressing, frames: 8)
    player = game_player(save: SaveImage.new)
    player.input_each_frame(&presses_from_first_pass(pressing)).run(program, frames: frames)
  end

  # How many tests of the part's field the built game holds: `g.on!` then `g.read(r)`, with +setup+
  # run on the part before the game's loop.
  def tests_of_the_field(bend: false, &setup)
    built = VBlank.game("KNOWN", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:light, "#" => :white) { "########\n" * 8 }
      tiles :set, "l" => :light
      logo = background :logo, tiles: :set, map: Array.new(20) { "l" * 30 }
      g = KnownGauge.new
      logo.scroll_each_row { |_row| g.steps } if bend
      instance_exec(g, &setup)
      r = 0
      total = 0
      game_loop do
        r += 1
        g.on!
        total += g.read(r)
      end
    end
    built.program.walk.count { |node| node.kind == :if }
  end
end
