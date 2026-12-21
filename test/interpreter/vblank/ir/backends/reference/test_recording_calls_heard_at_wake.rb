# frozen_string_literal: true

require "test_helper"

# The interpreter's sound program where a recording's play and stop are heard at a wake, as a
# beep is
# (Reference#recording_calls_heard_at_wake): the recording is started, and logged, at that wake and
# not in the pass that asks. A console whose sound processor plays the call in the pass keeps the
# plain interpreter.
class TestRecordingCallsHeardAtWake < Minitest::Test
  Score = VBlank::Audio::Score
  Reference = VBlank::IR::Backends::Reference

  PASS_TO_PLAY_ON = 8

  private def program_on(console, wakes_a_second: 50)
    pass_to_play_on = PASS_TO_PLAY_ON
    pcm = (0...2000).map { |index| ((index * 5) % 251) - 128 }
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 400, plays_once: true,
                      parts: [Score::Part.new(notes: [Score::Note.new(at: 1, key: :C4, length: 300, volume: 9)])])
    VBlank.game("RECORDING WAKE", consoles: [console]) do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      voice = sample :voice, pcm: pcm, rate: 13_317
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        voice.play if count == pass_to_play_on
        count += 1
        wait_vblank
      end
    end.program(console: console)
  end

  private def run_of(console, heard_at_wake: true)
    run = Reference.new
    run.recording_calls_heard_at_wake if heard_at_wake
    run.run(program_on(console), frames: 20)
    run
  end

  private def timed_sample(run) = run.timed_audio.find { |timed| timed.entry == [:sample, :voice] }

  def test_a_play_is_logged_by_a_wake_after_the_song_note_before_it
    run = run_of(:genesis)
    entries = run.audio

    refute_nil timed_sample(run).wake, "the play is made by a wake"
    assert_operator entries.index([:sample, :voice]), :>, entries.index { |entry| entry.first == :note }
  end

  def test_the_recording_sounds_from_the_blank_after_the_wake_that_hears_the_play
    run = Reference.new
    run.recording_calls_heard_at_wake
    sounding_at = {}
    run.each_vblank { |frame| sounding_at[frame] = run.active_samples }
    run.run(program_on(:genesis), frames: 20)
    first = sounding_at.find { |_frame, sounding| sounding == %i[voice] }.first
    timed = run.timed_audio.find { |entry| entry.entry == [:sample, :voice] }

    assert_operator run.sound_timeline.blank(first), :>, timed.moment, "it sounds in the slice after the wake that started it"
    assert_operator run.sound_timeline.blank(first - 1), :<=, timed.moment
  end

  def test_a_play_is_made_in_the_pass_that_asks_unless_it_is_heard_at_a_wake
    assert_nil timed_sample(run_of(:genesis, heard_at_wake: false)).wake, "the play is made as the pass runs, by no wake"
  end
end
