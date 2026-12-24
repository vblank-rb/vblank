# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The sound driver's clock given a name the game picks as it plays sounds what the same game
# sounds with an `if` that writes each name out. Only the Advance's own cartridge and the
# interpreter make `sound_driver_clock`.
class TestSoundClockPickedByAName < Minitest::Test
  include RubyAnswers

  PASSES = 16

  private def sounds_of(game)
    player = game_player
    player.run(built_program(:compiled, &game), frames: PASSES)
    player.audio.dup
  end

  private def clocked(line)
    proc do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 128
      song(:theme) { note :C4, :sixteenth; note :G4, :sixteenth }
      n = 0
      game_loop do
        n += 1
        play_song :theme
        instance_exec(n, &line) if n % 4 == 0
      end
    end
  end

  def test_the_clock_of_the_sound_driver_picked_by_name
    heard = sounds_of(clocked(proc { |n| if n % 8 < 4 then sound_driver_clock :timer else sound_driver_clock :frames end }))

    assert_operator heard.uniq.size, :>, 1, "the written game makes more than one sound"
    assert_equal heard, sounds_of(clocked(proc { |n| sound_driver_clock(n % 8 < 4 ? :timer : :frames) }))
  end
end
