# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where a voice may be keyed on in a DOS program on a driver's timer: inside a wake, a song started
# where the game asked, or where the pass's end plays what the pass asked for, which is where the
# game's own sound is made (the interpreter plays it at the blank, after the pass's wakes). A key-on
# anywhere else is still a fault, so a beep made a little before or after that stretch is not
# excused.
class TestDOSWakeMomentsOwnSounds < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  KEY_ON = ->(clock) { [0, DOS::WakeMoments::KEY_REGISTER, DOS::WakeMoments::KEY_BIT, clock] }

  private def moments
    arrivals = [DOS::SoundClock::Arrival.new(kind: :deliver, cycle: 1000, words: []),
                DOS::SoundClock::Arrival.new(kind: :deliver_returns, cycle: 1500, words: [])]
    DOS::WakeMoments.new(arrivals, [], lines_a_frame: 449)
  end

  def test_a_voice_keyed_on_where_the_pass_end_plays_its_requests_is_in_order
    assert_nil moments.key_write_difference([KEY_ON.call(1200)])
  end

  def test_a_voice_keyed_on_just_before_that_stretch_is_not
    assert_match(/outside every wake/, moments.key_write_difference([KEY_ON.call(999)]))
  end

  def test_a_voice_keyed_on_just_after_that_stretch_is_not
    assert_match(/outside every wake/, moments.key_write_difference([KEY_ON.call(1501)]))
  end

  # The game's own beep, asked for in passes where its song's wakes go on, logged and keyed on
  # where the interpreter has it: after the wakes of the pass, at its end.
  def test_a_beep_on_a_drivers_timer_plays_where_the_interpreter_plays_it
    program = SoundMomentsGame.program(console: :dos, driver: { interrupts_per_second: 150 }, song_on: { 1 => nil }, beep_on: [4, 7, 8])
    run = DOS::CheckedRun.new
    run.run(program, frames: 16)
    assert_equal 3, run.audio.count { |entry| entry.first == :beep }
  end

  # A beep that fades out, so its key is let go some frames after the pass's close struck it: the
  # fade steps where the close plays the game's own sound.
  def test_a_fading_beep_on_a_drivers_timer_is_let_go_where_its_sound_is_played
    tune = SoundMomentsGame.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :dos))
    builder.instance_eval do
      enable_sound
      sound_driver(interrupts_per_second: 150)
      define_sound :click, frequency: 660, duty: :quarter, decay: :fast
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        beep :click if count == 4
        count = count + 1
        wait_vblank
      end
    end
    builder.finalize_program
    run = DOS::CheckedRun.new
    run.run(builder.program, frames: 40)
    assert_equal 1, run.audio.count { |entry| entry.first == :beep }
  end
end
