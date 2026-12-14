# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose method names a constant nobody defined, for the programs about a missing constant.
class ErrorsMissingReader
  def initialize = @n = 1
  attr_accessor :n
  def far = MissingThing
end

# A part whose class answers every name it lacks, as Ruby lets a class do (const_missing).
class ErrorsAnsweringReader
  def self.const_missing(_name) = 7
  def initialize = @n = 1
  attr_accessor :n
  def far = ANSWERED
end

# Errors in per-frame code on the plain Ruby compiler: a `raise`, and an error Ruby itself raises
# as a line runs, stop the game on the pass the line runs, with Ruby's words and the line, on
# every lowering (IR::Nodes::Stop). The passes before it play as Ruby plays them.
class TestErrors < Minitest::Test
  include RubyAnswers

  def test_a_raise_under_a_test_stops_the_game_when_the_test_holds
    stops("raise when n reaches 3", /test_errors\.rb:\d+: too far \(RuntimeError\)/, passes: 4, on: COMPILER) do
      n = 0
      game_loop do
        n += 1
        raise "too far" if n > 2
      end
    end
  end

  # Words written on two lines with a backslash, each with a part worked out as the cartridge is built, are one String.
  def test_a_raise_of_words_written_on_two_lines_with_a_part_worked_out_names_them
    stops("raise words on two lines", /too far, 2 times: it went past 2 \(RuntimeError\)/, passes: 4, on: COMPILER) do
      n = 0
      limit = 2
      game_loop do
        n += 1
        raise "too far, #{limit} times: " \
              "it went past #{limit}" if n > limit
      end
    end
  end

  def test_a_raise_that_never_runs_plays_on
    agrees("raise under a test never met", reads: %i[n], passes: 3, on: COMPILER) do
      n = 0
      game_loop do
        n += 1
        raise ArgumentError, "negative" if n.negative?
      end
    end
  end

  def test_a_raise_of_a_class_names_it
    stops("raise ArgumentError, words", /negative \(ArgumentError\)/, passes: 3, on: COMPILER) do
      n = 1
      game_loop do
        n -= 1
        raise ArgumentError, "negative" if n.negative?
      end
    end
  end

  def test_a_method_on_nil_stops_with_rubys_no_method_error
    stops("nil.step", /undefined method 'step' for nil \(NoMethodError\)/, passes: 2, on: COMPILER) do
      thing = nil
      n = 0
      game_loop do
        n += 1
        thing.step if n > 1
      end
    end
  end

  # A local first set in a block is the block's own: after the block, Ruby reads the name as a method call.
  def test_a_name_set_only_in_a_block_stops_with_rubys_name_error
    stops("q after inside", /undefined local variable or method 'q' for .*\(NameError\)/, passes: 2, on: COMPILER) do
      n = 0
      game_loop do
        n += 1
        inside(0, 0, 60, 60) { q = n }
        n = q
      end
    end
  end

  def test_a_clamp_with_its_low_end_above_its_high_end_stops
    stops("x.clamp(5, 1)", /min argument must be less than or equal to max argument \(ArgumentError\)/, passes: 2, on: COMPILER) do
      x = 0
      m = 0
      game_loop do
        x += 1
        m = x.clamp(5, 1) if x > 1
      end
    end
    stops("x.clamp(lo, hi), lo above hi", /min argument must be less than or equal to max argument/, passes: 3, on: COMPILER) do
      x = 0
      lo = 0
      hi = 1
      m = 0
      game_loop do
        x += 1
        lo += 1
        m = x.clamp(lo, hi)
      end
    end
    stops("5.clamp(9, 1)", /min argument must be less than or equal to max argument/, passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = 5.clamp(9, 1) if n > 1
      end
    end
  end

  def test_a_clamp_whose_played_ends_stay_in_order_plays_on
    agrees("x.clamp(lo, hi), lo at hi", reads: %i[m], passes: 2, on: COMPILER) do
      x = 0
      lo = 0
      hi = 2
      m = 0
      game_loop do
        x += 3
        lo += 1
        m = x.clamp(lo, hi)
      end
    end
  end

  # --- a constant that is not defined: Ruby's NameError where the line runs ---

  # Ruby names the module around the line: this class, for a game block written in it.
  MISSING = /test_errors\.rb:\d+: uninitialized constant TestErrors::MissingThing \(NameError\)/

  def test_a_missing_constant_under_a_test_stops_when_the_test_holds
    stops("MissingThing if n > 1", MISSING, passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = MissingThing if n > 1
      end
    end
  end

  def test_a_missing_constant_never_reached_plays_on
    agrees("MissingThing under a test never met", reads: %i[n], passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = MissingThing if n.negative?
      end
    end
  end

  def test_a_missing_constant_in_a_path_stops
    stops("Comparable::MissingThing", /test_errors\.rb:\d+: uninitialized constant Comparable::MissingThing \(NameError\)/,
          passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = Comparable::MissingThing if n > 1
      end
    end
  end

  # A path through a module or class never reaches the top's constants, though a bare name does.
  def test_a_path_to_a_name_only_the_top_holds_stops
    stops("Comparable::Integer", /test_errors\.rb:\d+: uninitialized constant Comparable::Integer \(NameError\)/, passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = Comparable::Integer if n > 1
      end
    end
  end

  def test_a_missing_constant_from_the_top_is_named_alone
    stops("::MissingThing", /test_errors\.rb:\d+: uninitialized constant MissingThing \(NameError\)/, passes: 2, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = ::MissingThing if n > 1
      end
    end
  end

  def test_a_missing_constant_in_a_when_stops_when_reached
    stops("when MissingThing", MISSING, passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        case n
        when 1, 2 then m = 1
        when MissingThing then m = 2
        end
      end
    end
  end

  # Ruby asks the class's const_missing, which the compiler does not follow where it walks the
  # method. A method that reads only what setup holds is run while the game builds (SetupHelpers),
  # and Ruby's answer is the game's.
  def test_a_name_a_class_answers_itself_gives_ruby_s_answer
    agrees("const_missing", reads: %i[m], passes: 2, on: COMPILER) do
      n = 0
      m = 0
      reader = ErrorsAnsweringReader.new
      game_loop do
        n += 1
        m = reader.far
      end
    end
  end

  def test_a_missing_constant_in_a_func_stops
    stops("MissingThing in a func", MISSING, passes: 2, on: COMPILER) do
      n = 0
      m = 0
      func :f do
        m = MissingThing if n > 1
      end
      game_loop do
        n += 1
        call :f
      end
    end
  end

  def test_a_missing_constant_in_a_scene_stops
    stops("MissingThing in a scene", MISSING, passes: 2, on: COMPILER) do
      n = 0
      m = 0
      mode = :play
      scene :play do
        n += 1
        m = MissingThing if n > 1
        mode = :other if n > 5
      end
      game_loop do
        case mode
        when :play then call :play
        end
      end
    end
  end

  def test_a_missing_constant_in_an_every_stops
    stops("MissingThing in every", MISSING, passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        every(2) { m = MissingThing }
      end
    end
  end

  def test_a_missing_constant_in_a_method_of_the_game_stops
    stops("MissingThing in a def", /test_errors\.rb:\d+: uninitialized constant ErrorsMissingReader::MissingThing \(NameError\)/,
          passes: 2, on: COMPILER) do
      n = 0
      m = 0
      reader = ErrorsMissingReader.new
      game_loop do
        n += 1
        m = reader.far if n > 1
      end
    end
  end

  def test_a_missing_constant_in_a_played_once_stops
    stops("once { MissingThing } under a played test", MISSING, passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = once { MissingThing } if n > 1
      end
    end
    stops("once { Comparable::MissingThing } under a played test", /test_errors\.rb:\d+: uninitialized constant Comparable::MissingThing \(NameError\)/,
          passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = once { Comparable::MissingThing } if n > 1
      end
    end
    stops("once { ErrorsMissingReader::Integer } under a played test",
          /test_errors\.rb:\d+: uninitialized constant ErrorsMissingReader::Integer \(NameError\)/, passes: 3, on: COMPILER) do
      n = 0
      m = 0
      game_loop do
        n += 1
        m = once { ErrorsMissingReader::Integer } if n > 1
      end
    end
  end
end
