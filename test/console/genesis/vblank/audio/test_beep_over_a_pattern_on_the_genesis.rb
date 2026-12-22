# frozen_string_literal: true

require "test_helper"

# A sound driver waking once a frame wakes on the blank that ends a pass, and that wake hears the
# pass's beep (IR::SoundTimeline#wakes_through). The beep takes the second voice, so no wake from
# that one on steps the pattern the song had there.
class TestBeepOverAPatternOnTheGenesis < Minitest::Test
  def test_a_beep_stops_a_pattern_on_its_voice_at_the_wake_on_its_blank
    log = game_player.run(game, frames: 30).audio
    at = log.index { |entry| entry.first == :beep }

    assert(log.take(at).any? { |entry| entry.first == :duty }, "the harmony stepped before the beep")
    assert(log.drop(at).none? { |entry| entry.first == :duty }, "and not after it")
  end

  private def game
    console = VBlank::Console.described(:genesis)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame)
    VBlank.game("BEEP OVER", consoles: [:genesis]) do
      screen :bitmap
      clear_screen :black
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        voice(:lead) { |v| v.rest :whole }
        voice(:harmony) do |v|
          v.duty %i[eighth half]
          v.note :E4, :whole
        end
      end
      play_song :tune
      count = 0
      game_loop do
        count += 1
        beep 880 if count == 10
      end
    end.program(console: :genesis)
  end
end
