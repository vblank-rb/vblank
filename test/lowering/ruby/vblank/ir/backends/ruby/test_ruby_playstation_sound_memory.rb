# frozen_string_literal: true

require "test_helper"

# A PlayStation game whose recordings come to more than its sound chip holds, and whose levels are
# read from the disc one at a time, built to run as Ruby: the build keeps every recording, past the
# chip's 512K, and plays each as it was.
class TestRubyPlayStationSoundMemory < Minitest::Test
  Ruby = VBlank::IR::Backends::Ruby

  FRAMES = 40

  # The game's levels are scenes. :near and :far are the cave's, which the game never enters, and
  # +kilobytes+ long each; :splash, the sea's, lies after them in sound memory.
  private def game(kilobytes)
    square = ->(size, period) { Array.new(size * 1024 / 16 * 28) { |at| at % period < period / 2 ? 100 : -100 } }
    builder = VBlank::Builder.new
    builder.instance_eval do
      near = sample :near, pcm: square.call(kilobytes, 4), rate: 44_100
      far = sample :far, pcm: square.call(kilobytes, 6), rate: 44_100
      splash = sample :splash, pcm: square.call(60, 40), rate: 44_100
      level = 1
      passes = 0
      scene(:cave) do
        near.play
        far.play
      end
      scene(:sea) { splash.play(pitch: :C5) if passes == 5 }
      game_loop do
        case level
        when 0 then call :cave
        when 1 then call :sea
        end
        passes += 1
      end
    end
    builder.finalize_program
    builder.program.copy.tap { |copy| copy.console = :ps1 }
  end

  private def speaker(program)
    run = Ruby::HeadlessRun.new
    run.recording_sound
    run.run(program, frames: FRAMES).sound
  end

  def test_a_recording_past_the_sound_chips_memory_plays_as_one_inside_it
    inside = speaker(game(1))
    past = speaker(game(250))

    refute inside.all?(&:zero?), "the splash is heard"
    assert_equal inside, past
  end
end
