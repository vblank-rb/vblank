# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# The last steps of a reading shape the program: they leave out what it does not need and place
# what it keeps. Nothing the next reading learns comes from them, so a reading that is thrown away
# for more than what it found does not run them.
class TestShapingLeftToAKeptReading < Minitest::Test
  include CompiledProgram

  # Counts calls in the whole process.
  runs_on_the_main_ractor!

  Dot = Struct.new(:x, :y)

  # A method that calls itself, for a game whose refusal is made as the program is shaped.
  class SelfCaller
    def fib(number) = number < 2 ? number : fib(number - 1) + fib(number - 2)
  end

  # How many readings the game was shaped in while the block ran: `merge_copied_routines` is one
  # of the steps that shape a program, and runs once for each.
  private def shaped_readings(&)
    runs = 0
    counted = TracePoint.new(:call) { |trace| runs += 1 if trace.method_id == :merge_copied_routines }
    counted.enable(&)
    runs
  end

  # Its first reading finds the number the game changes, and its second is kept.
  def test_a_reading_to_be_read_again_is_not_shaped
    shaped = shaped_readings do
      compiled_program do
        screen :tiled
        xs = [10, 20, 30]
        t = 0
        game_loop do
          t += 1
          v = xs[t % 4]
          draw_number t, :right, 10, :white, digits: 2
          draw_number v, :right, 20, :white, digits: 2
        end
      end
    end

    assert_equal 1, shaped
  end

  def test_a_reading_with_a_refused_line_is_not_shaped
    shaped = shaped_readings do
      assert_raises(VBlank::RubyCompiler::Refused) do
        compiled_program do
          screen :tiled
          n = 0
          game_loop do
            n += 1
            Thread.new { n += 1 }
          end
        end
      end
    end

    assert_equal 0, shaped
  end

  # A check of the compiler's refuses this game at the end of a reading, and it is asked of the
  # shaped program.
  def test_a_game_refused_at_the_end_of_a_reading_is_shaped
    assert_equal 1, readings_shaped_of_a_refused_game
  end

  # A game refused for a `var` line's number held twice: how many of its readings were shaped.
  private def readings_shaped_of_a_refused_game
    error = nil
    shaped = shaped_readings do
      error = assert_raises(VBlank::RubyCompiler::Refused) do
        compiled_program do
          screen :tiled
          xs = [10, 20, 30]
          hp = var(:hp, 5)
          held = [hp]
          t = 0
          game_loop do
            t += 1
            hp += 1
            v = xs[t % 4]
            draw_number held[0], :right, 10, :white, digits: 2
            draw_number v, :right, 20, :white, digits: 2
          end
        end
      end
    end

    assert_match(/holds the same `var` line's number/, error.message)
    shaped
  end

  def test_a_game_refused_as_its_program_is_shaped_is_refused_though_it_reads_past_an_end
    error = assert_raises(StandardError) do
      compiled_program do
        screen :tiled
        xs = [10, 20, 30]
        m = SelfCaller.new
        a = b = k = 0
        timer(:beat, per_second: 4).on_tick { b = m.fib(k) }
        game_loop do
          k += 1
          v = xs[k % 4]
          a = m.fib(k)
          draw_number a + b, :right, 10, :white, digits: 2
          draw_number v, :right, 20, :white, digits: 2
        end
      end
    end

    assert_match(/`fib` calls itself, and a timer's `on_tick` runs it/, error.message)
  end

  # Two readings that ask for each other in turn: the one that would be the third is the first
  # again, though not the one just made.
  def test_a_build_stops_before_a_reading_it_made_before
    first = VBlank::RubyCompiler.game_block(proc {}, VBlank::RubyCompiler::Settings.new)
    second = first.rebuilt_with(known: Set[:found].freeze)

    assert_same second, VBlank::RubyCompiler.next_reading(first, nil, second)
    assert_raises(VBlank::IR::InvariantError) { VBlank::RubyCompiler.next_reading(second, nil, first.rebuilt_with) }
  end
end
