# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A short queue of bytes costs a few dozen cycles an operation, as a hand-written one on the console
# does. Each pass here makes three hundred operations, which at several hundred cycles each would
# take two frames.
class TestGBCByteLists < Minitest::Test
  include CompiledProgram
  GBC = VBlank::IR::Backends::GBC

  def test_a_queue_of_bytes_keeps_a_frame_a_pass
    frames = [20, 80].map { |passes| GBC::HeadlessRun.new.run(queue_game, frames: passes)[:shown] }

    assert_equal 60, frames.last - frames.first
  end

  # The ring comes round its capacity, and a byte reads back with its top bit as its sign.
  def test_a_queue_coming_round_agrees_with_the_interpreter
    GBC::CheckedRun.new.run(ring_game, frames: 40)
    pass
  end

  def test_a_push_onto_a_full_list_stops_the_game_in_the_interpreters_words
    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 5) do
        xs = list :xs, capacity: 2, width: :byte
        xs.push 1
        xs.shift
        game_loop { xs.push 9 }
      end
    end

    assert_match(/`xs`/, error.message)
    assert_match(/full/, error.message)
  end

  def test_a_shift_from_an_empty_list_stops_the_game_in_the_interpreters_words
    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 5) do
        xs = list :xs, capacity: 4, width: :byte
        xs.push 1
        game_loop { xs.shift }
      end
    end

    assert_match(/:xs/, error.message)
    assert_match(/empty/, error.message)
  end

  def test_a_read_past_the_end_of_a_queue_stops_the_game_in_the_interpreters_words
    error = assert_raises(VBlank::IR::ProgramError) do
      played(frames: 5) do
        xs = list :xs, capacity: 4, width: :byte
        xs.push 1
        xs.push 2
        xs.shift
        n = 3
        x = 0
        game_loop do
          n += 1 if pressed(:a) # a write, so that n is a number the game keeps
          x = xs[n]
        end
      end
    end

    assert_match(/index 3 is out of range for list :xs \(valid indexes are 0\.\.0\)/, error.message)
  end

  private def played(frames:, &game)
    GBC::CheckedRun.new.run(game_of(&game), frames: frames)
  end

  private def game_of(&game)
    compiled_program(options: VBlank::Cartridge::Options.new(console: :gbc)) do
      screen :tiled
      image(:dot, "#" => :white) { "##\n##" }
      sprite :dot, at: [8, 8]
      instance_eval(&game)
    end
  end

  private def queue_game
    game_of do
      xs = list :xs, capacity: 32, width: :byte
      total = 0
      shown = 0
      game_loop do
        75.times do
          xs.push 7
          total += xs[0]
          total += xs.length
          xs.shift
        end
        shown = frames_since_power_on
      end
    end
  end

  private def ring_game
    game_of do
      xs = list :xs, capacity: 5, width: :byte
      n = 0
      total = 0
      game_loop do
        n += 1
        xs.push (n * 37) - 100
        xs.push n
        total = (total * 3) + xs[0] + (xs[xs.length - 1] * 2) + xs.length
        xs.shift
        xs.shift if xs.length > 2
      end
    end
  end
end
