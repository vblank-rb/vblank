# frozen_string_literal: true

require "test_helper"

# A fall's times are given in ticks of its Score (`fall: { every: 1 }`), so its drops take the time
# those ticks take at the Score's tempo, on the sound timer as much as without it.
class TestSongFallKeepsTempo < Minitest::Test
  Score = VBlank::Audio::Score

  DROPS = 15
  # Ticks between drops: long enough that a fall 5% off misses by more than the frame allowed.
  EVERY = 4
  # The sound driver's wakes a second in a case that is not about another rate.
  WAKES = 100
  # The frames a Score's times are counted in.
  FRAMES_A_SECOND = 60

  # One note that falls a step every EVERY ticks, from tick +at+, in a Score at +tempo+ (a beat a
  # tick), on a sound driver that wakes +timer+ times a second.
  private def program(tempo, at: 0, timer: WAKES)
    length = (DROPS + 1) * EVERY
    note = Score::Note.new(at: at, key: :A4, length: length, volume: 15, fall: { steps: 1, every: EVERY })
    score = Score.new(tempo: tempo, ticks_per_beat: 1, length: at + length, plays_once: true,
                      parts: [Score::Part.new(notes: [note])])
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: VBlank::Testing.console))
    builder.instance_eval do
      screen :bitmap
      sound_driver interrupts_per_second: timer
      enable_sound
      music = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count.zero?
        count += 1
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # The frames from the first drop of the note's fall to its last, by the fall the note is struck
  # with (the cartridge is checked to strike it with the same one).
  private def frames_of_drops(program)
    voice = game_player.run(program, frames: 120).audio.find { |entry| entry.first == :voice && entry[3].positive? }
    fall = voice.fetch(10)
    at = [1, DROPS].map { |drops| (0..600).find { |frames| fall.attenuation_at(0, frames) >= drops } }
    at.last - at.first
  end

  # Asserts the drops take the ticks between them at +ticks_a_second+, to the frame a drop lands on.
  private def assert_drops_at(ticks_a_second, program)
    wanted = Rational((DROPS - 1) * EVERY * FRAMES_A_SECOND, ticks_a_second)

    assert_in_delta wanted, frames_of_drops(program), 1
  end

  def test_a_fall_at_54_ticks_a_second_takes_its_ticks
    assert_drops_at 54, program(3240)
  end

  def test_a_fall_at_30_ticks_a_second_takes_its_ticks
    assert_drops_at 30, program(1800)
  end

  def test_a_fall_takes_its_ticks_whatever_the_wake_rate
    assert_drops_at 54, program(3240, timer: 75)
    assert_drops_at 30, program(1800, timer: 150)
  end

  def test_a_fall_after_a_tempo_change_takes_the_ticks_of_its_own_stretch
    assert_drops_at 30, program([[0, 3240], [8, 1800]], at: 8)
  end
end
