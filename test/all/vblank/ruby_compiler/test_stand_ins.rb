# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "date"

# Random, Time, Date and DateTime in per-frame code of a game on the compiler
# (docs/plain-ruby-compiler/constants-and-stand-ins.md, "Stand-ins"). Each draws or reads what the
# verb it stands for does, and Time, Date and DateTime answer what Ruby answers for the moment the
# console's clock holds. A method with no meaning on the console is refused in words.
class TestStandIns < Minitest::Test
  include RubyAnswers

  PASSES = 12

  # --- Random: the game's own random numbers ---

  # A Random made in setup and called every frame draws what `seed` then `rand` draw.
  def test_a_random_made_in_setup_draws_what_seed_then_rand_draws
    stand_in = each_frame(:drawn) do
      rng = Random.new(0x5EED)
      drawn = 0
      game_loop { drawn = rng.rand(0..99) }
    end
    verbs = each_frame(:drawn) do
      seed 0x5EED
      drawn = 0
      game_loop { drawn = rand(0..99) }
    end
    assert_operator stand_in.uniq.size, :>, 3, "the numbers must change"
    assert_equal verbs, stand_in
    assert(stand_in.all? { |number| (0..99).cover?(number) })
  end

  # A Random made in per-frame code is a new generator every pass, as in Ruby: it draws the same number each pass.
  def test_a_random_made_in_per_frame_code_starts_again_every_pass
    stand_in = each_frame(:drawn) do
      drawn = 0
      game_loop { drawn = Random.new(7).rand(1..6) }
    end
    verbs = each_frame(:drawn) do
      drawn = 0
      game_loop do
        seed 7
        drawn = rand(1..6)
      end
    end
    assert_equal verbs, stand_in
    assert_equal 1, stand_in.drop(2).uniq.size
  end

  def test_a_random_a_once_makes_draws_what_seed_then_rand_draws
    stand_in = each_frame(:drawn) do
      drawn = 0
      game_loop do
        rng = once { Random.new(0x5EED) }
        drawn = rng.rand(0..99)
      end
    end
    verbs = each_frame(:drawn) do
      seed 0x5EED
      drawn = 0
      game_loop { drawn = rand(0..99) }
    end
    assert_equal verbs, stand_in
  end

  # A Random a `once` makes the first pass is made as setup code, so it is Ruby's own and seeds the stream.
  # `rand(Integer)` is a number from 0 up to, not counting, the Integer.
  def test_rand_of_an_integer_is_the_range_below_it
    stand_in = each_frame(:drawn) do
      rng = Random.new(3)
      drawn = 0
      game_loop { drawn = rng.rand(10) }
    end
    verbs = each_frame(:drawn) do
      seed 3
      drawn = 0
      game_loop { drawn = rand(0...10) }
    end
    assert_equal verbs, stand_in
    assert(stand_in.all? { |number| (0...10).cover?(number) })
  end

  # `rand` with no argument is a fraction from 0 up to, not counting, 1, as Ruby's Float is.
  def test_rand_with_no_argument_is_a_fraction_below_one
    got = each_frame(:drawn) do
      rng = Random.new(5)
      drawn = 0.5
      game_loop { drawn = rng.rand }
    end
    assert_operator got.drop(2).uniq.size, :>, 3, "the numbers must change"
    assert(got.drop(2).all? { |number| number >= 0 && number < 1 })
  end

  # One stream: the verbs draw beside a Random's own numbers, as they do from `seed`.
  def test_a_random_and_the_verbs_share_the_stream
    stand_in = each_frame(:both) do
      rng = Random.new(11)
      both = 0
      game_loop { both = (rng.rand(0..9) * 10) + rand(0..9) }
    end
    verbs = each_frame(:both) do
      seed 11
      both = 0
      game_loop { both = (rand(0..9) * 10) + rand(0..9) }
    end
    assert_equal verbs, stand_in
  end

  def test_a_random_with_no_seed_in_per_frame_code_is_refused
    refused("Random.new", /`Random.new` with no seed cannot run on the console.*\nTo fix this/m, on: :compiled) do
      drawn = 0
      game_loop { drawn = Random.new.rand(1..6) }
    end
  end

  def test_a_second_random_is_refused
    refused("two Randoms", /A game has one stream of random numbers.*\nTo fix this/m, on: :compiled) do
      one = Random.new(1)
      two = Random.new(2)
      drawn = 0
      game_loop { drawn = one.rand(0..9) + two.rand(0..9) }
    end
  end

  def test_a_random_setup_has_drawn_from_is_refused
    refused("a drawn Random", /`Random` whose numbers setup has drawn/, on: :compiled) do
      rng = Random.new(4)
      rng.rand(10)
      drawn = 0
      game_loop { drawn = rng.rand(0..9) }
    end
  end

  def test_a_method_of_random_with_no_meaning_on_the_console_is_refused
    refused("Random#bytes", /`bytes` of a `Random` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      rng = Random.new(4)
      drawn = 0
      game_loop { drawn = rng.bytes(2).size }
    end
  end

  def test_the_class_methods_of_random_are_refused
    refused("Random.bytes", /`Random.bytes` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      drawn = 0
      game_loop { drawn = Random.bytes(6) }
    end
  end

  def test_srand_in_setup_is_refused_and_points_at_the_seed_verbs
    refused("srand", /`srand` cannot seed.*To fix this.*seed 5/m, on: :compiled) do
      srand(5)
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  # `Kernel.srand` and `Random.srand` are Ruby's own calls, so the game's `srand` never sees
  # them. They are refused the same way, where setup makes them.
  def test_srand_on_kernel_in_setup_is_refused_and_points_at_the_seed_verbs
    refused("Kernel.srand", /test_stand_ins\.rb:\d+: `Kernel\.srand` cannot run.*To fix this.*`seed n`.*Random\.new\(n\)/m, on: :compiled) do
      Kernel.srand(5)
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  def test_srand_on_random_in_setup_is_refused_and_points_at_the_seed_verbs
    refused("Random.srand", /`Random\.srand` cannot run.*To fix this.*`seed n`/m, on: :compiled) do
      Random.srand(9)
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  def test_srand_as_a_method_object_handed_on_in_setup_is_refused
    refused("Random.method(:srand)", /test_stand_ins\.rb:\d+: `Random\.srand` cannot run/, on: :compiled) do
      [9].each(&Random.method(:srand)) # rubocop:disable VBlank/ReachAround -- the call under test
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  def test_srand_sent_to_kernel_in_a_fiber_of_setup_is_refused
    refused("Kernel.send in a Fiber", /`Kernel\.srand` cannot run/, on: :compiled) do
      Fiber.new { Kernel.send(:srand, 4) }.resume # rubocop:disable VBlank/ReachAround -- under test
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  # A method proc run as a Fiber's block has no line that calls it, so the file is named alone.
  def test_srand_as_the_block_of_a_fiber_in_setup_is_refused
    refused("srand as a Fiber", /test_stand_ins\.rb: `Random\.srand` cannot run/, on: :compiled) do
      Fiber.new(&Random.method(:srand)).resume(5) # rubocop:disable VBlank/ReachAround -- the call under test
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  # A subclass of Random seeds Ruby's one generator too, and one with no name is called Random.
  def test_srand_on_a_subclass_of_random_in_setup_is_refused
    refused("srand on a subclass", /`Random\.srand` cannot run.*To fix this/m, on: :compiled) do
      Class.new(Random).srand(5)
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  # A method of the game's that happens to be named `srand` is not Ruby's; a line of Ruby's library
  # or of a gem that seeds is not the game's; and another thread runs no setup.
  def test_an_srand_that_is_not_the_games_setup_seeding_ruby_builds
    drawn_each_pass = each_frame(:drawn) do
      seeder = Object.new
      def seeder.srand(number) = number
      seeder.srand(3)
      before = Random.seed
      eval("Kernel.srand(before)", binding, "#{VBlank::RubyCompiler::Source::RUBY_LIBRARY}/seeds.rb", 1) # a line of the library
      eval("Random.srand(before)", binding, "/a/path/gems/seedy-1.0/lib/seedy.rb", 6) # a line of a gem
      Thread.new { Kernel.srand(before) }.join
      drawn = 0
      game_loop { drawn = 7 }
    end

    assert_equal 7, drawn_each_pass.last
  end

  def test_srand_outside_setup_is_ruby_s_own
    before = Random.seed
    Kernel.srand(11)

    assert_equal 11, Random.srand(before)
  end

  # Ruby's own call, made outside a build, is not asked where it was made from.
  def test_srand_outside_setup_reads_no_call_stack
    before = Random.seed
    asked = 0
    trace = TracePoint.new(:c_call) { |point| asked += 1 if point.method_id == :caller_locations }
    trace.enable(target_thread: Thread.current) { Kernel.srand(before) }

    assert_equal 0, asked
  end

  def test_srand_on_kernel_in_a_method_setup_calls_is_refused
    refused("srand in a method", /`Kernel\.srand` cannot run.*To fix this/m, on: :compiled) do
      def self.start_numbers = Kernel.srand(3)
      start_numbers
      drawn = 0
      game_loop { drawn = 1 }
    end
  end

  # `Random.rand` raises for these in Ruby, where `Kernel.rand` draws.
  def test_random_rand_of_nothing_above_zero_is_refused
    ["0", "-6", "nil"].zip([0, -6, nil]).each do |written, number|
      refused("Random.rand(#{written})", /`rand` of .*cannot run on the console/m, on: :compiled) do
        drawn = 0
        game_loop { drawn = Random.rand(number) }
      end
    end
  end

  # `rand` in a class of the game's is Ruby's own.
  class Dice
    def initialize = @top = 5

    def below
      @top += 1
      rand(@top)
    end

    def up_to
      @top += 1
      rand(0..@top)
    end

    def kept_below
      @top += 1
      rand(1000) % @top
    end
  end

  # A number the game counts can be any, so the build has no line for each it can be. The words are
  # those of the same draw in the game loop, with the line's own number in them.
  def test_rand_below_a_number_the_game_counts_is_refused_as_in_the_loop
    refused("rand of a number", /rand needs numbers that are written in the program.*`rand\(1000\) % @top`/m, on: :compiled) do
      dice = Dice.new
      drawn = 0
      game_loop { drawn = dice.below }
    end
    refused("rand of a range", /rand needs numbers that are written in the program.*`rand\(1000\) % \(@top \+ 1\)`/m, on: :compiled) do
      dice = Dice.new
      drawn = 0
      game_loop { drawn = dice.up_to }
    end
  end

  # What the refusal offers in its place is built.
  # The warning says the game can stop at the draw, so a test round every call keeps it quiet.
  def test_no_warning_of_nothing_to_draw_where_a_test_round_every_call_keeps_the_number_out
    assert_empty(warnings_of_nothing_to_draw(proc do
      screen :bitmap
      nums = [4, 0]
      t = k = out = 0
      func(:draw_one) { out = rand(nums[t]) }
      game_loop do
        k += 1
        call :draw_one if nums[t] > 0
        t = 1 if k == 4
      end
    end))
  end

  def test_a_call_under_another_test_is_warned_of_nothing_to_draw
    refute_empty(warnings_of_nothing_to_draw(proc do
      screen :bitmap
      nums = [4, 0]
      t = k = out = 0
      func(:draw_one) { out = rand(nums[t]) }
      game_loop do
        k += 1
        call :draw_one if nums[t] > 0
        call :draw_one if k > 2
        t = 1 if k == 4
      end
    end))
  end

  # The number changes between the test and the draw, so the test keeps nothing out.
  def test_a_number_changed_after_the_test_of_a_call_is_warned_of_nothing_to_draw
    refute_empty(warnings_of_nothing_to_draw(proc do
      screen :bitmap
      nums = [4, 0]
      t = k = out = 0
      func(:draw_one) { out = rand(nums[t]) }
      func(:set_and_draw) do
        t = 1
        call :draw_one
      end
      game_loop do
        k += 1
        call :set_and_draw if nums[t] > 0
      end
    end))
  end

  private def warnings_of_nothing_to_draw(game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    assert_empty findings.errors.map(&:message)
    findings.warnings.map(&:message).grep(/`rand` can be given/)
  end

  def test_a_draw_kept_below_a_changing_number_with_a_remainder_is_built
    built_program(:compiled) do
      dice = Dice.new
      drawn = 0
      game_loop { drawn = dice.kept_below }
    end
  end

  # Ruby's own draws in setup are right, so they are left alone.
  def test_kernel_rand_in_setup_is_not_refused
    built_program(:compiled) do
      first = Kernel.rand(5)
      drawn = first
      game_loop { drawn = 1 }
    end
  end

  # --- Time, Date and DateTime: the console's clock ---

  def test_an_hour_asked_of_a_date_is_refused
    refused("Date#hour", /`hour` of a `Date` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Date.today.hour }
    end
  end

  def test_a_method_of_time_the_clock_cannot_answer_is_refused
    refused("Time#zone", /`zone` of a `Time` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      zone = 0
      game_loop { zone = Time.now.zone.size }
    end
  end

  def test_time_at_is_refused
    refused("Time.at", /`Time.at` cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Time.at(0).hour }
    end
  end

  def test_time_new_with_a_date_given_is_refused
    refused("Time.new(...)", /`Time.new` with a date given cannot run on the console.*\nTo fix this/m, on: :compiled) do
      hour = 0
      game_loop { hour = Time.new(2026, 1, 1).hour }
    end
  end

  # Ruby's Time.now always has an answer, and a time of zeros is not one.
  def test_time_now_with_no_clock_stops_the_game_in_words
    error = assert_raises(VBlank::IR::ProgramError) do
      game_player.run(built_program(:compiled) do
        hour = 0
        game_loop { hour = Time.now.hour }
      end, frames: 4)
    end
    assert_match(/no clock/, error.message)
  end

  # A console whose clock keeps no date, or that has none, has no `Time.now`, and the words name `clock`.
  def test_time_now_on_a_console_whose_clock_keeps_no_date_is_refused
    %i[gbc ps1].each do |console|
      game = VBlank.game("NODATE", consoles: [:gba, console]) do
        screen :bitmap
        hour = 0
        game_loop { hour = Time.now.hour }
      end
      error = assert_raises(VBlank::RubyCompiler::Refused, console.to_s) { game.program(console: console) }
      assert_match(/`Time.now` cannot run on the console.*To fix this.*`clock`/m, error.message, console.to_s)
    end
  end

  private

  # The numbers of local +name+ at the end of each pass of the game +block+ builds on the compiler.
  def each_frame(name, &block)
    seen = []
    player = game_player
    player.each_vblank { seen << player[name] }
    player.run(built_program(:compiled, &block), frames: PASSES)
    seen
  end
end
